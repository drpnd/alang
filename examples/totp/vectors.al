// examples/totp/vectors.al: the tables of test values of RFC 4226
// (HOTP, appendix D) and RFC 6238 (TOTP, appendix B), made again with
// lib/totp.al.  The first takes a code apart: the HMAC-SHA-1 of the
// counter, the 31 bits that dynamic truncation takes from it, and the six
// digits; the second has the times, their dates, the steps and the codes
// of eight digits for SHA-1, SHA-256 and SHA-512.  Every line must be
// what the RFC prints.
//
//   parser examples/totp/vectors.al vectors.dfasm
//   dfvm-as vectors.dfasm vectors --exec
//   ./vectors

import "lib/totp.al"

// The number that dynamic truncation takes from an HMAC-SHA-1 (RFC 4226,
// 5.3): the low 4 bits of its last byte say where 4 bytes start, and the
// highest bit of those is left out.
fn truncate(mac: [u8]) (bin: i64) {
    let off = mac[19] & 15
    mut bin = ((mac[off] & 127) << 24) | (mac[off + 1] << 16) | (mac[off + 2] << 8) | mac[off + 3]
}

// The date and time of t, seconds since 1970, in UTC: days to a date of
// the Gregorian calendar (the days of 400 years are always the same).
fn date_of(t: i64) (s: string) {
    let days = t / 86400
    let secs = t % 86400
    let z = days + 719468
    let era = z / 146097
    let doe = z - era * 146097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let d = doy - (153 * mp + 2) / 5 + 1
    let m = mp + 3
    if mp >= 10 { mut m = mp - 9 }
    let y = yoe + era * 400
    if m <= 2 { mut y = y + 1 }
    let hh = secs / 3600
    let mm = secs / 60 % 60
    let ss = secs % 60
    mut s = format("{y:04}-{m:02}-{d:02} {hh:02}:{mm:02}:{ss:02}")
}

fn hex(p: [u8]) (s: string) {
    let b = make(Buf)
    let k = buf_init(b, p.len * 2)
    for i in 0..p.len {
        mut k = buf_hex(b, p[i], 2)
    }
    mut s = str_from(buf_view(b))
    mut k = buf_free(b)
    free(b)
}

fn main() (r: i64) {
    // RFC 4226, appendix D: the secret is the bytes of a text
    let secret = str_bytes("12345678901234567890")
    println("RFC 4226, appendix D: HOTP, the secret \"12345678901234567890\"")
    println("")
    println("Count  HMAC-SHA-1                                Truncated   HOTP")
    let msg: [u8] = make([u8], 8)
    let mac: [u8] = make([u8], 20)
    for c in 0..10 {
        mut msg[7] = c
        let e = hmac_sha1(secret, msg, public(mac))
        let h = hex(mac)
        let bin = truncate(mac)
        let code = hotp(secret, c, 6, TOTP_SHA1)
        // the library takes the same 31 bits: with 10 digits it gives them whole
        if hotp(secret, c, 10, TOTP_SHA1) != bin || bin % 1000000 != code {
            println("the library and the table differ")
            mut r = 1
        }
        println(format("{c:<6} {h}  {bin:<10}  {code:06}"))
        str_free(h)
    }
    println("")

    // RFC 6238, appendix B
    println("RFC 6238, appendix B: TOTP, 8 digits, steps of 30 seconds from 1970")
    println("")
    let line = "+-------------+---------------------+------------------+----------+--------+"
    println(line)
    println("|  Time (sec) |  UTC Time           | Value of T (Hex) |   TOTP   |  Mode  |")
    println(line)
    let times: [i64] = [59, 1111111109, 1111111111, 1234567890, 2000000000, 20000000000]
    let modes: [string] = ["SHA1", "SHA256", "SHA512"]
    let algs: [i64] = [TOTP_SHA1, TOTP_SHA256, TOTP_SHA512]
    // the seed of each hash is as long as its output
    let seeds: [string] = ["12345678901234567890", "12345678901234567890123456789012",
        "1234567890123456789012345678901234567890123456789012345678901234"]
    for t in times {
        let date = date_of(t)
        let step = totp_step(t, 0, 30)
        for i in 0..3 {
            let o = Otp::totp(str_bytes(seeds[i]))
            mut o.alg = algs[i]
            mut o.digits = 8
            let code = o.text(t)
            let mode = modes[i]
            println(format("| {t:^11} | {date} | {step:016X} | {code} | {mode:^6} |"))
            str_free(code)
            o.free()
        }
        str_free(date)
    }
    println(line)
}
