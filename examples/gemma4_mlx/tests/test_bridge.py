#!/usr/bin/env python3
"""Tests of the MLX bridge and the gemma4_mlx program with a model.

    python3 examples/gemma4_mlx/tests/test_bridge.py [-v]

They need what build.sh makes (GEMMA4_MLX_BUILD, default /tmp/gemma4_mlx:
the library and the program), python3 with tokenizers, and an
instruction-tuned model: a Hugging Face id in the local cache or a
folder (GEMMA4_MLX_MODEL, default google/gemma-4-E4B-it).  Without them
the tests are skipped.  One model is loaded at a time (E4B takes about
9 GB of the GPU's memory).

TestBridge checks the library (bridge.py), TestProgram that gemma4_mlx
is gemma4_fast's program: its modes and output, the tokens of its chat,
its tokenizer and its server; TestReference the library against
reference_mlx.py.  The answers are greedy, so they are the same on
every run; the tests check only what any working model says ("Paris",
"東京").  compare_fast.py compares gemma4_mlx with gemma4_fast token by
token, and examples/gemma4_cpu/fast/serve_check.py checks its server.
"""
import json
import os
import select
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.request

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
MODEL_FILE = os.path.join(MODEL_DIR or "", "model.safetensors")
TOKENIZER = os.path.join(MODEL_DIR or "", "tokenizer.json")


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


def run_program(args, stdin="", timeout=300, model=None):
    """gemma4_mlx MODEL args (no MODEL when model is False)."""
    cmd = [PROGRAM] + ([] if model is False else [model or MODEL]) + args
    return subprocess.run(cmd, input=stdin.encode(), capture_output=True, timeout=timeout)


def library_ids(text):
    """The ids of the tokenizers library for text (special tokens written
    in it become their ids)."""
    from tokenizers import Tokenizer
    return Tokenizer.from_file(TOKENIZER).encode(text, add_special_tokens=False).ids


@unittest.skipUnless(os.path.exists(PROGRAM) and HAVE_MODEL,
                     f"needs {PROGRAM} and the model {MODEL}")
class TestProgram(unittest.TestCase):
    """gemma4_mlx: gemma4_fast's command line with the forward pass on the GPU."""

    def test_usage(self):
        r = run_program([], model=False)
        self.assertEqual(r.returncode, 1)
        self.assertTrue(r.stderr.startswith(b"gemma4_mlx: usage: gemma4_mlx MODEL.safetensors "),
                        r.stderr)

    def test_tokens(self):
        """The tokens after "The capital of France is", as gemma4_fast
        prints them, from MODEL as an id, a folder and a file."""
        outs = []
        for model in (MODEL, MODEL_DIR, MODEL_FILE):
            r = run_program(["--tokens", "3"], model=model)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn(b"18 shared layers, on the GPU", r.stderr)
            self.assertIn(b"generation: 2 tokens", r.stderr)
            outs.append(r.stdout)
        self.assertEqual(outs[0], outs[1])
        self.assertEqual(outs[0], outs[2])
        tokens = [int(w) for w in outs[0].split()]
        self.assertEqual(len(tokens), 3)
        self.assertEqual(tokens[0], library_ids(" Paris")[0])

    def test_trace(self):
        r = run_program(["--tokens", "4", "--trace"])
        self.assertEqual(r.returncode, 0, r.stderr)
        lines = r.stdout.decode().splitlines()
        trace = [line.split() for line in lines[:-1]]
        self.assertEqual(len(trace), 6 + 3)
        prompt = [2, 818, 5279, 529, 7001, 563]
        for p, w in enumerate(trace):
            self.assertEqual((w[0], w[2], w[4], w[6]), ("pos", "in", "out", "top"))
            self.assertEqual(int(w[1]), p)
            if p < 6:
                self.assertEqual(int(w[3]), prompt[p])
            else:
                self.assertEqual(int(w[3]), int(trace[p - 1][5]))  # the token before
        self.assertEqual([int(x) for x in lines[-1].split()], [int(w[5]) for w in trace[5:]])

    def test_chat(self):
        r = run_program(["--chat", "--reply", "60"],
                        "What is the capital of France? Answer in one short sentence.\n"
                        "And of Japan?\n"
                        "日本の首都はどこですか？一文で答えてください。\n"
                        "/clear\n"
                        "What is the capital of Italy? Answer in one short sentence.\n")
        out, err = r.stdout.decode(), r.stderr.decode()
        self.assertEqual(r.returncode, 0, err)
        answers = [a for a in out.split("> ") if a.strip()]
        self.assertEqual(len(answers), 4, out)
        self.assertIn("Paris", answers[0])
        self.assertIn("Tokyo", answers[1])
        self.assertIn("東京", answers[2])
        self.assertIn("Rome", answers[3])
        self.assertIn("(the conversation starts over)", err)
        self.assertEqual(err.count(" positions used]"), 4)

    def test_chat_tokens(self):
        """The tokens a chat runs are those of the model's chat template
        (test_turn_format checks turn_text against transformers)."""
        msgs = ["Say hello.", "日本語で挨拶して。"]
        r = run_program(["--chat", "--trace", "--reply", "30", "--system", "Be brief."],
                        "\n".join(msgs) + "\n")
        self.assertEqual(r.returncode, 0, r.stderr)
        ran = [int(line.split()[1]) for line in r.stderr.decode().splitlines()
               if line.startswith("in ")]
        first = library_ids(turn_text(msgs[0], True, False, "Be brief."))
        self.assertEqual(ran[:len(first)], first)
        # the answer, then <turn|>\n and the next message
        answer = ran[len(first):]
        nxt = library_ids(turn_text(msgs[1], False, True))
        k = answer.index(nxt[0])
        self.assertEqual(answer[k:k + len(nxt)], nxt)

    def test_encode_decode(self):
        texts = ["Hello, world!", "日本の首都は東京です。", "  spaces\n\nand lines  ", "🍣 𠮷野家"]
        with tempfile.NamedTemporaryFile("wb") as f:
            f.write(b"\0".join(t.encode() for t in texts))
            f.flush()
            r = run_program(["--tokenizer", TOKENIZER, "--encode", f.name], model=False)
        self.assertEqual(r.returncode, 0, r.stderr)
        ids = [[int(w) for w in line.split()] for line in r.stdout.decode().splitlines()]
        self.assertEqual(ids, [library_ids(t) for t in texts])
        # --decode: the text of each line of ids, each followed by a zero byte
        r = run_program(["--tokenizer", TOKENIZER, "--decode"],
                        "\n".join(" ".join(map(str, i)) for i in ids) + "\n", model=False)
        self.assertEqual(r.stdout.split(b"\0")[:-1], [t.encode() for t in texts])

    def test_serve(self):
        """--serve: OpenAI's chat completions (serve_check.py of
        examples/gemma4_cpu/fast checks all of it)."""
        port = 18590
        srv = subprocess.Popen([PROGRAM, MODEL_FILE, "--serve", "--port", str(port)],
                               stderr=subprocess.PIPE)
        try:
            log = b""
            end = time.time() + 120
            while b"serving " not in log:
                r, _, _ = select.select([srv.stderr], [], [], max(0, end - time.time()))
                self.assertTrue(r, log)
                part = os.read(srv.stderr.fileno(), 4096)
                self.assertTrue(part, log)
                log += part
            base = f"http://127.0.0.1:{port}/v1"
            with urllib.request.urlopen(base + "/models", timeout=60) as resp:
                models = json.load(resp)
            if not os.path.exists(MODEL):  # an id: the name the server gives it
                self.assertEqual(models["data"][0]["id"], MODEL)
            body = json.dumps({"model": models["data"][0]["id"], "temperature": 0, "max_tokens": 30,
                               "messages": [{"role": "user", "content":
                                             "What is the capital of France? Answer in one sentence."}]})
            req = urllib.request.Request(base + "/chat/completions", data=body.encode(),
                                         headers={"Content-Type": "application/json"})
            with urllib.request.urlopen(req, timeout=120) as resp:
                answer = json.load(resp)["choices"][0]["message"]["content"]
            self.assertIn("Paris", answer)
        finally:
            srv.terminate()
            srv.wait(timeout=30)
            srv.stderr.close()

    def test_missing_model(self):
        r = run_program(["--tokens", "1"], model="/nonexistent/model.safetensors")
        self.assertEqual(r.returncode, 1)
        self.assertIn(b"gemma4_mlx: ", r.stderr)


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
