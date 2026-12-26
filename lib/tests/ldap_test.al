// The test program of lib/ldap.al, which lib/tests/ldap_check.py drives.
//
//   ldap_test serve plain|starttls|tls PORT LDIF [CHAIN.pem KEY.pem]
//       A server of the directory of the LDIF file on 127.0.0.1 (many
//       connections at once), whose administrator is
//       cn=admin,dc=example,dc=org with the password "admin secret"; it
//       prints "listening" when it is ready.
//   ldap_test client HOST PORT plain|starttls|tls ROOTS
//       A client; the lines of the standard input are steps, each prints
//       one line (texts in hex, "-" for none):
//         bind DN PASS               status text
//         search BASE SCOPE FILTER ATTRS   status count LDIF-of-the-entries refs
//         compare DN ATTR VALUE      status
//         add LDIF                   status text
//         modify DN OP ATTR VALUE [OP ATTR VALUE ...]    status (OP add, delete, replace)
//         delete DN                  status
//         rename DN NEWRDN DELETEOLD NEWSUP   status (NEWSUP "-" for none)
//         whoami                     status value
//         unbind                     closed 1
//   ldap_test local
//       Steps that need no server:
//         filter TEXT                the BER (hex), then its text again (hex), or "bad"
//         match LDIF FILTER          1, 0 or -1
//         ldif LDIF                  the entries written again as LDIF (hex), or "bad"
//         pwcheck STORED GIVEN       1 or 0
//         pwhash PASS                a userPassword of {SSHA256}
//         dn DN                      the normalized DN (hex)
//         in DN BASE SCOPE           1 or 0

import "lib/ldap.al"
import "lib/spawn.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 'a' + 10 }
}

fn unhex() (r: [u8]) {
    let w = word()
    let n = w.len / 2
    if w.len == 1 && w[0] == '-' { mut n = 0 }
    mut r = make([u8], n)
    for i in 0..n {
        mut r[i] = digit(w[2 * i]) * 16 + digit(w[2 * i + 1])
    }
}

fn unhex_str() (r: string) {
    let b = unhex()
    mut r = str_from(b)
    free(b)
}

fn num() (r: i64) {
    let w = word()
    mut r = 0
    for c in w {
        mut r = r * 10 + c - '0'
    }
}

fn hex(p: [u8]) {
    if p.len == 0 {
        print("-")
        return
    }
    let b = make(Buf)
    buf_init(b, p.len * 2 + 1)
    for c in p {
        buf_hex(b, c, 2)
    }
    print(str_from(buf_view(b)))
    buf_free(b)
    free(b)
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = w.len == str_len(s)
    for i in 0..w.len {
        if r && w[i] != str_at(s, i) { mut r = false }
    }
}

fn read_input() {
    let cap = 1 << 24
    mut g_in = make([u8], cap)
    let n = 0
    let k = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
}

fn next_line() {
    while g_at < g_in.len && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut g_at = g_at + 1
}

// === The server ===

let g_dir: *LdapDir = 0
let g_cfg: *TlsConfig = 0
let g_tls: bool = false

coro conn(fd: i64) {
    let s = ldapd_open(fd, g_cfg)
    if g_tls { ldapd_tls_now(s) }
    let go = true
    while go {
        let k = ldapd_step(s)
        if k == LDAPD_REQUEST {
            ldap_dir_answer(g_dir, s)
        } else if k == LDAPD_CLOSED {
            mut go = false
        } else if ldapd_events(s) == 4 {
            io_wait_write(fd)
        } else {
            io_wait_read(fd)
        }
    }
    ldapd_close(s)
}

coro listener(q: i64, sfd: i64) {
    while true {
        io_wait_read(sfd)
        let fd = net_accept(sfd)
        while fd >= 0 {
            spawn(q, coro_new(conn, fd))
            mut fd = net_accept(sfd)
        }
    }
}

fn serve(args: [string]) (r: i64) {
    mut r = 1
    let port = 0
    for ch in str_bytes(args[3]) {
        mut port = port * 10 + ch - '0'
    }
    mut g_dir = ldap_dir_load(args[4])
    if g_dir == 0 {
        os_eprintln(g_ldap_err)
        return
    }
    ldap_dir_admin(g_dir, "cn=admin,dc=example,dc=org", "admin secret")
    if !str_eq(args[2], "plain") {
        mut g_cfg = tls_config()
        if args.len < 7 || tls_config_files(g_cfg, args[5], args[6]) != 1 {
            os_eprintln("ldap_test: the certificate or its key cannot be read")
            return
        }
        mut g_tls = str_eq(args[2], "tls")
    }
    let sfd = net_listen(net_ipv4("127.0.0.1"), port, 64)
    if sfd < 0 {
        os_eprintln("ldap_test: cannot listen at this port")
        return
    }
    println("listening")
    let q = sched_new()
    sched_spawn(q, coro_new(listener, q, sfd))
    sched_run(q)
    mut r = 0
}

// === The client ===

fn wait_for(c: *Ldap, op: *LdapOp) {
    let turns = 0
    while !ldap_done(op) && !ldap_closed(c) && turns < 3000 {
        ldap_wait(c, 1000)
        mut turns = turns + 1
    }
}

fn status(op: *LdapOp) {
    print(ldap_status(op))
}

fn client(args: [string]) (r: i64) {
    let mode = LDAP_PLAIN
    if str_eq(args[4], "starttls") { mut mode = LDAP_STARTTLS }
    if str_eq(args[4], "tls") { mut mode = LDAP_TLS }
    let cfg: *TlsConfig = 0
    if !str_eq(args[5], "-") {
        mut cfg = tls_config()
        tls_config_roots_file(cfg, args[5])
    }
    let port = 0
    for ch in str_bytes(args[3]) {
        mut port = port * 10 + ch - '0'
    }
    let c = ldap_new(cfg, args[2], port, mode)
    read_input()
    while g_at < g_in.len {
        let w = word()
        let op: *LdapOp = 0
        if is(w, "bind") {
            let dn = unhex_str()
            mut op = ldap_bind(c, dn, unhex_str())
        } else if is(w, "search") {
            let base = unhex_str()
            let scope = num()
            let f = unhex_str()
            mut op = ldap_search(c, base, scope, f, unhex_str())
        } else if is(w, "compare") {
            let dn = unhex_str()
            let a = unhex_str()
            mut op = ldap_compare(c, dn, a, unhex_str())
        } else if is(w, "add") {
            let v = ldap_ldif_parse(unhex())
            if v != 0 && v.len() == 1 { mut op = ldap_add(c, v.get(0)) }
        } else if is(w, "modify") {
            let dn = unhex_str()
            let m = ldap_mods_new()
            let more = true
            while more {
                let o = word()
                if o.len == 0 {
                    mut more = false
                } else {
                    let k = LDAP_MOD_ADD
                    if is(o, "delete") { mut k = LDAP_MOD_DELETE }
                    if is(o, "replace") { mut k = LDAP_MOD_REPLACE }
                    let a = unhex_str()
                    ldap_mod(m, k, a, unhex_str())
                }
            }
            mut op = ldap_modify(c, dn, m)
        } else if is(w, "delete") {
            mut op = ldap_delete(c, unhex_str())
        } else if is(w, "rename") {
            let dn = unhex_str()
            let nr = unhex_str()
            let del = num() == 1
            let sup = unhex_str()
            if str_len(sup) == 0 { mut sup = 0 }
            mut op = ldap_rename(c, dn, nr, del, sup)
        } else if is(w, "whoami") {
            mut op = ldap_whoami(c)
        } else if is(w, "unbind") {
            ldap_unbind(c)
            let turns = 0
            while !ldap_closed(c) && turns < 100 {
                ldap_wait(c, 1000)
                mut turns = turns + 1
            }
            if ldap_closed(c) { println("closed 1") } else { println("closed 0") }
        }
        if op != 0 {
            wait_for(c, op)
            status(op)
            if is(w, "search") {
                print(" ")
                print(ldap_count(op))
                print(" ")
                let b = make(Buf)
                buf_init(b, 256)
                for i in 0..ldap_count(op) {
                    ldap_ldif_put(b, ldap_entry(op, i))
                }
                hex(buf_view(b))
                buf_clear(b)
                for i in 0..ldap_ref_count(op) {
                    buf_add(b, ldap_ref(op, i))
                    buf_byte(b, ' ')
                }
                print(" ")
                hex(buf_view(b))
                buf_free(b)
                free(b)
            } else if is(w, "whoami") {
                print(" ")
                hex(ldap_value(op))
            } else {
                print(" ")
                hex(ldap_text(op))
            }
            println("")
        } else if is(w, "add") {
            println("bad")
        }
        next_line()
    }
    ldap_free(c)
    mut r = 0
}

// === Without a server ===

fn local() (r: i64) {
    read_input()
    while g_at < g_in.len {
        let w = word()
        if is(w, "filter") {
            let t = unhex()
            let b = make(Buf)
            buf_init(b, 64)
            if ldap_filter(b, t) < 0 {
                println("bad")
            } else {
                hex(buf_view(b))
                print(" ")
                let x = make(Buf)
                buf_init(x, 64)
                let e = ldap_filter_text(x, buf_view(b), 0)
                hex(buf_view(x))
                println("")
            }
        } else if is(w, "match") {
            let v = ldap_ldif_parse(unhex())
            let f = make(Buf)
            buf_init(f, 64)
            let t = unhex()
            if v == 0 || v.len() != 1 || ldap_filter(f, t) < 0 {
                println("bad")
            } else {
                println(ldap_match_at(v.get(0), buf_view(f), 0, buf_len(f), 0))
            }
        } else if is(w, "ldif") {
            let v = ldap_ldif_parse(unhex())
            if v == 0 {
                println("bad")
            } else {
                let b = make(Buf)
                buf_init(b, 256)
                for e in v.items() {
                    ldap_ldif_put(b, e)
                }
                hex(buf_view(b))
                println("")
            }
        } else if is(w, "pwcheck") {
            let st = unhex()
            if ldap_password_check(st, public(unhex())) { println("1") } else { println("0") }
        } else if is(w, "pwhash") {
            let b = make(Buf)
            buf_init(b, 64)
            ldap_password_hash(b, unhex())
            println(str_from(buf_view(b)))
        } else if is(w, "dn") {
            let b = make(Buf)
            buf_init(b, 64)
            ldap_dn_norm(b, unhex())
            hex(buf_view(b))
            println("")
        } else if is(w, "in") {
            let a = ldap_dn_key(unhex())
            let b = ldap_dn_key(unhex())
            if ldap_dn_in(a, b, num()) { println("1") } else { println("0") }
        }
        next_line()
    }
    mut r = 0
}

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len >= 5 && str_eq(args[1], "serve") {
        mut r = serve(args)
    } else if args.len >= 6 && str_eq(args[1], "client") {
        mut r = client(args)
    } else if args.len >= 2 && str_eq(args[1], "local") {
        mut r = local()
    } else {
        os_eprintln("usage: ldap_test serve MODE PORT LDIF [CHAIN KEY] | client HOST PORT MODE ROOTS | local")
    }
}
