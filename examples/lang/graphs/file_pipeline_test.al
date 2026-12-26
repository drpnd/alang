// A graph from a file to a file.
//
// source("file:PATH") gives the numbers of a file, 8 bytes each, and
// sink("file:PATH") writes 8 bytes for each number it gets.  The graph
// doubles the numbers 0 to 9 of /tmp/alang_file_pipeline.in, writes them
// to /tmp/alang_file_pipeline.out and prints them as well: broadcast sends
// every value to each of its edges.
//
// The `let` of a graph is computed before its nodes start, so the input
// file is there when the source opens it.
import "lib/graph.al"

// Writes the numbers 0 to n - 1 to the file path, 8 bytes each.
fn write_numbers(path: string, n: i64) (r: i64)
{
    let fd: i64 = __os_create(path, 420)
    let word: i64 = __malloc(8)
    for i in 0..n {
        __mem_store(word, i)
        let k: i64 = __os_write(fd, word, 8)
    }
    mut r = __os_close(fd)
}

fn double(x: i64) (r: i64)
{
    mut r = x + x
}

graph main {
    let made: i64 = write_numbers("/tmp/alang_file_pipeline.in", 10)
    to_file = chan<i64>(8)
    to_screen = chan<i64>(8)

    source("file:/tmp/alang_file_pipeline.in") |> double |> broadcast |> (to_file, to_screen)
    to_file |> sink("file:/tmp/alang_file_pipeline.out")
    to_screen |> sink("stdout")
}
