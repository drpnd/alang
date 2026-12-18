// The ? operator: e? is the value that Ok holds when the Result e is Ok,
// and when e is Err the function returns e at once.  The Result is the
// enum whose variants are Ok and Err; its type parameters are erased, so
// the value of a ? gets its type where it is named (let x: i64 = ...).

enum Result<T, E> { Ok(T), Err(E) }

// The number written in s, or an error.
fn parse_number(s: string) (r: Result) {
    let n = __str_len(s)
    if n == 0 { return Err("empty") }
    let v = 0
    for i in 0..n {
        let c = __byte_load(s, i)
        if c < '0' || c > '9' { return Err(__str_cat("not a number: ", s)) }
        mut v = v * 10 + c - '0'
    }
    Ok(v)
}

fn checked_div(a: i64, b: i64) (r: Result) {
    if b == 0 { return Err("division by zero") }
    Ok(a / b)
}

// Each ? returns the first error, so the rest does not run.
fn ratio(a: string, b: string) (r: Result) {
    let x: i64 = parse_number(a)?
    let y: i64 = parse_number(b)?
    Ok(checked_div(x * 100, y)?)
}

fn report(r: Result) {
    match r {
        Ok(v) => println(v),
        Err(e) => {
            let text: string = e
            print("error: ")
            println(text)
        }
    }
}

fn main() (r: i64) {
    report(ratio("3", "4"))
    report(ratio("3", "x4"))
    report(ratio("", "4"))
    report(ratio("7", "0"))
    mut r = 0
}
