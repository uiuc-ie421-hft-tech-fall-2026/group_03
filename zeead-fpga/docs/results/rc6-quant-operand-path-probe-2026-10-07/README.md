# Quant-operand post-route path-family probe

Read-only timing probe of the completed post-route-physopt checkpoint for RTL
`c7f9dc2` (250 MHz). The probe exited 0. Its Tcl and Vivado log, the 30-path
critical report, and grouped endpoint-family listing are preserved here.

The leading distinct path families include:

- Vector `fp32_pack_round`: WNS −0.747 ns.
- MVM `result_addr` to `errors`: −0.744 ns.
- Reset to coefficient BRAM enable: −0.740 ns.
- Vector product path: −0.732 ns.
- Generation state to head-partition `busy`: −0.723 ns.
- Weighted-V pack path: −0.702 ns.

`source-families.tsv` was built from the top 2,000 setup paths by removing
numeric bit indices from each source-to-destination pair. It reports the first
path for each resulting family; this is a useful distinct-family sample, not
exhaustive coverage of all potentially critical path families.

Based on these reports, the selected next architecture experiment is a shared
`fp32_pack_round` combinational carry/exponent restructuring, isolated from
base `0386374`. The intended change preserves precision and latency. This is a
candidate selection only; it makes no timing-gain claim. No RTL from that
experiment is included in this receipt.
