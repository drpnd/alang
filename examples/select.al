// select waits until one of its arms can go, and runs it: a value taken
// from a channel (NAME <- CHANNEL), a value put into one (CHANNEL <-
// VALUE), after(MS) when no arm could go for MS milliseconds, and _ when
// none can go at once.  In a coroutine the select takes no processor
// while it waits: the coroutine is on the waiting list of every channel
// of the select, and the first one that lets it go on wakes it.

struct Job { id: i64, name: string }

coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 { chan_send(out, i) }
    chan_close(out)
}

coro jobs(out: chan<Job>) {
    chan_send(out, Job { id: 7, name: "seven" })
    chan_send(out, Job { id: 9, name: "nine" })
    chan_close(out)
}

// everything that comes on two channels, until neither has sent for 50 ms
coro collect(nums: chan<i64>, js: chan<Job>) {
    let sum = 0
    let names = 0
    let going = true
    while going {
        select {
            n <- nums => mut sum = sum + n,
            j <- js => mut names = names + str_len(j.name) * j.id,
            after(50) => mut going = false,
        }
    }
    println(format("sum {sum}, names {names}"))
}

// a send arm next to a receive: put the next number out, or take an
// answer, whichever can go first
coro ping(out: chan<i64>, back: chan<i64>, n: i64) {
    let sent = 0
    let got = 0
    while got < n {
        if sent < n {
            select {
                out <- sent => mut sent = sent + 1,
                v <- back => mut got = got + 1,
            }
        } else {
            let v = chan_recv(back)
            mut got = got + 1
        }
    }
    chan_close(out)
    println(format("ping: {sent} sent, {got} back"))
}

coro pong(from: chan<i64>, back: chan<i64>) {
    for v in from { chan_send(back, v * 2) }
}

fn main() (r: i64) {
    let nums: chan<i64> = chan_new(4)
    let js: chan<Job> = chan_new(4)
    let out: chan<i64> = chan_new(2)
    let back: chan<i64> = chan_new(2)
    let q = sched_new()
    sched_workers(q, 2)
    sched_spawn(q, coro_new(numbers, nums, 10))
    sched_spawn(q, coro_new(jobs, js))
    sched_spawn(q, coro_new(collect, nums, js))
    sched_spawn(q, coro_new(ping, out, back, 100))
    sched_spawn(q, coro_new(pong, out, back))
    sched_run(q)

    // in main the thread waits; _ does not wait at all
    let spare: chan<i64> = chan_new(1)
    select {
        v <- spare => println(v),
        _ => println("nothing waits"),
    }
    select {
        v <- spare => println(v),
        after(10) => println("10 ms passed"),
    }
    chan_send(spare, 5)
    select {
        v <- spare => println(format("took {v}")),
        after(1000) => println("no value"),
    }
    chan_close(spare)
    select {
        v <- spare => println(v),
    }
    println("a closed channel lets no arm go")
    mut r = 0
}
