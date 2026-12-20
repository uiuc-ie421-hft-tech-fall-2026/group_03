# RC6 round-append core synthesis stop receipt

- Candidate RTL commit: `6591a02cb12d53220da3efce599c5f2cbe52918d` on `performance-rc6-round-append`; later branch commit `5c9658a` is documentation-only. Full source-input hash manifest is archived beside this receipt.
- Device/tool: KV260 `xck26-sfvc784-2LV-c`, Vivado 2025.2.
- Core `system_control_0` synthesis completed with 0 errors, 0 critical warnings, and 72 warnings. Resources: 94,887 LUT / 73,806 FF / 134 BRAM / 612 DSP. Compared with the preceding weight-buffer core (91,460 LUT / 73,377 FF / 136 BRAM / 612 DSP), this is +3,427 LUT / +429 FF / −2 BRAM / same DSP.
- Vivado emitted `Synth 8-6849`: the `generation/tokens_reg` block-RAM style is infeasible and synthesis falls back to LUTRAM. The memory report lists `tokens_reg` as 4K × 17 mapped to RAM64M8 × 384. The full synthesis log and focused excerpt are included.
- The owner intentionally stopped the candidate after this core area regression, before top-level `synth_1` completed and before placement/routing/bitstream generation. This is **not a timing failure**; there is no final timing result or route gate for this candidate.
- Next repair: add an explicit single-write-port mux for append writes and verify the intended 2-BRAM mapping with bounded OOC synthesis before any new full build.

The receipt preserves the actual stopped-before-routing outcome; core synthesis passing does not mean the full candidate passed.
