"""Check exact finite FP32 FMA against the system's independent fused operation."""
import ctypes
import ctypes.util
import unittest
import numpy as np
from tools.sleef_exp_contract import bits, value, fma, approximate


class SleefExpContractTest(unittest.TestCase):
    def test_fused_rounding(self):
        native=ctypes.CDLL(ctypes.util.find_library('m')).fmaf
        native.argtypes=[ctypes.c_float]*3
        native.restype=ctypes.c_float
        rng=np.random.default_rng(20260912)
        triples=rng.integers(0,1 << 32,size=(10000,3),dtype=np.uint32)
        triples=triples[np.all((triples & 0x7f800000)!=0x7f800000,axis=1)]
        edge=[(0x3f800001,0x3f7ffffe,0xbf800000),
              (0x00800000,0x3f000000,0x80000001),
              (0x80000000,0x3f800000,0x80000000),
              (0x00000000,0x3f800000,0x80000000)]
        for a,b,c in [*edge,*triples.tolist()]:
            self.assertEqual(fma(a,b,c),bits(native(value(a),value(b),value(c))),
                             f'{a:08x} {b:08x} {c:08x}')

    def test_input_contract(self):
        for operand in (0,0x80000000):
            self.assertEqual(approximate(operand),(0x3f800000,0))
        for operand in (0xff800000,0xc2d00000):
            self.assertEqual(approximate(operand),(0,0))
        for operand in (1,0x3f800000,0x7f800000,0x7fc00000,0xffc00000):
            self.assertEqual(approximate(operand),(0x7fc00000,1))


if __name__=='__main__':
    unittest.main()
