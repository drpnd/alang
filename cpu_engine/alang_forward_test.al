// Unit tests for forward pass components
// Tests: bf16 conversion, store_bf16, trunc_f32

fn test_bf16_conversion() {
    let val: f32 = 3.14159
    let truncated: f32 = __trunc_bf16(val)
    let diff: f32 = val - truncated
    if diff < 0.0 {
        let neg: f32 = 0.0 - diff
        mut diff = neg
    }
    if diff < 0.01 {
        print_str_passed()
    } else {
        print_str_failed()
    }
}

fn test_store_bf16() {
    let buf: i64 = __malloc(4)
    let val: f32 = -0.127930
    __store_bf16(buf, val)
    let bits: i64 = __malloc(4)
    // a bf16 is 2 bytes in memory: it is read back with __mem_load_bf16
    __mem_store_f32(bits, __mem_load_bf16(buf))
    let b0: i64 = __byte_load(bits, 0)
    let b1: i64 = __byte_load(bits, 1)
    if b0 == 0 {
        if b1 == 0 {
            print_str_passed()
        } else {
            print_str_failed()
        }
    } else {
        print_str_failed()
    }
}

fn test_trunc_f32() {
    let val: f32 = 3.14159265358979
    let truncated: f32 = __trunc_f32(val)
    let diff: f32 = val - truncated
    if diff < 0.0 {
        let neg: f32 = 0.0 - diff
        mut diff = neg
    }
    if diff < 0.00001 {
        print_str_passed()
    } else {
        print_str_failed()
    }
}

fn print_str_passed() {
    let s: i64 = __malloc(7)
    __byte_store(s, 0, 80)
    __byte_store(s, 1, 65)
    __byte_store(s, 2, 83)
    __byte_store(s, 3, 83)
    __byte_store(s, 4, 0)
    print_str(s)
    print_nl()
}

fn print_str_failed() {
    let s: i64 = __malloc(7)
    __byte_store(s, 0, 70)
    __byte_store(s, 1, 65)
    __byte_store(s, 2, 73)
    __byte_store(s, 3, 76)
    __byte_store(s, 4, 0)
    print_str(s)
    print_nl()
}

fn main() (r: i32) {
    let hdr: i64 = __malloc(30)
    __byte_store(hdr, 0, 70)
    __byte_store(hdr, 1, 87)
    __byte_store(hdr, 2, 68)
    __byte_store(hdr, 3, 0)
    print_str(hdr)
    print_nl()
    test_bf16_conversion()
    test_store_bf16()
    test_trunc_f32()
    mut r = 0
}
