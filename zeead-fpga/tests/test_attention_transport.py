"""Reject corrupted fixture transfers before launching the physical benchmark."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from tools import board_attention


class AttentionTransportTests(unittest.TestCase):
    def test_corrupt_or_nonlocal_fixture_never_launches_hardware(self):
        for name,data in [('head.bin',b'corrupted'),('../head.bin',b'expected')]:
            with self.subTest(name=name),tempfile.TemporaryDirectory() as directory:
                root=Path(directory); (root/'head.bin').write_bytes(data)
                manifest={'fixtures':[{'file':name,'bytes':8,
                          'sha256':hashlib.sha256(b'expected').hexdigest()}]}
                (root/'manifest.json').write_text(json.dumps(manifest))
                results=root/'results.json'; results.write_text('{"passed":true}')
                with patch.object(sys,'argv',['board_attention',str(root),str(results)]),\
                     patch.object(board_attention.subprocess,'run') as run:
                    with self.assertRaises(ValueError): board_attention.main()
                    run.assert_not_called()
                self.assertFalse(results.exists(),'Stale passing results must be removed')

    def test_verified_completion_records_manifest_and_boot(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory); payload=b'expected'; (root/'head.bin').write_bytes(payload)
            manifest={'reference_sha256':'reference', 'fixtures':[{'file':'head.bin','bytes':len(payload),
                      'sha256':hashlib.sha256(payload).hexdigest()}]}
            manifest_bytes=json.dumps(manifest).encode(); (root/'manifest.json').write_bytes(manifest_bytes)
            result_path=root/'result.json'
            def benchmark(command,check):
                self.assertTrue(check)
                self.assertEqual(command[2:],[str(root/'head.bin')])
                Path(command[1]).write_text(json.dumps({'passed':True,'records':[{'fixture':'head.bin'}]}))
            with patch.object(sys,'argv',['board_attention',str(root),str(result_path)]),\
                 patch.object(board_attention.subprocess,'run',side_effect=benchmark):
                board_attention.main()
            result=json.loads(result_path.read_text())
            self.assertEqual(result['fixture_manifest_sha256'],hashlib.sha256(manifest_bytes).hexdigest())
            self.assertEqual(result['reference_sha256'],'reference')
            self.assertEqual(result['boot_id'],Path('/proc/sys/kernel/random/boot_id').read_text().strip())


if __name__=='__main__': unittest.main()
