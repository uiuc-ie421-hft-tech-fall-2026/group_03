import unittest
from tools.chat import interaction_stats


class InteractionStatisticsTests(unittest.TestCase):
    def record(self, count, first, total):
        return dict(output_ids=list(range(count)), completion=dict(
            first_token_seconds=first, seconds=total, append_position=20+count))

    def test_decode_excludes_prefill_and_first_token(self):
        result = interaction_stats(self.record(5, 10, 12))
        self.assertEqual(result['decode_tokens_per_second'], 2)
        self.assertEqual(result['generation_seconds'], 12)
        self.assertEqual(result['context_tokens'], 25)

    def test_single_token_has_no_decode_measurement(self):
        self.assertIsNone(interaction_stats(self.record(1, 10, 10))['decode_tokens_per_second'])
