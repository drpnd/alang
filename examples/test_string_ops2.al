// Test string operations
fn strlen(s: string) (r: i64) {
    mut r = 0
    while __byte_load(s, r) != 0 {
        mut r = r + 1
    }
}

fn main() (r: i64) {
    let len: i64 = strlen("hello world")
    mut r = len
}
