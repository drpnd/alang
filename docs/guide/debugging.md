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
| the compiler | `error: line N: MESSAGE` or `error: MESSAGE` on its standard output, status 1 | `error: undefined variable or function: y`, `error: line 18: a kernel fn calls no function: helper` |
| the assembler | `FILE.dfasm:N: error: MESSAGE`, status 1, no output file | `unknown function: nothere`, `defined twice: twice` |
| a program | `FILE.al:N: index I out of range for length N` on standard error, status 101 | a failed slice check |
| the system | a signal: status 139 (11, a wrong address), 138 (10), 132 (4, an illegal instruction) | a null pointer, a stack overflow |

Not every compiler error has a line (`undefined variable or function`
has none: search for the name). The line of an error counts in the file
where the mistake is, but the message does not name the file: with
imports, look in each file at that line. The assembler's lines are lines
of the `.dfasm` file: search it for the name in the message to find the
alang function. Always look at the status of both tools in scripts: the
compiler writes `PARSE DONE...` even when it fails.

[Language](language.md#what-the-compiler-reports) lists what the
compiler reports and what it does not.

## Mistakes that give no message

Some mistakes compile and run, with a wrong result. Check these first when
a number is off ([pitfalls](pitfalls.md) has the whole list):

- `x = 1` without `mut` does nothing; `mut x &= 1` (and `^=`, `<<=`,
  `>>=`) sets 0.
- `&&` and `||` evaluate both sides, as bitwise operators: `2 && 1` is 0,
  and `while p < s.len && s[p] == c` reads `s[s.len]`.
- `let v = if ...` and `let v = match ...` break the rest of the function.
- `?` is ignored; `match` on numbers does nothing.
- `println` of a string variable prints its address, of a float its bits.
- A struct result keeps only its first field.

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
S but ends at E`. `parser --no-bounds-check` leaves the checks out (and
the program writes past the end instead): use it only for measured hot
code that is known to be right. Memory through `__mem_load`, `__mem_store`
and `view` of a wrong length is never checked.

## Crashes

An executable from `--exec` has no names of functions for a debugger. To
see where a program crashes on macOS, build it as an object file with the
C library and run it under `lldb`:

```bash
parser prog.al prog.dfasm > /dev/null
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
- Memory given back with `__release` and used again.

## Printing

`println(n)` for numbers, `__print_str_ln(s)` for strings, and for the
standard error `__os_write(2, "text\n", 5)` or a buffer of `lib/buf.al`.
A line is one system call and goes out at once, so the last line before a
crash is printed. `print` and `println` of floats print bits: use
`__fprint(x)` (the whole part) or `print_fixed` of
[language](language.md#floats).

## Reading the DFVM assembly

The `.dfasm` file is text, one instruction per line, a function between
`.func @NAME` and `.endfunc` (`.coro`, `.kernel` for the others). It shows
what the compiler made of a line:

```bash
parser prog.al prog.dfasm > /dev/null
grep -n '^\.func\|^\.coro\|^\.kernel' prog.dfasm      # the functions
sed -n '/^\.func @walk/,/^\.endfunc/p' prog.dfasm      # one of them
```

When a statement seems to do nothing, look for it there: a statement that
the compiler dropped is missing from the text. `dfvm/ASSEMBLY.md` describes
every instruction. To try a change quickly, `dfvm-as prog.dfasm --run`
runs the text without writing a file.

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
`__par_for`) with the channels between them, each function's calls with
loops and branches, and each `graph` block with its hosts. With
`graphview.sh --edit` the viewer edits the `graph` block and the
capacities of channels and writes them back into the source
(`tools/graphview/README.md`). Run `graphview.sh` from the folder that
the imports of the program are relative to.

## Timing

`__clock_ns()` is a clock in nanoseconds that never goes back:

<!-- check: run -->
```alang
fn main() (r: i64) {
    let t0: i64 = __clock_ns()
    let s: i64 = 0
    for i in 0..10000000 {
        mut s = s + i % 7
    }
    let ms: i64 = (__clock_ns() - t0) / 1000000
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
