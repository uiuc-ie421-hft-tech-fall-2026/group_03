"""Opt-in resident reuse with boot/file/layout identity and a DDR marker.

The probe reads 8 KiB, not the model body. It cannot detect arbitrary silent
body corruption. Use full mode after suspect writes or for numerical acceptance.
"""
import argparse
import fcntl
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import time

from tools.model_image import sha256, validate_manifest
from tools.model_spec import ROOT, config, layout


def identity(model, boot):
    manifest = json.loads((model/'manifest.json').read_text())
    validate_manifest(manifest, layout(), json.loads((ROOT/'model/source.lock.json').read_text()), config())
    stat = (model/'model.bin').stat()
    if stat.st_size != manifest['model_bytes']:
        raise ValueError('Wrong model file size')
    return dict(version=1, boot=boot, image_sha256=manifest['image_sha256'],
                manifest_sha256=sha256(model/'manifest.json'),
                file=dict(path=str((model/'model.bin').resolve()), device=stat.st_dev,
                          inode=stat.st_ino, size=stat.st_size,
                          mtime_ns=stat.st_mtime_ns, ctime_ns=stat.st_ctime_ns))


def marker_bytes(key, nonce):
    data=b'BNRES01\0'+json.dumps(dict(identity=key, nonce=nonce), sort_keys=True).encode()
    if len(data)>4096:
        raise ValueError('Resident identity exceeds reserved page')
    return data.ljust(4096, b'\0')


def prepare(model, results, mode, state_path):
    start=time.monotonic()
    boot=Path('/proc/sys/kernel/random/boot_id').read_text().strip()
    key=identity(model, boot)
    results.parent.mkdir(parents=True, exist_ok=True)
    results.unlink(missing_ok=True)
    try:
        state=json.loads(state_path.read_text())
    except (FileNotFoundError, ValueError):
        state={}
    reusable=mode=='reuse' and state.get('identity')==key and isinstance(state.get('nonce'), str)
    nonce=state['nonce'] if reusable else secrets.token_hex(32)
    with tempfile.TemporaryDirectory(prefix='bitnet-resident-') as temporary:
        marker=Path(temporary)/'marker.bin'
        marker.write_bytes(marker_bytes(key, nonce))
        if reusable:
            probe=subprocess.run([str(ROOT/'ps/model_load'), 'probe', str(model/'model.bin'),
                                  str(results), str(marker)])
            reusable=probe.returncode==0
        if not reusable:
            # Never leave a previous successful receipt available after a failed
            # reload/verification. C also invalidates DDR identity under UIO lock.
            state_path.unlink(missing_ok=True)
            subprocess.run([sys.executable, '-m', 'tools.board_model', 'load', str(model),
                            '--results', str(results), '--resident-marker', str(marker)],
                           check=True, cwd=ROOT)
            if identity(model, boot)!=key:
                raise ValueError('Model identity changed during load')
            state_path.parent.mkdir(parents=True, exist_ok=True)
            partial=state_path.with_suffix('.partial')
            partial.write_text(json.dumps(dict(identity=key, nonce=nonce)))
            partial.chmod(0o600)
            partial.replace(state_path)
        result=json.loads(results.read_text())
        result.update(reused=reusable, startup_seconds=time.monotonic()-start,
                      boot_id=boot, image_sha256=key['image_sha256'],
                      manifest_sha256=key['manifest_sha256'],
                      scope=('Identity/header probe only; body integrity not rescanned' if reusable
                             else 'Full model reload and independent DDR readback'))
        results.write_text(json.dumps(result, indent=2)+'\n')
        print(f'Model ready: {"resident reuse" if reusable else "full validation"}, '
              f'{result["startup_seconds"]:.3f} s', flush=True)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('model', type=Path)
    parser.add_argument('--mode', choices=['reuse', 'full'], default='reuse')
    parser.add_argument('--results', type=Path, required=True)
    args=parser.parse_args()
    if os.geteuid()!=0:
        parser.error('Run on Kria as root')
    with open('/run/lock/bitnet-model-init.lock', 'w') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        prepare(args.model.resolve(), args.results.resolve(), args.mode,
                Path('/run/bitnet-resident-model.json'))


if __name__=='__main__':
    main()
