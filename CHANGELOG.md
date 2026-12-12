# Changelog

All notable changes to alang are documented here. The format is based on
[Keep a Changelog](https://keepachangelog.com/), and this project adheres to
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- Language reference and tutorial (`docs/design/14-language-reference.md`)
- Error handling: `?` operator for Result enum error propagation
- DFVM string builtins: `__str_fmt_int`, `__str_cat`, `__str_cmp`, `__str_len`, `__str_eq`, `__str_at`
- Optimizer: inter-block constant propagation pass
- Optimizer: algebraic simplification pass (x+0, x*1, x-x, etc.)
- Standard library: 16 utility functions (string, math, array, I/O)
- Runtime helpers: non-variadic wrappers for string builtins
- Community files: README, CONTRIBUTING, LICENSE, CHANGELOG
- Self-hosting compiler: `--exec` on macOS writes a signed arm64 Mach-O executable directly (no `ld`, SDK or C library); SHA-256 and the ad-hoc code signature are implemented in alang
- Self-hosting compiler: `--target=macos` for cross-compiling from a Linux-hosted compiler
- `selfhost/tests/run_fixed_point.sh`: linker-free self-hosting fixed point check
- Self-hosting compiler: `--emit-dfvm-asm` writes a program as DFVM assembly text (`dfvm/ASSEMBLY.md`)
- DFVM assembler `selfhost/dfvm_as.al`, written in alang: turns DFVM assembly into bytecode identical to the compiler's own `--dfvm` output
- DFVM assembler: `--object` writes machine code in object files for the system linker: Mach-O for macOS (aarch64), ELF for Linux (aarch64, x86-64). Calls between object files are left to the linker. Coroutines, channels and the builtins other than printing are not in object files yet
- `run_dfvm_tests.sh` links and runs every program it can as native code and compares the output with the interpreter's
- DFVM: instructions for memory and system calls: `i64.load`, `i64.load8_u`, `i64.store`, `i64.store8` (bytecode `LOAD_PTR` 0x46, `STORE_PTR` 0x47) and `syscall N` (`SYSCALL_RAW` 0x63). They run in object files; the interpreter in `parser.al` reports them
- DFVM output of the self-hosting compiler: `for`, `break`, `continue`, `&&`, `||`, `__mem_load`, `__mem_store`, `__byte_load`, `__byte_store`, `__syscall`, and the result of a function whose last statement is an expression
- DFVM assembler: `str_eq` in object files
- The compiler and the DFVM assembler build themselves through DFVM assembly, object files and the system linker; `selfhost/tests/run_dfvm_fixed_point.sh` checks the fixed point on macOS/arm64 and Linux/x86-64
- DFVM assembler: `--run` is a just-in-time virtual machine. `dfvm-as INPUT --run [ARGUMENT...]` translates the program to machine code in memory and runs it at once, with no file and no linker; the memory is writable first and executable afterwards, never both. The compiler itself runs this way (`dfvm-as parser.dfasm --run ...`), and `run_dfvm_fixed_point.sh` checks that it then writes the same compiler
- `run_dfvm_tests.sh` also runs every program that runs from an object file from memory with `--run`
- DFVM: builtin 31 `alloc` (memory from the kernel, machine code only); DFVM output of the compiler writes `__malloc` as `alloc` and `__print_str` / `__print_str_ln` as `print_str` / `println_str`
- DFVM assembler: the string builtins `str_len`, `str_at`, `str_cmp`, `str_cat` and `str_fmt_int` in machine code (object files and `--run`). They are written in alang (`selfhost/dfvm_rt.al`); the assembler carries their DFVM assembly and adds it to a program that calls one (`selfhost/dfvm_rt_embed.sh` keeps the two in step)
- DFVM assembler: the channel builtins `chan_create`, `chan_send` and `chan_recv` in machine code, written in alang as well (`selfhost/dfvm_rt.al`)
- DFVM output of the self-hosting compiler: array elements (`a[i]`, `mut a[i] = v`), struct fields of locals (`p.x`, `mut r.br.y = v`) and struct literals; a local of a struct type gets one slot for every 8 bytes of the struct
- DFVM output of the self-hosting compiler: enum values and `match`
- DFVM assembler: coroutines in machine code (object files and `--run`): `yield`, `coro_ret`, `coro_create`, `coro_resume`, `coro_done`, the scheduler (`sched_create`, `sched_spawn`, `sched_run`) and the channel builtins that wait (`chan_send_b`, `chan_recv_b`). A coroutine runs on a stack of its own; the switch between two stacks is machine code of the assembler and the rest is written in alang (`selfhost/dfvm_rt.al`), with the two new builtins 32 `coro_self` and 33 `coro_switch` (machine code only, `__coro_self()` and `__coro_switch(c)` in alang)
- DFVM assembly: `push_fn_name @NAME`, a function named as a value. It is the name as a string in bytecode and the address of the function in machine code; the compiler writes it for the function of `__coro_create`
- DFVM output of the self-hosting compiler: `await`; `__yield_to` and `__coro_port` (builtins 34 `yield_to` and 35 `coro_port`, written in alang); `__alloca` (builtin 36 `alloca`); the socket builtins, `__poll` and `__fcntl_nonblock` as system calls with the numbers of the target. The three builtins work in machine code only
- DFVM output of the self-hosting compiler: `route` declarations (a function that calls the handler of the first arm whose condition holds) and graphs (the `main` function: file and TCP sources and sinks, functions, closures and coroutines as stages, `map`, `filter` and `reduce`)
- DFVM assembler: the float builtins in machine code (`fadd`, `fsub`, `fmul`, `fdiv`, `f2i`, `i2f` as processor instructions; `make_f64` and `fprint` written in alang). DFVM output of the self-hosting compiler: `+ - * /` and `< > <= >=` on floats
- Test scripts: `ALANG_LINK=dfvm` makes `run_tests.sh` and `run_examples.sh` build their programs through DFVM assembly, the DFVM assembler and the linker; `ALANG_COMPILER` names the compiler to test in all test scripts
- DFVM machine code for macOS: a failed system call has a negative result (the error number with a minus sign), as on Linux. macOS reports the error with the carry flag, which the code now reads; before, a graph whose source file did not exist read from descriptor 2 without end
- DFVM assembler: `--exec` writes a whole program with no linker: an ELF executable for Linux (aarch64, x86-64) or a signed Mach-O executable for macOS (arm64), for a program in one file. `run_dfvm_tests.sh` runs every native program this way too, `run_dfvm_fixed_point.sh` builds the compiler and the assembler this way, and `ALANG_LINK=dfvm DFVM_LINK=exec` makes `run_tests.sh` and `run_examples.sh` use it instead of the linker
- DFVM output of the self-hosting compiler: a local without a struct type that starts with a struct literal (`let p = Point { x: 1, y: 2 }`) takes the slots of the fields the literal sets, as in the direct code generator

### Fixed
- fibonacci.al and primes.al link errors (missing string builtins)
- Runtime string builtins now use non-variadic wrappers to avoid macOS ARM64 ABI issues
- Self-hosting compiler: a chain that mixes operators of one precedence level (`a - b + c`, `a / b * c`, `a << 2 | 1`) lost everything after the first change of operator
- DFVM: a call to a function defined later in the file went to the first function; every closure had the name of the last one in the function table
- DFVM: `--dfvm` and `--run-dfvm` now work in a compiler built by itself, not only in one built by the C bootstrap
- DFVM output: a block of about 1,900 statements or more overflowed the stack of the compiler
- DFVM output: more than 512 functions or 1 MiB of bytecode wrote past the tables (the function table now holds 65,536 and is checked, the bytecode buffer grows)
- DFVM output: no `.dfasm` or `.dfvm` file is written after a compile error

### Changed
- Enhanced constant folding to handle immediate operands
- Enhanced constant branch elimination for immediate conditions
- Updated test scripts to link runtime_lib.o
- Self-hosting compiler: `--exec` output is created as a new file with mode 0755 (no `chmod` needed)
- Self-hosting compiler: the bootstrap-built compiler object no longer references libc `printf`
- Self-host test scripts build test programs with `--exec` instead of `ld` (`ALANG_LINK=ld` selects the old path) and rebuild a stale L1
- DFVM assembly: the `param` lines must be the first lines of a function; the assembler reports one that comes later
- `run_dfvm_fixed_point.sh` runs each compiler once before timing it (the first start of a new program is slower on macOS)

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
