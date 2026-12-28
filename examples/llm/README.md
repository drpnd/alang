# llm: a language model on the CPU or on Apple's GPU, in alang

`llm` runs a language model as Hugging Face publishes it, on every core
of the CPU: Gemma 4 (E2B, E4B, 12B, 26B-A4B, 31B), GLM-5 (5, 5.2, 5.3),
GLM-4.5 to 4.7, DeepSeek-V3 and V3.2, Llama, Mistral, Qwen 2 and 3, and
Qwen 3.5 (0.8B to 27B); or, with `--backend mlx`, on the GPU of a Mac
with Apple silicon through MLX (the families without experts and latent
attention: Gemma 4 E2B, E4B, 12B, 31B, Llama, Mistral, Qwen, Qwen 3.5). It is a program of the LLM library,
[`lib/llm`](../../lib/llm/README.md): its source, `llm.al`, is three
imports and a name. The self-hosting compiler and the DFVM assembler
build it alone (no C compiler, linker or library), and on a Mac with MLX
`clang++` links MLX into it.

```
import "lib/llm/llm.al"        // the command line, the tokenizer, the chat, the server
import "lib/llm/cpu_mlx.al"    // the CPU engine for every family, and the GPU's
import "lib/llm/turns.al"      // the turns of the model whose tokenizer is read

fn be_name() (r: string) {
    mut r = "llm"
}
```

## Build

All commands run from the top of the repository.

```
bash examples/llm/build.sh /tmp/llm
```

The script builds the compiler and the assembler with the seed on the
way (on macOS; on Linux give `ALANG_COMPILER` and `DFVM_AS`, as for
[`gemma4_fast`](gemma4/README.md#build)). On a Mac with MLX
(`bash tools/mlx/install.sh` builds it, once, into `~/.alang/mlx`; no
Python) it links MLX into the program
(`lib/llm/build.sh`, `tools/mlx/build.sh`), so `--backend mlx` runs on
the GPU; `ALANG_MLX=0`, and every other system, give the program of the
DFVM assembler alone, with the CPU engine.

## A model

`MODEL` is the folder of a model: its `config.json`, its
`model.safetensors` (or `model-00001-of-000NN.safetensors` and the other
parts) and, for the chat and the server, its `tokenizer.json`. A folder
of the cache of Hugging Face does:

```
M=$(echo ~/.cache/huggingface/hub/models--Qwen--Qwen3.5-4B/snapshots/*)
/tmp/llm $M --chat --think off
/tmp/llm $M --chat --backend mlx
```

```
hf download google/gemma-4-12B-it --local-dir ~/models/gemma-4-12B-it
/tmp/llm ~/models/gemma-4-12B-it --chat
/tmp/llm ~/models/gemma-4-12B-it --chat --backend mlx
```

| Model | Files | In memory (8-bit) |
|---|---|---|
| `google/gemma-4-E2B-it` | 10 GB | 2.4 GiB |
| `google/gemma-4-E4B-it` | 16 GB | 4.9 GiB |
| `google/gemma-4-12B-it` | 24 GB | about 12.5 GiB |
| `google/gemma-4-26B-A4B-it` | 52 GB in 2 files | up to 27 GiB, as its experts come into use |
| `google/gemma-4-31B-it` | 62 GB in 2 files | about 32 GiB |
| `zai-org/GLM-5.3` | 755 GB in 141 files | about 18 GiB, and 41 MiB for every expert a token takes |
| `Qwen/Qwen3.5-4B` | 9.3 GB in 2 files (with its model of images, which is not read) | 4.4 GiB, and 50 MiB of states (and up to 4 copies of them, for the server) |

The program maps the files and makes 8-bit copies of the matrices in
memory of its own (none with `--bf16`, which computes with the weights of
the file and is slower). The memory of E2B, E4B and Qwen 3.5 4B is
measured; that of the others follows from the sizes of their matrices,
and they have not run here: the machine this was written on has room for
none of them. What is
checked instead, and how, is in the library's
[README](../../lib/llm/README.md#the-models).

## Run

```
/tmp/llm MODEL --chat [--system TEXT] [--reply N] [--history FILE]
/tmp/llm MODEL --serve [--port P] [--host H] [--api-key KEY]
/tmp/llm MODEL --prompt 2,818,5279 --tokens 20 [--trace]
```

`--chat` is a conversation on the terminal in the
turns of the model (Gemma 4's, GLM's, ChatML for Qwen, Llama 3's: those
whose special tokens the tokenizer has; `--template NAME` names them).
On a terminal the message is typed into a line editor
(`lib/lineedit.al`) with the keys of a shell: the arrows, Home and End,
Ctrl-A, Ctrl-E, Ctrl-W, Ctrl-U, Ctrl-K, Ctrl-Y and the like, Up, Down and
Ctrl-R for the messages before, Tab for the commands. Enter sends the
message. Alt-Enter, Ctrl-J or a `\` at the end of the line starts a new
line in it, a pasted text keeps its lines, and a message that starts with
`"""` goes on until a line ends with `"""` (that also works in a file or
a pipe of messages). Ctrl-C drops the line that is typed, and stops an
answer that is being written: what the model said so far stays in the
conversation. Ctrl-C twice in an empty line, Ctrl-D or `/quit` ends,
`/clear` starts over, `/help` lists the keys, and `--history FILE` keeps
the messages for Up and Ctrl-R from run to run.
Without a terminal every line of the standard input is a message.
`--serve` is an HTTP server with OpenAI's chat completions. Without
either the program runs the token numbers of `--prompt` and prints the N
tokens that follow. A GLM model first writes its thoughts and
`</think>`, then its answer; `--effort low | high | max` sets how much it
is asked to think. So does Qwen 3.5, and `--think off` has it answer at
once, without thoughts.

The models of Llama 2, Mistral and DeepSeek run from token numbers only:
the library does not have their tokenizers yet.

| Option | |
|---|---|
| `--bf16` | compute with the weights of the file as floats: the numbers of the model, no 8-bit copies, slower |
| `--workers W` | use W threads (default: one per processor, less two when there are 8 or more) |
| `--max-pos P` | room for P positions in a conversation (default 4096 with `--chat` and `--serve`; Gemma 4 takes up to 131072) |
| `--cache bf16` or `f32` | the type of the caches of keys and values (default bf16: half the memory; f32: the numbers of the engine before) |
| `--batch B` | the prompt in blocks of up to B tokens (default 32) |
| `--prompt @FILE` | the token numbers of the prompt from a file, for a prompt longer than a command line |

`lib/llm/engine.al` and `lib/llm/main.al` describe every option;
[`gemma4/cpu/README.md`](gemma4/cpu/README.md) has the
chat, the tokenizer and the server in detail (they are the same code).

## Tests

```
bash lib/llm/tests/run.sh
```

checks the engine on a tiny model of every family against Hugging Face's
transformers, the tokenizers against the `tokenizers` library, and the
turns of the chat (python3 with numpy, torch, transformers and
tokenizers).
