"""Check benchmark accounting, including commands longer than a counter wrap."""
import unittest
from tools.generation_profile import metrics, prompt_ids


class GenerationProfileTest(unittest.TestCase):
    def test_prompt_lengths_and_boundaries(self):
        self.assertEqual(prompt_ids(8), [1502, 25, 22691, 0, 128009, 72803, 25, 220])
        self.assertEqual(len(prompt_ids(128)), 128)
        self.assertEqual(prompt_ids(128)[-6:], prompt_ids(8)[-6:])
        for bad in (0, 7, 4095):
            with self.assertRaises(ValueError):
                prompt_ids(bad)

    def test_wall_time_avoids_counter_wrap(self):
        result = metrics(dict(last_head_cycles=22500000, clock_hz=100000000,
                              seconds=60.225, tokens=1, first_token_seconds=60.224,
                              cycles_mod_2_32=1727532704), dict(tokens=8, seconds=8), 128)
        self.assertAlmostEqual(result['prefill_plus_overhead_seconds'], 60)
        self.assertAlmostEqual(result['prefill_plus_overhead_tokens_per_second'], 128/60)
        self.assertEqual(result['decode_tokens_per_second'], 1)

    def test_eos_and_invalid_prefill(self):
        prefill = dict(last_head_cycles=25, clock_hz=100, seconds=1,
                       tokens=1, first_token_seconds=1)
        self.assertIsNone(metrics(prefill, None, 8)['decode_tokens_per_second'])
        prefill['tokens'] = 2
        with self.assertRaises(ValueError):
            metrics(prefill, None, 8)


if __name__ == '__main__':
    unittest.main()
