# Fresh KV260 setup

This is the board-side setup for a new AMD Kria KV260 Vision AI Starter Kit.
It prepares the Linux image, network, board tools, reserved DDR and FPGA for
the project release. The project does not need Vivado or Python model packages
installed on the board; the release bundle carries its model, firmware,
tokenizer and hash-locked ARM64 Python wheels.

## What has and has not been verified

The repository has been exercised on one KV260 revB running Ubuntu 22.04.4 LTS
and kernel `5.15.0-1027-xilinx-zynqmp`. The board had the DFX manager package
`2023.1+5918fb3-0ubuntu0xlnx2`; its default `k26-starter-kits` FPGA application
was active before project deployment. The 2 GiB region at `[0x800000000,
0x880000000)` was excluded from Linux using a boot-time device-tree override.
See [the observed configuration](board-bringup.md).

The complete flow below has not been run on a newly purchased or freshly imaged
board. The Ubuntu image and boot steps are AMD’s documented KV260 flow; record
the actual image/kernel/firmware versions and stop at any mismatch described
below rather than assuming a fresh board matches the inspected one.

## 1. Flash the KV260 Ubuntu card

Use the [AMD KV260 Ubuntu 22.04 boot guide](https://xilinx.github.io/kria-apps-docs/kv260/2022.1/linux_boot/ubuntu_22_04/build/html/docs/sdcard.html)
and its [official 22.04 image](https://people.canonical.com/~platform/images/xilinx/kria-ubuntu-22.04/iot-limerick-kria-classic-desktop-2204-20240304-165.img.xz).
The image is a compressed, board-specific full-disk image, not the generic
Ubuntu ARM ISO. AMD recommends Raspberry Pi Imager for writing it.

Use a microSD card of at least 16 GB. In the imager, choose the downloaded
`.img.xz` file and the microSD card. The write erases the selected card. Check
the target name and capacity carefully before confirming; disconnect unrelated
external drives if there is any doubt. Let the imager finish its write and
verification, then safely eject the card. Do not use a guessed `/dev/sdX` or
`dd` command.

The starter kit’s factory QSPI is the primary boot device; the microSD card
holds Ubuntu and is the secondary boot device. Insert the card into J11 while
the board is unpowered. Connect Ethernet to a router/LAN with DHCP and internet
access, then power the kit using its 12 V supply. First boot may take several
minutes. Connect a monitor and keyboard or the J4 USB-UART console if needed;
AMD documents the serial link at 115200 8-N-1 in its
[UART instructions](https://xilinx.github.io/kria-apps-docs/kv260/2022.1/linux_boot/ubuntu_22_04/build/html/docs/uart.html).

Log in as `ubuntu` with the image’s initial credentials (`ubuntu` / `ubuntu`)
and change the password when prompted. On the first boot, wait for provisioning
to finish before running package commands. Shut Ubuntu down with
`sudo shutdown -h now` before removing power or the microSD card.

## 2. Check boot firmware and network

On the board, record the running system and confirm the expected board model:

```bash
cat /etc/os-release
uname -a
cat /proc/device-tree/model; echo
ip -brief address
getent hosts archive.ubuntu.com
sudo xmutil bootfw_status
sudo xmutil listapps
```

The documented project baseline is Ubuntu 22.04 on KV260, kernel
`5.15.0-1027-xilinx-zynqmp` on the inspected board, and a working `xmutil`
command with `k26-starter-kits` available. Confirm internet/DNS through the
board’s Ethernet interface. For host access, use `ubuntu@kria.local` when mDNS
works, or the DHCP address shown on the board/router. If SSH or mDNS is missing,
install the corresponding service:

```bash
sudo apt install --yes openssh-server avahi-daemon
sudo systemctl enable --now ssh avahi-daemon
```

Preserve SSH host-key checking. For the project laptop’s direct-cable network
profile and SSH commands, see the [SSH-to-Kria guide](../.agents/skills/ssh-kria/SKILL.md).

The QSPI boot firmware is separate from both Ubuntu and the project FPGA
bitstream. AMD’s current compatibility table recommends the 2022.1 K26 Boot FW
Update or later for Ubuntu 22.04 (except boot firmware 1.04); legacy KV260 kits
require that update before Ubuntu 22.04 will boot. Check the current
[K26 firmware table](https://xilinx-wiki.atlassian.net/wiki/pages/viewpage.action?pageId=2322497541)
and `xmutil bootfw_status`. If the board is below the recommendation, download
the exact K26 `BOOT.BIN` from AMD and follow the
[official update procedure](https://xilinx-wiki.atlassian.net/wiki/plugins/viewsource/viewpagesrc.action?pageId=2154201094).
On a booted system, copy the selected `BOOT.BIN` to the board and use the
documented sequence:

```bash
sudo xmutil bootfw_update -i /home/ubuntu/BOOT.BIN
sudo reboot
# Immediately after the next boot:
sudo xmutil bootfw_update -v
```

An update writes the inactive A/B QSPI partition and persists across SD-card
changes. Never use a guessed `BOOT.BIN` or a firmware image for another Kria
board. If the old firmware cannot boot Ubuntu, use AMD’s Boot Image Recovery
Tool procedure.

## 3. Install board-side build and DT utilities

The release launcher compiles a few small C programs on the board and creates
its Python virtual environment. Install these Ubuntu packages if they are
missing:

```bash
sudo apt update
sudo apt install --yes build-essential python3-venv device-tree-compiler psmisc
```

`device-tree-compiler` provides `dtc`, `fdtget` and `fdtput` used by the DDR
reservation builder. `psmisc` provides `fuser` used by safe FPGA deployment.
The board image supplies Python 3 and the Kria DFX/`xmutil` stack. Install only
the packages needed by the project; do not run a blanket OS upgrade as part of
this setup, because that can change the kernel or DFX stack from the recorded
configuration. If `xmutil` or `dfx-mgr.service` is absent, stop and repair the
AMD Ubuntu/Kria image setup using AMD’s instructions before deploying the
project. Check the installed services:

```bash
python3 --version
command -v xmutil
sudo systemctl is-active dfx-mgr.service
sudo xmutil listapps
```

## 4. Reserve the upper 2 GiB of DDR

Linux must exclude the model’s physical memory before the model is loaded. A
runtime overlay is too late. From the host project checkout, copy the checked-in
configuration and builder to the board:

```bash
ssh ubuntu@kria.local 'mkdir -p /home/ubuntu/bitnet/tools /home/ubuntu/bitnet/boards/kv260'
scp tools/board_memory.py ubuntu@kria.local:/home/ubuntu/bitnet/tools/
scp boards/kv260/memory.json ubuntu@kria.local:/home/ubuntu/bitnet/boards/kv260/
```

On the board, stage and validate the override, then install it. The tool checks
the FIT configuration, base memory map, overlap constraints, boot-script support
and hashes; it backs up any existing override and never reboots automatically.

```bash
python3 /home/ubuntu/bitnet/tools/board_memory.py build
sudo python3 /home/ubuntu/bitnet/tools/board_memory.py install
sudo reboot
```

Reconnect after the reboot and verify the live tree and `/proc/iomem` as root:

```bash
sudo python3 /home/ubuntu/bitnet/tools/board_memory.py verify
```

Proceed only if it prints `PASS` for `[0x800000000, 0x880000000)` and confirms
the range is not Linux System RAM. If `build` rejects the board FIT, the memory
map, or boot-script override path, stop: this checked-in transformation was
audited against the observed Ubuntu 22.04 KV260 image and must not be forced onto
an unrecognized boot image. To restore the previous DT selection, run
`sudo python3 /home/ubuntu/bitnet/tools/board_memory.py rollback` and reboot;
rollback code exists, but a physical rollback cycle has not been exercised.

## 5. Install and activate the project FPGA release

Build or obtain the source-matched runtime bundle on the host as described in
[the runtime setup guide](setup-runtime.md). From the host checkout, create a
SHA-256 sidecar and copy both files to the board:

```bash
cd build/releases
sha256sum bitnet-kv260-rebuild.tar > bitnet-kv260-rebuild.tar.sha256
scp bitnet-kv260-rebuild.tar bitnet-kv260-rebuild.tar.sha256 ubuntu@kria.local:/home/ubuntu/
```

On the board, verify the archive before extraction. `mkdir` intentionally fails
if the target already exists, protecting an existing release from overlay:

```bash
cd /home/ubuntu
sha256sum --check bitnet-kv260-rebuild.tar.sha256
mkdir "$HOME/bitnet-release"
tar -xf bitnet-kv260-rebuild.tar -C "$HOME/bitnet-release"
cd "$HOME/bitnet-release"
sudo ./chat.sh --max-new-tokens 8 --prompt 'Hello!'
```

The launcher creates its offline Python environment from bundled, hash-locked
ARM64 wheels, checks reserved DDR, verifies and installs the FPGA package,
activates `bitnet-control` through `xmutil`, runs a control smoke check, then
loads and verifies the model before chat. It needs no board-side downloads of
the model, Python wheels or FPGA firmware. The launcher runs with `sudo` because
FPGA programming and physical DDR access require root. To inspect or explicitly
reload the FPGA without launching chat, use the deployment command documented
in [control bring-up](control-bringup.md); `xmutil listapps` should show
`bitnet-control` in slot 0 after activation. On failure the deployer attempts
to restore `k26-starter-kits`.

The upper DDR contents are volatile: after every board reboot the launcher must
load and verify the model again. Keep a known-good release archive and its
SHA-256 receipt on the host.

## References

- [AMD KV260 Ubuntu 22.04 SD-card setup](https://xilinx.github.io/kria-apps-docs/kv260/2022.1/linux_boot/ubuntu_22_04/build/html/docs/sdcard.html)
- [AMD KV260 Ubuntu boot and packages](https://xilinx.github.io/kria-apps-docs/kv260/2022.1/linux_boot/ubuntu_22_04/build/html/docs/boot.html)
- [AMD KV260 connection steps](https://xilinx.github.io/kria-apps-docs/kv260/2022.1/linux_boot/ubuntu_22_04/build/html/docs/connections.html)
- [AMD DFX manager guide](https://docs.amd.com/r/en-US/ug1630-kria-som-apps-developer-ubuntu/dfx-mgrd)
- [AMD Kria boot firmware overview](https://xilinx.github.io/kria-apps-docs/bootfw.html)
