"""Compare captured valid PL KV prefixes with a validated CPU layer trace."""
import argparse
import json
from pathlib import Path
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('capture',type=Path)
    parser.add_argument('--trace',type=Path,default=ROOT/'build/context_layer_trace')
    parser.add_argument('--output',type=Path,default=ROOT/'build/context_kv_comparison.json')
    args=parser.parse_args()
    capture=json.loads((args.capture/'capture.json').read_text())
    trace=json.loads((args.trace/'results.json').read_text())
    if not capture['replay_passed'] or not trace['passed'] or trace['final_hidden_mismatches']:
        raise ValueError('Unvalidated capture or CPU trace')
    for name,key in [('kv.bin','kv_sha256'),('hidden.bin','hidden_sha256'),('scratch.bin','scratch_sha256')]:
        if sha256(args.capture/name)!=capture[key]:
            raise ValueError('Capture file changed: '+name)
    if sha256(args.trace/'vectors.npz')!=trace['vectors_sha256']:
        raise ValueError('CPU vectors changed')
    if any(sha256(ROOT/name)!=digest for name,digest in trace['sources'].items()):
        raise ValueError('CPU trace source changed')
    tokens=[]
    for turn in capture['records']:
        tokens+=turn['prompt_ids']+turn['output_ids']
    tokens=tokens[:-1]
    physical=np.fromfile(args.capture/'kv.bin',dtype='<u2').reshape(capture['kv_shape'])
    if physical.shape!=(30,2,5,len(tokens),128):
        raise ValueError('Invalid physical KV shape')
    records=[]
    with np.load(args.trace/'vectors.npz') as cpu:
        if not np.array_equal(cpu['tokens'],tokens):
            raise ValueError('Capture and CPU histories differ')
        for layer in range(30):
            for kind,name in enumerate(('keys','values')):
                want,got=cpu[f'layer{layer}.{name}'],physical[layer,kind]
                different=np.argwhere(want!=got)
                positions=np.flatnonzero(np.any(want!=got,axis=(0,2)))
                records.append(dict(layer=layer,kind=name,elements=want.size,mismatches=len(different),
                    first_position=int(positions[0]) if len(positions) else None,
                    examples=[dict(head=int(h),position=int(p),element=int(e),cpu_bits=int(want[h,p,e]),pl_bits=int(got[h,p,e]))
                              for h,p,e in different[:8]]))
        scratch=np.fromfile(args.capture/'scratch.bin',dtype='<u2')
        # Decoder alternates PING/PONG; layer 29 output is PING, layer 28 is PONG.
        boundary=[]
        for layer,offset in ((28,0x42000),(29,0x40000)):
            want=cpu[f'layer{layer}.output'][-1]
            got=scratch[offset//2:offset//2+2560]
            boundary.append(dict(layer=layer,mismatches=int(np.count_nonzero(want!=got))))
    result=dict(all_kv_equal=all(r['mismatches']==0 for r in records),positions=len(tokens),records=records,
                retained_layer_outputs=boundary,capture_receipt_sha256=sha256(args.capture/'capture.json'),
                trace_receipt_sha256=sha256(args.trace/'results.json'),source_sha256=sha256(Path(__file__)),
                scope='Valid KV prefixes and retained last-layer outputs; identifies differences, not causality by itself')
    args.output.parent.mkdir(parents=True,exist_ok=True)
    args.output.write_text(json.dumps(result,indent=2)+'\n')
    for record in records:
        print({k:v for k,v in record.items() if k!='examples'})
    print('Retained outputs:',boundary)


if __name__=='__main__':
    main()
