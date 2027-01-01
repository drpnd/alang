// lib/mime.al: a mail read and written with MIME (RFC 2045, 2046, 2047,
// 2231): the tree of its parts, their contents in UTF-8, the header fields
// with their encoded words; and a mail written from its fields and parts.
//
//   import "lib/mime.al"
//
//   let t: *MimeTree = mime_parse(msg)
//   for i in 0..t.count {
//       let p: *MimePart = &t.parts[i]
//       // p.type ("text/plain"), p.charset, p.filename (UTF-8), p.encoding,
//       // p.disposition, p.depth, p.parent, p.head (its fields)
//   }
//   let b = make(Buf)
//   let bad: i64 = mime_text(t, i, b)          // the text in UTF-8; -1: a charset
//                                              // that is not known (b as it was)
//   let n: i64 = mime_body(t, i, b)            // the bytes, without base64 or QP
//   let s: i64 = mime_field(t.parts[0].head, "subject", b)   // encoded words decoded
//   mime_free(t)
//
//   let w: *MimeOut = mime_new()
//   mime_set(w, "From", from_bytes)            // an address field as text,
//   mime_set_addrs(w, "To", addrs, n)          // or addresses (MailAddr, lib/mail.al)
//   mime_set(w, "Subject", subject_utf8)       // encoded words where needed
//   mime_add_text(w, "plain", text_utf8)       // a part of text
//   mime_add_file(w, "application/pdf", name_utf8, bytes)   // an attachment
//   let e: i64 = mime_write(w, "example.org", b)  // Date, Message-ID, MIME-Version too
//   mime_out_free(w)
//
// Reading: the header of each part is that of lib/mail.al (lines in CR LF
// or LF).  A multipart is cut at its boundaries (the preamble and the
// epilogue are left out); a message/rfc822 or message/global part has the
// message in it as its one child.  Content-Type is read with its
// parameters (RFC 2045, and those of RFC 2231: charsets, languages and
// continuations; a name in an encoded word of RFC 2047, as some programs
// write it, is decoded too); a part without one is text/plain (in a
// multipart/digest message/rfc822).  The bounds: mime_parse_with(msg,
// parts, depth) takes at most that many parts and nests at most that
// deep (mime_parse: 1000 and 20); what lies beyond is not split further
// and is counted in t.bad, as a multipart without its last boundary is.
// Bodies are views into the message; mime_body takes away base64
// (anything else in it is passed over) and quoted-printable (an = that
// starts no code stays), and gives how many bytes were not right.
// mime_text decodes the charset of a text part with lib/charset.al: one
// that is not known gives -1 and nothing, never a guess; a part without
// one is US-ASCII, which that library reads as windows-1252.
//
// Header fields: mime_words(b, text) decodes the encoded words of RFC 2047
// in unstructured text and in phrases (=?charset?B?...?= and Q, the
// language of RFC 2231 left out), joins the bytes of words next to each
// other in one charset before they are decoded (a character may be split
// between them), leaves out the white space between such words, leaves a
// word of a charset that is not known as it is, and checks the rest as
// UTF-8 (RFC 6532).  In ISO-2022-JP, where every word goes back to ASCII
// at its end (ESC ( B) and the next one leaves it again (ESC $ B), that
// step back is left out where two words meet, for two steps in a row are
// an error to the decoder; the same holds for the pieces of a parameter
// of RFC 2231.  mime_names(b, value) gives the display names of
// addresses decoded (mail_addrs of lib/mail.al keeps them encoded).
//
// Writing: fields in the order they were set, Date (now, in UTC),
// Message-ID (random, @ the domain given) and MIME-Version first unless
// set; text that is not ASCII in encoded words of UTF-8 (B), each 75
// characters at most, whole characters in each; lines folded at 78
// characters where there is white space.  One part is the body itself;
// more are a multipart/mixed (mime_add_alt adds a multipart/alternative of
// plain text and HTML as one part).  Text goes as 7bit when it can, else
// quoted-printable; files as base64 in lines of 76, their names in the
// parameters of RFC 2231 (and of RFC 2047 in name= for old programs).
// Every line ends in CR LF.  The boundaries are random and checked
// against the contents.
//
// Import it as import "lib/mime.al" (it imports lib/mail.al,
// lib/charset.al and lib/base64.al).

import "lib/mail.al"
import "lib/charset.al"
import "lib/base64.al"

// The encodings of a body (Content-Transfer-Encoding).
const MIME_7BIT = 0
const MIME_8BIT = 1
const MIME_BINARY = 2
const MIME_QP = 3
const MIME_BASE64 = 4
const MIME_OTHER = 5        // one that is not known: the body as it is

// Content-Disposition.
const MIME_NO_DISPOSITION = 0
const MIME_INLINE = 1
const MIME_ATTACHMENT = 2

struct MimePart {
    head: *MailHead,    // its fields (views into the message)
    start: i64,         // where it starts in the message (its header)
    end: i64,           // where it ends
    body: [u8],         // its body as it is in the message (a view)
    type: [u8],         // "text/plain", in lower case, a slice of its own
    charset: [u8],      // the parameter charset, as it is (empty: none)
    boundary: [u8],     // a multipart's boundary (empty: none)
    filename: [u8],     // the name of a file, in UTF-8 (empty: none)
    id: [u8],           // Content-ID, without <>
    encoding: i64,      // MIME_7BIT ...
    disposition: i64,   // MIME_INLINE, MIME_ATTACHMENT, MIME_NO_DISPOSITION
    parent: i64,        // the place of its parent in parts, -1 for the message
    depth: i64,         // 0 for the message
    children: i64       // how many parts are right in it
}

struct MimeTree {
    parts: [MimePart],
    count: i64,
    bad: i64,           // what was not right or beyond the bounds
    max_depth: i64
}

// === Small things ===

fn mime_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 'A' && c <= 'Z' { mut r = c + 32 }
}

// A new slice with the bytes of v, in lower case when lower.
fn mime_copy(v: [u8], lower: bool) (r: [u8]) {
    let k: i64 = v.len
    if k < 1 { mut k = 1 }
    let t: [u8] = make([u8], k)
    for i in 0..v.len {
        mut t[i] = v[i]
        if lower { mut t[i] = u8(mime_lower(v[i])) }
    }
    mut r = t[0..v.len]
}

// A new slice with the bytes of b.
fn mime_take(b: *Buf) (r: [u8]) {
    mut r = mime_copy(buf_view(b), false)
}

// true for the characters of a token of RFC 2045.
fn mime_tokenc(c: i64) (r: bool) {
    mut r = c > 32 && c < 127
    let s: string = "()<>@,;:\\\"/[]?="
    for i in 0..str_len(s) {
        if c == str_at(s, i) { mut r = false }
    }
}

// true for white space, CR and LF.
fn mime_space(c: i64) (r: bool) {
    mut r = c == ' ' || c == '\t' || c == '\r' || c == '\n'
}

// The value of a hex digit, -1 for another character.
fn mime_hexv(c: i64) (r: i64) {
    mut r = -1
    if c >= '0' && c <= '9' {
        mut r = c - '0'
    } else if c >= 'a' && c <= 'f' {
        mut r = c - 'a' + 10
    } else if c >= 'A' && c <= 'F' {
        mut r = c - 'A' + 10
    }
}

// Where white space and comments of v end from at on.
fn mime_skip(v: [u8], at: i64) (r: i64) {
    mut r = at
    let go: bool = true
    while go && r < v.len {
        if mime_space(v[r]) {
            mut r = r + 1
        } else if v[r] == '(' {
            let depth: i64 = 0
            let more: bool = true
            while more && r < v.len {
                if v[r] == '\\' && r + 1 < v.len {
                    mut r = r + 2
                } else {
                    if v[r] == '(' { mut depth = depth + 1 }
                    if v[r] == ')' { mut depth = depth - 1 }
                    mut r = r + 1
                    if depth == 0 { mut more = false }
                }
            }
        } else {
            mut go = false
        }
    }
}

// === Encoded words (RFC 2047) ===

// The bytes that the encoded text t stands for, B or Q, at the end of b:
// false when it is not right.
fn mime_word_bytes(b: *Buf, t: [u8], q: bool) (r: bool) {
    mut r = true
    if q {
        let i: i64 = 0
        while i < t.len {
            let c: i64 = t[i]
            if c == '_' {
                let e: i64 = buf_byte(b, ' ')
                mut i = i + 1
            } else if c == '=' && i + 2 < t.len + 0 && mime_hexv(t[i + 1]) >= 0 && mime_hexv(t[i + 2]) >= 0 {
                let e: i64 = buf_byte(b, mime_hexv(t[i + 1]) * 16 + mime_hexv(t[i + 2]))
                mut i = i + 3
            } else if c == '=' {
                mut r = false
                mut i = t.len
            } else {
                let e: i64 = buf_byte(b, c)
                mut i = i + 1
            }
        }
    } else {
        mut r = b64_get(b, t) >= 0
    }
}

// The encoded word at at of v, if one starts there: where it ends (after
// "?="), and g_mime_cs, g_mime_cs_end (its charset, without a language),
// g_mime_q, g_mime_ts, g_mime_te (its text); -1 when none starts there.
fn mime_word_at(v: [u8], at: i64) (r: i64) {
    mut r = -1
    if at + 8 > v.len || v[at] != '=' || v[at + 1] != '?' { return }
    let i: i64 = at + 2
    while i < v.len && v[i] != '?' && mime_tokenc(v[i]) {
        mut i = i + 1
    }
    if i >= v.len || v[i] != '?' || i == at + 2 { return }
    let cs_end: i64 = i
    // the language of RFC 2231: charset*lang
    for k in at + 2..i {
        if v[k] == '*' && cs_end == i { mut cs_end = k }
    }
    if i + 3 >= v.len || v[i + 2] != '?' { return }
    let enc: i64 = mime_lower(v[i + 1])
    if enc != 'b' && enc != 'q' { return }
    let ts: i64 = i + 3
    let k: i64 = ts
    while k < v.len && v[k] != '?' && v[k] > ' ' && v[k] < 127 {
        mut k = k + 1
    }
    if k + 1 >= v.len || v[k] != '?' || v[k + 1] != '=' { return }
    mut g_mime_cs = at + 2
    mut g_mime_cs_end = cs_end
    mut g_mime_q = enc == 'q'
    mut g_mime_ts = ts
    mut g_mime_te = k
    mut r = k + 2
}

let g_mime_cs: i64 = 0
let g_mime_cs_end: i64 = 0
let g_mime_q: bool = false
let g_mime_ts: i64 = 0
let g_mime_te: i64 = 0

// The text v (unstructured, or a phrase) with its encoded words decoded,
// in UTF-8 at the end of b: how many words could not be (a charset not
// known, a text that is not right), which stay as they are; bytes that are
// not UTF-8 outside the words become U+FFFD and count too.
fn mime_words(b: *Buf, v: [u8]) (r: i64) {
    mut r = 0
    let raw = make(Buf)          // the bytes of a run of words of one charset
    let e: i64 = 0
    let plain: i64 = 0           // where text that is not yet written starts
    let first: i64 = -1       // where the run starts in v (-1: no run)
    let last: i64 = 0            // where its last word ends
    let cs: [u8] = v[0..0]       // its charset
    let jis: bool = false        // it is ISO-2022-JP
    let i: i64 = 0
    while i < v.len {
        let k: i64 = -1
        if v[i] == '=' { mut k = mime_word_at(v, i) }
        if k >= 0 {
            let wcs: [u8] = v[g_mime_cs..g_mime_cs_end]
            let ts: i64 = g_mime_ts
            let te: i64 = g_mime_te
            let q: bool = g_mime_q
            // white space alone since the run: the word joins it
            let joins: bool = first >= 0 && mail_same(wcs, cs)
            if joins {
                for j in last..i {
                    if !mime_space(v[j]) { mut joins = false }
                }
            }
            if !joins {
                if first >= 0 {
                    mut r = r + mime_flush(b, raw, cs, v[first..last])
                    // the white space between two words is not written
                    let only: bool = true
                    for j in last..i {
                        if !mime_space(v[j]) { mut only = false }
                    }
                    mut plain = last
                    if only { mut plain = i }
                    mut first = -1
                }
                mut r = r + mime_plain(b, v[plain..i])
                mut e = buf_clear(raw)
                mut first = i
                mut cs = wcs
                mut jis = charset_find(cs) == CS_ISO2022JP
            }
            let before: i64 = raw.len
            if mime_word_bytes(raw, v[ts..te], q) {
                if joins && jis { mime_jis_join(raw, before) }
                mut last = k
            } else {
                // a word that is not right: the run before it, then it as it is
                mut raw.len = before
                if raw.len > 0 { mut r = r + mime_flush(b, raw, cs, v[first..last]) }
                mut e = buf_add(b, v[i..k])
                mut r = r + 1
                mut e = buf_clear(raw)
                mut first = -1
            }
            mut plain = k
            mut i = k
        } else {
            if first >= 0 && !mime_space(v[i]) {
                // text after the run: the run is done
                mut r = r + mime_flush(b, raw, cs, v[first..last])
                mut e = buf_clear(raw)
                mut plain = last
                mut first = -1
            }
            mut i = i + 1
        }
    }
    if first >= 0 {
        mut r = r + mime_flush(b, raw, cs, v[first..last])
        mut plain = last
    }
    mut r = r + mime_plain(b, v[plain..v.len])
    mut e = buf_free(raw)
    free(raw)
}

// Two pieces of ISO-2022-JP in raw, the second from at on, put together:
// a piece that is whole in itself goes back to ASCII at its end (ESC ( B)
// and the next one leaves ASCII at its start (ESC $ B), and two such
// steps in a row are an error to the decoder (a U+FFFD).  So a step at
// the end of the first is left out when the second starts with one; a
// piece that stops in the middle, as a sender that cuts one text in
// pieces writes them, goes on as it is.
fn mime_jis_join(raw: *Buf, at: i64) {
    let p: [u8] = buf_view(raw)
    if at >= 3 && at < p.len && p[at] == 0x1b && p[at - 3] == 0x1b && (p[at - 2] == '(' || p[at - 2] == '$') {
        buf_copy(raw.ptr + at - 3, raw.ptr + at, raw.len - at)
        mut raw.len = raw.len - 3
    }
}

// The bytes of a run of words in the charset cs at the end of b: 0, or 1
// when the charset is not known (then the words as they were, text) or
// the bytes were not right in it.
fn mime_flush(b: *Buf, raw: *Buf, cs: [u8], text: [u8]) (r: i64) {
    mut r = 0
    let k: i64 = charset_find(cs)
    if k < 0 {
        let e: i64 = buf_add(b, text)
        mut r = 1
    } else {
        mut r = charset_decode(k, buf_view(raw), b)
        if r > 0 { mut r = 1 }
    }
}

// Text that is no word, checked as UTF-8, at the end of b: 0, or 1 when it
// was not all UTF-8.
fn mime_plain(b: *Buf, t: [u8]) (r: i64) {
    mut r = 0
    let ascii: bool = true
    for i in 0..t.len {
        if t[i] >= 128 { mut ascii = false }
    }
    if ascii {
        let e: i64 = buf_add(b, t)
    } else {
        mut r = charset_decode(CS_UTF8, t, b)
        if r > 0 { mut r = 1 }
    }
}

// === Parameters (RFC 2045, 2231) ===

// The value of the parameter name (any case) of the field value v (as
// Content-Type has them) in UTF-8 at the end of b: 1, or 0 when it has
// none.  Continuations (name*0, name*1, ...), charsets and %-escapes
// (name*=utf-8'en'%E2%82%AC) are joined and decoded; a plain value that is
// an encoded word is decoded too.
fn mime_param(v: [u8], name: string, b: *Buf) (r: i64) {
    mut r = 0
    let n: i64 = str_len(name)
    let plain_s: i64 = -1
    let plain_e: i64 = -1
    let plain_q: bool = false
    // the pieces of RFC 2231: for each number, where its value is
    let max: i64 = 64
    let ps: [i64] = make([i64], max)
    let pe: [i64] = make([i64], max)
    let pq: [bool] = make([bool], max)
    let pstar: [bool] = make([bool], max)
    for k in 0..max {
        mut ps[k] = -1
    }
    let ext: bool = false
    // past the type/subtype: to the first ;
    let i: i64 = 0
    let q: bool = false
    while i < v.len && (v[i] != ';' || q) {
        if v[i] == '"' { mut q = !q }
        if v[i] == '\\' && q { mut i = i + 1 }
        mut i = i + 1
    }
    while i < v.len {
        // ; attribute = value
        mut i = mime_skip(v, i + 1)
        let nstart: i64 = i
        while i < v.len && mime_tokenc(v[i]) {
            mut i = i + 1
        }
        let ae: i64 = i
        mut i = mime_skip(v, i)
        if i < v.len && v[i] == '=' && ae > nstart {
            mut i = mime_skip(v, i + 1)
            let vs: i64 = i
            let quoted: bool = false
            if i < v.len && v[i] == '"' {
                mut quoted = true
                mut i = i + 1
                mut vs = i
                while i < v.len && v[i] != '"' {
                    if v[i] == '\\' { mut i = i + 1 }
                    mut i = i + 1
                }
            } else {
                while i < v.len && v[i] != ';' && !mime_space(v[i]) {
                    mut i = i + 1
                }
            }
            let ve: i64 = i
            if ve > v.len { mut ve = v.len }
            if quoted && i < v.len { mut i = i + 1 }
            // name, name*, name*N, name*N*
            let a: [u8] = v[nstart..ae]
            if a.len >= n && mail_is(a[0..n], name) {
                let rest: [u8] = a[n..a.len]
                if rest.len == 0 {
                    mut plain_s = vs
                    mut plain_e = ve
                    mut plain_q = quoted
                } else if rest[0] == '*' {
                    let k: i64 = 0
                    let star: bool = true
                    if rest.len > 1 {
                        // a number, maybe * after it
                        let j: i64 = 1
                        let num: i64 = 0
                        while j < rest.len && rest[j] >= '0' && rest[j] <= '9' && num < 1000 {
                            mut num = num * 10 + rest[j] - '0'
                            mut j = j + 1
                        }
                        mut star = j < rest.len && rest[j] == '*' && j + 1 == rest.len
                        let ok: bool = j > 1 && (j == rest.len || star) && !(rest[1] == '0' && j > 2)
                        if ok { mut k = num } else { mut k = -1 }
                    }
                    if k >= 0 && k < max && ps[k] < 0 {
                        mut ps[k] = vs
                        mut pe[k] = ve
                        mut pq[k] = quoted
                        mut pstar[k] = star
                        mut ext = true
                    }
                }
            }
        }
        // to the next ;
        let q2: bool = false
        while i < v.len && (v[i] != ';' || q2) {
            if v[i] == '"' { mut q2 = !q2 }
            if v[i] == '\\' && q2 { mut i = i + 1 }
            mut i = i + 1
        }
    }
    if ext && ps[0] >= 0 {
        // the pieces 0, 1, ... as long as they follow each other
        let raw = make(Buf)
        let cs: [u8] = v[0..0]
        let jis: bool = false
        let e: i64 = 0
        let k: i64 = 0
        while k < max && ps[k] >= 0 {
            let piece: [u8] = v[ps[k]..pe[k]]
            let j: i64 = 0
            if k == 0 && pstar[0] {
                // charset'language'
                let a1: i64 = 0
                while a1 < piece.len && piece[a1] != '\'' {
                    mut a1 = a1 + 1
                }
                let a2: i64 = a1 + 1
                while a2 < piece.len && piece[a2] != '\'' {
                    mut a2 = a2 + 1
                }
                if a2 < piece.len {
                    mut cs = piece[0..a1]
                    mut j = a2 + 1
                    mut jis = charset_find(cs) == CS_ISO2022JP
                }
            }
            let before: i64 = raw.len
            while j < piece.len {
                if pstar[k] && piece[j] == '%' && j + 2 < piece.len + 0 && mime_hexv(piece[j + 1]) >= 0 && mime_hexv(piece[j + 2]) >= 0 {
                    mut e = buf_byte(raw, mime_hexv(piece[j + 1]) * 16 + mime_hexv(piece[j + 2]))
                    mut j = j + 3
                } else {
                    if pq[k] && piece[j] == '\\' && j + 1 < piece.len { mut j = j + 1 }
                    mut e = buf_byte(raw, piece[j])
                    mut j = j + 1
                }
            }
            // pieces of ISO-2022-JP each whole in itself
            if k > 0 && jis { mime_jis_join(raw, before) }
            mut k = k + 1
        }
        let csk: i64 = CS_UTF8
        if cs.len > 0 { mut csk = charset_find(cs) }
        if csk < 0 {
            mut e = buf_add(b, buf_view(raw))
        } else {
            mut e = charset_decode(csk, buf_view(raw), b)
        }
        mut e = buf_free(raw)
        free(raw)
        mut r = 1
    } else if plain_s >= 0 {
        let raw = make(Buf)
        let e: i64 = 0
        let j: i64 = plain_s
        while j < plain_e {
            if plain_q && v[j] == '\\' && j + 1 < plain_e { mut j = j + 1 }
            if v[j] != '\r' && v[j] != '\n' { mut e = buf_byte(raw, v[j]) }
            mut j = j + 1
        }
        mut e = mime_words(b, buf_view(raw))
        mut e = buf_free(raw)
        free(raw)
        mut r = 1
    }
    free(ps)
    free(pe)
    free(pq)
    free(pstar)
}

// The type/subtype at the start of the value v, in lower case, at the end
// of b: 1, or 0 when it is not one.
fn mime_type_of(v: [u8], b: *Buf) (r: i64) {
    mut r = 0
    let i: i64 = mime_skip(v, 0)
    let s: i64 = i
    while i < v.len && mime_tokenc(v[i]) {
        mut i = i + 1
    }
    let te: i64 = i
    mut i = mime_skip(v, i)
    if te == s || i >= v.len || v[i] != '/' { return }
    mut i = mime_skip(v, i + 1)
    let ss: i64 = i
    while i < v.len && mime_tokenc(v[i]) {
        mut i = i + 1
    }
    if i == ss { return }
    for j in s..te {
        let e: i64 = buf_byte(b, mime_lower(v[j]))
    }
    let e: i64 = buf_byte(b, '/')
    for j in ss..i {
        mut e = buf_byte(b, mime_lower(v[j]))
    }
    mut r = 1
}

// The value of the field of the name in h, unfolded, with its encoded
// words decoded, in UTF-8 at the end of b: 1, or 0 when there is none
// (the first field of that name counts).
fn mime_field(h: *MailHead, name: string, b: *Buf) (r: i64) {
    mut r = 0
    let i: i64 = mail_find(h, name, 0)
    if i < 0 { return }
    let u = make(Buf)
    let e: i64 = mail_unfold(u, h.fields[i].value)
    mut e = mime_words(b, buf_view(u))
    mut e = buf_free(u)
    free(u)
    mut r = 1
}

// The display names of the addresses in the field value v, decoded, at
// the end of b, a line feed after each (an empty line for none): how many
// addresses, or -1 when v is no address list.
fn mime_names(b: *Buf, v: [u8]) (r: i64) {
    let addrs: [MailAddr] = make([MailAddr], 64)
    mut r = mail_addrs(v, addrs)
    for i in 0..r {
        let e: i64 = mime_words(b, addrs[i].name)
        mut e = buf_byte(b, '\n')
    }
    if r > 0 { mail_addrs_free(addrs, r) }
    free(addrs)
}

// === The tree of parts ===

// The fields of a part, read from its header h.
fn mime_read_part(t: *MimeTree, p: *MimePart, digest: bool) (r: i64) {
    mut r = 0
    let b = make(Buf)
    let e: i64 = 0
    let ct: i64 = mail_find(p.head, "content-type", 0)
    let have: i64 = 0
    if ct >= 0 {
        let u = make(Buf)
        mut e = mail_unfold(u, p.head.fields[ct].value)
        let v: [u8] = buf_view(u)
        mut have = mime_type_of(v, b)
        if have == 1 {
            mut p.type = mime_take(b)
            mut e = buf_clear(b)
            if mime_param(v, "charset", b) == 1 { mut p.charset = mime_take(b) }
            mut e = buf_clear(b)
            if mime_param(v, "boundary", b) == 1 { mut p.boundary = mime_take(b) }
            mut e = buf_clear(b)
            if mime_param(v, "name", b) == 1 { mut p.filename = mime_take(b) }
        } else {
            mut t.bad = t.bad + 1
        }
        mut e = buf_free(u)
        free(u)
    }
    if have == 0 {
        mut e = buf_clear(b)
        if digest { mut e = buf_str(b, "message/rfc822") } else { mut e = buf_str(b, "text/plain") }
        mut p.type = mime_take(b)
    }
    if p.charset.len == 0 { mut p.charset = mime_copy(p.charset, false) }
    if p.boundary.len == 0 { mut p.boundary = mime_copy(p.boundary, false) }
    // the encoding
    mut p.encoding = MIME_7BIT
    let te: i64 = mail_find(p.head, "content-transfer-encoding", 0)
    if te >= 0 {
        let u = make(Buf)
        mut e = mail_unfold(u, p.head.fields[te].value)
        let w: [u8] = buf_view(u)
        if mail_is(w, "base64") {
            mut p.encoding = MIME_BASE64
        } else if mail_is(w, "quoted-printable") {
            mut p.encoding = MIME_QP
        } else if mail_is(w, "8bit") {
            mut p.encoding = MIME_8BIT
        } else if mail_is(w, "binary") {
            mut p.encoding = MIME_BINARY
        } else if !mail_is(w, "7bit") {
            mut p.encoding = MIME_OTHER
        }
        mut e = buf_free(u)
        free(u)
    }
    // the disposition and the name of a file
    let cd: i64 = mail_find(p.head, "content-disposition", 0)
    if cd >= 0 {
        let u = make(Buf)
        mut e = mail_unfold(u, p.head.fields[cd].value)
        let v: [u8] = buf_view(u)
        let s: i64 = mime_skip(v, 0)
        let k: i64 = s
        while k < v.len && mime_tokenc(v[k]) {
            mut k = k + 1
        }
        if mail_is(v[s..k], "inline") { mut p.disposition = MIME_INLINE }
        if mail_is(v[s..k], "attachment") { mut p.disposition = MIME_ATTACHMENT }
        mut e = buf_clear(b)
        if mime_param(v, "filename", b) == 1 {
            free(p.filename)
            mut p.filename = mime_take(b)
        }
        mut e = buf_free(u)
        free(u)
    }
    if p.filename.len == 0 { mut p.filename = mime_copy(p.filename, false) }
    // Content-ID
    let ci: i64 = mail_find(p.head, "content-id", 0)
    if ci >= 0 {
        let u = make(Buf)
        mut e = mail_unfold(u, p.head.fields[ci].value)
        let v: [u8] = buf_view(u)
        let s: i64 = 0
        let z: i64 = v.len
        if v.len >= 2 && v[0] == '<' && v[v.len - 1] == '>' {
            mut s = 1
            mut z = v.len - 1
        }
        mut p.id = mime_copy(v[s..z], false)
        mut e = buf_free(u)
        free(u)
    } else {
        mut p.id = mime_copy(p.id, false)
    }
    mut e = buf_free(b)
    free(b)
}

// One more part: the message m from a to z (its header and its body),
// under the part parent at the depth; then its parts, if it has them.
fn mime_add(t: *MimeTree, m: [u8], a: i64, z: i64, parent: i64, depth: i64, digest: bool) (r: i64) {
    mut r = -1
    if t.count >= t.parts.len {
        mut t.bad = t.bad + 1
        return
    }
    let k: i64 = t.count
    mut t.count = t.count + 1
    mut r = k
    let p: *MimePart = &t.parts[k]
    let whole: [u8] = m[a..z]
    mut p.head = mail_head(whole, 1000)
    mut p.start = a
    mut p.end = z
    mut p.body = whole[p.head.body..whole.len]
    mut p.parent = parent
    mut p.depth = depth
    if parent >= 0 { mut t.parts[parent].children = t.parts[parent].children + 1 }
    let e: i64 = mime_read_part(t, p, digest)
    let ty: [u8] = p.type
    let deep: bool = depth >= t.max_depth
    if ty.len > 10 && mail_is(ty[0..10], "multipart/") {
        if p.boundary.len == 0 || deep {
            mut t.bad = t.bad + 1
        } else {
            mut e = mime_multipart(t, m, a + p.head.body, z, k, depth, mail_is(ty, "multipart/digest"))
        }
    } else if (mail_is(ty, "message/rfc822") || mail_is(ty, "message/global")) && p.encoding != MIME_BASE64 && p.encoding != MIME_QP {
        if deep {
            mut t.bad = t.bad + 1
        } else {
            mut e = mime_add(t, m, a + p.head.body, z, k, depth + 1, false)
        }
    }
}

// The parts of a multipart whose body is from a to z of m, under the part
// k: cut at the lines --boundary, until --boundary--.
fn mime_multipart(t: *MimeTree, m: [u8], a: i64, z: i64, k: i64, depth: i64, digest: bool) (r: i64) {
    mut r = 0
    let bd: [u8] = mime_copy(t.parts[k].boundary, false)
    let i: i64 = a
    let start: i64 = -1         // where the part under way starts
    let closed: bool = false
    while i < z && !closed {
        // the line at i
        let e: i64 = i
        while e < z && m[e] != '\n' {
            mut e = e + 1
        }
        let next: i64 = e + 1
        if next > z { mut next = z }
        let le: i64 = e
        if le > i && m[le - 1] == '\r' { mut le = le - 1 }
        let delim: i64 = 0
        if le - i >= bd.len + 2 && m[i] == '-' && m[i + 1] == '-' {
            let same: bool = true
            for j in 0..bd.len {
                if m[i + 2 + j] != bd[j] { mut same = false }
            }
            if same {
                // white space may follow (transport padding)
                let j: i64 = i + 2 + bd.len
                let close: bool = j + 1 < le + 0 && m[j] == '-' && m[j + 1] == '-'
                if close { mut j = j + 2 }
                let pad: bool = true
                while j < le {
                    if m[j] != ' ' && m[j] != '\t' { mut pad = false }
                    mut j = j + 1
                }
                if pad {
                    mut delim = 1
                    if close { mut delim = 2 }
                }
            }
        }
        if delim > 0 {
            if start >= 0 {
                // the CR LF before the line is the delimiter's
                let pe: i64 = i
                if pe > start && m[pe - 1] == '\n' { mut pe = pe - 1 }
                if pe > start && m[pe - 1] == '\r' { mut pe = pe - 1 }
                let x: i64 = mime_add(t, m, start, pe, k, depth + 1, digest)
                mut r = r + 1
            }
            if delim == 2 {
                mut closed = true
            } else {
                mut start = next
            }
        }
        mut i = next
    }
    if !closed {
        // no last boundary: the part under way goes to the end
        mut t.bad = t.bad + 1
        if start >= 0 {
            let x: i64 = mime_add(t, m, start, z, k, depth + 1, digest)
            mut r = r + 1
        }
    }
    free(bd)
}

// The tree of the parts of the message msg, at most 1000 parts and 20
// deep: a new MimeTree that mime_free gives back.
fn mime_parse(msg: [u8]) (r: *MimeTree) {
    mut r = mime_parse_with(msg, 1000, 20)
}

fn mime_parse_with(msg: [u8], parts: i64, depth: i64) (r: *MimeTree) {
    let t = make(MimeTree)
    let n: i64 = parts
    if n < 1 { mut n = 1 }
    mut t.parts = make([MimePart], n)
    mut t.max_depth = depth
    let e: i64 = mime_add(t, msg, 0, msg.len, -1, 0, false)
    mut r = t
}

fn mime_free(t: *MimeTree) {
    for i in 0..t.count {
        let p: *MimePart = &t.parts[i]
        mail_head_free(p.head)
        free(p.type)
        free(p.charset)
        free(p.boundary)
        free(p.filename)
        free(p.id)
    }
    free(t.parts)
    free(t)
}

// === Contents ===

// Quoted-printable: the bytes of the text v at the end of b, how many
// bytes were not right (an = that starts no code stays as it is).  White
// space at the end of a line is left out, as RFC 2045 says.
fn mime_qp(b: *Buf, v: [u8]) (r: i64) {
    mut r = 0
    let e: i64 = buf_room(b, v.len)
    let i: i64 = 0
    while i < v.len {
        // a line
        let le: i64 = i
        while le < v.len && v[le] != '\n' {
            mut le = le + 1
        }
        let hard: bool = le < v.len
        let end: i64 = le
        if end > i && v[end - 1] == '\r' { mut end = end - 1 }
        while end > i && (v[end - 1] == ' ' || v[end - 1] == '\t') {
            mut end = end - 1
        }
        let soft: bool = end > i && v[end - 1] == '='
        if soft { mut end = end - 1 }
        let j: i64 = i
        while j < end {
            let c: i64 = v[j]
            if c == '=' && j + 2 < end && mime_hexv(v[j + 1]) >= 0 && mime_hexv(v[j + 2]) >= 0 {
                mut e = buf_byte(b, mime_hexv(v[j + 1]) * 16 + mime_hexv(v[j + 2]))
                mut j = j + 3
            } else {
                if c == '=' { mut r = r + 1 }
                mut e = buf_byte(b, c)
                mut j = j + 1
            }
        }
        if hard && !soft { mut e = buf_str(b, "\r\n") }
        mut i = le + 1
    }
}

// Base64 as MIME has it: the bytes at the end of b, how many characters
// that are not of base64 were passed over.
fn mime_base64(b: *Buf, v: [u8]) (r: i64) {
    mut r = 0
    let e: i64 = buf_room(b, v.len / 4 * 3 + 3)
    let acc: i64 = 0
    let bits: i64 = 0
    let done: bool = false
    for i in 0..v.len {
        let c: i64 = v[i]
        if !done {
            if c == '=' {
                mut done = true
            } else {
                let x: i64 = b64_value(c)
                if x >= 0 {
                    mut acc = ((acc << 6) | x) & 16777215
                    mut bits = bits + 6
                    if bits >= 8 {
                        mut bits = bits - 8
                        mut e = buf_byte(b, (acc >> bits) & 255)
                    }
                } else if !mime_space(c) {
                    mut r = r + 1
                }
            }
        }
    }
}

// The content of the part i, without its transfer encoding, at the end of
// b: how many bytes were not right.
fn mime_body(t: *MimeTree, i: i64, b: *Buf) (r: i64) {
    let p: *MimePart = &t.parts[i]
    if p.encoding == MIME_BASE64 {
        mut r = mime_base64(b, p.body)
    } else if p.encoding == MIME_QP {
        mut r = mime_qp(b, p.body)
    } else {
        mut r = 0
        let e: i64 = buf_add(b, p.body)
    }
}

// The content of the part i in UTF-8 at the end of b, from its charset:
// how many bytes were not right, or -1 for a charset that is not known
// (and nothing at the end of b).
fn mime_text(t: *MimeTree, i: i64, b: *Buf) (r: i64) {
    let p: *MimePart = &t.parts[i]
    let cs: i64 = CS_WINDOWS1252
    if p.charset.len > 0 { mut cs = charset_find(p.charset) }
    mut r = -1
    if cs < 0 { return }
    let raw = make(Buf)
    let bad: i64 = mime_body(t, i, raw)
    mut r = charset_decode(cs, buf_view(raw), b) + bad
    let e: i64 = buf_free(raw)
    free(raw)
}

// === Writing ===

struct MimeOut {
    head: Buf,          // the fields set, as they go out
    names: Buf,         // the names of the fields set, a line feed after each
    parts: Buf,         // the parts, each its header and body
    ends: Buf,          // where each part ends in parts (8 bytes each)
    count: i64
}

fn mime_new() (r: *MimeOut) {
    mut r = make(MimeOut)
}

fn mime_out_free(w: *MimeOut) {
    let e: i64 = buf_free(&w.head)
    mut e = buf_free(&w.names)
    mut e = buf_free(&w.parts)
    mut e = buf_free(&w.ends)
    free(w)
}

// true when the bytes are ASCII without control characters other than tab.
fn mime_ascii(v: [u8]) (r: bool) {
    mut r = true
    for i in 0..v.len {
        if v[i] >= 127 || (v[i] < 32 && v[i] != '\t') { mut r = false }
    }
}

// The length of the character of UTF-8 that starts with the byte c.
fn mime_utf8_len(c: i64) (r: i64) {
    mut r = 1
    if c >= 0xc0 { mut r = 2 }
    if c >= 0xe0 { mut r = 3 }
    if c >= 0xf0 { mut r = 4 }
}

// The text v (UTF-8) as encoded words of B, with a space between two, at
// the end of b; col is the column where it starts: the column after it.
// A word is 75 characters at most and has whole characters.
fn mime_encode_words(b: *Buf, v: [u8], col: i64) (r: i64) {
    mut r = col
    let e: i64 = 0
    let i: i64 = 0
    while i < v.len {
        // as many whole characters as fit: 39 bytes are 52 of base64
        let j: i64 = i
        let go: bool = true
        while go && j < v.len {
            let n: i64 = mime_utf8_len(v[j])
            if j + n - i > 39 || j + n > v.len {
                mut go = false
                if j == i { mut j = v.len }
            } else {
                mut j = j + n
            }
        }
        if i > 0 {
            // fold before the next word
            mut e = buf_str(b, "\r\n ")
            mut r = 1
        }
        mut e = buf_str(b, "=?UTF-8?B?")
        let before: i64 = b.len
        mut e = b64_put(b, v[i..j])
        mut e = buf_str(b, "?=")
        mut r = r + 12 + b.len - before
        mut i = j
    }
}

// The value v of an unstructured field at the end of b, after "Name: ":
// as it is when it is ASCII (folded at white space), else in encoded
// words.
fn mime_put_text(b: *Buf, v: [u8], col: i64) (r: i64) {
    mut r = 1
    if !mime_ascii(v) || mime_has_word(v) || mime_long_word(v, 70) {
        let k: i64 = mime_encode_words(b, v, col)
        return
    }
    let c: i64 = col
    let i: i64 = 0
    while i < v.len {
        // the next word with the white space before it
        let j: i64 = i
        while j < v.len && (v[j] == ' ' || v[j] == '\t') {
            mut j = j + 1
        }
        while j < v.len && v[j] != ' ' && v[j] != '\t' {
            mut j = j + 1
        }
        if c + j - i > 78 && i > 0 && (v[i] == ' ' || v[i] == '\t') {
            mut r = buf_str(b, "\r\n")
            mut c = 0
        }
        mut r = buf_add(b, v[i..j])
        mut c = c + j - i
        mut i = j
    }
}

// The byte c as two hex digits in upper case at the end of b.
fn mime_hex2(b: *Buf, c: i64) (r: i64) {
    let d: string = "0123456789ABCDEF"
    mut r = buf_byte(b, str_at(d, (c >> 4) & 15))
    mut r = buf_byte(b, str_at(d, c & 15))
}

// true when v has a run without white space longer than n.
fn mime_long_word(v: [u8], n: i64) (r: bool) {
    mut r = false
    let run: i64 = 0
    for i in 0..v.len {
        if v[i] == ' ' || v[i] == '\t' {
            mut run = 0
        } else {
            mut run = run + 1
            if run > n { mut r = true }
        }
    }
}

// true when v has something that a reader would take for an encoded word.
fn mime_has_word(v: [u8]) (r: bool) {
    mut r = false
    for i in 0..v.len {
        if v[i] == '=' && i + 1 < v.len && v[i + 1] == '?' { mut r = true }
    }
}

// The field name: value at the end of the header of w (and its name in
// the list of names set).
fn mime_put_field(w: *MimeOut, name: string, v: [u8], text: bool) (r: i64) {
    mut r = buf_str(&w.head, name)
    mut r = buf_str(&w.head, ": ")
    if text {
        mut r = mime_put_text(&w.head, v, str_len(name) + 2)
    } else {
        mut r = buf_add(&w.head, v)
    }
    mut r = buf_str(&w.head, "\r\n")
    mut r = buf_str(&w.names, name)
    mut r = buf_byte(&w.names, '\n')
}

// The field name with the text v (UTF-8): encoded words where it is not
// ASCII.  The end of a line in v is a space.
fn mime_set(w: *MimeOut, name: string, v: [u8]) {
    let c: [u8] = mime_copy(v, false)
    for i in 0..c.len {
        if c[i] == '\r' || c[i] == '\n' { mut c[i] = ' ' }
    }
    let e: i64 = mime_put_field(w, name, c, true)
    free(c)
}

// The field name with the n addresses of a (lib/mail.al), their names in
// encoded words where they are not ASCII.
fn mime_set_addrs(w: *MimeOut, name: string, a: [MailAddr], n: i64) {
    let b = make(Buf)
    let e: i64 = 0
    let col: i64 = str_len(name) + 2
    for i in 0..n {
        let start: i64 = b.len
        if i > 0 {
            mut e = buf_str(b, ",\r\n ")
            mut col = 1
            mut start = b.len
        }
        if a[i].name.len > 0 && (!mime_ascii(a[i].name) || mime_has_word(a[i].name)) {
            mut col = mime_encode_words(b, a[i].name, col)
            mut e = buf_str(b, " <")
            mut e = mail_spec_put(b, &a[i])
            mut e = buf_byte(b, '>')
        } else {
            mut e = mail_addr_put(b, &a[i])
        }
        mut col = col + b.len - start
    }
    mut e = mime_put_field(w, name, buf_view(b), false)
    mut e = buf_free(b)
    free(b)
}

// One part: its header lines and its body, at the end of the parts of w.
fn mime_part_end(w: *MimeOut) (r: i64) {
    mut r = buf_need(&w.ends, 8)
    __mem_store(w.ends.ptr + w.ends.len, w.parts.len)
    mut w.ends.len = w.ends.len + 8
    mut w.count = w.count + 1
}

// The text v (UTF-8) as quoted-printable in lines of 76 at the end of b,
// its lines ending in CR LF.
fn mime_put_qp(b: *Buf, v: [u8]) (r: i64) {
    mut r = 1
    let col: i64 = 0
    let i: i64 = 0
    while i < v.len {
        let c: i64 = v[i]
        if c == '\r' && i + 1 < v.len && v[i + 1] == '\n' {
            mut i = i + 1
        } else if c == '\n' {
            mut r = buf_str(b, "\r\n")
            mut col = 0
            mut i = i + 1
        } else {
            // white space before the end of a line, = and bytes that are not
            // printable are encoded; a dot at the start of a line too
            let next_end: bool = i + 1 >= v.len || v[i + 1] == '\n' || v[i + 1] == '\r'
            let enc: bool = c == '=' || c >= 127 || (c < 32 && c != '\t') || ((c == ' ' || c == '\t') && next_end) || (c == '.' && col == 0)
            let n: i64 = 1
            if enc { mut n = 3 }
            if col + n > 75 {
                mut r = buf_str(b, "=\r\n")
                mut col = 0
            }
            if enc {
                mut r = buf_byte(b, '=')
                mut r = mime_hex2(b, c)
            } else {
                mut r = buf_byte(b, c)
            }
            mut col = col + n
            mut i = i + 1
        }
    }
    // the text ends with the end of a line
    if v.len == 0 || v[v.len - 1] != '\n' { mut r = buf_str(b, "\r\n") }
}

// The text v in lines that it can go out in as 7bit: ASCII, lines of 998
// at most, the ends of lines CR LF.
fn mime_7bit_ok(v: [u8]) (r: bool) {
    mut r = true
    let col: i64 = 0
    for i in 0..v.len {
        let c: i64 = v[i]
        if c == '\n' {
            mut col = 0
        } else {
            mut col = col + 1
            if c >= 127 || (c < 32 && c != '\t' && c != '\r') || col > 900 { mut r = false }
            if c == '\r' && (i + 1 >= v.len || v[i + 1] != '\n') { mut r = false }
        }
    }
}

// The header and the body of a text part into b.
fn mime_text_part(b: *Buf, subtype: string, v: [u8]) (r: i64) {
    mut r = buf_str(b, "Content-Type: text/")
    mut r = buf_str(b, subtype)
    if mime_7bit_ok(v) {
        mut r = buf_str(b, "; charset=us-ascii\r\nContent-Transfer-Encoding: 7bit\r\n\r\n")
        let i: i64 = 0
        while i < v.len {
            if v[i] == '\n' && (i == 0 || v[i - 1] != '\r') { mut r = buf_byte(b, '\r') }
            mut r = buf_byte(b, v[i])
            mut i = i + 1
        }
        if v.len == 0 || v[v.len - 1] != '\n' { mut r = buf_str(b, "\r\n") }
    } else {
        // what is not UTF-8 goes as U+FFFD
        let u = make(Buf)
        let e: i64 = charset_decode(CS_UTF8, v, u)
        mut r = buf_str(b, "; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n")
        mut r = mime_put_qp(b, buf_view(u))
        mut e = buf_free(u)
        free(u)
    }
}

// A part of text (subtype "plain" or "html") of the text v in UTF-8.
fn mime_add_text(w: *MimeOut, subtype: string, v: [u8]) {
    let e: i64 = mime_text_part(&w.parts, subtype, v)
    mut e = mime_part_end(w)
}

// One part that is the text both as plain text and as HTML
// (multipart/alternative).
fn mime_add_alt(w: *MimeOut, plain: [u8], html: [u8]) {
    let inner = make(Buf)
    let e: i64 = mime_text_part(inner, "plain", plain)
    let second = make(Buf)
    mut e = mime_text_part(second, "html", html)
    let bd = make(Buf)
    mut e = mime_boundary(bd, buf_view(inner), buf_view(second))
    mut e = buf_str(&w.parts, "Content-Type: multipart/alternative; boundary=\"")
    mut e = buf_add(&w.parts, buf_view(bd))
    mut e = buf_str(&w.parts, "\"\r\n\r\n--")
    mut e = buf_add(&w.parts, buf_view(bd))
    mut e = buf_str(&w.parts, "\r\n")
    mut e = buf_add(&w.parts, buf_view(inner))
    // the end of the line before a boundary is the boundary's
    mut e = buf_str(&w.parts, "\r\n--")
    mut e = buf_add(&w.parts, buf_view(bd))
    mut e = buf_str(&w.parts, "\r\n")
    mut e = buf_add(&w.parts, buf_view(second))
    mut e = buf_str(&w.parts, "\r\n--")
    mut e = buf_add(&w.parts, buf_view(bd))
    mut e = buf_str(&w.parts, "--\r\n")
    mut e = mime_part_end(w)
    mut e = buf_free(inner)
    mut e = buf_free(second)
    mut e = buf_free(bd)
    free(inner)
    free(second)
    free(bd)
}

// A file: of the type ("application/pdf"), named name (UTF-8), its bytes
// in base64; an attachment, or inline when inline.
fn mime_add_file(w: *MimeOut, type: string, name: [u8], data: [u8]) {
    let e: i64 = mime_file_part(&w.parts, type, name, data, false)
    mut e = mime_part_end(w)
}

fn mime_add_inline(w: *MimeOut, type: string, name: [u8], data: [u8]) {
    let e: i64 = mime_file_part(&w.parts, type, name, data, true)
    mut e = mime_part_end(w)
}

// The parameter name of the value v (UTF-8) at the end of b: "; name=..."
// quoted when it is ASCII, else as RFC 2231 has it, with name= in an
// encoded word after it for old programs when old.
fn mime_put_param(b: *Buf, name: string, v: [u8], old: bool) (r: i64) {
    let safe: [u8] = mime_copy(v, false)
    for i in 0..safe.len {
        if safe[i] < 32 || safe[i] == 127 { mut safe[i] = '_' }
    }
    if mime_ascii(safe) && !mime_has_word(safe) && safe.len < 60 {
        mut r = buf_str(b, ";\r\n ")
        mut r = buf_str(b, name)
        mut r = buf_str(b, "=")
        mut r = mail_quote(b, safe)
    } else {
        // name*0*=utf-8''%E2..., in pieces of 60
        let i: i64 = 0
        let k: i64 = 0
        while i < safe.len || k == 0 {
            mut r = buf_str(b, ";\r\n ")
            mut r = buf_str(b, name)
            mut r = buf_byte(b, '*')
            mut r = buf_num(b, k)
            mut r = buf_str(b, "*=")
            if k == 0 { mut r = buf_str(b, "utf-8''") }
            let col: i64 = 0
            while i < safe.len && col < 48 {
                let c: i64 = safe[i]
                if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_' {
                    mut r = buf_byte(b, c)
                    mut col = col + 1
                } else {
                    mut r = buf_byte(b, '%')
                    mut r = mime_hex2(b, c)
                    mut col = col + 3
                }
                mut i = i + 1
            }
            mut k = k + 1
        }
        if old {
            mut r = buf_str(b, ";\r\n name=\"")
            let x: i64 = mime_encode_words(b, safe, 7)
            mut r = buf_byte(b, '"')
        }
    }
    free(safe)
}

fn mime_file_part(b: *Buf, type: string, name: [u8], data: [u8], inline: bool) (r: i64) {
    mut r = buf_str(b, "Content-Type: ")
    mut r = buf_str(b, type)
    if name.len > 0 { mut r = mime_put_param(b, "name", name, false) }
    mut r = buf_str(b, "\r\nContent-Disposition: ")
    if inline { mut r = buf_str(b, "inline") } else { mut r = buf_str(b, "attachment") }
    if name.len > 0 { mut r = mime_put_param(b, "filename", name, false) }
    mut r = buf_str(b, "\r\nContent-Transfer-Encoding: base64\r\n\r\n")
    let i: i64 = 0
    while i < data.len {
        let j: i64 = i + 57
        if j > data.len { mut j = data.len }
        mut r = b64_put(b, data[i..j])
        mut r = buf_str(b, "\r\n")
        mut i = j
    }
}

// A boundary that is in none of the texts a and c, at the end of b.
fn mime_boundary(b: *Buf, a: [u8], c: [u8]) (r: i64) {
    mut r = 0
    let go: bool = true
    let start: i64 = b.len
    while go {
        mut b.len = start
        let rnd: [u8] = make([u8], 12)
        let e: i64 = __random(rnd.ptr, 12)
        mut e = buf_str(b, "=_")
        for i in 0..12 {
            mut e = buf_hex(b, rnd[i], 2)
        }
        free(rnd)
        let bd: [u8] = buf_view(b)[start..b.len]
        mut go = mime_contains(a, bd) || mime_contains(c, bd)
    }
}

// true when the bytes s are in v.
fn mime_contains(v: [u8], s: [u8]) (r: bool) {
    mut r = false
    let i: i64 = 0
    while !r && i + s.len <= v.len {
        let same: bool = true
        let j: i64 = 0
        while same && j < s.len {
            if v[i + j] != s[j] { mut same = false }
            mut j = j + 1
        }
        if same { mut r = true }
        mut i = i + 1
    }
}

// The time t (seconds since 1970) as the Date of RFC 5322, in UTC, at the
// end of b: "Thu, 24 Dec 2026 12:00:00 +0000".
fn mime_date(b: *Buf, t: i64) (r: i64) {
    let days: i64 = t / 86400
    let secs: i64 = t % 86400
    if secs < 0 {
        mut secs = secs + 86400
        mut days = days - 1
    }
    // Howard Hinnant's civil_from_days
    let z: i64 = days + 719468
    let era: i64 = z / 146097
    if z < 0 { mut era = (z - 146096) / 146097 }
    let doe: i64 = z - era * 146097
    let yoe: i64 = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let y: i64 = yoe + era * 400
    let doy: i64 = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp: i64 = (5 * doy + 2) / 153
    let d: i64 = doy - (153 * mp + 2) / 5 + 1
    let m: i64 = mp + 3
    if mp >= 10 { mut m = mp - 9 }
    if m <= 2 { mut y = y + 1 }
    let wd: i64 = (days % 7 + 11) % 7
    let names: string = "SunMonTueWedThuFriSat"
    let months: string = "JanFebMarAprMayJunJulAugSepOctNovDec"
    for k in 0..3 {
        mut r = buf_byte(b, str_at(names, wd * 3 + k))
    }
    mut r = buf_str(b, ", ")
    if d < 10 { mut r = buf_byte(b, '0') }
    mut r = buf_num(b, d)
    mut r = buf_byte(b, ' ')
    for k in 0..3 {
        mut r = buf_byte(b, str_at(months, (m - 1) * 3 + k))
    }
    mut r = buf_byte(b, ' ')
    mut r = buf_num(b, y)
    mut r = buf_byte(b, ' ')
    let parts: [i64] = [secs / 3600, secs / 60 % 60, secs % 60]
    for k in 0..3 {
        if k > 0 { mut r = buf_byte(b, ':') }
        if parts[k] < 10 { mut r = buf_byte(b, '0') }
        mut r = buf_num(b, parts[k])
    }
    free(parts)
    mut r = buf_str(b, " +0000")
}

// true when the field name was set.
fn mime_was_set(w: *MimeOut, name: string) (r: bool) {
    let v: [u8] = buf_view(&w.names)
    mut r = false
    let i: i64 = 0
    while i < v.len {
        let e: i64 = i
        while e < v.len && v[e] != '\n' {
            mut e = e + 1
        }
        if mail_is(v[i..e], name) { mut r = true }
        mut i = e + 1
    }
}

// The message: its fields, then its parts, at the end of b; domain is for
// the Message-ID.  1, or 0 without memory.
fn mime_write(w: *MimeOut, domain: string, b: *Buf) (r: i64) {
    mut r = 1
    let e: i64 = 0
    if !mime_was_set(w, "date") {
        mut e = buf_str(b, "Date: ")
        mut e = mime_date(b, __time_ns() / 1000000000)
        mut e = buf_str(b, "\r\n")
    }
    if !mime_was_set(w, "message-id") {
        let rnd: [u8] = make([u8], 16)
        mut e = __random(rnd.ptr, 16)
        mut e = buf_str(b, "Message-ID: <")
        for i in 0..16 {
            mut e = buf_hex(b, rnd[i], 2)
        }
        mut e = buf_byte(b, '@')
        mut e = buf_str(b, domain)
        mut e = buf_str(b, ">\r\n")
        free(rnd)
    }
    if !mime_was_set(w, "mime-version") { mut e = buf_str(b, "MIME-Version: 1.0\r\n") }
    mut e = buf_add(b, buf_view(&w.head))
    let parts: [u8] = buf_view(&w.parts)
    let ends: [i64] = view([i64], w.ends.ptr, w.ends.len / 8)
    if w.count == 0 {
        mut e = mime_text_part(b, "plain", parts[0..0])
    } else if w.count == 1 {
        mut e = buf_add(b, parts)
    } else {
        let bd = make(Buf)
        mut e = mime_boundary(bd, parts, buf_view(&w.head))
        mut e = buf_str(b, "Content-Type: multipart/mixed; boundary=\"")
        mut e = buf_add(b, buf_view(bd))
        mut e = buf_str(b, "\"\r\n\r\nThis is a message in MIME format.\r\n")
        let start: i64 = 0
        for i in 0..w.count {
            // the end of the line before a boundary is the boundary's
            if i > 0 { mut e = buf_str(b, "\r\n") }
            mut e = buf_str(b, "--")
            mut e = buf_add(b, buf_view(bd))
            mut e = buf_str(b, "\r\n")
            mut e = buf_add(b, parts[start..ends[i]])
            mut start = ends[i]
        }
        mut e = buf_str(b, "\r\n--")
        mut e = buf_add(b, buf_view(bd))
        mut e = buf_str(b, "--\r\n")
        mut e = buf_free(bd)
        free(bd)
    }
}
