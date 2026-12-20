"""Generate U55C packaging sources with self-contained ROMs and banked flags."""

import argparse
import re
from pathlib import Path


SOURCES = {
    "bf16_quant_params.sv": {"quant_scale.mem": (32, 385)},
    "rope_coefficients.sv": {
        "rope_frequency.mem": (32, 64),
        "rope_atan.mem": (54, 40),
    },
}
READMEM = re.compile(
    r'^(?P<indent> +)(?P<initial>initial )?\$readmemh\("(?P<file>\w+\.mem)",'
    r'\s*(?P<array>\w+)\);$', re.MULTILINE
)


def values_from(path, width, depth):
    values = path.read_text().split()
    if len(values) != depth or any(
        not re.fullmatch(r"[0-9a-fA-F]+", word) or int(word, 16) >= 1 << width
        for word in values
    ):
        raise ValueError(f"Invalid ROM contents in {path}")
    return values


def assign_rom(array, values, width, indent):
    return [f"{indent}{array}[{index}] = {width}'h{word};" for index, word in enumerate(values)]


def inline_coefficients(rtl_dir):
    source = rtl_dir / 'bf16_quant_element.sv'
    text = source.read_text()
    load = ('        $readmemh("quant_coeff.mem",coefficient_init);\n'
            '        for(integer i=0;i<16384;i++) coefficient_main[i]=coefficient_init[i];\n'
            '        for(integer i=0;i<128;i++) coefficient_floor[i]=coefficient_init[16384+i];')
    temporary = '    logic [14:0] coefficient_init[0:16511];\n'
    if text.count(load) != 1 or text.count(temporary) != 1:
        raise ValueError(f'Unexpected coefficient initialization in {source}')
    values = values_from(rtl_dir / 'quant_coeff.mem', 15, 16512)
    assignments = (assign_rom('coefficient_main', values[:16384], 15, '        ') +
                   assign_rom('coefficient_floor', values[16384:], 15, '        '))
    return text.replace(temporary, '').replace(load, '\n'.join(assignments))


def inline_source(source, tables):
    text = source.read_text()
    loads = list(READMEM.finditer(text))
    if sorted(load["file"] for load in loads) != sorted(tables):
        raise ValueError(f"Unexpected ROM loads in {source}")

    def replace(match):
        table = match["file"]
        width, depth = tables[table]
        values = values_from(source.parent / table, width, depth)
        indent = match["indent"]
        body_indent = indent + "    " if match["initial"] else indent
        lines = [f"{body_indent}// Initialized directly from {table} for the packaged kernel."]
        lines.extend(assign_rom(match['array'], values, width, body_indent))
        if match["initial"]:
            lines = [f"{indent}initial begin", *lines, f"{indent}end"]
        return "\n".join(lines)

    result = READMEM.sub(replace, text)
    if "$readmem" in result:
        raise ValueError(f"Non-inlined memory-file reference in {source}")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rtl_dir", type=Path)
    parser.add_argument("output_dir", type=Path)
    args = parser.parse_args()
    args.output_dir.mkdir(parents=True, exist_ok=True)
    for name, tables in SOURCES.items():
        (args.output_dir / name).write_text(inline_source(args.rtl_dir / name, tables))
    (args.output_dir / 'bf16_quant_element.sv').write_text(inline_coefficients(args.rtl_dir))
    # Every file with a BITNET_CHANNEL_* branch gets the defines, scoped to itself;
    # one left out would silently compile its KV260 branch into the kernel.
    banked = ('bitnet_control.sv', 'layer_controller.sv', 'vector_dma.sv', 'lm_head_parallel_dma.sv',
              'axi_read_stream.sv')
    missed = [path.name for path in sorted(args.rtl_dir.glob('*.sv')) if path.name not in banked
              and re.search(r'`ifn?def BITNET_CHANNEL_', path.read_text())]
    if missed:
        raise ValueError(f'BITNET_CHANNEL_* branches outside the banked list: {missed}')
    for name in banked:
        defines = ('BITNET_CHANNEL_PORTS', 'BITNET_CHANNEL_IMAGES')
        source = (args.rtl_dir / name).read_text()
        (args.output_dir / name).write_text(
            ''.join(f'`define {flag}\n' for flag in defines) + source +
            ''.join(f'`undef {flag}\n' for flag in defines))


if __name__ == "__main__":
    main()
