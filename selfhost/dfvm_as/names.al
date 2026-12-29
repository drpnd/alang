// DFVM assembler (selfhost/dfvm_as.al): the names of numbers.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Names of numbers ===
//
// The numbers that stand for something in many places of the assembler,
// as constants: where the name stands, the compiler has the number.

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

// The kernel routines (vk_text in kernels.al): 0 to VK_ROUTINES - 1, at
// most 32 (the tables g_vk_use and g_vk_off).
const VK_ROUTINES = 25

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
// frame_new NAME, of a .kernel: the bytes of the local NAME ("local
// NAME: bytes N") set to 0, and their address.
const INS_FRAME_NEW = 330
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
const WOP_BITS = 527        // a: i64.popcnt, i64.clz or i64.ctz (the instruction a) of the value on top
const WOP_FRAME_NEW = 528   // a b: frame_new of the local a, which has b bytes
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
const SYS_PROC_INFO = 49
const SYS_SETITIMER = 50
const SYS_SIGRETURN = 51
const SYS_MKDIR = 52
const SYS_RENAME = 53
const SYS_RMDIR = 54
const SYS_GETDENTS = 55
const SYS_FLOCK = 56
const SYS_GETUID = 57
const SYS_GETGID = 58
const SYS_SETSID = 59
const SYS_CHDIR = 60
const SYS_GETRLIMIT = 61
const SYS_IOCTL = 62
const SYS_LINK = 63
const SYS_FSTAT = 64
const SYS_UNMOUNT = 65
const SYS_SHUTDOWN = 66
const SYS_SENDMSG = 67
const SYS_RECVMSG = 68
const SYS_COUNT = 69        // one more than the highest of them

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
const BI_VEC_F32_TO_Q8K = 122   // vec_f32_to_q8k(dst, src, n): 8-bit vectors in blocks of 256
const BI_VEC_MATVEC_Q4K = 123   // vec_matvec_q4k(dst, w, x, rows, cols): Q4_K rows times a q8k vector
const BI_VEC_MATVEC_Q6K = 124   // vec_matvec_q6k(dst, w, x, rows, cols): Q6_K rows times a q8k vector
const BI_VEC_MATVEC_Q4_0 = 125  // vec_matvec_q4_0(dst, w, x, rows, cols): Q4_0 rows times a q8 vector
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
const BI_SOCKET_SENDTO = 181
const BI_SOCKET_RECVFROM = 182
const BI_IO_WAIT_UNTIL = 183
const BI_HASH_STR = 184
const BI_CATCH_SET = 185     // catch_set(buf): 0, or the code of a catch_jump to buf
const BI_CATCH_JUMP = 186    // catch_jump(buf, code): back to the catch_set of buf
const BI_SELECT = 187        // select(s): the arm of the select of the record s that went (dfvm_rt.al, "select")
const BI_SELECT_TRY = 188    // select_try(s): the same without waiting: -1 when no arm can go
const BI_POPCOUNT = 189      // popcount(x): the number of bits of x that are 1
const BI_CLZ = 190           // clz(x): the number of 0 bits above the highest 1 bit of x; 64 for 0
const BI_CTZ = 191           // ctz(x): the number of 0 bits below the lowest 1 bit of x; 64 for 0
const BI_OS_GETPID = 192     // os_getpid(): the number of the process
const BI_OS_PROC_USAGE = 193 // os_proc_usage(pid, address): macOS: what the kernel counts for a process
const BI_OS_MKDIR = 194      // os_mkdir(path, mode): a new directory
const BI_OS_RENAME = 195     // os_rename(from, to): a file or directory gets another name, in one step
const BI_OS_RMDIR = 196      // os_rmdir(path): an empty directory is gone
const BI_OS_READDIR = 197    // os_readdir(fd, buffer, size, place): the next entries of a directory, as the system writes them
const BI_OS_CREATE_NEW = 198 // os_create_new(path, mode): a new file to write, and an error when there is one
const BI_OS_FLOCK = 199      // os_flock(fd, how): flock, a lock on the whole file
const BI_TARGET_HAS = 200    // target_has(): what the linked extern fns need, the words of needs ("mlx"), a string
const BI_OS_GETUID = 201   // os_getuid(): the user of the process (getuid)
const BI_OS_GETGID = 202   // os_getgid(): its group (getgid)
const BI_OS_SETSID = 203   // os_setsid(): a session of its own (setsid)
const BI_OS_KILL = 204     // os_kill(pid, signal): a signal for a process or, with -pid, a group (kill)
const BI_OS_CHDIR = 205    // os_chdir(path): another working folder (chdir)
const BI_OS_GETRLIMIT = 206 // os_getrlimit(resource, address): a limit of the process, 16 bytes (getrlimit)
const BI_OS_SETITIMER = 207 // os_setitimer(which, new, old): a timer of the process (setitimer)
const BI_OS_FCNTL = 208    // os_fcntl(fd, command, value): fcntl
const BI_OS_IOCTL = 209    // os_ioctl(fd, request, address): ioctl
const BI_OS_LINK = 210     // os_link(from, to): a second name for a file (link; linkat on aarch64 Linux)
const BI_OS_FSTAT = 211    // os_fstat(fd, address): what the system knows of an open file, in its layout (fstat)
const BI_OS_WAIT_TRY = 212 // os_wait_try(pid, address): os_wait that does not wait (wait4 with WNOHANG)
const BI_OS_UNMOUNT = 213  // os_unmount(path, flags): unmount (umount2 on Linux)
const BI_OS_SIGMASK = 214  // os_sigmask(how, set, old): the signals that wait (sigprocmask)
const BI_SOCKET_SHUTDOWN = 215 // socket_shutdown(fd, how): no more sending, receiving or both (shutdown)
const BI_SOCKET_SENDMSG = 216 // socket_sendmsg(fd, message, flags): sendmsg
const BI_SOCKET_RECVMSG = 217 // socket_recvmsg(fd, message, flags): recvmsg

// What the result of a kernel function that is not written yet is
// (g_kpo_op), where it is not an instruction of two operands: of the
// value in the register g_kpo_a and the number g_kpo_b.
const KPO_SHL = 100          // a << b
const KPO_ADD_SHL = 101      // a + (the register b << g_kpo_s)
const KPO_SHR_U = 102        // a >> b without the sign: a / 2^b of numbers without a sign
const KPO_LOW = 103          // the low b bits of a: a % 2^b without a sign, a & (2^b - 1)
const KPO_LOAD = 106         // the value in memory at a + (the register b << g_kpo_s) + g_kpo_d, of the type g_kpo_t (MT_...); b -1: no register
// Not kept for later, but found the same way (k_pow2):
const KPO_DIV = 104          // a / 2^b with the sign
const KPO_REM = 105          // a % 2^b with the sign

// The nodes of a function for the places of its locals (places.al):
const KN_USE = 1             // a local is read (push_local, a .bound or .turns line)
const KN_DEF = 2             // a local is set (pop_local, param)
const KN_TOUCH = 3           // a local is named by another line: read, and perhaps set
const KN_LABEL = 4           // a label (the argument is its number among the labels of kern_weigh)
const KN_BR = 5              // br to a label
const KN_BRC = 6             // br_if or br_ifz to a label
const KN_END = 7             // ret: the path ends
const KN_ROOM = 262144       // the nodes there is room for
const KN_WORDS = 2097152     // the words there are for the sets of all nodes
