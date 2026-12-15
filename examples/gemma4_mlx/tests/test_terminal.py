#!/usr/bin/env python3
"""Tests of the line editor of the MLX bridge (terminal.cpp), on a
pseudo-terminal; no model is needed.

    python3 examples/gemma4_mlx/tests/test_terminal.py [-v]

The library is GEMMA4_MLX_LIB (default /tmp/gemma4_mlx/libgemma4_mlx.dylib,
made by build.sh).
"""
import ctypes
import os
import pty
import select
import sys
import time
import unittest

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
from bridge import DEFAULT_LIB  # noqa: E402

# Run in the child: read lines with gm_read_line and print each result
# as "<n>:<hex of the bytes>" so that the parent sees the exact bytes.
CHILD = r"""
import ctypes, sys
lib = ctypes.CDLL(sys.argv[1])
lib.gm_read_line.argtypes = [ctypes.c_char_p, ctypes.c_int64, ctypes.c_char_p]
lib.gm_read_line.restype = ctypes.c_int64
buf = ctypes.create_string_buffer(int(sys.argv[2]))
while True:
    n = lib.gm_read_line(buf, len(buf), b"> ")
    data = buf.raw[:max(n, 0)]
    sys.stdout.write("RESULT %d:%s\n" % (n, data.hex()))
    sys.stdout.flush()
    if n == -1:
        break
"""


class Pty:
    def __init__(self, lib, size=4096):
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.execvp(sys.executable, [sys.executable, "-c", CHILD, lib, str(size)])
        self.out = b""

    def send(self, data):
        os.write(self.fd, data)

    def fill(self, end):
        r, _, _ = select.select([self.fd], [], [], max(0, end - time.time()))
        if not r:
            raise TimeoutError(self.out)
        try:
            data = os.read(self.fd, 4096)
        except OSError:
            data = b""
        if not data:
            raise EOFError(self.out)
        self.out += data

    def wait_prompt(self, timeout=10):
        """Wait until the child shows its prompt: keys sent earlier would
        meet the terminal before the editor switches it to raw mode."""
        end = time.time() + timeout
        while b"> " not in self.out:
            self.fill(end)

    def result(self, timeout=10):
        """The next (n, bytes) the child read."""
        end = time.time() + timeout
        while b"RESULT " not in self.out or b"\n" not in self.out.split(b"RESULT ", 1)[1]:
            self.fill(end)
        _, rest = self.out.split(b"RESULT ", 1)
        line, self.out = rest.split(b"\n", 1)
        n, hexdata = line.strip().split(b":")
        return int(n), bytes.fromhex(hexdata.decode())

    def close(self):
        try:
            os.close(self.fd)
        except OSError:
            pass
        os.waitpid(self.pid, 0)


@unittest.skipUnless(os.path.exists(DEFAULT_LIB), f"{DEFAULT_LIB} is not built")
class TestLineEditor(unittest.TestCase):
    def setUp(self):
        self.t = Pty(DEFAULT_LIB)

    def tearDown(self):
        self.t.close()

    def line(self, keys):
        self.t.wait_prompt()
        self.t.send(keys)
        return self.t.result()

    def test_ascii(self):
        self.assertEqual(self.line(b"hello\r"), (5, b"hello"))

    def test_utf8_kept(self):
        text = "日本の首都は? 🍣 é".encode()
        self.assertEqual(self.line(text + b"\r"), (len(text), text))

    def test_backspace_removes_a_whole_character(self):
        self.assertEqual(self.line("東京です".encode() + b"\x7f\x7f\r"), (6, "東京".encode()))

    def test_cursor_moves_by_characters(self):
        # left twice over two kanji, insert, Ctrl-E, append
        keys = "あいう".encode() + b"\x1b[D\x1b[D" + b"X" + b"\x05" + b"!" + b"\r"
        self.assertEqual(self.line(keys), (11, "あXいう!".encode()))

    def test_home_end_kill(self):
        keys = b"world\x01hello \x05\x0b!\r"  # Ctrl-A, insert, Ctrl-E, Ctrl-K
        self.assertEqual(self.line(keys), (12, b"hello world!"))
        keys = b"abc def\x17xyz\r"  # Ctrl-W
        self.assertEqual(self.line(keys), (7, b"abc xyz"))
        keys = b"abc\x01\x0b\r"  # Ctrl-A, Ctrl-K
        self.assertEqual(self.line(keys), (0, b""))

    def test_delete_and_ctrl_d(self):
        keys = b"abcd\x01\x1b[3~\x04\r"  # Delete, then Ctrl-D deletes too
        self.assertEqual(self.line(keys), (2, b"cd"))

    def test_history(self):
        self.assertEqual(self.line(b"first\r"), (5, b"first"))
        self.assertEqual(self.line(b"second\r"), (6, b"second"))
        self.assertEqual(self.line(b"\x1b[A\x1b[A\r"), (5, b"first"))
        self.assertEqual(self.line(b"new\x1b[A\x1b[B\r"), (3, b"new"))

    def test_ctrl_c_drops_the_line(self):
        self.assertEqual(self.line(b"abc\x03"), (-2, b""))
        self.assertEqual(self.line(b"next\r"), (4, b"next"))

    def test_ctrl_d_on_empty_line_ends(self):
        self.assertEqual(self.line(b"\x04"), (-1, b""))

    def test_long_line_wraps(self):
        text = ("x" * 150 + "漢字" * 40).encode()
        self.assertEqual(self.line(text + b"\x01\x05\r"), (len(text), text))


@unittest.skipUnless(os.path.exists(DEFAULT_LIB), f"{DEFAULT_LIB} is not built")
class TestPipedInput(unittest.TestCase):
    def read_lines(self, data, size=4096):
        import subprocess
        res = subprocess.run([sys.executable, "-c", CHILD, DEFAULT_LIB, str(size)],
                             input=data, capture_output=True)
        out = []
        for line in res.stdout.decode().splitlines():
            n, h = line.split(" ", 1)[1].split(":")
            out.append((int(n), bytes.fromhex(h)))
        return out, res.stderr.decode()

    def test_lines_as_they_are(self):
        out, _ = self.read_lines("one\r\n日本語\n\nlast".encode())
        self.assertEqual(out, [(3, b"one"), (9, "日本語".encode()), (0, b""), (4, b"last"),
                               (-1, b"")])

    def test_too_long_is_cut_at_a_character(self):
        out, err = self.read_lines(("あ" * 10 + "\n").encode(), size=8)
        self.assertEqual(out[0], (6, "ああ".encode()))
        self.assertIn("cut", err)


if __name__ == "__main__":
    unittest.main()
