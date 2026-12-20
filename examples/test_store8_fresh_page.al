// Byte stores that are the first write to a page of a new mapping.
// Such a store takes a page fault.  The aarch64 bootstrap used to keep
// the byte in X18, which macOS clears on the way back from the kernel,
// so the byte that reached memory was 0.  Expected exit status: 90.
fn main() (r: i64)
{
    let buf: i64 = 0
    mut buf = __malloc(1048576)
    __byte_store(buf, 0, 20)
    __byte_store(buf, 16384, 30)
    __byte_store(buf, 32768, 40)
    let b0: i64 = 0
    mut b0 = __byte_load(buf, 0)
    let b1: i64 = 0
    mut b1 = __byte_load(buf, 16384)
    let b2: i64 = 0
    mut b2 = __byte_load(buf, 32768)
    mut r = b0 + b1 + b2
}
