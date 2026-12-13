// End-to-end data flow pipeline test
// Reads i64 values from /tmp/input.bin, doubles them and writes them to
// /tmp/output.bin, 8 bytes for every value.  The graph does the reading
// and the writing with system calls, so the program needs no C library.
//
// Expected: input 0..9 -> output 0,2,4,6,8,10,12,14,16,18
// Without the input file the program does nothing.

fn double(x: i64) (r: i64)
{
    mut r = x + x
}

graph main {
    source("file:/tmp/input.bin") |> double |> sink("file:/tmp/output.bin")
}
