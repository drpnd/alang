// lib/mailtext.al: a mail as a person reads it: who wrote it and when,
// what it says, and what hangs on it; for a program that shows a mail in
// a few lines, or hands it to a language model (lib/mailagent.al).
//
//   import "lib/mailtext.al"
//
//   let m: *MailText = mailtext_read(msg, 8000)     // the text: at most 8000 bytes
//   // m.from, m.to, m.cc, m.subject, m.date   the fields, decoded (UTF-8)
//   // m.addr          the address of the sender, in lower case
//   // m.id, m.parent, m.thread   the Message-ID, that of the mail it answers,
//   //                 and that of the mail its conversation began with
//   // m.time, m.zone  Date: seconds since 1970, and its zone in seconds
//   //                 east of UTC; m.time is -1 when it cannot be read
//   // m.text          what the sender wrote, without the mails quoted
//   //                 under it and without the signature
//   // m.quote         the quoted text that was left out
//   // m.files         the attachments, a line for each: "name (type)"; a
//   //                 mail on the mail by its subject: "Invoice (message/rfc822)"
//   mailtext_free(m)
//
// The text is made part by part, as a mail program shows a mail: the
// parts of a multipart one after the other, an empty line between two
// (text, a picture, more text: both texts); of a multipart/alternative
// one part, the first that is plain text and says something, else the
// last that says something (a page); of a multipart/related its root
// (the part that its start names, else the first).  A part of text/html
// is read with mailtext_html.  Attachments are no text, and neither is a
// mail that hangs on the mail (message/rfc822 or message/global): it is a
// file, named by its subject, and what is in it is not listed.  m.kind
// is MAILTEXT_PLAIN when all of the text is plain text, MAILTEXT_HTML
// when some of it was a page, MAILTEXT_NONE for a mail without text.
// Each text is UTF-8 from the charset of its part (lib/charset.al); a
// part that names none, or one that is not known, is taken as UTF-8 when
// it is that, else as windows-1252.  Lines end with LF, white space at
// the ends of lines and more than one empty line between two are left
// out, and so are characters that cannot be seen or that steer a
// terminal: control characters, the marks that turn the direction of
// text, spaces without width.  The same holds for the fields: a field is
// one line.
//
// mailtext_html(b, html) is the text of a page of HTML: its tags taken
// away, the ends of its blocks as ends of lines, its character
// references read (the names of HTML 4, and numbers), white space as one
// space outside of <pre>, list items with "- ", the lines of a
// <blockquote> with "> ", and the address of a link behind its text
// when it is a short one of http or https and not the text itself.
// What is in <script>, <style>, <title> and comments is left out.
//
// What a mail quotes.  mailtext_unquote(text, body, quote) parts the
// text of an answer: the lines that begin with ">" and the line that
// introduces them ("On ..., Bob wrote:") go to quote, and so does
// everything from a line "-----Original Message-----" or from the fields
// of the mail that is answered (From:, Sent:, Subject:) on; a signature
// (from a line "-- " on) goes nowhere.  A mail that passes another one on
// (a subject with Fwd:, a line "Forwarded message") keeps all of it: what
// it passes on is what it says.  mailtext_read gives the whole text when
// nothing but quotes would be left.
//
// mailtext_date(value) reads the Date of RFC 5322, also in its older
// forms (two digits of a year, the names of zones of North America, the
// form of asctime).  mailtext_subject_key(b, subject) is a subject
// without its Re: and Fwd:, in lower case: the same for every mail of a
// conversation.
//
// Every length is the caller's: a message is read as far as it is
// given (the start of one is enough, as imap_fetch_first gives it), and
// the text and the quote are cut at max bytes, at the end of a character
// (m.cut says how many bytes of the text were left out).
//
// Import it as import "lib/mailtext.al" (it imports lib/mime.al, lib/str.al
// and the libraries they import).

import "lib/mime.al"
import "lib/str.al"

// Where the text of a mail is from.
const MAILTEXT_NONE = 0     // the mail has no part of text
const MAILTEXT_PLAIN = 1    // parts of text/plain
const MAILTEXT_HTML = 2     // a part of text/html, its tags taken away, among them

const MAILTEXT_DEPTH = 32           // parts deeper than this are not read (mime_parse keeps to 20)

const MAILTEXT_LINK_MAX = 120       // a link's address of more bytes is not shown

struct MailText {
    from: string,       // the fields, each one line of UTF-8; "" for none
    to: string,
    cc: string,
    reply_to: string,
    subject: string,
    date: string,
    addr: string,       // the address of the first sender, in lower case; "" for none
    id: string,         // Message-ID without < >; "" for none
    parent: string,     // In-Reply-To, the same
    thread: string,     // the first of References, else parent, else id
    time: i64,          // Date: seconds since 1970, -1 when it cannot be read
    zone: i64,          // its zone: seconds east of UTC
    text: string,       // what the sender wrote
    quote: string,      // the earlier mails it quotes
    kind: i64,          // MAILTEXT_PLAIN, MAILTEXT_HTML or MAILTEXT_NONE
    quoted: i64,        // lines that went to quote
    cut: i64,           // bytes of the text that were left out at its end
    files: string,      // the attachments: "name (type)", a line feed after each
    nfiles: i64,
    forward: bool,      // the subject says that it passes a mail on
    automatic: bool,    // from a mailing list or a machine (List-Id, Precedence, Auto-Submitted)
    bad: i64            // what was not right in its MIME
}

// === Small things ===

// A new string of the bytes, without the zero bytes among them.
fn mailtext_string(v: [u8]) (r: string) {
    let n: i64 = 0
    for c in v {
        if c != 0 { mut n = n + 1 }
    }
    let p: i64 = __malloc(n + 1)
    let k: i64 = 0
    for c in v {
        if c != 0 {
            __byte_store(p, k, c)
            mut k = k + 1
        }
    }
    __byte_store(p, n, 0)
    mut r = p
}

fn mailtext_space(c: i64) (r: bool) {
    mut r = c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == 12
}

// The bytes v without the white space at their ends.
fn mailtext_trim(v: [u8]) (r: [u8]) {
    let a: i64 = 0
    let e: i64 = v.len
    while a < e && mailtext_space(v[a]) {
        mut a = a + 1
    }
    while e > a && mailtext_space(v[e - 1]) {
        mut e = e - 1
    }
    mut r = v[a..e]
}

// true when v begins with the string w, in any case of ASCII.
fn mailtext_begins(v: [u8], w: string) (r: bool) {
    let n: i64 = str_len(w)
    mut r = v.len >= n
    let i: i64 = 0
    while r && i < n {
        if mail_lower(v[i]) != mail_lower(str_at(w, i)) { mut r = false }
        mut i = i + 1
    }
}

// Where the string w stands in v at or behind from, in any case of
// ASCII, or -1.
fn mailtext_find(v: [u8], w: string, from: i64) (r: i64) {
    let n: i64 = str_len(w)
    let i: i64 = from
    mut r = -1
    while r < 0 && i + n <= v.len {
        if mailtext_begins(v[i..], w) { mut r = i }
        mut i = i + 1
    }
}

// The character that starts at v[i]: its code point and its bytes; -1
// and one byte for what is no UTF-8.
fn mailtext_char(v: [u8], i: i64) (cp: i64, n: i64) {
    let c: i64 = v[i]
    mut cp = c
    mut n = 1
    if c < 128 { return }
    let need: i64 = 0
    let low: i64 = 0
    if c >= 0xc2 && c <= 0xdf {
        mut need = 1
        mut cp = c & 0x1f
        mut low = 0x80
    } else if c >= 0xe0 && c <= 0xef {
        mut need = 2
        mut cp = c & 0x0f
        mut low = 0x800
    } else if c >= 0xf0 && c <= 0xf4 {
        mut need = 3
        mut cp = c & 0x07
        mut low = 0x10000
    } else {
        mut cp = -1
        return
    }
    if i + need >= v.len {
        mut cp = -1
        return
    }
    for k in 1..=need {
        let d: i64 = v[i + k]
        if d < 0x80 || d > 0xbf {
            mut cp = -1
            return
        }
        mut cp = (cp << 6) | (d & 0x3f)
    }
    if cp < low || cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff) {
        mut cp = -1
        return
    }
    mut n = need + 1
    return
}

// The code point cp as UTF-8 at the end of b.
fn mailtext_put_char(b: *Buf, cp: i64) {
    if cp < 0x80 {
        buf_byte(b, cp)
    } else if cp < 0x800 {
        buf_byte(b, 0xc0 | (cp >> 6))
        buf_byte(b, 0x80 | (cp & 0x3f))
    } else if cp < 0x10000 {
        buf_byte(b, 0xe0 | (cp >> 12))
        buf_byte(b, 0x80 | ((cp >> 6) & 0x3f))
        buf_byte(b, 0x80 | (cp & 0x3f))
    } else {
        buf_byte(b, 0xf0 | (cp >> 18))
        buf_byte(b, 0x80 | ((cp >> 12) & 0x3f))
        buf_byte(b, 0x80 | ((cp >> 6) & 0x3f))
        buf_byte(b, 0x80 | (cp & 0x3f))
    }
}

// true when v is UTF-8.
fn mailtext_utf8(v: [u8]) (r: bool) {
    mut r = true
    let i: i64 = 0
    while r && i < v.len {
        let (cp, n) = mailtext_char(v, i)
        if cp < 0 { mut r = false }
        mut i = i + n
    }
}

// What becomes of a character in the text of a mail: itself; a space for
// the spaces that do not break and a tab; -1 for one that cannot be seen
// or that steers the program that shows it (control characters, the
// marks of direction, spaces and joiners without width, a soft hyphen, a
// byte order mark).  A line feed stays.
fn mailtext_clean(cp: i64) (r: i64) {
    mut r = cp
    if cp == '\n' { return }
    if cp == '\t' || cp == 0xa0 || cp == 0x2007 || cp == 0x202f { return ' ' }
    if cp < 32 || (cp >= 0x7f && cp <= 0x9f) { return -1 }
    if cp == 0xad || cp == 0x34f || cp == 0x61c || cp == 0x180e || cp == 0xfeff { return -1 }
    if cp >= 0x200b && cp <= 0x200f { return -1 }
    if cp >= 0x202a && cp <= 0x202e { return -1 }
    if cp >= 0x2060 && cp <= 0x206f { return -1 }
    if cp >= 0xfff9 && cp <= 0xfffb { return -1 }
}

// The value of a field as one line at the end of b: its characters
// cleaned, a line end as a space, white space as one space, none at its
// ends.
fn mailtext_line(b: *Buf, v: [u8]) {
    let from: i64 = b.len
    let space: bool = false
    let i: i64 = 0
    while i < v.len {
        let (cp, n) = mailtext_char(v, i)
        let c: i64 = 0xfffd
        if cp >= 0 { mut c = mailtext_clean(cp) }
        if c == ' ' || c == '\n' {
            mut space = true
        } else if c >= 0 {
            if space && b.len > from { buf_byte(b, ' ') }
            mut space = false
            mailtext_put_char(b, c)
        }
        mut i = i + n
    }
}

// How many of the first max bytes of v are whole characters: v.len when
// it fits.
fn mailtext_fit(v: [u8], max: i64) (r: i64) {
    mut r = v.len
    if v.len > max {
        mut r = max
        if r < 0 { mut r = 0 }
        // back to the start of the character that max cuts
        while r > 0 && v[r] >= 0x80 && v[r] <= 0xbf {
            mut r = r - 1
        }
    }
}

// === Dates ===

// The days since 1970-01-01 of a date.
fn mailtext_days(y: i64, m: i64, d: i64) (r: i64) {
    let yy: i64 = y
    if m <= 2 { mut yy = y - 1 }
    let era: i64 = yy / 400
    if yy < 0 { mut era = (yy - 399) / 400 }
    let yoe: i64 = yy - era * 400
    let mm: i64 = m - 3
    if m <= 2 { mut mm = m + 9 }
    let doy: i64 = (153 * mm + 2) / 5 + d - 1
    let doe: i64 = yoe * 365 + yoe / 4 - yoe / 100 + doy
    mut r = era * 146097 + doe - 719468
}

// The year, month (1 to 12) and day of the days since 1970-01-01.
fn mailtext_civil(days: i64) (y: i64, m: i64, d: i64) {
    let z: i64 = days + 719468
    let era: i64 = z / 146097
    if z < 0 { mut era = (z - 146096) / 146097 }
    let doe: i64 = z - era * 146097
    let yoe: i64 = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    mut y = yoe + era * 400
    let doy: i64 = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp: i64 = (5 * doy + 2) / 153
    mut d = doy - (153 * mp + 2) / 5 + 1
    mut m = mp + 3
    if mp >= 10 { mut m = mp - 9 }
    if m <= 2 { mut y = y + 1 }
    return
}

// The days since 1970-01-01 of a time t in a zone (seconds east of UTC):
// the date that a clock there shows.
fn mailtext_day_of(t: i64, zone: i64) (r: i64) {
    let s: i64 = t + zone
    mut r = s / 86400
    if s < 0 && s % 86400 != 0 { mut r = r - 1 }
}

// The name of the day of the week of the days since 1970-01-01.
fn mailtext_weekday(days: i64) (r: string) {
    // 1970-01-01 was a Thursday
    let k: i64 = days % 7
    if k < 0 { mut k = k + 7 }
    mut r = match k {
        0 => "Thursday",
        1 => "Friday",
        2 => "Saturday",
        3 => "Sunday",
        4 => "Monday",
        5 => "Tuesday",
        _ => "Wednesday"
    }
}

fn mailtext_two(b: *Buf, n: i64) {
    if n < 10 { buf_byte(b, '0') }
    buf_num(b, n)
}

// The days since 1970-01-01 as 2026-12-24 at the end of b.
fn mailtext_put_day(b: *Buf, days: i64) {
    let (y, m, d) = mailtext_civil(days)
    buf_num(b, y)
    buf_byte(b, '-')
    mailtext_two(b, m)
    buf_byte(b, '-')
    mailtext_two(b, d)
}

// The time t as a clock in the zone shows it, 2026-12-24 10:05, at the
// end of b.
fn mailtext_put_time(b: *Buf, t: i64, zone: i64) {
    let days: i64 = mailtext_day_of(t, zone)
    let rest: i64 = t + zone - days * 86400
    mailtext_put_day(b, days)
    buf_byte(b, ' ')
    mailtext_two(b, rest / 3600)
    buf_byte(b, ':')
    mailtext_two(b, rest % 3600 / 60)
}

// A date 2026-12-24 as days since 1970-01-01, or -1 when v is none.
fn mailtext_day(v: [u8]) (r: i64) {
    mut r = -1
    if v.len != 10 || v[4] != '-' || v[7] != '-' { return }
    let n: [i64] = [0, 0, 0]
    let at: i64 = 0
    let ok: bool = true
    for i in 0..10 {
        if i == 4 || i == 7 {
            mut at = at + 1
        } else if v[i] >= '0' && v[i] <= '9' {
            mut n[at] = n[at] * 10 + v[i] - '0'
        } else {
            mut ok = false
        }
    }
    if ok && n[0] >= 1970 && n[1] >= 1 && n[1] <= 12 && n[2] >= 1 && n[2] <= 31 {
        let days: i64 = mailtext_days(n[0], n[1], n[2])
        // a day that the month has: 02-30 is none
        let (y, m, d) = mailtext_civil(days)
        if y == n[0] && m == n[1] && d == n[2] { mut r = days }
    }
    free(n)
}

// The number of the month whose three letters w is (any case), or 0.
fn mailtext_month(w: [u8]) (r: i64) {
    mut r = 0
    if w.len != 3 { return }
    let names: string = "janfebmaraprmayjunjulaugsepoctnovdec"
    for k in 0..12 {
        if mail_lower(w[0]) == str_at(names, k * 3) && mail_lower(w[1]) == str_at(names, k * 3 + 1) && mail_lower(w[2]) == str_at(names, k * 3 + 2) {
            mut r = k + 1
        }
    }
}

// The hours east of UTC of the name of a zone (RFC 5322, 4.3, and JST),
// times 100; 0 for one that is not known, as that RFC says.
fn mailtext_zone_name(w: [u8]) (r: i64) {
    mut r = 0
    if mail_is(w, "est") { mut r = -500 }
    if mail_is(w, "edt") { mut r = -400 }
    if mail_is(w, "cst") { mut r = -600 }
    if mail_is(w, "cdt") { mut r = -500 }
    if mail_is(w, "mst") { mut r = -700 }
    if mail_is(w, "mdt") { mut r = -600 }
    if mail_is(w, "pst") { mut r = -800 }
    if mail_is(w, "pdt") { mut r = -700 }
    if mail_is(w, "jst") { mut r = 900 }
}

// The time of a field Date ("Thu, 24 Dec 2026 10:05:00 +0900"; also
// without the day of the week or the seconds, with a year of two digits,
// with the name of a zone, with comments, and as asctime writes it): t in
// seconds since 1970, or -1 when v is no date, and zone, its zone in
// seconds east of UTC.
fn mailtext_date(v: [u8]) (t: i64, zone: i64) {
    mut t = -1
    mut zone = 0
    let day: i64 = -1
    let month: i64 = 0
    let year: i64 = -1
    let hh: i64 = -1
    let mi: i64 = -1
    let ss: i64 = 0
    let i: i64 = 0
    let ok: bool = true
    while i < v.len && ok {
        let c: i64 = v[i]
        if c == '(' {
            // a comment, with comments in it
            let depth: i64 = 0
            let go: bool = true
            while go && i < v.len {
                if v[i] == '\\' {
                    mut i = i + 1
                } else if v[i] == '(' {
                    mut depth = depth + 1
                } else if v[i] == ')' {
                    mut depth = depth - 1
                    if depth == 0 { mut go = false }
                }
                mut i = i + 1
            }
        } else if c >= '0' && c <= '9' {
            let n: i64 = 0
            let digits: i64 = 0
            while i < v.len && v[i] >= '0' && v[i] <= '9' && digits < 9 {
                mut n = n * 10 + v[i] - '0'
                mut digits = digits + 1
                mut i = i + 1
            }
            if i < v.len && v[i] == ':' && hh < 0 {
                // the time of day: hours, minutes, and seconds when they are there
                mut hh = n
                mut mi = 0
                let md: i64 = 0
                mut i = i + 1
                while i < v.len && v[i] >= '0' && v[i] <= '9' && md < 2 {
                    mut mi = mi * 10 + v[i] - '0'
                    mut md = md + 1
                    mut i = i + 1
                }
                if md == 0 { mut ok = false }
                if i < v.len && v[i] == ':' {
                    mut i = i + 1
                    let sd: i64 = 0
                    while i < v.len && v[i] >= '0' && v[i] <= '9' && sd < 2 {
                        mut ss = ss * 10 + v[i] - '0'
                        mut sd = sd + 1
                        mut i = i + 1
                    }
                    if sd == 0 { mut ok = false }
                }
            } else if day < 0 && digits <= 2 {
                mut day = n
            } else if year < 0 {
                mut year = n
                if digits == 2 && n < 50 { mut year = n + 2000 }
                if digits == 2 && n >= 50 { mut year = n + 1900 }
                if digits == 3 { mut year = n + 1900 }
            } else {
                mut ok = false
            }
        } else if (c == '+' || c == '-') && hh >= 0 {
            // +0900: hours and minutes
            let n: i64 = 0
            let digits: i64 = 0
            mut i = i + 1
            while i < v.len && v[i] >= '0' && v[i] <= '9' && digits < 4 {
                mut n = n * 10 + v[i] - '0'
                mut digits = digits + 1
                mut i = i + 1
            }
            if digits == 4 && n % 100 < 60 {
                mut zone = (n / 100) * 3600 + (n % 100) * 60
                if c == '-' { mut zone = 0 - zone }
            } else {
                mut ok = false
            }
        } else if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') {
            let from: i64 = i
            while i < v.len && ((v[i] >= 'a' && v[i] <= 'z') || (v[i] >= 'A' && v[i] <= 'Z')) {
                mut i = i + 1
            }
            let w: [u8] = v[from..i]
            if month == 0 && mailtext_month(w) > 0 {
                mut month = mailtext_month(w)
            } else if hh >= 0 {
                let z: i64 = mailtext_zone_name(w)
                mut zone = (z / 100) * 3600
            }
            // else the day of the week
        } else {
            mut i = i + 1
        }
    }
    if !ok || day < 1 || day > 31 || month == 0 || year < 1900 || year > 9999 || hh < 0 || hh > 23 || mi > 59 || ss > 60 {
        mut zone = 0
        return
    }
    mut t = mailtext_days(year, month, day) * 86400 + hh * 3600 + mi * 60 + ss - zone
    return
}

// === HTML ===

// The names of the characters of HTML 4, each with its code point: the
// table in pieces, "" behind the last.
fn mailtext_names(k: i64) (r: string) {
    mut r = ""
    if k == 0 {
        mut r = " AElig:198 Aacute:193 Acirc:194 Agrave:192 Alpha:913 Aring:197 Atilde:195 Auml:196 Beta:914 Ccedil:199 Chi:935 Dagger:8225 Delta:916 ETH:208 "
    } else if k == 1 {
        mut r = " Eacute:201 Ecirc:202 Egrave:200 Epsilon:917 Eta:919 Euml:203 Gamma:915 Iacute:205 Icirc:206 Igrave:204 Iota:921 Iuml:207 Kappa:922 Lambda:923 Mu:924 "
    } else if k == 2 {
        mut r = " Ntilde:209 Nu:925 OElig:338 Oacute:211 Ocirc:212 Ograve:210 Omega:937 Omicron:927 Oslash:216 Otilde:213 Ouml:214 Phi:934 Pi:928 Prime:8243 Psi:936 "
    } else if k == 3 {
        mut r = " Rho:929 Scaron:352 Sigma:931 THORN:222 Tau:932 Theta:920 Uacute:218 Ucirc:219 Ugrave:217 Upsilon:933 Uuml:220 Xi:926 Yacute:221 Yuml:376 Zeta:918 "
    } else if k == 4 {
        mut r = " aacute:225 acirc:226 acute:180 aelig:230 agrave:224 alefsym:8501 alpha:945 amp:38 and:8743 ang:8736 apos:39 aring:229 asymp:8776 atilde:227 auml:228 "
    } else if k == 5 {
        mut r = " bdquo:8222 beta:946 brvbar:166 bull:8226 cap:8745 ccedil:231 cedil:184 cent:162 chi:967 circ:710 clubs:9827 cong:8773 copy:169 crarr:8629 cup:8746 "
    } else if k == 6 {
        mut r = " curren:164 dArr:8659 dagger:8224 darr:8595 deg:176 delta:948 diams:9830 divide:247 eacute:233 ecirc:234 egrave:232 empty:8709 emsp:8195 ensp:8194 "
    } else if k == 7 {
        mut r = " epsilon:949 equiv:8801 eta:951 eth:240 euml:235 euro:8364 exist:8707 fnof:402 forall:8704 frac12:189 frac14:188 frac34:190 frasl:8260 gamma:947 "
    } else if k == 8 {
        mut r = " ge:8805 gt:62 hArr:8660 harr:8596 hearts:9829 hellip:8230 iacute:237 icirc:238 iexcl:161 igrave:236 image:8465 infin:8734 int:8747 iota:953 iquest:191 "
    } else if k == 9 {
        mut r = " isin:8712 iuml:239 kappa:954 lArr:8656 lambda:955 lang:9001 laquo:171 larr:8592 lceil:8968 ldquo:8220 le:8804 lfloor:8970 lowast:8727 loz:9674 lrm:8206 "
    } else if k == 10 {
        mut r = " lsaquo:8249 lsquo:8216 lt:60 macr:175 mdash:8212 micro:181 middot:183 minus:8722 mu:956 nabla:8711 nbsp:160 ndash:8211 ne:8800 ni:8715 not:172 "
    } else if k == 11 {
        mut r = " notin:8713 nsub:8836 ntilde:241 nu:957 oacute:243 ocirc:244 oelig:339 ograve:242 oline:8254 omega:969 omicron:959 oplus:8853 or:8744 ordf:170 ordm:186 "
    } else if k == 12 {
        mut r = " oslash:248 otilde:245 otimes:8855 ouml:246 para:182 part:8706 permil:8240 perp:8869 phi:966 pi:960 piv:982 plusmn:177 pound:163 prime:8242 prod:8719 "
    } else if k == 13 {
        mut r = " prop:8733 psi:968 quot:34 rArr:8658 radic:8730 rang:9002 raquo:187 rarr:8594 rceil:8969 rdquo:8221 real:8476 reg:174 rfloor:8971 rho:961 rlm:8207 "
    } else if k == 14 {
        mut r = " rsaquo:8250 rsquo:8217 sbquo:8218 scaron:353 sdot:8901 sect:167 shy:173 sigma:963 sigmaf:962 sim:8764 spades:9824 sub:8834 sube:8838 sum:8721 "
    } else if k == 15 {
        mut r = " sup:8835 sup1:185 sup2:178 sup3:179 supe:8839 szlig:223 tau:964 there4:8756 theta:952 thetasym:977 thinsp:8201 thorn:254 tilde:732 times:215 "
    } else if k == 16 {
        mut r = " trade:8482 uArr:8657 uacute:250 uarr:8593 ucirc:251 ugrave:249 uml:168 upsih:978 upsilon:965 uuml:252 weierp:8472 xi:958 yacute:253 yen:165 yuml:255 "
    } else if k == 17 {
        mut r = " zeta:950 zwj:8205 zwnj:8204 "
    }
}

// The code point of the name of a character ("eacute"), or -1.
fn mailtext_named(w: [u8]) (r: i64) {
    mut r = -1
    if w.len == 0 || w.len > 8 { return }
    let k: i64 = 0
    let go: bool = true
    while go {
        let t: string = mailtext_names(k)
        let n: i64 = str_len(t)
        if n == 0 {
            mut go = false
        } else {
            // " name:" in the piece
            let i: i64 = 0
            while i + w.len + 2 <= n && r < 0 {
                if str_at(t, i) == ' ' && str_at(t, i + 1 + w.len) == ':' {
                    let same: bool = true
                    for j in 0..w.len {
                        if str_at(t, i + 1 + j) != w[j] { mut same = false }
                    }
                    if same {
                        mut r = 0
                        let d: i64 = i + 2 + w.len
                        while d < n && str_at(t, d) != ' ' {
                            mut r = r * 10 + str_at(t, d) - '0'
                            mut d = d + 1
                        }
                    }
                }
                mut i = i + 1
            }
            if r >= 0 { mut go = false }
            mut k = k + 1
        }
    }
}

// The character reference that starts at v[i] (an "&"): its code point
// and its bytes; -1 and one byte when it is none.
fn mailtext_ref(v: [u8], i: i64) (cp: i64, n: i64) {
    mut cp = -1
    mut n = 1
    let j: i64 = i + 1
    if j < v.len && v[j] == '#' {
        mut j = j + 1
        let hex: bool = j < v.len && (v[j] == 'x' || v[j] == 'X')
        if hex { mut j = j + 1 }
        let x: i64 = 0
        let digits: i64 = 0
        let go: bool = true
        let base: i64 = 10
        if hex { mut base = 16 }
        while go && j < v.len && digits < 8 {
            let c: i64 = v[j]
            let d: i64 = -1
            if c >= '0' && c <= '9' {
                mut d = c - '0'
            } else if hex && c >= 'a' && c <= 'f' {
                mut d = c - 'a' + 10
            } else if hex && c >= 'A' && c <= 'F' {
                mut d = c - 'A' + 10
            }
            if d < 0 {
                mut go = false
            } else {
                mut x = x * base + d
                mut digits = digits + 1
                mut j = j + 1
            }
        }
        if digits == 0 { return }
        if j < v.len && v[j] == ';' { mut j = j + 1 }
        mut cp = x
        if x == 0 || x > 0x10ffff || (x >= 0xd800 && x <= 0xdfff) { mut cp = 0xfffd }
        mut n = j - i
        return
    }
    let from: i64 = j
    while j < v.len && j - from < 9 && ((v[j] >= 'a' && v[j] <= 'z') || (v[j] >= 'A' && v[j] <= 'Z') || (v[j] >= '0' && v[j] <= '9')) {
        mut j = j + 1
    }
    if j < v.len && v[j] == ';' {
        let x: i64 = mailtext_named(v[from..j])
        if x >= 0 {
            mut cp = x
            mut n = j + 1 - i
        }
    }
    return
}

// The text of HTML that is being written.
struct MailHtml {
    out: *Buf,
    start: i64,         // where it began in out
    nl: i64,            // line ends that wait for the next character (0 to 2)
    sp: bool,           // a space waits
    line: bool,         // nothing stands on the line yet
    quote: i64,         // how deep in <blockquote>
    pre: i64,           // how deep in <pre>
    href: Buf,          // the address of the link that is open
    link: i64           // where its text began in out; -1: no link
}

// A character of the text: what waited before it, then its bytes.
fn mailtext_h_put(h: *MailHtml, cp: i64) {
    if h.nl > 0 && h.out.len > h.start {
        for k in 0..h.nl {
            buf_byte(h.out, '\n')
        }
        mut h.line = true
    }
    mut h.nl = 0
    if h.line {
        if h.quote > 0 { buf_str(h.out, "> ") }
        mut h.line = false
    } else if h.sp {
        buf_byte(h.out, ' ')
    }
    mut h.sp = false
    mailtext_put_char(h.out, cp)
}

// The end of a block: at least n line ends before what follows.
fn mailtext_h_break(h: *MailHtml, n: i64) {
    if h.nl < n { mut h.nl = n }
    mut h.sp = false
}

// How many line ends the tag of the name stands for, at its start and
// at its end: 2 for a paragraph, 1 for other blocks, 0 for the rest.
fn mailtext_h_block(name: [u8]) (r: i64) {
    mut r = 0
    if mail_is(name, "p") || mail_is(name, "pre") || mail_is(name, "blockquote") || mail_is(name, "hr") {
        mut r = 2
    } else if name.len == 2 && mail_lower(name[0]) == 'h' && name[1] >= '1' && name[1] <= '6' {
        mut r = 2
    } else if mail_is(name, "div") || mail_is(name, "tr") || mail_is(name, "li") || mail_is(name, "table") || mail_is(name, "ul") || mail_is(name, "ol") {
        mut r = 1
    } else if mail_is(name, "dl") || mail_is(name, "dt") || mail_is(name, "dd") || mail_is(name, "section") || mail_is(name, "article") || mail_is(name, "header") {
        mut r = 1
    } else if mail_is(name, "footer") || mail_is(name, "nav") || mail_is(name, "aside") || mail_is(name, "main") || mail_is(name, "address") || mail_is(name, "center") {
        mut r = 1
    } else if mail_is(name, "form") || mail_is(name, "fieldset") || mail_is(name, "figure") || mail_is(name, "figcaption") || mail_is(name, "caption") || mail_is(name, "option") {
        mut r = 1
    }
}

// The text of v, which may have character references, at the end of b.
fn mailtext_h_value(b: *Buf, v: [u8]) {
    let i: i64 = 0
    while i < v.len {
        if v[i] == '&' {
            let (cp, n) = mailtext_ref(v, i)
            if cp >= 0 { mailtext_put_char(b, cp) } else { buf_byte(b, '&') }
            mut i = i + n
        } else {
            buf_byte(b, v[i])
            mut i = i + 1
        }
    }
}

// The link that is open ends: its address behind its text, when it is a
// short one of the web and not the text itself.
fn mailtext_h_link(h: *MailHtml) {
    if h.link < 0 { return }
    let from: i64 = h.link
    if from > h.out.len { mut from = h.out.len }
    let text: [u8] = mailtext_trim(buf_view(h.out)[from..])
    let href: [u8] = mailtext_trim(buf_view(&h.href))
    let web: bool = mailtext_begins(href, "http://") || mailtext_begins(href, "https://")
    if web && text.len > 0 && href.len <= MAILTEXT_LINK_MAX {
        // the text may be the address, with or without its scheme
        let bare: [u8] = href[7..]
        if mailtext_begins(href, "https://") { mut bare = href[8..] }
        let same: bool = mail_same(text, href) || mail_same(text, bare)
        if bare.len > 0 && bare[bare.len - 1] == '/' && mail_same(text, bare[0..bare.len - 1]) { mut same = true }
        let safe: bool = true
        for c in href {
            if c <= ' ' || c == '<' || c == '>' || c >= 0x7f { mut safe = false }
        }
        if !same && safe {
            mut h.sp = true
            mailtext_h_put(h, '<')
            buf_add(h.out, href)
            buf_byte(h.out, '>')
        }
    }
    mut h.link = -1
    buf_clear(&h.href)
}

// The text of the HTML v at the end of b: 1, or 0 without memory.
fn mailtext_html(b: *Buf, v: [u8]) (r: i64) {
    let h = make(MailHtml)
    mut h.out = b
    mut h.start = b.len
    mut h.line = true
    mut h.link = -1
    let i: i64 = 0
    while i < v.len {
        let c: i64 = v[i]
        if c == '<' && i + 3 < v.len && v[i + 1] == '!' && v[i + 2] == '-' && v[i + 3] == '-' {
            // a comment
            let e: i64 = mailtext_find(v, "-->", i + 4)
            mut i = v.len
            if e >= 0 { mut i = e + 3 }
        } else if c == '<' && i + 1 < v.len && (v[i + 1] == '!' || v[i + 1] == '?') {
            // a declaration
            while i < v.len && v[i] != '>' {
                mut i = i + 1
            }
            mut i = i + 1
        } else if c == '<' && i + 1 < v.len && (v[i + 1] == '/' || (v[i + 1] >= 'a' && v[i + 1] <= 'z') || (v[i + 1] >= 'A' && v[i + 1] <= 'Z')) {
            // a tag: its name, then its attributes up to ">"
            let closing: bool = v[i + 1] == '/'
            let j: i64 = i + 1
            if closing { mut j = j + 1 }
            let from: i64 = j
            while j < v.len && !mailtext_space(v[j]) && v[j] != '>' && v[j] != '/' {
                mut j = j + 1
            }
            let name: [u8] = v[from..j]
            let anchor: bool = mail_is(name, "a")
            if anchor { mailtext_h_link(h) }
            let go: bool = true
            while go && j < v.len {
                while j < v.len && (mailtext_space(v[j]) || v[j] == '/') {
                    mut j = j + 1
                }
                if j >= v.len || v[j] == '>' {
                    mut go = false
                } else {
                    let an: i64 = j
                    while j < v.len && !mailtext_space(v[j]) && v[j] != '=' && v[j] != '>' && v[j] != '/' {
                        mut j = j + 1
                    }
                    let attr: [u8] = v[an..j]
                    if attr.len == 0 { mut j = j + 1 }
                    while j < v.len && mailtext_space(v[j]) {
                        mut j = j + 1
                    }
                    if j < v.len && v[j] == '=' {
                        mut j = j + 1
                        while j < v.len && mailtext_space(v[j]) {
                            mut j = j + 1
                        }
                        let vs: i64 = j
                        let ve: i64 = j
                        if j < v.len && (v[j] == '"' || v[j] == '\'') {
                            let q: i64 = v[j]
                            mut j = j + 1
                            mut vs = j
                            while j < v.len && v[j] != q {
                                mut j = j + 1
                            }
                            mut ve = j
                            mut j = j + 1
                        } else {
                            while j < v.len && !mailtext_space(v[j]) && v[j] != '>' {
                                mut j = j + 1
                            }
                            mut ve = j
                        }
                        if ve > v.len { mut ve = v.len }
                        if anchor && !closing && mail_is(attr, "href") {
                            buf_clear(&h.href)
                            mailtext_h_value(&h.href, v[vs..ve])
                            mut h.link = b.len
                        }
                    }
                }
            }
            mut i = j + 1
            if mail_is(name, "script") || mail_is(name, "style") || mail_is(name, "title") {
                if !closing {
                    // what is in it is no text: on to its end
                    let e: i64 = v.len
                    let k: i64 = i
                    let found: bool = false
                    while !found && k + 2 + name.len <= v.len {
                        if v[k] == '<' && v[k + 1] == '/' && mail_same(v[k + 2..k + 2 + name.len], name) {
                            mut e = k
                            mut found = true
                        }
                        mut k = k + 1
                    }
                    mut i = e
                }
            } else if mail_is(name, "br") {
                // every one is a line end
                if h.nl < 2 { mut h.nl = h.nl + 1 }
                mut h.sp = false
            } else if mail_is(name, "td") || mail_is(name, "th") {
                mut h.sp = true
            } else {
                let n: i64 = mailtext_h_block(name)
                if mail_is(name, "blockquote") {
                    mailtext_h_break(h, 2)
                    if closing {
                        if h.quote > 0 { mut h.quote = h.quote - 1 }
                    } else {
                        mut h.quote = h.quote + 1
                    }
                } else if mail_is(name, "pre") {
                    mailtext_h_break(h, 2)
                    if closing {
                        if h.pre > 0 { mut h.pre = h.pre - 1 }
                    } else {
                        mut h.pre = h.pre + 1
                    }
                } else if n > 0 {
                    mailtext_h_break(h, n)
                    if mail_is(name, "li") && !closing {
                        mailtext_h_put(h, '-')
                        mut h.sp = true
                    }
                }
            }
        } else {
            // text
            let cp: i64 = c
            let n: i64 = 1
            if c == '&' {
                let (x, k) = mailtext_ref(v, i)
                mut n = k
                if x >= 0 { mut cp = x }
            } else if c >= 128 {
                let (x, k) = mailtext_char(v, i)
                mut n = k
                mut cp = x
                if x < 0 { mut cp = 0xfffd }
            }
            mut i = i + n
            if h.pre > 0 && cp == '\n' {
                if h.nl < 2 { mut h.nl = h.nl + 1 }
            } else if h.pre > 0 && (cp == ' ' || cp == '\t') {
                mailtext_h_put(h, ' ')
            } else if mailtext_space(cp) || mailtext_clean(cp) == ' ' {
                mut h.sp = true
            } else if mailtext_clean(cp) >= 0 {
                mailtext_h_put(h, cp)
            }
        }
    }
    mailtext_h_link(h)
    buf_free(&h.href)
    free(h)
    mut r = 1
}

// === The text as it is shown ===

// The text v at the end of b, as a person reads it: lines that end with
// LF, no white space at their ends, one empty line at most between two,
// none at the start and the end, and the characters cleaned
// (mailtext_clean); what is no UTF-8 becomes U+FFFD.
fn mailtext_tidy(b: *Buf, v: [u8]) {
    let from: i64 = b.len
    let line: i64 = b.len       // where the line that is written began
    let empty: i64 = 0          // empty lines that wait
    let i: i64 = 0
    while i <= v.len {
        let cp: i64 = '\n'
        let n: i64 = 1
        if i < v.len {
            let (x, k) = mailtext_char(v, i)
            mut cp = 0xfffd
            mut n = k
            if x >= 0 { mut cp = x }
            // CR LF and a CR alone are ends of lines
            if cp == '\r' {
                mut cp = '\n'
                if i + 1 < v.len && v[i + 1] == '\n' { mut n = 2 }
            } else if cp != '\n' {
                mut cp = mailtext_clean(cp)
            }
        }
        mut i = i + n
        if cp == '\n' {
            // the white space at the end of the line goes
            while b.len > line && __byte_load(b.ptr, b.len - 1) == ' ' {
                mut b.len = b.len - 1
            }
            if b.len == line {
                if b.len > from { mut empty = 1 }
            } else {
                buf_byte(b, '\n')
                mut line = b.len
            }
        } else if cp >= 0 {
            if empty > 0 && b.len == line {
                buf_byte(b, '\n')
                mut line = b.len
            }
            mut empty = 0
            mailtext_put_char(b, cp)
        }
    }
    // no line end behind the last line
    if b.len > from && __byte_load(b.ptr, b.len - 1) == '\n' { mut b.len = b.len - 1 }
}

// The subject without the marks of an answer and of a mail passed on
// (Re:, Fwd: and their like, also "Re[2]:"), in lower case of ASCII, at
// the end of b: the same for every mail of a conversation.  true when
// one of the marks says that the mail passes another on.
fn mailtext_subject_key(b: *Buf, subject: [u8]) (forward: bool) {
    mut forward = false
    let v: [u8] = mailtext_trim(subject)
    let go: bool = true
    while go {
        mut go = false
        // letters, then "[N]" maybe, then a colon (also the wide one)
        let i: i64 = 0
        while i < v.len && i < 5 && ((v[i] >= 'a' && v[i] <= 'z') || (v[i] >= 'A' && v[i] <= 'Z')) {
            mut i = i + 1
        }
        let word: [u8] = v[0..i]
        if i < v.len && v[i] == '[' {
            let j: i64 = i + 1
            while j < v.len && v[j] >= '0' && v[j] <= '9' {
                mut j = j + 1
            }
            if j < v.len && v[j] == ']' && j > i + 1 { mut i = j + 1 }
        }
        let colon: i64 = 0
        if i < v.len && v[i] == ':' { mut colon = 1 }
        if i + 2 < v.len && v[i] == 0xef && v[i + 1] == 0xbc && v[i + 2] == 0x9a { mut colon = 3 }
        if colon > 0 {
            let answer: bool = mail_is(word, "re") || mail_is(word, "aw") || mail_is(word, "sv") || mail_is(word, "antw") || mail_is(word, "ref") || mail_is(word, "r")
            let passed: bool = mail_is(word, "fw") || mail_is(word, "fwd") || mail_is(word, "wg") || mail_is(word, "tr") || mail_is(word, "vs") || mail_is(word, "doorst")
            if answer || passed {
                if passed { mut forward = true }
                mut v = mailtext_trim(v[i + colon..])
                mut go = true
            }
        }
    }
    let space: bool = false
    let from: i64 = b.len
    for c in v {
        if mailtext_space(c) {
            mut space = true
        } else {
            if space && b.len > from { buf_byte(b, ' ') }
            mut space = false
            buf_byte(b, mail_lower(c))
        }
    }
}

// === What a mail quotes ===

const MAILTEXT_BODY = 0     // what becomes of a line: it is the sender's
const MAILTEXT_QUOTE = 1    //   it is quoted from an earlier mail
const MAILTEXT_DROP = 2     //   it is left out: a signature, the line before a quote

// true when the line is a mark of a mail that is passed on: "Forwarded
// message" between dashes, "Begin forwarded message:".
fn mailtext_forward_mark(l: [u8]) (r: bool) {
    mut r = mailtext_find(l, "forwarded message", 0) >= 0 || mailtext_find(l, "weitergeleitete nachricht", 0) >= 0
    // U+8EE2 U+9001 ("forwarded"), as the mail programs of Japan write it
    if l.len >= 6 {
        for i in 0..l.len - 5 {
            if l[i] == 0xe8 && l[i + 1] == 0xbb && l[i + 2] == 0xa2 && l[i + 3] == 0xe9 && l[i + 4] == 0x80 && l[i + 5] == 0x81 { mut r = true }
        }
    }
}

// true when the line is a row of dashes or of underscores, with words
// between the dashes or without.
fn mailtext_rule(l: [u8]) (r: bool) {
    let t: [u8] = mailtext_trim(l)
    mut r = false
    if t.len < 5 { return }
    let a: i64 = 0
    while a < t.len && t[a] == '-' {
        mut a = a + 1
    }
    let e: i64 = t.len
    while e > a && t[e - 1] == '-' {
        mut e = e - 1
    }
    if a >= 3 && (t.len - e >= 3 || e == a) { mut r = true }
    let under: i64 = 0
    for c in t {
        if c == '_' { mut under = under + 1 }
    }
    if under == t.len && under >= 10 { mut r = true }
}

// true when the line says that the mail which is answered follows:
// "-----Original Message-----", in the languages of the mail programs.
fn mailtext_original_mark(l: [u8]) (r: bool) {
    mut r = false
    if !mailtext_rule(l) { return }
    if mailtext_find(l, "original message", 0) >= 0 || mailtext_find(l, "nachricht-----", 0) >= 0 || mailtext_find(l, "message d'origine", 0) >= 0 { mut r = true }
    if mailtext_find(l, "mensaje original", 0) >= 0 || mailtext_find(l, "messaggio originale", 0) >= 0 || mailtext_find(l, "oorspronkelijk bericht", 0) >= 0 { mut r = true }
    // "the original message" in Japanese, and "the original mail" in Chinese (both scripts)
    if mailtext_find(l, "\xe5\x85\x83\xe3\x81\xae\xe3\x83\xa1\xe3\x83\x83\xe3\x82\xbb\xe3\x83\xbc\xe3\x82\xb8", 0) >= 0 { mut r = true }
    if mailtext_find(l, "\xe5\x8e\x9f\xe5\xa7\x8b\xe9\x82\xae\xe4\xbb\xb6", 0) >= 0 || mailtext_find(l, "\xe5\x8e\x9f\xe5\xa7\x8b\xe9\x83\xb5\xe4\xbb\xb6", 0) >= 0 { mut r = true }
}

// true when the line begins with one of the words, each with its colon
// and a "|" behind it ("From:|Von:|").
fn mailtext_starts_any(l: [u8], words: string) (r: bool) {
    mut r = false
    let t: [u8] = mailtext_trim(l)
    // a "*" or ">" of emphasis before the name of a field
    while t.len > 0 && t[0] == '*' {
        mut t = t[1..]
    }
    let w: [u8] = view([u8], words, str_len(words))
    let a: i64 = 0
    for i in 0..w.len {
        if w[i] == '|' {
            let one: [u8] = w[a..i]
            if t.len >= one.len && mail_same(t[0..one.len], one) { mut r = true }
            mut a = i + 1
        }
    }
}

// The lines of the text v that the sender wrote at the end of body, and
// those quoted from earlier mails at the end of quote (without their
// ">"); a signature goes to neither.  How many lines went to quote.
fn mailtext_unquote(v: [u8], body: *Buf, quote: *Buf) (r: i64) {
    mut r = 0
    // where the lines start
    let n: i64 = 1
    for c in v {
        if c == '\n' { mut n = n + 1 }
    }
    let starts: [i64] = make([i64], n + 1)
    let what: [u8] = make([u8], n)
    let k: i64 = 1
    for i in 0..v.len {
        if v[i] == '\n' {
            mut starts[k] = i + 1
            mut k = k + 1
        }
    }
    mut starts[n] = v.len + 1
    // from a line on, everything is the mail under the answer; or, from a
    // mark of a mail passed on, everything is the sender's
    let rest: i64 = n       // the first line of the mail under the answer
    let all: i64 = n        // the first line behind a mark of a mail passed on
    let i: i64 = 0
    while i < n && rest == n && all == n {
        let l: [u8] = v[starts[i]..starts[i + 1] - 1]
        if mailtext_forward_mark(l) {
            mut all = i
        } else if mailtext_original_mark(l) {
            mut rest = i
        } else if mailtext_starts_any(l, "From:|Von:|De:|Da:|Van:|\xe5\xb7\xae\xe5\x87\xba\xe4\xba\xba:|") {
            // the fields of the mail that is answered: a date and a subject near
            let date: bool = false
            let subject: bool = false
            let j: i64 = i + 1
            while j < n && j <= i + 5 {
                let m: [u8] = v[starts[j]..starts[j + 1] - 1]
                if mailtext_starts_any(m, "Sent:|Date:|Gesendet:|Datum:|Envoy\xc3\xa9:|Enviado:|Inviato:|Verzonden:|\xe9\x80\x81\xe4\xbf\xa1\xe6\x97\xa5\xe6\x99\x82:|\xe6\x97\xa5\xe6\x99\x82:|") { mut date = true }
                if mailtext_starts_any(m, "Subject:|Betreff:|Objet:|Asunto:|Oggetto:|Onderwerp:|\xe4\xbb\xb6\xe5\x90\x8d:|") { mut subject = true }
                mut j = j + 1
            }
            if date && subject {
                mut rest = i
                // a row of underscores or dashes right above belongs to it
                let p: i64 = i - 1
                while p >= 0 && mailtext_trim(v[starts[p]..starts[p + 1] - 1]).len == 0 {
                    mut p = p - 1
                }
                if p >= 0 && mailtext_rule(v[starts[p]..starts[p + 1] - 1]) { mut rest = p }
            }
        }
        mut i = i + 1
    }
    let signed: bool = false
    for j in 0..n {
        let l: [u8] = v[starts[j]..starts[j + 1] - 1]
        let quoted: bool = l.len > 0 && l[0] == '>'
        if j >= all {
            mut what[j] = MAILTEXT_BODY
        } else if j >= rest {
            mut what[j] = MAILTEXT_QUOTE
        } else if quoted {
            mut what[j] = MAILTEXT_QUOTE
            mut signed = false
        } else if signed {
            mut what[j] = MAILTEXT_DROP
        } else if (l.len == 3 && l[0] == '-' && l[1] == '-' && l[2] == ' ') || (l.len == 2 && l[0] == '-' && l[1] == '-') {
            // the signature, up to a quote or the mail under the answer
            mut signed = true
            mut what[j] = MAILTEXT_DROP
        } else {
            mut what[j] = MAILTEXT_BODY
        }
    }
    // the line that introduces a quote ("On ..., Bob wrote:") goes with it
    for j in 0..n {
        if what[j] == MAILTEXT_QUOTE && j < rest && (j == 0 || what[j - 1] != MAILTEXT_QUOTE) {
            let p: i64 = j - 1
            if p >= 0 && what[p] == MAILTEXT_BODY && v[starts[p]..starts[p + 1] - 1].len == 0 { mut p = p - 1 }
            if p >= 0 && what[p] == MAILTEXT_BODY {
                let l: [u8] = v[starts[p]..starts[p + 1] - 1]
                let wide: bool = l.len >= 3 && l[l.len - 3] == 0xef && l[l.len - 2] == 0xbc && l[l.len - 1] == 0x9a
                if (l.len > 0 && l[l.len - 1] == ':') || wide {
                    mut what[p] = MAILTEXT_DROP
                    // a line of one word ("wrote:") ends a line that was folded
                    let words: i64 = 1
                    for c in l {
                        if c == ' ' { mut words = words + 1 }
                    }
                    if words == 1 && p > 0 && what[p - 1] == MAILTEXT_BODY && v[starts[p - 1]..starts[p] - 1].len > 0 {
                        mut what[p - 1] = MAILTEXT_DROP
                    }
                }
            }
        }
    }
    for j in 0..n {
        let l: [u8] = v[starts[j]..starts[j + 1] - 1]
        if what[j] == MAILTEXT_BODY {
            buf_add(body, l)
            buf_byte(body, '\n')
        } else if what[j] == MAILTEXT_QUOTE {
            let a: i64 = 0
            if j < rest {
                // its marks, each with the space behind it
                while a < l.len && l[a] == '>' {
                    mut a = a + 1
                    if a < l.len && l[a] == ' ' { mut a = a + 1 }
                }
            }
            buf_add(quote, l[a..])
            buf_byte(quote, '\n')
            mut r = r + 1
        }
    }
    free(starts)
    free(what)
}

// === A mail ===

// The text of the part i of t in UTF-8 at the end of b: from its
// charset; a part that names none, or one that is not known, is UTF-8
// when its bytes are, else windows-1252.
fn mailtext_part(t: *MimeTree, i: i64, b: *Buf) {
    let p: *MimePart = &t.parts[i]
    let cs: i64 = -1
    if p.charset.len > 0 { mut cs = charset_find(p.charset) }
    let raw = make(Buf)
    let bad: i64 = mime_body(t, i, raw)
    if cs < 0 {
        mut cs = CS_WINDOWS1252
        if mailtext_utf8(buf_view(raw)) { mut cs = CS_UTF8 }
    }
    mut bad = charset_decode(cs, buf_view(raw), b)
    buf_free(raw)
    free(raw)
}

// The field of the name in h as one line, a new string ("" for none).
fn mailtext_field(h: *MailHead, name: string) (r: string) {
    let raw = make(Buf)
    let line = make(Buf)
    if mime_field(h, name, raw) == 1 { mailtext_line(line, buf_view(raw)) }
    mut r = mailtext_string(buf_view(line))
    buf_free(raw)
    free(raw)
    buf_free(line)
    free(line)
}

// The k-th message id (from 0) of the field of the name in h, without
// its < >, a new string; "" when there is none.
fn mailtext_msgid(h: *MailHead, name: string, k: i64) (r: string) {
    mut r = ""
    let f: i64 = mail_find(h, name, 0)
    let found: bool = false
    if f >= 0 {
        let u = make(Buf)
        mail_unfold(u, h.fields[f].value)
        let v: [u8] = buf_view(u)
        let seen: i64 = 0
        let i: i64 = 0
        while i < v.len && !found {
            if v[i] == '<' {
                let e: i64 = i + 1
                while e < v.len && v[e] != '>' && v[e] != '<' && !mailtext_space(v[e]) {
                    mut e = e + 1
                }
                if e < v.len && v[e] == '>' && e > i + 1 {
                    if seen == k {
                        let line = make(Buf)
                        mailtext_line(line, v[i + 1..e])
                        mut r = mailtext_string(buf_view(line))
                        buf_free(line)
                        free(line)
                        mut found = true
                    }
                    mut seen = seen + 1
                }
                mut i = e
            } else {
                mut i = i + 1
            }
        }
        buf_free(u)
        free(u)
    }
    if !found { mut r = mailtext_string(view([u8], "", 0)) }
}

// true when the part p of a mail is a file that hangs on it, not what
// the mail says.
fn mailtext_is_file(p: *MimePart) (r: bool) {
    let text: bool = mail_is(p.type, "text/plain") || mail_is(p.type, "text/html")
    mut r = p.disposition == MIME_ATTACHMENT || (p.filename.len > 0 && !text)
    if p.children > 0 || mailtext_begins(p.type, "multipart/") { mut r = false }
}

// true when the part p is a mail that hangs on the mail (message/rfc822,
// message/global: the mail is its child), which is a file to the one
// who reads it.
fn mailtext_is_mail(p: *MimePart) (r: bool) {
    mut r = p.children > 0 && mailtext_begins(p.type, "message/")
}

// true when the part i of t is in a mail that hangs on the mail.
fn mailtext_in_mail(t: *MimeTree, i: i64) (r: bool) {
    mut r = false
    let a: i64 = t.parts[i].parent
    let steps: i64 = 0
    while a >= 0 && !r && steps <= MAILTEXT_DEPTH {
        if mailtext_is_mail(&t.parts[a]) { mut r = true }
        mut a = t.parts[a].parent
        mut steps = steps + 1
    }
}

// The text v at the end of b, after an empty line when b has text
// already; nothing when v is empty.
fn mailtext_put_piece(b: *Buf, v: [u8]) {
    if v.len > 0 {
        if b.len > 0 { buf_str(b, "\n\n") }
        buf_add(b, v)
    }
}

// The child of the multipart i of t that is its root (multipart/related,
// RFC 2387): the one whose Content-ID its parameter start names, else
// the first; -1 when it has none.
fn mailtext_root(t: *MimeTree, i: i64) (r: i64) {
    mut r = -1
    let p: *MimePart = &t.parts[i]
    let start = make(Buf)
    let ct: i64 = mail_find(p.head, "content-type", 0)
    if ct >= 0 { mime_param(p.head.fields[ct].value, "start", start) }
    let id: [u8] = mailtext_trim(buf_view(start))
    if id.len >= 2 && id[0] == '<' && id[id.len - 1] == '>' { mut id = id[1..id.len - 1] }
    let j: i64 = i + 1
    while j < t.count && t.parts[j].depth > p.depth {
        if t.parts[j].parent == i {
            if r < 0 { mut r = j }
            if id.len > 0 && mail_same(t.parts[j].id, id) { mut r = j }
        }
        mut j = j + 1
    }
    buf_free(start)
    free(start)
}

// The text of the part i of t as a mail program shows it, tidied, at the
// end of b (after an empty line when b has text already): which kinds of
// text were in it, MAILTEXT_PLAIN and MAILTEXT_HTML as bits, 0 for none.
// Its depth in the tree bounds how deep it calls itself.
fn mailtext_walk(t: *MimeTree, i: i64, b: *Buf, depth: i64) (r: i64) {
    mut r = 0
    let p: *MimePart = &t.parts[i]
    if depth > MAILTEXT_DEPTH || mailtext_is_file(p) || mailtext_is_mail(p) { return }
    if p.children > 0 || mailtext_begins(p.type, "multipart/") {
        if mail_is(p.type, "multipart/alternative") {
            // one of them: the first of plain text that says something,
            // else the last that says something
            let one = make(Buf)
            let rich = make(Buf)
            let rich_kind: i64 = 0
            let plain: bool = false
            let j: i64 = i + 1
            while j < t.count && t.parts[j].depth > p.depth && !plain {
                if t.parts[j].parent == i {
                    buf_clear(one)
                    let k: i64 = mailtext_walk(t, j, one, depth + 1)
                    if k == MAILTEXT_PLAIN && one.len > 0 {
                        mut plain = true
                        mailtext_put_piece(b, buf_view(one))
                        mut r = k
                    } else if one.len > 0 {
                        buf_clear(rich)
                        buf_add(rich, buf_view(one))
                        mut rich_kind = k
                    }
                }
                mut j = j + 1
            }
            if !plain && rich.len > 0 {
                mailtext_put_piece(b, buf_view(rich))
                mut r = rich_kind
            }
            buf_free(one)
            free(one)
            buf_free(rich)
            free(rich)
        } else if mail_is(p.type, "multipart/related") {
            // the root; the other parts are what it shows (pictures)
            let root: i64 = mailtext_root(t, i)
            if root >= 0 { mut r = mailtext_walk(t, root, b, depth + 1) }
        } else {
            // mixed and every other: one after the other
            let j: i64 = i + 1
            while j < t.count && t.parts[j].depth > p.depth {
                if t.parts[j].parent == i { mut r = r | mailtext_walk(t, j, b, depth + 1) }
                mut j = j + 1
            }
        }
    } else if mail_is(p.type, "text/plain") || mail_is(p.type, "text/html") {
        let raw = make(Buf)
        let piece = make(Buf)
        mailtext_part(t, i, raw)
        if mail_is(p.type, "text/html") {
            let page = make(Buf)
            mailtext_html(page, buf_view(raw))
            mailtext_tidy(piece, buf_view(page))
            buf_free(page)
            free(page)
            if piece.len > 0 { mut r = MAILTEXT_HTML }
        } else {
            mailtext_tidy(piece, buf_view(raw))
            if piece.len > 0 { mut r = MAILTEXT_PLAIN }
        }
        mailtext_put_piece(b, buf_view(piece))
        buf_free(raw)
        free(raw)
        buf_free(piece)
        free(piece)
    }
}

// The mail msg (all of it, or its start) read: its fields, and at most
// max bytes of its text and as many of what it quotes.  A new MailText
// that mailtext_free gives back.
fn mailtext_read(msg: [u8], max: i64) (r: *MailText) {
    let m = make(MailText)
    let t: *MimeTree = mime_parse(msg)
    let h: *MailHead = t.parts[0].head
    mut m.from = mailtext_field(h, "from")
    mut m.to = mailtext_field(h, "to")
    mut m.cc = mailtext_field(h, "cc")
    mut m.reply_to = mailtext_field(h, "reply-to")
    mut m.subject = mailtext_field(h, "subject")
    mut m.date = mailtext_field(h, "date")
    mut m.id = mailtext_msgid(h, "message-id", 0)
    mut m.parent = mailtext_msgid(h, "in-reply-to", 0)
    mut m.thread = mailtext_msgid(h, "references", 0)
    if str_len(m.thread) == 0 {
        str_free(m.thread)
        if str_len(m.parent) > 0 { mut m.thread = mailtext_string(view([u8], m.parent, str_len(m.parent))) } else { mut m.thread = mailtext_string(view([u8], m.id, str_len(m.id))) }
    }
    mut m.bad = t.bad
    // the address of the sender
    let b = make(Buf)
    let f: i64 = mail_find(h, "from", 0)
    if f >= 0 {
        let u = make(Buf)
        mail_unfold(u, h.fields[f].value)
        let addrs: [MailAddr] = make([MailAddr], 4)
        let na: i64 = mail_addrs(buf_view(u), addrs)
        if na > 0 {
            for c in addrs[0].local {
                buf_byte(b, mail_lower(c))
            }
            buf_byte(b, '@')
            for c in addrs[0].domain {
                buf_byte(b, mail_lower(c))
            }
            mail_addrs_free(addrs, na)
        }
        free(addrs)
        buf_free(u)
        free(u)
    }
    let line = make(Buf)
    mailtext_line(line, buf_view(b))
    mut m.addr = mailtext_string(buf_view(line))
    buf_clear(line)
    // the date
    mut m.time = -1
    let d: i64 = mail_find(h, "date", 0)
    if d >= 0 {
        let (time, zone) = mailtext_date(h.fields[d].value)
        mut m.time = time
        mut m.zone = zone
    }
    // a list or a machine
    let auto: i64 = mail_find(h, "auto-submitted", 0)
    if auto >= 0 && !mail_is(mailtext_trim(h.fields[auto].value), "no") { mut m.automatic = true }
    let prec: i64 = mail_find(h, "precedence", 0)
    if prec >= 0 {
        let pv: [u8] = mailtext_trim(h.fields[prec].value)
        if mail_is(pv, "bulk") || mail_is(pv, "list") || mail_is(pv, "junk") { mut m.automatic = true }
    }
    if mail_find(h, "list-id", 0) >= 0 || mail_find(h, "list-unsubscribe", 0) >= 0 { mut m.automatic = true }
    buf_clear(b)
    mut m.forward = mailtext_subject_key(b, view([u8], m.subject, str_len(m.subject)))
    // the files: attachments, and mails that hang on the mail (what is in
    // those is theirs)
    let files = make(Buf)
    for i in 0..t.count {
        let p: *MimePart = &t.parts[i]
        let mail: bool = mailtext_is_mail(p)
        if (mailtext_is_file(p) || mail) && !mailtext_in_mail(t, i) {
            buf_clear(line)
            mailtext_line(line, p.filename)
            if line.len == 0 && mail && i + 1 < t.count {
                // a mail by its subject
                buf_clear(b)
                if mime_field(t.parts[i + 1].head, "subject", b) == 1 { mailtext_line(line, buf_view(b)) }
            }
            if line.len == 0 { buf_str(line, "(no name)") }
            buf_add(files, buf_view(line))
            buf_str(files, " (")
            buf_clear(line)
            mailtext_line(line, p.type)
            buf_add(files, buf_view(line))
            buf_str(files, ")\n")
            mut m.nfiles = m.nfiles + 1
        }
    }
    mut m.files = mailtext_string(buf_view(files))
    buf_free(files)
    free(files)
    // the text: the parts as a mail program shows them
    let raw = make(Buf)
    let whole = make(Buf)
    if t.count > 0 {
        let k: i64 = mailtext_walk(t, 0, whole, 0)
        if k & MAILTEXT_HTML != 0 {
            mut m.kind = MAILTEXT_HTML
        } else if k != 0 {
            mut m.kind = MAILTEXT_PLAIN
        }
    }
    // what it quotes, unless it passes a mail on
    let body = make(Buf)
    let quote = make(Buf)
    if m.forward {
        buf_add(body, buf_view(whole))
    } else {
        buf_clear(raw)
        buf_clear(b)
        mut m.quoted = mailtext_unquote(buf_view(whole), raw, b)
        mailtext_tidy(body, buf_view(raw))
        mailtext_tidy(quote, buf_view(b))
        if body.len == 0 {
            // nothing but quotes: the whole text is what it says
            buf_add(body, buf_view(whole))
            buf_clear(quote)
            mut m.quoted = 0
        }
    }
    let keep: i64 = mailtext_fit(buf_view(body), max)
    mut m.cut = body.len - keep
    mut m.text = mailtext_string(buf_view(body)[0..keep])
    mut m.quote = mailtext_string(buf_view(quote)[0..mailtext_fit(buf_view(quote), max)])
    buf_free(body)
    free(body)
    buf_free(quote)
    free(quote)
    buf_free(raw)
    free(raw)
    buf_free(whole)
    free(whole)
    buf_free(line)
    free(line)
    buf_free(b)
    free(b)
    mime_free(t)
    mut r = m
}

fn mailtext_free(m: *MailText) {
    str_free(m.from)
    str_free(m.to)
    str_free(m.cc)
    str_free(m.reply_to)
    str_free(m.subject)
    str_free(m.date)
    str_free(m.addr)
    str_free(m.id)
    str_free(m.parent)
    str_free(m.thread)
    str_free(m.text)
    str_free(m.quote)
    str_free(m.files)
    free(m)
}
