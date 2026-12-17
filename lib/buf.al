// lib/buf.al: byte buffers that grow.
//
// A buffer is three words at an address b that the caller owns (a
// record of its own, or three words inside a bigger record): the address
// of the bytes, how many are used, how many fit.  The bytes come from the
// kernel (__malloc) and are given back by buf_free; a buffer that is full
// gets twice the room (a new block, the bytes copied, the old block given
// back).  Every function that adds bytes gives 1, or 0 when the kernel
// had no memory (then nothing was added).
//
//   let b: i64 = __malloc(24)
//   let ok: i64 = buf_init(b, 4096)
//   mut ok = buf_str(b, "tokens: ")
//   mut ok = buf_num(b, 42)
//   let t: [u8] = buf_view(b)          // the 10 bytes so far
//   mut ok = buf_free(b)
//
// Import it as import "lib/buf.al" (from the top of the repository, as
// every import names a path from the directory the compiler runs in).

// A new buffer at b with room for cap bytes; 1, or 0 without memory.
fn buf_init(b: i64, cap: i64) (r: i64) {
    let p: i64 = 0
    let n: i64 = cap
    if n < 64 {
        mut n = 64
    }
    mut p = __malloc(n)
    __mem_store(b + 8, 0)
    mut r = 1
    if p < 4096 {
        __mem_store(b, 0)
        __mem_store(b + 16, 0)
        mut r = 0
    } else {
        __mem_store(b, p)
        __mem_store(b + 16, n)
    }
}

// Give the bytes of b back; b is empty afterwards.
fn buf_free(b: i64) (r: i64) {
    mut r = 0
    if __mem_load(b + 16) > 0 {
        mut r = __release(__mem_load(b), __mem_load(b + 16))
    }
    __mem_store(b, 0)
    __mem_store(b + 8, 0)
    __mem_store(b + 16, 0)
    mut r = 0
}

fn buf_ptr(b: i64) (r: i64) {
    mut r = __mem_load(b)
}

fn buf_len(b: i64) (r: i64) {
    mut r = __mem_load(b + 8)
}

// The bytes used, as a slice (valid until the buffer grows).
fn buf_view(b: i64) (r: [u8]) {
    mut r = view([u8], __mem_load(b), __mem_load(b + 8))
}

// Copy n bytes from address s to address d (the two do not overlap, or
// d is below s): eight at a time, then the rest.
fn buf_copy(d: i64, s: string, n: i64) (r: i64) {
    let i: i64 = 0
    while i + 8 <= n {
        __mem_store(d + i, __mem_load(s + i))
        mut i = i + 8
    }
    while i < n {
        __byte_store(d, i, __byte_load(s, i))
        mut i = i + 1
    }
    mut r = n
}

// Room for n more bytes; 1, or 0 when the kernel had no memory.
fn buf_room(b: i64, n: i64) (r: i64) {
    let len: i64 = __mem_load(b + 8)
    let cap: i64 = __mem_load(b + 16)
    let p: i64 = 0
    mut r = 1
    if len + n > cap {
        let nc: i64 = cap * 2
        if nc < 64 {
            mut nc = 64
        }
        while nc < len + n {
            mut nc = nc * 2
        }
        mut p = __malloc(nc)
        if p < 4096 {
            mut r = 0
        } else {
            if len > 0 {
                mut r = buf_copy(p, __mem_load(b), len)
            }
            if cap > 0 {
                mut r = __release(__mem_load(b), cap)
            }
            __mem_store(b, p)
            __mem_store(b + 16, nc)
            mut r = 1
        }
    }
}

// n bytes from address p at the end.
fn buf_bytes(b: i64, p: string, n: i64) (r: i64) {
    mut r = 1
    if n > 0 {
        mut r = buf_room(b, n)
        if r == 1 {
            let len: i64 = __mem_load(b + 8)
            mut r = buf_copy(__mem_load(b) + len, p, n)
            __mem_store(b + 8, len + n)
            mut r = 1
        }
    }
}

fn buf_add(b: i64, t: [u8]) (r: i64) {
    mut r = buf_bytes(b, t.ptr, t.len)
}

fn buf_byte(b: i64, c: i64) (r: i64) {
    mut r = buf_room(b, 1)
    if r == 1 {
        let len: i64 = __mem_load(b + 8)
        __byte_store(__mem_load(b), len, c)
        __mem_store(b + 8, len + 1)
        mut r = 1
    }
}

// The bytes of a string that ends with a zero byte (not the zero byte).
fn buf_cstr_len(s: string) (r: i64) {
    mut r = 0
    while __byte_load(s, r) != 0 {
        mut r = r + 1
    }
}

fn buf_str(b: i64, s: string) (r: i64) {
    mut r = buf_bytes(b, s, buf_cstr_len(s))
}

// v in decimal, with "-" in front of a negative number.
fn buf_num(b: i64, v: i64) (r: i64) {
    let t: i64 = __alloca(32)
    let i: i64 = 31
    let n: i64 = v
    if n > 0 {
        mut n = 0 - n
    }
    if n == 0 {
        __byte_store(t, i, 48)
        mut i = i - 1
    }
    while n != 0 {
        __byte_store(t, i, 48 - n % 10)
        mut n = n / 10
        mut i = i - 1
    }
    if v < 0 {
        __byte_store(t, i, 45)
        mut i = i - 1
    }
    mut r = buf_bytes(b, t + i + 1, 31 - i)
}

// v in lower-case hexadecimal, at least digits digits (v >= 0).
fn buf_hex(b: i64, v: i64, digits: i64) (r: i64) {
    let t: i64 = __alloca(32)
    let i: i64 = 31
    let n: i64 = v
    let k: i64 = 0
    while n != 0 || k < digits {
        let d: i64 = n & 15
        if d < 10 {
            __byte_store(t, i, 48 + d)
        } else {
            __byte_store(t, i, 87 + d)
        }
        mut n = (n >> 4) & 1152921504606846975
        mut i = i - 1
        mut k = k + 1
    }
    mut r = buf_bytes(b, t + i + 1, 31 - i)
}

// Drop the first n bytes: the rest moves to the front.
fn buf_drop(b: i64, n: i64) (r: i64) {
    let len: i64 = __mem_load(b + 8)
    mut r = 0
    if n >= len {
        __mem_store(b + 8, 0)
    } else {
        if n > 0 {
            mut r = buf_copy(__mem_load(b), __mem_load(b) + n, len - n)
            __mem_store(b + 8, len - n)
        }
    }
    mut r = 0
}

// Keep the first n bytes.
fn buf_cut(b: i64, n: i64) (r: i64) {
    if n < __mem_load(b + 8) {
        __mem_store(b + 8, n)
    }
    mut r = 0
}

fn buf_clear(b: i64) (r: i64) {
    __mem_store(b + 8, 0)
    mut r = 0
}
