"""Validate counter units and reject results unsuitable for performance claims."""
import unittest
import copy
from tools.attention_profile import summarize,compare


class AttentionProfileTest(unittest.TestCase):
    def result(self):
        return dict(passed=True,boot_id='test-only',clock_hz=100000000,records=[
            dict(fixture='fixture.bin',tokens=1,position=0,in_place=False,errors=0,
                 cycles=1000,read_beats=48,write_beats=16,read_wait=100)])

    def test_units(self):
        row=summarize(self.result())['records'][0]
        self.assertAlmostEqual(row['accelerator_seconds'],.00001)
        self.assertEqual(row['read_bytes'],768)
        self.assertEqual(row['write_bytes'],256)
        self.assertAlmostEqual(row['read_MB_per_second'],76.8)
        self.assertAlmostEqual(row['read_transfer_cycle_fraction'],.048)
        self.assertAlmostEqual(row['outstanding_without_rvalid_cycle_fraction'],.1)

    def test_expected_error_cases_excluded(self):
        result=self.result()
        result['records'].append(dict(fixture='nonfinite.bin',errors=4))
        report=summarize(result)
        self.assertEqual(report['excluded_error_fixtures'],['nonfinite.bin'])
        self.assertEqual(len(report['records']),1)

    def test_incomplete_or_inconsistent_results_rejected(self):
        result=self.result();result['passed']=False
        with self.assertRaises(ValueError):summarize(result)
        for field,value in [('cycles',0),('read_beats',47),('read_wait',1001),('position',1)]:
            result=self.result();result['records'][0][field]=value
            with self.subTest(field=field),self.assertRaises(ValueError):summarize(result)

    def matched(self):
        old=self.result()
        old.update(fixture_manifest_sha256='a'*64,reference_sha256='b'*64)
        return old,copy.deepcopy(old)

    def test_comparison_uses_seconds_when_clock_changes(self):
        old,new=self.matched()
        new['records'][0]['cycles']=500
        new['clock_hz']=25000000
        row=compare(old,new)['records'][0]
        self.assertAlmostEqual(row['speed_ratio'],.5)
        self.assertAlmostEqual(row['latency_reduction_fraction'],-1)

    def test_comparison_rejects_different_or_unbound_workloads(self):
        for field,value in [('fixture_manifest_sha256','c'*64),('reference_sha256',None)]:
            old,new=self.matched();new[field]=value
            with self.subTest(field=field),self.assertRaises(ValueError):compare(old,new)
        old,new=self.matched();del old['fixture_manifest_sha256'];del new['fixture_manifest_sha256']
        with self.assertRaises(ValueError):compare(old,new)
        old,new=self.matched();new['records'][0]['in_place']=True
        with self.assertRaises(ValueError):compare(old,new)

    def test_comparison_rejects_duplicates_and_changed_error_outcomes(self):
        old,new=self.matched()
        old['records']*=2;new['records']*=2
        with self.assertRaises(ValueError):compare(old,new)
        old,new=self.matched()
        other=dict(old['records'][0],fixture='second.bin')
        old['records'].append(other)
        new['records']=[other,new['records'][0]]
        with self.assertRaises(ValueError):compare(old,new)
        old,new=self.matched()
        old['records'].append(dict(fixture='bad.bin',errors=4))
        new['records'].append(dict(fixture='bad.bin',errors=2))
        with self.assertRaises(ValueError):compare(old,new)


if __name__=='__main__':unittest.main()
