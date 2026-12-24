// DFVM assembler (selfhost/dfvm_as.al): loops whose turns wait for memory.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Turns that wait for memory ===
//
// A line ".turns V STEP FLAG" beside the bounds of a loop (".loop") says
// that the turns of the loop do not depend on each other while the local
// FLAG is not 0 (dfvm/ASSEMBLY.md, "Turns that wait for memory").  Such
// a loop is often a lookup for each of many keys, and a turn spends its
// time waiting: it loads a word of a table at an address that it has
// only just computed, which the processor has not fetched yet.  The
// turns cannot overlap as the vector code of a counted loop does (their
// steps are not known), but several of them can be on their way at once,
// each waiting for its own memory.  This part writes that:
//
//     the copies of the loop (reached only from the driver)
//       the plain copy: a number of turns one after the other
//       the interleaved copy: a number of turns, g_il_w at once
//     the driver: the number of turns, and which copy takes them
//   LABEL: the loop as it is written
//
// The interleaved copy has g_il_w contexts.  A context holds one turn:
// the locals that the body changes and the memory of the turn's
// frame_new.  Such a local that has a register keeps it between two
// waits, so that the code there is that of the loop as written; at a
// wait the ones whose values are needed later (il_live) go into the
// context, and they come back when the turn goes on.  A local without
// a register lives in the context all the time.  Where the body
// loads from an address that depends on a loaded value (a wait), the
// code asks for that memory (a prefetch) and puts the context into the
// queue of that place.  The queues are served one after the other, round
// and round: every context that was in a queue when its turn came goes
// on from that place to its next wait.  So a turn goes one step in every
// round, the memory it asked for has a round of the other turns to
// arrive, and the code that runs is the same piece for one context after
// the other, which the branch prediction of the processor follows (a
// ring of contexts that each go on where they stopped would jump to
// another place every time).  A turn that ends takes the next value of
// V; with none left its context is gone.
//
//   il_read     the text of the loop: its labels, the locals it changes,
//               and by a walk over its instructions with the stack as
//               values (sums of locals, or "something") the loads that
//               wait.
//   il_layout   the context and the memory on the stack.
//   il_emit     the code: il_plain, il_inter, il_driver.
//   il_body     the lines of the body once more, through the code writer
//               of the kernels, which asks kslot_reg and il_wait_here.
//
// Which copy is faster depends on the tables: when they are in the
// caches a turn does not wait and the plain code wins, else the
// interleaved code does, by a factor of 1.5 to 3.  So the driver
// measures (--pipeline=1): it runs IL_P turns each way, some the plain
// way and as many the other way in turn (so that both get the same kind
// of work when the keys change along the loop), takes the faster for 64
// times as long as that took, and measures again, also in the middle of
// a loop of very many turns.  What it knows
// is in 8 words among the globals (IG_...), since a loop of few turns
// that is entered often must not start from nothing each time.
// --pipeline=2 always interleaves.
//
// Whatever does not fit has no copies: the loop as it is written is
// always correct.

// Give up: no copies, for the reason why (--loops prints the first one).
fn il_no(why: string) (r: i64)
{
    if g_il_ok == 1 { mut g_il_why = why }
    mut g_il_ok = 0
    mut r = 0
}

// The turns that a measurement gives each copy, the exponent of the
// turns that one of them gets in a row, the most turns between two
// readings of the clock while it measures and while it runs, and the
// fewest turns of a loop worth the driver.  IL_RUN is no power of two:
// in a loop of very many turns the measurements then begin at places
// that have nothing to do with how the keys repeat (tables and test
// traffic like periods of 256 and 4096).
const IL_P = 2048
const IL_PIECE = 9
const IL_CHUNK = 256
const IL_RUN = 10000
const IL_MIN = 8

// The fields of a value while the loop is read (a row of g_ilv; il_v
// reads one, il_vs writes it).
const IV_KIND = 0       // IVK_FORM: a constant plus locals times
                        //   constants; IVK_OTHER: something
const IV_TAINT = 1      // 1 when it depends on what a load gave
const IV_FRAME = 2      // 1 when it is an address in memory of frame_new
const IV_CONST = 3      // the constant of a form
const IV_N = 4          // the number of its locals, at most 3
const IV_SLOT = 5       // the slot, the version and the factor of the
const IV_VER = 6        //   first local; those of local i are 3 * i
const IV_FACTOR = 7     //   fields further

const IVK_FORM = 0
const IVK_OTHER = 1

fn il_v(i: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_ilv + i * 112 + f * 8)
}

fn il_vs(i: i64, f: i64, v: i64) (r: i64)
{
    __mem_store(g_ilv + i * 112 + f * 8, v)
    mut r = 0
}

// The fields of the local in slot k while the loop is read (a row of
// g_ils; il_s and il_ss).
const IS_VER = 0        // how often it has changed so far in the walk
const IS_CUR = 1        // the value plus 1 that it is now, 0: unknown
const IS_TAINT = 2      // 1 when a value that depends on a load goes
                        //   into it somewhere in the body
const IS_FRAME = 3      // 1 when an address of frame_new goes into it
const IS_WRITE = 4      // 1 when the body changes it: a turn has its own
const IS_OFF = 5        // 1 plus its place in a context, 0: not there
const IS_NEW = 6        // 1 when the body has a frame_new of it

fn il_s(k: i64, f: i64) (r: i64)
{
    mut r = __mem_load(g_ils + k * 56 + f * 8)
}

fn il_ss(k: i64, f: i64, v: i64) (r: i64)
{
    __mem_store(g_ils + k * 56 + f * 8, v)
    mut r = 0
}

// What happens to the locals along the body, one row of g_ili for each
// event in the order of the text (il_event writes them, il_live reads
// them): the kind and what it is about.
const IIK_USE = 1       // push_local: the slot
const IIK_DEF = 2       // pop_local: the slot
const IIK_BR = 3        // br: the label of the body (-1: one outside)
const IIK_BRC = 4       // br_if, br_ifz: the same
const IIK_END = 5       // the branch back: the turn ends
const IIK_LABEL = 6     // a label line: the label
const IIK_WAIT = 7      // a load that waits: its number from 1

// A context: the entries of the operand stack over a wait, then the
// locals of the turn.
const IC_STACK = 0
const IC_LOCALS = 48

// The words at the stack pointer while the copies run: the next value
// of V, the value of V behind the last turn of this run, the contexts
// that have a turn, the register of the contexts as it came, the turns
// left, the turns of this run, the clock before it, where to go behind
// it, where a turn that waits goes on (the code that takes the next
// context of the queue being served), and the contexts left in that
// queue (on aarch64 a register has them); then the queues, then the
// contexts.
const ID_NEXT = 0
const ID_LAST = 8
const ID_LIVE = 16
const ID_SAVE = 24
const ID_REM = 32
const ID_B = 40
const ID_T0 = 48
const ID_CONT = 56
const ID_CUR = 64
const ID_CNT = 72
const ID_SIZE = 80

// A queue: how many contexts have been taken from it and put into it
// since the copy began, then room for g_il_n contexts; a number in it
// is at that number modulo g_il_n.
const IQ_HEAD = 0
const IQ_TAIL = 8
const IQ_BUF = 16

// The words of a loop among the globals, which the driver keeps from
// one run of the loop to the next.
const IG_PHASE = 0      // 0: measuring, 2: running
const IG_MODE = 1       // 1: the interleaved copy is the faster one
const IG_UNTIL = 2      // running: the time to measure again
const IG_TURNS = 3      // measuring: the turns of the interleaved copy
const IG_TICKS = 4      //   so far and their time
const IG_PTURNS = 5     // and those of the plain copy
const IG_PTICKS = 6
const IG_BEGIN = 7      // when the measurement began
const IG_WORDS = 8

// --- Values ---

// A new value: a form that is the constant c, or something.
fn il_new(kind: i64, taint: i64, c: i64) (r: i64)
{
    if g_ilv_n >= 16000 {
        mut r = il_no("the loop is too long")
        mut g_ilv_n = 1
    }
    mut r = g_ilv_n
    mut g_ilv_n = g_ilv_n + 1
    __mem_store(g_ilv + r * 112, kind)
    __mem_store(g_ilv + r * 112 + 8, taint)
    __mem_store(g_ilv + r * 112 + 16, 0)
    __mem_store(g_ilv + r * 112 + 24, c)
    __mem_store(g_ilv + r * 112 + 32, 0)
    mut r = g_ilv_n - 1
}

// Something made of the values a and b (b -1: of a alone).
fn il_other(a: i64, b: i64) (r: i64)
{
    let t: i64 = 0
    let f: i64 = 0
    mut t = il_v(a, IV_TAINT)
    mut f = il_v(a, IV_FRAME)
    if b >= 0 {
        mut t = t | il_v(b, IV_TAINT)
        mut f = f | il_v(b, IV_FRAME)
    }
    mut r = il_new(IVK_OTHER, t, 0)
    __mem_store(g_ilv + r * 112 + 16, f)
    mut r = g_ilv_n - 1
}

// The local in slot k as it is now.
fn il_local(k: i64) (r: i64)
{
    mut r = il_s(k, IS_CUR) - 1
    if r < 0 {
        mut r = il_new(IVK_FORM, il_s(k, IS_TAINT), 0)
        __mem_store(g_ilv + r * 112 + 16, il_s(k, IS_FRAME))
        __mem_store(g_ilv + r * 112 + 32, 1)
        __mem_store(g_ilv + r * 112 + 40, k)
        __mem_store(g_ilv + r * 112 + 48, il_s(k, IS_VER))
        __mem_store(g_ilv + r * 112 + 56, 1)
        mut r = g_ilv_n - 1
    }
}

// The form a plus k times the form b; something when one of them is no
// form or the sum has more than 3 locals.
fn il_sum(a: i64, b: i64, k: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    let slot: i64 = 0
    let ver: i64 = 0
    let f: i64 = 0
    let at: i64 = 0
    let bad: i64 = 0
    if il_v(a, IV_KIND) != IVK_FORM || il_v(b, IV_KIND) != IVK_FORM {
        mut r = il_other(a, b)
    } else {
        mut r = il_new(IVK_FORM, il_v(a, IV_TAINT) | il_v(b, IV_TAINT), il_v(a, IV_CONST) + k * il_v(b, IV_CONST))
        __mem_store(g_ilv + r * 112 + 16, il_v(a, IV_FRAME) | il_v(b, IV_FRAME))
        mut n = 0
        mut i = 0
        while i < il_v(a, IV_N) {
            mut j = 0
            while j < 3 {
                __mem_store(g_ilv + r * 112 + 40 + n * 24 + j * 8, il_v(a, IV_SLOT + i * 3 + j))
                mut j = j + 1
            }
            mut n = n + 1
            mut i = i + 1
        }
        mut bad = 0
        mut i = 0
        while i < il_v(b, IV_N) {
            mut slot = il_v(b, IV_SLOT + i * 3)
            mut ver = il_v(b, IV_VER + i * 3)
            mut f = k * il_v(b, IV_FACTOR + i * 3)
            mut at = -1
            mut j = 0
            while j < n {
                if il_v(r, IV_SLOT + j * 3) == slot && il_v(r, IV_VER + j * 3) == ver { mut at = j }
                mut j = j + 1
            }
            if at >= 0 {
                __mem_store(g_ilv + r * 112 + 56 + at * 24, il_v(r, IV_FACTOR + at * 3) + f)
            } else if n >= 3 {
                mut bad = 1
            } else {
                __mem_store(g_ilv + r * 112 + 40 + n * 24, slot)
                __mem_store(g_ilv + r * 112 + 48 + n * 24, ver)
                __mem_store(g_ilv + r * 112 + 56 + n * 24, f)
                mut n = n + 1
            }
            mut i = i + 1
        }
        __mem_store(g_ilv + r * 112 + 32, n)
        if bad == 1 { mut r = il_other(a, b) }
    }
}

// The form a times the constant k.
fn il_times(a: i64, k: i64) (r: i64)
{
    if il_v(a, IV_KIND) != IVK_FORM {
        mut r = il_other(a, -1)
    } else {
        mut r = il_sum(il_new(IVK_FORM, 0, 0), a, k)
    }
}

// 1 when the forms a and b have the same locals with the same factors:
// they differ by a constant.
fn il_same(a: i64, b: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let hit: i64 = 0
    let fa: i64 = 0
    mut r = 0
    if il_v(a, IV_KIND) == IVK_FORM && il_v(b, IV_KIND) == IVK_FORM {
        // a local with the factor 0 is no local of the form
        mut r = 1
        mut i = 0
        while i < il_v(a, IV_N) {
            mut fa = il_v(a, IV_FACTOR + i * 3)
            mut hit = 0
            mut j = 0
            while j < il_v(b, IV_N) {
                if il_v(a, IV_SLOT + i * 3) == il_v(b, IV_SLOT + j * 3) && il_v(a, IV_VER + i * 3) == il_v(b, IV_VER + j * 3) {
                    if fa == il_v(b, IV_FACTOR + j * 3) { mut hit = 1 }
                }
                mut j = j + 1
            }
            if hit == 0 && fa != 0 { mut r = 0 }
            mut i = i + 1
        }
        mut i = 0
        while i < il_v(b, IV_N) {
            mut fa = il_v(b, IV_FACTOR + i * 3)
            mut hit = 0
            mut j = 0
            while j < il_v(a, IV_N) {
                if il_v(b, IV_SLOT + i * 3) == il_v(a, IV_SLOT + j * 3) && il_v(b, IV_VER + i * 3) == il_v(a, IV_VER + j * 3) {
                    if fa == il_v(a, IV_FACTOR + j * 3) { mut hit = 1 }
                }
                mut j = j + 1
            }
            if hit == 0 && fa != 0 { mut r = 0 }
            mut i = i + 1
        }
    }
}

// The stack of values while the loop is read.
fn il_push(v: i64) (r: i64)
{
    if g_il_sd >= 60 {
        mut r = il_no("the stack")
    } else {
        __mem_store(g_il_st + g_il_sd * 8, v)
        mut g_il_sd = g_il_sd + 1
    }
    mut r = 0
}

fn il_pop() (r: i64)
{
    if g_il_sd <= 0 {
        mut r = il_no("the stack")
        mut r = il_new(IVK_OTHER, 1, 0)
    } else {
        mut g_il_sd = g_il_sd - 1
        mut r = __mem_load(g_il_st + g_il_sd * 8)
    }
}

// --- Reading the loop ---

// One more event of the body (see IIK_...).
fn il_event(kind: i64, arg: i64) (r: i64)
{
    if g_ili_n >= 16000 {
        mut r = il_no("the loop is too long")
    } else {
        __mem_store(g_ili + g_ili_n * 16, kind)
        __mem_store(g_ili + g_ili_n * 16 + 8, arg)
        mut g_ili_n = g_ili_n + 1
    }
    mut r = 0
}

// The next word as a local of the kernel: its slot, or -1.
fn il_slot() (r: i64)
{
    mut r = -1
    if scan_word() > 0 {
        mut r = kern_weigh_find(g_kw_ptr, g_kw_len, g_kw_n)
    }
    if r < 0 {
        mut r = il_no("a local")
        mut r = -1
    }
}

// The label named by the last word among those inside the body (a row
// of g_il_lab: the name, its length, the depth of the stack there, its
// event), or -1.
fn il_inside() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let p: i64 = 0
    let same: i64 = 0
    mut r = -1
    mut i = 0
    while i < g_il_lab_n {
        if __mem_load(g_il_lab + i * 32 + 8) == g_wl {
            mut p = __mem_load(g_il_lab + i * 32)
            mut same = 1
            mut j = 0
            while j < g_wl {
                if __byte_load(g_src, p + j) != __byte_load(g_src, g_ws + j) {
                    mut same = 0
                    mut j = g_wl
                }
                mut j = j + 1
            }
            if same == 1 {
                mut r = i
                mut i = g_il_lab_n
            }
        }
        mut i = i + 1
    }
}

// The label named by the last word among those outside the loop that
// the body branches to (a row of g_il_out: the name, its length, the
// code of its way out), or -1; with add 1 it is added.
fn il_outside(add: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let p: i64 = 0
    let same: i64 = 0
    mut r = -1
    mut i = 0
    while i < g_il_out_n {
        if __mem_load(g_il_out + i * 24 + 8) == g_wl {
            mut p = __mem_load(g_il_out + i * 24)
            mut same = 1
            mut j = 0
            while j < g_wl {
                if __byte_load(g_src, p + j) != __byte_load(g_src, g_ws + j) {
                    mut same = 0
                    mut j = g_wl
                }
                mut j = j + 1
            }
            if same == 1 {
                mut r = i
                mut i = g_il_out_n
            }
        }
        mut i = i + 1
    }
    if r < 0 && add == 1 {
        if g_il_out_n >= 64 {
            mut r = il_no("too many ways out of the loop")
            mut r = -1
        } else {
            __mem_store(g_il_out + g_il_out_n * 24, g_ws)
            __mem_store(g_il_out + g_il_out_n * 24 + 8, g_wl)
            __mem_store(g_il_out + g_il_out_n * 24 + 16, 0)
            mut g_il_out_n = g_il_out_n + 1
            mut r = g_il_out_n - 1
        }
    }
}

// A branch to the label named by the last word, with the stack as it is
// behind the branch.
fn il_branch() (r: i64)
{
    let i: i64 = 0
    mut i = il_inside()
    if i < 0 {
        mut r = il_outside(1)
    } else if __mem_load(g_il_lab + i * 32 + 16) < 0 {
        __mem_store(g_il_lab + i * 32 + 16, g_il_sd)
    }
    mut r = 0
}

// A label line of the body: other code may come here, so every local
// may be another value than the one the walk has, the stack holds
// something, and no memory is known to be asked for.
fn il_label() (r: i64)
{
    let i: i64 = 0
    let d: i64 = 0
    mut i = il_inside()
    mut r = il_event(IIK_LABEL, i)
    if g_il_dead == 1 {
        mut g_il_sd = 0
        if i >= 0 {
            mut d = __mem_load(g_il_lab + i * 32 + 16)
            if d > 0 { mut g_il_sd = d }
        }
        mut g_il_dead = 0
    }
    mut d = 0
    while d < g_il_sd {
        __mem_store(g_il_st + d * 8, il_new(IVK_OTHER, 1, 0))
        mut d = d + 1
    }
    mut i = 0
    while i < g_kw_n {
        __mem_store(g_ils + i * 56, il_s(i, IS_VER) + 1)
        __mem_store(g_ils + i * 56 + 8, 0)
        mut i = i + 1
    }
    mut g_il_rec_n = 0
    mut r = 0
}

// The memory at the address a plus off has been asked for: a load near
// it need not wait (g_il_rec keeps the last 8 such addresses that are
// forms, each with its constant).
fn il_asked(a: i64, off: i64) (r: i64)
{
    let i: i64 = 0
    if il_v(a, IV_KIND) == IVK_FORM {
        if g_il_rec_n >= 8 {
            // the oldest goes
            mut i = 0
            while i < 7 {
                __mem_store(g_il_rec + i * 16, __mem_load(g_il_rec + i * 16 + 16))
                __mem_store(g_il_rec + i * 16 + 8, __mem_load(g_il_rec + i * 16 + 24))
                mut i = i + 1
            }
            mut g_il_rec_n = 7
        }
        __mem_store(g_il_rec + g_il_rec_n * 16, a)
        __mem_store(g_il_rec + g_il_rec_n * 16 + 8, il_v(a, IV_CONST) + off)
        mut g_il_rec_n = g_il_rec_n + 1
    }
    mut r = 0
}

// 1 when the load from the address a plus off waits: the address
// depends on a loaded value, it is not the turn's own memory, and the
// memory around it was not asked for just before (a form that differs
// from that address by less than 64 bytes: by a wait, or by a prefetch
// of the body).
fn il_waits(a: i64, off: i64) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    mut r = 0
    if il_v(a, IV_TAINT) == 1 && il_v(a, IV_FRAME) == 0 {
        mut r = 1
        if il_v(a, IV_KIND) == IVK_FORM {
            mut c = il_v(a, IV_CONST) + off
            mut i = 0
            while i < g_il_rec_n {
                if il_same(a, __mem_load(g_il_rec + i * 16)) == 1 {
                    mut d = c - __mem_load(g_il_rec + i * 16 + 8)
                    if d > -64 && d < 64 { mut r = 0 }
                }
                mut i = i + 1
            }
            if r == 1 {
                mut d = il_asked(a, off)
            }
        }
    }
}

// 1 for the builtins a body may call.
fn il_builtin(bid: i64) (r: i64)
{
    mut r = 0
    if bid >= BI_FADD && bid <= BI_I2F { mut r = 1 }
    if bid >= BI_FLT && bid <= BI_FEQ { mut r = 1 }
    if bid == BI_FSQRT || bid == BI_F32_ROUND || bid == BI_BOUNDS_FAIL { mut r = 1 }
    if bid >= BI_POPCOUNT && bid <= BI_CTZ { mut r = 1 }
    if bid == BI_PREFETCH { mut r = 1 }
}

// One instruction of the body, its name read (it starts at w); op is
// its opcode.
fn il_line(op: i64, w: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    let t: i64 = 0
    let done: i64 = 0
    mut done = 0
    if op == INS_PUSH_LOCAL {
        mut done = 1
        mut k = il_slot()
        if k >= 0 {
            if __mem_load(g_kw_vec + k * 8) != 0 {
                mut r = il_no("a vector")
                mut r = il_push(il_new(IVK_OTHER, 1, 0))
            } else {
                mut r = il_push(il_local(k))
                mut r = il_event(IIK_USE, k)
            }
        }
    }
    if op == INS_POP_LOCAL {
        mut done = 1
        mut k = il_slot()
        mut a = il_pop()
        if k >= 0 {
            mut r = il_event(IIK_DEF, k)
            if __mem_load(g_kw_vec + k * 8) != 0 { mut r = il_no("a vector") }
            mut r = il_ss(k, IS_WRITE, 1)
            mut r = il_ss(k, IS_VER, il_s(k, IS_VER) + 1)
            if il_v(a, IV_TAINT) == 1 && il_s(k, IS_TAINT) == 0 {
                mut r = il_ss(k, IS_TAINT, 1)
                mut g_il_again = 1
            }
            if il_v(a, IV_FRAME) == 1 && il_s(k, IS_FRAME) == 0 {
                mut r = il_ss(k, IS_FRAME, 1)
                mut g_il_again = 1
            }
            mut r = il_ss(k, IS_CUR, 0)
            if il_v(a, IV_KIND) == IVK_FORM { mut r = il_ss(k, IS_CUR, a + 1) }
        }
    }
    if op == INS_PUSH_I64 {
        mut done = 1
        mut r = il_push(il_new(IVK_FORM, 0, scan_int()))
    }
    if op == INS_PUSH_NULL {
        mut done = 1
        mut r = il_push(il_new(IVK_FORM, 0, 0))
    }
    if op == INS_PUSH_STR {
        mut done = 1
        mut g_lp = g_le
        mut r = il_push(il_new(IVK_OTHER, 0, 0))
    }
    if op == INS_I64_ADD || op == INS_I64_SUB {
        mut done = 1
        mut b = il_pop()
        mut a = il_pop()
        mut k = 1
        if op == INS_I64_SUB { mut k = -1 }
        mut r = il_push(il_sum(a, b, k))
    }
    if op == INS_I64_MUL || op == INS_I64_SHL {
        mut done = 1
        mut b = il_pop()
        mut a = il_pop()
        if op == INS_I64_MUL && il_v(a, IV_KIND) == IVK_FORM && il_v(a, IV_N) == 0 {
            mut k = a
            mut a = b
            mut b = k
        }
        if il_v(b, IV_KIND) == IVK_FORM && il_v(b, IV_N) == 0 {
            mut k = il_v(b, IV_CONST)
            if op == INS_I64_SHL { mut k = 1 << (k & 63) }
            mut r = il_push(il_times(a, k))
        } else {
            mut r = il_push(il_other(a, b))
        }
    }
    if done == 0 {
        if k_is_binary(op) == 1 || (op >= INS_I64_EQ && op <= INS_I64_LE_U) {
            mut done = 1
            mut b = il_pop()
            mut a = il_pop()
            mut r = il_push(il_other(a, b))
        }
    }
    if op == INS_I64_NEG || op == INS_I64_EQZ {
        mut done = 1
        mut a = il_pop()
        mut r = il_push(il_other(a, -1))
    }
    if op == INS_POP {
        mut done = 1
        mut a = il_pop()
    }
    if mem_type(op) >= 0 {
        mut done = 1
        mut n = 0
        if at_end() == 0 { mut n = scan_int() }
        if (op & 1) == 1 {
            mut a = il_pop()
            if il_waits(a, n) == 1 {
                if g_il_sw_n >= 1024 {
                    mut r = il_no("the loop is too long")
                } else {
                    __mem_store(g_il_sw + g_il_sw_n * 8, w)
                    mut g_il_sw_n = g_il_sw_n + 1
                    mut r = il_event(IIK_WAIT, g_il_sw_n)
                }
            }
            mut r = il_push(il_new(IVK_OTHER, 1, 0))
        } else {
            mut a = il_pop()
            mut a = il_pop()
        }
    }
    if op == INS_BR {
        mut done = 1
        mut r = scan_word()
        if pl_is_label() == 1 {
            mut g_il_part = 3
            mut r = il_event(IIK_END, 0)
        } else {
            mut r = il_branch()
            mut r = il_event(IIK_BR, il_inside())
        }
        mut g_il_dead = 1
    }
    if op == INS_BR_IF || op == INS_BR_IFZ {
        mut done = 1
        mut a = il_pop()
        mut r = scan_word()
        if pl_is_label() == 1 {
            mut r = il_no("a branch to the start of the loop")
        } else {
            mut r = il_branch()
            mut r = il_event(IIK_BRC, il_inside())
        }
    }
    if op == INS_CALL_BUILTIN {
        mut done = 1
        mut r = scan_word()
        mut k = builtin_id()
        mut n = count_operand()
        if il_builtin(k) == 0 { mut r = il_no("a builtin") }
        mut t = 0
        while n > 0 {
            mut a = il_pop()
            mut t = t | il_v(a, IV_TAINT)
            mut n = n - 1
        }
        // a prefetch of the body: that memory is asked for
        if k == BI_PREFETCH { mut r = il_asked(a, 0) }
        mut r = il_push(il_new(IVK_OTHER, t, 0))
    }
    if op == INS_FRAME_NEW {
        mut done = 1
        mut k = il_slot()
        if k >= 0 {
            if __mem_load(g_kw_vec + k * 8) != 2 { mut r = il_no("a local") }
            mut r = il_ss(k, IS_NEW, 1)
        }
        mut a = il_new(IVK_OTHER, 0, 0)
        __mem_store(g_ilv + a * 112 + 16, 1)
        mut r = il_push(a)
    }
    if done == 0 { mut r = il_no("an instruction of the body") }
    mut r = 0
}

// ".turns V STEP FLAG", its first word read.
fn il_turns_line() (r: i64)
{
    mut g_il_gw = g_ws
    mut g_il_v = il_slot()
    mut g_il_step = scan_int()
    mut g_il_flag = il_slot()
    if g_il_step != 1 && g_il_step != 2 && g_il_step != 4 && g_il_step != 8 { mut r = il_no("the step") }
    mut g_il_has = 1
    mut r = 0
}

// Read the loop from the line behind .loop to its branch back, several
// times: for its labels, then for its values until no local is found to
// depend on a load that did not before.  g_il_ok is 1 at the end when
// every line of it fits.
fn il_read() (r: i64)
{
    let part: i64 = 0
    let op: i64 = 0
    let label: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    let pass: i64 = 0
    mut g_plb_n = 0
    mut g_il_has = 0
    mut g_il_lab_n = 0
    mut g_il_out_n = 0
    mut g_il_sw_n = 0
    mut i = 0
    while i < g_kw_n * 7 {
        __mem_store(g_ils + i * 8, 0)
        mut i = i + 1
    }
    // part 0: the bounds, 1: the condition, 2: the body (its labels)
    mut part = 0
    while part < 3 && g_il_ok == 1 {
        if next_line() == 0 {
            mut r = il_no("the form of the loop")
        } else if scan_word() > 0 {
            mut w = g_ws
            mut label = 0
            if g_lp < g_le {
                if __byte_load(g_src, g_lp) == ':' { mut label = 1 }
            }
            if word_is(".line") == 1 || word_is(".file") == 1 { mut label = 2 }
            if label == 2 {
                mut g_lp = g_le
            } else if part == 0 {
                if label == 1 {
                    if pl_is_label() == 0 { mut r = il_no("the form of the loop") }
                    mut part = 1
                } else if word_is(".bound") == 1 {
                    mut g_pl_ok = 1
                    mut r = pl_bound()
                    if g_pl_ok == 0 { mut r = il_no("a bound") }
                } else if word_is(".turns") == 1 {
                    mut r = il_turns_line()
                } else {
                    mut r = il_no("the form of the loop")
                }
            } else if part == 1 {
                if label == 1 {
                    mut r = il_no("the form of the loop")
                } else {
                    mut op = mnemonic_op()
                    if op == INS_BR_IFZ {
                        mut part = 2
                        mut g_il_bpos = g_pos
                        mut g_il_bline = g_line
                    } else if op != INS_PUSH_LOCAL && op != INS_PUSH_I64 && op != INS_I64_ADD && op != INS_I64_SUB && op != INS_I64_MUL && op != INS_I64_AND {
                        if op < INS_I64_EQ || op > INS_I64_LE_U { mut r = il_no("the condition") }
                    }
                    mut g_lp = g_le
                }
            } else if label == 1 {
                if pl_is_label() == 1 || il_inside() >= 0 || g_il_lab_n >= 1024 {
                    mut r = il_no("the form of the loop")
                } else {
                    __mem_store(g_il_lab + g_il_lab_n * 32, g_ws)
                    __mem_store(g_il_lab + g_il_lab_n * 32 + 8, g_wl)
                    mut g_il_lab_n = g_il_lab_n + 1
                }
            } else if word_is("br") == 1 {
                mut r = scan_word()
                if pl_is_label() == 1 {
                    mut part = 3
                    mut g_il_epos = g_pos
                }
                mut g_lp = g_le
            } else {
                mut g_lp = g_le
            }
        }
    }
    if g_il_has == 0 { mut r = il_no("no .turns") }
    // the values
    mut g_il_again = 1
    mut pass = 0
    while g_il_again == 1 && g_il_ok == 1 {
        mut g_il_again = 0
        mut pass = pass + 1
        if pass > 6 { mut r = il_no("the form of the loop") }
        mut g_ilv_n = 0
        mut g_ili_n = 0
        mut g_il_sd = 0
        mut g_il_sw_n = 0
        mut g_il_rec_n = 0
        mut g_il_dead = 0
        mut i = 0
        while i < g_kw_n {
            __mem_store(g_ils + i * 56, 0)
            __mem_store(g_ils + i * 56 + 8, 0)
            mut i = i + 1
        }
        mut i = 0
        while i < g_il_lab_n {
            __mem_store(g_il_lab + i * 32 + 16, -1)
            mut i = i + 1
        }
        mut g_pos = g_il_bpos
        mut g_line = g_il_bline
        mut g_il_part = 2
        while g_il_part == 2 && g_il_ok == 1 {
            if next_line() == 0 {
                mut r = il_no("the form of the loop")
            } else if scan_word() > 0 {
                mut w = g_ws
                mut label = 0
                if g_lp < g_le {
                    if __byte_load(g_src, g_lp) == ':' { mut label = 1 }
                }
                if label == 1 {
                    mut r = il_label()
                    mut g_lp = g_le
                } else if __byte_load(g_src, g_ws) == '.' {
                    // the place in the source, and the hints of a loop
                    // inside this one, which stays as it is written
                    mut g_lp = g_le
                } else if word_is("local") == 1 {
                    mut g_lp = g_le
                } else {
                    mut op = mnemonic_op()
                    if op < 0 {
                        if word_is("frame_new") == 1 { mut op = INS_FRAME_NEW }
                    }
                    if op < 0 {
                        mut r = il_no("an instruction of the body")
                    } else {
                        mut r = il_line(op, w)
                    }
                    mut g_lp = g_le
                }
            }
        }
        if g_il_sd != 0 { mut r = il_no("the form of the loop") }
    }
    mut r = 0
}

// --- The locals that a turn needs behind a wait ---

// The number (from 0) of the local in slot k among those that keep
// their register in the interleaved copy: the scalar locals that the
// body changes and that have a register which is not that of the
// context.  -1 for any other local.  g_il_rl has their slots.
fn il_rbit(k: i64) (r: i64)
{
    let j: i64 = 0
    mut r = -1
    mut j = 0
    while j < g_il_rl_n {
        if __mem_load(g_il_rl + j * 8) == k { mut r = j }
        mut j = j + 1
    }
}

// g_il_live, by the number of a wait: the set of those locals (bit j
// for number j) whose values are read behind the wait before the turn
// sets them again.  Found from the events of the body: what is needed
// in front of an event is what is needed behind it, without the local
// it sets and with the local it reads; behind a branch that is what is
// needed at its label (and for a conditional one also behind it), and
// behind the end of the turn nothing.  The rows of g_ilw hold the sets
// in front of the events, which grow until nothing changes.
fn il_live() (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    let kind: i64 = 0
    let arg: i64 = 0
    let out: i64 = 0
    let need: i64 = 0
    let again: i64 = 0
    let t: i64 = 0
    // the locals that keep their register, and where each label is
    mut g_il_rl_n = 0
    mut k = 0
    while k < g_kw_n {
        if il_s(k, IS_WRITE) == 1 && __mem_load(g_kw_vec + k * 8) == 0 {
            mut t = kern_sreg(__mem_load(g_kw_rank + k * 8))
            if t >= 0 && t != il_creg() && g_il_rl_n < 60 {
                __mem_store(g_il_rl + g_il_rl_n * 8, k)
                mut g_il_rl_n = g_il_rl_n + 1
            }
        }
        mut k = k + 1
    }
    mut i = 0
    while i < g_ili_n {
        __mem_store(g_ilw + i * 8, 0)
        if __mem_load(g_ili + i * 16) == IIK_LABEL {
            mut k = __mem_load(g_ili + i * 16 + 8)
            if k >= 0 { __mem_store(g_il_lab + k * 32 + 24, i) }
        }
        mut i = i + 1
    }
    mut again = 1
    while again == 1 {
        mut again = 0
        mut i = g_ili_n - 1
        while i >= 0 {
            mut kind = __mem_load(g_ili + i * 16)
            mut arg = __mem_load(g_ili + i * 16 + 8)
            mut out = 0
            if kind != IIK_BR && kind != IIK_END && i + 1 < g_ili_n {
                mut out = __mem_load(g_ilw + i * 8 + 8)
            }
            if (kind == IIK_BR || kind == IIK_BRC) && arg >= 0 {
                mut out = out | __mem_load(g_ilw + __mem_load(g_il_lab + arg * 32 + 24) * 8)
            }
            mut need = out
            if kind == IIK_USE || kind == IIK_DEF {
                mut k = il_rbit(arg)
                if k >= 0 {
                    if kind == IIK_USE {
                        mut need = out | (1 << k)
                    } else {
                        mut need = out & (-1 ^ (1 << k))
                    }
                }
            }
            if need != __mem_load(g_ilw + i * 8) {
                __mem_store(g_ilw + i * 8, need)
                mut again = 1
            }
            mut i = i - 1
        }
    }
    mut i = 0
    while i < g_ili_n {
        if __mem_load(g_ili + i * 16) == IIK_WAIT {
            __mem_store(g_il_lv + __mem_load(g_ili + i * 16 + 8) * 8, __mem_load(g_ilw + i * 8))
        }
        mut i = i + 1
    }
    mut r = 0
}

// The locals of the set `set` (il_live) go into the context (load 0),
// or come back from it (load 1).
fn il_locals(load: i64, set: i64) (r: i64)
{
    let j: i64 = 0
    let k: i64 = 0
    mut j = 0
    while j < g_il_rl_n {
        if ((set >> j) & 1) == 1 {
            mut k = __mem_load(g_il_rl + j * 8)
            mut r = il_mem(load, kern_sreg(__mem_load(g_kw_rank + k * 8)), il_creg(), il_s(k, IS_OFF) - 1)
        }
        mut j = j + 1
    }
    mut r = 0
}

// --- The contexts ---

// The exponent k of the step 2^k.
fn il_log2(v: i64) (r: i64)
{
    mut r = 0
    if v == 2 { mut r = 1 }
    if v == 4 { mut r = 2 }
    if v == 8 { mut r = 3 }
}

// The place of queue k from the stack pointer: queue 0 is that of the
// contexts that start, queue k that of wait k.
fn il_q(k: i64) (r: i64)
{
    mut r = ID_SIZE + k * (IQ_BUF + 8 * g_il_n)
}

// The memory for g_il_n contexts: the queues, then the contexts at
// g_il_cbase.
fn il_room() (r: i64)
{
    mut g_il_cbase = (il_q(g_il_sw_n + 1) + 63) & -64
    mut g_il_area = g_il_cbase + g_il_n * g_il_ctx
    mut r = 0
}

// What the loop needs beyond its form, and the places in a context: 8
// bytes for every local the body changes, then the memory of every
// frame_new.  g_il_ctx is the size of a context, g_il_n the number of
// contexts, g_il_area the bytes taken from the stack.
fn il_layout() (r: i64)
{
    let i: i64 = 0
    let at: i64 = 0
    let n: i64 = 0
    if g_il_sw_n == 0 { mut r = il_no("no load that waits") }
    if g_plb_n == 0 { mut r = il_no("the form of the loop") }
    if g_il_ok == 1 {
        if il_s(g_il_v, IS_WRITE) == 0 { mut r = il_no("the step") }
        if il_s(g_il_flag, IS_WRITE) == 1 { mut r = il_no("a limit that changes") }
        mut i = 0
        while i < g_plb_n {
            if pl_bd(i, PB_LOCAL) != g_il_v { mut r = il_no("a bound") }
            if il_s(pl_bd(i, PB_LIMIT), IS_WRITE) == 1 { mut r = il_no("a limit that changes") }
            mut i = i + 1
        }
    }
    mut at = IC_LOCALS
    mut n = 0
    mut i = 0
    while i < g_kw_n {
        if il_s(i, IS_WRITE) == 1 {
            mut r = il_ss(i, IS_OFF, at + 1)
            mut at = at + 8
            mut n = n + 1
        }
        mut i = i + 1
    }
    mut at = (at + 31) & -32
    mut i = 0
    while i < g_kw_n {
        if il_s(i, IS_NEW) == 1 {
            mut r = il_ss(i, IS_OFF, at + 1)
            mut at = at + __mem_load(g_kw_blk + i * 8)
        }
        mut i = i + 1
    }
    if n > 240 { mut r = il_no("too many locals") }
    if g_il_sw_n > 60 { mut r = il_no("too many loads that wait") }
    mut g_il_ctx = (at + 63) & -64
    mut g_il_n = g_il_w
    mut r = il_room()
    // the locals of the frame are read from the stack pointer, which is
    // that much lower in the copies
    while g_il_n > 4 && g_il_area + 128 + 32 * g_kw_n > 32000 {
        mut g_il_n = g_il_n / 2
        mut r = il_room()
    }
    if g_il_area + 128 + 32 * g_kw_n > 32000 { mut r = il_no("too much memory of its own") }
    mut g_il_g = il_words()
    if g_il_g < 0 { mut r = il_no("too many loops") }
    if g_il_ok == 1 { mut r = il_live() }
    mut r = 0
}

// --- The code ---
//
// Between the turns the operand stacks are empty, so their registers are
// free.  il_r(0) to il_r(5) are six of them (x0 to x5; rax, rcx, rdx,
// rsi, rdi, r8), il_t() is the scratch register that is free at every
// instruction (x16; r11), and il_creg() has the context: x6, which the
// code of a kernel does not use (x7 counts the contexts left in the
// queue being served), or r15, the register of the local used least,
// which lives in memory meanwhile.

fn il_r(i: i64) (r: i64)
{
    mut r = i
    if g_isa == ISA_X86_64 {
        if i >= 3 { mut r = i + 3 }
    }
}

fn il_t() (r: i64)
{
    mut r = 16
    if g_isa == ISA_X86_64 { mut r = 11 }
}

fn il_creg() (r: i64)
{
    mut r = 6
    if g_isa == ISA_X86_64 { mut r = 15 }
}

// The register of the stack pointer as the base of an address.
fn il_sp() (r: i64)
{
    mut r = 31
    if g_isa == ISA_X86_64 { mut r = 4 }
}

// reg = the 8 bytes at base + off (load 1), or the other way (load 0).
fn il_mem(load: i64, reg: i64, base: i64, off: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        if load == 1 {
            mut r = a64(0xF9400000 | ((off / 8) << 10) | (base << 5) | reg)
        } else {
            mut r = a64(0xF9000000 | ((off / 8) << 10) | (base << 5) | reg)
        }
    } else if load == 1 {
        mut r = x64_k_rm(0, 1, 1, 0x8B, reg, base, off)
    } else {
        mut r = x64_k_rm(0, 1, 1, 0x89, reg, base, off)
    }
    mut r = 0
}

// The same for word i of the loop among the globals.
fn il_glob(load: i64, reg: i64, i: i64) (r: i64)
{
    let off: i64 = 0
    mut off = (g_il_g + i) * 8
    if g_isa == ISA_AARCH64 {
        if off < 32760 {
            mut r = il_mem(load, reg, 19, off)
        } else {
            // mov x8, #off ; ldr (str) x<reg>, [x19, x8]
            mut r = a64_imm(8, off)
            if load == 1 {
                mut r = a64(0xF8686A60 | reg)
            } else {
                mut r = a64(0xF8286A60 | reg)
            }
        }
    } else {
        mut r = il_mem(load, reg, 3, off)
    }
    mut r = 0
}

// Word i among the globals = the constant c (through il_r(2)).
fn il_glob_imm(i: i64, c: i64) (r: i64)
{
    mut r = pe_imm(il_r(2), c)
    mut r = il_glob(0, il_r(2), i)
}

// reg = the clock: a counter that all processors of the machine share
// (cntvct_el0; the time stamp counter, which takes rax and rdx).
fn il_now(reg: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64(0xD53BE040 | reg)
    } else {
        // rdtsc ; shl rdx, 32 ; or rax, rdx
        mut r = xb(2, 0x0F31)
        mut r = xb(4, 0x48C1E220)
        mut r = xb(3, 0x4809D0)
        mut r = x64_k_mov(reg, 0)
    }
    mut r = 0
}

// The stack pointer goes down by the memory of the copies (down 1), or
// up again.
fn il_stack(down: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        if down == 1 {
            mut r = a64(0xD10003FF | ((g_il_area & 4095) << 10))
            mut r = a64(0xD14003FF | ((g_il_area >> 12) << 10))
        } else {
            mut r = a64(0x910003FF | ((g_il_area & 4095) << 10))
            mut r = a64(0x914003FF | ((g_il_area >> 12) << 10))
        }
    } else if down == 1 {
        mut r = xb(3, 0x4881EC)
        mut r = code32(g_il_area)
    } else {
        mut r = xb(3, 0x4881C4)
        mut r = code32(g_il_area)
    }
    mut r = 0
}

// d = base + off, where base may be the stack pointer.
fn il_lea(d: i64, base: i64, off: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // add x<d>, x<base>, #low ; add x<d>, x<d>, #high, lsl #12
        mut r = a64(0x91000000 | ((off & 4095) << 10) | (base << 5) | d)
        if off >= 4096 {
            mut r = a64(0x91400000 | ((off >> 12) << 10) | (d << 5) | d)
        }
    } else {
        mut r = x64_k_rm(0, 1, 1, 0x8D, d, base, off)
    }
    mut r = 0
}

// The scalar local in slot k = register reg, where it lives outside the
// interleaved copy.
fn il_set(k: i64, reg: i64) (r: i64)
{
    let h: i64 = 0
    mut h = kern_sreg(__mem_load(g_kw_rank + k * 8))
    if h >= 0 {
        mut r = pe_mov(h, reg)
    } else if g_isa == ISA_AARCH64 {
        mut r = il_mem(0, reg, 31, kslot_off(k))
    } else {
        mut r = il_mem(0, reg, 5, x64_kslot_off(k))
    }
    mut r = 0
}

// reg = the address of the code at target, or (il_adr_ahead) of code
// further on: il_adr_land makes it the code that comes next.
fn il_adr(reg: i64, target: i64) (r: i64)
{
    let d: i64 = 0
    if g_isa == ISA_AARCH64 {
        mut d = target - g_code_pos
        mut r = a64(0x10000000 | ((d & 3) << 29) | (((d >> 2) & 524287) << 5) | reg)
    } else {
        // lea reg, [rip + rel32]
        mut r = x64_k_rex(1, reg, 0, 0, 0)
        mut r = code8(0x8D)
        mut r = code8(((reg & 7) << 3) | 5)
        mut r = x64_rel32(target)
    }
    mut r = 0
}

fn il_adr_ahead(reg: i64) (r: i64)
{
    mut r = il_adr(reg, g_code_pos)
    mut r = g_code_pos - 4
}

fn il_adr_land(at: i64) (r: i64)
{
    let d: i64 = 0
    if g_emit == 1 {
        if g_isa == ISA_AARCH64 {
            mut d = g_code_pos - at
            mut r = a64_word_put(at, (a64_word_at(at) & 0x9F00001F) | ((d & 3) << 29) | (((d >> 2) & 524287) << 5))
        } else {
            mut r = a64_word_put(at, g_code_pos - (at + 4))
        }
    }
    mut r = 0
}

// Go on at the address in the 8 bytes at base + off.
fn il_jump_mem(base: i64, off: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        // ldr x16, [x<base>, #off] ; br x16
        mut r = il_mem(1, 16, base, off)
        mut r = a64(0xD61F0200)
    } else {
        // jmp [base + off]
        mut r = x64_k_rm(0, 0, 1, 0xFF, 4, base, off)
    }
    mut r = 0
}

// Go on at the code offset target, however far it is.
fn il_jump(target: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_branch(0x14000000, target)
    } else {
        mut r = x64_k_jmp(target)
    }
    mut r = 0
}

// To target when register a is 0 (zero 1) or is not (zero 0).
fn il_if_zero(a: i64, zero: i64, target: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_k_cmp(a, 0, 1)
    } else {
        mut r = x64_k_cmp(a, 0, 1)
    }
    mut r = pe_branch(1 - zero, target)
}

// The same to a place further on (for pe_land).
fn il_if_zero_ahead(a: i64, zero: i64) (r: i64)
{
    mut r = il_if_zero(a, zero, g_code_pos)
    mut r = g_code_pos - 4
}

// d = d * b
fn il_mul(d: i64, b: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64(0x9B007C00 | (b << 16) | (d << 5) | d)
    } else {
        mut r = x64_k_rr(0, 1, 2, 0x0FAF, d, b)
    }
    mut r = 0
}

// d = 1 when the flags say condition c (k_cond), else 0.
fn il_cset(d: i64, c: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_k_cset(d, c)
    } else {
        mut r = x64_k_cset(d, c)
    }
    mut r = 0
}

// cmp a, b
fn il_cmp(a: i64, b: i64) (r: i64)
{
    if g_isa == ISA_AARCH64 {
        mut r = a64_k_cmp(a, b, 0)
    } else {
        mut r = x64_k_cmp(a, b, 0)
    }
    mut r = 0
}

// --- What the code writer of the kernels asks ---

// The register of the scalar local in slot in the interleaved copy,
// where reg is its register in the function: the same, but none for the
// local whose register has the context there.  (A local that the body
// changes and that has no register lives in the context: il_mbase.)
fn il_reg(slot: i64, reg: i64) (r: i64)
{
    mut r = reg
    if reg == il_creg() { mut r = -1 }
}

// Where a scalar local that has no register lives: the register of the
// base and the offset.
fn il_mbase(slot: i64) (r: i64)
{
    mut r = 31
    if g_isa == ISA_X86_64 { mut r = 5 }
    if g_il_mode == 2 {
        if il_s(slot, IS_WRITE) == 1 {
            mut r = il_creg()
        } else if __mem_load(g_loc_kr + (g_loc_base + slot) * 8) == il_creg() {
            mut r = il_sp()
        }
    }
}

fn il_moff(slot: i64) (r: i64)
{
    if g_isa == ISA_X86_64 {
        mut r = x64_kslot_off(slot)
    } else {
        mut r = kslot_off(slot)
    }
    if g_il_mode == 2 {
        if il_s(slot, IS_WRITE) == 1 {
            mut r = il_s(slot, IS_OFF) - 1
        } else if __mem_load(g_loc_kr + (g_loc_base + slot) * 8) == il_creg() {
            mut r = ID_SAVE
        }
    }
}

// The number of the wait of the load that is being written (its name
// starts at g_il_ws): 1 for the first one of the body, and 0 for a load
// that does not wait.
fn il_wait_here() (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if g_il_mode == 2 {
        mut i = 0
        while i < g_il_sw_n {
            if __mem_load(g_il_sw + i * 8) == g_il_ws {
                mut r = i + 1
                mut i = g_il_sw_n
            }
            mut i = i + 1
        }
    }
}

// The context goes to the end of queue k.
fn il_enqueue(k: i64) (r: i64)
{
    let q: i64 = 0
    let n: i64 = 0
    mut q = il_q(k)
    mut n = il_log2w()
    if g_isa == ISA_AARCH64 {
        // ldr x16, [sp, #tail] ; and x17, x16, #(n - 1) ;
        // add x17, sp, x17, lsl #3 ; str x6, [x17, #buf] ;
        // add x16, x16, #1 ; str x16, [sp, #tail]
        mut r = il_mem(1, 16, 31, q + IQ_TAIL)
        mut r = a64(0x92400211 | ((n - 1) << 10))
        mut r = a64(0x8B316FF1)
        mut r = il_mem(0, 6, 17, q + IQ_BUF)
        mut r = a64(0x91000610)
        mut r = il_mem(0, 16, 31, q + IQ_TAIL)
    } else {
        // mov r11, [rsp + tail] ; inc qword [rsp + tail] ;
        // and r11d, n - 1 ; mov [rsp + r11 * 8 + buf], r15
        mut r = il_mem(1, 11, 4, q + IQ_TAIL)
        mut r = x64_k_rm(0, 1, 1, 0xFF, 0, 4, q + IQ_TAIL)
        mut r = x64_k_rr(0, 0, 1, 0x83, 4, 11)
        mut r = code8(g_il_n - 1)
        mut r = xb(4, 0x4E89BCDC)
        mut r = code32(q + IQ_BUF)
    }
    mut r = 0
}

// The exponent of the number of contexts, a power of two.
fn il_log2w() (r: i64)
{
    let v: i64 = 0
    mut r = 0
    mut v = g_il_n
    while v > 1 {
        mut v = v / 2
        mut r = r + 1
    }
}

// The code that serves queue k: it counts the contexts that are in the
// queue now, and takes one after the other; a turn that waits comes back
// to the place where the next one is taken (ID_CUR).  With none left the
// queue behind this one is served: the branch to it is made to end at
// the next il_serve, or by il_inter behind the last one (g_il_pend).
// The code that follows this runs with the context taken.
fn il_serve(k: i64) (r: i64)
{
    let q: i64 = 0
    let n: i64 = 0
    let at: i64 = 0
    mut q = il_q(k)
    mut n = il_log2w()
    if g_il_pend >= 0 { mut r = pe_land(g_il_pend) }
    if g_isa == ISA_AARCH64 {
        // ldr x16, [sp, #tail] ; ldr x17, [sp, #head] ; sub x7, x16, x17
        mut r = il_mem(1, 16, 31, q + IQ_TAIL)
        mut r = il_mem(1, 17, 31, q + IQ_HEAD)
        mut r = a64(0xCB110207)
        mut at = il_adr_ahead(16)
        mut r = il_mem(0, 16, 31, ID_CUR)
        mut r = il_adr_land(at)
        // cbz x7, the next queue ; sub x7, x7, #1
        mut r = a64_k_cbr(0xB4000000, g_code_pos, 7)
        mut g_il_pend = g_code_pos - 4
        mut r = a64(0xD10004E7)
        // ldr x16, [sp, #head] ; and x17, x16, #(n - 1) ;
        // add x17, sp, x17, lsl #3 ; ldr x6, [x17, #buf] ;
        // add x16, x16, #1 ; str x16, [sp, #head]
        mut r = il_mem(1, 16, 31, q + IQ_HEAD)
        mut r = a64(0x92400211 | ((n - 1) << 10))
        mut r = a64(0x8B316FF1)
        mut r = il_mem(1, 6, 17, q + IQ_BUF)
        mut r = a64(0x91000610)
        mut r = il_mem(0, 16, 31, q + IQ_HEAD)
    } else {
        // mov r11, [rsp + tail] ; sub r11, [rsp + head] ;
        // mov [rsp + count], r11
        mut r = il_mem(1, 11, 4, q + IQ_TAIL)
        mut r = x64_k_rm(0, 1, 1, 0x2B, 11, 4, q + IQ_HEAD)
        mut r = il_mem(0, 11, 4, ID_CNT)
        mut at = il_adr_ahead(11)
        mut r = il_mem(0, 11, 4, ID_CUR)
        mut r = il_adr_land(at)
        // cmp qword [rsp + count], 0 ; je the next queue ;
        // dec qword [rsp + count]
        mut r = x64_k_rm(0, 1, 1, 0x83, 7, 4, ID_CNT)
        mut r = code8(0)
        mut r = x64_k_jcc(0, g_code_pos)
        mut g_il_pend = g_code_pos - 4
        mut r = x64_k_rm(0, 1, 1, 0xFF, 1, 4, ID_CNT)
        // mov r11, [rsp + head] ; inc qword [rsp + head] ;
        // and r11d, n - 1 ; mov r15, [rsp + r11 * 8 + buf]
        mut r = il_mem(1, 11, 4, q + IQ_HEAD)
        mut r = x64_k_rm(0, 1, 1, 0xFF, 0, 4, q + IQ_HEAD)
        mut r = x64_k_rr(0, 0, 1, 0x83, 4, 11)
        mut r = code8(g_il_n - 1)
        mut r = xb(4, 0x4E8BBCDC)
        mut r = code32(q + IQ_BUF)
    }
    mut r = 0
}

// Wait k: the address on top of the stack, plus the offset in g_a, will
// be loaded from.  The memory there is asked for, the entries of the
// stack that are in their own registers and the locals of the turn
// that are needed later go into the context, the context goes into
// queue k, and the next context of the queue being served goes on.
// Then the code that serves queue k, behind which they come back.  An
// entry that is a constant or a local of the function in a register
// needs no place: it is the same for every turn.
fn il_wait(k: i64) (r: i64)
{
    let d: i64 = 0
    let a: i64 = 0
    let c: i64 = 0
    let al: i64 = 0
    let j: i64 = 0
    mut c = il_creg()
    mut r = ks_flags()
    // an entry that is a local of the turn in its register becomes a
    // value of its own: the register may be another turn's behind the
    // wait
    mut d = 0
    while d < g_kd {
        mut al = __mem_load(g_ks_al + d * 8)
        if al >= 0 {
            mut j = 0
            while j < g_il_rl_n {
                if kern_sreg(__mem_load(g_kw_rank + __mem_load(g_il_rl + j * 8) * 8)) == al {
                    mut al = ks_own(d)
                    mut j = g_il_rl_n
                }
                mut j = j + 1
            }
        }
        mut d = d + 1
    }
    mut a = ks_reg(g_kd - 1)
    if g_isa == ISA_AARCH64 {
        if g_a >= 0 && g_a <= 32760 && (g_a & 7) == 0 {
            // prfm pldl1keep, [x<a>, #off]
            mut r = a64(0xF9800000 | ((g_a / 8) << 10) | (a << 5))
        } else if g_a >= -256 && g_a <= 255 {
            // prfum pldl1keep, [x<a>, #off]
            mut r = a64(0xF8800000 | ((g_a & 511) << 12) | (a << 5))
        } else {
            // mov x8, #off ; add x8, x<a>, x8 ; prfm pldl1keep, [x8]
            mut r = a64_imm(8, g_a)
            mut r = a64(0x8B080008 | (a << 5))
            mut r = a64(0xF9800100)
        }
    } else {
        // prefetcht0 [a + off]
        mut r = x64_k_rm(0, 0, 2, 0x0F18, 1, a, g_a)
    }
    mut d = 0
    while d < g_kd {
        if __mem_load(g_ks_al + d * 8) < 0 && __mem_load(g_ks_ck + d * 8) == 0 {
            mut r = il_mem(0, kern_treg(d), c, IC_STACK + d * 8)
        }
        mut d = d + 1
    }
    mut r = il_locals(0, __mem_load(g_il_lv + k * 8))
    mut r = il_enqueue(k)
    mut r = il_jump_mem(il_sp(), ID_CUR)
    mut r = il_serve(k)
    mut r = il_locals(1, __mem_load(g_il_lv + k * 8))
    mut d = 0
    while d < g_kd {
        if __mem_load(g_ks_al + d * 8) < 0 && __mem_load(g_ks_ck + d * 8) == 0 {
            mut r = il_mem(1, kern_treg(d), c, IC_STACK + d * 8)
        }
        mut d = d + 1
    }
    mut r = 0
}

// The code offset of the label named by the last word, for a branch of
// a copy: a label of the body is the copy's own, a label outside is
// reached through its way out, and the label of the loop itself is the
// end of the turn (g_il_back; il_back writes it).
fn il_target() (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if pl_is_label() == 1 {
        mut g_il_back = 1
    } else if il_inside() >= 0 {
        mut i = sym_find(3, g_il_scope, g_ws, g_wl)
        if i >= 0 { mut r = __mem_load(g_sym_val + i * 8) }
    } else {
        mut i = il_outside(0)
        if i >= 0 {
            mut r = __mem_load(g_il_out + i * 24 + 16)
        } else if g_emit == 1 {
            mut r = fail_word("unknown label")
            mut r = 0
        }
    }
}

// The branch back at the end of the body of a copy.  The plain copy
// takes the next turn while V is below the value behind its last turn,
// then it goes on where the driver said; in the interleaved copy the
// context takes its next turn (g_il_start).
fn il_back() (r: i64)
{
    let v: i64 = 0
    mut g_il_back = 0
    mut r = ks_sync(g_kd)
    if g_il_mode == 1 {
        mut v = pe_slot(g_il_v, il_r(0))
        mut r = il_mem(1, il_r(1), il_sp(), ID_LAST)
        mut r = il_cmp(v, il_r(1))
        mut r = pe_branch(11, g_il_start)
        mut r = il_jump_mem(il_sp(), ID_CONT)
    } else {
        mut r = il_jump(g_il_start)
    }
    mut g_kprev = 1
    mut g_il_stop = 1
    mut r = 0
}

// The lines of the body once more, as the copy `mode` (1 plain, 2
// interleaved): g_il_mode is what the code writer goes by.
fn il_body(mode: i64) (r: i64)
{
    mut g_il_mode = mode
    mut g_il_scope = 1000000 + g_il_count * 2 + mode
    mut g_kd = 0
    mut g_kvd = 0
    mut g_kprev = 0
    mut r = ks_forget()
    mut g_pos = g_il_bpos
    mut g_line = g_il_bline
    mut g_il_stop = 0
    mut g_il_back = 0
    while g_il_stop == 0 {
        if next_line() == 0 {
            mut g_il_stop = 1
        } else if scan_word() > 0 {
            mut r = do_line()
        }
    }
    mut g_il_mode = 0
    mut g_kd = 0
    mut g_kvd = 0
    mut r = ks_forget()
    mut r = 0
}

// The ways out of a copy, one for every label outside the loop that the
// body branches to (a check that failed: the program ends there).  The
// code at such a label reads locals where they live in the loop as
// written, so the interleaved copy brings those of its turn that live
// in the context there first; both give the stack its memory back.
fn il_ways_out(mode: i64) (r: i64)
{
    let j: i64 = 0
    let k: i64 = 0
    let h: i64 = 0
    let c: i64 = 0
    let last: i64 = 0
    let i: i64 = 0
    mut c = il_creg()
    mut j = 0
    while j < g_il_out_n {
        __mem_store(g_il_out + j * 24 + 16, g_code_pos)
        if mode == 2 {
            // the local in the register of the context comes last
            mut last = -1
            mut k = 0
            while k < g_kw_n {
                if il_s(k, IS_WRITE) == 1 {
                    // (one with a register of its own is there already)
                    mut h = kern_sreg(__mem_load(g_kw_rank + k * 8))
                    if h == c {
                        mut last = k
                    } else if h < 0 {
                        mut r = il_mem(1, il_t(), c, il_s(k, IS_OFF) - 1)
                        mut r = il_set(k, il_t())
                    }
                }
                mut k = k + 1
            }
            if last >= 0 {
                mut r = il_mem(1, c, c, il_s(last, IS_OFF) - 1)
            } else if g_il_cslot >= 0 {
                mut r = il_mem(1, c, il_sp(), ID_SAVE)
            }
        }
        mut r = il_stack(0)
        mut i = sym_find(3, g_scope, __mem_load(g_il_out + j * 24), __mem_load(g_il_out + j * 24 + 8))
        mut k = g_code_pos
        if i >= 0 { mut k = __mem_load(g_sym_val + i * 8) }
        mut r = il_jump(k)
        mut j = j + 1
    }
    mut r = 0
}

// The plain copy: the turns one after the other, as the loop is
// written, but a number of them.  Its entry is g_il_plain.
fn il_plain() (r: i64)
{
    mut r = il_ways_out(1)
    mut g_il_plain = g_code_pos
    mut g_il_start = g_code_pos
    mut r = il_body(1)
}

// The interleaved copy.  Its entry is g_il_inter.
fn il_inter() (r: i64)
{
    let c: i64 = 0
    let k: i64 = 0
    let head: i64 = 0
    let retire: i64 = 0
    let done: i64 = 0
    let first: i64 = 0
    let v: i64 = 0
    mut c = il_creg()
    mut r = il_ways_out(2)
    mut g_il_inter = g_code_pos
    // the register of the contexts is kept when it is a local that the
    // body does not change
    if g_il_cslot >= 0 { mut r = il_mem(0, c, il_sp(), ID_SAVE) }
    mut v = pe_slot(g_il_v, il_r(1))
    mut r = il_mem(0, v, il_sp(), ID_NEXT)
    mut r = pe_imm(il_r(3), g_il_n)
    mut r = il_mem(0, il_r(3), il_sp(), ID_LIVE)
    // the queues of the waits are empty, and queue 0 has every context
    mut r = pe_imm(il_r(0), 0)
    mut k = 0
    while k <= g_il_sw_n {
        mut r = il_mem(0, il_r(0), il_sp(), il_q(k) + IQ_HEAD)
        if k > 0 { mut r = il_mem(0, il_r(0), il_sp(), il_q(k) + IQ_TAIL) }
        mut k = k + 1
    }
    mut r = il_mem(0, il_r(3), il_sp(), il_q(0) + IQ_TAIL)
    mut r = il_lea(il_r(0), il_sp(), g_il_cbase)
    mut r = il_lea(il_r(1), il_sp(), il_q(0) + IQ_BUF)
    mut head = g_code_pos
    mut r = il_mem(0, il_r(0), il_r(1), 0)
    mut r = pe_addi(il_r(0), il_r(0), g_il_ctx)
    mut r = pe_addi(il_r(1), il_r(1), 8)
    mut r = pe_addi(il_r(3), il_r(3), -1)
    mut r = il_if_zero(il_r(3), 0, head)
    // a round: queue 0, then the queue of every wait as the body comes
    // to it, then (behind the body) queue 0 again
    mut first = g_code_pos
    mut g_il_pend = -1
    mut r = il_serve(0)
    // a context takes the next turn: V for it, when one is left
    mut g_il_start = g_code_pos
    mut r = il_mem(1, il_r(0), il_sp(), ID_NEXT)
    mut r = il_mem(1, il_r(1), il_sp(), ID_LAST)
    mut r = il_cmp(il_r(0), il_r(1))
    mut retire = pe_ahead(10)
    mut r = pe_addi(il_r(1), il_r(0), g_il_step)
    mut r = il_mem(0, il_r(1), il_sp(), ID_NEXT)
    // V of the turn: in its register, or in the context
    mut v = kern_sreg(__mem_load(g_kw_rank + g_il_v * 8))
    if v >= 0 && v != c {
        mut r = pe_mov(v, il_r(0))
    } else {
        mut r = il_mem(0, il_r(0), c, il_s(g_il_v, IS_OFF) - 1)
    }
    mut r = il_body(2)
    // behind the last queue the round starts again
    if g_il_pend >= 0 { mut r = pe_land(g_il_pend) }
    mut r = il_jump(first)
    // no turn is left: the context is gone, and the next one of the
    // queue being served goes on; the last one to go ends the copy
    mut r = pe_land(retire)
    mut r = il_mem(1, il_r(0), il_sp(), ID_LIVE)
    mut r = pe_addi(il_r(0), il_r(0), -1)
    mut r = il_mem(0, il_r(0), il_sp(), ID_LIVE)
    mut done = il_if_zero_ahead(il_r(0), 1)
    mut r = il_jump_mem(il_sp(), ID_CUR)
    mut r = pe_land(done)
    mut r = il_mem(1, il_r(0), il_sp(), ID_LAST)
    if g_il_cslot >= 0 { mut r = il_mem(1, c, il_sp(), ID_SAVE) }
    mut r = il_set(g_il_v, il_r(0))
    mut r = il_jump_mem(il_sp(), ID_CONT)
}

// The driver runs the copy at the code offset entry for the turns in
// register b, and goes on behind this code.
fn il_run(entry: i64, b: i64) (r: i64)
{
    let v: i64 = 0
    let at: i64 = 0
    mut v = pe_slot(g_il_v, il_r(1))
    mut r = pe_add(il_r(2), v, b, il_log2(g_il_step))
    mut r = il_mem(0, il_r(2), il_sp(), ID_LAST)
    mut at = il_adr_ahead(il_t())
    mut r = il_mem(0, il_t(), il_sp(), ID_CONT)
    mut r = il_jump(entry)
    mut r = il_adr_land(at)
}

// The driver: the code that the lines before the loop run into.  orig is
// the code offset of the loop as it is written.
fn il_driver(orig: i64) (r: i64)
{
    let t: i64 = 0
    let a: i64 = 0
    let slow: i64 = 0
    let slow2: i64 = 0
    let slow3: i64 = 0
    let loopd: i64 = 0
    let exit: i64 = 0
    let exit2: i64 = 0
    let measure: i64 = 0
    let run: i64 = 0
    let runil: i64 = 0
    let mil: i64 = 0
    let first: i64 = 0
    let last: i64 = 0
    let plain: i64 = 0
    mut t = il_t()
    // not when the flag is 0, and not for a few turns
    mut a = pe_slot(g_il_flag, t)
    mut r = il_if_zero(a, 1, orig)
    mut r = pl_sls(g_il_v, PS_STEP, g_il_step)
    mut r = pl_turns(orig, t, il_r(0), il_r(1), il_r(2))
    if g_pl_lvl >= 2 {
        // one turn is the loop as written
        mut r = il_if_zero(t, 1, orig)
        mut r = il_stack(1)
        mut g_il_spoff = g_il_area
        mut r = pe_addi(il_r(3), t, 1)
        mut r = il_run(g_il_inter, il_r(3))
    } else {
        if g_isa == ISA_AARCH64 {
            mut r = a64_k_cmp(t, IL_MIN - 1, 1)
        } else {
            mut r = x64_k_cmp(t, IL_MIN - 1, 1)
        }
        mut r = pe_branch(3, orig)
        // running the plain way, and not yet time to measure: the loop
        // as written, with no more than this before it
        mut r = il_glob(1, il_r(3), IG_PHASE)
        if g_isa == ISA_AARCH64 {
            mut r = a64_k_cmp(il_r(3), 2, 1)
        } else {
            mut r = x64_k_cmp(il_r(3), 2, 1)
        }
        mut slow = pe_ahead(1)
        mut r = il_glob(1, il_r(3), IG_MODE)
        mut slow2 = il_if_zero_ahead(il_r(3), 0)
        // (more than IL_RUN turns go in pieces, with the clock between)
        mut r = pe_imm(il_r(3), IL_RUN)
        mut r = il_cmp(t, il_r(3))
        mut slow3 = pe_ahead(2)
        // (the clock takes il_r(0) and il_r(2) on x86-64; the turns are
        // in the scratch register)
        mut r = il_now(il_r(0))
        mut r = il_glob(1, il_r(3), IG_UNTIL)
        mut r = il_cmp(il_r(0), il_r(3))
        mut r = pe_branch(3, orig)
        mut r = pe_land(slow)
        mut r = pe_land(slow2)
        mut r = pe_land(slow3)
        mut r = il_stack(1)
        mut g_il_spoff = g_il_area
        mut r = pe_addi(il_r(3), t, 1)
        mut r = il_mem(0, il_r(3), il_sp(), ID_REM)
        // the turns that are left, by what the loop knows
        mut loopd = g_code_pos
        mut r = il_mem(1, il_r(3), il_sp(), ID_REM)
        mut exit = il_if_zero_ahead(il_r(3), 1)
        mut r = il_glob(1, il_r(4), IG_PHASE)
        if g_isa == ISA_AARCH64 {
            mut r = a64_k_cmp(il_r(4), 2, 1)
        } else {
            mut r = x64_k_cmp(il_r(4), 2, 1)
        }
        mut measure = pe_ahead(1)
        // running: the faster way, until it is time to measure again
        mut r = il_now(il_r(0))
        mut r = il_glob(1, il_r(1), IG_UNTIL)
        mut r = il_cmp(il_r(0), il_r(1))
        mut run = pe_ahead(3)
        mut r = il_glob_imm(IG_PHASE, 0)
        mut r = il_glob_imm(IG_TURNS, 0)
        mut r = il_glob_imm(IG_TICKS, 0)
        mut r = il_glob_imm(IG_PTURNS, 0)
        mut r = il_glob_imm(IG_PTICKS, 0)
        mut r = il_jump(loopd)
        mut r = pe_land(run)
        mut r = il_glob(1, il_r(4), IG_MODE)
        mut r = pe_imm(il_r(5), IL_RUN)
        mut r = il_cmp(il_r(3), il_r(5))
        mut last = pe_ahead(9)
        // IL_RUN turns of them, and then the clock again
        mut r = pe_sub(il_r(3), il_r(5))
        mut r = il_mem(0, il_r(3), il_sp(), ID_REM)
        mut plain = il_if_zero_ahead(il_r(4), 1)
        mut r = il_run(g_il_inter, il_r(5))
        mut r = il_jump(loopd)
        mut r = pe_land(plain)
        mut r = il_run(g_il_plain, il_r(5))
        mut r = il_jump(loopd)
        // no more than IL_RUN are left; the plain way: the loop as
        // written takes them
        mut r = pe_land(last)
        mut exit2 = il_if_zero_ahead(il_r(4), 1)
        mut r = pe_imm(il_r(2), 0)
        mut r = il_mem(0, il_r(2), il_sp(), ID_REM)
        mut r = il_run(g_il_inter, il_r(3))
        mut r = il_jump(loopd)
        // measuring: some turns between two readings of the clock
        mut r = pe_land(measure)
        mut r = pe_imm(il_r(5), IL_CHUNK)
        mut r = pe_min(il_r(5), il_r(3), 1)
        mut r = pe_sub(il_r(3), il_r(5))
        mut r = il_mem(0, il_r(3), il_sp(), ID_REM)
        mut r = il_mem(0, il_r(5), il_sp(), ID_B)
        mut r = il_now(il_r(0))
        mut r = il_mem(0, il_r(0), il_sp(), ID_T0)
        mut r = il_glob(1, il_r(1), IG_PTURNS)
        mut r = il_glob(1, il_r(3), IG_TURNS)
        // the first turns of a measurement: it begins now
        mut r = pe_add(il_r(4), il_r(1), il_r(3), 0)
        mut first = il_if_zero_ahead(il_r(4), 0)
        mut r = il_glob(0, il_r(0), IG_BEGIN)
        mut r = pe_land(first)
        // the plain way while it has had no more pieces of 2^IL_PIECE
        // turns than the other: the two take turns, so that both see the
        // same kind of work, and each for long enough in a row that the
        // processor has learned its branches
        mut r = pe_shift(il_r(4), il_r(3), -IL_PIECE)
        mut r = pe_shift(il_r(2), il_r(1), -IL_PIECE)
        mut r = il_cmp(il_r(4), il_r(2))
        mut mil = pe_ahead(3)
        mut r = il_run(g_il_plain, il_r(5))
        mut r = il_now(il_r(0))
        mut r = il_mem(1, il_r(1), il_sp(), ID_T0)
        mut r = pe_sub(il_r(0), il_r(1))
        mut r = il_glob(1, il_r(1), IG_PTICKS)
        mut r = pe_add(il_r(1), il_r(1), il_r(0), 0)
        mut r = il_glob(0, il_r(1), IG_PTICKS)
        mut r = il_glob(1, il_r(1), IG_PTURNS)
        mut r = il_mem(1, il_r(3), il_sp(), ID_B)
        mut r = pe_add(il_r(1), il_r(1), il_r(3), 0)
        mut r = il_glob(0, il_r(1), IG_PTURNS)
        mut r = il_jump(loopd)
        mut r = pe_land(mil)
        mut r = il_run(g_il_inter, il_r(5))
        mut r = il_now(il_r(0))
        mut r = il_mem(1, il_r(1), il_sp(), ID_T0)
        mut r = pe_sub(il_r(0), il_r(1))
        mut r = il_glob(1, il_r(1), IG_TICKS)
        mut r = pe_add(il_r(1), il_r(1), il_r(0), 0)
        mut r = il_glob(0, il_r(1), IG_TICKS)
        mut r = il_glob(1, il_r(2), IG_TURNS)
        mut r = il_mem(1, il_r(3), il_sp(), ID_B)
        mut r = pe_add(il_r(2), il_r(2), il_r(3), 0)
        mut r = il_glob(0, il_r(2), IG_TURNS)
        if g_isa == ISA_AARCH64 {
            mut r = a64_k_cmp(il_r(2), IL_P, 1)
        } else {
            mut r = x64_k_cmp(il_r(2), IL_P, 1)
        }
        mut r = pe_branch(3, loopd)
        // enough turns of both (the plain way was first each time).
        // interleaved is faster when its time for as many turns is less:
        // its ticks times the plain turns below the plain ticks times its
        // turns
        mut r = il_glob(1, il_r(3), IG_PTURNS)
        mut r = il_glob(1, il_r(4), IG_PTICKS)
        mut r = il_mul(il_r(1), il_r(3))
        mut r = il_mul(il_r(4), il_r(2))
        mut r = il_cmp(il_r(1), il_r(4))
        mut r = il_cset(il_r(5), 3)
        mut r = il_glob(0, il_r(5), IG_MODE)
        // it runs that way for 64 times as long as both took
        mut r = il_now(il_r(0))
        mut r = il_glob(1, il_r(1), IG_BEGIN)
        mut r = pe_mov(il_r(3), il_r(0))
        mut r = pe_sub(il_r(3), il_r(1))
        mut r = pe_shift(il_r(3), il_r(3), 6)
        mut r = pe_add(il_r(3), il_r(3), il_r(0), 0)
        mut r = il_glob(0, il_r(3), IG_UNTIL)
        mut r = il_glob_imm(IG_PHASE, 2)
        mut r = il_jump(loopd)
        mut r = pe_land(exit)
        mut r = pe_land(exit2)
    }
    mut r = il_stack(0)
    mut g_il_spoff = 0
    mut r = 0
}

// The locals that the lines of the loop declare get their slots now, in
// the order of those lines: the copies come before them.  do_line leaves
// out the declarations up to g_il_done.
fn il_declare(from: i64, line: i64) (r: i64)
{
    mut g_pos = from
    mut g_line = line
    while g_pos < g_il_epos {
        if next_line() == 0 {
            mut g_pos = g_il_epos
        } else if scan_word() > 0 {
            if word_is("local") == 1 { mut r = do_slot_decl(3) }
        }
    }
    mut g_il_done = g_il_epos
    mut r = 0
}

// The words of the loop among the globals: those that phase 0 kept for
// the .turns line at g_il_gw (-1: it kept none).
fn il_words() (r: i64)
{
    let i: i64 = 0
    mut r = -1
    mut i = 0
    while i < g_il_gl_n {
        if __mem_load(g_il_gl + i * 16) == g_il_gw { mut r = __mem_load(g_il_gl + i * 16 + 8) }
        mut i = i + 1
    }
}

// ".turns V STEP FLAG" in phase 0: 8 words among the globals for the
// loop, all 0.
fn il_reserve() (r: i64)
{
    let i: i64 = 0
    if g_il_gl_n < 4096 && g_glob_n + IG_WORDS <= 65536 {
        __mem_store(g_il_gl + g_il_gl_n * 16, g_ws)
        __mem_store(g_il_gl + g_il_gl_n * 16 + 8, g_glob_n)
        mut g_il_gl_n = g_il_gl_n + 1
        mut i = 0
        while i < IG_WORDS {
            __mem_store(g_glob_val + g_glob_n * 8, 0)
            mut g_glob_n = g_glob_n + 1
            mut i = i + 1
        }
    }
    mut r = 0
}

// The copies and the driver in front of the loop at the label of the
// .loop line that is being read.  from and line are where its lines
// start, orig is the code offset of the loop as written.
fn il_emit(from: i64, line: i64, orig: i64) (r: i64)
{
    let over: i64 = 0
    let k: i64 = 0
    let lt: i64 = 0
    mut lt = g_lt_line
    mut r = il_declare(from, line)
    // the local that lives in the register of the contexts, when the
    // body does not change it
    mut g_il_cslot = -1
    mut k = 0
    while k < g_kw_n {
        if __mem_load(g_kw_vec + k * 8) == 0 {
            if kern_sreg(__mem_load(g_kw_rank + k * 8)) == il_creg() && il_s(k, IS_WRITE) == 0 { mut g_il_cslot = k }
        }
        mut k = k + 1
    }
    mut over = pe_ahead(14)
    mut g_il_spoff = g_il_area
    if g_pl_lvl == 1 { mut r = il_plain() }
    mut r = il_inter()
    mut g_il_spoff = 0
    mut r = pe_land(over)
    mut r = il_driver(orig)
    mut g_il_count = g_il_count + 1
    mut g_kd = 0
    mut g_kvd = 0
    mut g_kprev = 0
    mut r = ks_forget()
    mut g_prev_op = 0
    mut g_lt_line = lt
    mut r = lt_row()
    mut r = 0
}

// --loops: what became of the loop, on standard error.
fn il_report() (r: i64)
{
    mut r = put(2, g_in_path)
    mut r = put(2, ":")
    mut r = put_num(2, g_line)
    if g_il_ok == 0 {
        mut r = put(2, ": loop as written: ")
        mut r = put(2, g_il_why)
    } else {
        mut r = put(2, ": turns interleaved, ")
        mut r = put_num(2, g_il_n)
        mut r = put(2, " at once, ")
        mut r = put_num(2, g_il_sw_n)
        if g_il_sw_n == 1 {
            mut r = put(2, " load that waits")
        } else {
            mut r = put(2, " loads that wait")
        }
        if g_pl_lvl == 1 { mut r = put(2, ", when that is measured to be faster") }
    }
    mut r = put_nl(2)
}

// ".turns V STEP FLAG": read by il_read; here only its words are
// checked (in phase 0 its words among the globals are kept).
fn do_turns() (r: i64)
{
    if g_kern == 0 { mut r = fail(".turns belongs in a .kernel") }
    if scan_word() > 0 {
        if local_find() < 0 { mut r = fail_word("unknown local") }
    } else {
        mut r = fail("expected a local")
    }
    mut r = scan_int()
    if g_num_ok == 0 { mut r = fail("expected the step") }
    if scan_word() > 0 {
        if local_find() < 0 { mut r = fail_word("unknown local") }
    } else {
        mut r = fail("expected a local")
    }
    mut r = 0
}
