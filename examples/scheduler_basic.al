// Cooperative scheduler: auto-resume coroutines to completion
coro gen() (r: stream<i32>) {
    println(100)
    yield 1
    println(200)
    yield 2
    println(300)
}
fn main() (r: i32) {
    let q = __sched_create()
    let c = __coro_create(gen)
    __sched_spawn(q, c)
    __sched_run(q)
    println(999)
    mut r = 0
}
