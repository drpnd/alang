# Pitfalls

Everything in this list was tried with the compiler and assembler of this
repository. Most of it compiles without a message and gives a wrong
result, so read the list before writing alang, and look here first when a
number is off. The chapter named in each entry shows it in a program.

## Silent mistakes

The compiler accepts these and says nothing:

| Written | What happens | Write instead |
|---|---|---|
| `x = 2` | dropped | `mut x = 2` |
| `a[i] = v`, `p.x = v` | dropped | `mut a[i] = v`, `mut p.x = v` |
| `mut x &= m`, `^=`, `<<=`, `>>=` | `x` becomes 0 (`\|=` is a parse error) | `mut x = x & m` ([language](language.md#variables)) |
| `a && b`, `a \|\| b` | both sides run; bitwise on the values: `2 && 1` is 0 | nested `if`s, or compare to get 0/1 first: `(a != 0) && (b != 0)` |
| `while i < s.len && s[i] != c` | reads `s[s.len]`: slice check fails (status 101) | a flag: `while go == 1 { if i >= s.len { mut go = 0 } else { ... } }` |
| `let v = if c { 1 } else { 2 }` | `v` is 0 and the rest of the function is lost | `let v: i64 = 2` then `if c { mut v = 1 }` |
| `let v = match e { ... }` | the same | set a variable in each arm |
| `match n { 0 => ..., _ => ... }` on a number | no arm runs | `if`/`else if` chains; `match` only on enum variants |
| `f(x)?` | read as `f(x)`: the error goes on as a value | check the result: `if n < 0 { ... }` ([language](language.md#errors)) |
| a second `let x` in a function | assigns the same `x`; no shadowing, also in nested blocks | distinct names |
| a variable declared in a block | visible after the block too | (it is one variable per function) |
| `if` as the last statement, meant as the result | the result is 0 | `mut r = ...` in each branch |
| a call or store as the last statement of a function that never sets its result | its value becomes the result | end with `mut r = ...` |
| `yield` in a `fn` | compiles; is not a coroutine | `coro` |
| `mut r = x +` (operator, then `}`) | compiles, the missing operand is dropped | finish the expression |
| widths: `let b: u8 = 300` | holds 300: every whole number is 64 bits, nothing wraps | mask: `& 255` |
| `u > 0` with `u: u64 = 0 - 1` | 0: comparisons are signed | compare the halves, or keep values below 2^63 |
| `fn f(...) (r: S)` returning a struct | only the first field comes back; a struct literal there is an error | several results `(a: i64, b: i64)`, or fill memory the caller passes |

<!-- check: run -->
```alang
struct Pair { a: i64, b: i64 }

fn make_pair() (r: Pair) {
    let p: Pair = Pair { a: 1, b: 2 }
    mut r = p
}

fn main() (r: i64) {
    let x: i64 = 1
    x = 2                          // no mut: dropped
    println(x)
    println(2 && 1)                // bitwise
    let y: i64 = 6
    mut y &= 3                     // sets 0
    println(y)
    let big: u8 = 300
    println(big)                   // no wrapping
    let u: u64 = 0 - 1
    println(u > 0)                 // comparisons are signed
    let p: Pair = make_pair()
    println(p.a)
    println(p.b)                   // only the first word came back
    let n: i64 = 1
    let w: i64 = 0
    match n {
        1 => mut w = 1,
        _ => mut w = 2
    }
    println(w)                     // no arm ran
    mut r = 0
}
```

```output
1
0
0
300
0
1
0
0
```

## Numbers and text

- `/` truncates toward zero and `%` takes the sign of the dividend:
  `-7 / 2` is -3, `-7 % 2` is -1. `>>` keeps the sign: `-8 >> 1` is -4.
- No `0b101`, no `1_000`, no `for i in 0..=n` (write `0..n + 1`).
- `println(s)` of a string held in a variable prints its address: use
  `__print_str_ln(s)`. `print` and `println` of a string literal work.
- `println(x)` of an `f64` prints its bits; `__fprint(x)` prints the whole
  part. To print `3.25`, see `print_fixed` in
  [language](language.md#floats).
- `let h: f64 = n / 2` with `n: i64` divides whole numbers first: write
  `let h: f64 = n` and then `mut h = h / 2.0`.
- `__str_cat` and `__str_fmt_int` take new memory every time and never give
  it back: in loops and servers, use a buffer of `lib/buf.al`.
- A global of a string needs a constant: `let g: string = "x"` at the top
  level is an error; declare it `0` and set it in `main`.

## Functions, structs and closures

- Struct parameters are copies; nested fields of a struct parameter
  (`r.br.x`) are an error, so pass the inner structs. A field through a
  pointer (`*Point`) is an error: use `__mem_load(p + 8)`.
- Closures capture by copy, when they are made: a later change of the
  variable is not seen, and a closure that assigns a captured local
  changes only its copy (globals are shared). A closure cannot capture a
  struct variable.
- Several results `let (a, b) = f()` must be called as such; a use of one
  of them in one-value context is an error.
- Recursion deeper than about 100 000 calls overflows the stack (status
  139).
- No generics: `fn f<T>` takes `T` as `i64`. No methods, no traits, no
  `impl`.
- Words of the language cannot be names (`in`, `loop`, `route`, `node`,
  `graph`, `type`, `match`, `source`, `sink`, ...): an error says so.
- A function defined twice is reported by the assembler (`defined twice`),
  a misspelled call too (`unknown function`), not by the compiler.

## Memory

- Nothing is freed for you. `make([T], n)` and `__malloc` stay until the
  program ends; `__release(p, n)` gives `__malloc` memory back. Enum values
  with fields take 16 bytes each, never freed.
- Every `__malloc` is a system call taking whole pages: take a big block
  once, or use a region (`__region_*`) or slab (`__slab_*`).
- `__mem_load(0)` and other wrong addresses crash (status 139); slices are
  checked, raw memory is not. `view([T], p, n)` trusts `n`.
- Addresses of atomic operations must be multiples of 8.

## Coroutines, channels and threads

- A coroutine waits (`yield`, `__chan_recv_b`, `__io_wait`, `for v in
  channel`) only in its own body. In a function it calls, `__io_wait` makes
  the whole thread wait, and `__chan_send_b`/`__chan_recv_b` do not wait
  at all ([concurrency](concurrency.md)).
- Several readers of one channel: `__chan_wait_recv` then `__chan_recv`
  is a race; use `for v in c` or `__chan_take`.
- `__chan_recv` gives 0 for an empty channel, which may also be a value.
- A scheduler without `__sched_set_workers` runs everything on one thread,
  in order; with workers, coroutines share memory like threads.
- The memory of finished coroutines stays: a server with a coroutine per
  connection uses `spawn` of `lib/spawn.al`.
- Your globals and memory are not safe across threads; regions and slabs
  neither. Channels, `__malloc`, strings and printing are.
- Threads never end; a thread whose function returned waits for the next
  `__thread_spawn`.

## Imports and building

- Imports are relative to the folder the compiler runs in, not to the
  importing file; an absolute path is "file not found". Build from the top
  of the project with a `lib` link to `$ALANG_HOME/lib`
  ([build and run](build-and-run.md#a-project-of-your-own)).
- The compiler prints progress (`PARSE DONE...`) to standard output even
  when it fails: check its exit status, not its output.
- Some compiler errors have no line (`undefined variable or function`);
  errors in imported files give the line in that file without its name.
- `dfvmd` started by its name through `PATH` cannot find its `dfvm-as`:
  start it by its path ([install](install.md#dfvmd-first-start)).
- The tools do not follow the source: after a `git pull` of the alang
  repository, run `docs/guide/install.sh` again.
- macOS checks each new executable at its first start (0.1 to 0.2 s);
  time the second run.

## Interpreter and targets

- `parser --run-dfvm` (the interpreter) prints `DFVM RUN`/`DFVM DONE` and
  numbers in another form, and runs no system calls, threads, sockets or
  vector kernels. Programs are run as machine code (`--exec`, `--run`).
- The web has one thread, no sockets, no `__syscall`, no vector builtins
  or `kernel fn`, and files in memory ([hosts](hosts.md#the-web)).
- `--libc` is macOS only; iOS always uses it. `__syscall` numbers belong to
  one system: prefer the named builtins and `lib/`.
- x86-64 builds use AVX2 when the processor has it (`--simd=auto`); there
  is no AVX-512. macOS on x86-64 is not a target.

## The C bootstrap

Only for changing the compiler itself: `selfhost/parser.al` and
`selfhost/dfvm_as.al` are also compiled by the C bootstrap, which knows
less (no slices in places, more reserved words, `let` needs a type and a
value). Programs of a project never meet it. See the repository's
`AGENTS.md`.
