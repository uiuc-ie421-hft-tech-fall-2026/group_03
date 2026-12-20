import importlib.util
import unittest
from types import SimpleNamespace
import numpy as np
from tools.attention_reference import attention,rotate
from tools.numerical import bf16_bits,bf16_float,lane_sum


class AttentionTests(unittest.TestCase):
    def test_lane_reduction_schedule(self):
        # Cancellations distinguish the interleaved schedule from serial sum;
        # the 17-element row also exercises zero padding of the final group.
        row=np.zeros(17,dtype=np.float32)
        row[0]=2**24;row[1]=-2**24;row[16]=1
        self.assertEqual(float(lane_sum(row)),0)
        self.assertEqual(float(lane_sum(np.arange(19,dtype=np.float32))),171)
        with self.assertRaises(ValueError):lane_sum([])
        with self.assertRaises(ValueError):lane_sum([1],3)

    def test_causal_group_mapping(self):
        q=bf16_bits(np.ones((4,2,4)))
        k=bf16_bits(np.ones((2,3,4)))
        v=bf16_bits(np.array([[[1]*4,[3]*4,[99]*4],[[2]*4,[6]*4,[99]*4]]))
        result=attention(q,k,v,[0,1])
        np.testing.assert_array_equal(bf16_float(result['output']),
            np.array([[[1]*4,[2]*4]]*2+[[[2]*4,[4]*4]]*2))
        self.assertTrue(np.all(result['probabilities'][:,:,2]==0))

    @unittest.skipUnless(importlib.util.find_spec('torch'),'reference PyTorch not installed')
    def test_pinned_upstream_prefill_and_decode(self):
        import torch
        from tools.reference_oracle import definitions
        torch.set_num_threads(1)
        ns=definitions()
        rng=np.random.default_rng(8192)
        def tensor(bits):
            return torch.from_numpy(bits.copy()).view(torch.bfloat16).unsqueeze(0)
        for length in (1,5,17):
            q=bf16_bits(rng.normal(size=(4,length,128)))
            k=bf16_bits(rng.normal(size=(2,length,128)))
            v=bf16_bits(rng.normal(size=(2,length,128)))
            angles=rng.normal(size=(length,128)).astype(np.float32)
            cos,sin=bf16_bits(np.cos(angles)),bf16_bits(np.sin(angles))
            rq,rk=ns['apply_rotary_pos_emb'](tensor(q),tensor(k),tensor(cos),tensor(sin))
            q,k=rotate(q,cos,sin),rotate(k,cos,sin)
            np.testing.assert_array_equal(q,rq[0].view(torch.uint16).numpy())
            np.testing.assert_array_equal(k,rk[0].view(torch.uint16).numpy())
            for decode in (False,True):
                query=q[:,-1:] if decode else q
                positions=np.array([length-1]) if decode else np.arange(length)
                mask=np.where(np.arange(length)[None,:]<=positions[:,None],0,-3.3895313892515355e38)
                mask=torch.from_numpy(mask).to(torch.bfloat16)[None,None]
                expected,prob=ns['eager_attention_forward'](
                    SimpleNamespace(num_key_value_groups=2,training=False),
                    tensor(query),tensor(k),tensor(v),mask,128**-0.5)
                got=attention(query,k,v,positions)
                np.testing.assert_array_equal(got['probabilities'],prob[0].view(torch.uint16).numpy())
                np.testing.assert_array_equal(got['output'].transpose(1,0,2),
                                              expected[0].view(torch.uint16).numpy())

    @unittest.skipUnless(importlib.util.find_spec('torch'),'reference PyTorch not installed')
    def test_decode_probabilities_long_and_partial_rows(self):
        import torch
        from tools.reference_oracle import definitions
        torch.set_num_threads(1)
        ns=definitions();rng=np.random.default_rng(409620)
        def tensor(bits):return torch.from_numpy(bits.copy()).view(torch.bfloat16)[None]
        for length in (128,512,4096,17,127,511,513,4095):
            q=bf16_bits(rng.normal(size=(20,1,128)))
            k=bf16_bits(rng.normal(size=(5,length,128)))
            v=bf16_bits(rng.normal(size=(5,length,128)))
            _,prob=ns['eager_attention_forward'](
                SimpleNamespace(num_key_value_groups=4,training=False),
                tensor(q),tensor(k),tensor(v),None,128**-0.5)
            got=attention(q,k,v,[length-1])
            # Weighted-V long-context equivalence is tracked separately by
            # audit_attention_decode and is not asserted by this test.
            np.testing.assert_array_equal(got['probabilities'],prob[0].view(torch.uint16).numpy())


if __name__=='__main__':
    unittest.main()
