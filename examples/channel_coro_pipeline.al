// Pipeline: coro generates -> channel -> coro doubles -> channel -> output
// Each coro takes a single channel param (multi-param coros have a verify warning)
coro generator(ch: i64) (r: i32) {
    let i = 1
    while i <= 4 {
        let s = __chan_send(ch, i)
        yield i
        mut i = i + 1
    }
    yield 0
}

coro doubler(ch: i64) (r: i32) {
    let i = 0
    while i < 4 {
        let v = __chan_recv(ch)
        let s = __chan_send(ch, v * 2)
        yield v
        mut i = i + 1
    }
    yield 0
}

fn main() (r: i32) {
    let ch1 = __chan_create(8)
    let ch2 = __chan_create(8)
    let g = __coro_create(generator, ch1)
    let d = __coro_create(doubler, ch1)
    let i = 0
    while i < 4 {
        let d1 = __coro_resume(g)
        let d2 = __coro_resume(d)
        let v = __chan_recv(ch1)
        println(v)
        mut i = i + 1
    }
    mut r = 0
}
