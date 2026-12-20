"""Tests for race rejection and classification of mocked MMIO snapshots."""
import unittest

from tools.stage_sampling import StageSampler, classify_snapshot


class FakeReader:
    def metadata(self):
        return dict(device='/dev/uio-test', address='0xa4000000', size_bytes=65536,
                    firmware_magic='0x424e5431')

    def close(self):
        pass


class StageSamplingTest(unittest.TestCase):
    def test_categories_from_mocked_register_snapshots(self):
        self.assertEqual(classify_snapshot(0, 1, 6, 6, 1, 0), ('attention', 6))
        self.assertEqual(classify_snapshot(0, 1, 11, 11, 1, 0), ('projection', 11))
        self.assertEqual(classify_snapshot(1, 0, 0, 0, 0, 1), ('head', None))
        self.assertEqual(classify_snapshot(0, 0, 0, 0, 0, 0), ('idle', None))

    def test_inconsistent_busy_or_stage_snapshots_are_unknown(self):
        self.assertEqual(classify_snapshot(0, 1, 1, 1, 0, 0), ('unknown', None))
        self.assertEqual(classify_snapshot(0, 1, 1, 2, 1, 0), ('unknown', None))
        self.assertEqual(classify_snapshot(1, 1, 6, 6, 1, 1), ('unknown', None))

    def test_phase_report_uses_sample_counts_and_weighted_seconds(self):
        sampler = StageSampler(reader=FakeReader(), interval=0.001)
        sampler.phase = '32/0/prefill'
        sampler._count_sample(sampler.phase, 'projection', 11)
        sampler._add(sampler.phase, 'projection', 11, 0.002)
        report = sampler.report()
        phase = report['phases']['32/0/prefill']
        stage = phase['states']['stage_11']
        projection = phase['categories']['projection']
        self.assertEqual(phase['samples'], 1)
        self.assertEqual(stage['samples'], 1)
        self.assertAlmostEqual(stage['estimated_seconds'], 0.002)
        self.assertAlmostEqual(projection['estimated_seconds'], 0.002)
        self.assertEqual(stage['stage_name'], 'gate_projection')
        sampler.error_count = 1
        self.assertFalse(sampler.report()['passed'])


if __name__ == '__main__':
    unittest.main()
