// Runtime of DFVM machine code
//
// The builtins of the DFVM that are written in alang instead of machine
// code: the string builtins.  The DFVM assembler (dfvm_as.al) carries the
// DFVM assembly of this file and adds it to a program that calls one of
// them, in an object file or run from memory.  The bytecode interpreters
// have these builtins themselves and do not use this file.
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
