// lib/tests/secure_test.al: for lib/tests/secure_check.py.
//
//   secure_test vectors            results of X25519 and of the encryption
//                                  for a pattern
//   secure_test kem                the same of SHA-3 and ML-KEM
//   secure_test listen PORT SECRET    an echo server for one connection
//   secure_test connect PORT SECRET N  sends N bytes of the pattern and
//                                  checks that they come back
//   secure_test speed              MB/s of the encryption

import "lib/secure.al"

fn hex_line(p: i64, n: i64) (r: i64) {
    let b: *Buf = __alloca(24)
    mut r = buf_init(b, 4096)
    for i in 0..n {
        mut r = buf_hex(b, __byte_load(p, i), 2)
    }
    mut r = buf_byte(b, 10)
    mut r = __os_write(1, buf_ptr(b), buf_len(b))
    mut r = buf_free(b)
}

fn pattern(i: i64) (r: i64) {
    mut r = (i * 7 + i / 3 + i / 1000) & 255
}

// 32 bytes that are the digest of the number i.
fn digest_of(i: i64) (r: [u8]) {
    let m: i64 = __malloc(64)
    __mem_store(m + 32, i)
    mut r = view([u8], m, 32)
    let e: i64 = sha256(view([u8], m + 32, 8), r)
}

fn vectors() (r: i64) {
    let data: [u8] = make([u8], 65536)
    let enc: [u8] = make([u8], 65536)
    let back: [u8] = make([u8], 65536)
    let h: [u8] = make([u8], 65)
    let k: i64 = 0
    let n: i64 = 0
    for i in 0..data.len {
        mut data[i] = pattern(i)
    }
    for i in 0..40 {
        // the test shows the secret that it has computed
        mut r = x25519(public(h), digest_of(2 * i), digest_of(2 * i + 1))
        mut r = hex_line(h.ptr, 32)
    }
    while k < 330 {
        mut n = k
        if k > 320 {
            // the largest text of a record, and some below it
            mut n = 65519 - (k - 321) * 1000
        }
        let key: [u8] = digest_of(k)
        mut r = secure_seal(key.ptr, k * 4294967297, data[..k % 40], data.ptr, n, enc.ptr)
        mut r = sha256_hex(enc[..n + 16], h)
        __print_str_ln(h.ptr)
        let ok: i64 = secure_open(key.ptr, k * 4294967297, data[..k % 40], enc.ptr, n + 16, back.ptr)
        for i in 0..n {
            if back[i] != data[i] {
                mut ok = 0
            }
        }
        // a changed bit anywhere, another number or other data beside it
        let i: i64 = 0
        while i < n + 16 {
            mut enc[i] = enc[i] ^ (1 << (i & 7))
            if secure_open(key.ptr, k * 4294967297, data[..k % 40], enc.ptr, n + 16, back.ptr) == 1 {
                mut ok = 0
            }
            mut enc[i] = enc[i] ^ (1 << (i & 7))
            mut i = i + 1 + n / 400
        }
        if secure_open(key.ptr, k * 4294967297 + 1, data[..k % 40], enc.ptr, n + 16, back.ptr) == 1 {
            mut ok = 0
        }
        if secure_open(key.ptr, k * 4294967297, data[..k % 40 + 1], enc.ptr, n + 16, back.ptr) == 1 {
            mut ok = 0
        }
        println(ok)
        mut k = k + 1
    }
    mut r = 0
}

fn kem() (r: i64) {
    let data: [u8] = make([u8], 300)
    let out: [u8] = make([u8], 1024)
    let h: [u8] = make([u8], 65)
    let keys: [u8] = make([u8], 1184 + 2400)
    let text: [u8] = make([u8], 1088 + 32)
    let seed: [u8] = make([u8], 64)
    for i in 0..data.len {
        mut data[i] = pattern(i)
    }
    for k in 0..300 {
        mut r = sha3_256(data[..k], out)
        mut r = sha3_512(data[..k], out[32..])
        mut r = shake128(data[..k], out[96..97 + k])
        mut r = shake256(data[..k], out[97 + k..98 + 2 * k])
        mut r = sha256_hex(out[..98 + 2 * k], h)
        __print_str_ln(h.ptr)
    }
    let ek: [u8] = keys[..1184]
    let dk: [u8] = keys[1184..]
    for i in 0..20 {
        mut r = buf_copy(seed.ptr, digest_of(4 * i).ptr, 32)
        mut r = buf_copy(seed.ptr + 32, digest_of(4 * i + 1).ptr, 32)
        mut r = mlkem_keys(seed, ek, dk)
        mut r = sha256_hex(public(keys), h)
        __print_str_ln(h.ptr)
        mut r = mlkem_wrap(ek, digest_of(4 * i + 2), text[..1088], public(text[1088..]))
        mut r = sha256_hex(text, h)
        __print_str_ln(h.ptr)
        mut r = mlkem_unwrap(dk, text[..1088], public(out[..32]))
        mut r = hex_line(out.ptr, 32)
        mut text[i * 57] = text[i * 57] ^ (1 << (i & 7))
        mut r = mlkem_unwrap(dk, text[..1088], public(out[..32]))
        mut r = hex_line(out.ptr, 32)
    }
    // a number of the key that is 3329 or more
    mut ek[0] = 1
    mut ek[1] = (ek[1] & 240) | 13
    println(mlkem_wrap(ek, digest_of(0), text[..1088], public(text[1088..])))
    mut ek[0] = 255
    mut ek[1] = 255
    println(mlkem_wrap(ek, digest_of(0), text[..1088], public(text[1088..])))
    mut ek[0] = 0
    mut ek[1] = (ek[1] & 240) | 13
    println(mlkem_wrap(ek, digest_of(0), text[..1088], public(text[1088..])))
    mut r = 0
}

// Send all n bytes at address p.
fn send_all(s: *Secure, fd: i64, p: i64, n: i64) (r: i64) {
    let at: i64 = 0
    let e: i64 = 0
    mut r = 0
    while at < n && r == 0 {
        mut e = secure_send(s, fd, p + at, n - at)
        if e > 0 {
            mut at = at + e
        }
        if e == 0 - 1 {
            mut e = __io_wait(fd, 4)
        }
        if e == 0 - 2 {
            mut r = 0 - 1
        }
    }
    while secure_left(s) > 0 && r == 0 {
        mut e = __io_wait(fd, 4)
        if secure_push(s, fd) < 0 {
            mut r = 0 - 1
        }
    }
}

fn listen(port: i64, secret: [u8]) (r: i64) {
    let b: *Buf = __alloca(24)
    let sfd: i64 = net_listen(net_ipv4("127.0.0.1"), port, 8)
    let e: i64 = __io_wait(sfd, 1)
    let fd: i64 = net_accept(sfd)
    let s = secure_new(0, secret)
    let n: i64 = 1
    mut e = buf_init(b, 4096)
    while n != 0 && n != 0 - 2 {
        mut n = secure_recv(s, fd, b)
        if n == 0 - 1 {
            mut e = __io_wait(fd, 1)
        }
        if n > 0 {
            mut e = send_all(s, fd, buf_ptr(b), buf_len(b))
            mut e = buf_clear(b)
        }
    }
    if n == 0 {
        __print_str_ln("closed")
    } else {
        __print_str_ln("refused")
    }
    mut r = secure_free(s)
    mut r = net_close(fd)
    mut r = net_close(sfd)
}

fn connect(port: i64, secret: [u8], total: i64) (r: i64) {
    let ip: i64 = __alloca(16)
    let b: *Buf = __alloca(24)
    let data: [u8] = make([u8], 100000)
    let e: i64 = net_ip_parse(view([u8], "127.0.0.1", 9), ip)
    let fd: i64 = net_connect(ip, port)
    let s = secure_new(1, secret)
    let sent: i64 = 0
    let got: i64 = 0
    let ok: i64 = 1
    mut e = __io_wait(fd, 4)
    mut e = net_connected(fd)
    mut e = buf_init(b, 4096)
    mut e = secure_push(s, fd)
    while got < total && ok == 1 {
        if secure_ready(s) == 1 && sent < total && sent - got < 1000000 {
            let n: i64 = total - sent
            if n > data.len {
                mut n = 1 + (sent * 7919) % data.len
            }
            for i in 0..n {
                mut data[i] = pattern(sent + i)
            }
            if n == 1 {
                mut e = secure_alive(s, fd, 0)
            }
            mut e = send_all(s, fd, data.ptr, n)
            if e < 0 {
                mut ok = 0
            }
            mut sent = sent + n
        }
        let n: i64 = secure_recv(s, fd, b)
        if n == 0 || n == 0 - 2 {
            mut ok = 0
        }
        if n == 0 - 1 && (sent > got || secure_ready(s) == 0) {
            // (with the end of the handshake it is this side's turn)
            mut e = __io_wait(fd, 1)
        }
        if n > 0 {
            let t: [u8] = buf_view(b)
            for i in 0..t.len {
                if t[i] != pattern(got + i) {
                    mut ok = 0
                }
            }
            mut got = got + t.len
            mut e = buf_clear(b)
        }
    }
    if ok == 1 {
        __print_str_ln("ok")
    } else {
        __print_str_ln("refused")
    }
    mut r = secure_free(s)
    mut r = net_close(fd)
}

fn speed() (r: i64) {
    let key: [u8] = digest_of(1)
    let d: [u8] = make([u8], 65536)
    let t: i64 = __clock_ns()
    for i in 0..2000 {
        mut r = secure_seal(key.ptr, i, key[..0], d.ptr, 65519, d.ptr)
    }
    println(65519 * 2000 * 1000 / (__clock_ns() - t))
    mut t = __clock_ns()
    for i in 0..200 {
        mut r = x25519(key, key, digest_of(2))
    }
    println((__clock_ns() - t) / 200)
}

fn arg(args: [string], i: i64) (r: [u8]) {
    let p: string = args[i]
    mut r = view([u8], p, buf_cstr_len(p))
}

fn number(s: [u8]) (r: i64) {
    mut r = 0
    for i in 0..s.len {
        mut r = r * 10 + s[i] - '0'
    }
}

fn main(args: [string]) (r: i32) {
    let e: i64 = 0
    if args.len < 2 {
        __print_str_ln("secure_test vectors|listen|connect|speed")
    } else {
        let what: i64 = arg(args, 1)[0]
        if what == 'v' {
            mut e = vectors()
        }
        if what == 'k' {
            mut e = kem()
        }
        if what == 's' {
            mut e = speed()
        }
        if what == 'l' {
            mut e = listen(number(arg(args, 2)), arg(args, 3))
        }
        if what == 'c' {
            mut e = connect(number(arg(args, 2)), arg(args, 3), number(arg(args, 4)))
        }
    }
    mut r = 0
}
