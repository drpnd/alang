// Runtime of DFVM machine code
//
// The builtins of the DFVM that are written in alang instead of machine
// code: float literals and printing, the string builtins, the channels,
// the region and slab allocators, the coroutines and the scheduler, the
// threads, the heap, the text of numbers, the message for an index
// outside a slice, and the report of a crash.  The DFVM assembler
// (dfvm_as.al) carries the DFVM assembly of this file and adds it to a
// program that calls one of them, in an object file or run from memory.
// The bytecode interpreters have these builtins themselves and do not use
// this file.  A WebAssembly module (--target=web) has more of them from
// here, those that need no machine code of their own there: memory,
// printing and str_eq (see "The web", at the end).
//
// After a change here run selfhost/dfvm_rt_embed.sh, which compiles this
// file to DFVM assembly and writes it into dfvm_as.al.  A function rt_NAME
// here becomes @rt.NAME there, a name no alang program can define, and
// implements the builtin NAME (rt_web_NAME does so for the web alone).
//
// Strings are addresses of bytes that end with a zero byte.  A new string
// of n bytes is a piece of the heap of n + 1 bytes (see "The heap"),
// which the program may give back with __release(s, n + 1).

// A float is the 64 bits of a double.  The float of a literal, from its
// whole part ip and the fd digits fv behind the point: 3.25 is (3, 25,
// 2).  It is ip + fv / 10^fd, computed with floats.
// No float literal may stand in this function: it is the one that makes
// them.
fn rt_make_f64(ip: i64, fv: i64, fd: i64) (r: f64)
{
    let div: i64 = 0
    let n: i64 = 0
    mut div = 1
    mut n = fd
    while n > 0 {
        mut div = div * 10
        mut n = n - 1
    }
    let v: f64 = __i2f(ip)
    if fv > 0 {
        mut v = __fadd(v, __fdiv(__i2f(fv), __i2f(div)))
    }
    mut r = v
}

// Print the whole part of the float x and a line end.
fn rt_fprint(x: f64) (r: i64)
{
    println(__f2i(x))
    mut r = 0
}

// The number of bytes before the zero byte; 0 for the string 0, which
// is no string (reading at 0 ended the program).
fn rt_str_len(s: i64) (r: i64)
{
    mut r = 0
    if s != 0 {
        while __byte_load(s, r) != 0 {
            mut r = r + 1
        }
    }
}

// The hash of the bytes of s (__hash of a string): FNV-1a of 64 bits,
// whose bits are mixed once more, so that the low bits and the high bits
// of the hash both depend on every byte; 0 for the string 0, which is no
// string.  The interpreter of the compiler computes the same (interp.al).
fn rt_hash_str(s: i64) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    mut r = 0
    if s != 0 {
        mut r = 0xcbf29ce484222325
        mut c = __byte_load(s, 0)
        while c != 0 {
            mut r = (r ^ c) * 0x100000001b3
            mut i = i + 1
            mut c = __byte_load(s, i)
        }
        mut r = r * 0x9e3779b97f4a7c15
        mut r = r ^ ((r >> 32) & 0xffffffff)
    }
}

// Byte number i of s.
fn rt_str_at(s: i64, i: i64) (r: i64)
{
    mut r = __byte_load(s, i)
}

// -1, 0 or 1 as a sorts before, the same as, or after b (bytes compared
// as numbers from 0 to 255).
fn rt_str_cmp(a: i64, b: i64) (r: i64)
{
    let i: i64 = 0
    let ca: i64 = 0
    let cb: i64 = 0
    let done: i64 = 0
    mut r = 0
    mut i = 0
    mut done = 0
    while done == 0 {
        mut ca = __byte_load(a, i)
        mut cb = __byte_load(b, i)
        if ca < cb {
            mut r = 0 - 1
            mut done = 1
        }
        if ca > cb {
            mut r = 1
            mut done = 1
        }
        if ca == 0 {
            mut done = 1
        }
        mut i = i + 1
    }
}

// A new string: the bytes of a followed by the bytes of b.  The result
// is set by the last statement: a function that ends with a call or a
// store returns the value of that instead.
fn rt_str_cat(a: i64, b: i64) (r: i64)
{
    let la: i64 = 0
    let lb: i64 = 0
    let i: i64 = 0
    let p: i64 = 0
    mut la = rt_str_len(a)
    mut lb = rt_str_len(b)
    mut p = rt_heap_alloc(la + lb + 1)
    mut i = 0
    while i < la {
        __byte_store(p, i, __byte_load(a, i))
        mut i = i + 1
    }
    mut i = 0
    while i < lb {
        __byte_store(p, la + i, __byte_load(b, i))
        mut i = i + 1
    }
    __byte_store(p, la + lb, 0)
    mut r = p
}

// A new string: v in decimal, with "-" in front of a negative number.
// The digits are taken from the negative of the number, so the smallest
// number, which has no positive counterpart, comes out right as well.
// They are written from the end of a buffer on the stack, and the string
// is a piece of the heap of its own, which release can take.
fn rt_str_fmt_int(v: i64) (r: i64)
{
    let buf: i64 = 0
    let pos: i64 = 0
    let n: i64 = 0
    let p: i64 = 0
    let i: i64 = 0
    mut buf = __alloca(32)
    mut pos = 30
    mut n = v
    if n > 0 {
        mut n = 0 - n
    }
    if n == 0 {
        __byte_store(buf, pos, '0')
        mut pos = pos - 1
    }
    while n != 0 {
        __byte_store(buf, pos, 48 - (n % 10))
        mut pos = pos - 1
        mut n = n / 10
    }
    if v < 0 {
        __byte_store(buf, pos, '-')
        mut pos = pos - 1
    }
    mut n = 30 - pos
    mut p = rt_heap_alloc(n + 1)
    while i < n {
        __byte_store(p, i, __byte_load(buf, pos + 1 + i))
        mut i = i + 1
    }
    __byte_store(p, n, 0)
    mut r = p
}

// Channels.  A channel is a ring of 8-byte values in memory that
// several threads may use at once.  Its first 80 bytes describe it; the
// first word, +0, is how many values it can hold.  The other words by
// their offsets:
const CH_HEAD = 8           // the place of the next value to write
const CH_TAIL = 16          // the place of the next value to read
const CH_COUNT = 24         // the number of values waiting
const CH_LOCK = 32          // a lock (0 free, 1 taken), held while the
                            //   words above change
const CH_CLOSED = 40        // 1 once the channel is closed
const CH_CHANGE = 48        // a word that changes when a value comes in or
                            //   the channel is closed while threads wait
                            //   for it (they sleep on its low 4 bytes with
                            //   __thread_wait)
const CH_THREADS = 56       // the number of threads that wait for a value
const CH_RECV_WAIT = 64     // the coroutines that wait for a value, and
const CH_SEND_WAIT = 72     //   those that wait for room: lists through
                            //   the word CO_LINK of their frames, which
                            //   the scheduler fills when a coroutine stops
                            //   because of the channel (see "The
                            //   scheduler")
const CH_SLOTS = 80         // one slot for every value the channel can
                            //   hold
// Three words lie behind the slots, at these offsets plus 8 for every
// slot:
const CH_SENT = 80          // how many values have ever gone in (the live
                            //   view of a graph counts the values of its
                            //   edges so)
const CH_FULL = 88          // what a send does when the channel is full:
                            //   0 it fails (and the sender waits), 1 the
                            //   new value is dropped, 2 the oldest one is
                            //   dropped, plus 256 times the bytes of the
                            //   heap block that a value is the address of
                            //   and that a dropped value gives back (a
                            //   struct on an edge of a graph: lib/graph.al
                            //   sets this word)
const CH_DROPPED = 96       // how many values were dropped
const CH_SIZE = 104         // the bytes of a channel without its slots
//
// A value sent before the channel is closed can still be received; a
// send after the close fails.  A receiver learns of the close from
// chan_can_recv or chan_wait_recv: 0 when the channel is closed and no
// value is left.

// A new, empty channel that holds up to cap values.
fn rt_chan_create(cap: i64) (r: i64)
{
    let c: i64 = 0
    mut c = __malloc(CH_SIZE + cap * 8)
    __mem_store(c, cap)
    __mem_store(c + CH_SENT + cap * 8, 0)
    __mem_store(c + CH_FULL + cap * 8, 0)
    __mem_store(c + CH_DROPPED + cap * 8, 0)
    mut r = c
}

// The value v that a full channel c drops (the word behind its count of
// values): the heap block that it is the address of goes back.
fn rt_chan_drop(c: i64, v: i64) (r: i64)
{
    let cap: i64 = 0
    let k: i64 = 0
    mut cap = __mem_load(c)
    mut k = __mem_load(c + CH_FULL + cap * 8) >> 8
    if k > 0 {
        if v != 0 {
            mut r = __heap_free(v, k)
        }
    }
    __mem_store(c + CH_DROPPED + cap * 8, __mem_load(c + CH_DROPPED + cap * 8) + 1)
    mut r = 0
}

// Take the lock at address a (0 free, 1 taken): while another thread
// holds it, look at it again and again, and give the processor away
// after every 100 looks.  Locks are held for a few instructions only.
fn rt_chan_spin(a: i64) (r: i64)
{
    let n: i64 = 0
    let res: i64 = 0
    while __atomic_swap(a, 1) != 0 {
        mut n = 0
        while __atomic_load(a) != 0 {
            mut n = n + 1
            if n > 100 {
                mut res = __thread_yield()
                mut n = 0
            }
        }
    }
    mut r = 0
}

// Take the lock of the channel c.
fn rt_chan_lock(c: i64) (r: i64)
{
    mut r = rt_chan_spin(c + CH_LOCK)
}

// Give the lock of the channel c back.
fn rt_chan_unlock(c: i64) (r: i64)
{
    __atomic_store(c + CH_LOCK, 0)
    mut r = 0
}

// After a value came into the channel c, or it was closed: wake the
// threads that wait for it, if there are any.  A waiting thread counts
// itself at CH_THREADS before it looks at the channel, and sleeps only
// while CH_CHANGE is what it was before that look, so no wake is lost.
fn rt_chan_wake(c: i64) (r: i64)
{
    let res: i64 = 0
    if __atomic_load(c + CH_THREADS) != 0 {
        mut res = __atomic_add(c + CH_CHANGE, 1)
        mut res = __thread_wake(c + CH_CHANGE, 2147483647)
    }
    mut r = 0
}

// A queue of coroutines is three words: the first, the last and how
// many; a coroutine points to the next one with the word CO_LINK of its
// frame.
const QU_LAST = 8
const QU_COUNT = 16

// The caller holds the lock of the queue l.  Put the coroutine co at the
// end.
fn rt_chan_put(l: i64, co: i64) (r: i64)
{
    __mem_store(co + CO_LINK, 0)
    if __mem_load(l + QU_LAST) == 0 {
        __mem_store(l, co)
    } else {
        __mem_store(__mem_load(l + QU_LAST) + CO_LINK, co)
    }
    __mem_store(l + QU_LAST, co)
    __atomic_store(l + QU_COUNT, __mem_load(l + QU_COUNT) + 1)
    mut r = 0
}

// Take the first coroutine out of the queue l (the caller holds its
// lock); 0 when it is empty.
fn rt_chan_first(l: i64) (r: i64)
{
    let co: i64 = 0
    let nx: i64 = 0
    mut co = __mem_load(l)
    if co != 0 {
        mut nx = __mem_load(co + CO_LINK)
        __mem_store(l, nx)
        if nx == 0 {
            __mem_store(l + QU_LAST, 0)
        }
        __atomic_store(l + QU_COUNT, __mem_load(l + QU_COUNT) - 1)
    }
    mut r = co
}

// The coroutine co waited for a channel and can go on.  When a coroutine
// of the same scheduler does this on a worker, co goes to the end of that
// worker's own queue: it runs on the thread whose cache has its values,
// and no thread is woken for it (see "The scheduler").  Otherwise it goes
// into the shared queue of its scheduler (the word CO_SCHED of its
// frame), and a worker that waits is woken.
fn rt_chan_ready(co: i64) (r: i64)
{
    let q: i64 = 0
    let res: i64 = 0
    let me: i64 = 0
    let w: i64 = 0
    mut q = __mem_load(co + CO_SCHED)
    mut w = 0
    mut me = __coro_self()
    if me != 0 {
        if __mem_load(me + CO_SCHED) == q {
            // the record of the worker that runs me, when one does
            mut w = __mem_load(me + CO_LINK) - q
            if w < SC_WORKERS {
                mut w = 0
            }
            if w >= SC_PIECES {
                mut w = 0
            }
        }
    }
    if w != 0 {
        mut w = w + q
        if __atomic_swap(w, 1) != 0 {
            mut res = rt_chan_spin(w)
        }
        mut res = rt_chan_put(w + WK_QUEUE, co)
        __atomic_store(w, 0)
    } else {
        mut res = rt_chan_spin(q + SC_LOCK)
        mut res = rt_chan_put(q + SC_QUEUE, co)
        __atomic_store(q + SC_LOCK, 0)
        if __atomic_load(q + SC_IO_WAITING) != 0 {
            mut res = rt_io_kick(q)
        } else if __atomic_load(q + SC_SLEEPERS) != 0 {
            mut res = __atomic_add(q + SC_CHANGE, 1)
            mut res = __thread_wake(q + SC_CHANGE, 1)
        }
    }
    mut r = 0
}

// Every coroutine of the list that starts with co can go on.
fn rt_chan_ready_all(co: i64) (r: i64)
{
    let p: i64 = 0
    let nx: i64 = 0
    let res: i64 = 0
    mut p = co
    while p != 0 {
        mut nx = __mem_load(p + CO_LINK)
        // a proxy of a select (see "select") lets it go on once
        if __mem_load(p + CO_CODE) == 0 - 1 {
            mut res = rt_select_fire(p)
        } else {
            mut res = rt_chan_ready(p)
        }
        mut p = nx
    }
    mut r = 0
}

// A coroutine that a worker of a scheduler runs has the record of that
// worker at CO_LINK of its frame, from SC_WORKERS to SC_PIECES above its
// scheduler (CO_SCHED).  Every channel builtin counts itself in the word
// WK_STEPS of the record, so that other workers see that this one gets on
// (see "The scheduler").  The address of that word for the coroutine co,
// or 0.
fn rt_chan_worker(co: i64) (r: i64)
{
    let w: i64 = 0
    mut r = 0
    if co != 0 {
        mut w = __mem_load(co + CO_LINK) - __mem_load(co + CO_SCHED)
        if w >= SC_WORKERS {
            if w < SC_PIECES {
                mut r = __mem_load(co + CO_LINK) + WK_STEPS
            }
        }
    }
}

// Put v into the channel c.  1; 0 when the channel is full, -1 when it
// is closed.
fn rt_chan_send(c: i64, v: i64) (r: i64)
{
    let cap: i64 = 0
    let head: i64 = 0
    let done: i64 = 0
    let res: i64 = 0
    let wl: i64 = 0
    let co: i64 = 0
    let w: i64 = 0
    mut done = 0
    mut wl = 0
    mut co = __coro_self()
    if co != 0 {
        mut w = __mem_load(co + CO_LINK) - __mem_load(co + CO_SCHED)
        if w >= SC_WORKERS {
            if w < SC_PIECES {
                mut w = __mem_load(co + CO_LINK)
                __mem_store(w + WK_STEPS, __mem_load(w + WK_STEPS) + 1)
            }
        }
    }
    if __atomic_swap(c + CH_LOCK, 1) != 0 {
        mut res = rt_chan_spin(c + CH_LOCK)
    }
    if __mem_load(c + CH_CLOSED) != 0 {
        mut done = 0 - 1
    } else {
        mut cap = __mem_load(c)
        if __mem_load(c + CH_COUNT) >= cap {
            // full: a channel that drops values
            mut w = __mem_load(c + CH_FULL + cap * 8) & 255
            if w == 1 {
                mut res = rt_chan_drop(c, v)
                __mem_store(c + CH_SENT + cap * 8, __mem_load(c + CH_SENT + cap * 8) + 1)
                mut done = 2
            }
            if w == 2 {
                mut res = rt_chan_drop(c, __mem_load(c + CH_SLOTS + __mem_load(c + CH_TAIL) * 8))
                mut head = __mem_load(c + CH_TAIL) + 1
                if head >= cap {
                    mut head = 0
                }
                __mem_store(c + CH_TAIL, head)
                __mem_store(c + CH_COUNT, __mem_load(c + CH_COUNT) - 1)
            }
        }
        if __mem_load(c + CH_COUNT) < cap {
            mut head = __mem_load(c + CH_HEAD)
            __mem_store(c + CH_SLOTS + head * 8, v)
            mut head = head + 1
            if head >= cap {
                mut head = 0
            }
            __mem_store(c + CH_HEAD, head)
            __mem_store(c + CH_COUNT, __mem_load(c + CH_COUNT) + 1)
            __mem_store(c + CH_SENT + cap * 8, __mem_load(c + CH_SENT + cap * 8) + 1)
            mut done = 1
            mut wl = __mem_load(c + CH_RECV_WAIT)
            __mem_store(c + CH_RECV_WAIT, 0)
        }
    }
    __atomic_store(c + CH_LOCK, 0)
    if done == 2 {
        mut done = 1
    } else if done == 1 {
        if __atomic_load(c + CH_THREADS) != 0 {
            mut res = rt_chan_wake(c)
        }
        if wl != 0 {
            mut res = rt_chan_ready_all(wl)
        }
    }
    mut r = done
}

// Put up to n values, 8 bytes each from the address p on, into the
// channel c under one lock.  How many went in: 0 when the channel is
// full; -1 when it is closed.
fn rt_chan_send_n(c: i64, p: i64, n: i64) (r: i64)
{
    let n0: i64 = 0
    let cap: i64 = 0
    let head: i64 = 0
    let done: i64 = 0
    let res: i64 = 0
    let wl: i64 = 0
    let w: i64 = 0
    let k: i64 = 0
    let i: i64 = 0
    mut done = 0
    mut n0 = n
    mut wl = 0
    mut w = rt_chan_worker(__coro_self())
    if w != 0 {
        __mem_store(w, __mem_load(w) + 1)
    }
    if __atomic_swap(c + CH_LOCK, 1) != 0 {
        mut res = rt_chan_spin(c + CH_LOCK)
    }
    if __mem_load(c + CH_CLOSED) != 0 {
        mut done = 0 - 1
    } else {
        mut cap = __mem_load(c)
        mut k = cap - __mem_load(c + CH_COUNT)
        // a channel that drops values takes all n of them, and they all
        // count as gone in
        mut i = __mem_load(c + CH_FULL + cap * 8) & 255
        if i > 0 {
            __mem_store(c + CH_SENT + cap * 8, __mem_load(c + CH_SENT + cap * 8) + n)
        }
        if i == 1 {
            while k < n {
                mut res = rt_chan_drop(c, __mem_load(p + (n - 1) * 8))
                mut n = n - 1
            }
        }
        if i == 2 {
            while n > cap {
                mut res = rt_chan_drop(c, __mem_load(p))
                mut p = p + 8
                mut n = n - 1
            }
            while k < n {
                mut head = __mem_load(c + CH_TAIL)
                mut res = rt_chan_drop(c, __mem_load(c + CH_SLOTS + head * 8))
                mut head = head + 1
                if head >= cap {
                    mut head = 0
                }
                __mem_store(c + CH_TAIL, head)
                __mem_store(c + CH_COUNT, __mem_load(c + CH_COUNT) - 1)
                mut k = k + 1
            }
        }
        if i > 0 {
            mut done = n0
            if k > n {
                mut k = n
            }
            __mem_store(c + CH_SENT + cap * 8, __mem_load(c + CH_SENT + cap * 8) - k)
        }
        if k > n {
            mut k = n
        }
        if k > 0 {
            mut head = __mem_load(c + CH_HEAD)
            mut i = 0
            while i < k {
                __mem_store(c + CH_SLOTS + head * 8, __mem_load(p + i * 8))
                mut head = head + 1
                if head >= cap {
                    mut head = 0
                }
                mut i = i + 1
            }
            __mem_store(c + CH_HEAD, head)
            __mem_store(c + CH_COUNT, __mem_load(c + CH_COUNT) + k)
            __mem_store(c + CH_SENT + cap * 8, __mem_load(c + CH_SENT + cap * 8) + k)
            if done == 0 {
                mut done = k
            }
            mut wl = __mem_load(c + CH_RECV_WAIT)
            __mem_store(c + CH_RECV_WAIT, 0)
        }
    }
    __atomic_store(c + CH_LOCK, 0)
    if wl != 0 || (done > 0 && k > 0) {
        if __atomic_load(c + CH_THREADS) != 0 {
            mut res = rt_chan_wake(c)
        }
        if wl != 0 {
            mut res = rt_chan_ready_all(wl)
        }
    }
    mut r = done
}

// Take the oldest value out of the channel c.  0 when it is empty.
fn rt_chan_recv(c: i64) (r: i64)
{
    let tail: i64 = 0
    let v: i64 = 0
    let res: i64 = 0
    let wl: i64 = 0
    let co: i64 = 0
    let w: i64 = 0
    mut v = 0
    mut wl = 0
    mut co = __coro_self()
    if co != 0 {
        mut w = __mem_load(co + CO_LINK) - __mem_load(co + CO_SCHED)
        if w >= SC_WORKERS {
            if w < SC_PIECES {
                mut w = __mem_load(co + CO_LINK)
                __mem_store(w + WK_STEPS, __mem_load(w + WK_STEPS) + 1)
            }
        }
    }
    if __atomic_swap(c + CH_LOCK, 1) != 0 {
        mut res = rt_chan_spin(c + CH_LOCK)
    }
    if __mem_load(c + CH_COUNT) != 0 {
        mut tail = __mem_load(c + CH_TAIL)
        mut v = __mem_load(c + CH_SLOTS + tail * 8)
        mut tail = tail + 1
        if tail >= __mem_load(c) {
            mut tail = 0
        }
        __mem_store(c + CH_TAIL, tail)
        __mem_store(c + CH_COUNT, __mem_load(c + CH_COUNT) - 1)
        mut wl = __mem_load(c + CH_SEND_WAIT)
        __mem_store(c + CH_SEND_WAIT, 0)
    }
    __atomic_store(c + CH_LOCK, 0)
    if wl != 0 {
        mut res = rt_chan_ready_all(wl)
    }
    mut r = v
}

// Take up to n of the oldest values out of the channel c under one lock,
// into the memory from the address p on, 8 bytes each.  How many: 0 when
// the channel is empty (chan_can_recv says whether it is closed too).
fn rt_chan_recv_n(c: i64, p: i64, n: i64) (r: i64)
{
    let tail: i64 = 0
    let cap: i64 = 0
    let res: i64 = 0
    let wl: i64 = 0
    let w: i64 = 0
    let k: i64 = 0
    let i: i64 = 0
    mut wl = 0
    mut w = rt_chan_worker(__coro_self())
    if w != 0 {
        __mem_store(w, __mem_load(w) + 1)
    }
    if __atomic_swap(c + CH_LOCK, 1) != 0 {
        mut res = rt_chan_spin(c + CH_LOCK)
    }
    mut k = __mem_load(c + CH_COUNT)
    if k > n {
        mut k = n
    }
    if k > 0 {
        mut cap = __mem_load(c)
        mut tail = __mem_load(c + CH_TAIL)
        mut i = 0
        while i < k {
            __mem_store(p + i * 8, __mem_load(c + CH_SLOTS + tail * 8))
            mut tail = tail + 1
            if tail >= cap {
                mut tail = 0
            }
            mut i = i + 1
        }
        __mem_store(c + CH_TAIL, tail)
        __mem_store(c + CH_COUNT, __mem_load(c + CH_COUNT) - k)
        mut wl = __mem_load(c + CH_SEND_WAIT)
        __mem_store(c + CH_SEND_WAIT, 0)
    } else {
        mut k = 0
    }
    __atomic_store(c + CH_LOCK, 0)
    if wl != 0 {
        mut res = rt_chan_ready_all(wl)
    }
    mut r = k
}

// Take the oldest value out of the channel c for the coroutine that runs:
// 1, and the value is in the word CO_WAIT_FOR of its frame, or 0 when the
// channel is empty.  When several coroutines receive from one channel, another
// one may take the value that chan_wait_recv saw; a receive with
// chan_recv would give 0 then, which may also be a value.
fn rt_chan_take(c: i64) (r: i64)
{
    let tail: i64 = 0
    let res: i64 = 0
    let wl: i64 = 0
    let co: i64 = 0
    let w: i64 = 0
    mut r = 0
    mut wl = 0
    mut co = __coro_self()
    if co != 0 {
        mut w = __mem_load(co + CO_LINK) - __mem_load(co + CO_SCHED)
        if w >= SC_WORKERS {
            if w < SC_PIECES {
                mut w = __mem_load(co + CO_LINK)
                __mem_store(w + WK_STEPS, __mem_load(w + WK_STEPS) + 1)
            }
        }
        // an empty channel needs no lock: the caller waits for a value
        if __atomic_load(c + CH_COUNT) != 0 {
            if __atomic_swap(c + CH_LOCK, 1) != 0 {
                mut res = rt_chan_spin(c + CH_LOCK)
            }
            if __mem_load(c + CH_COUNT) != 0 {
                mut tail = __mem_load(c + CH_TAIL)
                __mem_store(co + CO_WAIT_FOR, __mem_load(c + CH_SLOTS + tail * 8))
                mut tail = tail + 1
                if tail >= __mem_load(c) {
                    mut tail = 0
                }
                __mem_store(c + CH_TAIL, tail)
                __mem_store(c + CH_COUNT, __mem_load(c + CH_COUNT) - 1)
                mut wl = __mem_load(c + CH_SEND_WAIT)
                __mem_store(c + CH_SEND_WAIT, 0)
                mut r = 1
            }
            __atomic_store(c + CH_LOCK, 0)
            if wl != 0 {
                mut res = rt_chan_ready_all(wl)
            }
        }
    }
}

// The number of values waiting in the channel c.
fn rt_chan_len(c: i64) (r: i64)
{
    mut r = __atomic_load(c + CH_COUNT)
}

// Close the channel c: later sends fail, and receivers learn that no
// value will come after the ones waiting.  0.
fn rt_chan_close(c: i64) (r: i64)
{
    let res: i64 = 0
    let wr: i64 = 0
    let ws: i64 = 0
    mut res = rt_chan_lock(c)
    __mem_store(c + CH_CLOSED, 1)
    mut wr = __mem_load(c + CH_RECV_WAIT)
    mut ws = __mem_load(c + CH_SEND_WAIT)
    __mem_store(c + CH_RECV_WAIT, 0)
    __mem_store(c + CH_SEND_WAIT, 0)
    mut res = rt_chan_unlock(c)
    mut res = rt_chan_wake(c)
    mut res = rt_chan_ready_all(wr)
    mut res = rt_chan_ready_all(ws)
    mut r = 0
}

// What a receive from the channel c would find: 1 a value, 0 nothing
// because the channel is closed and empty, -1 nothing yet (empty, not
// closed).  No send comes after the close, so a count read after the
// close is seen is final.
fn rt_chan_can_recv(c: i64) (r: i64)
{
    let k: i64 = 0
    mut k = 0 - 1
    if __atomic_load(c + CH_COUNT) > 0 {
        mut k = 1
    } else if __atomic_load(c + CH_CLOSED) != 0 {
        mut k = 0
        if __atomic_load(c + CH_COUNT) > 0 {
            mut k = 1
        }
    }
    mut r = k
}

// Wait until the channel c has a value (1) or is closed and empty (0).
// A coroutine does not call this: the machine code of chan_wait_recv in
// a coroutine yields while the channel is empty.  Here the thread sleeps.
fn rt_chan_wait_recv(c: i64) (r: i64)
{
    let k: i64 = 0
    let s: i64 = 0
    let res: i64 = 0
    mut res = __atomic_add(c + CH_THREADS, 1)
    mut k = rt_chan_can_recv(c)
    while k < 0 {
        mut s = __atomic_load(c + CH_CHANGE) & 4294967295
        mut k = rt_chan_can_recv(c)
        if k < 0 {
            mut res = __thread_wait(c + CH_CHANGE, s)
        }
    }
    mut res = __atomic_add(c + CH_THREADS, 0 - 1)
    mut r = k
}

// Give the memory of the channel c back to the heap (80 bytes and a slot
// for every value it can hold).  Nothing may use c afterwards: the
// program frees a channel that is closed, or that no other coroutine or
// thread knows, after its last send and receive.  0, also for c 0; -1,
// and c is kept, while a coroutine or a thread still waits on it.
fn rt_chan_free(c: i64) (r: i64)
{
    let k: i64 = 0
    let res: i64 = 0
    if c != 0 {
        if __atomic_load(c + CH_THREADS) != 0 {
            mut k = 0 - 1
        }
        if __atomic_load(c + CH_RECV_WAIT) != 0 {
            mut k = 0 - 1
        }
        if __atomic_load(c + CH_SEND_WAIT) != 0 {
            mut k = 0 - 1
        }
        if k == 0 {
            mut res = __release(c, CH_SIZE + __mem_load(c) * 8)
        }
    }
    mut r = k
}

// === select ===
//
// select { v <- a => ..., b <- x => ..., after(ms) => ..., _ => ... } waits
// until one of its arms can go (SYNTAX.md, "select").  The compiler
// writes the record of a select on the heap (64 + 88 bytes for each arm
// with a channel, all 0 but what it fills) and gives it to __select (rt_select): a .func lets
// its thread wait in it.  In a coroutine the machine code is a loop
// around __select_try (rt_select_try), which suspends with the kind 6 and
// the record at CO_WAIT_FOR of the frame while no arm can go; the worker
// that ran the coroutine parks it then (rt_sched_select).  The first word
// of the record, +0, is n, the number of arms with a channel; then:
const SEL_FLAGS = 8         // 1 with an arm _ (no waiting), 2 with after (a
                            //   time), 4 while the coroutine waits for
                            //   that time as for a descriptor
const SEL_TIME = 16         // the time of after (clock_ns)
const SEL_VALUE = 24        // the value that a receive took
const SEL_STATE = 32        // the wait: 0 open, 1 let go on, 2 being
                            //   parked, 3 let go on while being parked
const SEL_USERS = 40        // how many proxies and parkers may still touch
                            //   the record and the frame; the record goes
                            //   back only at 0 (rt_select_unpark)
const SEL_CORO = 48         // the coroutine that waits, 0 for a thread
const SEL_SLEEP = 56        // a word that the thread sleeps on
const SEL_ARMS = 64         // the arms, 24 bytes each, and behind them a
                            //   proxy of 64 bytes for each arm
// An arm is the channel and:
const ARM_KIND = 8          // 1 to receive or 2 to send
const ARM_VALUE = 16        // the value to send
// A coroutine is in one list at a time (the word CO_LINK of its frame),
// so a proxy stands for it in the waiting list of the channel of an arm
// (CH_RECV_WAIT for a value, CH_SEND_WAIT for room).  Its first word is
// the record, its word CO_LINK the next in the list, and:
const PX_MARK = 8           // -1 (no code: what tells a proxy from the
                            //   frame of a coroutine, CO_CODE)
const PX_LISTED = 16        // 1 while it is in a list
// rt_chan_ready_all lets a proxy go with
// rt_select_fire, which lets the coroutine (or the thread) go on once.  A
// coroutine with a time waits as for a descriptor with that time and no
// descriptor; a proxy that fires sets the time to 0 instead, so that only
// the poller lets it go on.

// The proxy of the arm i of the record s.
fn rt_select_proxy(s: i64, i: i64) (r: i64)
{
    mut r = s + SEL_ARMS + __mem_load(s) * 24 + i * 64
}

// Take the oldest value of the channel c into SEL_VALUE of the record s:
// 1, 0 when the channel is empty, -1 when it is empty and closed.
fn rt_select_take(c: i64, s: i64) (r: i64)
{
    let tail: i64 = 0
    let wl: i64 = 0
    let res: i64 = 0
    mut r = 0
    mut res = rt_chan_lock(c)
    if __mem_load(c + CH_COUNT) != 0 {
        mut tail = __mem_load(c + CH_TAIL)
        __mem_store(s + SEL_VALUE, __mem_load(c + CH_SLOTS + tail * 8))
        mut tail = tail + 1
        if tail >= __mem_load(c) {
            mut tail = 0
        }
        __mem_store(c + CH_TAIL, tail)
        __mem_store(c + CH_COUNT, __mem_load(c + CH_COUNT) - 1)
        mut wl = __mem_load(c + CH_SEND_WAIT)
        __mem_store(c + CH_SEND_WAIT, 0)
        mut r = 1
    } else if __mem_load(c + CH_CLOSED) != 0 {
        mut r = 0 - 1
    }
    mut res = rt_chan_unlock(c)
    if wl != 0 {
        mut res = rt_chan_ready_all(wl)
    }
}

// The proxies of the record s out of the lists they are in, and a wait
// until no proxy and no parker touches the record any more.
fn rt_select_unpark(s: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let p: i64 = 0
    let a: i64 = 0
    let c: i64 = 0
    let l: i64 = 0
    let x: i64 = 0
    let prev: i64 = 0
    let res: i64 = 0
    let k: i64 = 0
    mut n = __mem_load(s)
    while i < n {
        mut p = rt_select_proxy(s, i)
        if __atomic_load(p + PX_LISTED) == 1 {
            mut a = s + SEL_ARMS + i * 24
            mut c = __mem_load(a)
            mut l = c + CH_RECV_WAIT
            if __mem_load(a + ARM_KIND) == 2 {
                mut l = c + CH_SEND_WAIT
            }
            mut res = rt_chan_lock(c)
            mut prev = 0
            mut x = __mem_load(l)
            while (x != 0) & (x != p) {
                mut prev = x
                mut x = __mem_load(x + CO_LINK)
            }
            if x == p {
                if prev == 0 {
                    __mem_store(l, __mem_load(p + CO_LINK))
                } else {
                    __mem_store(prev + CO_LINK, __mem_load(p + CO_LINK))
                }
                __atomic_store(p + PX_LISTED, 0)
                mut res = __atomic_add(s + SEL_USERS, 0 - 1)
            }
            mut res = rt_chan_unlock(c)
        }
        mut i = i + 1
    }
    // the proxies that a channel took out of its list, and a parker
    mut k = 0
    while __atomic_load(s + SEL_USERS) != 0 {
        mut k = k + 1
        if k > 100 {
            mut res = __thread_yield()
            mut k = 0
        }
    }
    mut r = 0
}

// The arm of the record s that can go, done: its number, n for after
// when its time has come, n + 1 for _, -1 when the select waits, -2 when
// no arm can ever go (every channel is closed, and there is no time).
// The arms are tried in their order.
fn rt_select_try(s: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let a: i64 = 0
    let k: i64 = 0
    let closed: i64 = 0
    let co: i64 = 0
    let res: i64 = 0
    mut res = rt_select_unpark(s)
    __atomic_store(s + SEL_STATE, 0)
    __mem_store(s + SEL_FLAGS, __mem_load(s + SEL_FLAGS) & 3)
    // a late proxy may have left the time of a wait in the frame
    mut co = __coro_self()
    if co != 0 {
        __mem_store(co + CO_WAIT, 0)
        __mem_store(co + CO_WAIT_FOR, 0)
    }
    mut n = __mem_load(s)
    mut r = 0 - 1
    while (i < n) & (r < 0) {
        mut a = s + SEL_ARMS + i * 24
        if __mem_load(a + ARM_KIND) == 1 {
            mut k = rt_select_take(__mem_load(a), s)
        } else {
            mut k = rt_chan_send(__mem_load(a), __mem_load(a + ARM_VALUE))
        }
        if k == 1 {
            mut r = i
        }
        if k < 0 {
            mut closed = closed + 1
        }
        mut i = i + 1
    }
    if r < 0 {
        if (__mem_load(s + SEL_FLAGS) & 1) != 0 {
            mut r = n + 1
        } else if (__mem_load(s + SEL_FLAGS) & 2) != 0 {
            if __clock_ns() >= __mem_load(s + SEL_TIME) {
                mut r = n
            }
        } else if closed == n {
            mut r = 0 - 2
        }
    }
}

// The proxy p was in a waiting list that a channel let go: the select of
// its record goes on, once.
fn rt_select_fire(p: i64) (r: i64)
{
    let s: i64 = 0
    let v: i64 = 0
    let done: i64 = 0
    let res: i64 = 0
    mut s = __mem_load(p)
    while done == 0 {
        mut v = __atomic_load(s + SEL_STATE)
        if v == 0 {
            if __atomic_cas(s + SEL_STATE, 0, 1) == 0 {
                mut res = rt_select_wake(s)
                mut done = 1
            }
        } else if v == 2 {
            if __atomic_cas(s + SEL_STATE, 2, 3) == 2 {
                mut done = 1
            }
        } else {
            mut done = 1
        }
    }
    __atomic_store(p + PX_LISTED, 0)
    mut res = __atomic_add(s + SEL_USERS, 0 - 1)
    mut r = 0
}

// Let the select of the record s go on: its thread, its coroutine, or
// the time of the coroutine's wait to 0, which the poller then finds.
fn rt_select_wake(s: i64) (r: i64)
{
    let co: i64 = 0
    let res: i64 = 0
    mut co = __mem_load(s + SEL_CORO)
    if co == 0 {
        mut res = __atomic_add(s + SEL_SLEEP, 1)
        mut res = __thread_wake(s + SEL_SLEEP, 1)
    } else if (__mem_load(s + SEL_FLAGS) & 4) != 0 {
        __mem_store(co + CO_WAIT, 5)
        mut res = rt_io_kick(__mem_load(co + CO_SCHED))
    } else {
        mut res = rt_chan_ready(co)
    }
    mut r = 0
}

// The proxies of the record s into the waiting lists of the channels of
// its arms, unless an arm can go: 1 then, else 0.  The caller has set
// the state of the wait to 2 and counted itself at SEL_USERS.
fn rt_select_park(s: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let a: i64 = 0
    let c: i64 = 0
    let p: i64 = 0
    let res: i64 = 0
    let cap: i64 = 0
    mut r = 0
    mut n = __mem_load(s)
    while (i < n) & (r == 0) {
        mut a = s + SEL_ARMS + i * 24
        mut c = __mem_load(a)
        mut p = rt_select_proxy(s, i)
        mut res = rt_chan_lock(c)
        if __mem_load(c + CH_CLOSED) == 0 {
            mut cap = __mem_load(c)
            if __mem_load(a + ARM_KIND) == 1 {
                if __mem_load(c + CH_COUNT) > 0 {
                    mut r = 1
                } else {
                    __mem_store(p, s)
                    __mem_store(p + PX_MARK, 0 - 1)
                    __atomic_store(p + PX_LISTED, 1)
                    __mem_store(p + CO_LINK, __mem_load(c + CH_RECV_WAIT))
                    __mem_store(c + CH_RECV_WAIT, p)
                    mut res = __atomic_add(s + SEL_USERS, 1)
                }
            } else {
                // room, or a channel that drops a value when it is full
                if (__mem_load(c + CH_COUNT) < cap) | ((__mem_load(c + CH_FULL + cap * 8) & 255) != 0) {
                    mut r = 1
                } else {
                    __mem_store(p, s)
                    __mem_store(p + PX_MARK, 0 - 1)
                    __atomic_store(p + PX_LISTED, 1)
                    __mem_store(p + CO_LINK, __mem_load(c + CH_SEND_WAIT))
                    __mem_store(c + CH_SEND_WAIT, p)
                    mut res = __atomic_add(s + SEL_USERS, 1)
                }
            }
        } else if __mem_load(a + ARM_KIND) == 1 {
            // closed, and a value still in it
            if __mem_load(c + CH_COUNT) > 0 {
                mut r = 1
            }
        }
        mut res = rt_chan_unlock(c)
        mut i = i + 1
    }
    if r == 0 {
        if (__mem_load(s + SEL_FLAGS) & 2) != 0 {
            if __clock_ns() >= __mem_load(s + SEL_TIME) {
                mut r = 1
            }
        }
    }
}

// End the parking of the record s (the state 2) of the coroutine c of
// the scheduler q (0 for a thread): 1 when the select is to go on at
// once, because an arm could go (go 1) or a proxy fired while it was
// parked.  A coroutine that waits for its time gets the time 0 then, and
// the poller lets it go.  The parker does not count at SEL_USERS any more
// after this.
fn rt_select_parked(s: i64, go: i64, c: i64, q: i64) (r: i64)
{
    let old: i64 = 0
    let res: i64 = 0
    mut r = go
    if go == 1 {
        __atomic_store(s + SEL_STATE, 1)
    } else {
        // open (2 to 0), unless a proxy fired meanwhile (3 to 1): the
        // state never passes 0 then, so no proxy lets it go on as well
        mut old = __atomic_cas(s + SEL_STATE, 2, 0)
        if old == 3 {
            __atomic_store(s + SEL_STATE, 1)
            if (__mem_load(s + SEL_FLAGS) & 4) != 0 {
                __mem_store(c + CO_WAIT, 5)
                mut res = rt_io_kick(q)
            } else {
                mut r = 1
            }
        }
    }
    mut res = __atomic_add(s + SEL_USERS, 0 - 1)
}

// __select(s) in a .func: the thread waits until an arm can go (see
// rt_select_try for the result).  With a time it looks again every
// millisecond; without one it sleeps until a proxy wakes it.
fn rt_select(s: i64) (r: i64)
{
    let go: i64 = 0
    let w: i64 = 0
    let res: i64 = 0
    let left: i64 = 0
    mut r = rt_select_try(s)
    while r == 0 - 1 {
        __mem_store(s + SEL_CORO, 0)
        mut res = __atomic_add(s + SEL_USERS, 1)
        __atomic_store(s + SEL_STATE, 2)
        mut w = __atomic_load(s + SEL_SLEEP) & 4294967295
        mut go = rt_select_park(s)
        mut go = rt_select_parked(s, go, 0, 0)
        if go == 0 {
            if (__mem_load(s + SEL_FLAGS) & 2) != 0 {
                mut left = (__mem_load(s + SEL_TIME) - __clock_ns() + 999999) / 1000000
                if left > 1 {
                    mut left = 1
                }
                if left > 0 {
                    mut res = __poll(0, 0, left)
                }
            } else if __atomic_load(s + SEL_STATE) == 0 {
                mut res = __thread_wait(s + SEL_SLEEP, w)
            }
        }
        mut r = rt_select_try(s)
    }
}

// The time of day: nanoseconds since 1970-01-01 00:00 UTC (time_ns).
// os_time puts the seconds at p and the fraction at p + 8: microseconds
// in 4 bytes on macOS and iOS (gettimeofday), nanoseconds elsewhere.
fn rt_time_ns() (r: i64)
{
    let p: i64 = __alloca(16)
    let k: i64 = 0
    let f: i64 = 0
    __mem_store(p, 0)
    __mem_store(p + 8, 0)
    mut k = __os_time(p)
    mut f = __mem_load(p + 8)
    if __target_os() == 0 {
        mut f = (f & 4294967295) * 1000
    }
    mut r = __mem_load(p) * 1000000000 + f
}

// n random bytes of the kernel at p (random): 0, or the negative error
// number of the kernel.  os_entropy gives at most 256 bytes at once: 0
// (getentropy on macOS and iOS) or how many (getrandom), and a call that
// a signal cut short (-4) is made again.
fn rt_random(p: i64, n: i64) (r: i64)
{
    let at: i64 = 0
    let m: i64 = 0
    let k: i64 = 0
    let e: i64 = 0
    while at < n {
        mut m = n - at
        if m > 256 {
            mut m = 256
        }
        mut k = __os_entropy(p + at, m)
        if k > 0 {
            if k < m {
                mut m = k
            }
        }
        if k == 0 - 4 {
            mut m = 0
        } else if k < 0 {
            mut e = k
            mut m = n - at
        }
        mut at = at + m
    }
    mut r = e
}

// The most memory the program has held at once, in bytes (mem_peak): the
// word ru_maxrss at +32 of what os_rusage writes, bytes on macOS, iOS and
// the web (the size of the memory of the module), KiB on Linux and
// FreeBSD.  A negative error number when the call fails.
fn rt_mem_peak() (r: i64)
{
    let p: i64 = __alloca(144)
    let k: i64 = 0
    let m: i64 = 0
    __mem_store(p + 32, 0)
    mut k = __os_rusage(p)
    mut m = __mem_load(p + 32)
    if __target_os() == 1 {
        mut m = m * 1024
    }
    if __target_os() == 2 {
        mut m = m * 1024
    }
    if k < 0 {
        mut m = k
    }
    mut r = m
}

// Waiting for descriptors.  io_wait(fd, events) waits until the
// descriptor fd is ready for the events of poll(2) (1 data to read, 4
// room to write) and gives the events that came (also 8 an error, 16 the
// other end hung up, 32 not an open descriptor), or a negative error
// number.  A pollfd is 8 bytes: the descriptor (4 bytes), the events (2)
// and the events that came (2); as one word, fd | events << 32, and the
// events that came are the word >> 48.
//
// In a coroutine io_wait is machine code (dfvm_as.al) that calls
// rt_io_ready and yields 0 while that gives 0: the frame says why it
// waits, CO_WAIT is 3 and CO_WAIT_FOR the word of the pollfd.  A scheduler
// keeps such a coroutine in its list of descriptor waits and resumes it
// when poll finds the descriptor ready (see "The scheduler"); a coroutine
// resumed by hand looks again.  In a function io_wait is rt_io_wait, and the thread
// waits in poll.
//
// io_wait_until(fd, events, t) waits the same way until the time t (of
// clock_ns) at most: it gives the events, a negative error number, or 0
// when t came first.  In a coroutine it is machine code that calls
// rt_io_ready_until and yields 0 while that gives 0, and turns the 65536
// it gives when t has come into 0.  The frame says why it waits: CO_WAIT
// is 5 plus 256 times t in milliseconds (rounded up), CO_WAIT_FOR the word
// of the pollfd.  A scheduler resumes it when the descriptor is ready or when
// that time has come.  In a function it is rt_io_wait_until, and the
// thread waits in poll until t at most.

// Look at the descriptor fd without waiting: the events that came, a
// negative error number, or 0 when none came, and then the coroutine that
// runs (if one does) is marked as waiting for them.
fn rt_io_ready(fd: i64, ev: i64) (r: i64)
{
    let p: i64 = 0
    let k: i64 = 0
    let c: i64 = 0
    let w: i64 = 0
    mut w = (fd & 4294967295) | ((ev & 65535) << 32)
    mut p = __alloca(16)
    __mem_store(p, w)
    mut k = __poll(p, 1, 0)
    // EINTR: nothing came
    if k == 0 - 4 {
        mut k = 0
    }
    if k > 0 {
        mut k = (__mem_load(p) >> 48) & 65535
    }
    if k == 0 {
        mut c = __coro_self()
        if c != 0 {
            __mem_store(c + CO_WAIT, 3)
            __mem_store(c + CO_WAIT_FOR, w)
        }
    }
    // poll leaves a negative descriptor alone: EBADF
    if fd < 0 {
        mut k = 0 - 9
    }
    mut r = k
}

// rt_io_ready with a time: as rt_io_ready, but 65536 when nothing came and
// the time t (of clock_ns) has come, and the wait it notes says t.
fn rt_io_ready_until(fd: i64, ev: i64, t: i64) (r: i64)
{
    let p: i64 = 0
    let k: i64 = 0
    let c: i64 = 0
    let w: i64 = 0
    mut w = (fd & 4294967295) | ((ev & 65535) << 32)
    mut p = __alloca(16)
    __mem_store(p, w)
    mut k = __poll(p, 1, 0)
    if k == 0 - 4 {
        mut k = 0
    }
    if k > 0 {
        mut k = (__mem_load(p) >> 48) & 65535
    }
    if fd < 0 {
        mut k = 0 - 9
    }
    if k == 0 {
        if __clock_ns() >= t {
            mut k = 65536
        } else {
            mut c = __coro_self()
            if c != 0 {
                // the time in milliseconds, rounded up, so that a
                // coroutine resumed at it finds t has come
                __mem_store(c + CO_WAIT, 5 + ((t + 999999) / 1000000) * 256)
                __mem_store(c + CO_WAIT_FOR, w)
            }
        }
    }
    mut r = k
}

// Wait in poll until the descriptor fd is ready for the events ev; the
// events that came, or a negative error number.
fn rt_io_wait(fd: i64, ev: i64) (r: i64)
{
    let p: i64 = 0
    let k: i64 = 0
    mut p = __alloca(16)
    mut k = 0 - 4
    if fd < 0 {
        mut k = 0 - 9
    }
    while k == 0 - 4 {
        __mem_store(p, (fd & 4294967295) | ((ev & 65535) << 32))
        mut k = __poll(p, 1, 0 - 1)
    }
    if k > 0 {
        mut k = (__mem_load(p) >> 48) & 65535
    }
    mut r = k
}

// Wait in poll until the descriptor fd is ready for the events ev or the
// time t (of clock_ns) has come: the events that came, 0 when t came
// first, or a negative error number.
fn rt_io_wait_until(fd: i64, ev: i64, t: i64) (r: i64)
{
    let p: i64 = 0
    let k: i64 = 0
    let ms: i64 = 0
    let now: i64 = 0
    mut p = __alloca(16)
    mut k = 0 - 4
    if fd < 0 {
        mut k = 0 - 9
    }
    while k == 0 - 4 {
        __mem_store(p, (fd & 4294967295) | ((ev & 65535) << 32))
        mut now = __clock_ns()
        mut ms = 0
        if t > now {
            // rounded up, so that poll does not end before t
            mut ms = (t - now + 999999) / 1000000
            if ms > 2147483647 {
                mut ms = 2147483647
            }
        }
        mut k = __poll(p, 1, ms)
        // poll may end a little early: then wait for the rest
        if k == 0 {
            if __clock_ns() < t {
                mut k = 0 - 4
            }
        }
    }
    if k > 0 {
        mut k = (__mem_load(p) >> 48) & 65535
    }
    mut r = k
}

// Wake the worker of the scheduler q that waits in poll, if one does:
// a byte into the socket pair that it polls too (see "The scheduler").
// The byte is written once until the poller has read it.
fn rt_io_kick(q: i64) (r: i64)
{
    let res: i64 = 0
    if __atomic_load(q + SC_IO_WAITING) != 0 {
        if __atomic_swap(q + SC_IO_KICKED, 1) == 0 {
            mut res = __os_write(__mem_load(q + SC_IO_PAIR_WRITE), q + SC_IO_BYTE, 1)
        }
    }
    mut r = 0
}

// Regions.  A region is memory from the kernel that is handed out piece
// by piece and given back all at once: no piece is freed by itself.  Its
// first 24 bytes describe it:
//
//   +0   the address of the first piece
//   +8   the address of the next piece to hand out
//   +16  the end of the memory
//
// The layout and the results are those of the C runtime of the bootstrap
// compiler (bootstrap/runtime.c at the tag c-bootstrap).  alloc gives 0 or an error number when
// the kernel has no memory; an address is never below 4096.

// A new region with room for size bytes, or 0.
fn rt_region_create(size: i64) (r: i64)
{
    let p: i64 = 0
    let res: i64 = 0
    mut res = 0
    if size >= 0 {
        mut p = __malloc(size + 24)
        if p >= 4096 {
            __mem_store(p, p + 24)
            __mem_store(p + 8, p + 24)
            __mem_store(p + 16, p + 24 + size)
            mut res = p
        }
    }
    mut r = res
}

// size bytes of the region reg, rounded up to a multiple of 8.  0 when
// the region has less than that left.
fn rt_region_alloc(reg: i64, size: i64) (r: i64)
{
    let cur: i64 = 0
    let n: i64 = 0
    let res: i64 = 0
    mut res = 0
    if reg != 0 {
        if size >= 0 {
            mut n = (size + 7) & (0 - 8)
            mut cur = __mem_load(reg + 8)
            if cur + n <= __mem_load(reg + 16) {
                __mem_store(reg + 8, cur + n)
                mut res = cur
            }
        }
    }
    mut r = res
}

// Hand out the memory of the region reg from its start again.
fn rt_region_reset(reg: i64) (r: i64)
{
    if reg != 0 {
        __mem_store(reg + 8, __mem_load(reg))
    }
    mut r = 0
}

// Give the memory of the region reg back to the kernel.
fn rt_region_destroy(reg: i64) (r: i64)
{
    if reg != 0 {
        mut r = __release(reg, __mem_load(reg + 16) - reg)
    }
    mut r = 0
}

// Slabs.  A slab is a pool of count objects of one size, which are taken
// and put back one by one.  Its first 32 bytes describe it:
//
//   +0   the bytes of one object: size rounded up to a multiple of align
//        (a power of two), and at least 8
//   +8   the number of objects
//   +16  the number of the first free object, -1 when none is free
//   +24  the address of object 0
//
// A free object holds the number of the next free one in its first 8
// bytes, -1 in the last.

// A new slab of count objects, or 0.
fn rt_slab_create(size: i64, count: i64, align: i64) (r: i64)
{
    let slot: i64 = 0
    let p: i64 = 0
    let i: i64 = 0
    let res: i64 = 0
    mut res = 0
    mut slot = (size + align - 1) & (0 - align)
    if slot < 8 {
        mut slot = 8
    }
    if count >= 0 {
        mut p = __malloc(slot * count + 32)
        if p >= 4096 {
            __mem_store(p, slot)
            __mem_store(p + 8, count)
            __mem_store(p + 16, 0 - 1)
            __mem_store(p + 24, p + 32)
            if count > 0 {
                __mem_store(p + 16, 0)
            }
            mut i = 0
            while i < count {
                if i < count - 1 {
                    __mem_store(p + 32 + i * slot, i + 1)
                } else {
                    __mem_store(p + 32 + i * slot, 0 - 1)
                }
                mut i = i + 1
            }
            mut res = p
        }
    }
    mut r = res
}

// A free object of the slab pool, or 0 when all are taken.
fn rt_slab_alloc(pool: i64) (r: i64)
{
    let idx: i64 = 0
    let obj: i64 = 0
    let res: i64 = 0
    mut res = 0
    if pool != 0 {
        mut idx = __mem_load(pool + 16)
        if idx >= 0 {
            mut obj = __mem_load(pool + 24) + idx * __mem_load(pool)
            __mem_store(pool + 16, __mem_load(obj))
            mut res = obj
        }
    }
    mut r = res
}

// Put the object obj back into the slab pool it came from.
fn rt_slab_free(pool: i64, obj: i64) (r: i64)
{
    if pool != 0 {
        if obj != 0 {
            __mem_store(obj, __mem_load(pool + 16))
            __mem_store(pool + 16, (obj - __mem_load(pool + 24)) / __mem_load(pool))
        }
    }
    mut r = 0
}

// Give the memory of the slab pool back to the kernel.
fn rt_slab_destroy(pool: i64) (r: i64)
{
    if pool != 0 {
        mut r = __release(pool, __mem_load(pool) * __mem_load(pool + 8) + 32)
    }
    mut r = 0
}

// Coroutines.  A coroutine is stackless: a function written with .coro
// in DFVM assembly (coro in alang) keeps what lives across a yield in its
// frame, memory from the kernel that coro_create gets.  The first word
// of the frame, +0, is where the coroutine continues, 0 before its first
// resume (see "Coroutines" in dfvm_as.al); then:
const CO_CODE = 8           // the code address of the coroutine
const CO_DONE = 16          // 1 when the coroutine has finished
const CO_VALUE = 24         // the value of its last yield, or its result
const CO_WAIT = 32          // why it waits: 0 it can run, 1 a full channel,
                            //   2 an empty one, 3 a descriptor, 4 a
                            //   channel with values that somebody else is
                            //   to take, 5 + 256 t a descriptor until the
                            //   time t (in milliseconds of clock_ns; see
                            //   io_wait_until), 6 a select (and in a
                            //   coroutine that has finished: a checked
                            //   failure ended it, rt_sched_guard)
const CO_WAIT_FOR = 40      // the channel it waits for, the pollfd word of
                            //   the descriptor, or the record of the
                            //   select
const CO_SCHED = 48         // its scheduler, 0 without one
const CO_LINK = 56          // with a scheduler: the next coroutine of the
                            //   queue or the waiting list it is in, and
                            //   the record of its worker while it runs
const CO_PORT = 64          // the port of its last __yield_to
const CO_SLOTS = 72         // its slots, the parameters first, and its
                            //   operand stack
//
// The 8 bytes before the code of a coroutine hold the size of its frame
// (low half) and "CORO" (high half).  Two builtins that exist in machine
// code only do what alang cannot say: __coro_switch(c) runs the
// coroutine c until its next yield or its end (a call of its code with
// the frame in a register); __coro_self() is the coroutine that is
// running, 0 outside of every coroutine.

// A new coroutine.  The builtin coro_create is machine code that calls
// this function with: top, the address of the last argument on the stack
// of the caller (the function lies above the n arguments); n; slot, the
// bytes one value takes on the stack.  0 when the function is not a
// coroutine or has fewer parameters than n.
fn rt_coro_create(top: i64, n: i64, slot: i64) (r: i64)
{
    let f: i64 = 0
    let word: i64 = 0
    let size: i64 = 0
    let c: i64 = 0
    let i: i64 = 0
    mut c = 0
    mut f = __mem_load(top + n * slot)
    mut word = __mem_load(f - 8)
    // 1129271887 is "CORO"
    if (word >> 32) == 1129271887 {
        mut size = word & 4294967295
        if 72 + n * 8 + 136 <= size {
            mut c = __malloc(size)
            __mem_store(c + CO_CODE, f)
            mut i = 0
            while i < n {
                __mem_store(c + CO_SLOTS + i * 8, __mem_load(top + (n - 1 - i) * slot))
                mut i = i + 1
            }
        }
    }
    mut r = c
}

// Let the coroutine c run until its next yield.  The value it yields, or
// its result when it finishes; 0 for a coroutine that finished earlier.
fn rt_coro_resume(c: i64) (r: i64)
{
    mut r = 0
    if c != 0 {
        if __mem_load(c + CO_DONE) == 0 {
            __coro_switch(c)
            mut r = __mem_load(c + CO_VALUE)
        }
    }
}

// 1 when the coroutine c has finished.
fn rt_coro_done(c: i64) (r: i64)
{
    mut r = 1
    if c != 0 {
        mut r = __mem_load(c + CO_DONE)
    }
}

// The port of the last __yield_to of the coroutine c.
fn rt_coro_port(c: i64) (r: i64)
{
    mut r = 0
    if c != 0 {
        mut r = __mem_load(c + CO_PORT)
    }
}

// === The scheduler ===
//
// A scheduler resumes its coroutines until all have finished.  By
// default it does so on the calling thread, one coroutine after the
// other in the order they were spawned, as many rounds as needed; a
// coroutine that waits for a channel is resumed and looks again.  With
// __sched_set_workers(q, w) (0: one worker per processor) __sched_run
// runs the coroutines on up to w threads at once ("workers"): the
// calling thread and threads of __thread_spawn.  Then a coroutine that
// waits for a channel is put on the waiting list of the channel and
// resumed only after a value, room or the close came in.  A coroutine
// that waits for a descriptor (io_wait) goes on the list of descriptor
// waits of the scheduler, which polls them all at once; the first such
// wait of a run on the calling thread turns the run into one of one
// worker, so that the thread can wait in poll.
//
// The memory of a scheduler is 40960 bytes from the kernel, 0 at the
// start.  Its first word, +0, is the number of coroutines spawned that
// have not finished; then:
const SC_MAX_WORKERS = 8    // how many workers __sched_run may use (1
                            //   unless set; 0 one per processor)
const SC_LOCK = 16          // the lock of the shared queue
const SC_QUEUE = 24         // the shared queue (first, last, count; see
                            //   rt_chan_put): the coroutines spawned,
                            //   those that a descriptor lets go on, and
                            //   those that a channel lets go on when no
                            //   worker of this scheduler did it
const SC_QUEUE_COUNT = 40   // its count, SC_QUEUE + QU_COUNT
const SC_SLEEPERS = 48      // the number of workers that sleep, or are
                            //   about to
const SC_CHANGE = 56        // a word that changes when there is new work
                            //   for sleeping workers (they sleep on its
                            //   low 4 bytes)
const SC_OVER = 64          // 1 when the run is over
const SC_IN_RUN = 72        // the number of workers still in the run
const SC_RUN_WORKERS = 80   // the number of workers the run may have
const SC_END_STUCK = 88     // set by a program: 1 when the run is to end
                            //   when every coroutine waits for a channel
                            //   and no worker can let one go on (a program
                            //   whose other threads send to these channels
                            //   leaves it 0)
const SC_STUCK = 96         // 1 when the run ended that way; __sched_run
                            //   then gives the number of coroutines that
                            //   have not finished
const SC_BUSY = 104         // the number of workers that run coroutines
const SC_STARTED = 112      // the number of workers that have started
const SC_START_LOCK = 120   // a lock for starting the next one
const SC_STARTS = 1024      // for every worker 16 bytes: the scheduler and
                            //   its number (what its thread is started
                            //   with)
const SC_IO_LOCK = 2176     // the lock of the descriptor waits
const SC_IO_FIRST = 2184    // the first of them (a list through CO_LINK
                            //   of the frames)
const SC_IO_COUNT = 2192    // how many there are
const SC_IO_POLLING = 2200  // 1 while a worker polls them (one worker at
                            //   a time)
const SC_IO_WAITING = 2208  // not 0 while that worker may wait in poll: 1
                            //   without a limit, 2 for a millisecond
const SC_IO_KICKED = 2216   // 1 after a byte was written to wake it and
                            //   not yet read
const SC_IO_PAIR = 2224     // the two ends of a socket pair: the one poll
const SC_IO_PAIR_WRITE = 2232   // watches, and the one a byte is written
                            //   to (rt_io_kick)
const SC_IO_FDS = 2240      // the pollfds of a poll
const SC_IO_CAP = 2248      // how many fit
const SC_IO_COROS = 2256    // the coroutine of each
const SC_IO_TIME = 2264     // the time (clock_ns) of the last poll
const SC_IO_PAIR_STATE = 2272   // 0 before the pair is made, 1 made, 2
                            //   when it could not be made
const SC_IO_BYTE = 2280     // the byte to write
const SC_ENDED = 2288       // a channel, or 0: it gets the address of
                            //   every coroutine that has finished (a
                            //   program stores it there; when the channel
                            //   is full, the address is dropped)
const SC_GUARD = 2296       // set by a program: 1 when a checked failure
                            //   in a coroutine ends that coroutine instead
                            //   of the program (rt_sched_guard)
const SC_WORKERS = 4096     // a record for every worker (up to 64), 128
                            //   bytes each, so that two workers never
                            //   write the same line of a cache
const SC_PIECES = 12288     // for every worker 448 bytes: the pieces of
                            //   the heap that it holds (see "The heap")
// The record of a worker begins with the lock of its queue, +0; then:
const WK_QUEUE = 8          // its queue: first, last, count
const WK_FIRST = 8
const WK_LAST = 16
const WK_COUNT = 24
const WK_STEPS = 32         // a count of what the worker does (every
                            //   coroutine it takes and every channel
                            //   builtin of the coroutines it runs)
const WK_PIECES = 40        // the address of its lists of pieces of the
                            //   heap
const WK_GUARD = 48         // while it runs a coroutine under a guard
                            //   (SC_GUARD): where a checked failure comes
                            //   back to (rt_sched_guard)
// A coroutine of the scheduler holds the address of the scheduler at
// CO_SCHED of its frame.  The word CO_LINK is the next coroutine of the
// queue or the waiting list it is in, and the record of its worker while
// it runs.
//
// A worker takes the first coroutine of its own queue; when that is
// empty, the first of the shared queue; when that is empty too, it looks
// at the other workers.  After the coroutine has stopped, the worker
// looks at it: finished, it is counted off, and the last one ends the
// run; stopped because a channel is full or empty (CO_WAIT and
// CO_WAIT_FOR of its frame), it goes on the waiting list of the channel,
// unless the channel changed in the meantime (rt_sched_park); stopped
// because of a descriptor, it goes on the list of descriptor waits;
// otherwise it goes to the end of the worker's own queue.
//
// Who runs what.  A coroutine that a channel lets go on is queued on the
// worker whose coroutine sent, received or closed (rt_chan_ready): a
// chain of coroutines that hand each other values stays on one worker,
// and no thread is woken for a value.  A worker without work takes
// coroutines from another worker only when that one is behind: it has
// coroutines in its queue, and the count of its record has not changed
// for about two microseconds, so it is in a long computation (or its
// thread does not run).  Then the other worker takes half of the queue
// (rt_sched_take).  A worker that goes through its queue is left alone,
// however long the queue is.
//
// A worker that has found nothing 2000 times stops looking.  One worker
// at a time waits in poll: for the descriptor waits, for a byte that
// tells it of new work in the shared queue (rt_io_kick), and, while
// other workers run coroutines, for a millisecond at most, after which
// it looks at their queues again.  The other workers without work sleep
// on the word SC_CHANGE.  When the last worker that looks finds work, it wakes
// a sleeper, or starts the next thread when none sleeps and the run may
// have more workers: the run begins with the calling thread alone, and
// has as many threads as had work at the same time.
//
// The descriptor waits are polled at once by one worker: without waiting
// at least every millisecond while there is work, and waiting when the
// worker has nothing to run.  Every coroutine poll finds ready goes to
// the shared queue.

// A new scheduler.
fn rt_sched_create() (r: i64)
{
    let q: i64 = 0
    mut q = __os_alloc(40960)
    __mem_store(q + SC_MAX_WORKERS, 1)
    mut r = q
}

// Run the coroutine c, which the worker with the record rec runs, until
// its next yield or its end, and come back here when a checked failure
// happens in it (an index, a division, make, a contract, graph_fail of
// lib/graph.al): it has ended then, with CO_WAIT of its frame 6, CO_VALUE
// the address of the text of the failure (4096 bytes of the kernel, which
// __os_release gives back) and CO_WAIT_FOR its length plus 2^32 times the
// status that the program would have stopped with.  The place to come
// back to (208 bytes: the registers of catch_set, the text, its length,
// the status, and the place of the guard around it) is at WK_GUARD of the
// record of the worker while the coroutine runs: rt_bounds_fail finds it
// there.
fn rt_sched_guard(c: i64, rec: i64) (r: i64)
{
    let g: i64 = 0
    mut g = __alloca(208)
    __mem_store(g + 200, __mem_load(rec + WK_GUARD))
    mut r = 0
    if __catch_set(g) == 0 {
        __mem_store(rec + WK_GUARD, g)
        __coro_switch(c)
        __mem_store(rec + WK_GUARD, __mem_load(g + 200))
    } else {
        __mem_store(rec + WK_GUARD, __mem_load(g + 200))
        __mem_store(c + CO_DONE, 1)
        __mem_store(c + CO_WAIT, 6)
        __mem_store(c + CO_VALUE, __mem_load(g + 176))
        __mem_store(c + CO_WAIT_FOR, __mem_load(g + 184) + (__mem_load(g + 192) << 32))
    }
}

// How many workers the scheduler q uses: 1 to 64, or 0 for one per
// processor (__par_workers()).
fn rt_sched_set_workers(q: i64, n: i64) (r: i64)
{
    let w: i64 = 0
    mut w = n
    if w > 64 {
        mut w = 64
    }
    if w < 0 {
        mut w = 0
    }
    __mem_store(q + SC_MAX_WORKERS, w)
    mut r = 0
}

// Take the lock at address a.
fn rt_sched_lock(a: i64) (r: i64)
{
    mut r = rt_chan_spin(a)
}

// There is a coroutine in the shared queue of the scheduler q: wake the
// worker that waits in poll, or else one that sleeps.  A worker that
// looks for work finds it by itself.
fn rt_sched_kick(q: i64) (r: i64)
{
    let res: i64 = 0
    if __atomic_load(q + SC_IO_WAITING) != 0 {
        mut res = rt_io_kick(q)
    } else if __atomic_load(q + SC_SLEEPERS) != 0 {
        mut res = __atomic_add(q + SC_CHANGE, 1)
        mut res = __thread_wake(q + SC_CHANGE, 1)
    }
    mut r = 0
}

// Add the coroutine c to the scheduler q (also while q runs).
fn rt_sched_spawn(q: i64, c: i64) (r: i64)
{
    let res: i64 = 0
    if c != 0 {
        __mem_store(c + CO_SCHED, q)
        mut res = __atomic_add(q, 1)
        mut res = rt_sched_lock(q + SC_LOCK)
        mut res = rt_chan_put(q + SC_QUEUE, c)
        __atomic_store(q + SC_LOCK, 0)
        mut res = rt_sched_kick(q)
    }
    mut r = 0
}

// Put the coroutine c at the end of the queue l whose lock is at l - 8.
fn rt_sched_push(l: i64, c: i64) (r: i64)
{
    let res: i64 = 0
    if __atomic_swap(l - 8, 1) != 0 {
        mut res = rt_sched_lock(l - 8)
    }
    mut res = rt_chan_put(l, c)
    __atomic_store(l - 8, 0)
    mut r = __mem_load(l + QU_COUNT)
}

// The first coroutine of the queue l whose lock is at l - 8, or 0.
fn rt_sched_pop(l: i64) (r: i64)
{
    let c: i64 = 0
    let res: i64 = 0
    mut c = 0
    if __atomic_load(l + QU_COUNT) > 0 {
        if __atomic_swap(l - 8, 1) != 0 {
            mut res = rt_sched_lock(l - 8)
        }
        mut c = rt_chan_first(l)
        __atomic_store(l - 8, 0)
    }
    mut r = c
}

// Worker k of q looks at the other workers once.  seen holds what it saw
// of each before, 16 bytes a worker: the count of its record, and for how
// many looks in a row that count has been the same while coroutines
// waited in its queue.  After looks such looks (about two microseconds)
// the other worker is behind: it is in a long computation, or its thread
// does not run.  Then worker k takes the first half of its queue: it
// runs the first of them (the result; 0 when it took nothing) and puts
// the rest into its own queue.
fn rt_sched_take(q: i64, k: i64, seen: i64, looks: i64) (r: i64)
{
    let n: i64 = 0
    let j: i64 = 0
    let v: i64 = 0
    let e: i64 = 0
    let o: i64 = 0
    let m: i64 = 0
    let half: i64 = 0
    let c: i64 = 0
    let t: i64 = 0
    let i: i64 = 0
    let nx: i64 = 0
    let res: i64 = 0
    let own: i64 = 0
    mut n = __atomic_load(q + SC_STARTED)
    mut own = q + SC_WORKERS + k * 128 + WK_QUEUE
    mut c = 0
    mut j = 0
    while j < n {
        if (c == 0) & (j != k) {
            mut v = q + SC_WORKERS + j * 128
            mut e = seen + j * 16
            if __atomic_load(v + WK_COUNT) > 0 {
                mut o = __mem_load(v + WK_STEPS)
                if o != __mem_load(e) {
                    __mem_store(e, o)
                    __mem_store(e + 8, 0)
                } else {
                    __mem_store(e + 8, __mem_load(e + 8) + 1)
                }
                if __mem_load(e + 8) >= looks {
                    __mem_store(e + 8, 0)
                    mut res = rt_sched_lock(v)
                    mut m = __mem_load(v + WK_COUNT)
                    if m > 0 {
                        // the first half (rounded up) of the queue, as a chain
                        mut half = (m + 1) / 2
                        mut c = __mem_load(v + WK_FIRST)
                        mut t = c
                        mut i = 1
                        while i < half {
                            mut t = __mem_load(t + CO_LINK)
                            mut i = i + 1
                        }
                        __mem_store(v + WK_FIRST, __mem_load(t + CO_LINK))
                        if __mem_load(v + WK_FIRST) == 0 {
                            __mem_store(v + WK_LAST, 0)
                        }
                        __atomic_store(v + WK_COUNT, m - half)
                        __mem_store(t + CO_LINK, 0)
                    }
                    __atomic_store(v, 0)
                }
            } else {
                __mem_store(e + 8, 0)
            }
        }
        mut j = j + 1
    }
    if c != 0 {
        mut t = __mem_load(c + CO_LINK)
        while t != 0 {
            mut nx = __mem_load(t + CO_LINK)
            mut res = rt_sched_push(own, t)
            mut t = nx
        }
    }
    mut r = c
}

// 1 when there is no coroutine in the shared queue of q and the run is
// not over: a worker without work may sleep.  The queue of another worker
// is no reason to stay awake (see rt_sched_take).
fn rt_sched_idle(q: i64) (r: i64)
{
    let idle: i64 = 0
    mut idle = 1
    if __atomic_load(q + SC_OVER) != 0 {
        mut idle = 0
    }
    if __atomic_load(q + SC_QUEUE_COUNT) != 0 {
        mut idle = 0
    }
    mut r = idle
}

// 1 when no queue of q holds a coroutine.
fn rt_sched_empty(q: i64) (r: i64)
{
    let k: i64 = 0
    let n: i64 = 0
    let empty: i64 = 0
    mut empty = 1
    if __atomic_load(q + SC_QUEUE_COUNT) != 0 {
        mut empty = 0
    }
    mut n = __atomic_load(q + SC_STARTED)
    mut k = 0
    while k < n {
        if __atomic_load(q + SC_WORKERS + k * 128 + WK_COUNT) != 0 {
            mut empty = 0
        }
        mut k = k + 1
    }
    mut r = empty
}

// Start the next worker of the run of q on a thread of its own, when
// the run may have one more.  1 when a thread was started.
fn rt_sched_more(q: i64) (r: i64)
{
    let s: i64 = 0
    let j: i64 = 0
    let res: i64 = 0
    mut r = 0
    if __atomic_load(q + SC_STARTED) < __mem_load(q + SC_RUN_WORKERS) {
        mut res = rt_sched_lock(q + SC_START_LOCK)
        mut s = __mem_load(q + SC_STARTED)
        if (s < __mem_load(q + SC_RUN_WORKERS)) & (__atomic_load(q + SC_OVER) == 0) {
            mut j = q + SC_STARTS + s * 16
            __mem_store(j, q)
            __mem_store(j + 8, s)
            mut res = __atomic_add(q + SC_IN_RUN, 1)
            __atomic_store(q + SC_STARTED, s + 1)
            mut res = rt_thread_spawn(rt_sched_worker, j)
            if res < 0 {
                // no thread: the run has the workers that it has
                mut res = __atomic_add(q + SC_IN_RUN, 0 - 1)
                __atomic_store(q + SC_STARTED, s)
                __mem_store(q + SC_RUN_WORKERS, s)
            } else {
                mut r = 1
            }
        }
        __atomic_store(q + SC_START_LOCK, 0)
    }
}

// The coroutine co of a worker stopped because the channel c is full
// (CO_WAIT of its frame is 1) or empty (2), or because it has values that
// somebody else is to take (4).  Put it on the waiting list of
// the channel, under the lock of the channel, unless the channel has
// room, a value or is closed by now: then the result is 1 and the
// coroutine can go on at once.  A channel builtin that changes the
// channel later takes the list under the same lock (rt_chan_send,
// rt_chan_recv, rt_chan_close), so no change is missed.
fn rt_sched_park(c: i64, co: i64) (r: i64)
{
    let kind: i64 = 0
    let ready: i64 = 0
    let res: i64 = 0
    mut kind = __mem_load(co + CO_WAIT)
    mut ready = 0
    mut res = rt_chan_lock(c)
    if __mem_load(c + CH_CLOSED) != 0 {
        mut ready = 1
    }
    if kind == 2 {
        if __mem_load(c + CH_COUNT) > 0 {
            mut ready = 1
        }
    } else {
        if __mem_load(c + CH_COUNT) < __mem_load(c) {
            if kind == 1 {
                mut ready = 1
            }
        }
        if __mem_load(c + CH_COUNT) == 0 {
            mut ready = 1
        }
    }
    if ready == 0 {
        if kind == 2 {
            __mem_store(co + CO_LINK, __mem_load(c + CH_RECV_WAIT))
            __mem_store(c + CH_RECV_WAIT, co)
        } else {
            __mem_store(co + CO_LINK, __mem_load(c + CH_SEND_WAIT))
            __mem_store(c + CH_SEND_WAIT, co)
        }
    }
    mut res = rt_chan_unlock(c)
    mut r = ready
}

// The coroutine c of the scheduler q waits for a descriptor: put it on
// the list of descriptor waits, and wake the worker that waits in poll
// without it.
fn rt_sched_io_park(q: i64, c: i64) (r: i64)
{
    let res: i64 = 0
    mut res = rt_sched_lock(q + SC_IO_LOCK)
    __mem_store(c + CO_LINK, __mem_load(q + SC_IO_FIRST))
    __mem_store(q + SC_IO_FIRST, c)
    __atomic_store(q + SC_IO_COUNT, __mem_load(q + SC_IO_COUNT) + 1)
    __atomic_store(q + SC_IO_LOCK, 0)
    mut r = rt_io_kick(q)
}

// The coroutine c of the scheduler q waits in a select (kind 6, its
// record at CO_WAIT_FOR; see "select"): its proxies into the waiting lists of the
// channels, and with a time it waits for that as for a descriptor.  1
// when it can go on at once.
fn rt_sched_select(q: i64, c: i64) (r: i64)
{
    let s: i64 = 0
    let go: i64 = 0
    let res: i64 = 0
    mut s = __mem_load(c + CO_WAIT_FOR)
    __mem_store(s + SEL_CORO, c)
    mut res = __atomic_add(s + SEL_USERS, 1)
    __atomic_store(s + SEL_STATE, 2)
    mut go = rt_select_park(s)
    if (go == 0) & ((__mem_load(s + SEL_FLAGS) & 2) != 0) {
        // the time in milliseconds, rounded up, and no descriptor
        __mem_store(c + CO_WAIT, 5 + ((__mem_load(s + SEL_TIME) + 999999) / 1000000) * 256)
        __mem_store(c + CO_WAIT_FOR, 4294967295)
        __mem_store(s + SEL_FLAGS, __mem_load(s + SEL_FLAGS) | 4)
        mut res = rt_sched_io_park(q, c)
    }
    mut r = rt_select_parked(s, go, c, q)
}

// The socket pair that wakes a worker waiting in poll: 1 when it is
// there, 2 when it could not be made.  Made when it is first needed, both
// ends without blocking (AF_UNIX 1, SOCK_STREAM 1 on every system).
fn rt_sched_io_pair(q: i64) (r: i64)
{
    let p: i64 = 0
    let res: i64 = 0
    if __mem_load(q + SC_IO_PAIR_STATE) == 0 {
        mut p = __alloca(16)
        __mem_store(p, 0)
        mut res = __socket_pair(1, 1, 0, p)
        if res == 0 {
            __mem_store(q + SC_IO_PAIR, __mem_load(p) & 4294967295)
            __mem_store(q + SC_IO_PAIR_WRITE, (__mem_load(p) >> 32) & 4294967295)
            mut res = __fcntl_set_nonblock(__mem_load(q + SC_IO_PAIR))
            mut res = __fcntl_set_nonblock(__mem_load(q + SC_IO_PAIR_WRITE))
            __mem_store(q + SC_IO_PAIR_STATE, 1)
        } else {
            __mem_store(q + SC_IO_PAIR_STATE, 2)
        }
    }
    mut r = __mem_load(q + SC_IO_PAIR_STATE)
}

// Poll the descriptor waits of q, waiting up to ms milliseconds (-1 no
// limit) when ms is not 0, and put the coroutines whose descriptors are
// ready, or whose time has come (io_wait_until), into the shared queue.
// How many; -1 when another worker polls.
fn rt_sched_io_poll(q: i64, ms: i64) (r: i64)
{
    let n: i64 = 0
    let m: i64 = 0
    let cap: i64 = 0
    let fds: i64 = 0
    let cos: i64 = 0
    let c: i64 = 0
    let i: i64 = 0
    let k: i64 = 0
    let t: i64 = 0
    let res: i64 = 0
    let got: i64 = 0
    let prev: i64 = 0
    let nx: i64 = 0
    let pair: i64 = 0
    let buf: i64 = 0
    let soon: i64 = 0
    let now: i64 = 0
    let kind: i64 = 0
    let due: i64 = 0
    mut got = 0 - 1
    if __atomic_cas(q + SC_IO_POLLING, 0, 1) == 0 {
        mut got = 0
        mut t = ms
        mut pair = 0
        if t != 0 {
            mut pair = rt_sched_io_pair(q)
            if pair != 1 {
                // no way to be woken: look again after 10 ms at most
                if t < 0 {
                    mut t = 10
                }
                if t > 10 {
                    mut t = 10
                }
            }
        }
        // the list, into the arrays, and the socket pair behind it
        mut res = rt_sched_lock(q + SC_IO_LOCK)
        mut n = __mem_load(q + SC_IO_COUNT)
        if n + 1 > __mem_load(q + SC_IO_CAP) {
            mut cap = (n + 1) * 2
            if cap < 64 {
                mut cap = 64
            }
            if __mem_load(q + SC_IO_CAP) > 0 {
                mut res = __release(__mem_load(q + SC_IO_FDS), __mem_load(q + SC_IO_CAP) * 8)
                mut res = __release(__mem_load(q + SC_IO_COROS), __mem_load(q + SC_IO_CAP) * 8)
            }
            __mem_store(q + SC_IO_FDS, __malloc(cap * 8))
            __mem_store(q + SC_IO_COROS, __malloc(cap * 8))
            __mem_store(q + SC_IO_CAP, cap)
        }
        mut fds = __mem_load(q + SC_IO_FDS)
        mut cos = __mem_load(q + SC_IO_COROS)
        mut c = __mem_load(q + SC_IO_FIRST)
        mut i = 0
        mut soon = 0 - 1
        while c != 0 {
            __mem_store(fds + i * 8, __mem_load(c + CO_WAIT_FOR) & 281474976710655)
            __mem_store(cos + i * 8, c)
            // the earliest time of the waits that have one
            mut kind = __mem_load(c + CO_WAIT)
            if (kind & 255) == 5 {
                if (soon < 0) | ((kind >> 8) < soon) {
                    mut soon = kind >> 8
                }
            }
            mut i = i + 1
            mut c = __mem_load(c + CO_LINK)
        }
        __atomic_store(q + SC_IO_LOCK, 0)
        // wait no longer than until that time
        if soon >= 0 {
            mut now = __clock_ns() / 1000000
            if soon <= now {
                mut t = 0
            } else if (t < 0) | (t > soon - now) {
                mut t = soon - now
            }
        }
        mut m = n
        if pair == 1 {
            __mem_store(fds + n * 8, __mem_load(q + SC_IO_PAIR) | (1 << 32))
            mut m = n + 1
            // wait only while the shared queue is empty and there is no
            // new wait: a worker that adds either after this writes a byte
            // (a wait until the time of an io_wait_until counts as one
            // without a limit)
            mut res = 2
            if (t < 0) | (t > 1) {
                mut res = 1
            }
            mut res = __atomic_swap(q + SC_IO_WAITING, res)
            if rt_sched_idle(q) == 0 {
                mut t = 0
            }
            if __atomic_load(q + SC_IO_COUNT) != n {
                mut t = 0
            }
            // while workers run coroutines, look at their queues again
            // after a millisecond; a worker that begins to run one after
            // this writes a byte
            if (t < 0) | (t > 1) {
                if __atomic_load(q + SC_BUSY) > 0 {
                    mut t = 1
                }
            }
        }
        mut k = __poll(fds, m, t)
        __atomic_store(q + SC_IO_WAITING, 0)
        // the waits whose time has come, as if their descriptors were ready
        mut due = 0
        if soon >= 0 {
            mut now = __clock_ns() / 1000000
            mut i = 0
            while i < n {
                mut c = __mem_load(cos + i * 8)
                mut kind = __mem_load(c + CO_WAIT)
                if (kind & 255) == 5 {
                    if (kind >> 8) <= now {
                        __mem_store(c + CO_WAIT, 0)
                        mut due = 1
                    }
                }
                mut i = i + 1
            }
        }
        if (k > 0) | (due == 1) {
            if pair == 1 {
                if (__mem_load(fds + n * 8) >> 48) != 0 {
                    // first the byte, then the mark: the other way round a
                    // byte written in between is read here too, its mark
                    // stays, and nobody ever writes one again.  What is
                    // added before the mark is gone is found by the next
                    // look at the queues, as this worker is awake.
                    mut buf = __alloca(64)
                    mut res = 1
                    while res > 0 {
                        mut res = __os_read(__mem_load(q + SC_IO_PAIR), buf, 64)
                    }
                    mut res = __atomic_swap(q + SC_IO_KICKED, 0)
                }
            }
            mut i = 0
            while i < n {
                if k > 0 {
                    if (__mem_load(fds + i * 8) >> 48) != 0 {
                        __mem_store(__mem_load(cos + i * 8) + CO_WAIT, 0)
                    }
                }
                mut i = i + 1
            }
            // the ready ones, from the list into the shared queue
            mut res = rt_sched_lock(q + SC_IO_LOCK)
            mut prev = 0
            mut c = __mem_load(q + SC_IO_FIRST)
            while c != 0 {
                mut nx = __mem_load(c + CO_LINK)
                if __mem_load(c + CO_WAIT) == 0 {
                    if prev == 0 {
                        __mem_store(q + SC_IO_FIRST, nx)
                    } else {
                        __mem_store(prev + CO_LINK, nx)
                    }
                    __atomic_store(q + SC_IO_COUNT, __mem_load(q + SC_IO_COUNT) - 1)
                    mut res = rt_sched_lock(q + SC_LOCK)
                    mut res = rt_chan_put(q + SC_QUEUE, c)
                    __atomic_store(q + SC_LOCK, 0)
                    mut got = got + 1
                } else {
                    mut prev = c
                }
                mut c = nx
            }
            __atomic_store(q + SC_IO_LOCK, 0)
            if got > 0 {
                mut res = rt_sched_kick(q)
            }
        }
        __mem_store(q + SC_IO_TIME, __clock_ns())
        __atomic_store(q + SC_IO_POLLING, 0)
    }
    mut r = got
}

// The coroutine c of the scheduler q has finished: tell the channel that
// wants to know.
fn rt_sched_ended(q: i64, c: i64) (r: i64)
{
    let ch: i64 = 0
    mut ch = __mem_load(q + SC_ENDED)
    mut r = 0
    if ch != 0 {
        mut r = rt_chan_send(ch, c)
    }
}

// The work of worker k of the scheduler q, until the run is over.
fn rt_sched_work(q: i64, k: i64) (r: i64)
{
    let rec: i64 = 0
    let own: i64 = 0
    let c: i64 = 0
    let s: i64 = 0
    let res: i64 = 0
    let go: i64 = 0
    let idle: i64 = 0
    let tick: i64 = 0
    let polled: i64 = 0
    let kind: i64 = 0
    let seen: i64 = 0
    let i: i64 = 0
    let on: i64 = 0
    let t: i64 = 0
    let quiet: i64 = 0
    let looks: i64 = 0
    let among: i64 = 0
    let cal: i64 = 0
    mut looks = 128
    mut among = 0
    mut cal = 0
    mut rec = q + SC_WORKERS + k * 128
    mut own = rec + WK_QUEUE
    __mem_store(rec + WK_PIECES, q + SC_PIECES + k * 448)
    mut seen = __alloca(1024)
    mut i = 0
    while i < 128 {
        __mem_store(seen + i * 8, 0)
        mut i = i + 1
    }
    mut idle = 0
    mut tick = 0
    mut on = 0
    mut quiet = 0
    while __atomic_load(q + SC_OVER) == 0 {
        // now and then the shared queue first, so that coroutines that
        // wait there are not held up by those of the own queue
        mut tick = tick + 1
        mut c = 0
        if (tick & 31) == 0 {
            mut c = rt_sched_pop(q + SC_QUEUE)
        }
        if c == 0 {
            mut c = rt_sched_pop(own)
        }
        if c == 0 {
            mut c = rt_sched_pop(q + SC_QUEUE)
        }
        if c == 0 {
            mut c = rt_sched_take(q, k, seen, looks)
        }
        if c == 0 {
            if on == 1 {
                mut on = 0
                mut res = __atomic_add(q + SC_BUSY, 0 - 1)
            }
            // look again a number of times before sleeping: work often
            // comes within microseconds, and sleeping and waking cost
            // system calls
            mut idle = idle + 1
            // how many looks take two microseconds: measured over 512
            // of them, the fastest run counts, and a run with another
            // number of workers starts anew
            if idle == 64 {
                mut cal = __clock_ns()
            }
            if idle == 576 {
                mut cal = __clock_ns() - cal
                if cal > 0 {
                    mut cal = 1024000 / cal
                    if cal < 16 {
                        mut cal = 16
                    }
                    if cal > 4096 {
                        mut cal = 4096
                    }
                    if (cal > looks) | (__atomic_load(q + SC_STARTED) != among) {
                        mut looks = cal
                        mut among = __atomic_load(q + SC_STARTED)
                    }
                }
            }
            if __atomic_load(q + SC_IO_COUNT) > 0 {
                // what coroutines wait for may be there already.  A
                // worker that is alone waits for it at once: no other one
                // gives it work, and other threads wake it from poll.
                if __mem_load(q + SC_RUN_WORKERS) == 1 {
                    mut idle = 2001
                } else if (idle & 63) == 0 {
                    mut res = rt_sched_io_poll(q, 0)
                }
            }
            if idle > 2000 {
                mut idle = 0
                // How long to wait in poll, when no other worker does:
                // without a limit when no worker runs a coroutine, else a
                // millisecond.
                mut t = 0 - 1
                if __atomic_load(q + SC_BUSY) > 0 {
                    mut t = 1
                    mut quiet = 0
                } else {
                    mut s = 0
                    if __mem_load(q + SC_END_STUCK) != 0 {
                        if __atomic_load(q + SC_IO_COUNT) == 0 {
                            // Nothing runs and nothing waits for a
                            // descriptor.  When all other workers sleep
                            // and all queues are empty, no coroutine can
                            // go on any more; the run ends when that is so
                            // three times, a millisecond apart.
                            mut t = 1
                            if __atomic_load(q + SC_SLEEPERS) + 1 >= __atomic_load(q + SC_STARTED) {
                                mut s = rt_sched_empty(q)
                            }
                        }
                    }
                    if s == 1 {
                        mut quiet = quiet + 1
                    } else {
                        mut quiet = 0
                    }
                }
                if quiet >= 3 {
                    __atomic_store(q + SC_STUCK, 1)
                    __atomic_store(q + SC_OVER, 1)
                    mut res = __atomic_add(q + SC_CHANGE, 1)
                    mut res = __thread_wake(q + SC_CHANGE, 2147483647)
                } else {
                    mut polled = rt_sched_io_poll(q, t)
                    if polled < 0 {
                        // another worker waits in poll.  Sleep: count
                        // itself first, then look once more, so that a
                        // coroutine queued meanwhile is not missed
                        mut quiet = 0
                        mut res = __atomic_add(q + SC_SLEEPERS, 1)
                        mut s = __atomic_load(q + SC_CHANGE) & 4294967295
                        if rt_sched_idle(q) == 1 {
                            mut res = __thread_wait(q + SC_CHANGE, s)
                        }
                        mut res = __atomic_add(q + SC_SLEEPERS, 0 - 1)
                    } else if t > 0 {
                        // after a millisecond: a short look at the
                        // other workers is enough
                        mut idle = 1400
                    }
                }
            }
        } else {
            if on == 0 {
                mut on = 1
                mut res = __atomic_add(q + SC_BUSY, 1)
                // When no other worker looks for work now, let one: a
                // sleeper, or a new thread.  The worker that waits in
                // poll without a limit learns that one runs.
                if __atomic_load(q + SC_IO_WAITING) == 1 {
                    mut res = rt_io_kick(q)
                }
                if __atomic_load(q + SC_BUSY) + __atomic_load(q + SC_SLEEPERS) >= __atomic_load(q + SC_STARTED) {
                    if __atomic_load(q + SC_SLEEPERS) != 0 {
                        mut res = __atomic_add(q + SC_CHANGE, 1)
                        mut res = __thread_wake(q + SC_CHANGE, 1)
                    } else {
                        mut res = rt_sched_more(q)
                    }
                }
            }
            mut idle = 0
            mut quiet = 0
            __mem_store(rec + WK_STEPS, __mem_load(rec + WK_STEPS) + 1)
            if __mem_load(c + CO_DONE) == 0 {
                __mem_store(c + CO_LINK, rec)
                if __mem_load(q + SC_GUARD) != 0 {
                    mut res = rt_sched_guard(c, rec)
                } else {
                    mut res = __coro_switch(c)
                }
            }
            if __mem_load(c + CO_DONE) != 0 {
                mut res = rt_sched_ended(q, c)
                if __atomic_add(q, 0 - 1) == 1 {
                    __atomic_store(q + SC_OVER, 1)
                    mut res = __atomic_add(q + SC_CHANGE, 1)
                    mut res = __thread_wake(q + SC_CHANGE, 2147483647)
                    mut res = rt_io_kick(q)
                }
            } else {
                mut go = 1
                mut kind = __mem_load(c + CO_WAIT)
                if (kind == 3) | ((kind & 255) == 5) {
                    // the poller may take it at once: c is not touched
                    // after this
                    mut res = rt_sched_io_park(q, c)
                    mut go = 0
                }
                if kind == 1 {
                    mut go = rt_sched_park(__mem_load(c + CO_WAIT_FOR), c)
                }
                if kind == 2 {
                    mut go = rt_sched_park(__mem_load(c + CO_WAIT_FOR), c)
                }
                if kind == 4 {
                    mut go = rt_sched_park(__mem_load(c + CO_WAIT_FOR), c)
                }
                if kind == 6 {
                    mut go = rt_sched_select(q, c)
                }
                if go == 1 {
                    mut res = rt_sched_push(own, c)
                }
            }
            // the descriptor waits, at least every millisecond
            if __atomic_load(q + SC_IO_COUNT) > 0 {
                if __clock_ns() - __mem_load(q + SC_IO_TIME) > 1000000 {
                    mut res = rt_sched_io_poll(q, 0)
                }
            }
        }
    }
    if on == 1 {
        mut res = __atomic_add(q + SC_BUSY, 0 - 1)
    }
    mut res = rt_heap_flush(q + SC_PIECES + k * 448)
    // the worker that waits in poll is to see the end too
    mut res = rt_io_kick(q)
    if __atomic_add(q + SC_IN_RUN, 0 - 1) == 1 {
        mut res = __thread_wake(q + SC_IN_RUN, 1)
    }
    mut r = 0
}

// A worker on a thread of its own: j holds the scheduler and the number
// of the worker.
fn rt_sched_worker(j: i64) (r: i64)
{
    mut r = rt_sched_work(__mem_load(j), __mem_load(j + 8))
}

// The run of q with up to w workers: the calling thread is the first,
// and the others start when there is work for them (rt_sched_more).
fn rt_sched_workers(q: i64, w: i64) (r: i64)
{
    let v: i64 = 0
    let res: i64 = 0
    __mem_store(q + SC_RUN_WORKERS, w)
    __atomic_store(q + SC_OVER, 0)
    __atomic_store(q + SC_STUCK, 0)
    __atomic_store(q + SC_BUSY, 0)
    __atomic_store(q + SC_IN_RUN, 1)
    __atomic_store(q + SC_STARTED, 1)
    mut res = rt_sched_work(q, 0)
    mut v = __atomic_load(q + SC_IN_RUN)
    while v != 0 {
        mut res = __thread_wait(q + SC_IN_RUN, v)
        mut v = __atomic_load(q + SC_IN_RUN)
    }
    mut r = 0
}

// Resume the coroutines of the scheduler q until all have finished.  The
// number of coroutines that have not: 0, unless the run ended because
// every coroutine waits (SC_END_STUCK of the scheduler).
fn rt_sched_run(q: i64) (r: i64)
{
    let w: i64 = 0
    let c: i64 = 0
    let res: i64 = 0
    mut w = __mem_load(q + SC_MAX_WORKERS)
    if w <= 0 {
        mut w = rt_par_workers()
    }
    if w > 64 {
        mut w = 64
    }
    if w < 1 {
        mut w = 1
    }
    if (w == 1) & (__mem_load(q + SC_END_STUCK) == 0) {
        // on this thread, in turn, until a coroutine waits for a
        // descriptor: then the rest of the run is one of one worker
        while __atomic_load(q) > 0 {
            mut c = rt_sched_pop(q + SC_QUEUE)
            if c == 0 {
                __atomic_store(q, 0)
            } else {
                if __mem_load(c + CO_DONE) == 0 {
                    mut res = __coro_switch(c)
                }
                if __mem_load(c + CO_DONE) != 0 {
                    mut res = rt_sched_ended(q, c)
                    mut res = __atomic_add(q, 0 - 1)
                } else if (__mem_load(c + CO_WAIT) == 3) | ((__mem_load(c + CO_WAIT) & 255) == 5) {
                    mut res = rt_sched_io_park(q, c)
                    if __atomic_load(q) > 0 {
                        mut res = rt_sched_workers(q, 1)
                    }
                } else if __mem_load(c + CO_WAIT) == 6 {
                    // a select: the rest of the run is one of one worker,
                    // which parks it on its channels (rt_sched_select)
                    mut res = rt_sched_push(q + SC_QUEUE, c)
                    mut res = rt_sched_workers(q, 1)
                } else {
                    mut res = rt_sched_push(q + SC_QUEUE, c)
                }
            }
        }
    } else if __atomic_load(q) > 0 {
        mut res = rt_sched_workers(q, w)
    }
    mut r = __atomic_load(q)
}

// === Threads ===
//
// A thread runs on 8 MiB of stack from the kernel (__os_alloc), with a
// page at the bottom that may not be touched.  The 64 bytes at the top of the stack
// are the block of the thread (dfvm_as.al, "Threads and atomics"):
//   +0   the function the thread runs     +8   its argument
//   +16  the work word: 1 while the thread has a function to run, 0 while
//        it waits for one, 2 while it sleeps on this word with
//        __thread_wait.  An idle thread looks at the word for a while
//        (rt_par_spin times) before it sleeps, so that work that comes
//        soon after the last needs no system call on either side.
//   +24  the next idle thread             +40  the start of the stack
//   +48  the size of the stack
// Threads are never ended.  A thread whose function has returned puts
// itself on the list of idle threads, and __thread_spawn gives it the
// next function.  The list is in the data of the runtime (__rt_data(),
// 1024 bytes that are 0 at the start):
//   +0   a lock of the list (0 free, 1 taken)
//   +8   the first idle thread
//   +16  a lock of the memory of records (rt_alloc_record)
//   +24  the next free byte of that memory  +32  the end of it
//   +40  the number of workers of __par_for (0: not set yet)
//   +48, +264 to +640  the heap (see "The heap")

// Take the lock at address a: wait while another thread holds it (as
// rt_chan_spin, which programs without channels do not have).
fn rt_par_lock(a: i64) (r: i64)
{
    let n: i64 = 0
    let res: i64 = 0
    while __atomic_swap(a, 1) != 0 {
        mut n = 0
        while __atomic_load(a) != 0 {
            mut n = n + 1
            if n > 100 {
                mut res = __thread_yield()
                mut n = 0
            }
        }
    }
    mut r = 0
}

// Give the lock at address a back.
fn rt_par_unlock(a: i64) (r: i64)
{
    __atomic_store(a, 0)
    mut r = 0
}

// How many times an idle thread, or __par_for waiting for its parts,
// looks at its word before it goes to sleep: some tens of microseconds.
fn rt_par_spin() (r: i64)
{
    mut r = 20000
}

// Run f(arg) on a thread: an idle one, or a new one.  The result is 1, or
// negative when no thread could be started.
fn rt_thread_spawn(f: i64, arg: i64) (r: i64)
{
    let d: i64 = 0
    let b: i64 = 0
    let m: i64 = 0
    let size: i64 = 0
    let res: i64 = 0
    mut d = __rt_data()
    mut res = rt_par_lock(d)
    mut b = __mem_load(d + 8)
    if b != 0 {
        __mem_store(d + 8, __mem_load(b + 24))
    }
    mut res = rt_par_unlock(d)
    if b != 0 {
        __mem_store(b, f)
        __mem_store(b + 8, arg)
        if __atomic_swap(b + 16, 1) == 2 {
            mut res = __thread_wake(b + 16, 1)
        }
        mut res = 1
    } else {
        mut size = 8388608
        mut m = __os_alloc(size)
        if m > 0 {
            mut res = __os_mprotect(m, 16384, 0)
            mut b = m + size - 64
            __mem_store(b, f)
            __mem_store(b + 8, arg)
            __mem_store(b + 16, 1)
            __mem_store(b + 40, m)
            __mem_store(b + 48, size)
            mut res = __thread_start(b)
            if res < 0 {
                mut m = __os_release(m, size)
            } else {
                mut res = 1
            }
        } else {
            mut res = m
        }
    }
    mut r = res
}

// Where every thread runs (the machine code of dfvm_as.al calls it with
// the block b of the thread): run the function of the block, then wait as
// an idle thread for the next one.  It never returns.
fn rt_thread_main(b: i64) (r: i64)
{
    let d: i64 = 0
    let f: i64 = 0
    let res: i64 = 0
    let n: i64 = 0
    let spin: i64 = 0
    mut d = __rt_data()
    mut spin = rt_par_spin()
    while d != 0 {
        mut n = 0
        while __atomic_load(b + 16) == 0 {
            mut n = n + 1
            if n > spin {
                // 0 -> 2: the thread sleeps, and the next spawn wakes it
                if __atomic_cas(b + 16, 0, 2) == 0 {
                    while __atomic_load(b + 16) == 2 {
                        mut res = __thread_wait(b + 16, 2)
                    }
                }
                mut n = 0
            }
        }
        mut f = __mem_load(b)
        mut res = __call_fn(f, __mem_load(b + 8))
        __atomic_store(b + 16, 0)
        mut res = rt_par_lock(d)
        __mem_store(b + 24, __mem_load(d + 8))
        __mem_store(d + 8, b)
        mut res = rt_par_unlock(d)
    }
    mut r = 0
}

// === The parallel loop ===
//
// __par_for(n, f, ctx) calls f(start, end, ctx) for parts of 0 .. n that
// do not overlap and together are all of it, each part on a thread of
// its own, and returns when all have returned.  The parts are as many as
// the workers (__par_workers(), at most n), each a run of numbers next to
// each other: part k is k * n / w .. (k + 1) * n / w.  The calling thread
// runs part 0 itself.  A part that no thread could be started for runs on
// the calling thread too.
//
// The parts are described on the stack of __par_for, 48 bytes each:
//   +0 f   +8 ctx   +16 start   +24 end
//   +32 the address of the count of finished parts   +40 how many parts
//       the threads run (the count the caller waits for)
// Behind the parts are the count and a word that is 1 once the caller
// sleeps on the count.  The caller first looks at the count for a while
// (rt_par_spin), so a part wakes it with a system call only when it
// sleeps.

// The number of workers of __par_for: the number of processors, unless
// __par_set_workers set another.
fn rt_par_workers() (r: i64)
{
    let d: i64 = 0
    let w: i64 = 0
    mut d = __rt_data()
    mut w = __atomic_load(d + 40)
    if w <= 0 {
        mut w = __cpu_count()
        if w > 64 {
            mut w = 64
        }
        __atomic_store(d + 40, w)
    }
    mut r = w
}

// Set the number of workers of __par_for (1 to 256); 0 or less goes back
// to the number of processors.
fn rt_par_set_workers(n: i64) (r: i64)
{
    let d: i64 = 0
    let w: i64 = 0
    mut d = __rt_data()
    mut w = n
    if w > 256 {
        mut w = 256
    }
    if w < 0 {
        mut w = 0
    }
    __atomic_store(d + 40, w)
    mut r = 0
}

// One part of __par_for, on a thread: run it, count it, and wake the
// caller after the last one.  Nothing of the part is read after the
// count, because the caller may return at once.
fn rt_par_part(j: i64) (r: i64)
{
    let f: i64 = 0
    let ctx: i64 = 0
    let s: i64 = 0
    let e: i64 = 0
    let cnt: i64 = 0
    let total: i64 = 0
    let res: i64 = 0
    mut f = __mem_load(j)
    mut ctx = __mem_load(j + 8)
    mut s = __mem_load(j + 16)
    mut e = __mem_load(j + 24)
    mut cnt = __mem_load(j + 32)
    mut total = __mem_load(j + 40)
    mut res = __call_fn(f, s, e, ctx)
    if __atomic_add(cnt, 1) == total - 1 {
        if __atomic_load(cnt + 8) == 1 {
            mut res = __thread_wake(cnt, 1)
        }
    }
    mut r = 0
}

fn rt_par_for(n: i64, f: i64, ctx: i64) (r: i64)
{
    let w: i64 = 0
    let jobs: i64 = 0
    let cnt: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    let res: i64 = 0
    let spins: i64 = 0
    let spin: i64 = 0
    mut w = rt_par_workers()
    if w > n {
        mut w = n
    }
    if w <= 1 {
        if n > 0 {
            mut res = __call_fn(f, 0, n, ctx)
        }
    } else {
        mut jobs = __alloca(w * 48 + 16)
        mut cnt = jobs + w * 48
        __atomic_store(cnt, 0)
        __atomic_store(cnt + 8, 0)
        mut k = 1
        while k < w {
            mut j = jobs + k * 48
            __mem_store(j, f)
            __mem_store(j + 8, ctx)
            __mem_store(j + 16, k * n / w)
            __mem_store(j + 24, (k + 1) * n / w)
            __mem_store(j + 32, cnt)
            __mem_store(j + 40, w - 1)
            mut res = rt_thread_spawn(rt_par_part, j)
            if res < 0 {
                mut res = rt_par_part(j)
            }
            mut k = k + 1
        }
        mut res = __call_fn(f, 0, n / w, ctx)
        mut spin = rt_par_spin()
        mut spins = 0
        mut v = __atomic_load(cnt)
        while v < w - 1 {
            mut spins = spins + 1
            if spins > spin {
                __atomic_store(cnt + 8, 1)
                mut v = __atomic_load(cnt)
                if v < w - 1 {
                    mut res = __thread_wait(cnt, v)
                }
            }
            mut v = __atomic_load(cnt)
        }
    }
    mut r = 0
}

// Memory for a closure record (size bytes, never given back), from
// pieces of 64 KiB, safe when several threads make closures at once.
fn rt_alloc_record(size: i64) (r: i64)
{
    let d: i64 = 0
    let n: i64 = 0
    let p: i64 = 0
    let piece: i64 = 0
    let res: i64 = 0
    mut d = __rt_data()
    mut n = (size + 15) / 16 * 16
    mut res = rt_par_lock(d + 16)
    mut p = __mem_load(d + 24)
    if p + n > __mem_load(d + 32) {
        mut piece = 65536
        if n > piece {
            mut piece = n
        }
        mut p = __os_alloc(piece)
        __mem_store(d + 32, p + piece)
    }
    __mem_store(d + 24, p + n)
    mut res = rt_par_unlock(d + 16)
    mut r = p
}

// === The heap ===
//
// The builtins alloc and release, heap_alloc and heap_free: memory of any
// size, which any thread may ask for and any other one give back.
// alloc(n) gives n bytes of zeros and release(p, n) gives them back, with
// the same n.  A piece of 1 to 32768 bytes comes from the heap here; a
// larger one is whole pages from the kernel (os_alloc), which release
// gives back to the kernel (os_release), and so is what release gets
// that cannot be a piece of the heap: an address below 4096 or not at a
// multiple of 16, or 0 bytes or fewer.  heap_alloc is alloc for make(T),
// which gives a piece for 0 bytes as well, and heap_free is release for
// free(p).
//
// Pieces of up to 32768 bytes have one of 40 sizes: 16, 32, ..., 128, and
// from there on four sizes up to each power of two (160, 192, 224, 256,
// 320, ...).  They are cut from chunks of 64 KiB, and a piece given back
// goes into the list of its size, the first word of a free piece being
// the address of the next one.  A piece has no header: it is given back
// with the size it was asked for with, and with another size it would go
// into the list of another size.  The data is in that of the runtime
// (__rt_data()):
//   +48   the lock of the heap
//   +264  the next free byte of the chunk in use
//   +272  the end of that chunk
//   +320  40 lists of free pieces, one for each size
//
// A struct on its way through a channel is a piece that one coroutine
// asks for and another gives back, for every value, and every string a
// coroutine joins is a piece.  So that the workers of a scheduler do not
// all wait for the one lock, each has lists of its own for the 28 sizes
// up to 4096 bytes, in the memory of the scheduler (SC_PIECES, 448 bytes
// for each worker: for each size the first piece and how many there are;
// WK_PIECES of the record of the worker holds their address).  A
// coroutine that a worker runs takes from there and gives back to there
// without the lock.  A list that is empty gets a batch of pieces from the
// heap at once (rt_heap_batch), one with more than three batches gives
// two back, and all go back when the run of the worker ends
// (rt_heap_flush).  The other threads, and coroutines without a
// scheduler, take the lock.

// The builtin alloc: n bytes of zeros at a multiple of 16 (at a page when
// they come from the kernel), or 0 or a negative number when there is no
// memory.
fn rt_alloc(n: i64) (r: i64)
{
    if (n >= 1) & (n <= 32768) {
        mut r = rt_heap_alloc(n)
    } else {
        mut r = __os_alloc(n)
    }
}

// The builtin release: the n bytes at p, which alloc(n) gave, are free
// again.  0, or a negative number when the kernel has no pages there.
fn rt_release(p: i64, n: i64) (r: i64)
{
    if (n >= 1) & (n <= 32768) & (p >= 4096) & ((p & 15) == 0) {
        mut r = rt_heap_free(p, n)
    } else {
        mut r = __os_release(p, n)
    }
}

// How many pieces of size number k the lists of a worker take from the
// heap at once: 16 of the sizes up to 512 bytes (k < 16), then about 8
// KiB of them, and at least 2.
fn rt_heap_batch(k: i64) (r: i64)
{
    mut r = 16
    if k >= 16 {
        mut r = 8192 / rt_heap_class_size(k)
        if r < 2 { mut r = 2 }
    }
}

// The lists of the worker that runs this coroutine: the address of the
// one for the size number k, or 0 when no worker does or the size has
// none.
fn rt_heap_own(k: i64) (r: i64)
{
    let co: i64 = 0
    let q: i64 = 0
    let w: i64 = 0
    mut r = 0
    if k < 28 {
        // as rt_chan_worker, which a program without channels does not
        // have
        mut co = __coro_self()
        if co != 0 {
            mut q = __mem_load(co + CO_LINK)
            mut w = q - __mem_load(co + CO_SCHED)
            if w >= SC_WORKERS {
                if w < SC_PIECES {
                    // the record of the worker holds where they are
                    mut r = __mem_load(q + WK_PIECES) + k * 16
                }
            }
        }
    }
}

// The pieces in the lists at l, those of a worker, go back to the heap.
fn rt_heap_flush(l: i64) (r: i64)
{
    let d: i64 = 0
    let k: i64 = 0
    let first: i64 = 0
    let last: i64 = 0
    let j: i64 = 0
    mut d = __rt_data()
    while k < 28 {
        mut first = __mem_load(l + k * 16)
        if first != 0 {
            mut last = first
            while __mem_load(last) != 0 {
                mut last = __mem_load(last)
            }
            mut j = rt_par_lock(d + 48)
            __mem_store(last, __mem_load(d + 320 + k * 8))
            __mem_store(d + 320 + k * 8, first)
            mut j = rt_par_unlock(d + 48)
            __mem_store(l + k * 16, 0)
            __mem_store(l + k * 16 + 8, 0)
        }
        mut k = k + 1
    }
    mut r = 0
}

// The number of the smallest size that holds n bytes (1 to 32768).
fn rt_heap_class(n: i64) (r: i64)
{
    let base: i64 = 0
    let k: i64 = 0
    if n <= 128 {
        mut k = (n + 15) / 16 - 1
    } else {
        mut base = 128
        mut k = 8
        while n > base * 2 {
            mut base = base * 2
            mut k = k + 4
        }
        mut k = k + (n - base + base / 4 - 1) / (base / 4) - 1
    }
    mut r = k
}

// The bytes of a piece of size number k.
fn rt_heap_class_size(k: i64) (r: i64)
{
    let base: i64 = 0
    if k < 8 {
        mut r = (k + 1) * 16
    } else {
        mut base = 128 << ((k - 8) / 4)
        mut r = base + ((k - 8) % 4 + 1) * (base / 4)
    }
}

// Make the n bytes at p zero (n is a multiple of 16).
fn rt_heap_zero(p: i64, n: i64) (r: i64)
{
    let q: i64 = 0
    let end: i64 = 0
    mut q = p
    mut end = p + n
    while q < end {
        __mem_store(q, 0)
        __mem_store(q + 8, 0)
        mut q = q + 16
    }
    mut r = 0
}

// The builtin heap_alloc: n bytes of zeros at a multiple of 16 (at least
// 1 byte), a piece of the heap or pages of the kernel for more than 32768
// bytes; 0 when there is no memory.  The strings of the runtime come from
// here as well.  (It is one function: one call more made make(T) with
// free 6% slower.)
fn rt_heap_alloc(n: i64) (r: i64)
{
    let d: i64 = 0
    let k: i64 = 0
    let size: i64 = 0
    let p: i64 = 0
    let left: i64 = 0
    let j: i64 = 0
    let own: i64 = 0
    let q: i64 = 0
    mut d = __rt_data()
    if n <= 0 { mut n = 1 }
    if n > 32768 {
        mut p = __os_alloc(n)
    } else {
        mut k = rt_heap_class(n)
        mut size = rt_heap_class_size(k)
        mut own = rt_heap_own(k)
        if own != 0 {
            if __mem_load(own) == 0 {
                // a batch at once: free pieces, then from the chunk in use
                mut j = rt_par_lock(d + 48)
                mut left = rt_heap_batch(k)
                while left > 0 {
                    mut q = __mem_load(d + 320 + k * 8)
                    if q != 0 {
                        __mem_store(d + 320 + k * 8, __mem_load(q))
                    } else {
                        mut q = __mem_load(d + 264)
                        if __mem_load(d + 272) - q >= size {
                            __mem_store(d + 264, q + size)
                        } else {
                            mut q = 0
                        }
                    }
                    if q != 0 {
                        __mem_store(q, __mem_load(own))
                        __mem_store(own, q)
                        __mem_store(own + 8, __mem_load(own + 8) + 1)
                        mut left = left - 1
                    } else {
                        mut left = 0
                    }
                }
                mut j = rt_par_unlock(d + 48)
            }
            mut p = __mem_load(own)
            if p != 0 {
                __mem_store(own, __mem_load(p))
                __mem_store(own + 8, __mem_load(own + 8) - 1)
            }
        }
    }
    if (n <= 32768) & (p == 0) {
        mut j = rt_par_lock(d + 48)
        mut p = __mem_load(d + 320 + k * 8)
        if p != 0 {
            __mem_store(d + 320 + k * 8, __mem_load(p))
        } else {
            mut p = __mem_load(d + 264)
            mut left = __mem_load(d + 272) - p
            if left < size {
                // the rest of the chunk becomes free pieces
                while left >= 16 {
                    mut j = rt_heap_class(left)
                    if rt_heap_class_size(j) > left {
                        mut j = j - 1
                    }
                    __mem_store(p, __mem_load(d + 320 + j * 8))
                    __mem_store(d + 320 + j * 8, p)
                    mut p = p + rt_heap_class_size(j)
                    mut left = left - rt_heap_class_size(j)
                }
                mut p = __os_alloc(65536)
                if p > 0 {
                    __mem_store(d + 272, p + 65536)
                } else {
                    __mem_store(d + 272, 0)
                }
            }
            if p > 0 {
                __mem_store(d + 264, p + size)
            } else {
                __mem_store(d + 264, 0)
            }
        }
        mut j = rt_par_unlock(d + 48)
    }
    if p < 0 { mut p = 0 }
    if p != 0 {
        if n <= 32768 {
            mut j = rt_heap_zero(p, (n + 15) & (0 - 16))
        }
    }
    mut r = p
}

// The builtin heap_free: the piece p of n bytes, which heap_alloc(n) gave,
// is free again.  The address 0 is taken and nothing
// happens.
fn rt_heap_free(p: i64, n: i64) (r: i64)
{
    let d: i64 = 0
    let k: i64 = 0
    let l: i64 = 0
    let j: i64 = 0
    let own: i64 = 0
    let last: i64 = 0
    let c: i64 = 0
    let b: i64 = 0
    if p != 0 {
        if n <= 0 { mut n = 1 }
        if n > 32768 {
            mut j = __os_release(p, n)
        } else {
            mut d = __rt_data()
            mut k = rt_heap_class(n)
            mut l = d + 320 + k * 8
            mut own = rt_heap_own(k)
            if own != 0 {
                __mem_store(p, __mem_load(own))
                __mem_store(own, p)
                mut c = __mem_load(own + 8) + 1
                __mem_store(own + 8, c)
                mut b = 16
                if k >= 16 { mut b = rt_heap_batch(k) }
                if c > 3 * b {
                    // the two batches that came last go back to the heap
                    mut last = p
                    mut j = 1
                    while j < 2 * b {
                        mut last = __mem_load(last)
                        mut j = j + 1
                    }
                    __mem_store(own, __mem_load(last))
                    __mem_store(own + 8, c - 2 * b)
                    mut j = rt_par_lock(d + 48)
                    __mem_store(last, __mem_load(l))
                    __mem_store(l, p)
                    mut j = rt_par_unlock(d + 48)
                }
            } else {
                mut j = rt_par_lock(d + 48)
                __mem_store(p, __mem_load(l))
                __mem_store(l, p)
                mut j = rt_par_unlock(d + 48)
            }
        }
    }
    mut r = 0
}

// Arenas: the memory of a region block (region { ... } in alang).  An
// arena hands out pieces one after the other, never takes one back alone,
// and gives all of them back at once (arena_free).  The arena itself is
// its first chunk, 256 bytes of the heap (a region that makes a string
// or two needs no more, and the heap makes every byte of it 0):
//   +0   the next free byte of the chunk in use
//   +8   the end of that chunk
//   +16  the list of the other chunks; each starts with the address of
//        the next one and its size in bytes
//   +24  the size of the last chunk that pieces are cut from
//   +32  the first piece
// A new chunk is twice as large as the last one (or more, until the
// piece fits), up to 65536 bytes; a piece of more than 16384 bytes gets a
// chunk of its own, and the chunk in use stays.  The pieces lie at multiples of 16 and are all 0: the
// heap and the kernel give zeros, and no byte is handed out twice.  An
// arena belongs to one function call, so it has no lock.

// A new arena, or 0 when there is no memory.
fn rt_arena_new() (r: i64)
{
    let a: i64 = 0
    mut a = rt_heap_alloc(256)
    if a > 0 {
        __mem_store(a, a + 32)
        __mem_store(a + 8, a + 256)
        __mem_store(a + 24, 256)
    }
    mut r = a
}

// A chunk of n bytes on the list of the arena a, or 0.
fn rt_arena_chunk(a: i64, n: i64) (r: i64)
{
    let c: i64 = 0
    mut c = rt_alloc(n)
    if c > 0 {
        __mem_store(c, __mem_load(a + 16))
        __mem_store(c + 8, n)
        __mem_store(a + 16, c)
    } else {
        mut c = 0
    }
    mut r = c
}

// n bytes of the arena a, all 0, at a multiple of 16; 0 when there is no
// memory.
fn rt_arena_take(a: i64, n: i64) (r: i64)
{
    let m: i64 = 0
    let p: i64 = 0
    let c: i64 = 0
    let size: i64 = 0
    mut m = (n + 15) & -16
    if m < 16 { mut m = 16 }
    mut p = __mem_load(a)
    if p + m <= __mem_load(a + 8) {
        __mem_store(a, p + m)
        mut r = p
    } else {
        mut r = 0
        if m > 16384 {
            mut c = rt_arena_chunk(a, m + 16)
            if c > 0 { mut r = c + 16 }
        } else {
            mut size = __mem_load(a + 24) * 2
            while size < m + 16 { mut size = size * 2 }
            if size > 65536 { mut size = 65536 }
            mut c = rt_arena_chunk(a, size)
            if c > 0 {
                __mem_store(a + 24, size)
                __mem_store(a, c + 16 + m)
                __mem_store(a + 8, c + size)
                mut r = c + 16
            }
        }
    }
}

// Gives every piece of the arena a back, and the arena itself.
fn rt_arena_free(a: i64) (r: i64)
{
    let c: i64 = 0
    let next: i64 = 0
    let e: i64 = 0
    if a > 0 {
        mut c = __mem_load(a + 16)
        while c != 0 {
            mut next = __mem_load(c)
            mut e = rt_release(c, __mem_load(c + 8))
            mut c = next
        }
        mut e = rt_heap_free(a, 256)
    }
    mut r = 0
}

// The string s, which a builtin of strings has just made on the heap, as
// a piece of the arena a; the piece of the heap goes back.  Both pieces
// are n + 1 bytes rounded up to 16, so the copy goes by 8 bytes.
fn rt_arena_str(s: i64, a: i64) (r: i64)
{
    let n: i64 = 0
    let p: i64 = 0
    let i: i64 = 0
    let e: i64 = 0
    mut r = s
    if (s > 0) & (a > 0) {
        while __byte_load(s, n) != 0 { mut n = n + 1 }
        mut p = rt_arena_take(a, n + 1)
        if p > 0 {
            while i <= n {
                __mem_store(p + i, __mem_load(s + i))
                mut i = i + 8
            }
            mut e = rt_release(s, n + 1)
            mut r = p
        }
    }
}

// === The text of numbers ===
//
// print and println of a u64, an f64 or an f32 (the builtin print_num),
// and the text of one as a string (str_fmt_u64, str_fmt_f64,
// str_fmt_f32).  A float has the fewest digits that give the same float
// back when they are read, and of those the nearest to it, so 0.1 is
// "0.1" and 1.0 / 3.0 is "0.3333333333333333".  A float always has a
// point or an exponent: 2.0 is "2.0", 1e300 is "1e300".  The exponent is
// used from 1e16 on and below 1e-5.
//
// The digits come from whole numbers of any size (Steele and White,
// "How to Print Floating-Point Numbers Accurately"; Dybvig and Burger).
// Such a number is a piece of memory: the number of its 32-bit parts,
// then the parts, the lowest first, 8 bytes each.
//
// The part between the two lines of ">>>" and "<<<" is copied into
// selfhost/parser.al, whose interpreter prints the same, by
// selfhost/dfvm_rt_embed.sh.  The seed's compiler compiles it there, so
// it uses only what that compiler knows (selfhost/seed.sh).

// >>> the text of numbers
// p = v, a number without a sign.
fn rt_num_set(p: i64, v: i64) (r: i64)
{
    __mem_store(p, 2)
    __mem_store(p + 8, v & 4294967295)
    __mem_store(p + 16, (v >> 32) & 4294967295)
    mut r = 0
}

// p = p * k, k below 2^31.
fn rt_num_mul(p: i64, k: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut n = __mem_load(p)
    mut i = 1
    while i <= n {
        mut c = c + __mem_load(p + i * 8) * k
        __mem_store(p + i * 8, c & 4294967295)
        mut c = c >> 32
        mut i = i + 1
    }
    if c != 0 {
        __mem_store(p + i * 8, c)
        __mem_store(p, n + 1)
    }
    mut r = 0
}

// p = p * 10^k
fn rt_num_pow10(p: i64, k: i64) (r: i64)
{
    while k >= 9 {
        mut r = rt_num_mul(p, 1000000000)
        mut k = k - 9
    }
    while k > 0 {
        mut r = rt_num_mul(p, 10)
        mut k = k - 1
    }
    mut r = 0
}

// p = p * 2^k
fn rt_num_shl(p: i64, k: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    mut w = k >> 5
    if w > 0 {
        mut n = __mem_load(p)
        mut i = n
        while i > 0 {
            __mem_store(p + (i + w) * 8, __mem_load(p + i * 8))
            mut i = i - 1
        }
        while i < w {
            mut i = i + 1
            __mem_store(p + i * 8, 0)
        }
        __mem_store(p, n + w)
    }
    if (k & 31) > 0 {
        mut w = k & 31
        if w > 30 {
            mut r = rt_num_mul(p, 2)
            mut w = w - 1
        }
        mut r = rt_num_mul(p, 1 << w)
    }
    mut r = 0
}

// a + m compared with b (m may be 0, for a alone): -1, 0 or 1.
fn rt_num_cmp(a: i64, m: i64, b: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    mut n = __mem_load(b)
    if __mem_load(a) > n { mut n = __mem_load(a) }
    if m != 0 {
        if __mem_load(m) > n { mut n = __mem_load(m) }
    }
    mut r = 0
    mut i = 1
    // from the lowest part up: the last difference decides, and c is
    // what the sum carries into the next part
    while i <= n {
        mut d = c
        if i <= __mem_load(a) { mut d = d + __mem_load(a + i * 8) }
        if m != 0 {
            if i <= __mem_load(m) { mut d = d + __mem_load(m + i * 8) }
        }
        mut c = d >> 32
        mut d = d & 4294967295
        if i <= __mem_load(b) { mut d = d - __mem_load(b + i * 8) }
        if d < 0 { mut r = 0 - 1 }
        if d > 0 { mut r = 1 }
        mut i = i + 1
    }
    if c > 0 { mut r = 1 }
}

// a = a - b, where b is not larger.
fn rt_num_sub(a: i64, b: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut n = __mem_load(a)
    mut i = 1
    while i <= n {
        mut c = c + __mem_load(a + i * 8)
        if i <= __mem_load(b) { mut c = c - __mem_load(b + i * 8) }
        __mem_store(a + i * 8, c & 4294967295)
        mut c = c >> 32
        mut i = i + 1
    }
    while n > 1 && __mem_load(a + n * 8) == 0 {
        mut n = n - 1
    }
    __mem_store(a, n)
    mut r = 0
}

// The digits of the number v without a sign, in decimal, at p.  Returns
// how many they are.
fn rt_num_whole(p: i64, v: i64) (r: i64)
{
    let n: i64 = 0
    let q: i64 = 0
    let i: i64 = 0
    // v / 10 without a sign is (v / 2) / 5
    mut n = 1
    mut q = ((v >> 1) & 9223372036854775807) / 5
    while q != 0 {
        mut n = n + 1
        mut q = q / 10
    }
    mut i = n
    while i > 0 {
        mut i = i - 1
        mut q = ((v >> 1) & 9223372036854775807) / 5
        __byte_store(p, i, 48 + v - q * 10)
        mut v = q
    }
    mut r = n
}

// The shortest digits of the float m * 2^e (m > 0) at p, where the next
// float below is half as far away as the one above when near is 1.  w is
// memory for the numbers.  Returns how many digits there are, and their
// exponent k in the first word of w: the float is 0.DIGITS * 10^k.
fn rt_num_digits(p: i64, w: i64, m: i64, e: i64, near: i64) (r: i64)
{
    let a: i64 = 0
    let s: i64 = 0
    let up: i64 = 0
    let dn: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    let d: i64 = 0
    let even: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    let b: i64 = 0
    mut a = w + 8
    mut s = w + 352
    mut up = w + 696
    mut dn = w + 1040
    // the float is a / s, and everything between a - dn and a + up (with
    // its ends when m is even) is read as this float
    mut r = rt_num_set(a, m)
    mut r = rt_num_set(s, 1)
    mut r = rt_num_set(up, 1)
    mut r = rt_num_set(dn, 1)
    if e >= 0 {
        mut r = rt_num_shl(a, e + 1 + near)
        mut r = rt_num_shl(s, 1 + near)
        mut r = rt_num_shl(up, e + near)
        mut r = rt_num_shl(dn, e)
    } else {
        mut r = rt_num_shl(a, 1 + near)
        mut r = rt_num_shl(s, 1 + near - e)
        mut r = rt_num_shl(up, near)
    }
    mut even = 1 - (m & 1)
    // the logarithm of the float, or one less: b bits are in m, and
    // 1233 / 4096 is a little less than the logarithm of 2
    mut b = 0
    mut k = m
    while k > 0 {
        mut b = b + 1
        mut k = k >> 1
    }
    mut k = ((e + b - 1) * 1233) >> 12
    if k >= 0 {
        mut r = rt_num_pow10(s, k)
    } else {
        mut r = rt_num_pow10(a, 0 - k)
        mut r = rt_num_pow10(up, 0 - k)
        mut r = rt_num_pow10(dn, 0 - k)
    }
    // the first digit has to stand right behind the point
    while rt_num_cmp(a, up, s) + even > 0 {
        mut r = rt_num_mul(s, 10)
        mut k = k + 1
    }
    mut n = 0
    mut lo = 0
    mut hi = 0
    while lo + hi == 0 {
        mut r = rt_num_mul(a, 10)
        mut r = rt_num_mul(up, 10)
        mut r = rt_num_mul(dn, 10)
        mut d = 0
        while rt_num_cmp(a, 0, s) >= 0 {
            mut r = rt_num_sub(a, s)
            mut d = d + 1
        }
        if rt_num_cmp(a, 0, dn) < even { mut lo = 1 }
        if rt_num_cmp(a, up, s) + even > 0 { mut hi = 1 }
        if hi == 1 {
            if lo == 1 {
                // both d and d + 1 will do: the nearer one, and the
                // even one of two that are as near
                if rt_num_cmp(a, a, s) + (d & 1) > 0 { mut d = d + 1 }
            } else {
                mut d = d + 1
            }
        }
        __byte_store(p, n, 48 + d)
        mut n = n + 1
    }
    __mem_store(w, k)
    mut r = n
}

// The text of v at buf: of the number without a sign (kind 0), of the f64
// with these bits (1), or of the f32 whose value this f64 has (2).
// Returns its length.  buf has 1456 bytes, of which the text needs 32 at
// most.
fn rt_num_text(buf: i64, v: i64, kind: i64) (r: i64)
{
    let p: i64 = 0
    let m: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let i: i64 = 0
    let low: i64 = 0
    let near: i64 = 0
    if kind == 0 {
        mut r = rt_num_whole(buf, v)
    } else {
        mut p = buf
        if v < 0 {
            __byte_store(p, 0, '-')
            mut p = p + 1
        }
        mut m = v & 4503599627370495
        mut e = (v >> 52) & 2047
        if e == 2047 {
            if m == 0 {
                // inf
                __byte_store(p, 0, 'i')
                __byte_store(p, 1, 'n')
                __byte_store(p, 2, 'f')
            } else {
                // NaN, which has no sign
                mut p = buf
                __byte_store(p, 0, 'N')
                __byte_store(p, 1, 'a')
                __byte_store(p, 2, 'N')
            }
            mut p = p + 3
        } else {
            if e == 0 {
                mut e = 1
            } else {
                mut m = m | 4503599627370496
            }
            mut e = e - 1075
            // the lowest exponent, and the bits of m in an f32
            mut low = 0 - 1074
            mut n = 52
            if kind == 2 {
                mut low = 0 - 149
                mut n = 23
            }
            if m == 0 {
                mut e = low
            }
            while e < low || m >= (1 << (n + 1)) {
                mut m = m >> 1
                mut e = e + 1
            }
            if m == (1 << n) && e > low { mut near = 1 }
            // the digits at t, 0.DIGITS * 10^k
            mut t = buf + 32
            if e <= 0 && e >= 0 - 52 && (m & ((1 << (0 - e)) - 1)) == 0 {
                // a whole number that fits: all its digits
                mut n = rt_num_whole(t, m >> (0 - e))
                mut k = n
                while n > 1 && __byte_load(t, n - 1) == '0' {
                    mut n = n - 1
                }
            } else if m == 0 {
                __byte_store(t, 0, '0')
                mut n = 1
                mut k = 1
            } else {
                mut n = rt_num_digits(t, buf + 64, m, e, near)
                mut k = __mem_load(buf + 64)
            }
            if k > 0 - 5 && k <= 16 {
                // 0.000DIGITS, DIG.ITS or DIGITS000.0
                mut i = k
                if i <= 0 {
                    __byte_store(p, 0, '0')
                    __byte_store(p, 1, '.')
                    mut p = p + 2
                    while i < 0 {
                        __byte_store(p, 0, '0')
                        mut p = p + 1
                        mut i = i + 1
                    }
                    mut k = 0 - 1
                }
                mut i = 0
                while i < n || i < k {
                    if i == k {
                        __byte_store(p, 0, '.')
                        mut p = p + 1
                    }
                    if i < n {
                        __byte_store(p, 0, __byte_load(t, i))
                    } else {
                        __byte_store(p, 0, '0')
                    }
                    mut p = p + 1
                    mut i = i + 1
                }
                if k >= n {
                    __byte_store(p, 0, '.')
                    __byte_store(p, 1, '0')
                    mut p = p + 2
                }
            } else {
                // D.IGITSeK
                mut i = 0
                while i < n {
                    if i == 1 {
                        __byte_store(p, 0, '.')
                        mut p = p + 1
                    }
                    __byte_store(p, 0, __byte_load(t, i))
                    mut p = p + 1
                    mut i = i + 1
                }
                __byte_store(p, 0, 'e')
                mut p = p + 1
                mut k = k - 1
                if k < 0 {
                    __byte_store(p, 0, '-')
                    mut p = p + 1
                    mut k = 0 - k
                }
                mut p = p + rt_num_whole(p, k)
            }
        }
        mut r = p - buf
    }
}
// <<< the text of numbers

// Write the text of v (kind as in rt_num_text), and a line end when kind
// has 4 added to it.
fn rt_print_num(v: i64, kind: i64) (r: i64)
{
    let buf: i64 = 0
    let n: i64 = 0
    mut buf = __alloca(1456)
    mut n = rt_num_text(buf, v, kind & 3)
    if kind >= 4 {
        __byte_store(buf, n, '\n')
        mut n = n + 1
    }
    mut n = __os_write(1, buf, n)
    mut r = 0
}

// The text of v as a new string.
fn rt_num_str(v: i64, kind: i64) (r: i64)
{
    let buf: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let p: i64 = 0
    mut buf = __alloca(1456)
    mut n = rt_num_text(buf, v, kind)
    mut p = rt_heap_alloc(n + 1)
    while i < n {
        __byte_store(p, i, __byte_load(buf, i))
        mut i = i + 1
    }
    __byte_store(p, n, 0)
    mut r = p
}

fn rt_str_fmt_u64(v: i64) (r: i64)
{
    mut r = rt_num_str(v, 0)
}

fn rt_str_fmt_f64(v: i64) (r: i64)
{
    mut r = rt_num_str(v, 1)
}

fn rt_str_fmt_f32(v: i64) (r: i64)
{
    mut r = rt_num_str(v, 2)
}

// The float of a number without a sign, rounded to the nearest one: half
// of a number from 2^63 on, with the bit that is lost kept in the lowest
// one, has the same rounding.
fn rt_u2f(v: i64) (r: f64)
{
    if v >= 0 {
        mut r = __i2f(v)
    } else {
        mut r = __i2f(((v >> 1) & 9223372036854775807) | (v & 1))
        mut r = r + r
    }
}

// The whole number without a sign of a float, toward zero: 0 for a
// negative float and NaN, 2^64 - 1 for a float that is too large.
fn rt_f2u(x: f64) (r: i64)
{
    let half: f64 = 0.0
    mut half = 9223372036854775808.0
    mut r = 0
    if x >= half {
        mut r = 0 - 1
        if x < half * 2.0 { mut r = __f2i(x - half) ^ (1 << 63) }
    } else if x > 0.0 { mut r = __f2i(x) }
}

// === Slices ===

// An index outside a slice.  The compiler checks s[i] with one unsigned
// comparison of i with the length, and a part s[a..b] with b <= the
// length and a <= b, and calls bounds_fail when a check fails, with the
// name of the source file, the line and the two numbers compared.  The
// program writes one of
//
//   FILE:LINE: index I out of range for length N
//   FILE:LINE: range end B out of range for length N
//   FILE:LINE: range starts at A but ends at B
//
// on the standard error and stops with status 101.  Which one, the
// compiler says in the line: LINE + 2^32 * (0, 1 or 2).  The same
// function ends the program for a division by zero (3), a make([T], n)
// without memory (4) and a contract that does not hold (5: "FILE:LINE:
// requires does not hold", or ensures, invariant, assert or decreases for
// I 2 to 5).  This file has no string literals, so the words of the message are bytes in numbers,
// eight to a number with the first byte lowest.

// The lowest n bytes of w into buf at pos, the lowest first.  Returns the
// position behind them.
fn rt_bounds_put(buf: i64, pos: i64, w: i64, n: i64) (r: i64)
{
    let k: i64 = 0
    mut k = 0
    while k < n {
        __byte_store(buf, pos + k, (w >> (k * 8)) & 255)
        mut k = k + 1
    }
    mut r = pos + n
}

// v in decimal into buf at pos, with "-" in front of a negative number.
// The digits come from the negative of v (see rt_str_fmt_int).  Returns
// the position behind them.
fn rt_bounds_num(buf: i64, pos: i64, v: i64) (r: i64)
{
    let n: i64 = 0
    let d: i64 = 0
    let k: i64 = 0
    mut r = pos
    if v < 0 {
        __byte_store(buf, r, '-')
        mut r = r + 1
    }
    mut n = v
    if n > 0 {
        mut n = 0 - n
    }
    mut d = 1
    mut k = n / 10
    while k != 0 {
        mut d = d + 1
        mut k = k / 10
    }
    mut k = d
    while k > 0 {
        mut k = k - 1
        __byte_store(buf, r + k, 48 - (n % 10))
        mut n = n / 10
    }
    mut r = r + d
}

fn rt_bounds_fail(file: i64, line: i64, i: i64, n: i64) (r: i64)
{
    let buf: i64 = 0
    let pos: i64 = 0
    let len: i64 = 0
    let res: i64 = 0
    let kind: i64 = 0
    mut kind = line >> 32
    mut len = 0
    // pages of the kernel, not the heap: a kernel fn calls this with its
    // own values in the register that finds the data of the runtime
    mut buf = __os_alloc(4096)
    // FILE (up to 3000 bytes of it) ":" LINE ": "
    while __byte_load(file, len) != 0 && len < 3000 {
        __byte_store(buf, len, __byte_load(file, len))
        mut len = len + 1
    }
    mut pos = rt_bounds_put(buf, len, 58, 1)
    mut pos = rt_bounds_num(buf, pos, line & 4294967295)
    mut pos = rt_bounds_put(buf, pos, 8250, 2)
    if kind == 5 {
        // a contract: "requires", "ensures", "invariant", "assert" or
        // "decreases" (I is 1 to 5), then " does not hold"
        if i == 1 {
            mut pos = rt_bounds_put(buf, pos, 8315178084276987250, 8)
        }
        if i == 2 {
            mut pos = rt_bounds_put(buf, pos, 32481164592901733, 7)
        }
        if i == 3 {
            mut pos = rt_bounds_put(buf, pos, 7953754356895346281, 8)
            mut pos = rt_bounds_put(buf, pos, 116, 1)
        }
        if i == 4 {
            mut pos = rt_bounds_put(buf, pos, 128034677158753, 6)
        }
        if i == 5 {
            // "decreases"
            mut pos = rt_bounds_put(buf, pos, 7310293708491154788, 8)
            mut pos = rt_bounds_put(buf, pos, 115, 1)
        }
        mut pos = rt_bounds_put(buf, pos, 8029390865643299872, 8)
        mut pos = rt_bounds_put(buf, pos, 110416888340596, 6)
    } else if kind == 4 {
        // "no memory for " I " elements of " N " bytes" (make([T], n))
        mut pos = rt_bounds_put(buf, pos, 8245929725128634222, 8)
        mut pos = rt_bounds_put(buf, pos, 35675867324537, 6)
        mut pos = rt_bounds_num(buf, pos, i)
        mut pos = rt_bounds_put(buf, pos, 8389754676365255968, 8)
        mut pos = rt_bounds_put(buf, pos, 139157512307, 5)
        mut pos = rt_bounds_num(buf, pos, n)
        mut pos = rt_bounds_put(buf, pos, 126879583003168, 6)
    } else if kind == 3 {
        // "division by zero"
        mut pos = rt_bounds_put(buf, pos, 7957695010998479204, 8)
        mut pos = rt_bounds_put(buf, pos, 8030592660760257056, 8)
    } else if kind == 2 {
        // "range starts at " A " but ends at " B
        mut pos = rt_bounds_put(buf, pos, 8391086150620438898, 8)
        mut pos = rt_bounds_put(buf, pos, 2338600898515989089, 8)
        mut pos = rt_bounds_num(buf, pos, i)
        mut pos = rt_bounds_put(buf, pos, 7236832841298174496, 8)
        mut pos = rt_bounds_put(buf, pos, 139391475827, 5)
        mut pos = rt_bounds_num(buf, pos, n)
    } else {
        if kind == 1 {
            // "range end "
            mut pos = rt_bounds_put(buf, pos, 7954799936718922098, 8)
            mut pos = rt_bounds_put(buf, pos, 8292, 2)
        } else {
            // "index "
            mut pos = rt_bounds_put(buf, pos, 35701469245033, 6)
        }
        // I " out of range for length " N
        mut pos = rt_bounds_num(buf, pos, i)
        mut pos = rt_bounds_put(buf, pos, 2334675642021670688, 8)
        mut pos = rt_bounds_put(buf, pos, 8027139005733560690, 8)
        mut pos = rt_bounds_put(buf, pos, 7526754601088589938, 8)
        mut pos = rt_bounds_put(buf, pos, 32, 1)
        mut pos = rt_bounds_num(buf, pos, n)
    }
    mut pos = rt_bounds_put(buf, pos, 10, 1)
    // a coroutine that runs under a guard (rt_sched_guard, graph_try of
    // lib/graph.al) ends there instead of the program
    mut res = rt_bounds_guard()
    if res != 0 {
        __mem_store(res + 176, buf)
        __mem_store(res + 184, pos)
        __mem_store(res + 192, 101)
        __catch_jump(res, 1)
    }
    mut res = __os_write(2, buf, pos)
    mut res = __os_exit(101)
    mut r = 0
}

// The guard that the running coroutine runs under (208 bytes, see
// rt_sched_guard), or 0: none, or no coroutine of a scheduler of workers
// runs (the word CO_LINK of its frame is the record of its worker, from
// SC_WORKERS to SC_PIECES of its scheduler).
fn rt_bounds_guard() (r: i64)
{
    let c: i64 = 0
    let w: i64 = 0
    mut r = 0
    mut c = __coro_self()
    // a kernel fn on x86-64 may have a value of its own in the register
    // of the coroutine: a frame is a block of the heap
    if c > 1048576 && (c & 15) == 0 {
        mut w = __mem_load(c + CO_LINK) - __mem_load(c + CO_SCHED)
        if w >= SC_WORKERS && w < SC_PIECES {
            mut r = __mem_load(__mem_load(c + CO_LINK) + WK_GUARD)
        }
    }
}

// === The report of a crash ===
//
// The handler of the signals of a crash, which the assembler writes into
// a program with a line table (dfvm_as.al, "Lines and crashes"), calls
// rt_crash with a block of 8 words: the signal, then pc, the frame
// pointer, the stack pointer and the link register (0 on x86-64) where
// the program stopped, the address of the fault, the address of the line
// table, 0.  rt_crash prints the place and the calls that led there on
// standard error,
//
//     walk.al:17: segmentation fault in read_at, address 0x0
//       called from walk (walk.al:31), main (walk.al:44)
//
// and returns the signal, which the handler then sends again with its
// default action, so that the program ends by it.  It runs on the stack of
// the handler and uses nothing of the program, which may be what broke:
// its memory is pages of the kernel.  The calls come from the frame
// records: the frame pointer points at the frame pointer of the caller,
// and the return address is next to it.  The table is described in
// dfvm_as.al.

// The n bytes of w, the lowest first, into buf at pos (as rt_bounds_put).
fn rt_crash_put(buf: i64, pos: i64, w: i64, n: i64) (r: i64)
{
    let k: i64 = 0
    mut k = 0
    while k < n {
        __byte_store(buf, pos + k, (w >> (k * 8)) & 255)
        mut k = k + 1
    }
    mut r = pos + n
}

// Message k into buf at pos; returns the position behind it.  The texts
// are numbers of 8 bytes each (this file has no string literals):
//    1 "segmentation fault"
//    2 "bus error"
//    3 "illegal instruction"
//    4 "trap"
//    5 "arithmetic error"
//    6 "stack overflow"
//    7 "signal "
//    8 " in "
//    9 " at "
//   10 ", address "
//   11 "  called from "
//   12 " times"
//   13 "... "
//   14 " more calls ..."
fn rt_crash_msg(buf: i64, pos: i64, k: i64) (r: i64)
{
    mut r = pos
    if k == 1 {
        mut r = rt_crash_put(buf, r, 7022359100883690867, 8)
        mut r = rt_crash_put(buf, r, 8458153864656284020, 8)
        mut r = rt_crash_put(buf, r, 29804, 2)
    }
    if k == 2 {
        mut r = rt_crash_put(buf, r, 8030606864216716642, 8)
        mut r = rt_crash_put(buf, r, 114, 1)
    }
    if k == 3 {
        mut r = rt_crash_put(buf, r, 2336349403409575017, 8)
        mut r = rt_crash_put(buf, r, 8386676065534439017, 8)
        mut r = rt_crash_put(buf, r, 7237481, 3)
    }
    if k == 4 {
        mut r = rt_crash_put(buf, r, 1885434484, 4)
    }
    if k == 5 {
        mut r = rt_crash_put(buf, r, 8387230176444510817, 8)
        mut r = rt_crash_put(buf, r, 8245935278387127145, 8)
    }
    if k == 6 {
        mut r = rt_crash_put(buf, r, 8534075464491299955, 8)
        mut r = rt_crash_put(buf, r, 131320443728485, 6)
    }
    if k == 7 {
        mut r = rt_crash_put(buf, r, 9126364974639475, 7)
    }
    if k == 8 {
        mut r = rt_crash_put(buf, r, 544106784, 4)
    }
    if k == 9 {
        mut r = rt_crash_put(buf, r, 544497952, 4)
    }
    if k == 10 {
        mut r = rt_crash_put(buf, r, 8315178062515871788, 8)
        mut r = rt_crash_put(buf, r, 8307, 2)
    }
    if k == 11 {
        mut r = rt_crash_put(buf, r, 7234307589186723872, 8)
        mut r = rt_crash_put(buf, r, 35654393292320, 6)
    }
    if k == 12 {
        mut r = rt_crash_put(buf, r, 126879464518688, 6)
    }
    if k == 13 {
        mut r = rt_crash_put(buf, r, 539897390, 4)
    }
    if k == 14 {
        mut r = rt_crash_put(buf, r, 7017488264457055520, 8)
        mut r = rt_crash_put(buf, r, 12998624576498796, 7)
    }
}

// v (0 or more) in decimal into buf at pos.
fn rt_crash_num(buf: i64, pos: i64, v: i64) (r: i64)
{
    let d: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    mut d = 1
    mut k = v / 10
    while k != 0 {
        mut d = d + 1
        mut k = k / 10
    }
    mut n = v
    mut k = d
    while k > 0 {
        mut k = k - 1
        __byte_store(buf, pos + k, 48 + n % 10)
        mut n = n / 10
    }
    mut r = pos + d
}

// v as "0x" and its hexadecimal digits, the 64 bits without a sign.
fn rt_crash_hex(buf: i64, pos: i64, v: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let d: i64 = 0
    mut r = rt_crash_put(buf, pos, 30768, 2)
    mut n = 16
    while n > 1 && ((v >> ((n - 1) * 4)) & 15) == 0 {
        mut n = n - 1
    }
    mut i = 0
    while i < n {
        mut d = (v >> ((n - 1 - i) * 4)) & 15
        if d < 10 {
            __byte_store(buf, r, 48 + d)
        } else {
            __byte_store(buf, r, 87 + d)
        }
        mut r = r + 1
        mut i = i + 1
    }
}

// The string at p (512 bytes at most).
fn rt_crash_cstr(buf: i64, pos: i64, p: i64) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    mut i = 0
    mut c = __byte_load(p, 0)
    while c != 0 && i < 512 {
        __byte_store(buf, pos + i, c)
        mut i = i + 1
        mut c = __byte_load(p, i)
    }
    mut r = pos + i
}

// The 4 bytes at p as a number.
fn rt_crash_u32(p: i64) (r: i64)
{
    mut r = __mem_load(p) & 4294967295
}

// The unsigned LEB128 at the address in the word at cur, which moves on
// behind it.
fn rt_crash_uleb(cur: i64) (r: i64)
{
    let p: i64 = 0
    let c: i64 = 0
    let s: i64 = 0
    mut p = __mem_load(cur)
    mut r = 0
    mut s = 0
    mut c = 128
    while c >= 128 {
        mut c = __byte_load(p, 0)
        mut p = p + 1
        if s < 64 {
            mut r = r | ((c & 127) << s)
        }
        mut s = s + 7
    }
    __mem_store(cur, p)
}

// The row of the line table tab that holds the code offset off, into the
// block out: the function + 1, the file + 1 and the line, 0 for none; the
// fourth word is for reading.  Returns 1 when a row holds off.
fn rt_crash_find(tab: i64, off: i64, out: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let a: i64 = 0
    let w: i64 = 0
    let z: i64 = 0
    let f: i64 = 0
    let fi: i64 = 0
    let l: i64 = 0
    __mem_store(out, 0)
    __mem_store(out + 8, 0)
    __mem_store(out + 16, 0)
    __mem_store(out + 24, tab + rt_crash_u32(tab + 28))
    mut n = rt_crash_u32(tab + 16)
    mut r = 0
    mut i = 0
    while i < n {
        mut a = a + rt_crash_uleb(out + 24)
        mut w = rt_crash_uleb(out + 24)
        mut z = w >> 1
        if (z & 1) == 0 {
            mut l = l + (z >> 1)
        } else {
            mut l = l - (z >> 1) - 1
        }
        if (w & 1) == 1 {
            mut f = rt_crash_uleb(out + 24)
            mut fi = rt_crash_uleb(out + 24)
        }
        if a > off {
            mut i = n
        } else {
            __mem_store(out, f)
            __mem_store(out + 8, fi)
            __mem_store(out + 16, l)
            mut r = 1
        }
        mut i = i + 1
    }
}

// Of function k (from 0) of the table: the address of its name (what 0),
// its flags (1) or its code offset (2).
fn rt_crash_fn(tab: i64, k: i64, what: i64) (r: i64)
{
    let e: i64 = 0
    mut e = tab + rt_crash_u32(tab + 20) + k * 8
    mut r = rt_crash_u32(e)
    if what == 0 {
        mut r = tab + rt_crash_u32(tab + 32) + (rt_crash_u32(e + 4) >> 2)
    }
    if what == 1 {
        mut r = rt_crash_u32(e + 4) & 3
    }
}

// The address of the name of file k (from 0) of the table.
fn rt_crash_file(tab: i64, k: i64) (r: i64)
{
    mut r = tab + rt_crash_u32(tab + 32) + rt_crash_u32(tab + rt_crash_u32(tab + 24) + k * 4)
}

// 1 when the address a lies in the code, which ends where the table
// starts.
fn rt_crash_in(tab: i64, a: i64) (r: i64)
{
    mut r = 0
    if a >= tab - rt_crash_u32(tab + 4) && a < tab {
        mut r = 1
    }
}

// The flags of the function of the code at address a, -1 when it has no
// function.  out as for rt_crash_find.
fn rt_crash_flags(tab: i64, a: i64, out: i64) (r: i64)
{
    mut r = 0 - 1
    if rt_crash_in(tab, a) == 1 {
        if rt_crash_find(tab, a - (tab - rt_crash_u32(tab + 4)), out) == 1 {
            if __mem_load(out) > 0 {
                mut r = rt_crash_fn(tab, __mem_load(out) - 1, 1)
            }
        }
    }
}

// The place of the code at address a: "NAME (FILE:LINE)", "NAME" when it
// has no line, else the address.
fn rt_crash_where(buf: i64, pos: i64, tab: i64, a: i64, out: i64) (r: i64)
{
    let found: i64 = 0
    mut found = 0
    if rt_crash_in(tab, a) == 1 {
        mut found = rt_crash_find(tab, a - (tab - rt_crash_u32(tab + 4)), out)
    }
    if found == 1 && __mem_load(out) > 0 {
        mut r = rt_crash_cstr(buf, pos, rt_crash_fn(tab, __mem_load(out) - 1, 0))
        if __mem_load(out + 8) > 0 && __mem_load(out + 16) > 0 {
            mut r = rt_crash_put(buf, r, 10272, 2)
            mut r = rt_crash_cstr(buf, r, rt_crash_file(tab, __mem_load(out + 8) - 1))
            mut r = rt_crash_put(buf, r, 58, 1)
            mut r = rt_crash_num(buf, r, __mem_load(out + 16))
            mut r = rt_crash_put(buf, r, 41, 1)
        }
    } else {
        mut r = rt_crash_hex(buf, pos, a)
    }
}

// One entry of the calls behind the others in buf at pos: the call
// before the return address ra, made cnt times in a row, or for ra 0 the
// cnt calls left out.  "  called from " before the first, ", " between
// them, and a new line where the line would grow past 78 bytes.  st is
// the block of rt_crash: +0 where the line starts in buf, +8 the entries
// written, +16 memory for one entry, +32 the block of rt_crash_find.
fn rt_crash_entry(buf: i64, pos: i64, tab: i64, ra: i64, cnt: i64, st: i64) (r: i64)
{
    let tmp: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    mut tmp = __mem_load(st + 16)
    if ra == 0 {
        mut n = rt_crash_msg(tmp, 0, 13)
        mut n = rt_crash_num(tmp, n, cnt)
        mut n = rt_crash_msg(tmp, n, 14)
    } else {
        mut n = rt_crash_where(tmp, 0, tab, ra - 1, st + 32)
        if cnt > 1 {
            mut n = rt_crash_put(tmp, n, 32, 1)
            mut n = rt_crash_num(tmp, n, cnt)
            mut n = rt_crash_msg(tmp, n, 12)
        }
    }
    mut r = pos
    if __mem_load(st + 8) == 0 {
        mut r = rt_crash_msg(buf, r, 11)
    } else {
        mut r = rt_crash_put(buf, r, 44, 1)
        if r - __mem_load(st) + 1 + n > 78 {
            mut r = rt_crash_put(buf, r, 10, 1)
            __mem_store(st, r)
            mut r = rt_crash_put(buf, r, 538976288, 4)
        } else {
            mut r = rt_crash_put(buf, r, 32, 1)
        }
    }
    mut i = 0
    while i < n {
        __byte_store(buf, r + i, __byte_load(tmp, i))
        mut i = i + 1
    }
    mut r = r + n
    __mem_store(st + 8, __mem_load(st + 8) + 1)
}

// An entry of the calls is complete: the first 20 are written at once,
// the last 4 are kept in a ring at st + 128 (two words each), and the
// calls between them are counted at st + 72; st + 64 counts the entries.
fn rt_crash_done(buf: i64, pos: i64, tab: i64, ra: i64, cnt: i64, st: i64) (r: i64)
{
    let ne: i64 = 0
    let slot: i64 = 0
    mut r = pos
    mut ne = __mem_load(st + 64)
    if ne < 20 {
        mut r = rt_crash_entry(buf, pos, tab, ra, cnt, st)
    } else {
        mut slot = st + 128 + ((ne - 20) % 4) * 16
        if ne >= 24 {
            __mem_store(st + 72, __mem_load(st + 72) + __mem_load(slot + 8))
        }
        __mem_store(slot, ra)
        __mem_store(slot + 8, cnt)
    }
    __mem_store(st + 64, ne + 1)
}

// 1 when fp can be a frame record of the stack whose pointer is sp: on
// it (above sp, within 1 GiB) and aligned.
fn rt_crash_frame(fp: i64, sp: i64) (r: i64)
{
    mut r = 0
    if fp != 0 && (fp & 7) == 0 {
        if fp >= sp && fp - sp < 1073741824 {
            mut r = 1
        }
    }
}

fn rt_crash(info: i64) (r: i64)
{
    let sig: i64 = 0
    let pc: i64 = 0
    let fp: i64 = 0
    let sp: i64 = 0
    let lr: i64 = 0
    let addr: i64 = 0
    let tab: i64 = 0
    let base: i64 = 0
    let buf: i64 = 0
    let st: i64 = 0
    let pos: i64 = 0
    let found: i64 = 0
    let fault: i64 = 0
    let over: i64 = 0
    let k: i64 = 0
    let leaf: i64 = 0
    let start: i64 = 0
    let ra: i64 = 0
    let nfp: i64 = 0
    let prev: i64 = 0
    let cnt: i64 = 0
    let steps: i64 = 0
    let ne: i64 = 0
    let res: i64 = 0
    mut sig = __mem_load(info)
    mut pc = __mem_load(info + 8)
    mut fp = __mem_load(info + 16)
    mut sp = __mem_load(info + 24)
    mut lr = __mem_load(info + 32)
    mut addr = __mem_load(info + 40)
    mut tab = __mem_load(info + 48)
    mut base = tab - rt_crash_u32(tab + 4)
    mut buf = __os_alloc(65536)
    mut st = __os_alloc(4096)
    __mem_store(st + 16, __os_alloc(4096))
    // the function of the place of the crash
    mut found = 0
    if rt_crash_in(tab, pc) == 1 {
        mut found = rt_crash_find(tab, pc - base, st + 32)
    }
    mut leaf = 0
    mut start = 0 - 1
    if found == 1 && __mem_load(st + 32) > 0 {
        mut leaf = rt_crash_fn(tab, __mem_load(st + 32) - 1, 1) & 1
        mut start = rt_crash_fn(tab, __mem_load(st + 32) - 1, 2)
        if pc - base == start {
            mut leaf = 1
        }
    }
    // SIGSEGV, or SIGBUS (7 on Linux, 10 on macOS and FreeBSD)
    mut fault = 0
    if sig == 11 || sig == 7 || sig == 10 {
        mut fault = 1
    }
    // a fault next to the stack pointer: the stack has overflowed
    mut over = 0
    if fault == 1 && addr >= sp - 65536 && addr < sp + 1048576 {
        mut over = 1
    }
    // The first return address: where the function has no frame record
    // (a routine without one, or the first instruction of a function) in
    // x30 or at the stack pointer, else in its frame record.
    mut ra = 0
    if leaf == 1 {
        if __target_cpu() == 0 {
            mut ra = lr
        } else {
            // a store below the stack pointer that overflowed it leaves
            // the stack pointer readable, one at it does not
            if over == 0 || pc - base == start {
                mut ra = __mem_load(sp)
            }
        }
        if rt_crash_in(tab, ra) == 0 {
            mut ra = 0
        }
    }
    if ra == 0 {
        if rt_crash_frame(fp, sp) == 1 {
            mut ra = __mem_load(fp + 8)
            mut nfp = __mem_load(fp)
            if nfp != 0 && nfp <= fp { mut nfp = 0 }
            mut fp = nfp
        }
    }
    // The first line: the place (of the call of the routine when the
    // place of the crash has no line, as in a routine of the runtime),
    // what happened, in which function.  It is written at once.
    mut pos = 0
    mut k = 0
    if found == 1 && __mem_load(st + 40) > 0 && __mem_load(st + 48) > 0 {
        mut k = 1
    } else if rt_crash_in(tab, ra) == 1 {
        if rt_crash_find(tab, ra - 1 - base, st + 32) == 1 {
            if __mem_load(st + 40) > 0 && __mem_load(st + 48) > 0 {
                mut k = 1
            }
        }
    }
    if k == 1 {
        mut pos = rt_crash_cstr(buf, pos, rt_crash_file(tab, __mem_load(st + 40) - 1))
        mut pos = rt_crash_put(buf, pos, 58, 1)
        mut pos = rt_crash_num(buf, pos, __mem_load(st + 48))
        mut pos = rt_crash_put(buf, pos, 8250, 2)
    }
    mut k = 0
    if sig == 11 { mut k = 1 }
    if sig == 7 || sig == 10 { mut k = 2 }
    if over == 1 { mut k = 6 }
    if sig == 4 { mut k = 3 }
    if sig == 5 { mut k = 4 }
    if sig == 8 { mut k = 5 }
    if k == 0 {
        mut pos = rt_crash_msg(buf, pos, 7)
        mut pos = rt_crash_num(buf, pos, sig)
    } else {
        mut pos = rt_crash_msg(buf, pos, k)
    }
    mut found = 0
    if rt_crash_in(tab, pc) == 1 {
        mut found = rt_crash_find(tab, pc - base, st + 32)
    }
    if found == 1 && __mem_load(st + 32) > 0 {
        mut pos = rt_crash_msg(buf, pos, 8)
        mut pos = rt_crash_cstr(buf, pos, rt_crash_fn(tab, __mem_load(st + 32) - 1, 0))
    } else {
        mut pos = rt_crash_msg(buf, pos, 9)
        mut pos = rt_crash_hex(buf, pos, pc)
    }
    if fault == 1 {
        mut pos = rt_crash_msg(buf, pos, 10)
        mut pos = rt_crash_hex(buf, pos, addr)
    }
    mut pos = rt_crash_put(buf, pos, 10, 1)
    mut res = __os_write(2, buf, pos)
    // the calls, from the place of the crash to main; a return address
    // that comes again right away is counted
    mut prev = 0
    mut cnt = 0
    mut steps = 0
    mut pos = 0
    __mem_store(st, 0)
    while ra != 0 {
        mut k = rt_crash_flags(tab, ra - 1, st + 32)
        if k < 0 {
            // outside the code: the program was called from there
            mut ra = 0
        } else if (k & 2) == 2 {
            // the entry point or the start of a thread
            mut ra = 0
        } else {
            if ra == prev {
                mut cnt = cnt + 1
            } else {
                if cnt > 0 {
                    mut pos = rt_crash_done(buf, pos, tab, prev, cnt, st)
                }
                mut prev = ra
                mut cnt = 1
            }
            mut ra = 0
            if rt_crash_frame(fp, sp) == 1 {
                mut ra = __mem_load(fp + 8)
                mut nfp = __mem_load(fp)
                if nfp != 0 && nfp <= fp { mut nfp = 0 }
                mut fp = nfp
            }
            mut steps = steps + 1
            if steps > 100000000 { mut ra = 0 }
        }
    }
    if cnt > 0 {
        mut pos = rt_crash_done(buf, pos, tab, prev, cnt, st)
    }
    mut ne = __mem_load(st + 64)
    if ne > 20 {
        if __mem_load(st + 72) > 0 {
            mut pos = rt_crash_entry(buf, pos, tab, 0, __mem_load(st + 72), st)
        }
        mut k = 0
        while k < 4 && k < ne - 20 {
            if ne > 24 {
                mut cnt = st + 128 + (((ne - 20) + k) % 4) * 16
            } else {
                mut cnt = st + 128 + k * 16
            }
            mut pos = rt_crash_entry(buf, pos, tab, __mem_load(cnt), __mem_load(cnt + 8), st)
            mut k = k + 1
        }
    }
    if pos > 0 {
        mut pos = rt_crash_put(buf, pos, 10, 1)
        mut res = __os_write(2, buf, pos)
    }
    mut r = sig
}

// === The report of a profile ===
//
// A program built with --profile (dfvm_as.al, "Profiles") gets a signal
// while it uses processor time, every millisecond or as often as the
// kernel counts that time (every 10 milliseconds on macOS), whose handler
// notes where the program was: the address of the instruction.  The
// notes lie in a buffer: +0 how many were taken, +8 how many the buffer
// holds, from +16 the addresses.  When the program ends, the code that
// the assembler wrote for that calls rt_prof_report with a block of two
// words, the buffer and the line table, and rt_prof_report prints on
// standard error where the time went, by function and by line:
//
//     profile: 5231 samples in 5.24 s of processor time
//       time by function
//         61.2%  pplus_lookup6_n
//         20.1%  pplus_lookup
//       time by line
//         12.3%  examples/trie/palmtrie.al:901 in pplus_lookup6_n
//
// Like rt_crash it takes its memory from the kernel.

// Message k into buf at pos; returns the position behind it (see
// rt_crash_msg):
//    1 "profile: "
//    2 " samples in "
//    9 " s of processor time"
//    3 "  time by function\n"
//    4 "  time by line\n"
//    5 " in "
//    6 "(not in the code of the program)"
//    7 " more were not kept"
//    8 "(no line)"
//   10 "  time by instruction\n"
fn rt_prof_msg(buf: i64, pos: i64, k: i64) (r: i64)
{
    mut r = pos
    if k == 1 {
        mut r = rt_crash_put(buf, r, 4207888626793542256, 8)
        mut r = rt_crash_put(buf, r, 32, 1)
    }
    if k == 2 {
        mut r = rt_crash_put(buf, r, 8315171517136728864, 8)
        mut r = rt_crash_put(buf, r, 544106784, 4)
    }
    if k == 3 {
        mut r = rt_crash_put(buf, r, 7070762935566737440, 8)
        mut r = rt_crash_put(buf, r, 7598807797348049017, 8)
        mut r = rt_crash_put(buf, r, 683631, 3)
    }
    if k == 4 {
        mut r = rt_crash_put(buf, r, 7070762935566737440, 8)
        mut r = rt_crash_put(buf, r, 2926274656608377, 7)
    }
    if k == 5 {
        mut r = rt_crash_put(buf, r, 544106784, 4)
    }
    if k == 6 {
        mut r = rt_crash_put(buf, r, 2336920844765195816, 8)
        mut r = rt_crash_put(buf, r, 7306086967037749364, 8)
        mut r = rt_crash_put(buf, r, 2334386829830549280, 8)
        mut r = rt_crash_put(buf, r, 2985149272006029936, 8)
    }
    if k == 7 {
        mut r = rt_crash_put(buf, r, 7311348140142980384, 8)
        mut r = rt_crash_put(buf, r, 7719297783250838898, 8)
        mut r = rt_crash_put(buf, r, 7630949, 3)
    }
    if k == 8 {
        mut r = rt_crash_put(buf, r, 7308895158390451752, 8)
        mut r = rt_crash_put(buf, r, 41, 1)
    }
    if k == 9 {
        mut r = rt_crash_put(buf, r, 8246126542038528800, 8)
        mut r = rt_crash_put(buf, r, 2338053698206655343, 8)
        mut r = rt_crash_put(buf, r, 1701669236, 4)
    }
    if k == 10 {
        mut r = rt_crash_put(buf, r, 7070762935566737440, 8)
        mut r = rt_crash_put(buf, r, 8462954688905027705, 8)
        mut r = rt_crash_put(buf, r, 11469431862371, 6)
    }
}

// The rows of the line table tab, as two words each at rows: the code
// offset where the row starts, and its place as one number, the function
// + 1 (from bit 44), the file + 1 (from bit 32) and the line.  Returns
// their number.
fn rt_prof_rows(tab: i64, rows: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let a: i64 = 0
    let w: i64 = 0
    let z: i64 = 0
    let f: i64 = 0
    let fi: i64 = 0
    let l: i64 = 0
    let cur: i64 = 0
    mut cur = __os_alloc(4096)
    __mem_store(cur, tab + rt_crash_u32(tab + 28))
    mut n = rt_crash_u32(tab + 16)
    mut i = 0
    while i < n {
        mut a = a + rt_crash_uleb(cur)
        mut w = rt_crash_uleb(cur)
        mut z = w >> 1
        if (z & 1) == 0 {
            mut l = l + (z >> 1)
        } else {
            mut l = l - (z >> 1) - 1
        }
        if (w & 1) == 1 {
            mut f = rt_crash_uleb(cur)
            mut fi = rt_crash_uleb(cur)
        }
        __mem_store(rows + i * 16, a)
        __mem_store(rows + i * 16 + 8, (f << 44) | ((fi & 4095) << 32) | (l & 4294967295))
        mut i = i + 1
    }
    mut r = n
}

// The row among the n of rows that holds the code offset off: the last
// one that starts at or before it, -1 when off lies before the first.
fn rt_prof_row(rows: i64, n: i64, off: i64) (r: i64)
{
    let lo: i64 = 0
    let hi: i64 = 0
    let mid: i64 = 0
    mut r = 0 - 1
    mut lo = 0
    mut hi = n - 1
    while lo <= hi {
        mut mid = (lo + hi) / 2
        if __mem_load(rows + mid * 16) <= off {
            mut r = mid
            mut lo = mid + 1
        } else {
            mut hi = mid - 1
        }
    }
}

// "    NN.N%  " for c of total into buf at pos.
fn rt_prof_share(buf: i64, pos: i64, c: i64, total: i64) (r: i64)
{
    let p: i64 = 0
    mut p = (c * 2000 + total) / (2 * total)
    mut r = rt_crash_put(buf, pos, 538976288, 4)
    if p < 100 {
        mut r = rt_crash_put(buf, r, 32, 1)
    }
    if p < 1000 {
        mut r = rt_crash_put(buf, r, 32, 1)
    }
    mut r = rt_crash_num(buf, r, p / 10)
    mut r = rt_crash_put(buf, r, 46, 1)
    mut r = rt_crash_num(buf, r, p % 10)
    mut r = rt_crash_put(buf, r, 2105381, 3)
}

// The place among the n counts at cnt (8 bytes each) that is the
// largest, -1 when none is above 0.
fn rt_prof_top(cnt: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    let best: i64 = 0
    mut r = 0 - 1
    mut best = 0
    mut i = 0
    while i < n {
        if __mem_load(cnt + i * 8) > best {
            mut best = __mem_load(cnt + i * 8)
            mut r = i
        }
        mut i = i + 1
    }
}

fn rt_prof_report(info: i64) (r: i64)
{
    let buf: i64 = 0
    let tab: i64 = 0
    let base: i64 = 0
    let size: i64 = 0
    let total: i64 = 0
    let n: i64 = 0
    let out: i64 = 0
    let pos: i64 = 0
    let nr: i64 = 0
    let nf: i64 = 0
    let rows: i64 = 0
    let rc: i64 = 0
    let fc: i64 = 0
    let ix: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let off: i64 = 0
    let key: i64 = 0
    let other: i64 = 0
    let shown: i64 = 0
    let c: i64 = 0
    let res: i64 = 0
    mut buf = __mem_load(info)
    mut tab = __mem_load(info + 8)
    mut size = rt_crash_u32(tab + 4)
    mut base = tab - size
    mut total = __mem_load(buf)
    mut n = total
    if n > __mem_load(buf + 8) {
        mut n = __mem_load(buf + 8)
    }
    mut out = __os_alloc(65536)
    mut pos = rt_prof_msg(out, 0, 1)
    mut pos = rt_crash_num(out, pos, n)
    mut pos = rt_prof_msg(out, pos, 2)
    // the processor time of the program, its own and the kernel's for
    // it: two times of seconds and microseconds (os_rusage), here in
    // hundredths of a second
    mut rows = __os_alloc(4096)
    mut res = __os_rusage(rows)
    mut c = (__mem_load(rows) + __mem_load(rows + 16)) * 100 + ((__mem_load(rows + 8) & 4294967295) + (__mem_load(rows + 24) & 4294967295)) / 10000
    mut pos = rt_crash_num(out, pos, c / 100)
    mut pos = rt_crash_put(out, pos, 46, 1)
    mut pos = rt_crash_num(out, pos, (c / 10) % 10)
    mut pos = rt_crash_num(out, pos, c % 10)
    mut pos = rt_prof_msg(out, pos, 9)
    if total > n {
        mut pos = rt_crash_put(out, pos, 8236, 2)
        mut pos = rt_crash_num(out, pos, total - n)
        mut pos = rt_prof_msg(out, pos, 7)
    }
    mut pos = rt_crash_put(out, pos, 10, 1)
    if n > 0 {
        // every sample to its row and its function
        mut nr = rt_crash_u32(tab + 16)
        mut nf = rt_crash_u32(tab + 8)
        mut rows = __os_alloc(nr * 16 + 16)
        mut rc = __os_alloc(nr * 8 + 8)
        mut fc = __os_alloc(nf * 8 + 8)
        mut ix = __os_alloc(n * 8 + 8)
        mut nr = rt_prof_rows(tab, rows)
        mut other = 0
        mut m = 0
        mut i = 0
        while i < n {
            mut off = __mem_load(buf + 16 + i * 8) - base
            mut k = 0 - 1
            if off >= 0 && off < size {
                mut k = rt_prof_row(rows, nr, off)
            }
            if k >= 0 {
                if (__mem_load(rows + k * 16 + 8) >> 44) == 0 { mut k = 0 - 1 }
            }
            if k < 0 {
                mut other = other + 1
            } else {
                if __mem_load(rc + k * 8) == 0 {
                    __mem_store(ix + m * 8, k)
                    mut m = m + 1
                }
                __mem_store(rc + k * 8, __mem_load(rc + k * 8) + 1)
                mut j = (__mem_load(rows + k * 16 + 8) >> 44) - 1
                __mem_store(fc + j * 8, __mem_load(fc + j * 8) + 1)
            }
            mut i = i + 1
        }
        // by function: the largest first, down to half a percent
        mut pos = rt_prof_msg(out, pos, 3)
        mut shown = 0
        mut k = rt_prof_top(fc, nf)
        while k >= 0 && shown < 20 && pos < 60000 {
            mut c = __mem_load(fc + k * 8)
            if c > other && c * 200 >= n {
                mut pos = rt_prof_share(out, pos, c, n)
                mut pos = rt_crash_cstr(out, pos, rt_crash_fn(tab, k, 0))
                mut pos = rt_crash_put(out, pos, 10, 1)
                __mem_store(fc + k * 8, 0)
                mut shown = shown + 1
                mut k = rt_prof_top(fc, nf)
            } else if other > 0 && other * 200 >= n {
                mut pos = rt_prof_share(out, pos, other, n)
                mut pos = rt_prof_msg(out, pos, 6)
                mut pos = rt_crash_put(out, pos, 10, 1)
                mut other = 0
            } else {
                mut k = 0 - 1
            }
        }
        if other > 0 && other * 200 >= n {
            mut pos = rt_prof_share(out, pos, other, n)
            mut pos = rt_prof_msg(out, pos, 6)
            mut pos = rt_crash_put(out, pos, 10, 1)
        }
        // by line: the rows of one line (of one function) together.
        // The counts of the rows with samples go to fc, which is free
        // now, by their place in ix.
        mut i = 0
        while i < m {
            mut k = __mem_load(ix + i * 8)
            __mem_store(ix + i * 8, __mem_load(rows + k * 16 + 8))
            __mem_store(rows + i * 16, __mem_load(rc + k * 8))
            mut i = i + 1
        }
        // (rows + i * 16 now has the count of entry i, ix its place)
        mut i = 0
        while i < m {
            mut key = __mem_load(ix + i * 8)
            mut j = 0
            while j < i {
                if __mem_load(ix + j * 8) == key && __mem_load(rows + j * 16) > 0 {
                    __mem_store(rows + j * 16, __mem_load(rows + j * 16) + __mem_load(rows + i * 16))
                    __mem_store(rows + i * 16, 0)
                    mut j = i
                }
                mut j = j + 1
            }
            mut i = i + 1
        }
        mut pos = rt_prof_msg(out, pos, 4)
        mut shown = 0
        mut k = 0
        while k >= 0 && shown < 40 && pos < 60000 {
            // the largest count that is left
            mut k = 0 - 1
            mut c = 0
            mut i = 0
            while i < m {
                if __mem_load(rows + i * 16) > c {
                    mut c = __mem_load(rows + i * 16)
                    mut k = i
                }
                mut i = i + 1
            }
            if k >= 0 {
                if c * 200 < n {
                    mut k = 0 - 1
                } else {
                    mut key = __mem_load(ix + k * 8)
                    mut pos = rt_prof_share(out, pos, c, n)
                    if ((key >> 32) & 4095) > 0 && (key & 4294967295) > 0 {
                        mut pos = rt_crash_cstr(out, pos, rt_crash_file(tab, ((key >> 32) & 4095) - 1))
                        mut pos = rt_crash_put(out, pos, 58, 1)
                        mut pos = rt_crash_num(out, pos, key & 4294967295)
                    } else {
                        mut pos = rt_prof_msg(out, pos, 8)
                    }
                    mut pos = rt_prof_msg(out, pos, 5)
                    mut pos = rt_crash_cstr(out, pos, rt_crash_fn(tab, (key >> 44) - 1, 0))
                    mut pos = rt_crash_put(out, pos, 10, 1)
                    __mem_store(rows + k * 16, 0)
                    mut shown = shown + 1
                }
            }
        }
        if __mem_load(info + 16) == 2 {
            mut pos = rt_prof_places(info, out, pos, n)
        }
    }
    mut res = __os_write(2, out, pos)
    mut r = 0
}

// The third part of the report (dfvm-as --profile=instructions): the
// samples by their instruction, the largest first, down to a fifth of a
// percent and at most 60: "NAME+0xOFFSET, FILE:LINE", the function and
// the offset in its code.  Into out at pos; returns the position behind
// it.  The samples are counted in a table of pairs (the code offset + 1,
// the count) with a place by the offset.
fn rt_prof_places(info: i64, out: i64, pos: i64, n: i64) (r: i64)
{
    let buf: i64 = 0
    let tab: i64 = 0
    let base: i64 = 0
    let size: i64 = 0
    let cap: i64 = 0
    let ht: i64 = 0
    let rows: i64 = 0
    let nr: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let c: i64 = 0
    let off: i64 = 0
    let key: i64 = 0
    let shown: i64 = 0
    mut buf = __mem_load(info)
    mut tab = __mem_load(info + 8)
    mut size = rt_crash_u32(tab + 4)
    mut base = tab - size
    mut cap = 1024
    while cap < n * 2 {
        mut cap = cap * 2
    }
    mut ht = __os_alloc(cap * 16)
    mut i = 0
    while i < n {
        mut off = __mem_load(buf + 16 + i * 8) - base
        if off >= 0 && off < size {
            mut j = ((off * 2654435761) >> 12) & (cap - 1)
            while __mem_load(ht + j * 16) != 0 && __mem_load(ht + j * 16) != off + 1 {
                mut j = (j + 1) & (cap - 1)
            }
            __mem_store(ht + j * 16, off + 1)
            __mem_store(ht + j * 16 + 8, __mem_load(ht + j * 16 + 8) + 1)
        }
        mut i = i + 1
    }
    mut nr = rt_crash_u32(tab + 16)
    mut rows = __os_alloc(nr * 16 + 16)
    mut nr = rt_prof_rows(tab, rows)
    mut r = rt_prof_msg(out, pos, 10)
    mut shown = 0
    mut j = 0
    while j >= 0 && shown < 60 && r < 60000 {
        // the largest count that is left
        mut j = 0 - 1
        mut c = 0
        mut i = 0
        while i < cap {
            if __mem_load(ht + i * 16 + 8) > c {
                mut c = __mem_load(ht + i * 16 + 8)
                mut j = i
            }
            mut i = i + 1
        }
        if j >= 0 {
            mut off = __mem_load(ht + j * 16) - 1
            __mem_store(ht + j * 16 + 8, 0)
            mut k = rt_prof_row(rows, nr, off)
            mut key = 0
            if k >= 0 {
                mut key = __mem_load(rows + k * 16 + 8)
            }
            if c * 500 < n {
                mut j = 0 - 1
            } else if (key >> 44) != 0 {
                mut r = rt_prof_share(out, r, c, n)
                mut r = rt_crash_cstr(out, r, rt_crash_fn(tab, (key >> 44) - 1, 0))
                mut r = rt_crash_put(out, r, 43, 1)
                mut r = rt_crash_hex(out, r, off - rt_crash_fn(tab, (key >> 44) - 1, 2))
                mut r = rt_crash_put(out, r, 8236, 2)
                if ((key >> 32) & 4095) > 0 && (key & 4294967295) > 0 {
                    mut r = rt_crash_cstr(out, r, rt_crash_file(tab, ((key >> 32) & 4095) - 1))
                    mut r = rt_crash_put(out, r, 58, 1)
                    mut r = rt_crash_num(out, r, key & 4294967295)
                } else {
                    mut r = rt_prof_msg(out, r, 8)
                }
                mut r = rt_crash_put(out, r, 10, 1)
                mut shown = shown + 1
            }
        }
    }
}

// === The web ===
//
// These functions belong to WebAssembly modules only (dfvm-as
// --target=web).  A module has one memory, which starts with the data of
// the program and grows at its end by pages of 64 KiB (__mem_grow), and
// its host has no print routine.  So memory comes from an allocator here,
// and the print builtins write through os_write.
//
// The data of the runtime (__rt_data()) is larger in a module, 1024
// bytes, and the part behind the first 256 belongs to these functions:
//   +256  the number of function values of the module (N)
//   +280  the first free range of whole pages, 0 for none
//   +704  32 bytes to write a number in
//   +1024 for the function values 0 to N, 8 bytes each: the size of the
//         frame when the function is a coroutine, else 0
//
// alloc and release are those of machine code (see "The heap"): pieces of
// up to 32768 bytes come from the heap, larger ones are whole pages.  The
// pages come from os_alloc, which gives the memory of the module in steps
// of 64 KiB, and go back with os_release; the free ranges lie in a list in
// the order of their addresses, each with the address of the next one at
// +0 and its bytes at +8, and neighbours are joined.

// n bytes of zeros (a multiple of 64 KiB): the first free range that is
// large enough, or new memory at the end.  -12 (no memory) when the host
// gives no more.
fn rt_web_pages(n: i64) (r: i64)
{
    let link: i64 = 0
    let p: i64 = 0
    let q: i64 = 0
    let have: i64 = 0
    let res: i64 = 0
    mut res = 0
    mut link = __rt_data() + 280
    mut p = __mem_load(link)
    while p != 0 {
        mut have = __mem_load(p + 8)
        if have >= n {
            if have == n {
                __mem_store(link, __mem_load(p))
            } else {
                mut q = p + n
                __mem_store(q, __mem_load(p))
                __mem_store(q + 8, have - n)
                __mem_store(link, q)
            }
            mut q = rt_heap_zero(p, n)
            mut res = p
            mut p = 0
        } else {
            mut link = p
            mut p = __mem_load(p)
        }
    }
    if res == 0 {
        mut p = __mem_grow(n / 65536)
        if p < 0 {
            mut res = 0 - 12
        } else {
            mut res = p * 65536
        }
    }
    mut r = res
}

// The builtin os_alloc: n bytes of zeros, whole pages of the module
// (n rounded up to 64 KiB), or a negative number.
fn rt_web_os_alloc(n: i64) (r: i64)
{
    if n <= 0 {
        mut r = 0 - 22
    } else {
        mut r = rt_web_pages((n + 65535) / 65536 * 65536)
    }
}

// The builtin os_release: the pages of the n bytes at p, which
// os_alloc(n) gave, are free again.  0, or a negative number when p is no
// such address.
fn rt_web_os_release(p: i64, n: i64) (r: i64)
{
    let d: i64 = 0
    let k: i64 = 0
    let size: i64 = 0
    let prev: i64 = 0
    let q: i64 = 0
    let more: i64 = 0
    mut d = __rt_data()
    if (p < 4096) | (n <= 0) | ((p & 65535) != 0) {
        mut r = 0 - 22
    } else {
        mut size = (n + 65535) / 65536 * 65536
        // the free ranges before and behind p
        mut prev = 0
        mut q = __mem_load(d + 280)
        mut more = 1
        while more == 1 {
            mut more = 0
            if q != 0 {
                if q < p {
                    mut prev = q
                    mut q = __mem_load(q)
                    mut more = 1
                }
            }
        }
        if q != 0 {
            if p + size == q {
                mut size = size + __mem_load(q + 8)
                mut q = __mem_load(q)
            }
        }
        mut k = 0
        if prev != 0 {
            if prev + __mem_load(prev + 8) == p {
                mut k = 1
            }
        }
        if k == 1 {
            __mem_store(prev + 8, __mem_load(prev + 8) + size)
            __mem_store(prev, q)
        } else {
            __mem_store(p, q)
            __mem_store(p + 8, size)
            if prev != 0 {
                __mem_store(prev, p)
            } else {
                __mem_store(d + 280, p)
            }
        }
        mut r = 0
    }
}

// Write the number v in decimal, and a line end when nl is 1.
fn rt_web_put_num(v: i64, nl: i64) (r: i64)
{
    let end: i64 = 0
    let p: i64 = 0
    let n: i64 = 0
    let q: i64 = 0
    mut end = __rt_data() + 736
    mut p = end
    if nl == 1 {
        mut p = p - 1
        __byte_store(p, 0, '\n')
    }
    // on the negative side, which has the most negative number as well
    mut n = v
    if v > 0 {
        mut n = 0 - v
    }
    mut q = n / 10
    mut p = p - 1
    __byte_store(p, 0, 48 + q * 10 - n)
    mut n = q
    while n != 0 {
        mut q = n / 10
        mut p = p - 1
        __byte_store(p, 0, 48 + q * 10 - n)
        mut n = q
    }
    if v < 0 {
        mut p = p - 1
        __byte_store(p, 0, '-')
    }
    mut p = __os_write(1, p, end - p)
    mut r = 0
}

// Write the string s, and a line end when nl is 1.
fn rt_web_put_str(s: i64, nl: i64) (r: i64)
{
    let n: i64 = 0
    mut n = 0
    while __byte_load(s, n) != 0 {
        mut n = n + 1
    }
    if n > 0 {
        mut n = __os_write(1, s, n)
    }
    if nl == 1 {
        mut n = __rt_data() + 735
        __byte_store(n, 0, '\n')
        mut n = __os_write(1, n, 1)
    }
    mut r = 0
}

// The print builtins.
fn rt_web_println_i64(v: i64) (r: i64)
{
    mut r = rt_web_put_num(v, 1)
}

fn rt_web_print_i64(v: i64) (r: i64)
{
    mut r = rt_web_put_num(v, 0)
}

fn rt_web_println_str(s: i64) (r: i64)
{
    mut r = rt_web_put_str(s, 1)
}

fn rt_web_print_str(s: i64) (r: i64)
{
    mut r = rt_web_put_str(s, 0)
}

// The builtin str_eq: 1 when the strings a and b are the same, else 0.
// 0, the address of no string, is the same as 0 only.
fn rt_web_str_eq(a: i64, b: i64) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let res: i64 = 0
    mut i = 0
    mut c = 1
    mut res = 1
    if a == b { mut c = 0 }
    if c == 1 && (a == 0 || b == 0) {
        mut res = 0
        mut c = 0
    }
    while c != 0 {
        mut c = __byte_load(a, i)
        if c != __byte_load(b, i) {
            mut res = 0
            mut c = 0
        }
        mut i = i + 1
    }
    mut r = res
}

// The builtin os_map_file: a module cannot map a file, so this is new
// memory with the first size bytes of the file.
fn rt_web_os_map_file(fd: i64, size: i64) (r: i64)
{
    let p: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    mut p = rt_web_os_alloc(size)
    mut k = 0
    if p > 0 {
        mut k = __os_seek(fd, 0, 0)
        mut k = 1
        mut n = 0
        while k > 0 {
            mut k = __os_read(fd, p + n, size - n)
            if k > 0 {
                mut n = n + k
            }
            if n >= size {
                mut k = 0
            }
        }
        if k < 0 {
            mut n = rt_web_os_release(p, size)
            mut p = k
        }
    }
    mut r = p
}

// A new coroutine for the function value f with n arguments, which the
// code of coro_create stores behind this call: its frame, or 0 when f is
// not a coroutine or has fewer parameters than n.
fn rt_web_coro_create(f: i64, n: i64) (r: i64)
{
    let d: i64 = 0
    let size: i64 = 0
    let c: i64 = 0
    mut d = __rt_data()
    mut c = 0
    if (f > 0) & (f <= __mem_load(d + 256)) {
        mut size = __mem_load(d + 1024 + f * 8)
        if size > 0 {
            if 72 + n * 8 + 136 <= size {
                mut c = rt_alloc(size)
                if c > 0 {
                    __mem_store(c + CO_CODE, f)
                } else {
                    mut c = 0
                }
            }
        }
    }
    mut r = c
}

// 1 when the coroutine c stopped because of a channel that is still full
// or still empty (or not empty yet), or in a select without a time none
// of whose arms can go: to resume it would change nothing.
fn rt_web_stuck(c: i64) (r: i64)
{
    let kind: i64 = 0
    let ch: i64 = 0
    let s: i64 = 0
    let i: i64 = 0
    let a: i64 = 0
    mut kind = __mem_load(c + CO_WAIT)
    mut r = 0
    if kind == 6 {
        mut s = __mem_load(c + CO_WAIT_FOR)
        if (__mem_load(s + SEL_FLAGS) & 2) == 0 {
            mut r = 1
            while i < __mem_load(s) {
                mut a = s + SEL_ARMS + i * 24
                mut ch = __mem_load(a)
                if __mem_load(ch + CH_CLOSED) == 0 {
                    if __mem_load(a + ARM_KIND) == 1 {
                        if __mem_load(ch + CH_COUNT) > 0 { mut r = 0 }
                    } else if __mem_load(ch + CH_COUNT) < __mem_load(ch) {
                        mut r = 0
                    }
                } else if __mem_load(a + ARM_KIND) == 1 {
                    if __mem_load(ch + CH_COUNT) > 0 { mut r = 0 }
                }
                mut i = i + 1
            }
        }
    }
    if (kind == 1) | (kind == 2) | (kind == 4) {
        mut ch = __mem_load(c + CO_WAIT_FOR)
        if __mem_load(ch + CH_CLOSED) == 0 {
            if kind == 1 {
                if __mem_load(ch + CH_COUNT) >= __mem_load(ch) { mut r = 1 }
            }
            if kind == 2 {
                if __mem_load(ch + CH_COUNT) == 0 { mut r = 1 }
            }
            if kind == 4 {
                if __mem_load(ch + CH_COUNT) > 0 { mut r = 1 }
            }
        }
    }
}

// The builtin sched_run: as on one thread elsewhere, but it also returns
// when every coroutine waits for a channel.  Nothing else runs meanwhile
// that could let one go on: the host may, by a call into the program
// that sends a value, and then calls sched_run again.  The result is how
// many coroutines have not finished.
fn rt_web_sched_run(q: i64) (r: i64)
{
    let c: i64 = 0
    let res: i64 = 0
    let waiting: i64 = 0    // coroutines in a row that cannot go on
    mut waiting = 0
    while (__mem_load(q) > 0) & (waiting <= __mem_load(q + SC_QUEUE_COUNT)) {
        mut c = rt_sched_pop(q + SC_QUEUE)
        if c == 0 {
            __mem_store(q, 0)
        } else {
            if rt_web_stuck(c) == 1 {
                mut waiting = waiting + 1
            } else {
                mut waiting = 0
                if __mem_load(c + CO_DONE) == 0 {
                    mut res = __coro_switch(c)
                }
            }
            if __mem_load(c + CO_DONE) != 0 {
                mut res = rt_sched_ended(q, c)
                __mem_store(q, __mem_load(q) - 1)
            } else {
                mut res = rt_sched_push(q + SC_QUEUE, c)
            }
        }
    }
    // as a run that ended because every coroutine waits (+96)
    mut res = 0
    if __mem_load(q) > 0 { mut res = 1 }
    __mem_store(q + SC_STUCK, res)
    mut r = __mem_load(q)
}
