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
// Import it as import "lib/proc.al".

import "lib/target.al"
import "lib/net.al"

// The number of a system call: on macOS, on Linux x86-64 and aarch64, on
// FreeBSD.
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
    mut r = __syscall(proc_nr(20, 39, 172, 20))
}

// Make the descriptor to a copy of fd.
fn proc_dup(fd: i64, to: i64) (r: i64) {
    if __target_os() == TARGET_LINUX && __target_cpu() == TARGET_AARCH64 {
        mut r = __syscall(24, fd, to, 0)
    } else {
        mut r = __syscall(proc_nr(90, 33, 24, 90), fd, to)
    }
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
    mut r = __syscall(proc_nr(134, 48, 210, 134), fd, 2)
}

// No more sending on the socket fd: the other end reads its end, and this
// one may go on reading.
fn proc_shutdown_send(fd: i64) (r: i64) {
    mut r = __syscall(proc_nr(134, 48, 210, 134), fd, 1)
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
    mut e = __syscall(proc_nr(194, 97, 163, 194), which, lim)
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
            mut k = __syscall(92, fd, 50, p)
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
    if __target_os() == TARGET_LINUX && __target_cpu() == TARGET_AARCH64 {
        // clone with SIGCHLD (17) is fork
        mut r = __syscall(220, 17, 0, 0, 0, 0)
    } else {
        mut r = __syscall(proc_nr(2, 57, 220, 2))
    }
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
        mut e = __syscall(proc_nr(147, 112, 157, 147))
        mut e = proc_follow()
        // out of the way first: fcntl(F_DUPFD) from 4 on
        while i < 4 {
            __mem_store(copy + i * 8, __syscall(proc_nr(92, 72, 25, 92), __mem_load(fds + i * 8), 0, 4))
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
                mut e = __syscall(proc_nr(83, 38, 103, 83), 0, timer, 0)
            }
            mut e = __syscall(proc_nr(12, 80, 49, 12), dir)
            if e >= 0 {
                mut e = __syscall(proc_nr(59, 59, 221, 59), path, argv, env)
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
            mut e = __syscall(proc_nr(7, 61, 260, 7), pid, timer, 0, 0)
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
    let nr: i64 = proc_nr(37, 62, 129, 37)
    mut r = __syscall(nr, 0 - pid, 9, 1)
    // it may not have its session yet
    mut r = __syscall(nr, pid, 9, 1)
}

// The program of the guard pid has ended, or proc_stop has stopped it:
// stop what it has left running and take the guard from the system's
// table.  Its number may belong to another process afterwards.
fn proc_end(pid: i64) (r: i64) {
    mut r = proc_stop(pid)
    mut r = __syscall(proc_nr(7, 61, 260, 7), pid, 0, 0, 0)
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
        mut e = __syscall(proc_nr(147, 112, 157, 147))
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
