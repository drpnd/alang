// Stream types example: coroutines with stream<T> return types
coro counter(n: i32) (r: stream<i32>) {
    yield n
    yield n + 1
    yield n + 2
    yield n + 3
}

coro doubler(n: i32) (r: stream<i32>) {
    yield n * 2
    yield n * 3
    yield n * 4
}

fn main() (r: i32) {
    let s1 = __coro_create(counter, 1)
    let v1 = __coro_resume(s1)
    let v2 = __coro_resume(s1)
    let v3 = __coro_resume(s1)
    let v4 = __coro_resume(s1)
    println(v1)
    println(v2)
    println(v3)
    println(v4)

    let s2 = __coro_create(doubler, 10)
    let d1 = __coro_resume(s2)
    let d2 = __coro_resume(s2)
    let d3 = __coro_resume(s2)
    println(d1)
    println(d2)
    println(d3)
    mut r = 0
}
