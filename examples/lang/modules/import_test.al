// Example: import module
// The import path is relative to the current working directory.
// Run from the project root:
//   parser examples/lang/modules/import_test.al import_test.dfasm
import "examples/lang/modules/util.al"

fn main() (r: i32) {
    println(double(21))
    println(square(7))
    println(max_val(3, 8))
    mut r = 0
}
