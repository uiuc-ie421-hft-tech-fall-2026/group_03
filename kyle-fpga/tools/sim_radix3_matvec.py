"""Run 80-term matvec against baseline integer/checkpoint vectors and tail cases."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import shutil
import numpy as np
from tools.model_spec import ROOT
from tools.fetch_model import sha256
from tools.matvec_vectors import generate
from tools.radix3 import pack_codes


def vectors(work,checkpoint,extra=True,quick=False):
    metadata=generate(work,checkpoint,quick=quick)
    words=(work/'matvec_weights.hex').read_text().splitlines()
    cursor=0;packed_lines=[]
    for case in metadata['matrices']:
        rows,cols=case['rows'],case['cols']
        count=rows*cols//64
        raw=b''.join(int(word,16).to_bytes(16,'little') for word in words[cursor:cursor+count])
        cursor+=count
        old=np.frombuffer(raw,np.uint8).reshape(rows,-1)
        codes=np.stack([(old>>shift)&3 for shift in (0,2,4,6)],axis=-1).reshape(rows,cols)
        bad=codes==3
        if bad.any() and not bad.all(): raise ValueError('Fixture invalid-byte neutralization needs an independent updated oracle')
        packed=pack_codes(np.where(bad,1,codes).astype(np.uint8))
        if bad.any(): packed[:,:]=255
        raw=packed.tobytes()
        packed_lines.extend(f'{int.from_bytes(raw[i:i+16],"little"):032x}' for i in range(0,len(raw),16))
    if cursor!=len(words): raise ValueError('Unconsumed baseline weight vectors')
    (work/'matvec_weights.hex').write_text('\n'.join(packed_lines)+'\n')
    if not extra: return metadata
    rng=np.random.default_rng(8016)
    with (work/'matvec_cases.txt').open('a') as cases, (work/'matvec_core_activations.hex').open('a') as activations, \
         (work/'matvec_weights.hex').open('a') as weights, (work/'matvec_results.hex').open('a') as results:
        for int16 in (False,True):
            for cols in (16,80,96,144,176,640,6912):
                rows=3
                a=rng.integers(-32768 if int16 else -128,32768 if int16 else 128,cols,dtype=np.int32).astype('<i2' if int16 else 'i1')
                codes=rng.integers(0,3,(rows,cols),dtype=np.uint8)
                packed=pack_codes(codes)
                expected=(codes.astype(np.int64)-1)@a.astype(np.int64)
                cases.write(f'{cols} {rows} 0 0 0 {int(int16)} 0 0 0 0 0\n')
                for file,data in [(activations,a.tobytes()),(weights,packed.tobytes())]:
                    for i in range(0,len(data),16): file.write(f'{int.from_bytes(data[i:i+16],"little"):032x}\n')
                for value in expected: results.write(f'{int(value)&0xffffffff:08x}\n')
                metadata['cases']+=1;metadata['rows']+=rows
                metadata['matrices'].append(dict(name='radix3_tail',rows=rows,cols=cols,int16=int16))
        # Nonzero padding must raise an error even with zero activations/results.
        cases.write('16 1 8 0 0 0 0 0 0 0 0\n')
        activations.write('0'*32+'\n')
        weights.write('00'+'79'*15+'\n');results.write('00000000\n')
        metadata['cases']+=1;metadata['rows']+=1
        metadata['matrices'].append(dict(name='nonzero_padding',rows=1,cols=16))
    return metadata


def add_parallel_vectors(work, metadata):
    """Repeat independently referenced rows across both partitions, including BF16.

    Repeating a source row preserves its independently calculated answer. Use 17
    rows for uneven splits, then 128 rows to amortize activation preparation.
    """
    files = ['matvec_activations.hex', 'matvec_core_activations.hex',
             'matvec_weights.hex', 'matvec_results.hex', 'matvec_scaled.hex']
    data = {name: (work/name).read_text().splitlines() for name in files}
    positions = dict.fromkeys(files, 0)
    headers = (work/'matvec_cases.txt').read_text().splitlines()
    extra = {name: [] for name in files}
    extra_headers = []
    for case, header in zip(list(metadata['matrices']), headers, strict=True):
        rows, cols = case['rows'], case['cols']
        counts = [cols*(2 if case['int16'] or case['bf16_input'] else 1)//16,
                  cols*(2 if case['int16'] or case['bf16_input'] else 1)//16,
                  rows*((cols+79)//80), rows, rows]
        chunks = {}
        for name, count in zip(files, counts, strict=True):
            start = positions[name]
            chunks[name] = data[name][start:start+count]
            positions[name] += count
        checkpoint = case['name'].startswith('model.layers.')
        if not checkpoint and case['name'] != 'bf16_input_final':
            continue
        for count in (17,128):
            fields = header.split(); fields[1] = str(count)
            extra_headers.append(' '.join(fields))
            for name in files[:2]:
                extra[name].extend(chunks[name])
            for row in range(count):
                index = row % rows
                stride = (cols+79)//80
                extra[files[2]].extend(chunks[files[2]][index*stride:(index+1)*stride])
                for name in files[3:]:
                    extra[name].append(chunks[name][index])
            metadata['matrices'].append(dict(case, name=case['name']+f'_two_ports_{count}', rows=count))
            metadata['cases'] += 1; metadata['rows'] += count
            if checkpoint: metadata['checkpoint_rows'] += count
    for name in files:
        if positions[name] != len(data[name]):
            raise ValueError(f'Unconsumed parallel fixture: {name}')
        with (work/name).open('a') as output:
            output.write('\n'.join(extra[name])+'\n')
    with (work/'matvec_cases.txt').open('a') as output:
        output.write('\n'.join(extra_headers)+'\n')


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--external-quant',action='store_true')
    parser.add_argument('--shared-quant',action='store_true',help='Read and quantize BF16 activations once for all parallel lanes')
    parser.add_argument('--ports',type=int,choices=(2,4),default=2)
    parser.add_argument('--dma',action='store_true')
    parser.add_argument('--quick',action='store_true',help='Use bounded synthetic fixtures with at most 29 rows')
    parser.add_argument('--parallel-dma',action='store_true',help='Exercise parallel real DMA children on independent AXI memory models')
    parser.add_argument('--partition-vectors',action='store_true',help='Use the same expanded fixtures for a single-DMA comparison')
    args=parser.parse_args()
    if args.quick and not (args.dma or args.parallel_dma or args.partition_vectors or args.external_quant):
        parser.error('--quick requires --dma')
    if args.shared_quant and not args.parallel_dma: parser.error('--shared-quant requires --parallel-dma')
    if args.external_quant and args.parallel_dma: parser.error('Use --shared-quant for integrated parallel quantization')
    args.dma = args.dma or args.parallel_dma or args.partition_vectors or args.external_quant
    work=ROOT/('build/radix3-parallel-dma-sim' if args.parallel_dma else 'build/radix3-single-partition-sim' if args.partition_vectors else 'build/radix3-dma-sim' if args.dma else 'build/radix3-matvec-sim');
    if args.quick: work=work.with_name(work.name+'-quick')
    if args.parallel_dma: work=work.with_name(work.name+f'-{args.ports}')
    if args.shared_quant: work=work.with_name(work.name+'-shared')
    if args.external_quant: work=work.with_name(work.name+'-external')
    work.mkdir(parents=True,exist_ok=True)
    receipt=work/'results.json';receipt.unlink(missing_ok=True)
    checkpoint=None if args.quick else ROOT/'.cache/model/model.safetensors'
    source_hash=None
    if checkpoint is not None:
        lock=json.loads((ROOT/'model/source.lock.json').read_text())
        source_hash=next(x['sha256'] for x in lock['files'] if x['name']=='model.safetensors')
        if sha256(checkpoint)!=source_hash: raise ValueError('Checkpoint hash mismatch')
    names=['rtl/ternary_dot.sv','rtl/ternary_matvec.sv','rtl/radix3_decode.sv','rtl/radix3_matvec.sv']
    if args.dma:
        names += ['rtl/'+name for name in ['bitnet_float_pkg.sv','bf16_quant_params.sv','bf16_quant_element.sv',
                  'bf16_quantizer.sv','bf16_mul.sv','bf16_projection_scale.sv','bitnet_board_pkg.sv','bitnet_model_pkg.sv',
                  'axi_read_stream.sv','axi_write_stream.sv','matvec_dma.sv']]
        names += ['tests/axi_test_memory.sv']
    top='matvec_dma_tb' if args.dma else 'ternary_matvec_tb'
    if args.parallel_dma:
        names += ['rtl/quantized_activation_fanout.sv','rtl/bf16_shared_quantizer.sv','rtl/matvec_partition_controller.sv','rtl/matvec_parallel_dma.sv']
        top='matvec_parallel_dma_tb'
    names += [f'tests/{top}.sv']
    sources=list(names)
    names += ['tools/sim_radix3_matvec.py','tools/matvec_vectors.py','tools/radix3.py']
    if args.dma:
        for name in ['quant_scale.mem','quant_coeff.mem']:
            shutil.copyfile(ROOT/'rtl'/name,work/name)
            names.append('rtl/'+name)
    hashes={name:sha256(ROOT/name) for name in names}
    metadata=vectors(work,checkpoint,extra=not args.dma,quick=args.quick)
    if (args.parallel_dma or args.partition_vectors) and not args.quick: add_parallel_vectors(work,metadata)
    vivado=Path(os.environ.get('VIVADO_BIN','/tools/Xilinx/2025.2/Vivado/bin'))
    log=''
    for command in [['xvlog','--sv',*[str(ROOT/name) for name in sources]],
                    ['xelab',top,'-generic_top','RADIX3=1',*(['-generic_top',f'PORTS={args.ports}','-generic_top',f'SHARED_QUANT={int(args.shared_quant)}'] if args.parallel_dma else ['-generic_top','EXTERNAL_QUANT=1'] if args.external_quant else []),'-s','radix3_matvec_sim'],
                    ['xsim','radix3_matvec_sim','-runall','-testplusarg',f'CASES={metadata["cases"]}']]:
        result=subprocess.run([str(vivado/command[0]),*command[1:]],cwd=work,
                              stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
        log+=result.stdout;print(result.stdout,end='',flush=True)
        (work/'simulation.log').write_text(log)
        if result.returncode or 'Fatal:' in result.stdout or 'FATAL' in result.stdout: raise RuntimeError(f'{command[0]} failed')
        if command[0]=='xsim' and 'PASS:' not in result.stdout: raise RuntimeError('No completion')
    if any(sha256(ROOT/name)!=value for name,value in hashes.items()): raise RuntimeError('Sources changed')
    receipt.write_text(json.dumps(dict(passed=True,shared_quant=args.shared_quant,external_quant=args.external_quant,ports=args.ports if args.parallel_dma else 1,**metadata,sources=hashes,checkpoint_sha256=source_hash,
                                      log_sha256=sha256(work/'simulation.log'),
                                      vectors={name:sha256(work/name) for name in ['matvec_cases.txt','matvec_activations.hex','matvec_core_activations.hex','matvec_weights.hex','matvec_results.hex','matvec_scaled.hex']},
                                      scope=('Parallel projection DMA with one integrated activation DDR reader and shared BF16 quantizer; independent AXI memory models, exact reference outputs, faults and drain; no board integration' if args.shared_quant else
                                             'Projection DMA with independently precomputed external coefficients/shift/errors; no integrated shared quantizer or activation DDR read' if args.external_quant else
                                             'Parallel real radix-3 projection DMAs, independent AXI memory models, BF16 quantization/scaling and partition ownership; no board integration' if args.parallel_dma else
                                             'Radix-3 projection DMA, BF16 quantization/scaling, DDR model faults/bounds/canaries; no board integration' if args.dma else
                                             '80-term integer matvec core with radix-3 weights, signed int8/int16 and checkpoint-derived inputs; no DMA/scaling or board integration')),indent=2)+'\n')


if __name__=='__main__': main()
