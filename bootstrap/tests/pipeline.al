// A graph from a source to a sink as the bootstrap compiler knows it
// (DFIR.md), for bootstrap/tests/run_examples.sh.  The self-hosting
// compiler has graphs with lib/graph.al instead: examples/pipeline.al.
fn double(x: i32) (r: i32)
{
    mut r = x + x
}

graph main {
    source("file:input") |> double |> sink("stdout")
}
