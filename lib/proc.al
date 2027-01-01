// lib/proc.al: start programs, wait for their end and stop them (macOS,
// Linux, FreeBSD; not on the web).
//
// proc_start starts a program in a process of its own.  Its descriptors 0
// to 2 are what the caller says, every other one is closed (also those
// above 1023), and its environment is empty.  A second process, the
// guard, waits for the end of the program and then writes how it ended
// into a socket of the caller; so a server that waits for sockets waits
// for programs in the same way.  The guard and the program, with all
// processes that it starts, are a session of their own, and proc_stop
// stops them together.
//
//   let (out, out_its) = proc_sockets()       // for the output
//   let (st, st_its) = proc_sockets()         // for the status
//   let pid = proc_run("/bin/echo", ["echo", "hi"], "/", [out_its, out_its, out_its, st_its], 10)
//   ...  out_its and st_its are closed afterwards
//   ...  net_recv(out, ...) gives the output, 0 at its end
//   ...  net_recv(st, ...) gives the status, 8 bytes: 0 to 255, the exit
//        status, or 256 and the number of the signal that ended the
//        program; nothing when proc_stop was faster
//   proc_end(pid)                             // always, at the end
//
// A program takes the signals that stop it in the same way:
//
//   let (sig, sig_its) = proc_sockets()
//   proc_signals(sig_its)                     // first thing in main
//   ...  net_recv(sig, ...) gives 8 bytes, the number of the signal:
//        SIGTERM 15, SIGINT 2 or SIGHUP 1, which end nothing any more
//
// What runs a service (systemd, launchd, rc.d) stops it with SIGTERM and
// kills it a few seconds later; so a program that waits for sockets
// (net_wait_any) sees the signal among them, says goodbye and ends.  On
// Linux the signals are blocked and read from a signalfd, on macOS and
// FreeBSD ignored and read from a kqueue (EVFILT_SIGNAL); a thread of the
// library writes each into the socket.  On Linux a thread that runs
// before proc_signals is called keeps the old mask and would take a
// signal in the old way, so it is called before the program starts
// threads.  A program started by proc_start gets the signals as they
// were before.
//
// Import it as import "lib/proc.al".

import "lib/target.al"
import "lib/net.al"

// The number of a system call that has no name in DFVM (close_range,
// getcwd, prctl): on macOS, on Linux x86-64 and aarch64, on FreeBSD.
// Every other call is a builtin by name, whose number the assembler
// writes (__os_..., dfvm/ASSEMBLY.md, "System calls").
fn proc_nr(mac: i64, x64: i64, a64: i64, bsd: i64) (r: i64) {
    mut r = mac
    if __target_os() == TARGET_LINUX {
        mut r = a64
        if __target_cpu() == TARGET_X86_64 {
            mut r = x64
        }
    }
    if __target_os() == TARGET_FREEBSD {
        mut r = bsd
    }
}

fn proc_self() (r: i64) {
    mut r = __os_getpid()
}

// === Signals as bytes on a socket ===

const PROC_SIGHUP = 1
const PROC_SIGINT = 2
const PROC_SIGTERM = 15
// The three as a set of signals: the bit of signal n is 1 << (n - 1).
const PROC_SIG_SET = 16387
const PROC_SIG_IGN = 1          // the handler that ignores a signal
const PROC_EVFILT_SIGNAL = 65530   // -6 as the 16 bits of kevent's filter
const PROC_EV_ADD = 1

let g_proc_sig_on: bool = false     // proc_signals was called

// From now on SIGTERM, SIGINT and SIGHUP end nothing: each that comes is
// written as 8 bytes, its number, into the socket fd (the second of
// proc_sockets), by a thread of its own.  0, or a negative error number
// (-16 when it was called before).  Call it before the program starts
// threads.
fn proc_signals(fd: i64) (r: i64) {
    mut r = -16
    if g_proc_sig_on { return }
    mut r = -38
    let src: i64 = -1
    let set: i64 = __alloca(16)
    __mem_store(set, PROC_SIG_SET)
    __mem_store(set + 8, 0)
    if __target_os() == TARGET_LINUX {
        // blocked in this thread (and the threads it starts), then read:
        // rt_sigprocmask(SIG_BLOCK), signalfd4(-1, set, 8, SFD_CLOEXEC)
        mut r = __os_sigmask(0, set, 0)
        if r >= 0 { mut src = __syscall(proc_nr(0, 289, 74, 0), -1, set, 8, 524288) }
    } else if __target_os() == TARGET_MACOS || __target_os() == TARGET_FREEBSD {
        // ignored by the process, seen by a kqueue: kqueue() is 362 on both
        mut r = proc_sig_action(PROC_SIG_IGN)
        if r >= 0 { mut src = __syscall(362) }
        if src >= 0 {
            // the three filters: struct kevent, of 32 bytes on macOS and
            // 64 on FreeBSD, the same in its first 32
            let size: i64 = 32
            if __target_os() == TARGET_FREEBSD { mut size = 64 }
            let ch: i64 = __alloca(192)
            let sigs: i64 = __alloca(32)
            __mem_store(sigs, PROC_SIGHUP)
            __mem_store(sigs + 8, PROC_SIGINT)
            __mem_store(sigs + 16, PROC_SIGTERM)
            for i in 0..3 {
                let k: i64 = ch + i * size
                for w in 0..size / 8 {
                    __mem_store(k + w * 8, 0)
                }
                __mem_store(k, __mem_load(sigs + i * 8))
                __mem_store(k + 8, PROC_EVFILT_SIGNAL | (PROC_EV_ADD << 16))
            }
            mut r = proc_kevent(src, ch, 3, 0, 0)
            if r < 0 {
                let e: i64 = __os_close(src)
                mut src = r
            }
        }
    }
    if src < 0 {
        if r >= 0 { mut r = src }
        return
    }
    if __target_os() == TARGET_MACOS {
        // SO_NOSIGPIPE: a program that closed its end gives an error
        let e: i64 = net_opt(fd, 65535, 4130, 1)
    }
    mut g_proc_sig_on = true
    mut r = 0
    if __thread_spawn(proc_sig_relay, (src << 32) | (fd & 4294967295)) != 1 { mut r = -11 }
}

// The handler of the three signals for this process (sigaction): 1
// ignores them, 0 is what the system does.  Not on Linux.
fn proc_sig_action(handler: i64) (r: i64) {
    let act: i64 = __alloca(32)
    __mem_store(act, handler)
    __mem_store(act + 8, 0)
    __mem_store(act + 16, 0)
    __mem_store(act + 24, 0)
    let sigs: i64 = __alloca(32)
    __mem_store(sigs, PROC_SIGHUP)
    __mem_store(sigs + 8, PROC_SIGINT)
    __mem_store(sigs + 16, PROC_SIGTERM)
    mut r = 0
    for i in 0..3 {
        let e: i64 = 0
        if __target_os() == TARGET_MACOS {
            // struct __sigaction: the handler, sa_tramp, sa_mask, sa_flags
            mut e = __syscall(46, __mem_load(sigs + i * 8), act, 0)
        } else if __target_os() == TARGET_FREEBSD {
            // struct sigaction: the handler, sa_flags, sa_mask
            mut e = __syscall(416, __mem_load(sigs + i * 8), act, 0)
        }
        if e < 0 { mut r = e }
    }
}

// kevent(kq, changes, n, events, m, no time out) of macOS (363) and
// FreeBSD (560).
fn proc_kevent(kq: i64, changes: i64, n: i64, events: i64, m: i64) (r: i64) {
    mut r = -38
    if __target_os() == TARGET_MACOS {
        mut r = __syscall(363, kq, changes, n, events, m, 0)
    } else if __target_os() == TARGET_FREEBSD {
        mut r = __syscall(560, kq, changes, n, events, m, 0)
    }
}

// The thread of proc_signals: the signals from the signalfd or the
// kqueue in the high half of a, into the socket in its low half, until
// that socket fails.
fn proc_sig_relay(a: i64) (r: i64) {
    let src: i64 = a >> 32
    let fd: i64 = a & 4294967295
    let buf: i64 = __alloca(256)
    let out: i64 = __alloca(16)
    let go: bool = true
    mut r = 0
    if __target_os() == TARGET_LINUX {
        // this thread may be one that was made before: block them here too
        __mem_store(out, PROC_SIG_SET)
        __mem_store(out + 8, 0)
        mut r = __os_sigmask(0, out, 0)
    }
    while go {
        if __target_os() == TARGET_LINUX {
            // struct signalfd_siginfo, 128 bytes: the number first
            let n: i64 = __os_read(src, buf, 128)
            if n == 128 {
                mut go = proc_sig_send(fd, out, __mem_load(buf) & 4294967295)
            } else if n != -4 {
                mut go = false
            }
        } else {
            // at most 4 events of 32 or 64 bytes: the signal at +0, how
            // often it came at +16
            let size: i64 = 32
            if __target_os() == TARGET_FREEBSD { mut size = 64 }
            let n: i64 = proc_kevent(src, 0, 0, buf, 4)
            if n > 0 {
                for i in 0..n {
                    let times: i64 = __mem_load(buf + i * size + 16)
                    if times < 1 { mut times = 1 }
                    if times > 8 { mut times = 8 }
                    for t in 0..times {
                        if go { mut go = proc_sig_send(fd, out, __mem_load(buf + i * size)) }
                    }
                }
            } else if n != -4 {
                mut go = false
            }
        }
    }
}

// The signal sig as 8 bytes into the socket fd (buf: room for them):
// false when the socket failed.
fn proc_sig_send(fd: i64, buf: i64, sig: i64) (r: bool) {
    __mem_store(buf, sig)
    let k: i64 = net_send(fd, buf, 8)
    while k == -4 {
        mut k = net_send(fd, buf, 8)
    }
    mut r = k == 8
}

// In a process that fork made: the signals of proc_signals as the system
// has them (a program that it starts should stop on SIGTERM).
fn proc_signals_reset() {
    if !g_proc_sig_on { return }
    if __target_os() == TARGET_LINUX {
        let set: i64 = __alloca(16)
        __mem_store(set, PROC_SIG_SET)
        __mem_store(set + 8, 0)
        // SIG_UNBLOCK is 1 on Linux
        let e: i64 = __os_sigmask(1, set, 0)
    } else {
        let e: i64 = proc_sig_action(0)
    }
}

// Make the descriptor to a copy of fd.
fn proc_dup(fd: i64, to: i64) (r: i64) {
    mut r = __os_dup2(fd, to)
}

// Two connected sockets in the 8 bytes at p (proc_pair_fd): the program
// gets the second.  The first does not block and gives an error in place
// of SIGPIPE.  0, or a negative error number.
fn proc_pair(p: i64) (r: i64) {
    let k: i64 = 0
    // AF_UNIX 1, SOCK_STREAM 1
    mut r = __socket_pair(1, 1, 0, p)
    if r >= 0 {
        mut r = 0
        mut k = __fcntl_set_nonblock(proc_pair_fd(p, 0))
        if __target_os() == TARGET_MACOS {
            mut k = net_opt(proc_pair_fd(p, 0), 65535, 4130, 1)
        }
    }
}

fn proc_pair_fd(p: i64, i: i64) (r: i64) {
    mut r = (__mem_load(p) >> (i * 32)) & 4294967295
}

// proc_pair as two descriptors, mine (that does not block) and the one
// for the program: let (mine, its) = proc_sockets().  Both are the
// error number when there was none.
fn proc_sockets() (mine: i64, its: i64) {
    let p = __malloc(16)
    let e = proc_pair(p)
    mut mine = proc_pair_fd(p, 0)
    mut its = proc_pair_fd(p, 1)
    if e < 0 {
        mut mine = e
        mut its = e
    }
    __release(p, 16)
    return
}

// A folder for its owner alone (nothing happens when it is there).
fn proc_mkdir(path: string) (r: i64) {
    mut r = __os_mkdir(path, 448)
}

fn proc_rename(from: string, to: string) (r: i64) {
    mut r = __os_rename(from, to)
}

// No more data goes to or comes from the socket fd; whoever waits for it
// wakes up.
fn proc_shutdown(fd: i64) (r: i64) {
    mut r = __socket_shutdown(fd, 2)
}

// No more sending on the socket fd: the other end reads its end, and this
// one may go on reading.
fn proc_shutdown_send(fd: i64) (r: i64) {
    mut r = __socket_shutdown(fd, 1)
}

// One more than the highest number that a descriptor of this process can
// have: the limit of the system (getrlimit RLIMIT_NOFILE), at least 1024
// and at most 65536.
fn proc_fd_top() (r: i64) {
    let lim: i64 = __alloca(16)
    let e: i64 = 0
    let which: i64 = 8
    if __target_os() == TARGET_LINUX {
        mut which = 7
    }
    __mem_store(lim, 0)
    mut e = __os_getrlimit(which, lim)
    mut r = __mem_load(lim)
    // RLIM_INFINITY is -1 on Linux
    if e < 0 || r < 0 || r > 65536 {
        mut r = 65536
    }
    if r < 1024 {
        mut r = 1024
    }
}

// Close every descriptor from first on but keep (-1: none): with
// close_range on Linux (5.9 and later) and FreeBSD, else one at a time up
// to proc_fd_top.  A descriptor that stayed open would give a program the
// sockets of the process that started it, and keep them open after that
// one has closed them.
fn proc_close_from(first: i64, keep: i64) (r: i64) {
    let i: i64 = first
    let top: i64 = 0
    let nr: i64 = proc_nr(0, 436, 436, 575)
    let e: i64 = -1
    if __target_os() != TARGET_MACOS {
        if keep >= first {
            mut e = 0
            if keep > first {
                mut e = __syscall(nr, first, keep - 1, 0)
            }
            if e >= 0 {
                mut e = __syscall(nr, keep + 1, 4294967295, 0)
            }
        } else {
            mut e = __syscall(nr, first, 4294967295, 0)
        }
    }
    if e < 0 {
        mut top = proc_fd_top()
        while i < top {
            if i != keep {
                mut e = __os_close(i)
            }
            mut i = i + 1
        }
    }
    mut r = 0
}

// The working folder into the 1024 bytes at p: 1, or 0 when there is no
// name for it.
fn proc_cwd(p: i64) (r: i64) {
    let k: i64 = -1
    if __target_os() == TARGET_MACOS {
        // fcntl(F_GETPATH) of the open folder
        let fd: i64 = __os_open(".", 0)
        if fd >= 0 {
            mut k = __os_fcntl(fd, 50, p)
            mut fd = __os_close(fd)
        }
    } else {
        // getcwd, __getcwd
        mut k = __syscall(proc_nr(0, 79, 17, 326), p, 1024)
    }
    mut r = 1
    if k < 0 {
        mut r = 0
    }
}

fn proc_fork() (r: i64) {
    mut r = __os_fork()
}

// On Linux: end this process when the one that started it ends.
fn proc_follow() (r: i64) {
    mut r = 0
    if __target_os() == TARGET_LINUX {
        // prctl(PR_SET_PDEATHSIG, SIGKILL)
        mut r = __syscall(proc_nr(0, 157, 167, 0), 1, 9, 0, 0, 0)
    }
}

// Start the program in the file path with the argument vector argv
// (addresses of strings, 0 at the end, the program's name first) in the
// folder dir (path and argv are used after the change to dir, so path
// starts with "/").  Its descriptors 0 to 2 are copies of the first three
// words at fds; the status goes to the fourth, which may be the same
// socket as the output: the status is then its last 8 bytes.  After
// seconds (0: never) the signal SIGALRM (14) ends the program.  On Linux
// it also ends when the process that started it ends.
// The number of the guard's process, or a negative error number.  A
// program that cannot be started ends with status 127.  Its environment
// is empty.
fn proc_start(path: string, argv: i64, dir: string, fds: i64, seconds: i64) (r: i64) {
    mut r = proc_start_env(path, argv, 0, dir, fds, seconds)
}

// The same with an environment: envp is the address of the variables
// ("NAME=VALUE", addresses of strings, 0 at the end), or 0 for none.
fn proc_start_env(path: string, argv: i64, envp: i64, dir: string, fds: i64, seconds: i64) (r: i64) {
    let env: i64 = __alloca(16)
    let timer: i64 = __alloca(32)
    let copy: i64 = __alloca(32)
    let me: i64 = proc_self()
    let pid: i64 = 0
    let i: i64 = 0
    let e: i64 = 0
    __mem_store(env, 0)
    if envp != 0 {
        mut env = envp
    }
    __mem_store(timer, 0)
    __mem_store(timer + 8, 0)
    __mem_store(timer + 16, seconds)
    __mem_store(timer + 24, 0)
    mut r = proc_fork()
    // macOS says which of the two processes this is in a second register,
    // so ask for the number
    if r >= 0 && proc_self() != me {
        proc_signals_reset()
        mut e = __os_setsid()
        mut e = proc_follow()
        // out of the way first: fcntl(F_DUPFD) from 4 on
        while i < 4 {
            __mem_store(copy + i * 8, __os_fcntl(__mem_load(fds + i * 8), 0, 4))
            mut i = i + 1
        }
        mut i = 0
        while i < 4 {
            mut e = proc_dup(__mem_load(copy + i * 8), i)
            mut i = i + 1
        }
        mut e = proc_close_from(4, -1)
        mut me = proc_self()
        mut pid = proc_fork()
        if pid >= 0 && proc_self() != me {
            // the program
            mut e = __os_close(3)
            mut e = proc_follow()
            if seconds > 0 {
                // setitimer(ITIMER_REAL), which stays when the program starts
                mut e = __os_setitimer(0, timer, 0)
            }
            mut e = __os_chdir(dir)
            if e >= 0 {
                mut e = __os_exec(path, argv, env)
            }
            __os_exit(127)
        }
        // the guard
        mut i = 0
        while i < 3 {
            mut e = __os_close(i)
            mut i = i + 1
        }
        if pid >= 0 {
            __mem_store(timer, 0)
            mut e = __os_wait(pid, timer)
            let s: i64 = __mem_load(timer) & 65535
            __mem_store(timer, (s >> 8) & 255)
            if (s & 127) != 0 {
                __mem_store(timer, 256 + (s & 127))
            }
            if e == pid {
                mut e = __os_write(3, timer, 8)
            }
        }
        __os_exit(0)
    }
}

// Stop the program of the guard pid and every process that it has started
// (SIGKILL).
// proc_start with the arguments as a slice of strings (the program's
// name first) and the descriptors as a slice: the standard input,
// output and error and the one for the status, as proc_start takes them.
fn proc_run(path: string, args: [string], dir: string, fds: [i64], seconds: i64) (pid: i64) {
    let argv = __malloc((args.len + 1) * 8)
    for i in 0..args.len {
        __mem_store(argv + i * 8, i64(args[i]))
    }
    __mem_store(argv + args.len * 8, 0)
    let f = __malloc(32)
    for i in 0..4 {
        if i < fds.len { __mem_store(f + i * 8, fds[i]) }
    }
    mut pid = proc_start(path, argv, dir, f, seconds)
    __release(argv, (args.len + 1) * 8)
    __release(f, 32)
}

fn proc_stop(pid: i64) (r: i64) {
    mut r = __os_kill(-pid, 9)
    // it may not have its session yet
    mut r = __os_kill(pid, 9)
}

// The program of the guard pid has ended, or proc_stop has stopped it:
// stop what it has left running and take the guard from the system's
// table.  Its number may belong to another process afterwards.
fn proc_end(pid: i64) (r: i64) {
    mut r = proc_stop(pid)
    mut r = __os_wait(pid, 0)
}

// A timer: a process that writes 8 bytes into the socket fd (the second
// one of proc_pair) after ms milliseconds and ends.  Its number, for
// proc_end, or a negative error number.
fn proc_timer(ms: i64, fd: i64) (r: i64) {
    mut r = proc_clock(ms, fd, 1)
}

// The same every ms milliseconds, until proc_end or until nobody has the
// other end of the pair any more.
fn proc_ticker(ms: i64, fd: i64) (r: i64) {
    mut r = proc_clock(ms, fd, -1)
}

// n times, -1: without an end.
fn proc_clock(ms: i64, fd: i64, n: i64) (r: i64) {
    let me: i64 = proc_self()
    let e: i64 = 0
    let a: i64 = __alloca(16)
    mut r = proc_fork()
    if r >= 0 && proc_self() != me {
        proc_signals_reset()
        mut e = __os_setsid()
        mut e = proc_follow()
        mut e = proc_close_from(0, fd)
        __mem_store(a, 0)
        mut e = 0
        while n != 0 && e >= 0 {
            mut e = __poll(0, 0, ms)
            mut e = __os_write(fd, a, 8)
            mut n = n - 1
        }
        __os_exit(0)
    }
}

// Wait ms milliseconds.  Every coroutine of the thread waits.
fn proc_sleep(ms: i64) (r: i64) {
    mut r = __poll(0, 0, ms)
}
