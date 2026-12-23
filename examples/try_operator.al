// The ? operator: e? is the value that Ok holds when the Result e is Ok,
// and when e is Err the function returns e at once.  Result<T, E> is the
// enum of the prelude, which every program has; a Result<i64, string>
// holds an i64 when it is Ok and a string when it is Err.  On an Option,
// ? gives what Some holds, and returns None.

// The number written in s, or an error.
fn parse_number(s: string) (r: Result<i64, string>) {
    let n = str_len(s)
    if n == 0 { return Err("empty") }
    let v = 0
    for i in 0..n {
        let c = str_at(s, i)
        if c < '0' || c > '9' { return Err(str_cat("not a number: ", s)) }
        mut v = v * 10 + c - '0'
    }
    Ok(v)
}

fn checked_div(a: i64, b: i64) (r: Result<i64, string>) {
    if b == 0 { return Err("division by zero") }
    Ok(a / b)
}

// Each ? returns the first error, so the rest does not run.
fn ratio(a: string, b: string) (r: Result<i64, string>) {
    let x = parse_number(a)?
    let y = parse_number(b)?
    Ok(checked_div(x * 100, y)?)
}

fn report(r: Result<i64, string>) {
    match r {
        Ok(v) => println(v),
        Err(e) => {
            print("error: ")
            println(e)
        }
    }
}

// The place of the first c in s, if it has one.
fn index_of(s: string, c: i64) (r: Option<i64>) {
    for i in 0..str_len(s) {
        if str_at(s, i) == c { return Some(i) }
    }
    None
}

// The area of "WxH": ? on an Option returns None, here when there is
// no x.
fn area(s: string) (r: Option<i64>) {
    let x = index_of(s, 'x')?
    let w = 0
    for i in 0..x { mut w = w * 10 + str_at(s, i) - '0' }
    let h = 0
    for i in x + 1..str_len(s) { mut h = h * 10 + str_at(s, i) - '0' }
    Some(w * h)
}

fn main() (r: i64) {
    report(ratio("3", "4"))
    report(ratio("3", "x4"))
    report(ratio("", "4"))
    report(ratio("7", "0"))
    println(unwrap_or(area("6x7"), -1))
    println(unwrap_or(area("67"), -1))
    mut r = 0
}
