// DFVM assembler
//
// Reads DFVM assembly text (described in dfvm/ASSEMBLY.md, written by
// the compiler selfhost/parser.al or by hand) and does one of these
// things (usage() has the whole list of options):
//
//   dfvm-as INPUT OUTPUT --bytecode
//       DFVM bytecode, the .dfvm file that the DFVM interpreters run.
//
//   dfvm-as INPUT OUTPUT --object [--target=macos|linux|freebsd] [--aarch64|--x86-64]
//       An object file with machine code for the system linker: Mach-O
//       for macOS (aarch64), ELF for Linux and FreeBSD (aarch64 or
//       x86-64).  --target=ios and --target=ios-simulator write Mach-O
//       objects for iOS, whose code calls the C library (--libc does
//       that on macOS too).
//
//   dfvm-as INPUT OUTPUT --exec [--target=macos|linux|freebsd] [--aarch64|--x86-64]
//       The same machine code as a whole program that can be run, with no
//       linker: a signed Mach-O executable or an ELF executable.
//       --target=web writes a WebAssembly module instead.
//
//   dfvm-as INPUT --run [ARGUMENT...]
//       The just-in-time path: the same machine code, written into memory
//       and run at once, with no file and no linker.
//
// --simd= picks the vector instructions of x86-64 code, --host-stubs
// gives every .extern function a body, --strip leaves the names of the
// functions out of a WebAssembly module.  --pipeline= says how the loops
// of kernel functions are scheduled, and --loops prints what became of
// each (see "Loops of a kernel").  --registers=0 writes every .func with
// its values on the machine stack, and --functions prints the functions
// that are written so (see "Register functions").  --profile writes a
// program that says at its end where its time went, by function and by
// line, --profile=instructions by instruction too (see "Profiles").
//
// The builtins that are written in alang (selfhost/dfvm_rt.al: the string
// builtins and the channels) are part of the assembler as DFVM assembly:
// see rt_text (dfvm_as/runtime_text.al), which selfhost/dfvm_rt_embed.sh
// writes.
//
// The program reads the text three times.  Phase 0 gives every global
// its number.  Phase 1 runs the code writers without storing anything,
// which gives every function and label its code offset.  Phase 2 writes
// the code, with the names replaced by those numbers.
//
// Like selfhost/parser.al it has no libc and holds no system call number
// of its own: it reads, writes and allocates with the system calls that
// DFVM assembly has by name (__os_read, __os_write, ...; see "The
// systems" below), so the same source runs on every system that it can
// write code for.  Like parser.al it is built first by the seed
// (selfhost/seed.sh), so it uses only what the seed's compiler knows.
//
// The source is in this file and in the files of selfhost/dfvm_as/,
// which it takes in with import in this order.  An import is the text of
// the file in its place, so all of them are one program with one set of
// names.  Each file has one or more parts, which start with a line
// "// === NAME":
//   dfvm_as/names.al         Names of numbers
//   dfvm_as/base.al          Globals; Runtime; Reading lines and words;
//                            Symbols; Instructions; Operands; Bytecode
//   dfvm_as/systems.al       Machine code: common; The systems
//   dfvm_as/aarch64.al       Machine code: aarch64; Coroutines; Threads and
//                            atomics; Calls through the C library
//   dfvm_as/x86_64.al        Machine code: x86-64
//   dfvm_as/lines.al         Declarations and lines; Lines and crashes
//   dfvm_as/profile.al       Profiles
//   dfvm_as/kernels.al       Vector kernels; Kernel functions
//   dfvm_as/kernels_a64.al   Kernel functions: aarch64
//   dfvm_as/kernels_x64.al   Kernel functions: x86-64
//   dfvm_as/places.al        Places of the locals
//   dfvm_as/registers.al     Register functions
//   dfvm_as/loops.al         Loops of a kernel
//   dfvm_as/turns.al         Turns that wait for memory
//   dfvm_as/wasm.al          WebAssembly
//   dfvm_as/runtime_text.al  The runtime written in alang
//   dfvm_as/files.al         Files; Bytecode file; Object files; Running
//                            the code from memory (--run); Executable files
//                            (--exec); SHA-256; Mach-O executables (macOS,
//                            arm64)
// and in this file: The command line; Functions of the host as stubs
// (--host-stubs); What a host must have (.needs); Main.

import "dfvm_as/names.al"
import "dfvm_as/base.al"
import "dfvm_as/systems.al"
import "dfvm_as/aarch64.al"
import "dfvm_as/x86_64.al"
import "dfvm_as/lines.al"
import "dfvm_as/profile.al"
import "dfvm_as/kernels.al"
import "dfvm_as/kernels_a64.al"
import "dfvm_as/kernels_x64.al"
import "dfvm_as/places.al"
import "dfvm_as/registers.al"
import "dfvm_as/loops.al"
import "dfvm_as/turns.al"
import "dfvm_as/wasm.al"
import "dfvm_as/runtime_text.al"
import "dfvm_as/files.al"

// === The command line ===

fn usage() (r: i64)
{
    mut r = put(2, "usage: dfvm-as INPUT OUTPUT --bytecode")
    mut r = put_nl(2)
    mut r = put(2, "       dfvm-as INPUT OUTPUT --object [--target=macos|linux|freebsd] [--aarch64|--x86-64] [--simd=...] [--pipeline=...] [--registers=...] [--strip]")
    mut r = put_nl(2)
    mut r = put(2, "       dfvm-as INPUT OUTPUT --object --target=ios|ios-simulator")
    mut r = put_nl(2)
    mut r = put(2, "       dfvm-as INPUT OUTPUT --object --libc     (macOS)")
    mut r = put_nl(2)
    mut r = put(2, "       dfvm-as INPUT OUTPUT --exec [--target=macos|linux|freebsd] [--aarch64|--x86-64] [--simd=...] [--pipeline=...] [--registers=...] [--strip]")
    mut r = put_nl(2)
    mut r = put(2, "       dfvm-as INPUT OUTPUT --exec --target=web [--strip]")
    mut r = put_nl(2)
    mut r = put(2, "       dfvm-as INPUT [--simd=...] [--pipeline=...] [--registers=...] [--strip] --run [ARGUMENT...]")
    mut r = put_nl(2)
    mut r = put(2, "  INPUT       DFVM assembly text")
    mut r = put_nl(2)
    mut r = put(2, "  --bytecode  write DFVM bytecode (.dfvm) for the interpreter")
    mut r = put_nl(2)
    mut r = put(2, "  --object    write an object file for the system linker: Mach-O for macOS")
    mut r = put_nl(2)
    mut r = put(2, "              (aarch64), ELF for Linux and FreeBSD (aarch64 or x86-64); for this machine")
    mut r = put_nl(2)
    mut r = put(2, "              unless --target or a processor is given")
    mut r = put_nl(2)
    mut r = put(2, "  --target=ios, --target=ios-simulator   an object file for an iPhone or iPad")
    mut r = put_nl(2)
    mut r = put(2, "              (arm64) or for the iOS simulator; the code calls libSystem")
    mut r = put_nl(2)
    mut r = put(2, "  --libc      macOS: call libSystem for what the system does, and the functions")
    mut r = put_nl(2)
    mut r = put(2, "              of .extern and .export lines with the C calling convention")
    mut r = put_nl(2)
    mut r = put(2, "  --exec      write a program that can be run, with no linker: a signed")
    mut r = put_nl(2)
    mut r = put(2, "              Mach-O executable for macOS, an ELF executable for Linux and FreeBSD,")
    mut r = put_nl(2)
    mut r = put(2, "              a WebAssembly module (.wasm) for the web")
    mut r = put_nl(2)
    mut r = put(2, "  --run       translate the program to machine code in memory and run it;")
    mut r = put_nl(2)
    mut r = put(2, "              its main gets INPUT and the ARGUMENTs (args in alang)")
    mut r = put_nl(2)
    mut r = put(2, "  --strip     machine code: no line table, no report of a crash and no DWARF (a")
    mut r = put_nl(2)
    mut r = put(2, "              program with main has them, an object file DWARF, see .file and .line);")
    mut r = put_nl(2)
    mut r = put(2, "              the web: no names of functions")
    mut r = put_nl(2)
    mut r = put(2, "  --host-stubs   the functions of a page (.extern) may be missing here: a call of")
    mut r = put_nl(2)
    mut r = put(2, "              one says so and ends the program with status 126")
    mut r = put_nl(2)
    mut r = put(2, "  --simd=auto|sse2|avx2   for x86-64: the instructions of the vector kernels.")
    mut r = put_nl(2)
    mut r = put(2, "              auto (the default) writes SSE2 and AVX2 code, and the program")
    mut r = put_nl(2)
    mut r = put(2, "              picks one by the processor it runs on")
    mut r = put_nl(2)
    mut r = put(2, "  --pipeline=0|1|2   the loops of kernel functions: as they are written, counted")
    mut r = put_nl(2)
    mut r = put(2, "              loops of one turn at a time (the default), or turns that overlap")
    mut r = put_nl(2)
    mut r = put(2, "              (software pipelining), for processors that run code in order")
    mut r = put_nl(2)
    mut r = put(2, "  --loops     print what became of every loop of a kernel function")
    mut r = put_nl(2)
    mut r = put(2, "  --turns=4|8|16|32|64   how many turns of a loop of independent turns that")
    mut r = put_nl(2)
    mut r = put(2, "              wait for memory are on their way at once (16); --pipeline=1")
    mut r = put_nl(2)
    mut r = put(2, "              interleaves them when that is measured to be faster, 2 always")
    mut r = put_nl(2)
    mut r = put(2, "  --registers=0|1    the values of a .func: all on the machine stack, or in")
    mut r = put_nl(2)
    mut r = put(2, "              registers where the function allows it (the default)")
    mut r = put_nl(2)
    mut r = put(2, "  --functions print every function that has its values on the machine stack")
    mut r = put_nl(2)
    mut r = put(2, "              and why, and how many functions have them in registers")
    mut r = put_nl(2)
    mut r = put(2, "  --locals    print for every kernel function and register function which")
    mut r = put_nl(2)
    mut r = put(2, "              locals share which register and which live in memory;")
    mut r = put_nl(2)
    mut r = put(2, "              --places=0: a register for one local only, by its weight")
    mut r = put_nl(2)
    mut r = put(2, "  --profile   with --exec, for macOS and Linux: the program notes every")
    mut r = put_nl(2)
    mut r = put(2, "              millisecond where it is, and prints at its end where its time")
    mut r = put_nl(2)
    mut r = put(2, "              went, by function and by line of the source;")
    mut r = put_nl(2)
    mut r = put(2, "              --profile=instructions: by instruction too (NAME+0xOFFSET)")
    mut r = put_nl(2)
    mut r = 2
}

// === Functions of the host as stubs (--host-stubs) ===

let g_stub_buf: i64 = 0
let g_stub_n: i64 = 0

// Put the zero-terminated string p behind the text of the stubs.
fn stub_put(p: string) (r: i64)
{
    let i: i64 = 0
    while __byte_load(p, i) != 0 {
        __byte_store(g_stub_buf, g_stub_n, __byte_load(p, i))
        mut g_stub_n = g_stub_n + 1
        mut i = i + 1
    }
    mut r = 0
}

// The decimal digits of the number v, which is not negative.
fn stub_num(v: i64) (r: i64)
{
    if v >= 10 { mut r = stub_num(v / 10) }
    __byte_store(g_stub_buf, g_stub_n, 48 + v % 10)
    mut g_stub_n = g_stub_n + 1
    mut r = 0
}

// The len bytes of the source at place from.
fn stub_copy(from: i64, len: i64) (r: i64)
{
    let i: i64 = 0
    while i < len {
        __byte_store(g_stub_buf, g_stub_n, __byte_load(g_src, from + i))
        mut g_stub_n = g_stub_n + 1
        mut i = i + 1
    }
    mut r = 0
}

// 1 when the source has the zero-terminated string p at place at.
fn src_has(at: i64, p: string) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    while __byte_load(p, i) != 0 {
        if at + i >= g_src_len {
            mut r = 0
            mut i = i + 1
        } else {
            if __byte_load(g_src, at + i) != __byte_load(p, i) { mut r = 0 }
            mut i = i + 1
        }
    }
}

// The function for the line ".extern @NAME TYPE ... : TYPE" whose name
// starts at place at: it says on the error output that this host does not
// have it, and ends the program with status 126.
fn stub_function(at: i64, end: i64) (r: i64)
{
    let i: i64 = 0
    let params: i64 = 0
    let result: i64 = 0     // 1 behind the colon
    let slots: i64 = 0
    mut i = at
    while i < end && __byte_load(g_src, i) > ' ' { mut i = i + 1 }
    let len: i64 = 0
    mut len = i - at
    mut r = stub_put(".func @")
    mut r = stub_copy(at, len)
    mut r = stub_put("\n")
    while i < end {
        let c: i64 = 0
        mut c = __byte_load(g_src, i)
        if c <= ' ' {
            mut i = i + 1
        } else if c == ':' {
            mut result = 1
            mut i = i + 1
        } else {
            let k: i64 = 0
            mut k = 1
            // a slice is its address and its length
            if c == '[' { mut k = 2 }
            if result == 1 {
                mut slots = k
            } else {
                while k > 0 {
                    mut r = stub_put("param a")
                    mut r = stub_num(params)
                    mut r = stub_put(": i64\n")
                    mut params = params + 1
                    mut k = k - 1
                }
            }
            while i < end && __byte_load(g_src, i) > ' ' && __byte_load(g_src, i) != ':' { mut i = i + 1 }
        }
    }
    mut r = stub_put("ret r: i64\npush_i64 2\npush_str \"this host has no function ")
    mut r = stub_copy(at, len)
    mut r = stub_put("\\n\"\npush_i64 ")
    mut r = stub_num(27 + len)
    mut r = stub_put("\ncall_builtin os_write 3\npop\npush_i64 126\ncall_builtin os_exit 1\npop\npush_i64 0\n")
    if slots == 2 {
        mut r = stub_put("push_i64 0\nret2\n.endfunc\n")
    } else {
        mut r = stub_put("ret\n.endfunc\n")
    }
}

// A program of several hosts, such as a page and a machine, calls the
// functions of each only there.  So with --host-stubs every .extern line
// becomes a comment, and behind the program stands a function of its name
// (stub_function).
fn host_stubs() (r: i64)
{
    let i: i64 = 0
    let end: i64 = 0
    let size: i64 = 0
    let pass: i64 = 0
    mut r = 0
    // first the room that the functions need
    while pass < 2 {
        mut i = 0
        while i < g_src_len {
            mut end = i
            while end < g_src_len && __byte_load(g_src, end) != '\n' { mut end = end + 1 }
            if src_has(i, ".extern @") == 1 {
                if pass == 0 {
                    mut size = size + 1024 + (end - i) * 24
                } else {
                    __byte_store(g_stub_buf, i, 59)
                    mut r = stub_function(i + 9, end)
                }
            }
            mut i = end + 1
        }
        if pass == 0 {
            mut g_stub_buf = alloc(g_src_len + size + 16)
            mut r = stub_copy(0, g_src_len)
            if size > 0 { mut r = stub_put("\n") }
        }
        mut pass = pass + 1
    }
    mut g_src = g_stub_buf
    mut g_src_len = g_stub_n
}

// === What a host must have (.needs) ===
//
// The compiler writes ".needs @NAME NEEDS" behind the ".extern" of an
// extern fn that says needs(...), and ".needs @main NEEDS" for what a
// program without a graph needs (dfvm/ASSEMBLY.md, "What a host must
// have").  NEEDS are words with commas and bars, "linux|freebsd,fuse".
// Before the program is read: the words of the extern fns that are linked
// (all of them but with --host-stubs) are what the builtin target_has
// gives, a string, and each "call_builtin target_has 0" becomes the
// push_str of it; a need of main that names systems or processors only
// must name the target's, or the program is not made for it.

let g_nd_has: i64 = 0       // the words of target_has, a buffer of 4096
let g_nd_hasn: i64 = 0      //   bytes, and how many are used

// The word from place at of the source up to a comma, a bar, a space or
// the end of the line: its length.
fn nd_word_len(at: i64, end: i64) (r: i64)
{
    let c: i64 = 0
    let go: i64 = 1
    mut r = 0
    while at + r < end && go == 1 {
        mut c = __byte_load(g_src, at + r)
        if c == ',' || c == '|' || c <= ' ' {
            mut go = 0
        } else {
            mut r = r + 1
        }
    }
}

// 1 when the len bytes at place at are the word w.
fn nd_word_is(at: i64, len: i64, w: string) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    while i < len {
        if __byte_load(w, i) != __byte_load(g_src, at + i) { mut r = 0 }
        mut i = i + 1
    }
    if __byte_load(w, len) != 0 { mut r = 0 }
}

// The kind of the len bytes at place at: 1 a system, 2 a processor, 0
// another word; and 3 when it is the target's system or processor.
fn nd_word_kind_at(at: i64, len: i64) (r: i64)
{
    mut r = 0
    if nd_word_is(at, len, "macos") + nd_word_is(at, len, "linux") + nd_word_is(at, len, "freebsd") + nd_word_is(at, len, "web") > 0 { mut r = 1 }
    if nd_word_is(at, len, "aarch64") + nd_word_is(at, len, "x86_64") + nd_word_is(at, len, "wasm") > 0 { mut r = 2 }
    if is_web() == 1 {
        if nd_word_is(at, len, "web") + nd_word_is(at, len, "wasm") > 0 { mut r = 3 }
    } else {
        if g_os == OS_MACOS && nd_word_is(at, len, "macos") == 1 { mut r = 3 }
        if g_os == OS_LINUX && nd_word_is(at, len, "linux") == 1 { mut r = 3 }
        if g_os == OS_FREEBSD && nd_word_is(at, len, "freebsd") == 1 { mut r = 3 }
        if g_isa == ISA_AARCH64 && nd_word_is(at, len, "aarch64") == 1 { mut r = 3 }
        if g_isa == ISA_X86_64 && nd_word_is(at, len, "x86_64") == 1 { mut r = 3 }
    }
}

// The needs of main from place at to end: each that names systems or
// processors only names the target's, else an error.
fn nd_check_main(at: i64, end: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let only: i64 = 0       // the need has systems and processors only
    let fits: i64 = 0       // one of its words is the target's
    let from: i64 = 0
    mut r = 0
    mut i = at
    mut from = at
    mut only = 1
    while i <= end {
        mut n = nd_word_len(i, end)
        mut k = nd_word_kind_at(i, n)
        if k == 0 { mut only = 0 }
        if k == 3 { mut fits = 1 }
        mut i = i + n
        if i >= end || __byte_load(g_src, i) != '|' {
            if only == 1 && fits == 0 && i > from {
                mut r = put(2, "dfvm-as: the program needs ")
                mut r = sys_write(2, g_src + from, i - from)
                mut r = put(2, ", and this is not the target (--target and the processor)")
                mut r = put_nl(2)
                mut g_errors = g_errors + 1
            }
            mut only = 1
            mut fits = 0
            mut from = i + 1
        }
        mut i = i + 1
    }
}

// The words of the needs from place at to end go into g_nd_has, each once.
fn nd_has_add(at: i64, end: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let seen: i64 = 0
    mut r = 0
    mut i = at
    while i < end {
        mut n = nd_word_len(i, end)
        mut seen = 0
        mut j = 0
        while j < g_nd_hasn && seen == 0 {
            if j == 0 || __byte_load(g_nd_has, j - 1) == ',' {
                if j + n <= g_nd_hasn {
                    mut seen = 1
                    mut k = 0
                    while k < n {
                        if __byte_load(g_nd_has, j + k) != __byte_load(g_src, i + k) { mut seen = 0 }
                        mut k = k + 1
                    }
                    if j + n < g_nd_hasn && __byte_load(g_nd_has, j + n) != ',' { mut seen = 0 }
                }
            }
            mut j = j + 1
        }
        if seen == 0 && n > 0 && g_nd_hasn + n + 2 < 4096 {
            if g_nd_hasn > 0 {
                __byte_store(g_nd_has, g_nd_hasn, ',')
                mut g_nd_hasn = g_nd_hasn + 1
            }
            mut j = 0
            while j < n {
                __byte_store(g_nd_has, g_nd_hasn, __byte_load(g_src, i + j))
                mut g_nd_hasn = g_nd_hasn + 1
                mut j = j + 1
            }
        }
        mut i = i + n + 1
    }
}

// 1 when the source has a line ".extern @NAME" for the len bytes at place
// at.
fn nd_extern(at: i64, len: i64) (r: i64)
{
    let i: i64 = 0
    let end: i64 = 0
    let k: i64 = 0
    mut r = 0
    while i < g_src_len && r == 0 {
        mut end = i
        while end < g_src_len && __byte_load(g_src, end) != '\n' { mut end = end + 1 }
        if src_has(i, ".extern @") == 1 && i + 9 + len <= end {
            mut r = 1
            mut k = 0
            while k < len {
                if __byte_load(g_src, i + 9 + k) != __byte_load(g_src, at + k) { mut r = 0 }
                mut k = k + 1
            }
            if i + 9 + len < end && __byte_load(g_src, i + 9 + len) > ' ' { mut r = 0 }
        }
        mut i = end + 1
    }
}

// The .needs lines, before the program is read: see above.
fn needs_pass() (r: i64)
{
    let i: i64 = 0
    let end: i64 = 0
    let name: i64 = 0
    let n: i64 = 0
    let calls: i64 = 0
    let word: string = "call_builtin target_has 0"
    mut r = 0
    mut g_nd_has = alloc(4096)
    mut g_nd_hasn = 0
    while i < g_src_len {
        mut end = i
        while end < g_src_len && __byte_load(g_src, end) != '\n' { mut end = end + 1 }
        if src_has(i, ".needs @") == 1 {
            mut name = i + 8
            mut n = 0
            while name + n < end && __byte_load(g_src, name + n) > ' ' { mut n = n + 1 }
            if nd_word_is(name, n, "main") == 1 {
                if g_fmt != FMT_BYTECODE { mut r = nd_check_main(name + n + 1, end) }
            } else if g_stubs == 0 || is_web() == 1 {
                // the extern fns are linked: what they need, the program has
                if nd_extern(name, n) == 1 { mut r = nd_has_add(name + n + 1, end) }
            }
        }
        mut n = i
        while n < end && __byte_load(g_src, n) <= ' ' { mut n = n + 1 }
        if src_has(n, word) == 1 { mut calls = calls + 1 }
        mut i = end + 1
    }
    if calls > 0 { mut r = nd_target_has(calls) }
}

// Every "call_builtin target_has 0" becomes "push_str "WORDS"" (needs_pass;
// calls of them).
fn nd_target_has(calls: i64) (r: i64)
{
    let i: i64 = 0
    let end: i64 = 0
    let n: i64 = 0
    let buf: i64 = 0
    let size: i64 = 0
    let k: i64 = 0
    let word: string = "call_builtin target_has 0"
    mut size = g_src_len + calls * (g_nd_hasn + 16) + 16
    mut buf = alloc(size)
    mut size = 0
    while i < g_src_len {
        mut end = i
        while end < g_src_len && __byte_load(g_src, end) != '\n' { mut end = end + 1 }
        mut n = i
        while n < end && __byte_load(g_src, n) <= ' ' { mut n = n + 1 }
        if src_has(n, word) == 1 && n + 25 <= end {
            mut r = nd_put(buf, size, "push_str \"", 10)
            mut size = size + 10
            mut k = 0
            while k < g_nd_hasn {
                __byte_store(buf, size, __byte_load(g_nd_has, k))
                mut size = size + 1
                mut k = k + 1
            }
            __byte_store(buf, size, '"')
            mut size = size + 1
            mut n = n + 25
        } else {
            mut n = i
        }
        while n < end {
            __byte_store(buf, size, __byte_load(g_src, n))
            mut size = size + 1
            mut n = n + 1
        }
        __byte_store(buf, size, '\n')
        mut size = size + 1
        mut i = end + 1
    }
    mut g_src = buf
    mut g_src_len = size
    mut r = 0
}

// The first len bytes of p into buf from place at.
fn nd_put(buf: i64, at: i64, p: string, len: i64) (r: i64)
{
    let i: i64 = 0
    while i < len {
        __byte_store(buf, at + i, __byte_load(p, i))
        mut i = i + 1
    }
    mut r = 0
}

// === Main ===

// Read the assembly at in_path and write what g_fmt asks for to out_path
// (or run it, --run).
fn assemble(in_path: i64, out_path: i64) (r: i64)
{
    mut g_in_path = in_path
    if load_input(in_path) != 0 {
        mut r = put(2, "dfvm-as: cannot read ")
        mut r = put(2, in_path)
        mut r = put_nl(2)
        mut r = 1
    } else {
        // what the extern fns have, before host_stubs takes them away
        mut r = needs_pass()
        if g_stubs == 1 && is_web() == 0 { mut r = host_stubs() }
        mut g_sym_kind = alloc(2097152)
        mut g_sym_scope = alloc(2097152)
        mut g_sym_ptr = alloc(2097152)
        mut g_sym_len = alloc(2097152)
        mut g_sym_val = alloc(2097152)
        mut g_sym_aux = alloc(2097152)
        mut g_sym_hash = alloc(4194304)
        mut g_ftop = alloc(2097152)
        mut g_fnest = alloc(2097152)
        mut g_glob_val = alloc(524288)
        mut g_scope_stack = alloc(1024)
        mut g_loc_stack = alloc(1024)
        mut g_par_stack = alloc(1024)
        mut g_loc_ptr = alloc(524288)
        mut g_loc_len = alloc(524288)
        mut g_oc_src = alloc(64)
        mut g_oc_val = alloc(64)
        mut g_vk_use = alloc(256)
        mut g_vk_off = alloc(256)
        mut g_loc_kk = alloc(524288)
        mut g_loc_kr = alloc(524288)
        mut g_kl_ptr = alloc(32768)
        mut g_kw_ptr = alloc(32768)
        mut g_kw_len = alloc(32768)
        mut g_kw_vec = alloc(32768)
        mut g_kw_w = alloc(32768)
        mut g_kw_rank = alloc(32768)
        mut g_kw_use = alloc(32768)
        mut g_pl_ss = alloc(512)
        mut g_pl_vs = alloc(512)
        mut g_plf = alloc(196608)
        mut g_pln = alloc(40960)
        mut g_ple = alloc(262144)
        mut g_plt = alloc(1024)
        mut g_plb = alloc(2048)
        mut g_pls = alloc(163840)
        mut g_plp = alloc(256)
        mut g_plq = alloc(2048)
        mut g_plm = alloc(32768)
        mut g_plo = alloc(131072)
        mut g_plc = alloc(16384)
        mut g_ilv = alloc(1835008)
        mut g_ils = alloc(229376)
        mut g_il_st = alloc(512)
        mut g_il_rec = alloc(128)
        mut g_il_sw = alloc(8192)
        mut g_il_lab = alloc(32768)
        mut g_ili = alloc(256000)
        mut g_ilw = alloc(128008)
        mut g_il_rl = alloc(512)
        mut g_il_lv = alloc(8200)
        mut g_il_out = alloc(1536)
        mut g_il_gl = alloc(65536)
        mut g_kw_blk = alloc(32768)
        mut g_kw_bit = alloc(32768)
        mut g_kn_kind = alloc(KN_ROOM * 8)
        mut g_kn_arg = alloc(KN_ROOM * 8)
        mut g_kn_mask = alloc(KN_ROOM * 8)
        mut g_kn_pres = alloc(KN_ROOM)
        mut g_kn_in = alloc(KN_WORDS * 8)
        mut g_kn_lab = alloc(32768)
        mut g_kn_ord = alloc(32768)
        mut g_kh_lab = alloc(32768)
        mut g_kh_loc = alloc(32768)
        mut g_kwl_ptr = alloc(32768)
        mut g_kwl_len = alloc(32768)
        mut g_kwl_line = alloc(32768)
        mut g_kwp_a = alloc(32768)
        mut g_kwp_b = alloc(32768)
        mut g_kl_len = alloc(32768)
        mut g_kl_dep = alloc(32768)
        mut g_ks_al = alloc(256)
        mut g_ks_ck = alloc(256)
        mut g_ks_cv = alloc(256)
        mut g_kv_al = alloc(256)
        // The length of the runtime text, in case the program needs it.
        mut g_rtl_copy = 0
        mut g_rtl_end = 0
        mut g_rtl_need = 2
        mut g_rtl_heap = 1
        mut g_rtl_mem = 1
        mut g_rtl_par = 1
        mut g_rtl_sch = 1
        mut g_rtl_bnd = 1
        mut g_rtl_num = 1
        mut g_rtl_web = 1
        mut g_rtl_crash = 1
        mut g_rtl_prof = 1
        mut r = rt_text()
        mut g_rtl_crash = 0
        mut g_rtl_prof = 0
        mut g_rtl_need = 0
        mut g_rtl_heap = 0
        mut g_rtl_mem = 0
        mut g_rtl_par = 0
        mut g_rtl_sch = 0
        mut g_rtl_bnd = 0
        mut g_rtl_num = 0
        mut g_rtl_web = 0
        mut g_rtl_len = g_rtl_end
        // a place for every builtin number up to 255
        mut g_rtl_sym = alloc(2048)
        // a .func line takes at least 8 bytes of the text
        mut g_fn_params = alloc(g_src_len + g_rtl_len + 128)
        mut g_fn_slots = alloc(g_src_len + g_rtl_len + 128)
        mut g_fn_coro = alloc(g_src_len + g_rtl_len + 128)
        mut g_fn_kern = alloc(g_src_len + g_rtl_len + 128)
        mut g_fn_kb2 = alloc(g_src_len + g_rtl_len + 128)
        if g_fmt >= 2 {
            mut g_ext_sym = alloc(2097152)
            mut g_cx_ptr = alloc(32768)
            mut g_cx_len = alloc(32768)
            mut g_cx_final = alloc(32768)
            mut g_os_use = alloc(512)
            mut g_os_off = alloc(512)
            mut g_rel_off = alloc(8388608)
            mut g_rel_kind = alloc(8388608)
            mut g_rel_sym = alloc(8388608)
        }
        mut r = host_init()
        if is_web() == 1 { mut r = wa_init() }
        mut r = lt_init()
        // phase 0: the globals
        mut g_phase = 0
        mut g_emit = 0
        mut r = run_pass()
        // one word more for what the processor can do (a64_cpu_setup)
        mut g_cpu_glob = -1
        if g_cpu_on == 1 && g_isa == ISA_AARCH64 && g_os == OS_MACOS && g_libc == 0 && g_fmt >= 2 {
            if g_glob_n < 65536 {
                mut g_cpu_glob = g_glob_n
                __mem_store(g_glob_val + g_glob_n * 8, 0)
                mut g_glob_n = g_glob_n + 1
            }
        }
        // --profile: one word more, for the buffer of the samples
        if g_prof != 0 {
            if g_glob_n < 65536 {
                mut g_pf_glob = g_glob_n
                __mem_store(g_glob_val + g_glob_n * 8, 0)
                mut g_glob_n = g_glob_n + 1
            }
        }
        // phase 1: the names and the sizes
        mut g_phase = 1
        mut g_code_pos = 0
        mut g_strs_pos = 0
        mut r = code_begin()
        mut r = run_pass()
        mut r = code_end()
        mut g_code_size = g_code_pos
        mut g_strs_size = g_strs_pos
        if g_errors == 0 {
            // Bytecode starts with a branch to main, and --run calls it.
            if (g_fmt != FMT_OBJECT) & (g_isa != ISA_WASM) {
                if main_symbol() < 0 {
                    mut r = fail_file("no function named main")
                }
            }
        }
        if is_web() == 1 {
            if g_errors == 0 {
                mut r = wa_assemble(out_path)
            } else {
                mut r = 1
            }
        } else {
            if g_errors == 0 {
                // phase 2: the code
                if g_fmt == FMT_RUN {
                    // One piece of memory for the code and, from the next
                    // multiple of 64 KiB (no page is larger), the data: the
                    // globals and behind them the strings.
                    mut g_run_data = ((g_code_size + 65536) / 65536) * 65536
                    mut g_code = alloc(g_run_data + data_size() + 16)
                    mut g_strs = g_code + g_run_data + g_glob_n * 8
                } else {
                    mut g_code = alloc(g_code_size + 16)
                    mut g_strs = alloc(g_strs_pos + 16)
                }
                mut g_phase = 2
                mut g_emit = 1
                mut g_code_pos = 0
                mut g_strs_pos = 0
                mut r = code_begin()
                mut r = run_pass()
                mut r = code_end()
            }
            if g_errors == 0 {
                if g_code_pos != g_code_size {
                    mut r = put(2, "dfvm-as: internal error: the phases disagree on the code size")
                    mut r = put_nl(2)
                    mut g_errors = 1
                }
            }
            if g_kr_rep == 1 {
                if g_fmt >= 2 {
                    mut r = put(2, g_in_path)
                    mut r = put(2, ": ")
                    mut r = put_num(2, g_kr_cnt)
                    mut r = put(2, " of ")
                    mut r = put_num(2, g_kr_all)
                    mut r = put(2, " functions have their values in registers")
                    mut r = put_nl(2)
                }
            }
            if g_errors == 0 {
                if g_fmt == FMT_BYTECODE {
                    mut r = write_bytecode(out_path)
                } else if g_fmt == FMT_RUN {
                    mut r = run_code()
                } else if g_fmt == FMT_EXEC {
                    if g_os == OS_MACOS {
                        mut r = write_macho_exec(out_path)
                    } else {
                        mut r = write_elf_exec(out_path)
                    }
                } else if g_os == OS_MACOS {
                    mut r = write_macho(out_path)
                } else {
                    mut r = write_elf(out_path)
                }
            } else {
                mut r = 1
            }
        }
    }
}

// 1 when the zero-terminated strings a and b are the same.
fn str_same(a: i64, b: string) (r: i64)
{
    let i: i64 = 0
    let more: i64 = 0
    mut r = 1
    mut i = 0
    mut more = 1
    while more == 1 {
        if __byte_load(a, i) != __byte_load(b, i) {
            mut r = 0
            mut more = 0
        } else if __byte_load(a, i) == 0 {
            mut more = 0
        }
        mut i = i + 1
    }
}

// Read one option.  Returns 0 for an option that does not exist.
// The system and the processor that were asked for are noted in
// g_os and g_isa as value + 1, so that 0 means "not given".
fn option(arg: i64) (r: i64)
{
    mut r = 0
    if str_same(arg, "--bytecode") == 1 {
        mut g_fmt = FMT_BYTECODE
        mut r = 1
    }
    if str_same(arg, "--object") == 1 {
        mut g_fmt = FMT_OBJECT
        mut r = 1
    }
    if str_same(arg, "--exec") == 1 {
        mut g_fmt = FMT_EXEC
        mut r = 1
    }
    if str_same(arg, "--target=macos") == 1 {
        mut g_os = 1
        mut r = 1
    }
    if str_same(arg, "--target=linux") == 1 {
        mut g_os = 2
        mut r = 1
    }
    if str_same(arg, "--target=freebsd") == 1 {
        mut g_os = 3
        mut r = 1
    }
    if str_same(arg, "--target=web") == 1 {
        mut g_os = 4
        mut r = 1
    }
    if str_same(arg, "--host-stubs") == 1 {
        mut g_stubs = 1
        mut r = 1
    }
    if str_same(arg, "--target=ios") == 1 {
        mut g_os = 1
        mut g_plat = PLAT_IOS
        mut g_libc = 1
        mut r = 1
    }
    if str_same(arg, "--target=ios-simulator") == 1 {
        mut g_os = 1
        mut g_plat = PLAT_IOS_SIMULATOR
        mut g_libc = 1
        mut r = 1
    }
    if str_same(arg, "--libc") == 1 {
        mut g_libc = 1
        mut r = 1
    }
    if str_same(arg, "--strip") == 1 {
        mut g_w_strip = 1
        mut r = 1
    }
    if str_same(arg, "--aarch64") == 1 {
        mut g_isa = 1
        mut r = 1
    }
    if str_same(arg, "--x86-64") == 1 {
        mut g_isa = 2
        mut r = 1
    }
    if str_same(arg, "--pipeline=0") == 1 {
        mut g_pl_lvl = 0
        mut r = 1
    }
    if str_same(arg, "--pipeline=1") == 1 {
        mut g_pl_lvl = 1
        mut r = 1
    }
    if str_same(arg, "--pipeline=2") == 1 {
        mut g_pl_lvl = 2
        mut r = 1
    }
    if str_same(arg, "--loops") == 1 {
        mut g_pl_rep = 1
        mut r = 1
    }
    if str_same(arg, "--turns=4") == 1 {
        mut g_il_w = 4
        mut r = 1
    }
    if str_same(arg, "--turns=8") == 1 {
        mut g_il_w = 8
        mut r = 1
    }
    if str_same(arg, "--turns=16") == 1 {
        mut g_il_w = 16
        mut r = 1
    }
    if str_same(arg, "--turns=32") == 1 {
        mut g_il_w = 32
        mut r = 1
    }
    if str_same(arg, "--turns=64") == 1 {
        mut g_il_w = 64
        mut r = 1
    }
    if str_same(arg, "--functions") == 1 {
        mut g_kr_rep = 1
        mut r = 1
    }
    if str_same(arg, "--profile") == 1 {
        mut g_prof = 1
        mut r = 1
    }
    if str_same(arg, "--profile=instructions") == 1 {
        mut g_prof = 2
        mut r = 1
    }
    if str_same(arg, "--locals") == 1 {
        mut g_kloc = 1
        mut r = 1
    }
    if str_same(arg, "--popcount=vector") == 1 {
        mut g_cpu_on = 0
        mut r = 1
    }
    if str_same(arg, "--popcount=auto") == 1 {
        mut g_cpu_on = 1
        mut r = 1
    }
    if str_same(arg, "--places=0") == 1 {
        mut g_kpack = 0
        mut r = 1
    }
    if str_same(arg, "--places=1") == 1 {
        mut g_kpack = 1
        mut r = 1
    }
    if str_same(arg, "--registers=0") == 1 {
        mut g_kreg_on = 0
        mut r = 1
    }
    if str_same(arg, "--registers=1") == 1 {
        mut g_kreg_on = 1
        mut r = 1
    }
    if str_same(arg, "--simd=auto") == 1 {
        mut g_simd = 0
        mut r = 1
    }
    if str_same(arg, "--simd=sse2") == 1 {
        mut g_simd = 1
        mut r = 1
    }
    if str_same(arg, "--simd=avx2") == 1 {
        mut g_simd = 2
        mut r = 1
    }
}

fn main(args: [string]) (r: i64)
{
    // the vector of the arguments, which ends with 0; --run hands its
    // end to the program
    let argv: i64 = args.ptr
    let i: i64 = 0
    let arg: i64 = 0
    let in_path: i64 = 0
    let out_path: i64 = 0
    let bad: i64 = 0
    let run_at: i64 = 0
    let n: i64 = 0
    mut in_path = 0
    mut out_path = 0
    mut bad = 0
    mut run_at = 0
    mut i = 1
    while i < 64 {
        mut arg = __mem_load(argv + i * 8)
        if arg == 0 {
            mut i = 64
        } else if __byte_load(arg, 0) == '-' {
            if str_same(arg, "--run") == 1 {
                // What follows belongs to the program that is run.
                mut g_fmt = FMT_RUN
                mut run_at = i
                mut i = 64
            } else if option(arg) == 0 {
                mut bad = 1
            }
        } else if in_path == 0 {
            mut in_path = arg
        } else if out_path == 0 {
            mut out_path = arg
        } else {
            mut bad = 1
        }
        mut i = i + 1
    }
    if g_fmt == FMT_RUN {
        // The program's argument vector is the end of this program's own:
        // the word --run is replaced by the input path, the arguments
        // behind it stay where they are.
        if in_path == 0 { mut bad = 1 }
        if out_path != 0 { mut bad = 1 }
        if bad == 0 {
            mut g_run_argv = argv + run_at * 8
            __mem_store(g_run_argv, in_path)
            mut n = 0
            while __mem_load(g_run_argv + n * 8) != 0 {
                mut n = n + 1
            }
            mut g_run_argc = n
        }
    } else if out_path == 0 { mut bad = 1 }
    if g_fmt == 0 { mut bad = 1 }
    // Without --target the code is for the system this program runs on,
    // and without a processor for the processor it runs on: the assembler
    // that made this program wrote both into it.  Code for macOS is for
    // aarch64 unless the other processor is asked for.
    if g_os == 0 {
        mut g_os = __target_os()
    } else {
        mut g_os = g_os - 1
    }
    if g_isa == 0 {
        mut g_isa = __target_cpu()
        if g_os == OS_MACOS {
            mut g_isa = ISA_AARCH64
        }
        if g_os == OS_WEB {
            mut g_isa = ISA_WASM
        }
    } else {
        mut g_isa = g_isa - 1
        if g_os == OS_WEB { mut bad = 1 }
    }
    // --strip: no names in a WebAssembly module, no line table and no
    // handler of crashes in machine code
    if g_w_strip == 1 {
        if g_fmt == FMT_BYTECODE { mut bad = 1 }
    }
    if bad == 1 {
        mut r = usage()
    } else {
        if g_os == OS_MACOS {
            if g_isa == ISA_X86_64 {
                if g_plat == PLAT_MACOS {
                    mut r = put(2, "dfvm-as: machine code for macOS on x86-64 is not supported")
                } else {
                    mut r = put(2, "dfvm-as: iOS is aarch64 only")
                }
                mut r = put_nl(2)
                mut bad = 1
            }
        }
        if g_libc == 1 {
            if g_os != OS_MACOS {
                mut r = put(2, "dfvm-as: --libc is for macOS and iOS only")
                mut r = put_nl(2)
                mut bad = 1
            } else if g_fmt != FMT_OBJECT {
                if g_plat == PLAT_MACOS {
                    mut r = put(2, "dfvm-as: --libc needs the system linker: use it with --object")
                } else {
                    mut r = put(2, "dfvm-as: for iOS there is --object only: link the object file with the iOS SDK")
                }
                mut r = put_nl(2)
                mut bad = 1
            }
        }
        if g_fmt >= 2 {
            if g_os == OS_WEB {
                if g_fmt != FMT_EXEC {
                    mut r = put(2, "dfvm-as: for the web there is --exec only, not --object or --run")
                    mut r = put_nl(2)
                    mut bad = 1
                }
            }
        }
        if g_prof != 0 {
            // a program of its own with its line table, on a system
            // whose signals this assembler knows
            if g_fmt != FMT_EXEC || g_libc == 1 || g_w_strip == 1 || (g_os != OS_MACOS && g_os != OS_LINUX) {
                mut r = put(2, "dfvm-as: --profile goes with --exec for macOS and Linux, without --strip")
                mut r = put_nl(2)
                mut bad = 1
            }
        }
        if bad == 1 {
            mut r = 1
        } else {
            mut r = assemble(in_path, out_path)
        }
    }
}
