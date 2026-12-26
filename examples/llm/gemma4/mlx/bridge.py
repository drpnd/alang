"""The MLX bridge (libgemma4_mlx.dylib, see mlx_bridge.h) from Python.

chat.py and the tests use it; build.sh makes the library.  One model at
a time: the library holds it for the whole process.
"""
import ctypes
import os

DEFAULT_LIB = os.environ.get("GEMMA4_MLX_LIB", "/tmp/gemma4_mlx/libgemma4_mlx.dylib")

_I64 = ctypes.c_int64
_P64 = ctypes.POINTER(ctypes.c_int64)


class Bridge:
    def __init__(self, lib=DEFAULT_LIB):
        if not os.path.exists(lib):
            raise FileNotFoundError(
                f"{lib} is missing: build it with bash examples/llm/gemma4/mlx/build.sh"
                f" {os.path.dirname(lib)}")
        self.lib = ctypes.CDLL(lib)
        for name, args in [
            ("gm_load", [ctypes.c_char_p, _I64]),
            ("gm_unload", []),
            ("gm_max_pos", []),
            ("gm_forward", [_P64, _I64, _I64]),
            ("gm_forward_all", [_P64, _I64, _I64, _P64, _P64]),
            ("gm_is_stop", [_I64]),
            ("gm_tokenize", [ctypes.c_char_p, _I64, _P64, _I64]),
            ("gm_token_id", [ctypes.c_char_p]),
            ("gm_dims", [_P64]),
            ("gm_print_token", [_I64]),
            ("gm_print_end", []),
        ]:
            f = getattr(self.lib, name)
            f.argtypes = args
            f.restype = _I64

    def load(self, model, max_pos=0):
        if self.lib.gm_load(model.encode(), max_pos) != 0:
            raise RuntimeError(f"gemma4_mlx could not load {model}")
        self.max_pos = self.lib.gm_max_pos()

    def dims(self):
        """layers, hidden, heads, kv_heads, vocab, shared, max_pos, gpu_mb"""
        d = (ctypes.c_int64 * 8)()
        self.lib.gm_dims(d)
        return dict(zip(("layers", "hidden", "heads", "kv_heads", "vocab", "shared",
                         "max_pos", "gpu_mb"), d))

    def model_file(self):
        f = self.lib.gm_model_file
        f.restype = ctypes.c_char_p
        return f().decode()

    def unload(self):
        self.lib.gm_unload()

    def forward(self, ids, pos):
        """The greedy token after ids, run at positions pos, pos + 1, ..."""
        arr = (ctypes.c_int64 * len(ids))(*ids)
        r = self.lib.gm_forward(arr, len(ids), pos)
        if r < 0:
            raise RuntimeError("gm_forward failed")
        return r

    def forward_all(self, ids, pos):
        """The greedy token after each of ids, and its logit times 10^6."""
        n = len(ids)
        arr = (ctypes.c_int64 * n)(*ids)
        out = (ctypes.c_int64 * n)()
        top = (ctypes.c_int64 * n)()
        if self.lib.gm_forward_all(arr, n, pos, out, top) != 0:
            raise RuntimeError("gm_forward_all failed")
        return list(out), list(top)

    def is_stop(self, token):
        return self.lib.gm_is_stop(token) == 1

    def tokenize(self, text):
        """The bridge's own tokenizer (tokenizer_helper.py in a process)."""
        data = text.encode()
        cap = len(data) + 16
        out = (ctypes.c_int64 * cap)()
        n = self.lib.gm_tokenize(data, len(data), out, cap)
        if n < 0 or n > cap:
            raise RuntimeError("gm_tokenize failed")
        return list(out[:n])

    def token_id(self, text):
        """The id of the token written as text ("<turn|>"), or -1."""
        return self.lib.gm_token_id(text.encode())

    def print_token(self, token):
        """Print the text of an answer's next token on file descriptor 1
        (characters split over tokens wait for their last byte)."""
        return self.lib.gm_print_token(token)

    def print_end(self):
        """Print what is left of the answer and start a new one."""
        return self.lib.gm_print_end()
