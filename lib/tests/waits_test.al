// The worker of a scheduler that waits in poll has to hear of every wait
// for a descriptor that begins meanwhile, also when two begin at the same
// moment.  Three coroutines answer bytes of a thread; after an answer
// they work until a time that the thread has set, and wait again.  Each
// round two of them, which run on two workers while a third one is in
// poll, begin to wait at the same time.  Then one alone gets two bytes:
// when the worker in poll has not heard of its wait, the second one is
// never answered.
let g_until: i64 = 0

fn pause(until: i64) (r: i64) {
    while __clock_ns() < until { mut r = r + 1 }
}
coro answer(fd: i64, done: chan<i64>) {
    let b: i64 = __malloc(64)
    let n: i64 = 0
    let end: i64 = 0
    while end == 0 {
        let g: i64 = __os_read(fd, b, 1)
        if g == 0 { mut end = 1 }
        if g == 1 {
            mut n = n + 1
            mut g = __os_write(fd, b, 1)
            mut g = pause(g_until)
        }
        if g < 0 { let e: i64 = __io_wait(fd, 1) }
    }
    let e: i64 = __chan_send_b(done, n)
}
fn ask(fd: i64, us: i64) (r: i64) {
    let b: i64 = __alloca(16)
    mut r = __os_write(fd, b, 1)
    mut r = __os_read(fd, b, 1)
    mut r = pause(__clock_ns() + us * 1000)
}
fn rounds(p: i64) (r: i64) {
    for k in 0..__mem_load(p) {
        let one: i64 = __mem_load(p + 8 + (k % 3) * 8)
        mut g_until = __clock_ns() + 1000000
        mut r = ask(one, 400)
        mut r = ask(__mem_load(p + 8 + ((k + 1) % 3) * 8), 1200)
        for i in 0..2 {
            mut g_until = __clock_ns() + 500000
            mut r = ask(one, 1000)
        }
    }
    for i in 0..3 { mut r = __os_close(__mem_load(p + 8 + i * 8)) }
}
fn main(argc: i64, argv: i64) (r: i64) {
    let n: i64 = 300
    let q: i64 = __sched_create()
    let done: chan<i64> = __chan_create(64)
    let p: i64 = __malloc(64)
    __mem_store(p, n)
    for i in 0..3 {
        let s: i64 = __malloc(16)
        let e: i64 = __socket_pair(1, 1, 0, s)
        let a: i64 = __mem_load(s) & 4294967295
        mut e = __fcntl_set_nonblock(a)
        __mem_store(p + 8 + i * 8, (__mem_load(s) >> 32) & 4294967295)
        mut e = __sched_spawn(q, __coro_create(answer, a, done))
    }
    let t: i64 = __thread_spawn(rounds, p)
    let e: i64 = __sched_set_workers(q, 4)
    mut e = __sched_run(q)
    let s: i64 = 0
    while __chan_len(done) > 0 { mut s = s + __chan_recv(done) }
    println(s)
    mut r = 0
}
