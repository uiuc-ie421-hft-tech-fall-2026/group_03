import contextlib
import io
import json
from pathlib import Path
import struct
import tempfile
import unittest

from tools.board_memory import ROOT, verify


class MemoryGuardTest(unittest.TestCase):
    def test_reserved_ddr_guard(self):
        cfg = json.loads((ROOT / 'boards/kv260/memory.json').read_text())
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            dt, iomem = root / 'dt', root / 'iomem'
            node = dt / 'reserved-memory' / cfg['reserved_node']
            node.mkdir(parents=True)
            (node / 'reg').write_bytes(struct.pack('>4I', 8, 0, 0, 0x80000000))
            (node / 'no-map').touch()
            iomem.write_text('00000000-7fefffff : System RAM\n800000000-87fffffff : reserved\n')
            with contextlib.redirect_stdout(io.StringIO()):
                verify(cfg, dt, iomem)
            iomem.write_text('00000000-7fefffff : System RAM\n800000000-87fffffff : System RAM\n')
            with self.assertRaisesRegex(ValueError, 'overlaps'):
                verify(cfg, dt, iomem)
            iomem.write_text('00000000-00000000 : System RAM\n')
            with self.assertRaisesRegex(ValueError, 'masked'):
                verify(cfg, dt, iomem)
            (node / 'no-map').unlink()
            with self.assertRaisesRegex(ValueError, 'no matching'):
                verify(cfg, dt, iomem)


if __name__ == '__main__':
    unittest.main()
