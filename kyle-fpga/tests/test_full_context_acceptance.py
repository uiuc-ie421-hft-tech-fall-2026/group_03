"""Unit checks for physical acceptance result validation and timeout parsing."""
import unittest

from tools.chat import parse_irq_timeout_ms
from tools.full_context_acceptance import (
    validate_capacity_stop,
    validate_long_prefill,
    validate_short_completion,
)


def result(prompt_count, append, processed, reason, outputs=1):
    return dict(output_ids=[123] * outputs, completion=dict(
        status=258, reason=reason, tokens=outputs, generated_count=outputs,
        append_position=append, processing_position=processed, kv_prefix=processed))


class FullContextAcceptanceTests(unittest.TestCase):
    def test_cursor_validators_accept_expected_boundaries(self):
        validate_short_completion(result(8, 9, 8, 2), 8)
        validate_long_prefill(result(4094, 4095, 4094, 2), 4094)
        validate_capacity_stop(result(4094, 4096, 4095, 3))

    def test_cursor_validators_reject_wrong_capacity_and_prefill(self):
        with self.assertRaises(ValueError):
            validate_long_prefill(result(4094, 4096, 4095, 3), 4094)
        with self.assertRaises(ValueError):
            validate_capacity_stop(result(4094, 4095, 4094, 3))

    def test_timeout_argument_is_decimal_and_bounded(self):
        self.assertEqual(parse_irq_timeout_ms('28800000'), 28800000)
        for value in ('+1000', ' 1000', '999', '86400001', '1000x'):
            with self.assertRaises(ValueError, msg=value):
                parse_irq_timeout_ms(value)


if __name__ == '__main__':
    unittest.main()
