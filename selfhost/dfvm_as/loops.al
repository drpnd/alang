// DFVM assembler (selfhost/dfvm_as.al): the loops of kernel functions.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Loops of a kernel ===
//
// A line ".loop LABEL" with its .bound lines (dfvm/ASSEMBLY.md, "Loops
// of a kernel") says that the loop at the label behind it goes on for as
// long as every bound holds.  When the body is straight code on vectors,
// the number of turns is known before the first one, and this part
// writes a counted loop in front of the loop:
//
//     the number of turns; too few: to LABEL
//     the pointers, the checks of the stores, the locals behind the loop
//     the prologue
//     kernel: K turns, count down, back to kernel
//     the epilogue
//   LABEL: the loop as it is written, for the turns left
//
// The counted loop is modulo scheduled (software pipelining): a turn is
// cut into S stages of II cycles, a new turn starts every II cycles, and
// the kernel runs stage 0 of one turn together with stage 1 of the turn
// before it, and so on.  The prologue and the epilogue start and end the
// turns that overlap.  A value that lives longer than II cycles would be
// overwritten by the same value of the next turn; the kernel is written K
// times with other registers for it (modulo variable expansion).
//
//   pl_read     the text of the loop as a graph of vector instructions.
//               Whole numbers are sums of locals times constants (the
//               forms), so that an address is a pointer that moves by the
//               same distance every turn (a stream) plus a constant.
//   pl_check    what the loop needs: the steps, the bounds, which values
//               are the same in every turn (they are computed once).
//   pl_edges    which instruction needs the result of which, of this
//               turn or of the one before.
//   pl_search   the schedule: II from the least that the units of the
//               processor allow (pl_mii), the instructions in reverse
//               order, each as late as its users let it (pl_sched), and
//               registers for all values (pl_alloc).  When nothing fits,
//               or with --pipeline=1, one turn at a time in the order of
//               the text.
//   pl_emit     the code.
//
// Whatever does not fit these rules has no counted loop: the loop as it
// is written is always correct.  Two streams may overlap in memory.  The
// stores of a schedule that changes the order of the text are checked
// when the loop starts: a stream must lie beside the stored one or be the
// same.

// Give up: no counted loop, for the reason why (--loops prints the first
// one).
fn pl_no(why: string) (r: i64)
{
    if g_pl_ok == 1 { mut g_pl_why = why }
    mut g_pl_ok = 0
    mut r = 0
}

// The fields of an instruction (a row of g_pln; pl_nd reads one, pl_nds
// writes it).
const PN_OP = 0         // its opcode: INS_..., or one of PLN_...
const PN_A = 1          // its operands: instructions, -1 for none
const PN_B = 2
const PN_IMM = 3        // the local, the form, the stream or the bits of
                        //   rotl
const PN_OFF = 4        // the offset in the stream
const PN_VER = 5        // the number of stores before it
const PN_SAME = 6       // 1 when it is the same in every turn
const PN_CYCLE = 7      // its cycle
const PN_PLACE = 8      // its place: stage times instructions plus place
                        //   in the kernel
const PN_FROM = 9       // the first and the last moment of its result (a
const PN_TO = 10        //   read at place p is moment 2p, a write 2p + 1)
const PN_REGS = 11      // the registers it takes in turn
const PN_REG = 12       // its register when PN_SAME is 1
const PN_STAGE = 13     // its stage
const PN_PLACED = 14    // 1 when it has a cycle
const PN_CARRY = 15     // the local plus 1 that has its result of the turn
                        //   before at the start of the loop
const PN_PROLOGUE = 16  // 1 when that value gets its register in the
                        //   prologue only
const PN_AFTER = 17     // 1 when the result is needed behind the loop

// The opcodes of the instructions that are not those of the text.  An
// opcode above PLN_LAST is an instruction of DFVM on vectors.
const PLN_LOCAL = 1     // a vector local at the start of a turn
const PLN_F32_SPLAT = 2 // f32x8.splat
const PLN_I32_SPLAT = 3 // i32x8.splat
const PLN_LAST = 3

fn pl_nd(i: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_pln + i * 160 + f * 8)
}

fn pl_nds(i: i64, f: i64, v: i64) (r: i64)
{
    __mem_store(g_pln + i * 160 + f * 8, v)
    mut r = 0
}

// The fields of the local in slot k while the loop is read (a row of
// g_pls; pl_sl and pl_sls).
const PS_NOW = 0        // the form or the instruction plus 1 that it is
                        //   now (0: not changed yet)
const PS_USES = 1       // its uses
const PS_START = 2      // the instruction plus 1 of its value at the start
                        //   of a turn
const PS_STEP = 3       // its step
const PS_READ_FIRST = 4 // 1 when a turn reads it before it changes it

fn pl_sl(k: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_pls + k * 40 + f * 8)
}

fn pl_sls(k: i64, f: i64, v: i64) (r: i64)
{
    __mem_store(g_pls + k * 40 + f * 8, v)
    mut r = 0
}

// The fields of stream t (a row of g_plt; pl_st and pl_sts).
const PT_FORM = 0       // its form
const PT_STEP = 1       // the distance from turn to turn
const PT_AHEAD = 2      // what its pointer is ahead of the turn it stands
                        //   for
const PT_LOW = 3        // the first and the last byte plus 1 of a turn
const PT_HIGH = 4
const PT_STORED = 5     // 1 when it is stored to
const PT_BF16 = 6       // 1 for a load of bf16

fn pl_st(t: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_plt + t * 64 + f * 8)
}

fn pl_sts(t: i64, f: i64, v: i64) (r: i64)
{
    __mem_store(g_plt + t * 64 + f * 8, v)
    mut r = 0
}

// The fields of bound i (a row of g_plb; pl_bd).
const PB_LOCAL = 0      // the local
const PB_CONST = 1      // the constant
const PB_LT = 2         // 1 for lt
const PB_LIMIT = 3      // the local that is the limit
const PB_DONE = 4       // 1 when it is done

fn pl_bd(i: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_plb + i * 40 + f * 8)
}

// --- Forms: a constant plus up to 4 locals times a constant ---
//
// A row of g_plf (pl_f reads a field): the constant, the number of
// locals, then the slot and the factor of each, by slot.
const PF_CONST = 0      // the constant
const PF_COUNT = 1      // the number of locals
const PF_SLOT = 2       // the slot and the factor of the first local;
const PF_FACTOR = 3     //   those of local i are 2 * i fields further

fn pl_f(i: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_plf + i * 96 + f * 8)
}

// A new form that is the constant c.
fn pl_form(c: i64) (r: i64)
{
    if g_plf_n >= 2047 {
        mut r = pl_no("too many sums")
    } else {
        mut g_plf_n = g_plf_n + 1
    }
    mut r = g_plf_n - 1
    __mem_store(g_plf + r * 96, c)
    __mem_store(g_plf + r * 96 + 8, 0)
    mut r = g_plf_n - 1
}

// One more local in the form r: slot times k.
fn pl_form_put(f: i64, slot: i64, k: i64) (r: i64)
{
    let n: i64 = 0
    mut n = pl_f(f, PF_COUNT)
    if k != 0 {
        if n >= 4 {
            mut r = pl_no("an address with too many locals")
        } else {
            __mem_store(g_plf + f * 96 + 16 + n * 16, slot)
            __mem_store(g_plf + f * 96 + 24 + n * 16, k)
            __mem_store(g_plf + f * 96 + 8, n + 1)
        }
    }
    mut r = 0
}

// The form a + k * b.
fn pl_form_add(a: i64, b: i64, k: i64) (r: i64)
{
    let f: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let sa: i64 = 0
    let sb: i64 = 0
    let c: i64 = 0
    mut f = pl_form(pl_f(a, PF_CONST) + k * pl_f(b, PF_CONST))
    mut i = 0
    mut j = 0
    while i < pl_f(a, PF_COUNT) || j < pl_f(b, PF_COUNT) {
        mut sa = 1 << 40
        mut sb = 1 << 40
        if i < pl_f(a, PF_COUNT) { mut sa = pl_f(a, PF_SLOT + 2 * i) }
        if j < pl_f(b, PF_COUNT) { mut sb = pl_f(b, PF_SLOT + 2 * j) }
        mut c = 0
        if sa <= sb {
            mut c = pl_f(a, PF_FACTOR + 2 * i)
            mut i = i + 1
        }
        if sb <= sa {
            mut c = c + k * pl_f(b, PF_FACTOR + 2 * j)
            mut j = j + 1
        }
        if sb < sa { mut sa = sb }
        mut r = pl_form_put(f, sa, c)
    }
    mut r = f
}

// 1 when the forms a and b have the same locals with the same factors.
fn pl_form_same(a: i64, b: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    if pl_f(a, PF_COUNT) != pl_f(b, PF_COUNT) {
        mut r = 0
    } else {
        mut i = 0
        while i < 2 * pl_f(a, PF_COUNT) {
            if pl_f(a, PF_SLOT + i) != pl_f(b, PF_SLOT + i) { mut r = 0 }
            mut i = i + 1
        }
    }
}

// --- Reading the loop ---

// 1 when the last word is the name of the loop's label.
fn pl_is_label() (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if g_wl == g_pl_ll {
        mut r = 1
        mut i = 0
        while i < g_wl {
            if __byte_load(g_src, g_ws + i) != __byte_load(g_src, g_pl_lp + i) { mut r = 0 }
            mut i = i + 1
        }
    }
}

// The next word as a local of the kernel: its slot, or -1.  A use of it
// is counted when count is 1.
fn pl_local(count: i64) (r: i64)
{
    mut r = -1
    if scan_word() > 0 {
        mut r = kern_weigh_find(g_kw_ptr, g_kw_len, g_kw_n)
    }
    if r < 0 {
        mut r = pl_no("a local")
        mut r = -1
    } else if count == 1 { __mem_store(g_pls + r * 40 + 8, pl_sl(r, PS_USES) + 1) }
}

// ".bound V C le LIMIT" or ".bound V C lt LIMIT", its first word read.
fn pl_bound() (r: i64)
{
    let v: i64 = 0
    let c: i64 = 0
    let lt: i64 = 0
    let lim: i64 = 0
    mut v = pl_local(0)
    mut c = scan_int()
    mut lt = -1
    if scan_word() > 0 {
        if word_is("le") == 1 { mut lt = 0 }
        if word_is("lt") == 1 { mut lt = 1 }
    }
    mut lim = pl_local(0)
    if lt < 0 { mut r = pl_no("a bound") }
    if c > 1 << 30 || c < 0 - (1 << 30) { mut r = pl_no("a bound") }
    if g_plb_n >= 32 {
        mut r = pl_no("a bound")
    } else {
        __mem_store(g_plb + g_plb_n * 40, v)
        __mem_store(g_plb + g_plb_n * 40 + 8, c)
        __mem_store(g_plb + g_plb_n * 40 + 16, lt)
        __mem_store(g_plb + g_plb_n * 40 + 24, lim)
        __mem_store(g_plb + g_plb_n * 40 + 32, 0)
        mut g_plb_n = g_plb_n + 1
    }
    mut r = 0
}

// The two stacks while the loop is read: forms and instructions.
fn pl_push(v: i64) (r: i64)
{
    if g_pl_sd >= 60 {
        mut r = pl_no("the stack")
    } else {
        __mem_store(g_pl_ss + g_pl_sd * 8, v)
        mut g_pl_sd = g_pl_sd + 1
    }
    mut r = 0
}

fn pl_pop() (r: i64)
{
    if g_pl_sd <= 0 {
        mut r = pl_no("the stack")
        mut r = pl_form(0)
    } else {
        mut g_pl_sd = g_pl_sd - 1
        mut r = __mem_load(g_pl_ss + g_pl_sd * 8)
    }
}

fn pl_vpush(v: i64) (r: i64)
{
    if g_pl_vd >= 60 {
        mut r = pl_no("the stack")
    } else {
        __mem_store(g_pl_vs + g_pl_vd * 8, v)
        mut g_pl_vd = g_pl_vd + 1
    }
    mut r = 0
}

fn pl_vpop() (r: i64)
{
    if g_pl_vd <= 0 {
        mut r = pl_no("the stack")
        mut r = 0
    } else {
        mut g_pl_vd = g_pl_vd - 1
        mut r = __mem_load(g_pl_vs + g_pl_vd * 8)
    }
}

// The instruction op with operands a and b, and the fields PN_IMM, PN_OFF
// and PN_VER: the one that is there already, or a new one (always for a
// store).
fn pl_node(op: i64, a: i64, b: i64, imm: i64, off: i64, ver: i64) (r: i64)
{
    let i: i64 = 0
    let same: i64 = 0
    mut r = -1
    if op != INS_F32X8_STORE {
        mut i = 0
        while i < g_pln_n {
            if pl_nd(i, PN_OP) == op {
                mut same = 1
                if pl_nd(i, PN_A) != a { mut same = 0 }
                if pl_nd(i, PN_B) != b { mut same = 0 }
                if pl_nd(i, PN_OFF) != off { mut same = 0 }
                if pl_nd(i, PN_VER) != ver { mut same = 0 }
                if op == PLN_F32_SPLAT || op == PLN_I32_SPLAT {
                    if pl_form_same(pl_nd(i, PN_IMM), imm) == 0 { mut same = 0 }
                    if pl_f(pl_nd(i, PN_IMM), PF_CONST) != pl_f(imm, PF_CONST) { mut same = 0 }
                } else if pl_nd(i, PN_IMM) != imm { mut same = 0 }
                if same == 1 {
                    mut r = i
                    mut i = g_pln_n
                }
            }
            mut i = i + 1
        }
    }
    if r < 0 {
        if g_pln_n >= 240 {
            mut r = pl_no("too many instructions")
        } else {
            mut g_pln_n = g_pln_n + 1
        }
        mut r = g_pln_n - 1
        mut i = 0
        while i < 20 {
            mut same = pl_nds(r, i, 0)
            mut i = i + 1
        }
        mut same = pl_nds(r, PN_OP, op)
        mut same = pl_nds(r, PN_A, a)
        mut same = pl_nds(r, PN_B, b)
        mut same = pl_nds(r, PN_IMM, imm)
        mut same = pl_nds(r, PN_OFF, off)
        mut same = pl_nds(r, PN_VER, ver)
    }
}

// The stream of the address form f.
fn pl_stream(f: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    mut i = 0
    while i < g_plt_n {
        if r < 0 {
            if pl_form_same(pl_st(i, PT_FORM), f) == 1 { mut r = i }
        }
        mut i = i + 1
    }
    if r < 0 {
        if g_plt_n >= 15 {
            mut r = pl_no("too many addresses")
        } else {
            mut g_plt_n = g_plt_n + 1
        }
        mut r = g_plt_n - 1
        mut i = 0
        while i < 8 {
            __mem_store(g_plt + r * 64 + i * 8, 0)
            mut i = i + 1
        }
        __mem_store(g_plt + r * 64, f)
        mut r = g_plt_n - 1
    }
}

// The offset behind a memory instruction, 0 without one.
fn pl_offset() (r: i64)
{
    mut r = 0
    if at_end() == 0 { mut r = scan_int() }
}

// One instruction of the body, its name read; op is its opcode.
fn pl_body(op: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let k: i64 = 0
    let done: i64 = 0
    mut done = 0
    if op == INS_PUSH_LOCAL {
        mut done = 1
        mut k = pl_local(1)
        if k >= 0 {
            mut a = pl_sl(k, PS_NOW) - 1
            if __mem_load(g_kw_vec + k * 8) == 1 {
                if a < 0 {
                    mut a = pl_node(PLN_LOCAL, -1, -1, k, 0, 0)
                    mut r = pl_sls(k, PS_START, a + 1)
                }
                mut r = pl_vpush(a)
            } else {
                if a < 0 {
                    mut a = pl_form(0)
                    mut r = pl_form_put(a, k, 1)
                    mut r = pl_sls(k, PS_READ_FIRST, 1)
                }
                mut r = pl_push(a)
            }
        }
    }
    if op == INS_POP_LOCAL {
        mut done = 1
        mut k = pl_local(1)
        if k >= 0 {
            if __mem_load(g_kw_vec + k * 8) == 1 {
                mut r = pl_sls(k, PS_NOW, pl_vpop() + 1)
            } else {
                mut r = pl_sls(k, PS_NOW, pl_pop() + 1)
            }
        }
    }
    if op == INS_PUSH_I64 {
        mut done = 1
        mut r = pl_push(pl_form(scan_int()))
    }
    if op == INS_I64_ADD || op == INS_I64_SUB {
        mut done = 1
        mut b = pl_pop()
        mut a = pl_pop()
        mut k = 1
        if op == INS_I64_SUB { mut k = -1 }
        mut r = pl_push(pl_form_add(a, b, k))
    }
    if op == INS_I64_MUL || op == INS_I64_SHL {
        // by a constant only
        mut done = 1
        mut b = pl_pop()
        mut a = pl_pop()
        if op == INS_I64_MUL {
            if pl_f(b, PF_COUNT) != 0 {
                mut k = a
                mut a = b
                mut b = k
            }
        }
        mut k = pl_f(b, PF_CONST)
        if pl_f(b, PF_COUNT) != 0 { mut r = pl_no("a product of two locals") }
        if op == INS_I64_SHL { mut k = 1 << (k & 63) }
        mut r = pl_push(pl_form_add(pl_form(0), a, k))
    }
    if op == INS_F32X8_SPLAT || op == INS_I32X8_SPLAT {
        mut done = 1
        mut k = PLN_F32_SPLAT
        if op == INS_I32X8_SPLAT { mut k = PLN_I32_SPLAT }
        mut r = pl_vpush(pl_node(k, -1, -1, pl_pop(), 0, 0))
    }
    if op == INS_F32X8_LOAD || op == INS_F32X8_LOAD_BF16 || op == INS_I8X32_LOAD {
        mut done = 1
        mut k = op
        if op == INS_I8X32_LOAD { mut k = INS_F32X8_LOAD }
        mut a = pl_pop()
        mut b = pl_f(a, PF_CONST) + pl_offset()
        mut r = pl_vpush(pl_node(k, -1, -1, pl_stream(a), b, g_pl_ver))
    }
    if op == INS_F32X8_STORE {
        mut done = 1
        mut k = pl_vpop()
        mut a = pl_pop()
        mut b = pl_f(a, PF_CONST) + pl_offset()
        mut r = pl_node(INS_F32X8_STORE, k, -1, pl_stream(a), b, g_pl_ver)
        mut g_pl_ver = g_pl_ver + 1
    }
    if (op >= INS_F32X8_ADD && op <= INS_F32X8_MAX) || (op >= INS_I8X32_DOT4 && op <= INS_I32X8_SUB) || op == INS_I32X8_XOR {
        mut done = 1
        mut b = pl_vpop()
        mut a = pl_vpop()
        mut r = pl_vpush(pl_node(op, a, b, 0, 0, 0))
    }
    if op == INS_F32X8_SQRT || op == INS_I32X8_TO_F32 || op == INS_F32X8_TO_I32 || op == INS_I32X8_ROTL {
        mut done = 1
        mut k = 0
        if op == INS_I32X8_ROTL { mut k = scan_int() }
        mut a = pl_vpop()
        mut r = pl_vpush(pl_node(op, a, -1, k, 0, 0))
    }
    if done == 0 { mut r = pl_no("an instruction of the body") }
    mut r = 0
}

// Read the loop from the line behind .loop to its branch back.  g_pl_ok
// is 1 at the end when every line of it fits.
fn pl_read() (r: i64)
{
    let part: i64 = 0
    let op: i64 = 0
    let label: i64 = 0
    let i: i64 = 0
    mut g_plf_n = 0
    mut g_pln_n = 0
    mut g_ple_n = 0
    mut g_plt_n = 0
    mut g_plb_n = 0
    mut g_pl_sd = 0
    mut g_pl_vd = 0
    mut g_pl_ver = 0
    mut i = 0
    while i < g_kw_n * 5 {
        __mem_store(g_pls + i * 8, 0)
        mut i = i + 1
    }
    // part 0: the bounds, 1: the condition, 2: the body, 3: the end
    mut part = 0
    while part < 3 && g_pl_ok == 1 {
        if next_line() == 0 {
            mut r = pl_no("the form of the loop")
        } else if scan_word() > 0 {
            mut label = 0
            if g_lp < g_le {
                if __byte_load(g_src, g_lp) == ':' { mut label = 1 }
            }
            // the place in the source is no part of the loop
            if word_is(".line") == 1 { mut label = 2 }
            if word_is(".file") == 1 { mut label = 2 }
            if label == 2 {
                mut g_lp = g_le
            } else if label == 1 {
                if part != 0 { mut r = pl_no("the form of the loop") }
                if pl_is_label() == 0 { mut r = pl_no("the form of the loop") }
                mut part = 1
            } else if part == 0 {
                if word_is(".bound") == 1 {
                    mut r = pl_bound()
                } else {
                    mut r = pl_no("the form of the loop")
                }
            } else if word_is("local") == 0 {
                mut op = mnemonic_op()
                if op < 0 { mut op = vec_mnemonic() }
                if part == 1 {
                    // the bounds say what it does; it changes nothing
                    if op == INS_PUSH_LOCAL {
                        mut r = pl_local(1)
                    } else if op == INS_BR_IFZ {
                        mut part = 2
                    } else {
                        if op < INS_I64_EQ {
                            if op != INS_PUSH_I64 && op != INS_I64_ADD && op != INS_I64_SUB && op != INS_I64_MUL { mut r = pl_no("the condition") }
                        }
                        if op > INS_I64_LE_U {
                            if op != INS_I64_AND { mut r = pl_no("the condition") }
                        }
                    }
                } else if op == INS_BR {
                    mut r = scan_word()
                    if pl_is_label() == 0 { mut r = pl_no("the form of the loop") }
                    mut part = 3
                } else {
                    mut r = pl_body(op)
                }
            }
        }
    }
    if g_pl_sd + g_pl_vd != 0 { mut r = pl_no("the form of the loop") }
    if g_plb_n == 0 { mut r = pl_no("the form of the loop") }
    mut r = 0
}

// --- What the loop needs ---

// The exponent k of v = 2^k, -1 for any other v.
fn pl_log2(v: i64) (r: i64)
{
    let k: i64 = 0
    mut r = -1
    mut k = 0
    while k < 62 {
        if v == 1 << k { mut r = k }
        mut k = k + 1
    }
}

// 1 when the turns change the local in slot k.
fn pl_changed(k: i64) (r: i64)
{
    mut r = 0
    if pl_sl(k, PS_NOW) != 0 {
        if pl_sl(k, PS_NOW) != pl_sl(k, PS_START) { mut r = 1 }
    }
}

// What the form f grows by from turn to turn.
fn pl_stride(f: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = 0
    while i < pl_f(f, PF_COUNT) {
        mut r = r + pl_f(f, PF_FACTOR + 2 * i) * pl_sl(pl_f(f, PF_SLOT + 2 * i), PS_STEP)
        mut i = i + 1
    }
}

// Check the loop that pl_read has read and find the steps, the streams
// and what stays the same.
fn pl_check() (r: i64)
{
    let k: i64 = 0
    let i: i64 = 0
    let f: i64 = 0
    let op: i64 = 0
    let out: i64 = 0
    let inv: i64 = 0
    let a: i64 = 0
    // the locals: a whole number grows by a constant, or no one sees it
    mut k = 0
    while k < g_kw_n {
        mut f = pl_sl(k, PS_NOW) - 1
        mut out = 0
        if __mem_load(g_kw_use + k * 8) != pl_sl(k, PS_USES) { mut out = 1 }
        if f >= 0 && __mem_load(g_kw_vec + k * 8) == 0 {
            mut a = 0
            if pl_f(f, PF_COUNT) == 1 {
                if pl_f(f, PF_SLOT) == k {
                    if pl_f(f, PF_FACTOR) == 1 { mut a = 1 }
                }
            }
            if a == 1 {
                mut r = pl_sls(k, PS_STEP, pl_f(f, PF_CONST))
                if pl_f(f, PF_CONST) > 1 << 30 || pl_f(f, PF_CONST) < 0 - (1 << 30) { mut r = pl_no("a step") }
            } else if out + pl_sl(k, PS_READ_FIRST) > 0 { mut r = pl_no("a local that does not grow by a constant") }
        }
        mut k = k + 1
    }
    // the bounds
    mut i = 0
    while i < g_plb_n {
        if pl_log2(pl_sl(pl_bd(i, PB_LOCAL), PS_STEP)) < 0 { mut r = pl_no("the locals of a bound") }
        if pl_sl(pl_bd(i, PB_LIMIT), PS_NOW) != 0 { mut r = pl_no("the locals of a bound") }
        if __mem_load(g_kw_vec + pl_bd(i, PB_LOCAL) * 8) + __mem_load(g_kw_vec + pl_bd(i, PB_LIMIT) * 8) != 0 { mut r = pl_no("the locals of a bound") }
        mut i = i + 1
    }
    // the streams
    mut i = 0
    while i < g_plt_n {
        mut f = pl_st(i, PT_FORM)
        mut r = pl_sts(i, PT_STEP, pl_stride(f))
        if pl_st(i, PT_STEP) < 0 { mut r = pl_no("an address") }
        if pl_st(i, PT_STEP) > 65536 { mut r = pl_no("an address") }
        mut r = pl_sts(i, PT_LOW, 1 << 40)
        mut r = pl_sts(i, PT_HIGH, 0 - (1 << 40))
        if pl_f(f, PF_COUNT) == 0 { mut r = pl_no("an address") }
        mut k = 0
        while k < pl_f(f, PF_COUNT) {
            mut a = pl_log2(pl_f(f, PF_FACTOR + 2 * k))
            if a < 0 { mut r = pl_no("an address") }
            if a > 20 { mut r = pl_no("an address") }
            mut k = k + 1
        }
        mut i = i + 1
    }
    // the instructions
    mut g_pl_n = 0
    mut i = 0
    while i < g_pln_n {
        mut op = pl_nd(i, PN_OP)
        mut inv = 0
        if op == PLN_LOCAL {
            if pl_changed(pl_nd(i, PN_IMM)) == 0 { mut inv = 1 }
        }
        if op == PLN_F32_SPLAT || op == PLN_I32_SPLAT {
            mut inv = 1
            mut f = pl_nd(i, PN_IMM)
            if pl_f(f, PF_COUNT) > 1 { mut r = pl_no("a number that is not the same in every turn") }
            if pl_f(f, PF_COUNT) == 1 {
                if pl_f(f, PF_FACTOR) != 1 { mut r = pl_no("a number that is not the same in every turn") }
                if pl_f(f, PF_CONST) != 0 { mut r = pl_no("a number that is not the same in every turn") }
                if pl_sl(pl_f(f, PF_SLOT), PS_NOW) != 0 { mut r = pl_no("a number that is not the same in every turn") }
            }
        }
        if op >= INS_F32X8_LOAD && op <= INS_F32X8_STORE {
            mut k = pl_nd(i, PN_IMM)
            mut a = pl_nd(i, PN_OFF)
            mut f = 32
            if op == INS_F32X8_LOAD_BF16 {
                mut f = 16
                mut r = pl_sts(k, PT_BF16, 1)
            }
            if op == INS_F32X8_STORE { mut r = pl_sts(k, PT_STORED, 1) }
            if a < pl_st(k, PT_LOW) { mut r = pl_sts(k, PT_LOW, a) }
            if a + f > pl_st(k, PT_HIGH) { mut r = pl_sts(k, PT_HIGH, a + f) }
            if a > 65536 { mut r = pl_no("an address") }
            if a < -65536 { mut r = pl_no("an address") }
        }
        if op >= INS_F32X8_ADD {
            mut inv = pl_nd(pl_nd(i, PN_A), PN_SAME)
            if pl_nd(i, PN_B) >= 0 {
                if pl_nd(pl_nd(i, PN_B), PN_SAME) == 0 { mut inv = 0 }
            }
        }
        mut r = pl_nds(i, PN_SAME, inv)
        if op > PLN_LAST && inv == 0 { mut g_pl_n = g_pl_n + 1 }
        mut i = i + 1
    }
    if g_pl_n == 0 { mut r = pl_no("nothing to do") }
    // the vector locals that the turns change: the instruction that gives
    // the new value is one of the loop
    mut k = 0
    while k < g_kw_n {
        if __mem_load(g_kw_vec + k * 8) == 1 && pl_changed(k) == 1 {
            mut f = pl_sl(k, PS_NOW) - 1
            mut out = 0
            if __mem_load(g_kw_use + k * 8) != pl_sl(k, PS_USES) { mut out = 1 }
            if pl_sl(k, PS_START) != 0 { mut out = 1 }
            if out == 1 {
                if pl_nd(f, PN_OP) <= PLN_LAST { mut r = pl_no("a vector local that gets the value of another one") }
                if pl_nd(f, PN_SAME) == 1 { mut r = pl_no("a vector local that gets the value of another one") }
                mut r = pl_nds(f, PN_AFTER, 1)
            }
            if pl_sl(k, PS_START) != 0 {
                // two locals with one value here may have had two before
                if pl_nd(f, PN_CARRY) != 0 { mut r = pl_no("a vector local that gets the value of another one") }
                mut r = pl_nds(f, PN_CARRY, k + 1)
            }
        }
        mut k = k + 1
    }
    mut k = 8
    if g_isa == ISA_X86_64 { mut k = 6 }
    if g_plt_n > k { mut r = pl_no("too many addresses") }
    mut r = 0
}

// --- The processor ---

// What the instruction op with the number k (rotl) takes of unit u of
// the processor, in slots: u 0 the loads, 1 the vector unit, 2 the
// stores, 3 the decoder; u 4 is the latency in cycles.  On aarch64 a
// vector is two registers, so most instructions are two.  The numbers are
// those of a wide processor of today (an Apple P core; an x86-64 with
// AVX2); a schedule for other ones is correct too, only not as tight.
fn pl_cost(op: i64, k: i64, u: i64) (r: i64)
{
    let l: i64 = 0
    let v: i64 = 0
    let n: i64 = 0
    let lat: i64 = 0
    let s: i64 = 0
    mut l = 0
    mut s = 0
    if g_isa == ISA_AARCH64 {
        mut v = 2
        mut lat = 3
        if op == INS_F32X8_LOAD {
            mut l = 2
            mut v = 0
            mut n = 1
            mut lat = 4
        }
        if op == INS_F32X8_LOAD_BF16 {
            mut l = 1
            mut n = 3
            mut lat = 7
        }
        if op == INS_F32X8_STORE {
            mut s = 2
            mut v = 0
            mut n = 1
            mut lat = 1
        }
        if op == INS_F32X8_MUL { mut lat = 4 }
        if op == INS_F32X8_DIV { mut lat = 10 }
        if op == INS_F32X8_MIN || op == INS_F32X8_MAX {
            mut v = 4
            mut lat = 4
        }
        if op == INS_F32X8_SQRT { mut lat = 13 }
        if op == INS_I8X32_DOT4 {
            mut n = 4
            if g_os != OS_MACOS {
                mut v = 10
                mut n = 10
                mut lat = 8
            }
        }
        if op == INS_I32X8_ADD || op == INS_I32X8_SUB || op == INS_I32X8_XOR { mut lat = 2 }
        if op == INS_I32X8_ROTL && k != 16 {
            mut v = 4
            mut lat = 4
        }
    } else {
        mut v = 1
        mut lat = 4
        if op == INS_F32X8_LOAD {
            mut l = 1
            mut v = 0
            mut n = 1
            mut lat = 7
        }
        if op == INS_F32X8_LOAD_BF16 {
            mut l = 1
            mut v = 2
            mut lat = 9
        }
        if op == INS_F32X8_STORE {
            mut s = 1
            mut v = 0
            mut n = 1
            mut lat = 1
        }
        if op == INS_F32X8_DIV {
            mut v = 4
            mut lat = 11
        }
        if op == INS_F32X8_SQRT {
            mut v = 4
            mut lat = 13
        }
        if op == INS_I8X32_DOT4 {
            mut v = 9
            mut lat = 8
        }
        if op == INS_I32X8_HADD {
            mut v = 4
            mut lat = 6
        }
        if op == INS_I32X8_ADD || op == INS_I32X8_SUB || op == INS_I32X8_XOR { mut lat = 1 }
        if op == INS_I32X8_ROTL {
            mut v = 3
            mut lat = 2
        }
    }
    if n == 0 { mut n = v }
    mut r = lat
    if u == 0 { mut r = l }
    if u == 1 { mut r = v }
    if u == 2 { mut r = s }
    if u == 3 { mut r = n }
}

// The slots of unit u in a cycle.
fn pl_unit(u: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = 3
        if u == 1 { mut r = 4 }
        if u == 2 { mut r = 2 }
        if u == 3 { mut r = 10 }
    } else {
        mut r = 2
        if u == 1 { mut r = 3 }
        if u == 2 { mut r = 1 }
        if u == 3 { mut r = 6 }
    }
}

// 1 when the instruction i is in the loop itself.
fn pl_in(i: i64) (r: i64)
{
    mut r = 0
    if pl_nd(i, PN_OP) > PLN_LAST {
        if pl_nd(i, PN_SAME) == 0 { mut r = 1 }
    }
}

// --- The graph ---

// The fields of a dependence (a row of g_ple; pl_e): instruction PE_TO of
// the turn PE_TURNS turns after that of PE_FROM must come PE_LAT cycles
// after it or later.
const PE_FROM = 0
const PE_TO = 1
const PE_LAT = 2
const PE_TURNS = 3
const PE_VALUE = 4      // 1 when it reads the result of PE_FROM

// Instruction v of the turn d turns after that of u must come lat cycles
// after u or later; val is 1 when it reads the result of u.
fn pl_edge(u: i64, v: i64, lat: i64, d: i64, val: i64) (r: i64)
{
    if g_ple_n >= 6000 {
        mut r = pl_no("too many dependences")
    } else {
        __mem_store(g_ple + g_ple_n * 40, u)
        __mem_store(g_ple + g_ple_n * 40 + 8, v)
        __mem_store(g_ple + g_ple_n * 40 + 16, lat)
        __mem_store(g_ple + g_ple_n * 40 + 24, d)
        __mem_store(g_ple + g_ple_n * 40 + 32, val)
        mut g_ple_n = g_ple_n + 1
    }
    mut r = 0
}

fn pl_e(i: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_ple + i * 40 + f * 8)
}

// Instruction i reads the result of x.
fn pl_edge_arg(i: i64, x: i64) (r: i64)
{
    let d: i64 = 0
    let u: i64 = 0
    mut d = 0
    mut u = x
    if x >= 0 {
        if pl_nd(x, PN_SAME) == 0 {
            if pl_nd(x, PN_OP) == PLN_LOCAL {
                // the value a local has from the turn before
                mut u = pl_sl(pl_nd(x, PN_IMM), PS_NOW) - 1
                mut d = 1
            }
            mut r = pl_edge(u, i, pl_cost(pl_nd(u, PN_OP), pl_nd(u, PN_IMM), 4), d, 1)
        }
    }
    mut r = 0
}

// All edges: the operands, and the loads and stores that may touch the
// same bytes.  Two streams with the same distance from turn to turn are
// taken as one that starts at the same address (when they do, the order
// holds; when not, pl_emit checks that they do not overlap).
fn pl_edges() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let d: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let si: i64 = 0
    let sj: i64 = 0
    let st: i64 = 0
    let on: i64 = 0
    mut i = 0
    while i < g_pln_n {
        if pl_in(i) == 1 {
            mut r = pl_edge_arg(i, pl_nd(i, PN_A))
            mut r = pl_edge_arg(i, pl_nd(i, PN_B))
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_pln_n {
        mut j = 0
        while j < g_pln_n {
            mut on = 0
            if pl_nd(i, PN_OP) == INS_F32X8_STORE || pl_nd(j, PN_OP) == INS_F32X8_STORE { mut on = 1 }
            if pl_nd(i, PN_OP) < INS_F32X8_LOAD || pl_nd(i, PN_OP) > INS_F32X8_STORE { mut on = 0 }
            if pl_nd(j, PN_OP) < INS_F32X8_LOAD || pl_nd(j, PN_OP) > INS_F32X8_STORE { mut on = 0 }
            if on == 1 {
                mut st = pl_st(pl_nd(i, PN_IMM), PT_STEP)
                if pl_st(pl_nd(j, PN_IMM), PT_STEP) != st { mut on = 0 }
            }
            if on == 1 {
                mut si = 32
                mut sj = 32
                if pl_nd(i, PN_OP) == INS_F32X8_LOAD_BF16 { mut si = 16 }
                if pl_nd(j, PN_OP) == INS_F32X8_LOAD_BF16 { mut sj = 16 }
                mut d = 0
                if j <= i { mut d = 1 }
                while d < 8 {
                    mut a = pl_nd(i, PN_OFF)
                    mut b = pl_nd(j, PN_OFF) + st * d
                    if a < b + sj && b < a + si {
                        mut r = pl_edge(i, j, 1, d, 0)
                    }
                    mut d = d + 1
                }
            }
            mut j = j + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// The least II: every unit has room for all instructions, and a value
// that an instruction needs from its own turn before is there.
fn pl_mii() (r: i64)
{
    let u: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let t: i64 = 0
    let best: i64 = 0
    mut best = 1
    mut u = 0
    while u < 4 {
        mut n = 0
        mut i = 0
        while i < g_pln_n {
            if pl_in(i) == 1 { mut n = n + pl_cost(pl_nd(i, PN_OP), pl_nd(i, PN_IMM), u) }
            mut i = i + 1
        }
        mut t = (n + pl_unit(u) - 1) / pl_unit(u)
        if t > best { mut best = t }
        mut u = u + 1
    }
    mut i = 0
    while i < g_ple_n {
        if pl_e(i, PE_FROM) == pl_e(i, PE_TO) {
            mut t = (pl_e(i, PE_LAT) + pl_e(i, PE_TURNS) - 1) / pl_e(i, PE_TURNS)
            if t > best { mut best = t }
        }
        mut i = i + 1
    }
    mut r = best
}

// --- The schedule ---

// Room for instruction i in cycle t (modulo ii); with put 1 it takes it.
// What one cycle has no room for goes on in the next ones.
fn pl_place(i: i64, t: i64, ii: i64, put: i64) (r: i64)
{
    let u: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let at: i64 = 0
    let free: i64 = 0
    mut r = 1
    mut u = 0
    while u < 4 {
        mut c = pl_cost(pl_nd(i, PN_OP), pl_nd(i, PN_IMM), u)
        mut k = 0
        while c > 0 && r == 1 {
            mut at = g_plm + (u * 1024 + ((t + k) % ii + ii) % ii) * 8
            mut free = pl_unit(u) - __mem_load(at)
            if free <= 0 || k >= ii {
                mut r = 0
            } else {
                if free > c { mut free = c }
                if put == 1 { __mem_store(at, __mem_load(at) + free) }
                mut c = c - free
                mut k = k + 1
            }
        }
        mut u = u + 1
    }
}

// The latency lat at scale: 4 all of it, 3 and 2 that many quarters, 1
// one cycle.  (A processor that runs instructions out of order hides a
// part of it, and shorter ones need fewer registers.)
fn pl_lat(lat: i64, scale: i64) (r: i64)
{
    mut r = lat
    if scale == 3 { mut r = (lat * 3 + 3) / 4 }
    if scale == 2 { mut r = lat / 2 }
    if scale == 1 { mut r = 1 }
    if r < 1 { mut r = 1 }
}

// A cycle for every instruction with a new turn every ii cycles: from the
// last one to the first, each as late as those that need it allow, so
// that values live for a short time.  Returns the number of stages, 0
// when an instruction finds no place.
fn pl_sched(ii: i64, scale: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let u: i64 = 0
    let v: i64 = 0
    let lat: i64 = 0
    let hi: i64 = 0
    let lo: i64 = 0
    let t: i64 = 0
    let step: i64 = 0
    let left: i64 = 0
    let ok: i64 = 0
    let big: i64 = 0
    let first: i64 = 0
    let last: i64 = 0
    mut big = 1 << 40
    mut u = 0
    while u < 4 {
        mut j = 0
        while j < ii {
            __mem_store(g_plm + (u * 1024 + j) * 8, 0)
            mut j = j + 1
        }
        mut u = u + 1
    }
    mut i = 0
    while i < g_pln_n {
        mut r = pl_nds(i, PN_PLACED, 0)
        mut i = i + 1
    }
    mut first = big
    mut last = 0 - big
    mut ok = 1
    mut i = g_pln_n - 1
    while i >= 0 && ok == 1 {
        if pl_in(i) == 1 {
            mut hi = big
            mut lo = 0 - big
            mut j = 0
            while j < g_ple_n {
                mut u = pl_e(j, PE_FROM)
                mut v = pl_e(j, PE_TO)
                if u == i || v == i {
                    mut lat = pl_lat(pl_e(j, PE_LAT), scale) - pl_e(j, PE_TURNS) * ii
                    if u == v {
                        if lat > 0 { mut ok = 0 }
                    } else if u == i {
                        if pl_nd(v, PN_PLACED) == 1 {
                            if pl_nd(v, PN_CYCLE) - lat < hi { mut hi = pl_nd(v, PN_CYCLE) - lat }
                        }
                    } else if pl_nd(u, PN_PLACED) == 1 {
                        if pl_nd(u, PN_CYCLE) + lat > lo { mut lo = pl_nd(u, PN_CYCLE) + lat }
                    }
                }
                mut j = j + 1
            }
            // from hi down to lo, at most ii cycles; without a later one
            // from lo up
            mut step = -1
            if hi == big {
                mut hi = 0
                if lo > 0 - big {
                    mut hi = lo
                    mut step = 1
                }
            }
            mut t = hi
            mut left = ii
            while left > 0 {
                mut v = 0
                if step > 0 || t >= lo { mut v = pl_place(i, t, ii, 0) }
                if v == 1 {
                    mut left = -1
                } else {
                    mut t = t + step
                    mut left = left - 1
                }
            }
            if left == 0 {
                mut ok = 0
            } else {
                mut r = pl_place(i, t, ii, 1)
                mut r = pl_nds(i, PN_CYCLE, t)
                mut r = pl_nds(i, PN_PLACED, 1)
                if t < first { mut first = t }
                if t > last { mut last = t }
            }
        }
        mut i = i - 1
    }
    if ok == 1 {
        mut i = 0
        while i < g_pln_n {
            if pl_in(i) == 1 { mut r = pl_nds(i, PN_CYCLE, pl_nd(i, PN_CYCLE) - first) }
            mut i = i + 1
        }
        mut r = (last - first) / ii + 1
    } else {
        mut r = 0
    }
}

// The order of the instructions in the kernel (g_plq) and the place of
// each: by cycle, in a cycle the older turn first, then the order of the
// text.  Returns 1 when every edge goes forward in it.
fn pl_order(ii: i64, stages: i64) (r: i64)
{
    let c: i64 = 0
    let s: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let u: i64 = 0
    let v: i64 = 0
    mut n = 0
    mut c = 0
    while c < ii {
        mut s = stages - 1
        while s >= 0 {
            mut i = 0
            while i < g_pln_n {
                if pl_in(i) == 1 {
                    if pl_nd(i, PN_CYCLE) == s * ii + c {
                        __mem_store(g_plq + n * 8, i)
                        mut r = pl_nds(i, PN_PLACE, s * g_pl_n + n)
                        mut r = pl_nds(i, PN_STAGE, s)
                        mut n = n + 1
                    }
                }
                mut i = i + 1
            }
            mut s = s - 1
        }
        mut c = c + 1
    }
    mut r = 1
    mut i = 0
    while i < g_ple_n {
        mut u = pl_e(i, PE_FROM)
        mut v = pl_e(i, PE_TO)
        if pl_nd(v, PN_PLACE) + pl_e(i, PE_TURNS) * g_pl_n <= pl_nd(u, PN_PLACE) { mut r = 0 }
        mut i = i + 1
    }
}

// --- The registers ---

// 1 when the code of instruction i writes its result before it has read
// its operands.
fn pl_early(i: i64) (r: i64)
{
    mut r = 0
    if g_isa == ISA_AARCH64 {
        if pl_nd(i, PN_OP) == INS_I8X32_DOT4 { mut r = 1 }
        if pl_nd(i, PN_OP) == INS_I32X8_ROTL { mut r = 1 }
        if pl_nd(i, PN_OP) == INS_I32X8_HADD {
            if pl_nd(i, PN_A) == pl_nd(i, PN_B) { mut r = 1 }
        }
    }
}

// The vector registers the loop may use (g_plp, g_plp_n of them: the
// first of each pair on aarch64): those of the vector stack, which is
// empty here, and those of the locals but the ones whose value the loop
// keeps.
fn pl_pool() (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    let free: i64 = 0
    let reg: i64 = 0
    mut g_plp_n = 0
    mut i = 0
    while i < 14 {
        mut reg = 2 * i
        if g_isa == ISA_X86_64 { mut reg = i }
        mut free = 1
        mut k = 0
        while k < g_kw_n {
            if __mem_load(g_kw_vec + k * 8) == 1 && pl_changed(k) == 0 {
                if __mem_load(g_kw_use + k * 8) > 0 {
                    if kern_vreg(__mem_load(g_kw_rank + k * 8)) == reg { mut free = 0 }
                }
            }
            mut k = k + 1
        }
        if free == 1 {
            __mem_store(g_plp + g_plp_n * 8, reg)
            mut g_plp_n = g_plp_n + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// The home of vector local k: its register, or -1 in the frame.
fn pl_home(k: i64) (r: i64)
{
    mut r = kern_vreg(__mem_load(g_kw_rank + k * 8))
}

// The registers of the values that are the same in every turn: one each
// out of the pool, not the home of a local that the loop changes if there
// is another; a local in a register stays there.
fn pl_hoist() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let reg: i64 = 0
    let at: i64 = 0
    let home: i64 = 0
    mut i = 0
    while i < g_pln_n {
        if pl_nd(i, PN_SAME) == 1 {
            mut reg = -1
            if pl_nd(i, PN_OP) == PLN_LOCAL { mut reg = pl_home(pl_nd(i, PN_IMM)) }
            if reg < 0 {
                mut at = -1
                mut j = 0
                while j < g_plp_n {
                    mut home = 0
                    mut k = 0
                    while k < g_kw_n {
                        if __mem_load(g_kw_vec + k * 8) == 1 && pl_changed(k) == 1 {
                            if pl_home(k) == __mem_load(g_plp + j * 8) { mut home = 1 }
                        }
                        mut k = k + 1
                    }
                    if at < 0 { mut at = j }
                    if home == 0 {
                        mut at = j
                        mut j = g_plp_n
                    }
                    mut j = j + 1
                }
                if at < 0 {
                    mut r = pl_no("too few vector registers")
                } else {
                    mut reg = __mem_load(g_plp + at * 8)
                    mut g_plp_n = g_plp_n - 1
                    while at < g_plp_n {
                        __mem_store(g_plp + at * 8, __mem_load(g_plp + at * 8 + 8))
                        mut at = at + 1
                    }
                }
            }
            mut r = pl_nds(i, PN_REG, reg)
        }
        mut i = i + 1
    }
    mut r = 0
}

// Register number at of the pool for value j of instruction i (its
// result in the turns j, j + q, ... of the K turns of the kernel), when
// it is free at all moments of it.  g_plo has a byte for every register
// and moment.  Returns 1 when it got it.
fn pl_take(i: i64, j: i64, at: i64) (r: i64)
{
    let mom: i64 = 0
    let c: i64 = 0
    let p: i64 = 0
    let n: i64 = 0
    let row: i64 = 0
    let put: i64 = 0
    mut mom = 2 * g_pl_n * g_pl_k
    mut n = pl_nd(i, PN_TO) - pl_nd(i, PN_FROM) + 1
    mut row = g_plo + __mem_load(g_plp + at * 8) * 4096
    mut r = 1
    mut put = 0
    while put < 2 && r == 1 {
        mut c = j
        while c < g_pl_k {
            mut p = 0
            while p < n {
                mut g_pl_at = (pl_nd(i, PN_FROM) + c * 2 * g_pl_n + p) % mom
                if put == 0 {
                    if __byte_load(row, g_pl_at) != 0 {
                        mut r = 0
                        mut p = n
                        mut c = g_pl_k
                    }
                } else {
                    __byte_store(row, g_pl_at, 1)
                }
                mut p = p + 1
            }
            mut c = c + pl_nd(i, PN_REGS)
        }
        mut put = put + 1
    }
    if r == 1 { __mem_store(g_plc + (i * 8 + j) * 8, __mem_load(g_plp + at * 8)) }
    mut r = r
}

// A register for value j of instruction i: home first when it is not -1,
// then the first that is free.  Returns 0 when none is.
fn pl_give(i: i64, j: i64, home: i64) (r: i64)
{
    let at: i64 = 0
    mut r = 0
    mut at = 0
    while at < g_plp_n {
        if __mem_load(g_plp + at * 8) == home {
            if r == 0 { mut r = pl_take(i, j, at) }
        }
        mut at = at + 1
    }
    mut at = 0
    while at < g_plp_n && r == 0 {
        mut r = pl_take(i, j, at)
        mut at = at + 1
    }
}

// The home of a local whose new value instruction i is, -1 for none.
fn pl_home_of(i: i64) (r: i64)
{
    let k: i64 = 0
    mut r = -1
    if pl_nd(i, PN_AFTER) == 1 {
        mut k = 0
        while k < g_kw_n {
            if __mem_load(g_kw_vec + k * 8) == 1 {
                if pl_sl(k, PS_NOW) == i + 1 {
                    if r < 0 || pl_nd(i, PN_CARRY) == k + 1 { mut r = pl_home(k) }
                }
            }
            mut k = k + 1
        }
    }
}

// Registers for the schedule of stages stages.  way 0: the values that
// live on behind the loop first, at the home of their local if that is
// free; way 1: by the moment they start.  Sets g_pl_k and returns 1, or
// 0 when there are too few registers.
fn pl_alloc(stages: i64, way: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let c: i64 = 0
    let x: i64 = 0
    let e: i64 = 0
    let q: i64 = 0
    let ok: i64 = 0
    let n2: i64 = 0
    let part: i64 = 0
    let home: i64 = 0
    mut n2 = 2 * g_pl_n
    mut ok = 1
    mut g_pl_k = 1
    mut i = 0
    while i < g_pln_n {
        if pl_in(i) == 1 && pl_nd(i, PN_OP) != INS_F32X8_STORE {
            // the moments from its write to its last read, and to the
            // end of the epilogue when the code behind the loop needs it
            mut x = 2 * pl_nd(i, PN_PLACE) + 1 - pl_early(i)
            mut r = pl_nds(i, PN_FROM, x)
            mut j = 0
            while j < g_ple_n {
                if pl_e(j, PE_FROM) == i && pl_e(j, PE_VALUE) == 1 {
                    mut e = 2 * pl_nd(pl_e(j, PE_TO), PN_PLACE) + n2 * pl_e(j, PE_TURNS)
                    if e > x { mut x = e }
                }
                mut j = j + 1
            }
            if pl_nd(i, PN_AFTER) == 1 {
                if n2 * stages - 1 > x { mut x = n2 * stages - 1 }
            }
            mut r = pl_nds(i, PN_TO, x)
            mut x = x - pl_nd(i, PN_FROM) + 1
            mut q = 1
            while n2 * q < x { mut q = q * 2 }
            mut r = pl_nds(i, PN_REGS, q)
            if q > g_pl_k { mut g_pl_k = q }
            // the value from before the loop can wait in its register
            // when no turn writes another one there meanwhile
            mut r = pl_nds(i, PN_PROLOGUE, 0)
            if pl_nd(i, PN_STAGE) > 0 {
                if n2 * q != x { mut r = pl_nds(i, PN_PROLOGUE, 1) }
            }
        }
        mut i = i + 1
    }
    if g_pl_k > 8 { mut ok = 0 }
    if g_pl_n * g_pl_k > 2048 { mut ok = 0 }
    if ok == 1 {
        mut i = 0
        while i < g_plp_n {
            mut x = __mem_load(g_plp + i * 8)
            mut j = 0
            while j < n2 * g_pl_k {
                __byte_store(g_plo + x * 4096, j, 0)
                mut j = j + 1
            }
            mut i = i + 1
        }
    }
    mut part = way
    while part < 2 && ok == 1 {
        mut c = 0
        while c < g_pl_k && ok == 1 {
            mut i = 0
            while i < g_pl_n && ok == 1 {
                mut x = __mem_load(g_plq + i * 8)
                if pl_nd(x, PN_OP) != INS_F32X8_STORE {
                    mut q = pl_nd(x, PN_REGS)
                    mut j = (c - pl_nd(x, PN_STAGE) + 8 * g_pl_k) % g_pl_k
                    mut home = pl_home_of(x)
                    mut e = 1
                    if j >= q { mut e = 0 }
                    if way == 0 {
                        if part == 0 && pl_nd(x, PN_AFTER) == 0 { mut e = 0 }
                        if part == 1 && pl_nd(x, PN_AFTER) == 1 { mut e = 0 }
                    }
                    if e == 1 { mut ok = pl_give(x, j, home) }
                }
                mut i = i + 1
            }
            mut c = c + 1
        }
        mut part = part + 1
    }
    mut r = ok
}

// Find a schedule with registers: g_pl_ii, g_pl_s and g_pl_k, and g_pl_ord
// 1 when it is the order of the text.  g_pl_ok is 0 when there is none.
fn pl_search() (r: i64)
{
    let ii: i64 = 0
    let last: i64 = 0
    let scale: i64 = 0
    let s: i64 = 0
    let n: i64 = 0
    let done: i64 = 0
    let i: i64 = 0
    mut done = 0
    mut r = pl_pool()
    mut r = pl_hoist()
    if g_pl_ok == 1 && g_pl_lvl == 2 {
        mut ii = pl_mii()
        mut last = ii + ii / 4 + 4
        if last > 1000 { mut last = 1000 }
        while ii <= last {
            mut scale = 4
            while scale > 0 {
                mut s = pl_sched(ii, scale)
                if s > 0 && s <= 4 {
                    if pl_order(ii, s) == 1 {
                        mut done = pl_alloc(s, 0)
                        if done == 0 { mut done = pl_alloc(s, 1) }
                        if done == 1 {
                            mut g_pl_ii = ii
                            mut g_pl_s = s
                            mut g_pl_ord = 0
                            mut scale = 0
                            mut ii = last
                        }
                    }
                }
                mut scale = scale - 1
            }
            mut ii = ii + 1
        }
    }
    if g_pl_ok == 1 && done == 0 {
        mut n = 0
        mut i = 0
        while i < g_pln_n {
            if pl_in(i) == 1 {
                mut r = pl_nds(i, PN_CYCLE, n)
                mut n = n + 1
            }
            mut i = i + 1
        }
        mut r = pl_order(n, 1)
        mut done = pl_alloc(1, 0)
        if done == 0 { mut done = pl_alloc(1, 1) }
        mut g_pl_ii = n
        mut g_pl_s = 1
        mut g_pl_ord = 1
    }
    if done == 0 { mut r = pl_no("too few vector registers") }
    mut r = 0
}

// --- The code ---
//
// Around the loop the operand stacks are empty, so their registers are
// free: x0 to x7 for the pointers, x16 for the turns, x17 for the count
// and x8 for what is in between; on x86-64 rcx, rdx, rsi, rdi, r8 and rax
// for the pointers and r11 for the rest and the count.  There the number
// of turns and the count wait in the frame, in the slot of the local of
// the first bound (a slot has 32 bytes, a whole number takes 8).

// d = n
fn pe_mov(d: i64, n: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_mov(d, n)
    } else {
        mut r = x64_k_mov(d, n)
    }
    mut r = 0
}

// d = the constant v
fn pe_imm(d: i64, v: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_imm(d, v)
    } else {
        mut r = x64_k_imm(d, v)
    }
    mut r = 0
}

// The register that has the whole-number local in slot k: its own, or t,
// into which it is loaded.
fn pe_slot(k: i64, t: i64) (r: i64)
{
    mut r = kern_sreg(__mem_load(g_kw_rank + k * 8))
    if r < 0 {
        if g_isa == ISA_AARCH64 {
            // ldr x<t>, [sp, #off]
            mut r = a64(0xF94003E0 | ((kslot_off(k) / 8) << 10) | t)
        } else {
            mut r = x64_k_rm(0, 1, 1, 0x8B, t, 5, x64_kslot_off(k))
        }
        mut r = t
    }
}

// d = a + the constant c (x8 is used for a large one on aarch64)
fn pe_addi(d: i64, a: i64, c: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        if c == 0 {
            mut r = a64_mov(d, a)
        } else if c > 0 && c < 4096 {
            mut r = a64(0x91000000 | (c << 10) | (a << 5) | d)
        } else if c < 0 && c > -4096 {
            mut r = a64(0xD1000000 | ((0 - c) << 10) | (a << 5) | d)
        } else {
            mut r = a64_imm(8, c)
            mut r = a64(0x8B080000 | (a << 5) | d)
        }
    } else if d != a {
        mut r = x64_k_lea(d, a, -1, 0, c)
    } else if c != 0 {
        if c >= -128 && c <= 127 {
            mut r = x64_k_rr(0, 1, 1, 0x83, 0, d)
            mut r = code8(c & 255)
        } else {
            mut r = x64_k_rr(0, 1, 1, 0x81, 0, d)
            mut r = code32(c)
        }
    }
    mut r = 0
}

// d = a + b * 2^k (on x86-64 k is 0 to 3)
fn pe_add(d: i64, a: i64, b: i64, k: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64(0x8B000000 | (b << 16) | (k << 10) | (a << 5) | d)
    } else {
        mut r = x64_k_lea(d, a, b, k, 0)
    }
    mut r = 0
}

// d = d - b, with the flags of the comparison of d with b
fn pe_sub(d: i64, b: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64(0xEB000000 | (b << 16) | (d << 5) | d)
    } else {
        mut r = x64_k_rr(0, 1, 1, 0x29, b, d)
    }
    mut r = 0
}

// d = a shifted left by k bits (k < 0: right by -k)
fn pe_shift(d: i64, a: i64, k: i64) (r: i64)
{
    if k == 0 {
        mut r = pe_mov(d, a)
    } else if g_isa == ISA_AARCH64 {
        if k > 0 {
            mut r = a64(0xD3400000 | (((64 - k) & 63) << 16) | ((63 - k) << 10) | (a << 5) | d)
        } else {
            mut r = a64(0xD340FC00 | ((0 - k) << 16) | (a << 5) | d)
        }
    } else {
        mut r = x64_k_mov(d, a)
        if k > 0 {
            mut r = x64_k_rr(0, 1, 1, 0xC1, 4, d)
            mut r = code8(k)
        } else {
            mut r = x64_k_rr(0, 1, 1, 0xC1, 5, d)
            mut r = code8(0 - k)
        }
    }
    mut r = 0
}

// d = the smaller of d and b, with the sign or (uns 1) without
fn pe_min(d: i64, b: i64, uns: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // cmp x<d>, x<b> ; csel x<d>, x<d>, x<b>, le (ls)
        mut r = a64_k_cmp(d, b, 0)
        if uns == 1 {
            mut r = a64(0x9A809000 | (b << 16) | (d << 5) | d)
        } else {
            mut r = a64(0x9A80D000 | (b << 16) | (d << 5) | d)
        }
    } else {
        // cmp d, b ; cmovg (cmova) d, b
        mut r = x64_k_cmp(d, b, 0)
        if uns == 1 {
            mut r = x64_k_rr(0, 1, 2, 0x0F47, d, b)
        } else {
            mut r = x64_k_rr(0, 1, 2, 0x0F4F, d, b)
        }
    }
    mut r = 0
}

// A branch to target under condition c (k_cond), or always (c 14).
fn pe_branch(c: i64, target: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_k_bcond(c, target)
    } else if c == 14 {
        mut r = x64_k_jmp(target)
    } else {
        mut r = x64_k_jcc(c, target)
    }
    mut r = 0
}

// A branch to a place further on that is not known yet: returns the code
// position for pe_land, which makes it end here.
fn pe_ahead(c: i64) (r: i64)
{
    mut r = pe_branch(c, g_code_pos)
    mut r = g_code_pos - 4
}

fn pe_land(at: i64) (r: i64)
{
    let d: i64 = 0
    if g_emit == 1 {
        if g_isa == ISA_AARCH64 {
            mut d = (g_code_pos - at) >> 2
            mut r = a64_word_put(at, (a64_word_at(at) & 0xFF00001F) | ((d & 524287) << 5))
        } else {
            mut r = a64_word_put(at, g_code_pos - (at + 4))
        }
    }
    mut r = 0
}

// The vector at register p and the frame of local k: load 1 or store 0.
fn pe_vslot(load: i64, p: i64, k: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_k_qpair(load, p, 31, kslot_off(k))
    } else {
        mut r = x64_kv_mem(load, p, 5, x64_kslot_off(k))
    }
    mut r = 0
}

// The vector at register n into register d.
fn pe_vmov(d: i64, n: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_vmov(d, n)
        mut r = a64_vmov(d + 1, n + 1)
    } else {
        mut r = x64_kv_mov(d, n)
    }
    mut r = 0
}

// The instruction op of the loop: the result at vector register d, the
// operands at a and b, k the bits of rotl, the memory at p + off.
fn pe_vector(op: i64, d: i64, a: i64, b: i64, k: i64, p: i64, off: i64) (r: i64)
{
    let h: i64 = 0
    let o: i64 = 0
    let n: i64 = 0
    let m: i64 = 0
    if op == INS_F32X8_LOAD || op == INS_F32X8_STORE {
        mut h = 1
        mut n = d
        if op == INS_F32X8_STORE {
            mut h = 0
            mut n = a
        }
        if g_isa == ISA_AARCH64 {
            mut r = a64_k_qpair(h, n, p, off)
        } else {
            mut r = x64_kv_mem(h, n, p, off)
        }
    }
    if op == INS_F32X8_LOAD_BF16 {
        if g_isa == ISA_AARCH64 {
            // ldr q30, [x<p>, #off] ; shll v<d>.4s, v30.4h, #16 ;
            // shll2 v<d+1>.4s, v30.8h, #16
            mut n = p
            mut o = off
            if (o & 15) != 0 || o < 0 || o > 65520 {
                mut r = a64_imm(8, o)
                mut r = a64(0x8B080008 | (n << 5))
                mut n = 8
                mut o = 0
            }
            mut r = a64(0x3DC0001E | ((o / 16) << 10) | (n << 5))
            mut r = a64(0x2E613BC0 | d)
            mut r = a64(0x6E613BC0 | (d + 1))
        } else {
            // vpmovzxwd ymm<d>, [p + off] ; vpslld ymm<d>, ymm<d>, 16
            mut r = x64_k_vrm(2, 1, 0, 1, 0x33, d, -1, p, off)
            mut r = x64_k_vrr(1, 1, 0, 1, 0x72, 6, d, d)
            mut r = code8(16)
        }
    }
    if op == INS_F32X8_MIN || op == INS_F32X8_MAX {
        // a < b ? a : b (a > b ? a : b)
        if g_isa == ISA_AARCH64 {
            mut h = 0
            while h < 2 {
                // fcmgt v<m>.4s, ... ; then the lanes of a where it is
                // true: bif (d is a), bit (d is b) or bsl (d is m)
                mut m = 28
                if d != a && d != b { mut m = d + h }
                if op == INS_F32X8_MIN {
                    mut r = a64(0x6EA0E400 | ((a + h) << 16) | ((b + h) << 5) | m)
                } else {
                    mut r = a64(0x6EA0E400 | ((b + h) << 16) | ((a + h) << 5) | m)
                }
                if d == a {
                    mut r = a64(0x6EFC1C00 | ((b + h) << 5) | (d + h))
                } else if d == b {
                    mut r = a64(0x6EBC1C00 | ((a + h) << 5) | (d + h))
                } else {
                    mut r = a64(0x6E601C00 | ((b + h) << 16) | ((a + h) << 5) | m)
                }
                mut h = h + 1
            }
        } else {
            mut o = 0x5D
            if op == INS_F32X8_MAX { mut o = 0x5F }
            mut r = x64_k_vrr(1, 0, 0, 1, o, d, a, b)
        }
    }
    if op == INS_F32X8_SQRT {
        if g_isa == ISA_AARCH64 {
            mut r = a64(0x6EA1F800 | (a << 5) | d)
            mut r = a64(0x6EA1F800 | ((a + 1) << 5) | (d + 1))
        } else {
            mut r = x64_k_vrr(1, 0, 0, 1, 0x51, d, -1, a)
        }
    }
    mut h = 0
    if g_isa == ISA_X86_64 {
        if op == INS_I8X32_DOT4 {
            mut r = x64_kv_dot4v(d, a, b)
            mut h = 1
        }
        if op == INS_I32X8_HADD {
            mut r = x64_kv_haddv(d, a, b)
            mut h = 1
        }
        if op == INS_I32X8_TO_F32 || op == INS_F32X8_TO_I32 {
            mut o = 0
            if op == INS_F32X8_TO_I32 { mut o = 2 }
            mut r = x64_k_vrr(1, o, 0, 1, 0x5B, d, -1, a)
            mut h = 1
        }
    }
    if h == 0 {
        if (op >= INS_F32X8_ADD && op <= INS_F32X8_DIV) || (op >= INS_I8X32_DOT4 && op != INS_I32X8_SPLAT && op != INS_I32X8_SUM) {
            mut g_kvpo_op = op
            mut g_kvpo_a = a
            mut g_kvpo_b = b
            mut g_kvpo_i = k
            if g_isa == ISA_AARCH64 {
                mut r = a64_kv_po_write(d)
            } else {
                mut r = x64_kv_po_write(d)
            }
        }
    }
    mut r = 0
}

// The register that instruction x's result of turn t is in (t counts
// from any multiple of K turns; -1 is the turn before).
fn pl_reg(x: i64, t: i64) (r: i64)
{
    let f: i64 = 0
    let n: i64 = 0
    mut r = 0
    if x >= 0 {
        if pl_nd(x, PN_SAME) == 1 {
            mut r = pl_nd(x, PN_REG)
        } else {
            mut f = x
            mut n = t
            if pl_nd(x, PN_OP) == PLN_LOCAL {
                mut f = pl_sl(pl_nd(x, PN_IMM), PS_NOW) - 1
                mut n = t - 1
            }
            mut r = __mem_load(g_plc + (f * 8 + (n + 64) % pl_nd(f, PN_REGS)) * 8)
        }
    }
}

// The register of the pointer of stream t.
fn pl_ptr(t: i64) (r: i64)
{
    mut r = t
    if g_isa == ISA_X86_64 {
        mut r = t + 1
        if t >= 2 { mut r = t + 4 }
        if t == 5 { mut r = 0 }
    }
}

// Instruction i for turn t, when the pointers stand for turn t - ahead.
fn pl_ins(i: i64, t: i64, ahead: i64) (r: i64)
{
    let op: i64 = 0
    let d: i64 = 0
    let p: i64 = 0
    let off: i64 = 0
    let s: i64 = 0
    mut op = pl_nd(i, PN_OP)
    if op != INS_F32X8_STORE { mut d = pl_reg(i, t) }
    if op <= INS_F32X8_STORE {
        mut s = pl_nd(i, PN_IMM)
        mut p = pl_ptr(s)
        mut off = pl_nd(i, PN_OFF) + ahead * pl_st(s, PT_STEP) - pl_st(s, PT_AHEAD)
    }
    mut r = pe_vector(op, d, pl_reg(pl_nd(i, PN_A), t), pl_reg(pl_nd(i, PN_B), t), pl_nd(i, PN_IMM), p, off)
    mut r = 0
}

// What each pointer is ahead of its turn, so that the offsets fit into
// the instructions.
fn pl_bias() (r: i64)
{
    let i: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    let b: i64 = 0
    mut i = 0
    while i < g_plt_n {
        mut lo = pl_st(i, PT_LOW) - (g_pl_s - 1) * pl_st(i, PT_STEP)
        mut hi = pl_st(i, PT_HIGH) + (g_pl_k - 1) * pl_st(i, PT_STEP)
        mut b = 0
        if g_isa == ISA_AARCH64 {
            if pl_st(i, PT_BF16) == 1 {
                mut b = lo
            } else if lo < -1024 || hi > 1040 || (lo & 15) != 0 { mut b = lo + 1024 }
        } else if lo >= 0 && hi > 160 { mut b = lo + 128 }
        mut r = pl_sts(i, PT_AHEAD, b)
        mut i = i + 1
    }
    mut r = 0
}

// The number of turns that every bound allows, less 1, into rn; a bound
// that does not hold goes to the loop at orig.  ra, rb and rc are free.
fn pl_turns(orig: i64, rn: i64, ra: i64, rb: i64, rc: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let a: i64 = 0
    let v: i64 = 0
    let lt: i64 = 0
    let first: i64 = 0
    mut first = 1
    mut i = 0
    while i < g_plb_n {
        if pl_bd(i, PB_DONE) == 0 {
            mut a = ra
            if first == 1 { mut a = rn }
            mut lt = pl_bd(i, PB_LT)
            mut r = pe_mov(a, pe_slot(pl_bd(i, PB_LIMIT), a))
            // the least limit of the bounds with the same left side
            mut j = i + 1
            while j < g_plb_n {
                if pl_bd(j, PB_LOCAL) == pl_bd(i, PB_LOCAL) && pl_bd(j, PB_CONST) == pl_bd(i, PB_CONST) && pl_bd(j, PB_LT) == lt {
                    mut r = pe_min(a, pe_slot(pl_bd(j, PB_LIMIT), rc), 0)
                    __mem_store(g_plb + j * 40 + 32, 1)
                }
                mut j = j + 1
            }
            // limit - (local + constant), without the sign: the distance
            // to go, which fits when the bound holds
            mut v = pe_slot(pl_bd(i, PB_LOCAL), rb)
            if pl_bd(i, PB_CONST) != 0 {
                mut r = pe_addi(rb, v, pl_bd(i, PB_CONST))
                mut v = rb
            }
            mut r = pe_sub(a, v)
            if lt == 1 {
                mut r = pe_branch(13, orig)
                mut r = pe_addi(a, a, -1)
            } else {
                mut r = pe_branch(11, orig)
            }
            mut r = pe_shift(a, a, 0 - pl_log2(pl_sl(pl_bd(i, PB_LOCAL), PS_STEP)))
            if first == 0 { mut r = pe_min(rn, a, 1) }
            mut first = 0
        }
        mut i = i + 1
    }
    mut r = 0
}

// The turns of the counted loop times c into register d (a constant from
// 0): the turns are in x16, or in the frame at at.
fn pl_times(d: i64, c: i64, at: i64) (r: i64)
{
    let k: i64 = 0
    if g_isa == ISA_AARCH64 {
        mut k = pl_log2(c)
        if k >= 0 {
            mut r = pe_shift(d, 16, k)
        } else {
            // mov x<d>, #c ; mul x<d>, x16, x<d>
            mut r = a64_imm(d, c)
            mut r = a64(0x9B007E00 | (d << 16) | d)
        }
    } else {
        // imul d, [rbp + at], c
        mut r = x64_k_rex(1, d, 0, 5, 0)
        mut r = code8(0x69)
        mut r = x64_k_modrm_mem(d, 5, at)
        mut r = code32(c)
    }
    mut r = 0
}

// Stores whose order against another stream the schedule may change: the
// streams must not overlap in the turns of the counted loop, or they
// start at the same address and move alike (pl_edges), else the loop at
// orig runs.  x and y are free registers.
fn pl_apart(orig: i64, x: i64, y: i64, at: i64) (r: i64)
{
    let s: i64 = 0
    let t: i64 = 0
    let d: i64 = 0
    let ss: i64 = 0
    let st: i64 = 0
    let j0: i64 = 0
    let j1: i64 = 0
    mut s = 0
    while s < g_plt_n {
        mut t = 0
        while t < g_plt_n {
            mut d = 0
            if pl_st(s, PT_STORED) == 1 {
                if t > s { mut d = 1 }
                if t < s && pl_st(t, PT_STORED) == 0 { mut d = 1 }
            }
            if d == 1 {
                // x = the address of t less that of s
                mut ss = pl_st(s, PT_STEP)
                mut st = pl_st(t, PT_STEP)
                mut d = ((g_pl_s - 1) * st + pl_st(t, PT_AHEAD)) - ((g_pl_s - 1) * ss + pl_st(s, PT_AHEAD))
                mut r = pe_mov(x, pl_ptr(t))
                mut r = pe_sub(x, pl_ptr(s))
                mut r = pe_addi(x, x, 0 - d)
                mut j0 = -1
                if ss == st {
                    if g_isa == ISA_AARCH64 {
                        mut r = a64_k_cmp(x, 0, 1)
                    } else {
                        mut r = x64_k_cmp(x, 0, 1)
                    }
                    mut j0 = pe_ahead(0)
                }
                // t begins behind the last byte of s
                mut r = pl_times(y, ss, at)
                mut r = pe_addi(y, y, pl_st(s, PT_HIGH) - pl_st(t, PT_LOW) - ss)
                if g_isa == ISA_AARCH64 {
                    mut r = a64_k_cmp(x, y, 0)
                } else {
                    mut r = x64_k_cmp(x, y, 0)
                }
                mut j1 = pe_ahead(10)
                // s begins behind the last byte of t
                mut r = pl_times(y, st, at)
                mut r = pe_addi(y, y, pl_st(t, PT_HIGH) - pl_st(s, PT_LOW) - st)
                mut r = pe_add(x, x, y, 0)
                if g_isa == ISA_AARCH64 {
                    mut r = a64_k_cmp(x, 0, 1)
                } else {
                    mut r = x64_k_cmp(x, 0, 1)
                }
                mut r = pe_branch(12, orig)
                if j0 >= 0 { mut r = pe_land(j0) }
                mut r = pe_land(j1)
            }
            mut t = t + 1
        }
        mut s = s + 1
    }
    mut r = 0
}

// The pointers: the form of each stream, at turn S - 1, and the bias.
fn pl_pointers() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let f: i64 = 0
    let p: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    let t: i64 = 0
    let first: i64 = 0
    mut t = 8
    if g_isa == ISA_X86_64 { mut t = 11 }
    mut i = 0
    while i < g_plt_n {
        mut f = pl_st(i, PT_FORM)
        mut p = pl_ptr(i)
        mut first = 1
        mut j = 0
        while j < pl_f(f, PF_COUNT) {
            mut k = pl_log2(pl_f(f, PF_FACTOR + 2 * j))
            mut v = pe_slot(pl_f(f, PF_SLOT + 2 * j), t)
            if first == 1 {
                mut r = pe_shift(p, v, k)
            } else {
                if g_isa == ISA_X86_64 && k > 3 {
                    mut r = pe_shift(t, v, k)
                    mut v = t
                    mut k = 0
                }
                mut r = pe_add(p, p, v, k)
            }
            mut first = 0
            mut j = j + 1
        }
        mut r = pe_addi(p, p, (g_pl_s - 1) * pl_st(i, PT_STEP) + pl_st(i, PT_AHEAD))
        mut i = i + 1
    }
    mut r = 0
}

// The whole-number locals as the counted loop leaves them.
fn pl_steps(at: i64) (r: i64)
{
    let k: i64 = 0
    let reg: i64 = 0
    let c: i64 = 0
    let v: i64 = 0
    mut k = 0
    while k < g_kw_n {
        mut c = pl_sl(k, PS_STEP)
        if c != 0 {
            mut reg = kern_sreg(__mem_load(g_kw_rank + k * 8))
            if g_isa == ISA_AARCH64 {
                if pl_log2(c) >= 0 {
                    // add x<v>, x<v>, x16, lsl #k
                    mut v = pe_slot(k, 8)
                    mut r = a64(0x8B100000 | (pl_log2(c) << 10) | (v << 5) | v)
                    if reg < 0 {
                        // str x8, [sp, #off]
                        mut r = a64(0xF90003E8 | ((kslot_off(k) / 8) << 10))
                    }
                } else {
                    // in a register (pl_fits)
                    mut r = pl_times(8, c, at)
                    mut r = pe_add(reg, reg, 8, 0)
                }
            } else {
                mut r = pl_times(11, c, at)
                if reg >= 0 {
                    mut r = x64_k_rr(0, 1, 1, 0x01, 11, reg)
                } else {
                    // add [rbp + slot], r11
                    mut r = x64_k_rm(0, 1, 1, 0x01, 11, 5, x64_kslot_off(k))
                }
            }
        }
        mut k = k + 1
    }
    mut r = 0
}

// 1 when the code behind the loop, or its next turn, needs the value
// that the turns give the vector local k.
fn pl_kept(k: i64) (r: i64)
{
    mut r = 0
    if __mem_load(g_kw_vec + k * 8) == 1 && pl_changed(k) == 1 {
        if pl_sl(k, PS_START) != 0 { mut r = 1 }
        if __mem_load(g_kw_use + k * 8) != pl_sl(k, PS_USES) { mut r = 1 }
    }
}

// The vector locals between their homes and the registers of the
// counted loop: into 1, before it, the values the first turn starts with;
// into 0, behind it, those of the last turn.  They are moved straight when
// no move writes a register that another one reads, else through the
// frame.
fn pl_locals(into: i64) (r: i64)
{
    let k: i64 = 0
    let j: i64 = 0
    let f: i64 = 0
    let reg: i64 = 0
    let home: i64 = 0
    let pass: i64 = 0
    let via: i64 = 0
    let on: i64 = 0
    let t: i64 = 0
    mut t = g_pl_s - 2
    if into == 1 { mut t = -1 }
    mut via = 0
    // pass 0: look for a conflict, 1: the stores, 2: the moves and loads
    mut pass = 0
    while pass < 3 {
        mut k = 0
        while k < g_kw_n {
            mut on = 0
            if pl_kept(k) == 1 { mut on = 1 }
            if into == 1 && pl_sl(k, PS_START) == 0 { mut on = 0 }
            if on == 1 {
                mut f = pl_sl(k, PS_NOW) - 1
                mut reg = pl_reg(f, t)
                mut home = pl_home(k)
                if into == 1 && pl_nd(f, PN_PROLOGUE) == 1 {
                    // into its register in the prologue
                    if pass == 1 && home >= 0 { mut r = pe_vslot(0, home, k) }
                    mut on = 0
                }
                if reg == home { mut on = 0 }
            }
            if on == 1 {
                if pass == 0 {
                    mut j = 0
                    while j < g_kw_n {
                        if j != k && pl_kept(j) == 1 {
                            mut f = pl_reg(pl_sl(j, PS_NOW) - 1, t)
                            if into == 1 {
                                if pl_home(j) == reg { mut via = 1 }
                            } else if f == home { mut via = 1 }
                        }
                        mut j = j + 1
                    }
                }
                if into == 1 {
                    if pass == 1 && via == 1 && home >= 0 { mut r = pe_vslot(0, home, k) }
                    if pass == 2 {
                        if via == 1 || home < 0 {
                            mut r = pe_vslot(1, reg, k)
                        } else {
                            mut r = pe_vmov(reg, home)
                        }
                    }
                } else {
                    if pass == 1 {
                        if via == 1 || home < 0 { mut r = pe_vslot(0, reg, k) }
                    }
                    if pass == 2 && home >= 0 {
                        if via == 1 {
                            mut r = pe_vslot(1, home, k)
                        } else {
                            mut r = pe_vmov(home, reg)
                        }
                    }
                }
            }
            mut k = k + 1
        }
        mut pass = pass + 1
    }
    mut r = 0
}

// The values that are the same in every turn, in the order of the text.
fn pl_invariants() (r: i64)
{
    let i: i64 = 0
    let op: i64 = 0
    let reg: i64 = 0
    let t: i64 = 0
    let f: i64 = 0
    mut i = 0
    while i < g_pln_n {
        if pl_nd(i, PN_SAME) == 1 {
            mut op = pl_nd(i, PN_OP)
            mut reg = pl_nd(i, PN_REG)
            if op == PLN_LOCAL {
                if pl_home(pl_nd(i, PN_IMM)) < 0 { mut r = pe_vslot(1, reg, pl_nd(i, PN_IMM)) }
            }
            if op == PLN_F32_SPLAT || op == PLN_I32_SPLAT {
                mut t = 8
                if g_isa == ISA_X86_64 { mut t = 11 }
                mut f = pl_nd(i, PN_IMM)
                if pl_f(f, PF_COUNT) == 0 {
                    mut r = pe_imm(t, pl_f(f, PF_CONST))
                } else {
                    mut t = pe_slot(pl_f(f, PF_SLOT), t)
                }
                mut r = pe_splat(op, reg, t)
            }
            if op > PLN_LAST {
                mut r = pe_vector(op, reg, pl_reg(pl_nd(i, PN_A), 0), pl_reg(pl_nd(i, PN_B), 0), pl_nd(i, PN_IMM), 0, 0)
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// The number in register t in every lane of the vector at register d, as
// f32x8.splat (PLN_F32_SPLAT) or i32x8.splat (PLN_I32_SPLAT) does it.
fn pe_splat(op: i64, d: i64, t: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        if op == PLN_F32_SPLAT {
            // fmov d30, x<t> ; fcvt s30, d30 ; dup v<d>.4s, v30.s[0]
            mut r = a64(0x9E67001E | (t << 5))
            mut r = a64(0x1E6243DE)
            mut r = a64(0x4E0407C0 | d)
        } else {
            // dup v<d>.4s, w<t>
            mut r = a64(0x4E040C00 | (t << 5) | d)
        }
        mut r = a64_vmov(d + 1, d)
    } else if op == PLN_F32_SPLAT {
        mut r = x64_k_movq_to(d, t)
        mut r = x64_k_sse(0xF2, 0, 0x5A, d, d, d)
        mut r = x64_k_vrr(2, 1, 0, 1, 0x18, d, -1, d)
    } else {
        mut r = x64_k_sse(0x66, 0, 0x6E, d, t, -1)
        mut r = x64_k_vrr(2, 1, 0, 1, 0x58, d, -1, d)
    }
    mut r = 0
}

// What pl_emit cannot write: too many streams for the checks of the
// stores, a step that needs a register more than there are.
fn pl_fits() (r: i64)
{
    let k: i64 = 0
    let s: i64 = 0
    mut s = 0
    mut k = 0
    while k < g_plt_n {
        if pl_st(k, PT_STORED) == 1 { mut s = 1 }
        mut k = k + 1
    }
    if s == 1 && g_pl_ord == 0 && g_plt_n > 1 {
        mut k = 6
        if g_isa == ISA_X86_64 { mut k = 5 }
        if g_plt_n > k { mut r = pl_no("too many addresses for the checks of the stores") }
    }
    if g_isa == ISA_AARCH64 {
        mut k = 0
        while k < g_kw_n {
            if pl_sl(k, PS_STEP) != 0 {
                if pl_log2(pl_sl(k, PS_STEP)) < 0 && kern_sreg(__mem_load(g_kw_rank + k * 8)) < 0 { mut r = pl_no("a step") }
            }
            mut k = k + 1
        }
    }
    mut r = 0
}

// The counted loop, in front of the loop at orig.
fn pl_emit(orig: i64) (r: i64)
{
    let k: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    let x: i64 = 0
    let s: i64 = 0
    let head: i64 = 0
    let at: i64 = 0
    mut k = pl_log2(g_pl_k)
    mut r = pl_bias()
    // the turns: rn = turns - 1, at least S - 1 + K of them; then the
    // passes m = (turns - (S - 1)) / K, and the turns of the counted loop
    if g_isa == ISA_AARCH64 {
        mut r = pl_turns(orig, 16, 0, 1, 2)
        if g_pl_s + g_pl_k > 2 {
            mut r = a64_k_cmp(16, g_pl_s + g_pl_k - 2, 1)
            mut r = pe_branch(3, orig)
        }
        mut r = pe_addi(17, 16, 2 - g_pl_s)
        mut r = pe_shift(17, 17, 0 - k)
        mut r = pe_shift(16, 17, k)
        mut r = pe_addi(16, 16, g_pl_s - 1)
    } else {
        mut at = x64_kslot_off(pl_bd(0, PB_LOCAL)) + 16
        mut r = pl_turns(orig, 11, 0, 1, 2)
        if g_pl_s + g_pl_k > 2 {
            mut r = x64_k_cmp(11, g_pl_s + g_pl_k - 2, 1)
            mut r = pe_branch(3, orig)
        }
        mut r = pe_addi(11, 11, 2 - g_pl_s)
        mut r = pe_shift(11, 11, 0 - k)
        mut r = x64_k_rm(0, 1, 1, 0x89, 11, 5, at - 8)
        mut r = pe_shift(11, 11, k)
        mut r = pe_addi(11, 11, g_pl_s - 1)
        mut r = x64_k_rm(0, 1, 1, 0x89, 11, 5, at)
    }
    mut r = pl_pointers()
    if g_pl_ord == 0 {
        if g_isa == ISA_AARCH64 {
            mut r = pl_apart(orig, 6, 7, 0)
        } else {
            mut r = pl_apart(orig, 11, 0, at)
        }
    }
    mut r = pl_steps(at)
    mut r = pl_locals(1)
    mut r = pl_invariants()
    if g_isa == ISA_X86_64 { mut r = x64_k_rm(0, 1, 1, 0x8B, 11, 5, at - 8) }
    // the prologue: the pointers stand for turn S - 1
    mut c = 0
    while c < g_pl_s - 1 {
        mut i = 0
        while i < g_pl_n {
            mut x = __mem_load(g_plq + i * 8)
            mut s = pl_nd(x, PN_STAGE)
            if s <= c {
                mut r = pl_ins(x, c - s, c - s - (g_pl_s - 1))
            }
            if s == c + 1 && pl_nd(x, PN_CARRY) != 0 && pl_nd(x, PN_PROLOGUE) == 1 {
                mut r = pe_vslot(1, pl_reg(x, -1), pl_nd(x, PN_CARRY) - 1)
            }
            mut i = i + 1
        }
        mut c = c + 1
    }
    mut r = pl_align()
    mut head = g_code_pos
    mut c = 0
    while c < g_pl_k {
        mut i = 0
        while i < g_pl_n {
            mut x = __mem_load(g_plq + i * 8)
            mut s = pl_nd(x, PN_STAGE)
            mut r = pl_ins(x, g_pl_s - 1 + c - s, c - s)
            mut i = i + 1
        }
        mut c = c + 1
    }
    mut i = 0
    while i < g_plt_n {
        mut r = pe_addi(pl_ptr(i), pl_ptr(i), pl_st(i, PT_STEP) * g_pl_k)
        mut i = i + 1
    }
    if g_isa == ISA_AARCH64 {
        // subs x17, x17, #1
        mut r = a64(0xF1000631)
    } else {
        // sub r11, 1
        mut r = x64_k_rr(0, 1, 1, 0x83, 5, 11)
        mut r = code8(1)
    }
    mut r = pe_branch(1, head)
    // the epilogue: the pointers stand for the first turn that has not
    // started
    mut c = 0
    while c < g_pl_s - 1 {
        mut i = 0
        while i < g_pl_n {
            mut x = __mem_load(g_plq + i * 8)
            mut s = pl_nd(x, PN_STAGE)
            if s > c { mut r = pl_ins(x, g_pl_s - 1 + c - s, c - s) }
            mut i = i + 1
        }
        mut c = c + 1
    }
    mut r = pl_locals(0)
}

// The head of the counted loop at a multiple of 32 bytes.
fn pl_align() (r: i64)
{
    while (g_code_pos & 31) != 0 {
        if g_isa == ISA_AARCH64 {
            mut r = a64(0xD503201F)
        } else if (g_code_pos & 31) <= 28 {
            // nop dword [rax]
            mut r = code32(0x00401F0F)
        } else {
            mut r = code8(0x90)
        }
    }
    mut r = 0
}

// ".loop LABEL": the counted loop in front of the loop at that label,
// when it can have one.
fn do_loop() (r: i64)
{
    let pos: i64 = 0
    let line: i64 = 0
    let lp: i64 = 0
    let le: i64 = 0
    let orig: i64 = 0
    let idx: i64 = 0
    let errors: i64 = 0
    let mute: i64 = 0
    let on: i64 = 0
    let sse: i64 = 0
    if g_kern == 0 { mut r = fail(".loop belongs in a .kernel") }
    if scan_word() == 0 { mut r = fail("expected the label of the loop") }
    mut g_pl_lp = g_ws
    mut g_pl_ll = g_wl
    mut on = 0
    if g_kern == 1 && g_kreg == 0 && g_fmt >= 2 && g_isa < 2 && g_errors == 0 { mut on = 1 }
    if g_pl_lvl == 0 || g_kprev == 1 || g_il_mode != 0 { mut on = 0 }
    if on == 1 {
        mut r = kern_label_sync()
        if g_kd + g_kvd != 0 { mut on = 0 }
    }
    if on == 1 {
        mut pos = g_pos
        mut line = g_line
        mut lp = g_lp
        mut le = g_le
        mut errors = g_errors
        mut mute = g_kb_mute
        mut g_kb_mute = 1
        mut g_pl_ok = 1
        // AVX2 only on x86-64: SSE2 has half the registers
        mut sse = 0
        if g_isa == ISA_X86_64 && g_kavx == 0 {
            mut sse = 1
            mut g_pl_ok = 0
        }
        if g_pl_ok == 1 { mut r = pl_read() }
        if g_pl_ok == 1 { mut r = pl_check() }
        if g_pl_ok == 1 { mut r = pl_edges() }
        if g_pl_ok == 1 { mut r = pl_search() }
        if g_pl_ok == 1 { mut r = pl_fits() }
        // no counted loop: the turns interleaved, when the loop has a
        // .turns line (see "Turns that wait for memory")
        mut g_il_ok = 0
        mut g_il_has = 0
        if g_pl_ok == 0 {
            mut g_pos = pos
            mut g_line = line
            mut g_il_ok = 1
            mut r = il_read()
            if g_il_ok == 1 { mut r = il_layout() }
            // (il_read reads the bounds as pl_read does)
            mut g_pl_ok = 0
        }
        // an error in these lines is found again when they are read as
        // the loop itself
        mut g_errors = errors
        mut g_pos = pos
        mut g_line = line
        mut g_lp = lp
        mut g_le = le
        mut orig = g_code_pos
        if g_phase == 2 {
            mut idx = sym_find(3, g_scope, g_pl_lp, g_pl_ll)
            if idx >= 0 { mut orig = __mem_load(g_sym_val + idx * 8) }
        }
        if g_pl_ok == 1 {
            mut g_kb_mute = mute
            mut r = pl_emit(orig)
        } else if g_il_ok == 1 {
            mut r = il_emit(pos, line, orig)
            mut g_errors = errors
            mut g_kb_mute = mute
            mut g_pos = pos
            mut g_line = line
            mut g_lp = lp
            mut g_le = le
        }
        mut g_kb_mute = mute
        if g_phase == 2 && g_pl_rep == 1 {
            if g_pl_ok == 0 && g_il_has == 1 {
                mut r = il_report()
            } else if sse == 0 {
                mut r = pl_report()
            }
        }
    }
    mut r = 0
}

// --loops: what became of the loop, on standard error.
fn pl_report() (r: i64)
{
    mut r = put(2, g_in_path)
    mut r = put(2, ":")
    mut r = put_num(2, g_line)
    if g_pl_ok == 0 {
        mut r = put(2, ": loop as written: ")
        mut r = put(2, g_pl_why)
    } else if g_pl_ord == 1 {
        mut r = put(2, ": counted loop, one turn at a time")
    } else {
        mut r = put(2, ": counted loop, ")
        mut r = put_num(2, g_pl_s)
        mut r = put(2, " stages of ")
        mut r = put_num(2, g_pl_ii)
        mut r = put(2, " cycles (at least ")
        mut r = put_num(2, pl_mii())
        mut r = put(2, "), ")
        mut r = put_num(2, g_pl_k)
        mut r = put(2, " turns in the kernel")
    }
    mut r = put_nl(2)
}

// ".bound V C le LIMIT": read by pl_read; here only its words are
// checked.
fn do_bound() (r: i64)
{
    let ok: i64 = 0
    if g_kern == 0 { mut r = fail(".bound belongs in a .kernel") }
    if scan_word() > 0 {
        if local_find() < 0 { mut r = fail_word("unknown local") }
    } else {
        mut r = fail("expected a local")
    }
    mut r = scan_int()
    mut ok = 0
    if scan_word() > 0 {
        if word_is("le") == 1 { mut ok = 1 }
        if word_is("lt") == 1 { mut ok = 1 }
    }
    if ok == 0 { mut r = fail("expected le or lt") }
    if scan_word() > 0 {
        if local_find() < 0 { mut r = fail_word("unknown local") }
    } else {
        mut r = fail("expected a local")
    }
    mut r = 0
}
