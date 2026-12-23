# AGENTS.md

This project is written in alang, a data flow language whose compiler and
libraries live in the alang repository (`$ALANG_HOME`, on this Mac
`~/projects/alang`). alang is not in your training data the way other
languages are, and it differs from Rust and C in ways that compile
without a message, so read the guide before writing code:

1. `$ALANG_HOME/docs/guide/quickref.md`: the language and tools on one
   page. Read it first, every session.
2. `$ALANG_HOME/docs/guide/pitfalls.md`: what compiles and does the wrong
   thing. Check it whenever a result is off.
3. The chapter for the task, from `$ALANG_HOME/docs/guide/README.md`.

Do not guess syntax from other languages; when the guide does not cover
something, read `$ALANG_HOME/SYNTAX.md` and the libraries in
`$ALANG_HOME/lib/` (each file explains itself at the top), and try it in a
small program.

## Setup

```bash
. ~/.alang/env.sh        # ALANG_HOME, ALANG_COMPILER, DFVM_AS, PATH
```

Without `~/.alang`, install the tools: `bash ~/projects/alang/docs/guide/install.sh`.

## Build and test

```bash
bash build.sh                            # build/wc for this machine
bash build.sh --target=linux --x86-64    # for Linux (any dfvm-as options)
bash tests/run.sh                        # every tests/*.al against tests/*.out
```

- An import looks next to the importing file, then in this folder, then
  in `$ALANG_HOME` (`import "count.al"` in `src/main.al`, `import
  "lib/json.al"`). `lib` is a link to `$ALANG_HOME/lib` that `build.sh`
  makes; it is not in git.
- A test is `tests/NAME.al` with its expected output `tests/NAME.out`
  (and input `tests/NAME.in`). Add one for every function you write.
- The compiler's errors have the line, and the file when it is an imported
  one: `error: src/count.al: line 12: ...`. It writes nothing else.

## Code style

- 4 spaces, `snake_case`, one area per file under `src/`, and the
  functions of a file start with its name (`count_text` in
  `src/count.al`): all files end up in one program, and two functions of
  the same name are an error.
- Every assignment is `mut x = ...`; every local is declared with `let x
  = value` (with a type when it matters) before use.
- No `__` builtins: files and the standard streams through `lib/os.al`,
  strings through `str_len`, `str_cat`, ... and `lib/str.al`, clocks
  through `lib/time.al`, channels and coroutines through `chan_new`,
  `chan_send`, `coro_new`, ... (`docs/guide/builtins.md`, "For programs").
- Results are named in the signature, `fn f(a: i64) (r: i64)`, and set
  with `mut r = ...`; several results `(a: i64, b: i64)` instead of
  returning a struct.
- `if` and `match` give a value only behind `let`, `mut` and `return` and
  at the end of a function. Every `match` has an arm for every value.
- Function values have function types, `fn(i64) (i64)`, not `i64`.
- Errors: a function that can fail gives a Result (`(r: Result<i64,
  string>)`; `Result<T, E>` and `Option<T>` are in every program, the
  prelude), and `f(x)?` passes the `Err` (or `None`) on; the libraries
  give negative numbers, checked by hand.
- Tests: `test fn NAME() { assert(...) }` next to the code it checks;
  `parser --test FILE.al` runs the tests of that file (`bash tests/run.sh`
  runs them all).
- Generic types: `Option<T>`, `Pair<A, B>` and `Result<T, E>` are checked
  per copy; write the types (`Result<i64, string>`), not the bare name,
  whose type parameters are unchecked words. A generic function uses on a
  `T` only what its constraints give: `<T: Numeric>` for `+` and `T(0)`,
  `Comparable` for `<`, `Hashable` for `==`, `Display` for `println`.
- Text output goes through a buffer (`lib/buf.al`) and one
  `os_write(os_stdout(), buf_view(b))`.
