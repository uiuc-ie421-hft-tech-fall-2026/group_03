import unittest
import numpy as np
import torch
from tools.model_spec import ROOT
from tools.softmax_contract import probabilities
from tools.numerical import bf16_bits, bf16_float


class SoftmaxContractTest(unittest.TestCase):
    def test_captured_cpu_rows(self):
        with np.load(ROOT/'docs/results/softmax-normalization-2026-09-12/softmax-case.npz') as data:
            for layer in (28, 3):
                np.testing.assert_array_equal(probabilities(data[f'layer{layer}_logits']),
                                              data[f'layer{layer}_probabilities'])

    def test_cpu_lane_and_context_boundaries(self):
        torch.set_num_threads(1)
        for seed in range(3):
            rng = np.random.default_rng(seed)
            for length in (1, 2, 15, 16, 17, 30, 31, 32, 33, 127, 128, 129, 134, 511, 512, 513, 4095, 4096):
                with self.subTest(seed=seed, length=length):
                    logits = bf16_bits(rng.normal(size=(4, length)))
                    expected = torch.softmax(torch.from_numpy(bf16_float(logits)), dim=-1).to(torch.bfloat16)
                    np.testing.assert_array_equal(probabilities(logits), expected.view(torch.uint16).numpy())


if __name__ == '__main__':
    unittest.main()
