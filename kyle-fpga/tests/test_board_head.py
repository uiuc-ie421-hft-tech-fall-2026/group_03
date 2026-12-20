"""Reject head measurements whose traffic disagrees with the advertised firmware."""
import copy
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from tools.board_head import main, validate_result


class HeadResultTests(unittest.TestCase):
    fixtures = [{'selected_token': 17, 'selected_logit': 0x4620}]

    def result(self, capabilities):
        return dict(passed=True, errors=0, compared_logits=128256,
                    capabilities=capabilities, records=[
            dict(fixture=0, capture=capture, status=2, errors=0,
                 selected_token=17, selected_logit=0x4620, cycles=20000000,
                 read_beats=41042560 if capabilities & 16384 else 41042240,
                 write_beats=16032 if capture else 0)
            for capture in (True, False)])

    def test_single_and_parallel_traffic(self):
        for capabilities in (0x1fff, 0x3fff, 0x7fff):
            with self.subTest(capabilities=capabilities):
                result = self.result(capabilities)
                self.assertTrue(validate_result(result, self.fixtures))
                result['records'][1]['read_beats'] += 320
                self.assertFalse(validate_result(result, self.fixtures))

    def test_capability_must_match_traffic(self):
        result = self.result(0x7fff)
        result['capabilities'] = 0x3fff
        self.assertFalse(validate_result(result, self.fixtures))
        for capabilities in (None, '32767', -1, 0, True):
            result['capabilities'] = capabilities
            self.assertFalse(validate_result(result, self.fixtures))

    def test_explicit_wider_head_contract(self):
        for ports in (3, 4):
            result = self.result(0x7fff)
            for record in result['records']:
                record['read_beats'] = (128256 + ports) * 320
            self.assertTrue(validate_result(result, self.fixtures, head_ports=ports))
            self.assertFalse(validate_result(result, self.fixtures))
            self.assertFalse(validate_result(result, self.fixtures, head_ports=5-ports))
            result['records'][0]['write_beats'] -= 1
            self.assertFalse(validate_result(result, self.fixtures, head_ports=ports))
        for ports in (True, 0, 5, '3'):
            self.assertFalse(validate_result(self.result(0x7fff), self.fixtures, head_ports=ports))
        self.assertFalse(validate_result(self.result(0x3fff), self.fixtures, head_ports=3))

    def test_fault_selection_and_capture_are_still_checked(self):
        result = self.result(0x7fff)
        for field, value in [('selected_token', 18), ('errors', 2),
                             ('status', 10), ('write_beats', 0)]:
            bad = copy.deepcopy(result)
            bad['records'][0][field] = value
            self.assertFalse(validate_result(bad, self.fixtures))

    def test_decoder_prefix_and_cycles(self):
        result = self.result(0x7fff)
        for record in result['records']:
            record.update(kv_prefix=5, decoder_cycles=10000000)
        self.assertTrue(validate_result(result, self.fixtures, 5))
        result['records'][1]['kv_prefix'] = 4
        self.assertFalse(validate_result(result, self.fixtures, 5))

    def test_cli_passes_explicit_width_to_native_benchmark(self):
        # Exercise the Python/native boundary: accepting wider traffic only in
        # validate_result is insufficient when the native checker assumes two.
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            fixture = root / 'fixture.bin'
            fixture.write_bytes(bytes(261664))
            benchmark = root / 'head_bench'
            benchmark.write_bytes(b'test benchmark')
            fixture_meta = dict(self.fixtures[0], file=fixture.name, bytes=261664,
                                sha256=hashlib.sha256(fixture.read_bytes()).hexdigest())
            (root / 'manifest.json').write_text(json.dumps(dict(
                abi_version=1, model_image_sha256='model-hash', fixtures=[fixture_meta])))
            output = root / 'results.json'
            for ports in (3, 4):
                def native(command):
                    self.assertEqual(command, [str(benchmark), '--head-ports', str(ports),
                                               str(output), str(root / 'model.bin'), str(fixture)])
                    result = self.result(0x7fff)
                    for record in result['records']:
                        record['read_beats'] = (128256 + ports) * 320
                    result.update(decoder_chained=False, model_verified_bytes=1024)
                    output.write_text(json.dumps(result))
                    Path(str(output) + '.fixture0.bin').write_bytes(bytes(256512))
                    return subprocess.CompletedProcess(command, 0)
                with patch('sys.argv', ['board_head', str(root), str(root), str(output),
                                        '--head-ports', str(ports), '--benchmark', str(benchmark)]), \
                     patch('tools.board_head.verify_image', return_value=dict(
                         image_sha256='model-hash', model_bytes=1024)), \
                     patch('tools.board_head.subprocess.run', side_effect=native):
                    main()
                self.assertTrue(json.loads(output.read_text())['passed'])


if __name__ == '__main__':
    unittest.main()
