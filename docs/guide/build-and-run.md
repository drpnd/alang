# Building and running programs

A program is built in two steps. The compiler turns alang into DFVM
assembly, a text that is the same for every system; the assembler turns
that text into something that runs.

```bash
parser prog.al prog.dfasm          # alang to DFVM assembly
dfvm-as prog.dfasm prog --exec     # DFVM assembly to an executable for this machine
./prog
```

The tools come from [install](install.md). In this chapter `parser` and
`dfvm-as` are the installed tools on the `PATH`.

Contents: [The compiler](#the-compiler) · [The assembler](#the-assembler) ·
[Targets](#targets) · [A project of your own](#a-project-of-your-own) ·
[Arguments, input, output and status](#arguments-input-output-and-status) ·
[Running without a file](#running-without-a-file) ·
[Object files and the linker](#object-files-and-the-linker) ·
[The interpreter](#the-interpreter) · [Speed and size](#speed-and-size)

## The compiler

```
parser [OPTIONS] INPUT.al OUTPUT.dfasm
```

| Option | |
|---|---|
| (none) | write DFVM assembly (`dfvm/ASSEMBLY.md`) |
| `--no-bounds-check` | leave out the checks of slice indexes |
| `--no-div-check` | leave out the checks for a division by zero |
| `--no-contract-check` | leave out the checks of `requires`, `ensures`, `invariant` and `assert` ([contracts](language.md#contracts)) |
| `--emit-graph` | write the graph of the program as JSON instead (`tools/graphview/FORMAT.md`, [debugging](debugging.md#seeing-the-graph-of-a-program)) |
| `--emit-vc` | write the claims of the contracts for an SMT solver instead (SMT-LIB 2; `alang-verify` runs Z3 on them, [contracts](language.md#proving-contracts)) |
| `--proofs=FILE` | the answers of the solver to those claims (`alang-verify PROG.al OUT.dfasm` gives them): a claim that does not hold is an error, the checks of proved ones are left out |
| `--strict-proofs` | with `--proofs` or `--verify`: a claim that is not proved is an error, not a warning |
| `--verify`, `--verify=PATH` | prove the contracts while building: the compiler runs the solver Z3 itself (`PATH`, else `ALANG_SMT`, else `z3` on the `PATH`) and builds with its answers, as `--proofs` does; with `--emit-graph` the graph has what it says of each claim |
| `--timeout=S` | with `--verify`: the seconds the solver may take for one claim (10) |
| `--test` | the tests of the file (`test fn`) instead of the program: without an output file the compiler runs them with `dfvm-as --run` and ends with 1 when one failed; with one it writes their DFVM assembly ([debugging](debugging.md#testing-a-program)) |
| `--dfvm` | write DFVM bytecode instead of text |
| `--run-dfvm` | run a bytecode file in the interpreter: `parser --run-dfvm prog.dfvm` |

- The first word that is no option is the input, the second the output
  (`parser --test prog.al` needs none). Options may stand anywhere. There is no `--help`: an unknown option is
  an error.
- `import "PATH"` looks next to the file that imports, then in the folder
  the compiler runs in, then in `$ALANG_HOME` (see
  [A project of your own](#a-project-of-your-own)).
- It writes nothing when all is well. Errors go to the standard error as
  `error: line N: MESSAGE`, or `error: FILE: line N: MESSAGE` for an
  imported file, with status 1 and no output file. A `warning:` does not
  change the status. See
  [what the compiler reports](language.md#what-the-compiler-reports).
- `--exec`, `--target=...` and the processor options belong to the
  assembler; the compiler says so when it gets them.

## The assembler

```
dfvm-as INPUT.dfasm OUTPUT --exec   [--target=macos|linux|freebsd] [--aarch64|--x86-64] [--strip]
dfvm-as INPUT.dfasm OUTPUT --exec   --target=web [--strip]
dfvm-as INPUT.dfasm OUTPUT.o --object [--target=macos|linux|freebsd|ios|ios-simulator] [--aarch64|--x86-64] [--strip]
dfvm-as INPUT.dfasm OUTPUT.o --object --libc
dfvm-as INPUT.dfasm OUTPUT.dfvm --bytecode
dfvm-as INPUT.dfasm --run [ARGUMENT...]
```

| Option | |
|---|---|
| `--exec` | a program that runs, with no linker: a signed Mach-O file for macOS, a static ELF file for Linux and FreeBSD, a `.wasm` module for the web |
| `--object` | an object file for the system linker (see below) |
| `--run` | translate to machine code in memory and run at once; every word after it goes to the program |
| `--bytecode` | DFVM bytecode for the interpreter |
| `--target=` | `macos`, `linux`, `freebsd`, `web`, `ios`, `ios-simulator`; this machine when left out |
| `--aarch64`, `--x86-64` | the processor; aarch64 for macOS, this machine's for Linux and FreeBSD when left out |
| `--libc` | macOS: call the C library instead of the kernel, and give `extern fn`/`export fn` the C calling convention ([hosts](hosts.md#c-on-macos)) |
| `--strip` | machine code: leave out the table of places, the report of a crash and the lines for debuggers ([debugging](debugging.md#crashes)); web: leave the names of functions out of the module |
| `--host-stubs` | functions of a page (`extern fn`) may be missing: a call says so and ends the program with status 126 |
| `--simd=auto\|sse2\|avx2` | x86-64: the instructions of vector kernels; `auto` writes both and picks at run time ([kernels](kernels.md)) |
| `--pipeline=0\|1\|2` | how loops of kernel functions are scheduled ([kernels](kernels.md)) |
| `--loops` | print what became of every loop of a kernel function |
| `--registers=0\|1` | `1` (the default): a function keeps its values in registers where it can; `0`: every function keeps them on the machine stack, as before. The program prints the same, several times slower with `0` |
| `--functions` | print every function that keeps its values on the machine stack, and why |

Errors are `FILE:LINE: error: MESSAGE`, with the line of the `.dfasm`
file. A file that the compiler wrote gives none of them, but for one: with
`--exec` and `--run`, `error: unknown function: NAME` is a call of an
`extern fn` that nobody defines. The output file is written only when there
is no error.

## Targets

The DFVM assembly does not depend on the system: compile once, then
assemble for each target. Any target can be written on any machine.

| Target | Command | Result | Runs with |
|---|---|---|---|
| macOS, arm64 | `dfvm-as p.dfasm p --exec` | signed Mach-O | `./p` |
| Linux, x86-64 | `dfvm-as p.dfasm p --exec --target=linux --x86-64` | static ELF | `./p` on Linux |
| Linux, aarch64 | `dfvm-as p.dfasm p --exec --target=linux --aarch64` | static ELF | `./p` on Linux |
| FreeBSD | `dfvm-as p.dfasm p --exec --target=freebsd --x86-64` (or `--aarch64`) | static ELF, FreeBSD note | `./p` on FreeBSD |
| web | `dfvm-as p.dfasm p.wasm --exec --target=web` | WebAssembly module | a page with `web/alang.js`, or `deno` ([hosts](hosts.md#the-web)) |
| iOS | `dfvm-as p.dfasm p.o --object --target=ios-simulator` (or `ios`) | Mach-O object | an app with `ios/AlangKit`: `ios/alang-app.sh` for the simulator, `ios/alang-xcode.py` for an Xcode project ([hosts](hosts.md#ios)) |
| macOS with C | `dfvm-as p.dfasm p.o --object --libc` | Mach-O object | `cc p.o host.c -o p` ([hosts](hosts.md#c-on-macos)) |
| a daemon | `curl --data-binary @p.dfasm ...` | the daemon assembles it | `dfvmd` ([install](install.md#dfvmd-first-start)) |

macOS on x86-64 is not a target. A program for Linux or FreeBSD needs no
library at all; a program for macOS names `libSystem` only because macOS
requires it. Built for one system, a program may still ask where it runs:
`sys_os()` of `lib/sys.al` is `SysMacos`, `SysLinux`, `SysFreebsd` or
`SysWeb`, and `sys_cpu()` is `SysAarch64`, `SysX86_64` or `SysWasm` (fixed
when the assembler writes the program).

<!-- check: run -->
```alang
import "lib/sys.al"

// Whether the program was built for a system with files and processes.
fn has_files() (r: bool) {
    match sys_os() {
        SysMacos | SysLinux | SysFreebsd => true,
        SysWeb => false,
    }
}

fn main() (r: i64) {
    if has_files() {
        println("files and processes")
    } else {
        println("a page")
    }
    mut r = 0
}
```

```output
files and processes
```

It prints the same on macOS, Linux and FreeBSD, and `a page` when it is
built with `--target=web`.

## A project of your own

Keep your project outside the alang repository and use the installed tools
and the libraries of the repository:

```
myapp/
  AGENTS.md        what an agent must know (start from docs/guide/template/AGENTS.md)
  build.sh         builds build/myapp
  lib -> $ALANG_HOME/lib      a link (not needed when ALANG_HOME is set)
  src/main.al      fn main
  src/util.al      imported as "src/util.al"
  tests/run.sh     runs the test fns of src/ (parser --test), and tests/*.al against tests/*.out
  build/           what build.sh writes (not in git)
```

- An import looks next to the file that imports (`import "util.al"` in
  `src/main.al`), then in the folder the compiler runs in (`import
  "src/util.al"` from the top of the project), then in `$ALANG_HOME`
  (`import "lib/http.al"`). With `~/.alang/env.sh` sourced the libraries
  are found from anywhere; the link `lib` (`ln -s "$ALANG_HOME/lib" lib`)
  does the same without it.
- Each file is imported once, however often it is named; the program is
  one text in the end, so two functions of the same name in two files are
  an error (`defined twice`). Give the functions of a file a prefix, as
  `lib/` does (`buf_`, `json_`, `http_`).
- `docs/guide/template/` in the repository is such a project, with a build
  script and tests: copy it to start (see the [guide](README.md)).

A build script:

```bash
#!/bin/bash
# build.sh [TARGET-OPTIONS...]: build/myapp from src/main.al
set -euo pipefail
cd "$(dirname "$0")"
: "${ALANG_COMPILER:=parser}" "${DFVM_AS:=dfvm-as}"
[ -e lib ] || ln -s "${ALANG_HOME:?run . ~/.alang/env.sh}/lib" lib
mkdir -p build
"$ALANG_COMPILER" src/main.al build/myapp.dfasm
"$DFVM_AS" build/myapp.dfasm build/myapp --exec "$@"
```

`bash build.sh --target=linux --x86-64` writes the same program for Linux.

## Arguments, input, output and status

`main` may take the arguments, `fn main(args: [string])`: a slice of
strings whose first is the path of the program; `os_args()` gives the
same slice in any function. `os_env(name)` of `lib/os.al` is a variable
of the environment, or 0 (the strings of the environment follow the
vector of the arguments and its zero, `NAME=VALUE` each).

<!-- check: run args="--verbose" env="GREETING=hello" -->
```alang
import "lib/os.al"

fn main(args: [string]) (r: i64) {
    print("arguments: ")
    println(args.len - 1)
    println(args[1])
    let v: string = os_env("GREETING")
    if v != 0 {
        println(v)
    }
    mut r = 0
}
```

```output
arguments: 1
--verbose
hello
```

Standard input, output and error are the descriptors 0, 1 and 2.
`print` and `println` write to 1; `os_write(fd, bytes)` of `lib/os.al`
writes bytes anywhere and `os_read(fd, buf)` reads them into a slice (0
at the end, a negative number after an error).

<!-- check: run stdin="a\nbb\nccc\n" -->
```alang
import "lib/os.al"

fn main() (r: i64) {
    let buf = make([u8], 4096)
    let lines: i64 = 0
    let bytes: i64 = 0
    let n: i64 = os_read(os_stdin(), buf)
    while n > 0 {
        for i in 0..n {
            if buf[i] == 10 {
                mut lines = lines + 1
            }
        }
        mut bytes = bytes + n
        mut n = os_read(os_stdin(), buf)
    }
    print(lines)
    print(" lines, ")
    print(bytes)
    println(" bytes")
    os_eprintln("done")
    mut r = 0
}
```

```output
3 lines, 9 bytes
done
```

The result of `main` is the exit status (the system keeps its lowest 8
bits). `os_exit(n)` of `lib/os.al` ends the program at once from anywhere. A failed
slice check ends it with status 101 and a line on the standard error; a
wrong address writes the place and the calls on the standard error and
ends it by the signal, status 139 in a shell ([crashes](debugging.md#crashes)).

## Running without a file

```bash
dfvm-as prog.dfasm --run one two      # main gets prog.dfasm, one, two
```

`--run` translates the program into memory and runs it: no file, no
signature, the same machine code as `--exec` for this machine. The status
of `dfvm-as` is that of the program. It is the quickest way to try
something; the compiler itself runs this way too
(`dfvm-as parser.dfasm --run prog.al prog.dfasm`).

## Object files and the linker

`--object` writes an object file instead of a program. Use it to link
several separately compiled files, to link with C (`--libc`, see
[hosts](hosts.md#c-on-macos)), for iOS, or to get the names of functions
into a debugger ([debugging](debugging.md)).

| Target | Link with |
|---|---|
| macOS | `ld -arch arm64 -platform_version macos 14.0 14.0 -o p p.o -lSystem -syslibroot "$(xcrun --show-sdk-path)" -e _main` |
| Linux | `ld -o p p.o` |
| FreeBSD | `ld -o p p.o` (`ld.lld` on another machine) |
| macOS with `--libc` | `cc p.o host.c -o p` |

The functions of an object file are the symbols `dfvm.NAME`; a call of a
function that the file does not define stays open for the linker. The
function of a coroutine must be in the file that creates it.

## The interpreter

The compiler has an interpreter of DFVM bytecode in it:

```bash
parser --dfvm prog.al prog.dfvm      # or: dfvm-as prog.dfasm prog.dfvm --bytecode
parser --run-dfvm prog.dfvm
```

It runs integers, floats, strings,
structs, coroutines and `alloc`; most builtins from 31 on, threads,
sockets and vector kernels are machine code only. Use it to look at a
compiler problem, not to run programs. It is the only interpreter of
DFVM bytecode: the older ones in C, Rust and Swift, which knew a part of
the instructions, are gone (they are at the tag `c-bootstrap`).

## Speed and size

The assembler has no optimizer, but it keeps the values of a function in
registers: the locals that are used most, and the values of an
expression (`dfvm/ASSEMBLY.md`, "Register functions"). Recursive
`fib(38)` takes 168 ms as machine code on an M5 Max and 359 ms on a
Zen 3 (x86-64), and 65 ms as WebAssembly in V8, which optimizes. The
compiler compiles its own 23,480 lines in 39 ms.

- The body of a coroutine and a function that holds a closure are
  written the older way, with every value in memory, which is several
  times slower. Put a loop that must be fast into a function of its own,
  without a closure inside. `dfvm-as --functions` prints the functions
  that are written the older way, and why.
- Where speed matters most, use kernel functions and vector builtins
  ([kernels](kernels.md)) and threads ([concurrency](concurrency.md)):
  the Gemma engine in `examples/llm/gemma4/cpu` reaches its speed that
  way.

A small executable is about 33 KiB: the runtime written in alang
(allocators, coroutines, strings) comes with every program.
