"""Independent CPU cases around pair and block boundaries."""
import unittest
from pathlib import Path
import numpy as np
import torch
from tools.numerical import bf16_bits,bf16_float
from tools.weighted_v_contract import weighted_sum

ROOT=Path(__file__).resolve().parents[1]


class WeightedVContractTest(unittest.TestCase):
    def test_captured_cpu_failure(self):
        with np.load(ROOT/'docs/results/context-kv-2026-09-12/weighted-v-case.npz') as case:
            for h in range(20):
                actual,error=weighted_sum(case['probabilities'][h,0],case['v'][h//4])
                self.assertFalse(error)
                np.testing.assert_array_equal(actual,case['cpu'][h,0])

    def test_cpu_pair_and_block_boundaries(self):
        torch.set_num_threads(1);torch.set_flush_denormal(False)
        self.assertEqual(torch.__version__,'2.8.0+cpu')
        for seed in range(3):
            rng=np.random.default_rng(89000+seed)
            for length in (1,2,3,15,16,17,127,128,129,255,256,257,511,512,513,769,1023,1024,1025,1536,2047,2048,2049,3072,4095,4096):
                p=torch.softmax(torch.from_numpy(rng.normal(size=(20,1,length)).astype(np.float32)*3),dim=-1).to(torch.bfloat16)
                v=bf16_bits(rng.normal(size=(5,length,128))*3)
                expected=(p@torch.from_numpy(bf16_float(np.repeat(v,4,axis=0))).to(torch.bfloat16)).view(torch.uint16).numpy()
                for h in (1,7,10,19):
                    with self.subTest(seed=seed,length=length,head=h):
                        actual,error=weighted_sum(p.view(torch.uint16).numpy()[h,0],v[h//4])
                        self.assertFalse(error)
                        np.testing.assert_array_equal(actual,expected[h,0])

    def test_nonfinite_is_reported(self):
        _,error=weighted_sum(np.array([0],dtype=np.uint16),np.full((1,128),0x7f80,dtype=np.uint16))
        self.assertTrue(error)
        with self.assertRaises(ValueError):
            weighted_sum(np.zeros(0,dtype=np.uint16),np.zeros((0,128),dtype=np.uint16))


if __name__=='__main__':unittest.main()
