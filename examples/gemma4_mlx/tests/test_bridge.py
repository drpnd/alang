#!/usr/bin/env python3
"""Tests of the MLX bridge and the gemma4_mlx program with a model.

    python3 examples/gemma4_mlx/tests/test_bridge.py [-v]

They need what build.sh makes (GEMMA4_MLX_BUILD, default /tmp/gemma4_mlx:
the library and the program) and an instruction-tuned model: a Hugging
Face id in the local cache or a folder (GEMMA4_MLX_MODEL, default
google/gemma-4-E4B-it).  Without them the tests are skipped.  One model
is loaded at a time (E4B takes about 9 GB of the GPU's memory).

The answers are greedy, so they are the same on every run; the tests
check only what any working model says ("Paris", "東京").
gemma4_mlx's numbers are compared with the CPU engine by compare_fast.py.
"""
import os
import pty
import select
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
from bridge import Bridge  # noqa: E402
from chat import turn_text  # noqa: E402

BUILD = os.environ.get("GEMMA4_MLX_BUILD", "/tmp/gemma4_mlx")
LIB = os.environ.get("GEMMA4_MLX_LIB", os.path.join(BUILD, "libgemma4_mlx.dylib"))
PROGRAM = os.path.join(BUILD, "gemma4_mlx")
MODEL = os.environ.get("GEMMA4_MLX_MODEL", "google/gemma-4-E4B-it")


def model_dir():
    """The folder of MODEL, or None when it is not here."""
    if os.path.isdir(MODEL):
        return MODEL
    try:
        from huggingface_hub import snapshot_download
        return snapshot_download(MODEL, local_files_only=True)
    except Exception:
        return None


MODEL_DIR = model_dir()
HAVE_LIB = os.path.exists(LIB)
HAVE_MODEL = MODEL_DIR is not None and os.path.exists(os.path.join(MODEL_DIR, "config.json"))


def capture_stdout(fn):
    """Run fn with file descriptor 1 on a file; returns fn's result and
    the size of the file after each of its calls to step (see below)."""
    sys.stdout.flush()
    saved = os.dup(1)
    with tempfile.TemporaryFile() as f:
        os.dup2(f.fileno(), 1)
        try:
            sizes = []
            fn(lambda: sizes.append(os.fstat(f.fileno()).st_size))
        finally:
            os.dup2(saved, 1)
            os.close(saved)
        f.seek(0)
        return f.read(), sizes


@unittest.skipUnless(HAVE_LIB and HAVE_MODEL, f"needs {LIB} and the model {MODEL}")
class TestBridge(unittest.TestCase):
    """The library through ctypes (bridge.py), the model loaded once."""

    @classmethod
    def setUpClass(cls):
        cls.b = Bridge(LIB)
        cls.b.load(MODEL, 2048)

    @classmethod
    def tearDownClass(cls):
        cls.b.unload()

    def greedy(self, ids, n):
        """n greedy tokens after ids (from position 0)."""
        out = []
        token = self.b.forward(ids, 0)
        pos = len(ids)
        for _ in range(n):
            out.append(token)
            token = self.b.forward([token], pos)
            pos += 1
        return out

    def test_turn_format(self):
        """The turns the chat writes are the ids of the model's chat
        template (transformers' apply_chat_template)."""
        try:
            from transformers import AutoTokenizer
        except ImportError:
            self.skipTest("no transformers")
        tok = AutoTokenizer.from_pretrained(MODEL_DIR)
        messages = [
            {"role": "system", "content": "You answer briefly."},
            {"role": "user", "content": "What is the capital of France?"},
            {"role": "assistant", "content": "Paris."},
            {"role": "user", "content": "日本は？"},
        ]
        want = tok.apply_chat_template(messages, tokenize=True, add_generation_prompt=True)
        if isinstance(want, dict) or hasattr(want, "input_ids"):
            want = want["input_ids"]
        got = (self.b.tokenize(turn_text(messages[1]["content"], True, False, messages[0]["content"]))
               + self.b.tokenize("Paris.")
               + self.b.tokenize(turn_text(messages[3]["content"], False, True)))
        self.assertEqual(got, list(want))

    def test_special_tokens(self):
        self.assertEqual(self.b.tokenize("<bos><|turn>user\n"), [2, 105, 2364, 107])
        self.assertEqual(self.b.token_id("<turn|>"), 106)
        self.assertTrue(self.b.is_stop(106))
        self.assertTrue(self.b.is_stop(1))
        self.assertFalse(self.b.is_stop(107))

    def test_long_text(self):
        """More than the 256 tokens the old bridge could tokenize."""
        ids = self.b.tokenize("one two three four five six seven eight nine ten " * 60)
        self.assertGreater(len(ids), 590)
        self.assertEqual(len(self.b.tokenize("")), 0)

    def test_print_utf8(self):
        """The text printed a token at a time is the text, and every
        prefix printed is whole UTF-8 characters."""
        # 𠮷, 𓀀 and ꙮ are not in the vocabulary: a token for each byte
        text = "日本の首都は東京です。🍣🎌 naïve café, Ωμέγα 😀👍🏽 𠮷野家 𓀀ꙮ ok"
        ids = self.b.tokenize(text)

        def run(step):
            for t in ids:
                self.b.print_token(t)
                step()
            self.b.print_end()
        data, sizes = capture_stdout(run)
        self.assertEqual(data.decode("utf-8"), text)
        # some characters are several tokens (bytes), printed with the last
        self.assertLess(len(set(sizes)), len(sizes))
        for size in sizes:
            data[:size].decode("utf-8")  # raises when a character was cut

    def test_raw(self):
        ids = self.b.tokenize("<bos>The capital of France is")
        out = self.greedy(ids, 3)
        self.assertEqual(out[0], self.b.tokenize(" Paris")[0])

    def test_blocks_and_steps(self):
        """A prompt run in one call (in blocks of 512) and a token at a
        time give the same greedy tokens (but for near ties)."""
        ids = self.b.tokenize(turn_text("Tell me about the history of the "
                                        "printing press in a few paragraphs. " * 4,
                                        True, False))
        ids = (ids * 3)[:96]
        whole, _ = self.b.forward_all(ids, 0)
        steps = [self.b.forward([t], p) for p, t in enumerate(ids)]
        same = sum(a == b for a, b in zip(whole, steps))
        self.assertGreaterEqual(same, len(ids) - 2, (whole, steps))

    def test_past_the_window(self):
        """A fact from more than 512 tokens (the sliding window) back."""
        filler = ("The weather report said that the morning would be cloudy, "
                  "with some sun in the afternoon and a light wind from the west. ") * 24
        msg = ("Remember this: the secret code is 4817.\n\n" + filler
               + "\n\nWhat is the secret code? Answer with the number only.")
        ids = self.b.tokenize(turn_text(msg, True, False))
        self.assertGreater(len(ids), 600)
        out = self.greedy(ids, 4)
        digits = self.b.tokenize("4817")
        self.assertEqual(out[:len(digits)], digits)

    def test_errors(self):
        with self.assertRaises(RuntimeError):
            self.b.forward([2], 5000)       # past the cache
        with self.assertRaises(RuntimeError):
            self.b.forward([300000], 0)     # not a token
        self.test_raw()                     # and it still works


def run_program(args, stdin="", timeout=300):
    return subprocess.run([PROGRAM, MODEL] + args, input=stdin.encode(), capture_output=True,
                          timeout=timeout)


@unittest.skipUnless(os.path.exists(PROGRAM) and HAVE_MODEL,
                     f"needs {PROGRAM} and the model {MODEL}")
class TestProgram(unittest.TestCase):
    """The alang program gemma4_mlx."""

    def test_chat(self):
        r = run_program(["--reply", "60", "--max-pos", "2048"],
                        "What is the capital of France? Answer in one short sentence.\n"
                        "And of Japan?\n"
                        "日本の首都はどこですか？一文で答えてください。\n"
                        "/clear\n"
                        "What is the capital of Italy? Answer in one short sentence.\n")
        out, err = r.stdout.decode(), r.stderr.decode()
        self.assertEqual(r.returncode, 0, err)
        lines = [line for line in out.splitlines() if line]
        self.assertEqual(len(lines), 4, out)
        self.assertIn("Paris", lines[0])
        self.assertIn("Tokyo", lines[1])
        self.assertIn("東京", lines[2])
        self.assertIn("Rome", lines[3])
        self.assertIn("(a new conversation)", err)
        self.assertEqual(err.count(" tokens/s]"), 4)

    def test_prompt(self):
        r = run_program(["--system", "Answer with a number only.", "What is 2 + 3?"])
        self.assertEqual(r.returncode, 0, r.stderr.decode())
        self.assertEqual(r.stdout.decode().strip(), "5")

    def test_raw(self):
        r = run_program(["--raw", "The capital of France is", "--tokens", "4"])
        self.assertEqual(r.returncode, 0, r.stderr.decode())
        self.assertIn("Paris", r.stdout.decode())
        self.assertIn("[4 tokens", r.stderr.decode())

    def test_reply_limit(self):
        r = run_program(["--reply", "5", "Count from 1 to 100, separated by commas."])
        self.assertEqual(r.returncode, 0, r.stderr.decode())
        self.assertIn("[5 tokens", r.stderr.decode())

    def test_too_long(self):
        r = run_program(["--max-pos", "64", "--reply", "40"],
                        "Write the word apple twenty times.\nAnd banana?\n")
        self.assertEqual(r.returncode, 0)
        self.assertIn("/clear starts a new one", r.stderr.decode())

    def test_usage(self):
        for args in [[], ["--max-pos", "10"], ["--bogus"], ["a", "b", "c"]]:
            r = subprocess.run([PROGRAM] + args, capture_output=True, timeout=30)
            self.assertEqual(r.returncode, 2, args)
            self.assertIn(b"usage:", r.stderr)

    def test_missing_model(self):
        r = subprocess.run([PROGRAM, "/nonexistent/model", "hi"], capture_output=True, timeout=30)
        self.assertEqual(r.returncode, 1)

    def test_ctrl_c(self):
        """On a terminal, Ctrl-C stops an answer and the chat goes on
        with the same conversation."""
        pid, fd = pty.fork()
        if pid == 0:
            os.execv(PROGRAM, [PROGRAM, MODEL, "--max-pos", "2048"])
        out = b""

        def wait_for(pattern, start, timeout=120):
            """The index of pattern in out after start, reading until it comes."""
            nonlocal out
            end = time.time() + timeout
            while out.find(pattern, start) < 0:
                r, _, _ = select.select([fd], [], [], max(0, end - time.time()))
                if not r:
                    raise TimeoutError(out.decode(errors="replace"))
                try:
                    data = os.read(fd, 4096)
                except OSError:
                    data = b""
                if not data:
                    raise EOFError(out.decode(errors="replace"))
                out += data
            return out.find(pattern, start)

        try:
            wait_for(b"> ", 0)
            os.write(fd, b"Write a long story about a cat named Tama.\r")
            # the editor ends the line with \r\n; then wait for some answer
            mark = wait_for(b"\r\n", wait_for(b"Tama.", 0, 30), 30) + 2
            wait_for(b" ", mark + 200, 60)
            os.write(fd, b"\x03")
            stats = wait_for(b" tokens/s]", mark, 30)
            wait_for(b"> ", stats, 30)
            self.assertNotIn(b"^C", out[mark:])
            n = int(out[out.rindex(b"[", 0, stats) + 1:].split(b" ")[0])
            self.assertLess(n, 400)   # cut: a long story is more
            mark = len(out)
            os.write(fd, b"What is the name of the cat? Answer with the name only.\r")
            stats = wait_for(b" tokens/s]", mark, 60)
            wait_for(b"> ", stats, 30)
            self.assertIn(b"Tama", out[out.index(b"only.", mark):stats])
            os.write(fd, b"/quit\r")
            _, status = os.waitpid(pid, 0)
            pid = 0
            self.assertEqual(os.waitstatus_to_exitcode(status), 0)
        finally:
            os.close(fd)
            if pid:
                os.kill(pid, 9)
                os.waitpid(pid, 0)

@unittest.skipUnless(HAVE_LIB and HAVE_MODEL, f"needs {LIB} and the model {MODEL}")
class TestReference(unittest.TestCase):
    def test_same_tokens(self):
        """The bridge and the Python reference (reference_mlx.py: f32, no
        cache) give the same greedy token after each position of a prompt
        longer than the sliding window, but for near ties."""
        try:
            import mlx.core as mx
            from reference_mlx import Gemma4
        except ImportError as e:
            self.skipTest(str(e))
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        from compare_fast import TEXT
        ref = Gemma4(MODEL)
        ids = ref.tok.encode(TEXT)
        self.assertGreater(len(ids), 700)
        want = ref.argmax_all(ids)
        del ref
        mx.clear_cache()
        b = Bridge(LIB)
        b.load(MODEL, 1024)
        try:
            got, _ = b.forward_all(ids, 0)
        finally:
            b.unload()
        same = sum(a == b for a, b in zip(got, want))
        self.assertGreaterEqual(same, 0.97 * len(ids), f"{same} of {len(ids)}")


if __name__ == "__main__":
    unittest.main()
