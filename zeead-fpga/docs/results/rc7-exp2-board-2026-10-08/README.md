# RC7 exp2 board results

The exp2 firmware was exported, packaged, deployed, and passed smoke. Its autonomous board check passed all five exact token segments with zero errors. Three 5,120-byte hidden-state captures matched exactly (SHA256 `f619b8f6ed8b17983c7fd6a858a61ccafc4e6db085a14f3d6b640d543bd289c8`). Full model integrity verification passed around that check for all 542 tensors and 1,076,318,208 bytes. The original correctness receipts and deployment manifest remain archived here.

The first exp2 profile was collected while unattended OS upgrades were active. Those original records remain under their contended filenames and are invalid for performance comparison. The later clean profile and an RC6 firmware recheck were collected after the host upgrade process had stopped; they are the matched comparison reported below.

## Clean matched decode profile

At 245 MHz, each profile used the same synthetic prompt IDs for contexts 8 and 32, two repeats per context, and eight generated tokens per decode command. RC6 was loaded by swapping only the FPGA firmware; the PS binaries and profiling tools stayed the same. Both profiles ran in boot `8585327c-e55d-47ba-b5ca-ae77b0dc720b`, passed their telemetry checks, and had zero stage-sampler read errors. Every repeat produced the same eight-token sequence, `[0, 2650, 649, 358, 7945, 499, 3432, 30]`, on both designs; each repeat also passed its profile repeat-equality check.

| Context | RC6 mean tok/s | RC7 exp2 mean tok/s | Change |
|---:|---:|---:|---:|
| 8 | 9.28693 | 9.47851 | +2.06% |
| 32 | 8.02259 | 8.47245 | +5.61% |

These are means of two host-command decode measurements per context, with host overhead retained. They remain below the 13.265 tok/s goal. The matched useful-weight bandwidth estimate is 10.183 GB/s at context 8 and 9.102 GB/s at context 32 for exp2, versus 9.977 and 8.619 GB/s for RC6. The target is 14.25 GB/s. The numerator is 1,074,216,960 useful weight bytes per generated output (one projection-weight pass plus one LM-head pass); the denominator is the full hardware decode window. HP counters count accepted 16-byte AXI beats. They do not measure DDR-controller occupancy or service bandwidth, and exclude KV and other auxiliary traffic from useful weight bytes.

The 1 ms stage sampler provides approximate occupancy, not exact per-stage timers. Across the two decode repeats, its mean category estimates were:

| Context | Design | Head (s) | Attention (s) | Projection (s) | Other (s) |
|---:|:---|---:|---:|---:|---:|
| 8 | RC6 | 0.4056 | 0.0837 | 0.2979 | 0.0658 |
| 8 | RC7 exp2 | 0.4045 | 0.0670 | 0.3011 | 0.0595 |
| 32 | RC6 | 0.3999 | 0.2251 | 0.3009 | 0.0641 |
| 32 | RC7 exp2 | 0.4037 | 0.1698 | 0.2944 | 0.0694 |

The profiles and bandwidth reports are retained as raw JSON, with their input prompts, outputs, stage samples, and per-port counters. `clean-comparison.json` records derived means, gains, scope, and provenance checks.

## Four-port head interior sampling

Three separate one-token head samples at 245 MHz each returned token 578, completed all 128,256 rows, read 41,043,200 head beats, and reported zero head errors. Each repeat had 46 accepted interior samples; interior samples covered 97.4–98.4% of head cycles and 97.7–99.0% of head read beats. The summed accepted-HP rates were:

| Repeat | Interior accepted HP read rate |
|---:|---:|
| 0 | 13.019 GB/s |
| 1 | 13.186 GB/s |
| 2 | 13.004 GB/s |

All four ports had zero read-backpressure and zero AR-stall cycles in those interior intervals. The sampler uses sequential, non-atomic counter reads bracketed by `head_busy`; these are interior intervals rather than whole-head timing, and the repeated token is a consistency check rather than an independent golden comparison. These accepted-beat counters do not measure DDR-controller occupancy.

## Conditions and provenance

The before/after host snapshots are `rc7-exp2-clean-before.txt` and `rc7-exp2-clean-after.txt`; both show idle CPU and are preserved byte-for-byte. Before profiling, the unattended-upgrades parent received SIGTERM only after its stop handler was confirmed. It exited between transactions; no dpkg process was killed, no persistent update configuration was changed, and `dpkg --audit` was empty.

The RC6 and RC7 package manifests both specify 245 MHz. All 76 source entries and the three listed package artifacts match their manifest hashes in the two local build trees. The manifests differ in the RTL source list only at `rtl/softmax_row_engine.sv`; their packaged `.dtbo` and `shell.json` hashes match, while their bitstream hashes differ. The RC7 manifest is `firmware-manifest.json`; the baseline is `rc6-recheck-firmware-manifest.json`. The post-profile model check matches the same model image and boot ID as the clean profile. Archived copies of the profile, stage-sampler, head-sampler, bandwidth-report, and layout sources match the recorded SHA256 values. The profile-recorded transport executable digest is identical across clean RC7, RC6, and head samples; that binary is not present in this checkout, so its digest could not be recomputed locally.

All files from the original unattended-upgrade-contaminated profile remain preserved and explicitly labeled invalid for comparison. The clean gain is modest and does not meet the throughput target or establish product promotion. `SHA256SUMS` covers every retained file except itself.
