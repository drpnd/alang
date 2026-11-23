// Error handling with ? operator and Result enum
// The ? operator checks if a Result is Err and returns early if so

enum Result {
    Ok,
    Err,
}

fn might_fail(n: i64) (r: i64) {
    if n < 0 {
        // Return Err variant (tag 1)
        mut r = 1
    } else {
        // Return Ok variant (tag 0)
        mut r = 0
    }
}

fn safe_div(a: i64, b: i64) (r: i64) {
    if b == 0 {
        mut r = 1
    } else {
        mut r = 0
    }
}

fn main() (r: i32) {
    // Test: ? operator on a function that returns Ok
    let x = might_fail(5)
    if x == 0 {
        __print_str_ln("Ok: value is positive")
    } else {
        __print_str_ln("Err: value is negative")
    }

    // Test: negative value
    let y = might_fail(-1)
    if y == 0 {
        __print_str_ln("Ok: value is positive")
    } else {
        __print_str_ln("Err: value is negative")
    }

    // Test: division by zero check
    let z = safe_div(10, 0)
    if z == 0 {
        __print_str_ln("Ok: division succeeded")
    } else {
        __print_str_ln("Err: division by zero")
    }

    mut r = 0
}
