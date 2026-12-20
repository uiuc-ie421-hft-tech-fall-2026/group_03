#!/usr/bin/env python3
"""Prepare hash-verified model, tokenizer, and offline board Python assets."""
import argparse
import hashlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
PIP_URL = 'https://bootstrap.pypa.io/pip/zipapp/pip-25.1.1.pyz'
PIP_SHA256 = 'be7e2afed70afebcb53cbc1468cbf99d5f5b5b747be227c6f3dd0c211a3cc0fe'


def sha256(path):
    digest = hashlib.sha256()
    with Path(path).open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def locked_wheel_hashes(path=None):
    """Return exact package-name to SHA-256 mapping from the board lock."""
    path = path or ROOT / 'requirements-chat-board.lock'
    locked = {}
    for line in Path(path).read_text().splitlines():
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        match = re.fullmatch(r'([A-Za-z0-9_.-]+)==([^ ]+) --hash=sha256:([a-f0-9]{64})', line)
        if not match:
            raise ValueError(f'Invalid hash-pinned board requirement: {line}')
        package, _, digest = match.groups()
        normalized = re.sub(r'[-_.]+', '-', package).lower()
        if normalized in locked:
            raise ValueError(f'Duplicate board requirement: {package}')
        locked[normalized] = digest
    if not locked:
        raise ValueError('Board requirements lock is empty')
    return locked


def verify_wheels(directory, locked=None):
    """Require exactly one wheel per locked dependency and its locked digest."""
    locked = locked or locked_wheel_hashes()
    wheels = sorted(Path(directory).glob('*.whl'))
    actual = {}
    for wheel in wheels:
        parts = wheel.name.split('-')
        if len(parts) < 5:
            raise ValueError(f'Invalid wheel filename: {wheel.name}')
        package = re.sub(r'[-_.]+', '-', parts[0]).lower()
        if package in actual:
            raise ValueError(f'Multiple wheels for dependency {package}')
        actual[package] = sha256(wheel)
    if actual != locked:
        missing = sorted(set(locked) - set(actual))
        extra = sorted(set(actual) - set(locked))
        wrong = sorted(name for name in set(actual) & set(locked) if actual[name] != locked[name])
        raise ValueError(f'Wheel set differs from lock (missing={missing}, extra={extra}, hash_mismatch={wrong})')
    return wheels


def _download_pip(destination):
    destination = Path(destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.is_file() and sha256(destination) == PIP_SHA256:
        return destination
    partial = destination.with_suffix(destination.suffix + '.partial')
    digest = hashlib.sha256()
    try:
        with urlopen(PIP_URL, timeout=60) as response, partial.open('wb') as output:
            while chunk := response.read(1024 * 1024):
                digest.update(chunk)
                output.write(chunk)
        if digest.hexdigest() != PIP_SHA256:
            raise ValueError(f'Pinned pip.pyz SHA-256 mismatch: {digest.hexdigest()}')
        partial.replace(destination)
    finally:
        partial.unlink(missing_ok=True)
    return destination


def _existing_model_is_reusable(directory):
    """Reuse a complete image only when the current locked ABI-2 contract verifies."""
    directory = Path(directory)
    if not directory.exists():
        return False
    if not directory.is_dir():
        raise ValueError(f'Model output is not a directory: {directory}; choose a new --model-output')
    if not any(directory.iterdir()):
        return False
    from tools.model_image import verify_image
    try:
        manifest = verify_image(directory, abi_version=2)
    except (OSError, KeyError, ValueError, TypeError) as error:
        raise ValueError(f'Model output is nonempty but is not a verified current ABI-2 image: {directory}; '
                         'preserve it and choose a new --model-output') from error
    if manifest.get('abi_version') != 2:
        raise ValueError(f'Model output is not ABI 2: {directory}; preserve it and choose a new --model-output')
    return True


def _existing_wheels_are_reusable(directory, locked):
    """Reuse an exact wheel set; never remove or overwrite contents of a destination."""
    directory = Path(directory)
    if not directory.exists():
        return False
    if not directory.is_dir():
        raise ValueError(f'Wheel output is not a directory: {directory}; choose a new --wheels-output')
    contents = list(directory.iterdir())
    if not contents:
        return False
    try:
        wheels = verify_wheels(directory, locked)
    except (OSError, ValueError) as error:
        raise ValueError(f'Wheel output is nonempty but does not match the locked wheel set: {directory}; '
                         'preserve it and choose an empty or new --wheels-output') from error
    if {p.name for p in wheels} != {p.name for p in contents}:
        raise ValueError(f'Wheel output contains files outside the locked wheel set: {directory}; '
                         'preserve it and choose an empty or new --wheels-output')
    return True


def prepare_assets(*, python='python3', model_dir=None, model_output=None,
                   wheels_output=None, pip_output=None, download_model=True):
    """Fetch pinned inputs, make ABI-2 image, and stage offline ARM64 wheels."""
    from tools.fetch_model import fetch
    from tools.model_image import verify_image
    from tools.pack_model import pack

    model_dir = Path(model_dir or ROOT / '.cache/model')
    model_output = Path(model_output or ROOT / 'build/model')
    wheels_output = Path(wheels_output or ROOT / 'build/chat_wheels')
    pip_output = Path(pip_output or ROOT / '.cache/pip.pyz')
    source = model_dir / 'model.safetensors'
    reusable_model = _existing_model_is_reusable(model_output)
    if download_model:
        # Tokenizer/configuration assets are required even when the packed image is reusable.
        fetch(model_dir)
    if not reusable_model:
        pack(source, model_output, abi_version=2)
        image = verify_image(model_output, abi_version=2)
        if image['abi_version'] != 2:
            raise ValueError('Prepared model image is not ABI 2')
    else:
        print(f'Reusing verified ABI-2 model image at {model_output}')

    _download_pip(pip_output)
    locked = locked_wheel_hashes()
    if _existing_wheels_are_reusable(wheels_output, locked):
        print(f'Reusing exact locked wheel set at {wheels_output}')
        print(f'PASS: ABI-2 model image and {len(locked)} pinned ARM64 wheels prepared')
        return
    wheels_output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='bitnet-chat-wheels-') as temp:
        wheel_dir = Path(temp)
        subprocess.run([
            python, str(pip_output), 'download', '--disable-pip-version-check',
            '--only-binary=:all:', '--require-hashes',
            '--platform', 'manylinux2014_aarch64', '--python-version', '310',
            '--implementation', 'cp', '--abi', 'cp310', '--abi', 'abi3',
            '--dest', str(wheel_dir), '-r', str(ROOT / 'requirements-chat-board.lock'),
        ], check=True, cwd=ROOT)
        staged = verify_wheels(wheel_dir, locked)
        wheels_output.mkdir(parents=True, exist_ok=True)
        for wheel in staged:
            shutil.copy2(wheel, wheels_output / wheel.name)
    verify_wheels(wheels_output, locked)
    print(f'PASS: ABI-2 model image and {len(locked)} pinned ARM64 wheels prepared')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--python', default='python3', help='Host Python used to run pinned pip')
    parser.add_argument('--model-dir', type=Path, default=ROOT / '.cache/model')
    parser.add_argument('--model-output', type=Path, default=ROOT / 'build/model')
    parser.add_argument('--wheels-output', type=Path, default=ROOT / 'build/chat_wheels')
    parser.add_argument('--pip-output', type=Path, default=ROOT / '.cache/pip.pyz')
    parser.add_argument('--reuse-model', action='store_true',
                        help='Use an already downloaded checkpoint without fetching it if no verified image exists')
    args = parser.parse_args()
    prepare_assets(python=args.python, model_dir=args.model_dir, model_output=args.model_output,
                   wheels_output=args.wheels_output, pip_output=args.pip_output,
                   download_model=not args.reuse_model)


if __name__ == '__main__':
    main()
