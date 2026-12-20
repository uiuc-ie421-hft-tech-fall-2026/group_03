"""Validate QK arithmetic against archived independent CPU failure captures."""
import json
import unittest
from pathlib import Path
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.numerical import bf16_bits, bf16_float
from tools.qk_contract import qk_sum


class QKContractTest(unittest.TestCase):
    def test_captured_cpu_logits(self):
        directory = ROOT/'docs/results/attention-trace-2026-09-12'
        report = json.loads((directory/'results.json').read_text())
        for item in report['failures']:
            path = directory/'failures'/Path(item['file']).name
            self.assertEqual(sha256(path), item['sha256'])
            with np.load(path) as data:
                for head in range(20):
                    total, bad = qk_sum(data['q'][head,0], data['k'][head//4])
                    self.assertFalse(bad)
                    scores = bf16_bits(bf16_float(bf16_bits(total))*np.float32(128**-0.5))
                    np.testing.assert_array_equal(scores, data['cpu_logits'][head,0],
                                                  err_msg=f'{path.name} head {head}')


if __name__ == '__main__':
    unittest.main()
