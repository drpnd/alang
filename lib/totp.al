// lib/totp.al: one-time passwords, the codes of six or eight digits that
// an authenticator app shows for an account: HOTP (RFC 4226), a code for
// each value of a counter, and TOTP (RFC 6238), a code for each step of
// 30 seconds of the time; with HMAC-SHA1 (what the apps use unless told
// otherwise), HMAC-SHA256 or HMAC-SHA512.  The secrets are written in
// base32 (lib/base32.al), and the otpauth:// URIs that the apps take from
// a QR code (the Key Uri Format of Google Authenticator) are read and
// written.
//
// A server makes a secret for an account once and gives it to the app,
// then checks the codes that the person types:
//
//   let Some(o) = Otp::create("Example", "alice@example.com") else { ... }
//   println(o.uri())          // otpauth://totp/Example:alice%40example.com?secret=...
//   ... keep o.key and o.counter with the account ...
//
//   let o = Otp::totp(key)                    // the key of the account
//   mut o.counter = counter                   // as kept
//   let step = o.verify("123456", time_now_s(), 1)
//   if step >= 0 { ... right; keep o.counter, which is now step + 1 ... }
//
// and the app shows the code of now:
//
//   match Otp::parse(uri) {
//       Ok(o) => println(o.text(time_now_s())),       // "012345"
//       Err(e) => os_eprintln(e),
//   }
//
// An Otp is a secret and how its codes are made: the hash (alg:
// TOTP_SHA1, TOTP_SHA256, TOTP_SHA512), the digits (6 to 10), for TOTP the
// seconds of a step (period, 30) and the time of step 0 (t0, 0), and
// whether it is HOTP; issuer and account name it for a person (set them
// with o.name(issuer, account)).  It keeps copies of its key and its
// names, which o.free() wipes and gives back.
//
// counter is the first counter (HOTP) or step of the time (TOTP) whose
// code verify still takes.  o.verify(text, t, window) takes a code of
// that or a later one, at most window ahead (HOTP; RFC 4226, 7.4), or one
// of the steps from window before the step of t to window after it
// (TOTP; RFC 6238, 5.2 asks for at most one step of delay), and moves
// counter past it, so that no code is taken twice: keep counter with the
// account.  It gives the counter or step of the code, or -1.  Every code
// of the window is made and compared, so the time does not tell which
// one was right, or how near.
//
// The functions under the methods, for a program that keeps the
// parameters itself (every key is marked secret, and the compiler checks
// that the time does not depend on it: SYNTAX.md, "Secrets and time"):
//
//   hotp(key, counter, digits, alg)                the code, or -1 for digits or alg
//                                                  that are not right
//   totp_step(t, t0, period)                       the step of the time t, or -1
//   hotp_find(key, code, from, to, digits, alg)    the counter from from to to
//                                                  whose code is code, or -1
//   totp_code(text, digits)                        the number of a code as the
//                                                  person typed it, or -1
//   totp_text(code, digits)                        a code as text, with its zeros
//
// The times are seconds since 1970 (time_now_s() of lib/time.al); the
// steps go on past 2038 (RFC 6238, 4.2).  RFC 4226 asks for a key of at
// least 16 bytes and recommends 20, what Otp::create makes; apps take any
// length.  The code that the person types is no secret, nor is whether it
// was right.
//
// Import it as import "lib/totp.al" (it imports lib/sha1.al,
// lib/sha256.al, lib/sha512.al, lib/base32.al, lib/buf.al, lib/str.al and
// lib/sys.al).

import "lib/sha1.al"
import "lib/sha256.al"
import "lib/sha512.al"
import "lib/base32.al"
import "lib/buf.al"
import "lib/str.al"
import "lib/sys.al"

const TOTP_SHA1 = 1             // the hashes of the HMAC
const TOTP_SHA256 = 2
const TOTP_SHA512 = 3

const TOTP_DIGITS = 6           // what an otpauth:// URI means without digits=
const TOTP_PERIOD = 30          //   and without period=
const TOTP_KEY_BYTES = 20       // the key that Otp::create makes (RFC 4226, R6)
const TOTP_MAX_WINDOW = 1000    // verify tries at most this many codes on each side

// === Codes ===

// The bytes of the HMAC of alg, or 0 for an alg that is not one.
fn totp_mac_len(alg: i64) (n: i64) {
    mut n = 0
    if alg == TOTP_SHA1 {
        mut n = 20
    } else if alg == TOTP_SHA256 {
        mut n = 32
    } else if alg == TOTP_SHA512 {
        mut n = 64
    }
}

// 10 to the digits.
fn totp_ten(digits: i64) (m: i64) {
    mut m = 1
    for i in 0..digits {
        mut m = m * 10
    }
}

// x modulo m for 0 <= x < 2^31 and m > 0, with no division and no branch
// on x: m, 2 m, 4 m ... taken away where they fit, from the largest down.
fn totp_mod(x: i64, m: i64) (r: i64) {
    let k: i64 = 0
    while (m << (k + 1)) <= 2147483647 {
        mut k = k + 1
    }
    mut r = x
    while k >= 0 {
        let t: i64 = m << k
        let d: i64 = r - t
        mut r = r - (t & ((d >> 63) ^ -1))
        mut k = k - 1
    }
}

// The code of key for the counter c (RFC 4226, 5.3), a secret: the HMAC
// of the 8 bytes of c, 4 of its bytes from the place that its last byte
// says (taken from every place, so that no load depends on it), modulo 10
// to the digits.
fn hotp_value(key: [u8], c: i64, digits: i64, alg: i64) (r: i64) secret key {
    let n = totp_mac_len(alg)
    let msg: [u8] = view([u8], __alloca(8), 8)
    let mac: [u8] = view([u8], __alloca(64), 64)
    for i in 0..8 {
        mut msg[i] = (c >> (56 - 8 * i)) & 255
    }
    let e: i64 = 0
    if alg == TOTP_SHA1 {
        mut e = hmac_sha1(key, msg, mac)
    } else if alg == TOTP_SHA256 {
        mut e = hmac_sha256(key, msg, mac)
    } else {
        mut e = hmac_sha512(key, msg, mac)
    }
    let off: i64 = mac[n - 1] & 15
    let bin: i64 = 0
    for j in 0..16 {
        // -1 where j is the place, else 0
        let here: i64 = ((j ^ off) - 1) >> 63
        let w: i64 = (mac[j] << 24) | (mac[j + 1] << 16) | (mac[j + 2] << 8) | mac[j + 3]
        mut bin = bin | (w & here)
    }
    for i in 0..64 {
        mut mac[i] = 0
    }
    mut r = totp_mod(bin & 2147483647, totp_ten(digits))
}

// true for the digits and the hash that the codes can have.
fn totp_ok(digits: i64, alg: i64) (ok: bool) {
    mut ok = digits >= 6 && digits <= 10 && totp_mac_len(alg) > 0
}

// The code of key for the counter c with digits digits and the hash alg
// (TOTP_SHA1, TOTP_SHA256, TOTP_SHA512), to be shown: 0 to 10^digits - 1,
// or -1 when digits is not 6 to 10, alg not one of these, or c below 0.
fn hotp(key: [u8], c: i64, digits: i64, alg: i64) (code: i64) secret key {
    mut code = -1
    if totp_ok(digits, alg) && c >= 0 {
        let v = hotp_value(key, c, digits, alg)
        // the code is shown: no secret from here on
        mut code = public(v)
    }
}

// The step of the time t (seconds since 1970): (t - t0) / period, or -1
// for a time before t0 or a period that is not above 0.
fn totp_step(t: i64, t0: i64, period: i64) (step: i64) {
    mut step = -1
    if period > 0 && t >= t0 {
        mut step = (t - t0) / period
    }
}

// The counter c from from to to whose code is code, the first if there
// are more, or -1 when none is (or digits or alg is not right).  Every
// code of the range is made and compared with code, so the time tells
// neither which one it was nor whether one was.
fn hotp_find(key: [u8], code: i64, from: i64, to: i64, digits: i64, alg: i64) (c: i64) secret key {
    mut c = -1
    if totp_ok(digits, alg) && code >= 0 && from >= 0 {
        let found: i64 = -1
        let i = from
        while i <= to {
            let v: i64 = hotp_value(key, i, digits, alg)
            // -1 when v is code and none was found before
            let hit: i64 = (((v ^ code) - 1) >> 63) & (found >> 63)
            mut found = (found & (hit ^ -1)) | (i & hit)
            mut i = i + 1
        }
        // whether the code was right is the answer
        mut c = public(found)
    }
}

// The number of the code that a person typed: exactly digits digits
// (spaces between them are passed over, as in 123 456), or -1.
fn totp_code(text: [u8], digits: i64) (code: i64) {
    mut code = 0
    let n = 0
    let other = false
    for i in 0..text.len {
        let ch: i64 = text[i]
        if ch >= '0' && ch <= '9' {
            if n < 18 {
                mut code = code * 10 + ch - '0'
            }
            mut n = n + 1
        } else if ch != ' ' {
            mut other = true
        }
    }
    if other || n != digits {
        mut code = -1
    }
}

// The code as text of digits digits, with zeros in front (a new string;
// str_free gives it back).
fn totp_text(code: i64, digits: i64) (s: string) {
    let b: [u8] = make([u8], digits)
    let v = code
    let i = digits - 1
    while i >= 0 {
        mut b[i] = '0' + v % 10
        mut v = v / 10
        mut i = i - 1
    }
    mut s = str_from(b)
    free(b)
}

// === Accounts ===

// A secret and how its codes are made: the comment at the top says what
// each field means.  Make one with Otp::totp, Otp::hotp, Otp::create or
// Otp::parse.
struct Otp {
    key: [u8],          // the secret that the server and the app share, its bytes
    alg: i64,           // TOTP_SHA1, TOTP_SHA256, TOTP_SHA512
    digits: i64,        // 6 to 10
    period: i64,        // TOTP: the seconds of a step
    t0: i64,            // TOTP: the time of step 0, seconds since 1970
    counter: i64,       // the first counter (HOTP) or step (TOTP) whose code is taken
    hotp: bool,         // true: HOTP, a counter; false: TOTP, the time
    issuer: string,     // who the account is with, or 0 for none (o.name sets it)
    account: string     // whose it is, or 0 for none
}

// A copy of the bytes of s in memory of its own.
fn totp_copy(s: [u8]) (r: [u8]) secret s {
    mut r = view([u8], __malloc(s.len + 1), s.len)
    for i in 0..s.len {
        mut r[i] = s[i]
    }
}

// The text of an otpauth:// URI that is not right, for Err.
fn totp_bad(what: string) (r: Result<*Otp, string>) {
    mut r = Err(what)
}

impl Otp {
    // TOTP with a copy of key: SHA-1, 6 digits, steps of 30 seconds from
    // 1970, what every app does without being told otherwise.
    fn totp(key: [u8]) (o: *Otp) {
        mut o = make(Otp)
        mut o.key = totp_copy(key)
        mut o.alg = TOTP_SHA1
        mut o.digits = TOTP_DIGITS
        mut o.period = TOTP_PERIOD
        mut o.t0 = 0
        mut o.counter = 0
        mut o.hotp = false
        mut o.issuer = 0
        mut o.account = 0
    }

    // HOTP with a copy of key, whose next code is that of counter: SHA-1,
    // 6 digits.
    fn hotp(key: [u8], counter: i64) (o: *Otp) {
        mut o = Otp::totp(key)
        mut o.hotp = true
        mut o.counter = counter
    }

    // TOTP with a new random key of 20 bytes (RFC 4226 recommends 160
    // bits), for the account of issuer and account ("" for none); None
    // when the system gave no random bytes.
    fn create(issuer: string, account: string) (r: Option<*Otp>) {
        let key: [u8] = view([u8], __malloc(TOTP_KEY_BYTES), TOTP_KEY_BYTES)
        mut r = None
        if sys_random(key) {
            let o = Otp::totp(key)
            o.name(issuer, account)
            mut r = Some(o)
        }
        let w = sha1_wipe(key.ptr, TOTP_KEY_BYTES)
        __release(key.ptr, TOTP_KEY_BYTES)
    }

    // Names the account for a person: who it is with and whose it is
    // ("" for none); copies of both.
    fn name(self: *Otp, issuer: string, account: string) {
        str_free(self.issuer)
        str_free(self.account)
        mut self.issuer = 0
        mut self.account = 0
        if __str_len(issuer) > 0 { mut self.issuer = str_from(str_bytes(issuer)) }
        if __str_len(account) > 0 { mut self.account = str_from(str_bytes(account)) }
    }

    // The counter or step whose code is shown now: for TOTP the step of
    // the time t, for HOTP counter (t is not used).
    fn at(self: *Otp, t: i64) (c: i64) {
        mut c = self.counter
        if !self.hotp {
            mut c = totp_step(t, self.t0, self.period)
        }
    }

    // The code at the time t (TOTP) or of counter (HOTP), or -1 when its
    // parameters are not right.
    fn code(self: *Otp, t: i64) (code: i64) {
        mut code = hotp(self.key, self.at(t), self.digits, self.alg)
    }

    // The same as text, with its zeros ("" when the parameters are not
    // right); a new string.
    fn text(self: *Otp, t: i64) (s: string) {
        let code = self.code(t)
        if code < 0 {
            mut s = str_from(str_bytes(""))
        } else {
            mut s = totp_text(code, self.digits)
        }
    }

    // TOTP: the seconds from t until the code changes (1 to period).
    fn left(self: *Otp, t: i64) (s: i64) {
        mut s = 0
        if self.period > 0 && t >= self.t0 {
            mut s = self.period - (t - self.t0) % self.period
        }
    }

    // Takes the code that a person typed (text: its digits, spaces
    // between them passed over) at the time t: the counter or step of the
    // code, and counter is then the one after it; or -1, and counter stays.
    // window: HOTP, how many counters after counter the code may be at;
    // TOTP, how many steps before and after the step of t (1 for the
    // delay of a network); at most TOTP_MAX_WINDOW.
    fn verify(self: *Otp, text: string, t: i64, window: i64) (c: i64) {
        mut c = -1
        let code = totp_code(str_bytes(text), self.digits)
        let w = window
        if w < 0 { mut w = 0 }
        if w > TOTP_MAX_WINDOW { mut w = TOTP_MAX_WINDOW }
        let from = self.counter
        let to = self.counter + w
        if !self.hotp {
            let s = totp_step(t, self.t0, self.period)
            mut to = s + w
            if s - w > from { mut from = s - w }
            if s < 0 { mut to = -1 }
        }
        if code >= 0 && from <= to {
            mut c = hotp_find(self.key, code, from, to, self.digits, self.alg)
            if c >= 0 {
                mut self.counter = c + 1
            }
        }
    }

    // The key in base32, without =, as a person types it into an app (a
    // new string).  The secret is shown here.
    fn secret_text(self: *Otp) (s: string) {
        let b = make(Buf)
        let k = buf_init(b, 64)
        mut k = b32_put(b, public(self.key), false)
        mut s = str_from(buf_view(b))
        mut k = buf_free(b)
        free(b)
    }

    // The otpauth:// URI of the account, for an app to read from a QR
    // code (a new string): its label issuer:account and the parameters
    // secret (base32, without =), issuer, and those that are not what the
    // apps take without them (algorithm, digits, period; counter for
    // HOTP).  The secret is shown here.
    fn uri(self: *Otp) (s: string) {
        let b = make(Buf)
        let k = buf_init(b, 128)
        if self.hotp {
            mut k = buf_str(b, "otpauth://hotp/")
        } else {
            mut k = buf_str(b, "otpauth://totp/")
        }
        if __str_len(self.issuer) > 0 {
            totp_uri_put(b, self.issuer)
            mut k = buf_byte(b, ':')
        }
        totp_uri_put(b, self.account)
        mut k = buf_str(b, "?secret=")
        mut k = b32_put(b, public(self.key), false)
        if __str_len(self.issuer) > 0 {
            mut k = buf_str(b, "&issuer=")
            totp_uri_put(b, self.issuer)
        }
        if self.alg == TOTP_SHA256 {
            mut k = buf_str(b, "&algorithm=SHA256")
        } else if self.alg == TOTP_SHA512 {
            mut k = buf_str(b, "&algorithm=SHA512")
        }
        if self.digits != TOTP_DIGITS {
            mut k = buf_str(b, "&digits=")
            mut k = buf_num(b, self.digits)
        }
        if self.hotp {
            mut k = buf_str(b, "&counter=")
            mut k = buf_num(b, self.counter)
        } else if self.period != TOTP_PERIOD {
            mut k = buf_str(b, "&period=")
            mut k = buf_num(b, self.period)
        }
        mut s = str_from(buf_view(b))
        mut k = buf_free(b)
        free(b)
    }

    // An Otp from an otpauth:// URI (otpauth://totp/LABEL?PARAMETERS, or
    // hotp): the label is issuer:account or account (the : may be %3A, and
    // spaces after it are passed over); secret= is required, base32;
    // issuer= is taken before the one of the label; algorithm= SHA1,
    // SHA256 or SHA512; digits= 6 to 10; period= above 0 (TOTP); counter=
    // (required for HOTP).  Other parameters are passed over.  Err says
    // what was not right.
    fn parse(uri: string) (r: Result<*Otp, string>) {
        let u = str_bytes(uri)
        let at = 10
        if !totp_starts(u, 0, "otpauth://") {
            return totp_bad("not an otpauth:// URI")
        }
        let hotp = false
        if totp_starts(u, at, "hotp/") {
            mut hotp = true
        } else if !totp_starts(u, at, "totp/") {
            return totp_bad("neither totp nor hotp")
        }
        mut at = at + 5
        let q = at
        while q < u.len && u[q] != '?' {
            mut q = q + 1
        }
        let label = u[at..q]
        let secret: [u8] = u[0..0]
        let has_secret = false
        let issuer: [u8] = u[0..0]
        let has_issuer = false
        let alg = TOTP_SHA1
        let digits = TOTP_DIGITS
        let period = TOTP_PERIOD
        let counter = -1
        let p = q + 1
        while p < u.len {
            let e = p
            while e < u.len && u[e] != '&' {
                mut e = e + 1
            }
            let eq = p
            while eq < e && u[eq] != '=' {
                mut eq = eq + 1
            }
            let name = u[p..eq]
            let value = u[p..p]
            if eq < e { mut value = u[eq + 1..e] }
            if totp_same(name, "secret") {
                mut secret = value
                mut has_secret = true
            } else if totp_same(name, "issuer") {
                mut issuer = value
                mut has_issuer = true
            } else if totp_same(name, "algorithm") {
                if totp_same(value, "SHA1") {
                    mut alg = TOTP_SHA1
                } else if totp_same(value, "SHA256") {
                    mut alg = TOTP_SHA256
                } else if totp_same(value, "SHA512") {
                    mut alg = TOTP_SHA512
                } else {
                    return totp_bad("algorithm is not SHA1, SHA256 or SHA512")
                }
            } else if totp_same(name, "digits") {
                mut digits = totp_number(value)
                if digits < 6 || digits > 10 {
                    return totp_bad("digits is not 6 to 10")
                }
            } else if totp_same(name, "period") {
                mut period = totp_number(value)
                if period <= 0 {
                    return totp_bad("period is not a number above 0")
                }
            } else if totp_same(name, "counter") {
                mut counter = totp_number(value)
                if counter < 0 {
                    return totp_bad("counter is not a number")
                }
            }
            mut p = e + 1
        }
        if !has_secret {
            return totp_bad("no secret")
        }
        if hotp && counter < 0 {
            return totp_bad("hotp without counter")
        }
        // the secret: its %, then its base32; the text of the URI is
        // public, the key from it is the secret
        let s32 = totp_unescape(secret)
        let key: [u8] = view([u8], __malloc(b32_size(s32) + 1), b32_size(s32))
        let n = b32_into(key, public(s32))
        free(s32)
        if n <= 0 {
            __release(key.ptr, key.len + 1)
            return totp_bad("the secret is not base32")
        }
        // the label: issuer:account, or account
        let colon = -1
        let skip = 0
        let i = 0
        while colon < 0 && i < label.len {
            if label[i] == ':' {
                mut colon = i
                mut skip = 1
            } else if totp_starts(label, i, "%3A") || totp_starts(label, i, "%3a") {
                mut colon = i
                mut skip = 3
            }
            mut i = i + 1
        }
        let acc_part = label
        let iss_part = label[0..0]
        if colon >= 0 {
            mut iss_part = label[0..colon]
            mut acc_part = label[colon + skip..label.len]
        }
        let o = Otp::totp(key[0..n])
        let w = sha1_wipe(key.ptr, key.len)
        __release(key.ptr, key.len + 1)
        mut o.hotp = hotp
        mut o.alg = alg
        mut o.digits = digits
        mut o.period = period
        if hotp { mut o.counter = counter }
        let a = totp_unescape(acc_part)
        // spaces before the account (issuer: account)
        let a0 = 0
        while a0 < a.len && a[a0] == ' ' {
            mut a0 = a0 + 1
        }
        let iss = totp_unescape(iss_part)
        if has_issuer {
            free(iss)
            mut iss = totp_unescape(issuer)
        }
        if iss.len > 0 { mut o.issuer = str_from(iss) }
        if a.len > a0 { mut o.account = str_from(a[a0..a.len]) }
        free(iss)
        free(a)
        mut r = Ok(o)
    }

    // Wipes the key and gives back the memory of the Otp, its key and its
    // names.  The Otp must not be used afterwards.
    fn free(self: *Otp) {
        let w = sha1_wipe(self.key.ptr, self.key.len)
        __release(self.key.ptr, self.key.len + 1)
        str_free(self.issuer)
        str_free(self.account)
        free(self)
    }
}

// === The text of URIs ===

// true when the bytes of s from at on begin with t, small and capital
// letters the same.
fn totp_starts(s: [u8], at: i64, t: string) (yes: bool) {
    let n = __str_len(t)
    mut yes = at >= 0 && at + n <= s.len
    let i = 0
    while yes && i < n {
        if totp_lower(s[at + i]) != totp_lower(__byte_load(t, i)) {
            mut yes = false
        }
        mut i = i + 1
    }
}

// true when s is t, small and capital letters the same.
fn totp_same(s: [u8], t: string) (yes: bool) {
    mut yes = s.len == __str_len(t) && totp_starts(s, 0, t)
}

fn totp_lower(c: i64) (r: i64) {
    mut r = c
    if c >= 'A' && c <= 'Z' {
        mut r = c + 32
    }
}

// A whole number of 1 to 18 digits, or -1.
fn totp_number(s: [u8]) (n: i64) {
    mut n = 0
    if s.len == 0 || s.len > 18 {
        mut n = -1
    }
    for i in 0..s.len {
        if s[i] >= '0' && s[i] <= '9' {
            if n >= 0 { mut n = n * 10 + s[i] - '0' }
        } else {
            mut n = -1
        }
    }
}

// The value of a hex digit, or -1.
fn totp_hex(c: i64) (v: i64) {
    mut v = -1
    if c >= '0' && c <= '9' {
        mut v = c - '0'
    } else if c >= 'a' && c <= 'f' {
        mut v = c - 'a' + 10
    } else if c >= 'A' && c <= 'F' {
        mut v = c - 'A' + 10
    }
}

// The byte of the %XX at i of s, or -1 when there is none there.
fn totp_escaped(s: [u8], i: i64) (c: i64) {
    mut c = -1
    if s[i] == '%' && i + 2 < s.len && totp_hex(s[i + 1]) >= 0 && totp_hex(s[i + 2]) >= 0 {
        mut c = totp_hex(s[i + 1]) * 16 + totp_hex(s[i + 2])
    }
}

// The bytes of s with its %XX made bytes (a % without two hex digits
// stays as it is), in a new slice that free gives back.  A + stays a +,
// as RFC 3986 has it.
fn totp_unescape(s: [u8]) (r: [u8]) {
    let n = 0
    let i = 0
    while i < s.len {
        if totp_escaped(s, i) >= 0 { mut i = i + 2 }
        mut n = n + 1
        mut i = i + 1
    }
    mut r = make([u8], n)
    mut n = 0
    mut i = 0
    while i < s.len {
        let c: i64 = s[i]
        let e = totp_escaped(s, i)
        if e >= 0 {
            mut c = e
            mut i = i + 2
        }
        mut r[n] = c
        mut n = n + 1
        mut i = i + 1
    }
}

// The text t into b as a URI has it: letters, digits and - . _ ~ as they
// are, every other byte as %XX (a space %20, : %3A, @ %40).
fn totp_uri_put(b: *Buf, t: string) {
    let s = str_bytes(t)
    for i in 0..s.len {
        let c: i64 = s[i]
        let k = 0
        if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '.' || c == '_' || c == '~' {
            mut k = buf_byte(b, c)
        } else {
            mut k = buf_byte(b, '%')
            mut k = buf_byte(b, __byte_load("0123456789ABCDEF", c >> 4))
            mut k = buf_byte(b, __byte_load("0123456789ABCDEF", c & 15))
        }
    }
}
