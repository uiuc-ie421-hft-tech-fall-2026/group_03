import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from tools.board_model_cache import identity, marker_bytes, prepare
from tools.model_spec import ROOT, config, layout


class ModelCacheTests(unittest.TestCase):
    def run_case(self, mode='reuse', changed=False, probe_failure=False, load_failure=False):
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)
            state=path/'state.json'
            result=path/'result.json'
            key=dict(boot='boot-a', image_sha256='a'*64, manifest_sha256='b'*64)
            state.write_text(json.dumps(dict(identity={**key, 'boot':'old'} if changed else key, nonce='n')))
            calls=[]
            def execute(command, **kwargs):
                calls.append(command)
                if 'probe' in command:
                    result.write_text(json.dumps(dict(passed=True, verified_bytes=0)))
                    return subprocess.CompletedProcess(command, 1 if probe_failure else 0)
                self.assertFalse(state.exists(), 'Old cache must be invalidated before full load')
                if load_failure:
                    raise subprocess.CalledProcessError(1, command)
                result.write_text(json.dumps(dict(passed=True, verified_bytes=123)))
                return subprocess.CompletedProcess(command, 0)
            with patch('tools.board_model_cache.identity', return_value=key), patch('tools.board_model_cache.subprocess.run', side_effect=execute):
                if load_failure:
                    with self.assertRaises(subprocess.CalledProcessError):
                        prepare(path, result, mode, state)
                    self.assertFalse(state.exists())
                    return
                prepare(path, result, mode, state)
            data=json.loads(result.read_text())
            expected=mode=='reuse' and not changed and not probe_failure
            self.assertEqual(data['reused'], expected)
            self.assertEqual(len(calls), 2 if probe_failure and not changed and mode=='reuse' else 1)
            self.assertEqual(data['verified_bytes'], 0 if expected else 123)

    def test_reuse_does_not_claim_body_validation(self): self.run_case()
    def test_changed_identity_forces_load(self): self.run_case(changed=True)
    def test_full_mode_bypasses_probe(self): self.run_case(mode='full')
    def test_marker_or_header_failure_forces_load(self): self.run_case(probe_failure=True)
    def test_failed_reload_invalidates_cache(self): self.run_case(mode='full', load_failure=True)

    def test_marker_binds_boot_packing_and_nonce(self):
        key=dict(boot='a', image_sha256='b', manifest_sha256='c')
        marker=marker_bytes(key, 'n')
        self.assertEqual(len(marker), 4096)
        for field in key:
            self.assertNotEqual(marker, marker_bytes({**key, field:'different'}, 'n'))
        self.assertNotEqual(marker, marker_bytes(key, 'other'))

    def test_file_and_boot_changes_break_identity(self):
        manifest=layout()
        manifest.update(source=json.loads((ROOT/'model/source.lock.json').read_text()),
                        config=config(), image_sha256='0'*64)
        for tensor in manifest['tensors']: tensor['sha256']='0'*64
        with tempfile.TemporaryDirectory() as directory:
            path=Path(directory)
            (path/'manifest.json').write_text(json.dumps(manifest))
            # Sparse file: identity checks must not read or validate the body.
            with (path/'model.bin').open('wb') as file: file.truncate(manifest['model_bytes'])
            first=identity(path, 'boot-a')
            self.assertNotEqual(first, identity(path, 'boot-b'))
            with (path/'model.bin').open('r+b') as file: file.write(b'changed')
            self.assertNotEqual(first, identity(path, 'boot-a'))
            with (path/'model.bin').open('r+b') as file: file.truncate(8)
            with self.assertRaisesRegex(ValueError, 'size'): identity(path, 'boot-a')


if __name__=='__main__': unittest.main()
