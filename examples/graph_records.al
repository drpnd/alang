// Structs on the edges of a graph: orders from a coroutine through a
// filter, a function, a route of the program and a sum, and the sum as a
// line of text into the sink.
//
//   parser examples/graph_records.al graph_records.dfasm
//   dfvm-as graph_records.dfasm graph_records --exec
//   ./graph_records [ORDERS]
//
// Of 1000 orders 800 have items.  Lines that cost 5 or more are half the
// price: it prints "800 lines, 2997".
import "lib/graph.al"

struct Order { id: i64, items: i64, price: f64 }
struct Line { id: i64, cost: f64 }
struct Total { lines: i64, cost: f64 }

coro orders(out: chan<Order>, n: i64) {
    for i in 0..n {
        let o = Order { id: i, items: i % 5, price: 1.5 + f64(i % 3) }
        if __chan_send_b(out, o) != 1 { break }
    }
}

// A struct comes in and another one goes out: each is a copy, and there
// is nothing to free.
fn bill(o: Order) (r: Line) {
    mut r = Line { id: o.id, cost: f64(o.items) * o.price }
}

fn full(l: Line) (r: f64) { mut r = l.cost }
fn half(l: Line) (r: f64) { mut r = l.cost * 0.5 }

route price {
    l if l.cost < 5.0 => full,
    _ => half
}

fn add(cost: f64, t: Total) (r: Total) {
    mut r = Total { lines: t.lines + 1, cost: t.cost + cost }
}

// A string is an address: it goes through an edge in one process, and
// not from one host to another.
fn describe(t: Total) (r: string) {
    mut r = __str_cat(__str_cat(__str_fmt_int(t.lines), " lines, "), __str_fmt_int(i64(t.cost)))
}

graph main {
    low = chan<f64>(16)
    high = chan<f64>(16)

    orders(graph_num(0, 1000)) |> filter(|o| o.items > 0) |> bill |> price |> (low, high)
    (low, high) |> merge |> reduce(add, Total { lines: 0, cost: 0.0 }) |> describe |> sink("stdout")
}
