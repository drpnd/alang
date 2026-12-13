// An array of bf16 numbers has a step of 2 bytes: __store_bf16 writes the
// two bytes of the number at its address and __mem_load_bf16 reads them
// back from there.  Twenty numbers are stored one after the other in a
// buffer of 40 bytes and the bytes after it stay as they were.  The
// bootstrap used to store a 4-byte word (so each store overwrote half of
// the one before, and the last one wrote past the buffer), and its
// aarch64 code read the bytes at the address + 2.  Exit status 42.
fn main() (r: i64)
{
    let buf: i64 = __malloc(64)
    let i: i64 = 0
    while i < 48 {
        __byte_store(buf, i, 170)
        mut i = i + 1
    }
    mut i = 0
    while i < 20 {
        __store_bf16(buf + i * 2, (i + 1) * 0.5)
        mut i = i + 1
    }
    // read them back in the other direction
    let ok: i64 = 0
    mut i = 19
    while i >= 0 {
        let y: f64 = 0.0
        mut y = __mem_load_bf16(buf + i * 2)
        if y == (i + 1) * 0.5 { mut ok = ok + 1 }
        mut i = i - 1
    }
    // the bf16 of 1.5 is 0x3FC0: byte C0, then byte 3F (the third number)
    if __byte_load(buf, 4) == 192 { mut ok = ok + 1 }
    if __byte_load(buf, 5) == 63 { mut ok = ok + 1 }
    // nothing after the 40 bytes was written
    mut i = 40
    while i < 48 {
        if __byte_load(buf, i) != 170 { mut ok = ok - 100 }
        mut i = i + 1
    }
    mut r = ok + 20
}
