// Producer-consumer with blocking channels and cooperative scheduler
coro producer(ch: i64) (r: stream<i32>) {
    let i = 1
    while i <= 5 {
        let s = chan_send(ch, i * i)
        yield 0
        mut i = i + 1
    }
    yield 0
}
coro consumer(ch: i64) (r: stream<i32>) {
    let i = 0
    while i < 5 {
        let v = chan_recv(ch)
        println(v)
        yield 0
        mut i = i + 1
    }
    yield 0
}
fn main() (r: i32) {
    let ch = chan_new(2)
    let q = sched_new()
    let p = coro_new(producer, ch)
    let c = coro_new(consumer, ch)
    sched_spawn(q, p)
    sched_spawn(q, c)
    sched_run(q)
    mut r = 0
}
