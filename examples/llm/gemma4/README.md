# Gemma 4 in alang

This directory has the programs for Google's Gemma 4 language models
alone. The first, `gemma4_fast` (`cpu/`), runs them on the CPU, a program
written in alang: every core, 8-bit weights, the prompt in blocks, a chat
with a tokenizer written in alang.
The self-hosting compiler and the DFVM assembler build it alone (no C
compiler, linker or library). On a Mac with MLX it also runs them on
Apple's GPU (`--backend mlx`; `cpu/README.md`, "On Apple's GPU"). E2B
and E4B have run here; 12B, 26B-A4B
and 31B are read from their folders (with `config.json`) and are checked
on small models of their shapes
([`lib/llm`](../../../lib/llm/README.md#the-models)).

The two engines before it, which the C bootstrap built (the first one in
alang with libm, the earliest ones with C and C++), went with the
bootstrap. They are at the tag `c-bootstrap`, in `examples/gemma4_cpu/`
and its `legacy/`.

`gemma4_fast` is a program of the LLM library,
[`lib/llm`](../../../lib/llm/README.md), which has the command line, the
tokenizer, the chat and the server, and since the engine that began here
was made general, the forward pass too: `cpu/gemma4_fast.al` is the
library's two engines, the CPU's and the GPU's, with Gemma 4's turns.
[`..`](../README.md) is the same program for every family of
models it knows (GLM-5, Llama, Qwen 3.5 and others).
[`mlx/`](mlx/README.md) is an older program for E2B
and E4B on Apple's GPU, with its forward pass in C++, and
[`plain/`](plain/README.md) the plainest engine, in one file, which
checks the compiler.

`cpu/README.md` describes `gemma4_fast` in detail: how it is built,
why it is fast, the tokenizer, the chat and its checks.

## Files

- `cpu/gemma4_fast.al`: the program: the library's CPU engine
  (`engine.al`, `attn.al`, `ffn.al`, `team.al`, `gemma4.al`) and its
  engine on the GPU (`mlx_engine.al`), one chosen by `--backend`
  (`lib/llm/cpu_mlx.al`), and Gemma 4's turns; `cpu/build.sh` builds it
  (`lib/llm/build.sh`: with MLX on a Mac that has it). Its HTTP
  server (`--serve`) is `lib/llm/serve.al`, with `lib/http.al` and
  `lib/json.al`; `lib/llm/tests/serve_check.py` checks it.
- `cpu/test_mock.sh`, `cpu/test_chat.sh`, `cpu/test_e2e.sh`: its
  tests (mock models against a numpy reference, the tokenizer and chat
  against Hugging Face's `tokenizers`, the real models).
  `cpu/mock_model.py`, `cpu/reference.py` and `cpu/test_chat.py` are
  their helpers.

## Models

The engine reads the `model.safetensors` file of `google/gemma-4-E2B`
or `google/gemma-4-E4B` from Hugging Face, and the chat reads the
`tokenizer.json` next to it. For the chat, use the instruction-tuned
models (`gemma-4-E2B-it`, `gemma-4-E4B-it`); the base models follow the
turn format poorly.

```
hf download google/gemma-4-E4B-it    # or gemma-4-E2B-it, gemma-4-E4B, gemma-4-E2B
```

The E4B file is 16 GB and E2B's 10 GB. The engine maps the file and
makes 8-bit copies of the matrices in memory of its own: 4.9 GiB for
E4B and 2.4 GiB for E2B (none with `--bf16`).

## Build

All commands run from the top of the repository.

On macOS:

```
bash examples/llm/gemma4/cpu/build.sh /tmp/gemma4_fast
```

The script builds the self-hosting compiler and the DFVM assembler with
the seed (`selfhost/seed.sh`) on the way, and writes for the machine it
runs on. The folder of the output file must exist.

On Linux x86-64 (and FreeBSD), `build.sh` needs the two tools in
`ALANG_COMPILER` and `DFVM_AS`, or a seed, because the seed is built
from C only on macOS. Make the tools once on a Mac and copy them over:

```
# on the Mac
bash selfhost/tests/run_fixed_point.sh /tmp/fp
mkdir -p /tmp/fp/linux
/tmp/fp/g1/dfvm-as /tmp/fp/g1/parser.dfasm /tmp/fp/linux/parser --exec --target=linux --x86-64
/tmp/fp/g1/dfvm-as /tmp/fp/g1/dfvm_as.dfasm /tmp/fp/linux/dfvm-as --exec --target=linux --x86-64
# copy /tmp/fp/linux/{parser,dfvm-as} to the Linux machine, then there:
ALANG_COMPILER=~/tools/parser DFVM_AS=~/tools/dfvm-as \
    bash examples/llm/gemma4/cpu/build.sh ~/gemma4_fast
```

On Linux, `ALANG_COMPILER=... DFVM_AS=... bash
selfhost/tests/run_fixed_point.sh DIR` builds the tools again from the
sources there (`DIR/g1/parser`, `DIR/g1/dfvm-as`); do that when
`selfhost/parser.al` or `selfhost/dfvm_as.al` change.

The same source gives the same engine on every system: the compiler
writes the same DFVM assembly for all of them, and only the assembler's
target picks the system and processor (NEON on aarch64, AVX2 or SSE2 on
x86-64).

## Run

With no option, the engine prints the three tokens after "The capital
of France is" (the last line of the output; the size of the model, the
time to start and the speed go to the standard error):

```
G=/tmp/gemma4_fast
M=$(echo ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/*/model.safetensors)
$G $M                       # 9079 236761 106
$G $M --tokens 32
```

The base models give other tokens: `496 3207 600` (E4B,
`models--google--gemma-4-E4B`) and `9079 236761 108` (E2B).

A chat with an instruction-tuned model, the answer as it comes:

```
$G $M --chat
$G $M --chat --system "You answer in one sentence."
echo "What is the capital of France?" | $G $M --chat    # one message
```

In a chat, `/clear` starts over and `/quit` (or the end of the input)
ends. On a terminal the message is typed with the keys of a shell (the
arrows, Ctrl-A, Ctrl-E, Ctrl-W, Up and Ctrl-R for the messages before);
Alt-Enter, or a `\` at the end of the line, starts a new line in it, and
a pasted text keeps its lines; Ctrl-C stops an answer; `/help` lists the
keys, and `--history FILE` keeps the messages from run to run
([`cpu/README.md`](cpu/README.md#chat)). Through a pipe every line is a
message, and one that starts with `"""` goes on until a line ends with
`"""`. Over ssh, use `ssh -t` for an interactive chat.

An HTTP server with OpenAI's chat completions (`POST
/v1/chat/completions`, whole or streamed, `GET /v1/models`), for
OpenAI's clients and the tools built on them (see `cpu/README.md`,
"Serving"):

```
$G $M --serve --port 8080 [--api-key KEY]
curl http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
    -d '{"model": "gemma", "messages": [{"role": "user", "content": "Hello!"}]}'
```

A text prompt, for a base model or any other, goes through the
tokenizer (`--encode` gives the ids without the `<bos>` token 2,
`--decode` turns ids back into text):

```
T=$(dirname $M)/tokenizer.json
printf 'The capital of France is' > /tmp/prompt.txt
P=2,$($G --tokenizer $T --encode /tmp/prompt.txt | tr ' ' ',')
$G $M --prompt $P --tokens 32 | tail -1 | $G --tokenizer $T --decode
```

Options (the full list is at the top of `lib/llm/engine.al` and `lib/llm/main.al`):

| Option | Meaning |
|---|---|
| `--tokens N` | print N tokens after the prompt (3) |
| `--prompt T,T,...` | the prompt as token numbers (`@FILE`: from a file) |
| `--chat` | a conversation in Gemma 4's turn format |
| `--serve` | an HTTP server with OpenAI's chat completions; `--host H` (IPv4 or IPv6, repeated or a list: `127.0.0.1,::1`), `--port P`, `--allow NETS` and `--deny NETS` (who may come in: `10.0.0.0/8`, `::1`, `all`; the first that holds the client decides), `--api-key KEY`, `--model-name NAME` |
| `--system TEXT` | a system turn at the start of the chat (with `--serve`: of a request without one) |
| `--reply N` | end an answer after N tokens (2048; with `--serve`: when a request gives no `max_tokens`) |
| `--tokenizer FILE` | the `tokenizer.json` (default: the one next to the model) |
| `--workers W` | W threads (default: one per processor, less two when there are 8 or more) |
| `--bf16` | compute with the bf16 weights of the file: no 8-bit copies, slower, less memory |
| `--alang-kernels` | multiply the matrices with the kernel functions of `lib/kernels.al` |
| `--batch B` | the prompt in blocks of up to B tokens (32; 1 is one at a time) |
| `--max-pos P` | room for P positions (1024; 4096 with `--chat` and `--serve`; up to 131072): E4B's cache takes 16 KiB a position, 2 GiB for 131072 |
| `--cache bf16` or `f32` | the type of the cache of keys and values (bf16, the default: half the memory) |
| `--trace` | one line per forward pass: position, token in, token out, largest logit |

## Speed

Tokens of generation, 8-bit weights (see `cpu/README.md` for more):

| | M5 Max, 16 workers | Linux, 2 processors of an AMD EPYC 7B13 |
|---|---|---|
| E4B | 25 to 28 ms | 193 ms |
| E2B | 12 to 13 ms | 95 to 100 ms |

## Tests

```
bash examples/llm/gemma4/cpu/test_mock.sh    # needs numpy
bash examples/llm/gemma4/cpu/test_chat.sh    # needs numpy and tokenizers
bash examples/llm/gemma4/cpu/test_e2e.sh     # needs the E2B and E4B files
python3 lib/llm/tests/serve_check.py /tmp/gemma4_fast MODEL   # --serve; needs openai
```

On Linux the `cpu/` tests take the tools in `ALANG_COMPILER` and
`DFVM_AS` as `build.sh` does.
