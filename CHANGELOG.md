# Changelog

All notable changes to alang are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/), and this project adheres to
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- `cpu_engine/fast`: `gemma4_fast --chat`, a chat in Gemma 4's turn format with a tokenizer written in alang (BPE with byte fallback from the model's `tokenizer.json`, the same ids as Hugging Face's `tokenizers`); the cache keeps the conversation, `/clear` starts over at once, answers are written as they come. `test_chat.sh` checks the tokenizer and the tokens of each turn against the `tokenizers` library
- `cpu_engine/fast/gemma4_fast.al`: Gemma 4 E2B / E4B on every core, built by the self-hosting compiler and `dfvm-as --exec` alone. It maps `model.safetensors` and computes with the bf16 weights where they lie; every matrix is cut into blocks that the workers take from a counter. Same steps and tokens as the first engine (`cpu_engine/alang_forward.al`); `test_mock.sh` compares it with a numpy reference on small mock files, `test_e2e.sh` runs the real models
- DFVM: builtin 74 `os_map_file(file, bytes)` maps a file for reading (`mmap`, `PROT_READ`, `MAP_PRIVATE`) and 75 `clock_ns()` gives nanoseconds of a clock that never goes back (the counter of the processor on aarch64, `clock_gettime` of `CLOCK_MONOTONIC` on x86-64); `__os_map_file` and `__clock_ns` in alang
- DFVM: vector kernels 115 `vec_matvec_bf16_f32(dst, w, x, rows, cols)` (a bf16 matrix times an f32 vector, every row as `vec_dot_bf16_f32`), 116 `vec_exp_f32`, 117 `vec_tanh_f32` and 118 `vec_gelu_tanh_f32` (dst, a, n): the same bits on NEON, SSE2 and AVX2, checked against `selfhost/tests/vec_reference.py`. A kernel can take 5 arguments (`x4`, `r8`)
- DFVM: threads and atomic memory, builtins 80 to 99 (machine code only; `dfvm/ASSEMBLY.md`, "Threads and atomic memory"): `atomic_load`, `atomic_store`, `atomic_add`, `atomic_cas`, `atomic_swap`, `fence`, `thread_spawn`, `thread_wait`, `thread_wake`, `thread_yield`, `cpu_count`. Threads come from the kernel with no C library on macOS (Mach `thread_create_running`), Linux (`clone`) and FreeBSD (`thr_new`); a thread that has finished waits to be reused
- DFVM: the parallel loop `par_for(n, f, ctx)` with `par_workers` and `par_set_workers`; `f` may be a closure
- DFVM: a scheduler can run its coroutines on several threads: `sched_set_workers(q, w)` (builtin 140; 0 means one per processor). Each worker has a queue and steals from the others; a coroutine that waits for a channel sleeps on the channel's waiting list. No limit of 64 coroutines any more
- Graphs: each block runs its source, its stages and its sink as coroutines on workers of their own, joined by channels that carry batches of 64 values (one value for a TCP source)
- DFVM: channels work across threads (a lock in every channel) and can be closed: `chan_close`, `chan_can_recv`, `chan_wait_recv` (a thread sleeps, a coroutine yields); `chan_send` gives -1 on a closed channel and `chan_recv_b` stops waiting at the close
- Language reference and tutorial (`docs/design/14-language-reference.md`)
- Error handling: `?` operator for Result enum error propagation
- DFVM string builtins: `__str_fmt_int`, `__str_cat`, `__str_cmp`, `__str_len`, `__str_eq`, `__str_at`
- Optimizer: inter-block constant propagation pass
- Optimizer: algebraic simplification pass (x+0, x*1, x-x, etc.)
- Standard library: 16 utility functions (string, math, array, I/O)
- Runtime helpers: non-variadic wrappers for string builtins
- Community files: README, CONTRIBUTING, LICENSE, CHANGELOG
- DFVM assembler: `--target=macos|linux|freebsd` with `--aarch64` or `--x86-64` writes object files and programs for another system than its own (the compiler had `--target` before; its output is the same for every system now)
- `selfhost/tests/run_fixed_point.sh`: linker-free self-hosting fixed point check. The bootstrap builds the compiler and the assembler once; three generations that each build the next through DFVM assembly and `dfvm-as --exec` must be the same bytes
- Self-hosting compiler: writes a program as DFVM assembly text (`dfvm/ASSEMBLY.md`)
- DFVM assembler `selfhost/dfvm_as.al`, written in alang: turns DFVM assembly into bytecode identical to the compiler's own `--dfvm` output
- DFVM assembler: `--object` writes machine code in object files for the system linker: Mach-O for macOS (aarch64), ELF for Linux (aarch64, x86-64). Calls between object files are left to the linker. Coroutines, channels and the builtins other than printing are not in object files yet
- `run_dfvm_tests.sh` links and runs every program it can as native code and compares the output with the interpreter's
- DFVM: instructions for memory and system calls: `i64.load`, `i64.load8_u`, `i64.store`, `i64.store8` (bytecode `LOAD_PTR` 0x46, `STORE_PTR` 0x47) and `syscall N` (`SYSCALL_RAW` 0x63). They run in object files; the interpreter in `parser.al` reports them
- DFVM output of the self-hosting compiler: `for`, `break`, `continue`, `&&`, `||`, `__mem_load`, `__mem_store`, `__byte_load`, `__byte_store`, `__syscall`, and the result of a function whose last statement is an expression
- DFVM assembler: `str_eq` in object files
- The compiler and the DFVM assembler build themselves through DFVM assembly, object files and the system linker; `selfhost/tests/run_fixed_point.sh` checks that this way gives the same files, on macOS/arm64 and Linux/x86-64
- DFVM assembler: `--run` is a just-in-time virtual machine. `dfvm-as INPUT --run [ARGUMENT...]` translates the program to machine code in memory and runs it at once, with no file and no linker; the memory is writable first and executable afterwards, never both. The compiler itself runs this way (`dfvm-as parser.dfasm --run ...`), and `run_dfvm_fixed_point.sh` checks that it then writes the same compiler
- `run_dfvm_tests.sh` also runs every program that runs from an object file from memory with `--run`
- DFVM: builtin 31 `alloc` (memory from the kernel, machine code only); DFVM output of the compiler writes `__malloc` as `alloc` and `__print_str` / `__print_str_ln` as `print_str` / `println_str`
- DFVM assembler: the string builtins `str_len`, `str_at`, `str_cmp`, `str_cat` and `str_fmt_int` in machine code (object files and `--run`). They are written in alang (`selfhost/dfvm_rt.al`); the assembler carries their DFVM assembly and adds it to a program that calls one (`selfhost/dfvm_rt_embed.sh` keeps the two in step)
- DFVM assembler: the channel builtins `chan_create`, `chan_send` and `chan_recv` in machine code, written in alang as well (`selfhost/dfvm_rt.al`)
- DFVM output of the self-hosting compiler: array elements (`a[i]`, `mut a[i] = v`), struct fields of locals (`p.x`, `mut r.br.y = v`) and struct literals; a local of a struct type gets one slot for every 8 bytes of the struct
- DFVM output of the self-hosting compiler: enum values and `match`
- DFVM assembler: coroutines in machine code (object files and `--run`): `yield`, `coro_ret`, `coro_create`, `coro_resume`, `coro_done`, the scheduler (`sched_create`, `sched_spawn`, `sched_run`) and the channel builtins that wait (`chan_send_b`, `chan_recv_b`). The rest is written in alang (`selfhost/dfvm_rt.al`), with the two new builtins 32 `coro_self` and 33 `coro_switch` (machine code only, `__coro_self()` and `__coro_switch(c)` in alang)
- DFVM assembly: `push_fn_name @NAME`, a function named as a value. It is the name as a string in bytecode and the address of the function in machine code; the compiler writes it for the function of `__coro_create`
- DFVM output of the self-hosting compiler: `await`; `__yield_to` and `__coro_port` (builtins 34 `yield_to` and 35 `coro_port`, written in alang); `__alloca` (builtin 36 `alloca`); the socket builtins, `__poll` and `__fcntl_set_nonblock` (system calls by name since builtins 50 to 72). The three builtins work in machine code only
- DFVM output of the self-hosting compiler: `route` declarations (a function that calls the handler of the first arm whose condition holds) and graphs (the `main` function: file and TCP sources and sinks, functions, closures and coroutines as stages, `map`, `filter` and `reduce`)
- DFVM assembler: the float builtins in machine code (`fadd`, `fsub`, `fmul`, `fdiv`, `f2i`, `i2f` as processor instructions; `make_f64` and `fprint` written in alang). DFVM output of the self-hosting compiler: `+ - * /` and `< > <= >=` on floats
- Test scripts: `ALANG_COMPILER` names the compiler and `DFVM_AS` the assembler to test in all test scripts; `ALANG_EXAMPLES_SKIP` names examples that `run_examples.sh` leaves out
- DFVM machine code for macOS: a failed system call has a negative result (the error number with a minus sign), as on Linux. macOS reports the error with the carry flag, which the code now reads; before, a graph whose source file did not exist read from descriptor 2 without end
- DFVM assembler: `--exec` writes a whole program with no linker: an ELF executable for Linux (aarch64, x86-64) or a signed Mach-O executable for macOS (arm64), for a program in one file. SHA-256 and the ad-hoc code signature are implemented in alang. The file is created with mode 0755 (no `chmod` needed). `run_dfvm_tests.sh` runs every native program this way too, and `run_fixed_point.sh` builds the compiler and the assembler this way
- DFVM output of the self-hosting compiler: a local without a struct type that starts with a struct literal (`let p = Point { x: 1, y: 2 }`) takes the slots of the fields the literal sets
- Self-hosting compiler: `loop BLOCK`, a loop that runs until a `break` (the C bootstrap and `SYNTAX.md` had it; `examples/while_break.al`). `loop` is a keyword now
- DFVM: builtins 37 to 49, which the C bootstrap had and the self-hosting path did not (`examples/test_memory.al`, `test_prefetch.al` and `gemma_inference.al` did not compile). 37 `release` gives memory from `alloc` back to the kernel and 38 `prefetch` is the processor's prefetch instruction; 39 to 46 are the region allocator (`region_create`, `region_alloc`, `region_reset`, `region_destroy`) and the slab allocator (`slab_create`, `slab_alloc`, `slab_free`, `slab_destroy`), written in alang (`selfhost/dfvm_rt.al`) with the layout of `bootstrap/runtime.c`; 47 `mem_load_f32`, 48 `mem_store_f32` and 49 `mem_load_bf16` read and write floats of 4 and 2 bytes with the processor's conversions. In alang each is its name with `__` in front; the compiler checks the argument counts. They work in machine code only (aarch64 and x86-64, files and `--run`)
- The runtime text in `dfvm_as.al` has a third part for the allocators: a program gets the string and channel functions, the coroutine functions and the allocator functions only when it uses them
- Self-hosting compiler: whole numbers and floats are converted where the C bootstrap converts them. A value assigned to a variable of the other kind (`mut v = e`, a `let` with a type, the result variable of a function), the whole-number side of `+`, `-`, `*`, `/` next to a float and a whole number given to `__mem_store_f32` are converted; a float becomes a whole number by dropping the fraction. Before, the compiler converted nothing and took the bits of a whole number for a float (`mut nf = n` in `examples/gemma_inference.al`). The result variable of a function, a call of a function with a float result, a global declared `f64` or `f32`, the negative of a float and the type `f32` are floats for the compiler now. The whole-number side of a comparison with a float and a value assigned to a float global are converted as well. `dfvm/ASSEMBLY.md` has the rules
- DFVM: system calls by name, builtins 50 to 72 (machine code only). `os_read`, `os_write`, `os_open` (path and access 0, 1 or 2), `os_create` (path and mode), `os_close`, `os_unlink`, `os_exit`, `os_mprotect`, `os_seek`, the socket calls `socket_create` to `socket_getsockopt`, `os_poll` and `os_set_nonblock` name the call, and the assembler writes the number, the arguments and the flags of its target from one table (`selfhost/dfvm_as.al`, part "The systems"). `socket_inet`, `target_os` and `target_cpu` give the start of an IPv4 socket address, the system and the processor the program was assembled for. 73 to 79 are kept for more calls. In alang: `__os_read`, ..., `__socket_create`, ..., `__poll`, `__fcntl_set_nonblock`, `__socket_inet()`, `__target_os()`, `__target_cpu()`, and `__os_alloc` for the builtin `alloc`; the compiler knows them by their whole names and checks their arguments. `dfvm/ASSEMBLY.md` has the table of every system
- DFVM assembler: FreeBSD on aarch64 and x86-64 (`--target=freebsd`, for `--object` and `--exec`). A file for FreeBSD has 9 as its OS/ABI byte and the note `FreeBSD` (ABI tag 1400097, FreeBSD 14.0) that the kernel looks for: a program has it behind a fourth program header, an object file as the section `.note.tag`. The entry code takes the address of the argument count from `x0` or `rdi`, where FreeBSD passes it. On FreeBSD 15.1 (aarch64 and x86-64, under QEMU) the compiler and the assembler build themselves to the fixed point, and the files are the bytes that `dfvm-as --target=freebsd` writes on Linux
- `run_tests.sh`: 19 tests of the system calls by name (files, a TCP connection on this machine, `__target_os`, arguments, the compiler's refusal of `--target`); `run_dfvm_tests.sh`: the marks of a file for FreeBSD and the argument count of a system call by name. The test scripts run on FreeBSD as well
- `selfhost/tests/run_gemma_check.sh` builds `examples/gemma_inference.al`, runs it on the mock weights and compares the output with `examples/gemma_reference.py`, the same arithmetic in Python: with the new third argument `trace` the program prints, for every forward pass, the tokens and a checksum of all logits
- DFVM: vector kernels, builtins 100 to 114 (machine code only). 100 `fsqrt` is the square root of a float. The others are loops over floats of 4 bytes in memory, each given an address and a count of elements, that the DFVM assembler writes with NEON instructions for aarch64 and with SSE2 and AVX2 instructions for x86-64: `vec_dot_f32`, `vec_dot_bf16_f32` (bf16 weights times floats), `vec_sum_f32`, `vec_sumsq_f32`, `vec_max_f32`, `vec_argmax_f32`, `vec_add_f32`, `vec_sub_f32`, `vec_mul_f32`, `vec_scale_f32`, `vec_axpy_f32`, `vec_sqrt_f32`, `vec_bf16_to_f32` and `vec_fill_f32`. In alang each is its name with `__` in front; the compiler checks the argument counts, takes the sums, the maximum and the square root for floats and converts a whole number given as the float argument. The order of summation is part of the definition (32 partial sums, folded in halves, the rest one by one, no fused multiply-add), so every processor gives the same bits. `dfvm/ASSEMBLY.md`, "Vector kernels", has the table and the rules. The numbers 80 to 99 are kept for threads
- DFVM assembler: `--simd=auto|sse2|avx2` chooses the instructions of the vector kernels for x86-64. With `auto`, the default, a program holds SSE2 and AVX2 code and picks one by the processor it runs on (`CPUID` and `XGETBV`, asked once). A program that calls no kernel is the same file as before
- `selfhost/dfvm_vk_a64.s` and `selfhost/dfvm_vk_x64.s` hold the kernels as assembly for GNU `as`; `selfhost/dfvm_vk_embed.sh` writes their bytes into `dfvm_as.al` (`--check` compares), so building the assembler needs no other assembler
- `selfhost/tests/run_vec_tests.sh` compares 23,940 results of the kernels bit for bit with `selfhost/tests/vec_reference.py`, for programs built with `--exec`, `--object` and `--run` and, on x86-64, with every `--simd`; `VEC_QEMU=1` adds aarch64 Linux and an x86-64 processor without AVX under QEMU. `run_tests.sh` has 10 tests of the compiler's part
- `examples/gemma_inference_vec.al`: `gemma_inference.al` with its inner loops replaced by vector kernels. `examples/gemma_reference.py --kernels` is its reference, and `run_gemma_check.sh` compares the two bit for bit as well
- `selfhost/tests/run_vec_bench.sh` measures a matrix of bf16 weights times a vector with the loop of `gemma_inference.al` and with `__vec_dot_bf16_f32`

### Fixed
- fibonacci.al and primes.al link errors (missing string builtins)
- Examples that never worked on the self-hosting path: `demo_stdlib.al` (no import, memory builtins with the wrong arguments), `tcp_echo_server.al` (rewritten with the socket builtins; it runs on macOS and Linux), `file_pipeline_test.al` (the C library calls are a graph with a file source and a file sink now)
- Self-hosting compiler: a closure that uses a variable of the function around it is reported as that (`a closure cannot use a variable of the function around it: NAME`) instead of as an undefined name. Closures still see only their parameters and the globals
- `run_examples.sh` and `run_cross_compile.sh` build a library without `main` (`examples/stdlib.al`) with an empty `main` instead of counting it as a failure
- `examples/gemma_inference.al` computed nothing: every vector the program computes was written as 4-byte floats at a step of 2 bytes and read back as bf16, so each element read the lower half of its own mantissa; the key and value cache was written at a step of 8 bytes and read at a step of 2; and the iteration for the inverse square root gave an infinity for a head dimension of 16. The computed vectors are 4-byte floats at a step of 4 now (only the weights of the file are bf16), and the inverse square root comes from Newton's iteration for the square root. Every forward pass gives the logits of the Python reference bit for bit
- Both compilers: the initial value of a global is a constant expression (numbers, `true`, `false`, globals declared earlier, `-`, `!` and the operators with two operands). Before, only a single number was kept: `let X: i64 = -5` started as 0 in both compilers, and `let Y: i64 = 2 + 3` as 2 in the self-hosting compiler and 0 in the bootstrap. A value that is not a constant (a call, a string, a global declared later) is an error now: `the initial value of a global must be a constant: NAME`
- Bootstrap compiler, whole numbers and floats together: a comparison converts the whole number like `+ - * /` do (it compared the float with the bits of the whole number); an assignment to a global converts like an assignment to a local; a `let` without a type whose value is a float is a float (it was an integer, so the fraction was lost)
- Bootstrap compiler, x86-64: `==` on floats was false when the second operand was a constant or a value on the stack
- Bootstrap compiler, optimizer: a small function that returns a constant (`fn four() (r: i64) { mut r = 4 }`) lost its result when the optimizer put its body in place of the call; the caller read a register that nobody had set
- Bootstrap compiler, `print` and `println`: a string literal printed the address of the text; `println(42)` printed an empty line after the number and `print(42)` a line break; a whole number in a variable was cut to 32 bits; on aarch64 Linux a value in a variable was not passed where the C library reads it; on x86-64 a float was printed as a whole number. `bootstrap/tests/run_print_tests.sh` compares what `examples/test_print_output.al` prints
- Bootstrap compiler, `__mem_load_bf16`: the aarch64 code overwrote X9, which holds a variable of the program (the segmentation fault of the bootstrap-built `examples/gemma_inference.al`); the x86-64 code did not store a result that lives on the stack, so the value was lost in a function with many values
- Bootstrap compiler, x86-64, `__store_bf16`: the code used EAX as its scratch register, which holds the first value of the function; that value was lost, and a store through it (`fn put(p: i64, v: f64) { __store_bf16(p, v) }`) went to a wrong address
- Bootstrap compiler, aarch64: `>>` shifted zeros in instead of keeping the sign, so `(0 - 12) >> 1` was 9223372036854775802 there and -6 from the x86-64 code and from the self-hosting compiler. A compiler that the bootstrap built therefore gave a global with such an initial value another number than the compiler that built itself
- Bootstrap tests: `bootstrap/tests/run_examples_x86_64.sh` could not pass a single test. It gave the compiler `runtime_lib.o` as a third file, and the compiler takes its last file as the output, so every program was written over the runtime and then the runtime was deleted. The list now builds its own x86-64 runtime from `runtime.c` and leaves `runtime_lib.o` alone; `fibonacci.al` is expected to exit 0, as in the arm64 list
- Self-hosting compiler: a whole number other than 0 as the initial value of a float global is an error too (`the initial value of a float global must be 0`); it would be stored as its integer bits
- `run_cross_compile.sh` exits with status 1 when an example could not be built for a target (it always exited 0)
- Bootstrap compiler, bf16: `__store_bf16` writes the 2 bytes of the number at its address and `__mem_load_bf16` reads the 2 bytes at its address, in aarch64 and in x86-64 code, as the self-hosting compiler's load does. Before, the store wrote a 4-byte word with the bf16 in its upper half, the aarch64 load read the bytes at the address + 2 and the x86-64 load the bytes at the address, so a store followed by a load gave the number back on aarch64 and 0 on x86-64, and an array with a step of 2 bytes (a weight file) was read one place too far on aarch64
- Self-hosting tests: `run_tests.sh` and `run_dfvm_tests.sh` write their test files with `printf`. With `echo`, a run started as `sh run_tests.sh` on macOS (where `sh` treats `-n -e` as text and turns `\r\n` in a source into line ends) failed 12 tests that pass under `bash`
- Self-hosting compiler: closures can use the variables of the function around them (they were an error). A closure gets its own copy of each such variable when it is made, keeps the copy from call to call and changes only that; the function does not see it, as with a `move` closure in Rust. `examples/test_closure2.al`, a counter that a function returns, now builds and exits 82. Also new: a closure parameter may have a type (`|x: i64|`), the body may be a block with a result declaration (`|x: i64| (r: i64) { ... }`) or without, and a function value in a variable is called by the variable's name (`c(10)`), whether it is a closure with copies, one without or a function. A call of a variable that got a closure with a float result is a float. Not possible: a closure that uses the variable it is being stored in, or a struct variable (both are compile errors). See SYNTAX.md, "Closures", and dfvm/ASSEMBLY.md, "Closures"
- Self-hosting compiler: writing a closure took the float marks off the first variables of the function around it, as many as the closure has parameters, so `fn g(a: f64) (r: f64) { let f = |x| x  mut r = a + 1 }` added whole numbers
- `cpu_engine/syscall_test_v4.al`, `v5`, `v6`, `v6a`, `v6b`: the tests find their system by opening `/dev/null`, but the path they built was `/dev/nul`. The open failed everywhere, so on macOS the tests took Linux call numbers and ended at once with status 1 and no output, and as x86-64 Linux programs they took the aarch64 numbers and printed nothing. With the path corrected they run on macOS and on x86-64 Linux
- DFVM machine code for aarch64 Linux: `__poll` called `ppoll` with the arguments of `poll` (73 is `ppoll` there); it builds the time for `ppoll` on the stack now
- Self-hosting compiler: a builtin was known by a few letters of its name, so `__fclose` was taken for `__fcntl_set_nonblock`. The system calls by name are known by their whole names
- DFVM machine code for macOS: `alloc` and `release` gave the positive error number when the kernel refused, as the other system calls did before
- Runtime string builtins now use non-variadic wrappers to avoid macOS ARM64 ABI issues
- Self-hosting compiler: a chain that mixes operators of one precedence level (`a - b + c`, `a / b * c`, `a << 2 | 1`) lost everything after the first change of operator
- DFVM: a call to a function defined later in the file went to the first function; every closure had the name of the last one in the function table
- DFVM: `--dfvm` and `--run-dfvm` now work in a compiler built by itself, not only in one built by the C bootstrap
- DFVM output: a block of about 1,900 statements or more overflowed the stack of the compiler
- DFVM output: more than 512 functions or 1 MiB of bytecode wrote past the tables (the function table now holds 65,536 and is checked, the bytecode buffer grows)
- DFVM output: no `.dfasm` or `.dfvm` file is written after a compile error

### Changed
- DFVM: the threads of `par_for` look for the next part 20,000 times before they sleep, and the caller looks as long for the end of the parts; a sleeper is woken only when there is one. An empty `par_for` on 4 workers takes 3.6 µs instead of 41 µs (Linux x86-64)
- DFVM: the processor check of the x86-64 kernels keeps `r8`, the fifth argument of a kernel
- DFVM machine code: closure records come from the builtin `alloc_record` (under a lock) instead of two hidden globals; `println_str` writes a line with one `writev`; a Linux program ends with `exit_group`, so threads end with it
- Coroutines in machine code are stackless. A coroutine is a `.coro` in DFVM assembly (the compiler writes one for every `coro`); its slots and operand stack live in a frame on the heap across a `yield` (the size comes from 8 bytes before its code), and a resume is a plain call of its code with the frame in `x20` / `r12`. The 128 KiB stack per coroutine and the stack switch are gone. `chan_send_b` and `chan_recv_b` wait in the code of the coroutine and note why at +32 and +40 of the frame; in a function they do not wait. `yield_to` is machine code. New builtin 73 `chan_len`. A `.coro` is not called, and `alloca` is an error in one; `coro_create` of a function that is not a `.coro` gives 0. Frame layout: `dfvm/ASSEMBLY.md`, "Coroutines in machine code"
- Enhanced constant folding to handle immediate operands
- Enhanced constant branch elimination for immediate conditions
- Updated test scripts to link runtime_lib.o
- Self-hosting compiler: the bootstrap-built compiler object no longer references libc `printf`
- Self-host test scripts build test programs through DFVM assembly and `dfvm-as --exec` instead of `ld` (`ALANG_LINK=ld`: object file from `dfvm-as --object` and the system linker) and rebuild a stale L1
- DFVM assembly: the `param` lines must be the first lines of a function; the assembler reports one that comes later
- `run_fixed_point.sh` runs each program once before timing it (the first start of a new program is slower on macOS)
- Self-hosting compiler: DFVM assembly text is its output (`--emit-dfvm-asm` is still accepted and changes nothing; `--dfvm` writes bytecode, `--run-dfvm` interprets). `dfvm-as` makes the executable (`--exec`) or the object file (`--object`) from the text, so a build is two commands: `parser X.al X.dfasm`, then `dfvm-as X.dfasm X --exec`
- Self-hosting compiler: an option the compiler does not know and a missing output file are errors; with no arguments (as the init program of a Linux kernel) it compiles `/input.al` to `/output.dfasm`
- Self-hosting compiler: a call with the wrong number of arguments, a `__` builtin that the DFVM output does not know and a name that is neither a variable nor a function are compile errors. A function takes any number of parameters (the limit of 8 is gone)
- Self-hosting compiler: a call of a function that the file does not define is written as `call @NAME N`. In an object file the assembler leaves it to the linker, so a program can be compiled file by file (`dfvm-as --object` for each, then the system linker); for an executable, bytecode or `--run` it reports `unknown function: NAME`
- Bootstrap chain: the C bootstrap compiles `parser.al` and `dfvm_as.al`. It has no indirect call, so `dfvm_as.al` is compiled with a stand-in for `__call_fn` there and the bootstrap-built assembler cannot `--run`
- `run_cross_compile.sh` compiles every example once and assembles it for macOS aarch64, Linux aarch64, Linux x86-64, FreeBSD aarch64 and FreeBSD x86-64, as an object file and as an executable
- Self-hosting compiler: it writes no system call number. Its DFVM assembly is the same for every system and processor, and `--target`, `--x86-64` and `--aarch64` are errors that point to `dfvm-as`. The compiler, the assembler and their runtimes make their own system calls by name, so the `SC_` globals, `g_target_os` and the start values that a build for Linux gave them are gone; an assembler writes for the system and the processor it was built for unless told otherwise
- Bootstrap chain: the C bootstrap does not know the system calls by name, so the copies of `parser.al` and `dfvm_as.al` it compiles end with `selfhost/bootstrap_os.al`, where the names are functions with the numbers of macOS (`ensure_l1`, `ensure_a1` in `common.sh`)
- Examples: `gemma_inference.al`, `stdlib.al` (files and standard streams), `tcp_client.al` and `tcp_echo_server.al` make their system calls by name and run on every target; `run_gemma_check.sh` no longer rewrites the numbers for Linux. The time and process functions of `stdlib.al` still call `__syscall` with the numbers of macOS

### Removed
- Self-hosting compiler: the machine code generator for aarch64 and x86-64, its object file and executable writers (Mach-O, ELF) and its code signature. `--exec`, `--elf` and `--mach-o` report that `dfvm-as` does this now. `parser.al` went from 17,560 to 8,539 lines
- `selfhost/tests/run_dfvm_fixed_point.sh` (its checks are in `run_fixed_point.sh`), `ALANG_LINK=dfvm` and `DFVM_LINK=exec` (the only path now)
- FreeBSD programs from the machine code generator of the self-hosting compiler (the DFVM assembler writes them now, see Added). The bootstrap compiler is unchanged
- Calls of C library functions from a program built by the self-hosting compiler and linked with the C library (`examples/file_pipeline_test.al`), and `__sched_wake`, which has no DFVM form

## [0.1.0] - 2026-09

### Added
- Self-hosting compiler (`selfhost/parser.al`, ~12,000 lines)
- Bootstrap C compiler with flex/bison parser
- DFIR (Data Flow IR) with optimizer (DCE, const fold, inline, block merge)
- aarch64 and x86-64 native code generation
- Mach-O and ELF linkers
- Coroutines: stackful, yield/await, multi-port
- Data flow pipelines: graph syntax, map/filter/reduce
- Closures: native, DFVM, and graph pipeline support
- Channels: ring buffer, blocking, cooperative scheduler
- Enums and pattern matching with tuple variants
- Structs with field access
- Float (f64) support
- Array indexing and manipulation
- Module system: import, use, pub, mod, package
- Network socket builtins (TCP client/server)
- DFVM bytecode VM with 4 interpreters (C, Swift, WASM, Rust)
- 100+ example programs
- 310 tests (all passing)
- Self-hosting fixed point verified (aarch64 + x86-64)
- Direct syscalls (no libc): macOS, Linux, FreeBSD
- QEMU cross-architecture testing

### Known Limitations
- No garbage collection (malloc only, free is no-op)
- No generic types (only `stream<T>` syntax)
- No try/catch blocks (use `?` operator or manual checking)
- No traits/interfaces
- No debug info (DWARF)
- DFVM string ops limited to print/println (now fixed in unreleased)
