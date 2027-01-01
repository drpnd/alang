// lib/sasl.al: the responses of SASL that carry a bearer token of OAuth
// 2.0, OAUTHBEARER (RFC 7628) and XOAUTH2 (the form of Google and
// Microsoft), for the clients and the servers of lib/smtp.al and
// lib/imap.al, lib/imapd.al.
//
//   import "lib/sasl.al"
//
//   sasl_bearer_put(b, SASL_OAUTHBEARER, user, host, port, token)   // a client's response
//   let ok: bool = sasl_bearer_read(v, SASL_XOAUTH2, user, token)   // a server reads one
//   sasl_bearer_error(b, SASL_OAUTHBEARER)                           // the JSON of a refusal
//
// OAUTHBEARER is "n,a=USER," (a , in the name as =2C, a = as =3D), ^A,
// pairs of key=value each ended by ^A (host, port, and auth=Bearer
// TOKEN), and ^A at the end.  XOAUTH2 is user=USER^Aauth=Bearer TOKEN^A^A.
// A server that refuses the token answers with a JSON object in base64
// (RFC 7628: {"status":"invalid_token"}; Google: "401" and its schemes),
// to which the client answers ^A (OAUTHBEARER) or nothing (XOAUTH2), and
// the login fails then.  Channel binding (p=) is not taken.
//
// Import it as import "lib/sasl.al" (it imports lib/buf.al).

import "lib/buf.al"

// The mechanisms.
const SASL_OAUTHBEARER = 1
const SASL_XOAUTH2 = 2

const SASL_TOKEN_MAX = 16384    // the most bytes of a token or a name that a server takes

// The name of the mechanism, as AUTH and AUTHENTICATE say it.
fn sasl_name(mech: i64) (r: string) {
    mut r = "XOAUTH2"
    if mech == SASL_OAUTHBEARER { mut r = "OAUTHBEARER" }
}

// The mechanism of the name w (any case), 0 for another.
fn sasl_mech(w: [u8]) (r: i64) {
    mut r = 0
    if sasl_is(w, "oauthbearer") { mut r = SASL_OAUTHBEARER }
    if sasl_is(w, "xoauth2") { mut r = SASL_XOAUTH2 }
}

fn sasl_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 'A' && c <= 'Z' { mut r = c + 32 }
}

// true when v is w (lower case) in any case of ASCII.
fn sasl_is(v: [u8], w: string) (r: bool) {
    let n: i64 = __str_len(w)
    mut r = v.len == n
    let i: i64 = 0
    while r && i < n {
        if sasl_lower(v[i]) != __byte_load(w, i) { mut r = false }
        mut i = i + 1
    }
}

// The response of a client at the end of b: the name user, the server's
// host and port (OAUTHBEARER), and the token.
fn sasl_bearer_put(b: *Buf, mech: i64, user: [u8], host: [u8], port: i64, token: [u8]) (r: i64) {
    mut r = 0
    if mech == SASL_OAUTHBEARER {
        mut r = buf_str(b, "n,a=")
        for ch in user {
            if ch == ',' {
                mut r = buf_str(b, "=2C")
            } else if ch == '=' {
                mut r = buf_str(b, "=3D")
            } else {
                mut r = buf_byte(b, ch)
            }
        }
        mut r = buf_byte(b, ',')
        mut r = buf_byte(b, 1)
        mut r = buf_str(b, "host=")
        mut r = buf_add(b, host)
        mut r = buf_byte(b, 1)
        mut r = buf_str(b, "port=")
        mut r = buf_num(b, port)
        mut r = buf_byte(b, 1)
    } else {
        mut r = buf_str(b, "user=")
        mut r = buf_add(b, user)
        mut r = buf_byte(b, 1)
    }
    mut r = buf_str(b, "auth=Bearer ")
    mut r = buf_add(b, token)
    mut r = buf_byte(b, 1)
    mut r = buf_byte(b, 1)
}

// The token of a field "auth=Bearer TOKEN" at the end of token: true when
// the field is that.  The token has no blank and no control byte.
fn sasl_auth_field(f: [u8], token: *Buf) (r: bool) {
    mut r = f.len > 12 && sasl_is(f[0..5], "auth=") && sasl_is(f[5..12], "bearer ")
    if r {
        let t: [u8] = f[12..f.len]
        // blanks in front of the token are let pass
        let a: i64 = 0
        while a < t.len && t[a] == ' ' { mut a = a + 1 }
        mut t = t[a..t.len]
        mut r = t.len > 0 && t.len <= SASL_TOKEN_MAX
        for ch in t {
            if ch <= ' ' || ch >= 127 { mut r = false }
        }
        if r { let e: i64 = buf_add(token, t) }
    }
}

// The name and the token of the response v of a client, at the ends of
// user and token: true when v is a response of the mechanism mech with a
// token.  The name may be empty (OAUTHBEARER without a=); it has no zero
// byte.
fn sasl_bearer_read(v: [u8], mech: i64, user: *Buf, token: *Buf) (ok: bool) {
    mut ok = false
    let i: i64 = 0
    let e: i64 = 0
    let had_user: bool = false
    if mech == SASL_OAUTHBEARER {
        // the header of GS2: n or y, a comma, a=NAME or nothing, a comma
        if v.len < 3 || (v[0] != 'n' && v[0] != 'y') || v[1] != ',' { return }
        mut i = 2
        if i + 1 < v.len && v[i] == 'a' && v[i + 1] == '=' {
            mut i = i + 2
            while i < v.len && v[i] != ',' {
                if v[i] == '=' && i + 2 < v.len && v[i + 1] == '2' && (v[i + 2] == 'C' || v[i + 2] == 'c') {
                    mut e = buf_byte(user, ',')
                    mut i = i + 3
                } else if v[i] == '=' && i + 2 < v.len && v[i + 1] == '3' && (v[i + 2] == 'D' || v[i + 2] == 'd') {
                    mut e = buf_byte(user, '=')
                    mut i = i + 3
                } else if v[i] == '=' || v[i] == 0 || user.len >= SASL_TOKEN_MAX {
                    return
                } else {
                    mut e = buf_byte(user, v[i])
                    mut i = i + 1
                }
            }
        }
        if i >= v.len || v[i] != ',' { return }
        mut i = i + 1
        if i >= v.len || v[i] != 1 { return }
        mut i = i + 1
    }
    // the fields, each ended by ^A, up to an empty one
    let more: bool = true
    let found: bool = false
    while more && i < v.len {
        let f: i64 = i
        while i < v.len && v[i] != 1 { mut i = i + 1 }
        if i >= v.len { return }
        let field: [u8] = v[f..i]
        mut i = i + 1
        if field.len == 0 {
            mut more = false
        } else if sasl_auth_field(field, token) {
            if found { return }
            mut found = true
        } else if mech == SASL_XOAUTH2 && field.len >= 5 && sasl_is(field[0..5], "user=") {
            let name: [u8] = field[5..field.len]
            if had_user || name.len > SASL_TOKEN_MAX { return }
            for ch in name {
                if ch == 0 { return }
            }
            mut e = buf_add(user, name)
            mut had_user = true
        }
    }
    mut ok = found && !more && i == v.len
    if mech == SASL_XOAUTH2 && !had_user { mut ok = false }
}

// The JSON with which a server refuses a token, at the end of b (not yet
// in base64).
fn sasl_bearer_error(b: *Buf, mech: i64) (r: i64) {
    if mech == SASL_OAUTHBEARER {
        mut r = buf_str(b, "{\"status\":\"invalid_token\",\"schemes\":\"bearer\"}")
    } else {
        mut r = buf_str(b, "{\"status\":\"401\",\"schemes\":\"bearer\"}")
    }
}

// The bytes at the end of b from at on cleared and left out: a secret is
// not left in memory.
fn sasl_wipe(b: *Buf, at: i64) {
    for i in at..b.len {
        __byte_store(b.ptr, i, 0)
    }
    if at < b.len { mut b.len = at }
}
