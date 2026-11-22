// Coroutine pipeline: producer -> transformer -> consumer
// Demonstrates coroutines, channels, and data flow composition
coro producer(ch: i64) (r: i64) {
    let i = 0
    while i < 5 {
        let s = __chan_send(ch, i * 10)
        mut i = i + 1
    }
    mut r = 0
}

coro transformer(ch_in: i64, ch_out: i64) (r: i64) {
    let i = 0
    while i < 5 {
        let v = __chan_recv(ch_in)
        let s = __chan_send(ch_out, v + 1)
        mut i = i + 1
    }
    mut r = 0
}

coro consumer(ch: i64) (r: i64) {
    let i = 0
    while i < 5 {
        let v = __chan_recv(ch)
        println(v)
        mut i = i + 1
    }
    mut r = 0
}

fn main() {
    let ch1 = __chan_create(8)
    let ch2 = __chan_create(8)
    let q = __sched_create()
    let p = __coro_create(producer, ch1)
    let t = __coro_create(transformer, ch1, ch2)
    let c = __coro_create(consumer, ch2)
    __sched_spawn(q, p)
    __sched_spawn(q, t)
    __sched_spawn(q, c)
    __sched_run(q)
}
