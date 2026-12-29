// Tests of lib/cuda.al on an NVIDIA GPU: the relay starts, memory goes
// to the GPU and back (in a batch and straight from its place), kernels
// of a module of PTX run with addresses, whole numbers and f32 as
// parameters, copies and zeros keep the order of the launches, events
// time the GPU, and failures (a module that does not compile, no such
// kernel, too much memory) come back with their reasons and are cleared.
//
//   cuda_test        a line for each check, "ok N" at the end; status 1
//                    when one failed, 2 when there is no GPU here
//
// examples/cuda/tests/run.sh builds and runs it where host_has("cuda").

import "lib/cuda.al"
import "lib/str.al"

let g_failed: i64 = 0
let g_checks: i64 = 0

fn check(ok: bool, what: string) {
    mut g_checks = g_checks + 1
    if !ok {
        mut g_failed = g_failed + 1
        println(format("FAIL {what}"))
        if !cuda_ok() {
            let e = cuda_error()
            println(format("  {e}"))
        }
    }
}

// x[i] = 2 x[i] for i < n; y[i] = a x[i] + y[i] for i < n; dst[i] = i + k
// for i < n (32-bit whole numbers).
fn ptx() (r: string) {
    mut r = "
.version 7.0
.target sm_70
.address_size 64

.visible .entry twice(.param .u64 p_x, .param .u32 p_n)
{
    .reg .pred %p<2>;
    .reg .b32 %r<6>;
    .reg .f32 %f<3>;
    .reg .b64 %rd<4>;
    ld.param.u64 %rd1, [p_x];
    ld.param.u32 %r1, [p_n];
    mov.u32 %r2, %ctaid.x;
    mov.u32 %r3, %ntid.x;
    mov.u32 %r4, %tid.x;
    mad.lo.s32 %r5, %r2, %r3, %r4;
    setp.ge.u32 %p1, %r5, %r1;
    @%p1 bra DONE;
    cvta.to.global.u64 %rd1, %rd1;
    mul.wide.u32 %rd2, %r5, 4;
    add.s64 %rd3, %rd1, %rd2;
    ld.global.f32 %f1, [%rd3];
    add.f32 %f2, %f1, %f1;
    st.global.f32 [%rd3], %f2;
DONE:
    ret;
}

.visible .entry axpy(.param .u64 p_y, .param .u64 p_x, .param .f32 p_a, .param .u32 p_n)
{
    .reg .pred %p<2>;
    .reg .b32 %r<6>;
    .reg .f32 %f<5>;
    .reg .b64 %rd<7>;
    ld.param.u64 %rd1, [p_y];
    ld.param.u64 %rd2, [p_x];
    ld.param.f32 %f1, [p_a];
    ld.param.u32 %r1, [p_n];
    mov.u32 %r2, %ctaid.x;
    mov.u32 %r3, %ntid.x;
    mov.u32 %r4, %tid.x;
    mad.lo.s32 %r5, %r2, %r3, %r4;
    setp.ge.u32 %p1, %r5, %r1;
    @%p1 bra DONE2;
    cvta.to.global.u64 %rd1, %rd1;
    cvta.to.global.u64 %rd2, %rd2;
    mul.wide.u32 %rd3, %r5, 4;
    add.s64 %rd4, %rd1, %rd3;
    add.s64 %rd5, %rd2, %rd3;
    ld.global.f32 %f2, [%rd4];
    ld.global.f32 %f3, [%rd5];
    mul.rn.f32 %f4, %f1, %f3;
    add.rn.f32 %f4, %f4, %f2;
    st.global.f32 [%rd4], %f4;
DONE2:
    ret;
}

.visible .entry iota(.param .u64 p_d, .param .u32 p_n, .param .u32 p_k)
{
    .reg .pred %p<2>;
    .reg .b32 %r<8>;
    .reg .b64 %rd<4>;
    ld.param.u64 %rd1, [p_d];
    ld.param.u32 %r1, [p_n];
    ld.param.u32 %r6, [p_k];
    mov.u32 %r2, %ctaid.x;
    mov.u32 %r3, %ntid.x;
    mov.u32 %r4, %tid.x;
    mad.lo.s32 %r5, %r2, %r3, %r4;
    setp.ge.u32 %p1, %r5, %r1;
    @%p1 bra DONE3;
    cvta.to.global.u64 %rd1, %rd1;
    mul.wide.u32 %rd2, %r5, 4;
    add.s64 %rd3, %rd1, %rd2;
    add.s32 %r7, %r5, %r6;
    st.global.u32 [%rd3], %r7;
DONE3:
    ret;
}
"
}

fn main() (r: i64) {
    mut r = 0
    if !cuda_open() {
        let e = cuda_error()
        println(format("no GPU: {e}"))
        mut r = 2
        return
    }
    let name = cuda_device_name()
    let mem = cuda_info(CUDA_MEMORY) / 1048576
    let major = cuda_info(CUDA_MAJOR)
    let minor = cuda_info(CUDA_MINOR)
    let sms = cuda_info(CUDA_SMS)
    let drv = cuda_info(CUDA_DRIVER)
    println(format("gpu {name}, {mem} MiB, compute {major}.{minor}, {sms} SMs, driver {drv}"))
    check(str_len(name) > 0, "the GPU has a name")
    check(cuda_info(CUDA_MEMORY) > 0 && sms > 0 && major > 0, "the GPU's numbers")

    // a module and its kernels
    let m = cuda_module(ptx())
    check(m > 0, "the module compiles")
    let ktwice = cuda_kernel(m, "twice")
    let kaxpy = cuda_kernel(m, "axpy")
    let kiota = cuda_kernel(m, "iota")
    check(ktwice > 0 && kaxpy > 0 && kiota > 0, "the kernels are there")

    // to the GPU, a kernel, and back
    let n = 1000
    let xs = make([f32], n)
    let ys = make([f32], n)
    for i in 0..n {
        let fi: f64 = i
        mut xs[i] = fi * 0.5
        mut ys[i] = 1.0
    }
    let dx = cuda_alloc(n * 4)
    let dy = cuda_alloc(n * 4)
    check(dx != 0 && dy != 0, "memory on the GPU")
    cuda_put_f32(dx, xs)
    cuda_put_f32(dy, ys)
    let args = make([i64], 8)
    mut args[0] = dx
    mut args[1] = n
    cuda_launch(ktwice, (n + 127) / 128, 1, 1, 128, 1, 1, 0, args[..2])
    // y = 3 x + y, with x doubled first
    mut args[0] = dy
    mut args[1] = dx
    mut args[2] = cuda_f32(3.0)
    mut args[3] = n
    cuda_launch(kaxpy, (n + 255) / 256, 1, 1, 256, 1, 1, 0, args[..4])
    let back = make([f32], n)
    check(cuda_get_f32(back, dy), "the values come back")
    let same = true
    for i in 0..n {
        let fi: f64 = i
        let want: f32 = 3.0 * fi + 1.0
        if back[i] != want { mut same = false }
    }
    check(same, "twice, then 3 x + y")

    // a copy and zeros in the order of the launches
    cuda_copy(dy, dx, n * 4)
    cuda_zero(dx, 16)
    check(cuda_get_f32(back, dy), "a copy on the GPU")
    let fine = true
    for i in 0..n {
        let fi: f64 = i
        if back[i] != fi { mut fine = false }
    }
    check(fine, "the copy has the doubled x")
    check(cuda_get_f32(back[..8], dx), "zeros")
    check(back[0] == 0.0 && back[3] == 0.0 && back[4] == 4.0, "four zeros, then x")

    // many bytes: straight from their place, in pieces of the socket
    let big = 5000000
    let bs = make([i32], big)
    for i in 0..big {
        mut bs[i] = i * 7
    }
    let db = cuda_alloc(big * 4)
    cuda_put(db, bs.ptr, big * 4)
    mut args[0] = db
    mut args[1] = big
    mut args[2] = 11
    let bb = make([i32], big)
    check(cuda_get(bb.ptr, db, big * 4), "20 MB come back")
    let alike = true
    for i in 0..big {
        if bb[i] != bs[i] { mut alike = false }
    }
    check(alike, "20 MB the same")
    // a thousand launches in one batch, each over the last
    for j in 0..1000 {
        mut args[2] = j
        cuda_launch(kiota, (big + 255) / 256, 1, 1, 256, 1, 1, 0, args[..3])
    }
    check(cuda_get(bb.ptr, db, big * 4), "after 1000 launches")
    let last = true
    for i in 0..big {
        if bb[i] != i + 999 { mut last = false }
    }
    check(last, "the last launch wrote last")

    // events
    cuda_mark(0)
    for j in 0..100 {
        mut args[2] = j
        cuda_launch(kiota, (big + 255) / 256, 1, 1, 256, 1, 1, 0, args[..3])
    }
    cuda_mark(1)
    let ns = cuda_elapsed(0, 1)
    check(ns > 0, "the GPU's time")
    let gbs = 100 * big * 4 / ns
    println(format("100 launches over 20 MB: {ns} ns on the GPU ({gbs} GB/s)"))
    check(cuda_sync(), "sync")

    // failures and their reasons
    let bad = cuda_module(".version 7.0\n.target sm_70\n.address_size 64\n.visible .entry broken() { this is no PTX; }\n")
    check(bad == 0 && !cuda_ok(), "a module that does not compile fails")
    let why = cuda_error()
    println(format("  (the driver says: {why})"))
    cuda_clear()
    check(cuda_ok(), "cleared")
    let none = cuda_kernel(m, "no_such_kernel")
    check(none == 0 && !cuda_ok(), "no such kernel")
    cuda_clear()
    let huge = cuda_alloc(1 << 50)
    check(huge == 0 && !cuda_ok(), "too much memory")
    let why2 = cuda_error()
    println(format("  ({why2})"))
    cuda_clear()
    // after a failure, the next commands are left out until cleared
    let gone = cuda_alloc(1 << 50)
    let after = cuda_alloc(64)
    check(after == 0, "nothing after a failure")
    cuda_clear()
    let again = cuda_alloc(64)
    check(again != 0, "commands after cuda_clear")
    cuda_free(again)
    cuda_free(dx)
    cuda_free(dy)
    cuda_free(db)
    check(cuda_sync(), "freed")
    cuda_close()
    if g_failed > 0 {
        println(format("{g_failed} of {g_checks} checks failed"))
        mut r = 1
    } else {
        println(format("ok {g_checks}"))
    }
}
