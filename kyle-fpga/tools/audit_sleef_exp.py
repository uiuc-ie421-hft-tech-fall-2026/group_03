"""Verify a host exponential candidate against the pinned CPU SLEEF export."""
import argparse
import ctypes
import json
from pathlib import Path
import subprocess
import numpy as np
import torch
from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.numerical import bf16_float
from tools.sleef_exp_contract import approximate
from tools.softmax_contract import normalize_exponentials


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT/'build/sleef_exp_audit')
    args = parser.parse_args()
    if torch.__version__ != '2.8.0+cpu' or torch.backends.cpu.get_cpu_capability() != 'AVX512':
        raise ValueError('Pinned PyTorch CPU and AVX512 host required')
    torch.set_flush_denormal(False)
    directory = Path(torch.__file__).parent/'lib'
    args.output.mkdir(parents=True, exist_ok=True)
    library = args.output/'sleef_probe.so'
    source = ROOT/'tools/sleef_exp_probe.c'
    subprocess.run(['cc','-shared','-fPIC','-O2','-mavx512f','-o',str(library),str(source),
                    '-L'+str(directory),'-Wl,-rpath,'+str(directory),'-ltorch_cpu'],check=True)
    native = ctypes.CDLL(str(library.resolve()))
    pointer = ctypes.POINTER(ctypes.c_float)
    native.probe_exp.argtypes = [pointer,pointer,ctypes.c_int]
    rng = np.random.default_rng(20260912)
    uniform = rng.uniform(-104,0,20000).astype(np.float32).view(np.uint32)
    arbitrary = rng.integers(0,0x7f800000,20000,dtype=np.uint32) | np.uint32(0x80000000)
    bf16 = np.arange(0x8000,0xff80,dtype=np.uint32) << 16
    boundaries = (-np.arange(151)*np.log(2.)).astype(np.float32).view(np.uint32)
    nearby = np.concatenate([np.clip(boundaries.astype(np.int64)+offset,0,0xffffffff).astype(np.uint32)
                             for offset in range(-4,5)])
    special = np.array([0,0x80000000,0x80000001,0xff800000,0xc2d00000,0xc2cfffff,0xc2d00001],np.uint32)
    arrays = [uniform,arbitrary,bf16,nearby,special]
    fixtures = ROOT/'docs/results/attention-trace-2026-09-12'
    report = json.loads((fixtures/'results.json').read_text())
    captures=[]
    for item in report['failures']:
        path = fixtures/'failures'/Path(item['file']).name
        if sha256(path)!=item['sha256']:
            raise ValueError('Fixture provenance changed')
        with np.load(path) as data:
            logits = bf16_float(data['cpu_logits'])
            shifted = np.float32(logits-logits.max(-1,keepdims=True))
            arrays.append(shifted.view(np.uint32).ravel())
            captures.append((shifted,data['cpu_probabilities'].copy(),path.name))
    inputs = np.unique(np.concatenate(arrays))
    valid = np.array([approximate(x)[1]==0 for x in inputs])
    inputs = inputs[valid]
    expected = np.empty(len(inputs),np.float32)
    native.probe_exp(inputs.ctypes.data_as(pointer),expected.ctypes.data_as(pointer),len(inputs))
    outputs = np.array([approximate(x)[0] for x in inputs],np.uint32)
    different = np.flatnonzero(outputs!=expected.view(np.uint32))
    table = dict(zip(map(int,inputs),map(int,outputs)))
    probability_records=[]
    for shifted,expected_probs,name in captures:
        exps=np.array([table[int(x)] for x in shifted.view(np.uint32).ravel()],np.uint32).view(np.float32).reshape(shifted.shape)
        count=int(np.count_nonzero(normalize_exponentials(exps)!=expected_probs))
        probability_records.append(dict(fixture=name,mismatches=count))
    np.savez(args.output/'vectors.npz',inputs=inputs,expected=expected.view(np.uint32),outputs=outputs)
    source_names=['tools/sleef_exp_contract.py','tools/sleef_exp_probe.c','tools/audit_sleef_exp.py',
                  'tools/softmax_contract.py','tools/numerical.py']
    result=dict(passed=not len(different) and not any(x['mismatches'] for x in probability_records),
                inputs=len(inputs),exp_mismatches=len(different),probabilities=probability_records,
                sources={p:sha256(ROOT/p) for p in source_names},torch_version=torch.__version__,
                torch_library_sha256=sha256(directory/'libtorch_cpu.so'),
                fixture_report_sha256=sha256(fixtures/'results.json'),
                vectors_sha256=sha256(args.output/'vectors.npz'),
                first_mismatches=[dict(input=f'{inputs[i]:08x}',got=f'{outputs[i]:08x}',
                                      expected=f'{expected.view(np.uint32)[i]:08x}') for i in different[:10]],
                scope='Host candidate vs pinned native SLEEF; not RTL or physical acceptance')
    (args.output/'results.json').write_text(json.dumps(result,indent=2)+'\n')
    print(json.dumps(result,indent=2))
    if not result['passed']:
        raise SystemExit('SLEEF candidate mismatch')


if __name__=='__main__':
    main()
