# Three-port column head plus two-query attention

This isolated candidate combines the three-port HP0/HP1/HP2 head ownership
from `fb90572`, the exact column-accumulator dot datapath from `e90605b`, and
grouped public attention from `a679a60`. The hardware wrapper selects two
query heads per shared K/V stream; standalone attention commands still select
one active query. Projection remains two-port radix-3 at 100 MHz. The chatbot
interface and model packing remain unchanged.

Public control simulation passes all 39 synthetic vector packets, three-port
head partitions/faults/canaries, standalone attention, IRQ and owner exclusion
checks. Four build-driver tests pass. This is not full-model numerical or
physical acceptance. The component column dot and grouped arithmetic have
separate exact numerical evidence; this combination still needs its own full
layer/control, synthesis, routing and board validation.

The three-column head is chosen to leave area for two-query attention. Four
column-head placement alone uses 107,201 LUTs; adding another query engine
may exceed KV260 resources. This is a resource estimate, not a proven combined
fit result. Synthesis must establish actual costs before implementation.

The staged driver accepts `-tclargs synth`, then `-tclargs implement` after
source-hash verification. Do not rebuild/reset an active run. Firmware is
accepted only after complete routing, setup/hold closure and source-bound
packaging. Preserve the live three-port DSP image and four-port experiment
until this combination proves its end-to-end performance.

The first synthesis attempt was intentionally terminated (exit 143) because
Vivado spawned eight internal synthesis workers despite launch_runs jobs=1.
RAM and swap were nearly exhausted while the four-port design was routing.
This is a host resource interruption, not a logic/fit failure. Its source
snapshot is preserved as aborted-build-inputs.json. The build driver now
sets a source-hashed pre-synthesis hook on every BD child run, limiting both
general.maxThreads and synth.maxThreads to two. Restart only after confirming
the old process tree has exited; verify the hook message in actual run logs.

The combined candidate now passes full layer-0 execution through public
control: 20 commands, 126 stages and 434,560 exact BF16 intermediate
comparisons. The fixture suite also exercises engine admission, owner
exclusion, IRQs, in-place output, AXI faults and error recovery. Every tracked
simulation input hash still matches. Physical synthesis/fit, routing and
full-model board performance remain unverified for this combination.
