#!/usr/bin/env python3
"""Generate a Verilog module-reference wrapper for a simple ANSI SV module.

Supports scalar / one-dimensional packed ports and integer/untyped parameters.
Supports sibling package int constants and explicitly sized logic enum ports.
Rejects other typedefs, interfaces, unpacked arrays and preprocessing in headers. This is a header adapter, not a general SystemVerilog parser.
Add // sv_wrapper: skip to a source file to skip generation for it.
Existing wrappers and project entries are left in place.
"""

import argparse
from pathlib import Path
import re
import xml.etree.ElementTree as ET
from xml.sax.saxutils import quoteattr
import os


IDENT = r"[A-Za-z_][A-Za-z0-9_$]*"
TOKEN = re.compile(r'"(?:\\.|[^"\\])*"|//[^\n]*|/\*.*?\*/', re.S)


def split_items(text):
    """Split commas only outside balanced delimiters and strings."""
    items, stack, start = [], [], 0
    quoted = escaped = False
    for i, char in enumerate(text):
        if quoted:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                quoted = False
            continue
        if char == '"':
            quoted = True
        elif char in "([{":
            stack.append(char)
        elif char in ")]}":
            if not stack or stack.pop() != dict(zip(")]}", "([{"))[char]:
                raise ValueError("Unbalanced header delimiters")
        elif char == "," and not stack:
            items.append(text[start:i].strip())
            start = i + 1
    if stack or quoted:
        raise ValueError("Unterminated header expression")
    items.append(text[start:].strip())
    return items if text.strip() else []


def group(text):
    text = text.lstrip()
    if not text.startswith("("):
        raise ValueError("Expected an ANSI parameter or port list")
    depth = 0
    quoted = escaped = False
    for i, char in enumerate(text):
        if quoted:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                quoted = False
            continue
        if char == '"':
            quoted = True
        elif char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return text[1:i], text[i + 1:].lstrip()
    raise ValueError("Unterminated module header")


def verilog_expression(expr):
    # Reject SV-specific expressions instead of silently changing their meaning.
    literals_removed = re.sub(r"\b\d+'[sS]?[bBoOdDhH][0-9a-fA-F_xXzZ?]+", "0", expr)
    if (not expr.strip() or re.search(r"[`'{};\"\\]|::|\b(?:int|logic|bit)\b", literals_removed)
            or re.search(r"[^\w\s$()+*/%<>=!&|^~?:.\-]", literals_removed)):
        raise ValueError(f"Unsupported header expression: {expr!r}")
    return expr.strip()


def generate(source):
    clean = TOKEN.sub(lambda m: " " if m[0].startswith(("//", "/*")) else m[0], source)
    modules = list(re.finditer(r"\bmodule\s+(" + IDENT + r")\b", clean))
    if len(modules) != 1:
        raise ValueError("Expected exactly one module per input file")
    match = modules[0]
    if re.search(r"^\s*`(?!timescale\b|default_nettype\b)", clean[:match.start()], re.M):
        raise ValueError("Preprocessing before the module is unsupported")
    name = match[1]
    rest = clean[match.end():].lstrip()
    parameters, parameter_names = [], []
    if rest.startswith("#"):
        header, rest = group(rest[1:])
        inherited = ""
        for item in split_items(header):
            explicit = re.match(r"parameter\b\s*", item)
            if explicit:
                item = item[explicit.end():]
                inherited = ""
            declaration, sep, value = item.partition("=")
            pm = re.fullmatch(r"\s*(?:(int|integer)\s+)?(" + IDENT + r")\s*", declaration)
            if not sep or not pm:
                raise ValueError(f"Unsupported parameter declaration: {item}")
            if pm[1]:
                inherited = "integer "
            parameters.append(f"parameter {inherited}{pm[2]} = {verilog_expression(value)}")
            parameter_names.append(pm[2])
    header, rest = group(rest)
    if not rest.startswith(";"):
        raise ValueError("Expected ';' after module header")
    ports, port_names = [], []
    inherited = None
    for item in split_items(header):
        pm = re.fullmatch(
            r"(?:(input|output|inout)\s+(?:(?:wire|logic|reg|bit)\s+)?"
            r"(signed\s+)?(\[[^\[\]]+\]\s*)?)?(" + IDENT + r")", item)
        if not pm or (not pm[1] and inherited is None):
            raise ValueError(f"Unsupported port declaration: {item}")
        if pm[1]:
            direction, signed, width = pm[1], pm[2] or "", pm[3] or ""
            if width:
                verilog_expression(width.strip()[1:-1])
            inherited = f"{direction} wire {signed}{width}"
        ports.append(inherited + pm[4])
        port_names.append(pm[4])
    if len(set(parameter_names + port_names)) != len(parameter_names + port_names):
        raise ValueError("Duplicate parameter or port name")
    result = f"// Generated by sv_wrapper.py; regenerate after changing the SV header.\nmodule {name}_wrapper"
    if parameters:
        result += " #(\n    " + ",\n    ".join(parameters) + "\n)"
    result += " (\n    " + ",\n    ".join(ports) + "\n);\n\n" + name
    if parameters:
        result += " #(\n    " + ",\n    ".join(f".{p}({p})" for p in parameter_names) + "\n)"
    result += " u_core (\n    " + ",\n    ".join(f".{p}({p})" for p in port_names) + "\n);\n\nendmodule\n"
    return name + "_wrapper", result


def module_sources(source):
    """Yield standalone modules, preserving compilation-unit imports/directives."""
    clean = TOKEN.sub(lambda m: " " * len(m[0]) if m[0].startswith(("//", "/*", '"')) else m[0], source)
    boundaries = list(re.finditer(r"\b(module|endmodule)\b", clean))
    if not boundaries:
        yield source
        return
    prefix, end = "", 0
    if len(boundaries) % 2:
        raise ValueError("Unbalanced module/endmodule declarations")
    for start, stop in zip(boundaries[::2], boundaries[1::2]):
        if start[0] != "module" or stop[0] != "endmodule":
            raise ValueError("Nested modules are unsupported")
        prefix += source[end:start.start()]
        yield prefix + source[start.start():stop.end()]
        # An optional endmodule label belongs to the preceding module.
        label = re.match(r"\s*:\s*" + IDENT, clean[stop.end():])
        end = stop.end() + (label.end() if label else 0)


def prepare_source(source, path):
    """Resolve simple package constants and enum ports at the BD boundary."""
    clean = TOKEN.sub(lambda m: " " if m[0].startswith(("//", "/*")) else m[0], source)
    if not re.search(r"\bmodule\b", clean) and re.search(r"\bpackage\b", clean):
        return None
    imports = re.findall(r"import\s+(" + IDENT + r")::\*\s*;", clean)
    constants, enums = {}, {}
    for package in dict.fromkeys(imports):
        package_source = (path.parent / (package + ".sv")).read_text()
        package_source = TOKEN.sub(lambda m: " " if m[0].startswith(("//", "/*")) else m[0], package_source)
        for key, value in re.findall(r"localparam\s+int\s+(" + IDENT + r")\s*=\s*([^;]+);", package_source):
            if key in constants:
                raise ValueError(f"Ambiguous imported constant: {key}")
            constants[key] = value.strip()
            constants[package + "::" + key] = value.strip()
        for width, name in re.findall(r"typedef\s+enum\s+logic\s*(\[[^]]+\])\s*\{[^}]*\}\s*(" + IDENT + r")\s*;", package_source):
            if name in enums:
                raise ValueError(f"Ambiguous imported enum: {name}")
            enums[name] = (width, package + "::" + name)
    # Only alter the header; the original implementation remains untouched.
    declarations = TOKEN.sub(lambda m: " " * len(m[0]), clean)
    start = re.search(r"\bmodule\s+" + IDENT, declarations)
    if start is None:
        raise ValueError("Expected a module or package")
    if len(re.findall(r"\bmodule\s+" + IDENT, declarations)) != 1:
        raise ValueError("Expected exactly one module per input file")
    if re.search(r"^\s*`(?!timescale\b|default_nettype\b)", clean, re.M):
        raise ValueError("Preprocessing is unsupported")
    end = clean.find(";", start.end())
    header = clean[start.start():end + 1]
    casts = {}
    for enum, (width, qualified) in enums.items():
        # Match an individual enum port; shared enum declarations are unsupported.
        pattern = r"\b(input|output)\s+" + re.escape(enum) + r"\s+(" + IDENT + r")(?=\s*[,\)])"
        def flatten(match):
            if match[1] == "input":
                casts[match[2]] = qualified
            return match[1] + " logic " + width + " " + match[2]
        header = re.sub(pattern, flatten, header)
    local_parameters = set(re.findall(r"\bparameter\s+(?:int\s+|integer\s+)?(" + IDENT + r")", header))
    def expand(match, seen=frozenset()):
        key = match[0]
        if key in local_parameters or key not in constants:
            return key
        if key in seen:
            raise ValueError(f"Circular package constant: {key}")
        value = re.sub(IDENT + r"(?:::\s*" + IDENT + r")?",
                       lambda m: expand(m, seen | {key}), constants[key])
        return "(" + value + ")"
    header = re.sub(IDENT + r"(?:::\s*" + IDENT + r")?", expand, header)
    name, wrapper = generate(header + "\nendmodule")
    # Catch unresolved package names instead of emitting invalid Verilog widths.
    for width in re.findall(r"\[([^]]+)\]", wrapper):
        # $clog2 is supported in Vivado Verilog width expressions. Keep
        # checking its arguments so $clog2(UNKNOWN) still reports an error.
        names = re.sub(r"\$clog2(?=\s*\()", "", width)
        unresolved = set(re.findall(IDENT, names)) - local_parameters
        if unresolved:
            raise ValueError("Unresolved width names: " + ", ".join(sorted(unresolved)))
    timescale = re.search(r"`timescale[^\n]*", source)
    if timescale:
        wrapper = wrapper.replace("\nmodule ", "\n" + timescale[0] + "\nmodule ", 1)
    adapter = None
    if casts:
        adapter_name = name.removesuffix("_wrapper") + "_bd_adapter"
        adapter = wrapper.replace("module " + name, "module " + adapter_name, 1)
        for port, kind in casts.items():
            adapter = adapter.replace(f".{port}({port})", f".{port}({kind}'({port}))")
        core = name.removesuffix("_wrapper")
        wrapper = re.sub(r"\b" + re.escape(core) + r"(?=\s+(?:#|u_core))", adapter_name, wrapper)
        adapter = (path.with_name(adapter_name + ".sv"), adapter)
    return name, wrapper, adapter


def add_to_project(project, outputs):
    text = project.read_text()
    root = ET.fromstring(text)
    sources = root.find("./FileSets/FileSet[@Name='sources_1']")
    if sources is None:
        raise ValueError("Project has no sources_1 fileset")
    existing = {f.get("Path") for f in sources.findall("File")}
    entries = []
    for output in outputs:
        relative = Path(os.path.relpath(output.resolve(), project.resolve().parent)).as_posix()
        path = "$PPRDIR/" + relative
        srcdir = project.stem + ".srcs/"
        if relative.startswith(srcdir):
            path = "$PSRCDIR/" + relative[len(srcdir):]
        if path in existing:
            continue
        entries.append(
            '      <File Path=' + quoteattr(path) + '>\n'
            '        <FileInfo>\n'
            '          <Attr Name="FileType" Val="' + ("SystemVerilog" if output.suffix == ".sv" else "Verilog") + '"/>\n'
            '          <Attr Name="UsedIn" Val="synthesis"/>\n'
            '          <Attr Name="UsedIn" Val="implementation"/>\n'
            '          <Attr Name="UsedIn" Val="simulation"/>\n'
            '        </FileInfo>\n'
            '      </File>\n')
        existing.add(path)
    if entries:
        start = re.search(r'<FileSet\b[^>]*\bName="sources_1"[^>]*>', text).end()
        position = text.index("      <Config>", start)
        updated = text[:position] + "".join(entries) + text[position:]
        ET.fromstring(updated)
        project.write_text(updated)


def main():
    base = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, nargs="*", help=".sv files (default: all rtl/*.sv)")
    parser.add_argument("--project", type=Path, default=None,
                        help="Optional .xpr to register wrappers into (default: none)")
    parser.add_argument("--no-project", action="store_true",
                        help="Generate wrappers only; repository-owned Tcl will register sources")
    args = parser.parse_args()
    try:
        if args.project is None:
            args.no_project = True
        if not args.no_project:
            ET.parse(args.project)  # Check project before writing wrappers.
        inputs = args.source or sorted((base / "rtl").glob("*.sv"))
        if not inputs:
            raise ValueError("No .sv files found")
        generated = []
        for source in inputs:
            if source.suffix != ".sv":
                raise ValueError("Input must have the .sv extension")
            content = source.read_text()
            if any(re.fullmatch(r"//\s*sv_wrapper:\s*skip\s*", token[0])
                   for token in TOKEN.finditer(content)):
                print(f"Skipped by comment: {source.name}")
                continue
            if content.startswith("// Generated by sv_wrapper.py;"):
                continue
            for module_source in module_sources(content):
                try:
                    prepared = prepare_source(module_source, source)
                except ValueError as error:
                    raise ValueError(f"{source.name}: {error}") from error
                if prepared is None:
                    print(f"Skipped package: {source.name}")
                    continue
                name, result, adapter = prepared
                if adapter:
                    adapter_path, adapter_text = adapter
                    if adapter_path.exists() and not adapter_path.read_text().startswith("// Generated by sv_wrapper.py;"):
                        raise ValueError(f"Refusing to overwrite handwritten file: {adapter_path}")
                    generated.append(adapter)
                output = source.with_name(name + ".v")
                if output.exists() and not output.read_text().startswith("// Generated by sv_wrapper.py;"):
                    raise ValueError(f"Refusing to overwrite handwritten file: {output}")
                generated.append((output, result))
        for output, result in generated:
            output.write_text(result)
        if not args.no_project:
            add_to_project(args.project, [output for output, _ in generated])
        for output, _ in generated:
            print(f"Generated{' and registered' if not args.no_project else ''}: {output}")
        if not args.no_project:
            print("If Vivado is open, reopen the project to reload Sources.")
    except (OSError, ValueError, ET.ParseError) as error:
        parser.exit(1, f"error: {error}\n")


if __name__ == "__main__":
    main()
