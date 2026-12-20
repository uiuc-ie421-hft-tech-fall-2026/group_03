"""Host verification model for PL softmax; never a PS inference fallback."""
import numpy as np
from tools.exp_approximation import approximate
from tools.numerical import bf16_bits, bf16_float, lane_sum


def normalize_exponentials(exponentials):
    """Sixteen-lane FP32 sum, rounded reciprocal, rounded product, then BF16."""
    values = np.asarray(exponentials, dtype=np.float32)
    reciprocal = np.float32(1) / lane_sum(values)[..., None]
    return bf16_bits(values * reciprocal)


def probabilities(logits):
    """Finite BF16 rows through the RTL SLEEF exponential and normalization."""
    values = bf16_float(logits)
    if not np.isfinite(values).all():
        raise ValueError('Finite softmax rows required')
    with np.errstate(over='ignore'):
        shifted = values - values.max(axis=-1, keepdims=True)
    exponentials = np.array([approximate(v)[0] for v in shifted.ravel().view(np.uint32)],
                            dtype=np.uint32).view(np.float32).reshape(values.shape)
    return normalize_exponentials(exponentials)
