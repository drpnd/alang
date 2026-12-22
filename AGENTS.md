# AGENTS.md for alang

## Overview

alang is a data flow programming language with a self-hosting compiler.

- `selfhost/`: the self-hosting compiler and the DFVM assembler, written
  in alang.
  - `selfhost/parser.al`: the compiler. It reads alang and writes DFVM
    assembly text (`dfvm/ASSEMBLY.md`), or DFVM bytecode with `--dfvm`;
    `--run-dfvm` runs bytecode in its interpreter; `--emit-graph` writes
    the graph of the program as JSON (`tools/graphview/FORMAT.md`);
    `--emit-vc` writes the claims of its contracts for an SMT solver,
    which `tools/verify/alang-verify` runs (Z3), and `--proofs=FILE`
    builds with the solver's answers (proved checks left out);
    `--verify` runs Z3 itself and builds with its answers.
  - `selfhost/dfvm_as.al`: the DFVM assembler. It writes executables
    (`--exec`, no linker), object files (`--object`), WebAssembly
    (`--exec --target=web`), DFVM bytecode (`--bytecode`), or runs the
    program from memory (`--run`). The `.file` and `.line` lines of the
    compiler become a line table and a handler that reports a crash
    with the file, the line and the calls, and DWARF lines in object
    files (`dfvm/ASSEMBLY.md`, "Crash reports" and "Lines for debuggers
    (DWARF)").
  - `selfhost/dfvm_rt.al`: the builtins of DFVM machine code that are
    written in alang. `selfhost/dfvm_rt_embed.sh` copies their DFVM
    assembly into `dfvm_as.al` (function `rt_text`); run it after every
    change to `dfvm_rt.al`.
  - `selfhost/seed.sh` and `selfhost/SEED`: the seed, the compiler and
    the assembler of the commit at the tag that `SEED` names, which build
    the first compiler and assembler of this source. The tag
    `c-bootstrap` is the last commit with the C bootstrap (`bootstrap/`,
    flex and yacc); there the C compiler builds them, on macOS (arm64)
    only. `seed.sh` builds a seed once and keeps it in
    `~/.cache/alang/seed` (`ALANG_SEED_DIR`).

Other directories: `lib/` (libraries in alang: buffers, JSON, sockets,
HTTP, WebSocket, encrypted connections, processes, graphs, the page of a
web app, the screen of an iOS app), `dfvm/` (the DFVM format and the
daemon `dfvmd` in `dfvm/daemon/`), `web/` (JavaScript for pages),
`ios/AlangKit/` (Swift package), `examples/`, `tools/` (graphview, the
viewer, editor and live view of the graph of a program), `docs/guide/` (the guide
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
- `lib/tests/run.sh` (libraries), `dfvm/daemon/tests/run.sh` (dfvmd)
- `examples/zkp/tests/run.sh`: the zero-knowledge proofs of `examples/zkp`
  against a second implementation in Python
- `docs/guide/check_samples.py`: every program of the developer guide
  (`docs/guide/`), the tests of its project template, and the links of its
  HTML pages (`make_html.py --check`); a change of the language, the builtins or `lib/` that
  makes one fail also updates the guide

## Code style

- alang: 4-space indentation, `snake_case`. `parser.al`, `dfvm_as.al`
  and the text of numbers in `dfvm_rt.al` are compiled first by the
  seed, so they use only what the seed's compiler knows. To use something
  newer there, first make a commit with it in the compiler, tag it, and
  name that tag in `selfhost/SEED`; push the tag before the commit that
  names it (CI builds the seed from the tag at once). The code still keeps to what the C
  bootstrap knew: `let` with a type and a value, `mut NAME = ...` for
  every assignment, results named in the signature
  (`fn f(a: i64) (r: i64)`), memory through `__mem_load`, `__mem_store`,
  `__byte_load`, `__byte_store`, one meaning for a name in a function.
  Follow that style next to such code. The self-hosting compiler checks
  their types: a parameter that is a text is a `string`, and `s + 0` is
  its address. Text is compared with `__str_eq` or by its bytes.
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
  `parser.al`, as the C bootstrap wanted (the compiler itself does not
  need it).

## Boundaries

- Use the `tmp` directory as a working directory when creating temporary
  files.
