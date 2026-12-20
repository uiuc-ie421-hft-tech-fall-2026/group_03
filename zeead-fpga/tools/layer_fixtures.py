"""Prepare resident layer-0 bytes and independent intermediate comparisons."""
import json
from pathlib import Path

import numpy as np

from tools.attention_reference import rotate
from tools.fetch_model import sha256
from tools.model_spec import ROOT, config, layer_constants


def write_beats(stream, values):
    for row in np.asarray(values, dtype='<u2').reshape(-1, 8):
        stream.write(f'{int.from_bytes(row.tobytes(), "little"):032x}\n')


def generate(out: Path):
    source = ROOT / 'build/reference/layer0_norm/layer_vectors.npz'
    reference = json.loads(source.with_name('results.json').read_text())
    manifest = json.loads((ROOT / 'build/model/manifest.json').read_text())
    lock = json.loads((ROOT / 'model/source.lock.json').read_text())
    image = ROOT / 'build/model/model.bin'
    checkpoint = next(f for f in lock['files'] if f['name'] == 'model.safetensors')
    if manifest['source'] != lock or reference['checkpoint_sha256'] != checkpoint['sha256'] or \
            reference['reference_revision'] != lock['reference_revision']:
        raise ValueError('Packed model and numerical trace must use the pinned sources')
    if not reference['passed'] or reference['layer'] != 0 or len(reference['tokens']) != 5 or \
            sha256(source) != reference['vectors_sha256']:
        raise ValueError('Expected the verified five-token layer-0 trace')
    if sha256(image) != manifest['image_sha256']:
        raise ValueError('Packed model image provenance mismatch')
    layout = json.loads((ROOT / 'model/layout.json').read_text())
    for key in ['model_bytes', 'kv_cache', 'scratch']:
        if layout[key] != manifest[key]:
            raise ValueError(f'Packed model layout mismatch: {key}')
    expected = [t for t in layout['tensors'] if t['name'].startswith('model.layers.0.')]
    packed = [t for t in manifest['tensors'] if t['name'].startswith('model.layers.0.')]
    if len(expected) != 18 or len(packed) != 18 or \
            [{k: t[k] for k in e} for t, e in zip(packed, expected)] != expected:
        raise ValueError('Packed layer descriptors differ from RTL layout')
    # A 64 MiB alias memory holds the full layer, layer-0 cache and scratch
    # simultaneously. Assert their disjointness instead of relying on aliases.
    constants=layer_constants(config(),layout)
    offset, length, mask = constants['LAYER0_OFFSET'], constants['LAYER_STRIDE_BYTES'], (1 << 26) - 1
    regions = [(offset,length), (layout['kv_cache']['offset'],layout['kv_cache']['bytes']//config()['num_hidden_layers']),
               (layout['scratch']['offset'],0x44000)]
    occupied = set()
    for start, count in regions:
        addresses = {(a & mask) >> 4 for a in range(start, start + count, 16)}
        if occupied & addresses:
            raise ValueError('Simulation DDR aliases overlap')
        occupied.update(addresses)
    with image.open('rb') as f:
        f.seek(offset)
        data = f.read(length)
    if len(data) != length or min(t['offset'] for t in expected) != offset or \
            max(t['offset'] + t['bytes'] for t in expected) > offset + length:
        raise ValueError('Unexpected resident layer span')
    with (out / 'resident.hex').open('w') as f:
        for i in range(0, length, 16):
            address = ((offset + i) & mask) >> 4
            if i == 0 or address == 0:
                f.write(f'@{address:x}\n')
            f.write(f'{int.from_bytes(data[i:i+16], "little"):032x}\n')
    with np.load(source) as trace:
        def rope(name):
            heads = trace[f'self_attn.{name}_proj.output'][0].reshape(5, -1, 128).transpose(1, 0, 2)
            return rotate(heads, trace['rope_cos'][0], trace['rope_sin'][0]).transpose(1, 0, 2).reshape(5, -1)
        stages = [trace['input_layernorm.output'][0], trace['self_attn.q_proj.output'][0],
                  trace['self_attn.k_proj.output'][0], trace['self_attn.v_proj.output'][0],
                  rope('q'), rope('k'), trace['self_attn.attn_sub_norm.input'][0],
                  trace['self_attn.attn_sub_norm.output'][0], trace['self_attn.o_proj.output'][0],
                  trace['post_attention_layernorm.input'][0], trace['post_attention_layernorm.output'][0],
                  trace['mlp.gate_proj.output'][0], trace['mlp.up_proj.output'][0],
                  trace['mlp.act_fn.output'][0], trace['mlp.ffn_sub_norm.input'][0],
                  trace['mlp.ffn_sub_norm.output'][0], trace['mlp.down_proj.output'][0], trace['layer_output'][0]]
        with (out / 'expected.hex').open('w') as f:
            for stage, values in enumerate(stages):
                for token in range(5):
                    f.write(f'@{(stage * 5 + token) * 1024:x}\n')
                    write_beats(f, values[token])
        with (out / 'input.hex').open('w') as f:
            write_beats(f, trace['embeddings'])
    record = dict(reference_sha256=sha256(source), reference_checkpoint_sha256=reference['checkpoint_sha256'],
                  model_image_sha256=manifest['image_sha256'], tokens=reference['tokens'], layer=0,
                  stages=18, compared_elements_per_token=sum(v.shape[1] for v in stages),
                  files={p: sha256(out / p) for p in ['resident.hex', 'expected.hex', 'input.hex']})
    (out / 'fixtures.json').write_text(json.dumps(record, indent=2) + '\n')
    return record


# Per-channel layout for the 64 MiB alias memory (U55C board package, DDR_BASE=0).
# The stride exceeds one channel image, as on hardware, and is 1 MiB above a
# multiple of 64 MiB, so the 16 layer-0 slices alias to 16 disjoint 1 MiB windows
# in the space the resident layer, its KV cache and scratch leave free.
CHANNEL_BASE = 0x80000000 + 16 * 2**20 - 41046016 % 2**26
CHANNEL_STRIDE = 129 * 2**20


def channel_fixtures(out: Path, base=CHANNEL_BASE, stride=CHANNEL_STRIDE):
    """Add channel images (channels.hex) and poison the contiguous projection weights.

    Writes the layer-0 slice of every build/model/channelNN.bin at
    base + c*stride, aliased like resident.hex. Then overwrites the contiguous
    layer-0 projection weights in resident.hex with 0xFF (not a radix-3 byte),
    so any lane still reading the contiguous image faults instead of passing.
    Scales and norms are left in place: the RTL still reads them there.
    """
    record = json.loads((ROOT / 'build/model/channels.json').read_text())
    layout = json.loads((ROOT / 'model/layout.json').read_text())
    manifest = json.loads((ROOT / 'build/model/manifest.json').read_text())
    if record['source_image_sha256'] != manifest['image_sha256']:
        raise ValueError('Channel images were split from a different model.bin')
    by_name = {e['name']: e for e in record['tensors']}
    layer0 = [e for n, e in by_name.items() if n.startswith('model.layers.0.')]
    start = min(e['offset'] for e in layer0)
    end = max(e['offset'] + (e['slot_bytes'] if e['kind'] == 'rows' else 16) for e in layer0)
    mask = (1 << 26) - 1
    constants = layer_constants(config(), layout)
    regions = [(constants['LAYER0_OFFSET'], constants['LAYER_STRIDE_BYTES']),
               (layout['kv_cache']['offset'], layout['kv_cache']['bytes'] // config()['num_hidden_layers']),
               (layout['scratch']['offset'], 0x44000)]
    regions += [(base + c * stride + start, end - start) for c in range(record['channels'])]
    occupied = set()
    for first, count in regions:
        addresses = {(a & mask) >> 4 for a in range(first, first + count, 16)}
        if occupied & addresses:
            raise ValueError('Simulation channel aliases overlap')
        occupied.update(addresses)
    if stride < record['channel_bytes'] or base % 4096 or stride % 4096:
        raise ValueError('Channel stride must hold one image, page aligned')
    with (out / 'channels.hex').open('w') as f:
        for c in range(record['channels']):
            data = np.memmap(ROOT / f'build/model/channel{c:02d}.bin', dtype=np.uint8, mode='r')[start:end]
            f.write(f'@{((base + c * stride + start) & mask) >> 4:x}\n')
            for i in range(0, len(data), 16):
                f.write(f'{int.from_bytes(data[i:i+16].tobytes(), "little"):032x}\n')
    # Poison: every beat of a contiguous layer-0 projection weight becomes all ones.
    poisoned = set()
    for t in manifest['tensors']:
        if t['name'].startswith('model.layers.0.') and t['name'].endswith('_proj.weight'):
            poisoned.update(((t['offset'] + i) & mask) >> 4 for i in range(0, t['bytes'], 16))
    lines, address, hits = [], None, 0
    for line in (out / 'resident.hex').read_text().splitlines():
        if line.startswith('@'):
            address = int(line[1:], 16)
        else:
            if address in poisoned:
                line, hits = 'f' * 32, hits + 1
            address += 1
        lines.append(line)
    if hits != len(poisoned):
        raise ValueError('Poison did not cover every contiguous projection beat')
    (out / 'resident.hex').write_text('\n'.join(lines) + '\n')
    return dict(channel_base=base, channel_stride=stride, channels=record['channels'],
                layer0_window=[start, end], poisoned_beats=hits,
                files={p: sha256(out / p) for p in ['resident.hex', 'channels.hex']})
