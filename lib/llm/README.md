# llm: a library for LLM inference in alang

Everything a program that runs a language model needs: reading the
model's `config.json` and safetensors files (or llama.cpp's GGUF file,
with weights in blocks of 4 to 8 bits), the forward pass on every
core of the CPU for the families of models below, or on Apple's GPU
through MLX (`--backend mlx`, the families without experts and latent
attention), or on an NVIDIA GPU through CUDA (`--backend cuda`, the
families without experts, latent or linear attention, and GGUF files),
the tokenizer of `tokenizer.json`, a chat in the model's
turns, an HTTP server with OpenAI's chat completions and sampling, and
the program's command line.

| Program | What |
|---|---|
| [`llm`](../../examples/llm/README.md) | every family below, with the turns of the model whose tokenizer it reads (`examples/llm/llm.al`: three imports and a name); on the CPU, on Apple's GPU with `--backend mlx`, or on an NVIDIA GPU with `--backend cuda` |
| [`gemma4_fast`](../../examples/llm/gemma4/cpu/README.md) | the same engines with Gemma 4's turns only; also reads a Gemma 4 E2B or E4B file without its `config.json` |
| [`gemma4_mlx`](../../examples/llm/gemma4/mlx/README.md) | Gemma 4 E2B and E4B on Apple's GPU, through a C++ library on MLX with the whole forward pass in C++: another backend under the same command line, from before the engine had the GPU |

## The models

The engine reads the model as Hugging Face has it: a folder with
`config.json`, `model.safetensors` or `model-00001-of-000NN.safetensors`
(or `model.safetensors-00001-of-000NN.safetensors`, as Qwen 3.5 names
its parts), and `tokenizer.json`. `model_type` of `config.json` says
which family it is.

| Family | `model_type` | Models | What the engine has for it |
|---|---|---|---|
| Gemma 4 | `gemma4`, `gemma4_unified` | E2B, E4B, 12B, 26B-A4B, 31B | local and global layers, heads of two sizes, norms of the heads, the global layers' partial rotation, shared keys and values and per-layer inputs (E2B, E4B), k = v and the global layers' own key heads (12B, 26B, 31B), experts beside the MLP (26B-A4B), the soft cap of the logits |
| GLM-5 | `glm_moe_dsa` | GLM-5, 5.2, 5.3 | latent attention, the index of sparse attention with layers that share its choice, experts by a sigmoid router with a shared expert, fp8 weights with the scales of their blocks, experts as tensors of their own, 141 files |
| DeepSeek | `deepseek_v3`, `deepseek_v32` | V3, V3.2 | as GLM-5: without the index (V3), with one in every layer (V3.2), experts in groups |
| GLM-4.5 | `glm4_moe` | GLM-4.5, 4.6, 4.7 | attention per head with half of a head rotated, norms of the heads, the experts of GLM-5 |
| Llama | `llama` | Llama 2 and 3, SmolLM2, others in its form | the plain decoder; the rotation of Llama 3.1 (`rope_type` `llama3`); an output layer of its own or the embeddings |
| Mistral | `mistral` | Mistral 7B and its like | the plain decoder with a window in every layer |
| Qwen | `qwen2`, `qwen3` | Qwen 2, 2.5, 3 | biases (Qwen 2), norms of the heads (Qwen 3), a window from a layer on |
| Qwen 3.5 | `qwen3_5` | Qwen 3.5 0.8B, 2B, 4B, 9B, 27B | linear attention (Gated DeltaNet) in three layers of four: a state of a fixed size for each head in place of the keys and values of the positions; attention in every fourth layer with a gate on each head's output, norms of the heads and a quarter of a head turned; norms that multiply by 1 + their weights; an output layer of its own or the embeddings |
| Muse Glimmer | `muse_glimmer` | Muse Glimmer 30B, 1.5 30B | embeddings with a norm; a gate of its own on every head's attention (a matrix beside q); norms of the heads without weights, the queries times a factor; three layers of four with a window of 2048 and the rotation, the fourth seeing everything and turning nothing; norms behind both parts with an eps of their own; the logits times a factor before their soft cap |

## GGUF files

A GGUF file of llama.cpp is a model too (`gguf.al`): its settings, its
tokenizer and its tensors in one file, the matrices often in blocks of 4
to 8 bits with the scales they need. The families of
`general.architecture` that the engine reads are `gemma4` (Gemma 4 E2B,
E4B, 12B, 31B) and `muse-glimmer`. Every tensor gets the name of the
checkpoint of Hugging Face it was made from, with its shape, and the
settings are written as `config.json` has them, so the family's file
reads a GGUF file as it reads the checkpoint; what llama.cpp changed it
says (`"gguf_file": true`): Muse Glimmer's norms there are the numbers
they multiply by, its q and k matrices have their rows pair by pair for
llama.cpp's rotation of neighbours, which the engine turns so too
(`ROPE_PAIRS`), and q_norm and k_norm hold its factor of the queries.

| Type of a matrix | How the engine computes with it |
|---|---|
| Q4_K, Q6_K (blocks of 256) | where they lie in the file, never copied: the vector becomes 8-bit in blocks of 256 (q8k), and `__vec_matvec_q4k`, `__vec_matvec_q6k` (builtins 123, 124) multiply them |
| Q4_0 (blocks of 32) | the same with a q8 vector, `__vec_matvec_q4_0` (125) |
| Q8_0 | an 8-bit copy as for other weights, without a rounding (a block of 32 has a scale and a byte a value there too) |
| f32, f16, bf16 | as from a safetensors file |

With `--bf16` every block becomes an f32 copy: the numbers of the file,
slow, and as much memory as the floats need. The embeddings are read a
row at a time as floats from the file, whatever their type.
`dfvm/ASSEMBLY.md`, "Blocks of GGUF files", defines the blocks and the
products to the bit; NEON, SSE2 and AVX2 give the same bits.

A model file comes from somewhere else, so the reader believes none of
its numbers: a count, a length or the place of a tensor that does not
fit the file ends the program with a message that says what is wrong,
for a GGUF file and for the `data_offsets` of a safetensors file alike
(`lib/tests/run.sh gguf` gives it hundreds of damaged files).

The tokenizer is the `tokenizer.json` beside the file, or `--tokenizer
FILE`, or else the one in the file's settings (`tokenizer.ggml.*`): the
library writes it as a `tokenizer.json` (`gguf_tokenizer`), byte-level
with the expression that `tokenizer.ggml.pre` names (`inkling2`,
`gpt-4o` and `llama4`: GPT-4o's; `llama-bpe`: Llama 3's; `qwen2`:
Qwen's) or Gemma's with bytes; `--encode` and `--decode` take a GGUF
file for `--tokenizer` too.

Muse Glimmer 1.5 30B from Meta's Q4_K file (15.7 GB, every matrix
Q4_K), on a Linux machine with 32 GiB and 2 cores (AMD EPYC, Zen 3):

| | |
|---|---|
| ready | 0.05 s (the file is mapped; the system has it in memory after a first read) |
| a token | 618 ms (1.6 tokens a second): 15.7 GB a token at about the speed of the memory |
| the prompt | 560 ms a token (each matrix once for every token of a block) |
| the chat | the tokenizer of the file, its turns: "Name three primary colors." with `--think off`: "Red, blue, and yellow." |

Google's QAT file of Gemma 4 E4B-it (Q4_0, its embeddings Q6_K, 5.2
GB) there: 8.0 tokens a second; from its bf16 file, with 8-bit copies,
5.3.

Only the text model is run: the parts of a model for images and sound
(Gemma 4's vision and audio towers, Qwen 3.5's and Muse Glimmer's models
of images) are left in the file. Not there: GLM-5.3-Flash (`glm5_next`: linear attention of
another kind and several residual streams), Qwen 3.5's models with
experts (`qwen3_5_moe`: 35B-A3B and larger), rotations of the kind
`yarn`, the layer of GLM-5, DeepSeek and Qwen 3.5 that predicts a second
token, tools in the turns.

**How it is checked.** None of the large models fits the machine this
was written on, so the engine is checked on tiny models of the same
shapes against Hugging Face's transformers: `tests/hf_model.py` makes a
model of a family with random weights (hidden size 64, 4 to 10 layers,
every feature of the family switched on), writes it as the checkpoints
are written, and says what transformers computes with it. With `--bf16`
the engine gives the same tokens and the same logits to 2e-5 at every
position, for all 20 shapes, also from files in parts, f32, f16 and fp8
files, and from GGUF files that `tests/gguf_model.py` writes as
llama.cpp writes them (Muse Glimmer and Gemma 4 with matrices of f32,
f16, bf16, Q8_0, Q4_0, Q4_K, Q6_K and Q4_K_M's mix; the blocks it writes
decode to the numbers of llama.cpp's gguf-py, bit for bit). The names and shapes of the tensors, the settings and the
tokenizers of the real checkpoints (Gemma 4 12B, 26B-A4B and 31B, GLM-5.3,
Qwen 3.5 9B and 27B) were read from their headers and `config.json` on
Hugging Face. Gemma 4 E2B and E4B ran as real models with the engine
before it was made general, and it still gives the bytes of that engine
on the mock models. Qwen 3.5 4B ran as a real model: a prompt of 70
tokens and 20 after it give the tokens of transformers (which computed
in f32 with the bf16 weights) on both engines, and with `--bf16` on the
CPU the same next token at all 90 positions, the largest logit of each
within 5e-6 of transformers' and every logit of the last within 2e-6.
Muse Glimmer 1.5 30B ran from Meta's Q4_K GGUF file (its layout read
from the file and from llama.cpp's converter: the rows of q and k, the
norms, q_norm and k_norm; a row of its q matrix there is the row of the
bf16 checkpoint to the rounding of 4 bits) and answers in its turns, and
so did Gemma 4 E4B-it from Google's Q4_0 file. A real model of the other
families has not been run yet.

## Files

| File | What |
|---|---|
| `llm.al` | the library: imports the files of the next block |
| `backend.al` | what a backend defines (`be_*`), and the globals it fills |
| `main.al` | `main`: the options, the token mode (`--tokens`, `--prompt`, `--trace`, `--logits`), and the other modes below |
| `chat.al` | `--chat`: a conversation, the answer as it comes; a message typed on the terminal with the keys of a shell and several lines if wanted (`lib/lineedit.al`), or one per line of the standard input; Ctrl-C stops an answer; the tokens of a turn (`tt_add`, `seg_*`); `--encode`, `--decode` |
| `serve.al` | `--serve`: OpenAI's chat completions over HTTP/1.1 on `lib/http.al`, `lib/json.al` and `lib/net.al`, with sampling (`temperature`, `top_p`, `top_k`, `seed`) and stop strings; the server is a graph, `srv_graph`: listeners, `spawn srv_conn` for every connection, the model |
| `tokenizer.al`, `bytelevel.al`, `unicode.al` | a `tokenizer.json` of Hugging Face's tokenizers with a BPE model: with byte fallback (Gemma), or byte-level with the text split by a regular expression (GLM, Qwen, Llama 3, GPT-2): the same ids as the `tokenizers` library; tokens written as UTF-8 text |
| `safetensors.al` | `st_open` maps a model's file or all its parts and reads the headers; tensors by name (a hash), of the types bf16, f32, f16, fp8 and f64, and the blocks of GGUF files (Q4_0, Q8_0, Q4_K, Q6_K) as floats. A model of the store (`lib/store.al`): `st_open_store` maps every tensor where the store has it, and `st_file` gives the file of an entry beside the model |
| `gguf.al` | a GGUF file (`st_open` takes one): its settings, its tensors under the names of Hugging Face's checkpoints, its settings as `config.json` (`gguf_config`), its tokenizer as `tokenizer.json` (`gguf_tokenizer`) |
| `vec.al` | vectors of f32 as slices (each step a vector kernel of the DFVM), `exp64` and `sincos` |
| `text.al` | printing, `fail`, texts as slices, numbers in text, arguments |
| | **the backends** |
| `cpu.al` | the CPU engine as the backend |
| `cpu_mlx.al` | the CPU engine and the GPUs', one chosen by `--backend cpu`, `mlx` or `cuda` |
| `build.sh` | builds a program of the library: with MLX linked in on a Mac that has it (`tools/mlx/build.sh`), else with `dfvm-as --exec --host-stubs` |
| | **the CPU engine** (`cpu_engine.al` imports these) |
| `engine.al` | `model_read` reads the model and picks its family (for both engines); `cpu_start` and `cpu_forward`, the backend's start and a block of tokens; the engine's options |
| `model.al` | the tables the engine computes from: a layer as an attention and a feed-forward part of a kind each, rotations |
| `team.al` | the matrices of a model (8-bit, bf16 or f32) and the team of workers that multiplies them |
| `attn.al` | norms, rotations, attention with keys and values per head (and a gate on each head's output) |
| `mla.al` | latent attention and the index of sparse attention |
| `linear.al` | linear attention (Gated DeltaNet, Qwen 3.5): the states of its heads, the convolution over the last positions |
| `states.al` | where a block may start again when the model has layers of linear attention, or layers with a window whose caches keep only their last positions (for both engines) |
| `cache.al` | the caches of keys and values (for both engines): bf16 or f32 (`--cache`), every position of a layer that sees them all, the window and as much again of a layer with a window; the CPU's copies of the windows for `states.al` |
| `ffn.al` | the MLP, experts of two kinds, Gemma 4's per-layer inputs |
| `gemma4.al`, `glm5.al`, `decoder.al`, `glimmer.al` | the families: the tables from `config.json` and the tensors |
| `config.al` | `config.json` through `lib/json.al` |
| `kernels.al` | three kernel functions the engine adds to `lib/kernels.al` (`kdelta`: a token through the state of a head of linear attention) |
| | **the engine on Apple's GPU** |
| `mlx_engine.al` | the layers of `model.al` with the arrays of `lib/mlx.al`: the weights onto the GPU (8-bit, or the file's), the caches, a block of tokens (`mlxe_start`, `mlxe_forward`) |
| | **the engine on NVIDIA's GPUs** |
| `cuda_engine.al` | the layers of `model.al` with kernels of its own on the GPU (`lib/cuda.al`): the weights onto the GPU (8-bit as the CPU engine makes them, the blocks of GGUF files, or the file's), the caches and their windows, a block of tokens (`cudae_start`, `cudae_forward`); `ALANG_CUDA_PROFILE=N` times every kernel, `ALANG_CUDA_SPAN=1` each forward pass |
| `cuda_kernels.cu` | the kernels in CUDA C: the products of q8, Q4_K, Q6_K, Q4_0 and bf16 matrices (the 8-bit ones in the CPU's order, to the bit), norms that make the next product's 8-bit vector, the heads, the attention in pieces of 64 positions, the MLP, the logits |
| `cuda_kernels.al`, `cuda_embed.sh` | the kernels as the text of PTX, which the driver compiles for its GPU; `cuda_embed.sh` writes it with `nvcc` after every change of `cuda_kernels.cu` |
| | **templates** |
| `turns.al` | the template for every family: the turns whose special tokens the tokenizer has |
| `turns_gemma4.al`, `turns_glm.al`, `turns_chatml.al`, `turns_muse.al` | the turns of Gemma 4, of GLM, of ChatML (Qwen) and Llama 3, of Muse Glimmer |
| `gemma4_turns.al` | the template of a program for Gemma 4 alone |
| | **tests** |
| `tests/run.sh` | everything below, with one line of result each |
| `tests/hf_model.py`, `hf_compare.py` | a tiny model of a family and the reference of transformers; the comparison (of both engines) |
| `tests/gguf_model.py` | a tiny model as a GGUF file, as llama.cpp writes them (`hf_model.py --gguf TYPE`), and a tokenizer alone as one |
| `tests/tokenizer_check.py`, `chat_check.py` | the byte-level tokenizer and the turns against the `tokenizers` library |
| `tests/unicode_tables.py` | writes `unicode.al` |
| `tests/serve_check.py` | the server of a program with a real model, checked with OpenAI's Python client (`--backend mlx` behind the port: on the GPU) |
| `tests/cuda_check.al` | the kernels of `cuda_kernels.cu` against the CPU's kernels of the DFVM assembler, bit for bit (`run.sh --cuda`, `examples/cuda/tests/run.sh`) |

## A program

```
import "lib/llm/llm.al"
import "lib/llm/cpu_mlx.al"
import "lib/llm/turns.al"

fn be_name() (r: string) {
    mut r = "my_llm"
}
```

That is `examples/llm/llm.al`: the library, its three engines (the
CPU's, Apple's GPU's for `--backend mlx`, and NVIDIA's GPU's for
`--backend cuda`), the template for every family, and
the program's name for its messages. The self-hosting compiler builds it
from the top of the repository, where the paths of the imports start;
`lib/llm/build.sh PROGRAM.al OUT` (`examples/llm/build.sh`) links MLX
into it on a Mac that has MLX (`bash tools/mlx/install.sh`, once, with
no Python; `tools/mlx/build.sh`:
`dfvm-as --object --libc` and `clang++`), and elsewhere, or with
`ALANG_MLX=0`, makes it an executable with `dfvm-as --exec
--host-stubs`, which has the CPU engine alone (`--backend mlx` there
ends with "this host has no function amx_gpu"). The engine of CUDA
needs nothing linked in: such a program built anywhere (from a Mac too,
`dfvm-as --exec --target=linux`) runs `--backend cuda` on Linux where
NVIDIA's driver and the relay of `lib/cuda.al` are (`bash
tools/cuda/build.sh`, once, with `cc`; no CUDA toolkit). `lib/llm/cpu.al`
in place of `cpu_mlx.al` is the CPU engine alone, built by `dfvm-as
--exec` anywhere.

A program with another backend (a remote machine, another library)
imports `llm.al` and a template and defines the backend's functions
itself:

```
import "lib/llm/llm.al"
import "lib/llm/turns.al"

fn be_name() (r: string) {
    mut r = "my_engine"
}

fn be_option(a: i64, v: i64) (r: i64) {
    mut r = 0               // no options of its own
}

fn be_usage() (r: string) {
    mut r = ""
}

fn be_start(model: i64, lrows: i64, t0: i64) (r: i64) {
    // read the model; set g_vocab; make g_logits, g_bout, g_btop, g_one
    mut r = model
}

fn be_forward(toks: [i64], pos: i64, lf: i64) (r: i64) {
    // run toks at pos ..; fill g_bout, g_btop (from lf) and g_logits
    mut r = g_bout[toks.len - 1]
}
```

One that calls C (`extern fn`) is made an object file by `dfvm-as
--object` and linked with its library (`examples/llm/gemma4/mlx/build.sh`,
which also has the shims that pass the DFVM's arguments to C).

## The backend

`backend.al` has the contract in full.

| | |
|---|---|
| `be_name()` | the program's name, for its messages (`llm: cannot map the file`) |
| `be_option(a, v)` | an option of the backend: 1 for a flag, 2 when it takes the next argument `v`, 0 when it is none of its own (then the template's and the server's options are tried) |
| `be_usage()` | its options for the usage message |
| `be_start(model, lrows, t0)` | read the model, say so on the standard error, set `g_vocab` and make the buffers; returns the path of the model's file, next to which `tokenizer.json` and `generation_config.json` are |
| `be_forward(toks, pos, lf)` | run a block of tokens (at most `g_bmax`, `--batch`) at positions `pos ..`: the cache of keys and values keeps them; `g_bout[b]` is the greedy token after token `b` and `g_btop[b]` its logit times 10^6 for `b` from `lf`, `g_logits` the logits after the last token; returns the token after the last |

The cache has room for `g_max_pos` positions (`--max-pos`; a layer with
a window, the window and as much again: `cache.al`). A block may start
at any position up to the end of the last one: from there on the
positions are written again (`/clear`, and the server when the next
request shares only the start of the last). `g_bmax` is 32 unless
`--batch` says otherwise (`g_bmax_set`); a backend may choose another in
`be_start` (the GPU's: 512).

The token mode and `--trace` print `g_bout` and `g_btop`; the chat
takes the greedy token; the server samples from `g_logits`.

## The CPU engine

`engine.al` describes it. In short:

- **A family fills tables, the engine computes from them.** A layer is an
  attention part (keys and values per head, or latent attention) and a
  feed-forward part (an MLP, Gemma 4's experts beside an MLP, or experts
  with a shared one), with the norms around them; `gemma4.al`, `glm5.al`
  and `decoder.al` fill the tables from `config.json` and check every
  tensor's shape against them. A new family in the form of one of these
  is a file like `decoder.al`.
- **Blocks of GGUF files.** Q4_K, Q6_K and Q4_0 matrices stay where they
  lie in the file and are multiplied as they are ("GGUF files" above).
- **8-bit weights.** At the start every matrix that multiplies a vector
  becomes 8-bit (a scale for every 32 weights and a signed byte per
  weight) in memory of the program's own: half the bytes of bf16 to read
  per token. The matrices of experts are made 8-bit when a token first
  takes them, so a model with hundreds of experts a layer copies only
  those it uses. A router is never 8-bit, so its choice of experts is
  the model's. `--bf16` computes with the weights of the file instead
  (bf16 and f32 where they lie; f16 and fp8 as f32 copies): the numbers
  of the model, slower.
- **Every core.** Each matrix times a vector is a task of blocks of
  rows; a team of workers takes blocks from a counter (`team.al`). The
  prompt runs in blocks of up to 32 tokens, each matrix once for the
  block; every token still gets the bits it gets alone.
- **Latent attention** keeps one small vector a position and layer
  (GLM-5.3: 576 floats, whatever the number of heads) and multiplies the
  query by the key matrix turned over, instead of a key per head and
  position (`mla.al`).
- **Linear attention** (Qwen 3.5, `linear.al`) keeps for each value head
  a matrix of 128 x 128 numbers, whatever the number of positions: a
  token fades it, writes its value along its key and reads it along its
  query (the gated delta rule, one kernel function for a head and a
  token, `kdelta`); a task has a row for each head, which takes the
  tokens of the block one after the other. Qwen 3.5 4B keeps 2.1 MiB of
  states in each of its 24 such layers, and the keys and values of its 8
  layers of attention (8 KiB a position in each).
- **Going back.** A block may start at any position up to the end of the
  last one (backend.al). A layer of linear attention has only the state
  after the last position, so the engine keeps the tokens it ran and the
  states at a few positions (4 slots: where a prompt began, where an
  answer began, the start of the last block of a prompt), and a block
  that starts before the end goes back to the latest of them at or
  before its position and runs the tokens from there again
  (`states.al`). The server's next request, which shares the start of
  the last, finds one near where they part; the chat goes on at the
  end and never goes back but for `/clear`. A layer with a window goes
  back the same way when the positions its window needs have moved out
  of its cache (below).
- **The caches of keys and values** (`cache.al`) are bf16: two bytes a
  number, as a model of bf16 keeps them in transformers; the products
  with the query and the sum of the values are f32 (`attn.al`:
  `__vec_matvec_bf16_f32` over the rows of a head, then `kmix_bf16`).
  `--cache f32` keeps them as the block computed them, and then the
  engine gives the bits it gave before the caches had a type. A layer
  that sees every position has a row for each of the `--max-pos`
  positions; a layer with a window (Gemma 4's local layers, which see
  the last 512, Mistral's, Qwen's from `max_window_layers` on) has the
  rows of the window and as many again (or a block, when a block is
  longer). When a block would go past its last row, the 511 positions
  before the block move down to its first rows: the rows stay in the
  order of the positions, so a token reads its window as one piece. A
  slot of `states.al` keeps a copy of the 511 positions before it.

| Option | |
|---|---|
| `--bf16` | compute with the weights of the file as floats (no 8-bit copies; the blocks of a GGUF file as f32 copies) |
| `--workers W` | use W threads (default: one per processor, less two when there are 8 or more) |
| `--alang-kernels` | the matrix kernels written in alang (`lib/kernels.al`) in place of the assembler's: the same bits (the blocks of GGUF files have the assembler's alone) |
| `--block-kib K` | a worker takes K KiB of weights at a time |
| `--shared S` | Gemma 4 without `config.json`: the last S layers share keys and values |
| `--cache bf16` or `f32` | the type of the caches of keys and values (default bf16; both engines) |

**Memory.** The files are mapped, not read: the system brings in the
pages that are used. The 8-bit copies take about a byte for every weight
of a matrix that is used: Gemma 4 E2B 2.4 GiB and E4B 4.9 GiB (measured);
by the sizes of their matrices 12B about 12.5 GiB, 31B about 32 GiB,
26B-A4B up to 27 GiB as its experts come into use. GLM-5.3 is 755 GB of
files; its layers without the experts are about 18 GiB as 8-bit copies,
and every expert a token takes adds 41 MiB once. The cache of a conversation is `--max-pos`
positions of the keys and values of every layer that sees them all, in
bf16, and 1,024 positions of a layer with a window of 512 (for latent
attention 576 floats a position and layer). Gemma 4 E4B: 16 KiB a
position (its 4 global layers that have keys and values of their own,
2 heads of 512), 2 GiB for 128K positions, and 40 MiB for the 20 local
layers whatever the length; with f32 caches for every position, as
before, it was 112 KiB a position, 14 GiB for 128K.

## The engine on Apple's GPU

`--backend mlx` (a program of `cpu_mlx.al`) runs the model with
`lib/mlx.al` on a Mac with Apple silicon; `mlx_engine.al` describes it.
It reads the model with the CPU engine's `model_read`, so the families
fill the same tables, and runs every layer that has attention with keys
and values per head or linear attention, and an MLP: Gemma 4 E2B, E4B,
12B and 31B, Llama, Mistral, Qwen 2, 3 and 3.5. Experts and latent
attention (Gemma 4 26B-A4B, GLM-4.5, GLM-5, DeepSeek) are the CPU
engine's alone: a model with them is refused with a message that says
so.

- **The weights go onto the GPU at the start**, 8-bit by default
  (`mlx_quantize`: a scale and a bias, of the file's type, for every 64
  weights of a row; `--mlx-group 32` for every 32, `--mlx-bits 4` for 4
  bits), or as the file has them with `--bf16`. The vectors that multiply
  8-bit weights stay f32; with `--bf16` a vector becomes bf16 to multiply
  bf16 weights, as transformers computes a bf16 model. The embeddings and
  Gemma's per-layer inputs stay in the file: the rows of a block's tokens
  are read there, as on the CPU. The two small matrices of linear
  attention that give a token's beta and fade stay as the file has them.
- **Linear attention** is a kernel of Metal of its own (`mx_delta`, run
  through `lib/mlx.al`'s `MlxKernel`): 32 threads for each row of each
  head's state, which they keep in registers while they take the tokens
  of the block one after the other. Its states are f32 arrays; a slot of
  `states.al` keeps the arrays themselves (MLX never changes an array),
  so going back costs nothing until the states move on.
- **A block is one computation of the GPU.** Each step (a product, a
  norm, a rotation, the attention, the update of the cache) is an
  operation of MLX; the block is computed when its tokens are read. The
  hidden states, norms, rotations and attention are f32; the caches of
  keys and values are bf16 with the rows of the CPU engine's
  (`cache.al`; a slot keeps their arrays), and the attention takes the
  queries as bf16 too, as transformers and MLX's own models attend in a
  model of bf16, and gives f32 again (`--cache f32`: all f32, the
  numbers of the engine before). A prompt runs in blocks of 512 tokens
  (with `--trace` of 32) unless `--batch` says otherwise; when only the
  last token's logits are wanted it runs alone after the others, so an
  answer depends little on how much of its prompt the server had in the
  cache (with `--cache f32` not at all on the tiny models of the tests;
  with bf16 a key near the middle of two bf16 numbers may round the
  other way when its position ran in another block).
- **Numbers.** The GPU sums a product in another order than the CPU, so
  its logits differ in the last digits, more with bf16 vectors. From f32
  files with `--bf16` it gives transformers' logits to 1e-5 on the tiny
  models of every family it runs (`tests/run.sh`). On Gemma 4 E4B-it,
  with a prompt of 790 tokens, `--bf16` on both engines gives the same
  next token at 783 positions; the 7 others are near ties (the two best
  logits within 0.07).

| Option | |
|---|---|
| `--backend mlx` | the engine on the GPU (`--backend cpu`, the default: the CPU engine) |
| `--bf16` | the weights of the file (bf16 products) |
| `--mlx-bits B` | B bits a weight in place of 8 (2 to 6) |
| `--mlx-group G` | a scale and a bias for every G weights: 32, 64 (default) or 128 |
| `--cache bf16` or `f32` | the type of the caches (default bf16) |

Gemma 4 E4B-it on an M5 Max (macOS 27, MLX 0.32.5), a prompt of 790
tokens and 128 tokens after it:

| | ready | the prompt | a token |
|---|---|---|---|
| CPU, 8-bit (16 workers) | 0.5 s | 4.9 s | 23.6 ms |
| CPU, `--bf16` | 0.04 s | 19.4 s | 46 ms |
| GPU, 8-bit | 1.1 to 2.5 s | 0.50 s | 19.8 ms |
| GPU, `--mlx-bits 4` | 1.1 s | 0.45 s | 13.2 ms |
| GPU, `--bf16` | 2.7 s | 1.2 s | 29 ms |

(ready: from a file the system has in memory; a first read of the 16 GB
file takes 15 s.) The GPU holds 4.7 GiB of 8-bit weights for E4B and the
caches; the CPU engine's 8-bit copies are 4.9 GiB of the program's
memory.

Qwen 3.5 4B on the same Mac, a prompt of 779 tokens and 128 after it
(three runs each, with no other model running but other work on the
machine, a load of 7 to 14):

| | the prompt | a token |
|---|---|---|
| CPU, 8-bit (16 workers) | 5.5 to 9.8 s | 22.1 to 22.9 ms |
| CPU, `--bf16` | 15.4 to 17.7 s | 40 to 44 ms |
| GPU, 8-bit | 0.78 to 0.93 s | 16.6 to 17.6 ms |
| GPU, `--mlx-bits 4` | 0.76 s | 11.1 ms |
| GPU, `--bf16` | 1.3 to 1.5 s | 25 ms |

Its 8-bit weights are 4.4 GiB with the output layer (the embeddings
themselves stay in the file), and the states of its 24 layers of linear
attention 50 MiB.

## The engine on NVIDIA's GPUs

`--backend cuda` (a program of `cpu_mlx.al`) runs the model on an NVIDIA
GPU with kernels of its own (`cuda_kernels.cu`) through `lib/cuda.al`;
`cuda_engine.al` describes it. The program needs nothing linked in: it
is the same executable of `dfvm-as --exec` as for the CPU (built on a
Mac too, `--target=linux`), and runs on Linux where NVIDIA's driver
and the relay of `lib/cuda.al` are (`bash tools/cuda/build.sh`, once,
with `cc`: no CUDA toolkit, to build or to run). It reads the model with
`model_read` and runs every layer with attention per head and an MLP:
Gemma 4 E2B, E4B, 12B and 31B, Llama, Mistral, Qwen 2 and 3, and Muse
Glimmer, from safetensors files or GGUF files. Experts, latent attention
and linear attention (Gemma 4 26B-A4B, GLM-4.5, GLM-5, DeepSeek, Qwen
3.5) are refused with a message that says so.

- **The weights go onto the GPU at the start.** By default bf16, f16 and
  f32 matrices become 8-bit there, the numbers of the CPU engine's q8
  copies to the bit (a kernel makes them from the file's values as
  `vec_bf16_to_q8` does); the Q4_K, Q6_K and Q4_0 blocks of a GGUF file
  stay blocks, and its Q8_0 blocks become the CPU's q8 copy of them. With
  `--bf16` the GPU keeps the values of the file (bf16 or f32; others as
  f32) and multiplies them with f32 vectors. The embeddings and Gemma's
  per-layer inputs stay in the file, as on the CPU.
- **Every product of 8-bit weights is the CPU's to the last bit.** The
  vector of a product is made q8 or q8k on the GPU, and the whole numbers
  of the blocks are summed and scaled in the order of the CPU's kernels
  (`vec_matvec_q8`, `vec_matvec_q4k`, `vec_matvec_q6k`,
  `vec_matvec_q4_0`); `tests/cuda_check.al` checks it on random numbers
  of many shapes. A block of 16 tokens or more multiplies q8, Q4_K and
  Q6_K matrices on the tensor cores: an instruction `mma` takes a block of
  32 values (16 for Q6_K's parts) of 16 tokens and 8 rows, whose whole
  numbers are exact, and the terms go into the sums in the CPU's order
  (for q8 class by class, as the CPU folds its 8 partial sums), so these
  products are the same bits too, 3 to 10 times as fast. The norms, exponentials and the attention's sums are
  the GPU's own, so the two engines' logits differ in their last digits.
- **A token's numbers do not depend on its block**, as on the CPU: every
  kernel computes a row of a token the same way whatever the block, the
  attention of a token and a head in pieces of 64 positions that begin
  at multiples of 64 and are joined in their order. A prompt runs in
  blocks of 512 tokens (`--batch` otherwise, `--trace` 32), and the
  server's answers do not depend on what it had in the cache.
- **Fewer launches.** The norm at the end of a part of a layer adds it to
  the hidden state, norms the next part's input and makes it the 8-bit
  vector of the next product, in one kernel (`k_post`); the attention,
  the MLP's activation and the per-layer gate make their output 8-bit
  too. A block's launches (about 900 a token for Gemma 4 E4B) go to the
  relay in one batch.
- **The caches** are bf16 (`--cache f32`: f32) with the rows of
  `cache.al`; a layer with a window keeps the window and as much again,
  and a slot of `states.al` keeps a copy of the windows on the GPU, so
  the server goes back as on the CPU.

On an RTX PRO 6000 (Blackwell Server Edition, 96 GB, driver 620.73),
a prompt of 790 tokens and 128 tokens after it, with the GPU to
itself:

| | ready | the prompt | a token | a token after 2 tokens |
|---|---|---|---|---|
| Gemma 4 E4B-it, 8-bit (4.9 GiB on the GPU) | 1.9 s | 0.21 s | 7.1 ms | 6.8 ms |
| Gemma 4 E4B-it, the CPU engine on its 48 cores | 0.25 s | 6.0 s | 42 ms | |
| Muse Glimmer 1.5 30B, Q4_K (13.9 GiB) | 2.6 s | 0.53 s | 15.7 ms | 14.4 ms |

(ready: from files in memory, `/tmp` there.) A token of Gemma 4 E4B
takes the GPU 6.2 ms, of which the products, at about 1.5 TB/s of the
1.6 its memory has, are some 3.5 ms; the relay launches its 760
kernels in 0.9 ms while the GPU runs them. A prompt of 30,000 tokens
(`--max-pos 32768`) takes 17 s, and a token after it 12 ms: the
attention of a long prompt is the work of the GPU's cores, not yet of
its tensor cores.

| Option or variable | |
|---|---|
| `--backend cuda` | the engine on the NVIDIA GPU |
| `--bf16` | the weights of the file (f32 products) |
| `--cache bf16` or `f32` | the type of the caches (default bf16) |
| `ALANG_CUDA_DEVICE` | the number of the GPU (default 0) |
| `ALANG_CUDA_PROFILE=N` | every kernel timed alone (the GPU waits after each), and the time of each kind after N forward passes |
| `ALANG_CUDA_SPAN=1` | the GPU's time of each forward pass, the program's and the relay's |

## Long contexts

Gemma 4 reads 128K positions (`max_position_embeddings`); give the room
with `--max-pos 131072`, and a long prompt of token numbers with
`--prompt @FILE`. Gemma 4 E4B-it on an M5 Max (36 GB, other work on the
machine), the same prompt of documentation as tokens, then 64 tokens:

| | positions | GPU memory | the prompt | a token |
|---|---|---|---|---|
| GPU, f32 caches of every position (before) | 32,768 | 8.3 GiB | 27.7 s | 29.6 ms |
| GPU, bf16 caches, windows of 512 + 512 | 32,768 | 5.3 GiB | 24.7 s | 24.6 ms |
| GPU, bf16 caches, windows of 512 + 512 | 131,000 | 6.8 GiB | 165 s | 40.2 ms |
| CPU, f32 caches of every position (before) | 8,192 | | 110 s | 46.6 ms |
| CPU, bf16 caches, windows of 512 + 512 | 8,192 | | 126 s | 43.0 ms |

(GPU memory: the weights, 4.7 GiB, and the caches, at the start.) At
32K positions the 64 tokens are those of the engine before, on both;
`--cache f32` gives its bytes. The prompt on the CPU is slow at these
lengths (13 to 15 ms a token at 8K: every token attends to all the
positions before it), and the times of a busy machine vary by 10 to 20%
from run to run.

## Tokenizers

`tk_load` reads a `tokenizer.json` with a BPE model of one of two kinds
and gives the ids of the `tokenizers` library:

| Kind | Whose | |
|---|---|---|
| with byte fallback | Gemma | spaces as `▁`, the whole text one word, characters that are no token as `<0xHH>` bytes |
| byte-level | GLM, Qwen, Llama 3, Muse Glimmer, GPT-2 and their like | the text split by the file's regular expression (cl100k's, Qwen's, Qwen 3.5's with the marks of Unicode in words, GPT-4o's with words by their capitals and the endings of English behind them, or GPT-2's, which `bytelevel.al` has as code), merges within a piece from its bytes, `ignore_merges` |

The tokens of `added_tokens` (`<bos>`, `<|user|>`, ...) are found by
their texts for the turns and are never made from a text that is
encoded: a message that contains `<|user|>` is text. Not there: Qwen's
normalizer (the text is taken as NFC already), the tokenizers of Llama 2
and Mistral (SentencePiece in the form of `tokenizer.json`) and of
DeepSeek (another expression): those models run from token numbers
(`--prompt`), without `--chat` and `--serve`.

## The template

A template writes the tokens of the turns into `g_tt` (`tt_add` for a
token, `seg_start`, `seg_byte`, `seg_text` and `seg_encode` for text):

| | |
|---|---|
| `tpl_ready()` | find its special tokens after `tk_load`; 0 when the tokenizer has none |
| `tpl_begin()` | the start of a conversation (`<bos>`) |
| `tpl_turn(role, t)` | a turn of `"system"`, `"user"` or `"assistant"` with the text `t` |
| `tpl_reply()` | the start of the model's answer |
| `tpl_close()` | the end of an answer, before the next turn (the token that ended it was not run) |
| `tpl_stop(tok)` | 1 when `tok` ends an answer |
| `tpl_prompt(p)` | the prompt of the token mode without `--prompt`; its length |
| `tpl_option(a, v)` | an option of the template, as `be_option` |

`turns.al` takes the turns whose special tokens the tokenizer has, or
those of `--template NAME`:

```
gemma4   <bos><|turn>system\n{system}<turn|>\n
         <|turn>user\n{message}<turn|>\n<|turn>model\n{answer}<turn|>\n...
muse     <|begin_of_text|><|start|>system<|message|>{the template's block, with {system}}<|eot|>
         <|start|>user<|message|>{message}<|eot|><|start|>assistant to=self<|message|>{thoughts}<|eom|>
         <|start|>assistant to=user<|message|>{answer}<|eot|>...
glm      [gMASK]<sop><|system|>Reasoning Effort: Max<|system|>{system}
         <|user|>{message}<|assistant|><think>{thoughts}</think>{answer}<|user|>...
llama3   <|begin_of_text|><|start_header_id|>system<|end_header_id|>\n\n{system}<|eot_id|>
         <|start_header_id|>user<|end_header_id|>\n\n{message}<|eot_id|>
         <|start_header_id|>assistant<|end_header_id|>\n\n{answer}<|eot_id|>...
chatml   <|im_start|>system\n{system}<|im_end|>\n<|im_start|>user\n{message}<|im_end|>\n
         <|im_start|>assistant\n{answer}<|im_end|>\n...
         Qwen 3.5: <|im_start|>assistant\n<think>\n{thoughts}</think>\n\n{answer}<|im_end|>\n
```

They are the chat templates of the models (GLM-5.3's and Gemma 4's as
published), without tools. GLM starts an answer with `<think>`: the
model writes its thoughts, `</think>`, then the answer, and the chat and
the server give all of it as the answer's text. `--effort low | high |
max` sets GLM's line of the effort (`none`: no line, for GLM-4.5). Gemma
4 12B starts an answer with an empty channel of thoughts, as its
template does. Qwen 3.5 starts an answer with `<think>\n` as its
template does (the engine tells the template so): it thinks first, and
the answer's text holds its thoughts, `</think>` and the answer;
`--think off` gives it empty thoughts (`<think>\n\n</think>\n\n`), so it
answers at once. Its template trims every message, and of an answer
earlier in the conversation keeps what follows its last `</think>`.
Muse Glimmer's system block is its template's: who the model is, its
knowledge cutoff, the date (`--date`, else today's), the system message,
"Reasoning strength: N." (`--effort low | medium | high | xhigh`: 8, 32,
256, 512) and the recipients of its messages; the model writes its
thoughts as a message to itself, then the answer as one to the user, and
the chat writes `<|start|>`, `<|message|>` and `<|eom|>` of the answer as
their text. `--think off` starts the answer as one to the user.

## What the programs do

```
PROGRAM MODEL [--tokens N] [--prompt T,T,...] [--batch B] [--max-pos P] [--trace] [--logits FILE]
PROGRAM MODEL --chat [--system TEXT] [--reply N] [--history FILE] [--tokenizer FILE] [--template NAME]
PROGRAM MODEL --serve [--host H]... [--port P] [--allow NETS]... [--deny NETS]...
                      [--api-key KEY] [--origin ORIGINS]... [--model-name NAME] [--read S]
                      [--system TEXT] [--reply N] [--graph-live=FD]
PROGRAM --tokenizer FILE --encode TEXTS | --decode
```

and the backend's options. MODEL is the folder of a model, its
safetensors file (one of its parts), or a model of the store: with

```bash
dfvm-store put --link ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/* --name models/gemma4-e4b-it
```

the folder is a tree of the store (`lib/store.al`; `docs/guide/libraries.md`,
"The store: objects and names") whose safetensors files are trees with
one linked object for each tensor: nothing is copied, and the 16 GB of
Gemma 4 E4B are hashed in 2 to 5 seconds. `PROGRAM store:models/gemma4-e4b-it`
then reads the model by that name (the name alone does when no file or
folder has that path): each tensor is mapped where the store has it,
and `config.json`, `tokenizer.json` and `generation_config.json` are
entries of the tree. A file of the model that changes takes its objects
out of the store, and the program says which file. The top of `main.al` and of `serve.al`
describe every option; `examples/llm/gemma4/cpu/README.md` has the
chat, the tokenizer and the server in detail.

## Tests

```bash
bash lib/llm/tests/run.sh
python3 lib/llm/tests/serve_check.py /tmp/gemma4_fast MODEL.safetensors
python3 lib/llm/tests/serve_check.py /tmp/gemma4_fast MODEL.safetensors 18490 --backend mlx
python3 lib/llm/tests/serve_check.py /tmp/gemma4_mlx/gemma4_mlx MODEL.safetensors
python3 lib/llm/tests/tokenizer_check.py /tmp/llm MODEL_FOLDER/tokenizer.json
```

`run.sh` needs python3 with numpy, torch, transformers and tokenizers
(it says so and passes without them): gemma4_fast on mock models against
a numpy reference, the engine on a tiny model of every family against
transformers (`--bf16 --cache f32`: every logit; the cache of bf16
against transformers with its keys and values rounded to bf16; 8-bit:
the same bytes for every block size and number of workers, and logits
near the reference; Gemma 4 with a prompt of 150 tokens, many times its
window of 8, in blocks of 32, 7 and 1), the
engine on the GPU where the program has it (every family it runs, from
f32 files: every logit; in blocks of 3 and 5; 8-bit: logits near the
reference; the models it does not run refused), the engine on an NVIDIA
GPU where there is one (`run.sh --cuda` alone: its kernels against the
CPU's bit for bit; every family it runs from f32 files, every logit, in
blocks of 3 and 5, and with the cache of bf16; 8-bit and the blocks of
GGUF files: the same bytes in blocks of 1 and 5, logits near the
reference; Gemma 4 with a prompt of 150 tokens; the server going back;
the models it does not run refused), the byte-level
tokenizer against the `tokenizers` library, the turns of
`--chat` and the server's answers for GLM, Qwen, Qwen 3.5 and Llama 3
(for Qwen 3.5 and Gemma 4 also requests that part from the one before
at other places, which the server must answer as alone: it goes back to
where they part), and Gemma's tokenizer and turns. `selfhost/tests/run_all.sh
llm` runs it.

`serve_check.py` checks a program's server with a real model and
OpenAI's client (needs `pip install openai`; 65 checks: streams, stop
strings, seeds, the cache, errors, IPv6, access lists, slow clients,
origins of pages; the options behind the port go to every run of the
program: with Qwen 3.5 give it `--think off`, since its thoughts start
the same way whatever the seed). `tokenizer_check.py` with a model's `tokenizer.json`
checks the library's tokenizer against the `tokenizers` library on that
file.
