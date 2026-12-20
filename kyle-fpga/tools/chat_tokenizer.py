"""Pinned local tokenization and chat formatting; no inference dependencies."""
import hashlib
import json
from pathlib import Path

from jinja2.sandbox import SandboxedEnvironment
from tokenizers import Tokenizer

ROOT = Path(__file__).resolve().parents[1]


class ChatTokenizer:
    def __init__(self, assets):
        assets = Path(assets)
        lock = json.loads((ROOT/'model/source.lock.json').read_text())
        entries = {entry['name']: entry for entry in lock['files']}
        for name in ('tokenizer.json', 'tokenizer_config.json', 'generation_config.json'):
            data = (assets/name).read_bytes()
            if len(data) != entries[name]['bytes'] or hashlib.sha256(data).hexdigest() != entries[name]['sha256']:
                raise ValueError(f'Pinned tokenizer asset mismatch: {name}')
        config = json.loads((assets/'tokenizer_config.json').read_text())
        generation = json.loads((assets/'generation_config.json').read_text())
        self.tokenizer = Tokenizer.from_file(str(assets/'tokenizer.json'))
        self.template = SandboxedEnvironment().from_string(config['chat_template'])
        self.eos = set(generation['eos_token_id'])
        self.eot = self.tokenizer.token_to_id(config['eos_token'])
        if self.tokenizer.get_vocab_size() != 128256 or self.eot != 128009 or self.eos != {128001, 128009}:
            raise ValueError('Tokenizer geometry/stop-token contract mismatch')

    def render(self, messages, generation_prompt=True):
        if any(m.get('role') not in ('system', 'user', 'assistant') or not isinstance(m.get('content'), str) for m in messages):
            raise ValueError('Chat messages require a supported role and string content')
        return self.template.render(messages=messages, add_generation_prompt=generation_prompt)

    def encode_chat(self, messages):
        # Template output is already formatted; do not add the tokenizer's BOS
        # postprocessor on top of it (matches apply_chat_template semantics).
        return self.tokenizer.encode(self.render(messages), add_special_tokens=False).ids

    def next_turn(self, text, last_output=None):
        # Preserve existing token/KV history exactly. Do not decode, trim and
        # re-tokenize earlier generated responses when adding the next turn.
        prefix = [] if last_output is None or last_output in self.eos else [self.eot]
        return prefix + self.encode_chat([dict(role='user', content=text)])

    def decode(self, tokens):
        return self.tokenizer.decode(tokens, skip_special_tokens=True)
