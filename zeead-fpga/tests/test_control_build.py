import tempfile
import unittest
from pathlib import Path
from tools.control_build import ARTIFACTS, ROOT, begin, inputs, finish, sources, verify


class ControlBuildTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for name in sources(ROOT):
            target = self.root / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes((ROOT / name).read_bytes())
        begin(self.root)
        for name in ARTIFACTS:
            (self.root / 'build/control' / name).write_text(name)

    def test_missing_receipt_and_interrupted_rebuild(self):
        with self.assertRaises(FileNotFoundError):
            verify(self.root)
        finish(self.root)
        verify(self.root)
        begin(self.root)
        with self.assertRaises(FileNotFoundError):
            verify(self.root)

    def test_staged_input_validation_does_not_accept_firmware(self):
        self.assertEqual(inputs(self.root), sources(self.root))
        with self.assertRaises(FileNotFoundError):
            verify(self.root)
        source = self.root / 'rtl/vector_dma.sv'
        source.write_text(source.read_text() + '\n// changed after synthesis\n')
        with self.assertRaises(ValueError):
            inputs(self.root)

    def test_synthesis_hook_drift_invalidates_inputs(self):
        hook = self.root / 'scripts/synth_limits.tcl'
        hook.write_text(hook.read_text() + '\nset_param synth.maxThreads 8\n')
        with self.assertRaises(ValueError):
            inputs(self.root)

    def test_changed_sources_during_and_after_build(self):
        source = self.root / 'rtl/vector_dma.sv'
        original = source.read_text()
        source.write_text(original + '\n// changed\n')
        with self.assertRaises(ValueError):
            finish(self.root)
        source.write_text(original)
        finish(self.root)
        source.write_text(original + '\n// changed\n')
        with self.assertRaises(ValueError):
            verify(self.root)

    def test_artifact_replacement_and_new_rtl(self):
        finish(self.root)
        bit = self.root / 'build/control/bitnet-control.bit'
        original = bit.read_bytes()
        bit.write_bytes(b'stale bitstream')
        with self.assertRaises(ValueError):
            verify(self.root)
        bit.write_bytes(original)
        (self.root / 'rtl/new_engine.sv').write_text('module new_engine; endmodule')
        with self.assertRaises(ValueError):
            verify(self.root)
