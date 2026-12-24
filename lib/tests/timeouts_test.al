// io_wait_read_for, io_wait_write_for and io_wait_read_until: a wait for a
// descriptor that ends when a time has passed.  On socket pairs: a
// coroutine whose descriptor stays silent gets 0 after its time and not
// before; one whose descriptor gets a byte meanwhile gets the event; 200
// coroutines with times of 10 to 209 ms (N of 10 to 9 + N ms with an
// argument N), on one worker and on four, each
// end not before 10 ms and at most a second after the longest time (a
// busy machine ends a wait late); a descriptor that is ready gives
// its event at once; a wait in a function lets the thread wait in poll
// for that long; a bad descriptor gives -9.  Each check prints a line,
// "ok ..." or "FAIL ...".

import "lib/time.al"

let g_fails: i64 = 0

fn ok(cond: bool, what: string) (r: i64) {
    if cond {
        print("ok ")
    } else {
        print("FAIL ")
        mut g_fails = g_fails + 1
    }
    println(what)
    mut r = 0
}

// two connected sockets without blocking: a + (b << 32)
fn pair() (r: i64) {
    let s: i64 = __malloc(16)
    let e: i64 = __socket_pair(1, 1, 0, s)
    let a: i64 = __mem_load(s) & 4294967295
    let b: i64 = (__mem_load(s) >> 32) & 4294967295
    mut e = __fcntl_set_nonblock(a)
    mut e = __fcntl_set_nonblock(b)
    mut r = a + (b << 32)
}

// waits ms for fd; sends what came and the milliseconds it took, as one
// value, (took << 8) + (e & 255): two sends of one waiter and two of
// another that ends at the same time on another worker come in any order
coro waiter(fd: i64, ms: i64, out: chan<i64>) {
    let t0: i64 = time_clock_ns()
    let e: i64 = io_wait_read_for(fd, ms)
    let took: i64 = (time_clock_ns() - t0) / 1000000
    let s: i64 = chan_send(out, (took << 8) + (e & 255))
}

// waits ms for a descriptor that never gets anything, then writes a byte
// to fd: a coroutine that sleeps
coro later(quiet: i64, ms: i64, fd: i64) {
    let e: i64 = io_wait_read_for(quiet, ms)
    let b: i64 = __malloc(8)
    mut e = __os_write(fd, b, 1)
}

// the same with a time of clock_ns
coro until(fd: i64, t: i64, out: chan<i64>) {
    let e: i64 = io_wait_read_until(fd, t)
    let s: i64 = chan_send(out, e)
    mut s = chan_send(out, (time_clock_ns() - t) / 1000000)
}

coro writable(fd: i64, out: chan<i64>) {
    let e: i64 = io_wait_write_for(fd, 1000)
    let s: i64 = chan_send(out, e)
}

// n coroutines that wait 10 + i ms each, on w workers
fn many(n: i64, w: i64) (r: i64) {
    let q: i64 = sched_new()
    let e: i64 = sched_workers(q, w)
    let out: chan<i64> = chan_new(2 * n)
    let fds: [i64] = make([i64], n)
    for i in 0..n {
        let p: i64 = pair()
        mut fds[i] = p
        sched_spawn(q, coro_new(waiter, p & 4294967295, 10 + i, out))
    }
    mut e = sched_run(q)
    let good: i64 = 0
    for i in 0..n {
        let v: i64 = chan_recv(out)
        let got: i64 = v & 255
        let took: i64 = v >> 8
        if got == 0 && took >= 10 && took <= 10 + n + 1000 { mut good = good + 1 }
    }
    for i in 0..n {
        mut e = __os_close(fds[i] & 4294967295)
        mut e = __os_close(fds[i] >> 32)
    }
    mut r = good
}

// timeouts_test [N]: N coroutines wait at once (200 unless given; an iOS
// app may have 256 descriptors open, and each one has two)
fn main(args: [string]) (r: i64) {
    let many_n: i64 = 200
    if args.len > 1 {
        mut many_n = 0
        let a: string = args[1]
        for i in 0..__str_len(a) {
            mut many_n = many_n * 10 + __byte_load(a, i) - '0'
        }
    }
    let q: i64 = sched_new()
    let out: chan<i64> = chan_new(16)
    // a silent descriptor: 0 after 150 ms
    let p: i64 = pair()
    sched_spawn(q, coro_new(waiter, p & 4294967295, 150, out))
    let e: i64 = sched_run(q)
    let v: i64 = chan_recv(out)
    let got: i64 = v & 255
    let took: i64 = v >> 8
    mut e = ok(got == 0, "a silent descriptor gives 0")
    mut e = ok(took >= 150 && took < 400, "after its time and not before")

    // a byte after 50 ms, within a time of 2 s: the event, after 50 ms
    let quiet: i64 = pair()
    mut q = sched_new()
    sched_spawn(q, coro_new(waiter, p & 4294967295, 2000, out))
    sched_spawn(q, coro_new(later, quiet & 4294967295, 50, p >> 32))
    mut e = sched_run(q)
    mut v = chan_recv(out)
    mut got = v & 255
    mut took = v >> 8
    mut e = ok(got == 1, "a byte that comes gives the event")
    mut e = ok(took >= 50 && took < 1000, "when it comes")

    // the time of clock_ns, here 80 ms on
    mut q = sched_new()
    let other: i64 = pair()
    sched_spawn(q, coro_new(until, other & 4294967295, time_clock_ns() + 80000000, out))
    mut e = sched_run(q)
    mut got = chan_recv(out)
    mut took = chan_recv(out)
    mut e = ok(got == 0 && took >= 0 && took < 250, "io_wait_read_until ends at its time")

    // a descriptor that is ready: at once
    mut q = sched_new()
    sched_spawn(q, coro_new(writable, other & 4294967295, out))
    let t0: i64 = time_clock_ns()
    mut e = sched_run(q)
    mut got = chan_recv(out)
    mut e = ok(got == 4 && time_clock_ns() - t0 < 500000000, "a writable descriptor gives 4 at once")

    // many at once, on one worker and on four
    mut e = ok(many(many_n, 1) == many_n, format("{many_n} waits of 10 ms and more on one worker"))
    mut e = ok(many(many_n, 4) == many_n, format("{many_n} waits of 10 ms and more on four workers"))

    // in a function: the thread waits in poll
    mut t0 = time_clock_ns()
    mut got = io_wait_read_for(other & 4294967295, 120)
    mut took = (time_clock_ns() - t0) / 1000000
    mut e = ok(got == 0 && took >= 120 && took < 400, "in a function, 0 after its time")
    mut got = io_wait_write_for(other & 4294967295, 120)
    mut e = ok(got == 4, "in a function, a writable descriptor gives 4")
    mut got = io_wait_read_for(0 - 1, 10)
    mut e = ok(got == 0 - 9, "a bad descriptor gives -9")
    mut got = io_wait_read_for(other & 4294967295, 0)
    mut e = ok(got == 0, "a time of 0 looks once")
    println(g_fails)
    mut r = 0
}
