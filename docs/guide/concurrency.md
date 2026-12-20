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
made with `__coro_create(name, args...)` and run with
`__coro_resume(c)`, which gives the value of the next `yield`, or the
result when the coroutine ends. `__coro_done(c)` is 1 after the resume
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
    let c = __coro_create(counter, 5)
    while __coro_done(c) == 0 {
        println(__coro_resume(c))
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
calls, `for v in channel` and `__io_wait` must stand in the `coro`
itself; a function that it calls runs to its end without stopping (a
`__io_wait` there makes the whole thread wait). Write helpers as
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
    let v = await __coro_create(inner)
    yield v * 10
}

fn main() (r: i64) {
    let c = __coro_create(outer)
    for i in 0..3 { println(__coro_resume(c)) }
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
last value with `__coro_port(c)` (0 for the first result). A plain
`yield v` in such a coroutine goes to the last port used; name the port.

```alang
coro split(n: i64) (even: i64, odd: i64) {
    for i in 0..n {
        if i % 2 == 0 { yield even <- i } else { yield odd <- i }
    }
}

fn main() (r: i64) {
    let c = __coro_create(split, 4)
    for k in 0..4 {
        let v = __coro_resume(c)
        println(__coro_port(c) * 100 + v)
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

A channel is a queue of values of one type, `chan<T>`, with a capacity. `__chan_send(c, v)` gives 1 when the
value went in, 0 when the channel is full and -1 when it is closed;
`__chan_recv(c)` takes a value (0 when there is none). These two never
wait.

A **scheduler** runs coroutines. In a coroutine that it runs,
`__chan_send_b` and `__chan_recv_b` wait: they yield while the channel is
full or empty, and the scheduler runs another coroutine meanwhile.
`__chan_close(c)` ends a channel: what is in it can still be taken, then
the readers learn that nothing more comes.

A parameter of type `chan<T>` is a channel of values of `T`, and
`for v in c` in a coroutine takes its values until it is closed and
empty. Several coroutines may read one channel this way; each value goes
to one of them.

```alang
coro produce(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        let e: i64 = __chan_send_b(out, i)
    }
    let e: i64 = __chan_close(out)
}

coro work(from: chan<i64>, total: i64) {
    for v in from {
        let old: i64 = __atomic_add(total, v * v)
    }
}

fn main() (r: i64) {
    let ch = __chan_create(16)
    let total = __malloc(8)
    let q = __sched_create()
    __sched_set_workers(q, 0)          // one thread per processor
    __sched_spawn(q, __coro_create(produce, ch, 1000))
    for k in 0..4 {
        __sched_spawn(q, __coro_create(work, ch, total))
    }
    __sched_run(q)                     // returns when all have ended
    println(__atomic_load(total))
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
        __chan_send_b(out, j)          // a copy of j
    }
    __chan_close(out)
}

coro add_up(from: chan<Job>, to: chan<Done>) {
    for j in from {
        let d = Done { id: j.id }
        for x in j.data { mut d.sum += x }
        __chan_send_b(to, d)
    }
    __chan_close(to)
}

coro show(from: chan<Done>) {
    for d in from {
        print(d.id)
        print(" ")
        println(d.sum)
    }
}

fn main() (r: i64) {
    let jobs: chan<Job> = __chan_create(8)
    let results: chan<Done> = __chan_create(8)
    let q = __sched_create()
    __sched_spawn(q, __coro_create(make_jobs, jobs, 3))
    __sched_spawn(q, __coro_create(add_up, jobs, results))
    __sched_spawn(q, __coro_create(show, results))
    __sched_run(q)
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
hand gets its address: `let p: *Done = __coro_resume(c)`, then `*p` and
`free(p)`. Declare the channel with its type where it is made; a `c`
without a type carries whole numbers.

- Without `__sched_set_workers` a scheduler runs its coroutines one after
  the other on the calling thread. With `w` workers (0: one per
  processor) they run on up to `w` threads at once; then the coroutines
  share memory like threads do (`__atomic_add` above).
- With workers, a coroutine that a channel lets go on runs on the thread
  of the coroutine that sent or received, so coroutines that hand each
  other values stay on one thread and are fast. A coroutine in a long
  computation (about two microseconds or more without a channel builtin)
  keeps its thread, and the coroutines that wait behind it move to
  another one. A run has as many threads as had work at the same time.
- `__chan_wait_recv(c)` waits for a value (1) or the close (0), and
  `__chan_len(c)` is how many values wait. `__chan_wait_recv` followed by
  `__chan_recv` is a race when several coroutines read the channel; use
  `for v in c`.
- The scheduler keeps the frame of a finished coroutine (4 to 16 KiB). A
  program that starts a coroutine per request should start it with
  `spawn(q, c)` of `lib/spawn.al`, which gives the frame back (one worker
  only).
- A channel stays until the program ends. `__chan_free(c)` gives its
  memory back (80 bytes and 8 for every value it holds), so a program
  that makes a channel for every connection or request, such as a reply
  channel that a coroutine sends along with its requests, keeps the
  same memory over millions of them. Free a channel when nothing will
  use it again: it is closed, or no other coroutine or thread knows it,
  and the last value that was sent to it has been received. While a
  coroutine or a thread is seen waiting on it, `__chan_free` gives -1
  and keeps it.
- In a function (not a coroutine), `__chan_send_b` and `__chan_recv_b`
  do not wait: they are `__chan_send` and `__chan_recv`.

## Waiting for sockets and pipes

`__io_wait(fd, events)` in a coroutine waits until a descriptor is ready:
1 for data to read (or a connection to accept), 4 for room to write. The
scheduler polls all waiting descriptors at once and sleeps when nothing
can run, so one thread serves many connections. The sockets of
`lib/net.al` do not block: a call that cannot go on now gives a negative
number for which `net_again(k)` is 1, and the coroutine waits and tries
again.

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
            mut e = __io_wait(fd, 1)          // wait for bytes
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
                mut e = __io_wait(fd, 4)      // wait for room to send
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
        let e: i64 = __io_wait(sfd, 1)
        let fd: i64 = net_accept(sfd)
        while fd >= 0 {
            let c = http_open(fd, 65536)
            if c == 0 {
                mut e = net_close(fd)
            } else {
                mut e = spawn(q, __coro_create(conn, c))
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
    let q: i64 = __sched_create()
    __sched_spawn(q, __coro_create(listener, q, sfd))
    __sched_run(q)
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
stops cleanly. `examples/llm/serve.al` is a full server (an OpenAI-style
API with JSON bodies, listening addresses and access lists) and
`dfvm/daemon/dfvmd.al` another one, with processes and WebSockets.

## Threads and atomic memory

Threads come straight from the kernel. There are no keywords for them;
they are builtins:

| Builtin | |
|---|---|
| `__par_for(n, f, ctx)` | call `f(start, end, ctx)` for parts of `0..n` on `__par_workers()` threads and wait for all; `f` may be a closure |
| `__par_workers()`, `__par_set_workers(w)` | the number of parts (the number of processors unless set) |
| `__thread_spawn(f, arg)` | run `f(arg)` on a new thread (8 MiB of stack); it never ends before the program |
| `__thread_wait(p, v)`, `__thread_wake(p, n)` | sleep while the word at `p` is `v`; wake `n` sleepers of `p` |
| `__thread_yield()`, `__cpu_count()` | give the processor away; the number of processors |
| `__atomic_load(p)`, `__atomic_store(p, v)` | 8 bytes, atomically |
| `__atomic_add(p, v)`, `__atomic_swap(p, v)`, `__atomic_cas(p, old, new)` | change 8 bytes atomically; each gives the value before |
| `__fence()` | no memory access moves across it |

```alang
fn part(start: i64, end: i64, out: i64) (r: i64) {
    let s: i64 = 0
    for i in start..end { mut s = s + i * i }
    let old: i64 = __atomic_add(out, s)
    mut r = 0
}

fn signal(p: i64) (r: i64) {
    let old: i64 = __atomic_store(p, 1)
    mut r = __thread_wake(p, 1)
}

fn main() (r: i64) {
    let out = __malloc(8)
    __par_for(1000000, part, out)
    println(__atomic_load(out))

    let count = __malloc(8)
    __par_for(100, |s: i64, e: i64, c: i64| (r: i64) {
        let o: i64 = __atomic_add(c, e - s)
        mut r = 0
    }, count)
    println(__atomic_load(count))

    let flag = __malloc(8)
    let t: i64 = __thread_spawn(signal, flag)
    while __atomic_load(flag) == 0 {
        let w: i64 = __thread_wait(flag, 0)   // sleeps while the word is 0
    }
    println(__atomic_load(flag))
    mut r = 0
}
```

```output
333332833333500000
100
1
```

Safe from several threads at once: `__malloc`, the string builtins,
channels, `__par_for`, closures, schedulers, `lib/msg.al` and printing
(each line is one write). **Not safe**: the program's own globals and
memory (use the atomics), the region and slab allocators, and resuming
one coroutine from two threads.

## Graphs

A `graph` block wires its **nodes** together with channels, its **edges**.
A node is a coroutine, a function, a route, another graph, or a part of
`lib/graph.al` such as `source("stdin")` or `map(F)`. It replaces `main`,
comes with `lib/graph.al` (the compiler adds it, from the folder it runs
in: build from the top of the project, where the link `lib` is), and runs every
node as a coroutine on a scheduler with up to as many threads as there
are nodes (at most one per processor): nodes that only pass values on
share a thread, a node that computes for long gets one of its own.

```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

coro square(from: chan<i64>, to: chan<i64>) {
    for v in from {
        let e: i64 = __chan_send_b(to, v * v)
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
  ([below](#coroutines-that-yield)).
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
        if __chan_send_b(out, m) != 1 { break }
    }
}

coro describe(from: chan<msg>, to: chan<msg>) {
    for m in from {
        let v: i64 = msg_i64s(m)[0]
        let e: i64 = msg_free(m)
        let t: string = __str_cat("item ", __str_fmt_int(v))
        mut e = __chan_send_b(to, msg_of(view([u8], t, __str_len(t))))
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

Nodes on several threads must not change the same global.
`graph_threads(n)` sets the number of threads.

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

- The node keeps up to 16 values of each edge and sends them when it has
  16, when the coroutine waits (for a channel or a descriptor) or ends,
  and, in the form that yields one value for each, when it has yielded for
  all the values that came.
- What it yields to an edge that nobody reads any more is dropped; when
  nobody reads any of its edges, it ends. So `loop { yield i }` is a
  source that ends when its readers do.
- A coroutine of channels (`coro square(from: chan<i64>, to: chan<i64>)`)
  sends each value itself and so is the one to write when a value must go
  at once.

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
        if __chan_send_b(out, o) != 1 { break }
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
        if __chan_send_b(out, i) != 1 { break }
    }
}

coro label(from: chan<i64>, to: chan<i64>) {
    for v in from {
        region {
            let parts = make([string], 3)
            mut parts[0] = __str_fmt_int(v)
            mut parts[1] = __str_cat("item-", parts[0])
            mut parts[2] = __str_cat(parts[1], "-done")
            let e: i64 = __chan_send_b(to, __str_len(parts[2]))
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
        let e: i64 = __chan_send_b(left, i)
        mut e = __chan_send_b(right, i)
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
        if __chan_send_b(out, i) != 1 { break }
    }
}

fn square(x: i64) (r: i64) { mut r = x * x }

coro scale(from: chan<i64>, to: chan<i64>, k: i64) {
    for v in from {
        let e: i64 = __chan_send_b(to, v * k)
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

### A graph that a function runs

A graph whose parameters are all values, none an edge, is also a
function: a call runs the graph and returns when it has ended. A program
keeps its `main` and runs a graph when it needs one, and one after the
other:

<!-- check: run -->
```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 1..n + 1 {
        if __chan_send_b(out, i) != 1 { break }
    }
}

fn add(v: i64, s: i64) (r: i64) { mut r = v + s }

coro keep(from: chan<i64>, at: i64) {
    for v in from { __mem_store(at, v) }
}

graph total(n: i64, at: i64) {
    numbers(n) |> map(|x| x * x) |> reduce(add, 0) |> keep(at)
}

fn main() (r: i64) {
    let at: i64 = __malloc(8)
    let e: i64 = total(10, at)
    println(__mem_load(at))
    mut e = total(100, at)
    println(__mem_load(at))
    mut r = 0
}
```

```output
385
338350
```

The graph gets what it needs as its parameters (`graph_arg` has nothing
there). The server of `examples/llm` is such a graph, `srv_graph`, which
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
        if __chan_send_b(out, i) != 1 { break }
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
        let e: i64 = __chan_send_b(out, Count { n: n, steps: s })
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
  (`examples/tcp_echo_spawn.al`). The scheduler of the graph waits for
  all sockets at once.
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
| `source(PLACE)` | | 1 | gives the values of a file, a connection or the standard input |
| `sink(PLACE)` | 1 | | prints the values, or writes them to a file or a connection |
| `map(F)` | 1 | 1 | `F(v)` for every value |
| `filter(F)` | 1 | 1 | the values for which `F(v)` is true |
| `reduce(F, FIRST)` | 1 | 1 | one value at the end: `r = F(v, r)` for every value, from `FIRST` |
| `broadcast` | 1 | 1 or more | every value to each of its edges |
| `merge` | 1 or more | 1 | the values of all its edges, as they come |
| `concat` | 1 or more | 1 | all of its first edge, then all of the second, and so on |
| `split(F)` | 1 | 2 | the values for which `F(v)` is true to the first edge, the others to the second |
| `route(F)` | 1 | 1 or more | each value to edge number `F(v)`, from 0; -1 drops it |

```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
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
  `reduce` take about half a second on a laptop.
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

The place may be any expression that gives a string, such as
`graph_arg(0)`; one written as a string is checked by the compiler. A
part that cannot go on stops the graph with a message, for example
`graph main: source: cannot open the file numbers.bin`. A page has the
files and the input that it was given and no sockets, so a source or a
sink with `tcp:` or `tcp-listen:` stops the graph there.

### A route as a node

A [route](language.md#routes) of the program is a node that reads one
edge. With an edge for each arm, a value goes to the edge of the first arm
whose condition holds, and the edge gets what the handler of the arm gives:

```alang
coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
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
| a generator, a state machine | a `coro` and `__coro_resume` |
| stages that hand values on, on one machine | a `graph` block: your coroutines and functions, the parts of `lib/graph.al`, and `chan<T>` edges |
| the same stages over several machines or pages | the same `graph` with `@HOST/` nodes and `dfvmd` |
| a server with many connections | one scheduler, a coroutine per connection, `__io_wait`, `lib/http.al` |
| a loop over a big array on every core | `__par_for` with a closure or function |
| long-lived workers with your own queue | `__thread_spawn` and atomics (as `examples/gemma4_cpu/fast` does) |
| arithmetic on vectors | kernel functions ([kernels](kernels.md)) |
