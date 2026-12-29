// the blob for store.al
import "lib/graph.al"
graph main {
    source("file:in.bin") |> sink("store:cktest")
}
