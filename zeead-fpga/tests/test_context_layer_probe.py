"""A physical comparison failure must fail the command while retaining evidence."""
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import numpy as np
from tools.fetch_model import sha256
from tools.model_spec import ROOT
from tools.context_layer_probe import STRIDE


class ContextLayerProbeTest(unittest.TestCase):
    def test_comparison_exit_status_and_evidence(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory=Path(temporary); trace=directory/'trace'; probes=directory/'probes'
            trace.mkdir(); probes.mkdir()
            inputs=np.zeros((1,2560),dtype=np.uint16)
            np.savez(trace/'vectors.npz',**{'layer0.input':inputs,'layer0.output':inputs})
            (trace/'results.json').write_text(json.dumps(dict(passed=True,positions=1,
                vectors_sha256=sha256(trace/'vectors.npz'))))
            (probes/'layer0.bin').write_bytes(struct.pack('<8s6I',b'BNTLSEQ1',0,1,2560,0,0,0)+inputs.tobytes())
            (probes/'layer0.json').write_text(json.dumps(dict(execution_passed=True,layer=0,positions=1,
                records=[dict(position=0,status=2,stages=18 << 8,detail=0,attention=0)])))
            for mismatch in (False,True):
                capture=bytearray(STRIDE)
                if mismatch: capture[0x26000]=1
                (probes/'layer0.capture.bin').write_bytes(capture)
                run=subprocess.run([sys.executable,'-m','tools.context_layer_probe','compare',
                    '--trace',str(trace),'--directory',str(probes),'--layers','0','--positions','1'],
                    cwd=ROOT,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
                self.assertEqual(run.returncode,1 if mismatch else 0,run.stdout)
                result=json.loads((probes/'comparison.json').read_text())
                self.assertEqual(result['all_outputs_equal'],not mismatch)
                self.assertEqual(result['layers'][0]['total_mismatches'],int(mismatch))
                self.assertEqual(result['layers'][0]['capture_sha256'],sha256(probes/'layer0.capture.bin'))


if __name__=='__main__':unittest.main()
