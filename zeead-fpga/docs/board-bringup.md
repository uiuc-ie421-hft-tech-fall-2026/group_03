# Historical KV260 bring-up

For a new board, follow [current OS setup](setup-kria.md) and
[runtime setup](setup-runtime.md). The observations below are from initial
bring-up, before the complete RC4 transformer.

Observed on the physical board, 2026-09-08:

| Property | Observation |
| --- | --- |
| SSH | `ubuntu@kria.local`, password authentication via PTY works |
| Board DT model | ZynqMP KV260 revB |
| OS | Ubuntu 22.04.4 LTS |
| Kernel | 5.15.0-1027-xilinx-zynqmp |
| DFX manager package | 2023.1+5918fb3-0ubuntu0xlnx2 |
| FPGA manager | `fpga0`, state `operating` |
| Active firmware | `k26-starter-kits`, XRT_FLAT, slot 0 |
| Boot artifacts | `/boot/firmware/boot.scr.uimg`, `image.fit` |
| DDR DT ranges | `[0, 0x80000000)`, `[0x800000000, 0x880000000)` |
| Reservations | PMU at `0x7ff00000`, 1 MiB; BitNet at `0x800000000`, 2 GiB, `no-map` |
| Current kernel CMA request | `cma=1000M` |

Use the repository's ssh-kria skill for the authenticated SSH control socket.
`scripts/board_probe.sh` collects a privileged read-only inventory, including the
live device tree. The 2026-09-08 raw output is at ignored
`build/board/inventory.txt`. Non-root `/proc/iomem` masks physical addresses, and
non-root `xmutil listapps` cannot access the DFX socket; use `sudo` for these probes.

AMD's [UG1630 DFX manager guide](https://docs.amd.com/r/en-US/ug1630-kria-som-apps-developer-ubuntu/dfx-mgrd)
and [Ubuntu KV260 deployment example](https://xilinx.github.io/kria-apps-docs/kv260/2022.1/build/html/docs/aibox-reid/docs/app_deployment_aib.html)
describe firmware packages under `/lib/firmware/xilinx/<app_name>` and activation
through `sudo xmutil unloadapp` / `sudo xmutil loadapp <app_name>`.
The installed starter package contains a `.bit.bin`, `.dtbo`, and `shell.json`
with `shell_type: XRT_FLAT` and `num_slots: "1"`.

The custom `bitnet-control` application has now been activated successfully using
this mechanism. See [control bring-up](control-bringup.md) for the reproducible
build/deploy/test flow and register ABI. That early control design preceded the current four-port DDR accelerator.

The upper 2 GiB are reserved and verified after reboot. Linux reports about
1.8 GiB usable memory. Both the live device tree and privileged `/proc/iomem`
prove the range is excluded from System RAM. Every future model loader must run
`tools/board_memory.py verify` before mapping it. A runtime reserved-memory
overlay alone cannot remove memory already allocated by Linux.

The inspected boot script explicitly supports `/boot/firmware/user-override.dtb`.
This provides the reservation path without rebuilding the kernel FIT: extract the
matching base DTB (`fdt-smk-k26-revA-sck-kv-g-revB.dtb`, image index 6 in the observed
FIT), add the reservation in a repository-owned transformation, and install the
override after validating it. The tool preserves the FIT and boot script, and
backs up any pre-existing override. Removing the override restores the original DT selection.
Use the FIT's base DTB, not a dump of the live tree with active FPGA overlays.
`build/board/fit-info.txt` and `boot-script.txt` record the inspected artifacts.
The systemd unit is `dfx-mgr.service` (the executable/socket name uses `dfx-mgrd`).

## Reservation commands and rollback

The source of board addresses is `boards/kv260/memory.json`. Copy that file and
`tools/board_memory.py` to their corresponding paths under `/home/ubuntu/bitnet`.
On the board:

```bash
python3 /home/ubuntu/bitnet/tools/board_memory.py build
sudo python3 /home/ubuntu/bitnet/tools/board_memory.py install
sudo reboot
# After reconnecting:
sudo python3 /home/ubuntu/bitnet/tools/board_memory.py verify
```

Build extracts the named base DTB from the board's FIT, checks its memory map,
rejects overlapping reservations, and inserts the exact `no-map` region. Removing
the inserted node must reproduce the original device-tree graph; otherwise build
fails. Installation checks FIT/artifact hashes again and creates
`/boot/firmware/bitnet-memory-backup` before replacing `user-override.dtb`.

To restore the previous DT selection:

```bash
sudo python3 /home/ubuntu/bitnet/tools/board_memory.py rollback
sudo reboot
```

Rollback code is provided; the physical reservation is intentionally still
installed, so a rollback/reboot cycle has not been exercised. The live boot ID
after successful reservation was `27740776-26a2-485d-9b04-a288478a3432`.
