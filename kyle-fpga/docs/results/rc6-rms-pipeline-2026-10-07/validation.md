# RC6 RMS reducer BODY INPUT pipeline

The BODY INPUT phase uses the existing FP32 add and round stages as a five-stage
valid/tag pipeline. Each destination is revisited only after 32 accepted inputs.
The pipeline drains at every 512-element boundary before the existing serial
high-bank flush; tail, merge, combine, and final sum remain serial and in their
original order.

Vivado Simulator 2025.2 checks passed on 2026-10-07:

| Check | Result |
| --- | --- |
| `tools.sim_cascade_sum --quick --trace .../model_vectors.npz` | 32 bit-exact CPU reductions, including sampled model 2,560-element vectors, synthetic 6,912-element vectors, lengths around 32 and 512, input stalls, busy commands, and active reset. |
| `tools.sim_cascade_body_ii` | Two consecutive 512-beat BODY chunks accepted one beat per cycle; 1,024 beats accepted with a 197-cycle drain/serial flush gap, exact zero result. |
| `tools.sim_vector --quick --no-reference` | 33 vector-core commands and 7,248 exact result beats passed, including RMSNorm at 2,560 and 6,912 elements. |

The same 14-case synthetic quick fixture was run before and after the RTL
change. These cycle counts include the testbench's identical randomized input
stalls and all serial reducer phases:

| Elements | Serial cycles | Pipelined cycles |
| ---: | ---: | ---: |
| 40 | 625 | 529 |
| 512 | 3,649 | 1,903 |
| 2,560 | 16,704 | 7,652 |
| 6,912 | 44,352 | 20,379 |

The serial source was `4f9b955:rtl/fp32_cascade_sum.sv` (SHA-256
`c6862cf0cf6b35c624f4d48ed21443a3363a899c330e49745394ff3f793663da`).
SHA-256 hashes for the verified candidate and tests:

| File | SHA-256 |
| --- | --- |
| `rtl/fp32_cascade_sum.sv` | `87049af853cf15a75af8447b268835c76d9b69aa8ac87874cf8f236af6bf23e3` |
| `rtl/bitnet_fp32_pkg.sv` | `af116f93cbdf6190ea604916f6fd233d8895b68c6b1917054714f9c50de65686` |
| `tests/fp32_cascade_sum_tb.sv` | `a47b4e2eb684c6ab9ade09202c1ca46e5869a63f559ff9245c7fbed831a99130` |
| `tests/fp32_cascade_body_ii_tb.sv` | `ee766078f23692a95de6be3658db87dce8aa451f460864fa2a42a261f3c5b3c8` |
| `tests/bf16_vector_tb.sv` | `6a44952c0f79153dc9d6fb6a916b93e0bb7a57bcd879a62ff5db090573ea05a7` |
| `tools/sim_cascade_sum.py` | `fccc2a80936335405c3b3015a281e2798b51788b58526ebc122206318be5e4ae` |
| `tools/sim_cascade_body_ii.py` | `fc46b82aa2dc9b12af7d8b765b02bf03d83351158e8d40eb44355f48cd003c42` |
| `tools/sim_vector.py` | `f037e507261cc5a91b806861a3d3acd0673097f4c2c45d5ad2f1a33d305c0776` |
| Quick trace `vectors.txt` | `0c79cff43a174352f10feafeadc69057288a65c69a36428aad29d5203805ae31` |
| Model trace `model_vectors.npz` | `f506208fd64062a1c688db4994f92814081124ed45ebb2d6362a21f504041b3e` |

No synthesis, timing, full-context run, or board action was performed. A fresh
200 MHz implementation must establish the actual resource and routing cost.
