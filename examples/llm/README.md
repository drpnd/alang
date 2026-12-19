# llm: a library for LLM inference in alang

Everything a program that runs a language model needs, except the
model's arithmetic: reading `model.safetensors`, the tokenizer of
`tokenizer.json`, a chat in the model's turns, an HTTP server with
OpenAI's chat completions and sampling, and the program's command line.
A program of the library is a **backend**, the forward pass of a model
on some hardware, and a **template**, the turns of its chat.

Two programs use it, with Gemma 4's turns (`gemma4_turns.al`):

| Program | Backend |
|---|---|
| [`gemma4_fast`](../gemma4_cpu/fast/README.md) | Gemma 4 E2B and E4B on every core of the CPU, written in alang (`examples/gemma4_cpu/fast/gemma4_fast.al`) |
| [`gemma4_mlx`](../gemma4_mlx/README.md) | Gemma 4 E2B and E4B on Apple's GPU, through a C++ library on MLX (`examples/gemma4_mlx/gemma4_mlx.al`) |

So they take the same command line and give the same output: one can
take the other's place.

| File | What |
|---|---|
| `llm.al` | the library: imports all of the files below but the template |
| `backend.al` | what a backend defines (`be_*`), and the globals it fills |
| `main.al` | `main`: the options, the token mode (`--tokens`, `--prompt`, `--trace`), and the other modes below |
| `chat.al` | `--chat`: a conversation, one message per line, the answer as it comes; the tokens of a turn (`tt_add`, `seg_*`); `--encode`, `--decode` |
| `serve.al` | `--serve`: OpenAI's chat completions over HTTP/1.1 on `lib/http.al`, `lib/json.al` and `lib/net.al`, with sampling (`temperature`, `top_p`, `top_k`, `seed`) and stop strings; the server is a graph, `srv_graph`: listeners, `spawn srv_conn` for every connection, the model |
| `tokenizer.al` | a `tokenizer.json` of Hugging Face's tokenizers with a BPE model and byte fallback: the same ids as the `tokenizers` library; tokens written as UTF-8 text |
| `safetensors.al` | `st_open` maps a `model.safetensors` and reads its header; `need` finds a bf16 tensor by name and checks its shape |
| `vec.al` | vectors of f32 as slices (each step a vector kernel of the DFVM), `exp64` and `sincos` |
| `text.al` | printing, `fail`, texts as slices, numbers in text, arguments |
| `gemma4_turns.al` | a template: Gemma 4's turns (`tpl_*`) |
| `tests/serve_check.py` | the server of a program, checked with OpenAI's Python client |

## A program

```
import "examples/llm/llm.al"
import "examples/llm/gemma4_turns.al"

fn be_name() (r: i64) {
    mut r = "my_engine"
}

fn be_option(a: i64, v: i64) (r: i64) {
    mut r = 0               // no options of its own
}

fn be_usage() (r: i64) {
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

The self-hosting compiler builds it from the top of the repository,
where the paths of the imports start. A backend in alang alone is made
an executable by `dfvm-as --exec` (`examples/gemma4_cpu/fast/build.sh`);
one that calls C (`extern fn`) is made an object file by `dfvm-as
--object` and linked with its library (`examples/gemma4_mlx/build.sh`,
which also has the shims that pass the DFVM's arguments to C).

## The backend

`backend.al` has the contract in full.

| | |
|---|---|
| `be_name()` | the program's name, for its messages (`gemma4_fast: cannot map the file`) |
| `be_option(a, v)` | an option of the backend: 1 for a flag, 2 when it takes the next argument `v`, 0 when it is none of its own (then the server's options are tried) |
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

## The template

A template writes the tokens of the turns into `g_tt` (`tt_add` for a
token, `seg_start`, `seg_byte`, `seg_text` and `seg_encode` for text):

| | |
|---|---|
| `tpl_ready()` | find its special tokens after `tk_load`; 0 when the tokenizer has none |
| `tpl_begin()` | the start of a conversation (`<bos>`) |
| `tpl_turn(role, t)` | a turn of `"system"`, `"user"` or `"assistant"` with the text `t` |
| `tpl_reply()` | the start of the model's answer |
| `tpl_close()` | the end of an answer the program cut (the model's own end token is already in the cache) |
| `tpl_stop(tok)` | 1 when `tok` ends an answer |
| `tpl_prompt(p)` | the prompt of the token mode without `--prompt`; its length |

Gemma 4's (`gemma4_turns.al`) are the turns of the chat template of its
instruction-tuned models:

```
<bos><|turn>system\n{system}<turn|>\n
<|turn>user\n{message}<turn|>\n<|turn>model\n{answer}<turn|>\n
<|turn>user\n...
```

## What the programs do

```
PROGRAM MODEL [--tokens N] [--prompt T,T,...] [--batch B] [--max-pos P] [--trace]
PROGRAM MODEL --chat [--system TEXT] [--reply N] [--tokenizer FILE]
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
python3 examples/llm/tests/serve_check.py /tmp/gemma4_fast MODEL.safetensors
python3 examples/llm/tests/serve_check.py /tmp/gemma4_mlx/gemma4_mlx MODEL.safetensors
```

`serve_check.py` checks a program's server with OpenAI's client (needs
`pip install openai`; 65 checks: streams, stop strings, seeds, the cache,
errors, IPv6, access lists, slow clients, origins of pages). `examples/gemma4_cpu/fast/test_chat.sh`
checks the tokenizer against the `tokenizers` library and the tokens of
the chat's turns on mock models; the tests of the two programs check the
rest with their backends.
