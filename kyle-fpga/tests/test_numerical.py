import importlib.util
import unittest
import numpy as np
from tools.numerical import activation_quant,bf16,bf16_bits,bf16_float,relu2,rms_norm,shared_exponent


class NumericalTests(unittest.TestCase):
    def test_bf16_boundaries(self):
        raw=np.array([0,0x80000000,1,0x007fffff,0x00800000,0x3f808000,0x3f818000,
                      0x7f7fffff,0x7f800000,0xff800000,0x7fc00001],dtype=np.uint32)
        expected=[0,0x8000,0,0x80,0x80,0x3f80,0x3f82,0x7f80,0x7f80,0xff80,0x7fc0]
        np.testing.assert_array_equal(bf16_bits(raw.view(np.float32)),expected)

    def test_quantization_ties_and_floor(self):
        a=np.array([.5,1.5,2.5,3.5,-.5,-1.5,-2.5,-3.5,127],dtype=np.float32)
        q,scale,_=activation_quant(a)
        self.assertEqual(scale,1)
        np.testing.assert_array_equal(q,[0,2,2,4,0,-2,-2,-4,127])
        q,_,dequant=activation_quant(np.array([1e-8,-1e-8,0],dtype=np.float32))
        np.testing.assert_array_equal(q,[0,0,0])
        coeff,shift=shared_exponent(dequant)
        np.testing.assert_array_equal(coeff,[0,0,0]); self.assertEqual(shift,0)
        with self.assertRaises(ValueError): activation_quant([np.inf,0])
        with self.assertRaises(ValueError): shared_exponent(bf16([1,2**-9]))

    def test_shared_exponent_across_bf16_scales(self):
        q=np.arange(-128,128,dtype=np.float32)
        for exponent in range(110,255):
            for fraction in range(128):
                maximum=bf16_float(np.uint16(exponent*128+fraction))
                scale=(np.float32(1)/np.maximum(maximum,np.float32(1e-5)))*np.float32(127)
                with np.errstate(over='ignore'): values=bf16(q/scale)
                finite=values[np.isfinite(values)]
                coeff,shift=shared_exponent(finite)
                np.testing.assert_array_equal(np.ldexp(coeff.astype(np.float32),shift),finite)

    @unittest.skipUnless(importlib.util.find_spec('torch'),'Install reference requirements for the PyTorch oracle')
    def test_pinned_activation_oracle(self):
        import torch
        from tools.reference_oracle import definitions
        ns=definitions()
        rng=np.random.default_rng(127)
        for exponent in [-20,-3,0,3,20]:
            a=bf16(np.ldexp(rng.normal(size=2560).astype(np.float32),exponent))
            reference=ns['ActQuant'].apply(torch.from_numpy(a).to(torch.bfloat16)).float().numpy()
            _,_,actual=activation_quant(a)
            np.testing.assert_array_equal(bf16_bits(actual),bf16_bits(reference))

    def test_rsqrt_is_square_root_then_reciprocal(self):
        # BitNetRMSNorm's torch.rsqrt is not a correctly rounded reciprocal
        # square root; hardware must reproduce the two-operation sequence.
        rng=np.random.default_rng(5)
        bits=rng.integers(1,0x7f800000,size=200000,dtype=np.uint32)
        value=bits.view(np.float32)
        contract=(np.float32(1)/np.sqrt(value)).astype(np.float32)
        exact=(1.0/np.sqrt(value.astype(np.float64))).astype(np.float32)
        self.assertGreater(np.count_nonzero(contract.view(np.uint32)!=exact.view(np.uint32)),0)
        if importlib.util.find_spec('torch'):
            import torch
            actual=torch.rsqrt(torch.from_numpy(value.copy())).numpy()
            np.testing.assert_array_equal(actual.view(np.uint32),contract.view(np.uint32))

    def test_rms_norm_rejects_mismatched_weight(self):
        with self.assertRaises(ValueError):
            rms_norm(np.zeros(4,dtype=np.uint16),np.zeros(5,dtype=np.uint16))

    def test_relu2_boundaries(self):
        x=np.array([0,0x8000,0x3f80,0xbf80,0x4040,0x0001,0x7f7f,0x0080],dtype=np.uint16)
        with np.errstate(over='ignore'):
            expected=bf16_bits(np.maximum(bf16_float(x),np.float32(0))**2)
        np.testing.assert_array_equal(relu2(x),expected)
        np.testing.assert_array_equal(relu2(x)[:2],[0,0])

    @unittest.skipUnless(importlib.util.find_spec('torch'),'Install reference requirements for the PyTorch oracle')
    def test_pinned_normalization_and_activation_oracle(self):
        import torch
        from tools.reference_oracle import definitions
        ns=definitions()
        rng=np.random.default_rng(2560)
        for columns in [2560,6912]:
            module=ns['BitNetRMSNorm'](columns,eps=1e-5)
            for exponent in [-14,-3,0,7]:
                x=bf16_bits(np.ldexp(rng.normal(size=(3,columns)).astype(np.float32),exponent))
                w=bf16_bits(rng.normal(size=columns).astype(np.float32))
                module.weight=torch.nn.Parameter(torch.from_numpy(w).view(torch.bfloat16),requires_grad=False)
                with torch.inference_mode():
                    reference=module(torch.from_numpy(x).view(torch.bfloat16)).view(torch.uint16).numpy()
                np.testing.assert_array_equal(rms_norm(x,w),reference)
        activation=ns['ACT2FN']['relu2']
        x=np.arange(65536,dtype=np.uint16)
        finite=x[(x&0x7f80)!=0x7f80]
        with torch.inference_mode():
            reference=activation(torch.from_numpy(finite).view(torch.bfloat16)).view(torch.uint16).numpy()
        np.testing.assert_array_equal(relu2(finite),reference)


if __name__=='__main__':
    unittest.main()
