// DFVM assembler (selfhost/dfvm_as.al): functions with their values in registers.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Register functions ===
//
// A .func that is no coroutine and holds no other function is written by
// the code writer of the kernel functions, so that its values are in
// registers and not on the machine stack: a register function.
// (--registers=0 writes every .func value by value on the machine stack,
// as a coroutine is written.)  kreg_check reads the function first: the
// depth of the operand stack must be known at every line, the same
// wherever a label is reached from, and every line must be one this code
// writer knows.  A function that fails the check is written the old way.
// Both ways give the same results and are called alike: the arguments on
// the machine stack, the result in x0 (rax).
//
// What differs from a kernel:
//   - the operand stack has 8 registers (kreg_tn): x0 to x7 on aarch64;
//     rax, rcx, rdx, rsi, rdi, r8, r9 and r10 on x86-64.  A deeper entry
//     lies on the machine stack, as in a function written the old way.
//   - the locals with the most weight (kern_weigh) are in the registers
//     that every function keeps for its caller: x21 to x28 on aarch64,
//     r13 to r15 on x86-64.  The function saves the ones it uses.  The
//     other locals are in its frame.
//   - it calls.  The arguments go to the machine stack, where the called
//     function reads them.  An entry below the arguments that is in its
//     own register goes to its home in the frame for the time of the
//     call (kreg_save, kreg_restore).  The results stay in the result
//     registers until the next line that is not push_ret2 or push_retn
//     (kreg_settle).
//   - a line the kernel writer has no code for (most builtins, a system
//     call, push_fn), and a line that works on entries of the machine
//     stack, is written by the old code writer: its operands are pushed
//     first, and its result is popped (kreg_generic).
//
// The frame below the frame pointer: on aarch64 local j of the frame at
// x29 - 8 * (j + 1), the homes below the locals, and the saved registers
// in pairs at the bottom; on x86-64 the saved rbx at rbp - 8, then the
// same.  A function has as many homes as its deepest call needs
// (g_kr_hn, counted by kreg_check; 8 at most).

// The number of entries of the operand stack that have a register in a
// register function.
fn kreg_tn() (r: i64)
{
    mut r = 8
}

// The most locals a register function keeps in registers.
fn kreg_lmax() (r: i64)
{
    mut r = 8
    if g_isa == ISA_X86_64 { mut r = 3 }
}

// The register of the scalar local with rank k in a register function,
// or -(2 + j) when it is local j of the frame.
fn kreg_sreg(k: i64) (r: i64)
{
    if k < kreg_lmax() {
        mut r = 21 + k
        if g_isa == ISA_X86_64 { mut r = 13 + k }
    } else {
        mut r = 0 - (2 + (k - kreg_lmax()))
    }
}

// How far below the frame pointer local slot lies (a local of the
// frame: kslot_reg is -(2 + j)), and the home of depth d.
fn kreg_loff(slot: i64) (r: i64)
{
    let j: i64 = 0
    mut j = 0 - kslot_reg(slot) - 2
    mut r = 8 * (j + 1)
    if g_isa == ISA_X86_64 { mut r = r + 8 }
}

fn kreg_hoff(d: i64) (r: i64)
{
    mut r = 8 * g_kr_nfl + 8 * (d + 1)
    if g_isa == ISA_X86_64 { mut r = r + 8 }
}

// The bytes the function takes below its frame pointer (on x86-64 below
// the saved rbx): the locals of the frame, the homes and the saved
// registers.  The stack pointer stays a multiple of 16 on aarch64.
fn kreg_frame() (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = 8 * g_kr_nfl + 8 * g_kr_hn + 16 * ((g_kr_nreg + 1) / 2)
        mut r = ((r + 15) / 16) * 16
    } else {
        mut r = 8 * g_kr_nfl + 8 * g_kr_hn + 8 * g_kr_nreg
        mut r = ((r + 23) / 16) * 16 - 8
    }
}

// The value of a register function that is in no register of the
// stacks for a moment: x17 on aarch64 (x16 holds an address), r11 on
// x86-64.
fn kreg_tmp() (r: i64)
{
    mut r = 17
    if g_isa == ISA_X86_64 { mut r = 11 }
}

// ldr (load 1) or str (load 0) of x<t> and the word off bytes below
// x29.  A place more than 256 bytes below takes x16 for its address.
fn a64_r_mem(load: i64, t: i64, off: i64) (r: i64)
{
    if off <= 256 {
        if load == 1 {
            // ldur x<t>, [x29, #-off]
            mut r = a64(0xF8400000 | (((0 - off) & 511) << 12) | (29 << 5) | t)
        } else {
            // stur x<t>, [x29, #-off]
            mut r = a64(0xF8000000 | (((0 - off) & 511) << 12) | (29 << 5) | t)
        }
    } else {
        // sub x16, x29, #off (in two steps above 4095) ;
        // ldr (str) x<t>, [x16]
        mut r = a64(0xD1000000 | ((off & 4095) << 10) | (29 << 5) | 16)
        if off >= 4096 {
            mut r = a64(0xD1400000 | ((off >> 12) << 10) | (16 << 5) | 16)
        }
        if load == 1 {
            mut r = a64(0xF9400200 | t)
        } else {
            mut r = a64(0xF9000200 | t)
        }
    }
    mut r = 0
}

// Register reg from (load 1) or into (load 0) the word off bytes below
// the frame pointer.
fn kreg_mem(load: i64, reg: i64, off: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_r_mem(load, reg, off)
    } else if load == 1 {
        // mov reg, [rbp - off]
        mut r = x64_k_rm(0, 1, 1, 0x8B, reg, 5, 0 - off)
    } else {
        // mov [rbp - off], reg
        mut r = x64_k_rm(0, 1, 1, 0x89, reg, 5, 0 - off)
    }
    mut r = 0
}

// Register reg onto the machine stack as an entry of the operand stack
// (16 bytes on aarch64, 8 on x86-64), and the top entry of the machine
// stack into register reg.  Neither changes the flags.
fn kreg_mpush(reg: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // str x<reg>, [sp, #-16]!
        mut r = a64(0xF81F0FE0 | reg)
    } else {
        // push reg
        if reg >= 8 { mut r = code8(0x41) }
        mut r = code8(0x50 + (reg & 7))
    }
    mut r = 0
}

fn kreg_mpop(reg: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // ldr x<reg>, [sp], #16
        mut r = a64_pop(reg)
    } else {
        // pop reg
        if reg >= 8 { mut r = code8(0x41) }
        mut r = code8(0x58 + (reg & 7))
    }
    mut r = 0
}

// The number that ends the line: the count of call, call_builtin,
// call_ptr, syscall and retn.  -1 when the line does not end in one.
fn kreg_count() (r: i64)
{
    let more: i64 = 0
    let ws: i64 = 0
    let wl: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    let bad: i64 = 0
    mut wl = 0
    mut more = 1
    while more == 1 {
        if scan_word() == 0 {
            if g_lp < g_le {
                mut g_lp = g_lp + 1
            } else {
                mut more = 0
            }
        } else {
            mut ws = g_ws
            mut wl = g_wl
        }
    }
    mut bad = 1
    mut r = 0
    if wl > 0 {
        if wl <= 3 {
            mut bad = 0
            mut i = 0
            while i < wl {
                mut c = __byte_load(g_src, ws + i)
                if c < '0' { mut bad = 1 }
                if c > '9' { mut bad = 1 }
                mut r = r * 10 + (c - 48)
                mut i = i + 1
            }
        }
    }
    if bad == 1 { mut r = -1 }
}

// What instruction op does to the depth of the operand stack: the
// values it takes times 4, plus 2 when it leaves one, plus 1 when the
// line after it is not reached from it (br, ret).  n is its count (see
// kreg_count).  -1 for an instruction that a register function does not
// hold: yield, coro_ret, halt and the vector instructions.
fn kreg_effect(op: i64, n: i64) (r: i64)
{
    mut r = -1
    // one value more
    if op == INS_PUSH_I64 { mut r = 2 }
    if op == INS_PUSH_STR { mut r = 2 }
    if op == INS_PUSH_NULL { mut r = 2 }
    if op == INS_PUSH_LOCAL { mut r = 2 }
    if op == INS_PUSH_GLOBAL { mut r = 2 }
    if op == INS_PUSH_FN { mut r = 2 }
    if op == INS_PUSH_FN_NAME { mut r = 2 }
    if op == INS_PUSH_RET2 { mut r = 2 }
    if op == INS_PUSH_RETN { mut r = 2 }
    // one value less
    if op == INS_POP_LOCAL { mut r = 4 }
    if op == INS_POP_GLOBAL { mut r = 4 }
    if op == INS_POP { mut r = 4 }
    if op == INS_BR_IF { mut r = 4 }
    if op == INS_BR_IFZ { mut r = 4 }
    // one value for one, one for two
    if op == INS_I64_NEG { mut r = 6 }
    if op == INS_I64_EQZ { mut r = 6 }
    if k_is_binary(op) == 1 { mut r = 10 }
    if op >= INS_I64_EQ {
        if op <= INS_I64_LE_U { mut r = 10 }
    }
    if mem_type(op) >= 0 {
        mut r = 8
        if (op & 1) == 1 { mut r = 6 }
    }
    // the lines that end a path
    if op == INS_BR { mut r = 1 }
    if op == INS_RET { mut r = 5 }
    if op == INS_RET2 { mut r = 9 }
    if n >= 0 {
        if op == INS_RETN { mut r = n * 4 + 1 }
        if op == INS_CALL { mut r = n * 4 + 2 }
        if op == INS_CALL_BUILTIN { mut r = n * 4 + 2 }
        if op == INS_CALL_PTR {
            if n >= 1 { mut r = n * 4 + 2 }
        }
        if op == INS_SYSCALL { mut r = (n + 1) * 4 + 2 }
    }
}

// kreg_check found something this code writer does not take: why is
// what (kreg_report has the words), the line being read is where.  The
// first thing found is kept.
fn kreg_no(why: i64) (r: i64)
{
    if g_kr_ok == 1 {
        mut g_kr_ok = 0
        mut g_kr_why = why
        mut g_kr_line = g_line
    }
    mut r = 0
}

// --functions: the function whose name is the nl bytes at np is written
// with its values on the machine stack, and why.
fn kreg_report(np: i64, nl: i64) (r: i64)
{
    mut r = put(2, g_in_path)
    mut r = put(2, ":")
    mut r = put_num(2, g_kr_line)
    mut r = put(2, ": ")
    mut r = sys_write(2, g_src + np, nl)
    mut r = put(2, " has its values on the machine stack: ")
    if g_kr_why == 1 { mut r = put(2, "it has no .endfunc") }
    if g_kr_why == 2 { mut r = put(2, "it holds another function") }
    if g_kr_why == 3 { mut r = put(2, "it holds a directive") }
    if g_kr_why == 4 { mut r = put(2, "a label is reached with two depths of the operand stack") }
    if g_kr_why == 5 { mut r = put(2, "too many locals or labels, or an operand stack too deep") }
    if g_kr_why == 6 { mut r = put(2, "it has a vector") }
    if g_kr_why == 7 { mut r = put(2, "yield, coro_ret, halt or an unknown instruction") }
    if g_kr_why == 8 { mut r = put(2, "a value is taken from an empty operand stack") }
    if g_kr_why == 9 { mut r = put(2, "--registers=0") }
    mut r = put_nl(2)
    mut r = 0
}

// Note for kreg_check that the label named by the last word is reached
// with depth d.  Returns 0 when it is reached with another depth
// elsewhere.
fn kreg_note(d: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    mut i = kern_label_find()
    if i < 0 {
        if g_kl_n >= 4096 {
            mut r = kreg_no(5)
            mut r = 1
        } else {
            __mem_store(g_kl_ptr + g_kl_n * 8, g_ws)
            __mem_store(g_kl_len + g_kl_n * 8, g_wl)
            __mem_store(g_kl_dep + g_kl_n * 8, d)
            mut g_kl_n = g_kl_n + 1
        }
    } else if __mem_load(g_kl_dep + i * 8) != d { mut r = 0 }
}

// 1 when the function that starts at the next line can be a register
// function.  Its lines are read ahead to .endfunc, as the code writer
// will read them: the depth of the operand stack line by line (after br
// or ret a label has the depth of the branches to it, 0 when none is
// known yet, as in kern_label), every label with one depth, no value
// taken from an empty stack, no directive, no vector, and no
// instruction that kreg_effect does not know.  It counts the locals
// (g_kr_n), the parameters (g_kr_np) and the homes (g_kr_hn): the most
// entries that lie below the operands of a line that may change the
// registers of the operand stack (a call, a line for the old code
// writer, a line that works on entries of the machine stack), as
// kreg_save will see them.  The reader is left where it was.
fn kreg_check() (r: i64)
{
    let pos: i64 = 0
    let line: i64 = 0
    let lp: i64 = 0
    let le: i64 = 0
    let ws: i64 = 0
    let wl: i64 = 0
    let more: i64 = 0
    let d: i64 = 0
    let flow: i64 = 0
    let op: i64 = 0
    let e: i64 = 0
    let i: i64 = 0
    let kind: i64 = 0
    let sv: i64 = 0
    let lo: i64 = 0
    mut pos = g_pos
    mut line = g_line
    mut lp = g_lp
    mut le = g_le
    mut ws = g_ws
    mut wl = g_wl
    mut g_kr_ok = 1
    mut g_kr_n = 0
    mut g_kr_np = 0
    mut g_kr_hn = 0
    mut g_kl_n = 0
    mut d = 0
    mut flow = 1
    mut more = 1
    while more == 1 {
        if next_line() == 0 {
            mut r = kreg_no(1)
            mut more = 0
        } else if scan_word() > 0 {
            mut kind = 0
            if __byte_load(g_src, g_ws) == '.' {
                mut kind = 1
                // the place in the source changes nothing here
                if word_is(".line") == 1 { mut kind = -1 }
                if word_is(".file") == 1 { mut kind = -1 }
            }
            if kind == 0 {
                if g_lp < g_le {
                    if __byte_load(g_src, g_lp) == ':' { mut kind = 2 }
                }
            }
            if kind == 0 {
                if word_is("param") == 1 { mut kind = 3 }
                if word_is("local") == 1 { mut kind = 4 }
                if word_is("ret") == 1 {
                    if at_end() == 0 { mut kind = 4 }
                }
            }
            if kind == 1 {
                // .endfunc ends the function; a function inside it,
                // .loop and every other directive are not for this
                // code writer
                if word_is(".endfunc") == 0 {
                    mut i = 3
                    if word_is(".func") == 1 { mut i = 2 }
                    if word_is(".coro") == 1 { mut i = 2 }
                    if word_is(".kernel") == 1 { mut i = 2 }
                    mut r = kreg_no(i)
                }
                mut more = 0
            }
            if kind == 2 {
                if flow == 1 {
                    if kreg_note(d) == 0 { mut r = kreg_no(4) }
                } else {
                    mut i = kern_label_find()
                    mut d = 0
                    if i >= 0 {
                        mut d = __mem_load(g_kl_dep + i * 8)
                    } else if kreg_note(0) == 0 { mut r = kreg_no(4) }
                }
                mut flow = 1
            }
            if kind >= 3 {
                mut g_kr_n = g_kr_n + 1
                if kind == 3 { mut g_kr_np = g_kr_np + 1 }
                if g_kr_n > 4000 { mut r = kreg_no(5) }
                if scan_word() > 0 {
                    if skip_char(':') == 1 {
                        if scan_word() > 0 {
                            if vec_type_word() > 0 { mut r = kreg_no(6) }
                        }
                    }
                }
            }
            if kind == 0 {
                mut op = mnemonic_op()
                if op < 0 {
                    mut r = kreg_no(7)
                } else {
                    // i: 1 for a branch, whose operand is a label
                    mut i = 0
                    if op >= INS_BR {
                        if op <= INS_BR_IFZ { mut i = 1 }
                    }
                    if i == 1 {
                        mut e = kreg_effect(op, 0)
                        if scan_word() == 0 { mut r = kreg_no(7) }
                    } else {
                        mut e = kreg_effect(op, kreg_count())
                    }
                    if e < 0 { mut r = kreg_no(7) }
                    if g_kr_ok == 1 {
                        if d < (e >> 2) {
                            mut r = kreg_no(8)
                        } else {
                            // sv: the line may come to kreg_save
                            // (every builtin is taken for one that
                            // does: its number is not read here)
                            mut sv = 1
                            if op != INS_CALL_BUILTIN { mut sv = 1 - kreg_known(op) }
                            if d > kreg_tn() { mut sv = 1 }
                            mut d = d - (e >> 2)
                            if d + ((e >> 1) & 1) > kreg_tn() { mut sv = 1 }
                            if sv == 1 {
                                mut lo = d
                                if lo > kreg_tn() { mut lo = kreg_tn() }
                                if lo > g_kr_hn { mut g_kr_hn = lo }
                            }
                            if i == 1 {
                                if kreg_note(d) == 0 { mut r = kreg_no(4) }
                            }
                            mut d = d + ((e >> 1) & 1)
                            if d > 250 { mut r = kreg_no(5) }
                            mut flow = 1 - (e & 1)
                        }
                    }
                }
            }
        }
        if g_kr_ok == 0 { mut more = 0 }
    }
    mut g_kl_n = 0
    mut g_pos = pos
    mut g_line = line
    mut g_lp = lp
    mut g_le = le
    mut g_ws = ws
    mut g_wl = wl
    mut r = g_kr_ok
}

// The start of a register function (kreg_check said yes): the code
// writer of the kernels with empty stacks, the ranks of the locals, and
// the frame.
fn kreg_begin() (r: i64)
{
    mut g_kern = 1
    mut g_kreg = 1
    mut g_kd = 0
    mut g_kvd = 0
    mut g_kns = 0
    mut g_knv = 0
    mut g_kl_n = 0
    mut g_kprev = 0
    mut g_kr_cr = 0
    mut g_kr_sv = 0
    mut r = ks_forget()
    mut r = kern_weigh()
    // the registers that the locals use and the locals of the frame, as
    // their places say (see "Places of the locals")
    mut g_kr_n = g_kw_n
    mut g_kr_nreg = g_kw_nreg
    mut g_kr_nfl = g_kw_nfl
    if g_isa == ISA_AARCH64 {
        mut r = a64_r_begin()
    } else {
        mut r = x64_r_begin()
    }
    mut r = 0
}

// aarch64: the start of a register function.  The frame record and x19
// as in a64_func_begin, the registers of the locals saved at the bottom
// of the frame, the locals of the frame 0, and the locals in registers 0
// but the parameters, which "param" fills.
fn a64_r_begin() (r: i64)
{
    let frame: i64 = 0
    let i: i64 = 0
    let k: i64 = 0
    mut frame = kreg_frame()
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
    if frame >= 4096 {
        mut r = a64(0xD14003FF | ((frame >> 12) << 10))
    }
    // stp x21, x22, [sp] ; stp x23, x24, [sp, #16] ; ...
    mut i = 0
    while i < (g_kr_nreg + 1) / 2 {
        mut r = a64(0xA9000000 | ((2 * i) << 15) | ((22 + 2 * i) << 10) | (31 << 5) | (21 + 2 * i))
        mut i = i + 1
    }
    if g_kr_nfl > 0 {
        if g_kr_nfl <= 16 {
            // stp xzr, xzr, [x29, #-16] ; stp xzr, xzr, [x29, #-32] ; ...
            // (with an odd number the first home too)
            mut i = 0
            while i < (g_kr_nfl + 1) / 2 {
                mut r = a64(0xA9000000 | (((0 - 2 * (i + 1)) & 127) << 15) | (31 << 10) | (29 << 5) | 31)
                mut i = i + 1
            }
        } else {
            // sub x9, x29, #bytes ; loop: cmp x9, x29 ; b.hs done ;
            // stp xzr, xzr, [x9], #16 ; b loop
            mut k = ((g_kr_nfl + 1) / 2) * 16
            mut r = a64(0xD1000000 | ((k & 4095) << 10) | (29 << 5) | 9)
            if k >= 4096 {
                mut r = a64(0xD1400000 | ((k >> 12) << 10) | (9 << 5) | 9)
            }
            mut r = a64(0xEB1D013F)
            mut r = a64(0x54000062)
            mut r = a64(0xA8817D3F)
            mut r = a64(0x17FFFFFD)
        }
    }
    // mov x<local>, xzr for the registers of the locals that are read
    // before they are set
    mut i = 0
    while i < g_kr_nreg {
        if ((g_kw_zero >> i) & 1) == 1 {
            mut r = a64(0xAA1F03E0 | (21 + i))
        }
        mut i = i + 1
    }
    mut r = 0
}

// aarch64: the return of a register function, its results in x0 (to
// x7): the saved registers back, then the end of a function.
fn a64_r_return() (r: i64)
{
    let frame: i64 = 0
    let i: i64 = 0
    let base: i64 = 0
    let off: i64 = 0
    mut frame = kreg_frame()
    if g_kr_nreg > 0 {
        mut base = 29
        mut off = 0 - frame
        if frame > 512 {
            // sub x16, x29, #frame
            mut r = a64(0xD1000000 | ((frame & 4095) << 10) | (29 << 5) | 16)
            if frame >= 4096 {
                mut r = a64(0xD1400000 | ((frame >> 12) << 10) | (16 << 5) | 16)
            }
            mut base = 16
            mut off = 0
        }
        // ldp x21, x22, [base, #off] ; ldp x23, x24, [base, #off + 16] ; ...
        mut i = 0
        while i < (g_kr_nreg + 1) / 2 {
            mut r = a64(0xA9400000 | ((((off + 16 * i) >> 3) & 127) << 15) | ((22 + 2 * i) << 10) | (base << 5) | (21 + 2 * i))
            mut i = i + 1
        }
    }
    mut r = a64_epilogue()
}

// aarch64: "param" in a register function: argument number index from
// the caller's stack into its local.
fn a64_r_param(index: i64) (r: i64)
{
    let off: i64 = 0
    let reg: i64 = 0
    mut off = 32
    if index < g_kr_np { mut off = 32 + 16 * (g_kr_np - 1 - index) }
    mut reg = kslot_reg(index)
    if reg >= 0 {
        // ldr x<reg>, [x29, #off]
        mut r = a64(0xF94003A0 | ((off / 8) << 10) | reg)
    } else {
        // ldr x17, [x29, #off] ; str x17, the local
        mut r = a64(0xF94003A0 | ((off / 8) << 10) | 17)
        mut r = a64_r_mem(0, 17, kreg_loff(index))
    }
    mut r = 0
}

// x86-64: how far below rbp the saved register number i lies.
fn x64_r_soff(i: i64) (r: i64)
{
    mut r = 8 + 8 * g_kr_nfl + 8 * g_kr_hn + 8 * (i + 1)
}

// x86-64: the start of a register function (see a64_r_begin).
fn x64_r_begin() (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    // push rbp ; mov rbp, rsp ; push rbx
    mut r = xb(5, 0x554889E553)
    // lea rbx, [rip + data]
    mut r = xb(3, 0x488D1D)
    mut r = reloc(2, 0)
    mut r = code32(0)
    // sub rsp, frame
    mut r = xb(3, 0x4881EC)
    mut r = code32(kreg_frame())
    // mov [rbp - ...], r13 ; ...
    mut i = 0
    while i < g_kr_nreg {
        mut r = x64_k_rm(0, 1, 1, 0x89, 13 + i, 5, 0 - x64_r_soff(i))
        mut i = i + 1
    }
    if g_kr_nfl > 0 {
        if g_kr_nfl <= 4 {
            // mov qword [rbp - 16 - 8 * j], 0
            mut i = 0
            while i < g_kr_nfl {
                mut r = x64_k_rm(0, 1, 1, 0xC7, 0, 5, 0 - (16 + 8 * i))
                mut r = code32(0)
                mut i = i + 1
            }
        } else {
            // lea rdi, [rbp - 8 - 8 * n] ; xor eax, eax ; mov ecx, n ;
            // rep stosq
            mut r = x64_k_rm(0, 1, 1, 0x8D, 7, 5, 0 - (8 + 8 * g_kr_nfl))
            mut r = xb(2, 0x31C0)
            mut r = code8(0xB9)
            mut r = code32(g_kr_nfl)
            mut r = xb(3, 0xF348AB)
        }
    }
    // xor r<local>d, r<local>d for the registers of the locals that are
    // read before they are set
    mut i = 0
    while i < g_kr_nreg {
        if ((g_kw_zero >> i) & 1) == 1 {
            mut r = x64_k_rr(0, 0, 1, 0x31, 13 + i, 13 + i)
        }
        mut i = i + 1
    }
    mut r = 0
}

// x86-64: the return of a register function (see a64_r_return).
fn x64_r_return() (r: i64)
{
    let i: i64 = 0
    // mov r13, [rbp - ...] ; ...
    mut i = 0
    while i < g_kr_nreg {
        mut r = x64_k_rm(0, 1, 1, 0x8B, 13 + i, 5, 0 - x64_r_soff(i))
        mut i = i + 1
    }
    mut r = x64_epilogue()
}

// x86-64: "param" in a register function (see a64_r_param).
fn x64_r_param(index: i64) (r: i64)
{
    let off: i64 = 0
    let reg: i64 = 0
    mut off = 16
    if index < g_kr_np { mut off = 16 + 8 * (g_kr_np - 1 - index) }
    mut reg = kslot_reg(index)
    if reg >= 0 {
        // mov reg, [rbp + off]
        mut r = x64_k_rm(0, 1, 1, 0x8B, reg, 5, off)
    } else {
        // mov r11, [rbp + off] ; mov [rbp - local], r11
        mut r = x64_k_rm(0, 1, 1, 0x8B, 11, 5, off)
        mut r = x64_k_rm(0, 1, 1, 0x89, 11, 5, 0 - kreg_loff(index))
    }
    mut r = 0
}

// Before a line that changes every register of the operand stack (a
// call, a line of the old code writer): the entries below depth lo that
// are in their own registers go to their homes.  An entry that is a
// local or a constant needs no home: the registers of the locals are
// kept by every function.
fn kreg_save(lo: i64) (r: i64)
{
    let d: i64 = 0
    let lim: i64 = 0
    let own: i64 = 0
    mut lim = lo
    if lim > kreg_tn() { mut lim = kreg_tn() }
    mut d = 0
    while d < lim {
        mut own = 1
        if __mem_load(g_ks_al + d * 8) >= 0 { mut own = 0 }
        if __mem_load(g_ks_ck + d * 8) == 1 { mut own = 0 }
        if own == 1 {
            if d >= g_kr_hn {
                mut r = fail("internal: a register function with too few homes")
            }
            mut r = kreg_mem(0, kern_treg(d), kreg_hoff(d))
            mut g_kr_sv = g_kr_sv | (1 << d)
        }
        mut d = d + 1
    }
    mut r = 0
}

// The entries that kreg_save put into their homes, back in their
// registers.
fn kreg_restore() (r: i64)
{
    let d: i64 = 0
    mut d = 0
    while d < kreg_tn() {
        if ((g_kr_sv >> d) & 1) == 1 {
            mut r = kreg_mem(1, kern_treg(d), kreg_hoff(d))
        }
        mut d = d + 1
    }
    mut g_kr_sv = 0
    mut r = 0
}

// The entries from depth lo to the top onto the machine stack, where
// the old code writer and a called function expect them: the top lowest.
// The entries of registers are pushed; when deeper entries lie on the
// machine stack already, those move down first and the entries of
// registers go into the gap.
fn kreg_to_stack(lo: i64) (r: i64)
{
    let hi: i64 = 0
    let k: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    let reg: i64 = 0
    mut hi = g_kd
    if hi > kreg_tn() { mut hi = kreg_tn() }
    mut k = hi - lo
    mut m = g_kd - kreg_tn()
    if m < 0 { mut m = 0 }
    if k > 0 {
        if m == 0 {
            mut i = lo
            while i < hi {
                mut r = kreg_mpush(ks_reg(i))
                mut i = i + 1
            }
        } else if g_isa == ISA_AARCH64 {
            // sub sp, sp, #16k ; then for each of the m entries
            // ldr x16, [sp, #16(k + j)] ; str x16, [sp, #16j]
            mut r = a64(0xD10003FF | ((16 * k) << 10))
            mut i = 0
            while i < m {
                mut r = a64(0xF94003E0 | ((2 * (k + i)) << 10) | 16)
                mut r = a64(0xF90003E0 | ((2 * i) << 10) | 16)
                mut i = i + 1
            }
            // str x<reg>, [sp, #16(m + k - 1 - i)]
            mut i = 0
            while i < k {
                mut reg = ks_reg(lo + i)
                mut r = a64(0xF90003E0 | ((2 * (m + k - 1 - i)) << 10) | reg)
                mut i = i + 1
            }
        } else {
            // lea rsp, [rsp - 8k] ; then for each of the m entries
            // mov r11, [rsp + 8(k + j)] ; mov [rsp + 8j], r11
            mut r = x64_k_rm(0, 1, 1, 0x8D, 4, 4, 0 - 8 * k)
            mut i = 0
            while i < m {
                mut r = x64_k_rm(0, 1, 1, 0x8B, 11, 4, 8 * (k + i))
                mut r = x64_k_rm(0, 1, 1, 0x89, 11, 4, 8 * i)
                mut i = i + 1
            }
            // mov [rsp + 8(m + k - 1 - i)], reg
            mut i = 0
            while i < k {
                mut reg = ks_reg(lo + i)
                mut r = x64_k_rm(0, 1, 1, 0x89, reg, 4, 8 * (m + k - 1 - i))
                mut i = i + 1
            }
        }
    }
    mut r = 0
}

// The results of the call just made (g_kr_cr of them, the first at
// depth g_kr_cd) from the result registers into their places, and the
// entries that waited in their homes back.  Result word k is in x(k-1)
// on aarch64; rax, rdx, rcx, rsi, rdi, r8, r9, r10 on x86-64
// (x64_retn_reg).  The words that belong on the machine stack are pushed
// first, the lowest depth first; the others move into their registers
// from the last word down, so that no move takes the source of a later
// one.  On x86-64 that order holds for two words; three and more go over
// the machine stack.
fn kreg_settle() (r: i64)
{
    let n: i64 = 0
    let base: i64 = 0
    let k: i64 = 0
    let d: i64 = 0
    let last: i64 = 0
    if g_kr_cr > 0 {
        mut n = g_kr_cr
        mut base = g_kr_cd
        mut g_kr_cr = 0
        // last: the last word that belongs in a register
        mut last = kreg_tn() - base
        if last > n { mut last = n }
        if last < 0 { mut last = 0 }
        mut k = last + 1
        while k <= n {
            if g_isa == ISA_AARCH64 {
                mut r = kreg_mpush(k - 1)
            } else {
                mut r = kreg_mpush(x64_retn_reg(k))
            }
            mut k = k + 1
        }
        if g_isa == ISA_X86_64 {
            if last >= 3 {
                mut k = 1
                while k <= last {
                    mut r = kreg_mpush(x64_retn_reg(k))
                    mut k = k + 1
                }
            }
        }
        mut k = last
        while k >= 1 {
            mut d = base + k - 1
            if g_isa == ISA_AARCH64 {
                mut r = a64_mov(d, k - 1)
            } else if last >= 3 {
                mut r = kreg_mpop(x64_k_treg(d))
            } else {
                mut r = x64_k_mov(x64_k_treg(d), x64_retn_reg(k))
            }
            mut r = ks_set(d)
            mut k = k - 1
        }
        mut r = kreg_restore()
    }
    mut r = 0
}

// A call in a register function: "call" (ptr 0) or "call_ptr" (ptr 1),
// g_b values on the stack (with call_ptr the function value below the
// arguments).  The entries below them are kept, the values go to the
// machine stack, and the result stays in x0 (rax) for kreg_settle.
fn kreg_call(ptr: i64) (r: i64)
{
    let lo: i64 = 0
    let cc: i64 = 0
    // cc: a function of C (g_cext is what the last "call" named)
    mut cc = 0
    if ptr == 0 {
        if g_cext >= 0 { mut cc = 1 }
    }
    if ptr == 1 {
        if g_b == 0 {
            mut r = fail("call_ptr counts the function value, so its count is at least 1")
            mut g_b = 1
        }
    }
    mut lo = g_kd - g_b
    mut r = kreg_save(lo)
    mut r = kreg_to_stack(lo)
    mut g_kd = lo
    if g_isa == ISA_AARCH64 {
        if ptr == 1 {
            // ldr x9, [sp, #(16 * (count - 1))] ; blr x9
            mut r = a64(0xF94003E9 | (((g_b - 1) * 2) << 10))
            mut r = a64(0xD63F0120)
        } else if cc == 1 {
            // a function of C: its call takes the arguments away and
            // pushes the result, as the old code writer wants it.
            // ldr x0, [sp], #16
            mut r = a64_ccall(g_cext)
            mut r = a64_pop(0)
        } else if g_ext >= 0 {
            mut r = reloc(1, g_ext)
            mut r = a64(0x94000000)
        } else {
            mut r = a64_branch(0x94000000, g_a)
        }
        if cc == 0 {
            if g_b > 0 {
                // add sp, sp, #(16 * count)
                mut r = a64(0x910003FF | ((g_b * 16) << 10))
            }
        }
    } else {
        if ptr == 1 {
            // mov rax, [rsp + 8 * (count - 1)] ; call rax
            mut r = xb(4, 0x488B8424)
            mut r = code32((g_b - 1) * 8)
            mut r = xb(2, 0xFFD0)
        } else {
            // call rel32
            mut r = code8(0xE8)
            if g_ext >= 0 {
                mut r = reloc(1, g_ext)
                mut r = code32(0)
            } else {
                mut r = x64_rel32(g_a)
            }
        }
        if g_b > 0 {
            // add rsp, 8 * count
            mut r = xb(3, 0x4881C4)
            mut r = code32(g_b * 8)
        }
    }
    mut g_kr_cr = 1
    mut g_kr_cd = lo
    mut g_kd = lo + 1
    mut r = 0
}

// ret, ret2 or retn of n values when they are not all in registers,
// and every retn: the values go to the machine stack and from there into
// the result registers, as the old code writer does it.
fn kreg_ret(n: i64) (r: i64)
{
    let lo: i64 = 0
    let k: i64 = 0
    mut lo = g_kd - n
    mut r = kreg_to_stack(lo)
    mut g_kd = lo
    mut k = n
    while k >= 1 {
        if g_isa == ISA_AARCH64 {
            mut r = kreg_mpop(k - 1)
        } else {
            mut r = kreg_mpop(x64_retn_reg(k))
        }
        mut k = k - 1
    }
    if g_isa == ISA_AARCH64 {
        mut r = a64_r_return()
    } else {
        mut r = x64_r_return()
    }
    mut r = 0
}

// push_local when the new entry belongs on the machine stack.
fn kreg_deep_push(slot: i64) (r: i64)
{
    let reg: i64 = 0
    mut reg = kslot_reg(slot)
    if reg < 0 {
        mut reg = kreg_tmp()
        mut r = kreg_mem(1, reg, kreg_loff(slot))
    }
    mut r = kreg_mpush(reg)
    mut g_kd = g_kd + 1
    mut r = 0
}

// pop_local when the top entry lies on the machine stack.
fn kreg_deep_pop(slot: i64) (r: i64)
{
    let reg: i64 = 0
    mut reg = kslot_reg(slot)
    if reg >= 0 {
        mut r = ks_unalias(reg)
        mut r = kreg_mpop(reg)
    } else {
        mut r = kreg_mpop(kreg_tmp())
        mut r = kreg_mem(0, kreg_tmp(), kreg_loff(slot))
    }
    mut g_kd = g_kd - 1
    mut r = 0
}

// push_i64, push_null, push_str or push_global when the new entry
// belongs on the machine stack: the value goes through x17 (r11).
fn kreg_deep_value(op: i64) (r: i64)
{
    let t: i64 = 0
    mut t = kreg_tmp()
    if g_isa == ISA_AARCH64 {
        if op == INS_PUSH_I64 { mut r = a64_imm(t, g_a) }
        if op == INS_PUSH_NULL { mut r = a64_imm(t, 0) }
        if op == INS_PUSH_STR {
            // mov x8, #off ; add x17, x19, x8
            mut r = a64_imm(8, g_glob_n * 8 + g_a)
            mut r = a64(0x8B080260 | t)
        }
        if op == INS_PUSH_GLOBAL {
            if g_a < 4096 {
                // ldr x17, [x19, #8 * slot]
                mut r = a64(0xF9400260 | (g_a << 10) | t)
            } else {
                // mov x8, #(8 * slot) ; ldr x17, [x19, x8]
                mut r = a64_imm(8, g_a * 8)
                mut r = a64(0xF8686A60 | t)
            }
        }
    } else {
        if op == INS_PUSH_I64 { mut r = x64_k_imm(t, g_a) }
        if op == INS_PUSH_NULL { mut r = x64_k_imm(t, 0) }
        // lea r11, [rbx + off] ; mov r11, [rbx + 8 * slot]
        if op == INS_PUSH_STR { mut r = x64_k_rm(0, 1, 1, 0x8D, t, 3, g_glob_n * 8 + g_a) }
        if op == INS_PUSH_GLOBAL { mut r = x64_k_rm(0, 1, 1, 0x8B, t, 3, g_a * 8) }
    }
    mut r = kreg_mpush(t)
    mut g_kd = g_kd + 1
    mut r = 0
}

// pop when the top entry lies on the machine stack.
fn kreg_deep_drop() (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // add sp, sp, #16
        mut r = a64(0x910043FF)
    } else {
        // lea rsp, [rsp + 8]
        mut r = x64_k_rm(0, 1, 1, 0x8D, 4, 4, 8)
    }
    mut g_kd = g_kd - 1
    mut r = 0
}

// br_if (81) or br_ifz (82) when the condition lies on the machine
// stack: it goes into x16 (r11), since a branch leaves every register of
// the operand stack as the label expects it.
fn kreg_deep_brcond(op: i64) (r: i64)
{
    mut g_kd = g_kd - 1
    mut r = ks_sync(g_kd)
    mut r = kern_label_note(g_kd)
    if g_isa == ISA_AARCH64 {
        // ldr x16, [sp], #16 ; cbnz (cbz) x16, target
        mut r = a64_pop(16)
        if op == INS_BR_IF {
            mut r = a64_k_cbr(0xB5000000, g_a, 16)
        } else {
            mut r = a64_k_cbr(0xB4000000, g_a, 16)
        }
    } else {
        // pop r11 ; test r11, r11 ; jnz (jz) target
        mut r = kreg_mpop(11)
        mut r = x64_k_rr(0, 1, 1, 0x85, 11, 11)
        if op == INS_BR_IF {
            mut r = x64_k_jcc(1, g_a)
        } else {
            mut r = x64_k_jcc(0, g_a)
        }
    }
    mut r = 0
}

// A line written by the old code writer: it takes nin values from the
// machine stack and leaves nout (0 or 1) there.  It may change every
// register of the operand stack, so the entries below its operands wait
// in their homes.
fn kreg_generic(op: i64, nin: i64, nout: i64) (r: i64)
{
    let lo: i64 = 0
    let d: i64 = 0
    mut lo = g_kd - nin
    mut r = kreg_save(lo)
    mut r = kreg_to_stack(lo)
    mut g_kd = lo
    if g_isa == ISA_AARCH64 {
        mut r = a64_ins(op)
    } else {
        mut r = x64_ins(op)
    }
    if nout == 1 {
        if lo < kreg_tn() {
            mut d = k_push()
            mut r = kreg_mpop(kern_treg(d))
        } else {
            mut g_kd = g_kd + 1
        }
    }
    mut r = kreg_restore()
    mut r = 0
}

// 1 for the builtins the code writer of the kernels has code for: the
// float arithmetic and bounds_fail (see a64_k_builtin).
fn kreg_kbuiltin(bid: i64) (r: i64)
{
    mut r = 0
    if bid >= BI_FADD {
        if bid <= BI_I2F { mut r = 1 }
    }
    if bid == BI_FSQRT { mut r = 1 }
    if bid == BI_F32_ROUND { mut r = 1 }
    if bid == BI_BOUNDS_FAIL { mut r = 1 }
    if bid >= BI_FLT {
        if bid <= BI_FEQ { mut r = 1 }
    }
    if bid >= BI_POPCOUNT {
        if bid <= BI_CTZ { mut r = 1 }
    }
    if bid == BI_PREFETCH { mut r = 1 }
}

// 1 for the instructions the code writer of the kernels has code for
// (a64_k_ins, x64_k_ins).
fn kreg_known(op: i64) (r: i64)
{
    mut r = 0
    if op == INS_PUSH_I64 { mut r = 1 }
    if op == INS_PUSH_STR { mut r = 1 }
    if op == INS_PUSH_NULL { mut r = 1 }
    if op >= INS_PUSH_LOCAL {
        if op <= INS_POP { mut r = 1 }
    }
    if op == INS_I64_NEG { mut r = 1 }
    if op == INS_I64_EQZ { mut r = 1 }
    if op >= INS_BR {
        if op <= INS_BR_IFZ { mut r = 1 }
    }
    if op == INS_RET { mut r = 1 }
    if op == INS_RET2 { mut r = 1 }
    if op >= INS_I64_EQ {
        if op <= INS_I64_LE_U { mut r = 1 }
    }
    if k_is_binary(op) == 1 { mut r = 1 }
    if mem_type(op) >= 0 { mut r = 1 }
    if op == INS_CALL_BUILTIN { mut r = kreg_kbuiltin(g_a) }
}

// Write one instruction of a register function.  The code writer of the
// kernels takes it when it knows the instruction and every value it
// touches has a register; else one of the functions above.
fn kreg_ins(op: i64) (r: i64)
{
    let e: i64 = 0
    let n: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let fast: i64 = 0
    let done: i64 = 0
    if op == INS_PUSH_RET2 || op == INS_PUSH_RETN {
        // one more word of the results of the call just made
        if g_kr_cr > 0 {
            mut g_kr_cr = g_kr_cr + 1
            mut g_kd = g_kd + 1
        }
        mut g_kprev = 0
    } else {
        mut r = kreg_settle()
        mut n = g_b
        if op == INS_RETN { mut n = g_a }
        mut e = kreg_effect(op, n)
        if e < 0 {
            mut r = fail("internal: an instruction the code writer of register functions does not know")
            mut e = 0
        }
        mut nin = e >> 2
        mut nout = (e >> 1) & 1
        if g_kd < nin {
            mut r = fail("internal: the operand stack of a register function is empty")
            mut nin = g_kd
        }
        mut fast = 0
        if kreg_known(op) == 1 {
            if g_kd <= kreg_tn() {
                if g_kd - nin + nout <= kreg_tn() { mut fast = 1 }
            }
            // br moves no value
            if op == INS_BR { mut fast = 1 }
        }
        if fast == 1 {
            if g_isa == ISA_AARCH64 {
                mut r = a64_k_ins(op)
            } else {
                mut r = x64_k_ins(op)
            }
        } else {
            // nothing is pending for the code below: every entry that
            // has a register is in it, or a local or a constant
            mut r = ks_flags()
            mut done = 0
            if op == INS_CALL {
                mut r = call_check()
                mut r = kreg_call(0)
                mut done = 1
            }
            if op == INS_CALL_PTR {
                mut r = kreg_call(1)
                mut done = 1
            }
            if op == INS_RET {
                mut r = kreg_ret(1)
                mut done = 1
            }
            if op == INS_RET2 {
                mut r = kreg_ret(2)
                mut done = 1
            }
            if op == INS_RETN {
                mut r = kreg_ret(g_a)
                mut done = 1
            }
            if op == INS_PUSH_LOCAL {
                mut r = kreg_deep_push(g_a)
                mut done = 1
            }
            if op == INS_POP_LOCAL {
                mut r = kreg_deep_pop(g_a)
                mut done = 1
            }
            if op == INS_BR_IF || op == INS_BR_IFZ {
                mut r = kreg_deep_brcond(op)
                mut done = 1
            }
            if op == INS_POP {
                mut r = kreg_deep_drop()
                mut done = 1
            }
            if op == INS_PUSH_I64 || op == INS_PUSH_STR || op == INS_PUSH_NULL || op == INS_PUSH_GLOBAL {
                mut r = kreg_deep_value(op)
                mut done = 1
            }
            if done == 0 {
                mut r = kreg_generic(op, nin, nout)
            }
            mut g_kprev = e & 1
        }
    }
    mut r = 0
}
