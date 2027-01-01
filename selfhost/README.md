# The compiler and the assembler: a map of the source

This page is for people who change the compiler or the assembler. It says
where things are and how the common changes are made. The rules of the
repository are in [`AGENTS.md`](../AGENTS.md); what the programs do for
their users is in [`SYNTAX.md`](../SYNTAX.md) and
[`dfvm/ASSEMBLY.md`](../dfvm/ASSEMBLY.md).

## Two programs

```
prog.al ──► parser ──► prog.dfasm ──► dfvm-as ──► an executable, an object file,
            (compiler)  (DFVM         (assembler)  a WebAssembly module, bytecode,
                         assembly)                 or a run from memory
```

| Program | Root file | Its files | What it does |
|---|---|---|---|
| `parser` | `parser.al` | `parser/*.al` | reads alang and writes DFVM assembly text |
| `dfvm-as` | `dfvm_as.al` | `dfvm_as/*.al` | reads DFVM assembly and writes machine code |
| (runtime) | `dfvm_rt.al` | | the builtins of machine code that are written in alang |

A root file takes its files in with `import`, in the order its header
lists them. An import is the text of the file in its place, so each
program is one text with one set of names: a function in one file calls a
function in any other, and the order of the files matters only for
constants (`const`) in the values of globals. Every file is made of parts
that start with a line `// === NAME ===`, and the header of the root file
names the parts of every file.

Both programs are built with no library and no linker. They read, write
and allocate with the system calls that DFVM assembly has by name.

## The compiler (`parser.al`, `parser/`)

The files in the order the compiler works:

| File | What is in it |
|---|---|
| `names.al` | the constants: token types `TK_`, words `KW_`, operators `OP_`, node kinds `ND_` (with what the fields of each node hold), contracts `CONTRACT_`, graph parts `PART_`, DFVM instructions `INS_`, the types of loads and stores `MT_`, builtins `BI_` |
| `base.al` | files, memory and output of the system; the globals that several files share |
| `lexer.al` | the source text to tokens; the bits of float literals; the token helpers (`cur_type`, `is_op`, `is_kw`, `advance`, `unexpected`, `expect_op`) |
| `tree.al` | the syntax tree (`emit_node` and one `emit_...` for each kind of node); the types (`TY_`, `ty_make`, `ty_name`) |
| `generics.al` | generic functions, structs and enums: templates and their copies |
| `methods.al` | `impl` blocks: their functions `T.f`, the calls `x.f(...)` and `T::f(...)` |
| `parse.al` | the parser of expressions, statements, functions, constants and globals |
| `graphs.al` | `graph` blocks as they are read: the records of a graph, its edges, nodes, chains and parameters |
| `graph_check.al` | graphs: coroutines that yield as nodes, the checks of nodes and edges, ports by name, edges between hosts, the closures of nodes |
| `graph_parts.al` | graphs: the parts of the library (`source`, `map`, ...) and routes as nodes |
| `graph_write.al` | graphs: nodes whose values are structs or slices, the function that a graph becomes, runs of functions as one node, spawn, `parse_graph` |
| `program.al` | imports, structs and enums, routes; the tables of variables, names, structs and enums; `do_parse` |
| `prelude.al` | the prelude that every program has (`Option`, `Result` and their functions), read after the files of the program |
| `format.al` | `format("...{x}...")` and `buf_format`: the text of the functions `__fmt_...` that a program which formats gets (read after the prelude), and the check that reads the braces of the text and makes the call calls of those functions (`fm_call`) |
| `testing.al` | `test fn`, and the program of `parser --test` that runs the tests |
| `emit.al` | the DFVM output: the buffer of the text, the table of builtins (`bi_init`), one function for each form of instruction (`dfvm_ins...`) |
| `check.al` | the pass "Names and types" (`ck_program`): what every name means and the type of every expression, before anything is written |
| `emit_expr.al` | DFVM for expressions, calls, branches, slices, structs, enums and `match` |
| `emit_stmt.al` | DFVM for statements, kernel functions, routes and the whole program; the output file |
| `turns.al` | the loops of a kernel function whose turns do not depend on each other: the check, and the line `.turns` for the assembler |
| `interp.al` | the interpreter of DFVM bytecode (`--run-dfvm`) and its floats |
| `graph_export.al` | the graph of the program as JSON (`--emit-graph`) |
| `deadlock.al` | the check for graphs that wait for ever |
| `repeat.al` | the globals that the nodes of a graph share, and whether a graph gives the same output in every run |
| `memo.al` | the store in a graph: nodes that say `memo` (the rules that make the same value give the same result, the id of the program, a SHA-256 of its texts) and the sources and sinks of names of the store, for `lib/graph_store.al` |
| `needs.al` | the hosts that a node needs: `needs(...)` of functions and nodes, carried through the calls (the facts of `repeat.al`, with the guards of `if host_has` and `if __target_os()`), checked for one host, `graph_needs` and the `.needs` lines; `here` for a node that uses files, sockets, processes or the store (`nd_local_name`, and the call of the program that leads to it); the warning on `__syscall` with a number |
| `secrets.al` | the check that time does not depend on a secret |
| `prove.al` | the proof obligations of contracts for an SMT solver (`--emit-vc`) |
| `parser.al` | the command line and `main` |

One run: `main` reads the options (`run_compiler`), `do_parse` lexes and
parses the file and its imports, then the prelude (the format text when
the program formats, and with `--test` the main of the tests), into one
syntax tree, `ck_program` finds
names and types and reports the errors of the program, and `do_codegen`
writes the DFVM assembly. The tree is a set of tables indexed by the number
of a node. The fields of a node `nd` are read with `ast_kind(nd)`,
`ast_val(nd)`, `ast_a(nd)`, `ast_b(nd)` and `ast_c(nd)` and written with
`put_kind`, `put_val` (`put_name` for a text), `put_a`, `put_b` and `put_c`
(`parser/tree.al`); `names.al` says for every `ND_` what the fields hold.

## The assembler (`dfvm_as.al`, `dfvm_as/`)

| File | What is in it |
|---|---|
| `names.al` | the constants: output `FMT_`, processor `ISA_`, system `OS_`, instructions `INS_`, memory types `MT_`, the operations of the WebAssembly writer `WOP_` and `WV_`, system calls `SYS_`, builtins `BI_` |
| `base.al` | the globals; reading lines and words of the text; symbols; the tables of instructions (`mnemonic_op`) and builtins (`builtin_id`); operands; bytecode |
| `systems.al` | what differs between the systems: the number of every system call (`os_nr`), values (`os_value`), how a call is made (`os_call`) |
| `aarch64.al` | machine code for aarch64: instructions, coroutines, threads and atomics, calls through the C library |
| `x86_64.al` | machine code for x86-64 |
| `lines.al` | the declarations of the text (`.func`, `.global`, ...), one line at a time (`do_line`); the line table and the handler of crashes; DWARF |
| `places.al` | where the locals of a kernel function and of a register function live: the nodes of a function, what is needed where, registers that locals share (`kern_places`); `--locals` |
| `profile.al` | `--profile`: the handler of the timer that takes the samples, and the routine that stops it and calls the report (`rt_prof_report` in `dfvm_rt.al`) |
| `kernels.al` | vector kernels; `.kernel` functions: what both processors share |
| `kernels_a64.al` | `.kernel` functions for aarch64 |
| `kernels_x64.al` | `.kernel` functions for x86-64 |
| `registers.al` | functions whose values are in registers |
| `loops.al` | the loops of kernel functions: counted and pipelined |
| `turns.al` | loops with `.turns`, whose turns wait for memory: the interleaved copy, its contexts and queues, and the driver that measures which copy is faster |
| `wasm.al` | WebAssembly modules |
| `runtime_text.al` | the DFVM assembly of `dfvm_rt.al` as text (`rt_text`), written by `dfvm_rt_embed.sh` |
| `files.al` | the output files: bytecode, ELF and Mach-O objects and executables, the code signature, `--run` |
| `dfvm_as.al` | the command line, `--host-stubs` and `main` |

The assembler reads the text three times (`run_pass`): phase 0 numbers the
globals, phase 1 runs the code writers without storing anything, which
gives every function and label its offset, and phase 2 writes the code.

## How to make a change

Build and check after every change to these files:

```bash
./selfhost/tests/run_fixed_point.sh /tmp/alang-fp    # about 10 seconds
./selfhost/tests/run_all.sh --quick                  # every suite but the slow ones
```

`run_fixed_point.sh` builds three generations of both programs and fails
when they differ. `run_all.sh --list` names the suites; a single one is
`run_all.sh NAME`.

**A new word of the language.** Give it the next number in `check_kw1` to
`check_kw4` and a constant `KW_` (`parser/lexer.al`, `parser/names.al`),
parse it where it may stand (`parser/parse.al`), and add it to the list of
words in `SYNTAX.md`. A word that only means something in one place
(`kernel`, `const`, `region`) is no keyword: compare the name there, as
`const_starts` does.

**A new kind of syntax node.** Add `ND_NAME` to `parser/names.al` with
what its fields hold, make it in the parser with `emit_node`, give it a
case in the type pass (`ck_expr_of` or `ck_stmt_of` in `parser/check.al`)
and one in the output (`dfvm_expr_s` in `parser/emit_expr.al` or
`dfvm_stmt_plain` in `parser/emit_stmt.al`). The passes of
`graph_export.al`, `deadlock.al`, `secrets.al` and `prove.al` walk the
tree too: check whether the node matters to them.

**A new builtin.** It needs the next free number (the comment above the
`BI_` constants names it) in four places: a constant `BI_NAME` in both
`names.al` files, a line in `bi_init` (`parser/emit.al`) with its name,
its arguments and its type, a line in `builtin_id` or one of the
functions after it (`dfvm_as/base.al`), and its code: in `dfvm_rt.al` when it can be written in alang (then run
`dfvm_rt_embed.sh`), else in the `..._builtin` functions of `aarch64.al`,
`x86_64.al` and `wasm.al`. Describe it in `dfvm/ASSEMBLY.md` and
`docs/guide/builtins.md`.

**A new system call by name.** A builtin as above, and in
`dfvm_as/systems.al` a `SYS_NAME` with its number on each system
(`os_nr`: macOS, aarch64 Linux, x86-64 Linux, FreeBSD) and its case in
`os_call` (which arguments, and the values that differ), its function of
C in `os_cname` of `dfvm_as/aarch64.al` (`os_cint` when it gives 64
bits), and its number of arguments in the list of `wasm.al`, where it
fails with -38. Add its row to the table of numbers in
`dfvm/ASSEMBLY.md` ("System calls by name").

**A new error message.** Every part of the parser ends in `unexpected` or
`expect_op`; the type pass reports with `error_at(line, message, name)`.
A new message gets a test in `selfhost/tests/run_tests.sh`
(`compile_fails NAME SOURCE MESSAGE`).

**A new feature of the language in the compiler's own source.** The seed
compiles these files first, so they may use only what the compiler of the
tag in `selfhost/SEED` knows. Commit the feature, tag that commit
(`seed-NAME`), name the tag in `SEED`, and use the feature from the next
commit on. From one seed of the tag, write `SEED.sha256` for it
(`selfhost/seed.sh --hashes > selfhost/SEED.sha256`) and the files of its
release (`selfhost/seed.sh --pack DIR`): Linux and FreeBSD download their
seed from the release of the tag (`gh release create seed-NAME DIR/*`)
and check it against `SEED.sha256`. Push the tag and make the release
before the commit that names it.

## Conventions

- Numbers that mean something are constants in `names.al`; the code of a
  character is a character literal (`'\n'`, `'_'`). The fields of a
  record that one file keeps are constants next to its accessors: `PN_`,
  `PS_`, `PT_` in `dfvm_as/loops.al`, and in `dfvm_rt.al` the offsets of a
  channel `CH_`, of the frame of a coroutine `CO_`, of a scheduler `SC_`
  and of a worker `WK_`. A negative number is `-1`, not `0 - 1`.
- A function names its result in the signature, `fn f(a: i64) (r: i64)`,
  and its last statement is not a call or a store (its value would be
  the result): end with `mut r = ...`.
- Locals are declared at the top of a function with a type and a value;
  every assignment is `mut NAME = ...`.
- Memory is tables of 8-byte words: `__mem_load(table + i * 8)`. The
  tables of the syntax tree are read and written only through `ast_kind`,
  `ast_val`, `ast_a`, `ast_b`, `ast_c` and `put_kind`, `put_val`, `put_a`,
  `put_b`, `put_c`: a table may move when it grows, so
  `__mem_store(g_ast_X + nd * 8, f())` is wrong when `f` adds nodes.
- Text is compared with `my_str_eq` or by its bytes, never with `==`.
- The compiler never skips what it does not know: unknown syntax is an
  error with a message and a test.
