// Producer coroutine: sends squared values to a channel
coro producer(ch: i64) (r: i64) {
    let i = 0
    while i < 5 {
        let s = chan_try_send(ch, i * i)
        yield i
        mut i = i + 1
    }
    yield 999
}

// Consumer coroutine: receives values from a channel
coro consumer(ch: i64) (r: i64) {
    let i = 0
    while i < 5 {
        let v = chan_try_recv(ch)
        yield v
        mut i = i + 1
    }
    yield 999
}

fn main() (r: i64) {
    let ch = chan_new(8)
    let p = coro_new(producer, ch)
    let c = coro_new(consumer, ch)
    let i = 0
    while i < 5 {
        let dummy = coro_resume(p)
        let v = coro_resume(c)
        println(v)
        mut i = i + 1
    }
    mut r = 0
}
