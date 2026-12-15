// lib/spawn.al: coroutines whose memory is given back at their end.
//
// The scheduler keeps the frame of a coroutine that has finished, for
// __coro_done and __coro_port: 4 KiB or more (16 KiB on macOS).  A server
// that starts a coroutine for every connection grows with each.
//
//   let e: i64 = spawn(q, __coro_create(serve, fd))
//
// in place of __sched_spawn gives the frame back some time after the
// coroutine has finished; do not use the coroutine afterwards.  All calls
// come from one thread, and the scheduler q has one worker (the default).
//
// Import it as import "lib/spawn.al".

let g_spawn_list: i64 = 0   // the coroutines that may still run
let g_spawn_n: i64 = 0
let g_spawn_cap: i64 = 0

// The size of the frame of c stands before the code of the coroutine
// ("Coroutines" in selfhost/dfvm_rt.al).
fn spawn_release(c: i64) (r: i64) {
    let size: i64 = __mem_load(__mem_load(c + 8) - 8) & 4294967295
    mut r = __release(c, size)
}

// Give back what has finished.  How many coroutines of spawn still run.
fn spawn_sweep() (r: i64) {
    let i: i64 = 0
    let e: i64 = 0
    mut r = 0
    while i < g_spawn_n {
        let c: i64 = __mem_load(g_spawn_list + i * 8)
        if __coro_done(c) == 1 {
            mut e = spawn_release(c)
        } else {
            __mem_store(g_spawn_list + r * 8, c)
            mut r = r + 1
        }
        mut i = i + 1
    }
    mut g_spawn_n = r
}

// Add the coroutine c to the scheduler q.  1, or 0 when c is 0 (the
// function is no coroutine, or it got too many arguments).
fn spawn(q: i64, c: i64) (r: i64) {
    mut r = 0
    if c != 0 {
        let e: i64 = spawn_sweep()
        if g_spawn_n == g_spawn_cap {
            let cap: i64 = g_spawn_cap * 2 + 64
            let list: i64 = __malloc(cap * 8)
            let i: i64 = 0
            while i < g_spawn_n {
                __mem_store(list + i * 8, __mem_load(g_spawn_list + i * 8))
                mut i = i + 1
            }
            if g_spawn_cap > 0 {
                mut e = __release(g_spawn_list, g_spawn_cap * 8)
            }
            mut g_spawn_list = list
            mut g_spawn_cap = cap
        }
        __mem_store(g_spawn_list + g_spawn_n * 8, c)
        mut g_spawn_n = g_spawn_n + 1
        __sched_spawn(q, c)
        mut r = 1
    }
}
