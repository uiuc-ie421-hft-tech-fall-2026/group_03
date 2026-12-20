"""Validate a packed model without installing NumPy or the source checkpoint."""
import hashlib
import json
from pathlib import Path
import struct
try:
    from .model_spec import ROOT,MODEL_ABI,config,layout
except ImportError:  # Board scripts can also be run by absolute filename.
    from model_spec import ROOT,MODEL_ABI,config,layout


def sha256(path):
    digest=hashlib.sha256()
    with Path(path).open('rb') as file:
        for block in iter(lambda:file.read(1024*1024),b''): digest.update(block)
    return digest.hexdigest()


def validate_manifest(manifest,expected,source,cfg):
    if manifest.get('source')!=source or manifest.get('config')!=cfg:
        raise ValueError('Model manifest provenance/configuration mismatch')
    for key,want in expected.items():
        actual=manifest.get(key)
        if key=='tensors' and isinstance(actual,list):
            actual=[{k:v for k,v in tensor.items() if k!='sha256'} for tensor in actual]
        if actual!=want: raise ValueError(f'Model manifest contract mismatch: {key}')
    for digest in [manifest.get('image_sha256'),*[tensor.get('sha256') for tensor in manifest['tensors']]]:
        if not isinstance(digest,str) or len(digest)!=64 or any(c not in '0123456789abcdef' for c in digest):
            raise ValueError('Invalid model checksum encoding')


def image_header(manifest):
    abi=manifest['abi_version']
    if abi not in (1,2): raise ValueError('Unsupported model image ABI')
    magic=f'BITNET{abi}'.encode()+b'\0'
    return struct.pack('<8sIIQQQ',magic,abi,len(manifest['tensors']),
                       manifest['model_bytes'],manifest['kv_cache']['offset'],manifest['kv_cache']['bytes']).ljust(4096,b'\0')


def check_image(image,manifest):
    image=Path(image)
    if image.stat().st_size!=manifest['model_bytes'] or sha256(image)!=manifest['image_sha256']:
        raise ValueError('Model image size/SHA-256 mismatch')
    with image.open('rb') as file:
        if file.read(4096)!=image_header(manifest): raise ValueError('Model image header mismatch')
        for tensor in manifest['tensors']:
            file.seek(tensor['offset']); remaining=tensor['bytes']; digest=hashlib.sha256()
            while remaining:
                data=file.read(min(remaining,1024*1024))
                if not data: raise ValueError('Truncated model tensor')
                digest.update(data); remaining-=len(data)
            if digest.hexdigest()!=tensor['sha256']: raise ValueError(f'Tensor checksum mismatch: {tensor["name"]}')


def verify_image(directory,abi_version=MODEL_ABI):
    directory=Path(directory)
    manifest=json.loads((directory/'manifest.json').read_text())
    validate_manifest(manifest,layout(abi_version=abi_version),json.loads((ROOT/'model/source.lock.json').read_text()),config())
    check_image(directory/'model.bin',manifest)
    return manifest
