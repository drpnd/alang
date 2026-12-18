// A graph that gets its numbers over TCP.
//
// source("tcp-listen:9090") waits on port 9090 of this machine for one
// connection and gives the numbers that come over it, 8 bytes each.  The
// graph adds one to each, doubles it and prints it.  It ends when the
// other side closes the connection.  sink("tcp:PORT") of another program
// is such another side:
//
//   graph main { numbers(10) |> sink("tcp:9090") }
import "lib/graph.al"

fn double(x: i64) (r: i64)
{
    mut r = x + x
}

fn increment(x: i64) (r: i64)
{
    mut r = x + 1
}

graph main {
    source("tcp-listen:9090") |> increment |> double |> sink("stdout")
}
