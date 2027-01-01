// lib/tests/service_test.al: what a program that runs as a service needs
// of its system, for lib/tests/service_check.py: the signals that stop it
// as bytes on a socket (proc_signals of lib/proc.al), a wait for several
// sockets (net_wait_any of lib/net.al), the permissions of files
// (os_mode and os_fmode of lib/os.al).
//
//   service_test signals COUNT   proc_signals, then "ready PID"; a line
//                                "signal N" for each of COUNT signals as
//                                they come (10 s each at most, else
//                                "none"); then a shell started by
//                                proc_run that sends itself SIGTERM:
//                                "child STATUS OUTPUT" (271: it ended by
//                                the signal); then "done"
//   service_test waits           net_wait_any on socket pairs: a line for
//                                each case, "NAME RESULT"
//   service_test mode PATH...    "MODE FMODE" for each path (os_mode, and
//                                os_fmode of the path opened to read, or
//                                its error)

import "lib/buf.al"
import "lib/proc.al"
import "lib/os.al"
import "lib/str.al"

fn put(s: string) {
    let n: i64 = os_write_str(1, s)
}

fn put_num(v: i64) {
    let b = make(Buf)
    let e: i64 = buf_init(b, 32)
    mut e = buf_num(b, v)
    let n: i64 = os_write_all(1, buf_view(b))
    buf_free(b)
    free(b)
}

fn number(s: string) (r: i64) {
    mut r = 0
    for ch in str_bytes(s) {
        mut r = r * 10 + ch - '0'
    }
}

fn signals(count: i64) (r: i64) {
    let (sig, its) = proc_sockets()
    let e: i64 = proc_signals(its)
    if e < 0 {
        put("error ")
        put_num(e)
        put("\n")
        mut r = 1
        return
    }
    put("ready ")
    put_num(proc_self())
    put("\n")
    let buf: i64 = __alloca(16)
    for i in 0..count {
        if net_wait(sig, 1, 10000) && net_recv(sig, buf, 8) == 8 {
            put("signal ")
            put_num(__mem_load(buf))
            put("\n")
        } else {
            put("none\n")
        }
    }
    // a second call is refused
    put("again ")
    put_num(proc_signals(its))
    put("\n")
    // a program started now stops on SIGTERM as it would without them
    let (out, out_its) = proc_sockets()
    let (st, st_its) = proc_sockets()
    let pid: i64 = proc_run("/bin/sh", ["sh", "-c", "kill -TERM $$; echo alive"], "/", [out_its, out_its, out_its, st_its], 10)
    mut e = os_close(out_its)
    mut e = os_close(st_its)
    let text = make(Buf)
    mut e = buf_init(text, 64)
    let go: bool = true
    while go && net_wait(out, 1, 10000) {
        mut e = buf_need(text, 64)
        let n: i64 = net_recv(out, buf_ptr(text) + buf_len(text), 64)
        if n > 0 { mut text.len = text.len + n } else { mut go = false }
    }
    let status: i64 = -1
    if net_wait(st, 1, 10000) && net_recv(st, buf, 8) == 8 { mut status = __mem_load(buf) }
    mut e = proc_end(pid)
    put("child ")
    put_num(status)
    put(" ")
    let t: [u8] = buf_view(text)
    let k: i64 = 0
    while k < t.len && t[k] != '\n' {
        mut e = os_write(1, t[k..k + 1])
        mut k = k + 1
    }
    if t.len == 0 { put("-") }
    put("\ndone\n")
    mut r = 0
}

fn case(name: string, v: i64) {
    put(name)
    put(" ")
    put_num(v)
    put("\n")
}

fn waits() (r: i64) {
    let (a0, b0) = proc_sockets()
    let (a1, b1) = proc_sockets()
    let (a2, b2) = proc_sockets()
    let one: i64 = __alloca(16)
    __mem_store(one, 1)
    let t0: i64 = __time_ns()
    case("none", net_wait_any([a0, a1, a2], 1, 100))
    let waited: i64 = (__time_ns() - t0) / 1000000
    let enough: i64 = 0
    if waited >= 90 { mut enough = 1 }
    case("waited_enough", enough)
    let e: i64 = __os_write(b1, one, 1)
    case("second", net_wait_any([a0, a1, a2], 1, 1000))
    mut e = __os_write(b2, one, 1)
    case("first_of_two", net_wait_any([a0, a1, a2], 1, 1000))
    case("minus_one_passed_over", net_wait_any([-1, a2], 1, 1000))
    case("empty", net_wait_any([a0], 1, 0))
    mut e = os_close(b0)
    case("ended", net_wait_any([a0], 1, 1000))
    case("write", net_wait_any([a1, a2], 4, 1000))
    case("no_sockets", net_wait_any(make([i64], 0), 1, 10))
    mut r = 0
}

fn modes(args: [string]) (r: i64) {
    for i in 2..args.len {
        put_num(os_mode(args[i]))
        put(" ")
        let fd: i64 = os_open(args[i])
        if fd >= 0 {
            put_num(os_fmode(fd))
            let e: i64 = os_close(fd)
        } else {
            put_num(fd)
        }
        put("\n")
    }
    mut r = 0
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len > 2 && str_eq(args[1], "signals") { mut r = signals(number(args[2])) }
    if args.len > 1 && str_eq(args[1], "waits") { mut r = waits() }
    if args.len > 1 && str_eq(args[1], "mode") { mut r = modes(args) }
}
