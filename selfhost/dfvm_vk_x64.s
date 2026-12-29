# The vector kernels of the DFVM assembler for x86-64.
#
# selfhost/dfvm_vk_embed.sh assembles this file and writes the bytes of
# every routine into selfhost/dfvm_as.al (the function vk_text there).
# The assembler copies a routine to the end of a program that calls the
# kernel.  dfvm/ASSEMBLY.md, "Vector kernels", describes the builtins.
#
# Every kernel has two bodies: one with SSE2 instructions, which every
# x86-64 processor has, and one with AVX and AVX2 instructions.  A body
# is in the section .vk.ID.FORM: ID is the number of the routine (vk_id
# in dfvm_as.al), FORM is 1 for SSE2 and 2 for AVX2.  A body must not
# refer to anything outside of itself.
#
# Arguments are in rdi, rsi, rdx, rcx, r8, in the order of the DFVM
# arguments.  A float argument is the 64 bits of a double in its
# register.  The result is in rax: the bits of a double for a sum or a
# maximum, an index for argmax, 0 otherwise.  A body may change its
# argument registers, rax, r8 to r11 and the vector registers; it uses no
# stack and leaves rbx, rbp and r12 to r15 alone.
#
# The order of summation is the definition of a result, so that every
# processor gives the same bits.  A sum keeps 32 partial sums: element i
# goes to sum i mod 32, for the first 32 * (n / 32) elements.  The sums
# are folded in halves: sum j gets sum j + 16 added, then j + 8, j + 4,
# j + 2 and j + 1.  The elements that are left are added one by one.
# All arithmetic is f32 with one rounding per operation: a product and a
# sum are never fused.  The maximum follows the same scheme with
# "replace when greater" in place of the addition.

    .intel_syntax noprefix

# ---------------------------------------------------------------- sums

# fold xmm0..xmm7 (32 partial sums) into the low float of xmm0
.macro FOLD_SSE op
    \op\()ps xmm0, xmm4
    \op\()ps xmm1, xmm5
    \op\()ps xmm2, xmm6
    \op\()ps xmm3, xmm7
    \op\()ps xmm0, xmm2
    \op\()ps xmm1, xmm3
    \op\()ps xmm0, xmm1
    movhlps xmm1, xmm0
    \op\()ps xmm0, xmm1
    pshufd  xmm1, xmm0, 0x55
    \op\()ss xmm0, xmm1
.endm

# fold ymm0..ymm3 (32 partial sums) into the low float of xmm0
.macro FOLD_AVX op
    v\op\()ps ymm0, ymm0, ymm2
    v\op\()ps ymm1, ymm1, ymm3
    v\op\()ps ymm0, ymm0, ymm1
    vextractf128 xmm1, ymm0, 1
    v\op\()ps xmm0, xmm0, xmm1
    vmovhlps xmm1, xmm1, xmm0
    v\op\()ps xmm0, xmm0, xmm1
    vpshufd xmm1, xmm0, 0x55
    v\op\()ss xmm0, xmm0, xmm1
.endm

.macro ZERO8_SSE
    xorps xmm0, xmm0
    xorps xmm1, xmm1
    xorps xmm2, xmm2
    xorps xmm3, xmm3
    xorps xmm4, xmm4
    xorps xmm5, xmm5
    xorps xmm6, xmm6
    xorps xmm7, xmm7
.endm

.macro ZERO4_AVX
    vxorps xmm0, xmm0, xmm0
    vxorps xmm1, xmm1, xmm1
    vxorps xmm2, xmm2, xmm2
    vxorps xmm3, xmm3, xmm3
.endm

# vec_dot_f32(a, b, n)
    .section .vk.0.1, "ax"
    .globl vec_dot_f32_sse2
vec_dot_f32_sse2:
    ZERO8_SSE
    test rdx, rdx
    jle 9f
    mov rcx, rdx
    shr rcx, 5
    jz 2f
1:
    .irp k, 0, 1, 2, 3, 4, 5, 6, 7
    movups xmm8, [rdi + 16 * \k]
    movups xmm9, [rsi + 16 * \k]
    mulps xmm8, xmm9
    addps xmm\k, xmm8
    .endr
    add rdi, 128
    add rsi, 128
    dec rcx
    jnz 1b
2:
    FOLD_SSE add
    and rdx, 31
    jz 9f
3:
    movss xmm1, [rdi]
    mulss xmm1, [rsi]
    addss xmm0, xmm1
    add rdi, 4
    add rsi, 4
    dec rdx
    jnz 3b
9:
    cvtss2sd xmm0, xmm0
    movq rax, xmm0
    ret

    .section .vk.0.2, "ax"
    .globl vec_dot_f32_avx2
vec_dot_f32_avx2:
    ZERO4_AVX
    test rdx, rdx
    jle 9f
    mov rcx, rdx
    shr rcx, 5
    jz 2f
1:
    .irp k, 0, 1, 2, 3
    vmovups ymm4, [rdi + 32 * \k]
    vmulps ymm4, ymm4, [rsi + 32 * \k]
    vaddps ymm\k, ymm\k, ymm4
    .endr
    add rdi, 128
    add rsi, 128
    dec rcx
    jnz 1b
2:
    FOLD_AVX add
    and rdx, 31
    jz 9f
3:
    vmovss xmm1, [rdi]
    vmulss xmm1, xmm1, [rsi]
    vaddss xmm0, xmm0, xmm1
    add rdi, 4
    add rsi, 4
    dec rdx
    jnz 3b
9:
    vcvtss2sd xmm0, xmm0, xmm0
    vmovq rax, xmm0
    vzeroupper
    ret

# The dot product of the bf16 values at W with the f32 values at X, N of
# each, in the low float of xmm0.  Changes W, X, N, CNT, eax and xmm0 to
# xmm12.  Jumps to the label 9 behind it.
.macro DOT_BF16_SSE w, x, n, cnt
    ZERO8_SSE
    test \n, \n
    jle 9f
    mov \cnt, \n
    shr \cnt, 5
    jz 2f
1:
    .irp k, 0, 1, 2, 3
    movdqu xmm8, [\w + 16 * \k]
    pxor xmm9, xmm9
    pxor xmm10, xmm10
    punpcklwd xmm9, xmm8
    punpckhwd xmm10, xmm8
    movups xmm11, [\x + 32 * \k]
    movups xmm12, [\x + 32 * \k + 16]
    mulps xmm9, xmm11
    mulps xmm10, xmm12
    .if \k == 0
    addps xmm0, xmm9
    addps xmm1, xmm10
    .endif
    .if \k == 1
    addps xmm2, xmm9
    addps xmm3, xmm10
    .endif
    .if \k == 2
    addps xmm4, xmm9
    addps xmm5, xmm10
    .endif
    .if \k == 3
    addps xmm6, xmm9
    addps xmm7, xmm10
    .endif
    .endr
    add \w, 64
    add \x, 128
    dec \cnt
    jnz 1b
2:
    FOLD_SSE add
    and \n, 31
    jz 9f
3:
    movzx eax, word ptr [\w]
    shl eax, 16
    movd xmm1, eax
    mulss xmm1, [\x]
    addss xmm0, xmm1
    add \w, 2
    add \x, 4
    dec \n
    jnz 3b
.endm

# The same with AVX2; changes ymm0 to ymm4 in place of xmm0 to xmm12
.macro DOT_BF16_AVX w, x, n, cnt
    ZERO4_AVX
    test \n, \n
    jle 9f
    mov \cnt, \n
    shr \cnt, 5
    jz 2f
1:
    .irp k, 0, 1, 2, 3
    vpmovzxwd ymm4, xmmword ptr [\w + 16 * \k]
    vpslld ymm4, ymm4, 16
    vmulps ymm4, ymm4, [\x + 32 * \k]
    vaddps ymm\k, ymm\k, ymm4
    .endr
    add \w, 64
    add \x, 128
    dec \cnt
    jnz 1b
2:
    FOLD_AVX add
    and \n, 31
    jz 9f
3:
    movzx eax, word ptr [\w]
    shl eax, 16
    vmovd xmm1, eax
    vmulss xmm1, xmm1, [\x]
    vaddss xmm0, xmm0, xmm1
    add \w, 2
    add \x, 4
    dec \n
    jnz 3b
.endm

# vec_dot_bf16_f32(w, x, n): w holds bf16 values (2 bytes each, the upper
# half of an f32)
    .section .vk.1.1, "ax"
    .globl vec_dot_bf16_f32_sse2
vec_dot_bf16_f32_sse2:
    DOT_BF16_SSE rdi, rsi, rdx, rcx
9:
    cvtss2sd xmm0, xmm0
    movq rax, xmm0
    ret

    .section .vk.1.2, "ax"
    .globl vec_dot_bf16_f32_avx2
vec_dot_bf16_f32_avx2:
    DOT_BF16_AVX rdi, rsi, rdx, rcx
9:
    vcvtss2sd xmm0, xmm0, xmm0
    vmovq rax, xmm0
    vzeroupper
    ret

# vec_sum_f32(a, n)
    .section .vk.2.1, "ax"
    .globl vec_sum_f32_sse2
vec_sum_f32_sse2:
    ZERO8_SSE
    test rsi, rsi
    jle 9f
    mov rcx, rsi
    shr rcx, 5
    jz 2f
1:
    .irp k, 0, 1, 2, 3, 4, 5, 6, 7
    movups xmm8, [rdi + 16 * \k]
    addps xmm\k, xmm8
    .endr
    add rdi, 128
    dec rcx
    jnz 1b
2:
    FOLD_SSE add
    and rsi, 31
    jz 9f
3:
    addss xmm0, [rdi]
    add rdi, 4
    dec rsi
    jnz 3b
9:
    cvtss2sd xmm0, xmm0
    movq rax, xmm0
    ret

    .section .vk.2.2, "ax"
    .globl vec_sum_f32_avx2
vec_sum_f32_avx2:
    ZERO4_AVX
    test rsi, rsi
    jle 9f
    mov rcx, rsi
    shr rcx, 5
    jz 2f
1:
    .irp k, 0, 1, 2, 3
    vaddps ymm\k, ymm\k, [rdi + 32 * \k]
    .endr
    add rdi, 128
    dec rcx
    jnz 1b
2:
    FOLD_AVX add
    and rsi, 31
    jz 9f
3:
    vaddss xmm0, xmm0, [rdi]
    add rdi, 4
    dec rsi
    jnz 3b
9:
    vcvtss2sd xmm0, xmm0, xmm0
    vmovq rax, xmm0
    vzeroupper
    ret

# ------------------------------------------------------------- maximum
#
# "Replace when greater": new = (element > current) ? element : current.
# maxps DST, SRC gives DST > SRC ? DST : SRC, so the element is DST and
# the current maximum SRC; a NaN element compares false and is dropped.

# vec_max_f32(a, n): negative infinity when n <= 0 or every element is NaN
.macro MAX_BODY_SSE
    mov eax, 0xFF800000
    movd xmm0, eax
    pshufd xmm0, xmm0, 0
    movaps xmm1, xmm0
    movaps xmm2, xmm0
    movaps xmm3, xmm0
    movaps xmm4, xmm0
    movaps xmm5, xmm0
    movaps xmm6, xmm0
    movaps xmm7, xmm0
    test rsi, rsi
    jle 9f
    mov rcx, rsi
    shr rcx, 5
    mov r8, rdi
    mov r9, rsi
    jz 2f
1:
    .irp k, 0, 1, 2, 3, 4, 5, 6, 7
    movups xmm8, [r8 + 16 * \k]
    maxps xmm8, xmm\k
    movaps xmm\k, xmm8
    .endr
    add r8, 128
    dec rcx
    jnz 1b
2:
    # fold: the sum with the higher index is the "element"
    maxps xmm4, xmm0
    maxps xmm5, xmm1
    maxps xmm6, xmm2
    maxps xmm7, xmm3
    maxps xmm6, xmm4
    maxps xmm7, xmm5
    maxps xmm7, xmm6
    movhlps xmm1, xmm7
    maxps xmm1, xmm7
    pshufd xmm0, xmm1, 0x55
    maxss xmm0, xmm1
    and r9, 31
    jz 9f
3:
    movss xmm1, [r8]
    maxss xmm1, xmm0
    movaps xmm0, xmm1
    add r8, 4
    dec r9
    jnz 3b
9:
.endm

    .section .vk.3.1, "ax"
    .globl vec_max_f32_sse2
vec_max_f32_sse2:
    MAX_BODY_SSE
    cvtss2sd xmm0, xmm0
    movq rax, xmm0
    ret

.macro MAX_BODY_AVX
    mov eax, 0xFF800000
    vmovd xmm0, eax
    vpbroadcastd ymm0, xmm0
    vmovaps ymm1, ymm0
    vmovaps ymm2, ymm0
    vmovaps ymm3, ymm0
    test rsi, rsi
    jle 9f
    mov rcx, rsi
    shr rcx, 5
    mov r8, rdi
    mov r9, rsi
    jz 2f
1:
    .irp k, 0, 1, 2, 3
    vmovups ymm4, [r8 + 32 * \k]
    vmaxps ymm\k, ymm4, ymm\k
    .endr
    add r8, 128
    dec rcx
    jnz 1b
2:
    vmaxps ymm0, ymm2, ymm0
    vmaxps ymm1, ymm3, ymm1
    vmaxps ymm0, ymm1, ymm0
    vextractf128 xmm1, ymm0, 1
    vmaxps xmm0, xmm1, xmm0
    vmovhlps xmm1, xmm1, xmm0
    vmaxps xmm0, xmm1, xmm0
    vpshufd xmm1, xmm0, 0x55
    vmaxss xmm0, xmm1, xmm0
    and r9, 31
    jz 9f
3:
    vmovss xmm1, [r8]
    vmaxss xmm0, xmm1, xmm0
    add r8, 4
    dec r9
    jnz 3b
9:
.endm

    .section .vk.3.2, "ax"
    .globl vec_max_f32_avx2
vec_max_f32_avx2:
    MAX_BODY_AVX
    vcvtss2sd xmm0, xmm0, xmm0
    vmovq rax, xmm0
    vzeroupper
    ret

# vec_argmax_f32(a, n): the lowest index whose element equals the maximum;
# -1 when n <= 0 or every element is NaN
    .section .vk.4.1, "ax"
    .globl vec_argmax_f32_sse2
vec_argmax_f32_sse2:
    MAX_BODY_SSE
    xor eax, eax
    test rsi, rsi
    jle 5f
4:
    ucomiss xmm0, [rdi + rax * 4]
    jp 6f
    je 7f
6:
    inc rax
    cmp rax, rsi
    jl 4b
5:
    mov rax, -1
7:
    ret

    .section .vk.4.2, "ax"
    .globl vec_argmax_f32_avx2
vec_argmax_f32_avx2:
    MAX_BODY_AVX
    vzeroupper
    xor eax, eax
    test rsi, rsi
    jle 5f
4:
    vucomiss xmm0, [rdi + rax * 4]
    jp 6f
    je 7f
6:
    inc rax
    cmp rax, rsi
    jl 4b
5:
    mov rax, -1
7:
    ret

# --------------------------------------------------- element by element

# vec_add_f32 / vec_sub_f32 / vec_mul_f32 (dst, a, b, n)
.macro BINOP_SSE id name op
    .section .vk.\id\().1, "ax"
    .globl vec_\name\()_f32_sse2
vec_\name\()_f32_sse2:
    xor eax, eax
    test rcx, rcx
    jle 9f
    mov r8, rcx
    shr r8, 2
    jz 2f
1:
    movups xmm0, [rsi + rax]
    movups xmm1, [rdx + rax]
    \op\()ps xmm0, xmm1
    movups [rdi + rax], xmm0
    add rax, 16
    dec r8
    jnz 1b
2:
    and rcx, 3
    jz 9f
3:
    movss xmm0, [rsi + rax]
    \op\()ss xmm0, [rdx + rax]
    movss [rdi + rax], xmm0
    add rax, 4
    dec rcx
    jnz 3b
9:
    xor eax, eax
    ret
.endm

.macro BINOP_AVX id name op
    .section .vk.\id\().2, "ax"
    .globl vec_\name\()_f32_avx2
vec_\name\()_f32_avx2:
    xor eax, eax
    test rcx, rcx
    jle 9f
    mov r8, rcx
    shr r8, 3
    jz 2f
1:
    vmovups ymm0, [rsi + rax]
    v\op\()ps ymm0, ymm0, [rdx + rax]
    vmovups [rdi + rax], ymm0
    add rax, 32
    dec r8
    jnz 1b
2:
    and rcx, 7
    jz 9f
3:
    vmovss xmm0, [rsi + rax]
    v\op\()ss xmm0, xmm0, [rdx + rax]
    vmovss [rdi + rax], xmm0
    add rax, 4
    dec rcx
    jnz 3b
9:
    vzeroupper
    xor eax, eax
    ret
.endm

    BINOP_SSE 5, add, add
    BINOP_SSE 6, sub, sub
    BINOP_SSE 7, mul, mul
    BINOP_AVX 5, add, add
    BINOP_AVX 6, sub, sub
    BINOP_AVX 7, mul, mul

# vec_scale_f32(dst, a, s, n): dst[i] = a[i] * s
    .section .vk.8.1, "ax"
    .globl vec_scale_f32_sse2
vec_scale_f32_sse2:
    movq xmm2, rdx
    cvtsd2ss xmm2, xmm2
    shufps xmm2, xmm2, 0
    xor eax, eax
    test rcx, rcx
    jle 9f
    mov r8, rcx
    shr r8, 2
    jz 2f
1:
    movups xmm0, [rsi + rax]
    mulps xmm0, xmm2
    movups [rdi + rax], xmm0
    add rax, 16
    dec r8
    jnz 1b
2:
    and rcx, 3
    jz 9f
3:
    movss xmm0, [rsi + rax]
    mulss xmm0, xmm2
    movss [rdi + rax], xmm0
    add rax, 4
    dec rcx
    jnz 3b
9:
    xor eax, eax
    ret

    .section .vk.8.2, "ax"
    .globl vec_scale_f32_avx2
vec_scale_f32_avx2:
    vmovq xmm2, rdx
    vcvtsd2ss xmm2, xmm2, xmm2
    vbroadcastss ymm2, xmm2
    xor eax, eax
    test rcx, rcx
    jle 9f
    mov r8, rcx
    shr r8, 3
    jz 2f
1:
    vmulps ymm0, ymm2, [rsi + rax]
    vmovups [rdi + rax], ymm0
    add rax, 32
    dec r8
    jnz 1b
2:
    and rcx, 7
    jz 9f
3:
    vmulss xmm0, xmm2, [rsi + rax]
    vmovss [rdi + rax], xmm0
    add rax, 4
    dec rcx
    jnz 3b
9:
    vzeroupper
    xor eax, eax
    ret

# vec_axpy_f32(y, s, x, n): y[i] = y[i] + s * x[i]
    .section .vk.9.1, "ax"
    .globl vec_axpy_f32_sse2
vec_axpy_f32_sse2:
    movq xmm2, rsi
    cvtsd2ss xmm2, xmm2
    shufps xmm2, xmm2, 0
    xor eax, eax
    test rcx, rcx
    jle 9f
    mov r8, rcx
    shr r8, 2
    jz 2f
1:
    movups xmm0, [rdx + rax]
    movups xmm1, [rdi + rax]
    mulps xmm0, xmm2
    addps xmm0, xmm1
    movups [rdi + rax], xmm0
    add rax, 16
    dec r8
    jnz 1b
2:
    and rcx, 3
    jz 9f
3:
    movss xmm0, [rdx + rax]
    mulss xmm0, xmm2
    addss xmm0, [rdi + rax]
    movss [rdi + rax], xmm0
    add rax, 4
    dec rcx
    jnz 3b
9:
    xor eax, eax
    ret

    .section .vk.9.2, "ax"
    .globl vec_axpy_f32_avx2
vec_axpy_f32_avx2:
    vmovq xmm2, rsi
    vcvtsd2ss xmm2, xmm2, xmm2
    vbroadcastss ymm2, xmm2
    xor eax, eax
    test rcx, rcx
    jle 9f
    mov r8, rcx
    shr r8, 3
    jz 2f
1:
    vmulps ymm0, ymm2, [rdx + rax]
    vaddps ymm0, ymm0, [rdi + rax]
    vmovups [rdi + rax], ymm0
    add rax, 32
    dec r8
    jnz 1b
2:
    and rcx, 7
    jz 9f
3:
    vmulss xmm0, xmm2, [rdx + rax]
    vaddss xmm0, xmm0, [rdi + rax]
    vmovss [rdi + rax], xmm0
    add rax, 4
    dec rcx
    jnz 3b
9:
    vzeroupper
    xor eax, eax
    ret

# vec_sqrt_f32(dst, a, n)
    .section .vk.10.1, "ax"
    .globl vec_sqrt_f32_sse2
vec_sqrt_f32_sse2:
    xor eax, eax
    test rdx, rdx
    jle 9f
    mov r8, rdx
    shr r8, 2
    jz 2f
1:
    movups xmm0, [rsi + rax]
    sqrtps xmm0, xmm0
    movups [rdi + rax], xmm0
    add rax, 16
    dec r8
    jnz 1b
2:
    and rdx, 3
    jz 9f
3:
    movss xmm0, [rsi + rax]
    sqrtss xmm0, xmm0
    movss [rdi + rax], xmm0
    add rax, 4
    dec rdx
    jnz 3b
9:
    xor eax, eax
    ret

    .section .vk.10.2, "ax"
    .globl vec_sqrt_f32_avx2
vec_sqrt_f32_avx2:
    xor eax, eax
    test rdx, rdx
    jle 9f
    mov r8, rdx
    shr r8, 3
    jz 2f
1:
    vsqrtps ymm0, [rsi + rax]
    vmovups [rdi + rax], ymm0
    add rax, 32
    dec r8
    jnz 1b
2:
    and rdx, 7
    jz 9f
3:
    vmovss xmm0, [rsi + rax]
    vsqrtss xmm0, xmm0, xmm0
    vmovss [rdi + rax], xmm0
    add rax, 4
    dec rdx
    jnz 3b
9:
    vzeroupper
    xor eax, eax
    ret

# vec_bf16_to_f32(dst, src, n)
    .section .vk.11.1, "ax"
    .globl vec_bf16_to_f32_sse2
vec_bf16_to_f32_sse2:
    test rdx, rdx
    jle 9f
    mov r8, rdx
    shr r8, 3
    jz 2f
1:
    movdqu xmm0, [rsi]
    pxor xmm1, xmm1
    pxor xmm2, xmm2
    punpcklwd xmm1, xmm0
    punpckhwd xmm2, xmm0
    movdqu [rdi], xmm1
    movdqu [rdi + 16], xmm2
    add rsi, 16
    add rdi, 32
    dec r8
    jnz 1b
2:
    and rdx, 7
    jz 9f
3:
    movzx eax, word ptr [rsi]
    shl eax, 16
    mov [rdi], eax
    add rsi, 2
    add rdi, 4
    dec rdx
    jnz 3b
9:
    xor eax, eax
    ret

    .section .vk.11.2, "ax"
    .globl vec_bf16_to_f32_avx2
vec_bf16_to_f32_avx2:
    test rdx, rdx
    jle 9f
    mov r8, rdx
    shr r8, 3
    jz 2f
1:
    vpmovzxwd ymm0, xmmword ptr [rsi]
    vpslld ymm0, ymm0, 16
    vmovdqu [rdi], ymm0
    add rsi, 16
    add rdi, 32
    dec r8
    jnz 1b
2:
    and rdx, 7
    jz 9f
3:
    movzx eax, word ptr [rsi]
    shl eax, 16
    mov [rdi], eax
    add rsi, 2
    add rdi, 4
    dec rdx
    jnz 3b
9:
    vzeroupper
    xor eax, eax
    ret

# vec_fill_f32(dst, s, n)
    .section .vk.12.1, "ax"
    .globl vec_fill_f32_sse2
vec_fill_f32_sse2:
    movq xmm0, rsi
    cvtsd2ss xmm0, xmm0
    shufps xmm0, xmm0, 0
    test rdx, rdx
    jle 9f
    mov r8, rdx
    shr r8, 2
    jz 2f
1:
    movups [rdi], xmm0
    add rdi, 16
    dec r8
    jnz 1b
2:
    and rdx, 3
    jz 9f
3:
    movss [rdi], xmm0
    add rdi, 4
    dec rdx
    jnz 3b
9:
    xor eax, eax
    ret

    .section .vk.12.2, "ax"
    .globl vec_fill_f32_avx2
vec_fill_f32_avx2:
    vmovq xmm0, rsi
    vcvtsd2ss xmm0, xmm0, xmm0
    vbroadcastss ymm0, xmm0
    test rdx, rdx
    jle 9f
    mov r8, rdx
    shr r8, 3
    jz 2f
1:
    vmovups [rdi], ymm0
    add rdi, 32
    dec r8
    jnz 1b
2:
    and rdx, 7
    jz 9f
3:
    vmovss [rdi], xmm0
    add rdi, 4
    dec rdx
    jnz 3b
9:
    vzeroupper
    xor eax, eax
    ret

# ------------------------------------------------------ matrix times vector
#
# vec_matvec_bf16_f32(dst, w, x, rows, cols): dst[r] is the dot product of
# row r of w (cols bf16 values, the rows one after another) with x, the
# same as vec_dot_bf16_f32 gives.  The fifth argument is in r8.
    .section .vk.14.1, "ax"
    .globl vec_matvec_bf16_f32_sse2
vec_matvec_bf16_f32_sse2:
    test rcx, rcx
    jle 8f
5:
    mov r9, rdx
    mov r10, r8
    DOT_BF16_SSE rsi, r9, r10, r11
9:
    movss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 5b
8:
    xor eax, eax
    ret

    .section .vk.14.2, "ax"
    .globl vec_matvec_bf16_f32_avx2
vec_matvec_bf16_f32_avx2:
    test rcx, rcx
    jle 8f
5:
    mov r9, rdx
    mov r10, r8
    DOT_BF16_AVX rsi, r9, r10, r11
9:
    vmovss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 5b
8:
    vzeroupper
    xor eax, eax
    ret

# ------------------------------------------------ exp, tanh and GELU
#
# vec_exp_f32, vec_tanh_f32 and vec_gelu_tanh_f32 (dst, a, n) give
# dst[i] = f(a[i]).  Each value is computed by the same steps on every
# processor, every step an f32 operation with one rounding, so the
# results have the same bits everywhere (except the sign and payload of
# a NaN).  The steps (the constants are f32; POOL lists them):
#
# exp(x):  x = min(max(x, -87), 88), where a NaN stays a NaN;
#          k = x * LOG2E rounded to the nearest whole number (ties to
#          even); r = x - k * C1; r = r - k * C2; z = r * r;
#          p = P0; p = p * r + Pi for i = 1 to 5 (a product, then a sum);
#          p = p * z; p = p + r; p = p + 1; the result is p * 2^k.
# tanh(x): for |x| < 0.625: z = x * x; s = Q0; s = s * z + Qi for i = 1
#          to 4; s = s * z; s = s * x; the result is s + x.  Else
#          c = min(|x|, 10), a NaN staying a NaN; e = exp(c + c) (the
#          clamp has nothing to do there); q = 2 / (e + 1); the result is
#          1 - q with the sign of x.
# gelu(x): u = x * x; u = u * x; u = u * G1; u = x + u; u = u * S2PI;
#          t = tanh(u); w = t + 1; h = x * 0.5; the result is h * w.
#
# The constants are those of the Cephes library (expf, tanhf); exp is
# within 1 ulp, tanh within 1.5 ulp.  r9 points at the constants, each
# one four times.  SSE2 reads them with movups: an operand in memory
# would have to lie on 16 bytes, and the routine can lie anywhere.

.macro POOL
    .float -87.0, -87.0, -87.0, -87.0                   # 0    LO
    .float 88.0, 88.0, 88.0, 88.0                       # 16   HI
    .long 0x3FB8AA3B, 0x3FB8AA3B, 0x3FB8AA3B, 0x3FB8AA3B # 32 LOG2E
    .float 0.693359375, 0.693359375, 0.693359375, 0.693359375 # 48 C1
    .float -2.12194440e-4, -2.12194440e-4, -2.12194440e-4, -2.12194440e-4 # 64 C2
    .float 1.9875691500E-4, 1.9875691500E-4, 1.9875691500E-4, 1.9875691500E-4 # 80 P0
    .float 1.3981999507E-3, 1.3981999507E-3, 1.3981999507E-3, 1.3981999507E-3 # 96 P1
    .float 8.3334519073E-3, 8.3334519073E-3, 8.3334519073E-3, 8.3334519073E-3 # 112 P2
    .float 4.1665795894E-2, 4.1665795894E-2, 4.1665795894E-2, 4.1665795894E-2 # 128 P3
    .float 1.6666665459E-1, 1.6666665459E-1, 1.6666665459E-1, 1.6666665459E-1 # 144 P4
    .float 5.0000001201E-1, 5.0000001201E-1, 5.0000001201E-1, 5.0000001201E-1 # 160 P5
    .float 1.0, 1.0, 1.0, 1.0                           # 176  ONE
    .long 127, 127, 127, 127                            # 192  I127
    .float -5.70498872745E-3, -5.70498872745E-3, -5.70498872745E-3, -5.70498872745E-3 # 208 Q0
    .float 2.06390887954E-2, 2.06390887954E-2, 2.06390887954E-2, 2.06390887954E-2 # 224 Q1
    .float -5.37397155531E-2, -5.37397155531E-2, -5.37397155531E-2, -5.37397155531E-2 # 240 Q2
    .float 1.33314422036E-1, 1.33314422036E-1, 1.33314422036E-1, 1.33314422036E-1 # 256 Q3
    .float -3.33332819422E-1, -3.33332819422E-1, -3.33332819422E-1, -3.33332819422E-1 # 272 Q4
    .float 0.625, 0.625, 0.625, 0.625                   # 288  SMALL
    .float 10.0, 10.0, 10.0, 10.0                       # 304  TEN
    .float 2.0, 2.0, 2.0, 2.0                           # 320  TWO
    .long 0x7FFFFFFF, 0x7FFFFFFF, 0x7FFFFFFF, 0x7FFFFFFF # 336 ABS
    .float 0.044715, 0.044715, 0.044715, 0.044715       # 352  G1
    .long 0x3F4C422A, 0x3F4C422A, 0x3F4C422A, 0x3F4C422A # 368 S2PI
    .float 0.5, 0.5, 0.5, 0.5                           # 384  HALF
.endm

# exp of the four floats in xmmX, into xmmX; changes xmmT1 to xmmT5.
# CLAMP 0 leaves out the clamp for X that are inside already.  maxps D, S
# gives S when either is a NaN, so the value is S.
.macro EXP_SSE x, t1, t2, t3, t4, t5, clamp
    .if \clamp
    movups xmm\t1, [r9 + 0]
    maxps xmm\t1, xmm\x
    movups xmm\x, [r9 + 16]
    minps xmm\x, xmm\t1
    .endif
    movups xmm\t1, [r9 + 32]
    mulps xmm\t1, xmm\x
    cvtps2dq xmm\t2, xmm\t1
    cvtdq2ps xmm\t1, xmm\t2
    movups xmm\t3, [r9 + 48]
    mulps xmm\t3, xmm\t1
    subps xmm\x, xmm\t3
    movups xmm\t3, [r9 + 64]
    mulps xmm\t3, xmm\t1
    subps xmm\x, xmm\t3
    movaps xmm\t4, xmm\x
    mulps xmm\t4, xmm\x
    movups xmm\t5, [r9 + 80]
    .irp off, 96, 112, 128, 144, 160
    mulps xmm\t5, xmm\x
    movups xmm\t3, [r9 + \off]
    addps xmm\t5, xmm\t3
    .endr
    mulps xmm\t5, xmm\t4
    addps xmm\t5, xmm\x
    movups xmm\t3, [r9 + 176]
    addps xmm\t5, xmm\t3
    movups xmm\t3, [r9 + 192]
    paddd xmm\t2, xmm\t3
    pslld xmm\t2, 23
    mulps xmm\t5, xmm\t2
    movaps xmm\x, xmm\t5
.endm

# tanh of the four floats in xmm0, into xmm0; changes xmm1 to xmm9
.macro TANH_SSE
    movaps xmm6, xmm0
    movups xmm7, [r9 + 336]
    andps xmm7, xmm0
    movaps xmm1, xmm0
    mulps xmm1, xmm0
    movups xmm8, [r9 + 208]
    .irp off, 224, 240, 256, 272
    mulps xmm8, xmm1
    movups xmm2, [r9 + \off]
    addps xmm8, xmm2
    .endr
    mulps xmm8, xmm1
    mulps xmm8, xmm0
    addps xmm8, xmm0
    movups xmm9, [r9 + 304]
    minps xmm9, xmm7
    addps xmm9, xmm9
    EXP_SSE 9, 1, 2, 3, 4, 5, 0
    movups xmm1, [r9 + 176]
    addps xmm9, xmm1
    movups xmm2, [r9 + 320]
    divps xmm2, xmm9
    subps xmm1, xmm2
    movups xmm3, [r9 + 336]
    andnps xmm3, xmm6
    orps xmm1, xmm3
    movups xmm4, [r9 + 288]
    cmpltps xmm7, xmm4
    andps xmm8, xmm7
    andnps xmm7, xmm1
    orps xmm7, xmm8
    movaps xmm0, xmm7
.endm

# GELU (tanh form) of the four floats in xmm0, into xmm0; changes xmm1 to
# xmm10
.macro GELU_SSE
    movaps xmm10, xmm0
    movaps xmm1, xmm0
    mulps xmm1, xmm0
    mulps xmm1, xmm0
    movups xmm2, [r9 + 352]
    mulps xmm1, xmm2
    addps xmm1, xmm0
    movups xmm2, [r9 + 368]
    mulps xmm1, xmm2
    movaps xmm0, xmm1
    TANH_SSE
    movups xmm1, [r9 + 176]
    addps xmm0, xmm1
    movups xmm2, [r9 + 384]
    mulps xmm2, xmm10
    mulps xmm0, xmm2
.endm

.macro EXP_SSE_0
    EXP_SSE 0, 1, 2, 3, 4, 5, 1
.endm

# The same with AVX2 on R = y (eight floats) or R = x (four, VEX-encoded);
# the constants come by vbroadcastss.  vmaxps D, A, B gives B when either
# is a NaN.
.macro EXP_AVX R, x, t1, t2, t3, t4, t5, clamp
    .if \clamp
    vbroadcastss \R\()mm\t1, dword ptr [r9 + 0]
    vmaxps \R\()mm\t1, \R\()mm\t1, \R\()mm\x
    vbroadcastss \R\()mm\t2, dword ptr [r9 + 16]
    vminps \R\()mm\x, \R\()mm\t2, \R\()mm\t1
    .endif
    vbroadcastss \R\()mm\t1, dword ptr [r9 + 32]
    vmulps \R\()mm\t1, \R\()mm\t1, \R\()mm\x
    vcvtps2dq \R\()mm\t2, \R\()mm\t1
    vcvtdq2ps \R\()mm\t1, \R\()mm\t2
    vbroadcastss \R\()mm\t3, dword ptr [r9 + 48]
    vmulps \R\()mm\t3, \R\()mm\t3, \R\()mm\t1
    vsubps \R\()mm\x, \R\()mm\x, \R\()mm\t3
    vbroadcastss \R\()mm\t3, dword ptr [r9 + 64]
    vmulps \R\()mm\t3, \R\()mm\t3, \R\()mm\t1
    vsubps \R\()mm\x, \R\()mm\x, \R\()mm\t3
    vmulps \R\()mm\t4, \R\()mm\x, \R\()mm\x
    vbroadcastss \R\()mm\t5, dword ptr [r9 + 80]
    .irp off, 96, 112, 128, 144, 160
    vmulps \R\()mm\t5, \R\()mm\t5, \R\()mm\x
    vbroadcastss \R\()mm\t3, dword ptr [r9 + \off]
    vaddps \R\()mm\t5, \R\()mm\t5, \R\()mm\t3
    .endr
    vmulps \R\()mm\t5, \R\()mm\t5, \R\()mm\t4
    vaddps \R\()mm\t5, \R\()mm\t5, \R\()mm\x
    vbroadcastss \R\()mm\t3, dword ptr [r9 + 176]
    vaddps \R\()mm\t5, \R\()mm\t5, \R\()mm\t3
    vbroadcastss \R\()mm\t3, dword ptr [r9 + 192]
    vpaddd \R\()mm\t2, \R\()mm\t2, \R\()mm\t3
    vpslld \R\()mm\t2, \R\()mm\t2, 23
    vmulps \R\()mm\x, \R\()mm\t5, \R\()mm\t2
.endm

.macro TANH_AVX R
    vmovaps \R\()mm6, \R\()mm0
    vbroadcastss \R\()mm7, dword ptr [r9 + 336]
    vandps \R\()mm7, \R\()mm7, \R\()mm0
    vmulps \R\()mm1, \R\()mm0, \R\()mm0
    vbroadcastss \R\()mm8, dword ptr [r9 + 208]
    .irp off, 224, 240, 256, 272
    vmulps \R\()mm8, \R\()mm8, \R\()mm1
    vbroadcastss \R\()mm2, dword ptr [r9 + \off]
    vaddps \R\()mm8, \R\()mm8, \R\()mm2
    .endr
    vmulps \R\()mm8, \R\()mm8, \R\()mm1
    vmulps \R\()mm8, \R\()mm8, \R\()mm0
    vaddps \R\()mm8, \R\()mm8, \R\()mm0
    vbroadcastss \R\()mm9, dword ptr [r9 + 304]
    vminps \R\()mm9, \R\()mm9, \R\()mm7
    vaddps \R\()mm9, \R\()mm9, \R\()mm9
    EXP_AVX \R, 9, 1, 2, 3, 4, 5, 0
    vbroadcastss \R\()mm1, dword ptr [r9 + 176]
    vaddps \R\()mm9, \R\()mm9, \R\()mm1
    vbroadcastss \R\()mm2, dword ptr [r9 + 320]
    vdivps \R\()mm2, \R\()mm2, \R\()mm9
    vsubps \R\()mm1, \R\()mm1, \R\()mm2
    vbroadcastss \R\()mm3, dword ptr [r9 + 336]
    vandnps \R\()mm3, \R\()mm3, \R\()mm6
    vorps \R\()mm1, \R\()mm1, \R\()mm3
    vbroadcastss \R\()mm4, dword ptr [r9 + 288]
    vcmpltps \R\()mm7, \R\()mm7, \R\()mm4
    vblendvps \R\()mm0, \R\()mm1, \R\()mm8, \R\()mm7
.endm

.macro GELU_AVX R
    vmovaps \R\()mm10, \R\()mm0
    vmulps \R\()mm1, \R\()mm0, \R\()mm0
    vmulps \R\()mm1, \R\()mm1, \R\()mm0
    vbroadcastss \R\()mm2, dword ptr [r9 + 352]
    vmulps \R\()mm1, \R\()mm1, \R\()mm2
    vaddps \R\()mm1, \R\()mm1, \R\()mm0
    vbroadcastss \R\()mm2, dword ptr [r9 + 368]
    vmulps \R\()mm0, \R\()mm1, \R\()mm2
    TANH_AVX \R
    vbroadcastss \R\()mm1, dword ptr [r9 + 176]
    vaddps \R\()mm0, \R\()mm0, \R\()mm1
    vbroadcastss \R\()mm2, dword ptr [r9 + 384]
    vmulps \R\()mm2, \R\()mm2, \R\()mm10
    vmulps \R\()mm0, \R\()mm0, \R\()mm2
.endm

.macro EXP_AVX_0 R
    EXP_AVX \R, 0, 1, 2, 3, 4, 5, 1
.endm

# dst[i] = f(a[i]) for i < n: four (eight) at a time, then one at a time
# in the lowest lane
.macro MAP_SSE id name body
    .section .vk.\id\().1, "ax"
    .globl vec_\name\()_f32_sse2
vec_\name\()_f32_sse2:
    lea r9, [rip + 7f]
    test rdx, rdx
    jle 9f
    mov rcx, rdx
    shr rcx, 2
    jz 2f
1:
    movups xmm0, [rsi]
    \body
    movups [rdi], xmm0
    add rsi, 16
    add rdi, 16
    dec rcx
    jnz 1b
2:
    and rdx, 3
    jz 9f
3:
    movss xmm0, [rsi]
    \body
    movss [rdi], xmm0
    add rsi, 4
    add rdi, 4
    dec rdx
    jnz 3b
9:
    xor eax, eax
    ret
7:
    POOL
.endm

.macro MAP_AVX id name body
    .section .vk.\id\().2, "ax"
    .globl vec_\name\()_f32_avx2
vec_\name\()_f32_avx2:
    lea r9, [rip + 7f]
    test rdx, rdx
    jle 9f
    mov rcx, rdx
    shr rcx, 3
    jz 2f
1:
    vmovups ymm0, [rsi]
    \body y
    vmovups [rdi], ymm0
    add rsi, 32
    add rdi, 32
    dec rcx
    jnz 1b
2:
    and rdx, 7
    jz 9f
3:
    vmovss xmm0, [rsi]
    \body x
    vmovss [rdi], xmm0
    add rsi, 4
    add rdi, 4
    dec rdx
    jnz 3b
9:
    vzeroupper
    xor eax, eax
    ret
7:
    POOL
.endm

    MAP_SSE 15, exp, EXP_SSE_0
    MAP_AVX 15, exp, EXP_AVX_0
    MAP_SSE 16, tanh, TANH_SSE
    MAP_AVX 16, tanh, TANH_AVX
    MAP_SSE 17, gelu_tanh, GELU_SSE
    MAP_AVX 17, gelu_tanh, GELU_AVX

# ------------------------------------------------ 8-bit vectors (q8)
#
# A q8 vector of n values is nb = (n + 31) / 32 scales (f32) followed by
# n signed bytes; value i is byte i times the scale of its block i / 32.
#
# vec_f32_to_q8(dst, src, n) and vec_bf16_to_q8(dst, src, n) write the q8
# vector of the n values at src.  For every block: a = the largest
# magnitude of its values; the scale d = a / 127 (one f32 division); when
# d is 0 the bytes are 0, else byte i = value i / d (one f32 division),
# rounded to the nearest whole number with ties to even and kept within
# -127 .. 127.  A block that holds a NaN or an infinity gives bytes and
# a scale that depend on the processor.  The two bodies are the same SSE2
# code: the quantization is not where the time goes.

# 32 values at rsi as floats into xmm0 .. xmm7 (rsi stays)
.macro Q8_LOAD32_F32
    movups xmm0, [rsi]
    movups xmm1, [rsi + 16]
    movups xmm2, [rsi + 32]
    movups xmm3, [rsi + 48]
    movups xmm4, [rsi + 64]
    movups xmm5, [rsi + 80]
    movups xmm6, [rsi + 96]
    movups xmm7, [rsi + 112]
.endm

.macro Q8_WIDEN lo hi off
    movdqu xmm8, [rsi + \off]
    pxor \lo, \lo
    pxor \hi, \hi
    punpcklwd \lo, xmm8
    punpckhwd \hi, xmm8
.endm

.macro Q8_LOAD32_BF16
    Q8_WIDEN xmm0, xmm1, 0
    Q8_WIDEN xmm2, xmm3, 16
    Q8_WIDEN xmm4, xmm5, 32
    Q8_WIDEN xmm6, xmm7, 48
.endm

# the next value at rcx as a float into the low lane of xmm0; rcx moves
.macro Q8_LOAD1_F32
    movss xmm0, [rcx]
    add rcx, 4
.endm

.macro Q8_LOAD1_BF16
    movzx r10d, word ptr [rcx]
    shl r10d, 16
    movd xmm0, r10d
    add rcx, 2
.endm

.macro Q8_MAG r
    movaps xmm9, \r
    andps xmm9, xmm14
    maxps xmm8, xmm9
.endm

.macro Q8_TO name form load32 load1 size
    .globl vec_\name\()_to_q8_\form
vec_\name\()_to_q8_\form:
    test rdx, rdx
    jle 9f
    # rax goes over the bytes, rdi over the scales
    lea rax, [rdx + 31]
    shr rax, 5
    lea rax, [rdi + rax * 4]
    mov ecx, 0x42FE0000
    movd xmm15, ecx                 # 127.0
    pcmpeqd xmm14, xmm14
    psrld xmm14, 1                  # 0x7FFFFFFF: the magnitude of a float
    pcmpeqw xmm13, xmm13
    psrlw xmm13, 9                  # 127 in every word
    pxor xmm12, xmm12
    psubw xmm12, xmm13              # -127 in every word
1:
    cmp rdx, 32
    jl 5f
    \load32
    xorps xmm8, xmm8
    Q8_MAG xmm0
    Q8_MAG xmm1
    Q8_MAG xmm2
    Q8_MAG xmm3
    Q8_MAG xmm4
    Q8_MAG xmm5
    Q8_MAG xmm6
    Q8_MAG xmm7
    movhlps xmm9, xmm8
    maxps xmm8, xmm9
    pshufd xmm9, xmm8, 0x55
    maxss xmm8, xmm9
    divss xmm8, xmm15
    movss [rdi], xmm8
    add rdi, 4
    xorps xmm9, xmm9
    ucomiss xmm8, xmm9
    je 3f
    shufps xmm8, xmm8, 0
    .irp k, 0, 1, 2, 3, 4, 5, 6, 7
    divps xmm\k, xmm8
    cvtps2dq xmm\k, xmm\k
    .endr
    packssdw xmm0, xmm1
    packssdw xmm2, xmm3
    packssdw xmm4, xmm5
    packssdw xmm6, xmm7
    .irp k, 0, 2, 4, 6
    pminsw xmm\k, xmm13
    pmaxsw xmm\k, xmm12
    .endr
    packsswb xmm0, xmm2
    packsswb xmm4, xmm6
    movdqu [rax], xmm0
    movdqu [rax + 16], xmm4
    jmp 4f
3:
    pxor xmm0, xmm0
    movdqu [rax], xmm0
    movdqu [rax + 16], xmm0
4:
    add rax, 32
    add rsi, 32 * \size
    sub rdx, 32
    jmp 1b
5:
    # the last block, of fewer than 32 values
    test rdx, rdx
    jz 9f
    mov rcx, rsi
    mov r8, rdx
    xorps xmm8, xmm8
6:
    \load1
    andps xmm0, xmm14
    maxss xmm8, xmm0
    dec r8
    jnz 6b
    divss xmm8, xmm15
    movss [rdi], xmm8
    xorps xmm9, xmm9
    ucomiss xmm8, xmm9
    je 8f
    mov rcx, rsi
7:
    \load1
    divss xmm0, xmm8
    cvtss2si r9d, xmm0
    mov r10d, 127
    cmp r9d, r10d
    cmovg r9d, r10d
    mov r10d, -127
    cmp r9d, r10d
    cmovl r9d, r10d
    mov [rax], r9b
    inc rax
    dec rdx
    jnz 7b
    jmp 9f
8:
    mov byte ptr [rax], 0
    inc rax
    dec rdx
    jnz 8b
9:
    xor eax, eax
    ret
.endm

    .section .vk.18.1, "ax"
    Q8_TO f32, sse2, Q8_LOAD32_F32, Q8_LOAD1_F32, 4
    .section .vk.18.2, "ax"
    Q8_TO f32, avx2, Q8_LOAD32_F32, Q8_LOAD1_F32, 4
    .section .vk.19.1, "ax"
    Q8_TO bf16, sse2, Q8_LOAD32_BF16, Q8_LOAD1_BF16, 2
    .section .vk.19.2, "ax"
    Q8_TO bf16, avx2, Q8_LOAD32_BF16, Q8_LOAD1_BF16, 2

# vec_matvec_q8(dst, w, x, rows, cols): dst[r] is the dot product of the
# q8 vector of cols values at row r of w (the rows one after another,
# 4 nb + cols bytes each) with the q8 vector x, both of cols values:
#
# 1. The term of block j is S * c: S is the sum of the products of its
#    bytes (a whole number, exact), c = (scale j of the row) * (scale j
#    of x), both products one f32 rounding.
# 2. There are 8 partial sums, all 0 at first.  The term of block j goes
#    to partial sum j mod 8, in rising order of j, for the 8 * (cols /
#    256) blocks of the first 256 * (cols / 256) values.
# 3. The partial sums are folded in halves: sum j gets sum j + 4 added,
#    then j + 2, then j + 1.
# 4. The terms of the blocks that are left (at most 7 whole blocks and
#    the last one of fewer than 32 values) are added to that result one
#    by one.
#
# Registers: rsi the start of the row (its scales), rax its bytes, rdx the
# scales of x, r9 its bytes, r11 four times the number of the block.

# the 4 sums of products of block k from r11 on into \d (whole numbers of
# 4 bytes whose sum is S); uses xmm10 to xmm13
.macro Q8_HALF_SSE d off
    movdqu xmm10, [rax + r11 * 8 + \off]
    movdqu xmm11, [r9 + r11 * 8 + \off]
    movdqa \d, xmm10
    punpcklbw \d, \d
    psraw \d, 8
    punpckhbw xmm10, xmm10
    psraw xmm10, 8
    movdqa xmm13, xmm11
    punpcklbw xmm13, xmm13
    psraw xmm13, 8
    punpckhbw xmm11, xmm11
    psraw xmm11, 8
    pmaddwd \d, xmm13
    pmaddwd xmm10, xmm11
    paddd \d, xmm10
.endm

.macro Q8_BLOCK_SSE d k
    Q8_HALF_SSE xmm12, (32*\k)
    Q8_HALF_SSE \d, (32*\k+16)
    paddd \d, xmm12
.endm

# \a = the sums of the lanes of a, b, c and d (whole numbers)
.macro Q8_TRANSPOSE_ADD a b c d
    movdqa xmm10, \a
    punpckldq xmm10, \b
    punpckhdq \a, \b
    paddd xmm10, \a
    movdqa xmm11, \c
    punpckldq xmm11, \d
    punpckhdq \c, \d
    paddd xmm11, \c
    movdqa \a, xmm10
    punpcklqdq \a, xmm11
    punpckhqdq xmm10, xmm11
    paddd \a, xmm10
.endm

    .section .vk.20.1, "ax"
    .globl vec_matvec_q8_sse2
vec_matvec_q8_sse2:
    test rcx, rcx
    jle 9f
    test r8, r8
    jg 1f
    xor r8d, r8d
1:
    lea r9, [r8 + 31]
    shr r9, 5
    lea r9, [rdx + r9 * 4]
4:
    lea rax, [r8 + 31]
    shr rax, 5
    lea rax, [rsi + rax * 4]
    xor r11d, r11d
    xorps xmm0, xmm0
    xorps xmm1, xmm1
    mov r10, r8
    shr r10, 8
    jz 2f
3:
    Q8_BLOCK_SSE xmm2, 0
    Q8_BLOCK_SSE xmm3, 1
    Q8_BLOCK_SSE xmm4, 2
    Q8_BLOCK_SSE xmm5, 3
    Q8_BLOCK_SSE xmm6, 4
    Q8_BLOCK_SSE xmm7, 5
    Q8_BLOCK_SSE xmm8, 6
    Q8_BLOCK_SSE xmm9, 7
    Q8_TRANSPOSE_ADD xmm2, xmm3, xmm4, xmm5
    Q8_TRANSPOSE_ADD xmm6, xmm7, xmm8, xmm9
    cvtdq2ps xmm2, xmm2
    cvtdq2ps xmm6, xmm6
    movups xmm10, [rsi + r11]
    movups xmm11, [rdx + r11]
    mulps xmm10, xmm11
    mulps xmm2, xmm10
    addps xmm0, xmm2
    movups xmm10, [rsi + r11 + 16]
    movups xmm11, [rdx + r11 + 16]
    mulps xmm10, xmm11
    mulps xmm6, xmm10
    addps xmm1, xmm6
    add r11, 32
    dec r10
    jnz 3b
2:
    addps xmm0, xmm1
    movhlps xmm1, xmm0
    addps xmm0, xmm1
    pshufd xmm1, xmm0, 0x55
    addss xmm0, xmm1
    # the whole blocks that are left
    mov r10, r8
    shr r10, 5
    and r10, 7
    jz 5f
6:
    Q8_BLOCK_SSE xmm2, 0
    pshufd xmm3, xmm2, 0x4E
    paddd xmm2, xmm3
    pshufd xmm3, xmm2, 0xB1
    paddd xmm2, xmm3
    cvtdq2ps xmm2, xmm2
    movss xmm10, [rsi + r11]
    mulss xmm10, [rdx + r11]
    mulss xmm2, xmm10
    addss xmm0, xmm2
    add r11, 4
    dec r10
    jnz 6b
5:
    # the last block, of fewer than 32 values; rdx and rcx wait in
    # xmm14 and xmm15 while they serve for the bytes
    mov r10, r8
    and r10, 31
    jz 7f
    movss xmm10, [rsi + r11]
    mulss xmm10, [rdx + r11]
    lea rax, [rax + r11 * 8]
    lea r11, [r9 + r11 * 8]
    movq xmm14, rdx
    movq xmm15, rcx
    xor esi, esi
8:
    movsx edx, byte ptr [rax]
    movsx ecx, byte ptr [r11]
    imul edx, ecx
    add esi, edx
    inc rax
    inc r11
    dec r10
    jnz 8b
    movq rdx, xmm14
    movq rcx, xmm15
    cvtsi2ss xmm2, esi
    mulss xmm2, xmm10
    addss xmm0, xmm2
    # rax is behind the bytes of the row: the next row starts there
    mov rsi, rax
    jmp 10f
7:
    lea rsi, [rax + r8]
10:
    movss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 4b
9:
    xor eax, eax
    ret

# the 8 sums of products of block k from r11 on into \d; uses ymm9 to
# ymm11
.macro Q8_BLOCK_AVX d k
    vpmovsxbw ymm9, xmmword ptr [rax + r11 * 8 + 32 * \k]
    vpmovsxbw ymm10, xmmword ptr [r9 + r11 * 8 + 32 * \k]
    vpmaddwd ymm9, ymm9, ymm10
    vpmovsxbw ymm10, xmmword ptr [rax + r11 * 8 + 32 * \k + 16]
    vpmovsxbw ymm11, xmmword ptr [r9 + r11 * 8 + 32 * \k + 16]
    vpmaddwd ymm10, ymm10, ymm11
    vpaddd \d, ymm9, ymm10
.endm

    .section .vk.20.2, "ax"
    .globl vec_matvec_q8_avx2
vec_matvec_q8_avx2:
    test rcx, rcx
    jle 9f
    test r8, r8
    jg 1f
    xor r8d, r8d
1:
    lea r9, [r8 + 31]
    shr r9, 5
    lea r9, [rdx + r9 * 4]
4:
    lea rax, [r8 + 31]
    shr rax, 5
    lea rax, [rsi + rax * 4]
    xor r11d, r11d
    vxorps ymm0, ymm0, ymm0
    mov r10, r8
    shr r10, 8
    jz 2f
3:
    Q8_BLOCK_AVX ymm1, 0
    Q8_BLOCK_AVX ymm2, 1
    Q8_BLOCK_AVX ymm3, 2
    Q8_BLOCK_AVX ymm4, 3
    Q8_BLOCK_AVX ymm5, 4
    Q8_BLOCK_AVX ymm6, 5
    Q8_BLOCK_AVX ymm7, 6
    Q8_BLOCK_AVX ymm8, 7
    vphaddd ymm1, ymm1, ymm2
    vphaddd ymm3, ymm3, ymm4
    vphaddd ymm1, ymm1, ymm3
    vphaddd ymm5, ymm5, ymm6
    vphaddd ymm7, ymm7, ymm8
    vphaddd ymm5, ymm5, ymm7
    vperm2i128 ymm2, ymm1, ymm5, 0x20
    vperm2i128 ymm3, ymm1, ymm5, 0x31
    vpaddd ymm2, ymm2, ymm3
    vcvtdq2ps ymm2, ymm2
    vmovups ymm3, [rsi + r11]
    vmulps ymm3, ymm3, [rdx + r11]
    vmulps ymm2, ymm2, ymm3
    vaddps ymm0, ymm0, ymm2
    add r11, 32
    dec r10
    jnz 3b
2:
    vextractf128 xmm1, ymm0, 1
    vaddps xmm0, xmm0, xmm1
    vmovhlps xmm1, xmm1, xmm0
    vaddps xmm0, xmm0, xmm1
    vpshufd xmm1, xmm0, 0x55
    vaddss xmm0, xmm0, xmm1
    mov r10, r8
    shr r10, 5
    and r10, 7
    jz 5f
6:
    Q8_BLOCK_AVX ymm1, 0
    vextracti128 xmm2, ymm1, 1
    vpaddd xmm1, xmm1, xmm2
    vpshufd xmm2, xmm1, 0x4E
    vpaddd xmm1, xmm1, xmm2
    vpshufd xmm2, xmm1, 0xB1
    vpaddd xmm1, xmm1, xmm2
    vcvtdq2ps xmm1, xmm1
    vmovss xmm2, [rsi + r11]
    vmulss xmm2, xmm2, [rdx + r11]
    vmulss xmm1, xmm1, xmm2
    vaddss xmm0, xmm0, xmm1
    add r11, 4
    dec r10
    jnz 6b
5:
    mov r10, r8
    and r10, 31
    jz 7f
    vmovss xmm10, [rsi + r11]
    vmulss xmm10, xmm10, [rdx + r11]
    lea rax, [rax + r11 * 8]
    lea r11, [r9 + r11 * 8]
    vmovq xmm14, rdx
    vmovq xmm15, rcx
    xor esi, esi
8:
    movsx edx, byte ptr [rax]
    movsx ecx, byte ptr [r11]
    imul edx, ecx
    add esi, edx
    inc rax
    inc r11
    dec r10
    jnz 8b
    vmovq rdx, xmm14
    vmovq rcx, xmm15
    vcvtsi2ss xmm2, xmm2, esi
    vmulss xmm2, xmm2, xmm10
    vaddss xmm0, xmm0, xmm2
    mov rsi, rax
    jmp 10f
7:
    lea rsi, [rax + r8]
10:
    vmovss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 4b
9:
    vzeroupper
    xor eax, eax
    ret

# ------------------------------------- 8-bit vectors of 256 values (q8k)
#
# A q8k vector of n values (n a multiple of 256) is n / 256 blocks of 304
# bytes each: the 256 signed bytes of its values, 16 sums of 16 of them
# (whole numbers of 16 bits: sum k is the sum of bytes 16 k to 16 k + 15),
# the scale (f32), and 12 bytes of 0.  Value i of a block is its byte i
# times its scale.  The blocks of llama.cpp (vec_matvec_q4k,
# vec_matvec_q6k) multiply such vectors.
#
# vec_f32_to_q8k(dst, src, n) writes the n / 256 blocks of the values at
# src (values behind the last whole block are not read).  A block is made
# as vec_f32_to_q8 makes a block of 32, over its 256 values: a = the
# largest magnitude, the scale d = a / 127 (one f32 division); when d is 0
# every byte is 0, else byte i = value i / d (one f32 division) to the
# nearest whole number, ties to even, kept within -127 .. 127.  The two
# bodies are the same SSE2 code.

# the 16 signed bytes in \x summed into the 16 bits at [r9 + \off];
# xmm10 holds 0 and xmm11 0x80 in every byte; uses xmm9, r10 and r11
.macro Q8K_SUM16 x off
    movdqa xmm9, \x
    pxor xmm9, xmm11
    psadbw xmm9, xmm10
    movd r10d, xmm9
    pshufd xmm9, xmm9, 0x4E
    movd r11d, xmm9
    add r10d, r11d
    sub r10d, 2048
    mov [r9 + \off], r10w
.endm

.macro Q8K_TO form
    .globl vec_f32_to_q8k_\form
vec_f32_to_q8k_\form:
    test rdx, rdx
    jle 9f
    shr rdx, 8
    jz 9f
    mov ecx, 0x42FE0000
    movd xmm15, ecx                 # 127.0
    pcmpeqd xmm14, xmm14
    psrld xmm14, 1                  # 0x7FFFFFFF: the magnitude of a float
    pcmpeqw xmm13, xmm13
    psrlw xmm13, 9                  # 127 in every word
    pxor xmm12, xmm12
    psubw xmm12, xmm13              # -127 in every word
    pxor xmm10, xmm10
    mov ecx, 0x80808080
    movd xmm11, ecx
    pshufd xmm11, xmm11, 0
1:
    # the largest magnitude of the 256 values
    xorps xmm8, xmm8
    mov ecx, 8
2:
    Q8_LOAD32_F32
    Q8_MAG xmm0
    Q8_MAG xmm1
    Q8_MAG xmm2
    Q8_MAG xmm3
    Q8_MAG xmm4
    Q8_MAG xmm5
    Q8_MAG xmm6
    Q8_MAG xmm7
    add rsi, 128
    dec ecx
    jnz 2b
    sub rsi, 1024
    movhlps xmm9, xmm8
    maxps xmm8, xmm9
    pshufd xmm9, xmm8, 0x55
    maxss xmm8, xmm9
    divss xmm8, xmm15
    movss [rdi + 288], xmm8
    xor eax, eax
    mov [rdi + 292], eax
    mov [rdi + 296], rax
    lea r9, [rdi + 256]
    xorps xmm9, xmm9
    ucomiss xmm8, xmm9
    je 4f
    shufps xmm8, xmm8, 0
    mov ecx, 8
3:
    Q8_LOAD32_F32
    .irp k, 0, 1, 2, 3, 4, 5, 6, 7
    divps xmm\k, xmm8
    cvtps2dq xmm\k, xmm\k
    .endr
    packssdw xmm0, xmm1
    packssdw xmm2, xmm3
    packssdw xmm4, xmm5
    packssdw xmm6, xmm7
    .irp k, 0, 2, 4, 6
    pminsw xmm\k, xmm13
    pmaxsw xmm\k, xmm12
    .endr
    packsswb xmm0, xmm2
    packsswb xmm4, xmm6
    movdqu [rdi], xmm0
    movdqu [rdi + 16], xmm4
    Q8K_SUM16 xmm0, 0
    Q8K_SUM16 xmm4, 2
    add rdi, 32
    add r9, 4
    add rsi, 128
    dec ecx
    jnz 3b
    # behind the sums, the scale and the 12 bytes
    add rdi, 48
    jmp 5f
4:
    # every value 0: the bytes and the sums 0
    pxor xmm0, xmm0
    mov ecx, 18
6:
    movdqu [rdi], xmm0
    add rdi, 16
    dec ecx
    jnz 6b
    add rdi, 16
    add rsi, 1024
5:
    dec rdx
    jnz 1b
9:
    xor eax, eax
    ret
.endm

    .section .vk.21.1, "ax"
    Q8K_TO sse2
    .section .vk.21.2, "ax"
    Q8K_TO avx2

# ------------------------------------------------- blocks of llama.cpp
#
# vec_matvec_q4k(dst, w, x, rows, cols): dst[r] is the dot product of row
# r of w, cols values as Q4_K blocks of llama.cpp (cols / 256 blocks of
# 144 bytes; the rows one after another), with the q8k vector x of cols
# values.  A Q4_K block: d and dmin (f16), 12 bytes with 8 scales and 8
# mins of 6 bits each, and 128 bytes of 4-bit numbers q: the values of
# part 2 i are the low halves of bytes 32 i .. 32 i + 31, those of part
# 2 i + 1 their high halves; value j of part k is d * scale k * q -
# dmin * min k.  For every block, in rising order, with the block of x
# of the same values (bytes b, sums s, scale e):
#
# 1. S = the sum over the parts k of scale k times the sum of q * b over
#    the part, and M = the sum over k of min k times (s[2 k] + s[2 k + 1]):
#    whole numbers, exact.
# 2. term = (d * e) * S - (dmin * e) * M: d and dmin as f32 (exact), S
#    and M made f32 (to the nearest, ties to even), each product and the
#    difference one f32 rounding.
# 3. sum = sum + term, from 0.
#
# The scales and mins: for k < 4 scale k is the low 6 bits of byte k, min
# k those of byte k + 4; for k >= 4 scale k is the low 4 bits of byte
# k + 4 and above them the top 2 bits of byte k - 4, min k the high 4
# bits of byte k + 4 and above them the top 2 bits of byte k.
#
# Registers: rsi goes over the blocks of the rows (one after the other),
# r10 over those of x, r9 counts the blocks of a row, r8 their number.

# the 8 sums of the products of part 2 \c and 2 \c + 1 into \lo and \hi
# (whole numbers of 4 bytes whose sum is the part's); uses ymm2, ymm3
.macro Q4K_PARTS_AVX c lo hi
    vmovdqu ymm2, [rsi + 16 + 32 * \c]
    vpsrlw ymm3, ymm2, 4
    vpand ymm2, ymm2, ymm15
    vpand ymm3, ymm3, ymm15
    vpmaddubsw ymm2, ymm2, [r10 + 64 * \c]
    vpmaddubsw ymm3, ymm3, [r10 + 64 * \c + 32]
    vpmaddwd \lo, ymm2, ymm14
    vpmaddwd \hi, ymm3, ymm14
.endm

# a constant of 4 bytes in every lane of \x: uses eax
.macro CONST4 x v
    mov eax, \v
    vmovd \x, eax
    vpshufd \x, \x, 0
.endm

# the scales and mins of the block at rsi into xmm1: bytes 0 .. 7 the
# scales, 8 .. 15 the mins; xmm13 holds 0x3F, xmm12 0x03, xmm15 0x0F in
# every byte; uses xmm5 to xmm8
.macro Q4K_SCALES_AVX
    vmovdqu xmm1, [rsi + 4]
    vpshufd xmm5, xmm1, 0x44
    vpand xmm6, xmm5, xmm13
    vpsrld xmm5, xmm5, 6
    vpand xmm5, xmm5, xmm12
    vpslld xmm5, xmm5, 4
    vpshufd xmm7, xmm1, 0xAA
    vpsrld xmm8, xmm7, 4
    vpunpckldq xmm7, xmm7, xmm8
    vpand xmm7, xmm7, xmm15
    vpor xmm7, xmm7, xmm5
    vpunpckldq xmm1, xmm6, xmm7
.endm

    .section .vk.22.2, "ax"
    .globl vec_matvec_q4k_avx2
vec_matvec_q4k_avx2:
    test rcx, rcx
    jle 9f
    test r8, r8
    jg 2f
    xor r8d, r8d
2:
    shr r8, 8
    mov eax, 0x0F0F0F0F
    vmovd xmm15, eax
    vpbroadcastd ymm15, xmm15
    vpcmpeqw ymm14, ymm14, ymm14
    vpsrlw ymm14, ymm14, 15         # 1 in every word
    CONST4 xmm13, 0x3F3F3F3F
    CONST4 xmm12, 0x03030303
4:
    vxorps xmm0, xmm0, xmm0
    mov r10, rdx
    mov r9, r8
    test r9, r9
    jz 7f
1:
    Q4K_PARTS_AVX 0, ymm4, ymm5
    Q4K_PARTS_AVX 1, ymm6, ymm7
    vphaddd ymm4, ymm4, ymm5
    vphaddd ymm6, ymm6, ymm7
    vphaddd ymm4, ymm4, ymm6
    Q4K_PARTS_AVX 2, ymm5, ymm6
    Q4K_PARTS_AVX 3, ymm7, ymm8
    vphaddd ymm5, ymm5, ymm6
    vphaddd ymm7, ymm7, ymm8
    vphaddd ymm5, ymm5, ymm7
    vperm2i128 ymm6, ymm4, ymm5, 0x20
    vperm2i128 ymm7, ymm4, ymm5, 0x31
    vpaddd ymm4, ymm6, ymm7         # the sum of q * b of part k in lane k
    Q4K_SCALES_AVX
    vpmovzxbd ymm2, xmm1            # the scales
    vpsrldq xmm3, xmm1, 8
    vpmovzxbd ymm3, xmm3            # the mins
    vpmaddwd ymm5, ymm14, [r10 + 256]   # s[2 k] + s[2 k + 1] in lane k
    vpmulld ymm2, ymm2, ymm4
    vpmulld ymm3, ymm3, ymm5
    vphaddd ymm2, ymm2, ymm3
    vextracti128 xmm3, ymm2, 1
    vpaddd xmm2, xmm2, xmm3
    vphaddd xmm2, xmm2, xmm2        # S, M
    vcvtdq2ps xmm2, xmm2
    # d and dmin (F16C: exact, and no f32 below the normal numbers)
    vcvtph2ps xmm5, qword ptr [rsi]
    vbroadcastss xmm3, dword ptr [r10 + 288]
    vmulps xmm5, xmm5, xmm3         # d * e, dmin * e
    vmulps xmm5, xmm5, xmm2
    vmovshdup xmm3, xmm5
    vsubss xmm5, xmm5, xmm3
    vaddss xmm0, xmm0, xmm5
    add rsi, 144
    add r10, 304
    dec r9
    jnz 1b
7:
    vmovss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 4b
9:
    vzeroupper
    xor eax, eax
    ret

# SSE2: the products of 16 bits of the 4-bit numbers (times the scale of
# their part) and the bytes of x, as words.  xmm14 holds 0.

# the 16 numbers in \n (bytes) times the scale in every word of xmm6,
# times the 16 bytes at [r10 + \off], added into the 4 lanes of xmm1;
# \n is changed; uses xmm9, xmm10 and xmm11
.macro Q4K_16_SSE n off
    movdqa xmm9, \n
    punpcklbw xmm9, xmm14
    punpckhbw \n, xmm14
    pmullw xmm9, xmm6
    pmullw \n, xmm6
    movdqu xmm10, [r10 + \off]
    movdqa xmm11, xmm10
    punpcklbw xmm11, xmm11
    psraw xmm11, 8
    punpckhbw xmm10, xmm10
    psraw xmm10, 8
    pmaddwd xmm9, xmm11
    pmaddwd \n, xmm10
    paddd xmm1, xmm9
    paddd xmm1, \n
.endm

# the scale of part \k (a word of xmm3) into every word of xmm6
.macro Q4K_SCALE_SSE k
    .if \k < 4
    pshuflw xmm6, xmm3, (\k * 0x55)
    punpcklqdq xmm6, xmm6
    .else
    pshufhw xmm6, xmm3, ((\k - 4) * 0x55)
    punpckhqdq xmm6, xmm6
    .endif
.endm

# the parts 2 \c and 2 \c + 1 of the block; xmm15 holds 0x0F in every byte
.macro Q4K_PARTS_SSE c
    movdqu xmm7, [rsi + 16 + 32 * \c]
    movdqu xmm8, [rsi + 32 + 32 * \c]
    movdqa xmm12, xmm7
    movdqa xmm13, xmm8
    pand xmm7, xmm15
    pand xmm8, xmm15
    psrlw xmm12, 4
    psrlw xmm13, 4
    pand xmm12, xmm15
    pand xmm13, xmm15
    Q4K_SCALE_SSE (2 * \c)
    Q4K_16_SSE xmm7, (64 * \c)
    Q4K_16_SSE xmm8, (64 * \c + 16)
    Q4K_SCALE_SSE (2 * \c + 1)
    Q4K_16_SSE xmm12, (64 * \c + 32)
    Q4K_16_SSE xmm13, (64 * \c + 48)
.endm

# the half floats in the low 16 bits of the lanes of \h as f32 in \d,
# exact, with no arithmetic on f32 below the normal numbers (an x86
# processor takes long for such): a normal number by its bits moved into
# place, one below the normal numbers as its 10 bits made f32 times
# 2^-24; \h is changed; uses eax, xmm9 to xmm13 (an infinity or NaN
# becomes a large number)
.macro F16_SSE d h
    CONST4_SSE xmm12, 0x00007FFF
    movdqa xmm9, \h
    pand xmm9, xmm12                # the magnitude
    movdqa \d, xmm9
    pslld \d, 13
    CONST4_SSE xmm12, 0x38000000    # 112 << 23
    paddd \d, xmm12                 # a normal number
    CONST4_SSE xmm12, 0x000003FF
    movdqa xmm10, xmm9
    pand xmm10, xmm12
    cvtdq2ps xmm10, xmm10
    CONST4_SSE xmm12, 0x33800000    # 2^-24
    mulps xmm10, xmm12              # one below the normal numbers
    psrld xmm9, 10
    pxor xmm11, xmm11
    pcmpeqd xmm9, xmm11             # the exponent is 0
    pand xmm10, xmm9
    pandn xmm9, \d
    por xmm9, xmm10
    movdqa \d, xmm9
    psrld \h, 15
    pslld \h, 31
    por \d, \h
.endm

# a constant of 4 bytes in every lane of \x: uses eax
.macro CONST4_SSE x v
    mov eax, \v
    movd \x, eax
    pshufd \x, \x, 0
.endm

# the 4 lanes of \x added into every lane
.macro HSUM_SSE x t
    pshufd \t, \x, 0x4E
    paddd \x, \t
    pshufd \t, \x, 0xB1
    paddd \x, \t
.endm

    .section .vk.22.1, "ax"
    .globl vec_matvec_q4k_sse2
vec_matvec_q4k_sse2:
    test rcx, rcx
    jle 9f
    test r8, r8
    jg 2f
    xor r8d, r8d
2:
    shr r8, 8
    CONST4_SSE xmm15, 0x0F0F0F0F
    pxor xmm14, xmm14
4:
    xorps xmm0, xmm0
    mov r10, rdx
    mov r9, r8
    test r9, r9
    jz 7f
1:
    # the scales and mins (as Q4K_SCALES_AVX)
    movdqu xmm2, [rsi + 4]
    CONST4_SSE xmm12, 0x3F3F3F3F
    CONST4_SSE xmm13, 0x03030303
    pshufd xmm5, xmm2, 0x44
    movdqa xmm6, xmm5
    pand xmm6, xmm12
    psrld xmm5, 6
    pand xmm5, xmm13
    pslld xmm5, 4
    pshufd xmm7, xmm2, 0xAA
    movdqa xmm8, xmm7
    psrld xmm8, 4
    punpckldq xmm7, xmm8
    pand xmm7, xmm15
    por xmm7, xmm5
    punpckldq xmm6, xmm7
    # the scales as words in xmm3; min k twice, as words, in xmm4 and xmm2
    movdqa xmm3, xmm6
    punpcklbw xmm3, xmm14
    movdqa xmm4, xmm6
    psrldq xmm4, 8
    punpcklbw xmm4, xmm4
    movdqa xmm2, xmm4
    punpcklbw xmm4, xmm14
    punpckhbw xmm2, xmm14
    # M: min k times the two sums of part k, in the lanes of xmm5
    movdqu xmm5, [r10 + 256]
    pmaddwd xmm5, xmm4
    movdqu xmm4, [r10 + 272]
    pmaddwd xmm4, xmm2
    paddd xmm5, xmm4
    # S in the lanes of xmm1
    pxor xmm1, xmm1
    Q4K_PARTS_SSE 0
    Q4K_PARTS_SSE 1
    Q4K_PARTS_SSE 2
    Q4K_PARTS_SSE 3
    HSUM_SSE xmm1, xmm2
    HSUM_SSE xmm5, xmm2
    punpckldq xmm1, xmm5            # S, M
    cvtdq2ps xmm1, xmm1
    # d and dmin
    movd xmm2, dword ptr [rsi]
    punpcklwd xmm2, xmm14
    F16_SSE xmm3, xmm2
    movss xmm2, dword ptr [r10 + 288]
    shufps xmm2, xmm2, 0
    mulps xmm3, xmm2
    mulps xmm3, xmm1
    pshufd xmm2, xmm3, 0x55
    subss xmm3, xmm2
    addss xmm0, xmm3
    add rsi, 144
    add r10, 304
    dec r9
    jnz 1b
7:
    movss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 4b
9:
    xor eax, eax
    ret

# vec_matvec_q6k(dst, w, x, rows, cols): dst[r] is the dot product of row
# r of w, cols values as Q6_K blocks of llama.cpp (cols / 256 blocks of
# 210 bytes), with the q8k vector x.  A Q6_K block: 128 bytes ql of the
# low 4 bits of the values, 64 bytes qh of their high 2 bits, 16 scales
# (signed bytes) and d (f16).  Value v of half h (v < 128) is, with l = v
# mod 32 and i = v / 32, the low 4 bits of ql[64 h + l + 32 (i mod 2)]
# (the low half of the byte for i < 2, the high half for i >= 2) and
# above them bits 2 i and 2 i + 1 of qh[32 h + l], less 32; part k of a
# block is its values 16 k to 16 k + 15.  For every block, in rising
# order, with the block of x of the same values (bytes b, sums s, scale
# e):
#
# 1. S = the sum over the parts k of scale k times (the sum of q * b over
#    the part, q the value plus 32, less 32 times s[k]): a whole number,
#    exact.
# 2. term = (d * e) * S: d as f32 (exact), S made f32, each product one
#    f32 rounding.
# 3. sum = sum + term, from 0.
#
# Registers as in vec_matvec_q4k.

# the values of half \h of the block (the offsets of its bytes) times the
# bytes of x into \a: lane k of the low half the sum of part 8 \h + 2 k,
# of the high half of part 8 \h + 2 k + 1; ymm15 holds 0x0F, ymm13 0x30
# in every byte, ymm14 1 in every word; uses ymm2 to ymm8
.macro Q6K_HALF_AVX h a
    vmovdqu ymm2, [rsi + 64 * \h]
    vmovdqu ymm3, [rsi + 64 * \h + 32]
    vmovdqu ymm4, [rsi + 128 + 32 * \h]
    vpand ymm5, ymm2, ymm15
    vpsllw ymm6, ymm4, 4
    vpand ymm6, ymm6, ymm13
    vpor ymm5, ymm5, ymm6
    vpmaddubsw ymm5, ymm5, [r10 + 128 * \h]
    vpmaddwd ymm5, ymm5, ymm14
    vpand ymm6, ymm3, ymm15
    vpsllw ymm7, ymm4, 2
    vpand ymm7, ymm7, ymm13
    vpor ymm6, ymm6, ymm7
    vpmaddubsw ymm6, ymm6, [r10 + 128 * \h + 32]
    vpmaddwd ymm6, ymm6, ymm14
    vphaddd ymm5, ymm5, ymm6
    vpsrlw ymm6, ymm2, 4
    vpand ymm6, ymm6, ymm15
    vpand ymm7, ymm4, ymm13
    vpor ymm6, ymm6, ymm7
    vpmaddubsw ymm6, ymm6, [r10 + 128 * \h + 64]
    vpmaddwd ymm6, ymm6, ymm14
    vpsrlw ymm7, ymm3, 4
    vpand ymm7, ymm7, ymm15
    vpsrlw ymm8, ymm4, 2
    vpand ymm8, ymm8, ymm13
    vpor ymm7, ymm7, ymm8
    vpmaddubsw ymm7, ymm7, [r10 + 128 * \h + 96]
    vpmaddwd ymm7, ymm7, ymm14
    vphaddd ymm6, ymm6, ymm7
    vphaddd \a, ymm5, ymm6
.endm

    .section .vk.23.2, "ax"
    .globl vec_matvec_q6k_avx2
vec_matvec_q6k_avx2:
    test rcx, rcx
    jle 9f
    test r8, r8
    jg 2f
    xor r8d, r8d
2:
    shr r8, 8
    mov eax, 0x0F0F0F0F
    vmovd xmm15, eax
    vpbroadcastd ymm15, xmm15
    vpcmpeqw ymm14, ymm14, ymm14
    vpsrlw ymm14, ymm14, 15
    mov eax, 0x30303030
    vmovd xmm13, eax
    vpbroadcastd ymm13, xmm13
    # the order of the parts in the lanes of Q6K_HALF_AVX: 0 2 4 6 1 3 5 7
    mov rax, 0x0705030106040200
    vmovq xmm12, rax
    mov rax, 0x0F0D0B090E0C0A08
    vpinsrq xmm12, xmm12, rax, 1
4:
    vxorps xmm0, xmm0, xmm0
    mov r10, rdx
    mov r9, r8
    test r9, r9
    jz 7f
1:
    Q6K_HALF_AVX 0, ymm9
    Q6K_HALF_AVX 1, ymm10
    vmovdqu xmm2, [rsi + 192]
    vpshufb xmm3, xmm2, xmm12
    vpmovsxbd ymm4, xmm3
    vpsrldq xmm3, xmm3, 8
    vpmovsxbd ymm5, xmm3
    vpmulld ymm9, ymm9, ymm4
    vpmulld ymm10, ymm10, ymm5
    vpaddd ymm9, ymm9, ymm10
    # less 32 times scale k times s[k]
    vpmovsxbw ymm2, xmm2
    vpmaddwd ymm2, ymm2, [r10 + 256]
    vpslld ymm2, ymm2, 5
    vpsubd ymm9, ymm9, ymm2
    vextracti128 xmm2, ymm9, 1
    vpaddd xmm9, xmm9, xmm2
    vphaddd xmm9, xmm9, xmm9
    vphaddd xmm9, xmm9, xmm9
    vcvtdq2ps xmm9, xmm9
    vpinsrw xmm2, xmm2, word ptr [rsi + 208], 0
    vcvtph2ps xmm2, xmm2
    vmulss xmm2, xmm2, dword ptr [r10 + 288]
    vmulss xmm2, xmm2, xmm9
    vaddss xmm0, xmm0, xmm2
    add rsi, 210
    add r10, 304
    dec r9
    jnz 1b
7:
    vmovss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 4b
9:
    vzeroupper
    xor eax, eax
    ret

# SSE2: part \k of the block, its 16 values in \q (bytes, changed), times
# the scale in every word of xmm7, times the bytes of x, into the lanes
# of xmm1; xmm14 holds 0; uses xmm9 to xmm11
.macro Q6K_PART_SSE q k
    movdqa xmm9, \q
    punpcklbw xmm9, xmm14
    punpckhbw \q, xmm14
    pmullw xmm9, xmm7
    pmullw \q, xmm7
    movdqu xmm10, [r10 + 16 * \k]
    movdqa xmm11, xmm10
    punpcklbw xmm11, xmm11
    psraw xmm11, 8
    punpckhbw xmm10, xmm10
    psraw xmm10, 8
    pmaddwd xmm9, xmm11
    pmaddwd \q, xmm10
    paddd xmm1, xmm9
    paddd xmm1, \q
.endm

# scale \k (a word of xmm2 for k < 8, of xmm3 for the others) into every
# word of xmm7
.macro Q6K_SCALE_SSE k
    .if \k < 4
    pshuflw xmm7, xmm2, (\k * 0x55)
    punpcklqdq xmm7, xmm7
    .elseif \k < 8
    pshufhw xmm7, xmm2, ((\k - 4) * 0x55)
    punpckhqdq xmm7, xmm7
    .elseif \k < 12
    pshuflw xmm7, xmm3, ((\k - 8) * 0x55)
    punpcklqdq xmm7, xmm7
    .else
    pshufhw xmm7, xmm3, ((\k - 12) * 0x55)
    punpckhqdq xmm7, xmm7
    .endif
.endm

# the 16 bytes \p of half \h (p 0 or 1): the four parts 8 h + p, + 2, + 4
# and + 6; xmm15 holds 0x0F, xmm13 0x30 in every byte
.macro Q6K_QUARTER_SSE h p
    movdqu xmm4, [rsi + 64 * \h + 16 * \p]
    movdqu xmm5, [rsi + 64 * \h + 32 + 16 * \p]
    movdqu xmm6, [rsi + 128 + 32 * \h + 16 * \p]
    movdqa xmm8, xmm4
    pand xmm8, xmm15
    movdqa xmm12, xmm6
    psllw xmm12, 4
    pand xmm12, xmm13
    por xmm8, xmm12
    Q6K_SCALE_SSE (8 * \h + \p)
    Q6K_PART_SSE xmm8, (8 * \h + \p)
    movdqa xmm8, xmm5
    pand xmm8, xmm15
    movdqa xmm12, xmm6
    psllw xmm12, 2
    pand xmm12, xmm13
    por xmm8, xmm12
    Q6K_SCALE_SSE (8 * \h + 2 + \p)
    Q6K_PART_SSE xmm8, (8 * \h + 2 + \p)
    movdqa xmm8, xmm4
    psrlw xmm8, 4
    pand xmm8, xmm15
    movdqa xmm12, xmm6
    pand xmm12, xmm13
    por xmm8, xmm12
    Q6K_SCALE_SSE (8 * \h + 4 + \p)
    Q6K_PART_SSE xmm8, (8 * \h + 4 + \p)
    movdqa xmm8, xmm5
    psrlw xmm8, 4
    pand xmm8, xmm15
    movdqa xmm12, xmm6
    psrlw xmm12, 2
    pand xmm12, xmm13
    por xmm8, xmm12
    Q6K_SCALE_SSE (8 * \h + 6 + \p)
    Q6K_PART_SSE xmm8, (8 * \h + 6 + \p)
.endm

    .section .vk.23.1, "ax"
    .globl vec_matvec_q6k_sse2
vec_matvec_q6k_sse2:
    test rcx, rcx
    jle 9f
    test r8, r8
    jg 2f
    xor r8d, r8d
2:
    shr r8, 8
    CONST4_SSE xmm15, 0x0F0F0F0F
    pxor xmm14, xmm14
4:
    xorps xmm0, xmm0
    mov r10, rdx
    mov r9, r8
    test r9, r9
    jz 7f
1:
    CONST4_SSE xmm13, 0x30303030
    # the 16 scales as words: 0 .. 7 in xmm2, 8 .. 15 in xmm3
    movdqu xmm3, [rsi + 192]
    movdqa xmm2, xmm3
    punpcklbw xmm2, xmm2
    psraw xmm2, 8
    punpckhbw xmm3, xmm3
    psraw xmm3, 8
    pxor xmm1, xmm1
    Q6K_QUARTER_SSE 0, 0
    Q6K_QUARTER_SSE 0, 1
    Q6K_QUARTER_SSE 1, 0
    Q6K_QUARTER_SSE 1, 1
    # less 32 times scale k times s[k]
    movdqu xmm4, [r10 + 256]
    pmaddwd xmm4, xmm2
    movdqu xmm5, [r10 + 272]
    pmaddwd xmm5, xmm3
    paddd xmm4, xmm5
    pslld xmm4, 5
    psubd xmm1, xmm4
    HSUM_SSE xmm1, xmm2
    cvtdq2ps xmm1, xmm1
    movzx eax, word ptr [rsi + 208]
    movd xmm2, eax
    F16_SSE xmm3, xmm2
    mulss xmm3, dword ptr [r10 + 288]
    mulss xmm3, xmm1
    addss xmm0, xmm3
    add rsi, 210
    add r10, 304
    dec r9
    jnz 1b
7:
    movss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 4b
9:
    xor eax, eax
    ret

# vec_matvec_q4_0(dst, w, x, rows, cols): dst[r] is the dot product of
# row r of w, cols values (a multiple of 32) as Q4_0 blocks of llama.cpp
# (cols / 32 blocks of 18 bytes: d (f16) and 16 bytes; value j of a block
# is d * ((byte j mod 16 & 15) - 8), the low half of the byte for j < 16
# and the high half for the others), with the q8 vector x of cols values
# (vec_f32_to_q8): the steps and the order of vec_matvec_q8, with d (as
# f32, exact) for the scale of the row's block and the values less 8 for
# its bytes.
#
# Registers: rsi goes over the blocks of the rows, rax (AVX2) or r9 (SSE2,
# whose constants are made in eax) over the scales of x and r11 over its
# bytes, r9 (AVX2) holds the bytes of x, r10 counts.

# the 8 sums of products of block \k from rsi on into \d; ymm15 holds
# 0x0F and ymm14 8 in every byte, ymm13 1 in every word; uses ymm9, ymm10
.macro Q40_BLOCK_AVX d k
    vmovdqu xmm9, [rsi + 18 * \k + 2]
    vpsrlw xmm10, xmm9, 4
    vpand xmm9, xmm9, xmm15
    vpand xmm10, xmm10, xmm15
    vinserti128 ymm9, ymm9, xmm10, 1
    vpsubb ymm9, ymm9, ymm14
    vmovdqu ymm10, [r11 + 32 * \k]
    vpsignb ymm10, ymm10, ymm9
    vpabsb ymm9, ymm9
    vpmaddubsw ymm9, ymm9, ymm10
    vpmaddwd \d, ymm9, ymm13
.endm

    .section .vk.24.2, "ax"
    .globl vec_matvec_q4_0_avx2
vec_matvec_q4_0_avx2:
    test rcx, rcx
    jle 9f
    test r8, r8
    jg 2f
    xor r8d, r8d
2:
    shr r8, 5
    lea r9, [rdx + r8 * 4]
    mov eax, 0x0F0F0F0F
    vmovd xmm15, eax
    vpbroadcastd ymm15, xmm15
    mov eax, 0x08080808
    vmovd xmm14, eax
    vpbroadcastd ymm14, xmm14
    vpcmpeqw ymm13, ymm13, ymm13
    vpsrlw ymm13, ymm13, 15
4:
    vxorps xmm0, xmm0, xmm0
    mov rax, rdx
    mov r11, r9
    mov r10, r8
    shr r10, 3
    jz 2f
3:
    Q40_BLOCK_AVX ymm1, 0
    Q40_BLOCK_AVX ymm2, 1
    Q40_BLOCK_AVX ymm3, 2
    Q40_BLOCK_AVX ymm4, 3
    Q40_BLOCK_AVX ymm5, 4
    Q40_BLOCK_AVX ymm6, 5
    Q40_BLOCK_AVX ymm7, 6
    Q40_BLOCK_AVX ymm8, 7
    vphaddd ymm1, ymm1, ymm2
    vphaddd ymm3, ymm3, ymm4
    vphaddd ymm1, ymm1, ymm3
    vphaddd ymm5, ymm5, ymm6
    vphaddd ymm7, ymm7, ymm8
    vphaddd ymm5, ymm5, ymm7
    vperm2i128 ymm2, ymm1, ymm5, 0x20
    vperm2i128 ymm3, ymm1, ymm5, 0x31
    vpaddd ymm2, ymm2, ymm3
    vcvtdq2ps ymm2, ymm2
    # the d of the 8 blocks
    vpxor xmm3, xmm3, xmm3
    vpinsrw xmm3, xmm3, word ptr [rsi], 0
    vpinsrw xmm3, xmm3, word ptr [rsi + 18], 1
    vpinsrw xmm3, xmm3, word ptr [rsi + 36], 2
    vpinsrw xmm3, xmm3, word ptr [rsi + 54], 3
    vpinsrw xmm3, xmm3, word ptr [rsi + 72], 4
    vpinsrw xmm3, xmm3, word ptr [rsi + 90], 5
    vpinsrw xmm3, xmm3, word ptr [rsi + 108], 6
    vpinsrw xmm3, xmm3, word ptr [rsi + 126], 7
    vcvtph2ps ymm3, xmm3
    vmulps ymm3, ymm3, [rax]
    vmulps ymm2, ymm2, ymm3
    vaddps ymm0, ymm0, ymm2
    add rsi, 144
    add rax, 32
    add r11, 256
    dec r10
    jnz 3b
2:
    vextractf128 xmm1, ymm0, 1
    vaddps xmm0, xmm0, xmm1
    vmovhlps xmm1, xmm1, xmm0
    vaddps xmm0, xmm0, xmm1
    vpshufd xmm1, xmm0, 0x55
    vaddss xmm0, xmm0, xmm1
    # the blocks that are left, one by one
    mov r10, r8
    and r10, 7
    jz 5f
6:
    Q40_BLOCK_AVX ymm1, 0
    vextracti128 xmm2, ymm1, 1
    vpaddd xmm1, xmm1, xmm2
    vpshufd xmm2, xmm1, 0x4E
    vpaddd xmm1, xmm1, xmm2
    vpshufd xmm2, xmm1, 0xB1
    vpaddd xmm1, xmm1, xmm2
    vcvtdq2ps xmm1, xmm1
    vpinsrw xmm2, xmm2, word ptr [rsi], 0
    vcvtph2ps xmm2, xmm2
    vmulss xmm2, xmm2, dword ptr [rax]
    vmulss xmm1, xmm1, xmm2
    vaddss xmm0, xmm0, xmm1
    add rsi, 18
    add rax, 4
    add r11, 32
    dec r10
    jnz 6b
5:
    vmovss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 4b
9:
    vzeroupper
    xor eax, eax
    ret

# SSE2: the 4 sums of products of block \k from rsi on into \d (whole
# numbers whose sum is the block's); xmm15 holds 0x0F in every byte, xmm14
# 0, xmm13 8 in every word; uses xmm9 to xmm12
.macro Q40_BLOCK_SSE d k
    movdqu xmm9, [rsi + 18 * \k + 2]
    movdqa xmm10, xmm9
    psrlw xmm10, 4
    pand xmm9, xmm15
    pand xmm10, xmm15
    # the values 0 .. 15 as words, less 8
    movdqa \d, xmm9
    punpcklbw \d, xmm14
    punpckhbw xmm9, xmm14
    psubw \d, xmm13
    psubw xmm9, xmm13
    movdqu xmm11, [r11 + 32 * \k]
    movdqa xmm12, xmm11
    punpcklbw xmm12, xmm12
    psraw xmm12, 8
    punpckhbw xmm11, xmm11
    psraw xmm11, 8
    pmaddwd \d, xmm12
    pmaddwd xmm9, xmm11
    paddd \d, xmm9
    movdqa xmm9, xmm10
    punpcklbw xmm9, xmm14
    punpckhbw xmm10, xmm14
    psubw xmm9, xmm13
    psubw xmm10, xmm13
    movdqu xmm11, [r11 + 32 * \k + 16]
    movdqa xmm12, xmm11
    punpcklbw xmm12, xmm12
    psraw xmm12, 8
    punpckhbw xmm11, xmm11
    psraw xmm11, 8
    pmaddwd xmm9, xmm12
    pmaddwd xmm10, xmm11
    paddd \d, xmm9
    paddd \d, xmm10
.endm

# the d of 4 blocks from rsi + 18 \k as f32 into \d; uses eax, xmm9 to
# xmm13 (xmm13 is 8 in every word again behind it)
.macro Q40_D4_SSE d k
    pxor xmm8, xmm8
    pinsrw xmm8, word ptr [rsi + 18 * \k], 0
    pinsrw xmm8, word ptr [rsi + 18 * \k + 18], 2
    pinsrw xmm8, word ptr [rsi + 18 * \k + 36], 4
    pinsrw xmm8, word ptr [rsi + 18 * \k + 54], 6
    F16_SSE \d, xmm8
    CONST4_SSE xmm13, 0x00080008
.endm

    .section .vk.24.1, "ax"
    .globl vec_matvec_q4_0_sse2
vec_matvec_q4_0_sse2:
    test rcx, rcx
    jle 9f
    test r8, r8
    jg 2f
    xor r8d, r8d
2:
    shr r8, 5
    CONST4_SSE xmm15, 0x0F0F0F0F
    pxor xmm14, xmm14
    CONST4_SSE xmm13, 0x00080008
4:
    xorps xmm0, xmm0
    xorps xmm1, xmm1
    mov r9, rdx
    lea r11, [rdx + r8 * 4]
    mov r10, r8
    shr r10, 3
    jz 2f
3:
    Q40_BLOCK_SSE xmm2, 0
    Q40_BLOCK_SSE xmm3, 1
    Q40_BLOCK_SSE xmm4, 2
    Q40_BLOCK_SSE xmm5, 3
    Q8_TRANSPOSE_ADD xmm2, xmm3, xmm4, xmm5
    cvtdq2ps xmm2, xmm2
    Q40_D4_SSE xmm6, 0
    movups xmm7, [r9]
    mulps xmm6, xmm7
    mulps xmm2, xmm6
    addps xmm0, xmm2
    Q40_BLOCK_SSE xmm2, 4
    Q40_BLOCK_SSE xmm3, 5
    Q40_BLOCK_SSE xmm4, 6
    Q40_BLOCK_SSE xmm5, 7
    Q8_TRANSPOSE_ADD xmm2, xmm3, xmm4, xmm5
    cvtdq2ps xmm2, xmm2
    Q40_D4_SSE xmm6, 4
    movups xmm7, [r9 + 16]
    mulps xmm6, xmm7
    mulps xmm2, xmm6
    addps xmm1, xmm2
    add rsi, 144
    add r9, 32
    add r11, 256
    dec r10
    jnz 3b
2:
    addps xmm0, xmm1
    movhlps xmm1, xmm0
    addps xmm0, xmm1
    pshufd xmm1, xmm0, 0x55
    addss xmm0, xmm1
    mov r10, r8
    and r10, 7
    jz 5f
6:
    Q40_BLOCK_SSE xmm2, 0
    HSUM_SSE xmm2, xmm3
    cvtdq2ps xmm2, xmm2
    movzx eax, word ptr [rsi]
    movd xmm3, eax
    F16_SSE xmm4, xmm3
    CONST4_SSE xmm13, 0x00080008
    mulss xmm4, dword ptr [r9]
    mulss xmm2, xmm4
    addss xmm0, xmm2
    add rsi, 18
    add r9, 4
    add r11, 32
    dec r10
    jnz 6b
5:
    movss [rdi], xmm0
    add rdi, 4
    dec rcx
    jnz 4b
9:
    xor eax, eax
    ret

# --------------------------------------------------- processor check
#
# Routine 13: 2 in eax when the processor has AVX2 and F16C (the half
# floats of vec_matvec_q4k) and the system saves the ymm registers, else
# 1.  The code in front of the two bodies of a
# kernel calls it once and keeps the answer in the data of the file (see
# x64_vk_routine in dfvm_as.al).  It runs with the arguments of a kernel
# in their registers and so keeps rdi, rsi, rdx, rcx, r8 and rbx (cpuid
# overwrites rbx, rcx and rdx).
    .section .vk.13.1, "ax"
    .globl vk_cpu_check
vk_cpu_check:
    push rbx
    mov r10, rcx
    mov r11, rdx
    mov r9d, 1
    mov eax, 1
    cpuid
    # OSXSAVE (bit 27) and AVX (bit 28) of ecx
    and ecx, 0x18000000
    cmp ecx, 0x18000000
    jne 9f
    # XCR0: the system saves the xmm (bit 1) and ymm (bit 2) registers
    xor ecx, ecx
    xgetbv
    and eax, 6
    cmp eax, 6
    jne 9f
    # F16C: bit 29 of ecx (with AVX2 on every processor, but asked)
    mov eax, 1
    cpuid
    test ecx, 0x20000000
    jz 9f
    # AVX2: leaf 7, bit 5 of ebx
    mov eax, 7
    xor ecx, ecx
    cpuid
    test ebx, 0x20
    jz 9f
    mov r9d, 2
9:
    pop rbx
    mov rcx, r10
    mov rdx, r11
    mov eax, r9d
    ret

    .section .note.GNU-stack, "", @progbits
