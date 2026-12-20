# Resident projection scales for PL layer sequencing

`matvec_dma.sv` now accepts `cmd_scale_from_ddr` and `cmd_scale_addr`. With the
flag set, it reads one aligned 128-bit beat before activation or weight DMA and
uses bits 15:0 as the BF16 weight scale. The immediate `cmd_weight_scale` value
is ignored. The existing reader is reused, so this needs no additional AXI port.

The resident mode requires BF16 output. The complete 16-byte scale beat must
fit the model portion of reserved DDR, and the output span must not overlap it.
The scale address must be 16-byte aligned; packed model scales are page-aligned
BF16 scalars followed by padding. The remaining 112 bits of the beat are ignored.
The address/flag latch with the command. With resident mode disabled, the scale
address is ignored and existing immediate-scale behavior is preserved.

A scalar RRESP or RLAST error drains that one read, sets the existing AXI-read
error bit, and completes before starting activation, matrix or output traffic.
Read counts include the scalar beat on both success and failure. A new command
can retry without an intervening ACK. Nonfinite scale values retain the existing
scaler behavior: arithmetic completes with the scaling error flag and invalid
results. Global reset must also reset/drain the AXI peer.

The public control block currently ties the new mode off, preserving its
existing register interface. The forthcoming internal PL layer sequencer will
drive resident mode. This feature is simulated and synthesized but not deployed.

## Generated layer tensor addresses

`tools.gen_model_spec` and `tools.pack_model` emit `bitnet_layer_pkg.sv` from the
same model layout. It provides the first layer's offset, layer stride, all four
norm-weight offsets, all seven projection weight/scale offsets, and embedding /
final-norm offsets. The generator validates shapes, formats, sizes, alignment,
model bounds and identical placement across every decoder layer.

The layer sequencer forms a tensor address as reserved-DDR base plus
`LAYER0_OFFSET + layer * LAYER_STRIDE_BYTES + member_offset`. The current stride
is 17,436,672 bytes. No separate hand-maintained address table is needed.
Tests compare all 540 decoder tensor addresses to the manifest and reject
offset, shape, format and size drift.

```bash
.venv/bin/python -m tools.gen_model_spec --check
.venv/bin/python -m tools.sim_matvec --dma --checkpoint .cache/model/model.safetensors
.venv/bin/python -m tools.sim_matvec --checkpoint .cache/model/model.safetensors
.venv/bin/python -m tools.sim_dot --control --checkpoint .cache/model/model.safetensors
```

The DMA suite passes 113 commands. Every BF16-output fixture is checked in both
immediate and resident scale modes, with a deliberately wrong immediate value
and poisoned unused scale-beat bytes. Seven added native BF16 cases use actual
checkpoint scales and selected weight rows from all layer-0 projection types.
Coverage includes scalar-read faults with untouched output, malformed scalar
descriptors, exact model endpoints, output/scale overlap, latching, retry,
disabled-address behavior and reset during the scalar read.

The core passes 59 matrices / 294 row results; integrated control passes its
register/IRQ/DDR/MVM/vector/attention checks and 67 dot packets. All 26 host
tests pass. Standalone matvec synthesis estimates WNS +0.670 ns at 100 MHz,
using 6635 LUTs, 2670 FFs, 34 BRAM tiles and two DSPs. This is not a routed
full-design or physical-board result. [Evidence](results/matvec-resident-scale-2026-09-11.json).

Next implement the complete PL layer sequencer, using these addresses/scales
and the verified vector, RoPE, matvec and multi-head attention paths. Integrate
engine ownership and MMIO arbitration before the next full build/deployment.
