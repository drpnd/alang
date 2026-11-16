// Producer coroutine: sends squared values to a channel
coro producer(ch: i64) (r: i32) {
    let i = 0
    while i < 5 {
        let s = __chan_send(ch, i * i)
        yield i
        mut i = i + 1
    }
    yield 999
}

// Consumer coroutine: receives values from a channel
coro consumer(ch: i64) (r: i32) {
    let i = 0
    while i < 5 {
        let v = __chan_recv(ch)
        yield v
        mut i = i + 1
    }
    yield 999
}

fn main() (r: i32) {
    let ch = __chan_create(8)
    let p = __coro_create(producer, ch)
    let c = __coro_create(consumer, ch)
    let i = 0
    while i < 5 {
        let dummy = __coro_resume(p)
        let v = __coro_resume(c)
        println(v)
        mut i = i + 1
    }
    mut r = 0
}
