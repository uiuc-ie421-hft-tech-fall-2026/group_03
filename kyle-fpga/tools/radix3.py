"""Five consecutive ternary weights per byte, padded to 128-bit row beats."""
import numpy as np


def row_bytes(columns):
    if columns <= 0:
        raise ValueError('Positive column count required')
    return ((columns + 79) // 80) * 16


def pack_codes(codes):
    codes=np.asarray(codes)
    if codes.ndim!=2 or codes.shape[0]==0 or codes.shape[1]==0 or codes.dtype!=np.uint8:
        raise ValueError('Expected nonempty uint8 matrix of codes 0,1,2')
    if np.any(codes>2):
        raise ValueError('Invalid ternary code')
    rows, columns=codes.shape
    padded=np.ones((rows, row_bytes(columns)*5), dtype=np.uint8)
    padded[:, :columns]=codes
    groups=padded.reshape(rows, -1, 5).astype(np.uint16)
    return np.sum(groups*np.array([1,3,9,27,81], dtype=np.uint16), axis=2).astype(np.uint8)


def unpack_codes(packed, columns):
    packed=np.asarray(packed)
    if packed.ndim!=2 or packed.dtype!=np.uint8 or packed.shape[1]!=row_bytes(columns):
        raise ValueError('Invalid packed row stride/type')
    if np.any(packed>242):
        raise ValueError('Invalid radix-3 byte')
    digits=np.stack([(packed//power)%3 for power in (1,3,9,27,81)], axis=-1)
    digits=digits.reshape(packed.shape[0], -1)
    if np.any(digits[:, columns:]!=1):
        raise ValueError('Nonzero padded weight')
    return digits[:, :columns]
