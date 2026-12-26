// A graph that prints what comes over TCP: it waits on port 9090 of this
// machine for one connection, and prints every number that comes over it
// (8 bytes each) until the other side closes the connection.
import "lib/graph.al"

fn identity(x: i64) (r: i64)
{
    mut r = x
}

graph main {
    source("tcp-listen:9090") |> identity |> sink("stdout")
}
