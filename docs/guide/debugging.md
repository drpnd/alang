# Debugging and testing

Contents: [Messages of the tools](#messages-of-the-tools) ·
[Mistakes that give no message](#mistakes-that-give-no-message) ·
[Slice checks](#slice-checks) · [Crashes](#crashes) ·
[Printing](#printing) · [Reading the DFVM assembly](#reading-the-dfvm-assembly) ·
[Seeing the graph of a program](#seeing-the-graph-of-a-program) ·
[Timing](#timing) · [Testing a program](#testing-a-program)

## Messages of the tools

| Who | Form | Examples |
|---|---|---|
| the compiler | `error: line N: MESSAGE`, for an imported file `error: FILE: line N: MESSAGE`, on standard error; status 1, no output file | `error: line 3: undefined variable or function: y`, `error: src/util.al: line 18: unknown function: helper` |
| the compiler | `warning: line N: MESSAGE`; the output is written | `warning: line 9: unreachable code after return, break or continue` |
| the assembler | `FILE.dfasm:N: error: MESSAGE`, status 1, no output file | `unknown function: nothere` (an `extern fn` that nobody defines) |
| a program | `FILE.al:N: index I out of range for length N` on standard error, status 101 | a failed slice check |
| a program | `FILE.al:N: division by zero` on standard error, status 101 | `/` or `%` by 0 |
| the system | a signal: status 139 (11, a wrong address), 138 (10), 132 (4, an illegal instruction) | a null pointer, a stack overflow |

The compiler goes on after an error and shows the errors of several places
in one run; the first one is the one to trust, since a later one may only
follow from it. The assembler's lines are lines of the `.dfasm` file:
search it for the name in the message to find the alang function.

[Language](language.md#what-the-compiler-reports) lists what the
compiler reports and what it does not.

## Mistakes that give no message

Some mistakes compile and run, with a wrong result. Check these first when
a number is off ([pitfalls](pitfalls.md) has the whole list):

- What is kept in an `i64` has no type that can be checked: an address, a
  word from `__mem_load`, a function value.
- Arithmetic has 64 bits, and a value of a narrow type is cut when it goes
  back into its variable, element or field: `a + 1 > 0` holds for the
  largest `i32` `a`, and `mut a = a + 1` wraps.
- `println` of a string that is kept in an `i64` prints the address.
- A struct that was taken out of a slice or from behind an address is a
  copy: a change of it does not reach the original.
- An address that is used after `free`, or freed twice. Leave the `free`
  out to see whether the mistake goes away.

## Slice checks

Every index of a slice is checked. A failed check prints the file, the
line, the index and the length, and ends the program with status 101:

<!-- check: run exit=101 file=walk.al -->
```alang
fn main() (r: i64) {
    let xs: [i64] = make([i64], 4)
    let i: i64 = 0
    while i <= 4 {
        mut xs[i] = i
        mut i = i + 1
    }
    mut r = 0
}
```

```output
walk.al:5: index 4 out of range for length 4
```

A range gives `range end E out of range for length N` or `range starts at
S but ends at E`, and a contract that does not hold `requires does not
hold` (or `ensures`, `invariant`, `assert`: [contracts](language.md#contracts)),
with the line of the contract. `parser --no-bounds-check` leaves the checks out (and
the program writes past the end instead): use it only for measured hot
code that is known to be right. Memory through `__mem_load`, `__mem_store`
and `view` of a wrong length is never checked.

## Crashes

An executable from `--exec` has no names of functions for a debugger. To
see where a program crashes on macOS, build it as an object file with the
C library and run it under `lldb`:

```bash
parser prog.al prog.dfasm
dfvm-as prog.dfasm prog.o --object --libc && cc prog.o -o prog_dbg
lldb --batch -o run -k bt -k quit ./prog_dbg
```

```
* thread #1, queue = 'com.apple.main-thread', stop reason = EXC_BAD_ACCESS (code=1, address=0x0)
  * frame #0: 0x000000010000049c prog_dbg`dfvm.read_at + 68
    frame #1: 0x0000000100000528 prog_dbg`dfvm.walk + 92
    frame #2: 0x00000001000005b0 prog_dbg`dfvm.main + 88
```

Every alang function is the symbol `dfvm.NAME`. There are no lines and no
variables in the debugger: find the place by the function, then add
prints. On Linux, `--object` and `ld -o prog prog.o` give a program with
the same symbols for `gdb`.

Common causes:

- `__mem_load(0)`: a pointer that was never set (a global of a string is
  0 until `main` sets it), a closed channel or a failed `__malloc`.
- Recursion deeper than about 100 000 calls overflows the stack (status
  139). Use a loop, or a thread, which gets 8 MiB of stack.
- Memory given back with `__release` or `free` and used again, or given
  back with another size than it was asked for (the piece then goes out
  twice).

## Printing

`println(x)` for numbers, floats and strings, and for the standard error
`os_eprintln("text")` of `lib/os.al` or a buffer of `lib/buf.al`. A line is one
system call and goes out at once, so the last line before a crash is
printed.

## Reading the DFVM assembly

The `.dfasm` file is text, one instruction per line, a function between
`.func @NAME` and `.endfunc` (`.coro`, `.kernel` for the others). It shows
what the compiler made of a line:

```bash
parser prog.al prog.dfasm
grep -n '^\.func\|^\.coro\|^\.kernel' prog.dfasm      # the functions
sed -n '/^\.func @walk/,/^\.endfunc/p' prog.dfasm      # one of them
```

When a statement seems to do something else, look at it there.
`dfvm/ASSEMBLY.md` describes
every instruction. To try a change quickly, `dfvm-as prog.dfasm --run`
runs the text without writing a file.

`dfvm-as --registers=0` writes the machine code of every function the
simpler way, with all values on the machine stack. A program must do the
same both ways. When it does not, the fault is in the assembler and not
in your program: keep the `.dfasm` file and report it.

## Seeing the graph of a program

`parser --emit-graph prog.al prog.json` writes the program as a graph:
its functions with their calls, the coroutines, threads and channels
between them, the `graph` blocks and the routes
(`tools/graphview/FORMAT.md`). `tools/graphview` draws it in one HTML file
that works from disk:

```bash
bash "$ALANG_HOME/tools/graphview/graphview.sh" src/main.al build/main.html
open build/main.html
```

The views show the processes (main, every coroutine, thread and worker of
`par_for`) with the channels between them, each function's calls with
loops and branches, and every `graph` block: its nodes on their hosts
(coroutines, functions, parts of the library, routes and other graphs;
a coroutine that yields says `yields`), its edges with their types, and
its parameters. Double-click a node that
is a graph to open that graph.

With `graphview.sh --edit` the viewer also edits the `graph` blocks and
the capacities of channels, and writes each edit back into the source
when the program still compiles with it (`tools/graphview/README.md`):

```bash
bash "$ALANG_HOME/tools/graphview/graphview.sh" --edit src/main.al --open
```

- Click a node to change its host, copies, arguments and edges, or to
  remove it; click the label of an edge to change its name, type and
  capacity, or to insert a node on it.
- A new node is a coroutine or a function of the program, a new
  coroutine, a part of the library with its function or place (`filter`
  with `|x| x > 2`, `sink` with `"stdout"`), a route, or a graph with
  parameters.
- Shift and a click choose several nodes; **Move** puts them into a new
  graph with parameters and leaves that graph in their place as one
  node. This is the way to split a graph that has grown.
- **spawn** in the forms makes the new node `spawn NAME`, a new coroutine
  or graph for every value of the edge it reads; its copies are then how
  many run at once.

**Run** builds the program, runs it with the arguments in the box beside
it, and draws on the views of its `graph` blocks what it does while it
runs: under each node what its copies do (run, wait for a value, wait
for room in an edge, wait for a socket, ended; a red card waits for room,
so what comes after it is slow), on each edge how many values wait in it
of how many fit, and on a `spawn` node how many copies run and how many it
started. The view of a graph that `spawn` starts sums all its copies. The
last lines of the output stand in a box below the graph; **Stop** ends the
program. The view of the processes shows no live state.

The program tells it itself: started as `PROGRAM --graph-live=FD ARGS`
(a descriptor) or `--graph-live=FILE`, it writes a line of JSON about its
graph every 100 ms and one at its end (`tools/graphview/FORMAT.md`, "The
live view"), which costs nothing when the option is not given.

Run `graphview.sh` from the folder that the imports of the program are
relative to.

## Timing

`time_clock_ns()` of `lib/time.al` is a clock in nanoseconds that never
goes back:

<!-- check: run -->
```alang
import "lib/time.al"

fn main() (r: i64) {
    let t0: i64 = time_clock_ns()
    let s: i64 = 0
    for i in 0..10000000 {
        mut s = s + i % 7
    }
    let ms: i64 = (time_clock_ns() - t0) / 1000000
    print("ms: ")
    println(ms)
    mut r = 0
}
```

- macOS checks every new executable at its first start (0.1 to 0.2 s,
  more when many start at once): run a new build once before timing it.
- Machine code from `dfvm-as` has no optimizer; time with the vector
  builtins and kernel functions in place ([kernels](kernels.md)), and with
  the slice checks (they cost little in kernel loops).
- On a shared machine, check that nothing else is running before you
  trust a number, and repeat.

## Testing a program

There is no test framework. The repository tests programs by their
output, and so can a project:

- A test is a program `tests/NAME.al` and its expected output
  `tests/NAME.out`; a script builds each, runs it and compares
  (`docs/guide/template/tests/run.sh` does this).
- Functions of the program go into files under `src/` that `main.al`
  and the tests import; `main` stays small.
- Compare numbers against a second implementation where you can: the
  repository checks its JSON reader, SHA-256, the encryption and the
  vector kernels against Python, byte for byte.
- A server is tested by starting it, sending requests (with `curl` or
  Python) and comparing the answers, then stopping it:
  `lib/tests/http_check.py` is an example.
- Build every test for each target you ship: the DFVM assembly is the
  same, but `dfvm-as --target=linux --x86-64` and a run on that machine
  find the differences of the system.
