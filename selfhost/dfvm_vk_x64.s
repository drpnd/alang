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
# Arguments are in rdi, rsi, rdx, rcx, in the order of the DFVM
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

# vec_dot_bf16_f32(w, x, n): w holds bf16 values (2 bytes each, the upper
# half of an f32)
    .section .vk.1.1, "ax"
    .globl vec_dot_bf16_f32_sse2
vec_dot_bf16_f32_sse2:
    ZERO8_SSE
    test rdx, rdx
    jle 9f
    mov rcx, rdx
    shr rcx, 5
    jz 2f
1:
    .irp k, 0, 1, 2, 3
    movdqu xmm8, [rdi + 16 * \k]
    pxor xmm9, xmm9
    pxor xmm10, xmm10
    punpcklwd xmm9, xmm8
    punpckhwd xmm10, xmm8
    movups xmm11, [rsi + 32 * \k]
    movups xmm12, [rsi + 32 * \k + 16]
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
    add rdi, 64
    add rsi, 128
    dec rcx
    jnz 1b
2:
    FOLD_SSE add
    and rdx, 31
    jz 9f
3:
    movzx eax, word ptr [rdi]
    shl eax, 16
    movd xmm1, eax
    mulss xmm1, [rsi]
    addss xmm0, xmm1
    add rdi, 2
    add rsi, 4
    dec rdx
    jnz 3b
9:
    cvtss2sd xmm0, xmm0
    movq rax, xmm0
    ret

    .section .vk.1.2, "ax"
    .globl vec_dot_bf16_f32_avx2
vec_dot_bf16_f32_avx2:
    ZERO4_AVX
    test rdx, rdx
    jle 9f
    mov rcx, rdx
    shr rcx, 5
    jz 2f
1:
    .irp k, 0, 1, 2, 3
    vpmovzxwd ymm4, xmmword ptr [rdi + 16 * \k]
    vpslld ymm4, ymm4, 16
    vmulps ymm4, ymm4, [rsi + 32 * \k]
    vaddps ymm\k, ymm\k, ymm4
    .endr
    add rdi, 64
    add rsi, 128
    dec rcx
    jnz 1b
2:
    FOLD_AVX add
    and rdx, 31
    jz 9f
3:
    movzx eax, word ptr [rdi]
    shl eax, 16
    vmovd xmm1, eax
    vmulss xmm1, xmm1, [rsi]
    vaddss xmm0, xmm0, xmm1
    add rdi, 2
    add rsi, 4
    dec rdx
    jnz 3b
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

# --------------------------------------------------- processor check
#
# Routine 13: 2 in eax when the processor has AVX2 and the system saves
# the ymm registers, else 1.  The code in front of the two bodies of a
# kernel calls it once and keeps the answer in the data of the file (see
# x64_vk_routine in dfvm_as.al).  It runs with the arguments of a kernel
# in their registers and so keeps rdi, rsi, rdx, rcx and rbx (cpuid
# overwrites the last three).
    .section .vk.13.1, "ax"
    .globl vk_cpu_check
vk_cpu_check:
    mov r8, rbx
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
    mov rbx, r8
    mov rcx, r10
    mov rdx, r11
    mov eax, r9d
    ret

    .section .note.GNU-stack, "", @progbits
