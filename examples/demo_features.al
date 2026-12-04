// Demo of alang features: forward refs, arithmetic, loops
fn main() (r: i64) {
    let sum: i64 = 0
    let i: i64 = 0
    while i < 10 {
        mut sum = sum + i
        mut i = i + 1
    }
    let doubled = double(sum)
    mut r = doubled
}

fn double(x: i64) (r: i64) {
    mut r = x * 2
}
