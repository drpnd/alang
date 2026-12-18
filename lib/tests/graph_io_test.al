// What graph_parts_check.py runs for the sources and sinks of lib/graph.al:
// two chains from a source to a sink, one of numbers and one of messages.
// Its arguments are the places: the source and the sink of the numbers,
// then those of the messages ("file:PATH", "tcp-listen:PORT", "tcp:PORT",
// "stdin", "stdout").
//
// Every number is doubled, and every byte of a message is one higher.

import "lib/graph.al"

fn twice(x: i64) (r: i64) { mut r = x * 2 }

fn shift(m: msg) (r: msg) {
    let b: [u8] = msg_bytes(m)
    for i in 0..b.len { mut b[i] = b[i] + 1 }
    mut r = m
}

graph io {
    source(graph_arg(0)) |> twice |> sink(graph_arg(1))
    source(graph_arg(2)) |> shift |> sink(graph_arg(3))
}
