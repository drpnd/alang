// The means that brightness.al left under the name runs/brightness of the
// store, a line each: the values of the blob come over an edge of f64.
//
//   show

import "lib/str.al"

struct Line { n: i64 }

coro numbered(from: stream<f64>, st: *Line) {
    for v in from {
        println(format("row {st.n:>3}  {v:.4}"))
        mut st.n = st.n + 1
    }
}

graph main {
    source("store:runs/brightness") |> numbered[1, state]
}
