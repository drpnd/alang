// lines of text: each with a ! behind it, to a file and to stdout
import "lib/graph.al"
fn shout(s: string) (r: string) {
    let k: i64 = 0
    let a: i64 = 0
    while k < 20000 {
        mut a = a + k
        mut k = k + 1
    }
    mut r = format("{s}!")
    if a < 0 { mut r = s }
}
graph main {
    let k: i64 = graph_checkpoint("file:lines.ck", 1)
    out = chan<string>(16)
    file = chan<string>(16)
    screen = chan<string>(16)
    source("file:lines.txt") |> shout |> out
    out |> broadcast |> (file, screen)
    file |> sink("file:lines.out")
    screen |> sink("stdout")
}
