# PS/PL control bring-up

This design provides control, integer arithmetic, matrix-vector DMA, and a reserved-DDR diagnostic.
It does not perform transformer inference. See [DDR bring-up](ddr-bringup.md) for
memory tests, counter semantics, and the extended registers.
The [matrix guide](matvec-bringup.md) documents the HP1 compute path and registers.

## Build and package

```bash
python3 -m tools.gen_board_spec
python3 scripts/sv_wrapper.py rtl/bitnet_control.sv --no-project
.venv/bin/python -m tools.sim_dot --control --checkpoint .cache/model/model.safetensors
/tools/Xilinx/2025.2/Vivado/bin/vivado -mode batch -source scripts/build_control.tcl -log build/control-build.log -journal build/control-build.jou
python3 -m tools.package_control
```

The Tcl creates a fresh K26 project under `build/control/project`, connects PS
HPM0 through SmartConnect to the AXI-Lite peripheral, connects the PL completion
interrupt to PS IRQ0, and implements the design at 100 MHz. It never opens or
patches the legacy prototype project. Vivado-generated infrastructure remains
inside the ignored build directory. Packaging requires the completed timing
report and produces `.bit.bin`, `.dtbo`, `shell.json`, and a checksum manifest in
`build/firmware/bitnet-control`.

The PS-facing HPM0 bus is 128 bits; the peripheral is 32 bits. The physical board's
`FPD_SLCR.AFI_FS` register at `0xfd615000` reads `0x00000a00`, whose SS0 width field
selects 128 bits. Runtime PL programming does not execute `psu_init.c`. Therefore
the HDL port width must agree with the existing PS configuration. A 32-bit PS
port initially returned a correct ID at offset zero and zero in other lanes;
that hardware finding motivated the 128-bit interface and SmartConnect conversion.

## Deploy and run

Authenticate the SSH control socket as documented in the ssh-kria skill. Copy
the firmware package, `tools/board_deploy.py`, the `ps/` sources, and the generated
`dot_beats.hex` / `dot_expected.hex` files to the corresponding paths under
`/home/ubuntu/bitnet`. Then on the board:

```bash
make -C /home/ubuntu/bitnet/ps
sudo python3 /home/ubuntu/bitnet/tools/board_deploy.py /home/ubuntu/bitnet/build/firmware/bitnet-control
sudo /home/ubuntu/bitnet/ps/control_smoke /home/ubuntu/bitnet/build/vectors/dot_beats.hex /home/ubuntu/bitnet/build/vectors/dot_expected.hex
```

The repository automates those transfer, compile, deploy, and test steps from the
host; `sudo` prompts use the SSH terminal:

```bash
python3 -m tools.kria_control push
python3 -m tools.kria_control deploy
python3 -m tools.kria_control test
python3 -m tools.kria_control verify-memory
```

The deployer checks package hashes, installs the three firmware files, invokes
`xmutil`, and checks the resulting UIO address map. It refuses to reload while a
process has the accelerator UIO device open. If activation fails, it attempts to
restore `k26-starter-kits`. The UIO device number is discovered by name; it is not
assumed to be `/dev/uio0`. The smoke program uses aligned volatile 32-bit MMIO,
memory barriers, and the UIO interrupt file descriptor. It verifies 1024 register
round trips, measures PL clock ticks, checks a software-triggered interrupt, and
compares every supplied dot-product vector to the scalar reference.

These mechanisms follow AMD's [ZynqMP PL programming guide](https://xilinx-wiki.atlassian.net/wiki/spaces/A/pages/18841847/Solution+ZynqMP+PL+Programming)
and the kernel's [UIO interface](https://www.kernel.org/doc/html/latest/driver-api/uio-howto.html).

## Register ABI 1

All addresses below are offsets in the 64 KiB aperture at `0xa4000000`.
Unaligned, undefined, and unsupported accesses return AXI SLVERR.

| Offset | Name | Semantics |
| --- | --- | --- |
| `0x00` | ID | Read-only `0x424e5431` |
| `0x04` | ABI | Read-only 1 |
| `0x08` | Capabilities | Bits 0–9: IRQ, integer dot, DDR diagnostic, matrix DMA, int16 coefficients, BF16 output, BF16 input quantization, vector, RoPE, attention |
| `0x0c` | Clock | Nominal 100000000 Hz |
| `0x10` | Scratch | Read/write, honors each byte strobe |
| `0x14` | IRQ enable | Bits 0–5 enable software/dot/DDR/matrix/vector/attention interrupt sources |
| `0x18` | IRQ status | Bit 0 software pending (write 1 clears); bit 1 dot result valid; bits 2–5 DDR/matrix/vector/attention done |
| `0x1c` | IRQ trigger | Write bit 0 to set software pending |
| `0x20` | Ticks | Free-running 32-bit PL cycle count, wraps naturally |
| `0x24` | Model ABI | Read-only model packing/layout version; RC2 clients require it to match their generated model constants |
| `0x40–0x4c` | Activations | Sixteen signed int8 lanes, first lane in low byte of `0x40` |
| `0x50` | Weights | Sixteen two-bit codes, first lane in bits 1:0 |
| `0x54` | Submit | Write bit 0 to submit one beat; bit 1 marks packet end |
| `0x58` | Dot status | Bit 0 input ready; bit 1 result valid; bit 2 result error |
| `0x5c` | Dot result | Signed int32 sum; consuming an AXI read response pops the result |

Weight codes 0/1/2 represent -1/0/+1; code 3 marks the result erroneous. Check the
error bit before consuming the result. Read a result only when valid. If submit
finds the arithmetic pipeline unable to accept a beat, it returns SLVERR and
does not consume the beat. Packet sums must fit int32; the target's maximum
6912-term dot product fits comfortably. A PL reload resets any abandoned partial
packet. Future inference control will provide an explicit context/reset protocol.

The completion IRQ is level-sensitive while a result is available. The UIO
driver disables interrupt delivery after an event; software reads the event
counter, handles/clears the source, and writes uint32 1 to UIO before the next
completion. The dot result stays stable across AXI read backpressure and is
popped on R-channel acceptance, not address acceptance.

Measured results and source/artifact hashes for the first successful deployment
are tracked in [the 2026-09-08 result record](results/control-2026-09-08.json).
The host automation subsequently reloaded the same firmware and repeated all 67
packets successfully, establishing that activation and testing are repeatable.
