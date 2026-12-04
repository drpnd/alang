// Test enum variants and match expressions
enum Color {
    Red,
    Green,
    Blue,
    Yellow
}

fn main() (r: i64) {
    let c1 = Red
    let c2 = Green
    let c3 = Blue
    let c4 = Yellow
    let s1 = 0
    let s2 = 0
    let s3 = 0
    let s4 = 0
    match c1 {
        Red => mut s1 = 1,
        Green => mut s1 = 2,
        Blue => mut s1 = 3,
        Yellow => mut s1 = 4
    }
    match c2 {
        Red => mut s2 = 1,
        Green => mut s2 = 2,
        Blue => mut s2 = 3,
        Yellow => mut s2 = 4
    }
    match c3 {
        Red => mut s3 = 1,
        Green => mut s3 = 2,
        Blue => mut s3 = 3,
        Yellow => mut s3 = 4
    }
    match c4 {
        Red => mut s4 = 1,
        Green => mut s4 = 2,
        Blue => mut s4 = 3,
        Yellow => mut s4 = 4
    }
    mut r = s1 + s2 + s3 + s4
}
