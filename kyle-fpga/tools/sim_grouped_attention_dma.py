"""Verify grouped attention through stalled AXI DDR reads and writes."""
import json
from pathlib import Path
import re
import shutil
import subprocess
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    sources = ['rtl/' + name + '.sv' for name in [
        'bitnet_float_pkg', 'bitnet_board_pkg', 'bitnet_fp32_pkg', 'fp32_fma',
        'fp32_exp_negative', 'fp32_divide', 'softmax_row_engine',
        'attention_qk_engine', 'attention_group_qk', 'attention_weighted_v',
        'attention_group_v', 'attention_group_head', 'axi_read_stream',
        'axi_write_stream', 'attention_group_dma']]
    sources += ['tests/axi_test_memory.sv', 'tests/attention_group_dma_tb.sv']
    hashes = {p: sha256(ROOT / p) for p in sources + ['tools/sim_grouped_attention_dma.py']}
    for heads in (2, 4):
        fixtures = ROOT / f'build/grouped-attention-{heads}'
        receipt = json.loads((fixtures / 'results.json').read_text())
        if not receipt['passed'] or receipt['heads'] != heads:
            raise ValueError('Grouped arithmetic fixtures not accepted')
        for path, digest in receipt['sources'].items():
            if sha256(ROOT / path) != digest:
                raise ValueError(f'Stale grouped arithmetic source: {path}')
        if sha256(fixtures / 'vectors.txt') != receipt['fixture_sha256']:
            raise ValueError('Stale grouped arithmetic fixtures')
        out = ROOT / f'build/grouped-attention-dma-{heads}'
        out.mkdir(parents=True, exist_ok=True)
        (out / 'results.json').unlink(missing_ok=True)
        shutil.copyfile(fixtures / 'vectors.txt', out / 'vectors.txt')
        logs = []
        commands = [
            ['xvlog', '--sv', *[str(ROOT / p) for p in sources]],
            ['xelab', 'attention_group_dma_tb', '-generic_top', f'HEADS={heads}', '-s', 'group_dma_sim'],
            ['xsim', 'group_dma_sim', '-runall'],
        ]
        for command in commands:
            run = subprocess.run(['/tools/Xilinx/2025.2/Vivado/bin/' + command[0], *command[1:]],
                                 cwd=out, capture_output=True, text=True)
            log = run.stdout + run.stderr
            logs.append(log)
            print(log, end='', flush=True)
            (out / 'run.log').write_text(''.join(logs))
            if run.returncode or 'Fatal:' in log or 'FATAL' in log:
                raise RuntimeError(f'{command[0]} failed')
            expected = f'PASS: {receipt["commands"] + 37} grouped attention DMA commands at {heads} heads'
            if command[0] == 'xsim' and expected not in log:
                raise RuntimeError('Grouped DMA simulation incomplete')
        if any(sha256(ROOT / p) != digest for p, digest in hashes.items()):
            raise ValueError('Grouped DMA source drift')
        if sha256(out / 'vectors.txt') != receipt['fixture_sha256']:
            raise ValueError('Grouped DMA fixture drift')
        profiles = [dict(zip(['case', 'heads', 'tokens', 'cycles', 'read_beats', 'write_beats', 'read_wait'],
                            map(int, match))) for match in re.findall(
            r'PROFILE case=(\d+) heads=(\d+) tokens=(\d+) cycles=(\d+) read_beats=(\d+) write_beats=(\d+) read_wait=(\d+)',
            ''.join(logs))]
        if len(profiles) != receipt['commands']:
            raise ValueError('Missing grouped DMA profiles')
        result = dict(passed=True, heads=heads, fixture_commands=receipt['commands'],
                      extra_completed_commands=37, profiles=profiles, sources=hashes,
                      fixture_sha256=receipt['fixture_sha256'],
                      arithmetic_receipt_sha256=sha256(fixtures / 'results.json'),
                      scope='Grouped AXI DMA with exact BF16 output, one K/V read per group, '
                            'queued stalls, faults, aliases, boundaries and system reset; '
                            'no layer integration, routing or physical performance acceptance.')
        (out / 'results.json').write_text(json.dumps(result, indent=2) + '\n')


if __name__ == '__main__':
    main()
