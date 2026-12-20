"""Verify the pinned CPU sum order before replacing serial FPGA RMSNorm sum."""
import json
from pathlib import Path

import numpy as np
import torch

from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint
from tools.model_spec import ROOT
from tools.numerical import bf16, bf16_bits, bf16_float, cascade_sum, serial_sum




def serial_norm(x_bits, weight_bits):
    """Historical deployed arithmetic, retained to quantify the correction."""
    x, weight = bf16_float(x_bits), bf16_float(weight_bits)
    variance = np.float32(serial_sum(x*x) / np.float32(len(x)))
    inverse = np.float32(1) / np.sqrt(np.float32(variance + np.float32(1e-5)))
    return bf16_bits(bf16(x*inverse)*weight)


def cascade_norm(x_bits, weight_bits):
    x, weight = bf16_float(x_bits), bf16_float(weight_bits)
    total = cascade_sum(x*x)
    variance = np.float32(total / np.float32(len(x)))
    inverse = np.float32(1) / np.sqrt(np.float32(variance + np.float32(1e-5)))
    return bf16_bits(bf16(x*inverse)*weight)


def main():
    torch.set_num_threads(1)
    torch.set_flush_denormal(False)
    if torch.__version__ != '2.8.0+cpu':
        raise ValueError('Use the pinned CPU reference environment')
    out = ROOT / 'build/rms_reduction_audit'
    out.mkdir(parents=True, exist_ok=True)
    (out / 'results.json').unlink(missing_ok=True)
    checkpoint = Checkpoint(ROOT / '.cache/model/model.safetensors')
    cases = []
    def check(name, xb, wb):
        x = torch.from_numpy(bf16_float(xb).copy())
        weight = torch.from_numpy(np.array(wb, dtype=np.uint16)).view(torch.bfloat16)
        sq = x*x
        total = sq.sum().numpy()
        predicted = cascade_sum(sq.numpy())
        reference = (weight*(x*torch.rsqrt(sq.mean()+1e-5)).to(torch.bfloat16)).view(torch.uint16).numpy()
        candidate = cascade_norm(xb, wb)
        record = dict(name=name, length=len(xb), sum_match=bool(total.view(np.uint32)==predicted.view(np.uint32)),
                      candidate_mismatches=int(np.count_nonzero(candidate != reference)),
                      serial_mismatches=int(np.count_nonzero(serial_norm(xb, wb) != reference)))
        cases.append(record)
    with np.load(ROOT / 'build/reference/full_model/model_vectors.npz') as full:
        for layer in range(30):
            incoming = full['embeddings'] if layer == 0 else full[f'layer{layer-1}.streamed'][0]
            weight = checkpoint.raw(f'model.layers.{layer}.input_layernorm.weight')
            for pos, row in enumerate(incoming):
                check(f'layer{layer}.input_norm.token{pos}', row, weight)
        for pos, row in enumerate(full['layer29.streamed'][0]):
            check(f'final_norm.token{pos}', row, checkpoint.raw('model.norm.weight'))
    for layer, directory in [(0, 'layer0_norm'), (17, 'layer17_probe')]:
        with np.load(ROOT / f'build/reference/{directory}/layer_vectors.npz') as trace:
            for norm in ['input_layernorm', 'self_attn.attn_sub_norm', 'post_attention_layernorm', 'mlp.ffn_sub_norm']:
                for pos, row in enumerate(trace[norm+'.input'][0]):
                    check(f'layer{layer}.{norm}.token{pos}', row, checkpoint.raw(f'model.layers.{layer}.{norm}.weight'))
    rng = np.random.default_rng(17260)
    for length in [8,16,24,32,40,128,640,2560,6912]:
        for trial in range(12):
            x = bf16_bits(np.ldexp(rng.uniform(-1,1,length).astype(np.float32), rng.integers(-20,20,length)))
            weight = bf16_bits(rng.uniform(-2,2,length).astype(np.float32))
            check(f'synthetic.{length}.{trial}', x, weight)
    passed = all(c['sum_match'] and not c['candidate_mismatches'] for c in cases)
    record = dict(passed=passed, cases=cases, sum_failures=sum(not c['sum_match'] for c in cases),
                  candidate_mismatches=sum(c['candidate_mismatches'] for c in cases),
                  serial_mismatches=sum(c['serial_mismatches'] for c in cases),
                  sources={p:sha256(ROOT/p) for p in ['tools/rms_reduction_audit.py', 'tools/numerical.py']},
                  upstream_url='https://github.com/pytorch/pytorch/blob/v2.8.0/aten/src/ATen/native/cpu/SumKernel.cpp',
                  scope='Host reduction validation; RTL and deployment require separate evidence')
    (out / 'results.json').write_text(json.dumps(record, indent=2)+'\n')
    print(json.dumps({k:v for k,v in record.items() if k not in ['cases','sources']}, indent=2))
    if not passed:
        raise SystemExit('Candidate reduction does not yet match CPU')


if __name__ == '__main__':
    main()
