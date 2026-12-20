"""Explicit BF16 boundaries and exact shared-exponent ternary projections."""
import numpy as np


def bf16_bits(value):
    """FP32 -> BF16, nearest even; canonical quiet NaN, signed zeros preserved."""
    value=np.asarray(value,dtype=np.float32)
    bits=value.view(np.uint32)
    rounded=(bits+np.uint32(0x7fff)+((bits>>16)&1))>>16
    nan=(bits&0x7fffffff)>0x7f800000
    return np.where(nan,0x7fc0,rounded).astype(np.uint16)


def bf16_float(bits):
    return (np.asarray(bits,dtype=np.uint16).astype(np.uint32)<<16).view(np.float32)


def bf16(value):
    return bf16_float(bf16_bits(value))


def activation_quant(value):
    """ActQuant's FP32 quantize/dequantize, followed by its BF16 cast."""
    value=np.asarray(value,dtype=np.float32)
    if value.ndim!=1 or not np.isfinite(value).all():
        raise ValueError('Expected one finite activation vector')
    maximum=np.maximum(np.max(np.abs(value)),np.float32(1e-5))
    # Tensor.__rtruediv__ uses reciprocal then multiply in the eager oracle.
    scale=(np.float32(1)/maximum)*np.float32(127)
    rounded=np.clip(np.rint(value*scale),-128,127)
    dequantized=bf16(rounded/scale)
    return rounded.astype(np.int8),scale,dequantized


def shared_exponent(value):
    """Represent quantized BF16 activations exactly as int16 * 2**shift.

    ActQuant's nonzero magnitudes span at most a factor of 128. Their BF16
    exponents consequently differ by at most seven; eight mantissa bits plus
    those shifts fit fifteen magnitude bits. Signed zero becomes integer zero.
    """
    bits=bf16_bits(value)
    magnitude=bits&0x7fff
    nonzero=magnitude!=0
    if not np.isfinite(np.asarray(value)).all():
        raise ValueError('Nonfinite activation')
    if not np.any(nonzero):
        return np.zeros(bits.shape,dtype=np.int16),0
    exponent=((magnitude>>7)&255).astype(np.int32)
    maximum=int(exponent[nonzero].max())
    shifts=exponent-maximum+7
    if np.any(exponent[nonzero]==0) or np.any(shifts[nonzero]<0):
        raise ValueError('Activations do not fit the quantized BF16 shared-exponent range')
    mantissa=(128+(magnitude&127)).astype(np.int32)
    coefficients=np.where(nonzero,mantissa<<np.maximum(shifts,0),0)
    coefficients=np.where(bits&0x8000,-coefficients,coefficients)
    if np.any(coefficients<-32768) or np.any(coefficients>32767):
        raise ValueError('Coefficient overflow')
    return coefficients.astype(np.int16),maximum-127-14


def serial_sum(value):
    """Left-to-right FP32 accumulation, matching the hardware accumulator."""
    return np.cumsum(np.asarray(value,dtype=np.float32),axis=-1,dtype=np.float32)[...,-1]


def lane_sum(value,lanes=16):
    """Interleaved FP32 accumulators followed by a fixed half-to-half tree.

    Lane j accumulates x[j], x[j+lanes], ... in order. Missing tail entries
    contribute zero. This explicit schedule can be reproduced in RTL without
    depending on a NumPy/backend reduction implementation.
    """
    a=np.asarray(value,dtype=np.float32)
    if a.ndim==0 or a.shape[-1]==0 or lanes<1 or lanes&(lanes-1):
        raise ValueError('Expected a nonempty row and power-of-two lane count')
    padded=np.pad(a,[(0,0)]*(a.ndim-1)+[(0,(-a.shape[-1])%lanes)])
    grouped=padded.reshape(*a.shape[:-1],-1,lanes)
    totals=np.cumsum(grouped,axis=-2,dtype=np.float32)[...,-1,:]
    while totals.shape[-1]>1:
        half=totals.shape[-1]//2
        totals=totals[...,:half]+totals[...,half:]
    return totals[...,0]


def cascade_sum(values):
    """Contiguous FP32 CPU sum: eight lanes, four streams, sixteen-row chunks.

    Pinned PyTorch v2.8.0 SumKernel.cpp uses AVX2 for this dispatch, including
    AVX512-capable hosts. All explicit additions below round to FP32.
    This implementation supports the deployed vector engine's 8..6912 range.
    """
    values = np.asarray(values, dtype=np.float32)
    if values.ndim != 1 or not 8 <= len(values) <= 6912 or len(values) % 8:
        raise ValueError('Expected one aligned supported normalization row')
    vectors = values.reshape(-1, 8)
    rows = len(vectors) // 4
    low = np.zeros((4, 8), dtype=np.float32)
    high = np.zeros_like(low)
    cursor = 0
    # At these lengths there are fewer than 256 four-vector rows, so the
    # upstream higher cascade levels remain zero and need no storage.
    while cursor + 16 <= rows:
        for _ in range(16):
            low += vectors[cursor * 4:(cursor + 1) * 4]
            cursor += 1
        high += low
        low.fill(0)
    while cursor < rows:
        low += vectors[cursor * 4:(cursor + 1) * 4]
        cursor += 1
    low += high
    # Incomplete four-vector groups go into stream zero after the cascade.
    for tail in vectors[rows * 4:]:
        low[0] += tail
    for stream in range(1, 4):
        low[0] += low[stream]
    total = np.float32(0)
    for lane in low[0]:
        total = np.float32(total + lane)
    return total


def rms_norm(x_bits,weight_bits,epsilon=np.float32(1e-5)):
    """BitNetRMSNorm over BF16 rows, with every FP32 boundary made explicit.

    `torch.rsqrt` on FP32 CPU tensors is a correctly rounded square root
    followed by a correctly rounded reciprocal, not a correctly rounded
    reciprocal square root; the two disagree for about a quarter of all FP32
    inputs. Hardware therefore reproduces the two-operation sequence.
    """
    x=bf16_float(x_bits)
    weight=bf16_float(weight_bits)
    if x.shape[-1]!=weight.shape[-1]:
        raise ValueError('Normalization weight length must match the row length')
    columns=np.float32(x.shape[-1])
    with np.errstate(over='ignore',invalid='ignore',divide='ignore'):
        # Eight-bit significands square exactly except at FP32 range boundaries.
        total=np.apply_along_axis(cascade_sum,-1,(x*x).astype(np.float32))[...,None]
        variance=(total/columns).astype(np.float32)
        inverse=(np.float32(1)/np.sqrt((variance+epsilon).astype(np.float32))).astype(np.float32)
        return bf16_bits(bf16(x*inverse)*weight)


def relu2(x_bits):
    """ReLUSquaredActivation on BF16: exact square of the clamped value."""
    x=np.maximum(bf16_float(x_bits),np.float32(0))
    with np.errstate(over='ignore'):
        return bf16_bits(x*x)


def projection(activation,weights,weight_scale):
    """BF16 ActQuant, exact integer accumulation, BF16 linear and scale casts."""
    q,scale,dequantized=activation_quant(activation)
    coefficients,shift=shared_exponent(dequantized)
    accumulators=np.asarray(weights,dtype=np.int32)@coefficients.astype(np.int32)
    linear=bf16(np.ldexp(accumulators.astype(np.float32),shift))
    output=bf16(linear*np.float32(weight_scale))
    return output,dict(q=q,scale=scale,dequantized=dequantized,coefficients=coefficients,
                       shift=shift,accumulators=accumulators,linear=linear)
