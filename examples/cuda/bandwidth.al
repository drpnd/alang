// bandwidth: what the NVIDIA GPU is, and how fast its memory goes, with a
// kernel of PTX written here (lib/cuda.al).
//
//   bandwidth [MIB]        (MIB: the size of the arrays, 256 by default)
//
// It puts an array of floats onto the GPU, runs a kernel that reads it
// and writes it twice the size (y = 2 x) a few times, and a copy of the
// GPU (cuda_copy), times both with the GPU's events, and checks the
// numbers that come back.  The kernel is PTX, the GPU's assembly, which
// the driver compiles for the GPU it has; a program of CUDA C has it from
// nvcc -ptx (lib/llm/cuda_embed.sh does that for lib/llm's kernels).
//
// Build it anywhere with the DFVM assembler alone (dfvm-as --exec, for
// Linux: --target=linux), and run it on Linux with NVIDIA's driver and
// the relay of tools/cuda (bash tools/cuda/build.sh, once).

import "lib/cuda.al"
import "lib/str.al"

fn number(s: string) (n: i64) {
    mut n = 0
    for c in str_bytes(s) {
        if c >= '0' && c <= '9' { mut n = n * 10 + (c - '0') }
    }
}

// y[i] = 2 x[i] for i < n: a thread for each, blocks of 256.
fn twice_ptx() (r: string) {
    mut r = "
.version 7.0
.target sm_70
.address_size 64

.visible .entry twice(.param .u64 p_y, .param .u64 p_x, .param .u64 p_n)
{
    .reg .pred %p<2>;
    .reg .b32 %r<5>;
    .reg .f32 %f<3>;
    .reg .b64 %rd<9>;
    ld.param.u64 %rd1, [p_y];
    ld.param.u64 %rd2, [p_x];
    ld.param.u64 %rd3, [p_n];
    mov.u32 %r1, %ctaid.x;
    mov.u32 %r2, %ntid.x;
    mov.u32 %r3, %tid.x;
    mul.wide.u32 %rd4, %r1, %r2;
    cvt.u64.u32 %rd5, %r3;
    add.s64 %rd4, %rd4, %rd5;
    setp.ge.u64 %p1, %rd4, %rd3;
    @%p1 bra DONE;
    cvta.to.global.u64 %rd1, %rd1;
    cvta.to.global.u64 %rd2, %rd2;
    shl.b64 %rd6, %rd4, 2;
    add.s64 %rd7, %rd2, %rd6;
    add.s64 %rd8, %rd1, %rd6;
    ld.global.f32 %f1, [%rd7];
    add.f32 %f2, %f1, %f1;
    st.global.f32 [%rd8], %f2;
DONE:
    ret;
}
"
}

fn main(args: [string]) (r: i64) {
    mut r = 0
    let mib = 256
    if args.len > 1 { mut mib = number(args[1]) }
    if !cuda_open() {
        let e = cuda_error()
        println(format("no GPU: {e}"))
        mut r = 1
        return
    }
    let name = cuda_device_name()
    let gib = cuda_info(CUDA_MEMORY) / 1073741824
    let major = cuda_info(CUDA_MAJOR)
    let minor = cuda_info(CUDA_MINOR)
    let sms = cuda_info(CUDA_SMS)
    let bus = cuda_info(CUDA_BUS)
    let clock = cuda_info(CUDA_MEM_CLOCK)
    // two transfers a clock of the memory, the bus's bits
    let peak = clock * 2 * bus / 8 / 1000000
    println(format("{name}: {gib} GiB, compute capability {major}.{minor}, {sms} SMs, memory of {bus} bits ({peak} GB/s by its clock)"))
    let n = mib * 262144
    let xs = make([f32], n)
    for i in 0..n {
        let fi: f64 = i % 1000
        mut xs[i] = fi
    }
    let dx = cuda_alloc(n * 4)
    let dy = cuda_alloc(n * 4)
    cuda_put(dx, xs.ptr, n * 4)
    let m = cuda_module(twice_ptx())
    let k = cuda_kernel(m, "twice")
    let a = [dy, dx, n]
    cuda_launch(k, (n + 255) / 256, 1, 1, 256, 1, 1, 0, a)
    cuda_mark(0)
    for j in 0..10 {
        cuda_launch(k, (n + 255) / 256, 1, 1, 256, 1, 1, 0, a)
    }
    cuda_mark(1)
    for j in 0..10 {
        cuda_copy(dx, dy, n * 4)
    }
    cuda_mark(2)
    let tk = cuda_elapsed(0, 1)
    let tc = cuda_elapsed(1, 2)
    // each reads n floats and writes n
    let gk = 10 * 8 * n / tk
    let gc = 10 * 8 * n / tc
    println(format("y = 2 x over {mib} MiB: {gk} GB/s; a copy on the GPU: {gc} GB/s"))
    // dx is now 2 x: the kernel once more gives 4 x
    cuda_launch(k, (n + 255) / 256, 1, 1, 256, 1, 1, 0, a)
    let ys = make([f32], n)
    let ok = cuda_get(ys.ptr, dy, n * 4)
    let bad = 0
    for i in 0..n {
        if ys[i] != 4.0 * xs[i] { mut bad = bad + 1 }
    }
    if !ok || bad > 0 || !cuda_ok() {
        let e = cuda_error()
        println(format("wrong: {bad} of {n} values {e}"))
        mut r = 1
    } else {
        println("the values came back right")
    }
    cuda_close()
}
