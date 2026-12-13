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
// Arguments are in x0 to x3, in the order of the DFVM arguments.  A float
// argument is the 64 bits of a double in its register.  The result is in
// x0.  A routine uses x9, x10, v0 to v7 and v16 to v31; it uses no stack
// and leaves x18 alone, as all code for macOS must.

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

// vec_dot_bf16_f32(w, x, n)
    .section .vk.1.0, "ax"
    .globl vec_dot_bf16_f32_neon
vec_dot_bf16_f32_neon:
    ZERO8
    cmp x2, #0
    b.le 9f
    lsr x9, x2, #5
    cbz x9, 2f
1:
    ldp q24, q25, [x0]
    ldp q26, q27, [x0, #32]
    shll  v16.4s, v24.4h, #16
    shll2 v17.4s, v24.8h, #16
    shll  v18.4s, v25.4h, #16
    shll2 v19.4s, v25.8h, #16
    shll  v20.4s, v26.4h, #16
    shll2 v21.4s, v26.8h, #16
    shll  v22.4s, v27.4h, #16
    shll2 v23.4s, v27.8h, #16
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
    add x0, x0, #64
    add x1, x1, #128
    subs x9, x9, #1
    b.ne 1b
2:
    FOLD_ADD
    ands x2, x2, #31
    b.eq 9f
3:
    ldrh w10, [x0], #2
    lsl w10, w10, #16
    fmov s1, w10
    ldr s2, [x1], #4
    fmul s1, s1, s2
    fadd s0, s0, s1
    subs x2, x2, #1
    b.ne 3b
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

    .section .note.GNU-stack, "", %progbits
