"""Trace every CPU layer/KV entry on the agreed prefix of a saved divergence."""
import argparse
import gc
import json
from pathlib import Path
import numpy as np
import torch
from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint, build_layer
from tools.model_reference import TraceCache, bits
from tools.model_spec import ROOT, config
from tools.reference_oracle import definitions


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference', type=Path, default=ROOT/'build/context_reference_audit/reference')
    parser.add_argument('--output', type=Path, default=ROOT/'build/context_layer_trace')
    args = parser.parse_args()
    reference = json.loads((args.reference/'results.json').read_text())
    last = reference['records'][-1]
    if last['matched']:
        raise ValueError('Expected a first-divergence reference')
    paths = list(reference['inputs'])
    path = Path(paths[last['conversation']])
    if sha256(path) != reference['inputs'][str(path)]:
        raise ValueError('Reference history changed')
    turns = json.loads(path.read_text())['records']
    tokens = []
    for index, turn in enumerate(turns[:last['turn']+1]):
        tokens += turn['prompt_ids']
        tokens += turn['output_ids'][:last['step']] if index == last['turn'] else turn['output_ids']
    if len(tokens) != last['position']+1:
        raise ValueError('Prefix does not end at the divergent choice')
    checkpoint_path = ROOT/'.cache/model/model.safetensors'
    if sha256(checkpoint_path) != reference['checkpoint_sha256']:
        raise ValueError('Checkpoint changed')
    sources = {name:sha256(ROOT/name) for name in reference['sources']}
    if sources != reference['sources']:
        raise ValueError('CPU reference sources changed')
    if sha256(args.reference/'vectors.npz') != reference['vectors_sha256']:
        raise ValueError('Reference vectors changed')
    torch.set_num_threads(1);torch.set_flush_denormal(False)
    if torch.__version__ != '2.8.0+cpu':
        raise ValueError('Pinned CPU Torch required')
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output/'results.json').unlink(missing_ok=True)
    checkpoint, ns, cfg = Checkpoint(checkpoint_path), definitions(), config()
    arrays = dict(tokens=np.array(tokens,dtype=np.uint32))
    with torch.inference_mode():
        x = torch.from_numpy(np.array(checkpoint.raw('model.embed_tokens.weight')[tokens],dtype=np.uint16)).view(torch.bfloat16)[None]
        positions = torch.arange(len(tokens))
        for index in range(cfg['num_hidden_layers']):
            arrays[f'layer{index}.input'] = bits(x)[0]
            layer, layer_cfg = build_layer(checkpoint,ns,index)
            cache = TraceCache(index)
            rope = ns['BitNetRotaryEmbedding'](layer_cfg)
            cos,sin = rope(x,positions[None])
            outputs = [layer(x[:,j:j+1],past_key_value=cache,cache_position=positions[j:j+1],
                             position_embeddings=(cos[:,j:j+1],sin[:,j:j+1]))[0] for j in range(len(tokens))]
            x = torch.cat(outputs,dim=1)
            arrays[f'layer{index}.output'] = bits(x)[0]
            arrays[f'layer{index}.keys'] = bits(cache.keys)[0]
            arrays[f'layer{index}.values'] = bits(cache.values)[0]
            print(f'Traced layer {index}, {len(tokens)} positions',flush=True)
            del layer,cache,outputs;gc.collect()
        norm = ns['BitNetRMSNorm'](cfg['hidden_size'],eps=cfg['rms_norm_eps'])
        norm.weight = torch.nn.Parameter(checkpoint.tensor('model.norm.weight'),requires_grad=False)
        final = bits(norm(x[:,-1:])).reshape(-1)
    prefix = f"conversation{last['conversation']}.turn{last['turn']}.step{last['step']}"
    with np.load(args.reference/'vectors.npz') as original:
        mismatches = int(np.count_nonzero(final != original[prefix+'.hidden']))
    arrays['final_hidden'] = final
    np.savez_compressed(args.output/'vectors.npz',**arrays)
    if sources != {name:sha256(ROOT/name) for name in sources}:
        raise ValueError('CPU sources changed during trace')
    result = dict(passed=mismatches==0,positions=len(tokens),final_hidden_mismatches=mismatches,
                  sources={**sources,'tools/context_layer_trace.py':sha256(Path(__file__))},
                  reference_results_sha256=sha256(args.reference/'results.json'),
                  vectors_sha256=sha256(args.output/'vectors.npz'),
                  scope='CPU layer/KV trace of agreed prefix, validated against independently audited final hidden')
    (args.output/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    if mismatches:
        raise SystemExit('Trace scheduling differs from audited CPU hidden; do not use as equivalent oracle')


if __name__ == '__main__':
    main()
