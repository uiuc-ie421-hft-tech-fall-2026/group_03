# SystemVerilog wrapper generator

Context and maintenance notes for `sv_wrapper.py`.

## Purpose and usage

Keep this a small Python standard-library script. It exposes SystemVerilog logic
through a Verilog top-level module that Vivado's block-design **Add Module**
feature accepts. It adapts headers, not module implementations.

From the project root:

```bash
# Generate wrappers for selected RTL without editing any XPR (preferred).
python3 scripts/sv_wrapper.py --no-project rtl/bitnet_control.sv

# Generate wrappers for every .sv under rtl/.
python3 scripts/sv_wrapper.py --no-project

# Optionally register into a Vivado project file (rare; prefer Tcl builds).
python3 scripts/sv_wrapper.py rtl/bitnet_control.sv --project path/to/project.xpr
```

Outputs go beside the input: `<module>_wrapper.v`, and, when an enum input needs
casting, `<module>_bd_adapter.sv`. Parameters are forwarded and ports connect by
name. Source timescales are preserved. Generated files are overwritten on rerun;
handwritten files without the generator marker are protected.

With `--no-project`, the script only writes wrappers/adapters. The repository
Tcl build (`scripts/create_control_project.tcl`) registers those sources. Keep
original SV modules and packages registered as Design Sources. Select the `.v`
wrapper with **Add Module**.

## Opt out

Put this line comment anywhere in a source file:

```systemverilog
// sv_wrapper: skip
```

The marker is case-sensitive, allows whitespace, and must occupy the whole line
comment (no trailing explanation). A string containing the marker does not count.
The check runs before parsing. Package-only files and files carrying the generated
file marker are also skipped automatically.

Skipping does not delete existing wrappers, adapters, or project entries. It does
not exclude the original SV file from Vivado. Internal child modules do not need
individual `.v` wrappers just because their parent is used in a block design.

## Supported subset and typedef approach

- One or more non-nested ANSI modules per file (one wrapper per module); scalar or one-dimensional packed input/output/inout
  ports using ordinary wire/logic/reg/bit types, with optional signedness.
- Integer/untyped parameters and simple shared ordinary port declarations.
- `import package_name::*;` using a sibling `package_name.sv` file. Simple
  `localparam int` package constants are substituted into header expressions;
  qualified references such as `types_pkg::TOKEN_W` are supported for imported
  packages. Repeated imports are allowed. Regenerate after changing constants.
- Explicitly sized `typedef enum logic [range] {...} name;` package types on
  individual input/output declarations. The `.v` boundary exposes a vector.
  Enum inputs use an SV adapter with an explicit `package::type'(signal)` cast;
  enum outputs connect to ordinary vectors without an input cast.
- `$clog2(...)` in width expressions, including nested calls. Its arguments still
  undergo unresolved-name checks: `$clog2(UNKNOWN)` must fail.

This is a narrow regex-based adapter, not a full SV parser or elaborator. Do not
assume arbitrary typedefs, package syntax, parameter expressions, macros,
interfaces, unpacked arrays, or shared enum declarations work. Packed-struct
flattening is not implemented. For structs, the recommended extension is an SV
adapter exposing either a packed vector or separate field ports to the `.v`
wrapper. Keep type conversions inside SV.

No AXI protocol logic or interface metadata is added. Check Vivado's inferred
interface grouping and clock/reset associations separately.

## Build integration

The accelerator flow uses `--no-project` and repository-owned Tcl to register
sources. Run `python3 -m unittest discover -s scripts -p 'test_*.py'` for
generator regression tests; they use temporary fixtures and do not modify the
project.
