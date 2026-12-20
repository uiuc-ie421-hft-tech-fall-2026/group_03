"""Compare the PL arithmetic model with unchanged CPU attention over a saved trace."""
import argparse
import gc
import json
from pathlib import Path
import numpy as np
import torch
from tools.attention_reference import attention
from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint, build_layer
from tools.model_reference import TraceCache, bits
from tools.model_spec import ROOT
from tools.reference_oracle import definitions


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--trace', type=Path, default=ROOT/'build/context_layer_trace')
    parser.add_argument('--output', type=Path, default=ROOT/'build/attention_trace_audit')
    parser.add_argument('--layers', type=int, nargs='+', default=list(range(30)))
    parser.add_argument('--sleef-candidate', action='store_true',
                        help='Use the explicit SLEEF adapter (same exponential as current RTL model)')
    args = parser.parse_args()
    trace = json.loads((args.trace/'results.json').read_text())
    if not trace['passed'] or sha256(args.trace/'vectors.npz') != trace['vectors_sha256']:
        raise ValueError('Unvalidated CPU layer trace')
    if any(sha256(ROOT/name) != digest for name, digest in trace['sources'].items()):
        raise ValueError('CPU trace sources changed')
    if not args.layers or len(set(args.layers)) != len(args.layers) or any(not 0 <= n < 30 for n in args.layers):
        raise ValueError('Invalid layer selection')
    reference = json.loads((ROOT/'build/context_reference_audit/reference/results.json').read_text())
    checkpoint_path = ROOT/'.cache/model/model.safetensors'
    if sha256(checkpoint_path) != reference['checkpoint_sha256']:
        raise ValueError('Checkpoint changed')
    torch.set_num_threads(1); torch.set_flush_denormal(False)
    if torch.__version__ != '2.8.0+cpu':
        raise ValueError('Pinned CPU PyTorch required')
    names = list(trace['sources']) + ['tools/audit_attention_trace.py', 'tools/attention_reference.py',
             'tools/weighted_v_contract.py', 'tools/softmax_contract.py', 'tools/exp_approximation.py',
             'tools/qk_contract.py', 'tools/sleef_exp_contract.py']
    sources = {name: sha256(ROOT/name) for name in names}
    options = {}
    if args.sleef_candidate:
        from tools.sleef_exp_contract import probabilities as candidate_probabilities
        options['softmax'] = candidate_probabilities
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output/'results.json').unlink(missing_ok=True)
    failure_dir=args.output/'failures'
    failure_dir.mkdir(exist_ok=True)
    checkpoint, ns = Checkpoint(checkpoint_path), definitions()
    records = []; passed = True; compared = 0; failures = []
    with np.load(args.trace/'vectors.npz') as cpu, torch.inference_mode(), (args.output/'progress.jsonl').open('w') as progress:
        positions = torch.arange(trace['positions'])
        for index in args.layers:
            layer, cfg = build_layer(checkpoint, ns, index)
            cache = TraceCache(index); captured = {}
            def query_hook(module, inputs, output):
                captured['q'] = output.detach().clone()
            def attention_hook(module, inputs):
                captured['output'] = bits(inputs[0]).reshape(20, 1, 128)
            handles = [layer.self_attn.q_proj.register_forward_hook(query_hook),
                       layer.self_attn.attn_sub_norm.register_forward_pre_hook(attention_hook)]
            x = torch.from_numpy(cpu[f'layer{index}.input'].copy()).view(torch.bfloat16)[None]
            cos, sin = ns['BitNetRotaryEmbedding'](cfg)(x, positions[None])
            for pos in range(trace['positions']):
                y = layer(x[:,pos:pos+1], past_key_value=cache, cache_position=positions[pos:pos+1],
                          position_embeddings=(cos[:,pos:pos+1], sin[:,pos:pos+1]))[0]
                if not np.array_equal(bits(y).reshape(-1), cpu[f'layer{index}.output'][pos]):
                    raise ValueError('Hooked CPU layer differs from validated trace')
                kb, vb = bits(cache.keys)[0], bits(cache.values)[0]
                if not (np.array_equal(kb, cpu[f'layer{index}.keys'][:,:pos+1]) and
                        np.array_equal(vb, cpu[f'layer{index}.values'][:,:pos+1])):
                    raise ValueError('CPU cache differs from validated trace')
                q = captured['q'].reshape(1,1,20,128).transpose(1,2)
                q, _ = ns['apply_rotary_pos_emb'](q, torch.zeros_like(q), cos[:,pos:pos+1], sin[:,pos:pos+1])
                qb = bits(q)[0]
                tensor = lambda a: torch.from_numpy(a.copy()).view(torch.bfloat16)
                scores = (tensor(qb) @ tensor(np.repeat(kb,4,axis=0)).transpose(-1,-2)) * (128**-0.5)
                probs = torch.softmax(scores, dim=-1, dtype=torch.float32).to(torch.bfloat16)
                expected = captured['output']
                if not np.array_equal(bits(probs @ tensor(np.repeat(vb,4,axis=0))), expected):
                    raise ValueError('Reconstructed CPU attention differs from unchanged module')
                actual = attention(qb, kb, vb, [pos], **options)
                differences = {name: int(np.count_nonzero(actual[name] != want)) for name, want in
                               [('logits', bits(scores)), ('probabilities', bits(probs)), ('output', expected)]}
                compared += 1
                record = dict(layer=index, position=pos, mismatches=differences)
                records.append(record)
                if any(differences.values()):
                    passed = False
                    failure_path=failure_dir/f'layer{index}-position{pos}.npz'
                    np.savez_compressed(failure_path, q=qb, k=kb, v=vb,
                                        cpu_logits=bits(scores), cpu_probabilities=bits(probs), cpu_output=expected,
                                        **{f'contract_{k}': v for k,v in actual.items()})
                    failures.append(dict(layer=index,position=pos,file=str(failure_path),sha256=sha256(failure_path)))
                    print(json.dumps(record), flush=True)
            for handle in handles:
                handle.remove()
            progress.write(json.dumps(dict(layer=index, positions=pos+1, passed=passed))+'\n'); progress.flush()
            print(f'Layer {index}: {pos+1} attention positions, passed={passed}', flush=True)
            del layer, cache, x; gc.collect()
    if sources != {name: sha256(ROOT/name) for name in sources}:
        raise ValueError('Sources changed during audit')
    result = dict(passed=passed, requested_layers=args.layers, requested_positions=trace['positions'],
                  compared_positions=compared, records=records, sources=sources,
                  exponential='explicit_sleef_adapter' if args.sleef_candidate else 'current_rtl_sleef',
                  trace_sha256=sha256(args.trace/'results.json'), checkpoint_sha256=sha256(checkpoint_path),
                  failures=failures,all_logits_equal=all(not r['mismatches']['logits'] for r in records),
                  all_probabilities_equal=all(not r['mismatches']['probabilities'] for r in records),
                  all_outputs_equal=all(not r['mismatches']['output'] for r in records),
                  scope='Host arithmetic model against unchanged CPU layer hooks on saved CPU inputs; not physical inference')
    (args.output/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    if not passed:
        raise SystemExit('Attention arithmetic differs from CPU trace')


if __name__ == '__main__':
    main()
