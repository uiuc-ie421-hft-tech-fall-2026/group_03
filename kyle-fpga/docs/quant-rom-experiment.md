# Quantization ROM storage experiment

The coefficient ROM has 16,512 entries: 128 ordinary banks of 128 entries,
plus one 128-entry floor-regime bank. The replicated projection synthesis
maps each original ROM to 15 RAMB36 blocks. This experiment separates the
ordinary 16K entries into block ROM and the final bank into distributed ROM.
Both initialize from the unchanged `quant_coeff.mem`; no numerical table,
scale, address validation or pipeline stage is changed.

Element simulation passes 2,319,576 independent cases, including 111,360
checkpoint-reference elements, with backpressure, tags and reset. Vector
simulation passes 54 cases containing 153,664 elements (35 reference vectors),
including invalid dimensions and reset during load/output. Source-bound
receipts are in `results/quant-rom-2026-09-20/`.

```bash
.venv/bin/python -m tools.sim_quant --reference build/reference/layer0
.venv/bin/python -m tools.sim_quant --vector --reference build/reference/layer0
```

Four-port standalone synthesis passes and reduces BRAM from 166 to 136
tiles (30 saved), with LUTs changing from 35,274 to 35,507 and registers from
14,928 to 14,961; DSP use remains 19. The coefficient ROM itself falls from
15 BRAM tiles to 7.5 per child. These include the registered test boundary and
are not routed utilization. The complete accelerator still does not fit by
simply replicating these engines: only eight BRAM tiles would remain for all
other stages. Shared activation preparation/storage is still needed.

Full four-port DMA and layer numerical regression are running. Physical
timing remains unverified; no board has been changed for this experiment.
