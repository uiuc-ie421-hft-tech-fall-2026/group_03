# FMA normalization pipeline for frequency headroom

The four-port head's full routed worst setup path was softmax exponential
FMA product-to-alignment: 9.623 ns, including 6.838 ns of routing and 22 logic
levels. This experiment registers normalized significands/exponents before
choosing the major operand and shifting the minor operand with sticky bits.
Product, bypass semantics, aligned addition and final round-to-nearest-even
are unchanged. It adds one cycle per FMA and therefore thirteen cycles to
a regular exponential; it needs a higher clock to justify that latency.

48,859 FMA cases match independent native fmaf exactly, including cancellation,
subnormals, exceptional values, output stalls and reset at every stage.
169,359 exponential cases pass the pinned arithmetic contract and checkpoint
probability audit. The exp(-1) held-result check takes 796 ns at 100 MHz.
The first exponential run reached the old fixed ten-million-cycle suite
watchdog with no reported numeric mismatch. Its bound now scales with case
count (128 cycles/case plus reset overhead); the rerun completes successfully.

An isolated baseline/candidate 125 MHz place-and-route comparison is running.
The baseline already passes in isolation; sparse placement is not proof that
the complete accelerator closes 125 MHz. Accept this change only after full
fit/timing and matched board throughput show a benefit. It is not deployed or
included in the currently synthesizing combined candidate.

Reproduce arithmetic with tools.sim_fp32_fma and tools.sim_exp_negative.
For the timing comparison, write the original fp32_fma.sv from 2a2c46b to
build/fma-frequency/baseline.sv, then run scripts/route_fma_frequency.tcl.
The script limits threads and compares both variants under the same 8 ns
clock. No PS clock or DDR timing is changed by this isolated experiment.

The isolated 125 MHz route comparison completed. Baseline setup/hold is
+0.307/+0.105 ns; the new pipeline is +1.339/+0.055 ns. Resources change
from 2,232 LUTs / 374 registers to 2,262 LUTs / 532 registers, with two DSPs
in both. This supports a full-design 125 MHz experiment but does not prove
full timing closure or a speedup. Reports and checkpoint hashes are archived.
