// alang Standard Library
// Common utility functions that can be imported via: import "stdlib.al"
// or: mod stdlib;

// === String utilities ===

// strlen(s): returns length of null-terminated string
fn strlen(s: i64) (r: i64) {
    mut r = 0
    let c = __byte_load(s, r)
    while c != 0 {
        mut r = r + 1
        let c = __byte_load(s, r)
    }
}

// str_eq(s1, s2): returns 1 if strings are equal, 0 otherwise
fn str_eq(s1: i64, s2: i64) (r: i64) {
    let i = 0
    let eq = 1
    let c1 = __byte_load(s1, i)
    let c2 = __byte_load(s2, i)
    while c1 != 0 {
        if c1 != c2 { mut eq = 0 }
        mut i = i + 1
        let c1 = __byte_load(s1, i)
        let c2 = __byte_load(s2, i)
    }
    if c2 != 0 { mut eq = 0 }
    mut r = eq
}

// str_cpy(dst, src): copy null-terminated string from src to dst
fn str_cpy(dst: i64, src: i64) (r: i64) {
    let i = 0
    let c = __byte_load(src, i)
    while c != 0 {
        mut r = __byte_store(dst, i, c)
        mut i = i + 1
        let c = __byte_load(src, i)
    }
    mut r = __byte_store(dst, i, 0)
}

// === Math utilities ===

// abs(n): absolute value
fn abs(n: i64) (r: i64) {
    if n < 0 { mut r = 0 - n } else { mut r = n }
}

// max(a, b): maximum of two values
fn max(a: i64, b: i64) (r: i64) {
    if a > b { mut r = a } else { mut r = b }
}

// min(a, b): minimum of two values
fn min(a: i64, b: i64) (r: i64) {
    if a < b { mut r = a } else { mut r = b }
}

// pow(base, exp): integer power (base^exp)
fn pow(base: i64, exp: i64) (r: i64) {
    mut r = 1
    let i = 0
    while i < exp {
        mut r = r * base
        mut i = i + 1
    }
}

// gcd(a, b): greatest common divisor (Euclidean algorithm)
fn gcd(a: i64, b: i64) (r: i64) {
    let x = abs(a)
    let y = abs(b)
    while y != 0 {
        let t = x % y
        mut x = y
        mut y = t
    }
    mut r = x
}

// === Array utilities ===

// arr_sum(arr, n): sum of n elements in array
fn arr_sum(arr: i64, n: i64) (r: i64) {
    mut r = 0
    let i = 0
    while i < n {
        let v = arr[i]
        mut r = r + v
        mut i = i + 1
    }
}

// arr_max(arr, n): maximum element in array
fn arr_max(arr: i64, n: i64) (r: i64) {
    mut r = arr[0]
    let i = 1
    while i < n {
        let v = arr[i]
        if v > r { mut r = v }
        mut i = i + 1
    }
}

// arr_fill(arr, n, val): fill array with val
fn arr_fill(arr: i64, n: i64, val: i64) (r: i64) {
    let i = 0
    while i < n {
        mut arr[i] = val
        mut i = i + 1
    }
    mut r = 0
}

// arr_print(arr, n): print array elements one per line
fn arr_print(arr: i64, n: i64) (r: i64) {
    let i = 0
    while i < n {
        let v = arr[i]
        __print_str_ln(__str_fmt_int(v))
        mut i = i + 1
    }
    mut r = 0
}

// === I/O utilities ===

// println_str(s): print string with newline
fn println_str(s: i64) (r: i64) {
    mut r = __print_str_ln(s)
}

// print_int(n): print integer without newline
fn print_int(n: i64) (r: i64) {
    mut r = __print_str(__str_fmt_int(n))
}

// println_int(n): print integer with newline
fn println_int(n: i64) (r: i64) {
    mut r = __print_str_ln(__str_fmt_int(n))
}

// println_concat(s1, s2): concatenate and print with newline
fn println_concat(s1: i64, s2: i64) (r: i64) {
    mut r = __print_str_ln(__str_cat(s1, s2))
}
