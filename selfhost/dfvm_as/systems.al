// DFVM assembler (selfhost/dfvm_as.al): what machine code needs of every system.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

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
    } else if g_fmt == FMT_EXEC {
        mut r = put(2, " is not supported by --exec yet")
    } else {
        mut r = put(2, " is not supported in object files yet")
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
//   49 proc_info (macOS; the number of getpid on the others, which
//      have no such call)
//   50 setitimer and 51 sigreturn (rt_sigreturn on Linux), for the
//      samples of a profile (see "Profiles")
//   52 mkdir (mkdirat on Linux on aarch64), 53 rename (renameat), 54
//      rmdir (unlinkat with AT_REMOVEDIR), 55 the entries of a directory:
//      getdirentries64 (macOS), getdents64 (Linux), getdirentries
//      (FreeBSD), each in the format of its system, 56 flock
//   57 getuid, 58 getgid, 59 setsid, 60 chdir, 61 getrlimit, 62 ioctl, 63
//      link (linkat on Linux on aarch64), 64 fstat (fstat64 on macOS, the
//      fstat of FreeBSD 12), 65 unmount (umount2 on Linux), 66 shutdown,
//      67 sendmsg, 68 recvmsg
// Linux on aarch64 has no open, unlink, poll, mkdir, rename and rmdir:
// the numbers there are those of openat, unlinkat, ppoll, mkdirat,
// renameat and unlinkat, which take other arguments (see os_call).  The Mach calls of macOS have negative numbers.  Exit (5)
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
    if call == SYS_YIELD { mut r = os_pick(-59, 124, 24, 331) }
    if call == SYS_THREAD_START { mut r = os_pick(-47, 220, 56, 455) }
    if call == SYS_TASK_SELF { mut r = -28 }
    if call == SYS_MACH_REPLY_PORT { mut r = -26 }
    if call == SYS_MACH_PORT_DEALLOCATE { mut r = -18 }
    if call == SYS_MACH_PORT_MOD_REFS { mut r = -19 }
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
    if call == SYS_PROC_INFO { mut r = os_pick(336, 172, 39, 20) }
    if call == SYS_SETITIMER { mut r = os_pick(83, 103, 38, 83) }
    if call == SYS_SIGRETURN { mut r = os_pick(184, 139, 15, 417) }
    if call == SYS_MKDIR { mut r = os_pick(136, 34, 83, 136) }
    if call == SYS_RENAME { mut r = os_pick(128, 38, 82, 128) }
    if call == SYS_RMDIR { mut r = os_pick(137, 35, 84, 137) }
    if call == SYS_GETDENTS { mut r = os_pick(344, 61, 217, 554) }
    if call == SYS_FLOCK { mut r = os_pick(131, 32, 73, 131) }
    if call == SYS_GETUID { mut r = os_pick(24, 174, 102, 24) }
    if call == SYS_GETGID { mut r = os_pick(47, 176, 104, 47) }
    if call == SYS_SETSID { mut r = os_pick(147, 157, 112, 147) }
    if call == SYS_CHDIR { mut r = os_pick(12, 49, 80, 12) }
    if call == SYS_GETRLIMIT { mut r = os_pick(194, 163, 97, 194) }
    if call == SYS_IOCTL { mut r = os_pick(54, 29, 16, 54) }
    if call == SYS_LINK { mut r = os_pick(9, 37, 86, 9) }
    if call == SYS_FSTAT { mut r = os_pick(339, 80, 5, 551) }
    if call == SYS_UNMOUNT { mut r = os_pick(159, 39, 166, 22) }
    if call == SYS_SHUTDOWN { mut r = os_pick(134, 210, 48, 134) }
    if call == SYS_SENDMSG { mut r = os_pick(28, 211, 46, 28) }
    if call == SYS_RECVMSG { mut r = os_pick(27, 212, 47, 27) }
}

// A value that the systems do not agree on:
//   1  the flags of mmap for new memory (MAP_PRIVATE | MAP_ANON)
//   2  the flags of open for a new file that is written
//      (O_WRONLY | O_CREAT | O_TRUNC)
//   3  the flag O_NONBLOCK of fcntl
//   4  the first two bytes of the address of an IPv4 socket, as a number:
//      the family (2) in two bytes on Linux, the length (16) and the
//      family in one byte each on macOS and FreeBSD
//   5  the flags of open for a file that must be new
//      (O_WRONLY | O_CREAT | O_EXCL)
fn os_value(what: i64) (r: i64)
{
    mut r = 0
    if what == 1 { mut r = os_pick(4098, 34, 34, 4098) }
    if what == 2 { mut r = os_pick(1537, 577, 577, 1537) }
    if what == 3 { mut r = os_pick(4, 2048, 2048, 4) }
    if what == 4 { mut r = os_pick(528, 2, 2, 528) }
    if what == 5 { mut r = os_pick(2561, 193, 193, 2561) }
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
    __mem_store(g_oc_src + pos * 8, -1)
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
            mut r = oc_num(0, -100)
            mut r = 1
        }
    }
}

// The system calls that DFVM assembly has by name: the builtins 50 to 67,
// 74, 76, 77, 169 to 173, 177 to 180, 192 to 199 and 201 to 217.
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
    // socket_sendto(fd, buffer, size, flags, address, bytes of it) and
    // socket_recvfrom(fd, buffer, size, flags, address, address of its
    // 4-byte size): sendto and recvfrom with the address of the other
    // side, for sockets of datagrams
    if bid == BI_SOCKET_SENDTO { mut r = oc_plain(SYS_SENDTO, 6)  mut r = 1 }
    if bid == BI_SOCKET_RECVFROM { mut r = oc_plain(SYS_RECVFROM, 6)  mut r = 1 }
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
    // os_getpid(): getpid
    if bid == BI_OS_GETPID { mut r = oc_plain(SYS_GETPID, 0)  mut r = 1 }
    if bid == BI_OS_MKDIR {
        // os_mkdir(path, mode); mkdirat takes the directory in front
        mut r = oc_plain(SYS_MKDIR, 2)
        mut r = oc_at()
        mut r = 1
    }
    if bid == BI_OS_RENAME {
        // os_rename(from, to); renameat(-100, from, -100, to) on Linux on
        // aarch64, where both paths have a directory in front
        mut r = oc_plain(SYS_RENAME, 2)
        if g_os == OS_LINUX {
            if g_isa == ISA_AARCH64 {
                mut r = oc_num(0, -100)
                mut r = oc_arg(1, 0)
                mut r = oc_num(2, -100)
                mut r = oc_arg(3, 1)
            }
        }
        mut r = 1
    }
    if bid == BI_OS_RMDIR {
        // os_rmdir(path); unlinkat(-100, path, AT_REMOVEDIR) on Linux on
        // aarch64, AT_REMOVEDIR being 0x200
        mut r = oc_plain(SYS_RMDIR, 1)
        if oc_at() == 1 {
            mut r = oc_num(2, 512)
        }
        mut r = 1
    }
    // os_readdir(fd, buffer, size, place): the next entries of the
    // directory open at fd, as many as fit, in the format of the system
    // (lib/os.al reads the three): getdirentries64 on macOS and
    // getdirentries on FreeBSD write the place they got to at the 8
    // bytes at place, getdents64 of Linux takes three arguments only
    if bid == BI_OS_READDIR { mut r = oc_plain(SYS_GETDENTS, 4)  mut r = 1 }
    if bid == BI_OS_CREATE_NEW {
        // os_create_new(path, mode): open(path, O_WRONLY | O_CREAT |
        // O_EXCL, mode), which fails when there is a file at path
        mut r = oc_plain(SYS_OPEN, 2)
        mut r = oc_num(1, os_value(5))
        mut r = oc_arg(2, 1)
        mut r = oc_at()
        mut r = 1
    }
    // os_flock(fd, how): flock; how is 1 shared, 2 alone, 8 none, with 4
    // for "do not wait", on every system
    if bid == BI_OS_FLOCK { mut r = oc_plain(SYS_FLOCK, 2)  mut r = 1 }
    // The system calls by name 201 to 217: the same call on every
    // system, its number and the values that differ written here.
    // os_getuid(), os_getgid(), os_setsid()
    if bid == BI_OS_GETUID { mut r = oc_plain(SYS_GETUID, 0)  mut r = 1 }
    if bid == BI_OS_GETGID { mut r = oc_plain(SYS_GETGID, 0)  mut r = 1 }
    if bid == BI_OS_SETSID { mut r = oc_plain(SYS_SETSID, 0)  mut r = 1 }
    if bid == BI_OS_KILL {
        // os_kill(pid, signal): kill; that of macOS takes a third
        // argument, 1 for the POSIX way
        mut r = oc_plain(SYS_KILL, 2)
        if g_os == OS_MACOS { mut r = oc_num(2, 1) }
        mut r = 1
    }
    // os_chdir(path), os_getrlimit(resource, address of 16 bytes),
    // os_setitimer(which, new, old), os_fcntl(fd, command, value),
    // os_ioctl(fd, request, address): the numbers of the resources, the
    // commands and the requests are those of the system
    if bid == BI_OS_CHDIR { mut r = oc_plain(SYS_CHDIR, 1)  mut r = 1 }
    if bid == BI_OS_GETRLIMIT { mut r = oc_plain(SYS_GETRLIMIT, 2)  mut r = 1 }
    if bid == BI_OS_SETITIMER { mut r = oc_plain(SYS_SETITIMER, 3)  mut r = 1 }
    if bid == BI_OS_FCNTL { mut r = oc_plain(SYS_FCNTL, 3)  mut r = 1 }
    if bid == BI_OS_IOCTL { mut r = oc_plain(SYS_IOCTL, 3)  mut r = 1 }
    if bid == BI_OS_LINK {
        // os_link(from, to); linkat(-100, from, -100, to, 0) on Linux on
        // aarch64, where both paths have a directory in front
        mut r = oc_plain(SYS_LINK, 2)
        if g_os == OS_LINUX {
            if g_isa == ISA_AARCH64 {
                mut r = oc_num(0, -100)
                mut r = oc_arg(1, 0)
                mut r = oc_num(2, -100)
                mut r = oc_arg(3, 1)
                mut r = oc_num(4, 0)
            }
        }
        mut r = 1
    }
    // os_fstat(fd, address): the layout of the system, 144 bytes on
    // macOS and Linux x86-64, 128 on Linux aarch64, 224 on FreeBSD
    if bid == BI_OS_FSTAT { mut r = oc_plain(SYS_FSTAT, 2)  mut r = 1 }
    if bid == BI_OS_WAIT_TRY {
        // os_wait_try(pid, address of 4 bytes): wait4(pid, address,
        // WNOHANG, 0), WNOHANG being 1 on every system: 0 while the
        // process runs
        mut r = oc_plain(SYS_WAIT4, 2)
        mut r = oc_num(2, 1)
        mut r = oc_num(3, 0)
        mut r = 1
    }
    // os_unmount(path, flags): the flags (MNT_FORCE) are those of the
    // system
    if bid == BI_OS_UNMOUNT { mut r = oc_plain(SYS_UNMOUNT, 2)  mut r = 1 }
    if bid == BI_OS_SIGMASK {
        // os_sigmask(how, set, old): sigprocmask; rt_sigprocmask on Linux,
        // whose sets have 8 bytes; how and the sets are of the system
        mut r = oc_plain(SYS_SIGPROCMASK, 3)
        if g_os == OS_LINUX { mut r = oc_num(3, 8) }
        mut r = 1
    }
    // socket_shutdown(fd, how): how is 0, 1 or 2 everywhere;
    // socket_sendmsg(fd, message, flags), socket_recvmsg(fd, message,
    // flags): the struct msghdr of the system
    if bid == BI_SOCKET_SHUTDOWN { mut r = oc_plain(SYS_SHUTDOWN, 2)  mut r = 1 }
    if bid == BI_SOCKET_SENDMSG { mut r = oc_plain(SYS_SENDMSG, 3)  mut r = 1 }
    if bid == BI_SOCKET_RECVMSG { mut r = oc_plain(SYS_RECVMSG, 3)  mut r = 1 }
    if bid == BI_OS_PROC_USAGE {
        // os_proc_usage(pid, address): what the kernel of macOS counts
        // for a process, 296 bytes (rusage_info_v4) at the address:
        // proc_info(PROC_INFO_CALL_PIDRUSAGE 9, pid, RUSAGE_INFO_V4 4, 0,
        // address, 0), which gives 0.  The other systems have no such
        // call: there it is getpid, which never gives 0.
        mut r = oc_plain(SYS_PROC_INFO, 0)
        mut g_oc_args = 2
        if g_os == OS_MACOS {
            mut r = oc_num(0, 9)
            mut r = oc_arg(1, 0)
            mut r = oc_num(2, 4)
            mut r = oc_num(3, 0)
            mut r = oc_arg(4, 1)
            mut r = oc_num(5, 0)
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
