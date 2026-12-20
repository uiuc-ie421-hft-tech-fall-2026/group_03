# Context-length and SOM power benchmark

The current SLEEF firmware measures **1.551/1.397/0.999 decode tokens/s** at
8/32/128 prompt tokens, with first-token times of 3.387/14.011/73.601 seconds.
Both repeats agree, and all 27 distinct choices pass the independent CPU audit
through position 135. [Fresh timing summary](results/sleef-physical-2026-09-12/context-summary.json)
and [audit receipt](results/sleef-physical-2026-09-12/context-reference/context-results.json).
The first 512-token run measures 0.46647 decode tokens/s and passes all nine
CPU/exact-head choices; both physical repeats match and final full model readback passes.
No near-DDR-limit performance is established.

## Historical parallel-head measurements


On 2026-09-12, all six physical runs passed transport invariants and repeated
output-ID comparisons (54 outputs total). The deployed parallel-head firmware
remained unchanged. A subsequent [independent CPU audit](context-reference-audit.md)
finds a token divergence in the 128-token case at position 133; repeat agreement
therefore does not establish numerical correctness for that case. Mean rates/latencies across two runs are:

| Prompt tokens | Decode attention lengths | Prefill + overhead tokens/s | First token (s) | Decode tokens/s | Prefill SOM W | Decode SOM W |
| --- | --- | --- | --- | --- | --- | --- |
| 8 | 9–16 | 2.549 | 3.364 | 1.562 | 3.724 | 3.822 |
| 32 | 33–40 | 2.348 | 13.854 | 1.413 | 3.660 | 3.774 |
| 128 | 129–136 | 1.785 | 71.945 | 1.024 | 3.588 | 3.650 |

The two-second idle baseline averaged 3.342 W (20 samples). All 2157 power reads
succeeded. Power columns pool samples from both runs; the timing columns average
the two per-run measurements. These short sampled measurements are not a
thermal steady-state or energy-efficiency characterization.

The head stayed at about 225.735 ms. Continuation slowed with context, making
context-dependent decoder work the next profiling target. [Counter inventory and measurement plan](performance-measurements.md) explain
what the existing physical counters can establish. Stage counters and
stall/utilization measurements are still needed to attribute that cost to
specific engines. Do not extrapolate these rates to context 4096 or infer CPU
numerical agreement from repeated IDs.

[Raw timing, tokens and power samples](results/context-power-2026-09-12/context-power-profile.json)
and [source/deployment provenance](results/context-power-2026-09-12/provenance.json)
are archived with the [before](results/context-power-2026-09-12/profile-before-model.json)
and [after](results/context-power-2026-09-12/profile-after-model.json) model receipts.
Both verify the full 1,179,783,168-byte resident image and all 542 source tensors
on the same boot. The benchmark exited normally and cleared its context.

Run on the deployed KV260 from `/home/ubuntu/bitnet`, after loading and verifying
its model. `tools.kria_control push-chat` installs the profiler together with the
chat transport and pinned Python dependencies.

```bash
sudo python3 tools/board_model.py verify build/model --results build/profile-before-model.json
sudo .chat-venv/bin/python -m tools.generation_profile --results build/context-power-profile.json
sudo python3 tools/board_model.py verify build/model --results build/profile-after-model.json
```

The default benchmark uses 8-, 32- and 128-token synthetic prompts, each repeated
twice from cleared context. It starts with the eight token IDs of formatted
`Hello!`, inserting period tokens after the user-role prefix to reach each
length. It requests one output to measure prefill and time to first token, then
up to eight continuation outputs. EOS ends a command normally; the report uses
the actual output count and skips continuation if the first output is EOS.
Repeat agreement checks determinism, not independent CPU numerical correctness.
Use `--contexts`, `--decode-tokens` and `--repeats` to change the workload.

Time to first token and decode throughput use the C transport's monotonic wall
clock around a generation command; model loading, model verification, prompt
append and tokenization are excluded. Prefill time subtracts the single hardware
head invocation from the first command's wall time. It retains controller,
interrupt and PS observation overhead and is labeled `prefill_plus_overhead`;
it is not a pure decoder-kernel measurement. The separate head cycle count is
safe at current head latency. The generation cycle register wraps after 42.95 s
at 100 MHz, so it is retained as raw evidence but not used to calculate rates.

Power is sampled at 10 Hz from `ina260_u14/power1_input`, with a two-second idle
baseline. The board's IIO device maps to INA260 at I²C address `0x40`, monitoring
VCC_SOM according to [AMD DS986](https://docs.amd.com/r/en-US/ds986-kv260-starter-kit/Power-and-Electrical).
The [Linux hwmon ABI](https://www.kernel.org/doc/html/v5.15/hwmon/sysfs-interface.html)
reports power in microwatts. Values cover the combined SOM supply, including
PS, PL and DDR; they are not isolated FPGA power or wall-input measurements.
The tool only reads the sensor. Sampling cadence and phase boundaries introduce
roughly one sample interval of uncertainty, and sysfs cadence does not establish
the sensor's internal conversion rate. Idle sampling includes an open transport
and power-sampling thread. Phase means/min/max and raw timestamped samples are
retained, with read failures causing an unsuccessful result.

The report is saved after each case and on exit. Successful results require all
transport status/context invariants and repeated output IDs to match. The
transport drains active PL work before releasing its lock on frontend exit and
clears retained context. Run physical clients serially and preserve before/after
model receipts alongside the report. Larger-context correctness, full-capacity
behavior, and detailed stage/stall instrumentation remain separate work.
