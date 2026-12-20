# RC6 AXI-validation candidate: final routed build

Build `performance-rc6-axi-validate`, launched 2026-10-07 at 11:40 PDT for
250 MHz PL / HP interfaces. The recorded source revision is `47d803d`; the
frozen build-input manifest is archived here. No board deployment or RC6
throughput result was produced.

Vivado 2025.2 completed route, post-route physical optimization, and bitstream
generation. The bitgen output was 7,797,826 bytes. The outer build script then
failed its strict timing gate with `Timing failed: WNS=-0.829 WHS=0.003`.
This is a real build-gate failure even though bitgen completed. Setup also
misses the requested -0.20 ns limit by 0.629 ns. Hold and pulse-width checks
remain positive.

| Final post-route result | Value |
| --- | ---: |
| WNS / TNS | -0.829 ns / -4223.842 ns |
| Setup failing endpoints | 16,147 / 332,628 |
| WHS / THS | +0.003 ns / 0.000 ns |
| Worst pulse width / total pulse slack | +0.500 ns / 0.000 ns |
| CLB LUTs / registers | 95,475 / 81,808 |
| BRAM tiles | 136 / 144 |
| DSPs | 624 / 1,248 |

The final critical path runs from `grouped_attention.attention.FSM_sequential_state_reg[0]`
to `grouped_attention.attention.core.qk.head[0].qk.query_reg[305]/CE`. It has
4 logic levels, 4.418 ns data delay, and 87.8% route delay. The path moved from
the preliminary routed worst path, which crossed the matvec result FIFO count
into the attention slice, to QK query enable after post-route optimization.

`timing.rpt` and `utilization.rpt` are the outer build's final Physopt-postRoute
reports. `timing-summary-postroute-physopted.rpt` is the implementation run's
matching final summary; `critical-path.txt` preserves its worst-path excerpt.
The run log reports post-route DRC with zero errors; the bitgen run reports one
critical warning and zero errors. No negative-setup export or deployment was
attempted. Preserve RC5 as the accepted board rollback.
