"""Host verification model for pinned SLEEF's negative FP32 exponential.

Adapted from SLEEF xexpf, commit 5a1d179df9cf652951b59010a2d2075372d67f68.
Copyright (c) 2010-2024 Naoki Shibata and contributors.
Boost Software License 1.0: see third_party/sleef/LICENSE.txt.
The operation sequence matches fp32_exp_negative.sv; this is not a PS fallback.
"""
import struct


def bits(value):
    return struct.unpack('<I', struct.pack('<f', value))[0]


def value(encoded):
    return struct.unpack('<f', struct.pack('<I', encoded))[0]


def _finite(encoded):
    sign = -1 if encoded >> 31 else 1
    exponent = (encoded >> 23) & 255
    if exponent == 255:
        raise ValueError('Finite operands required')
    return sign*((encoded & 0x7fffff) | (0x800000 if exponent else 0)), max(exponent,1)-150


def _rshift(number, shift):
    if shift <= 0:
        return number << -shift
    retained, remainder = divmod(number, 1 << shift)
    half = 1 << (shift-1)
    return retained + (remainder > half or (remainder == half and retained & 1))


def _encode(number, weight, negative_zero=False):
    """Round an exact signed integer times a power of two to binary32 RNE."""
    if not number:
        return 0x80000000 if negative_zero else 0
    sign = 0x80000000 if number < 0 else 0
    magnitude = abs(number)
    leading = magnitude.bit_length()-1
    exponent = leading+weight+127
    if exponent <= 0:
        return sign | _rshift(magnitude, -149-weight)
    significand = _rshift(magnitude, leading-23)
    if significand == 1 << 24:
        significand >>= 1
        exponent += 1
    if exponent >= 255:
        return sign | 0x7f800000
    return sign | (exponent << 23) | (significand & 0x7fffff)


def fma(a, b, c):
    """Exact integer product/alignment, followed by one FP32 rounding (finite inputs)."""
    ai, aw = _finite(a); bi, bw = _finite(b); ci, cw = _finite(c)
    weight = min(aw+bw, cw)
    total = (ai*bi << (aw+bw-weight)) + (ci << (cw-weight))
    return _encode(total, weight, bool((a ^ b) >> 31 and c >> 31))


def mul(a, b):
    ai, aw = _finite(a); bi, bw = _finite(b)
    return _encode(ai*bi, aw+bw, bool((a ^ b) >> 31))


LOG2E = bits(1.442695040888963407359924681001892137426645954152985934135449406931)
NEG_LN2_HI = bits(-0.693145751953125)
NEG_LN2_LO = bits(-1.428606765330187045e-06)
COEFFICIENTS = tuple(map(bits, (0.000198527617612853646278381,
    0.00139304355252534151077271, 0.00833336077630519866943359,
    0.0416664853692054748535156, 0.166666671633720397949219, 0.5)))
ONE = bits(1.0)


def approximate(encoded):
    """Same input/error domain as PL: nonpositive FP32, NaNs/positive rejected."""
    encoded = int(encoded); magnitude = encoded & 0x7fffffff
    if magnitude > 0x7f800000 or (not encoded >> 31 and magnitude):
        return 0x7fc00000, 1
    if not magnitude:
        return ONE, 0
    if magnitude >= bits(104.0):
        return 0, 0
    q = round(value(mul(encoded, LOG2E)))
    s = fma(bits(q), NEG_LN2_HI, encoded)
    s = fma(bits(q), NEG_LN2_LO, s)
    u = COEFFICIENTS[0]
    for coefficient in COEFFICIENTS[1:]:
        u = fma(u, s, coefficient)
    u = fma(ONE, fma(mul(s,s),u,s), ONE)
    # SLEEF scales with two normal powers of two; retain both FP32 boundaries.
    u = mul(u, (q//2+127) << 23)
    return mul(u, (q-q//2+127) << 23), 0


def probabilities(logits):
    """Explicit SLEEF trace adapter; the default RTL model uses the same exponential."""
    import numpy as np
    from tools.numerical import bf16_float
    from tools.softmax_contract import normalize_exponentials
    x = bf16_float(logits)
    with np.errstate(all='ignore'):
        shifted = np.float32(x-x.max(axis=-1,keepdims=True))
    exponentials = np.array([approximate(v)[0] for v in shifted.view(np.uint32).ravel()],
                            np.uint32).view(np.float32).reshape(x.shape)
    return normalize_exponentials(exponentials)
