# Repaired round-append post-placement probe

RTL `eb1112c`, 250 MHz; one completed two-thread read-only checkpoint probe.
Intermediate post-physopt WNS −0.549 ns, TNS −451.643 ns. Routing continues;
this is not final timing or board evidence.

Worst path: softmax reciprocal→normalization multiply partial, 4.402 ns data,
3.427 ns logic (77.9%), 0.975 ns route, 11 levels including DSP cascade.
Other leading families include generation→head command acceptance (−0.516),
head child descriptor control (−0.503), weighted-V rounding (−0.503),
softmax exponential FMA multiplication (−0.492) and softmax add alignment
(−0.481). The repaired RoPE rounding and token RAM write paths are no longer
at the head of this report. Final routed timing still governs acceptance.
