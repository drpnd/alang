# DFVM assembly

DFVM assembly is the text form of DFVM code. The self-hosted compiler writes
it, and the DFVM assembler reads it:

```
alang source ──► DFVM assembly ──► DFVM assembler ──► bytecode (.dfvm) ──► interpreter
   parser.al                        dfvm_as.al    ├──► object file (.o) ──► system linker ──► executable
                                                  ├──► executable file, no linker (--exec)
                                                  ├──► WebAssembly module (--exec --target=web)
                                                  └──► machine code in memory, run at once (--run)
```

```sh
parser  program.al program.dfasm                   # compiler: source to assembly

dfvm-as program.dfasm program.dfvm --bytecode      # assembler: assembly to bytecode
parser  program.dfvm /dev/null --run-dfvm          # run the bytecode

dfvm-as program.dfasm program.o --object           # assembler: assembly to machine code
ld -o program program.o                            # link (Linux; for macOS see "Object files")
./program

dfvm-as program.dfasm program --exec               # assembler: a whole program, no linker
./program

dfvm-as program.dfasm program.wasm --exec --target=web   # assembler: a module for a web page

dfvm-as program.dfasm --run                        # assembler: translate into memory and run
```

`parser` is a build of `selfhost/parser.al` and `dfvm-as` a build of
`selfhost/dfvm_as.al` (`parser selfhost/dfvm_as.al dfvm_as.dfasm`, then
`dfvm-as dfvm_as.dfasm dfvm-as --exec`). DFVM assembly is the only thing
the compiler writes, apart from the bytecode of `--dfvm`: every program in
machine code is made by the assembler.

The format follows the "DFVM Text Format" section of design document 15
(`15-dfvm.md`): stack code, one instruction per line, `;;` comments,
`.func @name` ... `.endfunc`, `param` and `ret` slots, named labels. This
file describes what the two programs implement today, including the parts
that section leaves open (globals, `local`, strings, calls, builtins).

Status: the assembler writes bytecode and object files. For every program
the compiler can translate to DFVM, the assembled bytecode is byte for byte
the file that `parser --dfvm` writes directly. Object files hold machine
code for aarch64 or x86-64 and are linked by the system linker; they cover
the instructions and all builtins: printing, floats, strings, channels,
coroutines and the scheduler (see "Object files"). With `--exec` the
assembler writes the same machine code as a whole program that can be run,
with no linker (see "Executable files"). With `--run` it puts the code
into memory and runs it at once, with no file and no linker (see "Running
from memory"). The compiler and the assembler build themselves this way:
both sources go through DFVM assembly and `--exec`, and the programs that
come out reproduce the same files (see "Self-hosting").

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
| `.coro @NAME` | Starts a coroutine: a function that `coro_create` makes into a coroutine (see "Coroutines in machine code"). Its bytecode is that of a `.func`. |
| `.kernel @NAME` | Starts a kernel function: a leaf whose machine code keeps its values in registers and may use vectors (see "Kernel functions"). |
| `.loop LABEL`, `.bound LOCAL C le LIMIT` (or `lt`) | In a `.kernel`, in front of the label of a loop: how many turns it takes (see "Loops of a kernel"). They change no result. |
| `.endfunc` | Ends the innermost open function or coroutine. |
| `.extern @NAME TYPE ... : TYPE` | Declares a function that the host of the program has, JavaScript on the web, with the types of its parameters and of its result (see "The web"). |
| `.export @NAME TYPE ... : TYPE` | Lets the host call the function `@NAME` of this file. |
| `.file "PATH"` | The code that follows comes from the alang file PATH (a string as in `push_str`, escapes included). Its line is not known until the next `.line`. |
| `.line N` | The code that follows comes from line N of the file of the last `.file`; 0 is no line. |
| `.needs @NAME NEEDS` | What a host must have for the function `@NAME`: words with commas and bars, `linux|freebsd,ssd` (see "What a host must have"). |

Globals may be declared anywhere outside or inside functions; the compiler
writes them all at the top.

The function named `main` is where the program starts. For bytecode the
assembler reports an error when there is none; an object file without
`main` holds functions for other object files to call.

A `.func` may stand inside another function. The compiler does this for
closures: it writes a `br` around the nested function, which gets the name
`@__cl_N`. A nested function is a function of its own: it has its own slots
and its own labels, and it is called and referred to like any other.

Function names that start with `rt.` belong to the runtime of the
assembler (see "The runtime written in alang"); a file that defines one
is an error. No alang program can produce such a name.

`.file` and `.line` say where the code comes from. They change no result:
machine code keeps them in its line table, which the report of a crash
reads (see "Crash reports"), and bytecode and WebAssembly modules leave
them out. Both hold until the next one, with three exceptions that keep a
function's place its own: a `.func` (`.coro`, `.kernel`) starts with the
place before it, the `.endfunc` of a function inside another one goes back
to the place that held at its `.func`, and the `.endfunc` of a function at
the top leaves no line (the file stays). The compiler writes the path of
the source file as it was given to it, a `.line` before every function
and every statement whose line differs from the one before, and a `.file`
when the file changes:

```
.file "walk.al"
.line 1
.func @read_at
    param p: i64
    param i: i64
    ret r: i64
.line 2
    ...
```

## Slots

A function keeps its parameters, its result and its local variables in
numbered slots. Three declarations give the next free slot of the current
function a name, starting from slot 0:

```
param NAME: TYPE
ret NAME: TYPE
local NAME: TYPE
```

The parameters must be the first lines of a function and in order, because
a call stores its arguments into slots 0, 1, 2, ... of the called function;
a `param` after any other line of the function is an error. `ret` and
`local` only differ in what they tell the reader. They may stand anywhere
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
| `push_fn @NAME` | → f | function value, for `call_ptr` and `coro_create` | `01` i64 (code offset) |
| `push_fn_name @NAME` | → f | the same | `01` i64 (code offset) |
| `push_local NAME` | → v | value of a slot | `40` u16 |
| `pop_local NAME` | v → | store into a slot | `41` u16 |
| `push_global @NAME` | → v | value of a global | `42` u16 |
| `pop_global @NAME` | v → | store into a global | `43` u16 |
| `pop` | v → | drop the top value | `44` |
| `i64.add` `i64.sub` `i64.mul` | a b → r | a + b, a - b, a * b | `10` `11` `12` |
| `i64.div` `i64.rem` | a b → r | signed division, rounding toward zero, and its remainder | `13` `14` |
| `i64.div_u` `i64.rem_u` | a b → r | the same for numbers without a sign | `1A` `1B` |
| `i64.neg` | a → r | 0 - a | `19` |
| `i64.eq` `i64.ne` | a b → r | 1 if true, else 0 | `20` `21` |
| `i64.lt` `i64.le` `i64.gt` `i64.ge` | a b → r | signed comparison of a with b, 1 or 0 | `22` `23` `24` `25` |
| `i64.lt_u` `i64.le_u` | a b → r | comparison of a with b as numbers without a sign, 1 or 0 | `26` `27` |
| `i64.and` `i64.or` `i64.xor` | a b → r | bit operations | `30` `31` `32` |
| `i64.eqz` | a → r | 1 if a is 0, else 0 (the `!` of a bool in alang) | `33` |
| `i64.shl` `i64.shr` | a b → r | a shifted left, or right with the sign kept, by b bits | `34` `35` |
| `i64.shr_u` | a b → r | a shifted right by b bits, with zeros from the left | `36` |
| `i64.load [OFF]` | a → v | the 64 bits in memory at address a + OFF | `46` `00` i32 |
| `i64.load8_u [OFF]` | a → v | the byte at address a + OFF, as a number from 0 to 255 | `46` `0A` i32 |
| `i64.store [OFF]` | a v → | store the 64 bits of v at address a + OFF | `47` `00` i32 |
| `i64.store8 [OFF]` | a v → | store the lowest byte of v at address a + OFF | `47` `0A` i32 |
| `i64.load32_s [OFF]` `i64.load32_u [OFF]` | a → v | the 4 bytes at a + OFF as a number with or without the sign | `46` `04` i32, `46` `08` i32 |
| `i64.load16_s [OFF]` `i64.load16_u [OFF]` | a → v | the 2 bytes at a + OFF, with or without the sign | `46` `05` i32, `46` `09` i32 |
| `i64.load8_s [OFF]` | a → v | the byte at a + OFF as a number from -128 to 127 | `46` `06` i32 |
| `i64.store32 [OFF]` `i64.store16 [OFF]` | a v → | store the lowest 4 or 2 bytes of v at a + OFF | `47` `04` i32, `47` `05` i32 |
| `f32.load [OFF]` | a → v | the float of 4 bytes at a + OFF, as a double | `46` `0B` i32 |
| `f32.store [OFF]` | a v → | the double v rounded to a float of 4 bytes, stored at a + OFF | `47` `0B` i32 |
| `bf16.load [OFF]` | a → v | the bfloat16 at a + OFF (the upper half of a float of 4 bytes), as a double | `46` `0C` i32 |
| `bf16.store [OFF]` | a v → | v rounded to a float of 4 bytes and then to a bfloat16, stored at a + OFF | `47` `0C` i32 |
| `syscall N` | nr a1 ... aN → r | system call number nr with N arguments, N from 0 to 6 | `63` u8 |
| `br LABEL` | | jump | `50` u32 |
| `br_if LABEL` | c → | jump if c is not 0 | `51` u32 |
| `br_ifz LABEL` | c → | jump if c is 0 | `52` u32 |
| `call @NAME N` | a1 ... aN → r | call a function with N arguments | `60` u32 u8 |
| `call_builtin NAME N` | a1 ... aN → r | call a builtin of the virtual machine | `61` u8 u8 |
| `call_ptr N` | f a1 ... → r | call the function value f; N counts f and its arguments | `62` u8 |
| `ret` | r → | return r to the caller; in `main`, stop the program | `54` |
| `ret2` | r s → | return two results: r as the result of the call, s for `push_ret2` | `55` |
| `push_ret2` | → s | right after `call` or `call_ptr`: the second result of the function called | `56` |
| `retn N` | r w2 ... wN → | return N words, 3 to 8: r as the result of the call, the others for `push_retn` | `57` u8 |
| `push_retn K` | → wK | the word K (2 to 8) of the results of the function called: `push_retn 2` right after `call` or `call_ptr`, then 3, 4, ... | `58` u8 |
| `yield` | v → | in a coroutine: hand v to the resumer and pause; in machine code in a `.func`: drop v | `90` |
| `coro_ret` | v → | in a coroutine: hand v to the resumer and finish; in machine code in a `.func`: return v | `91` |
| `halt` | | stop the program | `FF` |

Bytecode numbers are hexadecimal; operands are little-endian. Branch and
call operands in bytecode are offsets from the start of the code.

A division by 0 is up to the processor (0 on aarch64, the end of the
program on x86-64 and in WebAssembly): the compiler writes a test of the
divisor in front of it, with a call of `bounds_fail`. The lowest number of
64 bits divided by -1 is itself on every processor, and the remainder 0.

`ret` at the start of a line is the declaration when a name follows it and
the instruction when nothing follows.

`ret2` returns two words, which is how a function returns a slice (its
address and its length). The first is the result of the call like that
of `ret`; `push_ret2` must come right after the `call` or `call_ptr`, with
no label in between, and pushes the second. In machine code the two are
in the registers of a structure of two words in the C calling convention
(x0 and x1, rax and rdx), so a C function that returns such a structure
can be called this way too. A `.coro` has one result and cannot use
`ret2`.

`retn N` returns 3 to 8 words, the first pushed first: the first is the
result of the call, and `push_retn 2`, `push_retn 3`, ... push the others,
one after the other right after the `call` or `call_ptr`, in that order,
with no label in between. The caller may stop before the last word; the
words it does not take are lost. This is how a function with several
results returns them (`SYNTAX.md`, "Several results"). In machine code
the words are in x0 to x7 on aarch64 and in rax, rdx, rcx, rsi, rdi, r8,
r9 and r10 on x86-64; in WebAssembly the second is where `ret2` puts it
and the others in globals of their own. A `.coro` cannot use `retn`, and
a kernel function cannot use `retn` or `push_retn`.

### Calls

The caller pushes the arguments from first to last and then calls. The
called function starts with a fresh set of slots, with the arguments in
slots 0 to N-1. `ret` takes the result from the top of the stack; the
caller finds it on the stack in place of the arguments. Every function
returns one value: the compiler ends a function that has no result with
`push_null` and `ret`.

### Memory and system calls

The load and store instructions read and write the memory of the running
program at an address taken from the stack. OFF is a constant added to the
address; it may be left out and is then 0, and it must fit in a signed
32-bit number. The compiler writes them for `__mem_load`, `__mem_store`,
`__byte_load` and `__byte_store`, always with offset 0:

```
;; __mem_store(p, __byte_load(s, 3))
    push_local p
    push_local s
    push_i64 3
    i64.add
    i64.load8_u
    i64.store
```

`syscall N` calls the kernel. The call number lies on the stack below the
N arguments; the result is what the kernel returns. The numbers are those
of the system the program runs on (`write` is 4 on macOS and FreeBSD, 1 on
Linux x86-64, 64 on Linux aarch64), so a program that uses `syscall` is
written for one system. The compiler writes it for `__syscall(nr, a1,
...)`. The calls a program usually needs have builtins that carry the
name of the call in place of its number (see "System calls by name");
assembly that uses those is the same for every system, and `syscall` is
left for the calls that have no name.

A negative result means that the call failed, on every system: it is the
error number with a minus sign (`-2` when a file does not exist). Linux
returns it like that. macOS and FreeBSD return the positive error number
and set the carry flag, so the machine code for these two negates the
result when the carry flag is set.

In bytecode the three are `LOAD_PTR` (`46`), `STORE_PTR` (`47`) and
`SYSCALL_RAW` (`63`). `LOAD_PTR` and `STORE_PTR` take one byte for the type
of the value in memory and four bytes for the offset; the type numbers are
those of design document 15 (0 i64, 4 i32, 5 i16, 6 i8, 8 u32, 9 u16,
10 u8), and 11 for f32 and 12 for bf16, which document 15 does not have.
A load of a whole number widens it to 64 bits, with the sign for i32, i16
and i8; a store writes the lowest bytes. A float in a slot is always the
64 bits of a double: `f32.load` and `bf16.load` widen the float in memory
exactly, `f32.store` rounds to nearest even, and `bf16.store` rounds to a
float of 4 bytes and that to nearest even again, as PyTorch and Eigen
convert a double to bfloat16. A NaN stays a NaN with its sign (a quiet
one). Document 15 also has `LOAD` (`71`), `STORE` (`72`) and
`SYSCALL` (`B0`). They are not used here, because they mean something
else: `LOAD` and `STORE` address a heap that belongs to the virtual
machine by a constant offset, and `SYSCALL` picks from a table of the
virtual machine's own calls. Code that a compiler can be written in needs
addresses of the real machine and the calls of the real kernel.

The interpreter in `parser.al` (`--run-dfvm`) runs the loads and stores
in memory that `alloc` and the heap gave: it hands out pieces of one block of 64 MiB
of its own, and a load or store anywhere else (a string, which the
interpreter keeps as an offset into its own buffer, or an address from
outside) stops it with `the interpreter loads and stores only in memory
that alloc gave; assemble the program to an object file`. A float in
memory goes in and out as in machine code, bit for bit (`f32.load`
widens exactly, `f32.store` and `bf16.store` round to nearest even).
The builtins `mem_load_f32`, `mem_store_f32` and `mem_load_bf16` work
there too. `syscall` stops it with `the interpreter does not run system
calls and the builtins of the machine; assemble the program to an object
file`, and so do the vector kernels from 101 on.
It runs all other instructions of functions and coroutines, also those
without a sign and those of several results.

### Strings

`push_str` takes a string in double quotes. These escapes are read:
`\"`, `\\`, `\n`, `\t`, `\r` and `\xHH` (two hexadecimal digits). The
compiler writes every byte outside printable ASCII as `\xHH`. A string
cannot hold a zero byte, since strings end with one in the string table.

### Builtins

`call_builtin` names a service of the virtual machine. Each one takes its
arguments from the stack and leaves one result (0 when it has nothing to
return). A builtin may also be given by its number. In alang a builtin
NAME is `__NAME`, which the libraries call; programs use the libraries
and the names without `__` that the compiler turns into builtins
(`str_cat` is `__str_cat`, `chan_send` is `__chan_send_b`,
`io_wait_read(fd)` is `__io_wait(fd, 1)`, `io_wait_read_for(fd, ms)` is
`__io_wait_until(fd, 1, __clock_ns() + ms * 1000000)`;
`docs/guide/builtins.md`, "For programs").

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
| | | | | 31 | `alloc` |
| | | | | 32 | `coro_self` |
| | | | | 33 | `coro_switch` |
| | | | | 34 | `yield_to` |
| | | | | 35 | `coro_port` |
| | | | | 36 | `alloca` |
| 37 | `release` | 42 | `region_destroy` | 46 | `slab_destroy` |
| 38 | `prefetch` | 43 | `slab_create` | 47 | `mem_load_f32` |
| 39 | `region_create` | 44 | `slab_alloc` | 48 | `mem_store_f32` |
| 40 | `region_alloc` | 45 | `slab_free` | 49 | `mem_load_bf16` |
| 41 | `region_reset` | | | | |
| 50 | `os_read` | 58 | `os_seek` | 66 | `socket_setsockopt` |
| 51 | `os_write` | 59 | `socket_create` | 67 | `socket_getsockopt` |
| 52 | `os_open` | 60 | `socket_bind` | 68 | `socket_inet` |
| 53 | `os_create` | 61 | `socket_listen` | 69 | `os_poll` |
| 54 | `os_close` | 62 | `socket_accept` | 70 | `os_set_nonblock` |
| 55 | `os_unlink` | 63 | `socket_connect` | 71 | `target_os` |
| 56 | `os_exit` | 64 | `socket_send` | 72 | `target_cpu` |
| 57 | `os_mprotect` | 65 | `socket_recv` | 73 | `chan_len` |
| | | | | 74 | `os_map_file` |
| | | | | 75 | `clock_ns` |
| | | | | 76 | `socket_pair` |
| | | | | 77 | `socket_peername` |
| | | | | 78 | `mem_grow` |
| 80 | `atomic_load` | 87 | `thread_wait` | 94 | `chan_close` |
| 81 | `atomic_store` | 88 | `thread_wake` | 95 | `chan_can_recv` |
| 82 | `atomic_add` | 89 | `thread_yield` | 96 | `chan_wait_recv` |
| 83 | `atomic_cas` | 90 | `cpu_count` | 97 | `alloc_record` |
| 84 | `atomic_swap` | 91 | `par_for` | 98 | `thread_start` |
| 85 | `fence` | 92 | `par_workers` | 99 | `rt_data` |
| 86 | `thread_spawn` | 93 | `par_set_workers` | | |
| 100 | `fsqrt` | 105 | `vec_max_f32` | 110 | `vec_scale_f32` |
| 101 | `vec_dot_f32` | 106 | `vec_argmax_f32` | 111 | `vec_axpy_f32` |
| 102 | `vec_dot_bf16_f32` | 107 | `vec_add_f32` | 112 | `vec_sqrt_f32` |
| 103 | `vec_sum_f32` | 108 | `vec_sub_f32` | 113 | `vec_bf16_to_f32` |
| 104 | `vec_sumsq_f32` | 109 | `vec_mul_f32` | 114 | `vec_fill_f32` |
| 115 | `vec_matvec_bf16_f32` | 117 | `vec_tanh_f32` | 119 | `vec_f32_to_q8` |
| 116 | `vec_exp_f32` | 118 | `vec_gelu_tanh_f32` | 120 | `vec_bf16_to_q8` |
| 121 | `vec_matvec_q8` | 122 | `vec_f32_to_q8k` | 123 | `vec_matvec_q4k` |
| 124 | `vec_matvec_q6k` | 125 | `vec_matvec_q4_0` | | |
| 140 | `sched_set_workers` | 141 | `f32_round` | 142 | `bounds_fail` |
| 143 | `io_wait` | 144 | `chan_take` | 145 | `u2f` |
| 146 | `f2u` | 147 | `print_num` | 148 | `str_fmt_u64` |
| 149 | `str_fmt_f64` | 150 | `str_fmt_f32` | 151 | `flt` |
| 152 | `fle` | 153 | `fgt` | 154 | `fge` |
| 155 | `feq` | 158 | `heap_alloc` | 159 | `heap_free` |
| 160 | `chan_send_n` | 161 | `chan_recv_n` | 162 | `os_alloc` |
| 163 | `os_release` | 164 | `arena_new` | 165 | `arena_take` |
| 166 | `arena_free` | 167 | `arena_str` | 168 | `chan_free` |
| 169 | `os_time` | 170 | `os_entropy` | 171 | `os_sync` |
| 172 | `os_truncate` | 173 | `os_rusage` | 174 | `time_ns` |
| 175 | `random` | 176 | `mem_peak` | 177 | `os_fork` |
| 178 | `os_exec` | 179 | `os_wait` | 180 | `os_dup2` |
| 181 | `socket_sendto` | 182 | `socket_recvfrom` | 183 | `io_wait_until` |
| 184 | `hash_str` | 185 | `catch_set` | 186 | `catch_jump` |
| 187 | `select` | 188 | `select_try` | 189 | `popcount` |
| 190 | `clz` | 191 | `ctz` | 192 | `os_getpid` |
| 193 | `os_proc_usage` | 194 | `os_mkdir` | 195 | `os_rename` |
| 196 | `os_rmdir` | 197 | `os_readdir` | 198 | `os_create_new` |
| 199 | `os_flock` | 200 | `target_has` | 201 | `os_getuid` |
| 202 | `os_getgid` | 203 | `os_setsid` | 204 | `os_kill` |
| 205 | `os_chdir` | 206 | `os_getrlimit` | 207 | `os_setitimer` |
| 208 | `os_fcntl` | 209 | `os_ioctl` | 210 | `os_link` |
| 211 | `os_fstat` | 212 | `os_wait_try` | 213 | `os_unmount` |
| 214 | `os_sigmask` | 215 | `socket_shutdown` | 216 | `socket_sendmsg` |
| 217 | `socket_recvmsg` | | | | |

`mem_grow` is for the web only (see "The web"). The number 79 is kept for
one more system call by name; 169 to 173, 177 to 182, 192 to 199 and 201
to 217 are system calls by name too, and 174 to 176 builtins of the
runtime made of them (see "System calls by name"). 200, `target_has`, is
what the program has (see "What a host must have"). The
builtins from 80 to 99, 140, 143, 144 and 168 are threads, atomic
memory, the parallel loop, the close of channels, the workers of a
scheduler, waiting for descriptors and the memory of a channel given
back (see "Threads and atomic memory"). The builtins from 100 to 139 are the
vector kernels (see "Vector kernels"); 122 to 139 are kept for more of
them.

`popcount`, `clz` and `ctz` take a whole number of 64 bits and count
bits: `popcount` those that are 1, `clz` the 0 bits above the highest 1
bit and `ctz` the 0 bits below the lowest one; `clz` and `ctz` of 0 are
64. Each is an instruction or two of the processor (`cnt` and `addv` on
the vector registers, `clz`, `rbit`; `popcnt`, `bsr`, `bsf`, so the
x86-64 code needs a processor that has `popcnt`: every one since 2008;
`i64.popcnt`, `i64.clz`, `i64.ctz` on the web), in every kind of
function, and the interpreter has them too. In alang they are
`popcount(x)`, `clz(x)` and `ctz(x)`.

On aarch64 the count of `popcount` goes through a vector register
(`fmov`, `cnt`, `addv`, `fmov`), which takes about a dozen cycles on an
Apple processor: much, where the count is on the way to the next
address, as in a table with bit maps. The Apple processors from the M4
on count the bits of a register in one instruction (`cnt x, x`,
FEAT_CSSC). So a program for macOS asks the system once, when it starts
(`sysctlbyname` of `hw.optional.arm.FEAT_CSSC`, system call 274), and
keeps the answer in a word behind its globals; `popcount` in a kernel
function and in a register function tests the word and takes the one
instruction where there is one (five instructions more in the code, two
of them run). `--popcount=vector` leaves the word and the test out: the
count is always the four instructions. Programs through the C library
(`--libc`, iOS) and for Linux and FreeBSD have no such word.

`f32_round` takes a double and gives the nearest float of 4 bytes, as a
double again (round to nearest even): the compiler writes it after every
operation on `f32` values. `bounds_fail` takes a file name, a line, and
two numbers, writes one line on the standard error and stops the program
with status 101; the compiler calls it when a check of a slice fails.
The upper 32 bits of the line say which line: 0 `FILE:LINE: index I out
of range for length N`, 1 `FILE:LINE: range end I out of range for
length N`, 2 `FILE:LINE: range starts at I but ends at N`, 3 `FILE:LINE:
division by zero`, 4 `FILE:LINE: no memory for I elements of N
bytes`, 5 `FILE:LINE: requires does not hold` (`ensures`, `invariant`,
`assert` or `decreases` for I 2, 3, 4 or 5: a contract, `SYNTAX.md`
"Contracts"). The interpreter in `parser.al` runs both, `fsqrt`,
`alloc`, `os_alloc`, `heap_alloc`, `alloc_record` and the arenas (from a
block of its own; `release`, `os_release`, `heap_free`, `arena_free`
and `chan_free` keep the memory) and the builtins from 145 on; the other builtins from
31 on are machine code only. The numbers
156 and 157 are not used.

`chan_len` gives the number of values waiting in a channel. It is what a
coroutine that waits for an empty channel asks (see "Coroutines in
machine code") and works in machine code only.

A float is the 64 bits of a double in a stack slot, like any other
value. `fadd`, `fsub`, `fmul` and `fdiv` take two floats and give one;
`f2i` gives the whole number of a float, rounded toward zero; `i2f`
gives the float of a whole number, `u2f` that of one without a sign, and
`f2u` the number without a sign of a float (0 for a negative one). `flt`,
`fle`, `fgt`, `fge` and `feq` compare two floats and give 1 or 0: a NaN is
not less, not greater and not equal, and 0.0 equals -0.0. (The negative of
a float is its highest bit changed, with `i64.xor`.)

`print_num` takes a value and a number that says what it is: 0 a number
without a sign, 1 a double, 2 a double that holds an f32, and 4 more for a
line end behind it. `str_fmt_u64`, `str_fmt_f64` and `str_fmt_f32` give the
same text as a new string, as `str_fmt_int` does for a number with a sign.
A float is written with the fewest digits that give the same double (or
f32) back, and of those the nearest to it, with a point or an exponent:
`0.1`, `2.0`, `1e16`, `1.5e-7`; from 1e16 on and below 0.00001 with the
exponent; `inf`, `-inf`, `NaN`, `-0.0`. These builtins are functions of the
runtime, which compute with whole numbers only, so the text is the same on
every processor, and the interpreter has a copy of them.

`str_eq` compares the bytes of two strings. 0, the address of no string,
is the same as 0 only.

`hash_str` gives a hash of the bytes of a string: FNV-1a of 64 bits (from
0xcbf29ce484222325, each byte xored in and then times 0x100000001b3),
times 0x9e3779b97f4a7c15, with its high 32 bits xored into the low ones;
0 for the string 0. It is `hash(s)` of a string in alang. `hash(x)` of a
whole number or a `bool` is no builtin: the compiler writes `x` times
0x9e3779b97f4a7c15, with the same xor, so that two equal values have the
same hash whatever their type.

`select(s)` waits until an arm of the select of the record `s` can go,
does it and gives its number; `select_try(s)` does the same without
waiting and gives -1 when no arm can go (`SYNTAX.md`, "select"). Both
give `n` for `after` when its time has come, `n + 1` for `_`, and -2
when every channel is closed and there is no time. The record, which the
compiler writes on the heap (`alloc`) and gives back after the call:

| Offset | What |
|---|---|
| +0 | `n`, the number of arms with a channel |
| +8 | 1 with an arm `_` (no waiting), 2 with `after`; the runtime uses 4 |
| +16 | the time of `after` (`time_ns`) |
| +24 | the value that a receive took |
| +32 to +63 | the runtime's: the state of the wait, how many may still touch the record, the coroutine or the word a thread sleeps on |
| +64 | for each arm 24 bytes: the channel, 1 to receive or 2 to send, the value to send |
| then | 64 bytes for each arm, the runtime's |

The arms are tried in their order. While none can go, a coroutine is on
the waiting list of every channel of the select through a proxy of 64
bytes in the record that stands for it there (+8 of a proxy is -1, where
a frame has its code), and with a time it waits for that as for a
descriptor (see "Coroutines in machine code"); a thread sleeps on a word
of the record that a proxy wakes, or looks again every millisecond with
a time. Both run in machine code and in a WebAssembly module, not in the
interpreter.

`catch_set(buf)` keeps in the 176 bytes at `buf` the registers that a
function keeps for its caller (`x19` to `x30` and `d8` to `d15` on aarch64;
`rbx`, `rbp`, `r12` to `r15` on x86-64), the stack pointer and the place
behind it, and gives 0. `catch_jump(buf, code)` puts them back and goes on
behind that `catch_set`, which gives `code` then (not 0): it leaves every
function that was called since, as `setjmp` and `longjmp` of C do, so the
function of the `catch_set` must not have returned. Values of that
function that it changed since may be those of the time of `catch_set`. A
WebAssembly module cannot come back: `catch_set` gives 0, and
`catch_jump` stops it. The runtime comes back with them from a failure
(`bounds_fail`): a guard is 208 bytes, the registers, the address of the
text of the failure (+176, pages of `os_alloc`), its length (+184), the
status the program would stop with (+192) and the guard around it (+200);
the guard of a coroutine of a scheduler of workers is at +48 of the record
of its worker while it runs. `bounds_fail` writes its text and stops the
program only when there is none; with one, it goes back to it with 1. A
scheduler whose +2296 a program sets to 1 runs every coroutine under a
guard: a coroutine that fails has ended then, with 6 at +32 of its frame,
the address of the text at +24, and its length plus 2^32 times the status
at +40 (`lib/graph.al`, a graph whose nodes say what a failure does).

`fprint` prints the whole part of a
float and a line end. `make_f64` builds the float of a literal from
three numbers, its whole part, the digits behind the point as a number,
and how many digits these are: `3.25` is `push_i64 3`, `push_i64 25`,
`push_i64 2`, `call_builtin make_f64 3`, and the value is 3 + 25 / 100
computed with floats. In machine code these are the float instructions
of the processor. The interpreter in `parser.al` computes the same bits
with whole numbers (`fadd`, `fsub`, `fmul`, `fdiv`, `fsqrt`, `i2f`,
`f32_round` round to nearest even as the processor does, also below the
smallest normal double and up to infinity), so a program with floats
prints the same numbers there as in machine code. Where the two
processors differ, the interpreter does as aarch64: an invalid operation
(infinity minus infinity, 0 times infinity, 0 / 0, the root of a
negative number) gives the NaN `0x7FF8000000000000` (x86-64:
`0xFFF8000000000000`), a NaN operand comes out made quiet, and `f2i` of
a NaN is 0 and of a float out of range the nearest whole number of 64
bits.

`alloc` takes a number of bytes and returns the address of that much new
memory, filled with zeros, or 0 or a negative number when there is none;
`release` takes the address and the same number of bytes and gives the
memory back, with the result 0, or a negative number when it is no
memory of `alloc`. From 1 to 32,768 bytes the memory is a piece of the
heap at an address that 16 divides (see below), which the next `alloc`
of about that size gets again; a larger one is whole pages from the
kernel, which `release` gives back (`os_alloc`, `os_release`). So is
what `release` gets with 0 bytes or fewer, or with an address below 4096
or one that 16 does not divide: the kernel refuses it. Both work in
every thread. A piece has no header, and `release` must have the number
of bytes that `alloc` had: with another number the piece would go to
the list of another size. `alloc` and `release` are machine code calls
of `@rt.alloc` and `@rt.release` in the runtime; in alang they are
`__malloc(n)` and `__release(p, n)`.

`os_alloc` takes a number of bytes and gives that many bytes of zeros as
whole pages from the kernel (one `mmap`), at an address that the size
of a page divides, or a negative number; `os_release` takes the address
and the number of bytes and gives the pages back (`munmap`), with the
result of the system call. They are the memory that `mprotect` may
change, a stack of a thread, a chunk of the heap, and what `release`
does not take. In alang they are `__os_alloc(n)` and `__os_release(p,
n)`.

`heap_alloc` takes a number of bytes and gives memory for them, filled
with zeros, at an address that 16 divides, or 0 when there is none: as
`alloc`, but 0 bytes get a piece of 16. `heap_free` takes the address
and the number of bytes asked for; its result is 0, and the address 0 is
allowed. The compiler uses them for `make(T)` and `free(p)`, and for
structs on their way through a channel; `make([T], n)` is an `alloc` of
`n` times the size of a `T` (1 byte for `n` = 0) and `free(xs)` the
`release` of those bytes. In alang they are `__heap_alloc(n)` and
`__heap_free(p, n)`.

`arena_new`, `arena_take`, `arena_free` and `arena_str` are the memory of
a `region { ... }` block of alang. `arena_new` takes nothing and gives a
new arena, or 0. `arena_take` takes an arena and a number of bytes and
gives that many bytes of zeros from it, at an address that 16 divides,
or 0 when there is no memory; nothing gives such a piece back alone.
`arena_free` takes an arena and gives all of its memory back, the arena
too, with the result 0 (the arena 0 is allowed). `arena_str` takes a
string that a builtin of strings has just made (a piece of `n + 1`
bytes of the heap) and an arena, and gives the same string as a piece of
the arena; the piece of the heap goes back. The compiler writes
`arena_new` at the start of the block, keeps the arena in a local of the
function, writes `arena_take` for `make(T)` and `make([T], n)` in the
block (the arena first, then the bytes), `arena_str` behind
`str_cat`, `str_fmt_int`, `str_fmt_u64`, `str_fmt_f64` and
`str_fmt_f32` (the string first, then the arena), and `arena_free` at its
end and before every `return`, `break` and `continue` that leaves it.
An arena belongs to one call of a function and has no lock.

Up to 32,768 bytes a piece comes in one of 40 sizes, four to each power
of two (16, 32, ..., 128, 160, 192, 224, 256, 320, ...), cut from chunks
of 64 KiB from `os_alloc` that stay with the program. The lists of free
pieces have one lock. A struct on its way through a channel is a piece
that one coroutine asks for and another gives back, for every value, and
so is every string a coroutine joins; so every worker of a scheduler
(see "The scheduler") has lists of its own for the 28 sizes up to 4,096
bytes, in the memory of the scheduler. A coroutine that a worker runs
takes from there and gives back to there without the lock; an empty list
gets a batch of pieces at once (16, or about 8 KiB of the sizes above
512 bytes), a list with more than three batches gives two back, and all
go back when the run of the worker ends. With 20 chains of nodes that
hand each other structs, 300,000 values each took 3.5 s before (41 s of
processor time, most of it waiting for the lock) and take 0.17 s now (M5
Max). A million strings that four coroutines join and give back took
1.3 s when each was a `mmap` and a `munmap`, and take 32 ms (9 ms on
four workers).

`coro_create` takes the function of the coroutine, followed by the
coroutine's arguments. The function is written `push_fn_name @counter`,
which is another name of `push_fn`: in bytecode the code offset of the
function, in machine code its address. A name that is not a function of
the file is an error. The compiler writes `push_fn_name` for every name
that is not a variable.

`coro_self` and `coro_switch` work in machine code only, like `os_release`.
They are what the runtime builds coroutines from (see "Coroutines in
machine code"): `coro_self` gives the coroutine that is running, 0
outside of every coroutine, and `coro_switch` takes a coroutine and runs
it until its next `yield` or its end. It does not look at whether the
coroutine has finished; `coro_resume` does. In alang they are
`__coro_self()` and `__coro_switch(c)`.

`yield_to`, `coro_port` and `alloca` work in machine code only as well.
`yield_to` takes a port number and a value and, in a `.coro`, yields the
value like `yield` after it has noted the port in the coroutine; its
value is the value it yielded. In a `.func` it only gives the value.
`coro_port` takes a coroutine and gives the port of its last `yield_to`,
0 before the first one. This is how a coroutine with several outputs
tells its resumer which output a value belongs to. In alang they are
`__yield_to(port, v)` and `__coro_port(c)`.

`alloca` takes a number of bytes and gives the address of that much
memory on the stack of the running function, at an address that 16
divides. The memory is not set to zero and is gone when the function
returns. Values that lie on the stack when `alloca` runs end up above
the new memory and are lost for the instructions after it, so a program
calls it with nothing else on the stack: `mut p = __alloca(n)` in alang.

The builtins from 38 on work in machine code only as well; in alang
each is its name with `__` in front. `prefetch` takes an address and asks the processor
to fetch the memory there before the program uses it (`prfm pldl1keep`,
`prefetcht0`); nothing else changes and the result is 0.

`mem_load_f32` takes an address and gives the float of 4 bytes there,
widened to the 64 bits every float has on the stack. `mem_load_bf16`
does the same for a float of 2 bytes, which is the upper half of a
4-byte float. `mem_store_f32` takes an address and a float, rounds the
float to 4 bytes and stores them; its result is 0. The builtin itself
takes the value for a float; the compiler writes `i2f` in front when the
source gives `__mem_store_f32` a whole number. These three are
instructions of the processor.

The region and slab builtins are two allocators on top of `alloc`,
written in alang (see "The runtime written in alang"), with the layout
and the results of the C runtime of the C bootstrap (at the tag
`c-bootstrap`). A region
hands out memory piece by piece and takes it back all at once:
`region_create` takes a number of bytes and gives a region with that
much room; `region_alloc` takes a region and a number of bytes and gives
the address of a piece of that size, rounded up to a multiple of 8, or 0
when the region has less than that left; `region_reset` makes the region
hand out its memory from the start again; `region_destroy` gives the
memory back to the kernel. A slab is a pool of objects of one size:
`slab_create` takes the size of an object, the number of objects and an
alignment (a power of two; the size is rounded up to a multiple of it,
and to 8 at least); `slab_alloc` takes a slab and gives a free object,
or 0 when all are taken; `slab_free` takes a slab and an object and puts
the object back, to be the next one handed out; `slab_destroy` gives the
memory back. Every one of them gives 0 where it has nothing else to
return, and a create gives 0 when the kernel has no memory.

### System calls by name

The builtins from 50 on are calls of the kernel that carry a name. The
assembly says which call is meant, and the assembler writes the number,
the arguments and the values that the kernel of its target wants. So
the compiler writes the same assembly for every system and processor,
and `--target` of the assembler alone decides what a program runs on.
The assembler holds one table for this (`os_nr`, `os_value` and
`os_call` in `selfhost/dfvm_as/systems.al`); a new system is
one more column there.

| Builtin | Arguments | Result | The system call |
|---|---|---|---|
| `os_read` | file, address, bytes | bytes read | `read` |
| `os_write` | file, address, bytes | bytes written | `write` |
| `os_open` | path, access (0 read, 1 write, 2 both) | file | `open`; `openat` on aarch64 Linux |
| `os_create` | path, mode | file | `open` for writing, which creates the file or empties it |
| `os_close` | file | 0 | `close` |
| `os_unlink` | path | 0 | `unlink`; `unlinkat` on aarch64 Linux |
| `os_exit` | status | does not return | `exit`; `exit_group` on Linux, which ends every thread |
| `os_mprotect` | address, bytes, protection (1 read, 2 write, 4 execute) | 0 | `mprotect` |
| `os_seek` | file, offset, from (0 start, 1 here, 2 end) | new offset | `lseek` |
| `socket_create` | family, kind, protocol | socket | `socket` |
| `socket_bind` | socket, address, bytes | 0 | `bind` |
| `socket_listen` | socket, queue length | 0 | `listen` |
| `socket_accept` | socket | new socket | `accept` with no address |
| `socket_connect` | socket, address, bytes | 0 | `connect` |
| `socket_send` | socket, address, bytes, flags | bytes sent | `sendto` with no address |
| `socket_recv` | socket, address, bytes, flags | bytes received | `recvfrom` with no address |
| `socket_setsockopt` | socket, level, option, address, bytes | 0 | `setsockopt` |
| `socket_getsockopt` | socket, level, option, address, address of the length | 0 | `getsockopt` |
| `socket_pair` | family, kind, protocol, address of two 4-byte descriptors | 0 | `socketpair` |
| `socket_peername` | socket, address, address of the 4-byte length (in: the room, out: the bytes written) | 0 | `getpeername`: the address of the other end of a connection |
| `socket_sendto` | socket, address of the bytes, bytes, flags, socket address, its bytes | bytes sent | `sendto`: a datagram to that address |
| `socket_recvfrom` | socket, address of the room, bytes, flags, socket address, address of its 4-byte length (in: the room, out: the bytes written) | bytes received | `recvfrom`: a datagram and the address it came from |
| `os_poll` | descriptors, count, milliseconds | how many are ready | `poll`; `ppoll` on aarch64 Linux, with the time built on the stack |
| `os_set_nonblock` | file | 0 | `fcntl` twice: read the flags, set them with `O_NONBLOCK` added |
| `os_map_file` | file, bytes | the address of the file's first byte | `mmap` of the file from its start, for reading only (`PROT_READ`, `MAP_PRIVATE`) |
| `os_time` | address of 16 bytes | 0 | the time of day: the seconds since 1970-01-01 UTC at the address, and at +8 the microseconds in 4 bytes on macOS and iOS (`gettimeofday`), the nanoseconds elsewhere (`clock_gettime` of `CLOCK_REALTIME`) |
| `os_entropy` | address, bytes (at most 256) | 0 on macOS and iOS, the bytes elsewhere | random bytes of the kernel: `getentropy`; `getrandom` with no flags on Linux and FreeBSD |
| `os_sync` | file | 0 | what was written to the file is on the disk: `fcntl` with `F_FULLFSYNC` (51) on macOS and iOS, which also has the disk write its cache, `fsync` elsewhere |
| `os_truncate` | file, bytes | 0 | `ftruncate`: the file is that long; what is added reads as 0 |
| `os_rusage` | address of 144 bytes | 0 | `getrusage` of the program (`RUSAGE_SELF`): the processor time of the program and its kernel, two times of 16 bytes, at +0 and +16; the most memory it has held at +32, in bytes on macOS and iOS, in KiB on Linux and FreeBSD |
| `os_fork` | none | the number of the new process; 0 in the new process | `fork`, a copy of the program with one thread; `clone` with `SIGCHLD` on aarch64 Linux. On macOS the kernel gives the new process its own number and 1 in `x1`; the code makes that 0 |
| `os_exec` | path, address of the arguments, address of the environment | does not return; the error when it fails | `execve`: the program of the file in place of this one, in this process. The arguments and the environment are addresses of strings, 0 at the end; the first argument is the name of the program |
| `os_wait` | process, address of 4 bytes | the number of the process that ended | `wait4(process, address, 0, 0)`: waits for the end of the process (-1: any), and writes its status as the kernel gives it: `(status >> 8) & 255` is the status it ended with when `status & 127` is 0, else that is the signal that ended it |
| `os_dup2` | file, number | the number | `dup2`: the number names the file too, after closing what it named; `dup3` with no flags on aarch64 Linux |
| `os_getpid` | none | the number of the process | `getpid` |
| `os_mkdir` | path, permissions | 0 | `mkdir`; `mkdirat` on aarch64 Linux |
| `os_rename` | path, new path | 0 | `rename`, in one step: what was at the new path is replaced; `renameat` on aarch64 Linux |
| `os_rmdir` | path | 0 | `rmdir`: an empty directory is gone; `unlinkat` with `AT_REMOVEDIR` (512) on aarch64 Linux |
| `os_readdir` | directory open to read, address of the room, bytes, address of 8 bytes | the bytes written, 0 at the end | the next entries of the directory, as many as fit, in the `struct dirent` of the system: `getdirentries64` on macOS (the name at +21, its length in 2 bytes at +18, its kind at +20; the room must hold an entry with the longest name, 1048 bytes), `getdents64` on Linux (the name at +19 ended by a zero byte, the kind at +18), `getdirentries` on FreeBSD (the name at +24, its length at +20, the kind at +18); the length of each entry is at +16 on all three, and the kinds are the same (4 a directory, 8 a file, 10 a link, 0 not known). macOS and FreeBSD write where they got to at the 8 bytes. `lib/os.al` reads the three (`os_dir_next`) |
| `os_create_new` | path, permissions | file | `open` with `O_WRONLY`, `O_CREAT` and `O_EXCL`: a new file, or `-17` (`EEXIST`) when there is one at the path, also when two programs try at once |
| `os_flock` | file, how (1 shared, 2 alone, 8 none; 4 more: do not wait) | 0 | `flock`, a lock on the whole file; the same numbers on every system |
| `os_getuid`, `os_getgid` | none | the user, the group | `getuid`, `getgid` |
| `os_setsid` | none | the number of the new session | `setsid`: a session and a group of processes of its own; an error for the leader of a group |
| `os_kill` | process (`-N`: the group N, 0: this group), signal | 0 | `kill`; on macOS with its third argument 1, the POSIX way. The numbers of the signals are those of the system (`SIGTSTP` 18 on macOS and FreeBSD, 20 on Linux) |
| `os_chdir` | path | 0 | `chdir`: another working folder |
| `os_getrlimit` | resource, address of 16 bytes | 0 | `getrlimit`: the limit now and the highest; the numbers of the resources are those of the system (`RLIMIT_NOFILE` 8 on macOS and FreeBSD, 7 on Linux) |
| `os_setitimer` | which, address of the new 32 bytes, address for the old (0: none) | 0 | `setitimer` |
| `os_fcntl` | file, command, value | what the command gives | `fcntl`; the commands are those of the system (`F_GETFD` 1, `F_DUPFD` 0 on all; `F_GETPATH` 50 on macOS only) |
| `os_ioctl` | file, request, address | what the request gives | `ioctl`; the requests are those of the system |
| `os_link` | path, new path | 0 | `link`: a second name of the file, an error when there is a file at the new path; `linkat` on aarch64 Linux |
| `os_fstat` | file, address of 256 bytes | 0 | `fstat`, in the `struct stat` of the system (`fstat64` on macOS, that of FreeBSD 12): the size at +96 on macOS, +48 on Linux, +72 on FreeBSD |
| `os_wait_try` | process, address of 4 bytes | the number of the process that ended, 0 while it runs | `wait4(process, address, WNOHANG, 0)`, `os_wait` that does not wait |
| `os_unmount` | path, flags | 0 | `unmount`; `umount2` on Linux. The flags are those of the system (`MNT_FORCE` 524288 on macOS and FreeBSD, 1 on Linux) |
| `os_sigmask` | how, address of the set (0: none), address for the old one (0: none) | 0 | `sigprocmask`; `rt_sigprocmask` with sets of 8 bytes on Linux. How and the sets are those of the system (`SIG_BLOCK` 1 on macOS and FreeBSD, 0 on Linux; 4 bytes on macOS, 16 on FreeBSD) |
| `socket_shutdown` | socket, how (0 receiving, 1 sending, 2 both) | 0 | `shutdown`: the other end reads the end of what comes |
| `socket_sendmsg`, `socket_recvmsg` | socket, address of the message, flags | bytes | `sendmsg`, `recvmsg`, with the `struct msghdr` of the system (control messages: descriptors over a socket of the machine) |
| `os_proc_usage` | process, address of 296 bytes | 0 | macOS only: what the kernel counts for the process (`proc_info` with `PROC_INFO_CALL_PIDRUSAGE` and `RUSAGE_INFO_V4`: the `rusage_info_v4` of `proc_pid_rusage`), among it the instructions that the processor ran for the program at +248 and the cycles it took at +256, all its threads together. The other systems have no such call: there the result is not 0 and nothing is written (`lib/perf.al` reads the two numbers) |

Every result is negative when the call failed, as for `syscall`. The
arguments are checked: `call_builtin os_close 2` is the error `this
builtin takes 1 argument`.

Three builtins take no argument and give a number of the target, for
the few places where a program must know it:

| Builtin | Result |
|---|---|
| `target_os` | 0 on macOS, 1 on Linux, 2 on FreeBSD, 3 on the web |
| `clock_ns` | nanoseconds of a clock that never goes back (to measure time; its zero is not a date) |
| `target_cpu` | 0 on aarch64, 1 on x86-64, 2 on the web |
| `socket_inet` | the first two bytes of an IPv4 socket address as a number: 2 on Linux (the family), 528 on macOS and FreeBSD (the length 16 in the first byte, the family 2 in the second) |

What the assembler writes for each system:

| | macOS | Linux aarch64 | Linux x86-64 | FreeBSD |
|---|---|---|---|---|
| `read`, `write`, `open`, `close` | 3, 4, 5, 6 | 63, 64, 56 (`openat`), 57 | 0, 1, 2, 3 | 3, 4, 5, 6 |
| `exit`, `unlink` | 1, 10 | 94 (`exit_group`), 35 (`unlinkat`) | 231 (`exit_group`), 87 | 1, 10 |
| `mmap`, `munmap`, `mprotect` | 197, 73, 74 | 222, 215, 226 | 9, 11, 10 | 477, 73, 74 |
| `lseek`, `fcntl`, `poll` | 199, 92, 230 | 62, 25, 73 (`ppoll`) | 8, 72, 7 | 478, 92, 209 |
| `clock_gettime` (x86-64 only; see `clock_ns`) | | | 228 | 232 |
| `socket`, `bind`, `listen`, `accept`, `connect` | 97, 104, 106, 30, 98 | 198, 200, 201, 202, 203 | 41, 49, 50, 43, 42 | 97, 104, 106, 30, 98 |
| `sendto`, `recvfrom`, `setsockopt`, `getsockopt` | 133, 29, 105, 118 | 206, 207, 208, 209 | 44, 45, 54, 55 | 133, 29, 105, 118 |
| `socketpair`, `getpeername` | 135, 31 | 199, 205 | 53, 52 | 135, 31 |
| `gettimeofday`, `clock_gettime` (`os_time`) | 116, | , 113 | , 228 | , 232 |
| `getentropy` or `getrandom`, `fsync`, `ftruncate`, `getrusage` | 500, 95, 201, 117 | 278, 82, 46, 165 | 318, 74, 77, 98 | 563, 95, 480, 117 |
| `fork`, `execve`, `wait4`, `dup2` | 2, 59, 7, 90 | 220 (`clone`), 221, 260, 24 (`dup3`) | 57, 59, 61, 33 | 2, 59, 7, 90 |
| `getpid`, `proc_info` | 20, 336 | 172, | 39, | 20, |
| `setitimer`, `sigreturn` (for `--profile`) | 83, 184 | 103, (the kernel's own code returns) | 38, 15 (`rt_sigreturn`) | |
| `mkdir`, `rename`, `rmdir` | 136, 128, 137 | 34 (`mkdirat`), 38 (`renameat`), 35 (`unlinkat`) | 83, 82, 84 | 136, 128, 137 |
| the entries of a directory, `flock` | 344 (`getdirentries64`), 131 | 61 (`getdents64`), 32 | 217 (`getdents64`), 73 | 554 (`getdirentries`), 131 |
| `getuid`, `getgid`, `setsid`, `kill` | 24, 47, 147, 37 | 174, 176, 157, 129 | 102, 104, 112, 62 | 24, 47, 147, 37 |
| `chdir`, `getrlimit`, `ioctl`, `link` | 12, 194, 54, 9 | 49, 163, 29, 37 (`linkat`) | 80, 97, 16, 86 | 12, 194, 54, 9 |
| `fstat`, `unmount`, `sigprocmask` | 339 (`fstat64`), 159, 48 | 80, 39 (`umount2`), 135 (`rt_sigprocmask`) | 5, 166 (`umount2`), 14 (`rt_sigprocmask`) | 551, 22, 340 |
| `shutdown`, `sendmsg`, `recvmsg` | 134, 28, 27 | 210, 211, 212 | 48, 46, 47 | 134, 28, 27 |
| Flags of `mmap` for new memory | 4098 | 34 | 34 | 4098 |
| Flags of `open` in `os_create` | 1537 | 577 | 577 | 1537 |
| Flags of `open` in `os_create_new` | 2561 | 193 | 193 | 2561 |
| `O_NONBLOCK` | 4 | 2048 | 2048 | 4 |
| The number in | `x16`, then `svc #0x80` | `x8`, then `svc #0` | `rax`, then `syscall` | `x8` and `svc #0`, or `rax` and `syscall` |
| A failure is | the carry flag | a negative result | a negative result | the carry flag |

`mmap` and `munmap` are the calls of the builtins `os_alloc` and
`os_release`, which have the same table behind them. With the C library
(`--libc`, iOS) the calls of `os_time`, `os_entropy`, `os_sync`,
`os_truncate` and `os_rusage` are the functions `gettimeofday`,
`getentropy`, `fcntl`, `ftruncate` and `getrusage`, and those of
`os_fork`, `os_exec`, `os_wait` and `os_dup2` are `fork`, `execve`,
`wait4` and `dup2` (iOS does not let an app start processes); those of
`os_mkdir`, `os_rename`, `os_rmdir`, `os_readdir` and `os_flock` are
`mkdir`, `rename`, `rmdir`, `__getdirentries64` (which `readdir` of the
C library calls) and `flock`, and those of 201 to 217 the functions of
their names (`getuid`, ..., `unmount`, `sigprocmask`, `shutdown`,
`sendmsg`, `recvmsg`).

A call that has no name is left to `syscall` with its number, which is
that of one system: a library chooses it by `target_os` (as `lib/proc.al`
does for `close_range`, `getcwd` and `prctl`), and the compiler warns on
`__syscall` with a number written there unless the function says its
system in `needs(...)` or the call is inside an `if` of `__target_os()`
(`SYNTAX.md`, "The hosts that a node needs").

### What a host must have

A function of alang may say what the host of a node that calls it must
have (`SYNTAX.md`, "The hosts that a node needs"). The compiler writes it
for two things that the assembler and a daemon read:

```
.extern @amx_matmul i64 i64 : i64
.needs @amx_matmul mlx
.needs @main linux|freebsd,ssd
```

- `.needs @NAME NEEDS` behind the `.extern` of an extern fn that says
  `needs(...)`. When its functions are linked in (an object file, the C
  library, a page; not with `--host-stubs`, which gives them bodies), the
  program has what they need: the builtin `target_has` (200) gives those
  words, `"mlx"` in a program of `tools/mlx/build.sh`, `""` without such
  functions. The assembler reads the `.needs` lines before the program
  and writes `push_str` of the words in place of each `call_builtin
  target_has 0`; bytecode calls no extern fn and gets `""`.
- `.needs @main NEEDS` for a program without a graph whose `main` needs
  something, with the functions that it calls. A need that names systems
  or processors only must name those of the target, or the assembler
  refuses the program: `dfvm-as: the program needs linux|freebsd, and
  this is not the target (--target and the processor)`. A daemon refuses
  to run a program whose need it lacks (`dfvm/daemon/DAEMON.md`, "Hosts
  that fit").

NEEDS are the words of `lib/host.al` with a comma between two that must
both hold and a bar between alternatives: `macos`, `linux`, `freebsd`,
`web`, `aarch64`, `x86_64`, `wasm`, `fuse`, `mlx` and labels of small
letters, digits and `. _ -`. The needs of the nodes of a graph are in its
description (`graph_needs`, `"needs"` of a node), not in `.needs` lines.

Three builtins of the runtime (`selfhost/dfvm_rt.al`) are made of
these, with the differences between the systems taken away:

| Builtin | Arguments | Result |
|---|---|---|
| `time_ns` | none | the time of day: nanoseconds since 1970-01-01 00:00 UTC (microseconds times 1000 on macOS and iOS, milliseconds with a fraction on the web) |
| `random` | address, bytes | 0 when that many random bytes of the kernel are at the address, any number of them (`os_entropy` 256 at a time), or the negative error number |
| `mem_peak` | none | the most memory the program has held at once, in bytes (`ru_maxrss` of `os_rusage`; on the web the size of the memory of the module, which never shrinks) |

A mapped file is read through the memory of the address `os_map_file`
gives: the system reads a page of the file when the program first
touches it, and keeps it in its cache of files, so a second run reads
no disk. The program may close the file after the call; the memory
stays until the program ends, or until `os_release` of the address and
the size (`release` would take it for a piece of the heap). A file of many gigabytes needs no memory
of the program's own, only addresses.

`clock_ns` on aarch64 reads the counter of the processor
(`cntvct_el0`, after an `isb`) and its frequency (`cntfrq_el0`) and
converts the count to nanoseconds; the system is not asked. On x86-64 it
is `clock_gettime` of `CLOCK_MONOTONIC` (1 on Linux, 4 on FreeBSD), with
the time built on the stack.

In alang each of these builtins is its name with `__` in front
(`__os_read`, `__socket_bind`, `__target_os()`), with four exceptions:
`os_poll` is `__poll`, `os_set_nonblock` is `__fcntl_set_nonblock`,
and `__socket_close` is `os_close`; `__malloc` is the builtin `alloc`.
The compiler knows them by their whole names and
checks the number of arguments (`__os_close takes 1 argument`).

They work in machine code only, like `syscall`: the bytecode holds the
number of the builtin, and the interpreter in `parser.al` reports `the
interpreter does not run system calls and the builtins of the machine`.

### Threads and atomic memory

The builtins from 80 to 99 let a program use several processors. They work
in machine code only, like `os_release`; in alang each is its name with `__`
in front (`__atomic_add(p, 1)`, `__par_for(n, f, ctx)`).

| Builtin | Arguments | Result |
|---|---|---|
| `atomic_load` | address | the 8 bytes there |
| `atomic_store` | address, value | 0 |
| `atomic_add` | address, value | the value before the add |
| `atomic_cas` | address, expected, new | the value before; `new` was stored when that equals `expected` |
| `atomic_swap` | address, value | the value before |
| `fence` | none | 0; no memory access moves across it |
| `thread_spawn` | function, argument | 1 when a thread runs `function(argument)`, negative when none could be started |
| `thread_wait` | address, value | sleeps while the 4 bytes at the address hold the low 4 bytes of the value, until a `thread_wake` (it may also return early) |
| `thread_wake` | address, count | wakes up to `count` threads that wait at the address |
| `thread_yield` | none | gives the processor to another thread |
| `cpu_count` | none | the number of processors the program may use |
| `par_for` | n, function, context | 0 after `function(start, end, context)` has run for parts of 0 .. n that together are all of it, each on a thread of its own |
| `par_workers` | none | the number of parts `par_for` makes: `cpu_count`, at most 64, unless set |
| `par_set_workers` | count | 0; sets that number (0 goes back to `cpu_count`, at most 256; 1 means no threads) |
| `chan_close` | channel | 0; later sends fail, and receivers learn that no value will come after the waiting ones |
| `chan_can_recv` | channel | 1 a value is waiting, 0 the channel is closed and empty, -1 it is empty and open |
| `chan_wait_recv` | channel | waits until `chan_can_recv` is not -1 and gives it: 1 or 0 |
| `chan_take` | channel | in a coroutine: 1 when it took the oldest value, which is in the word +40 of the coroutine's frame now, or 0 when the channel is empty |
| `chan_free` | channel | 0 after the memory of the channel (88 bytes and 8 for every value it holds) went back to the heap; 0 for the channel 0; -1, and the channel is kept, while a coroutine or a thread is seen waiting on it. Nothing may use the channel afterwards: free a channel that is closed, or that no other coroutine or thread knows, after its last send and receive |
| `chan_send_n` | channel, address, count | puts up to count values, 8 bytes each from the address on, into the channel under one lock: how many went in, 0 when it is full, -1 when it is closed |
| `chan_recv_n` | channel, address, count | takes up to count of the oldest values out of the channel into the memory at the address: how many, 0 when it is empty |
| `sched_set_workers` | scheduler, count | 0; `sched_run` runs the coroutines of the scheduler on up to that many threads (1 to 64; 0 one per processor, as `par_workers`) |
| `io_wait` | descriptor, events | waits until the descriptor is ready for the events of `poll` (1 data to read, 4 room to write) and gives the events that came (also 8 an error, 16 the other end hung up, 32 not an open descriptor), or a negative error number |
| `io_wait_until` | descriptor, events, time | as `io_wait`, but until the time (of `clock_ns`) at most: the events that came, 0 when the time came first, or a negative error number |

Every atomic builtin is sequentially consistent: `ldar`, `stlr` and
`ldaxr` / `stlxr` loops with `dmb ish` on aarch64 (every ARMv8 core has
them), `xchg`, `lock xadd`, `lock cmpxchg` and `mfence` on x86-64. An
address is a multiple of 8. `thread_wait` and `thread_wake` are
`futex` on Linux, `_umtx_op` on FreeBSD and `__ulock_wait` /
`__ulock_wake` on macOS; `thread_yield` is `sched_yield`, `sched_yield`
(331) and `swtch_pri`; `cpu_count` is `sched_getaffinity` on Linux and
`sysctl` on macOS (hw.activecpu) and FreeBSD (hw.ncpu). Through the C
library (`--libc`, iOS) they are functions of C instead (see "Through
the C library").

A thread gets 8 MiB of stack from `os_alloc`, with the lowest page made
inaccessible. The 64 bytes at the top of the stack describe it: +0 the
function, +8 its argument, +16 a word that is 1 while the thread has
work, +24 the next idle thread, +40 the start of the stack, +48 its
size. `thread_start` (machine code) starts a thread on such a block:
`clone` on Linux, `thr_new` on FreeBSD, and on macOS the Mach call
`thread_create_running` sent to the task's own port with
`mach_msg2_trap`, with no C library. The new thread calls
`@rt.thread_main`, which runs the function of its block. Threads never
end: macOS ends a thread made this way only together with the process.
A thread whose function has returned waits as an idle thread, and the
next `thread_spawn` gives it the next function. `os_exit` and the end of
`main` end the whole program with every thread.

`rt_data` (machine code) gives the address of 1024 bytes of the file's
data, after the globals and the strings, that the runtime keeps for
itself: the lock and the list of idle threads, the lock and the place of
closure records, the number of workers, the lock of the heap (+48), the
chunk it cuts pieces from (+264, +272) and its lists of free pieces (+320,
one for each size). A program that uses no thread, `par_for`, closure
record, memory of `alloc` or other part of the runtime does not get them. `alloc_record` takes a
number of bytes and gives that much memory for a closure record, cut
under a lock from pieces of 65,536 bytes.

`par_for` splits 0 .. n into `w` parts of numbers next to each other,
`w` the number of workers (at most n): part k is k * n / w .. (k + 1) *
n / w. The calling thread runs part 0 itself; a part for which no thread
starts runs on the calling thread too. It returns when all parts have
returned, and what every part wrote is seen by the code after it. The
function may be a closure.

A thread whose part has returned looks for the next part 20,000 times
before it sleeps, and the calling thread looks 20,000 times for the end
of the other parts before it sleeps; a thread that finds work, or the
last part to end, wakes a sleeper only when there is one. So a program
that calls `par_for` many times in a row (for every matrix of a neural
network) pays a few microseconds per call, not the tens of
microseconds that putting threads to sleep and waking them up again
cost. A program whose parts differ in size can take `n` = the number of
workers and let every part take pieces of work from a counter of its own
with `atomic_add`, until none is left.

Channels may be used by several threads at once: every channel builtin
takes the channel's lock. When several coroutines receive from one
channel, another one may take the value that `chan_wait_recv` has seen,
and `chan_recv` gives 0 then, which may also be a value; `chan_take` says
whether there was one. A thread that calls `chan_wait_recv` sleeps
until a value or the close comes in; a coroutine yields instead (see
"Coroutines in machine code"). `chan_send` gives -1 on a closed channel,
and `chan_recv_b` in a coroutine stops waiting at the close and gives 0.

A scheduler runs its coroutines on the calling thread, one after the
other in the order they were spawned, unless `sched_set_workers` gave it
more workers: by default the order is what it always was, and programs
that count on it (one coroutine fills a channel before the next one
reads it with `chan_recv`, which does not wait) print what they printed.
With w workers `sched_run` runs the coroutines on up to w threads at
once, the calling thread and threads of `thread_spawn`, and returns when
all have finished. Each worker has a queue of its own. It takes the
first coroutine of it, or else the first of the scheduler's shared queue
(the coroutines spawned, and those a descriptor lets go on). A coroutine
that yields goes to the end of its worker's queue. One that stops in
`chan_send_b`, `chan_recv_b` or `chan_wait_recv` because the channel is
full or empty goes on the waiting list of the channel, under the
channel's lock, unless the channel changed in the meantime.

The send, receive or close that lets a waiting coroutine go on puts it
at the end of the queue of the worker that did it, and wakes no thread:
coroutines that hand each other values stay on one worker, whose cache
has the values. (When no coroutine of the same scheduler did it, a
function on another thread for example, the coroutine goes to the shared
queue and a worker is woken.) A worker with nothing to run looks at the
other workers. It takes coroutines from one only when that worker is
behind: coroutines wait in its queue, and for about two microseconds it
has neither taken one nor has the coroutine it runs called a channel
builtin, so it is in a long computation. Then the worker that looks
takes the first half of that queue ("work stealing"). A worker that goes
through its queue is left alone.

A worker that has found nothing 2000 times stops looking. One worker at
a time waits in `poll` (see below); while other workers run coroutines
it waits a millisecond at most and then looks at their queues again. The
other workers without work sleep. A run begins with the calling thread
alone. When the last worker that looks for work finds some, it wakes a
sleeper, or starts the next thread when none sleeps and the run may have
more: a run has as many threads as had work at the same time, and a
chain of cheap coroutines has two, the one that runs it and the one that
looks every millisecond.

A coroutine can also wait until a channel is
empty: it stores the channel at +40 and 4 at +32 of its frame
(`coro_self`), yields, and stores 0 at +32 when it goes on; it goes on when
a value is taken, so it looks at `chan_len` itself. In the same way a
coroutine written in alang waits for room (1 at +32) or for a value (2)
around `chan_send_n` and `chan_recv_n`, which do not wait. A
scheduler tells a program which coroutines have finished: their addresses
go into the channel at +2288 of the scheduler, if a program has stored one
there, as `lib/graph.al` does; one that fails under the guard of +2296
(see `catch_set`) has finished too. A program that stores 1 at +88 of a
scheduler gets its run ended when every coroutine waits for a channel and
no worker can let one go on (no coroutine runs, none waits for a
descriptor, all queues are empty, three times a millisecond apart):
`sched_run` then gives the number of coroutines that have not finished,
and +96 of the scheduler is 1. Such a run has workers of the kind above
also when it has one. A program whose other threads send to the channels
of its coroutines leaves +88 at 0. Without it `sched_run` gives 0. A
scheduler has no limit of coroutines. Its
memory and the words +48 and +56 of a coroutine's frame are described in
`selfhost/dfvm_rt.al` ("The scheduler").

A coroutine that stops in `io_wait` because its descriptor is not
ready goes on the scheduler's list of descriptor waits. One worker at a
time polls the whole list with one `poll`: without waiting at least
every millisecond while there is other work, and waiting as long as it
takes when no worker runs a coroutine. Every coroutine whose descriptor
is ready goes to the shared queue. The waiting worker also polls one end
of a socket pair (`socket_pair`, made at the first wait), so that a
coroutine that comes into the shared queue in the meantime wakes it: a
byte is written to the other end. On the calling thread alone (one
worker), the first descriptor wait turns the run into a run of the
workers' kind with one worker, so that the thread can wait in `poll`. A
server of many connections is one scheduler: a coroutine per
connection, each waiting with `io_wait` for its socket (see `lib/net.al`
and `lib/http.al`). In a `.func`, `io_wait` makes the thread wait in
`poll` (`@rt.io_wait`).

`io_wait_until` waits the same way until a time at most, so that a
server can close a connection that stays silent. Its coroutine goes on
the same list, with its time in milliseconds of `clock_ns` (rounded up)
at +32 above the 5 that says why it waits; the worker that polls waits
no longer than until the earliest of these times, and puts every
coroutine whose time has come into the shared queue as if its
descriptor were ready. The coroutine then finds that the time has come
and gives 0. In a `.func` it is `@rt.io_wait_until`, which waits in
`poll` until the time at most.

What is safe across threads: `alloc`, strings, channels, `par_for`,
closure records, the scheduler (`sched_spawn` also while it runs), and
printing (a line is one `write` or `writev`, so lines of two threads
never mix). What is not: a program's own globals and memory, regions
and slabs (one per thread, or guarded by the program), and resuming one
coroutine from two threads at once. The bytecode interpreter
(`parser --run-dfvm`) does not run threads.

### Vector kernels

The builtins from 100 on let a program use the vector instructions of
the processor: NEON on aarch64, SSE2 and AVX2 on x86-64. `fsqrt` takes a
float and gives its square root; it is one instruction (`fsqrt`,
`sqrtsd`). The others are kernels: loops over floats in memory that the
assembler writes with vector instructions. A kernel gets a vector as the
address of its first element and a number of elements `n`. The elements
are floats of 4 bytes (f32), except the weights of `vec_dot_bf16_f32` and
the source of `vec_bf16_to_f32`, which are bf16: floats of 2 bytes, the
upper half of an f32.

| No. | Builtin | Arguments | Result |
|---|---|---|---|
| 100 | `fsqrt` | x | the square root of x, a float |
| 101 | `vec_dot_f32` | a, b, n | the sum of a[i] * b[i], a float |
| 102 | `vec_dot_bf16_f32` | w, x, n | the sum of w[i] * x[i] for bf16 weights w, a float |
| 103 | `vec_sum_f32` | a, n | the sum of a[i], a float |
| 104 | `vec_sumsq_f32` | a, n | the sum of a[i] * a[i], a float |
| 105 | `vec_max_f32` | a, n | the largest a[i], a float |
| 106 | `vec_argmax_f32` | a, n | the lowest i whose a[i] is the largest, a whole number |
| 107 | `vec_add_f32` | dst, a, b, n | 0; dst[i] = a[i] + b[i] |
| 108 | `vec_sub_f32` | dst, a, b, n | 0; dst[i] = a[i] - b[i] |
| 109 | `vec_mul_f32` | dst, a, b, n | 0; dst[i] = a[i] * b[i] |
| 110 | `vec_scale_f32` | dst, a, s, n | 0; dst[i] = a[i] * s |
| 111 | `vec_axpy_f32` | y, s, x, n | 0; y[i] = y[i] + s * x[i] |
| 112 | `vec_sqrt_f32` | dst, a, n | 0; dst[i] = the square root of a[i] |
| 113 | `vec_bf16_to_f32` | dst, src, n | 0; dst[i] = the bf16 src[i] as an f32 |
| 114 | `vec_fill_f32` | dst, s, n | 0; dst[i] = s |
| 115 | `vec_matvec_bf16_f32` | dst, w, x, rows, cols | 0; dst[r] = `vec_dot_bf16_f32`(w + 2 * r * cols, x, cols) for r < rows |
| 116 | `vec_exp_f32` | dst, a, n | 0; dst[i] = e to the power a[i] |
| 117 | `vec_tanh_f32` | dst, a, n | 0; dst[i] = tanh(a[i]) |
| 118 | `vec_gelu_tanh_f32` | dst, a, n | 0; dst[i] = GELU of a[i] in its tanh form: 0.5 x (1 + tanh(sqrt(2 / pi) (x + 0.044715 x^3))) |
| 119 | `vec_f32_to_q8` | dst, a, n | 0; dst = the q8 vector of the n floats a[i] |
| 120 | `vec_bf16_to_q8` | dst, src, n | 0; dst = the q8 vector of the n bf16 values src[i] |
| 121 | `vec_matvec_q8` | dst, w, x, rows, cols | 0; dst[r] = the q8 dot product of row r of w and x (see "8-bit vectors") for r < rows |
| 122 | `vec_f32_to_q8k` | dst, a, n | 0; dst = the q8k vector of the n floats a[i] (see "Blocks of GGUF files") |
| 123 | `vec_matvec_q4k` | dst, w, x, rows, cols | 0; dst[r] = row r of w (Q4_K blocks) times the q8k vector x, for r < rows |
| 124 | `vec_matvec_q6k` | dst, w, x, rows, cols | 0; dst[r] = row r of w (Q6_K blocks) times the q8k vector x |
| 125 | `vec_matvec_q4_0` | dst, w, x, rows, cols | 0; dst[r] = row r of w (Q4_0 blocks) times the q8 vector x |

An address needs no alignment. With `n` of 0 or less a kernel reads and
writes nothing: a sum is 0, the maximum is minus infinity and its place
is -1. A destination may be the same address as a source
(`vec_add_f32(y, y, x, n)`); vectors that overlap in any other way give
results that depend on the processor. A float argument (`x` of `fsqrt`,
`s`) is a float on the stack, 64 bits, and a kernel rounds `s` to an f32
before it starts; a float result is an f32 widened to 64 bits. A NaN
never becomes the maximum: the maximum of NaN alone is minus infinity,
and its place is -1.

The arithmetic is f32 with one rounding for every operation: a product
and a sum are never fused into one instruction, also where the processor
could. The order in which a sum is added up is part of the definition of
the builtin:

1. There are 32 partial sums, all 0 at first. Element `i` (for a dot
   product, the product of the two elements `i`) is added to partial sum
   `i mod 32`, in rising order of `i`, for the first `32 * (n / 32)`
   elements.
2. The partial sums are folded in halves: sum `j` gets sum `j + 16`
   added, then `j + 8`, `j + 4`, `j + 2` and `j + 1`.
3. The elements that are left, 31 at most, are added to that result one
   by one.

The maximum follows the same scheme with "replace when the element is
greater" in place of the addition, from minus infinity.
`vec_matvec_bf16_f32` is `vec_dot_bf16_f32` for every row of a matrix of
bf16 weights whose rows lie one after the other, as in a file of
weights: one call does a whole matrix times a vector, or the rows of a
block of it.

#### 8-bit vectors

Kernels 119 to 121 keep a vector in 8 bits per element, as a model's
weights can be: half the memory of bf16, and a matrix times a vector
reads half the bytes. A q8 vector of `n` values is `nb = (n + 31) / 32`
scales (f32, 4 bytes each) followed by `n` signed bytes; value `i` is
byte `i` times the scale of its block `i / 32`. It takes `4 nb + n`
bytes. The rows of a q8 matrix lie one after the other, `4 nb + cols`
bytes each.

`vec_f32_to_q8` and `vec_bf16_to_q8` make one block of 32 values at a
time (the last block may be shorter):

1. `a` is the largest |v| in the block, and the scale `d` is `a / 127`
   (an f32 division).
2. When `d` is 0 every byte is 0. Otherwise byte `i` is `v / d` (an f32
   division) rounded to the nearest whole number (to even on a tie),
   and then held to -127 .. 127.

A block that holds a NaN or an infinity gets a scale and bytes that
depend on the processor.

`vec_matvec_q8` gives for every row the dot product of two q8 vectors of
`cols` values, `w` the row and `x` the vector:

1. For every block `j`, `S` is the sum of the products of the bytes of
   the block, a whole number (always exact: also -128 is allowed in a
   byte), `c` is the scale of `w` times the scale of `x` (f32), and the
   block's term is `S` as an f32 times `c`.
2. There are 8 partial sums, all 0 at first. The term of block `j` is
   added to partial sum `j mod 8` for the first `8 * (cols / 256)`
   blocks, the blocks of the first `256 * (cols / 256)` values.
3. The partial sums are folded in halves: sum `j` gets sum `j + 4`
   added, then `j + 2` and `j + 1`.
4. The terms of the blocks that are left, 8 at most (the last may be
   shorter than 32), are added to that result one by one.

With `cols` of 0 or less every `dst[r]` is 0. As for the other kernels,
NEON, SSE2 and AVX2 code give the same bits.

#### Blocks of GGUF files

Kernels 122 to 125 multiply the weights of a model as llama.cpp's GGUF
files keep them (ggml-common.h), in blocks with the scales they need,
where they lie in the file. A row of `cols` values is `cols / 256` blocks
(Q4_K, Q6_K) or `cols / 32` (Q4_0), one after the other, and the rows of
a matrix one after the other. `f16` is an IEEE half float.

| Block | Values | Bytes | What they hold |
|---|---|---|---|
| Q4_K | 256 | 144 | `d`, `dmin` (f16); 12 bytes of 8 scales and 8 mins of 6 bits; 128 bytes of 4-bit numbers `q`: part `2i` (32 values) the low halves of bytes `32i .. 32i+31`, part `2i+1` their high halves. Value `j` of part `k`: `d * scale_k * q - dmin * min_k`. For `k < 4` scale `k` is the low 6 bits of byte `k`, min `k` those of byte `k + 4`; for `k >= 4` scale `k` is the low 4 bits of byte `k + 4` with the top 2 bits of byte `k - 4` above them, min `k` the high 4 bits of byte `k + 4` with the top 2 bits of byte `k` above them |
| Q6_K | 256 | 210 | 128 bytes of the low 4 bits of the values, 64 bytes of their high 2 bits, 16 scales (signed bytes), `d` (f16). Value `v` of half `h` (`v < 128`; `l = v mod 32`, `i = v / 32`): the low 4 bits are a half of byte `64h + l + 32 (i mod 2)` (the low half for `i < 2`), the high 2 bits are bits `2i` and `2i+1` of byte `128 + 32h + l`; value is `d * scale_(v / 16) * (q - 32)` |
| Q4_0 | 32 | 18 | `d` (f16), 16 bytes; value `j` is `d * ((the low half of byte j) - 8)` for `j < 16`, `d * ((the high half of byte j - 16) - 8)` above |

The vector they multiply is 8-bit too. A q8k vector of `n` values (a
multiple of 256) is `n / 256` blocks of 304 bytes: the 256 signed bytes
of its values, 16 sums of 16 of them (16-bit whole numbers: sum `k` of
bytes `16k .. 16k+15`), its scale (f32) and 12 bytes of 0; value `i` of
a block is byte `i` times the scale. `vec_f32_to_q8k` makes each block
of 256 values as `vec_f32_to_q8` makes a block of 32 (the largest |v|
over 127 for the scale, then every value over the scale, to the nearest,
to even on a tie, within -127 .. 127); values behind the last whole
block are not read. Q4_0 rows multiply a q8 vector (`vec_f32_to_q8`), as
`vec_matvec_q8` does, with `d` for the scale of the row's block and the
values less 8 for its bytes: the same steps and order of the sums.

`vec_matvec_q4k` and `vec_matvec_q6k` take the blocks of a row in rising
order, each with the block of `x` of the same values (bytes `b`, sums
`s`, scale `e`):

1. Q4_K: `S` is the sum over the parts `k` of `scale_k` times the sum of
   `q * b` over the part, and `M` the sum over `k` of `min_k` times
   `s[2k] + s[2k + 1]`. Q6_K: `S` is the sum over the parts `k` of
   `scale_k` times (the sum of `(q + 32) * b` over the part, less `32 *
   s[k]`), with `q + 32` the 6-bit number of the file. Whole numbers,
   exact.
2. Q4_K: the block's term is `(d * e) * S - (dmin * e) * M`; Q6_K:
   `(d * e) * S`. `d` and `dmin` become f32 exactly, `S` and `M` f32 to
   the nearest (to even on a tie), and every product and the difference
   is one f32 rounding.
3. The row's sum is the terms added one by one, from 0.

So these too give the same bits with NEON, SSE2 and AVX2 (and
`selfhost/tests/vec_reference.py` computes them). A `d` or `dmin` that
is an infinity or NaN gives what the processor gives. The AVX2 code
makes the half floats f32 with F16C, which the check of the processor
asks for with AVX2 (no processor has AVX2 without it); the SSE2 code
from their bits. Neither computes with an f32 below the normal numbers,
which an x86 processor takes long for: half floats below the normal
numbers are common as the `d` of a block.

`vec_exp_f32`, `vec_tanh_f32` and `vec_gelu_tanh_f32` compute each
element by a fixed list of f32 steps with the constants of the Cephes
library (`expf`, `tanhf`); `selfhost/dfvm_vk_x64.s` lists the steps
("exp, tanh and GELU"). `exp` first clamps its argument to -87 .. 88 (a
NaN stays a NaN), so it never overflows and is within 1 ulp of the true
value; `tanh` is within 1.5 ulp, from a polynomial for |x| < 0.625 and
from 1 - 2 / (exp(2 |x|) + 1) above; GELU uses that `tanh`.

So a result does not depend on the processor: NEON, SSE2 and AVX2 code give the same
bits, and `selfhost/tests/vec_reference.py` computes them in Python.
There is one exception: a result that is NaN may differ in its sign and
its payload between processors. A sum from a kernel is not the sum of a
loop in alang, which adds doubles one after the other.

A kernel is a routine that the assembler writes once behind the
functions of a program that calls it, like the print routines. A call
loads the arguments from the stack into the first argument registers
(`x0` to `x4`; `rdi`, `rsi`, `rdx`, `rcx`, `r8`), calls the routine, and puts
the result from `x0` or `rax` in the place of the arguments. A routine
uses no stack (the processor check of x86-64 keeps `rbx` there while it
runs) and keeps nothing between calls, so threads may run
kernels at the same time; it leaves alone the registers that the machine
code keeps values in (`x19`, `x20`, `x29`; `rbx`, `rbp`, `r12`) and all
other registers that a called function must preserve. A program that
calls no kernel is the same file as before, byte for byte.

For aarch64 the routines are NEON code. For x86-64 every kernel has an
SSE2 body, which runs on every x86-64 processor, and an AVX2 body, and
`--simd` chooses:

| Option | The routine holds | On a processor without AVX2 |
|---|---|---|
| `--simd=auto` (the default) | both bodies, behind a few instructions that pick one | runs the SSE2 body |
| `--simd=sse2` | the SSE2 body | runs |
| `--simd=avx2` | the AVX2 body | stops with an illegal instruction |

With `auto` the data of the file ends with one more word (behind the
1024 bytes of `rt_data` where a program has them): 0 at first, then 1 for
SSE2 or 2 for AVX2. A routine reads the word; while it is 0,
the routine asks the processor first and stores the answer. The question
is `CPUID` leaf 1 (the processor has AVX and the system uses `XSAVE`),
`XGETBV` (the system saves the XMM and YMM registers) and `CPUID` leaf 7
(AVX2). The AVX2 bodies end with `vzeroupper`. For aarch64 the option is
accepted and changes nothing.

The routines are not written by hand in the assembler.
`selfhost/dfvm_vk_a64.s` and `selfhost/dfvm_vk_x64.s` hold them as
assembly for GNU `as`, one section for every body, and
`selfhost/dfvm_vk_embed.sh` assembles the two files and writes the bytes
of every section into the function `vk_text` of `selfhost/dfvm_as/kernels.al`.
So building the assembler needs no other assembler; only changing a
kernel does (`as` and `objcopy` for x86-64 and for aarch64; the script
says which names it looks for). `dfvm_vk_embed.sh --check` tells whether
`vk_text` is up to date.

In alang each builtin is its name with `__` in front (`__fsqrt(x)`,
`__vec_dot_f32(a, b, n)`). The compiler knows them by their whole names
and checks the number of arguments. It takes the results of `__fsqrt`,
the three sums and `__vec_max_f32` for floats, and it converts a whole
number given as the float argument (`__fsqrt(2)`, the `s` of
`__vec_scale_f32`, `__vec_axpy_f32` and `__vec_fill_f32`), as it does
for the value of `__mem_store_f32`.

They work in machine code only (object files, executable files and
`--run`); the interpreter in `parser.al` reports `the interpreter does
not run system calls and the builtins of the machine`.

`selfhost/tests/run_vec_tests.sh` compares every kernel with the
reference bit for bit, in every form the assembler writes it.
`examples/llm/gemma4/plain/gemma_inference_vec.al` is
`gemma_inference.al` of the same folder with its inner loops replaced by
kernels, and
`selfhost/tests/run_vec_bench.sh` measures a matrix times a vector both
ways.

### Kernel functions

`.kernel @NAME` starts a kernel function, which `.endfunc` ends like any
function. A kernel function is called like a `.func` (`call @NAME N`),
but its code keeps its values in registers instead of on the machine
stack, and its locals may be vectors of 256 bits. The compiler writes
one for every `kernel fn` of alang (`SYNTAX.md`, "Kernel functions").

A kernel function is a leaf:

- it calls no function, makes no system call and is no coroutine; the
  builtins it may call are `fadd`, `fsub`, `fmul`, `fdiv`, `flt`, `fle`,
  `fgt`, `fge`, `feq`, `f2i`, `i2f`, `f32_round`, `fsqrt`, `popcount`,
  `clz`, `ctz`, `prefetch` and `bounds_fail`;
- it stands outside every other function and holds none;
- it is machine code (`--object`, `--exec`, `--run`) or WebAssembly
  (`--target=web`), not bytecode.

In a WebAssembly module a kernel function is an ordinary function
(`.loop` and `.bound` change nothing there), whose vectors are kept in
locals of type `v128`, two for each: one pair for every vector local and
one for each depth of the vector stack, so no vector lies on the stack
of WebAssembly between two instructions. Each vector instruction is a
few instructions of SIMD128 on the two halves: `f32x8.min` and `max` are
`f32x4.pmin` and `pmax` with the operands the other way round,
`f32x8.sum`, `hmax` and `i32x8.sum` fold the halves and then the lanes
with `i8x16.shuffle`, `i8x32.dot4` is `i16x8.extend_low_i8x16_s` and
`_high`, `i32x4.dot_i16x8_s` and the sums of pairs, `f32x8.to_i32` is
`i32x4.trunc_sat_f32x4_s`. The results are the bits of the table above.
The vector stack must be empty at a label and a branch there, which is
how the compiler writes kernel functions.

The operand stack holds at most 6 whole numbers (or floats) and at most
3 vectors at any instruction, on every processor, so that a kernel that
one processor takes every other takes too. Parameters and results are
64 bits, as in a `.func`; a local declared with a vector type is a
vector:

| Type | Lanes |
|---|---|
| `f32x8` | 8 floats of 4 bytes |
| `i32x8` | 8 whole numbers of 4 bytes |
| `i16x16` | 16 whole numbers of 2 bytes (no instructions yet) |
| `i8x32` | 32 whole numbers of 1 byte |

`push_local` and `pop_local` of a vector local move a vector to and from
the vector stack; a vector local has no value before its first
`pop_local` (the compiler always gives it one). The vector instructions
(the top of the stack is the last operand):

| Instruction | Takes | Gives | Meaning |
|---|---|---|---|
| `f32x8.splat` | a float | `f32x8` | the float rounded to f32, in every lane |
| `f32x8.load OFF` | an address | `f32x8` | the 8 floats at address + OFF |
| `f32x8.load_bf16 OFF` | an address | `f32x8` | the 8 bf16 at address + OFF, made f32 |
| `f32x8.store OFF` | an address, `f32x8` | | the 8 floats to address + OFF |
| `f32x8.add`, `.sub`, `.mul`, `.div` | `f32x8`, `f32x8` | `f32x8` | lane by lane, each lane rounded to f32 once (no fused multiply-add) |
| `f32x8.min`, `f32x8.max` | `a`, `b` | `f32x8` | `a < b ? a : b` and `a > b ? a : b` by lane |
| `f32x8.sqrt` | `f32x8` | `f32x8` | lane by lane |
| `f32x8.sum` | `f32x8` | a float | lane `j` gets lane `j + 4` added, then `j + 2`, then `j + 1`; lane 0 |
| `f32x8.hmax` | `f32x8` | a float | the same order, a lane taking the other only when the other is greater |
| `f32x8.to_i32` | `f32x8` | `i32x8` | toward zero; for -2^31 < x < 2^31 only |
| `i8x32.load OFF` | an address | `i8x32` | the 32 bytes at address + OFF |
| `i8x32.dot4` | `a`, `b` (`i8x32`) | `i32x8` | lane `k` is the sum of `a[i] * b[i]` for `i` from `4k` to `4k + 3` (signed bytes, exact) |
| `i32x8.hadd` | `a`, `b` | `i32x8` | `a0 + a1`, `a2 + a3`, `a4 + a5`, `a6 + a7`, then the same of `b` |
| `i32x8.load OFF` | an address | `i32x8` | the 32 bytes at address + OFF |
| `i32x8.store OFF` | an address, `i32x8` | | the 32 bytes to address + OFF |
| `i32x8.add`, `i32x8.sub`, `i32x8.xor` | `i32x8`, `i32x8` | `i32x8` | lane by lane, in 32 bits |
| `i32x8.rotl K` | `i32x8` | `i32x8` | the bits of every lane turned left by K, 1 to 31 |
| `i32x8.splat` | a whole number | `i32x8` | its low 32 bits in every lane |
| `i32x8.sum` | `i32x8` | a whole number | the lanes added in 32 bits in the order of `f32x8.sum`, the sign extended |
| `i32x8.to_f32` | `i32x8` | `f32x8` | to the nearest f32, to even on a tie |

An address needs no alignment. The results are the same bits on NEON,
SSE2 and AVX2, except for a NaN (its sign and payload) and for
`f32x8.to_i32` of a value out of its range.

A kernel function may have memory of its own in its frame. `local NAME:
bytes N` declares N bytes (1 to 4096; they are rounded up to a multiple
of 32), and `frame_new NAME` sets them to 0 and leaves their address on
the stack:

```
    local st: bytes 256
    ...
    frame_new st        ; the 256 bytes are 0; their address
    pop_local p
```

The memory is gone when the function returns. Such a local is no value:
`push_local` and `pop_local` of it are errors, and so is `frame_new` of
any other local or outside a `.kernel`. The compiler writes both for
`frame([T], N)` of alang. On the web the bytes come from the stack of
the module the first time `frame_new` runs in a call (as `alloca`
does), and `memory.fill` sets them to 0.

`i8x32.dot4` and `i32x8.hadd` are what a product of 8-bit vectors
needs: `hadd(hadd(hadd(d0, d1), hadd(d2, d3)), hadd(hadd(d4, d5),
hadd(d6, d7)))` of the `dot4` of 8 blocks of 32 bytes has the sum of
block `j` in lane `j`. `lib/kernels.al` computes `vec_matvec_q8`
that way, with the same bits.

The code writer gives every value a register (the comment "Kernel
functions" in `selfhost/dfvm_as/kernels.al` has the details, and
`kernels_a64.al` and `kernels_x64.al` beside it what each processor
needs):

- depth `k` of the operand stack is a register (`x0` to `x5`; `rax`,
  `rcx`, `rdx`, `rsi`, `rdi`, `r8`), and of the vector stack a pair of
  NEON registers (`v(2k)`, `v(2k + 1)`), a pair of XMM registers (SSE2)
  or a YMM register (AVX2). An entry is written to its register only
  when it has to be: a local or a constant on the stack, a comparison
  that a branch takes, and the result of a float operation that goes to
  a local are used where they are. On aarch64 the result of a vector
  operation (`+ - * /`, `min`, `max`, `dot4`, `hadd`, the conversions)
  that goes to a local in a register is written into that register, and
  a vector loaded just before it goes to such a local is loaded there.
  The result of an operation on whole numbers that goes to a local in a
  register is written into that register, and so is a load: its
  address stays in the instruction when it is a sum (`ldr x14, [x23,
  x9, lsl #3]`, `mov r12, [rax + r9 * 8 + 8]`). A division, a
  remainder and a mask by a constant power of two are shifts and masks
  (with the sign: the three or four instructions that round to 0);
- the locals get registers by where they are needed (see "Places of
  the locals" below), the ones that are used most first: a use counts
  8 for every loop around it (the lines from a label to a later branch
  back to it). aarch64 has 15 registers for whole numbers (`x9` to
  `x15`, `x21` to `x28`) and 11 pairs for vectors (`v6` to `v27`);
  x86-64 has 6 (`r9`, `r10`, `r12` to `r15`) and 4 pairs of XMM
  registers (SSE2) or 11 YMM registers (AVX2). The other locals live in
  the frame. A kernel function keeps the registers that a function must
  keep (on aarch64 it saves `x21` to `x28` and `d8` to `d15`).

On x86-64 a kernel function has an SSE2 and an AVX2 body, chosen by
`--simd` as for the vector kernels above. On aarch64 `i8x32.dot4` is
`sdot` for macOS, whose processors all have it, and `smull`, `saddlp`
and `addp` for Linux and FreeBSD. On x86-64 it is two `pmaddwd`, of the
odd bytes of each word (a shift right by 8) and of the even ones (a
shift left and right by 8), added: no instruction crosses the halves of
128 bits.

### Places of the locals

A kernel function and a register function have few registers for their
whole-number locals (15 and 8 on aarch64, 6 and 3 on x86-64), and most
locals are needed for a short stretch only: the index of one access, a
word that was loaded and is tested once. So two locals that are never
needed at the same time share a register.

The assembler reads the function before it writes it (`kern_weigh`),
and notes it as nodes: a use of a local (`push_local`), a set
(`pop_local`, `param`), a label, a branch, the end of a path (`ret`).
For each node it finds the locals that are needed in front of it: the
ones needed behind it, without the one the node sets and with the one
it uses; behind a branch that is what is needed at its label. The sets
grow until nothing changes. A local is present at a node when it is
needed in front of it or behind it, or set there. Two locals that are
present at one node cannot share. The locals take their places in the
order of their weights, each the first register that no local present
with it has; a local without one lives in the frame. The locals of the
`.bound` and `.turns` lines of a loop count as used wherever a branch
goes to its label, since the code of the loop reads them whenever it
comes round.

A local starts as 0. A local that is read before it is set therefore
needs a register that is 0 at the start, or a frame that is: the start
of a function clears exactly the registers that hold such a local, and
the frame of a kernel function only when such a local lives in it (or
the kernel has vectors, which are not followed this way). A kernel
function whose locals are all set first starts with no clearing at
all, which matters when it is called once for every key.

`--locals` prints the places, for every kernel function and register
function of the text: a line for the function, one for every register
with the locals that share it, and one for the locals in memory.

```
$ dfvm-as bench.dfasm bench --exec --locals
bench.dfasm:9082: pplus_lookup6_n: 31 locals of whole numbers, 19 in 15 registers, 12 in memory
    x9: r __kv_i b set
    x10: sp
    x11: w1
    x13: w0 c
    ...
    memory: tset tset.8 k keys keys.8 out out.8 n i __turns.1 val __kv_i.1
```

A local of the inner loop that is in the last line costs a load at
every use: fewer variables that are alive across that loop, or a
smaller body, bring it into a register. `--places=0` gives every local
a register of its own or none, by the weights alone, as it was before
(`selfhost/tests/run_kernel_tests.sh` compares the two). A function of
more than 262,144 nodes keeps those places too.

### Loops of a kernel

Two directives in front of the label of a loop tell the assembler how
many turns the loop takes, so that it can schedule them (the compiler
writes them for the `while` loops of a `kernel fn`):

```
    .loop L91
    .bound p 256 le wb.8
    .bound j 8 le ws.8
L91:
    ...                  the condition: to L92 when a bound does not hold
    br_ifz L92
    ...                  the body
    br L91
L92:
```

`.loop LABEL` announces the loop at `LABEL`. Each `.bound V C le LIMIT`
says `V + C <= LIMIT`, and `.bound V C lt LIMIT` says `V + C < LIMIT`
(signed), with a local `V`, a constant `C` and a local `LIMIT`: the loop
takes its next turn when all of them hold, and only then. The
instructions between the label and the `br_ifz` must compute just that;
the assembler does not compare the two. The directives belong in a
`.kernel` and change no result: without them, or with `--pipeline=0`,
the loop is assembled as it is written.

From the bounds and the steps of the locals the assembler knows the
number of turns before the first one, and it writes a **counted loop** in
front of the loop. The counted loop has one pointer for every address
that moves, no condition but a count down to 0, and computes what is the
same in every turn (a `splat`) once. The loop as it is written stays
behind it, with its label. It takes the turns that are left, and all of
them when the counted loop cannot run.

| Option | Loops with `.loop` |
|---|---|
| `--pipeline=0` | as they are written |
| `--pipeline=1` (the default) | a counted loop, one turn at a time, in the order of the text |
| `--pipeline=2` | a counted loop whose turns overlap (software pipelining) |

With `--loops` the assembler prints a line for every such loop: what it
became, or why it stays as it is written.

A loop gets a counted loop when

- its body is straight code of `f32x8`, `i32x8` and `i8x32`
  instructions, and all whole numbers in it are sums of locals times
  constants (no branch, no load or store of a single number, no `sum`);
- the whole numbers that live from turn to turn grow by a constant, the
  `V` of a bound by a power of two, and no limit changes;
- every address is a sum of at most 4 locals times powers of two, and at
  most 8 of them (6 on x86-64) differ in more than a constant;
- no vector local gets the value that another one had a turn before;
- the values fit into 14 vector registers (pairs on aarch64);
- on x86-64, the body is the AVX2 one; the SSE2 body has too few
  registers.

Results are the same bits in every mode, and a load or store touches no
byte that the loop as it is written would not touch. The order of loads
and stores is that of the text with `--pipeline=1`. With `--pipeline=2`
it may change, so the code compares the addresses first: every address
that is stored through must lie beside all others for the turns of the
counted loop, or start at the same place and move by the same distance.
Otherwise the loop runs as it is written.

`--pipeline=2` is modulo scheduling. A turn is cut into at most 4 stages
of `II` cycles each, and a new turn starts every `II` cycles while the
turns before it are in their later stages. A prologue starts the first
turns and an epilogue ends the last ones. `II` is the least number of
cycles for which a schedule and registers are found, starting from what
the units of the processor and the values carried from turn to turn
allow. A value that lives longer than `II` cycles gets 2, 4 or 8
registers in turn, and the loop is written that many times (modulo
variable expansion).

Which mode is faster depends on the processor. One that runs
instructions out of order overlaps the turns by itself: on an Apple M5
Max and an AMD Zen 3 the counted loop is what helps, and
`--pipeline=2` gives about the same speed, sometimes less. It is meant
for small processors that run instructions in the order of the code. So
far that is only a simulation: for the loops of `lib/kernels.al`
`llvm-mca` counts 7 to 54 % fewer cycles with `--pipeline=2` than with
`--pipeline=1` on a Cortex-A55 and a Cortex-A510.

### Turns that wait for memory

A loop that does one thing for each of many keys (a lookup in a table
for every packet) spends most of its time waiting: a turn loads a word
of the table at an address that it has only just computed, and the
processor has to fetch it from memory first. When the turns do not
depend on each other, several of them can be on their way at once, each
waiting for its own memory. A third line beside `.loop` and `.bound`
says that they do not:

```
    .loop L91
    .bound i 0 lt keys.8
    .bound i 0 lt out.8
    .turns i 1 ok
L91:
    ...                  the condition: to L92 when a bound does not hold
    br_ifz L92
    ...                  the body
    br L91
L92:
```

`.turns V STEP FLAG` names a local `V`, a number `STEP` (1, 2, 4 or 8)
and a local `FLAG`. It says that, whenever the loop is entered with
`FLAG` not 0,

- every `.bound` of the loop is on `V`, every turn adds `STEP` to `V` as
  its last step, and `V` changes nowhere else;
- every other local that the body changes is set in a turn before the
  turn reads it: no turn uses a value that another turn left;
- no turn loads what another turn stores, and no two turns store to the
  same place (the memory of a `frame_new` in the body is the turn's
  own);
- the body branches out of the loop only to end the program (a check
  that failed), and to its own label only at its end;
- behind the loop, of the locals that the body changes only `V` is read
  before it is set again.

The assembler does not check this: the line is a promise of whoever
wrote the text. The compiler writes it for the `while` loops of a
`kernel fn` for which it can see all of it (`SYNTAX.md`, "Kernel
functions"); `FLAG` is then a local that it computes in front of the
loop, 1 when the slices the loop stores into share no memory with the
other slices it uses. Like `.loop` the line changes no result.

A loop with `.turns` whose body is no vector code (that gets a counted
loop, see above) gets two copies in front of it and a little code that
chooses, the driver:

```
        the plain copy: a number of turns, one after the other
        the interleaved copy: a number of turns, several at once
    the driver: how many turns there are, and which copy takes them
LABEL:  the loop as it is written
```

In the **interleaved copy** a turn has a *context*: a piece of the
stack for the locals that the body changes and for the memory of its
`frame_new`. The assembler walks the body with the values on the operand
stack as sums of locals, and finds the loads whose address depends on a
value that was loaded in the turn: those are the **waits**. A load from an address that is a sum of
locals of the function and of `V` (the next key) is none, since the
processor fetches such memory ahead by itself; neither is a load from
memory of `frame_new`, nor one at an address that differs by less than
64 bytes from one the turn has just waited for (the fields of one
record), unless a label lies between the two. At a wait the code asks
the processor for the memory (`prfm`, `prefetcht0`), puts the context
at the end of the queue of that wait, and goes on with another turn.
The queues are served one after the other, round and round, each for
as many contexts as it holds when its turn comes. So every turn goes one
step in every round, the memory it asked for has the time of a whole
round to arrive, and the processor runs the same piece of code for one
context after the other, which its branch prediction follows. A turn
that ends takes the next value of `V` for its context; when none is
left the context is gone, and with the last one the copy ends.

Between two waits the code is that of the loop as written: a local that
has a register keeps it. Only at a wait the locals of the turn go into
its context, and of them only those whose values are read later before
the turn sets them again (the assembler finds them by following the
branches of the body backwards from every use); they come back when the
turn goes on. A local that the body changes and that has no register
lives in the context all the time.

The contexts are on the stack only while the copies run, and a check
that fails in a turn (`bounds_fail`) reports the turn's own numbers:
its locals are brought to where the loop as written has them first.
When checks fail in several turns, the program may end with the message
of another one than the loop as written would have reached first.

Whether turns that wait help depends on the table. When it lies in the
caches of the processor, a turn does not wait and the plain loop is
faster; when it does not, the interleaved copy is faster, 1.7 times on
an Apple M5 Max and 3 times on an AMD Zen 3 for the lookups of a
routing table of 118 MB (`examples/trie/README.md`). So with
`--pipeline=1`, the default, the driver measures: it runs 2048 turns in
the plain copy and 2048 in the interleaved one, 512 of the one and then
512 of the other so that both get the same kind of work, between
readings of a clock (`cntvct_el0`, the time stamp counter), takes the
faster for 64 times as long as that took, and then measures again. A
loop of very many turns looks at the clock every 10000 turns, so it
measures again while it runs, at places that have nothing to do with
how its keys repeat. What the driver has found stays in 8 words among
the globals, so a loop of few turns that runs very often (40 packets at
a time) learns over its runs. A loop of fewer than 8 turns runs as it
is written.

| Option | Loops with `.turns` |
|---|---|
| `--pipeline=0` | as they are written |
| `--pipeline=1` (the default) | interleaved when that is measured to be faster |
| `--pipeline=2` | always interleaved (but a single turn) |
| `--turns=4`, `8`, `16`, `32`, `64` | the contexts: how many turns are on their way at once (16) |

With `--loops` the assembler prints `turns interleaved, 16 at once, 4
loads that wait` for such a loop, with `when that is measured to be
faster` for `--pipeline=1`, or why it stays as it is written: `no load
that waits`, `a vector`, `an instruction of the body`, `a builtin`, `a
branch to the start of the loop`, `too much memory of its own`. More
contexts help when memory is slow and the turns are short (32 are 10 %
faster than 16 on the M5 Max for that table, and 8 % slower on the Zen
3); each takes 48 bytes, 8 for every local that the body changes, and
the memory of the body's `frame_new`.

In a WebAssembly module `.turns` changes nothing, as `.loop` and
`.bound`.

## Errors

The assembler reports an error as `FILE:LINE: error: MESSAGE`, for example

```
prog.dfasm:7: error: unknown label: done
```

After an error it writes no output file and exits with status 1. The
assembler reads the text more than once: first the globals, then all names
and sizes, then it writes the code. A mistake found on an earlier reading
(a name defined twice, an unknown instruction, local or global, a bad
operand, a missing `.endfunc`) is reported before one found on the last
(an unknown label or function, a call with the wrong number of arguments
in an object file).

## The bytecode file

`--bytecode` writes the `.dfvm` file that `parser --run-dfvm` reads:

| Part | Content |
|---|---|
| Header, 32 bytes | `DFVM` and four zero bytes; offset of the code (32); offset of the string table; offset of the function table. Each offset takes 8 bytes. |
| Code | For every global whose first value is not 0: `push_i64 VALUE`, `pop_global`. Then `br` to `main`. Then the functions in the order of the text. |
| String table | A zero byte, so that 0 is the place of no string, then the strings of `push_str` in the order of the text, each followed by a zero byte. |
| Function table | For every function: the length of its name in one byte, the name, its code offset in 4 bytes. Functions at the top level come first, nested ones after them. |

## Object files

`--object` writes machine code in an object file for the system linker:

```sh
dfvm-as program.dfasm program.o --object [--target=macos|linux|freebsd] [--aarch64|--x86-64] [--simd=auto|sse2|avx2] [--pipeline=0|1|2] [--registers=0|1] [--places=0|1] [--popcount=auto|vector] [--strip]
```

| Target | File | Link with |
|---|---|---|
| macOS, aarch64 | Mach-O | `ld -arch arm64 -platform_version macos 14.0 14.0 -o program program.o -lSystem -syslibroot "$(xcrun --show-sdk-path)" -e _main` |
| Linux, x86-64 | ELF | `ld -o program program.o` |
| Linux, aarch64 | ELF | `ld -o program program.o` (`aarch64-linux-gnu-ld` on another machine) |
| FreeBSD, x86-64 or aarch64 | ELF, marked for FreeBSD | `ld -o program program.o` (`ld.lld` on another machine) |
| iOS (`--target=ios`), the iOS simulator (`--target=ios-simulator`) | Mach-O, through the C library | an app with Swift (see "iOS") |

Without `--target` the file is for the system the assembler runs on: an
assembler asks `target_os` and `target_cpu` what it was built for itself.
Without a processor option it is aarch64 for macOS and, for Linux and
FreeBSD, the processor the assembler runs on. Any target can be written
on any machine. macOS on x86-64 is not supported. `--simd` chooses the
instructions of the vector kernels for x86-64 (see "Vector kernels"),
`--pipeline` how the loops of kernel functions are scheduled (see "Loops
of a kernel"). `--registers=0` writes every function with its values on
the machine stack, and `--functions` prints which functions are written
so (see "Register functions"). `--places=0` gives every local of a
kernel function and of a register function a register of its own or
none, and `--locals` prints where the locals live (see "Places of the
locals"). `--popcount=vector` counts bits on aarch64 without asking the
processor (see `popcount` under "Builtins"). An object file with `.file`
lines also has the lines for debuggers (see "Lines for debuggers
(DWARF)"). With `--exec`, `--profile` writes a program that says where
its time goes (see "Profiles").

An object file for FreeBSD has 9 in byte 7 of the file, where one for
Linux has 0, and one more section, `.note.tag`. It holds the note of 24
bytes by which the kernel of FreeBSD knows its own programs: the name
`FreeBSD` and the version of the system the program was made for
(1400097, FreeBSD 14.0; newer systems run it as well). The linker copies
the note into the program. The entry point differs too: FreeBSD starts a
program with the address of the argument count in `x0` or `rdi`, and the
argument vector follows the count there, while Linux has both on the
stack.

The program needs nothing but the kernel: the code calls no library. On
macOS it is linked against `libSystem` only because the system requires
that of every program. `--libc` (macOS) makes the code call the C
library instead of the kernel, as it must on iOS (see "iOS").

### What an object file holds

| Part | Content |
|---|---|
| Text section (`.text`, `__TEXT,__text`) | The functions in the order of the text, then the entry point if there is a `main`, then the print routines the code uses. |
| Data section (`.data`, `__DATA,__data`) | The globals, 8 bytes each, holding their first values, then the strings of `push_str`, each followed by a zero byte. |
| Symbols | Every function of the top level as `dfvm.NAME` (`_dfvm.NAME` in Mach-O). The entry point: `_start` in ELF, `_main` in Mach-O. Every function that is called and not defined in the file, as an undefined symbol. |
| Relocations | The address of the data in every function, and the calls to functions of other files. |

A call to a function that the file does not define is left to the linker,
so a program can be made of several object files:

```sh
dfvm-as main.dfasm main.o --object
dfvm-as lib.dfasm lib.o --object
ld -o program main.o lib.o
```

Each object file has its own globals and strings: a global is not visible
from another file. Nested functions (`@__cl_N`) have no symbol and cannot
be called from another file.

The entry point passes the argument count and the argument vector to
`main` as its two parameters; a `main` with one parameter gets the count,
one without parameters gets nothing. The result of `main` is the exit
status of the program. `halt` ends the program with status 0. The
compiler names the two parameters `main.argc` and `main.argv` and makes
of them the slice that `main` takes in alang, `fn main(args: [string])`
(its address is the vector and its length the count), and the globals
`os.argc` and `os.argv` of `os_args()` (`SYNTAX.md`, "The function
main").

### The machine code

Every function is called the same way. The caller pushes the arguments
onto the machine stack from first to last (16 bytes each on aarch64, so
that the stack pointer stays aligned, 8 bytes on x86-64) and calls. The
function saves the frame pointer, the return address and the data
register of its caller, loads the address of its own file's data, makes
room for its slots and sets them to zero. Each `param` line copies one
argument from the caller's part of the stack into its slot. `ret`
returns with the result in the result register, and the caller removes
the arguments. A function value (`push_fn`, `push_fn_name`) is the
address of the function's code.

| | aarch64 | x86-64 |
|---|---|---|
| Frame pointer | `x29` | `rbp` |
| Address of the data | `x19` | `rbx` |
| The coroutine that runs | `x20` | `r12` |
| Result of a call | `x0` | `rax` |
| Kept by every function for its caller | `x19` to `x28` | `rbx`, `r12` to `r15` |

Inside a function there are two ways to write the code. A `.func` that
can be one is a register function, with its values in registers (see
"Register functions"). A coroutine and every other `.func` keep the DFVM
stack on the machine stack, and each instruction is translated on its
own, without a value in a register from one instruction to the next:

| | aarch64 | x86-64 |
|---|---|---|
| A value on the stack | 16 bytes | 8 bytes |
| Operands | `x0`, `x1` | `rax`, `rcx` |
| Slot n | at `x29 - 8 * (n + 1)` | at `rbp - 16 - 8 * n` |

`x18` is never used: macOS reserves it. A function that reaches
`.endfunc` without `ret` stops the program with a trap instruction instead
of running into the next function.

### Register functions

A register function is a `.func` whose code keeps its values in
registers, as a kernel function does (see "Kernel functions"; the same
part of the assembler writes both). Nothing changes for the program: a
register function takes its arguments and gives its results like every
function, the results are the same, and one file may hold functions of
both kinds. The assembler decides for each function. A `.func` is a
register function when

- it holds no other function and no directive (the function around a
  closure is none, the closure itself may be one);
- it has no `yield`, `coro_ret` or `halt`, and no local that is a
  vector;
- the number of values on the stack is known at every line: every label
  is reached with the same number from everywhere, and no instruction
  takes a value that is not there. After `br`, `ret`, `ret2` and `retn`
  a label has the number of the branches to it that stand above it, 0
  when there is none;
- it has at most 4,000 slots and 4,096 labels, and at most 250 values on
  the stack.

Every function the compiler writes for a `fn` without a closure inside
is one: all 855 functions of the compiler itself and all 621 of the
assembler.

| | aarch64 | x86-64 |
|---|---|---|
| The first 8 values of the stack | `x0` to `x7` | `rax`, `rcx`, `rdx`, `rsi`, `rdi`, `r8`, `r9`, `r10` |
| The values above them | on the machine stack, 16 bytes each | on the machine stack, 8 bytes each |
| The slots, by where they are needed | `x21` to `x28` | `r13` to `r15` |
| The slots without a register: slot j of them | at `x29 - 8 * (j + 1)` | at `rbp - 16 - 8 * j` |
| Scratch | `x8`, `x16`, `x17` | `r11` |

The slots get their registers as the locals of a kernel function do:
slots that are never needed at the same time share one, the ones that
are used most first (see "Places of the locals"). A register function
saves the registers that its slots use when it starts and gives them
back when it returns. As in a kernel function, a value is written to a register only
when it has to be: `push_local` of a slot in a register and `push_i64`
make no code by themselves, the instruction that takes the value uses
the slot's register or the constant, and a comparison that a branch
takes is one compare and one branch.

At a call the arguments go to the machine stack, where the called
function reads them. A value of the stack that lies below the arguments
in one of the 8 registers goes to a place of its own in the frame for
the time of the call, since the called function uses the same
registers; a value that is a slot or a constant stays where it is. The
words of a result (`push_ret2`, `push_retn`) are taken from the result
registers. A builtin whose machine code is written by hand, a system
call, a call of a function of C, and an instruction whose operands lie
on the machine stack are written as in a function of the other kind,
with the operands pushed first and the result taken back into a
register.

`--registers=0` writes every function the other way, with its values on
the machine stack; the programs print the same.
`selfhost/tests/run_kernel_tests.sh` compares the two on random
functions. With `--functions` the assembler prints a line for every
`.func` that is no register function, with the reason and the line where
it was found, and then the count:

```
prog.dfasm:14: outer has its values on the machine stack: it holds another function
prog.dfasm: 44 of 46 functions have their values in registers
```

Measured on an M5 Max (aarch64, macOS) and on a Zen 3 (x86-64, Linux):
the processor time of the best of 7 runs, in milliseconds, of the same
program assembled with `--registers=0` and without it.

| | aarch64, stack | aarch64, registers | x86-64, stack | x86-64, registers |
|---|---|---|---|---|
| The compiler compiles itself | 172 | 39 | 325 | 102 |
| The assembler assembles itself | 601 | 112 | 768 | 221 |
| `fib(38)`, recursive | 378 | 168 | 1,329 | 359 |
| The primes up to 100,000,000 with a sieve | 1,753 | 393 | 2,426 | 723 |
| The product of two matrices of 600 × 600 `f64` | 3,086 | 179 | 3,744 | 625 |
| Quicksort of 10,000,000 numbers | 3,269 | 697 | 3,654 | 1,498 |
| `examples/zkp/bulletproofs.al demo` | 4,547 | 2,523 | 9,005 | 6,757 |

The last one does most of its arithmetic in kernel functions, which had
registers before. The programs are smaller too: the compiler for macOS
has 379,986 bytes (792,786 with `--registers=0`), the assembler 462,546
(825,810).

### The runtime written in alang

Not every builtin is machine code written by hand in the assembler. The
printing builtins, the float operations, `str_eq` and `os_alloc` are.
`make_f64`, `fprint`, the other string builtins, the channels, `alloc`
and the heap, the region and slab allocators, the coroutines and the
scheduler are functions written in alang, in `selfhost/dfvm_rt.al`:

| Builtin | Function | Result |
|---|---|---|
| `make_f64` | `@rt.make_f64` | The float of a literal: whole part + digits / 10^count. |
| `fprint` | `@rt.fprint` | Prints the whole part of a float and a line end. |
| `str_len` | `@rt.str_len` | The number of bytes before the zero byte. |
| `str_at` | `@rt.str_at` | Byte number i of the string. |
| `str_cmp` | `@rt.str_cmp` | -1, 0 or 1 as the first string sorts before, the same as, or after the second; bytes compare as numbers from 0 to 255. |
| `str_cat` | `@rt.str_cat` | A new string: the first followed by the second. |
| `hash_str` | `@rt.hash_str` | The hash of the bytes of the string (see "Builtins"). |
| `str_fmt_int` | `@rt.str_fmt_int` | A new string: the number in decimal. |
| `chan_create` | `@rt.chan_create` | A new, empty channel that holds up to the given number of values. |
| `chan_send` | `@rt.chan_send` | Puts a value into the channel: 1; 0 when the channel is full, -1 when it is closed. |
| `chan_recv` | `@rt.chan_recv` | Takes the oldest value out of the channel; 0 when it is empty. |
| `chan_take` | `@rt.chan_take` | Takes the oldest value out of the channel into the frame of the coroutine that runs: 1; 0 when it is empty. |
| `chan_send_n` | `@rt.chan_send_n` | Puts up to a number of values from memory into the channel under one lock: how many; 0 when it is full, -1 when it is closed. |
| `chan_recv_n` | `@rt.chan_recv_n` | Takes up to a number of the oldest values out of the channel into memory under one lock: how many; 0 when it is empty. |
| `chan_len` | `@rt.chan_len` | The number of values waiting in the channel. |
| `chan_close` | `@rt.chan_close` | Closes the channel. |
| `chan_free` | `@rt.chan_free` | Gives the memory of the channel back (`release`): 0, or -1 while a coroutine or a thread waits on it. |
| `time_ns` | `@rt.time_ns` | The time of day in nanoseconds since 1970, from `os_time`. |
| `random` | `@rt.random` | Random bytes of any number, from `os_entropy` 256 at a time: 0, or the error. |
| `mem_peak` | `@rt.mem_peak` | The most memory held, in bytes, from `os_rusage`. |
| `chan_can_recv` | `@rt.chan_can_recv` | 1 a value is waiting, 0 closed and empty, -1 empty. |
| `chan_wait_recv` | `@rt.chan_wait_recv` | Sleeps until `chan_can_recv` is not -1 (a `.func`; in a `.coro` it is a loop in the coroutine's code). |
| `coro_create` | `@rt.coro_create` | A new coroutine for a `.coro` and its arguments (called by machine code of the assembler, see below); 0 for a function that is not a `.coro`. |
| `coro_resume` | `@rt.coro_resume` | Lets the coroutine run until its next `yield`: the value it yields, its result when it finishes, 0 when it finished earlier. |
| `coro_done` | `@rt.coro_done` | 1 when the coroutine has finished. |
| `sched_create` | `@rt.sched_create` | A new scheduler, with one worker. |
| `sched_spawn` | `@rt.sched_spawn` | Adds a coroutine to the scheduler. |
| `sched_run` | `@rt.sched_run` | Resumes the coroutines of the scheduler until all have finished: in turn on this thread, or on its workers. The number of coroutines that have not finished: 0, unless the scheduler ends a run in which every coroutine waits (+88). |
| `sched_set_workers` | `@rt.sched_set_workers` | Sets the number of workers of the scheduler. |
| `coro_port` | `@rt.coro_port` | The port of the coroutine's last `yield_to`. |
| `region_create` | `@rt.region_create` | A new region with room for the given number of bytes, or 0. |
| `region_alloc` | `@rt.region_alloc` | A piece of the region, its size rounded up to a multiple of 8; 0 when the region has less left. |
| `region_reset` | `@rt.region_reset` | The region hands out its memory from the start again. |
| `region_destroy` | `@rt.region_destroy` | Gives the memory of the region back to the kernel (`release`). |
| `slab_create` | `@rt.slab_create` | A new slab of objects: size, count and alignment; or 0. |
| `slab_alloc` | `@rt.slab_alloc` | A free object of the slab; 0 when all are taken. |
| `slab_free` | `@rt.slab_free` | Puts an object back into its slab. |
| `slab_destroy` | `@rt.slab_destroy` | Gives the memory of the slab back to the kernel (`release`). |
| `thread_spawn` | `@rt.thread_spawn` | Runs a function on an idle thread or a new one. |
| `par_for` | `@rt.par_for` | The parallel loop. |
| `par_workers` | `@rt.par_workers` | The number of parts of `par_for`. |
| `par_set_workers` | `@rt.par_set_workers` | Sets that number. |
| `alloc_record` | `@rt.alloc_record` | Memory for a closure record. |
| `alloc` | `@rt.alloc` | A piece of the heap (`@rt.heap_alloc`) for 1 to 32,768 bytes, else `os_alloc`. |
| `release` | `@rt.release` | Gives a piece back to the heap (`@rt.heap_free`), else `os_release`. |
| `heap_alloc` | `@rt.heap_alloc` | A piece of the heap, filled with zeros (with `@rt.heap_own`, `@rt.heap_batch`, `@rt.heap_class`, `@rt.heap_class_size` and `@rt.heap_zero`). |
| `heap_free` | `@rt.heap_free` | Puts a piece of the heap on the list of its size (`@rt.heap_flush` gives the lists of a worker back at its end). |
| `arena_new` | `@rt.arena_new` | A new arena: 256 bytes of the heap. |
| `arena_take` | `@rt.arena_take` | The next piece of the arena, or a new chunk for it (`@rt.arena_chunk`). |
| `arena_free` | `@rt.arena_free` | Gives every chunk of the arena back (`release`), then the arena. |
| `arena_str` | `@rt.arena_str` | Copies a new string into the arena and gives its piece of the heap back. |
| `bounds_fail` | `@rt.bounds_fail` | Writes the message for an index outside a slice (or a division by zero, a `make` without memory, a contract that does not hold) and stops the program with status 101 (with the helpers `@rt.bounds_put` and `@rt.bounds_num`). |

A channel is a ring of 8-byte values in memory from `alloc` (a piece of
the heap up to 4,083 values): the
capacity, the place of the next value to write, the place of the next
value to read, the number of values waiting (+0 to +24), a lock (+32), 1
once it is closed (+40), a word that threads waiting for a value sleep on
(+48), the number of such threads (+56), the coroutines that wait for a
value (+64) and for room (+72), from offset 80 one slot for every
value, and behind the slots three words: how many values have ever gone
into the channel (at +80 + 8 × capacity), which `chan_send` and
`chan_send_n` count under the lock, so that the live view of a graph
counts the values of its edges (`lib/graph.al`); what a send to the full
channel does (+88 + 8 × capacity): 0 it fails, and the sender waits, 1 the
new value is dropped, 2 the oldest one is, plus 256 times the bytes of the
piece of the heap that a value is the address of and that a dropped value
gives back (an edge with `full:` of a graph); and how many values were
dropped (+96 + 8 × capacity). A channel that drops takes every value of a
send: `chan_send` gives 1 and `chan_send_n` n.

A region is memory from `alloc` that starts with 24 bytes: the address
of the first piece, the address of the next piece to hand out, and the
end. It has the size it was made with; an arena (`arena_new`) grows
instead. An arena is 256 bytes of the heap that start with the next free
byte of the chunk in use (+0), the end of that chunk (+8), the list of
its other chunks (+16) and the size of the last one (+24); its own
pieces start at +32. A chunk starts with the address of the next one and
its size. A new chunk is twice the size of the last, or more until the
piece fits, up to 64 KiB, from `alloc`; a piece of more than 16 KiB gets
a chunk of its own. No byte is handed out twice, so the pieces are zeros
as the heap gave them. A slab starts with 32 bytes: the bytes of one object, the number of
objects, the number of the first free object (-1 when none is free) and
the address of object 0; a free object holds the number of the next free
one in its first 8 bytes.

The assembler carries the DFVM assembly of that file as text (`rt_text` in
`selfhost/dfvm_as/runtime_text.al`). When a program calls one of these builtins in machine
code, the assembler adds the text behind the program and assembles it
with it, and the `call_builtin` becomes an ordinary call of the function.
A program that calls none of them gets none of it. The text has nine
parts, and a program gets only the parts it uses: the heap (with
`alloc` and `release`, which every other part uses as well but the
last, and the arenas), the
functions of coroutines, the scheduler (with the coroutines and the
threads), the region and slab allocators, the threads and the parallel
loop, the message for an index outside a slice, the text of numbers,
the rest (which a program with coroutines gets too), and the report of
a crash (`@rt.crash` and its helpers `@rt.crash_NAME`, which every
program with a line table gets, see "Crash reports"). The functions
are not symbols of the object file: every object file that needs them
has its own copy. A new string of `n` bytes is a piece of `n + 1` bytes
of the heap, which `release` takes back.

After a change to `dfvm_rt.al`, `selfhost/dfvm_rt_embed.sh` compiles it
and writes `rt_text` again; `selfhost/dfvm_rt_embed.sh --check` (which
`run_dfvm_tests.sh` runs) tells whether the two agree. A function
`rt_NAME` in `dfvm_rt.al` becomes `@rt.NAME` and implements the builtin
`NAME`. The file must not use string literals or globals.

Bytecode keeps `call_builtin` for these builtins: the interpreter has
them itself.

### Coroutines in machine code

A coroutine is stackless. It is a `.coro`, and what lives across a
`yield` (its slots and the values on its operand stack) is kept in its
frame, memory from `alloc` that `@rt.coro_create` gets. No machine stack
survives a `yield`: the code a coroutine calls runs on the stack of the
side that resumed it and has returned before the coroutine yields. A
function that needs to pause in the middle of calls is not a coroutine;
it is written as a function that the coroutine calls between its yields.

The frame, 8 bytes a word:

| Offset | What |
|---|---|
| +0 | where the coroutine continues; 0 before its first resume |
| +8 | the code address of the coroutine |
| +16 | 1 when the coroutine has finished |
| +24 | the value of its last `yield`, or its result |
| +32 | why it waits: 0 it can run, 1 a full channel, 2 an empty channel, 3 a descriptor, 4 a channel that is to become empty, 5 plus 256 times a time in milliseconds a descriptor or that time, 6 a select |
| +40 | the channel it waits for; for a descriptor, the 8 bytes of its `pollfd` (descriptor, events, and the events that came) as one word; for a select its record |
| +48, +56 | for a scheduler: its address, and the next coroutine in a queue or on a waiting list; `coro_create` sets them to 0 and the code of a coroutine never writes them |
| +64 | the port of its last `yield_to`; in a coroutine that runs as a node of a graph and yields to its edges, the record of those edges (`lib/graph.al`, `GraphYield`) |
| +72 | its slots, the parameters first; then the number of values that lay on its operand stack at the last `yield`, and up to 16 of them |

The 8 bytes before the code of a `.coro` hold the size of its frame
(the low 32 bits) and `CORO` (0x434F524F, the high 32 bits).
`coro_create` is a call of `@rt.coro_create` with the place of the
arguments on the stack, their number and the bytes one value takes on
the stack. It reads the function's word, gets a frame of that size,
notes the code address and copies the arguments into the first slots. A
function without the word, or one with fewer parameters than arguments,
gets 0, which `coro_resume`, `coro_done`, `coro_port` and `sched_spawn`
take as a coroutine that has finished. With `--run` the code starts with
8 zero bytes, so that the word before the first function can be read.

One register holds the frame of the coroutine that is running, `x20` on
aarch64 and `r12` on x86-64. The entry point sets it to 0.

- To resume a coroutine (`coro_switch`) is a plain call of its code with
  the register set to its frame; the register of the resumer is saved
  around the call. `@rt.coro_resume` does it for a coroutine that has not
  finished and reads the value at +24.
- The code of a `.coro` starts like that of a function, then copies the
  slots and the operand stack in from the frame and continues at +0, or
  at its first instruction when +0 is 0. Its parameters take no code:
  they are in the frame already.
- `yield` stores its value at +24, copies the slots and the operand stack
  out to the frame, stores the address behind it at +0 and returns from
  the call. More than 16 values on the operand stack stop the program
  (`brk` / `ud2`).
- `coro_ret`, and `ret` in a `.coro`, store the value at +24, set +16 to 1
  and return.
- `chan_send_b`, `chan_recv_b` and `chan_wait_recv` in a `.coro` are
  loops in the code of the coroutine: `chan_send` until it works (or the
  channel is closed), or `chan_can_recv` until the channel has a value or
  is closed, then `chan_recv` (for `chan_recv_b`) or the result of
  `chan_can_recv` (for `chan_wait_recv`). While the channel is full or
  empty the coroutine notes why it waits at +32 and +40 and yields 0. In
  a `.func` the first two are `chan_send` and `chan_recv`, which do not
  wait, and `chan_wait_recv` is `@rt.chan_wait_recv`, which lets the
  thread sleep.
- `io_wait` in a `.coro` is a loop too: `@rt.io_ready`, which looks at
  the descriptor with `poll` without waiting, until it gives the events
  that came or an error. While it gives 0 it has noted 3 and the `pollfd`
  at +32 and +40, and the coroutine yields 0. In a `.func` it is
  `@rt.io_wait`, which waits in `poll`.
- `select` in a `.coro` is a loop too: `@rt.select_try` until it gives
  another number than -1; while it gives -1 the coroutine notes 6 and
  the record at +32 and +40 and yields 0, and the worker of its
  scheduler puts it on the waiting lists of the channels of the select
  (`@rt.sched_select`). In a `.func` it is `@rt.select`, which lets the
  thread sleep.
- `io_wait_until` in a `.coro` is the same loop with
  `@rt.io_ready_until`, which also gives 65536 when the time has come
  (the loop turns that into 0) and notes 5 plus 256 times the time in
  milliseconds at +32. In a `.func` it is `@rt.io_wait_until`.

A coroutine is not called: `call` of a `.coro` is an error, and so is
`alloca` in one. A coroutine may resume other coroutines, and it may be
made in one object file and resumed in another.

### Not in object files yet

The assembler reports these with `... is not supported in object files
yet` and writes no file:

- The builtin `unknown`. The compiler does not write it any more: a
  call of a function the file does not define is `call @NAME N`.
- `push_fn` and `push_fn_name` of a function from another file, so the
  function of a coroutine is in the file that creates the coroutine.

Two rules are stricter than for bytecode, where the interpreter does not
mind:

- `call @NAME N` to a function of the same file must give N as the number
  of the function's parameters.
- `main` takes at most two parameters, and every instruction stands
  inside a function.

## Executable files

`--exec` writes a whole program that can be run. The assembler does what
the linker does for an object file, so no linker, SDK or C library is
involved.

```sh
dfvm-as program.dfasm program --exec [--target=macos|linux|freebsd] [--aarch64|--x86-64] [--simd=auto|sse2|avx2] [--pipeline=0|1|2] [--registers=0|1] [--places=0|1] [--popcount=auto|vector] [--profile[=instructions]] [--strip]
./program
```

The target is chosen as for `--object`: the machine the assembler runs on
unless `--target` or a processor is given, so a program for another system
can be written anywhere. The code is the code of an object file: the same
instructions and builtins, the same entry point, and `main` gets the
argument count and the argument vector. What differs:

- The program is one file. A call of a function that the file does not
  define is an error (`unknown function`), and the file must have a
  `main`. A program in several files goes through object files and the
  linker.
- The data (the globals, then the strings) starts on a page boundary
  behind the code, and the assembler fills in the places in the code that
  hold its address.
- The output file is removed and created anew with mode 0755, so it can
  be run whatever was there before.

| | Linux (`--target=linux`) | macOS (`--target=macos`) |
|---|---|---|
| Format | ELF executable, aarch64 or x86-64, loaded at 4 MiB | Mach-O executable, arm64, position independent, loaded above 4 GiB |
| Layout | file header and three program headers (232 bytes), the code, and from the next 4 KiB boundary the data | header and 13 load commands (808 bytes), the code at 1024, `__DATA` on the next 16 KiB boundary, then `__LINKEDIT` |
| Memory | the headers and the code can be read and executed, the data read and written (64 KiB further on in memory than in the file, so the two never share a page), the stack is not executable | `__TEXT` read and execute, `__DATA` read and write |
| Extras | none | what macOS asks of every arm64 program: `dyld` and `libSystem` are named although nothing is imported, an `LC_UUID`, and an ad-hoc code signature (SHA-256 of every 4096-byte page) |

A program for FreeBSD (`--target=freebsd`) is the ELF file of the Linux
column with what marks it for FreeBSD (see "Object files"): byte 7 of the
file is 9, and a fourth program header (`PT_NOTE`) points at the note
`FreeBSD`, which lies behind the program headers, 288 bytes into the
file. The code therefore starts at 312 and not at 232.

The file depends on the input alone. The signing identifier of a Mach-O
file is the fixed string `a.out` and its UUID is made from a hash of the
file, so the same assembly gives the same bytes on every machine. The
paths of the `.file` lines are part of the input: the compiler writes the
path of a source as it was given, so a program compiled from another
directory, or with a path of another length, has other bytes in its line
table and its DWARF (`--strip` leaves both out).

## The web

`--exec --target=web` writes a WebAssembly module, the form of a program
that browsers run:

```sh
dfvm-as app.dfasm app.wasm --exec --target=web [--strip]
```

The assembly is the same as for the other targets. The processor is
WebAssembly, so there is no processor option, and no `--object` and
`--run`. `--strip` leaves out the names of the functions, which a browser
shows in its messages and its profiler. `web/alang.js` runs a module in a
page (or in deno, or in anything else with the `WebAssembly` object of
JavaScript) and `lib/web.al` with `web/page.js` gives a program the page:
elements, events, timers, a canvas, storage, requests and WebSockets.
`examples/web/` has two apps.

### Functions of the host

```
.extern @set_title string
.extern @measure string f64 : f64
.export @on_click i64
```

`.extern @NAME TYPE ... : TYPE` declares a function that the host, for
the web JavaScript, gives the program: the types of its parameters and,
behind the colon, of its result. `call @NAME N` calls it. `.export @NAME
TYPE ... : TYPE` lets the host call the function `@NAME` of the file. The
lines may stand anywhere outside functions; the compiler writes them
behind the functions, for every `extern fn` that the program calls and
every `export fn` (see "Functions of the host" in `SYNTAX.md`).

| Type | In a slot of the program | In WebAssembly | In JavaScript (`web/alang.js`) |
|---|---|---|---|
| `i8` `u8` `i16` `u16` `i32` `u32` | the number | `i32` | a number |
| `i64` `u64` | the number | `i64` | a number, or a BigInt above 2^53 |
| `f32` `f64` | the bits of a double | `f32` `f64` | a number |
| `bool` | 0 or 1 | `i32` | `true` or `false` |
| `string` | the address | `i32` | a string (`null` for address 0) |
| `[i8]` ... `[f64]` `[bf16]` | two slots, the address and the length | two `i32` (two results) | a typed array |

The assembler writes the code that converts them: what comes from the
host is cut to the type, so an `i8` is never 300. A slice counts as two
arguments in `call`, and as a result it is what `ret2` gives. An
`.extern` that is not there when a module calls the function is an error,
as is an `.export` of a function that does not exist, has another number
of parameters, or is a coroutine.

For the other targets the two lines are checked and have no effect: an
object file has the function as an undefined symbol, as without the line,
and every function of the file can be called from another one. With the
C library (`--libc`, and on iOS) they are functions of C (see "Functions
of C"). With `--exec --host-stubs` the file gets a function for every
`.extern` in it: it writes to the error output that this host does not
have the function and ends the program with status 126. `dfvmd` uses it
for programs that run in a page and on machines at once.

### What a module holds

Only the functions that `main` and the exported functions use, with the
functions of the runtime among them, are in the module, and only the
strings of these. So an instruction or a builtin that the web does not
have is an error only where the program can reach it.

| | |
|---|---|
| Imports from `"alang"` | `os_read(file, address, bytes)`, `os_write`, `os_open(path, access)`, `os_create(path, mode)`, `os_close(file)`, `os_unlink(path)`, `os_seek(file, offset, from)`, `os_exit(status)`, `clock_ns()`, `os_time(address)`, `os_entropy(address, bytes)`, `os_sync(file)`, `os_truncate(file, bytes)`, `os_rusage(address)`, `os_mkdir(path, mode)`, `os_rename(path, new path)`, `os_rmdir(path)`, `os_readdir(file, address, bytes, address)`, `os_create_new(path, mode)` and `os_flock(file, how)`, each when the program uses it. They work like the builtins of these names; the offsets, the size of `os_truncate` and the clock are `i64`, everything else `i32`. Printing is `os_write`. `web/alang.js` has them: `os_time` from `performance.timeOrigin` and `performance.now()`, `os_entropy` from `crypto.getRandomValues`, `os_rusage` with only the size of the memory of the module at +32, the files and directories from the object of the files (`MemoryFiles` in memory, or the files of the browser in a worker of the page, `web/worker.js`; `-38` for a function that the object does not have). `os_readdir` writes the entries as `getdents64` of Linux does, which `lib/os.al` reads on the web. |
| Imports from `"host"` | the functions of the `.extern` lines that the program uses |
| Exports | `memory`; `main(argc, argv) -> status`, all `i32`, when there is a function `main` (a file with `.export` lines needs none); the functions of the `.export` lines; and `alang.alloc(bytes)` and `alang.release(address, bytes)`, both `i64`, when a function between the program and the host has a string or a slice or `main` takes `argv` |
| Section `alang` | the `.extern` and `.export` lines of the module as text, one a line, with `extern` and `export` in place of `.extern @` and `.export @`; `web/alang.js` reads the types there |
| Section `name` | the names of the functions, without `--strip` |

The memory starts with 4096 bytes that nothing uses, then come 1024 bytes
of the runtime, the sizes of the frames of the coroutines, 1 MiB for
`alloca` (each when the program needs it) and the strings. What `alloc`
gives lies behind them, and the memory grows by pages of 64 KiB
(builtin 78, `mem_grow`, in alang `__mem_grow(pages)`: the number of the
first new page, or -1; it exists for the web only). An address is a whole
number in a slot, as elsewhere, and WebAssembly uses its lower 32 bits.

`alloc` and `release` are those of machine code (`@rt.alloc` and
`@rt.release`): pieces of up to 32 KiB come from the heap, larger ones
are whole pages, and what is released is used again. `release` needs
the size that `alloc` was asked for. The pages come from `os_alloc` and
go back with `os_release`, which are written in alang here
(`rt.web_os_alloc` and `rt.web_os_release` in `selfhost/dfvm_rt.al`):
pages of 64 KiB of the memory of the module, which a list of free
ranges keeps for the next `os_alloc`.

### What is different on the web

- `target_os` gives 3 and `target_cpu` 2.
- There is one thread. `thread_spawn` fails (a negative number),
  `cpu_count` gives 1, `par_for` runs its parts one after the other and a
  scheduler runs all its coroutines on that thread. `sched_run` also
  returns when every coroutine waits for a channel, whatever +88 of the
  scheduler is; it gives the number of coroutines that have not finished
  (+96 is 1 then), and can be called again after a function that the host
  calls has sent a value. The atomic builtins
  work. `thread_wait` for a word that nobody can change any more stops
  the program.
- Sockets, `os_poll`, `os_set_nonblock`, `os_mprotect` and the
  processes (`os_fork`, `os_exec`, `os_wait`, `os_dup2`) fail with -38.
  The files and directories are those of the host (`os_mkdir`,
  `os_rename`, `os_rmdir`, `os_readdir`, `os_create_new` and `os_flock`
  too): in memory on a page, where a lock that another descriptor holds
  is `-11` since nothing may wait; the files of the browser that stay, in
  a worker of the page (`lib/web_worker.al`). The error numbers are those
  of Linux. `os_map_file` reads the file into new memory of `os_alloc`.
- `syscall` and the vector kernels (101 to 125) are errors. A `.kernel`
  is a function of WebAssembly whose vectors are two locals of type
  `v128` each (see "Kernel functions").
- Nothing may wait for an event inside a call from the host on a page: a
  program gives the host a function to call instead. A program in a
  worker of the page may wait (`web/worker.js`): a second worker,
  `web/worker-host.js`, does what it waits for and answers through
  shared memory, on which the first one waits (`Atomics.wait`).
- A division by zero, -2^63 divided by -1, an address outside the memory
  and the end of a function without `ret` stop the program with an
  exception of WebAssembly.
- The operand stack must have the same depth on every way to a label, and
  no instruction may take more values than the function has put there;
  both are errors of the assembler. Code of the compiler is always so.
- Which NaN an invalid operation on floats gives is up to the browser.

### How the code is made

A function of DFVM is a function of WebAssembly, its slots are locals,
and the operand stack is that of WebAssembly between two labels. Values
that lie on it at a label or a branch go through locals. WebAssembly has
blocks to leave and loops to repeat instead of branches to labels; the
assembler puts them around the labels of the assembly. Where branches
enter a loop in the middle, which the compiler never writes, the function
becomes a loop around a table of its labels, and so does every coroutine,
because a resumed coroutine starts behind its last `yield`. A coroutine
keeps its slots and its operand stack in the frame that is described in
"Coroutines in machine code"; +0 holds the number of the label where it
goes on, +8 its function value. A function value is the number of the
function in the table of the module, from 1 on.

The compiler and the assembler run as modules themselves, and write the
same files there, byte for byte (`selfhost/tests/run_web_tests.sh`).

## iOS

`--target=ios` writes an object file for an iPhone or iPad, and
`--target=ios-simulator` one for the iOS simulator on a Mac with Apple
silicon:

```sh
dfvm-as app.dfasm app.o --object --target=ios-simulator
```

Both are arm64 only, and there is `--object` only: Apple's tools link the
object file into an app, with the app's Swift or Objective-C. iOS has no
`main` of its own for a program to own, so the entry point is the
function of C `int alang_main(int argc, char **argv)`, which the app
calls; it runs `main` and returns its result. AlangKit gives it the
arguments of the process (`CommandLine.argc`, `CommandLine.unsafeArgv`),
behind which the environment lies, so `os_args` and `os_env` work in an
app; a host that gives `alang_main(0, NULL)` gives no environment, and
`os_env` gives 0 there. Nothing ends the app when
`main` returns: the program stays, and the app calls its exported
functions later. `ios/AlangKit` is a Swift package that does all this for
SwiftUI, with the controls of iOS (lists, fields, switches, pickers,
screens that are pushed, alerts) and a canvas, and passes the events of
the app's life on (a start in the background, remote notifications,
background tasks); `lib/ios.al` is its side in alang. Its part
`AlangCore` has what needs no screen (calls with bytes from Swift,
timers, files, requests, the network's changes) without SwiftUI or
UIKit, for an extension of the app that runs a program, such as a
notification service extension. Three scripts in `ios/` build apps:

| Script | What it does |
|---|---|
| `ios/alang-object.sh [--target=...] [--root DIR] p.al p.o` | compiles and assembles a program for an app; in a Run Script phase of Xcode the target follows the platform being built (`PLATFORM_NAME`) |
| `ios/alang-app.sh [--local] [--plist F] [--entitlements F] [--assets D] p.al OUT [SWIFT...]` | an app for the simulator without an Xcode project: the object file, AlangKit and `ios/app/AlangApp.swift` (or the Swift files given) linked by `swiftc`, and the icon of the asset catalog `ios/app/Assets.xcassets` (or `--assets D.xcassets`) compiled by `actool`; `--local`: the app may talk to servers of the local network without TLS; `--plist`: keys for its Info.plist; `--entitlements`: its entitlements, in the program as the simulator reads them |
| `ios/alang-xcode.py [--team TEAM] OUT p.al[:NAME[:BUNDLE_ID[:local]]] [OPTION...]...` | an Xcode project with a target for each program: it compiles the program before the Swift sources, links it with the package AlangKit, and is signed by Xcode (automatic signing) for iPhones and iPads. An app has the icon of `ios/app/Assets.xcassets` (`AppIcon`), or of its own asset catalog. After an app: `--assets D.xcassets`, `--plist F`, `--entitlements F`, `--swift F` (its own Swift files), and `--extension e.al[:NAME[:BUNDLE_ID]]`, a notification service extension with a program of its own, linked with `AlangCore` only and embedded in the app (the options after it are the extension's) |

`examples/ios/` has three apps, Life, Gallery (every view of
`lib/ios.al`) and Notes (requests and a WebSocket to the server
`examples/net/notes_server.al`), their project `Examples.xcodeproj` (which
`ios/alang-xcode.py` writes), and `build.sh`, which builds them for the
simulator, with Xcode, or for the connected device, and for the App
Store: `--archive` (an archive and an `.ipa` signed for the App Store)
and `--upload` (sent to App Store Connect, for TestFlight;
`docs/guide/hosts.md`, "TestFlight and the App Store").

The object file is a Mach-O file whose `LC_BUILD_VERSION` names the
platform (2 iOS, 7 the iOS simulator), iOS 18.0 as the oldest system and
18.0 as the SDK. A test program without an app runs in the simulator as
it is: link it with `-e _alang_main` and start it with `xcrun simctl
spawn`, which passes its output, its input and its exit status through.

```sh
ld -arch arm64 -platform_version ios-simulator 18.0 18.0 -o prog prog.o \
    -lSystem -syslibroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" -e _alang_main
xcrun simctl spawn booted "$PWD/prog"
```

`selfhost/tests/run_ios_tests.sh` runs the calls between alang and C,
every example that ends by itself and the test suite of DFVM in the
simulator this way. It also builds the apps of `examples/ios/` (with and
without Xcode), runs the test of the life of an app and of its extension
(`lib/tests/ios_wake.al`, `ios_wake_service.al`; `xcrun simctl push`
starts the app in the background), `lib/udp.al` and `lib/quic.al` in the
simulator, and the test of `lib/ios.al` and AlangKit
(`lib/tests/ios_test.al`) as an app in the simulator, whose output
`xcrun simctl launch --console-pty` passes through.

### Through the C library

On iOS the C library, `libSystem`, is the only way to the kernel. With
`--libc`, on macOS, and always for iOS, the code makes no system call
itself: each system call becomes a call of a function of C, through a
small routine at the end of the code for each one the program uses.

| Builtin | Function of C |
|---|---|
| `os_read`, `os_write`, `os_open`, `os_create`, `os_close`, `os_exit`, `os_unlink`, `os_seek` | `read`, `write`, `open`, `close`, `_exit`, `unlink`, `lseek` |
| `os_mprotect`, `os_map_file`, `os_alloc`, `os_release` (the pages of the heap and of the threads) | `mprotect`, `mmap`, `munmap` |
| the builtins `socket_...`, `os_poll`, `os_set_nonblock` | `socket`, `bind`, `listen`, `accept`, `connect`, `sendto`, `recvfrom`, `setsockopt`, `getsockopt`, `socketpair`, `getpeername`, `poll`, `fcntl` |
| `cpu_count` | `sysctl` |
| `thread_spawn` | `pthread_create` and `pthread_detach`; the thread then moves to the stack that the runtime made for it |
| `thread_wait`, `thread_wake` | `os_sync_wait_on_address`, `os_sync_wake_by_address_any` and `_all` (iOS 17.4 and macOS 14.4 on) |
| `thread_yield` | `sched_yield` |
| the printing builtins | `write`, `writev` |

A routine keeps every register but `x0` and the return address, as a
system call does, and turns a failure (-1 and `errno`, from `__error`)
into the negative error number that the builtins give elsewhere.
`target_os` gives 0, as on macOS. The builtin `syscall` stays a system
call (`svc`), which iOS does not allow.

### Functions of C

With the C library, the `.extern` and `.export` lines (see "Functions of
the host") are functions of C. `call @NAME N` of an `.extern` function
calls the function `NAME` of C (`_NAME` in Mach-O) by the calling
convention of C for arm64 on Apple's systems, and each `.export @NAME`
line gives a function of C `NAME` that calls the function of alang:

| Type | In C |
|---|---|
| `i8` `u8` `i16` `u16` `i32` `u32` `i64` `u64` | `int8_t` ... `uint64_t` |
| `f32` `f64` | `float` `double` |
| `bool` | `bool` |
| `string` | `const char *`, ending with a zero byte |
| `[T]` | two arguments, a pointer and an `int64_t` length; as a result, a struct of the two (`alang_slice` in `ios/AlangKit/Sources/CAlang/include/alang.h`) |

Whole numbers and pointers go in `x0` to `x7`, floats in `d0` to `d7`
(`s0` to `s7` for `f32`), and what follows on the stack, each at its own
size and alignment, as Apple's convention has it. What comes from C is
cut to the type and a `bool` to 0 or 1, as on the web.

A string that C gives the program, as an argument of an exported
function or the result of an `.extern` one, is copied into the memory of
the program; one that the program gives C stays the program's. A slice is
lent both ways, and a slice that an `.extern` function gives back is the
memory of C, which the program uses as it is.

An exported function runs like `main`: no coroutine is running, and a
function value that the program gave C (a number) comes back to the
program through an exported function that calls it with `__call_fn`. It
keeps what C wants kept (`x19` to `x28`, `d8` to `d15`). C may call it
on any thread, one call at a time for each thread, but not from inside a
coroutine of the program. `push_fn` of an `.extern` function is an
error. A program for iOS needs no `main` when the app only calls its
exported functions.

## Running from memory

`--run` is the just-in-time path. The assembler translates the program to
machine code as it does for an object file, but into memory, and runs it
at once. No file is written and no linker is involved.

```sh
dfvm-as program.dfasm [--simd=auto|sse2|avx2] [--pipeline=0|1|2] [--registers=0|1] [--places=0|1] [--popcount=auto|vector] [--strip] --run [ARGUMENT...]
```

Everything behind `--run` belongs to the program, also words that look
like options. Its `main` gets the argument count and the argument vector,
with the input path first and the ARGUMENTs behind it. The exit status of
`dfvm-as` is the result of `main`, and `halt` ends with status 0. A
mistake in the text is reported as for the other outputs, with exit status
1, before anything runs.

The code is the code of an object file for the machine the assembler runs
on, so the same instructions and builtins work and the same ones are
missing (see "Not in object files yet"; the message reads `is not
supported by --run yet`). What differs:

- The code and the data lie in one piece of memory, the data on the next
  64 KiB boundary behind the code. Every function finds the data at a
  known distance, so nothing is left for a linker to fill in.
- The program is one file. A call of a function that the file does not
  define is an error (`unknown function`), and the file must have a
  `main`.
- The entry point is a function that the assembler calls. It takes no
  arguments: the argument count and the argument vector are constants in
  its code. It returns the result of `main` to the assembler.

The memory is never writable and executable at the same time. It is
writable while the code is written and is then made readable and
executable with `mprotect` before it is called; the data stays writable
and is not executable. Apple silicon does not allow both at once. The
assembler does not flush the instruction cache itself: all code is
written before its pages become executable and is not changed afterwards.

The compiler runs this way too:

```sh
dfvm-as parser.dfasm --run program.al program --exec
```

compiles `program.al` with a compiler that exists only in memory.

## Crash reports

Machine code of a program with `main` (`--exec`, `--object` and `--run`)
reports a crash: when it stops on a signal of the processor, it prints
the place in the alang source, what happened and the calls that led
there on the standard error, and then ends by the signal, as it would
without the report: a shell shows status 128 + the number of the signal
(139 for a segmentation fault), a process that waits for it sees the
signal, and the system writes a core file where it keeps them:

```
walk.al:3: segmentation fault in read_at, address 0x0
  called from walk (walk.al:10), main (walk.al:21)
```

The first line names the file and line of the place (or, in a routine
without lines such as the print routines of the assembler, of the call of
it), what happened, the function, and for a fault the address that was
read or written. Then come the calls, the innermost first, each the
function that made the call and the place of the call:

| What happened | Signal | Status in a shell |
|---|---|---|
| `segmentation fault`, `address 0x...` | SIGSEGV | 139 |
| `bus error`, `address 0x...` | SIGBUS | 135 (Linux), 138 (macOS, FreeBSD) |
| `stack overflow`, `address 0x...`: a fault within 64 KiB below or 1 MiB above the stack pointer | SIGSEGV or SIGBUS | as above |
| `illegal instruction` (x86-64: the end of a function without `ret`, `ud2`) | SIGILL | 132 |
| `trap` (aarch64: the end of a function without `ret`, `brk`) | SIGTRAP | 133 |
| `arithmetic error` (x86-64: a division by zero that `--no-div-check` let through) | SIGFPE | 136 |

The same return address several times in a row is one entry with its
count (`down (deep.al:3) 149364 times`, a recursion that overflowed the
stack). Of more than 24 entries the first 20 and the last 4 are printed,
with the number of calls between them (`... 37 more calls ...`). Lines
are broken before 79 bytes. A function of the runtime has its `rt.` name
(`rt.coro_resume`, `rt.thread_main`), a closure the name the compiler
gave it (`__cl_0`).

How it works:

- While it writes the code, the assembler notes which function, file and
  line each piece of it comes from (the `.file` and `.line` lines). In a
  program with `main` it writes them behind the code as the line table:
  the functions (code offset, name, flags), the names of the files, and
  rows of the code offset, the function, the file and the line, each the
  difference from the row before as LEB128 numbers (the layout is in
  "Lines and crashes" in `selfhost/dfvm_as/lines.al`). The compiler is about 70 KB of
  table in a program of 714 KB.
- The entry point first installs a handler for SIGSEGV, SIGBUS, SIGILL,
  SIGTRAP and SIGFPE (`sigaction` with `SA_SIGINFO | SA_ONSTACK`) on a
  stack of its own, 64 KiB from `mmap` (`sigaltstack`), so that it runs
  also when the stack has overflowed. On Linux on x86-64 the action names
  a restorer (`rt_sigreturn`), which the kernel requires. On macOS the
  kernel calls the trampoline of the action, which is the handler.
- The handler takes pc, the frame pointer, the stack pointer, the link
  register (aarch64) and the address of the fault out of the context
  that the kernel gives it, and calls `@rt.crash` (in `dfvm_rt.al`),
  which takes memory from the kernel only, writes the first line at once,
  then follows the frame records: every function starts by pushing the
  frame pointer of its caller and the return address (`stp x29, x30` /
  `push rbp`). In a routine without a frame record, or at the first
  instruction of a function, the return address is still in x30 or at
  the stack pointer. The calls end at the entry point, at the start of a
  thread, or at a return address outside the code.
- `@rt.crash` returns the signal. The handler sets its action back to
  the default (`sigaction`), sends it to the program again (`kill`) and
  lets it through (`sigprocmask`; it is held while its handler runs), so
  that the program ends by it. When another thread gets it and ends the
  program, this one waits; only when `kill` fails does it end with
  status 128 + the signal.

Not covered:

- `--strip` leaves out the table, the handler and `@rt.crash`: the code
  is then byte for byte what it was before the line table existed, and a
  crash ends the program by the signal as before.
- With the C library (`--libc`, iOS) the system's own crash reports
  remain, and bytecode and WebAssembly modules have no signals.
- Only the main thread has the stack of the handler: a thread whose
  stack overflows ends by the signal without a report. A crash in a
  thread is reported, with the calls of that thread.
- An object file without `main` has no table: its functions are
  addresses in the report of a program that links it.
- Code of C in the program (`--libc` aside, functions of other object
  files) appears as an address, and the calls are followed through it
  only if it keeps frame records.

## Profiles

`--profile`, with `--exec` for macOS and Linux, writes a program that
notes while it runs where it is, and prints at its end where its time
went, on the standard error:

```
$ dfvm-as bench.dfasm bench --exec --profile
$ ./bench lists/acl-D8.tcam packets.txt
...
profile: 10064 samples in 10.09 s of processor time
  time by function
     67.9%  pplus_lookup
     17.1%  pplus_lookup8_n
      9.1%  pplus_lookup6_n
      2.1%  tk_bits
  time by line
     18.1%  examples/trie/palmtrie.al:825 in pplus_lookup
     14.1%  examples/trie/palmtrie.al:826 in pplus_lookup
      5.5%  examples/trie/palmtrie.al:824 in pplus_lookup
     ...
```

A sample is the address of the instruction that was running when the
kernel had counted another piece of processor time for the program: a
millisecond on Linux, about four on macOS. The first line says how many
there are and how much processor time the program used, its own and the
kernel's for it, all threads together. Then come the functions and the
lines of the source with at least half a percent of the samples (at most
20 and 40), the largest first. A function is the one that was running,
not its callers; a routine of the assembler or of the runtime has no
line (`(no line) in rt.print_int`); a sample outside the code of the
program (a library of C that it was linked with) counts as `(not in the
code of the program)`. The program prints, returns and ends as it does
without `--profile`, some percent slower.

Where a sample falls is as exact as the processor reports it. An x86-64
processor names the instruction that was running; an Apple processor
names one a few instructions later, so that on macOS the share of a
short line may show at the line behind it, and the time after a loop
that ended (a branch guessed wrong) at the lines behind the loop. A
function's share is right on both.

How it works: the program has the line table and the setup of the
report of a crash (see "Crash reports"), and the setup does three things
more. It takes a buffer for 2^20 samples from the kernel (`mmap`). It
installs a handler of `SIGPROF` (`sigaction` with `SA_RESTART`, so that
a system call that the signal interrupts goes on), which adds the
address of the instruction, out of the context that the kernel gives
it, to the buffer; on macOS, where the kernel calls the handler itself
and not a routine of the C library, the handler ends with the system
call `sigreturn`. And it starts the timer of the processor time
(`setitimer` with `ITIMER_PROF` and a millisecond). Where the program
ends, a routine stops the timer and calls `@rt.prof_report`
(`dfvm_rt.al`), which looks every address up in the line table, counts,
and prints: behind `main` at the entry point, in front of the system
call of the builtin `os_exit`, and in a handler of `SIGINT` and
`SIGTERM`, so that a program that is interrupted (Ctrl-C) or told to end
reports as well and then ends with 130 or 143. A program that ends by a
crash has the report of the crash only. Samples behind the 2^20th are
counted and not kept (`, N more were not kept`).

`--profile=instructions` adds a third part, the samples by their
instruction, down to a fifth of a percent and at most 60: the function,
the offset of the instruction in its code, and the line.

```
  time by instruction
     18.1%  pplus_lookup6_n+0xba8, examples/trie/palmtrie.al:892
      9.3%  pplus_lookup6_n+0xa9a, examples/trie/palmtrie.al:882
```

The offsets are those of a disassembly of the same code (of the object
file that `--object` writes with the same options: `objdump -d`, `otool
-tv`), so the part says which load, which branch, which store of a line
takes the time.

Not for FreeBSD, `--libc`, `--strip`, `--run` and object files. The
instructions and the cycles of a stretch of code, which say whether it
does too much or waits, are what `lib/perf.al` reads (`os_proc_usage`,
macOS).

## Lines for debuggers (DWARF)

An object file (`--object`) whose input has `.file` lines also holds the
places as DWARF 4, so that `gdb` and `lldb` show the file and the line of
an address, the calls with their lines and the source, and stop at a
line (`break walk.al:8`) or a function (`break walk`):

```
#0  0x000000000040102e in read_at () at walk.al:2
#1  0x00000000004010b1 in walk () at walk.al:8
#2  0x000000000040111a in main () at walk.al:15
```

| Section | What it holds |
|---|---|
| `.debug_abbrev` | the forms of the entries below |
| `.debug_info` | one compile unit (named by the first `.file`, the directory `.`, the producer `alang dfvm-as`, from the start to the end of the code) and a subprogram for every function with code: its name as in `.func`, the file and line of its start (not for the functions of the runtime and the assembler), and its code |
| `.debug_line` | the files of the `.file` lines, and the rows of the code as a line program: a row where the line, the file or the function changes, line 0 for code of a file without a line; the code of the runtime and of the routines of the assembler, which has no file, lies between sequences, so a debugger shows its function (`rt.entry + 24`) and no line |
| `.debug_ranges` | the pieces of a function whose code another one interrupts, such as a function with a closure (its subprogram then has `DW_AT_ranges` in place of a low and a high pc) |

The names of the files are those of the `.file` lines, as the compiler
got them, relative to the directory `.`: a debugger finds them from the
directory where the program was compiled. The functions keep their
symbols (`dfvm.NAME`). In ELF the addresses in `.debug_info` and
`.debug_line` are relocations against the symbol of `.text`
(`R_X86_64_64`, `R_AARCH64_ABS64`) and the offsets into the other
sections relocations against theirs (`R_X86_64_32`, `R_AARCH64_ABS32`),
so the sections of several object files link into one (with C code that
has its own DWARF too). In Mach-O the sections are in the segment
`__DWARF` (`S_ATTR_DEBUG`); the linker does not copy them but notes the
object file in the program, and `lldb` reads them from there (or
`dsymutil` puts them into a `.dSYM`); the addresses of the code have
relocations as the C compiler writes them (`ARM64_RELOC_UNSIGNED` of
section 1). They cost about a sixth of the object file (the compiler:
923 KB in place of 788 KB) and nothing in the time of the assembler.

Not there yet: types and variables, the frames for unwinding
(`.debug_frame`; the debuggers follow the frame records), and DWARF in
executable files from `--exec` and in bytecode and WebAssembly. `--strip`
leaves the sections out, as it does the line table, and so do `--libc`
and iOS, which have no rows.

## Loading programs at run time

`dfvm/daemon/` has `dfvmd`, a daemon that takes DFVM assembly over HTTP
and runs it as machine code, each program in a process of its own, and
`web/dfvm.js` does the same in a web page with WebAssembly: the assembler
as a module (`dfvm-as` through `--target=web`) translates the text in the
page. `dfvm/daemon/DAEMON.md` describes both.

## What the compiler can translate today

The assembly text and the bytecode of `--dfvm` cover the same part of the
language:
integers, strings, globals, `let` and `mut`, arithmetic, comparisons and
bit operations, `if`, `while`, `for`, `loop`, `break` and `continue`, function
calls, closures (see "Closures" below), coroutines with `yield` and
`await`, the scheduler, channels, the string builtins, and the memory and
system builtins (`__mem_load`, `__mem_store`, `__byte_load`,
`__byte_store`, `__syscall`, `__malloc` as the builtin `alloc`,
`__alloca` as `alloca`, `__print_str` and `__print_str_ln` as `print_str`
and `println_str`, `__release` as `release`, and the builtins from 38
on: `__prefetch`, the region and slab allocators, `__mem_load_f32`,
`__mem_store_f32` and `__mem_load_bf16`), the system calls by name (the
file and memory calls `__os_...`, the socket builtins, `__poll`,
`__fcntl_set_nonblock`, `__target_os`, `__target_cpu` and
`__socket_inet`), the builtins of threads, atomic memory, the parallel
loop and the close of channels (`__atomic_load` ... `__fence`,
`__thread_spawn`, `__thread_wait`, `__thread_wake`, `__thread_yield`,
`__cpu_count`, `__par_for`, `__par_workers`, `__par_set_workers`,
`__chan_close`, `__chan_can_recv`, `__chan_wait_recv`, `__chan_free`,
`__sched_set_workers`, `__io_wait`), the square root `__fsqrt` and the vector kernels
`__vec_...`, array elements, struct fields,
enums and `match`, `route` declarations, graphs and floats. That is
more than the compiler's own source and the assembler's source use. The
compiler writes no DFVM file after any error.

The compiler reports what it cannot translate: a call with another number
of arguments than the function has parameters (`wrong number of
arguments`), a builtin with a `__` name that has no DFVM form (`unknown
builtin function`; among them `__sched_wake`, `__prefetch`, the
`__region_` and `__slab_` builtins and the float memory builtins of the
C bootstrap) and a name that is neither a variable nor a function
(`undefined variable or function`).

A call of a function that neither the file nor an import defines is an
error (`unknown function`), unless `extern fn NAME(...)` declares it. Such
a call is written as `call @NAME N`, so that a program can be compiled file
by file: in an object file the assembler leaves it to the linker (see
"Object files"), and everywhere else it reports `unknown function`.
The other file must come from DFVM assembly too: the functions of a C
library have other names and take their arguments another way, so a
program cannot call them. Bytecode has no such call, and `--dfvm` reports
`undefined function`.

The compiler knows the type of every expression (`SYNTAX.md`, "Types")
and chooses the instruction by it:

- Whole numbers of every width are 64 bits in their slots. A value that
  goes into a narrower place and may be too large is cut on the way:
  `i64.and` for a type without a sign, `i64.shl` and `i64.shr` for one with
  it. A function that is used as a value cuts its narrow parameters itself,
  at its start, since its caller may not know them.
- With a `u64`, `/`, `%`, `>>`, `<`, `<=` are `i64.div_u`, `i64.rem_u`,
  `i64.shr_u`, `i64.lt_u` and `i64.le_u` (`a > b` is the `i64.eqz` of
  `a <= b`).
- `==` and `!=` of two strings call `str_eq`.
- `/` and `%` by anything but a number in the source test the divisor first
  and call `bounds_fail` with the kind 3 when it is 0 (`--no-div-check`
  leaves that out; the runtime is compiled so).
- `println` is `println_i64`, `println_str`, or `print_num` for a float or
  a `u64`.
- Floats have `fadd`, `fsub`, `fmul`, `fdiv`, and `flt`, `fle`, `fgt`,
  `fge` and `feq` for the comparisons.

Two variables of one function may have the same name in blocks of their
own. They share a slot when they hold the same kind of value; otherwise
the second is called `NAME.v1`, and so on.

A float literal is `push_i64` with the bits of the nearest double, which
the compiler finds itself (or of the nearest f32, see below).

A float has one of two types. An `f64` is a double. An `f32` is the
double of a float of 4 bytes: after every `fadd`, `fsub`, `fmul` and
`fdiv` of the type `f32` the compiler writes `call_builtin f32_round 1`,
so the bits are those of 32-bit arithmetic (no fused multiply-add). An
operation is `f64` when one side is an `f64`, else `f32` when one side
is an `f32`; a float literal on the other side of an `f32`, or where an
`f32` goes, is pushed as the f32 nearest to the literal. A value that
goes into an `f32` place is rounded with `f32_round` unless it is an
`f32` already.

A whole number becomes a float (`i2f`, or `u2f` for a `u64`) next to a
float in `+`, `-`, `*`, `/` and comparisons, and where it goes into a place
that is a float: a variable, a field, an element, a global, a result, an
argument, what a coroutine yields and what goes into a channel. `i64(x)`
of a float is `f2i`, `u64(x)` is `f2u`. The first value of a global is a
number in the source or computed from such numbers, whose bits the compiler
computes.

A slice `[T]` is two words, the address of its first element and its
length. A local or a global of a slice type `NAME` has two slots or
globals, `NAME` and `NAME.8`; a slice parameter takes two parameter
slots, so a call passes two arguments for it; a function whose result is
a slice ends with `ret2` (the address in the first result, the length in
the second) and its caller takes the length with `push_ret2`. `s[i]`
loads or stores with the instruction of the element type (`i64.load8_s`,
`i64.load16_u`, `f32.load`, `bf16.store`, ...). Before that the compiler
checks the index with `i64.lt_u` against the length and a part `s[a..b]`
with two `i64.le_u`, and calls `bounds_fail` when a check fails; the
line it passes holds the kind of the message in its upper half (0 an
index, 1 the end of a range, 2 a range that starts behind its end, 3 a
division by zero, 4 a `make` without memory, 5 a contract). `make([T], n)` checks `n`
with `i64.le_u` against 2^48 divided by the size of an element (a
negative `n` is a large number without the sign, and `n` times the size
does not wrap around then), calls `alloc` (in a region `arena_take`) for
`n` times the size, or 1 byte for 0 elements, and checks with `i64.ge`
that the address is at least 4096 (`alloc` gives 0 or a negative number
when there is no memory); both call `bounds_fail` with the kind 4, `n`
and the size.
Values used twice live in hidden locals `__sl_i`, `__sl_p`, `__sl_n`,
`__sl_lo`, `__sl_hi`, `__sl_m`, `__sl_mp`, ..., with `.1`, `.2` behind the
name for slices inside slices. `--no-bounds-check` leaves the checks out.

`await c` outside of a coroutine is `coro_resume`. In a coroutine it is a
loop: it resumes `c`, and as long as `c`
has not finished it yields the value it got to its own resumer and
resumes `c` again; the value of the `await` is the result of `c`. The
loop keeps the coroutine and the value in two hidden locals (`__dfvm_w`,
`__dfvm_v`).

The file calls (`__os_read`, `__os_write`, `__os_open`, `__os_create`,
`__os_close`, `__os_unlink`, `__os_seek`, `__os_exit`, `__os_mprotect`),
the processes (`__os_fork`, `__os_exec`, `__os_wait`, `__os_dup2`),
the directories (`__os_mkdir`, `__os_rename`, `__os_rmdir`,
`__os_readdir`, `__os_create_new`, `__os_flock`), the socket builtins, `__poll` and `__fcntl_set_nonblock` are system calls
by name: the compiler writes `call_builtin` with the name of the call
and knows no number of any system (see "System calls by name"). A
program that uses them is the same assembly for macOS, Linux and
FreeBSD. An IPv4 socket address starts with `__socket_inet()`, which is
the one place where the layout differs between the systems. `__poll`
works on aarch64 Linux as well. Only `__syscall(nr, ...)` still ties a
program to one system; `examples/lang/modules/stdlib.al` uses it for its
time and process functions, with the numbers of macOS.

The compiler takes no `--target`, `--x86-64` or `--aarch64`: it reports
`the compiler writes the same DFVM assembly for every system and
processor; give this option to dfvm-as`.

A `route` declaration is a function with one parameter:

```
route Classify {
    p if p < 10 => low,
    p if p == 80 => web,
    _ => other
}
```

`Classify(x)` calls the handler of the first arm whose condition holds,
with x as its argument, and returns what the handler returns; without
such an arm it returns 0. The parameter has the name the first arm gives
it, and an arm that uses another name gets a local of that name. The
condition is an expression like any other. A handler that is not a
function of the program is an error.

A `graph` block is a function, and `lib/graph.al` runs it (`SYNTAX.md`,
"Graphs"). The function of the graph `main` is `main.graph`: it describes
the edges and nodes of the graph to the library, which makes the channels
and the coroutines when the whole description is there. For

```
graph main {
    let k: i64 = 3
    work = chan<i64>(8)
    numbers(10) |> work |> double |> map(|x| x + k) |> size |> sink("stdout")
}
```

it does, in the words of alang,

```
let k: i64 = 3
let graph.e0: i64 = graph_edge("work", "i64", 8)     // name, type, size
let graph.e1: i64 = graph_edge("", "i64", 8)         // between double and map
...
let graph.n0: i64 = graph_node("numbers", "", 1)     // name, host, copies
graph_out(graph.n0, graph.e0)                        // graph_in for an edge it reads
graph_made(graph.n0, || __coro_create(numbers, graph_writes(graph.e0), 10))
...
```

The closure of a node makes the coroutine of one copy of it; the library
calls it once for each copy, on the host where the copy runs.
`graph_reads(e)` and `graph_writes(e)` give the channel of an edge for
that copy. What the closure makes depends on what the node is:

| Node | The closure gives |
|---|---|
| a coroutine | `__coro_create(NAME, the channels it reads, those it writes, its arguments)` |
| a function that gives a value | `graph_part(3, graph.nI, NAME, 0)`: it is `map(NAME)` |
| a function that gives none | `__coro_create(graph_each, the channel, NAME)` |
| `source(PLACE)`, `sink(PLACE)` | `graph_io(1, graph.nI, PLACE)`, and 2 for a sink |
| `map(F)`, `filter(F)`, `reduce(F, FIRST)`, `broadcast`, `merge`, `concat`, `split(F)`, `route(F)` | `graph_part(KIND, graph.nI, F, FIRST)`, with the kinds 3 to 10 in this order and 0 for what a part does not have; `FIRST` is one word, the bits of a float |
| a route `R` of the program | `__coro_create(R.node, ...)` with one edge to write and `R.arms` with one for each arm: a coroutine that the compiler writes for the route, a loop over the edge it reads with the arms as a chain of `if` |
| a graph `G` with parameters | no closure: `graph_enter("G", host, copy)`, the call `G.graph(the numbers of its edges, its arguments)` and `graph_leave()` for every copy |

`graph_part` and `graph_io` find the channels of the node themselves and
give the coroutine of the part. A closure that a part gets is checked like
any closure; a parameter without a type has the type of its edge.

The `main` of a program with a graph is `graph_begin("main", argc, argv)`,
`main.graph()` and `graph_run()`, whose result is the status of the
program. Such a program cannot define `main` itself. The files and sockets
of `source` and `sink` are the system calls by name (`os_open`,
`os_create`, `os_read`, `os_write`) and the socket builtins, so the same
assembly runs on every system.

An enum value is words, as a struct is: the number of the variant, then
the words of the value of the variant that holds one, and 0 for the words
that the largest value of a variant takes and this one does not. An enum
whose variants hold no value is one word. No memory is taken.
`match` keeps the value in hidden locals (`__dfvm_m0`, `__dfvm_m0.8`, ...,
and `__dfvm_m1` and so on for a match inside a match) and compares it case
by case: the number of the variant in the first word, the value itself for
numbers (`i64.eq`), or the text for strings (`str_eq`). It copies the words
behind the first into the locals of the name that a case gives in
parentheses. The code of the case `_` follows without a comparison. Every
value has a case (the compiler checks it).

An element `a[i]` of an `a` that is an `i64` is the 8 bytes at `a + i * 8`,
read with `i64.load` and written with `i64.store`. `p[i]` of a `p: *T` steps
by the size of a `T`.

A struct is one word of 8 bytes for each field, a slice two (the address
and the length), and a struct in a struct its words. In memory the words
lie one after the other; on the stack the last word is on top.

- A local, a parameter and a global of such a type takes a slot for every
  word. The first has the name and the others the name, a dot and the
  offset in bytes: `let r: Rect` with two points of two numbers each
  declares `r`, `r.8`, `r.16` and `r.24`, and `r.br.y` is the slot `r.24`.
- A copy pushes all words and stores them, from the last to the first, so
  `mut p = Point { x: p.y, y: p.x }` exchanges the two. A struct value that
  is stored at once into a variable or memory goes there field by field
  when it does not read it.
- An argument is its words, and the count of a `call` is the count of the
  words.
- A result of 2 words returns with `ret2`, one of 3 to 8 with `retn N`. A
  larger one returns as the address of a piece of the heap with the words;
  the caller takes them out and gives the piece back.
- A value behind an address (`*p`, `p.x`, `s[i]`) is read and written with
  the loads and stores of its type. The address goes through a hidden
  local, `__pl`, when there is more than one word.
- A channel has one word for a value. A struct or a slice travels as the
  address of a piece of the heap with its words (`heap_alloc`), which
  `chan_send`, `chan_send_b` and `yield` pass on. The receiver takes the
  words out and gives the piece back (`heap_free`), and so does the sender
  when `chan_send` finds no room. The local for the address is `__bx`.

Where the language leaves a choice, the DFVM output does this:

- `a && b` and `a || b` keep the value of `a` in a hidden local
  (`__dfvm_sc`) and branch around the code of `b` when it decides. In a
  `kernel fn` they are `i64.and` and `i64.or`: both sides are computed.
- `>>` keeps the sign (`i64.shr`).
- `!x` of a bool is `i64.eqz`. `!x` of an integer, the bitwise not, has
  no instruction of its own and is written as `push_i64 -1`, `i64.xor`.
  The parser decides which of the two it is. `true` and `false` are
  `push_i64 1` and `push_i64 0`.
- `for i in a..b` counts while `i < b`; `continue` goes to the step that
  adds 1.
- A function that never assigns its result variable and whose last
  statement is a call or another expression returns the value of that
  statement. So `fn f() (r: i64) { g() }` returns what `g` returns. An `if`
  or a `match` there, behind `let x =`, `mut x =` and `return` becomes a
  statement whose branches store into the variable or return.
- `__mem_store` and `__byte_store` have the stored value as their value.

The compiler and the assembler make their own system calls by name
(`__os_read`, `__os_write`, `__os_open`, `__os_create`, `__os_close`,
`__os_unlink`, `__os_exit`, `__os_mprotect`, `__os_alloc`, which is the
builtin `os_alloc` there). This is how
one source of each serves macOS, Linux and FreeBSD: their DFVM assembly
is the same everywhere, and the assembler that turns it into a program
decides with `--target` which system that program runs on. An assembler
writes for the system and the processor it was built for unless it is
told otherwise (`__target_os()`, `__target_cpu()`).

### Closures

A closure is a nested function `@__cl_N` with a `br` around it. Its
value depends on whether it uses variables of the function around it.

A closure that uses none is a plain function value, `push_fn @__cl_N`,
and so is a function named as a value (`push_fn_name`).

A closure that uses some gets a copy of each when it is made (SYNTAX.md,
"Closures"). The copies lie in a record:

| Offset | Content |
|---|---|
| 0 | the address of the code of `@__cl_N` |
| 8, 16, ... | the copies, one word for each variable taken over, all words of a slice or a struct |

The value of such a closure is the address of its record with a minus
sign. Addresses and code offsets are positive, so the sign tells the two
kinds of function value apart. `@__cl_N` has one more parameter after its
own, `__dfvm_env`, which gets the address of the record. In its body a
variable that was taken over is read from the record (`push_local
__dfvm_env`, `push_i64 OFFSET`, `i64.add`, `i64.load`) and written there;
the local slot of the same name only carries a value on its way into the
record.

```
;; fn make_counter() (r: i64) { let count: i64 = 0
;;     mut r = |x: i64| (r: i64) { mut count = count + x  mut r = count } }
.func @__cl_0
    param x: i64
    param __dfvm_env: i64
    ret r: i64
    local count: i64
    push_local __dfvm_env
    push_i64 8
    i64.add
    i64.load            ;; count
    push_local x
    i64.add
    pop_local count
    push_local __dfvm_env
    push_i64 8
    i64.add
    push_local count
    i64.store           ;; count = ...
    ...
.endfunc
```

Where the closure is made, the compiler writes: room for the record, the
code address (`push_fn @__cl_N`) into its first word, the value of each
variable into the next words, and the record's address with a minus sign
as the value (`push_i64 0`, `push_local __dfvm_cl`, `i64.sub`). The
room comes from the builtin `alloc_record` (`push_i64 SIZE`,
`call_builtin alloc_record 1`), which cuts records from pieces of 65,536
bytes from `os_alloc` under a lock, so threads may make closures at once. A
record is never given back.

A call of a function value, `v(a, b)` with a variable `v` or
`__call_fn(f, a, b)`, serves both kinds. The value goes into a hidden
local, `__dfvm_f0` (`__dfvm_f1` for a call among the arguments of
another, and so on):

```
    push_local v
    pop_local __dfvm_f0
    push_local __dfvm_f0
    push_i64 0
    i64.lt
    br_ifz L1
    push_i64 0              ;; a record: its first word is the code
    push_local __dfvm_f0
    i64.sub
    i64.load
    br L2
L1:
    push_local __dfvm_f0    ;; a plain function value is the code
L2:
    push_local a
    push_local b
    push_local __dfvm_f0
    push_i64 0
    i64.lt
    br_ifz L3
    push_i64 0              ;; a record: its address is one more argument
    push_local __dfvm_f0
    i64.sub
    call_ptr 4
    br L4
L3:
    call_ptr 3
L4:
```

The value of a closure with a record is not an address of code: it
cannot be given to `coro_create` or to the scheduler builtins, and a
`call_ptr` that the program writes itself must do what the lines above
do. `__call_fn` does it, and `lib/graph.al` calls the closures of a graph
and of its parts with that.

## Self-hosting

The compiler (`selfhost/parser.al`) and the assembler
(`selfhost/dfvm_as.al`) build themselves, with no other tool:

```sh
parser  selfhost/parser.al  parser.dfasm
parser  selfhost/dfvm_as.al dfvm_as.dfasm
dfvm-as parser.dfasm  parser2  --exec
dfvm-as dfvm_as.dfasm dfvm-as2 --exec
```

`parser2` and `dfvm-as2` are the next generation of the two programs.

The first generation comes from the seed: the compiler and the
assembler of an earlier commit, the one at the tag that `selfhost/SEED`
names, compile and assemble both sources (`selfhost/seed.sh`; `ensure_l1`
and `ensure_a1` in `selfhost/tests/common.sh`). The seed of a commit is
built by that commit's own fixed point from its own seed, back to the
tag `c-bootstrap`, the last commit with the bootstrap compiler in C
(`bootstrap/`), where a C compiler and the system linker build the first
compiler and assembler (macOS on arm64). `seed.sh` builds a seed once
and keeps it in `~/.cache/alang/seed` (`ALANG_SEED_DIR`), in a folder
for the tag and the system (`c-bootstrap/Darwin-arm64`);
`seed.sh --target=linux --x86-64` writes the seed for another system
there, to be copied to that system. The two sources use only what the
seed's compiler knows; to use something newer in them, tag a commit
whose compiler knows it and name that tag in `selfhost/SEED`.

A compiler and an assembler for another system need no seed there:
`dfvm-as parser.dfasm parser --exec --target=freebsd --x86-64` and the
same for `dfvm_as.dfasm`, on any machine, give the two programs for
FreeBSD.

`selfhost/tests/run_fixed_point.sh` checks this on macOS/arm64 and
Linux/x86-64, and on FreeBSD when it is given a compiler and an
assembler to start from (`ALANG_COMPILER`, `DFVM_AS`) or a seed. The
compiler and the assembler that the seed built make generation 1,
generation 1 makes generation 2 and generation 2 makes generation 3.
The script requires that

1. the assembly text and the executable files of the compiler and of the
   assembler are byte-identical in the three generations,
2. built through object files and the system linker instead
   (`--object`), the two programs write the same assembly text and the
   same files,
3. the compiler run from memory (`dfvm-as parser.dfasm --run`) writes the
   same assembly text, and
4. on macOS `codesign --verify --strict` accepts the executable files.

It also prints sizes and times. On Linux x86-64 the compiler is an
executable file of 160,659 bytes and the assembler one of 110,557 bytes;
the compiler that generated machine code itself was 1,520,848 bytes.

## Limits

Assembler: 262,144 names in total, 65,536 globals, 65,536 slots in a
function, 255 arguments in a call, 6 arguments in a system call,
functions nested 60 deep. The interpreter in `parser.al` is narrower: 512
slots in a function and 1 MiB for a bytecode file. Object files: 1,048,576
relocations (two for every function on aarch64, one on x86-64, and one for
every call to another file), and a conditional branch on aarch64 reaches
1 MiB.

Compiler, for DFVM output: 65,536 functions, 65,536 calls in a bytecode
file (`--dfvm`; the text has no such limit), 1 MiB of string constants,
and 1,024 `break` or `continue` statements waiting in nested loops.
