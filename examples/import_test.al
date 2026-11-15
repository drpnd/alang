// Example: import module
// The import path is relative to the current working directory.
// Run from the project root: ./bootstrap/minica_test_build examples/import_test.al ...
import "examples/modules/util.al"

fn main() (r: i32) {
    println(double(21))
    println(square(7))
    println(max_val(3, 8))
    mut r = 0
}
