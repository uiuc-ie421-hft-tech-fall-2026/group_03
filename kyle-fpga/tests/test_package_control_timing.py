import unittest

from tools.package_control import validate_timing


def report(wns='-0.208', whs='0.010', wpws='1.000', unconstrained=0):
    return f'''check_timing report
1. checking unconstrained_internal_endpoints ({unconstrained})

| Design Timing Summary
|
    WNS(ns)      TNS(ns)  TNS Failing Endpoints  TNS Total Endpoints      WHS(ns)      THS(ns)  THS Failing Endpoints  THS Total Endpoints     WPWS(ns)     TPWS(ns)  TPWS Failing Endpoints  TPWS Total Endpoints
    -------      -------  ---------------------  -------------------      -------      -------  ---------------------  -------------------     --------     --------  ----------------------  --------------------
     {wns}     -146.796                   1977               328022        {whs}        0.000                      0               328022        {wpws}        0.000                       0                  83803

| Clock Summary
'''


class PackageControlTimingTests(unittest.TestCase):
    def test_default_remains_strict(self):
        with self.assertRaisesRegex(ValueError, 'exceeds allowed negative margin'):
            validate_timing(report(), 5.0)

    def test_explicit_bounded_setup_exception_is_recorded(self):
        status = validate_timing(report(), 5.0, 0.25)
        self.assertEqual(status['status'], 'setup_exception')
        self.assertTrue(status['board_validation_required'])
        self.assertEqual(status['wns'], -0.208)
        self.assertEqual(status['whs'], 0.010)
        self.assertEqual(status['wpws'], 1.0)
        self.assertEqual(status['allowed_negative_setup_ns'], 0.25)

    def test_closed_setup_has_no_board_exception(self):
        status = validate_timing(report(wns='0.001'), 5.0)
        self.assertEqual(status['status'], 'closed')
        self.assertFalse(status['board_validation_required'])

    def test_excessive_margin_and_cap_are_rejected(self):
        with self.assertRaisesRegex(ValueError, 'exceeds allowed negative margin'):
            validate_timing(report(wns='-0.251'), 5.0, 0.25)
        with self.assertRaisesRegex(ValueError, '5% clock-period cap'):
            validate_timing(report(), 5.0, 0.251)

    def test_hold_and_pulse_width_must_be_nonnegative(self):
        with self.assertRaisesRegex(ValueError, 'negative hold slack'):
            validate_timing(report(whs='-0.001'), 5.0, 0.25)
        with self.assertRaisesRegex(ValueError, 'negative pulse-width slack'):
            validate_timing(report(wpws='-0.001'), 5.0, 0.25)

    def test_unconstrained_endpoints_are_rejected(self):
        with self.assertRaisesRegex(ValueError, 'unconstrained internal'):
            validate_timing(report(unconstrained=1), 5.0, 0.25)

    def test_nonfinite_metrics_and_allowance_are_rejected(self):
        with self.assertRaisesRegex(ValueError, 'Non-finite WNS'):
            validate_timing(report(wns='NaN'), 5.0, 0.25)
        with self.assertRaisesRegex(ValueError, 'finite and nonnegative'):
            validate_timing(report(), 5.0, float('inf'))


if __name__ == '__main__':
    unittest.main()
