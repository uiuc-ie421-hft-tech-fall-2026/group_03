# RC6 full-vocabulary head HP samples

Three RC6 board runs at 245 MHz each generated one token from prompt token 13 using the four-port head DMA. All returned token 578, and each completed all 128,256 output rows with 41,043,200 head read beats, zero writes, and zero head errors. The repeated token is a consistency check, not an independent golden comparison.

The sampler accepted only counter snapshots whose sequential reads began and ended with `head_busy` asserted, and paired snapshots within the same generation repeat. It reports the first-to-last interior counter deltas, not an atomic latch or a whole-head boundary estimate. Interior accepted-HP rates were:

| Repeat | Samples | Interior cycles / head cycles | Read beats / head read beats | Accepted HP read rate |
|---:|---:|---:|---:|---:|
| 0 | 45 | 96.72% | 97.28% | 13.260 GB/s |
| 1 | 47 | 99.13% | 99.40% | 12.960 GB/s |
| 2 | 46 | 98.64% | 99.15% | 13.214 GB/s |

The rate is summed accepted 128-bit HP read beats times 16 bytes, divided by the sampled cycle interval at 245 MHz. All four ports reported zero read-backpressure and zero AR-stall beats in each interior interval. These counters describe accepted interface traffic; they do not measure DDR-controller occupancy or service time. `memory_wait` counts only cycles with outstanding reads and no returned data, so it excludes empty-outstanding gaps. The samples do not support partition or bottleneck attribution, and they do not establish whole-head or whole-decode latency or a decode speedup.

The model verified successfully before and after sampling: all 542 tensors and 1,076,318,208 bytes matched the same image SHA256 and boot ID. `provenance.json` checks the archived sampler source against the recorded source hash and cross-checks the recorded transport hash against the existing RC6 host profile. The RC6 firmware manifest is included; its hash is recorded there. `SHA256SUMS` covers all archive files other than itself.
