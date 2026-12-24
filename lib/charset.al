// lib/charset.al: text in the character sets of mail and the web, to
// UTF-8, as the Encoding Standard of WHATWG decodes them
// (https://encoding.spec.whatwg.org/), which browsers and the mail
// programs built on them follow.
//
//   import "lib/charset.al"
//
//   let cs: i64 = charset_find(label)      // "ISO-2022-JP", "utf-8", ...: -1 unknown
//   let b = make(Buf)
//   let bad: i64 = charset_decode(cs, bytes, b)   // UTF-8 at the end of b
//   // bad: how many errors became U+FFFD (0: the text was right)
//
// The encodings: UTF-8 (checked: what is not UTF-8 becomes U+FFFD, as the
// standard says), UTF-16LE and UTF-16BE; the single-byte encodings
// ISO-8859-2 to -16, windows-874 and windows-1250 to -1258, KOI8-R and
// KOI8-U, IBM866, macintosh and x-mac-cyrillic; gb18030 (also for the
// labels GBK and GB2312), Big5 (with HKSCS), EUC-JP, ISO-2022-JP,
// Shift_JIS (Windows-31J) and EUC-KR (UHC).  The labels are those of the
// standard, in any case and with white space around them; so
// ISO-8859-1, US-ASCII and latin1 are windows-1252, ISO-8859-9 is
// windows-1254 and ISO-8859-11 windows-874, as there.  A label that the
// standard does not have, or that it gives no decoder (ISO-2022-KR,
// UTF-7 and the like), is -1: reported, never guessed.  A byte order mark
// at the start of UTF-8 or UTF-16 is left out.
//
// The indexes of the standard are in lib/charset_tables.al, which
// lib/tests/charset_gen.js writes from the decoders of deno (three
// characters of base64 for each code point, read where they are: nothing
// is made at the start, so threads may decode at once).
//
// Import it as import "lib/charset.al" (it imports lib/buf.al).

import "lib/buf.al"
import "lib/charset_tables.al"

const CS_UTF8 = 1
const CS_UTF16LE = 2
const CS_UTF16BE = 3
const CS_GB18030 = 4
const CS_GBK = 5            // the decoder of gb18030
const CS_BIG5 = 6
const CS_EUCJP = 7
const CS_ISO2022JP = 8
const CS_SHIFTJIS = 9
const CS_EUCKR = 10
// the single-byte encodings, in the order of charset_single_table
const CS_IBM866 = 100
const CS_ISO8859_2 = 101
const CS_ISO8859_3 = 102
const CS_ISO8859_4 = 103
const CS_ISO8859_5 = 104
const CS_ISO8859_6 = 105
const CS_ISO8859_7 = 106
const CS_ISO8859_8 = 107
const CS_ISO8859_10 = 108
const CS_ISO8859_13 = 109
const CS_ISO8859_14 = 110
const CS_ISO8859_15 = 111
const CS_ISO8859_16 = 112
const CS_KOI8R = 113
const CS_KOI8U = 114
const CS_MACINTOSH = 115
const CS_WINDOWS874 = 116
const CS_WINDOWS1250 = 117
const CS_WINDOWS1251 = 118
const CS_WINDOWS1252 = 119
const CS_WINDOWS1253 = 120
const CS_WINDOWS1254 = 121
const CS_WINDOWS1255 = 122
const CS_WINDOWS1256 = 123
const CS_WINDOWS1257 = 124
const CS_WINDOWS1258 = 125
const CS_MAC_CYRILLIC = 126
const CS_ISO8859_8I = 127   // the table of ISO-8859-8

// The labels, a space after each, and their encodings.
const CS_LABELS_UTF8 = "unicode-1-1-utf-8 unicode11utf8 unicode20utf8 utf-8 utf8 x-unicode20utf8 "
const CS_LABELS_UTF16LE = "csunicode iso-10646-ucs-2 ucs-2 unicode unicodefeff utf-16 utf-16le "
const CS_LABELS_UTF16BE = "unicodefffe utf-16be "
const CS_LABELS_GBK = "chinese csgb2312 csiso58gb231280 gb2312 gb_2312 gb_2312-80 gbk iso-ir-58 x-gbk "
const CS_LABELS_GB18030 = "gb18030 "
const CS_LABELS_BIG5 = "big5 big5-hkscs cn-big5 csbig5 x-x-big5 "
const CS_LABELS_EUCJP = "cseucpkdfmtjapanese euc-jp x-euc-jp "
const CS_LABELS_ISO2022JP = "csiso2022jp iso-2022-jp "
const CS_LABELS_SHIFTJIS = "csshiftjis ms932 ms_kanji shift-jis shift_jis sjis windows-31j x-sjis "
const CS_LABELS_EUCKR = "cseuckr csksc56011987 euc-kr iso-ir-149 korean ks_c_5601-1987 ks_c_5601-1989 ksc5601 ksc_5601 windows-949 "
const CS_LABELS_IBM866 = "866 cp866 csibm866 ibm866 "
const CS_LABELS_8859_2 = "csisolatin2 iso-8859-2 iso-ir-101 iso8859-2 iso88592 iso_8859-2 iso_8859-2:1987 l2 latin2 "
const CS_LABELS_8859_3 = "csisolatin3 iso-8859-3 iso-ir-109 iso8859-3 iso88593 iso_8859-3 iso_8859-3:1988 l3 latin3 "
const CS_LABELS_8859_4 = "csisolatin4 iso-8859-4 iso-ir-110 iso8859-4 iso88594 iso_8859-4 iso_8859-4:1988 l4 latin4 "
const CS_LABELS_8859_5 = "csisolatincyrillic cyrillic iso-8859-5 iso-ir-144 iso8859-5 iso88595 iso_8859-5 iso_8859-5:1988 "
const CS_LABELS_8859_6 = "arabic asmo-708 csiso88596e csiso88596i csisolatinarabic ecma-114 iso-8859-6 iso-8859-6-e iso-8859-6-i iso-ir-127 iso8859-6 iso88596 iso_8859-6 iso_8859-6:1987 "
const CS_LABELS_8859_7 = "csisolatingreek ecma-118 elot_928 greek greek8 iso-8859-7 iso-ir-126 iso8859-7 iso88597 iso_8859-7 iso_8859-7:1987 sun_eu_greek "
const CS_LABELS_8859_8 = "csiso88598e csisolatinhebrew hebrew iso-8859-8 iso-8859-8-e iso-ir-138 iso8859-8 iso88598 iso_8859-8 iso_8859-8:1988 visual "
const CS_LABELS_8859_8I = "csiso88598i iso-8859-8-i logical "
const CS_LABELS_8859_10 = "csisolatin6 iso-8859-10 iso-ir-157 iso8859-10 iso885910 l6 latin6 "
const CS_LABELS_8859_13 = "iso-8859-13 iso8859-13 iso885913 "
const CS_LABELS_8859_14 = "iso-8859-14 iso8859-14 iso885914 "
const CS_LABELS_8859_15 = "csisolatin9 iso-8859-15 iso8859-15 iso885915 iso_8859-15 l9 "
const CS_LABELS_8859_16 = "iso-8859-16 "
const CS_LABELS_KOI8R = "cskoi8r koi koi8 koi8-r koi8_r "
const CS_LABELS_KOI8U = "koi8-ru koi8-u "
const CS_LABELS_MAC = "csmacintosh mac macintosh x-mac-roman "
const CS_LABELS_874 = "dos-874 iso-8859-11 iso8859-11 iso885911 tis-620 windows-874 "
const CS_LABELS_1250 = "cp1250 windows-1250 x-cp1250 "
const CS_LABELS_1251 = "cp1251 windows-1251 x-cp1251 "
const CS_LABELS_1252 = "ansi_x3.4-1968 ascii cp1252 cp819 csisolatin1 ibm819 iso-8859-1 iso-ir-100 iso8859-1 iso88591 iso_8859-1 iso_8859-1:1987 l1 latin1 us-ascii windows-1252 x-cp1252 "
const CS_LABELS_1253 = "cp1253 windows-1253 x-cp1253 "
const CS_LABELS_1254 = "cp1254 csisolatin5 iso-8859-9 iso-ir-148 iso8859-9 iso88599 iso_8859-9 iso_8859-9:1989 l5 latin5 windows-1254 x-cp1254 "
const CS_LABELS_1255 = "cp1255 windows-1255 x-cp1255 "
const CS_LABELS_1256 = "cp1256 windows-1256 x-cp1256 "
const CS_LABELS_1257 = "cp1257 windows-1257 x-cp1257 "
const CS_LABELS_1258 = "cp1258 windows-1258 x-cp1258 "
const CS_LABELS_MACCYR = "x-mac-cyrillic x-mac-ukrainian "

// true when the label l (lower case, trimmed) is one of the labels t.
fn charset_in(l: [u8], t: string) (r: bool) {
    mut r = false
    let n: i64 = str_len(t)
    let i: i64 = 0
    while !r && i < n {
        let e: i64 = i
        while e < n && str_at(t, e) != ' ' {
            mut e = e + 1
        }
        if e - i == l.len {
            let same: bool = true
            for k in 0..l.len {
                if str_at(t, i + k) != l[k] { mut same = false }
            }
            if same { mut r = true }
        }
        mut i = e + 1
    }
}

// The encoding of the label (any case, white space around it), or -1.
fn charset_find(label: [u8]) (r: i64) {
    mut r = 0 - 1
    let s: i64 = 0
    let e: i64 = label.len
    while s < e && (label[s] == ' ' || label[s] == '\t' || label[s] == '\n' || label[s] == '\r' || label[s] == 12) {
        mut s = s + 1
    }
    while e > s && (label[e - 1] == ' ' || label[e - 1] == '\t' || label[e - 1] == '\n' || label[e - 1] == '\r' || label[e - 1] == 12) {
        mut e = e - 1
    }
    if e - s > 40 || e == s { return }
    let l: [u8] = make([u8], e - s)
    for i in 0..l.len {
        let c: i64 = label[s + i]
        if c >= 'A' && c <= 'Z' { mut c = c + 32 }
        mut l[i] = u8(c)
    }
    if charset_in(l, CS_LABELS_UTF8) {
        mut r = CS_UTF8
    } else if charset_in(l, CS_LABELS_1252) {
        mut r = CS_WINDOWS1252
    } else if charset_in(l, CS_LABELS_ISO2022JP) {
        mut r = CS_ISO2022JP
    } else if charset_in(l, CS_LABELS_SHIFTJIS) {
        mut r = CS_SHIFTJIS
    } else if charset_in(l, CS_LABELS_EUCJP) {
        mut r = CS_EUCJP
    } else if charset_in(l, CS_LABELS_GBK) {
        mut r = CS_GBK
    } else if charset_in(l, CS_LABELS_GB18030) {
        mut r = CS_GB18030
    } else if charset_in(l, CS_LABELS_BIG5) {
        mut r = CS_BIG5
    } else if charset_in(l, CS_LABELS_EUCKR) {
        mut r = CS_EUCKR
    } else if charset_in(l, CS_LABELS_UTF16LE) {
        mut r = CS_UTF16LE
    } else if charset_in(l, CS_LABELS_UTF16BE) {
        mut r = CS_UTF16BE
    } else if charset_in(l, CS_LABELS_IBM866) {
        mut r = CS_IBM866
    } else if charset_in(l, CS_LABELS_8859_2) {
        mut r = CS_ISO8859_2
    } else if charset_in(l, CS_LABELS_8859_3) {
        mut r = CS_ISO8859_3
    } else if charset_in(l, CS_LABELS_8859_4) {
        mut r = CS_ISO8859_4
    } else if charset_in(l, CS_LABELS_8859_5) {
        mut r = CS_ISO8859_5
    } else if charset_in(l, CS_LABELS_8859_6) {
        mut r = CS_ISO8859_6
    } else if charset_in(l, CS_LABELS_8859_7) {
        mut r = CS_ISO8859_7
    } else if charset_in(l, CS_LABELS_8859_8) {
        mut r = CS_ISO8859_8
    } else if charset_in(l, CS_LABELS_8859_8I) {
        mut r = CS_ISO8859_8I
    } else if charset_in(l, CS_LABELS_8859_10) {
        mut r = CS_ISO8859_10
    } else if charset_in(l, CS_LABELS_8859_13) {
        mut r = CS_ISO8859_13
    } else if charset_in(l, CS_LABELS_8859_14) {
        mut r = CS_ISO8859_14
    } else if charset_in(l, CS_LABELS_8859_15) {
        mut r = CS_ISO8859_15
    } else if charset_in(l, CS_LABELS_8859_16) {
        mut r = CS_ISO8859_16
    } else if charset_in(l, CS_LABELS_KOI8R) {
        mut r = CS_KOI8R
    } else if charset_in(l, CS_LABELS_KOI8U) {
        mut r = CS_KOI8U
    } else if charset_in(l, CS_LABELS_MAC) {
        mut r = CS_MACINTOSH
    } else if charset_in(l, CS_LABELS_874) {
        mut r = CS_WINDOWS874
    } else if charset_in(l, CS_LABELS_1250) {
        mut r = CS_WINDOWS1250
    } else if charset_in(l, CS_LABELS_1251) {
        mut r = CS_WINDOWS1251
    } else if charset_in(l, CS_LABELS_1253) {
        mut r = CS_WINDOWS1253
    } else if charset_in(l, CS_LABELS_1254) {
        mut r = CS_WINDOWS1254
    } else if charset_in(l, CS_LABELS_1255) {
        mut r = CS_WINDOWS1255
    } else if charset_in(l, CS_LABELS_1256) {
        mut r = CS_WINDOWS1256
    } else if charset_in(l, CS_LABELS_1257) {
        mut r = CS_WINDOWS1257
    } else if charset_in(l, CS_LABELS_1258) {
        mut r = CS_WINDOWS1258
    } else if charset_in(l, CS_LABELS_MACCYR) {
        mut r = CS_MAC_CYRILLIC
    }
    free(l)
}

// The name of the encoding cs as the standard writes it, "" for none.
fn charset_name(cs: i64) (r: string) {
    mut r = ""
    if cs == CS_UTF8 { mut r = "UTF-8" }
    if cs == CS_UTF16LE { mut r = "UTF-16LE" }
    if cs == CS_UTF16BE { mut r = "UTF-16BE" }
    if cs == CS_GB18030 { mut r = "gb18030" }
    if cs == CS_GBK { mut r = "GBK" }
    if cs == CS_BIG5 { mut r = "Big5" }
    if cs == CS_EUCJP { mut r = "EUC-JP" }
    if cs == CS_ISO2022JP { mut r = "ISO-2022-JP" }
    if cs == CS_SHIFTJIS { mut r = "Shift_JIS" }
    if cs == CS_EUCKR { mut r = "EUC-KR" }
    if cs == CS_IBM866 { mut r = "IBM866" }
    if cs == CS_ISO8859_2 { mut r = "ISO-8859-2" }
    if cs == CS_ISO8859_3 { mut r = "ISO-8859-3" }
    if cs == CS_ISO8859_4 { mut r = "ISO-8859-4" }
    if cs == CS_ISO8859_5 { mut r = "ISO-8859-5" }
    if cs == CS_ISO8859_6 { mut r = "ISO-8859-6" }
    if cs == CS_ISO8859_7 { mut r = "ISO-8859-7" }
    if cs == CS_ISO8859_8 { mut r = "ISO-8859-8" }
    if cs == CS_ISO8859_8I { mut r = "ISO-8859-8-I" }
    if cs == CS_ISO8859_10 { mut r = "ISO-8859-10" }
    if cs == CS_ISO8859_13 { mut r = "ISO-8859-13" }
    if cs == CS_ISO8859_14 { mut r = "ISO-8859-14" }
    if cs == CS_ISO8859_15 { mut r = "ISO-8859-15" }
    if cs == CS_ISO8859_16 { mut r = "ISO-8859-16" }
    if cs == CS_KOI8R { mut r = "KOI8-R" }
    if cs == CS_KOI8U { mut r = "KOI8-U" }
    if cs == CS_MACINTOSH { mut r = "macintosh" }
    if cs == CS_WINDOWS874 { mut r = "windows-874" }
    if cs == CS_WINDOWS1250 { mut r = "windows-1250" }
    if cs == CS_WINDOWS1251 { mut r = "windows-1251" }
    if cs == CS_WINDOWS1252 { mut r = "windows-1252" }
    if cs == CS_WINDOWS1253 { mut r = "windows-1253" }
    if cs == CS_WINDOWS1254 { mut r = "windows-1254" }
    if cs == CS_WINDOWS1255 { mut r = "windows-1255" }
    if cs == CS_WINDOWS1256 { mut r = "windows-1256" }
    if cs == CS_WINDOWS1257 { mut r = "windows-1257" }
    if cs == CS_WINDOWS1258 { mut r = "windows-1258" }
    if cs == CS_MAC_CYRILLIC { mut r = "x-mac-cyrillic" }
}

// The value of the character c of base64.
fn charset_b64(c: i64) (r: i64) {
    mut r = 0
    if c >= 'A' && c <= 'Z' {
        mut r = c - 'A'
    } else if c >= 'a' && c <= 'z' {
        mut r = c - 'a' + 26
    } else if c >= '0' && c <= '9' {
        mut r = c - '0' + 52
    } else if c == '+' {
        mut r = 62
    } else if c == '/' {
        mut r = 63
    }
}

// The code point at the pointer p of the index t, 0 for none.
fn charset_index(t: string, p: i64) (r: i64) {
    mut r = 0
    if p < 0 || 3 * p + 2 >= str_len(t) { return }
    mut r = (charset_b64(str_at(t, 3 * p)) << 12) | (charset_b64(str_at(t, 3 * p + 1)) << 6) | charset_b64(str_at(t, 3 * p + 2))
}

// The code point cp as UTF-8 at the end of b.
fn charset_put(b: *Buf, cp: i64) (r: i64) {
    if cp < 0x80 {
        mut r = buf_byte(b, cp)
    } else if cp < 0x800 {
        mut r = buf_byte(b, 0xc0 | (cp >> 6))
        mut r = buf_byte(b, 0x80 | (cp & 63))
    } else if cp < 0x10000 {
        mut r = buf_byte(b, 0xe0 | (cp >> 12))
        mut r = buf_byte(b, 0x80 | ((cp >> 6) & 63))
        mut r = buf_byte(b, 0x80 | (cp & 63))
    } else {
        mut r = buf_byte(b, 0xf0 | (cp >> 18))
        mut r = buf_byte(b, 0x80 | ((cp >> 12) & 63))
        mut r = buf_byte(b, 0x80 | ((cp >> 6) & 63))
        mut r = buf_byte(b, 0x80 | (cp & 63))
    }
}

// U+FFFD at the end of b.
fn charset_bad(b: *Buf) (r: i64) {
    mut r = charset_put(b, 0xfffd)
}

// The code point of the pointer p of the ranges of gb18030, or 0.
fn charset_gb_ranges(p: i64) (r: i64) {
    mut r = 0
    if (p > 39419 && p < 189000) || p > 1237575 || p < 0 { return }
    if p >= 189000 {
        mut r = 0x10000 + p - 189000
        return
    }
    // the last range that starts at p or before
    let n: i64 = str_len(CS_T_GB18030RANGES) / 6
    let lo: i64 = 0
    let hi: i64 = n - 1
    while lo < hi {
        let mid: i64 = (lo + hi + 1) / 2
        if charset_index(CS_T_GB18030RANGES, 2 * mid) <= p {
            mut lo = mid
        } else {
            mut hi = mid - 1
        }
    }
    mut r = charset_index(CS_T_GB18030RANGES, 2 * lo + 1) + p - charset_index(CS_T_GB18030RANGES, 2 * lo)
}

// The bytes s in the encoding cs as UTF-8 at the end of b: how many errors
// became U+FFFD, or -1 for an encoding that is not one.
fn charset_decode(cs: i64, s: [u8], b: *Buf) (r: i64) {
    mut r = 0 - 1
    let e: i64 = buf_room(b, s.len + 16)
    if cs == CS_UTF8 {
        mut r = charset_utf8(s, b)
    } else if cs == CS_UTF16LE || cs == CS_UTF16BE {
        mut r = charset_utf16(s, b, cs == CS_UTF16BE)
    } else if cs == CS_GB18030 || cs == CS_GBK {
        mut r = charset_gb18030(s, b)
    } else if cs == CS_BIG5 {
        mut r = charset_big5(s, b)
    } else if cs == CS_EUCJP {
        mut r = charset_eucjp(s, b)
    } else if cs == CS_ISO2022JP {
        mut r = charset_iso2022jp(s, b)
    } else if cs == CS_SHIFTJIS {
        mut r = charset_sjis(s, b)
    } else if cs == CS_EUCKR {
        mut r = charset_euckr(s, b)
    } else if cs >= CS_IBM866 && cs <= CS_ISO8859_8I {
        let t: string = charset_single_table(cs)
        if cs == CS_ISO8859_8I { mut t = charset_single_table(CS_ISO8859_8) }
        mut r = 0
        for i in 0..s.len {
            let c: i64 = s[i]
            if c < 0x80 {
                mut e = buf_byte(b, c)
            } else {
                let cp: i64 = charset_index(t, c - 0x80)
                if cp == 0 {
                    mut e = charset_bad(b)
                    mut r = r + 1
                } else {
                    mut e = charset_put(b, cp)
                }
            }
        }
    }
}

// UTF-8, as the standard decodes it.
fn charset_utf8(s: [u8], b: *Buf) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let needed: i64 = 0
    let seen: i64 = 0
    let cp: i64 = 0
    let lower: i64 = 0x80
    let upper: i64 = 0xbf
    let i: i64 = 0
    // a byte order mark is left out
    if s.len >= 3 && s[0] == 0xef && s[1] == 0xbb && s[2] == 0xbf { mut i = 3 }
    while i < s.len {
        let c: i64 = s[i]
        if needed == 0 {
            if c < 0x80 {
                mut e = buf_byte(b, c)
            } else if c >= 0xc2 && c <= 0xdf {
                mut needed = 1
                mut cp = c & 0x1f
            } else if c >= 0xe0 && c <= 0xef {
                if c == 0xe0 { mut lower = 0xa0 }
                if c == 0xed { mut upper = 0x9f }
                mut needed = 2
                mut cp = c & 0xf
            } else if c >= 0xf0 && c <= 0xf4 {
                if c == 0xf0 { mut lower = 0x90 }
                if c == 0xf4 { mut upper = 0x8f }
                mut needed = 3
                mut cp = c & 7
            } else {
                mut e = charset_bad(b)
                mut r = r + 1
            }
            mut i = i + 1
        } else if c < lower || c > upper {
            // the byte is read again
            mut needed = 0
            mut seen = 0
            mut cp = 0
            mut lower = 0x80
            mut upper = 0xbf
            mut e = charset_bad(b)
            mut r = r + 1
        } else {
            mut lower = 0x80
            mut upper = 0xbf
            mut cp = (cp << 6) | (c & 0x3f)
            mut seen = seen + 1
            if seen == needed {
                mut e = charset_put(b, cp)
                mut needed = 0
                mut seen = 0
                mut cp = 0
            }
            mut i = i + 1
        }
    }
    if needed != 0 {
        mut e = charset_bad(b)
        mut r = r + 1
    }
}

// UTF-16, little or big end first.
fn charset_utf16(s: [u8], b: *Buf, big: bool) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let i: i64 = 0
    let lead: i64 = 0 - 1
    if s.len >= 2 && ((!big && s[0] == 0xff && s[1] == 0xfe) || (big && s[0] == 0xfe && s[1] == 0xff)) { mut i = 2 }
    while i + 1 < s.len {
        let u: i64 = s[i] | (s[i + 1] << 8)
        if big { mut u = (s[i] << 8) | s[i + 1] }
        if lead >= 0 {
            if u >= 0xdc00 && u <= 0xdfff {
                mut e = charset_put(b, 0x10000 + ((lead - 0xd800) << 10) + (u - 0xdc00))
                mut lead = 0 - 1
                mut i = i + 2
            } else {
                // the unit is read again
                mut lead = 0 - 1
                mut e = charset_bad(b)
                mut r = r + 1
            }
        } else if u >= 0xd800 && u <= 0xdbff {
            mut lead = u
            mut i = i + 2
        } else if u >= 0xdc00 && u <= 0xdfff {
            mut e = charset_bad(b)
            mut r = r + 1
            mut i = i + 2
        } else {
            mut e = charset_put(b, u)
            mut i = i + 2
        }
    }
    if lead >= 0 || i < s.len {
        mut e = charset_bad(b)
        mut r = r + 1
    }
}

// gb18030 (and GBK).
fn charset_gb18030(s: [u8], b: *Buf) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let i: i64 = 0
    while i < s.len {
        let c: i64 = s[i]
        if c < 0x80 {
            mut e = buf_byte(b, c)
            mut i = i + 1
        } else if c == 0x80 {
            mut e = charset_put(b, 0x20ac)
            mut i = i + 1
        } else if c == 0xff {
            mut e = charset_bad(b)
            mut r = r + 1
            mut i = i + 1
        } else if i + 1 >= s.len {
            // a lead at the end
            mut e = charset_bad(b)
            mut r = r + 1
            mut i = i + 1
        } else {
            let c2: i64 = s[i + 1]
            if c2 >= 0x30 && c2 <= 0x39 {
                // four bytes
                if i + 2 >= s.len {
                    mut e = charset_bad(b)
                    mut r = r + 1
                    mut i = s.len
                } else if s[i + 2] < 0x81 || s[i + 2] > 0xfe {
                    // second, third read again
                    mut e = charset_bad(b)
                    mut r = r + 1
                    mut i = i + 1
                } else if i + 3 >= s.len {
                    mut e = charset_bad(b)
                    mut r = r + 1
                    mut i = s.len
                } else if s[i + 3] < 0x30 || s[i + 3] > 0x39 {
                    mut e = charset_bad(b)
                    mut r = r + 1
                    mut i = i + 1
                } else {
                    let p: i64 = (((c - 0x81) * 10 + c2 - 0x30) * 126 + s[i + 2] - 0x81) * 10 + s[i + 3] - 0x30
                    let cp: i64 = charset_gb_ranges(p)
                    if cp == 0 {
                        // four bytes that are no character: all four go
                        mut e = charset_bad(b)
                        mut r = r + 1
                        mut i = i + 4
                    } else {
                        mut e = charset_put(b, cp)
                        mut i = i + 4
                    }
                }
            } else {
                let cp: i64 = 0
                if (c2 >= 0x40 && c2 <= 0x7e) || (c2 >= 0x80 && c2 <= 0xfe) {
                    let off: i64 = 0x41
                    if c2 < 0x7f { mut off = 0x40 }
                    mut cp = charset_index(CS_T_GB18030, (c - 0x81) * 190 + c2 - off)
                }
                if cp != 0 {
                    mut e = charset_put(b, cp)
                    mut i = i + 2
                } else {
                    mut e = charset_bad(b)
                    mut r = r + 1
                    // an ASCII byte after the lead is read again
                    if c2 < 0x80 { mut i = i + 1 } else { mut i = i + 2 }
                }
            }
        }
    }
}

// Big5.
fn charset_big5(s: [u8], b: *Buf) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let i: i64 = 0
    while i < s.len {
        let c: i64 = s[i]
        if c < 0x80 {
            mut e = buf_byte(b, c)
            mut i = i + 1
        } else if c < 0x81 || c > 0xfe || i + 1 >= s.len {
            mut e = charset_bad(b)
            mut r = r + 1
            mut i = i + 1
        } else {
            let c2: i64 = s[i + 1]
            let p: i64 = 0 - 1
            if (c2 >= 0x40 && c2 <= 0x7e) || (c2 >= 0xa1 && c2 <= 0xfe) {
                let off: i64 = 0x62
                if c2 < 0x7f { mut off = 0x40 }
                mut p = (c - 0x81) * 157 + c2 - off
            }
            // four pointers stand for two code points
            if p == 1133 || p == 1135 || p == 1164 || p == 1166 {
                if p < 1164 { mut e = charset_put(b, 0xca) } else { mut e = charset_put(b, 0xea) }
                if p == 1133 || p == 1164 { mut e = charset_put(b, 0x304) } else { mut e = charset_put(b, 0x30c) }
                mut i = i + 2
            } else {
                let cp: i64 = charset_index(CS_T_BIG5, p)
                if cp != 0 {
                    mut e = charset_put(b, cp)
                    mut i = i + 2
                } else {
                    mut e = charset_bad(b)
                    mut r = r + 1
                    if c2 < 0x80 { mut i = i + 1 } else { mut i = i + 2 }
                }
            }
        }
    }
}

// EUC-KR.
fn charset_euckr(s: [u8], b: *Buf) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let i: i64 = 0
    while i < s.len {
        let c: i64 = s[i]
        if c < 0x80 {
            mut e = buf_byte(b, c)
            mut i = i + 1
        } else if c < 0x81 || c > 0xfe || i + 1 >= s.len {
            mut e = charset_bad(b)
            mut r = r + 1
            mut i = i + 1
        } else {
            let c2: i64 = s[i + 1]
            let cp: i64 = 0
            if c2 >= 0x41 && c2 <= 0xfe { mut cp = charset_index(CS_T_EUCKR, (c - 0x81) * 190 + c2 - 0x41) }
            if cp != 0 {
                mut e = charset_put(b, cp)
                mut i = i + 2
            } else {
                mut e = charset_bad(b)
                mut r = r + 1
                if c2 < 0x80 { mut i = i + 1 } else { mut i = i + 2 }
            }
        }
    }
}

// EUC-JP.
fn charset_eucjp(s: [u8], b: *Buf) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let i: i64 = 0
    while i < s.len {
        let c: i64 = s[i]
        if c < 0x80 {
            mut e = buf_byte(b, c)
            mut i = i + 1
        } else if c == 0x8e && i + 1 < s.len && s[i + 1] >= 0xa1 && s[i + 1] <= 0xdf {
            mut e = charset_put(b, 0xff61 - 0xa1 + s[i + 1])
            mut i = i + 2
        } else if c == 0x8f && i + 1 < s.len && s[i + 1] >= 0xa1 && s[i + 1] <= 0xfe {
            // JIS X 0212: two more bytes
            if i + 2 >= s.len {
                mut e = charset_bad(b)
                mut r = r + 1
                mut i = s.len
            } else {
                let c3: i64 = s[i + 2]
                let cp: i64 = 0
                if c3 >= 0xa1 && c3 <= 0xfe { mut cp = charset_index(CS_T_JIS0212, (s[i + 1] - 0xa1) * 94 + c3 - 0xa1) }
                if cp != 0 {
                    mut e = charset_put(b, cp)
                    mut i = i + 3
                } else {
                    mut e = charset_bad(b)
                    mut r = r + 1
                    if c3 < 0x80 { mut i = i + 2 } else { mut i = i + 3 }
                }
            }
        } else if (c == 0x8e || c == 0x8f || (c >= 0xa1 && c <= 0xfe)) && i + 1 < s.len {
            let c2: i64 = s[i + 1]
            let cp: i64 = 0
            if c >= 0xa1 && c2 >= 0xa1 && c2 <= 0xfe { mut cp = charset_index(CS_T_JIS0208, (c - 0xa1) * 94 + c2 - 0xa1) }
            if cp != 0 {
                mut e = charset_put(b, cp)
                mut i = i + 2
            } else {
                mut e = charset_bad(b)
                mut r = r + 1
                if c2 < 0x80 { mut i = i + 1 } else { mut i = i + 2 }
            }
        } else {
            mut e = charset_bad(b)
            mut r = r + 1
            mut i = i + 1
        }
    }
}

// Shift_JIS.
fn charset_sjis(s: [u8], b: *Buf) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let i: i64 = 0
    while i < s.len {
        let c: i64 = s[i]
        if c <= 0x80 {
            mut e = charset_put(b, c)
            mut i = i + 1
        } else if c >= 0xa1 && c <= 0xdf {
            mut e = charset_put(b, 0xff61 - 0xa1 + c)
            mut i = i + 1
        } else if ((c >= 0x81 && c <= 0x9f) || (c >= 0xe0 && c <= 0xfc)) && i + 1 < s.len {
            let c2: i64 = s[i + 1]
            let p: i64 = 0 - 1
            if (c2 >= 0x40 && c2 <= 0x7e) || (c2 >= 0x80 && c2 <= 0xfc) {
                let lo: i64 = 0xc1
                if c < 0xa0 { mut lo = 0x81 }
                let off: i64 = 0x41
                if c2 < 0x7f { mut off = 0x40 }
                mut p = (c - lo) * 188 + c2 - off
            }
            let cp: i64 = 0
            if p >= 8836 && p <= 10715 {
                mut cp = 0xe000 - 8836 + p
            } else if p >= 0 {
                mut cp = charset_index(CS_T_JIS0208, p)
            }
            if cp != 0 {
                mut e = charset_put(b, cp)
                mut i = i + 2
            } else {
                mut e = charset_bad(b)
                mut r = r + 1
                if c2 < 0x80 { mut i = i + 1 } else { mut i = i + 2 }
            }
        } else {
            mut e = charset_bad(b)
            mut r = r + 1
            mut i = i + 1
        }
    }
}

// The states of ISO-2022-JP.
const CS_J_ASCII = 0
const CS_J_ROMAN = 1
const CS_J_KATAKANA = 2
const CS_J_LEAD = 3
const CS_J_TRAIL = 4
const CS_J_ESC_START = 5
const CS_J_ESC = 6

// ISO-2022-JP, the state machine of the standard.
fn charset_iso2022jp(s: [u8], b: *Buf) (r: i64) {
    mut r = 0
    let e: i64 = 0
    let state: i64 = CS_J_ASCII
    let outstate: i64 = CS_J_ASCII
    let lead: i64 = 0
    let output: bool = false
    let i: i64 = 0
    let go: bool = true
    while go {
        let end: bool = i >= s.len
        let c: i64 = 0 - 1
        if !end { mut c = s[i] }
        let next: i64 = i + 1
        if state == CS_J_ASCII || state == CS_J_ROMAN || state == CS_J_KATAKANA || state == CS_J_LEAD {
            if c == 0x1b {
                mut state = CS_J_ESC_START
            } else if end {
                mut go = false
            } else if state == CS_J_ASCII && c <= 0x7f && c != 0x0e && c != 0x0f {
                mut output = false
                mut e = buf_byte(b, c)
            } else if state == CS_J_ROMAN && c == 0x5c {
                mut output = false
                mut e = charset_put(b, 0xa5)
            } else if state == CS_J_ROMAN && c == 0x7e {
                mut output = false
                mut e = charset_put(b, 0x203e)
            } else if state == CS_J_ROMAN && c <= 0x7f && c != 0x0e && c != 0x0f {
                mut output = false
                mut e = buf_byte(b, c)
            } else if state == CS_J_KATAKANA && c >= 0x21 && c <= 0x5f {
                mut output = false
                mut e = charset_put(b, 0xff61 - 0x21 + c)
            } else if state == CS_J_LEAD && c >= 0x21 && c <= 0x7e {
                mut output = false
                mut lead = c
                mut state = CS_J_TRAIL
            } else {
                mut output = false
                mut e = charset_bad(b)
                mut r = r + 1
            }
        } else if state == CS_J_TRAIL {
            if c == 0x1b {
                mut state = CS_J_ESC_START
                mut e = charset_bad(b)
                mut r = r + 1
            } else if end {
                mut state = CS_J_LEAD
                mut e = charset_bad(b)
                mut r = r + 1
                mut next = i
            } else {
                mut state = CS_J_LEAD
                let cp: i64 = 0
                if c >= 0x21 && c <= 0x7e { mut cp = charset_index(CS_T_JIS0208, (lead - 0x21) * 94 + c - 0x21) }
                if cp != 0 {
                    mut e = charset_put(b, cp)
                } else {
                    mut e = charset_bad(b)
                    mut r = r + 1
                }
            }
        } else if state == CS_J_ESC_START {
            if c == 0x24 || c == 0x28 {
                mut lead = c
                mut state = CS_J_ESC
            } else {
                // the byte is read again
                mut next = i
                mut output = false
                mut state = outstate
                mut e = charset_bad(b)
                mut r = r + 1
            }
        } else {
            let l: i64 = lead
            mut lead = 0
            let to: i64 = 0 - 1
            if l == 0x28 && c == 0x42 { mut to = CS_J_ASCII }
            if l == 0x28 && c == 0x4a { mut to = CS_J_ROMAN }
            if l == 0x28 && c == 0x49 { mut to = CS_J_KATAKANA }
            if l == 0x24 && (c == 0x40 || c == 0x42) { mut to = CS_J_LEAD }
            if to >= 0 {
                mut state = to
                mut outstate = to
                // two escapes in a row with no text between is an error
                if output {
                    mut e = charset_bad(b)
                    mut r = r + 1
                }
                mut output = true
            } else {
                // the lead and the byte are read again
                mut next = i - 1
                mut output = false
                mut state = outstate
                mut e = charset_bad(b)
                mut r = r + 1
            }
        }
        mut i = next
        if i > s.len { mut go = false }
    }
}
