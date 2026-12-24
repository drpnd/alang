// lib/tests/mime_test.al: lib/mime.al by commands on the standard input,
// for lib/tests/mime_check.py.  Bytes are in hex ("-" for none).
//
//   parse FILE          mime_parse: "tree COUNT BAD", then for each part
//                       "part DEPTH PARENT CHILDREN TYPE CHARSET FILENAME
//                       ENCODING DISPOSITION ID BODY TEXT", BODY being the
//                       errors and the bytes of mime_body, TEXT those of
//                       mime_text (-1 and - for a charset not known); "end"
//   parsemax FILE PARTS DEPTH   the same with bounds
//   field FILE NAME     mime_field of the header of the message
//   words HEX           mime_words: errors and the text
//   param HEX NAME      mime_param: found and the value
//   names HEX           mime_names
//   qp HEX, b64 HEX     mime_qp, mime_base64: errors and the bytes
//   write FILE          a message from the lines of FILE: set NAME HEX,
//                       to NAME NAMEHEX LOCAL DOMAIN (an address; those of
//                       one field in a row), text SUBTYPE HEX, alt HEX HEX,
//                       file TYPE NAMEHEX HEX, inline TYPE NAMEHEX HEX:
//                       the message
//   date SECONDS        mime_date

import "lib/mime.al"
import "lib/str.al"

let g_in: [u8]
let g_at: i64 = 0

fn word_of(v: [u8], at: i64) (r: [u8]) {
    let i: i64 = at
    while i < v.len && v[i] == ' ' {
        mut i = i + 1
    }
    let start: i64 = i
    while i < v.len && v[i] != ' ' && v[i] != '\n' {
        mut i = i + 1
    }
    mut g_wend = i
    mut r = v[start..i]
}

let g_wend: i64 = 0

fn word() (r: [u8]) {
    mut r = word_of(g_in, g_at)
    mut g_at = g_wend
}

fn digit(c: i64) (r: i64) {
    mut r = c - '0'
    if c >= 'a' { mut r = c - 'a' + 10 }
}

fn unhex(w: [u8]) (r: [u8]) {
    let n: i64 = w.len / 2
    if w.len == 1 && w[0] == '-' { mut n = 0 }
    mut r = mime_copy(w[0..0], false)
    free(r)
    let k: i64 = n
    if k < 1 { mut k = 1 }
    let t: [u8] = make([u8], k)
    for i in 0..n {
        mut t[i] = u8(digit(w[2 * i]) * 16 + digit(w[2 * i + 1]))
    }
    mut r = t[0..n]
}

let g_out: *Buf = 0

fn put(s: string) {
    let e: i64 = buf_str(g_out, s)
}

fn put_num(v: i64) {
    let e: i64 = buf_num(g_out, v)
}

fn hex(p: [u8]) {
    let e: i64 = 0
    if p.len == 0 { mut e = buf_byte(g_out, '-') }
    for i in 0..p.len {
        mut e = buf_hex(g_out, p[i], 2)
    }
}

fn is(w: [u8], s: string) (r: bool) {
    mut r = mail_is(w, s)
}

fn file(p: [u8]) (r: [u8]) {
    let path: string = str_from(p)
    let fd: i64 = __os_open(path, 0)
    let b = make(Buf)
    let e: i64 = buf_init(b, 4096)
    let go: bool = fd >= 0
    while go {
        mut e = buf_room(b, 65536)
        let n: i64 = __os_read(fd, b.ptr + b.len, 65536)
        if n > 0 { mut b.len = b.len + n } else { mut go = false }
    }
    if fd >= 0 { mut e = __os_close(fd) }
    mut r = mime_take(b)
    mut e = buf_free(b)
    free(b)
    str_free(path)
}

fn tree(t: *MimeTree) {
    put("tree ")
    put_num(t.count)
    put(" ")
    put_num(t.bad)
    put("\n")
    let b = make(Buf)
    for i in 0..t.count {
        let p: *MimePart = &t.parts[i]
        put("part ")
        put_num(p.depth)
        put(" ")
        put_num(p.parent)
        put(" ")
        put_num(p.children)
        put(" ")
        hex(p.type)
        put(" ")
        hex(p.charset)
        put(" ")
        hex(p.filename)
        put(" ")
        put_num(p.encoding)
        put(" ")
        put_num(p.disposition)
        put(" ")
        hex(p.id)
        put(" ")
        let e: i64 = buf_clear(b)
        put_num(mime_body(t, i, b))
        put(" ")
        hex(buf_view(b))
        put(" ")
        mut e = buf_clear(b)
        put_num(mime_text(t, i, b))
        put(" ")
        hex(buf_view(b))
        put("\n")
    }
    put("end\n")
    let e: i64 = buf_free(b)
    free(b)
}

fn write(spec: [u8]) {
    let w: *MimeOut = mime_new()
    let addrs: [MailAddr] = make([MailAddr], 16)
    let na: i64 = 0
    let field: [u8] = spec[0..0]
    let i: i64 = 0
    while i <= spec.len {
        let e: i64 = i
        while e < spec.len && spec[e] != '\n' {
            mut e = e + 1
        }
        let line: [u8] = spec[i..e]
        let k: [u8] = word_of(line, 0)
        let at: i64 = g_wend
        // the addresses of one field go out when another line comes
        if na > 0 && (!is(k, "to") || !mail_same(word_of(line, at), field)) {
            let fname: string = str_from(field)
            mime_set_addrs(w, fname, addrs, na)
            str_free(fname)
            mut na = 0
        }
        if is(k, "set") {
            let name: string = str_from(word_of(line, at))
            let v: [u8] = unhex(word_of(line, g_wend))
            mime_set(w, name, v)
        } else if is(k, "to") {
            mut field = word_of(line, at)
            let nm: [u8] = unhex(word_of(line, g_wend))
            let local: [u8] = word_of(line, g_wend)
            let dom: [u8] = word_of(line, g_wend)
            mut addrs[na] = MailAddr { name: nm, local: local, domain: dom, group: 0 }
            mut na = na + 1
        } else if is(k, "text") {
            let sub: string = str_from(word_of(line, at))
            mime_add_text(w, sub, unhex(word_of(line, g_wend)))
        } else if is(k, "alt") {
            let plain: [u8] = unhex(word_of(line, at))
            mime_add_alt(w, plain, unhex(word_of(line, g_wend)))
        } else if is(k, "file") || is(k, "inline") {
            let ty: string = str_from(word_of(line, at))
            let nm: [u8] = unhex(word_of(line, g_wend))
            let data: [u8] = unhex(word_of(line, g_wend))
            if is(k, "file") { mime_add_file(w, ty, nm, data) } else { mime_add_inline(w, ty, nm, data) }
        }
        mut i = e + 1
    }
    let b = make(Buf)
    let e: i64 = mime_write(w, "example.org", b)
    hex(buf_view(b))
    put("\n")
    mime_out_free(w)
}

fn main() (r: i64) {
    let cap: i64 = 1 << 24
    mut g_in = make([u8], cap)
    let n: i64 = 0
    let k: i64 = 1
    while k > 0 && n < cap {
        mut k = __os_read(0, g_in.ptr + n, cap - n)
        if k > 0 { mut n = n + k }
    }
    mut g_in = g_in[0..n]
    mut g_out = make(Buf)
    let e: i64 = buf_init(g_out, 1 << 20)
    let b = make(Buf)
    while g_at < g_in.len {
        let w: [u8] = word()
        mut e = buf_clear(b)
        if is(w, "parse") {
            let m: [u8] = file(word())
            let t: *MimeTree = mime_parse(m)
            tree(t)
            mime_free(t)
            free(m)
        } else if is(w, "parsemax") {
            let m: [u8] = file(word())
            let w1: [u8] = word()
            let parts: i64 = 0
            for j in 0..w1.len {
                mut parts = parts * 10 + w1[j] - '0'
            }
            let w2: [u8] = word()
            let depth: i64 = 0
            for j in 0..w2.len {
                mut depth = depth * 10 + w2[j] - '0'
            }
            let t: *MimeTree = mime_parse_with(m, parts, depth)
            tree(t)
            mime_free(t)
            free(m)
        } else if is(w, "field") {
            let m: [u8] = file(word())
            let h: *MailHead = mail_head(m, 1000)
            let name: string = str_from(word())
            put_num(mime_field(h, name, b))
            put(" ")
            hex(buf_view(b))
            put("\n")
            mail_head_free(h)
        } else if is(w, "words") {
            put_num(mime_words(b, unhex(word())))
            put(" ")
            hex(buf_view(b))
            put("\n")
        } else if is(w, "param") {
            let v: [u8] = unhex(word())
            let name: string = str_from(word())
            put_num(mime_param(v, name, b))
            put(" ")
            hex(buf_view(b))
            put("\n")
        } else if is(w, "names") {
            put_num(mime_names(b, unhex(word())))
            put(" ")
            hex(buf_view(b))
            put("\n")
        } else if is(w, "qp") {
            put_num(mime_qp(b, unhex(word())))
            put(" ")
            hex(buf_view(b))
            put("\n")
        } else if is(w, "b64") {
            put_num(mime_base64(b, unhex(word())))
            put(" ")
            hex(buf_view(b))
            put("\n")
        } else if is(w, "write") {
            write(file(word()))
        } else if is(w, "date") {
            let w1: [u8] = word()
            let t: i64 = 0
            for j in 0..w1.len {
                mut t = t * 10 + w1[j] - '0'
            }
            mut e = mime_date(b, t)
            put(str_from(buf_view(b)))
            put("\n")
        }
        while g_at < g_in.len && g_in[g_at] != '\n' {
            mut g_at = g_at + 1
        }
        mut g_at = g_at + 1
        if g_out.len > 1 << 19 {
            mut e = __os_write(1, g_out.ptr, g_out.len)
            mut e = buf_clear(g_out)
        }
    }
    mut e = __os_write(1, g_out.ptr, g_out.len)
    mut r = 0
}
