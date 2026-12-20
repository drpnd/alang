// A pipeline of three coroutines: numbers, their squares, and the sum.
// The channels hold two values, so a fast stage waits for a slow one.

coro numbers(out: i64, n: i64) (r: stream<i32>) {
    let i: i64 = 1
    let e: i64 = 0
    while i <= n {
        mut e = chan_send(out, i)
        mut i = i + 1
    }
    mut e = chan_close(out)
    yield 0
}

coro squares(from: i64, out: i64) (r: stream<i32>) {
    let e: i64 = 0
    while __chan_wait_recv(from) == 1 {
        let v: i64 = chan_try_recv(from)
        mut e = chan_send(out, v * v)
    }
    mut e = chan_close(out)
    yield 0
}

coro sum(from: i64) (r: stream<i32>) {
    let total: i64 = 0
    while __chan_wait_recv(from) == 1 {
        let v: i64 = chan_try_recv(from)
        mut total = total + v
        __print_str("square ")
        __print_str(str_of_int(v))
        __print_str(", sum ")
        println(total)
    }
    yield 0
}

fn main() (r: i32) {
    let a: i64 = chan_new(2)
    let b: i64 = chan_new(2)
    let q: i64 = sched_new()
    sched_spawn(q, coro_new(numbers, a, 10))
    sched_spawn(q, coro_new(squares, a, b))
    sched_spawn(q, coro_new(sum, b))
    sched_run(q)
    mut r = 0
}
