#!/usr/bin/env python3
"""Pack the pinned Microsoft checkpoint into a relocatable accelerator DDR image."""
import argparse
import hashlib
import json
from pathlib import Path
import struct

import numpy as np

from tools.fetch_model import sha256
from tools.model_spec import ROOT, MODEL_ABI, config, layout, sv_package, layer_sv_package, validate_header
from tools.model_image import image_header
from tools.radix3 import pack_codes


def read_header(path):
    with path.open('rb') as f:
        size_bytes = f.read(8)
        if len(size_bytes) != 8:
            raise ValueError('Truncated safetensors header')
        size, = struct.unpack('<Q', size_bytes)
        if not 2 <= size <= 16 * 1024**2:
            raise ValueError('Invalid safetensors header length')
        return json.loads(f.read(size)), size + 8


def repack_ternary(source):
    """HF packs four output-row planes; hardware packs four consecutive columns.

    Both formats encode -1,0,+1 as 0,1,2; low bits hold the first weight.
    Codes 3 are invalid. Work one matrix at a time, preserving exact values.
    """
    if source.ndim != 2 or source.shape[1] % 4 or source.dtype != np.uint8:
        raise ValueError('Expected U8 matrix with column count divisible by four')
    rows, cols = source.shape
    output = np.empty((rows * 4, cols // 4), dtype=np.uint8)
    for plane in range(4):
        codes = (source >> (2 * plane)) & 3
        if np.any(codes == 3):
            raise ValueError('Reserved ternary code 3 in checkpoint')
        groups = codes.reshape(rows, cols // 4, 4)
        output[plane * rows:(plane + 1) * rows] = (
            groups[:, :, 0] | (groups[:, :, 1] << 2) |
            (groups[:, :, 2] << 4) | (groups[:, :, 3] << 6))
    return output


def unpack_hardware(packed):
    return np.stack([(packed >> (2 * i)) & 3 for i in range(4)], axis=-1).reshape(
        packed.shape[0], -1).astype(np.int8) - 1


def repack_radix3(source):
    """Encode checkpoint row planes as padded five-trit output rows."""
    if source.ndim != 2 or source.dtype != np.uint8:
        raise ValueError('Expected a U8 checkpoint matrix')
    return np.concatenate([pack_codes((source>>(2*plane))&3) for plane in range(4)])


def pack(source, output, abi_version=MODEL_ABI):
    cfg = config()
    lock = json.loads((ROOT / 'model/source.lock.json').read_text())
    checkpoint = next(f for f in lock['files'] if f['name'] == 'model.safetensors')
    if source.stat().st_size != checkpoint['bytes'] or sha256(source) != checkpoint['sha256']:
        raise ValueError('Checkpoint does not match model/source.lock.json')
    header, data_start = read_header(source)
    payload_size = validate_header(header, cfg)
    if data_start + payload_size != source.stat().st_size:
        raise ValueError('Safetensors payload length mismatch')
    manifest = layout(cfg,abi_version=abi_version)
    manifest['source'] = lock
    manifest['config'] = cfg
    output.mkdir(parents=True, exist_ok=True)
    partial = output / 'model.bin.partial'
    try:
        with source.open('rb') as src, partial.open('wb') as dst:
            dst.truncate(manifest['model_bytes'])
            # LE header: magic, ABI, tensor count, image bytes, KV offset, KV bytes.
            dst.write(image_header(manifest))
            for tensor in manifest['tensors']:
                entry = header[tensor['name']]
                src.seek(data_start + entry['data_offsets'][0])
                dst.seek(tensor['offset'])
                digest = hashlib.sha256()
                if tensor['format'] in ('ternary_u2_rowmajor','ternary_radix3_5_rowmajor'):
                    data = src.read(entry['data_offsets'][1]-entry['data_offsets'][0])
                    matrix = np.frombuffer(data, dtype=np.uint8).reshape(entry['shape'])
                    data = (repack_radix3(matrix) if abi_version==2 else repack_ternary(matrix)).tobytes()
                    dst.write(data)
                    digest.update(data)
                else:
                    remaining = tensor['bytes']
                    while remaining:
                        data = src.read(min(remaining, 8 * 1024**2))
                        if not data:
                            raise ValueError('Truncated tensor')
                        dst.write(data)
                        digest.update(data)
                        remaining -= len(data)
                tensor['sha256'] = digest.hexdigest()
        manifest['image_sha256'] = sha256(partial)
        partial.replace(output / 'model.bin')
        (output / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
        (output / 'bitnet_model_pkg.sv').write_text(sv_package(cfg, manifest))
        (output / 'bitnet_layer_pkg.sv').write_text(layer_sv_package(cfg, manifest))
        print(f'Packed {len(manifest["tensors"])} tensors; model {manifest["model_bytes"]:,} bytes; '
              f'model/KV/scratch {manifest["used_bytes"]:,} / {manifest["region_bytes"]:,} bytes')
    finally:
        partial.unlink(missing_ok=True)


CHANNEL_MAGIC = b'BITNETCH'
CHANNEL_ALIGN = 4096


def matvec_rows(rows, ports):
    """Rows per lane, as matvec_partition_controller splits a BF16-output command."""
    beats = (rows + 7) >> 3
    part = 8 * ((beats + ports - 1) // ports) if ports != 2 else (((rows >> 1) + 7) & ~7 if rows > 8 else rows)
    return [max(0, min(part, rows - i * part)) if i < ports - 1 else max(0, rows - i * part) for i in range(ports)]


def head_rows(rows, ports):
    """Rows per lane, as lm_head_partition_controller splits the full vocabulary."""
    groups = rows >> 3
    q, r = divmod(groups, ports)
    sizes = [8 * (q + (i < r)) for i in range(ports)]
    sizes[-1] += rows - sum(sizes)
    return sizes


INT8_ROW_BYTES = 2576  # one 16-byte header beat (bf16 scale, bf16 error bound) + 2560 int8


def bf16_round_up(x):
    """Smallest BF16 magnitude >= |x| (x float32, non-negative)."""
    bits = np.asarray(x, dtype=np.float32).view(np.uint32).astype(np.uint64)
    bits = (bits >> 16) + ((bits & 0xffff) != 0)
    return bits.astype(np.uint16)


def int8_head(embed_bits):
    """int8 copy of the BF16 embedding table for the two-pass LM head.

    Per row: s = BF16 rounded up from max|w|/127 (so |w/s| <= 127), q = round(w/s),
    e = BF16 rounded up from max|w - s*q|. The RTL's pass-1 bound needs e >= every
    element's quantization error, which this guarantees (w, s*q and w - s*q are
    exact in float64). Returns (rows, 2576) uint8: beat 0 = s, e (little-endian BF16),
    then the 2560 int8 weights.
    """
    rows = embed_bits.shape[0]
    out = np.zeros((rows, INT8_ROW_BYTES), dtype=np.uint8)
    for lo in range(0, rows, 4096):
        hi = min(rows, lo + 4096)
        w = (embed_bits[lo:hi].astype(np.uint32) << 16).view(np.float32).astype(np.float64)
        s_bits = bf16_round_up((np.abs(w).max(1) / 127).astype(np.float32))
        s = (s_bits.astype(np.uint32) << 16).view(np.float32).astype(np.float64)
        safe = np.where(s == 0, 1.0, s)
        q = np.where(s[:, None] == 0, 0, np.rint(w / safe[:, None]))
        if np.abs(q).max() > 127:
            raise ValueError('int8 head: |q| > 127')
        err = np.abs(w - s[:, None] * q).max(1)
        e_bits = bf16_round_up(err.astype(np.float32))
        e = (e_bits.astype(np.uint32) << 16).view(np.float32).astype(np.float64)
        if np.any(e < err) or np.any(s * 127 < np.abs(w).max(1)):
            raise ValueError('int8 head: bound not conservative')
        out[lo:hi, 0:2] = s_bits.view(np.uint8).reshape(-1, 2)
        out[lo:hi, 2:4] = e_bits.view(np.uint8).reshape(-1, 2)
        out[lo:hi, 16:] = q.astype(np.int8).view(np.uint8)
    return out


def write_int8_head(output, manifest, image):
    """build/model/embed_int8.bin (contiguous, 330 MB) from model.bin's embedding table."""
    embed = next(t for t in manifest['tensors'] if t['name'] == 'model.embed_tokens.weight')
    rows, cols = embed['shape']
    bits = np.frombuffer(image[embed['offset']:embed['offset'] + embed['bytes']], dtype='<u2').reshape(rows, cols)
    table = int8_head(bits)
    table.tofile(output / 'embed_int8.bin')
    record = dict(rows=rows, row_bytes=INT8_ROW_BYTES, source_image_sha256=manifest.get('image_sha256'),
                  sha256=sha256(output / 'embed_int8.bin'),
                  format='per row: bytes 0-1 BF16 scale s, 2-3 BF16 bound e >= max|w - s*q|, 16..2575 int8 q')
    (output / 'embed_int8.json').write_text(json.dumps(record, indent=2) + '\n')
    print(f'int8 head table: {table.nbytes:,} bytes ({table.nbytes / 1e6:.1f} MB)')
    return table


def split_channels(output, channels, int8=False):
    """Write one image per HBM channel from build/model/model.bin.

    Channel i holds lane i's rows of every ternary matrix and of the tied
    embedding/LM-head table, plus a copy of every 16-byte matvec scale slot, at
    the same offset in every channel. Offsets are recorded in channels.json.
    The contiguous model.bin stays the source for the input embedding lookup,
    norms and the KV/scratch region. The split is checked by reassembly.
    """
    manifest = json.loads((output / 'manifest.json').read_text())
    image = np.memmap(output / 'model.bin', dtype=np.uint8, mode='r')
    if image.size != manifest['model_bytes']:
        raise ValueError('model.bin does not match manifest.json')
    align = lambda n: -(-n // CHANNEL_ALIGN) * CHANNEL_ALIGN
    entries, cursor = [], CHANNEL_ALIGN  # first page: header
    for tensor in manifest['tensors']:
        name, shape = tensor['name'], tensor['shape']
        if name == 'model.embed_tokens.weight':
            sizes, stride = head_rows(shape[0], channels), shape[1] * 2
        elif tensor['format'] == 'ternary_radix3_5_rowmajor':
            sizes, stride = matvec_rows(shape[0], channels), tensor['row_stride_bytes']
        elif name.endswith('.weight_scale'):
            entries.append(dict(name=name, kind='replicated', offset=cursor, bytes=16,
                                source_offset=tensor['offset']))
            cursor = align(cursor + 16)
            continue
        else:
            continue  # norms: read by the vector engine from the contiguous image
        if sum(sizes) != shape[0] or stride * shape[0] != tensor['bytes']:
            raise ValueError(f'Bad row split for {name}')
        starts = [sum(sizes[:i]) for i in range(channels)]
        entries.append(dict(name=name, kind='rows', offset=cursor, row_stride_bytes=stride,
                            rows=sizes, first_row=starts, slot_bytes=max(sizes) * stride,
                            source_offset=tensor['offset']))
        cursor = align(cursor + max(sizes) * stride)
    table8 = None
    if int8:  # int8 LM-head rows, split exactly like the BF16 table, after everything else
        table8 = write_int8_head(output, manifest, image)
        sizes = head_rows(table8.shape[0], channels)
        entries.append(dict(name='model.embed_tokens.int8', kind='int8rows', offset=cursor,
                            row_stride_bytes=INT8_ROW_BYTES, rows=sizes,
                            first_row=[sum(sizes[:i]) for i in range(channels)],
                            slot_bytes=max(sizes) * INT8_ROW_BYTES))
        cursor = align(cursor + max(sizes) * INT8_ROW_BYTES)
    channel_bytes = cursor
    record = dict(channels=channels, channel_bytes=channel_bytes, alignment=CHANNEL_ALIGN,
                  source_image_sha256=manifest.get('image_sha256'), tensors=entries,
                  scope='Per-HBM-channel weight images; offsets are relative to each channel base')
    hashes = []
    for ch in range(channels):
        data = np.zeros(channel_bytes, dtype=np.uint8)
        header = CHANNEL_MAGIC + struct.pack('<IIIQ', 1, ch, channels, channel_bytes)
        data[:len(header)] = np.frombuffer(header, dtype=np.uint8)
        for e in entries:
            if e['kind'] == 'replicated':
                data[e['offset']:e['offset'] + 16] = image[e['source_offset']:e['source_offset'] + 16]
            elif e['kind'] == 'int8rows':
                n = e['rows'][ch] * INT8_ROW_BYTES
                data[e['offset']:e['offset'] + n] = table8[e['first_row'][ch]:e['first_row'][ch] + e['rows'][ch]].reshape(-1)
            else:
                n = e['rows'][ch] * e['row_stride_bytes']
                src = e['source_offset'] + e['first_row'][ch] * e['row_stride_bytes']
                data[e['offset']:e['offset'] + n] = image[src:src + n]
        path = output / f'channel{ch:02d}.bin'
        data.tofile(path)
        hashes.append(sha256(path))
    record['channel_sha256'] = hashes
    # Reassemble every split tensor from the written files and compare with model.bin.
    files = [np.memmap(output / f'channel{ch:02d}.bin', dtype=np.uint8, mode='r') for ch in range(channels)]
    for e in entries:
        if e['kind'] == 'replicated':
            for f in files:
                if not np.array_equal(f[e['offset']:e['offset'] + 16], image[e['source_offset']:e['source_offset'] + 16]):
                    raise ValueError(f'Scale copy mismatch: {e["name"]}')
            continue
        if e['kind'] == 'int8rows':
            whole = np.concatenate([f[e['offset']:e['offset'] + e['rows'][ch] * INT8_ROW_BYTES] for ch, f in enumerate(files)])
            if not np.array_equal(whole, table8.reshape(-1)):
                raise ValueError('Reassembly mismatch: int8 head')
            continue
        parts = [f[e['offset']:e['offset'] + e['rows'][ch] * e['row_stride_bytes']] for ch, f in enumerate(files)]
        whole = np.concatenate(parts)
        if not np.array_equal(whole, image[e['source_offset']:e['source_offset'] + whole.size]):
            raise ValueError(f'Reassembly mismatch: {e["name"]}')
    del files
    (output / 'channels.json').write_text(json.dumps(record, indent=2) + '\n')
    (output / 'bitnet_channel_pkg.sv').write_text(channel_sv_package(record))
    ternary = sum(e['slot_bytes'] for e in entries if e['kind'] == 'rows' and e['name'] != 'model.embed_tokens.weight')
    if int8:
        print(f'  + {entries[-1]["slot_bytes"] / 1e6:.1f} MB int8 head per channel')
    embed = next(e['slot_bytes'] for e in entries if e['name'] == 'model.embed_tokens.weight')
    print(f'Split into {channels} channel images of {channel_bytes:,} bytes '
          f'({ternary / 1e6:.1f} MB ternary + {embed / 1e6:.1f} MB embedding per channel); reassembly verified')


CHANNEL_PROJECTIONS = {'Q': 'self_attn.q_proj', 'K': 'self_attn.k_proj', 'V': 'self_attn.v_proj',
                       'O': 'self_attn.o_proj', 'GATE': 'mlp.gate_proj', 'UP': 'mlp.up_proj',
                       'DOWN': 'mlp.down_proj'}


def channel_sv_package(record):
    """Offsets the RTL needs to read the per-channel images (bitnet_channel_pkg).

    Every layer must sit at a fixed stride with the same internal offsets, as
    the contiguous layout does, so the layer controller can keep one table.
    """
    by_name = {e['name']: e for e in record['tensors']}
    layers = sorted({int(n.split('.')[2]) for n in by_name if n.startswith('model.layers.')})
    bases, rel = [], None
    for layer in layers:
        prefix = f'model.layers.{layer}.'
        mine = {n[len(prefix):]: e['offset'] for n, e in by_name.items() if n.startswith(prefix)}
        base = min(mine.values())
        here = {n: o - base for n, o in mine.items()}
        if rel is not None and here != rel:
            raise ValueError(f'Channel layer {layer} differs from layer 0')
        rel = here
        bases.append(base)
    strides = {b - a for a, b in zip(bases, bases[1:])}
    if len(strides) != 1:
        raise ValueError('Channel layers are not at a fixed stride')
    embed = by_name['model.embed_tokens.weight']
    if embed['row_stride_bytes'] != 5120 or any(r != embed['rows'][0] for r in embed['rows'][:-1]):
        raise ValueError('Unexpected embedding split')
    values = dict(CHANNEL_LANES=record['channels'], CHANNEL_IMAGE_BYTES=record['channel_bytes'],
                  CH_EMBEDDING_OFFSET=embed['offset'], CH_EMBEDDING_ROWS=embed['rows'][0],
                  CH_LAYER0_OFFSET=bases[0], CH_LAYER_STRIDE_BYTES=strides.pop())
    if 'model.embed_tokens.int8' in by_name:
        values['CH_EMBEDDING_INT8_OFFSET'] = by_name['model.embed_tokens.int8']['offset']
        values['CH_EMBEDDING_INT8_ROW_BYTES'] = INT8_ROW_BYTES
    for short, name in CHANNEL_PROJECTIONS.items():
        values[f'CH_{short}_WEIGHT_OFFSET'] = rel[f'{name}.weight']
        values[f'CH_{short}_WEIGHT_SCALE_OFFSET'] = rel[f'{name}.weight_scale']
    return ('// Generated by tools.pack_model --channels; do not edit.\n'
            '// Offsets inside each per-HBM-channel image (build/model/channelNN.bin).\n'
            'package bitnet_channel_pkg;\n' +
            ''.join(f"    localparam logic [31:0] {k} = 32'd{v};\n" for k, v in values.items()) +
            'endpackage\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=ROOT / '.cache/model/model.safetensors')
    parser.add_argument('--output', type=Path, default=ROOT / 'build/model')
    parser.add_argument('--abi-version',type=int,choices=(1,2),default=MODEL_ABI)
    parser.add_argument('--channels', type=int, default=0,
                        help='Also write N per-HBM-channel images (e.g. 16) after packing')
    parser.add_argument('--split-only', action='store_true',
                        help='Skip packing; split an existing model.bin in --output')
    parser.add_argument('--int8-head', action='store_true',
                        help='With --channels: also write the int8 LM-head table (embed_int8.bin) and its '
                             'per-channel slices, for the two-pass head')
    args = parser.parse_args()
    if not args.split_only:
        pack(args.source, args.output,args.abi_version)
    if args.channels:
        split_channels(args.output, args.channels, int8=args.int8_head)
