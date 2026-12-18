# AGENTS.md for alang

## Overview

alang is a data flow programming language with a self-hosting compiler.
Two compilers are in this repository:

- `bootstrap/`: the bootstrap compiler, written in C (flex and yacc). It
  compiles alang through its own IR, DFIR (`DFIR.md`), to aarch64 and
  x86-64 object files. Its main job is to build the first self-hosting
  compiler and assembler; the older Gemma CPU engine in
  `examples/gemma4_cpu/` is also built with it.
- `selfhost/`: the self-hosting compiler and the DFVM assembler, written
  in alang.
  - `selfhost/parser.al`: the compiler. It reads alang and writes DFVM
    assembly text (`dfvm/ASSEMBLY.md`), or DFVM bytecode with `--dfvm`;
    `--run-dfvm` runs bytecode in its interpreter; `--emit-graph` writes
    the graph of the program as JSON (`tools/graphview/FORMAT.md`).
  - `selfhost/dfvm_as.al`: the DFVM assembler. It writes executables
    (`--exec`, no linker), object files (`--object`), WebAssembly
    (`--exec --target=web`), DFVM bytecode (`--bytecode`), or runs the
    program from memory (`--run`).
  - `selfhost/dfvm_rt.al`: the builtins of DFVM machine code that are
    written in alang. `selfhost/dfvm_rt_embed.sh` copies their DFVM
    assembly into `dfvm_as.al` (function `rt_text`); run it after every
    change to `dfvm_rt.al`.
  - `selfhost/bootstrap_os.al`: the system calls by name as functions,
    added to the copies of `parser.al` and `dfvm_as.al` that the
    bootstrap compiles.

Other directories: `lib/` (libraries in alang: buffers, JSON, sockets,
HTTP, WebSocket, encrypted connections, processes, graphs, the page of a
web app, the screen of an iOS app), `dfvm/` (the DFVM format, interpreters
in C, Rust and Swift, and the daemon `dfvmd` in `dfvm/daemon/`), `web/`
(JavaScript for pages), `ios/AlangKit/` (Swift package), `examples/`,
`tools/` (graphview, the viewer and editor of the graph of a program;
dfv and aldb, two tools on top of the bootstrap), `docs/guide/` (the
guide for programs in alang outside this repository, with
`check_samples.py`, `install.sh` and a project template).

## Language

The syntax and grammar are in `SYNTAX.md`. Operator precedence follows
Rust; `!` is logical NOT on `bool` and bitwise NOT on integers (there is
no `~`).

Targets: macOS (aarch64), Linux and FreeBSD (aarch64 and x86-64),
WebAssembly, iOS. Object and executable formats: Mach-O, ELF, WebAssembly.

## Build

```bash
make -C bootstrap minica_test_build      # the bootstrap compiler
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp
```

On macOS (arm64) `run_fixed_point.sh` builds L1 and A1 with the
bootstrap, then three generations of the compiler and the assembler; the
programs of generation 1 are `/tmp/alang-fp/g1/parser` and
`/tmp/alang-fp/g1/dfvm-as`. On Linux and FreeBSD give it a compiler and
an assembler that run there (`ALANG_COMPILER`, `DFVM_AS`), for example
ones that `dfvm-as --exec --target=linux --x86-64` wrote.

A program is built in two steps:

```bash
parser prog.al prog.dfasm
dfvm-as prog.dfasm prog --exec
```

## Tests

The scripts in `selfhost/tests/` take the tools from `ALANG_COMPILER`
and `DFVM_AS`; without them they build them with the bootstrap (macOS
only). `selfhost/tests/common.sh` has the shared helpers.

- `run_fixed_point.sh`: the self-hosting fixed point (must hold after
  every change to `parser.al`, `dfvm_as.al` or `dfvm_rt.al`)
- `run_tests.sh`: language features, programs that must not compile and
  their messages, and damaged programs (`parser_fuzz.py`; `PARSER_FUZZ` and
  `PARSER_FUZZ_SEED` set how many and which). `ALANG_LINK=ld` links object
  files with the system linker instead of `--exec`
- `run_dfvm_tests.sh`: DFVM assembly, bytecode, the interpreter, machine
  code and WebAssembly; it also checks that `rt_text` is up to date
- `run_examples.sh`, `run_cross_compile.sh`: every program in
  `examples/`, here and for the other systems. `examples.expect` has the
  exit status and the output of each; a new example needs its line there
- `run_graph_tests.sh`: the graph of a program (`--emit-graph`), its
  viewer and its editor, `tools/graphview` (the tests of the viewer and
  of the edits need deno)
- `run_vec_tests.sh`, `run_kernel_tests.sh`: vector kernels, kernel
  functions and register functions (the machine code of a `.func` with
  its values in registers, against `--registers=0`); `run_web_tests.sh`
  (needs deno); `run_ios_tests.sh` (macOS); `run_gemma_check.sh`;
  `run_qemu_tests.sh`
- `lib/tests/run.sh` (libraries), `dfvm/daemon/tests/run.sh` (dfvmd)
- `examples/zkp/tests/run.sh`: the zero-knowledge proofs of `examples/zkp`
  against a second implementation in Python
- `docs/guide/check_samples.py`: every program of the developer guide
  (`docs/guide/`); a change of the language, the builtins or `lib/` that
  makes one fail also updates the guide

The bootstrap has its own tests: `make -C bootstrap test test_ir
test_dfir` and `bootstrap/tests/run_examples.sh` (macOS).

## Code style

- C (`bootstrap/`): GNU coding standards, 4-space indentation.
- alang: 4-space indentation, `snake_case`. `parser.al` and `dfvm_as.al`
  are compiled by the C bootstrap as well, so they use only what it
  knows: `let` with a type and a value, `mut NAME = ...` for every
  assignment, results named in the signature (`fn f(a: i64) (r: i64)`),
  memory through `__mem_load`, `__mem_store`, `__byte_load`,
  `__byte_store`. The self-hosting compiler checks their types: a
  parameter that is a text is a `string`, and `s + 0` is its address (the
  bootstrap has no `i64(s)`). The bootstrap has no block scope, so a
  name has one meaning in a function. Text is compared with `__str_eq`
  or by its bytes, not with `==`, which the bootstrap does on addresses.
- Each part of `parser.al` and `dfvm_as.al` starts with a line
  `// === NAME ===`; the comment at the top of each file lists them.

- Never let the compiler skip what it does not know: every part of the
  parser ends in `unexpected` or `expect_op`. New syntax gets a test that it
  works and one for the message when it is wrong.
- Types are found in one pass over the nodes, `=== Names and types ===`
  (`ck_program`), before anything is written; the part that writes DFVM
  asks `ty_at(node)`. A new kind of node gets its case in both.
- `__mem_store(g_ast_X + node * 8, f())` is wrong when `f` can add nodes,
  since the table may move: use `put_val`, `put_a`, `put_b`, ...
- The text of numbers is in `dfvm_rt.al` between two marks;
  `dfvm_rt_embed.sh` copies it into `parser.al` for the interpreter.
- A global that is used above its part is declared at the top of
  `parser.al`: the C bootstrap wants it declared before its first use.

## Boundaries

- Use the `tmp` directory as a working directory when creating temporary
  files.
