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

If you modify the self-hosting compiler (`selfhost/parser.al`), verify
the fixed point:

```bash
cd ~/projects/alang

# L1: bootstrap compiles parser.al. This is the only step that needs the
# C toolchain and the system linker.
./bootstrap/minica_test_build selfhost/parser.al /tmp/L1.o --aarch64 --mach-o
ld -arch arm64 -platform_version macos 14.0 14.0 -o /tmp/L1 /tmp/L1.o \
   -l System -syslibroot /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk -e _main

# L2: L1 compiles parser.al straight to a signed executable (no linker)
/tmp/L1 selfhost/parser.al /tmp/L2 --exec

# L3: L2 compiles parser.al
/tmp/L2 selfhost/parser.al /tmp/L3 --exec

# Verify fixed point
cmp /tmp/L2 /tmp/L3 && echo "✅ Fixed point verified"
```

`selfhost/tests/run_fixed_point.sh` runs these steps (through L4) for you.

With `--exec` the self-hosted compiler writes the complete executable
itself: Mach-O with an ad-hoc code signature on macOS, static ELF on
Linux. Nothing but the compiler is needed after L1. Without `--exec` it
still writes a relocatable object for a system linker.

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
6. **Verify self-hosting fixed point** if you modified `parser.al`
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

1. **No libc dependency** — the self-hosting compiler uses direct syscalls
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
