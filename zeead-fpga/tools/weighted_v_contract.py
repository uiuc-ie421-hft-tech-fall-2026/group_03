"""Validated CPU-shaped weighted-V reduction; host verification only."""
import numpy as np
from tools.numerical import bf16_float,bf16_bits


def weighted_sum(probabilities,values):
    p,v=bf16_float(probabilities),bf16_float(values)
    if p.ndim!=1 or v.ndim!=2 or len(p)!=len(v) or not 1<=len(p)<=4096:
        raise ValueError('Invalid weighted-V geometry')
    total=np.zeros(v.shape[1],dtype=np.float32)
    nonfinite=not np.isfinite(p).all() or not np.isfinite(v).all()
    with np.errstate(all='ignore'):
        for start in range(0,len(p),512):
            partial=np.zeros_like(total)
            for first in range(start,min(start+512,len(p)),2):
                for index in ([first+1,first] if first+1<len(p) else [first]):
                    product=np.float32(p[index]*v[index])
                    partial=np.float32(partial+product)
                    nonfinite |= not np.isfinite(product).all() or not np.isfinite(partial).all()
            total=np.float32(total+partial)
            nonfinite |= not np.isfinite(total).all()
        output=bf16_bits(total)
    nonfinite |= bool(np.any((output&0x7f80)==0x7f80))
    return output,bool(nonfinite)
