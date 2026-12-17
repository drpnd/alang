# Contributing to alang

Thank you for your interest in contributing to alang! This document covers
everything you need to get started.

## Prerequisites

- **macOS** with Xcode Command Line Tools (for aarch64/Mach-O; the
  bootstrap step runs there), or Linux or FreeBSD with a compiler and an
  assembler that were built for them (see below)
- **Python 3** (for test scripts and code generation helpers)
- **QEMU** (optional, for cross-architecture testing)
- **deno** (optional, for the WebAssembly tests)
- **Rust** (optional, for DFVM Rust interpreter)
- **Swift** (optional, for DFVM Swift interpreter)

## Getting Started

### 1. Clone and Build

```bash
git clone https://github.com/yourname/alang.git
cd alang
make -C bootstrap minica_test_build
```

### 2. Run Tests

The suites of the self-hosting compiler and the DFVM assembler are the
scripts in `selfhost/tests/` (see README.md, "Run the Test Suites").  On
Linux and FreeBSD, set `ALANG_COMPILER` and `DFVM_AS` to a compiler and
an assembler that run there, for example ones that `dfvm-as --exec
--target=linux --x86-64` wrote on another machine.

The bootstrap compiler has tests of its own:

```bash
cd bootstrap

# Unit tests
make test

# IR tests
make test_ir

# DFIR tests
make test_dfir

# Example tests (compile, link, and run each example)
sh tests/run_examples.sh

# The same on x86-64 (macOS, run with Rosetta 2)
sh tests/run_examples_x86_64.sh
```

All tests should pass before submitting a PR.

### 3. Verify Self-Hosting Fixed Point

If you modify the self-hosting compiler (`selfhost/parser.al`), the DFVM
assembler (`selfhost/dfvm_as.al`) or its runtime (`selfhost/dfvm_rt.al`),
verify the fixed point:

```bash
cd ~/projects/alang
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp
```

The script does these steps:

```bash
# L1 and A1: the bootstrap compiles the compiler and the assembler. This is
# the only step that needs the C toolchain and the system linker. The
# bootstrap does not know the system calls by name (__os_write, ...), so
# both sources get selfhost/bootstrap_os.al at their end, and dfvm_as.al
# also gets a stand-in for __call_fn, because the bootstrap has no
# indirect call.
cat selfhost/parser.al selfhost/bootstrap_os.al > parser_boot.al
cat selfhost/dfvm_as.al selfhost/bootstrap_os.al stand_in.al > dfvm_as_boot.al
./bootstrap/minica_test_build parser_boot.al L1.o --aarch64 --mach-o
./bootstrap/minica_test_build dfvm_as_boot.al A1.o --aarch64 --mach-o
ld ... -o L1 L1.o ; ld ... -o A1 A1.o

# Generation 1: L1 writes DFVM assembly, A1 writes signed executables (no linker)
./L1 selfhost/parser.al  g1/parser.dfasm
./L1 selfhost/dfvm_as.al g1/dfvm_as.dfasm
./A1 g1/parser.dfasm  g1/parser  --exec
./A1 g1/dfvm_as.dfasm g1/dfvm-as --exec

# Generations 2 and 3: the same four commands with the programs of the
# generation before
# Fixed point: every file of g1, g2 and g3 is the same, byte for byte
cmp g1/parser g2/parser && cmp g2/parser g3/parser && echo "✅ Fixed point verified"
```

The compiler writes DFVM assembly text and nothing else. The assembler
writes the complete executable from it with `--exec` (Mach-O with an
ad-hoc code signature on macOS, static ELF on Linux), a relocatable object
for a system linker with `--object`, or runs the program from memory with
`--run`. Nothing but these two programs is needed after L1 and A1.

After a change to `selfhost/dfvm_rt.al`, run `selfhost/dfvm_rt_embed.sh`
to put the new text into `dfvm_as.al`.

## How to Contribute

### Reporting Bugs

Open a GitHub issue with:
1. A clear title describing the problem
2. A minimal reproducer (`.al` source file)
3. Expected vs actual output
4. Compiler version (commit hash)

### Suggesting Features

Open a GitHub issue with the `enhancement` label. Describe:
1. The use case
2. Proposed syntax
3. Any alternatives considered

### Submitting Code

1. **Fork** the repository
2. **Create a branch**: `git checkout -b my-feature`
3. **Write code** following the style guidelines below
4. **Add tests** in `selfhost/tests/` (`run_tests.sh`,
   `run_dfvm_tests.sh`), `examples/` or `bootstrap/tests/`
5. **Run all tests** — they must pass
6. **Verify self-hosting fixed point** if you modified `parser.al`, `dfvm_as.al` or `dfvm_rt.al`
7. **Commit** with a clear message (see format below)
8. **Open a Pull Request**

### Commit Message Format

```
<type>: <short description> (#issue)

<optional longer description>

- Bullet point of key changes
- Another change
```

Types: `Add`, `Fix`, `Refactor`, `Docs`, `Test`, `Optimize`

Examples:
```
Add string concatenation builtin to DFVM (#4)
Fix register spill in aarch64 CALL codegen (#7)
Optimize: add inter-block constant propagation
```

## Code Style

### C Code (bootstrap/)

- Follow GNU coding standards
- 4-space indentation
- `snake_case` for functions and variables
- Use `static` for internal functions
- Comment each function with a brief description

### alang Code (selfhost/parser.al, examples/)

- 4-space indentation
- `snake_case` for functions and variables
- `let` for immutable bindings, `mut` for reassignment
- Keep nesting depth ≤ 12 levels (bootstrap compiler limit)
- Never use `coro` as a variable name (it is a keyword)

### Test Code

- Place example programs in `examples/`; `selfhost/tests/run_examples.sh`
  builds and runs every one of them
- A test for the bootstrap goes into the list of
  `bootstrap/tests/run_examples.sh` with its exit status
- Test programs should return 0 on success
- Include expected output as a comment

## Project Structure

| Directory | Description |
|-----------|-------------|
| `bootstrap/` | Bootstrap compiler in C (flex/bison) |
| `bootstrap/arch/` | ISA-specific backends (aarch64, x86-64) |
| `bootstrap/ld/` | Linkers (Mach-O, ELF) |
| `bootstrap/tests/` | Tests of the bootstrap compiler |
| `selfhost/` | Self-hosting compiler, DFVM assembler and its runtime, in alang |
| `selfhost/tests/` | Test suites of the self-hosting compiler and the assembler |
| `dfvm/` | DFVM format, interpreters (C, Swift, WASM, Rust), the daemon `dfvmd` |
| `lib/` | Libraries in alang |
| `web/`, `ios/` | Hosts of alang programs in a page and in an iOS app |
| `examples/` | Example programs (160+) |
| `tools/` | dfv and aldb, built on the bootstrap |

## Key Constraints

1. **No libc dependency** — the self-hosting compiler uses direct syscalls,
   by name (`__os_write`, ...); the DFVM assembler writes the numbers of
   the target (macOS, Linux, FreeBSD).  Only iOS, and macOS with
   `--libc`, go through the C library.
2. **Own IR, not LLVM** — the bootstrap uses DFIR, the self-hosting
   compiler DFVM assembly
3. **Nesting limit** — the bootstrap compiler has a ~12-level nesting limit
4. **`coro` is a keyword** — never use it as an identifier

## Communication

- **Issues**: GitHub Issues for bugs and feature requests
- **Pull Requests**: GitHub PRs for code contributions
- **Discussions**: GitHub Discussions for questions and design talk

## License

By contributing, you agree that your contributions will be licensed under
the MIT License.
