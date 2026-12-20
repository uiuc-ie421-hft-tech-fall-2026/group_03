# RC6 combined candidate post-placement timing

RTL `74ce7a3`, 250 MHz; read-only probe of the completed post-physopt
checkpoint, 2026-10-07. **Intermediate estimated timing, not final routing.**
WNS −0.446 ns, TNS −247.267 ns; setup allowance remains −0.20 ns.

Worst path: softmax reciprocal register to normalization multiply partial
significand: 4.317 ns data, 3.434 ns logic (79.5%), 0.883 ns routing,
11 logic levels including DSP cascade. Next source families include RoPE
round preparation (−0.404 ns) and frequency multiplication (−0.362 ns).
The earlier live descriptor and DDR diagnostic paths are no longer the worst.

One two-thread probe completed normally. The full implementation continues
unchanged; final routed evidence must decide acceptance or the next repair.
No board validation or throughput claim follows from this report.
