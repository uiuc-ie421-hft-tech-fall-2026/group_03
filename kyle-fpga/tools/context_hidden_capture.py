"""Replay a bounded physical profile prefix and capture its final PL hidden vector."""
import argparse
import hashlib
import json
import mmap
import os
from pathlib import Path

from tools.chat import Transport
from tools.context_reference_audit import histories

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('profile', type=Path)
    parser.add_argument('--context', type=int, required=True)
    parser.add_argument('--continuation', type=int, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--kv', action='store_true', help='Also capture valid KV prefixes and decoder scratch')
    args = parser.parse_args()
    turns = histories(json.loads(args.profile.read_text()))[args.context]
    if len(turns) != 2 or not 1 <= args.continuation <= len(turns[1]['output_ids']):
        parser.error('Requested prefix is outside the saved physical continuation')
    manifest = json.loads((ROOT/'build/model/manifest.json').read_text())
    # Match the generated model/PS layout; do not guess the reserved scratch address.
    import re
    header = (ROOT/'ps/board_config.h').read_text()
    match = re.search(r'#define BITNET_SCRATCH_BASE UINT64_C\((0x[0-9a-fA-F]+)\)', header)
    if not match:
        raise ValueError('Cannot derive scratch base from generated board_config.h')
    address = int(match[1], 16) + 0x44000  # decoder result offset, documented public ABI
    args.output.mkdir(parents=True, exist_ok=True)
    result_path = args.output/'capture.json'
    result_path.unlink(missing_ok=True)
    transport = Transport(ROOT/'ps/token_transport')
    records = []
    try:
        transport.clear()
        for turn, limit in ((turns[0], 1), (turns[1], args.continuation)):
            events = list(transport.generate(turn['prompt_ids'], limit))
            ids = [e['id'] for e in events if e['event'] == 'token']
            records.append(dict(prompt_ids=turn['prompt_ids'], output_ids=ids, completion=events[-1]))
            if ids != turn['output_ids'][:limit]:
                raise RuntimeError('Replay differs from recorded physical prefix')
        fd = os.open('/dev/mem', os.O_RDONLY | os.O_SYNC)
        extra = {}
        try:
            with mmap.mmap(fd, 5120, flags=mmap.MAP_SHARED, prot=mmap.PROT_READ, offset=address) as memory:
                hidden = memory[:5120]
            if args.kv:
                base_match = re.search(r'#define BITNET_DDR_BASE UINT64_C\((0x[0-9a-fA-F]+)\)', header)
                cache = manifest['kv_cache']
                if not base_match or cache['shape'] != [30, 2, 5, 4096, 128] or cache['format'] != 'bf16_le':
                    raise ValueError('Unsupported KV layout')
                length = records[-1]['completion']['kv_prefix']
                if not 0 < length <= 4096:
                    raise ValueError('Invalid committed KV length')
                cache_address = int(base_match[1],16) + cache['offset']
                with mmap.mmap(fd, cache['bytes'], flags=mmap.MAP_SHARED, prot=mmap.PROT_READ,
                               offset=cache_address) as memory, (args.output/'kv.bin').open('wb') as target:
                    for head in range(30*2*5):
                        start = head*4096*128*2
                        target.write(memory[start:start+length*128*2])
                with mmap.mmap(fd, 0x46000, flags=mmap.MAP_SHARED, prot=mmap.PROT_READ,
                               offset=int(match[1],16)) as memory:
                    (args.output/'scratch.bin').write_bytes(memory[:])
                extra = dict(kv_shape=[30,2,5,length,128], kv_address=cache_address,
                             kv_sha256=hashlib.sha256((args.output/'kv.bin').read_bytes()).hexdigest(),
                             scratch_sha256=hashlib.sha256((args.output/'scratch.bin').read_bytes()).hexdigest())
        finally:
            os.close(fd)
        (args.output/'hidden.bin').write_bytes(hidden)
        result = dict(replay_passed=True, records=records, hidden_address=address, **extra,
                      hidden_sha256=hashlib.sha256(hidden).hexdigest(),
                      profile_sha256=hashlib.sha256(args.profile.read_bytes()).hexdigest(),
                      source_sha256=hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
                      model_image_sha256=manifest['image_sha256'],
                      boot_id=Path('/proc/sys/kernel/random/boot_id').read_text().strip(),
                      scope='PL prefix replay and read-only final-normalized hidden capture; no CPU equivalence claim')
        result_path.write_text(json.dumps(result, indent=2)+'\n')
    finally:
        transport.close()


if __name__ == '__main__':
    main()
