// DFVM assembler (selfhost/dfvm_as.al): kernel functions for aarch64.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Kernel functions: aarch64 ===

// mov xd, xn
fn a64_mov(d: i64, n: i64) (r: i64)
{
    if d != n {
        mut r = a64(0xAA0003E0 | (n << 16) | d)
    }
    mut r = 0
}

// mov vd.16b, vn.16b
fn a64_vmov(d: i64, n: i64) (r: i64)
{
    if d != n {
        mut r = a64(0x4EA01C00 | (n << 16) | (n << 5) | d)
    }
    mut r = 0
}

// The start of a kernel: the frame as for a function (a64_func_begin,
// with room for the saved registers), x21 to x28 saved, and the scalar
// locals 0.
fn a64_k_begin() (r: i64)
{
    let frame: i64 = 0
    let i: i64 = 0
    mut frame = kern_frame()
    // stp x29, x30, [sp, #-32]! ; str x19, [sp, #16] ; mov x29, sp
    mut r = a64(0xA9BE7BFD)
    mut r = a64(0xF9000BF3)
    mut r = a64(0x910003FD)
    // adrp x19, data ; add x19, x19, #:lo12:data
    mut r = reloc(2, 0)
    mut r = a64(0x90000013)
    mut r = reloc(3, 0)
    mut r = a64(0x91000273)
    // sub sp, sp, #frame (low 12 bits, then the bits above)
    mut r = a64(0xD10003FF | ((frame & 4095) << 10))
    mut r = a64(0xD14003FF | ((frame >> 12) << 10))
    // zero the frame, when a local in it is read before it is set (see
    // "Places of the locals"): mov x9, sp ; loop: cmp x9, x29 ;
    // b.hs done ; stp xzr, xzr, [x9], #16 ; b loop
    if g_kw_zfr == 1 {
        mut r = a64(0x910003E9)
        mut r = a64(0xEB1D013F)
        mut r = a64(0x54000062)
        mut r = a64(0xA8817D3F)
        mut r = a64(0x17FFFFFD)
    }
    // stp x21, x22, [sp] ; stp x23, x24, [sp, #16] ;
    // stp x25, x26, [sp, #32] ; stp x27, x28, [sp, #48] ;
    // stp d8, d9, [sp, #64] ; ... ; stp d14, d15, [sp, #112] (the vector
    // locals may be in v8 to v15, whose low halves a function keeps)
    mut r = a64(0xA9005BF5)
    mut r = a64(0xA90163F7)
    mut r = a64(0xA9026BF9)
    mut r = a64(0xA90373FB)
    mut r = a64(0x6D0427E8)
    mut r = a64(0x6D052FEA)
    mut r = a64(0x6D0637EC)
    mut r = a64(0x6D073FEE)
    // mov x<local>, xzr for the registers of the locals that are read
    // before they are set (x9 to x15, x21 to x28; see "Places of the
    // locals")
    mut i = 0
    while i < 15 {
        if ((g_kw_zero >> i) & 1) == 1 {
            mut r = a64(0xAA1F03E0 | kern_sreg(i))
        }
        mut i = i + 1
    }
    mut r = 0
}

// The return of a kernel, its result in x0 (and x1): the saved
// registers back, then the end of a function.
fn a64_k_return() (r: i64)
{
    if g_kreg == 1 {
        mut r = a64_r_return()
    } else {
    // ldp x21, x22, [sp] ; ldp x23, x24, [sp, #16] ;
    // ldp x25, x26, [sp, #32] ; ldp x27, x28, [sp, #48] ;
    // ldp d8, d9, [sp, #64] ; ... ; ldp d14, d15, [sp, #112]
    mut r = a64(0xA9405BF5)
    mut r = a64(0xA94163F7)
    mut r = a64(0xA9426BF9)
    mut r = a64(0xA94373FB)
    mut r = a64(0x6D4427E8)
    mut r = a64(0x6D452FEA)
    mut r = a64(0x6D4637EC)
    mut r = a64(0x6D473FEE)
    mut r = a64_epilogue()
    }
    mut r = 0
}

// "param" in a kernel: argument number index from the caller's stack
// into the place of its local.
fn a64_k_param(index: i64) (r: i64)
{
    let np: i64 = 0
    let off: i64 = 0
    let reg: i64 = 0
    mut np = param_count()
    if np <= index {
        mut np = index + 1
    }
    mut off = 32 + 16 * (np - 1 - index)
    mut reg = kslot_reg(index)
    if reg >= 0 {
        // ldr x<reg>, [x29, #off]
        mut r = a64(0xF94003A0 | ((off / 8) << 10) | reg)
    } else {
        // ldr x8, [x29, #off] ; str x8, [sp, #slot]
        mut r = a64(0xF94003A0 | ((off / 8) << 10) | 8)
        mut r = a64(0xF90003E8 | ((kslot_off(index) / 8) << 10))
    }
    mut r = 0
}

// The entry at depth d is in its register now (written there).
fn ks_set(d: i64) (r: i64)
{
    __mem_store(g_ks_al + d * 8, -1)
    __mem_store(g_ks_ck + d * 8, 0)
    mut r = 0
}

// The condition of the comparison op (32 to 39) as an aarch64 condition
// code: eq 0, ne 1, lo 3, hi 8, ls 9, ge 10, lt 11, gt 12, le 13.  The
// opposite condition is the code with its lowest bit flipped.
fn k_cond(op: i64) (r: i64)
{
    mut r = 0
    if op == INS_I64_NE { mut r = 1 }
    if op == INS_I64_LT { mut r = 11 }
    if op == INS_I64_LE { mut r = 13 }
    if op == INS_I64_GT { mut r = 12 }
    if op == INS_I64_GE { mut r = 10 }
    if op == INS_I64_LT_U { mut r = 3 }
    if op == INS_I64_LE_U { mut r = 9 }
}

// The flags NZCV that make condition c false.
fn k_nzcv_false(c: i64) (r: i64)
{
    mut r = 0
    if c == 1 { mut r = 4 }
    if c == 3 { mut r = 2 }
    if c == 5 { mut r = 8 }
    if c == 9 { mut r = 2 }
    if c == 10 { mut r = 8 }
    if c == 12 { mut r = 4 }
}

// ldp (load 1) or stp (load 0) of the pair q<p>, q<p+1> at x<n> + off.
// An offset that the instruction cannot hold is added in x8 first.
fn a64_k_qpair(load: i64, p: i64, n: i64, off: i64) (r: i64)
{
    let base: i64 = 0
    let b: i64 = 0
    let o: i64 = 0
    mut b = n
    mut o = off
    if (o & 15) != 0 {
        mut b = 99
    }
    if o > 1008 { mut b = 99 }
    if o < -1024 { mut b = 99 }
    if b == 99 {
        // mov x8, #off ; add x8, x<n>, x8 (sp allowed)
        mut r = a64_imm(8, o)
        mut r = a64(0x8B286008 | (n << 5))
        mut b = 8
        mut o = 0
    }
    mut base = 0xAD000000
    if load == 1 { mut base = 0xAD400000 }
    mut r = a64(base | (((o / 16) & 127) << 15) | ((p + 1) << 10) | (b << 5) | p)
}

// The register that holds the address of a memory instruction: x<n>, or
// x8 = x<n> + the offset in g_a when there is one.
fn a64_k_base(n: i64) (r: i64)
{
    mut r = n
    if g_a != 0 {
        // mov x8, #off ; add x8, x<n>, x8
        mut r = a64_imm(8, g_a)
        mut r = a64(0x8B080008 | (n << 5))
        mut r = 8
    }
}

// The distance to the code offset target for a branch of 19 bits
// (within 1 MiB).
fn a64_k_dist(target: i64) (r: i64)
{
    mut r = target - g_code_pos
    if g_emit == 1 {
        if r >= 1048576 {
            mut r = fail("the branch target is more than 1 MiB away")
        }
        if r < -1048576 {
            mut r = fail("the branch target is more than 1 MiB away")
        }
    }
    mut r = target - g_code_pos
}

// cbz (base 0xB4000000) or cbnz (0xB5000000) x<t> to the code offset
// target.
fn a64_k_cbr(base: i64, target: i64, t: i64) (r: i64)
{
    let d: i64 = 0
    mut d = a64_k_dist(target)
    mut r = a64(base | (((d >> 2) & 524287) << 5) | t)
}

// b.<c> to the code offset target.
fn a64_k_bcond(c: i64, target: i64) (r: i64)
{
    let d: i64 = 0
    mut d = a64_k_dist(target)
    mut r = a64(0x54000000 | (((d >> 2) & 524287) << 5) | c)
}

// cmp x<a>, x<b>, or cmp x<a>, #b when imm is 1.
fn a64_k_cmp(a: i64, b: i64, imm: i64) (r: i64)
{
    if imm == 1 {
        mut r = a64(0xF100001F | (b << 10) | (a << 5))
    } else {
        mut r = a64(0xEB00001F | (b << 16) | (a << 5))
    }
}

// cset x<d>, <c> (csinc x<d>, xzr, xzr, <the opposite of c>).
fn a64_k_cset(d: i64, c: i64) (r: i64)
{
    mut r = a64(0x9A9F07E0 | ((c ^ 1) << 12) | d)
}

// The result not written yet (g_kpo) into x<dst>.
fn a64_k_po_write(dst: i64) (r: i64)
{
    let op: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut op = g_kpo_op
    mut a = g_kpo_a
    mut b = g_kpo_b
    if op == KPO_SHL {
        // lsl x<dst>, x<a>, #b
        mut r = a64(0xD3400000 | (((64 - b) & 63) << 16) | ((63 - b) << 10) | (a << 5) | dst)
    }
    if op == KPO_ADD_SHL {
        // add x<dst>, x<a>, x<b>, lsl #s
        mut r = a64(0x8B000000 | (b << 16) | (g_kpo_s << 10) | (a << 5) | dst)
    }
    if op == KPO_SHR_U {
        // lsr x<dst>, x<a>, #b
        mut r = a64(0xD340FC00 | (b << 16) | (a << 5) | dst)
    }
    if op == KPO_LOW {
        // and x<dst>, x<a>, #(2^b - 1)
        mut r = a64(0x92400000 | ((b - 1) << 10) | (a << 5) | dst)
    }
    if op == KPO_LOAD {
        mut r = a64_k_load(dst, a, b)
    }
    if op < KPO_SHL {
        if g_kpo_i == 1 {
            // add (sub) x<dst>, x<a>, #b
            if op == INS_I64_ADD {
                mut r = a64(0x91000000 | (b << 10) | (a << 5) | dst)
            } else {
                mut r = a64(0xD1000000 | (b << 10) | (a << 5) | dst)
            }
        } else {
            mut r = a64_k_binop(op, dst, a, b)
        }
    }
    mut r = 0
}

// The load not written yet (KPO_LOAD) into x<dst>: of the type g_kpo_t
// from x<a> + (x<b> << g_kpo_s), or from x<a> + g_kpo_d when b is -1
// (k_load_form has said that one instruction holds it).  ldr x ; ldrb w ;
// ldrsw x ; ldr w ; ldrsh x ; ldrh w ; ldrsb x.
fn a64_k_load(dst: i64, a: i64, b: i64) (r: i64)
{
    let ty: i64 = 0
    let w: i64 = 0
    let z: i64 = 0
    mut ty = g_kpo_t
    mut z = mt_log2(ty)
    if b >= 0 {
        // the register form: x<b> as it is or shifted by the size
        mut w = 0xF8606800
        if ty == MT_U8 { mut w = 0x38606800 }
        if ty == MT_I32 { mut w = 0xB8A06800 }
        if ty == MT_U32 { mut w = 0xB8606800 }
        if ty == MT_I16 { mut w = 0x78A06800 }
        if ty == MT_U16 { mut w = 0x78606800 }
        if ty == MT_I8 { mut w = 0x38A06800 }
        if g_kpo_s != 0 { mut w = w | 0x1000 }
        mut r = a64(w | (b << 16) | (a << 5) | dst)
    } else {
        // the offset form: the offset in units of the size
        mut w = 0xF9400000
        if ty == MT_U8 { mut w = 0x39400000 }
        if ty == MT_I32 { mut w = 0xB9800000 }
        if ty == MT_U32 { mut w = 0xB9400000 }
        if ty == MT_I16 { mut w = 0x79800000 }
        if ty == MT_U16 { mut w = 0x79400000 }
        if ty == MT_I8 { mut w = 0x39800000 }
        mut r = a64(w | ((g_kpo_d >> z) << 10) | (a << 5) | dst)
    }
    mut r = 0
}

// The vector result not written yet (g_kvpo) into v<dst>, v<dst+1>.
fn a64_kv_po_write(dst: i64) (r: i64)
{
    let base: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    let h: i64 = 0
    mut q = g_kvpo_b
    mut s = g_kvpo_a
    mut r = 0
    // lane by lane: the first half reads only the first halves, so dst
    // may be an operand
    if g_kvpo_op == INS_F32X8_ADD { mut base = 0x4E20D400 }
    if g_kvpo_op == INS_F32X8_SUB { mut base = 0x4EA0D400 }
    if g_kvpo_op == INS_F32X8_MUL { mut base = 0x6E20DC00 }
    if g_kvpo_op == INS_F32X8_DIV { mut base = 0x6E20FC00 }
    if g_kvpo_op == INS_I32X8_ADD { mut base = 0x4EA08400 }
    if g_kvpo_op == INS_I32X8_SUB { mut base = 0x6EA08400 }
    if g_kvpo_op == INS_I32X8_XOR { mut base = 0x6E201C00 }
    if base != 0 {
        mut r = a64(base | (q << 16) | (s << 5) | dst)
        mut r = a64(base | ((q + 1) << 16) | ((s + 1) << 5) | (dst + 1))
    }
    // scvtf (fcvtzs) v<dst>.4s, v<s>.4s, both halves
    if g_kvpo_op == INS_I32X8_TO_F32 { mut base = 0x4E21D800 }
    if g_kvpo_op == INS_F32X8_TO_I32 { mut base = 0x4EA1B800 }
    if g_kvpo_op == INS_I32X8_TO_F32 || g_kvpo_op == INS_F32X8_TO_I32 {
        mut r = a64(base | (s << 5) | dst)
        mut r = a64(base | ((s + 1) << 5) | (dst + 1))
    }
    if g_kvpo_op == INS_I32X8_ROTL {
        // i32x8.rotl: shl v<dst>.4s, v<s>.4s, #K ;
        // sri v<dst>.4s, v<s>.4s, #(32 - K), both halves, through v28
        // when dst is s; rev32 v<dst>.8h, v<s>.8h for K = 16
        mut h = 0
        while h < 2 {
            if g_kvpo_i == 16 {
                mut r = a64(0x6E600800 | ((s + h) << 5) | (dst + h))
            } else {
                mut q = dst + h
                if dst == s { mut q = 28 }
                mut r = a64(0x4F005400 | ((32 + g_kvpo_i) << 16) | ((s + h) << 5) | q)
                mut r = a64(0x6F004400 | ((32 + g_kvpo_i) << 16) | ((s + h) << 5) | q)
                if dst == s { mut r = a64_vmov(dst + h, 28) }
            }
            mut h = h + 1
        }
    }
    if g_kvpo_op == INS_I8X32_DOT4 {
        // i8x32.dot4: lane k of the i32x8 is the sum of the products of
        // the bytes 4k to 4k + 3 (exact)
        if g_os == OS_MACOS {
            // macOS runs on processors that all have sdot.  When dst is
            // not an operand: movi v<dst>.2d, #0 ; sdot v<dst>.4s,
            // v<s>.16b, v<q>.16b for each half; else the same into v28
            // and v29, then mov v<dst>, v28 ; mov v<dst+1>, v29
            if dst != s && dst != q {
                mut h = 0
                while h < 2 {
                    mut r = a64(0x6F00E400 | (dst + h))
                    mut r = a64(0x4E809400 | ((q + h) << 16) | ((s + h) << 5) | (dst + h))
                    mut h = h + 1
                }
            } else {
                mut h = 0
                while h < 2 {
                    mut r = a64(0x6F00E41C + h)
                    mut r = a64(0x4E80941C | ((q + h) << 16) | ((s + h) << 5) | h)
                    mut h = h + 1
                }
                mut r = a64_vmov(dst, 28)
                mut r = a64_vmov(dst + 1, 29)
            }
        } else {
            // for each half: smull v28.8h, v<s>.8b, v<q>.8b ;
            // smull2 v29.8h, v<s>.16b, v<q>.16b ; saddlp v28.4s, v28.8h ;
            // saddlp v29.4s, v29.8h ; addp v<dst+h>.4s, v28.4s, v29.4s
            // (the first half reads only the first halves)
            mut h = 0
            while h < 2 {
                mut r = a64(0x0E20C01C | ((q + h) << 16) | ((s + h) << 5))
                mut r = a64(0x4E20C01D | ((q + h) << 16) | ((s + h) << 5))
                mut r = a64(0x4E602B9C)
                mut r = a64(0x4E602BBD)
                mut r = a64(0x4EBDBF80 | (dst + h))
                mut h = h + 1
            }
        }
    }
    if g_kvpo_op == INS_I32X8_HADD {
        // i32x8.hadd: the neighbouring lanes added, a's then b's:
        // addp v<dst>.4s, v<s>.4s, v<s+1>.4s ;
        // addp v<dst+1>.4s, v<q>.4s, v<q+1>.4s.  When dst is b, the
        // second first; when it is both, the first through v30.
        if dst != q {
            mut r = a64(0x4EA0BC00 | ((s + 1) << 16) | (s << 5) | dst)
            mut r = a64(0x4EA0BC00 | ((q + 1) << 16) | (q << 5) | (dst + 1))
        } else if dst != s {
            mut r = a64(0x4EA0BC00 | ((q + 1) << 16) | (q << 5) | (dst + 1))
            mut r = a64(0x4EA0BC00 | ((s + 1) << 16) | (s << 5) | dst)
        } else {
            mut r = a64(0x4EA0BC00 | ((s + 1) << 16) | (s << 5) | 30)
            mut r = a64(0x4EA0BC00 | ((q + 1) << 16) | (q << 5) | (dst + 1))
            mut r = a64_vmov(dst, 30)
        }
    }
    mut r = 0
}

// The scalar local slot onto the operand stack: a local in a register
// is taken as it is (no code), one in the frame is loaded.
fn a64_k_push_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let d: i64 = 0
    mut reg = kslot_reg(slot)
    mut d = k_push()
    if reg >= 0 {
        __mem_store(g_ks_al + d * 8, reg)
    } else if g_kreg == 1 {
        mut r = a64_r_mem(1, d, kreg_loff(slot))
    } else {
        // ldr x<d>, [sp, #off] (in a copy of a loop: where il_mbase and
        // il_moff say)
        mut r = a64(0xF9400000 | ((il_moff(slot) / 8) << 10) | (il_mbase(slot) << 5) | d)
    }
    mut r = 0
}

// The top of the operand stack into the scalar local slot.
fn a64_k_pop_local(slot: i64) (r: i64)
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
                    mut r = a64_k_cset(reg, g_kpf_c)
                    mut g_kpf_d = -1
                } else if al >= 0 {
                    mut r = a64_mov(reg, al)
                } else if __mem_load(g_ks_ck + d * 8) == 1 {
                    mut r = a64_imm(reg, __mem_load(g_ks_cv + d * 8))
                } else {
                    mut r = a64_mov(reg, d)
                }
            }
        } else {
            // str x<v>, [sp, #off]
            mut v = ks_reg(d)
            if g_kreg == 1 {
                mut r = a64_r_mem(0, v, kreg_loff(slot))
            } else {
                mut r = a64(0xF9000000 | ((il_moff(slot) / 8) << 10) | (il_mbase(slot) << 5) | v)
            }
        }
        mut r = k_pop()
    }
    mut r = 0
}

// The vector local slot onto the vector stack.
fn a64_kv_push_local(slot: i64) (r: i64)
{
    let reg: i64 = 0
    let p: i64 = 0
    mut reg = kslot_reg(slot)
    mut p = kv_push()
    if reg >= 0 {
        __mem_store(g_kv_al + p * 8, reg)
    } else {
        mut r = a64_k_qpair(1, kern_vtreg(p), 31, kslot_off(slot))
    }
    mut r = 0
}

// A load into the vector registers p, p + 1 has just been written: its
// last n instructions (n = 1, ldp, or 2, shll and shll2) end at the
// code position now, which a64_kv_pop_local may change to load into a
// local instead.
fn a64_kv_loaded(n: i64, p: i64) (r: i64)
{
    mut g_kvld_end = g_code_pos
    mut g_kvld_n = n
    mut g_kvld_p = p
    mut r = 0
}

// 1 when the instructions just written (a64_kv_loaded) load the top of
// the vector stack, a vector of its own that no other entry shares; then
// they load into v<reg>, v<reg + 1> instead.
fn a64_kv_reload(reg: i64) (r: i64)
{
    let p: i64 = 0
    let d: i64 = 0
    let w: i64 = 0
    let at: i64 = 0
    mut r = 0
    mut p = g_kvd - 1
    if g_kvld_end == g_code_pos && g_kvld_end > 0 && kern_vtreg(p) == g_kvld_p && __mem_load(g_kv_al + p * 8) < 0 {
        mut r = 1
        mut d = 0
        while d < g_kvd {
            if __mem_load(g_kv_al + d * 8) == reg { mut r = 0 }
            mut d = d + 1
        }
    }
    if r == 1 {
        if g_emit == 1 {
            if g_kvld_n == 1 {
                // ldp: Rt in bits 0 to 4, Rt2 in bits 10 to 14
                mut at = g_code_pos - 4
                mut w = a64_word_at(at)
                mut w = (w & (0xFFFFFFFF - 0x7C1F)) | ((reg + 1) << 10) | reg
                mut r = a64_word_put(at, w)
            } else {
                // shll and shll2: Rd in bits 0 to 4
                mut at = g_code_pos - 8
                mut w = a64_word_at(at)
                mut r = a64_word_put(at, (w & (0xFFFFFFFF - 31)) | reg)
                mut w = a64_word_at(at + 4)
                mut r = a64_word_put(at + 4, (w & (0xFFFFFFFF - 31)) | (reg + 1))
            }
        }
        mut g_kvld_end = 0
        mut r = 1
    }
}

// The instruction word written at code position at (phase 2).
fn a64_word_at(at: i64) (r: i64)
{
    mut r = __byte_load(g_code, at) | (__byte_load(g_code, at + 1) << 8) | (__byte_load(g_code, at + 2) << 16) | (__byte_load(g_code, at + 3) << 24)
}

fn a64_word_put(at: i64, w: i64) (r: i64)
{
    __byte_store(g_code, at, w & 255)
    __byte_store(g_code, at + 1, (w >> 8) & 255)
    __byte_store(g_code, at + 2, (w >> 16) & 255)
    __byte_store(g_code, at + 3, (w >> 24) & 255)
    mut r = 0
}

// The top of the vector stack into the vector local slot.
fn a64_kv_pop_local(slot: i64) (r: i64)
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
            } else {
                // a load straight into the local
                if a64_kv_reload(reg) == 1 {
                    __mem_store(g_kv_al + p * 8, reg)
                }
            }
            if __mem_load(g_kv_al + p * 8) != reg {
                mut r = kv_unalias(reg)
                mut src = kv_reg(p)
                mut r = a64_vmov(reg, src)
                mut r = a64_vmov(reg + 1, src + 1)
            }
        } else {
            mut r = a64_k_qpair(0, kv_reg(p), 31, kslot_off(slot))
        }
        mut r = kv_pop()
    }
    mut r = 0
}

// The memory instructions in a kernel (see a64_memory).
fn a64_k_memory(op: i64) (r: i64)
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
        mut b = a64_k_base(ks_reg(d))
        mut t = kern_treg(d)
        // ldr x ; ldrb w ; ldrsw x ; ldr w ; ldrsh x ; ldrh w ; ldrsb x
        if ty == MT_I64 { mut r = a64(0xF9400000 | (b << 5) | t) }
        if ty == MT_U8 { mut r = a64(0x39400000 | (b << 5) | t) }
        if ty == MT_I32 { mut r = a64(0xB9800000 | (b << 5) | t) }
        if ty == MT_U32 { mut r = a64(0xB9400000 | (b << 5) | t) }
        if ty == MT_I16 { mut r = a64(0x79800000 | (b << 5) | t) }
        if ty == MT_U16 { mut r = a64(0x79400000 | (b << 5) | t) }
        if ty == MT_I8 { mut r = a64(0x39800000 | (b << 5) | t) }
        if ty == MT_F32 {
            // ldr s30, [x<b>] ; fcvt d30, s30 ; fmov x<t>, d30
            mut r = a64(0xBD40001E | (b << 5))
            mut r = a64(0x1E22C3DE)
            mut r = a64(0x9E6603C0 | t)
        }
        if ty == MT_BF16 {
            // ldrh w<t>, [x<b>] ; lsl w<t>, w<t>, #16 ; fmov s30, w<t> ;
            // fcvt d30, s30 ; fmov x<t>, d30
            mut r = a64(0x79400000 | (b << 5) | t)
            mut r = a64(0x53103C00 | (t << 5) | t)
            mut r = a64(0x1E27001E | (t << 5))
            mut r = a64(0x1E22C3DE)
            mut r = a64(0x9E6603C0 | t)
        }
        mut r = ks_set(d)
    } else {
        if ty == MT_BF16 {
            // the code below changes the flags and uses x<v>
            mut r = ks_flags()
            mut v = ks_own(g_kd - 1)
        } else {
            mut v = ks_reg(g_kd - 1)
        }
        mut b = a64_k_base(ks_reg(g_kd - 2))
        mut r = k_pop()
        mut r = k_pop()
        // str x ; strb w ; str w ; strh w
        if ty == MT_I64 { mut r = a64(0xF9000000 | (b << 5) | v) }
        if ty == MT_U8 { mut r = a64(0x39000000 | (b << 5) | v) }
        if ty == MT_I32 { mut r = a64(0xB9000000 | (b << 5) | v) }
        if ty == MT_I16 { mut r = a64(0x79000000 | (b << 5) | v) }
        if ty >= 11 {
            // fmov d30, x<v> ; fcvt s30, d30
            mut r = a64(0x9E67001E | (v << 5))
            mut r = a64(0x1E6243DE)
        }
        if ty == MT_F32 {
            // str s30, [x<b>]
            mut r = a64(0xBD00001E | (b << 5))
        }
        if ty == MT_BF16 {
            // As a64_memory: the upper half rounded to nearest even, a
            // NaN quiet.  fmov w16, s30 ; lsr w17, w16, #16 ;
            // and w17, w17, #1 ; add w17, w17, w16 ; mov w<v>, #0x7fff ;
            // add w17, w17, w<v> ; lsr w17, w17, #16 ; lsr w<v>, w16, #16 ;
            // orr w<v>, w<v>, #0x40 ; fcmp s30, s30 ;
            // csel w16, w<v>, w17, vs ; strh w16, [x<b>]
            mut r = a64(0x1E2603D0)
            mut r = a64(0x53107E11)
            mut r = a64(0x12000231)
            mut r = a64(0x0B100231)
            mut r = a64(0x528FFFE0 | v)
            mut r = a64(0x0B000231 | (v << 16))
            mut r = a64(0x53107E31)
            mut r = a64(0x53107E00 | v)
            mut r = a64(0x321A0000 | (v << 5) | v)
            mut r = a64(0x1E3E23C0)
            mut r = a64(0x1A916010 | (v << 5))
            mut r = a64(0x79000010 | (b << 5))
        }
    }
    mut r = 0
}

// The condition that fcmp leaves for the comparison flt (151) to feq (155)
// of two floats, false when one of them is NaN: mi, ls, gt, ge, eq.
fn a64_fcond(bid: i64) (r: i64)
{
    mut r = 0
    if bid == BI_FLT { mut r = 4 }
    if bid == BI_FLE { mut r = 9 }
    if bid == BI_FGT { mut r = 12 }
    if bid == BI_FGE { mut r = 10 }
}

// The builtins a kernel may call: the float arithmetic (fadd, fsub, fmul,
// fdiv, f2i, i2f, f32_round, fsqrt) and comparisons (flt to feq) on its
// registers, and bounds_fail, which ends the program.
fn a64_k_builtin() (r: i64)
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
            // fmov d30, x<t> ; fmov d31, x<u> ; fop d30, d30, d31 ;
            // fmov x<d>, d30
            mut r = a64(0x9E67001E | (t << 5))
            mut r = a64(0x9E67001F | (u << 5))
            if g_a == BI_FADD { mut r = a64(0x1E7F2BDE) }
            if g_a == BI_FSUB { mut r = a64(0x1E7F3BDE) }
            if g_a == BI_FMUL { mut r = a64(0x1E7F0BDE) }
            if g_a == BI_FDIV { mut r = a64(0x1E7F1BDE) }
            mut r = a64(0x9E6603C0 | kern_treg(d))
            mut r = ks_set(d)
            mut done = 1
        }
    }
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            if g_b != 2 { mut r = fail_count(2) }
            mut u = ks_reg(g_kd - 1)
            mut d = g_kd - 2
            mut t = ks_reg(d)
            mut r = k_pop()
            // fmov d30, x<t> ; fmov d31, x<u> ; fcmp d30, d31 ;
            // cset x<d>, <condition>
            mut r = a64(0x9E67001E | (t << 5))
            mut r = a64(0x9E67001F | (u << 5))
            mut r = a64(0x1E7F23C0)
            mut r = a64_k_cset(kern_treg(d), a64_fcond(g_a))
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
        // fmov d30, x<t> ; fcvtzs x<u>, d30
        mut r = a64(0x9E67001E | (t << 5))
        mut r = a64(0x9E7803C0 | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_I2F {
        if g_b != 1 { mut r = fail_count(1) }
        // scvtf d30, x<t> ; fmov x<u>, d30
        mut r = a64(0x9E62001E | (t << 5))
        mut r = a64(0x9E6603C0 | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_F32_ROUND {
        if g_b != 1 { mut r = fail_count(1) }
        // fmov d30, x<t> ; fcvt s30, d30 ; fcvt d30, s30 ; fmov x<u>, d30
        mut r = a64(0x9E67001E | (t << 5))
        mut r = a64(0x1E6243DE)
        mut r = a64(0x1E22C3DE)
        mut r = a64(0x9E6603C0 | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_FSQRT {
        if g_b != 1 { mut r = fail_count(1) }
        // fmov d30, x<t> ; fsqrt d30, d30 ; fmov x<u>, d30
        mut r = a64(0x9E67001E | (t << 5))
        mut r = a64(0x1E61C3DE)
        mut r = a64(0x9E6603C0 | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_POPCOUNT {
        if g_b != 1 { mut r = fail_count(1) }
        if g_cpu_glob >= 0 {
            // where the processor counts the bits of a register itself
            // (the word of a64_cpu_setup is not 0): ldr x16, [x19, #word] ;
            // cbz x16, vector ; cnt x<u>, x<t> ; b done ; vector: (the
            // four instructions below) ; done:
            if g_cpu_glob < 4096 {
                mut r = a64(0xF9400270 | (g_cpu_glob << 10))
            } else {
                mut r = a64_imm(16, g_cpu_glob * 8)
                mut r = a64(0xF8706A70)
            }
            mut r = a64(0xB4000070)
            mut r = a64(0xDAC01C00 | (t << 5) | u)
            mut r = a64(0x14000005)
        }
        // fmov d30, x<t> ; cnt v30.8b, v30.8b ; addv b30, v30.8b ;
        // fmov w<u>, s30
        mut r = a64(0x9E67001E | (t << 5))
        mut r = a64(0x0E205BDE)
        mut r = a64(0x0E31BBDE)
        mut r = a64(0x1E2603C0 | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_CLZ || g_a == BI_CTZ {
        if g_b != 1 { mut r = fail_count(1) }
        // rbit x<u>, x<t> (ctz only) ; clz x<u>, x<t>
        if g_a == BI_CTZ {
            mut r = a64(0xDAC00000 | (t << 5) | u)
            mut t = u
        }
        mut r = a64(0xDAC01000 | (t << 5) | u)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_PREFETCH {
        if g_b != 1 { mut r = fail_count(1) }
        // prfm pldl1keep, [x<t>] ; the result is 0
        mut r = a64(0xF9800000 | (t << 5))
        mut r = a64_imm(u, 0)
        mut r = ks_set(d)
        mut done = 1
    }
    if g_a == BI_BOUNDS_FAIL {
        // bounds_fail(file, line, i, n): the four arguments on the machine
        // stack, as for a function of the runtime, and its call, which
        // does not return.  str x<k>, [sp, #-16]! ... ; bl ;
        // add sp, sp, #64
        if g_b != 4 { mut r = fail_count(4) }
        if g_kd < 4 {
            mut r = fail("the operand stack of the .kernel is empty here")
        } else {
            mut k = g_kd - 4
            while k < g_kd {
                mut r = a64(0xF81F0FE0 | ks_reg(k))
                mut k = k + 1
            }
            mut target = rtl_target()
            mut r = a64_branch(0x94000000, target)
            mut r = a64(0x910103FF)
            mut g_kd = g_kd - 4
            mut t = k_push()
            mut r = a64_mov(t, 0)
        }
        mut done = 1
    }
    if done == 0 {
        mut r = fail("a .kernel calls no builtin but fadd, fsub, fmul, fdiv, flt, fle, fgt, fge, feq, f2i, i2f, f32_round, fsqrt, popcount, clz, ctz, prefetch and bounds_fail")
    }
    mut r = 0
}

// The two-operand instructions of whole numbers: the first operand at
// depth d - 1, the second at d (the top), the result at d - 1.  A
// constant second operand that fits goes into the instruction (add and
// sub of 0 to 4095, mul by a power of 2, the shifts).  Returns 1 when op
// is one of them.
fn a64_k_binary(op: i64) (r: i64)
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
                if c < 4096 {
                    // add (sub) x<dst>, x<t>, #c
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
                        // lsl x<dst>, x<t>, #k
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
                    // asr x8, x<t>, #63 ; add x8, x<t>, x8, lsr #(64 - k):
                    // t, and 2^k - 1 more when it is negative, so that
                    // the shift rounds to 0 as the division does
                    mut r = a64(0x937FFC08 | (t << 5))
                    mut r = a64(0x8B480008 | ((64 - k) << 10) | (t << 5))
                    if (p >> 6) == KPO_DIV {
                        // asr x<dst>, x8, #k
                        mut r = a64(0x9340FD00 | (k << 16) | dst)
                    } else {
                        // and x8, x8, #-(2^k) ; sub x<dst>, x<t>, x8
                        mut r = a64(0x92400108 | ((64 - k) << 16) | ((63 - k) << 10))
                        mut r = a64(0xCB080000 | (t << 5) | dst)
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
                        // lsl x<dst>, x<t>, #c
                        mut g_kpo_a = t
                        mut g_kpo_b = c
                        mut g_kpo_op = KPO_SHL
                        mut done = 2
                    } else {
                        // asr (lsr) x<dst>, x<t>, #c
                        if op == INS_I64_SHR {
                            mut r = a64(0x9340FC00 | (c << 16) | (t << 5) | dst)
                        } else {
                            mut r = a64(0xD340FC00 | (c << 16) | (t << 5) | dst)
                        }
                        mut done = 1
                    }
                }
            }
        }
        if done == 0 {
            mut u = ks_reg(d)
            mut t = ks_reg(d - 1)
            if k_is_div(op) == 1 {
                mut r = a64_k_binop(op, dst, t, u)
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

// i64.add of a value and a shift not written yet (g_kpo, lsl): one add
// with the shift in it, not written yet either.  Returns 0, and writes
// nothing, for any other add.
fn k_add_shift() (r: i64)
{
    let d: i64 = 0
    let a: i64 = 0
    let m: i64 = 0
    let sh: i64 = 0
    mut r = 0
    if g_kpo == 1 {
        if g_kpo_op == KPO_SHL {
            mut d = g_kd - 1
            mut m = g_kpo_a
            mut sh = g_kpo_b
            mut g_kpo = 0
            mut a = ks_reg(d - 1)
            mut r = k_pop()
            mut r = ks_set(d - 1)
            mut g_kpo = 1
            mut g_kpo_op = KPO_ADD_SHL
            mut g_kpo_a = a
            mut g_kpo_b = m
            mut g_kpo_s = sh
            mut r = 1
        }
    }
}

// op x<dst>, x<t>, x<u> for the two-operand instructions.
fn a64_k_binop(op: i64, dst: i64, t: i64, u: i64) (r: i64)
{
    let ops: i64 = 0
    mut ops = (u << 16) | (t << 5) | dst
    if op == INS_I64_ADD { mut r = a64(0x8B000000 | ops) }
    if op == INS_I64_SUB { mut r = a64(0xCB000000 | ops) }
    if op == INS_I64_MUL { mut r = a64(0x9B007C00 | ops) }
    if op == INS_I64_DIV { mut r = a64(0x9AC00C00 | ops) }
    if op == INS_I64_REM {
        // sdiv x8, x<t>, x<u> ; msub x<dst>, x8, x<u>, x<t>
        mut r = a64(0x9AC00C08 | (u << 16) | (t << 5))
        mut r = a64(0x9B008100 | (u << 16) | (t << 10) | dst)
    }
    if op == INS_I64_DIV_U { mut r = a64(0x9AC00800 | ops) }
    if op == INS_I64_REM_U {
        // the same with udiv
        mut r = a64(0x9AC00808 | (u << 16) | (t << 5))
        mut r = a64(0x9B008100 | (u << 16) | (t << 10) | dst)
    }
    if op == INS_I64_AND { mut r = a64(0x8A000000 | ops) }
    if op == INS_I64_OR { mut r = a64(0xAA000000 | ops) }
    if op == INS_I64_XOR { mut r = a64(0xCA000000 | ops) }
    if op == INS_I64_SHL { mut r = a64(0x9AC02000 | ops) }
    if op == INS_I64_SHR { mut r = a64(0x9AC02800 | ops) }
    if op == INS_I64_SHR_U { mut r = a64(0x9AC02400 | ops) }
    mut r = 0
}

// 1 when op is a two-operand instruction of whole numbers (not a
// comparison).
fn k_is_binary(op: i64) (r: i64)
{
    mut r = 0
    if op >= INS_I64_ADD {
        if op <= INS_I64_REM { mut r = 1 }
    }
    if op >= INS_I64_AND {
        if op <= INS_I64_XOR { mut r = 1 }
    }
    if op >= INS_I64_SHL {
        if op <= INS_I64_SHR_U { mut r = 1 }
    }
    if k_is_div(op) == 1 { mut r = 1 }
}

// What a shift or a mask does in place of op with the constant c (not
// negative) as its second operand: a division or a remainder by a power
// of two from 2 to 2^62, and an and with 2^k - 1, the low k bits.
// Returns KPO_... * 64 + k, or 0 when op and c are not such a pair.
fn k_pow2(op: i64, c: i64) (r: i64)
{
    let k: i64 = 0
    let what: i64 = 0
    mut r = 0
    mut what = 0
    if op == INS_I64_DIV { mut what = KPO_DIV }
    if op == INS_I64_REM { mut what = KPO_REM }
    if op == INS_I64_DIV_U { mut what = KPO_SHR_U }
    if op == INS_I64_REM_U { mut what = KPO_LOW }
    if op == INS_I64_AND { mut what = KPO_LOW }
    if what != 0 {
        mut k = 1
        while k < 63 {
            if op == INS_I64_AND {
                if c == (1 << k) - 1 { mut r = what * 64 + k }
            } else if c == (1 << k) {
                mut r = what * 64 + k
            }
            mut k = k + 1
        }
    }
}

// 1 for the divisions and remainders, with and without the sign.
fn k_is_div(op: i64) (r: i64)
{
    mut r = 0
    if op == INS_I64_DIV { mut r = 1 }
    if op == INS_I64_REM { mut r = 1 }
    if op == INS_I64_DIV_U { mut r = 1 }
    if op == INS_I64_REM_U { mut r = 1 }
}

// A comparison (32 to 39): it is not written yet (g_kpc), so that a
// branch, a ! or an && can take it as it is.
fn k_compare(op: i64) (r: i64)
{
    let d: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let imm: i64 = 0
    mut r = ks_pend()
    mut d = g_kd - 1
    if d < 1 {
        mut r = fail("the operand stack of the .kernel is empty here")
    } else {
        if g_kpf_d >= d - 1 {
            mut r = ks_cset(g_kpf_d)
        }
        mut imm = ks_imm12(d)
        if imm == 1 {
            mut b = __mem_load(g_ks_cv + d * 8)
        } else {
            mut b = ks_reg(d)
        }
        mut a = ks_reg(d - 1)
        mut r = k_pop()
        mut r = ks_set(d - 1)
        mut g_kpc = 1
        mut g_kpc_a = a
        mut g_kpc_b = b
        mut g_kpc_i = imm
        mut g_kpc_c = k_cond(op)
    }
    mut r = 0
}

// i64.eqz: the opposite of a comparison, or a comparison with 0.
fn k_eqz() (r: i64)
{
    let d: i64 = 0
    let a: i64 = 0
    mut d = g_kd - 1
    if g_kpc == 1 {
        mut g_kpc_c = g_kpc_c ^ 1
    } else if g_kpf_d == d {
        mut g_kpf_c = g_kpf_c ^ 1
    } else {
        mut a = ks_reg(d)
        mut r = ks_set(d)
        mut g_kpc = 1
        mut g_kpc_a = a
        mut g_kpc_b = 0
        mut g_kpc_i = 1
        mut g_kpc_c = 0
    }
    mut r = 0
}

// i64.and of a comparison in the flags (below) and one not written yet
// (the top): ccmp, the result in the flags.  Returns 0, and writes
// nothing, for any other and.
fn k_and_flags() (r: i64)
{
    mut r = 0
    if g_kpc == 1 {
        if g_kpf_d == g_kd - 2 {
            if g_isa == ISA_AARCH64 {
                // ccmp x<a>, x<b> (or #b), #nzcv, <the condition below>
                if g_kpc_i == 1 {
                    if g_kpc_b < 32 {
                        mut r = a64(0xFA400800 | (g_kpc_b << 16) | (g_kpf_c << 12) | (g_kpc_a << 5) | k_nzcv_false(g_kpc_c))
                        mut r = 1
                    }
                } else {
                    mut r = a64(0xFA400000 | (g_kpc_b << 16) | (g_kpf_c << 12) | (g_kpc_a << 5) | k_nzcv_false(g_kpc_c))
                    mut r = 1
                }
            }
            if r == 1 {
                mut g_kpf_c = g_kpc_c
                mut g_kpc = 0
                mut g_kd = g_kd - 1
            }
        }
    }
}

// br_if (81) or br_ifz (82): a comparison goes into a conditional
// branch.  Every entry below the condition goes into its register first.
fn a64_k_brcond(op: i64) (r: i64)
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
    if kind == 2 {
        // the flags must stay: no other entry is in them (g_kpc is 0
        // and g_kpf_d was d)
        mut r = ks_sync(g_kd)
    } else {
        mut r = ks_sync(g_kd)
    }
    mut r = kern_label_note(g_kd)
    if op == INS_BR_IFZ { mut c = c ^ 1 }
    if kind == 1 {
        mut r = a64_k_cmp(a, b, imm)
    }
    if kind == 0 {
        if op == INS_BR_IF {
            mut r = a64_k_cbr(0xB5000000, g_a, v)
        } else {
            mut r = a64_k_cbr(0xB4000000, g_a, v)
        }
    } else {
        mut r = a64_k_bcond(c, g_a)
    }
    mut r = 0
}

// frame_new of the local of bytes in slot: its address into the
// register of a new entry of the stack, and its bytes 0.  In the
// interleaved copy of a loop the bytes are in the context of the turn.
fn a64_k_frame_new(slot: i64) (r: i64)
{
    let d: i64 = 0
    let t: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    mut d = k_push()
    mut t = kern_treg(d)
    mut n = kslot_bytes(slot)
    if g_il_mode == 2 && il_s(slot, IS_OFF) != 0 {
        mut r = il_lea(t, il_creg(), il_s(slot, IS_OFF) - 1)
    } else {
        mut r = il_lea(t, 31, kslot_off(slot))
    }
    // movi v30.16b, #0
    mut r = a64(0x4F00E41E)
    if n <= 256 {
        // stp q30, q30, [x<t>, #(32 * i)]
        mut i = 0
        while i < n / 32 {
            mut r = a64(0xAD007800 | ((i * 2) << 15) | (t << 5) | 30)
            mut i = i + 1
        }
    } else {
        // mov x16, x<t> ; add x17, x<t>, #n ;
        // loop: stp q30, q30, [x16], #32 ; cmp x16, x17 ; b.lo loop
        mut r = a64_mov(16, t)
        mut r = il_lea(17, t, n)
        mut r = a64(0xAC817A1E)
        mut r = a64(0xEB11021F)
        mut r = a64(0x54FFFFC3)
    }
    mut r = ks_set(d)
}

// Write one instruction of a kernel as aarch64 code.
fn a64_k_ins(op: i64) (r: i64)
{
    let done: i64 = 0
    let d: i64 = 0
    let t: i64 = 0
    let u: i64 = 0
    let prev: i64 = 0
    mut done = 0
    mut prev = 0
    // the instructions that take a comparison as it is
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
        mut r = a64_k_brcond(op)
        mut done = 1
    }
    if op == INS_BR_IFZ {
        mut r = a64_k_brcond(op)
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
                mut r = a64_k_pop_local(g_a)
            } else {
                if g_kpo == 1 {
                    mut r = ks_po_write(kern_treg(g_kd - 1))
                    mut r = ks_set(g_kd - 1)
                }
                mut r = ks_cmp()
                mut r = a64_kv_pop_local(g_a)
            }
            mut done = 1
        }
    }
    if done == 0 {
        // a result or a comparison not written yet is written now: its
        // registers may change
        mut r = ks_pend()
    }
    if op == INS_PUSH_I64 {
        mut d = k_push()
        __mem_store(g_ks_ck + d * 8, 1)
        __mem_store(g_ks_cv + d * 8, g_a)
        mut done = 1
    }
    if op == INS_PUSH_NULL {
        // push_null: 0
        mut d = k_push()
        __mem_store(g_ks_ck + d * 8, 1)
        __mem_store(g_ks_cv + d * 8, 0)
        mut done = 1
    }
    if op == INS_PUSH_STR {
        // the string is in the data, after the globals:
        // mov x8, #off ; add x<t>, x19, x8
        mut t = k_push()
        mut r = a64_imm(8, g_glob_n * 8 + g_a)
        mut r = a64(0x8B080260 | t)
        mut done = 1
    }
    if op == INS_PUSH_LOCAL {
        if kslot_kind(g_a) == 0 {
            mut r = a64_k_push_local(g_a)
        } else {
            mut r = a64_kv_push_local(g_a)
        }
        mut done = 1
    }
    if op == INS_PUSH_GLOBAL {
        mut t = k_push()
        if g_a < 4096 {
            // ldr x<t>, [x19, #8 * slot]
            mut r = a64(0xF9400260 | (g_a << 10) | t)
        } else {
            // mov x8, #(8 * slot) ; ldr x<t>, [x19, x8]
            mut r = a64_imm(8, g_a * 8)
            mut r = a64(0xF8686A60 | t)
        }
        mut done = 1
    }
    if op == INS_POP_GLOBAL {
        mut t = ks_reg(g_kd - 1)
        if g_a < 4096 {
            mut r = a64(0xF9000260 | (g_a << 10) | t)
        } else {
            mut r = a64_imm(8, g_a * 8)
            mut r = a64(0xF8286A60 | t)
        }
        mut r = k_pop()
        mut done = 1
    }
    if op == INS_I64_NEG {
        // neg x<t>, x<u>
        mut d = g_kd - 1
        mut u = ks_reg(d)
        mut t = kern_treg(d)
        mut r = a64(0xCB0003E0 | (u << 16) | t)
        mut r = ks_set(d)
        mut done = 1
    }
    if op == INS_BR {
        mut r = ks_sync(g_kd)
        mut r = kern_label_note(g_kd)
        mut r = a64_branch(0x14000000, g_a)
        mut prev = 1
        mut done = 1
    }
    if op == INS_FRAME_NEW {
        mut r = a64_k_frame_new(g_a)
        mut done = 1
    }
    if op == INS_RET {
        mut r = ks_flags()
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut r = a64_mov(0, t)
        mut r = a64_k_return()
        mut prev = 1
        mut done = 1
    }
    if op == INS_RET2 {
        // ret2: the first result in x0, the second in x1
        mut r = ks_flags()
        mut u = ks_reg(g_kd - 1)
        mut t = ks_reg(g_kd - 2)
        mut r = k_pop()
        mut r = k_pop()
        mut r = a64_mov(0, t)
        mut r = a64_mov(1, u)
        mut r = a64_k_return()
        mut prev = 1
        mut done = 1
    }
    if op == INS_CALL_BUILTIN {
        mut r = a64_k_builtin()
        mut done = 1
    }
    if mem_type(op) >= 0 && done == 0 {
        mut r = a64_k_memory(op)
        mut done = 1
    }
    if op >= INS_F32X8_SPLAT {
        mut r = a64_kv_ins(op)
        mut done = 1
    }
    if done == 0 {
        mut done = a64_k_binary(op)
    }
    if done == 0 {
        mut r = fail("a .kernel has no calls, system calls or coroutines")
    }
    mut g_kprev = prev
    mut r = 0
}

// Write one vector instruction of a kernel as NEON code.  A vector of
// the stack at depth k is the pair v(2k), v(2k + 1): lanes 0 to 3, then 4
// to 7.  An operand may still be a vector local (kv_reg).
fn a64_kv_ins(op: i64) (r: i64)
{
    let t: i64 = 0
    let p: i64 = 0
    let q: i64 = 0
    let h: i64 = 0
    let b: i64 = 0
    let s: i64 = 0
    if op == INS_F32X8_SPLAT {
        // f32x8.splat: fmov d30, x<t> ; fcvt s30, d30 ;
        // dup v<p>.4s, v30.s[0] ; mov v<p+1>, v<p>
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = a64(0x9E67001E | (t << 5))
        mut r = a64(0x1E6243DE)
        mut r = a64(0x4E0407C0 | p)
        mut r = a64_vmov(p + 1, p)
    }
    if op == INS_F32X8_LOAD {
        // f32x8.load: ldp q<p>, q<p+1>, [x<t>, #off]
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = a64_k_qpair(1, p, t, g_a)
        mut r = a64_kv_loaded(1, p)
    }
    if op == INS_F32X8_LOAD_BF16 {
        // f32x8.load_bf16: ldr q30, [x<t>, #off] ;
        // shll v<p>.4s, v30.4h, #16 ; shll2 v<p+1>.4s, v30.8h, #16
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut b = t
        mut h = g_a
        if (h & 15) != 0 { mut b = 99 }
        if h < 0 { mut b = 99 }
        if h > 65520 { mut b = 99 }
        if b == 99 {
            mut r = a64_imm(8, h)
            mut r = a64(0x8B080008 | (t << 5))
            mut b = 8
            mut h = 0
        }
        mut r = a64(0x3DC0001E | ((h / 16) << 10) | (b << 5))
        mut r = a64(0x2E613BC0 | p)
        mut r = a64(0x6E613BC0 | (p + 1))
        mut r = a64_kv_loaded(2, p)
    }
    if op == INS_F32X8_STORE {
        // f32x8.store: stp q<p>, q<p+1>, [x<t>, #off]
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut r = a64_k_qpair(0, p, t, g_a)
    }
    if op >= INS_F32X8_ADD {
        if op <= INS_F32X8_DIV {
            // fadd, fsub, fmul or fdiv v<p>.4s, v<s>.4s, v<q>.4s, both
            // halves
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
            // min(a, b) is a < b ? a : b, max(a, b) is a > b ? a : b (the
            // rule of x86 minps and maxps, NaN and signed zeros too):
            // fcmgt v28.4s, ... ; bif v<p>.16b, v<q>.16b, v28.16b
            mut q = kv_reg(g_kvd - 1)
            mut p = kv_own(g_kvd - 2)
            mut r = kv_pop()
            mut h = 0
            while h < 2 {
                if op == INS_F32X8_MIN {
                    mut r = a64(0x6EA0E41C | ((p + h) << 16) | ((q + h) << 5))
                } else {
                    mut r = a64(0x6EA0E41C | ((q + h) << 16) | ((p + h) << 5))
                }
                mut r = a64(0x6EFC1C00 | ((q + h) << 5) | (p + h))
                mut h = h + 1
            }
        }
    }
    if op == INS_F32X8_SQRT {
        // fsqrt v<p>.4s, v<s>.4s, both halves
        mut s = kv_reg(g_kvd - 1)
        mut p = kern_vtreg(g_kvd - 1)
        __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
        mut r = a64(0x6EA1F800 | (s << 5) | p)
        mut r = a64(0x6EA1F800 | ((s + 1) << 5) | (p + 1))
    }
    if op == INS_I8X32_LOAD {
        // i8x32.load: ldp q<p>, q<p+1>, [x<t>, #off]
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = a64_k_qpair(1, p, t, g_a)
        mut r = a64_kv_loaded(1, p)
    }
    if op >= INS_I8X32_DOT4 {
        if op <= INS_I32X8_SUB || op == INS_I32X8_XOR {
            // i8x32.dot4, i32x8.hadd, i32x8.add, i32x8.sub, i32x8.xor:
            // written by a64_kv_po_write, into the local that takes the result when
            // the next instruction stores it (as f32x8.add)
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
    if op == INS_I32X8_SPLAT {
        // i32x8.splat: dup v<p>.4s, w<t> ; mov v<p+1>, v<p>
        mut t = ks_reg(g_kd - 1)
        mut r = k_pop()
        mut p = kern_vtreg(kv_push())
        mut r = a64(0x4E040C00 | (t << 5) | p)
        mut r = a64_vmov(p + 1, p)
    }
    if op == INS_I32X8_SUM {
        // i32x8.sum: the lanes added in 32 bits, the sign extended:
        // add v30.4s, v<p>.4s, v<p+1>.4s ; addv s30, v30.4s ;
        // smov x<t>, v30.s[0]
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = k_push()
        mut r = a64(0x4EA0841E | ((p + 1) << 16) | (p << 5))
        mut r = a64(0x4EB1BBDE)
        mut r = a64(0x4E042FC0 | t)
    }
    if op >= INS_I32X8_TO_F32 {
        if op <= INS_F32X8_TO_I32 || op == INS_I32X8_ROTL {
            // i32x8.to_f32, f32x8.to_i32, i32x8.rotl: written by
            // a64_kv_po_write
            mut g_kvpo_i = g_a
            mut s = kv_reg(g_kvd - 1)
            __mem_store(g_kv_al + (g_kvd - 1) * 8, -1)
            mut g_kvpo = 1
            mut g_kvpo_op = op
            mut g_kvpo_a = s
            mut g_kvpo_b = s
        }
    }
    if op == INS_F32X8_SUM {
        // f32x8.sum, folded in halves: lane j gets lane j + 4, then
        // j + 2, then j + 1.  fadd v30.4s, v<p>.4s, v<p+1>.4s ;
        // ext v31.16b, v30.16b, v30.16b, #8 ; fadd v30.4s, v30.4s, v31.4s ;
        // faddp s30, v30.2s ; fcvt d30, s30 ; fmov x<t>, d30
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = k_push()
        mut r = a64(0x4E20D41E | ((p + 1) << 16) | (p << 5))
        mut r = a64(0x6E1E43DF)
        mut r = a64(0x4E3FD7DE)
        mut r = a64(0x7E30DBDE)
        mut r = a64(0x1E22C3DE)
        mut r = a64(0x9E6603C0 | t)
    }
    if op == INS_F32X8_HMAX {
        // f32x8.hmax, folded in halves like the sum, the lane with the
        // higher place taking the place of the lower one when it is
        // greater (as the maximum of vec_max_f32): mov v30, v<p> ;
        // fcmgt v28.4s, v<p+1>.4s, v30.4s ; bit v30, v<p+1>, v28 ;
        // ext v31, v30, v30, #8 ; fcmgt v28, v31, v30 ; bit v30, v31, v28 ;
        // ext v31, v30, v30, #4 ; fcmgt ; bit ; fcvt d30, s30 ;
        // fmov x<t>, d30
        mut p = kv_reg(g_kvd - 1)
        mut r = kv_pop()
        mut t = k_push()
        mut r = a64_vmov(30, p)
        mut r = a64(0x6EBEE41C | ((p + 1) << 5))
        mut r = a64(0x6EBC1C1E | ((p + 1) << 5))
        mut r = a64(0x6E1E43DF)
        mut r = a64(0x6EBEE7FC)
        mut r = a64(0x6EBC1FFE)
        mut r = a64(0x6E1E23DF)
        mut r = a64(0x6EBEE7FC)
        mut r = a64(0x6EBC1FFE)
        mut r = a64(0x1E22C3DE)
        mut r = a64(0x9E6603C0 | t)
    }
    mut r = 0
}
