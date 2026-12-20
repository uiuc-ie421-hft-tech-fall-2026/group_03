"""Pinned CPU QK accumulation order; host verification only."""
import numpy as np
from tools.numerical import bf16_float


def qk_sum(query, keys):
    """Accumulate exact BF16 products in reversed adjacent pairs in FP32."""
    q, k = bf16_float(query), bf16_float(keys)
    if q.ndim != 1 or not q.size or q.size % 2 or k.ndim != 2 or k.shape[1] != q.size:
        raise ValueError('QK requires an even query dimension and matching rows of keys')
    total = np.zeros(len(k), dtype=np.float32)
    nonfinite = not np.isfinite(q).all() or not np.isfinite(k).all()
    with np.errstate(all='ignore'):
        for element in range(q.size):
            index = element ^ 1
            product = np.float32(q[index] * k[:, index])
            total = np.float32(total + product)
            nonfinite |= not np.isfinite(product).all() or not np.isfinite(total).all()
    return total, bool(nonfinite)
