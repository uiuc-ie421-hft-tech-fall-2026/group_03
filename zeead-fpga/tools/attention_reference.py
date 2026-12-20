"""Audit a hardware-oriented BF16 attention calculation against captured layer data.

This is a host verification model, not an inference fallback. Captured RoPE
coefficients isolate rotation/attention; coefficient generation still needs RTL.
"""
import argparse
import json
from pathlib import Path
import numpy as np
from tools.numerical import bf16, bf16_bits, bf16_float
from tools.qk_contract import qk_sum
from tools.model_spec import ROOT, config
from tools.fetch_model import sha256
from tools.weighted_v_contract import weighted_sum
from tools.softmax_contract import probabilities


def rotate(x_bits, cos_bits, sin_bits):
    """Half-split rotation with separate BF16 multiply and addition rounding."""
    x=bf16_float(x_bits)
    if x.shape[-1]%2:
        raise ValueError('RoPE head dimension must be even')
    half=x.shape[-1]//2
    rotated=np.concatenate((-x[...,half:],x[...,:half]),axis=-1)
    return bf16_bits(bf16(x*bf16_float(cos_bits))+bf16(rotated*bf16_float(sin_bits)))


def attention(q_bits,k_bits,v_bits,query_positions,*,softmax=probabilities):
    """Single sequence [heads,tokens,dimension], with grouped causal attention.

    Each BF16 product is exact in FP32. QK reduces in reversed adjacent pairs; weighted-V
    uses reversed pairs within 512-token FP32 blocks; softmax sums use 16 interleaved accumulators and a fixed tree. The
    upstream BF16 matmul and scaling boundaries remain explicit. The exponential uses the RTL SLEEF FP32/FMA sequence; normalization rounds one
    FP32 reciprocal and then each product before BF16 conversion.
    """
    q,k,v=map(bf16_float,(q_bits,k_bits,v_bits))
    if q.ndim!=3 or k.ndim!=3 or k.shape!=v.shape or q.shape[-1]!=k.shape[-1]:
        raise ValueError('Invalid Q/K/V geometry')
    heads,queries,dim=q.shape
    if not k.shape[0] or heads%k.shape[0]:
        raise ValueError('Q heads must be a multiple of KV heads')
    positions=np.asarray(query_positions)
    if positions.shape!=(queries,) or np.any(positions<0) or np.any(positions>=k.shape[1]):
        raise ValueError('Query positions must refer to valid cache entries')
    groups=heads//k.shape[0]
    logits=np.empty((heads,queries,k.shape[1]),dtype=np.float32)
    probs=np.empty_like(logits)
    output=np.empty_like(q)
    for h in range(heads):
        for t in range(queries):
            sums,_=qk_sum(q_bits[h,t],k_bits[h//groups])
            scaled=bf16(bf16(sums)*np.float32(dim**-0.5))
            # Finite minimum is the upstream causal mask. Masked exponentials
            # underflow to zero after subtracting the visible row maximum.
            masked=np.where(np.arange(k.shape[1])<=positions[t],scaled,
                            bf16_float(np.uint16(0xff7f)))
            logits[h,t]=masked
            probs[h,t]=bf16_float(softmax(bf16_bits(masked)))
            output[h,t]=bf16_float(weighted_sum(bf16_bits(probs[h,t]),v_bits[h//groups])[0])
    return dict(logits=bf16_bits(logits),probabilities=bf16_bits(probs),output=bf16_bits(output))


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference',type=Path,default=ROOT/'build/reference/layer0_norm')
    parser.add_argument('--output',type=Path,default=ROOT/'build/reference/attention')
    args=parser.parse_args()
    source=args.reference/'layer_vectors.npz'
    cfg=config(); dim=cfg['hidden_size']//cfg['num_attention_heads']
    with np.load(source) as data:
        def heads(name):
            x=data['self_attn.'+name+'_proj.output']
            return x.reshape(x.shape[1],-1,dim).transpose(1,0,2)
        q=rotate(heads('q'),data['rope_cos'][0],data['rope_sin'][0])
        k=rotate(heads('k'),data['rope_cos'][0],data['rope_sin'][0])
        result=attention(q,k,heads('v'),np.arange(q.shape[1]))
        expected_probs=data['attention_probabilities'][0]
        expected_output=data['self_attn.attn_sub_norm.input'][0]
        output=result['output'].transpose(1,0,2).reshape(expected_output.shape)
        mismatches=dict(probabilities=int(np.count_nonzero(result['probabilities']!=expected_probs)),
                        output=int(np.count_nonzero(output!=expected_output)))
    args.output.mkdir(parents=True,exist_ok=True)
    np.savez(args.output/'attention_vectors.npz',q_rotated=q,k_rotated=k,**result)
    summary=dict(reference_sha256=sha256(source),tokens=q.shape[1],mismatches=mismatches,
                 passed=not any(mismatches.values()),
                 limitation='Captured coefficients; SLEEF-sequence exponential; no hardware inference claim')
    (args.output/'results.json').write_text(json.dumps(summary,indent=2)+'\n')
    print(json.dumps(summary,indent=2))
    if not summary['passed']:
        raise SystemExit('Attention arithmetic differs from the captured upstream layer')


if __name__=='__main__':
    main()
