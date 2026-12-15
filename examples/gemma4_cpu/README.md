# Gemma 4 on the CPU, in alang

This directory runs Google's Gemma 4 E2B and E4B language models on the
CPU with programs written in alang. It holds three generations of the
engine:

| Where | What | Built by |
|---|---|---|
| `fast/` | `gemma4_fast`, the engine to use: every core, 8-bit weights, the prompt in blocks, a chat with a tokenizer written in alang | the self-hosting compiler and the DFVM assembler alone (no C compiler, linker or library) |
| this directory | the first engine (`alang_*.al`): one thread, reads the layers from the file for every token; the reference for the first tokens | the C bootstrap, linked with libm (macOS) |
| `legacy/` | the earliest engines (`gemma_cpu.cpp` in C++ under `gemma4_e2b.al`, `gemma4_alang.al` with C helpers), kept for history and no longer maintained | clang++ and the C bootstrap |

`gemma4_fast` is a program of the LLM library,
[`../llm`](../llm/README.md), which has the command line, the tokenizer,
the chat and the server; `fast/gemma4_fast.al` is its CPU backend. The
same models run on Apple's GPU in [`../gemma4_mlx`](../gemma4_mlx/README.md),
the library's other backend, so it takes the same command line.

`fast/README.md` describes `gemma4_fast` in detail: how it is built,
why it is fast, the tokenizer, the chat and its checks.

## Files

- `fast/gemma4_fast.al`: the engine, the CPU backend of `../llm`;
  `fast/build.sh` builds it. Its HTTP server (`--serve`) is
  `../llm/serve.al`, with `lib/http.al` and `lib/json.al`;
  `../llm/tests/serve_check.py` checks it.
- `fast/test_mock.sh`, `fast/test_chat.sh`, `fast/test_e2e.sh`: its
  tests (mock models against a numpy reference, the tokenizer and chat
  against Hugging Face's `tokenizers`, the real models).
  `fast/mock_model.py`, `fast/reference.py` and `fast/test_chat.py` are
  their helpers.
- `alang_math.al`, `alang_safetensors.al`, `alang_forward.al`,
  `alang_main.al`: the first engine, joined into one file and built by
  `build_pure_alang.sh`. The model's path is written into the source by
  `patch_model_path.py`. `test_e2e.sh` runs it on the real E2B and E4B
  files.
- `alang_math_test.al`, `alang_forward_test.al`: unit tests of the first
  engine's math and forward pass (`make test_alang`, `make test_forward`
  at the top of the repository).
- `syscall_test*.al`, `run_syscall_tests_v*.sh`: tests of the
  bootstrap's system calls, written while the first engine was built.
  `build_pure_alang_linux.sh` and `run_tests_linux.sh` are older scripts
  for Linux.

## Models

The engines read the `model.safetensors` file of `google/gemma-4-E2B`
or `google/gemma-4-E4B` from Hugging Face, and the chat reads the
`tokenizer.json` next to it. For the chat, use the instruction-tuned
models (`gemma-4-E2B-it`, `gemma-4-E4B-it`); the base models follow the
turn format poorly.

```
hf download google/gemma-4-E4B       # or gemma-4-E2B, gemma-4-E4B-it, ...
```

The E4B file is 16 GB and E2B's 10 GB. The engine maps the file and
makes 8-bit copies of the matrices in memory of its own: 4.9 GiB for
E4B and 2.4 GiB for E2B (none with `--bf16`).

## Build

All commands run from the top of the repository.

On macOS:

```
bash examples/gemma4_cpu/fast/build.sh /tmp/gemma4_fast
```

The script builds the self-hosting compiler and the DFVM assembler with
the C bootstrap on the way, and writes for the machine it runs on. The
folder of the output file must exist.

On Linux x86-64 (and FreeBSD), `build.sh` needs the two tools in
`ALANG_COMPILER` and `DFVM_AS`, because the C bootstrap builds only on
macOS. Make them once on a Mac and copy them over:

```
# on the Mac
bash selfhost/tests/run_fixed_point.sh /tmp/fp
mkdir -p /tmp/fp/linux
/tmp/fp/g1/dfvm-as /tmp/fp/g1/parser.dfasm /tmp/fp/linux/parser --exec --target=linux --x86-64
/tmp/fp/g1/dfvm-as /tmp/fp/g1/dfvm_as.dfasm /tmp/fp/linux/dfvm-as --exec --target=linux --x86-64
# copy /tmp/fp/linux/{parser,dfvm-as} to the Linux machine, then there:
ALANG_COMPILER=~/tools/parser DFVM_AS=~/tools/dfvm-as \
    bash examples/gemma4_cpu/fast/build.sh ~/gemma4_fast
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
M=$(echo ~/.cache/huggingface/hub/models--google--gemma-4-E4B/snapshots/*/model.safetensors)
$G $M                       # 496 3207 600 (E2B: 9079 236761 108)
$G $M --tokens 32
```

A chat with an instruction-tuned model, one message per line, the
answer as it comes:

```
MI=$(echo ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/*/model.safetensors)
$G $MI --chat
$G $MI --chat --system "You answer in one sentence."
echo "What is the capital of France?" | $G $MI --chat    # one message
```

In a chat, `/clear` starts over and `/quit` (or the end of the input)
ends. Over ssh, use `ssh -t` for an interactive chat.

An HTTP server with OpenAI's chat completions (`POST
/v1/chat/completions`, whole or streamed, `GET /v1/models`), for
OpenAI's clients and the tools built on them (see `fast/README.md`,
"Serving"):

```
$G $MI --serve --port 8080 [--api-key KEY]
curl http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
    -d '{"model": "gemma", "messages": [{"role": "user", "content": "Hello!"}]}'
```

A text prompt for a base model goes through the tokenizer (`--encode`
gives the ids without the `<bos>` token 2, `--decode` turns ids back
into text):

```
T=$(dirname $M)/tokenizer.json
printf 'The capital of France is' > /tmp/prompt.txt
P=2,$($G --tokenizer $T --encode /tmp/prompt.txt | tr ' ' ',')
$G $M --prompt $P --tokens 32 | tail -1 | $G --tokenizer $T --decode
```

Options (the full list is at the top of `fast/gemma4_fast.al`):

| Option | Meaning |
|---|---|
| `--tokens N` | print N tokens after the prompt (3) |
| `--prompt T,T,...` | the prompt as token numbers |
| `--chat` | a conversation in Gemma 4's turn format |
| `--serve` | an HTTP server with OpenAI's chat completions; `--host H` (IPv4 or IPv6, repeated or a list: `127.0.0.1,::1`), `--port P`, `--allow NETS` and `--deny NETS` (who may come in: `10.0.0.0/8`, `::1`, `all`; the first that holds the client decides), `--api-key KEY`, `--model-name NAME` |
| `--system TEXT` | a system turn at the start of the chat (with `--serve`: of a request without one) |
| `--reply N` | end an answer after N tokens (2048; with `--serve`: when a request gives no `max_tokens`) |
| `--tokenizer FILE` | the `tokenizer.json` (default: the one next to the model) |
| `--workers W` | W threads (default: one per processor, less two when there are 8 or more) |
| `--bf16` | compute with the bf16 weights of the file: no 8-bit copies, slower, less memory |
| `--alang-kernels` | multiply the matrices with the kernel functions of `examples/kernels.al` |
| `--batch B` | the prompt in blocks of up to B tokens (32; 1 is one at a time) |
| `--max-pos P` | room for P positions (1024; 4096 with `--chat` and `--serve`) |
| `--trace` | one line per forward pass: position, token in, token out, largest logit |

## Speed

Tokens of generation, 8-bit weights (see `fast/README.md` for more):

| | M5 Max, 16 workers | Linux, 2 processors of an AMD EPYC 7B13 |
|---|---|---|
| E4B | 25 to 28 ms | 193 ms |
| E2B | 12 to 13 ms | 95 to 100 ms |

## Tests

```
bash examples/gemma4_cpu/fast/test_mock.sh    # needs numpy
bash examples/gemma4_cpu/fast/test_chat.sh    # needs numpy and tokenizers
bash examples/gemma4_cpu/fast/test_e2e.sh     # needs the E2B and E4B files
python3 examples/llm/tests/serve_check.py /tmp/gemma4_fast MODEL   # --serve; needs openai
bash examples/gemma4_cpu/test_e2e.sh          # the first engine (macOS)
```

On Linux the `fast/` tests take the tools in `ALANG_COMPILER` and
`DFVM_AS` as `build.sh` does.
