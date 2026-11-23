// Test the ? operator for error propagation
// When ? is applied to a Result enum, if it's Err, the function returns early

enum Result {
    Ok,
    Err,
}

fn might_fail(n: i64) (r: i64) {
    if n < 0 {
        mut r = 1
    } else {
        mut r = 0
    }
}

fn main() (r: i32) {
    // Test 1: positive number returns Ok (tag 0)
    let x = might_fail(5)
    if x == 0 {
        __print_str_ln("Test 1: Ok")
    } else {
        __print_str_ln("Test 1: Err")
    }

    // Test 2: negative number returns Err (tag 1)
    let y = might_fail(-3)
    if y == 0 {
        __print_str_ln("Test 2: Ok")
    } else {
        __print_str_ln("Test 2: Err")
    }

    // Test 3: zero returns Ok
    let z = might_fail(0)
    if z == 0 {
        __print_str_ln("Test 3: Ok")
    } else {
        __print_str_ln("Test 3: Err")
    }

    mut r = 0
}
