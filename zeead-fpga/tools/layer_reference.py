#!/usr/bin/env python3
"""Run the pinned BF16 decoder layer and audit integer projection equivalence."""
import argparse
import json
from pathlib import Path
from types import SimpleNamespace
import numpy as np
import torch
from tools.model_spec import ROOT,config,validate_header
from tools.pack_model import read_header
from tools.numerical import bf16,bf16_bits,bf16_float,projection
from tools.reference_oracle import definitions
from tools.fetch_model import sha256


class Checkpoint:
    def __init__(self,path):
        self.path=path
        self.header,self.start=read_header(path)
        validate_header(self.header,config())

    def raw(self,name):
        entry=self.header[name]
        dtype='<u2' if entry['dtype']=='BF16' else 'u1'
        return np.memmap(self.path,mode='r',offset=self.start+entry['data_offsets'][0],
                         dtype=dtype,shape=tuple(entry['shape']))

    def tensor(self,name):
        raw=self.raw(name)
        if self.header[name]['dtype']=='BF16':
            return torch.from_numpy(np.array(raw,dtype=np.uint16)).view(torch.bfloat16)
        return torch.from_numpy(np.concatenate([(raw>>(2*p))&3 for p in range(4)]).astype(np.int8)-1).to(torch.bfloat16)


def metrics(actual,expected):
    actual=np.asarray(actual,dtype=np.float32); expected=np.asarray(expected,dtype=np.float32)
    diff=actual.astype(np.float64)-expected
    denominator=np.linalg.norm(expected.astype(np.float64))
    return dict(elements=actual.size,bit_mismatches=int(np.count_nonzero(bf16_bits(actual)!=bf16_bits(expected))),
                max_abs=float(np.max(np.abs(diff))),rmse=float(np.sqrt(np.mean(diff**2))),
                relative_l2=float(np.linalg.norm(diff)/denominator) if denominator else float(np.linalg.norm(diff)))


def build_layer(checkpoint,namespace,index=0):
    cfg=SimpleNamespace(**config(),attention_bias=False,attention_dropout=0.0,_attn_implementation='eager')
    with torch.device('meta'):
        layer=namespace['BitNetDecoderLayer'](cfg,index)
    prefix=f'model.layers.{index}.'
    for name,module in list(layer.named_modules()):
        if isinstance(module,torch.nn.Linear):
            with torch.device('meta'):
                replacement=namespace['AutoBitLinear'](module.in_features,module.out_features,bias=False,dtype=torch.bfloat16)
            replacement.weight=torch.nn.Parameter(checkpoint.tensor(prefix+name+'.weight'),requires_grad=False)
            replacement.weight_scale=checkpoint.tensor(prefix+name+'.weight_scale')
            layer.set_submodule(name,replacement)
        elif isinstance(module,namespace['BitNetRMSNorm']):
            module.weight=torch.nn.Parameter(checkpoint.tensor(prefix+name+'.weight'),requires_grad=False)
    return layer.eval(),cfg


def run(checkpoint_path,output,tokens,index=0,compiled=False):
    torch.set_num_threads(1)
    torch.set_flush_denormal(False)
    cfg=config()
    if not 0<=index<cfg['num_hidden_layers'] or not 0<len(tokens)<=cfg['max_position_embeddings'] or any(
        not 0<=token<cfg['vocab_size'] for token in tokens):
        raise ValueError('Invalid layer or token sequence')
    lock=json.loads((ROOT/'model/source.lock.json').read_text())
    pinned=next(f for f in lock['files'] if f['name']=='model.safetensors')
    if checkpoint_path.stat().st_size!=pinned['bytes'] or sha256(checkpoint_path)!=pinned['sha256']:
        raise ValueError('Checkpoint does not match the pinned source')
    source=Checkpoint(checkpoint_path)
    ns=definitions(compiled)
    layer,cfg=build_layer(source,ns,index)
    # Embeddings are BF16 already; load only requested rows from the large table.
    bits=np.array(source.raw('model.embed_tokens.weight')[tokens],dtype=np.uint16)
    x=torch.from_numpy(bits).view(torch.bfloat16).unsqueeze(0)
    positions=torch.arange(len(tokens)).unsqueeze(0)
    rope=ns['BitNetRotaryEmbedding'](cfg)
    captured={}
    records=[]
    hook_errors=[]

    def capture(name):
        def hook(module,args,result):
            value=result[0] if isinstance(result,tuple) else result
            captured[name+'.output']=value.detach().view(torch.uint16).numpy().copy()
            captured[name+'.input']=args[0].detach().view(torch.uint16).numpy().copy()
            if isinstance(module,ns['AutoBitLinear']):
                activation=args[0].detach().float().numpy().reshape(-1,module.in_features)
                weight=module.weight.detach().float().numpy().astype(np.int8)
                weight_scale=float(module.weight_scale.item())
                reference=value.detach().float().numpy().reshape(-1,module.out_features)
                for token,(a,expected) in enumerate(zip(activation,reference)):
                    predicted,detail=projection(a,weight,weight_scale)
                    upstream=ns['ActQuant'].apply(torch.from_numpy(a).to(torch.bfloat16)).float().numpy()
                    quant_metrics=metrics(detail['dequantized'],upstream)
                    restored=np.ldexp(detail['coefficients'].astype(np.float32),detail['shift'])
                    if not np.array_equal(restored,detail['dequantized']):
                        hook_errors.append(f'{name}/{token}: shared-exponent conversion lost a value')
                    naive_sum=weight.astype(np.int32)@detail['q'].astype(np.int32)
                    naive=bf16(bf16(naive_sum.astype(np.float32)/detail['scale'])*np.float32(weight_scale))
                    records.append(dict(projection=name,token=token,shift=detail['shift'],
                                        quantization=quant_metrics,shared_exponent=metrics(predicted,expected),
                                        int8_late_scale=metrics(naive,expected)))
                    key=f'{name}.token{token}'
                    captured[key+'.coefficients']=detail['coefficients']
                    captured[key+'.shift']=np.array(detail['shift'],dtype=np.int16)
                    captured[key+'.q']=detail['q']
                    captured[key+'.scale']=np.array(detail['scale'],dtype=np.float32)
                    captured[key+'.accumulators']=detail['accumulators']
        return hook

    for name,module in layer.named_modules():
        if name and isinstance(module,(ns['AutoBitLinear'],ns['BitNetRMSNorm'],ns['ReLUSquaredActivation'])):
            module.register_forward_hook(capture(name))
    with torch.inference_mode():
        cos,sin=rope(x,positions)
        mask=torch.full((len(tokens),len(tokens)),torch.finfo(torch.bfloat16).min,dtype=torch.bfloat16).triu(1)[None,None]
        result,attention=layer(x,attention_mask=mask,position_embeddings=(cos,sin),output_attentions=True)
    captured.update(embeddings=bits,layer_output=result.view(torch.uint16).numpy(),
                    attention_probabilities=attention.view(torch.uint16).numpy(),
                    rope_cos=cos.view(torch.uint16).numpy(),rope_sin=sin.view(torch.uint16).numpy())
    output.mkdir(parents=True,exist_ok=True)
    np.savez(output/'layer_vectors.npz',**captured)
    summary=dict(torch=torch.__version__,layer=index,tokens=tokens,compiled_quantization=compiled,
                 vectors_sha256=sha256(output/'layer_vectors.npz'),
                 reference_revision=lock['reference_revision'],checkpoint_sha256=pinned['sha256'],
                 projections=records,shared_exponent_mismatches=sum(r['shared_exponent']['bit_mismatches'] for r in records),
                 naive_int8_mismatches=sum(r['int8_late_scale']['bit_mismatches'] for r in records),
                 quantization_mismatches=sum(r['quantization']['bit_mismatches'] for r in records),
                 errors=hook_errors)
    summary['passed']=not (hook_errors or summary['quantization_mismatches'] or summary['shared_exponent_mismatches'])
    (output/'results.json').write_text(json.dumps(summary,indent=2)+'\n')
    print(json.dumps({k:v for k,v in summary.items() if k!='projections'},indent=2))
    if not summary['passed']:
        raise SystemExit('Numerical contract check failed; inspect results.json')


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--checkpoint',type=Path,default=ROOT/'.cache/model/model.safetensors')
    parser.add_argument('--output',type=Path,default=ROOT/'build/reference/layer0')
    parser.add_argument('--tokens',type=int,nargs='+',default=[128000,9906,11,1917,0])
    parser.add_argument('--layer',type=int,default=0)
    parser.add_argument('--compiled',action='store_true')
    args=parser.parse_args()
    run(args.checkpoint,args.output,args.tokens,args.layer,args.compiled)


if __name__=='__main__':
    main()
