"""Validate the fixed PS input and the bitstream's generated control clock."""
import math
from pathlib import Path


def validate_clock(record, nominal_hz):
    if type(nominal_hz) is not int or not 0 < nominal_hz < 2**32:
        raise ValueError('Invalid nominal PL clock')
    if record.get('nominal_hz') != nominal_hz:
        raise ValueError('Clock receipt differs from board configuration')
    for key in ('input_period_ns', 'output_period_ns'):
        if type(record.get(key)) not in (int, float) or not math.isfinite(record[key]) or record[key] <= 0:
            raise ValueError('Invalid constrained clock period')
    if abs(record['input_period_ns']-10.0) > 1e-9:
        raise ValueError('PS input must be constrained to 100 MHz')
    # Vivado prints clock properties to picosecond precision.
    if abs(record['output_period_ns']-1e9/nominal_hz) > .000501:
        raise ValueError('Generated clock period differs from nominal frequency')
    if not str(record.get('output_clock', '')).startswith('clk_out1_'):
        raise ValueError('Control must use the Clocking Wizard output')
    return record


def check_input_clock(summary=None):
    if summary is None:
        summary=Path('/sys/kernel/debug/clk/clk_summary').read_text()
    rows=[line.split() for line in summary.splitlines() if line.split()[:1]==['pl0_ref']]
    if len(rows)!=1 or len(rows[0])<9 or rows[0][-1]!='Y':
        raise ValueError('Expected one enabled PL0 input clock')
    hz=int(rows[0][4])
    if not 99_999_000 <= hz <= 100_000_000:
        raise ValueError(f'PL0 is {hz} Hz; this package requires the nominal 100 MHz board input')
    return hz
