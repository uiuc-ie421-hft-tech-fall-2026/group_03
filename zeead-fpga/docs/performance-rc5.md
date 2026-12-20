# RC5: bounded performance work from stable main

Base: `main` **b1c8e69**, pushed 2026-10-07. Branch: `performance-rc5`.
**Goal: 200 MHz or higher and the highest correct, repeatable tok/s.**
Balance FMAX, sustainable DDR bandwidth, width and latency together.
Preserve the accepted 200 MHz RC4 bitstream and `~/bitnet-v1-rc4` rollback.

## Measured bottleneck

Two matched physical repetitions at 8/32 input tokens measure approximately
**6.457 / 5.417 decode tok/s**. Read-only stage sampling puts LM head at
**51% / 43%** of decode, projections at **24% / 22%**, attention at **11% / 24%**.
Head hardware time is about **78.8 ms**; useful weights imply 8.33 GB/s from
three 128-bit ports whose raw ceiling at 200 MHz is 9.6 GB/s. These are useful
traffic and sampled occupancy estimates, not direct DDR stall counters.
[Raw baseline](results/main-promotion-2026-10-07/profile.json).

Small negative setup slack is allowed with exact short board validation:
**up to 0.25 ns at 200 MHz**, nonnegative hold/pulse-width slack, and recorded
timing corner/test conditions. This is **board-validated, not timing-closed**;
cooler operation alone is not proof. Reassess the margin for any higher clock.

## First trial

- Change only LM-head read bursts from 16 to 64 beats; retain three ports,
  exact arithmetic and 200 MHz. This reduces address/transaction overhead
  without another head lane's DSP/BRAM/routing cost.
- Run the bounded DMA test, synthesize/route once, inspect exact timing and
  resource use, then compare identical board prompts and token IDs.
- Keep only a repeatable tok/s gain with correct output. If timing misses the
  existing small setup allowance or the speed gain is noise, one focused repair
  or park it. Do not spend a session polishing a losing trial.

## Subsequent choices, only after measurement

- Fourth head port if bandwidth headroom justifies routing risk. The older
  combined head4/burst64 trial fit resources but never completed routing.
- Reduce attention dependencies and cache/read stalls within the 32-input cap.
- Higher clock only with measured critical-path repairs and real DDR payoff;
  compare frequency, area, width and latency together.

No long simulations or long-context runs. Use short FPGA checks with **at most
32 input tokens**, preserve baseline/current build identities, and report failed
experiments honestly. Root Astra medium owns architecture; Luna high handles
bounded scripting/verification, Sol high only chosen heavy RTL implementation.
Main stays stable; push this branch and its progress to GitHub.

## Current checkpoint

The 64-beat candidate (`e4bb459`) passed 37 bounded LM-head DMA commands,
including exact logits/argmax, 4 KiB boundary splitting, stalls, faults and reset.
The full Vivado implementation completed and wrote
`system_wrapper.bit` (7,797,826 bytes). At the generated 200 MHz clock, routed
post-route timing is **−0.132 ns setup, +0.001 ns hold, and +1.000 ns pulse-width
slack**. Setup misses timing closure, while remaining within the documented
0.25 ns allowance; short board validation passed. The reports use Vivado
2025.2, device `xck26-sfvc784-2LV-c`, slow max-delay and fast min-delay corners;
the 200 MHz clock is generated from the physical 100 MHz PL clock. Full reports:
[timing report](results/rc5-burst64-2026-10-07/timing.rpt) and
[utilization report](results/rc5-burst64-2026-10-07/utilization.rpt).

Short board validation passed: autonomous exact-token checks, pause/resume,
second prompt, all three hidden captures, full model readback before and after,
and matched 8/32-token board comparisons. The measured decode means were
**6.6109645 tok/s (+2.3836%)** at 8 tokens and **5.5302132 tok/s (+2.0877%)**
at 32 tokens. This is a short board result, not timing closure. The offline
candidate installation passed cold load, warm reuse and chat/reset/quit. See
[the board result README](results/rc5-burst64-2026-10-07/README.md) and archived
raw evidence. Main's documentation-only follow-up `957850d` is merged.

Core synthesis passed: **83,894 LUTs, 69,739 registers, 134 BRAM tiles,
1,194 DSPs**—only two LUTs more than RC4, with no added DSP/BRAM use.
This is an OOC resource result; it is separate from the routed implementation.
