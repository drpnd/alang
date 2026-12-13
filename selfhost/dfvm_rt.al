// Runtime of DFVM machine code
//
// The builtins of the DFVM that are written in alang instead of machine
// code: float literals and printing, the string builtins, the channels,
// the region and slab allocators, the coroutines and the scheduler.  The DFVM assembler
// (dfvm_as.al) carries the DFVM assembly of this file and adds it to a
// program that calls one of them, in an object file or run from memory.
// The bytecode interpreters have these builtins themselves and do not use
// this file.
//
// After a change here run selfhost/dfvm_rt_embed.sh, which compiles this
// file to DFVM assembly and writes it into dfvm_as.al.  A function rt_NAME
// here becomes @rt.NAME there, a name no alang program can define, and
// implements the builtin NAME.
//
// Strings are addresses of bytes that end with a zero byte.  New strings
// get their memory from the kernel (__malloc, the builtin alloc) and are
// never given back.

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

// The number of bytes before the zero byte.
fn rt_str_len(s: i64) (r: i64)
{
    mut r = 0
    while __byte_load(s, r) != 0 {
        mut r = r + 1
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
    mut p = __malloc(la + lb + 1)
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
fn rt_str_fmt_int(v: i64) (r: i64)
{
    let buf: i64 = 0
    let pos: i64 = 0
    let n: i64 = 0
    mut buf = __malloc(32)
    mut pos = 30
    mut n = v
    if n > 0 {
        mut n = 0 - n
    }
    if n == 0 {
        __byte_store(buf, pos, 48)
        mut pos = pos - 1
    }
    while n != 0 {
        __byte_store(buf, pos, 48 - (n % 10))
        mut pos = pos - 1
        mut n = n / 10
    }
    if v < 0 {
        __byte_store(buf, pos, 45)
        mut pos = pos - 1
    }
    mut r = buf + pos + 1
}

// Channels.  A channel is a ring of 8-byte values in memory: the
// capacity, the place of the next value to write (head), the place of
// the next value to read (tail), the number of values waiting, and from
// offset 32 one slot for every value the channel can hold.

// A new, empty channel that holds up to cap values.
fn rt_chan_create(cap: i64) (r: i64)
{
    let c: i64 = 0
    mut c = __malloc(32 + cap * 8)
    __mem_store(c, cap)
    mut r = c
}

// Put v into the channel c.  1, or 0 when the channel is full.
fn rt_chan_send(c: i64, v: i64) (r: i64)
{
    let cap: i64 = 0
    let head: i64 = 0
    let done: i64 = 0
    mut done = 0
    mut cap = __mem_load(c)
    if __mem_load(c + 24) < cap {
        mut head = __mem_load(c + 8)
        __mem_store(c + 32 + head * 8, v)
        mut head = head + 1
        if head >= cap {
            mut head = 0
        }
        __mem_store(c + 8, head)
        __mem_store(c + 24, __mem_load(c + 24) + 1)
        mut done = 1
    }
    mut r = done
}

// Take the oldest value out of the channel c.  0 when it is empty.
fn rt_chan_recv(c: i64) (r: i64)
{
    let tail: i64 = 0
    let v: i64 = 0
    mut v = 0
    if __mem_load(c + 24) != 0 {
        mut tail = __mem_load(c + 16)
        mut v = __mem_load(c + 32 + tail * 8)
        mut tail = tail + 1
        if tail >= __mem_load(c) {
            mut tail = 0
        }
        __mem_store(c + 16, tail)
        __mem_store(c + 24, __mem_load(c + 24) - 1)
    }
    mut r = v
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
// compiler (bootstrap/runtime.c).  alloc gives 0 or an error number when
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

// Coroutines.  A coroutine runs on a stack of its own, in 128 KiB of
// memory from the kernel.  The first bytes of that memory describe it:
//
//   +0   the stack pointer of the side that is not running: of the
//        coroutine while it waits, of its resumer while it runs
//   +8   the value handed over by the last yield, or the result
//   +16  1 when the coroutine has finished
//   +24  the function of the coroutine
//   +32  the port of its last __yield_to
//
// The stack grows down from the end of the memory.  Two builtins that
// exist in machine code only do what alang cannot say:
// __coro_switch(c) saves the registers of the running side on its stack,
// exchanges the stack pointer with the one at c + 0 and continues the
// other side; __coro_self() is the coroutine that is running, 0 outside
// of every coroutine.  yield and the end of a coroutine are machine code
// too (dfvm_as.al): they store the value at +8 and switch.

// A new coroutine.  The builtin coro_create is machine code that calls
// this function with: top, the address of the last argument on the stack
// of the caller (the function lies above the n arguments); n; slot, the
// bytes one value takes on the stack; start, the address where a new
// coroutine begins to run.  A waiting coroutine has four saved registers
// at its stack pointer, the coroutine register first and the address to
// continue at last.  A new coroutine gets the same picture, with its
// arguments above it, where a called function expects them.
fn rt_coro_create(top: i64, n: i64, slot: i64, start: i64) (r: i64)
{
    let c: i64 = 0
    let sp: i64 = 0
    let i: i64 = 0
    mut c = __malloc(131072)
    mut sp = c + 131072 - n * slot
    mut i = 0
    while i < n {
        __mem_store(sp + i * slot, __mem_load(top + i * slot))
        mut i = i + 1
    }
    mut sp = sp - 32
    __mem_store(sp, c)
    __mem_store(sp + 24, start)
    __mem_store(c, sp)
    __mem_store(c + 24, __mem_load(top + n * slot))
    mut r = c
}

// Let the coroutine c run until its next yield.  The value it yields, or
// its result when it finishes; 0 for a coroutine that finished earlier.
fn rt_coro_resume(c: i64) (r: i64)
{
    mut r = 0
    if __mem_load(c + 16) == 0 {
        __coro_switch(c)
        mut r = __mem_load(c + 8)
    }
}

// 1 when the coroutine c has finished.
fn rt_coro_done(c: i64) (r: i64)
{
    mut r = __mem_load(c + 16)
}

// Yield v on the port given: like yield, and the resumer can ask for the
// port with coro_port.  Outside of a coroutine nothing happens.
fn rt_yield_to(port: i64, v: i64) (r: i64)
{
    let me: i64 = 0
    mut me = __coro_self()
    if me != 0 {
        __mem_store(me + 32, port)
        __mem_store(me + 8, v)
        __coro_switch(me)
    }
    mut r = v
}

// The port of the last __yield_to of the coroutine c.
fn rt_coro_port(c: i64) (r: i64)
{
    mut r = __mem_load(c + 32)
}

// The scheduler: a list of up to 64 coroutines, which sched_run resumes
// in turn until all of them have finished.  +0 the number of coroutines
// that have not finished, +8 the number of places taken, +16 the place
// to look at next, and from +24 the places.
fn rt_sched_create() (r: i64)
{
    mut r = __malloc(4096)
}

// Add the coroutine c to the scheduler q.
fn rt_sched_spawn(q: i64, c: i64) (r: i64)
{
    let place: i64 = 0
    mut place = __mem_load(q + 8)
    __mem_store(q + 24 + place * 8, c)
    __mem_store(q + 8, place + 1)
    __mem_store(q, __mem_load(q) + 1)
    mut r = 0
}

// Resume the coroutines of the scheduler q in turn until all have
// finished.
fn rt_sched_run(q: i64) (r: i64)
{
    let place: i64 = 0
    let c: i64 = 0
    let v: i64 = 0
    while __mem_load(q) > 0 {
        mut place = __mem_load(q + 16)
        mut c = __mem_load(q + 24 + place * 8)
        if c != 0 {
            mut v = rt_coro_resume(c)
            if __mem_load(c + 16) == 1 {
                __mem_store(q + 24 + place * 8, 0)
                __mem_store(q, __mem_load(q) - 1)
            }
        }
        mut place = place + 1
        if place >= 64 {
            mut place = 0
        }
        __mem_store(q + 16, place)
    }
    mut r = 0
}

// Put v into the channel c.  In a coroutine a full channel makes the
// coroutine yield 0 and try again when it is resumed.  Outside of a
// coroutine nobody could make room: the result is 0, as for chan_send.
fn rt_chan_send_b(c: i64, v: i64) (r: i64)
{
    let me: i64 = 0
    let sent: i64 = 0
    let wait: i64 = 0
    mut me = __coro_self()
    mut sent = rt_chan_send(c, v)
    mut wait = 0
    if sent == 0 {
        if me != 0 {
            mut wait = 1
        }
    }
    while wait == 1 {
        __mem_store(me + 8, 0)
        __coro_switch(me)
        mut sent = rt_chan_send(c, v)
        if sent != 0 {
            mut wait = 0
        }
    }
    mut r = sent
}

// Take the oldest value out of the channel c.  In a coroutine an empty
// channel makes the coroutine yield 0 and try again when it is resumed.
// Outside of a coroutine the result is 0, as for chan_recv.
fn rt_chan_recv_b(c: i64) (r: i64)
{
    let me: i64 = 0
    let wait: i64 = 0
    mut me = __coro_self()
    mut wait = 0
    if __mem_load(c + 24) == 0 {
        if me != 0 {
            mut wait = 1
        }
    }
    while wait == 1 {
        __mem_store(me + 8, 0)
        __coro_switch(me)
        if __mem_load(c + 24) != 0 {
            mut wait = 0
        }
    }
    mut r = rt_chan_recv(c)
}
