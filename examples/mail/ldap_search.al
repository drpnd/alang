// examples/mail/ldap_search.al: a search of an LDAP directory, whose
// entries it prints as LDIF (lib/ldap.al).
//
//   ldap_search HOST PORT BASE FILTER [ATTRIBUTE]... [--bind DN PASSWORD]
//               [--starttls CA.pem | --tls CA.pem] [--one | --base]
//
// FILTER is a filter of RFC 4515, "(&(objectClass=person)(mail=*))"; the
// attributes are those to print (none: all).  It binds with --bind, or
// asks anonymously; --starttls and --tls protect the connection, with the
// roots of CA.pem (- for those of the system).  The scope is the whole
// tree under BASE, or with --one the entries right under it, with --base
// BASE alone.  It ends with 0, or with 1 and the result code of the
// server on the standard error.
//
//   $ ./ldap_search 127.0.0.1 3389 dc=example,dc=org '(uid=ann)' cn mail
//   dn: uid=ann,ou=people,dc=example,dc=org
//   cn: Ann Example
//   mail: ann@example.org

import "lib/ldap.al"

fn main(args: [string]) (r: i64) {
    mut r = 2
    if args.len < 5 {
        os_eprintln("usage: ldap_search HOST PORT BASE FILTER [ATTRIBUTE]... [--bind DN PASSWORD] [--starttls CA.pem | --tls CA.pem] [--one | --base]")
        return
    }
    let port = 0
    for ch in str_bytes(args[2]) {
        mut port = port * 10 + ch - '0'
    }
    let attrs = make(Buf)
    buf_init(attrs, 64)
    let dn: string = 0
    let pw: string = 0
    let mode = LDAP_PLAIN
    let roots: string = 0
    let scope = LDAP_SUB
    let i = 5
    while i < args.len {
        if str_eq(args[i], "--bind") && i + 2 < args.len {
            mut dn = args[i + 1]
            mut pw = args[i + 2]
            mut i = i + 2
        } else if (str_eq(args[i], "--starttls") || str_eq(args[i], "--tls")) && i + 1 < args.len {
            mut mode = LDAP_STARTTLS
            if str_eq(args[i], "--tls") { mut mode = LDAP_TLS }
            mut roots = args[i + 1]
            mut i = i + 1
        } else if str_eq(args[i], "--one") {
            mut scope = LDAP_ONE
        } else if str_eq(args[i], "--base") {
            mut scope = LDAP_BASE
        } else {
            buf_str(attrs, args[i])
            buf_byte(attrs, ' ')
        }
        mut i = i + 1
    }
    let cfg: *TlsConfig = 0
    if mode != LDAP_PLAIN {
        mut cfg = tls_config()
        if str_eq(roots, "-") { tls_config_system_roots(cfg) } else { tls_config_roots_file(cfg, roots) }
    }
    let c = ldap_new(cfg, args[1], port, mode)
    let b: *LdapOp = 0
    if dn != 0 { mut b = ldap_bind(c, dn, pw) }
    let s = ldap_search(c, args[3], scope, args[4], str_from(buf_view(attrs)))
    ldap_unbind(c)
    while !ldap_closed(c) && ldap_wait(c, 30000) { }
    mut r = 1
    let op = s
    if b != 0 && !ldap_ok(b) { mut op = b }
    if ldap_ok(op) {
        let out = make(Buf)
        buf_init(out, 4096)
        for k in 0..ldap_count(s) {
            ldap_ldif_put(out, ldap_entry(s, k))
        }
        os_write_all(os_stdout(), buf_view(out))
        mut r = 0
    } else {
        os_write_str(os_stderr(), "ldap_search: ")
        if ldap_status(op) < 0 {
            os_eprintln(g_ldap_err)
        } else {
            os_write_str(os_stderr(), str_of_int(ldap_status(op)))
            os_write_str(os_stderr(), " ")
            os_write_all(os_stderr(), ldap_text(op))
            os_eprintln("")
        }
    }
    ldap_free(c)
}
