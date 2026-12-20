#!/usr/bin/env python3
"""XRT host for the U55C bitnet_u55c kernel (user-managed, driven through xrt::ip).

Modes, in bring-up order:
  probe    load the xclbin, read the identity registers, list memory banks. Seconds.
  single   load model.bin and the 16 channel images into HBM, clear context, generate one token.
  generate same load, clear context, generate up to --max-tokens tokens.
The channel images (build/model/channelNN.bin, tools.pack_model --channels 16) go to
HBM[16..31], at the CHANNEL_BASE/CHANNEL_STRIDE baked into boards/u55c/vitis/bitnet_u55c.sv.
Add --dry-run to any mode to print the exact register and buffer sequence
without a card or pyxrt (simulated read values are marked).

The register sequence is the one tests/full_token_tb.sv passed in simulation
(append prompt, limit, start, poll 0x804, pop 0x80c), with the context clear
done as ps/token_transport.c does it on the KV260 (0x800 = 3).

Standard library only, plus pyxrt on the card host (source /opt/xilinx/xrt/setup.sh).
"""
import argparse
import json
from pathlib import Path
import re
import struct
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
KERNEL = 'bitnet_u55c'
INSTANCE = 'bitnet_u55c_1'

# bitnet_control.sv register map (byte offsets on s_axi_control).
ID, VERSION, CAPS, CLOCK_HZ, TICKS, MODEL_ABI_REG = 0x000, 0x004, 0x008, 0x00c, 0x020, 0x024
GEN_CMD, GEN_STATUS, GEN_APPEND, GEN_OUTPUT, GEN_LIMIT = 0x800, 0x804, 0x808, 0x80c, 0x810
GEN_APPEND_POS, GEN_PROCESS_POS, GEN_COUNT, GEN_CYCLES, GEN_STOP, GEN_ACK = 0x814, 0x818, 0x820, 0x824, 0x828, 0x82c
GEN_PREFIX, HEAD_CYCLES, BW_PORTS = 0x830, 0x720, 0x90c
ID_VALUE = 0x424e5431  # 'BNT1'
# 0x804: bit0 busy, bit1 done, bit2 faulted, bit3 output valid, bits7:4 errors, bit8 owned.
BUSY, DONE, FAULTED, OUTPUT_VALID = 1, 2, 4, 8
STOP_REASONS = {0: 'none/clear', 1: 'end of sequence token', 2: 'limit reached', 3: 'context full', 4: 'fault'}
CONTEXT = 4096
VOCAB = 128256
MODEL_MAGIC = b'BITNET2\0'


def sv_constants(path):
    """localparam NAME = value from a generated SystemVerilog package."""
    out = {}
    for name, value in re.findall(r"localparam\s+(?:int|integer|logic\s*\[[^\]]*\])\s+(\w+)\s*=\s*([^;]+);",
                                  path.read_text()):
        value = value.strip()
        hexed = re.fullmatch(r"\d*'h([0-9a-fA-F_]+)", value)
        decimal = re.fullmatch(r"\d*'d([0-9_]+)", value)
        out[name] = int(hexed[1].replace('_', ''), 16) if hexed else \
            int(decimal[1].replace('_', '')) if decimal else int(value)
    return out


def memory_plan():
    """Buffer layout from the U55C board package and the model package, not from model.bin."""
    board = sv_constants(ROOT / 'boards/u55c/bitnet_board_pkg.sv')
    model = sv_constants(ROOT / 'rtl/bitnet_model_pkg.sv')
    base, scratch, scratch_bytes = board['DDR_BASE'], board['SCRATCH_BASE'], board['SCRATCH_BYTES']
    size = scratch + scratch_bytes - base  # model + KV cache + scratch, everything the RTL addresses
    if model['DDR_USED_BYTES'] != size or model['SCRATCH_OFFSET'] != scratch - base:
        raise SystemExit('U55C board package and model package disagree on the scratch layout; regenerate both')
    if model['MODEL_BYTES'] > model['KV_OFFSET'] or model['KV_OFFSET'] + model['KV_BYTES'] > model['SCRATCH_OFFSET']:
        raise SystemExit('Model package regions overlap')
    plan = dict(base=base, size=size, model_bytes=model['MODEL_BYTES'], kv_offset=model['KV_OFFSET'],
                kv_bytes=model['KV_BYTES'], scratch_offset=model['SCRATCH_OFFSET'], scratch_bytes=scratch_bytes,
                clock_hz=board['PL_CLOCK_HZ'], abi=model['MODEL_ABI'])
    # Per-channel weight images (tools.pack_model --channels 16), at the addresses the
    # kernel top passes to bitnet_control (tools/gen_u55c_kernel.py CHANNEL_BASE/STRIDE).
    top = (ROOT / 'boards/u55c/vitis/bitnet_u55c.sv').read_text()
    found = re.search(r"\.CHANNEL_BASE\(40'h([0-9a-fA-F]+)\),\.CHANNEL_STRIDE\(40'h([0-9a-fA-F]+)\)", top)
    channels = sv_constants(ROOT / 'rtl/bitnet_channel_pkg.sv')
    if found:
        plan.update(channel_base=int(found[1], 16), channel_stride=int(found[2], 16),
                    channels=channels['CHANNEL_LANES'], channel_bytes=channels['CHANNEL_IMAGE_BYTES'])
        if plan['channel_base'] < base + size or plan['channel_stride'] < plan['channel_bytes']:
            raise SystemExit('Channel images would overlap the model, KV cache or each other')
        # Two-pass LM head (HEAD_INT8=1 in the kernel top): each image also carries its
        # lane's int8 head rows (tools.pack_model --int8-head), 88,731,648 B per channel.
        plan['head_int8'] = bool(re.search(r'\.HEAD_INT8\(1\)', top))
        if plan['head_int8']:
            if 'CH_EMBEDDING_INT8_OFFSET' not in channels:
                raise SystemExit('The kernel uses the int8 head but rtl/bitnet_channel_pkg.sv has no int8 slice; '
                                 'rerun tools.pack_model --split-only --channels 16 --int8-head and rebuild')
            plan['int8_offset'] = channels['CH_EMBEDDING_INT8_OFFSET']
    return plan


def check_channel_files(folder, plan):
    """channelNN.bin must be the split the RTL was built for (bitnet_channel_pkg.sv)."""
    record = json.loads((folder / 'channels.json').read_text())
    if record['channels'] != plan['channels'] or record['channel_bytes'] != plan['channel_bytes']:
        raise SystemExit(f'{folder}/channels.json is a {record["channels"]}-channel split of '
                         f'{record["channel_bytes"]:,} B; the kernel expects {plan["channels"]} of '
                         f'{plan["channel_bytes"]:,} B (rerun tools.pack_model --split-only --channels 16'
                         f'{" --int8-head" if plan.get("head_int8") else ""})')
    if plan.get('head_int8'):
        int8 = [t for t in record['tensors'] if t['name'] == 'model.embed_tokens.int8']
        if not int8 or int8[0]['offset'] != plan['int8_offset']:
            raise SystemExit(f'{folder}/channels.json has no int8 head slice at offset {plan["int8_offset"]:,}; '
                             'rerun tools.pack_model --split-only --channels 16 --int8-head')
    for ch in range(plan['channels']):
        path = folder / f'channel{ch:02d}.bin'
        if not path.is_file() or path.stat().st_size != plan['channel_bytes']:
            raise SystemExit(f'{path} missing or the wrong size')
    return record


def check_model_file(path, plan):
    if not path.is_file() or path.stat().st_size != plan['model_bytes']:
        raise SystemExit(f'{path}: expected {plan["model_bytes"]:,} bytes; run tools.pack_model')
    with path.open('rb') as f:
        header = f.read(40)
    abi, tensors, image_bytes, kv_offset, kv_bytes = struct.unpack('<IIQQQ', header[8:40])
    if header[:8] != MODEL_MAGIC or abi != plan['abi'] or image_bytes != plan['model_bytes'] \
            or kv_offset != plan['kv_offset'] or kv_bytes != plan['kv_bytes']:
        raise SystemExit(f'{path}: header does not match rtl/bitnet_model_pkg.sv (ABI {abi}, {image_bytes} bytes)')


class Log:
    def __init__(self, dry):
        self.dry = dry
        self.step = 0

    def __call__(self, text):
        self.step += 1
        print(f'{self.step:4d}  {text}', flush=True)


class DryCard:
    """Stands in for the card: logs every access, returns plausible simulated values."""

    def __init__(self, log, plan, expected):
        self.log, self.plan = log, plan
        self.outputs = list(expected)
        self.popped = 0
        self.append_pos = 0
        self.started = self.cleared = False
        self.ticks = 1000

    def read(self, offset):
        value = 0
        if offset == ID: value = ID_VALUE
        elif offset == VERSION: value = 1
        elif offset == CAPS: value = 0xffff
        elif offset == CLOCK_HZ: value = self.plan['clock_hz']
        elif offset == MODEL_ABI_REG: value = self.plan['abi']
        elif offset == TICKS: self.ticks += 2450; value = self.ticks
        elif offset == BW_PORTS: value = 18
        elif offset == GEN_APPEND_POS: value = self.append_pos
        elif offset in (GEN_PROCESS_POS, GEN_PREFIX): value = 0
        elif offset == GEN_STATUS:
            if self.cleared: value = DONE; self.cleared = False
            elif self.started: value = (OUTPUT_VALID if self.outputs else 0) | (DONE if not self.outputs else BUSY)
        elif offset == GEN_OUTPUT: value = self.outputs.pop(0); self.popped += 1
        elif offset == GEN_COUNT: value = self.popped
        elif offset == GEN_STOP: value = 2
        elif offset in (GEN_CYCLES, HEAD_CYCLES): value = 0
        self.log(f'read  0x{offset:03x} -> 0x{value:08x}   (simulated)')
        return value

    def write(self, offset, value):
        self.log(f'write 0x{offset:03x} <- 0x{value:08x}')
        if offset == GEN_CMD and value == 3: self.cleared = True
        if offset == GEN_CMD and value == 1: self.started = True
        if offset == GEN_APPEND: self.append_pos += 1


class Card:
    def __init__(self, xclbin, device_index, log):
        try:
            import pyxrt
        except ImportError:
            raise SystemExit('pyxrt not found: source /opt/xilinx/xrt/setup.sh first (or use --dry-run)')
        self.pyxrt, self.log = pyxrt, log
        self.device = pyxrt.device(device_index)
        self.xclbin = pyxrt.xclbin(str(xclbin))
        log(f'load xclbin {xclbin} onto device {device_index}')
        self.uuid = self.device.load_xclbin(self.xclbin)
        name = f'{KERNEL}:{{{INSTANCE}}}'
        log(f'open xrt::ip "{name}"')
        self.ip = pyxrt.ip(self.device, self.uuid, name)

    def read(self, offset):
        value = self.ip.read_register(offset) & 0xffffffff
        self.log(f'read  0x{offset:03x} -> 0x{value:08x}')
        return value

    def write(self, offset, value):
        self.log(f'write 0x{offset:03x} <- 0x{value:08x}')
        self.ip.write_register(offset, value)

    def memories(self):
        rows = []
        for m in self.xclbin.get_mems():
            try:
                rows.append(dict(index=m.get_index(), tag=m.get_tag(), used=bool(m.get_used()),
                                 base=m.get_base_address(), size_kb=m.get_size_kb()))
            except AttributeError:
                rows.append(dict(index=len(rows), tag=str(m), used=True, base=None, size_kb=None))
        return rows


def pick_memory(rows, override):
    if override is not None:
        return override
    used = [r for r in rows if r['used'] and 'HBM' in r['tag']]
    # A grouped tag such as HBM[0:31] lets one buffer span pseudo-channels; HBM[0] alone is 512 MB.
    group = [r for r in used if ':' in r['tag']]
    first = [r for r in used if r['tag'] in ('HBM[0]', 'bank0')]
    choice = (group or first or used or [None])[0]
    if choice is None:
        raise SystemExit('No used HBM memory in the xclbin; pass --mem-index from the probe listing')
    return choice['index']


def probe(card, plan, log):
    ident, version, caps, clock, abi = (card.read(r) for r in (ID, VERSION, CAPS, CLOCK_HZ, MODEL_ABI_REG))
    t0 = card.read(TICKS); t1 = card.read(TICKS)
    ports = card.read(BW_PORTS)
    status = card.read(GEN_STATUS)
    problems = []
    if ident != ID_VALUE: problems.append(f'ID 0x{ident:08x}, expected 0x{ID_VALUE:08x} (kernel not responding?)')
    if clock != plan['clock_hz']: problems.append(f'clock register {clock}, package says {plan["clock_hz"]}')
    if abi != plan['abi']: problems.append(f'model ABI {abi}, rtl/bitnet_model_pkg.sv says {plan["abi"]}')
    if t1 == t0: problems.append('tick counter not advancing: ap_clk not running or kernel held in reset')
    if ports != 18: problems.append(f'bandwidth monitor reports {ports} ports, expected 18 (16 channels + vec + attn)')
    if status & (BUSY | FAULTED): problems.append(f'generation status 0x{status:x} at load (busy or faulted)')
    print(f'identity 0x{ident:08x} version {version} caps 0x{caps:x} clock {clock} Hz model ABI {abi} '
          f'ports {ports} status 0x{status:x}')
    return problems


def load_model(card, plan, model, mem_index, verify, log, dry):
    size, base = plan['size'], plan['base']
    log(f'allocate HBM buffer: {size:,} bytes (model + KV cache + scratch, from boards/u55c/bitnet_board_pkg.sv) '
        f'in memory index {mem_index}')
    if dry:
        log(f'check buffer device address == DDR_BASE 0x{base:x}')
        log(f'copy {model} bytes 0..{plan["model_bytes"]:,} to buffer offset 0, unmodified (no byte swap)')
        log(f'zero buffer offsets {plan["model_bytes"]:,}..{size:,} (KV cache and scratch)')
        log('sync buffer to device' + (', read back and compare the model bytes' if verify else ''))
        return None
    px = card.pyxrt
    flags = getattr(px.bo, 'normal', None)
    if flags is None:
        flags = px.bo.flags.normal
    bo = px.bo(card.device, size, flags, mem_index)
    address = bo.address()
    log(f'buffer device address 0x{address:x}')
    if address != base:
        raise SystemExit(
            f'Buffer landed at device address 0x{address:x}, but the RTL addresses the model at absolute 0x{base:x} '
            '(DDR_BASE in boards/u55c/bitnet_board_pkg.sv, compiled into the xclbin). Every engine would read the '
            'wrong place. Fix: regenerate the board package with this base and rebuild, or find why XRT did not '
            'place the first buffer at the bank start (another process holding HBM?).')
    chunk = 64 << 20
    start = time.monotonic()
    with model.open('rb') as f:
        offset = 0
        while offset < plan['model_bytes']:
            data = f.read(min(chunk, plan['model_bytes'] - offset))
            bo.write(data, offset)
            offset += len(data)
    zeros = bytes(chunk)
    for offset in range(plan['model_bytes'], size, chunk):
        bo.write(zeros[:min(chunk, size - offset)], offset)
    bo.sync(px.xclBOSyncDirection.XCL_BO_SYNC_BO_TO_DEVICE, size, 0)
    log(f'wrote and synced {size:,} bytes in {time.monotonic() - start:.1f} s')
    if verify:
        bo.sync(px.xclBOSyncDirection.XCL_BO_SYNC_BO_FROM_DEVICE, plan['model_bytes'], 0)
        with model.open('rb') as f:
            for offset in range(0, plan['model_bytes'], chunk):
                want = f.read(min(chunk, plan['model_bytes'] - offset))
                got = bytes(bo.read(len(want), offset))
                if got != want:
                    bad = next(i for i in range(len(want)) if got[i] != want[i])
                    raise SystemExit(f'HBM readback mismatch at offset 0x{offset + bad:x}')
        log('readback of all model bytes matches model.bin')
    return bo  # keep alive: freeing it releases the HBM the kernel reads


def fault_report(card):
    """The cause of a generation fault, from the child status registers.

    The U55C build latches the decoder's error fields after a generation fault
    (generation_controller LATCH_DECODER_FAULT): they stay readable until the next
    generation command (start or clear). On the KV260 build they are already cleared.
    """
    dec, dec_stage, dec_sub = card.read(0x604), card.read(0x614), card.read(0x61c)
    lc, lc_stage = card.read(0x504), card.read(0x52c)
    lc_vec_mv, lc_other = card.read(0x530), card.read(0x534)
    head, head_engine = card.read(0x704), card.read(0x738)
    return (f'decoder 0x604=0x{dec:x} (faulted {dec >> 2 & 1}, errors 0x{dec >> 3 & 0x3f:x}), '
            f'stage 0x614=0x{dec_stage:x} (active {dec_stage & 0x3f}, layers done {dec_stage >> 8 & 0x3f}), '
            f'sub-errors 0x61c=0x{dec_sub:x} (embedding {dec_sub & 3}: 1 descriptor 2 copy, '
            f'layer 0x{dec_sub >> 8 & 0x3f:x}, norm 0x{dec_sub >> 16 & 0x7f:x}); '
            f'layer controller 0x504=0x{lc:x} stage 0x52c=0x{lc_stage:x} '
            f'vector/matvec 0x530=0x{lc_vec_mv:x} cache/copy/attention 0x534=0x{lc_other:x}; '
            f'head 0x704=0x{head:x} engine 0x738=0x{head_engine:x}')


def generate(card, prompt, limit, timeout, log, dry, skip_clear=False):
    status = card.read(GEN_STATUS)
    if status & BUSY:
        raise SystemExit('Generation controller busy; reload the xclbin to reset it')
    if skip_clear:
        # Exactly the simulated sequence: no clear. Only valid right after an xclbin load.
        if card.read(GEN_APPEND_POS) or card.read(GEN_PROCESS_POS):
            raise SystemExit('Context not empty; --skip-clear needs a freshly loaded xclbin')
        card.write(GEN_ACK, 1)
    else:
        # Clear: 0x800 = start|clear, as ps/token_transport.c does on the KV260. (full_token_tb.sv
        # wrote 2, which the RTL ignores because gc_request needs bit 0; it passed only because
        # reset leaves the context empty.)
        card.write(GEN_ACK, 1)
        card.write(GEN_CMD, 3)
        deadline = time.monotonic() + 30
        while True:
            status = card.read(GEN_STATUS)
            if not status & BUSY:
                break
            if time.monotonic() > deadline:
                raise SystemExit('Context clear did not finish in 30 s')
            time.sleep(0.01)
        if status != DONE or card.read(GEN_APPEND_POS) or card.read(GEN_PROCESS_POS) or card.read(GEN_PREFIX):
            raise SystemExit(f'Context clear failed, status 0x{status:x}; retry after reloading with --skip-clear')
        card.write(GEN_ACK, 1)
    for token in prompt:
        card.write(GEN_APPEND, token)
    if card.read(GEN_APPEND_POS) != len(prompt):
        raise SystemExit('Prompt append failed')
    card.write(GEN_LIMIT, limit)
    card.write(GEN_ACK, 1)
    start = time.monotonic()
    card.write(GEN_CMD, 1)
    tokens, first = [], None
    while True:
        status = card.read(GEN_STATUS)
        if status & FAULTED or (status >> 4) & 0xf:
            raise SystemExit(f'Generation fault: status 0x{status:x}, errors 0x{(status >> 4) & 0xf:x} '
                             f'(1 descriptor, 2 decoder, 4 head, 8 prefix), stop reason {card.read(GEN_STOP)}; '
                             f'tokens so far {tokens}\n  cause: {fault_report(card)}')
        while status & OUTPUT_VALID:
            token = card.read(GEN_OUTPUT)  # read pops the token
            tokens.append(token)
            first = first if first is not None else time.monotonic() - start
            print(f'TOKEN {token}', flush=True)
            status = card.read(GEN_STATUS)
        if status & DONE:
            break
        if time.monotonic() - start > timeout:
            raise SystemExit(f'Timed out after {timeout} s, status 0x{status:x}, tokens {tokens}')
        if not dry:
            time.sleep(0.005)
    seconds = time.monotonic() - start
    result = dict(tokens=tokens, generated_count=card.read(GEN_COUNT), stop_reason=card.read(GEN_STOP),
                  cycles_mod_2_32=card.read(GEN_CYCLES), last_head_cycles=card.read(HEAD_CYCLES),
                  seconds=seconds, first_token_seconds=first)
    card.write(GEN_ACK, 1)
    return result


def decode(tokens):
    try:
        from tokenizers import Tokenizer
        return Tokenizer.from_file(str(ROOT / '.cache/model/tokenizer.json')).decode(tokens)
    except Exception:
        return None  # optional: tokenizers or tokenizer.json not available


def load_with_channels(card, plan, model, folder, mem_index, verify, log, dry):
    """One device-only buffer from DDR_BASE to the end of the last channel image.

    The kernel reads the contiguous model (norms, input embeddings, scales), the
    KV cache and scratch at DDR_BASE, and channel i's image at
    channel_base + i*channel_stride (HBM[16+i]). One buffer that starts at
    DDR_BASE fixes every one of those device addresses. device_only avoids a
    15.6 GB host shadow; data goes through a 64 MB staging buffer and bo.copy.
    """
    base, n = plan['base'], plan['channels']
    total = plan['channel_base'] + (n - 1) * plan['channel_stride'] + plan['channel_bytes'] - base
    pieces = [(model, 0, plan['model_bytes'])]
    pieces += [(folder / f'channel{ch:02d}.bin', plan['channel_base'] + ch * plan['channel_stride'] - base,
                plan['channel_bytes']) for ch in range(n)]
    log(f'allocate one device-only HBM buffer: {total:,} bytes in memory index {mem_index} '
        f'(model, KV cache, scratch, then {n} channel images)')
    if dry:
        log(f'check buffer device address == DDR_BASE 0x{base:x}')
        for path, offset, nbytes in pieces:
            log(f'copy {path.name} ({nbytes:,} B) to device address 0x{base + offset:x} via a 64 MB staging buffer')
        log(f'zero device 0x{base + plan["model_bytes"]:x}..0x{base + plan["size"]:x} (KV cache and scratch)')
        if verify:
            log('read every copied byte back through the staging buffer and compare')
        return None
    px = card.pyxrt
    flag = lambda name: getattr(px.bo, name, None) or getattr(px.bo.flags, name)
    bo = px.bo(card.device, total, flag('device_only'), mem_index)
    address = bo.address()
    log(f'buffer device address 0x{address:x}')
    if address != base:
        raise SystemExit(f'Buffer landed at 0x{address:x}, but the kernel addresses the model at 0x{base:x} and '
                         f'channel i at 0x{plan["channel_base"]:x} + i*0x{plan["channel_stride"]:x}. '
                         'Is another process holding HBM? Check the memory listing from probe.')
    chunk = 64 << 20
    stage = px.bo(card.device, chunk, flag('normal'), mem_index)
    to_dev, from_dev = px.xclBOSyncDirection.XCL_BO_SYNC_BO_TO_DEVICE, px.xclBOSyncDirection.XCL_BO_SYNC_BO_FROM_DEVICE
    start = time.monotonic()

    def put(data, offset):
        stage.write(data, 0)
        stage.sync(to_dev, len(data), 0)
        bo.copy(stage, len(data), 0, offset)

    for path, offset, nbytes in pieces:
        with path.open('rb') as f:
            for done in range(0, nbytes, chunk):
                put(f.read(min(chunk, nbytes - done)), offset + done)
        log(f'copied {path.name}')
    zeros = bytes(chunk)
    for offset in range(plan['model_bytes'], plan['size'], chunk):
        put(zeros[:min(chunk, plan['size'] - offset)], offset)
    log(f'wrote {sum(p[2] for p in pieces) + plan["size"] - plan["model_bytes"]:,} bytes in '
        f'{time.monotonic() - start:.1f} s')
    if verify:
        for path, offset, nbytes in pieces:
            with path.open('rb') as f:
                for done in range(0, nbytes, chunk):
                    want = f.read(min(chunk, nbytes - done))
                    stage.copy(bo, len(want), offset + done, 0)
                    stage.sync(from_dev, len(want), 0)
                    if bytes(stage.read(len(want), 0)) != want:
                        raise SystemExit(f'HBM readback mismatch in {path.name} near byte {done:,}')
        log('readback of the model and every channel image matches')
    return bo, stage  # keep alive: freeing them releases the HBM the kernel reads


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('mode', choices=('probe', 'single', 'generate'))
    parser.add_argument('--xclbin', type=Path, default=ROOT / 'build/u55c_link/bitnet_u55c.xclbin')
    parser.add_argument('--device', type=int, default=0)
    parser.add_argument('--model', type=Path, default=ROOT / 'build/model/model.bin')
    parser.add_argument('--prompt', type=int, nargs='+', default=[128000, 9906],
                        help='Prompt token IDs (default: <|begin_of_text|> Hello, the simulated prompt)')
    parser.add_argument('--max-tokens', type=int, default=2)
    parser.add_argument('--mem-index', type=int, help='Memory index for the buffer (default: picked from the xclbin)')
    parser.add_argument('--channel-dir', type=Path, default=ROOT / 'build/model',
                        help='Folder with channels.json and channelNN.bin (tools.pack_model --channels 16, '
                             'plus --int8-head when the kernel has HEAD_INT8=1)')
    parser.add_argument('--verify', action='store_true', help='Read the model back from HBM and compare')
    parser.add_argument('--timeout', type=float, default=600, help='Seconds to wait for generation')
    parser.add_argument('--skip-clear', action='store_true',
                        help='Do not clear context first (the exact simulated sequence; fresh xclbin load only)')
    parser.add_argument('--dry-run', action='store_true', help='No card: print the exact access sequence')
    parser.add_argument('--results', type=Path, help='Write a JSON record of the run here')
    args = parser.parse_args()
    limit = 1 if args.mode == 'single' else args.max_tokens
    if not 1 <= limit < CONTEXT or not args.prompt or len(args.prompt) + limit >= CONTEXT \
            or any(not 0 <= t < VOCAB for t in args.prompt):
        parser.error('Prompt IDs must be 0..128255 and prompt + tokens must stay under the 4096 context')
    plan = memory_plan()
    # Default prompt: the CPU reference (tools.model_reference) gives 11 then 358; the
    # 16-channel full_token_tb simulation produced the same. Used when no reference file is present.
    expected = [11, 358][:limit] if args.prompt == [128000, 9906] and limit <= 2 else None
    ref = ROOT / 'build/reference/full_model/results.json'
    if ref.exists():
        r = json.loads(ref.read_text())
        n = len(args.prompt)
        if r['tokens'][:n] == args.prompt and n - 1 + limit <= len(r['streamed_next_token_ids']):
            want = r['streamed_next_token_ids'][n - 1:n - 1 + limit]
            if all(want[i] == r['tokens'][n + i] for i in range(limit - 1)):
                expected = want
    log = Log(args.dry_run)
    print(f'mode {args.mode}{" (dry run)" if args.dry_run else ""}; buffer {plan["size"]:,} B at 0x{plan["base"]:x}'
          + ('' if args.mode == 'probe' else f'; prompt {args.prompt}; limit {limit}'
             + (f'; CPU reference expects {expected}' if expected else '')))
    if args.mode != 'probe':
        check_model_file(args.model, plan)
        if 'channel_base' in plan:
            check_channel_files(args.channel_dir, plan)
    if args.dry_run:
        log(f'load xclbin {args.xclbin} onto device {args.device}')
        log(f'open xrt::ip "{KERNEL}:{{{INSTANCE}}}"')
        card = DryCard(log, plan, expected or [0] * limit)
    else:
        if not args.xclbin.is_file():
            parser.error(f'No xclbin at {args.xclbin}')
        card = Card(args.xclbin, args.device, log)
    problems = probe(card, plan, log)
    if not args.dry_run:
        for row in card.memories():
            print(f'  memory {row["index"]:3d} {row["tag"]:<14} used={row["used"]} base={row["base"]} size_kb={row["size_kb"]}')
    if problems:
        print('PROBE FAILED:\n  ' + '\n  '.join(problems))
        return 1
    print('PROBE PASS')
    if args.mode == 'probe':
        return 0
    mem_index = 0 if args.dry_run and args.mem_index is None else \
        (args.mem_index if args.dry_run else pick_memory(card.memories(), args.mem_index))
    if 'channel_base' in plan:
        bo = load_with_channels(card, plan, args.model, args.channel_dir, mem_index, args.verify, log, args.dry_run)
    else:
        bo = load_model(card, plan, args.model, mem_index, args.verify, log, args.dry_run)
    result = generate(card, args.prompt, limit, args.timeout, log, args.dry_run, args.skip_clear)
    result.update(mode=args.mode, prompt=args.prompt, expected=expected, dry_run=args.dry_run,
                  stop_reason_text=STOP_REASONS.get(result['stop_reason'], '?'))
    text = decode(result['tokens'])
    if text is not None:
        result['text'] = text
    print(json.dumps(result, indent=2))
    if args.results:
        args.results.write_text(json.dumps(result, indent=2) + '\n')
    del bo
    if expected and not args.dry_run:
        ok = result['tokens'] == expected
        print('MATCH: tokens equal the CPU reference' if ok else f'MISMATCH: expected {expected}')
        return 0 if ok else 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
