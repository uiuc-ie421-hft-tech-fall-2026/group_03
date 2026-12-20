"""Trace all pinned decoder layers, final norm and tied BF16 vocabulary logits.

Runs on the development host only. This oracle is not a PS inference fallback.
Layers are materialized one at a time to bound memory use. Each layer executes
both a causal batch and token-at-a-time attention with an append-only KV peer.
"""
import argparse
import gc
import json
from pathlib import Path

import numpy as np
import torch

from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint, build_layer
from tools.model_spec import ROOT, config
from tools.reference_oracle import definitions


class TraceCache:
    """Append storage only; upstream attention performs all numerical work."""
    def __init__(self, layer):
        self.layer = layer
        self.keys = self.values = None

    def update(self, keys, values, layer_idx, cache_kwargs):
        length = 0 if self.keys is None else self.keys.shape[-2]
        positions = cache_kwargs['cache_position']
        if layer_idx != self.layer or keys.shape[-2] != 1 or positions.tolist() != [length]:
            raise ValueError('Nonsequential reference cache update')
        self.keys = keys.clone() if self.keys is None else torch.cat((self.keys, keys), dim=-2)
        self.values = values.clone() if self.values is None else torch.cat((self.values, values), dim=-2)
        return self.keys, self.values


def bits(tensor):
    return tensor.detach().contiguous().view(torch.uint16).numpy().copy()


def mismatches(a, b):
    return int(np.count_nonzero(bits(a) != bits(b)))


def vocabulary_logits(hidden, checkpoint, chunk_rows=1024):
    # BF16 tied Linear, as in upstream BitNetForCausalLM.forward. Splitting
    # vocabulary rows bounds working memory and does not split dot reductions.
    table = checkpoint.raw('model.embed_tokens.weight')
    rows = []
    for start in range(0, len(table), chunk_rows):
        weight = torch.from_numpy(np.array(table[start:start + chunk_rows], dtype=np.uint16)).view(torch.bfloat16)
        rows.append(torch.nn.functional.linear(hidden, weight))
    return torch.cat(rows, dim=-1)


def run(checkpoint_path, output, tokens):
    torch.set_num_threads(1)
    torch.set_flush_denormal(False)
    cfg = config()
    if not tokens or len(tokens) > cfg['max_position_embeddings'] or any(
            t < 0 or t >= cfg['vocab_size'] for t in tokens):
        raise ValueError('Invalid reference token sequence')
    output.mkdir(parents=True, exist_ok=True)
    (output / 'results.json').unlink(missing_ok=True)
    lock = json.loads((ROOT / 'model/source.lock.json').read_text())
    pinned = next(f for f in lock['files'] if f['name'] == 'model.safetensors')
    if checkpoint_path.stat().st_size != pinned['bytes'] or sha256(checkpoint_path) != pinned['sha256']:
        raise ValueError('Checkpoint does not match source.lock.json')
    source_paths = ['tools/model_reference.py', 'tools/layer_reference.py',
                    'tools/reference_oracle.py', 'tools/model_spec.py', 'tools/pack_model.py',
                    'model/source.lock.json', 'model/config.json']
    source_hashes = {p: sha256(ROOT / p) for p in source_paths}
    ns = definitions()
    checkpoint = Checkpoint(checkpoint_path)
    embedding = np.array(checkpoint.raw('model.embed_tokens.weight')[tokens], dtype=np.uint16)
    batch = torch.from_numpy(embedding).view(torch.bfloat16).unsqueeze(0)
    streamed = batch.clone()
    captured = dict(tokens=np.array(tokens, dtype=np.uint32), embeddings=embedding)
    records = []
    positions = torch.arange(len(tokens))
    mask = torch.full((len(tokens), len(tokens)), torch.finfo(torch.bfloat16).min,
                      dtype=torch.bfloat16).triu(1)[None, None]
    with torch.inference_mode():
        for index in range(cfg['num_hidden_layers']):
            layer, layer_cfg = build_layer(checkpoint, ns, index)
            rope = ns['BitNetRotaryEmbedding'](layer_cfg)
            cos, sin = rope(batch, positions.unsqueeze(0))
            batch = layer(batch, attention_mask=mask, position_embeddings=(cos, sin))[0]
            cache = TraceCache(index)
            outputs = []
            for pos in range(len(tokens)):
                x = streamed[:, pos:pos + 1]
                result = layer(x, past_key_value=cache, cache_position=positions[pos:pos + 1],
                               position_embeddings=(cos[:, pos:pos + 1], sin[:, pos:pos + 1]))[0]
                outputs.append(result)
            streamed = torch.cat(outputs, dim=1)
            captured[f'layer{index}.batch'] = bits(batch)
            captured[f'layer{index}.streamed'] = bits(streamed)
            captured[f'layer{index}.keys'] = bits(cache.keys)
            captured[f'layer{index}.values'] = bits(cache.values)
            record = dict(layer=index, elements=batch.numel(),
                          batch_stream_mismatches=mismatches(batch, streamed))
            records.append(record)
            print(json.dumps(record), flush=True)
            del layer, cache, outputs
            gc.collect()
        norm = ns['BitNetRMSNorm'](cfg['hidden_size'], eps=cfg['rms_norm_eps'])
        norm.weight = torch.nn.Parameter(checkpoint.tensor('model.norm.weight'), requires_grad=False)
        batch = norm(batch)
        streamed = norm(streamed)
        captured['final_norm.batch'] = bits(batch)
        captured['final_norm.streamed'] = bits(streamed)
        batch_logits = vocabulary_logits(batch, checkpoint)
        stream_logits = vocabulary_logits(streamed, checkpoint)
        captured['logits.batch'] = bits(batch_logits)
        captured['logits.streamed'] = bits(stream_logits)
        batch_ids = batch_logits.argmax(dim=-1).tolist()[0]
        stream_ids = stream_logits.argmax(dim=-1).tolist()[0]
    # Assert continuity with the separately verified single-layer trace when
    # it covers this exact prompt; never use that trace as model input.
    layer0_check = None
    previous = ROOT / 'build/reference/layer0_norm'
    if (previous / 'results.json').exists():
        prior = json.loads((previous / 'results.json').read_text())
        if prior.get('passed') and prior.get('tokens') == tokens:
            path = previous / 'layer_vectors.npz'
            if sha256(path) != prior['vectors_sha256'] or prior['checkpoint_sha256'] != pinned['sha256']:
                raise ValueError('Single-layer baseline provenance mismatch')
            with np.load(path) as baseline:
                layer0_check = int(np.count_nonzero(captured['layer0.batch'] != baseline['layer_output']))
    if any(sha256(ROOT / p) != h for p, h in source_hashes.items()):
        raise ValueError('Reference sources changed during execution')
    np.savez(output / 'model_vectors.npz', **captured)
    result = dict(torch=torch.__version__, tokens=tokens, layers=records,
                  checkpoint_sha256=pinned['sha256'], reference_revision=lock['reference_revision'],
                  sources=source_hashes, vectors_sha256=sha256(output / 'model_vectors.npz'),
                  layer0_baseline_mismatches=layer0_check,
                  final_norm_mismatches=mismatches(batch, streamed),
                  logit_mismatches=mismatches(batch_logits, stream_logits),
                  batch_next_token_ids=batch_ids, streamed_next_token_ids=stream_ids,
                  scope='Host CPU reference for fixed teacher-forced tokens through all 30 layers, '
                        'final norm and tied BF16 LM head; not hardware inference or autoregressive generation')
    result['passed'] = (not any(r['batch_stream_mismatches'] for r in records) and
                        not result['final_norm_mismatches'] and not result['logit_mismatches'] and
                        layer0_check in (None, 0))
    (output / 'results.json').write_text(json.dumps(result, indent=2) + '\n')
    print(json.dumps({k: v for k, v in result.items() if k not in ('layers', 'sources')}, indent=2))
    if not result['passed']:
        raise SystemExit('Reference batch/stream comparison failed; inspect per-layer evidence')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--checkpoint', type=Path, default=ROOT / '.cache/model/model.safetensors')
    parser.add_argument('--output', type=Path, default=ROOT / 'build/reference/full_model')
    parser.add_argument('--tokens', type=int, nargs='+', default=[128000, 9906, 11, 1917, 0])
    args = parser.parse_args()
    run(args.checkpoint, args.output, args.tokens)


if __name__ == '__main__':
    main()
