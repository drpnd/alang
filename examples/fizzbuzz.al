// FizzBuzz: classic programming exercise
// Prints Fizz for multiples of 3, Buzz for multiples of 5,
// FizzBuzz for multiples of both, and the number otherwise.
fn main() {
    let nl = __malloc(2)
    __byte_store(nl, 0, 10)
    __byte_store(nl, 1, 0)
    let i = 1
    while i <= 15 {
        let div3 = i % 3
        let div5 = i % 5
        if div3 == 0 {
            if div5 == 0 {
                __print_str(__str_cat("FizzBuzz", nl))
            } else {
                __print_str(__str_cat("Fizz", nl))
            }
        } else {
            if div5 == 0 {
                __print_str(__str_cat("Buzz", nl))
            } else {
                println(i)
            }
        }
        mut i = i + 1
    }
}
