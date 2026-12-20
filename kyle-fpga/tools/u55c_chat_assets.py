"""Prepare the pinned chat tokenizer and its dependencies for the U55C demo."""
import fcntl
from pathlib import Path
import platform
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from .fetch_model import fetch
from .model_image import sha256


TOKENIZER_FILES = ('tokenizer.json', 'tokenizer_config.json', 'generation_config.json')
PYPI = 'https://files.pythonhosted.org/packages'
WHEELS = (
    ('f2/90/273b6c7ec78af547694eddeea9e05de771278bd20476525ab930cecaf7d8/'
     'tokenizers-0.21.4-cp39-abi3-manylinux_2_17_x86_64.manylinux2014_x86_64.whl',
     '51b7eabb104f46c1c50b486520555715457ae833d5aee9ff6ae853d1130506ff'),
    ('62/a1/3d680cbfd5f4b8f15abc1d571870c5fc3e594bb582bc3b64ea099db13e56/'
     'jinja2-3.1.6-py3-none-any.whl',
     '85ece4451f492d0c13c5dd7c13a64681a86afae63a5f347908daf103ce6d2f67'),
)
MARKUPSAFE = {
    'cp310': ('af/cd/ce6e848bbf2c32314c9b237839119c5a564a59725b53157c856e90937b7a',
              'f42d0984e947b8adf7dd6dde396e720934d12c506ce84eea8476409563607591'),
    'cp311': ('30/ac/0273f6fcb5f42e314c6d8cd99effae6a5354604d461b8d392b5ec9530a54',
              '0bf2a864d67e76e5c9a34dc26ec616a66b9888e25e7b9460e1c76d3293bd9dbf'),
    'cp312': ('3c/2e/8d0c2ab90a8c1d9a24f0399058ab8519a3279d1bd4289511d74e909f060e',
              'd6dd0be5b5b189d31db7cda48b91d7e0a9795f31430b7f271219ab30f1d3ac9d'),
}


def prepare(root):
    abi = f'cp{sys.version_info.major}{sys.version_info.minor}'
    if (sys.implementation.name != 'cpython' or sys.platform != 'linux'
            or platform.machine() != 'x86_64' or abi not in MARKUPSAFE):
        raise ValueError('Chat setup requires x86-64 Linux with CPython 3.10, 3.11 or 3.12')
    root.mkdir(parents=True, exist_ok=True)
    libraries = root / f'libraries-{abi}'
    with (root / '.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        fetch(root / 'tokenizer', TOKENIZER_FILES)
        if not libraries.is_dir():
            path, digest = MARKUPSAFE[abi]
            markupsafe = (f'{path}/markupsafe-3.0.3-{abi}-{abi}-'
                          'manylinux2014_x86_64.manylinux_2_17_x86_64.manylinux_2_28_x86_64.whl')
            with TemporaryDirectory(dir=root) as temporary:
                work = Path(temporary)
                packages = work / 'packages'
                for url, expected in (*WHEELS, (markupsafe, digest)):
                    wheel = work / Path(url).name
                    subprocess.run(['curl', '-fsSL', '--retry', '3', '--connect-timeout', '15',
                                    f'{PYPI}/{url}', '-o', str(wheel)], check=True)
                    if sha256(wheel) != expected:
                        raise ValueError(f'Wheel checksum mismatch: {wheel.name}')
                    with ZipFile(wheel) as archive:
                        archive.extractall(packages)
                packages.rename(libraries)
    return libraries


if __name__ == '__main__':
    # The launcher captures only the final directory on stdout.
    import contextlib

    with contextlib.redirect_stdout(sys.stderr):
        library_dir = prepare(Path(sys.argv[1]))
    print(library_dir)
