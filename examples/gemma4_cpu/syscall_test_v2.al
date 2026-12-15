// syscall_test_v2.al - Comprehensive system call and intrinsic tests for alang
let g_sys_write: i64 = 4
let g_sys_read: i64 = 3
let g_sys_open: i64 = 5
let g_sys_close: i64 = 6
let g_sys_lseek: i64 = 199
let g_o_wronly: i64 = 1
let g_o_wronly_creat_trunc: i64 = 1541
let g_pass_count: i64 = 0
let g_fail_count: i64 = 0

fn sys_write(fd: i64, buf: i64, len: i64) (r: i64) {
    mut r = __syscall(g_sys_write, fd, buf, len)
}
fn sys_read(fd: i64, buf: i64, count: i64) (r: i64) {
    mut r = __syscall(g_sys_read, fd, buf, count)
}
fn sys_open(path: i64, flags: i64) (r: i64) {
    if g_sys_open == 56 {
        mut r = __syscall(g_sys_open, 0 - 100, path, flags, 0)
    } else {
        mut r = __syscall(g_sys_open, path, flags, 0)
    }
}
fn sys_close(fd: i64) (r: i64) {
    mut r = __syscall(g_sys_close, fd)
}
fn sys_lseek(fd: i64, offset: i64, whence: i64) (r: i64) {
    mut r = __syscall(g_sys_lseek, fd, offset, whence)
}
fn mkstr(c0: i64, c1: i64, c2: i64, c3: i64, c4: i64, c5: i64, c6: i64) (r: i64) {
    let s: i64 = __malloc(8)
    __byte_store(s, 0, c0)
    __byte_store(s, 1, c1)
    __byte_store(s, 2, c2)
    __byte_store(s, 3, c3)
    __byte_store(s, 4, c4)
    __byte_store(s, 5, c5)
    __byte_store(s, 6, c6)
    __byte_store(s, 7, 0)
    mut r = s
}
fn print_str(s: i64) {
    let len: i64 = 0
    while __byte_load(s, len) != 0 { mut len = len + 1 }
    let w: i64 = sys_write(1, s, len)
}
fn print_int(n: i64) {
    let buf: i64 = __malloc(32)
    let i: i64 = 30
    __byte_store(buf, 30, 0)
    let isneg: i64 = 0
    if n < 0 {
        mut isneg = 1
        mut n = 0 - n
    }
    if n == 0 {
        __byte_store(buf, 29, 48)
        mut i = 29
    }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    if isneg == 1 {
        mut i = i - 1
        __byte_store(buf, i, 45)
    }
    let w: i64 = sys_write(1, buf + i, 30 - i)
}
fn print_nl() {
    let nl: i64 = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    let w: i64 = sys_write(1, nl, 1)
}
fn print_pass(name: i64) {
    let p: i64 = mkstr(80, 65, 83, 83, 32, 0, 0)
    print_str(p)
    print_str(name)
    print_nl()
    mut g_pass_count = g_pass_count + 1
}
fn print_fail(name: i64) {
    let f: i64 = mkstr(70, 65, 73, 76, 32, 0, 0)
    print_str(f)
    print_str(name)
    print_nl()
    mut g_fail_count = g_fail_count + 1
}
fn mktmp_path() (r: i64) {
    let s: i64 = __malloc(32)
    __byte_store(s, 0, 47)
    __byte_store(s, 1, 116)
    __byte_store(s, 2, 109)
    __byte_store(s, 3, 112)
    __byte_store(s, 4, 47)
    __byte_store(s, 5, 97)
    __byte_store(s, 6, 108)
    __byte_store(s, 7, 97)
    __byte_store(s, 8, 110)
    __byte_store(s, 9, 103)
    __byte_store(s, 10, 95)
    __byte_store(s, 11, 116)
    __byte_store(s, 12, 101)
    __byte_store(s, 13, 115)
    __byte_store(s, 14, 116)
    __byte_store(s, 15, 46)
    __byte_store(s, 16, 98)
    __byte_store(s, 17, 105)
    __byte_store(s, 18, 110)
    __byte_store(s, 19, 0)
    mut r = s
}

fn test_malloc_free() {
    let name: i64 = mkstr(109, 102, 114, 101, 101, 0, 0)
    let p: i64 = __malloc(64)
    if p == 0 {
         print_fail(name)
         return
    }
    __mem_store(p, 42)
    __mem_store(p + 8, 99)
    __mem_store(p + 16, 777)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 8)
    let v2: i64 = __mem_load(p + 16)
    __free(p)
    if v0 == 42 {
         if v1 == 99 {
             if v2 == 777 {
                 print_pass(name)
                 return
            }
        }
    }
    print_fail(name)
}

fn test_malloc_many() {
    let name: i64 = mkstr(109, 97, 110, 121, 0, 0, 0)
    let ok: i64 = 1
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    let blocks: i64 = __malloc(8 * 20)
    while __mem_load(i_ptr) < 20 {
        let i: i64 = __mem_load(i_ptr)
        let p: i64 = __malloc(8)
        __mem_store(blocks + i * 8, p)
        __mem_store(p, i * 7 + 3)
        let p2: i64 = __mem_load(blocks + i * 8)
        let v: i64 = __mem_load(p2)
        if v != i * 7 + 3 { mut ok = 0 }
        __mem_store(i_ptr, i + 1)
    }
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < 20 {
        let i: i64 = __mem_load(i_ptr)
        let p: i64 = __mem_load(blocks + i * 8)
        let v: i64 = __mem_load(p)
        if v != i * 7 + 3 { mut ok = 0 }
        __free(p)
        __mem_store(i_ptr, i + 1)
    }
    __free(blocks)
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}

fn test_alloca() {
    let name: i64 = mkstr(97, 108, 108, 111, 99, 97, 0)
    let p: i64 = __alloca(64)
    if p == 0 {
         print_fail(name)
         return
    }
    __mem_store(p, 1234)
    __byte_store(p, 8, 65)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __byte_load(p, 8)
    if v0 == 1234 {
         if v1 == 65 {
             print_pass(name)
             return
        }
    }
    print_fail(name)
}

fn test_strlen() {
    let name: i64 = mkstr(115, 116, 114, 108, 101, 110, 0)
    let s: i64 = mkstr(72, 101, 108, 108, 111, 0, 0)
    let len: i64 = __strlen(s)
    if len == 5 { print_pass(name) } else { print_fail(name) }
    __free(s)
}

fn test_str_get() {
    let name: i64 = mkstr(115, 116, 114, 103, 101, 116, 0)
    let s: i64 = mkstr(65, 66, 67, 68, 69, 0, 0)
    let c0: i64 = __str_get(s, 0)
    let c1: i64 = __str_get(s, 1)
    let c2: i64 = __str_get(s, 2)
    let c3: i64 = __str_get(s, 3)
    let c4: i64 = __str_get(s, 4)
    if c0 == 65 {
         if c1 == 66 {
             if c2 == 67 {
                 if c3 == 68 {
                     if c4 == 69 {
                         print_pass(name)
                         return
                    }
                }
            }
        }
    }
    print_fail(name)
    __free(s)
}

fn test_write_stderr() {
    let name: i64 = mkstr(115, 116, 100, 101, 114, 114, 0)
    let msg: i64 = __malloc(8)
    __byte_store(msg, 0, 69)
    __byte_store(msg, 1, 82)
    __byte_store(msg, 2, 82)
    __byte_store(msg, 3, 0)
    let w: i64 = sys_write(2, msg, 3)
    if w == 3 { print_pass(name) } else { print_fail(name) }
    __free(msg)
}

fn test_write_zero_len() {
    let name: i64 = mkstr(122, 108, 119, 114, 105, 116, 101)
    let msg: i64 = __malloc(4)
    __byte_store(msg, 0, 88)
    let w: i64 = sys_write(1, msg, 0)
    if w == 0 { print_pass(name) } else { print_fail(name) }
    __free(msg)
}

fn test_write_read_back() {
    let name: i64 = mkstr(119, 114, 98, 107, 0, 0, 0)
    let path: i64 = mktmp_path()
    let fd: i64 = sys_open(path, g_o_wronly_creat_trunc)
    if fd < 0 {
         print_fail(name)
         return
    }
    let data: i64 = __malloc(32)
    __mem_store(data, 4702111234474983768)
    __mem_store(data + 8, 5283852177509605456)
    let w: i64 = sys_write(fd, data, 16)
    let c: i64 = sys_close(fd)
    if w != 16 {
         print_fail(name)
         return
    }
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
         print_fail(name)
         return
    }
    let rbuf: i64 = __malloc(32)
    let n: i64 = sys_read(fd2, rbuf, 16)
    let v0: i64 = __mem_load(rbuf)
    let v1: i64 = __mem_load(rbuf + 8)
    let c2: i64 = sys_close(fd2)
    if n == 16 {
         if v0 == 4702111234474983768 {
             if v1 == 5283852177509605456 {
                 print_pass(name)
                 return
            }
        }
    }
    print_fail(name)
}

fn test_partial_read(path: i64) {
    let name: i64 = mkstr(112, 97, 114, 116, 105, 97, 108)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
         print_fail(name)
         return
    }
    let buf: i64 = __malloc(4)
    let n: i64 = sys_read(fd, buf, 4)
    let c: i64 = sys_close(fd)
    if n == 4 { print_pass(name) } else { print_fail(name) }
}

fn test_multiple_fds(path: i64) {
    let name: i64 = mkstr(109, 117, 108, 116, 102, 100, 0)
    let fd1: i64 = sys_open(path, 0)
    if fd1 < 0 {
         print_fail(name)
         return
    }
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
         let c: i64 = sys_close(fd1)
         print_fail(name)
         return
    }
    let buf1: i64 = __malloc(8)
    let buf2: i64 = __malloc(8)
    let n1: i64 = sys_read(fd1, buf1, 8)
    let n2: i64 = sys_read(fd2, buf2, 8)
    let v1: i64 = __mem_load(buf1)
    let v2: i64 = __mem_load(buf2)
    let c1: i64 = sys_close(fd1)
    let c2: i64 = sys_close(fd2)
    if n1 == 8 {
         if n2 == 8 {
             if v1 == v2 {
                 print_pass(name)
                 return
            }
        }
    }
    print_fail(name)
}

fn test_lseek_set(path: i64) {
    let name: i64 = mkstr(108, 115, 101, 101, 107, 115, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
         print_fail(name)
         return
    }
    let pos: i64 = sys_lseek(fd, 4, 0)
    let buf: i64 = __malloc(8)
    let n: i64 = sys_read(fd, buf, 8)
    let pos2: i64 = sys_lseek(fd, 0, 1)
    let c: i64 = sys_close(fd)
    if pos == 4 {
         if n == 8 {
             if pos2 == 12 {
                 print_pass(name)
                 return
            }
        }
    }
    print_fail(name)
}

fn test_lseek_past_end(path: i64) {
    let name: i64 = mkstr(108, 115, 112, 97, 115, 116, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
         print_fail(name)
         return
    }
    let big: i64 = 100000000
    let pos: i64 = sys_lseek(fd, big, 0)
    let buf: i64 = __malloc(8)
    let n: i64 = sys_read(fd, buf, 8)
    let c: i64 = sys_close(fd)
    if pos == big {
         if n == 0 {
             print_pass(name)
             return
        }
    }
    print_fail(name)
}

fn test_read_closed_fd(path: i64) {
    let name: i64 = mkstr(114, 99, 108, 102, 100, 0, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
         print_fail(name)
         return
    }
    let c: i64 = sys_close(fd)
    if c != 0 {
         print_fail(name)
         return
    }
    let buf: i64 = __malloc(8)
    let n: i64 = sys_read(fd, buf, 8)
    if n < 0 { print_pass(name) } else { if n == 0 { print_pass(name) } else { print_fail(name) } }
}

fn test_large_malloc() {
    let name: i64 = mkstr(108, 103, 109, 97, 108, 108, 111)
    let sz: i64 = 262144
    let p: i64 = __malloc(sz)
    if p == 0 {
         print_fail(name)
         return
    }
    __mem_store(p, 1111)
    __mem_store(p + sz - 8, 2222)
    __byte_store(p, 16, 77)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + sz - 8)
    let v2: i64 = __byte_load(p, 16)
    __free(p)
    if v0 == 1111 {
         if v1 == 2222 {
             if v2 == 77 {
                 print_pass(name)
                 return
            }
        }
    }
    print_fail(name)
}

fn test_byte_all_values() {
    let name: i64 = mkstr(98, 121, 116, 101, 50, 53, 54)
    let buf: i64 = __malloc(256)
    let i_ptr: i64 = __malloc(8)
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < 256 {
        let i: i64 = __mem_load(i_ptr)
        __byte_store(buf, i, i)
        __mem_store(i_ptr, i + 1)
    }
    let ok: i64 = 1
    __mem_store(i_ptr, 0)
    while __mem_load(i_ptr) < 256 {
        let i: i64 = __mem_load(i_ptr)
        let v: i64 = __byte_load(buf, i)
        if v != i { mut ok = 0 }
        __mem_store(i_ptr, i + 1)
    }
    __free(buf)
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}

fn test_mem_64bit() {
    let name: i64 = mkstr(109, 101, 109, 54, 52, 98, 0)
    let p: i64 = __malloc(32)
    __mem_store(p, 9223372036854775807)
    __mem_store(p + 8, 9223372036854775806)
    __mem_store(p + 16, 1)
    __mem_store(p + 24, 0)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 8)
    let v2: i64 = __mem_load(p + 16)
    let v3: i64 = __mem_load(p + 24)
    __free(p)
    if v0 == 9223372036854775807 {
         if v1 == 9223372036854775806 {
             if v2 == 1 {
                 if v3 == 0 {
                     print_pass(name)
                     return
                }
            }
        }
    }
    print_fail(name)
}

fn test_f32_neg_zero() {
    let name: i64 = mkstr(102, 51, 50, 110, 122, 0, 0)
    let p: i64 = __malloc(16)
    __mem_store_f32(p, 0 - 3.14)
    __mem_store_f32(p + 4, 0.0)
    __mem_store_f32(p + 8, 0 - 100.0)
    let v0: f32 = __mem_load_f32(p)
    let v1: f32 = __mem_load_f32(p + 4)
    let v2: f32 = __mem_load_f32(p + 8)
    __free(p)
    let neg3: f32 = 0 - 3.0
    let neg32: f32 = 0 - 3.3
    let neg99: f32 = 0 - 99.0
    let neg101: f32 = 0 - 101.0
    if v0 < neg3 {
         if v0 > neg32 {
             if v1 == 0.0 {
                 if v2 < neg99 {
                     if v2 > neg101 {
                         print_pass(name)
                         return
                    }
                }
            }
        }
    }
    print_fail(name)
}

fn test_store_bf16() {
    let name: i64 = mkstr(115, 98, 102, 49, 54, 115, 0)
    let buf: i64 = __malloc(8)
    __store_bf16(buf, 1.5)
    let b0: i64 = __byte_load(buf, 0)
    let b1: i64 = __byte_load(buf, 1)
    let b2: i64 = __byte_load(buf, 2)
    let b3: i64 = __byte_load(buf, 3)
    if b0 == 192 {
         if b1 == 63 {
             if b2 == 0 {
                 if b3 == 0 {
                     print_pass(name)
                     return
                }
            }
        }
    }
    print_fail(name)
}

fn test_trunc_bf16() {
    let name: i64 = mkstr(116, 114, 110, 99, 98, 102, 0)
    let val: f32 = 3.14159265
    let trunc: f32 = __trunc_bf16(val)
    let diff: f32 = val - trunc
    if diff < 0.0 {
         let neg: f32 = 0 - diff
         mut diff = neg
    }
    let thresh: f32 = 0.02
    if diff < thresh { print_pass(name) } else { print_fail(name) }
}

fn test_bf16_load_store_cycle() {
    let name: i64 = mkstr(98, 102, 99, 121, 99, 108, 0)
    let buf: i64 = __malloc(4)
    __store_bf16(buf, 2.5)
    let loaded: f32 = __mem_load_bf16(buf)
    let diff: f32 = loaded - 2.5
    if diff < 0.0 {
         let neg: f32 = 0 - diff
         mut diff = neg
    }
    let thresh: f32 = 0.01
    if diff < thresh { print_pass(name) } else { print_fail(name) }
    __free(buf)
}

fn test_malloc_reuse() {
    let name: i64 = mkstr(109, 97, 108, 108, 111, 99, 114)
    let p1: i64 = __malloc(64)
    __mem_store(p1, 111)
    __free(p1)
    let p2: i64 = __malloc(64)
    __mem_store(p2, 222)
    let v: i64 = __mem_load(p2)
    __free(p2)
    if v == 222 { print_pass(name) } else { print_fail(name) }
}

fn test_interleaved_read(path: i64) {
    let name: i64 = mkstr(105, 110, 116, 108, 114, 100, 0)
    let fd1: i64 = sys_open(path, 0)
    if fd1 < 0 {
         print_fail(name)
         return
    }
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 {
         let c: i64 = sys_close(fd1)
         print_fail(name)
         return
    }
    let buf1: i64 = __malloc(8)
    let buf2: i64 = __malloc(8)
    let n1: i64 = sys_read(fd1, buf1, 8)
    let n2: i64 = sys_read(fd2, buf2, 4)
    let n3: i64 = sys_read(fd1, buf2, 4)
    let c1: i64 = sys_close(fd1)
    let c2: i64 = sys_close(fd2)
    if n1 == 8 {
         if n2 == 4 {
             if n3 == 4 {
                 print_pass(name)
                 return
            }
        }
    }
    print_fail(name)
}

fn inner_val(x: i64) (r: i64) {
    mut r = x * 2 + 1
}
fn middle_val(x: i64, y: i64) (r: i64) {
    let a: i64 = inner_val(x)
    let b: i64 = inner_val(y)
    mut r = a + b
}
fn test_nested_reg_pressure() {
    let name: i64 = mkstr(110, 115, 116, 114, 101, 103, 0)
    let a: i64 = 100
    let b: i64 = 200
    let c: i64 = 300
    let d: i64 = 400
    let e: i64 = 500
    let f: i64 = 600
    let g: i64 = 700
    let h: i64 = 800
    let r1: i64 = middle_val(a, b)
    let r2: i64 = middle_val(c, d)
    let r3: i64 = middle_val(e, f)
    let r4: i64 = middle_val(g, h)
    let total: i64 = r1 + r2 + r3 + r4
    if total == 7208 { print_pass(name) } else { print_fail(name) }
}

fn test_write_devnull() {
    let name: i64 = mkstr(100, 101, 118, 110, 117, 108, 0)
    let path: i64 = __malloc(16)
    __byte_store(path, 0, 47)
    __byte_store(path, 1, 100)
    __byte_store(path, 2, 101)
    __byte_store(path, 3, 118)
    __byte_store(path, 4, 47)
    __byte_store(path, 5, 110)
    __byte_store(path, 6, 117)
    __byte_store(path, 7, 108)
    __byte_store(path, 8, 108)
    __byte_store(path, 9, 0)
    let fd: i64 = sys_open(path, g_o_wronly)
    if fd < 0 {
         print_fail(name)
         return
    }
    let data: i64 = __malloc(8)
    __mem_store(data, 3735928559)
    let w: i64 = sys_write(fd, data, 8)
    let c: i64 = sys_close(fd)
    if w == 8 { print_pass(name) } else { print_fail(name) }
    __free(path)
    __free(data)
}

fn test_lseek_filesize(path: i64) {
    let name: i64 = mkstr(102, 115, 105, 122, 101, 0, 0)
    let fd: i64 = sys_open(path, 0)
    if fd < 0 {
         print_fail(name)
         return
    }
    let sz1: i64 = sys_lseek(fd, 0, 2)
    let pos: i64 = sys_lseek(fd, 0, 1)
    let c: i64 = sys_close(fd)
    if sz1 > 0 {
         if pos == sz1 {
             print_pass(name)
             return
        }
    }
    print_fail(name)
}

fn test_f32_arith() {
    let name: i64 = mkstr(102, 51, 50, 97, 114, 105, 0)
    let p: i64 = __malloc(16)
    __mem_store_f32(p, 2.5)
    __mem_store_f32(p + 4, 4.0)
    let v0: f32 = __mem_load_f32(p)
    let v1: f32 = __mem_load_f32(p + 4)
    let sum: f32 = v0 + v1
    let prod: f32 = v0 * v1
    let diff: f32 = v1 - v0
    __free(p)
    if sum > 6.4 {
         if sum < 6.6 {
             if prod > 9.9 {
                 if prod < 10.1 {
                     if diff > 1.4 {
                         if diff < 1.6 {
                             print_pass(name)
                             return
                        }
                    }
                }
            }
        }
    }
    print_fail(name)
}

fn test_bf16_array() {
    let name: i64 = mkstr(98, 102, 49, 54, 97, 114, 114)
    let buf: i64 = __malloc(8)
    __store_bf16(buf, 1.0)
    __store_bf16(buf + 2, 0 - 1.0)
    __store_bf16(buf + 4, 0.5)
    __store_bf16(buf + 6, 0 - 0.5)
    let v0: f32 = __mem_load_bf16(buf)
    let v1: f32 = __mem_load_bf16(buf + 2)
    let v2: f32 = __mem_load_bf16(buf + 4)
    let v3: f32 = __mem_load_bf16(buf + 6)
    __free(buf)
    if v0 > 0.9 { if v0 < 1.1 {
        let neg09: f32 = 0 - 0.9
        let neg11: f32 = 0 - 1.1
        if v1 < neg09 { if v1 > neg11 {
            if v2 > 0.4 { if v2 < 0.6 {
                let neg04: f32 = 0 - 0.4
                let neg06: f32 = 0 - 0.6
                if v3 < neg04 {
                     if v3 > neg06 {
                         print_pass(name)
                         return
                    }
                }
            } }
        } }
    } }
    print_fail(name)
}

fn test_open_nonexistent() {
    let name: i64 = mkstr(110, 111, 110, 101, 120, 0, 0)
    let p: i64 = __malloc(16)
    __byte_store(p, 0, 47)
    __byte_store(p, 1, 116)
    __byte_store(p, 2, 109)
    __byte_store(p, 3, 112)
    __byte_store(p, 4, 47)
    __byte_store(p, 5, 122)
    __byte_store(p, 6, 122)
    __byte_store(p, 7, 122)
    __byte_store(p, 8, 0)
    let fd: i64 = sys_open(p, 0)
    if fd < 0 { print_pass(name) } else { if fd < 3 { print_pass(name) } else { print_fail(name) } }
    __free(p)
}

fn test_close_invalid_fd() {
    let name: i64 = mkstr(99, 108, 105, 110, 118, 97, 0)
    let ret: i64 = sys_close(999)
    if ret < 0 { print_pass(name) } else { print_fail(name) }
}

fn test_write_count() {
    let name: i64 = mkstr(119, 114, 99, 110, 116, 0, 0)
    let msg: i64 = __malloc(16)
    __byte_store(msg, 0, 65)
    __byte_store(msg, 1, 66)
    __byte_store(msg, 2, 67)
    __byte_store(msg, 3, 68)
    __byte_store(msg, 4, 69)
    __byte_store(msg, 5, 0)
    let w: i64 = sys_write(1, msg, 5)
    print_nl()
    if w == 5 { print_pass(name) } else { print_fail(name) }
    __free(msg)
}

fn main(argc: i32, argv: i64) (r: i32) {
    let hdr: i64 = mkstr(83, 89, 83, 86, 50, 0, 0)
    print_str(hdr)
    print_nl()

    test_malloc_free()
    test_malloc_many()
    test_alloca()
    test_large_malloc()
    test_malloc_reuse()
    test_mem_64bit()
    test_byte_all_values()
    test_strlen()
    test_str_get()
    test_f32_neg_zero()
    test_f32_arith()
    test_store_bf16()
    test_trunc_bf16()
    test_bf16_load_store_cycle()
    test_bf16_array()
    test_write_stderr()
    test_write_zero_len()
    test_write_count()
    test_write_devnull()

    if argc >= 2 {
        let mp: i64 = __mem_load(argv + 8)
        test_partial_read(mp)
        test_multiple_fds(mp)
        test_lseek_set(mp)
        test_lseek_past_end(mp)
        test_read_closed_fd(mp)
        test_interleaved_read(mp)
        test_lseek_filesize(mp)
    } else {
        let skip: i64 = mkstr(83, 107, 105, 112, 58, 0, 0)
        print_str(skip)
        print_nl()
    }

    test_write_read_back()
    test_open_nonexistent()
    test_close_invalid_fd()
    test_nested_reg_pressure()

    let sep: i64 = mkstr(45, 45, 45, 0, 0, 0, 0)
    print_str(sep)
    print_nl()
    let pl: i64 = mkstr(80, 97, 115, 115, 58, 32, 0)
    print_str(pl)
    print_int(g_pass_count)
    print_nl()
    let fl: i64 = mkstr(70, 97, 105, 108, 58, 32, 0)
    print_str(fl)
    print_int(g_fail_count)
    print_nl()

    if g_fail_count == 0 {
        let ap: i64 = mkstr(65, 76, 76, 32, 80, 65, 83)
        print_str(ap)
        print_nl()
    }

    mut r = 0
}
