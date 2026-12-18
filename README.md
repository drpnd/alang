# alang

<div align="center">

**A data flow programming language with self-hosting compiler**

Functions · Coroutines · Graph Pipelines · No libc dependency

</div>

---

## What is alang?

alang is a data flow programming language that compiles to native machine
code (aarch64, x86-64). The bootstrap compiler goes through a custom IR
called **DFIR** (Data Flow IR); the self-hosting compiler writes **DFVM
assembly**, and the DFVM assembler turns that into machine code.
It features:

- **Functions** — typed parameters, multiple returns, recursion
- **Coroutines** — stackless (state in a frame on the heap), with `yield`/`await` and multi-port support
- **Graphs** — `graph main { source("stdin") |> parse |> filter(|x| x > 3) |> sink("stdout") }`: coroutines, functions, routes and the parts of `lib/graph.al` as nodes, channels of any type as edges (numbers, strings, structs, slices), graphs inside graphs
- **A graph viewer and editor** — `tools/graphview` draws the graphs, coroutines and channels of a program in a browser, and writes edits of the graphs back into the source
- **Structs** — values that are copied as a whole, in variables, slices, enum variants and channels; `*T`, `make(T)` and `free(p)` for lists and trees
- **Regions** — `region { ... }` gives back all that was made in it at its end; the compiler checks that none of it leaves the block
- **Closures** — `|x| x * 2`, callable via `__call_fn`
- **Channels** — buffered, ring-buffer based, with cooperative scheduler
- **Enums & pattern matching** — `match` on variants, numbers, characters and strings, as a statement or for its value
- **A strict compiler** — what it does not know is an error with the file and the line, never a guess
- **Checked types** — whole numbers of 8 to 64 bits with and without a sign, `f32`, `f64`, `bool`, `string`, slices, channels; a division by zero or an index outside a slice ends the program with the file and the line, on every target
- **Self-hosting compiler** — written in alang, bootstrapped from C
- **DFVM** — portable bytecode VM with interpreters in C, Swift, WASM, Rust
- **No libc dependency** — direct syscalls (macOS, Linux, FreeBSD)
- **Web apps** — WebAssembly modules that call JavaScript and are called by it, with a library for the page
- **iOS apps** — object files for iPhone and the iOS simulator that call C and Swift and are called by them, with a Swift package that draws the screen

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
make -C bootstrap minica_test_build
```

### Compile and Run with the Bootstrap Compiler

```bash
# The runtime of the programs that the bootstrap compiles (once)
cc -c bootstrap/runtime.c -o bootstrap/runtime_lib.o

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

The self-hosting compiler writes DFVM assembly text, and the DFVM
assembler makes the program from it. Once the bootstrap has built the two
(see [Self-Hosting](#self-hosting)), no other tool is needed: `--exec`
makes the assembler write a complete executable, with no linker, SDK or C
library.

```bash
# macOS (arm64): signed Mach-O executable
parser examples/simple1.al program.dfasm
dfvm-as program.dfasm program --exec
./program

# Linux or FreeBSD: static ELF executable for the machine dfvm-as runs on
parser examples/simple1.al program.dfasm
dfvm-as program.dfasm program --exec

# For another system: the DFVM assembly is the same for every target,
# and the assembler's options pick one
dfvm-as program.dfasm program --exec --target=macos --aarch64
dfvm-as program.dfasm program --exec --target=linux --x86-64
dfvm-as program.dfasm program --exec --target=freebsd --aarch64

# An object file for the system linker instead of an executable
dfvm-as program.dfasm program.o --object

# Run the program at once from memory, with no file
dfvm-as program.dfasm --run
```

### Make a Web App

With `--target=web` the assembler writes a WebAssembly module. The
library `lib/web.al` gives the program the page:

```alang
import "lib/web.al"

fn main() (r: i64) {
    let button: i64 = web_new("button")
    web_set_text(button, "Hello")
    web_add(web_find("body"), button)
    web_on(button, "click", |e| web_set_text(e, "Hello, World!"))
    mut r = 0
}
```

```bash
parser hello.al hello.dfasm
dfvm-as hello.dfasm hello.wasm --exec --target=web
```

A page starts it with `web/page.js` and `web/alang.js` next to it:

```html
<body><script type="module">
  import { start } from "./page.js";
  start("hello.wasm");
</script></body>
```

`bash examples/web/build.sh OUT` builds an app of some size, Conway's Game
of Life; `python3 -m http.server -d OUT` serves it. `extern fn` and
`export fn` connect a program with JavaScript of your own (see
[SYNTAX.md](SYNTAX.md), "Functions of the host", and
[dfvm/ASSEMBLY.md](dfvm/ASSEMBLY.md), "The web").

### Make an iOS App

With `--target=ios` (or `--target=ios-simulator`) the assembler writes an
object file that goes into an app with Swift. The library `lib/ios.al`
gives the program the screen, and the Swift package `ios/AlangKit` draws
it with SwiftUI:

```alang
import "lib/ios.al"

fn main() (r: i64) {
    let button: i64 = ios_new("button")
    ios_set_text(button, "Hello")
    ios_add(ios_root(), button)
    ios_on(button, "tap", |v| ios_set_text(v, "Hello, World!"))
    mut r = 0
}
```

```bash
parser hello.al hello.dfasm
dfvm-as hello.dfasm hello.o --object --target=ios-simulator
```

The app adds the package and the object file and starts the program with
`Alang.start()`; its screen is `AlangScreen()`. `bash
examples/ios/build.sh` builds Life for iOS without an Xcode project and
starts it in the booted simulator. `extern fn` and `export fn` are
functions of C there (see [dfvm/ASSEMBLY.md](dfvm/ASSEMBLY.md), "iOS").

`parser` and `dfvm-as` are the two programs that
`selfhost/tests/run_fixed_point.sh WORKDIR` leaves in `WORKDIR/g1`.

### Load and Run Programs at Run Time

A page or another program can load DFVM programs while it runs:
`web/dfvm.js` compiles alang in the page and runs the result there as
WebAssembly, or sends it to `dfvmd`, a daemon for aarch64 and x86-64 that
runs it as machine code.

```bash
bash examples/playground/build.sh OUT    # an editor that runs programs on both
python3 -m http.server -d OUT            # or open OUT/playground.html
bash dfvm/daemon/build.sh BIN            # dfvmd and the assembler it needs
BIN/dfvmd                                # its token is in ~/.dfvmd/token
```

Whoever has the token can run programs on the machine of the daemon; read
[dfvm/daemon/DAEMON.md](dfvm/daemon/DAEMON.md) before you let it listen on
a network.

### One Graph over Several Machines

A graph runs on one machine, or with each node where you
want it: on daemons and in pages, connected by its edges.

```
graph main {
    jobs = chan<msg>(16)
    tiles = chan<msg>(16)
    @page/view |> jobs |> @workers[]/compute[0] |> tiles |> @page/draw
}
```

`@workers[]` is a group of hosts. When one of them is lost, the others do
its work, and when it is back it takes part again. A graph can also have a
standby, another daemon that takes it over when the one that started it is
lost: every result still comes once. What goes from daemon to
daemon is encrypted, with ML-KEM next to X25519 as a guard against quantum
computers.

```bash
bash examples/graph/build.sh OUT         # the Mandelbrot set from two daemons and a page
python3 -m http.server -d OUT
```

See [SYNTAX.md](SYNTAX.md), "Graphs", and
[dfvm/daemon/DAEMON.md](dfvm/daemon/DAEMON.md), "Graphs over several
hosts".

### See and Edit the Graph of a Program

```bash
tools/graphview/graphview.sh prog.al prog.html           # a page to look at
tools/graphview/graphview.sh --edit prog.al --open       # a page that edits prog.al
```

The page shows every `graph` block with its nodes, edges and hosts, the
coroutines and threads of the program with the channels between them, and
the calls of each function. With `--edit` you add, connect and remove
nodes, put parts of the library on edges, and move chosen nodes into a
graph of their own; each edit is written to the source when the program
still compiles with it. See
[tools/graphview/README.md](tools/graphview/README.md).

### Run the Test Suites

The suites of the self-hosting compiler and the assembler are in
`selfhost/tests/`. On macOS they build the two programs with the
bootstrap; elsewhere `ALANG_COMPILER` and `DFVM_AS` name a compiler and
an assembler that run on the machine.

```bash
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp   # the self-hosting fixed point
./selfhost/tests/run_tests.sh          # language features
./selfhost/tests/run_dfvm_tests.sh     # DFVM: assembly, bytecode, interpreter, machine code, WebAssembly
./selfhost/tests/run_examples.sh       # every program in examples/, its status and its output
./selfhost/tests/run_cross_compile.sh  # the same for macOS, Linux and FreeBSD, aarch64 and x86-64
./selfhost/tests/run_kernel_tests.sh   # kernel functions and register functions (also run_vec_tests.sh: vector kernels)
./selfhost/tests/run_web_tests.sh      # WebAssembly modules (needs deno)
./selfhost/tests/run_ios_tests.sh      # calls between alang and C, the iOS simulator (macOS)
bash lib/tests/run.sh                  # the libraries
bash dfvm/daemon/tests/run.sh          # dfvmd and web/dfvm.js
```

The bootstrap compiler has tests of its own:

```bash
make -C bootstrap test test_ir test_dfir
sh bootstrap/tests/run_examples.sh     # macOS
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
│   ├── parser.al       # Self-hosting compiler (alang -> DFVM assembly)
│   ├── dfvm_as.al      # DFVM assembler (DFVM assembly -> bytecode, object files, executables)
│   ├── dfvm_rt.al      # Builtins of DFVM machine code that are written in alang
│   └── tests/          # Self-hosting tests
├── dfvm/
│   ├── ASSEMBLY.md     # DFVM assembly text format
│   ├── daemon/         # dfvmd: runs DFVM programs that come over HTTP
│   ├── dfvm.c          # C interpreter
│   ├── dfvm_wasm.c     # WebAssembly interpreter (older; web/dfvm.js runs compiled programs)
│   ├── swift/          # Swift interpreter (iOS)
│   └── rust/           # Rust interpreter
├── lib/                # Libraries: buffers, JSON, sockets, HTTP, encrypted connections, processes, graphs, the page of a web app, the screen of an iOS app
├── web/                # JavaScript that compiles and runs alang programs in a page
├── ios/AlangKit/       # Swift package: the host of an alang program in an iOS app
├── examples/           # 160+ example programs
├── tools/              # graphview (the graph of a program: viewer and editor); dfv (DFIR as a graph) and aldb, built on the bootstrap
├── DFIR.md             # DFIR specification
├── SYNTAX.md           # EBNF grammar
└── docs/               # The developer guide (docs/guide/) and a summary of the x86-64 instruction set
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
    ▼ (compiles parser.al and dfvm_as.al)
┌──────────────────┐     ┌───────────────┐
│ Self-hosting (al) │ ──► │ DFVM assembly │
└──────────────────┘     └───────────────┘
                                 │
                                 ▼
                 DFVM assembler (selfhost/dfvm_as.al)
                    ├─► executable, no linker (--exec): Mach-O arm64, ELF aarch64/x86-64
                    ├─► WebAssembly module (--exec --target=web) ──► browser
                    ├─► Mach-O/ELF object file (--object) ──► system linker
                    ├─► Mach-O object file for iOS (--object --target=ios) ──► app with Swift
                    ├─► machine code in memory, run at once (--run)
                    └─► DFVM bytecode (--bytecode) ──► C / Swift / WASM / Rust interpreter
```

The self-hosting compiler has one output: DFVM assembly text (with `--dfvm`
the same program as DFVM bytecode). A separate assembler, also written in
alang, turns the assembly into aarch64 or x86-64 machine code: a complete
executable, an object file for the system linker, or code in memory that it
runs at once, which makes it a just-in-time virtual machine. The compiler
contains no machine code generator and no file format writer of its own.
The format is described in [dfvm/ASSEMBLY.md](dfvm/ASSEMBLY.md).

## Self-Hosting

alang's compiler is self-hosting: the compiler and the DFVM assembler are
written in alang itself. The bootstrap C compiler builds both once, and
from then on the two build themselves. The **fixed point** is verified
when three generations in a row are byte-identical:

```bash
# L1, A1 = bootstrap compiles parser.al and dfvm_as.al  (C toolchain and linker: this step only)
# g1 = L1 writes parser.dfasm and dfvm_as.dfasm, A1 --exec writes parser and dfvm-as
# g2 = g1 builds itself the same way, g3 = g2 builds itself
# Fixed point: g1 == g2 == g3 (assembly and executables, byte for byte)
./selfhost/tests/run_fixed_point.sh
```

After the bootstrap step the two programs depend on nothing but each
other. The assembler emits machine code, the executable file format
(Mach-O or ELF) and, on macOS, the ad-hoc code signature that the system
requires, including its own SHA-256. macOS itself still loads `dyld` and
`libSystem` into every process, but compiled programs call nothing in them.

The same script also builds both programs through object files and the
system linker and checks that they write the same files, and runs the
compiler from memory (`dfvm-as parser.dfasm --run ...`) and checks that it
writes the same assembly.

The bootstrap compiler has no indirect call, which the assembler needs
only for `--run`, so the bootstrap-built assembler A1 is compiled with a
stand-in for `__call_fn` and cannot run programs from memory. Every later
generation can.

## Documentation

- [Developer guide](docs/guide/README.md): installing the tools and
  `dfvmd`, the language as it is built, the libraries, every target,
  pitfalls, and a template for a new project; every program in it is
  checked ([quick reference](docs/guide/quickref.md))
- [Syntax (EBNF)](SYNTAX.md)
- [DFVM assembly](dfvm/ASSEMBLY.md) and [DFVM instructions](dfvm/Instruction.md)
- [DFIR Specification](DFIR.md) (the IR of the bootstrap compiler)
- [Running DFVM programs: the daemon and the page](dfvm/daemon/DAEMON.md)
- [A library for LLM inference](examples/llm/README.md)
- [Changes](CHANGELOG.md)

The design documents (the language reference, the implementation status
and the design of each part) are kept in a repository of their own.

## Supported Platforms

| Platform | Architecture | Status |
|----------|-------------|--------|
| macOS    | aarch64     | ✅ Full (native + self-hosting) |
| macOS    | x86-64      | ✅ Full |
| Linux    | aarch64     | ✅ Full (QEMU verified) |
| Linux    | x86-64      | ✅ Full (QEMU verified + self-hosting) |
| FreeBSD  | aarch64     | ✅ Self-hosting (FreeBSD 15.1 under QEMU) |
| FreeBSD  | x86-64      | ✅ Self-hosting (FreeBSD 15.1 under QEMU) |
| Browser  | WebAssembly | ✅ Compiled (`--target=web`), one thread, no sockets |
| iOS      | aarch64     | ✅ Compiled (`--target=ios`, `--target=ios-simulator`), through the C library; the simulator verified, a device not yet |

## License

MIT License — see [LICENSE](LICENSE).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
