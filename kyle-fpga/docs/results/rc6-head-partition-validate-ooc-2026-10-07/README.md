# Captured head-partition descriptor OOC timing

Candidate RTL commit `b8a5309` with probe script commit `efd77c6`, synthesized
out of context for `lm_head_partition_controller` with `PORTS=4` on
`xck26-sfvc784-2LV-c`. Vivado synthesis completed successfully. This is an
isolated controller result; it is not full-design timing signoff, board evidence,
or a baseline comparison.

Setup WNS is **+0.383 ns**, TNS **0.000 ns**. Hold fails: WHS **−0.124 ns**,
THS **−57.765 ns**, across **472 of 4,157** endpoints. Pulse-width WNS is
**+1.725 ns**, with no pulse failures. The isolated controller uses **988 LUT,
1,219 FF, 0 BRAM, and 0 DSP**.

The live command-to-decision query reports `NO_PATH` (145 source pins, 11
targets), consistent with the captured-descriptor staging. Captured descriptor
and endpoint checks have positive setup slack in the included focused reports.
That does not remove the OOC hold failures or establish full-design behavior.

Source SHA-256 values are listed in `source-hashes.txt`. Artifacts include the
complete OOC synthesis log and console output, the probe Tcl, overall timing and
utilization reports, focused captured/live path reports, and the queried
collections.
