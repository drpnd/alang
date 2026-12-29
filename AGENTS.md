# AGENTS.md for alang

## Overview

alang is a data flow programming language with a self-hosting compiler.

- `selfhost/`: the self-hosting compiler and the DFVM assembler, written
  in alang. `selfhost/README.md` is the map of their source: what is in
  which file, and how the common changes are made.
  - `selfhost/parser.al` and the files of `selfhost/parser/`, which it
    imports: the compiler. It reads alang and writes DFVM
    assembly text (`dfvm/ASSEMBLY.md`), or DFVM bytecode with `--dfvm`;
    `--run-dfvm` runs bytecode in its interpreter; `--emit-graph` writes
    the graph of the program as JSON (`tools/graphview/FORMAT.md`);
    `--emit-vc` writes the claims of its contracts for an SMT solver,
    which `tools/verify/alang-verify` runs (Z3), and `--proofs=FILE`
    builds with the solver's answers (proved checks left out);
    `--verify` runs Z3 itself and builds with its answers; `--test`
    runs the `test fn`s of a file, each in a process of its own.
    A function or a node says `needs(linux, mlx, "ssd")` for what its
    host must have (`selfhost/parser/needs.al`): the compiler carries it
    through the calls to the nodes of a graph, and each daemon checks it
    against what its machine has (`lib/host.al`).
    Every program has the prelude (`selfhost/parser/prelude.al`):
    `Option<T>`, `Result<T, E>` and a few functions on them; a program
    that calls `format("n = {n}")` also gets the functions `__fmt_...`
    that it becomes (`selfhost/parser/format.al`).
  - `selfhost/dfvm_as.al` and the files of `selfhost/dfvm_as/`, which it
    imports: the DFVM assembler. It writes executables
    (`--exec`, no linker), object files (`--object`), WebAssembly
    (`--exec --target=web`), DFVM bytecode (`--bytecode`), or runs the
    program from memory (`--run`). The `.file` and `.line` lines of the
    compiler become a line table and a handler that reports a crash
    with the file, the line and the calls, and DWARF lines in object
    files (`dfvm/ASSEMBLY.md`, "Crash reports" and "Lines for debuggers
    (DWARF)").
  - `selfhost/dfvm_rt.al`: the builtins of DFVM machine code that are
    written in alang. `selfhost/dfvm_rt_embed.sh` copies their DFVM
    assembly into the assembler (function `rt_text` in
    `selfhost/dfvm_as/runtime_text.al`); run it after every change to
    `dfvm_rt.al`.
  - `selfhost/seed.sh` and `selfhost/SEED`: the seed, the compiler and
    the assembler of the commit at the tag that `SEED` names, which build
    the first compiler and assembler of this source. The tag
    `c-bootstrap` is the last commit with the C bootstrap (`bootstrap/`,
    flex and yacc); there the C compiler builds them, on macOS (arm64)
    only. `seed.sh` builds a seed once and keeps it in
    `~/.cache/alang/seed` (`ALANG_SEED_DIR`).

Other directories: `lib/` (libraries in alang; `lib/README.md` is their
map by family, and a long library keeps its parts in a folder of its
name, as `lib/graph.al` does in `lib/graph/`: buffers, lists and maps,
JSON, a line editor for the terminal (`lib/lineedit.al`, the keys of a
shell for the chats, on `lib/term.al`; `lib/term_width.al` is written by
`lib/tests/term_width.py`), a store of objects named by their BLAKE3 hash (`lib/store.al`,
`lib/blake3.al`; its tool `dfvm-store` is `dfvm/store/store.al`; in a
graph `lib/graph_store.al`, which the compiler takes in for a node that
says `memo` and for `source("store:NAME")` and `sink("store:NAME")`),
one-time passwords (`lib/totp.al`: HOTP, TOTP and otpauth:// URIs, with
`lib/base32.al` and `lib/sha1.al`), sockets, datagrams, HTTP, WebSocket, mail (SMTP, IMAP clients and
servers, mailboxes on the disk), directories (LDAP), TLS, QUIC, encrypted
connections, CBOR, passkeys (`lib/passkey.al`, the server's side of
WebAuthn; the client's is in `lib/web.al`, `web/page.js`, `lib/ios.al`
and `ios/AlangKit`), clients of language models, agents and bots, an agent that
reads mail (`lib/mailagent.al`, with `lib/mailtext.al`), processes,
file systems in user space (`lib/fuse.al`: FUSE on Linux and FreeBSD by
its protocol, on macOS through the relay `tools/fuse/`), Apple's GPU
(`lib/mlx.al`: arrays of MLX and kernels of Metal through the bridge
`tools/mlx/alang_mlx.cpp`, programs built by `tools/mlx/build.sh`, MLX
itself by `tools/mlx/install.sh`, with no Python), NVIDIA's GPUs
(`lib/cuda.al`: memory and kernels of PTX through the relay of CUDA's
driver `tools/cuda/`, built with cc, no CUDA toolkit),
graphs, the page of a web app, the screen of an iOS app, and `lib/llm/`,
language models (from safetensors files, or llama.cpp's GGUF files with
weights of 4 to 8 bits: `lib/llm/gguf.al`) on the CPU, with
`--backend mlx` on Apple's GPU through `lib/mlx.al`, and with
`--backend cuda` on an NVIDIA GPU through `lib/cuda.al` (its kernels are
`lib/llm/cuda_kernels.cu`); its programs are built by `lib/llm/build.sh`), `dfvm/` (the DFVM format, the
daemon `dfvmd` in `dfvm/daemon/`, the control plane `dfvm-control` in
`dfvm/control/`, and `dfvm-store`, the store from the shell, in
`dfvm/store/`), `web/` (JavaScript for pages),
`ios/AlangKit/` (Swift package), `examples/` (their map is
`examples/README.md`: `lang/`, small programs of the language by topic;
`llm/`, the programs of `lib/llm`, with `llm/gemma4/`; and the apps:
`net/`, `mail/`, `agent/`, `web/`, `ios/`, ...), `tools/` (graphview, the
viewer, editor and live view of the graph of a program; `fuse/`, the
relay of `lib/fuse.al` on macOS; `mlx/`, the bridge of `lib/mlx.al`;
`cuda/`, the relay of `lib/cuda.al`), `docs/guide/` (the guide
for programs in alang outside this repository, with `check_samples.py`,
`install.sh`, a project template, and `make_html.py`, which writes the
guide and the manual as HTML pages), `.github/workflows/ci.yml` (the
fixed point and the main suites on every push, on macOS and Linux).

## Language

The syntax and grammar are in `SYNTAX.md`. Operator precedence follows
Rust; `!` is logical NOT on `bool` and bitwise NOT on integers (there is
no `~`).

Targets: macOS (aarch64), Linux and FreeBSD (aarch64 and x86-64),
WebAssembly, iOS. Object and executable formats: Mach-O, ELF, WebAssembly.

## Build

```bash
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp
```

`run_fixed_point.sh` builds L1 and A1 with the seed (`selfhost/seed.sh`;
on macOS the first time from the C bootstrap at the tag `c-bootstrap`,
which needs the tags in the clone), then three generations of the
compiler and the assembler; the programs of generation 1 are
`/tmp/alang-fp/g1/parser` and `/tmp/alang-fp/g1/dfvm-as`. On Linux and
FreeBSD copy a seed there that `selfhost/seed.sh --target=linux
--x86-64` (and so on) wrote on a Mac, or give it a compiler and an
assembler that run there (`ALANG_COMPILER`, `DFVM_AS`), for example
ones that `dfvm-as --exec --target=linux --x86-64` wrote.

A program is built in two steps:

```bash
parser prog.al prog.dfasm
dfvm-as prog.dfasm prog --exec
```

## Tests

The scripts in `selfhost/tests/` take the tools from `ALANG_COMPILER`
and `DFVM_AS`; without them they build them with the seed.
`selfhost/tests/common.sh` has the shared helpers. CI
(`.github/workflows/ci.yml`) runs the fixed point and the main suites on
every push.

- `run_all.sh`: every suite of this list, one after the other, with one
  line of result for each (`--quick` leaves out the slow ones, `--list`
  names them, `run_all.sh NAME` runs one)
- `run_fixed_point.sh`: the self-hosting fixed point (must hold after
  every change to the compiler, the assembler or `dfvm_rt.al`)
- `run_tests.sh`: language features, programs that must not compile and
  their messages, and damaged programs (`parser_fuzz.py`; `PARSER_FUZZ` and
  `PARSER_FUZZ_SEED` set how many and which). `ALANG_LINK=ld` links object
  files with the system linker instead of `--exec`
- `run_dfvm_tests.sh`: DFVM assembly, bytecode, the interpreter, machine
  code and WebAssembly; it also checks that `rt_text` is up to date
- `run_examples.sh`, `run_cross_compile.sh`: every program that
  `examples.expect` names (those of `examples/lang/` and a few others),
  here and for the other systems. `examples.expect` has the exit status
  and the output of each, under its path in `examples/`
  (`lang/basics/arith`); a new program of `examples/lang/` needs its line
  there
- `run_verify_tests.sh`: the proofs of contracts (`--emit-vc` and
  `tools/verify/alang-verify`); needs Z3 (`ALANG_SMT`)
- `run_graph_tests.sh`: the graph of a program (`--emit-graph`), its
  viewer and its editor, `tools/graphview` (the tests of the viewer and
  of the edits need deno)
- `run_vec_tests.sh`, `run_kernel_tests.sh`: vector kernels, kernel
  functions and register functions (the machine code of a `.func` with
  its values in registers, against `--registers=0`); `run_web_tests.sh`
  (needs deno); `run_ios_tests.sh` (macOS); `run_gemma_check.sh`;
  `run_qemu_tests.sh`
- `lib/tests/run.sh` (libraries; `lib/tests/run.sh [PORT] json tls` runs
  the tests named; the test programs read their commands with
  `lib/tests/input.al`), `dfvm/daemon/tests/run.sh` (dfvmd), and
  `dfvm/daemon/tests/mixed.sh SSH_HOST`: one graph over this machine and
  another one of another system (a Mac and a Linux server), by hand
- `lib/llm/tests/run.sh`: the LLM library: its engines (the CPU's, and
  the GPUs' where MLX or an NVIDIA GPU is; `--cuda` the latter alone) on
  a tiny model of every family against
  Hugging Face's transformers, its tokenizers
  against the `tokenizers` library, the turns of its chat (needs python3
  with torch, transformers and tokenizers; `run_all.sh llm`)
- `examples/zkp/tests/run.sh`: the zero-knowledge proofs of `examples/zkp`
  against a second implementation in Python
- `examples/trie/tests/run.sh`: Poptrie and Palmtrie of `examples/trie`
  against the plainest way to find the same, with their loops as written
  and interleaved (`--pipeline=0`, `1`, `2`), and against a second
  implementation in Python
- `examples/totp/tests/run.sh`: the one-time passwords of
  `examples/totp`: the tables of RFC 4226 and RFC 6238, and the
  authenticator against a second implementation in Python
- `examples/net/tests/run.sh`: the servers and clients of `examples/net`
  (UDP, QUIC, mail, HTTP, the notes server with its WebSocket) against
  each other
- `examples/fuse/tests/run.sh`: `lib/fuse.al` without a mount
  (`lib/tests/fuse_test.al`), and, where FUSE is there (Linux:
  `/dev/fuse` and fusermount3; macOS: macFUSE or FUSE-T, for which it
  builds the relay), `examples/fuse/memfs.al` against a plain directory
  through the kernel and `hellofs.al`
- `examples/mlx/tests/run.sh`: `lib/mlx.al` on Apple's GPU
  (`lib/tests/mlx_test.al`, every operation against NumPy with
  `mlx_check.py`) and `examples/mlx` (needs a Mac with Apple silicon,
  MLX, which `tools/mlx/install.sh` builds from its source into
  `~/.alang/mlx`, and NumPy for the check; `run_all.sh mlx`)
- `examples/cuda/tests/run.sh`: `lib/cuda.al` on an NVIDIA GPU
  (`lib/tests/cuda_test.al`), the kernels of `lib/llm`'s engine on the
  GPU against the CPU's, bit for bit (`lib/llm/tests/cuda_check.al`),
  and `examples/cuda` (Linux with NVIDIA's driver; `run_all.sh cuda`)
- `examples/passkey/tests/run.sh`: the passkey server of
  `examples/passkey` against an authenticator in Python, and its page in
  Chrome with the virtual authenticator of DevTools (needs deno and
  Chrome or Chromium, `CHROME`)
- `examples/mail/tests/run.sh`: the mail system of `examples/mail` (an
  SMTP server that delivers into Maildirs, an IMAP server, an LDAP server
  of the users, their clients) with Python's smtplib, imaplib and mailbox
- `examples/mailagent/tests/run.sh`: the mail agent of
  `examples/mailagent` (`lib/mailagent.al`) against the IMAP server of
  `examples/mail`, with the server that plays the model: no model and no
  mailbox of a person is needed
- `examples/agent/tests/run.sh`: the agents and the bot of
  `examples/agent` with a server that plays the model
  (`lib/tests/llm_mock.py`, which the tests of `lib/llmc.al`,
  `lib/agent.al` and `lib/bot.al` use too): no model and no key is needed
- `docs/guide/check_samples.py`: every program of the developer guide
  (`docs/guide/`), the tests of its project template, and the links of its
  HTML pages (`make_html.py --check`); a change of the language, the builtins or `lib/` that
  makes one fail also updates the guide

## Code style

- alang: 4-space indentation, `snake_case`. The compiler, the assembler
  and the text of numbers in `dfvm_rt.al` are compiled first by the
  seed, so they use only what the seed's compiler knows. To use something
  newer there, first make a commit with it in the compiler, tag it, and
  name that tag in `selfhost/SEED`; push the tag before the commit that
  names it (CI builds the seed from the tag at once). The code keeps the plain
  style it had when the C bootstrap built it: `let` with a type and a
  value, `mut NAME = ...` for
  every assignment, results named in the signature
  (`fn f(a: i64) (r: i64)`), memory through `__mem_load`, `__mem_store`,
  `__byte_load`, `__byte_store`, one meaning for a name in a function.
  Follow that style next to such code. The self-hosting compiler checks
  their types: a parameter that is a text is a `string`, and `s + 0` is
  its address. Text is compared with `__str_eq` or by its bytes.
- The libraries, the daemon and the examples follow the same rules as
  far as they can: `-1`, `else if`, a character as a character literal
  (`c == '\n'`), the systems and processors by the names of
  `lib/target.al` (`__target_os() == TARGET_LINUX`), a wait for a
  descriptor as `io_wait_read(fd)` or `io_wait_write(fd)`. A library
  that reads what comes from outside bounds what it does with it: how
  deep a function calls itself (a filter in a filter), how often a search
  tries again, how much it keeps. `__random` and `buf_room` can fail: a
  key is not made of bytes that did not come, and nothing is written
  behind a buffer that did not grow (`buf_need`). `__alloca` stands
  before a loop, not in it.
- A number that means something is a constant: the kinds of tokens,
  nodes, instructions and builtins are in `selfhost/parser/names.al` and
  `selfhost/dfvm_as/names.al` (`TK_`, `KW_`, `OP_`, `ND_`, `INS_`, `BI_`,
  `FMT_`, `ISA_`, `OS_`, `SYS_`, ...), and the code of a character is a
  character literal. A new kind gets its constant there, with what it
  means; `k == 37` and `is_op(125)` are not written any more. The fields
  of a record that one file keeps are constants next to its accessors
  (`PN_...` in `selfhost/dfvm_as/loops.al`; `CH_`, `CO_`, `SC_`, `WK_`,
  the offsets of channels, coroutines, schedulers and workers, in
  `selfhost/dfvm_rt.al`), the types of slices and vectors are
  `TY_SLICE_...` and `TY_F32X8` (`selfhost/parser/tree.al`). A negative
  number is `-1`, not `0 - 1`. A choice between cases is
  `if ... { } else if ... { } else { }`.
- The source of the compiler and of the assembler is in parts, each
  starting with a line `// === NAME ===`; the header of `parser.al` and
  of `dfvm_as.al` lists the files and the parts of each. A new part goes
  into the file it belongs to, and a new file gets its `import` in the
  root file and its line in the header.

- Never let the compiler skip what it does not know: every part of the
  parser ends in `unexpected` or `expect_op`. New syntax gets a test that it
  works and one for the message when it is wrong.
- Types are found in one pass over the nodes, `=== Names and types ===`
  (`ck_program`), before anything is written; the part that writes DFVM
  asks `ty_at(node)`. A new kind of node gets its case in both.
- The fields of a syntax node are read with `ast_kind(nd)`, `ast_val(nd)`,
  `ast_a(nd)`, `ast_b(nd)`, `ast_c(nd)` and written with `put_kind`,
  `put_val`, `put_a`, `put_b`, `put_c` (`selfhost/parser/tree.al`), never
  through the tables themselves: `__mem_store(g_ast_X + node * 8, f())` is
  wrong when `f` can add nodes, since the table may move.
- The text of numbers is in `dfvm_rt.al` between two marks;
  `dfvm_rt_embed.sh` copies it into `selfhost/parser/interp.al` for the
  interpreter.
- The chat page of `lib/bot.al` is `lib/bot_page.html`;
  `lib/bot_embed.sh` writes it into `lib/bot_page.al`: run it after every
  change of the page.
- The kernels of `lib/llm`'s engine on NVIDIA's GPUs are
  `lib/llm/cuda_kernels.cu`; `lib/llm/cuda_embed.sh` writes their PTX
  into `lib/llm/cuda_kernels.al` with nvcc (where nvcc is: Linux, the
  CUDA toolkit or pip's nvidia-cuda-nvcc): run it after every change of
  the kernels.
- A global that several files use is declared in `selfhost/parser/base.al`
  (the C bootstrap wanted a global declared above its first use; the
  compiler itself does not need it).

## Boundaries

- Use the `tmp` directory as a working directory when creating temporary
  files.
