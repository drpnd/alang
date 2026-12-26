// mandelbrot: a kernel of Metal written in alang's string, run on Apple's
// GPU with lib/mlx.al: the Mandelbrot set as a picture of gray (PGM), and
// the same picture on the CPU in alang to compare.
//
//   mandelbrot [OUT.pgm] [WIDTH] [HEIGHT]     (mandelbrot.pgm, 1200 x 800)
//
// The kernel gets the corner of the picture and the size of a pixel as an
// input array, and writes the number of steps before each point escapes
// (up to 255).  Built by tools/mlx/build.sh examples/mlx/mandelbrot.al OUT.

import "lib/mlx.al"
import "lib/os.al"
import "lib/time.al"

const STEPS = 255

// The body of the kernel: one thread for each pixel.  The template
// argument W is the width; view holds x0, y0 and the size of a pixel.
const KERNEL = "
    uint i = thread_position_in_grid.x;
    uint px = i % W;
    uint py = i / W;
    float cx = view[0] + float(px) * view[2];
    float cy = view[1] + float(py) * view[2];
    float x = 0.0f;
    float y = 0.0f;
    uint n = 0;
    while (n < 255 && x * x + y * y <= 4.0f) {
        float t = x * x - y * y + cx;
        y = 2.0f * x * y + cy;
        x = t;
        n++;
    }
    steps[i] = n;
"

fn number(s: string) (n: i64) {
    mut n = 0
    for c in str_bytes(s) {
        if c >= '0' && c <= '9' { mut n = n * 10 + (c - '0') }
    }
}

// The same steps on the CPU, in f32 as the GPU computes them.
fn steps_at(cx: f32, cy: f32) (n: i64) {
    let x: f32 = 0.0
    let y: f32 = 0.0
    mut n = 0
    while n < STEPS && x * x + y * y <= 4.0 {
        let t: f32 = x * x - y * y + cx
        mut y = 2.0 * x * y + cy
        mut x = t
        mut n = n + 1
    }
}

fn main(args: [string]) (r: i64) {
    let path = "mandelbrot.pgm"
    let w: i64 = 1200
    let h: i64 = 800
    if args.len > 1 { mut path = args[1] }
    if args.len > 2 { mut w = number(args[2]) }
    if args.len > 3 { mut h = number(args[3]) }
    if w < 1 || h < 1 {
        println("usage: mandelbrot [OUT.pgm] [WIDTH] [HEIGHT]")
        mut r = 2
        return
    }
    // x from -2.2 to 0.8, y in the middle
    let size: f32 = 3.0 / f32(w)
    let view: [f32] = [-2.2, -f32(h) * size / 2.0, size]
    let kernel = mlx_kernel("mandelbrot", ["view"], ["steps"], KERNEL, "")
    let templ = format("W={w}")
    let t0 = time_clock_ns()
    let steps = kernel.run([mlx_array(view, [3])], [h * w], MLX_U32, [h * w, 1, 1], [256, 1, 1], templ)
    let gpu = make([i32], h * w)
    let got = steps.read_i32(gpu)
    let gpu_ms = f64(time_clock_ns() - t0) / 1000000.0
    if got != h * w {
        let why = mlx_error()
        println(format("FAIL: the kernel gave {got} pixels: {why}"))
        mut r = 1
        return
    }

    // the CPU, and the pixels where the two differ (the GPU may fuse a
    // multiplication and an addition, which a point at the edge feels)
    let t1 = time_clock_ns()
    let same: i64 = 0
    let inside: i64 = 0
    for py in 0..h {
        for px in 0..w {
            let n = steps_at(view[0] + f32(px) * size, view[1] + f32(py) * size)
            if n == gpu[py * w + px] { mut same = same + 1 }
            if gpu[py * w + px] == STEPS { mut inside = inside + 1 }
        }
    }
    let cpu_ms = f64(time_clock_ns() - t1) / 1000000.0

    // the picture: inside black, outside lighter the sooner it escapes
    let b = make(Buf)
    let ok = buf_format(b, "P5\n{w} {h}\n255\n")
    for i in 0..h * w {
        let n = gpu[i]
        let v: i64 = 0
        if n < STEPS { mut v = 255 - (n * 8 % 256) }
        buf_byte(b, v)
    }
    let written = os_write_file(path, buf_view(b))
    let share = f64(same) * 100.0 / f64(h * w)
    println(format("{w} x {h} pixels: the GPU in {gpu_ms:.2} ms (with the compile of the kernel), the CPU in {cpu_ms:.1} ms"))
    println(format("{inside} pixels inside the set; the GPU and the CPU agree on {share:.3}% of the pixels"))
    println(format("{path}: {written} bytes"))
    if written < 0 || share < 99.5 {
        println("FAIL")
        mut r = 1
    } else {
        println("ok")
        mut r = 0
    }
}
