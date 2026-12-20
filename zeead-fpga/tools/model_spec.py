"""Pinned source tensor contract and versioned accelerator DDR layout."""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ALIGNMENT = 4096
REGION_BYTES = 2 * 1024**3
MODEL_ABI = 2  # Five-trit projection rows; RC1's ABI 1 remains on its protected branch.


def config():
    data = (ROOT / 'model/config.json').read_bytes()
    lock = json.loads((ROOT / 'model/source.lock.json').read_text())
    expected = next(f for f in lock['files'] if f['name'] == 'config.json')
    if hashlib.sha256(data).hexdigest() != expected['sha256']:
        raise ValueError('Model configuration does not match source.lock.json')
    return json.loads(data)


def align(n):
    return (n + ALIGNMENT - 1) // ALIGNMENT * ALIGNMENT


def tensor_contract(cfg):
    """Yield (checkpoint name, source dtype, logical shape, storage format)."""
    h, f = cfg['hidden_size'], cfg['intermediate_size']
    k = cfg['num_key_value_heads'] * (h // cfg['num_attention_heads'])
    yield 'model.embed_tokens.weight', 'BF16', [cfg['vocab_size'], h], 'bf16_le'
    for layer in range(cfg['num_hidden_layers']):
        prefix = f'model.layers.{layer}.'
        for name, size in [('input_layernorm', h), ('post_attention_layernorm', h),
                           ('self_attn.attn_sub_norm', h), ('mlp.ffn_sub_norm', f)]:
            yield prefix + name + '.weight', 'BF16', [size], 'bf16_le'
        for name, rows, cols in [('self_attn.q_proj', h, h), ('self_attn.k_proj', k, h),
                                 ('self_attn.v_proj', k, h), ('self_attn.o_proj', h, h),
                                 ('mlp.gate_proj', f, h), ('mlp.up_proj', f, h),
                                 ('mlp.down_proj', h, f)]:
            yield prefix + name + '.weight_scale', 'BF16', [1], 'bf16_le'
            yield prefix + name + '.weight', 'U8', [rows, cols], 'ternary_u2_rowmajor'
    yield 'model.norm.weight', 'BF16', [h], 'bf16_le'


def validate_header(header, cfg):
    expected = set()
    for name, dtype, shape, fmt in tensor_contract(cfg):
        expected.add(name)
        source_shape = [shape[0] // 4, shape[1]] if fmt == 'ternary_u2_rowmajor' else shape
        if fmt == 'ternary_u2_rowmajor' and (shape[0] % 4 or shape[1] % 4):
            raise ValueError(f'Unaligned ternary matrix: {name}')
        actual = header.get(name, {})
        if actual.get('dtype') != dtype or actual.get('shape') != source_shape:
            raise ValueError(f'Checkpoint tensor mismatch: {name}: {actual}')
    if set(header) - {'__metadata__'} != expected:
        raise ValueError('Unexpected or missing checkpoint tensors')
    # Reject overlapping, gapped, negative, or incorrectly sized payload ranges.
    end = 0
    for name, entry in sorted(((n, e) for n, e in header.items() if n != '__metadata__'),
                              key=lambda item: item[1]['data_offsets'][0]):
        elements = 1
        for dim in entry['shape']:
            elements *= dim
        size = elements * (2 if entry['dtype'] == 'BF16' else 1)
        if entry['data_offsets'] != [end, end + size]:
            raise ValueError(f'Invalid checkpoint payload range: {name}')
        end += size
    return end


def layout(cfg=None, abi_version=MODEL_ABI):
    if abi_version not in (1, 2):
        raise ValueError('Unsupported model layout ABI')
    cfg = config() if cfg is None else cfg
    tensors, offset = [], ALIGNMENT  # first page: image header
    for name, dtype, shape, fmt in tensor_contract(cfg):
        elements = 1
        for dim in shape:
            elements *= dim
        size = elements // 4 if fmt == 'ternary_u2_rowmajor' else elements * 2
        extra = {}
        if fmt == 'ternary_u2_rowmajor' and abi_version == 2:
            fmt = 'ternary_radix3_5_rowmajor'
            extra['row_stride_bytes'] = 16*((shape[1]+79)//80)
            size = shape[0]*extra['row_stride_bytes']
        tensors.append(dict(name=name, offset=offset, bytes=size, shape=shape, format=fmt, **extra))
        offset = align(offset + size)
    model_bytes = offset
    hd = cfg['hidden_size'] // cfg['num_attention_heads']
    kv_shape = [cfg['num_hidden_layers'], 2, cfg['num_key_value_heads'],
                cfg['max_position_embeddings'], hd]
    kv_bytes = 2
    for dim in kv_shape:
        kv_bytes *= dim
    kv = dict(offset=offset, bytes=kv_bytes, shape=kv_shape, format='bf16_le',
              axes=['layer', 'key_or_value', 'kv_head', 'position', 'head_element'])
    offset = align(offset + kv_bytes)
    # Explicit scratch reservation; the compute engine will refine its sublayout.
    scratch = dict(offset=offset, bytes=16 * 1024**2)
    used = offset + scratch['bytes']
    if used > REGION_BYTES-4096:
        raise ValueError('Model and KV cache overlap the resident-marker page')
    return dict(abi_version=abi_version, alignment=ALIGNMENT, region_bytes=REGION_BYTES,
                address_mode='relative_to_runtime_ddr_base', model_bytes=model_bytes,
                used_bytes=used, tensors=tensors, kv_cache=kv, scratch=scratch,
                aliases={'lm_head.weight': 'model.embed_tokens.weight'})


def sv_package(cfg, memory):
    values = dict(N_LAYERS=cfg['num_hidden_layers'], HIDDEN_DIM=cfg['hidden_size'],
                  FFN_DIM=cfg['intermediate_size'], N_HEADS=cfg['num_attention_heads'],
                  N_KV_HEADS=cfg['num_key_value_heads'],
                  HEAD_DIM=cfg['hidden_size'] // cfg['num_attention_heads'],
                  VOCAB_SIZE=cfg['vocab_size'], MAX_CONTEXT_LEN=cfg['max_position_embeddings'],
                  TOKEN_W=32, MODEL_ABI=memory['abi_version'], MODEL_BYTES=memory['model_bytes'],
                  KV_OFFSET=memory['kv_cache']['offset'], KV_BYTES=memory['kv_cache']['bytes'],
                  SCRATCH_OFFSET=memory['scratch']['offset'], DDR_USED_BYTES=memory['used_bytes'])
    return ('// Generated by tools.pack_model; do not edit.\npackage bitnet_model_pkg;\n' +
            ''.join(f'    localparam int {k} = {v};\n' for k, v in values.items()) +
            'endpackage\n')


LAYER_TENSORS = {
    'INPUT_NORM': 'input_layernorm.weight',
    'POST_NORM': 'post_attention_layernorm.weight',
    'ATTN_NORM': 'self_attn.attn_sub_norm.weight',
    'FFN_NORM': 'mlp.ffn_sub_norm.weight',
    **{label+'_'+kind.upper(): module+'.'+kind
       for label,module in [('Q','self_attn.q_proj'),('K','self_attn.k_proj'),
                            ('V','self_attn.v_proj'),('O','self_attn.o_proj'),
                            ('GATE','mlp.gate_proj'),('UP','mlp.up_proj'),('DOWN','mlp.down_proj')]
       for kind in ['weight','weight_scale']},
}


def layer_constants(cfg, memory):
    """Derive and validate the affine tensor layout used by the PL sequencer."""
    abi = memory.get('abi_version')
    if abi not in (1, 2): raise ValueError('Unsupported model layout ABI')
    tensors={t['name']:t for t in memory['tensors']}
    if len(tensors)!=len(memory['tensors']) or cfg['num_hidden_layers']<2:
        raise ValueError('Expected unique tensors and at least two repeated decoder layers')
    base=tensors['model.layers.0.input_layernorm.weight']['offset']
    stride=tensors['model.layers.1.input_layernorm.weight']['offset']-base
    if stride<=0: raise ValueError('Layer stride must be positive')
    result={'LAYER0_OFFSET':base,'LAYER_STRIDE_BYTES':stride,
            'EMBEDDING_OFFSET':tensors['model.embed_tokens.weight']['offset'],
            'FINAL_NORM_OFFSET':tensors['model.norm.weight']['offset']}
    hidden=cfg['hidden_size']; ffn=cfg['intermediate_size']
    kv=hidden//cfg['num_attention_heads']*cfg['num_key_value_heads']
    matrix_shapes={'Q':[hidden,hidden],'K':[kv,hidden],'V':[kv,hidden],
                   'O':[hidden,hidden],'GATE':[ffn,hidden],'UP':[ffn,hidden],'DOWN':[hidden,ffn]}
    for label,suffix in LAYER_TENSORS.items():
        offset=tensors['model.layers.0.'+suffix]['offset']-base
        if offset<0: raise ValueError('Layer tensor precedes layer base')
        result[label+'_OFFSET']=offset
        shape=([1] if label.endswith('_WEIGHT_SCALE') else
               matrix_shapes[label.split('_')[0]] if label.endswith('_WEIGHT') else
               [ffn if label=='FFN_NORM' else hidden])
        ternary=len(shape)==2
        row_stride = 16*((shape[1]+79)//80) if ternary and abi==2 else None
        size=(shape[0]*row_stride if abi==2 else shape[0]*shape[1]//4) if ternary else shape[0]*2
        fmt = ('ternary_radix3_5_rowmajor' if abi==2 else 'ternary_u2_rowmajor') if ternary else 'bf16_le'
        for layer in range(cfg['num_hidden_layers']):
            entry=tensors[f'model.layers.{layer}.'+suffix]
            if (entry['offset']!=base+layer*stride+offset or entry['offset']%16 or
                entry['shape']!=shape or entry['format']!=fmt or
                (row_stride is not None and entry.get('row_stride_bytes')!=row_stride) or
                entry['bytes']!=size or entry['offset']+size>memory['model_bytes'] or offset+size>stride):
                raise ValueError(f'Layer tensor does not match the strided hardware layout: {entry["name"]}')
    if any(not 0<=value<2**32 for value in result.values()):
        raise ValueError('Layer constants exceed 32-bit relative addressing')
    return result


def layer_sv_package(cfg, memory):
    return ('// Generated by tools.gen_model_spec / tools.pack_model; do not edit.\n'
            'package bitnet_layer_pkg;\n'+
            ''.join(f'    localparam logic [31:0] {name} = 32\'d{value};\n'
                    for name,value in layer_constants(cfg,memory).items())+
            'endpackage\n')
