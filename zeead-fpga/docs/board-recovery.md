# Board recovery after the invalid-MMIO test

**Recovered on 2026-09-12:** the user rebooted Kria; SSH and direct Ethernet
work again at `10.42.0.67`. New boot ID:
`060ac51f-b4a9-4268-afc5-7ca966ff99e8`. The safe diagnostic source has been restored
and rebuilt. The verified SLEEF firmware is activated and control smoke passes;
model reload/readback and physical validation are underway. The incident and
recovery procedure below remain for reference.

On 2026-09-12 the Kria stopped responding during a new physical limits test.
The test attempted to append token ID 128256 through register `0x808`.
`bitnet_control.sv` returns AXI SLVERR when an append is unavailable, including
an invalid token. No test result or console traceback was received, so the exact
board failure is unconfirmed; a bus-error abort is the leading hypothesis.

Host Ethernet remains up on `10.42.0.1/24`, with carrier and the normal NetworkManager
profile. The board's previously verified `10.42.0.67` stopped answering ARP and
ping, and `kria.local` no longer resolves. No USB serial console is connected.
The stale SSH master and its two waiting clients have been closed. The user has
been asked to power-cycle the Kria. The independent SLEEF Vivado build has completed and packaged successfully;
see [the completed build](sleef-integration.md).

The experimental `--limits-only` mode was removed from the local source and
the local binary rebuilt. It is not a supported diagnostic. Keep deliberate
AXI SLVERR/DECERR generation in simulation; do not use raw UIO writes to probe
rejected appends or inaccessible registers on the physical PS.

After power-cycle:

1. Reconnect using [the SSH skill](../.agents/skills/ssh-kria/SKILL.md), preserving
   host-key checks. A fresh authenticated master is needed.
2. Copy the restored `ps/generation_backpressure.c` to `/home/ubuntu/bitnet/ps`
   and rebuild that binary. The remote copy may still contain the removed test.
3. Check the boot ID, UIO/FPGA state and reserved-memory configuration. DDR model
   contents are volatile: reload and fully verify the model before inference.
4. Once the new softmax build passes its source/timing gates, deploy it and run
   the planned valid attention, isolated-layer, autonomous, FIFO and context tests.

The last verified resident model receipt before the incident is
[here](results/softmax-normalization-2026-09-12/next-layers-model-after.json),
on boot `fbe16a3c-05d1-484e-bddb-3183a73c37be`. It does not establish model
residency after reboot. No physical limits pass is claimed.
