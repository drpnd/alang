// examples/totp/authenticator.al: one-time passwords on the command line,
// both sides of them: the server that makes a secret for an account and
// checks the codes that a person types, and the app that shows the code
// of now (lib/totp.al: TOTP of RFC 6238, HOTP of RFC 4226).
//
//   authenticator new ISSUER ACCOUNT [OPTIONS]
//       a new secret of 20 random bytes: its otpauth:// URI, for an app to
//       read from a QR code (qrencode -t ansiutf8 URI draws one), the
//       secret in base32 to type in by hand, and the code of now
//   authenticator code SECRET [OPTIONS]
//       the code of now, and the seconds until the next one
//   authenticator verify SECRET CODE [OPTIONS]
//       whether CODE is right now: "ok" and the step or counter of the code
//       (status 0), or "wrong" (status 1)
//
// SECRET is an otpauth:// URI or a key in base32 (spaces and small
// letters are fine; in quotes when it has spaces).  OPTIONS:
//
//   --sha256, --sha512    the hash of the HMAC (SHA-1 without them)
//   --digits N            6 to 10 digits (6)
//   --period S            the seconds of a step (30)
//   --hotp C              HOTP with the counter C, in place of the time
//   --at T                the time T (seconds since 1970) in place of now
//   --window N            verify: the steps before and after now that are
//                         taken too (1); with --hotp the counters after C
//   --state FILE          verify: FILE keeps the counter of the account
//                         (the first step or counter whose code is still
//                         taken), so that no code is taken twice
//
// The options are for a key in base32; a URI says them itself.
//
//   parser examples/totp/authenticator.al authenticator.dfasm
//   dfvm-as authenticator.dfasm authenticator --exec
//   ./authenticator new Example alice@example.com

import "lib/totp.al"
import "lib/os.al"
import "lib/time.al"

// What the options say.
struct Opts {
    alg: i64,
    digits: i64,
    period: i64,
    hotp: bool,
    counter: i64,
    at: i64,            // -1: now
    window: i64,
    state: string,      // "" none
    words: [string],    // what is not an option, in order
    nwords: i64,
    bad: string         // "" or what was not right
}

fn usage() (r: i64) {
    os_eprintln("usage: authenticator new ISSUER ACCOUNT [OPTIONS]")
    os_eprintln("       authenticator code SECRET [OPTIONS]")
    os_eprintln("       authenticator verify SECRET CODE [OPTIONS]")
    os_eprintln("options: --sha256 --sha512 --digits N --period S --hotp C --at T --window N --state FILE")
    mut r = 2
}

// A whole number, or -1.
fn number(s: string) (n: i64) {
    let b = str_bytes(s)
    mut n = 0
    if b.len == 0 || b.len > 18 { mut n = -1 }
    for i in 0..b.len {
        if b[i] >= '0' && b[i] <= '9' && n >= 0 {
            mut n = n * 10 + b[i] - '0'
        } else {
            mut n = -1
        }
    }
}

fn options(args: [string]) (o: *Opts) {
    mut o = make(Opts)
    mut o.alg = TOTP_SHA1
    mut o.digits = TOTP_DIGITS
    mut o.period = TOTP_PERIOD
    mut o.at = -1
    mut o.window = 1
    mut o.state = ""
    mut o.words = make([string], args.len)
    mut o.bad = ""
    let i = 1
    while i < args.len {
        let a = args[i]
        // the options with a number after them
        let value = -1
        let has_value = str_eq(a, "--digits") || str_eq(a, "--period") || str_eq(a, "--hotp") || str_eq(a, "--at") || str_eq(a, "--window")
        if has_value || str_eq(a, "--state") {
            if i + 1 >= args.len {
                mut o.bad = format("{a} needs a value")
                return
            }
            mut i = i + 1
            if has_value {
                mut value = number(args[i])
                if value < 0 {
                    mut o.bad = format("{a} needs a number")
                    return
                }
            }
        }
        if str_eq(a, "--sha256") {
            mut o.alg = TOTP_SHA256
        } else if str_eq(a, "--sha512") {
            mut o.alg = TOTP_SHA512
        } else if str_eq(a, "--digits") {
            mut o.digits = value
        } else if str_eq(a, "--period") {
            mut o.period = value
        } else if str_eq(a, "--hotp") {
            mut o.hotp = true
            mut o.counter = value
        } else if str_eq(a, "--at") {
            mut o.at = value
        } else if str_eq(a, "--window") {
            mut o.window = value
        } else if str_eq(a, "--state") {
            mut o.state = args[i]
        } else if str_starts(a, "--") {
            mut o.bad = format("no option {a}")
            return
        } else {
            mut o.words[o.nwords] = a
            mut o.nwords = o.nwords + 1
        }
        mut i = i + 1
    }
    if o.digits < 6 || o.digits > 10 {
        mut o.bad = "--digits is 6 to 10"
    } else if o.period == 0 {
        mut o.bad = "--period is above 0"
    }
}

// The account that the text names: an otpauth:// URI, or a key in base32
// with the options.
fn account(text: string, opts: *Opts) (r: Result<*Otp, string>) {
    if str_starts(text, "otpauth:") || str_starts(text, "OTPAUTH:") {
        return Otp::parse(text)
    }
    let t = str_bytes(text)
    let key: [u8] = make([u8], b32_size(t))
    // the text is the program's argument, which it reads in other ways
    // too: public; the key from it is the secret
    let n = b32_into(key, public(t))
    if n <= 0 {
        return Err("the secret is neither an otpauth:// URI nor base32")
    }
    let o = Otp::totp(key[0..n])
    let w = sha1_wipe(key.ptr, key.len)
    free(key)
    mut o.alg = opts.alg
    mut o.digits = opts.digits
    mut o.period = opts.period
    if opts.hotp {
        mut o.hotp = true
        mut o.counter = opts.counter
    }
    mut r = Ok(o)
}

// The secret in groups of 4, as an app shows it to be typed.
fn grouped(s: string) (r: string) {
    let b = str_bytes(s)
    let out: [u8] = make([u8], b.len + b.len / 4 + 1)
    let n = 0
    for i in 0..b.len {
        if i > 0 && i % 4 == 0 {
            mut out[n] = ' '
            mut n = n + 1
        }
        mut out[n] = b[i]
        mut n = n + 1
    }
    mut r = str_from(out[0..n])
    free(out)
}

fn cmd_new(opts: *Opts, now: i64) (r: i64) {
    if opts.nwords != 3 {
        return usage()
    }
    let Some(o) = Otp::create(opts.words[1], opts.words[2]) else {
        os_eprintln("authenticator: the system gave no random bytes")
        return 1
    }
    mut o.alg = opts.alg
    mut o.digits = opts.digits
    mut o.period = opts.period
    if opts.hotp {
        mut o.hotp = true
        mut o.counter = opts.counter
    }
    let uri = o.uri()
    let s = o.secret_text()
    let g = grouped(s)
    let code = o.text(now)
    println(uri)
    println(format("secret: {g}"))
    println(format("code:   {code}"))
    str_free(uri)
    str_free(s)
    str_free(g)
    str_free(code)
    o.free()
    mut r = 0
}

fn cmd_code(opts: *Opts, now: i64) (r: i64) {
    if opts.nwords != 2 {
        return usage()
    }
    match account(opts.words[1], opts) {
        Ok(o) => {
            let code = o.text(now)
            if o.hotp {
                println(code)
            } else {
                let left = o.left(now)
                println(format("{code} ({left} s left)"))
            }
            str_free(code)
            o.free()
            mut r = 0
        }
        Err(e) => {
            os_eprintln(format("authenticator: {e}"))
            mut r = 2
        }
    }
}

fn cmd_verify(opts: *Opts, now: i64) (r: i64) {
    if opts.nwords != 3 {
        return usage()
    }
    match account(opts.words[1], opts) {
        Ok(o) => {
            // the counter of the account: from its file, else as given
            if str_len(opts.state) > 0 {
                let kept = os_read_file(opts.state)
                if kept.len > 0 {
                    let text = str_from(kept)
                    let c = number(text)
                    if c >= 0 { mut o.counter = c }
                    str_free(text)
                }
                free(kept)
            }
            let c = o.verify(opts.words[2], now, opts.window)
            if c >= 0 {
                println(format("ok {c}"))
                if str_len(opts.state) > 0 {
                    let text = format("{o.counter}")
                    let n = os_write_file(opts.state, str_bytes(text))
                    str_free(text)
                    if n < 0 {
                        os_eprintln(format("authenticator: cannot write {opts.state}"))
                    }
                }
                mut r = 0
            } else {
                println("wrong")
                mut r = 1
            }
            o.free()
        }
        Err(e) => {
            os_eprintln(format("authenticator: {e}"))
            mut r = 2
        }
    }
}

fn main(args: [string]) (r: i64) {
    let opts = options(args)
    if str_len(opts.bad) > 0 {
        os_eprintln(format("authenticator: {opts.bad}"))
        return 2
    }
    if opts.nwords == 0 {
        return usage()
    }
    let now = opts.at
    if now < 0 { mut now = time_now_s() }
    let cmd = opts.words[0]
    if str_eq(cmd, "new") {
        mut r = cmd_new(opts, now)
    } else if str_eq(cmd, "code") {
        mut r = cmd_code(opts, now)
    } else if str_eq(cmd, "verify") {
        mut r = cmd_verify(opts, now)
    } else {
        mut r = usage()
    }
}
