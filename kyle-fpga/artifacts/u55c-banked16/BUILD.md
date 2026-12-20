# 16-lane U55C image

The banked build starts at Zeead's `u55c-port-control` commit `4dd5a90f44199a810854ae2daa9ffaed86bf17f1`. It enables the existing 16-lane matvec and vocabulary head, packages their ROM tables as literal initial values, and assigns lane weights to separate 512 MiB HBM pseudo-channels. HBM 0–2 hold the contiguous ABI 2 model, KV cache and scratch. Lane weights occupy HBM 3–18. Each lane also reaches the common memory it needs for activations and results. The packed kernel adds one vector and one attention interface.

The existing model splits into sixteen files of 68,079,616 bytes each. The packer reassembled and checked the tensors. The decoder layer test matched 434,560 BF16 intermediates. The full-model RTL simulation ran 30 layers and returned the expected token `11` for BOS, with reads on all sixteen weight lanes. The linked image's shell interface UUID and every lane's address aperture were verified. [Link metadata](metadata.json) · [Channel checksums](channels.sha256)

Vitis scaled the 200 MHz target to 197.6 MHz and packaged DATA_CLK at 197 MHz. Routed setup WNS at 200 MHz was -0.059 ns, confined to the kernel clock. Hold and pulse-width checks passed. All 166 routed bus-skew checks passed. [AMD clock scaling guidance](https://docs.amd.com/r/en-US/Vitis-Guidance-Messaging-UG1315/Kernel-Timing-Failure?contentId=Hywr1Ia4V86sdQM7t9YFCg)

To rebuild, apply the included patch to the base commit. Load Vivado and Vitis 2025.2, set `PLATFORM` to the development `.xpfm` for `xilinx_u55c_gen3x16_xdma_3_202210_1`, and run `bash boards/u55c/vitis/link_banked.sh` from the patched checkout. The bitstream is packaged as an XRT user-region image. [Build patch](u55c-banked16.patch) · [Image checksum](bitnet_u55c.xclbin.sha256)

Card acceptance and decode throughput are measured by a manual `bash demo.sh banked bench` run on `hft03`. [Demo instructions](../../DEMO.md)
