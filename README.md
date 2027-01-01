# alang

<div align="center">

**A data flow programming language with self-hosting compiler**

Functions · Coroutines · Graph Pipelines · No libc dependency

</div>

---

## What is alang?

alang is a data flow programming language that compiles to native machine
code (aarch64, x86-64), WebAssembly and iOS. The self-hosting compiler
writes **DFVM assembly**, and the DFVM assembler turns that into machine
code.
It features:

- **Functions** — typed parameters, multiple returns, recursion
- **Coroutines** — stackless (state in a frame on the heap), with `yield`/`await` and multi-port support
- **Graphs** — `graph main { source("stdin") |> parse |> filter(|x| x > 3) |> sink("stdout") }`: coroutines (with channels, or with `yield` and results `stream<T>`), functions, routes and the parts of `lib/graph.al` as nodes, channels of any type as edges (numbers, strings, structs, slices), graphs inside graphs, and `spawn NAME`, a new coroutine or graph for every value (one for every connection of a server)
- **A graph viewer and editor** — `tools/graphview` draws the graphs, coroutines and channels of a program in a browser, writes edits of the graphs back into the source, and runs the program and shows what each node and edge does while it runs
- **Structs** — values that are copied as a whole, in variables, slices, enum variants and channels; `*T`, `make(T)` and `free(p)` for lists and trees
- **Regions** — `region { ... }` gives back all that was made in it at its end; the compiler checks that none of it leaves the block
- **Closures** — `|x| x * 2`, callable via `__call_fn`
- **Channels** — buffered, ring-buffer based, with cooperative scheduler
- **Enums & pattern matching** — `match` on variants, numbers, characters and strings, as a statement or for its value
- **A strict compiler** — what it does not know is an error with the file and the line, never a guess
- **Checked types** — whole numbers of 8 to 64 bits with and without a sign, `f32`, `f64`, `bool`, `string`, slices, channels; a division by zero or an index outside a slice ends the program with the file and the line, on every target
- **Self-hosting compiler** — written in alang, built from the compiler of an earlier commit (the seed); the C bootstrap that began the chain is kept at the tag `c-bootstrap`
- **DFVM** — one assembly for every target, also as bytecode with an interpreter in the compiler
- **No libc dependency** — direct syscalls (macOS, Linux, FreeBSD)
- **Web apps** — WebAssembly modules that call JavaScript and are called by it, with a library for the page
- **iOS apps** — object files for iPhone and the iOS simulator that call C and Swift and are called by them, with a Swift package that draws the screen

## Quick Start

The [quick start](docs/guide/quickstart.md) of the developer guide takes
you from a clone to a program, a project and a graph of your own in about
fifteen minutes. The guide and the manual are also HTML pages:
`python3 docs/guide/make_html.py` writes them, and `install.sh` puts them
into `~/.alang/doc`.

### Hello World

```alang
fn main() (r: i32) {
    println("Hello, World!")
    mut r = 0
}
```

### Build the Compiler and the Assembler

```bash
git clone https://github.com/drpnd/alang.git ~/src/alang
cd ~/src/alang
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp
export PATH="/tmp/alang-fp/g1:$PATH"     # parser and dfvm-as
```

The same steps work on macOS (arm64), Linux (x86-64) and FreeBSD (amd64,
arm64). The first time, the script gets the seed (`selfhost/seed.sh`):
the compiler and the assembler of the commit at the tag that
`selfhost/SEED` names, which build those of this checkout.

- **macOS**: the seed is built from source. The chain starts at the tag
  `c-bootstrap`, the last commit with the C bootstrap, so the first build
  needs the Xcode Command Line Tools (`cc`, `yacc`, `flex`, `ld`) and the
  tags of the repository.
- **Linux and FreeBSD**: the C bootstrap writes programs for macOS only,
  so the seed is downloaded once from the
  [release of that tag](https://github.com/drpnd/alang/releases) (with
  `curl`, `wget` or `fetch`), and each of its files is checked against
  the hashes in `selfhost/SEED.sha256`. CI checks on every push that this
  seed builds the same compiler and assembler, byte for byte, as the seed
  that a Mac builds from C.

Later builds take the seed from `~/.cache/alang/seed`. Without a network,
copy a seed there that a Mac wrote (`selfhost/seed.sh --target=linux
--x86-64`), or give the tools in `ALANG_COMPILER` and `DFVM_AS` (see
[Self-Hosting](#self-hosting) and
[docs/guide/install.md](docs/guide/install.md)).

### Compile with the Self-Hosting Compiler

The self-hosting compiler writes DFVM assembly text, and the DFVM
assembler makes the program from it. Once the seed has built the two
(see [Self-Hosting](#self-hosting)), no other tool is needed: `--exec`
makes the assembler write a complete executable, with no linker, SDK or C
library.

```bash
# macOS (arm64): signed Mach-O executable
parser examples/lang/basics/simple1.al program.dfasm
dfvm-as program.dfasm program --exec
./program

# Linux or FreeBSD: static ELF executable for the machine dfvm-as runs on
parser examples/lang/basics/simple1.al program.dfasm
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
of Life; `python3 -m http.server -d OUT` serves it. `--app notes` builds
a page that talks to a server written in alang too
([examples/net](examples/net/README.md)), with requests and a WebSocket. `extern fn` and
`export fn` connect a program with JavaScript of your own (see
[SYNTAX.md](SYNTAX.md), "Functions of the host", and
[dfvm/ASSEMBLY.md](dfvm/ASSEMBLY.md), "The web").

### Make an iOS App

With `--target=ios` (or `--target=ios-simulator`) the assembler writes an
object file that goes into an app with Swift. The library `lib/ios.al`
gives the program the screen, and the Swift package `ios/AlangKit` draws
it with the controls of SwiftUI (lists, fields, switches, pickers,
screens, alerts, and a canvas for drawing), so VoiceOver and dark mode
work as in any app:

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
ios/alang-app.sh hello.al out                  # out/Hello.app, for the simulator
xcrun simctl install booted out/Hello.app && xcrun simctl launch booted org.alang.hello
python3 ios/alang-xcode.py --team TEAM . hello.al   # Hello.xcodeproj, for an iPhone
```

The Xcode project compiles the program, links it with the package and
is signed by Xcode with your team (a free Personal Team is enough for
your own iPhone). `bash examples/ios/build.sh --app gallery` starts the
example Gallery in the booted simulator (`--device`: on the connected
iPhone; `--upload`: to App Store Connect, for TestFlight); `--app notes` is an app that talks to a server
([examples/net](examples/net/README.md)). A program also gets the events
of the app's life (started in the background for a remote notification,
background tasks, the network's changes), and a notification service
extension runs a program of its own without a screen; the scripts take
the app's Info.plist keys and entitlements. `extern fn` and `export fn`
are functions of C there (see [dfvm/ASSEMBLY.md](dfvm/ASSEMBLY.md),
"iOS", and [docs/guide/hosts.md](docs/guide/hosts.md#ios)).

Pages and apps sign their users in with passkeys: `lib/passkey.al` is
the server's side of WebAuthn (the options, and the checks of what the
browser or iOS answers), and `web_passkey_create`, `web_passkey_get` of
`lib/web.al` and `ios_passkey_create`, `ios_passkey_get` of `lib/ios.al`
ask the user. [examples/passkey](examples/passkey/README.md) is a server
with a page and an iOS app.

`parser` and `dfvm-as` are the two programs that
`selfhost/tests/run_fixed_point.sh WORKDIR` leaves in `WORKDIR/g1`.

### Ask a Language Model, and Give It Tools

`lib/llmc.al` is a client of the servers of language models (the chat
completions of OpenAI, which llama.cpp, vLLM, Ollama and the Gemma engine
of this repository speak, and the Messages API of Anthropic),
`lib/agent.al` lets a model call functions of the program, and
`lib/bot.al` puts such agents in front of people: on a terminal, over
HTTP and WebSocket, with a chat page.

```alang
import "lib/bot.al"

let g_llm: *Llm = 0

fn helper(session: string) (r: *Agent) {
    let a = Agent::new(g_llm)
    a.system("You are the help desk of the library. Answer briefly.")
    a.tool("opening_hours", "When the library is open. Call this when the user asks about opening hours.", "",
        |args: *ToolArgs, out: *Buf| (ok: bool) {
            buf_str(out, "Monday to Saturday, 9:00 to 20:00")
            mut ok = true
        })
    mut r = a
}

fn main() (r: i64) {
    mut g_llm = Llm::openai("http://127.0.0.1:8080/v1", "", "gemma-4")
    let bot = Bot::new(helper)
    mut r = bot.serve("127.0.0.1", 8090)        // http://127.0.0.1:8090/ in a browser
}
```

[examples/agent](examples/agent/README.md) has an assistant for the
terminal, a bot server and two agents as nodes of a graph, and says how
to run them with a model on this machine; the calls are in
[the guide](docs/guide/libraries.md#agents-and-bots).

The chats on the terminal (the assistant, `--chat` of the language
models, the mail agent) read with `lib/lineedit.al`, a line editor with
the keys of a shell: the arrows and the keys of Emacs, Up and Ctrl-R for
what was typed before, Alt-Enter or a pasted text for a message of
several lines, and Ctrl-C, which stops an answer and not the program
([the guide](docs/guide/libraries.md#the-terminal-a-line-with-keys)).

[examples/mailagent](examples/mailagent/README.md) is an agent with a
job: it reads a mailbox over IMAP, lets a model (Gemma 4 E4B-it on this
machine, or any other) write a summary of every mail, and keeps the list
of what the mail asks of its reader, with the day each task is due and
the mail that settled it (`lib/mailagent.al`, `lib/mailtext.al`).
`bash examples/mailagent/demo.sh` runs it on a mailbox of example mails.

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

### Keep Data as Objects

`lib/store.al` is a store of objects that never change, each named by
the BLAKE3 hash of its bytes: a blob (the elements of a slice, a file)
or a tree of named references. A reference is five numbers, `view()`
maps an object read-only, and a name moves from one object to another
only by compare-and-swap. `dfvm-store` is the store from the shell; with
`--link` it takes a model of 16 GB in without a second copy, and
`lib/llm` runs it by its name
([the guide](docs/guide/libraries.md#the-store-objects-and-names)). The
store is a library of the program on its machine, as files are: a graph
over daemons uses it, and its files and sockets, on the machine that
starts the graph, and sends the other hosts data to compute
([the store stays here](docs/guide/distributed.md#the-store-stays-here)).

```bash
dfvm-store put results/ --name runs/today      # a folder as a tree
dfvm-store ls runs/today
dfvm-store put --link ~/models/gemma-4-E4B-it --name models/gemma4-e4b-it
gemma4_fast store:models/gemma4-e4b-it --chat
```

A graph uses the store by itself. A node that says `memo` does not do a
call again that it did before, in this run or an earlier one (on other
hosts the machine that starts the graph keeps the calls, so no host does
one twice), and a sink gives the results of a run a name that moves in
one step when the graph has ended well
([the store in a graph](docs/guide/libraries.md#the-store-in-a-graph-sources-sinks-and-memo);
`examples/store`):

```alang
graph main {
    tiles = chan<Tile>(8)
    sums = chan<f64>(8)
    failed = chan<string>(4)
    rows(48) |> render[0, ordered, memo] |> (tiles, failed)   // rendered once
    tiles |> brightness |> (sums, failed)
    sums |> sink("store:runs/brightness")                     // one swap at the end
    failed |> sink("stdout")
}
```

### Mount a File System

`lib/fuse.al` makes a program a file system in user space (FUSE): what
other programs do under its mount point comes to the program's functions
(`getattr`, `readdir`, `read`, `write`, `mkdir`, `rename`, ...), named by
the path of the file. On Linux and FreeBSD the library speaks the
kernel's protocol on `/dev/fuse` itself; on macOS a small relay mounts
with macFUSE or FUSE-T.

```bash
parser examples/fuse/memfs.al memfs.dfasm && dfvm-as memfs.dfasm memfs --exec
mkdir -p /tmp/m && ./memfs /tmp/m &       # a file system in memory
echo hello > /tmp/m/a.txt && ls -l /tmp/m
fusermount3 -u /tmp/m                     # umount /tmp/m on macOS and FreeBSD
```

See [examples/fuse](examples/fuse/README.md) and the guide,
[file systems in user space](docs/guide/libraries.md#file-systems-in-user-space-fuse).

### Compute on Apple's GPU

`lib/mlx.al` gives a program the arrays of MLX on the GPU of a Mac with
Apple silicon (operations, reductions, norms), and kernels of Metal
Shading Language that the program writes in a string. `tools/mlx/build.sh`
builds such a program. It needs MLX's C++ library, which
`tools/mlx/install.sh` builds from its source into `~/.alang/mlx` once
(or `brew install mlx`, `sudo port install mlx`); no Python, to build
or to run.

```bash
bash tools/mlx/install.sh                                                      # MLX, once (a few minutes)
bash tools/mlx/build.sh examples/mlx/matmul.al /tmp/matmul && /tmp/matmul      # TFLOP/s of f32 and TF32
bash tools/mlx/build.sh examples/mlx/mandelbrot.al /tmp/mb && /tmp/mb          # a kernel of Metal
```

See [examples/mlx](examples/mlx/README.md) and the guide,
[Apple's GPU](docs/guide/libraries.md#apples-gpu-mlx-and-metal).

### Compute on NVIDIA's GPUs

`lib/cuda.al` gives a program on Linux an NVIDIA GPU: its memory, modules
of PTX and their kernels, launches in batches. A small relay of C makes
the calls of CUDA's driver for the program, which has no C library;
`tools/cuda/build.sh` builds it with `cc`, no CUDA toolkit. `lib/llm`
runs language models on such a GPU with `--backend cuda` (Gemma 4,
Llama, Mistral, Qwen, Muse Glimmer, from safetensors and GGUF files),
with kernels whose products of 8-bit weights are the CPU engine's to the
last bit.

```bash
bash tools/cuda/build.sh                                       # the relay, once
bash examples/llm/build.sh /tmp/llm && /tmp/llm MODEL --chat --backend cuda
```

See [examples/cuda](examples/cuda/README.md) and the guide,
[NVIDIA's GPUs](docs/guide/libraries.md#nvidias-gpus-cuda).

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
still compiles with it. **Run** builds and runs the program and draws on
its graph what it does: which nodes run and which wait, and for what,
how full each edge is, and how many copies each `spawn` node runs. See
[tools/graphview/README.md](tools/graphview/README.md).

### Run the Test Suites

The suites of the self-hosting compiler and the assembler are in
`selfhost/tests/`. They build the two programs with the seed, or take
them from `ALANG_COMPILER` and `DFVM_AS`. CI
(`.github/workflows/ci.yml`) runs the fixed point and the main suites on
every push, on macOS and Linux.

```bash
./selfhost/tests/run_all.sh            # all of the suites below, one line of result for each
./selfhost/tests/run_all.sh --quick    # the same without the slow ones (dfvmd)
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp   # the self-hosting fixed point
./selfhost/tests/run_tests.sh          # language features
./selfhost/tests/run_dfvm_tests.sh     # DFVM: assembly, bytecode, interpreter, machine code, WebAssembly
./selfhost/tests/run_examples.sh       # every program of examples/lang (examples.expect), its status and its output
./selfhost/tests/run_cross_compile.sh  # the same for macOS, Linux and FreeBSD, aarch64 and x86-64
./selfhost/tests/run_kernel_tests.sh   # kernel functions and register functions (also run_vec_tests.sh: vector kernels)
./selfhost/tests/run_web_tests.sh      # WebAssembly modules (needs deno)
./selfhost/tests/run_ios_tests.sh      # calls between alang and C, the iOS simulator (macOS)
bash lib/tests/run.sh                  # the libraries (among them BLAKE3, the store with dfvm-store, and the store in a graph)
bash lib/tests/run.sh json tls         # the tests of some libraries, by name
bash examples/agent/tests/run.sh       # the agents and the bot of examples/agent, with a server that plays the model
bash examples/mailagent/tests/run.sh   # the mail agent of examples/mailagent, with the IMAP server of examples/mail and a server that plays the model
bash examples/trie/tests/run.sh        # Poptrie and Palmtrie of examples/trie, also against Python
bash examples/fuse/tests/run.sh        # lib/fuse.al without a mount, and memfs and hellofs mounted where FUSE is there
bash examples/mlx/tests/run.sh         # lib/mlx.al on Apple's GPU against NumPy, and examples/mlx (needs MLX)
bash examples/cuda/tests/run.sh        # lib/cuda.al and examples/cuda, and lib/llm's kernels against the CPU's (an NVIDIA GPU)
bash dfvm/daemon/tests/run.sh          # dfvmd and web/dfvm.js
```

## Project Structure

```
alang/
├── selfhost/
│   ├── README.md       # A map of the source: what is in which file, how changes are made
│   ├── parser.al       # Self-hosting compiler (alang -> DFVM assembly): the command line,
│   ├── parser/         #   and its files (lexer, parser, types, DFVM output, checks, ...)
│   ├── dfvm_as.al      # DFVM assembler (DFVM assembly -> bytecode, object files, executables),
│   ├── dfvm_as/        #   and its files (aarch64, x86-64, WebAssembly, file formats, ...)
│   ├── dfvm_rt.al      # Builtins of DFVM machine code that are written in alang
│   ├── seed.sh, SEED   # The seed: the compiler and assembler that build these
│   ├── SEED.sha256     #   and the hashes of the seed that Linux and FreeBSD download
│   └── tests/          # Self-hosting tests (run_all.sh runs all suites)
├── dfvm/
│   ├── ASSEMBLY.md     # DFVM assembly text format
│   ├── daemon/         # dfvmd: runs DFVM programs that come over HTTP
│   ├── control/        # dfvm-control: the control plane of an overlay network of daemons
│   └── store/          # dfvm-store: the store of objects from the shell
├── lib/                # Libraries (lib/README.md is their map): buffers, lists and maps, JSON, a line editor for the terminal, a store of objects named by their hash, sockets, datagrams, HTTP, mail (SMTP, IMAP, mailboxes), LDAP, TLS, QUIC, encrypted connections, language models, agents and bots, an agent that reads mail, processes, file systems in user space (FUSE), Apple's GPU (MLX and Metal), graphs, the page of a web app, the screen of an iOS app
├── web/                # JavaScript that compiles and runs alang programs in a page
├── ios/                # AlangKit (Swift package: the host of an alang program in an iOS app), scripts that build apps and Xcode projects
├── examples/           # Example programs (examples/README.md is their map)
│   ├── lang/           #   small programs of the language, by topic: basics, types, concurrency, graphs, ...
│   ├── llm/            #   language models: llm for every family, gemma4/ (cpu, mlx, plain)
│   └── net/, mail/, ...#   the apps: net, mail, agent, web, ios, graph, playground, mlx, fuse, trie, zkp
├── tools/              # graphview (the graph of a program: viewer, editor and live view), fuse (the relay of lib/fuse.al on macOS), mlx (the bridge of lib/mlx.al to MLX)
├── .github/workflows/  # CI: the fixed point and the suites on macOS and Linux
├── SYNTAX.md           # EBNF grammar
└── docs/               # The developer guide (docs/guide/) and a summary of the x86-64 instruction set
```

## Architecture

```
.al source
    │
    ▼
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
                    └─► DFVM bytecode (--bytecode) ──► the compiler's interpreter (--run-dfvm)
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
written in alang itself. The compiler and the assembler of an earlier
commit, the **seed**, build those of this source once, and from then on
the two build themselves. The **fixed point** is verified when three
generations in a row are byte-identical:

```bash
# seed = the tools of the tag in selfhost/SEED (selfhost/seed.sh)
# L1, A1 = the seed compiles parser.al and dfvm_as.al
# g1 = L1 writes parser.dfasm and dfvm_as.dfasm, A1 --exec writes parser and dfvm-as
# g2 = g1 builds itself the same way, g3 = g2 builds itself
# Fixed point: g1 == g2 == g3 (assembly and executables, byte for byte)
./selfhost/tests/run_fixed_point.sh
```

The seed of a commit is built by that commit's own fixed point, from its
own seed, back to the tag `c-bootstrap`: the last commit with the C
bootstrap (`bootstrap/`, a compiler in C with flex and yacc), where a C
compiler and the system linker build the first L1 and A1 (macOS on arm64
only). `selfhost/seed.sh` does this once and keeps the seed in
`~/.cache/alang/seed`. On Linux and FreeBSD, where the C bootstrap cannot
run, it downloads the seed for the machine from the release of the tag
instead and keeps it only when every file has the hash that
`selfhost/SEED.sha256` names. Two seeds of one tag differ in a few bytes,
the path of the folder they were built in, but they are the same
compiler: CI's Linux job checks the fixed point once from the tools that
the Mac's seed built and once from the downloaded seed, and both write
the same compiler and assembler, byte for byte.

So the compiler may use what the seed's compiler knows, not only what the
C bootstrap knew; to use something newer in the compiler itself, tag a
commit whose compiler knows it, name that tag in `selfhost/SEED`, and,
from one seed of the tag, write `selfhost/SEED.sha256` with
`selfhost/seed.sh --hashes` and make a release of the tag with the files
that `selfhost/seed.sh --pack DIR` writes (`gh release create TAG DIR/*`).

After the first step the two programs depend on nothing but each other. The assembler emits machine code, the executable file format
(Mach-O or ELF) and, on macOS, the ad-hoc code signature that the system
requires, including its own SHA-256. macOS itself still loads `dyld` and
`libSystem` into every process, but compiled programs call nothing in them.

The same script also builds both programs through object files and the
system linker and checks that they write the same files, and runs the
compiler from memory (`dfvm-as parser.dfasm --run ...`) and checks that it
writes the same assembly.

## Documentation

- [Developer guide](docs/guide/README.md): installing the tools and
  `dfvmd`, the language as it is built, the libraries, every target,
  pitfalls, and a template for a new project; every program in it is
  checked ([quick start](docs/guide/quickstart.md),
  [quick reference](docs/guide/quickref.md)); `docs/guide/make_html.py`
  writes it and the manual as HTML pages
- [Syntax (EBNF)](SYNTAX.md)
- [DFVM assembly](dfvm/ASSEMBLY.md): the text format and every instruction
- [Running DFVM programs: the daemon and the page](dfvm/daemon/DAEMON.md)
- [A library for LLM inference](lib/llm/README.md): Gemma 4, GLM-5, Llama,
  Qwen 3.5 and others on the CPU and on Apple's GPU
  ([the program](examples/llm/README.md))
- [Poptrie and Palmtrie](examples/trie/README.md): a routing table and a
  table of ternary keys, with lookups that the assembler interleaves
  when the table is larger than the caches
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
| iOS      | aarch64     | ✅ Compiled (`--target=ios`, `--target=ios-simulator`), through the C library; the simulator verified, signed device builds made, not yet run on a device |

## License

MIT License — see [LICENSE](LICENSE).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).
