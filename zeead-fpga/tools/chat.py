"""Chat frontend for the physical PL generation engine. No software inference."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]

DEFAULT_IRQ_TIMEOUT_MS = 21600000
MAX_IRQ_TIMEOUT_MS = 86400000


def parse_irq_timeout_ms(text):
    if not text or any(character < '0' or character > '9' for character in text):
        raise ValueError('IRQ timeout must contain decimal digits only')
    value = int(text)
    if not 1000 <= value <= MAX_IRQ_TIMEOUT_MS:
        raise ValueError(f'IRQ timeout must be in 1000..{MAX_IRQ_TIMEOUT_MS} ms')
    return value


class Transport:
    def __init__(self, executable, irq_timeout_ms=DEFAULT_IRQ_TIMEOUT_MS):
        if type(irq_timeout_ms) is not int or not 1000 <= irq_timeout_ms <= MAX_IRQ_TIMEOUT_MS:
            raise ValueError(f'IRQ timeout must be an integer in 1000..{MAX_IRQ_TIMEOUT_MS} ms')
        command = [str(executable), '--irq-timeout-ms', str(irq_timeout_ms)]
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        text=True, bufsize=1)
        ready = self.read()
        if ready.get('event') != 'ready':
            raise RuntimeError(f'Transport failed to initialize: {ready}')
        self.position = ready['append_position']

    def read(self):
        line = self.process.stdout.readline()
        if not line:
            raise RuntimeError(f'Token transport exited ({self.process.poll()})')
        event = json.loads(line)
        if event.get('event') == 'error':
            raise ValueError(event['message'])
        return event

    def send(self, command):
        self.process.stdin.write(command+'\n')
        self.process.stdin.flush()

    def clear(self):
        self.send('clear')
        if self.read().get('event') != 'cleared':
            raise RuntimeError('Unexpected clear response')
        self.position = 0

    def generate(self, tokens, limit):
        if not 1 <= limit <= 4096:
            raise ValueError('Generation limit must be 1..4096')
        if self.position+len(tokens) >= 4096:
            raise ValueError('Context is full; use /reset before sending this prompt')
        self.send(f'generate {limit} {len(tokens)} '+ ' '.join(map(str, tokens)))
        received, last_token = 0, None
        while True:
            event = self.read()
            if event['event'] == 'token':
                if not 0 <= event['id'] < 128256:
                    raise RuntimeError('Invalid generated token ID')
                received += 1
                last_token = event['id']
                yield event
            elif event['event'] == 'done':
                expected_position = self.position+len(tokens)+received
                valid = (event['status'] == 258 and event['reason'] in (1, 2, 3) and
                         0 < received <= limit and event['tokens'] == event['generated_count'] == received and
                         event['append_position'] == expected_position and
                         event['processing_position'] == event['kv_prefix'] == expected_position-1)
                if event['reason'] == 1:
                    valid = valid and last_token in (128001, 128009)
                elif event['reason'] == 2:
                    valid = valid and received == limit
                elif event['reason'] == 3:
                    valid = valid and expected_position == 4096
                self.position = event['append_position']
                if not valid:
                    raise RuntimeError(f'PL generation failed: {event}')
                yield event
                return
            else:
                raise RuntimeError(f'Unexpected transport event: {event}')

    def close(self):
        # Closing stdout avoids blocking the draining C transport if the caller
        # exits while a generation command is still producing token events.
        self.process.stdin.close()
        self.process.stdout.close()
        self.process.wait()


def respond(transport, tokenizer, text, limit, last_output=None):
    prompt = tokenizer.next_turn(text, last_output)
    tokens, emitted, completion = [], '', None
    for event in transport.generate(prompt, limit):
        if event['event'] == 'token':
            tokens.append(event['id'])
            decoded = tokenizer.decode(tokens).rstrip('\ufffd')
        else:
            completion = event
            decoded = tokenizer.decode(tokens)
        if not decoded.startswith(emitted):
            raise RuntimeError('Decoded stream changed an already displayed prefix')
        print(decoded[len(emitted):], end='', flush=True)
        emitted = decoded
    print()
    return dict(prompt_ids=prompt, output_ids=tokens, text=emitted, completion=completion)


def interaction_stats(record):
    """Wall-time generation statistics; exclude first-token work from decode."""
    done = record['completion']
    count = len(record['output_ids'])
    first, total = done['first_token_seconds'], done['seconds']
    decode = ((count - 1) / (total - first)
              if count > 1 and total > first else None)
    return dict(output_tokens=count, first_token_seconds=first,
                generation_seconds=total, decode_tokens_per_second=decode,
                context_tokens=done['append_position'])


def print_stats(record):
    stats = interaction_stats(record)
    record['statistics'] = stats
    rate = (f"{stats['decode_tokens_per_second']:.3f} tok/s"
            if stats['decode_tokens_per_second'] is not None else 'n/a (one token)')
    print(f"[{stats['output_tokens']} tokens | first token {stats['first_token_seconds']:.3f} s"
          f" | decode {rate} | generation {stats['generation_seconds']:.3f} s"
          f" | context {stats['context_tokens']}/4096]")


def main():
    try:
        from .chat_tokenizer import ChatTokenizer
    except ImportError:
        from chat_tokenizer import ChatTokenizer
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--assets', type=Path, default=ROOT/'build/tokenizer')
    parser.add_argument('--transport', type=Path, default=ROOT/'ps/token_transport')
    parser.add_argument('--max-new-tokens', type=int, default=32)
    parser.add_argument('--irq-timeout-ms', type=parse_irq_timeout_ms, default=DEFAULT_IRQ_TIMEOUT_MS,
                        help='Finite per-IRQ wait bound (1000..86400000 ms); default 6 hours for long prefills')
    parser.add_argument('--prompt', help='Run one prompt, then exit')
    parser.add_argument('--results', type=Path, help='Save token IDs and measured completion records')
    args = parser.parse_args()
    if not 1 <= args.max_new_tokens <= 4096:
        parser.error('--max-new-tokens must be 1..4096')
    if not 1000 <= args.irq_timeout_ms <= MAX_IRQ_TIMEOUT_MS:
        parser.error(f'--irq-timeout-ms must be 1000..{MAX_IRQ_TIMEOUT_MS}')
    tokenizer = ChatTokenizer(args.assets)
    transport = Transport(args.transport, irq_timeout_ms=args.irq_timeout_ms)
    records, last_output = [], None
    try:
        transport.clear()
        if args.prompt is not None:
            records.append(respond(transport, tokenizer, args.prompt, args.max_new_tokens))
            print_stats(records[-1])
        else:
            print('BitNet FPGA chat — /reset clears context; /quit exits.')
            while True:
                try:
                    text = input('You: ')
                except EOFError:
                    break
                if text.strip() == '/quit':
                    break
                if text.strip() == '/reset':
                    transport.clear(); last_output = None
                    print('Context cleared.');continue
                if not text.strip():
                    continue
                try:
                    print('Assistant: ', end='', flush=True)
                    record = respond(transport, tokenizer, text, args.max_new_tokens, last_output)
                    records.append(record)
                    print_stats(record)
                    if record['output_ids']:
                        last_output = record['output_ids'][-1]
                    if record['completion']['reason'] == 3:
                        print('Context is full. Use /reset to start a new conversation.')
                except ValueError as error:
                    print(str(error), file=sys.stderr)
    finally:
        transport.close()
        if args.results:
            args.results.parent.mkdir(parents=True, exist_ok=True)
            args.results.write_text(json.dumps(dict(records=records,
                scope='Physical PL generation via token transport; PS tokenization and text I/O'), indent=2)+'\n')


if __name__ == '__main__':
    main()
