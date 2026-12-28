# gemma4_fast: Gemma 4 on every core of the CPU, or on Apple's GPU, in alang

`gemma4_fast` runs Gemma 4 E2B and E4B from their `model.safetensors`
files, and every Gemma 4 model from its folder, on the CPU or, with
`--backend mlx`, on the GPU of a Mac with Apple silicon (below, "On
Apple's GPU"). It is built by the self-hosting compiler and the DFVM
assembler alone (`--exec`: no C compiler, linker or library; on a Mac
with MLX also linked with MLX), and on the CPU it computes the same forward pass as
the first engine (`examples/gemma4_cpu/alang_forward.al` at the tag
`c-bootstrap`, built by the C bootstrap and linked with libm), with the
same first tokens. By default the matrices are 8-bit copies of the weights, made at
the start ("8-bit weights" below); `--bf16` computes with the bf16
weights of the file as they are.

```
bash examples/llm/gemma4/cpu/build.sh /tmp/gemma4_fast
/tmp/gemma4_fast ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/*/model.safetensors --tokens 32
```

The last line of the output is the tokens that follow the prompt; the
size of the model, the time to start and the speed go to the standard
error. Options: `--chat` and `--serve` (below), `--tokens N`, `--prompt T,T,...` (token numbers;
`--prompt @FILE` reads them from a file), `--bf16`, `--alang-kernels`,
`--batch B`, `--workers W`, `--block-kib K`, `--max-pos P`, `--cache
bf16|f32`, `--shared S`, `--trace`, `--backend cpu|mlx`, `--mlx-bits B`,
`--mlx-group G` (see the top of `lib/llm/engine.al`,
`lib/llm/mlx_engine.al`, `lib/llm/cache.al` and `lib/llm/main.al`).

`gemma4_fast.al` is a program of the LLM library,
[`lib/llm`](../../../../lib/llm/README.md), in a few lines: the library's
two engines (`lib/llm/cpu_mlx.al`: the CPU's, and the GPU's for
`--backend mlx`) with Gemma 4's turns (`lib/llm/gemma4_turns.al`). The
CPU engine was written here, for E2B and
E4B, and what this page says of the forward pass, the workers, the 8-bit
weights and the blocks of the prompt is how the library's engine works
for every model: `engine.al` (`be_start`, `be_forward`, and the options
`--bf16`, `--alang-kernels`, `--workers`, `--block-kib` and `--shared`),
`team.al` (the matrices and the workers), `attn.al` and `ffn.al` (the
steps of a layer) and `gemma4.al` (Gemma 4's layers from `config.json`,
or from the shapes of an E2B or E4B file alone). The library also has
`main` and the other options, the safetensors files, the tokenizer, the
chat and the server. [`llm`](../../README.md) is the same program
for the other families of models; [`gemma4_mlx`](../mlx/README.md)
is an older program with the forward pass on Apple's GPU in C++.

## On Apple's GPU

```
/tmp/gemma4_fast ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/*/model.safetensors --chat --backend mlx
```

`--backend mlx` runs the same model on the GPU with MLX
(`lib/llm/mlx_engine.al`, on `lib/mlx.al`); `--backend cpu`, the
default, on the CPU. Everything else is the same code: the chat, the
server, the tokenizer, `--tokens`, `--trace`. The program has the GPU
when `build.sh` found MLX (`bash tools/mlx/install.sh` builds it, once,
into `~/.alang/mlx`, with no Python; `brew install mlx` or `sudo port
install mlx` do as well; `build.sh` then says `built OUT (the CPU and
MLX)`): it compiles the program for
the C library and links it with MLX and the bridge of `lib/mlx.al`
(`tools/mlx/build.sh`). Without MLX, on Linux, or with `ALANG_MLX=0` it
builds the program of the DFVM assembler alone, and `--backend mlx`
there ends with "this host has no function amx_gpu".

The weights go onto the GPU at the start: 8-bit by default (a scale and
a bias for every 64 weights; 4.7 GiB for E4B), `--mlx-bits 4` (faster,
coarser), or the file's bf16 with `--bf16`. A prompt runs in blocks of
512 tokens (`--batch`). On an M5 Max with E4B-it and a prompt of 790
tokens:

| | the prompt | a token |
|---|---|---|
| `--backend cpu` (8-bit, 16 workers) | 4.9 s | 23.6 ms |
| `--backend mlx` (8-bit) | 0.50 s | 19.8 ms |
| `--backend mlx --mlx-bits 4` | 0.45 s | 13.2 ms |
| `--backend mlx --bf16` | 1.2 s | 29 ms |

The GPU's numbers are close to the CPU's, not the same bits: with
`--bf16` on both, the next token after each of the 790 positions of that
prompt is the same at 783, and the 7 others are near ties (the two best
logits within 0.07); the 8-bit weights of the GPU agree with the CPU's
`--bf16` at 772 positions, the CPU's own 8-bit weights at 767.
`lib/llm/tests/run.sh` checks the GPU's engine against transformers on
tiny models (from f32 files to 1e-5), and `lib/llm/tests/serve_check.py
/tmp/gemma4_fast MODEL 18490 --backend mlx` its server with a real model.

## Chat

```
/tmp/gemma4_fast ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/*/model.safetensors --chat
```

`--chat` reads a message and writes the answer as it comes,
in Gemma 4's turn format, the one the chat template of the
instruction-tuned models (`-it`) writes:

```
<bos><|turn>user
{message}<turn|>
<|turn>model
{answer}<turn|>
<|turn>user
...
```

The cache keeps the whole conversation, so a message only runs its own
tokens. `/clear` starts over (at once: no file is read again), `/quit` or
the end of the input ends.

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
Without a terminal (`echo "..." | gemma4_fast MODEL --chat`, or a file of
messages) every line of the standard input is a message.

`--system TEXT` adds a system turn,
`--reply N` stops an answer after N tokens (2048), and the conversation
has 4096 positions unless `--max-pos` says otherwise, up to the 131072
of Gemma 4. E4B's cache takes 16 KiB a position (its global layers, in
bf16) and 40 MiB for its local layers, which keep only the last 1024
positions of their window of 512: 2 GiB for 128K positions
(`lib/llm/cache.al`; `--cache f32` doubles the 16 KiB). The answer is greedy (the token with the
largest logit); the base models (`gemma-4-E4B`, without `-it`) follow
the turn format poorly.

The tokenizer is written in alang as well (`lib/llm/tokenizer.al`).
It reads the `tokenizer.json` next to the model file (or `--tokenizer
FILE`; E2B and E4B have slightly different ones) in about a second and
encodes as
Hugging Face's `tokenizers` does with Gemma's settings: spaces become
U+2581, the whole text is one word, and BPE starts from the characters
(a character that is no token becomes its `<0xHH>` byte tokens) and
merges the pair that comes first in the list of merges, the leftmost of
equal ones. Writing an answer turns U+2581 back into a space and a run
of byte tokens into its bytes (or U+FFFD for each byte when the run is
not UTF-8), and leaves out special tokens. A message's text is never
read as special tokens: typing `<|turn>` gives the characters, not the
token.

`--encode FILE` (texts separated by zero bytes, one line of ids each)
and `--decode` (ids on each line of the standard input) use the
tokenizer alone, without a model, for the tests.

## Serving: OpenAI's chat completions

```
/tmp/gemma4_fast ~/.cache/huggingface/hub/models--google--gemma-4-E4B-it/snapshots/*/model.safetensors --serve --port 8080
```

`--serve` (in `lib/llm/serve.al`) is an HTTP server with the API of OpenAI's
chat completions, so that its clients and the tools built on them can
use the model:

```
curl http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' \
    -d '{"model": "gemma", "messages": [{"role": "user", "content": "Hello!"}], "stream": true}'
```

```python
from openai import OpenAI
client = OpenAI(base_url="http://127.0.0.1:8080/v1", api_key="none")
r = client.chat.completions.create(model="gemma", messages=[{"role": "user", "content": "Hello!"}])
print(r.choices[0].message.content)
```

- `POST /v1/chat/completions`: the messages (roles `system`,
  `developer`, `user` and `assistant`; the content a string or parts of
  type `text`) in the turn format of `--chat`, the answer whole or as
  server-sent events (`stream`, with `stream_options.include_usage`).
  `max_tokens` (or `max_completion_tokens`), `temperature`, `top_p`,
  `top_k`, `seed` and `stop` (up to 4 strings) are honoured; `n` other
  than 1, `logprobs`, `tools`, a `response_format` other than text and
  images are a 400 error. The `model` of a request is not looked at.
- `GET /v1/models`, `GET /v1/models/{id}`: the one model. Its id is
  `--model-name NAME`, or from the path: `google/gemma-4-E4B-it` for a
  file in the cache of Hugging Face.
- `GET /health`: `{"status":"ok"}`.

`--host H` and `--port P` (8080) say where it listens: 127.0.0.1 when
no `--host` is given. `--host` takes IPv4 and IPv6 addresses, repeated
or as a list (`--host 127.0.0.1,::1`), each with a port of its own when
one follows it (`127.0.0.1:8081`, `[::1]:8081`); `0.0.0.0` is every
IPv4 address of the machine and `::` every IPv6 one (`--host 0.0.0.0,::`
for both). With `--api-key KEY` every request but
`/health` needs the header `Authorization: Bearer KEY`; a request with a
body and without the key gets 401 as soon as its head is in, and its body
is not read. A request must come within `--read S` seconds (60) of when
the server waits for it, also on a connection that stays open, and its
body without a pause that long; an answer that the client does not take
for that long ends the connection as well, so slow or idle clients cannot
hold the 512 connections.

A page in a browser sends the header `Origin`, and without `--origin` the
server refuses every such request with 403 (`"code":
"origin_not_allowed"`) before its body is read, also the question that a
browser asks before a request (`OPTIONS`): a page that a browser on this
machine opens cannot use the model. Clients that send no `Origin`
(OpenAI's libraries, curl, other programs) are not concerned. `--origin
ORIGINS` lists the origins of pages that may (`--origin
http://localhost:3000,https://chat.example.org`: scheme, host and port,
no path), and their answers say so (`Access-Control-Allow-Origin` with
the origin); `--origin '*'` lets any page in, as before.

`--allow NETS` and `--deny NETS` say which clients may come in: lists of
addresses and networks (`10.0.0.0/8`, `fd00::/8`, `192.0.2.7`, `::1`,
`all`), in the order of the command line. The first rule whose network
holds the client's address decides. An address that no rule holds is
allowed when there is no `--allow` and denied when there is one, so
`--allow 10.0.0.0/8` lets in only 10.x.x.x and `--deny 192.0.2.0/24`
keeps out only those. A client that is kept out gets 403 (`"code":
"access_denied"`) and the connection is closed. The log names the
client's address on every line:

```
serving google/gemma-4-E4B-it on http://127.0.0.1:8080/v1, http://[::1]:8080/v1 (temperature 1.0, top_p 0.95, top_k 64)
clients: allow ::1/128, allow 10.0.0.0/8, deny all; any other is denied
[serve] ::1 chat 200: 21 tokens in (0 cached), 40 out; first token after 0.1 s, 46.0 tokens/s
[serve] 127.0.0.1 denied
``` `--system TEXT` is the system turn of a
request that has none, `--reply N` the `max_tokens` of a request that
gives none (2048), and `--max-pos P` (4096) the room of a conversation.

The server is a graph (`srv_graph` in `lib/llm/serve.al`), whose
nodes are coroutines on one thread (the workers of the forward pass are
threads of their own): a listener for each address, which yields every
connection that comes, `spawn srv_conn`, a coroutine for each
connection, and the model, which takes the jobs of the connections from
the edge `jobs`, runs one after the other and yields after every block of
the prompt and every token, so that every connection is served in
between:

```
srv_listen[nhosts](graph_copy()) |> came
came |> spawn srv_conn[conns] |> jobs
jobs |> srv_model
srv_clock(clock)
```

`tools/graphview/graphview.sh --edit examples/llm/gemma4/cpu/gemma4_fast.al`
draws it, and its **Run** (with the arguments `MODEL --serve`) shows
while it serves how many connections there are, how many jobs wait for
the model, and what each node waits for; `--graph-live=FD` gives the same
as lines of JSON. A request waits for the one before it (at most 32
wait; the next gets 429). The cache keeps the tokens of the last
request: the next message of a conversation finds the conversation so
far there and runs only its own tokens (`cached_tokens` in the usage).
A client that goes away ends its request.

Sampling takes `temperature`, `top_p` and `top_k` from the request, else
from `generation_config.json` next to the model (1.0, 0.95 and 64 for
Gemma 4). `temperature: 0` gives the greedy answer, the tokens of
`--chat`. At most 1024 candidates are kept. A stream holds back text that
may be the start of a stop string until it is clear.

`lib/llm/tests/serve_check.py GEMMA4_FAST MODEL` starts the server and checks it with
OpenAI's Python client (`pip install openai`): the greedy answer equals
that of `--chat`, a stream gives the same text as a whole answer, the
cache, `seed`, `stop`, `max_tokens`, requests at once, a client that
goes away, the errors, a client over IPv6, wrong values of `--host`,
`--port`, `--allow` and `--deny`, servers with access lists (on
Linux also clients from 127.0.0.2 and 127.1.2.3), and a server with
`--read 2` that answers a wrong key before the body, closes the
connections of slow and idle clients, and takes pages of the origins of
its `--origin` only.

## Why it is fast

Producing one token reads every weight of the matrices once: 9.3 GB for
E4B and 4.6 GB for E2B in bf16, 5.2 and 2.6 GB in 8 bits. The speed is
how fast the memory delivers them, so the program is built around that:

- **The file is mapped, not read.** `__os_map_file` (DFVM builtin 74)
  maps all of `model.safetensors`; the embeddings are read as bf16 where
  they lie, and with `--bf16` the matrices too. The first engine read
  every layer from the file for every token, and every row of the output
  layer with a call of its own.
- **8-bit weights.** At the start the team (below) makes a q8 copy of
  every matrix that multiplies a vector (`__vec_bf16_to_q8`, builtin
  120: a scale for every block of 32 weights, then a signed byte per
  weight, `dfvm/ASSEMBLY.md`, "8-bit vectors"): q, k, v, o, gate, up,
  down, the per-layer gate and projection, the per-layer model
  projection and the output layer. Before each product the vector
  becomes q8 as well (once for q, k and v, once for gate and up), and
  `__vec_matvec_q8` (builtin 121) sums the byte products of each block
  exactly as whole numbers. That reads half the bytes of bf16 per token.
  The copies take memory of the program's own: 4.9 GiB for E4B and
  2.4 GiB for E2B, made in 0.3 s (E2B) to 3 s (E4B) when the file is in
  the system's cache, longer when it is read from the disk.
- **One kernel per matrix block.** `__vec_matvec_bf16_f32` (builtin 115)
  multiplies a block of bf16 rows with an f32 vector in NEON, SSE2 or
  AVX2 code. GELU, tanh, exp, norms, rotations, softmax and the sums of
  the attention are kernels too (`dfvm/ASSEMBLY.md`, "Vector kernels"),
  so no alang loop runs over the elements of a vector.
- **All cores, fast and slow.** Every matrix (q, k and v together; gate
  and up together, with GELU and the product done by the worker that
  computed the rows) is one job of rows. A team of threads, started
  once, waits for jobs; every worker takes the next piece of rows from a
  counter until none is left. A piece is 1/(2W) of the rows left (W
  workers), 64 KiB to 1 MiB of weights, so the pieces are large while
  much is left and small at the end, and the efficiency cores of a Mac
  take fewer rows instead of holding up the rest. Between the matrices of
  a forward pass the workers spin on the counter of jobs; after about a
  millisecond without work they sleep (between the messages of a chat).
  A token of E4B is 254 such jobs. `__par_for`, which starts every part
  on a thread from the runtime's list of idle threads, cost 70 to 100
  microseconds per job on the M5 Max, about a third of the time of a
  token; the team costs a few. By default two processors stay free for
  the rest of the system (when there are 8 or more): a worker that the
  system stops while it holds rows holds up the whole matrix, and on a
  busy Mac that made 18 workers slower than 16 (E4B 44 against 37 ms per
  token).

A row is always summed in the same order, whichever worker takes it, so
the output does not depend on the number of workers.

On the M5 Max (6 performance and 12 efficiency cores, 16 workers, with
the rest of the Mac busy), tokens of generation:

| | bf16 with `__par_for` (before the team) | `--bf16` | 8-bit (default) |
|---|---|---|---|
| E4B | 59 ms | 37 to 40 ms | 25 to 28 ms |
| E2B | 38.5 ms | 21 to 22 ms | 12 to 13 ms |

With `--alang-kernels` every matrix times a vector is a kernel function
written in alang (`kmatvec_q8` and `kmatvec_bf16` of
`lib/kernels.al`; `SYNTAX.md`, "Kernel functions") in place of the
kernel of the assembler. They give the same bits, so the same tokens
(`test_mock.sh` compares the outputs), at the same speed: E4B 23 to 26
ms per token and E2B 12.5 to 13 in 8 bits, with the speeds of the
assembler's kernels measured in the same minutes; with `--bf16`, E2B 2%
slower.

## The prompt in blocks

A prompt (and every message of a chat) goes through the layers in
blocks of up to 32 tokens (`--batch B`; `--batch 1` is one token at a
time). Each matrix then multiplies the vectors of all the tokens of the
block in one job: `kmatmul_q8` and `kmatmul_bf16`, kernel functions
written in alang in `lib/kernels.al`, take a few rows, and while
those are in the cache, multiply them with every vector of the block,
two vectors at a time so that each load of weights serves both. One
core of the M5 Max does 84 G multiply-adds a second that way in 8 bits,
against 54 for `__vec_matvec_q8`, which reads every row once per token.
The norms and rotations of the heads and the attention are jobs too,
with a row for each head of each token, so all the workers share them.

Each token still gets the bits it gets alone: the same kernels sum the
same numbers in the same order, and a token's attention reads the cache
only up to its own position. `--trace` prints the same lines as with
`--batch 1` and as before the blocks (on E2B and E4B, 8-bit and
`--bf16`, a prompt of 184 tokens). The answer is generated one token at
a time as before, at the same speed.

A prompt of 184 tokens on the M5 Max (16 workers, the Mac busy):

| | one token at a time (before) | blocks of 32 |
|---|---|---|
| E4B | 4.7 to 5.8 s | 1.35 to 1.8 s |
| E2B | 2.5 to 2.7 s | 0.56 s |
| E2B `--bf16` | 4.7 s | 2.4 s |

For E2B in 8 bits, 0.44 s of the 0.56 are the matrices, 0.03 the
attention and 0.005 the heads. A short prompt gains too: "The capital
of France is" takes 25 to 35 ms with E2B in place of 0.5 to 1 s, most of
which was reading the weights for the first time.

The 8-bit weights change the numbers a little, so a long answer may
take another turn after some tokens: "The capital of France is" gives
the same first 30 tokens with E4B in 8 bits and in bf16, the same 64
with E2B.

## On Linux x86-64

On a Google Cloud VM with 2 processors of an AMD EPYC 7B13 (Zen 3, AVX2;
a loop of loads reads about 24 GB/s from memory), every `--trace` line
is the same bytes as on the M5 Max: E2B and E4B, 8-bit, `--bf16` and
`--alang-kernels`, a prompt of 92 tokens and 32 tokens after it, with
the AVX2 code and with `--simd=sse2`. Two workers, 64 tokens of
generation:

| | generation, 8-bit | `--bf16` | `--alang-kernels` | prompt of 92 tokens, 8-bit | prompt, `--bf16` |
|---|---|---|---|---|---|
| E4B | 193 ms | 292 ms | 224 ms | 12.2 s | 15.0 s |
| E2B | 95 to 100 ms | 160 to 175 ms | 111 ms | 6.1 s | 7.2 s |

A token of generation reads the weights about as fast as the memory
delivers them (E2B: 2.6 GB in 95 ms). The prompt is bound by the
arithmetic instead: one core does about 15 G multiply-adds a second
with `kmatmul_q8` and 13 with `kmatmul_bf16`, against 27 with
`__vec_matvec_q8` on rows in the cache. Before `i8x32.dot4` was made of
shifts and `pmaddwd` alone (no instruction that crosses the halves of a
YMM register), `kmatmul_q8` did 8 G a second, and the prompt took 22.1 s
(E4B) and 10.8 s (E2B).

## Slices and f32

The buffers of the forward pass are slices `[f32]` (`SYNTAX.md`,
"Slices"), and a head, a position of the cache of keys and values or a
layer's per-layer input is a part of one (`q[h * hd..(h + 1) * hd]`).
The kernels are called through small functions (`v_add`, `v_dot`,
`v_scale`, `mv`, ...) that take slices and stop the program when the
lengths differ; every index and part is checked, so a wrong offset ends
the program with the line instead of touching the wrong memory. The
weights stay addresses into the mapped file, viewed as `[bf16]` where a
row is read. The checks cost nothing measurable: the output is the same
bytes as with raw addresses, and the speed is not lower (the same on
Linux x86-64; 10 to 13 percent faster on an M5 Max, a gain whose cause
was not looked for).

The header of the safetensors file and the tokenizer are read through
slices as well: the header and `tokenizer.json` are `[u8]` views of the
mapped file, and the JSON is read with places in them (a part `s[..e]`
where an object ends at `e`) in place of addresses; the table of tensors,
the tables of the tokenizer (texts, ids, the hash of texts, the merges),
the symbols and heap of the encoder, the input lines, the tokens of a
turn and the prompt are slices too. A file that ends in the middle of a
string or object stops the program with the line, where the code with
addresses read on past its end. The tokens and texts are the same bytes as before
(the tests below, and the encoder and decoder against the old program on
the E2B and E4B tokenizers); reading the E4B tokenizer takes 0.94 s in
place of 0.75 s on an M5 Max (0.1 s of it the checks of the indexes).

## Checks

- `test_mock.sh`: `mock_model.py` writes small files with the tensors of
  Gemma 4; the tokens must equal those of `reference.py` (the same steps
  in numpy) at every position, with 1 and 4 workers, with the 8-bit
  weights (`reference.py --q8` makes its matrices and vectors q8 as the
  kernels do) and with `--bf16`. The first engine gives the same tokens
  as `--bf16` on these files. The `--trace` lines must not change with 1
  worker or 4, with `--alang-kernels`, or with the prompt in blocks of
  1, 4 or 32 tokens.
- `test_chat.sh` (`test_chat.py`): `--encode` and `--decode` must
  agree with the `tokenizers` library on a few hundred texts (Japanese,
  emoji, runs of spaces, random byte tokens), and the chat on a mock
  model must run exactly the library's tokens of the turn format around
  each message (with a system turn and `/clear` too) and write the
  library's text of each answer; with a small tokenizer it makes, then
  with every Gemma 4 `tokenizer.json` in the Hugging Face cache.
- `test_e2e.sh`: the real E2B and E4B files; the tokens must be those of
  the first engine ("9079 236761 108" and "496 3207 600").
  `GEMMA_BENCH=32 GEMMA_WORKERS="6 12 18"` also measures the speed.
