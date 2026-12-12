// Runtime of DFVM machine code
//
// The builtins of the DFVM that are written in alang instead of machine
// code: the string builtins and the channels.  The DFVM assembler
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
// never given back, as in the direct code generator.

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
// offset 32 one slot for every value the channel can hold.  This is the
// layout of the direct code generator.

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
