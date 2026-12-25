// The DFVM assembler: where the locals of a kernel function and of a
// register function live.  Part of selfhost/dfvm_as.al, which imports
// this file.

// === Places of the locals ===
//
// A kernel function and a register function keep whole-number locals in
// registers, a local in one register for the whole function
// (kern_slot).  There are few registers (15 in a kernel on aarch64, 6 on
// x86-64; 8 and 3 in a register function), and most locals are needed
// for a short stretch only: the index of one access, a word that was
// loaded and is tested once.  So two locals that are never needed at the
// same time share a register, and the locals that would not get one by
// their weight alone (kern_weigh) often do.
//
// kern_weigh notes the function as nodes while it reads its lines (the
// second time): a node is a use of a local (push_local), a set
// (pop_local, param), a touch (any other line that names a local, taken
// as a use that may also set it), a label, a branch, or the end of a
// path (ret).  The locals of the .bound and .turns lines of a loop are
// used there and at every branch to its label, since the code of the
// loop reads them whenever it comes round (see "Loops of a kernel").
//
// kern_places finds for each node the locals that are needed in front
// of it: the ones needed behind it, without the one it sets and with
// the one it uses; behind a branch that is what is needed at its label.
// The sets grow until nothing changes.  A local is present at a node
// when it is needed in front of it or behind it, or set there (also when
// nothing reads the value: the register is written all the same).  Two
// locals that are present at one node cannot share.  The locals take
// their places in the order of their weights, each the first register
// that no local present with it has; without one it lives in the frame.
// What is read before it is set must be 0 (a local starts as 0): its
// register is one that the start of the function clears (g_kw_zero),
// and when it lives in memory the frame of a kernel is cleared
// (g_kw_zfr), which costs a store for every two words of it.
//
// A function that is too large for the tables, or that has a line this
// does not understand, keeps the places of the weights (g_kn_bad).

// One node more.
fn kn_add(kind: i64, arg: i64) (r: i64)
{
    if g_kn_n < KN_ROOM {
        __mem_store(g_kn_kind + g_kn_n * 8, kind)
        __mem_store(g_kn_arg + g_kn_n * 8, arg)
        if kind == KN_LABEL {
            if arg >= 0 { __mem_store(g_kn_lab + arg * 8, g_kn_n) }
        }
        if arg < 0 {
            // a label or a local that is not known
            if kind != KN_END { mut g_kn_bad = 1 }
        }
        mut g_kn_n = g_kn_n + 1
    } else {
        mut g_kn_bad = 1
    }
    mut r = 0
}

// The local k is named on a .bound or .turns line of the loop at label
// lab: it is used wherever a branch goes to that label.
fn kn_hint(lab: i64, k: i64) (r: i64)
{
    if g_kh_n < 4096 && lab >= 0 {
        __mem_store(g_kh_lab + g_kh_n * 8, lab)
        __mem_store(g_kh_loc + g_kh_n * 8, k)
        mut g_kh_n = g_kh_n + 1
    } else {
        mut g_kn_bad = 1
    }
    mut r = 0
}

// A branch to label lab: the uses of the locals of its loop, then the
// branch (kind KN_BR or KN_BRC).
fn kn_branch(kind: i64, lab: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < g_kh_n {
        if __mem_load(g_kh_lab + i * 8) == lab {
            mut r = kn_add(KN_USE, __mem_load(g_kh_loc + i * 8))
        }
        mut i = i + 1
    }
    mut r = kn_add(kind, lab)
}

// The registers that the whole-number locals of the function being read
// can have.
fn kern_nreg() (r: i64)
{
    if g_kreg == 1 {
        mut r = kreg_lmax()
    } else if g_isa == ISA_AARCH64 {
        mut r = 15
    } else {
        mut r = 6
    }
}

// Bit b of the words at row i of g_kn_in (g_kn_w words a row).
fn kn_bit(i: i64, b: i64) (r: i64)
{
    mut r = (__mem_load(g_kn_in + (i * g_kn_w + (b >> 6)) * 8) >> (b & 63)) & 1
}

// 1 when the local with bit b is needed behind node i.
fn kn_behind(i: i64, b: i64) (r: i64)
{
    let kind: i64 = 0
    mut r = 0
    mut kind = __mem_load(g_kn_kind + i * 8)
    if kind != KN_BR && kind != KN_END && i + 1 < g_kn_n {
        mut r = kn_bit(i + 1, b)
    }
    if kind == KN_BR || kind == KN_BRC {
        if kn_bit(__mem_load(g_kn_lab + __mem_load(g_kn_arg + i * 8) * 8), b) == 1 { mut r = 1 }
    }
}

// What is needed in front of every node (g_kn_in), from the nodes.
fn kern_needs() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let kind: i64 = 0
    let arg: i64 = 0
    let b: i64 = 0
    let o: i64 = 0
    let again: i64 = 0
    mut i = 0
    while i < g_kn_n * g_kn_w {
        __mem_store(g_kn_in + i * 8, 0)
        mut i = i + 1
    }
    mut again = 1
    while again == 1 {
        mut again = 0
        mut i = g_kn_n - 1
        while i >= 0 {
            mut kind = __mem_load(g_kn_kind + i * 8)
            mut arg = __mem_load(g_kn_arg + i * 8)
            mut b = -1
            if kind == KN_USE || kind == KN_DEF || kind == KN_TOUCH {
                mut b = __mem_load(g_kw_bit + arg * 8)
            }
            mut j = 0
            while j < g_kn_w {
                mut o = 0
                if kind != KN_BR && kind != KN_END && i + 1 < g_kn_n {
                    mut o = __mem_load(g_kn_in + ((i + 1) * g_kn_w + j) * 8)
                }
                if kind == KN_BR || kind == KN_BRC {
                    mut o = o | __mem_load(g_kn_in + (__mem_load(g_kn_lab + arg * 8) * g_kn_w + j) * 8)
                }
                if b >= 0 {
                    if (b >> 6) == j {
                        if kind == KN_DEF {
                            mut o = o & (-1 ^ (1 << (b & 63)))
                        } else {
                            mut o = o | (1 << (b & 63))
                        }
                    }
                }
                if o != __mem_load(g_kn_in + (i * g_kn_w + j) * 8) {
                    __mem_store(g_kn_in + (i * g_kn_w + j) * 8, o)
                    mut again = 1
                }
                mut j = j + 1
            }
            mut i = i - 1
        }
    }
    mut r = 0
}

// The places of the whole-number locals (g_kw_rank), which kern_weigh
// has ranked by weight: see the head of this part.  Leaves in g_kw_nreg
// the registers that are used (the places 0 to g_kw_nreg - 1), in
// g_kw_nfl the locals that live in the frame (the places from kern_nreg()
// on), and in g_kw_zero the registers to clear at the start.
fn kern_places() (r: i64)
{
    let k: i64 = 0
    let ns: i64 = 0
    let nmax: i64 = 0
    let i: i64 = 0
    let b: i64 = 0
    let kind: i64 = 0
    let forb: i64 = 0
    let p: i64 = 0
    let rnk: i64 = 0
    let any: i64 = 0
    let here: i64 = 0
    mut nmax = kern_nreg()
    mut ns = 0
    mut k = 0
    while k < g_kw_n {
        if __mem_load(g_kw_vec + k * 8) == 0 {
            __mem_store(g_kw_bit + k * 8, ns)
            // (the rank of a scalar among the scalars is its number in
            // the order of the weights)
            __mem_store(g_kn_ord + __mem_load(g_kw_rank + k * 8) * 8, k)
            mut ns = ns + 1
        } else {
            __mem_store(g_kw_bit + k * 8, -1)
        }
        mut k = k + 1
    }
    mut g_kn_w = (ns + 63) / 64
    if g_kn_w < 1 { mut g_kn_w = 1 }
    if g_kn_n * g_kn_w > KN_WORDS { mut g_kn_bad = 1 }
    if g_kn_n * ns > 200000000 { mut g_kn_bad = 1 }
    if g_kw_n >= 4096 { mut g_kn_bad = 1 }
    if g_kwl_n >= 4096 { mut g_kn_bad = 1 }
    if g_kpack == 0 { mut g_kn_bad = 1 }
    if g_isa == ISA_WASM { mut g_kn_bad = 1 }
    if g_kn_bad == 1 {
        // the places of the weights
        mut g_kw_nreg = ns
        if g_kw_nreg > nmax { mut g_kw_nreg = nmax }
        mut g_kw_nfl = ns - g_kw_nreg
        mut g_kw_zero = -1
        mut g_kw_zfr = 1
    } else {
        mut r = kern_needs()
        mut i = 0
        while i < g_kn_n {
            __mem_store(g_kn_mask + i * 8, 0)
            mut i = i + 1
        }
        mut g_kw_nreg = 0
        mut g_kw_nfl = 0
        mut g_kw_zero = 0
        // the frame of a kernel is cleared when a local in memory is
        // read before it is set; what a vector in memory holds at the
        // start is not followed here, so with vectors it is cleared too
        mut g_kw_zfr = 0
        mut k = 0
        while k < g_kw_n {
            if __mem_load(g_kw_vec + k * 8) == 1 { mut g_kw_zfr = 1 }
            mut k = k + 1
        }
        mut rnk = 0
        while rnk < ns {
            mut k = __mem_load(g_kn_ord + rnk * 8)
            mut b = __mem_load(g_kw_bit + k * 8)
            // where the local is present, and the registers taken there
            mut forb = 0
            mut any = 0
            mut i = 0
            while i < g_kn_n {
                mut here = kn_bit(i, b)
                if here == 0 {
                    mut kind = __mem_load(g_kn_kind + i * 8)
                    if kind == KN_DEF || kind == KN_TOUCH {
                        if __mem_load(g_kn_arg + i * 8) == k { mut here = 1 }
                    }
                }
                if here == 0 { mut here = kn_behind(i, b) }
                __byte_store(g_kn_pres, i, here)
                if here == 1 {
                    mut forb = forb | __mem_load(g_kn_mask + i * 8)
                    mut any = 1
                }
                mut i = i + 1
            }
            mut p = 0
            while p < nmax && ((forb >> p) & 1) == 1 {
                mut p = p + 1
            }
            if p < nmax {
                if any == 1 {
                    mut i = 0
                    while i < g_kn_n {
                        if __byte_load(g_kn_pres, i) == 1 {
                            __mem_store(g_kn_mask + i * 8, __mem_load(g_kn_mask + i * 8) | (1 << p))
                        }
                        mut i = i + 1
                    }
                    if p + 1 > g_kw_nreg { mut g_kw_nreg = p + 1 }
                    if g_kn_n > 0 {
                        if kn_bit(0, b) == 1 { mut g_kw_zero = g_kw_zero | (1 << p) }
                    }
                }
            } else {
                mut p = nmax + g_kw_nfl
                mut g_kw_nfl = g_kw_nfl + 1
                if g_kn_n > 0 {
                    if kn_bit(0, b) == 1 { mut g_kw_zfr = 1 }
                }
            }
            __mem_store(g_kw_rank + k * 8, p)
            mut rnk = rnk + 1
        }
    }
    mut r = 0
}

// The name of the register reg of whole numbers on standard error: x9,
// r12.
fn kern_put_reg(reg: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = put(2, "x")
        mut r = put_num(2, reg)
    } else if reg == 0 {
        mut r = put(2, "rax")
    } else if reg == 1 {
        mut r = put(2, "rcx")
    } else if reg == 2 {
        mut r = put(2, "rdx")
    } else if reg == 3 {
        mut r = put(2, "rbx")
    } else if reg == 6 {
        mut r = put(2, "rsi")
    } else if reg == 7 {
        mut r = put(2, "rdi")
    } else {
        mut r = put(2, "r")
        mut r = put_num(2, reg)
    }
    mut r = 0
}

// --locals: where the whole-number locals of the function live whose
// name is the nl bytes at np (the places are those kern_places has just
// found): a line for the function, one for every register with the
// locals that share it, and one for the locals in memory.  A local that
// no line of the function names is left out.
fn kern_places_report(np: i64, nl: i64) (r: i64)
{
    let k: i64 = 0
    let p: i64 = 0
    let n: i64 = 0
    let inreg: i64 = 0
    let nmax: i64 = 0
    let first: i64 = 0
    mut nmax = kern_nreg()
    mut n = 0
    mut inreg = 0
    mut k = 0
    while k < g_kw_n {
        if __mem_load(g_kw_vec + k * 8) == 0 && __mem_load(g_kw_len + k * 8) > 0 {
            if __mem_load(g_kw_use + k * 8) > 0 || k < g_kw_np {
                mut n = n + 1
                if __mem_load(g_kw_rank + k * 8) < nmax { mut inreg = inreg + 1 }
            }
        }
        mut k = k + 1
    }
    mut r = put(2, g_in_path)
    mut r = put(2, ":")
    mut r = put_num(2, g_line)
    mut r = put(2, ": ")
    mut r = sys_write(2, g_src + np, nl)
    mut r = put(2, ": ")
    mut r = put_num(2, n)
    mut r = put(2, " locals of whole numbers, ")
    mut r = put_num(2, inreg)
    mut r = put(2, " in ")
    mut r = put_num(2, g_kw_nreg)
    mut r = put(2, " registers, ")
    mut r = put_num(2, n - inreg)
    mut r = put(2, " in memory")
    mut r = put_nl(2)
    mut p = 0
    while p <= nmax {
        // p == nmax: the locals in memory
        mut first = 1
        mut k = 0
        while k < g_kw_n {
            if __mem_load(g_kw_vec + k * 8) == 0 && __mem_load(g_kw_len + k * 8) > 0 {
                if __mem_load(g_kw_use + k * 8) > 0 || k < g_kw_np {
                    if __mem_load(g_kw_rank + k * 8) == p || (p == nmax && __mem_load(g_kw_rank + k * 8) > p) {
                        if first == 1 {
                            mut r = put(2, "    ")
                            if p < nmax {
                                mut r = kern_put_reg(kern_sreg(p))
                            } else {
                                mut r = put(2, "memory")
                            }
                            mut r = put(2, ":")
                            mut first = 0
                        }
                        mut r = put(2, " ")
                        mut r = sys_write(2, g_src + __mem_load(g_kw_ptr + k * 8), __mem_load(g_kw_len + k * 8))
                    }
                }
            }
            mut k = k + 1
        }
        if first == 0 { mut r = put_nl(2) }
        mut p = p + 1
    }
    mut r = 0
}
