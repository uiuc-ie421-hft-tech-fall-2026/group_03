import hashlib
import io
import json
from pathlib import Path
import tarfile
import tempfile
import unittest

from tools.release_bundle import verify_archive


class ReleaseArchiveTests(unittest.TestCase):
    def make_archive(self, path, payload=b'firmware', name='firmware.bin', duplicate=False):
        manifest = {'source_commit': 'test', 'files': {
            name: {'bytes': 8, 'sha256': hashlib.sha256(b'firmware').hexdigest()}}}
        with tarfile.open(path, 'w') as archive:
            for member, data in [('release-manifest.json', json.dumps(manifest).encode()),
                                 (name, payload)] + ([(name, payload)] if duplicate else []):
                info = tarfile.TarInfo(member)
                info.size = len(data)
                archive.addfile(info, io.BytesIO(data))

    def test_accepts_valid_archive(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/'release.tar'
            self.make_archive(path)
            self.assertEqual(verify_archive(path)['source_commit'], 'test')

    def test_rejects_changed_payload(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/'release.tar'
            self.make_archive(path, payload=b'corrupt!')
            with self.assertRaisesRegex(ValueError, 'checksum mismatch'):
                verify_archive(path)

    def test_rejects_unsafe_and_duplicate_members(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/'release.tar'
            for name, duplicate in [('../firmware.bin', False), ('firmware.bin', True)]:
                with self.subTest(name=name, duplicate=duplicate):
                    self.make_archive(path, name=name, duplicate=duplicate)
                    with self.assertRaises(ValueError):
                        verify_archive(path)
