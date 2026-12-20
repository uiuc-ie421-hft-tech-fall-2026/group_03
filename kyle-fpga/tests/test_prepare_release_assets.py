import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from tools.prepare_release_assets import (
    _existing_model_is_reusable,
    _existing_wheels_are_reusable,
    locked_wheel_hashes,
    verify_wheels,
)


class PrepareReleaseAssetsTests(unittest.TestCase):
    def test_board_lock_contains_hash_for_each_dependency(self):
        locked = locked_wheel_hashes()
        self.assertEqual(len(locked), 15)
        self.assertIn('tokenizers', locked)
        self.assertTrue(all(len(digest) == 64 for digest in locked.values()))

    def test_wheel_verification_requires_exact_locked_files(self):
        data = b'fixture wheel bytes'
        digest = hashlib.sha256(data).hexdigest()
        locked = {'fixture': digest}
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            (directory / 'fixture-1.0-py3-none-any.whl').write_bytes(data)
            self.assertEqual(len(verify_wheels(directory, locked)), 1)
            (directory / 'other-1.0-py3-none-any.whl').write_bytes(data)
            with self.assertRaisesRegex(ValueError, 'differs from lock'):
                verify_wheels(directory, locked)

    def test_wheel_verification_rejects_hash_mismatch(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            (directory / 'fixture-1.0-py3-none-any.whl').write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError, 'hash_mismatch'):
                verify_wheels(directory, {'fixture': hashlib.sha256(b'expected').hexdigest()})

    def test_existing_valid_model_is_reused(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp) / 'model'
            directory.mkdir()
            (directory / 'model.bin').write_bytes(b'preserve')
            with patch('tools.model_image.verify_image', return_value={'abi_version': 2}) as verify:
                self.assertTrue(_existing_model_is_reusable(directory))
                verify.assert_called_once_with(directory, abi_version=2)
            self.assertEqual((directory / 'model.bin').read_bytes(), b'preserve')

    def test_existing_invalid_model_is_preserved_and_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp) / 'model'
            directory.mkdir()
            marker = directory / 'keep.txt'
            marker.write_text('keep')
            with patch('tools.model_image.verify_image', side_effect=ValueError('bad image')):
                with self.assertRaisesRegex(ValueError, 'choose a new --model-output'):
                    _existing_model_is_reusable(directory)
            self.assertEqual(marker.read_text(), 'keep')

    def test_exact_existing_wheel_directory_is_reused(self):
        data = b'fixture wheel bytes'
        digest = hashlib.sha256(data).hexdigest()
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            wheel = directory / 'fixture-1.0-py3-none-any.whl'
            wheel.write_bytes(data)
            self.assertTrue(_existing_wheels_are_reusable(directory, {'fixture': digest}))
            (directory / 'notes.txt').write_text('preserve')
            with self.assertRaisesRegex(ValueError, 'outside the locked wheel set'):
                _existing_wheels_are_reusable(directory, {'fixture': digest})
            self.assertEqual(wheel.read_bytes(), data)
            self.assertTrue((directory / 'notes.txt').exists())


if __name__ == '__main__':
    unittest.main()
