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
// that are written so (see "Register functions").
//
// The builtins that are written in alang (selfhost/dfvm_rt.al: the string
// builtins and the channels) are part of this file as DFVM assembly: see
// rt_text, which selfhost/dfvm_rt_embed.sh writes.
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
// The parts of this file, in order (each starts with a line "// === NAME"):
//   names of numbers (the constants for formats, processors, systems,
//   instructions, builtins and system calls); the globals of the
//   program; the runtime; reading lines and words; symbols; instructions;
//   operands; bytecode; machine code: common; the systems; machine code:
//   aarch64; coroutines; threads and atomics; calls through the C
//   library; machine code: x86-64; declarations and lines; lines and
//   crashes; vector kernels; kernel functions; register functions; loops
//   of a kernel; WebAssembly; the runtime written in alang; files; the
//   bytecode file; object files; running the code from memory (--run);
//   executable files (--exec); SHA-256; Mach-O executables; the command
//   line; functions of the host as stubs (--host-stubs); main.

// === Names of numbers ===
//
// The numbers that stand for something in many places of this file, as
// constants: where the name stands, the compiler has the number.

// What the program writes (g_fmt).
const FMT_BYTECODE = 1      // DFVM bytecode (--bytecode)
const FMT_OBJECT = 2        // an object file (--object)
const FMT_RUN = 3           // machine code that is run from memory (--run)
const FMT_EXEC = 4          // an executable file (--exec)

// The processor the code is for (g_isa) and the system (g_os).  A
// WebAssembly module is both ISA_WASM and OS_WEB; iOS is OS_MACOS (see
// g_plat).
const ISA_AARCH64 = 0
const ISA_X86_64 = 1
const ISA_WASM = 2
const OS_MACOS = 0
const OS_LINUX = 1
const OS_FREEBSD = 2
const OS_WEB = 3
// The platform that a Mach-O file names (g_plat).
const PLAT_MACOS = 1
const PLAT_IOS = 2
const PLAT_IOS_SIMULATOR = 7

// The instructions of DFVM by their numbers in the bytecode
// (dfvm/ASSEMBLY.md, "Instructions"; mnemonic_op has their names).
const INS_PUSH_I64 = 1
const INS_PUSH_STR = 3
const INS_PUSH_NULL = 4
const INS_I64_ADD = 16
const INS_I64_SUB = 17
const INS_I64_MUL = 18
const INS_I64_DIV = 19
const INS_I64_REM = 20
const INS_I64_NEG = 25
const INS_I64_DIV_U = 26
const INS_I64_REM_U = 27
const INS_I64_EQ = 32
const INS_I64_NE = 33
const INS_I64_LT = 34
const INS_I64_LE = 35
const INS_I64_GT = 36
const INS_I64_GE = 37
const INS_I64_LT_U = 38
const INS_I64_LE_U = 39
const INS_I64_AND = 48
const INS_I64_OR = 49
const INS_I64_XOR = 50
const INS_I64_EQZ = 51
const INS_I64_SHL = 52
const INS_I64_SHR = 53
const INS_I64_SHR_U = 54
const INS_PUSH_LOCAL = 64
const INS_POP_LOCAL = 65
const INS_PUSH_GLOBAL = 66
const INS_POP_GLOBAL = 67
const INS_POP = 68
const INS_LOAD = 70
const INS_STORE = 71
const INS_BR = 80
const INS_BR_IF = 81
const INS_BR_IFZ = 82
const INS_RET = 84
const INS_RET2 = 85
const INS_PUSH_RET2 = 86
const INS_RETN = 87
const INS_PUSH_RETN = 88
const INS_CALL = 96
const INS_CALL_BUILTIN = 97
const INS_CALL_PTR = 98
const INS_SYSCALL = 99
const INS_YIELD = 144
const INS_CORO_RET = 145
const INS_HALT = 255
// The instructions that the bytecode has no number of its own for:
// push_fn and push_fn_name (INS_PUSH_I64 there), and the loads and
// stores, which are INS_LOAD and INS_STORE with a type (mem_type), loads
// odd and stores even.
const INS_PUSH_FN = 300
const INS_PUSH_FN_NAME = 305
const INS_I64_LOAD = 301
const INS_I64_STORE = 302
const INS_I64_LOAD8_U = 303
const INS_I64_STORE8 = 304
const INS_I64_LOAD32_S = 307
const INS_I64_STORE32 = 308
const INS_I64_LOAD32_U = 309
const INS_I64_LOAD16_S = 311
const INS_I64_STORE16 = 312
const INS_I64_LOAD16_U = 313
const INS_I64_LOAD8_S = 315
const INS_F32_LOAD = 317
const INS_F32_STORE = 318
const INS_BF16_LOAD = 319
const INS_BF16_STORE = 320
// The vector instructions of a .kernel (vec_mnemonic).  i32x8.load and
// i32x8.store are INS_F32X8_LOAD and INS_F32X8_STORE: the same bytes.
const INS_F32X8_SPLAT = 400
const INS_F32X8_LOAD = 401
const INS_F32X8_LOAD_BF16 = 402
const INS_F32X8_STORE = 403
const INS_F32X8_ADD = 404
const INS_F32X8_SUB = 405
const INS_F32X8_MUL = 406
const INS_F32X8_DIV = 407
const INS_F32X8_MIN = 408
const INS_F32X8_MAX = 409
const INS_F32X8_SQRT = 410
const INS_F32X8_SUM = 411
const INS_F32X8_HMAX = 412
const INS_I8X32_LOAD = 413
const INS_I8X32_DOT4 = 414
const INS_I32X8_HADD = 415
const INS_I32X8_ADD = 416
const INS_I32X8_SUB = 417
const INS_I32X8_SPLAT = 418
const INS_I32X8_SUM = 419
const INS_I32X8_TO_F32 = 420
const INS_F32X8_TO_I32 = 421
const INS_I32X8_XOR = 422
const INS_I32X8_ROTL = 423

// The types of the loads and stores: the type byte of INS_LOAD and
// INS_STORE in the bytecode (mem_type).
const MT_I64 = 0
const MT_I32 = 4
const MT_I16 = 5
const MT_I8 = 6
const MT_U32 = 8
const MT_U16 = 9
const MT_U8 = 10
const MT_F32 = 11
const MT_BF16 = 12

// The operations of the WebAssembly writer that are no DFVM
// instructions (wa_add, wa_pops, w_own), with their operands a and b.
const WOP_HOST_CALL = 500   // a b: call function a of the host with b
                            //   arguments
const WOP_COPY = 501        // a: push a copy of the value a places below the
                            //   top
const WOP_DROP_BELOW = 502  // a: take away the a values below the top
const WOP_CORO_WAIT = 503   // a b: the coroutine waits: for a (1 a full
                            //   channel, 2 an empty one), the channel b
                            //   places below the top
const WOP_SUSPEND = 504     // suspend the coroutine; it goes on behind this
const WOP_WAIT_END = 505    // the coroutine waits no longer
const WOP_PUSH_FRAME = 506  // push the frame of the running coroutine
const WOP_CORO_RUN = 507    // run the coroutine on top until its next yield;
                            //   0
const WOP_YIELD_TOP = 508   // the value on top is what the coroutine yields
const WOP_YIELD_TO = 509    // yield_to: the port and the value; the value
                            //   stays
const WOP_YIELD_0 = 510     // the coroutine yields 0
const WOP_FLOAT = 511       // a: the float instruction a on two floats
const WOP_F2I = 512
const WOP_I2F = 513
const WOP_F32_ROUND = 514
const WOP_FSQRT = 515
const WOP_DROP_PUSH = 516   // a b: drop a values and push the number b
const WOP_ALLOCA = 517
const WOP_STOP = 518        // a: stop the program (a arguments)
const WOP_ATOMIC_ADD = 519
const WOP_ATOMIC_CAS = 520
const WOP_ATOMIC_SWAP = 521
const WOP_MEM_GROW = 522
const WOP_CORO_CREATE = 523 // a b: coro_create, with b arguments, by function
                            //   a of the runtime
const WOP_CORO_END = 524    // the coroutine ends with the value on top
const WOP_UNREACHABLE = 525 // the program never gets here
const WOP_THREAD_WAIT = 526
// A vector instruction of a .kernel there is the instruction plus 200,
// and a push_local and a pop_local of a vector local have numbers of
// their own (w_vec).
const WV_F32X8_SPLAT = 600
const WV_F32X8_LOAD = 601
const WV_F32X8_LOAD_BF16 = 602
const WV_F32X8_STORE = 603
const WV_F32X8_ADD = 604
const WV_F32X8_SUB = 605
const WV_F32X8_MUL = 606
const WV_F32X8_DIV = 607
const WV_F32X8_MIN = 608
const WV_F32X8_MAX = 609
const WV_F32X8_SQRT = 610
const WV_F32X8_SUM = 611
const WV_F32X8_HMAX = 612
const WV_I8X32_LOAD = 613
const WV_I8X32_DOT4 = 614
const WV_I32X8_HADD = 615
const WV_I32X8_ADD = 616
const WV_I32X8_SUB = 617
const WV_I32X8_SPLAT = 618
const WV_I32X8_SUM = 619
const WV_I32X8_TO_F32 = 620
const WV_F32X8_TO_I32 = 621
const WV_I32X8_XOR = 622
const WV_I32X8_ROTL = 623
const WV_PUSH_LOCAL = 640
const WV_POP_LOCAL = 641

// The system calls by the numbers of this program (os_nr gives the
// number that each has on a system, and says more about them).
const SYS_READ = 1
const SYS_WRITE = 2
const SYS_OPEN = 3
const SYS_CLOSE = 4
const SYS_EXIT = 5
const SYS_UNLINK = 6
const SYS_MMAP = 7
const SYS_MUNMAP = 8
const SYS_MPROTECT = 9
const SYS_LSEEK = 10
const SYS_SOCKET = 11
const SYS_BIND = 12
const SYS_LISTEN = 13
const SYS_ACCEPT = 14
const SYS_CONNECT = 15
const SYS_SENDTO = 16
const SYS_RECVFROM = 17
const SYS_SETSOCKOPT = 18
const SYS_GETSOCKOPT = 19
const SYS_POLL = 20
const SYS_FCNTL = 21
const SYS_CPU_COUNT = 22
const SYS_WAIT = 23
const SYS_WAKE = 24
const SYS_YIELD = 25
const SYS_THREAD_START = 26
const SYS_TASK_SELF = 27
const SYS_MACH_REPLY_PORT = 28
const SYS_MACH_PORT_DEALLOCATE = 29
const SYS_MACH_PORT_MOD_REFS = 30
const SYS_WRITEV = 31
const SYS_CLOCK_GETTIME = 32
const SYS_SOCKETPAIR = 33
const SYS_GETPEERNAME = 34
const SYS_GETTIMEOFDAY = 35
const SYS_GETENTROPY = 36
const SYS_FSYNC = 37
const SYS_FTRUNCATE = 38
const SYS_GETRUSAGE = 39
const SYS_SIGACTION = 40
const SYS_SIGALTSTACK = 41
const SYS_GETPID = 42
const SYS_KILL = 43
const SYS_SIGPROCMASK = 44
const SYS_FORK = 45
const SYS_EXECVE = 46
const SYS_WAIT4 = 47
const SYS_DUP2 = 48

// The builtins of DFVM by their numbers (call_builtin; builtin_id has
// their names in DFVM assembly).  The same numbers as in
// selfhost/parser.al.
const BI_PRINTLN_I64 = 1
const BI_PRINT_I64 = 2
const BI_UNKNOWN = 3
const BI_PRINTLN_STR = 4
const BI_PRINT_STR = 5
const BI_FADD = 6
const BI_FSUB = 7
const BI_FMUL = 8
const BI_FDIV = 9
const BI_F2I = 10
const BI_I2F = 11
const BI_FPRINT = 12
const BI_MAKE_F64 = 13
const BI_CORO_CREATE = 14
const BI_CORO_RESUME = 15
const BI_CORO_DONE = 16
const BI_CHAN_CREATE = 17
const BI_CHAN_SEND = 18
const BI_CHAN_RECV = 19
const BI_SCHED_CREATE = 20
const BI_SCHED_SPAWN = 21
const BI_SCHED_RUN = 22
const BI_CHAN_SEND_B = 23
const BI_CHAN_RECV_B = 24
const BI_STR_FMT_INT = 25
const BI_STR_CAT = 26
const BI_STR_CMP = 27
const BI_STR_LEN = 28
const BI_STR_EQ = 29
const BI_STR_AT = 30
const BI_ALLOC = 31
const BI_CORO_SELF = 32
const BI_CORO_SWITCH = 33
const BI_YIELD_TO = 34
const BI_CORO_PORT = 35
const BI_ALLOCA = 36
const BI_RELEASE = 37
const BI_PREFETCH = 38
const BI_REGION_CREATE = 39
const BI_REGION_ALLOC = 40
const BI_REGION_RESET = 41
const BI_REGION_DESTROY = 42
const BI_SLAB_CREATE = 43
const BI_SLAB_ALLOC = 44
const BI_SLAB_FREE = 45
const BI_SLAB_DESTROY = 46
const BI_MEM_LOAD_F32 = 47
const BI_MEM_STORE_F32 = 48
const BI_MEM_LOAD_BF16 = 49
const BI_OS_READ = 50
const BI_OS_WRITE = 51
const BI_OS_OPEN = 52
const BI_OS_CREATE = 53
const BI_OS_CLOSE = 54
const BI_OS_UNLINK = 55
const BI_OS_EXIT = 56
const BI_OS_MPROTECT = 57
const BI_OS_SEEK = 58
const BI_SOCKET_CREATE = 59
const BI_SOCKET_BIND = 60
const BI_SOCKET_LISTEN = 61
const BI_SOCKET_ACCEPT = 62
const BI_SOCKET_CONNECT = 63
const BI_SOCKET_SEND = 64
const BI_SOCKET_RECV = 65
const BI_SOCKET_SETSOCKOPT = 66
const BI_SOCKET_GETSOCKOPT = 67
const BI_SOCKET_INET = 68
const BI_OS_POLL = 69
const BI_OS_SET_NONBLOCK = 70
const BI_TARGET_OS = 71
const BI_TARGET_CPU = 72
const BI_CHAN_LEN = 73
const BI_OS_MAP_FILE = 74
const BI_CLOCK_NS = 75
const BI_SOCKET_PAIR = 76
const BI_SOCKET_PEERNAME = 77
const BI_MEM_GROW = 78
const BI_ATOMIC_LOAD = 80
const BI_ATOMIC_STORE = 81
const BI_ATOMIC_ADD = 82
const BI_ATOMIC_CAS = 83
const BI_ATOMIC_SWAP = 84
const BI_FENCE = 85
const BI_THREAD_SPAWN = 86
const BI_THREAD_WAIT = 87
const BI_THREAD_WAKE = 88
const BI_THREAD_YIELD = 89
const BI_CPU_COUNT = 90
const BI_PAR_FOR = 91
const BI_PAR_WORKERS = 92
const BI_PAR_SET_WORKERS = 93
const BI_CHAN_CLOSE = 94
const BI_CHAN_CAN_RECV = 95
const BI_CHAN_WAIT_RECV = 96
const BI_ALLOC_RECORD = 97
const BI_THREAD_START = 98
const BI_RT_DATA = 99
const BI_FSQRT = 100
const BI_VEC_DOT_F32 = 101
const BI_VEC_DOT_BF16_F32 = 102
const BI_VEC_SUM_F32 = 103
const BI_VEC_SUMSQ_F32 = 104
const BI_VEC_MAX_F32 = 105
const BI_VEC_ARGMAX_F32 = 106
const BI_VEC_ADD_F32 = 107
const BI_VEC_SUB_F32 = 108
const BI_VEC_MUL_F32 = 109
const BI_VEC_SCALE_F32 = 110
const BI_VEC_AXPY_F32 = 111
const BI_VEC_SQRT_F32 = 112
const BI_VEC_BF16_TO_F32 = 113
const BI_VEC_FILL_F32 = 114
const BI_VEC_MATVEC_BF16_F32 = 115
const BI_VEC_EXP_F32 = 116
const BI_VEC_TANH_F32 = 117
const BI_VEC_GELU_TANH_F32 = 118
const BI_VEC_F32_TO_Q8 = 119
const BI_VEC_BF16_TO_Q8 = 120
const BI_VEC_MATVEC_Q8 = 121
const BI_SCHED_SET_WORKERS = 140
const BI_F32_ROUND = 141
const BI_BOUNDS_FAIL = 142
const BI_IO_WAIT = 143
const BI_CHAN_TAKE = 144
const BI_U2F = 145
const BI_F2U = 146
const BI_PRINT_NUM = 147
const BI_STR_FMT_U64 = 148
const BI_STR_FMT_F64 = 149
const BI_STR_FMT_F32 = 150
const BI_FLT = 151
const BI_FLE = 152
const BI_FGT = 153
const BI_FGE = 154
const BI_FEQ = 155
const BI_HEAP_ALLOC = 158
const BI_HEAP_FREE = 159
const BI_CHAN_SEND_N = 160
const BI_CHAN_RECV_N = 161
const BI_OS_ALLOC = 162
const BI_OS_RELEASE = 163
const BI_ARENA_NEW = 164
const BI_ARENA_TAKE = 165
const BI_ARENA_FREE = 166
const BI_ARENA_STR = 167
const BI_CHAN_FREE = 168
const BI_OS_TIME = 169
const BI_OS_ENTROPY = 170
const BI_OS_SYNC = 171
const BI_OS_TRUNCATE = 172
const BI_OS_RUSAGE = 173
const BI_TIME_NS = 174
const BI_RANDOM = 175
const BI_MEM_PEAK = 176
const BI_OS_FORK = 177
const BI_OS_EXEC = 178
const BI_OS_WAIT = 179
const BI_OS_DUP2 = 180


// === Globals ===

// What to write: g_fmt (FMT_BYTECODE, FMT_OBJECT, FMT_RUN or FMT_EXEC).
// Machine code is made for the processor g_isa (ISA_AARCH64, ISA_X86_64;
// ISA_WASM for a WebAssembly module) and the system g_os (OS_MACOS,
// OS_LINUX, OS_FREEBSD; OS_WEB for a module).  The system and the
// processor this program itself runs on are __target_os() and
// __target_cpu().
let g_fmt: i64 = 0
let g_isa: i64 = 0
let g_os: i64 = 0

// g_libc is 1 when the code calls the C library for what it asks of the
// system, and the functions of .extern and .export lines with the C
// calling convention (see "Calls through the C library"): --libc for
// macOS, and always for iOS.  g_plat is the platform that a Mach-O file
// names: PLAT_MACOS, PLAT_IOS or PLAT_IOS_SIMULATOR.  iOS is OS_MACOS, an
// Apple system like macOS.
let g_libc: i64 = 0
let g_plat: i64 = 1

// --run: the argument count and the argument vector that the program's
// main gets, and the offset of the data from the start of the code (both
// lie in one piece of memory).
let g_run_argc: i64 = 0
let g_run_argv: i64 = 0
let g_run_data: i64 = 0

// Input text and the reader's position in it.  All positions are offsets
// into g_src.
let g_in_path: i64 = 0
let g_src: i64 = 0
let g_src_len: i64 = 0
let g_pos: i64 = 0          // start of the next line
let g_line: i64 = 0         // number of the current line, from 1
let g_lp: i64 = 0           // read position in the current line
let g_le: i64 = 0           // end of the current line, comment removed
let g_ws: i64 = 0           // start of the word scan_word found last
let g_wl: i64 = 0           // its length
let g_errors: i64 = 0
let g_num_ok: i64 = 0       // 1 when scan_int found a number

// Symbols: globals (kind 1, value = slot number), functions (kind 2,
// value = code offset, g_sym_aux = number of the function), labels (kind
// 3, value = code offset) and functions that an object file calls and
// does not define (kind 4, value = external number), functions of the
// host (kind 5, .extern) and exported names (kind 6, .export), both with
// the number of the line.  A label belongs to the function it stands in
// (g_sym_scope); the others have scope 0.
// g_sym_hash maps a name to its index + 1.
let g_sym_kind: i64 = 0
let g_sym_scope: i64 = 0
let g_sym_ptr: i64 = 0
let g_sym_len: i64 = 0
let g_sym_val: i64 = 0
let g_sym_aux: i64 = 0
let g_sym_count: i64 = 0
let g_sym_hash: i64 = 0

// The functions in the order of the bytecode's function table: first the
// ones at the top level, then the ones nested in another function
// (closures), each group in the order of the text.
let g_ftop: i64 = 0
let g_ftop_n: i64 = 0
let g_fnest: i64 = 0
let g_fnest_n: i64 = 0

let g_glob_val: i64 = 0
let g_glob_n: i64 = 0

// Functions being read: g_scope is the number of the innermost one (0
// outside any function), g_scope_stack holds the outer ones, and
// g_scope_next counts the .func lines so that every phase numbers the
// functions alike.  g_fn_params and g_fn_slots hold, by function number,
// how many parameters and how many slots a function has (from phase 1).
let g_scope: i64 = 0
let g_scope_stack: i64 = 0
let g_depth: i64 = 0
let g_scope_next: i64 = 0
let g_fn_params: i64 = 0
let g_fn_slots: i64 = 0

// Slots of the function being read.  A nested function uses the entries
// from g_loc_base on; g_loc_stack keeps the outer bases.  g_par_n counts
// the parameters read so far (g_par_stack keeps the outer counts), and
// g_par_open is 1 while the function may still declare parameters.
let g_loc_ptr: i64 = 0
let g_loc_len: i64 = 0
let g_loc_n: i64 = 0
let g_loc_base: i64 = 0
let g_loc_stack: i64 = 0
let g_par_n: i64 = 0
let g_par_stack: i64 = 0
let g_par_open: i64 = 0

// Output: the code and the strings.  g_phase is the phase (0, 1, 2) and
// g_emit is 1 in phase 2, when bytes are stored.
let g_code: i64 = 0
let g_code_pos: i64 = 0
let g_code_size: i64 = 0
let g_strs: i64 = 0
let g_strs_pos: i64 = 0
let g_phase: i64 = 0
let g_emit: i64 = 0

// The operands of the instruction being written (see read_operands).
let g_a: i64 = 0
let g_b: i64 = 0
let g_ext: i64 = 0          // external number of the called function, or -1
let g_fn_idx: i64 = 0       // symbol of the called function, or -1

// Object files: the external functions (g_ext_sym is the symbol of each),
// the relocations (see reloc), the print routines in use and their code
// offsets, and the code offset of the entry point (-1 without main).
let g_ext_n: i64 = 0
let g_ext_sym: i64 = 0
let g_ext_final: i64 = 0
let g_rel_off: i64 = 0
let g_rel_kind: i64 = 0
let g_rel_sym: i64 = 0
let g_rel_n: i64 = 0
let g_rt_int: i64 = 0
let g_rt_str: i64 = 0
let g_rt_eq: i64 = 0
let g_rt_int_off: i64 = 0
let g_rt_str_off: i64 = 0
let g_rt_eq_off: i64 = 0
let g_entry_off: i64 = 0

// Calls through the C library (g_libc): the functions of C that the code
// calls, by number (g_cx_ptr is the address of a name, g_cx_len its
// length, without the underscore of Mach-O; g_cx_final its symbol), the
// small routines that make each system call (g_os_use 1 by call number
// of os_nr when one is needed, g_os_off its code offset), the number of
// the .extern line of the function that call @NAME names (g_cext, -1 for
// any other), and the code offset of the function of every .export line
// (g_wx_off).
let g_cx_n: i64 = 0
let g_cx_ptr: i64 = 0
let g_cx_len: i64 = 0
let g_cx_final: i64 = 0
let g_os_use: i64 = 0
let g_os_off: i64 = 0
let g_cext: i64 = 0
let g_wx_off: i64 = 0
// The places of the values of a call of C (cc_place): the next x
// register, the next d register, the bytes on the stack so far, and the
// place of the value placed last (a register, or -1 and its offset on
// the stack).
let g_cc_ngrn: i64 = 0
let g_cc_nsrn: i64 = 0
let g_cc_nsaa: i64 = 0
let g_cc_reg: i64 = 0
let g_cc_stk: i64 = 0

// Coroutines in machine code are stackless (see "Coroutines" below): a
// function written with .coro keeps everything that lives across a yield
// in its frame on the heap, and one register (x20, r12) holds the frame of
// the coroutine that is running, 0 outside of every coroutine.
// g_fn_coro holds, by function number, 1 for a .coro and 0 for a .func.
let g_fn_coro: i64 = 0

// Threads in machine code (see "Threads and atomics").  The place where a
// new thread starts (g_rt_thr, at g_rt_thr_off) is written at the end of
// the code when a program starts threads.  g_rt_dat is 1 when the program
// uses the data of the runtime (builtin rt_data): rt_data_size bytes
// behind the strings, zero at the start.  g_strs_size is the size of the
// strings, known after phase 1.
let g_rt_thr: i64 = 0
let g_rt_thr_off: i64 = 0
let g_rt_dat: i64 = 0
let g_strs_size: i64 = 0

// The vector kernels (see "Vector kernels").  g_simd is what --simd asks
// for on x86-64: 0 both bodies of a kernel and the check of the processor
// when the program runs, 1 the SSE2 body, 2 the AVX2 body.  g_vk_use has
// a 1 for every kernel routine the program calls and g_vk_off its code
// offset.  g_vk_cpu_off is the code offset of the processor check, and
// g_vk_word is 1 when the data ends with the word that keeps its answer.
let g_simd: i64 = 0
let g_vk_use: i64 = 0
let g_vk_off: i64 = 0
let g_vk_cpu_off: i64 = 0
let g_vk_word: i64 = 0

// Kernel functions (see "Kernel functions").  g_kern is 1 while a
// .kernel is read, g_fn_kern has a 1 for every function number that is
// one.  g_kd and g_kvd are the depths of the operand stack of whole
// numbers and of the operand stack of vectors at the instruction being
// written; g_kns and g_knv count the scalar and the vector locals given a
// place so far (kern_slot; a local that kern_weigh did not see gets the
// next place).  By local (an index like that of g_loc_ptr): g_loc_kk is 0
// for a scalar and the vector type (vec_type_word) for a vector, g_loc_kr
// its register (-1: it lives in the frame).  g_kl_* are the labels of
// the kernel with the depth of the stack there, g_kprev is 1 when the
// last instruction does not go on to the next one (br, ret).
let g_kern: i64 = 0
let g_fn_kern: i64 = 0
let g_kd: i64 = 0
let g_kvd: i64 = 0
let g_kns: i64 = 0
let g_knv: i64 = 0
let g_loc_kk: i64 = 0
let g_loc_kr: i64 = 0
let g_kl_ptr: i64 = 0
let g_kl_len: i64 = 0
let g_kl_dep: i64 = 0
let g_kl_n: i64 = 0
let g_kprev: i64 = 0
// kern_weigh: by declaration of the kernel (param, ret NAME and local, in
// their order) g_kw_ptr and g_kw_len the name, g_kw_vec 1 for a vector,
// g_kw_w the weight, g_kw_use the number of uses and g_kw_rank the place
// among those of its kind;
// g_kwl_* the labels with their lines, g_kwp_a and g_kwp_b the lines of
// the loops (a label and a later branch to it).
let g_kw_ptr: i64 = 0
let g_kw_len: i64 = 0
let g_kw_vec: i64 = 0
let g_kw_w: i64 = 0
let g_kw_rank: i64 = 0
let g_kw_use: i64 = 0
let g_kw_n: i64 = 0
let g_kwl_ptr: i64 = 0
let g_kwl_len: i64 = 0
let g_kwl_line: i64 = 0
let g_kwl_n: i64 = 0
let g_kwp_a: i64 = 0
let g_kwp_b: i64 = 0
let g_kwp_n: i64 = 0
// Entries of the stacks that are not in their registers yet (see
// "Kernel functions"): by depth, g_ks_al the register of the scalar local
// the entry is (-1: none), g_ks_ck 1 when it is the constant g_ks_cv,
// g_kv_al the first register of the vector local it is.  g_kpf_d is the
// depth whose value is in the flags, with condition g_kpf_c (-1: none);
// g_kpc is 1 when the top is a comparison not written yet: of register
// g_kpc_a with register g_kpc_b (or, when g_kpc_i is 1, the constant
// g_kpc_b), condition g_kpc_c.
let g_ks_al: i64 = 0
let g_ks_ck: i64 = 0
let g_ks_cv: i64 = 0
let g_kv_al: i64 = 0
let g_kpf_d: i64 = 0
let g_kpf_c: i64 = 0
let g_kpc: i64 = 0
let g_kpc_a: i64 = 0
let g_kpc_b: i64 = 0
let g_kpc_i: i64 = 0
let g_kpc_c: i64 = 0
// g_kpo is 1 when the top of the operand stack is the result of a
// two-operand instruction not written yet, so that pop_local can write
// it into the local at once (and add can take a shift as it is):
// g_kpo_op (the instruction, 100 for lsl by g_kpo_b, 101 for add of
// g_kpo_a and g_kpo_b shifted left by g_kpo_s), its operands g_kpo_a and
// g_kpo_b (a constant when g_kpo_i is 1).  g_kvpo is the same for the
// top of the vector stack: instruction g_kvpo_op on the vectors at
// g_kvpo_a and g_kvpo_b.
let g_kpo: i64 = 0
let g_kpo_op: i64 = 0
let g_kpo_a: i64 = 0
let g_kpo_b: i64 = 0
let g_kpo_i: i64 = 0
let g_kpo_s: i64 = 0
let g_kvpo: i64 = 0
let g_kvpo_op: i64 = 0
let g_kvpo_a: i64 = 0
let g_kvpo_b: i64 = 0
let g_kvpo_i: i64 = 0       // the number of i32x8.rotl
// The load just written into vector registers (a64_kv_loaded): the code
// position after it, its instructions and its first register.
let g_kvld_end: i64 = 0
let g_kvld_n: i64 = 0
let g_kvld_p: i64 = 0
// x86-64 (see "Kernel functions", x86-64): g_kavx is 1 while the AVX2
// body of a kernel is written, 0 for the SSE2 body.  g_kb_body is 1
// while the first of two bodies is written, 2 for the second, 0 when the
// kernel has one; g_kb_pos and g_kb_line are where its lines start,
// g_kb_scope1 the function number of its first body, g_kb_err the count
// of errors before it, and g_kb_mute is 1 while the second body repeats
// the errors of the first (they are counted, not written).  g_fn_kb2
// keeps, by function number, the code offset of the second body.
let g_kavx: i64 = 0
let g_kb_body: i64 = 0
let g_kb_pos: i64 = 0
let g_kb_line: i64 = 0
let g_kb_scope1: i64 = 0
let g_kb_err: i64 = 0
let g_kb_mute: i64 = 0
let g_fn_kb2: i64 = 0

// Register functions (see there).  g_kreg is 1 while a .func is written
// by the code writer of the kernels; g_kreg_on is --registers (1: every
// .func that can be one, 0: none).  Of the function being written:
// g_kr_n counts its locals (parameters, named result and locals),
// g_kr_np its parameters, g_kr_nreg the locals in registers, g_kr_nfl
// those in the frame and g_kr_hn the homes its frame has.  g_kr_cr counts the results of the call just made
// that are still in the result registers; the first of them belongs at
// depth g_kr_cd.  Bit d of g_kr_sv is set while the entry at depth d
// waits in its home in the frame.  g_kr_ok is 0 when kreg_check finds
// something the code writer does not take: g_kr_why says what and
// g_kr_line where.  g_kr_rep is 1 with --functions, which prints every
// such function; g_kr_cnt and g_kr_all count the register functions and
// all functions of the text that are no coroutines.
let g_kreg: i64 = 0
let g_kreg_on: i64 = 1
let g_kr_n: i64 = 0
let g_kr_np: i64 = 0
let g_kr_nreg: i64 = 0
let g_kr_nfl: i64 = 0
let g_kr_hn: i64 = 0
let g_kr_cr: i64 = 0
let g_kr_cd: i64 = 0
let g_kr_sv: i64 = 0
let g_kr_ok: i64 = 0
let g_kr_why: i64 = 0
let g_kr_line: i64 = 0
let g_kr_rep: i64 = 0
let g_kr_cnt: i64 = 0
let g_kr_all: i64 = 0

// Loops of a kernel (see there).  g_pl_lvl is --pipeline: 0 no counted
// loops, 1 one turn at a time, 2 modulo scheduled; g_pl_rep is 1 with
// --loops.  g_pl_ok is 0 when the loop being read gets no counted loop,
// for the reason g_pl_why;
// g_pl_lp and g_pl_ll are the name of its label, g_pl_ss and g_pl_vs the
// stacks while it is read with their depths, g_pl_ver the stores so far.
// The tables and the number of rows in each: g_plf forms, g_pln
// instructions, g_ple edges, g_plt streams, g_plb bounds, g_pls locals,
// g_plp the free vector registers.  The schedule: g_pl_n instructions in
// a turn, a new turn every g_pl_ii cycles, g_pl_s stages, g_pl_k turns in
// the kernel, g_pl_ord 1 when they are in the order of the text, g_plq
// the order in the kernel, g_plm the slots taken in each cycle, g_plo the
// moments at which a register is taken, g_plc the registers of each
// value, g_pl_at a place in g_plo.
let g_pl_lvl: i64 = 1
let g_pl_rep: i64 = 0
let g_pl_ok: i64 = 0
let g_pl_why: string = 0
let g_pl_lp: i64 = 0
let g_pl_ll: i64 = 0
let g_pl_ss: i64 = 0
let g_pl_vs: i64 = 0
let g_pl_sd: i64 = 0
let g_pl_vd: i64 = 0
let g_pl_ver: i64 = 0
let g_plf: i64 = 0
let g_plf_n: i64 = 0
let g_pln: i64 = 0
let g_pln_n: i64 = 0
let g_ple: i64 = 0
let g_ple_n: i64 = 0
let g_plt: i64 = 0
let g_plt_n: i64 = 0
let g_plb: i64 = 0
let g_plb_n: i64 = 0
let g_pls: i64 = 0
let g_plp: i64 = 0
let g_plp_n: i64 = 0
let g_pl_n: i64 = 0
let g_pl_ii: i64 = 0
let g_pl_s: i64 = 0
let g_pl_k: i64 = 0
let g_pl_ord: i64 = 0
let g_plq: i64 = 0
let g_plm: i64 = 0
let g_plo: i64 = 0
let g_plc: i64 = 0
let g_pl_at: i64 = 0

// The runtime written in alang (selfhost/dfvm_rt.al): the builtins that
// are DFVM functions instead of machine code written here.  Its DFVM
// assembly is the text in rt_text below.  When a program calls one of
// these builtins in machine code, the text is added behind the input
// (g_rtl_start is where it starts there, 0 before that) and assembled
// with it.  g_rtl_sym maps a builtin number to the symbol of its
// function plus 1.  g_rtl_need says which part the program needs: 1 the
// strings, channels and float helpers, 2 the coroutines as well;
// g_rtl_heap is 1 when it needs the heap (alloc and release, and every
// other part, which takes memory from there);
// g_rtl_mem is 1 when it needs the region and slab allocators,
// g_rtl_par when it needs the threads, g_rtl_sch when it needs the
// scheduler (which needs the coroutines and the threads as well),
// g_rtl_bnd when it checks indexes of slices (bounds_fail), g_rtl_num when
// it prints a float or a u64 (the text of numbers), g_rtl_crash when it
// gets the crash report (rt.crash, see "Lines and crashes").  g_rtl_web is
// 1 for a WebAssembly module, which gets all of the runtime and the
// functions that are for the web only (rt.web_NAME).
let g_rtl_len: i64 = 0
let g_rtl_copy: i64 = 0
let g_rtl_end: i64 = 0
let g_rtl_start: i64 = 0
let g_rtl_need: i64 = 0
let g_rtl_mem: i64 = 0
let g_rtl_heap: i64 = 0
let g_rtl_par: i64 = 0
let g_rtl_sch: i64 = 0
let g_rtl_bnd: i64 = 0
let g_rtl_num: i64 = 0
let g_rtl_web: i64 = 0
let g_rtl_crash: i64 = 0
let g_rtl_sym: i64 = 0

// The instruction written last in the function, 0 after a label: push_ret2
// must come right after a call.  g_prev_a is its operand (push_retn K).
let g_prev_op: i64 = 0
let g_prev_a: i64 = 0

// The object file being built, the names of its symbols, and its symbol
// table (see build_symbols).
let g_out: i64 = 0
let g_out_pos: i64 = 0
let g_snm: i64 = 0
let g_snm_pos: i64 = 0
let g_osym_name: i64 = 0
let g_osym_kind: i64 = 0
let g_osym_val: i64 = 0
let g_osym_n: i64 = 0
let g_osym_def: i64 = 0     // the first symbol defined here
let g_osym_undef: i64 = 0   // the first symbol from another file
let g_sh_link: i64 = 0
let g_sh_info: i64 = 0
let g_sh_ent: i64 = 0

// WebAssembly (see "WebAssembly" below).
//
// The instructions of the functions being read, in phase 2: the
// operation (an opcode, or a number from 500 on, see wa_pops), its
// operands and its line.  Those of the innermost function start at
// g_wi_base; g_wi_stack keeps the outer starts.  Phase 1 only counts
// them, which gives every label its place.
let g_wi_op: i64 = 0
let g_wi_a: i64 = 0
let g_wi_b: i64 = 0
let g_wi_line: i64 = 0
let g_wi_cap: i64 = 0
let g_wi_n: i64 = 0
let g_wi_base: i64 = 0
let g_wi_stack: i64 = 0

// By place in the function being written (wa_depths, wa_shape): the
// depth of the operand stack (-1: never reached), 1 for a label that is
// branched to, the depth there, the block that ends there (its start, or
// -1), the loop that starts there (its end, or 0), the innermost loop
// around it, the blocks that start there (a list through g_wp_next), and
// the number of the label for br_table.
let g_wp_dep: i64 = 0
let g_wp_tgt: i64 = 0
let g_wp_tdep: i64 = 0
let g_wp_blk: i64 = 0
let g_wp_loop: i64 = 0
let g_wp_in: i64 = 0
let g_wp_head: i64 = 0
let g_wp_next: i64 = 0
let g_wp_seg: i64 = 0
let g_wp_cap: i64 = 0

// The open blocks and loops: 1 for a loop, the label, the end.
let g_ws_kind: i64 = 0
let g_ws_lab: i64 = 0
let g_ws_end: i64 = 0
let g_ws_n: i64 = 0

// The function being written: its greatest depth, the greatest depth at a
// yield, 1 when it uses br_table, the label it is behind and the number of
// labels, 1 when it is a coroutine, 1 when it uses alloca, 1 while the
// operand stack waits in the stack locals, the depth, and the locals:
// two for a moment, the stack locals, and three i32 (the label to go to,
// the frame of the coroutine, the stack pointer at the start).
let g_w_max: i64 = 0
let g_w_ymax: i64 = 0
let g_w_disp: i64 = 0
let g_w_seg: i64 = 0
let g_w_segs: i64 = 0
let g_w_co: i64 = 0
let g_w_al: i64 = 0
let g_w_sp: i64 = 0
let g_w_d: i64 = 0
let g_w_t0: i64 = 0
let g_w_t1: i64 = 0
let g_w_s0: i64 = 0
let g_w_pc: i64 = 0
let g_w_fr: i64 = 0
let g_w_sv: i64 = 0
// The length of the body when its last byte widened a comparison to i64.
let g_w_cmp: i64 = 0
// A .kernel on the web (see "Kernel functions on the web"): the vector
// type of every slot of the function being read, the depth of the vector
// stack there, 1 when it uses vectors; in the function being written its
// number of slots, its first local of type v128 and the i32 for an
// address.
let g_wv_kind: i64 = 0
let g_wv_d: i64 = 0
let g_wv_on: i64 = 0
let g_wv_slots: i64 = 0
let g_w_v0: i64 = 0
let g_w_ka: i64 = 0

// Buffers (see wb_new): the body being written, all bodies, the types,
// the module and a part of it.
let g_w_body: i64 = 0
let g_w_code: i64 = 0
let g_w_types: i64 = 0
let g_w_mod: i64 = 0
let g_w_sec: i64 = 0
let g_w_tmp: i64 = 0

// The types of functions: where each one lies in g_w_types; by number of
// parameters, the type plus 1 of the functions of the program.
let g_wt_off: i64 = 0
let g_wt_len: i64 = 0
let g_wt_n: i64 = 0
let g_wt_ar: i64 = 0

// By function number: the symbol, its body in g_w_code, 1 when it can be
// reached, its number in the module among the functions of the program,
// and its function value (0: none).
let g_wf_sym: i64 = 0
let g_wf_off: i64 = 0
let g_wf_len: i64 = 0
let g_wf_live: i64 = 0
let g_wf_num: i64 = 0
let g_wf_tab: i64 = 0
let g_wf_n: i64 = 0
let g_wf_tabs: i64 = 0
let g_wf_lives: i64 = 0

// What the functions use, for wa_reach: lists by function number.  A use
// is a function number, that plus 2^32 for a function value, -1 for
// alloca, or -2 - h for the function h of the host.
let g_we_head: i64 = 0
let g_we_next: i64 = 0
let g_we_to: i64 = 0
let g_we_n: i64 = 0
let g_we_cap: i64 = 0

// The functions of the host: first those that the runtime needs (one for
// each of the builtins in wa_host_init), then the .extern lines.  The
// name and its length, the types (their place and number in g_wh_types),
// the type of the result (0: none), the text of the declaration, and the
// number of the import plus 1 when the program uses it.
let g_wh_n: i64 = 0
let g_wh_own: i64 = 0
let g_wh_name: i64 = 0
let g_wh_len: i64 = 0
let g_wh_par: i64 = 0
let g_wh_np: i64 = 0
let g_wh_res: i64 = 0
let g_wh_txt: i64 = 0
let g_wh_imp: i64 = 0
let g_wh_types: i64 = 0
let g_wh_types_n: i64 = 0
let g_wh_imps: i64 = 0
// By builtin number: the function of the host that does it, plus 1.
let g_wh_bid: i64 = 0

// The .export lines: the symbol of the name, the types, the type of the
// result, the text, and the function number.
let g_wx_n: i64 = 0
let g_wx_sym: i64 = 0
let g_wx_par: i64 = 0
let g_wx_np: i64 = 0
let g_wx_res: i64 = 0
let g_wx_txt: i64 = 0
let g_wx_fn: i64 = 0

// 1 in the first run of phase 2; 1 while a function that is left out is
// read; 1 when the module needs alloca; the addresses of the frame sizes
// of the coroutines, of the stack for alloca and of the strings; and 1 to
// leave the names of the functions out (--strip).
let g_w_dry: i64 = 0
let g_w_drop: i64 = 0
let g_w_alloca: i64 = 0
let g_w_atab: i64 = 0
let g_w_astk: i64 = 0
let g_w_astr: i64 = 0
let g_w_strip: i64 = 0
// The type of the result that host_types has read.
let g_hd_res: i64 = 0

// === Runtime ===

fn sys_write(fd: i64, buf: string, len: i64) (r: i64)
{
    mut r = __os_write(fd, buf, len)
}

fn sys_read(fd: i64, buf: i64, len: i64) (r: i64)
{
    mut r = __os_read(fd, buf, len)
}

fn sys_close(fd: i64) (r: i64)
{
    mut r = __os_close(fd)
}

// Zero-filled memory from the kernel.
fn alloc(size: i64) (r: i64)
{
    mut r = __os_alloc(size)
}

fn str_len(s: string) (r: i64)
{
    let n: i64 = 0
    mut n = 0
    while __byte_load(s, n) != 0 {
        mut n = n + 1
    }
    mut r = n
}

fn put(fd: i64, s: string) (r: i64)
{
    mut r = sys_write(fd, s, str_len(s))
    mut r = 0
}

// Write a newline.  (String literals keep a backslash as it is, so "\n"
// in the source would not be one.)
fn put_nl(fd: i64) (r: i64)
{
    let buf: i64 = 0
    mut buf = alloc(8)
    __byte_store(buf, 0, 10)
    mut r = sys_write(fd, buf, 1)
    mut r = 0
}

// Write a decimal number that is not negative.
fn put_num(fd: i64, n: i64) (r: i64)
{
    let buf: i64 = 0
    let i: i64 = 0
    let v: i64 = 0
    mut buf = alloc(32)
    mut i = 31
    mut v = n
    if v == 0 {
        __byte_store(buf, i, 48)
        mut i = i - 1
    }
    while v > 0 {
        __byte_store(buf, i, 48 + (v % 10))
        mut i = i - 1
        mut v = v / 10
    }
    mut r = sys_write(fd, buf + i + 1, 31 - i)
    mut r = 0
}

// Report an error at the current line.  detail_len bytes at detail (an
// offset into the input) are shown after the message when detail_len > 0.
fn fail_at(msg: string, detail: i64, detail_len: i64) (r: i64)
{
    mut g_errors = g_errors + 1
    if g_kb_mute == 1 {
        mut r = 0
    } else {
        mut r = fail_print(msg, detail, detail_len)
    }
}

fn fail_print(msg: string, detail: i64, detail_len: i64) (r: i64)
{
    mut r = put(2, g_in_path)
    mut r = put(2, ":")
    mut r = put_num(2, g_line)
    mut r = put(2, ": error: ")
    mut r = put(2, msg)
    if detail_len > 0 {
        mut r = put(2, ": ")
        mut r = sys_write(2, g_src + detail, detail_len)
    }
    mut r = put_nl(2)
    mut r = 0
}

fn fail(msg: string) (r: i64)
{
    mut r = fail_at(msg, 0, 0)
}

// An error about the word scan_word found last.
fn fail_word(msg: string) (r: i64)
{
    mut r = fail_at(msg, g_ws, g_wl)
}

// === Reading lines and words ===

// Move to the next line.  Returns 0 at the end of the input.  A comment
// starts with ';' outside a string and runs to the end of the line.
fn next_line() (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let inq: i64 = 0
    let end: i64 = 0
    let more: i64 = 0
    if g_pos >= g_src_len {
        mut r = 0
    } else {
        mut g_line = g_line + 1
        mut g_lp = g_pos
        mut i = g_pos
        mut end = 0 - 1
        mut inq = 0
        mut more = 1
        while more == 1 {
            if i >= g_src_len {
                mut more = 0
            } else {
                mut c = __byte_load(g_src, i)
                if c == '\n' {
                    mut more = 0
                } else {
                    if end < 0 {
                        if inq == 1 {
                            if c == '\\' {
                                mut i = i + 1
                            }
                            if c == '"' {
                                mut inq = 0
                            }
                        } else {
                            if c == '"' {
                                mut inq = 1
                            }
                            if c == ';' {
                                mut end = i
                            }
                        }
                    }
                    mut i = i + 1
                }
            }
        }
        if i > g_src_len {
            mut i = g_src_len
        }
        if end < 0 {
            mut end = i
        }
        mut g_le = end
        mut g_pos = i + 1
        mut r = 1
    }
}

// 1 for a blank: space, tab or carriage return.
fn is_blank(c: i64) (r: i64)
{
    mut r = 0
    if c == ' ' { mut r = 1 }
    if c == '\t' { mut r = 1 }
    if c == '\r' { mut r = 1 }
}

fn skip_blanks() (r: i64)
{
    let more: i64 = 0
    mut more = 1
    while more == 1 {
        if g_lp >= g_le {
            mut more = 0
        } else {
            if is_blank(__byte_load(g_src, g_lp)) == 1 {
                mut g_lp = g_lp + 1
            } else {
                mut more = 0
            }
        }
    }
    mut r = 0
}

// 1 when nothing but blanks is left on the line.
fn at_end() (r: i64)
{
    mut r = skip_blanks()
    if g_lp >= g_le {
        mut r = 1
    } else {
        mut r = 0
    }
}

// Read the next word: a run of bytes up to a blank, ':' or '='.  Sets
// g_ws and g_wl and returns the length (0 when there is no word).
fn scan_word() (r: i64)
{
    let more: i64 = 0
    let c: i64 = 0
    mut r = skip_blanks()
    mut g_ws = g_lp
    mut more = 1
    while more == 1 {
        if g_lp >= g_le {
            mut more = 0
        } else {
            mut c = __byte_load(g_src, g_lp)
            if is_blank(c) == 1 { mut more = 0 }
            if c == ':' { mut more = 0 }
            if c == '=' { mut more = 0 }
            if more == 1 {
                mut g_lp = g_lp + 1
            }
        }
    }
    mut g_wl = g_lp - g_ws
    mut r = g_wl
}

// 1 when the last word equals the NUL-terminated string lit.
fn word_is(lit: string) (r: i64)
{
    let i: i64 = 0
    let same: i64 = 0
    mut same = 1
    mut i = 0
    while i < g_wl {
        if same == 1 {
            if __byte_load(lit, i) != __byte_load(g_src, g_ws + i) {
                mut same = 0
            }
        }
        mut i = i + 1
    }
    if same == 1 {
        if __byte_load(lit, g_wl) != 0 {
            mut same = 0
        }
    }
    mut r = same
}

// Skip blanks and then the byte c.  Returns 0 if another byte is there.
fn skip_char(c: i64) (r: i64)
{
    mut r = skip_blanks()
    mut r = 0
    if g_lp < g_le {
        if __byte_load(g_src, g_lp) == c {
            mut g_lp = g_lp + 1
            mut r = 1
        }
    }
}

// Read a decimal number, with '-' in front for a negative one.  Sets
// g_num_ok.  The value is built on the negative side so that the most
// negative 64-bit number can be read.
fn scan_int() (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let v: i64 = 0
    let neg: i64 = 0
    let digits: i64 = 0
    mut g_num_ok = 0
    mut v = 0
    mut neg = 0
    mut digits = 0
    mut r = scan_word()
    mut i = 0
    if g_wl > 0 {
        if __byte_load(g_src, g_ws) == '-' {
            mut neg = 1
            mut i = 1
        }
    }
    mut g_num_ok = 1
    while i < g_wl {
        mut c = __byte_load(g_src, g_ws + i)
        if c < '0' { mut g_num_ok = 0 }
        if c > '9' { mut g_num_ok = 0 }
        mut v = v * 10 - (c - 48)
        mut digits = digits + 1
        mut i = i + 1
    }
    if digits == 0 {
        mut g_num_ok = 0
    }
    if g_num_ok == 0 {
        mut r = fail_word("expected a number")
        mut v = 0
    }
    if neg == 0 {
        mut v = 0 - v
    }
    mut r = v
}

// Read a word that starts with '@' and drop the '@'.  Returns the length
// of the name, 0 (after reporting it) when there is none.
fn scan_at_name() (r: i64)
{
    mut r = scan_word()
    if g_wl < 2 {
        mut r = fail_word("expected @name")
        mut g_wl = 0
    } else {
        if __byte_load(g_src, g_ws) != '@' {
            mut r = fail_word("expected @name")
            mut g_wl = 0
        } else {
            mut g_ws = g_ws + 1
            mut g_wl = g_wl - 1
        }
    }
    mut r = g_wl
}

// === Symbols ===

fn sym_hash(kind: i64, scope: i64, ptr: i64, len: i64) (r: i64)
{
    let h: i64 = 0
    let i: i64 = 0
    mut h = 5381 + kind * 7 + scope * 131
    mut i = 0
    while i < len {
        mut h = (h * 33 + __byte_load(g_src, ptr + i)) & 1152921504606846975
        mut i = i + 1
    }
    mut r = h & 524287
}

// 1 when symbol number idx is called by the len bytes at ptr.
fn sym_name_is(idx: i64, ptr: i64, len: i64) (r: i64)
{
    let i: i64 = 0
    let sp: i64 = 0
    mut r = 0
    if __mem_load(g_sym_len + idx * 8) == len {
        mut r = 1
        mut sp = __mem_load(g_sym_ptr + idx * 8)
        mut i = 0
        while i < len {
            if __byte_load(g_src, sp + i) != __byte_load(g_src, ptr + i) {
                mut r = 0
                mut i = len
            }
            mut i = i + 1
        }
    }
}

// Find a symbol.  Returns its index, or -1.
fn sym_find(kind: i64, scope: i64, ptr: i64, len: i64) (r: i64)
{
    let slot: i64 = 0
    let e: i64 = 0
    let found: i64 = 0
    mut found = 0 - 1
    mut slot = sym_hash(kind, scope, ptr, len)
    mut e = __mem_load(g_sym_hash + slot * 8)
    while e != 0 {
        mut e = e - 1
        if __mem_load(g_sym_kind + e * 8) == kind {
            if __mem_load(g_sym_scope + e * 8) == scope {
                if sym_name_is(e, ptr, len) == 1 {
                    mut found = e
                }
            }
        }
        if found >= 0 {
            mut e = 0
        } else {
            mut slot = (slot + 1) & 524287
            mut e = __mem_load(g_sym_hash + slot * 8)
        }
    }
    mut r = found
}

// Add a symbol.  Returns its index, or -1 (after reporting it) when the
// name is taken or the table is full.
fn sym_add(kind: i64, scope: i64, ptr: i64, len: i64) (r: i64)
{
    let slot: i64 = 0
    let idx: i64 = 0
    mut idx = 0 - 1
    if sym_find(kind, scope, ptr, len) >= 0 {
        mut r = fail_at("defined twice", ptr, len)
    } else {
        if g_sym_count >= 262144 {
            mut r = fail("too many names (limit 262144)")
        } else {
            mut idx = g_sym_count
            __mem_store(g_sym_kind + idx * 8, kind)
            __mem_store(g_sym_scope + idx * 8, scope)
            __mem_store(g_sym_ptr + idx * 8, ptr)
            __mem_store(g_sym_len + idx * 8, len)
            __mem_store(g_sym_val + idx * 8, 0)
            mut g_sym_count = g_sym_count + 1
            mut slot = sym_hash(kind, scope, ptr, len)
            while __mem_load(g_sym_hash + slot * 8) != 0 {
                mut slot = (slot + 1) & 524287
            }
            __mem_store(g_sym_hash + slot * 8, idx + 1)
        }
    }
    mut r = idx
}

// === Instructions ===

// The opcode of the instruction named by the last word, or -1.  push_fn
// has no opcode of its own (it becomes CONST_I64) and is returned as 300;
// push_fn_name, another name of it, as 305.
// The memory instructions share the opcodes LOAD_PTR (70) and STORE_PTR
// (71), which carry the type as an operand; they are returned as 301 to
// 320, loads odd and stores even (see mem_type).
fn mnemonic_op() (r: i64)
{
    mut r = 0 - 1
    if word_is("push_local") == 1 { mut r = INS_PUSH_LOCAL }
    if word_is("pop_local") == 1 { mut r = INS_POP_LOCAL }
    if word_is("push_i64") == 1 { mut r = INS_PUSH_I64 }
    if word_is("push_global") == 1 { mut r = INS_PUSH_GLOBAL }
    if word_is("pop_global") == 1 { mut r = INS_POP_GLOBAL }
    if word_is("call") == 1 { mut r = INS_CALL }
    if r < 0 {
        if word_is("push_str") == 1 { mut r = INS_PUSH_STR }
        if word_is("push_null") == 1 { mut r = INS_PUSH_NULL }
        if word_is("push_fn") == 1 { mut r = INS_PUSH_FN }
        if word_is("push_fn_name") == 1 { mut r = INS_PUSH_FN_NAME }
        if word_is("pop") == 1 { mut r = INS_POP }
        if word_is("br") == 1 { mut r = INS_BR }
        if word_is("br_if") == 1 { mut r = INS_BR_IF }
        if word_is("br_ifz") == 1 { mut r = INS_BR_IFZ }
        if word_is("ret") == 1 { mut r = INS_RET }
        if word_is("call_builtin") == 1 { mut r = INS_CALL_BUILTIN }
        if word_is("call_ptr") == 1 { mut r = INS_CALL_PTR }
        if word_is("syscall") == 1 { mut r = INS_SYSCALL }
    }
    if r < 0 {
        if word_is("i64.add") == 1 { mut r = INS_I64_ADD }
        if word_is("i64.sub") == 1 { mut r = INS_I64_SUB }
        if word_is("i64.mul") == 1 { mut r = INS_I64_MUL }
        if word_is("i64.div") == 1 { mut r = INS_I64_DIV }
        if word_is("i64.rem") == 1 { mut r = INS_I64_REM }
        if word_is("i64.neg") == 1 { mut r = INS_I64_NEG }
        if word_is("i64.eq") == 1 { mut r = INS_I64_EQ }
        if word_is("i64.ne") == 1 { mut r = INS_I64_NE }
        if word_is("i64.lt") == 1 { mut r = INS_I64_LT }
        if word_is("i64.le") == 1 { mut r = INS_I64_LE }
        if word_is("i64.gt") == 1 { mut r = INS_I64_GT }
        if word_is("i64.ge") == 1 { mut r = INS_I64_GE }
        if word_is("i64.and") == 1 { mut r = INS_I64_AND }
        if word_is("i64.or") == 1 { mut r = INS_I64_OR }
        if word_is("i64.xor") == 1 { mut r = INS_I64_XOR }
        if word_is("i64.eqz") == 1 { mut r = INS_I64_EQZ }
        if word_is("i64.shl") == 1 { mut r = INS_I64_SHL }
        if word_is("i64.shr") == 1 { mut r = INS_I64_SHR }
        if word_is("i64.load") == 1 { mut r = INS_I64_LOAD }
        if word_is("i64.store") == 1 { mut r = INS_I64_STORE }
        if word_is("i64.load8_u") == 1 { mut r = INS_I64_LOAD8_U }
        if word_is("i64.store8") == 1 { mut r = INS_I64_STORE8 }
    }
    if r < 0 {
        if word_is("i64.load32_s") == 1 { mut r = INS_I64_LOAD32_S }
        if word_is("i64.store32") == 1 { mut r = INS_I64_STORE32 }
        if word_is("i64.load32_u") == 1 { mut r = INS_I64_LOAD32_U }
        if word_is("i64.load16_s") == 1 { mut r = INS_I64_LOAD16_S }
        if word_is("i64.store16") == 1 { mut r = INS_I64_STORE16 }
        if word_is("i64.load16_u") == 1 { mut r = INS_I64_LOAD16_U }
        if word_is("i64.load8_s") == 1 { mut r = INS_I64_LOAD8_S }
        if word_is("f32.load") == 1 { mut r = INS_F32_LOAD }
        if word_is("f32.store") == 1 { mut r = INS_F32_STORE }
        if word_is("bf16.load") == 1 { mut r = INS_BF16_LOAD }
        if word_is("bf16.store") == 1 { mut r = INS_BF16_STORE }
        if word_is("i64.lt_u") == 1 { mut r = INS_I64_LT_U }
        if word_is("i64.le_u") == 1 { mut r = INS_I64_LE_U }
        if word_is("i64.div_u") == 1 { mut r = INS_I64_DIV_U }
        if word_is("i64.rem_u") == 1 { mut r = INS_I64_REM_U }
        if word_is("i64.shr_u") == 1 { mut r = INS_I64_SHR_U }
        if word_is("ret2") == 1 { mut r = INS_RET2 }
        if word_is("push_ret2") == 1 { mut r = INS_PUSH_RET2 }
        if word_is("retn") == 1 { mut r = INS_RETN }
        if word_is("push_retn") == 1 { mut r = INS_PUSH_RETN }
    }
    if r < 0 {
        if word_is("yield") == 1 { mut r = INS_YIELD }
        if word_is("coro_ret") == 1 { mut r = INS_CORO_RET }
        if word_is("halt") == 1 { mut r = INS_HALT }
    }
}

// The type number of the value in memory of memory instruction op (those
// of design document 15: 0 i64, 4 i32, 5 i16, 6 i8, 8 u32, 9 u16, 10 u8,
// and 11 f32 and 12 bf16, which this assembler adds), or -1 when op is
// not a memory instruction.  It is the type byte of LOAD_PTR and
// STORE_PTR in bytecode.
fn mem_type(op: i64) (r: i64)
{
    mut r = 0 - 1
    if op >= INS_I64_LOAD {
        if op <= INS_BF16_STORE {
            if op <= INS_I64_STORE { mut r = MT_I64 }
            if op == INS_I64_LOAD8_U { mut r = MT_U8 }
            if op == INS_I64_STORE8 { mut r = MT_U8 }
            if op == INS_I64_LOAD32_S { mut r = MT_I32 }
            if op == INS_I64_STORE32 { mut r = MT_I32 }
            if op == INS_I64_LOAD32_U { mut r = MT_U32 }
            if op == INS_I64_LOAD16_S { mut r = MT_I16 }
            if op == INS_I64_STORE16 { mut r = MT_I16 }
            if op == INS_I64_LOAD16_U { mut r = MT_U16 }
            if op == INS_I64_LOAD8_S { mut r = MT_I8 }
            if op >= INS_F32_LOAD { mut r = MT_F32 }
            if op >= INS_BF16_LOAD { mut r = MT_BF16 }
        }
    }
}

// The number of the builtin named by the last word, or -1.
fn builtin_id() (r: i64)
{
    mut r = 0 - 1
    if word_is("println_i64") == 1 { mut r = BI_PRINTLN_I64 }
    if word_is("print_i64") == 1 { mut r = BI_PRINT_I64 }
    if word_is("unknown") == 1 { mut r = BI_UNKNOWN }
    if word_is("println_str") == 1 { mut r = BI_PRINTLN_STR }
    if word_is("print_str") == 1 { mut r = BI_PRINT_STR }
    if word_is("fadd") == 1 { mut r = BI_FADD }
    if word_is("fsub") == 1 { mut r = BI_FSUB }
    if word_is("fmul") == 1 { mut r = BI_FMUL }
    if word_is("fdiv") == 1 { mut r = BI_FDIV }
    if word_is("f2i") == 1 { mut r = BI_F2I }
    if word_is("i2f") == 1 { mut r = BI_I2F }
    if word_is("fprint") == 1 { mut r = BI_FPRINT }
    if word_is("make_f64") == 1 { mut r = BI_MAKE_F64 }
    if word_is("coro_create") == 1 { mut r = BI_CORO_CREATE }
    if word_is("coro_resume") == 1 { mut r = BI_CORO_RESUME }
    if word_is("coro_done") == 1 { mut r = BI_CORO_DONE }
    if word_is("chan_create") == 1 { mut r = BI_CHAN_CREATE }
    if word_is("chan_send") == 1 { mut r = BI_CHAN_SEND }
    if word_is("chan_recv") == 1 { mut r = BI_CHAN_RECV }
    if word_is("sched_create") == 1 { mut r = BI_SCHED_CREATE }
    if word_is("sched_spawn") == 1 { mut r = BI_SCHED_SPAWN }
    if word_is("sched_run") == 1 { mut r = BI_SCHED_RUN }
    if word_is("chan_send_b") == 1 { mut r = BI_CHAN_SEND_B }
    if word_is("chan_recv_b") == 1 { mut r = BI_CHAN_RECV_B }
    if word_is("str_fmt_int") == 1 { mut r = BI_STR_FMT_INT }
    if word_is("str_cat") == 1 { mut r = BI_STR_CAT }
    if word_is("str_cmp") == 1 { mut r = BI_STR_CMP }
    if word_is("str_len") == 1 { mut r = BI_STR_LEN }
    if word_is("str_eq") == 1 { mut r = BI_STR_EQ }
    if word_is("str_at") == 1 { mut r = BI_STR_AT }
    if word_is("alloc") == 1 { mut r = BI_ALLOC }
    if word_is("os_alloc") == 1 { mut r = BI_OS_ALLOC }
    if word_is("coro_self") == 1 { mut r = BI_CORO_SELF }
    if word_is("coro_switch") == 1 { mut r = BI_CORO_SWITCH }
    if word_is("yield_to") == 1 { mut r = BI_YIELD_TO }
    if word_is("coro_port") == 1 { mut r = BI_CORO_PORT }
    if word_is("alloca") == 1 { mut r = BI_ALLOCA }
    if r < 0 { mut r = builtin_id_mem() }
}

// The builtins from 37 on: memory given back to the kernel, prefetch, the
// region and slab allocators, the heap, the arenas of region blocks and the
// floats of 4 and 2 bytes in memory.
fn builtin_id_mem() (r: i64)
{
    mut r = 0 - 1
    if word_is("release") == 1 { mut r = BI_RELEASE }
    if word_is("os_release") == 1 { mut r = BI_OS_RELEASE }
    if word_is("prefetch") == 1 { mut r = BI_PREFETCH }
    if word_is("region_create") == 1 { mut r = BI_REGION_CREATE }
    if word_is("region_alloc") == 1 { mut r = BI_REGION_ALLOC }
    if word_is("region_reset") == 1 { mut r = BI_REGION_RESET }
    if word_is("region_destroy") == 1 { mut r = BI_REGION_DESTROY }
    if word_is("slab_create") == 1 { mut r = BI_SLAB_CREATE }
    if word_is("slab_alloc") == 1 { mut r = BI_SLAB_ALLOC }
    if word_is("slab_free") == 1 { mut r = BI_SLAB_FREE }
    if word_is("slab_destroy") == 1 { mut r = BI_SLAB_DESTROY }
    if word_is("mem_load_f32") == 1 { mut r = BI_MEM_LOAD_F32 }
    if word_is("mem_store_f32") == 1 { mut r = BI_MEM_STORE_F32 }
    if word_is("mem_load_bf16") == 1 { mut r = BI_MEM_LOAD_BF16 }
    if r < 0 { mut r = builtin_id_os() }
}

// The builtins from 50 on: the system calls by name and the numbers of
// the target (see "The systems").
fn builtin_id_os() (r: i64)
{
    mut r = 0 - 1
    if word_is("os_read") == 1 { mut r = BI_OS_READ }
    if word_is("os_write") == 1 { mut r = BI_OS_WRITE }
    if word_is("os_open") == 1 { mut r = BI_OS_OPEN }
    if word_is("os_create") == 1 { mut r = BI_OS_CREATE }
    if word_is("os_close") == 1 { mut r = BI_OS_CLOSE }
    if word_is("os_unlink") == 1 { mut r = BI_OS_UNLINK }
    if word_is("os_exit") == 1 { mut r = BI_OS_EXIT }
    if word_is("os_mprotect") == 1 { mut r = BI_OS_MPROTECT }
    if word_is("os_seek") == 1 { mut r = BI_OS_SEEK }
    if word_is("socket_create") == 1 { mut r = BI_SOCKET_CREATE }
    if word_is("socket_bind") == 1 { mut r = BI_SOCKET_BIND }
    if word_is("socket_listen") == 1 { mut r = BI_SOCKET_LISTEN }
    if word_is("socket_accept") == 1 { mut r = BI_SOCKET_ACCEPT }
    if word_is("socket_connect") == 1 { mut r = BI_SOCKET_CONNECT }
    if word_is("socket_send") == 1 { mut r = BI_SOCKET_SEND }
    if word_is("socket_recv") == 1 { mut r = BI_SOCKET_RECV }
    if word_is("socket_setsockopt") == 1 { mut r = BI_SOCKET_SETSOCKOPT }
    if word_is("socket_getsockopt") == 1 { mut r = BI_SOCKET_GETSOCKOPT }
    if word_is("socket_inet") == 1 { mut r = BI_SOCKET_INET }
    if word_is("os_poll") == 1 { mut r = BI_OS_POLL }
    if word_is("os_set_nonblock") == 1 { mut r = BI_OS_SET_NONBLOCK }
    if word_is("target_os") == 1 { mut r = BI_TARGET_OS }
    if word_is("target_cpu") == 1 { mut r = BI_TARGET_CPU }
    if word_is("chan_len") == 1 { mut r = BI_CHAN_LEN }
    if word_is("os_map_file") == 1 { mut r = BI_OS_MAP_FILE }
    if word_is("clock_ns") == 1 { mut r = BI_CLOCK_NS }
    if word_is("socket_pair") == 1 { mut r = BI_SOCKET_PAIR }
    if word_is("socket_peername") == 1 { mut r = BI_SOCKET_PEERNAME }
    if word_is("mem_grow") == 1 { mut r = BI_MEM_GROW }
    if r < 0 { mut r = builtin_id_par() }
}

// The builtins from 80 to 99: atomic memory, threads, the parallel loop
// (see "Threads and atomics") and the close of channels; thread_start
// and rt_data are for the runtime written in alang.  140: the number of
// workers of a scheduler.
fn builtin_id_par() (r: i64)
{
    mut r = 0 - 1
    if word_is("atomic_load") == 1 { mut r = BI_ATOMIC_LOAD }
    if word_is("atomic_store") == 1 { mut r = BI_ATOMIC_STORE }
    if word_is("atomic_add") == 1 { mut r = BI_ATOMIC_ADD }
    if word_is("atomic_cas") == 1 { mut r = BI_ATOMIC_CAS }
    if word_is("atomic_swap") == 1 { mut r = BI_ATOMIC_SWAP }
    if word_is("fence") == 1 { mut r = BI_FENCE }
    if word_is("thread_spawn") == 1 { mut r = BI_THREAD_SPAWN }
    if word_is("thread_wait") == 1 { mut r = BI_THREAD_WAIT }
    if word_is("thread_wake") == 1 { mut r = BI_THREAD_WAKE }
    if word_is("thread_yield") == 1 { mut r = BI_THREAD_YIELD }
    if word_is("cpu_count") == 1 { mut r = BI_CPU_COUNT }
    if word_is("par_for") == 1 { mut r = BI_PAR_FOR }
    if word_is("par_workers") == 1 { mut r = BI_PAR_WORKERS }
    if word_is("par_set_workers") == 1 { mut r = BI_PAR_SET_WORKERS }
    if word_is("chan_close") == 1 { mut r = BI_CHAN_CLOSE }
    if word_is("chan_free") == 1 { mut r = BI_CHAN_FREE }
    if word_is("os_time") == 1 { mut r = BI_OS_TIME }
    if word_is("os_entropy") == 1 { mut r = BI_OS_ENTROPY }
    if word_is("os_sync") == 1 { mut r = BI_OS_SYNC }
    if word_is("os_truncate") == 1 { mut r = BI_OS_TRUNCATE }
    if word_is("os_rusage") == 1 { mut r = BI_OS_RUSAGE }
    if word_is("time_ns") == 1 { mut r = BI_TIME_NS }
    if word_is("random") == 1 { mut r = BI_RANDOM }
    if word_is("mem_peak") == 1 { mut r = BI_MEM_PEAK }
    if word_is("os_fork") == 1 { mut r = BI_OS_FORK }
    if word_is("os_exec") == 1 { mut r = BI_OS_EXEC }
    if word_is("os_wait") == 1 { mut r = BI_OS_WAIT }
    if word_is("os_dup2") == 1 { mut r = BI_OS_DUP2 }
    if word_is("chan_can_recv") == 1 { mut r = BI_CHAN_CAN_RECV }
    if word_is("chan_wait_recv") == 1 { mut r = BI_CHAN_WAIT_RECV }
    if word_is("alloc_record") == 1 { mut r = BI_ALLOC_RECORD }
    if word_is("thread_start") == 1 { mut r = BI_THREAD_START }
    if word_is("rt_data") == 1 { mut r = BI_RT_DATA }
    if word_is("sched_set_workers") == 1 { mut r = BI_SCHED_SET_WORKERS }
    if r < 0 { mut r = builtin_id_vec() }
}

// The builtins from 100 on: the square root and the vector kernels (see
// "Vector kernels").
fn builtin_id_vec() (r: i64)
{
    mut r = 0 - 1
    if word_is("fsqrt") == 1 { mut r = BI_FSQRT }
    if word_is("vec_dot_f32") == 1 { mut r = BI_VEC_DOT_F32 }
    if word_is("vec_dot_bf16_f32") == 1 { mut r = BI_VEC_DOT_BF16_F32 }
    if word_is("vec_sum_f32") == 1 { mut r = BI_VEC_SUM_F32 }
    if word_is("vec_sumsq_f32") == 1 { mut r = BI_VEC_SUMSQ_F32 }
    if word_is("vec_max_f32") == 1 { mut r = BI_VEC_MAX_F32 }
    if word_is("vec_argmax_f32") == 1 { mut r = BI_VEC_ARGMAX_F32 }
    if word_is("vec_add_f32") == 1 { mut r = BI_VEC_ADD_F32 }
    if word_is("vec_sub_f32") == 1 { mut r = BI_VEC_SUB_F32 }
    if word_is("vec_mul_f32") == 1 { mut r = BI_VEC_MUL_F32 }
    if word_is("vec_scale_f32") == 1 { mut r = BI_VEC_SCALE_F32 }
    if word_is("vec_axpy_f32") == 1 { mut r = BI_VEC_AXPY_F32 }
    if word_is("vec_sqrt_f32") == 1 { mut r = BI_VEC_SQRT_F32 }
    if word_is("vec_bf16_to_f32") == 1 { mut r = BI_VEC_BF16_TO_F32 }
    if word_is("vec_fill_f32") == 1 { mut r = BI_VEC_FILL_F32 }
    if word_is("vec_matvec_bf16_f32") == 1 { mut r = BI_VEC_MATVEC_BF16_F32 }
    if word_is("vec_exp_f32") == 1 { mut r = BI_VEC_EXP_F32 }
    if word_is("vec_tanh_f32") == 1 { mut r = BI_VEC_TANH_F32 }
    if word_is("vec_gelu_tanh_f32") == 1 { mut r = BI_VEC_GELU_TANH_F32 }
    if word_is("vec_f32_to_q8") == 1 { mut r = BI_VEC_F32_TO_Q8 }
    if word_is("vec_bf16_to_q8") == 1 { mut r = BI_VEC_BF16_TO_Q8 }
    if word_is("vec_matvec_q8") == 1 { mut r = BI_VEC_MATVEC_Q8 }
    if word_is("f32_round") == 1 { mut r = BI_F32_ROUND }
    if word_is("bounds_fail") == 1 { mut r = BI_BOUNDS_FAIL }
    if word_is("io_wait") == 1 { mut r = BI_IO_WAIT }
    if word_is("u2f") == 1 { mut r = BI_U2F }
    if word_is("f2u") == 1 { mut r = BI_F2U }
    if word_is("print_num") == 1 { mut r = BI_PRINT_NUM }
    if word_is("str_fmt_u64") == 1 { mut r = BI_STR_FMT_U64 }
    if word_is("str_fmt_f64") == 1 { mut r = BI_STR_FMT_F64 }
    if word_is("str_fmt_f32") == 1 { mut r = BI_STR_FMT_F32 }
    if word_is("flt") == 1 { mut r = BI_FLT }
    if word_is("fle") == 1 { mut r = BI_FLE }
    if word_is("fgt") == 1 { mut r = BI_FGT }
    if word_is("fge") == 1 { mut r = BI_FGE }
    if word_is("feq") == 1 { mut r = BI_FEQ }
    if word_is("chan_take") == 1 { mut r = BI_CHAN_TAKE }
    if word_is("heap_alloc") == 1 { mut r = BI_HEAP_ALLOC }
    if word_is("heap_free") == 1 { mut r = BI_HEAP_FREE }
    if word_is("chan_send_n") == 1 { mut r = BI_CHAN_SEND_N }
    if word_is("chan_recv_n") == 1 { mut r = BI_CHAN_RECV_N }
    if word_is("arena_new") == 1 { mut r = BI_ARENA_NEW }
    if word_is("arena_take") == 1 { mut r = BI_ARENA_TAKE }
    if word_is("arena_free") == 1 { mut r = BI_ARENA_FREE }
    if word_is("arena_str") == 1 { mut r = BI_ARENA_STR }
}

// === Operands ===

// Append one byte to the code.  Phase 1 only counts, so that the offsets
// of labels and functions are known before anything is written.
fn code8(v: i64) (r: i64)
{
    if g_emit == 1 {
        __byte_store(g_code, g_code_pos, v & 255)
    }
    mut g_code_pos = g_code_pos + 1
    mut r = 0
}

fn code16(v: i64) (r: i64)
{
    mut r = code8(v)
    mut r = code8(v >> 8)
}

fn code32(v: i64) (r: i64)
{
    mut r = code16(v)
    mut r = code16(v >> 16)
}

fn code64(v: i64) (r: i64)
{
    mut r = code32(v)
    mut r = code32(v >> 32)
}

// The value of one hexadecimal digit, or -1.
fn hex_value(c: i64) (r: i64)
{
    mut r = 0 - 1
    if c >= 48 {
        if c <= 57 { mut r = c - 48 }
    }
    if c >= 97 {
        if c <= 102 { mut r = c - 87 }
    }
    if c >= 65 {
        if c <= 70 { mut r = c - 55 }
    }
}

// Append one byte to the string table (counted in phase 1, stored in
// phase 2).
fn str8(c: i64) (r: i64)
{
    if g_emit == 1 {
        __byte_store(g_strs, g_strs_pos, c)
    }
    mut g_strs_pos = g_strs_pos + 1
    mut r = 0
}

// One byte of a string in double quotes, read at g_lp with its escape
// undone: the byte, -1 at the closing quote, -2 at the end of the line
// (reported).
fn string_byte() (r: i64)
{
    let c: i64 = 0
    let hi: i64 = 0
    let lo: i64 = 0
    if g_lp >= g_le {
        mut r = fail("string without closing quote")
        mut r = 0 - 2
    } else {
        mut c = __byte_load(g_src, g_lp)
        mut g_lp = g_lp + 1
        if c == '"' {
            mut c = 0 - 1
        } else {
            if c == '\\' {
                mut c = __byte_load(g_src, g_lp)
                mut g_lp = g_lp + 1
                if c == 'n' { mut c = '\n' } else {
                if c == 't' { mut c = '\t' } else {
                if c == 'r' { mut c = '\r' } else {
                if c == 'x' {
                    mut hi = hex_value(__byte_load(g_src, g_lp))
                    mut lo = hex_value(__byte_load(g_src, g_lp + 1))
                    mut g_lp = g_lp + 2
                    if hi < 0 { mut lo = 0 - 1 }
                    if lo < 0 {
                        mut r = fail("bad hexadecimal escape in string")
                        mut c = '?'
                    } else {
                        mut c = hi * 16 + lo
                    }
                }
                }
                }
                }
            }
        }
        mut r = c
    }
}

// Read a quoted string and append its bytes and a terminating zero to the
// string table.  Returns the offset of the string in the table.
fn scan_string() (r: i64)
{
    let start: i64 = 0
    let c: i64 = 0
    mut start = g_strs_pos
    if skip_char('"') == 0 {
        mut r = fail("expected a string in double quotes")
    } else {
        mut c = string_byte()
        while c >= 0 {
            mut r = str8(c)
            mut c = string_byte()
        }
        mut r = str8(0)
    }
    mut r = start
}

// The slot of the local named by the last word, or -1.
fn local_find() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let same: i64 = 0
    let lp: i64 = 0
    mut r = 0 - 1
    mut i = g_loc_base
    while i < g_loc_n {
        if __mem_load(g_loc_len + i * 8) == g_wl {
            mut lp = __mem_load(g_loc_ptr + i * 8)
            mut same = 1
            mut j = 0
            while j < g_wl {
                if __byte_load(g_src, lp + j) != __byte_load(g_src, g_ws + j) {
                    mut same = 0
                    mut j = g_wl
                }
                mut j = j + 1
            }
            if same == 1 {
                mut r = i - g_loc_base
                mut i = g_loc_n
            }
        }
        mut i = i + 1
    }
}

// The operand of a branch: a label of the current function.  Returns its
// code offset.  A label further down is not known in phase 1, where the
// value is not used.
fn label_operand() (r: i64)
{
    let idx: i64 = 0
    mut r = 0
    if scan_word() == 0 {
        mut r = fail("expected a label")
        mut r = 0
    } else {
        mut idx = sym_find(3, g_scope, g_ws, g_wl)
        if idx < 0 {
            if g_emit == 1 {
                mut r = fail_word("unknown label")
            }
            mut r = 0
        } else {
            mut r = __mem_load(g_sym_val + idx * 8)
        }
    }
}

// The number of the external function named by len bytes at ptr; the
// name is added on first use.  External functions are the ones an object
// file calls and does not define.
fn ext_index(ptr: i64, len: i64) (r: i64)
{
    let idx: i64 = 0
    mut idx = sym_find(4, 0, ptr, len)
    if idx < 0 {
        mut idx = sym_add(4, 0, ptr, len)
        if idx >= 0 {
            __mem_store(g_sym_val + idx * 8, g_ext_n)
            __mem_store(g_ext_sym + g_ext_n * 8, idx)
            mut g_ext_n = g_ext_n + 1
        }
    }
    mut r = 0
    if idx >= 0 {
        mut r = __mem_load(g_sym_val + idx * 8)
    }
}

// The operand "@NAME" of call and push_fn.  Returns the code offset of
// the function.  For a function this file does not define, g_ext is set
// to its external number when an object file is written, and to the
// number of its .extern line for a WebAssembly module; for bytecode that
// is an error.
fn function_operand() (r: i64)
{
    let idx: i64 = 0
    mut r = 0
    mut g_ext = 0 - 1
    mut g_cext = 0 - 1
    mut g_fn_idx = 0 - 1
    if scan_at_name() > 0 {
        // With the C library a function of an .extern line is one of C.
        // The lines are read in phase 0 then, so that both phases agree
        // (a call of C has another size).
        if g_libc == 1 {
            mut idx = sym_find(5, 0, g_ws, g_wl)
            if idx >= 0 {
                mut g_cext = __mem_load(g_sym_val + idx * 8)
            }
        }
        if g_cext < 0 {
            mut idx = sym_find(2, 0, g_ws, g_wl)
            if idx >= 0 {
                mut g_fn_idx = idx
                mut r = __mem_load(g_sym_val + idx * 8)
            } else {
                if g_emit == 1 {
                    if g_fmt == FMT_OBJECT {
                        mut g_ext = ext_index(g_ws, g_wl)
                    } else {
                        if is_web() == 1 {
                            mut g_ext = host_operand()
                        } else {
                            mut r = fail_word("unknown function")
                        }
                    }
                    mut r = 0
                }
            }
        }
    }
}

// A small count: the number of arguments of a call.
fn count_operand() (r: i64)
{
    let n: i64 = 0
    mut n = scan_int()
    if n < 0 {
        mut r = fail("the argument count must be 0 to 255")
        mut n = 0
    }
    if n > 255 {
        mut r = fail("the argument count must be 0 to 255")
        mut n = 0
    }
    mut r = n
}

// Read the operands of instruction op into g_a (a number, a slot, a code
// offset or a builtin number), g_b (an argument count) and g_ext.
fn read_operands(op: i64) (r: i64)
{
    let idx: i64 = 0
    mut g_a = 0
    mut g_b = 0
    mut g_ext = 0 - 1
    mut g_fn_idx = 0 - 1
    if op == INS_PUSH_I64 { mut g_a = scan_int() }
    if op == INS_PUSH_STR { mut g_a = scan_string() }
    if op == INS_PUSH_FN { mut g_a = function_operand() }
    if op == INS_PUSH_FN_NAME { mut g_a = function_operand() }
    if op == INS_CALL {
        mut g_a = function_operand()
        mut g_b = count_operand()
    }
    if op == INS_CALL_BUILTIN {
        mut r = scan_word()
        mut g_a = builtin_id()
        if g_a < 0 {
            // not a name: a number is accepted for builtins without one
            mut g_lp = g_ws
            mut g_a = scan_int()
        }
        mut g_b = count_operand()
    }
    if op == INS_CALL_PTR { mut g_b = count_operand() }
    if op >= INS_RETN {
        if op <= INS_PUSH_RETN {
            // retn N: N words, 3 to 8; push_retn K: the word K, 2 to 8
            mut g_a = scan_int()
            if g_a < 2 + (88 - op) || g_a > 8 {
                if op == INS_RETN {
                    mut r = fail("retn returns 3 to 8 words (ret2 two)")
                } else {
                    mut r = fail("push_retn takes the word 2 to 8 of the results")
                }
                mut g_a = 8
            }
        }
    }
    if op == INS_SYSCALL {
        // the number of arguments; the call number is below them
        mut g_b = count_operand()
        if g_b > 6 {
            mut r = fail("a system call takes at most 6 arguments")
            mut g_b = 6
        }
    }
    if mem_type(op) >= 0 {
        // an offset may follow; it is added to the address
        if at_end() == 0 {
            mut g_a = scan_int()
            if g_a > 2147483647 {
                mut r = fail("the offset must fit in 32 bits")
                mut g_a = 0
            }
            if g_a < 0 - 2147483648 {
                mut r = fail("the offset must fit in 32 bits")
                mut g_a = 0
            }
        }
    }
    if op >= INS_PUSH_LOCAL {
        if op <= INS_POP_LOCAL {
            if scan_word() == 0 {
                mut r = fail("expected the name of a local")
            } else {
                mut g_a = local_find()
                if g_a < 0 {
                    mut r = fail_word("unknown local")
                    mut g_a = 0
                }
            }
        }
    }
    if op >= INS_PUSH_GLOBAL {
        if op <= INS_POP_GLOBAL {
            if scan_at_name() > 0 {
                mut idx = sym_find(1, 0, g_ws, g_wl)
                if idx < 0 {
                    mut r = fail_word("unknown global")
                } else {
                    mut g_a = __mem_load(g_sym_val + idx * 8)
                }
            }
        }
    }
    if op >= INS_BR {
        if op <= INS_BR_IFZ { mut g_a = label_operand() }
    }
    if op == INS_I32X8_ROTL {
        mut g_a = scan_int()
        if g_a < 1 || g_a > 31 {
            mut r = fail("i32x8.rotl takes a number from 1 to 31")
            mut g_a = 1
        }
    }
    if vec_mem_op(op) == 1 {
        // an offset may follow, as for the memory instructions
        if at_end() == 0 {
            mut g_a = scan_int()
            if g_a > 2147483647 {
                mut r = fail("the offset must fit in 32 bits")
                mut g_a = 0
            }
            if g_a < 0 - 2147483648 {
                mut r = fail("the offset must fit in 32 bits")
                mut g_a = 0
            }
        }
    }
    mut r = 0
}

// === Bytecode ===

// Write one instruction as bytecode.
fn bc_ins(op: i64) (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if op == INS_PUSH_I64 {
        mut r = code8(1)
        mut r = code64(g_a)
        mut done = 1
    }
    if op == INS_PUSH_FN {
        mut r = code8(1)
        mut r = code64(g_a)
        mut done = 1
    }
    if op == INS_PUSH_STR {
        mut r = code8(3)
        mut r = code32(g_a)
        mut done = 1
    }
    if op == INS_CALL {
        mut r = code8(96)
        mut r = code32(g_a)
        mut r = code8(g_b)
        mut done = 1
    }
    if op == INS_CALL_BUILTIN {
        mut r = code8(97)
        mut r = code8(g_a)
        mut r = code8(g_b)
        mut done = 1
    }
    if op == INS_CALL_PTR {
        mut r = code8(98)
        mut r = code8(g_b)
        mut done = 1
    }
    if op == INS_SYSCALL {
        mut r = code8(99)
        mut r = code8(g_b)
        mut done = 1
    }
    if op >= INS_RETN {
        if op <= INS_PUSH_RETN {
            mut r = code8(op)
            mut r = code8(g_a)
            mut done = 1
        }
    }
    if mem_type(op) >= 0 {
        // LOAD_PTR or STORE_PTR, the type (see mem_type), the offset
        if (op & 1) == 1 {
            mut r = code8(70)
        } else {
            mut r = code8(71)
        }
        mut r = code8(mem_type(op))
        mut r = code32(g_a)
        mut done = 1
    }
    if op >= INS_PUSH_LOCAL {
        if op <= INS_POP_GLOBAL {
            mut r = code8(op)
            mut r = code16(g_a)
            mut done = 1
        }
    }
    if op >= INS_BR {
        if op <= INS_BR_IFZ {
            mut r = code8(op)
            mut r = code32(g_a)
            mut done = 1
        }
    }
    if done == 0 {
        mut r = code8(op)
    }
    mut r = 0
}

// The bytecode in front of the functions: one store for every global
// that starts with a value other than 0, then the branch to main.
fn bc_start() (r: i64)
{
    let i: i64 = 0
    let v: i64 = 0
    let idx: i64 = 0
    mut i = 0
    while i < g_glob_n {
        mut v = __mem_load(g_glob_val + i * 8)
        if v != 0 {
            mut r = code8(1)
            mut r = code64(v)
            mut r = code8(67)
            mut r = code16(i)
        }
        mut i = i + 1
    }
    mut r = code8(80)
    mut idx = main_symbol()
    if idx < 0 {
        mut r = code32(0)
    } else {
        mut r = code32(__mem_load(g_sym_val + idx * 8))
    }
    mut r = 0
}

// === Machine code: common ===
//
// The code writers of this part and the two after it keep the DFVM stack
// on the machine stack.  They write the coroutines and every .func that
// is no register function (see "Register functions", which keep their
// values in registers and are called the same way).  The layout of a
// function, on both processors:
//
//   - A call pushes the arguments (first one first) and calls.  The
//     called function copies them into its slots, returns its result in
//     the first result register (x0, rax), and the caller removes the
//     arguments and pushes the result.
//   - The slots are in the frame below the frame pointer and are zero at
//     the start of the function.
//   - One register (x19, rbx) points at the data of the object file: the
//     globals, 8 bytes each, followed by the strings.  Every function
//     loads it on entry and restores the caller's value on return, so
//     functions of different object files can call each other.

// Note a relocation at the current code position (phase 2).  kind: 1 = a
// call of external function number sym; 2 = the address of the data, first
// instruction; 3 = the address of the data, second instruction (aarch64).
fn reloc(kind: i64, sym: i64) (r: i64)
{
    if g_emit == 1 {
        if g_rel_n >= 1048576 {
            mut r = fail("too many relocations (limit 1048576)")
        } else {
            __mem_store(g_rel_off + g_rel_n * 8, g_code_pos)
            __mem_store(g_rel_kind + g_rel_n * 8, kind)
            __mem_store(g_rel_sym + g_rel_n * 8, sym)
            mut g_rel_n = g_rel_n + 1
        }
    }
    mut r = 0
}

// The frame size of the function being read: its slots, rounded up to a
// multiple of 16 bytes.  Known from phase 1; phase 1 itself uses 0.
fn frame_size() (r: i64)
{
    let n: i64 = 0
    mut n = 0
    if g_emit == 1 {
        mut n = __mem_load(g_fn_slots + g_scope * 8)
    }
    mut r = ((n + 1) / 2) * 16
}

// The number of parameters of the function being read.  In phase 1 the
// ones read so far.
fn param_count() (r: i64)
{
    mut r = g_par_n
    if g_emit == 1 {
        mut r = __mem_load(g_fn_params + g_scope * 8)
    }
}

// Report an instruction the object back end cannot translate yet.
fn nat_unsupported(what: string) (r: i64)
{
    mut r = put(2, g_in_path)
    mut r = put(2, ":")
    mut r = put_num(2, g_line)
    mut r = put(2, ": error: ")
    mut r = put(2, what)
    if g_fmt == FMT_RUN {
        mut r = put(2, " is not supported by --run yet")
    } else {
        if g_fmt == FMT_EXEC {
            mut r = put(2, " is not supported by --exec yet")
        } else {
            mut r = put(2, " is not supported in object files yet")
        }
    }
    mut r = put_nl(2)
    mut g_errors = g_errors + 1
    mut r = 0
}

// === The systems ===
//
// What this program knows about the kernels it writes code for is in this
// part: the number of every system call (os_nr), the values that differ
// between the systems (os_value), and how the system calls that DFVM
// assembly has by name are made (os_call).  The code writers of the two
// processors further down take all of it from here, so a new system is a
// new column in these tables, the way a system call is made (see
// a64_syscall and x64_syscall) and its file format.

// One of four values: for macOS, for Linux on aarch64, for Linux on
// x86-64, and for FreeBSD (the same on both processors).
fn os_pick(macos: i64, linux_a64: i64, linux_x64: i64, freebsd: i64) (r: i64)
{
    mut r = macos
    if g_os == OS_LINUX {
        mut r = linux_a64
        if g_isa == ISA_X86_64 {
            mut r = linux_x64
        }
    }
    if g_os == OS_FREEBSD {
        mut r = freebsd
    }
}

// The number of a system call on the target.  The calls have numbers of
// this program's own:
//    1 read         2 write        3 open         4 close
//    5 exit         6 unlink       7 mmap         8 munmap
//    9 mprotect    10 lseek       11 socket      12 bind
//   13 listen      14 accept      15 connect     16 sendto
//   17 recvfrom    18 setsockopt  19 getsockopt  20 poll
//   21 fcntl
// and for threads (see "Threads and atomics"):
//   22 the number of processors: sysctl (macOS, FreeBSD),
//      sched_getaffinity (Linux)
//   23 wait on a word: ulock_wait (macOS), futex (Linux), _umtx_op
//      (FreeBSD)
//   24 wake the threads waiting on a word: ulock_wake, futex, _umtx_op
//   25 let other threads run: swtch_pri (macOS), sched_yield
//   26 start a thread: mach_msg2 (macOS, to send thread_create_running
//      to the kernel), clone (Linux), thr_new (FreeBSD)
//   27 task_self, 28 mach_reply_port, 29 mach_port_deallocate, 30
//      mach_port_mod_refs: the Mach calls of macOS that thread_start needs
//   31 writev (the print routines: a line in one piece of output)
//   32 clock_gettime (clock_ns on x86-64; aarch64 reads the counter of
//      the processor and makes no system call; macOS has no such call)
//   33 socketpair
//   34 getpeername
//   35 gettimeofday (macOS; the others take clock_gettime of 32)
//   36 getentropy (macOS), getrandom (Linux, FreeBSD)
//   37 fsync (macOS takes fcntl with F_FULLFSYNC)
//   38 ftruncate
//   39 getrusage
//   40 sigaction (rt_sigaction on Linux), 41 sigaltstack, 42 getpid,
//      43 kill and 44 sigprocmask (rt_sigprocmask on Linux), for the
//      handler of crashes (see "Lines and crashes")
//   45 fork (clone on Linux on aarch64)
//   46 execve
//   47 wait4
//   48 dup2 (dup3 on Linux on aarch64)
// Linux on aarch64 has no open, unlink and poll: the numbers there are
// those of openat, unlinkat and ppoll, which take other arguments (see
// os_call).  The Mach calls of macOS have negative numbers.  Exit (5)
// ends the whole program, all its threads: on Linux it is exit_group.
fn os_nr(call: i64) (r: i64)
{
    mut r = 0
    if call == SYS_READ { mut r = os_pick(3, 63, 0, 3) }
    if call == SYS_WRITE { mut r = os_pick(4, 64, 1, 4) }
    if call == SYS_OPEN { mut r = os_pick(5, 56, 2, 5) }
    if call == SYS_CLOSE { mut r = os_pick(6, 57, 3, 6) }
    if call == SYS_EXIT { mut r = os_pick(1, 94, 231, 1) }
    if call == SYS_UNLINK { mut r = os_pick(10, 35, 87, 10) }
    if call == SYS_MMAP { mut r = os_pick(197, 222, 9, 477) }
    if call == SYS_MUNMAP { mut r = os_pick(73, 215, 11, 73) }
    if call == SYS_MPROTECT { mut r = os_pick(74, 226, 10, 74) }
    if call == SYS_LSEEK { mut r = os_pick(199, 62, 8, 478) }
    if call == SYS_SOCKET { mut r = os_pick(97, 198, 41, 97) }
    if call == SYS_BIND { mut r = os_pick(104, 200, 49, 104) }
    if call == SYS_LISTEN { mut r = os_pick(106, 201, 50, 106) }
    if call == SYS_ACCEPT { mut r = os_pick(30, 202, 43, 30) }
    if call == SYS_CONNECT { mut r = os_pick(98, 203, 42, 98) }
    if call == SYS_SENDTO { mut r = os_pick(133, 206, 44, 133) }
    if call == SYS_RECVFROM { mut r = os_pick(29, 207, 45, 29) }
    if call == SYS_SETSOCKOPT { mut r = os_pick(105, 208, 54, 105) }
    if call == SYS_GETSOCKOPT { mut r = os_pick(118, 209, 55, 118) }
    if call == SYS_POLL { mut r = os_pick(230, 73, 7, 209) }
    if call == SYS_FCNTL { mut r = os_pick(92, 25, 72, 92) }
    if call == SYS_CPU_COUNT { mut r = os_pick(202, 123, 204, 202) }
    if call == SYS_WAIT { mut r = os_pick(515, 98, 202, 454) }
    if call == SYS_WAKE { mut r = os_pick(516, 98, 202, 454) }
    if call == SYS_YIELD { mut r = os_pick(0 - 59, 124, 24, 331) }
    if call == SYS_THREAD_START { mut r = os_pick(0 - 47, 220, 56, 455) }
    if call == SYS_TASK_SELF { mut r = 0 - 28 }
    if call == SYS_MACH_REPLY_PORT { mut r = 0 - 26 }
    if call == SYS_MACH_PORT_DEALLOCATE { mut r = 0 - 18 }
    if call == SYS_MACH_PORT_MOD_REFS { mut r = 0 - 19 }
    if call == SYS_WRITEV { mut r = os_pick(121, 66, 20, 121) }
    if call == SYS_CLOCK_GETTIME { mut r = os_pick(0, 113, 228, 232) }
    if call == SYS_SOCKETPAIR { mut r = os_pick(135, 199, 53, 135) }
    if call == SYS_GETPEERNAME { mut r = os_pick(31, 205, 52, 31) }
    if call == SYS_GETTIMEOFDAY { mut r = os_pick(116, 169, 96, 116) }
    if call == SYS_GETENTROPY { mut r = os_pick(500, 278, 318, 563) }
    if call == SYS_FSYNC { mut r = os_pick(95, 82, 74, 95) }
    if call == SYS_FTRUNCATE { mut r = os_pick(201, 46, 77, 480) }
    if call == SYS_GETRUSAGE { mut r = os_pick(117, 165, 98, 117) }
    if call == SYS_SIGACTION { mut r = os_pick(46, 134, 13, 416) }
    if call == SYS_SIGALTSTACK { mut r = os_pick(53, 132, 131, 53) }
    if call == SYS_GETPID { mut r = os_pick(20, 172, 39, 20) }
    if call == SYS_KILL { mut r = os_pick(37, 129, 62, 37) }
    if call == SYS_SIGPROCMASK { mut r = os_pick(48, 135, 14, 340) }
    if call == SYS_FORK { mut r = os_pick(2, 220, 57, 2) }
    if call == SYS_EXECVE { mut r = os_pick(59, 221, 59, 59) }
    if call == SYS_WAIT4 { mut r = os_pick(7, 260, 61, 7) }
    if call == SYS_DUP2 { mut r = os_pick(90, 24, 33, 90) }
}

// A value that the systems do not agree on:
//   1  the flags of mmap for new memory (MAP_PRIVATE | MAP_ANON)
//   2  the flags of open for a new file that is written
//      (O_WRONLY | O_CREAT | O_TRUNC)
//   3  the flag O_NONBLOCK of fcntl
//   4  the first two bytes of the address of an IPv4 socket, as a number:
//      the family (2) in two bytes on Linux, the length (16) and the
//      family in one byte each on macOS and FreeBSD
fn os_value(what: i64) (r: i64)
{
    mut r = 0
    if what == 1 { mut r = os_pick(4098, 34, 34, 4098) }
    if what == 2 { mut r = os_pick(1537, 577, 577, 1537) }
    if what == 3 { mut r = os_pick(4, 2048, 2048, 4) }
    if what == 4 { mut r = os_pick(528, 2, 2, 528) }
}

// 1 when the kernel of the target reports a failed system call with the
// carry flag and a positive error number (macOS, FreeBSD), 0 when the
// result itself is the negative error number (Linux).  The code writers
// negate the result when the carry flag is set, so that a failed call has
// a negative result on every system.
fn os_carry() (r: i64)
{
    mut r = 1
    if g_os == OS_LINUX {
        mut r = 0
    }
}

// The system call of the builtin being written (os_call sets these):
// g_oc_call is the call (a number of os_nr), g_oc_args the number of
// arguments of the builtin, g_oc_n the number of arguments of the system
// call.  Argument i of the system call is argument g_oc_src[i] of the
// builtin or, when that is -1, the number g_oc_val[i].
let g_oc_call: i64 = 0
let g_oc_args: i64 = 0
let g_oc_n: i64 = 0
let g_oc_src: i64 = 0
let g_oc_val: i64 = 0

// Argument pos of the system call is argument i of the builtin.
fn oc_arg(pos: i64, i: i64) (r: i64)
{
    __mem_store(g_oc_src + pos * 8, i)
    if g_oc_n <= pos {
        mut g_oc_n = pos + 1
    }
    mut r = 0
}

// Argument pos of the system call is the number v.
fn oc_num(pos: i64, v: i64) (r: i64)
{
    __mem_store(g_oc_src + pos * 8, 0 - 1)
    __mem_store(g_oc_val + pos * 8, v)
    if g_oc_n <= pos {
        mut g_oc_n = pos + 1
    }
    mut r = 0
}

// The system call "call" with the n arguments of the builtin as its
// arguments, in their order.
fn oc_plain(call: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut g_oc_call = call
    mut g_oc_args = n
    mut g_oc_n = 0
    mut i = 0
    while i < n {
        mut r = oc_arg(i, i)
        mut i = i + 1
    }
    mut r = 0
}

// Linux on aarch64 has openat and unlinkat in place of open and unlink.
// They take a directory in front of the path: -100 (AT_FDCWD) is the
// directory the program runs in, which makes them the same calls.
fn oc_at() (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if g_os == OS_LINUX {
        if g_isa == ISA_AARCH64 {
            mut i = g_oc_n
            while i > 0 {
                __mem_store(g_oc_src + i * 8, __mem_load(g_oc_src + (i - 1) * 8))
                __mem_store(g_oc_val + i * 8, __mem_load(g_oc_val + (i - 1) * 8))
                mut i = i - 1
            }
            mut g_oc_n = g_oc_n + 1
            mut r = oc_num(0, 0 - 100)
            mut r = 1
        }
    }
}

// The system calls that DFVM assembly has by name: the builtins 50 to 67,
// 74, 76, 77, 169 to 173 and 177 to 180.
// Sets how builtin bid is made on the target (g_oc_*) and returns 1, or
// returns 0 when bid is not one of them.  What each one does is in
// dfvm/ASSEMBLY.md.
fn os_call(bid: i64) (r: i64)
{
    mut r = 1
    if bid < BI_OS_READ { mut r = 0 }
    if bid > BI_SOCKET_GETSOCKOPT { mut r = 0 }
    // os_read(fd, buffer, size), os_write(fd, buffer, size)
    if bid == BI_OS_READ { mut r = oc_plain(SYS_READ, 3)  mut r = 1 }
    if bid == BI_OS_WRITE { mut r = oc_plain(SYS_WRITE, 3)  mut r = 1 }
    if bid == BI_OS_OPEN {
        // os_open(path, access): open(path, access, 0).  The access is 0
        // to read, 1 to write and 2 for both, on every system.
        mut r = oc_plain(SYS_OPEN, 2)
        mut r = oc_num(2, 0)
        mut r = oc_at()
        mut r = 1
    }
    if bid == BI_OS_CREATE {
        // os_create(path, mode): open(path, O_WRONLY | O_CREAT | O_TRUNC,
        // mode)
        mut r = oc_plain(SYS_OPEN, 2)
        mut r = oc_num(1, os_value(2))
        mut r = oc_arg(2, 1)
        mut r = oc_at()
        mut r = 1
    }
    // os_close(fd)
    if bid == BI_OS_CLOSE { mut r = oc_plain(SYS_CLOSE, 1)  mut r = 1 }
    if bid == BI_OS_UNLINK {
        // os_unlink(path); unlinkat takes flags behind the path
        mut r = oc_plain(SYS_UNLINK, 1)
        if oc_at() == 1 {
            mut r = oc_num(2, 0)
        }
        mut r = 1
    }
    // os_exit(status), os_mprotect(address, size, protection),
    // os_seek(fd, offset, from)
    if bid == BI_OS_EXIT { mut r = oc_plain(SYS_EXIT, 1)  mut r = 1 }
    if bid == BI_OS_MPROTECT { mut r = oc_plain(SYS_MPROTECT, 3)  mut r = 1 }
    if bid == BI_OS_SEEK { mut r = oc_plain(SYS_LSEEK, 3)  mut r = 1 }
    // socket_create(family, kind, protocol), socket_bind(fd, address,
    // size), socket_listen(fd, waiting)
    if bid == BI_SOCKET_CREATE { mut r = oc_plain(SYS_SOCKET, 3)  mut r = 1 }
    if bid == BI_SOCKET_BIND { mut r = oc_plain(SYS_BIND, 3)  mut r = 1 }
    if bid == BI_SOCKET_LISTEN { mut r = oc_plain(SYS_LISTEN, 2)  mut r = 1 }
    if bid == BI_SOCKET_ACCEPT {
        // socket_accept(fd): accept(fd, 0, 0), the address of the other
        // side is not asked for
        mut r = oc_plain(SYS_ACCEPT, 1)
        mut r = oc_num(1, 0)
        mut r = oc_num(2, 0)
        mut r = 1
    }
    // socket_connect(fd, address, size)
    if bid == BI_SOCKET_CONNECT { mut r = oc_plain(SYS_CONNECT, 3)  mut r = 1 }
    if bid == BI_SOCKET_SEND {
        // socket_send(fd, buffer, size, flags): sendto with no address
        mut r = oc_plain(SYS_SENDTO, 4)
        mut r = oc_num(4, 0)
        mut r = oc_num(5, 0)
        mut r = 1
    }
    if bid == BI_SOCKET_RECV {
        // socket_recv(fd, buffer, size, flags): recvfrom with no address
        mut r = oc_plain(SYS_RECVFROM, 4)
        mut r = oc_num(4, 0)
        mut r = oc_num(5, 0)
        mut r = 1
    }
    // socket_setsockopt(fd, level, name, value, size) and
    // socket_getsockopt(fd, level, name, value, size address)
    if bid == BI_SOCKET_SETSOCKOPT { mut r = oc_plain(SYS_SETSOCKOPT, 5)  mut r = 1 }
    if bid == BI_SOCKET_GETSOCKOPT { mut r = oc_plain(SYS_GETSOCKOPT, 5)  mut r = 1 }
    if bid == BI_OS_MAP_FILE {
        // os_map_file(fd, size): mmap(0, size, PROT_READ, MAP_PRIVATE, fd,
        // 0).  PROT_READ is 1 and MAP_PRIVATE is 2 on every system.
        mut r = oc_plain(SYS_MMAP, 0)
        mut g_oc_args = 2
        mut r = oc_num(0, 0)
        mut r = oc_arg(1, 1)
        mut r = oc_num(2, 1)
        mut r = oc_num(3, 2)
        mut r = oc_arg(4, 0)
        mut r = oc_num(5, 0)
        mut r = 1
    }
    // socket_pair(family, kind, protocol, address of two 4-byte
    // descriptors): socketpair
    if bid == BI_SOCKET_PAIR { mut r = oc_plain(SYS_SOCKETPAIR, 4)  mut r = 1 }
    // socket_peername(fd, address, address of its 4-byte size):
    // getpeername
    if bid == BI_SOCKET_PEERNAME { mut r = oc_plain(SYS_GETPEERNAME, 3)  mut r = 1 }
    if bid == BI_OS_TIME {
        // os_time(address): the time of day into the 16 bytes at the
        // address.  gettimeofday(address, 0, 0) on macOS, the
        // microseconds in 4 bytes at +8: the system call of XNU writes
        // mach_absolute_time to its third argument when that is not 0, so
        // it must be 0, not what the register holds; clock_gettime(
        // CLOCK_REALTIME, address) elsewhere, the nanoseconds at +8.
        // CLOCK_REALTIME is 0 on both.
        if g_os == OS_MACOS {
            mut r = oc_plain(SYS_GETTIMEOFDAY, 1)
            mut r = oc_num(1, 0)
            mut r = oc_num(2, 0)
        } else {
            mut r = oc_plain(SYS_CLOCK_GETTIME, 0)
            mut g_oc_args = 1
            mut r = oc_num(0, 0)
            mut r = oc_arg(1, 0)
        }
        mut r = 1
    }
    if bid == BI_OS_ENTROPY {
        // os_entropy(address, size): at most 256 random bytes of the
        // kernel.  getentropy(address, size) on macOS gives 0,
        // getrandom(address, size, 0) gives the size.
        mut r = oc_plain(SYS_GETENTROPY, 2)
        if g_os != OS_MACOS { mut r = oc_num(2, 0) }
        mut r = 1
    }
    if bid == BI_OS_SYNC {
        // os_sync(fd): what was written to the file goes to the disk.
        // On macOS fcntl(fd, F_FULLFSYNC, 0), which has the disk write
        // its cache too; fsync(fd) elsewhere.
        if g_os == OS_MACOS {
            mut r = oc_plain(SYS_FCNTL, 1)
            mut r = oc_num(1, 51)
            mut r = oc_num(2, 0)
        } else {
            mut r = oc_plain(SYS_FSYNC, 1)
        }
        mut r = 1
    }
    // os_truncate(fd, size): ftruncate
    if bid == BI_OS_TRUNCATE { mut r = oc_plain(SYS_FTRUNCATE, 2)  mut r = 1 }
    if bid == BI_OS_RUSAGE {
        // os_rusage(address): getrusage(RUSAGE_SELF, address), 144 bytes
        // on every system (RUSAGE_SELF is 0)
        mut r = oc_plain(SYS_GETRUSAGE, 0)
        mut g_oc_args = 1
        mut r = oc_num(0, 0)
        mut r = oc_arg(1, 0)
        mut r = 1
    }
    if bid == BI_OS_FORK {
        // os_fork(): a new process, a copy of this one with one thread.
        // fork(); on Linux on aarch64 clone(SIGCHLD, 0, 0, 0, 0), SIGCHLD
        // being 17.  The new process gets 0: on macOS a64_syscall makes
        // it so (the kernel tells the new process by x1).
        mut r = oc_plain(SYS_FORK, 0)
        if g_os == OS_LINUX {
            if g_isa == ISA_AARCH64 {
                mut r = oc_num(0, 17)
                mut r = oc_num(1, 0)
                mut r = oc_num(2, 0)
                mut r = oc_num(3, 0)
                mut r = oc_num(4, 0)
            }
        }
        mut r = 1
    }
    // os_exec(path, arguments, environment): execve, which comes back
    // only when it fails
    if bid == BI_OS_EXEC { mut r = oc_plain(SYS_EXECVE, 3)  mut r = 1 }
    if bid == BI_OS_WAIT {
        // os_wait(process, address of 4 bytes): wait4(process, address,
        // 0, 0), the status as the kernel writes it
        mut r = oc_plain(SYS_WAIT4, 2)
        mut r = oc_num(2, 0)
        mut r = oc_num(3, 0)
        mut r = 1
    }
    if bid == BI_OS_DUP2 {
        // os_dup2(file, to): dup2; dup3(file, to, 0) on Linux on aarch64
        mut r = oc_plain(SYS_DUP2, 2)
        if g_os == OS_LINUX {
            if g_isa == ISA_AARCH64 {
                mut r = oc_num(2, 0)
            }
        }
        mut r = 1
    }
    if bid >= BI_THREAD_WAIT {
        if bid <= BI_THREAD_YIELD {
            mut r = os_call_thread(bid)
        }
    }
}

// The system calls of thread_wait (87), thread_wake (88) and
// thread_yield (89), like os_call.  thread_wake on macOS is written by
// a64_par_builtin: its flags depend on the count (returns 0 here).
//   thread_wait(address, value): sleep while the 4 bytes at the address
//     hold the value.  ulock_wait(UL_COMPARE_AND_WAIT, address, value, no
//     time limit), futex(address, FUTEX_WAIT_PRIVATE, value, no time
//     limit), _umtx_op(address, UMTX_OP_WAIT_UINT_PRIVATE, value, 0, 0)
//   thread_wake(address, count): wake up to count threads that wait on
//     the address.  futex(address, FUTEX_WAKE_PRIVATE, count),
//     _umtx_op(address, UMTX_OP_WAKE_PRIVATE, count, 0, 0)
//   thread_yield(): swtch_pri(0) or sched_yield()
fn os_call_thread(bid: i64) (r: i64)
{
    mut r = 1
    if bid == BI_THREAD_WAIT {
        mut r = oc_plain(SYS_WAIT, 0)
        mut g_oc_args = 2
        if g_os == OS_MACOS {
            mut r = oc_num(0, 1)
            mut r = oc_arg(1, 0)
            mut r = oc_arg(2, 1)
            mut r = oc_num(3, 0)
        }
        if g_os == OS_LINUX {
            mut r = oc_arg(0, 0)
            mut r = oc_num(1, 128)
            mut r = oc_arg(2, 1)
            mut r = oc_num(3, 0)
        }
        if g_os == OS_FREEBSD {
            mut r = oc_arg(0, 0)
            mut r = oc_num(1, 15)
            mut r = oc_arg(2, 1)
            mut r = oc_num(3, 0)
            mut r = oc_num(4, 0)
        }
        mut r = 1
    }
    if bid == BI_THREAD_WAKE {
        mut r = oc_plain(SYS_WAKE, 0)
        mut g_oc_args = 2
        mut r = oc_arg(0, 0)
        mut r = oc_arg(2, 1)
        if g_os == OS_LINUX {
            mut r = oc_num(1, 129)
        }
        if g_os == OS_FREEBSD {
            mut r = oc_num(1, 16)
            mut r = oc_num(3, 0)
            mut r = oc_num(4, 0)
        }
        mut r = 1
        if g_os == OS_MACOS {
            mut r = 0
        }
    }
    if bid == BI_THREAD_YIELD {
        mut r = oc_plain(SYS_YIELD, 0)
        if g_os == OS_MACOS {
            mut r = oc_num(0, 0)
        }
        mut r = 1
    }
}

// The builtins 68 to 72 that are a number of the target: socket_inet
// (os_value 4), target_os (0 macOS, 1 Linux, 2 FreeBSD) and target_cpu
// (0 aarch64, 1 x86-64).  Returns 1 and sets g_oc_val[0] to the number,
// or returns 0 when bid is not one of them.
fn os_number(bid: i64) (r: i64)
{
    mut r = 0
    if bid == BI_SOCKET_INET {
        __mem_store(g_oc_val, os_value(4))
        mut r = 1
    }
    if bid == BI_TARGET_OS {
        __mem_store(g_oc_val, g_os)
        mut r = 1
    }
    if bid == BI_TARGET_CPU {
        __mem_store(g_oc_val, g_isa)
        mut r = 1
    }
}

// The error for a builtin that was given another number of arguments
// than the n it takes.
fn fail_count(n: i64) (r: i64)
{
    if n == 0 { mut r = fail("this builtin takes no arguments") }
    if n == 1 { mut r = fail("this builtin takes 1 argument") }
    if n == 2 { mut r = fail("this builtin takes 2 arguments") }
    if n == 3 { mut r = fail("this builtin takes 3 arguments") }
    if n == 4 { mut r = fail("this builtin takes 4 arguments") }
    if n == 5 { mut r = fail("this builtin takes 5 arguments") }
    mut r = 0
}

// === Machine code: aarch64 ===
//
// x0 and x1 hold operands, x9 to x14 are scratch, x19 points at the data,
// x29 is the frame pointer.  Every value on the DFVM stack takes 16 bytes
// of the machine stack, which keeps sp aligned as macOS requires.  x18 is
// never used: macOS reserves it.  x21 to x28 are never written here: a
// register function has its locals there (on x86-64 r13 to r15).

fn a64(w: i64) (r: i64)
{
    mut r = code32(w)
}

// Load the 64-bit constant v into register rd.
fn a64_imm(rd: i64, v: i64) (r: i64)
{
    let i: i64 = 0
    let chunk: i64 = 0
    let state: i64 = 0
    mut state = 0
    if v < 0 {
        if v >= 0 - 65536 {
            // movn rd, #(-v - 1)
            mut r = a64(0x92800000 | (((0 - v) - 1) << 5) | rd)
            mut state = 2
        }
    }
    if state == 0 {
        mut i = 0
        while i < 4 {
            mut chunk = (v >> (i * 16)) & 65535
            if chunk != 0 {
                if state == 0 {
                    // movz rd, #chunk, lsl #(16 * i)
                    mut r = a64(0xD2800000 | (i << 21) | (chunk << 5) | rd)
                    mut state = 1
                } else {
                    // movk rd, #chunk, lsl #(16 * i)
                    mut r = a64(0xF2800000 | (i << 21) | (chunk << 5) | rd)
                }
            }
            mut i = i + 1
        }
        if state == 0 {
            mut r = a64(0xD2800000 | rd)
        }
    }
    mut r = 0
}

// str x0, [sp, #-16]!
fn a64_push() (r: i64)
{
    mut r = a64(0xF81F0FE0)
}

// ldr x<rd>, [sp], #16
fn a64_pop(rd: i64) (r: i64)
{
    mut r = a64(0xF84107E0 | rd)
}

// Load x0 from a slot (store == 0) or store x0 into it (store == 1).
// Slot n is at x29 - 8 * (n + 1).
fn a64_slot(slot: i64, store: i64) (r: i64)
{
    let off: i64 = 0
    mut off = (slot + 1) * 8
    if off <= 256 {
        if store == 1 {
            // stur x0, [x29, #-off]
            mut r = a64(0xF8000000 | (((0 - off) & 511) << 12) | (29 << 5))
        } else {
            // ldur x0, [x29, #-off]
            mut r = a64(0xF8400000 | (((0 - off) & 511) << 12) | (29 << 5))
        }
    } else {
        // sub x9, x29, #off  (in two steps above 4095)
        mut r = a64(0xD1000000 | ((off & 4095) << 10) | (29 << 5) | 9)
        if off >= 4096 {
            mut r = a64(0xD1400000 | ((off >> 12) << 10) | (9 << 5) | 9)
        }
        if store == 1 {
            mut r = a64(0xF9000120)
        } else {
            mut r = a64(0xF9400120)
        }
    }
    mut r = 0
}

// Load x0 from a global (store == 0) or store x0 into it (store == 1).
fn a64_global(slot: i64, store: i64) (r: i64)
{
    if slot < 4096 {
        if store == 1 {
            // str x0, [x19, #8 * slot]
            mut r = a64(0xF9000260 | (slot << 10))
        } else {
            // ldr x0, [x19, #8 * slot]
            mut r = a64(0xF9400260 | (slot << 10))
        }
    } else {
        mut r = a64_imm(9, slot * 8)
        if store == 1 {
            // str x0, [x19, x9]
            mut r = a64(0xF8296A60)
        } else {
            // ldr x0, [x19, x9]
            mut r = a64(0xF8696A60)
        }
    }
    mut r = 0
}

// A branch of 26 bits (b: base 0x14000000, bl: base 0x94000000) to the
// code offset target.
fn a64_branch(base: i64, target: i64) (r: i64)
{
    let d: i64 = 0
    mut d = target - g_code_pos
    mut r = a64(base | ((d >> 2) & 67108863))
}

// cbz x0 (base 0xB4000000) or cbnz x0 (base 0xB5000000) to target, which
// must be within 1 MiB.
fn a64_cond_branch(base: i64, target: i64) (r: i64)
{
    let d: i64 = 0
    mut d = target - g_code_pos
    if g_emit == 1 {
        if d >= 1048576 {
            mut r = fail("the branch target is more than 1 MiB away")
        }
        if d < 0 - 1048576 {
            mut r = fail("the branch target is more than 1 MiB away")
        }
    }
    mut r = a64(base | (((d >> 2) & 524287) << 5))
}

// The address of the code at offset target, into x0.
fn a64_code_addr(target: i64) (r: i64)
{
    let d: i64 = 0
    // adr x0, . ; movz x9, #lo ; movk x9, #hi, lsl #16 ; add or sub
    mut d = target - g_code_pos
    mut r = a64(0x10000000)
    if d >= 0 {
        mut r = a64(0xD2800009 | ((d & 65535) << 5))
        mut r = a64(0xF2A00009 | (((d >> 16) & 65535) << 5))
        mut r = a64(0x8B090000)
    } else {
        mut d = 0 - d
        mut r = a64(0xD2800009 | ((d & 65535) << 5))
        mut r = a64(0xF2A00009 | (((d >> 16) & 65535) << 5))
        mut r = a64(0xCB090000)
    }
    mut r = 0
}

// === Coroutines ===
//
// A coroutine is a function written with .coro instead of .func.  It is
// stackless: what lives across a yield is kept in its frame, memory on
// the heap that coro_create (rt.coro_create in dfvm_rt.al) makes, and no
// machine stack survives a yield.  The frame:
//
//   +0   where to continue, 0 before the first resume
//   +8   the code address of the coroutine (its entry)
//   +16  1 when the coroutine has finished
//   +24  its result, or the value it yielded last
//   +32  why it waits: 0 it can run, 1 a full channel, 2 an empty one
//   +40  the channel it waits for
//   +48  two words for a scheduler (0 from coro_create, not written here)
//   +64  the port of its last yield_to
//   +72  its slots, the parameters first; then the number of values that
//        lay on its operand stack at the yield, and up to 16 of them
//
// The 8 bytes before the entry of a coroutine are its frame size (low
// half) and "CORO" (high half, 0x434F524F), which coro_create checks.
// To resume a coroutine is a plain call of its entry with x20 (r12) the
// frame: the entry copies the slots and the operand stack in from the
// frame and continues at +0.  A yield copies them out to the frame,
// stores where to continue and returns from that call.

// The number of slots of the function being read (0 while phase 1
// measures).
fn coro_slots() (r: i64)
{
    mut r = 0
    if g_emit == 1 {
        mut r = __mem_load(g_fn_slots + g_scope * 8)
        if r >= 65536 {
            mut r = fail("a coroutine has at most 65535 slots")
            mut r = 0
        }
    }
}

// 1 when the function being read is a coroutine.
fn is_coro() (r: i64)
{
    mut r = 0
    if g_scope > 0 {
        mut r = __mem_load(g_fn_coro + g_scope * 8)
    }
}

// The size of the frame of a coroutine with n slots.
fn coro_frame_size(n: i64) (r: i64)
{
    mut r = 72 + 8 * n + 8 + 8 * 16
}

// The end of a function: mov sp, x29 ; ldr x19, [sp, #16] ;
// ldp x29, x30, [sp], #32 ; ret
fn a64_epilogue() (r: i64)
{
    mut r = a64(0x910003BF)
    mut r = a64(0xF9400BF3)
    mut r = a64(0xA8C27BFD)
    mut r = a64(0xD65F03C0)
}

// The bytes a64_coro_save writes.
fn a64_coro_save_len() (r: i64)
{
    mut r = 28 * 4
}

// Suspend the coroutine (its value is at +24 already): copy the slots and
// the operand stack out to the frame, store where to continue and return
// to the side that resumed it.  The code goes on behind it when the
// coroutine is resumed.
fn a64_coro_save() (r: i64)
{
    let n: i64 = 0
    let frame: i64 = 0
    let at: i64 = 0
    mut at = g_code_pos
    mut n = coro_slots()
    mut frame = frame_size()
    // the slots: add x11, x20, #72 ; movz x10, #n ; sub x12, x29, #8 ;
    // loop: cbz x10, done ; ldr x9, [x12], #-8 ; str x9, [x11], #8 ;
    // sub x10, x10, #1 ; b loop ; done:
    mut r = a64(0x9101228B)
    mut r = a64(0xD280000A | (n << 5))
    mut r = a64(0xD10023AC)
    mut r = a64(0xB40000AA)
    mut r = a64(0xF85F8589)
    mut r = a64(0xF8008569)
    mut r = a64(0xD100054A)
    mut r = a64(0x17FFFFFC)
    // the operand stack, which starts at x29 - frame: sub x12, x29, #lo ;
    // sub x12, x12, #hi, lsl #12 ; mov x13, sp ; sub x10, x12, x13 ;
    // lsr x10, x10, #4 ; cmp x10, #16 ; b.ls ok ; brk #2 ;
    // ok: str x10, [x11], #8 ; loop: cbz x10, done ;
    // ldr x9, [x12, #-16]! ; str x9, [x11], #8 ; sub x10, x10, #1 ;
    // b loop ; done:
    mut r = a64(0xD10003AC | ((frame & 4095) << 10))
    mut r = a64(0xD140018C | (((frame >> 12) & 4095) << 10))
    mut r = a64(0x910003ED)
    mut r = a64(0xCB0D018A)
    mut r = a64(0xD344FD4A)
    mut r = a64(0xF100415F)
    mut r = a64(0x54000049)
    mut r = a64(0xD4200040)
    mut r = a64(0xF800856A)
    mut r = a64(0xB40000AA)
    mut r = a64(0xF85F0D89)
    mut r = a64(0xF8008569)
    mut r = a64(0xD100054A)
    mut r = a64(0x17FFFFFC)
    // adr x9, resumed ; str x9, [x20] ; return ; resumed:
    mut r = a64(0x100000C9)
    mut r = a64(0xF9000289)
    mut r = a64_epilogue()
    if g_code_pos - at != a64_coro_save_len() {
        mut r = fail("internal: the length of a64_coro_save")
    }
    mut r = 0
}

// The entry of a coroutine, behind the start of the function: the slots
// and the operand stack from the frame, then on at +0 (at the first
// resume, which finds 0 there, right here).
fn a64_coro_entry() (r: i64)
{
    let n: i64 = 0
    mut n = coro_slots()
    // add x11, x20, #72 ; movz x10, #n ; sub x12, x29, #8 ;
    // loop: cbz x10, done ; ldr x9, [x11], #8 ; str x9, [x12], #-8 ;
    // sub x10, x10, #1 ; b loop ; done:
    mut r = a64(0x9101228B)
    mut r = a64(0xD280000A | (n << 5))
    mut r = a64(0xD10023AC)
    mut r = a64(0xB40000AA)
    mut r = a64(0xF8408569)
    mut r = a64(0xF81F8589)
    mut r = a64(0xD100054A)
    mut r = a64(0x17FFFFFC)
    // ldr x10, [x11], #8 ; loop: cbz x10, done ; ldr x9, [x11], #8 ;
    // str x9, [sp, #-16]! ; sub x10, x10, #1 ; b loop ; done:
    mut r = a64(0xF840856A)
    mut r = a64(0xB40000AA)
    mut r = a64(0xF8408569)
    mut r = a64(0xF81F0FE9)
    mut r = a64(0xD100054A)
    mut r = a64(0x17FFFFFC)
    // ldr x9, [x20] ; cbz x9, start ; br x9 ; start:
    mut r = a64(0xF9400289)
    mut r = a64(0xB4000049)
    mut r = a64(0xD61F0120)
    mut r = 0
}

// coro_ret, and ret in a coroutine: the coroutine has finished with the
// value on top.  pop x0 ; str x0, [x20, #24] ; mov x9, #1 ;
// str x9, [x20, #16] ; return
fn a64_coro_end() (r: i64)
{
    mut r = a64_pop(0)
    mut r = a64(0xF9000E80)
    mut r = a64(0xD2800029)
    mut r = a64(0xF9000A89)
    mut r = a64_epilogue()
}

// The wait of a blocking channel builtin in a coroutine (kind 1 for a
// full channel, 2 for an empty one; the channel is at [sp + chan_off]):
// note why it waits, yield 0, and clear the note when it is resumed.
// The operand stack keeps the arguments across the yield.  8 + 28
// instructions.
fn a64_chan_wait(kind: i64, chan_off: i64) (r: i64)
{
    // mov x9, #kind ; str x9, [x20, #32] ; ldr x9, [sp, #chan_off] ;
    // str x9, [x20, #40] ; mov x0, #0 ; str x0, [x20, #24]
    mut r = a64(0xD2800009 | (kind << 5))
    mut r = a64(0xF9001289)
    mut r = a64(0xF94003E9 | ((chan_off / 8) << 10))
    mut r = a64(0xF9001689)
    mut r = a64(0xD2800000)
    mut r = a64(0xF9000E80)
    mut r = a64_coro_save()
    // str xzr, [x20, #32] ; str xzr, [x20, #40]
    mut r = a64(0xF900129F)
    mut r = a64(0xF900169F)
}

// The loop of chan_recv_b and chan_wait_recv in a coroutine, with the
// channel on top of the stack: yield (and wait) while rt.chan_can_recv
// gives -1.  It ends with the result of chan_can_recv in x0 and the
// channel still on the stack.
fn a64_chan_poll() (r: i64)
{
    let top: i64 = 0
    let out: i64 = 0
    mut top = g_code_pos
    mut r = a64(0xF94003E0)
    mut r = a64_push()
    mut r = a64_branch(0x94000000, rtl_function(95))
    mut r = a64(0x910043FF)
    mut r = a64(0xB100041F)
    mut out = g_code_pos + 4 + 8 * 4 + a64_coro_save_len() + 4
    mut r = a64_cond_branch(0x54000001, out)
    mut r = a64_chan_wait(2, 0)
    mut r = a64_branch(0x14000000, top)
    if g_code_pos != out {
        mut r = fail("internal: the length of a channel wait")
    }
}

// The builtins of coroutines that are machine code: coro_self,
// coro_switch, coro_create, yield_to and the blocking channel builtins;
// and alloca, which works on the stack too.  Returns 1 when g_a is one
// of them.  The other coroutine builtins are functions of the runtime
// written in alang (dfvm_rt.al).
fn a64_coro_builtin() (r: i64)
{
    let done: i64 = 0
    let top: i64 = 0
    let out: i64 = 0
    mut done = 0
    if g_a == BI_CORO_SELF {
        if g_b != 0 {
            mut r = fail("this builtin takes no arguments")
        }
        // str x20, [sp, #-16]!
        mut r = a64(0xF81F0FF4)
        mut done = 1
    }
    if g_a == BI_CORO_SWITCH {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // Run the coroutine c until its next yield or its end: a call of
        // its entry with x20 = c.  ldr x0, [sp] ; str x20, [sp, #-16]! ;
        // mov x20, x0 ; ldr x9, [x20, #8] ; blr x9 ; ldr x20, [sp], #16 ;
        // the result, 0: str xzr, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xF81F0FF4)
        mut r = a64(0xAA0003F4)
        mut r = a64(0xF9400689)
        mut r = a64(0xD63F0120)
        mut r = a64(0xF84107F4)
        mut r = a64(0xF90003FF)
        mut done = 1
    }
    if g_a == BI_YIELD_TO {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // yield_to(port, v): in a coroutine like yield v, with the port
        // at +64; its value is v.  pop x0 ; pop x1 ...
        mut r = a64_pop(0)
        mut r = a64_pop(1)
        if is_coro() == 1 {
            // str x1, [x20, #64] ; push v (the value of yield_to, kept
            // across the yield) ; str x0, [x20, #24] ; suspend
            mut r = a64(0xF9002281)
            mut r = a64_push()
            mut r = a64(0xF9000E80)
            mut r = a64_coro_save()
        } else {
            mut r = a64_push()
        }
        mut done = 1
    }
    if g_a == BI_CHAN_SEND_B {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        if is_coro() == 1 {
            // chan_send_b(c, v) in a coroutine: try chan_send until it
            // works, and wait while the channel is full.
            // loop: ldr x0, [sp, #16] ; push ; ldr x0, [sp, #16] ; push ;
            // bl rt.chan_send ; add sp, sp, #32 ; cbnz x0, done ;
            // wait ; b loop ; done: add sp, sp, #32 ; push
            mut top = g_code_pos
            mut r = a64(0xF9400BE0)
            mut r = a64_push()
            mut r = a64(0xF9400BE0)
            mut r = a64_push()
            mut r = a64_branch(0x94000000, rtl_function(18))
            mut r = a64(0x910083FF)
            mut out = g_code_pos + 4 + 8 * 4 + a64_coro_save_len() + 4
            mut r = a64_cond_branch(0xB5000000, out)
            mut r = a64_chan_wait(1, 16)
            mut r = a64_branch(0x14000000, top)
            if g_code_pos != out {
                mut r = fail("internal: the length of chan_send_b")
            }
            mut r = a64(0x910083FF)
            mut r = a64_push()
        } else {
            // a .func cannot wait (it has no frame to keep): chan_send
            mut r = a64_branch(0x94000000, rtl_function(18))
            mut r = a64(0x910083FF)
            mut r = a64_push()
        }
        mut done = 1
    }
    if g_a == BI_CHAN_RECV_B {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        if is_coro() == 1 {
            // chan_recv_b(c) in a coroutine: wait while the channel is
            // empty and not closed, then chan_recv.
            // loop: ldr x0, [sp] ; push ; bl rt.chan_can_recv ;
            // add sp, sp, #16 ; cmn x0, #1 ; b.ne ready ; wait ; b loop ;
            // ready: bl rt.chan_recv ; add sp, sp, #16 ; push
            mut r = a64_chan_poll()
        }
        // and in a .func, which cannot wait: chan_recv
        mut r = a64_branch(0x94000000, rtl_function(19))
        mut r = a64(0x910043FF)
        mut r = a64_push()
        mut done = 1
    }
    if g_a == BI_CHAN_WAIT_RECV {
        if is_coro() == 1 {
            // chan_wait_recv(c) in a coroutine: wait while the channel is
            // empty and not closed (the loop of chan_recv_b), then put
            // what chan_can_recv found in the place of c: str x0, [sp]
            if g_b != 1 {
                mut r = fail("this builtin takes 1 argument")
            }
            mut r = a64_chan_poll()
            mut r = a64(0xF90003E0)
            mut done = 1
        }
        // in a .func: rt.chan_wait_recv, which lets the thread sleep
    }
    if g_a == BI_IO_WAIT {
        if is_coro() == 1 {
            // io_wait(fd, events) in a coroutine: rt.io_ready polls the
            // descriptor without waiting; while it gives 0 it has noted
            // the wait at +32 and +40 of the frame, and the coroutine
            // yields 0 until the scheduler finds the descriptor ready.
            // loop: ldr x0, [sp, #16] ; push ; ldr x0, [sp, #16] ; push ;
            // bl rt.io_ready ; add sp, sp, #32 ; cbnz x0, done ;
            // mov x0, #0 ; str x0, [x20, #24] ; suspend ;
            // str xzr, [x20, #32] ; str xzr, [x20, #40] ; b loop ;
            // done: add sp, sp, #32 ; push
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            mut top = g_code_pos
            mut r = a64(0xF9400BE0)
            mut r = a64_push()
            mut r = a64(0xF9400BE0)
            mut r = a64_push()
            mut r = a64_branch(0x94000000, rtl_function(254))
            mut r = a64(0x910083FF)
            mut out = g_code_pos + 4 + 4 * 4 + a64_coro_save_len() + 4
            mut r = a64_cond_branch(0xB5000000, out)
            mut r = a64(0xD2800000)
            mut r = a64(0xF9000E80)
            mut r = a64_coro_save()
            mut r = a64(0xF900129F)
            mut r = a64(0xF900169F)
            mut r = a64_branch(0x14000000, top)
            if g_code_pos != out {
                mut r = fail("internal: the length of io_wait")
            }
            mut r = a64(0x910083FF)
            mut r = a64_push()
            mut done = 1
        }
        // in a .func: rt.io_wait, which lets the thread wait in poll
    }
    if g_a == BI_ALLOCA {
        // alloca: memory below the stack, which the function gives back
        // when it returns.  Values that lie on the stack at this point
        // would end up above that memory, so a program calls alloca with
        // nothing else on the stack.  A coroutine has no stack that
        // lives across a yield.
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        if is_coro() == 1 {
            mut r = fail("alloca cannot be used in a coroutine")
        }
        // pop x0 ; add x0, x0, #15 ; and x0, x0, #-16 ; sub sp, sp, x0 ;
        // mov x0, sp ; push
        mut r = a64_pop(0)
        mut r = a64(0x91003C00)
        mut r = a64(0x927CEC00)
        mut r = a64(0xCB2063FF)
        mut r = a64(0x910003E0)
        mut r = a64_push()
        mut done = 1
    }
    if g_a == BI_CORO_CREATE {
        if g_b == 0 {
            mut r = fail("coro_create takes the function of the coroutine and its arguments")
            mut g_b = 1
        }
        // rt.coro_create(the address of the last argument, the number of
        // arguments, 16 bytes a value)
        // mov x0, sp ; push
        mut r = a64(0x910003E0)
        mut r = a64_push()
        mut r = a64_imm(0, g_b - 1)
        mut r = a64_push()
        mut r = a64_imm(0, 16)
        mut r = a64_push()
        mut r = a64_branch(0x94000000, rtl_function(14))
        // add sp, sp, #48 ; add sp, sp, #(16 * count) ; push the coroutine
        mut r = a64(0x9100C3FF)
        mut r = a64(0x910003FF | ((g_b * 16) << 10))
        mut r = a64_push()
        mut done = 1
    }
    mut r = done
}

// The two-operand instructions: the operands are popped into x0 (first)
// and x1 (second), and x0 is pushed.  Written as: pop x1, load x0 from
// the top, operate, store x0 to the top.
fn a64_binary(op: i64) (r: i64)
{
    mut r = a64_pop(1)
    mut r = a64(0xF94003E0)
    if op == INS_I64_ADD { mut r = a64(0x8B010000) }
    if op == INS_I64_SUB { mut r = a64(0xCB010000) }
    if op == INS_I64_MUL { mut r = a64(0x9B017C00) }
    if op == INS_I64_DIV { mut r = a64(0x9AC10C00) }
    if op == INS_I64_REM {
        // sdiv x2, x0, x1 ; msub x0, x2, x1, x0
        mut r = a64(0x9AC10C02)
        mut r = a64(0x9B018040)
    }
    // udiv x0, x0, x1
    if op == INS_I64_DIV_U { mut r = a64(0x9AC10800) }
    if op == INS_I64_REM_U {
        // udiv x2, x0, x1 ; msub x0, x2, x1, x0
        mut r = a64(0x9AC10802)
        mut r = a64(0x9B018040)
    }
    if op >= INS_I64_EQ {
        if op <= INS_I64_LE_U {
            // cmp x0, x1 ; cset x0, <condition>
            mut r = a64(0xEB01001F)
            if op == INS_I64_EQ { mut r = a64(0x9A9F17E0) }
            if op == INS_I64_NE { mut r = a64(0x9A9F07E0) }
            if op == INS_I64_LT { mut r = a64(0x9A9FA7E0) }
            if op == INS_I64_LE { mut r = a64(0x9A9FC7E0) }
            if op == INS_I64_GT { mut r = a64(0x9A9FD7E0) }
            if op == INS_I64_GE { mut r = a64(0x9A9FB7E0) }
            // lo, ls: the unsigned comparisons
            if op == INS_I64_LT_U { mut r = a64(0x9A9F27E0) }
            if op == INS_I64_LE_U { mut r = a64(0x9A9F87E0) }
        }
    }
    if op == INS_I64_AND { mut r = a64(0x8A010000) }
    if op == INS_I64_OR { mut r = a64(0xAA010000) }
    if op == INS_I64_XOR { mut r = a64(0xCA010000) }
    if op == INS_I64_SHL { mut r = a64(0x9AC12000) }
    if op == INS_I64_SHR { mut r = a64(0x9AC12800) }
    if op == INS_I64_SHR_U { mut r = a64(0x9AC12400) }
    mut r = a64(0xF90003E0)
    mut r = 0
}

// call_builtin: a builtin is a routine that a64_runtime puts at the end
// of the code.  The print builtins take one argument, str_eq takes two.
// The float builtins that are machine code.  A float is the 64 bits of
// a double in a stack slot like any other value.  fadd, fsub, fmul and
// fdiv take two of them, f2i gives the whole number toward zero, i2f
// the float of a whole number.  flt, fle, fgt, fge and feq compare two of
// them and give 1 or 0; a NaN is not less, not greater and not equal.
// Returns 1 when the builtin in g_a is one of them, after writing its
// code.
fn a64_float_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            // ldr x1, [sp] ; ldr x0, [sp, #16] ; fmov d0, x0 ;
            // fmov d1, x1 ; fcmp d0, d1 ; cset x0, <condition> ;
            // add sp, sp, #16 ; str x0, [sp]
            mut r = a64(0xF94003E1)
            mut r = a64(0xF9400BE0)
            mut r = a64(0x9E670000)
            mut r = a64(0x9E670021)
            mut r = a64(0x1E612000)
            mut r = a64_k_cset(0, a64_fcond(g_a))
            mut r = a64(0x910043FF)
            mut r = a64(0xF90003E0)
            mut done = 1
        }
    }
    if g_a >= BI_FADD {
        if g_a <= BI_FDIV {
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            // ldr x1, [sp] ; ldr x0, [sp, #16] ; fmov d0, x0 ; fmov d1, x1
            mut r = a64(0xF94003E1)
            mut r = a64(0xF9400BE0)
            mut r = a64(0x9E670000)
            mut r = a64(0x9E670021)
            // fadd, fsub, fmul or fdiv d0, d0, d1
            if g_a == BI_FADD { mut r = a64(0x1E612800) }
            if g_a == BI_FSUB { mut r = a64(0x1E613800) }
            if g_a == BI_FMUL { mut r = a64(0x1E610800) }
            if g_a == BI_FDIV { mut r = a64(0x1E611800) }
            // fmov x0, d0 ; add sp, sp, #16 ; str x0, [sp]
            mut r = a64(0x9E660000)
            mut r = a64(0x910043FF)
            mut r = a64(0xF90003E0)
            mut done = 1
        }
    }
    if g_a == BI_F2I {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; fmov d0, x0 ; fcvtzs x0, d0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0x9E670000)
        mut r = a64(0x9E780000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_I2F {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; scvtf d0, x0 ; fmov x0, d0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0x9E620000)
        mut r = a64(0x9E660000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_F32_ROUND {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // f32_round: the double rounded to the nearest float of 4 bytes.
        // ldr x0, [sp] ; fmov d0, x0 ; fcvt s0, d0 ; fcvt d0, s0 ;
        // fmov x0, d0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0x9E670000)
        mut r = a64(0x1E624000)
        mut r = a64(0x1E22C000)
        mut r = a64(0x9E660000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    mut r = done
}

// The memory builtins that are machine code.  os_release gives memory
// from os_alloc back to the kernel (munmap of the address and the size)
// and has the result of the system call, negative when it failed.  prefetch asks
// the processor to fetch the memory at an address before it is used; its
// result is 0.  mem_load_f32 and mem_load_bf16 read a float of 4 or 2
// bytes at an address and widen it to the 64 bits of a double (a bf16 is
// the upper half of a 4-byte float); mem_store_f32 narrows a double to 4
// bytes and stores them, with the result 0.  Returns 1 when the builtin
// in g_a is one of them, after writing its code.
fn a64_mem_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a == BI_OS_RELEASE {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // ldr x1, [sp] ; ldr x0, [sp, #16] ; system call munmap
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE0)
        mut r = a64_syscall(SYS_MUNMAP)
        mut r = a64_sys_error()
        // add sp, sp, #16 ; str x0, [sp]
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_PREFETCH {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; prfm pldl1keep, [x0] ; str xzr, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xF9800000)
        mut r = a64(0xF90003FF)
        mut done = 1
    }
    if g_a == BI_MEM_LOAD_F32 {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; ldr s0, [x0] ; fcvt d0, s0 ; fmov x0, d0 ;
        // str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xBD400000)
        mut r = a64(0x1E22C000)
        mut r = a64(0x9E660000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_MEM_STORE_F32 {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // ldr x1, [sp] ; ldr x0, [sp, #16] ; fmov d0, x1 ; fcvt s0, d0 ;
        // str s0, [x0] ; add sp, sp, #16 ; str xzr, [sp]
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE0)
        mut r = a64(0x9E670020)
        mut r = a64(0x1E624000)
        mut r = a64(0xBD000000)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003FF)
        mut done = 1
    }
    if g_a == BI_MEM_LOAD_BF16 {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; ldrh w0, [x0] ; lsl w0, w0, #16 ; fmov s0, w0 ;
        // fcvt d0, s0 ; fmov x0, d0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0x79400000)
        mut r = a64(0x53103C00)
        mut r = a64(0x1E270000)
        mut r = a64(0x1E22C000)
        mut r = a64(0x9E660000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    mut r = done
}

// The builtins 50 to 72: the system calls by name and the numbers of the
// target (see "The systems").  The arguments of the builtin are on the
// stack, the last one on top; the result replaces them.  It is negative
// when the call failed.  Returns 1 when g_a is one of them, after writing
// its code.
fn a64_os_builtin() (r: i64)
{
    let done: i64 = 0
    let i: i64 = 0
    let src: i64 = 0
    mut done = 0
    if g_a == BI_OS_POLL {
        if g_os == OS_LINUX {
            mut done = a64_ppoll()
        }
    }
    if done == 0 {
        if g_a == BI_OS_POLL {
            // os_poll(descriptors, count, milliseconds)
            mut r = oc_plain(SYS_POLL, 3)
            mut done = 2
        } else {
            if os_call(g_a) == 1 {
                mut done = 2
            }
        }
    }
    if done == 2 {
        if g_b != g_oc_args {
            mut r = fail_count(g_oc_args)
        }
        mut i = 0
        while i < g_oc_n {
            mut src = __mem_load(g_oc_src + i * 8)
            if src >= 0 {
                // ldr x<i>, [sp, #16 * (arguments - 1 - src)]
                mut r = a64(0xF94003E0 | ((2 * (g_oc_args - 1 - src)) << 10) | i)
            } else {
                mut r = a64_imm(i, __mem_load(g_oc_val + i * 8))
            }
            mut i = i + 1
        }
        mut r = a64_syscall(g_oc_call)
        mut r = a64_sys_error()
        if g_oc_args > 1 {
            // add sp, sp, #16 * (arguments - 1)
            mut r = a64(0x910003FF | ((16 * (g_oc_args - 1)) << 10))
        }
        if g_oc_args == 0 {
            // push the result (thread_yield has no argument it replaces)
            mut r = a64_push()
        } else {
            // str x0, [sp]
            mut r = a64(0xF90003E0)
        }
        mut done = 1
    }
    if g_a == BI_OS_SET_NONBLOCK {
        // os_set_nonblock(fd): fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) |
        // O_NONBLOCK).  F_GETFL is 3 and F_SETFL is 4 on every system.
        if g_b != 1 {
            mut r = fail_count(1)
        }
        // ldr x0, [sp] ; mov x1, #3 ; mov x2, #0 ; fcntl
        mut r = a64(0xF94003E0)
        mut r = a64(0xD2800061)
        mut r = a64(0xD2800002)
        mut r = a64_syscall(SYS_FCNTL)
        mut r = a64_sys_error()
        // mov x9, #O_NONBLOCK ; orr x2, x0, x9 ; ldr x0, [sp] ;
        // mov x1, #4 ; fcntl ; str x0, [sp]
        mut r = a64(0xD2800009 | (os_value(3) << 5))
        mut r = a64(0xAA090002)
        mut r = a64(0xF94003E0)
        mut r = a64(0xD2800081)
        mut r = a64_syscall(SYS_FCNTL)
        mut r = a64_sys_error()
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_CLOCK_NS {
        // clock_ns(): the counter of the processor in nanoseconds, which
        // every aarch64 system lets a program read.  isb ;
        // mrs x0, cntvct_el0 ; mrs x1, cntfrq_el0 ; udiv x9, x0, x1 ;
        // msub x10, x9, x1, x0 ; mov x11, #1000000000 ; mul x9, x9, x11 ;
        // mul x10, x10, x11 ; udiv x10, x10, x1 ; add x0, x9, x10 ; push
        if g_b != 0 {
            mut r = fail_count(0)
        }
        mut r = a64(0xD5033FDF)
        mut r = a64(0xD53BE040)
        mut r = a64(0xD53BE001)
        mut r = a64(0x9AC10809)
        mut r = a64(0x9B01812A)
        mut r = a64(0xD299400B)
        mut r = a64(0xF2A7734B)
        mut r = a64(0x9B0B7D29)
        mut r = a64(0x9B0B7D4A)
        mut r = a64(0x9AC1094A)
        mut r = a64(0x8B0A0120)
        mut r = a64_push()
        mut done = 1
    }
    if os_number(g_a) == 1 {
        if g_b != 0 {
            mut r = fail_count(0)
        }
        mut r = a64_imm(0, __mem_load(g_oc_val))
        mut r = a64_push()
        mut done = 1
    }
    mut r = done
}

// os_poll for Linux on aarch64, which has ppoll only.  ppoll takes the
// time limit as the address of two numbers, seconds and nanoseconds (0
// for no limit), and a signal mask and its size behind it.  The two
// numbers are built on the stack from the milliseconds; a negative count
// of milliseconds is no limit, as for poll.
fn a64_ppoll() (r: i64)
{
    if g_b != 3 {
        mut r = fail_count(3)
    }
    mut r = a64(0xF94003E9)     // ldr x9, [sp]          milliseconds
    mut r = a64(0xF9400BE1)     // ldr x1, [sp, #16]     count
    mut r = a64(0xF94013E0)     // ldr x0, [sp, #32]     descriptors
    mut r = a64(0xD10043FF)     // sub sp, sp, #16
    mut r = a64(0xD2800002)     // mov x2, #0
    mut r = a64(0xB7F80129)     // tbnz x9, #63, call
    mut r = a64(0xD2807D0A)     // mov x10, #1000
    mut r = a64(0x9ACA092B)     // udiv x11, x9, x10     seconds
    mut r = a64(0x9B0AA56C)     // msub x12, x11, x10, x9
    mut r = a64(0xD288480D)     // mov x13, #0x4240
    mut r = a64(0xF2A001ED)     // movk x13, #0xF, lsl #16    1000000
    mut r = a64(0x9B0D7D8C)     // mul x12, x12, x13     nanoseconds
    mut r = a64(0xA90033EB)     // stp x11, x12, [sp]
    mut r = a64(0x910003E2)     // mov x2, sp
    mut r = a64(0xD2800003)     // call: mov x3, #0
    mut r = a64(0xD2800104)     // mov x4, #8
    mut r = a64_syscall(SYS_POLL)
    mut r = a64(0x9100C3FF)     // add sp, sp, #48
    mut r = a64(0xF90003E0)     // str x0, [sp]
    mut r = 1
}

// === Threads and atomics ===
//
// The builtins 80 to 99 let a program use several processors: atomic
// memory (80 to 85), threads (86 to 89), the number of processors (90),
// and two builtins for the runtime written in alang: thread_start (98)
// and rt_data (99).  What each one does is in dfvm/ASSEMBLY.md.
//
// A thread is started with the address b of a block of 64 bytes at the
// top of its stack (the runtime, dfvm_rt.al, makes both): +0 the
// function, +8 its argument, +16 a word the thread waits on, +24 the
// next idle thread, +40 the start of the stack memory.  The new thread
// begins at the place written at g_rt_thr_off with b in x0 (rdi) and its
// stack pointer at b; that place calls rt.thread_main(b), which runs the
// function and never returns.  A thread is never ended: when its function
// returns it waits for the next one (macOS does not let a thread that it
// did not start through its C library end itself).  How a thread starts:
//   macOS     a Mach message thread_create_running to the kernel, sent
//             with mach_msg2 as a call of the kernel (the plain mach_msg
//             call is refused for it), with the registers of the thread;
//             the thread port in the answer is given back at once
//   Linux     clone with the flags of a thread; the new thread goes on
//             behind the system call with x0 (rax) 0 and the stack b
//   FreeBSD   thr_new with a struct thr_param: the function, b, the stack
//
// Every thread loads x19 (rbx) in each function it calls, like the main
// program, and starts with x20 (r12), the running coroutine, at 0.

// The offset of the data of the runtime (rt_data) from the start of the
// data: behind the globals and the strings, on a multiple of 8 bytes.
fn rt_data_off() (r: i64)
{
    mut r = g_glob_n * 8 + ((g_strs_size + 7) / 8) * 8
}

// The size of the data of the runtime: the runtime keeps its lists of
// threads there (see dfvm_rt.al).
fn rt_data_size() (r: i64)
{
    mut r = 1024
}

// The builtins 80 to 99 that are machine code (the others are in
// os_call_thread and dfvm_rt.al).  Returns 1 when g_a is one of them,
// after writing its code.
fn a64_par_builtin() (r: i64)
{
    let done: i64 = 0
    let mib: i64 = 0
    mut done = 0
    if g_a == BI_ATOMIC_LOAD {
        // atomic_load(address): ldr x0, [sp] ; ldar x0, [x0] ; str x0, [sp]
        if g_b != 1 { mut r = fail_count(1) }
        mut r = a64(0xF94003E0)
        mut r = a64(0xC8DFFC00)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_ATOMIC_STORE {
        // atomic_store(address, value): ldr x1, [sp] ; ldr x0, [sp, #16] ;
        // stlr x1, [x0] ; add sp, sp, #16 ; str xzr, [sp]
        if g_b != 2 { mut r = fail_count(2) }
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE0)
        mut r = a64(0xC89FFC01)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003FF)
        mut done = 1
    }
    if g_a == BI_ATOMIC_ADD {
        // atomic_add(address, value), the old value:
        // ldr x1, [sp] ; ldr x2, [sp, #16] ; loop: ldaxr x0, [x2] ;
        // add x3, x0, x1 ; stlxr w4, x3, [x2] ; cbnz w4, loop ;
        // add sp, sp, #16 ; str x0, [sp]
        if g_b != 2 { mut r = fail_count(2) }
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE2)
        mut r = a64(0xC85FFC40)
        mut r = a64(0x8B010003)
        mut r = a64(0xC804FC43)
        mut r = a64(0x35FFFFA4)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_ATOMIC_CAS {
        // atomic_cas(address, expected, new), the old value:
        // ldr x2, [sp] ; ldr x1, [sp, #16] ; ldr x3, [sp, #32] ;
        // loop: ldaxr x0, [x3] ; cmp x0, x1 ; b.ne differ ;
        // stlxr w4, x2, [x3] ; cbnz w4, loop ; differ: clrex ;
        // add sp, sp, #32 ; str x0, [sp]
        if g_b != 3 { mut r = fail_count(3) }
        mut r = a64(0xF94003E2)
        mut r = a64(0xF9400BE1)
        mut r = a64(0xF94013E3)
        mut r = a64(0xC85FFC60)
        mut r = a64(0xEB01001F)
        mut r = a64(0x54000061)
        mut r = a64(0xC804FC62)
        mut r = a64(0x35FFFF84)
        mut r = a64(0xD5033F5F)
        mut r = a64(0x910083FF)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_ATOMIC_SWAP {
        // atomic_swap(address, value), the old value:
        // ldr x1, [sp] ; ldr x2, [sp, #16] ; loop: ldaxr x0, [x2] ;
        // stlxr w4, x1, [x2] ; cbnz w4, loop ; add sp, sp, #16 ;
        // str x0, [sp]
        if g_b != 2 { mut r = fail_count(2) }
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE2)
        mut r = a64(0xC85FFC40)
        mut r = a64(0xC804FC41)
        mut r = a64(0x35FFFFC4)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_FENCE {
        // fence(): dmb ish ; push 0
        if g_b != 0 { mut r = fail_count(0) }
        mut r = a64(0xD5033BBF)
        mut r = a64(0xF81F0FFF)
        mut done = 1
    }
    if g_a == BI_THREAD_WAKE {
        if g_os == OS_MACOS {
            // thread_wake(address, count) on macOS: ulock_wake(
            // UL_COMPARE_AND_WAIT, plus ULF_WAKE_ALL when count > 1,
            // address, 0).  ldr x9, [sp] ; ldr x1, [sp, #16] ;
            // mov x0, #1 ; mov x10, #0x101 ; cmp x9, #1 ;
            // csel x0, x10, x0, gt ; mov x2, #0 ; ulock_wake ;
            // add sp, sp, #16 ; str x0, [sp]
            if g_b != 2 { mut r = fail_count(2) }
            mut r = a64(0xF94003E9)
            mut r = a64(0xF9400BE1)
            mut r = a64(0xD2800020)
            mut r = a64(0xD280202A)
            mut r = a64(0xF100053F)
            mut r = a64(0x9A80C140)
            mut r = a64(0xD2800002)
            mut r = a64_syscall(SYS_WAKE)
            mut r = a64_sys_error()
            mut r = a64(0x910043FF)
            mut r = a64(0xF90003E0)
            mut done = 1
        }
    }
    if g_a == BI_CPU_COUNT {
        if g_b != 0 { mut r = fail_count(0) }
        if g_os == OS_LINUX {
            // cpu_count() on Linux: the bits set in the mask of
            // sched_getaffinity(0, 128, buffer), at least 1.
            mut r = a64(0xD10203FF)     // sub sp, sp, #128
            mut r = a64(0x910003E9)     // mov x9, sp
            mut r = a64(0x910203EA)     // add x10, sp, #128
            mut r = a64(0xA8817D3F)     // zero: stp xzr, xzr, [x9], #16
            mut r = a64(0xEB0A013F)     // cmp x9, x10
            mut r = a64(0x54FFFFC3)     // b.lo zero
            mut r = a64(0xD2800000)     // mov x0, #0
            mut r = a64(0xD2801001)     // mov x1, #128
            mut r = a64(0x910003E2)     // mov x2, sp
            mut r = a64_syscall(SYS_CPU_COUNT)
            mut r = a64(0xD280000B)     // mov x11, #0
            mut r = a64(0x910003E9)     // mov x9, sp
            mut r = a64(0xF840852C)     // word: ldr x12, [x9], #8
            mut r = a64(0xB40000AC)     // bit: cbz x12, next
            mut r = a64(0xD100058D)     // sub x13, x12, #1
            mut r = a64(0x8A0D018C)     // and x12, x12, x13
            mut r = a64(0x9100056B)     // add x11, x11, #1
            mut r = a64(0x17FFFFFC)     // b bit
            mut r = a64(0xEB0A013F)     // next: cmp x9, x10
            mut r = a64(0x54FFFF23)     // b.lo word
            mut r = a64(0x910203FF)     // add sp, sp, #128
            mut r = a64(0xF100057F)     // cmp x11, #1
            mut r = a64(0x9A9FA560)     // csinc x0, x11, xzr, ge
            mut r = a64_push()
        } else {
            // cpu_count() on macOS and FreeBSD: sysctl of hw.availcpu
            // (CTL_HW 6, 25) or hw.ncpu (6, 3), at least 1.  The name is
            // two 4-byte numbers at sp, the answer 4 bytes at sp + 8 and
            // its size at sp + 16.
            mut mib = 25
            if g_os == OS_FREEBSD {
                mut mib = 3
            }
            mut r = a64(0xD10083FF)     // sub sp, sp, #32
            mut r = a64_imm(9, 6 | (mib << 32))
            mut r = a64(0xF90003E9)     // str x9, [sp]
            mut r = a64(0xF90007FF)     // str xzr, [sp, #8]
            mut r = a64(0xD2800089)     // mov x9, #4
            mut r = a64(0xF9000BE9)     // str x9, [sp, #16]
            mut r = a64(0x910003E0)     // mov x0, sp
            mut r = a64(0xD2800041)     // mov x1, #2
            mut r = a64(0x910023E2)     // add x2, sp, #8
            mut r = a64(0x910043E3)     // add x3, sp, #16
            mut r = a64(0xD2800004)     // mov x4, #0
            mut r = a64(0xD2800005)     // mov x5, #0
            mut r = a64_syscall(SYS_CPU_COUNT)
            mut r = a64(0xB9400BE9)     // ldr w9, [sp, #8]
            if g_libc == 1 {
                mut r = a64(0xB6F80040) // tbz x0, #63, good
            } else {
                mut r = a64(0x54000043) // b.cc good (no error)
            }
            mut r = a64(0xD2800009)     // mov x9, #0
            mut r = a64(0xF100053F)     // good: cmp x9, #1
            mut r = a64(0x9A9FA520)     // csinc x0, x9, xzr, ge
            mut r = a64(0x910083FF)     // add sp, sp, #32
            mut r = a64_push()
        }
        mut done = 1
    }
    if g_a == BI_THREAD_START {
        if g_b != 1 { mut r = fail_count(1) }
        mut g_rt_thr = 1
        if g_libc == 1 {
            mut r = a64_thread_libc()
        } else {
            if g_os == OS_MACOS { mut r = a64_thread_mac() }
        }
        if g_os == OS_LINUX { mut r = a64_thread_linux() }
        if g_os == OS_FREEBSD { mut r = a64_thread_freebsd() }
        mut done = 1
    }
    if g_a == BI_RT_DATA {
        // rt_data(): the address of the data of the runtime, in a fixed
        // number of instructions (the offset is known in phase 2 only).
        // movz x0, #low ; movk x0, #high, lsl #16 ; add x0, x19, x0 ; push
        if g_b != 0 { mut r = fail_count(0) }
        mut g_rt_dat = 1
        mut r = a64(0xD2800000 | ((rt_data_off() & 65535) << 5))
        mut r = a64(0xF2A00000 | (((rt_data_off() >> 16) & 65535) << 5))
        mut r = a64(0x8B000260)
        mut r = a64_push()
        mut done = 1
    }
    mut r = done
}

// thread_start(b) on Linux: clone(CLONE_VM | CLONE_FS | CLONE_FILES |
// CLONE_SIGHAND | CLONE_THREAD | CLONE_SYSVSEM, b, 0, 0, 0).  The new
// thread has the registers of this one, x0 0 and its stack at b.  The
// result is the number of the new thread, or negative.
fn a64_thread_linux() (r: i64)
{
    mut r = a64(0xF94003E9)     // ldr x9, [sp]
    mut r = a64_imm(0, 0x50F00)
    mut r = a64(0xAA0903E1)     // mov x1, x9
    mut r = a64(0xD2800002)     // mov x2, #0
    mut r = a64(0xD2800003)     // mov x3, #0
    mut r = a64(0xD2800004)     // mov x4, #0
    mut r = a64_syscall(SYS_THREAD_START)
    mut r = a64(0xB5000060)     // cbnz x0, parent
    mut r = a64(0xAA0903E0)     // mov x0, x9
    mut r = a64_branch(0x14000000, g_rt_thr_off)
    mut r = a64(0xF90003E0)     // parent: str x0, [sp]
}

// thread_start(b) on FreeBSD: thr_new(param, 104) with a struct
// thr_param on the stack: +0 the function (where threads start), +8 its
// argument b, +16 the stack memory and +24 its size up to b; the rest 0.
// The result is 0, or negative.
fn a64_thread_freebsd() (r: i64)
{
    let i: i64 = 0
    mut r = a64_code_addr(g_rt_thr_off)
    mut r = a64(0xF94003E9)     // ldr x9, [sp]
    mut r = a64(0xD101C3FF)     // sub sp, sp, #112
    mut i = 0
    while i < 7 {
        // stp xzr, xzr, [sp, #16 * i]
        mut r = a64(0xA9007FFF | ((i * 2) << 15))
        mut i = i + 1
    }
    mut r = a64(0xA90027E0)     // stp x0, x9, [sp]
    mut r = a64(0xF940152A)     // ldr x10, [x9, #40]
    mut r = a64(0xCB0A012B)     // sub x11, x9, x10
    mut r = a64(0xA9012FEA)     // stp x10, x11, [sp, #16]
    mut r = a64(0x910003E0)     // mov x0, sp
    mut r = a64(0xD2800D01)     // mov x1, #104
    mut r = a64_syscall(SYS_THREAD_START)
    mut r = a64_sys_error()
    mut r = a64(0x9101C3FF)     // add sp, sp, #112
    mut r = a64(0xF90003E0)     // str x0, [sp]
}

// thread_start(b) on macOS: the Mach message thread_create_running (id
// 3412) to the task port, with the registers of the new thread
// (ARM_THREAD_STATE64: x0 = b, sp = b, pc = where threads start, the
// rest 0), sent and its answer received with mach_msg2 as a call of the
// kernel.  The message and the answer use 448 bytes at sp; sp + 472 keeps
// the result, sp + 480 b, sp + 488 the task port and sp + 492 the port for
// the answer.  The thread port in the answer is given back
// (mach_port_deallocate), the port for the answer destroyed
// (mach_port_mod_refs).  The result is 0, or the negative error.
fn a64_thread_mac() (r: i64)
{
    mut r = a64(0xF94003E9)     // ldr x9, [sp]
    mut r = a64(0xD10803FF)     // sub sp, sp, #512
    mut r = a64(0x910003EA)     // mov x10, sp
    mut r = a64(0x910503EB)     // add x11, sp, #320
    mut r = a64(0xA8817D5F)     // zero: stp xzr, xzr, [x10], #16
    mut r = a64(0xEB0B015F)     // cmp x10, x11
    mut r = a64(0x54FFFFC3)     // b.lo zero
    mut r = a64(0xF900F3E9)     // str x9, [sp, #480]
    mut r = a64_syscall(SYS_TASK_SELF)     // task_self
    mut r = a64(0xB9000BE0)     // str w0, [sp, #8]      remote port
    mut r = a64(0xB901EBE0)     // str w0, [sp, #488]
    mut r = a64_syscall(SYS_MACH_REPLY_PORT)     // mach_reply_port
    mut r = a64(0xB9000FE0)     // str w0, [sp, #12]     local port
    mut r = a64(0xB901EFE0)     // str w0, [sp, #492]
    // the header: bits COPY_SEND and MAKE_SEND_ONCE, size 312; no
    // voucher, id 3412; the NDR record; flavor 6 and count 68
    mut r = a64_imm(10, 0x13800001513)
    mut r = a64(0xF90003EA)     // str x10, [sp]
    mut r = a64_imm(10, 3412 << 32)
    mut r = a64(0xF9000BEA)     // str x10, [sp, #16]
    mut r = a64_imm(10, 1 << 32)
    mut r = a64(0xF9000FEA)     // str x10, [sp, #24]
    mut r = a64_imm(10, 6 | (68 << 32))
    mut r = a64(0xF90013EA)     // str x10, [sp, #32]
    // the registers: x0 at +40, sp at +288, pc at +296
    mut r = a64(0xF940F3E9)     // ldr x9, [sp, #480]
    mut r = a64(0xF90017E9)     // str x9, [sp, #40]
    mut r = a64(0xF90093E9)     // str x9, [sp, #288]
    mut r = a64_code_addr(g_rt_thr_off)
    mut r = a64(0xF90097E0)     // str x0, [sp, #296]
    // mach_msg2(message, SEND | RCV | KOBJECT_CALL, bits | size << 32,
    // remote | local << 32, voucher | id << 32, local << 32, 448, 0)
    mut r = a64(0x910003E0)     // mov x0, sp
    mut r = a64_imm(1, 0x200000003)
    mut r = a64(0xF94003E2)     // ldr x2, [sp]
    mut r = a64(0xF94007E3)     // ldr x3, [sp, #8]
    mut r = a64(0xF9400BE4)     // ldr x4, [sp, #16]
    mut r = a64(0xB9400FE5)     // ldr w5, [sp, #12]
    mut r = a64(0xD3607CA5)     // lsl x5, x5, #32
    mut r = a64(0xD2803806)     // mov x6, #448
    mut r = a64(0xD2800007)     // mov x7, #0
    mut r = a64_syscall(SYS_THREAD_START)
    mut r = a64(0xF900EFE0)     // str x0, [sp, #472]
    mut r = a64(0xB5000140)     // cbnz x0, ports
    mut r = a64(0xB94003EA)     // ldr w10, [sp]
    mut r = a64(0x37F8008A)     // tbnz w10, #31, thread
    mut r = a64(0xB94023EA)     // ldr w10, [sp, #32]     the error
    mut r = a64(0xF900EFEA)     // str x10, [sp, #472]
    mut r = a64(0x14000005)     // b ports
    mut r = a64(0xB941EBE0)     // thread: ldr w0, [sp, #488]
    mut r = a64(0xB9401FE1)     // ldr w1, [sp, #28]      the thread port
    mut r = a64_syscall(SYS_MACH_PORT_DEALLOCATE)     // mach_port_deallocate
    // ports: mach_port_mod_refs(task, local, RECEIVE, -1)
    mut r = a64(0xB941EBE0)     // ldr w0, [sp, #488]
    mut r = a64(0xB941EFE1)     // ldr w1, [sp, #492]
    mut r = a64(0xD2800022)     // mov x2, #1
    mut r = a64(0x92800003)     // mov x3, #-1
    mut r = a64_syscall(SYS_MACH_PORT_MOD_REFS)
    mut r = a64(0xF940EFE0)     // ldr x0, [sp, #472]
    mut r = a64(0xCB0003E0)     // neg x0, x0
    mut r = a64(0x910803FF)     // add sp, sp, #512
    mut r = a64(0xF90003E0)     // str x0, [sp]
}

fn a64_builtin() (r: i64)
{
    let ok: i64 = 0
    mut ok = 0
    if g_a == BI_PRINTLN_I64 { mut ok = 1 }
    if g_a == BI_PRINT_I64 { mut ok = 1 }
    if g_a == BI_PRINTLN_STR { mut ok = 2 }
    if g_a == BI_PRINT_STR { mut ok = 2 }
    if g_a == BI_STR_EQ { mut ok = 3 }
    if g_a == BI_OS_ALLOC { mut ok = 4 }
    if rtl_arity(g_a) >= 0 { mut ok = 5 }
    if ok == 0 {
        mut r = nat_unsupported("this builtin")
    } else {
    if ok == 5 {
        // a builtin written in alang: a call of its function in the
        // runtime.  bl ; add sp, sp, #(16 * arguments) ; push the result
        mut r = a64_branch(0x94000000, rtl_target())
        mut r = a64(0x910003FF | ((g_b * 16) << 10))
        mut r = a64_push()
    } else {
    if ok == 4 {
        // os_alloc: mmap(0, size, read + write, private + anonymous, -1,
        // 0)
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x1, [sp] ; mov x0, #0 ; mov x2, #3 ; mov x3, #flags ;
        // mov x4, #-1 ; mov x5, #0 ; system call ; str x0, [sp]
        mut r = a64(0xF94003E1)
        mut r = a64(0xD2800000)
        mut r = a64(0xD2800062)
        mut r = a64(0xD2800003 | (os_value(1) << 5))
        mut r = a64(0x92800004)
        mut r = a64(0xD2800005)
        mut r = a64_syscall(SYS_MMAP)
        mut r = a64_sys_error()
        mut r = a64(0xF90003E0)
    } else {
    if ok == 3 {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // ldr x1, [sp] ; ldr x0, [sp, #16] ; bl str_eq ;
        // add sp, sp, #16 ; str x0, [sp]
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE0)
        mut g_rt_eq = 1
        mut r = a64_branch(0x94000000, g_rt_eq_off)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003E0)
    } else {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; mov x1, #newline
        mut r = a64(0xF94003E0)
        if g_a == BI_PRINTLN_I64 { mut r = a64(0xD2800021) }
        if g_a == BI_PRINT_I64 { mut r = a64(0xD2800001) }
        if g_a == BI_PRINTLN_STR { mut r = a64(0xD2800021) }
        if g_a == BI_PRINT_STR { mut r = a64(0xD2800001) }
        if ok == 1 {
            mut g_rt_int = 1
            mut r = a64_branch(0x94000000, g_rt_int_off)
        } else {
            mut g_rt_str = 1
            mut r = a64_branch(0x94000000, g_rt_str_off)
        }
        // the result, 0, replaces the argument: str xzr, [sp]
        mut r = a64(0xF90003FF)
    }
    }
    }
    }
    mut r = 0
}

// The memory instructions.  A load replaces the address on the stack by
// what it holds: a whole number widened to 64 bits (with the sign for
// the types i32, i16 and i8), or for f32 and bf16 the double of the
// float.  A store takes a value and, below it, the address; it writes the
// low bytes of a whole number, or the double rounded to a float of 4 or
// 2 bytes.  The offset in g_a is added to the address.
fn a64_memory(op: i64) (r: i64)
{
    let ty: i64 = 0
    mut ty = mem_type(op)
    if (op & 1) == 1 {
        // ldr x0, [sp]
        mut r = a64(0xF94003E0)
        if g_a != 0 {
            // add x0, x0, x1
            mut r = a64_imm(1, g_a)
            mut r = a64(0x8B010000)
        }
        // ldr x0, [x0] ; ldrb w0 ; ldrsw x0 ; ldr w0 ; ldrsh x0 ; ldrh w0 ;
        // ldrsb x0
        if ty == MT_I64 { mut r = a64(0xF9400000) }
        if ty == MT_U8 { mut r = a64(0x39400000) }
        if ty == MT_I32 { mut r = a64(0xB9800000) }
        if ty == MT_U32 { mut r = a64(0xB9400000) }
        if ty == MT_I16 { mut r = a64(0x79800000) }
        if ty == MT_U16 { mut r = a64(0x79400000) }
        if ty == MT_I8 { mut r = a64(0x39800000) }
        if ty == MT_F32 {
            // ldr s0, [x0] ; fcvt d0, s0 ; fmov x0, d0
            mut r = a64(0xBD400000)
            mut r = a64(0x1E22C000)
            mut r = a64(0x9E660000)
        }
        if ty == MT_BF16 {
            // ldrh w0, [x0] ; lsl w0, w0, #16 ; fmov s0, w0 ; fcvt d0, s0 ;
            // fmov x0, d0
            mut r = a64(0x79400000)
            mut r = a64(0x53103C00)
            mut r = a64(0x1E270000)
            mut r = a64(0x1E22C000)
            mut r = a64(0x9E660000)
        }
        // str x0, [sp]
        mut r = a64(0xF90003E0)
    } else {
        mut r = a64_pop(1)
        mut r = a64_pop(0)
        if g_a != 0 {
            // add x0, x0, x2
            mut r = a64_imm(2, g_a)
            mut r = a64(0x8B020000)
        }
        // str x1, [x0] ; strb w1 ; str w1 ; strh w1
        if ty == MT_I64 { mut r = a64(0xF9000001) }
        if ty == MT_U8 { mut r = a64(0x39000001) }
        if ty == MT_I32 { mut r = a64(0xB9000001) }
        if ty == MT_I16 { mut r = a64(0x79000001) }
        if ty >= 11 {
            // fmov d0, x1 ; fcvt s0, d0
            mut r = a64(0x9E670020)
            mut r = a64(0x1E624000)
        }
        if ty == MT_F32 {
            // str s0, [x0]
            mut r = a64(0xBD000000)
        }
        if ty == MT_BF16 {
            // The upper half of the float, rounded to nearest even; a NaN
            // keeps its sign and becomes a quiet NaN.  fmov w1, s0 ;
            // lsr w9, w1, #16 ; and w9, w9, #1 ; add w9, w9, w1 ;
            // mov w10, #0x7fff ; add w9, w9, w10 ; lsr w9, w9, #16 ;
            // lsr w10, w1, #16 ; orr w10, w10, #0x40 ; fcmp s0, s0 ;
            // csel w1, w10, w9, vs ; strh w1, [x0]
            mut r = a64(0x1E260001)
            mut r = a64(0x53107C29)
            mut r = a64(0x12000129)
            mut r = a64(0x0B010129)
            mut r = a64(0x528FFFEA)
            mut r = a64(0x0B0A0129)
            mut r = a64(0x53107D29)
            mut r = a64(0x53107C2A)
            mut r = a64(0x321A014A)
            mut r = a64(0x1E202000)
            mut r = a64(0x1A896141)
            mut r = a64(0x79000001)
        }
    }
    mut r = 0
}

// syscall N: the stack holds the call number and, above it, N arguments,
// the last one on top.  The arguments go to x0 to x5, the number to x16
// (macOS) or x8 (Linux, FreeBSD), and the result replaces them all.
//
// The result is negative when the call failed, on every system.  Linux
// leaves the negative error number in x0.  macOS and FreeBSD leave the
// positive error number there and set the carry flag, so the code negates
// x0 when the carry flag is set (a64_sys_error).
fn a64_syscall_ins() (r: i64)
{
    let i: i64 = 0
    let nr: i64 = 0
    mut i = 0
    while i < g_b {
        // ldr x<i>, [sp, #16 * (N - 1 - i)]
        mut r = a64(0xF94003E0 | ((2 * (g_b - 1 - i)) << 10) | i)
        mut i = i + 1
    }
    mut nr = 16
    if g_os != OS_MACOS {
        mut nr = 8
    }
    // ldr x<nr>, [sp, #16 * N]
    mut r = a64(0xF94003E0 | ((2 * g_b) << 10) | nr)
    if g_os == OS_MACOS {
        // svc #0x80
        mut r = a64(0xD4001001)
    } else {
        // svc #0
        mut r = a64(0xD4000001)
    }
    // also with the C library: this is the kernel's own call
    if os_carry() == 1 {
        // cneg x0, x0, cs
        mut r = a64(0xDA803400)
    }
    if g_b > 0 {
        // add sp, sp, #16 * N
        mut r = a64(0x910003FF | ((16 * g_b) << 10))
    }
    // str x0, [sp]
    mut r = a64(0xF90003E0)
    mut r = 0
}

// Write one instruction as aarch64 code.
fn a64_ins(op: i64) (r: i64)
{
    let off: i64 = 0
    let done: i64 = 0
    let k: i64 = 0
    mut done = 0
    if op == INS_PUSH_I64 {
        mut r = a64_imm(0, g_a)
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_PUSH_STR {
        // the string is in the data, after the globals
        mut off = g_glob_n * 8 + g_a
        if off < 4096 {
            // add x0, x19, #off
            mut r = a64(0x91000260 | (off << 10))
        } else {
            mut r = a64_imm(9, off)
            // add x0, x19, x9
            mut r = a64(0x8B090260)
        }
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_PUSH_NULL {
        // str xzr, [sp, #-16]!
        mut r = a64(0xF81F0FFF)
        mut done = 1
    }
    if op == INS_PUSH_FN {
        if g_ext >= 0 {
            mut r = nat_unsupported("push_fn of a function from another file")
        }
        if g_cext >= 0 {
            mut r = nat_unsupported("push_fn of a function of C")
        }
        mut r = a64_code_addr(g_a)
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_PUSH_LOCAL {
        mut r = a64_slot(g_a, 0)
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_POP_LOCAL {
        mut r = a64_pop(0)
        mut r = a64_slot(g_a, 1)
        mut done = 1
    }
    if op == INS_PUSH_GLOBAL {
        mut r = a64_global(g_a, 0)
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_POP_GLOBAL {
        mut r = a64_pop(0)
        mut r = a64_global(g_a, 1)
        mut done = 1
    }
    if op == INS_POP {
        // add sp, sp, #16
        mut r = a64(0x910043FF)
        mut done = 1
    }
    if op == INS_I64_NEG {
        // ldr x0, [sp] ; neg x0, x0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xCB0003E0)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if op == INS_I64_EQZ {
        // ldr x0, [sp] ; cmp x0, #0 ; cset x0, eq ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xF100001F)
        mut r = a64(0x9A9F17E0)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if op == INS_BR {
        mut r = a64_branch(0x14000000, g_a)
        mut done = 1
    }
    if op == INS_BR_IF {
        mut r = a64_pop(0)
        mut r = a64_cond_branch(0xB5000000, g_a)
        mut done = 1
    }
    if op == INS_BR_IFZ {
        mut r = a64_pop(0)
        mut r = a64_cond_branch(0xB4000000, g_a)
        mut done = 1
    }
    if op == INS_RET {
        // the result ; mov sp, x29 ; ldr x19, [sp, #16] ;
        // ldp x29, x30, [sp], #32 ; ret.  In a coroutine like coro_ret.
        if is_coro() == 1 {
            mut r = a64_coro_end()
        } else {
            mut r = a64_pop(0)
            mut r = a64_epilogue()
        }
        mut done = 1
    }
    if op == INS_RET2 {
        // ret2: two results, the first in x0 and the second in x1 (the
        // registers of a structure of two words in the C calling
        // convention).  pop x1 ; pop x0 ; the end of the function
        mut r = a64_pop(1)
        mut r = a64_pop(0)
        mut r = a64_epilogue()
        mut done = 1
    }
    if op == INS_PUSH_RET2 {
        // push_ret2: the second result of the call just made.
        // str x1, [sp, #-16]!
        mut r = a64(0xF81F0FE1)
        mut done = 1
    }
    if op == INS_RETN {
        // retn N: the words 1 to N in x0 to x(N-1); the end of the function
        mut k = g_a - 1
        while k >= 0 {
            mut r = a64_pop(k)
            mut k = k - 1
        }
        mut r = a64_epilogue()
        mut done = 1
    }
    if op == INS_PUSH_RETN {
        // push_retn K: str x(K-1), [sp, #-16]!
        mut r = a64(0xF81F0FE0 | (g_a - 1))
        mut done = 1
    }
    if op == INS_CALL {
        if g_cext >= 0 {
            mut r = a64_ccall(g_cext)
        } else {
        if g_ext >= 0 {
            mut r = reloc(1, g_ext)
            mut r = a64(0x94000000)
        } else {
            mut r = a64_branch(0x94000000, g_a)
        }
        // add sp, sp, #(16 * arguments) ; push the result
        mut r = a64(0x910003FF | ((g_b * 16) << 10))
        mut r = a64_push()
        }
        mut done = 1
    }
    if op == INS_CALL_BUILTIN {
        if a64_coro_builtin() == 0 {
            if a64_float_builtin() == 0 {
                if a64_mem_builtin() == 0 {
                    if a64_os_builtin() == 0 {
                        if a64_par_builtin() == 0 {
                            if a64_vk_builtin() == 0 {
                                mut r = a64_builtin()
                            }
                        }
                    }
                }
            }
        }
        mut done = 1
    }
    if op == INS_CALL_PTR {
        if g_b == 0 {
            mut r = fail("call_ptr counts the function value, so its count is at least 1")
            mut g_b = 1
        }
        // ldr x9, [sp, #(16 * (count - 1))] ; blr x9
        mut r = a64(0xF94003E9 | (((g_b - 1) * 2) << 10))
        mut r = a64(0xD63F0120)
        mut r = a64(0x910003FF | ((g_b * 16) << 10))
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_YIELD {
        // yield: the value goes to the side that resumed the coroutine,
        // and that side continues.  In a function that is not a
        // coroutine nobody resumed it: the value is dropped.
        // pop x0 ; str x0, [x20, #24] ; suspend
        mut r = a64_pop(0)
        if is_coro() == 1 {
            mut r = a64(0xF9000E80)
            mut r = a64_coro_save()
        }
        mut done = 1
    }
    if op == INS_CORO_RET {
        // coro_ret: the coroutine finishes with this value.  In a
        // function that is not a coroutine it returns like ret.
        if is_coro() == 1 {
            mut r = a64_coro_end()
        } else {
            mut r = a64_pop(0)
            mut r = a64_epilogue()
        }
        mut done = 1
    }
    if op == INS_HALT {
        mut r = a64_exit(0)
        mut done = 1
    }
    if mem_type(op) >= 0 {
        mut r = a64_memory(op)
        mut done = 1
    }
    if op == INS_SYSCALL {
        mut r = a64_syscall_ins()
        mut done = 1
    }
    if done == 0 {
        mut r = a64_binary(op)
    }
    mut r = 0
}

// The system call "call" (a number of os_nr) with its arguments already
// in x0 to x5.  macOS: the number in x16, svc #0x80.  Linux and FreeBSD:
// the number in x8, svc #0.
fn a64_syscall(call: i64) (r: i64)
{
    let nr: i64 = 0
    mut nr = os_nr(call)
    if g_libc == 1 {
        // through the C library (see os_stub): str x30, [sp, #-16]! ;
        // bl the routine ; ldr x30, [sp], #16
        __mem_store(g_os_use + call * 8, 1)
        mut r = a64(0xF81F0FFE)
        mut r = a64_branch(0x94000000, __mem_load(g_os_off + call * 8))
        mut r = a64(0xF84107FE)
    } else {
    if g_os == OS_MACOS {
        // mov x16, #number (negative for the Mach calls) ; svc #0x80
        mut r = a64_imm(16, nr)
        mut r = a64(0xD4001001)
        if call == 45 {
            // fork: the new process has x1 1 and gets 0, as fork of C
            // gives it.  b.cs over ; cbz x1, over ; mov x0, #0 ; over:
            mut r = a64(0x54000062)
            mut r = a64(0xB4000041)
            mut r = a64(0xD2800000)
        }
    } else {
        // mov x8, #number ; svc #0
        mut r = a64_imm(8, nr)
        mut r = a64(0xD4000001)
    }
    }
    mut r = 0
}

// Behind a system call whose result is used: where the kernel reports a
// failure with the carry flag (os_carry), the positive error number in x0
// becomes negative.  cneg x0, x0, cs
fn a64_sys_error() (r: i64)
{
    if os_carry() == 1 {
        if g_libc == 0 {
            mut r = a64(0xDA803400)
        }
    }
    mut r = 0
}

// End the program.  with_x0 == 1: the status is in x0; 0: the status is 0.
fn a64_exit(with_x0: i64) (r: i64)
{
    if with_x0 == 0 {
        mut r = a64(0xD2800000)
    }
    mut r = a64_syscall(SYS_EXIT)
}

// The start of a function.
fn a64_func_begin() (r: i64)
{
    let frame: i64 = 0
    mut frame = frame_size()
    // stp x29, x30, [sp, #-32]! ; str x19, [sp, #16] ; mov x29, sp
    mut r = a64(0xA9BE7BFD)
    mut r = a64(0xF9000BF3)
    mut r = a64(0x910003FD)
    // adrp x19, data ; add x19, x19, #:lo12:data
    mut r = reloc(2, 0)
    mut r = a64(0x90000013)
    mut r = reloc(3, 0)
    mut r = a64(0x91000273)
    // sub sp, sp, #frame  (low 12 bits, then the bits above)
    mut r = a64(0xD10003FF | ((frame & 4095) << 10))
    mut r = a64(0xD14003FF | ((frame >> 12) << 10))
    // zero the slots: mov x9, sp ; loop: cmp x9, x29 ; b.hs done ;
    // stp xzr, xzr, [x9], #16 ; b loop
    mut r = a64(0x910003E9)
    mut r = a64(0xEB1D013F)
    mut r = a64(0x54000062)
    mut r = a64(0xA8817D3F)
    mut r = a64(0x17FFFFFD)
    mut r = 0
}

// "param": copy argument number index from the caller's stack into its
// slot.  The arguments lie above the saved registers, the last one lowest.
fn a64_param(index: i64) (r: i64)
{
    let np: i64 = 0
    let off: i64 = 0
    mut np = param_count()
    if np <= index {
        mut np = index + 1
    }
    mut off = 32 + 16 * (np - 1 - index)
    // ldr x0, [x29, #off]
    mut r = a64(0xF94003A0 | ((off / 8) << 10))
    mut r = a64_slot(index, 1)
    mut r = 0
}

// The entry point, which calls main: _main on macOS (called like a C
// function with argc in x0 and argv in x1) and _start on Linux (argc and
// argv on the stack) and on FreeBSD (x0 holds the address of argc, and
// argv follows it there).  main gets argc and argv as its two parameters;
// a main with one parameter gets argc.
//
// For --run the entry point is a function without parameters that this
// program calls: argc and argv are constants in its code, and it returns
// the result of main.
fn a64_entry(main_off: i64, main_params: i64) (r: i64)
{
    let first: i64 = 0
    let second: i64 = 0
    let returns: i64 = 0
    mut first = 0
    mut second = 1
    if main_params == 1 {
        mut first = 1
        mut second = 0
    }
    mut returns = 0
    if g_os == OS_MACOS {
        mut returns = 1
    }
    if g_fmt == FMT_RUN {
        mut returns = 1
    }
    if returns == 1 {
        // stp x29, x30, [sp, #-32]! ; str x20, [sp, #16] ; mov x29, sp
        mut r = a64(0xA9BE7BFD)
        mut r = a64(0xF9000BF4)
        mut r = a64(0x910003FD)
        mut r = crash_setup_call()
    } else {
        // the handler of crashes first: it keeps x0 and x1
        mut r = crash_setup_call()
        if g_os == OS_FREEBSD {
            // add x1, x0, #8 ; ldr x0, [x0] ; mov x29, #0
            mut r = a64(0x91002001)
            mut r = a64(0xF9400000)
            mut r = a64(0xD280001D)
        } else {
            // ldr x0, [sp] ; add x1, sp, #8 ; mov x29, #0
            mut r = a64(0xF94003E0)
            mut r = a64(0x910023E1)
            mut r = a64(0xD280001D)
        }
    }
    // no coroutine is running: mov x20, #0
    mut r = a64(0xD2800014)
    if g_fmt == FMT_RUN {
        mut r = a64_imm(0, g_run_argc)
        mut r = a64_imm(1, g_run_argv)
    }
    mut r = a64(0xF81F0FE0 | first)
    mut r = a64(0xF81F0FE0 | second)
    mut r = a64_branch(0x94000000, main_off)
    if returns == 1 {
        // add sp, sp, #32 ; ldr x20, [sp, #16] ; ldp x29, x30, [sp], #32 ;
        // ret
        mut r = a64(0x910083FF)
        mut r = a64(0xF9400BF4)
        mut r = a64(0xA8C27BFD)
        mut r = a64(0xD65F03C0)
    } else {
        mut r = a64_exit(1)
    }
    mut r = 0
}

// The print routines, written once at the end of the code when used.
// Both take the value in x0 and 1 in x1 when a newline follows.
fn a64_runtime() (r: i64)
{
    if g_rt_int == 1 {
        mut g_rt_int_off = g_code_pos
        mut r = lt_pseudo("rt.print_int", 0)
        // Print the signed number x0 in decimal.  The digits are built
        // backwards from the end of a 32-byte buffer in the frame.
        mut r = a64(0xA9BD7BFD)     // stp x29, x30, [sp, #-48]!
        mut r = a64(0x910003FD)     // mov x29, sp
        mut r = a64(0x9100C3E9)     // add x9, sp, #48
        mut r = a64(0xB4000061)     // cbz x1, digits
        mut r = a64(0x5280014A)     // mov w10, #10
        mut r = a64(0x381FFD2A)     // strb w10, [x9, #-1]!
        mut r = a64(0xF100001F)     // digits: cmp x0, #0
        mut r = a64(0xDA80A40B)     // cneg x11, x0, lt
        mut r = a64(0xD280014C)     // mov x12, #10
        mut r = a64(0x9ACC096D)     // loop: udiv x13, x11, x12
        mut r = a64(0x9B0CADAE)     // msub x14, x13, x12, x11
        mut r = a64(0x1100C1CE)     // add w14, w14, #48
        mut r = a64(0x381FFD2E)     // strb w14, [x9, #-1]!
        mut r = a64(0xAA0D03EB)     // mov x11, x13
        mut r = a64(0xB5FFFF6B)     // cbnz x11, loop
        mut r = a64(0xF100001F)     // cmp x0, #0
        mut r = a64(0x5400006A)     // b.ge write
        mut r = a64(0x528005AA)     // mov w10, #45
        mut r = a64(0x381FFD2A)     // strb w10, [x9, #-1]!
        mut r = a64(0x9100C3E2)     // write: add x2, sp, #48
        mut r = a64(0xCB090042)     // sub x2, x2, x9
        mut r = a64(0xAA0903E1)     // mov x1, x9
        mut r = a64(0xD2800020)     // mov x0, #1
        mut r = a64_syscall(SYS_WRITE)
        mut r = a64(0xA8C37BFD)     // ldp x29, x30, [sp], #48
        mut r = a64(0xD65F03C0)     // ret
    }
    if g_rt_str == 1 {
        mut g_rt_str_off = g_code_pos
        mut r = lt_pseudo("rt.print_str", 1)
        // Print the zero-terminated string at x0, and a newline when x1
        // is 1, with one writev: the string and the newline in one
        // piece of output, also when threads print at the same time.
        // The two parts (address, size) and the newline are on the stack.
        mut r = a64(0xAA0103ED)     // mov x13, x1
        mut r = a64(0xAA0003E9)     // mov x9, x0
        mut r = a64(0x3840152A)     // scan: ldrb w10, [x9], #1
        mut r = a64(0x35FFFFEA)     // cbnz w10, scan
        mut r = a64(0xD1000529)     // sub x9, x9, #1
        mut r = a64(0xCB000122)     // sub x2, x9, x0
        mut r = a64(0xD100C3FF)     // sub sp, sp, #48
        mut r = a64(0xA9000BE0)     // stp x0, x2, [sp]
        mut r = a64(0x5280014A)     // mov w10, #10
        mut r = a64(0x390083EA)     // strb w10, [sp, #32]
        mut r = a64(0x910083EB)     // add x11, sp, #32
        mut r = a64(0xD280002C)     // mov x12, #1
        mut r = a64(0xA90133EB)     // stp x11, x12, [sp, #16]
        mut r = a64(0xF10001BF)     // cmp x13, #0
        mut r = a64(0x9A8C0582)     // cinc x2, x12, ne      parts
        mut r = a64(0x910003E1)     // mov x1, sp
        mut r = a64(0xD2800020)     // mov x0, #1
        mut r = a64_syscall(SYS_WRITEV)     // writev
        mut r = a64(0x9100C3FF)     // add sp, sp, #48
        mut r = a64(0xD65F03C0)     // ret
    }
    if g_rt_eq == 1 {
        mut g_rt_eq_off = g_code_pos
        mut r = lt_pseudo("rt.str_eq", 1)
        // 1 if the zero-terminated strings at x0 and x1 are the same; 0,
        // the address of no string, is the same as 0 only.
        mut r = a64(0xEB01001F)     // cmp x0, x1
        mut r = a64(0x54000100)     // b.eq same
        mut r = a64(0xB4000120)     // cbz x0, differ
        mut r = a64(0xB4000101)     // cbz x1, differ
        mut r = a64(0x38401409)     // loop: ldrb w9, [x0], #1
        mut r = a64(0x3840142A)     // ldrb w10, [x1], #1
        mut r = a64(0x6B0A013F)     // cmp w9, w10
        mut r = a64(0x54000081)     // b.ne differ
        mut r = a64(0x35FFFF89)     // cbnz w9, loop
        mut r = a64(0xD2800020)     // same: mov x0, #1
        mut r = a64(0xD65F03C0)     // ret
        mut r = a64(0xD2800000)     // differ: mov x0, #0
        mut r = a64(0xD65F03C0)     // ret
    }
    if g_rt_thr == 1 {
        // Where a new thread starts, with its block in x0 and the stack
        // pointer at it (see "Threads and atomics"): no frame, no
        // coroutine, then rt.thread_main(b), which does not return.
        mut g_rt_thr_off = g_code_pos
        mut r = lt_pseudo("rt.thread_start", 2)
        if g_libc == 1 {
            // started by pthread_create on a stack of its own: move to b
            mut r = a64(0x9100001F) // mov sp, x0
        }
        mut r = a64(0xD280001D)     // mov x29, #0
        mut r = a64(0xD280001E)     // mov x30, #0
        mut r = a64(0xD2800014)     // mov x20, #0
        mut r = a64_push()
        mut r = a64_branch(0x94000000, rtl_sym_off(255))
        mut r = a64(0x14000000)     // b .
    }
    if g_libc == 1 {
        // the functions of the .export lines, then the routines of the
        // system calls, which the code before them uses
        mut r = a64_exports()
        mut r = os_stubs()
    }
    mut r = 0
}

// === Calls through the C library ===
//
// With --libc (macOS) and for iOS (g_libc 1) the code makes no system
// call itself.  Apple supports its C library, libSystem, as the only way
// to the kernel, and an app for iOS has to go that way.  Each system call
// of os_nr becomes a call of a function of C, made by a small routine at
// the end of the code (os_stub), which the places that make the call
// reach with
//
//   str x30, [sp, #-16]! ; bl the routine ; ldr x30, [sp], #16
//
// The routine keeps x1 to x17 (a system call changes only x0 and x1, and
// the code around one may keep values in the others), calls the function
// and turns a failure, -1 and errno, into the negative error number, as
// the kernel gives it on Linux.  open and fcntl take a variable number of
// arguments, and Apple's calling convention for arm64 has those on the
// stack, 8 bytes each.  A thread starts with pthread_create and moves to
// the stack that the runtime made for it (a64_runtime).
//
// The functions of the .extern lines are functions of C as well
// (a64_ccall), and every .export line gives a function of C, NAME, that
// calls the function of alang (a64_export).  The types of a line say how
// each value goes (see "Functions of C" in dfvm/ASSEMBLY.md): whole
// numbers and strings in x0 to x7, floats in d0 to d7 (s0 to s7 for an
// f32), a slice as two whole numbers, the address and the length, the
// rest on the stack at their own size, and a result in x0 or d0 (a slice
// in x0 and x1).

// The function of C that makes system call "call" of os_nr, or 0 for the
// calls that os_stub writes in its own way.
fn os_cname(call: i64) (r: string)
{
    mut r = 0
    if call == SYS_READ { mut r = "read" }
    if call == SYS_WRITE { mut r = "write" }
    if call == SYS_OPEN { mut r = "open" }
    if call == SYS_CLOSE { mut r = "close" }
    if call == SYS_EXIT { mut r = "_exit" }
    if call == SYS_UNLINK { mut r = "unlink" }
    if call == SYS_MMAP { mut r = "mmap" }
    if call == SYS_MUNMAP { mut r = "munmap" }
    if call == SYS_MPROTECT { mut r = "mprotect" }
    if call == SYS_LSEEK { mut r = "lseek" }
    if call == SYS_SOCKET { mut r = "socket" }
    if call == SYS_BIND { mut r = "bind" }
    if call == SYS_LISTEN { mut r = "listen" }
    if call == SYS_ACCEPT { mut r = "accept" }
    if call == SYS_CONNECT { mut r = "connect" }
    if call == SYS_SENDTO { mut r = "sendto" }
    if call == SYS_RECVFROM { mut r = "recvfrom" }
    if call == SYS_SETSOCKOPT { mut r = "setsockopt" }
    if call == SYS_GETSOCKOPT { mut r = "getsockopt" }
    if call == SYS_POLL { mut r = "poll" }
    if call == SYS_FCNTL { mut r = "fcntl" }
    if call == SYS_CPU_COUNT { mut r = "sysctl" }
    if call == SYS_YIELD { mut r = "sched_yield" }
    if call == SYS_WRITEV { mut r = "writev" }
    if call == SYS_SOCKETPAIR { mut r = "socketpair" }
    if call == SYS_GETPEERNAME { mut r = "getpeername" }
    if call == SYS_GETTIMEOFDAY { mut r = "gettimeofday" }
    if call == SYS_GETENTROPY { mut r = "getentropy" }
    if call == SYS_FSYNC { mut r = "fsync" }
    if call == SYS_FTRUNCATE { mut r = "ftruncate" }
    if call == SYS_GETRUSAGE { mut r = "getrusage" }
    if call == SYS_FORK { mut r = "fork" }
    if call == SYS_EXECVE { mut r = "execve" }
    if call == SYS_WAIT4 { mut r = "wait4" }
    if call == SYS_DUP2 { mut r = "dup2" }
}

// 1 when the function of C for system call "call" gives an int, 32 bits,
// and 0 when it gives 64 bits (a size or an address).
fn os_cint(call: i64) (r: i64)
{
    mut r = 1
    if call == SYS_READ { mut r = 0 }
    if call == SYS_WRITE { mut r = 0 }
    if call == SYS_MMAP { mut r = 0 }
    if call == SYS_LSEEK { mut r = 0 }
    if call == SYS_SENDTO { mut r = 0 }
    if call == SYS_RECVFROM { mut r = 0 }
    if call == SYS_WRITEV { mut r = 0 }
}

// The number of the function of C named by len bytes at the address
// name; the name is added on first use.
fn cx_index(name: string, len: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let same: i64 = 0
    let p: i64 = 0
    mut r = 0 - 1
    mut i = 0
    while i < g_cx_n {
        if __mem_load(g_cx_len + i * 8) == len {
            mut p = __mem_load(g_cx_ptr + i * 8)
            mut same = 1
            mut j = 0
            while j < len {
                if __byte_load(p, j) != __byte_load(name, j) {
                    mut same = 0
                }
                mut j = j + 1
            }
            if same == 1 {
                if r < 0 {
                    mut r = i
                }
            }
        }
        mut i = i + 1
    }
    if r < 0 {
        if g_cx_n >= 4096 {
            mut r = fail("too many functions of C (limit 4096)")
            mut r = 0
        } else {
            __mem_store(g_cx_ptr + g_cx_n * 8, name)
            __mem_store(g_cx_len + g_cx_n * 8, len)
            mut r = g_cx_n
            mut g_cx_n = g_cx_n + 1
        }
    }
}

// bl to the function of C named by len bytes at the address name, or by
// the string lit (a64_bl_c).
fn a64_bl_cx(name: string, len: i64) (r: i64)
{
    let k: i64 = 0
    mut k = cx_index(name, len)
    mut r = reloc(4, k)
    mut r = a64(0x94000000)
}

fn a64_bl_c(lit: string) (r: i64)
{
    mut r = a64_bl_cx(lit, str_len(lit))
}

// stp (load 0) or ldp (load 1) of the registers a and b, x registers
// (fp 0) or d registers (fp 1), at sp + off.
fn a64_pair(load: i64, fp: i64, a: i64, b: i64, off: i64) (r: i64)
{
    let base: i64 = 0
    mut base = 0xA9000000
    if fp == 1 {
        mut base = 0x6D000000
    }
    if load == 1 {
        mut base = base | 0x400000
    }
    mut r = a64(base | (((off / 8) & 127) << 15) | (b << 10) | (31 << 5) | a)
}

// Keep (load 0) or restore (load 1) x1 to x17 in the frame of a routine
// of os_stub: at sp + 16 to sp + 152.
fn a64_stub_regs(load: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < 8 {
        mut r = a64_pair(load, 0, 1 + 2 * i, 2 + 2 * i, 16 + 16 * i)
        mut i = i + 1
    }
    if load == 1 {
        // ldr x17, [sp, #144]
        mut r = a64(0xF9404BF1)
    } else {
        // str x17, [sp, #144]
        mut r = a64(0xF9004BF1)
    }
}

// The routine that makes system call "call" through the C library, with
// the arguments in x0 to x5 as for the kernel and the result in x0.
fn os_stub(call: i64) (r: i64)
{
    let name: string = 0
    let errno: i64 = 0
    // stp x29, x30, [sp, #-160]! ; mov x29, sp ; keep x1 to x17
    mut r = a64(0xA9B67BFD)
    mut r = a64(0x910003FD)
    mut r = a64_stub_regs(0)
    mut errno = 1
    if call == SYS_WAIT {
        // thread_wait: os_sync_wait_on_address(address, value, 4, 0) in
        // place of ulock_wait(UL_COMPARE_AND_WAIT, address, value, 0).
        // mov x0, x1 ; mov x1, x2 ; mov x2, #4 ; mov x3, #0
        mut r = a64(0xAA0103E0)
        mut r = a64(0xAA0203E1)
        mut r = a64(0xD2800082)
        mut r = a64(0xD2800003)
        mut r = a64_bl_c("os_sync_wait_on_address")
        // sxtw x0, w0
        mut r = a64(0x93407C00)
    }
    if call == SYS_WAKE {
        // thread_wake: os_sync_wake_by_address_any(address, 4, 0), or
        // _all when ulock_wake was asked to wake all (ULF_WAKE_ALL, 0x100,
        // in x0).  mov x9, x0 ; mov x0, x1 ; mov x1, #4 ; mov x2, #0 ;
        // tbnz x9, #8, all ; bl any ; b done ; all: bl all ; done:
        // sxtw x0, w0
        mut r = a64(0xAA0003E9)
        mut r = a64(0xAA0103E0)
        mut r = a64(0xD2800081)
        mut r = a64(0xD2800002)
        mut r = a64(0x37400069)
        mut r = a64_bl_c("os_sync_wake_by_address_any")
        mut r = a64(0x14000002)
        mut r = a64_bl_c("os_sync_wake_by_address_all")
        mut r = a64(0x93407C00)
    }
    if call == SYS_THREAD_START {
        // thread_start: pthread_create(x0 = where the thread is kept,
        // 0, x2 = where it starts, x3 = its block), which gives 0 or the
        // error number, then pthread_detach of the thread.
        // str x0, [sp, #152] ; bl pthread_create ; sxtw x0, w0 ;
        // neg x0, x0 ; cbnz x0, done ; ldr x0, [sp, #152] ; ldr x0, [x0] ;
        // bl pthread_detach ; mov x0, #0 ; done:
        mut r = a64(0xF9004FE0)
        mut r = a64_bl_c("pthread_create")
        mut r = a64(0x93407C00)
        mut r = a64(0xCB0003E0)
        mut r = a64(0xB50000A0)
        mut r = a64(0xF9404FE0)
        mut r = a64(0xF9400000)
        mut r = a64_bl_c("pthread_detach")
        mut r = a64(0xD2800000)
        mut errno = 0
    }
    if call != SYS_WAIT {
        if call != SYS_WAKE {
            if call != SYS_THREAD_START {
                mut name = os_cname(call)
                if name == 0 {
                    mut r = fail("internal: this system call has no function of C")
                    mut name = "abort"
                }
                if (call == SYS_OPEN) | (call == SYS_FCNTL) {
                    // the third argument is one of the variable part:
                    // sub sp, sp, #16 ; str x2, [sp] ; bl ; add sp, sp, #16
                    mut r = a64(0xD10043FF)
                    mut r = a64(0xF90003E2)
                    mut r = a64_bl_c(name)
                    mut r = a64(0x910043FF)
                } else {
                    mut r = a64_bl_c(name)
                }
                if os_cint(call) == 1 {
                    // sxtw x0, w0
                    mut r = a64(0x93407C00)
                }
            }
        }
    }
    if errno == 1 {
        // cmn x0, #1 ; b.ne done ; bl __error ; ldrsw x0, [x0] ;
        // neg x0, x0 ; done:
        mut r = a64(0xB100041F)
        mut r = a64(0x54000081)
        mut r = a64_bl_c("__error")
        mut r = a64(0xB9800000)
        mut r = a64(0xCB0003E0)
    }
    // restore x1 to x17 ; ldp x29, x30, [sp], #160 ; ret
    mut r = a64_stub_regs(1)
    mut r = a64(0xA8CA7BFD)
    mut r = a64(0xD65F03C0)
}

// The routines of os_stub that the code uses, at the end of the code.
fn os_stubs() (r: i64)
{
    let i: i64 = 0
    mut i = 1
    while i < 49 {
        if __mem_load(g_os_use + i * 8) == 1 {
            __mem_store(g_os_off + i * 8, g_code_pos)
            mut r = os_stub(i)
        }
        mut i = i + 1
    }
    mut r = 0
}

// thread_start(b) with the C library: pthread_create(&thread, 0, where
// threads start, b) and pthread_detach (os_stub 26).  The result is 0,
// or the negative error number.
fn a64_thread_libc() (r: i64)
{
    mut r = a64_code_addr(g_rt_thr_off)
    mut r = a64(0xAA0003E2)     // mov x2, x0
    mut r = a64(0xF94003E3)     // ldr x3, [sp]          b
    mut r = a64(0xD10043FF)     // sub sp, sp, #16
    mut r = a64(0x910003E0)     // mov x0, sp
    mut r = a64(0xD2800001)     // mov x1, #0
    mut r = a64_syscall(SYS_THREAD_START)
    mut r = a64(0x910043FF)     // add sp, sp, #16
    mut r = a64(0xF90003E0)     // str x0, [sp]
}

// --- functions of C ---

// How a type of an .extern or .export line goes in the C calling
// convention: 1 in an x register (whole numbers, bool, string, and each
// half of a slice as an i64), 2 in a d register (f64), 3 in an s register
// (f32).
fn ctype_class(t: i64) (r: i64)
{
    mut r = 1
    if t == 10 { mut r = 2 }
    if t == 9 { mut r = 3 }
}

// The size of a value of type t on the stack.
fn ctype_size(t: i64) (r: i64)
{
    mut r = 8
    if t == 1 { mut r = 1 }
    if t == 2 { mut r = 1 }
    if t == 12 { mut r = 1 }
    if t == 3 { mut r = 2 }
    if t == 4 { mut r = 2 }
    if t == 5 { mut r = 4 }
    if t == 6 { mut r = 4 }
    if t == 9 { mut r = 4 }
}

// The place of the next value of type t (a whole number for each half of
// a slice): g_cc_reg is its register, or -1 when it goes on the stack at
// g_cc_stk.  Apple's arm64 convention puts a value on the stack at its
// own size and alignment, not in 8 bytes.  cc_start begins a list.
fn cc_start() (r: i64)
{
    mut g_cc_ngrn = 0
    mut g_cc_nsrn = 0
    mut g_cc_nsaa = 0
    mut r = 0
}

fn cc_place(t: i64) (r: i64)
{
    let sz: i64 = 0
    mut g_cc_reg = 0 - 1
    if ctype_class(t) >= 2 {
        if g_cc_nsrn < 8 {
            mut g_cc_reg = g_cc_nsrn
            mut g_cc_nsrn = g_cc_nsrn + 1
        }
    } else {
        if g_cc_ngrn < 8 {
            mut g_cc_reg = g_cc_ngrn
            mut g_cc_ngrn = g_cc_ngrn + 1
        }
    }
    if g_cc_reg < 0 {
        mut sz = ctype_size(t)
        mut g_cc_nsaa = ((g_cc_nsaa + sz - 1) / sz) * sz
        mut g_cc_stk = g_cc_nsaa
        mut g_cc_nsaa = g_cc_nsaa + sz
    }
    mut r = 0
}

// The type of part "part" of a value of type t: a slice is two i64.
fn ctype_part(t: i64) (r: i64)
{
    mut r = t
    if t > 16 { mut r = 7 }
}

// A whole number in w<rg> for C, cut to its type: Apple's convention has
// the caller widen a value below 32 bits to 32, and a bool is 0 or 1.
fn a64_cnarrow(t: i64, rg: i64) (r: i64)
{
    if t == 1 { mut r = a64(0x13001C00 | (rg << 5) | rg) }
    if t == 2 { mut r = a64(0x53001C00 | (rg << 5) | rg) }
    if t == 3 { mut r = a64(0x13003C00 | (rg << 5) | rg) }
    if t == 4 { mut r = a64(0x53003C00 | (rg << 5) | rg) }
    if t == 12 {
        // cmp x<rg>, #0 ; cset w<rg>, ne
        mut r = a64(0xF100001F | (rg << 5))
        mut r = a64(0x1A9F07E0 | rg)
    }
    mut r = 0
}

// Store register rg (w or x, or s or d for a float), the argument of
// type t, at sp + off among the arguments on the stack.
fn a64_cstore(t: i64, rg: i64, off: i64) (r: i64)
{
    let sz: i64 = 0
    mut sz = ctype_size(t)
    if sz == 1 { mut r = a64(0x390003E0 | (off << 10) | rg) }
    if sz == 2 { mut r = a64(0x790003E0 | ((off / 2) << 10) | rg) }
    if sz == 4 {
        if t == 9 {
            mut r = a64(0xBD0003E0 | ((off / 4) << 10) | rg)
        } else {
            mut r = a64(0xB90003E0 | ((off / 4) << 10) | rg)
        }
    }
    if sz == 8 {
        if t == 10 {
            mut r = a64(0xFD0003E0 | ((off / 8) << 10) | rg)
        } else {
            mut r = a64(0xF90003E0 | ((off / 8) << 10) | rg)
        }
    }
    mut r = 0
}

// One argument of a call of C: the slot at sp + off, of type t, to the
// place that cc_place gave it.  A value for the stack goes through x9 or
// d16.
fn a64_carg(t: i64, off: i64) (r: i64)
{
    let c: i64 = 0
    let rg: i64 = 0
    mut c = ctype_class(t)
    mut rg = g_cc_reg
    if rg < 0 {
        mut rg = 9
        if c >= 2 { mut rg = 16 }
    }
    if c >= 2 {
        // ldr d<rg>, [sp, #off] ; for an f32: fcvt s<rg>, d<rg>
        mut r = a64(0xFD4003E0 | ((off / 8) << 10) | rg)
        if c == 3 {
            mut r = a64(0x1E624000 | (rg << 5) | rg)
        }
    } else {
        // ldr x<rg>, [sp, #off]
        mut r = a64(0xF94003E0 | ((off / 8) << 10) | rg)
        mut r = a64_cnarrow(t, rg)
    }
    if g_cc_reg < 0 {
        mut r = a64_cstore(t, rg, g_cc_stk)
    }
    mut r = 0
}

// The string at x0, when it is not 0, copied into new memory of the
// program (rt.str_cat with an empty string, a zero word on the stack).
// cbz x0, done ; sub sp, sp, #48 ; str xzr, [sp, #32] ;
// str x0, [sp, #16] ; add x9, sp, #32 ; str x9, [sp] ; bl rt.str_cat ;
// add sp, sp, #48 ; done:
fn a64_str_copy() (r: i64)
{
    mut r = a64(0xB4000100)
    mut r = a64(0xD100C3FF)
    mut r = a64(0xF90013FF)
    mut r = a64(0xF9000BE0)
    mut r = a64(0x910083E9)
    mut r = a64(0xF90003E9)
    mut r = a64_branch(0x94000000, rtl_function(26))
    mut r = a64(0x9100C3FF)
}

// The result of a function of C, of type res, into x0 as a value of the
// program: whole numbers widened from their size, a float as the bits of
// a double, a string copied; a slice stays in x0 and x1 for push_ret2.
fn a64_cres(res: i64) (r: i64)
{
    if res == 0 { mut r = a64(0xD2800000) }
    if res == 1 { mut r = a64(0x93401C00) }
    if res == 2 { mut r = a64(0x53001C00) }
    if res == 3 { mut r = a64(0x93403C00) }
    if res == 4 { mut r = a64(0x53003C00) }
    if res == 5 { mut r = a64(0x93407C00) }
    if res == 6 { mut r = a64(0x2A0003E0) }
    if res == 9 {
        // fcvt d0, s0 ; fmov x0, d0
        mut r = a64(0x1E22C000)
        mut r = a64(0x9E660000)
    }
    if res == 10 { mut r = a64(0x9E660000) }
    if res == 12 {
        // uxtb w0, w0 ; cmp x0, #0 ; cset x0, ne
        mut r = a64(0x53001C00)
        mut r = a64(0xF100001F)
        mut r = a64(0x9A9F07E0)
    }
    if res == 13 { mut r = a64_str_copy() }
    mut r = 0
}

// call @NAME N of the function of .extern line h: a call of the function
// NAME of C.  The arguments are on the stack, the last one on top; room
// for those that go on the stack for C is made below them.
fn a64_ccall(h: i64) (r: i64)
{
    let par: i64 = 0
    let np: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    let j: i64 = 0
    let part: i64 = 0
    let parts: i64 = 0
    let size: i64 = 0
    mut par = __mem_load(g_wh_par + h * 8)
    mut np = __mem_load(g_wh_np + h * 8)
    if host_slots(par, np) != g_b {
        mut r = fail("the call does not give the arguments of the .extern line")
    }
    mut r = cc_start()
    mut i = 0
    while i < np {
        mut t = __byte_load(g_wh_types, par + i)
        mut r = cc_place(ctype_part(t))
        if t > 16 {
            mut r = cc_place(7)
        }
        mut i = i + 1
    }
    mut size = ((g_cc_nsaa + 15) / 16) * 16
    if size > 0 {
        // sub sp, sp, #size
        mut r = a64(0xD10003FF | (size << 10))
    }
    mut r = cc_start()
    mut j = 0
    mut i = 0
    while i < np {
        mut t = __byte_load(g_wh_types, par + i)
        mut parts = 1
        if t > 16 {
            mut parts = 2
        }
        mut part = 0
        while part < parts {
            mut r = cc_place(ctype_part(t))
            mut r = a64_carg(ctype_part(t), size + 16 * (g_b - 1 - j))
            mut j = j + 1
            mut part = part + 1
        }
        mut i = i + 1
    }
    mut r = a64_bl_cx(__mem_load(g_wh_name + h * 8), __mem_load(g_wh_len + h * 8))
    if size > 0 {
        // add sp, sp, #size
        mut r = a64(0x910003FF | (size << 10))
    }
    mut r = a64_cres(__mem_load(g_wh_res + h * 8))
    // add sp, sp, #(16 * arguments) ; push the result
    mut r = a64(0x910003FF | ((g_b * 16) << 10))
    mut r = a64_push()
}

// The value of type t that the C caller of a64_export gave at the place
// of cc_place, into x9 as a value of the program.  The registers x0 to
// x7 are kept at x29 + 160, d0 to d7 at x29 + 224, and the arguments on
// the stack start at x29 + 288.
fn a64_xarg(t: i64) (r: i64)
{
    let c: i64 = 0
    let off: i64 = 0
    let sz: i64 = 0
    mut c = ctype_class(t)
    if g_cc_reg >= 0 {
        if c == 1 {
            mut off = 160 + 8 * g_cc_reg
        } else {
            mut off = 224 + 8 * g_cc_reg
        }
        if c == 3 {
            // ldr s16, [x29, #off]
            mut r = a64(0xBD4003B0 | ((off / 4) << 10))
        } else {
            // ldr x9, [x29, #off]
            mut r = a64(0xF94003A9 | ((off / 8) << 10))
        }
        // widen a whole number from its size
        if t == 1 { mut r = a64(0x93401D29) }
        if t == 2 { mut r = a64(0x53001D29) }
        if t == 3 { mut r = a64(0x93403D29) }
        if t == 4 { mut r = a64(0x53003D29) }
        if t == 5 { mut r = a64(0x93407D29) }
        if t == 6 { mut r = a64(0x2A0903E9) }
    } else {
        mut off = 288 + g_cc_stk
        mut sz = ctype_size(t)
        // ldrsb x9 (i8), ldrb w9 (u8, bool), ldrsh x9, ldrh w9, ldrsw x9,
        // ldr w9, ldr s16 (f32) or ldr x9, at [x29, #off]
        if t == 1 { mut r = a64(0x398003A9 | (off << 10)) }
        if t == 2 { mut r = a64(0x394003A9 | (off << 10)) }
        if t == 12 { mut r = a64(0x394003A9 | (off << 10)) }
        if t == 3 { mut r = a64(0x798003A9 | ((off / 2) << 10)) }
        if t == 4 { mut r = a64(0x794003A9 | ((off / 2) << 10)) }
        if t == 5 { mut r = a64(0xB98003A9 | ((off / 4) << 10)) }
        if t == 6 { mut r = a64(0xB94003A9 | ((off / 4) << 10)) }
        if t == 9 { mut r = a64(0xBD4003B0 | ((off / 4) << 10)) }
        if sz == 8 { mut r = a64(0xF94003A9 | ((off / 8) << 10)) }
    }
    if c == 3 {
        // fcvt d16, s16 ; fmov x9, d16
        mut r = a64(0x1E22C210)
        mut r = a64(0x9E660209)
    }
    if t == 12 {
        // tst w9, #0xff ; cset x9, ne
        mut r = a64(0x72001D3F)
        mut r = a64(0x9A9F07E9)
    }
    if t == 13 {
        // mov x0, x9 ; copy the string ; mov x9, x0
        mut r = a64(0xAA0903E0)
        mut r = a64_str_copy()
        mut r = a64(0xAA0003E9)
    }
    mut r = 0
}

// The result of the function of alang in x0, of type res, as C wants it.
fn a64_xres(res: i64) (r: i64)
{
    if res == 1 { mut r = a64(0x13001C00) }
    if res == 2 { mut r = a64(0x53001C00) }
    if res == 3 { mut r = a64(0x13003C00) }
    if res == 4 { mut r = a64(0x53003C00) }
    if res == 9 {
        // fmov d0, x0 ; fcvt s0, d0
        mut r = a64(0x9E670000)
        mut r = a64(0x1E624000)
    }
    if res == 10 { mut r = a64(0x9E670000) }
    if res == 12 {
        // cmp x0, #0 ; cset w0, ne
        mut r = a64(0xF100001F)
        mut r = a64(0x1A9F07E0)
    }
    mut r = 0
}

// Keep (load 0) or restore (load 1) what C wants kept in the frame of
// a64_export: x19 to x28 at sp + 16, d8 to d15 at sp + 96.  With keep 2,
// also x0 to x7 at sp + 160 and d0 to d7 at sp + 224, the arguments.
fn a64_export_regs(load: i64, args: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < 5 {
        mut r = a64_pair(load, 0, 19 + 2 * i, 20 + 2 * i, 16 + 16 * i)
        mut i = i + 1
    }
    mut i = 0
    while i < 4 {
        mut r = a64_pair(load, 1, 8 + 2 * i, 9 + 2 * i, 96 + 16 * i)
        mut i = i + 1
    }
    if args == 1 {
        mut i = 0
        while i < 4 {
            mut r = a64_pair(load, 0, 2 * i, 2 * i + 1, 160 + 16 * i)
            mut r = a64_pair(load, 1, 2 * i, 2 * i + 1, 224 + 16 * i)
            mut i = i + 1
        }
    }
    mut r = 0
}

// The function NAME of C for .export line x: it keeps what C wants kept,
// runs with no coroutine (x20 0), pushes the arguments as values of the
// program, calls the function and gives its result back as C wants it.
fn a64_export(x: i64) (r: i64)
{
    let par: i64 = 0
    let np: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    let part: i64 = 0
    let parts: i64 = 0
    let idx: i64 = 0
    let f: i64 = 0
    let target: i64 = 0
    mut par = __mem_load(g_wx_par + x * 8)
    mut np = __mem_load(g_wx_np + x * 8)
    mut idx = __mem_load(g_wx_sym + x * 8)
    mut f = sym_find(2, 0, __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
    mut target = 0
    if f >= 0 {
        mut target = __mem_load(g_sym_val + f * 8)
    }
    // stp x29, x30, [sp, #-288]! ; mov x29, sp ; keep the registers ;
    // mov x20, #0
    mut r = a64(0xA9AE7BFD)
    mut r = a64(0x910003FD)
    mut r = a64_export_regs(0, 1)
    mut r = a64(0xD2800014)
    mut r = cc_start()
    mut i = 0
    while i < np {
        mut t = __byte_load(g_wh_types, par + i)
        mut parts = 1
        if t > 16 {
            mut parts = 2
        }
        mut part = 0
        while part < parts {
            mut r = cc_place(ctype_part(t))
            mut r = a64_xarg(ctype_part(t))
            // str x9, [sp, #-16]!
            mut r = a64(0xF81F0FE9)
            mut part = part + 1
        }
        mut i = i + 1
    }
    // bl the function ; mov sp, x29 ; the result
    mut r = a64_branch(0x94000000, target)
    mut r = a64(0x910003BF)
    mut r = a64_xres(__mem_load(g_wx_res + x * 8))
    // restore the registers ; ldp x29, x30, [sp], #288 ; ret
    mut r = a64_export_regs(1, 0)
    mut r = a64(0xA8D27BFD)
    mut r = a64(0xD65F03C0)
}

// The functions of the .export lines, at the end of the code.
fn a64_exports() (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < g_wx_n {
        __mem_store(g_wx_off + i * 8, g_code_pos)
        mut r = a64_export(i)
        mut i = i + 1
    }
    mut r = 0
}

// === Machine code: x86-64 ===
//
// rax and rcx hold operands, rbx points at the data, rbp is the frame
// pointer.  Every value on the DFVM stack takes 8 bytes of the machine
// stack.  Slot n is at rbp - 16 - 8 * n (the caller's rbx is at rbp - 8).
// r13 to r15 are never written here: a register function has its locals
// there.

// Write n bytes given as one hexadecimal number, first byte first:
// xb(3, 0x4889E5) writes 48 89 E5.
fn xb(n: i64, v: i64) (r: i64)
{
    let i: i64 = 0
    mut i = n
    while i > 0 {
        mut i = i - 1
        mut r = code8((v >> (i * 8)) & 255)
    }
    mut r = 0
}

// The 32-bit distance from the end of the 4 bytes written here to the
// code offset target.
fn x64_rel32(target: i64) (r: i64)
{
    mut r = code32(target - (g_code_pos + 4))
}

// An instruction with a slot as its memory operand.  short_op is the
// two-byte form that takes an 8-bit displacement, long_op the one that
// takes 32 bits (for example FF 75 and FF B5 for push).
fn x64_slot(slot: i64, short_op: i64, long_op: i64) (r: i64)
{
    let disp: i64 = 0
    mut disp = 0 - (16 + slot * 8)
    if disp >= 0 - 128 {
        mut r = xb(2, short_op)
        mut r = code8(disp)
    } else {
        mut r = xb(2, long_op)
        mut r = code32(disp)
    }
    mut r = 0
}

// The comparisons: pop rcx ; pop rax ; cmp rax, rcx ; setCC al ;
// movzx eax, al ; push rax
fn x64_compare(setcc: i64) (r: i64)
{
    mut r = xb(2, 0x5958)
    mut r = xb(3, 0x4839C8)
    mut r = code8(0x0F)
    mut r = code8(setcc)
    mut r = code8(0xC0)
    mut r = xb(3, 0x0FB6C0)
    mut r = code8(0x50)
    mut r = 0
}

// The system call "call" (a number of os_nr) with its arguments already
// in rdi, rsi, rdx, r10, r8 and r9: mov eax, number ; syscall
fn x64_syscall(call: i64) (r: i64)
{
    mut r = code8(0xB8)
    mut r = code32(os_nr(call))
    mut r = xb(2, 0x0F05)
    mut r = 0
}

// Behind a system call whose result is used: where the kernel reports a
// failure with the carry flag (os_carry), the positive error number in
// rax becomes negative.  jnc over ; neg rax ; over:
fn x64_sys_error() (r: i64)
{
    if os_carry() == 1 {
        mut r = xb(5, 0x730348F7D8)
    }
    mut r = 0
}

fn x64_exit0() (r: i64)
{
    // xor edi, edi ; exit
    mut r = xb(2, 0x31FF)
    mut r = x64_syscall(SYS_EXIT)
    mut r = 0
}

// The float builtins that are machine code (see a64_float_builtin).
fn x64_float_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            // pop rcx ; pop rax ; movq xmm0, rax ; movq xmm1, rcx
            mut r = xb(2, 0x5958)
            mut r = xb(5, 0x66480F6EC0)
            mut r = xb(5, 0x66480F6EC9)
            if g_a == BI_FEQ {
                // cmpeqsd xmm0, xmm1 ; movq rax, xmm0 ; and eax, 1
                mut r = xb(5, 0xF20FC2C100)
                mut r = xb(5, 0x66480F7EC0)
                mut r = xb(3, 0x83E001)
            } else {
                // a < b as b > a: ucomisd sets the carry for a NaN, so
                // only above and above or equal are false then
                if g_a <= BI_FLE {
                    mut r = xb(4, 0x660F2EC8)       // ucomisd xmm1, xmm0
                } else {
                    mut r = xb(4, 0x660F2EC1)       // ucomisd xmm0, xmm1
                }
                // seta al or setae al ; movzx eax, al
                if g_a == BI_FLT { mut r = xb(3, 0x0F97C0) }
                if g_a == BI_FLE { mut r = xb(3, 0x0F93C0) }
                if g_a == BI_FGT { mut r = xb(3, 0x0F97C0) }
                if g_a == BI_FGE { mut r = xb(3, 0x0F93C0) }
                mut r = xb(3, 0x0FB6C0)
            }
            mut r = code8(0x50)
            mut done = 1
        }
    }
    if g_a >= BI_FADD {
        if g_a <= BI_FDIV {
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            // pop rcx ; pop rax ; movq xmm0, rax ; movq xmm1, rcx
            mut r = xb(2, 0x5958)
            mut r = xb(5, 0x66480F6EC0)
            mut r = xb(5, 0x66480F6EC9)
            // addsd, subsd, mulsd or divsd xmm0, xmm1
            if g_a == BI_FADD { mut r = xb(4, 0xF20F58C1) }
            if g_a == BI_FSUB { mut r = xb(4, 0xF20F5CC1) }
            if g_a == BI_FMUL { mut r = xb(4, 0xF20F59C1) }
            if g_a == BI_FDIV { mut r = xb(4, 0xF20F5EC1) }
            // movq rax, xmm0 ; push rax
            mut r = xb(5, 0x66480F7EC0)
            mut r = code8(0x50)
            mut done = 1
        }
    }
    if g_a == BI_F2I {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // pop rax ; movq xmm0, rax ; cvttsd2si rax, xmm0
        mut r = code8(0x58)
        mut r = xb(5, 0x66480F6EC0)
        mut r = xb(5, 0xF2480F2CC0)
        // -2^63 is also what cvttsd2si gives for a float out of range and
        // for NaN.  The other processors give the nearest number and 0,
        // so this does too:
        // cmp rax, 1 ; jno done ; xorps xmm1, xmm1 ; ucomisd xmm0, xmm1 ;
        // jp nan ; jbe done ; dec rax ; jmp done ; nan: xor eax, eax ;
        // done: push rax
        mut r = xb(6, 0x4883F8017112)
        mut r = xb(7, 0x0F57C9660F2EC1)
        mut r = xb(4, 0x7A077607)
        mut r = xb(5, 0x48FFC8EB02)
        mut r = xb(2, 0x31C0)
        mut r = code8(0x50)
        mut done = 1
    }
    if g_a == BI_I2F {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // pop rax ; cvtsi2sd xmm0, rax ; movq rax, xmm0 ; push rax
        mut r = code8(0x58)
        mut r = xb(5, 0xF2480F2AC0)
        mut r = xb(5, 0x66480F7EC0)
        mut r = code8(0x50)
        mut done = 1
    }
    if g_a == BI_F32_ROUND {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // f32_round: mov rax, [rsp] ; movq xmm0, rax ; cvtsd2ss xmm0, xmm0 ;
        // cvtss2sd xmm0, xmm0 ; movq rax, xmm0 ; mov [rsp], rax
        mut r = xb(4, 0x488B0424)
        mut r = xb(5, 0x66480F6EC0)
        mut r = xb(4, 0xF20F5AC0)
        mut r = xb(4, 0xF30F5AC0)
        mut r = xb(5, 0x66480F7EC0)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    mut r = done
}

// The memory builtins that are machine code (see a64_mem_builtin).
fn x64_mem_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a == BI_OS_RELEASE {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // mov rsi, [rsp] ; mov rdi, [rsp + 8] ; munmap ; add rsp, 8 ;
        // mov [rsp], rax
        mut r = xb(4, 0x488B3424)
        mut r = xb(5, 0x488B7C2408)
        mut r = x64_syscall(SYS_MUNMAP)
        mut r = x64_sys_error()
        mut r = xb(4, 0x4883C408)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_PREFETCH {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; prefetcht0 [rax] ; mov qword [rsp], 0
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x0F1808)
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
        mut done = 1
    }
    if g_a == BI_MEM_LOAD_F32 {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; cvtss2sd xmm0, dword [rax] ; movq rax, xmm0 ;
        // mov [rsp], rax
        mut r = xb(4, 0x488B0424)
        mut r = xb(4, 0xF30F5A00)
        mut r = xb(5, 0x66480F7EC0)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_MEM_STORE_F32 {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // mov rsi, [rsp] ; mov rdi, [rsp + 8] ; movq xmm0, rsi ;
        // cvtsd2ss xmm0, xmm0 ; movss [rdi], xmm0 ; add rsp, 8 ;
        // mov qword [rsp], 0
        mut r = xb(4, 0x488B3424)
        mut r = xb(5, 0x488B7C2408)
        mut r = xb(5, 0x66480F6EC6)
        mut r = xb(4, 0xF20F5AC0)
        mut r = xb(4, 0xF30F1107)
        mut r = xb(4, 0x4883C408)
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
        mut done = 1
    }
    if g_a == BI_MEM_LOAD_BF16 {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; movzx eax, word [rax] ; shl eax, 16 ;
        // movd xmm0, eax ; cvtss2sd xmm0, xmm0 ; movq rax, xmm0 ;
        // mov [rsp], rax
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x0FB700)
        mut r = xb(3, 0xC1E010)
        mut r = xb(4, 0x660F6EC0)
        mut r = xb(4, 0xF30F5AC0)
        mut r = xb(5, 0x66480F7EC0)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    mut r = done
}

// The builtins 50 to 72: the system calls by name and the numbers of the
// target (see a64_os_builtin).
fn x64_os_builtin() (r: i64)
{
    let done: i64 = 0
    let i: i64 = 0
    let src: i64 = 0
    mut done = 0
    if g_a == BI_OS_POLL {
        // os_poll(descriptors, count, milliseconds)
        mut r = oc_plain(SYS_POLL, 3)
        mut done = 2
    } else {
        if os_call(g_a) == 1 {
            mut done = 2
        }
    }
    if done == 2 {
        if g_b != g_oc_args {
            mut r = fail_count(g_oc_args)
        }
        mut i = 0
        while i < g_oc_n {
            mut src = __mem_load(g_oc_src + i * 8)
            if src >= 0 {
                // mov <register i>, [rsp + 8 * (arguments - 1 - src)]
                if i == 0 { mut r = xb(4, 0x488BBC24) }
                if i == 1 { mut r = xb(4, 0x488BB424) }
                if i == 2 { mut r = xb(4, 0x488B9424) }
                if i == 3 { mut r = xb(4, 0x4C8B9424) }
                if i == 4 { mut r = xb(4, 0x4C8B8424) }
                if i == 5 { mut r = xb(4, 0x4C8B8C24) }
                mut r = code32(8 * (g_oc_args - 1 - src))
            } else {
                // mov <register i>, number (32 bits with the sign)
                if i == 0 { mut r = xb(3, 0x48C7C7) }
                if i == 1 { mut r = xb(3, 0x48C7C6) }
                if i == 2 { mut r = xb(3, 0x48C7C2) }
                if i == 3 { mut r = xb(3, 0x49C7C2) }
                if i == 4 { mut r = xb(3, 0x49C7C0) }
                if i == 5 { mut r = xb(3, 0x49C7C1) }
                mut r = code32(__mem_load(g_oc_val + i * 8))
            }
            mut i = i + 1
        }
        mut r = x64_syscall(g_oc_call)
        mut r = x64_sys_error()
        if g_oc_args > 1 {
            // add rsp, 8 * (arguments - 1)
            mut r = xb(3, 0x4881C4)
            mut r = code32(8 * (g_oc_args - 1))
        }
        if g_oc_args == 0 {
            // push rax (no argument to replace)
            mut r = code8(0x50)
        } else {
            // mov [rsp], rax
            mut r = xb(4, 0x48890424)
        }
        mut done = 1
    }
    if g_a == BI_OS_SET_NONBLOCK {
        // os_set_nonblock(fd): fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) |
        // O_NONBLOCK)
        if g_b != 1 {
            mut r = fail_count(1)
        }
        // mov rdi, [rsp] ; mov esi, 3 ; xor edx, edx ; fcntl
        mut r = xb(4, 0x488B3C24)
        mut r = xb(5, 0xBE03000000)
        mut r = xb(2, 0x31D2)
        mut r = x64_syscall(SYS_FCNTL)
        mut r = x64_sys_error()
        // mov rdx, rax ; or rdx, O_NONBLOCK ; mov rdi, [rsp] ; mov esi, 4 ;
        // fcntl ; mov [rsp], rax
        mut r = xb(3, 0x4889C2)
        mut r = xb(3, 0x4881CA)
        mut r = code32(os_value(3))
        mut r = xb(4, 0x488B3C24)
        mut r = xb(5, 0xBE04000000)
        mut r = x64_syscall(SYS_FCNTL)
        mut r = x64_sys_error()
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_CLOCK_NS {
        // clock_ns(): clock_gettime(CLOCK_MONOTONIC, two words on the
        // stack), seconds * 1000000000 + nanoseconds.  The clock is 1 on
        // Linux and 4 on FreeBSD.  sub rsp, 16 ; mov edi, clock ;
        // mov rsi, rsp ; clock_gettime ; imul rax, [rsp], 1000000000 ;
        // add rax, [rsp + 8] ; add rsp, 16 ; push rax
        if g_b != 0 {
            mut r = fail_count(0)
        }
        mut r = xb(4, 0x4883EC10)
        mut r = code8(0xBF)
        mut r = code32(os_pick(1, 1, 1, 4))
        mut r = xb(3, 0x4889E6)
        mut r = x64_syscall(SYS_CLOCK_GETTIME)
        mut r = xb(4, 0x48690424)
        mut r = code32(1000000000)
        mut r = xb(5, 0x4803442408)
        mut r = xb(4, 0x4883C410)
        mut r = code8(0x50)
        mut done = 1
    }
    if os_number(g_a) == 1 {
        if g_b != 0 {
            mut r = fail_count(0)
        }
        // push number
        mut r = code8(0x68)
        mut r = code32(__mem_load(g_oc_val))
        mut done = 1
    }
    mut r = done
}

// The builtins 80 to 99 that are machine code (see a64_par_builtin).
fn x64_par_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a == BI_ATOMIC_LOAD {
        // atomic_load(address): mov rax, [rsp] ; mov rax, [rax] ;
        // mov [rsp], rax
        if g_b != 1 { mut r = fail_count(1) }
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x488B00)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_ATOMIC_STORE {
        // atomic_store(address, value): pop rcx ; mov rax, [rsp] ;
        // xchg [rax], rcx ; mov qword [rsp], 0
        if g_b != 2 { mut r = fail_count(2) }
        mut r = code8(0x59)
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x488708)
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
        mut done = 1
    }
    if g_a == BI_ATOMIC_ADD {
        // atomic_add(address, value): pop rcx ; mov rax, [rsp] ;
        // lock xadd [rax], rcx ; mov [rsp], rcx
        if g_b != 2 { mut r = fail_count(2) }
        mut r = code8(0x59)
        mut r = xb(4, 0x488B0424)
        mut r = xb(5, 0xF0480FC108)
        mut r = xb(4, 0x48890C24)
        mut done = 1
    }
    if g_a == BI_ATOMIC_CAS {
        // atomic_cas(address, expected, new): pop rcx ; pop rax ;
        // mov rdx, [rsp] ; lock cmpxchg [rdx], rcx ; mov [rsp], rax
        if g_b != 3 { mut r = fail_count(3) }
        mut r = xb(2, 0x5958)
        mut r = xb(4, 0x488B1424)
        mut r = xb(5, 0xF0480FB10A)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_ATOMIC_SWAP {
        // atomic_swap(address, value): pop rcx ; mov rax, [rsp] ;
        // xchg [rax], rcx ; mov [rsp], rcx
        if g_b != 2 { mut r = fail_count(2) }
        mut r = code8(0x59)
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x488708)
        mut r = xb(4, 0x48890C24)
        mut done = 1
    }
    if g_a == BI_FENCE {
        // fence(): mfence ; push 0
        if g_b != 0 { mut r = fail_count(0) }
        mut r = xb(3, 0x0FAEF0)
        mut r = xb(2, 0x6A00)
        mut done = 1
    }
    if g_a == BI_CPU_COUNT {
        if g_b != 0 { mut r = fail_count(0) }
        if g_os == OS_LINUX {
            // cpu_count() on Linux (see a64_par_builtin)
            mut r = xb(7, 0x4881EC80000000)     // sub rsp, 128
            mut r = xb(3, 0x4889E7)             // mov rdi, rsp
            mut r = xb(5, 0xB910000000)         // mov ecx, 16
            mut r = xb(2, 0x31C0)               // xor eax, eax
            mut r = xb(3, 0xF348AB)             // rep stosq
            mut r = xb(2, 0x31FF)               // xor edi, edi
            mut r = xb(5, 0xBE80000000)         // mov esi, 128
            mut r = xb(3, 0x4889E2)             // mov rdx, rsp
            mut r = x64_syscall(SYS_CPU_COUNT)
            mut r = xb(2, 0x31C9)               // xor ecx, ecx
            mut r = xb(3, 0x4889E6)             // mov rsi, rsp
            mut r = xb(5, 0xBA10000000)         // mov edx, 16
            mut r = xb(3, 0x488B06)             // word: mov rax, [rsi]
            mut r = xb(3, 0x4885C0)             // bit: test rax, rax
            mut r = xb(2, 0x740C)               // jz next
            mut r = xb(4, 0x488D78FF)           // lea rdi, [rax - 1]
            mut r = xb(3, 0x4821F8)             // and rax, rdi
            mut r = xb(3, 0x48FFC1)             // inc rcx
            mut r = xb(2, 0xEBEF)               // jmp bit
            mut r = xb(4, 0x4883C608)           // next: add rsi, 8
            mut r = xb(2, 0xFFCA)               // dec edx
            mut r = xb(2, 0x75E4)               // jnz word
            mut r = xb(7, 0x4881C480000000)     // add rsp, 128
            mut r = xb(3, 0x4885C9)             // test rcx, rcx
            mut r = xb(2, 0x7505)               // jnz over
            mut r = xb(5, 0xB901000000)         // mov ecx, 1
            mut r = code8(0x51)                 // over: push rcx
        } else {
            // cpu_count() on FreeBSD: sysctl of hw.ncpu (6, 3)
            mut r = xb(4, 0x4883EC20)           // sub rsp, 32
            mut r = xb(2, 0x48B8)               // mov rax, 0x300000006
            mut r = code64(0x300000006)
            mut r = xb(4, 0x48890424)           // mov [rsp], rax
            mut r = xb(5, 0x48C7442408)         // mov qword [rsp + 8], 0
            mut r = code32(0)
            mut r = xb(5, 0x48C7442410)         // mov qword [rsp + 16], 4
            mut r = code32(4)
            mut r = xb(3, 0x4889E7)             // mov rdi, rsp
            mut r = xb(5, 0xBE02000000)         // mov esi, 2
            mut r = xb(5, 0x488D542408)         // lea rdx, [rsp + 8]
            mut r = xb(5, 0x4C8D542410)         // lea r10, [rsp + 16]
            mut r = xb(3, 0x4531C0)             // xor r8d, r8d
            mut r = xb(3, 0x4531C9)             // xor r9d, r9d
            mut r = x64_syscall(SYS_CPU_COUNT)
            mut r = xb(2, 0x7309)               // jnc good
            mut r = xb(5, 0x48C7442408)         // mov qword [rsp + 8], 0
            mut r = code32(0)
            mut r = xb(4, 0x8B442408)           // good: mov eax, [rsp + 8]
            mut r = xb(4, 0x4883C420)           // add rsp, 32
            mut r = xb(4, 0x4883F801)           // cmp rax, 1
            mut r = xb(2, 0x7D05)               // jge over
            mut r = xb(5, 0xB801000000)         // mov eax, 1
            mut r = code8(0x50)                 // over: push rax
        }
        mut done = 1
    }
    if g_a == BI_THREAD_START {
        if g_b != 1 { mut r = fail_count(1) }
        mut g_rt_thr = 1
        if g_os == OS_LINUX {
            // thread_start(b) on Linux (see a64_thread_linux):
            // mov edi, flags ; mov rsi, [rsp] ; xor edx, edx ;
            // xor r10d, r10d ; xor r8d, r8d ; clone ; test rax, rax ;
            // jnz parent ; mov rdi, rsi ; jmp start ; parent:
            // mov [rsp], rax
            mut r = xb(5, 0xBF000F0500)
            mut r = xb(4, 0x488B3424)
            mut r = xb(2, 0x31D2)
            mut r = xb(3, 0x4531D2)
            mut r = xb(3, 0x4531C0)
            mut r = x64_syscall(SYS_THREAD_START)
            mut r = xb(3, 0x4885C0)
            mut r = xb(2, 0x7508)
            mut r = xb(3, 0x4889F7)
            mut r = code8(0xE9)
            mut r = x64_rel32(g_rt_thr_off)
            mut r = xb(4, 0x48890424)
        } else {
            // thread_start(b) on FreeBSD (see a64_thread_freebsd)
            mut r = xb(4, 0x488B0424)           // mov rax, [rsp]
            mut r = xb(4, 0x4883EC70)           // sub rsp, 112
            mut r = xb(3, 0x4889C2)             // mov rdx, rax
            mut r = xb(3, 0x4889E7)             // mov rdi, rsp
            mut r = xb(5, 0xB90E000000)         // mov ecx, 14
            mut r = xb(2, 0x31C0)               // xor eax, eax
            mut r = xb(3, 0xF348AB)             // rep stosq
            mut r = xb(3, 0x488D05)             // lea rax, [rip + start]
            mut r = x64_rel32(g_rt_thr_off)
            mut r = xb(4, 0x48890424)           // mov [rsp], rax
            mut r = xb(5, 0x4889542408)         // mov [rsp + 8], rdx
            mut r = xb(4, 0x488B4228)           // mov rax, [rdx + 40]
            mut r = xb(5, 0x4889442410)         // mov [rsp + 16], rax
            mut r = xb(3, 0x4889D1)             // mov rcx, rdx
            mut r = xb(3, 0x4829C1)             // sub rcx, rax
            mut r = xb(5, 0x48894C2418)         // mov [rsp + 24], rcx
            mut r = xb(3, 0x4889E7)             // mov rdi, rsp
            mut r = xb(5, 0xBE68000000)         // mov esi, 104
            mut r = x64_syscall(SYS_THREAD_START)
            mut r = x64_sys_error()
            mut r = xb(4, 0x4883C470)           // add rsp, 112
            mut r = xb(4, 0x48890424)           // mov [rsp], rax
        }
        mut done = 1
    }
    if g_a == BI_RT_DATA {
        // rt_data(): lea rax, [rbx + offset] ; push rax
        if g_b != 0 { mut r = fail_count(0) }
        mut g_rt_dat = 1
        mut r = xb(3, 0x488D83)
        mut r = code32(rt_data_off())
        mut r = code8(0x50)
        mut done = 1
    }
    mut r = done
}

fn x64_builtin() (r: i64)
{
    let ok: i64 = 0
    let target: i64 = 0
    mut ok = 0
    if g_a == BI_PRINTLN_I64 { mut ok = 1 }
    if g_a == BI_PRINT_I64 { mut ok = 1 }
    if g_a == BI_PRINTLN_STR { mut ok = 2 }
    if g_a == BI_PRINT_STR { mut ok = 2 }
    if g_a == BI_STR_EQ { mut ok = 3 }
    if g_a == BI_OS_ALLOC { mut ok = 4 }
    if rtl_arity(g_a) >= 0 { mut ok = 5 }
    if ok == 0 {
        mut r = nat_unsupported("this builtin")
    } else {
    if ok == 5 {
        // a builtin written in alang: a call of its function in the
        // runtime.  call rel32 ; add rsp, 8 * arguments ; push rax
        mut target = rtl_target()
        mut r = code8(0xE8)
        mut r = x64_rel32(target)
        mut r = xb(3, 0x4881C4)
        mut r = code32(g_b * 8)
        mut r = code8(0x50)
    } else {
    if ok == 4 {
        // os_alloc: mmap(0, size, read + write, private + anonymous, -1,
        // 0)
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rsi, [rsp] ; xor edi, edi ; mov edx, 3 ; mov r10d, flags ;
        // mov r8, -1 ; xor r9d, r9d ; mmap ; mov [rsp], rax
        mut r = xb(4, 0x488B3424)
        mut r = xb(2, 0x31FF)
        mut r = xb(5, 0xBA03000000)
        mut r = xb(2, 0x41BA)
        mut r = code32(os_value(1))
        mut r = xb(7, 0x49C7C0FFFFFFFF)
        mut r = xb(3, 0x4531C9)
        mut r = x64_syscall(SYS_MMAP)
        mut r = x64_sys_error()
        mut r = xb(4, 0x48890424)
    } else {
    if ok == 3 {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // mov rsi, [rsp] ; mov rdi, [rsp + 8] ; call str_eq ;
        // add rsp, 8 ; mov [rsp], rax
        mut r = xb(4, 0x488B3424)
        mut r = xb(5, 0x488B7C2408)
        mut r = code8(0xE8)
        mut g_rt_eq = 1
        mut r = x64_rel32(g_rt_eq_off)
        mut r = xb(4, 0x4883C408)
        mut r = xb(4, 0x48890424)
    } else {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rdi, [rsp] ; mov esi, newline ; call routine
        mut r = xb(4, 0x488B3C24)
        mut r = code8(0xBE)
        if g_a == BI_PRINTLN_I64 { mut r = code32(1) }
        if g_a == BI_PRINT_I64 { mut r = code32(0) }
        if g_a == BI_PRINTLN_STR { mut r = code32(1) }
        if g_a == BI_PRINT_STR { mut r = code32(0) }
        mut r = code8(0xE8)
        if ok == 1 {
            mut g_rt_int = 1
            mut r = x64_rel32(g_rt_int_off)
        } else {
            mut g_rt_str = 1
            mut r = x64_rel32(g_rt_str_off)
        }
        // the result, 0, replaces the argument: mov qword [rsp], 0
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
    }
    }
    }
    }
    mut r = 0
}

// The register of word k of the results of retn (1 to 8): rax, rdx, rcx,
// rsi, rdi, r8, r9, r10, by their numbers.  The end of a function and the
// code behind a call change none of them.
fn x64_retn_reg(k: i64) (r: i64)
{
    mut r = 0
    if k == 2 { mut r = 2 }
    if k == 3 { mut r = 1 }
    if k == 4 { mut r = 6 }
    if k == 5 { mut r = 7 }
    if k == 6 { mut r = 8 }
    if k == 7 { mut r = 9 }
    if k == 8 { mut r = 10 }
}

// The end of a function: mov rbx, [rbp - 8] ; mov rsp, rbp ; pop rbp ;
// ret
fn x64_epilogue() (r: i64)
{
    mut r = xb(4, 0x488B5DF8)
    mut r = xb(5, 0x4889EC5DC3)
}

// The bytes x64_coro_save writes.
fn x64_coro_save_len() (r: i64)
{
    mut r = 114
}

// Suspend the coroutine (see a64_coro_save).  Slot n is at rbp - 16 - 8n,
// the operand stack starts at rbp - 8 - frame, 8 bytes a value.
fn x64_coro_save() (r: i64)
{
    let at: i64 = 0
    mut at = g_code_pos
    // the slots: lea rdi, [r12 + 72] ; mov ecx, n ; lea rsi, [rbp - 16] ;
    // loop: test rcx, rcx ; jz done ; mov rax, [rsi] ; sub rsi, 8 ;
    // mov [rdi], rax ; add rdi, 8 ; dec rcx ; jmp loop ; done:
    mut r = xb(5, 0x498D7C2448)
    mut r = code8(0xB9)
    mut r = code32(coro_slots())
    mut r = xb(4, 0x488D75F0)
    mut r = xb(5, 0x4885C97413)
    mut r = xb(3, 0x488B06)
    mut r = xb(4, 0x4883EE08)
    mut r = xb(3, 0x488907)
    mut r = xb(4, 0x4883C708)
    mut r = xb(5, 0x48FFC9EBE8)
    // the operand stack: lea rsi, [rbp - 8 - frame] ; mov rcx, rsi ;
    // sub rcx, rsp ; shr rcx, 3 ; cmp rcx, 16 ; jbe ok ; ud2 ;
    // ok: mov [rdi], rcx ; add rdi, 8 ; loop: test rcx, rcx ; jz done ;
    // sub rsi, 8 ; mov rax, [rsi] ; mov [rdi], rax ; add rdi, 8 ;
    // dec rcx ; jmp loop ; done:
    mut r = xb(3, 0x488DB5)
    mut r = code32(0 - (8 + frame_size()))
    mut r = xb(3, 0x4889F1)
    mut r = xb(3, 0x4829E1)
    mut r = xb(4, 0x48C1E903)
    mut r = xb(4, 0x4883F910)
    mut r = xb(4, 0x76020F0B)
    mut r = xb(3, 0x48890F)
    mut r = xb(4, 0x4883C708)
    mut r = xb(5, 0x4885C97413)
    mut r = xb(4, 0x4883EE08)
    mut r = xb(3, 0x488B06)
    mut r = xb(3, 0x488907)
    mut r = xb(4, 0x4883C708)
    mut r = xb(5, 0x48FFC9EBE8)
    // lea rax, [rip + resumed] ; mov [r12], rax ; return ; resumed:
    mut r = xb(3, 0x488D05)
    mut r = code32(13)
    mut r = xb(4, 0x49890424)
    mut r = x64_epilogue()
    if g_code_pos - at != x64_coro_save_len() {
        mut r = fail("internal: the length of x64_coro_save")
    }
    mut r = 0
}

// The entry of a coroutine (see a64_coro_entry).
fn x64_coro_entry() (r: i64)
{
    // lea rsi, [r12 + 72] ; mov ecx, n ; lea rdi, [rbp - 16] ;
    // loop: test rcx, rcx ; jz done ; mov rax, [rsi] ; add rsi, 8 ;
    // mov [rdi], rax ; sub rdi, 8 ; dec rcx ; jmp loop ; done:
    mut r = xb(5, 0x498D742448)
    mut r = code8(0xB9)
    mut r = code32(coro_slots())
    mut r = xb(4, 0x488D7DF0)
    mut r = xb(5, 0x4885C97413)
    mut r = xb(3, 0x488B06)
    mut r = xb(4, 0x4883C608)
    mut r = xb(3, 0x488907)
    mut r = xb(4, 0x4883EF08)
    mut r = xb(5, 0x48FFC9EBE8)
    // mov rcx, [rsi] ; add rsi, 8 ; loop: test rcx, rcx ; jz done ;
    // push qword [rsi] ; add rsi, 8 ; dec rcx ; jmp loop ; done:
    mut r = xb(3, 0x488B0E)
    mut r = xb(4, 0x4883C608)
    mut r = xb(5, 0x4885C9740B)
    mut r = xb(2, 0xFF36)
    mut r = xb(4, 0x4883C608)
    mut r = xb(5, 0x48FFC9EBF0)
    // mov rax, [r12] ; test rax, rax ; jz start ; jmp rax ; start:
    mut r = xb(4, 0x498B0424)
    mut r = xb(5, 0x4885C07402)
    mut r = xb(2, 0xFFE0)
    mut r = 0
}

// coro_ret, and ret in a coroutine (see a64_coro_end): pop rax ;
// mov [r12 + 24], rax ; mov qword [r12 + 16], 1 ; return
fn x64_coro_end() (r: i64)
{
    mut r = code8(0x58)
    mut r = xb(5, 0x4989442418)
    mut r = xb(5, 0x49C7442410)
    mut r = code32(1)
    mut r = x64_epilogue()
}

// The wait of a blocking channel builtin in a coroutine (see
// a64_chan_wait): 28 bytes and x64_coro_save.
fn x64_chan_wait(kind: i64, chan_off: i64) (r: i64)
{
    // mov qword [r12 + 32], kind ; mov rax, [rsp + chan_off] ;
    // mov [r12 + 40], rax ; mov qword [r12 + 24], 0
    mut r = xb(5, 0x49C7442420)
    mut r = code32(kind)
    mut r = xb(4, 0x488B4424)
    mut r = code8(chan_off)
    mut r = xb(5, 0x4989442428)
    mut r = xb(5, 0x49C7442418)
    mut r = code32(0)
    mut r = x64_coro_save()
    // mov qword [r12 + 32], 0 ; mov qword [r12 + 40], 0
    mut r = xb(5, 0x49C7442420)
    mut r = code32(0)
    mut r = xb(5, 0x49C7442428)
    mut r = code32(0)
}

// A call of the function of the runtime for builtin bid, whose count
// arguments lie on the stack: call ; add rsp, 8 * count.  The result is
// in rax.
fn x64_rtl_call(bid: i64, count: i64) (r: i64)
{
    let target: i64 = 0
    mut target = rtl_function(bid)
    mut r = code8(0xE8)
    mut r = x64_rel32(target)
    mut r = xb(3, 0x4883C4)
    mut r = code8(count * 8)
}

// The loop of chan_recv_b and chan_wait_recv in a coroutine (see
// a64_chan_poll): loop: push qword [rsp] ; call rt.chan_can_recv ;
// add rsp, 8 ; cmp rax, -1 ; jne ready ; wait ; jmp loop ; ready:
fn x64_chan_poll() (r: i64)
{
    let top: i64 = 0
    let out: i64 = 0
    mut top = g_code_pos
    mut r = xb(3, 0xFF3424)
    mut r = x64_rtl_call(95, 1)
    mut r = xb(6, 0x4883F8FF0F85)
    mut out = g_code_pos + 4 + 28 + x64_coro_save_len() + 18 + 5
    mut r = x64_rel32(out)
    mut r = x64_chan_wait(2, 0)
    mut r = code8(0xE9)
    mut r = x64_rel32(top)
    if g_code_pos != out {
        mut r = fail("internal: the length of a channel wait")
    }
}

// The builtins of coroutines that are machine code (see a64_coro_builtin).
fn x64_coro_builtin() (r: i64)
{
    let done: i64 = 0
    let top: i64 = 0
    let out: i64 = 0
    mut done = 0
    if g_a == BI_CORO_SELF {
        if g_b != 0 {
            mut r = fail("this builtin takes no arguments")
        }
        // push r12
        mut r = xb(2, 0x4154)
        mut done = 1
    }
    if g_a == BI_CORO_SWITCH {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; push r12 ; mov r12, rax ; call [r12 + 8] ;
        // pop r12 ; mov qword [rsp], 0
        mut r = xb(4, 0x488B0424)
        mut r = xb(5, 0x41544989C4)
        mut r = xb(5, 0x41FF542408)
        mut r = xb(2, 0x415C)
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
        mut done = 1
    }
    if g_a == BI_YIELD_TO {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // pop rax ; pop rcx ; then in a coroutine: mov [r12 + 64], rcx ;
        // push rax ; mov [r12 + 24], rax ; suspend.  Else: push rax
        mut r = xb(2, 0x5859)
        if is_coro() == 1 {
            mut r = xb(5, 0x49894C2440)
            mut r = code8(0x50)
            mut r = xb(5, 0x4989442418)
            mut r = x64_coro_save()
        } else {
            mut r = code8(0x50)
        }
        mut done = 1
    }
    if g_a == BI_CHAN_SEND_B {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        if is_coro() == 1 {
            // loop: push qword [rsp + 8] ; push qword [rsp + 8] ;
            // call rt.chan_send ; add rsp, 16 ; test rax, rax ; jnz done ;
            // wait ; jmp loop ; done: add rsp, 16 ; push rax
            mut top = g_code_pos
            mut r = xb(4, 0xFF742408)
            mut r = xb(4, 0xFF742408)
            mut r = x64_rtl_call(18, 2)
            mut r = xb(5, 0x4885C00F85)
            mut out = g_code_pos + 4 + 28 + x64_coro_save_len() + 18 + 5
            mut r = x64_rel32(out)
            mut r = x64_chan_wait(1, 8)
            mut r = code8(0xE9)
            mut r = x64_rel32(top)
            if g_code_pos != out {
                mut r = fail("internal: the length of chan_send_b")
            }
            mut r = xb(5, 0x4883C41050)
        } else {
            mut r = x64_rtl_call(18, 2)
            mut r = code8(0x50)
        }
        mut done = 1
    }
    if g_a == BI_CHAN_RECV_B {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        if is_coro() == 1 {
            mut r = x64_chan_poll()
        }
        // call rt.chan_recv ; add rsp, 8 ; push rax
        mut r = x64_rtl_call(19, 1)
        mut r = code8(0x50)
        mut done = 1
    }
    if g_a == BI_CHAN_WAIT_RECV {
        if is_coro() == 1 {
            // chan_wait_recv(c) in a coroutine (see a64_coro_builtin):
            // the loop, then mov [rsp], rax
            if g_b != 1 {
                mut r = fail("this builtin takes 1 argument")
            }
            mut r = x64_chan_poll()
            mut r = xb(4, 0x48890424)
            mut done = 1
        }
    }
    if g_a == BI_IO_WAIT {
        if is_coro() == 1 {
            // io_wait(fd, events) in a coroutine (see a64_coro_builtin):
            // loop: push qword [rsp + 8] ; push qword [rsp + 8] ;
            // call rt.io_ready ; add rsp, 16 ; test rax, rax ; jnz done ;
            // mov qword [r12 + 24], 0 ; suspend ;
            // mov qword [r12 + 32], 0 ; mov qword [r12 + 40], 0 ;
            // jmp loop ; done: add rsp, 16 ; push rax
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            mut top = g_code_pos
            mut r = xb(4, 0xFF742408)
            mut r = xb(4, 0xFF742408)
            mut r = x64_rtl_call(254, 2)
            mut r = xb(5, 0x4885C00F85)
            mut out = g_code_pos + 4 + 9 + x64_coro_save_len() + 18 + 5
            mut r = x64_rel32(out)
            mut r = xb(5, 0x49C7442418)
            mut r = code32(0)
            mut r = x64_coro_save()
            mut r = xb(5, 0x49C7442420)
            mut r = code32(0)
            mut r = xb(5, 0x49C7442428)
            mut r = code32(0)
            mut r = code8(0xE9)
            mut r = x64_rel32(top)
            if g_code_pos != out {
                mut r = fail("internal: the length of io_wait")
            }
            mut r = xb(5, 0x4883C41050)
            mut done = 1
        }
    }
    if g_a == BI_ALLOCA {
        // alloca (see a64_coro_builtin)
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        if is_coro() == 1 {
            mut r = fail("alloca cannot be used in a coroutine")
        }
        // pop rax ; add rax, 15 ; and rax, -16 ; sub rsp, rax ;
        // and rsp, -16 ; mov rax, rsp ; push rax
        mut r = code8(0x58)
        mut r = xb(4, 0x4883C00F)
        mut r = xb(4, 0x4883E0F0)
        mut r = xb(3, 0x4829C4)
        mut r = xb(4, 0x4883E4F0)
        mut r = xb(4, 0x4889E050)
        mut done = 1
    }
    if g_a == BI_CORO_CREATE {
        if g_b == 0 {
            mut r = fail("coro_create takes the function of the coroutine and its arguments")
            mut g_b = 1
        }
        // rt.coro_create(the address of the last argument, the number of
        // arguments, 8 bytes a value)
        // mov rax, rsp ; push rax ; push count - 1 ; push 8 ; call
        mut r = xb(4, 0x4889E050)
        mut r = code8(0x68)
        mut r = code32(g_b - 1)
        mut r = xb(2, 0x6A08)
        mut r = code8(0xE8)
        mut r = x64_rel32(rtl_function(14))
        // add rsp, 24 + 8 * count ; push rax
        mut r = xb(3, 0x4881C4)
        mut r = code32(24 + g_b * 8)
        mut r = code8(0x50)
        mut done = 1
    }
    mut r = done
}

// The memory instructions (see a64_memory).
fn x64_memory(op: i64) (r: i64)
{
    if op == INS_I64_LOAD {
        if g_a == 0 {
            // pop rax ; push qword [rax]
            mut r = xb(3, 0x58FF30)
        } else {
            // pop rax ; push qword [rax + disp32]
            mut r = xb(3, 0x58FFB0)
            mut r = code32(g_a)
        }
    }
    if op == INS_I64_LOAD8_U {
        if g_a == 0 {
            // pop rax ; movzx eax, byte [rax] ; push rax
            mut r = xb(5, 0x580FB60050)
        } else {
            // pop rax ; movzx eax, byte [rax + disp32] ; push rax
            mut r = xb(4, 0x580FB680)
            mut r = code32(g_a)
            mut r = code8(0x50)
        }
    }
    if op == INS_I64_STORE {
        if g_a == 0 {
            // pop rcx ; pop rax ; mov [rax], rcx
            mut r = xb(5, 0x5958488908)
        } else {
            // pop rcx ; pop rax ; mov [rax + disp32], rcx
            mut r = xb(5, 0x5958488988)
            mut r = code32(g_a)
        }
    }
    if op == INS_I64_STORE8 {
        if g_a == 0 {
            // pop rcx ; pop rax ; mov [rax], cl
            mut r = xb(4, 0x59588808)
        } else {
            // pop rcx ; pop rax ; mov [rax + disp32], cl
            mut r = xb(4, 0x59588888)
            mut r = code32(g_a)
        }
    }
    if op >= INS_I64_LOAD32_S {
        if (op & 1) == 1 {
            mut r = x64_load(mem_type(op))
        } else {
            mut r = x64_store(mem_type(op))
        }
    }
    mut r = 0
}

// The memory operand [rax] or [rax + disp32] with the register number
// reg in its ModRM byte, after the n bytes of the instruction in v.
fn x64_rax_mem(n: i64, v: i64, reg: i64) (r: i64)
{
    mut r = xb(n, v)
    if g_a == 0 {
        mut r = code8(reg << 3)
    } else {
        mut r = code8(0x80 | (reg << 3))
        mut r = code32(g_a)
    }
    mut r = 0
}

// The loads of the types other than i64 and u8 (see a64_memory):
// pop rax ; the load into rax ; push rax
fn x64_load(ty: i64) (r: i64)
{
    mut r = code8(0x58)
    // movsxd rax ; mov eax ; movsx rax, word ; movzx eax, word ;
    // movsx rax, byte
    if ty == MT_I32 { mut r = x64_rax_mem(2, 0x4863, 0) }
    if ty == MT_U32 { mut r = x64_rax_mem(1, 0x8B, 0) }
    if ty == MT_I16 { mut r = x64_rax_mem(3, 0x480FBF, 0) }
    if ty == MT_U16 { mut r = x64_rax_mem(2, 0x0FB7, 0) }
    if ty == MT_I8 { mut r = x64_rax_mem(3, 0x480FBE, 0) }
    if ty == MT_F32 {
        // cvtss2sd xmm0, dword [rax] ; movq rax, xmm0
        mut r = x64_rax_mem(3, 0xF30F5A, 0)
        mut r = xb(5, 0x66480F7EC0)
    }
    if ty == MT_BF16 {
        // movzx eax, word [rax] ; shl eax, 16 ; movd xmm0, eax ;
        // cvtss2sd xmm0, xmm0 ; movq rax, xmm0
        mut r = x64_rax_mem(2, 0x0FB7, 0)
        mut r = xb(3, 0xC1E010)
        mut r = xb(4, 0x660F6EC0)
        mut r = xb(4, 0xF30F5AC0)
        mut r = xb(5, 0x66480F7EC0)
    }
    mut r = code8(0x50)
}

// The stores of the types other than i64 and u8 (see a64_memory):
// pop rcx ; pop rax ; the store of rcx at rax
fn x64_store(ty: i64) (r: i64)
{
    mut r = xb(2, 0x5958)
    // mov [rax], ecx ; mov [rax], cx
    if ty == MT_I32 { mut r = x64_rax_mem(1, 0x89, 1) }
    if ty == MT_I16 { mut r = x64_rax_mem(2, 0x6689, 1) }
    if ty >= 11 {
        // movq xmm0, rcx ; cvtsd2ss xmm0, xmm0
        mut r = xb(5, 0x66480F6EC1)
        mut r = xb(4, 0xF20F5AC0)
    }
    if ty == MT_F32 {
        // movss [rax], xmm0
        mut r = x64_rax_mem(3, 0xF30F11, 0)
    }
    if ty == MT_BF16 {
        // The upper half rounded to nearest even, a NaN made quiet (see
        // a64_memory): movd ecx, xmm0 ; mov edx, ecx ; shr edx, 16 ;
        // and edx, 1 ; lea edx, [rcx + rdx + 0x7fff] ; shr edx, 16 ;
        // mov esi, ecx ; shr esi, 16 ; or esi, 0x40 ; ucomiss xmm0, xmm0 ;
        // cmovp edx, esi ; mov [rax], dx
        mut r = xb(4, 0x660F7EC1)
        mut r = xb(2, 0x89CA)
        mut r = xb(3, 0xC1EA10)
        mut r = xb(3, 0x83E201)
        mut r = xb(7, 0x8D9411FF7F0000)
        mut r = xb(3, 0xC1EA10)
        mut r = xb(2, 0x89CE)
        mut r = xb(3, 0xC1EE10)
        mut r = xb(3, 0x83CE40)
        mut r = xb(3, 0x0F2EC0)
        mut r = xb(3, 0x0F4AD6)
        mut r = x64_rax_mem(2, 0x6689, 2)
    }
    mut r = 0
}

// syscall N: the number goes to rax, the arguments to rdi, rsi, rdx,
// r10, r8 and r9, and the result replaces them all.  It is negative when
// the call failed (x64_sys_error).
fn x64_syscall_ins() (r: i64)
{
    let i: i64 = 0
    // mov rax, [rsp + 8 * N]
    mut r = xb(4, 0x488B8424)
    mut r = code32(8 * g_b)
    mut i = 0
    while i < g_b {
        // mov <register i>, [rsp + 8 * (N - 1 - i)]
        if i == 0 { mut r = xb(4, 0x488BBC24) }
        if i == 1 { mut r = xb(4, 0x488BB424) }
        if i == 2 { mut r = xb(4, 0x488B9424) }
        if i == 3 { mut r = xb(4, 0x4C8B9424) }
        if i == 4 { mut r = xb(4, 0x4C8B8424) }
        if i == 5 { mut r = xb(4, 0x4C8B8C24) }
        mut r = code32(8 * (g_b - 1 - i))
        mut i = i + 1
    }
    // syscall ; add rsp, 8 * N ; mov [rsp], rax
    mut r = xb(2, 0x0F05)
    mut r = x64_sys_error()
    mut r = xb(3, 0x4881C4)
    mut r = code32(8 * g_b)
    mut r = xb(4, 0x48890424)
    mut r = 0
}

// Write one instruction as x86-64 code.
fn x64_ins(op: i64) (r: i64)
{
    let done: i64 = 0
    let small: i64 = 0
    mut done = 1
    if op == INS_PUSH_I64 {
        mut small = 1
        if g_a > 2147483647 { mut small = 0 }
        if g_a < 0 - 2147483648 { mut small = 0 }
        if small == 1 {
            // push imm32 (sign-extended)
            mut r = code8(0x68)
            mut r = code32(g_a)
        } else {
            // mov rax, imm64 ; push rax
            mut r = xb(2, 0x48B8)
            mut r = code64(g_a)
            mut r = code8(0x50)
        }
    } else {
    if op == INS_PUSH_STR {
        // lea rax, [rbx + disp32] ; push rax
        mut r = xb(3, 0x488D83)
        mut r = code32(g_glob_n * 8 + g_a)
        mut r = code8(0x50)
    } else {
    if op == INS_PUSH_NULL {
        // push 0
        mut r = xb(2, 0x6A00)
    } else {
    if op == INS_PUSH_FN {
        if g_ext >= 0 {
            mut r = nat_unsupported("push_fn of a function from another file")
        }
        // lea rax, [rip + rel32] ; push rax
        mut r = xb(3, 0x488D05)
        mut r = x64_rel32(g_a)
        mut r = code8(0x50)
    } else {
    if op == INS_PUSH_LOCAL {
        // push qword [rbp + disp]
        mut r = x64_slot(g_a, 0xFF75, 0xFFB5)
    } else {
    if op == INS_POP_LOCAL {
        // pop qword [rbp + disp]
        mut r = x64_slot(g_a, 0x8F45, 0x8F85)
    } else {
    if op == INS_PUSH_GLOBAL {
        // push qword [rbx + disp32]
        mut r = xb(2, 0xFFB3)
        mut r = code32(g_a * 8)
    } else {
    if op == INS_POP_GLOBAL {
        // pop qword [rbx + disp32]
        mut r = xb(2, 0x8F83)
        mut r = code32(g_a * 8)
    } else {
    if op == INS_POP {
        // add rsp, 8
        mut r = xb(4, 0x4883C408)
    } else {
        mut done = 0
    }
    }
    }
    }
    }
    }
    }
    }
    }
    if done == 0 {
        mut r = x64_ins2(op)
    }
    mut r = 0
}

// rax divided by rcx (u is 1) or r11 (u is 11): the result in rax, the
// remainder in rdx.  idiv traps when the result does not fit, which is
// -2^63 / -1 only, so a division by -1 is neg rax with the remainder 0,
// as the other processors have it.
fn x64_idiv(u: i64) (r: i64)
{
    if u == 1 {
        // cmp rcx, -1 ; jne L ; neg rax ; xor edx, edx ; jmp end ;
        // L: cqo ; idiv rcx ; end:
        mut r = xb(6, 0x4883F9FF7507)
    } else {
        mut r = xb(6, 0x4983FBFF7507)
    }
    mut r = xb(7, 0x48F7D831D2EB05)
    mut r = xb(2, 0x4899)
    if u == 1 {
        mut r = xb(3, 0x48F7F9)
    } else {
        mut r = xb(3, 0x49F7FB)
    }
    mut r = 0
}

// The second half of x64_ins: arithmetic, branches and calls.
fn x64_ins2(op: i64) (r: i64)
{
    let k: i64 = 0
    // pop rcx, then the operation on the top of the stack
    if op == INS_I64_ADD { mut r = xb(5, 0x5948010C24) }
    if op == INS_I64_SUB { mut r = xb(5, 0x5948290C24) }
    if op == INS_I64_AND { mut r = xb(5, 0x5948210C24) }
    if op == INS_I64_OR { mut r = xb(5, 0x5948090C24) }
    if op == INS_I64_XOR { mut r = xb(5, 0x5948310C24) }
    // shl / sar / shr qword [rsp], cl
    if op == INS_I64_SHL { mut r = xb(5, 0x5948D32424) }
    if op == INS_I64_SHR { mut r = xb(5, 0x5948D33C24) }
    if op == INS_I64_SHR_U { mut r = xb(5, 0x5948D32C24) }
    if op == INS_I64_MUL {
        // pop rcx ; pop rax ; imul rax, rcx ; push rax
        mut r = xb(7, 0x5958480FAFC150)
    }
    if op == INS_I64_DIV {
        // pop rcx ; pop rax ; idiv (x64_idiv) ; push rax
        mut r = xb(2, 0x5958)
        mut r = x64_idiv(1)
        mut r = code8(0x50)
    }
    if op == INS_I64_REM {
        // the same, and push rdx
        mut r = xb(2, 0x5958)
        mut r = x64_idiv(1)
        mut r = code8(0x52)
    }
    if op == INS_I64_DIV_U {
        // pop rcx ; pop rax ; xor edx, edx ; div rcx ; push rax
        mut r = xb(7, 0x595831D248F7F1)
        mut r = code8(0x50)
    }
    if op == INS_I64_REM_U {
        // the same, and push rdx
        mut r = xb(7, 0x595831D248F7F1)
        mut r = code8(0x52)
    }
    if op == INS_I64_NEG {
        // neg qword [rsp]
        mut r = xb(4, 0x48F71C24)
    }
    if op == INS_I64_EQ { mut r = x64_compare(0x94) }
    if op == INS_I64_NE { mut r = x64_compare(0x95) }
    if op == INS_I64_LT { mut r = x64_compare(0x9C) }
    if op == INS_I64_LE { mut r = x64_compare(0x9E) }
    if op == INS_I64_GT { mut r = x64_compare(0x9F) }
    if op == INS_I64_GE { mut r = x64_compare(0x9D) }
    // setb, setbe: the unsigned comparisons
    if op == INS_I64_LT_U { mut r = x64_compare(0x92) }
    if op == INS_I64_LE_U { mut r = x64_compare(0x96) }
    if op == INS_I64_EQZ {
        // pop rax ; test rax, rax ; sete al ; movzx eax, al ; push rax
        mut r = xb(4, 0x584885C0)
        mut r = xb(3, 0x0F94C0)
        mut r = xb(4, 0x0FB6C050)
    }
    if op == INS_BR {
        // jmp rel32
        mut r = code8(0xE9)
        mut r = x64_rel32(g_a)
    }
    if op == INS_BR_IF {
        // pop rax ; test rax, rax ; jnz rel32
        mut r = xb(4, 0x584885C0)
        mut r = xb(2, 0x0F85)
        mut r = x64_rel32(g_a)
    }
    if op == INS_BR_IFZ {
        // pop rax ; test rax, rax ; jz rel32
        mut r = xb(4, 0x584885C0)
        mut r = xb(2, 0x0F84)
        mut r = x64_rel32(g_a)
    }
    if op == INS_RET {
        // pop rax ; mov rbx, [rbp - 8] ; mov rsp, rbp ; pop rbp ; ret.
        // In a coroutine like coro_ret.
        if is_coro() == 1 {
            mut r = x64_coro_end()
        } else {
            mut r = code8(0x58)
            mut r = x64_epilogue()
        }
    }
    if op == INS_RET2 {
        // ret2 (see a64_ins): pop rdx ; pop rax ; the end of the function
        mut r = xb(2, 0x5A58)
        mut r = x64_epilogue()
    }
    if op == INS_PUSH_RET2 {
        // push_ret2: push rdx
        mut r = code8(0x52)
    }
    if op == INS_RETN {
        // retn N: the words 1 to N in rax, rdx, rcx, rsi, rdi, r8, r9, r10
        // (x64_retn_reg); the end of the function
        mut k = g_a
        while k >= 1 {
            if x64_retn_reg(k) >= 8 { mut r = code8(0x41) }
            mut r = code8(0x58 + (x64_retn_reg(k) & 7))
            mut k = k - 1
        }
        mut r = x64_epilogue()
    }
    if op == INS_PUSH_RETN {
        // push_retn K: push the register of word K
        if x64_retn_reg(g_a) >= 8 { mut r = code8(0x41) }
        mut r = code8(0x50 + (x64_retn_reg(g_a) & 7))
    }
    if op == INS_CALL {
        // call rel32 ; add rsp, 8 * arguments ; push rax
        mut r = code8(0xE8)
        if g_ext >= 0 {
            mut r = reloc(1, g_ext)
            mut r = code32(0)
        } else {
            mut r = x64_rel32(g_a)
        }
        mut r = xb(3, 0x4881C4)
        mut r = code32(g_b * 8)
        mut r = code8(0x50)
    }
    if op == INS_CALL_BUILTIN {
        if x64_coro_builtin() == 0 {
            if x64_float_builtin() == 0 {
                if x64_mem_builtin() == 0 {
                    if x64_os_builtin() == 0 {
                        if x64_par_builtin() == 0 {
                            if x64_vk_builtin() == 0 {
                                mut r = x64_builtin()
                            }
                        }
                    }
                }
            }
        }
    }
    if op == INS_CALL_PTR {
        if g_b == 0 {
            mut r = fail("call_ptr counts the function value, so its count is at least 1")
            mut g_b = 1
        }
        // mov rax, [rsp + 8 * (count - 1)] ; call rax ; add rsp ; push rax
        mut r = xb(4, 0x488B8424)
        mut r = code32((g_b - 1) * 8)
        mut r = xb(2, 0xFFD0)
        mut r = xb(3, 0x4881C4)
        mut r = code32(g_b * 8)
        mut r = code8(0x50)
    }
    if op == INS_YIELD {
        // yield (see a64_ins): pop rax ; in a coroutine
        // mov [r12 + 24], rax ; suspend
        mut r = code8(0x58)
        if is_coro() == 1 {
            mut r = xb(5, 0x4989442418)
            mut r = x64_coro_save()
        }
    }
    if op == INS_CORO_RET {
        // coro_ret (see a64_ins)
        if is_coro() == 1 {
            mut r = x64_coro_end()
        } else {
            mut r = code8(0x58)
            mut r = x64_epilogue()
        }
    }
    if op == INS_HALT { mut r = x64_exit0() }
    if mem_type(op) >= 0 { mut r = x64_memory(op) }
    if op == INS_SYSCALL { mut r = x64_syscall_ins() }
    mut r = 0
}

// The start of a function.
fn x64_func_begin() (r: i64)
{
    let frame: i64 = 0
    mut frame = frame_size()
    // push rbp ; mov rbp, rsp ; push rbx
    mut r = xb(5, 0x554889E553)
    // lea rbx, [rip + data]
    mut r = xb(3, 0x488D1D)
    mut r = reloc(2, 0)
    mut r = code32(0)
    // sub rsp, frame
    mut r = xb(3, 0x4881EC)
    mut r = code32(frame)
    // zero the slots: mov rdi, rsp ; xor eax, eax ; mov ecx, words ;
    // rep stosq
    mut r = xb(5, 0x4889E731C0)
    mut r = code8(0xB9)
    mut r = code32(frame / 8)
    mut r = xb(3, 0xF348AB)
    mut r = 0
}

// "param": copy argument number index from the caller's stack into its
// slot.  The arguments lie above the return address, the last one lowest.
fn x64_param(index: i64) (r: i64)
{
    let np: i64 = 0
    mut np = param_count()
    if np <= index {
        mut np = index + 1
    }
    // mov rax, [rbp + disp32] ; mov [rbp + disp32], rax
    mut r = xb(3, 0x488B85)
    mut r = code32(16 + 8 * (np - 1 - index))
    mut r = xb(3, 0x488985)
    mut r = code32(0 - (16 + index * 8))
    mut r = 0
}

// The entry point _start: main gets argc and argv as its two parameters;
// a main with one parameter gets argc.  On Linux they are on the stack; on
// FreeBSD rdi holds the address of argc, and argv follows it there.  For
// --run the entry point is a function without parameters that returns the
// result of main (see a64_entry).
fn x64_entry(main_off: i64, main_params: i64) (r: i64)
{
    // the handler of crashes first: it keeps rdi and the stack as they are
    mut r = crash_setup_call()
    if g_fmt == FMT_RUN {
        // push rbp ; mov rbp, rsp ; push r12 ; mov rax, argc ;
        // mov rcx, argv
        mut r = xb(4, 0x554889E5)
        mut r = xb(2, 0x4154)
        mut r = xb(2, 0x48B8)
        mut r = code64(g_run_argc)
        mut r = xb(2, 0x48B9)
        mut r = code64(g_run_argv)
    } else {
        if g_os == OS_FREEBSD {
            // mov rax, [rdi] ; lea rcx, [rdi + 8]
            mut r = xb(3, 0x488B07)
            mut r = xb(4, 0x488D4F08)
        } else {
            // mov rax, [rsp] ; lea rcx, [rsp + 8]
            mut r = xb(4, 0x488B0424)
            mut r = xb(5, 0x488D4C2408)
        }
    }
    // no coroutine is running: xor r12d, r12d
    mut r = xb(3, 0x4531E4)
    if main_params == 1 {
        // push rcx ; push rax
        mut r = xb(2, 0x5150)
    } else {
        // push rax ; push rcx
        mut r = xb(2, 0x5051)
    }
    mut r = code8(0xE8)
    mut r = x64_rel32(main_off)
    if g_fmt == FMT_RUN {
        // add rsp, 16 ; pop r12 ; pop rbp ; ret
        mut r = xb(4, 0x4883C410)
        mut r = xb(2, 0x415C)
        mut r = xb(2, 0x5DC3)
    } else {
        // mov rdi, rax ; exit
        mut r = xb(3, 0x4889C7)
        mut r = x64_syscall(SYS_EXIT)
    }
    mut r = 0
}

// The print routines, written once at the end of the code when used.  Both take the value in rdi and 1 in rsi when a newline follows.
fn x64_runtime() (r: i64)
{
    if g_rt_int == 1 {
        mut g_rt_int_off = g_code_pos
        mut r = lt_pseudo("rt.print_int", 0)
        mut r = xb(4, 0x554889E5)       // push rbp ; mov rbp, rsp
        mut r = xb(4, 0x4883EC20)       // sub rsp, 32
        mut r = xb(3, 0x4989E8)         // mov r8, rbp
        mut r = xb(5, 0x4885F67407)     // test rsi, rsi ; jz digits
        mut r = xb(7, 0x49FFC841C6000A) // dec r8 ; mov byte [r8], 10
        mut r = xb(6, 0x4889F84885C0)   // digits: mov rax, rdi ; test rax, rax
        mut r = xb(5, 0x790348F7D8)     // jns +3 ; neg rax
        mut r = xb(5, 0xB90A000000)     // mov ecx, 10
        mut r = xb(5, 0x31D248F7F1)     // loop: xor edx, edx ; div rcx
        mut r = xb(6, 0x80C23049FFC8)   // add dl, 48 ; dec r8
        mut r = xb(6, 0x4188104885C0)   // mov [r8], dl ; test rax, rax
        mut r = xb(2, 0x75ED)           // jnz loop
        mut r = xb(5, 0x4885FF7907)     // test rdi, rdi ; jns write
        mut r = xb(7, 0x49FFC841C6002D) // dec r8 ; mov byte [r8], 45
        mut r = xb(6, 0x4889EA4C29C2)   // write: mov rdx, rbp ; sub rdx, r8
        mut r = xb(3, 0x4C89C6)         // mov rsi, r8
        mut r = xb(5, 0xBF01000000)     // mov edi, 1
        mut r = x64_syscall(SYS_WRITE)          // write
        mut r = xb(5, 0x4889EC5DC3)     // mov rsp, rbp ; pop rbp ; ret
    }
    if g_rt_str == 1 {
        mut g_rt_str_off = g_code_pos
        mut r = lt_pseudo("rt.print_str", 1)
        // the string at rdi and, when rsi is 1, a newline, with one
        // writev (see a64_runtime)
        mut r = xb(3, 0x4889F8)         // mov rax, rdi
        mut r = xb(5, 0x8038007405)     // scan: cmp byte [rax], 0 ; je end
        mut r = xb(5, 0x48FFC0EBF6)     // inc rax ; jmp scan
        mut r = xb(3, 0x4829F8)         // end: sub rax, rdi
        mut r = xb(4, 0x4883EC30)       // sub rsp, 48
        mut r = xb(4, 0x48893C24)       // mov [rsp], rdi
        mut r = xb(5, 0x4889442408)     // mov [rsp + 8], rax
        mut r = xb(5, 0xC64424200A)     // mov byte [rsp + 32], 10
        mut r = xb(5, 0x488D442420)     // lea rax, [rsp + 32]
        mut r = xb(5, 0x4889442410)     // mov [rsp + 16], rax
        mut r = xb(5, 0x48C7442418)     // mov qword [rsp + 24], 1
        mut r = code32(1)
        mut r = xb(5, 0xBA01000000)     // mov edx, 1
        mut r = xb(5, 0x4885F67405)     // test rsi, rsi ; jz one
        mut r = xb(5, 0xBA02000000)     // mov edx, 2
        mut r = xb(3, 0x4889E6)         // one: mov rsi, rsp
        mut r = xb(5, 0xBF01000000)     // mov edi, 1
        mut r = x64_syscall(SYS_WRITEV)         // writev
        mut r = xb(5, 0x4883C430C3)     // add rsp, 48 ; ret
    }
    if g_rt_eq == 1 {
        mut g_rt_eq_off = g_code_pos
        mut r = lt_pseudo("rt.str_eq", 1)
        // 1 if the zero-terminated strings at rdi and rsi are the same;
        // 0, the address of no string, is the same as 0 only.
        mut r = xb(5, 0x4839F7741A)     // cmp rdi, rsi ; je same
        mut r = xb(5, 0x4885FF741B)     // test rdi, rdi ; jz differ
        mut r = xb(5, 0x4885F67416)     // test rsi, rsi ; jz differ
        mut r = xb(4, 0x8A073A06)       // loop: mov al, [rdi] ; cmp al, [rsi]
        mut r = xb(2, 0x7510)           // jne differ
        mut r = xb(6, 0x48FFC748FFC6)   // inc rdi ; inc rsi
        mut r = xb(4, 0x84C075F0)       // test al, al ; jnz loop
        mut r = xb(6, 0xB801000000C3)   // same: mov eax, 1 ; ret
        mut r = xb(3, 0x31C0C3)         // differ: xor eax, eax ; ret
    }
    if g_rt_thr == 1 {
        // where a new thread starts, with its block in rdi (see
        // a64_runtime); FreeBSD leaves the stack 8 bytes below it
        mut g_rt_thr_off = g_code_pos
        mut r = lt_pseudo("rt.thread_start", 2)
        mut r = xb(4, 0x4883E4F0)       // and rsp, -16
        mut r = xb(2, 0x31ED)           // xor ebp, ebp
        mut r = xb(3, 0x4531E4)         // xor r12d, r12d
        mut r = code8(0x57)             // push rdi
        mut r = code8(0xE8)             // call rt.thread_main
        mut r = x64_rel32(rtl_sym_off(255))
        mut r = xb(2, 0xEBFE)           // jmp .
    }
    mut r = 0
}

// === Declarations and lines ===

// An error that belongs to the whole file, not to a line.
fn fail_file(msg: string) (r: i64)
{
    mut g_errors = g_errors + 1
    mut r = put(2, g_in_path)
    mut r = put(2, ": error: ")
    mut r = put(2, msg)
    mut r = put_nl(2)
    mut r = 0
}

// "param": the slot is filled from the arguments of the call.  The
// parameters must be the first lines of a function, because a call puts
// its arguments into the first slots.
fn do_param(slot: i64) (r: i64)
{
    if g_par_open == 0 {
        mut r = fail_word("param after other lines of the function")
    } else {
        // A coroutine finds its arguments in its frame (a64_coro_entry).
        if g_fmt >= 2 {
            if g_kern == 1 {
                if g_kreg == 1 {
                    if g_isa == ISA_AARCH64 { mut r = a64_r_param(slot) }
                    if g_isa == ISA_X86_64 { mut r = x64_r_param(slot) }
                } else {
                    if g_isa == ISA_AARCH64 { mut r = a64_k_param(slot) }
                    if g_isa == ISA_X86_64 { mut r = x64_k_param(slot) }
                }
            } else {
            if is_coro() == 0 {
                if g_isa == ISA_AARCH64 { mut r = a64_param(slot) }
                if g_isa == ISA_X86_64 { mut r = x64_param(slot) }
            }
            }
        }
        mut g_par_n = g_par_n + 1
    }
    mut r = 0
}

// "param NAME: TYPE", "ret NAME: TYPE", "local NAME: TYPE" (kind 1, 2,
// 3): the name gets the next slot of the function.  Every slot holds 64
// bits, and the type is read and not used, except in a .kernel: there a
// local may be a vector (f32x8, i32x8, i16x16, i8x32), which gets vector
// registers (see "Kernel functions").
fn do_slot_decl(kind: i64) (r: i64)
{
    let added: i64 = 0
    let vk: i64 = 0
    let nws: i64 = 0
    let nwl: i64 = 0
    mut added = 0
    mut vk = 0
    if g_depth == 0 {
        mut r = fail("declaration outside a function")
        mut g_lp = g_le
    } else {
        if scan_word() == 0 {
            mut r = fail("expected a name")
        } else {
            if local_find() >= 0 {
                mut r = fail_word("declared twice in this function")
            } else {
                if g_loc_n >= 65536 {
                    mut r = fail("too many locals")
                } else {
                    __mem_store(g_loc_ptr + g_loc_n * 8, g_ws)
                    __mem_store(g_loc_len + g_loc_n * 8, g_wl)
                    mut g_loc_n = g_loc_n + 1
                    mut added = 1
                }
            }
            mut nws = g_ws
            mut nwl = g_wl
            if skip_char(':') == 0 {
                mut r = fail("expected ':' and a type after the name")
            } else {
                if scan_word() == 0 {
                    mut r = fail("expected a type")
                } else {
                    mut vk = vec_type_word()
                }
            }
            if vk > 0 {
                if g_kern == 0 {
                    mut r = fail("a vector is a local of a .kernel only")
                    mut vk = 0
                }
                if kind != 3 {
                    mut r = fail("a vector is a local, not a parameter or a result")
                    mut vk = 0
                }
            }
            if added == 1 {
                if g_kern == 1 {
                    if g_isa != ISA_WASM {
                        mut r = kern_slot(vk)
                    } else {
                        mut r = wa_kern_slot(vk)
                    }
                }
                if kind == 1 {
                    // the messages of do_param name the parameter
                    mut g_ws = nws
                    mut g_wl = nwl
                    mut r = do_param(g_loc_n - 1 - g_loc_base)
                }
            }
        }
    }
    if kind != 1 {
        mut g_par_open = 0
    }
    mut r = 0
}

// "call" of the function g_fn_idx with g_b arguments: the called
// function reads as many arguments as it has parameters, and it is no
// coroutine.
fn call_check() (r: i64)
{
    let want: i64 = 0
    if g_emit == 1 {
        if g_fn_idx >= 0 {
            mut want = __mem_load(g_sym_aux + g_fn_idx * 8)
            if __mem_load(g_fn_coro + want * 8) == 1 {
                mut r = fail("a coroutine is not called: coro_create makes one and coro_resume runs it")
            }
            mut want = __mem_load(g_fn_params + want * 8)
            if want != g_b {
                mut r = fail("the argument count is not the number of parameters of the function")
            }
        }
    }
    mut r = 0
}

// Write one instruction.  The name has been read; op is its opcode.
fn emit_ins(op: i64) (r: i64)
{
    let eop: i64 = 0
    let after_call: i64 = 0
    mut r = read_operands(op)
    if op == INS_RET2 {
        if is_coro() == 1 {
            mut r = fail("a coroutine has one result: ret2 is for a .func")
        }
    }
    if op == INS_RETN {
        if is_coro() == 1 {
            mut r = fail("a coroutine has one result: retn is for a .func")
        }
    }
    if op == INS_PUSH_RET2 {
        if g_prev_op != INS_CALL {
            if g_prev_op != INS_CALL_PTR {
                mut r = fail("push_ret2 must come right after call or call_ptr")
            }
        }
    }
    if op == INS_PUSH_RETN {
        // push_retn 2, 3, ... right after a call, one after the other
        if g_prev_op == INS_PUSH_RETN {
            if g_a != g_prev_a + 1 { mut r = fail("push_retn takes the words in order: 2, 3, ...") }
        } else {
            if g_prev_op == INS_CALL { mut after_call = 1 }
            if g_prev_op == INS_CALL_PTR { mut after_call = 1 }
            if after_call == 0 {
                mut r = fail("push_retn must come right after call or call_ptr")
            } else {
                if g_a != 2 { mut r = fail("push_retn 2 comes first after the call") }
            }
        }
    }
    mut g_prev_a = g_a
    mut g_prev_op = op
    mut eop = op
    // push_fn_name is another name of push_fn
    if op == INS_PUSH_FN_NAME { mut eop = INS_PUSH_FN }
    // A .kernel has a code writer of its own; vector instructions are
    // for it only.
    if eop >= INS_F32X8_SPLAT {
        if g_kern == 0 {
            mut r = fail_word("vector instructions belong in a .kernel")
        }
    }
    if g_kern == 1 {
        if g_fmt >= 2 {
            if g_isa == ISA_WASM {
                mut r = wa_k_ins(eop)
            } else {
            if g_kreg == 1 {
                mut r = kreg_ins(eop)
            } else {
                if g_isa == ISA_AARCH64 { mut r = a64_k_ins(eop) }
                if g_isa == ISA_X86_64 { mut r = x64_k_ins(eop) }
            }
            }
        }
    } else {
    if eop >= INS_F32X8_SPLAT {
        mut r = 0
    } else {
    if g_fmt == FMT_BYTECODE {
        mut r = bc_ins(eop)
    } else {
        if g_depth == 0 {
            mut r = fail("instruction outside a function")
        }
        if op == INS_CALL {
            mut r = call_check()
        }
        if g_isa == ISA_AARCH64 { mut r = a64_ins(eop) }
        if g_isa == ISA_X86_64 { mut r = x64_ins(eop) }
        if g_isa == ISA_WASM { mut r = wa_ins(eop) }
    }
    }
    }
    mut r = 0
}

// ".global @NAME: TYPE = VALUE" (phase 0)
fn do_global() (r: i64)
{
    let idx: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    let v: i64 = 0
    if scan_at_name() > 0 {
        mut np = g_ws
        mut nl = g_wl
        if skip_char(':') == 0 {
            mut r = fail("expected ':' and a type after the name")
        } else {
            mut r = scan_word()
        }
        mut v = 0
        if skip_char('=') == 1 {
            mut v = scan_int()
        }
        mut idx = sym_add(1, 0, np, nl)
        if idx >= 0 {
            if g_glob_n >= 65536 {
                mut r = fail("too many globals (limit 65536)")
            } else {
                __mem_store(g_sym_val + idx * 8, g_glob_n)
                __mem_store(g_glob_val + g_glob_n * 8, v)
                mut g_glob_n = g_glob_n + 1
            }
        }
    }
    mut r = 0
}

// ".func @NAME", ".coro @NAME" for a coroutine (is_co 1) and ".kernel
// @NAME" for a kernel function (is_co 2, see "Kernel functions").
fn do_func(is_co: i64) (r: i64)
{
    let idx: i64 = 0
    let in_rtl: i64 = 0
    let n: i64 = 0
    let kr: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    if is_co == 2 {
        if g_fmt == FMT_BYTECODE {
            mut r = fail("a .kernel is machine code only (--object, --exec, --run)")
        }
        if g_depth > 0 {
            mut r = fail("a .kernel cannot stand inside another function")
        }
    }
    if g_kern == 1 {
        mut r = fail("a .kernel holds no other function")
    }
    // a nested function ends the parameters of the function around it
    mut g_par_open = 0
    if is_co == 1 {
        if (g_fmt >= 2) & (g_isa != ISA_WASM) {
            // the frame size and "CORO" before the entry (see
            // "Coroutines"); the function gets number g_scope_next + 1
            mut n = 0
            if g_emit == 1 {
                mut n = __mem_load(g_fn_slots + (g_scope_next + 1) * 8)
            }
            mut r = code32(coro_frame_size(n))
            mut r = code32(0x434F524F)
        }
    }
    mut in_rtl = 0
    if scan_at_name() > 0 {
        mut np = g_ws
        mut nl = g_wl
        if g_rtl_start > 0 {
            if g_ws >= g_rtl_start {
                mut in_rtl = 1
            }
        }
        if in_rtl == 0 {
            if rtl_name() == 1 {
                if g_phase == 1 {
                    mut r = fail_word("names that start with rt. belong to the runtime of the assembler")
                }
            }
        }
        if g_phase == 1 {
            mut idx = sym_add(2, 0, g_ws, g_wl)
            if idx >= 0 {
                __mem_store(g_sym_val + idx * 8, g_code_pos)
                __mem_store(g_sym_aux + idx * 8, g_scope_next + 1)
                if in_rtl == 1 {
                    // a function of the runtime: known in this file only
                    mut r = rtl_note(idx)
                } else {
                    if g_depth == 0 {
                        __mem_store(g_ftop + g_ftop_n * 8, idx)
                        mut g_ftop_n = g_ftop_n + 1
                    } else {
                        __mem_store(g_fnest + g_fnest_n * 8, idx)
                        mut g_fnest_n = g_fnest_n + 1
                    }
                }
            }
        }
    }
    if g_depth >= 60 {
        mut r = fail("functions nested too deeply")
    } else {
        mut r = lt_func(np, nl, in_rtl)
        __mem_store(g_scope_stack + g_depth * 8, g_scope)
        __mem_store(g_loc_stack + g_depth * 8, g_loc_base)
        __mem_store(g_par_stack + g_depth * 8, g_par_n)
        mut g_depth = g_depth + 1
        mut g_scope_next = g_scope_next + 1
        mut g_scope = g_scope_next
        mut g_loc_base = g_loc_n
        mut g_par_n = 0
        mut g_par_open = 1
        if is_co == 2 {
            __mem_store(g_fn_coro + g_scope * 8, 0)
            __mem_store(g_fn_kern + g_scope * 8, 1)
            if is_web() == 1 {
                // an ordinary function of WebAssembly, whose vectors are
                // locals of type v128
                mut r = wa_func_begin()
                mut g_kern = 1
                mut g_kreg = 0
                mut r = wa_kern_begin()
            } else {
                mut r = kern_begin()
            }
        } else {
        __mem_store(g_fn_coro + g_scope * 8, is_co)
        __mem_store(g_fn_kern + g_scope * 8, 0)
        if g_fmt >= 2 {
            // a function that can be one is a register function (see
            // "Register functions")
            mut kr = 0
            if is_co == 0 {
                if g_isa < 2 {
                    if g_kreg_on == 1 {
                        mut kr = kreg_check()
                    } else {
                        mut g_kr_why = 9
                        mut g_kr_line = g_line
                    }
                    // the functions of the text (not those of the
                    // runtime) are counted, and with --functions the
                    // ones that are no register functions are printed
                    if g_phase == 2 {
                        if in_rtl == 0 {
                            mut g_kr_all = g_kr_all + 1
                            mut g_kr_cnt = g_kr_cnt + kr
                            if kr == 0 {
                                if g_kr_rep == 1 { mut r = kreg_report(np, nl) }
                            }
                        }
                    }
                }
            }
            if kr == 1 {
                mut r = kreg_begin()
            } else {
            if g_isa == ISA_AARCH64 {
                mut r = a64_func_begin()
                if is_co == 1 { mut r = a64_coro_entry() }
            }
            if g_isa == ISA_X86_64 {
                mut r = x64_func_begin()
                if is_co == 1 { mut r = x64_coro_entry() }
            }
            if g_isa == ISA_WASM { mut r = wa_func_begin() }
            }
        }
        }
    }
    mut r = 0
}

// ".endfunc"
fn do_endfunc() (r: i64)
{
    if g_depth == 0 {
        mut r = fail(".endfunc without .func")
    } else {
        if g_fmt >= 2 {
            // Machine code must not run past the end of a function into
            // the next one: brk #1 / ud2 stop a function without "ret".
            if g_isa == ISA_AARCH64 { mut r = a64(0xD4200020) }
            if g_isa == ISA_X86_64 { mut r = xb(2, 0x0F0B) }
            if g_isa == ISA_WASM { mut r = wa_func_end() }
        }
        if g_phase == 1 {
            __mem_store(g_fn_slots + g_scope * 8, g_loc_n - g_loc_base)
            __mem_store(g_fn_params + g_scope * 8, g_par_n)
        }
    }
    if g_kb_body == 1 {
        // the lines of the kernel once more, for its second body
        mut r = kern_body2()
    } else {
    if g_depth > 0 {
        if g_kern == 1 {
            if g_isa == ISA_WASM {
                mut g_kern = 0
            } else {
                mut r = kern_end()
            }
        }
        mut g_depth = g_depth - 1
        mut r = lt_func_end()
        mut g_loc_n = g_loc_base
        mut g_scope = __mem_load(g_scope_stack + g_depth * 8)
        mut g_loc_base = __mem_load(g_loc_stack + g_depth * 8)
        mut g_par_n = __mem_load(g_par_stack + g_depth * 8)
        mut g_par_open = 0
        if g_isa == ISA_WASM { mut r = wa_drop() }
    }
    }
    mut r = 0
}

// Handle the current line, whose first word has been read.  Phase 0
// reads the .global lines and nothing else; the other phases read
// everything but them.
fn do_line() (r: i64)
{
    let op: i64 = 0
    let idx: i64 = 0
    let is_label: i64 = 0
    let decl: i64 = 0
    let handled: i64 = 0
    mut handled = 1
    mut is_label = 0
    if g_lp < g_le {
        if __byte_load(g_src, g_lp) == ':' {
            mut is_label = 1
        }
    }
    if word_is(".global") == 1 {
        if g_phase == 0 {
            mut r = do_global()
        } else {
            mut handled = 0
        }
    } else {
    if g_phase == 0 {
        mut handled = 0
        // with the C library the .extern lines are read here (see
        // function_operand)
        if g_libc == 1 {
            if word_is(".extern") == 1 {
                mut r = do_extern()
                mut handled = 1
            }
        }
    } else {
    if __byte_load(g_src, g_ws) == '.' {
        if word_is(".func") == 1 {
            mut r = do_func(0)
        } else {
        if word_is(".coro") == 1 {
            mut r = do_func(1)
        } else {
        if word_is(".kernel") == 1 {
            mut r = do_func(2)
        } else {
        if word_is(".endfunc") == 1 {
            mut r = do_endfunc()
        } else {
        if word_is(".extern") == 1 {
            mut r = do_extern()
        } else {
        if word_is(".export") == 1 {
            mut r = do_export()
        } else {
        if word_is(".loop") == 1 {
            mut r = do_loop()
        } else {
        if word_is(".bound") == 1 {
            mut r = do_bound()
        } else {
        if word_is(".line") == 1 {
            mut r = do_dir_line()
        } else {
        if word_is(".file") == 1 {
            mut r = do_dir_file()
        } else {
            mut r = fail_word("unknown directive")
            mut g_lp = g_le
        }
        }
        }
        }
        }
        }
        }
        }
        }
        }
    } else {
    if is_label == 1 {
        mut g_lp = g_lp + 1
        mut g_par_open = 0
        mut g_prev_op = 0
        if (g_kern == 1) & (g_isa != ISA_WASM) {
            mut r = kern_label_sync()
        }
        if (g_kern == 1) & (g_isa == ISA_WASM) {
            mut r = wa_kern_label()
        }
        if g_phase == 1 {
            mut idx = sym_add(3, g_scope, g_ws, g_wl)
            if idx >= 0 {
                __mem_store(g_sym_val + idx * 8, g_code_pos)
                if is_web() == 1 {
                    __mem_store(g_sym_val + idx * 8, wa_here())
                }
            }
        }
        if (g_kern == 1) & (g_isa != ISA_WASM) {
            mut r = kern_label()
        }
    } else {
        mut decl = 0
        if word_is("param") == 1 { mut decl = 1 }
        if word_is("ret") == 1 {
            // "ret" alone is the instruction, "ret NAME: TYPE" a declaration
            if at_end() == 0 { mut decl = 2 }
        }
        if word_is("local") == 1 { mut decl = 3 }
        if decl > 0 {
            mut r = do_slot_decl(decl)
        } else {
            mut op = mnemonic_op()
            if op < 0 {
                mut op = vec_mnemonic()
            }
            if op < 0 {
                mut r = fail_word("unknown instruction")
                mut g_lp = g_le
            } else {
                mut g_par_open = 0
                mut r = emit_ins(op)
            }
        }
    }
    }
    }
    }
    if handled == 0 {
        mut g_lp = g_le
    } else {
        if g_errors == 0 {
            if at_end() == 0 {
                mut r = fail_at("unexpected text", g_lp, g_le - g_lp)
            }
        }
    }
    mut r = 0
}

// Read the whole text once, for the phase in g_phase.
fn run_pass() (r: i64)
{
    let more: i64 = 0
    let load: i64 = 0
    mut g_pos = 0
    mut g_line = 0
    mut g_depth = 0
    mut g_scope = 0
    mut g_scope_next = 0
    mut g_loc_n = 0
    mut g_loc_base = 0
    mut g_par_n = 0
    mut g_par_open = 0
    mut g_wi_n = 0
    mut g_wi_base = 0
    mut r = lt_reset()
    mut more = 1
    while more == 1 {
        while next_line() == 1 {
            if scan_word() > 0 {
                mut r = do_line()
            } else {
                if g_phase == 1 {
                    if at_end() == 0 {
                        mut r = fail_at("unexpected text", g_lp, g_le - g_lp)
                    }
                }
            }
        }
        mut more = 0
        // The program calls a builtin that is written in alang: the
        // runtime follows the input, here and in phase 2.
        if g_phase == 1 {
            if g_rtl_start == 0 {
                if g_depth == 0 {
                    mut load = 0
                    if g_rtl_need + g_rtl_heap + g_rtl_mem + g_rtl_par + g_rtl_bnd + g_rtl_num >= 1 {
                        // every part takes memory from the heap
                        mut g_rtl_heap = 1
                        mut load = 1
                    }
                    // a program with main gets the crash report (see
                    // "Lines and crashes"), which needs no other part
                    if g_lt_rec == 1 {
                        if main_symbol() >= 0 {
                            mut g_lt_on = 1
                            mut g_rtl_crash = 1
                            mut load = 1
                        }
                    }
                    if load == 1 {
                        mut r = rtl_load()
                        mut g_pos = g_rtl_start
                        mut more = 1
                    }
                }
            }
        }
    }
    if g_phase == 1 {
        if g_depth != 0 {
            mut r = fail(".func without .endfunc")
        }
    }
    mut r = 0
}

// The symbol of the function called main, or -1.  The name is looked for
// in the table by its bytes, since it does not come from the input here.
fn main_symbol() (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    mut r = 0 - 1
    mut i = 0
    while i < g_sym_count {
        if __mem_load(g_sym_kind + i * 8) == 2 {
            if __mem_load(g_sym_len + i * 8) == 4 {
                mut p = __mem_load(g_sym_ptr + i * 8)
                if __byte_load(g_src, p) == 'm' {
                    if __byte_load(g_src, p + 1) == 'a' {
                        if __byte_load(g_src, p + 2) == 'i' {
                            if __byte_load(g_src, p + 3) == 'n' {
                                mut r = i
                                mut i = g_sym_count
                            }
                        }
                    }
                }
            }
        }
        mut i = i + 1
    }
}

// What stands in front of the functions (bytecode only).
fn code_begin() (r: i64)
{
    if g_fmt == FMT_BYTECODE {
        mut r = bc_start()
        // the first byte of the strings belongs to none of them, so that
        // the offset 0 is the place of no string
        mut r = str8(0)
    }
    if g_fmt == FMT_RUN {
        // coro_create reads the 8 bytes before a function: in memory of
        // its own the code does not start with one
        mut r = code64(0)
    }
    mut r = 0
}

// What stands behind the functions in machine code: the entry point,
// when there is a function main, the print routines in use and the
// vector kernels in use.
fn code_end() (r: i64)
{
    let idx: i64 = 0
    let np: i64 = 0
    let off: i64 = 0
    if (g_fmt >= 2) & (g_isa != ISA_WASM) {
        mut g_entry_off = 0 - 1
        mut idx = main_symbol()
        if idx >= 0 {
            mut off = __mem_load(g_sym_val + idx * 8)
            mut np = __mem_load(g_fn_params + __mem_load(g_sym_aux + idx * 8) * 8)
            if np > 2 {
                if g_phase == 1 {
                    if g_fmt == FMT_RUN {
                        mut r = fail_file("main takes at most 2 parameters (argc and argv) when run from memory")
                    } else {
                        if g_fmt == FMT_EXEC {
                            mut r = fail_file("main takes at most 2 parameters (argc and argv) in an executable file")
                        } else {
                            mut r = fail_file("main takes at most 2 parameters (argc and argv) in an object file")
                        }
                    }
                }
            }
            mut g_entry_off = g_code_pos
            mut r = lt_pseudo("rt.entry", 2)
            if g_isa == ISA_AARCH64 {
                mut r = a64_entry(off, np)
            } else {
                mut r = x64_entry(off, np)
            }
        }
        if g_isa == ISA_AARCH64 {
            mut r = a64_runtime()
        } else {
            mut r = x64_runtime()
        }
        mut r = vk_routines()
        if g_lt_on == 1 {
            mut r = crash_code()
            mut r = lt_write()
        }
    }
    mut r = 0
}

// === Lines and crashes ===
//
// The compiler writes ".file PATH" and ".line N" lines (see "Lines" in
// dfvm/ASSEMBLY.md): the place in the alang source that the code below
// them comes from.  Machine code without the C library and without
// --strip notes, while it is written, which function, file and line each
// piece of the code belongs to (the rows).  When the program has a
// function main, the code ends with these rows as a table, the line
// table, and with a handler of the signals of a crash: SIGSEGV, SIGBUS,
// SIGILL, SIGTRAP and SIGFPE.  The entry point installs it, on a stack of
// its own (64 KiB), so that it also runs when the stack has overflowed.
// The handler calls rt.crash in dfvm_rt.al, which looks the place up in
// the table, follows the frame records to the callers and prints
//
//     walk.al:17: segmentation fault in read_at, address 0x0
//       called from walk (walk.al:31), main (walk.al:44)
//
// on standard error.  Then the handler sets the action of the signal
// back to the default and sends the signal to the program again, so the
// program ends by the signal as it did without the handler: a shell says
// 139 for SIGSEGV (128 + its number), a process that waits for it sees
// the signal, and the system writes a core file where it keeps them.
// With the C library (--libc and iOS) the system's crash reports remain;
// bytecode and WebAssembly have neither.
//
// The table, at a multiple of 8, all numbers little endian:
//   +0  "ALT1"           +4  its offset in the code
//   +8  functions F      +12 files N         +16 rows R
//   +20, +24, +28, +32   where the functions, the files, the rows and the
//                        names start, from the start of the table
//   functions: F times the code offset where it starts (4 bytes) and the
//              offset of its name in the names * 4 + flags (4 bytes):
//              1 no frame record (the return address is in x30 or at the
//              stack pointer), 2 the calls end here (the entry point, the
//              start of a thread, the handler)
//   files:     N times the offset of the name (4 bytes)
//   rows:      R times: the distance in bytes from the row before (from
//              0 for the first), then w = the difference of the line from
//              the row before (zigzag: 0, -1, 1, -2 ... become 0, 1, 2,
//              3 ...) * 2 + s, and when s is 1 the function + 1 and the
//              file + 1 (0 for none), each an unsigned LEB128.  A row
//              holds from its offset to the next row.
//   names:     the names of the functions and then of the files, each
//              with a zero byte behind it.

// g_lt_rec is 1 when the code notes the rows, g_lt_on when it gets the
// table and the handler as well (such code with a function main).
let g_lt_rec: i64 = 0
let g_lt_on: i64 = 0
// The place that the code being written comes from: the function (its
// number + 1), the file (its number + 1) and the line, 0 for none.
let g_lt_fn: i64 = 0
let g_lt_file: i64 = 0
let g_lt_line: i64 = 0
// The place before each function that is open, three words a depth, and
// where the last top-level function started (for the second body of a
// kernel, kern_body2).
let g_lt_stk: i64 = 0
let g_lt_sfile: i64 = 0
let g_lt_sline: i64 = 0
// The rows, at most g_lt_cap: the code offset, function, file and line.
let g_lt_cap: i64 = 0
let g_lt_rn: i64 = 0
let g_lt_ra: i64 = 0
let g_lt_rf: i64 = 0
let g_lt_ri: i64 = 0
let g_lt_rl: i64 = 0
// The functions: the code offset, the address and length of the name,
// the flags.  The names of the routines of the assembler (lt_pseudo) are
// copied to g_lt_pb.
let g_lt_fnn: i64 = 0
let g_lt_fo: i64 = 0
let g_lt_fp: i64 = 0
let g_lt_fl: i64 = 0
let g_lt_ff: i64 = 0
let g_lt_pb: i64 = 0
let g_lt_pbn: i64 = 0
// The files: the address and length of the name, whose bytes are in
// g_lt_fb.  They are kept from phase 1 to phase 2.
let g_lt_fin: i64 = 0
let g_lt_fip: i64 = 0
let g_lt_fil: i64 = 0
let g_lt_fb: i64 = 0
let g_lt_fbn: i64 = 0
// Code offsets: the table, the setup of the handler (called by the entry
// point), the place in it behind the stack of the handler, the handler,
// the place in it that ends the program when the signal cannot be sent
// again, and the routine that ends a handler on Linux on x86-64 (the
// kernel wants one).  Each is the one of phase 1 while phase 2 runs.
let g_lt_off: i64 = 0
let g_cr_setup: i64 = 0
let g_cr_skip: i64 = 0
let g_cr_handler: i64 = 0
let g_cr_fail: i64 = 0
let g_cr_restorer: i64 = 0

// Before phase 0: whether the code notes rows, and the memory for them.
fn lt_init() (r: i64)
{
    mut g_lt_rec = 0
    if g_fmt >= 2 {
        if g_isa != ISA_WASM {
            if g_libc == 0 {
                if g_w_strip == 0 { mut g_lt_rec = 1 }
            }
        }
    }
    if g_lt_rec == 1 {
        // a row or a function needs a line of at least 8 bytes in the
        // text (.line N, .func @F, .endfunc), but those of the assembler
        mut g_lt_cap = (g_src_len + g_rtl_len) / 8 + 1024
        mut g_lt_ra = alloc(g_lt_cap * 8)
        mut g_lt_rf = alloc(g_lt_cap * 8)
        mut g_lt_ri = alloc(g_lt_cap * 8)
        mut g_lt_rl = alloc(g_lt_cap * 8)
        mut g_lt_fo = alloc(g_lt_cap * 8)
        mut g_lt_fp = alloc(g_lt_cap * 8)
        mut g_lt_fl = alloc(g_lt_cap * 8)
        mut g_lt_ff = alloc(g_lt_cap * 8)
        mut g_lt_stk = alloc(64 * 24)
        mut g_lt_pb = alloc(4096)
        mut g_lt_fip = alloc(65536)
        mut g_lt_fil = alloc(65536)
        mut g_lt_fb = alloc(g_src_len + g_rtl_len + 16)
    }
    mut r = 0
}

// At the start of every phase: no place, no rows, no functions.
fn lt_reset() (r: i64)
{
    mut g_lt_fn = 0
    mut g_lt_file = 0
    mut g_lt_line = 0
    mut g_lt_rn = 0
    mut g_lt_fnn = 0
    mut g_lt_pbn = 0
    mut r = 0
}

// A row for the code from here on, with the place in g_lt_fn, g_lt_file
// and g_lt_line.  It replaces a row at the same offset (no code lies
// between them), and none is added when the row before has the place.
fn lt_row() (r: i64)
{
    let n: i64 = 0
    let same: i64 = 0
    if g_lt_rec == 1 {
        mut n = g_lt_rn
        if n > 0 {
            if __mem_load(g_lt_ra + (n - 1) * 8) == g_code_pos {
                mut n = n - 1
            }
        }
        mut same = 0
        if n > 0 {
            if __mem_load(g_lt_rf + (n - 1) * 8) == g_lt_fn {
                if __mem_load(g_lt_ri + (n - 1) * 8) == g_lt_file {
                    if __mem_load(g_lt_rl + (n - 1) * 8) == g_lt_line {
                        mut same = 1
                    }
                }
            }
        }
        if same == 1 {
            mut g_lt_rn = n
        } else {
            if n >= g_lt_cap {
                mut r = fail("internal: too many rows in the line table")
            } else {
                __mem_store(g_lt_ra + n * 8, g_code_pos)
                __mem_store(g_lt_rf + n * 8, g_lt_fn)
                __mem_store(g_lt_ri + n * 8, g_lt_file)
                __mem_store(g_lt_rl + n * 8, g_lt_line)
                mut g_lt_rn = n + 1
            }
        }
    }
    mut r = 0
}

// A function that starts here, named by the n bytes at address p, is the
// function of the code from here on.
fn lt_add_func(p: i64, n: i64, flags: i64) (r: i64)
{
    if g_lt_fnn >= g_lt_cap {
        mut r = fail("internal: too many functions in the line table")
    } else {
        __mem_store(g_lt_fo + g_lt_fnn * 8, g_code_pos)
        __mem_store(g_lt_fp + g_lt_fnn * 8, p)
        __mem_store(g_lt_fl + g_lt_fnn * 8, n)
        __mem_store(g_lt_ff + g_lt_fnn * 8, flags)
        mut g_lt_fnn = g_lt_fnn + 1
        mut g_lt_fn = g_lt_fnn
    }
    mut r = 0
}

// .func, .coro or .kernel (do_func), before g_depth counts the function:
// it is named by the nl bytes at np in the text, and in_rtl is 1 for a
// function of the runtime, which has no lines.  The place around it is
// kept for its .endfunc.
fn lt_func(np: i64, nl: i64, in_rtl: i64) (r: i64)
{
    if g_lt_rec == 1 {
        __mem_store(g_lt_stk + g_depth * 24, g_lt_fn)
        __mem_store(g_lt_stk + g_depth * 24 + 8, g_lt_file)
        __mem_store(g_lt_stk + g_depth * 24 + 16, g_lt_line)
        if in_rtl == 1 {
            mut g_lt_file = 0
            mut g_lt_line = 0
        }
        if g_depth == 0 {
            mut g_lt_sfile = g_lt_file
            mut g_lt_sline = g_lt_line
        }
        mut r = lt_add_func(g_src + np, nl, 0)
        mut r = lt_row()
    }
    mut r = 0
}

// .endfunc (do_endfunc), after g_depth stopped counting the function:
// inside another function the code goes on at the place before it; at
// the top no function and no line follow, and the file stays, as in the
// compiler (dfvm_func_body in parser.al).
fn lt_func_end() (r: i64)
{
    if g_lt_rec == 1 {
        if g_depth > 0 {
            mut g_lt_fn = __mem_load(g_lt_stk + g_depth * 24)
            mut g_lt_file = __mem_load(g_lt_stk + g_depth * 24 + 8)
            mut g_lt_line = __mem_load(g_lt_stk + g_depth * 24 + 16)
            mut r = lt_row()
        } else {
            mut g_lt_fn = 0
            mut g_lt_line = 0
        }
    }
    mut r = 0
}

// The second body of a kernel (kern_body2) reads its lines again from
// where the first one started.
fn lt_kern_body2() (r: i64)
{
    if g_lt_rec == 1 {
        mut g_lt_file = g_lt_sfile
        mut g_lt_line = g_lt_sline
        mut r = lt_row()
    }
    mut r = 0
}

// A routine that the assembler writes itself (the entry point, the print
// routines, the vector kernels, the handler) starts here: a function
// without lines, named name.  flags as in the table.
fn lt_pseudo(name: string, flags: i64) (r: i64)
{
    let n: i64 = 0
    let p: i64 = 0
    let i: i64 = 0
    if g_lt_rec == 1 {
        mut n = str_len(name)
        mut p = g_lt_pb + g_lt_pbn
        mut i = 0
        while i < n {
            __byte_store(p, i, __byte_load(name, i))
            mut i = i + 1
        }
        mut g_lt_pbn = g_lt_pbn + n
        mut g_lt_file = 0
        mut g_lt_line = 0
        mut r = lt_add_func(p, n, flags)
        mut r = lt_row()
    }
    mut r = 0
}

// ".line N": the code that follows comes from line N of the file of the
// last .file line; 0 is no line.
fn do_dir_line() (r: i64)
{
    let n: i64 = 0
    mut n = scan_int()
    if g_num_ok == 1 {
        if n < 0 {
            mut r = fail("a line number is 0 or more")
        } else {
            mut g_lt_line = n
            if g_depth > 0 { mut r = lt_row() }
        }
    }
    mut r = 0
}

// ".file "PATH"": the code that follows comes from the file PATH, from no
// line until the next .line line.
fn do_dir_file() (r: i64)
{
    let i: i64 = 0
    mut i = lt_file_read()
    if i >= 0 {
        mut g_lt_file = i + 1
        mut g_lt_line = 0
        if g_depth > 0 { mut r = lt_row() }
    }
    mut r = 0
}

// The string of a .file line.  Returns the number of the file, the same
// for the same name, or -1 after an error.  Without rows the name is only
// read.
fn lt_file_read() (r: i64)
{
    let p: i64 = 0
    let n: i64 = 0
    let c: i64 = 0
    let i: i64 = 0
    let k: i64 = 0
    let same: i64 = 0
    let q: i64 = 0
    mut r = 0 - 1
    if skip_char('"') == 0 {
        mut r = fail("expected a string in double quotes")
    } else {
        mut p = g_lt_fb + g_lt_fbn
        mut n = 0
        mut c = string_byte()
        while c >= 0 {
            if c == 0 {
                mut r = fail("the name of a file holds no zero byte")
                mut c = 0 - 2
            } else {
                if g_lt_rec == 1 {
                    __byte_store(p, n, c)
                }
                mut n = n + 1
                mut c = string_byte()
            }
        }
        if c == 0 - 1 {
            mut r = 0
            if g_lt_rec == 1 {
                mut r = 0 - 1
                mut i = 0
                while i < g_lt_fin {
                    if __mem_load(g_lt_fil + i * 8) == n {
                        mut q = __mem_load(g_lt_fip + i * 8)
                        mut same = 1
                        mut k = 0
                        while k < n {
                            if __byte_load(q, k) != __byte_load(p, k) {
                                mut same = 0
                                mut k = n
                            }
                            mut k = k + 1
                        }
                        if same == 1 {
                            mut r = i
                            mut i = g_lt_fin
                        }
                    }
                    mut i = i + 1
                }
                if r < 0 {
                    if g_lt_fin >= 8192 {
                        mut r = fail("too many files (8192 at most)")
                        mut r = 0 - 1
                    } else {
                        __mem_store(g_lt_fip + g_lt_fin * 8, p)
                        __mem_store(g_lt_fil + g_lt_fin * 8, n)
                        mut r = g_lt_fin
                        mut g_lt_fin = g_lt_fin + 1
                        mut g_lt_fbn = g_lt_fbn + n
                    }
                }
            }
        }
    }
}

// The number of bytes of v (0 or more) as an unsigned LEB128.
fn lt_uleb_size(v: i64) (r: i64)
{
    let x: i64 = 0
    mut x = v
    mut r = 1
    while x >= 128 {
        mut x = x >> 7
        mut r = r + 1
    }
}

// v (0 or more) as an unsigned LEB128 in the code.
fn lt_uleb(v: i64) (r: i64)
{
    let x: i64 = 0
    mut x = v
    while x >= 128 {
        mut r = code8((x & 127) | 128)
        mut x = x >> 7
    }
    mut r = code8(x)
}

// 0, -1, 1, -2, 2 ... as 0, 1, 2, 3, 4 ...
fn lt_zigzag(v: i64) (r: i64)
{
    if v >= 0 {
        mut r = v * 2
    } else {
        mut r = (0 - v) * 2 - 1
    }
}

// The rows of the table: written into the code when emit is 1; returns
// their size in bytes.
fn lt_rows(emit: i64) (r: i64)
{
    let i: i64 = 0
    let a: i64 = 0
    let f: i64 = 0
    let fi: i64 = 0
    let l: i64 = 0
    let w: i64 = 0
    let sw: i64 = 0
    let prev_a: i64 = 0
    let prev_f: i64 = 0
    let prev_fi: i64 = 0
    let prev_l: i64 = 0
    let size: i64 = 0
    mut size = 0
    mut i = 0
    while i < g_lt_rn {
        mut a = __mem_load(g_lt_ra + i * 8)
        mut f = __mem_load(g_lt_rf + i * 8)
        mut fi = __mem_load(g_lt_ri + i * 8)
        mut l = __mem_load(g_lt_rl + i * 8)
        mut sw = 0
        if f != prev_f { mut sw = 1 }
        if fi != prev_fi { mut sw = 1 }
        mut w = lt_zigzag(l - prev_l) * 2 + sw
        if emit == 1 {
            mut r = lt_uleb(a - prev_a)
            mut r = lt_uleb(w)
            if sw == 1 {
                mut r = lt_uleb(f)
                mut r = lt_uleb(fi)
            }
        } else {
            mut size = size + lt_uleb_size(a - prev_a) + lt_uleb_size(w)
            if sw == 1 {
                mut size = size + lt_uleb_size(f) + lt_uleb_size(fi)
            }
        }
        mut prev_a = a
        mut prev_f = f
        mut prev_fi = fi
        mut prev_l = l
        mut i = i + 1
    }
    mut r = size
}

// The bytes of a name and a zero byte behind them.
fn lt_name(p: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < n {
        mut r = code8(__byte_load(p, i))
        mut i = i + 1
    }
    mut r = code8(0)
}

// The line table, at the end of the code.
fn lt_write() (r: i64)
{
    let o_files: i64 = 0
    let o_rows: i64 = 0
    let o_names: i64 = 0
    let off: i64 = 0
    let i: i64 = 0
    while (g_code_pos & 7) != 0 {
        mut r = code8(0)
    }
    mut g_lt_off = g_code_pos
    mut o_files = 40 + g_lt_fnn * 8
    mut o_rows = o_files + g_lt_fin * 4
    mut o_names = o_rows + lt_rows(0)
    mut r = code32(0x31544C41)      // "ALT1"
    mut r = code32(g_lt_off)
    mut r = code32(g_lt_fnn)
    mut r = code32(g_lt_fin)
    mut r = code32(g_lt_rn)
    mut r = code32(40)
    mut r = code32(o_files)
    mut r = code32(o_rows)
    mut r = code32(o_names)
    mut r = code32(0)
    mut off = 0
    mut i = 0
    while i < g_lt_fnn {
        mut r = code32(__mem_load(g_lt_fo + i * 8))
        mut r = code32(off * 4 + __mem_load(g_lt_ff + i * 8))
        mut off = off + __mem_load(g_lt_fl + i * 8) + 1
        mut i = i + 1
    }
    mut i = 0
    while i < g_lt_fin {
        mut r = code32(off)
        mut off = off + __mem_load(g_lt_fil + i * 8) + 1
        mut i = i + 1
    }
    mut r = lt_rows(1)
    mut i = 0
    while i < g_lt_fnn {
        mut r = lt_name(__mem_load(g_lt_fp + i * 8), __mem_load(g_lt_fl + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_lt_fin {
        mut r = lt_name(__mem_load(g_lt_fip + i * 8), __mem_load(g_lt_fil + i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// The signals of a crash, i from 0 to 4: SIGSEGV, SIGBUS, SIGILL, SIGTRAP
// and SIGFPE.
fn crash_signal(i: i64) (r: i64)
{
    mut r = 11
    if i == 1 { mut r = os_pick(10, 7, 7, 10) }
    if i == 2 { mut r = 4 }
    if i == 3 { mut r = 5 }
    if i == 4 { mut r = 8 }
}

// The call of the setup of the handler at the start of the entry point
// (a64_entry, x64_entry).
fn crash_setup_call() (r: i64)
{
    if g_lt_on == 1 {
        if g_isa == ISA_AARCH64 {
            mut r = a64_branch(0x94000000, g_cr_setup)
        } else {
            mut r = code8(0xE8)
            mut r = x64_rel32(g_cr_setup)
        }
    }
    mut r = 0
}

// The setup and the handler, behind the other routines (code_end).
fn crash_code() (r: i64)
{
    mut r = lt_pseudo("rt.crash_handler", 2)
    if g_isa == ISA_AARCH64 {
        mut r = a64_crash_setup()
        mut r = a64_crash_handler()
    } else {
        mut r = x64_crash_setup()
        mut r = x64_crash_handler()
    }
    mut r = 0
}

// adr x<rd>, the code at offset target (within 1 MiB)
fn a64_adr(rd: i64, target: i64) (r: i64)
{
    let d: i64 = 0
    mut d = target - g_code_pos
    if g_emit == 1 {
        if d >= 1048576 {
            mut r = fail("internal: adr more than 1 MiB away")
        }
        if d < 0 - 1048576 {
            mut r = fail("internal: adr more than 1 MiB away")
        }
    }
    mut r = a64(0x10000000 | ((d & 3) << 29) | (((d >> 2) & 524287) << 5) | rd)
}

// aarch64: the setup, a function that keeps x0 and x1.  A stack for the
// handler from mmap, given to sigaltstack (left out when mmap fails), and
// the action of the five signals, with sigaction: the handler, on that
// stack (SA_ONSTACK), with the info and the context (SA_SIGINFO).  The
// stack_t and the action are built at [sp, #32].
fn a64_crash_setup() (r: i64)
{
    let i: i64 = 0
    mut g_cr_setup = g_code_pos
    mut r = a64(0xA9BB7BFD)         // stp x29, x30, [sp, #-80]!
    mut r = a64(0x910003FD)         // mov x29, sp
    mut r = a64(0xA90107E0)         // stp x0, x1, [sp, #16]
    // mmap(0, 65536, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
    mut r = a64_imm(0, 0)
    mut r = a64_imm(1, 65536)
    mut r = a64_imm(2, 3)
    mut r = a64_imm(3, os_value(1))
    mut r = a64_imm(4, 0 - 1)
    mut r = a64_imm(5, 0)
    mut r = a64_syscall(SYS_MMAP)
    mut r = a64_sys_error()
    // tbnz x0, #63, skip
    mut r = a64(0xB7F80000 | ((((g_cr_skip - g_code_pos) >> 2) & 16383) << 5))
    // stack_t: the address, then the size and the flags 0 (Linux: the
    // flags, then the size)
    mut r = a64(0xF90013E0)         // str x0, [sp, #32]
    mut r = a64_imm(9, 65536)
    if g_os == OS_LINUX {
        mut r = a64(0xF90017FF)     // str xzr, [sp, #40]
        mut r = a64(0xF9001BE9)     // str x9, [sp, #48]
    } else {
        mut r = a64(0xF90017E9)     // str x9, [sp, #40]
        mut r = a64(0xF9001BFF)     // str xzr, [sp, #48]
    }
    mut r = a64(0x910083E0)         // add x0, sp, #32
    mut r = a64(0xD2800001)         // mov x1, #0
    mut r = a64_syscall(SYS_SIGALTSTACK)         // sigaltstack
    mut g_cr_skip = g_code_pos
    // the action: the handler first
    mut r = a64_adr(9, g_cr_handler)
    mut r = a64(0xF90013E9)         // str x9, [sp, #32]
    if g_os == OS_MACOS {
        // macOS: the handler is also the trampoline that the kernel
        // calls; the mask (4 bytes) 0, the flags (4 bytes)
        // SA_ONSTACK | SA_SIGINFO (0x41)
        mut r = a64(0xF90017E9)     // str x9, [sp, #40]
        mut r = a64_imm(10, 65 << 32)
        mut r = a64(0xF9001BEA)     // str x10, [sp, #48]
    } else {
        if g_os == OS_LINUX {
            // Linux: the flags SA_ONSTACK | SA_SIGINFO (8 bytes), no
            // restorer, the mask 0 (8 bytes)
            mut r = a64_imm(10, 0x08000004)
        } else {
            // FreeBSD: the flags SA_ONSTACK | SA_SIGINFO (4 bytes), the
            // mask 0 (16 bytes)
            mut r = a64_imm(10, 65)
        }
        mut r = a64(0xF90017EA)     // str x10, [sp, #40]
        mut r = a64(0xF9001BFF)     // str xzr, [sp, #48]
        mut r = a64(0xF9001FFF)     // str xzr, [sp, #56]
    }
    mut i = 0
    while i < 5 {
        mut r = a64_imm(0, crash_signal(i))
        mut r = a64(0x910083E1)     // add x1, sp, #32
        mut r = a64(0xD2800002)     // mov x2, #0
        if g_os == OS_LINUX {
            mut r = a64(0xD2800103) // mov x3, #8: the size of the mask
        }
        mut r = a64_syscall(SYS_SIGACTION)     // sigaction
        mut i = i + 1
    }
    mut r = a64(0xA94107E0)         // ldp x0, x1, [sp, #16]
    mut r = a64(0xA8C57BFD)         // ldp x29, x30, [sp], #80
    mut r = a64(0xD65F03C0)         // ret
    mut r = 0
}

// aarch64: the handler.  It gets the signal in x0, its info in x1 and the
// context in x2 (macOS: in x2, x3 and x4, x0 being the handler).  The
// registers of the place of the crash are in the context: pc, x29, sp and
// x30 at 272, 248, 264 and 256 from the start of the saved registers,
// which are at the context + 168 on Linux, at the context on FreeBSD,
// and at the address at the context + 48 on macOS.  The address of the
// fault is in the info, at 16 (Linux) or 24.  rt.crash gets a block of
// 8 words: the signal, pc, x29, sp, x30, the address, the table, 0.  x29
// = 0 ends the frame records there, and no coroutine runs.
//
// rt.crash returns the signal in x0.  The handler then sets its action
// back to the default (sigaction with 32 zero bytes, at [sp, #16]),
// sends it to the program (kill) and lets it through (sigprocmask
// SIG_UNBLOCK: 1 on Linux, 2 on the others, with the set
// 1 << (signal - 1) at [sp, #48]): the signal is held while its handler
// runs, and comes now.  When it went to another thread, which ends the
// program, this one waits in a loop.  When kill fails the program ends
// with 128 + the signal.
fn a64_crash_handler() (r: i64)
{
    mut g_cr_handler = g_code_pos
    if g_os == OS_MACOS {
        mut r = a64(0xAA0203E0)     // mov x0, x2
        mut r = a64(0xAA0303E1)     // mov x1, x3
        mut r = a64(0xF9401882)     // ldr x2, [x4, #48]
    }
    if g_os == OS_LINUX {
        mut r = a64(0x9102A042)     // add x2, x2, #168
    }
    mut r = a64(0xD10103FF)         // sub sp, sp, #64
    mut r = a64(0xF90003E0)         // str x0, [sp]
    mut r = a64(0xF9408849)         // ldr x9, [x2, #272]
    mut r = a64(0xF90007E9)         // str x9, [sp, #8]
    mut r = a64(0xF9407C49)         // ldr x9, [x2, #248]
    mut r = a64(0xF9000BE9)         // str x9, [sp, #16]
    mut r = a64(0xF9408449)         // ldr x9, [x2, #264]
    mut r = a64(0xF9000FE9)         // str x9, [sp, #24]
    mut r = a64(0xF9408049)         // ldr x9, [x2, #256]
    mut r = a64(0xF90013E9)         // str x9, [sp, #32]
    if g_os == OS_LINUX {
        mut r = a64(0xF9400829)     // ldr x9, [x1, #16]
    } else {
        mut r = a64(0xF9400C29)     // ldr x9, [x1, #24]
    }
    mut r = a64(0xF90017E9)         // str x9, [sp, #40]
    mut r = a64_adr(9, g_lt_off)
    mut r = a64(0xF9001BE9)         // str x9, [sp, #48]
    mut r = a64(0xF9001FFF)         // str xzr, [sp, #56]
    mut r = a64(0x910003E0)         // mov x0, sp
    mut r = a64(0xD280001D)         // mov x29, #0
    mut r = a64(0xD280001E)         // mov x30, #0
    mut r = a64(0xD2800014)         // mov x20, #0
    mut r = a64_push()
    mut r = a64_branch(0x94000000, rtl_sym_off(253))
    // the signal is in x0: add sp, sp, #16 (the argument) ; str x0, [sp]
    mut r = a64(0x910043FF)
    mut r = a64(0xF90003E0)
    mut r = a64(0xA9017FFF)         // stp xzr, xzr, [sp, #16]
    mut r = a64(0xA9027FFF)         // stp xzr, xzr, [sp, #32]
    mut r = a64(0x910043E1)         // add x1, sp, #16
    mut r = a64(0xD2800002)         // mov x2, #0
    if g_os == OS_LINUX {
        mut r = a64(0xD2800103)     // mov x3, #8: the size of the mask
    }
    mut r = a64_syscall(SYS_SIGACTION)         // sigaction
    mut r = a64(0xF94003E0)         // ldr x0, [sp]
    mut r = a64(0xD100040A)         // sub x10, x0, #1
    mut r = a64(0xD2800029)         // mov x9, #1
    mut r = a64(0x9ACA2129)         // lsl x9, x9, x10
    mut r = a64(0xA9037FE9)         // stp x9, xzr, [sp, #48]
    mut r = a64_syscall(SYS_GETPID)         // getpid
    mut r = a64(0xF94003E1)         // ldr x1, [sp]
    if g_os == OS_MACOS {
        mut r = a64(0xD2800022)     // mov x2, #1: POSIX
    }
    mut r = a64_syscall(SYS_KILL)         // kill
    mut r = a64_sys_error()
    // cbnz x0, fail
    mut r = a64(0xB5000000 | ((((g_cr_fail - g_code_pos) >> 2) & 524287) << 5))
    mut r = a64_imm(0, os_pick(2, 1, 1, 2))
    mut r = a64(0x9100C3E1)         // add x1, sp, #48
    mut r = a64(0xD2800002)         // mov x2, #0
    if g_os == OS_LINUX {
        mut r = a64(0xD2800103)     // mov x3, #8
    }
    mut r = a64_syscall(SYS_SIGPROCMASK)         // sigprocmask
    mut r = a64(0x14000000)         // b .
    mut g_cr_fail = g_code_pos
    mut r = a64(0xF94003E0)         // ldr x0, [sp]
    mut r = a64(0x91020000)         // add x0, x0, #128
    mut r = a64_exit(1)
    mut r = 0
}

// x86-64: the setup (see a64_crash_setup), a function that keeps rdi and
// rsi.  On Linux the action names a restorer, which the kernel requires.
fn x64_crash_setup() (r: i64)
{
    let i: i64 = 0
    mut g_cr_setup = g_code_pos
    mut r = xb(4, 0x554889E5)       // push rbp ; mov rbp, rsp
    mut r = xb(2, 0x5756)           // push rdi ; push rsi
    mut r = xb(4, 0x4883EC30)       // sub rsp, 48
    // mmap(0, 65536, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
    mut r = xb(2, 0x31FF)           // xor edi, edi
    mut r = code8(0xBE)             // mov esi, 65536
    mut r = code32(65536)
    mut r = code8(0xBA)             // mov edx, 3
    mut r = code32(3)
    mut r = xb(2, 0x41BA)           // mov r10d, flags
    mut r = code32(os_value(1))
    mut r = xb(3, 0x49C7C0)         // mov r8, -1
    mut r = code32(0 - 1)
    mut r = xb(3, 0x4531C9)         // xor r9d, r9d
    mut r = x64_syscall(SYS_MMAP)
    mut r = x64_sys_error()
    mut r = xb(3, 0x4885C0)         // test rax, rax
    mut r = xb(2, 0x0F88)           // js skip
    mut r = x64_rel32(g_cr_skip)
    // stack_t at [rsp]: the address, the size and the flags 0 (Linux:
    // the flags, then the size)
    mut r = xb(4, 0x48890424)       // mov [rsp], rax
    mut r = xb(5, 0x48C7442408)     // mov qword [rsp + 8], ...
    if g_os == OS_LINUX { mut r = code32(0) } else { mut r = code32(65536) }
    mut r = xb(5, 0x48C7442410)     // mov qword [rsp + 16], ...
    if g_os == OS_LINUX { mut r = code32(65536) } else { mut r = code32(0) }
    mut r = xb(3, 0x4889E7)         // mov rdi, rsp
    mut r = xb(2, 0x31F6)           // xor esi, esi
    mut r = x64_syscall(SYS_SIGALTSTACK)         // sigaltstack
    mut g_cr_skip = g_code_pos
    // the action at [rsp]: the handler first
    mut r = xb(3, 0x488D05)         // lea rax, [rip + handler]
    mut r = x64_rel32(g_cr_handler)
    mut r = xb(4, 0x48890424)       // mov [rsp], rax
    mut r = xb(5, 0x48C7442408)     // mov qword [rsp + 8], flags
    if g_os == OS_LINUX {
        // SA_ONSTACK | SA_SIGINFO | SA_RESTORER, the restorer
        mut r = code32(0x0C000004)
        mut r = xb(3, 0x488D05)     // lea rax, [rip + restorer]
        mut r = x64_rel32(g_cr_restorer)
        mut r = xb(5, 0x4889442410) // mov [rsp + 16], rax
    } else {
        // FreeBSD: SA_ONSTACK | SA_SIGINFO (4 bytes), the mask 0
        mut r = code32(65)
        mut r = xb(5, 0x48C7442410) // mov qword [rsp + 16], 0
        mut r = code32(0)
    }
    mut r = xb(5, 0x48C7442418)     // mov qword [rsp + 24], 0
    mut r = code32(0)
    mut i = 0
    while i < 5 {
        mut r = code8(0xBF)         // mov edi, signal
        mut r = code32(crash_signal(i))
        mut r = xb(3, 0x4889E6)     // mov rsi, rsp
        mut r = xb(2, 0x31D2)       // xor edx, edx
        if g_os == OS_LINUX {
            mut r = xb(2, 0x41BA)   // mov r10d, 8: the size of the mask
            mut r = code32(8)
        }
        mut r = x64_syscall(SYS_SIGACTION)     // sigaction
        mut i = i + 1
    }
    mut r = xb(4, 0x4883C430)       // add rsp, 48
    mut r = xb(4, 0x5E5F5DC3)       // pop rsi ; pop rdi ; pop rbp ; ret
    mut r = 0
}

// x86-64: the handler (see a64_crash_handler), with the signal in rdi,
// the info in rsi and the context in rdx.  The context has rip, rbp and
// rsp at 168, 120 and 160 on Linux, at 176, 88 and 200 on FreeBSD; the
// address of the fault is in the info at 16 (Linux) or 24.  rt.crash
// gets 0 for x30.  Behind it, as on aarch64: the default action at
// [rsp + 8], the set at [rsp + 40], kill and sigprocmask.
fn x64_crash_handler() (r: i64)
{
    mut g_cr_handler = g_code_pos
    mut r = xb(4, 0x4883E4F0)       // and rsp, -16
    mut r = xb(4, 0x4883EC40)       // sub rsp, 64
    mut r = xb(4, 0x48893C24)       // mov [rsp], rdi
    mut r = xb(3, 0x488B82)         // mov rax, [rdx + rip]
    mut r = code32(os_pick(0, 0, 168, 176))
    mut r = xb(5, 0x4889442408)     // mov [rsp + 8], rax
    mut r = xb(3, 0x488B82)         // mov rax, [rdx + rbp]
    mut r = code32(os_pick(0, 0, 120, 88))
    mut r = xb(5, 0x4889442410)     // mov [rsp + 16], rax
    mut r = xb(3, 0x488B82)         // mov rax, [rdx + rsp]
    mut r = code32(os_pick(0, 0, 160, 200))
    mut r = xb(5, 0x4889442418)     // mov [rsp + 24], rax
    mut r = xb(5, 0x48C7442420)     // mov qword [rsp + 32], 0
    mut r = code32(0)
    mut r = xb(3, 0x488B46)         // mov rax, [rsi + address]
    mut r = code8(os_pick(0, 0, 16, 24))
    mut r = xb(5, 0x4889442428)     // mov [rsp + 40], rax
    mut r = xb(3, 0x488D05)         // lea rax, [rip + table]
    mut r = x64_rel32(g_lt_off)
    mut r = xb(5, 0x4889442430)     // mov [rsp + 48], rax
    mut r = xb(5, 0x48C7442438)     // mov qword [rsp + 56], 0
    mut r = code32(0)
    mut r = xb(3, 0x4889E0)         // mov rax, rsp
    mut r = xb(2, 0x31ED)           // xor ebp, ebp
    mut r = xb(3, 0x4531E4)         // xor r12d, r12d
    mut r = code8(0x50)             // push rax
    mut r = code8(0xE8)             // call rt.crash
    mut r = x64_rel32(rtl_sym_off(253))
    mut r = code8(0x59)             // pop rcx: the argument (rax: the signal)
    mut r = xb(4, 0x48890424)       // mov [rsp], rax
    mut r = xb(2, 0x31C9)           // xor ecx, ecx
    mut r = xb(5, 0x48894C2408)     // mov [rsp + 8], rcx
    mut r = xb(5, 0x48894C2410)     // mov [rsp + 16], rcx
    mut r = xb(5, 0x48894C2418)     // mov [rsp + 24], rcx
    mut r = xb(5, 0x48894C2420)     // mov [rsp + 32], rcx
    mut r = xb(2, 0x89C7)           // mov edi, eax
    mut r = xb(5, 0x488D742408)     // lea rsi, [rsp + 8]
    mut r = xb(2, 0x31D2)           // xor edx, edx
    if g_os == OS_LINUX {
        mut r = xb(2, 0x41BA)       // mov r10d, 8: the size of the mask
        mut r = code32(8)
    }
    mut r = x64_syscall(SYS_SIGACTION)         // sigaction
    mut r = xb(3, 0x8B0C24)         // mov ecx, [rsp]
    mut r = xb(2, 0xFFC9)           // dec ecx
    mut r = code8(0xB8)             // mov eax, 1
    mut r = code32(1)
    mut r = xb(3, 0x48D3E0)         // shl rax, cl
    mut r = xb(5, 0x4889442428)     // mov [rsp + 40], rax
    mut r = xb(5, 0x48C7442430)     // mov qword [rsp + 48], 0
    mut r = code32(0)
    mut r = x64_syscall(SYS_GETPID)         // getpid
    mut r = xb(2, 0x89C7)           // mov edi, eax
    mut r = xb(3, 0x8B3424)         // mov esi, [rsp]
    mut r = x64_syscall(SYS_KILL)         // kill
    mut r = x64_sys_error()
    mut r = xb(3, 0x4885C0)         // test rax, rax
    mut r = xb(2, 0x0F85)           // jnz fail
    mut r = x64_rel32(g_cr_fail)
    mut r = code8(0xBF)             // mov edi, SIG_UNBLOCK
    mut r = code32(os_pick(2, 1, 1, 2))
    mut r = xb(5, 0x488D742428)     // lea rsi, [rsp + 40]
    mut r = xb(2, 0x31D2)           // xor edx, edx
    if g_os == OS_LINUX {
        mut r = xb(2, 0x41BA)       // mov r10d, 8
        mut r = code32(8)
    }
    mut r = x64_syscall(SYS_SIGPROCMASK)         // sigprocmask
    mut r = xb(2, 0xEBFE)           // jmp .
    mut g_cr_fail = g_code_pos
    mut r = xb(3, 0x8B3C24)         // mov edi, [rsp]
    mut r = xb(2, 0x81C7)           // add edi, 128
    mut r = code32(128)
    mut r = x64_syscall(SYS_EXIT)
    if g_os == OS_LINUX {
        // the restorer: rt_sigreturn
        mut g_cr_restorer = g_code_pos
        mut r = code8(0xB8)         // mov eax, 15
        mut r = code32(15)
        mut r = xb(2, 0x0F05)       // syscall
    }
    mut r = 0
}

// === Vector kernels ===
//
// The builtins from 100 on.  fsqrt (100) is one instruction of the
// processor.  The others (101 to 121) are loops over floats in memory
// that use the vector instructions of the processor: NEON on aarch64,
// SSE2 or AVX2 on x86-64.  dfvm/ASSEMBLY.md, "Vector kernels", describes
// what each one computes.
//
// A kernel is a routine that is written once at the end of the code,
// when the program calls it, like the print routines.  The routines are
// not written by hand here: selfhost/dfvm_vk_a64.s and
// selfhost/dfvm_vk_x64.s hold them as assembly, and
// selfhost/dfvm_vk_embed.sh writes their bytes into vk_text below.  A
// routine takes its arguments in the first argument registers (x0 to
// x4; rdi, rsi, rdx, rcx, r8) and gives its result in x0 or rax, so a
// call loads the arguments from the stack, calls, and puts the result in
// their place.
//
// On x86-64 every kernel has two bodies, and --simd says which of them a
// program gets (g_simd): 1 the SSE2 body, 2 the AVX2 body, 0 both.  With
// both, the routine starts with a few instructions that pick one by a
// word at the end of the file's data: 0 at first, then 1 (SSE2) or 2
// (AVX2), the answer of the processor check (routine 13), which is asked
// while the word is still 0.  Two threads that ask at once store the
// same answer.

// The routine of the kernel builtin bid, 0 to 12 and 14 to 20, or -1 when
// bid is not a kernel.  The numbers are those of the sections in dfvm_vk_a64.s and
// dfvm_vk_x64.s.
fn vk_id(bid: i64) (r: i64)
{
    mut r = 0 - 1
    if bid == BI_VEC_DOT_F32 { mut r = 0 }     // vec_dot_f32
    if bid == BI_VEC_DOT_BF16_F32 { mut r = 1 }     // vec_dot_bf16_f32
    if bid == BI_VEC_SUM_F32 { mut r = 2 }     // vec_sum_f32
    if bid == BI_VEC_SUMSQ_F32 { mut r = 0 }     // vec_sumsq_f32: the dot product of a with a
    if bid == BI_VEC_MAX_F32 { mut r = 3 }     // vec_max_f32
    if bid == BI_VEC_ARGMAX_F32 { mut r = 4 }     // vec_argmax_f32
    if bid == BI_VEC_ADD_F32 { mut r = 5 }     // vec_add_f32
    if bid == BI_VEC_SUB_F32 { mut r = 6 }     // vec_sub_f32
    if bid == BI_VEC_MUL_F32 { mut r = 7 }     // vec_mul_f32
    if bid == BI_VEC_SCALE_F32 { mut r = 8 }     // vec_scale_f32
    if bid == BI_VEC_AXPY_F32 { mut r = 9 }     // vec_axpy_f32
    if bid == BI_VEC_SQRT_F32 { mut r = 10 }    // vec_sqrt_f32
    if bid == BI_VEC_BF16_TO_F32 { mut r = 11 }    // vec_bf16_to_f32
    if bid == BI_VEC_FILL_F32 { mut r = 12 }    // vec_fill_f32
    if bid == BI_VEC_MATVEC_BF16_F32 { mut r = 14 }    // vec_matvec_bf16_f32
    if bid == BI_VEC_EXP_F32 { mut r = 15 }    // vec_exp_f32
    if bid == BI_VEC_TANH_F32 { mut r = 16 }    // vec_tanh_f32
    if bid == BI_VEC_GELU_TANH_F32 { mut r = 17 }    // vec_gelu_tanh_f32
    if bid == BI_VEC_F32_TO_Q8 { mut r = 18 }    // vec_f32_to_q8
    if bid == BI_VEC_BF16_TO_Q8 { mut r = 19 }    // vec_bf16_to_q8
    if bid == BI_VEC_MATVEC_Q8 { mut r = 20 }    // vec_matvec_q8
}

// The number of arguments of the kernel builtin bid.
fn vk_args(bid: i64) (r: i64)
{
    mut r = 3
    if bid >= BI_VEC_SUM_F32 {
        if bid <= BI_VEC_ARGMAX_F32 { mut r = 2 }
    }
    if bid >= BI_VEC_ADD_F32 {
        if bid <= BI_VEC_AXPY_F32 { mut r = 4 }
    }
    if bid == BI_VEC_MATVEC_BF16_F32 { mut r = 5 }
    if bid == BI_VEC_MATVEC_Q8 { mut r = 5 }
}

// Note that the program calls kernel routine id.  Returns the code offset
// of the routine: the one of phase 1 while phase 2 runs, which is the
// final one.
fn vk_need(id: i64) (r: i64)
{
    __mem_store(g_vk_use + id * 8, 1)
    if g_isa == ISA_X86_64 {
        if g_simd == 0 {
            mut g_vk_word = 1
        }
    }
    mut r = __mem_load(g_vk_off + id * 8)
}

// Where the word of the processor check lies in the data: behind the
// globals, the strings and the data of the runtime (rt_data) when the
// program has it, on a multiple of 8.  g_strs_size and g_rt_dat are known
// after phase 1, and the kernel routines are written at the end of the
// code.
fn vk_word_off() (r: i64)
{
    mut r = g_glob_n * 8 + ((g_strs_size + 7) / 8) * 8
    if g_rt_dat == 1 {
        mut r = rt_data_off() + rt_data_size()
    }
}

// Append the bytes that the text gives as hexadecimal digits.
fn vk_put(text: string) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while __byte_load(text, i) != 0 {
        mut r = code8(hex_value(__byte_load(text, i)) * 16 + hex_value(__byte_load(text, i + 1)))
        mut i = i + 2
    }
    mut r = 0
}

// >>> kernel code (written by selfhost/dfvm_vk_embed.sh from dfvm_vk_a64.s and dfvm_vk_x64.s; do not edit)
fn vk_text(form: i64, id: i64) (r: string)
{
    mut r = 0
    if form == 0 {
        if id == 0 { mut r = "0004004F0104004F0204004F0304004F0404004F0504004F0604004F0704004F5F0000F12D06005449FC45D3A90300B4104440AD124C41AD145442AD165C43AD386440AD3A6C41AD3C7442AD3E7C43AD10DE386E31DE396E52DE3A6E73DE3B6E94DE3C6EB5DE3D6ED6DE3E6EF7DE3F6E00D4304E21D4314E42D4324E63D4334E84D4344EA5D4354EC6D4364EE7D4374E0000029121000291290500F1A1FCFF5400D4244E21D4254E42D4264E63D4274E00D4224E21D4234E00D4214E0140006E00D4214E00D8307E421040F2E0000054014440BC224440BC2108221E0028211E420400F161FFFF5400C0221E0000669EC0035FD6" }
        if id == 1 { mut r = "0004004F0104004F0204004F0304004F0404004F0504004F0604004F0704004F5F0000F12D07005449FC45D3690400B4186440AD1A6C41AD103B612E113B616E323B612E333B616E543B612E553B616E763B612E773B616E386440AD3A6C41AD3C7442AD3E7C43AD10DE386E31DE396E52DE3A6E73DE3B6E94DE3C6EB5DE3D6ED6DE3E6EF7DE3F6E00D4304E21D4314E42D4324E63D4334E84D4344EA5D4354EC6D4364EE7D4374E0000019121000291290500F1E1FBFF5400D4244E21D4254E42D4264E63D4274E00D4224E21D4234E00D4214E0140006E00D4214E00D8307E421040F2200100540A2440784A3D10534101271E224440BC2108221E0028211E420400F121FFFF5400C0221E0000669EC0035FD6" }
        if id == 2 { mut r = "0004004F0104004F0204004F0304004F0404004F0504004F0604004F0704004F3F0000F14D04005429FC45D3090200B4104440AD124C41AD145442AD165C43AD00D4304E21D4314E42D4324E63D4334E84D4344EA5D4354EC6D4364EE7D4374E00000291290500F141FEFF5400D4244E21D4254E42D4264E63D4274E00D4224E21D4234E00D4214E0140006E00D4214E00D8307E211040F2A0000054014440BC0028211E210400F1A1FFFF5400C0221E0000669EC0035FD6" }
        if id == 3 { mut r = "0AF0BF52400D044E011CA04E021CA04E031CA04E041CA04E051CA04E061CA04E071CA04E3F0000F1CD060054EA0300AA29FC45D3090300B4504540AD524D41AD545542AD565D43AD18E6A06E001EB86E38E6A16E211EB86E58E6A26E421EB86E78E6A36E631EB86E98E6A46E841EB86EB8E6A56EA51EB86ED8E6A66EC61EB86EF8E6A76EE71EB86E4A010291290500F141FDFF5498E4A06E801CB86EB8E4A16EA11CB86ED8E4A26EC21CB86EF8E4A36EE31CB86E58E4A06E401CB86E78E4A16E611CB86E38E4A06E201CB86E0140006E38E4A06E201CB86E01040C5E38E4A07E201CB86E291040F2C0000054414540BC38E4A07E201CB86E290500F181FFFF5400C0221E0000669EC0035FD6" }
        if id == 4 { mut r = "0AF0BF52400D044E011CA04E021CA04E031CA04E041CA04E051CA04E061CA04E071CA04E3F0000F1CD060054EA0300AA29FC45D3090300B4504540AD524D41AD545542AD565D43AD18E6A06E001EB86E38E6A16E211EB86E58E6A26E421EB86E78E6A36E631EB86E98E6A46E841EB86EB8E6A56EA51EB86ED8E6A66EC61EB86EF8E6A76EE71EB86E4A010291290500F141FDFF5498E4A06E801CB86EB8E4A16EA11CB86ED8E4A26EC21CB86EF8E4A36EE31CB86E58E4A06E401CB86E78E4A16E611CB86E38E4A06E201CB86E0140006E38E4A06E201CB86E01040C5E38E4A07E201CB86E291040F2C0000054414540BC38E4A07E201CB86E290500F181FFFF540A0080D23F0000F1ED00005401786ABC0020211EA00000544A0500915F0101EB6BFFFF540A008092E0030AAAC0035FD6" }
        if id == 5 { mut r = "7F0000F12D02005469FC42D3E90000B42004C13C4104C13C00D4214E0004813C290500F161FFFF54630440F2E0000054204440BC414440BC0028211E004400BC630400F161FFFF54000080D2C0035FD6" }
        if id == 6 { mut r = "7F0000F12D02005469FC42D3E90000B42004C13C4104C13C00D4A14E0004813C290500F161FFFF54630440F2E0000054204440BC414440BC0038211E004400BC630400F161FFFF54000080D2C0035FD6" }
        if id == 7 { mut r = "7F0000F12D02005469FC42D3E90000B42004C13C4104C13C00DC216E0004813C290500F161FFFF54630440F2E0000054204440BC414440BC0008211E004400BC630400F161FFFF54000080D2C0035FD6" }
        if id == 8 { mut r = "4200679E4240621E4204044E7F0000F1ED01005469FC42D3C90000B42004C13C00DC226E0004813C290500F181FFFF54630440F2C0000054204440BC0008221E004400BC630400F181FFFF54000080D2C0035FD6" }
        if id == 9 { mut r = "2200679E4240621E4204044E7F0000F16D02005469FC42D3090100B44004C13C0100C03D00DC226E00D4214E0004813C290500F141FFFF54630440F200010054404440BC010040BD0008221E0028211E004400BC630400F141FFFF54000080D2C0035FD6" }
        if id == 10 { mut r = "5F0000F1ED01005449FC42D3C90000B42004C13C00F8A16E0004813C290500F181FFFF54420440F2C0000054204440BC00C0211E004400BC420400F181FFFF54000080D2C0035FD6" }
        if id == 11 { mut r = "5F0000F1ED01005449FC42D3C90000B4208440FC0038612E0004813C290500F181FFFF54420440F2C00000542A2440784A3D10530A4400B8420400F181FFFF54000080D2C0035FD6" }
        if id == 12 { mut r = "2000679E0040621E0004044E5F0000F16D01005449FC42D3890000B40004813C290500F1C1FFFF54420440F280000054004400BC420400F1C1FFFF54000080D2C0035FD6" }
        if id == 14 { mut r = "7F0000F10D090054EB0302AAEC0304AA0004004F0104004F0204004F0304004F0404004F0504004F0604004F0704004F9F0100F12D07005489FD45D3690400B4386440AD3A6C41AD103B612E113B616E323B612E333B616E543B612E553B616E763B612E773B616E786540AD7A6D41AD7C7542AD7E7D43AD10DE386E31DE396E52DE3A6E73DE3B6E94DE3C6EB5DE3D6ED6DE3E6EF7DE3F6E00D4304E21D4314E42D4324E63D4334E84D4344EA5D4354EC6D4364EE7D4374E210001916B010291290500F1E1FBFF5400D4244E21D4254E42D4264E63D4274E00D4224E21D4234E00D4214E0140006E00D4214E00D8307E8C1140F2200100542A2440784A3D10534101271E624540BC2108221E0028211E8C0500F121FFFF54004400BC630400F141F7FF54000080D2C0035FD6" }
        if id == 15 { mut r = "E90B00105F0000F16D0B00544AFC42D38A0500B42004C13C2101C03D00F4214E2105C03D00F4A14E2109C03D01DC216E22A8214E41D8214E230DC03D23DC236E00D4A34E2311C03D23DC236E00D4A34E04DC206E2515C03DA5DC206E2319C03DA5D4234EA5DC206E231DC03DA5D4234EA5DC206E2321C03DA5D4234EA5DC206E2325C03DA5D4234EA5DC206E2329C03DA5D4234EA5DC246EA5D4204E232DC03DA5D4234E2331C03D4284A34E4254374FA0DC226E0004813C4A0500F1C1FAFF54420440F280050054204440BC2101C03D00F4214E2105C03D00F4A14E2109C03D01DC216E22A8214E41D8214E230DC03D23DC236E00D4A34E2311C03D23DC236E00D4A34E04DC206E2515C03DA5DC206E2319C03DA5D4234EA5DC206E231DC03DA5D4234EA5DC206E2321C03DA5D4234EA5DC206E2325C03DA5D4234EA5DC206E2329C03DA5D4234EA5DC246EA5D4204E232DC03DA5D4234E2331C03D4284A34E4254374FA0DC226E004400BC420400F1C1FAFF54000080D2C0035FD60000AEC20000AEC20000AEC20000AEC20000B0420000B0420000B0420000B0423BAAB83F3BAAB83F3BAAB83F3BAAB83F0080313F0080313F0080313F0080313F83805EB983805EB983805EB983805EB967695039676950396769503967695039CE43B73ACE43B73ACE43B73ACE43B73A0889083C0889083C0889083C0889083CC1A92A3DC1A92A3DC1A92A3DC1A92A3DAAAA2A3EAAAA2A3EAAAA2A3EAAAA2A3E0000003F0000003F0000003F0000003F0000803F0000803F0000803F0000803F7F0000007F0000007F0000007F000000EAF0BABBEAF0BABBEAF0BABBEAF0BABB4E13A93C4E13A93C4E13A93C4E13A93C2D1E5CBD2D1E5CBD2D1E5CBD2D1E5CBD9383083E9383083E9383083E9383083E99AAAABE99AAAABE99AAAABE99AAAABE0000203F0000203F0000203F0000203F0000204100002041000020410000204100000040000000400000004000000040FFFFFF7FFFFFFF7FFFFFFF7FFFFFFF7F1327373D1327373D1327373D1327373D2A424C3F2A424C3F2A424C3F2A424C3F0000003F0000003F0000003F0000003F" }
        if id == 16 { mut r = "A91300105F0000F12D1300544AFC42D36A0900B42004C13C111CA04E2155C03D061C214E02DC206E2735C03DE7DC226E2339C03DE7D4234EE7DC226E233DC03DE7D4234EE7DC226E2341C03DE7D4234EE7DC226E2345C03DE7D4234EE7DC226EE7DC206EE7D4204E214DC03DD0F4A14E10D6304E2109C03D01DE216E22A8214E41D8214E230DC03D23DC236E10D6A34E2311C03D23DC236E10D6A34E04DE306E2515C03DA5DC306E2319C03DA5D4234EA5DC306E231DC03DA5D4234EA5DC306E2321C03DA5D4234EA5DC306E2325C03DA5D4234EA5DC306E2329C03DA5D4234EA5DC246EA5D4304E232DC03DA5D4234E2331C03D4284A34E4254374FB0DC226E212DC03D10D6214E2251C03D50FC306E30D4B04E2355C03D241E634E101EA44E2549C03DA5E4A66EE51C706EA01CA54E0004813C4A0500F1E1F6FF54420440F260090054204440BC111CA04E2155C03D061C214E02DC206E2735C03DE7DC226E2339C03DE7D4234EE7DC226E233DC03DE7D4234EE7DC226E2341C03DE7D4234EE7DC226E2345C03DE7D4234EE7DC226EE7DC206EE7D4204E214DC03DD0F4A14E10D6304E2109C03D01DE216E22A8214E41D8214E230DC03D23DC236E10D6A34E2311C03D23DC236E10D6A34E04DE306E2515C03DA5DC306E2319C03DA5D4234EA5DC306E231DC03DA5D4234EA5DC306E2321C03DA5D4234EA5DC306E2325C03DA5D4234EA5DC306E2329C03DA5D4234EA5DC246EA5D4304E232DC03DA5D4234E2331C03D4284A34E4254374FB0DC226E212DC03D10D6214E2251C03D50FC306E30D4B04E2355C03D241E634E101EA44E2549C03DA5E4A66EE51C706EA01CA54E004400BC420400F1E1F6FF54000080D2C0035FD60000AEC20000AEC20000AEC20000AEC20000B0420000B0420000B0420000B0423BAAB83F3BAAB83F3BAAB83F3BAAB83F0080313F0080313F0080313F0080313F83805EB983805EB983805EB983805EB967695039676950396769503967695039CE43B73ACE43B73ACE43B73ACE43B73A0889083C0889083C0889083C0889083CC1A92A3DC1A92A3DC1A92A3DC1A92A3DAAAA2A3EAAAA2A3EAAAA2A3EAAAA2A3E0000003F0000003F0000003F0000003F0000803F0000803F0000803F0000803F7F0000007F0000007F0000007F000000EAF0BABBEAF0BABBEAF0BABBEAF0BABB4E13A93C4E13A93C4E13A93C4E13A93C2D1E5CBD2D1E5CBD2D1E5CBD2D1E5CBD9383083E9383083E9383083E9383083E99AAAABE99AAAABE99AAAABE99AAAABE0000203F0000203F0000203F0000203F0000204100002041000020410000204100000040000000400000004000000040FFFFFF7FFFFFFF7FFFFFFF7FFFFFFF7F1327373D1327373D1327373D1327373D2A424C3F2A424C3F2A424C3F2A424C3F0000003F0000003F0000003F0000003F" }
        if id == 17 { mut r = "E91600105F0000F16D1600544AFC42D30A0B00B42004C13C121CA04E01DC206E21DC206E2259C03D21DC226E01D4214E225DC03D20DC226E111CA04E2155C03D061C214E02DC206E2735C03DE7DC226E2339C03DE7D4234EE7DC226E233DC03DE7D4234EE7DC226E2341C03DE7D4234EE7DC226E2345C03DE7D4234EE7DC226EE7DC206EE7D4204E214DC03DD0F4A14E10D6304E2109C03D01DE216E22A8214E41D8214E230DC03D23DC236E10D6A34E2311C03D23DC236E10D6A34E04DE306E2515C03DA5DC306E2319C03DA5D4234EA5DC306E231DC03DA5D4234EA5DC306E2321C03DA5D4234EA5DC306E2325C03DA5D4234EA5DC306E2329C03DA5D4234EA5DC246EA5D4304E232DC03DA5D4234E2331C03D4284A34E4254374FB0DC226E212DC03D10D6214E2251C03D50FC306E30D4B04E2355C03D241E634E101EA44E2549C03DA5E4A66EE51C706EA01CA54E212DC03D00D4214E2261C03D42DE226E40DC206E0004813C4A0500F141F5FF54420440F2000B0054204440BC121CA04E01DC206E21DC206E2259C03D21DC226E01D4214E225DC03D20DC226E111CA04E2155C03D061C214E02DC206E2735C03DE7DC226E2339C03DE7D4234EE7DC226E233DC03DE7D4234EE7DC226E2341C03DE7D4234EE7DC226E2345C03DE7D4234EE7DC226EE7DC206EE7D4204E214DC03DD0F4A14E10D6304E2109C03D01DE216E22A8214E41D8214E230DC03D23DC236E10D6A34E2311C03D23DC236E10D6A34E04DE306E2515C03DA5DC306E2319C03DA5D4234EA5DC306E231DC03DA5D4234EA5DC306E2321C03DA5D4234EA5DC306E2325C03DA5D4234EA5DC306E2329C03DA5D4234EA5DC246EA5D4304E232DC03DA5D4234E2331C03D4284A34E4254374FB0DC226E212DC03D10D6214E2251C03D50FC306E30D4B04E2355C03D241E634E101EA44E2549C03DA5E4A66EE51C706EA01CA54E212DC03D00D4214E2261C03D42DE226E40DC206E004400BC420400F141F5FF54000080D2C0035FD60000AEC20000AEC20000AEC20000AEC20000B0420000B0420000B0420000B0423BAAB83F3BAAB83F3BAAB83F3BAAB83F0080313F0080313F0080313F0080313F83805EB983805EB983805EB983805EB967695039676950396769503967695039CE43B73ACE43B73ACE43B73ACE43B73A0889083C0889083C0889083C0889083CC1A92A3DC1A92A3DC1A92A3DC1A92A3DAAAA2A3EAAAA2A3EAAAA2A3EAAAA2A3E0000003F0000003F0000003F0000003F0000803F0000803F0000803F0000803F7F0000007F0000007F0000007F000000EAF0BABBEAF0BABBEAF0BABBEAF0BABB4E13A93C4E13A93C4E13A93C4E13A93C2D1E5CBD2D1E5CBD2D1E5CBD2D1E5CBD9383083E9383083E9383083E9383083E99AAAABE99AAAABE99AAAABE99AAAABE0000203F0000203F0000203F0000203F0000204100002041000020410000204100000040000000400000004000000040FFFFFF7FFFFFFF7FFFFFFF7FFFFFFF7F1327373D1327373D1327373D1327373D2A424C3F2A424C3F2A424C3F2A424C3F0000003F0000003F0000003F0000003F" }
        if id == 18 { mut r = "5F0000F1AD0E0054497C009129FD45D30A08098BC95FA8522701271EE407034FC507036F5F8000F1CB0900543028DF4C3428DF4C10FAA04E31FAA04E52FAA04E73FAA04E94FAA04EB5FAA04ED6FAA04EF7FAA04E18F6314E5AF6334E9CF6354EDEF6374E18F73A4E9CF73E4E18F73C4E18FB306E061B271E064400BC210002D13028DF4C3428DF4CC820201E20060054C604044E10FE266E10AA214E106EA44E1066A54E31FE266E31AA214E316EA44E3166A54E52FE266E52AA214E526EA44E5266A54E73FE266E73AA214E736EA44E7366A54E94FE266E94AA214E946EA44E9466A54EB5FE266EB5AA214EB56EA44EB566A54ED6FE266ED6AA214ED66EA44ED666A54EF7FE266EF7AA214EF76EA44EF766A54E102A610E302A614E522A610E722A614E942A610EB42A614ED62A610EF62A614E102A210E502A214E942A210ED42A214E505181AC428000D1B6FFFF1710E4004F504181AC428000D1B2FFFF17C20300B4EB0301AAEC0302AA18E4002F704540BC10C2201E184B301E8C0500F181FFFF54061B271E064400BCC820201EE0010054EB0301AA704540BC101A261E0C02201EED0F80529F010D6BACC18C1ACD0F80129F010D6BACB18C1A4C150038420400F1A1FEFF54040000145F150038420400F1C1FFFF54000080D2C0035FD6" }
        if id == 19 { mut r = "5F0000F1ED100054497C009129FD45D30A08098BC95FA8522701271EE407034FC507036F5F8000F18B0B00543824DF4C103B612E113B616E323B612E333B616E543B612E553B616E763B612E773B616E10FAA04E31FAA04E52FAA04E73FAA04E94FAA04EB5FAA04ED6FAA04EF7FAA04E18F6314E5AF6334E9CF6354EDEF6374E18F73A4E9CF73E4E18F73C4E18FB306E061B271E064400BC210001D13824DF4C103B612E113B616E323B612E333B616E543B612E553B616E763B612E773B616EC820201E20060054C604044E10FE266E10AA214E106EA44E1066A54E31FE266E31AA214E316EA44E3166A54E52FE266E52AA214E526EA44E5266A54E73FE266E73AA214E736EA44E7366A54E94FE266E94AA214E946EA44E9466A54EB5FE266EB5AA214EB56EA44EB566A54ED6FE266ED6AA214ED66EA44ED666A54EF7FE266EF7AA214EF76EA44EF766A54E102A610E302A614E522A610E722A614E942A610EB42A614ED62A610EF62A614E102A210E502A214E942A210ED42A214E505181AC428000D1A8FFFF1710E4004F504181AC428000D1A4FFFF17420400B4EB0301AAEC0302AA18E4002F6D254078AD3D1053B001271E10C2201E184B301E8C0500F141FFFF54061B271E064400BCC820201E20020054EB0301AA6D254078AD3D1053B001271E101A261E0C02201EED0F80529F010D6BACC18C1ACD0F80129F010D6BACB18C1A4C150038420400F161FEFF54040000145F150038420400F1C1FFFF54000080D2C0035FD6" }
        if id == 20 { mut r = "7F0000F16D1300549F0000F1E4B3849A897C009129FD45D329F57ED3EB0301AA2C00098BED0302AA4E00098B0004004F0104004F8AFC48D36A0C00B49865C1ACDA6DC1AC1CC33A0E902B604E1CC33A4E906B604E3CC33B0E906B604E3CC33B4E906B604E9865C1ACDA6DC1AC1CC33A0E912B604E1CC33A4E916B604E3CC33B0E916B604E3CC33B4E916B604E9865C1ACDA6DC1AC1CC33A0E922B604E1CC33A4E926B604E3CC33B0E926B604E3CC33B4E926B604E9865C1ACDA6DC1AC1CC33A0E932B604E1CC33A4E936B604E3CC33B0E936B604E3CC33B4E936B604E9865C1ACDA6DC1AC1CC33A0E942B604E1CC33A4E946B604E3CC33B0E946B604E3CC33B4E946B604E9865C1ACDA6DC1AC1CC33A0E952B604E1CC33A4E956B604E3CC33B0E956B604E3CC33B4E956B604E9865C1ACDA6DC1AC1CC33A0E962B604E1CC33A4E966B604E3CC33B0E966B604E3CC33B4E966B604E9865C1ACDA6DC1AC1CC33A0E972B604E1CC33A4E976B604E3CC33B0E976B604E3CC33B4E976B604E10BEB14E52BEB34E94BEB54ED6BEB74E10BEB24E94BEB64E10DA214E94DA214E7865C1ACBA6DC1AC18DF3A6E39DF3B6E10DE386E94DE396E00D4304E21D4344E4A0500F1E1F3FF5400D4214E0140006E00D4214E00D8307E8A1C45D38A0200B49865C1ACDA6DC1AC1CC33A0E902B604E1CC33A4E906B604E3CC33B0E906B604E3CC33B4E906B604E10BAB14E10DA215E784540BCBA4540BC180B3A1E100A381E0028301E4A0500F1C1FDFF548A1040F2A0010054780140BDBA0140BD0B0080D28D158038C9158038AB2D099B4A0500F181FFFF547001221E180B3A1E100A381E0028301E004400BCE1030CAA630400F121EDFF54000080D2C0035FD6" }
    }
    if form == 1 {
        if id == 0 { mut r = "0F57C00F57C90F57D20F57DB0F57E40F57ED0F57F60F57FF4885D20F8EF50000004889D148C1E9050F84A5000000440F1007440F100E450F59C1410F58C0440F104710440F104E10450F59C1410F58C8440F104720440F104E20450F59C1410F58D0440F104730440F104E30450F59C1410F58D8440F104740440F104E40450F59C1410F58E0440F104750440F104E50450F59C1410F58E8440F104760440F104E60450F59C1410F58F0440F104770440F104E70450F59C1410F58F84881C7800000004881C68000000048FFC90F855BFFFFFF0F58C40F58CD0F58D60F58DF0F58C20F58CB0F58C10F12C80F58C1660F70C855F30F58C14883E21F7419F30F100FF30F590EF30F58C14883C7044883C60448FFCA75E7F30F5AC066480F7EC0C3" }
        if id == 1 { mut r = "0F57C00F57C90F57D20F57DB0F57E40F57ED0F57F60F57FF4885D20F8E380100004889D148C1E9050F84E2000000F3440F6F0766450FEFC966450FEFD266450F61C866450F69D0440F101E440F106610450F59CB450F59D4410F58C1410F58CAF3440F6F471066450FEFC966450FEFD266450F61C866450F69D0440F105E20440F106630450F59CB450F59D4410F58D1410F58DAF3440F6F472066450FEFC966450FEFD266450F61C866450F69D0440F105E40440F106650450F59CB450F59D4410F58E1410F58EAF3440F6F473066450FEFC966450FEFD266450F61C866450F69D0440F105E60440F106670450F59CB450F59D4410F58F1410F58FA4883C7404881C68000000048FFC90F851EFFFFFF0F58C40F58CD0F58D60F58DF0F58C20F58CB0F58C10F12C80F58C1660F70C855F30F58C14883E21F741F0FB707C1E010660F6EC8F30F590EF30F58C14883C7024883C60448FFCA75E1F30F5AC066480F7EC0C3" }
        if id == 2 { mut r = "0F57C00F57C90F57D20F57DB0F57E40F57ED0F57F60F57FF4885F60F8E930000004889F148C1E9057453440F1007410F58C0440F104710410F58C8440F104720410F58D0440F104730410F58D8440F104740410F58E0440F104750410F58E8440F104760410F58F0440F104770410F58F84881C78000000048FFC975AD0F58C40F58CD0F58D60F58DF0F58C20F58CB0F58C10F12C80F58C1660F70C855F30F58C14883E61F740DF30F58074883C70448FFCE75F3F30F5AC066480F7EC0C3" }
        if id == 3 { mut r = "B8000080FF660F6EC0660F70C0000F28C80F28D00F28D80F28E00F28E80F28F00F28F84885F60F8EC10000004889F148C1E9054989F84989F17473450F1000440F5FC0410F28C0450F104010440F5FC1410F28C8450F104020440F5FC2410F28D0450F104030440F5FC3410F28D8450F104040440F5FC4410F28E0450F104050440F5FC5410F28E8450F104060440F5FC6410F28F0450F104070440F5FC7410F28F84981C08000000048FFC9758D0F5FE00F5FE90F5FF20F5FFB0F5FF40F5FFD0F5FFE0F12CF0F5FCF660F70C155F30F5FC14983E11F7415F3410F1008F30F5FC80F28C14983C00449FFC975EBF30F5AC066480F7EC0C3" }
        if id == 4 { mut r = "B8000080FF660F6EC0660F70C0000F28C80F28D00F28D80F28E00F28E80F28F00F28F84885F60F8EC10000004889F148C1E9054989F84989F17473450F1000440F5FC0410F28C0450F104010440F5FC1410F28C8450F104020440F5FC2410F28D0450F104030440F5FC3410F28D8450F104040440F5FC4410F28E0450F104050440F5FC5410F28E8450F104060440F5FC6410F28F0450F104070440F5FC7410F28F84981C08000000048FFC9758D0F5FE00F5FE90F5FF20F5FFB0F5FF40F5FFD0F5FFE0F12CF0F5FCF660F70C155F30F5FC14983E11F7415F3410F1008F30F5FC80F28C14983C00449FFC975EB31C04885F67E100F2E04877A02740F48FFC04839F07CF048C7C0FFFFFFFFC3" }
        if id == 5 { mut r = "31C04885C97E3F4989C849C1E80274180F1004060F100C020F58C10F1104074883C01049FFC875E84883E1037418F30F100406F30F580402F30F1104074883C00448FFC975E831C0C3" }
        if id == 6 { mut r = "31C04885C97E3F4989C849C1E80274180F1004060F100C020F5CC10F1104074883C01049FFC875E84883E1037418F30F100406F30F5C0402F30F1104074883C00448FFC975E831C0C3" }
        if id == 7 { mut r = "31C04885C97E3F4989C849C1E80274180F1004060F100C020F59C10F1104074883C01049FFC875E84883E1037418F30F100406F30F590402F30F1104074883C00448FFC975E831C0C3" }
        if id == 8 { mut r = "66480F6ED2F20F5AD20FC6D20031C04885C97E3A4989C849C1E80274140F1004060F59C20F1104074883C01049FFC875EC4883E1037417F30F100406F30F59C2F30F1104074883C00448FFC975E931C0C3" }
        if id == 9 { mut r = "66480F6ED6F20F5AD20FC6D20031C04885C97E464989C849C1E802741B0F1004020F100C070F59C20F58C10F1104074883C01049FFC875E54883E103741CF30F100402F30F59C2F30F580407F30F1104074883C00448FFC975E431C0C3" }
        if id == 10 { mut r = "31C04885D27E3A4989D049C1E80274140F1004060F51C00F1104074883C01049FFC875EC4883E2037417F30F100406F30F51C0F30F1104074883C00448FFCA75E931C0C3" }
        if id == 11 { mut r = "4885D27E4E4989D049C1E803742AF30F6F06660FEFC9660FEFD2660F61C8660F69D0F30F7F0FF30F7F57104883C6104883C72049FFC875D64883E20774150FB706C1E01089074883C6024883C70448FFCA75EB31C0C3" }
        if id == 12 { mut r = "66480F6EC6F20F5AC00FC6C0004885D27E284989D049C1E802740C0F11074883C71049FFC875F44883E203740DF30F11074883C70448FFCA75F331C0C3" }
        if id == 13 { mut r = "534989CA4989D341B901000000B8010000000FA281E10000001881F900000018752431C90F01D083E00683F8067517B80700000031C90FA2F7C320000000740641B9020000005B4C89D14C89DA4489C8C3" }
        if id == 14 { mut r = "4885C90F8E710100004989D14D89C20F57C00F57C90F57D20F57DB0F57E40F57ED0F57F60F57FF4D85D20F8E390100004D89D349C1EB050F84E2000000F3440F6F0666450FEFC966450FEFD266450F61C866450F69D0450F1019450F106110450F59CB450F59D4410F58C1410F58CAF3440F6F461066450FEFC966450FEFD266450F61C866450F69D0450F105920450F106130450F59CB450F59D4410F58D1410F58DAF3440F6F462066450FEFC966450FEFD266450F61C866450F69D0450F105940450F106150450F59CB450F59D4410F58E1410F58EAF3440F6F463066450FEFC966450FEFD266450F61C866450F69D0450F105960450F106170450F59CB450F59D4410F58F1410F58FA4883C6404981C18000000049FFCB0F851EFFFFFF0F58C40F58CD0F58D60F58DF0F58C20F58CB0F58C10F12C80F58C1660F70C855F30F58C14983E21F74200FB706C1E010660F6EC8F3410F5909F30F58C14883C6024983C10449FFCA75E0F30F11074883C70448FFC90F858FFEFFFF31C0C3" }
        if id == 15 { mut r = "4C8D0DA10100004885D20F8E950100004889D148C1E9020F84BE0000000F1006410F10090F5FC8410F1041100F5DC1410F1049200F59C8660F5BD10F5BCA410F1059300F59D90F5CC3410F1059400F59D90F5CC30F28E00F59E0410F1069500F59E8410F1059600F58EB0F59E8410F1059700F58EB0F59E8410F1099800000000F58EB0F59E8410F1099900000000F58EB0F59E8410F1099A00000000F58EB0F59EC0F58E8410F1099B00000000F58EB410F1099C0000000660FFED3660F72F2170F59EA0F28C50F11074883C6104883C71048FFC90F8542FFFFFF4883E2030F84C0000000F30F1006410F10090F5FC8410F1041100F5DC1410F1049200F59C8660F5BD10F5BCA410F1059300F59D90F5CC3410F1059400F59D90F5CC30F28E00F59E0410F1069500F59E8410F1059600F58EB0F59E8410F1059700F58EB0F59E8410F1099800000000F58EB0F59E8410F1099900000000F58EB0F59E8410F1099A00000000F58EB0F59EC0F58E8410F1099B00000000F58EB410F1099C0000000660FFED3660F72F2170F59EA0F28C5F30F11074883C6044883C70448FFCA0F8540FFFFFF31C0C30000AEC20000AEC20000AEC20000AEC20000B0420000B0420000B0420000B0423BAAB83F3BAAB83F3BAAB83F3BAAB83F0080313F0080313F0080313F0080313F83805EB983805EB983805EB983805EB967695039676950396769503967695039CE43B73ACE43B73ACE43B73ACE43B73A0889083C0889083C0889083C0889083CC1A92A3DC1A92A3DC1A92A3DC1A92A3DAAAA2A3EAAAA2A3EAAAA2A3EAAAA2A3E0000003F0000003F0000003F0000003F0000803F0000803F0000803F0000803F7F0000007F0000007F0000007F000000EAF0BABBEAF0BABBEAF0BABBEAF0BABB4E13A93C4E13A93C4E13A93C4E13A93C2D1E5CBD2D1E5CBD2D1E5CBD2D1E5CBD9383083E9383083E9383083E9383083E99AAAABE99AAAABE99AAAABE99AAAABE0000203F0000203F0000203F0000203F0000204100002041000020410000204100000040000000400000004000000040FFFFFF7FFFFFFF7FFFFFFF7FFFFFFF7F1327373D1327373D1327373D1327373D2A424C3F2A424C3F2A424C3F2A424C3F0000003F0000003F0000003F0000003F" }
        if id == 16 { mut r = "4C8D0D110300004885D20F8E050300004889D148C1E9020F84760100000F10060F28F0410F10B9500100000F54F80F28C80F59C8450F1081D0000000440F59C1410F1091E0000000440F58C2440F59C1410F1091F0000000440F58C2440F59C1410F109100010000440F58C2440F59C1410F109110010000440F58C2440F59C1440F59C0440F58C0450F108930010000440F5DCF450F58C9410F104920410F59C9660F5BD10F5BCA410F1059300F59D9440F5CCB410F1059400F59D9440F5CCB410F28E1410F59E1410F106950410F59E9410F1059600F58EB410F59E9410F1059700F58EB410F59E9410F1099800000000F58EB410F59E9410F1099900000000F58EB410F59E9410F1099A00000000F58EB0F59EC410F58E9410F1099B00000000F58EB410F1099C0000000660FFED3660F72F2170F59EA440F28CD410F1089B0000000440F58C9410F109140010000410F5ED10F5CCA410F1099500100000F55DE0F56CB410F10A1200100000FC2FC01440F54C70F55F9410F56F80F28C70F11074883C6104883C71048FFC90F858AFEFFFF4883E2030F8478010000F30F10060F28F0410F10B9500100000F54F80F28C80F59C8450F1081D0000000440F59C1410F1091E0000000440F58C2440F59C1410F1091F0000000440F58C2440F59C1410F109100010000440F58C2440F59C1410F109110010000440F58C2440F59C1440F59C0440F58C0450F108930010000440F5DCF450F58C9410F104920410F59C9660F5BD10F5BCA410F1059300F59D9440F5CCB410F1059400F59D9440F5CCB410F28E1410F59E1410F106950410F59E9410F1059600F58EB410F59E9410F1059700F58EB410F59E9410F1099800000000F58EB410F59E9410F1099900000000F58EB410F59E9410F1099A00000000F58EB0F59EC410F58E9410F1099B00000000F58EB410F1099C0000000660FFED3660F72F2170F59EA440F28CD410F1089B0000000440F58C9410F109140010000410F5ED10F5CCA410F1099500100000F55DE0F56CB410F10A1200100000FC2FC01440F54C70F55F9410F56F80F28C7F30F11074883C6044883C70448FFCA0F8588FEFFFF31C0C30000AEC20000AEC20000AEC20000AEC20000B0420000B0420000B0420000B0423BAAB83F3BAAB83F3BAAB83F3BAAB83F0080313F0080313F0080313F0080313F83805EB983805EB983805EB983805EB967695039676950396769503967695039CE43B73ACE43B73ACE43B73ACE43B73A0889083C0889083C0889083C0889083CC1A92A3DC1A92A3DC1A92A3DC1A92A3DAAAA2A3EAAAA2A3EAAAA2A3EAAAA2A3E0000003F0000003F0000003F0000003F0000803F0000803F0000803F0000803F7F0000007F0000007F0000007F000000EAF0BABBEAF0BABBEAF0BABBEAF0BABB4E13A93C4E13A93C4E13A93C4E13A93C2D1E5CBD2D1E5CBD2D1E5CBD2D1E5CBD9383083E9383083E9383083E9383083E99AAAABE99AAAABE99AAAABE99AAAABE0000203F0000203F0000203F0000203F0000204100002041000020410000204100000040000000400000004000000040FFFFFF7FFFFFFF7FFFFFFF7FFFFFFF7F1327373D1327373D1327373D1327373D2A424C3F2A424C3F2A424C3F2A424C3F0000003F0000003F0000003F0000003F" }
        if id == 17 { mut r = "4C8D0D970300004885D20F8E8B0300004889D148C1E9020F84B90100000F1006440F28D00F28C80F59C80F59C8410F1091600100000F59CA0F58C8410F1091700100000F59CA0F28C10F28F0410F10B9500100000F54F80F28C80F59C8450F1081D0000000440F59C1410F1091E0000000440F58C2440F59C1410F1091F0000000440F58C2440F59C1410F109100010000440F58C2440F59C1410F109110010000440F58C2440F59C1440F59C0440F58C0450F108930010000440F5DCF450F58C9410F104920410F59C9660F5BD10F5BCA410F1059300F59D9440F5CCB410F1059400F59D9440F5CCB410F28E1410F59E1410F106950410F59E9410F1059600F58EB410F59E9410F1059700F58EB410F59E9410F1099800000000F58EB410F59E9410F1099900000000F58EB410F59E9410F1099A00000000F58EB0F59EC410F58E9410F1099B00000000F58EB410F1099C0000000660FFED3660F72F2170F59EA440F28CD410F1089B0000000440F58C9410F109140010000410F5ED10F5CCA410F1099500100000F55DE0F56CB410F10A1200100000FC2FC01440F54C70F55F9410F56F80F28C7410F1089B00000000F58C1410F109180010000410F59D20F59C20F11074883C6104883C71048FFC90F8547FEFFFF4883E2030F84BB010000F30F1006440F28D00F28C80F59C80F59C8410F1091600100000F59CA0F58C8410F1091700100000F59CA0F28C10F28F0410F10B9500100000F54F80F28C80F59C8450F1081D0000000440F59C1410F1091E0000000440F58C2440F59C1410F1091F0000000440F58C2440F59C1410F109100010000440F58C2440F59C1410F109110010000440F58C2440F59C1440F59C0440F58C0450F108930010000440F5DCF450F58C9410F104920410F59C9660F5BD10F5BCA410F1059300F59D9440F5CCB410F1059400F59D9440F5CCB410F28E1410F59E1410F106950410F59E9410F1059600F58EB410F59E9410F1059700F58EB410F59E9410F1099800000000F58EB410F59E9410F1099900000000F58EB410F59E9410F1099A00000000F58EB0F59EC410F58E9410F1099B00000000F58EB410F1099C0000000660FFED3660F72F2170F59EA440F28CD410F1089B0000000440F58C9410F109140010000410F5ED10F5CCA410F1099500100000F55DE0F56CB410F10A1200100000FC2FC01440F54C70F55F9410F56F80F28C7410F1089B00000000F58C1410F109180010000410F59D20F59C2F30F11074883C6044883C70448FFCA0F8545FEFFFF31C0C30000AEC20000AEC20000AEC20000AEC20000B0420000B0420000B0420000B0423BAAB83F3BAAB83F3BAAB83F3BAAB83F0080313F0080313F0080313F0080313F83805EB983805EB983805EB983805EB967695039676950396769503967695039CE43B73ACE43B73ACE43B73ACE43B73A0889083C0889083C0889083C0889083CC1A92A3DC1A92A3DC1A92A3DC1A92A3DAAAA2A3EAAAA2A3EAAAA2A3EAAAA2A3E0000003F0000003F0000003F0000003F0000803F0000803F0000803F0000803F7F0000007F0000007F0000007F000000EAF0BABBEAF0BABBEAF0BABBEAF0BABB4E13A93C4E13A93C4E13A93C4E13A93C2D1E5CBD2D1E5CBD2D1E5CBD2D1E5CBD9383083E9383083E9383083E9383083E99AAAABE99AAAABE99AAAABE99AAAABE0000203F0000203F0000203F0000203F0000204100002041000020410000204100000040000000400000004000000040FFFFFF7FFFFFFF7FFFFFFF7FFFFFFF7F1327373D1327373D1327373D1327373D2A424C3F2A424C3F2A424C3F2A424C3F0000003F0000003F0000003F0000003F" }
        if id == 18 { mut r = "4885D20F8E23020000488D421F48C1E805488D0487B90000FE4266440F6EF966450F76F666410F72D60166450F75ED66410F71D50966450FEFE466450FF9E54883FA200F8C630100000F10060F104E100F1056200F105E300F1066400F106E500F1076600F107E70450F57C0440F28C8450F54CE450F5FC1440F28C9450F54CE450F5FC1440F28CA450F54CE450F5FC1440F28CB450F54CE450F5FC1440F28CC450F54CE450F5FC1440F28CD450F54CE450F5FC1440F28CE450F54CE450F5FC1440F28CF450F54CE450F5FC1450F12C8450F5FC166450F70C855F3450F5FC1F3450F5EC7F3440F11074883C704450F57C9450F2EC10F8490000000450FC6C000410F5EC0660F5BC0410F5EC8660F5BC9410F5ED0660F5BD2410F5ED8660F5BDB410F5EE0660F5BE4410F5EE8660F5BED410F5EF0660F5BF6410F5EF8660F5BFF660F6BC1660F6BD3660F6BE5660F6BF766410FEAC566410FEEC466410FEAD566410FEED466410FEAE566410FEEE466410FEAF566410FEEF4660F63C2660F63E6F30F7F00F30F7F6010EB0D660FEFC0F30F7F00F30F7F40104883C0204881C6800000004883EA20E993FEFFFF4885D2747B4889F14989D0450F57C0F30F10014883C104410F54C6F3440F5FC049FFC875EAF3450F5EC7F3440F1107450F57C9450F2EC1743C4889F1F30F10014883C104F3410F5EC0F3440F2DC841BA7F0000004539D1450F4FCA41BA81FFFFFF4539D1450F4CCA44880848FFC048FFCA75C9EB0BC6000048FFC048FFCA75F531C0C3" }
        if id == 19 { mut r = "4885D20F8E76020000488D421F48C1E805488D0487B90000FE4266440F6EF966450F76F666410F72D60166450F75ED66410F71D50966450FEFE466450FF9E54883FA200F8CA0010000F3440F6F06660FEFC0660FEFC966410F61C066410F69C8F3440F6F4610660FEFD2660FEFDB66410F61D066410F69D8F3440F6F4620660FEFE4660FEFED66410F61E066410F69E8F3440F6F4630660FEFF6660FEFFF66410F61F066410F69F8450F57C0440F28C8450F54CE450F5FC1440F28C9450F54CE450F5FC1440F28CA450F54CE450F5FC1440F28CB450F54CE450F5FC1440F28CC450F54CE450F5FC1440F28CD450F54CE450F5FC1440F28CE450F54CE450F5FC1440F28CF450F54CE450F5FC1450F12C8450F5FC166450F70C855F3450F5FC1F3450F5EC7F3440F11074883C704450F57C9450F2EC10F8490000000450FC6C000410F5EC0660F5BC0410F5EC8660F5BC9410F5ED0660F5BD2410F5ED8660F5BDB410F5EE0660F5BE4410F5EE8660F5BED410F5EF0660F5BF6410F5EF8660F5BFF660F6BC1660F6BD3660F6BE5660F6BF766410FEAC566410FEEC466410FEAD566410FEED466410FEAE566410FEEE466410FEAF566410FEEF4660F63C2660F63E6F30F7F00F30F7F6010EB0D660FEFC0F30F7F00F30F7F40104883C0204883C6404883EA20E956FEFFFF4885D20F848D0000004889F14989D0450F57C0440FB71141C1E21066410F6EC24883C102410F54C6F3440F5FC049FFC875E1F3450F5EC7F3440F1107450F57C9450F2EC174454889F1440FB71141C1E21066410F6EC24883C102F3410F5EC0F3440F2DC841BA7F0000004539D1450F4FCA41BA81FFFFFF4539D1450F4CCA44880848FFC048FFCA75C0EB0BC6000048FFC048FFCA75F531C0C3" }
        if id == 20 { mut r = "4885C90F8ED60700004D85C07F034531C04D8D481F49C1E9054E8D0C8A498D401F48C1E805488D04864531DB0F57C00F57C94D89C249C1EA080F842E060000F3460F6F14D8F3470F6F1CD966450F6FE266450F60E466410F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5E566450FF5D366450FFEE2F3460F6F54D810F3470F6F5CD91066410F6FD2660F60D2660F71E20866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866410FF5D566450FF5D366410FFED266410FFED4F3460F6F54D820F3470F6F5CD92066450F6FE266450F60E466410F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5E566450FF5D366450FFEE2F3460F6F54D830F3470F6F5CD93066410F6FDA660F60DB660F71E30866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866410FF5DD66450FF5D366410FFEDA66410FFEDCF3460F6F54D840F3470F6F5CD94066450F6FE266450F60E466410F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5E566450FF5D366450FFEE2F3460F6F54D850F3470F6F5CD95066410F6FE2660F60E4660F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866410FF5E566450FF5D366410FFEE266410FFEE4F3460F6F54D860F3470F6F5CD96066450F6FE266450F60E466410F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5E566450FF5D366450FFEE2F3460F6F54D870F3470F6F5CD97066410F6FEA660F60ED660F71E50866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866410FF5ED66450FF5D366410FFEEA66410FFEECF3460F6F94D880000000F3470F6F9CD98000000066450F6FE266450F60E466410F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5E566450FF5D366450FFEE2F3460F6F94D890000000F3470F6F9CD99000000066410F6FF2660F60F6660F71E60866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866410FF5F566450FF5D366410FFEF266410FFEF4F3460F6F94D8A0000000F3470F6F9CD9A000000066450F6FE266450F60E466410F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5E566450FF5D366450FFEE2F3460F6F94D8B0000000F3470F6F9CD9B000000066410F6FFA660F60FF660F71E70866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866410FF5FD66450FF5D366410FFEFA66410FFEFCF3460F6F94D8C0000000F3470F6F9CD9C000000066450F6FE266450F60E466410F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5E566450FF5D366450FFEE2F3460F6F94D8D0000000F3470F6F9CD9D000000066450F6FC266450F60C066410F71E00866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5C566450FF5D366450FFEC266450FFEC4F3460F6F94D8E0000000F3470F6F9CD9E000000066450F6FE266450F60E466410F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5E566450FF5D366450FFEE2F3460F6F94D8F0000000F3470F6F9CD9F000000066450F6FCA66450F60C966410F71E10866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5CD66450FF5D366450FFECA66450FFECC66440F6FD266440F62D3660F6AD366440FFED266440F6FDC66440F62DD660F6AE566440FFEDC66410F6FD266410F6CD366450F6DD366410FFED266440F6FD666440F62D7660F6AF766440FFED666450F6FD866450F62D966450F6AC166450FFED866410F6FF266410F6CF366450F6DD366410FFEF20F5BD20F5BF6460F10141E460F101C1A450F59D3410F59D20F58C2460F10541E10460F105C1A10450F59D3410F59F20F58CE4983C32049FFCA0F85D2F9FFFF0F58C10F12C80F58C1660F70C855F30F58C14D89C249C1EA054983E2070F84DE000000F3460F6F14D8F3470F6F1CD966450F6FE266450F60E466410F71E40866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866450FF5E566450FF5D366450FFEE2F3460F6F54D810F3470F6F5CD91066410F6FD2660F60D2660F71E20866450F68D266410F71E20866450F6FEB66450F60ED66410F71E50866450F68DB66410F71E30866410FF5D566450FF5D366410FFED266410FFED4660F70DA4E660FFED3660F70DAB1660FFED30F5BD2F3460F10141EF3460F59141AF3410F59D2F30F58C24983C30449FFCA0F8522FFFFFF4D89C24983E21F7453F3460F10141EF3460F59141A4A8D04D84F8D1CD9664C0F6EF2664C0F6EF931F60FBE10410FBE0B0FAFD101D648FFC049FFC349FFCA75E9664C0F7EF2664C0F7EF9F30F2AD6F3410F59D2F30F58C24889C6EB044A8D3400F30F11074883C70448FFC90F853EF8FFFF31C0C3" }
    }
    if form == 2 {
        if id == 0 { mut r = "C5F857C0C5F057C9C5E857D2C5E057DB4885D20F8E980000004889D148C1E9057449C5FC1027C5DC5926C5FC58C4C5FC106720C5DC596620C5F458CCC5FC106740C5DC596640C5EC58D4C5FC106760C5DC596660C5E458DC4881C7800000004881C68000000048FFC975B7C5FC58C2C5F458CBC5FC58C1C4E37D19C101C5F858C1C5F012C8C5F858C1C5F970C855C5FA58C14883E21F7419C5FA100FC5F2590EC5FA58C14883C7044883C60448FFCA75E7C5FA5AC0C4E1F97EC0C5F877C3" }
        if id == 1 { mut r = "C5F857C0C5F057C9C5E857D2C5E057DB4885D20F8EB30000004889D148C1E905745EC4E27D3327C5DD72F410C5DC5926C5FC58C4C4E27D336710C5DD72F410C5DC596620C5F458CCC4E27D336720C5DD72F410C5DC596640C5EC58D4C4E27D336730C5DD72F410C5DC596660C5E458DC4883C7404881C68000000048FFC975A2C5FC58C2C5F458CBC5FC58C1C4E37D19C101C5F858C1C5F012C8C5F858C1C5F970C855C5FA58C14883E21F741F0FB707C1E010C5F96EC8C5F2590EC5FA58C14883C7024883C60448FFCA75E1C5FA5AC0C4E1F97EC0C5F877C3" }
        if id == 2 { mut r = "C5F857C0C5F057C9C5E857D2C5E057DB4885F67E624889F148C1E905741FC5FC5807C5F4584F20C5EC585740C5E4585F604881C78000000048FFC975E1C5FC58C2C5F458CBC5FC58C1C4E37D19C101C5F858C1C5F012C8C5F858C1C5F970C855C5FA58C14883E61F740DC5FA58074883C70448FFCE75F3C5FA5AC0C4E1F97EC0C5F877C3" }
        if id == 3 { mut r = "B8000080FFC5F96EC0C4E27D58C0C5FC28C8C5FC28D0C5FC28D84885F60F8E810000004889F148C1E9054989F84989F17433C4C17C1020C5DC5FC0C4C17C106020C5DC5FC9C4C17C106040C5DC5FD2C4C17C106060C5DC5FDB4981C08000000048FFC975CDC5EC5FC0C5E45FC9C5F45FC0C4E37D19C101C5F05FC0C5F012C8C5F05FC0C5F970C855C5F25FC04983E11F7412C4C17A1008C5F25FC04983C00449FFC975EEC5FA5AC0C4E1F97EC0C5F877C3" }
        if id == 4 { mut r = "B8000080FFC5F96EC0C4E27D58C0C5FC28C8C5FC28D0C5FC28D84885F60F8E810000004889F148C1E9054989F84989F17433C4C17C1020C5DC5FC0C4C17C106020C5DC5FC9C4C17C106040C5DC5FD2C4C17C106060C5DC5FDB4981C08000000048FFC975CDC5EC5FC0C5E45FC9C5F45FC0C4E37D19C101C5F05FC0C5F012C8C5F05FC0C5F970C855C5F25FC04983E11F7412C4C17A1008C5F25FC04983C00449FFC975EEC5F87731C04885F67E11C5F82E04877A02740F48FFC04839F07CEF48C7C0FFFFFFFFC3" }
        if id == 5 { mut r = "31C04885C97E3F4989C849C1E8037418C5FC100406C5FC580402C5FC1104074883C02049FFC875E84883E1077418C5FA100406C5FA580402C5FA1104074883C00448FFC975E8C5F87731C0C3" }
        if id == 6 { mut r = "31C04885C97E3F4989C849C1E8037418C5FC100406C5FC5C0402C5FC1104074883C02049FFC875E84883E1077418C5FA100406C5FA5C0402C5FA1104074883C00448FFC975E8C5F87731C0C3" }
        if id == 7 { mut r = "31C04885C97E3F4989C849C1E8037418C5FC100406C5FC590402C5FC1104074883C02049FFC875E84883E1077418C5FA100406C5FA590402C5FA1104074883C00448FFC975E8C5F87731C0C3" }
        if id == 8 { mut r = "C4E1F96ED2C5EB5AD2C4E27D18D231C04885C97E354989C849C1E8037413C5EC590406C5FC1104074883C02049FFC875ED4883E1077413C5EA590406C5FA1104074883C00448FFC975EDC5F87731C0C3" }
        if id == 9 { mut r = "C4E1F96ED6C5EB5AD2C4E27D18D231C04885C97E3F4989C849C1E8037418C5EC590402C5FC580407C5FC1104074883C02049FFC875E84883E1077418C5EA590402C5FA580407C5FA1104074883C00448FFC975E8C5F87731C0C3" }
        if id == 10 { mut r = "31C04885D27E394989D049C1E8037413C5FC510406C5FC1104074883C02049FFC875ED4883E2077417C5FA100406C5FA51C0C5FA1104074883C00448FFCA75E9C5F87731C0C3" }
        if id == 11 { mut r = "4885D27E3F4989D049C1E803741BC4E27D3306C5FD72F010C5FE7F074883C6104883C72049FFC875E54883E20774150FB706C1E01089074883C6024883C70448FFCA75EBC5F87731C0C3" }
        if id == 12 { mut r = "C4E1F96EC6C5FB5AC0C4E27D18C04885D27E294989D049C1E803740DC5FC11074883C72049FFC875F34883E207740DC5FA11074883C70448FFCA75F3C5F87731C0C3" }
        if id == 14 { mut r = "4885C90F8EE80000004989D14D89C2C5F857C0C5F057C9C5E857D2C5E057DB4D85D20F8EB80000004D89D349C1EB057462C4E27D3326C5DD72F410C4C15C5921C5FC58C4C4E27D336610C5DD72F410C4C15C596120C5F458CCC4E27D336620C5DD72F410C4C15C596140C5EC58D4C4E27D336630C5DD72F410C4C15C596160C5E458DC4883C6404981C18000000049FFCB759EC5FC58C2C5F458CBC5FC58C1C4E37D19C101C5F858C1C5F012C8C5F858C1C5F970C855C5FA58C14983E21F74200FB706C1E010C5F96EC8C4C1725909C5FA58C14883C6024983C10449FFCA75E0C5FA11074883C70448FFC90F8518FFFFFFC5F87731C0C3" }
        if id == 15 { mut r = "4C8D0DE20100004885D20F8ED30100004889D148C1E9030F84DE000000C5FC1006C4C27D1809C5F45FC8C4C27D185110C5EC5DC1C4C27D184920C5F459C8C5FD5BD1C5FC5BCAC4C27D185930C5E459D9C5FC5CC3C4C27D185940C5E459D9C5FC5CC3C5FC59E0C4C27D186950C5D459E8C4C27D185960C5D458EBC5D459E8C4C27D185970C5D458EBC5D459E8C4C27D189980000000C5D458EBC5D459E8C4C27D189990000000C5D458EBC5D459E8C4C27D1899A0000000C5D458EBC5D459ECC5D458E8C4C27D1899B0000000C5D458EBC4C27D1899C0000000C5EDFED3C5ED72F217C5D459C2C5FC11074883C6204883C72048FFC90F8522FFFFFF4883E2070F84DE000000C5FA1006C4C2791809C5F05FC8C4C279185110C5E85DC1C4C279184920C5F059C8C5F95BD1C5F85BCAC4C279185930C5E059D9C5F85CC3C4C279185940C5E059D9C5F85CC3C5F859E0C4C279186950C5D059E8C4C279185960C5D058EBC5D059E8C4C279185970C5D058EBC5D059E8C4C279189980000000C5D058EBC5D059E8C4C279189990000000C5D058EBC5D059E8C4C2791899A0000000C5D058EBC5D059ECC5D058E8C4C2791899B0000000C5D058EBC4C2791899C0000000C5E9FED3C5E972F217C5D059C2C5FA11074883C6044883C70448FFCA0F8522FFFFFFC5F87731C0C30000AEC20000AEC20000AEC20000AEC20000B0420000B0420000B0420000B0423BAAB83F3BAAB83F3BAAB83F3BAAB83F0080313F0080313F0080313F0080313F83805EB983805EB983805EB983805EB967695039676950396769503967695039CE43B73ACE43B73ACE43B73ACE43B73A0889083C0889083C0889083C0889083CC1A92A3DC1A92A3DC1A92A3DC1A92A3DAAAA2A3EAAAA2A3EAAAA2A3EAAAA2A3E0000003F0000003F0000003F0000003F0000803F0000803F0000803F0000803F7F0000007F0000007F0000007F000000EAF0BABBEAF0BABBEAF0BABBEAF0BABB4E13A93C4E13A93C4E13A93C4E13A93C2D1E5CBD2D1E5CBD2D1E5CBD2D1E5CBD9383083E9383083E9383083E9383083E99AAAABE99AAAABE99AAAABE99AAAABE0000203F0000203F0000203F0000203F0000204100002041000020410000204100000040000000400000004000000040FFFFFF7FFFFFFF7FFFFFFF7FFFFFFF7F1327373D1327373D1327373D1327373D2A424C3F2A424C3F2A424C3F2A424C3F0000003F0000003F0000003F0000003F" }
        if id == 16 { mut r = "4C8D0D540300004885D20F8E450300004889D148C1E9030F8497010000C5FC1006C5FC28F0C4C27D18B950010000C5C454F8C5FC59C8C4427D1881D0000000C53C59C1C4C27D1891E0000000C53C58C2C53C59C1C4C27D1891F0000000C53C58C2C53C59C1C4C27D189100010000C53C58C2C53C59C1C4C27D189110010000C53C58C2C53C59C1C53C59C0C53C58C0C4427D188930010000C5345DCFC4413458C9C4C27D184920C4C17459C9C5FD5BD1C5FC5BCAC4C27D185930C5E459D9C5345CCBC4C27D185940C5E459D9C5345CCBC4C13459E1C4C27D186950C4C15459E9C4C27D185960C5D458EBC4C15459E9C4C27D185970C5D458EBC4C15459E9C4C27D189980000000C5D458EBC4C15459E9C4C27D189990000000C5D458EBC4C15459E9C4C27D1899A0000000C5D458EBC5D459ECC4C15458E9C4C27D1899B0000000C5D458EBC4C27D1899C0000000C5EDFED3C5ED72F217C55459CAC4C27D1889B0000000C53458C9C4C27D189140010000C4C16C5ED1C5F45CCAC4C27D189950010000C5E455DEC5F456CBC4C27D18A120010000C5C4C2FC01C4C3754AC070C5FC11074883C6204883C72048FFC90F8569FEFFFF4883E2070F8497010000C5FA1006C5F828F0C4C27918B950010000C5C054F8C5F859C8C442791881D0000000C53859C1C4C2791891E0000000C53858C2C53859C1C4C2791891F0000000C53858C2C53859C1C4C279189100010000C53858C2C53859C1C4C279189110010000C53858C2C53859C1C53859C0C53858C0C44279188930010000C5305DCFC4413058C9C4C279184920C4C17059C9C5F95BD1C5F85BCAC4C279185930C5E059D9C5305CCBC4C279185940C5E059D9C5305CCBC4C13059E1C4C279186950C4C15059E9C4C279185960C5D058EBC4C15059E9C4C279185970C5D058EBC4C15059E9C4C279189980000000C5D058EBC4C15059E9C4C279189990000000C5D058EBC4C15059E9C4C2791899A0000000C5D058EBC5D059ECC4C15058E9C4C2791899B0000000C5D058EBC4C2791899C0000000C5E9FED3C5E972F217C55059CAC4C2791889B0000000C53058C9C4C279189140010000C4C1685ED1C5F05CCAC4C279189950010000C5E055DEC5F056CBC4C27918A120010000C5C0C2FC01C4C3714AC070C5FA11074883C6044883C70448FFCA0F8569FEFFFFC5F87731C0C30000AEC20000AEC20000AEC20000AEC20000B0420000B0420000B0420000B0423BAAB83F3BAAB83F3BAAB83F3BAAB83F0080313F0080313F0080313F0080313F83805EB983805EB983805EB983805EB967695039676950396769503967695039CE43B73ACE43B73ACE43B73ACE43B73A0889083C0889083C0889083C0889083CC1A92A3DC1A92A3DC1A92A3DC1A92A3DAAAA2A3EAAAA2A3EAAAA2A3EAAAA2A3E0000003F0000003F0000003F0000003F0000803F0000803F0000803F0000803F7F0000007F0000007F0000007F000000EAF0BABBEAF0BABBEAF0BABBEAF0BABB4E13A93C4E13A93C4E13A93C4E13A93C2D1E5CBD2D1E5CBD2D1E5CBD2D1E5CBD9383083E9383083E9383083E9383083E99AAAABE99AAAABE99AAAABE99AAAABE0000203F0000203F0000203F0000203F0000204100002041000020410000204100000040000000400000004000000040FFFFFF7FFFFFFF7FFFFFFF7FFFFFFF7F1327373D1327373D1327373D1327373D2A424C3F2A424C3F2A424C3F2A424C3F0000003F0000003F0000003F0000003F" }
        if id == 17 { mut r = "4C8D0DE60300004885D20F8ED70300004889D148C1E9030F84E0010000C5FC1006C57C28D0C5FC59C8C5F459C8C4C27D189160010000C5F459CAC5F458C8C4C27D189170010000C5F459C2C5FC28F0C4C27D18B950010000C5C454F8C5FC59C8C4427D1881D0000000C53C59C1C4C27D1891E0000000C53C58C2C53C59C1C4C27D1891F0000000C53C58C2C53C59C1C4C27D189100010000C53C58C2C53C59C1C4C27D189110010000C53C58C2C53C59C1C53C59C0C53C58C0C4427D188930010000C5345DCFC4413458C9C4C27D184920C4C17459C9C5FD5BD1C5FC5BCAC4C27D185930C5E459D9C5345CCBC4C27D185940C5E459D9C5345CCBC4C13459E1C4C27D186950C4C15459E9C4C27D185960C5D458EBC4C15459E9C4C27D185970C5D458EBC4C15459E9C4C27D189980000000C5D458EBC4C15459E9C4C27D189990000000C5D458EBC4C15459E9C4C27D1899A0000000C5D458EBC5D459ECC4C15458E9C4C27D1899B0000000C5D458EBC4C27D1899C0000000C5EDFED3C5ED72F217C55459CAC4C27D1889B0000000C53458C9C4C27D189140010000C4C16C5ED1C5F45CCAC4C27D189950010000C5E455DEC5F456CBC4C27D18A120010000C5C4C2FC01C4C3754AC070C4C27D1889B0000000C5FC58C1C4C27D189180010000C4C16C59D2C5FC59C2C5FC11074883C6204883C72048FFC90F8520FEFFFF4883E2070F84E0010000C5FA1006C57828D0C5F859C8C5F059C8C4C279189160010000C5F059CAC5F058C8C4C279189170010000C5F059C2C5F828F0C4C27918B950010000C5C054F8C5F859C8C442791881D0000000C53859C1C4C2791891E0000000C53858C2C53859C1C4C2791891F0000000C53858C2C53859C1C4C279189100010000C53858C2C53859C1C4C279189110010000C53858C2C53859C1C53859C0C53858C0C44279188930010000C5305DCFC4413058C9C4C279184920C4C17059C9C5F95BD1C5F85BCAC4C279185930C5E059D9C5305CCBC4C279185940C5E059D9C5305CCBC4C13059E1C4C279186950C4C15059E9C4C279185960C5D058EBC4C15059E9C4C279185970C5D058EBC4C15059E9C4C279189980000000C5D058EBC4C15059E9C4C279189990000000C5D058EBC4C15059E9C4C2791899A0000000C5D058EBC5D059ECC4C15058E9C4C2791899B0000000C5D058EBC4C2791899C0000000C5E9FED3C5E972F217C55059CAC4C2791889B0000000C53058C9C4C279189140010000C4C1685ED1C5F05CCAC4C279189950010000C5E055DEC5F056CBC4C27918A120010000C5C0C2FC01C4C3714AC070C4C2791889B0000000C5F858C1C4C279189180010000C4C16859D2C5F859C2C5FA11074883C6044883C70448FFCA0F8520FEFFFFC5F87731C0C30000AEC20000AEC20000AEC20000AEC20000B0420000B0420000B0420000B0423BAAB83F3BAAB83F3BAAB83F3BAAB83F0080313F0080313F0080313F0080313F83805EB983805EB983805EB983805EB967695039676950396769503967695039CE43B73ACE43B73ACE43B73ACE43B73A0889083C0889083C0889083C0889083CC1A92A3DC1A92A3DC1A92A3DC1A92A3DAAAA2A3EAAAA2A3EAAAA2A3EAAAA2A3E0000003F0000003F0000003F0000003F0000803F0000803F0000803F0000803F7F0000007F0000007F0000007F000000EAF0BABBEAF0BABBEAF0BABBEAF0BABB4E13A93C4E13A93C4E13A93C4E13A93C2D1E5CBD2D1E5CBD2D1E5CBD2D1E5CBD9383083E9383083E9383083E9383083E99AAAABE99AAAABE99AAAABE99AAAABE0000203F0000203F0000203F0000203F0000204100002041000020410000204100000040000000400000004000000040FFFFFF7FFFFFFF7FFFFFFF7FFFFFFF7F1327373D1327373D1327373D1327373D2A424C3F2A424C3F2A424C3F2A424C3F0000003F0000003F0000003F0000003F" }
        if id == 18 { mut r = "4885D20F8E23020000488D421F48C1E805488D0487B90000FE4266440F6EF966450F76F666410F72D60166450F75ED66410F71D50966450FEFE466450FF9E54883FA200F8C630100000F10060F104E100F1056200F105E300F1066400F106E500F1076600F107E70450F57C0440F28C8450F54CE450F5FC1440F28C9450F54CE450F5FC1440F28CA450F54CE450F5FC1440F28CB450F54CE450F5FC1440F28CC450F54CE450F5FC1440F28CD450F54CE450F5FC1440F28CE450F54CE450F5FC1440F28CF450F54CE450F5FC1450F12C8450F5FC166450F70C855F3450F5FC1F3450F5EC7F3440F11074883C704450F57C9450F2EC10F8490000000450FC6C000410F5EC0660F5BC0410F5EC8660F5BC9410F5ED0660F5BD2410F5ED8660F5BDB410F5EE0660F5BE4410F5EE8660F5BED410F5EF0660F5BF6410F5EF8660F5BFF660F6BC1660F6BD3660F6BE5660F6BF766410FEAC566410FEEC466410FEAD566410FEED466410FEAE566410FEEE466410FEAF566410FEEF4660F63C2660F63E6F30F7F00F30F7F6010EB0D660FEFC0F30F7F00F30F7F40104883C0204881C6800000004883EA20E993FEFFFF4885D2747B4889F14989D0450F57C0F30F10014883C104410F54C6F3440F5FC049FFC875EAF3450F5EC7F3440F1107450F57C9450F2EC1743C4889F1F30F10014883C104F3410F5EC0F3440F2DC841BA7F0000004539D1450F4FCA41BA81FFFFFF4539D1450F4CCA44880848FFC048FFCA75C9EB0BC6000048FFC048FFCA75F531C0C3" }
        if id == 19 { mut r = "4885D20F8E76020000488D421F48C1E805488D0487B90000FE4266440F6EF966450F76F666410F72D60166450F75ED66410F71D50966450FEFE466450FF9E54883FA200F8CA0010000F3440F6F06660FEFC0660FEFC966410F61C066410F69C8F3440F6F4610660FEFD2660FEFDB66410F61D066410F69D8F3440F6F4620660FEFE4660FEFED66410F61E066410F69E8F3440F6F4630660FEFF6660FEFFF66410F61F066410F69F8450F57C0440F28C8450F54CE450F5FC1440F28C9450F54CE450F5FC1440F28CA450F54CE450F5FC1440F28CB450F54CE450F5FC1440F28CC450F54CE450F5FC1440F28CD450F54CE450F5FC1440F28CE450F54CE450F5FC1440F28CF450F54CE450F5FC1450F12C8450F5FC166450F70C855F3450F5FC1F3450F5EC7F3440F11074883C704450F57C9450F2EC10F8490000000450FC6C000410F5EC0660F5BC0410F5EC8660F5BC9410F5ED0660F5BD2410F5ED8660F5BDB410F5EE0660F5BE4410F5EE8660F5BED410F5EF0660F5BF6410F5EF8660F5BFF660F6BC1660F6BD3660F6BE5660F6BF766410FEAC566410FEEC466410FEAD566410FEED466410FEAE566410FEEE466410FEAF566410FEEF4660F63C2660F63E6F30F7F00F30F7F6010EB0D660FEFC0F30F7F00F30F7F40104883C0204883C6404883EA20E956FEFFFF4885D20F848D0000004889F14989D0450F57C0440FB71141C1E21066410F6EC24883C102410F54C6F3440F5FC049FFC875E1F3450F5EC7F3440F1107450F57C9450F2EC174454889F1440FB71141C1E21066410F6EC24883C102F3410F5EC0F3440F2DC841BA7F0000004539D1450F4FCA41BA81FFFFFF4539D1450F4CCA44880848FFC048FFCA75C0EB0BC6000048FFC048FFCA75F531C0C3" }
        if id == 20 { mut r = "4885C90F8E0C0300004D85C07F034531C04D8D481F49C1E9054E8D0C8A498D401F48C1E805488D04864531DBC5FC57C04D89C249C1EA080F84D9010000C4227D200CD8C4027D2014D9C44135F5CAC4227D2054D810C4027D205CD910C4412DF5D3C4C135FECAC4227D204CD820C4027D2054D920C44135F5CAC4227D2054D830C4027D205CD930C4412DF5D3C4C135FED2C4227D204CD840C4027D2054D940C44135F5CAC4227D2054D850C4027D205CD950C4412DF5D3C4C135FEDAC4227D204CD860C4027D2054D960C44135F5CAC4227D2054D870C4027D205CD970C4412DF5D3C4C135FEE2C4227D208CD880000000C4027D2094D980000000C44135F5CAC4227D2094D890000000C4027D209CD990000000C4412DF5D3C4C135FEEAC4227D208CD8A0000000C4027D2094D9A0000000C44135F5CAC4227D2094D8B0000000C4027D209CD9B0000000C4412DF5D3C4C135FEF2C4227D208CD8C0000000C4027D2094D9C0000000C44135F5CAC4227D2094D8D0000000C4027D209CD9D0000000C4412DF5D3C4C135FEFAC4227D208CD8E0000000C4027D2094D9E0000000C44135F5CAC4227D2094D8F0000000C4027D209CD9F0000000C4412DF5D3C44135FEC2C4E27502CAC4E26502DCC4E27502CBC4E25502EEC4C24502F8C4E25502EFC4E37546D520C4E37546DD31C5EDFED3C5FC5BD2C4A17C101C1EC4A164591C1AC5EC59D3C5FC58C24983C32049FFCA0F8527FEFFFFC4E37D19C101C5F858C1C5F012C8C5F858C1C5F970C855C5FA58C14D89C249C1EA054983E2077466C4227D200CD8C4027D2014D9C44135F5CAC4227D2054D810C4027D205CD910C4412DF5D3C4C135FECAC4E37D39CA01C5F1FECAC5F970D14EC5F1FECAC5F970D1B1C5F1FECAC5F85BC9C4A17A10141EC4A16A59141AC5F259CAC5FA58C14983C30449FFCA759A4D89C24983E21F7453C4217A10141EC4212A59141A4A8D04D84F8D1CD9C461F96EF2C461F96EF931F60FBE10410FBE0B0FAFD101D648FFC049FFC349FFCA75E9C461F97EF2C461F97EF9C5EA2AD6C4C16A59D2C5FA58C24889C6EB044A8D3400C5FA11074883C70448FFC90F8508FDFFFFC5F87731C0C3" }
    }
}
// <<< kernel code

// The builtins from 100 on, aarch64.  Returns 1 when g_a is one of them,
// after writing its code.
fn a64_vk_builtin() (r: i64)
{
    let done: i64 = 0
    let id: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let target: i64 = 0
    mut done = 0
    if g_a == BI_FSQRT {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; fmov d0, x0 ; fsqrt d0, d0 ; fmov x0, d0 ;
        // str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0x9E670000)
        mut r = a64(0x1E61C000)
        mut r = a64(0x9E660000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    mut id = vk_id(g_a)
    if id >= 0 {
        mut n = vk_args(g_a)
        if g_b != n {
            mut r = fail_count(n)
        }
        if g_a == BI_VEC_SUMSQ_F32 {
            // the sum of squares is the dot product of a with itself:
            // ldr x2, [sp] ; ldr x0, [sp, #16] ; mov x1, x0
            mut r = a64(0xF94003E2)
            mut r = a64(0xF9400BE0)
            mut r = a64(0xAA0003E1)
        } else {
            // argument i lies at sp + 16 * (n - 1 - i): ldr x<i>, [sp, #...]
            mut i = 0
            while i < n {
                mut r = a64(0xF94003E0 | (((n - 1 - i) * 2) << 10) | i)
                mut i = i + 1
            }
        }
        // bl routine ; add sp, sp, #(16 * (n - 1)) ; str x0, [sp]
        mut target = vk_need(id)
        mut r = a64_branch(0x94000000, target)
        mut r = a64(0x910003FF | (((n - 1) * 16) << 10))
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    mut r = done
}

// The builtins from 100 on, x86-64 (see a64_vk_builtin).
fn x64_vk_builtin() (r: i64)
{
    let done: i64 = 0
    let id: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let target: i64 = 0
    mut done = 0
    if g_a == BI_FSQRT {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; movq xmm0, rax ; sqrtsd xmm0, xmm0 ;
        // movq rax, xmm0 ; mov [rsp], rax
        mut r = xb(4, 0x488B0424)
        mut r = xb(5, 0x66480F6EC0)
        mut r = xb(4, 0xF20F51C0)
        mut r = xb(5, 0x66480F7EC0)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    mut id = vk_id(g_a)
    if id >= 0 {
        mut n = vk_args(g_a)
        if g_b != n {
            mut r = fail_count(n)
        }
        if g_a == BI_VEC_SUMSQ_F32 {
            // the sum of squares is the dot product of a with itself:
            // mov rdx, [rsp] ; mov rdi, [rsp + 8] ; mov rsi, rdi
            mut r = xb(4, 0x488B1424)
            mut r = xb(5, 0x488B7C2408)
            mut r = xb(3, 0x4889FE)
        } else {
            // argument i lies at rsp + 8 * (n - 1 - i):
            // mov rdi (then rsi, rdx, rcx, r8), [rsp + ...]
            mut i = 0
            while i < n {
                if i == 0 { mut r = xb(4, 0x488B7C24) }
                if i == 1 { mut r = xb(4, 0x488B7424) }
                if i == 2 { mut r = xb(4, 0x488B5424) }
                if i == 3 { mut r = xb(4, 0x488B4C24) }
                if i == 4 { mut r = xb(4, 0x4C8B4424) }
                mut r = code8((n - 1 - i) * 8)
                mut i = i + 1
            }
        }
        // call routine ; add rsp, 8 * (n - 1) ; mov [rsp], rax
        mut target = vk_need(id)
        mut r = code8(0xE8)
        mut r = x64_rel32(target)
        mut r = xb(3, 0x4883C4)
        mut r = code8((n - 1) * 8)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    mut r = done
}

// Kernel routine id for x86-64: one body, or both with the code that
// picks one in front.
fn x64_vk_routine(id: i64) (r: i64)
{
    let word: i64 = 0
    let sse: string = 0
    if g_simd == 1 {
        mut r = vk_put(vk_text(1, id))
    }
    if g_simd == 2 {
        mut r = vk_put(vk_text(2, id))
    }
    if g_simd == 0 {
        mut word = vk_word_off()
        mut sse = vk_text(1, id)
        // start: mov eax, [rbx + word] ; cmp eax, 2 ; je avx2
        mut r = xb(2, 0x8B83)
        mut r = code32(word)
        mut r = xb(3, 0x83F802)
        mut r = xb(2, 0x0F84)
        mut r = code32(18 + str_len(sse) / 2)
        // cmp eax, 1 ; je sse2 ; call check ; mov [rbx + word], eax ;
        // jmp start
        mut r = xb(3, 0x83F801)
        mut r = xb(2, 0x740D)
        mut r = code8(0xE8)
        mut r = x64_rel32(g_vk_cpu_off)
        mut r = xb(2, 0x8983)
        mut r = code32(word)
        mut r = xb(2, 0xEBDF)
        // sse2: the SSE2 body ; avx2: the AVX2 body
        mut r = vk_put(sse)
        mut r = vk_put(vk_text(2, id))
    }
    mut r = 0
}

// The kernel routines in use, written at the end of the code.
fn vk_routines() (r: i64)
{
    let id: i64 = 0
    let named: i64 = 0
    mut named = 0
    if g_vk_word == 1 {
        mut g_vk_cpu_off = g_code_pos
        mut r = lt_pseudo("rt.vector", 1)
        mut named = 1
        mut r = vk_put(vk_text(1, 13))
    }
    mut id = 0
    while id < 21 {
        if __mem_load(g_vk_use + id * 8) == 1 {
            if named == 0 {
                mut r = lt_pseudo("rt.vector", 1)
                mut named = 1
            }
            __mem_store(g_vk_off + id * 8, g_code_pos)
            if g_isa == ISA_AARCH64 {
                mut r = vk_put(vk_text(0, id))
            } else {
                mut r = x64_vk_routine(id)
            }
        }
        mut id = id + 1
    }
    mut r = 0
}

// === Kernel functions ===
//
// A function written with .kernel in place of .func is a kernel
// function: a leaf (it calls no function and no builtin but the float
// arithmetic and bounds_fail, and makes no system call) whose code keeps
// its values in registers instead of on the machine stack, and which may
// use vectors.  dfvm/ASSEMBLY.md, "Kernel functions", describes it.
// It is called like any function: its arguments on the machine stack,
// its result in x0 (rax), or x0 and x1 (rax and rdx) for ret2.
//
// This code writer gives every value a register:
//   - the operand stack of whole numbers (a float is the 64 bits of a
//     double there, as everywhere): depth k is a register T(k), x0 to x5
//     on aarch64.  The depth at every instruction is known while the
//     code is read; at a label it is the depth of the branches to it
//     (kern_label).
//   - the operand stack of vectors: depth k is a pair of registers,
//     v(2k) and v(2k + 1) on aarch64 (a vector of 256 bits is two of 128
//     bits there), for k up to 2.
//   - the locals: a scalar local gets one of x9 to x15 and x21 to x28, a
//     vector local a pair of v6 to v27, those used most first
//     (kern_weigh); the locals after those live in the frame, 32 bytes
//     each at sp + 128 + 32 * slot.
// The stacks hold 6 whole numbers and 3 vectors on every processor, so
// that a kernel that one processor takes every other takes too.
// x8, x16, x17 and v28 to v31 are scratch.  A kernel keeps x19 (the
// data, which push_str needs), x20 and x29 as every function does, and
// it saves x21 to x28 and d8 to d15 at sp, below its frame.  The scalar locals start
// at 0, as the slots of a function do.
//
// The vector types (vec_type_word) are 1 f32x8 (8 floats of 4 bytes),
// 2 i32x8, 3 i16x16 and 4 i8x32: 32 bytes each.  The vector instructions
// are those of vec_mnemonic; dfvm/ASSEMBLY.md gives what each one does.

// The vector type named by the last word (see above), 0 for any other.
fn vec_type_word() (r: i64)
{
    mut r = 0
    if word_is("f32x8") == 1 { mut r = 1 }
    if word_is("i32x8") == 1 { mut r = 2 }
    if word_is("i16x16") == 1 { mut r = 3 }
    if word_is("i8x32") == 1 { mut r = 4 }
}

// The opcode of the vector instruction named by the last word, or -1.
fn vec_mnemonic() (r: i64)
{
    mut r = 0 - 1
    if word_is("f32x8.splat") == 1 { mut r = INS_F32X8_SPLAT }
    if word_is("f32x8.load") == 1 { mut r = INS_F32X8_LOAD }
    if word_is("f32x8.load_bf16") == 1 { mut r = INS_F32X8_LOAD_BF16 }
    if word_is("f32x8.store") == 1 { mut r = INS_F32X8_STORE }
    if word_is("f32x8.add") == 1 { mut r = INS_F32X8_ADD }
    if word_is("f32x8.sub") == 1 { mut r = INS_F32X8_SUB }
    if word_is("f32x8.mul") == 1 { mut r = INS_F32X8_MUL }
    if word_is("f32x8.div") == 1 { mut r = INS_F32X8_DIV }
    if word_is("f32x8.min") == 1 { mut r = INS_F32X8_MIN }
    if word_is("f32x8.max") == 1 { mut r = INS_F32X8_MAX }
    if word_is("f32x8.sqrt") == 1 { mut r = INS_F32X8_SQRT }
    if word_is("f32x8.sum") == 1 { mut r = INS_F32X8_SUM }
    if word_is("f32x8.hmax") == 1 { mut r = INS_F32X8_HMAX }
    if word_is("i8x32.load") == 1 { mut r = INS_I8X32_LOAD }
    if word_is("i8x32.dot4") == 1 { mut r = INS_I8X32_DOT4 }
    if word_is("i32x8.hadd") == 1 { mut r = INS_I32X8_HADD }
    if word_is("i32x8.add") == 1 { mut r = INS_I32X8_ADD }
    if word_is("i32x8.sub") == 1 { mut r = INS_I32X8_SUB }
    if word_is("i32x8.splat") == 1 { mut r = INS_I32X8_SPLAT }
    if word_is("i32x8.sum") == 1 { mut r = INS_I32X8_SUM }
    if word_is("i32x8.to_f32") == 1 { mut r = INS_I32X8_TO_F32 }
    if word_is("f32x8.to_i32") == 1 { mut r = INS_F32X8_TO_I32 }
    if word_is("i32x8.load") == 1 { mut r = INS_F32X8_LOAD }
    if word_is("i32x8.store") == 1 { mut r = INS_F32X8_STORE }
    if word_is("i32x8.xor") == 1 { mut r = INS_I32X8_XOR }
    if word_is("i32x8.rotl") == 1 { mut r = INS_I32X8_ROTL }
}

// 1 for the vector instructions that read or write memory: an offset may
// follow them.
fn vec_mem_op(op: i64) (r: i64)
{
    mut r = 0
    if op >= INS_F32X8_LOAD {
        if op <= INS_F32X8_STORE { mut r = 1 }
    }
    if op == INS_I8X32_LOAD { mut r = 1 }
}

// The start of a kernel function: the code writer starts with empty
// stacks and no locals.
fn kern_begin() (r: i64)
{
    mut g_kern = 1
    mut g_kd = 0
    mut g_kvd = 0
    mut g_kns = 0
    mut g_knv = 0
    mut g_kl_n = 0
    mut g_kprev = 0
    mut r = ks_forget()
    mut r = kern_weigh()
    if g_fmt >= 2 {
        if g_isa == ISA_AARCH64 {
            mut r = a64_k_begin()
        } else {
            mut r = x64_k_begin()
        }
    }
    mut r = 0
}

// The end of a kernel function (.endfunc).
fn kern_end() (r: i64)
{
    mut g_kern = 0
    mut g_kreg = 0
    mut g_kb_body = 0
    mut g_kb_mute = 0
    mut g_kavx = 0
    mut r = 0
}

// The end of the first of two bodies of a kernel (x86-64 with
// --simd=auto): the lines of the kernel are read again from its first
// one for the AVX2 body, which gets a function number of its own (for
// its labels and slots).
fn kern_body2() (r: i64)
{
    mut g_kb_body = 2
    if g_errors > g_kb_err {
        mut g_kb_mute = 1
    }
    mut g_loc_n = g_loc_base
    mut g_scope_next = g_scope_next + 1
    mut g_scope = g_scope_next
    mut g_par_n = 0
    mut g_par_open = 1
    __mem_store(g_fn_coro + g_scope * 8, 0)
    __mem_store(g_fn_kern + g_scope * 8, 1)
    if g_phase == 1 {
        __mem_store(g_fn_kb2 + g_kb_scope1 * 8, g_code_pos)
    }
    mut g_pos = g_kb_pos
    mut g_line = g_kb_line
    mut g_kavx = 1
    mut r = lt_kern_body2()
    mut r = kern_begin()
}

// The local just declared (the last one) in a kernel: a vector of type
// vk, or a scalar (vk 0).  It gets the next register of its kind.
fn kern_slot(vk: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    let place: i64 = 0
    mut i = g_loc_n - 1
    mut k = i - g_loc_base
    __mem_store(g_loc_kk + i * 8, vk)
    if vk == 0 {
        mut place = g_kns
    } else {
        mut place = g_knv
    }
    if k < g_kw_n {
        mut place = __mem_load(g_kw_rank + k * 8)
    }
    if vk == 0 {
        __mem_store(g_loc_kr + i * 8, kern_sreg(place))
        mut g_kns = g_kns + 1
    } else {
        __mem_store(g_loc_kr + i * 8, kern_vreg(place))
        mut g_knv = g_knv + 1
    }
    mut r = 0
}

// The weights of the locals of the kernel that starts at the next line,
// read ahead to its .endfunc: every use of a local in an instruction
// counts 8 to the power of the number of loops around it (6 at most), a
// loop being the lines from a label to a later branch to it.  The locals
// of each kind are ranked by weight (the first declared first when two
// weigh the same), and kern_slot gives the registers by rank.  The text
// is read twice, for the labels and the loops and then for the uses, and
// the reader is left where it was.
fn kern_weigh() (r: i64)
{
    let pos: i64 = 0
    let line: i64 = 0
    let lp: i64 = 0
    let le: i64 = 0
    let ws: i64 = 0
    let wl: i64 = 0
    let pass: i64 = 0
    let more: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let vi: i64 = 0
    let wi: i64 = 0
    let wj: i64 = 0
    mut pos = g_pos
    mut line = g_line
    mut lp = g_lp
    mut le = g_le
    mut ws = g_ws
    mut wl = g_wl
    mut g_kw_n = 0
    mut g_kwl_n = 0
    mut g_kwp_n = 0
    mut pass = 0
    while pass < 2 {
        mut g_pos = pos
        mut g_line = line
        mut more = 1
        while more == 1 {
            if next_line() == 0 {
                mut more = 0
            } else {
                if scan_word() > 0 {
                    if word_is(".endfunc") == 1 {
                        mut more = 0
                    } else {
                        mut r = kern_weigh_line(pass)
                    }
                }
            }
        }
        mut pass = pass + 1
    }
    mut i = 0
    while i < g_kw_n {
        mut vi = __mem_load(g_kw_vec + i * 8)
        mut wi = __mem_load(g_kw_w + i * 8)
        mut k = 0
        mut j = 0
        while j < g_kw_n {
            if __mem_load(g_kw_vec + j * 8) == vi {
                mut wj = __mem_load(g_kw_w + j * 8)
                if wj > wi { mut k = k + 1 }
                if wj == wi {
                    if j < i { mut k = k + 1 }
                }
            }
            mut j = j + 1
        }
        __mem_store(g_kw_rank + i * 8, k)
        mut i = i + 1
    }
    mut g_pos = pos
    mut g_line = line
    mut g_lp = lp
    mut g_le = le
    mut g_ws = ws
    mut g_wl = wl
    mut r = 0
}

// One line of the kernel for kern_weigh, its first word read: pass 0
// notes the declarations, the labels and the loops, pass 1 the uses.
fn kern_weigh_line(pass: i64) (r: i64)
{
    let kind: i64 = 0
    let k: i64 = 0
    let w: i64 = 0
    let more: i64 = 0
    mut r = 0
    mut kind = 0
    // .loop and .bound use nothing
    if __byte_load(g_src, g_ws) == '.' { mut kind = 3 }
    if g_lp < g_le {
        if __byte_load(g_src, g_lp) == ':' {
            mut kind = 2
            if pass == 0 {
                if g_kwl_n < 4096 {
                    __mem_store(g_kwl_ptr + g_kwl_n * 8, g_ws)
                    __mem_store(g_kwl_len + g_kwl_n * 8, g_wl)
                    __mem_store(g_kwl_line + g_kwl_n * 8, g_line)
                    mut g_kwl_n = g_kwl_n + 1
                }
            }
        }
    }
    if kind == 0 {
        if word_is("param") == 1 { mut kind = 1 }
        if word_is("local") == 1 { mut kind = 1 }
        if word_is("ret") == 1 {
            if at_end() == 0 { mut kind = 1 }
        }
    }
    if kind == 1 {
        if pass == 0 {
            if scan_word() > 0 {
                if g_kw_n < 4096 {
                    __mem_store(g_kw_ptr + g_kw_n * 8, g_ws)
                    __mem_store(g_kw_len + g_kw_n * 8, g_wl)
                    __mem_store(g_kw_vec + g_kw_n * 8, 0)
                    __mem_store(g_kw_w + g_kw_n * 8, 0)
                    __mem_store(g_kw_use + g_kw_n * 8, 0)
                    if skip_char(':') == 1 {
                        if scan_word() > 0 {
                            if vec_type_word() > 0 {
                                __mem_store(g_kw_vec + g_kw_n * 8, 1)
                            }
                        }
                    }
                    mut g_kw_n = g_kw_n + 1
                }
            }
        }
    }
    if kind == 0 {
        // an instruction: the words after its name
        if pass == 1 {
            mut w = kern_weigh_depth(g_line)
        }
        mut more = 1
        while more == 1 {
            if scan_word() == 0 {
                if g_lp < g_le {
                    mut g_lp = g_lp + 1
                } else {
                    mut more = 0
                }
            } else {
                if pass == 0 {
                    mut k = kern_weigh_find(g_kwl_ptr, g_kwl_len, g_kwl_n)
                    if k >= 0 {
                        if g_kwp_n < 4096 {
                            __mem_store(g_kwp_a + g_kwp_n * 8, __mem_load(g_kwl_line + k * 8))
                            __mem_store(g_kwp_b + g_kwp_n * 8, g_line)
                            mut g_kwp_n = g_kwp_n + 1
                        }
                    }
                } else {
                    mut k = kern_weigh_find(g_kw_ptr, g_kw_len, g_kw_n)
                    if k >= 0 {
                        __mem_store(g_kw_w + k * 8, __mem_load(g_kw_w + k * 8) + w)
                        __mem_store(g_kw_use + k * 8, __mem_load(g_kw_use + k * 8) + 1)
                    }
                }
            }
        }
    }
    mut r = 0
}

// The weight of a use at line u: 8 to the power of the loops around it.
fn kern_weigh_depth(u: i64) (r: i64)
{
    let i: i64 = 0
    let d: i64 = 0
    mut r = 1
    mut d = 0
    mut i = 0
    while i < g_kwp_n {
        if __mem_load(g_kwp_a + i * 8) <= u {
            if u <= __mem_load(g_kwp_b + i * 8) {
                if d < 6 {
                    mut r = r * 8
                    mut d = d + 1
                }
            }
        }
        mut i = i + 1
    }
}

// The index of the last word among the n names of the tables ptrs and
// lens (bytes of the text), or -1.
fn kern_weigh_find(ptrs: i64, lens: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let p: i64 = 0
    let same: i64 = 0
    mut r = 0 - 1
    mut i = 0
    while i < n {
        if __mem_load(lens + i * 8) == g_wl {
            mut p = __mem_load(ptrs + i * 8)
            mut same = 1
            mut j = 0
            while j < g_wl {
                if __byte_load(g_src, p + j) != __byte_load(g_src, g_ws + j) {
                    mut same = 0
                    mut j = g_wl
                }
                mut j = j + 1
            }
            if same == 1 {
                mut r = i
                mut i = n
            }
        }
        mut i = i + 1
    }
}

// The register of the k-th scalar local of a kernel, -1 when it lives in
// the frame (in a register function: kreg_sreg).
fn kern_sreg(k: i64) (r: i64)
{
    mut r = 0 - 1
    if g_kreg == 1 {
        mut r = kreg_sreg(k)
    } else {
    if g_isa == ISA_AARCH64 {
        if k < 7 {
            mut r = 9 + k
        } else {
            if k < 15 { mut r = 14 + k }
        }
    } else {
        mut r = x64_k_sreg(k)
    }
    }
}

// The first register of the k-th vector local of a kernel, -1 when it
// lives in the frame.
fn kern_vreg(k: i64) (r: i64)
{
    mut r = 0 - 1
    if g_isa == ISA_AARCH64 {
        if k < 11 { mut r = 6 + 2 * k }
    } else {
        mut r = x64_k_vreg(k)
    }
}

// The kind (0 scalar, else the vector type) and the register of local
// slot of the function being read, and where it lives in the frame.
fn kslot_kind(slot: i64) (r: i64)
{
    mut r = __mem_load(g_loc_kk + (g_loc_base + slot) * 8)
}

fn kslot_reg(slot: i64) (r: i64)
{
    mut r = __mem_load(g_loc_kr + (g_loc_base + slot) * 8)
}

fn kslot_off(slot: i64) (r: i64)
{
    mut r = 128 + 32 * slot
}

// The size of the frame of the kernel being read: the place of the saved
// registers and 32 bytes for every local.  Known from phase 1; phase 1
// itself uses no locals.
fn kern_frame() (r: i64)
{
    let n: i64 = 0
    mut n = 0
    if g_emit == 1 {
        mut n = __mem_load(g_fn_slots + g_scope * 8)
    }
    mut r = 128 + 32 * n
}

// The operand stack of whole numbers: k_push gives the depth of the new
// top, k_pop that of the top it removes, k_top that of the top.
fn k_push() (r: i64)
{
    let lim: i64 = 0
    mut lim = 6
    if g_kreg == 1 { mut lim = kreg_tn() }
    mut r = g_kd
    if g_kd >= lim {
        mut r = fail("the expression is too deep for a .kernel")
        mut r = lim - 1
    } else {
        mut g_kd = g_kd + 1
    }
    __mem_store(g_ks_al + r * 8, 0 - 1)
    __mem_store(g_ks_ck + r * 8, 0)
}

fn k_pop() (r: i64)
{
    if g_kd <= 0 {
        mut r = fail("the operand stack of the .kernel is empty here")
        mut r = 0
    } else {
        mut g_kd = g_kd - 1
        mut r = g_kd
    }
}

fn k_top() (r: i64)
{
    if g_kd <= 0 {
        mut r = fail("the operand stack of the .kernel is empty here")
        mut r = 0
    } else {
        mut r = g_kd - 1
    }
}

// The same for the operand stack of vectors.
fn kv_push() (r: i64)
{
    let lim: i64 = 0
    mut lim = 3
    mut r = g_kvd
    if g_kvd >= lim {
        mut r = fail("the vector expression is too deep for a .kernel")
        mut r = lim - 1
    } else {
        mut g_kvd = g_kvd + 1
    }
    __mem_store(g_kv_al + r * 8, 0 - 1)
}

fn kv_pop() (r: i64)
{
    if g_kvd <= 0 {
        mut r = fail("the vector stack of the .kernel is empty here")
        mut r = 0
    } else {
        mut g_kvd = g_kvd - 1
        mut r = g_kvd
    }
}

// The entry of the label named by the last word in the labels of the
// kernel, or -1.
fn kern_label_find() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let same: i64 = 0
    let lp: i64 = 0
    mut r = 0 - 1
    mut i = 0
    while i < g_kl_n {
        if __mem_load(g_kl_len + i * 8) == g_wl {
            mut lp = __mem_load(g_kl_ptr + i * 8)
            mut same = 1
            mut j = 0
            while j < g_wl {
                if __byte_load(g_src, lp + j) != __byte_load(g_src, g_ws + j) {
                    mut same = 0
                    mut j = g_wl
                }
                mut j = j + 1
            }
            if same == 1 {
                mut r = i
                mut i = g_kl_n
            }
        }
        mut i = i + 1
    }
}

// Note that the label named by the last word is reached with depth d of
// the operand stack and depth g_kvd of the vector stack (a branch to it,
// or its own line).  The registers of both stacks keep their values over
// a branch, so the depths must be the same wherever the label is reached
// from.
fn kern_label_note(d: i64) (r: i64)
{
    let i: i64 = 0
    let dd: i64 = 0
    mut dd = d | (g_kvd << 16)
    mut i = kern_label_find()
    if i < 0 {
        if g_kl_n >= 4096 {
            mut r = fail("too many labels in a .kernel")
        } else {
            __mem_store(g_kl_ptr + g_kl_n * 8, g_ws)
            __mem_store(g_kl_len + g_kl_n * 8, g_wl)
            __mem_store(g_kl_dep + g_kl_n * 8, dd)
            mut g_kl_n = g_kl_n + 1
        }
    } else {
        if __mem_load(g_kl_dep + i * 8) != dd {
            mut r = fail("the stacks have another depth at each branch to this label")
        }
    }
    mut r = 0
}

// Before the place of a label is taken: every entry of the stacks into
// its register, as a branch to the label has them.  After br or ret
// nothing is pending.
fn kern_label_sync() (r: i64)
{
    if g_kreg == 1 { mut r = kreg_settle() }
    if g_kprev == 1 {
        mut r = ks_forget()
    } else {
        mut r = ks_sync(g_kd)
    }
    mut r = 0
}

// Nothing pending: every entry is in its register.
fn ks_forget() (r: i64)
{
    let d: i64 = 0
    mut d = 0
    while d < 16 {
        __mem_store(g_ks_al + d * 8, 0 - 1)
        __mem_store(g_ks_ck + d * 8, 0)
        __mem_store(g_kv_al + d * 8, 0 - 1)
        mut d = d + 1
    }
    mut g_kpf_d = 0 - 1
    mut g_kpc = 0
    mut g_kpo = 0
    mut g_kvpo = 0
    mut r = 0
}

// The entries below depth n of both stacks into their registers (for a
// branch, n is the depth after the branch takes its condition).
fn ks_sync(n: i64) (r: i64)
{
    let d: i64 = 0
    let lim: i64 = 0
    mut r = ks_flags()
    // in a register function the entries from kreg_tn on lie on the
    // machine stack
    mut lim = n
    if g_kreg == 1 {
        if lim > kreg_tn() { mut lim = kreg_tn() }
    }
    mut d = 0
    while d < lim {
        mut r = ks_own(d)
        mut d = d + 1
    }
    mut d = 0
    while d < g_kvd {
        mut r = kv_own(d)
        mut d = d + 1
    }
    mut r = 0
}

// The comparison not written yet, written: its result in the flags.
fn ks_cmp() (r: i64)
{
    if g_kpc == 1 {
        if g_kpf_d >= 0 {
            mut r = ks_cset(g_kpf_d)
        }
        if g_isa == ISA_AARCH64 {
            mut r = a64_k_cmp(g_kpc_a, g_kpc_b, g_kpc_i)
        } else {
            mut r = x64_k_cmp(g_kpc_a, g_kpc_b, g_kpc_i)
        }
        mut g_kpf_d = g_kd - 1
        mut g_kpf_c = g_kpc_c
        mut g_kpc = 0
    }
    mut r = 0
}

// The value in the flags into the register of its depth d.
fn ks_cset(d: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_k_cset(d, g_kpf_c)
    } else {
        mut r = x64_k_cset(x64_k_treg(d), g_kpf_c)
    }
    mut g_kpf_d = 0 - 1
    mut r = 0
}

// Nothing in the flags any more: a comparison not written is written,
// and the value in the flags goes into its register.  For an instruction
// that changes the flags.
fn ks_flags() (r: i64)
{
    mut r = ks_pend()
    if g_kpf_d >= 0 {
        mut r = ks_cset(g_kpf_d)
    }
    mut r = 0
}

// Every result not written yet, written (into the registers of the
// stacks), and a comparison not written yet into the flags.
fn ks_pend() (r: i64)
{
    if g_kpo == 1 {
        mut r = ks_po_write(kern_treg(g_kd - 1))
        mut r = ks_set(g_kd - 1)
    }
    if g_kvpo == 1 {
        mut r = kv_po_write(kern_vtreg(g_kvd - 1))
    }
    mut r = ks_cmp()
}

// The result not written yet (g_kpo) into register dst.
fn ks_po_write(dst: i64) (r: i64)
{
    mut g_kpo = 0
    if g_isa == ISA_AARCH64 {
        mut r = a64_k_po_write(dst)
    } else {
        mut r = x64_k_po_write(dst)
    }
    mut r = 0
}

// The vector result not written yet (g_kvpo) into the registers from
// dst on.
fn kv_po_write(dst: i64) (r: i64)
{
    mut g_kvpo = 0
    if g_isa == ISA_AARCH64 {
        mut r = a64_kv_po_write(dst)
    } else {
        mut r = x64_kv_po_write(dst)
    }
    mut r = 0
}

// The register that holds the value of the entry at depth d, to read it:
// the local it is, or its own register (a constant or the flags go
// there first).
fn ks_reg(d: i64) (r: i64)
{
    let al: i64 = 0
    mut al = __mem_load(g_ks_al + d * 8)
    if al >= 0 {
        mut r = al
    } else {
        mut r = ks_own(d)
    }
}

// The entry at depth d into its own register; returns that register.
fn ks_own(d: i64) (r: i64)
{
    let al: i64 = 0
    let t: i64 = 0
    mut t = kern_treg(d)
    if g_kpo == 1 {
        if d == g_kd - 1 {
            mut r = ks_po_write(t)
            mut r = ks_set(d)
        }
    }
    if g_kpc == 1 {
        if d == g_kd - 1 { mut r = ks_cmp() }
    }
    if g_kpf_d == d {
        mut r = ks_cset(d)
    }
    mut al = __mem_load(g_ks_al + d * 8)
    if al >= 0 {
        if g_isa == ISA_AARCH64 {
            mut r = a64_mov(t, al)
        } else {
            mut r = x64_k_mov(t, al)
        }
        __mem_store(g_ks_al + d * 8, 0 - 1)
    }
    if __mem_load(g_ks_ck + d * 8) == 1 {
        if g_isa == ISA_AARCH64 {
            mut r = a64_imm(t, __mem_load(g_ks_cv + d * 8))
        } else {
            mut r = x64_k_imm(t, __mem_load(g_ks_cv + d * 8))
        }
        __mem_store(g_ks_ck + d * 8, 0)
    }
    mut r = t
}

// The register of the scalar entry at depth d (x(d) on aarch64).
fn kern_treg(d: i64) (r: i64)
{
    mut r = d
    if g_isa == ISA_X86_64 { mut r = x64_k_treg(d) }
}

// 1 when the entry at depth d is the constant c that fits an immediate
// of 12 bits (0 to 4095).
fn ks_imm12(d: i64) (r: i64)
{
    let c: i64 = 0
    mut r = 0
    if __mem_load(g_ks_ck + d * 8) == 1 {
        mut c = __mem_load(g_ks_cv + d * 8)
        if c >= 0 {
            if c < 4096 { mut r = 1 }
        }
    }
}

// The entries that are the scalar local in register reg into their own
// registers: the local is about to change.
fn ks_unalias(reg: i64) (r: i64)
{
    let d: i64 = 0
    let lim: i64 = 0
    mut lim = g_kd
    if g_kreg == 1 {
        if lim > kreg_tn() { mut lim = kreg_tn() }
    }
    mut d = 0
    while d < lim {
        if __mem_load(g_ks_al + d * 8) == reg {
            mut r = ks_own(d)
        }
        mut d = d + 1
    }
    mut r = 0
}

// The first register of the vector entry at depth d, to read it.
fn kv_reg(d: i64) (r: i64)
{
    let al: i64 = 0
    if g_kvpo == 1 {
        if d == g_kvd - 1 { mut r = kv_po_write(kern_vtreg(d)) }
    }
    mut al = __mem_load(g_kv_al + d * 8)
    if al >= 0 {
        mut r = al
    } else {
        mut r = kern_vtreg(d)
    }
}

// The vector entry at depth d into its own registers.
fn kv_own(d: i64) (r: i64)
{
    let al: i64 = 0
    let p: i64 = 0
    mut p = kern_vtreg(d)
    if g_kvpo == 1 {
        if d == g_kvd - 1 { mut r = kv_po_write(p) }
    }
    mut al = __mem_load(g_kv_al + d * 8)
    if al >= 0 {
        if g_isa == ISA_AARCH64 {
            mut r = a64_vmov(p, al)
            mut r = a64_vmov(p + 1, al + 1)
        } else {
            mut r = x64_kv_mov(p, al)
        }
        __mem_store(g_kv_al + d * 8, 0 - 1)
    }
    mut r = p
}

// The first register of the vector entry at depth d: v(2d) on aarch64.
fn kern_vtreg(d: i64) (r: i64)
{
    mut r = 2 * d
    if g_isa == ISA_X86_64 { mut r = x64_k_vtreg(d) }
}

// The vector entries that are the vector local at register reg into
// their own registers.
fn kv_unalias(reg: i64) (r: i64)
{
    let d: i64 = 0
    mut d = 0
    while d < g_kvd {
        if __mem_load(g_kv_al + d * 8) == reg {
            mut r = kv_own(d)
        }
        mut d = d + 1
    }
    mut r = 0
}

// A label line in a kernel: after br or ret the depths are those of the
// branches to the label (0 when none is known yet), else those of the
// line before it, which must agree with the branches.
fn kern_label() (r: i64)
{
    let i: i64 = 0
    let dd: i64 = 0
    if g_kprev == 1 {
        mut i = kern_label_find()
        mut g_kd = 0
        mut g_kvd = 0
        if i >= 0 {
            mut dd = __mem_load(g_kl_dep + i * 8)
            mut g_kd = dd & 65535
            mut g_kvd = dd >> 16
        }
    }
    mut r = kern_label_note(g_kd)
    mut g_kprev = 0
    mut r = 0
}

// --- aarch64 ---

// mov xd, xn
fn a64_mov(d: i64, n: i64) (r: i64)
{
    if d != n {
        mut r = a64(0xAA0003E0 | (n << 16) | d)
    }
    mut r = 0
}

// mov vd.16b, vn.16b
fn a64_vmov(d: i64, n: i64) (r: i64)
{
    if d != n {
        mut r = a64(0x4EA01C00 | (n << 16) | (n << 5) | d)
    }
    mut r = 0
}

// The start of a kernel: the frame as for a function (a64_func_begin,
// with room for the saved registers), x21 to x28 saved, and the scalar
// locals 0.
fn a64_k_begin() (r: i64)
{
    let frame: i64 = 0
    let i: i64 = 0
    mut frame = kern_frame()
    // stp x29, x30, [sp, #-32]! ; str x19, [sp, #16] ; mov x29, sp
    mut r = a64(0xA9BE7BFD)
    mut r = a64(0xF9000BF3)
    mut r = a64(0x910003FD)
    // adrp x19, data ; add x19, x19, #:lo12:data
    mut r = reloc(2, 0)
    mut r = a64(0x90000013)
    mut r = reloc(3, 0)
    mut r = a64(0x91000273)
    // sub sp, sp, #frame (low 12 bits, then the bits above)
    mut r = a64(0xD10003FF | ((frame & 4095) << 10))
    mut r = a64(0xD14003FF | ((frame >> 12) << 10))
    // zero the frame: mov x9, sp ; loop: cmp x9, x29 ; b.hs done ;
    // stp xzr, xzr, [x9], #16 ; b loop
    mut r = a64(0x910003E9)
    mut r = a64(0xEB1D013F)
    mut r = a64(0x54000062)
    mut r = a64(0xA8817D3F)
    mut r = a64(0x17FFFFFD)
    // stp x21, x22, [sp] ; stp x23, x24, [sp, #16] ;
    // stp x25, x26, [sp, #32] ; stp x27, x28, [sp, #48] ;
    // stp d8, d9, [sp, #64] ; ... ; stp d14, d15, [sp, #112] (the vector
    // locals may be in v8 to v15, whose low halves a function keeps)
    mut r = a64(0xA9005BF5)
    mut r = a64(0xA90163F7)
    mut r = a64(0xA9026BF9)
    mut r = a64(0xA90373FB)
    mut r = a64(0x6D0427E8)
    mut r = a64(0x6D052FEA)
    mut r = a64(0x6D0637EC)
    mut r = a64(0x6D073FEE)
    // mov x9 .. x15, xzr ; mov x21 .. x28, xzr
    mut i = 9
    while i <= 15 {
        mut r = a64(0xAA1F03E0 | i)
        mut i = i + 1
    }
    mut i = 21
    while i <= 28 {
        mut r = a64(0xAA1F03E0 | i)
        mut i = i + 1
    }
    mut r = 0
}

// The return of a kernel, its result in x0 (and x1): the saved
// registers back, then the end of a function.
fn a64_k_return() (r: i64)
{
    if g_kreg == 1 {
        mut r = a64_r_return()
    } else {
    // ldp x21, x22, [sp] ; ldp x23, x24, [sp, #16] ;
    // ldp x25, x26, [sp, #32] ; ldp x27, x28, [sp, #48] ;
    // ldp d8, d9, [sp, #64] ; ... ; ldp d14, d15, [sp, #112]
    mut r = a64(0xA9405BF5)
    mut r = a64(0xA94163F7)
    mut r = a64(0xA9426BF9)
    mut r = a64(0xA94373FB)
    mut r = a64(0x6D4427E8)
    mut r = a64(0x6D452FEA)
    mut r = a64(0x6D4637EC)
    mut r = a64(0x6D473FEE)
    mut r = a64_epilogue()
    }
    mut r = 0
}

// "param" in a kernel: argument number index from the caller's stack
// into the place of its local.
fn a64_k_param(index: i64) (r: i64)
{
    let np: i64 = 0
    let off: i64 = 0
    let reg: i64 = 0
    mut np = param_count()
    if np <= index {
        mut np = index + 1
    }
    mut off = 32 + 16 * (np - 1 - index)
    mut reg = kslot_reg(index)
    if reg >= 0 {
        // ldr x<reg>, [x29, #off]
        mut r = a64(0xF94003A0 | ((off / 8) << 10) | reg)
    } else {
        // ldr x8, [x29, #off] ; str x8, [sp, #slot]
        mut r = a64(0xF94003A0 | ((off / 8) << 10) | 8)
        mut r = a64(0xF90003E8 | ((kslot_off(index) / 8) << 10))
    }
    mut r = 0
}

// The entry at depth d is in its register now (written there).
fn ks_set(d: i64) (r: i64)
{
    __mem_store(g_ks_al + d * 8, 0 - 1)
    __mem_store(g_ks_ck + d * 8, 0)
    mut r = 0
}

// The condition of the comparison op (32 to 39) as an aarch64 condition
// code: eq 0, ne 1, lo 3, hi 8, ls 9, ge 10, lt 11, gt 12, le 13.  The
// opposite condition is the code with its lowest bit flipped.
fn k_cond(op: i64) (r: i64)
{
    mut r = 0
    if op == INS_I64_NE { mut r = 1 }
    if op == INS_I64_LT { mut r = 11 }
    if op == INS_I64_LE { mut r = 13 }
    if op == INS_I64_GT { mut r = 12 }
    if op == INS_I64_GE { mut r = 10 }
    if op == INS_I64_LT_U { mut r = 3 }
    if op == INS_I64_LE_U { mut r = 9 }
}

// The flags NZCV that make condition c false.
fn k_nzcv_false(c: i64) (r: i64)
{
    mut r = 0
    if c == 1 { mut r = 4 }
    if c == 3 { mut r = 2 }
    if c == 5 { mut r = 8 }
    if c == 9 { mut r = 2 }
    if c == 10 { mut r = 8 }
    if c == 12 { mut r = 4 }
}

// ldp (load 1) or stp (load 0) of the pair q<p>, q<p+1> at x<n> + off.
// An offset that the instruction cannot hold is added in x8 first.
fn a64_k_qpair(load: i64, p: i64, n: i64, off: i64) (r: i64)
{
    let base: i64 = 0
    let b: i64 = 0
    let o: i64 = 0
    mut b = n
    mut o = off
    if (o & 15) != 0 {
        mut b = 99
    }
    if o > 1008 { mut b = 99 }
    if o < 0 - 1024 { mut b = 99 }
    if b == 99 {
        // mov x8, #off ; add x8, x<n>, x8 (sp allowed)
        mut r = a64_imm(8, o)
        mut r = a64(0x8B286008 | (n << 5))
        mut b = 8
        mut o = 0
    }
    mut base = 0xAD000000
    if load == 1 { mut base = 0xAD400000 }
    mut r = a64(base | (((o / 16) & 127) << 15) | ((p + 1) << 10) | (b << 5) | p)
}

// The register that holds the address of a memory instruction: x<n>, or
// x8 = x<n> + the offset in g_a when there is one.
fn a64_k_base(n: i64) (r: i64)
{
    mut r = n
    if g_a != 0 {
        // mov x8, #off ; add x8, x<n>, x8
        mut r = a64_imm(8, g_a)
        mut r = a64(0x8B080008 | (n << 5))
        mut r = 8
    }
}

// The distance to the code offset target for a branch of 19 bits
// (within 1 MiB).
fn a64_k_dist(target: i64) (r: i64)
{
    mut r = target - g_code_pos
    if g_emit == 1 {
        if r >= 1048576 {
            mut r = fail("the branch target is more than 1 MiB away")
        }
        if r < 0 - 1048576 {
            mut r = fail("the branch target is more than 1 MiB away")
        }
    }
    mut r = target - g_code_pos
}

// cbz (base 0xB4000000) or cbnz (0xB5000000) x<t> to the code offset
// target.
fn a64_k_cbr(base: i64, target: i64, t: i64) (r: i64)
{
    let d: i64 = 0
    mut d = a64_k_dist(target)
    mut r = a64(base | (((d >> 2) & 524287) << 5) | t)
}

// b.<c> to the code offset target.
fn a64_k_bcond(c: i64, target: i64) (r: i64)
{
    let d: i64 = 0
    mut d = a64_k_dist(target)
    mut r = a64(0x54000000 | (((d >> 2) & 524287) << 5) | c)
}

// cmp x<a>, x<b>, or cmp x<a>, #b when imm is 1.
fn a64_k_cmp(a: i64, b: i64, imm: i64) (r: i64)
{
    if imm == 1 {
        mut r = a64(0xF100001F | (b << 10) | (a << 5))
    } else {
        mut r = a64(0xEB00001F | (b << 16) | (a << 5))
    }
}

// cset x<d>, <c> (csinc x<d>, xzr, xzr, <the opposite of c>).
fn a64_k_cset(d: i64, c: i64) (r: i64)
{
    mut r = a64(0x9A9F07E0 | ((c ^ 1) << 12) | d)
}

// The result not written yet (g_kpo) into x<dst>.
fn a64_k_po_write(dst: i64) (r: i64)
{
    let op: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut op = g_kpo_op
    mut a = g_kpo_a
    mut b = g_kpo_b
    if op == 100 {
        // lsl x<dst>, x<a>, #b
        mut r = a64(0xD3400000 | (((64 - b) & 63) << 16) | ((63 - b) << 10) | (a << 5) | dst)
    }
    if op == 101 {
        // add x<dst>, x<a>, x<b>, lsl #s
        mut r = a64(0x8B000000 | (b << 16) | (g_kpo_s << 10) | (a << 5) | dst)
    }
    if op < 100 {
        if g_kpo_i == 1 {
            // add (sub) x<dst>, x<a>, #b
            if op == INS_I64_ADD {
                mut r = a64(0x91000000 | (b << 10) | (a << 5) | dst)
            } else {
                mut r = a64(0xD1000000 | (b << 10) | (a << 5) | dst)
            }
        } else {
            mut r = a64_k_binop(op, dst, a, b)
        }
    }
    mut r = 0
}

// The vector result not written yet (g_kvpo) into v<dst>, v<dst+1>.
fn a64_kv_po_write(dst: i64) (r: i64)
{
    let base: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    let h: i64 = 0
    mut q = g_kvpo_b
    mut s = g_kvpo_a
    mut r = 0
    // lane by lane: the first half reads only the first halves, so dst
    // may be an operand
    if g_kvpo_op == INS_F32X8_ADD { mut base = 0x4E20D400 }
    if g_kvpo_op == INS_F32X8_SUB { mut base = 0x4EA0D400 }
    if g_kvpo_op == INS_F32X8_MUL { mut base = 0x6E20DC00 }
    if g_kvpo_op == INS_F32X8_DIV { mut base = 0x6E20FC00 }
    if g_kvpo_op == INS_I32X8_ADD { mut base = 0x4EA08400 }
    if g_kvpo_op == INS_I32X8_SUB { mut base = 0x6EA08400 }
    if g_kvpo_op == INS_I32X8_XOR { mut base = 0x6E201C00 }
    if base != 0 {
        mut r = a64(base | (q << 16) | (s << 5) | dst)
        mut r = a64(base | ((q + 1) << 16) | ((s + 1) << 5) | (dst + 1))
    }
    // scvtf (fcvtzs) v<dst>.4s, v<s>.4s, both halves
    if g_kvpo_op == INS_I32X8_TO_F32 { mut base = 0x4E21D800 }
    if g_kvpo_op == INS_F32X8_TO_I32 { mut base = 0x4EA1B800 }
    if g_kvpo_op == INS_I32X8_TO_F32 || g_kvpo_op == INS_F32X8_TO_I32 {
        mut r = a64(base | (s << 5) | dst)
        mut r = a64(base | ((s + 1) << 5) | (dst + 1))
    }
    if g_kvpo_op == INS_I32X8_ROTL {
        // i32x8.rotl: shl v<dst>.4s, v<s>.4s, #K ;
        // sri v<dst>.4s, v<s>.4s, #(32 - K), both halves, through v28
        // when dst is s; rev32 v<dst>.8h, v<s>.8h for K = 16
        mut h = 0
        while h < 2 {
            if g_kvpo_i == 16 {
                mut r = a64(0x6E600800 | ((s + h) << 5) | (dst + h))
            } else {
                mut q = dst + h
                if dst == s { mut q = 28 }
                mut r = a64(0x4F005400 | ((32 + g_kvpo_i) << 16) | ((s + h) << 5) | q)
                mut r = a64(0x6F004400 | ((32 + g_kvpo_i) << 16) | ((s + h) << 5) | q)
                if dst == s { mut r = a64_vmov(dst + h, 28) }
            }
            mut h = h + 1
        }
    }
    if g_kvpo_op == INS_I8X32_DOT4 {
        // i8x32.dot4: lane k of the i32x8 is the sum of the products of
        // the bytes 4k to 4k + 3 (exact)
        if g_os == OS_MACOS {
            // macOS runs on processors that all have sdot.  When dst is
            // not an operand: movi v<dst>.2d, #0 ; sdot v<dst>.4s,
            // v<s>.16b, v<q>.16b for each half; else the same into v28
            // and v29, then mov v<dst>, v28 ; mov v<dst+1>, v29
            if dst != s && dst != q {
                mut h = 0
                while h < 2 {
                    mut r = a64(0x6F00E400 | (dst + h))
                    mut r = a64(0x4E809400 | ((q + h) << 16) | ((s + h) << 5) | (dst + h))
                    mut h = h + 1
                }
            } else {
                mut h = 0
                while h < 2 {
                    mut r = a64(0x6F00E41C + h)
                    mut r = a64(0x4E80941C | ((q + h) << 16) | ((s + h) << 5) | h)
                    mut h = h + 1
                }
                mut r = a64_vmov(dst, 28)
                mut r = a64_vmov(dst + 1, 29)
            }
        } else {
            // for each half: smull v28.8h, v<s>.8b, v<q>.8b ;
            // smull2 v29.8h, v<s>.16b, v<q>.16b ; saddlp v28.4s, v28.8h ;
            // saddlp v29.4s, v29.8h ; addp v<dst+h>.4s, v28.4s, v29.4s
            // (the first half reads only the first halves)
            mut h = 0
            while h < 2 {
                mut r = a64(0x0E20C01C | ((q + h) << 16) | ((s + h) << 5))
                mut r = a64(0x4E20C01D | ((q + h) << 16) | ((s + h) << 5))
                mut r = a64(0x4E602B9C)
                mut r = a64(0x4E602BBD)
                mut r = a64(0x4EBDBF80 | (dst + h))
                mut h = h + 1
            }
        }
    }
    if g_kvpo_op == INS_I32X8_HADD {
        // i32x8.hadd: the neighbouring lanes added, a's then b's:
        // addp v<dst>.4s, v<s>.4s, v<s+1>.4s ;
        // addp v<dst+1>.4s, v<q>.4s, v<q+1>.4s.  When dst is b, the
        // second first; when it is both, the first through v30.
        if dst != q {
            mut r = a64(0x4EA0BC00 | ((s + 1) << 16) | (s << 5) | dst)
            mut r = a64(0x4EA0BC00 | ((q + 1) << 16) | (q << 5) | (dst + 1))
        } else {
            if dst != s {
                mut r = a64(0x4EA0BC00 | ((q + 1) << 16) | (q << 5) | (dst + 1))
                mut r = a64(0x4EA0BC00 | ((s + 1) << 16) | (s << 5) | dst)
            } else {
                mut r = a64(0x4EA0BC00 | ((s + 1) << 16) | (s << 5) | 30)
                mut r = a64(0x4EA0BC00 | ((q + 1) << 16) | (q << 5) | (dst + 1))
                mut r = a64_vmov(dst, 30)
            }
        }
    }
    mut r = 0
}

// The scalar local slot onto the operand stack: a local in a register
// is taken as it is (no code), one in the frame is loaded.
fn a64_k_push_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let d: i64 = 0
    mut reg = kslot_reg(slot)
    mut d = k_push()
    if reg >= 0 {
        __mem_store(g_ks_al + d * 8, reg)
    } else {
        if g_kreg == 1 {
            mut r = a64_r_mem(1, d, kreg_loff(slot))
        } else {
            // ldr x<d>, [sp, #off]
            mut r = a64(0xF94003E0 | ((kslot_off(slot) / 8) << 10) | d)
        }
    }
    mut r = 0
}

// The top of the operand stack into the scalar local slot.
fn a64_k_pop_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let d: i64 = 0
    let al: i64 = 0
    let v: i64 = 0
    mut reg = kslot_reg(slot)
    mut d = g_kd - 1
    if d < 0 {
        mut r = k_pop()
    } else {
        if reg >= 0 {
            mut al = __mem_load(g_ks_al + d * 8)
            if g_kpo == 1 {
                // the result straight into the local
                mut r = ks_unalias(reg)
                mut r = ks_po_write(reg)
                mut al = reg
            }
            if al != reg {
                mut r = ks_unalias(reg)
                if g_kpc == 1 {
                    mut r = ks_cmp()
                }
                if g_kpf_d == d {
                    mut r = a64_k_cset(reg, g_kpf_c)
                    mut g_kpf_d = 0 - 1
                } else {
                    if al >= 0 {
                        mut r = a64_mov(reg, al)
                    } else {
                        if __mem_load(g_ks_ck + d * 8) == 1 {
                            mut r = a64_imm(reg, __mem_load(g_ks_cv + d * 8))
                        } else {
                            mut r = a64_mov(reg, d)
                        }
                    }
                }
            }
        } else {
            // str x<v>, [sp, #off]
            mut v = ks_reg(d)
            if g_kreg == 1 {
                mut r = a64_r_mem(0, v, kreg_loff(slot))
            } else {
                mut r = a64(0xF90003E0 | ((kslot_off(slot) / 8) << 10) | v)
            }
        }
        mut r = k_pop()
    }
    mut r = 0
}

// The vector local slot onto the vector stack.
fn a64_kv_push_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let p: i64 = 0
    mut reg = kslot_reg(slot)
    mut p = kv_push()
    if reg >= 0 {
        __mem_store(g_kv_al + p * 8, reg)
    } else {
        mut r = a64_k_qpair(1, kern_vtreg(p), 31, kslot_off(slot))
    }
    mut r = 0
}

// A load into the vector registers p, p + 1 has just been written: its
// last n instructions (n = 1, ldp, or 2, shll and shll2) end at the
// code position now, which a64_kv_pop_local may change to load into a
// local instead.
fn a64_kv_loaded(n: i64, p: i64) (r: i64)
{
    mut g_kvld_end = g_code_pos
    mut g_kvld_n = n
    mut g_kvld_p = p
    mut r = 0
}

// 1 when the instructions just written (a64_kv_loaded) load the top of
// the vector stack, a vector of its own that no other entry shares; then
// they load into v<reg>, v<reg + 1> instead.
fn a64_kv_reload(reg: i64) (r: i64)
{
    let p: i64 = 0
    let d: i64 = 0
    let w: i64 = 0
    let at: i64 = 0
    mut r = 0
    mut p = g_kvd - 1
    if g_kvld_end == g_code_pos && g_kvld_end > 0 && kern_vtreg(p) == g_kvld_p && __mem_load(g_kv_al + p * 8) < 0 {
        mut r = 1
        mut d = 0
        while d < g_kvd {
            if __mem_load(g_kv_al + d * 8) == reg { mut r = 0 }
            mut d = d + 1
        }
    }
    if r == 1 {
        if g_emit == 1 {
            if g_kvld_n == 1 {
                // ldp: Rt in bits 0 to 4, Rt2 in bits 10 to 14
                mut at = g_code_pos - 4
                mut w = a64_word_at(at)
                mut w = (w & (0xFFFFFFFF - 0x7C1F)) | ((reg + 1) << 10) | reg
                mut r = a64_word_put(at, w)
            } else {
                // shll and shll2: Rd in bits 0 to 4
                mut at = g_code_pos - 8
                mut w = a64_word_at(at)
                mut r = a64_word_put(at, (w & (0xFFFFFFFF - 31)) | reg)
                mut w = a64_word_at(at + 4)
                mut r = a64_word_put(at + 4, (w & (0xFFFFFFFF - 31)) | (reg + 1))
            }
        }
        mut g_kvld_end = 0
        mut r = 1
    }
}

// The instruction word written at code position at (phase 2).
fn a64_word_at(at: i64) (r: i64)
{
    mut r = __byte_load(g_code, at) | (__byte_load(g_code, at + 1) << 8) | (__byte_load(g_code, at + 2) << 16) | (__byte_load(g_code, at + 3) << 24)
}

fn a64_word_put(at: i64, w: i64) (r: i64)
{
    __byte_store(g_code, at, w & 255)
    __byte_store(g_code, at + 1, (w >> 8) & 255)
    __byte_store(g_code, at + 2, (w >> 16) & 255)
    __byte_store(g_code, at + 3, (w >> 24) & 255)
    mut r = 0
}

// The top of the vector stack into the vector local slot.
fn a64_kv_pop_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let p: i64 = 0
    let src: i64 = 0
    mut reg = kslot_reg(slot)
    mut p = g_kvd - 1
    if p < 0 {
        mut r = kv_pop()
    } else {
        if reg >= 0 {
            if g_kvpo == 1 {
                // the result straight into the local
                mut r = kv_unalias(reg)
                mut r = kv_po_write(reg)
                __mem_store(g_kv_al + p * 8, reg)
            } else {
                // a load straight into the local
                if a64_kv_reload(reg) == 1 {
                    __mem_store(g_kv_al + p * 8, reg)
                }
            }
            if __mem_load(g_kv_al + p * 8) != reg {
                mut r = kv_unalias(reg)
                mut src = kv_reg(p)
                mut r = a64_vmov(reg, src)
                mut r = a64_vmov(reg + 1, src + 1)
            }
        } else {
            mut r = a64_k_qpair(0, kv_reg(p), 31, kslot_off(slot))
        }
        mut r = kv_pop()
    }
    mut r = 0
}

// The memory instructions in a kernel (see a64_memory).
fn a64_k_memory(op: i64) (r: i64)
{
    let ty: i64 = 0
    let d: i64 = 0
    let t: i64 = 0
    let v: i64 = 0
    let b: i64 = 0
    mut ty = mem_type(op)
    if (op & 1) == 1 {
        mut d = k_top()
        mut b = a64_k_base(ks_reg(d))
        mut t = kern_treg(d)
        // ldr x ; ldrb w ; ldrsw x ; ldr w ; ldrsh x ; ldrh w ; ldrsb x
        if ty == MT_I64 { mut r = a64(0xF9400000 | (b << 5) | t) }
        if ty == MT_U8 { mut r = a64(0x39400000 | (b << 5) | t) }
        if ty == MT_I32 { mut r = a64(0xB9800000 | (b << 5) | t) }
        if ty == MT_U32 { mut r = a64(0xB9400000 | (b << 5) | t) }
        if ty == MT_I16 { mut r = a64(0x79800000 | (b << 5) | t) }
        if ty == MT_U16 { mut r = a64(0x79400000 | (b << 5) | t) }
        if ty == MT_I8 { mut r = a64(0x39800000 | (b << 5) | t) }
        if ty == MT_F32 {
            // ldr s30, [x<b>] ; fcvt d30, s30 ; fmov x<t>, d30
            mut r = a64(0xBD40001E | (b << 5))
            mut r = a64(0x1E22C3DE)
            mut r = a64(0x9E6603C0 | t)
        }
        if ty == MT_BF16 {
            // ldrh w<t>, [x<b>] ; lsl w<t>, w<t>, #16 ; fmov s30, w<t> ;
            // fcvt d30, s30 ; fmov x<t>, d30
            mut r = a64(0x79400000 | (b << 5) | t)
            mut r = a64(0x53103C00 | (t << 5) | t)
            mut r = a64(0x1E27001E | (t << 5))
            mut r = a64(0x1E22C3DE)
            mut r = a64(0x9E6603C0 | t)
        }
        mut r = ks_set(d)
    } else {
        if ty == MT_BF16 {
            // the code below changes the flags and uses x<v>
            mut r = ks_flags()
            mut v = ks_own(g_kd - 1)
        } else {
            mut v = ks_reg(g_kd - 1)
        }
        mut b = a64_k_base(ks_reg(g_kd - 2))
        mut r = k_pop()
        mut r = k_pop()
        // str x ; strb w ; str w ; strh w
        if ty == MT_I64 { mut r = a64(0xF9000000 | (b << 5) | v) }
        if ty == MT_U8 { mut r = a64(0x39000000 | (b << 5) | v) }
        if ty == MT_I32 { mut r = a64(0xB9000000 | (b << 5) | v) }
        if ty == MT_I16 { mut r = a64(0x79000000 | (b << 5) | v) }
        if ty >= 11 {
            // fmov d30, x<v> ; fcvt s30, d30
            mut r = a64(0x9E67001E | (v << 5))
            mut r = a64(0x1E6243DE)
        }
        if ty == MT_F32 {
            // str s30, [x<b>]
            mut r = a64(0xBD00001E | (b << 5))
        }
        if ty == MT_BF16 {
            // As a64_memory: the upper half rounded to nearest even, a
            // NaN quiet.  fmov w16, s30 ; lsr w17, w16, #16 ;
            // and w17, w17, #1 ; add w17, w17, w16 ; mov w<v>, #0x7fff ;
            // add w17, w17, w<v> ; lsr w17, w17, #16 ; lsr w<v>, w16, #16 ;
            // orr w<v>, w<v>, #0x40 ; fcmp s30, s30 ;
            // csel w16, w<v>, w17, vs ; strh w16, [x<b>]
            mut r = a64(0x1E2603D0)
            mut r = a64(0x53107E11)
            mut r = a64(0x12000231)
            mut r = a64(0x0B100231)
            mut r = a64(0x528FFFE0 | v)
            mut r = a64(0x0B000231 | (v << 16))
            mut r = a64(0x53107E31)
            mut r = a64(0x53107E00 | v)
            mut r = a64(0x321A0000 | (v << 5) | v)
            mut r = a64(0x1E3E23C0)
            mut r = a64(0x1A916010 | (v << 5))
            mut r = a64(0x79000010 | (b << 5))
        }
    }
    mut r = 0
}

// The condition that fcmp leaves for the comparison flt (151) to feq (155)
// of two floats, false when one of them is NaN: mi, ls, gt, ge, eq.
fn a64_fcond(bid: i64) (r: i64)
{
    mut r = 0
    if bid == BI_FLT { mut r = 4 }
    if bid == BI_FLE { mut r = 9 }
    if bid == BI_FGT { mut r = 12 }
    if bid == BI_FGE { mut r = 10 }
}

// The builtins a kernel may call: the float arithmetic (fadd, fsub, fmul,
// fdiv, f2i, i2f, f32_round, fsqrt) and comparisons (flt to feq) on its
// registers, and bounds_fail, which ends the program.
fn a64_k_builtin() (r: i64)
{
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let k: i64 = 0
    let done: i64 = 0
    let target: i64 = 0
    mut done = 0
    mut r = ks_flags()
    if g_a >= BI_FADD {
        if g_a <= BI_FDIV {
            if g_b != 2 { mut r = fail_count(2) }
            mut u = ks_reg(g_kd - 1)
            mut d = g_kd - 2
            mut t = ks_reg(d)
            mut r = k_pop()
            // fmov d30, x<t> ; fmov d31, x<u> ; fop d30, d30, d31 ;
            // fmov x<d>, d30
            mut r = a64(0x9E67001E | (t << 5))
            mut r = a64(0x9E67001F | (u << 5))
            if g_a == BI_FADD { mut r = a64(0x1E7F2BDE) }
            if g_a == BI_FSUB { mut r = a64(0x1E7F3BDE) }
            if g_a == BI_FMUL { mut r = a64(0x1E7F0BDE) }
            if g_a == BI_FDIV { mut r = a64(0x1E7F1BDE) }
            mut r = a64(0x9E6603C0 | kern_treg(d))
            mut r = ks_set(d)
            mut done = 1
        }
    }
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            if g_b != 2 { mut r = fail_count(2) }
            mut u = ks_reg(g_kd - 1)
            mut d = g_kd - 2
            mut t = ks_reg(d)
            mut r = k_pop()
            // fmov d30, x<t> ; fmov d31, x<u> ; fcmp d30, d31 ;
            // cset x<d>, <condition>
            mut r = a64(0x9E67001E | (t << 5))
            mut r = a64(0x9E67001F | (u << 5))
            mut r = a64(0x1E7F23C0)
            mut r = a64_k_cset(kern_treg(d), a64_fcond(g_a))
            mut r = ks_set(d)
            mut done = 1
        }
    }
    if g_b == 1 {
        mut d = g_kd - 1
        if d >= 0 {
            mut t = ks_reg(d)
            mut u = kern_treg(d)
        }
    }
    if g_a == BI_F2I {
        if g_b != 1 { mut r = fail_count(1) }
        // fmov d30, x<t> ; fcvtzs x<u>, d30
        mut r = a64(0x9E67001E | (t << 5))
        mut r = a64(0x9E7803C0 | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_I2F {
        if g_b != 1 { mut r = fail_count(1) }
        // scvtf d30, x<t> ; fmov x<u>, d30
        mut r = a64(0x9E62001E | (t << 5))
        mut r = a64(0x9E6603C0 | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_F32_ROUND {
        if g_b != 1 { mut r = fail_count(1) }
        // fmov d30, x<t> ; fcvt s30, d30 ; fcvt d30, s30 ; fmov x<u>, d30
        mut r = a64(0x9E67001E | (t << 5))
        mut r = a64(0x1E6243DE)
        mut r = a64(0x1E22C3DE)
        mut r = a64(0x9E6603C0 | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_FSQRT {
        if g_b != 1 { mut r = fail_count(1) }
        // fmov d30, x<t> ; fsqrt d30, d30 ; fmov x<u>, d30
        mut r = a64(0x9E67001E | (t << 5))
        mut r = a64(0x1E61C3DE)
        mut r = a64(0x9E6603C0 | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_BOUNDS_FAIL {
        // bounds_fail(file, line, i, n): the four arguments on the machine
        // stack, as for a function of the runtime, and its call, which
        // does not return.  str x<k>, [sp, #-16]! ... ; bl ;
        // add sp, sp, #64
        if g_b != 4 { mut r = fail_count(4) }
        if g_kd < 4 {
            mut r = fail("the operand stack of the .kernel is empty here")
        } else {
            mut k = g_kd - 4
            while k < g_kd {
                mut r = a64(0xF81F0FE0 | ks_reg(k))
                mut k = k + 1
            }
            mut target = rtl_target()
            mut r = a64_branch(0x94000000, target)
            mut r = a64(0x910103FF)
            mut g_kd = g_kd - 4
            mut t = k_push()
            mut r = a64_mov(t, 0)
        }
        mut done = 1
    }
    if done == 0 {
        mut r = fail("a .kernel calls no builtin but fadd, fsub, fmul, fdiv, flt, fle, fgt, fge, feq, f2i, i2f, f32_round, fsqrt and bounds_fail")
    }
    mut r = 0
}

// The two-operand instructions of whole numbers: the first operand at
// depth d - 1, the second at d (the top), the result at d - 1.  A
// constant second operand that fits goes into the instruction (add and
// sub of 0 to 4095, mul by a power of 2, the shifts).  Returns 1 when op
// is one of them.
fn a64_k_binary(op: i64) (r: i64)
{
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let dst: i64 = 0
    let done: i64 = 0
    mut r = k_is_binary(op)
    if r == 1 {
        mut d = g_kd - 1
        mut dst = kern_treg(d - 1)
        mut done = 0
        mut c = 0 - 1
        if __mem_load(g_ks_ck + d * 8) == 1 {
            mut c = __mem_load(g_ks_cv + d * 8)
        }
        mut g_kpo_i = 0
        if c >= 0 {
            if op <= INS_I64_SUB {
                if c < 4096 {
                    // add (sub) x<dst>, x<t>, #c
                    mut g_kpo_a = ks_reg(d - 1)
                    mut g_kpo_b = c
                    mut g_kpo_i = 1
                    mut g_kpo_op = op
                    mut done = 2
                }
            }
            if op == INS_I64_MUL {
                mut k = 0
                while k < 62 {
                    if c == (1 << k) {
                        // lsl x<dst>, x<t>, #k
                        mut g_kpo_a = ks_reg(d - 1)
                        mut g_kpo_b = k
                        mut g_kpo_op = 100
                        mut done = 2
                        mut k = 62
                    }
                    mut k = k + 1
                }
            }
            if op >= INS_I64_SHL {
                if c < 64 {
                    mut t = ks_reg(d - 1)
                    if op == INS_I64_SHL {
                        // lsl x<dst>, x<t>, #c
                        mut g_kpo_a = t
                        mut g_kpo_b = c
                        mut g_kpo_op = 100
                        mut done = 2
                    } else {
                        // asr (lsr) x<dst>, x<t>, #c
                        if op == INS_I64_SHR {
                            mut r = a64(0x9340FC00 | (c << 16) | (t << 5) | dst)
                        } else {
                            mut r = a64(0xD340FC00 | (c << 16) | (t << 5) | dst)
                        }
                        mut done = 1
                    }
                }
            }
        }
        if done == 0 {
            mut u = ks_reg(d)
            mut t = ks_reg(d - 1)
            if k_is_div(op) == 1 {
                mut r = a64_k_binop(op, dst, t, u)
                mut done = 1
            }
            if done == 0 {
                mut g_kpo_a = t
                mut g_kpo_b = u
                mut g_kpo_op = op
                mut done = 2
            }
        }
        mut r = k_pop()
        mut r = ks_set(d - 1)
        if done == 2 {
            mut g_kpo = 1
        }
        mut r = 1
    }
}

// i64.add of a value and a shift not written yet (g_kpo, lsl): one add
// with the shift in it, not written yet either.  Returns 0, and writes
// nothing, for any other add.
fn k_add_shift() (r: i64)
{
    let d: i64 = 0
    let a: i64 = 0
    let m: i64 = 0
    let sh: i64 = 0
    mut r = 0
    if g_kpo == 1 {
        if g_kpo_op == 100 {
            mut d = g_kd - 1
            mut m = g_kpo_a
            mut sh = g_kpo_b
            mut g_kpo = 0
            mut a = ks_reg(d - 1)
            mut r = k_pop()
            mut r = ks_set(d - 1)
            mut g_kpo = 1
            mut g_kpo_op = 101
            mut g_kpo_a = a
            mut g_kpo_b = m
            mut g_kpo_s = sh
            mut r = 1
        }
    }
}

// op x<dst>, x<t>, x<u> for the two-operand instructions.
fn a64_k_binop(op: i64, dst: i64, t: i64, u: i64) (r: i64)
{
    let ops: i64 = 0
    mut ops = (u << 16) | (t << 5) | dst
    if op == INS_I64_ADD { mut r = a64(0x8B000000 | ops) }
    if op == INS_I64_SUB { mut r = a64(0xCB000000 | ops) }
    if op == INS_I64_MUL { mut r = a64(0x9B007C00 | ops) }
    if op == INS_I64_DIV { mut r = a64(0x9AC00C00 | ops) }
    if op == INS_I64_REM {
        // sdiv x8, x<t>, x<u> ; msub x<dst>, x8, x<u>, x<t>
        mut r = a64(0x9AC00C08 | (u << 16) | (t << 5))
        mut r = a64(0x9B008100 | (u << 16) | (t << 10) | dst)
    }
    if op == INS_I64_DIV_U { mut r = a64(0x9AC00800 | ops) }
    if op == INS_I64_REM_U {
        // the same with udiv
        mut r = a64(0x9AC00808 | (u << 16) | (t << 5))
        mut r = a64(0x9B008100 | (u << 16) | (t << 10) | dst)
    }
    if op == INS_I64_AND { mut r = a64(0x8A000000 | ops) }
    if op == INS_I64_OR { mut r = a64(0xAA000000 | ops) }
    if op == INS_I64_XOR { mut r = a64(0xCA000000 | ops) }
    if op == INS_I64_SHL { mut r = a64(0x9AC02000 | ops) }
    if op == INS_I64_SHR { mut r = a64(0x9AC02800 | ops) }
    if op == INS_I64_SHR_U { mut r = a64(0x9AC02400 | ops) }
    mut r = 0
}

// 1 when op is a two-operand instruction of whole numbers (not a
// comparison).
fn k_is_binary(op: i64) (r: i64)
{
    mut r = 0
    if op >= INS_I64_ADD {
        if op <= INS_I64_REM { mut r = 1 }
    }
    if op >= INS_I64_AND {
        if op <= INS_I64_XOR { mut r = 1 }
    }
    if op >= INS_I64_SHL {
        if op <= INS_I64_SHR_U { mut r = 1 }
    }
    if k_is_div(op) == 1 { mut r = 1 }
}

// 1 for the divisions and remainders, with and without the sign.
fn k_is_div(op: i64) (r: i64)
{
    mut r = 0
    if op == INS_I64_DIV { mut r = 1 }
    if op == INS_I64_REM { mut r = 1 }
    if op == INS_I64_DIV_U { mut r = 1 }
    if op == INS_I64_REM_U { mut r = 1 }
}

// A comparison (32 to 39): it is not written yet (g_kpc), so that a
// branch, a ! or an && can take it as it is.
fn k_compare(op: i64) (r: i64)
{
    let d: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let imm: i64 = 0
    mut r = ks_pend()
    mut d = g_kd - 1
    if d < 1 {
        mut r = fail("the operand stack of the .kernel is empty here")
    } else {
        if g_kpf_d >= d - 1 {
            mut r = ks_cset(g_kpf_d)
        }
        mut imm = ks_imm12(d)
        if imm == 1 {
            mut b = __mem_load(g_ks_cv + d * 8)
        } else {
            mut b = ks_reg(d)
        }
        mut a = ks_reg(d - 1)
        mut r = k_pop()
        mut r = ks_set(d - 1)
        mut g_kpc = 1
        mut g_kpc_a = a
        mut g_kpc_b = b
        mut g_kpc_i = imm
        mut g_kpc_c = k_cond(op)
    }
    mut r = 0
}

// i64.eqz: the opposite of a comparison, or a comparison with 0.
fn k_eqz() (r: i64)
{
    let d: i64 = 0
    let a: i64 = 0
    mut d = g_kd - 1
    if g_kpc == 1 {
        mut g_kpc_c = g_kpc_c ^ 1
    } else {
        if g_kpf_d == d {
            mut g_kpf_c = g_kpf_c ^ 1
        } else {
            mut a = ks_reg(d)
            mut r = ks_set(d)
            mut g_kpc = 1
            mut g_kpc_a = a
            mut g_kpc_b = 0
            mut g_kpc_i = 1
            mut g_kpc_c = 0
        }
    }
    mut r = 0
}

// i64.and of a comparison in the flags (below) and one not written yet
// (the top): ccmp, the result in the flags.  Returns 0, and writes
// nothing, for any other and.
fn k_and_flags() (r: i64)
{
    mut r = 0
    if g_kpc == 1 {
        if g_kpf_d == g_kd - 2 {
            if g_isa == ISA_AARCH64 {
                // ccmp x<a>, x<b> (or #b), #nzcv, <the condition below>
                if g_kpc_i == 1 {
                    if g_kpc_b < 32 {
                        mut r = a64(0xFA400800 | (g_kpc_b << 16) | (g_kpf_c << 12) | (g_kpc_a << 5) | k_nzcv_false(g_kpc_c))
                        mut r = 1
                    }
                } else {
                    mut r = a64(0xFA400000 | (g_kpc_b << 16) | (g_kpf_c << 12) | (g_kpc_a << 5) | k_nzcv_false(g_kpc_c))
                    mut r = 1
                }
            }
            if r == 1 {
                mut g_kpf_c = g_kpc_c
                mut g_kpc = 0
                mut g_kd = g_kd - 1
            }
        }
    }
}

// br_if (81) or br_ifz (82): a comparison goes into a conditional
// branch.  Every entry below the condition goes into its register first.
fn a64_k_brcond(op: i64) (r: i64)
{
    let d: i64 = 0
    let c: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let imm: i64 = 0
    let v: i64 = 0
    let kind: i64 = 0
    mut d = g_kd - 1
    mut kind = 0
    if g_kpc == 1 {
        mut kind = 1
        mut a = g_kpc_a
        mut b = g_kpc_b
        mut imm = g_kpc_i
        mut c = g_kpc_c
        mut g_kpc = 0
    } else {
        if g_kpf_d == d {
            if d >= 0 {
                mut kind = 2
                mut c = g_kpf_c
                mut g_kpf_d = 0 - 1
            }
        }
    }
    if kind == 0 {
        mut v = ks_reg(d)
    }
    mut r = k_pop()
    if kind == 2 {
        // the flags must stay: no other entry is in them (g_kpc is 0
        // and g_kpf_d was d)
        mut r = ks_sync(g_kd)
    } else {
        mut r = ks_sync(g_kd)
    }
    mut r = kern_label_note(g_kd)
    if op == INS_BR_IFZ { mut c = c ^ 1 }
    if kind == 1 {
        mut r = a64_k_cmp(a, b, imm)
    }
    if kind == 0 {
        if op == INS_BR_IF {
            mut r = a64_k_cbr(0xB5000000, g_a, v)
        } else {
            mut r = a64_k_cbr(0xB4000000, g_a, v)
        }
    } else {
        mut r = a64_k_bcond(c, g_a)
    }
    mut r = 0
}

// Write one instruction of a kernel as aarch64 code.
fn a64_k_ins(op: i64) (r: i64)
{
    let done: i64 = 0
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let prev: i64 = 0
    mut done = 0
    mut prev = 0
    // the instructions that take a comparison as it is
    if op >= INS_I64_EQ {
        if op <= INS_I64_LE_U {
            mut r = k_compare(op)
            mut done = 1
        }
    }
    if op == INS_I64_EQZ {
        mut r = k_eqz()
        mut done = 1
    }
    if op == INS_I64_AND {
        mut done = k_and_flags()
    }
    if op == INS_BR_IF {
        mut r = a64_k_brcond(op)
        mut done = 1
    }
    if op == INS_BR_IFZ {
        mut r = a64_k_brcond(op)
        mut done = 1
    }
    if op == INS_POP {
        mut d = g_kd - 1
        if g_kpc == 1 { mut g_kpc = 0 }
        if g_kpo == 1 { mut g_kpo = 0 }
        if g_kpf_d == d { mut g_kpf_d = 0 - 1 }
        mut r = k_pop()
        mut done = 1
    }
    if op == INS_I64_ADD {
        if done == 0 {
            mut done = k_add_shift()
        }
    }
    if op == INS_POP_LOCAL {
        if done == 0 {
            if kslot_kind(g_a) == 0 {
                if g_kvpo == 1 {
                    mut r = kv_po_write(kern_vtreg(g_kvd - 1))
                }
                mut r = ks_cmp()
                mut r = a64_k_pop_local(g_a)
            } else {
                if g_kpo == 1 {
                    mut r = ks_po_write(kern_treg(g_kd - 1))
                    mut r = ks_set(g_kd - 1)
                }
                mut r = ks_cmp()
                mut r = a64_kv_pop_local(g_a)
            }
            mut done = 1
        }
    }
    if done == 0 {
        // a result or a comparison not written yet is written now: its
        // registers may change
        mut r = ks_pend()
    }
    if op == INS_PUSH_I64 {
        mut d = k_push()
        __mem_store(g_ks_ck + d * 8, 1)
        __mem_store(g_ks_cv + d * 8, g_a)
        mut done = 1
    }
    if op == INS_PUSH_NULL {
        // push_null: 0
        mut d = k_push()
        __mem_store(g_ks_ck + d * 8, 1)
        __mem_store(g_ks_cv + d * 8, 0)
        mut done = 1
    }
    if op == INS_PUSH_STR {
        // the string is in the data, after the globals:
        // mov x8, #off ; add x<t>, x19, x8
        mut t = k_push()
        mut r = a64_imm(8, g_glob_n * 8 + g_a)
        mut r = a64(0x8B080260 | t)
        mut done = 1
    }
    if op == INS_PUSH_LOCAL {
        if kslot_kind(g_a) == 0 {
            mut r = a64_k_push_local(g_a)
        } else {
            mut r = a64_kv_push_local(g_a)
        }
        mut done = 1
    }
    if op == INS_PUSH_GLOBAL {
        mut t = k_push()
        if g_a < 4096 {
            // ldr x<t>, [x19, #8 * slot]
            mut r = a64(0xF9400260 | (g_a << 10) | t)
        } else {
            // mov x8, #(8 * slot) ; ldr x<t>, [x19, x8]
            mut r = a64_imm(8, g_a * 8)
            mut r = a64(0xF8686A60 | t)
        }
        mut done = 1
    }
    if op == INS_POP_GLOBAL {
        mut t = ks_reg(g_kd - 1)
        if g_a < 4096 {
            mut r = a64(0xF9000260 | (g_a << 10) | t)
        } else {
            mut r = a64_imm(8, g_a * 8)
            mut r = a64(0xF8286A60 | t)
        }
        mut r = k_pop()
        mut done = 1
    }
    if op == INS_I64_NEG {
        // neg x<t>, x<u>
        mut d = g_kd - 1
        mut u = ks_reg(d)
        mut t = kern_treg(d)
        mut r = a64(0xCB0003E0 | (u << 16) | t)
        mut r = ks_set(d)
        mut done = 1
    }
    if op == INS_BR {
        mut r = ks_sync(g_kd)
        mut r = kern_label_note(g_kd)
        mut r = a64_branch(0x14000000, g_a)
        mut prev = 1
        mut done = 1
    }
    if op == INS_RET {
        mut r = ks_flags()
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut r = a64_mov(0, t)
        mut r = a64_k_return()
        mut prev = 1
        mut done = 1
    }
    if op == INS_RET2 {
        // ret2: the first result in x0, the second in x1
        mut r = ks_flags()
        mut u = ks_reg(g_kd - 1)
        mut t = ks_reg(g_kd - 2)
        mut r = k_pop()
        mut r = k_pop()
        mut r = a64_mov(0, t)
        mut r = a64_mov(1, u)
        mut r = a64_k_return()
        mut prev = 1
        mut done = 1
    }
    if op == INS_CALL_BUILTIN {
        mut r = a64_k_builtin()
        mut done = 1
    }
    if mem_type(op) >= 0 {
        mut r = a64_k_memory(op)
        mut done = 1
    }
    if op >= INS_F32X8_SPLAT {
        mut r = a64_kv_ins(op)
        mut done = 1
    }
    if done == 0 {
        mut done = a64_k_binary(op)
    }
    if done == 0 {
        mut r = fail("a .kernel has no calls, system calls or coroutines")
    }
    mut g_kprev = prev
    mut r = 0
}

// Write one vector instruction of a kernel as NEON code.  A vector of
// the stack at depth k is the pair v(2k), v(2k + 1): lanes 0 to 3, then 4
// to 7.  An operand may still be a vector local (kv_reg).
fn a64_kv_ins(op: i64) (r: i64)
{
    let t: i64 = 0
    let p: i64 = 0
    let q: i64 = 0
    let h: i64 = 0
    let b: i64 = 0
    let s: i64 = 0
    if op == INS_F32X8_SPLAT {
        // f32x8.splat: fmov d30, x<t> ; fcvt s30, d30 ;
        // dup v<p>.4s, v30.s[0] ; mov v<p+1>, v<p>
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = a64(0x9E67001E | (t << 5))
        mut r = a64(0x1E6243DE)
        mut r = a64(0x4E0407C0 | p)
        mut r = a64_vmov(p + 1, p)
    }
    if op == INS_F32X8_LOAD {
        // f32x8.load: ldp q<p>, q<p+1>, [x<t>, #off]
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = a64_k_qpair(1, p, t, g_a)
        mut r = a64_kv_loaded(1, p)
    }
    if op == INS_F32X8_LOAD_BF16 {
        // f32x8.load_bf16: ldr q30, [x<t>, #off] ;
        // shll v<p>.4s, v30.4h, #16 ; shll2 v<p+1>.4s, v30.8h, #16
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut b = t
        mut h = g_a
        if (h & 15) != 0 { mut b = 99 }
        if h < 0 { mut b = 99 }
        if h > 65520 { mut b = 99 }
        if b == 99 {
            mut r = a64_imm(8, h)
            mut r = a64(0x8B080008 | (t << 5))
            mut b = 8
            mut h = 0
        }
        mut r = a64(0x3DC0001E | ((h / 16) << 10) | (b << 5))
        mut r = a64(0x2E613BC0 | p)
        mut r = a64(0x6E613BC0 | (p + 1))
        mut r = a64_kv_loaded(2, p)
    }
    if op == INS_F32X8_STORE {
        // f32x8.store: stp q<p>, q<p+1>, [x<t>, #off]
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut r = a64_k_qpair(0, p, t, g_a)
    }
    if op >= INS_F32X8_ADD {
        if op <= INS_F32X8_DIV {
            // fadd, fsub, fmul or fdiv v<p>.4s, v<s>.4s, v<q>.4s, both
            // halves
            mut q = kv_reg(g_kvd - 1)
            mut s = kv_reg(g_kvd - 2)
            mut r = kv_pop()
            __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
            mut g_kvpo = 1
            mut g_kvpo_op = op
            mut g_kvpo_a = s
            mut g_kvpo_b = q
        }
    }
    if op >= INS_F32X8_MIN {
        if op <= INS_F32X8_MAX {
            // min(a, b) is a < b ? a : b, max(a, b) is a > b ? a : b (the
            // rule of x86 minps and maxps, NaN and signed zeros too):
            // fcmgt v28.4s, ... ; bif v<p>.16b, v<q>.16b, v28.16b
            mut q = kv_reg(g_kvd - 1)
            mut p = kv_own(g_kvd - 2)
            mut r = kv_pop()
            mut h = 0
            while h < 2 {
                if op == INS_F32X8_MIN {
                    mut r = a64(0x6EA0E41C | ((p + h) << 16) | ((q + h) << 5))
                } else {
                    mut r = a64(0x6EA0E41C | ((q + h) << 16) | ((p + h) << 5))
                }
                mut r = a64(0x6EFC1C00 | ((q + h) << 5) | (p + h))
                mut h = h + 1
            }
        }
    }
    if op == INS_F32X8_SQRT {
        // fsqrt v<p>.4s, v<s>.4s, both halves
        mut s = kv_reg(g_kvd - 1)
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
        mut r = a64(0x6EA1F800 | (s << 5) | p)
        mut r = a64(0x6EA1F800 | ((s + 1) << 5) | (p + 1))
    }
    if op == INS_I8X32_LOAD {
        // i8x32.load: ldp q<p>, q<p+1>, [x<t>, #off]
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = a64_k_qpair(1, p, t, g_a)
        mut r = a64_kv_loaded(1, p)
    }
    if op >= INS_I8X32_DOT4 {
        if op <= INS_I32X8_SUB || op == INS_I32X8_XOR {
            // i8x32.dot4, i32x8.hadd, i32x8.add, i32x8.sub, i32x8.xor:
            // written by a64_kv_po_write, into the local that takes the result when
            // the next instruction stores it (as f32x8.add)
            mut q = kv_reg(g_kvd - 1)
            mut s = kv_reg(g_kvd - 2)
            mut r = kv_pop()
            __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
            mut g_kvpo = 1
            mut g_kvpo_op = op
            mut g_kvpo_a = s
            mut g_kvpo_b = q
        }
    }
    if op == INS_I32X8_SPLAT {
        // i32x8.splat: dup v<p>.4s, w<t> ; mov v<p+1>, v<p>
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = a64(0x4E040C00 | (t << 5) | p)
        mut r = a64_vmov(p + 1, p)
    }
    if op == INS_I32X8_SUM {
        // i32x8.sum: the lanes added in 32 bits, the sign extended:
        // add v30.4s, v<p>.4s, v<p+1>.4s ; addv s30, v30.4s ;
        // smov x<t>, v30.s[0]
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = k_push()
        mut r = a64(0x4EA0841E | ((p + 1) << 16) | (p << 5))
        mut r = a64(0x4EB1BBDE)
        mut r = a64(0x4E042FC0 | t)
    }
    if op >= INS_I32X8_TO_F32 {
        if op <= INS_F32X8_TO_I32 || op == INS_I32X8_ROTL {
            // i32x8.to_f32, f32x8.to_i32, i32x8.rotl: written by
            // a64_kv_po_write
            mut g_kvpo_i = g_a
            mut s = kv_reg(g_kvd - 1)
            __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
            mut g_kvpo = 1
            mut g_kvpo_op = op
            mut g_kvpo_a = s
            mut g_kvpo_b = s
        }
    }
    if op == INS_F32X8_SUM {
        // f32x8.sum, folded in halves: lane j gets lane j + 4, then
        // j + 2, then j + 1.  fadd v30.4s, v<p>.4s, v<p+1>.4s ;
        // ext v31.16b, v30.16b, v30.16b, #8 ; fadd v30.4s, v30.4s, v31.4s ;
        // faddp s30, v30.2s ; fcvt d30, s30 ; fmov x<t>, d30
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = k_push()
        mut r = a64(0x4E20D41E | ((p + 1) << 16) | (p << 5))
        mut r = a64(0x6E1E43DF)
        mut r = a64(0x4E3FD7DE)
        mut r = a64(0x7E30DBDE)
        mut r = a64(0x1E22C3DE)
        mut r = a64(0x9E6603C0 | t)
    }
    if op == INS_F32X8_HMAX {
        // f32x8.hmax, folded in halves like the sum, the lane with the
        // higher place taking the place of the lower one when it is
        // greater (as the maximum of vec_max_f32): mov v30, v<p> ;
        // fcmgt v28.4s, v<p+1>.4s, v30.4s ; bit v30, v<p+1>, v28 ;
        // ext v31, v30, v30, #8 ; fcmgt v28, v31, v30 ; bit v30, v31, v28 ;
        // ext v31, v30, v30, #4 ; fcmgt ; bit ; fcvt d30, s30 ;
        // fmov x<t>, d30
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = k_push()
        mut r = a64_vmov(30, p)
        mut r = a64(0x6EBEE41C | ((p + 1) << 5))
        mut r = a64(0x6EBC1C1E | ((p + 1) << 5))
        mut r = a64(0x6E1E43DF)
        mut r = a64(0x6EBEE7FC)
        mut r = a64(0x6EBC1FFE)
        mut r = a64(0x6E1E23DF)
        mut r = a64(0x6EBEE7FC)
        mut r = a64(0x6EBC1FFE)
        mut r = a64(0x1E22C3DE)
        mut r = a64(0x9E6603C0 | t)
    }
    mut r = 0
}

// --- x86-64 ---
//
// The registers: the operand stack of whole numbers in rax, rcx, rdx,
// rsi, rdi and r8 (depth 0 to 5), the scalar locals in r9, r10, r12,
// r13, r14 and r15, r11 scratch.  rbx keeps the data, rbp the frame.  In
// the SSE2 body (g_kavx 0) a vector is two xmm registers, lanes 0 to 3
// and 4 to 7: the vector stack in xmm0 to xmm5 (depth 0 to 2), the
// vector locals in xmm6 to xmm13; in the AVX2 body (g_kavx 1) a vector
// is one ymm register: the vector stack in ymm0 to ymm2, the vector
// locals in ymm3 to ymm13.  xmm14 and xmm15 are scratch.
//
// The frame: rbp - 8 the caller's rbx, rbp - 16 to rbp - 40 the caller's
// r12 to r15, and local slot n, 32 bytes, at rbp - 96 - 32 * n.  The
// arguments lie above the return address as for every function.
//
// With --simd=auto a kernel has both bodies, the SSE2 one first, and its
// entry picks one by the word of the processor check, as the vector
// kernels do (x64_vk_routine): the lines of the kernel are read twice
// (do_endfunc), and g_fn_kb2 keeps, by the function number of the first
// body, the code offset of the second.
//
// Almost every instruction of whole numbers on x86-64 changes the flags,
// so a value in the flags goes into its register (x64_k_clobber) before
// one of those is written; mov, lea and the vector instructions leave
// the flags alone.

// The register of the k-th scalar local, -1 when it lives in the frame.
fn x64_k_sreg(k: i64) (r: i64)
{
    mut r = 0 - 1
    if k < 2 { mut r = 9 + k }
    if k >= 2 {
        if k < 6 { mut r = 10 + k }
    }
}

// The first register of the k-th vector local, -1 when it lives in the
// frame.
fn x64_k_vreg(k: i64) (r: i64)
{
    mut r = 0 - 1
    if g_kavx == 1 {
        if k < 11 { mut r = 3 + k }
    } else {
        if k < 4 { mut r = 6 + 2 * k }
    }
}

// The register of the scalar entry at depth d: rax, rcx, rdx, rsi, rdi,
// r8.
fn x64_k_treg(d: i64) (r: i64)
{
    mut r = d
    if d >= 3 { mut r = d + 3 }
}

// The first register of the vector entry at depth d.
fn x64_k_vtreg(d: i64) (r: i64)
{
    mut r = 2 * d
    if g_kavx == 1 { mut r = d }
}

// The place of local slot in the frame, from rbp.
fn x64_kslot_off(slot: i64) (r: i64)
{
    mut r = 0 - (96 + 32 * slot)
    if g_kreg == 1 { mut r = 0 - kreg_loff(slot) }
}

// The bytes the body takes below the saved rbx: r12 to r15 and the slots
// (known from phase 1; phase 1 itself uses no slots).
fn x64_k_frame() (r: i64)
{
    let n: i64 = 0
    mut n = 0
    if g_emit == 1 {
        mut n = __mem_load(g_fn_slots + g_scope * 8)
    }
    mut r = 56 + 32 * n
}

// The value in the flags into its register: an instruction that changes
// the flags comes next.
fn x64_k_clobber() (r: i64)
{
    if g_kpf_d >= 0 {
        mut r = ks_cset(g_kpf_d)
    }
    mut r = 0
}

// The condition code of x86-64 (the low 4 bits of jcc and setcc) for
// the aarch64 condition c (k_cond).
fn x64_cc(c: i64) (r: i64)
{
    mut r = 4
    if c == 1 { mut r = 5 }
    if c == 2 { mut r = 3 }
    if c == 3 { mut r = 2 }
    if c == 8 { mut r = 7 }
    if c == 9 { mut r = 6 }
    if c == 10 { mut r = 13 }
    if c == 11 { mut r = 12 }
    if c == 12 { mut r = 15 }
    if c == 13 { mut r = 14 }
}

// The REX prefix with REX.W w and the high bits of reg, index and base,
// when it has one of them or force is 1 (a byte register 4 to 7).
fn x64_k_rex(w: i64, reg: i64, idx: i64, base: i64, force: i64) (r: i64)
{
    let v: i64 = 0
    mut v = 0x40 | (w << 3) | (((reg >> 3) & 1) << 2) | (((idx >> 3) & 1) << 1) | ((base >> 3) & 1)
    if v != 0x40 {
        mut r = code8(v)
    } else {
        if force == 1 { mut r = code8(v) }
    }
    mut r = 0
}

// 1 for the byte registers that need a REX prefix (spl to dil).
fn x64_k_low8(reg: i64) (r: i64)
{
    mut r = 0
    if reg >= 4 {
        if reg < 8 { mut r = 1 }
    }
}

// An instruction on two registers: prefix pfx (0 for none), REX
// (w: 1 for REX.W, 2 for byte registers), the n bytes of v, ModRM with
// reg and rm.
fn x64_k_rr(pfx: i64, w: i64, n: i64, v: i64, reg: i64, rm: i64) (r: i64)
{
    let force: i64 = 0
    let ww: i64 = 0
    mut ww = w
    mut force = 0
    if w == 2 {
        mut ww = 0
        mut force = x64_k_low8(reg) | x64_k_low8(rm)
    }
    if pfx != 0 { mut r = code8(pfx) }
    mut r = x64_k_rex(ww, reg, 0, rm, force)
    mut r = xb(n, v)
    mut r = code8(0xC0 | ((reg & 7) << 3) | (rm & 7))
}

// ModRM (and SIB) and the displacement of [base + disp].
fn x64_k_modrm_mem(reg: i64, base: i64, disp: i64) (r: i64)
{
    let md: i64 = 0
    mut md = 2
    if disp >= 0 - 128 {
        if disp <= 127 { mut md = 1 }
    }
    if disp == 0 {
        if (base & 7) != 5 { mut md = 0 }
    }
    mut r = code8((md << 6) | ((reg & 7) << 3) | (base & 7))
    if (base & 7) == 4 { mut r = code8(0x24) }
    if md == 1 { mut r = code8(disp & 255) }
    if md == 2 { mut r = code32(disp) }
}

// An instruction with a register and the memory at [base + disp] (see
// x64_k_rr; w 2 is a byte register in reg).
fn x64_k_rm(pfx: i64, w: i64, n: i64, v: i64, reg: i64, base: i64, disp: i64) (r: i64)
{
    let force: i64 = 0
    let ww: i64 = 0
    mut ww = w
    mut force = 0
    if w == 2 {
        mut ww = 0
        mut force = x64_k_low8(reg)
    }
    if pfx != 0 { mut r = code8(pfx) }
    mut r = x64_k_rex(ww, reg, 0, base, force)
    mut r = xb(n, v)
    mut r = x64_k_modrm_mem(reg, base, disp)
}

// lea dst, [base + idx * 2^sh + disp] (idx -1: none).
fn x64_k_lea(dst: i64, base: i64, idx: i64, sh: i64, disp: i64) (r: i64)
{
    let md: i64 = 0
    if idx < 0 {
        mut r = x64_k_rm(0, 1, 1, 0x8D, dst, base, disp)
    } else {
        mut md = 2
        if disp >= 0 - 128 {
            if disp <= 127 { mut md = 1 }
        }
        if disp == 0 {
            if (base & 7) != 5 { mut md = 0 }
        }
        mut r = x64_k_rex(1, dst, idx, base, 0)
        mut r = code8(0x8D)
        mut r = code8((md << 6) | ((dst & 7) << 3) | 4)
        mut r = code8((sh << 6) | ((idx & 7) << 3) | (base & 7))
        if md == 1 { mut r = code8(disp & 255) }
        if md == 2 { mut r = code32(disp) }
    }
}

// The three bytes of a VEX prefix: map mm (1 0F, 2 0F38, 3 0F3A), W w,
// the register vv (-1 for none), length l (0 for 128 bits, 1 for 256),
// pp (0 none, 1 66, 2 F3, 3 F2) and the high bits of reg, index and
// base.
fn x64_k_vexp(mm: i64, w: i64, vv: i64, l: i64, pp: i64, reg: i64, idx: i64, base: i64) (r: i64)
{
    let v: i64 = 0
    // vvvv holds the register inverted, 1111 when there is none
    mut v = 0
    if vv >= 0 { mut v = vv }
    mut r = code8(0xC4)
    mut r = code8(((((reg >> 3) & 1) ^ 1) << 7) | ((((idx >> 3) & 1) ^ 1) << 6) | ((((base >> 3) & 1) ^ 1) << 5) | mm)
    mut r = code8((w << 7) | (((v ^ 15) & 15) << 3) | (l << 2) | pp)
}

// A VEX instruction on registers.
fn x64_k_vrr(mm: i64, pp: i64, w: i64, l: i64, op: i64, reg: i64, vv: i64, rm: i64) (r: i64)
{
    mut r = x64_k_vexp(mm, w, vv, l, pp, reg, 0, rm)
    mut r = code8(op)
    mut r = code8(0xC0 | ((reg & 7) << 3) | (rm & 7))
}

// A VEX instruction with the memory at [base + disp].
fn x64_k_vrm(mm: i64, pp: i64, w: i64, l: i64, op: i64, reg: i64, vv: i64, base: i64, disp: i64) (r: i64)
{
    mut r = x64_k_vexp(mm, w, vv, l, pp, reg, 0, base)
    mut r = code8(op)
    mut r = x64_k_modrm_mem(reg, base, disp)
}

// The pp of VEX for the prefix pfx of an SSE instruction.
fn x64_k_pp(pfx: i64) (r: i64)
{
    mut r = 0
    if pfx == 0x66 { mut r = 1 }
    if pfx == 0xF3 { mut r = 2 }
    if pfx == 0xF2 { mut r = 3 }
}

// The SSE instruction 0F op (prefix pfx, REX.W w) on registers reg and
// rm: as it is in the SSE2 body, its VEX form of 128 bits in the AVX2
// body, where vv is the first source (-1 for none; the destination for
// an instruction that keeps the rest of it).
fn x64_k_sse(pfx: i64, w: i64, op: i64, reg: i64, rm: i64, vv: i64) (r: i64)
{
    if g_kavx == 1 {
        mut r = x64_k_vrr(1, x64_k_pp(pfx), w, 0, op, reg, vv, rm)
    } else {
        mut r = x64_k_rr(pfx, w, 2, 0x0F00 | op, reg, rm)
    }
}

// The same with the memory at [base + disp].
fn x64_k_ssem(pfx: i64, w: i64, op: i64, reg: i64, base: i64, disp: i64, vv: i64) (r: i64)
{
    if g_kavx == 1 {
        mut r = x64_k_vrm(1, x64_k_pp(pfx), w, 0, op, reg, vv, base, disp)
    } else {
        mut r = x64_k_rm(pfx, w, 2, 0x0F00 | op, reg, base, disp)
    }
}

// movq xmm<x>, r<g> and movq r<g>, xmm<x>.
fn x64_k_movq_to(x: i64, g: i64) (r: i64)
{
    mut r = x64_k_sse(0x66, 1, 0x6E, x, g, 0 - 1)
}

fn x64_k_movq_from(g: i64, x: i64) (r: i64)
{
    mut r = x64_k_sse(0x66, 1, 0x7E, x, g, 0 - 1)
}

// mov d, n (64 bits).
fn x64_k_mov(d: i64, n: i64) (r: i64)
{
    if d != n {
        mut r = x64_k_rr(0, 1, 1, 0x89, n, d)
    }
    mut r = 0
}

// mov d, v: a constant, by the shortest mov (no flags change).
fn x64_k_imm(d: i64, v: i64) (r: i64)
{
    let small: i64 = 0
    mut small = 0
    if v >= 0 {
        if v <= 4294967295 { mut small = 1 }
    }
    if small == 1 {
        // mov r32, imm32
        mut r = x64_k_rex(0, 0, 0, d, 0)
        mut r = code8(0xB8 | (d & 7))
        mut r = code32(v)
    } else {
        let neg32: i64 = 0
        mut neg32 = 0
        if v < 0 {
            if v >= 0 - 2147483648 { mut neg32 = 1 }
        }
        if neg32 == 1 {
            // mov r/m64, imm32 (sign-extended)
            mut r = x64_k_rex(1, 0, 0, d, 0)
            mut r = code8(0xC7)
            mut r = code8(0xC0 | (d & 7))
            mut r = code32(v)
        } else {
            // mov r64, imm64
            mut r = x64_k_rex(1, 0, 0, d, 0)
            mut r = code8(0xB8 | (d & 7))
            mut r = code64(v)
        }
    }
    mut r = 0
}

// The vector at register n into register d (both of a pair in the SSE2
// body).
fn x64_kv_mov(d: i64, n: i64) (r: i64)
{
    if d != n {
        if g_kavx == 1 {
            // vmovaps ymm<d>, ymm<n>
            mut r = x64_k_vrr(1, 0, 0, 1, 0x28, d, 0 - 1, n)
        } else {
            // movaps xmm<d>, xmm<n> ; movaps xmm<d+1>, xmm<n+1>
            mut r = x64_k_rr(0, 0, 2, 0x0F28, d, n)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, d + 1, n + 1)
        }
    }
    mut r = 0
}

// cmp a, b, or cmp a, #b when imm is 1.
fn x64_k_cmp(a: i64, b: i64, imm: i64) (r: i64)
{
    if imm == 1 {
        if b < 128 {
            // cmp r/m64, imm8
            mut r = x64_k_rr(0, 1, 1, 0x83, 7, a)
            mut r = code8(b)
        } else {
            mut r = x64_k_rr(0, 1, 1, 0x81, 7, a)
            mut r = code32(b)
        }
    } else {
        mut r = x64_k_rr(0, 1, 1, 0x39, b, a)
    }
}

// setcc d8 ; movzx d32, d8 (no flags change).
fn x64_k_cset(d: i64, c: i64) (r: i64)
{
    mut r = x64_k_rr(0, 2, 2, 0x0F90 | x64_cc(c), 0, d)
    mut r = x64_k_rr(0, 2, 2, 0x0FB6, d, d)
}

// jcc rel32 or jmp rel32 to the code offset target.
fn x64_k_jcc(c: i64, target: i64) (r: i64)
{
    mut r = code8(0x0F)
    mut r = code8(0x80 | x64_cc(c))
    mut r = x64_rel32(target)
}

fn x64_k_jmp(target: i64) (r: i64)
{
    mut r = code8(0xE9)
    mut r = x64_rel32(target)
}

// The start of a kernel.  The entry: push rbp ; mov rbp, rsp ; push rbx ;
// lea rbx, [rip + data], then with two bodies the choice between them;
// the start of a body: room for r12 to r15 and the slots, r12 to r15
// saved, the slots and the scalar locals 0.
fn x64_k_begin() (r: i64)
{
    let word: i64 = 0
    if g_kb_body < 2 {
        mut g_kavx = 0
        if g_simd == 2 { mut g_kavx = 1 }
        mut r = xb(5, 0x554889E553)
        mut r = xb(3, 0x488D1D)
        mut r = reloc(2, 0)
        mut r = code32(0)
        if g_simd == 0 {
            // start: mov eax, [rbx + word] ; cmp eax, 2 ; je avx2 ;
            // cmp eax, 1 ; je sse2 ; call check ; mov [rbx + word], eax ;
            // jmp start ; sse2: (the SSE2 body) ; avx2: (the AVX2 body)
            mut g_vk_word = 1
            mut g_kb_body = 1
            mut g_kb_scope1 = g_scope
            mut g_kb_pos = g_pos
            mut g_kb_line = g_line
            mut g_kb_err = g_errors
            mut word = vk_word_off()
            mut r = xb(2, 0x8B83)
            mut r = code32(word)
            mut r = xb(3, 0x83F802)
            mut r = xb(2, 0x0F84)
            mut r = x64_rel32(__mem_load(g_fn_kb2 + g_scope * 8))
            mut r = xb(3, 0x83F801)
            mut r = xb(2, 0x740D)
            mut r = code8(0xE8)
            mut r = x64_rel32(g_vk_cpu_off)
            mut r = xb(2, 0x8983)
            mut r = code32(word)
            mut r = xb(2, 0xEBDF)
        }
    }
    // sub rsp, frame
    mut r = xb(3, 0x4881EC)
    mut r = code32(x64_k_frame())
    // mov [rbp - 16], r12 ; mov [rbp - 24], r13 ; mov [rbp - 32], r14 ;
    // mov [rbp - 40], r15
    mut r = xb(4, 0x4C8965F0)
    mut r = xb(4, 0x4C896DE8)
    mut r = xb(4, 0x4C8975E0)
    mut r = xb(4, 0x4C897DD8)
    // the slots: mov rdi, rsp ; xor eax, eax ; mov ecx, words ; rep stosq
    mut r = xb(5, 0x4889E731C0)
    mut r = code8(0xB9)
    mut r = code32((x64_k_frame() - 56) / 8)
    mut r = xb(3, 0xF348AB)
    // xor r8d, r8d ; xor r9d, r9d ; xor r10d, r10d ; xor r12d, r12d ;
    // xor r13d, r13d ; xor r14d, r14d ; xor r15d, r15d
    mut r = xb(3, 0x4531C0)
    mut r = xb(3, 0x4531C9)
    mut r = xb(3, 0x4531D2)
    mut r = xb(3, 0x4531E4)
    mut r = xb(3, 0x4531ED)
    mut r = xb(3, 0x4531F6)
    mut r = xb(3, 0x4531FF)
    mut r = 0
}

// The return of a kernel, its result in rax (and rdx): r12 to r15 back,
// (vzeroupper in the AVX2 body,) then the end of a function.
fn x64_k_return() (r: i64)
{
    if g_kreg == 1 {
        mut r = x64_r_return()
    } else {
    // mov r12, [rbp - 16] ; mov r13, [rbp - 24] ; mov r14, [rbp - 32] ;
    // mov r15, [rbp - 40]
    mut r = xb(4, 0x4C8B65F0)
    mut r = xb(4, 0x4C8B6DE8)
    mut r = xb(4, 0x4C8B75E0)
    mut r = xb(4, 0x4C8B7DD8)
    if g_kavx == 1 {
        mut r = xb(3, 0xC5F877)
    }
    mut r = x64_epilogue()
    }
    mut r = 0
}

// "param" in a kernel: argument number index from the caller's stack
// into its local.
fn x64_k_param(index: i64) (r: i64)
{
    let np: i64 = 0
    let off: i64 = 0
    let reg: i64 = 0
    mut np = param_count()
    if np <= index {
        mut np = index + 1
    }
    mut off = 16 + 8 * (np - 1 - index)
    mut reg = kslot_reg(index)
    if reg >= 0 {
        // mov r<reg>, [rbp + off]
        mut r = x64_k_rm(0, 1, 1, 0x8B, reg, 5, off)
    } else {
        // mov r11, [rbp + off] ; mov [rbp + slot], r11
        mut r = x64_k_rm(0, 1, 1, 0x8B, 11, 5, off)
        mut r = x64_k_rm(0, 1, 1, 0x89, 11, 5, x64_kslot_off(index))
    }
    mut r = 0
}

// dst = t op u for the two-operand instructions of whole numbers.
fn x64_k_binop(op: i64, dst: i64, t: i64, u: i64) (r: i64)
{
    let opc: i64 = 0
    let comm: i64 = 0
    mut r = x64_k_clobber()
    // add, or, and, xor r/m64, r64 (the commutative ones), and sub
    mut opc = 0
    mut comm = 1
    if op == INS_I64_ADD { mut opc = 0x01 }
    if op == INS_I64_OR { mut opc = 0x09 }
    if op == INS_I64_AND { mut opc = 0x21 }
    if op == INS_I64_XOR { mut opc = 0x31 }
    if op == INS_I64_SUB {
        mut opc = 0x29
        mut comm = 0
    }
    if opc != 0 {
        if dst == t {
            mut r = x64_k_rr(0, 1, 1, opc, u, dst)
        } else {
            if dst == u {
                if comm == 1 {
                    mut r = x64_k_rr(0, 1, 1, opc, t, dst)
                } else {
                    // mov r11, t ; sub r11, u ; mov dst, r11
                    mut r = x64_k_mov(11, t)
                    mut r = x64_k_rr(0, 1, 1, opc, u, 11)
                    mut r = x64_k_mov(dst, 11)
                }
            } else {
                if op == INS_I64_ADD {
                    // lea dst, [t + u]
                    mut r = x64_k_lea(dst, t, u, 0, 0)
                } else {
                    mut r = x64_k_mov(dst, t)
                    mut r = x64_k_rr(0, 1, 1, opc, u, dst)
                }
            }
        }
    }
    if op == INS_I64_MUL {
        // imul dst, src
        if dst == t {
            mut r = x64_k_rr(0, 1, 2, 0x0FAF, dst, u)
        } else {
            if dst == u {
                mut r = x64_k_rr(0, 1, 2, 0x0FAF, dst, t)
            } else {
                mut r = x64_k_mov(dst, t)
                mut r = x64_k_rr(0, 1, 2, 0x0FAF, dst, u)
            }
        }
    }
    if op >= INS_I64_SHL {
        if op <= INS_I64_SHR_U {
            // the count in cl: mov r11, t ; (push rcx ; mov rcx, u ;)
            // shl (sar, shr) r11, cl ; (pop rcx ;) mov dst, r11
            mut r = x64_k_mov(11, t)
            if u != 1 {
                mut r = code8(0x51)
                mut r = x64_k_mov(1, u)
            }
            if op == INS_I64_SHL { mut r = x64_k_rr(0, 1, 1, 0xD3, 4, 11) }
            if op == INS_I64_SHR { mut r = x64_k_rr(0, 1, 1, 0xD3, 7, 11) }
            if op == INS_I64_SHR_U { mut r = x64_k_rr(0, 1, 1, 0xD3, 5, 11) }
            if u != 1 {
                mut r = code8(0x59)
            }
            mut r = x64_k_mov(dst, 11)
        }
    }
    if k_is_div(op) == 1 {
        // mov r11, u ; push rax ; push rdx ; mov rax, t ; idiv r11
        // (x64_idiv; or xor edx, edx ; div r11) ; mov r11, rax (rdx) ;
        // pop rdx ; pop rax ; mov dst, r11
        mut r = x64_k_mov(11, u)
        mut r = xb(2, 0x5052)
        mut r = x64_k_mov(0, t)
        if op <= INS_I64_REM {
            mut r = x64_idiv(11)
        } else {
            mut r = xb(2, 0x31D2)
            mut r = xb(3, 0x49F7F3)
        }
        if op == INS_I64_DIV { mut r = x64_k_mov(11, 0) }
        if op == INS_I64_DIV_U { mut r = x64_k_mov(11, 0) }
        if op == INS_I64_REM { mut r = x64_k_mov(11, 2) }
        if op == INS_I64_REM_U { mut r = x64_k_mov(11, 2) }
        mut r = xb(2, 0x5A58)
        mut r = x64_k_mov(dst, 11)
    }
    mut r = 0
}

// The result not written yet (g_kpo) into register dst.
fn x64_k_po_write(dst: i64) (r: i64)
{
    let op: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut op = g_kpo_op
    mut a = g_kpo_a
    mut b = g_kpo_b
    if op == 100 {
        // mov dst, a ; shl dst, b
        mut r = x64_k_clobber()
        mut r = x64_k_mov(dst, a)
        mut r = x64_k_rr(0, 1, 1, 0xC1, 4, dst)
        mut r = code8(b)
    }
    if op == 101 {
        if g_kpo_s <= 3 {
            // lea dst, [a + b * 2^s]
            mut r = x64_k_lea(dst, a, b, g_kpo_s, 0)
        } else {
            // mov r11, b ; shl r11, s ; lea dst, [a + r11]
            mut r = x64_k_clobber()
            mut r = x64_k_mov(11, b)
            mut r = x64_k_rr(0, 1, 1, 0xC1, 4, 11)
            mut r = code8(g_kpo_s)
            mut r = x64_k_lea(dst, a, 11, 0, 0)
        }
    }
    if op < 100 {
        if g_kpo_i == 1 {
            // lea dst, [a + b] (or a - b)
            if op == INS_I64_ADD {
                mut r = x64_k_lea(dst, a, 0 - 1, 0, b)
            } else {
                mut r = x64_k_lea(dst, a, 0 - 1, 0, 0 - b)
            }
        } else {
            mut r = x64_k_binop(op, dst, a, b)
        }
    }
    mut r = 0
}

// The vector result not written yet (g_kvpo) into the registers from
// dst on: addps, subps, mulps, divps, paddd, psubd or pxor, or the
// instructions of i32x8.rotl.
fn x64_kv_po_write(dst: i64) (r: i64)
{
    let opc: i64 = 0
    let s: i64 = 0
    let q: i64 = 0
    let h: i64 = 0
    let d: i64 = 0
    mut s = g_kvpo_a
    mut q = g_kvpo_b
    if g_kvpo_op == INS_F32X8_ADD { mut opc = 0x58 }
    if g_kvpo_op == INS_F32X8_SUB { mut opc = 0x5C }
    if g_kvpo_op == INS_F32X8_MUL { mut opc = 0x59 }
    if g_kvpo_op == INS_F32X8_DIV { mut opc = 0x5E }
    let pfx: i64 = 0
    if g_kvpo_op >= INS_I32X8_ADD {
        mut pfx = 0x66
        if g_kvpo_op == INS_I32X8_ADD { mut opc = 0xFE }
        if g_kvpo_op == INS_I32X8_SUB { mut opc = 0xFA }
        if g_kvpo_op == INS_I32X8_XOR { mut opc = 0xEF }
    }
    if g_kvpo_op == INS_I32X8_ROTL {
        mut r = x64_kv_rotl(dst, s, g_kvpo_i)
    } else {
    if g_kavx == 1 {
        // vop ymm<dst>, ymm<s>, ymm<q>
        mut r = x64_k_vrr(1, x64_k_pp(pfx), 0, 1, opc, dst, s, q)
    } else {
        mut h = 0
        while h < 2 {
            mut d = dst + h
            if d == s + h {
                mut r = x64_k_rr(pfx, 0, 2, 0x0F00 | opc, d, q + h)
            } else {
                if d == q + h {
                    // movaps xmm14, s ; op xmm14, q ; movaps d, xmm14
                    mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, s + h)
                    mut r = x64_k_rr(pfx, 0, 2, 0x0F00 | opc, 14, q + h)
                    mut r = x64_k_rr(0, 0, 2, 0x0F28, d, 14)
                } else {
                    mut r = x64_k_rr(0, 0, 2, 0x0F28, d, s + h)
                    mut r = x64_k_rr(pfx, 0, 2, 0x0F00 | opc, d, q + h)
                }
            }
            mut h = h + 1
        }
    }
    }
    mut r = 0
}

// i32x8.rotl: the bits of every lane of the vector s turned left by k,
// into dst.
fn x64_kv_rotl(dst: i64, s: i64, k: i64) (r: i64)
{
    let h: i64 = 0
    if g_kavx == 1 {
        if k == 16 {
            // vpshuflw (vpshufhw) ymm<dst>: the two halves of each lane
            mut r = x64_k_vrr(1, 3, 0, 1, 0x70, dst, 0 - 1, s)
            mut r = code8(0xB1)
            mut r = x64_k_vrr(1, 2, 0, 1, 0x70, dst, 0 - 1, dst)
            mut r = code8(0xB1)
        } else {
            // vpslld ymm14, ymm<s>, k ; vpsrld ymm<dst>, ymm<s>, 32 - k ;
            // vpor ymm<dst>, ymm<dst>, ymm14
            mut r = x64_k_vrr(1, 1, 0, 1, 0x72, 6, 14, s)
            mut r = code8(k)
            mut r = x64_k_vrr(1, 1, 0, 1, 0x72, 2, dst, s)
            mut r = code8(32 - k)
            mut r = x64_k_vrr(1, 1, 0, 1, 0xEB, dst, dst, 14)
        }
    } else {
        mut h = 0
        while h < 2 {
            if k == 16 {
                // pshuflw, pshufhw
                mut r = x64_k_rr(0xF2, 0, 2, 0x0F70, dst + h, s + h)
                mut r = code8(0xB1)
                mut r = x64_k_rr(0xF3, 0, 2, 0x0F70, dst + h, dst + h)
                mut r = code8(0xB1)
            } else {
                // movaps xmm14, s ; movaps d, s ; pslld xmm14, k ;
                // psrld d, 32 - k ; por d, xmm14
                mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, s + h)
                if dst != s {
                    mut r = x64_k_rr(0, 0, 2, 0x0F28, dst + h, s + h)
                }
                mut r = x64_k_rr(0x66, 0, 2, 0x0F72, 6, 14)
                mut r = code8(k)
                mut r = x64_k_rr(0x66, 0, 2, 0x0F72, 2, dst + h)
                mut r = code8(32 - k)
                mut r = x64_k_rr(0x66, 0, 2, 0x0FEB, dst + h, 14)
            }
            mut h = h + 1
        }
    }
    mut r = 0
}

// The scalar local slot onto the operand stack.
fn x64_k_push_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let d: i64 = 0
    mut reg = kslot_reg(slot)
    mut d = k_push()
    if reg >= 0 {
        __mem_store(g_ks_al + d * 8, reg)
    } else {
        // mov T(d), [rbp + slot]
        mut r = x64_k_rm(0, 1, 1, 0x8B, kern_treg(d), 5, x64_kslot_off(slot))
    }
    mut r = 0
}

// The top of the operand stack into the scalar local slot.
fn x64_k_pop_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let d: i64 = 0
    let al: i64 = 0
    let v: i64 = 0
    mut reg = kslot_reg(slot)
    mut d = g_kd - 1
    if d < 0 {
        mut r = k_pop()
    } else {
        if reg >= 0 {
            mut al = __mem_load(g_ks_al + d * 8)
            if g_kpo == 1 {
                // the result straight into the local
                mut r = ks_unalias(reg)
                mut r = ks_po_write(reg)
                mut al = reg
            }
            if al != reg {
                mut r = ks_unalias(reg)
                if g_kpc == 1 {
                    mut r = ks_cmp()
                }
                if g_kpf_d == d {
                    mut r = x64_k_cset(reg, g_kpf_c)
                    mut g_kpf_d = 0 - 1
                } else {
                    if al >= 0 {
                        mut r = x64_k_mov(reg, al)
                    } else {
                        if __mem_load(g_ks_ck + d * 8) == 1 {
                            mut r = x64_k_imm(reg, __mem_load(g_ks_cv + d * 8))
                        } else {
                            mut r = x64_k_mov(reg, kern_treg(d))
                        }
                    }
                }
            }
        } else {
            // mov [rbp + slot], v
            mut v = ks_reg(d)
            mut r = x64_k_rm(0, 1, 1, 0x89, v, 5, x64_kslot_off(slot))
        }
        mut r = k_pop()
    }
    mut r = 0
}

// movups (load 1: from memory, 0: to memory) of the vector at register
// p and [base + off].
fn x64_kv_mem(load: i64, p: i64, base: i64, off: i64) (r: i64)
{
    let opc: i64 = 0
    mut opc = 0x11
    if load == 1 { mut opc = 0x10 }
    if g_kavx == 1 {
        mut r = x64_k_vrm(1, 0, 0, 1, opc, p, 0 - 1, base, off)
    } else {
        mut r = x64_k_rm(0, 0, 2, 0x0F00 | opc, p, base, off)
        mut r = x64_k_rm(0, 0, 2, 0x0F00 | opc, p + 1, base, off + 16)
    }
}

// The vector local slot onto the vector stack.
fn x64_kv_push_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let p: i64 = 0
    mut reg = kslot_reg(slot)
    mut p = kv_push()
    if reg >= 0 {
        __mem_store(g_kv_al + p * 8, reg)
    } else {
        mut r = x64_kv_mem(1, kern_vtreg(p), 5, x64_kslot_off(slot))
    }
    mut r = 0
}

// The top of the vector stack into the vector local slot.
fn x64_kv_pop_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let p: i64 = 0
    let src: i64 = 0
    mut reg = kslot_reg(slot)
    mut p = g_kvd - 1
    if p < 0 {
        mut r = kv_pop()
    } else {
        if reg >= 0 {
            if g_kvpo == 1 {
                // the result straight into the local
                mut r = kv_unalias(reg)
                mut r = kv_po_write(reg)
                __mem_store(g_kv_al + p * 8, reg)
            }
            if __mem_load(g_kv_al + p * 8) != reg {
                mut r = kv_unalias(reg)
                mut src = kv_reg(p)
                mut r = x64_kv_mov(reg, src)
            }
        } else {
            mut r = x64_kv_mem(0, kv_reg(p), 5, x64_kslot_off(slot))
        }
        mut r = kv_pop()
    }
    mut r = 0
}

// The memory instructions in a kernel: the address in a register, the
// offset in g_a.
fn x64_k_memory(op: i64) (r: i64)
{
    let ty: i64 = 0
    let d: i64 = 0
    let t: i64 = 0
    let v: i64 = 0
    let b: i64 = 0
    mut ty = mem_type(op)
    if (op & 1) == 1 {
        mut d = k_top()
        mut b = ks_reg(d)
        mut t = kern_treg(d)
        // mov r64 ; movzx r32, byte ; movsxd ; mov r32 ; movsx r64, word ;
        // movzx r32, word ; movsx r64, byte
        if ty == MT_I64 { mut r = x64_k_rm(0, 1, 1, 0x8B, t, b, g_a) }
        if ty == MT_U8 { mut r = x64_k_rm(0, 0, 2, 0x0FB6, t, b, g_a) }
        if ty == MT_I32 { mut r = x64_k_rm(0, 1, 1, 0x63, t, b, g_a) }
        if ty == MT_U32 { mut r = x64_k_rm(0, 0, 1, 0x8B, t, b, g_a) }
        if ty == MT_I16 { mut r = x64_k_rm(0, 1, 2, 0x0FBF, t, b, g_a) }
        if ty == MT_U16 { mut r = x64_k_rm(0, 0, 2, 0x0FB7, t, b, g_a) }
        if ty == MT_I8 { mut r = x64_k_rm(0, 1, 2, 0x0FBE, t, b, g_a) }
        if ty == MT_F32 {
            // cvtss2sd xmm14, [b + off] ; movq t, xmm14
            mut r = x64_k_ssem(0xF3, 0, 0x5A, 14, b, g_a, 14)
            mut r = x64_k_movq_from(t, 14)
        }
        if ty == MT_BF16 {
            // movzx t32, word [b + off] ; movd xmm14, t32 ;
            // pslld xmm14, 16 ; cvtss2sd xmm14, xmm14 ; movq t, xmm14
            mut r = x64_k_rm(0, 0, 2, 0x0FB7, t, b, g_a)
            mut r = x64_k_sse(0x66, 0, 0x6E, 14, t, 0 - 1)
            mut r = x64_k_sse(0x66, 0, 0x72, 6, 14, 14)
            mut r = code8(16)
            mut r = x64_k_sse(0xF3, 0, 0x5A, 14, 14, 14)
            mut r = x64_k_movq_from(t, 14)
        }
        mut r = ks_set(d)
    } else {
        if ty == MT_BF16 {
            // the code below changes the flags and v
            mut r = ks_flags()
            mut v = ks_own(g_kd - 1)
        } else {
            mut v = ks_reg(g_kd - 1)
        }
        mut b = ks_reg(g_kd - 2)
        mut r = k_pop()
        mut r = k_pop()
        // mov m64 ; mov m8 ; mov m32 ; mov m16
        if ty == MT_I64 { mut r = x64_k_rm(0, 1, 1, 0x89, v, b, g_a) }
        if ty == MT_U8 { mut r = x64_k_rm(0, 2, 1, 0x88, v, b, g_a) }
        if ty == MT_I32 { mut r = x64_k_rm(0, 0, 1, 0x89, v, b, g_a) }
        if ty == MT_I16 { mut r = x64_k_rm(0x66, 0, 1, 0x89, v, b, g_a) }
        if ty >= 11 {
            // movq xmm14, v ; cvtsd2ss xmm14, xmm14
            mut r = x64_k_movq_to(14, v)
            mut r = x64_k_sse(0xF2, 0, 0x5A, 14, 14, 14)
        }
        if ty == MT_F32 {
            // movss [b + off], xmm14
            mut r = x64_k_ssem(0xF3, 0, 0x11, 14, b, g_a, 0 - 1)
        }
        if ty == MT_BF16 {
            // As x64_store: the upper half rounded to nearest even, a NaN
            // quiet.  movd r11d, xmm14 ; mov v32, r11d ; shr v32, 16 ;
            // and v32, 1 ; lea v32, [r11 + v + 0x7fff] ; shr v32, 16 ;
            // ucomiss xmm14, xmm14 ; jnp done ; mov v32, r11d ;
            // shr v32, 16 ; or v32, 0x40 ; done: mov [b + off], v16
            mut r = x64_k_sse(0x66, 0, 0x7E, 14, 11, 0 - 1)
            mut r = x64_k_rr(0, 0, 1, 0x89, 11, v)
            mut r = x64_k_rr(0, 0, 1, 0xC1, 5, v)
            mut r = code8(16)
            mut r = x64_k_rr(0, 0, 1, 0x83, 4, v)
            mut r = code8(1)
            // lea v32, [r11 + v + 0x7fff]: REX (R, X from v; B) 8D 94 SIB disp32
            mut r = x64_k_rex(0, v, v, 11, 0)
            mut r = code8(0x8D)
            mut r = code8(0x84 | ((v & 7) << 3))
            mut r = code8(((v & 7) << 3) | 3)
            mut r = code32(0x7FFF)
            mut r = x64_k_rr(0, 0, 1, 0xC1, 5, v)
            mut r = code8(16)
            mut r = x64_k_sse(0, 0, 0x2E, 14, 14, 0 - 1)
            // jnp: 7B, over the next 3 + 3 + 3 (or 4) bytes
            mut r = code8(0x7B)
            mut t = 3
            if v >= 8 { mut t = 4 }
            mut r = code8(3 + t + t)
            mut r = x64_k_rr(0, 0, 1, 0x89, 11, v)
            mut r = x64_k_rr(0, 0, 1, 0xC1, 5, v)
            mut r = code8(16)
            mut r = x64_k_rr(0, 0, 1, 0x83, 1, v)
            mut r = code8(0x40)
            mut r = x64_k_rm(0x66, 0, 1, 0x89, v, b, g_a)
        }
    }
    mut r = 0
}

// The builtins a kernel may call (see a64_k_builtin).
fn x64_k_builtin() (r: i64)
{
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let k: i64 = 0
    let done: i64 = 0
    let target: i64 = 0
    mut done = 0
    mut r = ks_flags()
    if g_a >= BI_FADD {
        if g_a <= BI_FDIV {
            if g_b != 2 { mut r = fail_count(2) }
            mut u = ks_reg(g_kd - 1)
            mut d = g_kd - 2
            mut t = ks_reg(d)
            mut r = k_pop()
            // movq xmm14, t ; movq xmm15, u ; op xmm14, xmm15 ;
            // movq T(d), xmm14
            mut r = x64_k_movq_to(14, t)
            mut r = x64_k_movq_to(15, u)
            if g_a == BI_FADD { mut r = x64_k_sse(0xF2, 0, 0x58, 14, 15, 14) }
            if g_a == BI_FSUB { mut r = x64_k_sse(0xF2, 0, 0x5C, 14, 15, 14) }
            if g_a == BI_FMUL { mut r = x64_k_sse(0xF2, 0, 0x59, 14, 15, 14) }
            if g_a == BI_FDIV { mut r = x64_k_sse(0xF2, 0, 0x5E, 14, 15, 14) }
            mut r = x64_k_movq_from(kern_treg(d), 14)
            mut r = ks_set(d)
            mut done = 1
        }
    }
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            if g_b != 2 { mut r = fail_count(2) }
            mut r = x64_k_clobber()
            mut u = ks_reg(g_kd - 1)
            mut d = g_kd - 2
            mut t = ks_reg(d)
            mut r = k_pop()
            mut r = x64_k_movq_to(14, t)
            mut r = x64_k_movq_to(15, u)
            mut u = kern_treg(d)
            if g_a == BI_FEQ {
                // cmpeqsd xmm14, xmm15 ; movq T(d), xmm14 ; and T(d), 1
                mut r = x64_k_sse(0xF2, 0, 0xC2, 14, 15, 14)
                mut r = code8(0)
                mut r = x64_k_movq_from(u, 14)
                mut r = x64_k_rr(0, 1, 1, 0x83, 4, u)
                mut r = code8(1)
            } else {
                // as in x64_float_builtin: ucomisd ; seta or setae ; movzx
                if g_a <= BI_FLE {
                    mut r = x64_k_sse(0x66, 0, 0x2E, 15, 14, 0 - 1)
                } else {
                    mut r = x64_k_sse(0x66, 0, 0x2E, 14, 15, 0 - 1)
                }
                mut k = 0x0F97
                if (g_a & 1) == 0 { mut k = 0x0F93 }
                mut r = x64_k_rr(0, 2, 2, k, 0, u)
                mut r = x64_k_rr(0, 2, 2, 0x0FB6, u, u)
            }
            mut r = ks_set(d)
            mut done = 1
        }
    }
    if g_b == 1 {
        mut d = g_kd - 1
        if d >= 0 {
            mut t = ks_reg(d)
            mut u = kern_treg(d)
        }
    }
    if g_a == BI_F2I {
        if g_b != 1 { mut r = fail_count(1) }
        // movq xmm14, t ; cvttsd2si u, xmm14
        mut r = x64_k_clobber()
        mut r = x64_k_movq_to(14, t)
        mut r = x64_k_sse(0xF2, 1, 0x2C, u, 14, 0 - 1)
        // a float out of range and NaN, as in x64_float_builtin:
        // cmp u, 1 ; jno done ; xorps xmm15, xmm15 ; ucomisd xmm14, xmm15 ;
        // jp nan ; jbe done ; dec u ; jmp done ; nan: xor u, u ; done:
        mut r = x64_k_rr(0, 1, 1, 0x83, 7, u)
        // (xorps has 5 bytes in the AVX2 body, 4 in the other)
        mut r = xb(3, 0x017115 + g_kavx)
        mut r = x64_k_sse(0, 0, 0x57, 15, 15, 15)
        mut r = x64_k_sse(0x66, 0, 0x2E, 14, 15, 0 - 1)
        mut r = xb(4, 0x7A077608)
        mut r = x64_k_rr(0, 1, 1, 0xFF, 1, u)
        mut r = xb(2, 0xEB03)
        mut r = x64_k_rr(0, 1, 1, 0x31, u, u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_I2F {
        if g_b != 1 { mut r = fail_count(1) }
        // cvtsi2sd xmm14, t ; movq u, xmm14
        mut r = x64_k_sse(0xF2, 1, 0x2A, 14, t, 14)
        mut r = x64_k_movq_from(u, 14)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_F32_ROUND {
        if g_b != 1 { mut r = fail_count(1) }
        // movq xmm14, t ; cvtsd2ss xmm14, xmm14 ; cvtss2sd xmm14, xmm14 ;
        // movq u, xmm14
        mut r = x64_k_movq_to(14, t)
        mut r = x64_k_sse(0xF2, 0, 0x5A, 14, 14, 14)
        mut r = x64_k_sse(0xF3, 0, 0x5A, 14, 14, 14)
        mut r = x64_k_movq_from(u, 14)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_FSQRT {
        if g_b != 1 { mut r = fail_count(1) }
        // movq xmm14, t ; sqrtsd xmm14, xmm14 ; movq u, xmm14
        mut r = x64_k_movq_to(14, t)
        mut r = x64_k_sse(0xF2, 0, 0x51, 14, 14, 14)
        mut r = x64_k_movq_from(u, 14)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_BOUNDS_FAIL {
        // bounds_fail(file, line, i, n): push the four ; call ;
        // add rsp, 32 (it does not return)
        if g_b != 4 { mut r = fail_count(4) }
        if g_kd < 4 {
            mut r = fail("the operand stack of the .kernel is empty here")
        } else {
            mut k = g_kd - 4
            while k < g_kd {
                mut t = ks_reg(k)
                mut r = x64_k_rex(0, 0, 0, t, 0)
                mut r = code8(0x50 | (t & 7))
                mut k = k + 1
            }
            mut target = rtl_target()
            mut r = code8(0xE8)
            mut r = x64_rel32(target)
            mut r = xb(4, 0x4883C420)
            mut g_kd = g_kd - 4
            mut t = k_push()
            mut r = x64_k_mov(kern_treg(t), 0)
        }
        mut done = 1
    }
    if done == 0 {
        mut r = fail("a .kernel calls no builtin but fadd, fsub, fmul, fdiv, flt, fle, fgt, fge, feq, f2i, i2f, f32_round, fsqrt and bounds_fail")
    }
    mut r = 0
}

// The two-operand instructions of whole numbers (see a64_k_binary): a
// constant second operand goes into lea (add, sub), a shift (mul by a
// power of 2, shl, sar) or the instruction.
fn x64_k_binary(op: i64) (r: i64)
{
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let dst: i64 = 0
    let done: i64 = 0
    mut r = k_is_binary(op)
    if r == 1 {
        mut d = g_kd - 1
        mut dst = kern_treg(d - 1)
        mut done = 0
        mut c = 0 - 1
        if __mem_load(g_ks_ck + d * 8) == 1 {
            mut c = __mem_load(g_ks_cv + d * 8)
        }
        mut g_kpo_i = 0
        if c >= 0 {
            if op <= INS_I64_SUB {
                if c < 2147483647 {
                    mut g_kpo_a = ks_reg(d - 1)
                    mut g_kpo_b = c
                    mut g_kpo_i = 1
                    mut g_kpo_op = op
                    mut done = 2
                }
            }
            if op == INS_I64_MUL {
                mut k = 0
                while k < 62 {
                    if c == (1 << k) {
                        mut g_kpo_a = ks_reg(d - 1)
                        mut g_kpo_b = k
                        mut g_kpo_op = 100
                        mut done = 2
                        mut k = 62
                    }
                    mut k = k + 1
                }
            }
            if op >= INS_I64_SHL {
                if c < 64 {
                    mut t = ks_reg(d - 1)
                    if op == INS_I64_SHL {
                        mut g_kpo_a = t
                        mut g_kpo_b = c
                        mut g_kpo_op = 100
                        mut done = 2
                    } else {
                        // mov dst, t ; sar (shr) dst, c
                        mut r = x64_k_clobber()
                        mut r = x64_k_mov(dst, t)
                        if op == INS_I64_SHR {
                            mut r = x64_k_rr(0, 1, 1, 0xC1, 7, dst)
                        } else {
                            mut r = x64_k_rr(0, 1, 1, 0xC1, 5, dst)
                        }
                        mut r = code8(c)
                        mut done = 1
                    }
                }
            }
        }
        if done == 0 {
            mut u = ks_reg(d)
            mut t = ks_reg(d - 1)
            if k_is_div(op) == 1 {
                mut r = x64_k_binop(op, dst, t, u)
                mut done = 1
            }
            if done == 0 {
                mut g_kpo_a = t
                mut g_kpo_b = u
                mut g_kpo_op = op
                mut done = 2
            }
        }
        mut r = k_pop()
        mut r = ks_set(d - 1)
        if done == 2 {
            mut g_kpo = 1
        }
        mut r = 1
    }
}

// br_if (81) or br_ifz (82) (see a64_k_brcond).
fn x64_k_brcond(op: i64) (r: i64)
{
    let d: i64 = 0
    let c: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let imm: i64 = 0
    let v: i64 = 0
    let kind: i64 = 0
    mut d = g_kd - 1
    mut kind = 0
    if g_kpc == 1 {
        mut kind = 1
        mut a = g_kpc_a
        mut b = g_kpc_b
        mut imm = g_kpc_i
        mut c = g_kpc_c
        mut g_kpc = 0
    } else {
        if g_kpf_d == d {
            if d >= 0 {
                mut kind = 2
                mut c = g_kpf_c
                mut g_kpf_d = 0 - 1
            }
        }
    }
    if kind == 0 {
        mut v = ks_reg(d)
    }
    mut r = k_pop()
    // only mov instructions here: the flags stay
    mut r = ks_sync(g_kd)
    mut r = kern_label_note(g_kd)
    if op == INS_BR_IFZ { mut c = c ^ 1 }
    if kind == 1 {
        mut r = x64_k_cmp(a, b, imm)
    }
    if kind == 0 {
        // test v, v ; jnz (jz)
        mut r = x64_k_rr(0, 1, 1, 0x85, v, v)
        if op == INS_BR_IF {
            mut r = x64_k_jcc(1, g_a)
        } else {
            mut r = x64_k_jcc(0, g_a)
        }
    } else {
        mut r = x64_k_jcc(c, g_a)
    }
    mut r = 0
}

// Write one instruction of a kernel as x86-64 code (see a64_k_ins).
fn x64_k_ins(op: i64) (r: i64)
{
    let done: i64 = 0
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let prev: i64 = 0
    mut done = 0
    mut prev = 0
    if op >= INS_I64_EQ {
        if op <= INS_I64_LE_U {
            mut r = k_compare(op)
            mut done = 1
        }
    }
    if op == INS_I64_EQZ {
        mut r = k_eqz()
        mut done = 1
    }
    if op == INS_I64_AND {
        mut done = k_and_flags()
    }
    if op == INS_BR_IF {
        mut r = x64_k_brcond(op)
        mut done = 1
    }
    if op == INS_BR_IFZ {
        mut r = x64_k_brcond(op)
        mut done = 1
    }
    if op == INS_POP {
        mut d = g_kd - 1
        if g_kpc == 1 { mut g_kpc = 0 }
        if g_kpo == 1 { mut g_kpo = 0 }
        if g_kpf_d == d { mut g_kpf_d = 0 - 1 }
        mut r = k_pop()
        mut done = 1
    }
    if op == INS_I64_ADD {
        if done == 0 {
            mut done = k_add_shift()
        }
    }
    if op == INS_POP_LOCAL {
        if done == 0 {
            if kslot_kind(g_a) == 0 {
                if g_kvpo == 1 {
                    mut r = kv_po_write(kern_vtreg(g_kvd - 1))
                }
                mut r = ks_cmp()
                mut r = x64_k_pop_local(g_a)
            } else {
                if g_kpo == 1 {
                    mut r = ks_po_write(kern_treg(g_kd - 1))
                    mut r = ks_set(g_kd - 1)
                }
                mut r = ks_cmp()
                mut r = x64_kv_pop_local(g_a)
            }
            mut done = 1
        }
    }
    if done == 0 {
        mut r = ks_pend()
    }
    if op == INS_PUSH_I64 {
        mut d = k_push()
        __mem_store(g_ks_ck + d * 8, 1)
        __mem_store(g_ks_cv + d * 8, g_a)
        mut done = 1
    }
    if op == INS_PUSH_NULL {
        mut d = k_push()
        __mem_store(g_ks_ck + d * 8, 1)
        __mem_store(g_ks_cv + d * 8, 0)
        mut done = 1
    }
    if op == INS_PUSH_STR {
        // the string is in the data, after the globals:
        // lea T, [rbx + off]
        mut t = kern_treg(k_push())
        mut r = x64_k_rm(0, 1, 1, 0x8D, t, 3, g_glob_n * 8 + g_a)
        mut done = 1
    }
    if op == INS_PUSH_LOCAL {
        if kslot_kind(g_a) == 0 {
            mut r = x64_k_push_local(g_a)
        } else {
            mut r = x64_kv_push_local(g_a)
        }
        mut done = 1
    }
    if op == INS_PUSH_GLOBAL {
        // mov T, [rbx + 8 * slot]
        mut t = kern_treg(k_push())
        mut r = x64_k_rm(0, 1, 1, 0x8B, t, 3, g_a * 8)
        mut done = 1
    }
    if op == INS_POP_GLOBAL {
        // mov [rbx + 8 * slot], t
        mut t = ks_reg(g_kd - 1)
        mut r = x64_k_rm(0, 1, 1, 0x89, t, 3, g_a * 8)
        mut r = k_pop()
        mut done = 1
    }
    if op == INS_I64_NEG {
        // mov t, u ; neg t
        mut d = g_kd - 1
        mut u = ks_reg(d)
        mut t = kern_treg(d)
        mut r = x64_k_clobber()
        mut r = x64_k_mov(t, u)
        mut r = x64_k_rr(0, 1, 1, 0xF7, 3, t)
        mut r = ks_set(d)
        mut done = 1
    }
    if op == INS_BR {
        mut r = ks_sync(g_kd)
        mut r = kern_label_note(g_kd)
        mut r = x64_k_jmp(g_a)
        mut prev = 1
        mut done = 1
    }
    if op == INS_RET {
        mut r = ks_flags()
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut r = x64_k_mov(0, t)
        mut r = x64_k_return()
        mut prev = 1
        mut done = 1
    }
    if op == INS_RET2 {
        // ret2: the first result in rax, the second in rdx
        mut r = ks_flags()
        mut u = ks_reg(g_kd - 1)
        mut t = ks_reg(g_kd - 2)
        mut r = k_pop()
        mut r = k_pop()
        mut r = x64_k_mov(0, t)
        mut r = x64_k_mov(2, u)
        mut r = x64_k_return()
        mut prev = 1
        mut done = 1
    }
    if op == INS_CALL_BUILTIN {
        mut r = x64_k_builtin()
        mut done = 1
    }
    if mem_type(op) >= 0 {
        mut r = x64_k_memory(op)
        mut done = 1
    }
    if op >= INS_F32X8_SPLAT {
        mut r = x64_kv_ins(op)
        mut done = 1
    }
    if done == 0 {
        mut done = x64_k_binary(op)
    }
    if done == 0 {
        mut r = fail("a .kernel has no calls, system calls or coroutines")
    }
    mut g_kprev = prev
    mut r = 0
}

// The fold of the vector at register p into the low float of xmm14 (see
// a64_kv_ins, f32x8.sum and f32x8.hmax): opc 0x58 (add) or 0x5F (max),
// lane j gets lane j + 4, then j + 2, then j + 1.  An addition takes the
// lower lane first; max takes the higher lane first (maxps gives the
// first operand when it is greater, else the second).
fn x64_kv_fold(p: i64, opc: i64) (r: i64)
{
    if opc == 0x5F {
        if g_kavx == 1 {
            // vextractf128 xmm14, ymm<p>, 1 ; vmaxps xmm14, xmm14, xmm<p>
            mut r = x64_k_vrr(3, 1, 0, 1, 0x19, p, 0 - 1, 14)
            mut r = code8(1)
            mut r = x64_k_vrr(1, 0, 0, 0, opc, 14, 14, p)
        } else {
            // movaps xmm14, xmm<p+1> ; maxps xmm14, xmm<p>
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, p + 1)
            mut r = x64_k_rr(0, 0, 2, 0x0F00 | opc, 14, p)
        }
        // movhlps xmm15, xmm14 ; maxps xmm15, xmm14 ;
        // pshufd xmm14, xmm15, 0x55 ; maxss xmm14, xmm15
        mut r = x64_k_sse(0, 0, 0x12, 15, 14, 15)
        mut r = x64_k_sse(0, 0, opc, 15, 14, 15)
        mut r = x64_k_sse(0x66, 0, 0x70, 14, 15, 0 - 1)
        mut r = code8(0x55)
        mut r = x64_k_sse(0xF3, 0, opc, 14, 15, 14)
    } else {
    if g_kavx == 1 {
        // vextractf128 xmm14, ymm<p>, 1 ; vop xmm14, xmm<p>, xmm14
        mut r = x64_k_vrr(3, 1, 0, 1, 0x19, p, 0 - 1, 14)
        mut r = code8(1)
        mut r = x64_k_vrr(1, 0, 0, 0, opc, 14, p, 14)
    } else {
        // movaps xmm14, xmm<p> ; op xmm14, xmm<p+1>
        mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, p)
        mut r = x64_k_rr(0, 0, 2, 0x0F00 | opc, 14, p + 1)
    }
    // movhlps xmm15, xmm14 ; op xmm14, xmm15 ; pshufd xmm15, xmm14, 0x55 ;
    // op (one float) xmm14, xmm15
    mut r = x64_k_sse(0, 0, 0x12, 15, 14, 15)
    mut r = x64_k_sse(0, 0, opc, 14, 15, 14)
    mut r = x64_k_sse(0x66, 0, 0x70, 15, 14, 0 - 1)
    mut r = code8(0x55)
    mut r = x64_k_sse(0xF3, 0, opc, 14, 15, 14)
    }
}

// Write one vector instruction of a kernel as SSE2 or AVX2 code.
fn x64_kv_ins(op: i64) (r: i64)
{
    let t: i64 = 0
    let p: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    let h: i64 = 0
    let opc: i64 = 0
    if op == INS_F32X8_SPLAT {
        // f32x8.splat: movq xmm<p>, t ; cvtsd2ss xmm<p>, xmm<p> ; then
        // shufps xmm<p>, xmm<p>, 0 ; movaps xmm<p+1>, xmm<p> (SSE2) or
        // vbroadcastss ymm<p>, xmm<p> (AVX2)
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = x64_k_movq_to(p, t)
        mut r = x64_k_sse(0xF2, 0, 0x5A, p, p, p)
        if g_kavx == 1 {
            mut r = x64_k_vrr(2, 1, 0, 1, 0x18, p, 0 - 1, p)
        } else {
            mut r = x64_k_rr(0, 0, 2, 0x0FC6, p, p)
            mut r = code8(0)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, p + 1, p)
        }
    }
    if op == INS_F32X8_LOAD {
        // f32x8.load: movups (vmovups) from [t + off]
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = x64_kv_mem(1, p, t, g_a)
    }
    if op == INS_F32X8_LOAD_BF16 {
        // f32x8.load_bf16: every 16 bits to the top of 32
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        if g_kavx == 1 {
            // vpmovzxwd ymm<p>, [t + off] ; vpslld ymm<p>, ymm<p>, 16
            mut r = x64_k_vrm(2, 1, 0, 1, 0x33, p, 0 - 1, t, g_a)
            mut r = x64_k_vrr(1, 1, 0, 1, 0x72, 6, p, p)
            mut r = code8(16)
        } else {
            // movdqu xmm14, [t + off] ; pxor xmm<p>, xmm<p> ;
            // punpcklwd xmm<p>, xmm14 ; pxor xmm<p+1>, xmm<p+1> ;
            // punpckhwd xmm<p+1>, xmm14
            mut r = x64_k_rm(0xF3, 0, 2, 0x0F6F, 14, t, g_a)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FEF, p, p)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F61, p, 14)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FEF, p + 1, p + 1)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F69, p + 1, 14)
        }
    }
    if op == INS_F32X8_STORE {
        // f32x8.store: movups (vmovups) to [t + off]
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut r = x64_kv_mem(0, p, t, g_a)
    }
    if op >= INS_F32X8_ADD {
        if op <= INS_F32X8_DIV {
            mut q = kv_reg(g_kvd - 1)
            mut s = kv_reg(g_kvd - 2)
            mut r = kv_pop()
            __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
            mut g_kvpo = 1
            mut g_kvpo_op = op
            mut g_kvpo_a = s
            mut g_kvpo_b = q
        }
    }
    if op >= INS_F32X8_MIN {
        if op <= INS_F32X8_MAX {
            // minps (maxps) p, q: a < b ? a : b (a > b ? a : b), as on
            // aarch64
            mut opc = 0x5D
            if op == INS_F32X8_MAX { mut opc = 0x5F }
            mut q = kv_reg(g_kvd - 1)
            mut p = kv_own(g_kvd - 2)
            mut r = kv_pop()
            if g_kavx == 1 {
                mut r = x64_k_vrr(1, 0, 0, 1, opc, p, p, q)
            } else {
                mut r = x64_k_rr(0, 0, 2, 0x0F00 | opc, p, q)
                mut r = x64_k_rr(0, 0, 2, 0x0F00 | opc, p + 1, q + 1)
            }
        }
    }
    if op == INS_F32X8_SQRT {
        // sqrtps p, s
        mut s = kv_reg(g_kvd - 1)
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
        if g_kavx == 1 {
            mut r = x64_k_vrr(1, 0, 0, 1, 0x51, p, 0 - 1, s)
        } else {
            mut r = x64_k_rr(0, 0, 2, 0x0F51, p, s)
            mut r = x64_k_rr(0, 0, 2, 0x0F51, p + 1, s + 1)
        }
    }
    if op >= INS_F32X8_SUM {
        if op <= INS_F32X8_HMAX {
            // the fold, then cvtss2sd xmm14, xmm14 ; movq t, xmm14
            mut opc = 0x58
            if op == INS_F32X8_HMAX { mut opc = 0x5F }
            mut p = kv_reg(g_kvd - 1)
            mut r = kv_pop()
            mut t = kern_treg(k_push())
            mut r = x64_kv_fold(p, opc)
            mut r = x64_k_sse(0xF3, 0, 0x5A, 14, 14, 14)
            mut r = x64_k_movq_from(t, 14)
        }
    }
    if op == INS_I8X32_LOAD {
        // i8x32.load: movups (vmovups) from [t + off]
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = x64_kv_mem(1, p, t, g_a)
    }
    if op == INS_I8X32_DOT4 {
        mut r = x64_kv_dot4()
    }
    if op == INS_I32X8_HADD {
        mut r = x64_kv_hadd()
    }
    if op == INS_I32X8_ADD || op == INS_I32X8_SUB || op == INS_I32X8_XOR {
        // paddd, psubd, pxor: written by x64_kv_po_write
        mut q = kv_reg(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
        mut g_kvpo = 1
        mut g_kvpo_op = op
        mut g_kvpo_a = s
        mut g_kvpo_b = q
    }
    if op == INS_I32X8_ROTL {
        // i32x8.rotl: written by x64_kv_po_write
        mut s = kv_reg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
        mut g_kvpo = 1
        mut g_kvpo_op = op
        mut g_kvpo_a = s
        mut g_kvpo_b = s
        mut g_kvpo_i = g_a
    }
    if op == INS_I32X8_SPLAT {
        // i32x8.splat: movd xmm<p>, t32 ; then vpbroadcastd ymm<p>, xmm<p>
        // (AVX2) or pshufd xmm<p>, xmm<p>, 0 ; movaps xmm<p+1>, xmm<p>
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = x64_k_sse(0x66, 0, 0x6E, p, t, 0 - 1)
        if g_kavx == 1 {
            mut r = x64_k_vrr(2, 1, 0, 1, 0x58, p, 0 - 1, p)
        } else {
            mut r = x64_k_rr(0x66, 0, 2, 0x0F70, p, p)
            mut r = code8(0)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, p + 1, p)
        }
    }
    if op == INS_I32X8_SUM {
        // i32x8.sum: the lanes added in 32 bits into xmm14 (the halves,
        // then pshufd 0x4E and 0xB1), movd t32, xmm14 ; movsxd t, t32
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = kern_treg(k_push())
        if g_kavx == 1 {
            mut r = x64_k_vrr(3, 1, 0, 1, 0x39, p, 0 - 1, 14)
            mut r = code8(1)
            mut r = x64_k_vrr(1, 1, 0, 0, 0xFE, 14, 14, p)
        } else {
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, p)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FFE, 14, p + 1)
        }
        mut r = x64_k_sse(0x66, 0, 0x70, 15, 14, 0 - 1)
        mut r = code8(0x4E)
        mut r = x64_k_sse(0x66, 0, 0xFE, 14, 15, 14)
        mut r = x64_k_sse(0x66, 0, 0x70, 15, 14, 0 - 1)
        mut r = code8(0xB1)
        mut r = x64_k_sse(0x66, 0, 0xFE, 14, 15, 14)
        mut r = x64_k_sse(0x66, 0, 0x7E, 14, t, 0 - 1)
        mut r = x64_k_rr(0, 1, 1, 0x63, t, t)
    }
    if op >= INS_I32X8_TO_F32 {
        if op <= INS_F32X8_TO_I32 {
            // cvtdq2ps (cvttps2dq) p, s
            mut h = 0
            if op == INS_F32X8_TO_I32 { mut h = 0xF3 }
            mut s = kv_reg(g_kvd - 1)
            mut p = kern_vtreg(g_kvd - 1)
            __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
            if g_kavx == 1 {
                mut r = x64_k_vrr(1, x64_k_pp(h), 0, 1, 0x5B, p, 0 - 1, s)
            } else {
                mut r = x64_k_rr(h, 0, 2, 0x0F5B, p, s)
                mut r = x64_k_rr(h, 0, 2, 0x0F5B, p + 1, s + 1)
            }
        }
    }
    mut r = 0
}

// The AVX2 code of i8x32.dot4 for a at s and b at q, the result at p.
// vpsraw ymm14, ymm<s>, 8 ; vpsraw ymm15, ymm<q>, 8 ;
// vpmaddwd ymm14, ymm14, ymm15 (the odd bytes) ;
// vpsllw ymm15, ymm<s>, 8 ; vpsraw ymm15, ymm15, 8 ;
// vpsllw ymm<p>, ymm<q>, 8 ; vpsraw ymm<p>, ymm<p>, 8 ;
// vpmaddwd ymm<p>, ymm15, ymm<p> (the even bytes) ;
// vpaddd ymm<p>, ymm<p>, ymm14
// (p may be s or q: it is written after the last read of s)
fn x64_kv_dot4v(p: i64, s: i64, q: i64) (r: i64)
{
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 4, 14, s)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 4, 15, q)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0xF5, 14, 14, 15)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 6, 15, s)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 4, 15, 15)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 6, p, q)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 4, p, p)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0xF5, p, 15, p)
    mut r = x64_k_vrr(1, 1, 0, 1, 0xFE, p, p, 14)
    mut r = 0
}

// The AVX2 code of i32x8.hadd for a at s and b at q, the result at p:
// vphaddd ymm<p>, ymm<s>, ymm<q> ; vpermq ymm<p>, ymm<p>, 0xD8
fn x64_kv_haddv(p: i64, s: i64, q: i64) (r: i64)
{
    mut r = x64_k_vrr(2, 1, 0, 1, 0x02, p, s, q)
    mut r = x64_k_vrr(3, 1, 1, 1, 0x00, p, 0 - 1, p)
    mut r = code8(0xD8)
    mut r = 0
}

// i8x32.dot4: lane k of the i32x8 is the sum of the products of the
// bytes 4k to 4k + 3.  Every word of the vector is two bytes: a shift
// right by 8 (with the sign) makes the odd byte of each word a word, a
// shift left by 8 and then right by 8 the even one.  pmaddwd of the odd
// words of a and b adds the products of bytes 4k + 1 and 4k + 3 in lane
// k, pmaddwd of the even words those of bytes 4k and 4k + 2, and the two
// are added.  The products and sums are exact (pmaddwd adds the
// products of words in 32 bits), and every step stays within its 128-bit
// half, so the lanes come out in order with no shuffle.
fn x64_kv_dot4() (r: i64)
{
    let p: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    let h: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    if g_kavx == 1 {
        mut q = kv_reg(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
        mut r = x64_kv_dot4v(p, s, q)
    } else {
        // b in its own registers, which serve as scratch.  For each
        // half (a = s + h, b = q + h):
        // movaps xmm14, xmm<a> ; psraw xmm14, 8 ;
        // movaps xmm15, xmm<b> ; psraw xmm15, 8 ;
        // pmaddwd xmm14, xmm15 (the odd bytes) ;
        // movaps xmm15, xmm<a> ; psllw xmm15, 8 ; psraw xmm15, 8 ;
        // psllw xmm<b>, 8 ; psraw xmm<b>, 8 ;
        // pmaddwd xmm<b>, xmm15 (the even bytes) ; paddd xmm<b>, xmm14 ;
        // movaps xmm<p+h>, xmm<b>
        mut q = kv_own(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
        mut h = 0
        while h < 2 {
            mut a = s + h
            mut b = q + h
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, a)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 4, 14)
            mut r = code8(8)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 15, b)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 4, 15)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FF5, 14, 15)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 15, a)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 6, 15)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 4, 15)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 6, b)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 4, b)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FF5, b, 15)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FFE, b, 14)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, p + h, b)
            mut h = h + 1
        }
    }
}

// i32x8.hadd: the neighbouring lanes added, those of a, then those of b.
fn x64_kv_hadd() (r: i64)
{
    let p: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    if g_kavx == 1 {
        mut q = kv_reg(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
        mut r = x64_kv_haddv(p, s, q)
    } else {
        // the even and the odd lanes of a (shufps 0x88 and 0xDD) added
        // in xmm14, those of b (in its own registers) in xmm15
        mut q = kv_own(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, 0 - 1)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, s)
        mut r = x64_k_rr(0, 0, 2, 0x0FC6, 14, s + 1)
        mut r = code8(0x88)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, 15, s)
        mut r = x64_k_rr(0, 0, 2, 0x0FC6, 15, s + 1)
        mut r = code8(0xDD)
        mut r = x64_k_rr(0x66, 0, 2, 0x0FFE, 14, 15)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, 15, q)
        mut r = x64_k_rr(0, 0, 2, 0x0FC6, 15, q + 1)
        mut r = code8(0x88)
        mut r = x64_k_rr(0, 0, 2, 0x0FC6, q, q + 1)
        mut r = code8(0xDD)
        mut r = x64_k_rr(0x66, 0, 2, 0x0FFE, 15, q)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, p, 14)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, p + 1, 15)
    }
}

// === Register functions ===
//
// A .func that is no coroutine and holds no other function is written by
// the code writer of the kernel functions, so that its values are in
// registers and not on the machine stack: a register function.
// (--registers=0 writes every .func value by value on the machine stack,
// as a coroutine is written.)  kreg_check reads the function first: the
// depth of the operand stack must be known at every line, the same
// wherever a label is reached from, and every line must be one this code
// writer knows.  A function that fails the check is written the old way.
// Both ways give the same results and are called alike: the arguments on
// the machine stack, the result in x0 (rax).
//
// What differs from a kernel:
//   - the operand stack has 8 registers (kreg_tn): x0 to x7 on aarch64;
//     rax, rcx, rdx, rsi, rdi, r8, r9 and r10 on x86-64.  A deeper entry
//     lies on the machine stack, as in a function written the old way.
//   - the locals with the most weight (kern_weigh) are in the registers
//     that every function keeps for its caller: x21 to x28 on aarch64,
//     r13 to r15 on x86-64.  The function saves the ones it uses.  The
//     other locals are in its frame.
//   - it calls.  The arguments go to the machine stack, where the called
//     function reads them.  An entry below the arguments that is in its
//     own register goes to its home in the frame for the time of the
//     call (kreg_save, kreg_restore).  The results stay in the result
//     registers until the next line that is not push_ret2 or push_retn
//     (kreg_settle).
//   - a line the kernel writer has no code for (most builtins, a system
//     call, push_fn), and a line that works on entries of the machine
//     stack, is written by the old code writer: its operands are pushed
//     first, and its result is popped (kreg_generic).
//
// The frame below the frame pointer: on aarch64 local j of the frame at
// x29 - 8 * (j + 1), the homes below the locals, and the saved registers
// in pairs at the bottom; on x86-64 the saved rbx at rbp - 8, then the
// same.  A function has as many homes as its deepest call needs
// (g_kr_hn, counted by kreg_check; 8 at most).

// The number of entries of the operand stack that have a register in a
// register function.
fn kreg_tn() (r: i64)
{
    mut r = 8
}

// The most locals a register function keeps in registers.
fn kreg_lmax() (r: i64)
{
    mut r = 8
    if g_isa == ISA_X86_64 { mut r = 3 }
}

// The register of the scalar local with rank k in a register function,
// or -(2 + j) when it is local j of the frame.
fn kreg_sreg(k: i64) (r: i64)
{
    if k < kreg_lmax() {
        mut r = 21 + k
        if g_isa == ISA_X86_64 { mut r = 13 + k }
    } else {
        mut r = 0 - (2 + (k - kreg_lmax()))
    }
}

// How far below the frame pointer local slot lies (a local of the
// frame: kslot_reg is -(2 + j)), and the home of depth d.
fn kreg_loff(slot: i64) (r: i64)
{
    let j: i64 = 0
    mut j = 0 - kslot_reg(slot) - 2
    mut r = 8 * (j + 1)
    if g_isa == ISA_X86_64 { mut r = r + 8 }
}

fn kreg_hoff(d: i64) (r: i64)
{
    mut r = 8 * g_kr_nfl + 8 * (d + 1)
    if g_isa == ISA_X86_64 { mut r = r + 8 }
}

// The bytes the function takes below its frame pointer (on x86-64 below
// the saved rbx): the locals of the frame, the homes and the saved
// registers.  The stack pointer stays a multiple of 16 on aarch64.
fn kreg_frame() (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = 8 * g_kr_nfl + 8 * g_kr_hn + 16 * ((g_kr_nreg + 1) / 2)
        mut r = ((r + 15) / 16) * 16
    } else {
        mut r = 8 * g_kr_nfl + 8 * g_kr_hn + 8 * g_kr_nreg
        mut r = ((r + 23) / 16) * 16 - 8
    }
}

// The value of a register function that is in no register of the
// stacks for a moment: x17 on aarch64 (x16 holds an address), r11 on
// x86-64.
fn kreg_tmp() (r: i64)
{
    mut r = 17
    if g_isa == ISA_X86_64 { mut r = 11 }
}

// ldr (load 1) or str (load 0) of x<t> and the word off bytes below
// x29.  A place more than 256 bytes below takes x16 for its address.
fn a64_r_mem(load: i64, t: i64, off: i64) (r: i64)
{
    if off <= 256 {
        if load == 1 {
            // ldur x<t>, [x29, #-off]
            mut r = a64(0xF8400000 | (((0 - off) & 511) << 12) | (29 << 5) | t)
        } else {
            // stur x<t>, [x29, #-off]
            mut r = a64(0xF8000000 | (((0 - off) & 511) << 12) | (29 << 5) | t)
        }
    } else {
        // sub x16, x29, #off (in two steps above 4095) ;
        // ldr (str) x<t>, [x16]
        mut r = a64(0xD1000000 | ((off & 4095) << 10) | (29 << 5) | 16)
        if off >= 4096 {
            mut r = a64(0xD1400000 | ((off >> 12) << 10) | (16 << 5) | 16)
        }
        if load == 1 {
            mut r = a64(0xF9400200 | t)
        } else {
            mut r = a64(0xF9000200 | t)
        }
    }
    mut r = 0
}

// Register reg from (load 1) or into (load 0) the word off bytes below
// the frame pointer.
fn kreg_mem(load: i64, reg: i64, off: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_r_mem(load, reg, off)
    } else {
        if load == 1 {
            // mov reg, [rbp - off]
            mut r = x64_k_rm(0, 1, 1, 0x8B, reg, 5, 0 - off)
        } else {
            // mov [rbp - off], reg
            mut r = x64_k_rm(0, 1, 1, 0x89, reg, 5, 0 - off)
        }
    }
    mut r = 0
}

// Register reg onto the machine stack as an entry of the operand stack
// (16 bytes on aarch64, 8 on x86-64), and the top entry of the machine
// stack into register reg.  Neither changes the flags.
fn kreg_mpush(reg: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // str x<reg>, [sp, #-16]!
        mut r = a64(0xF81F0FE0 | reg)
    } else {
        // push reg
        if reg >= 8 { mut r = code8(0x41) }
        mut r = code8(0x50 + (reg & 7))
    }
    mut r = 0
}

fn kreg_mpop(reg: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // ldr x<reg>, [sp], #16
        mut r = a64_pop(reg)
    } else {
        // pop reg
        if reg >= 8 { mut r = code8(0x41) }
        mut r = code8(0x58 + (reg & 7))
    }
    mut r = 0
}

// The number that ends the line: the count of call, call_builtin,
// call_ptr, syscall and retn.  -1 when the line does not end in one.
fn kreg_count() (r: i64)
{
    let more: i64 = 0
    let ws: i64 = 0
    let wl: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    let bad: i64 = 0
    mut wl = 0
    mut more = 1
    while more == 1 {
        if scan_word() == 0 {
            if g_lp < g_le {
                mut g_lp = g_lp + 1
            } else {
                mut more = 0
            }
        } else {
            mut ws = g_ws
            mut wl = g_wl
        }
    }
    mut bad = 1
    mut r = 0
    if wl > 0 {
        if wl <= 3 {
            mut bad = 0
            mut i = 0
            while i < wl {
                mut c = __byte_load(g_src, ws + i)
                if c < '0' { mut bad = 1 }
                if c > '9' { mut bad = 1 }
                mut r = r * 10 + (c - 48)
                mut i = i + 1
            }
        }
    }
    if bad == 1 { mut r = 0 - 1 }
}

// What instruction op does to the depth of the operand stack: the
// values it takes times 4, plus 2 when it leaves one, plus 1 when the
// line after it is not reached from it (br, ret).  n is its count (see
// kreg_count).  -1 for an instruction that a register function does not
// hold: yield, coro_ret, halt and the vector instructions.
fn kreg_effect(op: i64, n: i64) (r: i64)
{
    mut r = 0 - 1
    // one value more
    if op == INS_PUSH_I64 { mut r = 2 }
    if op == INS_PUSH_STR { mut r = 2 }
    if op == INS_PUSH_NULL { mut r = 2 }
    if op == INS_PUSH_LOCAL { mut r = 2 }
    if op == INS_PUSH_GLOBAL { mut r = 2 }
    if op == INS_PUSH_FN { mut r = 2 }
    if op == INS_PUSH_FN_NAME { mut r = 2 }
    if op == INS_PUSH_RET2 { mut r = 2 }
    if op == INS_PUSH_RETN { mut r = 2 }
    // one value less
    if op == INS_POP_LOCAL { mut r = 4 }
    if op == INS_POP_GLOBAL { mut r = 4 }
    if op == INS_POP { mut r = 4 }
    if op == INS_BR_IF { mut r = 4 }
    if op == INS_BR_IFZ { mut r = 4 }
    // one value for one, one for two
    if op == INS_I64_NEG { mut r = 6 }
    if op == INS_I64_EQZ { mut r = 6 }
    if k_is_binary(op) == 1 { mut r = 10 }
    if op >= INS_I64_EQ {
        if op <= INS_I64_LE_U { mut r = 10 }
    }
    if mem_type(op) >= 0 {
        mut r = 8
        if (op & 1) == 1 { mut r = 6 }
    }
    // the lines that end a path
    if op == INS_BR { mut r = 1 }
    if op == INS_RET { mut r = 5 }
    if op == INS_RET2 { mut r = 9 }
    if n >= 0 {
        if op == INS_RETN { mut r = n * 4 + 1 }
        if op == INS_CALL { mut r = n * 4 + 2 }
        if op == INS_CALL_BUILTIN { mut r = n * 4 + 2 }
        if op == INS_CALL_PTR {
            if n >= 1 { mut r = n * 4 + 2 }
        }
        if op == INS_SYSCALL { mut r = (n + 1) * 4 + 2 }
    }
}

// kreg_check found something this code writer does not take: why is
// what (kreg_report has the words), the line being read is where.  The
// first thing found is kept.
fn kreg_no(why: i64) (r: i64)
{
    if g_kr_ok == 1 {
        mut g_kr_ok = 0
        mut g_kr_why = why
        mut g_kr_line = g_line
    }
    mut r = 0
}

// --functions: the function whose name is the nl bytes at np is written
// with its values on the machine stack, and why.
fn kreg_report(np: i64, nl: i64) (r: i64)
{
    mut r = put(2, g_in_path)
    mut r = put(2, ":")
    mut r = put_num(2, g_kr_line)
    mut r = put(2, ": ")
    mut r = sys_write(2, g_src + np, nl)
    mut r = put(2, " has its values on the machine stack: ")
    if g_kr_why == 1 { mut r = put(2, "it has no .endfunc") }
    if g_kr_why == 2 { mut r = put(2, "it holds another function") }
    if g_kr_why == 3 { mut r = put(2, "it holds a directive") }
    if g_kr_why == 4 { mut r = put(2, "a label is reached with two depths of the operand stack") }
    if g_kr_why == 5 { mut r = put(2, "too many locals or labels, or an operand stack too deep") }
    if g_kr_why == 6 { mut r = put(2, "it has a vector") }
    if g_kr_why == 7 { mut r = put(2, "yield, coro_ret, halt or an unknown instruction") }
    if g_kr_why == 8 { mut r = put(2, "a value is taken from an empty operand stack") }
    if g_kr_why == 9 { mut r = put(2, "--registers=0") }
    mut r = put_nl(2)
    mut r = 0
}

// Note for kreg_check that the label named by the last word is reached
// with depth d.  Returns 0 when it is reached with another depth
// elsewhere.
fn kreg_note(d: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    mut i = kern_label_find()
    if i < 0 {
        if g_kl_n >= 4096 {
            mut r = kreg_no(5)
            mut r = 1
        } else {
            __mem_store(g_kl_ptr + g_kl_n * 8, g_ws)
            __mem_store(g_kl_len + g_kl_n * 8, g_wl)
            __mem_store(g_kl_dep + g_kl_n * 8, d)
            mut g_kl_n = g_kl_n + 1
        }
    } else {
        if __mem_load(g_kl_dep + i * 8) != d { mut r = 0 }
    }
}

// 1 when the function that starts at the next line can be a register
// function.  Its lines are read ahead to .endfunc, as the code writer
// will read them: the depth of the operand stack line by line (after br
// or ret a label has the depth of the branches to it, 0 when none is
// known yet, as in kern_label), every label with one depth, no value
// taken from an empty stack, no directive, no vector, and no
// instruction that kreg_effect does not know.  It counts the locals
// (g_kr_n), the parameters (g_kr_np) and the homes (g_kr_hn): the most
// entries that lie below the operands of a line that may change the
// registers of the operand stack (a call, a line for the old code
// writer, a line that works on entries of the machine stack), as
// kreg_save will see them.  The reader is left where it was.
fn kreg_check() (r: i64)
{
    let pos: i64 = 0
    let line: i64 = 0
    let lp: i64 = 0
    let le: i64 = 0
    let ws: i64 = 0
    let wl: i64 = 0
    let more: i64 = 0
    let d: i64 = 0
    let flow: i64 = 0
    let op: i64 = 0
    let e: i64 = 0
    let i: i64 = 0
    let kind: i64 = 0
    let sv: i64 = 0
    let lo: i64 = 0
    mut pos = g_pos
    mut line = g_line
    mut lp = g_lp
    mut le = g_le
    mut ws = g_ws
    mut wl = g_wl
    mut g_kr_ok = 1
    mut g_kr_n = 0
    mut g_kr_np = 0
    mut g_kr_hn = 0
    mut g_kl_n = 0
    mut d = 0
    mut flow = 1
    mut more = 1
    while more == 1 {
        if next_line() == 0 {
            mut r = kreg_no(1)
            mut more = 0
        } else {
            if scan_word() > 0 {
                mut kind = 0
                if __byte_load(g_src, g_ws) == '.' {
                    mut kind = 1
                    // the place in the source changes nothing here
                    if word_is(".line") == 1 { mut kind = 0 - 1 }
                    if word_is(".file") == 1 { mut kind = 0 - 1 }
                }
                if kind == 0 {
                    if g_lp < g_le {
                        if __byte_load(g_src, g_lp) == ':' { mut kind = 2 }
                    }
                }
                if kind == 0 {
                    if word_is("param") == 1 { mut kind = 3 }
                    if word_is("local") == 1 { mut kind = 4 }
                    if word_is("ret") == 1 {
                        if at_end() == 0 { mut kind = 4 }
                    }
                }
                if kind == 1 {
                    // .endfunc ends the function; a function inside it,
                    // .loop and every other directive are not for this
                    // code writer
                    if word_is(".endfunc") == 0 {
                        mut i = 3
                        if word_is(".func") == 1 { mut i = 2 }
                        if word_is(".coro") == 1 { mut i = 2 }
                        if word_is(".kernel") == 1 { mut i = 2 }
                        mut r = kreg_no(i)
                    }
                    mut more = 0
                }
                if kind == 2 {
                    if flow == 1 {
                        if kreg_note(d) == 0 { mut r = kreg_no(4) }
                    } else {
                        mut i = kern_label_find()
                        mut d = 0
                        if i >= 0 {
                            mut d = __mem_load(g_kl_dep + i * 8)
                        } else {
                            if kreg_note(0) == 0 { mut r = kreg_no(4) }
                        }
                    }
                    mut flow = 1
                }
                if kind >= 3 {
                    mut g_kr_n = g_kr_n + 1
                    if kind == 3 { mut g_kr_np = g_kr_np + 1 }
                    if g_kr_n > 4000 { mut r = kreg_no(5) }
                    if scan_word() > 0 {
                        if skip_char(':') == 1 {
                            if scan_word() > 0 {
                                if vec_type_word() > 0 { mut r = kreg_no(6) }
                            }
                        }
                    }
                }
                if kind == 0 {
                    mut op = mnemonic_op()
                    if op < 0 {
                        mut r = kreg_no(7)
                    } else {
                        // i: 1 for a branch, whose operand is a label
                        mut i = 0
                        if op >= INS_BR {
                            if op <= INS_BR_IFZ { mut i = 1 }
                        }
                        if i == 1 {
                            mut e = kreg_effect(op, 0)
                            if scan_word() == 0 { mut r = kreg_no(7) }
                        } else {
                            mut e = kreg_effect(op, kreg_count())
                        }
                        if e < 0 { mut r = kreg_no(7) }
                        if g_kr_ok == 1 {
                            if d < (e >> 2) {
                                mut r = kreg_no(8)
                            } else {
                                // sv: the line may come to kreg_save
                                // (every builtin is taken for one that
                                // does: its number is not read here)
                                mut sv = 1
                                if op != INS_CALL_BUILTIN { mut sv = 1 - kreg_known(op) }
                                if d > kreg_tn() { mut sv = 1 }
                                mut d = d - (e >> 2)
                                if d + ((e >> 1) & 1) > kreg_tn() { mut sv = 1 }
                                if sv == 1 {
                                    mut lo = d
                                    if lo > kreg_tn() { mut lo = kreg_tn() }
                                    if lo > g_kr_hn { mut g_kr_hn = lo }
                                }
                                if i == 1 {
                                    if kreg_note(d) == 0 { mut r = kreg_no(4) }
                                }
                                mut d = d + ((e >> 1) & 1)
                                if d > 250 { mut r = kreg_no(5) }
                                mut flow = 1 - (e & 1)
                            }
                        }
                    }
                }
            }
        }
        if g_kr_ok == 0 { mut more = 0 }
    }
    mut g_kl_n = 0
    mut g_pos = pos
    mut g_line = line
    mut g_lp = lp
    mut g_le = le
    mut g_ws = ws
    mut g_wl = wl
    mut r = g_kr_ok
}

// The start of a register function (kreg_check said yes): the code
// writer of the kernels with empty stacks, the ranks of the locals, and
// the frame.
fn kreg_begin() (r: i64)
{
    mut g_kern = 1
    mut g_kreg = 1
    mut g_kd = 0
    mut g_kvd = 0
    mut g_kns = 0
    mut g_knv = 0
    mut g_kl_n = 0
    mut g_kprev = 0
    mut g_kr_cr = 0
    mut g_kr_sv = 0
    mut r = ks_forget()
    mut r = kern_weigh()
    mut g_kr_n = g_kw_n
    mut g_kr_nreg = g_kr_n
    if g_kr_nreg > kreg_lmax() { mut g_kr_nreg = kreg_lmax() }
    mut g_kr_nfl = g_kr_n - g_kr_nreg
    if g_isa == ISA_AARCH64 {
        mut r = a64_r_begin()
    } else {
        mut r = x64_r_begin()
    }
    mut r = 0
}

// aarch64: the start of a register function.  The frame record and x19
// as in a64_func_begin, the registers of the locals saved at the bottom
// of the frame, the locals of the frame 0, and the locals in registers 0
// but the parameters, which "param" fills.
fn a64_r_begin() (r: i64)
{
    let frame: i64 = 0
    let i: i64 = 0
    let k: i64 = 0
    mut frame = kreg_frame()
    // stp x29, x30, [sp, #-32]! ; str x19, [sp, #16] ; mov x29, sp
    mut r = a64(0xA9BE7BFD)
    mut r = a64(0xF9000BF3)
    mut r = a64(0x910003FD)
    // adrp x19, data ; add x19, x19, #:lo12:data
    mut r = reloc(2, 0)
    mut r = a64(0x90000013)
    mut r = reloc(3, 0)
    mut r = a64(0x91000273)
    // sub sp, sp, #frame (low 12 bits, then the bits above)
    mut r = a64(0xD10003FF | ((frame & 4095) << 10))
    if frame >= 4096 {
        mut r = a64(0xD14003FF | ((frame >> 12) << 10))
    }
    // stp x21, x22, [sp] ; stp x23, x24, [sp, #16] ; ...
    mut i = 0
    while i < (g_kr_nreg + 1) / 2 {
        mut r = a64(0xA9000000 | ((2 * i) << 15) | ((22 + 2 * i) << 10) | (31 << 5) | (21 + 2 * i))
        mut i = i + 1
    }
    if g_kr_nfl > 0 {
        if g_kr_nfl <= 16 {
            // stp xzr, xzr, [x29, #-16] ; stp xzr, xzr, [x29, #-32] ; ...
            // (with an odd number the first home too)
            mut i = 0
            while i < (g_kr_nfl + 1) / 2 {
                mut r = a64(0xA9000000 | (((0 - 2 * (i + 1)) & 127) << 15) | (31 << 10) | (29 << 5) | 31)
                mut i = i + 1
            }
        } else {
            // sub x9, x29, #bytes ; loop: cmp x9, x29 ; b.hs done ;
            // stp xzr, xzr, [x9], #16 ; b loop
            mut k = ((g_kr_nfl + 1) / 2) * 16
            mut r = a64(0xD1000000 | ((k & 4095) << 10) | (29 << 5) | 9)
            if k >= 4096 {
                mut r = a64(0xD1400000 | ((k >> 12) << 10) | (9 << 5) | 9)
            }
            mut r = a64(0xEB1D013F)
            mut r = a64(0x54000062)
            mut r = a64(0xA8817D3F)
            mut r = a64(0x17FFFFFD)
        }
    }
    // mov x<local>, xzr
    mut k = g_kr_np
    while k < g_kr_n {
        mut i = __mem_load(g_kw_rank + k * 8)
        if i < kreg_lmax() {
            mut r = a64(0xAA1F03E0 | (21 + i))
        }
        mut k = k + 1
    }
    mut r = 0
}

// aarch64: the return of a register function, its results in x0 (to
// x7): the saved registers back, then the end of a function.
fn a64_r_return() (r: i64)
{
    let frame: i64 = 0
    let i: i64 = 0
    let base: i64 = 0
    let off: i64 = 0
    mut frame = kreg_frame()
    if g_kr_nreg > 0 {
        mut base = 29
        mut off = 0 - frame
        if frame > 512 {
            // sub x16, x29, #frame
            mut r = a64(0xD1000000 | ((frame & 4095) << 10) | (29 << 5) | 16)
            if frame >= 4096 {
                mut r = a64(0xD1400000 | ((frame >> 12) << 10) | (16 << 5) | 16)
            }
            mut base = 16
            mut off = 0
        }
        // ldp x21, x22, [base, #off] ; ldp x23, x24, [base, #off + 16] ; ...
        mut i = 0
        while i < (g_kr_nreg + 1) / 2 {
            mut r = a64(0xA9400000 | ((((off + 16 * i) >> 3) & 127) << 15) | ((22 + 2 * i) << 10) | (base << 5) | (21 + 2 * i))
            mut i = i + 1
        }
    }
    mut r = a64_epilogue()
}

// aarch64: "param" in a register function: argument number index from
// the caller's stack into its local.
fn a64_r_param(index: i64) (r: i64)
{
    let off: i64 = 0
    let reg: i64 = 0
    mut off = 32
    if index < g_kr_np { mut off = 32 + 16 * (g_kr_np - 1 - index) }
    mut reg = kslot_reg(index)
    if reg >= 0 {
        // ldr x<reg>, [x29, #off]
        mut r = a64(0xF94003A0 | ((off / 8) << 10) | reg)
    } else {
        // ldr x17, [x29, #off] ; str x17, the local
        mut r = a64(0xF94003A0 | ((off / 8) << 10) | 17)
        mut r = a64_r_mem(0, 17, kreg_loff(index))
    }
    mut r = 0
}

// x86-64: how far below rbp the saved register number i lies.
fn x64_r_soff(i: i64) (r: i64)
{
    mut r = 8 + 8 * g_kr_nfl + 8 * g_kr_hn + 8 * (i + 1)
}

// x86-64: the start of a register function (see a64_r_begin).
fn x64_r_begin() (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    // push rbp ; mov rbp, rsp ; push rbx
    mut r = xb(5, 0x554889E553)
    // lea rbx, [rip + data]
    mut r = xb(3, 0x488D1D)
    mut r = reloc(2, 0)
    mut r = code32(0)
    // sub rsp, frame
    mut r = xb(3, 0x4881EC)
    mut r = code32(kreg_frame())
    // mov [rbp - ...], r13 ; ...
    mut i = 0
    while i < g_kr_nreg {
        mut r = x64_k_rm(0, 1, 1, 0x89, 13 + i, 5, 0 - x64_r_soff(i))
        mut i = i + 1
    }
    if g_kr_nfl > 0 {
        if g_kr_nfl <= 4 {
            // mov qword [rbp - 16 - 8 * j], 0
            mut i = 0
            while i < g_kr_nfl {
                mut r = x64_k_rm(0, 1, 1, 0xC7, 0, 5, 0 - (16 + 8 * i))
                mut r = code32(0)
                mut i = i + 1
            }
        } else {
            // lea rdi, [rbp - 8 - 8 * n] ; xor eax, eax ; mov ecx, n ;
            // rep stosq
            mut r = x64_k_rm(0, 1, 1, 0x8D, 7, 5, 0 - (8 + 8 * g_kr_nfl))
            mut r = xb(2, 0x31C0)
            mut r = code8(0xB9)
            mut r = code32(g_kr_nfl)
            mut r = xb(3, 0xF348AB)
        }
    }
    // xor r<local>d, r<local>d
    mut k = g_kr_np
    while k < g_kr_n {
        mut i = __mem_load(g_kw_rank + k * 8)
        if i < kreg_lmax() {
            mut r = x64_k_rr(0, 0, 1, 0x31, 13 + i, 13 + i)
        }
        mut k = k + 1
    }
    mut r = 0
}

// x86-64: the return of a register function (see a64_r_return).
fn x64_r_return() (r: i64)
{
    let i: i64 = 0
    // mov r13, [rbp - ...] ; ...
    mut i = 0
    while i < g_kr_nreg {
        mut r = x64_k_rm(0, 1, 1, 0x8B, 13 + i, 5, 0 - x64_r_soff(i))
        mut i = i + 1
    }
    mut r = x64_epilogue()
}

// x86-64: "param" in a register function (see a64_r_param).
fn x64_r_param(index: i64) (r: i64)
{
    let off: i64 = 0
    let reg: i64 = 0
    mut off = 16
    if index < g_kr_np { mut off = 16 + 8 * (g_kr_np - 1 - index) }
    mut reg = kslot_reg(index)
    if reg >= 0 {
        // mov reg, [rbp + off]
        mut r = x64_k_rm(0, 1, 1, 0x8B, reg, 5, off)
    } else {
        // mov r11, [rbp + off] ; mov [rbp - local], r11
        mut r = x64_k_rm(0, 1, 1, 0x8B, 11, 5, off)
        mut r = x64_k_rm(0, 1, 1, 0x89, 11, 5, 0 - kreg_loff(index))
    }
    mut r = 0
}

// Before a line that changes every register of the operand stack (a
// call, a line of the old code writer): the entries below depth lo that
// are in their own registers go to their homes.  An entry that is a
// local or a constant needs no home: the registers of the locals are
// kept by every function.
fn kreg_save(lo: i64) (r: i64)
{
    let d: i64 = 0
    let lim: i64 = 0
    let own: i64 = 0
    mut lim = lo
    if lim > kreg_tn() { mut lim = kreg_tn() }
    mut d = 0
    while d < lim {
        mut own = 1
        if __mem_load(g_ks_al + d * 8) >= 0 { mut own = 0 }
        if __mem_load(g_ks_ck + d * 8) == 1 { mut own = 0 }
        if own == 1 {
            if d >= g_kr_hn {
                mut r = fail("internal: a register function with too few homes")
            }
            mut r = kreg_mem(0, kern_treg(d), kreg_hoff(d))
            mut g_kr_sv = g_kr_sv | (1 << d)
        }
        mut d = d + 1
    }
    mut r = 0
}

// The entries that kreg_save put into their homes, back in their
// registers.
fn kreg_restore() (r: i64)
{
    let d: i64 = 0
    mut d = 0
    while d < kreg_tn() {
        if ((g_kr_sv >> d) & 1) == 1 {
            mut r = kreg_mem(1, kern_treg(d), kreg_hoff(d))
        }
        mut d = d + 1
    }
    mut g_kr_sv = 0
    mut r = 0
}

// The entries from depth lo to the top onto the machine stack, where
// the old code writer and a called function expect them: the top lowest.
// The entries of registers are pushed; when deeper entries lie on the
// machine stack already, those move down first and the entries of
// registers go into the gap.
fn kreg_to_stack(lo: i64) (r: i64)
{
    let hi: i64 = 0
    let k: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    let reg: i64 = 0
    mut hi = g_kd
    if hi > kreg_tn() { mut hi = kreg_tn() }
    mut k = hi - lo
    mut m = g_kd - kreg_tn()
    if m < 0 { mut m = 0 }
    if k > 0 {
        if m == 0 {
            mut i = lo
            while i < hi {
                mut r = kreg_mpush(ks_reg(i))
                mut i = i + 1
            }
        } else {
            if g_isa == ISA_AARCH64 {
                // sub sp, sp, #16k ; then for each of the m entries
                // ldr x16, [sp, #16(k + j)] ; str x16, [sp, #16j]
                mut r = a64(0xD10003FF | ((16 * k) << 10))
                mut i = 0
                while i < m {
                    mut r = a64(0xF94003E0 | ((2 * (k + i)) << 10) | 16)
                    mut r = a64(0xF90003E0 | ((2 * i) << 10) | 16)
                    mut i = i + 1
                }
                // str x<reg>, [sp, #16(m + k - 1 - i)]
                mut i = 0
                while i < k {
                    mut reg = ks_reg(lo + i)
                    mut r = a64(0xF90003E0 | ((2 * (m + k - 1 - i)) << 10) | reg)
                    mut i = i + 1
                }
            } else {
                // lea rsp, [rsp - 8k] ; then for each of the m entries
                // mov r11, [rsp + 8(k + j)] ; mov [rsp + 8j], r11
                mut r = x64_k_rm(0, 1, 1, 0x8D, 4, 4, 0 - 8 * k)
                mut i = 0
                while i < m {
                    mut r = x64_k_rm(0, 1, 1, 0x8B, 11, 4, 8 * (k + i))
                    mut r = x64_k_rm(0, 1, 1, 0x89, 11, 4, 8 * i)
                    mut i = i + 1
                }
                // mov [rsp + 8(m + k - 1 - i)], reg
                mut i = 0
                while i < k {
                    mut reg = ks_reg(lo + i)
                    mut r = x64_k_rm(0, 1, 1, 0x89, reg, 4, 8 * (m + k - 1 - i))
                    mut i = i + 1
                }
            }
        }
    }
    mut r = 0
}

// The results of the call just made (g_kr_cr of them, the first at
// depth g_kr_cd) from the result registers into their places, and the
// entries that waited in their homes back.  Result word k is in x(k-1)
// on aarch64; rax, rdx, rcx, rsi, rdi, r8, r9, r10 on x86-64
// (x64_retn_reg).  The words that belong on the machine stack are pushed
// first, the lowest depth first; the others move into their registers
// from the last word down, so that no move takes the source of a later
// one.  On x86-64 that order holds for two words; three and more go over
// the machine stack.
fn kreg_settle() (r: i64)
{
    let n: i64 = 0
    let base: i64 = 0
    let k: i64 = 0
    let d: i64 = 0
    let last: i64 = 0
    if g_kr_cr > 0 {
        mut n = g_kr_cr
        mut base = g_kr_cd
        mut g_kr_cr = 0
        // last: the last word that belongs in a register
        mut last = kreg_tn() - base
        if last > n { mut last = n }
        if last < 0 { mut last = 0 }
        mut k = last + 1
        while k <= n {
            if g_isa == ISA_AARCH64 {
                mut r = kreg_mpush(k - 1)
            } else {
                mut r = kreg_mpush(x64_retn_reg(k))
            }
            mut k = k + 1
        }
        if g_isa == ISA_X86_64 {
            if last >= 3 {
                mut k = 1
                while k <= last {
                    mut r = kreg_mpush(x64_retn_reg(k))
                    mut k = k + 1
                }
            }
        }
        mut k = last
        while k >= 1 {
            mut d = base + k - 1
            if g_isa == ISA_AARCH64 {
                mut r = a64_mov(d, k - 1)
            } else {
                if last >= 3 {
                    mut r = kreg_mpop(x64_k_treg(d))
                } else {
                    mut r = x64_k_mov(x64_k_treg(d), x64_retn_reg(k))
                }
            }
            mut r = ks_set(d)
            mut k = k - 1
        }
        mut r = kreg_restore()
    }
    mut r = 0
}

// A call in a register function: "call" (ptr 0) or "call_ptr" (ptr 1),
// g_b values on the stack (with call_ptr the function value below the
// arguments).  The entries below them are kept, the values go to the
// machine stack, and the result stays in x0 (rax) for kreg_settle.
fn kreg_call(ptr: i64) (r: i64)
{
    let lo: i64 = 0
    let cc: i64 = 0
    // cc: a function of C (g_cext is what the last "call" named)
    mut cc = 0
    if ptr == 0 {
        if g_cext >= 0 { mut cc = 1 }
    }
    if ptr == 1 {
        if g_b == 0 {
            mut r = fail("call_ptr counts the function value, so its count is at least 1")
            mut g_b = 1
        }
    }
    mut lo = g_kd - g_b
    mut r = kreg_save(lo)
    mut r = kreg_to_stack(lo)
    mut g_kd = lo
    if g_isa == ISA_AARCH64 {
        if ptr == 1 {
            // ldr x9, [sp, #(16 * (count - 1))] ; blr x9
            mut r = a64(0xF94003E9 | (((g_b - 1) * 2) << 10))
            mut r = a64(0xD63F0120)
        } else {
            if cc == 1 {
                // a function of C: its call takes the arguments away and
                // pushes the result, as the old code writer wants it.
                // ldr x0, [sp], #16
                mut r = a64_ccall(g_cext)
                mut r = a64_pop(0)
            } else {
                if g_ext >= 0 {
                    mut r = reloc(1, g_ext)
                    mut r = a64(0x94000000)
                } else {
                    mut r = a64_branch(0x94000000, g_a)
                }
            }
        }
        if cc == 0 {
            if g_b > 0 {
                // add sp, sp, #(16 * count)
                mut r = a64(0x910003FF | ((g_b * 16) << 10))
            }
        }
    } else {
        if ptr == 1 {
            // mov rax, [rsp + 8 * (count - 1)] ; call rax
            mut r = xb(4, 0x488B8424)
            mut r = code32((g_b - 1) * 8)
            mut r = xb(2, 0xFFD0)
        } else {
            // call rel32
            mut r = code8(0xE8)
            if g_ext >= 0 {
                mut r = reloc(1, g_ext)
                mut r = code32(0)
            } else {
                mut r = x64_rel32(g_a)
            }
        }
        if g_b > 0 {
            // add rsp, 8 * count
            mut r = xb(3, 0x4881C4)
            mut r = code32(g_b * 8)
        }
    }
    mut g_kr_cr = 1
    mut g_kr_cd = lo
    mut g_kd = lo + 1
    mut r = 0
}

// ret, ret2 or retn of n values when they are not all in registers,
// and every retn: the values go to the machine stack and from there into
// the result registers, as the old code writer does it.
fn kreg_ret(n: i64) (r: i64)
{
    let lo: i64 = 0
    let k: i64 = 0
    mut lo = g_kd - n
    mut r = kreg_to_stack(lo)
    mut g_kd = lo
    mut k = n
    while k >= 1 {
        if g_isa == ISA_AARCH64 {
            mut r = kreg_mpop(k - 1)
        } else {
            mut r = kreg_mpop(x64_retn_reg(k))
        }
        mut k = k - 1
    }
    if g_isa == ISA_AARCH64 {
        mut r = a64_r_return()
    } else {
        mut r = x64_r_return()
    }
    mut r = 0
}

// push_local when the new entry belongs on the machine stack.
fn kreg_deep_push(slot: i64) (r: i64)
{
    let reg: i64 = 0
    mut reg = kslot_reg(slot)
    if reg < 0 {
        mut reg = kreg_tmp()
        mut r = kreg_mem(1, reg, kreg_loff(slot))
    }
    mut r = kreg_mpush(reg)
    mut g_kd = g_kd + 1
    mut r = 0
}

// pop_local when the top entry lies on the machine stack.
fn kreg_deep_pop(slot: i64) (r: i64)
{
    let reg: i64 = 0
    mut reg = kslot_reg(slot)
    if reg >= 0 {
        mut r = ks_unalias(reg)
        mut r = kreg_mpop(reg)
    } else {
        mut r = kreg_mpop(kreg_tmp())
        mut r = kreg_mem(0, kreg_tmp(), kreg_loff(slot))
    }
    mut g_kd = g_kd - 1
    mut r = 0
}

// push_i64, push_null, push_str or push_global when the new entry
// belongs on the machine stack: the value goes through x17 (r11).
fn kreg_deep_value(op: i64) (r: i64)
{
    let t: i64 = 0
    mut t = kreg_tmp()
    if g_isa == ISA_AARCH64 {
        if op == INS_PUSH_I64 { mut r = a64_imm(t, g_a) }
        if op == INS_PUSH_NULL { mut r = a64_imm(t, 0) }
        if op == INS_PUSH_STR {
            // mov x8, #off ; add x17, x19, x8
            mut r = a64_imm(8, g_glob_n * 8 + g_a)
            mut r = a64(0x8B080260 | t)
        }
        if op == INS_PUSH_GLOBAL {
            if g_a < 4096 {
                // ldr x17, [x19, #8 * slot]
                mut r = a64(0xF9400260 | (g_a << 10) | t)
            } else {
                // mov x8, #(8 * slot) ; ldr x17, [x19, x8]
                mut r = a64_imm(8, g_a * 8)
                mut r = a64(0xF8686A60 | t)
            }
        }
    } else {
        if op == INS_PUSH_I64 { mut r = x64_k_imm(t, g_a) }
        if op == INS_PUSH_NULL { mut r = x64_k_imm(t, 0) }
        // lea r11, [rbx + off] ; mov r11, [rbx + 8 * slot]
        if op == INS_PUSH_STR { mut r = x64_k_rm(0, 1, 1, 0x8D, t, 3, g_glob_n * 8 + g_a) }
        if op == INS_PUSH_GLOBAL { mut r = x64_k_rm(0, 1, 1, 0x8B, t, 3, g_a * 8) }
    }
    mut r = kreg_mpush(t)
    mut g_kd = g_kd + 1
    mut r = 0
}

// pop when the top entry lies on the machine stack.
fn kreg_deep_drop() (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // add sp, sp, #16
        mut r = a64(0x910043FF)
    } else {
        // lea rsp, [rsp + 8]
        mut r = x64_k_rm(0, 1, 1, 0x8D, 4, 4, 8)
    }
    mut g_kd = g_kd - 1
    mut r = 0
}

// br_if (81) or br_ifz (82) when the condition lies on the machine
// stack: it goes into x16 (r11), since a branch leaves every register of
// the operand stack as the label expects it.
fn kreg_deep_brcond(op: i64) (r: i64)
{
    mut g_kd = g_kd - 1
    mut r = ks_sync(g_kd)
    mut r = kern_label_note(g_kd)
    if g_isa == ISA_AARCH64 {
        // ldr x16, [sp], #16 ; cbnz (cbz) x16, target
        mut r = a64_pop(16)
        if op == INS_BR_IF {
            mut r = a64_k_cbr(0xB5000000, g_a, 16)
        } else {
            mut r = a64_k_cbr(0xB4000000, g_a, 16)
        }
    } else {
        // pop r11 ; test r11, r11 ; jnz (jz) target
        mut r = kreg_mpop(11)
        mut r = x64_k_rr(0, 1, 1, 0x85, 11, 11)
        if op == INS_BR_IF {
            mut r = x64_k_jcc(1, g_a)
        } else {
            mut r = x64_k_jcc(0, g_a)
        }
    }
    mut r = 0
}

// A line written by the old code writer: it takes nin values from the
// machine stack and leaves nout (0 or 1) there.  It may change every
// register of the operand stack, so the entries below its operands wait
// in their homes.
fn kreg_generic(op: i64, nin: i64, nout: i64) (r: i64)
{
    let lo: i64 = 0
    let d: i64 = 0
    mut lo = g_kd - nin
    mut r = kreg_save(lo)
    mut r = kreg_to_stack(lo)
    mut g_kd = lo
    if g_isa == ISA_AARCH64 {
        mut r = a64_ins(op)
    } else {
        mut r = x64_ins(op)
    }
    if nout == 1 {
        if lo < kreg_tn() {
            mut d = k_push()
            mut r = kreg_mpop(kern_treg(d))
        } else {
            mut g_kd = g_kd + 1
        }
    }
    mut r = kreg_restore()
    mut r = 0
}

// 1 for the builtins the code writer of the kernels has code for: the
// float arithmetic and bounds_fail (see a64_k_builtin).
fn kreg_kbuiltin(bid: i64) (r: i64)
{
    mut r = 0
    if bid >= BI_FADD {
        if bid <= BI_I2F { mut r = 1 }
    }
    if bid == BI_FSQRT { mut r = 1 }
    if bid == BI_F32_ROUND { mut r = 1 }
    if bid == BI_BOUNDS_FAIL { mut r = 1 }
    if bid >= BI_FLT {
        if bid <= BI_FEQ { mut r = 1 }
    }
}

// 1 for the instructions the code writer of the kernels has code for
// (a64_k_ins, x64_k_ins).
fn kreg_known(op: i64) (r: i64)
{
    mut r = 0
    if op == INS_PUSH_I64 { mut r = 1 }
    if op == INS_PUSH_STR { mut r = 1 }
    if op == INS_PUSH_NULL { mut r = 1 }
    if op >= INS_PUSH_LOCAL {
        if op <= INS_POP { mut r = 1 }
    }
    if op == INS_I64_NEG { mut r = 1 }
    if op == INS_I64_EQZ { mut r = 1 }
    if op >= INS_BR {
        if op <= INS_BR_IFZ { mut r = 1 }
    }
    if op == INS_RET { mut r = 1 }
    if op == INS_RET2 { mut r = 1 }
    if op >= INS_I64_EQ {
        if op <= INS_I64_LE_U { mut r = 1 }
    }
    if k_is_binary(op) == 1 { mut r = 1 }
    if mem_type(op) >= 0 { mut r = 1 }
    if op == INS_CALL_BUILTIN { mut r = kreg_kbuiltin(g_a) }
}

// Write one instruction of a register function.  The code writer of the
// kernels takes it when it knows the instruction and every value it
// touches has a register; else one of the functions above.
fn kreg_ins(op: i64) (r: i64)
{
    let e: i64 = 0
    let n: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let fast: i64 = 0
    let done: i64 = 0
    if op == INS_PUSH_RET2 || op == INS_PUSH_RETN {
        // one more word of the results of the call just made
        if g_kr_cr > 0 {
            mut g_kr_cr = g_kr_cr + 1
            mut g_kd = g_kd + 1
        }
        mut g_kprev = 0
    } else {
        mut r = kreg_settle()
        mut n = g_b
        if op == INS_RETN { mut n = g_a }
        mut e = kreg_effect(op, n)
        if e < 0 {
            mut r = fail("internal: an instruction the code writer of register functions does not know")
            mut e = 0
        }
        mut nin = e >> 2
        mut nout = (e >> 1) & 1
        if g_kd < nin {
            mut r = fail("internal: the operand stack of a register function is empty")
            mut nin = g_kd
        }
        mut fast = 0
        if kreg_known(op) == 1 {
            if g_kd <= kreg_tn() {
                if g_kd - nin + nout <= kreg_tn() { mut fast = 1 }
            }
            // br moves no value
            if op == INS_BR { mut fast = 1 }
        }
        if fast == 1 {
            if g_isa == ISA_AARCH64 {
                mut r = a64_k_ins(op)
            } else {
                mut r = x64_k_ins(op)
            }
        } else {
            // nothing is pending for the code below: every entry that
            // has a register is in it, or a local or a constant
            mut r = ks_flags()
            mut done = 0
            if op == INS_CALL {
                mut r = call_check()
                mut r = kreg_call(0)
                mut done = 1
            }
            if op == INS_CALL_PTR {
                mut r = kreg_call(1)
                mut done = 1
            }
            if op == INS_RET {
                mut r = kreg_ret(1)
                mut done = 1
            }
            if op == INS_RET2 {
                mut r = kreg_ret(2)
                mut done = 1
            }
            if op == INS_RETN {
                mut r = kreg_ret(g_a)
                mut done = 1
            }
            if op == INS_PUSH_LOCAL {
                mut r = kreg_deep_push(g_a)
                mut done = 1
            }
            if op == INS_POP_LOCAL {
                mut r = kreg_deep_pop(g_a)
                mut done = 1
            }
            if op == INS_BR_IF || op == INS_BR_IFZ {
                mut r = kreg_deep_brcond(op)
                mut done = 1
            }
            if op == INS_POP {
                mut r = kreg_deep_drop()
                mut done = 1
            }
            if op == INS_PUSH_I64 || op == INS_PUSH_STR || op == INS_PUSH_NULL || op == INS_PUSH_GLOBAL {
                mut r = kreg_deep_value(op)
                mut done = 1
            }
            if done == 0 {
                mut r = kreg_generic(op, nin, nout)
            }
            mut g_kprev = e & 1
        }
    }
    mut r = 0
}

// === Loops of a kernel ===
//
// A line ".loop LABEL" with its .bound lines (dfvm/ASSEMBLY.md, "Loops
// of a kernel") says that the loop at the label behind it goes on for as
// long as every bound holds.  When the body is straight code on vectors,
// the number of turns is known before the first one, and this part
// writes a counted loop in front of the loop:
//
//     the number of turns; too few: to LABEL
//     the pointers, the checks of the stores, the locals behind the loop
//     the prologue
//     kernel: K turns, count down, back to kernel
//     the epilogue
//   LABEL: the loop as it is written, for the turns left
//
// The counted loop is modulo scheduled (software pipelining): a turn is
// cut into S stages of II cycles, a new turn starts every II cycles, and
// the kernel runs stage 0 of one turn together with stage 1 of the turn
// before it, and so on.  The prologue and the epilogue start and end the
// turns that overlap.  A value that lives longer than II cycles would be
// overwritten by the same value of the next turn; the kernel is written K
// times with other registers for it (modulo variable expansion).
//
//   pl_read     the text of the loop as a graph of vector instructions.
//               Whole numbers are sums of locals times constants (the
//               forms), so that an address is a pointer that moves by the
//               same distance every turn (a stream) plus a constant.
//   pl_check    what the loop needs: the steps, the bounds, which values
//               are the same in every turn (they are computed once).
//   pl_edges    which instruction needs the result of which, of this
//               turn or of the one before.
//   pl_search   the schedule: II from the least that the units of the
//               processor allow (pl_mii), the instructions in reverse
//               order, each as late as its users let it (pl_sched), and
//               registers for all values (pl_alloc).  When nothing fits,
//               or with --pipeline=1, one turn at a time in the order of
//               the text.
//   pl_emit     the code.
//
// Whatever does not fit these rules has no counted loop: the loop as it
// is written is always correct.  Two streams may overlap in memory.  The
// stores of a schedule that changes the order of the text are checked
// when the loop starts: a stream must lie beside the stored one or be the
// same.

// Give up: no counted loop, for the reason why (--loops prints the first
// one).
fn pl_no(why: string) (r: i64)
{
    if g_pl_ok == 1 { mut g_pl_why = why }
    mut g_pl_ok = 0
    mut r = 0
}

// The fields of instruction i (a row of g_pln): 0 the opcode (1 a vector
// local at the start of a turn, 2 f32x8.splat, 3 i32x8.splat), 1 and 2
// its operands (instructions, -1 for none), 3 the local, the form, the
// stream or the bits of rotl, 4 the offset in the stream, 5 the number of
// stores before it, 6 1 when it is the same in every turn, 7 its cycle,
// 8 its place (stage times instructions plus place in the kernel), 9 and
// 10 the first and the last moment of its result (a read at place p is
// moment 2p, a write 2p + 1), 11 the registers it takes in turn, 12 its
// register when field 6 is 1, 13 its stage, 14 1 when it has a cycle, 15
// the local plus 1 that has its result of the turn before at the start of
// the loop, 16 1 when that value gets its register in the prologue only,
// 17 1 when the result is needed behind the loop.
fn pl_nd(i: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_pln + i * 160 + f * 8)
}

fn pl_nds(i: i64, f: i64, v: i64) (r: i64)
{
    __mem_store(g_pln + i * 160 + f * 8, v)
    mut r = 0
}

// The fields of the local in slot k while the loop is read (a row of
// g_pls): 0 the form or the instruction plus 1 that it is now (0: not
// changed yet), 1 its uses, 2 the instruction plus 1 of its value at the
// start of a turn, 3 its step, 4 1 when a turn reads it before it
// changes it.
fn pl_sl(k: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_pls + k * 40 + f * 8)
}

fn pl_sls(k: i64, f: i64, v: i64) (r: i64)
{
    __mem_store(g_pls + k * 40 + f * 8, v)
    mut r = 0
}

// The fields of stream t (a row of g_plt): 0 its form, 1 the distance
// from turn to turn, 2 what its pointer is ahead of the turn it stands
// for, 3 and 4 the first and the last byte plus 1 of a turn, 5 1 when it
// is stored to, 6 1 for a load of bf16.
fn pl_st(t: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_plt + t * 64 + f * 8)
}

fn pl_sts(t: i64, f: i64, v: i64) (r: i64)
{
    __mem_store(g_plt + t * 64 + f * 8, v)
    mut r = 0
}

// The fields of bound i (a row of g_plb): 0 the local, 1 the constant, 2
// 1 for lt, 3 the local that is the limit, 4 1 when it is done.
fn pl_bd(i: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_plb + i * 40 + f * 8)
}

// --- Forms: a constant plus up to 4 locals times a constant ---
//
// A row of g_plf: 0 the constant, 1 the number of locals, then the slot
// and the factor of each, by slot.
fn pl_f(i: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_plf + i * 96 + f * 8)
}

// A new form that is the constant c.
fn pl_form(c: i64) (r: i64)
{
    if g_plf_n >= 2047 {
        mut r = pl_no("too many sums")
    } else {
        mut g_plf_n = g_plf_n + 1
    }
    mut r = g_plf_n - 1
    __mem_store(g_plf + r * 96, c)
    __mem_store(g_plf + r * 96 + 8, 0)
    mut r = g_plf_n - 1
}

// One more local in the form r: slot times k.
fn pl_form_put(f: i64, slot: i64, k: i64) (r: i64)
{
    let n: i64 = 0
    mut n = pl_f(f, 1)
    if k != 0 {
        if n >= 4 {
            mut r = pl_no("an address with too many locals")
        } else {
            __mem_store(g_plf + f * 96 + 16 + n * 16, slot)
            __mem_store(g_plf + f * 96 + 24 + n * 16, k)
            __mem_store(g_plf + f * 96 + 8, n + 1)
        }
    }
    mut r = 0
}

// The form a + k * b.
fn pl_form_add(a: i64, b: i64, k: i64) (r: i64)
{
    let f: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let sa: i64 = 0
    let sb: i64 = 0
    let c: i64 = 0
    mut f = pl_form(pl_f(a, 0) + k * pl_f(b, 0))
    mut i = 0
    mut j = 0
    while i < pl_f(a, 1) || j < pl_f(b, 1) {
        mut sa = 1 << 40
        mut sb = 1 << 40
        if i < pl_f(a, 1) { mut sa = pl_f(a, 2 + 2 * i) }
        if j < pl_f(b, 1) { mut sb = pl_f(b, 2 + 2 * j) }
        mut c = 0
        if sa <= sb {
            mut c = pl_f(a, 3 + 2 * i)
            mut i = i + 1
        }
        if sb <= sa {
            mut c = c + k * pl_f(b, 3 + 2 * j)
            mut j = j + 1
        }
        if sb < sa { mut sa = sb }
        mut r = pl_form_put(f, sa, c)
    }
    mut r = f
}

// 1 when the forms a and b have the same locals with the same factors.
fn pl_form_same(a: i64, b: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    if pl_f(a, 1) != pl_f(b, 1) {
        mut r = 0
    } else {
        mut i = 0
        while i < 2 * pl_f(a, 1) {
            if pl_f(a, 2 + i) != pl_f(b, 2 + i) { mut r = 0 }
            mut i = i + 1
        }
    }
}

// --- Reading the loop ---

// 1 when the last word is the name of the loop's label.
fn pl_is_label() (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if g_wl == g_pl_ll {
        mut r = 1
        mut i = 0
        while i < g_wl {
            if __byte_load(g_src, g_ws + i) != __byte_load(g_src, g_pl_lp + i) { mut r = 0 }
            mut i = i + 1
        }
    }
}

// The next word as a local of the kernel: its slot, or -1.  A use of it
// is counted when count is 1.
fn pl_local(count: i64) (r: i64)
{
    mut r = 0 - 1
    if scan_word() > 0 {
        mut r = kern_weigh_find(g_kw_ptr, g_kw_len, g_kw_n)
    }
    if r < 0 {
        mut r = pl_no("a local")
        mut r = 0 - 1
    } else {
        if count == 1 { __mem_store(g_pls + r * 40 + 8, pl_sl(r, 1) + 1) }
    }
}

// ".bound V C le LIMIT" or ".bound V C lt LIMIT", its first word read.
fn pl_bound() (r: i64)
{
    let v: i64 = 0
    let c: i64 = 0
    let lt: i64 = 0
    let lim: i64 = 0
    mut v = pl_local(0)
    mut c = scan_int()
    mut lt = 0 - 1
    if scan_word() > 0 {
        if word_is("le") == 1 { mut lt = 0 }
        if word_is("lt") == 1 { mut lt = 1 }
    }
    mut lim = pl_local(0)
    if lt < 0 { mut r = pl_no("a bound") }
    if c > 1 << 30 || c < 0 - (1 << 30) { mut r = pl_no("a bound") }
    if g_plb_n >= 32 {
        mut r = pl_no("a bound")
    } else {
        __mem_store(g_plb + g_plb_n * 40, v)
        __mem_store(g_plb + g_plb_n * 40 + 8, c)
        __mem_store(g_plb + g_plb_n * 40 + 16, lt)
        __mem_store(g_plb + g_plb_n * 40 + 24, lim)
        __mem_store(g_plb + g_plb_n * 40 + 32, 0)
        mut g_plb_n = g_plb_n + 1
    }
    mut r = 0
}

// The two stacks while the loop is read: forms and instructions.
fn pl_push(v: i64) (r: i64)
{
    if g_pl_sd >= 60 {
        mut r = pl_no("the stack")
    } else {
        __mem_store(g_pl_ss + g_pl_sd * 8, v)
        mut g_pl_sd = g_pl_sd + 1
    }
    mut r = 0
}

fn pl_pop() (r: i64)
{
    if g_pl_sd <= 0 {
        mut r = pl_no("the stack")
        mut r = pl_form(0)
    } else {
        mut g_pl_sd = g_pl_sd - 1
        mut r = __mem_load(g_pl_ss + g_pl_sd * 8)
    }
}

fn pl_vpush(v: i64) (r: i64)
{
    if g_pl_vd >= 60 {
        mut r = pl_no("the stack")
    } else {
        __mem_store(g_pl_vs + g_pl_vd * 8, v)
        mut g_pl_vd = g_pl_vd + 1
    }
    mut r = 0
}

fn pl_vpop() (r: i64)
{
    if g_pl_vd <= 0 {
        mut r = pl_no("the stack")
        mut r = 0
    } else {
        mut g_pl_vd = g_pl_vd - 1
        mut r = __mem_load(g_pl_vs + g_pl_vd * 8)
    }
}

// The instruction op with operands a and b, and fields 3, 4 and 5: the
// one that is there already, or a new one (always for a store).
fn pl_node(op: i64, a: i64, b: i64, imm: i64, off: i64, ver: i64) (r: i64)
{
    let i: i64 = 0
    let same: i64 = 0
    mut r = 0 - 1
    if op != 403 {
        mut i = 0
        while i < g_pln_n {
            if pl_nd(i, 0) == op {
                mut same = 1
                if pl_nd(i, 1) != a { mut same = 0 }
                if pl_nd(i, 2) != b { mut same = 0 }
                if pl_nd(i, 4) != off { mut same = 0 }
                if pl_nd(i, 5) != ver { mut same = 0 }
                if op == 2 || op == 3 {
                    if pl_form_same(pl_nd(i, 3), imm) == 0 { mut same = 0 }
                    if pl_f(pl_nd(i, 3), 0) != pl_f(imm, 0) { mut same = 0 }
                } else {
                    if pl_nd(i, 3) != imm { mut same = 0 }
                }
                if same == 1 {
                    mut r = i
                    mut i = g_pln_n
                }
            }
            mut i = i + 1
        }
    }
    if r < 0 {
        if g_pln_n >= 240 {
            mut r = pl_no("too many instructions")
        } else {
            mut g_pln_n = g_pln_n + 1
        }
        mut r = g_pln_n - 1
        mut i = 0
        while i < 20 {
            mut same = pl_nds(r, i, 0)
            mut i = i + 1
        }
        mut same = pl_nds(r, 0, op)
        mut same = pl_nds(r, 1, a)
        mut same = pl_nds(r, 2, b)
        mut same = pl_nds(r, 3, imm)
        mut same = pl_nds(r, 4, off)
        mut same = pl_nds(r, 5, ver)
    }
}

// The stream of the address form f.
fn pl_stream(f: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0 - 1
    mut i = 0
    while i < g_plt_n {
        if r < 0 {
            if pl_form_same(pl_st(i, 0), f) == 1 { mut r = i }
        }
        mut i = i + 1
    }
    if r < 0 {
        if g_plt_n >= 15 {
            mut r = pl_no("too many addresses")
        } else {
            mut g_plt_n = g_plt_n + 1
        }
        mut r = g_plt_n - 1
        mut i = 0
        while i < 8 {
            __mem_store(g_plt + r * 64 + i * 8, 0)
            mut i = i + 1
        }
        __mem_store(g_plt + r * 64, f)
        mut r = g_plt_n - 1
    }
}

// The offset behind a memory instruction, 0 without one.
fn pl_offset() (r: i64)
{
    mut r = 0
    if at_end() == 0 { mut r = scan_int() }
}

// One instruction of the body, its name read; op is its opcode.
fn pl_body(op: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let k: i64 = 0
    let done: i64 = 0
    mut done = 0
    if op == 64 {
        mut done = 1
        mut k = pl_local(1)
        if k >= 0 {
            mut a = pl_sl(k, 0) - 1
            if __mem_load(g_kw_vec + k * 8) == 1 {
                if a < 0 {
                    mut a = pl_node(1, 0 - 1, 0 - 1, k, 0, 0)
                    mut r = pl_sls(k, 2, a + 1)
                }
                mut r = pl_vpush(a)
            } else {
                if a < 0 {
                    mut a = pl_form(0)
                    mut r = pl_form_put(a, k, 1)
                    mut r = pl_sls(k, 4, 1)
                }
                mut r = pl_push(a)
            }
        }
    }
    if op == 65 {
        mut done = 1
        mut k = pl_local(1)
        if k >= 0 {
            if __mem_load(g_kw_vec + k * 8) == 1 {
                mut r = pl_sls(k, 0, pl_vpop() + 1)
            } else {
                mut r = pl_sls(k, 0, pl_pop() + 1)
            }
        }
    }
    if op == 1 {
        mut done = 1
        mut r = pl_push(pl_form(scan_int()))
    }
    if op == 16 || op == 17 {
        mut done = 1
        mut b = pl_pop()
        mut a = pl_pop()
        mut k = 1
        if op == 17 { mut k = 0 - 1 }
        mut r = pl_push(pl_form_add(a, b, k))
    }
    if op == 18 || op == 52 {
        // by a constant only
        mut done = 1
        mut b = pl_pop()
        mut a = pl_pop()
        if op == 18 {
            if pl_f(b, 1) != 0 {
                mut k = a
                mut a = b
                mut b = k
            }
        }
        mut k = pl_f(b, 0)
        if pl_f(b, 1) != 0 { mut r = pl_no("a product of two locals") }
        if op == 52 { mut k = 1 << (k & 63) }
        mut r = pl_push(pl_form_add(pl_form(0), a, k))
    }
    if op == 400 || op == 418 {
        mut done = 1
        mut k = 2
        if op == 418 { mut k = 3 }
        mut r = pl_vpush(pl_node(k, 0 - 1, 0 - 1, pl_pop(), 0, 0))
    }
    if op == 401 || op == 402 || op == 413 {
        mut done = 1
        mut k = op
        if op == 413 { mut k = 401 }
        mut a = pl_pop()
        mut b = pl_f(a, 0) + pl_offset()
        mut r = pl_vpush(pl_node(k, 0 - 1, 0 - 1, pl_stream(a), b, g_pl_ver))
    }
    if op == 403 {
        mut done = 1
        mut k = pl_vpop()
        mut a = pl_pop()
        mut b = pl_f(a, 0) + pl_offset()
        mut r = pl_node(403, k, 0 - 1, pl_stream(a), b, g_pl_ver)
        mut g_pl_ver = g_pl_ver + 1
    }
    if (op >= 404 && op <= 409) || (op >= 414 && op <= 417) || op == 422 {
        mut done = 1
        mut b = pl_vpop()
        mut a = pl_vpop()
        mut r = pl_vpush(pl_node(op, a, b, 0, 0, 0))
    }
    if op == 410 || op == 420 || op == 421 || op == 423 {
        mut done = 1
        mut k = 0
        if op == 423 { mut k = scan_int() }
        mut a = pl_vpop()
        mut r = pl_vpush(pl_node(op, a, 0 - 1, k, 0, 0))
    }
    if done == 0 { mut r = pl_no("an instruction of the body") }
    mut r = 0
}

// Read the loop from the line behind .loop to its branch back.  g_pl_ok
// is 1 at the end when every line of it fits.
fn pl_read() (r: i64)
{
    let part: i64 = 0
    let op: i64 = 0
    let label: i64 = 0
    let i: i64 = 0
    mut g_plf_n = 0
    mut g_pln_n = 0
    mut g_ple_n = 0
    mut g_plt_n = 0
    mut g_plb_n = 0
    mut g_pl_sd = 0
    mut g_pl_vd = 0
    mut g_pl_ver = 0
    mut i = 0
    while i < g_kw_n * 5 {
        __mem_store(g_pls + i * 8, 0)
        mut i = i + 1
    }
    // part 0: the bounds, 1: the condition, 2: the body, 3: the end
    mut part = 0
    while part < 3 && g_pl_ok == 1 {
        if next_line() == 0 {
            mut r = pl_no("the form of the loop")
        } else {
        if scan_word() > 0 {
            mut label = 0
            if g_lp < g_le {
                if __byte_load(g_src, g_lp) == ':' { mut label = 1 }
            }
            // the place in the source is no part of the loop
            if word_is(".line") == 1 { mut label = 2 }
            if word_is(".file") == 1 { mut label = 2 }
            if label == 2 {
                mut g_lp = g_le
            } else {
            if label == 1 {
                if part != 0 { mut r = pl_no("the form of the loop") }
                if pl_is_label() == 0 { mut r = pl_no("the form of the loop") }
                mut part = 1
            } else {
            if part == 0 {
                if word_is(".bound") == 1 {
                    mut r = pl_bound()
                } else {
                    mut r = pl_no("the form of the loop")
                }
            } else {
            if word_is("local") == 0 {
                mut op = mnemonic_op()
                if op < 0 { mut op = vec_mnemonic() }
                if part == 1 {
                    // the bounds say what it does; it changes nothing
                    if op == 64 {
                        mut r = pl_local(1)
                    } else {
                    if op == 82 {
                        mut part = 2
                    } else {
                        if op < 32 {
                            if op != 1 && op != 16 && op != 17 && op != 18 { mut r = pl_no("the condition") }
                        }
                        if op > 39 {
                            if op != 48 { mut r = pl_no("the condition") }
                        }
                    }
                    }
                } else {
                    if op == 80 {
                        mut r = scan_word()
                        if pl_is_label() == 0 { mut r = pl_no("the form of the loop") }
                        mut part = 3
                    } else {
                        mut r = pl_body(op)
                    }
                }
            }
            }
            }
            }
        }
        }
    }
    if g_pl_sd + g_pl_vd != 0 { mut r = pl_no("the form of the loop") }
    if g_plb_n == 0 { mut r = pl_no("the form of the loop") }
    mut r = 0
}

// --- What the loop needs ---

// The exponent k of v = 2^k, -1 for any other v.
fn pl_log2(v: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0 - 1
    mut k = 0
    while k < 62 {
        if v == 1 << k { mut r = k }
        mut k = k + 1
    }
}

// 1 when the turns change the local in slot k.
fn pl_changed(k: i64) (r: i64)
{
    mut r = 0
    if pl_sl(k, 0) != 0 {
        if pl_sl(k, 0) != pl_sl(k, 2) { mut r = 1 }
    }
}

// What the form f grows by from turn to turn.
fn pl_stride(f: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = 0
    while i < pl_f(f, 1) {
        mut r = r + pl_f(f, 3 + 2 * i) * pl_sl(pl_f(f, 2 + 2 * i), 3)
        mut i = i + 1
    }
}

// Check the loop that pl_read has read and find the steps, the streams
// and what stays the same.
fn pl_check() (r: i64)
{
    let k: i64 = 0
    let i: i64 = 0
    let f: i64 = 0
    let op: i64 = 0
    let out: i64 = 0
    let inv: i64 = 0
    let a: i64 = 0
    // the locals: a whole number grows by a constant, or no one sees it
    mut k = 0
    while k < g_kw_n {
        mut f = pl_sl(k, 0) - 1
        mut out = 0
        if __mem_load(g_kw_use + k * 8) != pl_sl(k, 1) { mut out = 1 }
        if f >= 0 && __mem_load(g_kw_vec + k * 8) == 0 {
            mut a = 0
            if pl_f(f, 1) == 1 {
                if pl_f(f, 2) == k {
                    if pl_f(f, 3) == 1 { mut a = 1 }
                }
            }
            if a == 1 {
                mut r = pl_sls(k, 3, pl_f(f, 0))
                if pl_f(f, 0) > 1 << 30 || pl_f(f, 0) < 0 - (1 << 30) { mut r = pl_no("a step") }
            } else {
                if out + pl_sl(k, 4) > 0 { mut r = pl_no("a local that does not grow by a constant") }
            }
        }
        mut k = k + 1
    }
    // the bounds
    mut i = 0
    while i < g_plb_n {
        if pl_log2(pl_sl(pl_bd(i, 0), 3)) < 0 { mut r = pl_no("the locals of a bound") }
        if pl_sl(pl_bd(i, 3), 0) != 0 { mut r = pl_no("the locals of a bound") }
        if __mem_load(g_kw_vec + pl_bd(i, 0) * 8) + __mem_load(g_kw_vec + pl_bd(i, 3) * 8) != 0 { mut r = pl_no("the locals of a bound") }
        mut i = i + 1
    }
    // the streams
    mut i = 0
    while i < g_plt_n {
        mut f = pl_st(i, 0)
        mut r = pl_sts(i, 1, pl_stride(f))
        if pl_st(i, 1) < 0 { mut r = pl_no("an address") }
        if pl_st(i, 1) > 65536 { mut r = pl_no("an address") }
        mut r = pl_sts(i, 3, 1 << 40)
        mut r = pl_sts(i, 4, 0 - (1 << 40))
        if pl_f(f, 1) == 0 { mut r = pl_no("an address") }
        mut k = 0
        while k < pl_f(f, 1) {
            mut a = pl_log2(pl_f(f, 3 + 2 * k))
            if a < 0 { mut r = pl_no("an address") }
            if a > 20 { mut r = pl_no("an address") }
            mut k = k + 1
        }
        mut i = i + 1
    }
    // the instructions
    mut g_pl_n = 0
    mut i = 0
    while i < g_pln_n {
        mut op = pl_nd(i, 0)
        mut inv = 0
        if op == 1 {
            if pl_changed(pl_nd(i, 3)) == 0 { mut inv = 1 }
        }
        if op == 2 || op == 3 {
            mut inv = 1
            mut f = pl_nd(i, 3)
            if pl_f(f, 1) > 1 { mut r = pl_no("a number that is not the same in every turn") }
            if pl_f(f, 1) == 1 {
                if pl_f(f, 3) != 1 { mut r = pl_no("a number that is not the same in every turn") }
                if pl_f(f, 0) != 0 { mut r = pl_no("a number that is not the same in every turn") }
                if pl_sl(pl_f(f, 2), 0) != 0 { mut r = pl_no("a number that is not the same in every turn") }
            }
        }
        if op >= 401 && op <= 403 {
            mut k = pl_nd(i, 3)
            mut a = pl_nd(i, 4)
            mut f = 32
            if op == 402 {
                mut f = 16
                mut r = pl_sts(k, 6, 1)
            }
            if op == 403 { mut r = pl_sts(k, 5, 1) }
            if a < pl_st(k, 3) { mut r = pl_sts(k, 3, a) }
            if a + f > pl_st(k, 4) { mut r = pl_sts(k, 4, a + f) }
            if a > 65536 { mut r = pl_no("an address") }
            if a < 0 - 65536 { mut r = pl_no("an address") }
        }
        if op >= 404 {
            mut inv = pl_nd(pl_nd(i, 1), 6)
            if pl_nd(i, 2) >= 0 {
                if pl_nd(pl_nd(i, 2), 6) == 0 { mut inv = 0 }
            }
        }
        mut r = pl_nds(i, 6, inv)
        if op > 3 && inv == 0 { mut g_pl_n = g_pl_n + 1 }
        mut i = i + 1
    }
    if g_pl_n == 0 { mut r = pl_no("nothing to do") }
    // the vector locals that the turns change: the instruction that gives
    // the new value is one of the loop
    mut k = 0
    while k < g_kw_n {
        if __mem_load(g_kw_vec + k * 8) == 1 && pl_changed(k) == 1 {
            mut f = pl_sl(k, 0) - 1
            mut out = 0
            if __mem_load(g_kw_use + k * 8) != pl_sl(k, 1) { mut out = 1 }
            if pl_sl(k, 2) != 0 { mut out = 1 }
            if out == 1 {
                if pl_nd(f, 0) <= 3 { mut r = pl_no("a vector local that gets the value of another one") }
                if pl_nd(f, 6) == 1 { mut r = pl_no("a vector local that gets the value of another one") }
                mut r = pl_nds(f, 17, 1)
            }
            if pl_sl(k, 2) != 0 {
                // two locals with one value here may have had two before
                if pl_nd(f, 15) != 0 { mut r = pl_no("a vector local that gets the value of another one") }
                mut r = pl_nds(f, 15, k + 1)
            }
        }
        mut k = k + 1
    }
    mut k = 8
    if g_isa == ISA_X86_64 { mut k = 6 }
    if g_plt_n > k { mut r = pl_no("too many addresses") }
    mut r = 0
}

// --- The processor ---

// What the instruction op with the number k (rotl) takes of unit u of
// the processor, in slots: u 0 the loads, 1 the vector unit, 2 the
// stores, 3 the decoder; u 4 is the latency in cycles.  On aarch64 a
// vector is two registers, so most instructions are two.  The numbers are
// those of a wide processor of today (an Apple P core; an x86-64 with
// AVX2); a schedule for other ones is correct too, only not as tight.
fn pl_cost(op: i64, k: i64, u: i64) (r: i64)
{
    let l: i64 = 0
    let v: i64 = 0
    let n: i64 = 0
    let lat: i64 = 0
    let s: i64 = 0
    mut l = 0
    mut s = 0
    if g_isa == ISA_AARCH64 {
        mut v = 2
        mut lat = 3
        if op == 401 {
            mut l = 2
            mut v = 0
            mut n = 1
            mut lat = 4
        }
        if op == 402 {
            mut l = 1
            mut n = 3
            mut lat = 7
        }
        if op == 403 {
            mut s = 2
            mut v = 0
            mut n = 1
            mut lat = 1
        }
        if op == 406 { mut lat = 4 }
        if op == 407 { mut lat = 10 }
        if op == 408 || op == 409 {
            mut v = 4
            mut lat = 4
        }
        if op == 410 { mut lat = 13 }
        if op == 414 {
            mut n = 4
            if g_os != OS_MACOS {
                mut v = 10
                mut n = 10
                mut lat = 8
            }
        }
        if op == 416 || op == 417 || op == 422 { mut lat = 2 }
        if op == 423 && k != 16 {
            mut v = 4
            mut lat = 4
        }
    } else {
        mut v = 1
        mut lat = 4
        if op == 401 {
            mut l = 1
            mut v = 0
            mut n = 1
            mut lat = 7
        }
        if op == 402 {
            mut l = 1
            mut v = 2
            mut lat = 9
        }
        if op == 403 {
            mut s = 1
            mut v = 0
            mut n = 1
            mut lat = 1
        }
        if op == 407 {
            mut v = 4
            mut lat = 11
        }
        if op == 410 {
            mut v = 4
            mut lat = 13
        }
        if op == 414 {
            mut v = 9
            mut lat = 8
        }
        if op == 415 {
            mut v = 4
            mut lat = 6
        }
        if op == 416 || op == 417 || op == 422 { mut lat = 1 }
        if op == 423 {
            mut v = 3
            mut lat = 2
        }
    }
    if n == 0 { mut n = v }
    mut r = lat
    if u == 0 { mut r = l }
    if u == 1 { mut r = v }
    if u == 2 { mut r = s }
    if u == 3 { mut r = n }
}

// The slots of unit u in a cycle.
fn pl_unit(u: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = 3
        if u == 1 { mut r = 4 }
        if u == 2 { mut r = 2 }
        if u == 3 { mut r = 10 }
    } else {
        mut r = 2
        if u == 1 { mut r = 3 }
        if u == 2 { mut r = 1 }
        if u == 3 { mut r = 6 }
    }
}

// 1 when the instruction i is in the loop itself.
fn pl_in(i: i64) (r: i64)
{
    mut r = 0
    if pl_nd(i, 0) > 3 {
        if pl_nd(i, 6) == 0 { mut r = 1 }
    }
}

// --- The graph ---

// Instruction v of the turn d turns after that of u must come lat cycles
// after u or later; val is 1 when it reads the result of u.  (A row of
// g_ple: u, v, lat, d, val.)
fn pl_edge(u: i64, v: i64, lat: i64, d: i64, val: i64) (r: i64)
{
    if g_ple_n >= 6000 {
        mut r = pl_no("too many dependences")
    } else {
        __mem_store(g_ple + g_ple_n * 40, u)
        __mem_store(g_ple + g_ple_n * 40 + 8, v)
        __mem_store(g_ple + g_ple_n * 40 + 16, lat)
        __mem_store(g_ple + g_ple_n * 40 + 24, d)
        __mem_store(g_ple + g_ple_n * 40 + 32, val)
        mut g_ple_n = g_ple_n + 1
    }
    mut r = 0
}

fn pl_e(i: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_ple + i * 40 + f * 8)
}

// Instruction i reads the result of x.
fn pl_edge_arg(i: i64, x: i64) (r: i64)
{
    let d: i64 = 0
    let u: i64 = 0
    mut d = 0
    mut u = x
    if x >= 0 {
        if pl_nd(x, 6) == 0 {
            if pl_nd(x, 0) == 1 {
                // the value a local has from the turn before
                mut u = pl_sl(pl_nd(x, 3), 0) - 1
                mut d = 1
            }
            mut r = pl_edge(u, i, pl_cost(pl_nd(u, 0), pl_nd(u, 3), 4), d, 1)
        }
    }
    mut r = 0
}

// All edges: the operands, and the loads and stores that may touch the
// same bytes.  Two streams with the same distance from turn to turn are
// taken as one that starts at the same address (when they do, the order
// holds; when not, pl_emit checks that they do not overlap).
fn pl_edges() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let d: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let si: i64 = 0
    let sj: i64 = 0
    let st: i64 = 0
    let on: i64 = 0
    mut i = 0
    while i < g_pln_n {
        if pl_in(i) == 1 {
            mut r = pl_edge_arg(i, pl_nd(i, 1))
            mut r = pl_edge_arg(i, pl_nd(i, 2))
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_pln_n {
        mut j = 0
        while j < g_pln_n {
            mut on = 0
            if pl_nd(i, 0) == 403 || pl_nd(j, 0) == 403 { mut on = 1 }
            if pl_nd(i, 0) < 401 || pl_nd(i, 0) > 403 { mut on = 0 }
            if pl_nd(j, 0) < 401 || pl_nd(j, 0) > 403 { mut on = 0 }
            if on == 1 {
                mut st = pl_st(pl_nd(i, 3), 1)
                if pl_st(pl_nd(j, 3), 1) != st { mut on = 0 }
            }
            if on == 1 {
                mut si = 32
                mut sj = 32
                if pl_nd(i, 0) == 402 { mut si = 16 }
                if pl_nd(j, 0) == 402 { mut sj = 16 }
                mut d = 0
                if j <= i { mut d = 1 }
                while d < 8 {
                    mut a = pl_nd(i, 4)
                    mut b = pl_nd(j, 4) + st * d
                    if a < b + sj && b < a + si {
                        mut r = pl_edge(i, j, 1, d, 0)
                    }
                    mut d = d + 1
                }
            }
            mut j = j + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// The least II: every unit has room for all instructions, and a value
// that an instruction needs from its own turn before is there.
fn pl_mii() (r: i64)
{
    let u: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let t: i64 = 0
    let best: i64 = 0
    mut best = 1
    mut u = 0
    while u < 4 {
        mut n = 0
        mut i = 0
        while i < g_pln_n {
            if pl_in(i) == 1 { mut n = n + pl_cost(pl_nd(i, 0), pl_nd(i, 3), u) }
            mut i = i + 1
        }
        mut t = (n + pl_unit(u) - 1) / pl_unit(u)
        if t > best { mut best = t }
        mut u = u + 1
    }
    mut i = 0
    while i < g_ple_n {
        if pl_e(i, 0) == pl_e(i, 1) {
            mut t = (pl_e(i, 2) + pl_e(i, 3) - 1) / pl_e(i, 3)
            if t > best { mut best = t }
        }
        mut i = i + 1
    }
    mut r = best
}

// --- The schedule ---

// Room for instruction i in cycle t (modulo ii); with put 1 it takes it.
// What one cycle has no room for goes on in the next ones.
fn pl_place(i: i64, t: i64, ii: i64, put: i64) (r: i64)
{
    let u: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let at: i64 = 0
    let free: i64 = 0
    mut r = 1
    mut u = 0
    while u < 4 {
        mut c = pl_cost(pl_nd(i, 0), pl_nd(i, 3), u)
        mut k = 0
        while c > 0 && r == 1 {
            mut at = g_plm + (u * 1024 + ((t + k) % ii + ii) % ii) * 8
            mut free = pl_unit(u) - __mem_load(at)
            if free <= 0 || k >= ii {
                mut r = 0
            } else {
                if free > c { mut free = c }
                if put == 1 { __mem_store(at, __mem_load(at) + free) }
                mut c = c - free
                mut k = k + 1
            }
        }
        mut u = u + 1
    }
}

// The latency lat at scale: 4 all of it, 3 and 2 that many quarters, 1
// one cycle.  (A processor that runs instructions out of order hides a
// part of it, and shorter ones need fewer registers.)
fn pl_lat(lat: i64, scale: i64) (r: i64)
{
    mut r = lat
    if scale == 3 { mut r = (lat * 3 + 3) / 4 }
    if scale == 2 { mut r = lat / 2 }
    if scale == 1 { mut r = 1 }
    if r < 1 { mut r = 1 }
}

// A cycle for every instruction with a new turn every ii cycles: from the
// last one to the first, each as late as those that need it allow, so
// that values live for a short time.  Returns the number of stages, 0
// when an instruction finds no place.
fn pl_sched(ii: i64, scale: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let u: i64 = 0
    let v: i64 = 0
    let lat: i64 = 0
    let hi: i64 = 0
    let lo: i64 = 0
    let t: i64 = 0
    let step: i64 = 0
    let left: i64 = 0
    let ok: i64 = 0
    let big: i64 = 0
    let first: i64 = 0
    let last: i64 = 0
    mut big = 1 << 40
    mut u = 0
    while u < 4 {
        mut j = 0
        while j < ii {
            __mem_store(g_plm + (u * 1024 + j) * 8, 0)
            mut j = j + 1
        }
        mut u = u + 1
    }
    mut i = 0
    while i < g_pln_n {
        mut r = pl_nds(i, 14, 0)
        mut i = i + 1
    }
    mut first = big
    mut last = 0 - big
    mut ok = 1
    mut i = g_pln_n - 1
    while i >= 0 && ok == 1 {
        if pl_in(i) == 1 {
            mut hi = big
            mut lo = 0 - big
            mut j = 0
            while j < g_ple_n {
                mut u = pl_e(j, 0)
                mut v = pl_e(j, 1)
                if u == i || v == i {
                    mut lat = pl_lat(pl_e(j, 2), scale) - pl_e(j, 3) * ii
                    if u == v {
                        if lat > 0 { mut ok = 0 }
                    } else {
                        if u == i {
                            if pl_nd(v, 14) == 1 {
                                if pl_nd(v, 7) - lat < hi { mut hi = pl_nd(v, 7) - lat }
                            }
                        } else {
                            if pl_nd(u, 14) == 1 {
                                if pl_nd(u, 7) + lat > lo { mut lo = pl_nd(u, 7) + lat }
                            }
                        }
                    }
                }
                mut j = j + 1
            }
            // from hi down to lo, at most ii cycles; without a later one
            // from lo up
            mut step = 0 - 1
            if hi == big {
                mut hi = 0
                if lo > 0 - big {
                    mut hi = lo
                    mut step = 1
                }
            }
            mut t = hi
            mut left = ii
            while left > 0 {
                mut v = 0
                if step > 0 || t >= lo { mut v = pl_place(i, t, ii, 0) }
                if v == 1 {
                    mut left = 0 - 1
                } else {
                    mut t = t + step
                    mut left = left - 1
                }
            }
            if left == 0 {
                mut ok = 0
            } else {
                mut r = pl_place(i, t, ii, 1)
                mut r = pl_nds(i, 7, t)
                mut r = pl_nds(i, 14, 1)
                if t < first { mut first = t }
                if t > last { mut last = t }
            }
        }
        mut i = i - 1
    }
    if ok == 1 {
        mut i = 0
        while i < g_pln_n {
            if pl_in(i) == 1 { mut r = pl_nds(i, 7, pl_nd(i, 7) - first) }
            mut i = i + 1
        }
        mut r = (last - first) / ii + 1
    } else {
        mut r = 0
    }
}

// The order of the instructions in the kernel (g_plq) and the place of
// each: by cycle, in a cycle the older turn first, then the order of the
// text.  Returns 1 when every edge goes forward in it.
fn pl_order(ii: i64, stages: i64) (r: i64)
{
    let c: i64 = 0
    let s: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let u: i64 = 0
    let v: i64 = 0
    mut n = 0
    mut c = 0
    while c < ii {
        mut s = stages - 1
        while s >= 0 {
            mut i = 0
            while i < g_pln_n {
                if pl_in(i) == 1 {
                    if pl_nd(i, 7) == s * ii + c {
                        __mem_store(g_plq + n * 8, i)
                        mut r = pl_nds(i, 8, s * g_pl_n + n)
                        mut r = pl_nds(i, 13, s)
                        mut n = n + 1
                    }
                }
                mut i = i + 1
            }
            mut s = s - 1
        }
        mut c = c + 1
    }
    mut r = 1
    mut i = 0
    while i < g_ple_n {
        mut u = pl_e(i, 0)
        mut v = pl_e(i, 1)
        if pl_nd(v, 8) + pl_e(i, 3) * g_pl_n <= pl_nd(u, 8) { mut r = 0 }
        mut i = i + 1
    }
}

// --- The registers ---

// 1 when the code of instruction i writes its result before it has read
// its operands.
fn pl_early(i: i64) (r: i64)
{
    mut r = 0
    if g_isa == ISA_AARCH64 {
        if pl_nd(i, 0) == 414 { mut r = 1 }
        if pl_nd(i, 0) == 423 { mut r = 1 }
        if pl_nd(i, 0) == 415 {
            if pl_nd(i, 1) == pl_nd(i, 2) { mut r = 1 }
        }
    }
}

// The vector registers the loop may use (g_plp, g_plp_n of them: the
// first of each pair on aarch64): those of the vector stack, which is
// empty here, and those of the locals but the ones whose value the loop
// keeps.
fn pl_pool() (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    let free: i64 = 0
    let reg: i64 = 0
    mut g_plp_n = 0
    mut i = 0
    while i < 14 {
        mut reg = 2 * i
        if g_isa == ISA_X86_64 { mut reg = i }
        mut free = 1
        mut k = 0
        while k < g_kw_n {
            if __mem_load(g_kw_vec + k * 8) == 1 && pl_changed(k) == 0 {
                if __mem_load(g_kw_use + k * 8) > 0 {
                    if kern_vreg(__mem_load(g_kw_rank + k * 8)) == reg { mut free = 0 }
                }
            }
            mut k = k + 1
        }
        if free == 1 {
            __mem_store(g_plp + g_plp_n * 8, reg)
            mut g_plp_n = g_plp_n + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// The home of vector local k: its register, or -1 in the frame.
fn pl_home(k: i64) (r: i64)
{
    mut r = kern_vreg(__mem_load(g_kw_rank + k * 8))
}

// The registers of the values that are the same in every turn: one each
// out of the pool, not the home of a local that the loop changes if there
// is another; a local in a register stays there.
fn pl_hoist() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let reg: i64 = 0
    let at: i64 = 0
    let home: i64 = 0
    mut i = 0
    while i < g_pln_n {
        if pl_nd(i, 6) == 1 {
            mut reg = 0 - 1
            if pl_nd(i, 0) == 1 { mut reg = pl_home(pl_nd(i, 3)) }
            if reg < 0 {
                mut at = 0 - 1
                mut j = 0
                while j < g_plp_n {
                    mut home = 0
                    mut k = 0
                    while k < g_kw_n {
                        if __mem_load(g_kw_vec + k * 8) == 1 && pl_changed(k) == 1 {
                            if pl_home(k) == __mem_load(g_plp + j * 8) { mut home = 1 }
                        }
                        mut k = k + 1
                    }
                    if at < 0 { mut at = j }
                    if home == 0 {
                        mut at = j
                        mut j = g_plp_n
                    }
                    mut j = j + 1
                }
                if at < 0 {
                    mut r = pl_no("too few vector registers")
                } else {
                    mut reg = __mem_load(g_plp + at * 8)
                    mut g_plp_n = g_plp_n - 1
                    while at < g_plp_n {
                        __mem_store(g_plp + at * 8, __mem_load(g_plp + at * 8 + 8))
                        mut at = at + 1
                    }
                }
            }
            mut r = pl_nds(i, 12, reg)
        }
        mut i = i + 1
    }
    mut r = 0
}

// Register number at of the pool for value j of instruction i (its
// result in the turns j, j + q, ... of the K turns of the kernel), when
// it is free at all moments of it.  g_plo has a byte for every register
// and moment.  Returns 1 when it got it.
fn pl_take(i: i64, j: i64, at: i64) (r: i64)
{
    let mom: i64 = 0
    let c: i64 = 0
    let p: i64 = 0
    let n: i64 = 0
    let row: i64 = 0
    let put: i64 = 0
    mut mom = 2 * g_pl_n * g_pl_k
    mut n = pl_nd(i, 10) - pl_nd(i, 9) + 1
    mut row = g_plo + __mem_load(g_plp + at * 8) * 4096
    mut r = 1
    mut put = 0
    while put < 2 && r == 1 {
        mut c = j
        while c < g_pl_k {
            mut p = 0
            while p < n {
                mut g_pl_at = (pl_nd(i, 9) + c * 2 * g_pl_n + p) % mom
                if put == 0 {
                    if __byte_load(row, g_pl_at) != 0 {
                        mut r = 0
                        mut p = n
                        mut c = g_pl_k
                    }
                } else {
                    __byte_store(row, g_pl_at, 1)
                }
                mut p = p + 1
            }
            mut c = c + pl_nd(i, 11)
        }
        mut put = put + 1
    }
    if r == 1 { __mem_store(g_plc + (i * 8 + j) * 8, __mem_load(g_plp + at * 8)) }
    mut r = r
}

// A register for value j of instruction i: home first when it is not -1,
// then the first that is free.  Returns 0 when none is.
fn pl_give(i: i64, j: i64, home: i64) (r: i64)
{
    let at: i64 = 0
    mut r = 0
    mut at = 0
    while at < g_plp_n {
        if __mem_load(g_plp + at * 8) == home {
            if r == 0 { mut r = pl_take(i, j, at) }
        }
        mut at = at + 1
    }
    mut at = 0
    while at < g_plp_n && r == 0 {
        mut r = pl_take(i, j, at)
        mut at = at + 1
    }
}

// The home of a local whose new value instruction i is, -1 for none.
fn pl_home_of(i: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0 - 1
    if pl_nd(i, 17) == 1 {
        mut k = 0
        while k < g_kw_n {
            if __mem_load(g_kw_vec + k * 8) == 1 {
                if pl_sl(k, 0) == i + 1 {
                    if r < 0 || pl_nd(i, 15) == k + 1 { mut r = pl_home(k) }
                }
            }
            mut k = k + 1
        }
    }
}

// Registers for the schedule of stages stages.  way 0: the values that
// live on behind the loop first, at the home of their local if that is
// free; way 1: by the moment they start.  Sets g_pl_k and returns 1, or
// 0 when there are too few registers.
fn pl_alloc(stages: i64, way: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let c: i64 = 0
    let x: i64 = 0
    let e: i64 = 0
    let q: i64 = 0
    let ok: i64 = 0
    let n2: i64 = 0
    let part: i64 = 0
    let home: i64 = 0
    mut n2 = 2 * g_pl_n
    mut ok = 1
    mut g_pl_k = 1
    mut i = 0
    while i < g_pln_n {
        if pl_in(i) == 1 && pl_nd(i, 0) != 403 {
            // the moments from its write to its last read, and to the
            // end of the epilogue when the code behind the loop needs it
            mut x = 2 * pl_nd(i, 8) + 1 - pl_early(i)
            mut r = pl_nds(i, 9, x)
            mut j = 0
            while j < g_ple_n {
                if pl_e(j, 0) == i && pl_e(j, 4) == 1 {
                    mut e = 2 * pl_nd(pl_e(j, 1), 8) + n2 * pl_e(j, 3)
                    if e > x { mut x = e }
                }
                mut j = j + 1
            }
            if pl_nd(i, 17) == 1 {
                if n2 * stages - 1 > x { mut x = n2 * stages - 1 }
            }
            mut r = pl_nds(i, 10, x)
            mut x = x - pl_nd(i, 9) + 1
            mut q = 1
            while n2 * q < x { mut q = q * 2 }
            mut r = pl_nds(i, 11, q)
            if q > g_pl_k { mut g_pl_k = q }
            // the value from before the loop can wait in its register
            // when no turn writes another one there meanwhile
            mut r = pl_nds(i, 16, 0)
            if pl_nd(i, 13) > 0 {
                if n2 * q != x { mut r = pl_nds(i, 16, 1) }
            }
        }
        mut i = i + 1
    }
    if g_pl_k > 8 { mut ok = 0 }
    if g_pl_n * g_pl_k > 2048 { mut ok = 0 }
    if ok == 1 {
        mut i = 0
        while i < g_plp_n {
            mut x = __mem_load(g_plp + i * 8)
            mut j = 0
            while j < n2 * g_pl_k {
                __byte_store(g_plo + x * 4096, j, 0)
                mut j = j + 1
            }
            mut i = i + 1
        }
    }
    mut part = way
    while part < 2 && ok == 1 {
        mut c = 0
        while c < g_pl_k && ok == 1 {
            mut i = 0
            while i < g_pl_n && ok == 1 {
                mut x = __mem_load(g_plq + i * 8)
                if pl_nd(x, 0) != 403 {
                    mut q = pl_nd(x, 11)
                    mut j = (c - pl_nd(x, 13) + 8 * g_pl_k) % g_pl_k
                    mut home = pl_home_of(x)
                    mut e = 1
                    if j >= q { mut e = 0 }
                    if way == 0 {
                        if part == 0 && pl_nd(x, 17) == 0 { mut e = 0 }
                        if part == 1 && pl_nd(x, 17) == 1 { mut e = 0 }
                    }
                    if e == 1 { mut ok = pl_give(x, j, home) }
                }
                mut i = i + 1
            }
            mut c = c + 1
        }
        mut part = part + 1
    }
    mut r = ok
}

// Find a schedule with registers: g_pl_ii, g_pl_s and g_pl_k, and g_pl_ord
// 1 when it is the order of the text.  g_pl_ok is 0 when there is none.
fn pl_search() (r: i64)
{
    let ii: i64 = 0
    let last: i64 = 0
    let scale: i64 = 0
    let s: i64 = 0
    let n: i64 = 0
    let done: i64 = 0
    let i: i64 = 0
    mut done = 0
    mut r = pl_pool()
    mut r = pl_hoist()
    if g_pl_ok == 1 && g_pl_lvl == 2 {
        mut ii = pl_mii()
        mut last = ii + ii / 4 + 4
        if last > 1000 { mut last = 1000 }
        while ii <= last {
            mut scale = 4
            while scale > 0 {
                mut s = pl_sched(ii, scale)
                if s > 0 && s <= 4 {
                    if pl_order(ii, s) == 1 {
                        mut done = pl_alloc(s, 0)
                        if done == 0 { mut done = pl_alloc(s, 1) }
                        if done == 1 {
                            mut g_pl_ii = ii
                            mut g_pl_s = s
                            mut g_pl_ord = 0
                            mut scale = 0
                            mut ii = last
                        }
                    }
                }
                mut scale = scale - 1
            }
            mut ii = ii + 1
        }
    }
    if g_pl_ok == 1 && done == 0 {
        mut n = 0
        mut i = 0
        while i < g_pln_n {
            if pl_in(i) == 1 {
                mut r = pl_nds(i, 7, n)
                mut n = n + 1
            }
            mut i = i + 1
        }
        mut r = pl_order(n, 1)
        mut done = pl_alloc(1, 0)
        if done == 0 { mut done = pl_alloc(1, 1) }
        mut g_pl_ii = n
        mut g_pl_s = 1
        mut g_pl_ord = 1
    }
    if done == 0 { mut r = pl_no("too few vector registers") }
    mut r = 0
}

// --- The code ---
//
// Around the loop the operand stacks are empty, so their registers are
// free: x0 to x7 for the pointers, x16 for the turns, x17 for the count
// and x8 for what is in between; on x86-64 rcx, rdx, rsi, rdi, r8 and rax
// for the pointers and r11 for the rest and the count.  There the number
// of turns and the count wait in the frame, in the slot of the local of
// the first bound (a slot has 32 bytes, a whole number takes 8).

// d = n
fn pe_mov(d: i64, n: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_mov(d, n)
    } else {
        mut r = x64_k_mov(d, n)
    }
    mut r = 0
}

// d = the constant v
fn pe_imm(d: i64, v: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_imm(d, v)
    } else {
        mut r = x64_k_imm(d, v)
    }
    mut r = 0
}

// The register that has the whole-number local in slot k: its own, or t,
// into which it is loaded.
fn pe_slot(k: i64, t: i64) (r: i64)
{
    mut r = kern_sreg(__mem_load(g_kw_rank + k * 8))
    if r < 0 {
        if g_isa == ISA_AARCH64 {
            // ldr x<t>, [sp, #off]
            mut r = a64(0xF94003E0 | ((kslot_off(k) / 8) << 10) | t)
        } else {
            mut r = x64_k_rm(0, 1, 1, 0x8B, t, 5, x64_kslot_off(k))
        }
        mut r = t
    }
}

// d = a + the constant c (x8 is used for a large one on aarch64)
fn pe_addi(d: i64, a: i64, c: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        if c == 0 {
            mut r = a64_mov(d, a)
        } else {
            if c > 0 && c < 4096 {
                mut r = a64(0x91000000 | (c << 10) | (a << 5) | d)
            } else {
                if c < 0 && c > 0 - 4096 {
                    mut r = a64(0xD1000000 | ((0 - c) << 10) | (a << 5) | d)
                } else {
                    mut r = a64_imm(8, c)
                    mut r = a64(0x8B080000 | (a << 5) | d)
                }
            }
        }
    } else {
        if d != a {
            mut r = x64_k_lea(d, a, 0 - 1, 0, c)
        } else {
            if c != 0 {
                if c >= 0 - 128 && c <= 127 {
                    mut r = x64_k_rr(0, 1, 1, 0x83, 0, d)
                    mut r = code8(c & 255)
                } else {
                    mut r = x64_k_rr(0, 1, 1, 0x81, 0, d)
                    mut r = code32(c)
                }
            }
        }
    }
    mut r = 0
}

// d = a + b * 2^k (on x86-64 k is 0 to 3)
fn pe_add(d: i64, a: i64, b: i64, k: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64(0x8B000000 | (b << 16) | (k << 10) | (a << 5) | d)
    } else {
        mut r = x64_k_lea(d, a, b, k, 0)
    }
    mut r = 0
}

// d = d - b, with the flags of the comparison of d with b
fn pe_sub(d: i64, b: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64(0xEB000000 | (b << 16) | (d << 5) | d)
    } else {
        mut r = x64_k_rr(0, 1, 1, 0x29, b, d)
    }
    mut r = 0
}

// d = a shifted left by k bits (k < 0: right by -k)
fn pe_shift(d: i64, a: i64, k: i64) (r: i64)
{
    if k == 0 {
        mut r = pe_mov(d, a)
    } else {
        if g_isa == ISA_AARCH64 {
            if k > 0 {
                mut r = a64(0xD3400000 | (((64 - k) & 63) << 16) | ((63 - k) << 10) | (a << 5) | d)
            } else {
                mut r = a64(0xD340FC00 | ((0 - k) << 16) | (a << 5) | d)
            }
        } else {
            mut r = x64_k_mov(d, a)
            if k > 0 {
                mut r = x64_k_rr(0, 1, 1, 0xC1, 4, d)
                mut r = code8(k)
            } else {
                mut r = x64_k_rr(0, 1, 1, 0xC1, 5, d)
                mut r = code8(0 - k)
            }
        }
    }
    mut r = 0
}

// d = the smaller of d and b, with the sign or (uns 1) without
fn pe_min(d: i64, b: i64, uns: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // cmp x<d>, x<b> ; csel x<d>, x<d>, x<b>, le (ls)
        mut r = a64_k_cmp(d, b, 0)
        if uns == 1 {
            mut r = a64(0x9A809000 | (b << 16) | (d << 5) | d)
        } else {
            mut r = a64(0x9A80D000 | (b << 16) | (d << 5) | d)
        }
    } else {
        // cmp d, b ; cmovg (cmova) d, b
        mut r = x64_k_cmp(d, b, 0)
        if uns == 1 {
            mut r = x64_k_rr(0, 1, 2, 0x0F47, d, b)
        } else {
            mut r = x64_k_rr(0, 1, 2, 0x0F4F, d, b)
        }
    }
    mut r = 0
}

// A branch to target under condition c (k_cond), or always (c 14).
fn pe_branch(c: i64, target: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_k_bcond(c, target)
    } else {
        if c == 14 {
            mut r = x64_k_jmp(target)
        } else {
            mut r = x64_k_jcc(c, target)
        }
    }
    mut r = 0
}

// A branch to a place further on that is not known yet: returns the code
// position for pe_land, which makes it end here.
fn pe_ahead(c: i64) (r: i64)
{
    mut r = pe_branch(c, g_code_pos)
    mut r = g_code_pos - 4
}

fn pe_land(at: i64) (r: i64)
{
    let d: i64 = 0
    if g_emit == 1 {
        if g_isa == ISA_AARCH64 {
            mut d = (g_code_pos - at) >> 2
            mut r = a64_word_put(at, (a64_word_at(at) & 0xFF00001F) | ((d & 524287) << 5))
        } else {
            mut r = a64_word_put(at, g_code_pos - (at + 4))
        }
    }
    mut r = 0
}

// The vector at register p and the frame of local k: load 1 or store 0.
fn pe_vslot(load: i64, p: i64, k: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_k_qpair(load, p, 31, kslot_off(k))
    } else {
        mut r = x64_kv_mem(load, p, 5, x64_kslot_off(k))
    }
    mut r = 0
}

// The vector at register n into register d.
fn pe_vmov(d: i64, n: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_vmov(d, n)
        mut r = a64_vmov(d + 1, n + 1)
    } else {
        mut r = x64_kv_mov(d, n)
    }
    mut r = 0
}

// The instruction op of the loop: the result at vector register d, the
// operands at a and b, k the bits of rotl, the memory at p + off.
fn pe_vector(op: i64, d: i64, a: i64, b: i64, k: i64, p: i64, off: i64) (r: i64)
{
    let h: i64 = 0
    let o: i64 = 0
    let n: i64 = 0
    let m: i64 = 0
    if op == 401 || op == 403 {
        mut h = 1
        mut n = d
        if op == 403 {
            mut h = 0
            mut n = a
        }
        if g_isa == ISA_AARCH64 {
            mut r = a64_k_qpair(h, n, p, off)
        } else {
            mut r = x64_kv_mem(h, n, p, off)
        }
    }
    if op == 402 {
        if g_isa == ISA_AARCH64 {
            // ldr q30, [x<p>, #off] ; shll v<d>.4s, v30.4h, #16 ;
            // shll2 v<d+1>.4s, v30.8h, #16
            mut n = p
            mut o = off
            if (o & 15) != 0 || o < 0 || o > 65520 {
                mut r = a64_imm(8, o)
                mut r = a64(0x8B080008 | (n << 5))
                mut n = 8
                mut o = 0
            }
            mut r = a64(0x3DC0001E | ((o / 16) << 10) | (n << 5))
            mut r = a64(0x2E613BC0 | d)
            mut r = a64(0x6E613BC0 | (d + 1))
        } else {
            // vpmovzxwd ymm<d>, [p + off] ; vpslld ymm<d>, ymm<d>, 16
            mut r = x64_k_vrm(2, 1, 0, 1, 0x33, d, 0 - 1, p, off)
            mut r = x64_k_vrr(1, 1, 0, 1, 0x72, 6, d, d)
            mut r = code8(16)
        }
    }
    if op == 408 || op == 409 {
        // a < b ? a : b (a > b ? a : b)
        if g_isa == ISA_AARCH64 {
            mut h = 0
            while h < 2 {
                // fcmgt v<m>.4s, ... ; then the lanes of a where it is
                // true: bif (d is a), bit (d is b) or bsl (d is m)
                mut m = 28
                if d != a && d != b { mut m = d + h }
                if op == 408 {
                    mut r = a64(0x6EA0E400 | ((a + h) << 16) | ((b + h) << 5) | m)
                } else {
                    mut r = a64(0x6EA0E400 | ((b + h) << 16) | ((a + h) << 5) | m)
                }
                if d == a {
                    mut r = a64(0x6EFC1C00 | ((b + h) << 5) | (d + h))
                } else {
                    if d == b {
                        mut r = a64(0x6EBC1C00 | ((a + h) << 5) | (d + h))
                    } else {
                        mut r = a64(0x6E601C00 | ((b + h) << 16) | ((a + h) << 5) | m)
                    }
                }
                mut h = h + 1
            }
        } else {
            mut o = 0x5D
            if op == 409 { mut o = 0x5F }
            mut r = x64_k_vrr(1, 0, 0, 1, o, d, a, b)
        }
    }
    if op == 410 {
        if g_isa == ISA_AARCH64 {
            mut r = a64(0x6EA1F800 | (a << 5) | d)
            mut r = a64(0x6EA1F800 | ((a + 1) << 5) | (d + 1))
        } else {
            mut r = x64_k_vrr(1, 0, 0, 1, 0x51, d, 0 - 1, a)
        }
    }
    mut h = 0
    if g_isa == ISA_X86_64 {
        if op == 414 {
            mut r = x64_kv_dot4v(d, a, b)
            mut h = 1
        }
        if op == 415 {
            mut r = x64_kv_haddv(d, a, b)
            mut h = 1
        }
        if op == 420 || op == 421 {
            mut o = 0
            if op == 421 { mut o = 2 }
            mut r = x64_k_vrr(1, o, 0, 1, 0x5B, d, 0 - 1, a)
            mut h = 1
        }
    }
    if h == 0 {
        if (op >= 404 && op <= 407) || (op >= 414 && op != 418 && op != 419) {
            mut g_kvpo_op = op
            mut g_kvpo_a = a
            mut g_kvpo_b = b
            mut g_kvpo_i = k
            if g_isa == ISA_AARCH64 {
                mut r = a64_kv_po_write(d)
            } else {
                mut r = x64_kv_po_write(d)
            }
        }
    }
    mut r = 0
}

// The register that instruction x's result of turn t is in (t counts
// from any multiple of K turns; -1 is the turn before).
fn pl_reg(x: i64, t: i64) (r: i64)
{
    let f: i64 = 0
    let n: i64 = 0
    mut r = 0
    if x >= 0 {
        if pl_nd(x, 6) == 1 {
            mut r = pl_nd(x, 12)
        } else {
            mut f = x
            mut n = t
            if pl_nd(x, 0) == 1 {
                mut f = pl_sl(pl_nd(x, 3), 0) - 1
                mut n = t - 1
            }
            mut r = __mem_load(g_plc + (f * 8 + (n + 64) % pl_nd(f, 11)) * 8)
        }
    }
}

// The register of the pointer of stream t.
fn pl_ptr(t: i64) (r: i64)
{
    mut r = t
    if g_isa == ISA_X86_64 {
        mut r = t + 1
        if t >= 2 { mut r = t + 4 }
        if t == 5 { mut r = 0 }
    }
}

// Instruction i for turn t, when the pointers stand for turn t - ahead.
fn pl_ins(i: i64, t: i64, ahead: i64) (r: i64)
{
    let op: i64 = 0
    let d: i64 = 0
    let p: i64 = 0
    let off: i64 = 0
    let s: i64 = 0
    mut op = pl_nd(i, 0)
    if op != 403 { mut d = pl_reg(i, t) }
    if op <= 403 {
        mut s = pl_nd(i, 3)
        mut p = pl_ptr(s)
        mut off = pl_nd(i, 4) + ahead * pl_st(s, 1) - pl_st(s, 2)
    }
    mut r = pe_vector(op, d, pl_reg(pl_nd(i, 1), t), pl_reg(pl_nd(i, 2), t), pl_nd(i, 3), p, off)
    mut r = 0
}

// What each pointer is ahead of its turn, so that the offsets fit into
// the instructions.
fn pl_bias() (r: i64)
{
    let i: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    let b: i64 = 0
    mut i = 0
    while i < g_plt_n {
        mut lo = pl_st(i, 3) - (g_pl_s - 1) * pl_st(i, 1)
        mut hi = pl_st(i, 4) + (g_pl_k - 1) * pl_st(i, 1)
        mut b = 0
        if g_isa == ISA_AARCH64 {
            if pl_st(i, 6) == 1 {
                mut b = lo
            } else {
                if lo < 0 - 1024 || hi > 1040 || (lo & 15) != 0 { mut b = lo + 1024 }
            }
        } else {
            if lo >= 0 && hi > 160 { mut b = lo + 128 }
        }
        mut r = pl_sts(i, 2, b)
        mut i = i + 1
    }
    mut r = 0
}

// The number of turns that every bound allows, less 1, into rn; a bound
// that does not hold goes to the loop at orig.  ra, rb and rc are free.
fn pl_turns(orig: i64, rn: i64, ra: i64, rb: i64, rc: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let a: i64 = 0
    let v: i64 = 0
    let lt: i64 = 0
    let first: i64 = 0
    mut first = 1
    mut i = 0
    while i < g_plb_n {
        if pl_bd(i, 4) == 0 {
            mut a = ra
            if first == 1 { mut a = rn }
            mut lt = pl_bd(i, 2)
            mut r = pe_mov(a, pe_slot(pl_bd(i, 3), a))
            // the least limit of the bounds with the same left side
            mut j = i + 1
            while j < g_plb_n {
                if pl_bd(j, 0) == pl_bd(i, 0) && pl_bd(j, 1) == pl_bd(i, 1) && pl_bd(j, 2) == lt {
                    mut r = pe_min(a, pe_slot(pl_bd(j, 3), rc), 0)
                    __mem_store(g_plb + j * 40 + 32, 1)
                }
                mut j = j + 1
            }
            // limit - (local + constant), without the sign: the distance
            // to go, which fits when the bound holds
            mut v = pe_slot(pl_bd(i, 0), rb)
            if pl_bd(i, 1) != 0 {
                mut r = pe_addi(rb, v, pl_bd(i, 1))
                mut v = rb
            }
            mut r = pe_sub(a, v)
            if lt == 1 {
                mut r = pe_branch(13, orig)
                mut r = pe_addi(a, a, 0 - 1)
            } else {
                mut r = pe_branch(11, orig)
            }
            mut r = pe_shift(a, a, 0 - pl_log2(pl_sl(pl_bd(i, 0), 3)))
            if first == 0 { mut r = pe_min(rn, a, 1) }
            mut first = 0
        }
        mut i = i + 1
    }
    mut r = 0
}

// The turns of the counted loop times c into register d (a constant from
// 0): the turns are in x16, or in the frame at at.
fn pl_times(d: i64, c: i64, at: i64) (r: i64)
{
    let k: i64 = 0
    if g_isa == ISA_AARCH64 {
        mut k = pl_log2(c)
        if k >= 0 {
            mut r = pe_shift(d, 16, k)
        } else {
            // mov x<d>, #c ; mul x<d>, x16, x<d>
            mut r = a64_imm(d, c)
            mut r = a64(0x9B007E00 | (d << 16) | d)
        }
    } else {
        // imul d, [rbp + at], c
        mut r = x64_k_rex(1, d, 0, 5, 0)
        mut r = code8(0x69)
        mut r = x64_k_modrm_mem(d, 5, at)
        mut r = code32(c)
    }
    mut r = 0
}

// Stores whose order against another stream the schedule may change: the
// streams must not overlap in the turns of the counted loop, or they
// start at the same address and move alike (pl_edges), else the loop at
// orig runs.  x and y are free registers.
fn pl_apart(orig: i64, x: i64, y: i64, at: i64) (r: i64)
{
    let s: i64 = 0
    let t: i64 = 0
    let d: i64 = 0
    let ss: i64 = 0
    let st: i64 = 0
    let j0: i64 = 0
    let j1: i64 = 0
    let j2: i64 = 0
    mut s = 0
    while s < g_plt_n {
        mut t = 0
        while t < g_plt_n {
            mut d = 0
            if pl_st(s, 5) == 1 {
                if t > s { mut d = 1 }
                if t < s && pl_st(t, 5) == 0 { mut d = 1 }
            }
            if d == 1 {
                // x = the address of t less that of s
                mut ss = pl_st(s, 1)
                mut st = pl_st(t, 1)
                mut d = ((g_pl_s - 1) * st + pl_st(t, 2)) - ((g_pl_s - 1) * ss + pl_st(s, 2))
                mut r = pe_mov(x, pl_ptr(t))
                mut r = pe_sub(x, pl_ptr(s))
                mut r = pe_addi(x, x, 0 - d)
                mut j0 = 0 - 1
                if ss == st {
                    if g_isa == ISA_AARCH64 {
                        mut r = a64_k_cmp(x, 0, 1)
                    } else {
                        mut r = x64_k_cmp(x, 0, 1)
                    }
                    mut j0 = pe_ahead(0)
                }
                // t begins behind the last byte of s
                mut r = pl_times(y, ss, at)
                mut r = pe_addi(y, y, pl_st(s, 4) - pl_st(t, 3) - ss)
                if g_isa == ISA_AARCH64 {
                    mut r = a64_k_cmp(x, y, 0)
                } else {
                    mut r = x64_k_cmp(x, y, 0)
                }
                mut j1 = pe_ahead(10)
                // s begins behind the last byte of t
                mut r = pl_times(y, st, at)
                mut r = pe_addi(y, y, pl_st(t, 4) - pl_st(s, 3) - st)
                mut r = pe_add(x, x, y, 0)
                if g_isa == ISA_AARCH64 {
                    mut r = a64_k_cmp(x, 0, 1)
                } else {
                    mut r = x64_k_cmp(x, 0, 1)
                }
                mut r = pe_branch(12, orig)
                if j0 >= 0 { mut r = pe_land(j0) }
                mut r = pe_land(j1)
            }
            mut t = t + 1
        }
        mut s = s + 1
    }
    mut r = 0
}

// The pointers: the form of each stream, at turn S - 1, and the bias.
fn pl_pointers() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let f: i64 = 0
    let p: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    let t: i64 = 0
    let first: i64 = 0
    mut t = 8
    if g_isa == ISA_X86_64 { mut t = 11 }
    mut i = 0
    while i < g_plt_n {
        mut f = pl_st(i, 0)
        mut p = pl_ptr(i)
        mut first = 1
        mut j = 0
        while j < pl_f(f, 1) {
            mut k = pl_log2(pl_f(f, 3 + 2 * j))
            mut v = pe_slot(pl_f(f, 2 + 2 * j), t)
            if first == 1 {
                mut r = pe_shift(p, v, k)
            } else {
                if g_isa == ISA_X86_64 && k > 3 {
                    mut r = pe_shift(t, v, k)
                    mut v = t
                    mut k = 0
                }
                mut r = pe_add(p, p, v, k)
            }
            mut first = 0
            mut j = j + 1
        }
        mut r = pe_addi(p, p, (g_pl_s - 1) * pl_st(i, 1) + pl_st(i, 2))
        mut i = i + 1
    }
    mut r = 0
}

// The whole-number locals as the counted loop leaves them.
fn pl_steps(at: i64) (r: i64)
{
    let k: i64 = 0
    let reg: i64 = 0
    let c: i64 = 0
    let v: i64 = 0
    mut k = 0
    while k < g_kw_n {
        mut c = pl_sl(k, 3)
        if c != 0 {
            mut reg = kern_sreg(__mem_load(g_kw_rank + k * 8))
            if g_isa == ISA_AARCH64 {
                if pl_log2(c) >= 0 {
                    // add x<v>, x<v>, x16, lsl #k
                    mut v = pe_slot(k, 8)
                    mut r = a64(0x8B100000 | (pl_log2(c) << 10) | (v << 5) | v)
                    if reg < 0 {
                        // str x8, [sp, #off]
                        mut r = a64(0xF90003E8 | ((kslot_off(k) / 8) << 10))
                    }
                } else {
                    // in a register (pl_fits)
                    mut r = pl_times(8, c, at)
                    mut r = pe_add(reg, reg, 8, 0)
                }
            } else {
                mut r = pl_times(11, c, at)
                if reg >= 0 {
                    mut r = x64_k_rr(0, 1, 1, 0x01, 11, reg)
                } else {
                    // add [rbp + slot], r11
                    mut r = x64_k_rm(0, 1, 1, 0x01, 11, 5, x64_kslot_off(k))
                }
            }
        }
        mut k = k + 1
    }
    mut r = 0
}

// 1 when the code behind the loop, or its next turn, needs the value
// that the turns give the vector local k.
fn pl_kept(k: i64) (r: i64)
{
    mut r = 0
    if __mem_load(g_kw_vec + k * 8) == 1 && pl_changed(k) == 1 {
        if pl_sl(k, 2) != 0 { mut r = 1 }
        if __mem_load(g_kw_use + k * 8) != pl_sl(k, 1) { mut r = 1 }
    }
}

// The vector locals between their homes and the registers of the
// counted loop: into 1, before it, the values the first turn starts with;
// into 0, behind it, those of the last turn.  They are moved straight when
// no move writes a register that another one reads, else through the
// frame.
fn pl_locals(into: i64) (r: i64)
{
    let k: i64 = 0
    let j: i64 = 0
    let f: i64 = 0
    let reg: i64 = 0
    let home: i64 = 0
    let pass: i64 = 0
    let via: i64 = 0
    let on: i64 = 0
    let t: i64 = 0
    mut t = g_pl_s - 2
    if into == 1 { mut t = 0 - 1 }
    mut via = 0
    // pass 0: look for a conflict, 1: the stores, 2: the moves and loads
    mut pass = 0
    while pass < 3 {
        mut k = 0
        while k < g_kw_n {
            mut on = 0
            if pl_kept(k) == 1 { mut on = 1 }
            if into == 1 && pl_sl(k, 2) == 0 { mut on = 0 }
            if on == 1 {
                mut f = pl_sl(k, 0) - 1
                mut reg = pl_reg(f, t)
                mut home = pl_home(k)
                if into == 1 && pl_nd(f, 16) == 1 {
                    // into its register in the prologue
                    if pass == 1 && home >= 0 { mut r = pe_vslot(0, home, k) }
                    mut on = 0
                }
                if reg == home { mut on = 0 }
            }
            if on == 1 {
                if pass == 0 {
                    mut j = 0
                    while j < g_kw_n {
                        if j != k && pl_kept(j) == 1 {
                            mut f = pl_reg(pl_sl(j, 0) - 1, t)
                            if into == 1 {
                                if pl_home(j) == reg { mut via = 1 }
                            } else {
                                if f == home { mut via = 1 }
                            }
                        }
                        mut j = j + 1
                    }
                }
                if into == 1 {
                    if pass == 1 && via == 1 && home >= 0 { mut r = pe_vslot(0, home, k) }
                    if pass == 2 {
                        if via == 1 || home < 0 {
                            mut r = pe_vslot(1, reg, k)
                        } else {
                            mut r = pe_vmov(reg, home)
                        }
                    }
                } else {
                    if pass == 1 {
                        if via == 1 || home < 0 { mut r = pe_vslot(0, reg, k) }
                    }
                    if pass == 2 && home >= 0 {
                        if via == 1 {
                            mut r = pe_vslot(1, home, k)
                        } else {
                            mut r = pe_vmov(home, reg)
                        }
                    }
                }
            }
            mut k = k + 1
        }
        mut pass = pass + 1
    }
    mut r = 0
}

// The values that are the same in every turn, in the order of the text.
fn pl_invariants() (r: i64)
{
    let i: i64 = 0
    let op: i64 = 0
    let reg: i64 = 0
    let t: i64 = 0
    let f: i64 = 0
    mut i = 0
    while i < g_pln_n {
        if pl_nd(i, 6) == 1 {
            mut op = pl_nd(i, 0)
            mut reg = pl_nd(i, 12)
            if op == 1 {
                if pl_home(pl_nd(i, 3)) < 0 { mut r = pe_vslot(1, reg, pl_nd(i, 3)) }
            }
            if op == 2 || op == 3 {
                mut t = 8
                if g_isa == ISA_X86_64 { mut t = 11 }
                mut f = pl_nd(i, 3)
                if pl_f(f, 1) == 0 {
                    mut r = pe_imm(t, pl_f(f, 0))
                } else {
                    mut t = pe_slot(pl_f(f, 2), t)
                }
                mut r = pe_splat(op, reg, t)
            }
            if op > 3 {
                mut r = pe_vector(op, reg, pl_reg(pl_nd(i, 1), 0), pl_reg(pl_nd(i, 2), 0), pl_nd(i, 3), 0, 0)
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// The number in register t in every lane of the vector at register d, as
// f32x8.splat (op 2) or i32x8.splat (op 3) does it.
fn pe_splat(op: i64, d: i64, t: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        if op == 2 {
            // fmov d30, x<t> ; fcvt s30, d30 ; dup v<d>.4s, v30.s[0]
            mut r = a64(0x9E67001E | (t << 5))
            mut r = a64(0x1E6243DE)
            mut r = a64(0x4E0407C0 | d)
        } else {
            // dup v<d>.4s, w<t>
            mut r = a64(0x4E040C00 | (t << 5) | d)
        }
        mut r = a64_vmov(d + 1, d)
    } else {
        if op == 2 {
            mut r = x64_k_movq_to(d, t)
            mut r = x64_k_sse(0xF2, 0, 0x5A, d, d, d)
            mut r = x64_k_vrr(2, 1, 0, 1, 0x18, d, 0 - 1, d)
        } else {
            mut r = x64_k_sse(0x66, 0, 0x6E, d, t, 0 - 1)
            mut r = x64_k_vrr(2, 1, 0, 1, 0x58, d, 0 - 1, d)
        }
    }
    mut r = 0
}

// What pl_emit cannot write: too many streams for the checks of the
// stores, a step that needs a register more than there are.
fn pl_fits() (r: i64)
{
    let k: i64 = 0
    let s: i64 = 0
    mut s = 0
    mut k = 0
    while k < g_plt_n {
        if pl_st(k, 5) == 1 { mut s = 1 }
        mut k = k + 1
    }
    if s == 1 && g_pl_ord == 0 && g_plt_n > 1 {
        mut k = 6
        if g_isa == ISA_X86_64 { mut k = 5 }
        if g_plt_n > k { mut r = pl_no("too many addresses for the checks of the stores") }
    }
    if g_isa == ISA_AARCH64 {
        mut k = 0
        while k < g_kw_n {
            if pl_sl(k, 3) != 0 {
                if pl_log2(pl_sl(k, 3)) < 0 && kern_sreg(__mem_load(g_kw_rank + k * 8)) < 0 { mut r = pl_no("a step") }
            }
            mut k = k + 1
        }
    }
    mut r = 0
}

// The counted loop, in front of the loop at orig.
fn pl_emit(orig: i64) (r: i64)
{
    let k: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    let x: i64 = 0
    let s: i64 = 0
    let head: i64 = 0
    let at: i64 = 0
    mut k = pl_log2(g_pl_k)
    mut r = pl_bias()
    // the turns: rn = turns - 1, at least S - 1 + K of them; then the
    // passes m = (turns - (S - 1)) / K, and the turns of the counted loop
    if g_isa == ISA_AARCH64 {
        mut r = pl_turns(orig, 16, 0, 1, 2)
        if g_pl_s + g_pl_k > 2 {
            mut r = a64_k_cmp(16, g_pl_s + g_pl_k - 2, 1)
            mut r = pe_branch(3, orig)
        }
        mut r = pe_addi(17, 16, 2 - g_pl_s)
        mut r = pe_shift(17, 17, 0 - k)
        mut r = pe_shift(16, 17, k)
        mut r = pe_addi(16, 16, g_pl_s - 1)
    } else {
        mut at = x64_kslot_off(pl_bd(0, 0)) + 16
        mut r = pl_turns(orig, 11, 0, 1, 2)
        if g_pl_s + g_pl_k > 2 {
            mut r = x64_k_cmp(11, g_pl_s + g_pl_k - 2, 1)
            mut r = pe_branch(3, orig)
        }
        mut r = pe_addi(11, 11, 2 - g_pl_s)
        mut r = pe_shift(11, 11, 0 - k)
        mut r = x64_k_rm(0, 1, 1, 0x89, 11, 5, at - 8)
        mut r = pe_shift(11, 11, k)
        mut r = pe_addi(11, 11, g_pl_s - 1)
        mut r = x64_k_rm(0, 1, 1, 0x89, 11, 5, at)
    }
    mut r = pl_pointers()
    if g_pl_ord == 0 {
        if g_isa == ISA_AARCH64 {
            mut r = pl_apart(orig, 6, 7, 0)
        } else {
            mut r = pl_apart(orig, 11, 0, at)
        }
    }
    mut r = pl_steps(at)
    mut r = pl_locals(1)
    mut r = pl_invariants()
    if g_isa == ISA_X86_64 { mut r = x64_k_rm(0, 1, 1, 0x8B, 11, 5, at - 8) }
    // the prologue: the pointers stand for turn S - 1
    mut c = 0
    while c < g_pl_s - 1 {
        mut i = 0
        while i < g_pl_n {
            mut x = __mem_load(g_plq + i * 8)
            mut s = pl_nd(x, 13)
            if s <= c {
                mut r = pl_ins(x, c - s, c - s - (g_pl_s - 1))
            }
            if s == c + 1 && pl_nd(x, 15) != 0 && pl_nd(x, 16) == 1 {
                mut r = pe_vslot(1, pl_reg(x, 0 - 1), pl_nd(x, 15) - 1)
            }
            mut i = i + 1
        }
        mut c = c + 1
    }
    mut r = pl_align()
    mut head = g_code_pos
    mut c = 0
    while c < g_pl_k {
        mut i = 0
        while i < g_pl_n {
            mut x = __mem_load(g_plq + i * 8)
            mut s = pl_nd(x, 13)
            mut r = pl_ins(x, g_pl_s - 1 + c - s, c - s)
            mut i = i + 1
        }
        mut c = c + 1
    }
    mut i = 0
    while i < g_plt_n {
        mut r = pe_addi(pl_ptr(i), pl_ptr(i), pl_st(i, 1) * g_pl_k)
        mut i = i + 1
    }
    if g_isa == ISA_AARCH64 {
        // subs x17, x17, #1
        mut r = a64(0xF1000631)
    } else {
        // sub r11, 1
        mut r = x64_k_rr(0, 1, 1, 0x83, 5, 11)
        mut r = code8(1)
    }
    mut r = pe_branch(1, head)
    // the epilogue: the pointers stand for the first turn that has not
    // started
    mut c = 0
    while c < g_pl_s - 1 {
        mut i = 0
        while i < g_pl_n {
            mut x = __mem_load(g_plq + i * 8)
            mut s = pl_nd(x, 13)
            if s > c { mut r = pl_ins(x, g_pl_s - 1 + c - s, c - s) }
            mut i = i + 1
        }
        mut c = c + 1
    }
    mut r = pl_locals(0)
}

// The head of the counted loop at a multiple of 32 bytes.
fn pl_align() (r: i64)
{
    while (g_code_pos & 31) != 0 {
        if g_isa == ISA_AARCH64 {
            mut r = a64(0xD503201F)
        } else {
            if (g_code_pos & 31) <= 28 {
                // nop dword [rax]
                mut r = code32(0x00401F0F)
            } else {
                mut r = code8(0x90)
            }
        }
    }
    mut r = 0
}

// ".loop LABEL": the counted loop in front of the loop at that label,
// when it can have one.
fn do_loop() (r: i64)
{
    let pos: i64 = 0
    let line: i64 = 0
    let lp: i64 = 0
    let le: i64 = 0
    let orig: i64 = 0
    let idx: i64 = 0
    let errors: i64 = 0
    let mute: i64 = 0
    let on: i64 = 0
    if g_kern == 0 { mut r = fail(".loop belongs in a .kernel") }
    if scan_word() == 0 { mut r = fail("expected the label of the loop") }
    mut g_pl_lp = g_ws
    mut g_pl_ll = g_wl
    mut on = 0
    if g_kern == 1 && g_fmt >= 2 && g_isa < 2 && g_errors == 0 { mut on = 1 }
    // AVX2 only on x86-64: SSE2 has half the registers
    if g_isa == ISA_X86_64 && g_kavx == 0 { mut on = 0 }
    if g_pl_lvl == 0 || g_kprev == 1 { mut on = 0 }
    if on == 1 {
        mut r = kern_label_sync()
        if g_kd + g_kvd != 0 { mut on = 0 }
    }
    if on == 1 {
        mut pos = g_pos
        mut line = g_line
        mut lp = g_lp
        mut le = g_le
        mut errors = g_errors
        mut mute = g_kb_mute
        mut g_kb_mute = 1
        mut g_pl_ok = 1
        mut r = pl_read()
        if g_pl_ok == 1 { mut r = pl_check() }
        if g_pl_ok == 1 { mut r = pl_edges() }
        if g_pl_ok == 1 { mut r = pl_search() }
        if g_pl_ok == 1 { mut r = pl_fits() }
        // an error in these lines is found again when they are read as
        // the loop itself
        mut g_errors = errors
        mut g_kb_mute = mute
        mut g_pos = pos
        mut g_line = line
        mut g_lp = lp
        mut g_le = le
        if g_pl_ok == 1 {
            mut orig = g_code_pos
            if g_phase == 2 {
                mut idx = sym_find(3, g_scope, g_pl_lp, g_pl_ll)
                if idx >= 0 { mut orig = __mem_load(g_sym_val + idx * 8) }
            }
            mut r = pl_emit(orig)
        }
        if g_phase == 2 && g_pl_rep == 1 { mut r = pl_report() }
    }
    mut r = 0
}

// --loops: what became of the loop, on standard error.
fn pl_report() (r: i64)
{
    mut r = put(2, g_in_path)
    mut r = put(2, ":")
    mut r = put_num(2, g_line)
    if g_pl_ok == 0 {
        mut r = put(2, ": loop as written: ")
        mut r = put(2, g_pl_why)
    } else {
        if g_pl_ord == 1 {
            mut r = put(2, ": counted loop, one turn at a time")
        } else {
            mut r = put(2, ": counted loop, ")
            mut r = put_num(2, g_pl_s)
            mut r = put(2, " stages of ")
            mut r = put_num(2, g_pl_ii)
            mut r = put(2, " cycles (at least ")
            mut r = put_num(2, pl_mii())
            mut r = put(2, "), ")
            mut r = put_num(2, g_pl_k)
            mut r = put(2, " turns in the kernel")
        }
    }
    mut r = put_nl(2)
}

// ".bound V C le LIMIT": read by pl_read; here only its words are
// checked.
fn do_bound() (r: i64)
{
    let ok: i64 = 0
    if g_kern == 0 { mut r = fail(".bound belongs in a .kernel") }
    if scan_word() > 0 {
        if local_find() < 0 { mut r = fail_word("unknown local") }
    } else {
        mut r = fail("expected a local")
    }
    mut r = scan_int()
    mut ok = 0
    if scan_word() > 0 {
        if word_is("le") == 1 { mut ok = 1 }
        if word_is("lt") == 1 { mut ok = 1 }
    }
    if ok == 0 { mut r = fail("expected le or lt") }
    if scan_word() > 0 {
        if local_find() < 0 { mut r = fail_word("unknown local") }
    } else {
        mut r = fail("expected a local")
    }
    mut r = 0
}

// === WebAssembly ===
//
// --target=web writes a WebAssembly module: the program for a browser (or
// any other host that runs WebAssembly).  dfvm/ASSEMBLY.md, "The web",
// describes the module from the outside.  How the code is made:
//
//   - A DFVM function is a WebAssembly function whose parameters and one
//     result are i64.  Its slots are locals.  The operand stack of the
//     DFVM is the stack of WebAssembly between two labels; what lies on it
//     at a label or a branch waits in locals of its own (the stack
//     locals, one for each depth), because a WebAssembly block cannot
//     see the values below it.
//   - A global is a mutable global of the module.  An address is a number
//     of 32 bits: the upper half of the i64 is ignored.
//   - A function value is the number of the function in the table of the
//     module, from 1 on.
//   - WebAssembly has no branch to a label, only out of a block (forward)
//     and to the head of a loop (back).  wa_shape puts the blocks and
//     loops around the labels.  Where a branch enters a loop from the
//     side that is not possible; then, and in every coroutine, the code
//     is a loop around a table of its labels (br_table), and a branch
//     back sets the number of the label and goes round the loop.
//   - A coroutine is a function without parameters.  Global number 1 of
//     the module holds its frame, which is laid out as for machine code
//     (see "Coroutines"), except that +0 is the number of the label where
//     it goes on and +8 its function value.
//   - A function of the host has a small function in front of it (a
//     shim) that turns the 64-bit words of the DFVM into the types of the
//     declaration, and an exported function has one for the other way.
//
// A module holds only the functions that can be reached from main and the
// exported functions.  So phase 2 runs twice: the first run (g_w_dry 1)
// notes which function uses which, the second writes the code.

// 1 when the output is a WebAssembly module.
fn is_web() (r: i64)
{
    mut r = 0
    if g_isa == ISA_WASM {
        if g_fmt >= 2 { mut r = 1 }
    }
}

// --- buffers ---

// A buffer that grows: its address, its length and its size in bytes.
fn wb_new() (r: i64)
{
    let b: i64 = 0
    mut b = alloc(24)
    __mem_store(b, alloc(65536))
    __mem_store(b + 8, 0)
    __mem_store(b + 16, 65536)
    mut r = b
}

// Make room for n more bytes in the buffer b.
fn wb_room(b: i64, n: i64) (r: i64)
{
    let cap: i64 = 0
    let len: i64 = 0
    let old: i64 = 0
    let new: i64 = 0
    let i: i64 = 0
    mut cap = __mem_load(b + 16)
    mut len = __mem_load(b + 8)
    if len + n > cap {
        while len + n > cap {
            mut cap = cap * 2
        }
        mut old = __mem_load(b)
        mut new = alloc(cap)
        mut i = 0
        while i < len {
            __byte_store(new, i, __byte_load(old, i))
            mut i = i + 1
        }
        __mem_store(b, new)
        __mem_store(b + 16, cap)
    }
    mut r = 0
}

fn wb8(b: i64, v: i64) (r: i64)
{
    let len: i64 = 0
    mut len = __mem_load(b + 8)
    if len >= __mem_load(b + 16) {
        mut r = wb_room(b, 1)
    }
    __byte_store(__mem_load(b), len, v & 255)
    __mem_store(b + 8, len + 1)
    mut r = 0
}

// An unsigned number, 7 bits a byte (LEB128).
fn wbu(b: i64, v: i64) (r: i64)
{
    let w: i64 = 0
    mut w = v
    while w >= 128 {
        mut r = wb8(b, (w & 127) | 128)
        mut w = w >> 7
    }
    mut r = wb8(b, w)
}

// A signed number, 7 bits a byte.
fn wbs(b: i64, v: i64) (r: i64)
{
    let w: i64 = 0
    let c: i64 = 0
    let more: i64 = 0
    mut w = v
    mut more = 1
    while more == 1 {
        mut c = w & 127
        mut w = w >> 7
        if w == 0 {
            if (c & 64) == 0 { mut more = 0 }
        }
        if w == 0 - 1 {
            if (c & 64) != 0 { mut more = 0 }
        }
        if more == 1 { mut c = c | 128 }
        mut r = wb8(b, c)
    }
    mut r = 0
}

// The n bytes at src.
fn wb_copy(b: i64, src: string, n: i64) (r: i64)
{
    let i: i64 = 0
    let at: i64 = 0
    mut r = wb_room(b, n)
    mut at = __mem_load(b) + __mem_load(b + 8)
    mut i = 0
    while i < n {
        __byte_store(at, i, __byte_load(src, i))
        mut i = i + 1
    }
    __mem_store(b + 8, __mem_load(b + 8) + n)
    mut r = 0
}

// The bytes of buffer c, with their number in front.
fn wb_sized(b: i64, c: i64) (r: i64)
{
    mut r = wbu(b, __mem_load(c + 8))
    mut r = wb_copy(b, __mem_load(c), __mem_load(c + 8))
}

// A name: its length and its bytes.
fn wb_name(b: i64, p: string, n: i64) (r: i64)
{
    mut r = wbu(b, n)
    mut r = wb_copy(b, p, n)
}

// The body being written: one byte, an unsigned and a signed number.
fn w8(v: i64) (r: i64)
{
    mut r = wb8(g_w_body, v)
}

fn wu(v: i64) (r: i64)
{
    mut r = wbu(g_w_body, v)
}

fn ws(v: i64) (r: i64)
{
    mut r = wbs(g_w_body, v)
}

// --- types of the host ---

// The type named by the last word of a .extern or .export line: 1 i8,
// 2 u8, 3 i16, 4 u16, 5 i32, 6 u32, 7 i64, 8 u64, 9 f32, 10 f64, 12 bool,
// 13 string, and 16 + the number of T for a slice [T] (27 is [bf16]).  0
// for any other word.
fn host_type_word() (r: i64)
{
    mut r = 0
    if word_is("i8") == 1 { mut r = 1 }
    if word_is("u8") == 1 { mut r = 2 }
    if word_is("i16") == 1 { mut r = 3 }
    if word_is("u16") == 1 { mut r = 4 }
    if word_is("i32") == 1 { mut r = 5 }
    if word_is("u32") == 1 { mut r = 6 }
    if word_is("i64") == 1 { mut r = 7 }
    if word_is("u64") == 1 { mut r = 8 }
    if word_is("f32") == 1 { mut r = 9 }
    if word_is("f64") == 1 { mut r = 10 }
    if word_is("bool") == 1 { mut r = 12 }
    if word_is("string") == 1 { mut r = 13 }
    if word_is("[i8]") == 1 { mut r = 17 }
    if word_is("[u8]") == 1 { mut r = 18 }
    if word_is("[i16]") == 1 { mut r = 19 }
    if word_is("[u16]") == 1 { mut r = 20 }
    if word_is("[i32]") == 1 { mut r = 21 }
    if word_is("[u32]") == 1 { mut r = 22 }
    if word_is("[i64]") == 1 { mut r = 23 }
    if word_is("[u64]") == 1 { mut r = 24 }
    if word_is("[f32]") == 1 { mut r = 25 }
    if word_is("[f64]") == 1 { mut r = 26 }
    if word_is("[bf16]") == 1 { mut r = 27 }
}

// The types of a declaration: they go into g_wh_types from place
// g_wh_types_n on.  Returns how many there are and sets g_hd_res to the
// type of the result, 0 without one.
fn host_types() (r: i64)
{
    let n: i64 = 0
    let t: i64 = 0
    let more: i64 = 0
    mut n = 0
    mut g_hd_res = 0
    mut more = 1
    while more == 1 {
        if scan_word() == 0 {
            mut more = 0
        } else {
            mut t = host_type_word()
            if t == 0 {
                mut r = fail_word("unknown type of a function of the host")
                mut more = 0
            } else {
                if n >= 64 {
                    mut r = fail("a function of the host takes at most 64 parameters")
                    mut more = 0
                } else {
                    __byte_store(g_wh_types, g_wh_types_n + n, t)
                    mut n = n + 1
                }
            }
        }
    }
    if skip_char(':') == 1 {
        if scan_word() == 0 {
            mut r = fail("expected the type of the result after ':'")
        } else {
            mut g_hd_res = host_type_word()
            if g_hd_res == 0 {
                mut r = fail_word("unknown type of a function of the host")
            }
        }
    }
    mut r = n
}

// The number of slots that the n types at place par take: a slice takes
// two, its address and its length.
fn host_slots(par: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = 0
    while i < n {
        mut r = r + 1
        if __byte_load(g_wh_types, par + i) > 16 { mut r = r + 1 }
        mut i = i + 1
    }
}

// ".extern @NAME TYPE ... : TYPE": a function of the host.  A program for
// another system finds it when its object files are linked, and the types
// are not used there, except with the C library (g_libc), where they say
// how the function of C is called.  The table is made in phase 1, or in
// phase 0 with the C library.
fn do_extern() (r: i64)
{
    let idx: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    let n: i64 = 0
    let when: i64 = 0
    mut when = 1
    if g_libc == 1 {
        mut when = 0
    }
    if scan_at_name() > 0 {
        mut np = g_ws
        mut nl = g_wl
        mut n = host_types()
        if (g_libc == 1) & (g_hd_res == 13) {
            // the string that C gives is copied (rt.str_cat)
            if g_rtl_need < 1 { mut g_rtl_need = 1 }
        }
        if g_phase == when {
            mut idx = sym_add(5, 0, np, nl)
            if idx >= 0 {
                if g_wh_n >= 4096 {
                    mut r = fail("too many functions of the host (limit 4096)")
                } else {
                    __mem_store(g_sym_val + idx * 8, g_wh_n)
                    mut r = wa_host(g_src + np, nl, n, g_hd_res)
                    __mem_store(g_wh_txt + (g_wh_n - 1) * 8, g_le - np)
                }
            }
        }
    }
    mut r = 0
}

// One more function of the host; its n types are at the end of
// g_wh_types.
fn wa_host(name: string, len: i64, n: i64, res: i64) (r: i64)
{
    __mem_store(g_wh_name + g_wh_n * 8, name)
    __mem_store(g_wh_len + g_wh_n * 8, len)
    __mem_store(g_wh_par + g_wh_n * 8, g_wh_types_n)
    __mem_store(g_wh_np + g_wh_n * 8, n)
    __mem_store(g_wh_res + g_wh_n * 8, res)
    mut g_wh_types_n = g_wh_types_n + n
    mut g_wh_n = g_wh_n + 1
    mut r = 0
}

// ".export @NAME TYPE ... : TYPE": a function of the program that the
// host may call.
fn do_export() (r: i64)
{
    let idx: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    let n: i64 = 0
    let f: i64 = 0
    let i: i64 = 0
    if scan_at_name() > 0 {
        mut np = g_ws
        mut nl = g_wl
        mut n = host_types()
        if g_libc == 1 {
            // a string from C is copied (rt.str_cat)
            mut i = 0
            while i < n {
                if __byte_load(g_wh_types, g_wh_types_n + i) == 13 {
                    if g_rtl_need < 1 { mut g_rtl_need = 1 }
                }
                mut i = i + 1
            }
        }
        if g_phase == 1 {
            mut idx = sym_add(6, 0, np, nl)
            if idx >= 0 {
                if g_wx_n >= 4096 {
                    mut r = fail("too many exported functions (limit 4096)")
                } else {
                    __mem_store(g_wx_sym + g_wx_n * 8, idx)
                    __mem_store(g_wx_par + g_wx_n * 8, g_wh_types_n)
                    __mem_store(g_wx_np + g_wx_n * 8, n)
                    __mem_store(g_wx_res + g_wx_n * 8, g_hd_res)
                    __mem_store(g_wx_txt + g_wx_n * 8, g_le - np)
                    __mem_store(g_sym_val + idx * 8, g_wx_n)
                    mut g_wh_types_n = g_wh_types_n + n
                    mut g_wx_n = g_wx_n + 1
                }
            }
        } else {
            mut f = sym_find(2, 0, np, nl)
            if f < 0 {
                mut r = fail_at("unknown function", np, nl)
            } else {
                mut f = __mem_load(g_sym_aux + f * 8)
                mut idx = sym_find(6, 0, np, nl)
                mut idx = __mem_load(g_sym_val + idx * 8)
                __mem_store(g_wx_fn + idx * 8, f)
                if __mem_load(g_fn_coro + f * 8) == 1 {
                    mut r = fail_at("a coroutine cannot be exported", np, nl)
                }
                if host_slots(__mem_load(g_wx_par + idx * 8), n) != __mem_load(g_fn_params + f * 8) {
                    mut r = fail_at("the types are not those of the parameters of the function", np, nl)
                }
            }
        }
    }
    mut r = 0
}

// The number of the function of the host named by the last word, or -1
// after an error.
fn host_operand() (r: i64)
{
    let idx: i64 = 0
    mut idx = sym_find(5, 0, g_ws, g_wl)
    if idx < 0 {
        mut r = fail_word("unknown function (one of the host needs an .extern line)")
        mut r = 0 - 1
    } else {
        mut r = __mem_load(g_sym_val + idx * 8)
    }
}

// The tables of the .extern and .export lines, for every target.
fn host_init() (r: i64)
{
    mut g_wh_name = alloc(32768)
    mut g_wh_len = alloc(32768)
    mut g_wh_par = alloc(32768)
    mut g_wh_np = alloc(32768)
    mut g_wh_res = alloc(32768)
    mut g_wh_txt = alloc(32768)
    mut g_wh_imp = alloc(32768)
    mut g_wh_types = alloc(524288)
    mut g_wh_bid = alloc(2048)
    mut g_wx_sym = alloc(32768)
    mut g_wx_par = alloc(32768)
    mut g_wx_np = alloc(32768)
    mut g_wx_res = alloc(32768)
    mut g_wx_txt = alloc(32768)
    mut g_wx_fn = alloc(32768)
    mut g_wx_off = alloc(32768)
    mut r = 0
}

// Builtin bid is the function name of the host, with the n types a, b, c
// and the type res of the result.
fn wa_host_own(bid: i64, name: string, n: i64, a: i64, b: i64, c: i64, res: i64) (r: i64)
{
    __byte_store(g_wh_types, g_wh_types_n, a)
    __byte_store(g_wh_types, g_wh_types_n + 1, b)
    __byte_store(g_wh_types, g_wh_types_n + 2, c)
    mut r = wa_host(name, str_len(name), n, res)
    __mem_store(g_wh_bid + bid * 8, g_wh_n)
    mut r = 0
}

// The functions of the host that the runtime needs, named like the
// builtins.
fn wa_host_init() (r: i64)
{
    mut r = wa_host_own(50, "os_read", 3, 5, 6, 6, 5)
    mut r = wa_host_own(51, "os_write", 3, 5, 6, 6, 5)
    mut r = wa_host_own(52, "os_open", 2, 6, 5, 0, 5)
    mut r = wa_host_own(53, "os_create", 2, 6, 5, 0, 5)
    mut r = wa_host_own(54, "os_close", 1, 5, 0, 0, 5)
    mut r = wa_host_own(55, "os_unlink", 1, 6, 0, 0, 5)
    mut r = wa_host_own(56, "os_exit", 1, 5, 0, 0, 0)
    mut r = wa_host_own(58, "os_seek", 3, 5, 7, 5, 7)
    mut r = wa_host_own(75, "clock_ns", 0, 0, 0, 0, 7)
    mut r = wa_host_own(169, "os_time", 1, 6, 0, 0, 5)
    mut r = wa_host_own(170, "os_entropy", 2, 6, 6, 0, 5)
    mut r = wa_host_own(171, "os_sync", 1, 5, 0, 0, 5)
    mut r = wa_host_own(172, "os_truncate", 2, 5, 7, 0, 5)
    mut r = wa_host_own(173, "os_rusage", 1, 6, 0, 0, 5)
    mut g_wh_own = g_wh_n
}

// --- reading: from DFVM instructions to the list of a function ---

// Report something that a WebAssembly module cannot do.  In a function
// that the module does not hold it is no error.
fn wa_unsupported(what: string) (r: i64)
{
    if g_phase == 2 {
        if g_w_dry == 0 {
            if g_w_drop == 0 { mut r = fail(what) }
        }
    }
    mut r = 0
}

// A copy of the n numbers at p in new memory for cap numbers.
fn wa_grow(p: i64, n: i64, cap: i64) (r: i64)
{
    let q: i64 = 0
    let i: i64 = 0
    mut q = alloc(cap * 8)
    mut i = 0
    while i < n {
        __mem_store(q + i * 8, __mem_load(p + i * 8))
        mut i = i + 1
    }
    mut r = q
}

// Add an operation to the list of the function being read.
fn wa_add(op: i64, a: i64, b: i64) (r: i64)
{
    if g_emit == 1 {
        if g_wi_n >= g_wi_cap {
            mut g_wi_op = wa_grow(g_wi_op, g_wi_n, g_wi_cap * 2)
            mut g_wi_a = wa_grow(g_wi_a, g_wi_n, g_wi_cap * 2)
            mut g_wi_b = wa_grow(g_wi_b, g_wi_n, g_wi_cap * 2)
            mut g_wi_line = wa_grow(g_wi_line, g_wi_n, g_wi_cap * 2)
            mut g_wi_cap = g_wi_cap * 2
        }
        __mem_store(g_wi_op + g_wi_n * 8, op)
        __mem_store(g_wi_a + g_wi_n * 8, a)
        __mem_store(g_wi_b + g_wi_n * 8, b)
        __mem_store(g_wi_line + g_wi_n * 8, g_line)
    }
    mut g_wi_n = g_wi_n + 1
    mut r = 0
}

// Note that the function being read uses what (see g_we_to).
fn wa_use(what: i64) (r: i64)
{
    if g_w_dry == 1 {
        if g_we_n >= g_we_cap {
            mut g_we_to = wa_grow(g_we_to, g_we_n, g_we_cap * 2)
            mut g_we_next = wa_grow(g_we_next, g_we_n, g_we_cap * 2)
            mut g_we_cap = g_we_cap * 2
        }
        __mem_store(g_we_to + g_we_n * 8, what)
        __mem_store(g_we_next + g_we_n * 8, __mem_load(g_we_head + g_scope * 8))
        __mem_store(g_we_head + g_scope * 8, g_we_n + 1)
        mut g_we_n = g_we_n + 1
    }
    mut r = 0
}

// The function number of the runtime's function for builtin bid (0 while
// phase 1 counts).
fn wa_rtl(bid: i64) (r: i64)
{
    let idx: i64 = 0
    mut r = 0
    if g_emit == 1 {
        mut idx = __mem_load(g_rtl_sym + bid * 8)
        if idx == 0 {
            mut r = fail("internal: the runtime has no function for this builtin")
            mut r = 0
        } else {
            mut r = __mem_load(g_sym_aux + (idx - 1) * 8)
        }
    }
}

// A call of function number f with n arguments.
fn wa_call(f: i64, n: i64) (r: i64)
{
    mut r = wa_use(f)
    mut r = wa_add(INS_CALL, f, n)
}

// A call of the function h of the host.
fn wa_call_host(h: i64, n: i64) (r: i64)
{
    mut r = wa_use(0 - 2 - h)
    mut r = wa_add(WOP_HOST_CALL, h, n)
}

// Yield in the middle of a builtin: note why the coroutine waits (kind,
// and the channel that lies b values below the top), suspend it, clear
// the note and go back to the place top.
fn wa_wait(kind: i64, b: i64, top: i64) (r: i64)
{
    mut r = wa_add(WOP_CORO_WAIT, kind, b)
    mut r = wa_add(WOP_SUSPEND, 0, 0)
    mut r = wa_add(WOP_WAIT_END, 0, 0)
    mut r = wa_add(INS_BR, top, 0)
}

// The place of the next operation in its function.
fn wa_here() (r: i64)
{
    mut r = g_wi_n - g_wi_base
}

// The loop of chan_recv_b and chan_wait_recv in a coroutine, with the
// channel on top: wait while rt.chan_can_recv gives -1.  It ends with the
// channel and that result on the stack.
fn wa_chan_poll() (r: i64)
{
    let top: i64 = 0
    mut top = wa_here()
    mut r = wa_add(WOP_COPY, 0, 0)
    mut r = wa_call(wa_rtl(95), 1)
    mut r = wa_add(WOP_COPY, 0, 0)
    mut r = wa_add(INS_PUSH_I64, 0 - 1, 0)
    mut r = wa_add(INS_I64_NE, 0, 0)
    mut r = wa_add(INS_BR_IF, top + 11, 0)
    mut r = wa_add(INS_POP, 0, 0)
    mut r = wa_wait(2, 0, top)
}

// The builtins of coroutines (see a64_coro_builtin), and alloca.  Returns
// 1 when g_a is one of them.
fn wa_coro_builtin() (r: i64)
{
    let done: i64 = 0
    let top: i64 = 0
    mut done = 0
    if g_a == BI_CORO_SELF {
        if g_b != 0 { mut r = fail_count(0) }
        mut r = wa_add(WOP_PUSH_FRAME, 0, 0)
        mut done = 1
    }
    if g_a == BI_CORO_SWITCH {
        if g_b != 1 { mut r = fail_count(1) }
        mut r = wa_add(WOP_CORO_RUN, 0, 0)
        mut done = 1
    }
    if g_a == BI_YIELD_TO {
        if g_b != 2 { mut r = fail_count(2) }
        if is_coro() == 1 {
            mut r = wa_add(WOP_YIELD_TO, 0, 0)
            mut r = wa_add(WOP_SUSPEND, 0, 0)
        } else {
            mut r = wa_add(WOP_DROP_BELOW, 1, 0)
        }
        mut done = 1
    }
    if g_a == BI_CHAN_SEND_B {
        if g_b != 2 { mut r = fail_count(2) }
        if is_coro() == 1 {
            // chan_send_b(c, v): try chan_send until it works
            mut top = wa_here()
            mut r = wa_add(WOP_COPY, 1, 0)
            mut r = wa_add(WOP_COPY, 1, 0)
            mut r = wa_call(wa_rtl(18), 2)
            mut r = wa_add(WOP_COPY, 0, 0)
            mut r = wa_add(INS_BR_IF, top + 10, 0)
            mut r = wa_add(INS_POP, 0, 0)
            mut r = wa_wait(1, 1, top)
            mut r = wa_add(WOP_DROP_BELOW, 2, 0)
        } else {
            mut r = wa_call(wa_rtl(18), 2)
        }
        mut done = 1
    }
    if g_a == BI_CHAN_RECV_B {
        if g_b != 1 { mut r = fail_count(1) }
        if is_coro() == 1 {
            mut r = wa_chan_poll()
            mut r = wa_add(INS_POP, 0, 0)
        }
        mut r = wa_call(wa_rtl(19), 1)
        mut done = 1
    }
    if g_a == BI_CHAN_WAIT_RECV {
        if is_coro() == 1 {
            if g_b != 1 { mut r = fail_count(1) }
            mut r = wa_chan_poll()
            mut r = wa_add(WOP_DROP_BELOW, 1, 0)
            mut done = 1
        }
    }
    if g_a == BI_IO_WAIT {
        if is_coro() == 1 {
            // io_wait(fd, events): rt.io_ready notes the wait itself
            if g_b != 2 { mut r = fail_count(2) }
            mut top = wa_here()
            mut r = wa_add(WOP_COPY, 1, 0)
            mut r = wa_add(WOP_COPY, 1, 0)
            mut r = wa_call(wa_rtl(254), 2)
            mut r = wa_add(WOP_COPY, 0, 0)
            mut r = wa_add(INS_BR_IF, top + 10, 0)
            mut r = wa_add(INS_POP, 0, 0)
            mut r = wa_add(WOP_YIELD_0, 0, 0)
            mut r = wa_add(WOP_SUSPEND, 0, 0)
            mut r = wa_add(WOP_WAIT_END, 0, 0)
            mut r = wa_add(INS_BR, top, 0)
            mut r = wa_add(WOP_DROP_BELOW, 2, 0)
            mut done = 1
        }
    }
    if g_a == BI_ALLOCA {
        if g_b != 1 { mut r = fail_count(1) }
        if is_coro() == 1 {
            mut r = fail("alloca cannot be used in a coroutine")
        }
        mut r = wa_use(0 - 1)
        mut r = wa_add(WOP_ALLOCA, 0, 0)
        mut done = 1
    }
    if g_a == BI_CORO_CREATE {
        if g_b == 0 {
            mut r = fail("coro_create takes the function of the coroutine and its arguments")
            mut g_b = 1
        }
        mut top = wa_rtl(14)
        mut r = wa_use(top)
        mut r = wa_add(WOP_CORO_CREATE, top, g_b)
        mut done = 1
    }
    mut r = done
}

// The builtins that are one or two operations of WebAssembly: floats,
// memory and atomic memory (a module has one thread).  Returns 1 when g_a
// is one of them.
fn wa_plain_builtin() (r: i64)
{
    let want: i64 = 0
    mut want = 0 - 1
    if g_a >= BI_FADD {
        if g_a <= BI_FDIV {
            mut want = 2
            mut r = wa_add(WOP_FLOAT, 0xA0 + g_a - 6, 0)
        }
    }
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            mut want = 2
            // f64.lt, le, gt, ge and eq
            if g_a == BI_FLT { mut r = wa_add(WOP_FLOAT, 0x63, 0) }
            if g_a == BI_FLE { mut r = wa_add(WOP_FLOAT, 0x65, 0) }
            if g_a == BI_FGT { mut r = wa_add(WOP_FLOAT, 0x64, 0) }
            if g_a == BI_FGE { mut r = wa_add(WOP_FLOAT, 0x66, 0) }
            if g_a == BI_FEQ { mut r = wa_add(WOP_FLOAT, 0x61, 0) }
        }
    }
    if g_a == BI_F2I { mut want = 1  mut r = wa_add(WOP_F2I, 0, 0) }
    if g_a == BI_I2F { mut want = 1  mut r = wa_add(WOP_I2F, 0, 0) }
    if g_a == BI_F32_ROUND { mut want = 1  mut r = wa_add(WOP_F32_ROUND, 0, 0) }
    if g_a == BI_FSQRT { mut want = 1  mut r = wa_add(WOP_FSQRT, 0, 0) }
    if g_a == BI_PREFETCH { mut want = 1  mut r = wa_add(WOP_DROP_PUSH, 1, 0) }
    if g_a == BI_MEM_LOAD_F32 { mut want = 1  mut r = wa_add(INS_F32_LOAD, 0, 0) }
    if g_a == BI_MEM_STORE_F32 {
        mut want = 2
        mut r = wa_add(INS_F32_STORE, 0, 0)
        mut r = wa_add(INS_PUSH_I64, 0, 0)
    }
    if g_a == BI_MEM_LOAD_BF16 { mut want = 1  mut r = wa_add(INS_BF16_LOAD, 0, 0) }
    if g_a == BI_MEM_GROW { mut want = 1  mut r = wa_add(WOP_MEM_GROW, 0, 0) }
    if g_a == BI_ATOMIC_LOAD { mut want = 1  mut r = wa_add(INS_I64_LOAD, 0, 0) }
    if g_a == BI_ATOMIC_STORE {
        mut want = 2
        mut r = wa_add(INS_I64_STORE, 0, 0)
        mut r = wa_add(INS_PUSH_I64, 0, 0)
    }
    if g_a == BI_ATOMIC_ADD { mut want = 2  mut r = wa_add(WOP_ATOMIC_ADD, 0, 0) }
    if g_a == BI_ATOMIC_CAS { mut want = 3  mut r = wa_add(WOP_ATOMIC_CAS, 0, 0) }
    if g_a == BI_ATOMIC_SWAP { mut want = 2  mut r = wa_add(WOP_ATOMIC_SWAP, 0, 0) }
    if g_a == BI_FENCE { mut want = 0  mut r = wa_add(INS_PUSH_I64, 0, 0) }
    // a module has one processor and one thread: a wait for another
    // thread would never end, so it stops the program
    if g_a == BI_THREAD_WAIT { mut want = 2  mut r = wa_add(WOP_THREAD_WAIT, 0, 0) }
    if g_a == BI_THREAD_WAKE { mut want = 2  mut r = wa_add(WOP_DROP_PUSH, 2, 0) }
    if g_a == BI_THREAD_YIELD { mut want = 0  mut r = wa_add(INS_PUSH_I64, 0, 0) }
    if g_a == BI_CPU_COUNT { mut want = 0  mut r = wa_add(INS_PUSH_I64, 1, 0) }
    if g_a == BI_THREAD_START { mut want = 1  mut r = wa_add(WOP_DROP_PUSH, 1, 0 - 38) }
    if g_a == BI_RT_DATA { mut want = 0  mut r = wa_add(INS_PUSH_I64, 4096, 0) }
    // the numbers of the target
    if g_a == BI_SOCKET_INET { mut want = 0  mut r = wa_add(INS_PUSH_I64, 2, 0) }
    if g_a == BI_TARGET_OS { mut want = 0  mut r = wa_add(INS_PUSH_I64, 3, 0) }
    if g_a == BI_TARGET_CPU { mut want = 0  mut r = wa_add(INS_PUSH_I64, 2, 0) }
    mut r = 0
    if want >= 0 {
        if g_b != want { mut r = fail_count(want) }
        mut r = 1
    }
}

// The system calls by name.  Some are functions of the host; the others
// fail as a system call fails that a system does not have: their result
// is -38.  Returns 1 when g_a is one of them.
fn wa_os_builtin() (r: i64)
{
    let want: i64 = 0
    let h: i64 = 0
    mut want = 0 - 1
    mut h = __mem_load(g_wh_bid + g_a * 8)
    if h > 0 {
        mut want = __mem_load(g_wh_np + (h - 1) * 8)
        mut r = wa_call_host(h - 1, g_b)
    } else {
        if g_a == BI_OS_MPROTECT { mut want = 3 }
        if g_a == BI_SOCKET_CREATE { mut want = 3 }
        if g_a == BI_SOCKET_BIND { mut want = 3 }
        if g_a == BI_SOCKET_LISTEN { mut want = 2 }
        if g_a == BI_SOCKET_ACCEPT { mut want = 1 }
        if g_a == BI_SOCKET_CONNECT { mut want = 3 }
        if g_a == BI_SOCKET_SEND { mut want = 4 }
        if g_a == BI_SOCKET_RECV { mut want = 4 }
        if g_a == BI_SOCKET_SETSOCKOPT { mut want = 5 }
        if g_a == BI_SOCKET_GETSOCKOPT { mut want = 5 }
        if g_a == BI_OS_POLL { mut want = 3 }
        if g_a == BI_OS_SET_NONBLOCK { mut want = 1 }
        if g_a == BI_SOCKET_PAIR { mut want = 4 }
        if g_a == BI_SOCKET_PEERNAME { mut want = 3 }
        if g_a == BI_OS_FORK { mut want = 0 }
        if g_a == BI_OS_EXEC { mut want = 3 }
        if g_a == BI_OS_WAIT { mut want = 2 }
        if g_a == BI_OS_DUP2 { mut want = 2 }
        if want >= 0 {
            mut r = wa_add(WOP_DROP_PUSH, g_b, 0 - 38)
        }
    }
    mut r = 0
    if want >= 0 {
        if g_b != want { mut r = fail_count(want) }
        mut r = 1
    }
}

// call_builtin
fn wa_builtin() (r: i64)
{
    let want: i64 = 0
    if wa_coro_builtin() == 0 {
        if wa_plain_builtin() == 0 {
            if wa_os_builtin() == 0 {
                // the rest is in the runtime written in alang
                mut want = rtl_arity(g_a)
                if g_a == BI_PRINTLN_I64 { mut want = 1 }
                if g_a == BI_PRINT_I64 { mut want = 1 }
                if g_a == BI_PRINTLN_STR { mut want = 1 }
                if g_a == BI_PRINT_STR { mut want = 1 }
                if g_a == BI_STR_EQ { mut want = 2 }
                if g_a == BI_OS_ALLOC { mut want = 1 }
                if g_a == BI_OS_RELEASE { mut want = 2 }
                if g_a == BI_OS_MAP_FILE { mut want = 2 }
                if want < 0 {
                    mut r = wa_unsupported("this builtin is not available on the web")
                    mut r = wa_add(WOP_STOP, g_b, 0)
                } else {
                    if g_b != want { mut r = fail_count(want) }
                    mut r = wa_call(wa_rtl(g_a), g_b)
                }
            }
        }
    }
    mut r = 0
}

// One DFVM instruction, with its operands read.
fn wa_ins(op: i64) (r: i64)
{
    let f: i64 = 0
    mut f = 0
    if g_fn_idx >= 0 {
        if g_emit == 1 {
            mut f = __mem_load(g_sym_aux + g_fn_idx * 8)
        }
    }
    if op == INS_CALL_BUILTIN {
        mut r = wa_builtin()
    } else {
    if op == INS_CALL {
        if g_ext >= 0 {
            if host_slots(__mem_load(g_wh_par + g_ext * 8), __mem_load(g_wh_np + g_ext * 8)) != g_b {
                mut r = fail("the argument count is not that of the .extern line")
            }
            mut r = wa_call_host(g_ext, g_b)
        } else {
            mut r = wa_call(f, g_b)
        }
    } else {
    if op == INS_PUSH_FN {
        if g_ext >= 0 {
            mut r = wa_unsupported("a function of the host has no function value")
        }
        mut r = wa_use(f + 4294967296)
        mut r = wa_add(INS_PUSH_FN, f, 0)
    } else {
    if op == INS_PUSH_STR {
        mut r = wa_add(INS_PUSH_I64, g_w_astr + g_a, 0)
        // the strings of a function that is left out are left out too
        if g_w_drop == 1 { mut g_strs_pos = g_a }
    } else {
    if op == INS_PUSH_NULL {
        mut r = wa_add(INS_PUSH_I64, 0, 0)
    } else {
    if op == INS_CALL_PTR {
        if g_b == 0 {
            mut r = fail("call_ptr counts the function value, so its count is at least 1")
            mut g_b = 1
        }
        mut r = wa_add(INS_CALL_PTR, 0, g_b)
    } else {
    if op == INS_YIELD {
        if is_coro() == 1 {
            mut r = wa_add(WOP_YIELD_TOP, 0, 0)
            mut r = wa_add(WOP_SUSPEND, 0, 0)
        } else {
            mut r = wa_add(INS_POP, 0, 0)
        }
    } else {
    if op == INS_HALT {
        // the end of the program with status 0
        mut r = wa_add(INS_PUSH_I64, 0, 0)
        mut r = wa_call_host(__mem_load(g_wh_bid + 56 * 8) - 1, 1)
        mut r = wa_add(WOP_UNREACHABLE, 0, 0)
    } else {
    if op == INS_SYSCALL {
        mut r = wa_unsupported("syscall is not available on the web")
    } else {
        mut f = op
        if op == INS_CORO_RET { mut f = 84 }
        if f == 84 {
            if is_coro() == 1 { mut f = 524 }
        }
        mut r = wa_add(f, g_a, 0)
    }
    }
    }
    }
    }
    }
    }
    }
    }
    mut r = 0
}

// --- the shape of a function ---

// --- kernel functions on the web ---
//
// A .kernel is an ordinary function of WebAssembly.  Its scalar locals
// and operand stack are those of a .func.  Its vectors of 256 bits are
// pairs of locals of type v128 (WebAssembly's vectors of 128 bits, the
// lower half first): one pair for every slot (only those of vector
// locals are used) and one for each of the 3 depths of the vector stack,
// with two more for a moment.  So a vector never lies on the stack of
// WebAssembly between two operations.  A vector instruction, and a
// push_local or pop_local of a vector local, is an operation from 600
// on: the instruction plus 200, 640 push_local and 641 pop_local, with
// the depth of the vector stack where it starts (wa_vec).  w_vec writes
// it with the instructions of SIMD128, which give the bits that
// dfvm/ASSEMBLY.md asks for.  The vector stack is empty at every label
// and branch.  .loop and .bound change nothing here.

// The start of a .kernel on the web.
fn wa_kern_begin() (r: i64)
{
    let i: i64 = 0
    if g_wv_kind == 0 { mut g_wv_kind = alloc(4096 * 8) }
    mut i = 0
    while i < 4096 {
        __mem_store(g_wv_kind + i * 8, 0)
        mut i = i + 1
    }
    mut g_wv_d = 0
    mut g_wv_on = 0
    mut r = 0
}

// The local just declared has the vector type vk (0 for none).
fn wa_kern_slot(vk: i64) (r: i64)
{
    let slot: i64 = 0
    mut slot = g_loc_n - 1 - g_loc_base
    if slot >= 4096 {
        mut r = fail("a .kernel for the web has at most 4096 locals")
    } else {
        __mem_store(g_wv_kind + slot * 8, vk)
    }
    mut r = 0
}

// A label in a .kernel on the web.
fn wa_kern_label() (r: i64)
{
    if g_wv_d != 0 {
        mut r = wa_unsupported("a vector on the stack at a label is not available on the web")
        mut g_wv_d = 0
    }
    mut r = 0
}

// The vector operation lop takes `takes` vectors from the vector stack
// and puts `gives` on it.
fn wa_vec(lop: i64, takes: i64, gives: i64) (r: i64)
{
    if g_wv_d < takes {
        mut r = wa_unsupported("the vector stack holds fewer vectors than this instruction takes")
        mut g_wv_d = takes
    }
    mut g_wv_d = g_wv_d - takes
    mut r = wa_add(lop, g_a, g_wv_d)
    mut g_wv_d = g_wv_d + gives
    if g_wv_d > 3 {
        mut r = wa_unsupported("a .kernel holds at most 3 vectors on its stack")
        mut g_wv_d = 3
    }
    mut g_wv_on = 1
    mut r = 0
}

// One instruction of a .kernel on the web (see above).
fn wa_k_ins(op: i64) (r: i64)
{
    let vk: i64 = 0
    mut vk = 0
    if (op == INS_PUSH_LOCAL) | (op == INS_POP_LOCAL) {
        if (g_a >= 0) & (g_a < 4096) { mut vk = __mem_load(g_wv_kind + g_a * 8) }
    }
    if vk > 0 {
        if op == INS_PUSH_LOCAL { mut r = wa_vec(WV_PUSH_LOCAL, 0, 1) } else { mut r = wa_vec(WV_POP_LOCAL, 1, 0) }
    } else {
        if op >= INS_F32X8_SPLAT {
            if (op <= INS_F32X8_LOAD_BF16) | (op == INS_I8X32_LOAD) | (op == INS_I32X8_SPLAT) { mut r = wa_vec(op + 200, 0, 1) }
            if op == INS_F32X8_STORE { mut r = wa_vec(WV_F32X8_STORE, 1, 0) }
            if (op >= INS_F32X8_ADD) & (op <= INS_F32X8_MAX) { mut r = wa_vec(op + 200, 2, 1) }
            if (op >= INS_I8X32_DOT4) & (op <= INS_I32X8_SUB) { mut r = wa_vec(op + 200, 2, 1) }
            if op == INS_I32X8_XOR { mut r = wa_vec(WV_I32X8_XOR, 2, 1) }
            if (op == INS_F32X8_SQRT) | (op == INS_I32X8_TO_F32) | (op == INS_F32X8_TO_I32) | (op == INS_I32X8_ROTL) { mut r = wa_vec(op + 200, 1, 1) }
            if (op == INS_F32X8_SUM) | (op == INS_F32X8_HMAX) | (op == INS_I32X8_SUM) { mut r = wa_vec(op + 200, 1, 0) }
        } else {
            if (op >= INS_BR) & (op <= INS_BR_IFZ) {
                if g_wv_d != 0 {
                    mut r = wa_unsupported("a vector on the stack at a branch is not available on the web")
                }
            }
            mut r = wa_ins(op)
        }
    }
    mut r = 0
}


// How many values operation op (with operands a and b) takes from the
// operand stack.  The operations from 500 on are not DFVM instructions:
//   500 a b  call function a of the host with b arguments
//   501 a    push a copy of the value a places below the top
//   502 a    take away the a values below the top
//   503 a b  the coroutine waits: for a (1 a full channel, 2 an empty
//            one), the channel b places below the top
//   504      suspend the coroutine; it goes on behind this
//   505      the coroutine waits no longer
//   506      push the frame of the running coroutine
//   507      run the coroutine on top until its next yield; 0
//   508      the value on top is what the coroutine yields
//   509      yield_to: the port and the value; the value stays
//   510      the coroutine yields 0
//   511 a    the float instruction a on two floats
//   512 513 514 515   f2i, i2f, f32_round, fsqrt
//   516 a b  drop a values and push the number b
//   517      alloca
//   518 a    stop the program (a arguments)
//   519 520 521       atomic_add, atomic_cas, atomic_swap
//   522      mem_grow
//   523 a b  coro_create, with b arguments, by function a of the runtime
//   524      the coroutine ends with the value on top
//   525      the program never gets here
//   526      thread_wait
//   600 to 641   the vector operations of a .kernel (w_vec), which
//            take an address (600 to 603, 613) or a number (618) and
//            give a number (611, 612, 619)
fn wa_pops(op: i64, a: i64, b: i64) (r: i64)
{
    mut r = 0
    if op >= INS_I64_ADD {
        if op <= INS_I64_SHR_U { mut r = 2 }
    }
    if op == INS_I64_NEG { mut r = 1 }
    if op == INS_I64_EQZ { mut r = 1 }
    if op == INS_POP_LOCAL { mut r = 1 }
    if op == INS_POP_GLOBAL { mut r = 1 }
    if op == INS_POP { mut r = 1 }
    if op == INS_BR_IF { mut r = 1 }
    if op == INS_BR_IFZ { mut r = 1 }
    if op == INS_RET { mut r = 1 }
    if op == INS_RET2 { mut r = 2 }
    if op == INS_RETN { mut r = a }
    if op == INS_CALL { mut r = b }
    if op == INS_CALL_PTR { mut r = b }
    if op >= INS_I64_LOAD {
        if op <= INS_BF16_STORE { mut r = 2 - (op & 1) }
    }
    if op >= WOP_HOST_CALL {
        if op == WOP_HOST_CALL { mut r = b }
        if op == WOP_DROP_BELOW { mut r = a + 1 }
        if op == WOP_CORO_RUN { mut r = 1 }
        if op == WOP_YIELD_TOP { mut r = 1 }
        if op == WOP_YIELD_TO { mut r = 2 }
        if op == WOP_FLOAT { mut r = 2 }
        if op >= WOP_F2I {
            if op <= WOP_FSQRT { mut r = 1 }
        }
        if op == WOP_DROP_PUSH { mut r = a }
        if op == WOP_ALLOCA { mut r = 1 }
        if op == WOP_STOP { mut r = a }
        if op == WOP_ATOMIC_ADD { mut r = 2 }
        if op == WOP_ATOMIC_CAS { mut r = 3 }
        if op == WOP_ATOMIC_SWAP { mut r = 2 }
        if op == WOP_MEM_GROW { mut r = 1 }
        if op == WOP_CORO_CREATE { mut r = b }
        if op == WOP_CORO_END { mut r = 1 }
        if op == WOP_THREAD_WAIT { mut r = 2 }
        if op >= WV_F32X8_SPLAT {
            mut r = 0
            if (op <= WV_F32X8_STORE) | (op == WV_I8X32_LOAD) | (op == WV_I32X8_SPLAT) { mut r = 1 }
        }
    }
}

// How many values operation op puts on the operand stack: 0 or 1.
fn wa_pushes(op: i64) (r: i64)
{
    mut r = 1
    if op == INS_POP_LOCAL { mut r = 0 }
    if op == INS_POP_GLOBAL { mut r = 0 }
    if op == INS_POP { mut r = 0 }
    if op >= INS_BR {
        if op <= INS_RET2 { mut r = 0 }
    }
    if op == INS_RETN { mut r = 0 }
    if op >= INS_I64_LOAD {
        if op <= INS_BF16_STORE { mut r = op & 1 }
    }
    if op >= WOP_CORO_WAIT {
        if op <= WOP_WAIT_END { mut r = 0 }
    }
    if op == WOP_YIELD_TOP { mut r = 0 }
    if op == WOP_YIELD_0 { mut r = 0 }
    if op == WOP_CORO_END { mut r = 0 }
    if op == WOP_UNREACHABLE { mut r = 0 }
    if op >= WV_F32X8_SPLAT {
        mut r = 0
        if (op == WV_F32X8_SUM) | (op == WV_F32X8_HMAX) | (op == WV_I32X8_SUM) { mut r = 1 }
    }
}

// 1 when the program does not go on behind operation op.
fn wa_ends(op: i64) (r: i64)
{
    mut r = 0
    if op == INS_BR { mut r = 1 }
    if op == INS_RET { mut r = 1 }
    if op == INS_RET2 { mut r = 1 }
    if op == INS_RETN { mut r = 1 }
    if op == WOP_SUSPEND { mut r = 1 }
    if op == WOP_CORO_END { mut r = 1 }
    if op == WOP_UNREACHABLE { mut r = 1 }
}

// An error at operation i of the function being written.
fn wa_fail(i: i64, msg: string) (r: i64)
{
    let line: i64 = 0
    mut line = g_line
    mut g_line = __mem_load(g_wi_line + (g_wi_base + i) * 8)
    mut r = fail(msg)
    mut g_line = line
    mut r = 0
}

// A branch to label p arrives there with depth d.  Returns 1, or 0 when
// another branch arrives with another depth.
fn wa_arrive(p: i64, d: i64) (r: i64)
{
    let t: i64 = 0
    mut t = __mem_load(g_wp_tdep + p * 8)
    mut r = 1
    if t < 0 {
        __mem_store(g_wp_tdep + p * 8, d)
    } else {
        if t != d { mut r = 0 }
    }
}

// Follow the operand stack through the n operations of the function: the
// depth at each of them and at the labels.
fn wa_depths(n: i64) (r: i64)
{
    let i: i64 = 0
    let op: i64 = 0
    let a: i64 = 0
    let again: i64 = 0
    if n + 2 > g_wp_cap {
        while n + 2 > g_wp_cap {
            mut g_wp_cap = g_wp_cap * 2
        }
        mut g_wp_dep = alloc(g_wp_cap * 8)
        mut g_wp_tgt = alloc(g_wp_cap * 8)
        mut g_wp_tdep = alloc(g_wp_cap * 8)
        mut g_wp_blk = alloc(g_wp_cap * 8)
        mut g_wp_loop = alloc(g_wp_cap * 8)
        mut g_wp_in = alloc(g_wp_cap * 8)
        mut g_wp_head = alloc(g_wp_cap * 8)
        mut g_wp_next = alloc(g_wp_cap * 8)
        mut g_wp_seg = alloc(g_wp_cap * 8)
        mut g_ws_kind = alloc(g_wp_cap * 16)
        mut g_ws_lab = alloc(g_wp_cap * 16)
        mut g_ws_end = alloc(g_wp_cap * 16)
    }
    mut i = 0
    while i <= n {
        __mem_store(g_wp_tgt + i * 8, 0)
        __mem_store(g_wp_tdep + i * 8, 0 - 1)
        __mem_store(g_wp_blk + i * 8, 0 - 1)
        __mem_store(g_wp_loop + i * 8, 0)
        __mem_store(g_wp_head + i * 8, 0 - 1)
        mut i = i + 1
    }
    mut g_w_al = 0
    mut i = 0
    while i < n {
        mut op = __mem_load(g_wi_op + (g_wi_base + i) * 8)
        if op >= INS_BR {
            if op <= INS_BR_IFZ {
                mut a = __mem_load(g_wi_a + (g_wi_base + i) * 8)
                __mem_store(g_wp_tgt + a * 8, 1)
            }
            if op == WOP_SUSPEND { __mem_store(g_wp_tgt + (i + 1) * 8, 1) }
            if op == WOP_ALLOCA { mut g_w_al = 1 }
        }
        mut i = i + 1
    }
    // Once from the top to the bottom, and again when a branch back has
    // reached a label that nothing in front of it reaches.
    mut again = 1
    while again == 1 {
        mut again = wa_follow(n)
        if g_errors > 0 { mut again = 0 }
    }
    mut r = 0
}

// One run of wa_depths.  It ends at an error.  Returns 1 when another run
// is needed.
fn wa_follow(n: i64) (r: i64)
{
    let i: i64 = 0
    let op: i64 = 0
    let a: i64 = 0
    let d: i64 = 0
    let dead: i64 = 0
    let k: i64 = 0
    let back: i64 = 0
    mut d = 0
    mut dead = 0
    mut back = 0
    mut g_w_max = 0
    mut g_w_ymax = 0
    mut i = 0
    while i <= n {
        if __mem_load(g_wp_tgt + i * 8) == 1 {
            if dead == 1 {
                // only branches arrive here
                mut k = __mem_load(g_wp_tdep + i * 8)
                if k >= 0 {
                    mut d = k
                    mut dead = 0
                }
            } else {
                if wa_arrive(i, d) == 0 {
                    mut r = wa_fail(i - 1, "the operand stack has another depth here than at a branch to the next label")
                    mut i = n + 1
                }
            }
        }
        if i <= n {
            if dead == 1 {
                __mem_store(g_wp_dep + i * 8, 0 - 1)
            } else {
                __mem_store(g_wp_dep + i * 8, d)
            }
        }
        if (i < n) & (dead == 0) {
            mut op = __mem_load(g_wi_op + (g_wi_base + i) * 8)
            mut a = __mem_load(g_wi_a + (g_wi_base + i) * 8)
            mut k = wa_pops(op, a, __mem_load(g_wi_b + (g_wi_base + i) * 8))
            if op == WOP_COPY {
                if a >= d { mut k = d + 1 }
            }
            if k > d {
                mut r = wa_fail(i, "the operand stack holds fewer values than this instruction takes")
                mut i = n + 1
            } else {
                mut d = d - k
                if (op >= INS_BR) & (op <= INS_BR_IFZ) {
                    if a <= i {
                        if __mem_load(g_wp_tdep + a * 8) < 0 { mut back = 1 }
                    }
                    if wa_arrive(a, d) == 0 {
                        mut r = wa_fail(i, "the operand stack has another depth here than at the label")
                        mut i = n + 1
                    }
                }
                if op == WOP_SUSPEND {
                    mut k = wa_arrive(i + 1, d)
                    if d > g_w_ymax { mut g_w_ymax = d }
                    if d > 16 {
                        mut r = wa_fail(i, "a coroutine keeps at most 16 values on its stack across a yield")
                        mut i = n + 1
                    }
                }
                mut d = d + wa_pushes(op)
                if d > g_w_max { mut g_w_max = d }
                mut dead = wa_ends(op)
            }
        }
        mut i = i + 1
    }
    mut r = back
}

// Put blocks and loops around the labels of the function of n operations.
// A label that is branched to from below is the head of a loop, which
// ends behind the last of these branches; a label that is branched to
// from above is the end of a block, which starts in front of the first
// one, at a place where the stack is empty.  Blocks and loops must lie
// inside each other, so some start earlier or end later than they need.
// Returns 1, or 0 when a branch goes into a loop from outside.
fn wa_shape(n: i64) (r: i64)
{
    let i: i64 = 0
    let op: i64 = 0
    let p: i64 = 0
    let q: i64 = 0
    let e: i64 = 0
    let s: i64 = 0
    let old: i64 = 0
    let ep: i64 = 0
    let ok: i64 = 0
    mut ok = 1
    // the branches: g_wp_blk the start, g_wp_loop the end they need
    mut ep = 0
    mut i = 0
    while i < n {
        if __mem_load(g_wp_dep + i * 8) >= 0 {
            if __mem_load(g_wp_dep + i * 8) == 0 { mut ep = i }
            if __mem_load(g_wp_tgt + i * 8) == 1 { mut ep = i }
            mut op = __mem_load(g_wi_op + (g_wi_base + i) * 8)
            if op >= INS_BR {
                if op <= INS_BR_IFZ {
                    mut p = __mem_load(g_wi_a + (g_wi_base + i) * 8)
                    if p > i {
                        if __mem_load(g_wp_blk + p * 8) < 0 {
                            __mem_store(g_wp_blk + p * 8, ep)
                        }
                    } else {
                        __mem_store(g_wp_loop + p * 8, i + 1)
                    }
                }
            }
        }
        mut i = i + 1
    }
    // a loop that starts inside another one ends inside it
    mut i = n
    while i > 0 {
        mut i = i - 1
        mut e = __mem_load(g_wp_loop + i * 8)
        if e > 0 {
            mut q = i + 1
            while q < e {
                if __mem_load(g_wp_loop + q * 8) > e {
                    mut e = __mem_load(g_wp_loop + q * 8)
                }
                mut q = q + 1
            }
            __mem_store(g_wp_loop + i * 8, e)
        }
    }
    // the innermost loop around each place, not counting one that starts
    // there
    mut q = 0 - 1
    mut i = 0
    while i <= n {
        mut e = 1
        while e == 1 {
            mut e = 0
            if q >= 0 {
                if __mem_load(g_wp_loop + q * 8) <= i {
                    mut q = __mem_load(g_wp_in + q * 8)
                    mut e = 1
                }
            }
        }
        __mem_store(g_wp_in + i * 8, q)
        if __mem_load(g_wp_loop + i * 8) > 0 { mut q = i }
        mut i = i + 1
    }
    // the starts of the blocks
    mut p = 1
    while p <= n {
        mut s = __mem_load(g_wp_blk + p * 8)
        if s >= 0 {
            mut old = 0 - 1
            while old != s {
                mut old = s
                // a block that ends inside this one starts inside it
                mut q = p - 1
                while q > s {
                    mut e = __mem_load(g_wp_blk + q * 8)
                    if e >= 0 {
                        if e < s { mut s = e }
                    }
                    mut q = q - 1
                }
                // and so does a loop
                mut q = __mem_load(g_wp_in + s * 8)
                mut e = 1
                while e == 1 {
                    mut e = 0
                    if q >= 0 {
                        if __mem_load(g_wp_loop + q * 8) <= p {
                            mut s = q
                            mut q = __mem_load(g_wp_in + q * 8)
                            mut e = 1
                        }
                    }
                }
            }
            if s < __mem_load(g_wp_in + p * 8) { mut ok = 0 }
            __mem_store(g_wp_blk + p * 8, s)
            __mem_store(g_wp_next + p * 8, __mem_load(g_wp_head + s * 8))
            __mem_store(g_wp_head + s * 8, p)
        }
        mut p = p + 1
    }
    mut r = ok
}

// --- writing a function ---

fn w_get(local: i64) (r: i64)
{
    mut r = w8(0x20)
    mut r = wu(local)
}

fn w_set(local: i64) (r: i64)
{
    mut r = w8(0x21)
    mut r = wu(local)
}

fn w_i64(v: i64) (r: i64)
{
    mut r = w8(0x42)
    mut r = ws(v)
}

fn w_i32(v: i64) (r: i64)
{
    mut r = w8(0x41)
    mut r = ws(v)
}

// i64.load and i64.store at an address (i32) plus off.
fn w_load(off: i64) (r: i64)
{
    mut r = w8(0x29)
    mut r = w8(3)
    mut r = wu(off)
}

fn w_store(off: i64) (r: i64)
{
    mut r = w8(0x37)
    mut r = w8(3)
    mut r = wu(off)
}

// The word at off in the frame of the coroutine becomes the number v, or
// the value of a local.
fn w_frame_num(off: i64, v: i64) (r: i64)
{
    mut r = w_get(g_w_fr)
    mut r = w_i64(v)
    mut r = w_store(off)
}

fn w_frame_local(off: i64, local: i64) (r: i64)
{
    mut r = w_get(g_w_fr)
    mut r = w_get(local)
    mut r = w_store(off)
}

// The values from depth lo to depth hi go from the stack into the stack
// locals, and back.
fn w_spill(lo: i64, hi: i64) (r: i64)
{
    let k: i64 = 0
    mut k = hi
    while k > lo {
        mut k = k - 1
        mut r = w_set(g_w_s0 + k)
    }
    mut r = 0
}

fn w_fill(lo: i64, hi: i64) (r: i64)
{
    let k: i64 = 0
    mut k = lo
    while k < hi {
        mut r = w_get(g_w_s0 + k)
        mut k = k + 1
    }
    mut r = 0
}

// A comparison: its i32 result becomes an i64.  When the next operation
// wants an i32 again (w_cond), the last byte is taken back.
fn w_cmp_done() (r: i64)
{
    mut r = w8(0xAD)
    mut g_w_cmp = __mem_load(g_w_body + 8)
    mut r = 0
}

// The i64 on top becomes the i32 1 when it is not zero, else 0; with neg
// 1 the other way round.
fn w_cond(neg: i64) (r: i64)
{
    if __mem_load(g_w_body + 8) == g_w_cmp {
        __mem_store(g_w_body + 8, g_w_cmp - 1)
        if neg == 1 { mut r = w8(0x45) }
    } else {
        if neg == 1 {
            mut r = w8(0x50)
        } else {
            mut r = w_i64(0)
            mut r = w8(0x52)
        }
    }
    mut g_w_cmp = 0
    mut r = 0
}

// The distance from here to label p, which is further down (back 0) or
// not (back 1), as br counts it.  With br_table it is the distance to the
// place where the loop starts over.
fn w_dist(p: i64, back: i64) (r: i64)
{
    let k: i64 = 0
    if g_w_disp == 1 {
        if back == 1 {
            mut r = g_w_segs - 1 - g_w_seg + g_w_co
        } else {
            mut r = __mem_load(g_wp_seg + p * 8) - g_w_seg - 1
        }
    } else {
        mut r = 0 - 1
        mut k = g_ws_n
        while k > 0 {
            mut k = k - 1
            if __mem_load(g_ws_lab + k * 8) == p {
                if __mem_load(g_ws_kind + k * 8) == back {
                    mut r = g_ws_n - 1 - k
                    mut k = 0
                }
            }
        }
        if r < 0 {
            mut r = fail("internal: no block around a branch")
            mut r = 0
        }
    }
}

// The branch op (80 br, 81 br_if, 82 br_ifz) at place i to label p.
fn w_branch(op: i64, i: i64, p: i64) (r: i64)
{
    let back: i64 = 0
    let below: i64 = 0
    mut back = 0
    if p <= i { mut back = 1 }
    if op == INS_BR {
        mut r = w_spill(0, g_w_d)
    } else {
        mut below = g_w_d - 1
        if below > 0 {
            mut r = w_set(g_w_t0)
            mut r = w_spill(0, below)
            mut r = w_get(g_w_t0)
            mut g_w_sp = 1
        }
        mut r = w_cond(op - 81)
    }
    if g_w_disp == 1 {
        if back == 1 {
            mut r = w_i32(__mem_load(g_wp_seg + p * 8))
            mut r = w_set(g_w_pc)
        }
    }
    if op == INS_BR {
        mut r = w8(0x0C)
    } else {
        mut r = w8(0x0D)
    }
    mut r = wu(w_dist(p, back))
}

// The memory instructions (see a64_memory), with the offset off.
fn w_memory(op: i64, off: i64) (r: i64)
{
    let ty: i64 = 0
    let o: i64 = 0
    mut ty = mem_type(op)
    mut o = off
    if (op & 1) == 0 {
        mut r = w_set(g_w_t0)
    }
    if off < 0 {
        mut r = w_i64(off)
        mut r = w8(0x7C)
        mut o = 0
    }
    mut r = w8(0xA7)
    if (op & 1) == 1 {
        if ty == MT_I64 { mut r = w8(0x29)  mut r = w8(3) }
        if ty == MT_U8 { mut r = w8(0x31)  mut r = w8(0) }
        if ty == MT_I32 { mut r = w8(0x34)  mut r = w8(2) }
        if ty == MT_U32 { mut r = w8(0x35)  mut r = w8(2) }
        if ty == MT_I16 { mut r = w8(0x32)  mut r = w8(1) }
        if ty == MT_U16 { mut r = w8(0x33)  mut r = w8(1) }
        if ty == MT_I8 { mut r = w8(0x30)  mut r = w8(0) }
        if ty == MT_F32 { mut r = w8(0x2A)  mut r = w8(2) }
        // i32.load16_u
        if ty == MT_BF16 { mut r = w8(0x2F)  mut r = w8(1) }
        mut r = wu(o)
        if ty == MT_BF16 {
            // the upper half of a float of 4 bytes: i32.shl by 16 ;
            // f32.reinterpret_i32
            mut r = w_i32(16)
            mut r = w8(0x74)
            mut r = w8(0xBE)
        }
        if ty >= 11 {
            // f64.promote_f32 ; i64.reinterpret_f64
            mut r = w8(0xBB)
            mut r = w8(0xBD)
        }
    } else {
        mut r = w_get(g_w_t0)
        if ty >= 11 {
            // f64.reinterpret_i64 ; f32.demote_f64
            mut r = w8(0xBF)
            mut r = w8(0xB6)
        }
        if ty == MT_BF16 {
            // The upper half, rounded to nearest even; a NaN keeps its
            // sign and becomes a quiet NaN.  With w the bits:
            // (w >> 16) | 64 when (w & 0x7FFFFFFF) > 0x7F800000, else
            // (((w >> 16) & 1) + w + 0x7FFF) >> 16
            mut r = w8(0xBC)
            mut r = w_set(g_w_pc)
            mut r = w_get(g_w_pc)
            mut r = w_i32(16)
            mut r = w8(0x76)
            mut r = w_i32(64)
            mut r = w8(0x72)
            mut r = w_get(g_w_pc)
            mut r = w_i32(16)
            mut r = w8(0x76)
            mut r = w_i32(1)
            mut r = w8(0x71)
            mut r = w_get(g_w_pc)
            mut r = w8(0x6A)
            mut r = w_i32(32767)
            mut r = w8(0x6A)
            mut r = w_i32(16)
            mut r = w8(0x76)
            mut r = w_get(g_w_pc)
            mut r = w_i32(2147483647)
            mut r = w8(0x71)
            mut r = w_i32(2139095040)
            mut r = w8(0x4B)
            mut r = w8(0x1B)
        }
        if ty == MT_I64 { mut r = w8(0x37)  mut r = w8(3) }
        if ty == MT_U8 { mut r = w8(0x3C)  mut r = w8(0) }
        if ty == MT_I32 { mut r = w8(0x3E)  mut r = w8(2) }
        if ty == MT_I16 { mut r = w8(0x3D)  mut r = w8(1) }
        if ty == MT_F32 { mut r = w8(0x38)  mut r = w8(2) }
        // i32.store16
        if ty == MT_BF16 { mut r = w8(0x3B)  mut r = w8(1) }
        mut r = wu(o)
    }
    mut r = 0
}

// 1 when the divisor of the division at place i is a constant that is not
// -1: the operation before it pushes it, and nothing jumps between them.
fn w_safe_divisor(i: i64) (r: i64)
{
    mut r = 0
    if i > 0 {
        if __mem_load(g_wi_op + (g_wi_base + i - 1) * 8) == 1 {
            if __mem_load(g_wi_a + (g_wi_base + i - 1) * 8) != 0 - 1 {
                if __mem_load(g_wp_tgt + i * 8) == 0 { mut r = 1 }
            }
        }
    }
}

// The whole-number instructions: the opcode of WebAssembly.
fn w_binary(op: i64, i: i64) (r: i64)
{
    let c: i64 = 0
    mut c = 0
    if op == INS_I64_DIV {
        if w_safe_divisor(i) == 0 {
            // -2^63 / -1 stops a module, and gives -2^63 on the
            // processors: a / b is 0 - a when b is -1
            // if b == -1 (result i64): 0 - a ; else: a / b ; end
            mut r = w_set(g_w_t1)
            mut r = w_set(g_w_t0)
            mut r = w_get(g_w_t1)
            mut r = w_i64(0 - 1)
            mut r = w8(0x51)
            mut r = w8(0x04)
            mut r = w8(0x7E)
            mut r = w_i64(0)
            mut r = w_get(g_w_t0)
            mut r = w8(0x7D)
            mut r = w8(0x05)
            mut r = w_get(g_w_t0)
            mut r = w_get(g_w_t1)
            mut r = w8(0x7F)
            mut r = w8(0x0B)
            mut c = 1
        }
    }
    if op == INS_I64_ADD { mut c = 0x7C }
    if op == INS_I64_SUB { mut c = 0x7D }
    if op == INS_I64_MUL { mut c = 0x7E }
    if op == INS_I64_DIV {
        if c == 0 { mut c = 0x7F }
    }
    if op == INS_I64_REM { mut c = 0x81 }
    if op == INS_I64_AND { mut c = 0x83 }
    if op == INS_I64_OR { mut c = 0x84 }
    if op == INS_I64_XOR { mut c = 0x85 }
    if op == INS_I64_SHL { mut c = 0x86 }
    if op == INS_I64_SHR { mut c = 0x87 }
    if op == INS_I64_DIV_U { mut c = 0x80 }
    if op == INS_I64_REM_U { mut c = 0x82 }
    if op == INS_I64_SHR_U { mut c = 0x88 }
    if c > 0 {
        if c > 1 { mut r = w8(c) }
    } else {
        if op == INS_I64_EQ { mut c = 0x51 }
        if op == INS_I64_NE { mut c = 0x52 }
        if op == INS_I64_LT { mut c = 0x53 }
        if op == INS_I64_LE { mut c = 0x57 }
        if op == INS_I64_GT { mut c = 0x55 }
        if op == INS_I64_GE { mut c = 0x59 }
        if op == INS_I64_LT_U { mut c = 0x54 }
        if op == INS_I64_LE_U { mut c = 0x58 }
        if c > 0 {
            mut r = w8(c)
            mut r = w_cmp_done()
        } else {
            mut r = fail("internal: an instruction without WebAssembly code")
        }
    }
    mut r = 0
}

// --- the vector operations of a kernel (see "kernel functions on the
// web") ---

// Local h (0 the lower half, 1 the upper one) of the vector local in
// slot s, of depth k of the vector stack, and the two for a moment.
fn wv_local(s: i64, h: i64) (r: i64)
{
    mut r = g_w_v0 + 2 * s + h
}

fn wv_stack(k: i64, h: i64) (r: i64)
{
    mut r = g_w_v0 + 2 * g_wv_slots + 2 * k + h
}

fn wv_tmp(j: i64) (r: i64)
{
    mut r = g_w_v0 + 2 * g_wv_slots + 6 + j
}

// An instruction of SIMD128: 0xFD and its number.
fn w_simd(n: i64) (r: i64)
{
    mut r = w8(0xFD)
    mut r = wu(n)
}

// v128.load (0) or v128.store (11) at the address in the local g_w_ka
// plus off, which is taken as it is from 0 on (w_vaddr).
fn w_vmem(n: i64, off: i64) (r: i64)
{
    mut r = w_simd(n)
    mut r = wu(0)
    mut r = wu(off)
}

// The address on top (an i64) into g_w_ka, with off added when it is
// below 0.  Returns what remains of the offset.
fn w_vaddr(off: i64) (r: i64)
{
    let rest: i64 = 0
    let e: i64 = 0
    mut rest = off
    mut e = w8(0xA7)
    if off < 0 {
        mut e = w8(0x41)
        mut e = ws(off)
        mut e = w8(0x6A)
        mut rest = 0
    }
    mut e = w_set(g_w_ka)
    mut r = rest
}

// i8x16.shuffle of the two vectors on top: the 32-bit lanes e, e + 2,
// e + 4 and e + 6 of the 8 they hold (e 0 the even lanes, 1 the odd).
fn w_vshuffle_pairs(e: i64) (r: i64)
{
    let j: i64 = 0
    let b: i64 = 0
    mut r = w_simd(13)
    mut j = 0
    while j < 4 {
        mut b = 0
        while b < 4 {
            mut r = w8((2 * j + e) * 4 + b)
            mut b = b + 1
        }
        mut j = j + 1
    }
}

// i8x16.shuffle of the two copies of a vector on top: its 32-bit lanes
// from lane `from` on into lanes 0 and 1 (and again into 2 and 3).
fn w_vshuffle_down(from: i64) (r: i64)
{
    let j: i64 = 0
    let b: i64 = 0
    mut r = w_simd(13)
    mut j = 0
    while j < 4 {
        mut b = 0
        while b < 4 {
            mut r = w8((from + (j & 1)) * 4 + b)
            mut b = b + 1
        }
        mut j = j + 1
    }
}

// The 8 lanes of the vector at depth k folded into one, by the SIMD128
// instruction n: lane j with lane j + 4, then j + 2, then j + 1 (the
// order of f32x8.sum and f32x8.hmax).  Leaves the v128 whose lane 0 is
// the result.
fn w_vfold(k: i64, n: i64) (r: i64)
{
    mut r = w_get(wv_stack(k, 0))
    mut r = w_get(wv_stack(k, 1))
    mut r = w_simd(n)
    mut r = w8(0x22)
    mut r = wu(wv_tmp(0))
    mut r = w_get(wv_tmp(0))
    mut r = w_get(wv_tmp(0))
    mut r = w_vshuffle_down(2)
    mut r = w_simd(n)
    mut r = w8(0x22)
    mut r = wu(wv_tmp(0))
    mut r = w_get(wv_tmp(0))
    mut r = w_get(wv_tmp(0))
    mut r = w_vshuffle_down(1)
    mut r = w_simd(n)
}

// Two vectors at depths k and k + 1 into the one at k: the SIMD128
// instruction n on each half, the second operand first when swap is 1.
fn w_vbinary(k: i64, n: i64, swap: i64) (r: i64)
{
    let h: i64 = 0
    mut h = 0
    while h < 2 {
        if swap == 1 {
            mut r = w_get(wv_stack(k + 1, h))
            mut r = w_get(wv_stack(k, h))
        } else {
            mut r = w_get(wv_stack(k, h))
            mut r = w_get(wv_stack(k + 1, h))
        }
        mut r = w_simd(n)
        mut r = w_set(wv_stack(k, h))
        mut h = h + 1
    }
}

// The SIMD128 instruction n on each half of the vector at depth k.
fn w_vunary(k: i64, n: i64) (r: i64)
{
    let h: i64 = 0
    mut h = 0
    while h < 2 {
        mut r = w_get(wv_stack(k, h))
        mut r = w_simd(n)
        mut r = w_set(wv_stack(k, h))
        mut h = h + 1
    }
}

// The 32-bit lanes added in pairs, those of the two v128 in the locals
// x and y: lanes 0 + 1, 2 + 3 of x, then of y.
fn w_vpairs(x: i64, y: i64) (r: i64)
{
    mut r = w_get(x)
    mut r = w_get(y)
    mut r = w_vshuffle_pairs(0)
    mut r = w_get(x)
    mut r = w_get(y)
    mut r = w_vshuffle_pairs(1)
    mut r = w_simd(174)
}

// A vector operation (600 to 641, see "kernel functions on the web"): a is
// its operand (an offset, a count of bits, a slot), k the depth of the
// vector stack where it starts.  The numbers are those of SIMD128.
fn w_vec(op: i64, a: i64, k: i64) (r: i64)
{
    let h: i64 = 0
    let off: i64 = 0
    if op == WV_PUSH_LOCAL {
        mut h = 0
        while h < 2 {
            mut r = w_get(wv_local(a, h))
            mut r = w_set(wv_stack(k, h))
            mut h = h + 1
        }
    }
    if op == WV_POP_LOCAL {
        mut h = 0
        while h < 2 {
            mut r = w_get(wv_stack(k, h))
            mut r = w_set(wv_local(a, h))
            mut h = h + 1
        }
    }
    if op == WV_F32X8_SPLAT {
        // f32x8.splat: f64.reinterpret_i64, f32.demote_f64, f32x4.splat
        mut r = w8(0xBF)
        mut r = w8(0xB6)
        mut r = w_simd(19)
        mut r = w8(0x22)
        mut r = wu(wv_stack(k, 0))
        mut r = w_set(wv_stack(k, 1))
    }
    if op == WV_I32X8_SPLAT {
        // i32x8.splat: i32.wrap_i64, i32x4.splat
        mut r = w8(0xA7)
        mut r = w_simd(17)
        mut r = w8(0x22)
        mut r = wu(wv_stack(k, 0))
        mut r = w_set(wv_stack(k, 1))
    }
    if (op == WV_F32X8_LOAD) | (op == WV_I8X32_LOAD) {
        // 32 bytes at the address plus a
        mut off = w_vaddr(a)
        mut r = w_get(g_w_ka)
        mut r = w_vmem(0, off)
        mut r = w_set(wv_stack(k, 0))
        mut r = w_get(g_w_ka)
        mut r = w_vmem(0, off + 16)
        mut r = w_set(wv_stack(k, 1))
    }
    if op == WV_F32X8_LOAD_BF16 {
        // f32x8.load_bf16: 16 bytes, every 2 the upper half of an f32
        // (i32x4.extend_low_i16x8_u, extend_high, i32x4.shl by 16)
        mut off = w_vaddr(a)
        mut r = w_get(g_w_ka)
        mut r = w_vmem(0, off)
        mut r = w8(0x22)
        mut r = wu(wv_tmp(0))
        mut r = w_simd(169)
        mut r = w8(0x41)
        mut r = ws(16)
        mut r = w_simd(171)
        mut r = w_set(wv_stack(k, 0))
        mut r = w_get(wv_tmp(0))
        mut r = w_simd(170)
        mut r = w8(0x41)
        mut r = ws(16)
        mut r = w_simd(171)
        mut r = w_set(wv_stack(k, 1))
    }
    if op == WV_F32X8_STORE {
        mut off = w_vaddr(a)
        mut r = w_get(g_w_ka)
        mut r = w_get(wv_stack(k, 0))
        mut r = w_vmem(11, off)
        mut r = w_get(g_w_ka)
        mut r = w_get(wv_stack(k, 1))
        mut r = w_vmem(11, off + 16)
    }
    // f32x4.add, sub, mul, div; min and max are pmin and pmax with the
    // operands the other way round: a < b ? a : b and a > b ? a : b
    if op == WV_F32X8_ADD { mut r = w_vbinary(k, 228, 0) }
    if op == WV_F32X8_SUB { mut r = w_vbinary(k, 229, 0) }
    if op == WV_F32X8_MUL { mut r = w_vbinary(k, 230, 0) }
    if op == WV_F32X8_DIV { mut r = w_vbinary(k, 231, 0) }
    if op == WV_F32X8_MIN { mut r = w_vbinary(k, 234, 1) }
    if op == WV_F32X8_MAX { mut r = w_vbinary(k, 235, 1) }
    // i32x4.add, i32x4.sub, v128.xor
    if op == WV_I32X8_ADD { mut r = w_vbinary(k, 174, 0) }
    if op == WV_I32X8_SUB { mut r = w_vbinary(k, 177, 0) }
    if op == WV_I32X8_XOR { mut r = w_vbinary(k, 81, 0) }
    // f32x4.sqrt, f32x4.convert_i32x4_s, i32x4.trunc_sat_f32x4_s
    if op == WV_F32X8_SQRT { mut r = w_vunary(k, 227) }
    if op == WV_I32X8_TO_F32 { mut r = w_vunary(k, 250) }
    if op == WV_F32X8_TO_I32 { mut r = w_vunary(k, 248) }
    if op == WV_I32X8_ROTL {
        // i32x8.rotl a: shl a, shr_u 32 - a, or
        mut h = 0
        while h < 2 {
            mut r = w_get(wv_stack(k, h))
            mut r = w8(0x22)
            mut r = wu(wv_tmp(0))
            mut r = w8(0x41)
            mut r = ws(a)
            mut r = w_simd(171)
            mut r = w_get(wv_tmp(0))
            mut r = w8(0x41)
            mut r = ws(32 - a)
            mut r = w_simd(173)
            mut r = w_simd(80)
            mut r = w_set(wv_stack(k, h))
            mut h = h + 1
        }
    }
    if op == WV_F32X8_SUM {
        // f32x8.sum: f32x4.add, then lane 0 (f32x4.extract_lane) as an f64
        mut r = w_vfold(k, 228)
        mut r = w_simd(31)
        mut r = w8(0)
        mut r = w8(0xBB)
        mut r = w8(0xBD)
    }
    if op == WV_F32X8_HMAX {
        // f32x8.hmax: pmax(x, y) is y when x < y
        mut r = w_vfold(k, 235)
        mut r = w_simd(31)
        mut r = w8(0)
        mut r = w8(0xBB)
        mut r = w8(0xBD)
    }
    if op == WV_I32X8_SUM {
        // i32x8.sum: i32x4.add, lane 0 (i32x4.extract_lane), the sign
        // extended
        mut r = w_vfold(k, 174)
        mut r = w_simd(27)
        mut r = w8(0)
        mut r = w8(0xAC)
    }
    if op == WV_I32X8_HADD {
        // i32x8.hadd: the pairs of a, then those of b
        mut r = w_vpairs(wv_stack(k, 0), wv_stack(k, 1))
        mut r = w_set(wv_stack(k, 0))
        mut r = w_vpairs(wv_stack(k + 1, 0), wv_stack(k + 1, 1))
        mut r = w_set(wv_stack(k, 1))
    }
    if op == WV_I8X32_DOT4 {
        // i8x32.dot4: for each half, the bytes made i16
        // (i16x8.extend_low_i8x16_s, _high), multiplied and added in
        // pairs (i32x4.dot_i16x8_s), then those sums in pairs
        mut h = 0
        while h < 2 {
            mut r = w_get(wv_stack(k, h))
            mut r = w_simd(135)
            mut r = w_get(wv_stack(k + 1, h))
            mut r = w_simd(135)
            mut r = w_simd(186)
            mut r = w_set(wv_tmp(0))
            mut r = w_get(wv_stack(k, h))
            mut r = w_simd(136)
            mut r = w_get(wv_stack(k + 1, h))
            mut r = w_simd(136)
            mut r = w_simd(186)
            mut r = w_set(wv_tmp(1))
            mut r = w_vpairs(wv_tmp(0), wv_tmp(1))
            mut r = w_set(wv_stack(k, h))
            mut h = h + 1
        }
    }
    mut r = 0
}

// The operations from 500 on (see wa_pops).
fn w_own(op: i64, a: i64, b: i64, i: i64) (r: i64)
{
    let d: i64 = 0
    let k: i64 = 0
    mut d = g_w_d
    if op >= WV_F32X8_SPLAT {
        mut r = w_vec(op, a, b)
    }
    if op == WOP_HOST_CALL {
        mut r = w8(0x10)
        mut r = wu(g_wh_imps + __mem_load(g_wh_imp + a * 8) - 1)
    }
    if op == WOP_COPY {
        mut k = d - 1 - a
        mut r = w_spill(k, d)
        mut r = w_fill(k, d)
        mut r = w_get(g_w_s0 + k)
    }
    if op == WOP_DROP_BELOW {
        mut r = w_set(g_w_t0)
        mut k = 0
        while k < a {
            mut r = w8(0x1A)
            mut k = k + 1
        }
        mut r = w_get(g_w_t0)
    }
    if op == WOP_CORO_WAIT {
        mut k = d - 1 - b
        mut r = w_spill(k, d)
        mut r = w_fill(k, d)
        mut r = w_frame_num(32, a)
        mut r = w_frame_local(40, g_w_s0 + k)
        mut r = w_frame_num(24, 0)
    }
    if op == WOP_SUSPEND {
        mut r = w_spill(0, d)
        mut r = w_i32(__mem_load(g_wp_seg + (i + 1) * 8))
        mut r = w_set(g_w_pc)
        mut r = w8(0x0C)
        mut r = wu(g_w_segs - 1 - g_w_seg)
    }
    if op == WOP_WAIT_END {
        mut r = w_frame_num(32, 0)
        mut r = w_frame_num(40, 0)
    }
    if op == WOP_PUSH_FRAME {
        mut r = w8(0x23)
        mut r = w8(1)
    }
    if op == WOP_CORO_RUN {
        // global 1 (the running coroutine) is the frame during the call
        mut r = w_set(g_w_t0)
        mut r = w8(0x23)
        mut r = w8(1)
        mut r = w_set(g_w_t1)
        mut r = w_get(g_w_t0)
        mut r = w8(0x24)
        mut r = w8(1)
        mut r = w_get(g_w_t0)
        mut r = w8(0xA7)
        mut r = w_load(8)
        mut r = w8(0xA7)
        mut r = w8(0x11)
        mut r = wu(wt_arity(0))
        mut r = w8(0)
        mut r = w8(0x1A)
        mut r = w_get(g_w_t1)
        mut r = w8(0x24)
        mut r = w8(1)
        mut r = w_i64(0)
    }
    if op == WOP_YIELD_TOP {
        mut r = w_set(g_w_t0)
        mut r = w_frame_local(24, g_w_t0)
    }
    if op == WOP_YIELD_TO {
        mut r = w_set(g_w_t0)
        mut r = w_set(g_w_t1)
        mut r = w_frame_local(64, g_w_t1)
        mut r = w_frame_local(24, g_w_t0)
        mut r = w_get(g_w_t0)
    }
    if op == WOP_YIELD_0 { mut r = w_frame_num(24, 0) }
    if op == WOP_FLOAT {
        mut r = w_set(g_w_t0)
        mut r = w8(0xBF)
        mut r = w_get(g_w_t0)
        mut r = w8(0xBF)
        mut r = w8(a)
        // a comparison gives an i32 (i64.extend_i32_u)
        if a < 0x80 { mut r = w8(0xAD) } else { mut r = w8(0xBD) }
    }
    if op == WOP_F2I {
        // i64.trunc_sat_f64_s
        mut r = w8(0xBF)
        mut r = w8(0xFC)
        mut r = w8(6)
    }
    if op == WOP_I2F {
        mut r = w8(0xB9)
        mut r = w8(0xBD)
    }
    if op == WOP_F32_ROUND {
        mut r = w8(0xBF)
        mut r = w8(0xB6)
        mut r = w8(0xBB)
        mut r = w8(0xBD)
    }
    if op == WOP_FSQRT {
        mut r = w8(0xBF)
        mut r = w8(0x9F)
        mut r = w8(0xBD)
    }
    if op == WOP_DROP_PUSH {
        mut k = 0
        while k < a {
            mut r = w8(0x1A)
            mut k = k + 1
        }
        mut r = w_i64(b)
    }
    if op == WOP_STOP {
        mut r = w8(0)
        mut r = w_i64(0)
    }
    if op == WOP_ALLOCA {
        // The size, rounded up to 16 bytes, must fit between the stack
        // pointer (global 0) and the start of the stack.
        mut r = w8(0xA7)
        mut r = w_i32(15)
        mut r = w8(0x6A)
        mut r = w_i32(0 - 16)
        mut r = w8(0x71)
        mut r = w_set(g_w_pc)
        mut r = w8(0x23)
        mut r = w8(0)
        mut r = w_i32(g_w_astk)
        mut r = w8(0x6B)
        mut r = w_get(g_w_pc)
        mut r = w8(0x49)
        mut r = w8(0x04)
        mut r = w8(0x40)
        mut r = w8(0)
        mut r = w8(0x0B)
        mut r = w8(0x23)
        mut r = w8(0)
        mut r = w_get(g_w_pc)
        mut r = w8(0x6B)
        mut r = w8(0x24)
        mut r = w8(0)
        mut r = w8(0x23)
        mut r = w8(0)
        mut r = w8(0xAD)
    }
    if op == WOP_ATOMIC_ADD {
        mut r = w_set(g_w_t0)
        mut r = w_set(g_w_t1)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_get(g_w_t0)
        mut r = w8(0x7C)
        mut r = w_store(0)
    }
    if op == WOP_ATOMIC_CAS {
        // the address and the old value in stack locals
        mut k = g_w_s0 + d - 3
        mut r = w_set(g_w_t0)
        mut r = w_set(g_w_t1)
        mut r = w_set(k)
        mut r = w_get(k)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_set(k + 1)
        mut r = w_get(k + 1)
        mut r = w_get(g_w_t1)
        mut r = w8(0x51)
        mut r = w8(0x04)
        mut r = w8(0x40)
        mut r = w_get(k)
        mut r = w8(0xA7)
        mut r = w_get(g_w_t0)
        mut r = w_store(0)
        mut r = w8(0x0B)
        mut r = w_get(k + 1)
    }
    if op == WOP_ATOMIC_SWAP {
        mut r = w_set(g_w_t0)
        mut r = w_set(g_w_t1)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_get(g_w_t0)
        mut r = w_store(0)
    }
    if op == WOP_MEM_GROW {
        mut r = w8(0xA7)
        mut r = w8(0x40)
        mut r = w8(0)
        mut r = w8(0xAC)
    }
    if op == WOP_CORO_CREATE {
        // a makes the frame; the arguments go into its slots
        mut r = w_spill(d - b, d)
        mut r = w_get(g_w_s0 + d - b)
        mut r = w_i64(b - 1)
        mut r = w8(0x10)
        mut r = wu(wa_index(a))
        mut r = w_set(g_w_t0)
        if b > 1 {
            mut r = w_get(g_w_t0)
            mut r = w_i64(0)
            mut r = w8(0x52)
            mut r = w8(0x04)
            mut r = w8(0x40)
            mut k = 0
            while k < b - 1 {
                mut r = w_get(g_w_t0)
                mut r = w8(0xA7)
                mut r = w_get(g_w_s0 + d - b + 1 + k)
                mut r = w_store(72 + k * 8)
                mut k = k + 1
            }
            mut r = w8(0x0B)
        }
        mut r = w_get(g_w_t0)
    }
    if op == WOP_CORO_END {
        mut r = w_set(g_w_t0)
        mut r = w_frame_local(24, g_w_t0)
        mut r = w_frame_num(16, 1)
        mut r = w_i64(0)
        mut r = w8(0x0F)
    }
    if op == WOP_UNREACHABLE { mut r = w8(0) }
    if op == WOP_THREAD_WAIT {
        // 0 when the word has another value already
        mut r = w_set(g_w_t0)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_get(g_w_t0)
        mut r = w8(0x51)
        mut r = w8(0x04)
        mut r = w8(0x40)
        mut r = w8(0)
        mut r = w8(0x0B)
        mut r = w_i64(0)
    }
    mut r = 0
}

// The number of function f in the module.
fn wa_index(f: i64) (r: i64)
{
    mut r = g_wh_imps * 2 + __mem_load(g_wf_num + f * 8)
}

// Operation i of the function.
// The global of a WebAssembly module that holds word k (2 to 8) of the
// results of retn and ret2: global 2, then those behind the program's.
fn w_ret_global(k: i64) (r: i64)
{
    mut r = 2
    if k >= 3 { mut r = g_glob_n + k }
}

fn w_op(i: i64) (r: i64)
{
    let op: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut op = __mem_load(g_wi_op + (g_wi_base + i) * 8)
    mut a = __mem_load(g_wi_a + (g_wi_base + i) * 8)
    mut b = __mem_load(g_wi_b + (g_wi_base + i) * 8)
    if op >= WOP_HOST_CALL {
        mut r = w_own(op, a, b, i)
    } else {
    if op >= INS_I64_LOAD {
        mut r = w_memory(op, a)
    } else {
    if op == INS_PUSH_LOCAL {
        mut r = w_get(a)
    } else {
    if op == INS_POP_LOCAL {
        mut r = w_set(a)
    } else {
    if op == INS_PUSH_I64 {
        mut r = w_i64(a)
    } else {
    if op == INS_PUSH_GLOBAL {
        mut r = w8(0x23)
        mut r = wu(3 + a)
    } else {
    if op == INS_POP_GLOBAL {
        mut r = w8(0x24)
        mut r = wu(3 + a)
    } else {
    if op == INS_POP {
        mut r = w8(0x1A)
    } else {
    if op == INS_CALL {
        mut r = w8(0x10)
        mut r = wu(wa_index(a))
    } else {
    if op == INS_CALL_PTR {
        // the function value lies below its b - 1 arguments
        if b > 1 {
            mut r = w_spill(g_w_d - b, g_w_d)
            mut r = w_fill(g_w_d - b + 1, g_w_d)
            mut r = w_get(g_w_s0 + g_w_d - b)
        }
        mut r = w8(0xA7)
        mut r = w8(0x11)
        mut r = wu(wt_arity(b - 1))
        mut r = w8(0)
    } else {
    if op == INS_PUSH_FN {
        mut r = w_i64(__mem_load(g_wf_tab + a * 8))
    } else {
    if op == INS_I64_NEG {
        // times -1
        mut r = w_i64(0 - 1)
        mut r = w8(0x7E)
    } else {
    if op == INS_I64_EQZ {
        mut r = w_cond(1)
        mut r = w_cmp_done()
    } else {
    if op == INS_PUSH_RET2 {
        mut r = w8(0x23)
        mut r = w8(2)
    } else {
    if op == INS_RET {
        if g_w_al == 1 {
            mut r = w_get(g_w_sv)
            mut r = w8(0x24)
            mut r = w8(0)
        }
        mut r = w8(0x0F)
    } else {
    if op == INS_RET2 {
        // ret2: the second result is in global 2
        mut r = w8(0x24)
        mut r = w8(2)
        if g_w_al == 1 {
            mut r = w_get(g_w_sv)
            mut r = w8(0x24)
            mut r = w8(0)
        }
        mut r = w8(0x0F)
    } else {
    if op == INS_RETN {
        // retn a: the words a down to 2 go to their globals (w_ret_global)
        mut b = a
        while b >= 2 {
            mut r = w8(0x24)
            mut r = wu(w_ret_global(b))
            mut b = b - 1
        }
        if g_w_al == 1 {
            mut r = w_get(g_w_sv)
            mut r = w8(0x24)
            mut r = w8(0)
        }
        mut r = w8(0x0F)
    } else {
    if op == INS_PUSH_RETN {
        // push_retn a
        mut r = w8(0x23)
        mut r = wu(w_ret_global(a))
    } else {
    if op >= INS_BR {
        mut r = w_branch(op, i, a)
    } else {
        mut r = w_binary(op, i)
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    mut r = 0
}

// Open the block or the loop (kind 1) of label p, which ends at end.
fn w_open(kind: i64, p: i64, end: i64) (r: i64)
{
    __mem_store(g_ws_kind + g_ws_n * 8, kind)
    __mem_store(g_ws_lab + g_ws_n * 8, p)
    __mem_store(g_ws_end + g_ws_n * 8, end)
    mut g_ws_n = g_ws_n + 1
    mut r = w8(2 + kind)
    mut r = w8(0x40)
}

// The blocks and loops that end or start at place i.
fn w_scopes(i: i64) (r: i64)
{
    let more: i64 = 0
    let p: i64 = 0
    let e: i64 = 0
    mut more = 1
    while more == 1 {
        mut more = 0
        if g_ws_n > 0 {
            if __mem_load(g_ws_end + (g_ws_n - 1) * 8) == i {
                mut r = w8(0x0B)
                mut g_ws_n = g_ws_n - 1
                mut more = 1
            }
        }
    }
    // what starts here, from the outermost: the list of blocks has the
    // one that ends last in front
    mut e = __mem_load(g_wp_loop + i * 8)
    mut p = __mem_load(g_wp_head + i * 8)
    while p >= 0 {
        if e >= p {
            mut r = w_open(1, i, e)
            mut e = 0
        }
        mut r = w_open(0, p, p)
        mut p = __mem_load(g_wp_next + p * 8)
        if p == 0 { mut p = 0 - 1 }
    }
    if e > 0 {
        mut r = w_open(1, i, e)
    }
    mut r = 0
}

// The number of every label for br_table; the start of the function is
// number 0.  Returns how many there are.
fn wa_segments(n: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    mut k = 0
    __mem_store(g_wp_seg, 0)
    mut i = 1
    while i <= n {
        if __mem_load(g_wp_tgt + i * 8) == 1 {
            mut k = k + 1
            __mem_store(g_wp_seg + i * 8, k)
        }
        mut i = i + 1
    }
    mut r = k + 1
}

// The start of a function that uses br_table: a coroutine takes its slots
// and its operand stack from the frame, then the loop, the blocks and the
// table.
fn w_disp_begin(slots: i64) (r: i64)
{
    let k: i64 = 0
    if g_w_co == 1 {
        mut r = w8(0x23)
        mut r = w8(1)
        mut r = w8(0xA7)
        mut r = w_set(g_w_fr)
        mut k = 0
        while k < slots {
            mut r = w_get(g_w_fr)
            mut r = w_load(72 + k * 8)
            mut r = w_set(k)
            mut k = k + 1
        }
        mut k = 0
        while k < g_w_ymax {
            mut r = w_get(g_w_fr)
            mut r = w_load(80 + (slots + k) * 8)
            mut r = w_set(g_w_s0 + k)
            mut k = k + 1
        }
        mut r = w_get(g_w_fr)
        mut r = w_load(0)
        mut r = w8(0xA7)
        mut r = w_set(g_w_pc)
    }
    mut r = w8(3)
    mut r = w8(0x40)
    mut k = 0
    while k < g_w_segs + g_w_co {
        mut r = w8(2)
        mut r = w8(0x40)
        mut k = k + 1
    }
    mut r = w_get(g_w_pc)
    mut r = w8(0x0E)
    mut r = wu(g_w_segs - 1)
    mut k = 0
    while k < g_w_segs {
        mut r = wu(k)
        mut k = k + 1
    }
    mut r = w8(0x0B)
}

// The end of such a function: a coroutine is suspended here, with the
// label where it goes on in g_w_pc.
fn w_disp_end(slots: i64) (r: i64)
{
    let k: i64 = 0
    mut r = w8(0)
    if g_w_co == 1 {
        mut r = w8(0x0B)
        mut r = w_get(g_w_fr)
        mut r = w_get(g_w_pc)
        mut r = w8(0xAD)
        mut r = w_store(0)
        mut k = 0
        while k < slots {
            mut r = w_frame_local(72 + k * 8, k)
            mut k = k + 1
        }
        mut k = 0
        while k < g_w_ymax {
            mut r = w_frame_local(80 + (slots + k) * 8, g_w_s0 + k)
            mut k = k + 1
        }
        mut r = w_i64(0)
        mut r = w8(0x0F)
    }
    mut r = w8(0x0B)
}

// Write the function being read: its list of operations is complete.
fn wa_function() (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let slots: i64 = 0
    let params: i64 = 0
    let d: i64 = 0
    let live: i64 = 0
    mut n = wa_here()
    mut slots = g_loc_n - g_loc_base
    mut params = g_par_n
    mut g_w_co = is_coro()
    if g_w_co == 1 { mut params = 0 }
    mut r = wa_depths(n)
    if g_errors == 0 {
        mut g_w_disp = g_w_co
        if g_w_co == 0 {
            if wa_shape(n) == 0 { mut g_w_disp = 1 }
        }
        mut g_w_t0 = slots
        mut g_w_t1 = slots + 1
        mut g_w_s0 = slots + 2
        mut g_w_pc = slots + 2 + g_w_max
        mut g_w_fr = g_w_pc + 1
        mut g_w_sv = g_w_pc + 2
        mut g_w_ka = g_w_pc + 3
        mut g_w_v0 = g_w_pc + 4
        mut g_wv_slots = slots
        __mem_store(g_w_body + 8, 0)
        // the locals: i64 for the slots and the stack, three i32; a
        // kernel with vectors has a fourth i32 and its v128
        if (g_kern == 1) & (g_wv_on == 1) {
            mut r = w8(3)
        } else {
            mut r = w8(2)
        }
        mut r = wu(slots - params + 2 + g_w_max)
        mut r = w8(0x7E)
        if (g_kern == 1) & (g_wv_on == 1) {
            mut r = w8(4)
            mut r = w8(0x7F)
            mut r = wu(2 * slots + 8)
            mut r = w8(0x7B)
        } else {
            mut r = w8(3)
            mut r = w8(0x7F)
        }
        if g_w_al == 1 {
            mut r = w8(0x23)
            mut r = w8(0)
            mut r = w_set(g_w_sv)
        }
        mut g_w_sp = 0
        mut g_w_cmp = 0
        mut g_ws_n = 0
        mut g_w_seg = 0
        if g_w_disp == 1 {
            mut g_w_segs = wa_segments(n)
            mut r = w_disp_begin(slots)
        }
        mut live = 1
        mut i = 0
        while i <= n {
            mut d = __mem_load(g_wp_dep + i * 8)
            if __mem_load(g_wp_tgt + i * 8) == 1 {
                // the operand stack waits in the stack locals here
                if live == 1 {
                    if g_w_sp == 0 { mut r = w_spill(0, d) }
                }
                mut g_w_sp = 1
                if g_w_disp == 1 {
                    if i > 0 {
                        mut r = w8(0x0B)
                        mut g_w_seg = g_w_seg + 1
                    }
                }
            }
            if g_w_disp == 0 { mut r = w_scopes(i) }
            mut live = 0
            if d >= 0 {
                mut live = 1
                if i < n {
                    if g_w_sp == 1 { mut r = w_fill(0, d) }
                    mut g_w_sp = 0
                    mut g_w_d = d
                    mut r = w_op(i)
                    mut live = 1 - wa_ends(__mem_load(g_wi_op + (g_wi_base + i) * 8))
                }
            }
            mut i = i + 1
        }
        if g_w_disp == 1 {
            mut r = w_disp_end(slots)
        }
        // nothing runs past the end of a function
        mut r = w8(0)
        mut r = w8(0x0B)
        __mem_store(g_wf_off + g_scope * 8, __mem_load(g_w_code + 8))
        mut r = wb_sized(g_w_code, g_w_body)
        __mem_store(g_wf_len + g_scope * 8, __mem_load(g_w_code + 8) - __mem_load(g_wf_off + g_scope * 8))
    }
    mut r = 0
}

// The start and the end of a function in the text (called with g_depth
// counting it).
fn wa_func_begin() (r: i64)
{
    __mem_store(g_wi_stack + g_depth * 8, g_wi_base)
    mut g_wi_base = g_wi_n
    mut r = wa_drop()
}

fn wa_func_end() (r: i64)
{
    if g_phase == 2 {
        if g_w_dry == 0 {
            if g_w_drop == 0 { mut r = wa_function() }
        }
    }
    mut g_wi_n = g_wi_base
    mut g_wi_base = __mem_load(g_wi_stack + g_depth * 8)
    mut r = 0
}

// Set g_w_drop for the function g_scope.
fn wa_drop() (r: i64)
{
    mut g_w_drop = 0
    if g_phase == 2 {
        if g_w_dry == 0 {
            if g_scope > 0 {
                mut g_w_drop = 1 - __mem_load(g_wf_live + g_scope * 8)
            }
        }
    }
    mut r = 0
}

// --- the module ---

// The type whose bytes are in g_w_tmp: its number, the same for the same
// bytes.
fn wt_number() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let found: i64 = 0
    mut found = 0 - 1
    mut n = __mem_load(g_w_tmp + 8)
    mut a = __mem_load(g_w_tmp)
    mut i = 0
    while i < g_wt_n {
        if found < 0 {
            if __mem_load(g_wt_len + i * 8) == n {
                mut b = __mem_load(g_w_types) + __mem_load(g_wt_off + i * 8)
                mut found = i
                mut j = 0
                while j < n {
                    if __byte_load(a, j) != __byte_load(b, j) {
                        mut found = 0 - 1
                        mut j = n
                    }
                    mut j = j + 1
                }
            }
        }
        mut i = i + 1
    }
    if found < 0 {
        mut found = g_wt_n
        __mem_store(g_wt_off + found * 8, __mem_load(g_w_types + 8))
        __mem_store(g_wt_len + found * 8, n)
        mut r = wb_copy(g_w_types, a, n)
        mut g_wt_n = g_wt_n + 1
    }
    mut r = found
}

// The type of a function of the program with n parameters.
fn wt_arity(n: i64) (r: i64)
{
    let i: i64 = 0
    mut r = __mem_load(g_wt_ar + n * 8) - 1
    if r < 0 {
        __mem_store(g_w_tmp + 8, 0)
        mut r = wb8(g_w_tmp, 0x60)
        mut r = wbu(g_w_tmp, n)
        mut i = 0
        while i < n {
            mut r = wb8(g_w_tmp, 0x7E)
            mut i = i + 1
        }
        mut r = wb8(g_w_tmp, 1)
        mut r = wb8(g_w_tmp, 0x7E)
        mut r = wt_number()
        __mem_store(g_wt_ar + n * 8, r + 1)
    }
}

// The type that type t of the host has in WebAssembly (an address and a
// length are both i32).
fn wt_value(t: i64) (r: i64)
{
    mut r = 0x7F
    if t == 7 { mut r = 0x7E }
    if t == 8 { mut r = 0x7E }
    if t == 9 { mut r = 0x7D }
    if t == 10 { mut r = 0x7C }
}

// The type of a function of the host (or an exported one) with the n
// types at place par and the result res.
fn wt_host(par: i64, n: i64, res: i64) (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    __mem_store(g_w_tmp + 8, 0)
    mut r = wb8(g_w_tmp, 0x60)
    mut r = wbu(g_w_tmp, host_slots(par, n))
    mut i = 0
    while i < n {
        mut t = __byte_load(g_wh_types, par + i)
        mut r = wb8(g_w_tmp, wt_value(t))
        if t > 16 { mut r = wb8(g_w_tmp, 0x7F) }
        mut i = i + 1
    }
    if res == 0 {
        mut r = wb8(g_w_tmp, 0)
    } else {
        if res > 16 {
            mut r = wb8(g_w_tmp, 2)
            mut r = wb8(g_w_tmp, 0x7F)
            mut r = wb8(g_w_tmp, 0x7F)
        } else {
            mut r = wb8(g_w_tmp, 1)
            mut r = wb8(g_w_tmp, wt_value(res))
        }
    }
    mut r = wt_number()
}

// The word of the DFVM on top becomes a value of type t for the host.
fn w_to_host(t: i64) (r: i64)
{
    mut r = 0
    if t == 9 {
        mut r = w8(0xBF)
        mut r = w8(0xB6)
    } else {
        if t == 10 {
            mut r = w8(0xBF)
        } else {
            if wt_value(t) == 0x7F { mut r = w8(0xA7) }
        }
    }
    mut r = 0
}

// And a value of type t of the host becomes a word of the DFVM: numbers
// of fewer bits are cut to their type, and any bool but 0 is 1.
fn w_from_host(t: i64) (r: i64)
{
    if t == 1 { mut r = w8(0xC0) }
    if t == 3 { mut r = w8(0xC1) }
    if t == 2 {
        mut r = w_i32(255)
        mut r = w8(0x71)
    }
    if t == 4 {
        mut r = w_i32(65535)
        mut r = w8(0x71)
    }
    if t == 12 {
        mut r = w_i32(0)
        mut r = w8(0x47)
    }
    if t == 9 { mut r = w8(0xBB) }
    if t == 9 { mut r = w8(0xBD) }
    if t == 10 { mut r = w8(0xBD) }
    if wt_value(t) == 0x7F {
        mut r = 0xAD
        if t == 1 { mut r = 0xAC }
        if t == 3 { mut r = 0xAC }
        if t == 5 { mut r = 0xAC }
        mut r = w8(r)
    }
    mut r = 0
}

// The shim of function h of the host: parameters of 64 bits, the call of
// the import, one result of 64 bits.
fn wa_shim(h: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let par: i64 = 0
    let slot: i64 = 0
    let t: i64 = 0
    let res: i64 = 0
    __mem_store(g_w_body + 8, 0)
    mut r = w8(0)
    mut par = __mem_load(g_wh_par + h * 8)
    mut n = __mem_load(g_wh_np + h * 8)
    mut slot = 0
    mut i = 0
    while i < n {
        mut t = __byte_load(g_wh_types, par + i)
        mut r = w_get(slot)
        mut r = w_to_host(t)
        mut slot = slot + 1
        if t > 16 {
            mut r = w_get(slot)
            mut r = w8(0xA7)
            mut slot = slot + 1
        }
        mut i = i + 1
    }
    mut r = w8(0x10)
    mut r = wu(__mem_load(g_wh_imp + h * 8) - 1)
    mut res = __mem_load(g_wh_res + h * 8)
    if res == 0 {
        // os_exit does not return
        if h + 1 == __mem_load(g_wh_bid + 56 * 8) { mut r = w8(0) }
        mut r = w_i64(0)
    } else {
        if res > 16 {
            // the length is the second result, in global 2
            mut r = w8(0xAD)
            mut r = w8(0x24)
            mut r = w8(2)
        }
        mut r = w_from_host(res)
    }
    mut r = w8(0x0B)
    mut r = wb_sized(g_w_sec, g_w_body)
}

// The function that the host calls for .export line x.
fn wa_export(x: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let par: i64 = 0
    let slot: i64 = 0
    let t: i64 = 0
    let res: i64 = 0
    __mem_store(g_w_body + 8, 0)
    mut r = w8(0)
    mut par = __mem_load(g_wx_par + x * 8)
    mut n = __mem_load(g_wx_np + x * 8)
    mut slot = 0
    mut i = 0
    while i < n {
        mut t = __byte_load(g_wh_types, par + i)
        mut r = w_get(slot)
        mut r = w_from_host(t)
        mut slot = slot + 1
        if t > 16 {
            mut r = w_get(slot)
            mut r = w8(0xAD)
            mut slot = slot + 1
        }
        mut i = i + 1
    }
    mut r = w8(0x10)
    mut r = wu(wa_index(__mem_load(g_wx_fn + x * 8)))
    mut res = __mem_load(g_wx_res + x * 8)
    if res == 0 {
        mut r = w8(0x1A)
    } else {
        mut r = w_to_host(res)
        if res > 16 {
            mut r = w8(0x23)
            mut r = w8(2)
            mut r = w8(0xA7)
        }
    }
    mut r = w8(0x0B)
    mut r = wb_sized(g_w_sec, g_w_body)
}

// The function main(argc, argv) for the host: f is main of the program.
fn wa_main(f: i64) (r: i64)
{
    let i: i64 = 0
    __mem_store(g_w_body + 8, 0)
    mut r = w8(0)
    mut i = 0
    while i < __mem_load(g_fn_params + f * 8) {
        mut r = w_get(i)
        mut r = w8(0xAD)
        mut i = i + 1
    }
    mut r = w8(0x10)
    mut r = wu(wa_index(f))
    mut r = w8(0xA7)
    mut r = w8(0x0B)
    mut r = wb_sized(g_w_sec, g_w_body)
}

// Mark what function f uses, and the functions that these use.  work
// holds the functions marked and not looked at yet.
fn wa_reach(f: i64, work: i64) (r: i64)
{
    let n: i64 = 0
    let g: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    mut n = 0
    if __mem_load(g_wf_live + f * 8) == 0 {
        __mem_store(g_wf_live + f * 8, 1)
        __mem_store(work, f)
        mut n = 1
    }
    while n > 0 {
        mut n = n - 1
        mut g = __mem_load(work + n * 8)
        mut e = __mem_load(g_we_head + g * 8)
        while e > 0 {
            mut t = __mem_load(g_we_to + (e - 1) * 8)
            if t == 0 - 1 { mut g_w_alloca = 1 }
            if t <= 0 - 2 { __mem_store(g_wh_imp + (0 - 2 - t) * 8, 1) }
            if t >= 4294967296 {
                mut t = t - 4294967296
                __mem_store(g_wf_tab + t * 8, 1)
            }
            if t > 0 {
                if __mem_load(g_wf_live + t * 8) == 0 {
                    __mem_store(g_wf_live + t * 8, 1)
                    __mem_store(work + n * 8, t)
                    mut n = n + 1
                }
            }
            mut e = __mem_load(g_we_next + (e - 1) * 8)
        }
    }
    mut r = 0
}

// 1 when one of the functions of the host in use or an exported one has a
// string or a slice in its declaration: the host needs memory for what it
// passes.
fn wa_host_memory() (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = g_wh_own
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            if wa_has_memory(__mem_load(g_wh_par + i * 8), __mem_load(g_wh_np + i * 8), __mem_load(g_wh_res + i * 8)) == 1 { mut r = 1 }
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_wx_n {
        if wa_has_memory(__mem_load(g_wx_par + i * 8), __mem_load(g_wx_np + i * 8), __mem_load(g_wx_res + i * 8)) == 1 { mut r = 1 }
        mut i = i + 1
    }
}

fn wa_has_memory(par: i64, n: i64, res: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if res >= 13 { mut r = 1 }
    mut i = 0
    while i < n {
        if __byte_load(g_wh_types, par + i) >= 13 { mut r = 1 }
        mut i = i + 1
    }
}

// What the module holds: the functions that can be reached from main (its
// function number, or 0) and the exported functions, with their numbers,
// the function values and the imports; and where the data lies.
fn wa_plan(mainf: i64) (r: i64)
{
    let i: i64 = 0
    let work: i64 = 0
    let at: i64 = 0
    let coros: i64 = 0
    mut work = alloc((g_wf_n + 2) * 8)
    mut g_w_alloca = 0
    if mainf > 0 { mut r = wa_reach(mainf, work) }
    mut i = 0
    while i < g_wx_n {
        mut r = wa_reach(__mem_load(g_wx_fn + i * 8), work)
        mut i = i + 1
    }
    mut i = wa_host_memory()
    if mainf > 0 {
        if __mem_load(g_fn_params + mainf * 8) > 1 { mut i = 1 }
    }
    if i == 1 {
        mut r = wa_reach(wa_rtl(31), work)
        mut r = wa_reach(wa_rtl(37), work)
    }
    mut g_wf_lives = 0
    mut g_wf_tabs = 0
    mut coros = 0
    mut i = 1
    while i <= g_wf_n {
        if __mem_load(g_wf_live + i * 8) == 1 {
            __mem_store(g_wf_num + i * 8, g_wf_lives)
            mut g_wf_lives = g_wf_lives + 1
            if __mem_load(g_wf_tab + i * 8) == 1 {
                mut g_wf_tabs = g_wf_tabs + 1
                __mem_store(g_wf_tab + i * 8, g_wf_tabs)
                if __mem_load(g_fn_coro + i * 8) == 1 { mut coros = 1 }
            }
        }
        mut i = i + 1
    }
    mut g_wh_imps = 0
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) == 1 {
            mut g_wh_imps = g_wh_imps + 1
            __mem_store(g_wh_imp + i * 8, g_wh_imps)
        }
        mut i = i + 1
    }
    // The memory: 4096 bytes that nothing uses, 1024 bytes of the runtime,
    // the frame sizes of the coroutines, the stack, the strings.
    mut at = 4096 + 1024
    mut g_w_atab = 0
    if coros == 1 {
        mut g_w_atab = at
        mut at = at + ((g_wf_tabs + 2) / 2) * 16
    }
    mut g_w_astk = at
    if g_w_alloca == 1 { mut at = at + 1048576 }
    mut g_w_astr = at
    mut r = 0
}

// Put the part of the module in g_w_sec into it, as section id.
fn wa_section(id: i64) (r: i64)
{
    mut r = wb8(g_w_mod, id)
    mut r = wb_sized(g_w_mod, g_w_sec)
    __mem_store(g_w_sec + 8, 0)
    mut r = 0
}

// A name given as a string literal.
fn ws_lit(s: string) (r: i64)
{
    mut r = wb_name(g_w_sec, s, str_len(s))
}

// The symbol idx as a name.
fn ws_sym(idx: i64) (r: i64)
{
    mut r = wb_name(g_w_sec, g_src + __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
}

// One export: the name is written already; kind 0 a function, 2 the
// memory, and the number.
fn ws_export(kind: i64, n: i64) (r: i64)
{
    mut r = wb8(g_w_sec, kind)
    mut r = wbu(g_w_sec, n)
}

// The start of a piece of data for address a, n bytes.
fn ws_data(a: i64, n: i64) (r: i64)
{
    mut r = wb8(g_w_sec, 0)
    mut r = wb8(g_w_sec, 0x41)
    mut r = wbs(g_w_sec, a)
    mut r = wb8(g_w_sec, 0x0B)
    mut r = wbu(g_w_sec, n)
}

fn ws64(v: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < 8 {
        mut r = wb8(g_w_sec, v >> (i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// 1 when the export name idx (a symbol) is the string lit.
fn wa_sym_is(idx: i64, lit: string) (r: i64)
{
    mut g_ws = __mem_load(g_sym_ptr + idx * 8)
    mut g_wl = __mem_load(g_sym_len + idx * 8)
    mut r = word_is(lit)
}

// The section with the declarations of the functions between the program
// and the host, for the host: its name is "alang", and it holds a line of
// text for each one, "extern NAME TYPE ... : TYPE" and "export ...".
fn wa_decls() (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    mut n = 0
    mut r = ws_lit("alang")
    mut i = g_wh_own
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            mut r = wb_copy(g_w_sec, "extern ", 7)
            mut r = wb_copy(g_w_sec, __mem_load(g_wh_name + i * 8), __mem_load(g_wh_txt + i * 8))
            mut r = wb8(g_w_sec, 10)
            mut n = n + 1
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_wx_n {
        mut r = wb_copy(g_w_sec, "export ", 7)
        mut r = wb_copy(g_w_sec, g_src + __mem_load(g_sym_ptr + __mem_load(g_wx_sym + i * 8) * 8), __mem_load(g_wx_txt + i * 8))
        mut r = wb8(g_w_sec, 10)
        mut n = n + 1
        mut i = i + 1
    }
    if n > 0 {
        mut r = wa_section(0)
    }
    __mem_store(g_w_sec + 8, 0)
    mut r = 0
}

// The section with the names of the functions, which a browser shows in
// its messages.
fn wa_names() (r: i64)
{
    let i: i64 = 0
    let b: i64 = 0
    let idx: i64 = 0
    mut b = wb_new()
    mut r = wbu(b, g_wh_imps + g_wf_lives)
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            mut r = wbu(b, __mem_load(g_wh_imp + i * 8) - 1)
            mut r = wb_name(b, __mem_load(g_wh_name + i * 8), __mem_load(g_wh_len + i * 8))
        }
        mut i = i + 1
    }
    mut i = 1
    while i <= g_wf_n {
        if __mem_load(g_wf_live + i * 8) == 1 {
            mut idx = __mem_load(g_wf_sym + i * 8)
            mut r = wbu(b, wa_index(i))
            mut r = wb_name(b, g_src + __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
        }
        mut i = i + 1
    }
    mut r = ws_lit("name")
    mut r = wb8(g_w_sec, 1)
    mut r = wb_sized(g_w_sec, b)
    mut r = wa_section(0)
}

// Write the module: mainf is the function number of main, or 0.
fn wa_module(path: i64, mainf: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let idx: i64 = 0
    let own: i64 = 0
    let end: i64 = 0
    let allocs: i64 = 0
    let funcs: i64 = 0
    let imports: i64 = 0
    // own: the first function behind those of the program
    mut own = g_wh_imps * 2 + g_wf_lives
    mut n = g_wh_imps + g_wf_lives + g_wx_n
    if mainf > 0 { mut n = n + 1 }
    // functions: their types (which fills the list of types)
    mut r = wbu(g_w_sec, n)
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            mut r = wbu(g_w_sec, wt_arity(host_slots(__mem_load(g_wh_par + i * 8), __mem_load(g_wh_np + i * 8))))
        }
        mut i = i + 1
    }
    mut i = 1
    while i <= g_wf_n {
        if __mem_load(g_wf_live + i * 8) == 1 {
            mut n = __mem_load(g_fn_params + i * 8)
            if __mem_load(g_fn_coro + i * 8) == 1 { mut n = 0 }
            mut r = wbu(g_w_sec, wt_arity(n))
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_wx_n {
        mut r = wbu(g_w_sec, wt_host(__mem_load(g_wx_par + i * 8), __mem_load(g_wx_np + i * 8), __mem_load(g_wx_res + i * 8)))
        mut i = i + 1
    }
    // main is (i32, i32) -> i32: types 5 in three places of g_wh_types
    if mainf > 0 {
        __byte_store(g_wh_types, g_wh_types_n, 5)
        __byte_store(g_wh_types, g_wh_types_n + 1, 5)
        mut r = wbu(g_w_sec, wt_host(g_wh_types_n, 2, 5))
    }
    mut funcs = g_w_sec
    mut g_w_sec = wb_new()
    // imports
    mut r = wbu(g_w_sec, g_wh_imps)
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            if i < g_wh_own {
                mut r = ws_lit("alang")
            } else {
                mut r = ws_lit("host")
            }
            mut r = wb_name(g_w_sec, __mem_load(g_wh_name + i * 8), __mem_load(g_wh_len + i * 8))
            mut r = wb8(g_w_sec, 0)
            mut r = wbu(g_w_sec, wt_host(__mem_load(g_wh_par + i * 8), __mem_load(g_wh_np + i * 8), __mem_load(g_wh_res + i * 8)))
        }
        mut i = i + 1
    }
    mut imports = g_w_sec
    mut g_w_sec = wb_new()
    // the header: \0asm, version 1
    mut r = wb_copy(g_w_mod, "xasm", 4)
    __byte_store(__mem_load(g_w_mod), 0, 0)
    mut r = wb8(g_w_mod, 1)
    mut r = wb8(g_w_mod, 0)
    mut r = wb8(g_w_mod, 0)
    mut r = wb8(g_w_mod, 0)
    // 1 types, 2 imports, 3 functions
    mut r = wbu(g_w_sec, g_wt_n)
    mut r = wb_copy(g_w_sec, __mem_load(g_w_types), __mem_load(g_w_types + 8))
    mut r = wa_section(1)
    if g_wh_imps > 0 {
        mut g_w_sec = imports
        mut r = wa_section(2)
    }
    mut g_w_sec = funcs
    mut r = wa_section(3)
    // 4 the table of the function values; entry 0 stays empty
    mut r = wb8(g_w_sec, 1)
    mut r = wb8(g_w_sec, 0x70)
    mut r = wb8(g_w_sec, 0)
    mut r = wbu(g_w_sec, g_wf_tabs + 1)
    mut r = wa_section(4)
    // 5 the memory: the data, then whole pages
    mut end = g_w_astr + g_strs_pos
    mut r = wb8(g_w_sec, 1)
    mut r = wb8(g_w_sec, 0)
    mut r = wbu(g_w_sec, (end + 65535) / 65536)
    mut r = wa_section(5)
    // 6 globals: the stack pointer, the running coroutine, the second
    // result, then those of the program, then the words 3 to 8 of the
    // results of retn (w_ret_global)
    mut r = wbu(g_w_sec, 9 + g_glob_n)
    mut r = wb8(g_w_sec, 0x7F)
    mut r = wb8(g_w_sec, 1)
    mut r = wb8(g_w_sec, 0x41)
    mut r = wbs(g_w_sec, g_w_astr)
    mut r = wb8(g_w_sec, 0x0B)
    mut i = 0
    while i < 8 + g_glob_n {
        mut n = 0
        if i >= 2 {
            if i < 2 + g_glob_n { mut n = __mem_load(g_glob_val + (i - 2) * 8) }
        }
        mut r = wb8(g_w_sec, 0x7E)
        mut r = wb8(g_w_sec, 1)
        mut r = wb8(g_w_sec, 0x42)
        mut r = wbs(g_w_sec, n)
        mut r = wb8(g_w_sec, 0x0B)
        mut i = i + 1
    }
    mut r = wa_section(6)
    // 7 exports
    mut allocs = 0
    if __mem_load(g_wf_live + wa_rtl(31) * 8) == 1 {
        if __mem_load(g_wf_live + wa_rtl(37) * 8) == 1 { mut allocs = 2 }
    }
    mut n = 1 + allocs + g_wx_n
    if mainf > 0 { mut n = n + 1 }
    mut r = wbu(g_w_sec, n)
    mut r = ws_lit("memory")
    mut r = ws_export(2, 0)
    if allocs == 2 {
        mut r = ws_lit("alang.alloc")
        mut r = ws_export(0, wa_index(wa_rtl(31)))
        mut r = ws_lit("alang.release")
        mut r = ws_export(0, wa_index(wa_rtl(37)))
    }
    mut i = 0
    while i < g_wx_n {
        mut idx = __mem_load(g_wx_sym + i * 8)
        mut n = wa_sym_is(idx, "memory")
        if mainf > 0 { mut n = n + wa_sym_is(idx, "main") }
        if n > 0 {
            mut r = fail_file("an exported function cannot be called memory or main")
        }
        mut r = ws_sym(idx)
        mut r = ws_export(0, own + i)
        mut i = i + 1
    }
    if mainf > 0 {
        mut r = ws_lit("main")
        mut r = ws_export(0, own + g_wx_n)
    }
    mut r = wa_section(7)
    // 9 the function values 1, 2, ...
    if g_wf_tabs > 0 {
        mut r = wb8(g_w_sec, 1)
        mut r = wb8(g_w_sec, 0)
        mut r = wb8(g_w_sec, 0x41)
        mut r = wb8(g_w_sec, 1)
        mut r = wb8(g_w_sec, 0x0B)
        mut r = wbu(g_w_sec, g_wf_tabs)
        mut i = 1
        while i <= g_wf_n {
            if __mem_load(g_wf_tab + i * 8) > 0 {
                mut r = wbu(g_w_sec, wa_index(i))
            }
            mut i = i + 1
        }
        mut r = wa_section(9)
    }
    // 10 the code, in the order of the types in section 3
    mut n = g_wh_imps + g_wf_lives + g_wx_n
    if mainf > 0 { mut n = n + 1 }
    mut r = wbu(g_w_sec, n)
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 { mut r = wa_shim(i) }
        mut i = i + 1
    }
    mut i = 1
    while i <= g_wf_n {
        if __mem_load(g_wf_live + i * 8) == 1 {
            mut r = wb_copy(g_w_sec, __mem_load(g_w_code) + __mem_load(g_wf_off + i * 8), __mem_load(g_wf_len + i * 8))
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_wx_n {
        mut r = wa_export(i)
        mut i = i + 1
    }
    if mainf > 0 { mut r = wa_main(mainf) }
    mut r = wa_section(10)
    // 11 the data: for the coroutines the number of function values and
    // the frame sizes, then the strings
    mut n = 0
    if g_w_atab > 0 { mut n = n + 2 }
    if g_strs_pos > 0 { mut n = n + 1 }
    if n > 0 {
        mut r = wbu(g_w_sec, n)
        if g_w_atab > 0 {
            mut r = ws_data(4096 + 256, 8)
            mut r = ws64(g_wf_tabs)
            mut r = ws_data(g_w_atab, (g_wf_tabs + 1) * 8)
            mut r = ws64(0)
            mut i = 1
            while i <= g_wf_n {
                if __mem_load(g_wf_tab + i * 8) > 0 {
                    mut n = 0
                    if __mem_load(g_fn_coro + i * 8) == 1 {
                        mut n = coro_frame_size(__mem_load(g_fn_slots + i * 8))
                    }
                    mut r = ws64(n)
                }
                mut i = i + 1
            }
        }
        if g_strs_pos > 0 {
            mut r = ws_data(g_w_astr, g_strs_pos)
            mut r = wb_copy(g_w_sec, g_strs, g_strs_pos)
        }
        mut r = wa_section(11)
    }
    mut r = wa_decls()
    if g_w_strip == 0 { mut r = wa_names() }
    if g_errors == 0 {
        mut r = write_file(path, __mem_load(g_w_mod), __mem_load(g_w_mod + 8))
    } else {
        mut r = 1
    }
}

// The memory for all this, before phase 0.
fn wa_init() (r: i64)
{
    mut g_wi_cap = 4096
    mut g_wi_op = alloc(g_wi_cap * 8)
    mut g_wi_a = alloc(g_wi_cap * 8)
    mut g_wi_b = alloc(g_wi_cap * 8)
    mut g_wi_line = alloc(g_wi_cap * 8)
    mut g_wi_stack = alloc(1024)
    mut g_wp_cap = 1
    mut g_we_cap = 4096
    mut g_we_to = alloc(g_we_cap * 8)
    mut g_we_next = alloc(g_we_cap * 8)
    mut g_w_body = wb_new()
    mut g_w_code = wb_new()
    mut g_w_types = wb_new()
    mut g_w_mod = wb_new()
    mut g_w_sec = wb_new()
    mut g_w_tmp = wb_new()
    mut g_wt_off = alloc(131072)
    mut g_wt_len = alloc(131072)
    mut g_wt_ar = alloc(4096)
    mut g_w_dry = 0
    mut r = wa_host_init()
    // the runtime comes whole; what the program does not use is left out
    // of the module
    mut g_rtl_need = 2
    mut g_rtl_heap = 1
    mut g_rtl_mem = 1
    mut g_rtl_par = 1
    mut g_rtl_sch = 1
    mut g_rtl_bnd = 1
    mut g_rtl_num = 1
    mut g_rtl_web = 1
    mut r = 0
}

// Phase 2 for a module, twice, and the module.  Returns 0, or 1 after an
// error.
fn wa_assemble(path: i64) (r: i64)
{
    let idx: i64 = 0
    let mainf: i64 = 0
    let i: i64 = 0
    mut mainf = 0
    mut idx = main_symbol()
    if idx >= 0 {
        mut mainf = __mem_load(g_sym_aux + idx * 8)
        if __mem_load(g_fn_params + mainf * 8) > 2 {
            mut r = fail_file("main takes at most 2 parameters (argc and argv)")
        }
        if __mem_load(g_fn_coro + mainf * 8) == 1 {
            mut r = fail_file("main cannot be a coroutine")
        }
    } else {
        if g_wx_n == 0 {
            mut r = fail_file("no function named main and no exported function")
        }
    }
    mut g_wf_n = g_scope_next
    mut g_wf_sym = alloc((g_wf_n + 2) * 8)
    mut g_wf_off = alloc((g_wf_n + 2) * 8)
    mut g_wf_len = alloc((g_wf_n + 2) * 8)
    mut g_wf_live = alloc((g_wf_n + 2) * 8)
    mut g_wf_num = alloc((g_wf_n + 2) * 8)
    mut g_wf_tab = alloc((g_wf_n + 2) * 8)
    mut g_we_head = alloc((g_wf_n + 2) * 8)
    mut i = 0
    while i < g_sym_count {
        if __mem_load(g_sym_kind + i * 8) == 2 {
            __mem_store(g_wf_sym + __mem_load(g_sym_aux + i * 8) * 8, i)
        }
        mut i = i + 1
    }
    mut g_strs = alloc(g_strs_pos + 16)
    mut g_phase = 2
    mut g_emit = 1
    if g_errors == 0 {
        mut g_w_dry = 1
        mut g_strs_pos = 0
        mut r = run_pass()
        mut g_w_dry = 0
    }
    if g_errors == 0 {
        mut r = wa_plan(mainf)
        mut g_strs_pos = 0
        mut r = run_pass()
    }
    if g_errors == 0 {
        mut r = wa_module(path, mainf)
    } else {
        mut r = 1
    }
}

// === The runtime written in alang ===

// The number of arguments of builtin bid when the runtime written in
// alang implements it in machine code, and -1 for every other builtin.
fn rtl_arity(bid: i64) (r: i64)
{
    mut r = 0 - 1
    if bid == BI_FPRINT { mut r = 1 }
    if bid == BI_MAKE_F64 { mut r = 3 }
    if bid == BI_CORO_RESUME { mut r = 1 }
    if bid == BI_CORO_DONE { mut r = 1 }
    if bid == BI_CHAN_CREATE { mut r = 1 }
    if bid == BI_CHAN_SEND { mut r = 2 }
    if bid == BI_CHAN_RECV { mut r = 1 }
    if bid == BI_SCHED_CREATE { mut r = 0 }
    if bid == BI_SCHED_SPAWN { mut r = 2 }
    if bid == BI_SCHED_RUN { mut r = 1 }
    if bid == BI_STR_FMT_INT { mut r = 1 }
    if bid == BI_STR_CAT { mut r = 2 }
    if bid == BI_STR_CMP { mut r = 2 }
    if bid == BI_STR_LEN { mut r = 1 }
    if bid == BI_STR_AT { mut r = 2 }
    if bid == BI_ALLOC { mut r = 1 }
    if bid == BI_CORO_PORT { mut r = 1 }
    if bid == BI_RELEASE { mut r = 2 }
    if bid == BI_REGION_CREATE { mut r = 1 }
    if bid == BI_REGION_ALLOC { mut r = 2 }
    if bid == BI_REGION_RESET { mut r = 1 }
    if bid == BI_REGION_DESTROY { mut r = 1 }
    if bid == BI_SLAB_CREATE { mut r = 3 }
    if bid == BI_SLAB_ALLOC { mut r = 1 }
    if bid == BI_SLAB_FREE { mut r = 2 }
    if bid == BI_SLAB_DESTROY { mut r = 1 }
    if bid == BI_CHAN_LEN { mut r = 1 }
    if bid == BI_THREAD_SPAWN { mut r = 2 }
    if bid == BI_PAR_FOR { mut r = 3 }
    if bid == BI_PAR_WORKERS { mut r = 0 }
    if bid == BI_PAR_SET_WORKERS { mut r = 1 }
    if bid == BI_CHAN_CLOSE { mut r = 1 }
    if bid == BI_CHAN_CAN_RECV { mut r = 1 }
    if bid == BI_CHAN_WAIT_RECV { mut r = 1 }
    if bid == BI_ALLOC_RECORD { mut r = 1 }
    if bid == BI_SCHED_SET_WORKERS { mut r = 2 }
    if bid == BI_BOUNDS_FAIL { mut r = 4 }
    if bid == BI_IO_WAIT { mut r = 2 }
    if bid == BI_CHAN_TAKE { mut r = 1 }
    if bid == BI_U2F { mut r = 1 }
    if bid == BI_F2U { mut r = 1 }
    if bid == BI_PRINT_NUM { mut r = 2 }
    if bid == BI_STR_FMT_U64 { mut r = 1 }
    if bid == BI_STR_FMT_F64 { mut r = 1 }
    if bid == BI_STR_FMT_F32 { mut r = 1 }
    if bid == BI_HEAP_ALLOC { mut r = 1 }
    if bid == BI_HEAP_FREE { mut r = 2 }
    if bid == BI_CHAN_SEND_N { mut r = 3 }
    if bid == BI_CHAN_RECV_N { mut r = 3 }
    if bid == BI_ARENA_NEW { mut r = 0 }
    if bid == BI_ARENA_TAKE { mut r = 2 }
    if bid == BI_ARENA_FREE { mut r = 1 }
    if bid == BI_ARENA_STR { mut r = 2 }
    if bid == BI_CHAN_FREE { mut r = 1 }
    if bid == BI_TIME_NS { mut r = 0 }
    if bid == BI_RANDOM { mut r = 2 }
    if bid == BI_MEM_PEAK { mut r = 0 }
}

// One piece of the runtime text: lines with "|" between them, which
// stands for the line end (a string literal of alang cannot hold one).
// The first run over rt_text measures the text (g_rtl_copy 0), the second
// writes it behind the input.
fn rt(text: string) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    mut i = 0
    mut c = __byte_load(text, 0)
    while c != 0 {
        if c == '|' {
            mut c = '\n'
        }
        if g_rtl_copy == 1 {
            __byte_store(g_src, g_rtl_end, c)
        }
        mut g_rtl_end = g_rtl_end + 1
        mut i = i + 1
        mut c = __byte_load(text, i)
    }
    if g_rtl_copy == 1 {
        __byte_store(g_src, g_rtl_end, 10)
    }
    mut g_rtl_end = g_rtl_end + 1
    mut r = 0
}

// >>> runtime text (written by selfhost/dfvm_rt_embed.sh from dfvm_rt.al; do not edit)
fn rt_text() (r: i64)
{
    if g_rtl_need >= 1 { mut r = rt(".func @rt.make_f64|param ip: i64|param fv: i64|param fd: i64|ret r: i64|local div: i64|push_i64 0|pop_local div|local n: i64|push_i64 0|pop_local n|push_i64 1|pop_local div|push_local fd|pop_local n|L1:|push_local n|push_i64 0|i64.gt|br_ifz L2|push_local div|push_i64 10|i64.mul|pop_local div|push_local n|push_i64 1|i64.sub|pop_local n|br L1|L2:|local v: i64|push_local ip|call_builtin i2f 1|pop_local v|push_local fv|push_i64 0|i64.gt|br_ifz L3|push_local v|push_local fv|call_builtin i2f 1|push_local div|call_builtin i2f 1|call_builtin fdiv 2|call_builtin fadd 2|pop_local v|L3:|push_local v|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.fprint|param x: i64|ret r: i64|push_local x|call_builtin f2i 1|call_builtin println_i64 1|pop|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.str_len|param s: i64|ret r: i64|push_i64 0|pop_local r|push_local s|push_i64 0|i64.ne|br_ifz L4|L5:|push_local s|push_local r|i64.add|i64.load8_u|push_i64 0|i64.ne|br_ifz L6|push_local r|push_i64 1|i64.add|pop_local r|br L5|L6:|L4:|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.str_at|param s: i64|param i: i64|ret r: i64|push_local s|push_local i|i64.add|i64.load8_u|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.str_cmp|param a: i64|param b: i64|ret r: i64|local i: i64|push_i64 0|pop_local i|local ca: i64|push_i64 0|pop_local ca|local cb: i64|push_i64 0|pop_local cb|local done: i64|push_i64 0|pop_local done|push_i64 0|pop_local r|push_i64 0|pop_local i|push_i64 0|pop_local done|L7:|push_local done|push_i64 0|i64.eq|br_ifz L8|push_local a|push_local i|i64.add|i64.load8_u|pop_local ca|push_local b|push_local i|i64.add|i64.load8_u|pop_local cb|push_local ca|push_local cb|i64.lt|br_ifz L9|push_i64 0|push_i64 1|i64.sub|pop_local r|push_i64 1|pop_local done|L9:|push_local ca|push_local cb|i64.gt|br_ifz L10|push_i64 1|pop_local r|push_i64 1|pop_local done|L10:|push_local ca|push_i64 0|i64.eq|br_ifz L11|push_i64 1|pop_local done|L11:|push_local i|push_i64 1|i64.add|pop_local i|br L7|L8:|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.str_cat|param a: i64|param b: i64|ret r: i64|local la: i64|push_i64 0|pop_local la|local lb: i64|push_i64 0|pop_local lb|local i: i64|push_i64 0|pop_local i|local p: i64|push_i64 0|pop_local p|push_local a|call @rt.str_len 1|pop_local la|push_local b|call @rt.str_len 1|pop_local lb|push_local la|push_local lb|i64.add|push_i64 1|i64.add|call @rt.heap_alloc 1|pop_local p|push_i64 0|pop_local i|L12:|push_local i|push_local la|i64.lt|br_ifz L13|push_local p|push_local i|i64.add|push_local a|push_local i|i64.add|i64.load8_u|i64.store8|push_local i|push_i64 1|i64.add|pop_local i|br L12|L13:|push_i64 0|pop_local i|L14:|push_local i|push_local lb|i64.lt|br_ifz L15|push_local p|push_local la|push_local i|i64.add|i64.add|push_local b|push_local i|i64.add|i64.load8_u|i64.store8|push_local i|push_i64 1|i64.add|pop_local i|br L14|L15:|push_local p|push_local la|push_local lb|i64.add|i64.add|push_i64 0|i64.store8|push_local p|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.str_fmt_int|param v: i64|ret r: i64|local buf: i64|push_i64 0|pop_local buf|local pos: i64|push_i64 0|pop_local pos|local n: i64|push_i64 0|pop_local n|local p: i64|push_i64 0|pop_local p|local i: i64|push_i64 0|pop_local i|push_i64 32|call_builtin alloca 1|pop_local buf|push_i64 30|pop_local pos|push_local v|pop_local n|push_local n|push_i64 0|i64.gt|br_ifz L16|push_i64 0|push_local n|i64.sub|pop_local n|L16:|push_local n|push_i64 0|i64.eq|br_ifz L17|push_local buf|push_local pos|i64.add|push_i64 48|i64.store8|push_local pos|push_i64 1|i64.sub|pop_local pos|L17:|L18:|push_local n|push_i64 0|i64.ne|br_ifz L19|push_local buf|push_local pos|i64.add|push_i64 48|push_local n|push_i64 10|i64.rem|i64.sub|i64.store8|push_local pos|push_i64 1|i64.sub|pop_local pos|push_local n|push_i64 10|i64.div|pop_local n|br L18|L19:|push_local v|push_i64 0|i64.lt|br_ifz L20|push_local buf|push_local pos|i64.add|push_i64 45|i64.store8|push_local pos|push_i64 1|i64.sub|pop_local pos|L20:|push_i64 30|push_local pos|i64.sub|pop_local n|push_local n|push_i64 1|i64.add|call @rt.heap_alloc 1|pop_local p|L21:|push_local i|push_local n|i64.lt|br_ifz L22|push_local p|push_local i|i64.add|push_local buf|push_local pos|push_i64 1|i64.add|push_local i|i64.add|i64.add|i64.load8_u|i64.store8|push_local i|push_i64 1|i64.add|pop_local i|br L21|L22:|push_local p|push_local n|i64.add|push_i64 0|i64.store8|push_local p|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_create|param cap: i64|ret r: i64|local c: i64|push_i64 0|pop_local c|push_i64 80|push_local cap|push_i64 8|i64.mul|i64.add|call_builtin alloc 1|pop_local c|push_local c|push_local cap|i64.store|push_local c|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_spin|param a: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local res: i64|push_i64 0|pop_local res|L23:|push_local a|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L24|push_i64 0|pop_local n|L25:|push_local a|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L26|push_local n|push_i64 1|i64.add|pop_local n|push_local n|push_i64 100|i64.gt|br_ifz L27|call_builtin thread_yield 0|pop_local res|push_i64 0|pop_local n|L27:|br L25|L26:|br L23|L24:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_lock|param c: i64|ret r: i64|push_local c|push_i64 32|i64.add|call @rt.chan_spin 1|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_unlock|param c: i64|ret r: i64|push_local c|push_i64 32|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_wake|param c: i64|ret r: i64|local res: i64|push_i64 0|pop_local res|push_local c|push_i64 56|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L28|push_local c|push_i64 48|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local c|push_i64 48|i64.add|push_i64 2147483647|call_builtin thread_wake 2|pop_local res|L28:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_put|param l: i64|param co: i64|ret r: i64|push_local co|push_i64 56|i64.add|push_i64 0|i64.store|push_local l|push_i64 8|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L29|push_local l|push_local co|i64.store|br L30|L29:|push_local l|push_i64 8|i64.add|i64.load|push_i64 56|i64.add|push_local co|i64.store|L30:|push_local l|push_i64 8|i64.add|push_local co|i64.store|push_local l|push_i64 16|i64.add|push_local l|push_i64 16|i64.add|i64.load|push_i64 1|i64.add|call_builtin atomic_store 2|pop|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_first|param l: i64|ret r: i64|local co: i64|push_i64 0|pop_local co|local nx: i64|push_i64 0|pop_local nx|push_local l|i64.load|pop_local co|push_local co|push_i64 0|i64.ne|br_ifz L31|push_local co|push_i64 56|i64.add|i64.load|pop_local nx|push_local l|push_local nx|i64.store|push_local nx|push_i64 0|i64.eq|br_ifz L32|push_local l|push_i64 8|i64.add|push_i64 0|i64.store|L32:|push_local l|push_i64 16|i64.add|push_local l|push_i64 16|i64.add|i64.load|push_i64 1|i64.sub|call_builtin atomic_store 2|pop|L31:|push_local co|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_ready|param co: i64|ret r: i64|local q: i64|push_i64 0|pop_local q|local res: i64|push_i64 0|pop_local res|local me: i64|push_i64 0|pop_local me|local w: i64|push_i64 0|pop_local w|push_local co|push_i64 48|i64.add|i64.load|pop_local q|push_i64 0|pop_local w|call_builtin coro_self 0|pop_local me|push_local me|push_i64 0|i64.ne|br_ifz L33|push_local me|push_i64 48|i64.add|i64.load|push_local q|i64.eq|br_ifz L34|push_local me|push_i64 56|i64.add|i64.load|push_local q|i64.sub|pop_local w|push_local w|push_i64 4096|i64.lt|br_ifz L35|push_i64 0|pop_local w|L35:|push_local w|push_i64 12288|i64.ge|br_ifz L36|push_i64 0|pop_local w|L36:|L34:|L33:|push_local w|push_i64 0|i64.ne|br_ifz L37|push_local w|push_local q|i64.add|pop_local w|push_local w|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L38|push_local w|call @rt.chan_spin 1|pop_local res|L38:|push_local w|push_i64 8|i64.add|push_local co|call @rt.chan_put 2|pop_local res|push_local w|push_i64 0|call_builtin atomic_store 2|pop|br L39|L37:|push_local q|push_i64 16|i64.add|call @rt.chan_spin 1|pop_local res|push_local q|push_i64 24|i64.add|push_local co|call @rt.chan_put 2|pop_local res|push_local q|push_i64 16|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local q|push_i64 2208|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L40|push_local q|call @rt.io_kick 1|pop_local res|br L41|L40:|push_local q|push_i64 48|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L42|push_local q|push_i64 56|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 56|i64.add|push_i64 1|call_builtin thread_wake 2|pop_local res|L42:|L41:|L39:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_ready_all|param co: i64|ret r: i64|local p: i64|push_i64 0|pop_local p|local nx: i64|push_i64 0|pop_local nx|local res: i64|push_i64 0|pop_local res|push_local co|pop_local p|L43:|push_local p|push_i64 0|i64.ne|br_ifz L44|push_local p|push_i64 56|i64.add|i64.load|pop_local nx|push_local p|call @rt.chan_ready 1|pop_local res|push_local nx|pop_local p|br L43|L44:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_worker|param co: i64|ret r: i64|local w: i64|push_i64 0|pop_local w|push_i64 0|pop_local r|push_local co|push_i64 0|i64.ne|br_ifz L45|push_local co|push_i64 56|i64.add|i64.load|push_local co|push_i64 48|i64.add|i64.load|i64.sub|pop_local w|push_local w|push_i64 4096|i64.ge|br_ifz L46|push_local w|push_i64 12288|i64.lt|br_ifz L47|push_local co|push_i64 56|i64.add|i64.load|push_i64 32|i64.add|pop_local r|L47:|L46:|L45:|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_send|param c: i64|param v: i64|ret r: i64|local cap: i64|push_i64 0|pop_local cap|local head: i64|push_i64 0|pop_local head|local done: i64|push_i64 0|pop_local done|local res: i64|push_i64 0|pop_local res|local wl: i64|push_i64 0|pop_local wl|local co: i64|push_i64 0|pop_local co|local w: i64|push_i64 0|pop_local w|push_i64 0|pop_local done|push_i64 0|pop_local wl|call_builtin coro_self 0|pop_local co|push_local co|push_i64 0|i64.ne|br_ifz L48|push_local co|push_i64 56|i64.add|i64.load|push_local co|push_i64 48|i64.add|i64.load|i64.sub|pop_local w|push_local w|push_i64 4096|i64.ge|br_ifz L49|push_local w|push_i64 12288|i64.lt|br_ifz L50|push_local co|push_i64 56|i64.add|i64.load|pop_local w|push_local w|push_i64 32|i64.add|push_local w|push_i64 32|i64.add|i64.load|push_i64 1|i64.add|i64.store|L50:|L49:|L48:|push_local c|push_i64 32|i64.add|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L51|push_local c|push_i64 32|i64.add|call @rt.chan_spin 1|pop_local res|L51:|push_local c|push_i64 40|i64.add|i64.load|push_i64 0|i64.ne|br_ifz L52|push_i64 0|push_i64 1|i64.sub|pop_local done|br L53|L52:|push_local c|i64.load|pop_local cap|push_local c|push_i64 24|i64.add|i64.load|push_local cap|i64.lt|br_ifz L54|push_local c|push_i64 8|i64.add|i64.load|pop_local head|push_local c|push_i64 80|i64.add|push_local head|push_i64 8|i64.mul|i64.add|push_local v|i64.store|push_local head|push_i64 1|i64.add|pop_local head|push_local head|push_local cap|i64.ge|br_ifz L55|push_i64 0|pop_local head|L55:|push_local c|push_i64 8|i64.add|push_local head|i64.store|push_local c|push_i64 24|i64.add|push_local c|push_i64 24|i64.add|i64.load|push_i64 1|i64.add|i64.store|push_i64 1|pop_local done|push_local c|push_i64 64|i64.add|i64.load|pop_local wl|push_local c|push_i64 64|i64.add|push_i64 0|i64.store|L54:|L53:|push_local c|push_i64 32|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local done|push_i64 1|i64.eq|br_ifz L56|push_local c|push_i64 56|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L57|push_local c|call @rt.chan_wake 1|pop_local res|L57:|push_local wl|push_i64 0|i64.ne|br_ifz L58|push_local wl|call @rt.chan_ready_all 1|pop_local res|L58:|L56:|push_local done|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_send_n|param c: i64|param p: i64|param n: i64|ret r: i64|local cap: i64|push_i64 0|pop_local cap|local head: i64|push_i64 0|pop_local head|local done: i64|push_i64 0|pop_local done|local res: i64|push_i64 0|pop_local res|local wl: i64|push_i64 0|pop_local wl|local w: i64|push_i64 0|pop_local w|local k: i64|push_i64 0|pop_local k|local i: i64|push_i64 0|pop_local i|push_i64 0|pop_local done|push_i64 0|pop_local wl|call_builtin coro_self 0|call @rt.chan_worker 1|pop_local w|push_local w|push_i64 0|i64.ne|br_ifz L59|push_local w|push_local w|i64.load|push_i64 1|i64.add|i64.store|L59:|push_local c|push_i64 32|i64.add|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L60|push_local c|push_i64 32|i64.add|call @rt.chan_spin 1|pop_local res|L60:|push_local c|push_i64 40|i64.add|i64.load|push_i64 0|i64.ne|br_ifz L61|push_i64 0|push_i64 1|i64.sub|pop_local done|br L62|L61:|push_local c|i64.load|pop_local cap|push_local cap|push_local c|push_i64 24|i64.add|i64.load|i64.sub|pop_local k|push_local k|push_local n|i64.gt|br_ifz L63|push_local n|pop_local k|L63:|push_local k|push_i64 0|i64.gt|br_ifz L64|push_local c|push_i64 8|i64.add|i64.load|pop_local head|push_i64 0|pop_local i|L65:|push_local i|push_local k|i64.lt|br_ifz L66|push_local c|push_i64 80|i64.add|push_local head|push_i64 8|i64.mul|i64.add|push_local p|push_local i|push_i64 8|i64.mul|i64.add|i64.load|i64.store|push_local head|push_i64 1|i64.add|pop_local head|push_local head|push_local cap|i64.ge|br_ifz L67|push_i64 0|pop_local head|L67:|push_local i|push_i64 1|i64.add|pop_local i|br L65|L66:|push_local c|push_i64 8|i64.add|push_local head|i64.store|push_local c|push_i64 24|i64.add|push_local c|push_i64 24|i64.add|i64.load|push_local k|i64.add|i64.store|push_local k|pop_local done|push_local c|push_i64 64|i64.add|i64.load|pop_local wl|push_local c|push_i64 64|i64.add|push_i64 0|i64.store|L64:|L62:|push_local c|push_i64 32|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local done|push_i64 0|i64.gt|br_ifz L68|push_local c|push_i64 56|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L69|push_local c|call @rt.chan_wake 1|pop_local res|L69:|push_local wl|push_i64 0|i64.ne|br_ifz L70|push_local wl|call @rt.chan_ready_all 1|pop_local res|L70:|L68:|push_local done|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_recv|param c: i64|ret r: i64|local tail: i64|push_i64 0|pop_local tail|local v: i64|push_i64 0|pop_local v|local res: i64|push_i64 0|pop_local res|local wl: i64|push_i64 0|pop_local wl|local co: i64|push_i64 0|pop_local co|local w: i64|push_i64 0|pop_local w|push_i64 0|pop_local v|push_i64 0|pop_local wl|call_builtin coro_self 0|pop_local co|push_local co|push_i64 0|i64.ne|br_ifz L71|push_local co|push_i64 56|i64.add|i64.load|push_local co|push_i64 48|i64.add|i64.load|i64.sub|pop_local w|push_local w|push_i64 4096|i64.ge|br_ifz L72|push_local w|push_i64 12288|i64.lt|br_ifz L73|push_local co|push_i64 56|i64.add|i64.load|pop_local w|push_local w|push_i64 32|i64.add|push_local w|push_i64 32|i64.add|i64.load|push_i64 1|i64.add|i64.store|L73:|L72:|L71:|push_local c|push_i64 32|i64.add|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L74|push_local c|push_i64 32|i64.add|call @rt.chan_spin 1|pop_local res|L74:|push_local c|push_i64 24|i64.add|i64.load|push_i64 0|i64.ne|br_ifz L75|push_local c|push_i64 16|i64.add|i64.load|pop_local tail|push_local c|push_i64 80|i64.add|push_local tail|push_i64 8|i64.mul|i64.add|i64.load|pop_local v|push_local tail|push_i64 1|i64.add|pop_local tail|push_local tail|push_local c|i64.load|i64.ge|br_ifz L76|push_i64 0|pop_local tail|L76:|push_local c|push_i64 16|i64.add|push_local tail|i64.store|push_local c|push_i64 24|i64.add|push_local c|push_i64 24|i64.add|i64.load|push_i64 1|i64.sub|i64.store|push_local c|push_i64 72|i64.add|i64.load|pop_local wl|push_local c|push_i64 72|i64.add|push_i64 0|i64.store|L75:|push_local c|push_i64 32|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local wl|push_i64 0|i64.ne|br_ifz L77|push_local wl|call @rt.chan_ready_all 1|pop_local res|L77:|push_local v|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_recv_n|param c: i64|param p: i64|param n: i64|ret r: i64|local tail: i64|push_i64 0|pop_local tail|local cap: i64|push_i64 0|pop_local cap|local res: i64|push_i64 0|pop_local res|local wl: i64|push_i64 0|pop_local wl|local w: i64|push_i64 0|pop_local w|local k: i64|push_i64 0|pop_local k|local i: i64|push_i64 0|pop_local i|push_i64 0|pop_local wl|call_builtin coro_self 0|call @rt.chan_worker 1|pop_local w|push_local w|push_i64 0|i64.ne|br_ifz L78|push_local w|push_local w|i64.load|push_i64 1|i64.add|i64.store|L78:|push_local c|push_i64 32|i64.add|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L79|push_local c|push_i64 32|i64.add|call @rt.chan_spin 1|pop_local res|L79:|push_local c|push_i64 24|i64.add|i64.load|pop_local k|push_local k|push_local n|i64.gt|br_ifz L80|push_local n|pop_local k|L80:|push_local k|push_i64 0|i64.gt|br_ifz L81|push_local c|i64.load|pop_local cap|push_local c|push_i64 16|i64.add|i64.load|pop_local tail|push_i64 0|pop_local i|L82:|push_local i|push_local k|i64.lt|br_ifz L83|push_local p|push_local i|push_i64 8|i64.mul|i64.add|push_local c|push_i64 80|i64.add|push_local tail|push_i64 8|i64.mul|i64.add|i64.load|i64.store|push_local tail|push_i64 1|i64.add|pop_local tail|push_local tail|push_local cap|i64.ge|br_ifz L84|push_i64 0|pop_local tail|L84:|push_local i|push_i64 1|i64.add|pop_local i|br L82|L83:|push_local c|push_i64 16|i64.add|push_local tail|i64.store|push_local c|push_i64 24|i64.add|push_local c|push_i64 24|i64.add|i64.load|push_local k|i64.sub|i64.store|push_local c|push_i64 72|i64.add|i64.load|pop_local wl|push_local c|push_i64 72|i64.add|push_i64 0|i64.store|br L85|L81:|push_i64 0|pop_local k|L85:|push_local c|push_i64 32|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local wl|push_i64 0|i64.ne|br_ifz L86|push_local wl|call @rt.chan_ready_all 1|pop_local res|L86:|push_local k|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_take|param c: i64|ret r: i64|local tail: i64|push_i64 0|pop_local tail|local res: i64|push_i64 0|pop_local res|local wl: i64|push_i64 0|pop_local wl|local co: i64|push_i64 0|pop_local co|local w: i64|push_i64 0|pop_local w|push_i64 0|pop_local r|push_i64 0|pop_local wl|call_builtin coro_self 0|pop_local co|push_local co|push_i64 0|i64.ne|br_ifz L87|push_local co|push_i64 56|i64.add|i64.load|push_local co|push_i64 48|i64.add|i64.load|i64.sub|pop_local w|push_local w|push_i64 4096|i64.ge|br_ifz L88|push_local w|push_i64 12288|i64.lt|br_ifz L89|push_local co|push_i64 56|i64.add|i64.load|pop_local w|push_local w|push_i64 32|i64.add|push_local w|push_i64 32|i64.add|i64.load|push_i64 1|i64.add|i64.store|L89:|L88:|push_local c|push_i64 24|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L90|push_local c|push_i64 32|i64.add|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L91|push_local c|push_i64 32|i64.add|call @rt.chan_spin 1|pop_local res|L91:|push_local c|push_i64 24|i64.add|i64.load|push_i64 0|i64.ne|br_ifz L92|push_local c|push_i64 16|i64.add|i64.load|pop_local tail|push_local co|push_i64 40|i64.add|push_local c|push_i64 80|i64.add|push_local tail|push_i64 8|i64.mul|i64.add|i64.load|i64.store|push_local tail|push_i64 1|i64.add|pop_local tail|push_local tail|push_local c|i64.load|i64.ge|br_ifz L93|push_i64 0|pop_local tail|L93:|push_local c|push_i64 16|i64.add|push_local tail|i64.store|push_local c|push_i64 24|i64.add|push_local c|push_i64 24|i64.add|i64.load|push_i64 1|i64.sub|i64.store|push_local c|push_i64 72|i64.add|i64.load|pop_local wl|push_local c|push_i64 72|i64.add|push_i64 0|i64.store|push_i64 1|pop_local r|L92:|push_local c|push_i64 32|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local wl|push_i64 0|i64.ne|br_ifz L94|push_local wl|call @rt.chan_ready_all 1|pop_local res|L94:|L90:|L87:|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_len|param c: i64|ret r: i64|push_local c|push_i64 24|i64.add|call_builtin atomic_load 1|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_close|param c: i64|ret r: i64|local res: i64|push_i64 0|pop_local res|local wr: i64|push_i64 0|pop_local wr|local ws: i64|push_i64 0|pop_local ws|push_local c|call @rt.chan_lock 1|pop_local res|push_local c|push_i64 40|i64.add|push_i64 1|i64.store|push_local c|push_i64 64|i64.add|i64.load|pop_local wr|push_local c|push_i64 72|i64.add|i64.load|pop_local ws|push_local c|push_i64 64|i64.add|push_i64 0|i64.store|push_local c|push_i64 72|i64.add|push_i64 0|i64.store|push_local c|call @rt.chan_unlock 1|pop_local res|push_local c|call @rt.chan_wake 1|pop_local res|push_local wr|call @rt.chan_ready_all 1|pop_local res|push_local ws|call @rt.chan_ready_all 1|pop_local res|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_can_recv|param c: i64|ret r: i64|local k: i64|push_i64 0|pop_local k|push_i64 0|push_i64 1|i64.sub|pop_local k|push_local c|push_i64 24|i64.add|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L95|push_i64 1|pop_local k|br L96|L95:|push_local c|push_i64 40|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L97|push_i64 0|pop_local k|push_local c|push_i64 24|i64.add|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L98|push_i64 1|pop_local k|L98:|L97:|L96:|push_local k|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_wait_recv|param c: i64|ret r: i64|local k: i64|push_i64 0|pop_local k|local s: i64|push_i64 0|pop_local s|local res: i64|push_i64 0|pop_local res|push_local c|push_i64 56|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local c|call @rt.chan_can_recv 1|pop_local k|L99:|push_local k|push_i64 0|i64.lt|br_ifz L100|push_local c|push_i64 48|i64.add|call_builtin atomic_load 1|push_i64 4294967295|i64.and|pop_local s|push_local c|call @rt.chan_can_recv 1|pop_local k|push_local k|push_i64 0|i64.lt|br_ifz L101|push_local c|push_i64 48|i64.add|push_local s|call_builtin thread_wait 2|pop_local res|L101:|br L99|L100:|push_local c|push_i64 56|i64.add|push_i64 0|push_i64 1|i64.sub|call_builtin atomic_add 2|pop_local res|push_local k|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.chan_free|param c: i64|ret r: i64|local k: i64|push_i64 0|pop_local k|local res: i64|push_i64 0|pop_local res|push_local c|push_i64 0|i64.ne|br_ifz L102|push_local c|push_i64 56|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L103|push_i64 0|push_i64 1|i64.sub|pop_local k|L103:|push_local c|push_i64 64|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L104|push_i64 0|push_i64 1|i64.sub|pop_local k|L104:|push_local c|push_i64 72|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L105|push_i64 0|push_i64 1|i64.sub|pop_local k|L105:|push_local k|push_i64 0|i64.eq|br_ifz L106|push_local c|push_i64 80|push_local c|i64.load|push_i64 8|i64.mul|i64.add|call_builtin release 2|pop_local res|L106:|L102:|push_local k|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.time_ns|ret r: i64|local p: i64|push_i64 16|call_builtin alloca 1|pop_local p|local k: i64|push_i64 0|pop_local k|local f: i64|push_i64 0|pop_local f|push_local p|push_i64 0|i64.store|push_local p|push_i64 8|i64.add|push_i64 0|i64.store|push_local p|call_builtin os_time 1|pop_local k|push_local p|push_i64 8|i64.add|i64.load|pop_local f|call_builtin target_os 0|push_i64 0|i64.eq|br_ifz L107|push_local f|push_i64 4294967295|i64.and|push_i64 1000|i64.mul|pop_local f|L107:|push_local p|i64.load|push_i64 1000000000|i64.mul|push_local f|i64.add|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.random|param p: i64|param n: i64|ret r: i64|local at: i64|push_i64 0|pop_local at|local m: i64|push_i64 0|pop_local m|local k: i64|push_i64 0|pop_local k|local e: i64|push_i64 0|pop_local e|L108:|push_local at|push_local n|i64.lt|br_ifz L109|push_local n|push_local at|i64.sub|pop_local m|push_local m|push_i64 256|i64.gt|br_ifz L110|push_i64 256|pop_local m|L110:|push_local p|push_local at|i64.add|push_local m|call_builtin os_entropy 2|pop_local k|push_local k|push_i64 0|i64.gt|br_ifz L111|push_local k|push_local m|i64.lt|br_ifz L112|push_local k|pop_local m|L112:|L111:|push_local k|push_i64 0|push_i64 4|i64.sub|i64.eq|br_ifz L113|push_i64 0|pop_local m|br L114|L113:|push_local k|push_i64 0|i64.lt|br_ifz L115|push_local k|pop_local e|push_local n|push_local at|i64.sub|pop_local m|L115:|L114:|push_local at|push_local m|i64.add|pop_local at|br L108|L109:|push_local e|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.mem_peak|ret r: i64|local p: i64|push_i64 144|call_builtin alloca 1|pop_local p|local k: i64|push_i64 0|pop_local k|local m: i64|push_i64 0|pop_local m|push_local p|push_i64 32|i64.add|push_i64 0|i64.store|push_local p|call_builtin os_rusage 1|pop_local k|push_local p|push_i64 32|i64.add|i64.load|pop_local m|call_builtin target_os 0|push_i64 1|i64.eq|br_ifz L116|push_local m|push_i64 1024|i64.mul|pop_local m|L116:|call_builtin target_os 0|push_i64 2|i64.eq|br_ifz L117|push_local m|push_i64 1024|i64.mul|pop_local m|L117:|push_local k|push_i64 0|i64.lt|br_ifz L118|push_local k|pop_local m|L118:|push_local m|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.io_ready|param fd: i64|param ev: i64|ret r: i64|local p: i64|push_i64 0|pop_local p|local k: i64|push_i64 0|pop_local k|local c: i64|push_i64 0|pop_local c|local w: i64|push_i64 0|pop_local w|push_local fd|push_i64 4294967295|i64.and|push_local ev|push_i64 65535|i64.and|push_i64 32|i64.shl|i64.or|pop_local w|push_i64 16|call_builtin alloca 1|pop_local p|push_local p|push_local w|i64.store|push_local p|push_i64 1|push_i64 0|call_builtin os_poll 3|pop_local k|push_local k|push_i64 0|push_i64 4|i64.sub|i64.eq|br_ifz L119|push_i64 0|pop_local k|L119:|push_local k|push_i64 0|i64.gt|br_ifz L120|push_local p|i64.load|push_i64 48|i64.shr|push_i64 65535|i64.and|pop_local k|L120:|push_local k|push_i64 0|i64.eq|br_ifz L121|call_builtin coro_self 0|pop_local c|push_local c|push_i64 0|i64.ne|br_ifz L122|push_local c|push_i64 32|i64.add|push_i64 3|i64.store|push_local c|push_i64 40|i64.add|push_local w|i64.store|L122:|L121:|push_local fd|push_i64 0|i64.lt|br_ifz L123|push_i64 0|push_i64 9|i64.sub|pop_local k|L123:|push_local k|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.io_wait|param fd: i64|param ev: i64|ret r: i64|local p: i64|push_i64 0|pop_local p|local k: i64|push_i64 0|pop_local k|push_i64 16|call_builtin alloca 1|pop_local p|push_i64 0|push_i64 4|i64.sub|pop_local k|push_local fd|push_i64 0|i64.lt|br_ifz L124|push_i64 0|push_i64 9|i64.sub|pop_local k|L124:|L125:|push_local k|push_i64 0|push_i64 4|i64.sub|i64.eq|br_ifz L126|push_local p|push_local fd|push_i64 4294967295|i64.and|push_local ev|push_i64 65535|i64.and|push_i64 32|i64.shl|i64.or|i64.store|push_local p|push_i64 1|push_i64 0|push_i64 1|i64.sub|call_builtin os_poll 3|pop_local k|br L125|L126:|push_local k|push_i64 0|i64.gt|br_ifz L127|push_local p|i64.load|push_i64 48|i64.shr|push_i64 65535|i64.and|pop_local k|L127:|push_local k|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 1 { mut r = rt(".func @rt.io_kick|param q: i64|ret r: i64|local res: i64|push_i64 0|pop_local res|push_local q|push_i64 2208|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L128|push_local q|push_i64 2216|i64.add|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.eq|br_ifz L129|push_local q|push_i64 2232|i64.add|i64.load|push_local q|push_i64 2280|i64.add|push_i64 1|call_builtin os_write 3|pop_local res|L129:|L128:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_mem >= 1 { mut r = rt(".func @rt.region_create|param size: i64|ret r: i64|local p: i64|push_i64 0|pop_local p|local res: i64|push_i64 0|pop_local res|push_i64 0|pop_local res|push_local size|push_i64 0|i64.ge|br_ifz L130|push_local size|push_i64 24|i64.add|call_builtin alloc 1|pop_local p|push_local p|push_i64 4096|i64.ge|br_ifz L131|push_local p|push_local p|push_i64 24|i64.add|i64.store|push_local p|push_i64 8|i64.add|push_local p|push_i64 24|i64.add|i64.store|push_local p|push_i64 16|i64.add|push_local p|push_i64 24|i64.add|push_local size|i64.add|i64.store|push_local p|pop_local res|L131:|L130:|push_local res|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_mem >= 1 { mut r = rt(".func @rt.region_alloc|param reg: i64|param size: i64|ret r: i64|local cur: i64|push_i64 0|pop_local cur|local n: i64|push_i64 0|pop_local n|local res: i64|push_i64 0|pop_local res|push_i64 0|pop_local res|push_local reg|push_i64 0|i64.ne|br_ifz L132|push_local size|push_i64 0|i64.ge|br_ifz L133|push_local size|push_i64 7|i64.add|push_i64 0|push_i64 8|i64.sub|i64.and|pop_local n|push_local reg|push_i64 8|i64.add|i64.load|pop_local cur|push_local cur|push_local n|i64.add|push_local reg|push_i64 16|i64.add|i64.load|i64.le|br_ifz L134|push_local reg|push_i64 8|i64.add|push_local cur|push_local n|i64.add|i64.store|push_local cur|pop_local res|L134:|L133:|L132:|push_local res|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_mem >= 1 { mut r = rt(".func @rt.region_reset|param reg: i64|ret r: i64|push_local reg|push_i64 0|i64.ne|br_ifz L135|push_local reg|push_i64 8|i64.add|push_local reg|i64.load|i64.store|L135:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_mem >= 1 { mut r = rt(".func @rt.region_destroy|param reg: i64|ret r: i64|push_local reg|push_i64 0|i64.ne|br_ifz L136|push_local reg|push_local reg|push_i64 16|i64.add|i64.load|push_local reg|i64.sub|call_builtin release 2|pop_local r|L136:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_mem >= 1 { mut r = rt(".func @rt.slab_create|param size: i64|param count: i64|param align: i64|ret r: i64|local slot: i64|push_i64 0|pop_local slot|local p: i64|push_i64 0|pop_local p|local i: i64|push_i64 0|pop_local i|local res: i64|push_i64 0|pop_local res|push_i64 0|pop_local res|push_local size|push_local align|i64.add|push_i64 1|i64.sub|push_i64 0|push_local align|i64.sub|i64.and|pop_local slot|push_local slot|push_i64 8|i64.lt|br_ifz L137|push_i64 8|pop_local slot|L137:|push_local count|push_i64 0|i64.ge|br_ifz L138|push_local slot|push_local count|i64.mul|push_i64 32|i64.add|call_builtin alloc 1|pop_local p|push_local p|push_i64 4096|i64.ge|br_ifz L139|push_local p|push_local slot|i64.store|push_local p|push_i64 8|i64.add|push_local count|i64.store|push_local p|push_i64 16|i64.add|push_i64 0|push_i64 1|i64.sub|i64.store|push_local p|push_i64 24|i64.add|push_local p|push_i64 32|i64.add|i64.store|push_local count|push_i64 0|i64.gt|br_ifz L140|push_local p|push_i64 16|i64.add|push_i64 0|i64.store|L140:|push_i64 0|pop_local i|L141:|push_local i|push_local count|i64.lt|br_ifz L142|push_local i|push_local count|push_i64 1|i64.sub|i64.lt|br_ifz L143|push_local p|push_i64 32|i64.add|push_local i|push_local slot|i64.mul|i64.add|push_local i|push_i64 1|i64.add|i64.store|br L144|L143:|push_local p|push_i64 32|i64.add|push_local i|push_local slot|i64.mul|i64.add|push_i64 0|push_i64 1|i64.sub|i64.store|L144:|push_local i|push_i64 1|i64.add|pop_local i|br L141|L142:|push_local p|pop_local res|L139:|L138:|push_local res|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_mem >= 1 { mut r = rt(".func @rt.slab_alloc|param pool: i64|ret r: i64|local idx: i64|push_i64 0|pop_local idx|local obj: i64|push_i64 0|pop_local obj|local res: i64|push_i64 0|pop_local res|push_i64 0|pop_local res|push_local pool|push_i64 0|i64.ne|br_ifz L145|push_local pool|push_i64 16|i64.add|i64.load|pop_local idx|push_local idx|push_i64 0|i64.ge|br_ifz L146|push_local pool|push_i64 24|i64.add|i64.load|push_local idx|push_local pool|i64.load|i64.mul|i64.add|pop_local obj|push_local pool|push_i64 16|i64.add|push_local obj|i64.load|i64.store|push_local obj|pop_local res|L146:|L145:|push_local res|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_mem >= 1 { mut r = rt(".func @rt.slab_free|param pool: i64|param obj: i64|ret r: i64|push_local pool|push_i64 0|i64.ne|br_ifz L147|push_local obj|push_i64 0|i64.ne|br_ifz L148|push_local obj|push_local pool|push_i64 16|i64.add|i64.load|i64.store|push_local pool|push_i64 16|i64.add|push_local obj|push_local pool|push_i64 24|i64.add|i64.load|i64.sub|push_local pool|i64.load|i64.div|i64.store|L148:|L147:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_mem >= 1 { mut r = rt(".func @rt.slab_destroy|param pool: i64|ret r: i64|push_local pool|push_i64 0|i64.ne|br_ifz L149|push_local pool|push_local pool|i64.load|push_local pool|push_i64 8|i64.add|i64.load|i64.mul|push_i64 32|i64.add|call_builtin release 2|pop_local r|L149:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 2 { mut r = rt(".func @rt.coro_create|param top: i64|param n: i64|param slot: i64|ret r: i64|local f: i64|push_i64 0|pop_local f|local word: i64|push_i64 0|pop_local word|local size: i64|push_i64 0|pop_local size|local c: i64|push_i64 0|pop_local c|local i: i64|push_i64 0|pop_local i|push_i64 0|pop_local c|push_local top|push_local n|push_local slot|i64.mul|i64.add|i64.load|pop_local f|push_local f|push_i64 8|i64.sub|i64.load|pop_local word|push_local word|push_i64 32|i64.shr|push_i64 1129271887|i64.eq|br_ifz L150|push_local word|push_i64 4294967295|i64.and|pop_local size|push_i64 72|push_local n|push_i64 8|i64.mul|i64.add|push_i64 136|i64.add|push_local size|i64.le|br_ifz L151|push_local size|call_builtin alloc 1|pop_local c|push_local c|push_i64 8|i64.add|push_local f|i64.store|push_i64 0|pop_local i|L152:|push_local i|push_local n|i64.lt|br_ifz L153|push_local c|push_i64 72|i64.add|push_local i|push_i64 8|i64.mul|i64.add|push_local top|push_local n|push_i64 1|i64.sub|push_local i|i64.sub|push_local slot|i64.mul|i64.add|i64.load|i64.store|push_local i|push_i64 1|i64.add|pop_local i|br L152|L153:|L151:|L150:|push_local c|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_need >= 2 { mut r = rt(".func @rt.coro_resume|param c: i64|ret r: i64|push_i64 0|pop_local r|push_local c|push_i64 0|i64.ne|br_ifz L154|push_local c|push_i64 16|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L155|push_local c|call_builtin coro_switch 1|pop|push_local c|push_i64 24|i64.add|i64.load|pop_local r|L155:|L154:|push_local r|ret|.endfunc") }
    if g_rtl_need >= 2 { mut r = rt(".func @rt.coro_done|param c: i64|ret r: i64|push_i64 1|pop_local r|push_local c|push_i64 0|i64.ne|br_ifz L156|push_local c|push_i64 16|i64.add|i64.load|pop_local r|L156:|push_local r|ret|.endfunc") }
    if g_rtl_need >= 2 { mut r = rt(".func @rt.coro_port|param c: i64|ret r: i64|push_i64 0|pop_local r|push_local c|push_i64 0|i64.ne|br_ifz L157|push_local c|push_i64 64|i64.add|i64.load|pop_local r|L157:|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_create|ret r: i64|local q: i64|push_i64 0|pop_local q|push_i64 40960|call_builtin os_alloc 1|pop_local q|push_local q|push_i64 8|i64.add|push_i64 1|i64.store|push_local q|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_set_workers|param q: i64|param n: i64|ret r: i64|local w: i64|push_i64 0|pop_local w|push_local n|pop_local w|push_local w|push_i64 64|i64.gt|br_ifz L158|push_i64 64|pop_local w|L158:|push_local w|push_i64 0|i64.lt|br_ifz L159|push_i64 0|pop_local w|L159:|push_local q|push_i64 8|i64.add|push_local w|i64.store|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_lock|param a: i64|ret r: i64|push_local a|call @rt.chan_spin 1|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_kick|param q: i64|ret r: i64|local res: i64|push_i64 0|pop_local res|push_local q|push_i64 2208|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L160|push_local q|call @rt.io_kick 1|pop_local res|br L161|L160:|push_local q|push_i64 48|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L162|push_local q|push_i64 56|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 56|i64.add|push_i64 1|call_builtin thread_wake 2|pop_local res|L162:|L161:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_spawn|param q: i64|param c: i64|ret r: i64|local res: i64|push_i64 0|pop_local res|push_local c|push_i64 0|i64.ne|br_ifz L163|push_local c|push_i64 48|i64.add|push_local q|i64.store|push_local q|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 16|i64.add|call @rt.sched_lock 1|pop_local res|push_local q|push_i64 24|i64.add|push_local c|call @rt.chan_put 2|pop_local res|push_local q|push_i64 16|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local q|call @rt.sched_kick 1|pop_local res|L163:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_push|param l: i64|param c: i64|ret r: i64|local res: i64|push_i64 0|pop_local res|push_local l|push_i64 8|i64.sub|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L164|push_local l|push_i64 8|i64.sub|call @rt.sched_lock 1|pop_local res|L164:|push_local l|push_local c|call @rt.chan_put 2|pop_local res|push_local l|push_i64 8|i64.sub|push_i64 0|call_builtin atomic_store 2|pop|push_local l|push_i64 16|i64.add|i64.load|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_pop|param l: i64|ret r: i64|local c: i64|push_i64 0|pop_local c|local res: i64|push_i64 0|pop_local res|push_i64 0|pop_local c|push_local l|push_i64 16|i64.add|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L165|push_local l|push_i64 8|i64.sub|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L166|push_local l|push_i64 8|i64.sub|call @rt.sched_lock 1|pop_local res|L166:|push_local l|call @rt.chan_first 1|pop_local c|push_local l|push_i64 8|i64.sub|push_i64 0|call_builtin atomic_store 2|pop|L165:|push_local c|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_take|param q: i64|param k: i64|param seen: i64|param looks: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local j: i64|push_i64 0|pop_local j|local v: i64|push_i64 0|pop_local v|local e: i64|push_i64 0|pop_local e|local o: i64|push_i64 0|pop_local o|local m: i64|push_i64 0|pop_local m|local half: i64|push_i64 0|pop_local half|local c: i64|push_i64 0|pop_local c|local t: i64|push_i64 0|pop_local t|local i: i64|push_i64 0|pop_local i|local nx: i64|push_i64 0|pop_local nx|local res: i64|push_i64 0|pop_local res|local own: i64|push_i64 0|pop_local own|push_local q|push_i64 112|i64.add|call_builtin atomic_load 1|pop_local n|push_local q|push_i64 4096|i64.add|push_local k|push_i64 128|i64.mul|i64.add|push_i64 8|i64.add|pop_local own|push_i64 0|pop_local c|push_i64 0|pop_local j|L167:|push_local j|push_local n|i64.lt|br_ifz L168|push_local c|push_i64 0|i64.eq|push_local j|push_local k|i64.ne|i64.and|br_ifz L169|push_local q|push_i64 4096|i64.add|push_local j|push_i64 128|i64.mul|i64.add|pop_local v|push_local seen|push_local j|push_i64 16|i64.mul|i64.add|pop_local e|push_local v|push_i64 24|i64.add|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L170|push_local v|push_i64 32|i64.add|i64.load|pop_local o|push_local o|push_local e|i64.load|i64.ne|br_ifz L171|push_local e|push_local o|i64.store|push_local e|push_i64 8|i64.add|push_i64 0|i64.store|br L172|L171:|push_local e|push_i64 8|i64.add|push_local e|push_i64 8|i64.add|i64.load|push_i64 1|i64.add|i64.store|L172:|push_local e|push_i64 8|i64.add|i64.load|push_local looks|i64.ge|br_ifz L173|push_local e|push_i64 8|i64.add|push_i64 0|i64.store|push_local v|call @rt.sched_lock 1|pop_local res|push_local v|push_i64 24|i64.add|i64.load|pop_local m|push_local m|push_i64 0|i64.gt|br_ifz L174|push_local m|push_i64 1|i64.add|push_i64 2|i64.div|pop_local half|push_local v|push_i64 8|i64.add|i64.load|pop_local c|push_local c|pop_local t|push_i64 1|pop_local i|L175:|push_local i|push_local half|i64.lt|br_ifz L176|push_local t|push_i64 56|i64.add|i64.load|pop_local t|push_local i|push_i64 1|i64.add|pop_local i|br L175|L176:|push_local v|push_i64 8|i64.add|push_local t|push_i64 56|i64.add|i64.load|i64.store|push_local v|push_i64 8|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L177|push_local v|push_i64 16|i64.add|push_i64 0|i64.store|L177:|push_local v|push_i64 24|i64.add|push_local m|push_local half|i64.sub|call_builtin atomic_store 2|pop|push_local t|push_i64 56|i64.add|push_i64 0|i64.store|L174:|push_local v|push_i64 0|call_builtin atomic_store 2|pop|L173:|br L178|L170:|push_local e|push_i64 8|i64.add|push_i64 0|i64.store|L178:|L169:|push_local j|push_i64 1|i64.add|pop_local j|br L167|L168:|push_local c|push_i64 0|i64.ne|br_ifz L179|push_local c|push_i64 56|i64.add|i64.load|pop_local t|L180:|push_local t|push_i64 0|i64.ne|br_ifz L181|push_local t|push_i64 56|i64.add|i64.load|pop_local nx|push_local own|push_local t|call @rt.sched_push 2|pop_local res|push_local nx|pop_local t|br L180|L181:|L179:|push_local c|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_idle|param q: i64|ret r: i64|local idle: i64|push_i64 0|pop_local idle|push_i64 1|pop_local idle|push_local q|push_i64 64|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L182|push_i64 0|pop_local idle|L182:|push_local q|push_i64 40|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L183|push_i64 0|pop_local idle|L183:|push_local idle|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_empty|param q: i64|ret r: i64|local k: i64|push_i64 0|pop_local k|local n: i64|push_i64 0|pop_local n|local empty: i64|push_i64 0|pop_local empty|push_i64 1|pop_local empty|push_local q|push_i64 40|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L184|push_i64 0|pop_local empty|L184:|push_local q|push_i64 112|i64.add|call_builtin atomic_load 1|pop_local n|push_i64 0|pop_local k|L185:|push_local k|push_local n|i64.lt|br_ifz L186|push_local q|push_i64 4096|i64.add|push_local k|push_i64 128|i64.mul|i64.add|push_i64 24|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L187|push_i64 0|pop_local empty|L187:|push_local k|push_i64 1|i64.add|pop_local k|br L185|L186:|push_local empty|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_more|param q: i64|ret r: i64|local s: i64|push_i64 0|pop_local s|local j: i64|push_i64 0|pop_local j|local res: i64|push_i64 0|pop_local res|push_i64 0|pop_local r|push_local q|push_i64 112|i64.add|call_builtin atomic_load 1|push_local q|push_i64 80|i64.add|i64.load|i64.lt|br_ifz L188|push_local q|push_i64 120|i64.add|call @rt.sched_lock 1|pop_local res|push_local q|push_i64 112|i64.add|i64.load|pop_local s|push_local s|push_local q|push_i64 80|i64.add|i64.load|i64.lt|push_local q|push_i64 64|i64.add|call_builtin atomic_load 1|push_i64 0|i64.eq|i64.and|br_ifz L189|push_local q|push_i64 1024|i64.add|push_local s|push_i64 16|i64.mul|i64.add|pop_local j|push_local j|push_local q|i64.store|push_local j|push_i64 8|i64.add|push_local s|i64.store|push_local q|push_i64 72|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 112|i64.add|push_local s|push_i64 1|i64.add|call_builtin atomic_store 2|pop|push_fn_name @rt.sched_worker|push_local j|call @rt.thread_spawn 2|pop_local res|push_local res|push_i64 0|i64.lt|br_ifz L190|push_local q|push_i64 72|i64.add|push_i64 0|push_i64 1|i64.sub|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 112|i64.add|push_local s|call_builtin atomic_store 2|pop|push_local q|push_i64 80|i64.add|push_local s|i64.store|br L191|L190:|push_i64 1|pop_local r|L191:|L189:|push_local q|push_i64 120|i64.add|push_i64 0|call_builtin atomic_store 2|pop|L188:|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_park|param c: i64|param co: i64|ret r: i64|local kind: i64|push_i64 0|pop_local kind|local ready: i64|push_i64 0|pop_local ready|local res: i64|push_i64 0|pop_local res|push_local co|push_i64 32|i64.add|i64.load|pop_local kind|push_i64 0|pop_local ready|push_local c|call @rt.chan_lock 1|pop_local res|push_local c|push_i64 40|i64.add|i64.load|push_i64 0|i64.ne|br_ifz L192|push_i64 1|pop_local ready|L192:|push_local kind|push_i64 2|i64.eq|br_ifz L193|push_local c|push_i64 24|i64.add|i64.load|push_i64 0|i64.gt|br_ifz L194|push_i64 1|pop_local ready|L194:|br L195|L193:|push_local c|push_i64 24|i64.add|i64.load|push_local c|i64.load|i64.lt|br_ifz L196|push_local kind|push_i64 1|i64.eq|br_ifz L197|push_i64 1|pop_local ready|L197:|L196:|push_local c|push_i64 24|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L198|push_i64 1|pop_local ready|L198:|L195:|push_local ready|push_i64 0|i64.eq|br_ifz L199|push_local kind|push_i64 2|i64.eq|br_ifz L200|push_local co|push_i64 56|i64.add|push_local c|push_i64 64|i64.add|i64.load|i64.store|push_local c|push_i64 64|i64.add|push_local co|i64.store|br L201|L200:|push_local co|push_i64 56|i64.add|push_local c|push_i64 72|i64.add|i64.load|i64.store|push_local c|push_i64 72|i64.add|push_local co|i64.store|L201:|L199:|push_local c|call @rt.chan_unlock 1|pop_local res|push_local ready|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_io_park|param q: i64|param c: i64|ret r: i64|local res: i64|push_i64 0|pop_local res|push_local q|push_i64 2176|i64.add|call @rt.sched_lock 1|pop_local res|push_local c|push_i64 56|i64.add|push_local q|push_i64 2184|i64.add|i64.load|i64.store|push_local q|push_i64 2184|i64.add|push_local c|i64.store|push_local q|push_i64 2192|i64.add|push_local q|push_i64 2192|i64.add|i64.load|push_i64 1|i64.add|call_builtin atomic_store 2|pop|push_local q|push_i64 2176|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local q|call @rt.io_kick 1|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_io_pair|param q: i64|ret r: i64|local p: i64|push_i64 0|pop_local p|local res: i64|push_i64 0|pop_local res|push_local q|push_i64 2272|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L202|push_i64 16|call_builtin alloca 1|pop_local p|push_local p|push_i64 0|i64.store|push_i64 1|push_i64 1|push_i64 0|push_local p|call_builtin socket_pair 4|pop_local res|push_local res|push_i64 0|i64.eq|br_ifz L203|push_local q|push_i64 2224|i64.add|push_local p|i64.load|push_i64 4294967295|i64.and|i64.store|push_local q|push_i64 2232|i64.add|push_local p|i64.load|push_i64 32|i64.shr|push_i64 4294967295|i64.and|i64.store|push_local q|push_i64 2224|i64.add|i64.load|call_builtin os_set_nonblock 1|pop_local res|push_local q|push_i64 2232|i64.add|i64.load|call_builtin os_set_nonblock 1|pop_local res|push_local q|push_i64 2272|i64.add|push_i64 1|i64.store|br L204|L203:|push_local q|push_i64 2272|i64.add|push_i64 2|i64.store|L204:|L202:|push_local q|push_i64 2272|i64.add|i64.load|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_io_poll|param q: i64|param ms: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local m: i64|push_i64 0|pop_local m|local cap: i64|push_i64 0|pop_local cap|local fds: i64|push_i64 0|pop_local fds|local cos: i64|push_i64 0|pop_local cos|local c: i64|push_i64 0|pop_local c|local i: i64|push_i64 0|pop_local i|local k: i64|push_i64 0|pop_local k|local t: i64|push_i64 0|pop_local t|local res: i64|push_i64 0|pop_local res|local got: i64|push_i64 0|pop_local got|local prev: i64|push_i64 0|pop_local prev|local nx: i64|push_i64 0|pop_local nx|local pair: i64|push_i64 0|pop_local pair|local buf: i64|push_i64 0|pop_local buf|push_i64 0|push_i64 1|i64.sub|pop_local got|push_local q|push_i64 2200|i64.add|push_i64 0|push_i64 1|call_builtin atomic_cas 3|push_i64 0|i64.eq|br_ifz L205|push_i64 0|pop_local got|push_local ms|pop_local t|push_i64 0|pop_local pair|push_local t|push_i64 0|i64.ne|br_ifz L206|push_local q|call @rt.sched_io_pair 1|pop_local pair|push_local pair|push_i64 1|i64.ne|br_ifz L207|push_local t|push_i64 0|i64.lt|br_ifz L208|push_i64 10|pop_local t|L208:|push_local t|push_i64 10|i64.gt|br_ifz L209|push_i64 10|pop_local t|L209:|L207:|L206:|push_local q|push_i64 2176|i64.add|call @rt.sched_lock 1|pop_local res|push_local q|push_i64 2192|i64.add|i64.load|pop_local n|push_local n|push_i64 1|i64.add|push_local q|push_i64 2248|i64.add|i64.load|i64.gt|br_ifz L210|push_local n|push_i64 1|i64.add|push_i64 2|i64.mul|pop_local cap|push_local cap|push_i64 64|i64.lt|br_ifz L211|push_i64 64|pop_local cap|L211:|push_local q|push_i64 2248|i64.add|i64.load|push_i64 0|i64.gt|br_ifz L212|push_local q|push_i64 2240|i64.add|i64.load|push_local q|push_i64 2248|i64.add|i64.load|push_i64 8|i64.mul|call_builtin release 2|pop_local res|push_local q|push_i64 2256|i64.add|i64.load|push_local q|push_i64 2248|i64.add|i64.load|push_i64 8|i64.mul|call_builtin release 2|pop_local res|L212:|push_local q|push_i64 2240|i64.add|push_local cap|push_i64 8|i64.mul|call_builtin alloc 1|i64.store|push_local q|push_i64 2256|i64.add|push_local cap|push_i64 8|i64.mul|call_builtin alloc 1|i64.store|push_local q|push_i64 2248|i64.add|push_local cap|i64.store|L210:|push_local q|push_i64 2240|i64.add|i64.load|pop_local fds|push_local q|push_i64 2256|i64.add|i64.load|pop_local cos|push_local q|push_i64 2184|i64.add|i64.load|pop_local c|push_i64 0|pop_local i|L213:|push_local c|push_i64 0|i64.ne|br_ifz L214|push_local fds|push_local i|push_i64 8|i64.mul|i64.add|push_local c|push_i64 40|i64.add|i64.load|push_i64 281474976710655|i64.and|i64.store|push_local cos|push_local i|push_i64 8|i64.mul|i64.add|push_local c|i64.store|push_local i|push_i64 1|i64.add|pop_local i|push_local c|push_i64 56|i64.add|i64.load|pop_local c|br L213|L214:|push_local q|push_i64 2176|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local n|pop_local m|push_local pair|push_i64 1|i64.eq|br_ifz L215|push_local fds|push_local n|push_i64 8|i64.mul|i64.add|push_local q|push_i64 2224|i64.add|i64.load|push_i64 1|push_i64 32|i64.shl|i64.or|i64.store|push_local n|push_i64 1|i64.add|pop_local m|push_i64 2|pop_local res|push_local t|push_i64 0|i64.lt|br_ifz L216|push_i64 1|pop_local res|L216:|push_local q|push_i64 2208|i64.add|push_local res|call_builtin atomic_swap 2|pop_local res|push_local q|call @rt.sched_idle 1|push_i64 0|i64.eq|br_ifz L217|push_i64 0|pop_local t|L217:|push_local q|push_i64 2192|i64.add|call_builtin atomic_load 1|push_local n|i64.ne|br_ifz L218|push_i64 0|pop_local t|L218:|push_local t|push_i64 0|i64.lt|br_ifz L219|push_local q|push_i64 104|i64.add|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L220|push_i64 1|pop_local t|L220:|L219:|L215:|push_local fds|push_local m|push_local t|call_builtin os_poll 3|pop_local k|push_local q|push_i64 2208|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local k|push_i64 0|i64.gt|br_ifz L221|push_local pair|push_i64 1|i64.eq|br_ifz L222|push_local fds|push_local n|push_i64 8|i64.mul|i64.add|i64.load|push_i64 48|i64.shr|push_i64 0|i64.ne|br_ifz L223|push_i64 64|call_builtin alloca 1|pop_local buf|push_i64 1|pop_local res|L224:|push_local res|push_i64 0|i64.gt|br_ifz L225|push_local q|push_i64 2224|i64.add|i64.load|push_local buf|push_i64 64|call_builtin os_read 3|pop_local res|br L224|L225:|push_local q|push_i64 2216|i64.add|push_i64 0|call_builtin atomic_swap 2|pop_local res|L223:|L222:|push_i64 0|pop_local i|L226:|push_local i|push_local n|i64.lt|br_ifz L227|push_local fds|push_local i|push_i64 8|i64.mul|i64.add|i64.load|push_i64 48|i64.shr|push_i64 0|i64.ne|br_ifz L228|push_local cos|push_local i|push_i64 8|i64.mul|i64.add|i64.load|push_i64 32|i64.add|push_i64 0|i64.store|L228:|push_local i|push_i64 1|i64.add|pop_local i|br L226|L227:|push_local q|push_i64 2176|i64.add|call @rt.sched_lock 1|pop_local res|push_i64 0|pop_local prev|push_local q|push_i64 2184|i64.add|i64.load|pop_local c|L229:|push_local c|push_i64 0|i64.ne|br_ifz L230|push_local c|push_i64 56|i64.add|i64.load|pop_local nx|push_local c|push_i64 32|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L231|push_local prev|push_i64 0|i64.eq|br_ifz L232|push_local q|push_i64 2184|i64.add|push_local nx|i64.store|br L233|L232:|push_local prev|push_i64 56|i64.add|push_local nx|i64.store|L233:|push_local q|push_i64 2192|i64.add|push_local q|push_i64 2192|i64.add|i64.load|push_i64 1|i64.sub|call_builtin atomic_store 2|pop|push_local q|push_i64 16|i64.add|call @rt.sched_lock 1|pop_local res|push_local q|push_i64 24|i64.add|push_local c|call @rt.chan_put 2|pop_local res|push_local q|push_i64 16|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local got|push_i64 1|i64.add|pop_local got|br L234|L231:|push_local c|pop_local prev|L234:|push_local nx|pop_local c|br L229|L230:|push_local q|push_i64 2176|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local got|push_i64 0|i64.gt|br_ifz L235|push_local q|call @rt.sched_kick 1|pop_local res|L235:|L221:|push_local q|push_i64 2264|i64.add|call_builtin clock_ns 0|i64.store|push_local q|push_i64 2200|i64.add|push_i64 0|call_builtin atomic_store 2|pop|L205:|push_local got|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_ended|param q: i64|param c: i64|ret r: i64|local ch: i64|push_i64 0|pop_local ch|push_local q|push_i64 2288|i64.add|i64.load|pop_local ch|push_i64 0|pop_local r|push_local ch|push_i64 0|i64.ne|br_ifz L236|push_local ch|push_local c|call @rt.chan_send 2|pop_local r|L236:|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_work|param q: i64|param k: i64|ret r: i64|local rec: i64|push_i64 0|pop_local rec|local own: i64|push_i64 0|pop_local own|local c: i64|push_i64 0|pop_local c|local s: i64|push_i64 0|pop_local s|local res: i64|push_i64 0|pop_local res|local go: i64|push_i64 0|pop_local go|local idle: i64|push_i64 0|pop_local idle|local tick: i64|push_i64 0|pop_local tick|local polled: i64|push_i64 0|pop_local polled|local kind: i64|push_i64 0|pop_local kind|local seen: i64|push_i64 0|pop_local seen|local i: i64|push_i64 0|pop_local i|local on: i64|push_i64 0|pop_local on|local t: i64|push_i64 0|pop_local t|local quiet: i64|push_i64 0|pop_local quiet|local looks: i64|push_i64 0|pop_local looks|local among: i64|push_i64 0|pop_local among|local cal: i64|push_i64 0|pop_local cal|push_i64 128|pop_local looks|push_i64 0|pop_local among|push_i64 0|pop_local cal|push_local q|push_i64 4096|i64.add|push_local k|push_i64 128|i64.mul|i64.add|pop_local rec|push_local rec|push_i64 8|i64.add|pop_local own|push_local rec|push_i64 40|i64.add|push_local q|push_i64 12288|i64.add|push_local k|push_i64 448|i64.mul|i64.add|i64.store|push_i64 1024|call_builtin alloca 1|pop_local seen|push_i64 0|pop_local i|L237:|push_local i|push_i64 128|i64.lt|br_ifz L238|push_local seen|push_local i|push_i64 8|i64.mul|i64.add|push_i64 0|i64.store|push_local i|push_i64 1|i64.add|pop_local i|br L237|L238:|push_i64 0|pop_local idle|push_i64 0|pop_local tick|push_i64 0|pop_local on|push_i64 0|pop_local quiet|L239:|push_local q|push_i64 64|i64.add|call_builtin atomic_load 1|push_i64 0|i64.eq|br_ifz L240|push_local tick|push_i64 1|i64.add|pop_local tick|push_i64 0|pop_local c|push_local tick|push_i64 31|i64.and|push_i64 0|i64.eq|br_ifz L241|push_local q|push_i64 24|i64.add|call @rt.sched_pop 1|pop_local c|L241:|push_local c|push_i64 0|i64.eq|br_ifz L242|push_local own|call @rt.sched_pop 1|pop_local c|L242:|push_local c|push_i64 0|i64.eq|br_ifz L243|push_local q|push_i64 24|i64.add|call @rt.sched_pop 1|pop_local c|L243:|push_local c|push_i64 0|i64.eq|br_ifz L244|push_local q|push_local k|push_local seen|push_local looks|call @rt.sched_take 4|pop_local c|L244:|push_local c|push_i64 0|i64.eq|br_ifz L245|push_local on|push_i64 1|i64.eq|br_ifz L246|push_i64 0|pop_local on|push_local q|push_i64 104|i64.add|push_i64 0|push_i64 1|i64.sub|call_builtin atomic_add 2|pop_local res|L246:|push_local idle|push_i64 1|i64.add|pop_local idle|push_local idle|push_i64 64|i64.eq|br_ifz L247|call_builtin clock_ns 0|pop_local cal|L247:|push_local idle|push_i64 576|i64.eq|br_ifz L248|call_builtin clock_ns 0|push_local cal|i64.sub|pop_local cal|push_local cal|push_i64 0|i64.gt|br_ifz L249|push_i64 1024000|push_local cal|i64.div|pop_local cal|push_local cal|push_i64 16|i64.lt|br_ifz L250|push_i64 16|pop_local cal|L250:|push_local cal|push_i64 4096|i64.gt|br_ifz L251|push_i64 4096|pop_local cal|L251:|push_local cal|push_local looks|i64.gt|push_local q|push_i64 112|i64.add|call_builtin atomic_load 1|push_local among|i64.ne|i64.or|br_ifz L252|push_local cal|pop_local looks|push_local q|push_i64 112|i64.add|call_builtin atomic_load 1|pop_local among|L252:|L249:|L248:|push_local q|push_i64 2192|i64.add|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L253|push_local q|push_i64 80|i64.add|i64.load|push_i64 1|i64.eq|br_ifz L254|push_i64 2001|pop_local idle|br L255|L254:|push_local idle|push_i64 63|i64.and|push_i64 0|i64.eq|br_ifz L256|push_local q|push_i64 0|call @rt.sched_io_poll 2|pop_local res|L256:|L255:|L253:|push_local idle|push_i64 2000|i64.gt|br_ifz L257|push_i64 0|pop_local idle|push_i64 0|push_i64 1|i64.sub|pop_local t|push_local q|push_i64 104|i64.add|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L258|push_i64 1|pop_local t|push_i64 0|pop_local quiet|br L259|L258:|push_i64 0|pop_local s|push_local q|push_i64 88|i64.add|i64.load|push_i64 0|i64.ne|br_ifz L260|push_local q|push_i64 2192|i64.add|call_builtin atomic_load 1|push_i64 0|i64.eq|br_ifz L261|push_i64 1|pop_local t|push_local q|push_i64 48|i64.add|call_builtin atomic_load 1|push_i64 1|i64.add|push_local q|push_i64 112|i64.add|call_builtin atomic_load 1|i64.ge|br_ifz L262|push_local q|call @rt.sched_empty 1|pop_local s|L262:|L261:|L260:|push_local s|push_i64 1|i64.eq|br_ifz L263|push_local quiet|push_i64 1|i64.add|pop_local quiet|br L264|L263:|push_i64 0|pop_local quiet|L264:|L259:|push_local quiet|push_i64 3|i64.ge|br_ifz L265|push_local q|push_i64 96|i64.add|push_i64 1|call_builtin atomic_store 2|pop|push_local q|push_i64 64|i64.add|push_i64 1|call_builtin atomic_store 2|pop|push_local q|push_i64 56|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 56|i64.add|push_i64 2147483647|call_builtin thread_wake 2|pop_local res|br L266|L265:|push_local q|push_local t|call @rt.sched_io_poll 2|pop_local polled|push_local polled|push_i64 0|i64.lt|br_ifz L267|push_i64 0|pop_local quiet|push_local q|push_i64 48|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 56|i64.add|call_builtin atomic_load 1|push_i64 4294967295|i64.and|pop_local s|push_local q|call @rt.sched_idle 1|push_i64 1|i64.eq|br_ifz L268|push_local q|push_i64 56|i64.add|push_local s|call_builtin thread_wait 2|pop_local res|L268:|push_local q|push_i64 48|i64.add|push_i64 0|push_i64 1|i64.sub|call_builtin atomic_add 2|pop_local res|br L269|L267:|push_local t|push_i64 0|i64.gt|br_ifz L270|push_i64 1400|pop_local idle|L270:|L269:|L266:|L257:|br L271|L245:|push_local on|push_i64 0|i64.eq|br_ifz L272|push_i64 1|pop_local on|push_local q|push_i64 104|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 2208|i64.add|call_builtin atomic_load 1|push_i64 1|i64.eq|br_ifz L273|push_local q|call @rt.io_kick 1|pop_local res|L273:|push_local q|push_i64 104|i64.add|call_builtin atomic_load 1|push_local q|push_i64 48|i64.add|call_builtin atomic_load 1|i64.add|push_local q|push_i64 112|i64.add|call_builtin atomic_load 1|i64.ge|br_ifz L274|push_local q|push_i64 48|i64.add|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L275|push_local q|push_i64 56|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 56|i64.add|push_i64 1|call_builtin thread_wake 2|pop_local res|br L276|L275:|push_local q|call @rt.sched_more 1|pop_local res|L276:|L274:|L272:|push_i64 0|pop_local idle|push_i64 0|pop_local quiet|push_local rec|push_i64 32|i64.add|push_local rec|push_i64 32|i64.add|i64.load|push_i64 1|i64.add|i64.store|push_local c|push_i64 16|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L277|push_local c|push_i64 56|i64.add|push_local rec|i64.store|push_local c|call_builtin coro_switch 1|pop_local res|L277:|push_local c|push_i64 16|i64.add|i64.load|push_i64 0|i64.ne|br_ifz L278|push_local q|push_local c|call @rt.sched_ended 2|pop_local res|push_local q|push_i64 0|push_i64 1|i64.sub|call_builtin atomic_add 2|push_i64 1|i64.eq|br_ifz L279|push_local q|push_i64 64|i64.add|push_i64 1|call_builtin atomic_store 2|pop|push_local q|push_i64 56|i64.add|push_i64 1|call_builtin atomic_add 2|pop_local res|push_local q|push_i64 56|i64.add|push_i64 2147483647|call_builtin thread_wake 2|pop_local res|push_local q|call @rt.io_kick 1|pop_local res|L279:|br L280|L278:|push_i64 1|pop_local go|push_local c|push_i64 32|i64.add|i64.load|pop_local kind|push_local kind|push_i64 3|i64.eq|br_ifz L281|push_local q|push_local c|call @rt.sched_io_park 2|pop_local res|push_i64 0|pop_local go|L281:|push_local kind|push_i64 1|i64.eq|br_ifz L282|push_local c|push_i64 40|i64.add|i64.load|push_local c|call @rt.sched_park 2|pop_local go|L282:|push_local kind|push_i64 2|i64.eq|br_ifz L283|push_local c|push_i64 40|i64.add|i64.load|push_local c|call @rt.sched_park 2|pop_local go|L283:|push_local kind|push_i64 4|i64.eq|br_ifz L284|push_local c|push_i64 40|i64.add|i64.load|push_local c|call @rt.sched_park 2|pop_local go|L284:|push_local go|push_i64 1|i64.eq|br_ifz L285|push_local own|push_local c|call @rt.sched_push 2|pop_local res|L285:|L280:|push_local q|push_i64 2192|i64.add|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L286|call_builtin clock_ns 0|push_local q|push_i64 2264|i64.add|i64.load|i64.sub|push_i64 1000000|i64.gt|br_ifz L287|push_local q|push_i64 0|call @rt.sched_io_poll 2|pop_local res|L287:|L286:|L271:|br L239|L240:|push_local on|push_i64 1|i64.eq|br_ifz L288|push_local q|push_i64 104|i64.add|push_i64 0|push_i64 1|i64.sub|call_builtin atomic_add 2|pop_local res|L288:|push_local q|push_i64 12288|i64.add|push_local k|push_i64 448|i64.mul|i64.add|call @rt.heap_flush 1|pop_local res|push_local q|call @rt.io_kick 1|pop_local res|push_local q|push_i64 72|i64.add|push_i64 0|push_i64 1|i64.sub|call_builtin atomic_add 2|push_i64 1|i64.eq|br_ifz L289|push_local q|push_i64 72|i64.add|push_i64 1|call_builtin thread_wake 2|pop_local res|L289:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_worker|param j: i64|ret r: i64|push_local j|i64.load|push_local j|push_i64 8|i64.add|i64.load|call @rt.sched_work 2|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_workers|param q: i64|param w: i64|ret r: i64|local v: i64|push_i64 0|pop_local v|local res: i64|push_i64 0|pop_local res|push_local q|push_i64 80|i64.add|push_local w|i64.store|push_local q|push_i64 64|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local q|push_i64 96|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local q|push_i64 104|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local q|push_i64 72|i64.add|push_i64 1|call_builtin atomic_store 2|pop|push_local q|push_i64 112|i64.add|push_i64 1|call_builtin atomic_store 2|pop|push_local q|push_i64 0|call @rt.sched_work 2|pop_local res|push_local q|push_i64 72|i64.add|call_builtin atomic_load 1|pop_local v|L290:|push_local v|push_i64 0|i64.ne|br_ifz L291|push_local q|push_i64 72|i64.add|push_local v|call_builtin thread_wait 2|pop_local res|push_local q|push_i64 72|i64.add|call_builtin atomic_load 1|pop_local v|br L290|L291:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_sch >= 1 { mut r = rt(".func @rt.sched_run|param q: i64|ret r: i64|local w: i64|push_i64 0|pop_local w|local c: i64|push_i64 0|pop_local c|local res: i64|push_i64 0|pop_local res|push_local q|push_i64 8|i64.add|i64.load|pop_local w|push_local w|push_i64 0|i64.le|br_ifz L292|call @rt.par_workers 0|pop_local w|L292:|push_local w|push_i64 64|i64.gt|br_ifz L293|push_i64 64|pop_local w|L293:|push_local w|push_i64 1|i64.lt|br_ifz L294|push_i64 1|pop_local w|L294:|push_local w|push_i64 1|i64.eq|push_local q|push_i64 88|i64.add|i64.load|push_i64 0|i64.eq|i64.and|br_ifz L295|L296:|push_local q|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L297|push_local q|push_i64 24|i64.add|call @rt.sched_pop 1|pop_local c|push_local c|push_i64 0|i64.eq|br_ifz L298|push_local q|push_i64 0|call_builtin atomic_store 2|pop|br L299|L298:|push_local c|push_i64 16|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L300|push_local c|call_builtin coro_switch 1|pop_local res|L300:|push_local c|push_i64 16|i64.add|i64.load|push_i64 0|i64.ne|br_ifz L301|push_local q|push_local c|call @rt.sched_ended 2|pop_local res|push_local q|push_i64 0|push_i64 1|i64.sub|call_builtin atomic_add 2|pop_local res|br L302|L301:|push_local c|push_i64 32|i64.add|i64.load|push_i64 3|i64.eq|br_ifz L303|push_local q|push_local c|call @rt.sched_io_park 2|pop_local res|push_local q|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L304|push_local q|push_i64 1|call @rt.sched_workers 2|pop_local res|L304:|br L305|L303:|push_local q|push_i64 24|i64.add|push_local c|call @rt.sched_push 2|pop_local res|L305:|L302:|L299:|br L296|L297:|br L306|L295:|push_local q|call_builtin atomic_load 1|push_i64 0|i64.gt|br_ifz L307|push_local q|push_local w|call @rt.sched_workers 2|pop_local res|L307:|L306:|push_local q|call_builtin atomic_load 1|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.par_lock|param a: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local res: i64|push_i64 0|pop_local res|L308:|push_local a|push_i64 1|call_builtin atomic_swap 2|push_i64 0|i64.ne|br_ifz L309|push_i64 0|pop_local n|L310:|push_local a|call_builtin atomic_load 1|push_i64 0|i64.ne|br_ifz L311|push_local n|push_i64 1|i64.add|pop_local n|push_local n|push_i64 100|i64.gt|br_ifz L312|call_builtin thread_yield 0|pop_local res|push_i64 0|pop_local n|L312:|br L310|L311:|br L308|L309:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.par_unlock|param a: i64|ret r: i64|push_local a|push_i64 0|call_builtin atomic_store 2|pop|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_par >= 1 { mut r = rt(".func @rt.par_spin|ret r: i64|push_i64 20000|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_par >= 1 { mut r = rt(".func @rt.thread_spawn|param f: i64|param arg: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local b: i64|push_i64 0|pop_local b|local m: i64|push_i64 0|pop_local m|local size: i64|push_i64 0|pop_local size|local res: i64|push_i64 0|pop_local res|call_builtin rt_data 0|pop_local d|push_local d|call @rt.par_lock 1|pop_local res|push_local d|push_i64 8|i64.add|i64.load|pop_local b|push_local b|push_i64 0|i64.ne|br_ifz L313|push_local d|push_i64 8|i64.add|push_local b|push_i64 24|i64.add|i64.load|i64.store|L313:|push_local d|call @rt.par_unlock 1|pop_local res|push_local b|push_i64 0|i64.ne|br_ifz L314|push_local b|push_local f|i64.store|push_local b|push_i64 8|i64.add|push_local arg|i64.store|push_local b|push_i64 16|i64.add|push_i64 1|call_builtin atomic_swap 2|push_i64 2|i64.eq|br_ifz L315|push_local b|push_i64 16|i64.add|push_i64 1|call_builtin thread_wake 2|pop_local res|L315:|push_i64 1|pop_local res|br L316|L314:|push_i64 8388608|pop_local size|push_local size|call_builtin os_alloc 1|pop_local m|push_local m|push_i64 0|i64.gt|br_ifz L317|push_local m|push_i64 16384|push_i64 0|call_builtin os_mprotect 3|pop_local res|push_local m|push_local size|i64.add|push_i64 64|i64.sub|pop_local b|push_local b|push_local f|i64.store|push_local b|push_i64 8|i64.add|push_local arg|i64.store|push_local b|push_i64 16|i64.add|push_i64 1|i64.store|push_local b|push_i64 40|i64.add|push_local m|i64.store|push_local b|push_i64 48|i64.add|push_local size|i64.store|push_local b|call_builtin thread_start 1|pop_local res|push_local res|push_i64 0|i64.lt|br_ifz L318|push_local m|push_local size|call_builtin os_release 2|pop_local m|br L319|L318:|push_i64 1|pop_local res|L319:|br L320|L317:|push_local m|pop_local res|L320:|L316:|push_local res|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_par >= 1 { mut r = rt(".func @rt.thread_main|param b: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local f: i64|push_i64 0|pop_local f|local res: i64|push_i64 0|pop_local res|local n: i64|push_i64 0|pop_local n|local spin: i64|push_i64 0|pop_local spin|call_builtin rt_data 0|pop_local d|call @rt.par_spin 0|pop_local spin|L321:|push_local d|push_i64 0|i64.ne|br_ifz L322|push_i64 0|pop_local n|L323:|push_local b|push_i64 16|i64.add|call_builtin atomic_load 1|push_i64 0|i64.eq|br_ifz L324|push_local n|push_i64 1|i64.add|pop_local n|push_local n|push_local spin|i64.gt|br_ifz L325|push_local b|push_i64 16|i64.add|push_i64 0|push_i64 2|call_builtin atomic_cas 3|push_i64 0|i64.eq|br_ifz L326|L327:|push_local b|push_i64 16|i64.add|call_builtin atomic_load 1|push_i64 2|i64.eq|br_ifz L328|push_local b|push_i64 16|i64.add|push_i64 2|call_builtin thread_wait 2|pop_local res|br L327|L328:|L326:|push_i64 0|pop_local n|L325:|br L323|L324:|push_local b|i64.load|pop_local f|push_local f|local __dfvm_f0: i64|pop_local __dfvm_f0|push_local __dfvm_f0|push_i64 0|i64.lt|br_ifz L329|push_i64 0|push_local __dfvm_f0|i64.sub|i64.load|br L330|L329:|push_local __dfvm_f0|L330:|push_local b|push_i64 8|i64.add|i64.load|push_local __dfvm_f0|push_i64 0|i64.lt|br_ifz L331|push_i64 0|push_local __dfvm_f0|i64.sub|call_ptr 3|br L332|L331:|call_ptr 2|L332:|pop_local res|push_local b|push_i64 16|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_local d|call @rt.par_lock 1|pop_local res|push_local b|push_i64 24|i64.add|push_local d|push_i64 8|i64.add|i64.load|i64.store|push_local d|push_i64 8|i64.add|push_local b|i64.store|push_local d|call @rt.par_unlock 1|pop_local res|br L321|L322:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_par >= 1 { mut r = rt(".func @rt.par_workers|ret r: i64|local d: i64|push_i64 0|pop_local d|local w: i64|push_i64 0|pop_local w|call_builtin rt_data 0|pop_local d|push_local d|push_i64 40|i64.add|call_builtin atomic_load 1|pop_local w|push_local w|push_i64 0|i64.le|br_ifz L333|call_builtin cpu_count 0|pop_local w|push_local w|push_i64 64|i64.gt|br_ifz L334|push_i64 64|pop_local w|L334:|push_local d|push_i64 40|i64.add|push_local w|call_builtin atomic_store 2|pop|L333:|push_local w|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_par >= 1 { mut r = rt(".func @rt.par_set_workers|param n: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local w: i64|push_i64 0|pop_local w|call_builtin rt_data 0|pop_local d|push_local n|pop_local w|push_local w|push_i64 256|i64.gt|br_ifz L335|push_i64 256|pop_local w|L335:|push_local w|push_i64 0|i64.lt|br_ifz L336|push_i64 0|pop_local w|L336:|push_local d|push_i64 40|i64.add|push_local w|call_builtin atomic_store 2|pop|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_par >= 1 { mut r = rt(".func @rt.par_part|param j: i64|ret r: i64|local f: i64|push_i64 0|pop_local f|local ctx: i64|push_i64 0|pop_local ctx|local s: i64|push_i64 0|pop_local s|local e: i64|push_i64 0|pop_local e|local cnt: i64|push_i64 0|pop_local cnt|local total: i64|push_i64 0|pop_local total|local res: i64|push_i64 0|pop_local res|push_local j|i64.load|pop_local f|push_local j|push_i64 8|i64.add|i64.load|pop_local ctx|push_local j|push_i64 16|i64.add|i64.load|pop_local s|push_local j|push_i64 24|i64.add|i64.load|pop_local e|push_local j|push_i64 32|i64.add|i64.load|pop_local cnt|push_local j|push_i64 40|i64.add|i64.load|pop_local total|push_local f|local __dfvm_f0: i64|pop_local __dfvm_f0|push_local __dfvm_f0|push_i64 0|i64.lt|br_ifz L337|push_i64 0|push_local __dfvm_f0|i64.sub|i64.load|br L338|L337:|push_local __dfvm_f0|L338:|push_local s|push_local e|push_local ctx|push_local __dfvm_f0|push_i64 0|i64.lt|br_ifz L339|push_i64 0|push_local __dfvm_f0|i64.sub|call_ptr 5|br L340|L339:|call_ptr 4|L340:|pop_local res|push_local cnt|push_i64 1|call_builtin atomic_add 2|push_local total|push_i64 1|i64.sub|i64.eq|br_ifz L341|push_local cnt|push_i64 8|i64.add|call_builtin atomic_load 1|push_i64 1|i64.eq|br_ifz L342|push_local cnt|push_i64 1|call_builtin thread_wake 2|pop_local res|L342:|L341:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_par >= 1 { mut r = rt(".func @rt.par_for|param n: i64|param f: i64|param ctx: i64|ret r: i64|local w: i64|push_i64 0|pop_local w|local jobs: i64|push_i64 0|pop_local jobs|local cnt: i64|push_i64 0|pop_local cnt|local j: i64|push_i64 0|pop_local j|local k: i64|push_i64 0|pop_local k|local v: i64|push_i64 0|pop_local v|local res: i64|push_i64 0|pop_local res|local spins: i64|push_i64 0|pop_local spins|local spin: i64|push_i64 0|pop_local spin|call @rt.par_workers 0|pop_local w|push_local w|push_local n|i64.gt|br_ifz L343|push_local n|pop_local w|L343:|push_local w|push_i64 1|i64.le|br_ifz L344|push_local n|push_i64 0|i64.gt|br_ifz L345|push_local f|local __dfvm_f0: i64|pop_local __dfvm_f0|push_local __dfvm_f0|push_i64 0|i64.lt|br_ifz L346|push_i64 0|push_local __dfvm_f0|i64.sub|i64.load|br L347|L346:|push_local __dfvm_f0|L347:|push_i64 0|push_local n|push_local ctx|push_local __dfvm_f0|push_i64 0|i64.lt|br_ifz L348|push_i64 0|push_local __dfvm_f0|i64.sub|call_ptr 5|br L349|L348:|call_ptr 4|L349:|pop_local res|L345:|br L350|L344:|push_local w|push_i64 48|i64.mul|push_i64 16|i64.add|call_builtin alloca 1|pop_local jobs|push_local jobs|push_local w|push_i64 48|i64.mul|i64.add|pop_local cnt|push_local cnt|push_i64 0|call_builtin atomic_store 2|pop|push_local cnt|push_i64 8|i64.add|push_i64 0|call_builtin atomic_store 2|pop|push_i64 1|pop_local k|L351:|push_local k|push_local w|i64.lt|br_ifz L352|push_local jobs|push_local k|push_i64 48|i64.mul|i64.add|pop_local j|push_local j|push_local f|i64.store|push_local j|push_i64 8|i64.add|push_local ctx|i64.store|push_local j|push_i64 16|i64.add|push_local k|push_local n|i64.mul|push_local w|i64.div|i64.store|push_local j|push_i64 24|i64.add|push_local k|push_i64 1|i64.add|push_local n|i64.mul|push_local w|i64.div|i64.store|push_local j|push_i64 32|i64.add|push_local cnt|i64.store|push_local j|push_i64 40|i64.add|push_local w|push_i64 1|i64.sub|i64.store|push_fn_name @rt.par_part|push_local j|call @rt.thread_spawn 2|pop_local res|push_local res|push_i64 0|i64.lt|br_ifz L353|push_local j|call @rt.par_part 1|pop_local res|L353:|push_local k|push_i64 1|i64.add|pop_local k|br L351|L352:|push_local f|pop_local __dfvm_f0|push_local __dfvm_f0|push_i64 0|i64.lt|br_ifz L354|push_i64 0|push_local __dfvm_f0|i64.sub|i64.load|br L355|L354:|push_local __dfvm_f0|L355:|push_i64 0|push_local n|push_local w|i64.div|push_local ctx|push_local __dfvm_f0|push_i64 0|i64.lt|br_ifz L356|push_i64 0|push_local __dfvm_f0|i64.sub|call_ptr 5|br L357|L356:|call_ptr 4|L357:|pop_local res|call @rt.par_spin 0|pop_local spin|push_i64 0|pop_local spins|push_local cnt|call_builtin atomic_load 1|pop_local v|L358:|push_local v|push_local w|push_i64 1|i64.sub|i64.lt|br_ifz L359|push_local spins|push_i64 1|i64.add|pop_local spins|push_local spins|push_local spin|i64.gt|br_ifz L360|push_local cnt|push_i64 8|i64.add|push_i64 1|call_builtin atomic_store 2|pop|push_local cnt|call_builtin atomic_load 1|pop_local v|push_local v|push_local w|push_i64 1|i64.sub|i64.lt|br_ifz L361|push_local cnt|push_local v|call_builtin thread_wait 2|pop_local res|L361:|L360:|push_local cnt|call_builtin atomic_load 1|pop_local v|br L358|L359:|L350:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_par >= 1 { mut r = rt(".func @rt.alloc_record|param size: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local n: i64|push_i64 0|pop_local n|local p: i64|push_i64 0|pop_local p|local piece: i64|push_i64 0|pop_local piece|local res: i64|push_i64 0|pop_local res|call_builtin rt_data 0|pop_local d|push_local size|push_i64 15|i64.add|push_i64 16|i64.div|push_i64 16|i64.mul|pop_local n|push_local d|push_i64 16|i64.add|call @rt.par_lock 1|pop_local res|push_local d|push_i64 24|i64.add|i64.load|pop_local p|push_local p|push_local n|i64.add|push_local d|push_i64 32|i64.add|i64.load|i64.gt|br_ifz L362|push_i64 65536|pop_local piece|push_local n|push_local piece|i64.gt|br_ifz L363|push_local n|pop_local piece|L363:|push_local piece|call_builtin os_alloc 1|pop_local p|push_local d|push_i64 32|i64.add|push_local p|push_local piece|i64.add|i64.store|L362:|push_local d|push_i64 24|i64.add|push_local p|push_local n|i64.add|i64.store|push_local d|push_i64 16|i64.add|call @rt.par_unlock 1|pop_local res|push_local p|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.alloc|param n: i64|ret r: i64|push_local n|push_i64 1|i64.ge|push_local n|push_i64 32768|i64.le|i64.and|br_ifz L364|push_local n|call @rt.heap_alloc 1|pop_local r|br L365|L364:|push_local n|call_builtin os_alloc 1|pop_local r|L365:|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.release|param p: i64|param n: i64|ret r: i64|push_local n|push_i64 1|i64.ge|push_local n|push_i64 32768|i64.le|i64.and|push_local p|push_i64 4096|i64.ge|i64.and|push_local p|push_i64 15|i64.and|push_i64 0|i64.eq|i64.and|br_ifz L366|push_local p|push_local n|call @rt.heap_free 2|pop_local r|br L367|L366:|push_local p|push_local n|call_builtin os_release 2|pop_local r|L367:|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.heap_batch|param k: i64|ret r: i64|push_i64 16|pop_local r|push_local k|push_i64 16|i64.ge|br_ifz L368|push_i64 8192|push_local k|call @rt.heap_class_size 1|i64.div|pop_local r|push_local r|push_i64 2|i64.lt|br_ifz L369|push_i64 2|pop_local r|L369:|L368:|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.heap_own|param k: i64|ret r: i64|local co: i64|push_i64 0|pop_local co|local q: i64|push_i64 0|pop_local q|local w: i64|push_i64 0|pop_local w|push_i64 0|pop_local r|push_local k|push_i64 28|i64.lt|br_ifz L370|call_builtin coro_self 0|pop_local co|push_local co|push_i64 0|i64.ne|br_ifz L371|push_local co|push_i64 56|i64.add|i64.load|pop_local q|push_local q|push_local co|push_i64 48|i64.add|i64.load|i64.sub|pop_local w|push_local w|push_i64 4096|i64.ge|br_ifz L372|push_local w|push_i64 12288|i64.lt|br_ifz L373|push_local q|push_i64 40|i64.add|i64.load|push_local k|push_i64 16|i64.mul|i64.add|pop_local r|L373:|L372:|L371:|L370:|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.heap_flush|param l: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local k: i64|push_i64 0|pop_local k|local first: i64|push_i64 0|pop_local first|local last: i64|push_i64 0|pop_local last|local j: i64|push_i64 0|pop_local j|call_builtin rt_data 0|pop_local d|L374:|push_local k|push_i64 28|i64.lt|br_ifz L375|push_local l|push_local k|push_i64 16|i64.mul|i64.add|i64.load|pop_local first|push_local first|push_i64 0|i64.ne|br_ifz L376|push_local first|pop_local last|L377:|push_local last|i64.load|push_i64 0|i64.ne|br_ifz L378|push_local last|i64.load|pop_local last|br L377|L378:|push_local d|push_i64 48|i64.add|call @rt.par_lock 1|pop_local j|push_local last|push_local d|push_i64 320|i64.add|push_local k|push_i64 8|i64.mul|i64.add|i64.load|i64.store|push_local d|push_i64 320|i64.add|push_local k|push_i64 8|i64.mul|i64.add|push_local first|i64.store|push_local d|push_i64 48|i64.add|call @rt.par_unlock 1|pop_local j|push_local l|push_local k|push_i64 16|i64.mul|i64.add|push_i64 0|i64.store|push_local l|push_local k|push_i64 16|i64.mul|i64.add|push_i64 8|i64.add|push_i64 0|i64.store|L376:|push_local k|push_i64 1|i64.add|pop_local k|br L374|L375:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.heap_class|param n: i64|ret r: i64|local base: i64|push_i64 0|pop_local base|local k: i64|push_i64 0|pop_local k|push_local n|push_i64 128|i64.le|br_ifz L379|push_local n|push_i64 15|i64.add|push_i64 16|i64.div|push_i64 1|i64.sub|pop_local k|br L380|L379:|push_i64 128|pop_local base|push_i64 8|pop_local k|L381:|push_local n|push_local base|push_i64 2|i64.mul|i64.gt|br_ifz L382|push_local base|push_i64 2|i64.mul|pop_local base|push_local k|push_i64 4|i64.add|pop_local k|br L381|L382:|push_local k|push_local n|push_local base|i64.sub|push_local base|push_i64 4|i64.div|i64.add|push_i64 1|i64.sub|push_local base|push_i64 4|i64.div|i64.div|i64.add|push_i64 1|i64.sub|pop_local k|L380:|push_local k|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.heap_class_size|param k: i64|ret r: i64|local base: i64|push_i64 0|pop_local base|push_local k|push_i64 8|i64.lt|br_ifz L383|push_local k|push_i64 1|i64.add|push_i64 16|i64.mul|pop_local r|br L384|L383:|push_i64 128|push_local k|push_i64 8|i64.sub|push_i64 4|i64.div|i64.shl|pop_local base|push_local base|push_local k|push_i64 8|i64.sub|push_i64 4|i64.rem|push_i64 1|i64.add|push_local base|push_i64 4|i64.div|i64.mul|i64.add|pop_local r|L384:|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.heap_zero|param p: i64|param n: i64|ret r: i64|local q: i64|push_i64 0|pop_local q|local end: i64|push_i64 0|pop_local end|push_local p|pop_local q|push_local p|push_local n|i64.add|pop_local end|L385:|push_local q|push_local end|i64.lt|br_ifz L386|push_local q|push_i64 0|i64.store|push_local q|push_i64 8|i64.add|push_i64 0|i64.store|push_local q|push_i64 16|i64.add|pop_local q|br L385|L386:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.heap_alloc|param n: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local k: i64|push_i64 0|pop_local k|local size: i64|push_i64 0|pop_local size|local p: i64|push_i64 0|pop_local p|local left: i64|push_i64 0|pop_local left|local j: i64|push_i64 0|pop_local j|local own: i64|push_i64 0|pop_local own|local q: i64|push_i64 0|pop_local q|call_builtin rt_data 0|pop_local d|push_local n|push_i64 0|i64.le|br_ifz L387|push_i64 1|pop_local n|L387:|push_local n|push_i64 32768|i64.gt|br_ifz L388|push_local n|call_builtin os_alloc 1|pop_local p|br L389|L388:|push_local n|call @rt.heap_class 1|pop_local k|push_local k|call @rt.heap_class_size 1|pop_local size|push_local k|call @rt.heap_own 1|pop_local own|push_local own|push_i64 0|i64.ne|br_ifz L390|push_local own|i64.load|push_i64 0|i64.eq|br_ifz L391|push_local d|push_i64 48|i64.add|call @rt.par_lock 1|pop_local j|push_local k|call @rt.heap_batch 1|pop_local left|L392:|push_local left|push_i64 0|i64.gt|br_ifz L393|push_local d|push_i64 320|i64.add|push_local k|push_i64 8|i64.mul|i64.add|i64.load|pop_local q|push_local q|push_i64 0|i64.ne|br_ifz L394|push_local d|push_i64 320|i64.add|push_local k|push_i64 8|i64.mul|i64.add|push_local q|i64.load|i64.store|br L395|L394:|push_local d|push_i64 264|i64.add|i64.load|pop_local q|push_local d|push_i64 272|i64.add|i64.load|push_local q|i64.sub|push_local size|i64.ge|br_ifz L396|push_local d|push_i64 264|i64.add|push_local q|push_local size|i64.add|i64.store|br L397|L396:|push_i64 0|pop_local q|L397:|L395:|push_local q|push_i64 0|i64.ne|br_ifz L398|push_local q|push_local own|i64.load|i64.store|push_local own|push_local q|i64.store|push_local own|push_i64 8|i64.add|push_local own|push_i64 8|i64.add|i64.load|push_i64 1|i64.add|i64.store|push_local left|push_i64 1|i64.sub|pop_local left|br L399|L398:|push_i64 0|pop_local left|L399:|br L392|L393:|push_local d|push_i64 48|i64.add|call @rt.par_unlock 1|pop_local j|L391:|push_local own|i64.load|pop_local p|push_local p|push_i64 0|i64.ne|br_ifz L400|push_local own|push_local p|i64.load|i64.store|push_local own|push_i64 8|i64.add|push_local own|push_i64 8|i64.add|i64.load|push_i64 1|i64.sub|i64.store|L400:|L390:|L389:|push_local n|push_i64 32768|i64.le|push_local p|push_i64 0|i64.eq|i64.and|br_ifz L401|push_local d|push_i64 48|i64.add|call @rt.par_lock 1|pop_local j|push_local d|push_i64 320|i64.add|push_local k|push_i64 8|i64.mul|i64.add|i64.load|pop_local p|push_local p|push_i64 0|i64.ne|br_ifz L402|push_local d|push_i64 320|i64.add|push_local k|push_i64 8|i64.mul|i64.add|push_local p|i64.load|i64.store|br L403|L402:|push_local d|push_i64 264|i64.add|i64.load|pop_local p|push_local d|push_i64 272|i64.add|i64.load|push_local p|i64.sub|pop_local left|push_local left|push_local size|i64.lt|br_ifz L404|L405:|push_local left|push_i64 16|i64.ge|br_ifz L406|push_local left|call @rt.heap_class 1|pop_local j|push_local j|call @rt.heap_class_size 1|push_local left|i64.gt|br_ifz L407|push_local j|push_i64 1|i64.sub|pop_local j|L407:|push_local p|push_local d|push_i64 320|i64.add|push_local j|push_i64 8|i64.mul|i64.add|i64.load|i64.store|push_local d|push_i64 320|i64.add|push_local j|push_i64 8|i64.mul|i64.add|push_local p|i64.store|push_local p|push_local j|call @rt.heap_class_size 1|i64.add|pop_local p|push_local left|push_local j|call @rt.heap_class_size 1|i64.sub|pop_local left|br L405|L406:|push_i64 65536|call_builtin os_alloc 1|pop_local p|push_local p|push_i64 0|i64.gt|br_ifz L408|push_local d|push_i64 272|i64.add|push_local p|push_i64 65536|i64.add|i64.store|br L409|L408:|push_local d|push_i64 272|i64.add|push_i64 0|i64.store|L409:|L404:|push_local p|push_i64 0|i64.gt|br_ifz L410|push_local d|push_i64 264|i64.add|push_local p|push_local size|i64.add|i64.store|br L411|L410:|push_local d|push_i64 264|i64.add|push_i64 0|i64.store|L411:|L403:|push_local d|push_i64 48|i64.add|call @rt.par_unlock 1|pop_local j|L401:|push_local p|push_i64 0|i64.lt|br_ifz L412|push_i64 0|pop_local p|L412:|push_local p|push_i64 0|i64.ne|br_ifz L413|push_local n|push_i64 32768|i64.le|br_ifz L414|push_local p|push_local n|push_i64 15|i64.add|push_i64 0|push_i64 16|i64.sub|i64.and|call @rt.heap_zero 2|pop_local j|L414:|L413:|push_local p|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.heap_free|param p: i64|param n: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local k: i64|push_i64 0|pop_local k|local l: i64|push_i64 0|pop_local l|local j: i64|push_i64 0|pop_local j|local own: i64|push_i64 0|pop_local own|local last: i64|push_i64 0|pop_local last|local c: i64|push_i64 0|pop_local c|local b: i64|push_i64 0|pop_local b|push_local p|push_i64 0|i64.ne|br_ifz L415|push_local n|push_i64 0|i64.le|br_ifz L416|push_i64 1|pop_local n|L416:|push_local n|push_i64 32768|i64.gt|br_ifz L417|push_local p|push_local n|call_builtin os_release 2|pop_local j|br L418|L417:|call_builtin rt_data 0|pop_local d|push_local n|call @rt.heap_class 1|pop_local k|push_local d|push_i64 320|i64.add|push_local k|push_i64 8|i64.mul|i64.add|pop_local l|push_local k|call @rt.heap_own 1|pop_local own|push_local own|push_i64 0|i64.ne|br_ifz L419|push_local p|push_local own|i64.load|i64.store|push_local own|push_local p|i64.store|push_local own|push_i64 8|i64.add|i64.load|push_i64 1|i64.add|pop_local c|push_local own|push_i64 8|i64.add|push_local c|i64.store|push_i64 16|pop_local b|push_local k|push_i64 16|i64.ge|br_ifz L420|push_local k|call @rt.heap_batch 1|pop_local b|L420:|push_local c|push_i64 3|push_local b|i64.mul|i64.gt|br_ifz L421|push_local p|pop_local last|push_i64 1|pop_local j|L422:|push_local j|push_i64 2|push_local b|i64.mul|i64.lt|br_ifz L423|push_local last|i64.load|pop_local last|push_local j|push_i64 1|i64.add|pop_local j|br L422|L423:|push_local own|push_local last|i64.load|i64.store|push_local own|push_i64 8|i64.add|push_local c|push_i64 2|push_local b|i64.mul|i64.sub|i64.store|push_local d|push_i64 48|i64.add|call @rt.par_lock 1|pop_local j|push_local last|push_local l|i64.load|i64.store|push_local l|push_local p|i64.store|push_local d|push_i64 48|i64.add|call @rt.par_unlock 1|pop_local j|L421:|br L424|L419:|push_local d|push_i64 48|i64.add|call @rt.par_lock 1|pop_local j|push_local p|push_local l|i64.load|i64.store|push_local l|push_local p|i64.store|push_local d|push_i64 48|i64.add|call @rt.par_unlock 1|pop_local j|L424:|L418:|L415:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.arena_new|ret r: i64|local a: i64|push_i64 0|pop_local a|push_i64 256|call @rt.heap_alloc 1|pop_local a|push_local a|push_i64 0|i64.gt|br_ifz L425|push_local a|push_local a|push_i64 32|i64.add|i64.store|push_local a|push_i64 8|i64.add|push_local a|push_i64 256|i64.add|i64.store|push_local a|push_i64 24|i64.add|push_i64 256|i64.store|L425:|push_local a|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.arena_chunk|param a: i64|param n: i64|ret r: i64|local c: i64|push_i64 0|pop_local c|push_local n|call @rt.alloc 1|pop_local c|push_local c|push_i64 0|i64.gt|br_ifz L426|push_local c|push_local a|push_i64 16|i64.add|i64.load|i64.store|push_local c|push_i64 8|i64.add|push_local n|i64.store|push_local a|push_i64 16|i64.add|push_local c|i64.store|br L427|L426:|push_i64 0|pop_local c|L427:|push_local c|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.arena_take|param a: i64|param n: i64|ret r: i64|local m: i64|push_i64 0|pop_local m|local p: i64|push_i64 0|pop_local p|local c: i64|push_i64 0|pop_local c|local size: i64|push_i64 0|pop_local size|push_local n|push_i64 15|i64.add|push_i64 16|i64.neg|i64.and|pop_local m|push_local m|push_i64 16|i64.lt|br_ifz L428|push_i64 16|pop_local m|L428:|push_local a|i64.load|pop_local p|push_local p|push_local m|i64.add|push_local a|push_i64 8|i64.add|i64.load|i64.le|br_ifz L429|push_local a|push_local p|push_local m|i64.add|i64.store|push_local p|pop_local r|br L430|L429:|push_i64 0|pop_local r|push_local m|push_i64 16384|i64.gt|br_ifz L431|push_local a|push_local m|push_i64 16|i64.add|call @rt.arena_chunk 2|pop_local c|push_local c|push_i64 0|i64.gt|br_ifz L432|push_local c|push_i64 16|i64.add|pop_local r|L432:|br L433|L431:|push_local a|push_i64 24|i64.add|i64.load|push_i64 2|i64.mul|pop_local size|L434:|push_local size|push_local m|push_i64 16|i64.add|i64.lt|br_ifz L435|push_local size|push_i64 2|i64.mul|pop_local size|br L434|L435:|push_local size|push_i64 65536|i64.gt|br_ifz L436|push_i64 65536|pop_local size|L436:|push_local a|push_local size|call @rt.arena_chunk 2|pop_local c|push_local c|push_i64 0|i64.gt|br_ifz L437|push_local a|push_i64 24|i64.add|push_local size|i64.store|push_local a|push_local c|push_i64 16|i64.add|push_local m|i64.add|i64.store|push_local a|push_i64 8|i64.add|push_local c|push_local size|i64.add|i64.store|push_local c|push_i64 16|i64.add|pop_local r|L437:|L433:|L430:|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.arena_free|param a: i64|ret r: i64|local c: i64|push_i64 0|pop_local c|local next: i64|push_i64 0|pop_local next|local e: i64|push_i64 0|pop_local e|push_local a|push_i64 0|i64.gt|br_ifz L438|push_local a|push_i64 16|i64.add|i64.load|pop_local c|L439:|push_local c|push_i64 0|i64.ne|br_ifz L440|push_local c|i64.load|pop_local next|push_local c|push_local c|push_i64 8|i64.add|i64.load|call @rt.release 2|pop_local e|push_local next|pop_local c|br L439|L440:|push_local a|push_i64 256|call @rt.heap_free 2|pop_local e|L438:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_heap >= 1 { mut r = rt(".func @rt.arena_str|param s: i64|param a: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local p: i64|push_i64 0|pop_local p|local i: i64|push_i64 0|pop_local i|local e: i64|push_i64 0|pop_local e|push_local s|pop_local r|push_local s|push_i64 0|i64.gt|push_local a|push_i64 0|i64.gt|i64.and|br_ifz L441|L442:|push_local s|push_local n|i64.add|i64.load8_u|push_i64 0|i64.ne|br_ifz L443|push_local n|push_i64 1|i64.add|pop_local n|br L442|L443:|push_local a|push_local n|push_i64 1|i64.add|call @rt.arena_take 2|pop_local p|push_local p|push_i64 0|i64.gt|br_ifz L444|L445:|push_local i|push_local n|i64.le|br_ifz L446|push_local p|push_local i|i64.add|push_local s|push_local i|i64.add|i64.load|i64.store|push_local i|push_i64 8|i64.add|pop_local i|br L445|L446:|push_local s|push_local n|push_i64 1|i64.add|call @rt.release 2|pop_local e|push_local p|pop_local r|L444:|L441:|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_set|param p: i64|param v: i64|ret r: i64|push_local p|push_i64 2|i64.store|push_local p|push_i64 8|i64.add|push_local v|push_i64 4294967295|i64.and|i64.store|push_local p|push_i64 16|i64.add|push_local v|push_i64 32|i64.shr|push_i64 4294967295|i64.and|i64.store|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_mul|param p: i64|param k: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local i: i64|push_i64 0|pop_local i|local c: i64|push_i64 0|pop_local c|push_local p|i64.load|pop_local n|push_i64 1|pop_local i|L447:|push_local i|push_local n|i64.le|br_ifz L448|push_local c|push_local p|push_local i|push_i64 8|i64.mul|i64.add|i64.load|push_local k|i64.mul|i64.add|pop_local c|push_local p|push_local i|push_i64 8|i64.mul|i64.add|push_local c|push_i64 4294967295|i64.and|i64.store|push_local c|push_i64 32|i64.shr|pop_local c|push_local i|push_i64 1|i64.add|pop_local i|br L447|L448:|push_local c|push_i64 0|i64.ne|br_ifz L449|push_local p|push_local i|push_i64 8|i64.mul|i64.add|push_local c|i64.store|push_local p|push_local n|push_i64 1|i64.add|i64.store|L449:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_pow10|param p: i64|param k: i64|ret r: i64|L450:|push_local k|push_i64 9|i64.ge|br_ifz L451|push_local p|push_i64 1000000000|call @rt.num_mul 2|pop_local r|push_local k|push_i64 9|i64.sub|pop_local k|br L450|L451:|L452:|push_local k|push_i64 0|i64.gt|br_ifz L453|push_local p|push_i64 10|call @rt.num_mul 2|pop_local r|push_local k|push_i64 1|i64.sub|pop_local k|br L452|L453:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_shl|param p: i64|param k: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local i: i64|push_i64 0|pop_local i|local w: i64|push_i64 0|pop_local w|push_local k|push_i64 5|i64.shr|pop_local w|push_local w|push_i64 0|i64.gt|br_ifz L454|push_local p|i64.load|pop_local n|push_local n|pop_local i|L455:|push_local i|push_i64 0|i64.gt|br_ifz L456|push_local p|push_local i|push_local w|i64.add|push_i64 8|i64.mul|i64.add|push_local p|push_local i|push_i64 8|i64.mul|i64.add|i64.load|i64.store|push_local i|push_i64 1|i64.sub|pop_local i|br L455|L456:|L457:|push_local i|push_local w|i64.lt|br_ifz L458|push_local i|push_i64 1|i64.add|pop_local i|push_local p|push_local i|push_i64 8|i64.mul|i64.add|push_i64 0|i64.store|br L457|L458:|push_local p|push_local n|push_local w|i64.add|i64.store|L454:|push_local k|push_i64 31|i64.and|push_i64 0|i64.gt|br_ifz L459|push_local k|push_i64 31|i64.and|pop_local w|push_local w|push_i64 30|i64.gt|br_ifz L460|push_local p|push_i64 2|call @rt.num_mul 2|pop_local r|push_local w|push_i64 1|i64.sub|pop_local w|L460:|push_local p|push_i64 1|push_local w|i64.shl|call @rt.num_mul 2|pop_local r|L459:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_cmp|param a: i64|param m: i64|param b: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local i: i64|push_i64 0|pop_local i|local c: i64|push_i64 0|pop_local c|local d: i64|push_i64 0|pop_local d|push_local b|i64.load|pop_local n|push_local a|i64.load|push_local n|i64.gt|br_ifz L461|push_local a|i64.load|pop_local n|L461:|push_local m|push_i64 0|i64.ne|br_ifz L462|push_local m|i64.load|push_local n|i64.gt|br_ifz L463|push_local m|i64.load|pop_local n|L463:|L462:|push_i64 0|pop_local r|push_i64 1|pop_local i|L464:|push_local i|push_local n|i64.le|br_ifz L465|push_local c|pop_local d|push_local i|push_local a|i64.load|i64.le|br_ifz L466|push_local d|push_local a|push_local i|push_i64 8|i64.mul|i64.add|i64.load|i64.add|pop_local d|L466:|push_local m|push_i64 0|i64.ne|br_ifz L467|push_local i|push_local m|i64.load|i64.le|br_ifz L468|push_local d|push_local m|push_local i|push_i64 8|i64.mul|i64.add|i64.load|i64.add|pop_local d|L468:|L467:|push_local d|push_i64 32|i64.shr|pop_local c|push_local d|push_i64 4294967295|i64.and|pop_local d|push_local i|push_local b|i64.load|i64.le|br_ifz L469|push_local d|push_local b|push_local i|push_i64 8|i64.mul|i64.add|i64.load|i64.sub|pop_local d|L469:|push_local d|push_i64 0|i64.lt|br_ifz L470|push_i64 0|push_i64 1|i64.sub|pop_local r|L470:|push_local d|push_i64 0|i64.gt|br_ifz L471|push_i64 1|pop_local r|L471:|push_local i|push_i64 1|i64.add|pop_local i|br L464|L465:|push_local c|push_i64 0|i64.gt|br_ifz L472|push_i64 1|pop_local r|L472:|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_sub|param a: i64|param b: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local i: i64|push_i64 0|pop_local i|local c: i64|push_i64 0|pop_local c|push_local a|i64.load|pop_local n|push_i64 1|pop_local i|L473:|push_local i|push_local n|i64.le|br_ifz L474|push_local c|push_local a|push_local i|push_i64 8|i64.mul|i64.add|i64.load|i64.add|pop_local c|push_local i|push_local b|i64.load|i64.le|br_ifz L475|push_local c|push_local b|push_local i|push_i64 8|i64.mul|i64.add|i64.load|i64.sub|pop_local c|L475:|push_local a|push_local i|push_i64 8|i64.mul|i64.add|push_local c|push_i64 4294967295|i64.and|i64.store|push_local c|push_i64 32|i64.shr|pop_local c|push_local i|push_i64 1|i64.add|pop_local i|br L473|L474:|L476:|push_local n|push_i64 1|i64.gt|local __dfvm_sc: i64|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L477|push_local a|push_local n|push_i64 8|i64.mul|i64.add|i64.load|push_i64 0|i64.eq|pop_local __dfvm_sc|L477:|push_local __dfvm_sc|br_ifz L478|push_local n|push_i64 1|i64.sub|pop_local n|br L476|L478:|push_local a|push_local n|i64.store|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_whole|param p: i64|param v: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local q: i64|push_i64 0|pop_local q|local i: i64|push_i64 0|pop_local i|push_i64 1|pop_local n|push_local v|push_i64 1|i64.shr|push_i64 9223372036854775807|i64.and|push_i64 5|i64.div|pop_local q|L479:|push_local q|push_i64 0|i64.ne|br_ifz L480|push_local n|push_i64 1|i64.add|pop_local n|push_local q|push_i64 10|i64.div|pop_local q|br L479|L480:|push_local n|pop_local i|L481:|push_local i|push_i64 0|i64.gt|br_ifz L482|push_local i|push_i64 1|i64.sub|pop_local i|push_local v|push_i64 1|i64.shr|push_i64 9223372036854775807|i64.and|push_i64 5|i64.div|pop_local q|push_local p|push_local i|i64.add|push_i64 48|push_local v|i64.add|push_local q|push_i64 10|i64.mul|i64.sub|i64.store8|push_local q|pop_local v|br L481|L482:|push_local n|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_digits|param p: i64|param w: i64|param m: i64|param e: i64|param near: i64|ret r: i64|local a: i64|push_i64 0|pop_local a|local s: i64|push_i64 0|pop_local s|local up: i64|push_i64 0|pop_local up|local dn: i64|push_i64 0|pop_local dn|local k: i64|push_i64 0|pop_local k|local n: i64|push_i64 0|pop_local n|local d: i64|push_i64 0|pop_local d|local even: i64|push_i64 0|pop_local even|local lo: i64|push_i64 0|pop_local lo|local hi: i64|push_i64 0|pop_local hi|local b: i64|push_i64 0|pop_local b|push_local w|push_i64 8|i64.add|pop_local a|push_local w|push_i64 352|i64.add|pop_local s|push_local w|push_i64 696|i64.add|pop_local up|push_local w|push_i64 1040|i64.add|pop_local dn|push_local a|push_local m|call @rt.num_set 2|pop_local r|push_local s|push_i64 1|call @rt.num_set 2|pop_local r|push_local up|push_i64 1|call @rt.num_set 2|pop_local r|push_local dn|push_i64 1|call @rt.num_set 2|pop_local r|push_local e|push_i64 0|i64.ge|br_ifz L483|push_local a|push_local e|push_i64 1|i64.add|push_local near|i64.add|call @rt.num_shl 2|pop_local r|push_local s|push_i64 1|push_local near|i64.add|call @rt.num_shl 2|pop_local r|push_local up|push_local e|push_local near|i64.add|call @rt.num_shl 2|pop_local r|push_local dn|push_local e|call @rt.num_shl 2|pop_local r|br L484|L483:|push_local a|push_i64 1|push_local near|i64.add|call @rt.num_shl 2|pop_local r|push_local s|push_i64 1|push_local near|i64.add|push_local e|i64.sub|call @rt.num_shl 2|pop_local r|push_local up|push_local near|call @rt.num_shl 2|pop_local r|L484:|push_i64 1|push_local m|push_i64 1|i64.and|i64.sub|pop_local even|push_i64 0|pop_local b|push_local m|pop_local k|L485:|push_local k|push_i64 0|i64.gt|br_ifz L486|push_local b|push_i64 1|i64.add|pop_local b|push_local k|push_i64 1|i64.shr|pop_local k|br L485|L486:|push_local e|push_local b|i64.add|push_i64 1|i64.sub|push_i64 1233|i64.mul|push_i64 12|i64.shr|pop_local k|push_local k|push_i64 0|i64.ge|br_ifz L487|push_local s|push_local k|call @rt.num_pow10 2|pop_local r|br L488|L487:|push_local a|push_i64 0|push_local k|i64.sub|call @rt.num_pow10 2|pop_local r|push_local up|push_i64 0|push_local k|i64.sub|call @rt.num_pow10 2|pop_local r|push_local dn|push_i64 0|push_local k|i64.sub|call @rt.num_pow10 2|pop_local r|L488:|L489:|push_local a|push_local up|push_local s|call @rt.num_cmp 3|push_local even|i64.add|push_i64 0|i64.gt|br_ifz L490|push_local s|push_i64 10|call @rt.num_mul 2|pop_local r|push_local k|push_i64 1|i64.add|pop_local k|br L489|L490:|push_i64 0|pop_local n|push_i64 0|pop_local lo|push_i64 0|pop_local hi|L491:|push_local lo|push_local hi|i64.add|push_i64 0|i64.eq|br_ifz L492|push_local a|push_i64 10|call @rt.num_mul 2|pop_local r|push_local up|push_i64 10|call @rt.num_mul 2|pop_local r|push_local dn|push_i64 10|call @rt.num_mul 2|pop_local r|push_i64 0|pop_local d|L493:|push_local a|push_i64 0|push_local s|call @rt.num_cmp 3|push_i64 0|i64.ge|br_ifz L494|push_local a|push_local s|call @rt.num_sub 2|pop_local r|push_local d|push_i64 1|i64.add|pop_local d|br L493|L494:|push_local a|push_i64 0|push_local dn|call @rt.num_cmp 3|push_local even|i64.lt|br_ifz L495|push_i64 1|pop_local lo|L495:|push_local a|push_local up|push_local s|call @rt.num_cmp 3|push_local even|i64.add|push_i64 0|i64.gt|br_ifz L496|push_i64 1|pop_local hi|L496:|push_local hi|push_i64 1|i64.eq|br_ifz L497|push_local lo|push_i64 1|i64.eq|br_ifz L498|push_local a|push_local a|push_local s|call @rt.num_cmp 3|push_local d|push_i64 1|i64.and|i64.add|push_i64 0|i64.gt|br_ifz L499|push_local d|push_i64 1|i64.add|pop_local d|L499:|br L500|L498:|push_local d|push_i64 1|i64.add|pop_local d|L500:|L497:|push_local p|push_local n|i64.add|push_i64 48|push_local d|i64.add|i64.store8|push_local n|push_i64 1|i64.add|pop_local n|br L491|L492:|push_local w|push_local k|i64.store|push_local n|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_text|param buf: i64|param v: i64|param kind: i64|ret r: i64|local p: i64|push_i64 0|pop_local p|local m: i64|push_i64 0|pop_local m|local e: i64|push_i64 0|pop_local e|local t: i64|push_i64 0|pop_local t|local n: i64|push_i64 0|pop_local n|local k: i64|push_i64 0|pop_local k|local i: i64|push_i64 0|pop_local i|local low: i64|push_i64 0|pop_local low|local near: i64|push_i64 0|pop_local near|push_local kind|push_i64 0|i64.eq|br_ifz L501|push_local buf|push_local v|call @rt.num_whole 2|pop_local r|br L502|L501:|push_local buf|pop_local p|push_local v|push_i64 0|i64.lt|br_ifz L503|push_local p|push_i64 0|i64.add|push_i64 45|i64.store8|push_local p|push_i64 1|i64.add|pop_local p|L503:|push_local v|push_i64 4503599627370495|i64.and|pop_local m|push_local v|push_i64 52|i64.shr|push_i64 2047|i64.and|pop_local e|push_local e|push_i64 2047|i64.eq|br_ifz L504|push_local m|push_i64 0|i64.eq|br_ifz L505|push_local p|push_i64 0|i64.add|push_i64 105|i64.store8|push_local p|push_i64 1|i64.add|push_i64 110|i64.store8|push_local p|push_i64 2|i64.add|push_i64 102|i64.store8|br L506|L505:|push_local buf|pop_local p|push_local p|push_i64 0|i64.add|push_i64 78|i64.store8|push_local p|push_i64 1|i64.add|push_i64 97|i64.store8|push_local p|push_i64 2|i64.add|push_i64 78|i64.store8|L506:|push_local p|push_i64 3|i64.add|pop_local p|br L507|L504:|push_local e|push_i64 0|i64.eq|br_ifz L508|push_i64 1|pop_local e|br L509|L508:|push_local m|push_i64 4503599627370496|i64.or|pop_local m|L509:|push_local e|push_i64 1075|i64.sub|pop_local e|push_i64 0|push_i64 1074|i64.sub|pop_local low|push_i64 52|pop_local n|push_local kind|push_i64 2|i64.eq|br_ifz L510|push_i64 0|push_i64 149|i64.sub|pop_local low|push_i64 23|pop_local n|L510:|push_local m|push_i64 0|i64.eq|br_ifz L511|push_local low|pop_local e|L511:|L512:|push_local e|push_local low|i64.lt|local __dfvm_sc: i64|pop_local __dfvm_sc|push_local __dfvm_sc|br_if L513|push_local m|push_i64 1|push_local n|push_i64 1|i64.add|i64.shl|i64.ge|pop_local __dfvm_sc|L513:|push_local __dfvm_sc|br_ifz L514|push_local m|push_i64 1|i64.shr|pop_local m|push_local e|push_i64 1|i64.add|pop_local e|br L512|L514:|push_local m|push_i64 1|push_local n|i64.shl|i64.eq|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L515|push_local e|push_local low|i64.gt|pop_local __dfvm_sc|L515:|push_local __dfvm_sc|br_ifz L516|push_i64 1|pop_local near|L516:|push_local buf|push_i64 32|i64.add|pop_local t|push_local e|push_i64 0|i64.le|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L517|push_local e|push_i64 0|push_i64 52|i64.sub|i64.ge|pop_local __dfvm_sc|L517:|push_local __dfvm_sc|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L518|push_local m|push_i64 1|push_i64 0|push_local e|i64.sub|i64.shl|push_i64 1|i64.sub|i64.and|push_i64 0|i64.eq|pop_local __dfvm_sc|L518:|push_local __dfvm_sc|br_ifz L519|push_local t|push_local m|push_i64 0|push_local e|i64.sub|i64.shr|call @rt.num_whole 2|pop_local n|push_local n|pop_local k|L520:|push_local n|push_i64 1|i64.gt|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L521|push_local t|push_local n|push_i64 1|i64.sub|i64.add|i64.load8_u|push_i64 48|i64.eq|pop_local __dfvm_sc|L521:|push_local __dfvm_sc|br_ifz L522|push_local n|push_i64 1|i64.sub|pop_local n|br L520|L522:|br L523|L519:|push_local m|push_i64 0|i64.eq|br_ifz L524|push_local t|push_i64 0|i64.add|push_i64 48|i64.store8|push_i64 1|pop_local n|push_i64 1|pop_local k|br L525|L524:|push_local t|push_local buf|push_i64 64|i64.add|push_local m|push_local e|push_local near|call @rt.num_digits 5|pop_local n|push_local buf|push_i64 64|i64.add|i64.load|pop_local k|L525:|L523:|push_local k|push_i64 0|push_i64 5|i64.sub|i64.gt|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L526|push_local k|push_i64 16|i64.le|pop_local __dfvm_sc|L526:|push_local __dfvm_sc|br_ifz L527|push_local k|pop_local i|push_local i|push_i64 0|i64.le|br_ifz L528|push_local p|push_i64 0|i64.add|push_i64 48|i64.store8|push_local p|push_i64 1|i64.add|push_i64 46|i64.store8|push_local p|push_i64 2|i64.add|pop_local p|L529:|push_local i|push_i64 0|i64.lt|br_ifz L530|push_local p|push_i64 0|i64.add|push_i64 48|i64.store8|push_local p|push_i64 1|i64.add|pop_local p|push_local i|push_i64 1|i64.add|pop_local i|br L529|L530:|push_i64 0|push_i64 1|i64.sub|pop_local k|L528:|push_i64 0|pop_local i|L531:|push_local i|push_local n|i64.lt|pop_local __dfvm_sc|push_local __dfvm_sc|br_if L532|push_local i|push_local k|i64.lt|pop_local __dfvm_sc|L532:|push_local __dfvm_sc|br_ifz L533|push_local i|push_local k|i64.eq|br_ifz L534|push_local p|push_i64 0|i64.add|push_i64 46|i64.store8|push_local p|push_i64 1|i64.add|pop_local p|L534:|push_local i|push_local n|i64.lt|br_ifz L535|push_local p|push_i64 0|i64.add|push_local t|push_local i|i64.add|i64.load8_u|i64.store8|br L536|L535:|push_local p|push_i64 0|i64.add|push_i64 48|i64.store8|L536:|push_local p|push_i64 1|i64.add|pop_local p|push_local i|push_i64 1|i64.add|pop_local i|br L531|L533:|push_local k|push_local n|i64.ge|br_ifz L537|push_local p|push_i64 0|i64.add|push_i64 46|i64.store8|push_local p|push_i64 1|i64.add|push_i64 48|i64.store8|push_local p|push_i64 2|i64.add|pop_local p|L537:|br L538|L527:|push_i64 0|pop_local i|L539:|push_local i|push_local n|i64.lt|br_ifz L540|push_local i|push_i64 1|i64.eq|br_ifz L541|push_local p|push_i64 0|i64.add|push_i64 46|i64.store8|push_local p|push_i64 1|i64.add|pop_local p|L541:|push_local p|push_i64 0|i64.add|push_local t|push_local i|i64.add|i64.load8_u|i64.store8|push_local p|push_i64 1|i64.add|pop_local p|push_local i|push_i64 1|i64.add|pop_local i|br L539|L540:|push_local p|push_i64 0|i64.add|push_i64 101|i64.store8|push_local p|push_i64 1|i64.add|pop_local p|push_local k|push_i64 1|i64.sub|pop_local k|push_local k|push_i64 0|i64.lt|br_ifz L542|push_local p|push_i64 0|i64.add|push_i64 45|i64.store8|push_local p|push_i64 1|i64.add|pop_local p|push_i64 0|push_local k|i64.sub|pop_local k|L542:|push_local p|push_local p|push_local k|call @rt.num_whole 2|i64.add|pop_local p|L538:|L507:|push_local p|push_local buf|i64.sub|pop_local r|L502:|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.print_num|param v: i64|param kind: i64|ret r: i64|local buf: i64|push_i64 0|pop_local buf|local n: i64|push_i64 0|pop_local n|push_i64 1456|call_builtin alloca 1|pop_local buf|push_local buf|push_local v|push_local kind|push_i64 3|i64.and|call @rt.num_text 3|pop_local n|push_local kind|push_i64 4|i64.ge|br_ifz L543|push_local buf|push_local n|i64.add|push_i64 10|i64.store8|push_local n|push_i64 1|i64.add|pop_local n|L543:|push_i64 1|push_local buf|push_local n|call_builtin os_write 3|pop_local n|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.num_str|param v: i64|param kind: i64|ret r: i64|local buf: i64|push_i64 0|pop_local buf|local n: i64|push_i64 0|pop_local n|local i: i64|push_i64 0|pop_local i|local p: i64|push_i64 0|pop_local p|push_i64 1456|call_builtin alloca 1|pop_local buf|push_local buf|push_local v|push_local kind|call @rt.num_text 3|pop_local n|push_local n|push_i64 1|i64.add|call @rt.heap_alloc 1|pop_local p|L544:|push_local i|push_local n|i64.lt|br_ifz L545|push_local p|push_local i|i64.add|push_local buf|push_local i|i64.add|i64.load8_u|i64.store8|push_local i|push_i64 1|i64.add|pop_local i|br L544|L545:|push_local p|push_local n|i64.add|push_i64 0|i64.store8|push_local p|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.str_fmt_u64|param v: i64|ret r: i64|push_local v|push_i64 0|call @rt.num_str 2|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.str_fmt_f64|param v: i64|ret r: i64|push_local v|push_i64 1|call @rt.num_str 2|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.str_fmt_f32|param v: i64|ret r: i64|push_local v|push_i64 2|call @rt.num_str 2|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.u2f|param v: i64|ret r: i64|push_local v|push_i64 0|i64.ge|br_ifz L546|push_local v|call_builtin i2f 1|pop_local r|br L547|L546:|push_local v|push_i64 1|i64.shr|push_i64 9223372036854775807|i64.and|push_local v|push_i64 1|i64.and|i64.or|call_builtin i2f 1|pop_local r|push_local r|push_local r|call_builtin fadd 2|pop_local r|L547:|push_local r|ret|.endfunc") }
    if g_rtl_num >= 1 { mut r = rt(".func @rt.f2u|param x: i64|ret r: i64|local half: i64|push_i64 0|pop_local half|push_i64 4890909195324358656|pop_local half|push_i64 0|pop_local r|push_local x|push_local half|call_builtin fge 2|br_ifz L548|push_i64 0|push_i64 1|i64.sub|pop_local r|push_local x|push_local half|push_i64 4611686018427387904|call_builtin fmul 2|call_builtin flt 2|br_ifz L549|push_local x|push_local half|call_builtin fsub 2|call_builtin f2i 1|push_i64 1|push_i64 63|i64.shl|i64.xor|pop_local r|L549:|br L550|L548:|push_local x|push_i64 0|call_builtin fgt 2|br_ifz L551|push_local x|call_builtin f2i 1|pop_local r|L551:|L550:|push_local r|ret|.endfunc") }
    if g_rtl_bnd >= 1 { mut r = rt(".func @rt.bounds_put|param buf: i64|param pos: i64|param w: i64|param n: i64|ret r: i64|local k: i64|push_i64 0|pop_local k|push_i64 0|pop_local k|L552:|push_local k|push_local n|i64.lt|br_ifz L553|push_local buf|push_local pos|push_local k|i64.add|i64.add|push_local w|push_local k|push_i64 8|i64.mul|i64.shr|push_i64 255|i64.and|i64.store8|push_local k|push_i64 1|i64.add|pop_local k|br L552|L553:|push_local pos|push_local n|i64.add|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_bnd >= 1 { mut r = rt(".func @rt.bounds_num|param buf: i64|param pos: i64|param v: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local d: i64|push_i64 0|pop_local d|local k: i64|push_i64 0|pop_local k|push_local pos|pop_local r|push_local v|push_i64 0|i64.lt|br_ifz L554|push_local buf|push_local r|i64.add|push_i64 45|i64.store8|push_local r|push_i64 1|i64.add|pop_local r|L554:|push_local v|pop_local n|push_local n|push_i64 0|i64.gt|br_ifz L555|push_i64 0|push_local n|i64.sub|pop_local n|L555:|push_i64 1|pop_local d|push_local n|push_i64 10|i64.div|pop_local k|L556:|push_local k|push_i64 0|i64.ne|br_ifz L557|push_local d|push_i64 1|i64.add|pop_local d|push_local k|push_i64 10|i64.div|pop_local k|br L556|L557:|push_local d|pop_local k|L558:|push_local k|push_i64 0|i64.gt|br_ifz L559|push_local k|push_i64 1|i64.sub|pop_local k|push_local buf|push_local r|push_local k|i64.add|i64.add|push_i64 48|push_local n|push_i64 10|i64.rem|i64.sub|i64.store8|push_local n|push_i64 10|i64.div|pop_local n|br L558|L559:|push_local r|push_local d|i64.add|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_bnd >= 1 { mut r = rt(".func @rt.bounds_fail|param file: i64|param line: i64|param i: i64|param n: i64|ret r: i64|local buf: i64|push_i64 0|pop_local buf|local pos: i64|push_i64 0|pop_local pos|local len: i64|push_i64 0|pop_local len|local res: i64|push_i64 0|pop_local res|local kind: i64|push_i64 0|pop_local kind|push_local line|push_i64 32|i64.shr|pop_local kind|push_i64 0|pop_local len|L560:|push_local file|push_local len|i64.add|i64.load8_u|push_i64 0|i64.ne|br_ifz L561|push_local len|push_i64 1|i64.add|pop_local len|br L560|L561:|push_i64 2|push_local file|push_local len|call_builtin os_write 3|pop_local res|push_i64 4096|call_builtin os_alloc 1|pop_local buf|push_local buf|push_i64 0|push_i64 58|push_i64 1|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_local line|push_i64 4294967295|i64.and|call @rt.bounds_num 3|pop_local pos|push_local buf|push_local pos|push_i64 8250|push_i64 2|call @rt.bounds_put 4|pop_local pos|push_local kind|push_i64 5|i64.eq|br_ifz L562|push_local i|push_i64 1|i64.eq|br_ifz L563|push_local buf|push_local pos|push_i64 8315178084276987250|push_i64 8|call @rt.bounds_put 4|pop_local pos|L563:|push_local i|push_i64 2|i64.eq|br_ifz L564|push_local buf|push_local pos|push_i64 32481164592901733|push_i64 7|call @rt.bounds_put 4|pop_local pos|L564:|push_local i|push_i64 3|i64.eq|br_ifz L565|push_local buf|push_local pos|push_i64 7953754356895346281|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 116|push_i64 1|call @rt.bounds_put 4|pop_local pos|L565:|push_local i|push_i64 4|i64.eq|br_ifz L566|push_local buf|push_local pos|push_i64 128034677158753|push_i64 6|call @rt.bounds_put 4|pop_local pos|L566:|push_local i|push_i64 5|i64.eq|br_ifz L567|push_local buf|push_local pos|push_i64 7310293708491154788|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 115|push_i64 1|call @rt.bounds_put 4|pop_local pos|L567:|push_local buf|push_local pos|push_i64 8029390865643299872|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 110416888340596|push_i64 6|call @rt.bounds_put 4|pop_local pos|br L568|L562:|push_local kind|push_i64 4|i64.eq|br_ifz L569|push_local buf|push_local pos|push_i64 8245929725128634222|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 35675867324537|push_i64 6|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_local i|call @rt.bounds_num 3|pop_local pos|push_local buf|push_local pos|push_i64 8389754676365255968|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 139157512307|push_i64 5|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_local n|call @rt.bounds_num 3|pop_local pos|push_local buf|push_local pos|push_i64 126879583003168|push_i64 6|call @rt.bounds_put 4|pop_local pos|br L570|L569:|push_local kind|push_i64 3|i64.eq|br_ifz L571|push_local buf|push_local pos|push_i64 7957695010998479204|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 8030592660760257056|push_i64 8|call @rt.bounds_put 4|pop_local pos|br L572|L571:|push_local kind|push_i64 2|i64.eq|br_ifz L573|push_local buf|push_local pos|push_i64 8391086150620438898|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 2338600898515989089|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_local i|call @rt.bounds_num 3|pop_local pos|push_local buf|push_local pos|push_i64 7236832841298174496|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 139391475827|push_i64 5|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_local n|call @rt.bounds_num 3|pop_local pos|br L574|L573:|push_local kind|push_i64 1|i64.eq|br_ifz L575|push_local buf|push_local pos|push_i64 7954799936718922098|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 8292|push_i64 2|call @rt.bounds_put 4|pop_local pos|br L576|L575:|push_local buf|push_local pos|push_i64 35701469245033|push_i64 6|call @rt.bounds_put 4|pop_local pos|L576:|push_local buf|push_local pos|push_local i|call @rt.bounds_num 3|pop_local pos|push_local buf|push_local pos|push_i64 2334675642021670688|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 8027139005733560690|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 7526754601088589938|push_i64 8|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_i64 32|push_i64 1|call @rt.bounds_put 4|pop_local pos|push_local buf|push_local pos|push_local n|call @rt.bounds_num 3|pop_local pos|L574:|L572:|L570:|L568:|push_local buf|push_local pos|push_i64 10|push_i64 1|call @rt.bounds_put 4|pop_local pos|push_i64 2|push_local buf|push_local pos|call_builtin os_write 3|pop_local res|push_i64 101|call_builtin os_exit 1|pop_local res|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_put|param buf: i64|param pos: i64|param w: i64|param n: i64|ret r: i64|local k: i64|push_i64 0|pop_local k|push_i64 0|pop_local k|L577:|push_local k|push_local n|i64.lt|br_ifz L578|push_local buf|push_local pos|push_local k|i64.add|i64.add|push_local w|push_local k|push_i64 8|i64.mul|i64.shr|push_i64 255|i64.and|i64.store8|push_local k|push_i64 1|i64.add|pop_local k|br L577|L578:|push_local pos|push_local n|i64.add|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_msg|param buf: i64|param pos: i64|param k: i64|ret r: i64|push_local pos|pop_local r|push_local k|push_i64 1|i64.eq|br_ifz L579|push_local buf|push_local r|push_i64 7022359100883690867|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 8458153864656284020|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 29804|push_i64 2|call @rt.crash_put 4|pop_local r|L579:|push_local k|push_i64 2|i64.eq|br_ifz L580|push_local buf|push_local r|push_i64 8030606864216716642|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 114|push_i64 1|call @rt.crash_put 4|pop_local r|L580:|push_local k|push_i64 3|i64.eq|br_ifz L581|push_local buf|push_local r|push_i64 2336349403409575017|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 8386676065534439017|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 7237481|push_i64 3|call @rt.crash_put 4|pop_local r|L581:|push_local k|push_i64 4|i64.eq|br_ifz L582|push_local buf|push_local r|push_i64 1885434484|push_i64 4|call @rt.crash_put 4|pop_local r|L582:|push_local k|push_i64 5|i64.eq|br_ifz L583|push_local buf|push_local r|push_i64 8387230176444510817|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 8245935278387127145|push_i64 8|call @rt.crash_put 4|pop_local r|L583:|push_local k|push_i64 6|i64.eq|br_ifz L584|push_local buf|push_local r|push_i64 8534075464491299955|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 131320443728485|push_i64 6|call @rt.crash_put 4|pop_local r|L584:|push_local k|push_i64 7|i64.eq|br_ifz L585|push_local buf|push_local r|push_i64 9126364974639475|push_i64 7|call @rt.crash_put 4|pop_local r|L585:|push_local k|push_i64 8|i64.eq|br_ifz L586|push_local buf|push_local r|push_i64 544106784|push_i64 4|call @rt.crash_put 4|pop_local r|L586:|push_local k|push_i64 9|i64.eq|br_ifz L587|push_local buf|push_local r|push_i64 544497952|push_i64 4|call @rt.crash_put 4|pop_local r|L587:|push_local k|push_i64 10|i64.eq|br_ifz L588|push_local buf|push_local r|push_i64 8315178062515871788|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 8307|push_i64 2|call @rt.crash_put 4|pop_local r|L588:|push_local k|push_i64 11|i64.eq|br_ifz L589|push_local buf|push_local r|push_i64 7234307589186723872|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 35654393292320|push_i64 6|call @rt.crash_put 4|pop_local r|L589:|push_local k|push_i64 12|i64.eq|br_ifz L590|push_local buf|push_local r|push_i64 126879464518688|push_i64 6|call @rt.crash_put 4|pop_local r|L590:|push_local k|push_i64 13|i64.eq|br_ifz L591|push_local buf|push_local r|push_i64 539897390|push_i64 4|call @rt.crash_put 4|pop_local r|L591:|push_local k|push_i64 14|i64.eq|br_ifz L592|push_local buf|push_local r|push_i64 7017488264457055520|push_i64 8|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_i64 12998624576498796|push_i64 7|call @rt.crash_put 4|pop_local r|L592:|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_num|param buf: i64|param pos: i64|param v: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local k: i64|push_i64 0|pop_local k|local n: i64|push_i64 0|pop_local n|push_i64 1|pop_local d|push_local v|push_i64 10|i64.div|pop_local k|L593:|push_local k|push_i64 0|i64.ne|br_ifz L594|push_local d|push_i64 1|i64.add|pop_local d|push_local k|push_i64 10|i64.div|pop_local k|br L593|L594:|push_local v|pop_local n|push_local d|pop_local k|L595:|push_local k|push_i64 0|i64.gt|br_ifz L596|push_local k|push_i64 1|i64.sub|pop_local k|push_local buf|push_local pos|push_local k|i64.add|i64.add|push_i64 48|push_local n|push_i64 10|i64.rem|i64.add|i64.store8|push_local n|push_i64 10|i64.div|pop_local n|br L595|L596:|push_local pos|push_local d|i64.add|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_hex|param buf: i64|param pos: i64|param v: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local i: i64|push_i64 0|pop_local i|local d: i64|push_i64 0|pop_local d|push_local buf|push_local pos|push_i64 30768|push_i64 2|call @rt.crash_put 4|pop_local r|push_i64 16|pop_local n|L597:|push_local n|push_i64 1|i64.gt|local __dfvm_sc: i64|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L598|push_local v|push_local n|push_i64 1|i64.sub|push_i64 4|i64.mul|i64.shr|push_i64 15|i64.and|push_i64 0|i64.eq|pop_local __dfvm_sc|L598:|push_local __dfvm_sc|br_ifz L599|push_local n|push_i64 1|i64.sub|pop_local n|br L597|L599:|push_i64 0|pop_local i|L600:|push_local i|push_local n|i64.lt|br_ifz L601|push_local v|push_local n|push_i64 1|i64.sub|push_local i|i64.sub|push_i64 4|i64.mul|i64.shr|push_i64 15|i64.and|pop_local d|push_local d|push_i64 10|i64.lt|br_ifz L602|push_local buf|push_local r|i64.add|push_i64 48|push_local d|i64.add|i64.store8|br L603|L602:|push_local buf|push_local r|i64.add|push_i64 87|push_local d|i64.add|i64.store8|L603:|push_local r|push_i64 1|i64.add|pop_local r|push_local i|push_i64 1|i64.add|pop_local i|br L600|L601:|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_cstr|param buf: i64|param pos: i64|param p: i64|ret r: i64|local i: i64|push_i64 0|pop_local i|local c: i64|push_i64 0|pop_local c|push_i64 0|pop_local i|push_local p|push_i64 0|i64.add|i64.load8_u|pop_local c|L604:|push_local c|push_i64 0|i64.ne|local __dfvm_sc: i64|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L605|push_local i|push_i64 512|i64.lt|pop_local __dfvm_sc|L605:|push_local __dfvm_sc|br_ifz L606|push_local buf|push_local pos|push_local i|i64.add|i64.add|push_local c|i64.store8|push_local i|push_i64 1|i64.add|pop_local i|push_local p|push_local i|i64.add|i64.load8_u|pop_local c|br L604|L606:|push_local pos|push_local i|i64.add|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_u32|param p: i64|ret r: i64|push_local p|i64.load|push_i64 4294967295|i64.and|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_uleb|param cur: i64|ret r: i64|local p: i64|push_i64 0|pop_local p|local c: i64|push_i64 0|pop_local c|local s: i64|push_i64 0|pop_local s|push_local cur|i64.load|pop_local p|push_i64 0|pop_local r|push_i64 0|pop_local s|push_i64 128|pop_local c|L607:|push_local c|push_i64 128|i64.ge|br_ifz L608|push_local p|push_i64 0|i64.add|i64.load8_u|pop_local c|push_local p|push_i64 1|i64.add|pop_local p|push_local s|push_i64 64|i64.lt|br_ifz L609|push_local r|push_local c|push_i64 127|i64.and|push_local s|i64.shl|i64.or|pop_local r|L609:|push_local s|push_i64 7|i64.add|pop_local s|br L607|L608:|push_local cur|push_local p|i64.store|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_find|param tab: i64|param off: i64|param out: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|local i: i64|push_i64 0|pop_local i|local a: i64|push_i64 0|pop_local a|local w: i64|push_i64 0|pop_local w|local z: i64|push_i64 0|pop_local z|local f: i64|push_i64 0|pop_local f|local fi: i64|push_i64 0|pop_local fi|local l: i64|push_i64 0|pop_local l|push_local out|push_i64 0|i64.store|push_local out|push_i64 8|i64.add|push_i64 0|i64.store|push_local out|push_i64 16|i64.add|push_i64 0|i64.store|push_local out|push_i64 24|i64.add|push_local tab|push_local tab|push_i64 28|i64.add|call @rt.crash_u32 1|i64.add|i64.store|push_local tab|push_i64 16|i64.add|call @rt.crash_u32 1|pop_local n|push_i64 0|pop_local r|push_i64 0|pop_local i|L610:|push_local i|push_local n|i64.lt|br_ifz L611|push_local a|push_local out|push_i64 24|i64.add|call @rt.crash_uleb 1|i64.add|pop_local a|push_local out|push_i64 24|i64.add|call @rt.crash_uleb 1|pop_local w|push_local w|push_i64 1|i64.shr|pop_local z|push_local z|push_i64 1|i64.and|push_i64 0|i64.eq|br_ifz L612|push_local l|push_local z|push_i64 1|i64.shr|i64.add|pop_local l|br L613|L612:|push_local l|push_local z|push_i64 1|i64.shr|i64.sub|push_i64 1|i64.sub|pop_local l|L613:|push_local w|push_i64 1|i64.and|push_i64 1|i64.eq|br_ifz L614|push_local out|push_i64 24|i64.add|call @rt.crash_uleb 1|pop_local f|push_local out|push_i64 24|i64.add|call @rt.crash_uleb 1|pop_local fi|L614:|push_local a|push_local off|i64.gt|br_ifz L615|push_local n|pop_local i|br L616|L615:|push_local out|push_local f|i64.store|push_local out|push_i64 8|i64.add|push_local fi|i64.store|push_local out|push_i64 16|i64.add|push_local l|i64.store|push_i64 1|pop_local r|L616:|push_local i|push_i64 1|i64.add|pop_local i|br L610|L611:|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_fn|param tab: i64|param k: i64|param what: i64|ret r: i64|local e: i64|push_i64 0|pop_local e|push_local tab|push_local tab|push_i64 20|i64.add|call @rt.crash_u32 1|i64.add|push_local k|push_i64 8|i64.mul|i64.add|pop_local e|push_local e|call @rt.crash_u32 1|pop_local r|push_local what|push_i64 0|i64.eq|br_ifz L617|push_local tab|push_local tab|push_i64 32|i64.add|call @rt.crash_u32 1|i64.add|push_local e|push_i64 4|i64.add|call @rt.crash_u32 1|push_i64 2|i64.shr|i64.add|pop_local r|L617:|push_local what|push_i64 1|i64.eq|br_ifz L618|push_local e|push_i64 4|i64.add|call @rt.crash_u32 1|push_i64 3|i64.and|pop_local r|L618:|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_file|param tab: i64|param k: i64|ret r: i64|push_local tab|push_local tab|push_i64 32|i64.add|call @rt.crash_u32 1|i64.add|push_local tab|push_local tab|push_i64 24|i64.add|call @rt.crash_u32 1|i64.add|push_local k|push_i64 4|i64.mul|i64.add|call @rt.crash_u32 1|i64.add|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_in|param tab: i64|param a: i64|ret r: i64|push_i64 0|pop_local r|push_local a|push_local tab|push_local tab|push_i64 4|i64.add|call @rt.crash_u32 1|i64.sub|i64.ge|local __dfvm_sc: i64|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L619|push_local a|push_local tab|i64.lt|pop_local __dfvm_sc|L619:|push_local __dfvm_sc|br_ifz L620|push_i64 1|pop_local r|L620:|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_flags|param tab: i64|param a: i64|param out: i64|ret r: i64|push_i64 0|push_i64 1|i64.sub|pop_local r|push_local tab|push_local a|call @rt.crash_in 2|push_i64 1|i64.eq|br_ifz L621|push_local tab|push_local a|push_local tab|push_local tab|push_i64 4|i64.add|call @rt.crash_u32 1|i64.sub|i64.sub|push_local out|call @rt.crash_find 3|push_i64 1|i64.eq|br_ifz L622|push_local out|i64.load|push_i64 0|i64.gt|br_ifz L623|push_local tab|push_local out|i64.load|push_i64 1|i64.sub|push_i64 1|call @rt.crash_fn 3|pop_local r|L623:|L622:|L621:|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_where|param buf: i64|param pos: i64|param tab: i64|param a: i64|param out: i64|ret r: i64|local found: i64|push_i64 0|pop_local found|push_i64 0|pop_local found|push_local tab|push_local a|call @rt.crash_in 2|push_i64 1|i64.eq|br_ifz L624|push_local tab|push_local a|push_local tab|push_local tab|push_i64 4|i64.add|call @rt.crash_u32 1|i64.sub|i64.sub|push_local out|call @rt.crash_find 3|pop_local found|L624:|push_local found|push_i64 1|i64.eq|local __dfvm_sc: i64|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L625|push_local out|i64.load|push_i64 0|i64.gt|pop_local __dfvm_sc|L625:|push_local __dfvm_sc|br_ifz L626|push_local buf|push_local pos|push_local tab|push_local out|i64.load|push_i64 1|i64.sub|push_i64 0|call @rt.crash_fn 3|call @rt.crash_cstr 3|pop_local r|push_local out|push_i64 8|i64.add|i64.load|push_i64 0|i64.gt|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L627|push_local out|push_i64 16|i64.add|i64.load|push_i64 0|i64.gt|pop_local __dfvm_sc|L627:|push_local __dfvm_sc|br_ifz L628|push_local buf|push_local r|push_i64 10272|push_i64 2|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_local tab|push_local out|push_i64 8|i64.add|i64.load|push_i64 1|i64.sub|call @rt.crash_file 2|call @rt.crash_cstr 3|pop_local r|push_local buf|push_local r|push_i64 58|push_i64 1|call @rt.crash_put 4|pop_local r|push_local buf|push_local r|push_local out|push_i64 16|i64.add|i64.load|call @rt.crash_num 3|pop_local r|push_local buf|push_local r|push_i64 41|push_i64 1|call @rt.crash_put 4|pop_local r|L628:|br L629|L626:|push_local buf|push_local pos|push_local a|call @rt.crash_hex 3|pop_local r|L629:|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_entry|param buf: i64|param pos: i64|param tab: i64|param ra: i64|param cnt: i64|param st: i64|ret r: i64|local tmp: i64|push_i64 0|pop_local tmp|local n: i64|push_i64 0|pop_local n|local i: i64|push_i64 0|pop_local i|push_local st|push_i64 16|i64.add|i64.load|pop_local tmp|push_local ra|push_i64 0|i64.eq|br_ifz L630|push_local tmp|push_i64 0|push_i64 13|call @rt.crash_msg 3|pop_local n|push_local tmp|push_local n|push_local cnt|call @rt.crash_num 3|pop_local n|push_local tmp|push_local n|push_i64 14|call @rt.crash_msg 3|pop_local n|br L631|L630:|push_local tmp|push_i64 0|push_local tab|push_local ra|push_i64 1|i64.sub|push_local st|push_i64 32|i64.add|call @rt.crash_where 5|pop_local n|push_local cnt|push_i64 1|i64.gt|br_ifz L632|push_local tmp|push_local n|push_i64 32|push_i64 1|call @rt.crash_put 4|pop_local n|push_local tmp|push_local n|push_local cnt|call @rt.crash_num 3|pop_local n|push_local tmp|push_local n|push_i64 12|call @rt.crash_msg 3|pop_local n|L632:|L631:|push_local pos|pop_local r|push_local st|push_i64 8|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L633|push_local buf|push_local r|push_i64 11|call @rt.crash_msg 3|pop_local r|br L634|L633:|push_local buf|push_local r|push_i64 44|push_i64 1|call @rt.crash_put 4|pop_local r|push_local r|push_local st|i64.load|i64.sub|push_i64 1|i64.add|push_local n|i64.add|push_i64 78|i64.gt|br_ifz L635|push_local buf|push_local r|push_i64 10|push_i64 1|call @rt.crash_put 4|pop_local r|push_local st|push_local r|i64.store|push_local buf|push_local r|push_i64 538976288|push_i64 4|call @rt.crash_put 4|pop_local r|br L636|L635:|push_local buf|push_local r|push_i64 32|push_i64 1|call @rt.crash_put 4|pop_local r|L636:|L634:|push_i64 0|pop_local i|L637:|push_local i|push_local n|i64.lt|br_ifz L638|push_local buf|push_local r|push_local i|i64.add|i64.add|push_local tmp|push_local i|i64.add|i64.load8_u|i64.store8|push_local i|push_i64 1|i64.add|pop_local i|br L637|L638:|push_local r|push_local n|i64.add|pop_local r|push_local st|push_i64 8|i64.add|push_local st|push_i64 8|i64.add|i64.load|push_i64 1|i64.add|i64.store|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_done|param buf: i64|param pos: i64|param tab: i64|param ra: i64|param cnt: i64|param st: i64|ret r: i64|local ne: i64|push_i64 0|pop_local ne|local slot: i64|push_i64 0|pop_local slot|push_local pos|pop_local r|push_local st|push_i64 64|i64.add|i64.load|pop_local ne|push_local ne|push_i64 20|i64.lt|br_ifz L639|push_local buf|push_local pos|push_local tab|push_local ra|push_local cnt|push_local st|call @rt.crash_entry 6|pop_local r|br L640|L639:|push_local st|push_i64 128|i64.add|push_local ne|push_i64 20|i64.sub|push_i64 4|i64.rem|push_i64 16|i64.mul|i64.add|pop_local slot|push_local ne|push_i64 24|i64.ge|br_ifz L641|push_local st|push_i64 72|i64.add|push_local st|push_i64 72|i64.add|i64.load|push_local slot|push_i64 8|i64.add|i64.load|i64.add|i64.store|L641:|push_local slot|push_local ra|i64.store|push_local slot|push_i64 8|i64.add|push_local cnt|i64.store|L640:|push_local st|push_i64 64|i64.add|push_local ne|push_i64 1|i64.add|i64.store|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash_frame|param fp: i64|param sp: i64|ret r: i64|push_i64 0|pop_local r|push_local fp|push_i64 0|i64.ne|local __dfvm_sc: i64|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L642|push_local fp|push_i64 7|i64.and|push_i64 0|i64.eq|pop_local __dfvm_sc|L642:|push_local __dfvm_sc|br_ifz L643|push_local fp|push_local sp|i64.ge|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L644|push_local fp|push_local sp|i64.sub|push_i64 1073741824|i64.lt|pop_local __dfvm_sc|L644:|push_local __dfvm_sc|br_ifz L645|push_i64 1|pop_local r|L645:|L643:|push_local r|ret|.endfunc") }
    if g_rtl_crash >= 1 { mut r = rt(".func @rt.crash|param info: i64|ret r: i64|local sig: i64|push_i64 0|pop_local sig|local pc: i64|push_i64 0|pop_local pc|local fp: i64|push_i64 0|pop_local fp|local sp: i64|push_i64 0|pop_local sp|local lr: i64|push_i64 0|pop_local lr|local addr: i64|push_i64 0|pop_local addr|local tab: i64|push_i64 0|pop_local tab|local base: i64|push_i64 0|pop_local base|local buf: i64|push_i64 0|pop_local buf|local st: i64|push_i64 0|pop_local st|local pos: i64|push_i64 0|pop_local pos|local found: i64|push_i64 0|pop_local found|local fault: i64|push_i64 0|pop_local fault|local over: i64|push_i64 0|pop_local over|local k: i64|push_i64 0|pop_local k|local leaf: i64|push_i64 0|pop_local leaf|local start: i64|push_i64 0|pop_local start|local ra: i64|push_i64 0|pop_local ra|local nfp: i64|push_i64 0|pop_local nfp|local prev: i64|push_i64 0|pop_local prev|local cnt: i64|push_i64 0|pop_local cnt|local steps: i64|push_i64 0|pop_local steps|local ne: i64|push_i64 0|pop_local ne|local res: i64|push_i64 0|pop_local res|push_local info|i64.load|pop_local sig|push_local info|push_i64 8|i64.add|i64.load|pop_local pc|push_local info|push_i64 16|i64.add|i64.load|pop_local fp|push_local info|push_i64 24|i64.add|i64.load|pop_local sp|push_local info|push_i64 32|i64.add|i64.load|pop_local lr|push_local info|push_i64 40|i64.add|i64.load|pop_local addr|push_local info|push_i64 48|i64.add|i64.load|pop_local tab|push_local tab|push_local tab|push_i64 4|i64.add|call @rt.crash_u32 1|i64.sub|pop_local base|push_i64 65536|call_builtin os_alloc 1|pop_local buf|push_i64 4096|call_builtin os_alloc 1|pop_local st|push_local st|push_i64 16|i64.add|push_i64 4096|call_builtin os_alloc 1|i64.store|push_i64 0|pop_local found|push_local tab|push_local pc|call @rt.crash_in 2|push_i64 1|i64.eq|br_ifz L646|push_local tab|push_local pc|push_local base|i64.sub|push_local st|push_i64 32|i64.add|call @rt.crash_find 3|pop_local found|L646:|push_i64 0|pop_local leaf|push_i64 0|push_i64 1|i64.sub|pop_local start|push_local found|push_i64 1|i64.eq|local __dfvm_sc: i64|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L647|push_local st|push_i64 32|i64.add|i64.load|push_i64 0|i64.gt|pop_local __dfvm_sc|L647:|push_local __dfvm_sc|br_ifz L648|push_local tab|push_local st|push_i64 32|i64.add|i64.load|push_i64 1|i64.sub|push_i64 1|call @rt.crash_fn 3|push_i64 1|i64.and|pop_local leaf|push_local tab|push_local st|push_i64 32|i64.add|i64.load|push_i64 1|i64.sub|push_i64 2|call @rt.crash_fn 3|pop_local start|push_local pc|push_local base|i64.sub|push_local start|i64.eq|br_ifz L649|push_i64 1|pop_local leaf|L649:|L648:|push_i64 0|pop_local fault|push_local sig|push_i64 11|i64.eq|pop_local __dfvm_sc|push_local __dfvm_sc|br_if L650|push_local sig|push_i64 7|i64.eq|pop_local __dfvm_sc|L650:|push_local __dfvm_sc|pop_local __dfvm_sc|push_local __dfvm_sc|br_if L651|push_local sig|push_i64 10|i64.eq|pop_local __dfvm_sc|L651:|push_local __dfvm_sc|br_ifz L652|push_i64 1|pop_local fault|L652:|push_i64 0|pop_local over|push_local fault|push_i64 1|i64.eq|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L653|push_local addr|push_local sp|push_i64 65536|i64.sub|i64.ge|pop_local __dfvm_sc|L653:|push_local __dfvm_sc|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L654|push_local addr|push_local sp|push_i64 1048576|i64.add|i64.lt|pop_local __dfvm_sc|L654:|push_local __dfvm_sc|br_ifz L655|push_i64 1|pop_local over|L655:|push_i64 0|pop_local ra|push_local leaf|push_i64 1|i64.eq|br_ifz L656|call_builtin target_cpu 0|push_i64 0|i64.eq|br_ifz L657|push_local lr|pop_local ra|br L658|L657:|push_local over|push_i64 0|i64.eq|pop_local __dfvm_sc|push_local __dfvm_sc|br_if L659|push_local pc|push_local base|i64.sub|push_local start|i64.eq|pop_local __dfvm_sc|L659:|push_local __dfvm_sc|br_ifz L660|push_local sp|i64.load|pop_local ra|L660:|L658:|push_local tab|push_local ra|call @rt.crash_in 2|push_i64 0|i64.eq|br_ifz L661|push_i64 0|pop_local ra|L661:|L656:|push_local ra|push_i64 0|i64.eq|br_ifz L662|push_local fp|push_local sp|call @rt.crash_frame 2|push_i64 1|i64.eq|br_ifz L663|push_local fp|push_i64 8|i64.add|i64.load|pop_local ra|push_local fp|i64.load|pop_local nfp|push_local nfp|push_i64 0|i64.ne|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L664|push_local nfp|push_local fp|i64.le|pop_local __dfvm_sc|L664:|push_local __dfvm_sc|br_ifz L665|push_i64 0|pop_local nfp|L665:|push_local nfp|pop_local fp|L663:|L662:|push_i64 0|pop_local pos|push_i64 0|pop_local k|push_local found|push_i64 1|i64.eq|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L666|push_local st|push_i64 40|i64.add|i64.load|push_i64 0|i64.gt|pop_local __dfvm_sc|L666:|push_local __dfvm_sc|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L667|push_local st|push_i64 48|i64.add|i64.load|push_i64 0|i64.gt|pop_local __dfvm_sc|L667:|push_local __dfvm_sc|br_ifz L668|push_i64 1|pop_local k|br L669|L668:|push_local tab|push_local ra|call @rt.crash_in 2|push_i64 1|i64.eq|br_ifz L670|push_local tab|push_local ra|push_i64 1|i64.sub|push_local base|i64.sub|push_local st|push_i64 32|i64.add|call @rt.crash_find 3|push_i64 1|i64.eq|br_ifz L671|push_local st|push_i64 40|i64.add|i64.load|push_i64 0|i64.gt|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L672|push_local st|push_i64 48|i64.add|i64.load|push_i64 0|i64.gt|pop_local __dfvm_sc|L672:|push_local __dfvm_sc|br_ifz L673|push_i64 1|pop_local k|L673:|L671:|L670:|L669:|push_local k|push_i64 1|i64.eq|br_ifz L674|push_local buf|push_local pos|push_local tab|push_local st|push_i64 40|i64.add|i64.load|push_i64 1|i64.sub|call @rt.crash_file 2|call @rt.crash_cstr 3|pop_local pos|push_local buf|push_local pos|push_i64 58|push_i64 1|call @rt.crash_put 4|pop_local pos|push_local buf|push_local pos|push_local st|push_i64 48|i64.add|i64.load|call @rt.crash_num 3|pop_local pos|push_local buf|push_local pos|push_i64 8250|push_i64 2|call @rt.crash_put 4|pop_local pos|L674:|push_i64 0|pop_local k|push_local sig|push_i64 11|i64.eq|br_ifz L675|push_i64 1|pop_local k|L675:|push_local sig|push_i64 7|i64.eq|pop_local __dfvm_sc|push_local __dfvm_sc|br_if L676|push_local sig|push_i64 10|i64.eq|pop_local __dfvm_sc|L676:|push_local __dfvm_sc|br_ifz L677|push_i64 2|pop_local k|L677:|push_local over|push_i64 1|i64.eq|br_ifz L678|push_i64 6|pop_local k|L678:|push_local sig|push_i64 4|i64.eq|br_ifz L679|push_i64 3|pop_local k|L679:|push_local sig|push_i64 5|i64.eq|br_ifz L680|push_i64 4|pop_local k|L680:|push_local sig|push_i64 8|i64.eq|br_ifz L681|push_i64 5|pop_local k|L681:|push_local k|push_i64 0|i64.eq|br_ifz L682|push_local buf|push_local pos|push_i64 7|call @rt.crash_msg 3|pop_local pos|push_local buf|push_local pos|push_local sig|call @rt.crash_num 3|pop_local pos|br L683|L682:|push_local buf|push_local pos|push_local k|call @rt.crash_msg 3|pop_local pos|L683:|push_i64 0|pop_local found|push_local tab|push_local pc|call @rt.crash_in 2|push_i64 1|i64.eq|br_ifz L684|push_local tab|push_local pc|push_local base|i64.sub|push_local st|push_i64 32|i64.add|call @rt.crash_find 3|pop_local found|L684:|push_local found|push_i64 1|i64.eq|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L685|push_local st|push_i64 32|i64.add|i64.load|push_i64 0|i64.gt|pop_local __dfvm_sc|L685:|push_local __dfvm_sc|br_ifz L686|push_local buf|push_local pos|push_i64 8|call @rt.crash_msg 3|pop_local pos|push_local buf|push_local pos|push_local tab|push_local st|push_i64 32|i64.add|i64.load|push_i64 1|i64.sub|push_i64 0|call @rt.crash_fn 3|call @rt.crash_cstr 3|pop_local pos|br L687|L686:|push_local buf|push_local pos|push_i64 9|call @rt.crash_msg 3|pop_local pos|push_local buf|push_local pos|push_local pc|call @rt.crash_hex 3|pop_local pos|L687:|push_local fault|push_i64 1|i64.eq|br_ifz L688|push_local buf|push_local pos|push_i64 10|call @rt.crash_msg 3|pop_local pos|push_local buf|push_local pos|push_local addr|call @rt.crash_hex 3|pop_local pos|L688:|push_local buf|push_local pos|push_i64 10|push_i64 1|call @rt.crash_put 4|pop_local pos|push_i64 2|push_local buf|push_local pos|call_builtin os_write 3|pop_local res|push_i64 0|pop_local prev|push_i64 0|pop_local cnt|push_i64 0|pop_local steps|push_i64 0|pop_local pos|push_local st|push_i64 0|i64.store|L689:|push_local ra|push_i64 0|i64.ne|br_ifz L690|push_local tab|push_local ra|push_i64 1|i64.sub|push_local st|push_i64 32|i64.add|call @rt.crash_flags 3|pop_local k|push_local k|push_i64 0|i64.lt|br_ifz L691|push_i64 0|pop_local ra|br L692|L691:|push_local k|push_i64 2|i64.and|push_i64 2|i64.eq|br_ifz L693|push_i64 0|pop_local ra|br L694|L693:|push_local ra|push_local prev|i64.eq|br_ifz L695|push_local cnt|push_i64 1|i64.add|pop_local cnt|br L696|L695:|push_local cnt|push_i64 0|i64.gt|br_ifz L697|push_local buf|push_local pos|push_local tab|push_local prev|push_local cnt|push_local st|call @rt.crash_done 6|pop_local pos|L697:|push_local ra|pop_local prev|push_i64 1|pop_local cnt|L696:|push_i64 0|pop_local ra|push_local fp|push_local sp|call @rt.crash_frame 2|push_i64 1|i64.eq|br_ifz L698|push_local fp|push_i64 8|i64.add|i64.load|pop_local ra|push_local fp|i64.load|pop_local nfp|push_local nfp|push_i64 0|i64.ne|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L699|push_local nfp|push_local fp|i64.le|pop_local __dfvm_sc|L699:|push_local __dfvm_sc|br_ifz L700|push_i64 0|pop_local nfp|L700:|push_local nfp|pop_local fp|L698:|push_local steps|push_i64 1|i64.add|pop_local steps|push_local steps|push_i64 100000000|i64.gt|br_ifz L701|push_i64 0|pop_local ra|L701:|L694:|L692:|br L689|L690:|push_local cnt|push_i64 0|i64.gt|br_ifz L702|push_local buf|push_local pos|push_local tab|push_local prev|push_local cnt|push_local st|call @rt.crash_done 6|pop_local pos|L702:|push_local st|push_i64 64|i64.add|i64.load|pop_local ne|push_local ne|push_i64 20|i64.gt|br_ifz L703|push_local st|push_i64 72|i64.add|i64.load|push_i64 0|i64.gt|br_ifz L704|push_local buf|push_local pos|push_local tab|push_i64 0|push_local st|push_i64 72|i64.add|i64.load|push_local st|call @rt.crash_entry 6|pop_local pos|L704:|push_i64 0|pop_local k|L705:|push_local k|push_i64 4|i64.lt|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L706|push_local k|push_local ne|push_i64 20|i64.sub|i64.lt|pop_local __dfvm_sc|L706:|push_local __dfvm_sc|br_ifz L707|push_local ne|push_i64 24|i64.gt|br_ifz L708|push_local st|push_i64 128|i64.add|push_local ne|push_i64 20|i64.sub|push_local k|i64.add|push_i64 4|i64.rem|push_i64 16|i64.mul|i64.add|pop_local cnt|br L709|L708:|push_local st|push_i64 128|i64.add|push_local k|push_i64 16|i64.mul|i64.add|pop_local cnt|L709:|push_local buf|push_local pos|push_local tab|push_local cnt|i64.load|push_local cnt|push_i64 8|i64.add|i64.load|push_local st|call @rt.crash_entry 6|pop_local pos|push_local k|push_i64 1|i64.add|pop_local k|br L705|L707:|L703:|push_local pos|push_i64 0|i64.gt|br_ifz L710|push_local buf|push_local pos|push_i64 10|push_i64 1|call @rt.crash_put 4|pop_local pos|push_i64 2|push_local buf|push_local pos|call_builtin os_write 3|pop_local res|L710:|push_local sig|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_pages|param n: i64|ret r: i64|local link: i64|push_i64 0|pop_local link|local p: i64|push_i64 0|pop_local p|local q: i64|push_i64 0|pop_local q|local have: i64|push_i64 0|pop_local have|local res: i64|push_i64 0|pop_local res|push_i64 0|pop_local res|call_builtin rt_data 0|push_i64 280|i64.add|pop_local link|push_local link|i64.load|pop_local p|L711:|push_local p|push_i64 0|i64.ne|br_ifz L712|push_local p|push_i64 8|i64.add|i64.load|pop_local have|push_local have|push_local n|i64.ge|br_ifz L713|push_local have|push_local n|i64.eq|br_ifz L714|push_local link|push_local p|i64.load|i64.store|br L715|L714:|push_local p|push_local n|i64.add|pop_local q|push_local q|push_local p|i64.load|i64.store|push_local q|push_i64 8|i64.add|push_local have|push_local n|i64.sub|i64.store|push_local link|push_local q|i64.store|L715:|push_local p|push_local n|call @rt.heap_zero 2|pop_local q|push_local p|pop_local res|push_i64 0|pop_local p|br L716|L713:|push_local p|pop_local link|push_local p|i64.load|pop_local p|L716:|br L711|L712:|push_local res|push_i64 0|i64.eq|br_ifz L717|push_local n|push_i64 65536|i64.div|call_builtin mem_grow 1|pop_local p|push_local p|push_i64 0|i64.lt|br_ifz L718|push_i64 0|push_i64 12|i64.sub|pop_local res|br L719|L718:|push_local p|push_i64 65536|i64.mul|pop_local res|L719:|L717:|push_local res|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_os_alloc|param n: i64|ret r: i64|push_local n|push_i64 0|i64.le|br_ifz L720|push_i64 0|push_i64 22|i64.sub|pop_local r|br L721|L720:|push_local n|push_i64 65535|i64.add|push_i64 65536|i64.div|push_i64 65536|i64.mul|call @rt.web_pages 1|pop_local r|L721:|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_os_release|param p: i64|param n: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local k: i64|push_i64 0|pop_local k|local size: i64|push_i64 0|pop_local size|local prev: i64|push_i64 0|pop_local prev|local q: i64|push_i64 0|pop_local q|local more: i64|push_i64 0|pop_local more|call_builtin rt_data 0|pop_local d|push_local p|push_i64 4096|i64.lt|push_local n|push_i64 0|i64.le|i64.or|push_local p|push_i64 65535|i64.and|push_i64 0|i64.ne|i64.or|br_ifz L722|push_i64 0|push_i64 22|i64.sub|pop_local r|br L723|L722:|push_local n|push_i64 65535|i64.add|push_i64 65536|i64.div|push_i64 65536|i64.mul|pop_local size|push_i64 0|pop_local prev|push_local d|push_i64 280|i64.add|i64.load|pop_local q|push_i64 1|pop_local more|L724:|push_local more|push_i64 1|i64.eq|br_ifz L725|push_i64 0|pop_local more|push_local q|push_i64 0|i64.ne|br_ifz L726|push_local q|push_local p|i64.lt|br_ifz L727|push_local q|pop_local prev|push_local q|i64.load|pop_local q|push_i64 1|pop_local more|L727:|L726:|br L724|L725:|push_local q|push_i64 0|i64.ne|br_ifz L728|push_local p|push_local size|i64.add|push_local q|i64.eq|br_ifz L729|push_local size|push_local q|push_i64 8|i64.add|i64.load|i64.add|pop_local size|push_local q|i64.load|pop_local q|L729:|L728:|push_i64 0|pop_local k|push_local prev|push_i64 0|i64.ne|br_ifz L730|push_local prev|push_local prev|push_i64 8|i64.add|i64.load|i64.add|push_local p|i64.eq|br_ifz L731|push_i64 1|pop_local k|L731:|L730:|push_local k|push_i64 1|i64.eq|br_ifz L732|push_local prev|push_i64 8|i64.add|push_local prev|push_i64 8|i64.add|i64.load|push_local size|i64.add|i64.store|push_local prev|push_local q|i64.store|br L733|L732:|push_local p|push_local q|i64.store|push_local p|push_i64 8|i64.add|push_local size|i64.store|push_local prev|push_i64 0|i64.ne|br_ifz L734|push_local prev|push_local p|i64.store|br L735|L734:|push_local d|push_i64 280|i64.add|push_local p|i64.store|L735:|L733:|push_i64 0|pop_local r|L723:|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_put_num|param v: i64|param nl: i64|ret r: i64|local end: i64|push_i64 0|pop_local end|local p: i64|push_i64 0|pop_local p|local n: i64|push_i64 0|pop_local n|local q: i64|push_i64 0|pop_local q|call_builtin rt_data 0|push_i64 736|i64.add|pop_local end|push_local end|pop_local p|push_local nl|push_i64 1|i64.eq|br_ifz L736|push_local p|push_i64 1|i64.sub|pop_local p|push_local p|push_i64 0|i64.add|push_i64 10|i64.store8|L736:|push_local v|pop_local n|push_local v|push_i64 0|i64.gt|br_ifz L737|push_i64 0|push_local v|i64.sub|pop_local n|L737:|push_local n|push_i64 10|i64.div|pop_local q|push_local p|push_i64 1|i64.sub|pop_local p|push_local p|push_i64 0|i64.add|push_i64 48|push_local q|push_i64 10|i64.mul|i64.add|push_local n|i64.sub|i64.store8|push_local q|pop_local n|L738:|push_local n|push_i64 0|i64.ne|br_ifz L739|push_local n|push_i64 10|i64.div|pop_local q|push_local p|push_i64 1|i64.sub|pop_local p|push_local p|push_i64 0|i64.add|push_i64 48|push_local q|push_i64 10|i64.mul|i64.add|push_local n|i64.sub|i64.store8|push_local q|pop_local n|br L738|L739:|push_local v|push_i64 0|i64.lt|br_ifz L740|push_local p|push_i64 1|i64.sub|pop_local p|push_local p|push_i64 0|i64.add|push_i64 45|i64.store8|L740:|push_i64 1|push_local p|push_local end|push_local p|i64.sub|call_builtin os_write 3|pop_local p|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_put_str|param s: i64|param nl: i64|ret r: i64|local n: i64|push_i64 0|pop_local n|push_i64 0|pop_local n|L741:|push_local s|push_local n|i64.add|i64.load8_u|push_i64 0|i64.ne|br_ifz L742|push_local n|push_i64 1|i64.add|pop_local n|br L741|L742:|push_local n|push_i64 0|i64.gt|br_ifz L743|push_i64 1|push_local s|push_local n|call_builtin os_write 3|pop_local n|L743:|push_local nl|push_i64 1|i64.eq|br_ifz L744|call_builtin rt_data 0|push_i64 735|i64.add|pop_local n|push_local n|push_i64 0|i64.add|push_i64 10|i64.store8|push_i64 1|push_local n|push_i64 1|call_builtin os_write 3|pop_local n|L744:|push_i64 0|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_println_i64|param v: i64|ret r: i64|push_local v|push_i64 1|call @rt.web_put_num 2|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_print_i64|param v: i64|ret r: i64|push_local v|push_i64 0|call @rt.web_put_num 2|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_println_str|param s: i64|ret r: i64|push_local s|push_i64 1|call @rt.web_put_str 2|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_print_str|param s: i64|ret r: i64|push_local s|push_i64 0|call @rt.web_put_str 2|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_str_eq|param a: i64|param b: i64|ret r: i64|local i: i64|push_i64 0|pop_local i|local c: i64|push_i64 0|pop_local c|local res: i64|push_i64 0|pop_local res|push_i64 0|pop_local i|push_i64 1|pop_local c|push_i64 1|pop_local res|push_local a|push_local b|i64.eq|br_ifz L745|push_i64 0|pop_local c|L745:|push_local c|push_i64 1|i64.eq|local __dfvm_sc: i64|pop_local __dfvm_sc|push_local __dfvm_sc|br_ifz L746|push_local a|push_i64 0|i64.eq|pop_local __dfvm_sc|push_local __dfvm_sc|br_if L747|push_local b|push_i64 0|i64.eq|pop_local __dfvm_sc|L747:|push_local __dfvm_sc|pop_local __dfvm_sc|L746:|push_local __dfvm_sc|br_ifz L748|push_i64 0|pop_local res|push_i64 0|pop_local c|L748:|L749:|push_local c|push_i64 0|i64.ne|br_ifz L750|push_local a|push_local i|i64.add|i64.load8_u|pop_local c|push_local c|push_local b|push_local i|i64.add|i64.load8_u|i64.ne|br_ifz L751|push_i64 0|pop_local res|push_i64 0|pop_local c|L751:|push_local i|push_i64 1|i64.add|pop_local i|br L749|L750:|push_local res|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_os_map_file|param fd: i64|param size: i64|ret r: i64|local p: i64|push_i64 0|pop_local p|local n: i64|push_i64 0|pop_local n|local k: i64|push_i64 0|pop_local k|push_local size|call @rt.web_os_alloc 1|pop_local p|push_i64 0|pop_local k|push_local p|push_i64 0|i64.gt|br_ifz L752|push_local fd|push_i64 0|push_i64 0|call_builtin os_seek 3|pop_local k|push_i64 1|pop_local k|push_i64 0|pop_local n|L753:|push_local k|push_i64 0|i64.gt|br_ifz L754|push_local fd|push_local p|push_local n|i64.add|push_local size|push_local n|i64.sub|call_builtin os_read 3|pop_local k|push_local k|push_i64 0|i64.gt|br_ifz L755|push_local n|push_local k|i64.add|pop_local n|L755:|push_local n|push_local size|i64.ge|br_ifz L756|push_i64 0|pop_local k|L756:|br L753|L754:|push_local k|push_i64 0|i64.lt|br_ifz L757|push_local p|push_local size|call @rt.web_os_release 2|pop_local n|push_local k|pop_local p|L757:|L752:|push_local p|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_coro_create|param f: i64|param n: i64|ret r: i64|local d: i64|push_i64 0|pop_local d|local size: i64|push_i64 0|pop_local size|local c: i64|push_i64 0|pop_local c|call_builtin rt_data 0|pop_local d|push_i64 0|pop_local c|push_local f|push_i64 0|i64.gt|push_local f|push_local d|push_i64 256|i64.add|i64.load|i64.le|i64.and|br_ifz L758|push_local d|push_i64 1024|i64.add|push_local f|push_i64 8|i64.mul|i64.add|i64.load|pop_local size|push_local size|push_i64 0|i64.gt|br_ifz L759|push_i64 72|push_local n|push_i64 8|i64.mul|i64.add|push_i64 136|i64.add|push_local size|i64.le|br_ifz L760|push_local size|call @rt.alloc 1|pop_local c|push_local c|push_i64 0|i64.gt|br_ifz L761|push_local c|push_i64 8|i64.add|push_local f|i64.store|br L762|L761:|push_i64 0|pop_local c|L762:|L760:|L759:|L758:|push_local c|pop_local r|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_stuck|param c: i64|ret r: i64|local kind: i64|push_i64 0|pop_local kind|local ch: i64|push_i64 0|pop_local ch|push_local c|push_i64 32|i64.add|i64.load|pop_local kind|push_i64 0|pop_local r|push_local kind|push_i64 1|i64.eq|push_local kind|push_i64 2|i64.eq|i64.or|push_local kind|push_i64 4|i64.eq|i64.or|br_ifz L763|push_local c|push_i64 40|i64.add|i64.load|pop_local ch|push_local ch|push_i64 40|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L764|push_local kind|push_i64 1|i64.eq|br_ifz L765|push_local ch|push_i64 24|i64.add|i64.load|push_local ch|i64.load|i64.ge|br_ifz L766|push_i64 1|pop_local r|L766:|L765:|push_local kind|push_i64 2|i64.eq|br_ifz L767|push_local ch|push_i64 24|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L768|push_i64 1|pop_local r|L768:|L767:|push_local kind|push_i64 4|i64.eq|br_ifz L769|push_local ch|push_i64 24|i64.add|i64.load|push_i64 0|i64.gt|br_ifz L770|push_i64 1|pop_local r|L770:|L769:|L764:|L763:|push_local r|ret|.endfunc") }
    if g_rtl_web >= 1 { mut r = rt(".func @rt.web_sched_run|param q: i64|ret r: i64|local c: i64|push_i64 0|pop_local c|local res: i64|push_i64 0|pop_local res|local waiting: i64|push_i64 0|pop_local waiting|push_i64 0|pop_local waiting|L771:|push_local q|i64.load|push_i64 0|i64.gt|push_local waiting|push_local q|push_i64 40|i64.add|i64.load|i64.le|i64.and|br_ifz L772|push_local q|push_i64 24|i64.add|call @rt.sched_pop 1|pop_local c|push_local c|push_i64 0|i64.eq|br_ifz L773|push_local q|push_i64 0|i64.store|br L774|L773:|push_local c|call @rt.web_stuck 1|push_i64 1|i64.eq|br_ifz L775|push_local waiting|push_i64 1|i64.add|pop_local waiting|br L776|L775:|push_i64 0|pop_local waiting|push_local c|push_i64 16|i64.add|i64.load|push_i64 0|i64.eq|br_ifz L777|push_local c|call_builtin coro_switch 1|pop_local res|L777:|L776:|push_local c|push_i64 16|i64.add|i64.load|push_i64 0|i64.ne|br_ifz L778|push_local q|push_local c|call @rt.sched_ended 2|pop_local res|push_local q|push_local q|i64.load|push_i64 1|i64.sub|i64.store|br L779|L778:|push_local q|push_i64 24|i64.add|push_local c|call @rt.sched_push 2|pop_local res|L779:|L774:|br L771|L772:|push_i64 0|pop_local res|push_local q|i64.load|push_i64 0|i64.gt|br_ifz L780|push_i64 1|pop_local res|L780:|push_local q|push_i64 96|i64.add|push_local res|i64.store|push_local q|i64.load|pop_local r|push_local r|ret|.endfunc") }
    mut r = 0
}
// <<< runtime text

// Put the runtime text behind the input, in a new buffer: the input, a
// line end, the text.  Names are kept as offsets into g_src, so the
// names read so far stay valid.
fn rtl_load() (r: i64)
{
    let nbuf: i64 = 0
    let i: i64 = 0
    mut nbuf = alloc(g_src_len + g_rtl_len + 16)
    mut i = 0
    while i < g_src_len {
        __byte_store(nbuf, i, __byte_load(g_src, i))
        mut i = i + 1
    }
    __byte_store(nbuf, g_src_len, 10)
    mut g_src = nbuf
    mut g_rtl_start = g_src_len + 1
    mut g_rtl_end = g_rtl_start
    mut g_rtl_copy = 1
    mut r = rt_text()
    mut g_src_len = g_rtl_end
    mut r = 0
}

// The function whose name was read last (symbol idx) belongs to the
// runtime.  Its name is "rt." and then, when it implements a builtin, the
// name of that builtin, with "web_" in front when it is for the web only.
fn rtl_note(idx: i64) (r: i64)
{
    let bid: i64 = 0
    let skip: i64 = 0
    mut skip = 3
    if g_wl > 7 {
        // "web_"
        if __byte_load(g_src, g_ws + 3) == 'w' {
            if __byte_load(g_src, g_ws + 4) == 'e' {
                if __byte_load(g_src, g_ws + 5) == 'b' {
                    if __byte_load(g_src, g_ws + 6) == '_' { mut skip = 7 }
                }
            }
        }
    }
    mut g_ws = g_ws + skip
    mut g_wl = g_wl - skip
    mut bid = builtin_id()
    if word_is("thread_main") == 1 {
        mut bid = 255
    }
    if word_is("io_ready") == 1 {
        mut bid = 254
    }
    if word_is("crash") == 1 {
        mut bid = 253
    }
    mut g_ws = g_ws - skip
    mut g_wl = g_wl + skip
    if bid > 0 {
        __mem_store(g_rtl_sym + bid * 8, idx + 1)
    }
    mut r = 0
}

// The code offset of the function of the runtime noted under number bid
// by rtl_note (0 while phase 1 measures): a builtin, or 255 for
// rt.thread_main, where a new thread starts, 254 for rt.io_ready, 253 for
// rt.crash, which the handler of crashes calls.
fn rtl_sym_off(bid: i64) (r: i64)
{
    let idx: i64 = 0
    mut r = 0
    if g_emit == 1 {
        mut idx = __mem_load(g_rtl_sym + bid * 8)
        if idx == 0 {
            mut r = fail("internal: the runtime has no function for this builtin")
            mut r = 0
        } else {
            mut r = __mem_load(g_sym_val + (idx - 1) * 8)
        }
    }
}

// 1 when the name read last starts with "rt.", the names of the runtime.
fn rtl_name() (r: i64)
{
    mut r = 0
    if g_wl >= 3 {
        if __byte_load(g_src, g_ws) == 'r' {
            if __byte_load(g_src, g_ws + 1) == 't' {
                if __byte_load(g_src, g_ws + 2) == '.' {
                    mut r = 1
                }
            }
        }
    }
}

// A call of builtin g_a with g_b arguments goes to its function in the
// runtime.  Checks the argument count, notes that the runtime is needed
// and returns the code offset of the function (0 while phase 1 measures).
fn rtl_target() (r: i64)
{
    if g_b != rtl_arity(g_a) {
        if rtl_arity(g_a) == 0 {
            mut r = fail("this builtin takes no arguments")
        }
        if rtl_arity(g_a) == 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        if rtl_arity(g_a) == 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        if rtl_arity(g_a) == 3 {
            mut r = fail("this builtin takes 3 arguments")
        }
        if rtl_arity(g_a) == 4 {
            mut r = fail("this builtin takes 4 arguments")
        }
    }
    mut r = rtl_function(g_a)
}

// The code offset of the function of the runtime for builtin bid (0 while
// phase 1 measures), and a note that the runtime is needed: its first
// part for strings and channels (g_rtl_need 1), that and the coroutines
// when the builtin belongs to them (2), the heap (g_rtl_heap), the region
// and slab allocators (g_rtl_mem), the threads (g_rtl_par), the message
// for an index outside a slice (g_rtl_bnd), or the text of numbers
// (g_rtl_num).
fn rtl_function(bid: i64) (r: i64)
{
    let idx: i64 = 0
    let part: i64 = 0
    mut r = 0
    mut part = 1
    if bid >= BI_CORO_CREATE {
        if bid < BI_CHAN_CREATE { mut part = 2 }
    }
    if bid >= BI_SCHED_CREATE {
        if bid <= BI_SCHED_RUN {
            mut part = 2
            mut g_rtl_sch = 1
            mut g_rtl_par = 1
        }
    }
    if bid == BI_SCHED_SET_WORKERS {
        mut part = 2
        mut g_rtl_sch = 1
        mut g_rtl_par = 1
    }
    if bid == BI_CORO_PORT { mut part = 2 }
    if bid == BI_BOUNDS_FAIL {
        mut part = 0
        mut g_rtl_bnd = 1
    }
    if bid >= BI_U2F {
        if bid <= BI_STR_FMT_F32 {
            mut part = 0
            mut g_rtl_num = 1
        }
    }
    if bid >= BI_HEAP_ALLOC {
        if bid <= BI_HEAP_FREE {
            mut part = 0
            mut g_rtl_heap = 1
        }
    }
    if (bid == BI_ALLOC) | (bid == BI_RELEASE) | ((bid >= BI_ARENA_NEW) & (bid <= BI_ARENA_STR)) {
        mut part = 0
        mut g_rtl_heap = 1
    }
    if bid >= BI_REGION_CREATE {
        if bid <= BI_SLAB_DESTROY {
            mut part = 0
            mut g_rtl_mem = 1
        }
        if bid >= BI_ATOMIC_LOAD {
            if bid <= BI_RT_DATA {
                // the channel builtins 94 to 96 belong to the channels
                // of part 1, the rest to the threads
                mut part = 0
                if bid >= BI_CHAN_CLOSE {
                    if bid <= BI_CHAN_WAIT_RECV { mut part = 1 }
                }
                if part == 0 { mut g_rtl_par = 1 }
            }
        }
    }
    if g_rtl_need < part {
        mut g_rtl_need = part
    }
    if g_emit == 1 {
        mut idx = __mem_load(g_rtl_sym + bid * 8)
        if idx == 0 {
            mut r = fail("internal: the runtime has no function for this builtin")
            mut r = 0
        } else {
            mut r = __mem_load(g_sym_val + (idx - 1) * 8)
        }
    }
}

// === Files ===

// Read the whole input file into g_src.  Returns 0, or 1 on failure.
fn load_input(path: i64) (r: i64)
{
    let fd: i64 = 0
    let cap: i64 = 0
    let n: i64 = 0
    let nbuf: i64 = 0
    let i: i64 = 0
    let more: i64 = 0
    mut r = 0
    mut fd = __os_open(path, 0)
    // A failed open returns a negative number, or a small positive error
    // number in a program that the C bootstrap built; 0 to 2 are the
    // standard streams.  A descriptor that cannot be read is caught below.
    if fd < 3 {
        mut r = 1
    } else {
        mut cap = 1048576
        mut g_src = alloc(cap)
        mut g_src_len = 0
        if sys_read(fd, g_src, 0) != 0 {
            mut r = 1
        } else {
            mut more = 1
            while more == 1 {
                if g_src_len + 65536 > cap {
                    mut cap = cap * 2
                    mut nbuf = alloc(cap)
                    mut i = 0
                    while i < g_src_len {
                        __byte_store(nbuf, i, __byte_load(g_src, i))
                        mut i = i + 1
                    }
                    mut g_src = nbuf
                }
                mut n = sys_read(fd, g_src + g_src_len, 65536)
                if n <= 0 {
                    mut more = 0
                } else {
                    mut g_src_len = g_src_len + n
                }
            }
        }
        mut n = sys_close(fd)
    }
}

// Write n bytes at buf to the file path.  Returns 0, or 1 (after saying
// so) on failure.
fn write_file(path: i64, buf: i64, n: i64) (r: i64)
{
    let fd: i64 = 0
    let wrote: i64 = 0
    let c: i64 = 0
    mut fd = __os_create(path, 420)
    mut wrote = 0 - 1
    if fd >= 3 {
        mut wrote = sys_write(fd, buf, n)
        mut c = sys_close(fd)
    }
    if wrote == n {
        mut r = 0
    } else {
        mut r = put(2, "dfvm-as: cannot write ")
        mut r = put(2, path)
        mut r = put_nl(2)
        mut r = 1
    }
}

// The output file is built in g_out.  Memory from alloc is zero, so
// padding only moves the position.
fn o8(v: i64) (r: i64)
{
    __byte_store(g_out, g_out_pos, v & 255)
    mut g_out_pos = g_out_pos + 1
    mut r = 0
}

fn o16(v: i64) (r: i64)
{
    mut r = o8(v)
    mut r = o8(v >> 8)
}

fn o32(v: i64) (r: i64)
{
    mut r = o16(v)
    mut r = o16(v >> 16)
}

fn o64(v: i64) (r: i64)
{
    mut r = o32(v)
    mut r = o32(v >> 32)
}

fn o_align(a: i64) (r: i64)
{
    while (g_out_pos % a) != 0 {
        mut g_out_pos = g_out_pos + 1
    }
    mut r = 0
}

fn o_copy(src: string, n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < n {
        __byte_store(g_out, g_out_pos + i, __byte_load(src, i))
        mut i = i + 1
    }
    mut g_out_pos = g_out_pos + n
    mut r = 0
}

// The string lit and the zero that ends it.
fn o_strz(lit: string) (r: i64)
{
    mut r = o_copy(lit, str_len(lit) + 1)
}

// The string lit in a field of 16 bytes (Mach-O segment and section names).
fn o_name16(lit: string) (r: i64)
{
    let n: i64 = 0
    mut n = str_len(lit)
    mut r = o_copy(lit, n)
    mut g_out_pos = g_out_pos + (16 - n)
    mut r = 0
}

// === Bytecode file ===

// Append the function table entry of symbol idx: the length of the name
// in one byte, the name, and the code offset in four bytes.
fn out_function(idx: i64) (r: i64)
{
    let nl: i64 = 0
    mut nl = __mem_load(g_sym_len + idx * 8)
    mut r = o8(nl)
    mut r = o_copy(g_src + __mem_load(g_sym_ptr + idx * 8), nl)
    mut r = o32(__mem_load(g_sym_val + idx * 8))
}

// Write the .dfvm file: a 32-byte header (the magic "DFVM", then the
// offsets of the code, the string table and the function table, each in
// 8 bytes), the code, the strings and the function table.  Returns 0, or
// 1 on failure.
fn write_bytecode(path: i64) (r: i64)
{
    let i: i64 = 0
    mut g_out = alloc(32 + g_code_size + g_strs_pos + (g_ftop_n + g_fnest_n) * 261 + 16)
    mut g_out_pos = 0
    mut r = o64(0x4d564644)
    mut r = o64(32)
    mut r = o64(32 + g_code_size)
    mut r = o64(32 + g_code_size + g_strs_pos)
    mut r = o_copy(g_code, g_code_size)
    mut r = o_copy(g_strs, g_strs_pos)
    mut i = 0
    while i < g_ftop_n {
        mut r = out_function(__mem_load(g_ftop + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_fnest_n {
        mut r = out_function(__mem_load(g_fnest + i * 8))
        mut i = i + 1
    }
    mut r = write_file(path, g_out, g_out_pos)
}

// === Object files ===
//
// An object file has the code in a text section and, in a data section,
// the globals (8 bytes each, holding their first values) followed by the
// strings.  Its symbols are the functions of the top level, under the
// name "dfvm.NAME" ("_dfvm.NAME" in Mach-O, where every name starts with
// an underscore), the entry point when there is a function main ("_main"
// in Mach-O, "_start" in ELF), and the functions that are called and not
// defined here, which the linker finds in other object files.

// Append a name to the symbol names: the string prefix, then len bytes
// of the input at ptr, then a zero.  Returns the offset of the name.
fn snm_add(prefix: string, ptr: i64, len: i64) (r: i64)
{
    let start: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut start = g_snm_pos
    mut n = str_len(prefix)
    mut i = 0
    while i < n {
        __byte_store(g_snm, g_snm_pos, __byte_load(prefix, i))
        mut g_snm_pos = g_snm_pos + 1
        mut i = i + 1
    }
    mut i = 0
    while i < len {
        __byte_store(g_snm, g_snm_pos, __byte_load(g_src, ptr + i))
        mut g_snm_pos = g_snm_pos + 1
        mut i = i + 1
    }
    __byte_store(g_snm, g_snm_pos, 0)
    mut g_snm_pos = g_snm_pos + 1
    mut r = start
}

// Append a symbol.  kind: 1 = the start of the data, 2 = a function
// defined here (val = code offset), 3 = a function from another file
// (val = external number).
fn osym_add(name: i64, kind: i64, val: i64) (r: i64)
{
    __mem_store(g_osym_name + g_osym_n * 8, name)
    __mem_store(g_osym_kind + g_osym_n * 8, kind)
    __mem_store(g_osym_val + g_osym_n * 8, val)
    mut g_osym_n = g_osym_n + 1
    mut r = 0
}

// 1 when the name of symbol a comes after the name of symbol b.
fn osym_after(a: i64, b: i64) (r: i64)
{
    let pa: i64 = 0
    let pb: i64 = 0
    let ca: i64 = 0
    let cb: i64 = 0
    let more: i64 = 0
    mut pa = g_snm + __mem_load(g_osym_name + a * 8)
    mut pb = g_snm + __mem_load(g_osym_name + b * 8)
    mut r = 0
    mut more = 1
    while more == 1 {
        mut ca = __byte_load(pa, 0)
        mut cb = __byte_load(pb, 0)
        if ca != cb {
            if ca > cb {
                mut r = 1
            }
            mut more = 0
        } else {
            if ca == 0 {
                mut more = 0
            }
        }
        mut pa = pa + 1
        mut pb = pb + 1
    }
}

fn osym_swap_in(table: i64, a: i64, b: i64) (r: i64)
{
    let t: i64 = 0
    mut t = __mem_load(table + a * 8)
    __mem_store(table + a * 8, __mem_load(table + b * 8))
    __mem_store(table + b * 8, t)
    mut r = 0
}

// Sort the symbols lo to hi - 1 by name.  Mach-O lists each group of
// its symbols in that order.  An insertion sort is enough for the few
// thousand functions of a large program.
fn osym_sort(lo: i64, hi: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let more: i64 = 0
    mut i = lo + 1
    while i < hi {
        mut j = i
        mut more = 1
        while more == 1 {
            if j <= lo {
                mut more = 0
            } else {
                if osym_after(j - 1, j) == 1 {
                    mut r = osym_swap_in(g_osym_name, j - 1, j)
                    mut r = osym_swap_in(g_osym_kind, j - 1, j)
                    mut r = osym_swap_in(g_osym_val, j - 1, j)
                    mut j = j - 1
                } else {
                    mut more = 0
                }
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// Build the symbol table: the data symbol (Mach-O; ELF uses the symbol of
// the section), the functions defined here, the functions from other
// files.  g_ext_final then maps an external number to its symbol.
fn build_symbols() (r: i64)
{
    let i: i64 = 0
    let idx: i64 = 0
    let pre: string = 0
    let name: i64 = 0
    let n: i64 = 0
    mut n = g_ftop_n + g_ext_n + g_wx_n + g_cx_n + 8
    mut g_snm = alloc(g_src_len + n * 16 + g_cx_n * 64)
    mut g_osym_name = alloc(n * 8)
    mut g_osym_kind = alloc(n * 8)
    mut g_osym_val = alloc(n * 8)
    mut g_ext_final = alloc(n * 8)
    mut g_snm_pos = 1
    mut g_osym_n = 0
    mut pre = "dfvm."
    if g_os == OS_MACOS {
        mut pre = "_dfvm."
        mut name = snm_add("_dfvm$data", 0, 0)
        mut r = osym_add(name, 1, 0)
    }
    mut g_osym_def = g_osym_n
    mut i = 0
    while i < g_ftop_n {
        mut idx = __mem_load(g_ftop + i * 8)
        mut name = snm_add(pre, __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
        mut r = osym_add(name, 2, __mem_load(g_sym_val + idx * 8))
        mut i = i + 1
    }
    if g_entry_off >= 0 {
        if g_os == OS_MACOS {
            // for iOS _alang_main, so that an app, whose main is Swift's,
            // can hold the program and call it
            if g_plat == PLAT_MACOS {
                mut name = snm_add("_main", 0, 0)
            } else {
                mut name = snm_add("_alang_main", 0, 0)
            }
        } else {
            mut name = snm_add("_start", 0, 0)
        }
        mut r = osym_add(name, 2, g_entry_off)
    }
    if g_libc == 1 {
        // the functions of C of the .export lines
        mut i = 0
        while i < g_wx_n {
            mut idx = __mem_load(g_wx_sym + i * 8)
            mut name = snm_add("_", __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
            mut r = osym_add(name, 2, __mem_load(g_wx_off + i * 8))
            mut i = i + 1
        }
    }
    mut g_osym_undef = g_osym_n
    mut i = 0
    while i < g_ext_n {
        mut idx = __mem_load(g_ext_sym + i * 8)
        mut name = snm_add(pre, __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
        mut r = osym_add(name, 3, i)
        mut i = i + 1
    }
    // the functions of C that the code calls (kind 5); the name is not
    // in the input, so its offset from the input is given to snm_add
    mut i = 0
    while i < g_cx_n {
        mut name = snm_add("_", __mem_load(g_cx_ptr + i * 8) - g_src, __mem_load(g_cx_len + i * 8))
        mut r = osym_add(name, 5, i)
        mut i = i + 1
    }
    if g_os == OS_MACOS {
        mut r = osym_sort(g_osym_def, g_osym_undef)
        mut r = osym_sort(g_osym_undef, g_osym_n)
    }
    mut i = g_osym_undef
    while i < g_osym_n {
        if __mem_load(g_osym_kind + i * 8) == 5 {
            __mem_store(g_cx_final + __mem_load(g_osym_val + i * 8) * 8, i)
        } else {
            __mem_store(g_ext_final + __mem_load(g_osym_val + i * 8) * 8, i)
        }
        mut i = i + 1
    }
    mut r = 0
}

// The size of the data section.  It is never empty, so that the symbol
// every function refers to has something to stand at.  The data of the
// runtime (rt_data), when used, comes behind the strings, and the word of
// the vector kernels (vk_word_off), when there is one, is the last 8
// bytes.
fn data_size() (r: i64)
{
    mut r = g_glob_n * 8 + g_strs_pos
    if g_rt_dat == 1 {
        mut r = rt_data_off() + rt_data_size()
    }
    if g_vk_word == 1 {
        mut r = vk_word_off() + 8
    }
    if r == 0 {
        mut r = 8
    }
}

// The data section: the globals, then the strings, then zeros up to its
// size (the word of the vector kernels starts as 0).
fn o_data() (r: i64)
{
    let i: i64 = 0
    let start: i64 = 0
    mut start = g_out_pos
    mut i = 0
    while i < g_glob_n {
        mut r = o64(__mem_load(g_glob_val + i * 8))
        mut i = i + 1
    }
    mut r = o_copy(g_strs, g_strs_pos)
    mut g_out_pos = start + data_size()
    mut r = 0
}

// --- DWARF: the lines for debuggers ---
//
// An object file whose code has rows (see "Lines and crashes") and at
// least one .file line also gets the rows as DWARF 4, so that gdb and
// lldb show the file and the line of an address, set breakpoints on lines
// and name the functions: .debug_abbrev, .debug_info (one compile unit,
// a subprogram for every function), .debug_line (one sequence for the
// code: the rows, with line 0 for code without a line) and .debug_ranges
// (the pieces of a function whose code another function interrupts, such
// as one with a closure).  dw_build writes the four sections into g_dw,
// one after the other, and notes where an address of the code or an
// offset in another section must be relocated: in ELF by relocations
// against the symbols of the sections, in Mach-O by relocations of the
// addresses (the offsets need none there; the linker does not copy
// these sections, and lldb and dsymutil read them from the object file).
// The names of the files are as the compiler got them, relative to the
// directory "." of the compile unit, so that the output depends on the
// input alone.

// 1 when the object file has the sections; the buffer and where in it
// each section starts (g_dw_end: behind the last); the end of the code
// that the rows cover.
let g_dw_on: i64 = 0
let g_dw: i64 = 0
let g_dw_pos: i64 = 0
let g_dw_info: i64 = 0
let g_dw_line: i64 = 0
let g_dw_ranges: i64 = 0
let g_dw_end: i64 = 0
let g_dw_code_end: i64 = 0
// The relocations: where in g_dw, the kind (1 an address in the code,
// 8 bytes; 2, 3, 4 an offset in .debug_abbrev, .debug_line or
// .debug_ranges, 4 bytes) and the value (the code offset or the offset).
let g_dw_rn: i64 = 0
let g_dw_roff: i64 = 0
let g_dw_rkind: i64 = 0
let g_dw_rval: i64 = 0
// The pieces of the functions: start, end, function, and the file and
// line of the first row of each; then the same sorted by function
// (g_dw_fx: where the pieces of each function start, g_dw_fc: how many).
let g_dw_un: i64 = 0
let g_dw_ua: i64 = 0
let g_dw_ub: i64 = 0
let g_dw_uf: i64 = 0
let g_dw_ui: i64 = 0
let g_dw_ul: i64 = 0
let g_dw_fx: i64 = 0
let g_dw_fc: i64 = 0
let g_dw_sa: i64 = 0
let g_dw_sb: i64 = 0
let g_dw_si: i64 = 0
let g_dw_sl: i64 = 0

fn dw8(v: i64) (r: i64)
{
    __byte_store(g_dw, g_dw_pos, v & 255)
    mut g_dw_pos = g_dw_pos + 1
    mut r = 0
}

fn dw16(v: i64) (r: i64)
{
    mut r = dw8(v)
    mut r = dw8(v >> 8)
}

fn dw32(v: i64) (r: i64)
{
    mut r = dw16(v)
    mut r = dw16(v >> 16)
}

fn dw64(v: i64) (r: i64)
{
    mut r = dw32(v)
    mut r = dw32(v >> 32)
}

// The 32 bits of v at offset at of g_dw (a length known at the end).
fn dw_poke32(at: i64, v: i64) (r: i64)
{
    let k: i64 = 0
    mut k = 0
    while k < 4 {
        __byte_store(g_dw, at + k, (v >> (k * 8)) & 255)
        mut k = k + 1
    }
    mut r = 0
}

// v (0 or more) as an unsigned LEB128.
fn dw_uleb(v: i64) (r: i64)
{
    let x: i64 = 0
    mut x = v
    while x >= 128 {
        mut r = dw8((x & 127) | 128)
        mut x = x >> 7
    }
    mut r = dw8(x)
}

// v as a signed LEB128.  x - b is a multiple of 128, so the division is
// the arithmetic shift for negative numbers as well.
fn dw_sleb(v: i64) (r: i64)
{
    let x: i64 = 0
    let b: i64 = 0
    let more: i64 = 0
    mut x = v
    mut more = 1
    while more == 1 {
        mut b = x & 127
        mut x = (x - b) / 128
        mut more = 0
        if x == 0 {
            if (b & 64) != 0 { mut more = 1 }
        } else {
            if x == 0 - 1 {
                if (b & 64) == 0 { mut more = 1 }
            } else {
                mut more = 1
            }
        }
        if more == 1 {
            mut r = dw8(b | 128)
        } else {
            mut r = dw8(b)
        }
    }
    mut r = 0
}

// The n bytes at p and a zero byte.
fn dw_name(p: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < n {
        mut r = dw8(__byte_load(p, i))
        mut i = i + 1
    }
    mut r = dw8(0)
}

fn dw_strz(lit: string) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < str_len(lit) {
        mut r = dw8(__byte_load(lit, i))
        mut i = i + 1
    }
    mut r = dw8(0)
}

// A relocation of the kind for the field that is written next.
fn dw_rel(kind: i64, v: i64) (r: i64)
{
    __mem_store(g_dw_roff + g_dw_rn * 8, g_dw_pos)
    __mem_store(g_dw_rkind + g_dw_rn * 8, kind)
    __mem_store(g_dw_rval + g_dw_rn * 8, v)
    mut g_dw_rn = g_dw_rn + 1
    mut r = 0
}

// The pieces of the functions, from the rows: row i holds from its
// offset to the next row (the last one to the end of the code); the rows
// of one function that follow each other are one piece.
fn dw_pieces() (r: i64)
{
    let i: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let f: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    mut g_dw_ua = alloc(g_lt_rn * 8 + 8)
    mut g_dw_ub = alloc(g_lt_rn * 8 + 8)
    mut g_dw_uf = alloc(g_lt_rn * 8 + 8)
    mut g_dw_ui = alloc(g_lt_rn * 8 + 8)
    mut g_dw_ul = alloc(g_lt_rn * 8 + 8)
    mut g_dw_un = 0
    mut i = 0
    while i < g_lt_rn {
        mut a = __mem_load(g_lt_ra + i * 8)
        mut f = __mem_load(g_lt_rf + i * 8)
        mut b = g_dw_code_end
        if i + 1 < g_lt_rn {
            mut b = __mem_load(g_lt_ra + (i + 1) * 8)
        }
        if b > g_dw_code_end { mut b = g_dw_code_end }
        if f > 0 {
            if a < b {
                mut n = g_dw_un
                if n > 0 {
                    if __mem_load(g_dw_uf + (n - 1) * 8) == f {
                        if __mem_load(g_dw_ub + (n - 1) * 8) == a {
                            __mem_store(g_dw_ub + (n - 1) * 8, b)
                            mut n = 0 - 1
                        }
                    }
                }
                if n >= 0 {
                    __mem_store(g_dw_ua + n * 8, a)
                    __mem_store(g_dw_ub + n * 8, b)
                    __mem_store(g_dw_uf + n * 8, f)
                    __mem_store(g_dw_ui + n * 8, __mem_load(g_lt_ri + i * 8))
                    __mem_store(g_dw_ul + n * 8, __mem_load(g_lt_rl + i * 8))
                    mut g_dw_un = n + 1
                }
            }
        }
        mut i = i + 1
    }
    // sorted by function, each function's pieces in the order of the code
    mut g_dw_fc = alloc(g_lt_fnn * 8 + 16)
    mut g_dw_fx = alloc(g_lt_fnn * 8 + 16)
    mut g_dw_sa = alloc(g_dw_un * 8 + 8)
    mut g_dw_sb = alloc(g_dw_un * 8 + 8)
    mut g_dw_si = alloc(g_dw_un * 8 + 8)
    mut g_dw_sl = alloc(g_dw_un * 8 + 8)
    mut i = 0
    while i < g_dw_un {
        mut f = __mem_load(g_dw_uf + i * 8)
        __mem_store(g_dw_fc + f * 8, __mem_load(g_dw_fc + f * 8) + 1)
        mut i = i + 1
    }
    mut n = 0
    mut f = 0
    while f <= g_lt_fnn {
        __mem_store(g_dw_fx + f * 8, n)
        mut n = n + __mem_load(g_dw_fc + f * 8)
        __mem_store(g_dw_fc + f * 8, 0)
        mut f = f + 1
    }
    mut i = 0
    while i < g_dw_un {
        mut f = __mem_load(g_dw_uf + i * 8)
        mut k = __mem_load(g_dw_fx + f * 8) + __mem_load(g_dw_fc + f * 8)
        __mem_store(g_dw_sa + k * 8, __mem_load(g_dw_ua + i * 8))
        __mem_store(g_dw_sb + k * 8, __mem_load(g_dw_ub + i * 8))
        __mem_store(g_dw_si + k * 8, __mem_load(g_dw_ui + i * 8))
        __mem_store(g_dw_sl + k * 8, __mem_load(g_dw_ul + i * 8))
        __mem_store(g_dw_fc + f * 8, __mem_load(g_dw_fc + f * 8) + 1)
        mut i = i + 1
    }
    mut r = 0
}

// .debug_abbrev: 1 the compile unit (producer, name, directory, the
// offset of its lines, low and high pc), 2 a function in one piece
// (name, file, line, low and high pc), 3 a function in pieces (name,
// file, line, its ranges); 4 and 5 as 2 and 3 for a function without a
// file and a line (of the runtime or the assembler).
fn dw_abbrev() (r: i64)
{
    let k: i64 = 0
    mut r = dw8(1)
    mut r = dw8(0x11)
    mut r = dw8(1)
    mut r = dw16(0x0825)            // DW_AT_producer, DW_FORM_string
    mut r = dw16(0x0803)            // DW_AT_name
    mut r = dw16(0x081B)            // DW_AT_comp_dir
    mut r = dw16(0x1710)            // DW_AT_stmt_list, DW_FORM_sec_offset
    mut r = dw16(0x0111)            // DW_AT_low_pc, DW_FORM_addr
    mut r = dw16(0x0612)            // DW_AT_high_pc, DW_FORM_data4
    mut r = dw16(0)
    mut k = 2
    while k <= 5 {
        mut r = dw8(k)
        mut r = dw8(0x2E)           // DW_TAG_subprogram
        mut r = dw8(0)
        mut r = dw16(0x0803)        // DW_AT_name
        if k <= 3 {
            mut r = dw16(0x0F3A)    // DW_AT_decl_file, DW_FORM_udata
            mut r = dw16(0x0F3B)    // DW_AT_decl_line
        }
        if (k & 1) == 0 {
            mut r = dw16(0x0111)    // DW_AT_low_pc
            mut r = dw16(0x0612)    // DW_AT_high_pc
        } else {
            mut r = dw16(0x1755)    // DW_AT_ranges, DW_FORM_sec_offset
        }
        mut r = dw16(0)
        mut k = k + 1
    }
    mut r = dw8(0)
}

// .debug_info: the compile unit, named by the first file, and a
// subprogram for every function that has code.
fn dw_info() (r: i64)
{
    let start: i64 = 0
    let f: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let code: i64 = 0
    let roff: i64 = 0
    mut start = g_dw_pos
    mut r = dw32(0)
    mut r = dw16(4)
    mut r = dw_rel(2, 0)
    mut r = dw32(0)
    mut r = dw8(8)
    mut r = dw_uleb(1)
    mut r = dw_strz("alang dfvm-as")
    mut r = dw_name(__mem_load(g_lt_fip), __mem_load(g_lt_fil))
    mut r = dw_strz(".")
    mut r = dw_rel(3, 0)
    mut r = dw32(0)
    mut r = dw_rel(1, 0)
    mut r = dw64(0)
    mut r = dw32(g_dw_code_end)
    mut roff = 0
    mut f = 1
    while f <= g_lt_fnn {
        mut n = __mem_load(g_dw_fc + f * 8)
        mut k = __mem_load(g_dw_fx + f * 8)
        if n >= 1 {
            mut code = 2
            if n > 1 { mut code = 3 }
            if __mem_load(g_dw_si + k * 8) == 0 { mut code = code + 2 }
            mut r = dw_uleb(code)
            mut r = dw_name(__mem_load(g_lt_fp + (f - 1) * 8), __mem_load(g_lt_fl + (f - 1) * 8))
            if code <= 3 {
                mut r = dw_uleb(__mem_load(g_dw_si + k * 8))
                mut r = dw_uleb(__mem_load(g_dw_sl + k * 8))
            }
        }
        if n == 1 {
            mut r = dw_rel(1, __mem_load(g_dw_sa + k * 8))
            mut r = dw64(__mem_load(g_dw_sa + k * 8))
            mut r = dw32(__mem_load(g_dw_sb + k * 8) - __mem_load(g_dw_sa + k * 8))
        }
        if n > 1 {
            mut r = dw_rel(4, roff)
            mut r = dw32(roff)
            mut roff = roff + (n + 1) * 16
        }
        mut f = f + 1
    }
    mut r = dw8(0)
    mut r = dw_poke32(start, g_dw_pos - start - 4)
}

// .debug_line: the header (lines advance by 1 to 8 with a step of up to
// 17 bytes in one byte: line_base -5, line_range 14, opcode_base 13), the
// files, and the rows.  The code of a file is in sequences: one starts
// (DW_LNE_set_address) at a row with a file, and ends (DW_LNE_end_sequence)
// at a row of no file or no function (the runtime and the routines of the
// assembler), so that a debugger shows no line there, or at the end of
// the code.
fn dw_lines() (r: i64)
{
    let start: i64 = 0
    let hl: i64 = 0
    let i: i64 = 0
    let a: i64 = 0
    let fi: i64 = 0
    let l: i64 = 0
    let dl: i64 = 0
    let da: i64 = 0
    let op: i64 = 0
    let cur_a: i64 = 0
    let cur_file: i64 = 0
    let cur_line: i64 = 0
    let open: i64 = 0
    mut start = g_dw_pos
    mut r = dw32(0)
    mut r = dw16(4)
    mut hl = g_dw_pos
    mut r = dw32(0)
    mut r = dw8(1)                  // minimum_instruction_length
    mut r = dw8(1)                  // maximum_operations_per_instruction
    mut r = dw8(1)                  // default_is_stmt
    mut r = dw8(0xFB)               // line_base -5
    mut r = dw8(14)                 // line_range
    mut r = dw8(13)                 // opcode_base
    // the arguments of the standard opcodes 1 to 12
    mut r = dw32(0x01010100)
    mut r = dw32(0x00000001)
    mut r = dw32(0x01000001)
    mut r = dw8(0)                  // no include directories
    mut i = 0
    while i < g_lt_fin {
        mut r = dw_name(__mem_load(g_lt_fip + i * 8), __mem_load(g_lt_fil + i * 8))
        mut r = dw8(0)              // the directory of the compile unit
        mut r = dw8(0)              // no time
        mut r = dw8(0)              // no size
        mut i = i + 1
    }
    mut r = dw8(0)
    mut r = dw_poke32(hl, g_dw_pos - hl - 4)
    mut open = 0
    mut i = 0
    while i < g_lt_rn {
        mut a = __mem_load(g_lt_ra + i * 8)
        mut fi = __mem_load(g_lt_ri + i * 8)
        mut l = __mem_load(g_lt_rl + i * 8)
        if __mem_load(g_lt_rf + i * 8) == 0 { mut fi = 0 }
        if a >= g_dw_code_end { mut fi = 0 - 1 }
        if fi <= 0 {
            if open == 1 {
                mut r = dw_end_seq(a, cur_a)
                mut open = 0
            }
        } else {
            if open == 0 {
                // DW_LNE_set_address a; the registers start again
                mut r = dw8(0)
                mut r = dw8(9)
                mut r = dw8(2)
                mut r = dw_rel(1, a)
                mut r = dw64(a)
                mut cur_a = a
                mut cur_file = 1
                mut cur_line = 1
                mut open = 1
            }
            if fi != cur_file {
                mut r = dw8(4)      // DW_LNS_set_file
                mut r = dw_uleb(fi)
                mut cur_file = fi
            }
            mut dl = l - cur_line
            mut da = a - cur_a
            mut op = 256
            if dl >= 0 - 5 {
                if dl <= 8 {
                    if da <= 17 {
                        mut op = (dl + 5) + 14 * da + 13
                    }
                }
            }
            if op <= 255 {
                mut r = dw8(op)
            } else {
                if dl != 0 {
                    mut r = dw8(3)  // DW_LNS_advance_line
                    mut r = dw_sleb(dl)
                }
                if da != 0 {
                    mut r = dw8(2)  // DW_LNS_advance_pc
                    mut r = dw_uleb(da)
                }
                mut r = dw8(1)      // DW_LNS_copy
            }
            mut cur_a = a
            mut cur_line = l
        }
        mut i = i + 1
    }
    if open == 1 {
        mut r = dw_end_seq(g_dw_code_end, cur_a)
    }
    mut r = dw_poke32(start, g_dw_pos - start - 4)
}

// The end of a sequence at the offset a of the code (the address is at
// cur_a): DW_LNS_advance_pc, DW_LNE_end_sequence.
fn dw_end_seq(a: i64, cur_a: i64) (r: i64)
{
    if a > cur_a {
        mut r = dw8(2)
        mut r = dw_uleb(a - cur_a)
    }
    mut r = dw8(0)
    mut r = dw8(1)
    mut r = dw8(1)
}

// .debug_ranges: for every function in pieces its pieces, as offsets
// from the start of the code (the low pc of the compile unit), and 0, 0.
fn dw_ranges() (r: i64)
{
    let f: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let j: i64 = 0
    mut f = 1
    while f <= g_lt_fnn {
        mut n = __mem_load(g_dw_fc + f * 8)
        if n > 1 {
            mut k = __mem_load(g_dw_fx + f * 8)
            mut j = 0
            while j < n {
                mut r = dw64(__mem_load(g_dw_sa + (k + j) * 8))
                mut r = dw64(__mem_load(g_dw_sb + (k + j) * 8))
                mut j = j + 1
            }
            mut r = dw64(0)
            mut r = dw64(0)
        }
        mut f = f + 1
    }
    mut r = 0
}

// The four sections into g_dw, when the code has rows and a file.
fn dw_build() (r: i64)
{
    let size: i64 = 0
    let i: i64 = 0
    mut g_dw_on = 0
    if g_lt_rec == 1 {
        if g_lt_fin > 0 {
            if g_lt_rn > 0 { mut g_dw_on = 1 }
        }
    }
    if g_dw_on == 1 {
        mut g_dw_code_end = g_code_size
        if g_lt_on == 1 { mut g_dw_code_end = g_lt_off }
        mut r = dw_pieces()
        mut size = 4096 + g_lt_fbn + g_lt_fin * 8 + g_lt_rn * 32 + g_dw_un * 16 + g_lt_fnn * 64
        mut i = 0
        while i < g_lt_fnn {
            mut size = size + __mem_load(g_lt_fl + i * 8)
            mut i = i + 1
        }
        mut g_dw = alloc(size)
        // the compile unit 3, a function 1, a sequence 1 (at most one
        // for each function and each place where one ends inside another)
        mut g_dw_roff = alloc(g_lt_fnn * 32 + 64)
        mut g_dw_rkind = alloc(g_lt_fnn * 32 + 64)
        mut g_dw_rval = alloc(g_lt_fnn * 32 + 64)
        mut g_dw_rn = 0
        mut g_dw_pos = 0
        mut r = dw_abbrev()
        mut g_dw_info = g_dw_pos
        mut r = dw_info()
        mut g_dw_line = g_dw_pos
        mut r = dw_lines()
        mut g_dw_ranges = g_dw_pos
        mut r = dw_ranges()
        mut g_dw_end = g_dw_pos
        if g_dw_end > size {
            mut r = fail("internal: the DWARF sections are larger than their memory")
        }
    }
    mut r = 0
}

// --- ELF (Linux) ---

// One section header.  The link, info and entry size fields come from
// g_sh_link, g_sh_info and g_sh_ent, which are set to 0 again.
fn elf_section(name: i64, stype: i64, flags: i64, off: i64, size: i64, align: i64) (r: i64)
{
    mut r = o32(name)
    mut r = o32(stype)
    mut r = o64(flags)
    mut r = o64(0)
    mut r = o64(off)
    mut r = o64(size)
    mut r = o32(g_sh_link)
    mut r = o32(g_sh_info)
    mut r = o64(align)
    mut r = o64(g_sh_ent)
    mut g_sh_link = 0
    mut g_sh_info = 0
    mut g_sh_ent = 0
    mut r = 0
}

// The relocations of the text section, 24 bytes each: offset, symbol and
// type, addend.  Symbol 1 is the data section; the functions from other
// files follow the local symbols (two, or six with DWARF).
fn elf_relocs() (r: i64)
{
    let i: i64 = 0
    let kind: i64 = 0
    let sym: i64 = 0
    let rtype: i64 = 0
    let add: i64 = 0
    mut i = 0
    while i < g_rel_n {
        mut kind = __mem_load(g_rel_kind + i * 8)
        mut sym = 1
        mut add = 0
        mut rtype = 0
        if kind == 1 {
            mut sym = 2 + 4 * g_dw_on + __mem_load(g_ext_final + __mem_load(g_rel_sym + i * 8) * 8)
        }
        if g_isa == ISA_AARCH64 {
            // R_AARCH64_CALL26, R_AARCH64_ADR_PREL_PG_HI21,
            // R_AARCH64_ADD_ABS_LO12_NC
            if kind == 1 { mut rtype = 283 }
            if kind == 2 { mut rtype = 275 }
            if kind == 3 { mut rtype = 277 }
        } else {
            // R_X86_64_PLT32, R_X86_64_PC32; both count from the end of
            // the four bytes they fill
            mut add = 0 - 4
            if kind == 1 { mut rtype = 4 }
            if kind == 2 { mut rtype = 2 }
        }
        mut r = o64(__mem_load(g_rel_off + i * 8))
        mut r = o64((sym << 32) | rtype)
        mut r = o64(add)
        mut i = i + 1
    }
    mut r = 0
}

// The relocations of a DWARF section (sec: g_dw_info or g_dw_line, up
// to end), 24 bytes each: an address of the code against the symbol of
// .text (R_AARCH64_ABS64, R_X86_64_64), an offset against the symbol of
// its section (R_AARCH64_ABS32, R_X86_64_32).
fn elf_dw_relocs(sec: i64, end: i64) (r: i64)
{
    let i: i64 = 0
    let at: i64 = 0
    let kind: i64 = 0
    let rtype: i64 = 0
    mut i = 0
    while i < g_dw_rn {
        mut at = __mem_load(g_dw_roff + i * 8)
        if at >= sec {
            if at < end {
                mut kind = __mem_load(g_dw_rkind + i * 8)
                if kind == 1 {
                    mut rtype = 1
                    if g_isa == ISA_AARCH64 { mut rtype = 257 }
                } else {
                    mut rtype = 10
                    if g_isa == ISA_AARCH64 { mut rtype = 258 }
                }
                mut r = o64(at - sec)
                mut r = o64(((kind + 1) << 32) | rtype)
                mut r = o64(__mem_load(g_dw_rval + i * 8))
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// A local symbol of section sec (STT_SECTION).
fn elf_sec_symbol(sec: i64) (r: i64)
{
    mut r = o32(0)
    mut r = o8(3)
    mut r = o8(0)
    mut r = o16(sec)
    mut r = o64(0)
    mut r = o64(0)
}

// The symbol table, 24 bytes each: the empty symbol, the data section,
// with DWARF the sections .text, .debug_abbrev, .debug_line and
// .debug_ranges (symbols 2 to 5, which the relocations of elf_dw_relocs
// name by their kind + 1), then the symbols of build_symbols.
fn elf_symbols(dw_sec: i64) (r: i64)
{
    let i: i64 = 0
    mut g_out_pos = g_out_pos + 24
    mut r = elf_sec_symbol(3)
    if g_dw_on == 1 {
        mut r = elf_sec_symbol(1)
        mut r = elf_sec_symbol(dw_sec)
        mut r = elf_sec_symbol(dw_sec + 3)
        mut r = elf_sec_symbol(dw_sec + 5)
    }
    mut i = 0
    while i < g_osym_n {
        mut r = o32(__mem_load(g_osym_name + i * 8))
        if __mem_load(g_osym_kind + i * 8) == 2 {
            // a global function in section 1
            mut r = o8(0x12)
            mut r = o8(0)
            mut r = o16(1)
            mut r = o64(__mem_load(g_osym_val + i * 8))
        } else {
            // a global symbol that another file defines
            mut r = o8(0x10)
            mut r = o8(0)
            mut r = o16(0)
            mut r = o64(0)
        }
        mut r = o64(0)
        mut i = i + 1
    }
    mut r = 0
}

// The first 16 bytes of an ELF file: "\x7FELF", 64 bits, little endian,
// version 1, and the system the file is for: 9 says FreeBSD, 0 says
// nothing, which is what Linux files have.
fn elf_ident() (r: i64)
{
    mut r = o32(0x464C457F)
    if g_os == OS_FREEBSD {
        mut r = o32(0x09010102)
    } else {
        mut r = o32(0x00010102)
    }
    mut r = o64(0)
}

// The note that marks a program as one for FreeBSD, 24 bytes: the sizes
// of the name (8) and of the value (4), the kind (1, the ABI tag), the
// name "FreeBSD" and the version of the system the program was made for.
// The kernel of FreeBSD looks for this note to know that a program is its
// own, on aarch64 by nothing else.  1400097 is FreeBSD 14.0; newer
// systems run such a program as well.
fn elf_freebsd_note() (r: i64)
{
    mut r = o32(8)
    mut r = o32(4)
    mut r = o32(1)
    mut r = o_strz("FreeBSD")
    mut r = o32(1400097)
}

// Write an ELF object file.  Sections: 1 .text, 2 .rela.text, 3 .data,
// 4 .symtab, 5 .strtab, 6 .shstrtab, 7 .note.GNU-stack (which tells the
// linker that the stack need not be executable) and, for FreeBSD,
// 8 .note.tag (elf_freebsd_note), which the linker copies into the
// program.  With DWARF (dw_build) six more follow from dw_sec, the next
// number: .debug_abbrev, .debug_info, .rela.debug_info, .debug_line,
// .rela.debug_line, .debug_ranges.
fn write_elf(path: i64) (r: i64)
{
    let text_off: i64 = 0
    let data_off: i64 = 0
    let rela_off: i64 = 0
    let sym_off: i64 = 0
    let str_off: i64 = 0
    let shstr_off: i64 = 0
    let sh_off: i64 = 0
    let note_off: i64 = 0
    let dw_sec: i64 = 0
    let dw_off: i64 = 0
    let ri_off: i64 = 0
    let rl_off: i64 = 0
    let rl_end: i64 = 0
    let nm: i64 = 0
    let nsec: i64 = 0
    mut r = build_symbols()
    mut r = dw_build()
    mut dw_sec = 8
    if g_os == OS_FREEBSD { mut dw_sec = 9 }
    mut nsec = dw_sec
    if g_dw_on == 1 { mut nsec = dw_sec + 6 }
    mut nm = alloc(64)
    mut g_out = alloc(2048 + g_code_size + data_size() + g_rel_n * 24 + g_osym_n * 24 + g_snm_pos + g_dw_end + g_dw_rn * 24)
    mut g_out_pos = 0
    mut r = elf_ident()
    mut r = o16(1)
    if g_isa == ISA_AARCH64 {
        mut r = o16(183)
    } else {
        mut r = o16(62)
    }
    mut r = o32(1)
    mut r = o64(0)
    mut r = o64(0)
    mut r = o64(0)          // offset of the section headers, set below
    mut r = o32(0)
    mut r = o16(64)
    mut r = o16(0)
    mut r = o16(0)
    mut r = o16(64)
    mut r = o16(nsec)
    mut r = o16(6)
    mut text_off = g_out_pos
    mut r = o_copy(g_code, g_code_size)
    mut r = o_align(8)
    mut data_off = g_out_pos
    mut r = o_data()
    mut r = o_align(8)
    mut rela_off = g_out_pos
    mut r = elf_relocs()
    mut sym_off = g_out_pos
    mut r = elf_symbols(dw_sec)
    mut str_off = g_out_pos
    mut r = o_copy(g_snm, g_snm_pos)
    mut shstr_off = g_out_pos
    mut r = o8(0)
    mut r = o_strz(".text")
    mut r = o_strz(".rela.text")
    mut r = o_strz(".data")
    mut r = o_strz(".symtab")
    mut r = o_strz(".strtab")
    mut r = o_strz(".shstrtab")
    mut r = o_strz(".note.GNU-stack")
    if g_os == OS_FREEBSD {
        mut r = o_strz(".note.tag")
    }
    if g_dw_on == 1 {
        // the offsets of the names in .shstrtab, in nm by section
        __mem_store(nm, g_out_pos - shstr_off)
        mut r = o_strz(".debug_abbrev")
        __mem_store(nm + 8, g_out_pos - shstr_off)
        mut r = o_strz(".debug_info")
        __mem_store(nm + 16, g_out_pos - shstr_off)
        mut r = o_strz(".rela.debug_info")
        __mem_store(nm + 24, g_out_pos - shstr_off)
        mut r = o_strz(".debug_line")
        __mem_store(nm + 32, g_out_pos - shstr_off)
        mut r = o_strz(".rela.debug_line")
        __mem_store(nm + 40, g_out_pos - shstr_off)
        mut r = o_strz(".debug_ranges")
    }
    __mem_store(nm + 48, g_out_pos - shstr_off)
    if g_os == OS_FREEBSD {
        mut r = o_align(4)
        mut note_off = g_out_pos
        mut r = elf_freebsd_note()
    }
    if g_dw_on == 1 {
        mut dw_off = g_out_pos
        mut r = o_copy(g_dw, g_dw_end)
        mut r = o_align(8)
        mut ri_off = g_out_pos
        mut r = elf_dw_relocs(g_dw_info, g_dw_line)
        mut rl_off = g_out_pos
        mut r = elf_dw_relocs(g_dw_line, g_dw_ranges)
        mut rl_end = g_out_pos
    }
    mut r = o_align(8)
    mut sh_off = g_out_pos
    __mem_store(g_out + 40, sh_off)
    mut g_out_pos = g_out_pos + 64
    mut r = elf_section(1, 1, 6, text_off, g_code_size, 16)
    mut g_sh_link = 4
    mut g_sh_info = 1
    mut g_sh_ent = 24
    mut r = elf_section(7, 4, 0x40, rela_off, sym_off - rela_off, 8)
    mut r = elf_section(18, 1, 3, data_off, data_size(), 8)
    mut g_sh_link = 5
    mut g_sh_info = 2 + 4 * g_dw_on
    mut g_sh_ent = 24
    mut r = elf_section(24, 2, 0, sym_off, str_off - sym_off, 8)
    mut r = elf_section(32, 3, 0, str_off, g_snm_pos, 1)
    mut r = elf_section(40, 3, 0, shstr_off, __mem_load(nm + 48), 1)
    mut r = elf_section(50, 1, 0, shstr_off, 0, 1)
    if g_os == OS_FREEBSD {
        // a note (7) that is part of the program in memory (flag 2)
        mut r = elf_section(66, 7, 2, note_off, 24, 4)
    }
    if g_dw_on == 1 {
        mut r = elf_section(__mem_load(nm), 1, 0, dw_off, g_dw_info, 1)
        mut r = elf_section(__mem_load(nm + 8), 1, 0, dw_off + g_dw_info, g_dw_line - g_dw_info, 1)
        mut g_sh_link = 4
        mut g_sh_info = dw_sec + 1
        mut g_sh_ent = 24
        mut r = elf_section(__mem_load(nm + 16), 4, 0x40, ri_off, rl_off - ri_off, 8)
        mut r = elf_section(__mem_load(nm + 24), 1, 0, dw_off + g_dw_line, g_dw_ranges - g_dw_line, 1)
        mut g_sh_link = 4
        mut g_sh_info = dw_sec + 3
        mut g_sh_ent = 24
        mut r = elf_section(__mem_load(nm + 32), 4, 0x40, rl_off, rl_end - rl_off, 8)
        mut r = elf_section(__mem_load(nm + 40), 1, 0, dw_off + g_dw_ranges, g_dw_end - g_dw_ranges, 1)
    }
    mut r = write_file(path, g_out, g_out_pos)
}

// --- Mach-O (macOS, arm64) ---

// Write a Mach-O object file: the header, four load commands (one
// segment with the sections __TEXT,__text and __DATA,__data, the build
// version, the symbol table and its groups), the code, the data, the
// relocations, the symbols and their names.  With DWARF (dw_build) the
// segment has four more sections, __DWARF,__debug_abbrev, __debug_info,
// __debug_line and __debug_ranges, behind the data, and the relocations
// of the addresses in __debug_info and __debug_line follow those of the
// code.
fn write_macho(path: i64) (r: i64)
{
    let data_addr: i64 = 0
    let data_off: i64 = 0
    let rel_off: i64 = 0
    let sym_off: i64 = 0
    let str_off: i64 = 0
    let dsize: i64 = 0
    let hdr: i64 = 0
    let seg_end: i64 = 0
    let dw_addr: i64 = 0
    let ni: i64 = 0
    let nl: i64 = 0
    mut r = build_symbols()
    mut r = dw_build()
    mut dsize = data_size()
    mut hdr = 392 + 320 * g_dw_on
    mut data_addr = ((g_code_size + 7) / 8) * 8
    mut data_off = hdr + data_addr
    mut seg_end = data_addr + dsize
    mut rel_off = data_off + ((dsize + 7) / 8) * 8
    if g_dw_on == 1 {
        mut dw_addr = ((data_addr + dsize + 7) / 8) * 8
        mut seg_end = dw_addr + g_dw_end
        mut rel_off = hdr + ((seg_end + 7) / 8) * 8
        mut ni = macho_dw_relocs(g_dw_info, g_dw_line, 0)
        mut nl = macho_dw_relocs(g_dw_line, g_dw_ranges, 0)
    }
    mut sym_off = rel_off + (g_rel_n + ni + nl) * 8
    mut str_off = sym_off + g_osym_n * 16
    mut g_out = alloc(str_off + g_snm_pos + 64)
    mut g_out_pos = 0
    // header: magic, arm64, object file, 4 load commands of 360 bytes
    // (680 with DWARF)
    mut r = o32(0xFEEDFACF)
    mut r = o32(0x0100000C)
    mut r = o32(0)
    mut r = o32(1)
    mut r = o32(4)
    mut r = o32(hdr - 32)
    mut r = o32(0)
    mut r = o32(0)
    // LC_SEGMENT_64: an object file has one segment without a name
    mut r = o32(0x19)
    mut r = o32(232 + 320 * g_dw_on)
    mut r = o_name16("")
    mut r = o64(0)
    mut r = o64(seg_end)
    mut r = o64(hdr)
    mut r = o64(seg_end)
    mut r = o32(7)
    mut r = o32(7)
    mut r = o32(2 + 4 * g_dw_on)
    mut r = o32(0)
    mut r = o_name16("__text")
    mut r = o_name16("__TEXT")
    mut r = o64(0)
    mut r = o64(g_code_size)
    mut r = o32(hdr)
    mut r = o32(2)
    if g_rel_n == 0 {
        mut r = o32(0)
    } else {
        mut r = o32(rel_off)
    }
    mut r = o32(g_rel_n)
    mut r = o32(0x80000400)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o_name16("__data")
    mut r = o_name16("__DATA")
    mut r = o64(data_addr)
    mut r = o64(dsize)
    mut r = o32(data_off)
    mut r = o32(3)
    mut r = o64(0)
    mut r = o64(0)
    mut r = o64(0)
    if g_dw_on == 1 {
        mut r = macho_dw_section("__debug_abbrev", dw_addr, 0, g_dw_info, hdr, 0, 0)
        mut r = macho_dw_section("__debug_info", dw_addr, g_dw_info, g_dw_line, hdr, rel_off + g_rel_n * 8, ni)
        mut r = macho_dw_section("__debug_line", dw_addr, g_dw_line, g_dw_ranges, hdr, rel_off + (g_rel_n + ni) * 8, nl)
        mut r = macho_dw_section("__debug_ranges", dw_addr, g_dw_ranges, g_dw_end, hdr, 0, 0)
    }
    // LC_BUILD_VERSION: macOS 11.0, or iOS 18.0 (g_plat: 2 a device,
    // 7 the simulator)
    mut r = o32(0x32)
    mut r = o32(24)
    mut r = o32(g_plat)
    if g_plat == PLAT_MACOS {
        mut r = o32(0x000B0000)
        mut r = o32(0x000B0000)
    } else {
        mut r = o32(0x00120000)
        mut r = o32(0x00120000)
    }
    mut r = o32(0)
    // LC_SYMTAB
    mut r = o32(2)
    mut r = o32(24)
    mut r = o32(sym_off)
    mut r = o32(g_osym_n)
    mut r = o32(str_off)
    mut r = o32(g_snm_pos)
    // LC_DYSYMTAB: the local symbols, the ones defined here, the ones
    // from other files
    mut r = o32(0xB)
    mut r = o32(80)
    mut r = o32(0)
    mut r = o32(g_osym_def)
    mut r = o32(g_osym_def)
    mut r = o32(g_osym_undef - g_osym_def)
    mut r = o32(g_osym_undef)
    mut r = o32(g_osym_n - g_osym_undef)
    mut g_out_pos = g_out_pos + 48
    mut r = o_copy(g_code, g_code_size)
    mut g_out_pos = data_off
    mut r = o_data()
    if g_dw_on == 1 {
        mut g_out_pos = hdr + dw_addr
        mut r = o_copy(g_dw, g_dw_end)
    }
    mut g_out_pos = rel_off
    mut r = macho_relocs()
    if g_dw_on == 1 {
        mut r = macho_dw_relocs(g_dw_info, g_dw_line, 1)
        mut r = macho_dw_relocs(g_dw_line, g_dw_ranges, 1)
    }
    mut r = macho_symbols(data_addr)
    mut r = o_copy(g_snm, g_snm_pos)
    mut r = write_file(path, g_out, g_out_pos)
}

// The relocations, 8 bytes each: the code offset, then the symbol number
// with the kind in the upper byte (ARM64_RELOC_BRANCH26, PAGE21 and
// PAGEOFF12, each naming its symbol).  Symbol 0 is the data.
fn macho_relocs() (r: i64)
{
    let i: i64 = 0
    let kind: i64 = 0
    mut i = 0
    while i < g_rel_n {
        mut kind = __mem_load(g_rel_kind + i * 8)
        mut r = o32(__mem_load(g_rel_off + i * 8))
        if kind == 1 {
            mut r = o32(__mem_load(g_ext_final + __mem_load(g_rel_sym + i * 8) * 8) | 0x2D000000)
        }
        if kind == 2 {
            mut r = o32(0x3D000000)
        }
        if kind == 3 {
            mut r = o32(0x4C000000)
        }
        if kind == 4 {
            // a call of a function of C
            mut r = o32(__mem_load(g_cx_final + __mem_load(g_rel_sym + i * 8) * 8) | 0x2D000000)
        }
        mut i = i + 1
    }
    mut r = 0
}

// A section of DWARF in the segment: the part from start to end of g_dw,
// which lies at dw_addr in the segment, at hdr + dw_addr in the file;
// relocations at rel, n of them; the attribute S_ATTR_DEBUG.
fn macho_dw_section(name: string, dw_addr: i64, start: i64, end: i64, hdr: i64, rel: i64, n: i64) (r: i64)
{
    mut r = o_name16(name)
    mut r = o_name16("__DWARF")
    mut r = o64(dw_addr + start)
    mut r = o64(end - start)
    mut r = o32(hdr + dw_addr + start)
    mut r = o32(0)
    mut r = o32(rel)
    mut r = o32(n)
    mut r = o32(0x02000000)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(0)
}

// The relocations of the addresses of the code in the part of g_dw from
// sec to end, written when emit is 1: the offset in the section, then
// section 1 (__text), 8 bytes, not by a symbol, ARM64_RELOC_UNSIGNED.
// The address there is the code offset, the address in __text.  The
// offsets in other sections need none.  Returns how many.
fn macho_dw_relocs(sec: i64, end: i64, emit: i64) (r: i64)
{
    let i: i64 = 0
    let at: i64 = 0
    let n: i64 = 0
    mut n = 0
    mut i = 0
    while i < g_dw_rn {
        mut at = __mem_load(g_dw_roff + i * 8)
        if at >= sec {
            if at < end {
                if __mem_load(g_dw_rkind + i * 8) == 1 {
                    if emit == 1 {
                        mut r = o32(at - sec)
                        mut r = o32(0x06000001)
                    }
                    mut n = n + 1
                }
            }
        }
        mut i = i + 1
    }
    mut r = n
}

// The symbols, 16 bytes each: name, type, section, description, value.
fn macho_symbols(data_addr: i64) (r: i64)
{
    let i: i64 = 0
    let kind: i64 = 0
    mut i = 0
    while i < g_osym_n {
        mut kind = __mem_load(g_osym_kind + i * 8)
        mut r = o32(__mem_load(g_osym_name + i * 8))
        if kind == 1 {
            // local, in section 2
            mut r = o32(0x020E)
            mut r = o64(data_addr)
        }
        if kind == 2 {
            // external, in section 1
            mut r = o32(0x010F)
            mut r = o64(__mem_load(g_osym_val + i * 8))
        }
        if kind >= 3 {
            // external, not defined here (3 of alang, 5 of C)
            mut r = o32(0x0001)
            mut r = o64(0)
        }
        mut i = i + 1
    }
    mut r = 0
}

// === Running the code from memory (--run) ===

// Store the 32 bits of v at addr.
fn poke32(addr: i64, v: i64) (r: i64)
{
    __byte_store(addr, 0, v & 255)
    __byte_store(addr, 1, (v >> 8) & 255)
    __byte_store(addr, 2, (v >> 16) & 255)
    __byte_store(addr, 3, (v >> 24) & 255)
    mut r = 0
}

// Phase 2 wrote the code to g_code and the strings to their place in the
// data, g_run_data bytes further on.  What is left: the first values of
// the globals and the places in the code that hold the address of the
// data.  The linker fills those in for an object file; here the distance
// from each place to the data is known.
fn run_prepare() (r: i64)
{
    let i: i64 = 0
    let off: i64 = 0
    let kind: i64 = 0
    let pages: i64 = 0
    let data: i64 = 0
    mut data = g_code + g_run_data
    mut i = 0
    while i < g_glob_n {
        __mem_store(data + i * 8, __mem_load(g_glob_val + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_rel_n {
        mut off = __mem_load(g_rel_off + i * 8)
        mut kind = __mem_load(g_rel_kind + i * 8)
        if g_isa == ISA_AARCH64 {
            if kind == 2 {
                // adrp x19, data: the distance in pages of 4 KiB.  The
                // memory starts on a page boundary, so the offsets tell.
                mut pages = (g_run_data >> 12) - (off >> 12)
                mut r = poke32(g_code + off, 0x90000013 | ((pages & 3) << 29) | (((pages >> 2) & 524287) << 5))
            }
            // kind 3, add x19, x19, #low 12 bits: the data starts on a
            // page boundary, so the instruction stays as written.
        } else {
            if kind == 2 {
                // lea rbx, [rip + distance from the end of the instruction]
                mut r = poke32(g_code + off, g_run_data - (off + 4))
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// Make the code executable and call its entry point.  The result is the
// exit status of the program.
//
// The memory is never writable and executable at once: it was writable
// while the code was written and loses that when it becomes executable.
// macOS on Apple silicon does not allow both together.  Nothing here
// flushes the instruction cache: all code is written before its pages
// become executable and is not changed afterwards.
fn run_code() (r: i64)
{
    let e: i64 = 0
    mut r = run_prepare()
    // mprotect(code, size, PROT_READ | PROT_EXEC)
    mut e = __os_mprotect(g_code, g_run_data, 5)
    if e != 0 {
        mut r = put(2, "dfvm-as: the system does not allow this program to run code from memory (mprotect failed)")
        mut r = put_nl(2)
        mut r = 1
    } else {
        mut r = __call_fn(g_code + g_entry_off)
        mut r = r & 255
    }
}

// === Executable files (--exec) ===
//
// A whole program in one file, with no linker: the code and the data of
// one DFVM assembly file, laid out for the kernel to load.  The code is
// the same as in an object file.  What the linker would do is done here:
// the data gets its address, and the places in the code that hold that
// address are filled in (exec_patch).  A program in several files still
// goes through object files and the linker.

// Write n bytes at buf to a new file path that can be run (mode 0755).
// An old file is removed first instead of overwritten: macOS remembers
// the signature of a file it has run, and a new file gets the mode even
// where an old one did not have it.
fn write_exec_file(path: i64, buf: i64, n: i64) (r: i64)
{
    let fd: i64 = 0
    let wrote: i64 = 0
    let c: i64 = 0
    mut c = __os_unlink(path)
    mut fd = __os_create(path, 493)
    mut wrote = 0 - 1
    if fd >= 3 {
        mut wrote = sys_write(fd, buf, n)
        mut c = sys_close(fd)
    }
    if wrote == n {
        mut r = 0
    } else {
        mut r = put(2, "dfvm-as: cannot write ")
        mut r = put(2, path)
        mut r = put_nl(2)
        mut r = 1
    }
}

// Fill in the address of the data.  The file is in g_out; code_at and
// data_at are the distances of the code and of the data from the start
// of the program in memory, which starts on a page boundary.  The data
// starts on a page boundary too, so on aarch64 only the first of the two
// instructions (adrp) changes.
fn exec_patch(code_at: i64, data_at: i64) (r: i64)
{
    let i: i64 = 0
    let at: i64 = 0
    let kind: i64 = 0
    let pages: i64 = 0
    mut i = 0
    while i < g_rel_n {
        mut at = code_at + __mem_load(g_rel_off + i * 8)
        mut kind = __mem_load(g_rel_kind + i * 8)
        if kind == 2 {
            if g_isa == ISA_AARCH64 {
                // adrp x19, data: the distance in pages of 4 KiB
                mut pages = (data_at >> 12) - (at >> 12)
                mut r = poke32(g_out + at, 0x90000013 | ((pages & 3) << 29) | (((pages >> 2) & 524287) << 5))
            } else {
                // lea rbx, [rip + distance from the end of the instruction]
                mut r = poke32(g_out + at, data_at - (at + 4))
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// --- ELF (Linux) ---
//
//   file offset 0     file header and 3 program headers (232 bytes)
//   file offset 232   the code
//   next 4 KiB bound  the data: the globals, then the strings
//
// The program is loaded at 4 MiB.  The headers and the code are one
// segment that can be read and executed.  The data is a second segment
// that can be read and written; in memory it lies 64 KiB further on than
// in the file, so the two segments never share a page, whatever the page
// size (4 KiB to 64 KiB).  Nothing can be written and executed.  A
// program for FreeBSD has one more program header and, between the
// headers and the code, the note it points at (elf_freebsd_note).

// One program header.
fn elf_segment(kind: i64, flags: i64, off: i64, addr: i64, size: i64, align: i64) (r: i64)
{
    mut r = o32(kind)
    mut r = o32(flags)
    mut r = o64(off)
    mut r = o64(addr)
    mut r = o64(addr)
    mut r = o64(size)
    mut r = o64(size)
    mut r = o64(align)
}

fn write_elf_exec(path: i64) (r: i64)
{
    let base: i64 = 0
    let code_at: i64 = 0
    let data_off: i64 = 0
    let data_at: i64 = 0
    let dsize: i64 = 0
    let headers: i64 = 0
    mut base = 4194304
    // the file header (64 bytes), 3 program headers of 56 bytes; for
    // FreeBSD a fourth one and the note of 24 bytes
    mut headers = 3
    mut code_at = 232
    if g_os == OS_FREEBSD {
        mut headers = 4
        mut code_at = 312
    }
    mut dsize = data_size()
    mut data_off = ((code_at + g_code_size + 4095) / 4096) * 4096
    mut data_at = data_off + 65536
    mut g_out = alloc(data_off + dsize + 16)
    mut g_out_pos = 0
    mut r = elf_ident()
    // an executable file for aarch64 (183) or x86-64 (62)
    mut r = o16(2)
    if g_isa == ISA_AARCH64 {
        mut r = o16(183)
    } else {
        mut r = o16(62)
    }
    mut r = o32(1)
    // the entry point, the program headers at 64, no section headers
    mut r = o64(base + code_at + g_entry_off)
    mut r = o64(64)
    mut r = o64(0)
    mut r = o32(0)
    mut r = o16(64)
    mut r = o16(56)
    mut r = o16(headers)
    mut r = o16(64)
    mut r = o16(0)
    mut r = o16(0)
    // PT_LOAD, read and execute: the headers and the code
    mut r = elf_segment(1, 5, 0, base, code_at + g_code_size, 65536)
    // PT_LOAD, read and write: the data
    mut r = elf_segment(1, 6, data_off, base + data_at, dsize, 65536)
    // PT_GNU_STACK, read and write: the stack is not executable
    mut r = elf_segment(0x6474E551, 6, 0, 0, 0, 16)
    if g_os == OS_FREEBSD {
        // PT_NOTE, read: the note behind the program headers
        mut r = elf_segment(4, 4, 288, base + 288, 24, 4)
        mut r = elf_freebsd_note()
    }
    mut r = o_copy(g_code, g_code_size)
    mut g_out_pos = data_off
    mut r = o_data()
    mut r = exec_patch(code_at, data_at)
    mut r = write_exec_file(path, g_out, data_off + dsize)
}

// === SHA-256 ===
// Used for the ad-hoc code signature and the LC_UUID of Mach-O executables
// (the same code as in selfhost/parser.al).
// Every word is kept in the low 32 bits of an i64 and masked after each
// addition, so the result does not depend on how the host shifts or
// overflows 64-bit values.
let g_sha_k: i64 = 0
let g_sha_w: i64 = 0
let g_sha_h: i64 = 0
let g_sha_tail: i64 = 0

fn sha_k_set(i: i64, a: i64, b: i64, c: i64, d: i64) (r: i64)
{
    __mem_store(g_sha_k + i * 8, a)
    __mem_store(g_sha_k + i * 8 + 8, b)
    __mem_store(g_sha_k + i * 8 + 16, c)
    __mem_store(g_sha_k + i * 8 + 24, d)
    mut r = 0
}

// Allocate the work buffers and fill in the 64 round constants (once).
fn sha_setup() (r: i64)
{
    if g_sha_k == 0 {
        mut g_sha_k = alloc(512)
        mut g_sha_w = alloc(512)
        mut g_sha_h = alloc(64)
        mut g_sha_tail = alloc(128)
        mut r = sha_k_set(0, 0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5)
        mut r = sha_k_set(4, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5)
        mut r = sha_k_set(8, 0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3)
        mut r = sha_k_set(12, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174)
        mut r = sha_k_set(16, 0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC)
        mut r = sha_k_set(20, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA)
        mut r = sha_k_set(24, 0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7)
        mut r = sha_k_set(28, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967)
        mut r = sha_k_set(32, 0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13)
        mut r = sha_k_set(36, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85)
        mut r = sha_k_set(40, 0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3)
        mut r = sha_k_set(44, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070)
        mut r = sha_k_set(48, 0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5)
        mut r = sha_k_set(52, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3)
        mut r = sha_k_set(56, 0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208)
        mut r = sha_k_set(60, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2)
    }
    mut r = 0
}

// Rotate the 32-bit value x right by n bits (0 < n < 32).
fn sha_rotr(x: i64, n: i64) (r: i64)
{
    mut r = ((x >> n) | (x << (32 - n))) & 4294967295
}

// Message schedule: W[0..15] are the big-endian words of the 64-byte
// block at p, W[16..63] are derived from them.
fn sha_schedule(p: i64) (r: i64)
{
    let i: i64 = 0
    let w: i64 = 0
    let x: i64 = 0
    let s0: i64 = 0
    let s1: i64 = 0
    mut i = 0
    while i < 16 {
        mut w = __byte_load(p, i * 4) << 24
        mut w = w | (__byte_load(p, i * 4 + 1) << 16)
        mut w = w | (__byte_load(p, i * 4 + 2) << 8)
        mut w = w | __byte_load(p, i * 4 + 3)
        __mem_store(g_sha_w + i * 8, w)
        mut i = i + 1
    }
    while i < 64 {
        mut x = __mem_load(g_sha_w + (i - 15) * 8)
        mut s0 = sha_rotr(x, 7) ^ sha_rotr(x, 18) ^ (x >> 3)
        mut x = __mem_load(g_sha_w + (i - 2) * 8)
        mut s1 = sha_rotr(x, 17) ^ sha_rotr(x, 19) ^ (x >> 10)
        mut w = __mem_load(g_sha_w + (i - 16) * 8) + s0
        mut w = w + __mem_load(g_sha_w + (i - 7) * 8) + s1
        __mem_store(g_sha_w + i * 8, w & 4294967295)
        mut i = i + 1
    }
    mut r = 0
}

// Add v into state word i (mod 2^32).
fn sha_h_add(i: i64, v: i64) (r: i64)
{
    __mem_store(g_sha_h + i * 8, (__mem_load(g_sha_h + i * 8) + v) & 4294967295)
    mut r = 0
}

// Compress one 64-byte block at p into the state g_sha_h.
fn sha_block(p: i64) (r: i64)
{
    let i: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    let e: i64 = 0
    let f: i64 = 0
    let g: i64 = 0
    let h: i64 = 0
    let t1: i64 = 0
    let t2: i64 = 0
    mut r = sha_schedule(p)
    mut a = __mem_load(g_sha_h)
    mut b = __mem_load(g_sha_h + 8)
    mut c = __mem_load(g_sha_h + 16)
    mut d = __mem_load(g_sha_h + 24)
    mut e = __mem_load(g_sha_h + 32)
    mut f = __mem_load(g_sha_h + 40)
    mut g = __mem_load(g_sha_h + 48)
    mut h = __mem_load(g_sha_h + 56)
    mut i = 0
    while i < 64 {
        mut t1 = sha_rotr(e, 6) ^ sha_rotr(e, 11) ^ sha_rotr(e, 25)
        mut t1 = t1 + ((e & f) ^ ((e ^ 4294967295) & g))
        mut t1 = t1 + h + __mem_load(g_sha_k + i * 8) + __mem_load(g_sha_w + i * 8)
        mut t1 = t1 & 4294967295
        mut t2 = sha_rotr(a, 2) ^ sha_rotr(a, 13) ^ sha_rotr(a, 22)
        mut t2 = t2 + ((a & b) ^ (a & c) ^ (b & c))
        mut h = g
        mut g = f
        mut f = e
        mut e = (d + t1) & 4294967295
        mut d = c
        mut c = b
        mut b = a
        mut a = (t1 + t2) & 4294967295
        mut i = i + 1
    }
    mut r = sha_h_add(0, a)
    mut r = sha_h_add(1, b)
    mut r = sha_h_add(2, c)
    mut r = sha_h_add(3, d)
    mut r = sha_h_add(4, e)
    mut r = sha_h_add(5, f)
    mut r = sha_h_add(6, g)
    mut r = sha_h_add(7, h)
    mut r = 0
}

// Write the SHA-256 digest (32 bytes) of data[0..len) to out.
fn sha256(data: i64, len: i64, out: i64) (r: i64)
{
    let off: i64 = 0
    let rem: i64 = 0
    let tail_len: i64 = 0
    let bits: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    mut r = sha_setup()
    __mem_store(g_sha_h, 0x6A09E667)
    __mem_store(g_sha_h + 8, 0xBB67AE85)
    __mem_store(g_sha_h + 16, 0x3C6EF372)
    __mem_store(g_sha_h + 24, 0xA54FF53A)
    __mem_store(g_sha_h + 32, 0x510E527F)
    __mem_store(g_sha_h + 40, 0x9B05688C)
    __mem_store(g_sha_h + 48, 0x1F83D9AB)
    __mem_store(g_sha_h + 56, 0x5BE0CD19)
    mut off = 0
    while off + 64 <= len {
        mut r = sha_block(data + off)
        mut off = off + 64
    }
    // Padding: the rest of the data, one 0x80 byte, zeros, and the bit
    // length as a 64-bit big-endian number, in one or two blocks.
    mut rem = len - off
    mut i = 0
    while i < 128 {
        __byte_store(g_sha_tail, i, 0)
        mut i = i + 1
    }
    mut i = 0
    while i < rem {
        __byte_store(g_sha_tail, i, __byte_load(data, off + i))
        mut i = i + 1
    }
    __byte_store(g_sha_tail, rem, 128)
    mut tail_len = 64
    if rem >= 56 {
        mut tail_len = 128
    }
    mut bits = len * 8
    mut i = 0
    while i < 8 {
        __byte_store(g_sha_tail, tail_len - 1 - i, (bits >> (i * 8)) & 255)
        mut i = i + 1
    }
    mut r = sha_block(g_sha_tail)
    if tail_len == 128 {
        mut r = sha_block(g_sha_tail + 64)
    }
    mut i = 0
    while i < 8 {
        mut w = __mem_load(g_sha_h + i * 8)
        __byte_store(out, i * 4, (w >> 24) & 255)
        __byte_store(out, i * 4 + 1, (w >> 16) & 255)
        __byte_store(out, i * 4 + 2, (w >> 8) & 255)
        __byte_store(out, i * 4 + 3, w & 255)
        mut i = i + 1
    }
    mut r = 0
}

// === Mach-O executables (macOS, arm64) ===
//
//   file offset 0      mach_header_64 and 13 load commands (808 bytes)
//   file offset 1024   the code
//   next 16 KiB bound  __DATA: the globals, then the strings
//   next 16 KiB bound  __LINKEDIT: symbol table (__mh_execute_header and
//                      _main), string table, ad-hoc code signature
//
// macOS only starts arm64 programs that are dynamic (LC_LOAD_DYLINKER),
// position independent, list libSystem as a dependency (dyld refuses a
// main executable without it), carry an LC_UUID and are code signed.  All
// of that is written here although the program imports no symbol: its
// input and output are system calls, as in the object file.
//
// The signature is the "ad-hoc, linker-signed" kind that ld and
// `codesign -s -` produce: a SuperBlob holding one CodeDirectory, which
// holds a SHA-256 hash for every 4096-byte page of the file up to the
// signature itself.  The numbers of the signature are big-endian.
//
// The file depends on the input alone: the signing identifier is the
// fixed string "a.out" (what ld uses for its default output name) and the
// UUID is made from a hash of the file.
let g_mx_text: i64 = 0      // size of __TEXT: headers and code, whole pages
let g_mx_data: i64 = 0      // size of __DATA, whole pages
let g_mx_sig_off: i64 = 0
let g_mx_sig_size: i64 = 0
let g_mx_nhash: i64 = 0
let g_mx_uuid_pos: i64 = 0

// The 32 bits of v, most significant byte first.
fn o32be(v: i64) (r: i64)
{
    mut r = o8(v >> 24)
    mut r = o8(v >> 16)
    mut r = o8(v >> 8)
    mut r = o8(v)
}

// The string lit in a field of n bytes.
fn o_name(lit: string, n: i64) (r: i64)
{
    let len: i64 = 0
    mut len = str_len(lit)
    mut r = o_copy(lit, len)
    mut g_out_pos = g_out_pos + (n - len)
    mut r = 0
}

fn mx_layout() (r: i64)
{
    mut g_mx_text = ((1024 + g_code_size + 16383) / 16384) * 16384
    mut g_mx_data = ((data_size() + 16383) / 16384) * 16384
    // __LINKEDIT starts with two symbols of 16 bytes and 32 bytes of
    // names; the signature follows and covers everything in front of it.
    mut g_mx_sig_off = g_mx_text + g_mx_data + 64
    mut g_mx_nhash = (g_mx_sig_off + 4095) / 4096
    // SuperBlob header (12) + one index entry (8) + CodeDirectory (88)
    // + the identifier "a.out" with its zero (6) + the page hashes
    mut g_mx_sig_size = 114 + g_mx_nhash * 32
    mut r = 0
}

// LC_SEGMENT_64 (72 bytes) with the header of nsects sections to follow.
fn mx_segment(name: string, addr: i64, size: i64, off: i64, prot: i64, nsects: i64) (r: i64)
{
    let fsize: i64 = 0
    mut fsize = size
    if prot == 0 {
        // __PAGEZERO has no bytes in the file
        mut fsize = 0
    }
    mut r = o32(0x19)
    mut r = o32(72 + nsects * 80)
    mut r = o_name16(name)
    mut r = o64(addr)
    mut r = o64(size)
    mut r = o64(off)
    mut r = o64(fsize)
    mut r = o32(prot)
    mut r = o32(prot)
    mut r = o32(nsects)
    mut r = o32(0)
}

// section_64 (80 bytes): no relocations.  The code is aligned to 4 bytes
// and marked as instructions, the data is aligned to 8 bytes.
fn mx_section(sect: string, seg: string, addr: i64, size: i64, off: i64, code: i64) (r: i64)
{
    mut r = o_name16(sect)
    mut r = o_name16(seg)
    mut r = o64(addr)
    mut r = o64(size)
    mut r = o32(off)
    if code == 1 {
        mut r = o32(2)
    } else {
        mut r = o32(3)
    }
    mut r = o32(0)
    mut r = o32(0)
    if code == 1 {
        // S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS
        mut r = o32(0x80000400)
    } else {
        mut r = o32(0)
    }
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(0)
}

// mach_header_64 and the four segments.  base is the address of __TEXT
// (4 GiB, right above __PAGEZERO).
fn mx_header_segments(base: i64) (r: i64)
{
    let le_size: i64 = 0
    // magic, CPU_TYPE_ARM64, CPU_SUBTYPE_ARM64_ALL, MH_EXECUTE
    mut r = o32(0xFEEDFACF)
    mut r = o32(0x0100000C)
    mut r = o32(0)
    mut r = o32(2)
    // 13 load commands, 776 bytes
    mut r = o32(13)
    mut r = o32(776)
    // MH_NOUNDEFS | MH_DYLDLINK | MH_TWOLEVEL | MH_PIE
    mut r = o32(0x00200085)
    mut r = o32(0)
    mut r = mx_segment("__PAGEZERO", 0, base, 0, 0, 0)
    mut r = mx_segment("__TEXT", base, g_mx_text, 0, 5, 1)
    mut r = mx_section("__text", "__TEXT", base + 1024, g_code_size, 1024, 1)
    mut r = mx_segment("__DATA", base + g_mx_text, g_mx_data, g_mx_text, 3, 1)
    mut r = mx_section("__data", "__DATA", base + g_mx_text, data_size(), g_mx_text, 0)
    // __LINKEDIT (read only): whole pages in memory, its bytes in the file
    mut le_size = 64 + g_mx_sig_size
    mut r = o32(0x19)
    mut r = o32(72)
    mut r = o_name16("__LINKEDIT")
    mut r = o64(base + g_mx_text + g_mx_data)
    mut r = o64(((le_size + 16383) / 16384) * 16384)
    mut r = o64(g_mx_text + g_mx_data)
    mut r = o64(le_size)
    mut r = o32(1)
    mut r = o32(1)
    mut r = o32(0)
    mut r = o32(0)
}

// The load commands that describe __LINKEDIT and tie the program to dyld.
fn mx_dyld_commands() (r: i64)
{
    let i: i64 = 0
    let le_off: i64 = 0
    mut le_off = g_mx_text + g_mx_data
    // LC_DYLD_INFO_ONLY: no rebases, binds or exports
    mut r = o32(0x80000022)
    mut r = o32(48)
    mut i = 0
    while i < 10 {
        mut r = o32(0)
        mut i = i + 1
    }
    // LC_SYMTAB: 2 symbols, 32 bytes of names
    mut r = o32(2)
    mut r = o32(24)
    mut r = o32(le_off)
    mut r = o32(2)
    mut r = o32(le_off + 32)
    mut r = o32(32)
    // LC_DYSYMTAB: no local symbols, 2 defined external, none undefined
    mut r = o32(0xB)
    mut r = o32(80)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(2)
    mut r = o32(2)
    mut r = o32(0)
    mut i = 0
    while i < 12 {
        mut r = o32(0)
        mut i = i + 1
    }
    // LC_LOAD_DYLINKER
    mut r = o32(0xE)
    mut r = o32(32)
    mut r = o32(12)
    mut r = o_name("/usr/lib/dyld", 20)
}

// LC_UUID, LC_BUILD_VERSION, LC_MAIN, LC_LOAD_DYLIB, LC_CODE_SIGNATURE.
fn mx_main_commands() (r: i64)
{
    // LC_UUID: mx_uuid fills in the 16 bytes
    mut r = o32(0x1B)
    mut r = o32(24)
    mut g_mx_uuid_pos = g_out_pos
    mut g_out_pos = g_out_pos + 16
    // LC_BUILD_VERSION: platform macOS, minos 11.0, sdk 11.0, no tools
    mut r = o32(0x32)
    mut r = o32(24)
    mut r = o32(1)
    mut r = o32(0x000B0000)
    mut r = o32(0x000B0000)
    mut r = o32(0)
    // LC_MAIN: file offset of the entry point, default stack size
    mut r = o32(0x80000028)
    mut r = o32(24)
    mut r = o64(1024 + g_entry_off)
    mut r = o64(0)
    // LC_LOAD_DYLIB libSystem: name offset, timestamp, current and
    // compatibility version 1.0.0
    mut r = o32(0xC)
    mut r = o32(56)
    mut r = o32(24)
    mut r = o32(2)
    mut r = o32(0x00010000)
    mut r = o32(0x00010000)
    mut r = o_name("/usr/lib/libSystem.B.dylib", 32)
    // LC_CODE_SIGNATURE
    mut r = o32(0x1D)
    mut r = o32(16)
    mut r = o32(g_mx_sig_off)
    mut r = o32(g_mx_sig_size)
}

// One nlist_64 entry: a defined external symbol in section 1.
fn mx_symbol(strx: i64, desc: i64, value: i64) (r: i64)
{
    mut r = o32(strx)
    mut r = o8(0x0F)
    mut r = o8(1)
    mut r = o8(desc)
    mut r = o8(0)
    mut r = o64(value)
}

// The symbol table and the names at the start of __LINKEDIT.
fn mx_symtab(base: i64) (r: i64)
{
    mut g_out_pos = g_mx_text + g_mx_data
    // __mh_execute_header is REFERENCED_DYNAMICALLY (0x10), as ld marks it
    mut r = mx_symbol(2, 0x10, base)
    mut r = mx_symbol(22, 0, base + 1024 + g_entry_off)
    mut r = o8(32)
    mut r = o8(0)
    mut r = o_name("__mh_execute_header", 20)
    mut r = o_name("_main", 6)
    mut r = 0
}

// LC_UUID content: the first 16 bytes of the SHA-256 of everything in
// front of the signature (with the UUID still zero), marked as a version
// 3, variant 1 UUID.
fn mx_uuid() (r: i64)
{
    let digest: i64 = 0
    let i: i64 = 0
    mut digest = alloc(32)
    mut r = sha256(g_out, g_mx_sig_off, digest)
    __byte_store(digest, 6, (__byte_load(digest, 6) & 15) | 48)
    __byte_store(digest, 8, (__byte_load(digest, 8) & 63) | 128)
    mut i = 0
    while i < 16 {
        __byte_store(g_out, g_mx_uuid_pos + i, __byte_load(digest, i))
        mut i = i + 1
    }
    mut r = 0
}

// The ad-hoc code signature at g_mx_sig_off.
fn mx_signature() (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    mut g_out_pos = g_mx_sig_off
    // SuperBlob: CSMAGIC_EMBEDDED_SIGNATURE, length, 1 blob
    mut r = o32be(0xFADE0CC0)
    mut r = o32be(g_mx_sig_size)
    mut r = o32be(1)
    // index entry: CSSLOT_CODEDIRECTORY at offset 20
    mut r = o32be(0)
    mut r = o32be(20)
    // CodeDirectory: magic, length, version 2.4, CS_ADHOC | CS_LINKER_SIGNED
    mut r = o32be(0xFADE0C02)
    mut r = o32be(g_mx_sig_size - 20)
    mut r = o32be(0x00020400)
    mut r = o32be(0x00020002)
    // hashOffset, identOffset, nSpecialSlots, nCodeSlots, codeLimit
    mut r = o32be(94)
    mut r = o32be(88)
    mut r = o32be(0)
    mut r = o32be(g_mx_nhash)
    mut r = o32be(g_mx_sig_off)
    // hashSize 32, hashType SHA-256, platform 0, pageSize 2^12
    mut r = o8(32)
    mut r = o8(2)
    mut r = o8(0)
    mut r = o8(12)
    // spare2, scatterOffset, teamOffset, spare3, codeLimit64
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    // execSegBase 0, execSegLimit = size of __TEXT, execSegFlags =
    // CS_EXECSEG_MAIN_BINARY (fields of 64 bits)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(g_mx_text)
    mut r = o32be(0)
    mut r = o32be(1)
    mut r = o_name("a.out", 6)
    // one hash per page of 4096 bytes; the last page ends at the signature
    mut i = 0
    while i < g_mx_nhash {
        mut n = g_mx_sig_off - i * 4096
        if n > 4096 {
            mut n = 4096
        }
        mut r = sha256(g_out + i * 4096, n, g_out + g_out_pos)
        mut g_out_pos = g_out_pos + 32
        mut i = i + 1
    }
    mut r = 0
}

fn write_macho_exec(path: i64) (r: i64)
{
    let base: i64 = 0
    let total: i64 = 0
    mut base = 1 << 32
    mut r = mx_layout()
    mut total = g_mx_sig_off + g_mx_sig_size
    mut g_out = alloc(total + 16384)
    mut g_out_pos = 0
    mut r = mx_header_segments(base)
    mut r = mx_dyld_commands()
    mut r = mx_main_commands()
    mut g_out_pos = 1024
    mut r = o_copy(g_code, g_code_size)
    mut g_out_pos = g_mx_text
    mut r = o_data()
    mut r = exec_patch(1024, g_mx_text)
    mut r = mx_symtab(base)
    mut r = mx_uuid()
    mut r = mx_signature()
    mut r = write_exec_file(path, g_out, total)
}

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
    mut r = put(2, "  --registers=0|1    the values of a .func: all on the machine stack, or in")
    mut r = put_nl(2)
    mut r = put(2, "              registers where the function allows it (the default)")
    mut r = put_nl(2)
    mut r = put(2, "  --functions print every function that has its values on the machine stack")
    mut r = put_nl(2)
    mut r = put(2, "              and why, and how many functions have them in registers")
    mut r = put_nl(2)
    mut r = 2
}

// === Functions of the host as stubs (--host-stubs) ===

// --host-stubs: 1 when the functions of the host get bodies here.
let g_stubs: i64 = 0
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
        } else {
            if c == ':' {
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
        mut r = rt_text()
        mut g_rtl_crash = 0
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
            } else {
                if g_fmt == FMT_RUN {
                    mut r = run_code()
                } else {
                    if g_fmt == FMT_EXEC {
                        if g_os == OS_MACOS {
                            mut r = write_macho_exec(out_path)
                        } else {
                            mut r = write_elf_exec(out_path)
                        }
                    } else {
                        if g_os == OS_MACOS {
                            mut r = write_macho(out_path)
                        } else {
                            mut r = write_elf(out_path)
                        }
                    }
                }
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
        } else {
            if __byte_load(a, i) == 0 {
                mut more = 0
            }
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
    if str_same(arg, "--functions") == 1 {
        mut g_kr_rep = 1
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
        } else {
            if __byte_load(arg, 0) == '-' {
                if str_same(arg, "--run") == 1 {
                    // What follows belongs to the program that is run.
                    mut g_fmt = FMT_RUN
                    mut run_at = i
                    mut i = 64
                } else {
                    if option(arg) == 0 {
                        mut bad = 1
                    }
                }
            } else {
                if in_path == 0 {
                    mut in_path = arg
                } else {
                    if out_path == 0 {
                        mut out_path = arg
                    } else {
                        mut bad = 1
                    }
                }
            }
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
    } else {
        if out_path == 0 { mut bad = 1 }
    }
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
            } else {
                if g_fmt != FMT_OBJECT {
                    if g_plat == PLAT_MACOS {
                        mut r = put(2, "dfvm-as: --libc needs the system linker: use it with --object")
                    } else {
                        mut r = put(2, "dfvm-as: for iOS there is --object only: link the object file with the iOS SDK")
                    }
                    mut r = put_nl(2)
                    mut bad = 1
                }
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
        if bad == 1 {
            mut r = 1
        } else {
            mut r = assemble(in_path, out_path)
        }
    }
}
