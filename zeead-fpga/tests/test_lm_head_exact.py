"""Check exact limb reconstruction independently of the checkpoint audit."""
import unittest

import numpy as np

from tools.lm_head_audit import exact_dot
from tools.lm_head_full_audit import exact_rows
from tools.numerical import bf16_bits


class ExactRowsTest(unittest.TestCase):
    def test_signed_rows_and_limb_boundaries(self):
        rng = np.random.default_rng(128256)
        for length in [8,40,2560]:
            x = bf16_bits(np.ldexp(rng.uniform(-1,1,length).astype(np.float32),
                                  rng.integers(-12,13,length)))
            w = bf16_bits(np.ldexp(rng.uniform(-1,1,(6,length)).astype(np.float32),
                                  rng.integers(-12,13,(6,length))))
            actual,_ = exact_rows(x,w)
            np.testing.assert_array_equal(actual,[exact_dot(x,row)[0] for row in w])

    def test_cancellation_and_zero(self):
        x = np.full(8,0x3f80,dtype=np.uint16)
        w = np.array([[0x3f80,0xbf80,0x4000,0xc000,0x4f80,0xcf80,0x3f00,0xbf00],
                      [0]*8],dtype=np.uint16)
        actual,_ = exact_rows(x,w)
        np.testing.assert_array_equal(actual,[0,0])
        np.testing.assert_array_equal(exact_rows(np.zeros_like(x),w)[0],[0,0])

    def test_reject_unsafe_range(self):
        x = np.array([1,0x7f7f],dtype=np.uint16)
        with self.assertRaises(ValueError):
            exact_rows(x,x[None,:])


if __name__ == '__main__':
    unittest.main()
