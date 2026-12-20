# Combined RoPE rounding and generation append candidate

RTL `6591a02`, branch `performance-rc6-round-append`, based on `20b7f11`.
Hardware changes from the preceding candidate: exact RoPE classification
registers, exact split frequency multiplication, and a registered external token
append write to generation RAM.

Combined-tree checks passed with source hashes verified:
- Vector quick: 33 commands, 57,984 elements, full vector widths retained.
- Generation quick: 23 commands with a 32-token context, including pending-write
  reset cancellation, consecutive appends, immediate start and generated pushes.

Independent component evidence is retained in the RoPE and generation append
receipts. The preceding weight-buffer build failed final setup at −0.593 ns and was not
deployed. This candidate is ready for full 250 MHz implementation; no board test
has run. The vector check was repeated after integrating the multiply helper.
These checks do not establish timing closure or DDR throughput.

RAM repair follow-up: RTL `eb1112c` gives generation tokens one explicit write
port. The combined 23-command quick check was repeated and its source hashes
verified. Vector/RoPE sources are unchanged from the preceding passing check.
Full-depth standalone synthesis confirms 2 BRAM; full repaired timing pending.
