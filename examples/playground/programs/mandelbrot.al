// The Mandelbrot set in characters.

fn steps(cx: f64, cy: f64, most: i64) (r: i64) {
    let x: f64 = 0.0
    let y: f64 = 0.0
    mut r = 0
    while r < most && x * x + y * y < 4.0 {
        let t: f64 = x * x - y * y + cx
        mut y = 2.0 * x * y + cy
        mut x = t
        mut r = r + 1
    }
}

fn main() (r: i32) {
    let shades: string = " .:-=+*#%@"
    let line: [u8] = make([u8], 71)
    for row in 0..29 {
        for col in 0..70 {
            let cx: f64 = __i2f(col) * 0.0425 - 2.1
            let cy: f64 = __i2f(row) * 0.0825 - 1.155
            let n: i64 = steps(cx, cy, 2000)
            let shade: i64 = 9
            if n < 2000 {
                mut shade = n % 9
            }
            mut line[col] = __byte_load(shades, shade)
        }
        mut line[70] = 0
        __print_str_ln(line.ptr)
    }
    mut r = 0
}
