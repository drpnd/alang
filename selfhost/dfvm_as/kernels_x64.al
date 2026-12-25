// DFVM assembler (selfhost/dfvm_as.al): kernel functions for x86-64.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Kernel functions: x86-64 ===
//
// The registers: the operand stack of whole numbers in rax, rcx, rdx,
// rsi, rdi and r8 (depth 0 to 5), the scalar locals in r9, r10, r12,
// r13, r14 and r15, r11 scratch.  rbx keeps the data, rbp the frame.  In
// the SSE2 body (g_kavx 0) a vector is two xmm registers, lanes 0 to 3
// and 4 to 7: the vector stack in xmm0 to xmm5 (depth 0 to 2), the
// vector locals in xmm6 to xmm13; in the AVX2 body (g_kavx 1) a vector
// is one ymm register: the vector stack in ymm0 to ymm2, the vector
// locals in ymm3 to ymm13.  xmm14 and xmm15 are scratch.
//
// The frame: rbp - 8 the caller's rbx, rbp - 16 to rbp - 40 the caller's
// r12 to r15, and local slot n, 32 bytes, at rbp - 96 - 32 * n.  The
// arguments lie above the return address as for every function.
//
// With --simd=auto a kernel has both bodies, the SSE2 one first, and its
// entry picks one by the word of the processor check, as the vector
// kernels do (x64_vk_routine): the lines of the kernel are read twice
// (do_endfunc), and g_fn_kb2 keeps, by the function number of the first
// body, the code offset of the second.
//
// Almost every instruction of whole numbers on x86-64 changes the flags,
// so a value in the flags goes into its register (x64_k_clobber) before
// one of those is written; mov, lea and the vector instructions leave
// the flags alone.

// The register of the k-th scalar local, -1 when it lives in the frame.
fn x64_k_sreg(k: i64) (r: i64)
{
    mut r = -1
    if k < 2 { mut r = 9 + k }
    if k >= 2 {
        if k < 6 { mut r = 10 + k }
    }
}

// The first register of the k-th vector local, -1 when it lives in the
// frame.
fn x64_k_vreg(k: i64) (r: i64)
{
    mut r = -1
    if g_kavx == 1 {
        if k < 11 { mut r = 3 + k }
    } else if k < 4 { mut r = 6 + 2 * k }
}

// The register of the scalar entry at depth d: rax, rcx, rdx, rsi, rdi,
// r8.
fn x64_k_treg(d: i64) (r: i64)
{
    mut r = d
    if d >= 3 { mut r = d + 3 }
}

// The first register of the vector entry at depth d.
fn x64_k_vtreg(d: i64) (r: i64)
{
    mut r = 2 * d
    if g_kavx == 1 { mut r = d }
}

// The place of local slot in the frame, from rbp.
fn x64_kslot_off(slot: i64) (r: i64)
{
    mut r = 0 - (96 + 32 * slot)
    if g_kreg == 1 { mut r = 0 - kreg_loff(slot) }
}

// The bytes the body takes below the saved rbx: r12 to r15 and the slots
// (known from phase 1; phase 1 itself uses no slots).
fn x64_k_frame() (r: i64)
{
    let n: i64 = 0
    mut n = 0
    if g_emit == 1 {
        mut n = __mem_load(g_fn_slots + g_scope * 8)
    }
    mut r = 56 + 32 * n
}

// The value in the flags into its register: an instruction that changes
// the flags comes next.
fn x64_k_clobber() (r: i64)
{
    if g_kpf_d >= 0 {
        mut r = ks_cset(g_kpf_d)
    }
    mut r = 0
}

// The condition code of x86-64 (the low 4 bits of jcc and setcc) for
// the aarch64 condition c (k_cond).
fn x64_cc(c: i64) (r: i64)
{
    mut r = 4
    if c == 1 { mut r = 5 }
    if c == 2 { mut r = 3 }
    if c == 3 { mut r = 2 }
    if c == 8 { mut r = 7 }
    if c == 9 { mut r = 6 }
    if c == 10 { mut r = 13 }
    if c == 11 { mut r = 12 }
    if c == 12 { mut r = 15 }
    if c == 13 { mut r = 14 }
}

// The REX prefix with REX.W w and the high bits of reg, index and base,
// when it has one of them or force is 1 (a byte register 4 to 7).
fn x64_k_rex(w: i64, reg: i64, idx: i64, base: i64, force: i64) (r: i64)
{
    let v: i64 = 0
    mut v = 0x40 | (w << 3) | (((reg >> 3) & 1) << 2) | (((idx >> 3) & 1) << 1) | ((base >> 3) & 1)
    if v != 0x40 {
        mut r = code8(v)
    } else if force == 1 { mut r = code8(v) }
    mut r = 0
}

// 1 for the byte registers that need a REX prefix (spl to dil).
fn x64_k_low8(reg: i64) (r: i64)
{
    mut r = 0
    if reg >= 4 {
        if reg < 8 { mut r = 1 }
    }
}

// An instruction on two registers: prefix pfx (0 for none), REX
// (w: 1 for REX.W, 2 for byte registers), the n bytes of v, ModRM with
// reg and rm.
fn x64_k_rr(pfx: i64, w: i64, n: i64, v: i64, reg: i64, rm: i64) (r: i64)
{
    let force: i64 = 0
    let ww: i64 = 0
    mut ww = w
    mut force = 0
    if w == 2 {
        mut ww = 0
        mut force = x64_k_low8(reg) | x64_k_low8(rm)
    }
    if pfx != 0 { mut r = code8(pfx) }
    mut r = x64_k_rex(ww, reg, 0, rm, force)
    mut r = xb(n, v)
    mut r = code8(0xC0 | ((reg & 7) << 3) | (rm & 7))
}

// ModRM (and SIB) and the displacement of [base + disp].
fn x64_k_modrm_mem(reg: i64, base: i64, disp: i64) (r: i64)
{
    let md: i64 = 0
    mut md = 2
    if disp >= -128 {
        if disp <= 127 { mut md = 1 }
    }
    if disp == 0 {
        if (base & 7) != 5 { mut md = 0 }
    }
    mut r = code8((md << 6) | ((reg & 7) << 3) | (base & 7))
    if (base & 7) == 4 { mut r = code8(0x24) }
    if md == 1 { mut r = code8(disp & 255) }
    if md == 2 { mut r = code32(disp) }
}

// An instruction with a register and the memory at [base + disp] (see
// x64_k_rr; w 2 is a byte register in reg).
fn x64_k_rm(pfx: i64, w: i64, n: i64, v: i64, reg: i64, base: i64, disp: i64) (r: i64)
{
    let force: i64 = 0
    let ww: i64 = 0
    mut ww = w
    mut force = 0
    if w == 2 {
        mut ww = 0
        mut force = x64_k_low8(reg)
    }
    if pfx != 0 { mut r = code8(pfx) }
    mut r = x64_k_rex(ww, reg, 0, base, force)
    mut r = xb(n, v)
    mut r = x64_k_modrm_mem(reg, base, disp)
}

// An instruction with a register and the memory at [base + idx * 2^sh +
// disp] (idx -1: none; see x64_k_rm).
fn x64_k_rmx(pfx: i64, w: i64, n: i64, v: i64, reg: i64, base: i64, idx: i64, sh: i64, disp: i64) (r: i64)
{
    let md: i64 = 0
    if idx < 0 {
        mut r = x64_k_rm(pfx, w, n, v, reg, base, disp)
    } else {
        mut md = 2
        if disp >= -128 {
            if disp <= 127 { mut md = 1 }
        }
        if disp == 0 {
            if (base & 7) != 5 { mut md = 0 }
        }
        if pfx != 0 { mut r = code8(pfx) }
        mut r = x64_k_rex(w, reg, idx, base, 0)
        mut r = xb(n, v)
        mut r = code8((md << 6) | ((reg & 7) << 3) | 4)
        mut r = code8((sh << 6) | ((idx & 7) << 3) | (base & 7))
        if md == 1 { mut r = code8(disp & 255) }
        if md == 2 { mut r = code32(disp) }
    }
    mut r = 0
}

// The load not written yet (KPO_LOAD) into register dst: of the type
// g_kpo_t from [a + b * 2^g_kpo_s + g_kpo_d] (b -1: no register).
// mov r64 ; movzx r32, byte ; movsxd ; mov r32 ; movsx r64, word ;
// movzx r32, word ; movsx r64, byte: none of them changes the flags.
fn x64_k_load(dst: i64, a: i64, b: i64) (r: i64)
{
    let ty: i64 = 0
    mut ty = g_kpo_t
    if ty == MT_I64 { mut r = x64_k_rmx(0, 1, 1, 0x8B, dst, a, b, g_kpo_s, g_kpo_d) }
    if ty == MT_U8 { mut r = x64_k_rmx(0, 0, 2, 0x0FB6, dst, a, b, g_kpo_s, g_kpo_d) }
    if ty == MT_I32 { mut r = x64_k_rmx(0, 1, 1, 0x63, dst, a, b, g_kpo_s, g_kpo_d) }
    if ty == MT_U32 { mut r = x64_k_rmx(0, 0, 1, 0x8B, dst, a, b, g_kpo_s, g_kpo_d) }
    if ty == MT_I16 { mut r = x64_k_rmx(0, 1, 2, 0x0FBF, dst, a, b, g_kpo_s, g_kpo_d) }
    if ty == MT_U16 { mut r = x64_k_rmx(0, 0, 2, 0x0FB7, dst, a, b, g_kpo_s, g_kpo_d) }
    if ty == MT_I8 { mut r = x64_k_rmx(0, 1, 2, 0x0FBE, dst, a, b, g_kpo_s, g_kpo_d) }
    mut r = 0
}

// lea dst, [base + idx * 2^sh + disp] (idx -1: none).
fn x64_k_lea(dst: i64, base: i64, idx: i64, sh: i64, disp: i64) (r: i64)
{
    let md: i64 = 0
    if idx < 0 {
        mut r = x64_k_rm(0, 1, 1, 0x8D, dst, base, disp)
    } else {
        mut md = 2
        if disp >= -128 {
            if disp <= 127 { mut md = 1 }
        }
        if disp == 0 {
            if (base & 7) != 5 { mut md = 0 }
        }
        mut r = x64_k_rex(1, dst, idx, base, 0)
        mut r = code8(0x8D)
        mut r = code8((md << 6) | ((dst & 7) << 3) | 4)
        mut r = code8((sh << 6) | ((idx & 7) << 3) | (base & 7))
        if md == 1 { mut r = code8(disp & 255) }
        if md == 2 { mut r = code32(disp) }
    }
}

// The three bytes of a VEX prefix: map mm (1 0F, 2 0F38, 3 0F3A), W w,
// the register vv (-1 for none), length l (0 for 128 bits, 1 for 256),
// pp (0 none, 1 66, 2 F3, 3 F2) and the high bits of reg, index and
// base.
fn x64_k_vexp(mm: i64, w: i64, vv: i64, l: i64, pp: i64, reg: i64, idx: i64, base: i64) (r: i64)
{
    let v: i64 = 0
    // vvvv holds the register inverted, 1111 when there is none
    mut v = 0
    if vv >= 0 { mut v = vv }
    mut r = code8(0xC4)
    mut r = code8(((((reg >> 3) & 1) ^ 1) << 7) | ((((idx >> 3) & 1) ^ 1) << 6) | ((((base >> 3) & 1) ^ 1) << 5) | mm)
    mut r = code8((w << 7) | (((v ^ 15) & 15) << 3) | (l << 2) | pp)
}

// A VEX instruction on registers.
fn x64_k_vrr(mm: i64, pp: i64, w: i64, l: i64, op: i64, reg: i64, vv: i64, rm: i64) (r: i64)
{
    mut r = x64_k_vexp(mm, w, vv, l, pp, reg, 0, rm)
    mut r = code8(op)
    mut r = code8(0xC0 | ((reg & 7) << 3) | (rm & 7))
}

// A VEX instruction with the memory at [base + disp].
fn x64_k_vrm(mm: i64, pp: i64, w: i64, l: i64, op: i64, reg: i64, vv: i64, base: i64, disp: i64) (r: i64)
{
    mut r = x64_k_vexp(mm, w, vv, l, pp, reg, 0, base)
    mut r = code8(op)
    mut r = x64_k_modrm_mem(reg, base, disp)
}

// The pp of VEX for the prefix pfx of an SSE instruction.
fn x64_k_pp(pfx: i64) (r: i64)
{
    mut r = 0
    if pfx == 0x66 { mut r = 1 }
    if pfx == 0xF3 { mut r = 2 }
    if pfx == 0xF2 { mut r = 3 }
}

// The SSE instruction 0F op (prefix pfx, REX.W w) on registers reg and
// rm: as it is in the SSE2 body, its VEX form of 128 bits in the AVX2
// body, where vv is the first source (-1 for none; the destination for
// an instruction that keeps the rest of it).
fn x64_k_sse(pfx: i64, w: i64, op: i64, reg: i64, rm: i64, vv: i64) (r: i64)
{
    if g_kavx == 1 {
        mut r = x64_k_vrr(1, x64_k_pp(pfx), w, 0, op, reg, vv, rm)
    } else {
        mut r = x64_k_rr(pfx, w, 2, 0x0F00 | op, reg, rm)
    }
}

// The same with the memory at [base + disp].
fn x64_k_ssem(pfx: i64, w: i64, op: i64, reg: i64, base: i64, disp: i64, vv: i64) (r: i64)
{
    if g_kavx == 1 {
        mut r = x64_k_vrm(1, x64_k_pp(pfx), w, 0, op, reg, vv, base, disp)
    } else {
        mut r = x64_k_rm(pfx, w, 2, 0x0F00 | op, reg, base, disp)
    }
}

// movq xmm<x>, r<g> and movq r<g>, xmm<x>.
fn x64_k_movq_to(x: i64, g: i64) (r: i64)
{
    mut r = x64_k_sse(0x66, 1, 0x6E, x, g, -1)
}

fn x64_k_movq_from(g: i64, x: i64) (r: i64)
{
    mut r = x64_k_sse(0x66, 1, 0x7E, x, g, -1)
}

// mov d, n (64 bits).
fn x64_k_mov(d: i64, n: i64) (r: i64)
{
    if d != n {
        mut r = x64_k_rr(0, 1, 1, 0x89, n, d)
    }
    mut r = 0
}

// mov d, v: a constant, by the shortest mov (no flags change).
fn x64_k_imm(d: i64, v: i64) (r: i64)
{
    let small: i64 = 0
    mut small = 0
    if v >= 0 {
        if v <= 4294967295 { mut small = 1 }
    }
    if small == 1 {
        // mov r32, imm32
        mut r = x64_k_rex(0, 0, 0, d, 0)
        mut r = code8(0xB8 | (d & 7))
        mut r = code32(v)
    } else {
        let neg32: i64 = 0
        mut neg32 = 0
        if v < 0 {
            if v >= -2147483648 { mut neg32 = 1 }
        }
        if neg32 == 1 {
            // mov r/m64, imm32 (sign-extended)
            mut r = x64_k_rex(1, 0, 0, d, 0)
            mut r = code8(0xC7)
            mut r = code8(0xC0 | (d & 7))
            mut r = code32(v)
        } else {
            // mov r64, imm64
            mut r = x64_k_rex(1, 0, 0, d, 0)
            mut r = code8(0xB8 | (d & 7))
            mut r = code64(v)
        }
    }
    mut r = 0
}

// The vector at register n into register d (both of a pair in the SSE2
// body).
fn x64_kv_mov(d: i64, n: i64) (r: i64)
{
    if d != n {
        if g_kavx == 1 {
            // vmovaps ymm<d>, ymm<n>
            mut r = x64_k_vrr(1, 0, 0, 1, 0x28, d, -1, n)
        } else {
            // movaps xmm<d>, xmm<n> ; movaps xmm<d+1>, xmm<n+1>
            mut r = x64_k_rr(0, 0, 2, 0x0F28, d, n)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, d + 1, n + 1)
        }
    }
    mut r = 0
}

// cmp a, b, or cmp a, #b when imm is 1.
fn x64_k_cmp(a: i64, b: i64, imm: i64) (r: i64)
{
    if imm == 1 {
        if b < 128 {
            // cmp r/m64, imm8
            mut r = x64_k_rr(0, 1, 1, 0x83, 7, a)
            mut r = code8(b)
        } else {
            mut r = x64_k_rr(0, 1, 1, 0x81, 7, a)
            mut r = code32(b)
        }
    } else {
        mut r = x64_k_rr(0, 1, 1, 0x39, b, a)
    }
}

// setcc d8 ; movzx d32, d8 (no flags change).
fn x64_k_cset(d: i64, c: i64) (r: i64)
{
    mut r = x64_k_rr(0, 2, 2, 0x0F90 | x64_cc(c), 0, d)
    mut r = x64_k_rr(0, 2, 2, 0x0FB6, d, d)
}

// jcc rel32 or jmp rel32 to the code offset target.
fn x64_k_jcc(c: i64, target: i64) (r: i64)
{
    mut r = code8(0x0F)
    mut r = code8(0x80 | x64_cc(c))
    mut r = x64_rel32(target)
}

fn x64_k_jmp(target: i64) (r: i64)
{
    mut r = code8(0xE9)
    mut r = x64_rel32(target)
}

// The start of a kernel.  The entry: push rbp ; mov rbp, rsp ; push rbx ;
// lea rbx, [rip + data], then with two bodies the choice between them;
// the start of a body: room for r12 to r15 and the slots, r12 to r15
// saved, the slots and the scalar locals 0.
fn x64_k_begin() (r: i64)
{
    let word: i64 = 0
    if g_kb_body < 2 {
        mut g_kavx = 0
        if g_simd == 2 { mut g_kavx = 1 }
        mut r = xb(5, 0x554889E553)
        mut r = xb(3, 0x488D1D)
        mut r = reloc(2, 0)
        mut r = code32(0)
        if g_simd == 0 {
            // start: mov eax, [rbx + word] ; cmp eax, 2 ; je avx2 ;
            // cmp eax, 1 ; je sse2 ; call check ; mov [rbx + word], eax ;
            // jmp start ; sse2: (the SSE2 body) ; avx2: (the AVX2 body)
            mut g_vk_word = 1
            mut g_kb_body = 1
            mut g_kb_scope1 = g_scope
            mut g_kb_pos = g_pos
            mut g_kb_line = g_line
            mut g_kb_err = g_errors
            mut word = vk_word_off()
            mut r = xb(2, 0x8B83)
            mut r = code32(word)
            mut r = xb(3, 0x83F802)
            mut r = xb(2, 0x0F84)
            mut r = x64_rel32(__mem_load(g_fn_kb2 + g_scope * 8))
            mut r = xb(3, 0x83F801)
            mut r = xb(2, 0x740D)
            mut r = code8(0xE8)
            mut r = x64_rel32(g_vk_cpu_off)
            mut r = xb(2, 0x8983)
            mut r = code32(word)
            mut r = xb(2, 0xEBDF)
        }
    }
    // sub rsp, frame
    mut r = xb(3, 0x4881EC)
    mut r = code32(x64_k_frame())
    // mov [rbp - 16], r12 ; mov [rbp - 24], r13 ; mov [rbp - 32], r14 ;
    // mov [rbp - 40], r15
    mut r = xb(4, 0x4C8965F0)
    mut r = xb(4, 0x4C896DE8)
    mut r = xb(4, 0x4C8975E0)
    mut r = xb(4, 0x4C897DD8)
    // the slots, when a local in them is read before it is set (see
    // "Places of the locals"): mov rdi, rsp ; xor eax, eax ;
    // mov ecx, words ; rep stosq
    if g_kw_zfr == 1 {
        mut r = xb(5, 0x4889E731C0)
        mut r = code8(0xB9)
        mut r = code32((x64_k_frame() - 56) / 8)
        mut r = xb(3, 0xF348AB)
    }
    // xor r8d, r8d, and xor r<local>d, r<local>d for the registers of
    // the locals that are read before they are set (r9, r10, r12 to
    // r15; see "Places of the locals")
    mut r = xb(3, 0x4531C0)
    if (g_kw_zero & 1) == 1 { mut r = xb(3, 0x4531C9) }
    if ((g_kw_zero >> 1) & 1) == 1 { mut r = xb(3, 0x4531D2) }
    if ((g_kw_zero >> 2) & 1) == 1 { mut r = xb(3, 0x4531E4) }
    if ((g_kw_zero >> 3) & 1) == 1 { mut r = xb(3, 0x4531ED) }
    if ((g_kw_zero >> 4) & 1) == 1 { mut r = xb(3, 0x4531F6) }
    if ((g_kw_zero >> 5) & 1) == 1 { mut r = xb(3, 0x4531FF) }
    mut r = 0
}

// The return of a kernel, its result in rax (and rdx): r12 to r15 back,
// (vzeroupper in the AVX2 body,) then the end of a function.
fn x64_k_return() (r: i64)
{
    if g_kreg == 1 {
        mut r = x64_r_return()
    } else {
    // mov r12, [rbp - 16] ; mov r13, [rbp - 24] ; mov r14, [rbp - 32] ;
    // mov r15, [rbp - 40]
    mut r = xb(4, 0x4C8B65F0)
    mut r = xb(4, 0x4C8B6DE8)
    mut r = xb(4, 0x4C8B75E0)
    mut r = xb(4, 0x4C8B7DD8)
    if g_kavx == 1 {
        mut r = xb(3, 0xC5F877)
    }
    mut r = x64_epilogue()
    }
    mut r = 0
}

// "param" in a kernel: argument number index from the caller's stack
// into its local.
fn x64_k_param(index: i64) (r: i64)
{
    let np: i64 = 0
    let off: i64 = 0
    let reg: i64 = 0
    // the number of parameters from the lines of the kernel (kern_weigh),
    // which both phases know: the offset decides the size of the code
    mut np = g_kw_np
    if np <= index {
        mut np = index + 1
    }
    mut off = 16 + 8 * (np - 1 - index)
    mut reg = kslot_reg(index)
    if reg >= 0 {
        // mov r<reg>, [rbp + off]
        mut r = x64_k_rm(0, 1, 1, 0x8B, reg, 5, off)
    } else {
        // mov r11, [rbp + off] ; mov [rbp + slot], r11
        mut r = x64_k_rm(0, 1, 1, 0x8B, 11, 5, off)
        mut r = x64_k_rm(0, 1, 1, 0x89, 11, 5, x64_kslot_off(index))
    }
    mut r = 0
}

// dst = t op u for the two-operand instructions of whole numbers.
fn x64_k_binop(op: i64, dst: i64, t: i64, u: i64) (r: i64)
{
    let opc: i64 = 0
    let comm: i64 = 0
    mut r = x64_k_clobber()
    // add, or, and, xor r/m64, r64 (the commutative ones), and sub
    mut opc = 0
    mut comm = 1
    if op == INS_I64_ADD { mut opc = 0x01 }
    if op == INS_I64_OR { mut opc = 0x09 }
    if op == INS_I64_AND { mut opc = 0x21 }
    if op == INS_I64_XOR { mut opc = 0x31 }
    if op == INS_I64_SUB {
        mut opc = 0x29
        mut comm = 0
    }
    if opc != 0 {
        if dst == t {
            mut r = x64_k_rr(0, 1, 1, opc, u, dst)
        } else if dst == u {
            if comm == 1 {
                mut r = x64_k_rr(0, 1, 1, opc, t, dst)
            } else {
                // mov r11, t ; sub r11, u ; mov dst, r11
                mut r = x64_k_mov(11, t)
                mut r = x64_k_rr(0, 1, 1, opc, u, 11)
                mut r = x64_k_mov(dst, 11)
            }
        } else if op == INS_I64_ADD {
            // lea dst, [t + u]
            mut r = x64_k_lea(dst, t, u, 0, 0)
        } else {
            mut r = x64_k_mov(dst, t)
            mut r = x64_k_rr(0, 1, 1, opc, u, dst)
        }
    }
    if op == INS_I64_MUL {
        // imul dst, src
        if dst == t {
            mut r = x64_k_rr(0, 1, 2, 0x0FAF, dst, u)
        } else if dst == u {
            mut r = x64_k_rr(0, 1, 2, 0x0FAF, dst, t)
        } else {
            mut r = x64_k_mov(dst, t)
            mut r = x64_k_rr(0, 1, 2, 0x0FAF, dst, u)
        }
    }
    if op >= INS_I64_SHL {
        if op <= INS_I64_SHR_U {
            // the count in cl: mov r11, t ; (push rcx ; mov rcx, u ;)
            // shl (sar, shr) r11, cl ; (pop rcx ;) mov dst, r11
            mut r = x64_k_mov(11, t)
            if u != 1 {
                mut r = code8(0x51)
                mut r = x64_k_mov(1, u)
            }
            if op == INS_I64_SHL { mut r = x64_k_rr(0, 1, 1, 0xD3, 4, 11) }
            if op == INS_I64_SHR { mut r = x64_k_rr(0, 1, 1, 0xD3, 7, 11) }
            if op == INS_I64_SHR_U { mut r = x64_k_rr(0, 1, 1, 0xD3, 5, 11) }
            if u != 1 {
                mut r = code8(0x59)
            }
            mut r = x64_k_mov(dst, 11)
        }
    }
    if k_is_div(op) == 1 {
        // mov r11, u ; push rax ; push rdx ; mov rax, t ; idiv r11
        // (x64_idiv; or xor edx, edx ; div r11) ; mov r11, rax (rdx) ;
        // pop rdx ; pop rax ; mov dst, r11
        mut r = x64_k_mov(11, u)
        mut r = xb(2, 0x5052)
        mut r = x64_k_mov(0, t)
        if op <= INS_I64_REM {
            mut r = x64_idiv(11)
        } else {
            mut r = xb(2, 0x31D2)
            mut r = xb(3, 0x49F7F3)
        }
        if op == INS_I64_DIV { mut r = x64_k_mov(11, 0) }
        if op == INS_I64_DIV_U { mut r = x64_k_mov(11, 0) }
        if op == INS_I64_REM { mut r = x64_k_mov(11, 2) }
        if op == INS_I64_REM_U { mut r = x64_k_mov(11, 2) }
        mut r = xb(2, 0x5A58)
        mut r = x64_k_mov(dst, 11)
    }
    mut r = 0
}

// The result not written yet (g_kpo) into register dst.
fn x64_k_po_write(dst: i64) (r: i64)
{
    let op: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut op = g_kpo_op
    mut a = g_kpo_a
    mut b = g_kpo_b
    if op == KPO_SHL {
        // mov dst, a ; shl dst, b
        mut r = x64_k_clobber()
        mut r = x64_k_mov(dst, a)
        mut r = x64_k_rr(0, 1, 1, 0xC1, 4, dst)
        mut r = code8(b)
    }
    if op == KPO_SHR_U {
        // mov dst, a ; shr dst, b
        mut r = x64_k_clobber()
        mut r = x64_k_mov(dst, a)
        mut r = x64_k_rr(0, 1, 1, 0xC1, 5, dst)
        mut r = code8(b)
    }
    if op == KPO_LOW {
        if b == 32 {
            // mov dst (32 bits), a: the upper half is 0
            mut r = x64_k_rr(0, 0, 1, 0x8B, dst, a)
        } else if b < 32 {
            // mov dst, a ; and dst, 2^b - 1 (in 8 or 32 bits)
            mut r = x64_k_clobber()
            mut r = x64_k_mov(dst, a)
            if b < 8 {
                mut r = x64_k_rr(0, 1, 1, 0x83, 4, dst)
                mut r = code8((1 << b) - 1)
            } else {
                mut r = x64_k_rr(0, 1, 1, 0x81, 4, dst)
                mut r = code32((1 << b) - 1)
            }
        } else {
            // mov dst, a ; shl dst, 64 - b ; shr dst, 64 - b
            mut r = x64_k_clobber()
            mut r = x64_k_mov(dst, a)
            mut r = x64_k_rr(0, 1, 1, 0xC1, 4, dst)
            mut r = code8(64 - b)
            mut r = x64_k_rr(0, 1, 1, 0xC1, 5, dst)
            mut r = code8(64 - b)
        }
    }
    if op == KPO_LOAD {
        mut r = x64_k_load(dst, a, b)
    }
    if op == KPO_ADD_SHL {
        if g_kpo_s <= 3 {
            // lea dst, [a + b * 2^s]
            mut r = x64_k_lea(dst, a, b, g_kpo_s, 0)
        } else {
            // mov r11, b ; shl r11, s ; lea dst, [a + r11]
            mut r = x64_k_clobber()
            mut r = x64_k_mov(11, b)
            mut r = x64_k_rr(0, 1, 1, 0xC1, 4, 11)
            mut r = code8(g_kpo_s)
            mut r = x64_k_lea(dst, a, 11, 0, 0)
        }
    }
    if op < KPO_SHL {
        if g_kpo_i == 1 {
            // lea dst, [a + b] (or a - b)
            if op == INS_I64_ADD {
                mut r = x64_k_lea(dst, a, -1, 0, b)
            } else {
                mut r = x64_k_lea(dst, a, -1, 0, 0 - b)
            }
        } else {
            mut r = x64_k_binop(op, dst, a, b)
        }
    }
    mut r = 0
}

// The vector result not written yet (g_kvpo) into the registers from
// dst on: addps, subps, mulps, divps, paddd, psubd or pxor, or the
// instructions of i32x8.rotl.
fn x64_kv_po_write(dst: i64) (r: i64)
{
    let opc: i64 = 0
    let s: i64 = 0
    let q: i64 = 0
    let h: i64 = 0
    let d: i64 = 0
    mut s = g_kvpo_a
    mut q = g_kvpo_b
    if g_kvpo_op == INS_F32X8_ADD { mut opc = 0x58 }
    if g_kvpo_op == INS_F32X8_SUB { mut opc = 0x5C }
    if g_kvpo_op == INS_F32X8_MUL { mut opc = 0x59 }
    if g_kvpo_op == INS_F32X8_DIV { mut opc = 0x5E }
    let pfx: i64 = 0
    if g_kvpo_op >= INS_I32X8_ADD {
        mut pfx = 0x66
        if g_kvpo_op == INS_I32X8_ADD { mut opc = 0xFE }
        if g_kvpo_op == INS_I32X8_SUB { mut opc = 0xFA }
        if g_kvpo_op == INS_I32X8_XOR { mut opc = 0xEF }
    }
    if g_kvpo_op == INS_I32X8_ROTL {
        mut r = x64_kv_rotl(dst, s, g_kvpo_i)
    } else if g_kavx == 1 {
        // vop ymm<dst>, ymm<s>, ymm<q>
        mut r = x64_k_vrr(1, x64_k_pp(pfx), 0, 1, opc, dst, s, q)
    } else {
        mut h = 0
        while h < 2 {
            mut d = dst + h
            if d == s + h {
                mut r = x64_k_rr(pfx, 0, 2, 0x0F00 | opc, d, q + h)
            } else if d == q + h {
                // movaps xmm14, s ; op xmm14, q ; movaps d, xmm14
                mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, s + h)
                mut r = x64_k_rr(pfx, 0, 2, 0x0F00 | opc, 14, q + h)
                mut r = x64_k_rr(0, 0, 2, 0x0F28, d, 14)
            } else {
                mut r = x64_k_rr(0, 0, 2, 0x0F28, d, s + h)
                mut r = x64_k_rr(pfx, 0, 2, 0x0F00 | opc, d, q + h)
            }
            mut h = h + 1
        }
    }
    mut r = 0
}

// i32x8.rotl: the bits of every lane of the vector s turned left by k,
// into dst.
fn x64_kv_rotl(dst: i64, s: i64, k: i64) (r: i64)
{
    let h: i64 = 0
    if g_kavx == 1 {
        if k == 16 {
            // vpshuflw (vpshufhw) ymm<dst>: the two halves of each lane
            mut r = x64_k_vrr(1, 3, 0, 1, 0x70, dst, -1, s)
            mut r = code8(0xB1)
            mut r = x64_k_vrr(1, 2, 0, 1, 0x70, dst, -1, dst)
            mut r = code8(0xB1)
        } else {
            // vpslld ymm14, ymm<s>, k ; vpsrld ymm<dst>, ymm<s>, 32 - k ;
            // vpor ymm<dst>, ymm<dst>, ymm14
            mut r = x64_k_vrr(1, 1, 0, 1, 0x72, 6, 14, s)
            mut r = code8(k)
            mut r = x64_k_vrr(1, 1, 0, 1, 0x72, 2, dst, s)
            mut r = code8(32 - k)
            mut r = x64_k_vrr(1, 1, 0, 1, 0xEB, dst, dst, 14)
        }
    } else {
        mut h = 0
        while h < 2 {
            if k == 16 {
                // pshuflw, pshufhw
                mut r = x64_k_rr(0xF2, 0, 2, 0x0F70, dst + h, s + h)
                mut r = code8(0xB1)
                mut r = x64_k_rr(0xF3, 0, 2, 0x0F70, dst + h, dst + h)
                mut r = code8(0xB1)
            } else {
                // movaps xmm14, s ; movaps d, s ; pslld xmm14, k ;
                // psrld d, 32 - k ; por d, xmm14
                mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, s + h)
                if dst != s {
                    mut r = x64_k_rr(0, 0, 2, 0x0F28, dst + h, s + h)
                }
                mut r = x64_k_rr(0x66, 0, 2, 0x0F72, 6, 14)
                mut r = code8(k)
                mut r = x64_k_rr(0x66, 0, 2, 0x0F72, 2, dst + h)
                mut r = code8(32 - k)
                mut r = x64_k_rr(0x66, 0, 2, 0x0FEB, dst + h, 14)
            }
            mut h = h + 1
        }
    }
    mut r = 0
}

// The scalar local slot onto the operand stack.
fn x64_k_push_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let d: i64 = 0
    mut reg = kslot_reg(slot)
    mut d = k_push()
    if reg >= 0 {
        __mem_store(g_ks_al + d * 8, reg)
    } else {
        // mov T(d), [rbp + slot] (in a copy of a loop: where il_mbase
        // and il_moff say)
        mut r = x64_k_rm(0, 1, 1, 0x8B, kern_treg(d), il_mbase(slot), il_moff(slot))
    }
    mut r = 0
}

// The top of the operand stack into the scalar local slot.
fn x64_k_pop_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let d: i64 = 0
    let al: i64 = 0
    let v: i64 = 0
    mut reg = kslot_reg(slot)
    mut d = g_kd - 1
    if d < 0 {
        mut r = k_pop()
    } else {
        if reg >= 0 {
            mut al = __mem_load(g_ks_al + d * 8)
            if g_kpo == 1 {
                // the result straight into the local
                mut r = ks_unalias(reg)
                mut r = ks_po_write(reg)
                mut al = reg
            }
            if al != reg {
                mut r = ks_unalias(reg)
                if g_kpc == 1 {
                    mut r = ks_cmp()
                }
                if g_kpf_d == d {
                    mut r = x64_k_cset(reg, g_kpf_c)
                    mut g_kpf_d = -1
                } else if al >= 0 {
                    mut r = x64_k_mov(reg, al)
                } else if __mem_load(g_ks_ck + d * 8) == 1 {
                    mut r = x64_k_imm(reg, __mem_load(g_ks_cv + d * 8))
                } else {
                    mut r = x64_k_mov(reg, kern_treg(d))
                }
            }
        } else {
            // mov [rbp + slot], v
            mut v = ks_reg(d)
            mut r = x64_k_rm(0, 1, 1, 0x89, v, il_mbase(slot), il_moff(slot))
        }
        mut r = k_pop()
    }
    mut r = 0
}

// movups (load 1: from memory, 0: to memory) of the vector at register
// p and [base + off].
fn x64_kv_mem(load: i64, p: i64, base: i64, off: i64) (r: i64)
{
    let opc: i64 = 0
    mut opc = 0x11
    if load == 1 { mut opc = 0x10 }
    if g_kavx == 1 {
        mut r = x64_k_vrm(1, 0, 0, 1, opc, p, -1, base, off)
    } else {
        mut r = x64_k_rm(0, 0, 2, 0x0F00 | opc, p, base, off)
        mut r = x64_k_rm(0, 0, 2, 0x0F00 | opc, p + 1, base, off + 16)
    }
}

// The vector local slot onto the vector stack.
fn x64_kv_push_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let p: i64 = 0
    mut reg = kslot_reg(slot)
    mut p = kv_push()
    if reg >= 0 {
        __mem_store(g_kv_al + p * 8, reg)
    } else {
        mut r = x64_kv_mem(1, kern_vtreg(p), 5, x64_kslot_off(slot))
    }
    mut r = 0
}

// The top of the vector stack into the vector local slot.
fn x64_kv_pop_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let p: i64 = 0
    let src: i64 = 0
    mut reg = kslot_reg(slot)
    mut p = g_kvd - 1
    if p < 0 {
        mut r = kv_pop()
    } else {
        if reg >= 0 {
            if g_kvpo == 1 {
                // the result straight into the local
                mut r = kv_unalias(reg)
                mut r = kv_po_write(reg)
                __mem_store(g_kv_al + p * 8, reg)
            }
            if __mem_load(g_kv_al + p * 8) != reg {
                mut r = kv_unalias(reg)
                mut src = kv_reg(p)
                mut r = x64_kv_mov(reg, src)
            }
        } else {
            mut r = x64_kv_mem(0, kv_reg(p), 5, x64_kslot_off(slot))
        }
        mut r = kv_pop()
    }
    mut r = 0
}

// frame_new of the local of bytes in slot (see a64_k_frame_new): its
// address into the register of a new entry of the stack, and its bytes
// 0, 16 at a time.  The slots of a local of bytes lie downwards from its
// own, so its first byte is that of its last slot.
fn x64_k_frame_new(slot: i64) (r: i64)
{
    let d: i64 = 0
    let t: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let head: i64 = 0
    mut r = x64_k_clobber()
    mut d = k_push()
    mut t = kern_treg(d)
    mut n = kslot_bytes(slot)
    if g_il_mode == 2 && il_s(slot, IS_OFF) != 0 {
        mut r = il_lea(t, il_creg(), il_s(slot, IS_OFF) - 1)
    } else {
        mut r = il_lea(t, 5, x64_kslot_off(slot + n / 32 - 1))
    }
    // pxor xmm15, xmm15
    mut r = x64_k_sse(0x66, 0, 0xEF, 15, 15, 15)
    if n <= 256 {
        // movdqu [t + 16 * i], xmm15
        mut i = 0
        while i < n / 16 {
            mut r = x64_k_ssem(0xF3, 0, 0x7F, 15, t, i * 16, -1)
            mut i = i + 1
        }
    } else {
        // lea r11, [t + n] ; loop: movdqu [t], xmm15 ; add t, 16 ;
        // cmp t, r11 ; jb loop ; sub t, n
        mut r = il_lea(11, t, n)
        mut head = g_code_pos
        mut r = x64_k_ssem(0xF3, 0, 0x7F, 15, t, 0, -1)
        mut r = x64_k_rr(0, 1, 1, 0x83, 0, t)
        mut r = code8(16)
        mut r = x64_k_cmp(t, 11, 0)
        mut r = x64_k_jcc(3, head)
        mut r = x64_k_rr(0, 1, 1, 0x81, 5, t)
        mut r = code32(n)
    }
    mut r = ks_set(d)
}

// The memory instructions in a kernel: the address in a register, the
// offset in g_a.
fn x64_k_memory(op: i64) (r: i64)
{
    let ty: i64 = 0
    let d: i64 = 0
    let t: i64 = 0
    let v: i64 = 0
    let b: i64 = 0
    mut ty = mem_type(op)
    if (op & 1) == 1 {
        // in the interleaved copy of a loop: a load that waits
        mut d = il_wait_here()
        if d > 0 { mut r = il_wait(d) }
        mut d = k_top()
        mut b = ks_reg(d)
        mut t = kern_treg(d)
        // mov r64 ; movzx r32, byte ; movsxd ; mov r32 ; movsx r64, word ;
        // movzx r32, word ; movsx r64, byte
        if ty == MT_I64 { mut r = x64_k_rm(0, 1, 1, 0x8B, t, b, g_a) }
        if ty == MT_U8 { mut r = x64_k_rm(0, 0, 2, 0x0FB6, t, b, g_a) }
        if ty == MT_I32 { mut r = x64_k_rm(0, 1, 1, 0x63, t, b, g_a) }
        if ty == MT_U32 { mut r = x64_k_rm(0, 0, 1, 0x8B, t, b, g_a) }
        if ty == MT_I16 { mut r = x64_k_rm(0, 1, 2, 0x0FBF, t, b, g_a) }
        if ty == MT_U16 { mut r = x64_k_rm(0, 0, 2, 0x0FB7, t, b, g_a) }
        if ty == MT_I8 { mut r = x64_k_rm(0, 1, 2, 0x0FBE, t, b, g_a) }
        if ty == MT_F32 {
            // cvtss2sd xmm14, [b + off] ; movq t, xmm14
            mut r = x64_k_ssem(0xF3, 0, 0x5A, 14, b, g_a, 14)
            mut r = x64_k_movq_from(t, 14)
        }
        if ty == MT_BF16 {
            // movzx t32, word [b + off] ; movd xmm14, t32 ;
            // pslld xmm14, 16 ; cvtss2sd xmm14, xmm14 ; movq t, xmm14
            mut r = x64_k_rm(0, 0, 2, 0x0FB7, t, b, g_a)
            mut r = x64_k_sse(0x66, 0, 0x6E, 14, t, -1)
            mut r = x64_k_sse(0x66, 0, 0x72, 6, 14, 14)
            mut r = code8(16)
            mut r = x64_k_sse(0xF3, 0, 0x5A, 14, 14, 14)
            mut r = x64_k_movq_from(t, 14)
        }
        mut r = ks_set(d)
    } else {
        if ty == MT_BF16 {
            // the code below changes the flags and v
            mut r = ks_flags()
            mut v = ks_own(g_kd - 1)
        } else {
            mut v = ks_reg(g_kd - 1)
        }
        mut b = ks_reg(g_kd - 2)
        mut r = k_pop()
        mut r = k_pop()
        // mov m64 ; mov m8 ; mov m32 ; mov m16
        if ty == MT_I64 { mut r = x64_k_rm(0, 1, 1, 0x89, v, b, g_a) }
        if ty == MT_U8 { mut r = x64_k_rm(0, 2, 1, 0x88, v, b, g_a) }
        if ty == MT_I32 { mut r = x64_k_rm(0, 0, 1, 0x89, v, b, g_a) }
        if ty == MT_I16 { mut r = x64_k_rm(0x66, 0, 1, 0x89, v, b, g_a) }
        if ty >= 11 {
            // movq xmm14, v ; cvtsd2ss xmm14, xmm14
            mut r = x64_k_movq_to(14, v)
            mut r = x64_k_sse(0xF2, 0, 0x5A, 14, 14, 14)
        }
        if ty == MT_F32 {
            // movss [b + off], xmm14
            mut r = x64_k_ssem(0xF3, 0, 0x11, 14, b, g_a, -1)
        }
        if ty == MT_BF16 {
            // As x64_store: the upper half rounded to nearest even, a NaN
            // quiet.  movd r11d, xmm14 ; mov v32, r11d ; shr v32, 16 ;
            // and v32, 1 ; lea v32, [r11 + v + 0x7fff] ; shr v32, 16 ;
            // ucomiss xmm14, xmm14 ; jnp done ; mov v32, r11d ;
            // shr v32, 16 ; or v32, 0x40 ; done: mov [b + off], v16
            mut r = x64_k_sse(0x66, 0, 0x7E, 14, 11, -1)
            mut r = x64_k_rr(0, 0, 1, 0x89, 11, v)
            mut r = x64_k_rr(0, 0, 1, 0xC1, 5, v)
            mut r = code8(16)
            mut r = x64_k_rr(0, 0, 1, 0x83, 4, v)
            mut r = code8(1)
            // lea v32, [r11 + v + 0x7fff]: REX (R, X from v; B) 8D 94 SIB disp32
            mut r = x64_k_rex(0, v, v, 11, 0)
            mut r = code8(0x8D)
            mut r = code8(0x84 | ((v & 7) << 3))
            mut r = code8(((v & 7) << 3) | 3)
            mut r = code32(0x7FFF)
            mut r = x64_k_rr(0, 0, 1, 0xC1, 5, v)
            mut r = code8(16)
            mut r = x64_k_sse(0, 0, 0x2E, 14, 14, -1)
            // jnp: 7B, over the next 3 + 3 + 3 (or 4) bytes
            mut r = code8(0x7B)
            mut t = 3
            if v >= 8 { mut t = 4 }
            mut r = code8(3 + t + t)
            mut r = x64_k_rr(0, 0, 1, 0x89, 11, v)
            mut r = x64_k_rr(0, 0, 1, 0xC1, 5, v)
            mut r = code8(16)
            mut r = x64_k_rr(0, 0, 1, 0x83, 1, v)
            mut r = code8(0x40)
            mut r = x64_k_rm(0x66, 0, 1, 0x89, v, b, g_a)
        }
    }
    mut r = 0
}

// The builtins a kernel may call (see a64_k_builtin).
fn x64_k_builtin() (r: i64)
{
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let k: i64 = 0
    let done: i64 = 0
    let target: i64 = 0
    mut done = 0
    mut r = ks_flags()
    if g_a >= BI_FADD {
        if g_a <= BI_FDIV {
            if g_b != 2 { mut r = fail_count(2) }
            mut u = ks_reg(g_kd - 1)
            mut d = g_kd - 2
            mut t = ks_reg(d)
            mut r = k_pop()
            // movq xmm14, t ; movq xmm15, u ; op xmm14, xmm15 ;
            // movq T(d), xmm14
            mut r = x64_k_movq_to(14, t)
            mut r = x64_k_movq_to(15, u)
            if g_a == BI_FADD { mut r = x64_k_sse(0xF2, 0, 0x58, 14, 15, 14) }
            if g_a == BI_FSUB { mut r = x64_k_sse(0xF2, 0, 0x5C, 14, 15, 14) }
            if g_a == BI_FMUL { mut r = x64_k_sse(0xF2, 0, 0x59, 14, 15, 14) }
            if g_a == BI_FDIV { mut r = x64_k_sse(0xF2, 0, 0x5E, 14, 15, 14) }
            mut r = x64_k_movq_from(kern_treg(d), 14)
            mut r = ks_set(d)
            mut done = 1
        }
    }
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            if g_b != 2 { mut r = fail_count(2) }
            mut r = x64_k_clobber()
            mut u = ks_reg(g_kd - 1)
            mut d = g_kd - 2
            mut t = ks_reg(d)
            mut r = k_pop()
            mut r = x64_k_movq_to(14, t)
            mut r = x64_k_movq_to(15, u)
            mut u = kern_treg(d)
            if g_a == BI_FEQ {
                // cmpeqsd xmm14, xmm15 ; movq T(d), xmm14 ; and T(d), 1
                mut r = x64_k_sse(0xF2, 0, 0xC2, 14, 15, 14)
                mut r = code8(0)
                mut r = x64_k_movq_from(u, 14)
                mut r = x64_k_rr(0, 1, 1, 0x83, 4, u)
                mut r = code8(1)
            } else {
                // as in x64_float_builtin: ucomisd ; seta or setae ; movzx
                if g_a <= BI_FLE {
                    mut r = x64_k_sse(0x66, 0, 0x2E, 15, 14, -1)
                } else {
                    mut r = x64_k_sse(0x66, 0, 0x2E, 14, 15, -1)
                }
                mut k = 0x0F97
                if (g_a & 1) == 0 { mut k = 0x0F93 }
                mut r = x64_k_rr(0, 2, 2, k, 0, u)
                mut r = x64_k_rr(0, 2, 2, 0x0FB6, u, u)
            }
            mut r = ks_set(d)
            mut done = 1
        }
    }
    if g_b == 1 {
        mut d = g_kd - 1
        if d >= 0 {
            mut t = ks_reg(d)
            mut u = kern_treg(d)
        }
    }
    if g_a == BI_F2I {
        if g_b != 1 { mut r = fail_count(1) }
        // movq xmm14, t ; cvttsd2si u, xmm14
        mut r = x64_k_clobber()
        mut r = x64_k_movq_to(14, t)
        mut r = x64_k_sse(0xF2, 1, 0x2C, u, 14, -1)
        // a float out of range and NaN, as in x64_float_builtin:
        // cmp u, 1 ; jno done ; xorps xmm15, xmm15 ; ucomisd xmm14, xmm15 ;
        // jp nan ; jbe done ; dec u ; jmp done ; nan: xor u, u ; done:
        mut r = x64_k_rr(0, 1, 1, 0x83, 7, u)
        // (xorps has 5 bytes in the AVX2 body, 4 in the other)
        mut r = xb(3, 0x017115 + g_kavx)
        mut r = x64_k_sse(0, 0, 0x57, 15, 15, 15)
        mut r = x64_k_sse(0x66, 0, 0x2E, 14, 15, -1)
        mut r = xb(4, 0x7A077608)
        mut r = x64_k_rr(0, 1, 1, 0xFF, 1, u)
        mut r = xb(2, 0xEB03)
        mut r = x64_k_rr(0, 1, 1, 0x31, u, u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_I2F {
        if g_b != 1 { mut r = fail_count(1) }
        // cvtsi2sd xmm14, t ; movq u, xmm14
        mut r = x64_k_sse(0xF2, 1, 0x2A, 14, t, 14)
        mut r = x64_k_movq_from(u, 14)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_F32_ROUND {
        if g_b != 1 { mut r = fail_count(1) }
        // movq xmm14, t ; cvtsd2ss xmm14, xmm14 ; cvtss2sd xmm14, xmm14 ;
        // movq u, xmm14
        mut r = x64_k_movq_to(14, t)
        mut r = x64_k_sse(0xF2, 0, 0x5A, 14, 14, 14)
        mut r = x64_k_sse(0xF3, 0, 0x5A, 14, 14, 14)
        mut r = x64_k_movq_from(u, 14)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_FSQRT {
        if g_b != 1 { mut r = fail_count(1) }
        // movq xmm14, t ; sqrtsd xmm14, xmm14 ; movq u, xmm14
        mut r = x64_k_movq_to(14, t)
        mut r = x64_k_sse(0xF2, 0, 0x51, 14, 14, 14)
        mut r = x64_k_movq_from(u, 14)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_POPCOUNT {
        if g_b != 1 { mut r = fail_count(1) }
        // popcnt u, t
        mut r = x64_k_clobber()
        mut r = x64_k_rr(0xF3, 1, 2, 0x0FB8, u, t)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_CLZ || g_a == BI_CTZ {
        if g_b != 1 { mut r = fail_count(1) }
        // bsr r11, t (bsf for ctz) ; mov u, 127 (64) ; cmovnz u, r11 ;
        // xor u, 63 (clz only).  Of 0 the scan sets the zero flag and
        // leaves r11 as it was, and mov changes no flag.
        mut r = x64_k_clobber()
        if g_a == BI_CLZ {
            mut r = x64_k_rr(0, 1, 2, 0x0FBD, 11, t)
            mut r = x64_k_imm(u, 127)
        } else {
            mut r = x64_k_rr(0, 1, 2, 0x0FBC, 11, t)
            mut r = x64_k_imm(u, 64)
        }
        mut r = x64_k_rr(0, 1, 2, 0x0F45, u, 11)
        if g_a == BI_CLZ {
            mut r = x64_k_rr(0, 1, 1, 0x83, 6, u)
            mut r = code8(63)
        }
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_PREFETCH {
        if g_b != 1 { mut r = fail_count(1) }
        // prefetcht0 [t] ; the result is 0
        mut r = x64_k_rm(0, 0, 2, 0x0F18, 1, t, 0)
        mut r = x64_k_clobber()
        mut r = x64_k_imm(u, 0)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_BOUNDS_FAIL {
        // bounds_fail(file, line, i, n): push the four ; call ;
        // add rsp, 32 (it does not return)
        if g_b != 4 { mut r = fail_count(4) }
        if g_kd < 4 {
            mut r = fail("the operand stack of the .kernel is empty here")
        } else {
            mut k = g_kd - 4
            while k < g_kd {
                mut t = ks_reg(k)
                mut r = x64_k_rex(0, 0, 0, t, 0)
                mut r = code8(0x50 | (t & 7))
                mut k = k + 1
            }
            mut target = rtl_target()
            mut r = code8(0xE8)
            mut r = x64_rel32(target)
            mut r = xb(4, 0x4883C420)
            mut g_kd = g_kd - 4
            mut t = k_push()
            mut r = x64_k_mov(kern_treg(t), 0)
        }
        mut done = 1
    }
    if done == 0 {
        mut r = fail("a .kernel calls no builtin but fadd, fsub, fmul, fdiv, flt, fle, fgt, fge, feq, f2i, i2f, f32_round, fsqrt, popcount, clz, ctz, prefetch and bounds_fail")
    }
    mut r = 0
}

// The two-operand instructions of whole numbers (see a64_k_binary): a
// constant second operand goes into lea (add, sub), a shift (mul by a
// power of 2, shl, sar) or the instruction.
fn x64_k_binary(op: i64) (r: i64)
{
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let dst: i64 = 0
    let done: i64 = 0
    let p: i64 = 0
    mut r = k_is_binary(op)
    if r == 1 {
        mut d = g_kd - 1
        mut dst = kern_treg(d - 1)
        mut done = 0
        mut c = -1
        if __mem_load(g_ks_ck + d * 8) == 1 {
            mut c = __mem_load(g_ks_cv + d * 8)
        }
        mut g_kpo_i = 0
        if c >= 0 {
            if op <= INS_I64_SUB {
                if c < 2147483647 {
                    mut g_kpo_a = ks_reg(d - 1)
                    mut g_kpo_b = c
                    mut g_kpo_i = 1
                    mut g_kpo_op = op
                    mut done = 2
                }
            }
            if op == INS_I64_MUL {
                mut k = 0
                while k < 62 {
                    if c == (1 << k) {
                        mut g_kpo_a = ks_reg(d - 1)
                        mut g_kpo_b = k
                        mut g_kpo_op = KPO_SHL
                        mut done = 2
                        mut k = 62
                    }
                    mut k = k + 1
                }
            }
            mut p = k_pow2(op, c)
            if p != 0 {
                mut t = ks_reg(d - 1)
                mut k = p & 63
                if (p >> 6) == KPO_DIV || (p >> 6) == KPO_REM {
                    // mov r11, t ; sar r11, 63 ; shr r11, 64 - k ;
                    // add r11, t: t, and 2^k - 1 more when it is
                    // negative, so that the shift rounds to 0 as the
                    // division does
                    mut r = x64_k_clobber()
                    mut r = x64_k_mov(11, t)
                    mut r = x64_k_rr(0, 1, 1, 0xC1, 7, 11)
                    mut r = code8(63)
                    mut r = x64_k_rr(0, 1, 1, 0xC1, 5, 11)
                    mut r = code8(64 - k)
                    mut r = x64_k_rr(0, 1, 1, 0x01, t, 11)
                    if (p >> 6) == KPO_DIV {
                        // sar r11, k ; mov dst, r11
                        mut r = x64_k_rr(0, 1, 1, 0xC1, 7, 11)
                        mut r = code8(k)
                        mut r = x64_k_mov(dst, 11)
                    } else {
                        // shr r11, k ; shl r11, k (its low k bits are
                        // 0) ; mov dst, t ; sub dst, r11
                        mut r = x64_k_rr(0, 1, 1, 0xC1, 5, 11)
                        mut r = code8(k)
                        mut r = x64_k_rr(0, 1, 1, 0xC1, 4, 11)
                        mut r = code8(k)
                        mut r = x64_k_mov(dst, t)
                        mut r = x64_k_rr(0, 1, 1, 0x29, 11, dst)
                    }
                    mut done = 1
                } else {
                    mut g_kpo_a = t
                    mut g_kpo_b = k
                    mut g_kpo_op = p >> 6
                    mut done = 2
                }
            }
            if op >= INS_I64_SHL {
                if c < 64 {
                    mut t = ks_reg(d - 1)
                    if op == INS_I64_SHL {
                        mut g_kpo_a = t
                        mut g_kpo_b = c
                        mut g_kpo_op = KPO_SHL
                        mut done = 2
                    } else {
                        // mov dst, t ; sar (shr) dst, c
                        mut r = x64_k_clobber()
                        mut r = x64_k_mov(dst, t)
                        if op == INS_I64_SHR {
                            mut r = x64_k_rr(0, 1, 1, 0xC1, 7, dst)
                        } else {
                            mut r = x64_k_rr(0, 1, 1, 0xC1, 5, dst)
                        }
                        mut r = code8(c)
                        mut done = 1
                    }
                }
            }
        }
        if done == 0 {
            mut u = ks_reg(d)
            mut t = ks_reg(d - 1)
            if k_is_div(op) == 1 {
                mut r = x64_k_binop(op, dst, t, u)
                mut done = 1
            }
            if done == 0 {
                mut g_kpo_a = t
                mut g_kpo_b = u
                mut g_kpo_op = op
                mut done = 2
            }
        }
        mut r = k_pop()
        mut r = ks_set(d - 1)
        if done == 2 {
            mut g_kpo = 1
        }
        mut r = 1
    }
}

// br_if (81) or br_ifz (82) (see a64_k_brcond).
fn x64_k_brcond(op: i64) (r: i64)
{
    let d: i64 = 0
    let c: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let imm: i64 = 0
    let v: i64 = 0
    let kind: i64 = 0
    mut d = g_kd - 1
    mut kind = 0
    if g_kpc == 1 {
        mut kind = 1
        mut a = g_kpc_a
        mut b = g_kpc_b
        mut imm = g_kpc_i
        mut c = g_kpc_c
        mut g_kpc = 0
    } else if g_kpf_d == d {
        if d >= 0 {
            mut kind = 2
            mut c = g_kpf_c
            mut g_kpf_d = -1
        }
    }
    if kind == 0 {
        mut v = ks_reg(d)
    }
    mut r = k_pop()
    // only mov instructions here: the flags stay
    mut r = ks_sync(g_kd)
    mut r = kern_label_note(g_kd)
    if op == INS_BR_IFZ { mut c = c ^ 1 }
    if kind == 1 {
        mut r = x64_k_cmp(a, b, imm)
    }
    if kind == 0 {
        // test v, v ; jnz (jz)
        mut r = x64_k_rr(0, 1, 1, 0x85, v, v)
        if op == INS_BR_IF {
            mut r = x64_k_jcc(1, g_a)
        } else {
            mut r = x64_k_jcc(0, g_a)
        }
    } else {
        mut r = x64_k_jcc(c, g_a)
    }
    mut r = 0
}

// Write one instruction of a kernel as x86-64 code (see a64_k_ins).
fn x64_k_ins(op: i64) (r: i64)
{
    let done: i64 = 0
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let prev: i64 = 0
    mut done = 0
    mut prev = 0
    if op >= INS_I64_EQ {
        if op <= INS_I64_LE_U {
            mut r = k_compare(op)
            mut done = 1
        }
    }
    if op == INS_I64_EQZ {
        mut r = k_eqz()
        mut done = 1
    }
    if op == INS_I64_AND {
        mut done = k_and_flags()
    }
    if op == INS_BR_IF {
        mut r = x64_k_brcond(op)
        mut done = 1
    }
    if op == INS_BR_IFZ {
        mut r = x64_k_brcond(op)
        mut done = 1
    }
    if op == INS_POP {
        mut d = g_kd - 1
        if g_kpc == 1 { mut g_kpc = 0 }
        if g_kpo == 1 { mut g_kpo = 0 }
        if g_kpf_d == d { mut g_kpf_d = -1 }
        mut r = k_pop()
        mut done = 1
    }
    if op == INS_I64_ADD {
        if done == 0 {
            mut done = k_add_shift()
        }
    }
    if mem_type(op) >= 0 && (op & 1) == 1 {
        // a load of a whole number is not written yet
        if done == 0 {
            mut done = k_load_pend(op)
        }
    }
    if op == INS_POP_LOCAL {
        if done == 0 {
            if kslot_kind(g_a) == 0 {
                if g_kvpo == 1 {
                    mut r = kv_po_write(kern_vtreg(g_kvd - 1))
                }
                mut r = ks_cmp()
                mut r = x64_k_pop_local(g_a)
            } else {
                if g_kpo == 1 {
                    mut r = ks_po_write(kern_treg(g_kd - 1))
                    mut r = ks_set(g_kd - 1)
                }
                mut r = ks_cmp()
                mut r = x64_kv_pop_local(g_a)
            }
            mut done = 1
        }
    }
    if done == 0 {
        mut r = ks_pend()
    }
    if op == INS_PUSH_I64 {
        mut d = k_push()
        __mem_store(g_ks_ck + d * 8, 1)
        __mem_store(g_ks_cv + d * 8, g_a)
        mut done = 1
    }
    if op == INS_PUSH_NULL {
        mut d = k_push()
        __mem_store(g_ks_ck + d * 8, 1)
        __mem_store(g_ks_cv + d * 8, 0)
        mut done = 1
    }
    if op == INS_PUSH_STR {
        // the string is in the data, after the globals:
        // lea T, [rbx + off]
        mut t = kern_treg(k_push())
        mut r = x64_k_rm(0, 1, 1, 0x8D, t, 3, g_glob_n * 8 + g_a)
        mut done = 1
    }
    if op == INS_PUSH_LOCAL {
        if kslot_kind(g_a) == 0 {
            mut r = x64_k_push_local(g_a)
        } else {
            mut r = x64_kv_push_local(g_a)
        }
        mut done = 1
    }
    if op == INS_PUSH_GLOBAL {
        // mov T, [rbx + 8 * slot]
        mut t = kern_treg(k_push())
        mut r = x64_k_rm(0, 1, 1, 0x8B, t, 3, g_a * 8)
        mut done = 1
    }
    if op == INS_POP_GLOBAL {
        // mov [rbx + 8 * slot], t
        mut t = ks_reg(g_kd - 1)
        mut r = x64_k_rm(0, 1, 1, 0x89, t, 3, g_a * 8)
        mut r = k_pop()
        mut done = 1
    }
    if op == INS_I64_NEG {
        // mov t, u ; neg t
        mut d = g_kd - 1
        mut u = ks_reg(d)
        mut t = kern_treg(d)
        mut r = x64_k_clobber()
        mut r = x64_k_mov(t, u)
        mut r = x64_k_rr(0, 1, 1, 0xF7, 3, t)
        mut r = ks_set(d)
        mut done = 1
    }
    if op == INS_BR {
        mut r = ks_sync(g_kd)
        mut r = kern_label_note(g_kd)
        mut r = x64_k_jmp(g_a)
        mut prev = 1
        mut done = 1
    }
    if op == INS_FRAME_NEW {
        mut r = x64_k_frame_new(g_a)
        mut done = 1
    }
    if op == INS_RET {
        mut r = ks_flags()
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut r = x64_k_mov(0, t)
        mut r = x64_k_return()
        mut prev = 1
        mut done = 1
    }
    if op == INS_RET2 {
        // ret2: the first result in rax, the second in rdx
        mut r = ks_flags()
        mut u = ks_reg(g_kd - 1)
        mut t = ks_reg(g_kd - 2)
        mut r = k_pop()
        mut r = k_pop()
        mut r = x64_k_mov(0, t)
        mut r = x64_k_mov(2, u)
        mut r = x64_k_return()
        mut prev = 1
        mut done = 1
    }
    if op == INS_CALL_BUILTIN {
        mut r = x64_k_builtin()
        mut done = 1
    }
    if mem_type(op) >= 0 && done == 0 {
        mut r = x64_k_memory(op)
        mut done = 1
    }
    if op >= INS_F32X8_SPLAT {
        mut r = x64_kv_ins(op)
        mut done = 1
    }
    if done == 0 {
        mut done = x64_k_binary(op)
    }
    if done == 0 {
        mut r = fail("a .kernel has no calls, system calls or coroutines")
    }
    mut g_kprev = prev
    mut r = 0
}

// The fold of the vector at register p into the low float of xmm14 (see
// a64_kv_ins, f32x8.sum and f32x8.hmax): opc 0x58 (add) or 0x5F (max),
// lane j gets lane j + 4, then j + 2, then j + 1.  An addition takes the
// lower lane first; max takes the higher lane first (maxps gives the
// first operand when it is greater, else the second).
fn x64_kv_fold(p: i64, opc: i64) (r: i64)
{
    if opc == 0x5F {
        if g_kavx == 1 {
            // vextractf128 xmm14, ymm<p>, 1 ; vmaxps xmm14, xmm14, xmm<p>
            mut r = x64_k_vrr(3, 1, 0, 1, 0x19, p, -1, 14)
            mut r = code8(1)
            mut r = x64_k_vrr(1, 0, 0, 0, opc, 14, 14, p)
        } else {
            // movaps xmm14, xmm<p+1> ; maxps xmm14, xmm<p>
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, p + 1)
            mut r = x64_k_rr(0, 0, 2, 0x0F00 | opc, 14, p)
        }
        // movhlps xmm15, xmm14 ; maxps xmm15, xmm14 ;
        // pshufd xmm14, xmm15, 0x55 ; maxss xmm14, xmm15
        mut r = x64_k_sse(0, 0, 0x12, 15, 14, 15)
        mut r = x64_k_sse(0, 0, opc, 15, 14, 15)
        mut r = x64_k_sse(0x66, 0, 0x70, 14, 15, -1)
        mut r = code8(0x55)
        mut r = x64_k_sse(0xF3, 0, opc, 14, 15, 14)
    } else {
    if g_kavx == 1 {
        // vextractf128 xmm14, ymm<p>, 1 ; vop xmm14, xmm<p>, xmm14
        mut r = x64_k_vrr(3, 1, 0, 1, 0x19, p, -1, 14)
        mut r = code8(1)
        mut r = x64_k_vrr(1, 0, 0, 0, opc, 14, p, 14)
    } else {
        // movaps xmm14, xmm<p> ; op xmm14, xmm<p+1>
        mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, p)
        mut r = x64_k_rr(0, 0, 2, 0x0F00 | opc, 14, p + 1)
    }
    // movhlps xmm15, xmm14 ; op xmm14, xmm15 ; pshufd xmm15, xmm14, 0x55 ;
    // op (one float) xmm14, xmm15
    mut r = x64_k_sse(0, 0, 0x12, 15, 14, 15)
    mut r = x64_k_sse(0, 0, opc, 14, 15, 14)
    mut r = x64_k_sse(0x66, 0, 0x70, 15, 14, -1)
    mut r = code8(0x55)
    mut r = x64_k_sse(0xF3, 0, opc, 14, 15, 14)
    }
}

// Write one vector instruction of a kernel as SSE2 or AVX2 code.
fn x64_kv_ins(op: i64) (r: i64)
{
    let t: i64 = 0
    let p: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    let h: i64 = 0
    let opc: i64 = 0
    if op == INS_F32X8_SPLAT {
        // f32x8.splat: movq xmm<p>, t ; cvtsd2ss xmm<p>, xmm<p> ; then
        // shufps xmm<p>, xmm<p>, 0 ; movaps xmm<p+1>, xmm<p> (SSE2) or
        // vbroadcastss ymm<p>, xmm<p> (AVX2)
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = x64_k_movq_to(p, t)
        mut r = x64_k_sse(0xF2, 0, 0x5A, p, p, p)
        if g_kavx == 1 {
            mut r = x64_k_vrr(2, 1, 0, 1, 0x18, p, -1, p)
        } else {
            mut r = x64_k_rr(0, 0, 2, 0x0FC6, p, p)
            mut r = code8(0)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, p + 1, p)
        }
    }
    if op == INS_F32X8_LOAD {
        // f32x8.load: movups (vmovups) from [t + off]
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = x64_kv_mem(1, p, t, g_a)
    }
    if op == INS_F32X8_LOAD_BF16 {
        // f32x8.load_bf16: every 16 bits to the top of 32
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        if g_kavx == 1 {
            // vpmovzxwd ymm<p>, [t + off] ; vpslld ymm<p>, ymm<p>, 16
            mut r = x64_k_vrm(2, 1, 0, 1, 0x33, p, -1, t, g_a)
            mut r = x64_k_vrr(1, 1, 0, 1, 0x72, 6, p, p)
            mut r = code8(16)
        } else {
            // movdqu xmm14, [t + off] ; pxor xmm<p>, xmm<p> ;
            // punpcklwd xmm<p>, xmm14 ; pxor xmm<p+1>, xmm<p+1> ;
            // punpckhwd xmm<p+1>, xmm14
            mut r = x64_k_rm(0xF3, 0, 2, 0x0F6F, 14, t, g_a)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FEF, p, p)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F61, p, 14)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FEF, p + 1, p + 1)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F69, p + 1, 14)
        }
    }
    if op == INS_F32X8_STORE {
        // f32x8.store: movups (vmovups) to [t + off]
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut r = x64_kv_mem(0, p, t, g_a)
    }
    if op >= INS_F32X8_ADD {
        if op <= INS_F32X8_DIV {
            mut q = kv_reg(g_kvd - 1)
            mut s = kv_reg(g_kvd - 2)
            mut r = kv_pop()
            __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
            mut g_kvpo = 1
            mut g_kvpo_op = op
            mut g_kvpo_a = s
            mut g_kvpo_b = q
        }
    }
    if op >= INS_F32X8_MIN {
        if op <= INS_F32X8_MAX {
            // minps (maxps) p, q: a < b ? a : b (a > b ? a : b), as on
            // aarch64
            mut opc = 0x5D
            if op == INS_F32X8_MAX { mut opc = 0x5F }
            mut q = kv_reg(g_kvd - 1)
            mut p = kv_own(g_kvd - 2)
            mut r = kv_pop()
            if g_kavx == 1 {
                mut r = x64_k_vrr(1, 0, 0, 1, opc, p, p, q)
            } else {
                mut r = x64_k_rr(0, 0, 2, 0x0F00 | opc, p, q)
                mut r = x64_k_rr(0, 0, 2, 0x0F00 | opc, p + 1, q + 1)
            }
        }
    }
    if op == INS_F32X8_SQRT {
        // sqrtps p, s
        mut s = kv_reg(g_kvd - 1)
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
        if g_kavx == 1 {
            mut r = x64_k_vrr(1, 0, 0, 1, 0x51, p, -1, s)
        } else {
            mut r = x64_k_rr(0, 0, 2, 0x0F51, p, s)
            mut r = x64_k_rr(0, 0, 2, 0x0F51, p + 1, s + 1)
        }
    }
    if op >= INS_F32X8_SUM {
        if op <= INS_F32X8_HMAX {
            // the fold, then cvtss2sd xmm14, xmm14 ; movq t, xmm14
            mut opc = 0x58
            if op == INS_F32X8_HMAX { mut opc = 0x5F }
            mut p = kv_reg(g_kvd - 1)
            mut r = kv_pop()
            mut t = kern_treg(k_push())
            mut r = x64_kv_fold(p, opc)
            mut r = x64_k_sse(0xF3, 0, 0x5A, 14, 14, 14)
            mut r = x64_k_movq_from(t, 14)
        }
    }
    if op == INS_I8X32_LOAD {
        // i8x32.load: movups (vmovups) from [t + off]
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = x64_kv_mem(1, p, t, g_a)
    }
    if op == INS_I8X32_DOT4 {
        mut r = x64_kv_dot4()
    }
    if op == INS_I32X8_HADD {
        mut r = x64_kv_hadd()
    }
    if op == INS_I32X8_ADD || op == INS_I32X8_SUB || op == INS_I32X8_XOR {
        // paddd, psubd, pxor: written by x64_kv_po_write
        mut q = kv_reg(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
        mut g_kvpo = 1
        mut g_kvpo_op = op
        mut g_kvpo_a = s
        mut g_kvpo_b = q
    }
    if op == INS_I32X8_ROTL {
        // i32x8.rotl: written by x64_kv_po_write
        mut s = kv_reg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
        mut g_kvpo = 1
        mut g_kvpo_op = op
        mut g_kvpo_a = s
        mut g_kvpo_b = s
        mut g_kvpo_i = g_a
    }
    if op == INS_I32X8_SPLAT {
        // i32x8.splat: movd xmm<p>, t32 ; then vpbroadcastd ymm<p>, xmm<p>
        // (AVX2) or pshufd xmm<p>, xmm<p>, 0 ; movaps xmm<p+1>, xmm<p>
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = x64_k_sse(0x66, 0, 0x6E, p, t, -1)
        if g_kavx == 1 {
            mut r = x64_k_vrr(2, 1, 0, 1, 0x58, p, -1, p)
        } else {
            mut r = x64_k_rr(0x66, 0, 2, 0x0F70, p, p)
            mut r = code8(0)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, p + 1, p)
        }
    }
    if op == INS_I32X8_SUM {
        // i32x8.sum: the lanes added in 32 bits into xmm14 (the halves,
        // then pshufd 0x4E and 0xB1), movd t32, xmm14 ; movsxd t, t32
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = kern_treg(k_push())
        if g_kavx == 1 {
            mut r = x64_k_vrr(3, 1, 0, 1, 0x39, p, -1, 14)
            mut r = code8(1)
            mut r = x64_k_vrr(1, 1, 0, 0, 0xFE, 14, 14, p)
        } else {
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, p)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FFE, 14, p + 1)
        }
        mut r = x64_k_sse(0x66, 0, 0x70, 15, 14, -1)
        mut r = code8(0x4E)
        mut r = x64_k_sse(0x66, 0, 0xFE, 14, 15, 14)
        mut r = x64_k_sse(0x66, 0, 0x70, 15, 14, -1)
        mut r = code8(0xB1)
        mut r = x64_k_sse(0x66, 0, 0xFE, 14, 15, 14)
        mut r = x64_k_sse(0x66, 0, 0x7E, 14, t, -1)
        mut r = x64_k_rr(0, 1, 1, 0x63, t, t)
    }
    if op >= INS_I32X8_TO_F32 {
        if op <= INS_F32X8_TO_I32 {
            // cvtdq2ps (cvttps2dq) p, s
            mut h = 0
            if op == INS_F32X8_TO_I32 { mut h = 0xF3 }
            mut s = kv_reg(g_kvd - 1)
            mut p = kern_vtreg(g_kvd - 1)
            __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
            if g_kavx == 1 {
                mut r = x64_k_vrr(1, x64_k_pp(h), 0, 1, 0x5B, p, -1, s)
            } else {
                mut r = x64_k_rr(h, 0, 2, 0x0F5B, p, s)
                mut r = x64_k_rr(h, 0, 2, 0x0F5B, p + 1, s + 1)
            }
        }
    }
    mut r = 0
}

// The AVX2 code of i8x32.dot4 for a at s and b at q, the result at p.
// vpsraw ymm14, ymm<s>, 8 ; vpsraw ymm15, ymm<q>, 8 ;
// vpmaddwd ymm14, ymm14, ymm15 (the odd bytes) ;
// vpsllw ymm15, ymm<s>, 8 ; vpsraw ymm15, ymm15, 8 ;
// vpsllw ymm<p>, ymm<q>, 8 ; vpsraw ymm<p>, ymm<p>, 8 ;
// vpmaddwd ymm<p>, ymm15, ymm<p> (the even bytes) ;
// vpaddd ymm<p>, ymm<p>, ymm14
// (p may be s or q: it is written after the last read of s)
fn x64_kv_dot4v(p: i64, s: i64, q: i64) (r: i64)
{
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 4, 14, s)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 4, 15, q)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0xF5, 14, 14, 15)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 6, 15, s)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 4, 15, 15)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 6, p, q)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0x71, 4, p, p)
    mut r = code8(8)
    mut r = x64_k_vrr(1, 1, 0, 1, 0xF5, p, 15, p)
    mut r = x64_k_vrr(1, 1, 0, 1, 0xFE, p, p, 14)
    mut r = 0
}

// The AVX2 code of i32x8.hadd for a at s and b at q, the result at p:
// vphaddd ymm<p>, ymm<s>, ymm<q> ; vpermq ymm<p>, ymm<p>, 0xD8
fn x64_kv_haddv(p: i64, s: i64, q: i64) (r: i64)
{
    mut r = x64_k_vrr(2, 1, 0, 1, 0x02, p, s, q)
    mut r = x64_k_vrr(3, 1, 1, 1, 0x00, p, -1, p)
    mut r = code8(0xD8)
    mut r = 0
}

// i8x32.dot4: lane k of the i32x8 is the sum of the products of the
// bytes 4k to 4k + 3.  Every word of the vector is two bytes: a shift
// right by 8 (with the sign) makes the odd byte of each word a word, a
// shift left by 8 and then right by 8 the even one.  pmaddwd of the odd
// words of a and b adds the products of bytes 4k + 1 and 4k + 3 in lane
// k, pmaddwd of the even words those of bytes 4k and 4k + 2, and the two
// are added.  The products and sums are exact (pmaddwd adds the
// products of words in 32 bits), and every step stays within its 128-bit
// half, so the lanes come out in order with no shuffle.
fn x64_kv_dot4() (r: i64)
{
    let p: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    let h: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    if g_kavx == 1 {
        mut q = kv_reg(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
        mut r = x64_kv_dot4v(p, s, q)
    } else {
        // b in its own registers, which serve as scratch.  For each
        // half (a = s + h, b = q + h):
        // movaps xmm14, xmm<a> ; psraw xmm14, 8 ;
        // movaps xmm15, xmm<b> ; psraw xmm15, 8 ;
        // pmaddwd xmm14, xmm15 (the odd bytes) ;
        // movaps xmm15, xmm<a> ; psllw xmm15, 8 ; psraw xmm15, 8 ;
        // psllw xmm<b>, 8 ; psraw xmm<b>, 8 ;
        // pmaddwd xmm<b>, xmm15 (the even bytes) ; paddd xmm<b>, xmm14 ;
        // movaps xmm<p+h>, xmm<b>
        mut q = kv_own(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
        mut h = 0
        while h < 2 {
            mut a = s + h
            mut b = q + h
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, a)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 4, 14)
            mut r = code8(8)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 15, b)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 4, 15)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FF5, 14, 15)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, 15, a)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 6, 15)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 4, 15)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 6, b)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0F71, 4, b)
            mut r = code8(8)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FF5, b, 15)
            mut r = x64_k_rr(0x66, 0, 2, 0x0FFE, b, 14)
            mut r = x64_k_rr(0, 0, 2, 0x0F28, p + h, b)
            mut h = h + 1
        }
    }
}

// i32x8.hadd: the neighbouring lanes added, those of a, then those of b.
fn x64_kv_hadd() (r: i64)
{
    let p: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    if g_kavx == 1 {
        mut q = kv_reg(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
        mut r = x64_kv_haddv(p, s, q)
    } else {
        // the even and the odd lanes of a (shufps 0x88 and 0xDD) added
        // in xmm14, those of b (in its own registers) in xmm15
        mut q = kv_own(g_kvd - 1)
        mut s = kv_reg(g_kvd - 2)
        mut r = kv_pop()
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, 14, s)
        mut r = x64_k_rr(0, 0, 2, 0x0FC6, 14, s + 1)
        mut r = code8(0x88)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, 15, s)
        mut r = x64_k_rr(0, 0, 2, 0x0FC6, 15, s + 1)
        mut r = code8(0xDD)
        mut r = x64_k_rr(0x66, 0, 2, 0x0FFE, 14, 15)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, 15, q)
        mut r = x64_k_rr(0, 0, 2, 0x0FC6, 15, q + 1)
        mut r = code8(0x88)
        mut r = x64_k_rr(0, 0, 2, 0x0FC6, q, q + 1)
        mut r = code8(0xDD)
        mut r = x64_k_rr(0x66, 0, 2, 0x0FFE, 15, q)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, p, 14)
        mut r = x64_k_rr(0, 0, 2, 0x0F28, p + 1, 15)
    }
}
