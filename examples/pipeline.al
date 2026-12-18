// A graph of data flow: a source, a function and a sink.
//
// source() and sink() are parts of lib/graph.al.  The source gives the
// numbers of the standard input, 8 bytes each, and the sink prints every
// number that reaches it on a line of its own:
//
//   printf '\003\000\000\000\000\000\000\000' | ./pipeline        prints 6
import "lib/graph.al"

fn double(x: i64) (r: i64)
{
    mut r = x + x
}

graph main {
    source("stdin") |> double |> sink("stdout")
}
