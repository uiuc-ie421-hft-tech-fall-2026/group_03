"""Reject unmatched workloads and check rate/energy units independently."""
import copy
import unittest

from tools.context_performance_compare import compare


def fixture():
    def command(incoming, outputs, seconds):
        return dict(output_ids=outputs, completion=dict(status=258, reason=2,
            tokens=len(outputs), generated_count=len(outputs), append_position=incoming+len(outputs),
            processing_position=incoming+len(outputs)-1, kv_prefix=incoming+len(outputs)-1,
            seconds=seconds, first_token_seconds=seconds-.1, clock_hz=100000000,
            last_head_cycles=50000000, stop_requested=False))
    return dict(passed=True, boot_id='test', power_errors=[],
        power_scope='INA260 VCC_SOM: combined SOM PS/PL/DDR, not isolated PL or wall power',
        cases=[dict(context=8, repeat=0, prompt_ids=list(range(8)),
                    prefill=command(8,[20],4), decode=command(9,[21,22],2))],
        power_samples=[dict(monotonic_seconds=i, phase=f'8/0/{phase}', watts=2)
                       for i,phase in enumerate(['prefill','prefill','decode','decode'])])


class ContextPerformanceCompareTest(unittest.TestCase):
    def test_units_and_clock_change(self):
        baseline=fixture(); candidate=copy.deepcopy(baseline)
        for phase in ('prefill','decode'):
            done=candidate['cases'][0][phase]['completion']
            done['clock_hz']*=2
            done['seconds']/=2
            done['first_token_seconds']/=2
        for sample in candidate['power_samples']:
            sample['watts']*=2
        row=compare([baseline],[candidate])['rows'][0]
        self.assertEqual(row['baseline']['metrics']['decode_tokens_per_second']['mean'],1)
        self.assertEqual(row['baseline']['metrics']['prefill_som_joules_estimate']['mean'],8)
        self.assertEqual(row['baseline']['metrics']['decode_som_joules_per_token_estimate']['mean'],2)
        self.assertEqual(row['improvement_ratios']['decode_tokens_per_second'],2)
        self.assertEqual(row['improvement_ratios']['head_seconds'],2)
        self.assertEqual(row['improvement_ratios']['decode_som_joules_per_token_estimate'],1)

    def test_changed_output_and_prompt_rejected(self):
        for key in ('output','prompt'):
            baseline=fixture(); candidate=copy.deepcopy(baseline)
            if key=='output': candidate['cases'][0]['decode']['output_ids'][0]+=1
            else: candidate['cases'][0]['prompt_ids'][0]+=1
            with self.assertRaises(ValueError): compare([baseline],[candidate])

    def test_bad_measurements_rejected(self):
        for mutation in ('zero','nan','stopped','power_error','timestamp','missing_power','duplicate'):
            baseline=fixture(); candidate=copy.deepcopy(baseline)
            done=candidate['cases'][0]['decode']['completion']
            if mutation=='zero': done['seconds']=0
            elif mutation=='nan': done['seconds']=float('nan')
            elif mutation=='stopped': done['stop_requested']=True
            elif mutation=='power_error': candidate['power_errors']=['read failed']
            elif mutation=='timestamp': candidate['power_samples'][1]['monotonic_seconds']=0
            elif mutation=='missing_power': candidate['power_samples'].pop()
            else: candidate['cases'].append(copy.deepcopy(candidate['cases'][0]))
            with self.subTest(mutation=mutation), self.assertRaises(ValueError): compare([baseline],[candidate])


if __name__=='__main__': unittest.main()
