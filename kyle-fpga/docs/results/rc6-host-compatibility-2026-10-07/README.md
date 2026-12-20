# New host transport with existing RC5 firmware

The updated chat/transport tools were staged in `/home/ubuntu/bitnet`; no FPGA
image was deployed. One 8-input-token prompt and two decode outputs completed.
Prefill `[9906]` and decode `[0, 2650]` match the corresponding prefix in the
accepted RC5 board profile. The completion omits optional bandwidth telemetry,
as required when the firmware does not advertise that capability.

This checks backwards compatibility, not RC6 hardware or a speed improvement.
The two-output sample is not a matched performance comparison. The installed
RC5 release directory was not changed.

Profile SHA-256: `0b65d6b4af21bdcdb2494821bcea318ce56c9038c55c6373d7a5f7b41030bb2d`.
