// Graphs in graphs: a graph with parameters is a node of other graphs.
//
// `clean` takes readings, drops those that are not in the range of the
// sensor and puts the others on a scale.  `station` is a sensor with its
// `clean`, and the graph of the program has three stations, which all
// write the same edge, and one node that sums up what comes.
//
//     station(1, 10)   8 readings 1 3 5 ... 15, none dropped, times 10
//     station(2, 1)    8 readings 2 6 10 ... 30, those above 20 dropped
//     station(3, 100)  8 readings 3 9 15 ... 45, those above 20 dropped
//
// The three stations run at the same time, so the readings come in any
// order; their count and their sum do not depend on it.
import "lib/graph.al"

struct Reading { station: i64, value: i64 }
struct Sum { n: i64, total: i64 }

// The readings of one sensor.
coro sensor(out: chan<Reading>, id: i64, n: i64) {
    for i in 0..n {
        let r: Reading = Reading { station: id, value: id * (2 * i + 1) }
        if __chan_send_b(out, r) != 1 { break }
    }
}

// The edges that a graph reads come first, then those it writes, then
// its arguments.  A closure in it sees its arguments and its lets.
graph clean(from: chan<Reading>, to: chan<Reading>, scale: i64) {
    let most: i64 = 20
    from |> filter(|r| r.value <= most) |> map(|r| Reading { station: r.station, value: r.value * scale }) |> to
}

// A graph in a graph: it reads no edge and writes one.
graph station(to: chan<Reading>, id: i64, scale: i64) {
    sensor(id, 8) |> clean(scale) |> to
}

fn add(r: Reading, s: Sum) (t: Sum) {
    mut t = Sum { n: s.n + 1, total: s.total + r.value }
}

fn show(s: Sum) (line: string) {
    mut line = __str_cat(__str_cat(__str_fmt_int(s.n), " readings, "), __str_fmt_int(s.total))
}

graph main {
    all = chan<Reading>(16)
    station(1, 10) |> all
    station(2, 1) |> all
    station(3, 100) |> all
    all |> reduce(add, Sum { n: 0, total: 0 }) |> show |> sink("stdout")
}
