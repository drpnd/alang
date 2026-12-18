// Errors as values: a Result whose Ok holds what a step makes, and ? to
// pass an error on.  Each step returns Err with a message, and the caller
// tells the steps apart with match only once, at the top.

struct Config { width: i64, height: i64 }

enum Result { Ok(*Config), Err(string) }

// "WIDTHxHEIGHT", such as "640x480".
fn parse_size(s: string) (r: Result) {
    let n = __str_len(s)
    let c = make(Config)
    let i = 0
    let seen = 0
    while i < n {
        let ch = __byte_load(s, i)
        if ch == 'x' {
            if seen == 1 { return Err("two x in the size") }
            mut seen = 1
        } else {
            if ch < '0' || ch > '9' { return Err(__str_cat("not a digit in ", s)) }
            if seen == 0 { mut c.width = c.width * 10 + ch - '0' } else { mut c.height = c.height * 10 + ch - '0' }
        }
        mut i += 1
    }
    if seen == 0 { return Err("no x in the size") }
    Ok(c)
}

fn check(c: *Config) (r: Result) {
    if c.width == 0 || c.height == 0 { return Err("a side of 0") }
    if c.width * c.height > 10000000 { return Err("too large") }
    Ok(c)
}

fn load(s: string) (r: Result) {
    let c = parse_size(s)?
    Ok(check(c)?)
}

fn main() (r: i64) {
    let sizes = make([string], 5)
    mut sizes[0] = "640x480"
    mut sizes[1] = "640"
    mut sizes[2] = "64ox480"
    mut sizes[3] = "0x480"
    mut sizes[4] = "100000x100000"
    for s in sizes {
        match load(s) {
            Ok(c) => println(__str_cat("ok: ", __str_fmt_int(c.width * c.height))),
            Err(e) => println(__str_cat("error: ", e)),
        }
    }
    mut r = 0
}
