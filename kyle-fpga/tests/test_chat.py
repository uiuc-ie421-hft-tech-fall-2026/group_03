import contextlib
import io
import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
HAS_CHAT = all(importlib.util.find_spec(name) for name in ('tokenizers', 'jinja2'))
if HAS_CHAT:
    from tools.chat import Transport, respond
    from tools.chat_tokenizer import ChatTokenizer

ASSETS = Path(os.environ.get('BITNET_TOKENIZER_ASSETS', ROOT/'.cache/model'))


@unittest.skipUnless(HAS_CHAT and (ASSETS/'tokenizer.json').exists(), 'Chat dependencies and pinned tokenizer assets required')
class ChatTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tokenizer = ChatTokenizer(ASSETS)

    def test_pinned_template_and_ids(self):
        x = self.tokenizer
        self.assertEqual(x.tokenizer.encode('Hello, world!').ids, [128000, 9906, 11, 1917, 0])
        messages = [dict(role='user', content=' Hello! ')]
        self.assertEqual(x.render(messages), 'User: Hello!<|eot_id|>Assistant: ')
        self.assertEqual(x.encode_chat(messages), [1502, 25, 22691, 0, 128009, 72803, 25, 220])
        self.assertEqual(x.next_turn('Hello!', 128009), x.encode_chat(messages))
        self.assertEqual(x.next_turn('Hello!', 123), [128009]+x.encode_chat(messages))
        text = 'café 日本語 👋'
        ids = x.tokenizer.encode(text, add_special_tokens=False).ids
        self.assertEqual(x.decode(ids), text)

    def test_modified_asset_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            for name in ('tokenizer.json', 'tokenizer_config.json', 'generation_config.json'):
                shutil.copyfile(ASSETS/name, Path(directory)/name)
            with (Path(directory)/'tokenizer_config.json').open('a') as file:
                file.write(' ')
            with self.assertRaisesRegex(ValueError, 'asset mismatch'):
                ChatTokenizer(directory)

    def test_frontend_with_actual_c_transport(self):
        with tempfile.TemporaryDirectory() as directory:
            binary = Path(directory)/'transport'
            subprocess.run(['cc', '-std=c11', '-Wall', '-Wextra', '-Werror', '-o', str(binary),
                            str(ROOT/'ps/token_transport.c'), str(ROOT/'tests/token_transport_mock.c')], check=True)
            transport = Transport(binary)
            try:
                transport.clear()
                with contextlib.redirect_stdout(io.StringIO()) as text:
                    result = respond(transport, self.tokenizer, 'Hello!', 3)
                self.assertEqual(result['output_ids'], [1000, 1001, 1002])
                self.assertEqual(text.getvalue(), self.tokenizer.decode(result['output_ids'])+'\n')
                self.assertEqual(transport.position, len(result['prompt_ids'])+3)
                transport.clear()
                self.assertEqual(transport.position, 0)
            finally:
                transport.close()


if __name__ == '__main__':
    unittest.main()
