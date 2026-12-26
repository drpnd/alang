# gemma4_mlx: Gemma 4 E2B and E4B on Apple's GPU, from alang

(The library's own engine now runs on the GPU too: `gemma4_fast
--backend mlx` and `llm --backend mlx`, with the forward pass in alang on
`lib/mlx.al`, for every Gemma 4 model without experts and for Llama,
Mistral and Qwen; see [`gemma4_fast`](../cpu/README.md#on-apples-gpu).
This program, with its forward pass in C++, came before it.)

`gemma4_mlx` runs Gemma 4 on the GPU of an Apple silicon Mac through
[MLX](https://github.com/ml-explore/mlx). It is a program of the LLM
library [`lib/llm`](../../../../lib/llm/README.md), as
[`gemma4_fast`](../cpu/README.md), the CPU engine written in
alang, is: the two differ only in their backend, the forward pass. So
it takes the same command line and does the same things: the tokens
after a prompt (`--tokens`, `--prompt`, `--trace`), the chat (`--chat`,
`--system`, `--reply`), the server for OpenAI's API (`--serve`,
`--host`, `--port`, `--allow`, `--deny`, sampling), the tokenizer
(`--encode`, `--decode`). One can take the place of the other. Its
backend is a small C++ library (the "bridge"), which reads the weights,
runs the forward pass and holds the cache of keys and values;
everything else is the library's alang.

| File | What |
|---|---|
| `gemma4_mlx.al` | the program: the library's backend (`be_start`, `be_forward`) on the bridge (`extern fn`), with Gemma 4's turns |
| `dfvm_shims.s` | the four calls from alang to C: the arguments of the DFVM's stack into the registers of C's |
| `mlx_bridge.h` | the C interface of the bridge (`gm_*`: every argument and result an `int64_t` or a pointer, as alang passes them) |
| `mlx_bridge.cpp` | the model: reading `model.safetensors` and `config.json`, the forward pass on MLX, the cache; for Python also a tokenizer and a chat's turns |
| `build.sh` | builds the program and the library |
| `bridge.py` | the library from Python (ctypes) |
| `chat.py` | a small chat in Python over the library |
| `tokenizer_helper.py` | the library's tokenizer (Hugging Face's `tokenizers`), a child process; the program has gemma4_fast's own |
| `reference_mlx.py` | the forward pass in plain Python and MLX: every product in f32, no cache; the tests compare the bridge with it |
| `tests/` | `test_bridge.py` (the library and the program with a model), `compare_fast.py` (the program against `gemma4_fast`, token by token) |

## What it needs

- A Mac with Apple silicon and the Xcode command line tools (`clang++`).
- MLX's C++ library, which the bridge is built with: `bash
  tools/mlx/install.sh` builds it from its source into `~/.alang/mlx`
  (or `brew install mlx`, `sudo port install mlx`, `MLX_PREFIX`; as
  `tools/mlx/build.sh` finds it). The program itself needs no Python.
- For `chat.py`, the tests and `reference_mlx.py`: Python 3 with
  `tokenizers`, `numpy` and `huggingface_hub`, and `mlx` for
  `reference_mlx.py`; `test_bridge.py` checks the turn format with
  `transformers` when it is there.
- A model: `google/gemma-4-E4B-it` or `google/gemma-4-E2B-it` for a chat,
  for example `hf download google/gemma-4-E4B-it`. As for gemma4_fast,
  MODEL can be the `model.safetensors`; gemma4_mlx also takes its folder
  or its Hugging Face id, found in the local cache (`HF_HUB_CACHE`,
  `HF_HOME/hub` or `~/.cache/huggingface/hub`; nothing is downloaded).
  `config.json` and `tokenizer.json` come from the same folder.

## Build

```bash
bash examples/llm/gemma4/mlx/build.sh
```

It writes `/tmp/gemma4_mlx/gemma4_mlx` and
`/tmp/gemma4_mlx/libgemma4_mlx.dylib` (another folder: `build.sh OUT`).
It compiles `gemma4_mlx.al` and the library with the self-hosting
compiler and the DFVM assembler (`--object`; they are built with the
seed as for gemma4_fast, or named by `ALANG_COMPILER` and
`DFVM_AS`), and `clang++` links the object with the bridge and libmlx. `PYTHON` chooses
the Python whose `mlx` is used (default `python3`); the library's
tokenizer runs `tokenizer_helper.py` from this folder with it
(`GEMMA4_MLX_PYTHON` and `GEMMA4_MLX_HELPER` name others at run time).

## Run

As gemma4_fast (its [README](../cpu/README.md) and the top
of `lib/llm/main.al` have every option):

```bash
/tmp/gemma4_mlx/gemma4_mlx google/gemma-4-E4B-it --chat
/tmp/gemma4_mlx/gemma4_mlx google/gemma-4-E4B-it --serve --port 8080
/tmp/gemma4_mlx/gemma4_mlx google/gemma-4-E4B-it --tokens 32 --trace
```

What differs:

- The weights stay bf16 on the GPU, so `--bf16`, `--alang-kernels`,
  `--workers`, `--block-kib` and `--shared` change nothing (the model's
  `config.json` says which layers share keys and values).
- A prompt runs in blocks of 512 tokens unless `--batch` says otherwise
  (gemma4_fast: 32); the GPU reads a block of 512 about as fast as one
  of 32.
- The first line of the standard error says `on the GPU` and how much of
  the GPU's memory the weights take; the messages begin with
  `gemma4_mlx:`.

`python3 examples/llm/gemma4/mlx/chat.py [MODEL]` is a small chat in Python
over the library (default model `google/gemma-4-E4B-it`, the library of
`GEMMA4_MLX_LIB` or `/tmp/gemma4_mlx`; `--system`, `--reply`,
`--max-pos`, `--lib`).

`python3 examples/llm/gemma4/mlx/reference_mlx.py [MODEL] --prompt TEXT --tokens N`
prints the greedy continuation of `<bos>TEXT` by the reference.

## How it works

**One library, two backends.** The library (`lib/llm`) calls
`be_forward(toks, pos, lf)` for a block of tokens: it fills the cache of
keys and values for the positions of the block, the greedy token after
each token from `lf` on (`g_bout`, and its logit in `g_btop` for
`--trace`) and the logits after the last one (`g_logits`, which the
sampling of `--serve` uses). `gemma4_mlx.al` reads the model with the
bridge in `be_start` and runs each block with `gm_forward_rows`;
the library's CPU engine (`lib/llm/engine.al`) does both on the CPU. The tokenizer, the turns, the
chat, the server and the sampling are the same code.

**Calling C.** The compiler turns a call of a function it does not have
(an `extern fn`) into `call @NAME`, and `dfvm-as --object` leaves
`_dfvm.NAME` to the linker. The DFVM passes the arguments on the stack,
16 bytes each, the last at `sp`, and wants the result in `x0`;
`dfvm_shims.s` loads them into `x0`, `x1`, ... and jumps to the C
function, which keeps the registers the DFVM keeps (`x19`, `x20`, `x29`)
as any C function does.

**A token alone.** The GPU multiplies a block of one token in another
order than a longer block, so a token's logits differ a little with the
block it is in (the CPU gives every token the same bits either way).
When only the last token's logits are wanted (a prompt, a message),
`be_forward` runs that token alone after the others: an answer is the
same whether the server's cache had the start of its prompt or not, and
the same seed gives the same answer.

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

A block runs with a mask; one token needs none. The cache is
`[kv heads, max_pos, head]` bf16 for each layer that has keys and values,
written in place (`slice_update`), so the speed does not depend on
`--max-pos`.

## Memory and speed

E4B takes about 9 GB of the GPU's memory: 8.9 GB with 1,024 positions
(the default), 9.3 GB with 8,192. E4B-it on an M5 Max:

| | ready | a prompt of 790 tokens | then each token |
|---|---|---|---|
| gemma4_mlx (bf16 on the GPU) | 0.5 to 1.5 s | 0.3 s | 29 ms (34 a second) |
| gemma4_fast (8-bit weights) | | 5.8 s | 22 ms (46 a second) |
| gemma4_fast `--bf16` | | | 40 ms (25 a second) |

The GPU reads a prompt about 19 times as fast; one token at a time it
reads twice the bytes of gemma4_fast's 8-bit weights, so the CPU is
faster there. E2B has not been run here yet (it is not on the test Mac);
the bridge reads its `config.json` the same way.

## Tests

```bash
python3 examples/llm/gemma4/mlx/tests/test_bridge.py
python3 examples/llm/gemma4/mlx/tests/compare_fast.py google/gemma-4-E4B-it /tmp/gemma4_fast
python3 lib/llm/tests/serve_check.py /tmp/gemma4_mlx/gemma4_mlx MODEL.safetensors
```

`test_bridge.py` uses `GEMMA4_MLX_BUILD` (default `/tmp/gemma4_mlx`) and
`GEMMA4_MLX_MODEL` (default `google/gemma-4-E4B-it`) and skips what it
cannot find. For the library it checks that the turns are the ids of
`apply_chat_template`, that UTF-8 split over tokens comes out whole, a
fact from beyond the sliding window, a prompt in blocks against one token
at a time, and the greedy token after each of 790 positions against
`reference_mlx.py` (98.9% the same; the others are near ties). For the
program: the usage, `--tokens` and `--trace` (MODEL as an id, a folder
and a file), a chat in English and Japanese with `/clear`, that the
tokens of a chat are those of the chat template, `--encode` and
`--decode` against `tokenizers`, and an answer of `--serve`.

`compare_fast.py` runs both programs on the same prompt of 790 tokens
(longer than the sliding window) with `--bf16 --trace` and compares the
greedy token after each position. gemma4_fast computes in f32 and agrees
with transformers. E4B-it: 783 of 790 the same (99.1%), every other one a
near tie. With the RoPE of the old bridge only 76% are the same, without
the sliding window 97%, both with large differences.

`serve_check.py`, the library's check of a program's server with
OpenAI's client (streams, stop strings, seeds, errors, IPv6, access
lists), passes with gemma4_mlx as with gemma4_fast. A chat of `--chat` gives the same answers and
runs the same tokens as `gemma4_fast --bf16 --chat`.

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

Then the program, a chat of its own (an older `gemma4_mlx.al`, built by
the C bootstrap, with a line editor in `terminal.cpp`), became
`gemma4_fast` with the forward pass on the GPU, so that the two take the
same command line, and then a program of the LLM library
(`lib/llm`) with the bridge as its backend. The `__mlx_*` builtins of the C bootstrap were for
`examples/gemma4_cpu/legacy`, whose `gemma4_e2b.al` and `gemma_cpu.cpp`
(the same functions on the CPU) used them; all three are at the tag
`c-bootstrap`.
`examples/llm/gemma4/plain/gemma_mlx_runtime.py` is an older runner of
the weights that `gemma_convert.py` of the same folder writes.
