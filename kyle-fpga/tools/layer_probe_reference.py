"""Capture one CPU layer with its verified full-model input for physical probing."""
import argparse
import json
from pathlib import Path
import struct

import numpy as np
import torch

from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint, build_layer
from tools.model_spec import ROOT
from tools.reference_oracle import definitions


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--layer', type=int, default=17)
    args = parser.parse_args()
    if not 0 <= args.layer < 30:
        raise ValueError('Invalid layer')
    torch.set_num_threads(1)
    torch.set_flush_denormal(False)
    source = ROOT / 'build/reference/full_model'
    reference = json.loads((source / 'results.json').read_text())
    vectors = source / 'model_vectors.npz'
    if not reference['passed'] or sha256(vectors) != reference['vectors_sha256']:
        raise ValueError('Stale full-model reference')
    for path, digest in reference['sources'].items():
        if sha256(ROOT / path) != digest:
            raise ValueError(f'Reference source changed: {path}')
    checkpoint_path = ROOT / '.cache/model/model.safetensors'
    if sha256(checkpoint_path) != reference['checkpoint_sha256']:
        raise ValueError('Checkpoint differs from reference')
    with np.load(vectors) as full:
        incoming = (full['embeddings'][0] if args.layer == 0 else full[f'layer{args.layer-1}.streamed'][0, 0]).copy()
        target = full[f'layer{args.layer}.streamed'][0, 0].copy()
    checkpoint = Checkpoint(checkpoint_path)
    ns = definitions()
    layer, cfg = build_layer(checkpoint, ns, args.layer)
    captured = {}
    def hook(name):
        def capture(module, inputs, result):
            value = result[0] if isinstance(result, tuple) else result
            captured[name + '.input'] = inputs[0].detach().contiguous().view(torch.uint16).numpy().copy()
            captured[name + '.output'] = value.detach().contiguous().view(torch.uint16).numpy().copy()
        return capture
    for name, module in layer.named_modules():
        if name and isinstance(module, (ns['AutoBitLinear'], ns['BitNetRMSNorm'], ns['ReLUSquaredActivation'])):
            module.register_forward_hook(hook(name))
    x = torch.from_numpy(incoming).view(torch.bfloat16)[None, None]
    with torch.inference_mode():
        cos, sin = ns['BitNetRotaryEmbedding'](cfg)(x, torch.tensor([[0]]))
        result = layer(x, position_embeddings=(cos, sin))[0]
    output = result.contiguous().view(torch.uint16).numpy().copy()
    if not np.array_equal(output[0, 0], target):
        raise ValueError('Independent probe layer differs from full-model CPU output')
    captured.update(embeddings=incoming[None], layer_output=output,
                    rope_cos=cos.view(torch.uint16).numpy(), rope_sin=sin.view(torch.uint16).numpy())
    out = ROOT / f'build/reference/layer{args.layer}_probe'
    out.mkdir(parents=True, exist_ok=True)
    np.savez(out / 'layer_vectors.npz', **captured)
    data = struct.pack('<8s6I', b'BNTLPR1\0', args.layer, 0, 2560, 0, 0, 0) + incoming.astype('<u2').tobytes()
    (out / 'input.bin').write_bytes(data)
    record = dict(passed=True, layer=args.layer, position=0, token=reference['tokens'][0],
                  full_model_reference_sha256=reference['vectors_sha256'], checkpoint_sha256=reference['checkpoint_sha256'],
                  vectors_sha256=sha256(out / 'layer_vectors.npz'), input_sha256=sha256(out / 'input.bin'),
                  generator_sha256=sha256(Path(__file__)),
                  scope='CPU intermediate probe using exact full-model input; not physical verification')
    (out / 'results.json').write_text(json.dumps(record, indent=2) + '\n')
    print(json.dumps(record, indent=2))


if __name__ == '__main__':
    main()
