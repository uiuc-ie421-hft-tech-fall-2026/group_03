# Final grouped-DMA critical paths

Read-only Vivado 2025.2 probe of final post-route-physopt checkpoint for RTL `e79d3ec`, two threads, exit 0. Samples worst 2,000 setup paths (one per endpoint); numeric-index-stripped source/destination families are not exhaustive. Detailed report includes 30 paths.

Top distinct families: QK accumulator selection into FP32 ordering −0.340 ns; global reset into radix3 ROM enable −0.337 ns; vector FP32 ordering −0.337 ns; head writer busy into AXI slice −0.337 ns; head finalizer memory addressing into pair sums −0.336 ns. Matvec busy to QK initialization remains −0.335 ns.

Next bounded trials: exact parallel exponent-distance computation in shared FP32 ordering (no new cycles); registered LM-head finalizer operand reads (+10 finalization cycles, verify sustained row cadence); ungated internal radix3 ROM reads during reset while preserving externally reset-gated ready/valid. Invalid payload during reset is not a valid output. Check downstream qualification before accepting that change.

Other control/fanout families remain unresolved. No board deployment, timing acceptance, or measured throughput improvement.
