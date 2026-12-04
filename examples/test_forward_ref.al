// Test forward references: functions can be called before they are defined
fn main() (r: i64) {
    let x = double(21)
    let y = triple(7)
    mut r = add(x, y)
}

fn double(a: i64) (r: i64) {
    mut r = a * 2
}

fn triple(a: i64) (r: i64) {
    mut r = a * 3
}

fn add(a: i64, b: i64) (r: i64) {
    mut r = a + b
}
