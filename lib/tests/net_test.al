// lib/tests/net_test.al FILE: the lines of FILE, each one of
//   ip TEXT              the address in TEXT (net_ip_parse): "4 HEX TEXT"
//                        or "6 HEX TEXT" (the 16 bytes in hex and the text
//                        net_ip_text writes), or "-1"
//   net TEXT             the network in TEXT (net_cidr_parse): "BITS HEX",
//                        or "-1"
//   acl RULES ADDRESS    the answer of an access list: RULES are "+NET"
//                        (allow) and "-NET" (deny) separated by ";", the
//                        address is that of a client: "1" allowed, "0"
//                        denied, or "-1" when a rule is no network
// answered on a line of its own.  lib/tests/net_check.py compares the
// lines with what Python's ipaddress module says.

import "lib/net.al"
import "lib/buf.al"

// The 16 bytes at a in hex.
fn put_hex16(b: i64, a: i64) (r: i64) {
    let i: i64 = 0
    while i < 16 {
        mut r = buf_hex(b, __byte_load(a, i), 2)
        mut i = i + 1
    }
}

fn main(argc: i64, argv: i64) (r: i64) {
    let path: i64 = __mem_load(argv + 8)
    let fd: i64 = __os_open(path, 0)
    let size: i64 = __os_seek(fd, 0, 2)
    let m: [u8] = make([u8], 0)
    if size > 0 {
        mut m = view([u8], __os_map_file(fd, size), size)
    }
    mut r = __os_close(fd)
    let b: i64 = __malloc(24)
    mut r = buf_init(b, 4096)
    let a: i64 = __malloc(16)
    let txt: [u8] = make([u8], 64)
    let s: i64 = 0
    let i: i64 = 0
    while i < size {
        if m[i] == 10 {
            let t: [u8] = m[s..i]
            if t.len > 3 && t[0] == 'i' && t[1] == 'p' && t[2] == ' ' {
                let k: i64 = net_ip_parse(t[3..], a)
                mut r = buf_num(b, k)
                if k > 0 {
                    mut r = buf_byte(b, ' ')
                    mut r = put_hex16(b, a)
                    mut r = buf_byte(b, ' ')
                    mut r = buf_add(b, txt[..net_ip_text(a, txt)])
                }
            }
            if t.len > 4 && t[0] == 'n' && t[1] == 'e' && t[2] == 't' {
                let k: i64 = net_cidr_parse(t[4..], a)
                mut r = buf_num(b, k)
                if k >= 0 {
                    mut r = buf_byte(b, ' ')
                    mut r = put_hex16(b, a)
                }
            }
            if t.len > 4 && t[0] == 'a' && t[1] == 'c' && t[2] == 'l' {
                // the rules up to the last space, then the address
                let sp: i64 = t.len - 1
                while sp > 4 && t[sp] != ' ' {
                    mut sp = sp - 1
                }
                let acl: i64 = net_acl_new()
                let ok: i64 = 1
                let j: i64 = 4
                let st: i64 = 4
                while j <= sp {
                    let end: i64 = 0
                    if j == sp {
                        mut end = 1
                    } else {
                        if t[j] == ';' {
                            mut end = 1
                        }
                    }
                    if end == 1 {
                        if j > st + 1 {
                            let allow: i64 = 0
                            if t[st] == '+' {
                                mut allow = 1
                            }
                            if net_acl_add(acl, allow, t[st + 1..j]) < 1 {
                                mut ok = 0
                            }
                        }
                        mut st = j + 1
                    }
                    mut j = j + 1
                }
                if ok == 1 {
                    if net_ip_parse(t[sp + 1..], a) < 0 {
                        mut ok = 0
                    }
                }
                if ok == 1 {
                    mut r = buf_num(b, net_acl_allows(acl, a))
                    // the rules as text, to check net_acl_text
                    let k: i64 = 0
                    while k < net_acl_count(acl) {
                        mut r = buf_byte(b, ';')
                        mut r = buf_add(b, txt[..net_acl_text(acl, k, txt)])
                        mut k = k + 1
                    }
                } else {
                    mut r = buf_str(b, "-1")
                }
            }
            mut r = buf_byte(b, 10)
            mut s = i + 1
        }
        mut i = i + 1
    }
    mut r = __os_write(1, buf_ptr(b), buf_len(b))
    mut r = 0
}
