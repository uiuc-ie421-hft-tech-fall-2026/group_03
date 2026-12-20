import copy
import unittest

from tools.control_clock import check_input_clock, validate_clock


class ControlClockTest(unittest.TestCase):
    def test_clock_units_and_report_precision(self):
        for hz,period in [(100000000,10),(125000000,8),(150000000,6.667),(200000000,5),(250000000,4)]:
            record=dict(nominal_hz=hz,input_period_ns=10,output_period_ns=period,
                        output_clock='clk_out1_system_clkgen_0')
            self.assertEqual(validate_clock(record,hz),record)

    def test_stale_or_wrong_clock_rejected(self):
        record=dict(nominal_hz=125000000,input_period_ns=10,output_period_ns=8,
                    output_clock='clk_out1_system_clkgen_0')
        for key,value in [('nominal_hz',100000000),('input_period_ns',10.3),
                          ('output_period_ns',10),('output_period_ns',float('nan')),
                          ('output_clock','clk_pl_0')]:
            bad=copy.deepcopy(record);bad[key]=value
            with self.subTest(key=key,value=value),self.assertRaises(ValueError):
                validate_clock(bad,125000000)
        for hz in (0,-1,True,125.0,2**32):
            with self.assertRaises(ValueError): validate_clock(record,hz)

    def test_physical_input_clock(self):
        line='  pl0_ref 1 1 0 99999999 0 0 50000 Y\n'
        self.assertEqual(check_input_clock(line),99999999)
        for bad in ('',line+line,line.replace('99999999','96968727'),
                    line.replace('99999999','125000000'),line.replace('Y','N')):
            with self.subTest(bad=bad),self.assertRaises(ValueError): check_input_clock(bad)


if __name__=='__main__': unittest.main()
