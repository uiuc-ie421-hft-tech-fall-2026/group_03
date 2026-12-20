#!/usr/bin/env python3
"""Transfer, deploy, and test control firmware using an authenticated SSH master."""
import argparse
import json
from pathlib import Path
import re
import shlex
import subprocess

ROOT = Path(__file__).resolve().parents[1]
REMOTE = '/home/ubuntu/bitnet'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('command', choices=['push', 'push-matvec', 'push-model', 'load-model', 'verify-model',
                                          'deploy', 'test', 'ddr-test', 'port-bandwidth-test', 'matvec-test', 'resident-test',
                                          'push-vector', 'vector-test', 'vector-resident-test', 'verify-memory',
                                          'push-attention', 'attention-test', 'push-layer', 'layer-test',
                                          'push-decoder', 'decoder-test', 'push-head', 'head-test', 'generation-test', 'push-generation', 'autonomous-test', 'push-chat'])
    parser.add_argument('--host', default='ubuntu@kria.local')
    parser.add_argument('--socket', type=Path, default=ROOT / '.cache/kria-ssh.sock')
    parser.add_argument('--assets', type=Path, default=ROOT / '.cache/model', help='Pinned tokenizer files for push-chat')
    args = parser.parse_args()
    socket = str(args.socket.resolve())
    check = subprocess.run(['ssh', '-S', socket, '-O', 'check', args.host], capture_output=True)
    if check.returncode:
        parser.error('No live SSH master; authenticate using the repository ssh-kria skill first')

    def remote(command, sudo=False):
        options = ['ssh', '-S', socket]
        if sudo:
            options.append('-tt')
            command = ['sudo', *command]
        subprocess.run([*options, args.host, shlex.join(command)], check=True)

    if args.command == 'push':
        # Validate every local input before starting the transfer.
        groups = [
            ([ROOT / 'build/firmware/bitnet-control'], REMOTE + '/build/firmware/', True),
            ([ROOT / 'ps' / name for name in ['control_smoke.c', 'ddr_bench.c', 'port_bandwidth_bench.c', 'matvec_bench.c', 'vector_bench.c', 'attention_bench.c', 'layer_bench.c', 'uio_control.c',
              'decoder_bench.c', 'head_bench.c', 'generation_bench.c', 'token_transport.c', 'uio_control.h', 'board_config.h', 'model_config.h', 'model_load.c', 'model_memory.c', 'model_memory.h',
              'reserved_memory.c', 'reserved_memory.h', 'Makefile']], REMOTE + '/ps/', False),
            ([ROOT / 'tools' / name for name in ['board_deploy.py', 'control_clock.py', 'board_memory.py', 'board_matvec.py',
              'board_vector.py', 'board_attention.py', 'board_layer.py', 'board_decoder.py', 'board_head.py', 'board_generation.py', 'board_model.py', 'model_image.py', 'model_spec.py']], REMOTE + '/tools/', False),
            ([ROOT / 'model' / name for name in ['layout.json','config.json','source.lock.json']], REMOTE + '/model/', False),
            ([ROOT / 'boards/kv260/memory.json'], REMOTE + '/boards/kv260/', False),
            ([ROOT / 'build/control_sim/dot_beats.hex', ROOT / 'build/control_sim/dot_expected.hex'],
             REMOTE + '/build/vectors/', False),
        ]
        for sources, _, _ in groups:
            for source in sources:
                if not source.exists():
                    parser.error(f'Missing input: {source}; run build, package, and control simulation first')
        remote(['mkdir', '-p', *(destination for _, destination, _ in groups)])
        for sources, destination, recursive in groups:
            subprocess.run(['scp', '-o', 'ControlPath=' + socket, *(['-r'] if recursive else []),
                            *map(str, sources), args.host + ':' + destination], check=True)
        remote(['make', '-C', REMOTE + '/ps'])
    elif args.command == 'push-chat':
        from tools.model_image import sha256
        names = ['tokenizer.json', 'tokenizer_config.json', 'generation_config.json']
        lock = {e['name']: e for e in json.loads((ROOT/'model/source.lock.json').read_text())['files']}
        for name in names:
            path = args.assets/name
            if not path.is_file() or path.stat().st_size != lock[name]['bytes'] or sha256(path) != lock[name]['sha256']:
                parser.error(f'Missing or stale tokenizer asset: {path}')
        required = set()
        for line in (ROOT/'requirements-chat-board.lock').read_text().splitlines():
            if not line or line.startswith('#'):
                continue
            match = re.fullmatch(r'\S+==\S+ --hash=sha256:([a-f0-9]{64})', line)
            if not match:
                parser.error('Invalid chat wheel lock format')
            required.add(match[1])
        wheels = sorted((ROOT/'build/chat_wheels').glob('*.whl'))
        if not required or {sha256(path) for path in wheels} != required:
            parser.error('Download the exact ARM64 wheels from requirements-chat-board.lock; see docs/chat.md')
        groups = [([args.assets/name for name in names], REMOTE+'/build/tokenizer/'),
                  (wheels, REMOTE+'/build/chat_wheels/'),
                  ([ROOT/'.cache/pip.pyz', ROOT/'requirements-chat-board.lock'], REMOTE+'/build/'),
                  ([ROOT/'tools/chat.py', ROOT/'tools/chat_tokenizer.py', ROOT/'tools/generation_profile.py'], REMOTE+'/tools/'),
                  ([ROOT/'model/source.lock.json'], REMOTE+'/model/'),
                  ([ROOT/'ps'/name for name in ['token_transport.c', 'uio_control.c', 'uio_control.h', 'Makefile']], REMOTE+'/ps/')]
        for paths, _ in groups:
            for path in paths:
                if not path.is_file():
                    parser.error(f'Missing chat input: {path}')
        remote(['mkdir', '-p', *[destination for _, destination in groups]])
        for paths, destination in groups:
            subprocess.run(['scp', '-o', 'ControlPath='+socket, *map(str, paths), args.host+':'+destination], check=True)
        remote(['make', '-C', REMOTE+'/ps', 'token_transport'])
        remote(['python3', '-m', 'venv', '--without-pip', REMOTE+'/.chat-venv'])
        remote([REMOTE+'/.chat-venv/bin/python', REMOTE+'/build/pip.pyz', 'install', '--disable-pip-version-check',
                '--no-index', '--require-hashes', '--find-links', REMOTE+'/build/chat_wheels',
                '-r', REMOTE+'/build/requirements-chat-board.lock'])
        remote([REMOTE+'/.chat-venv/bin/python', '-c',
                'import sys;sys.path.insert(0,sys.argv[1]);from chat_tokenizer import ChatTokenizer;'
                't=ChatTokenizer(sys.argv[2]);assert t.encode_chat([dict(role="user",content="Hello!")])=='
                '[1502,25,22691,0,128009,72803,25,220];print("PASS: installed pinned chat tokenizer")',
                REMOTE+'/tools', REMOTE+'/build/tokenizer'])
    elif args.command == 'push-matvec':
        fixtures=ROOT / 'build/matvec_fixtures'
        if not (fixtures / 'manifest.json').exists():
            parser.error('Run python -m tools.matvec_fixtures first')
        remote(['mkdir', '-p', REMOTE + '/build'])
        subprocess.run(['scp', '-o', 'ControlPath=' + socket, '-r', str(fixtures),
                        args.host + ':' + REMOTE + '/build/'], check=True)
    elif args.command in ['push-vector','push-attention','push-layer','push-decoder','push-head','push-generation']:
        engine=args.command.removeprefix('push-')
        fixtures=ROOT / f'build/{engine}_fixtures'
        if not (fixtures / 'manifest.json').exists():
            generator=f'{engine}_board_fixtures' if engine in ['layer','decoder','head','generation'] else f'{engine}_fixtures'
            parser.error(f'Run python -m tools.{generator} first')
        remote(['mkdir', '-p', REMOTE + '/build'])
        subprocess.run(['scp', '-o', 'ControlPath=' + socket, '-r', str(fixtures),
                        args.host + ':' + REMOTE + '/build/'], check=True)
    elif args.command == 'push-model':
        from tools.model_image import verify_image
        directory=ROOT/'build/model'
        verify_image(directory)
        remote(['mkdir','-p',REMOTE+'/build/model'])
        subprocess.run(['scp','-o','ControlPath='+socket,str(directory/'model.bin'),str(directory/'manifest.json'),
                        args.host+':'+REMOTE+'/build/model/'],check=True)
        remote(['python3',REMOTE+'/tools/board_model.py','check',REMOTE+'/build/model'])
    elif args.command in ['load-model','verify-model']:
        operation=args.command.split('-')[0]
        name='model-'+operation+'-results.json'
        remote(['python3',REMOTE+'/tools/board_model.py',operation,REMOTE+'/build/model',
                '--results',REMOTE+'/build/'+name],sudo=True)
        destination=ROOT/'build/board'; destination.mkdir(parents=True,exist_ok=True)
        subprocess.run(['scp','-o','ControlPath='+socket,args.host+':'+REMOTE+'/build/'+name,
                        str(destination/name)],check=True)
    elif args.command == 'deploy':
        remote(['python3', REMOTE + '/tools/board_deploy.py', REMOTE + '/build/firmware/bitnet-control'], sudo=True)
    elif args.command == 'test':
        remote([REMOTE + '/ps/control_smoke', REMOTE + '/build/vectors/dot_beats.hex',
                REMOTE + '/build/vectors/dot_expected.hex'], sudo=True)
    elif args.command in ['ddr-test', 'port-bandwidth-test']:
        name = 'ddr' if args.command == 'ddr-test' else 'port-bandwidth'
        binary = 'ddr_bench' if name == 'ddr' else 'port_bandwidth_bench'
        remote([REMOTE + '/ps/' + binary, REMOTE + '/build/' + name + '-results.json'], sudo=True)
        destination = ROOT / 'build/board'
        destination.mkdir(parents=True, exist_ok=True)
        subprocess.run(['scp', '-o', 'ControlPath=' + socket, args.host + ':' + REMOTE + '/build/' + name + '-results.json',
                        str(destination / (name + '-results.json'))], check=True)
    elif args.command in ['matvec-test','resident-test']:
        resident=args.command=='resident-test'
        name='resident-results.json' if resident else 'matvec-results.json'
        remote(['python3', REMOTE + '/tools/board_matvec.py', REMOTE + '/build/matvec_fixtures',
                REMOTE + '/build/'+name,*(['--resident',REMOTE+'/build/model'] if resident else [])], sudo=True)
        destination=ROOT / 'build/board'
        destination.mkdir(parents=True, exist_ok=True)
        subprocess.run(['scp', '-o', 'ControlPath=' + socket, args.host + ':' + REMOTE + '/build/'+name,
                        str(destination/name)], check=True)
    elif args.command in ['decoder-test','head-test','generation-test','autonomous-test']:
        engine='generation' if args.command=='autonomous-test' else 'head' if args.command=='generation-test' else args.command.removesuffix('-test')
        name=f'{args.command.removesuffix("-test")}-results.json'
        destination=ROOT/'build/board'; destination.mkdir(parents=True,exist_ok=True)
        try:
            remote(['python3',REMOTE+f'/tools/board_{engine}.py',REMOTE+f'/build/{engine}_fixtures',
                    REMOTE+'/build/model',REMOTE+'/build/'+name,
                    *(['--decoder'] if args.command=='generation-test' else [])],sudo=True)
        finally:
            # Preserve mismatch records and actual output dumps even on failure.
            subprocess.run(['scp','-o','ControlPath='+socket,args.host+':'+REMOTE+'/build/'+name+'*',
                            str(destination)],check=False)
    elif args.command == 'layer-test':
        name='layer-results.json'
        remote(['python3',REMOTE+'/tools/board_layer.py',REMOTE+'/build/layer_fixtures',
                REMOTE+'/build/model',REMOTE+'/build/'+name],sudo=True)
        destination=ROOT/'build/board'; destination.mkdir(parents=True,exist_ok=True)
        subprocess.run(['scp','-o','ControlPath='+socket,args.host+':'+REMOTE+'/build/'+name,
                        str(destination/name)],check=True)
    elif args.command == 'attention-test':
        name='attention-results.json'
        remote(['python3',REMOTE+'/tools/board_attention.py',REMOTE+'/build/attention_fixtures',
                REMOTE+'/build/'+name],sudo=True)
        destination=ROOT/'build/board'; destination.mkdir(parents=True,exist_ok=True)
        subprocess.run(['scp','-o','ControlPath='+socket,args.host+':'+REMOTE+'/build/'+name,
                        str(destination/name)],check=True)
    elif args.command in ['vector-test','vector-resident-test']:
        resident=args.command=='vector-resident-test'
        name=('vector-resident-results.json' if resident else 'vector-results.json')
        remote(['python3', REMOTE + '/tools/board_vector.py', REMOTE + '/build/vector_fixtures',
                REMOTE + '/build/'+name,
                *(['--resident',REMOTE+'/build/model'] if resident else [])], sudo=True)
        destination=ROOT / 'build/board'
        destination.mkdir(parents=True, exist_ok=True)
        subprocess.run(['scp', '-o', 'ControlPath=' + socket, args.host + ':' + REMOTE + '/build/'+name,
                        str(destination/name)], check=True)
    else:
        remote(['python3', REMOTE + '/tools/board_memory.py', 'verify'], sudo=True)


if __name__ == '__main__':
    main()
