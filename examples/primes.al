// Prime number sieve using arrays
// Finds all primes up to N using trial division
// Tests: arrays, nested loops, functions, string formatting
fn is_prime(n: i64) (r: i64) {
    mut r = 0
    if n < 2 { mut r = 0 } else {
        if n == 2 { mut r = 1 } else {
            if n % 2 == 0 { mut r = 0 } else {
                let i = 3
                let is_p = 1
                while i * i <= n {
                    if n % i == 0 {
                        mut is_p = 0
                    }
                    mut i = i + 2
                }
                mut r = is_p
            }
        }
    }
}

fn main() (r: i32) {
    let n = 50
    let primes = __malloc(n * 8)
    let count = 0
    let i = 2
    while i <= n {
        if is_prime(i) == 1 {
            mut primes[count] = i
            mut count = count + 1
            __print_str_ln(__str_fmt_int(i))
        }
        mut i = i + 1
    }
    __print_str_ln(__str_cat("Found ", __str_cat(__str_fmt_int(count), " primes")))
    mut r = 0
}
