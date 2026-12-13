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

# --------------------------------------------------- processor check
#
# Routine 13: 2 in eax when the processor has AVX2 and the system saves
# the ymm registers, else 1.  The code in front of the two bodies of a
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
