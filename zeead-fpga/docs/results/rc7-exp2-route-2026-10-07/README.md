# RC7 exp2 full-route result

The two-engine exact-softmax candidate completed full implementation through route, post-route physical optimization, and bit generation on 2026-10-07. The netlist is fully routed: all 199,891 routable nets are fully routed with zero routing errors. Routed DRC reports warnings only (454 DPIP-2, 15 DPOP-3, 20 DPOP-4; no critical warnings or errors).

At the 245 MHz control clock (4.082 ns), final WNS is −0.161 ns, TNS −58.280 ns, with 1,059 setup endpoints failing strict zero-slack timing. Hold slack is +0.001 ns, pulse-width slack +0.541 ns, and there are zero unconstrained internal endpoints. The project’s strict zero-setup-slack check therefore returned exit status 1 after bitgen completed successfully at 23:53:56 PDT. WNS is within the accepted −0.20 ns setup allowance, so the candidate is eligible for board testing under that allowance. It is not timing-closed and has not been board-validated. Export is still pending; no deployment is evidenced here.

The worst reported path is vector-core `square_lane_reg[0]` to `square_partial_reg[significand][47]`, at −0.161 ns. Final utilization is 98,396 CLB LUTs, 85,353 CLB registers, 136 BRAM tiles, and 614 DSPs.

The archive includes canonical and run-local timing/resource reports, routed DRC and route-status reports, the implementation log, full console/build logs, the 76-entry frozen input manifest, and checkpoint SHA256 values in `evidence-summary.json`. Checkpoint files are not copied. The frozen manifest SHA256 is `ed35b9ea74b01029998f3463dbeab6be32d3bde3fe1e57319f7353b66ec38fad`; all 76 manifest paths were present and matched their recorded hashes at archive time. The exp2 softmax RTL SHA256 also matches its frozen manifest entry.
