#!/usr/bin/env python3
"""Verify transferred fixture hashes and execute the physical matrix benchmark."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
try:
    from .model_image import verify_image,sha256
    from .model_spec import MODEL_ABI
except ImportError:
    from model_image import verify_image,sha256
    from model_spec import MODEL_ABI


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('fixtures',type=Path)
    parser.add_argument('results',type=Path)
    parser.add_argument('--benchmark',type=Path,default=Path(__file__).resolve().parents[1]/'ps/matvec_bench')
    parser.add_argument('--resident',type=Path,help='Use weights/scales from this verified model image in reserved DDR')
    args=parser.parse_args()
    args.results.parent.mkdir(parents=True,exist_ok=True)
    args.results.unlink(missing_ok=True)
    manifest=json.loads((args.fixtures/'manifest.json').read_text())
    if manifest.get('model_abi',1)!=MODEL_ABI: raise ValueError('Fixture/model ABI mismatch')
    resident=verify_image(args.resident) if args.resident else None
    if resident and manifest['packed_image_sha256']!=resident['image_sha256']:
        raise ValueError('Fixtures and resident model use different images')
    tensors={t['name']:t for t in resident['tensors']} if resident else {}
    paths=[]; offsets=[]
    for fixture in manifest['fixtures']:
        if resident and fixture.get('tensor') is None: continue
        name=fixture['file']
        if Path(name).name!=name:
            raise ValueError('Fixture filename must be local to its directory')
        path=args.fixtures/name
        if path.stat().st_size!=fixture['bytes'] or hashlib.sha256(path.read_bytes()).hexdigest()!=fixture['sha256']:
            raise ValueError(f'Fixture hash mismatch: {name}')
        paths.append(str(path))
        if resident:
            tensor=tensors[fixture['tensor']]
            expected_format='ternary_radix3_5_rowmajor' if MODEL_ABI==2 else 'ternary_u2_rowmajor'
            if tensor['shape']!=[fixture['rows'],fixture['cols']] or tensor['format']!=expected_format:
                raise ValueError('Resident fixture tensor geometry/format mismatch')
            scale=tensors[fixture['tensor'].removesuffix('.weight')+'.weight_scale']
            offsets.append(f'{tensor["offset"]} {scale["offset"]}\n')
    if not paths:
        raise ValueError('Empty fixture list')
    if resident:
        with tempfile.NamedTemporaryFile(mode='w',prefix='resident-offsets-',suffix='.txt') as file:
            file.writelines(offsets); file.flush()
            subprocess.run([str(args.benchmark),str(args.results),'--resident',str(args.resident/'model.bin'),
                            file.name,*paths],check=True)
        if sha256(args.resident/'model.bin')!=resident['image_sha256']:
            args.results.unlink(missing_ok=True)
            raise ValueError('Model file changed during resident verification')
        result=json.loads(args.results.read_text())
        result.update(model_image_sha256=resident['image_sha256'],model_bytes_verified=resident['model_bytes'],
                      boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip())
        args.results.write_text(json.dumps(result,indent=2)+'\n')
    else:
        subprocess.run([str(args.benchmark),str(args.results),*paths],check=True)


if __name__=='__main__':
    main()
