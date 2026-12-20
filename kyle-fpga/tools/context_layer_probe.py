"""Prepare and compare isolated PL layer sequences from a validated CPU trace."""
import argparse
import json
from pathlib import Path
import struct
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT

STRIDE = 0x26000 + 5120


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command',choices=['prepare','compare'])
    parser.add_argument('--trace',type=Path,default=ROOT/'build/context_layer_trace')
    parser.add_argument('--directory',type=Path,default=ROOT/'build/context_layer_probes')
    parser.add_argument('--layers',type=int,nargs='+',default=list(range(9)))
    parser.add_argument('--positions',type=int,default=16)
    args=parser.parse_args()
    trace=json.loads((args.trace/'results.json').read_text())
    if not trace['passed'] or sha256(args.trace/'vectors.npz')!=trace['vectors_sha256']:
        raise ValueError('Unvalidated CPU trace')
    if not 0<args.positions<=trace['positions'] or any(not 0<=x<30 for x in args.layers):
        raise ValueError('Invalid layer/position range')
    args.directory.mkdir(parents=True,exist_ok=True)
    results=[]
    with np.load(args.trace/'vectors.npz') as cpu:
        for layer in args.layers:
            path=args.directory/f'layer{layer}.bin'
            expected=struct.pack('<8s6I',b'BNTLSEQ1',layer,args.positions,2560,0,0,0)+cpu[f'layer{layer}.input'][:args.positions].astype('<u2').tobytes()
            if args.command=='prepare':
                path.write_bytes(expected);continue
            if path.read_bytes()!=expected:
                raise ValueError('Physical input fixture changed')
            raw_path=args.directory/f'layer{layer}.json'
            raw=json.loads(raw_path.read_text())
            if not raw['execution_passed'] or raw['layer']!=layer or raw['positions']!=args.positions or len(raw['records'])!=args.positions:
                raise ValueError('Incomplete physical layer sequence')
            for pos,record in enumerate(raw['records']):
                if record['position']!=pos or record['status']!=2 or (record['stages']>>8)&31!=18 or record['detail'] or record['attention']:
                    raise ValueError('Physical layer status failed')
            capture_path=args.directory/f'layer{layer}.capture.bin'
            capture=capture_path.read_bytes()
            if len(capture)!=args.positions*STRIDE:
                raise ValueError('Invalid capture length')
            records=[]
            for pos in range(args.positions):
                actual=np.frombuffer(capture,dtype='<u2',count=2560,offset=pos*STRIDE+0x26000)
                want=cpu[f'layer{layer}.output'][pos]
                different=np.flatnonzero(actual!=want)
                records.append(dict(position=pos,mismatches=len(different),examples=[dict(index=int(i),cpu_bits=int(want[i]),pl_bits=int(actual[i])) for i in different[:8]]))
            result=dict(layer=layer,records=records,total_mismatches=sum(r['mismatches'] for r in records),
                        input_sha256=sha256(path),capture_sha256=sha256(capture_path),board_result_sha256=sha256(raw_path))
            results.append(result)
            print('Layer',layer,'mismatches',result['total_mismatches'],'positions',[r['position'] for r in records if r['mismatches']])
    if args.command=='compare':
        report=dict(all_outputs_equal=all(r['total_mismatches']==0 for r in results),layers=results,
                    trace_sha256=sha256(args.trace/'results.json'),source_sha256=sha256(Path(__file__)),
                    scope='Isolated PL layers on CPU-provided inputs, sequential local KV; diagnoses arithmetic, not full inference equivalence')
        (args.directory/'comparison.json').write_text(json.dumps(report,indent=2)+'\n')
        if not report['all_outputs_equal']:
            raise SystemExit('Isolated PL layer output differs from the validated CPU trace')


if __name__=='__main__':
    main()
