// Test hash-based lookup (simple HashMap)
fn hash(key: i64) (r: i64) {
    mut r = 5381
    let c: i64 = 0
    mut c = __byte_load(key, 0)
    while c != 0 {
        mut r = r * 33 + c
        let i: i64 = 0
        mut i = 0
        while __byte_load(key, i) != 0 {
            mut i = i + 1
        }
        c = 0
    }
}

fn main() (r: i64) {
    let h: i64 = hash("test")
    mut r = h % 256
}
