# Pitfalls

Everything in this list was tried with the compiler and assembler of this
repository. The compiler rejects what it does not know, with the file and
the line, but it does not check types yet. So read the first list before
writing alang, and look here first when a number is off. The chapter named
in each entry shows it in a program.

## Silent mistakes

The compiler accepts these and says nothing:

| Written | What happens | Write instead |
|---|---|---|
| a second `let x` in a function | assigns the same `x`; no shadowing, also in nested blocks | distinct names |
| a variable declared in a block | visible after the block too | (it is one variable per function) |
| a call or store as the last statement of a function that never sets its result | its value becomes the result | end with `mut r = ...` |
| an `if` or `match` as the last statement where one branch gives no value | no branch sets the result, which is 0 | a value in every branch |
| `match n { 1 => ..., 2 => ... }` with another `n` | no arm runs | add the arm `_` |
| `5 && 2` with whole numbers | the value of the side computed last, 2 | compare: `(a != 0) && (b != 0)` |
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
    if x == 1 {
        let x: i64 = 2             // the same x
    }
    println(x)
    let big: u8 = 300
    println(big)                   // no wrapping
    let u: u64 = 0 - 1
    println(u > 0)                 // comparisons are signed
    let p: Pair = make_pair()
    println(p.a)
    println(p.b)                   // only the first word came back
    let w: i64 = 0
    match x {
        0 => mut w = 1,
        1 => mut w = 2
    }
    println(w)                     // no arm ran
    mut r = 0
}
```

```output
2
300
0
1
0
0
```

## What the compiler stops

These compiled silently in older versions, or do in other languages. Now
each is an error with its line:

| Written | Write instead |
|---|---|
| `x = 2`, `a[i] = v`, `p.x = v` | `mut x = 2`, `mut a[i] = v`, `mut p.x = v` |
| `mut cuont = 2` with no variable `cuont` | the right name; a new variable starts with `let` |
| `x + 1` or `x == 2` as a statement | `mut x = x + 1`, `mut x = 2` |
| `f(x)?` | check the result: `if n < 0 { ... }` ([language](language.md#errors)) |
| `println(if c { 1 } else { 2 })` | `let v = if c { 1 } else { 2 }`, then `println(v)` |
| `yield` in a `fn` | `coro` |
| `1_000`, `0b102`, `x as i32`, `&x`, `+x` | the language has none of them |
| a misspelled call | the message is `unknown function: NAME`; `extern fn` declares one of another object file |
| the same function, global, struct, field or parameter twice | one of them |

## Numbers and text

- `/` truncates toward zero and `%` takes the sign of the dividend:
  `-7 / 2` is -3, `-7 % 2` is -1. `>>` keeps the sign: `-8 >> 1` is -4.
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
- Words of the language cannot be names (`in`, `loop`, `route`, `graph`,
  `match`, `use`, `package`, ...): an error says so.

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
  importing file. Build from the top of the project with a `lib` link to
  `$ALANG_HOME/lib` ([build and run](build-and-run.md#a-project-of-your-own)).
- The compiler writes errors and warnings to the standard error and ends
  with status 1 when there was an error; it then writes no output file.
- `dfvmd` started by its name through `PATH` cannot find its `dfvm-as`:
  start it by its path ([install](install.md#dfvmd-first-start)).
- The tools do not follow the source: after a `git pull` of the alang
  repository, run `docs/guide/install.sh` again.
- macOS checks each new executable at its first start (0.1 to 0.2 s);
  time the second run.

## Interpreter and targets

- `parser --run-dfvm` (the interpreter) runs no system calls, threads,
  sockets or vector kernels. Programs are run as machine code (`--exec`, `--run`).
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
