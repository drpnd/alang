# DFVM assembly

DFVM assembly is the text form of DFVM code. The self-hosted compiler writes
it, and the DFVM assembler reads it:

```
alang source ──► DFVM assembly ──► DFVM assembler ──► bytecode (.dfvm)
   parser.al --emit-dfvm-asm        dfvm_as.al         object files (planned)
```

```sh
parser  program.al program.dfasm --emit-dfvm-asm   # compiler: source to assembly
dfvm-as program.dfasm program.dfvm --bytecode      # assembler: assembly to bytecode
parser  program.dfvm /dev/null --run-dfvm          # run the bytecode
```

`parser` is a build of `selfhost/parser.al` and `dfvm-as` a build of
`selfhost/dfvm_as.al` (`parser selfhost/dfvm_as.al dfvm-as --exec`).

The format follows the "DFVM Text Format" section of design document 15
(`15-dfvm.md`): stack code, one instruction per line, `;;` comments,
`.func @name` ... `.endfunc`, `param` and `ret` slots, named labels. This
file describes what the two programs implement today, including the parts
that section leaves open (globals, `local`, strings, calls, builtins).

Status: the assembler writes bytecode. For every program the compiler can
translate to DFVM, the assembled bytecode is byte for byte the file that
`parser --dfvm` writes directly. Writing machine code in Mach-O and ELF
object files is the next step and will use the same text.

## A small program

```
;; sum of 1..n
.global @calls: i64 = 0

.func @sum_to
    param n: i64
    ret acc: i64
    local i: i64
    push_i64 0
    pop_local acc
    push_i64 1
    pop_local i
loop:
    push_local i
    push_local n
    i64.gt
    br_if done
    push_local acc
    push_local i
    i64.add
    pop_local acc
    push_local i
    push_i64 1
    i64.add
    pop_local i
    br loop
done:
    push_local acc
    ret
.endfunc

.func @main
    push_i64 100
    call @sum_to 1
    call_builtin println_i64 1
    pop
    push_i64 0
    ret
.endfunc
```

## Lines

A line holds one directive, one declaration, one label or one instruction.
Blank lines are allowed. Words are separated by spaces or tabs.

A comment starts with `;` outside a string and runs to the end of the line.
The compiler writes `;;`.

Names of globals and functions are written with `@` in front. Names of
locals and labels are written bare. A name is any run of bytes without a
blank, `:` or `=`.

Numbers are decimal, with `-` in front for negative values, in the range of
a signed 64-bit integer.

## Directives

| Directive | Meaning |
|---|---|
| `.global @NAME: TYPE = VALUE` | Declares a global. Globals are numbered in the order of the text, from 0. ` = VALUE` may be left out and means 0. |
| `.func @NAME` | Starts a function. |
| `.endfunc` | Ends the innermost open function. |

Globals may be declared anywhere outside or inside functions; the compiler
writes them all at the top.

The function named `main` is where the program starts. The assembler
reports an error when there is none.

A `.func` may stand inside another function. The compiler does this for
closures: it writes a `br` around the nested function, which gets the name
`@__cl_N`. A nested function is a function of its own: it has its own slots
and its own labels, and it is called and referred to like any other.

## Slots

A function keeps its parameters, its result and its local variables in
numbered slots. Three declarations give the next free slot of the current
function a name, starting from slot 0:

```
param NAME: TYPE
ret NAME: TYPE
local NAME: TYPE
```

The parameters must come first and in order, because a call stores its
arguments into slots 0, 1, 2, ... of the called function. `ret` and `local`
only differ in what they tell the reader. A declaration may stand anywhere
in the function before the first use of the name; the compiler writes
`local` where the variable's `let` stands.

Every slot holds 64 bits. The type is read and not used; the compiler
writes `i64`.

## Labels

```
NAME:
```

A label names the position of the next instruction. Labels belong to the
function they stand in: two functions may use the same label name, and a
branch cannot leave its function. A label may be used before the line that
defines it. The compiler writes `L1`, `L2`, ...

## Instructions

The stack column shows the values an instruction takes from the top of the
stack and the values it leaves, with the top on the right.

| Instruction | Stack | Meaning | Bytecode |
|---|---|---|---|
| `push_i64 N` | → n | constant | `01` i64 |
| `push_str "TEXT"` | → s | string constant (its offset in the string table) | `03` u32 |
| `push_null` | → 0 | zero | `04` |
| `push_fn @NAME` | → f | function value, for `call_ptr` | `01` i64 (code offset) |
| `push_local NAME` | → v | value of a slot | `40` u16 |
| `pop_local NAME` | v → | store into a slot | `41` u16 |
| `push_global @NAME` | → v | value of a global | `42` u16 |
| `pop_global @NAME` | v → | store into a global | `43` u16 |
| `pop` | v → | drop the top value | `44` |
| `i64.add` `i64.sub` `i64.mul` | a b → r | a + b, a - b, a * b | `10` `11` `12` |
| `i64.div` `i64.rem` | a b → r | signed division, rounding toward zero, and its remainder | `13` `14` |
| `i64.neg` | a → r | 0 - a | `19` |
| `i64.eq` `i64.ne` | a b → r | 1 if true, else 0 | `20` `21` |
| `i64.lt` `i64.le` `i64.gt` `i64.ge` | a b → r | signed comparison of a with b, 1 or 0 | `22` `23` `24` `25` |
| `i64.and` `i64.or` `i64.xor` | a b → r | bit operations | `30` `31` `32` |
| `i64.eqz` | a → r | 1 if a is 0, else 0 (the `!` of alang) | `33` |
| `i64.shl` `i64.shr` | a b → r | a shifted left, or right with the sign kept, by b bits | `34` `35` |
| `br LABEL` | | jump | `50` u32 |
| `br_if LABEL` | c → | jump if c is not 0 | `51` u32 |
| `br_ifz LABEL` | c → | jump if c is 0 | `52` u32 |
| `call @NAME N` | a1 ... aN → r | call a function with N arguments | `60` u32 u8 |
| `call_builtin NAME N` | a1 ... aN → r | call a builtin of the virtual machine | `61` u8 u8 |
| `call_ptr N` | f a1 ... → r | call the function value f; N counts f and its arguments | `62` u8 |
| `ret` | r → | return r to the caller; in `main`, stop the program | `54` |
| `yield` | v → | in a coroutine: hand v to the resumer and pause | `90` |
| `coro_ret` | v → | in a coroutine: hand v to the resumer and finish | `91` |
| `halt` | | stop the program | `FF` |

Bytecode numbers are hexadecimal; operands are little-endian. Branch and
call operands in bytecode are offsets from the start of the code.

`ret` at the start of a line is the declaration when a name follows it and
the instruction when nothing follows.

### Calls

The caller pushes the arguments from first to last and then calls. The
called function starts with a fresh set of slots, with the arguments in
slots 0 to N-1. `ret` takes the result from the top of the stack; the
caller finds it on the stack in place of the arguments. Every function
returns one value: the compiler ends a function that has no result with
`push_null` and `ret`.

### Strings

`push_str` takes a string in double quotes. These escapes are read:
`\"`, `\\`, `\n`, `\t`, `\r` and `\xHH` (two hexadecimal digits). The
compiler writes every byte outside printable ASCII as `\xHH`. A string
cannot hold a zero byte, since strings end with one in the string table.

### Builtins

`call_builtin` names a service of the virtual machine. Each one takes its
arguments from the stack and leaves one result (0 when it has nothing to
return). A builtin may also be given by its number.

| No. | Name | No. | Name | No. | Name |
|---|---|---|---|---|---|
| 1 | `println_i64` | 11 | `i2f` | 21 | `sched_spawn` |
| 2 | `print_i64` | 12 | `fprint` | 22 | `sched_run` |
| 3 | `unknown` | 13 | `make_f64` | 23 | `chan_send_b` |
| 4 | `println_str` | 14 | `coro_create` | 24 | `chan_recv_b` |
| 5 | `print_str` | 15 | `coro_resume` | 25 | `str_fmt_int` |
| 6 | `fadd` | 16 | `coro_done` | 26 | `str_cat` |
| 7 | `fsub` | 17 | `chan_create` | 27 | `str_cmp` |
| 8 | `fmul` | 18 | `chan_send` | 28 | `str_len` |
| 9 | `fdiv` | 19 | `chan_recv` | 29 | `str_eq` |
| 10 | `f2i` | 20 | `sched_create` | 30 | `str_at` |

`coro_create` takes the name of the coroutine's function as a string
(`push_str "counter"`), followed by the coroutine's arguments. The
interpreter looks the name up in the function table of the bytecode file.

## Errors

The assembler reports an error as `FILE:LINE: error: MESSAGE`, for example

```
prog.dfasm:7: error: unknown label: done
```

After an error it writes no output file and exits with status 1. Names are
collected in a first pass over the whole text, so a mistake of the first
pass (an unknown instruction, a name defined twice, a missing `.endfunc`)
is reported before a mistake of the second (an unknown label, function,
local or global, a bad operand).

## The bytecode file

`--bytecode` writes the `.dfvm` file that `parser --run-dfvm` reads:

| Part | Content |
|---|---|
| Header, 32 bytes | `DFVM` and four zero bytes; offset of the code (32); offset of the string table; offset of the function table. Each offset takes 8 bytes. |
| Code | For every global whose first value is not 0: `push_i64 VALUE`, `pop_global`. Then `br` to `main`. Then the functions in the order of the text. |
| String table | The strings of `push_str` in the order of the text, each followed by a zero byte. |
| Function table | For every function: the length of its name in one byte, the name, its code offset in 4 bytes. Functions at the top level come first, nested ones after them. |

## What the compiler can translate today

`--emit-dfvm-asm` and `--dfvm` cover the same part of the language:
integers, strings, globals, `let` and `mut`, arithmetic and comparisons,
`if`, `while`, function calls, closures called with `__call_fn`, coroutines
with `yield`, channels and the string builtins. Not covered yet: `for`,
`break`, `continue`, `match`, structs and field access, `await`, and the
memory and system builtins (`__mem_load`, `__mem_store`, `__byte_load`,
`__byte_store`, `__syscall`). The compiler's own source needs the last
group, so it cannot be translated to DFVM assembly yet.

## Limits

Assembler: 262,144 names in total, 65,536 globals, 65,536 slots in a
function, 255 arguments in a call, functions nested 60 deep. The
interpreter in `parser.al` is narrower: 512 slots in a function and
1 MiB for a bytecode file.
