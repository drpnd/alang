// Counts until you press Stop: one line for every 200 million steps.

fn main() (r: i32) {
    let i: i64 = 0
    let begin: i64 = __clock_ns()
    while 1 == 1 {
        mut i = i + 1
        if i % 200000000 == 0 {
            print(str_of_int(i / 1000000))
            print(" million steps, ")
            print(str_of_int((__clock_ns() - begin) / 1000000))
            print(" ms\n")
        }
    }
    mut r = 0
}
