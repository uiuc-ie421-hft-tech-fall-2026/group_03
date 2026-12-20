"""Execute selected, verified upstream definitions with a pinned CPU PyTorch.

The selected numerical function and class bodies are unchanged. Import/decorator
plumbing is adapted, and the training-only gradient-checkpointing base is replaced
with nn.Module. Eager execution makes explicit dtype boundaries visible; optional
compilation retains the upstream torch.compile decorators. Only default RoPE and
eager attention are supported by this inference-only oracle.
"""
import ast
import torch
from tools.fetch_reference import fetch


def definitions(compiled=False):
    if torch.__version__!='2.8.0+cpu':
        raise RuntimeError('Install requirements-reference.txt from the CPU wheel index')
    directory=fetch(check=True)
    namespace=dict(torch=torch,nn=torch.nn,F=torch.nn.functional,VALUES_PER_ITEM=4,
                   GradientCheckpointingLayer=torch.nn.Module)
    selections={'bitnet.py':{'unpack_weights','WeightQuant','ActQuant','AutoBitLinear'},
                'activations.py':{'ReLUSquaredActivation'},
                'modeling_rope_utils.py':{'_compute_default_rope_parameters'},
                'modeling_bitnet.py':{'BitNetRMSNorm','BitNetMLP','rotate_half','apply_rotary_pos_emb',
                                     'repeat_kv','eager_attention_forward','BitNetAttention',
                                     'BitNetDecoderLayer','BitNetRotaryEmbedding'}}
    for filename,names in selections.items():
        tree=ast.parse((directory/filename).read_text(),filename=filename)
        chosen=[node for node in tree.body if isinstance(node,(ast.FunctionDef,ast.ClassDef)) and node.name in names]
        if {node.name for node in chosen}!=names:
            raise ValueError('Reference definitions changed')
        for node in chosen:
            for child in ast.walk(node):
                if isinstance(child,(ast.FunctionDef,ast.ClassDef)):
                    child.decorator_list=[d for d in child.decorator_list if
                        ast.unparse(d) in {'staticmethod'} or (compiled and ast.unparse(d)=='torch.compile')]
        future=ast.ImportFrom(module='__future__',names=[ast.alias(name='annotations')],level=0)
        module=ast.Module(body=[future,*chosen],type_ignores=[])
        exec(compile(ast.fix_missing_locations(module),filename,'exec'),namespace)
    class Activations:
        def __getitem__(self,name):
            if name!='relu2':
                raise ValueError('Only the pinned relu2 activation is supported')
            return namespace['ReLUSquaredActivation']()
    namespace['ACT2FN']=Activations()
    namespace['ROPE_INIT_FUNCTIONS']={'default':namespace['_compute_default_rope_parameters']}
    return namespace
