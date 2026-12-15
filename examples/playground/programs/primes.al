// The prime numbers below n, with the sieve of Eratosthenes.
// n is the first argument, or 100.

fn number(s: i64) (r: i64) {
    let i: i64 = 0
    mut r = 0
    while __byte_load(s, i) >= '0' && __byte_load(s, i) <= '9' {
        mut r = r * 10 + __byte_load(s, i) - '0'
        mut i = i + 1
    }
}

fn main(argc: i32, argv: i64) (r: i32) {
    let n: i64 = 100
    if argc > 1 {
        mut n = number(__mem_load(argv + 8))
    }
    let composite: [u8] = make([u8], n + 1)
    let count: i64 = 0
    for p in 2..n {
        if composite[p] == 0 {
            println(p)
            mut count = count + 1
            let k: i64 = p * p
            while k < n {
                mut composite[k] = 1
                mut k = k + p
            }
        }
    }
    __print_str("primes: ")
    println(count)
    mut r = 0
}
