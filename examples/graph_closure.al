// Graph pipeline with closures
// map(|x| x * 2) doubles each value from the source

graph main {
    source("file:/tmp/graph_closure_input.bin") |> map(|x| x * 2) |> sink("stdout")
}
