// The vector kernels of the DFVM assembler for aarch64 (NEON).
//
// selfhost/dfvm_vk_embed.sh assembles this file and writes the bytes of
// every routine into selfhost/dfvm_as.al (the function vk_text there).
// The assembler copies a routine to the end of a program that calls the
// kernel.  dfvm/ASSEMBLY.md, "Vector kernels", describes the builtins,
// and dfvm_vk_x64.S the order of summation that defines their results.
//
// A routine is in the section .vk.ID.0, where ID is the number of the
// routine (vk_id in dfvm_as.al).  It must not refer to anything outside
// of itself.
//
// Arguments are in x0 to x4, in the order of the DFVM arguments.  A float
// argument is the 64 bits of a double in its register.  The result is in
// x0.  A routine uses x9 to x14 (the scratch registers of the machine
// code), v0 to v7 and v16 to v31; it uses no stack and leaves x18 alone,
// as all code for macOS must.

.macro ZERO8
    movi v0.4s, #0
    movi v1.4s, #0
    movi v2.4s, #0
    movi v3.4s, #0
    movi v4.4s, #0
    movi v5.4s, #0
    movi v6.4s, #0
    movi v7.4s, #0
.endm

// fold v0..v7 (32 partial sums) into s0
.macro FOLD_ADD
    fadd v0.4s, v0.4s, v4.4s
    fadd v1.4s, v1.4s, v5.4s
    fadd v2.4s, v2.4s, v6.4s
    fadd v3.4s, v3.4s, v7.4s
    fadd v0.4s, v0.4s, v2.4s
    fadd v1.4s, v1.4s, v3.4s
    fadd v0.4s, v0.4s, v1.4s
    ext  v1.16b, v0.16b, v0.16b, #8
    fadd v0.4s, v0.4s, v1.4s
    faddp s0, v0.2s
.endm

.macro ADD8
    fadd v0.4s, v0.4s, v16.4s
    fadd v1.4s, v1.4s, v17.4s
    fadd v2.4s, v2.4s, v18.4s
    fadd v3.4s, v3.4s, v19.4s
    fadd v4.4s, v4.4s, v20.4s
    fadd v5.4s, v5.4s, v21.4s
    fadd v6.4s, v6.4s, v22.4s
    fadd v7.4s, v7.4s, v23.4s
.endm

// vec_dot_f32(a, b, n)
    .section .vk.0.0, "ax"
    .globl vec_dot_f32_neon
vec_dot_f32_neon:
    ZERO8
    cmp x2, #0
    b.le 9f
    lsr x9, x2, #5
    cbz x9, 2f
1:
    ldp q16, q17, [x0]
    ldp q18, q19, [x0, #32]
    ldp q20, q21, [x0, #64]
    ldp q22, q23, [x0, #96]
    ldp q24, q25, [x1]
    ldp q26, q27, [x1, #32]
    ldp q28, q29, [x1, #64]
    ldp q30, q31, [x1, #96]
    fmul v16.4s, v16.4s, v24.4s
    fmul v17.4s, v17.4s, v25.4s
    fmul v18.4s, v18.4s, v26.4s
    fmul v19.4s, v19.4s, v27.4s
    fmul v20.4s, v20.4s, v28.4s
    fmul v21.4s, v21.4s, v29.4s
    fmul v22.4s, v22.4s, v30.4s
    fmul v23.4s, v23.4s, v31.4s
    ADD8
    add x0, x0, #128
    add x1, x1, #128
    subs x9, x9, #1
    b.ne 1b
2:
    FOLD_ADD
    ands x2, x2, #31
    b.eq 9f
3:
    ldr s1, [x0], #4
    ldr s2, [x1], #4
    fmul s1, s1, s2
    fadd s0, s0, s1
    subs x2, x2, #1
    b.ne 3b
9:
    fcvt d0, s0
    fmov x0, d0
    ret

// The dot product of the bf16 values at W with the f32 values at X, N of
// each, in s0 (and the low float of v0).  Changes W, X, N, x9, x10,
// v0 to v7 and v16 to v31.  Jumps to the label 9 behind it.
.macro DOT_BF16 w, x, n
    ZERO8
    cmp \n, #0
    b.le 9f
    lsr x9, \n, #5
    cbz x9, 2f
1:
    ldp q24, q25, [\w]
    ldp q26, q27, [\w, #32]
    shll  v16.4s, v24.4h, #16
    shll2 v17.4s, v24.8h, #16
    shll  v18.4s, v25.4h, #16
    shll2 v19.4s, v25.8h, #16
    shll  v20.4s, v26.4h, #16
    shll2 v21.4s, v26.8h, #16
    shll  v22.4s, v27.4h, #16
    shll2 v23.4s, v27.8h, #16
    ldp q24, q25, [\x]
    ldp q26, q27, [\x, #32]
    ldp q28, q29, [\x, #64]
    ldp q30, q31, [\x, #96]
    fmul v16.4s, v16.4s, v24.4s
    fmul v17.4s, v17.4s, v25.4s
    fmul v18.4s, v18.4s, v26.4s
    fmul v19.4s, v19.4s, v27.4s
    fmul v20.4s, v20.4s, v28.4s
    fmul v21.4s, v21.4s, v29.4s
    fmul v22.4s, v22.4s, v30.4s
    fmul v23.4s, v23.4s, v31.4s
    ADD8
    add \w, \w, #64
    add \x, \x, #128
    subs x9, x9, #1
    b.ne 1b
2:
    FOLD_ADD
    ands \n, \n, #31
    b.eq 9f
3:
    ldrh w10, [\w], #2
    lsl w10, w10, #16
    fmov s1, w10
    ldr s2, [\x], #4
    fmul s1, s1, s2
    fadd s0, s0, s1
    subs \n, \n, #1
    b.ne 3b
.endm

// vec_dot_bf16_f32(w, x, n)
    .section .vk.1.0, "ax"
    .globl vec_dot_bf16_f32_neon
vec_dot_bf16_f32_neon:
    DOT_BF16 x0, x1, x2
9:
    fcvt d0, s0
    fmov x0, d0
    ret

// vec_sum_f32(a, n)
    .section .vk.2.0, "ax"
    .globl vec_sum_f32_neon
vec_sum_f32_neon:
    ZERO8
    cmp x1, #0
    b.le 9f
    lsr x9, x1, #5
    cbz x9, 2f
1:
    ldp q16, q17, [x0]
    ldp q18, q19, [x0, #32]
    ldp q20, q21, [x0, #64]
    ldp q22, q23, [x0, #96]
    ADD8
    add x0, x0, #128
    subs x9, x9, #1
    b.ne 1b
2:
    FOLD_ADD
    ands x1, x1, #31
    b.eq 9f
3:
    ldr s1, [x0], #4
    fadd s0, s0, s1
    subs x1, x1, #1
    b.ne 3b
9:
    fcvt d0, s0
    fmov x0, d0
    ret

// "Replace when greater": acc = (element > acc) ? element : acc
.macro GREATER acc elem
    fcmgt v24.4s, \elem\().4s, \acc\().4s
    bit \acc\().16b, \elem\().16b, v24.16b
.endm

// the maximum of a[0..n) in s0; keeps x0 and x1, uses x9 and x10
.macro MAX_BODY
    mov w10, #0xff800000
    dup v0.4s, w10
    mov v1.16b, v0.16b
    mov v2.16b, v0.16b
    mov v3.16b, v0.16b
    mov v4.16b, v0.16b
    mov v5.16b, v0.16b
    mov v6.16b, v0.16b
    mov v7.16b, v0.16b
    cmp x1, #0
    b.le 9f
    mov x10, x0
    lsr x9, x1, #5
    cbz x9, 2f
1:
    ldp q16, q17, [x10]
    ldp q18, q19, [x10, #32]
    ldp q20, q21, [x10, #64]
    ldp q22, q23, [x10, #96]
    GREATER v0, v16
    GREATER v1, v17
    GREATER v2, v18
    GREATER v3, v19
    GREATER v4, v20
    GREATER v5, v21
    GREATER v6, v22
    GREATER v7, v23
    add x10, x10, #128
    subs x9, x9, #1
    b.ne 1b
2:
    GREATER v0, v4
    GREATER v1, v5
    GREATER v2, v6
    GREATER v3, v7
    GREATER v0, v2
    GREATER v1, v3
    GREATER v0, v1
    ext v1.16b, v0.16b, v0.16b, #8
    GREATER v0, v1
    mov s1, v0.s[1]
    fcmgt s24, s1, s0
    bit v0.16b, v1.16b, v24.16b
    ands x9, x1, #31
    b.eq 9f
3:
    ldr s1, [x10], #4
    fcmgt s24, s1, s0
    bit v0.16b, v1.16b, v24.16b
    subs x9, x9, #1
    b.ne 3b
9:
.endm

// vec_max_f32(a, n)
    .section .vk.3.0, "ax"
    .globl vec_max_f32_neon
vec_max_f32_neon:
    MAX_BODY
    fcvt d0, s0
    fmov x0, d0
    ret

// vec_argmax_f32(a, n)
    .section .vk.4.0, "ax"
    .globl vec_argmax_f32_neon
vec_argmax_f32_neon:
    MAX_BODY
    mov x10, #0
    cmp x1, #0
    b.le 5f
4:
    ldr s1, [x0, x10, lsl #2]
    fcmp s0, s1
    b.eq 7f
    add x10, x10, #1
    cmp x10, x1
    b.lt 4b
5:
    mov x10, #-1
7:
    mov x0, x10
    ret

// vec_add_f32 / vec_sub_f32 / vec_mul_f32 (dst, a, b, n)
.macro BINOP id name op
    .section .vk.\id\().0, "ax"
    .globl vec_\name\()_f32_neon
vec_\name\()_f32_neon:
    cmp x3, #0
    b.le 9f
    lsr x9, x3, #2
    cbz x9, 2f
1:
    ldr q0, [x1], #16
    ldr q1, [x2], #16
    \op v0.4s, v0.4s, v1.4s
    str q0, [x0], #16
    subs x9, x9, #1
    b.ne 1b
2:
    ands x3, x3, #3
    b.eq 9f
3:
    ldr s0, [x1], #4
    ldr s1, [x2], #4
    \op s0, s0, s1
    str s0, [x0], #4
    subs x3, x3, #1
    b.ne 3b
9:
    mov x0, #0
    ret
.endm

    BINOP 5, add, fadd
    BINOP 6, sub, fsub
    BINOP 7, mul, fmul

// vec_scale_f32(dst, a, s, n)
    .section .vk.8.0, "ax"
    .globl vec_scale_f32_neon
vec_scale_f32_neon:
    fmov d2, x2
    fcvt s2, d2
    dup v2.4s, v2.s[0]
    cmp x3, #0
    b.le 9f
    lsr x9, x3, #2
    cbz x9, 2f
1:
    ldr q0, [x1], #16
    fmul v0.4s, v0.4s, v2.4s
    str q0, [x0], #16
    subs x9, x9, #1
    b.ne 1b
2:
    ands x3, x3, #3
    b.eq 9f
3:
    ldr s0, [x1], #4
    fmul s0, s0, s2
    str s0, [x0], #4
    subs x3, x3, #1
    b.ne 3b
9:
    mov x0, #0
    ret

// vec_axpy_f32(y, s, x, n)
    .section .vk.9.0, "ax"
    .globl vec_axpy_f32_neon
vec_axpy_f32_neon:
    fmov d2, x1
    fcvt s2, d2
    dup v2.4s, v2.s[0]
    cmp x3, #0
    b.le 9f
    lsr x9, x3, #2
    cbz x9, 2f
1:
    ldr q0, [x2], #16
    ldr q1, [x0]
    fmul v0.4s, v0.4s, v2.4s
    fadd v0.4s, v0.4s, v1.4s
    str q0, [x0], #16
    subs x9, x9, #1
    b.ne 1b
2:
    ands x3, x3, #3
    b.eq 9f
3:
    ldr s0, [x2], #4
    ldr s1, [x0]
    fmul s0, s0, s2
    fadd s0, s0, s1
    str s0, [x0], #4
    subs x3, x3, #1
    b.ne 3b
9:
    mov x0, #0
    ret

// vec_sqrt_f32(dst, a, n)
    .section .vk.10.0, "ax"
    .globl vec_sqrt_f32_neon
vec_sqrt_f32_neon:
    cmp x2, #0
    b.le 9f
    lsr x9, x2, #2
    cbz x9, 2f
1:
    ldr q0, [x1], #16
    fsqrt v0.4s, v0.4s
    str q0, [x0], #16
    subs x9, x9, #1
    b.ne 1b
2:
    ands x2, x2, #3
    b.eq 9f
3:
    ldr s0, [x1], #4
    fsqrt s0, s0
    str s0, [x0], #4
    subs x2, x2, #1
    b.ne 3b
9:
    mov x0, #0
    ret

// vec_bf16_to_f32(dst, src, n)
    .section .vk.11.0, "ax"
    .globl vec_bf16_to_f32_neon
vec_bf16_to_f32_neon:
    cmp x2, #0
    b.le 9f
    lsr x9, x2, #2
    cbz x9, 2f
1:
    ldr d0, [x1], #8
    shll v0.4s, v0.4h, #16
    str q0, [x0], #16
    subs x9, x9, #1
    b.ne 1b
2:
    ands x2, x2, #3
    b.eq 9f
3:
    ldrh w10, [x1], #2
    lsl w10, w10, #16
    str w10, [x0], #4
    subs x2, x2, #1
    b.ne 3b
9:
    mov x0, #0
    ret

// vec_fill_f32(dst, s, n)
    .section .vk.12.0, "ax"
    .globl vec_fill_f32_neon
vec_fill_f32_neon:
    fmov d0, x1
    fcvt s0, d0
    dup v0.4s, v0.s[0]
    cmp x2, #0
    b.le 9f
    lsr x9, x2, #2
    cbz x9, 2f
1:
    str q0, [x0], #16
    subs x9, x9, #1
    b.ne 1b
2:
    ands x2, x2, #3
    b.eq 9f
3:
    str s0, [x0], #4
    subs x2, x2, #1
    b.ne 3b
9:
    mov x0, #0
    ret

// vec_matvec_bf16_f32(dst, w, x, rows, cols): dst[r] is the dot product
// of row r of w (cols bf16 values, the rows one after another) with x,
// the same as vec_dot_bf16_f32 gives
    .section .vk.14.0, "ax"
    .globl vec_matvec_bf16_f32_neon
vec_matvec_bf16_f32_neon:
    cmp x3, #0
    b.le 8f
5:
    mov x11, x2
    mov x12, x4
    DOT_BF16 x1, x11, x12
9:
    str s0, [x0], #4
    subs x3, x3, #1
    b.ne 5b
8:
    mov x0, #0
    ret

// ------------------------------------------- exp, tanh and GELU
//
// dfvm_vk_x64.s gives the steps of each function; they are the same here,
// on four floats at a time.  x9 points at the constants (POOL), each one
// four times.

.macro POOL
    .float -87.0, -87.0, -87.0, -87.0                   // 0    LO
    .float 88.0, 88.0, 88.0, 88.0                       // 16   HI
    .word 0x3FB8AA3B, 0x3FB8AA3B, 0x3FB8AA3B, 0x3FB8AA3B // 32 LOG2E
    .float 0.693359375, 0.693359375, 0.693359375, 0.693359375 // 48 C1
    .float -2.12194440e-4, -2.12194440e-4, -2.12194440e-4, -2.12194440e-4 // 64 C2
    .float 1.9875691500E-4, 1.9875691500E-4, 1.9875691500E-4, 1.9875691500E-4 // 80 P0
    .float 1.3981999507E-3, 1.3981999507E-3, 1.3981999507E-3, 1.3981999507E-3 // 96 P1
    .float 8.3334519073E-3, 8.3334519073E-3, 8.3334519073E-3, 8.3334519073E-3 // 112 P2
    .float 4.1665795894E-2, 4.1665795894E-2, 4.1665795894E-2, 4.1665795894E-2 // 128 P3
    .float 1.6666665459E-1, 1.6666665459E-1, 1.6666665459E-1, 1.6666665459E-1 // 144 P4
    .float 5.0000001201E-1, 5.0000001201E-1, 5.0000001201E-1, 5.0000001201E-1 // 160 P5
    .float 1.0, 1.0, 1.0, 1.0                           // 176  ONE
    .word 127, 127, 127, 127                            // 192  I127
    .float -5.70498872745E-3, -5.70498872745E-3, -5.70498872745E-3, -5.70498872745E-3 // 208 Q0
    .float 2.06390887954E-2, 2.06390887954E-2, 2.06390887954E-2, 2.06390887954E-2 // 224 Q1
    .float -5.37397155531E-2, -5.37397155531E-2, -5.37397155531E-2, -5.37397155531E-2 // 240 Q2
    .float 1.33314422036E-1, 1.33314422036E-1, 1.33314422036E-1, 1.33314422036E-1 // 256 Q3
    .float -3.33332819422E-1, -3.33332819422E-1, -3.33332819422E-1, -3.33332819422E-1 // 272 Q4
    .float 0.625, 0.625, 0.625, 0.625                   // 288  SMALL
    .float 10.0, 10.0, 10.0, 10.0                       // 304  TEN
    .float 2.0, 2.0, 2.0, 2.0                           // 320  TWO
    .word 0x7FFFFFFF, 0x7FFFFFFF, 0x7FFFFFFF, 0x7FFFFFFF // 336 ABS
    .float 0.044715, 0.044715, 0.044715, 0.044715       // 352  G1
    .word 0x3F4C422A, 0x3F4C422A, 0x3F4C422A, 0x3F4C422A // 368 S2PI
    .float 0.5, 0.5, 0.5, 0.5                           // 384  HALF
.endm

// exp of the four floats in X, into X; changes T1 to T5.  CLAMP 0 leaves
// out the clamp to [-87, 88] for X that are inside already.
.macro EXP4 x, t1, t2, t3, t4, t5, clamp
    .if \clamp
    ldr q\t1, [x9, #0]
    fmax v\x\().4s, v\x\().4s, v\t1\().4s
    ldr q\t1, [x9, #16]
    fmin v\x\().4s, v\x\().4s, v\t1\().4s
    .endif
    ldr q\t1, [x9, #32]
    fmul v\t1\().4s, v\x\().4s, v\t1\().4s
    fcvtns v\t2\().4s, v\t1\().4s
    scvtf v\t1\().4s, v\t2\().4s
    ldr q\t3, [x9, #48]
    fmul v\t3\().4s, v\t1\().4s, v\t3\().4s
    fsub v\x\().4s, v\x\().4s, v\t3\().4s
    ldr q\t3, [x9, #64]
    fmul v\t3\().4s, v\t1\().4s, v\t3\().4s
    fsub v\x\().4s, v\x\().4s, v\t3\().4s
    fmul v\t4\().4s, v\x\().4s, v\x\().4s
    ldr q\t5, [x9, #80]
    .irp off, 96, 112, 128, 144, 160
    fmul v\t5\().4s, v\t5\().4s, v\x\().4s
    ldr q\t3, [x9, #\off]
    fadd v\t5\().4s, v\t5\().4s, v\t3\().4s
    .endr
    fmul v\t5\().4s, v\t5\().4s, v\t4\().4s
    fadd v\t5\().4s, v\t5\().4s, v\x\().4s
    ldr q\t3, [x9, #176]
    fadd v\t5\().4s, v\t5\().4s, v\t3\().4s
    ldr q\t3, [x9, #192]
    add v\t2\().4s, v\t2\().4s, v\t3\().4s
    shl v\t2\().4s, v\t2\().4s, #23
    fmul v\x\().4s, v\t5\().4s, v\t2\().4s
.endm

// tanh of the four floats in v0, into v0; changes v1 to v7, v16, v17
.macro TANH4
    mov v17.16b, v0.16b
    ldr q1, [x9, #336]
    and v6.16b, v0.16b, v1.16b
    fmul v2.4s, v0.4s, v0.4s
    ldr q7, [x9, #208]
    .irp off, 224, 240, 256, 272
    fmul v7.4s, v7.4s, v2.4s
    ldr q3, [x9, #\off]
    fadd v7.4s, v7.4s, v3.4s
    .endr
    fmul v7.4s, v7.4s, v2.4s
    fmul v7.4s, v7.4s, v0.4s
    fadd v7.4s, v7.4s, v0.4s
    ldr q1, [x9, #304]
    fmin v16.4s, v6.4s, v1.4s
    fadd v16.4s, v16.4s, v16.4s
    EXP4 16, 1, 2, 3, 4, 5, 0
    ldr q1, [x9, #176]
    fadd v16.4s, v16.4s, v1.4s
    ldr q2, [x9, #320]
    fdiv v16.4s, v2.4s, v16.4s
    fsub v16.4s, v1.4s, v16.4s
    ldr q3, [x9, #336]
    bic v4.16b, v17.16b, v3.16b
    orr v16.16b, v16.16b, v4.16b
    ldr q5, [x9, #288]
    fcmgt v5.4s, v5.4s, v6.4s
    bsl v5.16b, v7.16b, v16.16b
    mov v0.16b, v5.16b
.endm

// GELU (tanh form) of the four floats in v0, into v0; changes v1 to v7,
// v16 to v18
.macro GELU4
    mov v18.16b, v0.16b
    fmul v1.4s, v0.4s, v0.4s
    fmul v1.4s, v1.4s, v0.4s
    ldr q2, [x9, #352]
    fmul v1.4s, v1.4s, v2.4s
    fadd v1.4s, v0.4s, v1.4s
    ldr q2, [x9, #368]
    fmul v0.4s, v1.4s, v2.4s
    TANH4
    ldr q1, [x9, #176]
    fadd v0.4s, v0.4s, v1.4s
    ldr q2, [x9, #384]
    fmul v2.4s, v18.4s, v2.4s
    fmul v0.4s, v2.4s, v0.4s
.endm

.macro EXP4_V0
    EXP4 0, 1, 2, 3, 4, 5, 1
.endm

// dst[i] = f(a[i]) for i < n: four at a time, then one at a time in the
// lowest of four lanes
.macro MAP id name body
    .section .vk.\id\().0, "ax"
    .globl vec_\name\()_f32_neon
vec_\name\()_f32_neon:
    adr x9, 7f
    cmp x2, #0
    b.le 9f
    lsr x10, x2, #2
    cbz x10, 2f
1:
    ldr q0, [x1], #16
    \body
    str q0, [x0], #16
    subs x10, x10, #1
    b.ne 1b
2:
    ands x2, x2, #3
    b.eq 9f
3:
    ldr s0, [x1], #4
    \body
    str s0, [x0], #4
    subs x2, x2, #1
    b.ne 3b
9:
    mov x0, #0
    ret
7:
    POOL
.endm

    MAP 15, exp, EXP4_V0
    MAP 16, tanh, TANH4
    MAP 17, gelu_tanh, GELU4

// ------------------------------------------------ 8-bit vectors (q8)
//
// A q8 vector of n values is nb = (n + 31) / 32 scales (f32) followed by
// n signed bytes; value i is byte i times the scale of its block i / 32.
// dfvm_vk_x64.s gives the steps of the quantization and of the dot
// product; they are the same here.

// The bytes of the 32 floats in v16 .. v23, divided by the scale in s6
// (not 0), rounded to the nearest whole number (ties to even) and kept
// within -127 .. 127, into v16 (bytes 0 to 15) and v20 (16 to 31).  v4
// holds 127 and v5 -127 in every lane.
.macro Q8_ROUND v
    fdiv \v\().4s, \v\().4s, v6.4s
    fcvtns \v\().4s, \v\().4s
    smin \v\().4s, \v\().4s, v4.4s
    smax \v\().4s, \v\().4s, v5.4s
.endm

.macro Q8_BYTES32
    dup v6.4s, v6.s[0]
    Q8_ROUND v16
    Q8_ROUND v17
    Q8_ROUND v18
    Q8_ROUND v19
    Q8_ROUND v20
    Q8_ROUND v21
    Q8_ROUND v22
    Q8_ROUND v23
    xtn v16.4h, v16.4s
    xtn2 v16.8h, v17.4s
    xtn v18.4h, v18.4s
    xtn2 v18.8h, v19.4s
    xtn v20.4h, v20.4s
    xtn2 v20.8h, v21.4s
    xtn v22.4h, v22.4s
    xtn2 v22.8h, v23.4s
    xtn v16.8b, v16.8h
    xtn2 v16.16b, v18.8h
    xtn v20.8b, v20.8h
    xtn2 v20.16b, v22.8h
.endm

// LOAD32 puts the next 32 values at x1 into v16 .. v23 as floats and
// moves x1 behind them; LOAD1 puts the next one into s16.
.macro LOAD32_F32
    ld1 {v16.4s, v17.4s, v18.4s, v19.4s}, [x1], #64
    ld1 {v20.4s, v21.4s, v22.4s, v23.4s}, [x1], #64
.endm

.macro LOAD1_F32
    ldr s16, [x11], #4
.endm

.macro LOAD32_BF16
    ld1 {v24.8h, v25.8h, v26.8h, v27.8h}, [x1], #64
    shll v16.4s, v24.4h, #16
    shll2 v17.4s, v24.8h, #16
    shll v18.4s, v25.4h, #16
    shll2 v19.4s, v25.8h, #16
    shll v20.4s, v26.4h, #16
    shll2 v21.4s, v26.8h, #16
    shll v22.4s, v27.4h, #16
    shll2 v23.4s, v27.8h, #16
.endm

.macro LOAD1_BF16
    ldrh w13, [x11], #2
    lsl w13, w13, #16
    fmov s16, w13
.endm

// vec_f32_to_q8(dst, src, n) and vec_bf16_to_q8(dst, src, n): the q8
// vector of the n values at src.  x0 goes over the scales, x10 over the
// bytes.
.macro TO_Q8 id name load32 load1 size
    .section .vk.\id\().0, "ax"
    .globl vec_\name\()_to_q8_neon
vec_\name\()_to_q8_neon:
    cmp x2, #0
    b.le 9f
    add x9, x2, #31
    lsr x9, x9, #5
    add x10, x0, x9, lsl #2
    movz w9, #0x42FE, lsl #16          // 127.0
    fmov s7, w9
    movi v4.4s, #127
    mvni v5.4s, #126                   // -127
1:
    cmp x2, #32
    b.lt 5f
    \load32
    fabs v16.4s, v16.4s
    fabs v17.4s, v17.4s
    fabs v18.4s, v18.4s
    fabs v19.4s, v19.4s
    fabs v20.4s, v20.4s
    fabs v21.4s, v21.4s
    fabs v22.4s, v22.4s
    fabs v23.4s, v23.4s
    // the largest magnitude: the abs values went into v16 .. v23, so
    // load the values once more below
    fmax v24.4s, v16.4s, v17.4s
    fmax v26.4s, v18.4s, v19.4s
    fmax v28.4s, v20.4s, v21.4s
    fmax v30.4s, v22.4s, v23.4s
    fmax v24.4s, v24.4s, v26.4s
    fmax v28.4s, v28.4s, v30.4s
    fmax v24.4s, v24.4s, v28.4s
    fmaxv s24, v24.4s
    fdiv s6, s24, s7
    str s6, [x0], #4
    sub x1, x1, #(32 * \size)
    \load32
    fcmp s6, #0.0
    b.eq 3f
    Q8_BYTES32
    stp q16, q20, [x10], #32
    sub x2, x2, #32
    b 1b
3:
    movi v16.16b, #0
    stp q16, q16, [x10], #32
    sub x2, x2, #32
    b 1b
5:
    // the last block, of fewer than 32 values
    cbz x2, 9f
    mov x11, x1
    mov x12, x2
    movi d24, #0
6:
    \load1
    fabs s16, s16
    fmax s24, s24, s16
    subs x12, x12, #1
    b.ne 6b
    fdiv s6, s24, s7
    str s6, [x0], #4
    fcmp s6, #0.0
    b.eq 8f
    mov x11, x1
7:
    \load1
    fdiv s16, s16, s6
    fcvtns w12, s16
    mov w13, #127
    cmp w12, w13
    csel w12, w13, w12, gt
    mov w13, #-127
    cmp w12, w13
    csel w12, w13, w12, lt
    strb w12, [x10], #1
    subs x2, x2, #1
    b.ne 7b
    b 9f
8:
    strb wzr, [x10], #1
    subs x2, x2, #1
    b.ne 8b
9:
    mov x0, #0
    ret
.endm

    TO_Q8 18, f32, LOAD32_F32, LOAD1_F32, 4
    TO_Q8 19, bf16, LOAD32_BF16, LOAD1_BF16, 2

// The 4 sums of 8 products of the block of 32 bytes at x12 with the one
// at x14 into v\d (exact whole numbers of 4 bytes; their sum is the dot
// product of the block); moves x12 and x14 behind the blocks.  Uses v24
// to v28.
.macro BLOCK_SUMS d
    ldp q24, q25, [x12], #32
    ldp q26, q27, [x14], #32
    smull v28.8h, v24.8b, v26.8b
    saddlp v\d\().4s, v28.8h
    smull2 v28.8h, v24.16b, v26.16b
    sadalp v\d\().4s, v28.8h
    smull v28.8h, v25.8b, v27.8b
    sadalp v\d\().4s, v28.8h
    smull2 v28.8h, v25.16b, v27.16b
    sadalp v\d\().4s, v28.8h
.endm

// vec_matvec_q8(dst, w, x, rows, cols): dst[r] is the dot product of the
// q8 vector of cols values at row r of w (the rows one after another,
// 4 nb + cols bytes each) with the q8 vector x.  Per row x11 goes over
// the scales of the row and x13 over those of x, x12 over the bytes of
// the row and x14 over those of x; x9 holds 4 nb.
    .section .vk.20.0, "ax"
    .globl vec_matvec_q8_neon
vec_matvec_q8_neon:
    cmp x3, #0
    b.le 9f
    cmp x4, #0
    csel x4, xzr, x4, lt
4:
    add x9, x4, #31
    lsr x9, x9, #5
    lsl x9, x9, #2
    mov x11, x1
    add x12, x1, x9
    mov x13, x2
    add x14, x2, x9
    movi v0.4s, #0
    movi v1.4s, #0
    // groups of 8 blocks: block j's term goes to the partial sum j mod 8
    lsr x10, x4, #8
    cbz x10, 2f
1:
    BLOCK_SUMS 16
    BLOCK_SUMS 17
    BLOCK_SUMS 18
    BLOCK_SUMS 19
    BLOCK_SUMS 20
    BLOCK_SUMS 21
    BLOCK_SUMS 22
    BLOCK_SUMS 23
    addp v16.4s, v16.4s, v17.4s
    addp v18.4s, v18.4s, v19.4s
    addp v20.4s, v20.4s, v21.4s
    addp v22.4s, v22.4s, v23.4s
    addp v16.4s, v16.4s, v18.4s
    addp v20.4s, v20.4s, v22.4s
    scvtf v16.4s, v16.4s
    scvtf v20.4s, v20.4s
    ldp q24, q25, [x11], #32
    ldp q26, q27, [x13], #32
    fmul v24.4s, v24.4s, v26.4s
    fmul v25.4s, v25.4s, v27.4s
    fmul v16.4s, v16.4s, v24.4s
    fmul v20.4s, v20.4s, v25.4s
    fadd v0.4s, v0.4s, v16.4s
    fadd v1.4s, v1.4s, v20.4s
    subs x10, x10, #1
    b.ne 1b
2:
    // fold the 8 partial sums: j gets j + 4, then j + 2, then j + 1
    fadd v0.4s, v0.4s, v1.4s
    ext v1.16b, v0.16b, v0.16b, #8
    fadd v0.4s, v0.4s, v1.4s
    faddp s0, v0.2s
    // the whole blocks that are left, one by one
    ubfx x10, x4, #5, #3
    cbz x10, 5f
3:
    BLOCK_SUMS 16
    addv s16, v16.4s
    scvtf s16, s16
    ldr s24, [x11], #4
    ldr s26, [x13], #4
    fmul s24, s24, s26
    fmul s16, s16, s24
    fadd s0, s0, s16
    subs x10, x10, #1
    b.ne 3b
5:
    // the last block, of fewer than 32 values: x9 and x11 to x14 serve
    // for the bytes now (x9 is 4 nb again for the next row)
    ands x10, x4, #31
    b.eq 7f
    ldr s24, [x11]
    ldr s26, [x13]
    mov x11, #0
6:
    ldrsb x13, [x12], #1
    ldrsb x9, [x14], #1
    madd x11, x13, x9, x11
    subs x10, x10, #1
    b.ne 6b
    scvtf s16, w11
    fmul s24, s24, s26
    fmul s16, s16, s24
    fadd s0, s0, s16
7:
    str s0, [x0], #4
    // the next row starts behind the bytes of this one
    mov x1, x12
    subs x3, x3, #1
    b.ne 4b
9:
    mov x0, #0
    ret

// ------------------------------------- 8-bit vectors of 256 values (q8k)
//
// dfvm_vk_x64.s describes q8k vectors and the steps of vec_f32_to_q8k
// and vec_matvec_q4k; they are the same here.

// vec_f32_to_q8k(dst, src, n): x0 goes over the blocks, x1 over the
// values, x2 counts the blocks, x11 goes over the sums of a block.
    .section .vk.21.0, "ax"
    .globl vec_f32_to_q8k_neon
vec_f32_to_q8k_neon:
    cmp x2, #0
    b.le 9f
    lsr x2, x2, #8
    cbz x2, 9f
    movz w9, #0x42FE, lsl #16          // 127.0
    fmov s7, w9
    movi v4.4s, #127
    mvni v5.4s, #126                   // -127
1:
    // the largest magnitude of the 256 values
    movi v29.4s, #0
    mov x10, #8
2:
    LOAD32_F32
    fabs v16.4s, v16.4s
    fabs v17.4s, v17.4s
    fabs v18.4s, v18.4s
    fabs v19.4s, v19.4s
    fabs v20.4s, v20.4s
    fabs v21.4s, v21.4s
    fabs v22.4s, v22.4s
    fabs v23.4s, v23.4s
    fmax v24.4s, v16.4s, v17.4s
    fmax v26.4s, v18.4s, v19.4s
    fmax v28.4s, v20.4s, v21.4s
    fmax v30.4s, v22.4s, v23.4s
    fmax v24.4s, v24.4s, v26.4s
    fmax v28.4s, v28.4s, v30.4s
    fmax v24.4s, v24.4s, v28.4s
    fmax v29.4s, v29.4s, v24.4s
    subs x10, x10, #1
    b.ne 2b
    fmaxv s24, v29.4s
    fdiv s6, s24, s7
    str s6, [x0, #288]
    str wzr, [x0, #292]
    str xzr, [x0, #296]
    sub x1, x1, #1024
    add x11, x0, #256
    fcmp s6, #0.0
    b.eq 4f
    mov x10, #8
3:
    LOAD32_F32
    Q8_BYTES32
    stp q16, q20, [x0], #32
    saddlv h24, v16.16b
    saddlv h25, v20.16b
    str h24, [x11], #2
    str h25, [x11], #2
    subs x10, x10, #1
    b.ne 3b
    // behind the sums, the scale and the 12 bytes
    add x0, x0, #48
    b 5f
4:
    // every value 0: the bytes and the sums 0
    movi v16.16b, #0
    mov x10, #9
6:
    stp q16, q16, [x0], #32
    subs x10, x10, #1
    b.ne 6b
    add x0, x0, #16
    add x1, x1, #1024
5:
    subs x2, x2, #1
    b.ne 1b
9:
    mov x0, #0
    ret

// The parts 2 \c and 2 \c + 1 of the Q4_K block at x1 with the q8k block
// at x10, times their scales (lanes \la and \lb of \sc), added into the
// lanes of v0.  v31 holds 0x0F in every byte.  Every halfword of v1 and
// v2 sums 4 products (at most 7680 in magnitude).
.macro Q4K_PARTS c sc la lb
    ldp q21, q22, [x1, #(16 + 32 * \c)]
    and v23.16b, v21.16b, v31.16b
    and v24.16b, v22.16b, v31.16b
    ushr v25.16b, v21.16b, #4
    ushr v26.16b, v22.16b, #4
    ldp q27, q28, [x10, #(64 * \c)]
    smull v1.8h, v23.8b, v27.8b
    smlal2 v1.8h, v23.16b, v27.16b
    smlal v1.8h, v24.8b, v28.8b
    smlal2 v1.8h, v24.16b, v28.16b
    saddlp v1.4s, v1.8h
    mla v0.4s, v1.4s, \sc\().s[\la]
    ldp q27, q28, [x10, #(64 * \c + 32)]
    smull v2.8h, v25.8b, v27.8b
    smlal2 v2.8h, v25.16b, v27.16b
    smlal v2.8h, v26.8b, v28.8b
    smlal2 v2.8h, v26.16b, v28.16b
    saddlp v2.4s, v2.8h
    mla v0.4s, v2.4s, \sc\().s[\lb]
.endm

// vec_matvec_q4k(dst, w, x, rows, cols): x1 goes over the blocks of the
// rows, x10 over those of x, x9 counts the blocks of a row, x4 their
// number; the row's sum in s7.
    .section .vk.22.0, "ax"
    .globl vec_matvec_q4k_neon
vec_matvec_q4k_neon:
    cmp x3, #0
    b.le 9f
    cmp x4, #0
    csel x4, xzr, x4, lt
    lsr x4, x4, #8
    movi v31.16b, #0x0f
    movi v30.16b, #0x3f
    movi v29.16b, #0x03
4:
    movi v7.4s, #0
    mov x10, x2
    mov x9, x4
    cbz x9, 7f
1:
    // the scales and mins into v16: bytes 0 to 7 the scales, 8 to 15
    // the mins
    ldur q16, [x1, #4]
    and v17.16b, v16.16b, v30.16b
    ushr v18.4s, v16.4s, #6
    and v18.16b, v18.16b, v29.16b
    shl v18.4s, v18.4s, #4
    dup v19.4s, v16.s[2]
    ushr v20.4s, v19.4s, #4
    zip1 v19.4s, v19.4s, v20.4s
    and v19.16b, v19.16b, v31.16b
    orr v19.16b, v19.16b, v18.16b
    zip1 v16.4s, v17.4s, v19.4s
    uxtl v17.8h, v16.8b
    uxtl v18.4s, v17.4h                // scales 0 to 3
    uxtl2 v19.4s, v17.8h               // scales 4 to 7
    uxtl2 v20.8h, v16.16b              // the mins
    // S
    movi v0.4s, #0
    Q4K_PARTS 0, v18, 0, 1
    Q4K_PARTS 1, v18, 2, 3
    Q4K_PARTS 2, v19, 0, 1
    Q4K_PARTS 3, v19, 2, 3
    addv s1, v0.4s
    // M: min k times the sums 2 k and 2 k + 1 of x
    ldp q21, q22, [x10, #256]
    addp v21.8h, v21.8h, v22.8h
    smull v22.4s, v21.4h, v20.4h
    smlal2 v22.4s, v21.8h, v20.8h
    addv s2, v22.4s
    scvtf s1, s1
    scvtf s2, s2
    ldr s3, [x1]
    fcvtl v3.4s, v3.4h                 // d, dmin
    ldr s4, [x10, #288]
    fmul v3.2s, v3.2s, v4.s[0]         // d * e, dmin * e
    fmul s5, s3, s1
    mov s6, v3.s[1]
    fmul s6, s6, s2
    fsub s5, s5, s6
    fadd s7, s7, s5
    add x1, x1, #144
    add x10, x10, #304
    subs x9, x9, #1
    b.ne 1b
7:
    str s7, [x0], #4
    subs x3, x3, #1
    b.ne 4b
9:
    mov x0, #0
    ret

// vec_matvec_q6k(dst, w, x, rows, cols) and vec_matvec_q4_0(dst, w, x,
// rows, cols): dfvm_vk_x64.s gives their steps; they are the same here.

// One part of 16 values of a Q6_K block, in v26 (bytes), times the 16
// bytes of x at x10 + \xoff, times its scale (lane \la of \sc), added
// into the lanes of v0.  Every halfword of v1 sums 2 products (at most
// 16002 in magnitude).
.macro Q6K_PART sc la xoff
    ldr q28, [x10, #\xoff]
    smull v1.8h, v26.8b, v28.8b
    smlal2 v1.8h, v26.16b, v28.16b
    saddlp v1.4s, v1.8h
    mla v0.4s, v1.4s, \sc\().s[\la]
.endm

// The 16 bytes \p of half \h: the parts 8 h + p, + 2, + 4 and + 6, whose
// scales are lanes \la and \lb of \s0 and of \s1; v31 holds 0x0F and v30
// 0x30 in every byte.
.macro Q6K_QUARTER h p s0 s1 la lb
    ldr q23, [x1, #(64 * \h + 16 * \p)]
    ldr q24, [x1, #(64 * \h + 32 + 16 * \p)]
    ldr q25, [x1, #(128 + 32 * \h + 16 * \p)]
    and v26.16b, v23.16b, v31.16b
    shl v27.16b, v25.16b, #4
    and v27.16b, v27.16b, v30.16b
    orr v26.16b, v26.16b, v27.16b
    Q6K_PART \s0, \la, (128 * \h + 16 * \p)
    and v26.16b, v24.16b, v31.16b
    shl v27.16b, v25.16b, #2
    and v27.16b, v27.16b, v30.16b
    orr v26.16b, v26.16b, v27.16b
    Q6K_PART \s0, \lb, (128 * \h + 32 + 16 * \p)
    ushr v26.16b, v23.16b, #4
    and v27.16b, v25.16b, v30.16b
    orr v26.16b, v26.16b, v27.16b
    Q6K_PART \s1, \la, (128 * \h + 64 + 16 * \p)
    ushr v26.16b, v24.16b, #4
    ushr v27.16b, v25.16b, #2
    and v27.16b, v27.16b, v30.16b
    orr v26.16b, v26.16b, v27.16b
    Q6K_PART \s1, \lb, (128 * \h + 96 + 16 * \p)
.endm

// x1 goes over the blocks of the rows, x10 over those of x, x9 counts the
// blocks of a row, x4 their number; the row's sum in s7.
    .section .vk.23.0, "ax"
    .globl vec_matvec_q6k_neon
vec_matvec_q6k_neon:
    cmp x3, #0
    b.le 9f
    cmp x4, #0
    csel x4, xzr, x4, lt
    lsr x4, x4, #8
    movi v31.16b, #0x0f
    movi v30.16b, #0x30
4:
    movi v7.4s, #0
    mov x10, x2
    mov x9, x4
    cbz x9, 7f
1:
    // the 16 scales: as halfwords in v17 and v18, as words in v19 to v22
    ldr q16, [x1, #192]
    sxtl v17.8h, v16.8b
    sxtl2 v18.8h, v16.16b
    sxtl v19.4s, v17.4h
    sxtl2 v20.4s, v17.8h
    sxtl v21.4s, v18.4h
    sxtl2 v22.4s, v18.8h
    movi v0.4s, #0
    Q6K_QUARTER 0, 0, v19, v20, 0, 2
    Q6K_QUARTER 0, 1, v19, v20, 1, 3
    Q6K_QUARTER 1, 0, v21, v22, 0, 2
    Q6K_QUARTER 1, 1, v21, v22, 1, 3
    addv s1, v0.4s
    // less 32 times scale k times s[k]
    ldp q23, q24, [x10, #256]
    smull v25.4s, v23.4h, v17.4h
    smlal2 v25.4s, v23.8h, v17.8h
    smlal v25.4s, v24.4h, v18.4h
    smlal2 v25.4s, v24.8h, v18.8h
    addv s2, v25.4s
    fmov w11, s1
    fmov w12, s2
    sub w11, w11, w12, lsl #5
    scvtf s1, w11
    ldr h3, [x1, #208]
    fcvt s3, h3
    ldr s4, [x10, #288]
    fmul s3, s3, s4
    fmul s3, s3, s1
    fadd s7, s7, s3
    add x1, x1, #210
    add x10, x10, #304
    subs x9, x9, #1
    b.ne 1b
7:
    str s7, [x0], #4
    subs x3, x3, #1
    b.ne 4b
9:
    mov x0, #0
    ret

// The 4 sums of products of the Q4_0 block \k from x1 on and its 32 bytes
// of x (from x12 on) into v\d; v31 holds 0x0F and v30 8 in every byte.
// Every halfword of v29 sums 4 products (at most 4096 in magnitude).
.macro Q40_BLOCK d k
    ldur q24, [x1, #(18 * \k + 2)]
    and v25.16b, v24.16b, v31.16b
    ushr v26.16b, v24.16b, #4
    sub v25.16b, v25.16b, v30.16b
    sub v26.16b, v26.16b, v30.16b
    ldp q27, q28, [x12, #(32 * \k)]
    smull v29.8h, v25.8b, v27.8b
    smlal2 v29.8h, v25.16b, v27.16b
    smlal v29.8h, v26.8b, v28.8b
    smlal2 v29.8h, v26.16b, v28.16b
    saddlp v\d\().4s, v29.8h
.endm

// d of block \k (f16) into halfword \k of v24
.macro Q40_D k
    ldr h25, [x1, #(18 * \k)]
    ins v24.h[\k], v25.h[0]
.endm

// x1 goes over the blocks of the rows, x11 over the scales of x, x12 over
// its bytes, x13 counts; x9 holds the bytes of x.
    .section .vk.24.0, "ax"
    .globl vec_matvec_q4_0_neon
vec_matvec_q4_0_neon:
    cmp x3, #0
    b.le 9f
    cmp x4, #0
    csel x4, xzr, x4, lt
    lsr x4, x4, #5
    add x9, x2, x4, lsl #2
    movi v31.16b, #0x0f
    movi v30.16b, #8
4:
    movi v0.4s, #0
    movi v1.4s, #0
    mov x11, x2
    mov x12, x9
    lsr x13, x4, #3
    cbz x13, 2f
1:
    Q40_BLOCK 16, 0
    Q40_BLOCK 17, 1
    Q40_BLOCK 18, 2
    Q40_BLOCK 19, 3
    Q40_BLOCK 20, 4
    Q40_BLOCK 21, 5
    Q40_BLOCK 22, 6
    Q40_BLOCK 23, 7
    addp v16.4s, v16.4s, v17.4s
    addp v18.4s, v18.4s, v19.4s
    addp v20.4s, v20.4s, v21.4s
    addp v22.4s, v22.4s, v23.4s
    addp v16.4s, v16.4s, v18.4s
    addp v20.4s, v20.4s, v22.4s
    scvtf v16.4s, v16.4s
    scvtf v20.4s, v20.4s
    Q40_D 0
    Q40_D 1
    Q40_D 2
    Q40_D 3
    Q40_D 4
    Q40_D 5
    Q40_D 6
    Q40_D 7
    fcvtl v25.4s, v24.4h
    fcvtl2 v26.4s, v24.8h
    ldp q27, q28, [x11], #32
    fmul v25.4s, v25.4s, v27.4s
    fmul v26.4s, v26.4s, v28.4s
    fmul v16.4s, v16.4s, v25.4s
    fmul v20.4s, v20.4s, v26.4s
    fadd v0.4s, v0.4s, v16.4s
    fadd v1.4s, v1.4s, v20.4s
    add x1, x1, #144
    add x12, x12, #256
    subs x13, x13, #1
    b.ne 1b
2:
    // fold the 8 partial sums: j gets j + 4, then j + 2, then j + 1
    fadd v0.4s, v0.4s, v1.4s
    ext v1.16b, v0.16b, v0.16b, #8
    fadd v0.4s, v0.4s, v1.4s
    faddp s0, v0.2s
    // the blocks that are left, one by one
    and x13, x4, #7
    cbz x13, 5f
3:
    Q40_BLOCK 16, 0
    addv s16, v16.4s
    scvtf s16, s16
    ldr h24, [x1]
    fcvt s24, h24
    ldr s25, [x11], #4
    fmul s24, s24, s25
    fmul s16, s16, s24
    fadd s0, s0, s16
    add x1, x1, #18
    add x12, x12, #32
    subs x13, x13, #1
    b.ne 3b
5:
    str s0, [x0], #4
    subs x3, x3, #1
    b.ne 4b
9:
    mov x0, #0
    ret

    .section .note.GNU-stack, "", %progbits
