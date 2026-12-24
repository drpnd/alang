// lib/mailauth.al: the checks of a mail's sender at once, SPF, DKIM and
// DMARC, and their results as an Authentication-Results field (RFC 8601).
//
//   import "lib/mailauth.al"
//
//   let c: *DnsConf = dns_conf()
//   let psl: *DmarcPsl = dmarc_psl_file("public_suffix_list.dat")
//   // after an SMTP server took a message (lib/smtp.al):
//   let a: *MailAuth = mailauth_check(c, psl, smtpd_data(s), ip, helo, smtpd_from(s), mail_text("mx.example.org"), 8)
//   a.spf.result, a.dkim[0..a.dkim_count], a.dmarc.result   // the values
//   let b = make(Buf)
//   mailauth_field(a, mail_text("mx.example.org"), b)       // the field, with CR LF
//   mailauth_free(a)
//
// mailauth_check makes the SPF check of MAIL FROM (or of HELO for a
// bounce) for the client's address ip, checks the DKIM signatures of the
// message (max of them at most), and DMARC with both; the time it takes is
// that of the lookups in DNS, which hold the thread (lib/dns.al).  The
// field is
//
//   Authentication-Results: mx.example.org;
//   	spf=pass smtp.mailfrom=example.com;
//   	dkim=pass header.d=example.com header.s=sel header.b=abcdEFGH1234;
//   	dmarc=pass (p=reject) header.from=example.com
//
// with dkim=none for a message without a signature, a reason="..." after
// each result that is not a pass, smtp.helo= when the identity of SPF was
// the name of HELO, and every value that is no token of RFC 2045 quoted;
// the bytes of the message come into it only as tokens or quoted strings,
// never as the end of a line.  A server that adds it removes fields of
// this name with its own authserv-id that came with the message (RFC
// 8601, 5): mailauth_strip does that.
//
// Import it as import "lib/mailauth.al" (it imports lib/dmarc.al and what
// that imports).

import "lib/dmarc.al"

struct MailAuth {
    spf: SpfResult,
    dkim: [DkimResult],
    dkim_count: i64,
    dmarc: DmarcResult
}

// The checks of the message msg that the client at ip sent with the
// name helo and the envelope's sender mail_from, to the receiver: a new
// MailAuth that mailauth_free gives back.
fn mailauth_check(c: *DnsConf, psl: *DmarcPsl, msg: [u8], ip: *NetIp, helo: [u8], mail_from: [u8], receiver: [u8], max: i64) (r: *MailAuth) {
    mut r = make(MailAuth)
    let k: i64 = spf_check(c, ip, helo, mail_from, receiver, &r.spf)
    let n: i64 = max
    if n < 1 { mut n = 1 }
    mut r.dkim = make([DkimResult], n)
    mut r.dkim_count = dkim_verify(c, msg, r.dkim)
    mut k = dmarc_check(c, psl, msg, &r.spf, r.dkim, r.dkim_count, &r.dmarc)
}

fn mailauth_free(a: *MailAuth) {
    spf_result_free(&a.spf)
    dkim_results_free(a.dkim, a.dkim_count)
    free(a.dkim)
    dmarc_result_free(&a.dmarc)
    free(a)
}

// true when the byte c may be in a token of RFC 2045 (no space, no
// control, none of ()<>@,;:\"/[]?=).
fn mailauth_tokenc(c: i64) (r: bool) {
    mut r = c > 32 && c < 127
    let s: string = "()<>@,;:\\\"/[]?="
    for i in 0..str_len(s) {
        if c == str_at(s, i) { mut r = false }
    }
}

// The value v at the end of b: as it is when it is a token, else as a
// quoted string (a byte that is no character there becomes ?).
fn mailauth_value(b: *Buf, v: [u8]) (r: i64) {
    let token: bool = v.len > 0
    for i in 0..v.len {
        if !mailauth_tokenc(v[i]) { mut token = false }
    }
    if token {
        mut r = buf_add(b, v)
        return
    }
    mut r = buf_byte(b, '"')
    for i in 0..v.len {
        let c: i64 = v[i]
        if c == '"' || c == '\\' {
            mut r = buf_byte(b, '\\')
            mut r = buf_byte(b, c)
        } else if c < 32 || c == 127 {
            mut r = buf_byte(b, '?')
        } else {
            mut r = buf_byte(b, c)
        }
    }
    mut r = buf_byte(b, '"')
}

// " reason=..." for a result that is not a pass.
fn mailauth_reason(b: *Buf, result: i64, why: string) (r: i64) {
    mut r = 1
    if result != AUTH_PASS && str_len(why) > 0 {
        mut r = buf_str(b, " reason=")
        mut r = mailauth_value(b, mail_text(why))
    }
}

// The field Authentication-Results of the checks a by the server authserv
// at the end of b, with CR LF after it: 1, or 0 without memory.
fn mailauth_field(a: *MailAuth, authserv: [u8], b: *Buf) (r: i64) {
    mut r = buf_str(b, "Authentication-Results: ")
    mut r = mailauth_value(b, authserv)
    // SPF
    mut r = buf_str(b, ";\r\n\tspf=")
    mut r = buf_str(b, auth_word(a.spf.result))
    mut r = mailauth_reason(b, a.spf.result, a.spf.why)
    if a.spf.domain.len > 0 {
        if a.spf.helo {
            mut r = buf_str(b, " smtp.helo=")
        } else {
            mut r = buf_str(b, " smtp.mailfrom=")
        }
        mut r = mailauth_value(b, a.spf.domain)
    }
    // DKIM
    if a.dkim_count == 0 {
        mut r = buf_str(b, ";\r\n\tdkim=none")
    }
    for i in 0..a.dkim_count {
        let d: DkimResult = a.dkim[i]
        mut r = buf_str(b, ";\r\n\tdkim=")
        mut r = buf_str(b, auth_word(d.result))
        mut r = mailauth_reason(b, d.result, d.why)
        if d.domain.len > 0 {
            mut r = buf_str(b, " header.d=")
            mut r = mailauth_value(b, d.domain)
        }
        if d.selector.len > 0 {
            mut r = buf_str(b, " header.s=")
            mut r = mailauth_value(b, d.selector)
        }
        if d.b.len > 0 {
            mut r = buf_str(b, " header.b=")
            mut r = mailauth_value(b, d.b)
        }
    }
    // DMARC
    mut r = buf_str(b, ";\r\n\tdmarc=")
    mut r = buf_str(b, auth_word(a.dmarc.result))
    if a.dmarc.has_record {
        mut r = buf_str(b, " (p=")
        mut r = buf_str(b, dmarc_word(a.dmarc.policy))
        mut r = buf_byte(b, ')')
    }
    mut r = mailauth_reason(b, a.dmarc.result, a.dmarc.why)
    if a.dmarc.from.len > 0 {
        mut r = buf_str(b, " header.from=")
        mut r = mailauth_value(b, a.dmarc.from)
    }
    mut r = buf_str(b, "\r\n")
}

// The message msg without the fields Authentication-Results whose
// authserv-id is authserv (in any case), at the end of b: how many it
// left out.
fn mailauth_strip(msg: [u8], authserv: [u8], b: *Buf) (r: i64) {
    mut r = 0
    let h: *MailHead = mail_head(msg, 100000)
    let at: i64 = 0
    let k: i64 = 0
    for i in 0..h.count {
        let f: MailField = h.fields[i]
        if mail_is(f.name, "authentication-results") {
            // the first word of the value, before ; or white space
            let v: [u8] = f.value
            let s: i64 = 0
            while s < v.len && dkim_fws(v[s]) {
                mut s = s + 1
            }
            let e: i64 = s
            while e < v.len && v[e] != ';' && !dkim_fws(v[e]) {
                mut e = e + 1
            }
            if mail_same(v[s..e], authserv) {
                // the field from its start to the start of the next line
                let fs: i64 = f.raw.ptr - msg.ptr
                let fe: i64 = fs + f.raw.len
                if fe < msg.len && msg[fe] == '\r' { mut fe = fe + 1 }
                if fe < msg.len && msg[fe] == '\n' { mut fe = fe + 1 }
                mut k = buf_add(b, msg[at..fs])
                mut at = fe
                mut r = r + 1
            }
        }
    }
    mut k = buf_add(b, msg[at..msg.len])
    mail_head_free(h)
}
