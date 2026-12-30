# Coroutines, channels, threads and graphs

alang is a data flow language: a program is meant to be coroutines that
pass values through channels. This chapter covers what is built, from
the bottom up: coroutines, channels, the scheduler, waiting for sockets,
threads, and graphs, which put it all together. Everything
here runs in machine code (`dfvm-as --exec`, `--object`, `--run`); the
web has coroutines and channels but no threads ([web, iOS and C](hosts.md)).

Contents: [Coroutines](#coroutines) · [Channels and the scheduler](#channels-and-the-scheduler) ·
[Waiting for sockets](#waiting-for-sockets-and-pipes) · [Threads](#threads-and-atomic-memory) ·
[Graphs](#graphs) ([a graph that a function runs](#a-graph-that-a-function-runs),
[a graph for every value](#a-graph-for-every-value-spawn),
[parts of the library](#parts-of-the-library),
[a route as a node](#a-route-as-a-node)) · [Which to use](#which-to-use)

## Coroutines

A `coro` is a function that can stop at `yield` and go on later. It is
made with `coro_new(name, args...)` and run with
`coro_resume(c)`, which gives the value of the next `yield`, or the
result when the coroutine ends. `coro_done(c)` is 1 after the resume
that ran past the last `yield`.

```alang
coro counter(start: i64) (r: i64) {
    let i = start
    while i < start + 3 {
        yield i
        mut i = i + 1
    }
    mut r = 99
}

fn main() (r: i64) {
    let c = coro_new(counter, 5)
    while coro_done(c) == 0 {
        println(coro_resume(c))
    }
    mut r = 0
}
```

```output
5
6
7
99
```

Coroutines are **stackless**: what they keep across a `yield` is in a
frame on the heap, and thousands of them are cheap. The price is that
**only the coroutine's own body can wait**. `yield`, the blocking channel
calls, `for v in channel` and `io_wait_read` / `io_wait_write` must stand in the `coro`
itself; a function that it calls runs to its end without stopping (a
`io_wait_read` / `io_wait_write` there makes the whole thread wait). Write helpers as
functions that do not wait, and wait in the coroutine. A coroutine cannot
be called like a function, and `__alloca` in one is an error, as is
`yield` in a function.

`await c` in a coroutine resumes `c` until it ends, passes each value that
`c` yields on to its own resumer, and gives the result of `c`:

```alang
coro inner() (r: i64) {
    yield 1
    yield 2
    mut r = 3
}

coro outer() (r: i64) {
    let v = await coro_new(inner)
    yield v * 10
}

fn main() (r: i64) {
    let c = coro_new(outer)
    for i in 0..3 { println(coro_resume(c)) }
    mut r = 0
}
```

```output
1
2
30
```

A coroutine with several results has **ports**: `yield PORT <- value`
sends on the result named `PORT`, and the resumer reads the port of the
last value with `coro_port(c)` (0 for the first result). A plain
`yield v` in such a coroutine goes to the last port used; name the port.

```alang
coro split(n: i64) (even: i64, odd: i64) {
    for i in 0..n {
        if i % 2 == 0 { yield even <- i } else { yield odd <- i }
    }
}

fn main() (r: i64) {
    let c = coro_new(split, 4)
    for k in 0..4 {
        let v = coro_resume(c)
        println(coro_port(c) * 100 + v)
    }
    mut r = 0
}
```

```output
0
101
2
103
```

A coroutine may have no result: `coro worker(x: i64) { ... }`.

## Channels and the scheduler

A channel is a queue of values of one type, `chan<T>`, with a capacity. `chan_try_send(c, v)` gives 1 when the
value went in, 0 when the channel is full and -1 when it is closed;
`chan_try_recv(c)` takes a value (0 when there is none). These two never
wait.

A **scheduler** runs coroutines. In a coroutine that it runs,
`chan_send` and `chan_recv` wait: they yield while the channel is
full or empty, and the scheduler runs another coroutine meanwhile.
Only the coroutine itself waits. In a function, also one that a
coroutine calls, the two are `chan_try_send` and `chan_try_recv`: a send
gives 0 when the channel is full, and the value has not gone in. So send
and receive in the body of the coroutine, and let its functions give it
the values.
`chan_close(c)` ends a channel: what is in it can still be taken, then
the readers learn that nothing more comes.

A parameter of type `chan<T>` is a channel of values of `T`, and
`for v in c` in a coroutine takes its values until it is closed and
empty. Several coroutines may read one channel this way; each value goes
to one of them.

```alang
coro produce(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        let e: i64 = chan_send(out, i)
    }
    let e: i64 = chan_close(out)
}

coro work(from: chan<i64>, total: *i64) {
    for v in from {
        let old: i64 = atomic_add(total, v * v)
    }
}

fn main() (r: i64) {
    let ch = chan_new(16)
    let total = make(i64)
    let q = sched_new()
    sched_workers(q, 0)          // one thread per processor
    sched_spawn(q, coro_new(produce, ch, 1000))
    for k in 0..4 {
        sched_spawn(q, coro_new(work, ch, total))
    }
    sched_run(q)                     // returns when all have ended
    println(atomic_load(total))
    mut r = 0
}
```

```output
333833500
```

The values may be structs and slices as well. A struct goes through the
channel as a whole, so the sender may go on with its own; the elements of
a slice are shared, so the sender leaves them alone afterwards:

```alang
struct Job { id: i64, data: [f64] }
struct Done { id: i64, sum: f64 }

coro make_jobs(out: chan<Job>, n: i64) {
    let j: Job
    for i in 0..n {
        mut j.id = i
        mut j.data = make([f64], 4)
        for k in 0..4 { mut j.data[k] = f64(i) / 4 }
        chan_send(out, j)          // a copy of j
    }
    chan_close(out)
}

coro add_up(from: chan<Job>, to: chan<Done>) {
    for j in from {
        let d = Done { id: j.id }
        for x in j.data { mut d.sum += x }
        chan_send(to, d)
    }
    chan_close(to)
}

coro show(from: chan<Done>) {
    for d in from {
        print(d.id)
        print(" ")
        println(d.sum)
    }
}

fn main() (r: i64) {
    let jobs: chan<Job> = chan_new(8)
    let results: chan<Done> = chan_new(8)
    let q = sched_new()
    sched_spawn(q, coro_new(make_jobs, jobs, 3))
    sched_spawn(q, coro_new(add_up, jobs, results))
    sched_spawn(q, coro_new(show, results))
    sched_run(q)
    mut r = 0
}
```

```output
0 0.0
1 1.0
2 2.0
```

Such a value takes a piece of the heap on its way, which the receiver
gives back, so a channel of structs is about half as fast as one of
numbers. A coroutine yields a struct in the same way, and a resumer by
hand gets its address: `let p: *Done = coro_resume(c)`, then `*p` and
`free(p)`. Declare the channel with its type where it is made; a `c`
without a type carries whole numbers.

- Without `sched_workers` a scheduler runs its coroutines one after
  the other on the calling thread. With `w` workers (0: one per
  processor) they run on up to `w` threads at once; then the coroutines
  share memory like threads do (`atomic_add` above).
- With workers, a coroutine that a channel lets go on runs on the thread
  of the coroutine that sent or received, so coroutines that hand each
  other values stay on one thread and are fast. A coroutine in a long
  computation (about two microseconds or more without a channel builtin)
  keeps its thread, and the coroutines that wait behind it move to
  another one. A run has as many threads as had work at the same time.
- `chan_len(c)` is how many values wait. Asking whether a value is there
  and then taking it with `chan_try_recv` is a race when several
  coroutines read the channel; use `for v in c`.
- The scheduler keeps the frame of a finished coroutine (4 to 16 KiB). A
  program that starts a coroutine per request should start it with
  `spawn(q, c)` of `lib/spawn.al`, which gives the frame back (one worker
  only).
- A channel stays until the program ends. `chan_free(c)` gives its
  memory back (80 bytes and 8 for every value it holds), so a program
  that makes a channel for every connection or request, such as a reply
  channel that a coroutine sends along with its requests, keeps the
  same memory over millions of them. Free a channel when nothing will
  use it again: it is closed, or no other coroutine or thread knows it,
  and the last value that was sent to it has been received. While a
  coroutine or a thread is seen waiting on it, `chan_free` gives -1
  and keeps it.
- In a function (not a coroutine), `chan_send` and `chan_recv`
  do not wait: they are `chan_try_send` and `chan_try_recv`.

### Waiting for several channels: select

`select` waits until one of its arms can go and runs it: `NAME <- CHANNEL`
takes a value into a new variable of the arm, `CHANNEL <- VALUE` sends
one, `after(MS)` runs when no arm could go for `MS` milliseconds, and `_`
runs at once when none can go (then the select does not wait):

```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 { chan_send(out, i) }
    chan_close(out)
}

coro words(out: chan<string>) {
    chan_send(out, "one")
    chan_send(out, "two")
    chan_close(out)
}

coro both(nums: chan<i64>, ws: chan<string>) {
    let sum = 0
    let count = 0
    let going = true
    while going {
        select {
            n <- nums => mut sum = sum + n,
            w <- ws => mut count = count + str_len(w),
            after(50) => mut going = false,      // 50 ms and nothing came
        }
    }
    println(format("sum {sum}, {count} letters"))
}

fn main() (r: i64) {
    let nums: chan<i64> = chan_new(4)
    let ws: chan<string> = chan_new(4)
    let q = sched_new()
    sched_workers(q, 2)
    sched_spawn(q, coro_new(numbers, nums, 10))
    sched_spawn(q, coro_new(words, ws))
    sched_spawn(q, coro_new(both, nums, ws))
    sched_run(q)
    let spare: chan<i64> = chan_new(1)
    select {
        v <- spare => println(v),
        _ => println("nothing waits"),
    }
    mut r = 0
}
```

```output
sum 55, 6 letters
nothing waits
```

- The arms are tried in their order: the first one that can go runs.
  The channels and the values to send are found once, when the select
  starts.
- A coroutine that waits in a select is on the waiting list of every
  channel of it, and with `after` on the times of its scheduler; it
  takes no processor while it waits, and the first channel (or the time)
  lets it go on. In a function or `main` the thread waits.
- A closed channel lets no arm go. When every channel of a select is
  closed and it has neither `after` nor `_`, it runs no arm; a loop
  around it ends with a condition of its own, as above.
- The values may be structs and slices, as with `chan_send`.

## Waiting for sockets and pipes

`io_wait_read(fd)` in a coroutine waits until a descriptor has data to
read (or a connection to accept), `io_wait_write(fd)` until it has room to
write. The
scheduler polls all waiting descriptors at once and sleeps when nothing
can run, so one thread serves many connections. The sockets of
`lib/net.al` do not block: a call that cannot go on now gives a negative
number for which `net_again(k)` is 1, and the coroutine waits and tries
again.

A wait may have a limit: `io_wait_read_for(fd, ms)` and
`io_wait_write_for(fd, ms)` wait at most `ms` milliseconds and give 0
when the time passed first (else the events, as `io_wait_read`), and
`io_wait_read_until(fd, t)`, `io_wait_write_until(fd, t)` wait until a
time of `time_clock_ns()` (`lib/time.al`), one limit for all the waits
of a handshake. The scheduler wakes the coroutine at that time, so a
server closes a connection that opens and says nothing:

<!-- check: lib -->
```alang
import "lib/http.al"
import "lib/time.al"

// One request of the connection c, at most 10 seconds for all of it: 1
// when it is in, -1 when the client was too slow or left.
coro request(c: *Http, out: chan<i64>) {
    let fd: i64 = http_fd(c)
    let until: i64 = time_clock_ns() + 10000000000
    let k: i64 = http_ready(c)
    while k == 0 {
        if io_wait_read_until(fd, until) == 0 {
            mut k = -1                        // the time passed
        } else {
            let n: i64 = http_recv(c)
            if n == 0 || n == -2 { mut k = -1 } else { mut k = http_ready(c) }
        }
    }
    let e: i64 = chan_send(out, k)
}
```

This is a whole HTTP server on `lib/http.al`: one coroutine per
connection, keep-alive, JSON answers.

<!-- check: serve port=18321 get="/hello /hello /nothing" -->
```alang
import "lib/http.al"
import "lib/spawn.al"

let g_hits: i64 = 0

// Answer one request of the connection c.
fn answer(c: *Http) (r: i64) {
    let path: [u8] = http_path(c)
    if http_same(path.ptr, path.len, "/hello") == 1 {
        mut g_hits = g_hits + 1
        let b = http_scratch(c)               // a buffer of lib/buf.al
        mut r = buf_clear(b)
        mut r = buf_str(b, "{\"hello\": \"world\", \"hits\": ")
        mut r = buf_num(b, g_hits)
        mut r = buf_str(b, "}\n")
        mut r = http_respond(c, 200, "application/json", buf_view(b), 0)
    } else {
        mut r = http_respond(c, 404, "text/plain", view([u8], "not found\n", 10), 0)
    }
}

// One connection: read a request, answer it, until the client leaves.
coro conn(c: *Http) {
    let fd: i64 = http_fd(c)
    let go: i64 = 1
    let e: i64 = 0
    while go == 1 {
        let k: i64 = http_ready(c)
        while k == 0 {
            mut e = io_wait_read(fd)          // wait for bytes
            let n: i64 = http_recv(c)
            if n == 0 || n == -2 {
                mut k = -1                    // closed or broken
            } else {
                mut k = http_ready(c)         // 1: a whole request is in
            }
        }
        if k < 0 {
            mut go = 0
        } else {
            mut e = answer(c)
            while http_send(c) == 0 {
                mut e = io_wait_write(fd)      // wait for room to send
            }
            if http_keep(c) == 0 || http_broken(c) == 1 {
                mut go = 0
            }
            mut e = http_next(c)
        }
    }
    mut e = http_close(c)
}

coro listener(q: i64, sfd: i64) {
    while 1 == 1 {
        let e: i64 = io_wait_read(sfd)
        let fd: i64 = net_accept(sfd)
        while fd >= 0 {
            let c = http_open(fd, 65536)
            if c == 0 {
                mut e = net_close(fd)
            } else {
                mut e = spawn(q, coro_new(conn, c))
            }
            mut fd = net_accept(sfd)
        }
    }
}

fn main() (r: i64) {
    let sfd: i64 = net_listen(net_ipv4("127.0.0.1"), 18321, 128)
    if sfd < 0 {
        println("cannot listen on 127.0.0.1:18321")
        mut r = 1
        return
    }
    let q: i64 = sched_new()
    sched_spawn(q, coro_new(listener, q, sfd))
    sched_run(q)
    mut r = 0
}
```

```output
{"hello": "world", "hits": 1}
{"hello": "world", "hits": 2}
not found
```

`curl http://127.0.0.1:18321/hello` talks to it. `http_ready` gives a
negative status for a bad request (such as -413 for one that is too
large); `lib/tests/http_test.al` answers those, streams server-sent
events with `http_head(c, 200, type, -1, extra)` and `http_chunk`, and
stops cleanly. `lib/llm/serve.al` is a full server (an OpenAI-style
API with JSON bodies, listening addresses and access lists) and
`dfvm/daemon/dfvmd.al` another one, with processes and WebSockets.

## Threads and atomic memory

Threads come straight from the kernel, and a program does not make them
itself: a scheduler with workers (`sched_workers`) runs coroutines on
threads, and `par_for` splits a loop over them. Memory that several
threads share is changed with the atomics:

| Call | |
|---|---|
| `par_for(n, f, ctx)` | call `f(start, end, ctx)` for parts of `0..n` on `par_workers()` threads and wait for all; `f` may be a closure |
| `par_workers()`, `par_set_workers(w)` | the number of parts (the number of processors unless set) |
| `atomic_load(p)`, `atomic_store(p, v)` | 8 bytes, atomically |
| `atomic_add(p, v)`, `atomic_swap(p, v)`, `atomic_cas(p, old, new)` | change 8 bytes atomically; each gives the value before |
| `fence()` | no memory access moves across it |

```alang
fn part(start: i64, end: i64, out: i64) (r: i64) {
    let s: i64 = 0
    for i in start..end { mut s = s + i * i }
    let old: i64 = atomic_add(out, s)
    mut r = 0
}

fn main() (r: i64) {
    let out = make(i64)
    par_for(1000000, part, i64(out))
    println(atomic_load(out))

    let count = make(i64)
    par_for(100, |s: i64, e: i64, c: i64| (r: i64) {
        let o: i64 = atomic_add(c, e - s)
        mut r = 0
    }, i64(count))
    println(atomic_load(count))
    mut r = 0
}
```

```output
333332833333500000
100
```

The threads themselves (`__thread_spawn` and its friends) stay inside the
runtime and the libraries.

Safe from several threads at once: `make` and `free`, the strings,
channels, `par_for`, closures, schedulers, `lib/msg.al` and printing
(each line is one write). **Not safe**: the program's own globals and
memory (use the atomics), the region and slab allocators, and resuming
one coroutine from two threads.

## Graphs

A `graph` block wires its **nodes** together with channels, its **edges**.
A node is a coroutine, a function, a route, another graph, or a part of
`lib/graph.al` such as `source("stdin")` or `map(F)`. It replaces `main`,
comes with `lib/graph.al` (the compiler adds it, from the folder it runs
in or from `$ALANG_HOME`), and runs every
node as a coroutine on a scheduler with up to as many threads as there
are nodes (at most one per processor): nodes that only pass values on
share a thread, a node that computes for long gets one of its own.

```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if chan_send(out, i) != 1 { break }
    }
}

coro square(from: chan<i64>, to: chan<i64>) {
    for v in from {
        let e: i64 = chan_send(to, v * v)
    }
}

coro total(from: chan<i64>) {
    let s: i64 = 0
    for v in from { mut s = s + v }
    println(s)
}

graph main {
    work = chan<i64>(8)
    let n: i64 = graph_num(0, 100)
    numbers(n) |> work |> square[4] |> total
}
```

```output
328350
```

(Run with the argument `10` it prints 285.)

- `NAME = chan<TYPE>(SIZE)` declares an edge that holds `SIZE` values (8
  when left out). The type is any type a channel carries: numbers,
  `bool`, strings, structs, slices, addresses, enums and `msg`
  ([below](#structs-and-other-types-on-edges)).
- `A |> B` joins a node to the next node or to an edge; two nodes side by
  side get an edge without a name. `(a, b) |> node |> (c, d)` gives a node
  several edges. Several nodes may write an edge and several may read it.
- A node is `NAME(ARGS)` or `NAME`. Its coroutine gets the channels it
  reads, then those it writes, then the arguments. `NAME[N]` runs N
  copies, `NAME[0]` one per processor, and `graph_copy()` in the
  arguments is the number of the copy. A function of one value that gives
  one value is a node too, and so is a coroutine whose results are
  `stream<TYPE>`: it writes its edges with `yield`
  ([below](#coroutines-that-yield)). A coroutine may also say which way
  its edges go in its signature: it reads its parameters `stream<TYPE>`
  and writes its results `stream<TYPE>` ([ports](#ports-in-the-signature)).
- `let` names a value; `graph_arg(i)` is argument `i` of the program as a
  string (0 when missing) and `graph_num(i, default)` as a number.
- An edge ends when every node that writes it has ended and it is empty;
  then the `for` loops of its readers end. A node that sends to an edge
  whose readers have all ended gets -1. The graph ends with its last node.
  `graph_fail(text)` stops the whole graph with a message.
- `@HOST/NODE` and `@HOST[]/NODE` put nodes on other machines when a
  `dfvmd` runs the graph ([distributed graphs](distributed.md)). Run as
  a program, every node runs here.
- The compiler checks that every edge has a writer and a reader and that
  the types of the channels fit. A program has one graph without
  parameters: the one that runs. Graphs with parameters are nodes of
  other graphs ([below](#graphs-in-graphs)).

Bytes of any length go as **messages** of `lib/msg.al`, which
`lib/graph.al` imports, also from one machine to another: `msg_new(n)`
makes one of `n` bytes, `msg_bytes`, `msg_i64s`, `msg_f32s` (and others)
view it as a slice, `msg_of(bytes)` copies a slice into a new one, and
`msg_free(m)` gives it back. Whoever has a message owns it: a send hands
it over.

```alang
coro numbers(out: chan<msg>, n: i64) {
    for i in 0..n {
        let m: msg = msg_new(8)
        let w: [i64] = msg_i64s(m)
        mut w[0] = i
        if chan_send(out, m) != 1 { break }
    }
}

coro describe(from: chan<msg>, to: chan<msg>) {
    for m in from {
        let v: i64 = msg_i64s(m)[0]
        let e: i64 = msg_free(m)
        let t: string = str_cat("item ", str_of_int(v))
        mut e = chan_send(to, msg_of(view([u8], t, str_len(t))))
    }
}

coro show(from: chan<msg>) {
    let longest: i64 = 0
    for m in from {
        if msg_len(m) > longest { mut longest = msg_len(m) }
        let e: i64 = msg_free(m)
    }
    println(longest)
}

graph main {
    raw = chan<msg>(4)
    text = chan<msg>(4)
    numbers(graph_num(0, 12)) |> raw |> describe[2] |> text |> show
}
```

```output
7
```

The nodes run on several threads at once, so the compiler refuses a
global that one node changes and another one reads or changes, or that
the copies of a node change, with the nodes that do; what a node does
includes the functions it calls. `let w: i64 = graph_threads(1)` runs
the graph on one thread, where they may share it, and `graph_threads(n)`
sets another number of threads. For nodes on named hosts (`@HOST/`) it
is a warning, since a daemon runs the nodes of each host in a process of
its own and a page runs them on one thread
([repeatable graphs](#graphs-that-give-the-same-output-every-run)).

### Coroutines that yield

A coroutine whose results are all `stream<TYPE>` is a node whose results
are the edges it writes, in their order: `yield v` puts `v` on its edge,
`yield PORT <- v` on the edge of the result `PORT`, and a plain `yield v`
on that of the port used last. Its parameters are the channels it reads,
then its arguments. One without a channel among its parameters may also
read one edge: then it yields one value for each value of the edge, in
its place (it does not see the value), and ends with the edge.

```alang
struct Point { x: i64, y: i64 }

coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

// two edges out, of two types
coro classify(from: chan<i64>, half: i64) (small: stream<i64>, big: stream<Point>) {
    for v in from {
        if v < half {
            yield small <- v
        } else {
            yield big <- Point { x: v, y: v * v }
        }
    }
}

// no channel: one value for each value of the edge it reads
coro stamps() (r: stream<i64>) {
    let i: i64 = 1
    loop {
        yield i * 100
        mut i = i + 1
    }
}

fn plus(v: i64, s: i64) (r: i64) { mut r = v + s }
fn volume(p: Point) (r: i64) { mut r = p.x * p.y }

graph main {
    small = chan<i64>(8)
    big = chan<Point>(8)
    s = chan<i64>(1)
    b = chan<i64>(1)
    count(10) |> classify(5) |> (small, big)
    small |> stamps |> reduce(plus, 0) |> s
    big |> volume |> reduce(plus, 0) |> b
    (s, b) |> concat |> sink("stdout")
}
```

```output
1500
1925
```

- Each `yield` sends its value to the edge at once, as `chan_send` of a
  coroutine of channels does, and costs as much: the node is the
  coroutine itself, which the compiler writes so that its yields send
  when it runs as a node (and yield as ever outside of a graph).
- What it yields to an edge that nobody reads any more is dropped; when
  nobody reads any of its edges, it ends. So `loop { yield i }` is a
  source that ends when its readers do.

### Ports in the signature

A coroutine can say in its signature which edges it reads and which it
writes: its parameters `stream<TYPE>` are the edges it reads, in their
order, its results `stream<TYPE>` those it writes, and its other
parameters are the arguments of the node, wherever they stand. It may
only read a `stream<TYPE>`: a send to it or a close is an error. A graph
says the same: `graph stage(from: stream<i64>, k: i64) (to: stream<i64>)`.
Where the order of the edges is not plain, the chain names the ports:
`classify(5) |> (big: b, small: s)`.

```alang
struct Point { x: i64, y: i64 }

coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

coro squares(from: stream<i64>) (to: stream<i64>) {
    for v in from { yield v * v }
}

// the argument limit stands behind the edge it reads
coro classify(from: stream<i64>, limit: i64) (small: stream<i64>, big: stream<Point>) {
    for v in from {
        if v < limit {
            yield small <- v
        } else {
            yield big <- Point { x: v, y: v / 10 }
        }
    }
}

// two edges in: one value of each, as long as both have one
coro diff(a: stream<i64>, b: stream<i64>) (r: stream<i64>) {
    for x in a {
        let y: i64 = chan_recv(b)
        yield x - y
    }
}

fn plus(v: i64, s: i64) (r: i64) { mut r = v + s }

// a graph with ports: it reads from, writes small and big
graph sorted(from: stream<i64>, limit: i64) (small: stream<i64>, big: stream<Point>) {
    from |> squares |> classify(limit) |> (small: small, big: big)
}

graph main {
    small = chan<i64>(1)
    big = chan<i64>(1)
    diffs = chan<i64>(1)
    s = chan<i64>(4)
    b = chan<Point>(4)
    count(10) |> sorted(30) |> (big: b, small: s)
    s |> reduce(plus, 0) |> small
    b |> map(|p| (r: i64) { mut r = p.x * 100 + p.y }) |> reduce(plus, 0) |> big

    tens = chan<i64>(4)
    ones = chan<i64>(4)
    count(4) |> map(|v| v * 10) |> tens
    count(4) |> ones
    (b: ones, a: tens) |> diff |> reduce(plus, 0) |> diffs

    (small, big, diffs) |> concat |> sink("stdout")
}
```

```output
55
23021
54
```

- The names in `(NAME: EDGE, ...)` are those of the ports of the node:
  for the edges it writes its results, for those it reads its parameters
  `stream<TYPE>` (of a coroutine of channels or a graph of `chan<TYPE>`,
  its first parameters and then the next ones). The edges of a part of
  the library have no names.
- A graph has its edges as parameters `stream<TYPE>` and results
  `stream<TYPE>`, or all as parameters `chan<TYPE>`, not both. It reads
  its streams and writes its results; the compiler says so when it does
  otherwise.
- A coroutine of channels stays the one to write when a node needs
  `chan_try_recv` or closes an edge early.

### Structs and other types on edges

An edge carries structs, slices, strings, addresses and enums as it
carries numbers. Coroutines, functions, closures, routes, graphs in
graphs and the [parts of the library](#parts-of-the-library) take and
give them:

```alang
struct Order { id: i64, items: i64, price: f64 }
struct Total { orders: i64, items: i64, sum: f64 }

coro orders(out: chan<Order>, n: i64) {
    for i in 0..n {
        let o = Order { id: i, items: i % 4 + 1, price: 2.5 }
        if chan_send(out, o) != 1 { break }
    }
}

fn add(o: Order, t: Total) (r: Total) {
    mut r = Total { orders: t.orders + 1, items: t.items + o.items,
                    sum: t.sum + f64(o.items) * o.price }
}

fn show(t: Total) {
    println(t.orders)
    println(t.items)
    println(t.sum)
}

graph main {
    orders(graph_num(0, 100)) |> filter(|o| o.items > 1)
        |> map(|o| Order { id: o.id, items: o.items, price: o.price * 2.0 })
        |> reduce(add, Total { orders: 0, items: 0, sum: 0.0 })
        |> show
}
```

```output
75
225
1125.0
```

- A struct goes through an edge as a copy, and there is nothing to free.
  A slice goes as its address and length (both nodes have the same
  elements), a string and a `*T` as their address.
- A closure that gives another type than it takes says so:
  `map(|o| (r: f64) { mut r = o.price })`.
- **Between hosts** go the values that mean the same there: numbers,
  `bool`, `msg`, and structs of those, such as `Order` and `Total` above.
  A string, a slice, an address, an enum, or a struct that holds one,
  stays on its host; the compiler refuses an edge that takes one from a
  host to another and says which field is in the way. This holds for the
  hosts that the program names (`@left/`), also when it runs in one
  process.
- A `source` reads structs of numbers from a file or a connection and a
  `sink` writes them: 8 bytes for each number and `bool`, in the order of
  the fields. `sink("stdout")` prints numbers and strings; a struct does
  not print, so a function at the end of the chain prints its fields.

### Memory for one value

A node that makes strings, slices or structs for each value it gets puts
that work in a `region { }` ([language](language.md#regions)): what it
made goes back when the value is done, and the node stays at the same
memory however many values come. What goes on to the next node is made
outside the region, or is a number, since the compiler does not let
memory of the region into a channel:

```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if chan_send(out, i) != 1 { break }
    }
}

coro label(from: chan<i64>, to: chan<i64>) {
    for v in from {
        region {
            let parts = make([string], 3)
            mut parts[0] = str_of_int(v)
            mut parts[1] = str_cat("item-", parts[0])
            mut parts[2] = str_cat(parts[1], "-done")
            let e: i64 = chan_send(to, str_len(parts[2]))
        }
    }
}

coro total(from: chan<i64>) {
    let s: i64 = 0
    for v in from { mut s = s + v }
    println(s)
}

graph main {
    numbers(graph_num(0, 10000)) |> label[4] |> total
}
```

```output
138890
```

### A graph that cannot go on

When every node waits for a channel and nothing can come, the graph stops
with status 1 and says who waits for what. Here `pair` wants all of `left`
before it looks at `right`, and `feed` fills both in turn:

<!-- check: run exit=1 -->
```alang
coro feed(left: chan<i64>, right: chan<i64>, n: i64) {
    for i in 0..n {
        let e: i64 = chan_send(left, i)
        mut e = chan_send(right, i)
    }
}

coro pair(left: chan<i64>, right: chan<i64>) {
    let s: i64 = 0
    for v in left { mut s = s + v }
    for v in right { mut s = s + v }
    println(s)
}

graph main {
    left = chan<i64>(4)
    right = chan<i64>(4)
    feed(100) |> (left, right) |> pair
}
```

```output
graph main: every node waits, and nothing will come
  feed waits for room in the edge right
  pair waits for a value of the edge left
```

The compiler finds this before the program runs, and warns:

```text
warning: line 15: the graph main may come to wait for ever: every node waits, and nothing will come
  feed waits for room in the edge right
  pair waits for a value of the edge left
```

It tries every order in which the nodes may run and every way in which
their data may decide, so it warns about a graph that may get there for
some values (`SYNTAX.md`, "Graphs"). A chain or a tree of nodes cannot.

The copies of a node that wait for the same are one line. This holds for
a graph that runs in one process; a part of a graph on several hosts also
waits for its daemon. A graph whose nodes get values from outside of them
(from a function that a page calls later, or from a thread that a node
started) says so with `let k: i64 = graph_keep()` and is not stopped.

### Graphs in graphs

A graph with parameters is a node of other graphs. Its parameters are, as
for a coroutine, the edges it reads, then those it writes, then its
arguments:

```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if chan_send(out, i) != 1 { break }
    }
}

fn square(x: i64) (r: i64) { mut r = x * x }

coro scale(from: chan<i64>, to: chan<i64>, k: i64) {
    for v in from {
        let e: i64 = chan_send(to, v * k)
    }
}

coro total(from: chan<i64>) {
    let s: i64 = 0
    for v in from { mut s = s + v }
    println(s)
}

graph stage(from: chan<i64>, to: chan<i64>, k: i64) {
    let size: i64 = 64
    mid = chan<i64>(size)
    from |> square |> mid |> scale(k) |> to
}

graph main {
    numbers(graph_num(0, 10)) |> stage(3) |> stage[2](5) |> total
}
```

```output
689985
```

- Using a graph puts its nodes and its own edges into the graph around
  it. An edge that it gets is that edge; nothing is copied on the way.
  An edge that is a parameter is read in the graph or written, not both.
- `stage[2]` is two of them, each with nodes and edges of its own, which
  share the edges that they get. `graph_copy()` in a `let` of the graph
  is the number of the copy.
- `@HOST/stage(3)` is the host of those of its nodes that name none.
- Its nodes and edges are called `stage.square`, `stage.mid`, and
  `stage#1.square` in the second copy: in `PROGRAM --graph`, for a daemon
  and in the report of a graph that cannot go on.
- A graph cannot stand in itself. An imported file may have graphs with
  parameters; they run only as nodes of the graph of the program.
- A graph may say which way its edges go:
  `graph stage(from: stream<i64>, k: i64) (to: stream<i64>)`
  ([ports](#ports-in-the-signature)).

### Loops: edges that start with values

A loop of edges waits for ever when its edges start empty: each node
waits for the one before it. An edge may hold values when the graph
starts, `NAME = chan<TYPE>(SIZE, first: [V, ...])`, and `delay(V)` is the
same on a chain: a part that passes on what it reads, whose edge holds
`V` first. `scan(F, FIRST)` is `reduce` that sends every step, the state
of a node without a loop.

```alang
coro step(a: stream<i64>, b: stream<i64>, n: i64) (out: stream<i64>, na: stream<i64>, nb: stream<i64>) {
    for i in 0..n {
        let x: i64 = chan_recv(a)
        let y: i64 = chan_recv(b)
        yield out <- x
        yield na <- y
        yield nb <- x + y
    }
}

coro count(n: i64) (r: stream<i64>) {
    for i in 1..n + 1 { yield i }
}

// the running sum, with what the loop brings back
coro add(from: stream<i64>, acc: stream<i64>) (sum: stream<i64>, back: stream<i64>) {
    for v in from {
        let s: i64 = v + chan_recv(acc)
        yield sum <- s
        yield back <- s
    }
}

fn plus(v: i64, s: i64) (r: i64) { mut r = v + s }

graph main {
    fibs = chan<i64>(16)
    sums = chan<i64>(8)
    steps = chan<i64>(8)

    // the Fibonacci numbers: a and b go round, from 0 and 1
    a = chan<i64>(1, first: [0])
    b = chan<i64>(1, first: [1])
    (a: a, b: b) |> step(12) |> (out: fibs, na: a, nb: b)

    // the sum so far comes back through delay
    nums = chan<i64>(8)
    acc = chan<i64>(1)
    back = chan<i64>(1)
    count(5) |> nums
    (from: nums, acc: acc) |> add |> (sum: sums, back: back)
    back |> delay(0) |> acc

    // the same with scan
    count(5) |> scan(plus, 0) |> steps

    (fibs, sums, steps) |> concat |> sink("stdout")
}
```

```output
0
1
1
2
3
5
8
13
21
34
55
89
1
3
6
10
15
1
3
6
10
15
```

- An edge holds at most its size: `chan<i64>(1, first: [1, 2])` is an
  error. A struct or a slice goes in as a copy, as a send does.
- The compiler counts the first values when it looks for a graph that may
  wait for ever, so a loop with one is shown to go on, and one without
  gets the warning.
- An edge with first values has its writers and its readers on one host.

### Graphs that give the same output every run

A graph gives the same output in every run, on any number of threads,
when each edge has one node that writes it and one that reads it, it has
no `merge`, `combine_latest` or `join`, no node has copies (but copies
that keep the order, `[N, ordered]`) or runs on a group of hosts, no edge
drops values, no part waits for time, and no node reads the clock or a
random number: then the order in which the nodes run cannot change what
they send. `parser --emit-graph` says for each
graph whether it does, and if not why (`checks`, "repeat", in
`tools/graphview/FORMAT.md`); the viewer says so in the details of the
graph and marks the node. A graph that a standby runs again
([distributed graphs](distributed.md)) should be one.

What would break it even in one run is refused: a global that two nodes
share while one changes it.

<!-- check: error -->
```alang
let total: i64 = 0

coro count(n: i64) (r: stream<i64>) { for i in 0..n { yield i } }

fn bump(v: i64) (r: i64) {
    mut total = total + v
    mut r = v
}

fn look(v: i64) (r: i64) { mut r = v + total }

graph main { count(5) |> bump |> look |> sink("stdout") }
```

```output
error: line 12: two nodes of the graph main use this global and one of them changes it, or the copies of a node change it, but the nodes run on several threads at once (let w: i64 = graph_threads(1) runs them on one thread): total
  bump changes it
  look reads it
```

### A graph that a function runs

A graph whose parameters are all values, none an edge, is also a
function: a call runs the graph and returns when it has ended. A program
keeps its `main` and runs a graph when it needs one, and one after the
other:

<!-- check: run -->
```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if chan_send(out, i) != 1 { break }
    }
}

fn add(v: i64, s: i64) (r: i64) { mut r = v + s }

coro keep(from: chan<i64>, at: *i64) {
    for v in from { mut *at = v }
}

graph total(n: i64, at: *i64) {
    numbers(n) |> map(|x| x * x) |> reduce(add, 0) |> keep(at)
}

fn main() (r: i64) {
    let at = make(i64)
    let e: i64 = total(10, at)
    println(*at)
    mut e = total(100, at)
    println(*at)
    mut r = 0
}
```

```output
385
338350
```

The graph gets what it needs as its parameters (`graph_arg` has nothing
there). The server of `lib/llm` is such a graph, `srv_graph`, which
its `--serve` runs. A coroutine of channels that computes for long yields
with `yield;` (or `yield` before `}`), so that the other nodes on its
thread get a turn.

### A graph for every value (spawn)

`spawn NAME` is a node that reads one edge and starts a new `NAME` for
every value of it: a coroutine of channels, or a copy of a graph with
parameters, with nodes and edges of its own. What it starts gets the
edges that the node writes, then the arguments in its parentheses, then
the value. All copies write the same edges, and those end when the node
and every copy have ended. `spawn NAME[N]` runs at most `N` at once: the
next value waits until one has ended.

<!-- check: run -->
```alang
struct Count { n: i64, steps: i64 }

coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if chan_send(out, i) != 1 { break }
    }
}

// the steps of the Collatz sequence from n
coro walk(n: i64) (r: stream<i64>) {
    let x: i64 = n
    while x != 1 {
        if x % 2 == 0 { mut x = x / 2 } else { mut x = 3 * x + 1 }
        yield x
    }
}

fn one(x: i64) (r: i64) { mut r = 1 }
fn add(v: i64, s: i64) (r: i64) { mut r = v + s }

coro label(from: chan<i64>, out: chan<Count>, n: i64) {
    for s in from {
        let e: i64 = chan_send(out, Count { n: n, steps: s })
    }
}

// a copy of this graph for every number
graph steps(out: chan<Count>, n: i64) {
    walk(n) |> map(one) |> reduce(add, 0) |> label(n) |> out
}

fn longest(c: Count, best: Count) (r: Count) {
    mut r = best
    if c.steps > best.steps { mut r = c }
}

fn show(c: Count) {
    println(c.n)
    println(c.steps)
}

graph main {
    counts = chan<Count>(16)
    numbers(graph_num(0, 30)) |> spawn steps[8] |> counts
    counts |> reduce(longest, Count { n: 0, steps: 0 - 1 }) |> show
}
```

```output
27
111
```

- A server starts a coroutine for every connection: `connections(8090)
  |> spawn echo`, where `connections` yields the socket of every
  connection and `coro echo(fd: i64)` serves one
  (`examples/lang/graphs/tcp_echo_spawn.al`). The scheduler of the graph
  waits for all sockets at once.
- The copies are called `NAME#K`, `steps#3.walk` for a node of the
  fourth copy: in the report of a graph that cannot go on, which lists
  each copy that waits, and in the live view of `tools/graphview`.
- The memory of a copy (its coroutines, edges and records) goes back when
  its last coroutine ends, so a server does not grow with every
  connection; on a page the frames of its coroutines stay.
- With 65,536 coroutines of the graph or more, `spawn` waits until fewer
  run, and while an edge that the copies write is full it waits for one
  to end before it starts the next. The copies do not add threads to the
  graph: `graph_threads(n)` does.
- A graph that `spawn` starts runs on the host of the node, so its nodes
  name no host. On a daemon `@left/spawn steps` starts the copies on the
  host `left`, and `@workers[]/spawn steps[8]` fans the values out over
  a group of machines, eight copies at once on each
  ([distributed](distributed.md#a-copy-for-every-value-on-a-group)).

### Parts of the library

`lib/graph.al` has the nodes that most graphs need, so a program writes
only its own steps:

| Part | Reads | Writes | What it does |
|---|---|---|---|
| `source(PLACE)` | | 1 | gives the values of a file, a connection, the standard input or a name of the store (`"store:NAME"`) |
| `sink(PLACE)` | 1 | | prints the values, or writes them to a file, a connection or a name of the store ([below](#calls-that-are-remembered-memo)) |
| `map(F)` | 1 | 1 | `F(v)` for every value |
| `filter(F)` | 1 | 1 | the values for which `F(v)` is true |
| `reduce(F, FIRST)` | 1 | 1 | one value at the end: `r = F(v, r)` for every value, from `FIRST` |
| `broadcast` | 1 | 1 or more | every value to each of its edges |
| `merge` | 1 or more | 1 | the values of all its edges, as they come |
| `concat` | 1 or more | 1 | all of its first edge, then all of the second, and so on |
| `split(F)` | 1 | 2 | the values for which `F(v)` is true to the first edge, the others to the second |
| `route(F)` | 1 | 1 or more | each value to edge number `F(v)`, from 0; -1 drops it |
| `delay(V)` | 1 | 1 | `V` first, then the values of its edge ([loops](#loops-edges-that-start-with-values)) |
| `scan(F, FIRST)` | 1 | 1 | `r = F(v, r)` for every value, from `FIRST`, and each `r` goes on |
| `zip(F)` | 2 | 1 | `F(a, b)` of one value of each edge, as long as the shorter edge |
| `combine_latest(F)` | 2 | 1 | `F(a, b)` of the newest value of each edge, whenever one comes |
| `join(KA, KB, N, F)` | 2 | 1 | `F(a, b)` for the pairs with one key among the last `N` values of each edge |
| `window(N)` | 1 | 1 | slices `[T]` of `N` values |
| `ticks(MS)` | | 1 | 0, 1, 2, ... every `MS` ms |
| `window_ms(MS)` | 1 | 1 | a slice `[T]` of the values of every `MS` ms |
| `timeout(MS, V)` | 1 | 1 | the values, and `V` when `MS` ms pass without one |
| `debounce(MS)` | 1 | 1 | a value when `MS` ms pass without a newer one |

```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if chan_send(out, i) != 1 { break }
    }
}

fn square(x: i64) (r: i64) { mut r = x * x }

graph main {
    let least: i64 = graph_num(0, 50)
    small = chan<i64>(8)
    large = chan<i64>(8)
    first = chan<i64>(1)
    second = chan<i64>(1)

    numbers(10) |> map(square) |> split(|x| x < least) |> (small, large)
    small |> reduce(|v, sum| v + sum, 0) |> first
    large |> filter(|x| x % 2 == 1) |> reduce(|v, sum| v + sum, 0) |> second
    (first, second) |> concat |> sink("stdout")
}
```

```output
140
81
```

- `F` is the name of a function or a closure, and a closure may use the
  `let`s and parameters of its graph (`least` above). The compiler checks
  it against the edges: one parameter (two for `reduce`: the value, and
  what the calls before gave), the types, and what it gives: a value for
  the next edge (`map`, `reduce`), a `bool` or a whole number (`filter`,
  `split`), a whole number (`route`). A closure parameter without a type
  gets the type of its edge.
- `filter`, `broadcast`, `merge`, `concat`, `split` and `route` pass
  values on, so all their edges carry one type. `map` may change it.
- A part has copies and hosts like any node: `map[4](F)`,
  `@left/filter(F)`, `@workers[]/map(F)`. Copies change the order of the
  values. `reduce` does not run on a group of hosts.
- Parts hand values on in batches of up to 64, so a chain of small steps
  is fast: 10 million numbers from a file through two `map`s and a
  `reduce` take about half a second on a laptop. A run of functions,
  `map`s and `filter`s of numbers, each with one copy and no options, is
  one node: each step goes over a whole batch, with no hop between them
  (`inc+map+filter` in `--graph-stats`; `parser --fuse=0` keeps them
  apart).
- Your own names come first: a program with a coroutine `merge` gets that
  one in its graphs.

A **source** is `"file:PATH"`, `"stdin"`, `"tcp-listen:PORT"` (waits on
that port of this machine for one connection) or `"tcp:PORT"` (connects
to it). A **sink** is `"stdout"`, `"file:PATH"` (replaces the file) or
`"tcp:PORT"`. Numbers travel as 8 bytes each, and `sink("stdout")` prints
each on a line, as `println` does. On an edge of `msg` a source gives the
bytes as they come, in messages of up to 64 KiB, and a sink writes the
bytes of each message and frees it:

<!-- check: run stdin="a graph of parts\n" -->
```alang
// Every small letter becomes a capital.
fn upper(m: msg) (r: msg) {
    let b: [u8] = msg_bytes(m)
    for i in 0..b.len {
        if b[i] >= 97 && b[i] <= 122 { mut b[i] = b[i] - 32 }
    }
    mut r = m
}

graph main {
    source("stdin") |> upper |> sink("stdout")
}
```

```output
A GRAPH OF PARTS
```

On an edge of `string` a source gives the lines, without their ends,
each a string that `str_free` gives back. `"udp:PORT"` is a source of the
datagrams that come to that port of this machine and a sink that sends a
datagram for each value; `"listen:PORT"` gives the descriptor of every
connection to the port, for a node `spawn NAME` that serves it and closes
it, as a server does:

<!-- check: compile -->
```alang
import "lib/http.al"
import "lib/str.al"

coro serve(fd: i64) {
    let c: *Http = http_open(fd, 65536)
    let e: i64 = 0
    while http_ready(c) == 0 && http_broken(c) == 0 {
        mut e = io_wait_read(fd)
        mut e = http_recv(c)
    }
    if http_broken(c) == 0 {
        mut e = http_respond(c, 200, "text/plain", str_bytes("hello\n"), "")
        while http_pending(c) > 0 && http_broken(c) == 0 {
            mut e = io_wait_write(fd)
            mut e = http_send(c)
        }
    }
    mut e = http_close(c)
}

graph main {
    source("listen:8080") |> spawn serve
}
```

The place may be any expression that gives a string, such as
`graph_arg(0)`; one written as a string is checked by the compiler. A
part that cannot go on stops the graph with a message, for example
`graph main: source: cannot open the file numbers.bin`. A page has the
files and the input that it was given and no sockets, so a source or a
sink with `tcp:` or `tcp-listen:` stops the graph there.

### Joins, windows and time

`zip`, `combine_latest` and `join` read two edges, and their function takes
a value of each. `window(N)` gives the values in slices of `N`; each slice
is the reader's, which `free` gives back:

```alang
coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

fn pair(a: i64, b: i64) (r: i64) { mut r = a * 100 + b }

fn total(xs: [i64]) (r: i64) {
    mut r = 0
    for v in xs { mut r = r + v }
    free(xs)
}

graph main {
    a = chan<i64>(4)
    b = chan<i64>(4)
    pairs = chan<i64>(4)
    totals = chan<i64>(4)
    count(3) |> a
    count(5) |> map(|v| v * 2) |> b
    (a, b) |> zip(pair) |> pairs
    count(10) |> window(4) |> total |> totals
    (pairs, totals) |> concat |> sink("stdout")
}
```

```output
0
102
204
6
22
17
```

`ticks(MS)` gives 0, 1, 2, ... every `MS` milliseconds and ends when
nobody reads it; `window_ms(MS)` gives a slice of what came in each `MS`
ms; `timeout(MS, V)` passes the values on and sends `V` when `MS` ms pass
without one; `debounce(MS)` sends a value only when `MS` ms pass without a
newer one, the last of each burst, as a search box does with the keys:

```alang
coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

graph main {
    t = chan<i64>(1)
    c = chan<i64>(1)
    ticks(20) |> t
    count(10) |> c
    // 0, 1 and 2 every 20 ms, then a pause, then 8 and 9
    (t, c) |> zip(|k, v| v) |> filter(|v| v < 3 || v > 7) |> debounce(50) |> sink("stdout")
}
```

```output
2
9
```

These parts wait for time as well as for values: a graph with them gives
its output when the time comes, so it is not repeatable, and its waits are
not searched for a graph that cannot go on.

### Edges that drop values

An edge whose writers must never wait, as one of events from a user or a
sensor, says what it drops when it is full: `full: drop_new` drops the new
value, `full: drop_oldest` the oldest one in the edge, and `full: latest`
keeps one value, the newest:

```alang
import "lib/time.al"

coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

fn slow(v: i64) (r: i64) {
    let until: i64 = time_clock_ns() + 1000000
    while time_clock_ns() < until { mut r = 0 }
    mut r = v
}

graph main {
    newest = chan<i64>(full: latest)
    count(1000) |> newest
    newest |> slow |> reduce(|v, last| v, 0) |> sink("stdout")
}
```

```output
999
```

The reader got a few of the values and the last one; `--graph-stats` says
how many the edge dropped. A struct that is dropped goes back to the
heap. An edge of messages cannot drop them.

### Copies in order and by key

The brackets of a node take options behind its number of copies. With
`ordered` the results of the copies leave in the order of the values, as
one node would give them:

```alang
import "lib/time.al"

coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

fn work(v: i64) (r: i64) {
    // the copies take different times for their values
    let until: i64 = time_clock_ns() + (v % 3) * 200000
    while time_clock_ns() < until { mut r = 0 }
    mut r = v * v
}

graph main {
    count(6) |> work[4, ordered] |> sink("stdout")
}
```

```output
0
1
4
9
16
25
```

With `by F` each value goes to the copy of its key, `F(v)` a whole number:
a copy sees all values of its keys, in their order, and may keep what it
knows of them, as a node that counts the packets of each flow does
(`flows |> count[8, by flow_of] |> totals`).

### When a node fails

A failure in a node (an index outside a slice, a division by zero, a
contract, `graph_fail`) stops the whole graph. A node may say otherwise:
`fail: skip` loses only the value whose call failed (a coroutine starts
again), `fail: restart(K, MS)` does so at most `K` times in `MS` ms, and
`fail: EDGE` sends the text of each failure to an edge of strings:

```alang
coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

fn pick(v: i64) (r: i64) {
    let xs: [i64] = [10, 20, 30]
    mut r = xs[v]
}

fn inverse(v: i64) (r: i64) { mut r = 60 / v }

graph main {
    errors = chan<string>(4)
    count(5) |> pick[fail: skip] |> inverse[fail: errors] |> sink("stdout")
    errors |> sink("stdout")
}
```

```output
6
3
2
```

`pick` fails for 3 and 4, which are lost; nothing fails in `inverse`, so
`errors` gets nothing. `--graph-stats` counts the failures of each node.

A coroutine that starts again begins with nothing. With `state` in its
brackets, its last parameter is a struct that the library keeps for each
copy: it copies the bytes aside whenever the copy asks for its next value,
and a copy that starts again after a failure gets them as they were before
the value that failed:

```alang
struct Tally { n: i64, sum: i64 }

coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

coro total(from: stream<i64>, st: *Tally) (to: stream<i64>) {
    for v in from {
        mut st.n = st.n + 1
        if v == 3 { let e: i64 = graph_fail("no 3") }
        mut st.sum = st.sum + v
    }
    yield st.n
    yield st.sum
}

graph main {
    count(6) |> total[state, fail: skip] |> sink("stdout")
}
```

```output
5
12
```

The node is written without its last argument; the struct holds numbers,
`bool` and structs of those, and starts as all 0. The 3 was counted when
it failed, and that count is gone with it. With `by F` each key stays with
the state of its copy (SYNTAX.md, "The state of a node"). A source may
have state too, which says what it sends next (the next section).

A function that gives a `Result` may write two edges: the payloads of `Ok`
go to the first, those of `Err` to the second:

```alang
import "lib/str.al"

coro words(n: i64) (r: stream<string>) {
    let all: [string] = ["12", "x", "7", "", "40"]
    for i in 0..n { yield all[i] }
}

fn number(s: string) (r: Result<i64, string>) {
    if str_len(s) == 0 { return Err("empty") }
    let v: i64 = 0
    for i in 0..str_len(s) {
        let c: i64 = str_at(s, i)
        if c < 48 || c > 57 { return Err(str_cat("not a number: ", s)) }
        mut v = v * 10 + c - 48
    }
    mut r = Ok(v)
}

graph main {
    good = chan<i64>(4)
    bad = chan<string>(4)
    sum = chan<string>(1)
    words(5) |> number |> (good, bad)
    good |> reduce(|v, s| v + s, 0) |> map(|v| (t: string) { mut t = str_of_int(v) }) |> sum
    (bad, sum) |> concat |> sink("stdout")
}
```

```output
not a number: x
empty
59
```

### Checkpoints: a long graph that goes on after a crash

A graph that runs for hours can keep its state in a file from time to
time, and go on from there when its program is started again after a
crash, a kill or a reboot. One line in the graph says where and how often:

```alang
struct Next { n: i64 }

// the numbers below n, from where the state says: it changes the state
// after the yield, so the state is what comes next
coro numbers(n: i64, st: *Next) (r: stream<i64>) {
    while st.n < n {
        yield st.n
        mut st.n = st.n + 1
    }
}

// keeps nothing from one value to the next
coro square(from: stream<i64>) (to: stream<i64>) {
    for v in from { yield v * v }
}

graph main {
    let k: i64 = graph_checkpoint("file:squares.ck", 60)
    numbers[state](5) |> square |> reduce(|v, s| v + s, 0) |> sink("stdout")
}
```

```output
30
```

Every 60 seconds the sources hold, the rest of the graph runs dry, and
the library writes what the edges hold and what each node keeps; then the
sources go on. A program that finds `squares.ck` when it starts goes on
from it, and the file goes when the graph has ended well. So a program
needs nothing else to survive a crash: no flag, no daemon, no network,
which is what an app on a phone wants. `--graph-checkpoint=file:PATH,SECONDS`
says the same from the command line, and `--graph-checkpoint=off` turns it
off; `--graph-stats` says how long the sources held (about a millisecond
for a fast graph).

The library has to know what every node keeps, so a graph with
checkpoints takes:

- functions and the parts of the library (`reduce`, `scan`, `window`,
  `zip`, `join`, ...; not `window_ms`, `timeout` and `debounce`);
- nodes with `state`, and sources with `state` like `numbers` above;
- coroutines that keep nothing from one value to the next: `let`s, one
  loop `for v in EDGE`, and nothing in the loop that changes a variable
  from outside it, as `square`;
- sources of files, of the store and `ticks`, and sinks of files and
  stdout. A sink of a file gets each value once; stdout prints again
  what it printed after the last checkpoint.

Anything else, such as a coroutine that counts in a variable of its own,
stops the graph at its start with a message that names the node and says
what to do (SYNTAX.md, "Checkpoints").

A checkpoint of another graph or of other arguments is refused with a
message, and so is one that is damaged (a part of it missing, a length
that is not what it was): the program stops and changes nothing, and the
person removes the file or names another place. Keep the file where only
the program writes: it is the state of the graph, and the graph goes on
with whatever values it holds.

### Calls that are remembered: memo

A node that is a function of one value may say `memo` in its brackets: a
call that was done before, by this run or by an earlier one, is not done
again. The store of the machine ([libraries](libraries.md#the-store-in-a-graph-sources-sinks-and-memo))
keeps for the program, the function and the value what the function
gave:

<!-- check: run env="ALANG_STORE=tmp/guide-store" -->
```alang
coro count(n: i64) (r: stream<i64>) {
    for i in 0..n { yield i }
}

// a slow way to the square of v
fn square(v: i64) (r: i64) {
    mut r = 0
    for k in 0..v * 1000000 {
        if k % 1000000 == 0 { mut r = r + v }
    }
}

graph main {
    count(6) |> square[2, ordered, memo] |> sink("stdout")
}
```

```output
0
1
4
9
16
25
```

The first run computes six squares; the second one computes none and
prints the same (`PROGRAM --graph-stats` says `memo 6 hits, 0 misses`).
A change of the program computes them again.

- `memo` is for a function of one value, `map(F)` and `filter(F)`. The
  compiler takes it only where the same value must give the same result:
  the code reads no clock, no chance, no file and no socket, changes no
  global and reads none that the program changes, and `F` is no closure
  over values of the graph. A coroutine, a part that keeps something
  (`reduce`, `scan`, a window), a node with `state` or `fail:` and
  `spawn` do not take it. Each refusal names its rule. On another host
  or a group of hosts the machine that starts the graph keeps the calls
  ([distributed](distributed.md#the-store-stays-here)).
- It pays for a function that takes milliseconds: a call that is
  remembered costs a hash of the value and a small file read (about 20
  microseconds on an M5 Max), a new one a small file written (about 0.1
  ms, and 4 KiB of the disk).
- A sink may give the results of a graph a name of the store,
  `sink("store:runs/sums")`: one object of all the values, which the name
  gets when the graph has ended well, and `source("store:runs/sums")`
  reads it in another graph or another program.

### A route as a node

A [route](language.md#routes) of the program is a node that reads one
edge. With an edge for each arm, a value goes to the edge of the first arm
whose condition holds, and the edge gets what the handler of the arm gives:

```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if chan_send(out, i) != 1 { break }
    }
}

fn small(x: i64) (r: i64) { mut r = x }
fn large(x: i64) (r: i64) { mut r = x / 100 }

route size {
    v if v < 100 => small,
    _ => large
}

graph main {
    few = chan<i64>(8)
    many = chan<i64>(8)
    first = chan<i64>(1)
    second = chan<i64>(1)

    numbers(1000) |> size |> (few, many)
    few |> reduce(|v, sum| v + sum, 0) |> first
    many |> reduce(|v, sum| v + sum, 0) |> second
    (first, second) |> concat |> sink("stdout")
}
```

```output
4950
4500
```

- With one edge, `numbers(1000) |> size |> show`, that edge gets what the
  handlers give.
- A value that no arm takes is dropped (a route without `_`).
- The handlers are functions of one value that give one; their types are
  those of the edges.
- `route(F)` of the library is the other way: the values pass as they
  are, and a function gives the number of the edge.

`parser --emit-graph` and `tools/graphview` draw a program's coroutines,
channels and graphs, and edit the graphs: nodes, edges, parts, and
nodes moved into a graph of their own ([debugging and
tools](debugging.md#seeing-the-graph-of-a-program)).

## Which to use

| You need | Use |
|---|---|
| a generator, a state machine | a `coro` and `coro_resume` |
| stages that hand values on, on one machine | a `graph` block: your coroutines and functions, the parts of `lib/graph.al`, and `chan<T>` edges |
| the same stages over several machines or pages | the same `graph` with `@HOST/` nodes and `dfvmd` |
| a server with many connections | one scheduler, a coroutine per connection, `io_wait_read` / `io_wait_write`, `lib/http.al` |
| a loop over a big array on every core | `par_for` with a closure or function |
| long-lived workers with your own queue | a scheduler with workers and channels; the runtime's own threads are for the libraries (`lib/llm/team.al` keeps a team of them, low-level) |
| arithmetic on vectors | kernel functions ([kernels](kernels.md)) |
