// lib/tests/overlay_test.al: lib/overlay.al, for lib/tests/overlay_check.py.
//
//   overlay_test listen PORT DIR [HOW]    one connection that comes
//   overlay_test connect PORT DIR [HOW]   one connection to PORT
//
// DIR has the files of a node: node.key, node.crt, issuer.crt, root.crt,
// root.id (the hex of the id of the root it trusts), network (its name),
// now (the time, seconds), and, if there, policy.doc, map.doc, deny.doc
// and local (a local policy).  Each side sends its hello and checks the
// other's, then prints "peer NAME ROLES GROUPS DENYSEQ" or "refused WHY",
// and for the actions run, standby, status and link "ACTION 1" or 0.  HOW
// is a mischief of this side: side (a hello of the other side), sig (a
// changed signature), replay (the hello of another connection).
//
//   overlay_test still DIR NAME_CERT_HEX NOW    with the map of DIR: "1
//   UNTIL" when the node of the certificate still holds at NOW, else 0

import "lib/overlay.al"

fn file(dir: [u8], name: string) (r: [u8]) {
    let b: *Buf = cert_buf(256)
    let e: i64 = buf_add(b, dir)
    mut e = buf_byte(b, '/')
    mut e = buf_str(b, name)
    mut e = buf_byte(b, 0)
    let fd: i64 = __os_open(buf_ptr(b), 0)
    mut r = view([u8], 0, 0)
    if fd >= 0 {
        let p: i64 = __malloc(1 << 21)
        let n: i64 = 0
        let k: i64 = 1
        while k > 0 {
            mut k = __os_read(fd, p + n, (1 << 21) - n)
            if k > 0 { mut n = n + k }
        }
        mut e = __os_close(fd)
        mut r = view([u8], p, n)
    }
    cert_buf_free(b)
}

fn number(s: [u8]) (r: i64) {
    mut r = 0
    for i in 0..s.len {
        if s[i] >= '0' && s[i] <= '9' { mut r = r * 10 + s[i] - '0' }
    }
}

fn trim(s: [u8]) (r: [u8]) {
    mut r = s
    while r.len > 0 && (r[r.len - 1] == 10 || r[r.len - 1] == 32) { mut r = r[0..r.len - 1] }
}

fn arg(args: [string], i: i64) (r: [u8]) {
    mut r = view([u8], args[i], __str_len(args[i]))
}

// The node of the folder dir at the time now; 0 when it does not hold.
fn load(dir: [u8], now: i64) (r: *OvSelf) {
    let k: *CertKey = cert_key_load(file(dir, "node.key"))
    mut r = 0
    if k == 0 {
        __print_str_ln("refused no key")
    } else {
        mut r = ov_self_new(trim(file(dir, "network")), k)
        let id: [u8] = make([u8], 32)
        let e: bool = cert_unhex(trim(file(dir, "root.id")), id)
        if !ov_self_set(r, file(dir, "node.crt"), file(dir, "issuer.crt"), file(dir, "root.crt"), id, now) {
            print("refused own ")
            __print_str_ln(g_ov_why)
            mut r = 0
        } else {
            let docs: [string] = ["policy.doc", "map.doc", "deny.doc"]
            for i in 0..3 {
                let d: [u8] = file(dir, docs[i])
                if d.len > 0 && !ov_take(r, d, now) {
                    print("doc ")
                    __print_str_ln(g_ov_why)
                }
            }
            let l: [u8] = file(dir, "local")
            let e2: i64 = buf_add(r.local, l)
        }
    }
}

fn send_all(s: *Secure, fd: i64, p: i64, n: i64) (r: i64) {
    let at: i64 = 0
    let e: i64 = 0
    mut r = 0
    while at < n && r == 0 {
        mut e = secure_send(s, fd, p + at, n - at)
        if e > 0 { mut at = at + e }
        if e == 0 - 1 { mut e = __io_wait(fd, 4) }
        if e == 0 - 2 { mut r = 0 - 1 }
    }
    while secure_left(s) > 0 && r == 0 {
        mut e = __io_wait(fd, 4)
        if secure_push(s, fd) < 0 { mut r = 0 - 1 }
    }
}

// Both hellos on the connection fd, and what the other side may do.
fn talk(me: *OvSelf, fd: i64, connects: i64, how: [u8], now: i64) (r: i64) {
    let s: *Secure = secure_new2(connects, me.psk)
    let got: *Buf = cert_buf(4096)
    let out: *Buf = cert_buf(16384)
    let e: i64 = secure_push(s, fd)
    let sent: bool = false
    let done: bool = false
    mut r = 0
    while !done {
        if secure_ready(s) == 1 && !sent {
            mut e = ov_hello(me, s, connects, out)
            let v: [u8] = buf_view(out)
            if cert_is(how, "side") {
                // the field of the side: after the two certificates
                let at: i64 = 12
                for i in 0..2 {
                    mut at = at + 3 + v[at + 1] * 256 + v[at + 2]
                }
                mut v[at + 3] = 3 - v[at + 3]
            }
            if cert_is(how, "sig") {
                mut v[v.len - 100] = v[v.len - 100] ^ 1
            }
            if cert_is(how, "replay") {
                // signed over the digest of another connection
                mut out.len = 0
                let other: *Secure = secure_new2(connects, me.psk)
                mut other.hash = s.hash
                mut other.hash.a = other.hash.a ^ 1
                mut e = ov_hello(me, other, connects, out)
            }
            mut e = send_all(s, fd, out.ptr, out.len)
            mut sent = true
        }
        let n: i64 = secure_recv(s, fd, got)
        if n == 0 || n == 0 - 2 {
            __print_str_ln("refused the connection ended")
            mut done = true
        } else if n == 0 - 1 && ov_hello_len(buf_view(got)) == 0 && (sent || secure_ready(s) == 0) {
            // (with the end of the handshake it is this side's turn)
            mut e = __io_wait(fd, 1)
        }
        let k: i64 = ov_hello_len(buf_view(got))
        if !done && k < 0 {
            __print_str_ln("refused no hello")
            mut done = true
        } else if !done && k > 0 {
            let p: *OvPeer = make(OvPeer)
            if ov_hello_check(me, s, connects, buf_view(got)[0..k], now, p) {
                let b: *Buf = cert_buf(256)
                mut e = buf_str(b, "peer ")
                mut e = buf_add(b, p.node.name)
                mut e = buf_byte(b, ' ')
                mut e = cert_roles_text(b, p.node.roles)
                mut e = buf_str(b, " [")
                mut e = buf_add(b, p.node.groups)
                mut e = buf_str(b, "] ")
                mut e = buf_num(b, p.deny_seq)
                mut e = buf_byte(b, 0)
                __print_str_ln(buf_ptr(b))
                let acts: [string] = ["run", "standby", "status", "link"]
                for i in 0..4 {
                    print(acts[i])
                    if ov_permits(me, acts[i], p.node) {
                        println(" 1")
                    } else {
                        println(" 0")
                    }
                }
                cert_buf_free(b)
            } else {
                print("refused ")
                __print_str_ln(g_ov_why)
            }
            ov_peer_free(p)
            mut done = true
        }
    }
    // a little time for the other side to read before the end
    if sent { mut e = __io_wait_until(fd, 1, __clock_ns() + 300000000) }
    mut e = net_close(fd)
}

fn main(args: [string]) (r: i32) {
    mut r = 0
    let cmd: [u8] = arg(args, 1)
    if cert_is(cmd, "listen") || cert_is(cmd, "connect") {
        let port: i64 = number(arg(args, 2))
        let dir: [u8] = arg(args, 3)
        let how: [u8] = view([u8], "", 0)
        if args.len > 4 { mut how = arg(args, 4) }
        let now: i64 = number(file(dir, "now"))
        let me: *OvSelf = load(dir, now)
        if me == 0 {
            mut r = 1
        } else if cert_is(cmd, "listen") {
            let sfd: i64 = net_listen(net_ipv4("127.0.0.1"), port, 8)
            __print_str_ln("listening")
            let e: i64 = __io_wait(sfd, 1)
            let fd: i64 = net_accept(sfd)
            mut e = talk(me, fd, 0, how, now)
            mut e = net_close(sfd)
        } else {
            let ip: i64 = __alloca(16)
            let e: i64 = net_ip_parse(view([u8], "127.0.0.1", 9), ip)
            let fd: i64 = net_connect(ip, port)
            mut e = __io_wait(fd, 4)
            mut e = net_connected(fd)
            mut e = talk(me, fd, 1, how, now)
        }
    } else if cert_is(cmd, "still") {
        let dir: [u8] = arg(args, 2)
        let now: i64 = number(arg(args, 4))
        let me: *OvSelf = load(dir, number(file(dir, "now")))
        let p: *OvPeer = make(OvPeer)
        let h: [u8] = arg(args, 3)
        let raw: [u8] = make([u8], h.len / 2)
        let e: bool = cert_unhex(h, raw)
        mut p.node = make(Cert)
        if me != 0 && cert_parse(raw, p.node) {
            mut p.until = p.node.not_after
            if ov_still(me, p, now) {
                print("1 ")
                println(p.until)
            } else {
                println("0")
            }
        }
    }
}
