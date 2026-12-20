# RC6 weight-buffer combined bounded verification

- RTL/source commit: `74ce7a36d6c42328029f8bfb747ac5848b9101c0` (branch `performance-rc6-weight-buffer`).
- Verification executed against that frozen RTL tree; documentation-only commit `fcbf319` was present at audit time. No RTL, tests, or scripts changed during these checks.
- Four requested checks passed. The result manifests contain 58 source-file hashes total; all 58 matched the current source bytes.

| Check | Command | Result |
|---|---|---|
| Vector | `.venv/bin/python -m tools.sim_vector --quick --no-reference` | 33 commands; 4,333 operand beats; 7,248 expected result beats; 57,984 elements; 2 rejected descriptors. |
| Radix-3 parallel matvec | `.venv/bin/python -m tools.sim_radix3_matvec --parallel-dma --shared-quant --ports 4 --quick` | 7 cases, 59 rows; 4-port shared-quant DMA simulation passed. |
| Short softmax | `.venv/bin/python -m tools.sim_softmax_short` | 23 rows, 297 probabilities, maximum row length 32; passed. |
| Decoder engine | `.venv/bin/python -m tools.sim_decoder --engine --bounded` | 140 decoder commands passed; bounded run, actual controllers with behavioral arithmetic peers, maximum 5 generated tokens. |

This is bounded simulation evidence only. It does not establish full-model numerical correctness, board throughput, synthesis timing, or deployment readiness. The decoder check uses behavioral math peers and is not arithmetic/DMA integration.

Each row's JSON result manifest and corresponding simulator log are archived beside this receipt.
