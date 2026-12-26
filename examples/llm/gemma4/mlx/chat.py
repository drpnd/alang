#!/usr/bin/env python3
"""A chat with Gemma 4 E2B or E4B on Apple's GPU, in Python.

A small chat over the MLX bridge (libgemma4_mlx.dylib), for trying the
library out from Python; the program is gemma4_mlx --chat:

    python3 examples/llm/gemma4/mlx/chat.py [MODEL] [--system TEXT] [--reply N]
                                        [--max-pos P] [--lib LIB]

MODEL is a model.safetensors file, its folder or a Hugging Face id in the
local cache (default google/gemma-4-E4B-it).  LIB is the library that
build.sh makes (default $GEMMA4_MLX_LIB or
/tmp/gemma4_mlx/libgemma4_mlx.dylib).

One message per line.  /clear starts a new conversation; /quit, /exit
or the end of the input ends the chat; Ctrl-C stops an answer and keeps
the conversation.
"""
import argparse
import os
import signal
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bridge import DEFAULT_LIB, Bridge  # noqa: E402

DEFAULT_MODEL = "google/gemma-4-E4B-it"


def turn_text(message, first, after_answer, system=None):
    """The text of a user's turn in the format of Gemma 4, the tokens that
    gemma4_fast --chat (and gemma4_mlx --chat) runs: <bos> and the system
    turn at the start of a conversation, the end of the last answer
    (<turn|>\\n) after one."""
    text = ""
    if first:
        text = "<bos>"
        if system is not None:
            text += f"<|turn>system\n{system}<turn|>\n"
    if after_answer:
        text += "<turn|>\n"
    return text + f"<|turn>user\n{message}<turn|>\n<|turn>model\n"


class Chat:
    def __init__(self, bridge, system=None, reply=2048):
        self.bridge = bridge
        self.system = system
        self.reply = reply
        self.interrupted = False
        self.clear()

    def clear(self):
        self.pos = 0               # the next position of the conversation
        self.after_answer = False  # the last answer still needs <turn|>\n

    def _on_sigint(self, signum, frame):
        self.interrupted = True

    def say(self, message):
        """Print the answer to message; returns its number of tokens."""
        b = self.bridge
        ids = b.tokenize(turn_text(message, self.pos == 0, self.after_answer, self.system))
        if self.pos + len(ids) + 3 > b.max_pos:
            print("(the conversation is too long: /clear starts a new one)", file=sys.stderr)
            return 0
        self.interrupted = False
        old = signal.signal(signal.SIGINT, self._on_sigint)
        n = 0
        full = False
        try:
            token = b.forward(ids, self.pos)
            self.pos += len(ids)
            self.after_answer = True
            start = time.monotonic()
            sys.stdout.flush()
            while not b.is_stop(token) and n < self.reply and not self.interrupted:
                if self.pos + 3 > b.max_pos:
                    full = True
                    break
                # print the token, then run it: the cache always holds the
                # conversation as printed
                b.print_token(token)
                n += 1
                token = b.forward([token], self.pos)
                self.pos += 1
            b.print_end()
            os.write(1, b"\n")
            if full:
                print("(the conversation is full: /clear starts a new one)", file=sys.stderr)
            secs = max(time.monotonic() - start, 1e-3)
            print(f"[{n} tokens, {n / secs:.1f} tokens/s]", file=sys.stderr)
        except RuntimeError:
            b.print_end()
            print("\n(the model failed: a new conversation starts)", file=sys.stderr)
            self.clear()
        finally:
            signal.signal(signal.SIGINT, old)
        return n


def main():
    ap = argparse.ArgumentParser(description="A chat with Gemma 4 on the GPU (MLX).")
    ap.add_argument("model", nargs="?", default=DEFAULT_MODEL)
    ap.add_argument("--system", help="a system turn at the start of each conversation")
    ap.add_argument("--reply", type=int, default=2048, help="most tokens of an answer")
    ap.add_argument("--max-pos", type=int, default=8192, help="tokens of conversation")
    ap.add_argument("--lib", default=DEFAULT_LIB)
    args = ap.parse_args()
    if args.reply < 1 or args.max_pos < 64:
        ap.error("--reply must be at least 1 and --max-pos at least 64")

    bridge = Bridge(args.lib)
    bridge.load(args.model, args.max_pos)
    d = bridge.dims()
    print(f"{bridge.model_file()}: {d['layers']} layers, hidden {d['hidden']}, "
          f"{d['gpu_mb']} MiB on the GPU, {d['max_pos']} positions", file=sys.stderr)
    chat = Chat(bridge, args.system, args.reply)
    tty = sys.stdin.isatty()
    if tty:
        import readline  # noqa: F401  (line editing and history for input())
    print("Gemma 4 on the GPU (MLX).  /clear starts a new conversation, /quit ends.",
          file=sys.stderr)
    while True:
        try:
            line = input("> " if tty else "")
        except EOFError:
            break
        except KeyboardInterrupt:
            print()
            continue
        line = line.rstrip("\r")
        if not line:
            continue
        if line in ("/quit", "/exit"):
            break
        if line == "/clear":
            chat.clear()
            print("(a new conversation)", file=sys.stderr)
            continue
        chat.say(line)
    bridge.unload()


if __name__ == "__main__":
    main()
