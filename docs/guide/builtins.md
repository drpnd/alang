# Builtins

A builtin is a service of the virtual machine. **A program does not call
the builtins `__NAME(...)` itself**: it uses the libraries that wrap them
and the names without `__` that the compiler has for some of them
([For programs](#for-programs)). The `__` forms are for the libraries of
`lib/` and for code that needs the machine itself; this chapter lists them
all, as a reference.

## For programs

| Need | Use |
|---|---|
| files, the standard streams, the end of the program | `lib/os.al`: `os_open(path)`, `os_create(path)`, `os_read(fd, buf)`, `os_write(fd, bytes)`, `os_write_str(fd, s)`, `os_read_file(path)`, `os_write_file(path, bytes)`, `os_close(fd)`, `os_seek_to`, `os_seek_end`, `os_size(fd)`, `os_remove(path)`, `os_stdout()`, `os_eprintln(s)`, `os_exit(status)`, `os_ok(n)` |
| strings | `format("n = {n:>6}")` and `buf_format(b, "...")` ([language](language.md#formatting)); `str_len(s)`, `str_cmp(a, b)`, `str_at(s, i)`, `str_cat(a, b)`, `str_of_int(n)`, `str_of_u64(n)`, `str_of_f64(x)`, `str_of_f32(x)`; `lib/str.al`: `str_eq` (a `bool`), `str_bytes(s)` (a `[u8]`), `str_from(bytes)`, `str_starts`, `str_ends`, `str_find`, `str_part`, `str_free` |
| floats | `sqrt(x)` |
| the bits of a whole number | `popcount(x)` (the bits that are 1), `clz(x)` and `ctz(x)` (the 0 bits above the highest and below the lowest 1 bit; 64 for 0): one instruction of the processor each, also in a `kernel fn` |
| memory that will be read soon | `prefetch(p)`: asks the processor to fetch the memory at the address `p` early (`s.ptr + i * 8` for `s[i]` of a `[u64]`); it changes nothing |
| clocks | `lib/time.al`: `time_clock_ns()`, `time_now_ns()`, `time_now_s()` |
| the system, random bytes, memory | `lib/sys.al`: `sys_os()` (an enum `SysMacos`, `SysLinux`, `SysFreebsd`, `SysWeb`), `sys_cpu()`, `sys_cpus()`, `sys_random(buf)` (a `bool`), `sys_random_u64()`, `sys_mem_peak()` |
| channels | `chan_new(size)`, `chan_send(c, v)` and `chan_recv(c)` (they wait in a coroutine), `chan_try_send`, `chan_try_recv` (never wait), `chan_close`, `chan_free`, `chan_len`; `for v in c`; `select { v <- a => ..., b <- x => ..., after(ms) => ..., _ => ... }` ([concurrency](concurrency.md#waiting-for-several-channels-select)) |
| coroutines and schedulers | `coro_new(f, args...)`, `coro_resume(c)`, `coro_done(c)`, `coro_self()`; `sched_new()`, `sched_spawn(q, c)`, `sched_workers(q, n)`, `sched_run(q)`; `io_wait_read(fd)`, `io_wait_write(fd)` in a coroutine, and with a limit `io_wait_read_for(fd, ms)`, `io_wait_write_for(fd, ms)`, `io_wait_read_until(fd, t)`, `io_wait_write_until(fd, t)` (0 when the time came first) |
| loops over all processors, atomic memory | `par_for(n, f, ctx)`, `par_workers()`, `par_set_workers(n)`; `atomic_load`, `atomic_store`, `atomic_add`, `atomic_swap`, `atomic_cas`, `fence` |
| networks, buffers, JSON, HTTP, processes | `lib/net.al`, `lib/buf.al`, `lib/json.al`, `lib/http.al`, `lib/proc.al` ([libraries](libraries.md)) |
| memory | `make(T)`, `make([T], n)`, `free`, slices and `region { }` ([language](language.md#memory)); `region_arena()`, the arena of the region block around it, for `Vec::new_in`, `Map::new_in` and `Set::new_in` ([libraries](libraries.md#lists-maps-and-sets)) |
| hashes of keys | `hash(x)`: a `u64` of a whole number, a `bool` or a string (`Hashable`), the same for equal values and in every run; `lib/map.al` hashes its keys with it |

The names of the strings, channels, coroutines and the rest are the
builtins of the table below under another name (`str_cat` is
`__str_cat`, `chan_send` is `__chan_send_b`, `io_wait_read(fd)` is
`__io_wait(fd, 1)`, `io_wait_read_for(fd, ms)` is
`__io_wait_until(fd, 1, __clock_ns() + ms * 1000000)`), and need no import: a channel's values have many
types, and a string that `str_cat` makes in a `region { }` comes from the
region, which a function of a library could not do. A function of the program with
one of these names comes first. Threads (`__thread_*`) stay inside the
runtime and the libraries: a scheduler with workers and `par_for` run on
threads of their own.

## All builtins

In alang each is `__NAME(...)`; the compiler knows them by their
whole names and checks the number of arguments. Every builtin gives one
whole number (0 when it has nothing to give) unless the table says it
gives a float. All system calls give a negative number when they fail: the
error number with a minus sign (`-2` no such file, `-13` no permission,
`-35` or `-11` try again for a non-blocking descriptor on macOS or Linux).

`dfvm/ASSEMBLY.md`, "Builtins", has the numbers and every detail; this
chapter is the list to read code of the libraries by. Almost all builtins work in machine
code only, not in the interpreter of `parser --run-dfvm`.

Contents: [For programs](#for-programs) · [Printing](#printing) · [Memory](#memory) · [Strings](#strings) ·
[Floats](#floats) · [Files and the system](#files-and-the-system) ·
[Sockets](#sockets) · [Time and the target](#time-and-the-target) ·
[Coroutines and channels](#coroutines-and-channels) ·
[Threads and atomic memory](#threads-and-atomic-memory) ·
[Vectors](#vectors) · [Not builtins](#not-builtins)

## Printing

| Call | |
|---|---|
| `print(x)`, `println(x)` | a whole number, a `bool` (`true` or `false`), a float, a `string`; `println` adds a line end |
| `__print_str(s)`, `__print_str_ln(s)` | the C string at address `s` (any `i64`) |
| `__fprint(x)` | the whole part of a float and a line end |

A float is written with the fewest digits that give the same float back:
`0.1`, `2.0`, `1e16`, `inf`, `NaN`. What is in an `i64` is printed as a
number, also when it is the address of a string: `__print_str_ln`, or a
variable of type `string`, prints the text. See
[language](language.md#strings-and-characters) and
[floats](language.md#floats) for printing numbers with a fraction. A line
is written with one system call, so lines of two threads never mix.

## Memory

| Call | Result |
|---|---|
| `__malloc(n)` | the address of `n` new bytes, all 0, at a multiple of 16: up to 32768 a piece of the heap, more whole pages from the kernel; 0 or less when there is none |
| `__release(p, n)` | gives back the `n` bytes at `p` that `__malloc(n)` gave; the same `n` (a joined string of `k` bytes is `__release(s, k + 1)`) |
| `__os_alloc(n)`, `__os_release(p, n)` | whole pages from the kernel (`mmap`, `munmap`), for `__os_mprotect`; `__os_release` also unmaps a file of `__os_map_file` |
| `make(T)`, `free(p)` | one `T`, all 0, from the heap, as a `*T`; gives it back ([language](language.md#addresses)) |
| `__heap_alloc(n)` | `n` new bytes from the heap, all 0, at a multiple of 16; 0 when there is none |
| `__heap_free(p, n)` | gives back the `n` bytes at `p` that `__heap_alloc(n)` gave; the same `n` |
| `__alloca(n)` | `n` bytes in the frame of the function, gone when it returns; call it as `let p: i64 = __alloca(n)` with nothing else on the stack. Every run of the call takes new bytes, so it stands before a loop, not in it |
| `__mem_load(p)`, `__mem_store(p, v)` | 8 bytes at `p` |
| `__byte_load(p, i)`, `__byte_store(p, i, v)` | the byte at `p + i` (0 to 255) |
| `__mem_load_f32(p)`, `__mem_store_f32(p, x)` | a float of 4 bytes at `p`, as a float of 8 |
| `__mem_load_bf16(p)` | a bf16 (the upper 2 bytes of an f32) at `p`, as a float |
| `__prefetch(p)` | asks the processor to fetch the memory at `p` early |
| `__region_create(n)` | a region of `n` bytes |
| `__region_alloc(g, n)` | `n` bytes (rounded up to 8) from region `g`, or 0 when it is full |
| `__region_reset(g)`, `__region_destroy(g)` | hand everything out again; give the memory back |
| `__slab_create(size, count, align)` | a pool of `count` objects of `size` bytes |
| `__slab_alloc(s)`, `__slab_free(s, p)`, `__slab_destroy(s)` | take an object (0 when all are taken), put one back, give the pool back |

`__malloc`, `make` and the strings share one heap, which keeps what is
freed for the next piece of about the same size and works in every
thread; only more than 32768 bytes is a system call. A piece has no
header: give it back with the size it was asked for. Regions and slabs
are not safe across threads. These regions of a fixed size are the
runtime's: the `region { }` block of the language grows as it needs,
gives everything back at its end, and the compiler checks that nothing
leaves it ([language](language.md#regions)). It uses `__arena_new()`,
`__arena_take(a, n)`, `__arena_free(a)` and `__arena_str(s, a)`, which
a program does not need to call.

<!-- check: run -->
```alang
fn main() (r: i64) {
    // a region: many small pieces, given back all at once
    let reg: i64 = __region_create(4096)
    let a: i64 = __region_alloc(reg, 10)
    let b: i64 = __region_alloc(reg, 10)
    println(b - a)                              // 10 rounded up
    println(__region_alloc(reg, 5000))          // 0: no room
    let e: i64 = __region_reset(reg)
    println(__region_alloc(reg, 8) == a)        // from the start again
    mut e = __region_destroy(reg)

    // a slab: objects of one size
    let slab: i64 = __slab_create(24, 3, 8)
    let x: i64 = __slab_alloc(slab)
    let y: i64 = __slab_alloc(slab)
    let z: i64 = __slab_alloc(slab)
    println(__slab_alloc(slab))                 // 0: all three taken
    mut e = __slab_free(slab, y)
    println(__slab_alloc(slab) == y)            // the one put back
    mut e = __slab_destroy(slab)
    mut r = 0
}
```

```output
16
0
true
0
true
```

## Strings

A string is the address of bytes that end with a zero byte.

| Call | Result |
|---|---|
| `__str_len(s)` | the bytes before the zero; 0 for the string 0 |
| `__str_eq(a, b)` | 1 when equal, else 0; `a == b` is the same for two `string`s |
| `__str_cmp(a, b)` | -1, 0 or 1 in byte order |
| `__str_at(s, i)` | byte `i` |
| `__str_cat(a, b)` | a new string, `a` then `b` |
| `__str_fmt_int(n)` | a new string with the digits of `n` |
| `__str_fmt_u64(n)`, `__str_fmt_f64(x)`, `__str_fmt_f32(x)` | a new string with what `print` writes for a value of that type |
| `__hash_str(s)` | the hash of the bytes of `s`: FNV-1a of 64 bits, mixed once more; `hash(s)` of a string |

`__str_cat` and `__str_fmt_...` take new memory every time and never give
it back. For text that is built often, use `lib/buf.al`
([libraries](libraries.md#buffers-and-text)).

## Floats

The operators `+ - * /` and comparisons of `f64` and `f32` values are
what programs use ([language](language.md#floats)). These are the same
operations as calls, and a few more:

| Call | Result |
|---|---|
| `__fadd(a, b)`, `__fsub`, `__fmul`, `__fdiv` | a float |
| `__i2f(n)` | the float of a whole number, as `f64(n)` |
| `__f2i(x)` | the whole number of a float, toward zero, as `i64(x)` |
| `__f64_bits(x)`, `__f64_from_bits(n)` | the 64 bits of a float as a whole number, and back |
| `__fsqrt(x)` | the square root, a float (a whole number is made a float first) |
| `__f32_round(x)` | `x` rounded to the nearest f32, as a float of 8 bytes |

The bits of a whole number (`popcount(x)`, `clz(x)`, `ctz(x)` for
programs; these work in the interpreter too):

| Call | Result |
|---|---|
| `__popcount(x)` | the number of bits of `x` that are 1 |
| `__clz(x)` | the 0 bits above the highest 1 bit of `x`; 64 for 0 |
| `__ctz(x)` | the 0 bits below the lowest 1 bit of `x`; 64 for 0 |

## Files and the system

| Call | Result | |
|---|---|---|
| `__os_open(path, access)` | descriptor | access: 0 read, 1 write, 2 both |
| `__os_create(path, mode)` | descriptor | creates or empties the file for writing; mode 420 is `0644` |
| `__os_read(fd, p, n)` | bytes read, 0 at the end | |
| `__os_write(fd, p, n)` | bytes written | |
| `__os_seek(fd, offset, from)` | the new offset | from: 0 start, 1 here, 2 end (`__os_seek(fd, 0, 2)` is the size) |
| `__os_close(fd)` (also `__socket_close`) | 0 | |
| `__os_unlink(path)` | 0 | |
| `__os_map_file(fd, n)` | the address of the file's bytes, read-only | the memory stays after `__os_close` until `__os_release(p, n)`; the system reads pages as they are used |
| `__os_mprotect(p, n, prot)` | 0 | prot: 1 read, 2 write, 4 execute |
| `__os_exit(status)` | does not return | ends every thread |
| `__os_sync(fd)` | 0 | what was written is on the disk (`fsync`; `F_FULLFSYNC` on macOS and iOS) |
| `__os_truncate(fd, n)` | 0 | the file is `n` bytes long (`ftruncate`); what is added reads as 0 |
| `__os_fork()` | the number of the new process, 0 in it | a copy of the program with one thread (`fork`) |
| `__os_exec(path, argv, envp)` | only an error | the program of the file in place of this one (`execve`); `argv` and `envp` are addresses of 8-byte addresses of strings, 0 at the end |
| `__os_wait(pid, p)` | `pid` | waits for the end of the process and writes its status in 4 bytes at `p`: `(s >> 8) & 255` is its end status when `s & 127` is 0 |
| `__os_dup2(fd, n)` | `n` | `n` names the file `fd` too (`dup2`): `__os_dup2(fd, 1)` sends the output to `fd` |
| `__os_create_new(path, mode)` | descriptor | a new file to write, or -17 when there is one (`O_EXCL`): a name of one's own, a lock |
| `__os_flock(fd, how)` | 0 | a lock on the whole file: 1 shared, 2 alone, 8 none, with 4 for "do not wait" (`flock`) |
| `__os_mkdir(path, mode)` | 0 | a new directory; mode 493 is `0755` |
| `__os_rename(from, to)` | 0 | a new name in one step; what was at `to` is replaced |
| `__os_rmdir(path)` | 0 | an empty directory is gone |
| `__os_readdir(fd, p, n, place)` | bytes written, 0 at the end | the next entries of the directory open at `fd`, in the format of the system; `os_dir_next` of `lib/os.al` reads them |
| `__os_getuid()`, `__os_getgid()` | the user, the group | |
| `__os_setsid()` | the new session | a session and a group of processes of its own (`setsid`) |
| `__os_kill(pid, sig)` | 0 | a signal for the process, `-pid` for its group (`kill`); the numbers of signals are the system's |
| `__os_chdir(path)` | 0 | another working folder |
| `__os_getrlimit(which, p)` | 0 | a limit, 16 bytes at `p` (`getrlimit`); the numbers are the system's (`RLIMIT_NOFILE` 8 on macOS and FreeBSD, 7 on Linux) |
| `__os_setitimer(which, new, old)` | 0 | a timer of the process (`setitimer`) |
| `__os_fcntl(fd, cmd, v)`, `__os_ioctl(fd, req, p)` | what they give | `fcntl`, `ioctl`; the commands and requests are the system's |
| `__os_link(from, to)` | 0 | a second name of a file, an error when `to` is there |
| `__os_fstat(fd, p)` | 0 | what the system knows of the file, in its `struct stat` (256 bytes are enough) |
| `__os_wait_try(pid, p)` | `pid`, or 0 while it runs | `__os_wait` that does not wait |
| `__os_unmount(path, flags)` | 0 | `unmount`, `umount2` on Linux |
| `__os_sigmask(how, set, old)` | 0 | the signals that wait (`sigprocmask`); how and the sets are the system's |
| `__socket_shutdown(fd, how)` | 0 | no more receiving (0), sending (1) or both (2) |
| `__socket_sendmsg(fd, m, flags)`, `__socket_recvmsg(fd, m, flags)` | bytes | with the `struct msghdr` of the system: descriptors over a socket |
| `__poll(fds, count, ms)` | how many are ready | `struct pollfd` entries of 8 bytes |
| `__fcntl_set_nonblock(fd)` | 0 | makes reads and writes not wait |
| `__syscall(nr, args...)` | what the kernel returns | the numbers of one system: the compiler warns unless the function says `needs(linux)` (or another system) or the call is in an `if` of `__target_os()` |

`os_args()` gives the arguments of the program, the slice that `main`
takes as `args: [string]` ([language](language.md#a-program)).
There is no builtin for the working folder or the environment;
folders are read with `__os_readdir`, best through `lib/os.al`.
The environment follows the vector of the arguments
([build and run](build-and-run.md#arguments-input-output-and-status)).
The four calls of processes above are the parts to start a program and
wait for it, on every system but the web and iOS (where they give -38 or
fail); `lib/proc.al` starts processes with timers and pipes, makes
folders and finds the working folder ([libraries](libraries.md)).

<!-- check: run -->
```alang
fn main() (r: i64) {
    let path: string = "tmp-notes.txt"
    let fd: i64 = __os_create(path, 420)            // 420 = 0644
    let n: i64 = __os_write(fd, "one\ntwo\n", 8)
    let e: i64 = __os_close(fd)

    mut fd = __os_open(path, 0)
    let size: i64 = __os_seek(fd, 0, 2)             // the end: the size
    let p: i64 = __os_map_file(fd, size)            // the bytes, read-only
    mut e = __os_close(fd)
    println(size)
    __os_write(1, p + 4, 4)

    mut fd = __os_open(path, 2)                     // read and write
    mut n = __os_write(fd, "ONE", 3)                // over the first bytes
    mut e = __os_close(fd)
    let buf: i64 = __malloc(16)
    mut fd = __os_open(path, 0)
    mut n = __os_read(fd, buf, 16)
    mut e = __os_close(fd)
    __os_write(1, buf, n)
    println(__os_unlink(path))
    println(__os_open(path, 0))                     // -2: no such file
    mut r = 0
}
```

```output
8
two
ONE
two
0
-2
```

## Sockets

| Call | Result |
|---|---|
| `__socket_create(family, kind, protocol)` | a socket |
| `__socket_bind(s, addr, len)`, `__socket_connect(s, addr, len)` | 0 |
| `__socket_listen(s, backlog)` | 0 |
| `__socket_accept(s)` | a new socket |
| `__socket_send(s, p, n, flags)`, `__socket_recv(s, p, n, flags)` | bytes |
| `__socket_setsockopt(s, level, opt, p, len)`, `__socket_getsockopt(s, level, opt, p, plen)` | 0 |
| `__socket_pair(family, kind, protocol, p)` | 0; two 4-byte descriptors at `p` |
| `__socket_peername(s, p, plen)` | 0; the address of the other end |
| `__socket_sendto(s, p, n, flags, addr, len)`, `__socket_recvfrom(s, p, n, flags, addr, plen)` | bytes; a datagram to a socket address, and one with the address it came from (`lib/udp.al`) |
| `__socket_inet()` | the first two bytes of an IPv4 socket address for this system |

The numbers of families, kinds and options and the layout of addresses
differ between systems. Use `lib/net.al`, which has them for every system
and gives listening, connecting, IPv6 and non-blocking sockets in a few
calls ([libraries](libraries.md#networks)).

## Time and the target

| Call | Result |
|---|---|
| `__clock_ns()` | nanoseconds of a clock that never goes back (its zero is no date) |
| `__time_ns()` | the time of day: nanoseconds since 1970-01-01 00:00 UTC (microseconds times 1000 on macOS and iOS) |
| `__random(p, n)` | 0 when `n` random bytes of the kernel are at `p`, for keys; a negative error number |
| `__mem_peak()` | the most memory the program has held at once, in bytes |
| `__target_os()` | 0 macOS, 1 Linux, 2 FreeBSD, 3 web |
| `__target_cpu()` | 0 aarch64, 1 x86-64, 2 web |
| `__target_has()` | what the linked extern fns need: `"mlx"` in a program of `tools/mlx/build.sh`, else `""`; `host_has("mlx")` of `lib/host.al` asks it |
| `__cpu_count()` | the processors the program may use |

All of them work on every system, iOS and the web. Measure time with
`__clock_ns`: `__time_ns` follows the clock of the system, which may be
set back. `__random` asks the kernel (`getentropy`, `getrandom`; on the
web `crypto.getRandomValues`), so its bytes are good for keys.
`__mem_peak` is `ru_maxrss` of `getrusage`, in bytes everywhere; on the
web it is the size of the module's memory, which never shrinks. Below
them are system calls by name with the differences of the systems left
in (`dfvm/ASSEMBLY.md`, "System calls by name"): `__os_time(p)`,
`__os_entropy(p, n)` (at most 256), `__os_rusage(p)` (all of
`getrusage`, such as the processor time at `p` and `p + 16`),
`__os_getpid()` (the number of the process) and, on macOS only,
`__os_proc_usage(pid, p)` (what the kernel counts for a process, among
it the instructions and the cycles of the processor; `lib/perf.al`
reads them).

<!-- check: run -->
```alang
fn main() (r: i64) {
    let year: i64 = 1970 + __time_ns() / 1000000000 / 31556952
    println(year >= 2026)
    let key: [u8] = make([u8], 32)
    println(__random(key.ptr, key.len))     // 0: 32 random bytes
    println(__mem_peak() > 0)
    mut r = 0
}
```

```output
true
0
true
```

## Coroutines and channels

[Concurrency](concurrency.md) shows them at work.

| Call | Result |
|---|---|
| `__coro_create(f, args...)` | a coroutine of the `coro` named `f` |
| `__coro_resume(c)` | runs it to its next `yield`; that value, or its result at the end |
| `__coro_done(c)` | 1 when it has ended |
| `__coro_port(c)` | the port of its last `yield PORT <- v` |
| `__coro_self()` | the running coroutine, 0 outside of all |
| `__chan_create(size)` | a channel that holds `size` values |
| `__chan_send(c, v)`, `__chan_recv(c)` | never wait: 1 or 0 for a send (-1 when closed); the value, or 0 when empty |
| `__chan_send_b(c, v)`, `__chan_recv_b(c)` | in a coroutine: wait while full or empty (in a function, as the two above) |
| `__chan_close(c)` | 0; then receivers get what is left, then the end |
| `__chan_free(c)` | 0; gives the memory of the channel back (-1, and keeps it, while a coroutine or a thread waits on it) |
| `__chan_len(c)` | values waiting |
| `__chan_can_recv(c)` | 1 a value waits, 0 closed and empty, -1 empty and open |
| `__chan_wait_recv(c)` | waits until that is not -1, then gives it |
| `__chan_take(c)` | in a coroutine: 1 when it took a value (then in the word +40 of its frame) |
| `__chan_send_n(c, p, n)`, `__chan_recv_n(c, p, n)` | never wait: up to `n` values, 8 bytes each at the address `p`, with one call; how many went in (0 full, -1 closed) or came out (0 empty) |
| `__select(s)`, `__select_try(s)` | what `select { ... }` is made of: the record `s` of its arms (`dfvm/ASSEMBLY.md`, "select"); the number of the arm that went, after the wait while none can go (`__select_try` -1 then) |
| `__sched_create()` | a scheduler |
| `__sched_spawn(q, c)` | adds a coroutine |
| `__sched_set_workers(q, n)` | runs it on up to `n` threads (0: one per processor) |
| `__sched_run(q)` | runs until all coroutines have ended; gives 0 |
| `__io_wait(fd, events)` | in a coroutine: waits until `fd` is ready (1 read, 4 write); the events that came |
| `__io_wait_until(fd, events, t)` | the same until the time `t` of `__clock_ns()` at most; 0 when `t` came first |
| `__catch_set(buf)`, `__catch_jump(buf, code)` | `setjmp` and `longjmp`: `__catch_set` keeps the registers in the 176 bytes at `buf` and gives 0; `__catch_jump` goes back there from any depth of calls, and `__catch_set` gives `code` (machine code only; `lib/graph.al` and the scheduler come back from a failure in a node with them, `dfvm/ASSEMBLY.md`) |

## Threads and atomic memory

| Call | Result |
|---|---|
| `__thread_spawn(f, arg)` | 1 when a thread runs `f(arg)` |
| `__thread_wait(p, v)` | sleeps while the 4 bytes at `p` hold `v` (may return early) |
| `__thread_wake(p, n)` | wakes up to `n` threads waiting at `p` |
| `__thread_yield()` | lets another thread run |
| `__par_for(n, f, ctx)` | runs `f(start, end, ctx)` over parts of `0..n` on all workers; returns when all are done |
| `__par_workers()`, `__par_set_workers(n)` | the number of parts (`__cpu_count()`, at most 64; 1 is no threads) |
| `__atomic_load(p)`, `__atomic_store(p, v)` | 8 bytes, sequentially consistent |
| `__atomic_add(p, v)`, `__atomic_swap(p, v)` | the value before |
| `__atomic_cas(p, expected, new)` | the value before; `new` stored when it was `expected` |
| `__fence()` | no memory access moves across it |

Addresses of atomic operations are multiples of 8. Threads never end;
one whose function has returned waits for the next `__thread_spawn`.
Safe from several threads: `__malloc`, strings, channels, printing,
closure records, schedulers. Not safe: your own globals and memory,
regions, slabs.

## Vectors

`__vec_*` are loops over f32 vectors in memory that the assembler writes
with the vector instructions of the processor; [kernels](kernels.md) lists
them with kernel functions, which let a program write its own.

## Not builtins

Calls that look like builtins but are instructions or forms of the
language:

| Call | |
|---|---|
| `__call_fn(f, args...)` | calls the function or closure in the variable `f` |
| `view([T], p, n)`, `make([T], n)` | slices ([language](language.md#slices)) |
| `make(T)`, `free(p)`, `__size_of(T)` | a `T` in memory, and the bytes of one ([language](language.md#addresses)) |
| `__alloc_record`, `__thread_start`, `__rt_data`, `__coro_switch`, `__bounds_fail` | used by the runtime and the compiler; not for programs |
| `__hash(x)`, `__region_arena()` | `hash(x)` and `region_arena()` ([for programs](#for-programs)): `__hash` of a string is `__hash_str`, of a whole number or a `bool` a product and a shift |
| `__mem_grow(pages)` | the web only: more memory for the module; the runtime of the web uses it for `__malloc` |
