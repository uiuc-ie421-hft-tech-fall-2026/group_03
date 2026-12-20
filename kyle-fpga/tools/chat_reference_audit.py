"""Compare recorded physical chat histories with independent CPU/exact-head choices."""
import argparse
import gc
import json
from pathlib import Path

import numpy as np
import torch

from tools.fetch_model import sha256
from tools.layer_reference import Checkpoint, build_layer
from tools.lm_head_full_audit import exact_rows
from tools.model_reference import TraceCache, bits, vocabulary_logits
from tools.model_spec import ROOT, config
from tools.numerical import bf16_float
from tools.reference_oracle import definitions


def audit(paths, output):
    output.mkdir(parents=True, exist_ok=True)
    (output/'results.json').unlink(missing_ok=True)
    torch.set_num_threads(1)
    torch.set_flush_denormal(False)
    if torch.__version__ != '2.8.0+cpu':
        raise ValueError('Pinned CPU PyTorch required')
    reference = json.loads((ROOT/'build/reference/full_model/results.json').read_text())
    names = list(reference['sources']) + ['tools/chat_reference_audit.py', 'tools/lm_head_full_audit.py',
                                         'tools/lm_head_audit.py', 'tools/numerical.py']
    sources = {name: sha256(ROOT/name) for name in names}
    if any(sources[name] != digest for name, digest in reference['sources'].items()):
        raise ValueError('Independent CPU reference sources changed')
    checkpoint_path = ROOT/'.cache/model/model.safetensors'
    if sha256(checkpoint_path) != reference['checkpoint_sha256']:
        raise ValueError('Checkpoint hash mismatch')
    inputs = {str(path.resolve()): sha256(path) for path in paths}
    checkpoint = Checkpoint(checkpoint_path)
    table = checkpoint.raw('model.embed_tokens.weight')
    ns, cfg = definitions(), config()
    norm = ns['BitNetRMSNorm'](cfg['hidden_size'], eps=cfg['rms_norm_eps'])
    norm.weight = torch.nn.Parameter(checkpoint.tensor('model.norm.weight'), requires_grad=False)
    records, arrays = [], {}
    expected_outputs = 0
    matched = True
    progress = (output/'progress.jsonl').open('w')
    with torch.inference_mode():
        for conversation, path in enumerate(paths):
            chat = json.loads(path.read_text())['records']
            expected_outputs += sum(len(turn['output_ids']) for turn in chat)
            caches = [TraceCache(i) for i in range(cfg['num_hidden_layers'])]
            position, retained = 0, []
            for turn_index, turn in enumerate(chat):
                incoming = retained + turn['prompt_ids']
                completion = turn['completion']
                if not incoming or completion['status'] != 258 or completion['reason'] not in (1, 2, 3):
                    raise ValueError('Incomplete or invalid physical chat record')
                for step, pl_token in enumerate(turn['output_ids']):
                    if not incoming or any(not 0 <= token < len(table) for token in incoming):
                        raise ValueError('Invalid recorded input IDs')
                    positions = torch.arange(position, position+len(incoming))
                    x = torch.from_numpy(np.array(table[incoming], dtype=np.uint16)).view(torch.bfloat16)[None]
                    for index, cache in enumerate(caches):
                        layer, layer_cfg = build_layer(checkpoint, ns, index)
                        rope = ns['BitNetRotaryEmbedding'](layer_cfg)
                        cos, sin = rope(x, positions[None])
                        outputs = []
                        for j in range(len(incoming)):
                            outputs.append(layer(x[:, j:j+1], past_key_value=cache,
                                cache_position=positions[j:j+1],
                                position_embeddings=(cos[:, j:j+1], sin[:, j:j+1]))[0])
                        x = torch.cat(outputs, dim=1)
                        if cache.keys.shape[-2] != position+len(incoming):
                            raise ValueError('CPU cache continuity failure')
                        del layer, outputs
                        gc.collect()
                    position += len(incoming)
                    hidden = norm(x[:, -1:])
                    hb = bits(hidden).reshape(-1)
                    cpu = bits(vocabulary_logits(hidden, checkpoint)).reshape(-1)
                    exact = np.empty_like(cpu)
                    for first in range(0, len(table), 256):
                        exact[first:first+256], _ = exact_rows(hb, table[first:first+256])
                    cpu_id = int(np.argmax(bf16_float(cpu)))
                    exact_id = int(np.argmax(bf16_float(exact)))
                    matched = cpu_id == exact_id == pl_token
                    record = dict(conversation=conversation, turn=turn_index, step=step,
                                  position=position-1, cpu_token=cpu_id, exact_token=exact_id,
                                  pl_token=pl_token, logit_mismatches=int(np.count_nonzero(cpu != exact)),
                                  matched=matched)
                    records.append(record)
                    prefix = f'conversation{conversation}.turn{turn_index}.step{step}'
                    arrays[prefix+'.hidden'] = hb
                    arrays[prefix+'.cpu_logits'] = cpu
                    arrays[prefix+'.exact_logits'] = exact
                    line = json.dumps(record)
                    print(line, flush=True); progress.write(line+'\n'); progress.flush()
                    if not matched:
                        break
                    # Only following an agreed choice preserves an independent
                    # shared history; never teacher-force past a mismatch.
                    incoming = [cpu_id]
                if not matched:
                    break
                if completion['kv_prefix'] != position or completion['processing_position'] != position or completion['append_position'] != position+1:
                    raise ValueError('Physical/CPU cursor mismatch')
                retained = incoming
            if not matched:
                break
    progress.close()
    if sources != {name: sha256(ROOT/name) for name in sources} or inputs != {str(path.resolve()): sha256(path) for path in paths}:
        raise ValueError('Audit sources/input changed')
    np.savez_compressed(output/'vectors.npz', **arrays)
    result = dict(completed=True, passed=matched and len(records)==expected_outputs,
                  expected_outputs=expected_outputs, compared_outputs=len(records), records=records,
                  sources=sources, inputs=inputs, checkpoint_sha256=reference['checkpoint_sha256'],
                  vectors_sha256=sha256(output/'vectors.npz'), torch_version=torch.__version__,
                  scope='Independent CPU transformer/cache and exact BF16 head vs saved physical chat token IDs; '
                        'full vocabulary host logits retained, no claim of PL logit/hidden equality on these chat prompts')
    (output/'results.json').write_text(json.dumps(result, indent=2)+'\n')
    if not result['passed']:
        raise SystemExit('Chat reference mismatch; inspect first divergent choice')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('histories', type=Path, nargs='+')
    parser.add_argument('--output', type=Path, default=ROOT/'build/chat_reference_audit')
    args = parser.parse_args()
    audit(args.histories, args.output)


if __name__ == '__main__':
    main()
