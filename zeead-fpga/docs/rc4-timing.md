# RC4 timing work: 200 MHz or higher

**Latest:** RC4 is running at **200 MHz** and passes exact short physical
generation, hidden-state, pause/resume and second-prompt checks. Two matched
profiles measure **6.460 tok/s** (+76.6% over RC3) and **0.608 s TTFT**.
Routed setup is **-0.208 ns**, hold **+0.010 ns**: board-validated under the
user's setup-margin allowance, **not timing-closed**. Fresh offline installation, full model reload/readback,
interactive chat/reset/quit and per-response statistics passed. [Board evidence](results/rc4-board-2026-09-25/README.md).

Everything below is chronological build history; the latest status above
supersedes earlier statements about pending builds or deployment.

The target supersedes 250 MHz. Aim for routed closure; a tiny negative setup
margin may be accepted after correct short board operation, per user direction.
Record the exact violation and test conditions; do not call that timing-closed
or claim all-temperature reliability. Timing corners remain unchanged.

The historical 4 ns diagnostics below describe earlier candidates, not the
new 200 MHz implementation. V5 core synthesis passed at 83,962 LUTs / 68,530
registers / 134 BRAMs / 1,194 DSPs; its estimated 4 ns setup was -1.043 ns.
Subsequent measured-path repairs pass bounded QK/vector/softmax/FMA/RoPE checks.

## Baseline evidence

The fastest useful baseline was a report-only read of RC3's routed, post-route
physical-optimization checkpoint:

`../../performance-rc3-timing-worktree/build/control/project/bitnet_control.runs/impl_1/system_wrapper_postroute_physopt.dcp`

Vivado 2025.2 reopened the placed and routed checkpoint and generated the
reports in `build/rc4-baseline/`. At its original 10 ns clock,
the report shows WNS +0.268 ns and WHS +0.012 ns. The first setup path is in
grouped attention QK: `scale_partial_reg[significand][7]` to `errors_reg[2]`,
with a 9.452 ns data path, 29 logic levels, and 5.821 ns of route delay. The
top 100 paths also cluster in MVM scaling, attention softmax and weighted-V,
vector arithmetic, and LM-head rounding. See [the full top-100 path report](../build/rc4-baseline/critical-100-10ns.rpt)
and [the timing summary](../build/rc4-baseline/timing-10ns.rpt).

These numbers describe the RC3 100 MHz implementation. They identify long
path families for repair; they do not predict RC4's 250 MHz timing. Vivado
marks the checkpoint's generated-clock `PERIOD` property read-only, so changing
that property is not a valid retiming method. Use the actual RC4 clock
configuration for full-chip synthesis and routing before making a closure
claim.

## RC4 changes and focused checks

RC4 pipelines shared FP32 round/add operations in `bitnet_fp32_pkg`, vector
arithmetic and cascade accumulation, QK products/sums and score scaling,
softmax and weighted-V arithmetic, RoPE pairs, projection scaling, LM-head
rounding, and FMA. The QK issue schedule now spaces dependent row updates to
preserve accumulation order. The tested circuits use the shared package APIs;
the component runs below check functionality, not 250 MHz timing.

Bounded regression results reported for this candidate:

| Check | Result |
| --- | ---: |
| QK plus softmax, contexts up to 32 | 20 commands, 125 outputs passed |
| Weighted-V, contexts up to 32 | 11 commands, 79 tokens passed |
| Vector core quick corpus | 33 commands, 7,248 output beats passed |
| Cascade-sum quick corpus | 14 reductions passed |
| RoPE | 28,000 pairs passed |
| FP32 FMA | 7,824 cases passed |
| Projection scaling | 5,400 cases passed |
| LM-head rounding | 14,407 cases passed |

The first QK timing attempt reported -1.192 ns setup slack; the current QK
pipeline supersedes that RTL and its short functional regression passes. Its
second isolated route is -0.005 ns setup, +0.055 ns hold: still a timing failure. The
current six-stage LM-head rounding repair reports +0.228 ns setup and +0.055 ns
hold in isolation, after an earlier -0.444 ns setup result. Neither isolated
timing result is a full-chip result. FMA also passes isolated 4 ns routing:
+0.083 ns setup and +0.055 ns hold. These checks make no performance claim.

The vector and cascade quick checks and the short QK/softmax check can be run
from the RC4 worktree with:

```sh
PYTHONPATH=. .venv/bin/python tools/sim_vector.py --quick
PYTHONPATH=. .venv/bin/python tools/sim_cascade_sum.py --quick
PYTHONPATH=. .venv/bin/python tools/sim_attention_qk.py --softmax --max-tokens 32 --reference /home/kyle/fpga_transformer/build/reference/layer0_norm
```

The vector quick corpus exercises all five operations on small rows and once
at widths 2048, 2560, and 6912, with delayed streams, invalid descriptors,
marker corruption, and reset coverage. The cascade quick corpus samples
aligned widths through 6912, includes zero and constant rows, and checks
stalls, busy-command rejection, and active reset. Optional vector and cascade
reference inputs are bounded to 32 contexts by the quick modes. The weighted-V
check above was a separate 11-command run over 79 tokens; the existing general
weighted-V script has no `--max-tokens` option, so it is not listed as a quick
command here.

## Full-core synthesis

The transformer core synthesized successfully: 85,396 LUTs, 61,922 registers,
134 BRAM tiles and 1,197 DSPs. The same RC3 synthesis used 95,167 LUTs and
54,651 registers: RC4 trades 7,271 additional registers for 9,771 fewer LUTs
(10.3% reduction), without increasing DSP/BRAM use. Whole-chip placement and
routing are still required.

## Acceptance still required

The first full-chip synthesis completed successfully from the frozen RTL snapshot, using
`vivado -mode batch -source scripts/build_control.tcl -tclargs synth`; its log is
`build/rc4-full-synth.log`. Its 4 ns core synthesis diagnostic reports -4.468 ns
setup slack, led by RoPE coefficient rounding (8.267 ns path), divide/sqrt
rounding and projection descriptor validation. The second repair pipelines these paths; the first snapshot did
not enter a full route. Final acceptance still requires full-chip
implementation and routed setup/hold analysis. Repair the resulting
critical path families until setup and hold both pass at 4 ns. Then run the
board acceptance flow with prompts capped at 32 input tokens and compare
matched short-context output against RC3. Keep RC3 deployed until those full
chip and board checks pass.

Clock/build/memory host checks: 9 tests passed, including the 250 MHz clock receipt.

## Second repair snapshot

`c1c1ad8` splits RoPE coefficient rounding/CORDIC work, divide/sqrt input setup
and final rounding, and projection descriptor stride/span/address validation.
Checks passed: 2,048 RoPE coefficients at positions 0–31, 3,920 FP32 arithmetic
cases, 302 partition cases each for two/four ports, and 39 DMA commands each
for ordinary/RADIX3 weights. Rejected descriptors still issue no AXI traffic.

Core-only resynthesis completed with the unchanged 250 MHz block design and
AXI IP reused (`build/rc4-resynth-core.tcl`, log `build/rc4-resynth-core.log`).
Core area: 86,103 LUTs, 63,760 registers, 134 BRAM tiles and 1,194 DSPs.
Unplaced 4 ns setup slack improved from -4.468 to **-2.181 ns**; this is
a synthesis diagnostic, not a measured clock rate or board speedup.
The remaining longest paths were projection integer conversion, BF16 multiply,
softmax rounding, vector/reduction alignment and quantizer lookup setup.
The original core checkpoint/input receipt are saved in
`build/rc4-initial-synthesis/`. No RC4 bitstream has been deployed.

Additional short checks:

```sh
PYTHONPATH=. .venv/bin/python tools/sim_rope_coefficients.py --max-position 31
PYTHONPATH=. .venv/bin/python tools/sim_fp32.py --scale 4
PYTHONPATH=. .venv/bin/python tools/sim_matvec_partition.py --ports 4
PYTHONPATH=. .venv/bin/python tools/sim_radix3_matvec.py --dma --quick
```

## Third repair snapshot

`6a9b789` splits projection integer conversion, BF16 multiplication and
quantization into bounded elastic stages. Vector, reduction, RoPE-pair and
softmax arithmetic now separate alignment, addition, rounding shifts and packing.
Softmax registers BRAM operands before multiplication; RADIX3 stages column setup.

Short component checks pass: vector 33 commands/7,248 output beats; reduction
14 cases; QK/softmax 20 commands (maximum 32 tokens); RoPE 28,000 arithmetic
pairs; quantizer 3,200 cases; RADIX3 39 DMA commands and 10 direct matrices.
Projection/multiply checks cover 7,667/10,529 cases, including stalls and reset.
These are small arithmetic fixtures, not long model-context simulations.

Combined core resynthesis passed (`build/rc4-resynth-core-v3.log`): 85,267 LUTs,
65,900 registers, 127 BRAM tiles and 1,194 DSPs. Estimated 4 ns setup slack
improved again to **-1.737 ns**, led by the RoPE ROM-to-multiply path.
Full-chip placement completed (`build/rc4-implementation-v3.log`);
routing was deliberately stopped after the physical diagnostic below.
Next: inspect physical timing, apply needed repairs, then compare exact short
output and throughput on the board. RC3 stays deployed
until routed timing passes. No RC4 tok/s improvement has been measured yet.

## Staged follow-up (not in the running implementation)

Detached staging commit `2b4b71e` registers RoPE ROM/FMA inputs before their
products and removes an unnecessary quantizer ROM address error mux. Checks
passed: 2,048 RoPE coefficients (positions 0–31), 48,859 FMA cases, 109 short
exponential cases and 3,200 quantizer cases. Timing remains unmeasured.

V3's seven-BRAM reduction came from the quantizer coefficient ROM mapping to
LUT logic. Its data loaded and arithmetic checks passed; this is not an intended
BRAM optimization. The staged direct registered address may restore block ROM
inference; confirm the next synthesis rather than assuming it.

Keep the running RC4 source frozen. Inspect placed/routed critical paths, then
cherry-pick the staged repair and any evidence-driven changes for the next build.

Reusable bounded scale checks (6,043 scale / 4,625 multiply cases, both pass):

```sh
.venv/bin/python -m tools.sim_scale --quick
.venv/bin/python -m tools.sim_scale --multiply --quick
```

Board comparison fixtures are prepared locally from the existing audited
five-input/eight-output reference; no new model simulation was run. The matched
RC3 profile at eight prompt tokens is 3.6578 decode tok/s, TTFT 1.0271 s
(`docs/results/rc3-timing-board-2026-09-25/profile.json`). Compare exact prompt,
prefill and decode token IDs when RC4 is ready to deploy.

## First full-chip placement

V3 placed setup slack is **-2.442 ns** at 4 ns. Routing was deliberately
stopped once the next candidate was validated; no routed acceptance is claimed.
Worst families: RoPE coefficient ROM→multiply (6.116 ns); cross-channel AXI
backpressure (about 5.9 ns); radix-3 decoder ROM→dot DSP (5.433 ns); weighted-V
round preparation (5.867 ns); RoPE pair input selection→multiply (5.802 ns).
Most AXI/weighted-V delay is interconnect. These are placed estimates, not final
routed results.

The next isolated candidate adds full AXI register slices on all four DDR
master ports, plus staged RoPE/FMA operands and a radix-3 operand register.
`8f91f2c` (RoPE pairs) passed 28,000 arithmetic pairs using a five-token trace;
`f3c788b` (radix-3) passed 39 DMA commands and 10 multi-chunk/tail matrices.
The AXI slices must validate in the block design before the next full build.
Do not reuse the old BD-only synthesis shortcut after changing AXI topology.

## Current combined candidate

Branch `rc4` at `db55a40` includes all staged repairs above: RoPE generator/FMA
inputs, RoPE pair inputs, radix-3 decoded operands, and four DDR AXI slices.
Each slice registers both directions: W/R use Full mode 1 (one beat/clock),
AW/AR/B use supported Light mode 7 (one transaction/two clocks). Address and
response throughput is per burst; data throughput remains one beat/clock.
Vivado block-design validation passed with all four 128-bit interfaces, DDR
mappings, shared reset and 250 MHz clock preserved. Nine host clock/build/memory
checks passed using `python -m unittest`.

The old placed design is retained at `build/rc4-v3-control/`. Its route was
stopped intentionally at 13:55 PDT; it is neither a deployment nor a timing
pass. A fresh canonical full synthesis is running from the combined source:
`vivado -mode batch -source scripts/build_control.tcl -tclargs synth`, log
`build/rc4-full-synth-v4.log`. Next: check area/inference, implement at 4 ns,
then run the prepared short board checks after routed setup and hold pass.
RC3 remains deployed. No RC4 board throughput result exists yet.

V4 core synthesis passed: **82,650 LUTs, 66,739 registers, 134 BRAM tiles,
1,194 DSPs**. The quantizer coefficient ROM is again implemented in BRAM.
Estimated 4 ns setup slack is **-1.062 ns**, improved from -1.737 ns in v3.
Leading remaining paths are vector descriptor validation and FP32 rounding
preparation; delay is mostly estimated routing. Full synthesis is finishing
the rebuilt AXI infrastructure; physical timing remains unverified.

Full V4 synthesis completed successfully at 14:09 PDT. The unchanged canonical
implementation flow is now running with source-hash verification and the
4 ns setup/hold gate. The new combined QK/softmax integration check passed
20 commands and 125 probabilities, including stalls/reset and at most 32
context tokens (`v4-attention_probability_sim.json`).

## V4 physical result and next repair

V4 routed setup slack before post-route optimization is **-2.271 ns**, hold
**+0.011 ns**. This fails the 4 ns target; RC3 remains deployed. The worst
path crosses matvec write readiness, result packing/scaling, dot pipeline
backpressure and read readiness (6.117 ns, 71% routing). A small two-entry
output FIFO is being checked to break that combinational feedback chain.

Staged repair `7832c94` pipelines quantizer maxima, weighted-V add ordering
and output conversion, vector descriptor validation, and LM-head operands.
Bounded arithmetic, DMA, LM-head and attention checks passed; source-hashed
receipts are staged in `docs/results/rc4-pipeline-2026-09-25/v5-*.json`.
No RC4 throughput improvement is claimed until routed timing and short board
checks pass. All attention contexts and board prompts stay at 32 tokens or less.

The FIFO and pipeline repairs are now combined on `rc4` at `9b23a33`.
Both single-DMA quick suites passed 39 commands; a bounded four-port shared
quantization check passed 58 commands with exact outputs and randomized AXI
stalls/faults/reset. Its copied testbench relaxed only an obsolete exact-cycle
assertion for invalid descriptors; zero AXI traffic and error checks remain.

V4 post-route optimization was stopped deliberately after the failed routed
checkpoint was saved; it remained below -2 ns. The frozen implementation and
input hashes are at `build/rc4-v4-implementation/`. V5 reuses unchanged BD/IP
synthesis, rebuilding the modified RTL and top level before another 4 ns route.
No long-context tests, deployment, or measured RC4 speedup yet.

V5 synthesis completed at 14:51 PDT. No V5 route was launched: core timing
identifies remaining QK scaling, vector normalization, softmax, FMA and RoPE
round-preparation paths. The initial QK/vector follow-up (`0387038`) passed
20 QK commands/125 scores and 47 quick vector DMA commands. Additional splits
are staged only for the measured same-family paths; preserve exact accumulation
order, pipeline tags and stall behavior. The four-port shared-quant quick test
is now reproducible directly with `python -m tools.sim_radix3_matvec
--parallel-dma --ports 4 --shared-quant --quick` (58 commands).

## 200 MHz candidate

The assembled RTL at `aa18074` passed 20 combined QK/softmax commands and
125 probabilities, plus 47 quick vector DMA commands. User retarget commit
`85f4e3b` sets the shared hardware/PS clock metadata to 200 MHz. Rebuild from
`scripts/build_control.tcl -tclargs synth`; do not reuse the prior 250 MHz BD.
The prior project is preserved at `build/rc4-v5-control/`.

A small scratch audit found that module-reference OOC synthesis has no explicit
clock constraint. Post-synthesis 4 ns diagnostic reports remain estimates, and
top-level implementation applies the real generated clock. No unproven hook
change was included; a future build-flow improvement can add a tested OOC
constraint without creating a second clock in the stitched implementation.

## Short board acceptance

SSH to `ubuntu@kria.local` was reverified with the shared socket; FPGA state
is `operating` and the RC3 installation/model files remain present. After
routed timing review, package and deploy the candidate with the existing
`package_control` / `kria_control` flow, then run the clock/control smoke test
and five-input-token autonomous reference fixture. Use `generation_profile
--contexts 8 --decode-tokens 8 --repeats 2` for repeatability and matched RC3
comparison: prefill ID 9906; decode IDs `[0,2650,649,358,7945,499,3432,30]`.
The RC3 decode baseline is 3.657783 tok/s and TTFT 1.027067 s. Confirm the
reported/measured hardware clock is 200 MHz. Archive exact output, host wall
time, power and timing evidence before building/verifying the offline release.
All input prompts stay below the 32-token cap. No RC4 board pass is claimed yet.

V6 200 MHz core synthesis passed: **83,892 LUTs, 69,739 registers, 134 BRAMs,
1,194 DSPs**. The 5 ns post-synthesis estimate is **+0.461 ns setup**, zero
setup violations. This is OOC estimated timing with no physical clock-tree
skew; it does not establish routed closure. The remaining AXI/IP synthesis
is finishing before the canonical full implementation.

Canonical V6 full synthesis passed at 15:15 PDT on 2026-09-25, including
the rebuilt 200 MHz clock and AXI infrastructure. The source-verified
implementation launched immediately afterward. No routed or board acceptance
result exists yet; keep the source frozen until this candidate is assessed.

Placed V6 audit confirms the physical clock tree targets **5.000 ns / 200 MHz**
from the 10 ns PS input, with no unconstrained endpoints. Placed WNS is
**-0.085 ns**, TNS -0.335 ns, four failing endpoints, all on a control/descriptor
path from sequence control to grouped attention. The subsequent early routing
estimate has positive setup (+0.095 ns) but pending hold repair; neither report
is final timing acceptance. Continue the live route without RTL changes.

## Explicit setup-margin candidate export

The canonical flow rejected V6 at -0.208 ns setup; hold (+0.010 ns), pulse
width (+1.000 ns), and constrained endpoints pass. Preserve that report.
The opt-in candidate path checks the unchanged source hashes and actual
clocks/slacks, exports the existing routed bitstream/XSA, and records the
exception in the firmware manifest:

```bash
vivado -mode batch -source scripts/export_control_candidate.tcl -tclargs 0.25
.venv/bin/python -m tools.package_control --allow-negative-setup-ns 0.25
```

Default packaging still requires timing closure. The opt-in limit cannot exceed
5% of the clock period; negative hold/pulse-width slack and unconstrained
internal endpoints are rejected. Fifteen focused packaging/build/clock tests
passed. The RC3 installation is retained for rollback. Board validation remains
required before accepting this candidate as the working release.
