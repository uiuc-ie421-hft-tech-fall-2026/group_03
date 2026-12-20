#!/bin/sh
# Run as root on the board. Read-only; redirect stdout into an inventory log.
set -eu
hostname
uname -a
cat /etc/os-release
cat /proc/cmdline
cat /proc/iomem
free -h
df -h / /boot/firmware
xmutil listapps
cat /sys/class/fpga_manager/fpga0/state
systemctl --no-pager status dfx-mgr || true
dpkg-query -W 'xlnx*' 'linux-image*' 'u-boot*' 'dfx*' 2>/dev/null || true
ls -l /boot/firmware /boot
ls -l /lib/firmware/xilinx/k26-starter-kits
cat /lib/firmware/xilinx/k26-starter-kits/shell.json
dumpimage -l /boot/firmware/image.fit
strings /boot/firmware/boot.scr.uimg
dtc -I fs -O dts /sys/firmware/devicetree/base 2>/dev/null
