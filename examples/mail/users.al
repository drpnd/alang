// examples/mail/users.al: the users of the small mail system, which the
// servers of examples/mail share: the entries of an LDIF file (lib/ldap.al)
// with uid, one or more mail addresses and a userPassword, the file that
// ldap_server.al serves.  Each user's mail is the Maildir MAILROOT/UID.
//
//   users_load("examples/mail/users.ldif")       // false: g_ldap_err says why
//   let uid = users_uid_of(str_bytes("ann@example.org"))   // "ann", or 0
//   users_check(str_bytes("ann"), password)       // true when it is right
//
// Import it as import "examples/mail/users.al" (it imports lib/ldap.al
// and lib/mailbox.al).

import "lib/ldap.al"
import "lib/mailbox.al"

let g_users: *LdapDir = 0

// Read the users of the LDIF file at path: true, or false when it cannot
// be read.
fn users_load(path: string) (ok: bool) {
    mut g_users = ldap_dir_load(path)
    mut ok = g_users != 0
}

// The first entry of the filter "(NAME=VALUE)" under every suffix, or -1.
fn users_find(name: string, value: [u8]) (r: i64) {
    mut r = -1
    // the value goes into the text of the filter with \XX for what a
    // filter would read as its own
    let t = make(Buf)
    buf_init(t, value.len + 16)
    buf_byte(t, '(')
    buf_str(t, name)
    buf_byte(t, '=')
    ldap_fvalue_put(t, value)
    buf_byte(t, ')')
    let f = make(Buf)
    buf_init(f, 64)
    if ldap_filter(f, buf_view(t)) > 0 {
        let found = ldap_dir_search(g_users, str_bytes(""), LDAP_SUB, buf_view(f))
        if found.len() > 0 { mut r = found.get(0) }
        found.free()
    }
    buf_free(t)
    buf_free(f)
    free(t)
    free(f)
}

// The uid of the user with the mail address addr (a new string), or 0.
fn users_uid_of(addr: [u8]) (uid: string) {
    mut uid = 0
    let i = users_find("mail", addr)
    if i >= 0 {
        let u = ldap_entry_first(g_users.entries.get(i), "uid")
        if u.len > 0 { mut uid = str_from(u) }
    }
}

// true when the user uid has the password.
fn users_check(uid: [u8], password: [u8]) (ok: bool) {
    mut ok = false
    let i = users_find("uid", uid)
    if i < 0 { return }
    let e = g_users.entries.get(i)
    for k in 0..ldap_entry_count(e, "userPassword") {
        if ldap_password_check(ldap_entry_value(e, "userPassword", k), password) { mut ok = true }
    }
}

// The Maildir of the user uid under root: a new string.
fn users_maildir(root: string, uid: [u8]) (r: string) {
    mut r = mb_join(root, uid)
}

// A number of the command line.
fn users_number(s: string) (r: i64) {
    mut r = 0
    for ch in str_bytes(s) {
        if ch >= '0' && ch <= '9' { mut r = r * 10 + ch - '0' }
    }
}
