// The speed of a matrix times a vector, with and without the vector
// kernels (dfvm/ASSEMBLY.md, "Vector kernels").
//
//   vec_bench MODE ROWS COLS PASSES
//
// MODE is
//   setup    make the data and stop (the time the other modes spend
//            before they start)
//   loop     the loop of examples/gemma_inference.al: every weight is
//            loaded, multiplied and added by instructions of alang
//   kernel   one __vec_dot_bf16_f32 for every row
//
// The matrix has ROWS x COLS bf16 weights and the vector has COLS floats
// of 4 bytes.  The product is computed PASSES times.  The program prints
// the sum of the last product times 1000 as a whole number, so that the
// modes can be compared: they agree in the leading digits (the loop adds
// doubles one after the other, the kernel adds floats of 4 bytes in the
// order of the kernels).
//
// selfhost/tests/run_vec_bench.sh builds the program and prints the
// times.

fn parse_int(s: i64) (r: i64)
{
    let i: i64 = 0
    let v: i64 = 0
    let c: i64 = 0
    mut i = 0
    mut v = 0
    mut c = __byte_load(s, 0)
    while c >= 48 {
        if c <= 57 {
            mut v = v * 10 + (c - 48)
        }
        mut i = i + 1
        mut c = __byte_load(s, i)
    }
    mut r = v
}

// The next number of a fixed sequence (the same data on every machine).
fn next_seed(seed: i64) (r: i64)
{
    mut r = (seed * 1103515245 + 12345) % 2147483648
}

// rows x cols bf16 weights between 1/128 and 1/32, of both signs.
fn fill_matrix(a: i64, count: i64) (r: i64)
{
    let i: i64 = 0
    let seed: i64 = 0
    let bits: i64 = 0
    mut seed = 42
    mut i = 0
    while i < count {
        mut seed = next_seed(seed)
        // 0x3C00 is 1/128 as bf16; the next 1024 patterns go up to 1/32
        mut bits = 15360 + ((seed >> 8) % 1024)
        if ((seed >> 20) % 2) == 1 {
            mut bits = bits + 32768
        }
        __byte_store(a, i * 2, bits % 256)
        __byte_store(a, i * 2 + 1, bits / 256)
        mut i = i + 1
    }
    mut r = 0
}

// cols floats between -1 and 1.
fn fill_vector(x: i64, cols: i64) (r: i64)
{
    let i: i64 = 0
    let seed: i64 = 0
    let v: f64 = 0.0
    mut seed = 7
    mut i = 0
    while i < cols {
        mut seed = next_seed(seed)
        mut v = ((seed >> 8) % 2001) - 1000
        mut r = __mem_store_f32(x + i * 4, v / 1000.0)
        mut i = i + 1
    }
    mut r = 0
}

// The loop of examples/gemma_inference.al.
fn matvec_loop(a: i64, x: i64, y: i64, m: i64, k: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < m {
        let sum: f64 = 0.0
        let p: i64 = 0
        mut p = 0
        while p < k {
            let av: f64 = 0.0
            mut av = __mem_load_bf16(a + (i * k + p) * 2)
            let xv: f64 = 0.0
            mut xv = __mem_load_f32(x + p * 4)
            mut sum = sum + av * xv
            mut p = p + 1
        }
        mut r = __mem_store_f32(y + i * 4, sum)
        mut i = i + 1
    }
    mut r = 0
}

// The same product with one kernel call for every row.
fn matvec_kernel(a: i64, x: i64, y: i64, m: i64, k: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < m {
        mut r = __mem_store_f32(y + i * 4, __vec_dot_bf16_f32(a + i * k * 2, x, k))
        mut i = i + 1
    }
    mut r = 0
}

fn main(argc: i32, argv: i64) (r: i32)
{
    let mode: i64 = 0
    let rows: i64 = 0
    let cols: i64 = 0
    let passes: i64 = 0
    let a: i64 = 0
    let x: i64 = 0
    let y: i64 = 0
    let i: i64 = 0
    let total: f64 = 0.0
    if argc < 5 {
        __print_str_ln("usage: vec_bench setup|loop|kernel ROWS COLS PASSES")
        mut r = 2
    } else {
        // the first letter of the mode: s 115, l 108, k 107
        mut mode = __byte_load(__mem_load(argv + 8), 0)
        mut rows = parse_int(__mem_load(argv + 16))
        mut cols = parse_int(__mem_load(argv + 24))
        mut passes = parse_int(__mem_load(argv + 32))
        mut a = __malloc(rows * cols * 2 + 64)
        mut x = __malloc(cols * 4 + 64)
        mut y = __malloc(rows * 4 + 64)
        mut r = fill_matrix(a, rows * cols)
        mut r = fill_vector(x, cols)
        mut r = __vec_fill_f32(y, 0.0, rows)
        mut i = 0
        while i < passes {
            if mode == 108 {
                mut r = matvec_loop(a, x, y, rows, cols)
            }
            if mode == 107 {
                mut r = matvec_kernel(a, x, y, rows, cols)
            }
            mut i = i + 1
        }
        mut i = 0
        while i < rows {
            mut total = total + __mem_load_f32(y + i * 4)
            mut i = i + 1
        }
        println(__f2i(total * 1000.0))
        mut r = 0
    }
}
