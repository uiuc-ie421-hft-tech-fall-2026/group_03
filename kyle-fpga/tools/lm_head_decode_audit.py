"""Compare CPU and exact LM-head choices along an autoregressive host trace.

CPU transformer/cache operations remain the independent reference. Agreement
at every preceding choice makes a shared history valid; stop at any divergence.
Nothing in this tool is part of the deployed PS inference path.
"""
import argparse
import gc
import json

import numpy as np
import torch

from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint, build_layer
from tools.lm_head_full_audit import exact_rows
from tools.model_reference import TraceCache, bits, vocabulary_logits
from tools.model_spec import ROOT, config
from tools.numerical import bf16_float
from tools.reference_oracle import definitions


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--steps',type=int,default=8)
    args = parser.parse_args()
    torch.set_num_threads(1)
    torch.set_flush_denormal(False)
    if torch.__version__ != '2.8.0+cpu':
        raise ValueError('Use pinned PyTorch')
    out = ROOT/'build/lm_head_decode_audit'
    out.mkdir(parents=True,exist_ok=True)
    (out/'results.json').unlink(missing_ok=True)
    reference_dir = ROOT/'build/reference/full_model'
    reference = json.loads((reference_dir/'results.json').read_text())
    vector_path = reference_dir/'model_vectors.npz'
    if not reference['passed'] or sha256(vector_path)!=reference['vectors_sha256']:
        raise ValueError('Stale CPU reference')
    paths = list(reference['sources']) + ['tools/lm_head_decode_audit.py',
            'tools/lm_head_full_audit.py','tools/lm_head_audit.py','tools/numerical.py']
    hashes = {p:sha256(ROOT/p) for p in paths}
    if any(hashes[p]!=h for p,h in reference['sources'].items()):
        raise ValueError('CPU source changed')
    checkpoint_path = ROOT/'.cache/model/model.safetensors'
    if sha256(checkpoint_path)!=reference['checkpoint_sha256']:
        raise ValueError('Checkpoint mismatch')
    checkpoint = Checkpoint(checkpoint_path)
    table = checkpoint.raw('model.embed_tokens.weight')
    ns,cfg = definitions(),config()
    prompt = reference['tokens']
    if not 1<=args.steps<=cfg['max_position_embeddings']-len(prompt):
        raise ValueError('Invalid generation length')
    caches = [TraceCache(i) for i in range(cfg['num_hidden_layers'])]
    norm = ns['BitNetRMSNorm'](cfg['hidden_size'],eps=cfg['rms_norm_eps'])
    norm.weight = torch.nn.Parameter(checkpoint.tensor('model.norm.weight'),requires_grad=False)
    records,generated,hidden_rows,cpu_rows,exact_logit_rows = [],[],[],[],[]
    baseline = np.load(vector_path)
    with torch.inference_mode():
        for step in range(args.steps):
            incoming = prompt if step==0 else generated[-1:]
            start = 0 if step==0 else len(prompt)+step-1
            positions = torch.arange(start,start+len(incoming))
            x = torch.from_numpy(np.array(table[incoming],dtype=np.uint16)).view(torch.bfloat16)[None]
            for index,cache in enumerate(caches):
                layer,layer_cfg = build_layer(checkpoint,ns,index)
                rope = ns['BitNetRotaryEmbedding'](layer_cfg)
                cos,sin = rope(x,positions[None])
                outputs = []
                for j in range(len(incoming)):
                    outputs.append(layer(x[:,j:j+1],past_key_value=cache,
                        cache_position=positions[j:j+1],
                        position_embeddings=(cos[:,j:j+1],sin[:,j:j+1]))[0])
                x = torch.cat(outputs,dim=1)
                if step==0:
                    for name,value in [('streamed',x),('keys',cache.keys),('values',cache.values)]:
                        if not np.array_equal(bits(value),baseline[f'layer{index}.{name}']):
                            raise ValueError(f'Prompt baseline mismatch: layer {index} {name}')
                if cache.keys.shape[-2]!=start+len(incoming):
                    raise ValueError('Cache continuity failure')
                del layer,outputs
                gc.collect()
            hidden = norm(x)
            if step==0 and not np.array_equal(bits(hidden),baseline['final_norm.streamed']):
                raise ValueError('Final normalization baseline mismatch')
            hidden = hidden[:,-1:]
            cpu = bits(vocabulary_logits(hidden,checkpoint)).reshape(-1)
            hb = bits(hidden).reshape(-1)
            exact = np.empty_like(cpu)
            for first in range(0,len(table),256):
                exact[first:first+256],_ = exact_rows(hb,table[first:first+256])
            cpu_id,exact_id = int(np.argmax(bf16_float(cpu))),int(np.argmax(bf16_float(exact)))
            record = dict(step=step,position=start+len(incoming)-1,cpu_token=cpu_id,
                          exact_token=exact_id,logit_mismatches=int(np.count_nonzero(cpu!=exact)))
            if step==0:
                record['single_row_vs_batch_logit_mismatches'] = int(np.count_nonzero(
                    cpu!=baseline['logits.streamed'][0,-1]))
            records.append(record); hidden_rows.append(hb); cpu_rows.append(cpu); exact_logit_rows.append(exact)
            print(json.dumps(record),flush=True)
            if cpu_id!=exact_id:
                break
            generated.append(cpu_id)
    baseline.close()
    if any(sha256(ROOT/p)!=h for p,h in hashes.items()):
        raise ValueError('Sources changed during audit')
    np.savez_compressed(out/'vectors.npz',hidden=np.array(hidden_rows),cpu_logits=np.array(cpu_rows),
                        exact_logits=np.array(exact_logit_rows))
    result = dict(completed=True,all_choices_match=len(generated)==args.steps,prompt=prompt,
                  requested_steps=args.steps,generated_tokens=generated,records=records,
                  reference_sha256=reference['vectors_sha256'],checkpoint_sha256=reference['checkpoint_sha256'],
                  sources=hashes,vectors_sha256=sha256(out/'vectors.npz'),
                  scope='Host autoregressive LM-head comparison using the pinned CPU transformer and persistent KV; '
                        'one fixed prompt, bounded steps, no stop-token handling, no PL validation or chatbot')
    (out/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    if not result['all_choices_match']:
        raise SystemExit('Exact LM-head choice diverged; inspect recorded branch point')


if __name__ == '__main__':
    main()
