"""Independent integer references for streamed ternary matrix-vector tests."""
import json
from pathlib import Path
import numpy as np
from tools.pack_model import read_header
from tools.numerical import bf16,bf16_bits,bf16_float,activation_quant


def generate(output: Path, checkpoint: Path | None = None, quick: bool = False):
    if quick and checkpoint is not None:
        raise ValueError('Quick matrix-vector fixtures cannot include checkpoint matrices')
    rng = np.random.default_rng(26064)
    cases = []

    def add(name, codes, activation=None, activation_fault=0, weight_fault=0, int16=False, bf16_output=False, shift=-14, scale=0x3c23, bf16_input=False):
        rows, cols = codes.shape
        if activation is None and bf16_input:
            activation=bf16_bits(rng.normal(size=cols).astype(np.float32))
        if activation is None:
            activation = rng.integers(-32768 if int16 else -128, 32768 if int16 else 128, size=cols, dtype=np.int32).astype('<i2' if int16 else 'i1')
        # Widen before arithmetic; code 3 reports an error and contributes zero.
        signed = np.where(codes == 3, 0, codes.astype(np.int32)-1)
        core_activation=activation
        quant_error=0
        if bf16_input:
            raw=bf16_float(activation); invalid=~np.isfinite(raw)
            finite=np.where(invalid,np.float32(0),raw)
            maximum=np.max(np.abs(finite))
            shift=-31 if maximum<np.float32(1e-5) else (int(bf16_bits(maximum))>>7)-141
            _,_,dequantized=activation_quant(finite)
            core_activation=np.ldexp(dequantized,-shift).astype('<i2')
            quant_error=256 if invalid.any() else 0
        expected = signed @ core_activation.astype(np.int32)
        errors = int(activation_fault != 0)*2 | int(weight_fault != 0)*4 | int(np.any(codes == 3))*8
        with np.errstate(all='ignore'):
            linear=bf16(np.ldexp(expected.astype(np.float32),shift))
            scaled=bf16_bits(linear*bf16_float(np.uint16(scale)))
        output_error=128 if bf16_output and (not np.isfinite(linear).all() or (scale&0x7f80)==0x7f80 or np.any((scaled&0x7f80)==0x7f80)) else 0
        cases.append((name,codes,activation,expected,errors,activation_fault,weight_fault,int16,bf16_output,shift,scale,scaled,output_error|quant_error,bf16_input,core_activation))

    for rows, cols in [(1,64), (9,64), (5,2560), (7,6912)]:
        add(f'random_{rows}x{cols}', rng.integers(0,3,size=(rows,cols),dtype=np.uint8))
    for code in [0,1,2,3]:
        add(f'int8_min_code_{code}', np.full((3,6912),code,dtype=np.uint8), np.full(6912,-128,dtype=np.int8))
    add('activation_last_error',rng.integers(0,3,size=(3,2560),dtype=np.uint8),activation_fault=1)
    add('weight_last_error',rng.integers(0,3,size=(3,2560),dtype=np.uint8),weight_fault=1)
    for rows, cols in [(1,64), (9,64), (5,2560), (7,6912)]:
        add(f'int16_random_{rows}x{cols}', rng.integers(0,3,size=(rows,cols),dtype=np.uint8), int16=True)
    for code in [0,1,2,3]:
        add(f'int16_min_code_{code}', np.full((3,6912),code,dtype=np.uint8),
            np.full(6912,-32768,dtype='<i2'), int16=True)
    add('int16_activation_last_error',rng.integers(0,3,size=(3,2560),dtype=np.uint8),activation_fault=1,int16=True)
    add('int16_weight_last_error',rng.integers(0,3,size=(3,2560),dtype=np.uint8),weight_fault=1,int16=True)
    for rows in [1,4,5,8,9,17]:
        add(f'bf16_output_{rows}x2560',rng.integers(0,3,size=(rows,2560),dtype=np.uint8),int16=True,bf16_output=True)
    add('bf16_output_overflow',np.full((5,64),2,dtype=np.uint8),np.full(64,32767,dtype='<i2'),
        int16=True,bf16_output=True,shift=113,scale=0x7f7f)
    add('bf16_output_nan',np.full((9,64),2,dtype=np.uint8),int16=True,bf16_output=True,scale=0x7fc0)
    add('bf16_output_invalid_trit',np.full((5,64),3,dtype=np.uint8),int16=True,bf16_output=True,scale=0x7f80)
    checkpoint_rows = 0
    if checkpoint is not None:
        header, start = read_header(checkpoint)
        with checkpoint.open('rb') as source:
            for name, entry in sorted(header.items()):
                if entry.get('dtype') != 'U8' or '.layers.0.' not in name:
                    continue
                quarter, cols = entry['shape']
                selected = [0, quarter-1, quarter, 2*quarter, 4*quarter-1]
                codes = np.empty((len(selected),cols),dtype=np.uint8)
                for index,row in enumerate(selected):
                    plane, source_row = divmod(row,quarter)
                    source.seek(start+entry['data_offsets'][0]+source_row*cols)
                    codes[index] = (np.frombuffer(source.read(cols),dtype=np.uint8)>>(plane*2))&3
                add(name,codes)
                add(name+'_int16',codes,int16=True)
                scale_entry=header[name.removesuffix('.weight')+'.weight_scale']
                if scale_entry['dtype']!='BF16' or scale_entry['data_offsets'][1]-scale_entry['data_offsets'][0]!=2:
                    raise ValueError('Projection weight scale must be one BF16 scalar')
                source.seek(start+scale_entry['data_offsets'][0])
                weight_scale=int.from_bytes(source.read(2),'little')
                add(name+'_native_scale',codes,bf16_input=True,bf16_output=True,scale=weight_scale)
                checkpoint_rows += 3*len(selected)
    for rows,cols in [(1,64),(5,2560),(9,6912)]:
        add(f'bf16_input_{rows}x{cols}',rng.integers(0,3,size=(rows,cols),dtype=np.uint8),bf16_input=True,bf16_output=True)
    for name,pattern in [('tiny',[0,1,127,128]),('floor',[0x3727,0xb727,0x3728,0xb728]),
                         ('large',[0x7f7f,0xff7f,0x7e81,0xfe81]),('nonfinite',[0x7f80,0x7fc0,0xff80,0x3f80])]:
        add('bf16_input_'+name,np.full((5,64),2,dtype=np.uint8),np.tile(np.array(pattern,dtype='<u2'),16),
            bf16_input=True,bf16_output=True)
    add('bf16_input_integer_debug',rng.integers(0,3,size=(5,2560),dtype=np.uint8),bf16_input=True)
    add('bf16_input_final',rng.integers(0,3,size=(25 if quick else 5,2560),dtype=np.uint8),bf16_input=True,bf16_output=True)
    if quick:
        selected={'random_1x64','random_9x64','int16_random_9x64',
                  'bf16_input_tiny','bf16_output_overflow','bf16_output_invalid_trit','bf16_input_final'}
        cases=[case for case in cases if case[0] in selected]
    output.mkdir(parents=True,exist_ok=True)
    names = ['matvec_cases.txt','matvec_activations.hex','matvec_weights.hex','matvec_results.hex','matvec_scaled.hex','matvec_core_activations.hex']
    files = [open(output/name,'w') for name in names]
    metadata = []
    try:
        for name,codes,activation,expected,errors,af,wf,int16,bf16_output,shift,scale,scaled,output_error,bf16_input,core_activation in cases:
            rows,cols = codes.shape
            files[0].write(f'{cols} {rows} {errors} {af} {wf} {int(int16)} {int(bf16_output)} {shift} {scale} {output_error} {int(bf16_input)}\n')
            activation_bytes=activation.tobytes()
            for offset in range(0,len(activation_bytes),16):
                data = activation_bytes[offset:offset+16]
                files[1].write(f'{int.from_bytes(data,"little"):032x}\n')
            core_bytes=core_activation.tobytes()
            for offset in range(0,len(core_bytes),16):
                files[5].write(f'{int.from_bytes(core_bytes[offset:offset+16],"little"):032x}\n')
            # Pack explicitly from logical row/column codes, independent of the
            # model image converter and the RTL cache/beat indexing.
            for row in codes:
                for offset in range(0,cols,64):
                    bits = sum(int(c)<< (2*i) for i,c in enumerate(row[offset:offset+64]))
                    files[2].write(f'{bits:032x}\n')
            for result in expected:
                files[3].write(f'{int(result)&0xffffffff:08x}\n')
            for result in scaled: files[4].write(f'{int(result):08x}\n')
            metadata.append(dict(name=name,rows=rows,cols=cols,errors=errors,int16=int16,bf16_output=bf16_output,shift=shift,scale=scale,output_error=output_error,bf16_input=bf16_input))
    finally:
        for f in files:
            f.close()
    result = dict(cases=len(cases),rows=sum(c[1].shape[0] for c in cases),checkpoint_rows=checkpoint_rows,matrices=metadata)
    (output/'matvec_vectors.json').write_text(json.dumps(result,indent=2)+'\n')
    return result
