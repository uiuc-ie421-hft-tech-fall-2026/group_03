# Attention full-design build

The completed build uses `scripts/build_control.tcl` and the source set committed
as `d42217e`. Routed timing passes at 100 MHz: WNS +0.308 ns, WHS +0.011 ns,
zero failing endpoints. Utilization is 39,168 LUTs, 24,275 FFs, 45 BRAM tiles
and 45 DSPs. The source/artifact receipt and firmware package verify, and the
package manifest matches the installed firmware on Kria.

The design is deployed as `/dev/uio4` at `0xa4000000`, with capabilities `0x3ff`.
It passes control/IRQ and 67 dot packets, 207 attention fixtures, 14 rejected
attention descriptors, 24 DDR commands, 82 scratch vector/RoPE fixtures, and
128 scratch matvec fixtures, 20 resident normalization and 112 resident matvec
fixtures. Full model verification and the final readback after the expanded
prefix-attention suite pass. [Deployment evidence](results/attention-deployment-2026-09-11.json)
contains timing, utilization, firmware/source hashes and every physical record.

## Reviewed generation warnings

- `BD 41-3281`: PS and control have SmartConnects on both sides, so Vivado
  cannot automatically configure them from endpoints. The Tcl explicitly sets
  PS HPM0 and HP0–HP3 to 128 bits. The control slave is 32 bits and the DMA
  masters are 128 bits; SmartConnect handles the control width conversion.
- `BD 41-237`: HP `ARUSER/AWUSER` width is one while the DMA masters expose no
  user signals. Inspection of generated `system.v` confirms all eight
  `saxigp2`–`saxigp5` user inputs are tied to `1'b0`. This intentional tie-off
  is accepted for this design; no transaction-specific user metadata is used.
- The `xlconcat` deprecation notice is accepted for the pinned Vivado 2025.2
  flow. Its one-input instance carries the single control IRQ into PS IRQ0.
  Replacing the supported instance is not required for this deployment.

The earlier critical warnings from writing read-only interface properties are
removed at their source. The control-module synthesis log reports zero critical
warnings/errors. Constant-output and unused-port synthesis warnings alone do
not establish full-design correctness: require routed timing, a matching build
receipt, and the complete physical regression after deployment.

Build log: `build/attention-control-build-console.log`. The completed build is
bound by `build/control/build-receipt.json`; future rebuilds invalidate that
receipt at launch. Do not restart a live Vivado job because a polling call
times out.
