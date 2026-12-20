import itertools
import unittest
import numpy as np
from tools.radix3 import pack_codes, unpack_codes, row_bytes
from tools.radix3_model import candidate_layout
from tools.model_spec import layout


class Radix3Tests(unittest.TestCase):
    def test_all_encodings_independent_scalar(self):
        codes=np.array(list(itertools.product(range(3), repeat=5)), np.uint8)
        packed=pack_codes(codes)
        for row, digits in enumerate(codes):
            self.assertEqual(int(packed[row,0]),sum(int(x)*3**i for i,x in enumerate(digits)))
        np.testing.assert_array_equal(unpack_codes(packed,5),codes)
        self.assertTrue(np.all(packed[:,1:]==121))

    def test_model_dimensions_and_row_tail(self):
        rng=np.random.default_rng(513)
        for columns in [1,4,5,79,80,81,640,2560,6912]:
            codes=rng.integers(0,3,(8,columns),dtype=np.uint8)
            packed=pack_codes(codes)
            self.assertEqual(packed.shape,(8, row_bytes(columns)))
            np.testing.assert_array_equal(unpack_codes(packed,columns),codes)

    def test_invalid_bytes_and_padding(self):
        for byte in range(243,256):
            packed=np.full((1,16),121,np.uint8);packed[0,0]=byte
            with self.assertRaises(ValueError): unpack_codes(packed,80)
        packed=pack_codes(np.ones((1,1),np.uint8));packed[0,-1]=0
        with self.assertRaisesRegex(ValueError,'padding|padded'): unpack_codes(packed,1)
        with self.assertRaises(ValueError): pack_codes(np.array([[3]],np.uint8))

    def test_layout_fits_and_bf16_unchanged(self):
        old,new=layout(abi_version=1),candidate_layout()
        self.assertLess(new['model_bytes'],old['model_bytes'])
        self.assertEqual(new['abi_version'],2)
        self.assertLessEqual(new['used_bytes'],new['region_bytes']-4096)
        for a,b in zip(old['tensors'],new['tensors']):
            self.assertEqual(b['offset']%4096,0)
            if a['format']=='bf16_le': self.assertEqual(a['bytes'],b['bytes'])
            else: self.assertEqual(b['bytes'],b['shape'][0]*row_bytes(b['shape'][1]))


if __name__=='__main__': unittest.main()
