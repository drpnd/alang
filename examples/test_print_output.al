// What print and println write: strings, numbers the compiler knows and
// numbers it does not, whole numbers above 32 bits, and floats.
// bootstrap/tests/run_print_tests.sh compares the output of the program
// the bootstrap compiler makes of this file with the expected text.
fn main() (r: i64)
{
    println("hello")
    print("a")
    print("b")
    println("")
    println(42)
    print(7)
    print(8)
    println(9)
    println(0 - 3)
    let i: i64 = 0
    let big: i64 = 1
    let acc: f64 = 0.0
    while i < 3 {
        print(i)
        mut big = big * 100000
        mut acc = acc + 1.25
        mut i = i + 1
    }
    println(i)
    println(big)
    println(0 - big)
    print(big)
    println(" end")
    println(acc)
    println(1.5)
    mut r = 0
}
