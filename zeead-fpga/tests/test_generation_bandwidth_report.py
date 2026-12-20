"""Check physical decode bandwidth accounting and its rejection boundaries."""
import copy
import unittest

from tools.generation_bandwidth_report import summarize


def completion(tokens, append_position, bandwidth=None):
    done = {
        'event': 'done', 'status': 258, 'reason': 2,
        'tokens': tokens, 'generated_count': tokens,
        'append_position': append_position,
        'processing_position': append_position - 1,
        'kv_prefix': append_position - 1,
        'clock_hz': 1000, 'cycles_mod_2_32': 1000, 'seconds': 2.0,
    }
    if bandwidth is not None:
        done['bandwidth'] = bandwidth
    return done


def port(index, read, write, backpressure=0, memory_wait=0, ar_stall=0):
    return {'port': index, 'read_beats': read, 'write_beats': write,
            'read_backpressure': backpressure, 'memory_wait': memory_wait,
            'ar_stall': ar_stall}


def profile_case(repeat=0, telemetry=True, context=8):
    bandwidth = {
        'scope': 'physical_hp_axi_128bit', 'clock_hz': 1000,
        'window_cycles': 1000, 'beat_bytes': 16,
        'counter_overflow': False, 'protocol_invalid': False,
        'ports': [port(0, 220, 2, 10, 20, 5), port(1, 10, 3),
                  port(2, 0, 0), port(3, 0, 0)],
    } if telemetry else None
    prompt = [1] * context
    prefill_tokens = [9]
    decode_tokens = [10, 11, 12]
    return {
        'context': context, 'repeat': repeat, 'prompt_ids': prompt,
        'prefill': {'output_ids': prefill_tokens,
                    'completion': completion(1, context + 1)},
        'decode': {'output_ids': decode_tokens,
                   'completion': completion(3, context + 4, bandwidth)},
    }


def layout():
    return {'abi_version': 2, 'aliases': {'lm_head.weight': 'lm_head'},
            'tensors': [
                {'name': 'layer.weight', 'format': 'ternary_radix3_5_rowmajor', 'bytes': 1000},
                {'name': 'lm_head', 'format': 'bf16_le', 'bytes': 200},
                {'name': 'kv_cache', 'format': 'bf16_le', 'bytes': 9000},
            ]}


class GenerationBandwidthReportTest(unittest.TestCase):
    def test_traffic_and_useful_weight_rates_have_separate_accounting(self):
        report = summarize({'passed': True, 'cases': [profile_case()]}, layout(), 10000)
        sample = report['cases'][0]
        self.assertEqual((sample['read_bytes'], sample['write_bytes'], sample['aggregate_bytes']),
                         (3680, 80, 3760))
        self.assertEqual(sample['aggregate_GB_per_hardware_second'], 3760 / 1e9)
        self.assertAlmostEqual(sample['aggregate_reference_utilization_percent'], 37.6)
        self.assertEqual(sample['ports'][0]['read_beat_fraction'], 0.22)
        self.assertEqual(sample['ports'][0]['write_beat_fraction'], 0.002)
        self.assertEqual(sample['ports'][0]['read_backpressure_fraction'], 0.01)
        self.assertEqual(sample['ports'][0]['memory_wait_fraction'], 0.02)
        self.assertEqual(sample['ports'][0]['ar_stall_fraction'], 0.005)
        # 1,000 projection bytes + 200 head bytes for each of three outputs; KV is excluded.
        self.assertEqual(sample['useful_weight_bytes'], 3600)
        self.assertEqual(sample['useful_weight_bytes_per_hardware_second'], 3600)
        self.assertEqual(sample['useful_weight_bytes_per_host_decode_second'], 1800)
        self.assertEqual(report['contexts'][0]['repeats'], 1)

    def test_missing_or_invalid_telemetry_is_rejected(self):
        with self.assertRaisesRegex(ValueError, 'Missing physical HP'):
            summarize({'passed': True, 'cases': [profile_case(telemetry=False)]}, layout())
        for key, value in (('counter_overflow', True), ('protocol_invalid', True)):
            bad = profile_case()
            bad['decode']['completion']['bandwidth'][key] = value
            with self.assertRaises(ValueError):
                summarize({'passed': True, 'cases': [bad]}, layout())
        bad = profile_case()
        bad['decode']['completion']['bandwidth']['ports'][0]['read_beats'] = 1001
        with self.assertRaisesRegex(ValueError, 'exceeds hardware window'):
            summarize({'passed': True, 'cases': [bad]}, layout())
        bad = profile_case()
        bad['decode']['completion']['bandwidth']['window_cycles'] = 999
        with self.assertRaisesRegex(ValueError, 'cycle counts disagree'):
            summarize({'passed': True, 'cases': [bad]}, layout())
        bad = profile_case()
        bad['decode']['completion']['bandwidth']['ports'][0]['read_backpressure'] = 980
        with self.assertRaisesRegex(ValueError, 'read-cycle counters'):
            summarize({'passed': True, 'cases': [bad]}, layout())
        bad = profile_case()
        bad['decode']['completion']['bandwidth']['ports'][0]['read_beats'] = 214
        with self.assertRaisesRegex(ValueError, 'below known'):
            summarize({'passed': True, 'cases': [bad]}, layout())

    def test_exact_history_and_input_limit_are_enforced(self):
        bad = profile_case()
        bad['decode']['completion']['generated_count'] = 2
        with self.assertRaisesRegex(ValueError, 'invariants'):
            summarize({'passed': True, 'cases': [bad]}, layout())
        with self.assertRaisesRegex(ValueError, 'contexts up to 32'):
            summarize({'passed': True, 'cases': [profile_case(context=33)]}, layout())


if __name__ == '__main__':
    unittest.main()
