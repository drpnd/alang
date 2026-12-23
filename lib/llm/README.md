# llm: a library for LLM inference in alang

Everything a program that runs a language model needs: reading the
model's `config.json` and safetensors files, the forward pass on every
core of the CPU for the families of models below, the tokenizer of
`tokenizer.json`, a chat in the model's turns, an HTTP server with
OpenAI's chat completions and sampling, and the program's command line.

| Program | What |
|---|---|
| [`llm`](../../examples/llm/README.md) | every family below on the CPU, with the turns of the model whose tokenizer it reads (`examples/llm/llm.al`: three imports and a name) |
| [`gemma4_fast`](../../examples/gemma4_cpu/fast/README.md) | the same engine with Gemma 4's turns only; also reads a Gemma 4 E2B or E4B file without its `config.json` |
| [`gemma4_mlx`](../../examples/gemma4_mlx/README.md) | Gemma 4 E2B and E4B on Apple's GPU, through a C++ library on MLX: another backend under the same command line |

## The models

The engine reads the model as Hugging Face has it: a folder with
`config.json`, `model.safetensors` or `model-00001-of-000NN.safetensors`,
and `tokenizer.json`. `model_type` of `config.json` says which family it
is.

| Family | `model_type` | Models | What the engine has for it |
|---|---|---|---|
| Gemma 4 | `gemma4`, `gemma4_unified` | E2B, E4B, 12B, 26B-A4B, 31B | local and global layers, heads of two sizes, norms of the heads, the global layers' partial rotation, shared keys and values and per-layer inputs (E2B, E4B), k = v and the global layers' own key heads (12B, 26B, 31B), experts beside the MLP (26B-A4B), the soft cap of the logits |
| GLM-5 | `glm_moe_dsa` | GLM-5, 5.2, 5.3 | latent attention, the index of sparse attention with layers that share its choice, experts by a sigmoid router with a shared expert, fp8 weights with the scales of their blocks, experts as tensors of their own, 141 files |
| DeepSeek | `deepseek_v3`, `deepseek_v32` | V3, V3.2 | as GLM-5: without the index (V3), with one in every layer (V3.2), experts in groups |
| GLM-4.5 | `glm4_moe` | GLM-4.5, 4.6, 4.7 | attention per head with half of a head rotated, norms of the heads, the experts of GLM-5 |
| Llama | `llama` | Llama 2 and 3, SmolLM2, others in its form | the plain decoder; the rotation of Llama 3.1 (`rope_type` `llama3`); an output layer of its own or the embeddings |
| Mistral | `mistral` | Mistral 7B and its like | the plain decoder with a window in every layer |
| Qwen | `qwen2`, `qwen3` | Qwen 2, 2.5, 3 | biases (Qwen 2), norms of the heads (Qwen 3), a window from a layer on |

Only the text model is run: the parts of a model for images and sound
(Gemma 4's vision and audio towers) are left in the file. Not there:
GLM-5.3-Flash (`glm5_next`: linear attention and several residual
streams), rotations of the kind `yarn`, the layer of GLM-5 and DeepSeek
that predicts a second token, tools in the turns.

**How it is checked.** None of the large models fits the machine this
was written on, so the engine is checked on tiny models of the same
shapes against Hugging Face's transformers: `tests/hf_model.py` makes a
model of a family with random weights (hidden size 64, 4 to 10 layers,
every feature of the family switched on), writes it as the checkpoints
are written, and says what transformers computes with it. With `--bf16`
the engine gives the same tokens and the same logits to 1e-5 at every
position, for all 17 shapes, also from files in parts, f32, f16 and fp8
files. The names and shapes of the tensors, the settings and the
tokenizers of the real checkpoints (Gemma 4 12B, 26B-A4B and 31B, GLM-5.3)
were read from their headers and `config.json` on Hugging Face. Gemma 4
E2B and E4B ran as real models with the engine before it was made
general, and it still gives the bytes of that engine on the mock models.
A real model of the other families has not been run yet.

## Files

| File | What |
|---|---|
| `llm.al` | the library: imports the files of the next block |
| `backend.al` | what a backend defines (`be_*`), and the globals it fills |
| `main.al` | `main`: the options, the token mode (`--tokens`, `--prompt`, `--trace`, `--logits`), and the other modes below |
| `chat.al` | `--chat`: a conversation, one message per line, the answer as it comes; the tokens of a turn (`tt_add`, `seg_*`); `--encode`, `--decode` |
| `serve.al` | `--serve`: OpenAI's chat completions over HTTP/1.1 on `lib/http.al`, `lib/json.al` and `lib/net.al`, with sampling (`temperature`, `top_p`, `top_k`, `seed`) and stop strings; the server is a graph, `srv_graph`: listeners, `spawn srv_conn` for every connection, the model |
| `tokenizer.al`, `bytelevel.al`, `unicode.al` | a `tokenizer.json` of Hugging Face's tokenizers with a BPE model: with byte fallback (Gemma), or byte-level with the text split by a regular expression (GLM, Qwen, Llama 3, GPT-2): the same ids as the `tokenizers` library; tokens written as UTF-8 text |
| `safetensors.al` | `st_open` maps a model's file or all its parts and reads the headers; tensors by name (a hash), of the types bf16, f32, f16, fp8 and f64 |
| `vec.al` | vectors of f32 as slices (each step a vector kernel of the DFVM), `exp64` and `sincos` |
| `text.al` | printing, `fail`, texts as slices, numbers in text, arguments |
| | **the CPU engine** (`cpu.al` imports these) |
| `engine.al` | the backend: `be_start` reads the model and picks its family, `be_forward` runs a block of tokens; the engine's options |
| `model.al` | the tables the engine computes from: a layer as an attention and a feed-forward part of a kind each, rotations |
| `team.al` | the matrices of a model (8-bit, bf16 or f32) and the team of workers that multiplies them |
| `attn.al` | norms, rotations, attention with keys and values per head |
| `mla.al` | latent attention and the index of sparse attention |
| `ffn.al` | the MLP, experts of two kinds, Gemma 4's per-layer inputs |
| `gemma4.al`, `glm5.al`, `decoder.al` | the families: the tables from `config.json` and the tensors |
| `config.al` | `config.json` through `lib/json.al` |
| `kernels.al` | two kernel functions the engine adds to `lib/kernels.al` |
| | **templates** |
| `turns.al` | the template for every family: the turns whose special tokens the tokenizer has |
| `turns_gemma4.al`, `turns_glm.al`, `turns_chatml.al` | the turns of Gemma 4, of GLM, of ChatML (Qwen) and Llama 3 |
| `gemma4_turns.al` | the template of a program for Gemma 4 alone |
| | **tests** |
| `tests/run.sh` | everything below, with one line of result each |
| `tests/hf_model.py`, `hf_compare.py` | a tiny model of a family and the reference of transformers; the comparison |
| `tests/tokenizer_check.py`, `chat_check.py` | the byte-level tokenizer and the turns against the `tokenizers` library |
| `tests/unicode_tables.py` | writes `unicode.al` |
| `tests/serve_check.py` | the server of a program with a real model, checked with OpenAI's Python client |

## A program

```
import "lib/llm/llm.al"
import "lib/llm/cpu.al"
import "lib/llm/turns.al"

fn be_name() (r: string) {
    mut r = "my_llm"
}
```

That is `examples/llm/llm.al`: the library, its CPU engine, the template
for every family, and the program's name for its messages. The
self-hosting compiler builds it from the top of the repository, where the
paths of the imports start, and `dfvm-as --exec` makes it an executable
(`examples/llm/build.sh`).

A program with another backend (a GPU, a remote machine) imports
`llm.al` and a template and defines the backend's functions itself:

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
--object` and linked with its library (`examples/gemma4_mlx/build.sh`,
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

The cache has room for `g_max_pos` positions (`--max-pos`). A block may
start at any position up to the end of the last one: from there on the
positions are written again (`/clear`, and the server when the next
request shares only the start of the last). `g_bmax` is 32 unless
`--batch` says otherwise (`g_bmax_set`); a backend may choose another in
`be_start` (gemma4_mlx: 512).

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

| Option | |
|---|---|
| `--bf16` | compute with the weights of the file as floats (no 8-bit copies) |
| `--workers W` | use W threads (default: one per processor, less two when there are 8 or more) |
| `--alang-kernels` | the matrix kernels written in alang (`lib/kernels.al`) in place of the assembler's: the same bits |
| `--block-kib K` | a worker takes K KiB of weights at a time |
| `--shared S` | Gemma 4 without `config.json`: the last S layers share keys and values |

**Memory.** The files are mapped, not read: the system brings in the
pages that are used. The 8-bit copies take about a byte for every weight
of a matrix that is used: Gemma 4 E2B 2.4 GiB and E4B 4.9 GiB (measured);
by the sizes of their matrices 12B about 12.5 GiB, 31B about 32 GiB,
26B-A4B up to 27 GiB as its experts come into use. GLM-5.3 is 755 GB of
files; its layers without the experts are about 18 GiB as 8-bit copies,
and every expert a token takes adds 41 MiB once. The cache of a conversation is `--max-pos`
positions of every layer's keys and values (for latent attention 576
floats a position and layer).

## Tokenizers

`tk_load` reads a `tokenizer.json` with a BPE model of one of two kinds
and gives the ids of the `tokenizers` library:

| Kind | Whose | |
|---|---|---|
| with byte fallback | Gemma | spaces as `▁`, the whole text one word, characters that are no token as `<0xHH>` bytes |
| byte-level | GLM, Qwen, Llama 3, GPT-2 and their like | the text split by the file's regular expression (cl100k's, Qwen's or GPT-2's, which `bytelevel.al` has as code), merges within a piece from its bytes, `ignore_merges` |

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
glm      [gMASK]<sop><|system|>Reasoning Effort: Max<|system|>{system}
         <|user|>{message}<|assistant|><think>{thoughts}</think>{answer}<|user|>...
llama3   <|begin_of_text|><|start_header_id|>system<|end_header_id|>\n\n{system}<|eot_id|>
         <|start_header_id|>user<|end_header_id|>\n\n{message}<|eot_id|>
         <|start_header_id|>assistant<|end_header_id|>\n\n{answer}<|eot_id|>...
chatml   <|im_start|>system\n{system}<|im_end|>\n<|im_start|>user\n{message}<|im_end|>\n
         <|im_start|>assistant\n{answer}<|im_end|>\n...
```

They are the chat templates of the models (GLM-5.3's and Gemma 4's as
published), without tools. GLM starts an answer with `<think>`: the
model writes its thoughts, `</think>`, then the answer, and the chat and
the server give all of it as the answer's text. `--effort low | high |
max` sets GLM's line of the effort (`none`: no line, for GLM-4.5). Gemma
4 12B starts an answer with an empty channel of thoughts, as its
template does.

## What the programs do

```
PROGRAM MODEL [--tokens N] [--prompt T,T,...] [--batch B] [--max-pos P] [--trace] [--logits FILE]
PROGRAM MODEL --chat [--system TEXT] [--reply N] [--tokenizer FILE] [--template NAME]
PROGRAM MODEL --serve [--host H]... [--port P] [--allow NETS]... [--deny NETS]...
                      [--api-key KEY] [--origin ORIGINS]... [--model-name NAME] [--read S]
                      [--system TEXT] [--reply N] [--graph-live=FD]
PROGRAM --tokenizer FILE --encode TEXTS | --decode
```

and the backend's options. The top of `main.al` and of `serve.al`
describe every option; `examples/gemma4_cpu/fast/README.md` has the
chat, the tokenizer and the server in detail.

## Tests

```bash
bash lib/llm/tests/run.sh
python3 lib/llm/tests/serve_check.py /tmp/gemma4_fast MODEL.safetensors
python3 lib/llm/tests/serve_check.py /tmp/gemma4_mlx/gemma4_mlx MODEL.safetensors
python3 lib/llm/tests/tokenizer_check.py /tmp/llm MODEL_FOLDER/tokenizer.json
```

`run.sh` needs python3 with numpy, torch, transformers and tokenizers
(it says so and passes without them): gemma4_fast on mock models against
a numpy reference, the engine on a tiny model of every family against
transformers (`--bf16`: every logit; 8-bit: the same bytes for every
block size and number of workers, and logits near the reference), the
byte-level tokenizer against the `tokenizers` library, the turns of
`--chat` and the server's answers for GLM, Qwen and Llama 3, and Gemma's
tokenizer and turns. `selfhost/tests/run_all.sh llm` runs it.

`serve_check.py` checks a program's server with a real model and
OpenAI's client (needs `pip install openai`; 65 checks: streams, stop
strings, seeds, the cache, errors, IPv6, access lists, slow clients,
origins of pages). `tokenizer_check.py` with a model's `tokenizer.json`
checks the library's tokenizer against the `tokenizers` library on that
file.
