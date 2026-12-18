// A graph whose parts get closures: map(F) changes every value,
// filter(F) keeps the values for which F says yes, and reduce(F, FIRST)
// makes one value of all of them, which it sends on at the end.
//
// The numbers 0 to 9, doubled: 0 2 ... 18.  Those above 4 are 6 8 ... 18,
// and their sum is 84.
import "lib/graph.al"

coro numbers(out: chan<i64>, n: i64) {
    for i in 0..n {
        if __chan_send_b(out, i) != 1 { break }
    }
}

graph main {
    let least: i64 = 4
    numbers(10) |> map(|x| x * 2) |> filter(|x| x > least) |> reduce(|x, sum| x + sum, 0) |> sink("stdout")
}
