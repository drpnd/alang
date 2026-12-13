# Contributing to alang

Thank you for your interest in contributing to alang! This document covers
everything you need to get started.

## Prerequisites

- **macOS** with Xcode Command Line Tools (for aarch64/Mach-O)
- **Python 3** (for test scripts and code generation helpers)
- **QEMU** (optional, for x86-64 cross-architecture testing)
- **Rust** (optional, for DFVM Rust interpreter)
- **Swift** (optional, for DFVM Swift interpreter)

## Getting Started

### 1. Clone and Build

```bash
git clone https://github.com/yourname/alang.git
cd alang
cd bootstrap && make
```

### 2. Run Tests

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

# x86-64 tests via QEMU (if QEMU is installed)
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
4. **Add tests** in `bootstrap/tests/` or `examples/`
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
- No forward references — define functions before use
- Keep nesting depth ≤ 12 levels (bootstrap compiler limit)
- Never use `coro` as a variable name (it is a keyword)

### Test Code

- Place example tests in `examples/`
- Update `bootstrap/tests/run_examples.sh` with new test entries
- Test programs should return 0 on success
- Include expected output as a comment

## Project Structure

| Directory | Description |
|-----------|-------------|
| `bootstrap/` | Bootstrap compiler in C (flex/bison) |
| `bootstrap/arch/` | ISA-specific backends (aarch64, x86-64) |
| `bootstrap/ld/` | Linkers (Mach-O, ELF) |
| `bootstrap/tests/` | Test suite and test runner scripts |
| `selfhost/` | Self-hosting compiler in alang |
| `dfvm/` | DFVM interpreters (C, Swift, WASM, Rust) |
| `examples/` | Example programs (100+) |
| `docs/` | Documentation |

## Key Constraints

1. **No libc dependency** — the self-hosting compiler uses direct syscalls,
   by name (`__os_write`, ...); the DFVM assembler writes the numbers of
   the target (macOS, Linux, FreeBSD)
2. **DFIR, not LLVM** — alang uses its own custom IR
3. **No forward references** — functions must be defined before called
4. **Nesting limit** — the bootstrap compiler has a ~12-level nesting limit
5. **`coro` is a keyword** — never use it as an identifier

## Communication

- **Issues**: GitHub Issues for bugs and feature requests
- **Pull Requests**: GitHub PRs for code contributions
- **Discussions**: GitHub Discussions for questions and design talk

## License

By contributing, you agree that your contributions will be licensed under
the MIT License.
