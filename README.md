# alang

<div align="center">

**A data flow programming language with self-hosting compiler**

Functions · Coroutines · Graph Pipelines · No libc dependency

</div>

---

## What is alang?

alang is a data flow programming language that compiles to native machine
code (aarch64, x86-64) via a custom IR called **DFIR** (Data Flow IR).
It features:

- **Functions** — typed parameters, multiple returns, recursion
- **Coroutines** — stackful, with `yield`/`await` and multi-port support
- **Data flow pipelines** — `source |> map |> filter |> reduce |> sink`
- **Closures** — `|x| x * 2`, callable via `__call_fn`
- **Channels** — buffered, ring-buffer based, with cooperative scheduler
- **Enums & pattern matching** — algebraic data types with tuple variants
- **Self-hosting compiler** — written in alang, bootstrapped from C
- **DFVM** — portable bytecode VM with interpreters in C, Swift, WASM, Rust
- **No libc dependency** — direct syscalls (macOS, Linux, FreeBSD)

## Quick Start

### Hello World

```alang
fn main() (r: i32) {
    println("Hello, World!")
    mut r = 0
}
```

### Build the Bootstrap Compiler

```bash
git clone https://github.com/yourname/alang.git
cd alang
cd bootstrap && make
```

### Compile and Run

```bash
# Compile
./bootstrap/minica_test_build examples/simple1.al out.o --aarch64 --mach-o

# Link
/Library/Developer/CommandLineTools/usr/bin/ld \
    -arch arm64 -platform_version macos 14.0 14.0 \
    -o program out.o bootstrap/runtime_lib.o \
    -l System -syslibroot /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk \
    -e _main

# Run
./program
```

### Compile with the Self-Hosting Compiler

Once the bootstrap has built the self-hosting compiler (see
[Self-Hosting](#self-hosting)), no other tool is needed: `--exec` makes it
write a complete executable, with no linker, SDK or C library.

```bash
# macOS (arm64): signed Mach-O executable
/tmp/L1 examples/simple1.al program --exec
./program

# Linux: static ELF executable
/tmp/L1 examples/simple1.al program --target=linux --x86-64 --exec

# Cross-compile for macOS with a compiler that runs on Linux
/tmp/L2 examples/simple1.al program --target=macos --exec
```

### Run the Test Suite

```bash
cd bootstrap
make test           # unit tests
make test_ir        # IR tests (22 tests)
make test_dfir      # DFIR tests (3 tests)
sh tests/run_examples.sh   # example tests (59 tests)
```

## Project Structure

```
alang/
├── bootstrap/          # Bootstrap compiler (C)
│   ├── compiler.c      # AST → DFIR compiler
│   ├── optimize.c      # DFIR optimizer (const fold, DCE, inline, ...)
│   ├── ir.c            # DFIR data structures
│   ├── runtime.c       # Runtime helpers (string builtins)
│   ├── arch/
│   │   ├── aarch64/    # aarch64 backend
│   │   └── x86-64/     # x86-64 backend
│   ├── ld/
│   │   ├── mach-o/     # Mach-O linker (macOS)
│   │   └── elf/        # ELF linker (Linux)
│   └── tests/          # Test suite
├── selfhost/
│   ├── parser.al       # Self-hosting compiler (~12,000 lines)
│   ├── dfvm_as.al      # DFVM assembler (DFVM assembly -> bytecode or object files)
│   ├── dfvm_rt.al      # Builtins of DFVM machine code that are written in alang
│   └── tests/          # Self-hosting tests
├── dfvm/
│   ├── ASSEMBLY.md     # DFVM assembly text format
│   ├── dfvm.c          # C interpreter
│   ├── dfvm_wasm.c     # WebAssembly interpreter
│   ├── swift/          # Swift interpreter (iOS)
│   └── rust/           # Rust interpreter
├── examples/           # 100+ example programs
├── DFIR.md             # DFIR specification
├── SYNTAX.md           # EBNF grammar
└── docs/               # Additional documentation
```

## Architecture

```
.al source
    │
    ▼
┌──────────────┐
│ Bootstrap (C) │ ──► DFIR ──► aarch64/x86-64 ──► Mach-O/ELF
└──────────────┘
    │
    ▼ (compiles parser.al)
┌──────────────────┐
│ Self-hosting (al) │ ──► DFIR ──► aarch64/x86-64 ──► Mach-O/ELF
└──────────────────┘
    │
    ▼ (also supports)
┌──────────┐
│ DFVM BC  │ ──► C / Swift / WASM / Rust interpreter
└──────────┘
    ▲
    │ DFVM assembler (selfhost/dfvm_as.al) ──► Mach-O/ELF object files ──► system linker
    │                                      └─► machine code in memory, run at once (--run)
┌───────────────┐
│ DFVM assembly │ ◄── self-hosting compiler, --emit-dfvm-asm
└───────────────┘
```

The DFVM assembly path is being built out: the self-hosting compiler writes
DFVM assembly text and a separate assembler, also written in alang, turns
it into bytecode or into Mach-O/ELF object files with aarch64 or x86-64
machine code for the system linker. Object files cover the instructions,
memory access, system calls and the print builtins so far, which is enough
for the compiler and the assembler to build themselves this way. With
`--run` the assembler is a just-in-time virtual machine: it translates a
program to machine code in memory and runs it at once, with no file and no
linker. The format is described in [dfvm/ASSEMBLY.md](dfvm/ASSEMBLY.md).

## Self-Hosting

alang's compiler is self-hosting: the compiler is written in alang itself.
The bootstrap C compiler compiles the self-hosting compiler, which then
compiles itself. The **fixed point** is verified when the compiler compiling
itself twice produces byte-identical output:

```bash
# L1 = bootstrap compiles parser.al   (C toolchain and linker: this step only)
# L2 = L1 compiles parser.al --exec   (the compiler writes the executable itself)
# L3 = L2 compiles parser.al --exec
# Fixed point: L2 == L3 (byte-identical executables)
./selfhost/tests/run_fixed_point.sh
```

After the bootstrap step the self-hosting compiler depends on nothing but
itself. It emits machine code, the executable file format (Mach-O or ELF)
and, on macOS, the ad-hoc code signature that the system requires,
including its own SHA-256. macOS itself still loads `dyld` and `libSystem`
into every process, but compiled programs call nothing in them.

The compiler and the DFVM assembler also build themselves through DFVM
assembly, object files and the system linker, and reach a fixed point
there too:

```bash
# parser.al, dfvm_as.al ──► DFVM assembly ──► object files ──► ld ──► parser, dfvm-as
# Round 2 repeats this with the two programs round 1 made.
# Fixed point: the assembly and the object files of both rounds are identical,
# and the compiler built through DFVM compiles parser.al to the same
# executable as the compiler built directly.  So does the compiler when the
# assembler runs it from memory (dfvm-as parser.dfasm --run ...).
./selfhost/tests/run_dfvm_fixed_point.sh
```

## Documentation

- [Language Reference & Tutorial](docs/design/14-language-reference.md)
- [DFIR Specification](DFIR.md)
- [Syntax (EBNF)](SYNTAX.md)
- [Implementation Status](docs/design/12-implementation-status.md)
- [Design Documents](docs/design/)

## Supported Platforms

| Platform | Architecture | Status |
|----------|-------------|--------|
| macOS    | aarch64     | ✅ Full (native + self-hosting) |
| macOS    | x86-64      | ✅ Full |
| Linux    | aarch64     | ✅ Full (QEMU verified) |
| Linux    | x86-64      | ✅ Full (QEMU verified + self-hosting) |
| FreeBSD  | aarch64     | ✅ Syscall support |
| FreeBSD  | x86-64      | ✅ Syscall support |
| iOS      | aarch64     | ✅ Via DFVM (Swift interpreter) |
| Browser  | WASM        | ✅ Via DFVM (WASM interpreter) |

## Test Results

| Suite | Count | Status |
|-------|-------|--------|
| Unit tests | 120/120 | ✅ |
| DFVM tests | 178/178 | ✅ |
| Example tests | 59/59 | ✅ |
| IR tests | 22/22 | ✅ |
| QEMU tests | 58/58 | ✅ |
| **Total** | **437/437** | ✅ |

## License

MIT License — see [LICENSE](LICENSE).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
