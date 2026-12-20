"""Package verified head simulation vectors for the physical DDR attention test."""
import hashlib
import json
import struct
from tools.model_spec import ROOT


def main():
    source=ROOT/'build/attention_head_sim'
    manifest=json.loads((source/'fixtures.json').read_text())
    for name,digest in manifest['files'].items():
        if hashlib.sha256((source/name).read_bytes()).hexdigest()!=digest:
            raise ValueError(f'Changed attention reference: {name}')
    if manifest['checkpoint_mismatches']:
        raise ValueError('Checkpoint reference differs')
    streams={name:iter((source/(name+'.hex')).read_text().splitlines())
             for name in ['commands','q','k','v','outputs']}
    def payload(name,beats):
        return b''.join(int(next(streams[name]),16).to_bytes(16,'little') for _ in range(beats))
    out=ROOT/'build/attention_fixtures'; out.mkdir(parents=True,exist_ok=True)
    records=[]
    for i,record in enumerate(manifest['records']):
        command=int(next(streams['commands']),16)
        n=record['tokens']; pos=record['position']; error=record['expected_errors']
        if command!=n|(pos<<13)|(record['marker_fault']<<26)|(error<<32):
            raise ValueError('Command and manifest disagree')
        q,k,v,y=payload('q',16),payload('k',16*n),payload('v',16*n),payload('outputs',16)
        # AXI DMA generates stream markers; malformed markers are RTL-only tests.
        if record['marker_fault']: continue
        name=f'head-{i:03d}.bin'
        data=struct.pack('<8s6I',b'BNTATT1\0',n,pos,i%2,error,0,0)+q+k+v+y
        (out/name).write_bytes(data)
        records.append(dict(record,file=name,bytes=len(data),sha256=hashlib.sha256(data).hexdigest(),in_place=bool(i%2)))
    for name,stream in streams.items():
        if next(stream,None) is not None: raise ValueError(f'Extra {name} payload')
    if len(manifest['records'])!=manifest['commands']: raise ValueError('Command count mismatch')
    result=dict(fixtures=records,reference_sha256=manifest['reference_sha256'],
                source_manifest_sha256=hashlib.sha256((source/'fixtures.json').read_bytes()).hexdigest(),
                scope='Single-head attention fixtures; no PS transformer computation')
    (out/'manifest.json').write_text(json.dumps(result,indent=2)+'\n')
    print(f'PASS: packaged {len(records)} attention fixtures')


if __name__=='__main__': main()
