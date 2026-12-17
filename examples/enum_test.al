// Test enum: a value of Color, taken apart by match
enum Color {
    Red,
    Green,
    Blue
}

fn main() (r: i32)
{
    let c: Color = Blue
    mut r = match c {
        Red => 0,
        Green => 1,
        Blue => 2
    }
}
