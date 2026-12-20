# RC7 four-exponential softmax synthesis comparison

Vivado 2025.2 standalone synthesis, two threads, xck26-sfvc784-2LV-c,
4.081632653 ns clock (245 MHz). Both processes completed with exit 0.
Baseline completed 21:32:04 PDT; candidate 21:33:21 PDT on 2026-10-07.
Candidate RTL is `51ede08`; baseline is the module-renamed `52e7748` source.
All recorded source hashes match the files used by these probes.

| Resource | Baseline | Four exponentials | Added |
| --- | ---: | ---: | ---: |
| LUT | 3,769 | 9,126 | 5,357 |
| Registers | 3,040 | 7,407 | 4,367 |
| BRAM tiles | 6 | 6 | 0 |
| DSP | 4 | 10 | 6 |
| Unplaced register-to-register setup slack | +0.409 ns | +0.426 ns | — |

The resource increase fits the remaining capacity estimated from RC6's full
utilization. Actual full-design mapping, routing and timing still require
verification. These are **unplaced synthesis estimates**, not timing closure
or board acceptance. The recorded positive slack is not a full-design FMAX.

Reproduce sequentially with `scripts/probe_softmax_exp4.tcl -tclargs baseline`
and `-tclargs candidate` through Vivado batch mode; do not compete with a full
build. The script and exact short arithmetic comparisons are on this branch.
The existing matched two-head attention simulation improves 20,557 to 12,934
cycles on its dense 32-score case; no physical chatbot gain is claimed here.
