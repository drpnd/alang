// A pipeline of three coroutines: numbers, their squares, and the sum.
// The channels hold two values, so a fast stage waits for a slow one.

coro numbers(out: i64, n: i64) (r: stream<i32>) {
    let i: i64 = 1
    let e: i64 = 0
    while i <= n {
        mut e = __chan_send_b(out, i)
        mut i = i + 1
    }
    mut e = __chan_close(out)
    yield 0
}

coro squares(from: i64, out: i64) (r: stream<i32>) {
    let e: i64 = 0
    while __chan_wait_recv(from) == 1 {
        let v: i64 = __chan_recv(from)
        mut e = __chan_send_b(out, v * v)
    }
    mut e = __chan_close(out)
    yield 0
}

coro sum(from: i64) (r: stream<i32>) {
    let total: i64 = 0
    while __chan_wait_recv(from) == 1 {
        let v: i64 = __chan_recv(from)
        mut total = total + v
        __print_str("square ")
        __print_str(__str_fmt_int(v))
        __print_str(", sum ")
        println(total)
    }
    yield 0
}

fn main() (r: i32) {
    let a: i64 = __chan_create(2)
    let b: i64 = __chan_create(2)
    let q: i64 = __sched_create()
    __sched_spawn(q, __coro_create(numbers, a, 10))
    __sched_spawn(q, __coro_create(squares, a, b))
    __sched_spawn(q, __coro_create(sum, b))
    __sched_run(q)
    mut r = 0
}
