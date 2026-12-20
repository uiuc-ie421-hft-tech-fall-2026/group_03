---
name: ssh-kria
description: Connect to the Kria Linux board as ubuntu over the laptop's direct Ethernet cable and diagnose connection failures. Use for SSH access to kria.local or the Kria board in this FPGA project.
---

# SSH to the Kria

## Known working connection

- SSH destination: `ubuntu@kria.local`.
- Board SSH and sudo password: `uiuc1234`. The user explicitly permits storing this non-sensitive development-board password in this skill.
- Laptop NetworkManager profile: `Kria direct Ethernet`.
- Laptop Ethernet interface: `enx00e04cb33560` (check again if the USB Ethernet adapter changes).
- Laptop Ethernet address: `10.42.0.1/24`; IPv4 method: `shared`.
- Kria Ethernet interface: `eth0`; observed MAC: `00:0a:35:28:d3:f8`.
- Last verified Kria address: `10.42.0.67` on 2026-09-12. DHCP can change this address; prefer the hostname.

The laptop assigns the board an address through DHCP. SSH traffic travels directly over the Ethernet cable. The saved profile connects automatically and can also share the laptop's Wi-Fi internet connection with the board.

## Connect and verify

For an interactive terminal:

```bash
ssh -o ConnectTimeout=8 ubuntu@kria.local
```

For an agent-side login check, use a terminal with a PTY so password prompts can be answered:

```bash
ssh -o ConnectTimeout=8 -o NumberOfPasswordPrompts=1 ubuntu@kria.local 'hostname; whoami; ip -brief address'
```

Verified on 2026-09-10: this PTY command successfully logs in using the device
password supplied by the user. The board runs Ubuntu 22.04.4, kernel
`5.15.0-1027-xilinx-zynqmp`. `sudo` also accepts the supplied device password.
The option is `ConnectTimeout`; `ConnectionTimeout` is rejected by OpenSSH as a
bad configuration option. A `BatchMode=yes` probe failed authentication because
no usable key was available to the agent; that does not imply that interactive
password login is broken. Do not use batch mode when a password prompt is needed.
Reaching the password prompt verifies connectivity, not successful login.

For repeated project commands, authenticate once with a multiplexed SSH connection:

```bash
mkdir -p .cache
ssh -M -S "$PWD/.cache/kria-ssh.sock" -o ControlPersist=3600 -o ConnectTimeout=8 -o NumberOfPasswordPrompts=1 ubuntu@kria.local hostname
ssh -S "$PWD/.cache/kria-ssh.sock" ubuntu@kria.local 'uname -a'
scp -o ControlPath="$PWD/.cache/kria-ssh.sock" path/to/file ubuntu@kria.local:/tmp/
```

Run from the project root. The socket is ignored by Git. Use a PTY for the first
command and for `sudo` prompts (`ssh -tt -S ...`). Verify a live master with
`ssh -S "$PWD/.cache/kria-ssh.sock" -O check ubuntu@kria.local`; an old socket
alone does not prove a usable session. No key installation is required.

Use an available SSH key or the board password recorded above. Enter the password at the SSH or sudo prompt rather than embedding it in shell commands. The laptop's sudo password is separate from the board's password.

Successful verification should report hostname `kria`, user `ubuntu`, and an address on `eth0`. Stop after a failed authentication attempt and resolve the credential issue. Preserve SSH host-key checking; investigate a changed-key warning instead of deleting known-host entries or disabling checking.

After connecting, perform only the remote work requested by the user. Use `exit` to leave an interactive session.

## If the connection fails

Start with read-only checks on the laptop:

```bash
nmcli device status
getent hosts kria.local
ip -brief address show dev enx00e04cb33560
ip neighbor show dev enx00e04cb33560
journalctl -u NetworkManager --since '5 minutes ago' --no-pager -n 60
```

Check for an active Ethernet link, laptop address `10.42.0.1/24`, and a DHCP lease or neighbor belonging to the board's MAC. If hostname discovery fails, use the board's confirmed current IP with `ssh ubuntu@IP_ADDRESS`. Do not assume the last observed address still belongs to the board. Use `ip route get IP_ADDRESS` to confirm traffic uses the Ethernet interface.

If the user requested connection repair and the existing profile is inactive, activate it with:

```bash
nmcli --wait 20 connection up 'Kria direct Ethernet'
```

If the link is up but the board has not requested an address, ask the user to confirm the board has booted, unplug and reconnect Ethernet, and wait about 30 seconds. This resolved the initial connection failure. Check again before making additional changes.

If the profile is missing or different, inspect the current setup before recreating or changing it. Limit repair to the requested direct Ethernet connection. Do not reset networking, change Wi-Fi, reboot the board, or alter its files merely to test SSH. If further progress requires physical access or unavailable privileges, report the specific next action to the user.
