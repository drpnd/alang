# Contributing to alang

Thank you for your interest in contributing to alang! This document covers
everything you need to get started.

## Prerequisites

- **macOS** on arm64 with the Xcode Command Line Tools: the seed is built
  there the first time, from the C bootstrap at the tag `c-bootstrap`
  (`cc`, `yacc`, `flex`, `ld`), or Linux or FreeBSD with a seed, or a
  compiler and an assembler, that a Mac wrote for them (see below)
- **Python 3** (for test scripts and code generation helpers)
- **QEMU** (optional, for cross-architecture testing)
- **deno** (optional, for the WebAssembly tests)

## Getting Started

### 1. Clone and Build

```bash
git clone https://github.com/yourname/alang.git
cd alang
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp
```

The clone must have the tags: the seed is built from one
(`selfhost/seed.sh`, `selfhost/SEED`).

### 2. Run Tests

The suites of the self-hosting compiler and the DFVM assembler are the
scripts in `selfhost/tests/` (see README.md, "Run the Test Suites").
`./selfhost/tests/run_all.sh` runs all of them and prints one line of
result for each; `--quick` leaves out the slow ones, and
`run_all.sh language lib` runs the two that are named.
Without `ALANG_COMPILER` and `DFVM_AS` they build the two programs with
the seed. On Linux and FreeBSD, copy a seed there that
`selfhost/seed.sh --target=linux --x86-64` (and so on) wrote on a Mac,
into the same place under `~/.cache/alang/seed`, or set
`ALANG_COMPILER` and `DFVM_AS` to a compiler and an assembler that run
there, for example ones that `dfvm-as --exec --target=linux --x86-64`
wrote on another machine.

All tests should pass before submitting a PR. CI
(`.github/workflows/ci.yml`) runs the fixed point and the main suites on
every push and pull request, on macOS and Linux. Each suite runs through
`.github/ci-step.sh`, which puts its counts, or its FAIL lines and the
end of its output, in an annotation of the run: the page of the run shows
them also to those who are not signed in to GitHub, who cannot see the
logs.

### 3. Verify Self-Hosting Fixed Point

If you modify the self-hosting compiler (`selfhost/parser.al` and the
files of `selfhost/parser/`), the DFVM assembler (`selfhost/dfvm_as.al`
and the files of `selfhost/dfvm_as/`) or its runtime
(`selfhost/dfvm_rt.al`), verify the fixed point. `selfhost/README.md` is
a map of their source: what is in which file, and how to add a word, a
kind of node, a builtin or an error message.

```bash
cd ~/projects/alang
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp
```

The script does these steps:

```bash
# The seed: the compiler and the assembler of the tag in selfhost/SEED,
# built once by that commit's own fixed point (from its seed, and so on
# back to the C bootstrap at the tag c-bootstrap) and kept in
# ~/.cache/alang/seed
S=$(selfhost/seed.sh)

# L1 and A1: the seed builds the compiler and the assembler of this source
$S/parser selfhost/parser.al  L1.dfasm && $S/dfvm-as L1.dfasm L1 --exec
$S/parser selfhost/dfvm_as.al A1.dfasm && $S/dfvm-as A1.dfasm A1 --exec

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

The compiler and the assembler may use only what the seed's compiler
knows. To use a newer feature of the language in them, first commit it
in the compiler, tag that commit, and name the tag in `selfhost/SEED`.

After a change to `selfhost/dfvm_rt.al`, run `selfhost/dfvm_rt_embed.sh`
to put the new text into the assembler
(`selfhost/dfvm_as/runtime_text.al`).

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
   `run_dfvm_tests.sh`), `examples/`, `lib/tests/` or `dfvm/daemon/tests/`
5. **Run all tests** — they must pass
6. **Verify self-hosting fixed point** if you modified the compiler, the assembler or `dfvm_rt.al`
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

### alang Code (selfhost/, lib/, examples/)

- 4-space indentation
- `snake_case` for functions and variables, capitals for constants
- `let` for a new variable, `mut` for reassignment
- `const NAME = VALUE` for a number that means something, instead of the
  bare number; in the compiler and the assembler the constants are in
  `selfhost/parser/names.al` and `selfhost/dfvm_as/names.al`
- `else if` for a choice between several cases
- Never use `coro` as a variable name (it is a keyword)

### Test Code

- Place a small example program in the folder of its topic in
  `examples/lang/` (`examples/README.md` lists them);
  `selfhost/tests/run_examples.sh` builds and runs every one of them
- A new example gets its line in `selfhost/tests/examples.expect`, under
  its path in `examples/` (`lang/basics/arith`): its exit status and its
  output
- A larger example (a server, an app, a program with options) gets a
  folder of its own in `examples/`, with a README and, where it can be
  checked, `tests/run.sh`
- Test programs should return 0 on success
- Include expected output as a comment

## Project Structure

| Directory | Description |
|-----------|-------------|
| `selfhost/` | Self-hosting compiler, DFVM assembler and its runtime, in alang; the seed (`seed.sh`, `SEED`) |
| `selfhost/tests/` | Test suites of the self-hosting compiler and the assembler |
| `dfvm/` | DFVM format, the daemon `dfvmd` |
| `lib/` | Libraries in alang |
| `web/`, `ios/` | Hosts of alang programs in a page and in an iOS app |
| `examples/` | Example programs: `lang/` (small programs by topic), `llm/`, and the apps (`examples/README.md`) |
| `tools/` | graphview: the graph of a program, viewer and editor |
| `.github/workflows/` | CI on macOS and Linux |

## Key Constraints

1. **No libc dependency** — the self-hosting compiler uses direct syscalls,
   by name (`__os_write`, ...); the DFVM assembler writes the numbers of
   the target (macOS, Linux, FreeBSD).  Only iOS, and macOS with
   `--libc`, go through the C library.
2. **Own IR, not LLVM** — the compiler writes DFVM assembly, and the
   DFVM assembler writes the machine code
3. **The seed** — the compiler and the assembler use only what the
   compiler of the tag in `selfhost/SEED` knows
4. **`coro` is a keyword** — never use it as an identifier

## Communication

- **Issues**: GitHub Issues for bugs and feature requests
- **Pull Requests**: GitHub PRs for code contributions
- **Discussions**: GitHub Discussions for questions and design talk

## License

By contributing, you agree that your contributions will be licensed under
the MIT License.
