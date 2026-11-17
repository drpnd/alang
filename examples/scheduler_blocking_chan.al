// Producer-consumer with blocking channels and cooperative scheduler
coro producer(ch: i64) (r: stream<i32>) {
    let i = 1
    while i <= 5 {
        let s = __chan_send_b(ch, i * i)
        yield 0
        mut i = i + 1
    }
    yield 0
}
coro consumer(ch: i64) (r: stream<i32>) {
    let i = 0
    while i < 5 {
        let v = __chan_recv_b(ch)
        println(v)
        yield 0
        mut i = i + 1
    }
    yield 0
}
fn main() (r: i32) {
    let ch = __chan_create(2)
    let q = __sched_create()
    let p = __coro_create(producer, ch)
    let c = __coro_create(consumer, ch)
    __sched_spawn(q, p)
    __sched_spawn(q, c)
    __sched_run(q)
    mut r = 0
}
