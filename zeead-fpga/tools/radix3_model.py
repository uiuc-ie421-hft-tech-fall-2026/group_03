"""Build/verify an ABI-2 candidate image; requires matching radix-3 RTL to deploy."""
import argparse
import hashlib
import json
from pathlib import Path
import numpy as np

from tools.model_spec import ROOT, config, layout, align, validate_header
from tools.pack_model import read_header, repack_radix3
from tools.model_image import image_header
from tools.fetch_model import sha256


def candidate_layout():
    return layout(abi_version=2)


def header_bytes(manifest):
    if manifest['abi_version']!=2: raise ValueError('Expected radix-3 ABI')
    return image_header(manifest)


def source_info(source):
    lock=json.loads((ROOT/'model/source.lock.json').read_text())
    entry=next(e for e in lock['files'] if e['name']=='model.safetensors')
    if source.stat().st_size!=entry['bytes'] or sha256(source)!=entry['sha256']:
        raise ValueError('Checkpoint checksum/size mismatch')
    header,start=read_header(source)
    if start+validate_header(header, config())!=source.stat().st_size:
        raise ValueError('Checkpoint payload mismatch')
    return lock,header,start


def build(source, output):
    lock,header,start=source_info(source)
    output.mkdir(parents=True, exist_ok=False)
    manifest=candidate_layout()
    manifest.update(source=lock, config=config())
    image=output/'model.bin'
    with source.open('rb') as src, image.open('xb') as dst:
        dst.truncate(manifest['model_bytes'])
        dst.write(header_bytes(manifest))
        for tensor in manifest['tensors']:
            entry=header[tensor['name']]
            src.seek(start+entry['data_offsets'][0]);dst.seek(tensor['offset'])
            digest=hashlib.sha256()
            if tensor['format']=='ternary_radix3_5_rowmajor':
                raw=src.read(entry['data_offsets'][1]-entry['data_offsets'][0])
                original=np.frombuffer(raw, np.uint8).reshape(entry['shape'])
                # Checkpoint planes encode consecutive quarters of output rows.
                data=repack_radix3(original).tobytes()
                dst.write(data);digest.update(data)
            else:
                remaining=tensor['bytes']
                while remaining:
                    data=src.read(min(remaining, 8*1024**2))
                    if not data: raise ValueError('Truncated checkpoint')
                    dst.write(data);digest.update(data);remaining-=len(data)
            tensor['sha256']=digest.hexdigest()
    manifest['image_sha256']=sha256(image)
    (output/'manifest.json').write_text(json.dumps(manifest, indent=2)+'\n')


def verify(source, output):
    lock,header,start=source_info(source)
    manifest=json.loads((output/'manifest.json').read_text())
    expected=candidate_layout()
    for key,value in expected.items():
        actual=manifest.get(key)
        if key=='tensors':
            actual=[{k:v for k,v in t.items() if k!='sha256'} for t in actual]
        if actual!=value: raise ValueError(f'Candidate layout mismatch: {key}')
    if manifest['source']!=lock or manifest['config']!=config():
        raise ValueError('Candidate provenance mismatch')
    image=output/'model.bin'
    if image.stat().st_size!=expected['model_bytes'] or sha256(image)!=manifest['image_sha256']:
        raise ValueError('Candidate image hash/size mismatch')
    weights=0
    with source.open('rb') as src, image.open('rb') as dst:
        if dst.read(4096)!=header_bytes(expected): raise ValueError('Candidate ABI header mismatch')
        for tensor in manifest['tensors']:
            entry=header[tensor['name']]
            src.seek(start+entry['data_offsets'][0]);dst.seek(tensor['offset'])
            digest=hashlib.sha256()
            if tensor['format']=='ternary_radix3_5_rowmajor':
                original=np.frombuffer(src.read(entry['data_offsets'][1]-entry['data_offsets'][0]), np.uint8).reshape(entry['shape'])
                columns=tensor['shape'][1];stride=tensor['row_stride_bytes']
                # Independent verification: derive byte addresses and powers from
                # source column indices; do not use pack_codes or unpack_codes.
                index=np.arange(columns);powers=np.array([1,3,9,27,81], np.uint16)[index%5]
                for plane in range(4):
                    raw=dst.read(entry['shape'][0]*stride);digest.update(raw)
                    packed=np.frombuffer(raw, np.uint8).reshape(entry['shape'][0], stride)
                    if np.any(packed>242): raise ValueError('Reserved radix-3 code')
                    decoded=(packed[:, index//5]//powers)%3
                    source_codes=(original >> (2*plane)) & 3
                    if np.any(source_codes==3) or not np.array_equal(decoded, source_codes):
                        raise ValueError(f'Projection weight mismatch: {tensor["name"]}')
                    for column in range(columns, stride*5):
                        if np.any((packed[:,column//5]//(3**(column%5)))%3!=1):
                            raise ValueError('Candidate row padding is not zero-valued')
                    weights+=source_codes.size
            else:
                remaining=tensor['bytes']
                while remaining:
                    count=min(remaining, 8*1024**2)
                    a,b=src.read(count),dst.read(count)
                    if len(a)!=count or a!=b: raise ValueError(f'BF16 mismatch: {tensor["name"]}')
                    digest.update(b);remaining-=count
            if digest.hexdigest()!=tensor['sha256']: raise ValueError('Tensor checksum mismatch')
            padding=align(tensor['offset']+tensor['bytes'])-(tensor['offset']+tensor['bytes'])
            if dst.read(padding)!=bytes(padding): raise ValueError('Nonzero tensor alignment padding')
    record=dict(passed=True, tensors=len(manifest['tensors']), projection_weights=weights,
                image_bytes=manifest['model_bytes'], baseline_image_bytes=layout(abi_version=1)['model_bytes'],
                image_sha256=manifest['image_sha256'], source_sha256=sha256(source),
                manifest_sha256=sha256(output/'manifest.json'),
                tools={name:sha256(ROOT/name) for name in ['tools/radix3.py','tools/radix3_model.py','tools/model_spec.py','tools/model_image.py','tools/pack_model.py']},
                scope='Every candidate projection weight and BF16 tensor compared to pinned checkpoint; no hardware deployment')
    (output/'verification.json').write_text(json.dumps(record, indent=2)+'\n')
    print(json.dumps(record, indent=2), flush=True)
    return record


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['build','verify'])
    parser.add_argument('--source', type=Path, default=ROOT/'.cache/model/model.safetensors')
    parser.add_argument('--output', type=Path, default=ROOT/'build/model-radix3')
    args=parser.parse_args()
    if args.command=='build': build(args.source,args.output)
    verify(args.source,args.output)


if __name__=='__main__': main()
