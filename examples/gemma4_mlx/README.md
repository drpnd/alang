# gemma4_mlx: Gemma 4 E2B and E4B on Apple's GPU, from alang

`gemma4_mlx.al` is a chat with Google's Gemma 4 E2B and E4B written in
alang. The model runs on the GPU of an Apple silicon Mac through
[MLX](https://github.com/ml-explore/mlx): a small C++ library (the
"bridge") reads the weights, runs the forward pass and holds the cache
of keys and values, and the alang program calls it with `extern fn`.
The CPU engines written in alang alone are in
[`../gemma4_cpu`](../gemma4_cpu/README.md).

| File | What |
|---|---|
| `gemma4_mlx.al` | the program: its options, the turn format, the chat, answers as they come |
| `mlx_bridge.h` | the C interface of the bridge (`gm_*`: every argument and result an `int64_t` or a pointer, as alang passes them) |
| `mlx_bridge.cpp` | the model: reading `model.safetensors` and `config.json`, the forward pass on MLX, the cache, the tokenizer's process, UTF-8 output |
| `terminal.cpp` | the line editor of the chat, and the terminal during an answer (Ctrl-C) |
| `tokenizer_helper.py` | the tokenizer (Hugging Face's `tokenizers` on the model's `tokenizer.json`), run by the bridge as a child process |
| `build.sh` | builds the program and the library |
| `bridge.py` | the library from Python (ctypes) |
| `chat.py` | the same chat in Python, over the same library |
| `reference_mlx.py` | the forward pass in plain Python and MLX: every product in f32, no cache; the tests compare the bridge with it |
| `tests/` | `test_terminal.py` (the line editor), `test_bridge.py` (the library and the program with a model), `compare_fast.py` (the bridge against `gemma4_fast`) |

## What it needs

- A Mac with Apple silicon and the Xcode command line tools (`clang++`).
- Python 3 with `mlx` and `tokenizers` (`pip install mlx tokenizers`).
  The `mlx` package has the C++ headers and `libmlx.dylib` the bridge is
  built with. `reference_mlx.py` and the tests also use `numpy` and
  `huggingface_hub`; `test_bridge.py` checks the turn format with
  `transformers` when it is there.
- An instruction-tuned model: `google/gemma-4-E4B-it` or
  `google/gemma-4-E2B-it`, for example `hf download google/gemma-4-E4B-it`
  (the base models do not know the turn format; use them with `--raw`).
  A model is named by its Hugging Face id, found in the local cache
  (`HF_HUB_CACHE`, `HF_HOME/hub` or `~/.cache/huggingface/hub`; nothing is
  downloaded), by its folder or by its `model.safetensors`.
  `config.json`, `tokenizer.json` and `generation_config.json` come from
  the same folder.

## Build

```bash
bash examples/gemma4_mlx/build.sh
```

It writes `/tmp/gemma4_mlx/gemma4_mlx` and
`/tmp/gemma4_mlx/libgemma4_mlx.dylib` (another folder: `build.sh OUT`).
The C bootstrap (`bootstrap/minica_test_build`, built by `make`)
compiles `gemma4_mlx.al`, and `clang++` links it with the bridge.

`PYTHON` chooses the Python whose `mlx` is used (default `python3`). The
program runs `tokenizer_helper.py` from this folder with that Python;
`GEMMA4_MLX_PYTHON` and `GEMMA4_MLX_HELPER` name others at run time.

## Run

```bash
/tmp/gemma4_mlx/gemma4_mlx google/gemma-4-E4B-it
```

is a chat: write a message and the answer is printed as it comes.

```
gemma4_mlx MODEL [--system TEXT] [--reply N] [--max-pos P] [PROMPT]
gemma4_mlx MODEL --raw TEXT [--tokens N] [--max-pos P]
```

| Option | |
|---|---|
| `PROMPT` | answer this one message and end |
| `--system TEXT` | a system turn at the start of each conversation |
| `--reply N` | an answer ends after N tokens (default 2048) |
| `--max-pos P` | room for P tokens of conversation (default 8192) |
| `--raw TEXT` | no turn format: the N tokens (`--tokens`, default 32) after `<bos>TEXT` |

In a chat, `/clear` starts a new conversation and `/quit`, `/exit` or the
end of the input ends it. On a terminal the line can be edited: the
arrows, Home and End, Ctrl-A, E, B, F, K, U, W and D, Ctrl-L, and up and
down for earlier lines; Ctrl-C drops the line. During an answer Ctrl-C
stops it and the conversation goes on (a second Ctrl-C before the first
is seen ends the program). The answer goes to the standard output, the
messages and the speed of each answer (`[42 tokens, 34.1 tokens/s]`) to
the standard error. With the standard input from a pipe, each line is a
message.

`python3 examples/gemma4_mlx/chat.py [MODEL]` is the same chat in Python
(default model `google/gemma-4-E4B-it`, the library of
`GEMMA4_MLX_LIB` or `/tmp/gemma4_mlx`; `--system`, `--reply`,
`--max-pos`, `--lib`).

`python3 examples/gemma4_mlx/reference_mlx.py [MODEL] --prompt TEXT --tokens N`
prints the greedy continuation of `<bos>TEXT` by the reference.

## How it works

**The turns.** The program writes each message in the turn format of
the model's chat template and gives it to the tokenizer as text, the
special tokens with it, as transformers tokenizes the template's text:

```
<bos><|turn>system\n{system}<turn|>\n
<|turn>user\n{message}<turn|>\n<|turn>model\n{answer}<turn|>\n
<|turn>user\n{message}<turn|>\n<|turn>model\n ...
```

An answer ends at a token of `eos_token_id` in `generation_config.json`
(`<turn|>`, `<eos>`, ...). Each token of an answer is printed and then
run through the model, so the cache holds exactly the conversation that
was printed; the next message starts with the `<turn|>\n` that closes the
answer (also when `--reply` or Ctrl-C cut it). `/clear` only starts again
at position 0: the model stays loaded.

**The forward pass** (`hidden` in `mlx_bridge.cpp`, and `reference_mlx.py`
in a page). The weights stay bf16 as in the file; the residual stream
is f32 and every matrix multiplies a bf16 copy of its input. As in
transformers' `modeling_gemma4.py`:

- The local (sliding) layers turn every pair of the 256 of a head with
  θ = 10,000. The full layers use "proportional" RoPE: θ = 1,000,000,
  pair (i, i + 256) of a head of 512 turns by θ^(−2i/512) for the first
  `partial_rotary_factor` × 256 = 64 pairs, and the others do not turn.
- A local layer sees the last 512 positions (`sliding_window`); a full
  layer sees them all.
- Queries and keys get an RMS norm with a weight, values one without;
  the attention is not scaled (scale 1).
- The last `num_kv_shared_layers` layers (18 of E4B's 42, 20 of E2B's 35)
  have no keys and values of their own: each uses those of the last
  earlier layer of its kind. Their cache is not kept and their `k_proj`
  and `v_proj` are not read.
- Per-layer inputs: a row of `embed_tokens_per_layer` for each token
  (×√256) plus a projection of the embedding, normed, both ×1/√2, go
  into every layer through `per_layer_input_gate` and
  `per_layer_projection`. The table (5.6 GB for E4B) stays in the file
  and its rows are read for each token.
- Every layer ends with its `layer_scalar`; the logits come from the
  embedding matrix (tied) and are soft-capped at 30. The embedding is
  scaled by √hidden rounded to bf16, as transformers does.

A prompt runs in blocks of up to 512 positions, each with a mask; one
token at a time needs none. The cache is `[kv heads, max_pos, head]` bf16
for each layer that has keys and values, written in place
(`slice_update`), so the speed does not depend on `--max-pos`.

**The tokenizer** is Hugging Face's `tokenizers` in a child process
(`tokenizer_helper.py`, a small binary protocol over pipes): the same
ids as transformers, for texts of any length. An answer is printed a
token at a time; a character whose bytes are split over several tokens
(a rare kanji or an emoji) is printed when its last byte comes.

## Memory and speed

E4B takes about 9 GB of the GPU's memory: 8.9 GB with 1,024 positions,
9.3 GB with 8,192. On an M5 Max it reads the model in about 5 seconds,
writes 34 tokens a second and reads a prompt of 790 tokens in about a
second. E2B has not been run here yet (it is not on the test Mac); the
bridge reads its `config.json` the same way.

## Tests

```bash
python3 examples/gemma4_mlx/tests/test_terminal.py   # no model: the line editor on a pseudo-terminal
python3 examples/gemma4_mlx/tests/test_bridge.py     # the library and the program with a model
python3 examples/gemma4_mlx/tests/compare_fast.py google/gemma-4-E4B-it /tmp/gemma4_fast
```

`test_bridge.py` uses `GEMMA4_MLX_BUILD` (default `/tmp/gemma4_mlx`) and
`GEMMA4_MLX_MODEL` (default `google/gemma-4-E4B-it`) and skips what it
cannot find. It checks that the turns are the ids of
`apply_chat_template`, that UTF-8 split over tokens comes out whole, a
fact from beyond the sliding window, a prompt in blocks against one token
at a time, the chat (English, Japanese, `/clear`), `--raw`, `--reply`, a
full conversation, the usage, Ctrl-C on a pseudo-terminal, and the
greedy token after each of 790 positions against `reference_mlx.py`
(98.9% the same; the others are near ties).

`compare_fast.py` compares the greedy token after each position of the
same prompt with `gemma4_fast --bf16 --trace`, the CPU engine
(`examples/gemma4_cpu/fast/build.sh`), which computes in f32 and agrees
with transformers. E4B-it: 783 of 790 the same (99.1%), every other one a
near tie. With the RoPE of the old bridge only 76% are the same, without
the sliding window 97%, both with large differences.

## From `mlx_bridge/` to here

This example was `mlx_bridge/` and `mlx_backend/` at the top of the
repository. Moving it here also fixed:

- the full layers turned the first 128 dimensions with θ^(−i/64) and
  pairs (i, i + 64), not Gemma 4's proportional RoPE;
- the local layers saw every position, not the last 512;
- the chat used Gemma 3's turns (`<start_of_turn>`), not Gemma 4's;
- the last token of the prompt was run twice;
- `/clear` read the model again and leaked the old one;
- a count passed as `int *` was read as 8 bytes;
- the tokenizer stopped at 256 tokens;
- the line reader dropped bytes of 128 and above (all of UTF-8 but
  ASCII);
- each token was decoded alone, so characters split over tokens came out
  broken;
- `build.sh` stopped everything after 300 seconds of CPU (`ulimit -t`).

The program now calls the bridge with `extern fn`. The compiler's
`__mlx_*` builtins stay for `examples/gemma4_cpu/legacy`, whose
`gemma4_e2b.al` and `gemma_cpu.cpp` (the same functions on the CPU) use
them. `examples/gemma_mlx_runtime.py` is an older runner of the weights
that `examples/gemma_convert.py` writes.
