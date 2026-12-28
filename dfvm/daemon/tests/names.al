// The graph of overlay_check.py for names of the network in a graph
// (DAEMON.md, "The store in the network"): it reads the numbers of the
// blob that the name net:tests/numbers holds (a source), doubles each,
// and gives the blob of the results the name net:tests/doubled (a sink).
// The daemon of its part asks the control plane for both.

coro double(from: chan<i64>, to: chan<i64>) {
    for v in from {
        chan_send(to, v * 2)
    }
}

graph main {
    source("store:net:tests/numbers") |> double |> sink("store:net:tests/doubled")
}
