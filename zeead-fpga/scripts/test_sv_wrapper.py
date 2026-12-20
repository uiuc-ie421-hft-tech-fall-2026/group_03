"""Regression checks for multi-module sources and qualified package widths."""
from pathlib import Path
import tempfile
import unittest
import subprocess
import sys

from sv_wrapper import module_sources, prepare_source


class WrapperTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.path = Path(self.directory.name) / 'example.sv'
        (self.path.parent / 'dims.sv').write_text(
            'package dims; localparam int DEPTH = 2048; '
            'localparam int WIDTH = $clog2(DEPTH); endpackage')

    def test_multiple_modules_repeated_imports(self):
        source = '''`timescale 1ns / 1ps
import dims::*;
module first(input logic [dims::WIDTH-1:0] a); endmodule : first
import dims::*;
module second(output logic [WIDTH-1:0] b);
initial $display("module fake; endmodule");
endmodule
'''
        results = [prepare_source(s, self.path) for s in module_sources(source)]
        self.assertEqual([r[0] for r in results], ['first_wrapper', 'second_wrapper'])
        for _, wrapper, _ in results:
            self.assertIn('[($clog2((2048)))-1:0]', wrapper)
            self.assertIn('2048', wrapper)
            self.assertNotIn('dims::', wrapper)
            self.assertIn('`timescale 1ns / 1ps', wrapper)

    def test_qualified_constant_is_not_shadowed_by_parameter(self):
        _, wrapper, _ = prepare_source('''import dims::*;
module example #(parameter WIDTH = 3)(
input logic [WIDTH-1:0] a, input logic [dims::WIDTH-1:0] b);
endmodule''', self.path)
        self.assertIn('[WIDTH-1:0] a', wrapper)
        self.assertIn('2048', wrapper)

    def test_unknown_qualified_constant_rejected(self):
        with self.assertRaisesRegex(ValueError, 'Unsupported header expression'):
            prepare_source('import dims::*; module example('
                           'input logic [dims::MISSING-1:0] a); endmodule', self.path)

    def test_nested_modules_rejected(self):
        with self.assertRaisesRegex(ValueError, 'Nested modules'):
            list(module_sources('module a(); module b(); endmodule endmodule'))

    def test_no_project_cli(self):
        self.path.write_text('module example(input logic clk, output logic value); assign value=clk; endmodule')
        project = self.path.parent / 'does-not-exist.xpr'
        command = [sys.executable, str(Path(__file__).with_name('sv_wrapper.py')),
                   str(self.path), '--project', str(project), '--no-project']
        subprocess.run(command, check=True, capture_output=True)
        wrapper = self.path.with_name('example_wrapper.v')
        original = wrapper.read_bytes()
        subprocess.run(command, check=True, capture_output=True)
        self.assertEqual(wrapper.read_bytes(), original)
        self.assertFalse(project.exists())


if __name__ == '__main__':
    unittest.main()
