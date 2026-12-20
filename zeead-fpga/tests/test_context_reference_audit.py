import copy
import json
from pathlib import Path
import unittest
from tools.context_reference_audit import histories

ROOT = Path(__file__).resolve().parents[1]


class ContextReferenceAuditTest(unittest.TestCase):
    def setUp(self):
        self.profile = json.loads((ROOT/'docs/results/context-power-2026-09-12/context-power-profile.json').read_text())

    def test_preserves_prompt_and_retained_token_boundary(self):
        result = histories(self.profile)
        self.assertEqual(list(result), [8, 32, 128])
        self.assertEqual(sum(len(t['output_ids']) for turns in result.values() for t in turns), 27)
        for length, turns in result.items():
            self.assertEqual(len(turns[0]['prompt_ids']), length)
            self.assertEqual(turns[1]['prompt_ids'], [])
            self.assertEqual(turns[0]['completion']['processing_position'], length)
            self.assertEqual(turns[1]['completion']['processing_position'], length+8)

    def test_rejects_tampered_repeats_and_cursors(self):
        bad = copy.deepcopy(self.profile)
        bad['cases'][1]['decode']['output_ids'][0] += 1
        with self.assertRaises(ValueError):
            histories(bad)
        bad = copy.deepcopy(self.profile)
        bad['cases'][0]['decode']['completion']['kv_prefix'] -= 1
        with self.assertRaises(ValueError):
            histories(bad)
        self.profile['passed'] = False
        with self.assertRaises(ValueError):
            histories(self.profile)


if __name__ == '__main__':
    unittest.main()
