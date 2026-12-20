# RC6 weight-buffer full implementation receipt

- Candidate RTL commit: `74ce7a36d6c42328029f8bfb747ac5848b9101c0` (`performance-rc6-weight-buffer`, weight buffer + divider + layer admission fixes). The build input hash manifest is archived here. Subsequent branch commits during the build were documentation-only; no RTL/test/script inputs changed.
- Device: Xilinx KV260 / `xck26-sfvc784-2LV-c`, speed grade `-2LV`, Vivado 2025.2.
- Clock: PL input 100 MHz (10 ns); generated control clock 250 MHz (4 ns), from `clock.json`.
- Core synthesis resources: 91,460 LUT / 73,377 FF / 136 BRAM / 612 DSP (see the synthesis receipt in the adjacent branch history). Final routed/post-physopt utilization: 95,202 LUT / 82,524 FF / 136 BRAM / 612 DSP.
- Terminal result: `route_design`, routed DRC and bitstream generation passed; the outer strict timing gate failed. Exact gate and final critical path are in `gate.txt` and `critical-path.txt`.

Final post-route timing: WNS −0.593 ns, TNS −950.635 ns (7,036 failing setup endpoints); WHS +0.005 ns, THS 0 (no hold failures); pulse-width WNS +0.500 ns (no pulse failures); no unconstrained paths. The setup requirement is no worse than −0.20 ns, so this build misses by 0.393 ns. Bitgen success does not make the design timing-accepted. No export or board deployment occurred.

Archived reports include the outer gate timing report, standard routed and post-route-physopted timing summaries, final utilization, route status, routed DRC and methodology, power, generated clock, and build input hash manifest.

The next candidate branch is `performance-rc6-round-append`, RTL `18f17e3` (documentation receipt `6a93a9b`), with exact RoPE and generation-append fixes based on `20b7f11`.
