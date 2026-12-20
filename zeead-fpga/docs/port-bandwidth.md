# Concurrent HP0/HP1 bandwidth

On 2026-09-12, the deployed `0x3fff` firmware sustained **3.009 GB/s aggregate
reads** with its HP0 checksum reader and HP1 matrix engine running concurrently.
Each engine alone sustained about 1.505 GB/s. Both shared-address and
separate-address trials showed less than 0.001% mean engine-cycle increase.
This supports implementing and measuring parallel vocabulary partitions; it
does not establish a dual-head or chatbot speedup.

| Layout | HP0 alone | HP1 alone | Both, aggregate reads |
| --- | --- | --- | --- |
| Same weight addresses | 1.5056 GB/s | 1.5054 GB/s | 3.0093 GB/s |
| Separate scratch addresses | 1.5056 GB/s | 1.5054 GB/s | 3.0092 GB/s |

Rates use the whole host launch-to-completion interval, including sequential
MMIO launches and polling. Each of the six groups has six samples, alternating
which engine launches first. Both busy bits were observed during every combined
trial. Active transactions last about 4.7 ms. HP1 also writes 16,384 bytes per
command; this small write traffic is excluded from reported read bandwidth.

The fixture is a 4096-row, 6912-column ternary matrix: 7,077,888 weight bytes,
6912 int8 activation bytes and 16,384 int32 result bytes. Activations are one;
alternating rows contain all +1 or all -1 weights. The CPU checks every result
against +6912 or -6912. HP0 reads either the same weights or a separate patterned
7,077,888-byte region and checks its XOR checksum. The program checks exact beat
counts, successful completion, unchanged inputs and guards around all buffers.
All writes are confined to the reserved scratch allocation. The subsequent
full 1,179,783,168-byte resident model comparison passed, as did the 542 tensor
hashes in the packed file. No firmware change was needed.

HP0 has about 27,675 memory-wait cycles and HP1 about 27,730 per command,
essentially unchanged during concurrency. These counters count cycles with
outstanding reads but no RVALID; they are not a complete compute-utilization
measurement. HP1 reports zero cycles where a valid weight beat waits for its
compute consumer. These results cover these engines, addresses, burst settings
and short transfers, not every DDR access pattern or full-model context.

## Reproduce

Use the repository SSH skill to establish the master connection. The deployed
generation context must be released through `/quit` or `/reset`, and other
physical clients must be idle. The benchmark holds the shared UIO lock.

After the standard `python3 -m tools.kria_control push` builds the PS tools:

```bash
python3 -m tools.kria_control port-bandwidth-test
python3 -m tools.port_bandwidth_report build/board/port-bandwidth-results.json
python3 -m tools.kria_control verify-model
```

For just this tool on an already provisioned board, copy
`ps/port_bandwidth_bench.c` and `ps/Makefile` to `/home/ubuntu/bitnet/ps/`, then run
on Kria:

```bash
cd /home/ubuntu/bitnet
make -C ps port_bandwidth_bench
sudo ps/port_bandwidth_bench build/port-bandwidth-results.json
sudo python3 tools/board_model.py verify build/model --results build/post-bandwidth-model-verify.json
```

The direct commands above were physically exercised. The new `kria_control`
command wraps the same invocation and downloads the JSON. A timeout leaves an
explicit failure; inspect the engines before another hardware operation.

[Raw trials](results/port-bandwidth-2026-09-12/measurements.json),
[validated summary](results/port-bandwidth-2026-09-12/summary.json),
[source/artifact receipt](results/port-bandwidth-2026-09-12/receipt.json), and
[post-test model verification](results/port-bandwidth-2026-09-12/post-model-verify.json).

Next, split vocabulary rows across HP0 and HP1 head instances, preserve exact
accumulation and lowest-index ties, drain both engines on faults, and verify
fit/timing and complete captured logits before measuring autonomous generation.
The current head's approximately 0.451-second runtime makes this a useful target;
the observed port bandwidth alone is insufficient to predict its final speedup.
