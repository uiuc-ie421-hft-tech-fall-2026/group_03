# RC4 physical acceptance checkpoint

200 MHz candidate, routed setup -0.208 ns / hold +0.010 ns. Accepted for
short board validation under the explicit setup-margin allowance; not timing-closed.

- Autonomous five-case test passed: exact token IDs and all three hidden-state
  captures, pause/resume, second prompt, clear, full model integrity before/after.
- Matched RC3 comparison passed for both eight-input-token repetitions.
  RC4: **6.460 tok/s**, **0.608 s TTFT**; RC3: 3.658 tok/s, 1.027 s TTFT.
  Decode improvement: **76.6%**. No long-context testing this round.
- INA260 VCC_SOM decode mean: about 5.07 W (PS/PL/DDR, not wall power).
- Matching Vivado source/artifact/package verification passed via
  `scripts/open_control_project.sh --verify-only`.

Raw results, comparison and firmware identity are adjacent. The development
model directory initially contained an obsolete ABI1 image; it was preserved
as `~/bitnet/build/model-abi1-before-rc4`. The test uses the verified ABI2 RC3
model image through `~/bitnet/build/model`. No model weights were changed.

Fresh offline RC4 installation and launcher acceptance **passed**. All 1,468
archive members verified on Kria; all 15 pinned packages installed offline.
The launcher initialized the FPGA (200.009 MHz), passed 1,024 MMIO roundtrips,
reloaded/read back all 1,076,318,208 model bytes, produced two exact RC3 Hello
replies across `/reset`, printed statistics, and exited cleanly with `/quit`.
Launcher decode: 6.482 / 6.476 tok/s; TTFT 0.608 s. Cold first-launch model
validation took 216.9 s; subsequent launches can reuse the verified resident
model on the same boot. Cold startup is excluded from response timings.

Run on Kria: `cd ~/bitnet-v1-rc4 && ./chat.sh`. RC3 remains in
`~/bitnet-v1-rc3` for rollback. Archive source `ef6128b`; SHA256
`2b5614178cbc96007ccf6dff63cc7b5c782687699fbaefdccd78d2d50a061cd0`.
Acceptance is recorded separately from the archive's packaging checkpoint.
See `release-acceptance.json`, `rc4-launcher-chat.json` and `chat-model-load.json`.
