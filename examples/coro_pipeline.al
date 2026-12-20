// Coroutine pipeline: producer -> transformer -> consumer
// Demonstrates coroutines, channels, and data flow composition
coro producer(ch: i64) (r: i64) {
    let i = 0
    while i < 5 {
        let s = chan_try_send(ch, i * 10)
        mut i = i + 1
    }
    mut r = 0
}

coro transformer(ch_in: i64, ch_out: i64) (r: i64) {
    let i = 0
    while i < 5 {
        let v = chan_try_recv(ch_in)
        let s = chan_try_send(ch_out, v + 1)
        mut i = i + 1
    }
    mut r = 0
}

coro consumer(ch: i64) (r: i64) {
    let i = 0
    while i < 5 {
        let v = chan_try_recv(ch)
        println(v)
        mut i = i + 1
    }
    mut r = 0
}

fn main() {
    let ch1 = chan_new(8)
    let ch2 = chan_new(8)
    let q = sched_new()
    let p = coro_new(producer, ch1)
    let t = coro_new(transformer, ch1, ch2)
    let c = coro_new(consumer, ch2)
    sched_spawn(q, p)
    sched_spawn(q, t)
    sched_spawn(q, c)
    sched_run(q)
}
