// lib/tests/mailauth_test.al: lib/base64.al, lib/mail.al, lib/spf.al,
// lib/dkim.al, lib/dmarc.al and lib/mailauth.al by commands on the
// standard input, one per line, for lib/tests/mailauth_check.py.  Each
// prints one line; bytes are written in hex ("-" for none).
//
//   conf TEXT...                the configuration of DNS is this text of a
//                               resolv.conf, "|" for the ends of lines
//   psl FILE                    the list of public suffixes of the file
//   nopsl                       no list
//   b64 HEX                     b64_into of the text: the bytes, or -1
//   b64put HEX                  b64_put of the bytes: the text
//   addrs HEX                   mail_addrs: n, then name|local|domain|group
//                               of each, in hex, then the mailbox again
//   head FILE                   mail_head: count bad body, then each raw
//   org NAME                    dmarc_org
//   spf IP HELO FROM            spf_check: result domain lookups why exp
//                               ("-" for an empty HELO or FROM)
//   helo IP HELO                spf_helo
//   dkim FILE NOW MAX           dkim_verify_at: n, then for each:
//                               result d s i alg bits testing b why
//   auth FILE IP HELO FROM      mailauth_check: the field, | for CR LF,
//                               and the values of DMARC
//   strip FILE ID               mailauth_strip: how many, and the message
//   sign PEM DOMAIN SEL NOW FILE   dkim_sign: 0 and the field, or the error
//                               and g_dkim_err
//   rsasign PEM HASH DIGEST     rsa_key_pem and rsa_sign_pkcs1: the result,
//                               the time in microseconds and the signature

import "lib/mailauth.al"
import "lib/base64.al"

let g_in: [u8]
let g_at: i64 = 0

fn word() (r: [u8]) {
    while g_at < g_in.len && g_in[g_at] == ' ' {
        mut g_at = g_at + 1
    }
    let start: i64 = g_at
    while g_at < g_in.len && g_in[g_at] != ' ' && g_in[g_at] != '\n' {
        mut g_at = g_at + 1
    }
    mut r = g_in[start..g_at]
}

// A word, or nothing for "-".
fn opt() (r: [u8]) {
    mut r = word()
    if r.len == 1 && r[0] == '-' { mut r = r[0..0] }
}

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 'a' + 10 }
}

fn unhex(w: [u8]) (r: [u8]) {
    mut r = dns_new(w.len / 2)
    if w.len == 1 && w[0] == '-' { return }
    for i in 0..r.len {
        mut r[i] = u8(digit(w[2 * i]) * 16 + digit(w[2 * i + 1]))
    }
}

fn hex(p: [u8]) {
    if p.len == 0 {
        print("-")
        return
    }
    let b = make(Buf)
    let e: i64 = buf_init(b, p.len * 2 + 1)
    for i in 0..p.len {
        mut e = buf_hex(b, p[i], 2)
    }
    print(str_from(buf_view(b)))
    mut e = buf_free(b)
    free(b)
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = mail_is(w, s)
}

fn num(w: [u8]) (r: i64) {
    mut r = 0
    for i in 0..w.len {
        mut r = r * 10 + w[i] - '0'
    }
}

// The bytes of the file at the path p, a new slice.
fn file(p: [u8]) (r: [u8]) {
    let path: string = str_from(p)
    let fd: i64 = __os_open(path, 0)
    let b = make(Buf)
    let e: i64 = buf_init(b, 4096)
    let go: bool = fd >= 0
    while go {
        mut e = buf_room(b, 65536)
        let n: i64 = __os_read(fd, b.ptr + b.len, 65536)
        if n > 0 {
            mut b.len = b.len + n
        } else {
            mut go = false
        }
    }
    if fd >= 0 { mut e = __os_close(fd) }
    mut r = dkim_copy(buf_view(b))
    mut e = buf_free(b)
    free(b)
    str_free(path)
}

// The text t with CR LF as |.
fn bars(t: [u8]) {
    let b = make(Buf)
    let e: i64 = buf_init(b, t.len + 1)
    let i: i64 = 0
    while i < t.len {
        if t[i] == '\r' && i + 1 < t.len && t[i + 1] == '\n' {
            mut e = buf_byte(b, '|')
            mut i = i + 2
        } else {
            mut e = buf_byte(b, t[i])
            mut i = i + 1
        }
    }
    print(str_from(buf_view(b)))
    mut e = buf_free(b)
    free(b)
}

fn main() (r: i64) {
    let cap: i64 = 1 << 22
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    let c: *DnsConf = dns_conf()
    let psl: *DmarcPsl = 0
    while g_at < g_in.len {
        let w: [u8] = word()
        if is(w, "conf") {
            let s: i64 = g_at
            while g_at < g_in.len && g_in[g_at] != '\n' {
                if g_in[g_at] == '|' { mut g_in[g_at] = '\n' }
                mut g_at = g_at + 1
            }
            mut c = dns_conf_text(g_in[s..g_at])
            println(c.count)
            mut g_at = g_at - 1
            mut g_in[g_at] = ' '
        } else if is(w, "psl") {
            let t: [u8] = file(word())
            mut psl = dmarc_psl(t)
            println(psl.rules.len())
        } else if is(w, "nopsl") {
            mut psl = 0
            println("0")
        } else if is(w, "b64") {
            let t: [u8] = unhex(word())
            let out: [u8] = make([u8], b64_size(t))
            let got: i64 = b64_into(out, t)
            if got < 0 { print("-1") } else { hex(out[0..got]) }
            println("")
        } else if is(w, "b64put") {
            let t: [u8] = unhex(word())
            let b = make(Buf)
            let e: i64 = b64_put(b, t)
            println(str_from(buf_view(b)))
        } else if is(w, "addrs") {
            let t: [u8] = unhex(word())
            let out: [MailAddr] = make([MailAddr], 16)
            let got: i64 = mail_addrs(t, out)
            print(got)
            let b = make(Buf)
            for i in 0..got {
                print(" ")
                hex(out[i].name)
                print("|")
                hex(out[i].local)
                print("|")
                hex(out[i].domain)
                print("|")
                print(out[i].group)
                let e: i64 = buf_clear(b)
                mut e = mail_addr_put(b, &out[i])
                print("|")
                hex(buf_view(b))
            }
            println("")
            if got > 0 { mail_addrs_free(out, got) }
        } else if is(w, "head") {
            let m: [u8] = file(word())
            let h: *MailHead = mail_head(m, 1000)
            print(h.count)
            print(" ")
            print(h.bad)
            print(" ")
            print(h.body)
            for i in 0..h.count {
                print(" ")
                hex(h.fields[i].raw)
            }
            println("")
            mail_head_free(h)
        } else if is(w, "org") {
            let b = make(Buf)
            let e: i64 = dmarc_org(psl, word(), b)
            hex(buf_view(b))
            println("")
        } else if is(w, "spf") || is(w, "helo") {
            let ip = make(NetIp)
            let e: i64 = net_ip_parse(word(), ip)
            let helo: [u8] = opt()
            let res = make(SpfResult)
            let got: i64 = 0
            if is(w, "spf") {
                mut got = spf_check(c, ip, helo, opt(), mail_text("mx.receiver.test"), res)
            } else {
                mut got = spf_helo(c, ip, helo, mail_text("mx.receiver.test"), res)
            }
            print(auth_word(got))
            print(" ")
            hex(res.domain)
            print(" ")
            print(res.lookups)
            print(" ")
            hex(mail_text(res.why))
            print(" ")
            hex(res.exp)
            println("")
            spf_result_free(res)
        } else if is(w, "dkim") {
            let m: [u8] = file(word())
            let now: i64 = num(word())
            let max: i64 = num(word())
            let res: [DkimResult] = make([DkimResult], max)
            let got: i64 = dkim_verify_at(c, m, res, now)
            print(got)
            for i in 0..got {
                print(" ")
                print(auth_word(res[i].result))
                print(",")
                hex(res[i].domain)
                print(",")
                hex(res[i].selector)
                print(",")
                hex(res[i].auid)
                print(",")
                print(res[i].algorithm)
                print(",")
                print(res[i].bits)
                print(",")
                if res[i].testing { print("1") } else { print("0") }
                print(",")
                hex(res[i].b)
                print(",")
                hex(mail_text(res[i].why))
            }
            println("")
            dkim_results_free(res, got)
            free(res)
            free(m)
        } else if is(w, "auth") {
            let m: [u8] = file(word())
            let ip = make(NetIp)
            let e: i64 = net_ip_parse(word(), ip)
            let helo: [u8] = opt()
            let from: [u8] = opt()
            let a: *MailAuth = mailauth_check(c, psl, m, ip, helo, from, mail_text("mx.receiver.test"), 8)
            let b = make(Buf)
            mut e = mailauth_field(a, mail_text("mx.receiver.test"), b)
            bars(buf_view(b))
            print(" ")
            print(auth_word(a.dmarc.result))
            print(",")
            hex(a.dmarc.from)
            print(",")
            hex(a.dmarc.org)
            print(",")
            print(dmarc_word(a.dmarc.policy))
            print(",")
            print(a.dmarc.pct)
            print(",")
            if a.dmarc.spf_aligned { print("1") } else { print("0") }
            print(",")
            if a.dmarc.dkim_aligned { print("1") } else { print("0") }
            print(",")
            print(dmarc_word(dmarc_disposition(&a.dmarc)))
            println("")
            mailauth_free(a)
            mut e = buf_free(b)
            free(b)
            free(m)
        } else if is(w, "sign") {
            let pem: [u8] = file(word())
            let dom: string = str_from(word())
            let sel: string = str_from(word())
            let now: i64 = num(word())
            let m: [u8] = file(word())
            let signer: *DkimSigner = dkim_signer(pem, dom, sel)
            if signer == 0 {
                print("-9 ")
                hex(mail_text(g_dkim_err))
            } else {
                let b = make(Buf)
                let got: i64 = dkim_sign(signer, m, DKIM_FIELDS, now, b)
                print(got)
                print(" ")
                if got == 0 { hex(buf_view(b)) } else { hex(mail_text(g_dkim_err)) }
                dkim_signer_free(signer)
            }
            println("")
        } else if is(w, "rsasign") {
            let pem: [u8] = file(word())
            let hash: i64 = num(word())
            let digest: [u8] = unhex(word())
            let key = make(RsaKey)
            let got: i64 = rsa_key_pem(pem, key)
            let us: i64 = 0
            let sig: [u8] = make([u8], 1)
            if got == 0 {
                mut sig = make([u8], key.k)
                let t0: i64 = __time_ns()
                mut got = rsa_sign_pkcs1(key.n, key.e, key.d, hash, digest, sig)
                mut us = (__time_ns() - t0) / 1000
            }
            print(got)
            print(" ")
            print(us)
            print(" ")
            if got == 0 { hex(sig) } else { print("-") }
            println("")
            rsa_key_free(key)
        } else if is(w, "strip") {
            let m: [u8] = file(word())
            let b = make(Buf)
            let got: i64 = mailauth_strip(m, word(), b)
            print(got)
            print(" ")
            hex(buf_view(b))
            println("")
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
    }
    mut r = 0
}
