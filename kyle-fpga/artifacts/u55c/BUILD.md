# U55C image build

The image is based on the BitNet U55C source at commit `b876073098767df3c9617dd396f2add4a6788ad4`. The included patch embeds five quantizer and RoPE initialization tables when packaging the kernel for Vitis. The quantizer synthesized from those packaged sources passed 134,134 functional checks, including 111,360 elements from real model vectors. [Base source](https://github.com/pratyaygopal/bitnet-u55c/tree/b876073098767df3c9617dd396f2add4a6788ad4) · [Build patch](u55c-rom-packaging.patch)

Vivado and Vitis 2025.2 built and linked the image with AMD's `xilinx_u55c_gen3x16_xdma_3_202210_1` development platform, package version `1-3514517`. The linked image uses the U55C shell interface UUID `b7ac1abe-1e3e-1cb6-86d5-a81232452676`. The compatibility check confirmed the user-managed `bitnet_xrt:bitnet_xrt_1` compute unit and all four ports on the shared 2 GiB HBM group at address zero. [Image metadata](metadata.json) · [SHA-256](bitnet.xclbin.sha256)

Routed timing check: `200 MHz: routed setup WNS 0.003 ns, hold WHS 0.009 ns, zero failing endpoints`.

To rebuild, check out the base source, apply the patch with `git apply`, load the Vivado and Vitis environments, and point `PLATFORM` to the matching development `.xpfm`. Run `bash scripts/u55c_xrt.sh image` from that checkout. `U55C_SYNTH_JOBS=2 U55C_IMPL_JOBS=1` sets the job limits used for this build. The script writes the image checksum after timing and packaged clock checks pass.

The acceptance test on `hft03` is the manual `bash demo.sh` run in Guacamole. It checks the register probe, model HBM readback, and both FPGA token sequences. [Demo instructions](../../DEMO.md)
