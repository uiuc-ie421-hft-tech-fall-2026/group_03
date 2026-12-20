"""Compare retained isolated-layer PL intermediates with unchanged CPU module hooks."""
import argparse
import json
from pathlib import Path
import numpy as np
import torch
from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint,build_layer
from tools.model_reference import TraceCache,bits
from tools.model_spec import ROOT
from tools.reference_oracle import definitions
from tools.context_layer_probe import STRIDE
from tools.attention_reference import attention
from tools.numerical import bf16_bits,bf16_float
from tools.lm_head_full_audit import exact_rows


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--layer',type=int,default=7)
    parser.add_argument('--positions',type=int,default=16)
    parser.add_argument('--trace',type=Path,default=ROOT/'build/context_layer_trace')
    parser.add_argument('--probes',type=Path,default=ROOT/'build/context_layer_probes')
    parser.add_argument('--output',type=Path,default=ROOT/'build/context_stage_compare')
    args=parser.parse_args()
    trace=json.loads((args.trace/'results.json').read_text())
    if not trace['passed'] or sha256(args.trace/'vectors.npz')!=trace['vectors_sha256']:
        raise ValueError('Invalid CPU trace')
    if any(sha256(ROOT/name)!=h for name,h in trace['sources'].items()):
        raise ValueError('CPU trace sources changed')
    reference=json.loads((ROOT/'build/context_reference_audit/reference/results.json').read_text())
    checkpoint_path=ROOT/'.cache/model/model.safetensors'
    if sha256(checkpoint_path)!=reference['checkpoint_sha256']:
        raise ValueError('Checkpoint changed')
    torch.set_num_threads(1);torch.set_flush_denormal(False)
    ns=definitions();layer,cfg=build_layer(Checkpoint(checkpoint_path),ns,args.layer)
    names=['input_layernorm','self_attn.q_proj','self_attn.k_proj','self_attn.v_proj','self_attn.attn_sub_norm','self_attn.o_proj',
           'post_attention_layernorm','mlp.gate_proj','mlp.up_proj','mlp.act_fn','mlp.ffn_sub_norm','mlp.down_proj']
    captured={}
    def hook(name):
        def collect(module,inputs,output):
            captured[name+'.input']=bits(inputs[0]).reshape(-1)
            captured[name+'.output']=bits(output).reshape(-1)
        return collect
    handles=[layer.get_submodule(name).register_forward_hook(hook(name)) for name in names]
    mappings=[('input_layernorm.output',0),('q_rope',0x2000),('k_rope',0x4000),('self_attn.v_proj.output',0x4800),
              ('self_attn.attn_sub_norm.input',0x6000),('self_attn.attn_sub_norm.output',0x8000),('self_attn.o_proj.output',0xa000),
              ('post_attention_layernorm.input',0xc000),('post_attention_layernorm.output',0xe000),('mlp.gate_proj.output',0x10000),
              ('mlp.up_proj.output',0x14000),('mlp.act_fn.output',0x18000),('mlp.ffn_sub_norm.input',0x1c000),
              ('mlp.ffn_sub_norm.output',0x20000),('mlp.down_proj.output',0x24000),('layer_output',0x26000)]
    capture_path=args.probes/f'layer{args.layer}.capture.bin'
    comparison=json.loads((args.probes/'comparison.json').read_text())
    entry=next(r for r in comparison['layers'] if r['layer']==args.layer)
    if sha256(capture_path)!=entry['capture_sha256']:
        raise ValueError('Physical capture changed')
    raw=capture_path.read_bytes();records=[];arrays={}
    with np.load(args.trace/'vectors.npz') as cpu,torch.inference_mode():
        x=torch.from_numpy(cpu[f'layer{args.layer}.input'][:args.positions].copy()).view(torch.bfloat16)[None]
        cache=TraceCache(args.layer);positions=torch.arange(args.positions)
        cos,sin=ns['BitNetRotaryEmbedding'](cfg)(x,positions[None])
        for pos in range(args.positions):
            y=layer(x[:,pos:pos+1],past_key_value=cache,cache_position=positions[pos:pos+1],
                    position_embeddings=(cos[:,pos:pos+1],sin[:,pos:pos+1]))[0]
            captured['layer_output']=bits(y).reshape(-1)
            if not np.array_equal(captured['layer_output'],cpu[f'layer{args.layer}.output'][pos]):
                raise ValueError('Hooked layer differs from validated trace')
            q=torch.from_numpy(captured['self_attn.q_proj.output'].copy()).view(torch.bfloat16).reshape(1,1,20,128).transpose(1,2)
            k=torch.from_numpy(captured['self_attn.k_proj.output'].copy()).view(torch.bfloat16).reshape(1,1,5,128).transpose(1,2)
            q,k=ns['apply_rotary_pos_emb'](q,k,cos[:,pos:pos+1],sin[:,pos:pos+1])
            captured['q_rope'],captured['k_rope']=bits(q).reshape(-1),bits(k).reshape(-1)
            for name,offset in mappings:
                want=captured[name];got=np.frombuffer(raw,dtype='<u2',count=len(want),offset=pos*STRIDE+offset)
                different=np.flatnonzero(want!=got)
                records.append(dict(position=pos,stage=name,elements=len(want),mismatches=len(different),
                    examples=[dict(index=int(i),cpu_bits=int(want[i]),pl_bits=int(got[i])) for i in different[:8]]))
                arrays[f'position{pos}.{name}']=want.copy()
    for handle in handles:handle.remove()
    args.output.mkdir(parents=True,exist_ok=True)
    qb,kb,vb=bits(q)[0],bits(cache.keys)[0],bits(cache.values)[0]
    tensor=lambda a:torch.from_numpy(a.copy()).view(torch.bfloat16)
    scores=(tensor(qb)@tensor(np.repeat(kb,4,axis=0)).transpose(-1,-2))*(128**-0.5)
    probabilities=torch.softmax(scores,dim=-1,dtype=torch.float32).to(torch.bfloat16)
    expected=(probabilities@tensor(np.repeat(vb,4,axis=0))).view(torch.uint16).numpy()
    if not np.array_equal(expected.reshape(-1),captured['self_attn.attn_sub_norm.input']):
        raise ValueError('Reconstructed attention differs from unchanged CPU layer')
    model=attention(qb,kb,vb,[args.positions-1])
    physical=np.frombuffer(raw,dtype='<u2',count=2560,offset=(args.positions-1)*STRIDE+0x6000).reshape(20,1,128)
    pb=probabilities.view(torch.uint16).numpy()
    paired=np.zeros((20,128),dtype=np.float32)
    for first in range(0,args.positions,2):
        for index in ([first+1,first] if first+1<args.positions else [first]):
            paired=np.float32(paired+bf16_float(pb[:,0,index,None])*bf16_float(np.repeat(vb,4,axis=0)[:,index]))
    exact=np.stack([exact_rows(pb[h,0],vb[h//4].T)[0] for h in range(20)])
    np.savez_compressed(args.output/'attention-case.npz',q=qb,k=kb,v=vb,probabilities=pb,
                        cpu=expected,pl=physical,contract=model['output'],paired=bf16_bits(paired),exact=exact)
    reduction=dict(cpu_reconstruction_matches_hook=True,
        contract_logits_mismatches=int(np.count_nonzero(model['logits']!=scores.view(torch.uint16).numpy())),
        contract_probabilities_mismatches=int(np.count_nonzero(model['probabilities']!=pb)),
        contract_vs_cpu_mismatches=int(np.count_nonzero(model['output']!=expected)),
        contract_vs_physical_mismatches=int(np.count_nonzero(model['output']!=physical)),
        reversed_pairs_vs_cpu_mismatches=int(np.count_nonzero(bf16_bits(paired)!=expected[:,0])),
        exact_vs_cpu_mismatches=int(np.count_nonzero(exact!=expected[:,0])),
        case_sha256=sha256(args.output/'attention-case.npz'))
    np.savez_compressed(args.output/'vectors.npz',**arrays)
    result=dict(layer=args.layer,positions=args.positions,hooked_outputs_match_validated_trace=True,records=records,
                reduction=reduction,
                capture_sha256=sha256(capture_path),trace_sha256=sha256(args.trace/'results.json'),
                source_sha256=sha256(Path(__file__)),vectors_sha256=sha256(args.output/'vectors.npz'))
    (args.output/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    for r in records:
        if r['mismatches']:print(r)
    print('Reduction:',reduction)


if __name__=='__main__':main()
