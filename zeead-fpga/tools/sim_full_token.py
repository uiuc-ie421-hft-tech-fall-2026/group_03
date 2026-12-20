"""Generate real tokens from the full packed model through public AXI-Lite control.

The whole 2 GB reservation (model image, KV cache, scratch) is one simulated
memory; generation runs embedding, all 30 decoder layers, final norm and the
LM head, and each generated token is checked against the CPU reference
(build/reference/full_model, from tools.model_reference).

Default prompt [128000, 9906] with two generated tokens: the reference predicts
11, and with 11 appended the reference's own next prefix predicts 358.
Needs build/model (tools.pack_model) and build/reference/full_model. Expect hours.

--channel-images (16 channels): the matvec and LM head lanes read the per-channel
images from tools.pack_model --channels 16 instead of the contiguous image. The
contiguous projection weights are poisoned (0xFF, not a radix-3 byte), the
U55C board package is compiled in, and the memory doubles to 4 GB as two 2 GB
banks (xsim corrupts a single array above 2 GB). The images fill the upper
bank at 2 GB with a 128 MiB stride (on hardware the stride is a 512 MiB
pseudo-channel). Needs about 2 GB more RAM.

Before reset the testbench checks the loaded memory against model.bin and the
channel images (stride samples, every poisoned range, every unpoisoned tensor,
the embedding rows it will use, unloaded KV and scratch) and stops at time zero
on the first mismatch.
"""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

import numpy as np

from tools.fetch_model import sha256
from tools.model_spec import ROOT

# Same compile list as tools.sim_layer --control.
CONTROL_SOURCES = ['rtl/' + n for n in (
    'bitnet_board_pkg.sv bitnet_model_pkg.sv bitnet_layer_pkg.sv kv_cache_controller.sv '
    'multihead_attention_controller.sv layer_controller.sv bitnet_float_pkg.sv bitnet_fp32_pkg.sv '
    'fp32_divide.sv fp32_sqrt.sv fp32_cascade_sum.sv bf16_vector_core.sv bitnet_rope_pkg.sv '
    'rope_coefficients.sv bf16_rope_pair.sv rope_head_engine.sv axi_read_stream.sv axi_write_stream.sv '
    'vector_dma.sv fp32_fma.sv fp32_exp_negative.sv bf16_attention_score.sv attention_qk_engine.sv '
    'softmax_row_engine.sv attention_probability_engine.sv attention_weighted_v.sv attention_head_engine.sv '
    'attention_dma.sv bf16_quant_params.sv bf16_quant_element.sv bf16_quantizer.sv bf16_mul.sv '
    'bf16_projection_scale.sv ternary_dot.sv ternary_matvec.sv matvec_dma.sv radix3_decode.sv '
    'radix3_matvec.sv attention_group_qk.sv attention_group_v.sv attention_group_head.sv '
    'attention_group_dma.sv quantized_activation_fanout.sv bf16_shared_quantizer.sv '
    'matvec_partition_controller.sv matvec_parallel_dma.sv ddr_test_engine.sv embedding_controller.sv '
    'decoder_controller.sv decoder_engine.sv lm_head_round.sv lm_head_dot.sv lm_head_stream_dot.sv '
    'lm_head_engine.sv lm_head_dma.sv lm_head_partition_controller.sv lm_head_parallel_dma.sv '
    'generation_controller.sv axi_bandwidth_monitor.sv bitnet_control.sv').split()] + \
    ['tests/axi_test_memory.sv', 'tests/axi_multiport_test_memory.sv']


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mvm-ports', type=int, choices=(2, 4, 16, 32), default=4)
    parser.add_argument('--group-heads', type=int, choices=(1, 2, 4), default=2)
    parser.add_argument('--no-shared-quant', action='store_true')
    parser.add_argument('--prompt-len', type=int, default=2, help='Prompt = first N reference tokens')
    parser.add_argument('--tokens', type=int, default=2, help='Tokens to generate')
    parser.add_argument('--channel-images', action='store_true',
                        help='Per-channel weights (needs --mvm-ports 16 and build/model/channelNN.bin)')
    parser.add_argument('--legacy-layout', action='store_true',
                        help='With --channel-images: the old single 4 GB array, images at 1.5 GB with a 65 MiB '
                             'stride. xsim folds it, so the load-time integrity check must stop the run.')
    parser.add_argument('--inject-fault', type=int, metavar='STAGE',
                        help='SLVERR from memory in layer stage STAGE; pass if the fault cause is latched '
                             '(16 channels, U55C) or blank (4 ports, KV260) as expected')
    parser.add_argument('--vector-lanes', type=int, choices=(1, 2, 4, 8), default=1,
                        help='Vector core elements per cycle (U55C, needs --mvm-ports 16)')
    parser.add_argument('--head-int8', action='store_true',
                        help='Exact two-pass LM head from the int8 channel slices (needs --channel-images '
                             'and images packed with tools.pack_model --int8-head)')
    parser.add_argument('--weighted-dimensions', type=int, choices=(4, 8), default=4,
                        help='Grouped-attention weighted-V dimensions per issue')
    parser.add_argument('--prefetch', type=int, default=0, metavar='BEATS',
                        help='Per-lane matvec weight prefetch FIFO depth (U55C, needs --mvm-ports 16)')
    parser.add_argument('--vivado-bin', type=Path,
                        default=Path(os.environ.get('VIVADO_BIN', '/tools/Xilinx/2025.2/Vivado/bin')))
    args = parser.parse_args()
    shared = not args.no_shared_quant
    ref = json.loads((ROOT / 'build/reference/full_model/results.json').read_text())
    tokens, nexts = ref['tokens'], ref['streamed_next_token_ids']
    if not ref.get('passed') or not 1 <= args.prompt_len or args.prompt_len + args.tokens - 1 > len(tokens):
        raise SystemExit('Prompt/tokens must stay inside the reference token sequence')
    prompt = tokens[:args.prompt_len]
    expected = nexts[args.prompt_len - 1:args.prompt_len - 1 + args.tokens]
    # Generated tokens are only checkable while they equal the reference's teacher-forced tokens.
    for i in range(args.tokens - 1):
        if expected[i] != tokens[args.prompt_len + i]:
            raise SystemExit(f'Generated token {i} ({expected[i]}) leaves the reference sequence; shorten --tokens')
    manifest = json.loads((ROOT / 'build/model/manifest.json').read_text())
    out = ROOT / f'build/full_token_sim-mvm{args.mvm_ports}-group{args.group_heads}' \
        f'{"-shared" if shared else ""}{"-channels" if args.channel_images else ""}{"-legacy" if args.legacy_layout else ""}' \
        f'{f"-vec{args.vector_lanes}" if args.vector_lanes != 1 else ""}{"-int8head" if args.head_int8 else ""}{f"-pf{args.prefetch}" if args.prefetch else ""}{f"-wv{args.weighted_dimensions}" if args.weighted_dimensions != 4 else ""}'
    if args.vector_lanes != 1 and args.mvm_ports < 8:
        parser.error('--vector-lanes needs --mvm-ports 16')
    if args.head_int8 and not args.channel_images:
        parser.error('--head-int8 needs --channel-images')
    if args.channel_images and args.mvm_ports < 8:
        parser.error('--channel-images needs --mvm-ports 16')
    if args.inject_fault is not None:
        out = out.with_name(out.name + f'-fault{args.inject_fault}')
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)
    image, stamp = out / 'model_be.bin', out / 'model_be.sha256'
    channel_args, xelab_args = [], []
    if args.inject_fault is not None:
        channel_args += ['-testplusarg', f'FAULT_STAGE={args.inject_fault}',
                         '-testplusarg', f'EXPECT_CAUSE={int(args.mvm_ports >= 8)}']
    if args.channel_images:
        record = json.loads((ROOT / 'build/model/channels.json').read_text())
        if record['source_image_sha256'] != manifest['image_sha256'] or record['channels'] != args.mvm_ports:
            raise SystemExit('Channel images do not match model.bin and --mvm-ports')
        # Upper bank only: 2 GB .. 4 GB, so no image straddles the banks.
        base, stride = (0x60000000, 65 * 2**20) if args.legacy_layout else (0x80000000, 128 * 2**20)
        if stride < record['channel_bytes'] or base + args.mvm_ports * stride > 2**32 or \
                not args.legacy_layout and base < 2**31:
            raise SystemExit('Channel images do not fit the upper 2 GB bank of the test memory')
        for ch in range(args.mvm_ports):
            path, mark = out / f'channel{ch:02d}_be.bin', out / f'channel{ch:02d}_be.sha256'
            if not path.exists() or not mark.exists() or mark.read_text() != record['channel_sha256'][ch]:
                data = np.fromfile(ROOT / f'build/model/channel{ch:02d}.bin', dtype=np.uint8)
                data.reshape(-1, 16)[:, ::-1].tofile(path)
                mark.write_text(record['channel_sha256'][ch])
        channel_args = ['-testplusarg', f'CHANNEL_BEATS={record["channel_bytes"] // 16}']
        channel_args += ['-testplusarg', f'CHANNEL_DIR={(ROOT / "build/model").as_posix()}']
        xelab_args = ['-generic_top', 'ADDRESS_BITS=28', '-generic_top', f'BANK_BITS={0 if args.legacy_layout else 27}',
                      '-generic_top', f'CHANNEL_BASE_PAGES={base >> 12}',
                      '-generic_top', f'CHANNEL_STRIDE_PAGES={stride >> 12}']
    if args.channel_images:  # the TB fatals on any write burst that overlaps a poisoned range
        ranges = [(t['offset'], t['offset'] + t['bytes']) for t in manifest['tensors'] if t['name'].endswith('_proj.weight')]
        (out / 'poison_ranges.hex').write_text(''.join(f'{lo:010x}\n{hi:010x}\n' for lo, hi in ranges))
        channel_args += ['-testplusarg', f'POISON_RANGES={len(ranges)}']
    # Load-time integrity check: originals, not the byte-reversed copies.
    intact = [(t['offset'], t['offset'] + t['bytes']) for t in manifest['tensors']
              if not (args.channel_images and t['name'].endswith('_proj.weight'))]
    (out / 'intact_ranges.hex').write_text(''.join(f'{lo:010x}\n{hi:010x}\n' for lo, hi in intact))
    channel_args += ['-testplusarg', f'MODEL_BIN={(ROOT / "build/model/model.bin").as_posix()}',
                     '-testplusarg', f'INTACT_RANGES={len(intact)}']
    tag = manifest['image_sha256'] + ('-poisoned' if args.channel_images else '')
    if not image.exists() or not stamp.exists() or stamp.read_text() != tag:
        data = np.fromfile(ROOT / 'build/model/model.bin', dtype=np.uint8)
        if args.channel_images:  # no lane may read a contiguous projection weight
            for t in manifest['tensors']:
                if t['name'].endswith('_proj.weight'):
                    data[t['offset']:t['offset'] + t['bytes']] = 0xff
        data.reshape(-1, 16)[:, ::-1].tofile(image)  # byte-reverse each 16-byte beat for $fread
        stamp.write_text(tag)
    (out / 'prompt.hex').write_text(''.join(f'{t:08x}\n' for t in prompt))
    (out / 'expected.hex').write_text(''.join(f'{t:08x}\n' for t in expected))
    sources = CONTROL_SOURCES + ['tests/full_token_tb.sv']
    if args.channel_images:
        sources[0] = 'boards/u55c/bitnet_board_pkg.sv'
        sources.insert(3, 'rtl/bitnet_channel_pkg.sv')
    if args.vector_lanes != 1:
        at = sources.index('rtl/bf16_vector_core.sv') + 1
        sources[at:at] = ['rtl/fp32_cascade_sum_wide.sv', 'rtl/bf16_vector_core_wide.sv']
        xelab_args += ['-generic_top', f'VECTOR_LANES={args.vector_lanes}']
    if args.weighted_dimensions != 4:
        xelab_args += ['-generic_top', f'WEIGHTED_DIMENSIONS={args.weighted_dimensions}']
    if args.prefetch:
        if args.mvm_ports < 8 or args.prefetch & (args.prefetch - 1):
            parser.error('--prefetch needs --mvm-ports 16 and a power of two')
        sources.insert(sources.index('rtl/matvec_dma.sv'), 'rtl/stream_fifo.sv')
        xelab_args += ['-generic_top', f'WEIGHT_PREFETCH={args.prefetch}']
    if args.head_int8:
        at = sources.index('rtl/lm_head_dma.sv') + 1
        sources[at:at] = ['rtl/lm_head_int8_pass.sv', 'rtl/lm_head_two_pass_lane.sv']
        xelab_args += ['-generic_top', 'HEAD_INT8=1']
    for name in ['rope_frequency.mem', 'rope_atan.mem', 'quant_scale.mem', 'quant_coeff.mem']:
        (out / name).write_bytes((ROOT / 'rtl' / name).read_bytes())
    hashes = {p: sha256(ROOT / p) for p in sources + ['tools/sim_full_token.py']}
    defines = (['-d', 'BITNET_CHANNEL_PORTS'] if args.mvm_ports >= 8 else []) + (['-d', 'BITNET_CHANNEL_IMAGES'] if args.channel_images else [])
    log = (out / 'sim.log').open('w')
    print(f'prompt {prompt}, expecting {expected}; log {out / "sim.log"}', flush=True)
    output = ''
    for command in [['xvlog', '--sv', '-i', str(ROOT / 'tests'), *defines, *[str(ROOT / p) for p in sources]],
                    ['xelab', 'full_token_tb', '-generic_top', f'GROUP_HEADS={args.group_heads}',
                     '-generic_top', f'MVM_PORTS={args.mvm_ports}', '-generic_top', f'SHARED_QUANT={int(shared)}',
                     *xelab_args, '-s', 'token_sim', '--timescale', '1ns/1ps'],
                    ['xsim', 'token_sim', '-runall', '-testplusarg', f'PROMPT_LEN={len(prompt)}',
                     '-testplusarg', f'MAX_TOKENS={args.tokens}', *channel_args]]:
        process = subprocess.Popen([str(args.vivado_bin / command[0]), *command[1:]], cwd=out,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        text = []
        for line in process.stdout:  # stream so progress is visible in sim.log while it runs
            log.write(line); log.flush(); text.append(line)
            if line.startswith(('PROGRESS', 'TOKEN', 'LOADED', 'PASS', 'Fatal', 'ERROR', 'COUNT', 'CYCLES', 'STOP', 'CHANNEL', 'FAULT', 'POISON', 'MAP', 'ERRWATCH', 'INTEGRITY')):
                print(line, end='', flush=True)
        process.wait()
        output = ''.join(text)
        if process.returncode or 'Fatal:' in output or 'FATAL' in output:
            raise SystemExit(f'{command[0]} failed')
    if args.inject_fault is not None:
        if 'PASS: injected fault' not in output:
            raise SystemExit('Injected fault not reported as expected')
        cause = re.search(r'FAULT-CAUSE: .*', output)[0]
        print(cause)
        (out / 'results.json').write_text(json.dumps(dict(passed=True, mvm_ports=args.mvm_ports,
            inject_fault_stage=args.inject_fault, cause=cause), indent=2) + '\n')
        return
    passed = re.search(r'PASS: (\d+) generated tokens', output)
    if not passed:
        raise SystemExit('Generation did not complete')
    if any(sha256(ROOT / p) != h for p, h in hashes.items()):
        raise SystemExit('Simulation sources changed during the run')
    if args.channel_images and len(re.findall(r'CHANNEL: [0-9]+ read_bursts=[1-9]', output)) != args.mvm_ports:
        raise SystemExit('Not every channel image was read')
    record = dict(passed=True, mvm_ports=args.mvm_ports, group_heads=args.group_heads, shared_quant=shared,
                  channel_images=args.channel_images, vector_lanes=args.vector_lanes, head_int8=args.head_int8,
                  weight_prefetch=args.prefetch,
                  prompt=prompt, expected=expected,
                  generated=[int(t) for t in re.findall(r'TOKEN: (\d+)', output)],
                  operation_cycles=int(re.search(r'CYCLES: (\d+)', output)[1]),
                  progress=re.findall(r'PROGRESS: .*', output), sources=hashes,
                  scope='Full packed model through public AXI-Lite generation in simulation; one shared memory '
                        'model with stalls, not DDR/HBM timing and not hardware')
    (out / 'results.json').write_text(json.dumps(record, indent=2) + '\n')


if __name__ == '__main__':
    main()
