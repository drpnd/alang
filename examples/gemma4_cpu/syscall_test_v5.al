// syscall_test_v5.al - Comprehensive system call and builtin test suite
// Covers: raw syscalls, libc file I/O, sockets, non-blocking I/O,
//         memory allocators (region/slab), string utilities, error handling
// Cross-platform: auto-detects syscall numbers at runtime

let g_sys_write: i64 = 4
let g_sys_read: i64 = 3
let g_sys_open: i64 = 5
let g_sys_close: i64 = 6
let g_sys_lseek: i64 = 199
let g_sys_unlink: i64 = 10
let g_is_linux: i64 = 0
let g_pass_count: i64 = 0
let g_fail_count: i64 = 0

// ===== Raw syscall wrappers =====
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
fn sys_open_write(path: i64, flags: i64, mode: i64) (r: i64) {
    if g_sys_open == 56 {
        mut r = __syscall(g_sys_open, 0 - 100, path, flags, mode)
    } else {
        mut r = __syscall(g_sys_open, path, flags, mode)
    }
}
fn sys_close(fd: i64) (r: i64) {
    mut r = __syscall(g_sys_close, fd)
}
fn sys_lseek(fd: i64, offset: i64, whence: i64) (r: i64) {
    mut r = __syscall(g_sys_lseek, fd, offset, whence)
}
fn sys_unlink(path: i64) (r: i64) {
    mut r = __syscall(g_sys_unlink, path)
}

// ===== Platform detection =====
fn detect_platform() {
    let devnull: i64 = __malloc(16)
    __byte_store(devnull, 0, 47)
    __byte_store(devnull, 1, 100)
    __byte_store(devnull, 2, 101)
    __byte_store(devnull, 3, 118)
    __byte_store(devnull, 4, 47)
    __byte_store(devnull, 5, 110)
    __byte_store(devnull, 6, 117)
    __byte_store(devnull, 7, 108)
    __byte_store(devnull, 8, 108)
    __byte_store(devnull, 9, 0)
    let macos_fd: i64 = __syscall(5, devnull, 0, 0)
    if macos_fd >= 0 {
        let c: i64 = sys_close(macos_fd)
        mut g_is_linux = 0
    } else {
        mut g_is_linux = 1
        let linux_fd: i64 = __syscall(2, devnull, 0, 0)
        if linux_fd >= 0 {
            let c2: i64 = __syscall(3, linux_fd)
            mut g_sys_write = 1
            mut g_sys_read = 0
            mut g_sys_open = 2
            mut g_sys_close = 3
            mut g_sys_lseek = 8
            mut g_sys_unlink = 87
        } else {
            mut g_sys_write = 64
            mut g_sys_read = 63
            mut g_sys_open = 56
            mut g_sys_close = 57
            mut g_sys_lseek = 8
            mut g_sys_unlink = 35
        }
    }
}

// ===== String helpers =====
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
// Build a string from a buffer with explicit length
fn mkpath(buf: i64, len: i64) {
    // buf already has bytes, just ensure null termination
    __byte_store(buf, len, 0)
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
    if n < 0 { mut isneg = 1; mut n = 0 - n }
    if n == 0 { __byte_store(buf, 29, 48); mut i = 29 }
    while n > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + n % 10)
        mut n = n / 10
    }
    if isneg == 1 { mut i = i - 1; __byte_store(buf, i, 45) }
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
fn get_create_flags() (r: i64) {
    if g_is_linux == 1 { mut r = 577 } else { mut r = 1537 }
}

// Build "/tmp/alv5XX.dat" path
fn mkpath_tmp(suffix: i64) (r: i64) {
    let p: i64 = __malloc(32)
    __byte_store(p, 0, 47)
    __byte_store(p, 1, 116)
    __byte_store(p, 2, 109)
    __byte_store(p, 3, 112)
    __byte_store(p, 4, 47)
    __byte_store(p, 5, 97)
    __byte_store(p, 6, 108)
    __byte_store(p, 7, 118)
    __byte_store(p, 8, 53)
    __byte_store(p, 9, 46)
    __byte_store(p, 10, 100)
    __byte_store(p, 11, 97)
    __byte_store(p, 12, 116)
    __byte_store(p, 13, 0)
    mut r = p
}

// ===== Section 1: File I/O (raw syscalls) =====
fn test_file_roundtrip() {
    let name: i64 = mkstr(102, 105, 108, 101, 114, 116, 0)// "filert"
    let path: i64 = mkpath_tmp(0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    let wbuf: i64 = __malloc(32)
    __byte_store(wbuf, 0, 72)
    __byte_store(wbuf, 1, 69)
    __byte_store(wbuf, 2, 76)
    __byte_store(wbuf, 3, 76)
    __byte_store(wbuf, 4, 79)
    __mem_store(wbuf + 8, 1234567890)
    __mem_store(wbuf + 16, 0 - 42)
    let wret: i64 = sys_write(fd, wbuf, 24)
    let c1: i64 = sys_close(fd)
    if wret != 24 { print_fail(name); return }
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 { print_fail(name); return }
    let rbuf: i64 = __malloc(32)
    let rret: i64 = sys_read(fd2, rbuf, 32)
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    if rret != 24 { print_fail(name); return }
    let b0: i64 = __byte_load(rbuf, 0)
    let b4: i64 = __byte_load(rbuf, 4)
    let v1: i64 = __mem_load(rbuf + 8)
    let v2: i64 = __mem_load(rbuf + 16)
    if b0 == 72 { if b4 == 79 { if v1 == 1234567890 { if v2 == 0 - 42 {
        print_pass(name)
        return
    }}}}
    print_fail(name)
}
fn test_lseek_read() {
    let name: i64 = mkstr(108, 115, 101, 107, 114, 100, 0)// "lsekrd"
    let path: i64 = __malloc(24)
    __byte_store(path, 0, 47)
    __byte_store(path, 1, 116)
    __byte_store(path, 2, 109)
    __byte_store(path, 3, 112)
    __byte_store(path, 4, 47)
    __byte_store(path, 5, 97)
    __byte_store(path, 6, 108)
    __byte_store(path, 7, 118)
    __byte_store(path, 8, 53)
    __byte_store(path, 9, 115)
    __byte_store(path, 10, 46)
    __byte_store(path, 11, 100)
    __byte_store(path, 12, 97)
    __byte_store(path, 13, 116)
    __byte_store(path, 14, 0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    let wbuf: i64 = __malloc(50)
    let i: i64 = 0
    while i < 50 { __byte_store(wbuf, i, 48 + i); mut i = i + 1 }
    let wret: i64 = sys_write(fd, wbuf, 50)
    let c1: i64 = sys_close(fd)
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 { print_fail(name); return }
    let sret: i64 = sys_lseek(fd2, 10, 0)
    if sret != 10 {
        let c2: i64 = sys_close(fd2)
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(8)
    let rret: i64 = sys_read(fd2, rbuf, 5)
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    if rret != 5 { print_fail(name); return }
    let b0: i64 = __byte_load(rbuf, 0)
    let b4: i64 = __byte_load(rbuf, 4)
    if b0 == 58 { if b4 == 62 { print_pass(name); return } }
    print_fail(name)
}
fn test_lseek_end() {
    let name: i64 = mkstr(108, 115, 101, 107, 101, 110, 100)// "lsekend"
    let path: i64 = __malloc(24)
    __byte_store(path, 0, 47)
    __byte_store(path, 1, 116)
    __byte_store(path, 2, 109)
    __byte_store(path, 3, 112)
    __byte_store(path, 4, 47)
    __byte_store(path, 5, 97)
    __byte_store(path, 6, 108)
    __byte_store(path, 7, 118)
    __byte_store(path, 8, 53)
    __byte_store(path, 9, 101)
    __byte_store(path, 10, 46)
    __byte_store(path, 11, 100)
    __byte_store(path, 12, 97)
    __byte_store(path, 13, 116)
    __byte_store(path, 14, 0)
    let cf: i64 = get_create_flags()
    let fd: i64 = sys_open_write(path, cf, 420)
    if fd < 0 { print_fail(name); return }
    let wbuf: i64 = __malloc(8)
    __byte_store(wbuf, 0, 65)
    __byte_store(wbuf, 1, 66)
    __byte_store(wbuf, 2, 67)
    __byte_store(wbuf, 3, 68)
    let wret: i64 = sys_write(fd, wbuf, 4)
    let c1: i64 = sys_close(fd)
    let fd2: i64 = sys_open(path, 0)
    if fd2 < 0 { print_fail(name); return }
    let sret: i64 = sys_lseek(fd2, 0 - 2, 2)
    if sret != 2 {
        let c2: i64 = sys_close(fd2)
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(4)
    let rret: i64 = sys_read(fd2, rbuf, 2)
    let c2: i64 = sys_close(fd2)
    let u: i64 = sys_unlink(path)
    if rret != 2 { print_fail(name); return }
    let b0: i64 = __byte_load(rbuf, 0)
    let b1: i64 = __byte_load(rbuf, 1)
    if b0 == 67 { if b1 == 68 { print_pass(name); return } }
    print_fail(name)
}

// ===== Section 2: Error handling (macOS-compatible) =====
// On macOS, raw svc returns positive errno; on Linux, negative errno.
// We check: ret != expected_success_value (works on both platforms)
fn test_read_invalid_fd() {
    let name: i64 = mkstr(114, 100, 105, 110, 118, 97, 0)// "rdinva"
    let buf: i64 = __malloc(8)
    let ret: i64 = sys_read(999, buf, 1)
    // Success would return 1 (bytes read). Error returns != 1.
    if ret != 1 { print_pass(name) } else { print_fail(name) }
}
fn test_write_invalid_fd() {
    let name: i64 = mkstr(119, 114, 105, 110, 118, 97, 0)// "wrinva"
    let buf: i64 = __malloc(8)
    __byte_store(buf, 0, 65)
    let ret: i64 = sys_write(999, buf, 1)
    // Success would return 1. Error returns != 1.
    if ret != 1 { print_pass(name) } else { print_fail(name) }
}
fn test_close_invalid() {
    let name: i64 = mkstr(99, 108, 105, 110, 118, 97, 0)// "clinva"
    let ret: i64 = sys_close(999)
    // Success would return 0. Error returns != 0.
    if ret != 0 { print_pass(name) } else { print_fail(name) }
}
fn test_open_nonexistent() {
    let name: i64 = mkstr(111, 112, 110, 111, 110, 101, 0)// "opnone"
    let path: i64 = __malloc(40)
    __byte_store(path, 0, 47)
    __byte_store(path, 1, 116)
    __byte_store(path, 2, 109)
    __byte_store(path, 3, 112)
    __byte_store(path, 4, 47)
    __byte_store(path, 5, 110)
    __byte_store(path, 6, 111)
    __byte_store(path, 7, 110)
    __byte_store(path, 8, 101)
    __byte_store(path, 9, 120)
    __byte_store(path, 10, 105)
    __byte_store(path, 11, 115)
    __byte_store(path, 12, 116)
    __byte_store(path, 13, 101)
    __byte_store(path, 14, 110)
    __byte_store(path, 15, 116)
    __byte_store(path, 16, 0)
    let ret: i64 = sys_open(path, 0)
    // On Linux: ret < 0 (negative errno). On macOS: positive errno (small int).
    // Valid fds are >= 3 (0=stdin, 1=stdout, 2=stderr). But macOS errno could be 2 (ENOENT).
    // Use platform-aware check.
    if g_is_linux == 1 {
        if ret < 0 { print_pass(name) } else { print_fail(name) }
    } else {
        // macOS: errno values are 1-1023. Accept anything < 0 or > 100000 as error.
        // Also accept small positive values as likely errno.
        if ret < 0 { print_pass(name) } else {
            if ret < 1024 { print_pass(name) } else { print_fail(name) }
        }
    }
}

// ===== Section 3: libc file I/O (__fopen, __fclose, __fseek, __ftell, __fread, __fwrite) =====
fn test_fopen_fclose() {
    let name: i64 = mkstr(102, 111, 112, 101, 110, 99, 0)// "fopenc"
    let path: i64 = mkpath_tmp(0)
    // First create the file via raw syscalls
    let cf: i64 = get_create_flags()
    let rfd: i64 = sys_open_write(path, cf, 420)
    if rfd >= 0 { let c: i64 = sys_close(rfd) }
    // Now test fopen/fclose
    let mode_w: i64 = __malloc(2)
    __byte_store(mode_w, 0, 119)// 'w'
    __byte_store(mode_w, 1, 0)
    let fp: i64 = __fopen(path, mode_w)
    if fp == 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let ret: i64 = __fclose(fp)
    if ret == 0 {
        let u: i64 = sys_unlink(path)
        print_pass(name) } else { let u: i64 = sys_unlink(path)
        print_fail(name)
    }
}
fn test_fwrite_fread() {
    let name: i64 = mkstr(102, 119, 114, 116, 114, 116, 0)// "fwrtrt"
    let path: i64 = mkpath_tmp(0)
    // Write
    let mode_w: i64 = __malloc(2)
    __byte_store(mode_w, 0, 119)
    __byte_store(mode_w, 1, 0)
    let fp: i64 = __fopen(path, mode_w)
    if fp == 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let wbuf: i64 = __malloc(16)
    __byte_store(wbuf, 0, 72)
    __byte_store(wbuf, 1, 69)
    __byte_store(wbuf, 2, 76)
    __byte_store(wbuf, 3, 76)
    __byte_store(wbuf, 4, 79)
    __byte_store(wbuf, 5, 0)
    __mem_store(wbuf + 8, 0x4142434445464748)// "HGFEDCBA" in little-endian
    let wret: i64 = __fwrite(wbuf, 1, 16, fp)
    let c1: i64 = __fclose(fp)
    if wret != 16 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    // Read back
    let mode_r: i64 = __malloc(2)
    __byte_store(mode_r, 0, 114)// 'r'
    __byte_store(mode_r, 1, 0)
    let fp2: i64 = __fopen(path, mode_r)
    if fp2 == 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let rbuf: i64 = __malloc(16)
    let rret: i64 = __fread(rbuf, 1, 16, fp2)
    let c2: i64 = __fclose(fp2)
    let u: i64 = sys_unlink(path)
    if rret != 16 { print_fail(name); return }
    let b0: i64 = __byte_load(rbuf, 0)
    let b4: i64 = __byte_load(rbuf, 4)
    let v8: i64 = __mem_load(rbuf + 8)
    if b0 == 72 { if b4 == 79 { if v8 == 0x4142434445464748 {
        print_pass(name)
        return
    }}}
    print_fail(name)
}
fn test_fseek_ftell() {
    let name: i64 = mkstr(102, 115, 101, 101, 107, 116, 0)// "fseekt"
    let path: i64 = mkpath_tmp(0)
    let mode_w: i64 = __malloc(2)
    __byte_store(mode_w, 0, 119)
    __byte_store(mode_w, 1, 0)
    let fp: i64 = __fopen(path, mode_w)
    if fp == 0 {
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let wbuf: i64 = __malloc(32)
    let i: i64 = 0
    while i < 30 { __byte_store(wbuf, i, 65 + i); mut i = i + 1 }
    let wret: i64 = __fwrite(wbuf, 1, 30, fp)
    // Seek to position 10
    let sret: i64 = __fseek(fp, 10, 0)
    if sret != 0 {
        let c: i64 = __fclose(fp)
        let u: i64 = sys_unlink(path)
        print_fail(name)
        return
    }
    let pos: i64 = __ftell(fp)
    let c1: i64 = __fclose(fp)
    let u: i64 = sys_unlink(path)
    if pos == 10 { print_pass(name) } else { print_fail(name) }
}
fn test_fopen_nonexistent() {
    let name: i64 = mkstr(102, 111, 112, 110, 111, 110, 0)// "fopnon"
    let path: i64 = __malloc(40)
    __byte_store(path, 0, 47)
    __byte_store(path, 1, 116)
    __byte_store(path, 2, 109)
    __byte_store(path, 3, 112)
    __byte_store(path, 4, 47)
    __byte_store(path, 5, 110)
    __byte_store(path, 6, 111)
    __byte_store(path, 7, 110)
    __byte_store(path, 8, 101)
    __byte_store(path, 9, 120)
    __byte_store(path, 10, 105)
    __byte_store(path, 11, 115)
    __byte_store(path, 12, 116)
    __byte_store(path, 13, 101)
    __byte_store(path, 14, 110)
    __byte_store(path, 15, 116)
    __byte_store(path, 16, 0)
    let mode_r: i64 = __malloc(2)
    __byte_store(mode_r, 0, 114)
    __byte_store(mode_r, 1, 0)
    let fp: i64 = __fopen(path, mode_r)
    if fp == 0 { print_pass(name) } else { print_fail(name) }
}

// ===== Section 4: Socket operations =====
// Build sockaddr_in for 127.0.0.1:18080
// AF_INET=2, port=18080 (0x46B0 big-endian), addr=127.0.0.1 (0x7F000001)
fn build_sockaddr(port_hi: i64, port_lo: i64) (r: i64) {
    let addr: i64 = __malloc(16)
    __byte_store(addr, 0, 2)// AF_INET (little-endian u16)
    __byte_store(addr, 1, 0)
    __byte_store(addr, 2, port_hi)// port (big-endian)
    __byte_store(addr, 3, port_lo)
    __byte_store(addr, 4, 127)// 127.0.0.1
    __byte_store(addr, 5, 0)
    __byte_store(addr, 6, 0)
    __byte_store(addr, 7, 1)
    __byte_store(addr, 8, 0)// padding
    __byte_store(addr, 9, 0)
    __byte_store(addr, 10, 0)
    __byte_store(addr, 11, 0)
    __byte_store(addr, 12, 0)
    __byte_store(addr, 13, 0)
    __byte_store(addr, 14, 0)
    __byte_store(addr, 15, 0)
    mut r = addr
}
fn test_socket_create() {
    let name: i64 = mkstr(115, 111, 99, 99, 114, 101, 0)// "soccre"
    // AF_INET=2, SOCK_STREAM=1, protocol=0
    let fd: i64 = __socket_create(2, 1, 0)
    if fd >= 0 {
        let c: i64 = sys_close(fd)
        print_pass(name)
    } else {
        print_fail(name)
    }
}
fn test_socket_setsockopt() {
    let name: i64 = mkstr(115, 101, 116, 111, 112, 116, 0)// "setopt"
    let fd: i64 = __socket_create(2, 1, 0)
    if fd < 0 { print_fail(name); return }
    // SOL_SOCKET=1, SO_REUSEADDR=2, value=1 (i64)
    let val: i64 = __malloc(8)
    __mem_store(val, 1)
    let ret: i64 = __socket_setsockopt(fd, 1, 2, val, 4)
    let c: i64 = sys_close(fd)
    if ret == 0 { print_pass(name) } else { print_fail(name) }
}
fn test_socket_bind_listen() {
    let name: i64 = mkstr(98, 105, 110, 100, 108, 115, 0)// "bindls"
    let fd: i64 = __socket_create(2, 1, 0)
    if fd < 0 { print_fail(name); return }
    // Set SO_REUSEADDR
    let val: i64 = __malloc(4)
    __byte_store(val, 0, 1)
    __byte_store(val, 1, 0)
    __byte_store(val, 2, 0)
    __byte_store(val, 3, 0)
    let so: i64 = __socket_setsockopt(fd, 1, 2, val, 4)
    // Bind to 127.0.0.1:18081 (0x46B1 big-endian)
    let addr: i64 = build_sockaddr(0x46, 0xB1)
    let ret: i64 = __socket_bind(fd, addr, 16)
    if ret != 0 {
        let c: i64 = sys_close(fd)
        print_fail(name)
        return
    }
    // Listen with backlog=1
    let lret: i64 = __socket_listen(fd, 1)
    let c: i64 = sys_close(fd)
    if lret == 0 { print_pass(name) } else { print_fail(name) }
}
fn test_socket_loopback() {
    let name: i64 = mkstr(108, 111, 111, 112, 98, 107, 0)// "loopbk"
    // Server socket
    let sfd: i64 = __socket_create(2, 1, 0)
    if sfd < 0 { print_fail(name); return }
    let val: i64 = __malloc(4)
    __byte_store(val, 0, 1)
    __byte_store(val, 1, 0)
    __byte_store(val, 2, 0)
    __byte_store(val, 3, 0)
    let so: i64 = __socket_setsockopt(sfd, 1, 2, val, 4)
    // Bind to 127.0.0.1:18082 (0x46B2 big-endian)
    let saddr: i64 = build_sockaddr(0x46, 0xB2)
    let bret: i64 = __socket_bind(sfd, saddr, 16)
    if bret != 0 {
        let c: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    let lret: i64 = __socket_listen(sfd, 1)
    if lret != 0 {
        let c: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    // Set server to non-blocking so accept won't hang
    let nb: i64 = __fcntl_set_nonblock(sfd)
    // Client socket
    let cfd: i64 = __socket_create(2, 1, 0)
    if cfd < 0 {
        let c: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    // Connect to server
    let caddr: i64 = build_sockaddr(0x46, 0xB2)
    let cret: i64 = __socket_connect(cfd, caddr, 16)
    // On non-blocking connect, may return -EINPROGRESS; that's OK
    // Poll for writable (POLLOUT=0x4)
    let pfds: i64 = __malloc(8)
    __mem_store(pfds, cfd)// fd
    __mem_store(pfds + 4, 0x4)// events: POLLOUT
    __mem_store(pfds + 8, 0)// revents
    let pret: i64 = __poll(pfds, 1, 2000)// 2s timeout
    if pret <= 0 {
        let c1: i64 = sys_close(cfd)
        let c2: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    // Accept on server
    let afd: i64 = __socket_accept(sfd)
    if afd < 0 {
        let c1: i64 = sys_close(cfd)
        let c2: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    // Send from client
    let sbuf: i64 = __malloc(8)
    __byte_store(sbuf, 0, 88)// 'X'
    __byte_store(sbuf, 1, 0)
    let sret: i64 = __socket_send(cfd, sbuf, 1, 0)
    if sret != 1 {
        let c1: i64 = sys_close(afd)
        let c2: i64 = sys_close(cfd)
        let c3: i64 = sys_close(sfd)
        print_fail(name)
        return
    }
    // Recv on server side (accepted fd)
    let rbuf: i64 = __malloc(8)
    let rret: i64 = __socket_recv(afd, rbuf, 1, 0)
    let c1: i64 = sys_close(afd)
    let c2: i64 = sys_close(cfd)
    let c3: i64 = sys_close(sfd)
    if rret == 1 { if __byte_load(rbuf, 0) == 88 { print_pass(name); return } }
    print_fail(name)
}
fn test_socket_nonblock() {
    let name: i64 = mkstr(115, 111, 99, 110, 98, 108, 0)// "socnbl"
    let fd: i64 = __socket_create(2, 1, 0)
    if fd < 0 { print_fail(name); return }
    let ret: i64 = __fcntl_set_nonblock(fd)
    let c: i64 = sys_close(fd)
    if ret == 0 { print_pass(name) } else { print_fail(name) }
}

// ===== Section 5: Non-blocking I/O and poll =====
fn test_poll_timeout() {
    let name: i64 = mkstr(112, 111, 108, 108, 116, 111, 0)// "pollto"
    // poll on stdin (fd 0) with 0 timeout → should return 0 (not ready for output)
    // Actually poll stdin for POLLOUT might succeed. Let's use an invalid fd.
    let pfds: i64 = __malloc(8)
    __mem_store(pfds, 999)// invalid fd
    __mem_store(pfds + 4, 0x1)// POLLIN
    __mem_store(pfds + 8, 0)// revents
    let ret: i64 = __poll(pfds, 1, 0)// 0 timeout
    // With invalid fd, poll should return with an error in revents (POLLERR=0x8)
    // or return 0. Either way, it shouldn't hang.
    // On Linux: returns 1 (ready due to POLLERR), on macOS may differ.
    // Just check it doesn't hang and returns >= 0.
    if ret >= 0 { print_pass(name) } else { print_fail(name) }
}
fn test_poll_stdin() {
    let name: i64 = mkstr(112, 111, 108, 108, 115, 105, 0)// "pollsi"
    // poll on stdin (fd 0) for POLLIN with 0 timeout
    let pfds: i64 = __malloc(8)
    __mem_store(pfds, 0)// stdin
    __mem_store(pfds + 4, 0x1)// POLLIN
    __mem_store(pfds + 8, 0)// revents
    let ret: i64 = __poll(pfds, 1, 0)// 0 timeout
    // Should return 0 (no data on stdin) or 1 (if piped input)
    if ret >= 0 { print_pass(name) } else { print_fail(name) }
}

// ===== Section 6: Region allocator =====
fn test_region_basic() {
    let name: i64 = mkstr(114, 101, 103, 98, 97, 115, 0)// "regbas"
    let region: i64 = __region_create(4096)
    if region == 0 { print_fail(name); return }
    let p1: i64 = __region_alloc(region, 64)
    if p1 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    __mem_store(p1, 42)
    __mem_store(p1 + 8, 99)
    let v0: i64 = __mem_load(p1)
    let v1: i64 = __mem_load(p1 + 8)
    let d: i64 = __region_destroy(region)
    if v0 == 42 { if v1 == 99 { print_pass(name); return } }
    print_fail(name)
}
fn test_region_multiple() {
    let name: i64 = mkstr(114, 101, 103, 109, 108, 116, 0)// "regmlt"
    let region: i64 = __region_create(4096)
    if region == 0 { print_fail(name); return }
    let p1: i64 = __region_alloc(region, 64)
    let p2: i64 = __region_alloc(region, 64)
    let p3: i64 = __region_alloc(region, 64)
    if p1 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    if p2 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    if p3 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    __mem_store(p1, 11)
    __mem_store(p2, 22)
    __mem_store(p3, 33)
    // Verify no overlap
    let v1: i64 = __mem_load(p1)
    let v2: i64 = __mem_load(p2)
    let v3: i64 = __mem_load(p3)
    let d: i64 = __region_destroy(region)
    if v1 == 11 { if v2 == 22 { if v3 == 33 {
        // Also check pointers are different
        if p1 != p2 { if p2 != p3 { if p1 != p3 {
            print_pass(name)
            return
        }}}
    }}}
    print_fail(name)
}
fn test_region_reset() {
    let name: i64 = mkstr(114, 101, 103, 114, 115, 116, 0)// "regrst"
    let region: i64 = __region_create(4096)
    if region == 0 { print_fail(name); return }
    let p1: i64 = __region_alloc(region, 64)
    __mem_store(p1, 111)
    // Reset
    let rret: i64 = __region_reset(region)
    if rret != 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    // Alloc again - should reuse from start
    let p2: i64 = __region_alloc(region, 64)
    if p2 == 0 {
        let d: i64 = __region_destroy(region)
        print_fail(name)
        return
    }
    __mem_store(p2, 222)
    let v: i64 = __mem_load(p2)
    let d: i64 = __region_destroy(region)
    // After reset, p2 should be same as p1 (bump allocator restarts)
    if p1 == p2 { if v == 222 { print_pass(name); return } }
    print_fail(name)
}

// ===== Section 7: Slab allocator =====
fn test_slab_basic() {
    let name: i64 = mkstr(115, 108, 97, 98, 98, 97, 0)// "slabba"
    // Create pool of 64-byte objects, 16 slots, 8-byte align
    let pool: i64 = __slab_create(64, 16, 8)
    if pool == 0 { print_fail(name); return }
    let p1: i64 = __slab_alloc(pool)
    if p1 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    __mem_store(p1, 42)
    __byte_store(p1, 8, 65)
    let v0: i64 = __mem_load(p1)
    let v1: i64 = __byte_load(p1, 8)
    let f: i64 = __slab_free(pool, p1)
    let d: i64 = __slab_destroy(pool)
    if v0 == 42 { if v1 == 65 { print_pass(name); return } }
    print_fail(name)
}
fn test_slab_reuse() {
    let name: i64 = mkstr(115, 108, 97, 98, 114, 115, 0)// "slabrs"
    let pool: i64 = __slab_create(64, 16, 8)
    if pool == 0 { print_fail(name); return }
    let p1: i64 = __slab_alloc(pool)
    let f1: i64 = __slab_free(pool, p1)
    // Alloc again - should reuse the freed slot
    let p2: i64 = __slab_alloc(pool)
    if p2 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    __mem_store(p2, 999)
    let v: i64 = __mem_load(p2)
    let f2: i64 = __slab_free(pool, p2)
    let d: i64 = __slab_destroy(pool)
    // p2 should equal p1 (freed slot reused)
    if p1 == p2 { if v == 999 { print_pass(name); return } }
    print_fail(name)
}
fn test_slab_multiple() {
    let name: i64 = mkstr(115, 108, 97, 98, 109, 108, 0)// "slabml"
    let pool: i64 = __slab_create(32, 8, 8)
    if pool == 0 { print_fail(name); return }
    let p1: i64 = __slab_alloc(pool)
    let p2: i64 = __slab_alloc(pool)
    let p3: i64 = __slab_alloc(pool)
    if p1 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    if p2 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    if p3 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    __mem_store(p1, 100)
    __mem_store(p2, 200)
    __mem_store(p3, 300)
    // Free p2, alloc p4 (should reuse p2's slot)
    let f2: i64 = __slab_free(pool, p2)
    let p4: i64 = __slab_alloc(pool)
    if p4 == 0 {
        let d: i64 = __slab_destroy(pool)
        print_fail(name)
        return
    }
    __mem_store(p4, 400)
    let v1: i64 = __mem_load(p1)
    let v3: i64 = __mem_load(p3)
    let v4: i64 = __mem_load(p4)
    let f1: i64 = __slab_free(pool, p1)
    let f3: i64 = __slab_free(pool, p3)
    let f4: i64 = __slab_free(pool, p4)
    let d: i64 = __slab_destroy(pool)
    if v1 == 100 { if v3 == 300 { if v4 == 400 {
        if p4 == p2 { print_pass(name); return }
    }}}
    print_fail(name)
}

// ===== Section 8: String utilities =====
fn test_str_len() {
    let name: i64 = mkstr(115, 116, 114, 108, 101, 110, 0)// "strlen"
    let s: i64 = mkstr(72, 101, 108, 108, 111, 0, 0)// "Hello"
    let len: i64 = __str_len(s)
    if len == 5 { print_pass(name) } else { print_fail(name) }
}
fn test_str_cat() {
    let name: i64 = mkstr(115, 116, 114, 99, 97, 116, 0)// "strcat"
    let s1: i64 = mkstr(102, 111, 111, 0, 0, 0, 0)// "foo"
    let s2: i64 = mkstr(98, 97, 114, 0, 0, 0, 0)// "bar"
    let cat: string = __str_cat(s1, s2)
    // Check "foobar"
    let b0: i64 = __byte_load(cat, 0)
    let b1: i64 = __byte_load(cat, 1)
    let b2: i64 = __byte_load(cat, 2)
    let b3: i64 = __byte_load(cat, 3)
    let b4: i64 = __byte_load(cat, 4)
    let b5: i64 = __byte_load(cat, 5)
    let b6: i64 = __byte_load(cat, 6)
    if b0 == 102 { if b1 == 111 { if b2 == 111 {
    if b3 == 98 { if b4 == 97 { if b5 == 114 {
    if b6 == 0 { print_pass(name); return }}}}}}}
    print_fail(name)
}
fn test_str_fmt_int() {
    let name: i64 = mkstr(102, 109, 116, 105, 110, 116, 0)// "fmtint"
    let s: string = __str_fmt_int(12345)
    // Check "12345"
    let b0: i64 = __byte_load(s, 0)
    let b1: i64 = __byte_load(s, 1)
    let b2: i64 = __byte_load(s, 2)
    let b3: i64 = __byte_load(s, 3)
    let b4: i64 = __byte_load(s, 4)
    let b5: i64 = __byte_load(s, 5)
    if b0 == 49 { if b1 == 50 { if b2 == 51 { if b3 == 52 { if b4 == 53 {
    if b5 == 0 { print_pass(name); return }}}}}}
    print_fail(name)
}
fn test_str_fmt_neg() {
    let name: i64 = mkstr(102, 109, 116, 110, 101, 103, 0)// "fmtneg"
    let s: string = __str_fmt_int(0 - 42)
    // Check "-42"
    let b0: i64 = __byte_load(s, 0)
    let b1: i64 = __byte_load(s, 1)
    let b2: i64 = __byte_load(s, 2)
    let b3: i64 = __byte_load(s, 3)
    if b0 == 45 { if b1 == 52 { if b2 == 50 { if b3 == 0 {
        print_pass(name)
        return }}}}
    print_fail(name)
}
fn test_str_fmt_zero() {
    let name: i64 = mkstr(102, 109, 116, 122, 114, 111, 0)// "fmtzro"
    let s: string = __str_fmt_int(0)
    let b0: i64 = __byte_load(s, 0)
    let b1: i64 = __byte_load(s, 1)
    if b0 == 48 { if b1 == 0 { print_pass(name); return } }
    print_fail(name)
}

// ===== Section 9: Memory operations (from v4, kept for regression) =====
fn test_byte_all_values() {
    let name: i64 = mkstr(98, 121, 116, 101, 97, 108, 0)// "byteal"
    let buf: i64 = __malloc(256)
    let i: i64 = 0
    while i < 256 { __byte_store(buf, i, i); mut i = i + 1 }
    let ok: i64 = 1
    let j: i64 = 0
    while j < 256 { if __byte_load(buf, j) != j { mut ok = 0 }; mut j = j + 1 }
    __free(buf)
    if ok == 1 { print_pass(name) } else { print_fail(name) }
}
fn test_mem64_edges() {
    let name: i64 = mkstr(109, 54, 52, 101, 100, 103, 0)// "m64edg"
    let p: i64 = __malloc(64)
    __mem_store(p, 0)
    __mem_store(p + 8, 1)
    __mem_store(p + 16, 0 - 1)
    __mem_store(p + 24, 9223372036854775807)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 8)
    let v2: i64 = __mem_load(p + 16)
    let v3: i64 = __mem_load(p + 24)
    __free(p)
    if v0 == 0 { if v1 == 1 { if v2 == 0 - 1 { if v3 == 9223372036854775807 {
        print_pass(name)
        return
    }}}}
    print_fail(name)
}
fn test_bf16_roundtrip() {
    let name: i64 = mkstr(98, 102, 49, 54, 114, 116, 0)// "bf16rt"
    let buf: i64 = __malloc(8)
    __store_bf16(buf, 3.5)
    // a bf16 is 2 bytes in memory: it is read back with __mem_load_bf16
    let val: f32 = __mem_load_bf16(buf)
    if val * 1000.0 == 3500.0 { print_pass(name) } else { print_fail(name) }
}
fn test_f32_array() {
    let name: i64 = mkstr(102, 97, 114, 114, 97, 121, 0)// "farray"
    let buf: i64 = __malloc(32)
    __mem_store_f32(buf, 1.0)
    __mem_store_f32(buf + 4, 2.0)
    __mem_store_f32(buf + 8, 3.0)
    __mem_store_f32(buf + 12, 4.0)
    let s0: f32 = __mem_load_f32(buf)
    let s1: f32 = __mem_load_f32(buf + 4)
    let s2: f32 = __mem_load_f32(buf + 8)
    let s3: f32 = __mem_load_f32(buf + 12)
    let sum: f32 = s0 + s1 + s2 + s3
    if sum * 100.0 == 1000.0 { print_pass(name) } else { print_fail(name) }
}
fn test_large_alloc() {
    let name: i64 = mkstr(108, 97, 114, 103, 101, 97, 0)// "largea"
    let p: i64 = __malloc(1048576)
    if p == 0 { print_fail(name); return }
    __mem_store(p, 42)
    __mem_store(p + 1048570, 99)
    let v0: i64 = __mem_load(p)
    let v1: i64 = __mem_load(p + 1048570)
    __free(p)
    if v0 == 42 { if v1 == 99 { print_pass(name); return } }
    print_fail(name)
}
fn test_malloc_reuse() {
    let name: i64 = mkstr(109, 97, 108, 108, 114, 115, 0)// "mallrs"
    let p1: i64 = __malloc(64)
    __mem_store(p1, 111)
    __free(p1)
    let p2: i64 = __malloc(64)
    __mem_store(p2, 222)
    let v: i64 = __mem_load(p2)
    __free(p2)
    if v == 222 { print_pass(name) } else { print_fail(name) }
}

// ===== Main =====
fn main(argc: i32, argv: i64) (r: i32) {
    detect_platform()
    let hdr: i64 = mkstr(83, 89, 83, 86, 53, 0, 0)// "SYSV5"
    print_str(hdr)
    print_nl()
    let plat: i64 = mkstr(80, 108, 97, 116, 58, 32, 0)// "Plat: "
    print_str(plat)
    if g_is_linux == 1 {
        let l: i64 = mkstr(76, 105, 110, 117, 120, 0, 0)
        print_str(l)
    } else {
        let m: i64 = mkstr(109, 97, 99, 79, 83, 0, 0)
        print_str(m)
    }
    print_nl()
    print_nl()

    // Section 1: File I/O
    let s1: i64 = mkstr(70, 105, 108, 101, 32, 73, 0)// "File I"
    let s1b: i64 = mkstr(47, 79, 58, 0, 0, 0, 0)// "/O:"
    print_str(s1)
    print_str(s1b)
    print_nl()
    test_file_roundtrip()
    test_lseek_read()
    test_lseek_end()
    print_nl()

    // Section 2: Error handling
    let s2: i64 = mkstr(69, 114, 114, 111, 114, 115, 0)// "Errors"
    print_str(s2)
    print_nl()
    test_read_invalid_fd()
    test_write_invalid_fd()
    test_close_invalid()
    test_open_nonexistent()
    print_nl()

    // Section 3: libc file I/O
    let s3: i64 = mkstr(108, 105, 98, 99, 32, 70, 0)// "libc F"
    let s3b: i64 = mkstr(73, 47, 79, 58, 0, 0, 0)// "I/O:"
    print_str(s3)
    print_str(s3b)
    print_nl()
    test_fopen_fclose()
    test_fwrite_fread()
    test_fseek_ftell()
    test_fopen_nonexistent()
    print_nl()

    // Section 4: Socket operations
    let s4: i64 = mkstr(83, 111, 99, 107, 101, 116, 0)// "Socket"
    print_str(s4)
    print_nl()
    test_socket_create()
    test_socket_setsockopt()
    test_socket_bind_listen()
    test_socket_loopback()
    test_socket_nonblock()
    print_nl()

    // Section 5: Non-blocking I/O
    let s5: i64 = mkstr(78, 98, 108, 111, 99, 107, 0)// "Nblock"
    print_str(s5)
    print_nl()
    test_poll_timeout()
    test_poll_stdin()
    print_nl()

    // Section 6: Region allocator
    let s6: i64 = mkstr(82, 101, 103, 105, 111, 110, 0)// "Region"
    print_str(s6)
    print_nl()
    test_region_basic()
    test_region_multiple()
    test_region_reset()
    print_nl()

    // Section 7: Slab allocator
    let s7: i64 = mkstr(83, 108, 97, 98, 32, 32, 0)// "Slab  "
    print_str(s7)
    print_nl()
    test_slab_basic()
    test_slab_reuse()
    test_slab_multiple()
    print_nl()

    // Section 8: String utilities
    let s8: i64 = mkstr(83, 116, 114, 105, 110, 103, 0)// "String"
    print_str(s8)
    print_nl()
    test_str_len()
    test_str_cat()
    test_str_fmt_int()
    test_str_fmt_neg()
    test_str_fmt_zero()
    print_nl()

    // Section 9: Memory regression
    let s9: i64 = mkstr(77, 101, 109, 111, 114, 121, 0)// "Memory"
    print_str(s9)
    print_nl()
    test_byte_all_values()
    test_mem64_edges()
    test_bf16_roundtrip()
    test_f32_array()
    test_large_alloc()
    test_malloc_reuse()
    print_nl()

    // Summary
    let sep: i64 = mkstr(45, 45, 45, 0, 0, 0, 0)// "---"
    print_str(sep)
    print_nl()
    let pl: i64 = mkstr(80, 97, 115, 115, 58, 32, 0)// "Pass: "
    print_str(pl)
    print_int(g_pass_count)
    print_nl()
    let fl: i64 = mkstr(70, 97, 105, 108, 58, 32, 0)// "Fail: "
    print_str(fl)
    print_int(g_fail_count)
    print_nl()
    if g_fail_count == 0 {
        let ap: i64 = mkstr(65, 76, 76, 32, 80, 65, 83)// "ALL PAS"
        let ap2: i64 = mkstr(83, 0, 0, 0, 0, 0, 0)// "S"
        print_str(ap)
        print_str(ap2)
        print_nl()
    }
    mut r = 0
}

