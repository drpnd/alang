// lib/buf.al: byte buffers that grow.
//
// The caller owns the struct Buf and gives its address: one of its own
// (make(Buf)), or a field of a bigger struct (&c.out).  The bytes come from
// the kernel (__malloc) and are given back by buf_free; a buffer that is
// full gets twice the room (a new block, the bytes copied, the old block
// given back).  A Buf of zeros is an empty buffer, and buf_init gives it
// room from the start.  Every function that adds bytes gives 1, or 0 when
// the kernel had no memory (then nothing was added).  buf_room(b, n)
// makes room for n more bytes in the same way; buf_need(b, n) does, or
// ends the program when there is no memory, for a caller that then writes
// to the memory of the buffer itself.
//
//   let b = make(Buf)
//   buf_init(b, 4096)
//   buf_str(b, "tokens: ")
//   buf_num(b, 42)
//   let t = buf_view(b)                // the 10 bytes so far
//   let ok = buf_format(b, " {n:>6} {x:.2}")
//   buf_free(b)                        // the bytes
//   free(b)                            // and the Buf
//
// buf_format(b, TEXT) is the compiler's: it writes the text of
// format(TEXT) (SYNTAX.md, "Formatting") here, with no string between,
// and gives 1, or 0 when there was no memory.  Its functions grow the
// bytes as buf_room does, so the fields of Buf stay as they are.
//
// Import it as import "lib/buf.al" (from the top of the repository, as
// every import names a path from the directory the compiler runs in).

struct Buf {
    ptr: i64,       // the address of the bytes
    len: i64,       // how many are used
    cap: i64        // how many fit
}

// A new buffer at b with room for cap bytes; 1, or 0 without memory.
fn buf_init(b: *Buf, cap: i64) (r: i64) {
    let n = cap
    if n < 64 {
        mut n = 64
    }
    let p = __malloc(n)
    mut r = 1
    if p < 4096 {
        mut p = 0
        mut n = 0
        mut r = 0
    }
    mut *b = Buf { ptr: p, len: 0, cap: n }
}

// Give the bytes of b back; b is empty afterwards.
fn buf_free(b: *Buf) (r: i64) {
    if b.cap > 0 {
        __release(b.ptr, b.cap)
    }
    mut *b = Buf { len: 0 }
    mut r = 0
}

fn buf_ptr(b: *Buf) (r: i64) {
    mut r = b.ptr
}

fn buf_len(b: *Buf) (r: i64) {
    mut r = b.len
}

// The bytes used, as a slice (valid until the buffer grows).
fn buf_view(b: *Buf) (r: [u8]) {
    mut r = view([u8], b.ptr, b.len)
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

// The most bytes of a buffer, 2^47: more than a machine has, and far
// below the sizes that wrap around when they are doubled.
const BUF_MOST = 0x800000000000

// Room for n more bytes; 1, or 0 when the kernel had no memory.  A count
// that no memory holds (a length that came from outside, read as it
// stood) is 0 at once: it used to double the size for ever, or, where the
// sum wrapped around, to say 1 with no room made.
fn buf_room(b: *Buf, n: i64) (r: i64) {
    mut r = 1
    if n > BUF_MOST - b.len {
        mut r = 0
    } else if b.len + n > b.cap {
        let cap = b.cap * 2
        if cap < 64 {
            mut cap = 64
        }
        while cap < b.len + n {
            mut cap = cap * 2
        }
        let p = __malloc(cap)
        if p < 4096 {
            mut r = 0
        } else {
            if b.len > 0 {
                buf_copy(p, b.ptr, b.len)
            }
            if b.cap > 0 {
                __release(b.ptr, b.cap)
            }
            mut b.ptr = p
            mut b.cap = cap
        }
    }
}

// Room for n more bytes, for a caller that writes them to the memory of
// the buffer itself (a read from a socket to buf_ptr(b) + buf_len(b)) and
// cannot go on without: 1, and when the kernel has no memory the program
// ends with status 101 and says so, as it does when make([T], n) gets no
// memory.  Writing behind a buffer that did not grow would be worse.
fn buf_need(b: *Buf, n: i64) (r: i64) {
    mut r = buf_room(b, n)
    if r == 0 {
        let text: string = "error: no memory for a buffer to grow\n"
        mut r = __os_write(2, text, __str_len(text))
        __os_exit(101)
    }
}

// n bytes from address p at the end.
fn buf_bytes(b: *Buf, p: string, n: i64) (r: i64) {
    mut r = 1
    if n > 0 {
        mut r = buf_room(b, n)
        if r == 1 {
            buf_copy(b.ptr + b.len, p, n)
            mut b.len += n
        }
    }
}

fn buf_add(b: *Buf, t: [u8]) (r: i64) {
    mut r = buf_bytes(b, t.ptr, t.len)
}

fn buf_byte(b: *Buf, c: i64) (r: i64) {
    mut r = buf_room(b, 1)
    if r == 1 {
        __byte_store(b.ptr, b.len, c)
        mut b.len += 1
    }
}

// The bytes of a string that ends with a zero byte (not the zero byte).
fn buf_cstr_len(s: string) (r: i64) {
    mut r = 0
    while __byte_load(s, r) != 0 {
        mut r = r + 1
    }
}

fn buf_str(b: *Buf, s: string) (r: i64) {
    mut r = buf_bytes(b, s, buf_cstr_len(s))
}

// v in decimal, with "-" in front of a negative number.
fn buf_num(b: *Buf, v: i64) (r: i64) {
    let t: i64 = __alloca(32)
    let i: i64 = 31
    let n: i64 = v
    if n > 0 {
        mut n = 0 - n
    }
    if n == 0 {
        __byte_store(t, i, '0')
        mut i = i - 1
    }
    while n != 0 {
        __byte_store(t, i, 48 - n % 10)
        mut n = n / 10
        mut i = i - 1
    }
    if v < 0 {
        __byte_store(t, i, '-')
        mut i = i - 1
    }
    mut r = buf_bytes(b, t + i + 1, 31 - i)
}

// v in lower-case hexadecimal, at least digits digits (v >= 0; 32 digits
// at most, which is the block that they are written in).
fn buf_hex(b: *Buf, v: i64, digits: i64) (r: i64) {
    let t: i64 = __alloca(32)
    let i: i64 = 31
    let n: i64 = v
    let k: i64 = 0
    let want: i64 = digits
    if want > 32 {
        mut want = 32
    }
    while n != 0 || k < want {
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
fn buf_drop(b: *Buf, n: i64) (r: i64) {
    if n >= b.len {
        mut b.len = 0
    } else if n > 0 {
        buf_copy(b.ptr, b.ptr + n, b.len - n)
        mut b.len -= n
    }
    mut r = 0
}

// Keep the first n bytes.
fn buf_cut(b: *Buf, n: i64) (r: i64) {
    if n < b.len {
        mut b.len = n
    }
    mut r = 0
}

fn buf_clear(b: *Buf) (r: i64) {
    mut b.len = 0
    mut r = 0
}
