"""Build or verify an offline KV260 release archive with source and runtime assets."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import subprocess
import tarfile
import io

from tools.control_build import sources, verify as verify_build
from tools.model_image import sha256, verify_image

ROOT = Path(__file__).resolve().parents[1]


def verify_archive(path):
    with tarfile.open(path, 'r:') as archive:
        members = archive.getmembers()
        names = [m.name for m in members]
        if len(names) != len(set(names)) or 'release-manifest.json' not in names:
            raise ValueError('Duplicate members or missing release manifest')
        for member in members:
            name = PurePosixPath(member.name)
            if not member.isfile() or name.is_absolute() or '..' in name.parts:
                raise ValueError('Unsafe archive member')
        manifest = json.load(archive.extractfile('release-manifest.json'))
        if set(names) != set(manifest['files']) | {'release-manifest.json'}:
            raise ValueError('Archive members differ from manifest')
        for name, entry in manifest['files'].items():
            member = archive.getmember(name)
            digest = hashlib.sha256()
            with archive.extractfile(member) as stream:
                while chunk := stream.read(1024 * 1024):
                    digest.update(chunk)
            if member.size != entry['bytes'] or digest.hexdigest() != entry['sha256']:
                raise ValueError(f'Archive checksum mismatch: {name}')
    return manifest


def build(args):
    if subprocess.check_output(['git', 'diff', 'HEAD', '--name-only'], cwd=ROOT).strip():
        raise ValueError('Commit tracked changes before making a release')
    commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip()
    receipt = verify_build(args.firmware_build)
    if receipt['sources'] != sources(ROOT):
        raise ValueError('Release hardware sources differ from the completed build')
    package = args.firmware_build / 'build/firmware/bitnet-control'
    firmware = json.loads((package/'manifest.json').read_text())
    if firmware['sources'] != receipt['sources'] or firmware['build_artifacts'] != receipt['artifacts']:
        raise ValueError('Firmware does not match completed build')
    for name, entry in firmware['files'].items():
        path = package/name
        if path.stat().st_size != entry['bytes'] or sha256(path) != entry['sha256']:
            raise ValueError(f'Firmware checksum mismatch: {name}')
    verify_image(ROOT/'build/model')
    tracked = subprocess.check_output(['git', 'ls-files', '-z'], cwd=ROOT).decode().split('\0')
    files = {name: ROOT/name for name in tracked if name}
    lock = {e['name']: e for e in json.loads((ROOT/'model/source.lock.json').read_text())['files']}
    for name in ['tokenizer.json', 'tokenizer_config.json', 'generation_config.json']:
        path = ROOT/'.cache/model'/name
        if path.stat().st_size != lock[name]['bytes'] or sha256(path) != lock[name]['sha256']:
            raise ValueError(f'Tokenizer checksum mismatch: {name}')
        files['build/tokenizer/'+name] = path
    wheels = sorted((ROOT/'build/chat_wheels').glob('*.whl'))
    required = {line.split('--hash=sha256:')[1] for line in
                (ROOT/'requirements-chat-board.lock').read_text().splitlines()
                if line and not line.startswith('#')}
    if not required or {sha256(p) for p in wheels} != required:
        raise ValueError('Missing or different pinned board wheels')
    files.update({f'build/chat_wheels/{p.name}': p for p in wheels})
    files['build/pip.pyz'] = ROOT/'.cache/pip.pyz'
    for name in ['model.bin', 'manifest.json']:
        files['build/model/'+name] = ROOT/'build/model'/name
    for name in [*firmware['files'], 'manifest.json']:
        files['build/firmware/bitnet-control/'+name] = package/name
    for name in ['timing.rpt', 'utilization.rpt', 'build-receipt.json']:
        files['build/control/'+name] = args.firmware_build/'build/control'/name
    manifest = dict(source_commit=commit, firmware_manifest_sha256=sha256(package/'manifest.json'),
                    scope='Offline source/runtime bundle; release acceptance is recorded separately',
                    files={n: dict(bytes=p.stat().st_size, sha256=sha256(p)) for n, p in sorted(files.items())})
    args.output.parent.mkdir(parents=True, exist_ok=True)
    # Exclusive creation prevents overwriting a previously reviewed release.
    with args.output.open('xb') as stream, tarfile.open(fileobj=stream, mode='w') as archive:
        for name, path in sorted(files.items()):
            info = archive.gettarinfo(str(path), arcname=name)
            if not info.isfile():
                raise ValueError(f'Expected regular release file: {name}')
            info.uid = info.gid = info.mtime = 0
            info.uname = info.gname = ''
            with path.open('rb') as data:
                archive.addfile(info, data)
        data = (json.dumps(manifest, indent=2)+'\n').encode()
        info = tarfile.TarInfo('release-manifest.json')
        info.size = len(data)
        archive.addfile(info, io.BytesIO(data))
    verify_archive(args.output)
    print(f'PASS: verified release archive {args.output}; SHA256 {sha256(args.output)}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['build', 'verify'])
    parser.add_argument('--firmware-build', type=Path, default=ROOT)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    if args.command == 'build':
        build(args)
    else:
        result = verify_archive(args.output)
        print(f"PASS: {len(result['files'])} files; source {result['source_commit']}")


if __name__ == '__main__':
    main()
