// Pipeline: coro generates -> channel -> coro doubles -> channel -> output
// Each coro takes a single channel param (multi-param coros have a verify warning)
coro generator(ch: i64) (r: i64) {
    let i = 1
    while i <= 4 {
        let s = chan_try_send(ch, i)
        yield i
        mut i = i + 1
    }
    yield 0
}

coro doubler(ch: i64) (r: i64) {
    let i = 0
    while i < 4 {
        let v = chan_try_recv(ch)
        let s = chan_try_send(ch, v * 2)
        yield v
        mut i = i + 1
    }
    yield 0
}

fn main() (r: i64) {
    let ch1 = chan_new(8)
    let ch2 = chan_new(8)
    let g = coro_new(generator, ch1)
    let d = coro_new(doubler, ch1)
    let i = 0
    while i < 4 {
        let d1 = coro_resume(g)
        let d2 = coro_resume(d)
        let v = chan_try_recv(ch1)
        println(v)
        mut i = i + 1
    }
    mut r = 0
}
