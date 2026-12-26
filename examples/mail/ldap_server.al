// examples/mail/ldap_server.al: an LDAP directory of the users of the
// mail system, from an LDIF file (lib/ldap.al).
//
//   ldap_server USERS.ldif PORT [--listen ADDRESS] [--cert CHAIN.pem KEY.pem] [--tls]
//               [--admin DN PASSWORD] [--save]
//
// It answers binds (with the userPassword of each entry), searches,
// compares and "Who am I?"; with --admin that name may add, change,
// rename and delete entries, and with --save each change is written back
// to the file.  With a certificate it offers StartTLS and takes passwords
// only after it; --tls is TLS from the first byte (ldaps, 636).
//
//   $ ./ldap_server examples/mail/users.ldif 3389 &
//   $ ./ldap_search 127.0.0.1 3389 dc=example,dc=org '(mail=ann@*)' cn mail
//
// The clients of OpenLDAP work with it as well:
//
//   $ ldapsearch -x -H ldap://127.0.0.1:3389 -b dc=example,dc=org '(uid=bob)'

import "lib/ldap.al"
import "lib/spawn.al"

let g_dir: *LdapDir = 0
let g_path: string = ""
let g_save: bool = false
let g_cfg: *TlsConfig = 0
let g_tls: bool = false

coro conn(fd: i64) {
    let s = ldapd_open(fd, g_cfg)
    if g_tls { ldapd_tls_now(s) }
    let go = true
    while go {
        let k = ldapd_step(s)
        if k == LDAPD_REQUEST {
            let op = ldapd_op(s)
            ldap_dir_answer(g_dir, s)
            // what an administrator changed goes to the file
            let change = op == LDAP_OP_ADD || op == LDAP_OP_MODIFY || op == LDAP_OP_DELETE || op == LDAP_OP_MODDN
            if g_save && change && ldap_dir_save(g_dir, g_path) < 0 {
                os_eprintln("ldap_server: the LDIF file cannot be written")
            }
        } else if k == LDAPD_CLOSED {
            mut go = false
        } else if ldapd_events(s) == 4 {
            io_wait_write(fd)
        } else if io_wait_read_for(fd, 600000) == 0 {
            mut go = false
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

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len < 3 {
        os_eprintln("usage: ldap_server USERS.ldif PORT [--listen ADDRESS] [--cert CHAIN.pem KEY.pem] [--tls] [--admin DN PASSWORD] [--save]")
        return
    }
    mut r = 1
    mut g_path = args[1]
    mut g_dir = ldap_dir_load(g_path)
    if g_dir == 0 {
        os_eprintln(g_ldap_err)
        return
    }
    let port = 0
    for ch in str_bytes(args[2]) {
        mut port = port * 10 + ch - '0'
    }
    let listen = "127.0.0.1"
    let i = 3
    while i < args.len {
        if str_eq(args[i], "--listen") && i + 1 < args.len {
            mut listen = args[i + 1]
            mut i = i + 1
        } else if str_eq(args[i], "--cert") && i + 2 < args.len {
            mut g_cfg = tls_config()
            if tls_config_files(g_cfg, args[i + 1], args[i + 2]) != 1 {
                os_eprintln("ldap_server: the certificate or its key cannot be read")
                return
            }
            mut i = i + 2
        } else if str_eq(args[i], "--tls") {
            mut g_tls = true
        } else if str_eq(args[i], "--admin") && i + 2 < args.len {
            ldap_dir_admin(g_dir, args[i + 1], args[i + 2])
            mut i = i + 2
        } else if str_eq(args[i], "--save") {
            mut g_save = true
        }
        mut i = i + 1
    }
    let address = make(NetIp)
    if net_ip_parse(str_bytes(listen), address) < 0 {
        os_eprintln("ldap_server: that is no address")
        return
    }
    let sfd = net_listen_at(address, port, 64)
    if sfd < 0 {
        os_eprintln("ldap_server: cannot listen at this address and port")
        return
    }
    println("listening")
    let q = sched_new()
    sched_spawn(q, coro_new(listener, q, sfd))
    sched_run(q)
    mut r = 0
}
