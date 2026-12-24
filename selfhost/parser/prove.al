// alang self-hosting compiler (selfhost/parser.al): the proof obligations of contracts (--emit-vc).
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Proof obligations (--emit-vc) ===
//
// parser --emit-vc prog.al prog.smt2 writes what the contracts of the
// program claim as questions to an SMT solver, in SMT-LIB 2: for every
// claim the solver is asked whether the program can get to its place with
// the claim false.  When it answers unsat, it cannot: the claim is proved.
// tools/verify/alang-verify runs a solver on the file and says which
// claims are proved (SYNTAX.md, "Contracts").
//
// The claims, each with its file and line:
//   - an ensures at every way out of its function, an assert, an
//     invariant before the first turn of its while and after each turn;
//   - the requires of a function at every call of it;
//   - an index inside its slice, the ends of a part of a slice, and a
//     divisor that is not 0.
// A function that has a contract (a requires, an ensures, an invariant or
// an assert) gets all of them; every other function only the requires of
// the functions it calls.
//
// The program is followed forward, path by path, as it runs (symbolic
// execution).  A whole number is a bit-vector of 64 bits that the solver
// computes as the machine does: + - * wrap around, / and % cut toward 0, a
// value is cut to the width of its place; a bool is a Bool.  Every value
// gets a name of its own, (define-fun |t!N| () SORT TERM), so that no term
// grows.  A slice is two numbers, its address and its length; its elements
// lie in an array from addresses to values, one array for each type of
// element (memory seen as two types at once is not followed).  What the
// prover does not follow is a value that it does not know and that may be
// anything: a float, a string, a struct, what lies behind an address, a
// global, the result of a function without an ensures.  A call may change
// memory, so the arrays are not known behind it, except that a builtin
// that only reads (__byte_load, println, ...) changes nothing.  A call of a
// function with contracts is its contracts: its requires is a claim, its
// ensures holds behind the call.  A loop is cut at its head: what its body
// may change is not known there, but for its invariants, which hold, and
// for a for over a range, whose variable is at least its start.  A claim
// that is proved holds in every run, within these limits; one that is not
// proved may still hold, and may need an invariant or an ensures more.

let g_vc_buf: i64 = 0       // the text, its length, its room
let g_vc_pos: i64 = 0
let g_vc_cap: i64 = 0
let g_vc_mem: i64 = 0       // the names and terms: a chunk and its free part
let g_vc_mem_at: i64 = 0
let g_vc_mem_end: i64 = 0
let g_vc_t: i64 = 0         // the number of the last name |t!N|
let g_vc_obs: i64 = 0       // how many claims
let g_vc_fname: string = 0  // the function being followed
let g_vc_fnode: i64 = 0
let g_vc_rets: i64 = 0      // its results
let g_vc_ens: i64 = 0       // its contracts, for the ensures at its ways out
let g_vc_kern: i64 = 0      // 1 in a kernel fn: && and || compute both sides
let g_vc_full: i64 = 0      // 1: all claims, 0: the requires of calls only
let g_vc_quiet: i64 = 0     // above 0: no claims (a contract of a callee)
let g_vc_args: string = 0   // what get-value shows of a counterexample
let g_vc_pc: string = 0     // the path: a name of a Bool, "true" or "false"
// The variables: name (its slot), sort (1 a number, 2 a bool, 3 a slice),
// value (the address of a slice), the length of a slice, type.
let g_vc_vn: i64 = 0
let g_vc_vs: i64 = 0
let g_vc_vt: i64 = 0
let g_vc_vl: i64 = 0
let g_vc_vy: i64 = 0
let g_vc_n: i64 = 0
// The arrays of the elements, 32 kinds (vc_class): the name of each now,
// 0 for the one at the start of the function, 1 for one that is not
// known; and the names of those at the start.
let g_vc_heap: i64 = 0
let g_vc_heap0: i64 = 0
let g_vc_len: string = 0    // the length of the slice that vc_expr gave
let g_vc_brk: i64 = 0       // the states at the breaks and continues of
let g_vc_cont: i64 = 0      //   the loop being followed (lists)
let g_vc_rs: i64 = 0        // the results of a call: two words each
let g_vc_eff: i64 = 0       // what a loop changes (vc_eff): names, how
let g_vc_effn: i64 = 0      //   many, and 1 when it may change memory
let g_vc_effh: i64 = 0
let g_vc_args_n: i64 = 0
let g_emit_vc: i64 = 0      // 1 with --emit-vc
// The claims, by number: the node of the check that each one is (an
// index, a part, a division, a contract), its line, and what it says;
// after --proofs=FILE (vc_answers) the answer of the solver: 1 proved, 2
// does not hold, 3 not answered; the values of a counterexample.
let g_vc_cn: i64 = 0
let g_vc_cl: i64 = 0
let g_vc_cw: i64 = 0
let g_vc_cs: i64 = 0
let g_vc_cx: i64 = 0
let g_vc_proofs: string = 0 // --proofs=FILE
let g_vc_verify: i64 = 0    // --verify: 1, or the solver of --verify=PATH
let g_vc_timeout: i64 = 10  // --timeout=S: the seconds of the solver for a
                            //   claim
let g_vc_cf: i64 = 0        // by claim: the function it is in
let g_vc_strict: i64 = 0    // --strict-proofs: a claim not proved is an error
let g_vc_on: i64 = 0        // 1 when the checks of proved claims are left out
let g_vc_res: i64 = 0       // by node: 1 a claim of it is proved, 2 one is not
let g_vc_cnt: i64 = 0       // by node: how many claims (requires at calls)
let g_vc_dec: string = 0    // the decreases of the function at its start, 0
let g_vc_decn: i64 = 0      //   without; its contract
let g_vc_vague: i64 = 0     // how many operations on floats, strings and
                            //   structs gave values that are not known
let g_vc_cv: i64 = 0        // 1: the next claim reads such a value
let g_vc_cvs: i64 = 0       // by claim: 1 when it reads one (vc_answers
                            //   takes sat for "not proved" there)

// --- the text ---------------------------------------------------------------

fn vc_ch(c: i64) (r: i64)
{
    let nb: i64 = 0
    let i: i64 = 0
    if g_vc_pos + 8 >= g_vc_cap {
        mut nb = malloc(g_vc_cap * 2)
        while i < g_vc_pos {
            __mem_store(nb + i, __mem_load(g_vc_buf + i))
            mut i = i + 8
        }
        mut g_vc_buf = nb
        mut g_vc_cap = g_vc_cap * 2
    }
    __byte_store(g_vc_buf, g_vc_pos, c)
    mut g_vc_pos = g_vc_pos + 1
    mut r = 0
}

fn vc_s(s: string) (r: i64)
{
    let i: i64 = 0
    while __byte_load(s, i) != 0 {
        mut r = vc_ch(__byte_load(s, i))
        mut i = i + 1
    }
    mut r = 0
}

// A string of the echo of a claim: a " is written twice.
fn vc_s_quoted(s: string) (r: i64)
{
    let i: i64 = 0
    while __byte_load(s, i) != 0 {
        if __byte_load(s, i) == '"' { mut r = vc_ch('"') }
        mut r = vc_ch(__byte_load(s, i))
        mut i = i + 1
    }
    mut r = 0
}

// n bytes that stay to the end, all 0 (a string of up to n - 1 bytes)
fn vc_alloc(n: i64) (r: i64)
{
    if g_vc_mem_at + n + 16 > g_vc_mem_end {
        mut g_vc_mem = malloc(1048576)
        mut g_vc_mem_at = g_vc_mem
        mut g_vc_mem_end = g_vc_mem + 1048576
    }
    mut r = g_vc_mem_at
    mut g_vc_mem_at = g_vc_mem_at + ((n + 8) & (0 - 8))
}

fn vc_cat(a: string, b: string) (r: string)
{
    let n: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    while __byte_load(a, n) != 0 { mut n = n + 1 }
    while __byte_load(b, m) != 0 { mut m = m + 1 }
    mut r = vc_alloc(n + m + 1)
    while i < n {
        __byte_store(r, i, __byte_load(a, i))
        mut i = i + 1
    }
    mut i = 0
    while i < m {
        __byte_store(r, n + i, __byte_load(b, i))
        mut i = i + 1
    }
}

fn vc_cat3(a: string, b: string, c: string) (r: string)
{
    mut r = vc_cat(vc_cat(a, b), c)
}

// The digits of n (n >= 0).
fn vc_dec(n: i64) (r: string)
{
    let i: i64 = 0
    let k: i64 = 0
    mut r = vc_alloc(24)
    mut k = n
    mut i = 1
    while k >= 10 {
        mut k = k / 10
        mut i = i + 1
    }
    mut k = n
    while i > 0 {
        mut i = i - 1
        __byte_store(r, i, 48 + k % 10)
        mut k = k / 10
    }
}

// The 64 bits of v: #x and 16 hex digits.
fn vc_lit(v: i64) (r: string)
{
    let i: i64 = 0
    let d: i64 = 0
    mut r = vc_alloc(24)
    __byte_store(r, 0, '#')
    __byte_store(r, 1, 'x')
    while i < 16 {
        mut d = (v >> ((15 - i) * 4)) & 15
        if d < 10 {
            __byte_store(r, 2 + i, 48 + d)
        } else {
            __byte_store(r, 2 + i, 87 + d)
        }
        mut i = i + 1
    }
}

fn vc_sort(s: i64) (r: string)
{
    mut r = "(_ BitVec 64)"
    if s == 2 { mut r = "Bool" }
    if s == 4 { mut r = "(Array (_ BitVec 64) (_ BitVec 64))" }
}

// A new name |t!N|.
fn vc_tname() (r: string)
{
    mut g_vc_t = g_vc_t + 1
    mut r = vc_cat3("|t!", vc_dec(g_vc_t), "|")
}

// (define-fun NAME () SORT (OP A B C)), with the operands that are not
// 0; gives NAME.  With no operand at all OP is the whole term.
fn vc_def(s: i64, op: string, a: string, b: string, c: string) (r: string)
{
    let e: i64 = 0
    mut r = vc_tname()
    mut e = vc_s("(define-fun ")
    mut e = vc_s(r)
    mut e = vc_s(" () ")
    mut e = vc_s(vc_sort(s))
    mut e = vc_ch(' ')
    if a != 0 { mut e = vc_ch('(') }
    mut e = vc_s(op)
    if a != 0 {
        mut e = vc_ch(' ')
        mut e = vc_s(a)
    }
    if b != 0 {
        mut e = vc_ch(' ')
        mut e = vc_s(b)
    }
    if c != 0 {
        mut e = vc_ch(' ')
        mut e = vc_s(c)
    }
    if a != 0 { mut e = vc_ch(')') }
    mut e = vc_s(")\n")
}

// A value of the sort s that is not known: a new constant.
fn vc_decl(s: i64) (r: string)
{
    let e: i64 = 0
    mut r = vc_tname()
    mut e = vc_s("(declare-const ")
    mut e = vc_s(r)
    mut e = vc_ch(' ')
    mut e = vc_s(vc_sort(s))
    mut e = vc_s(")\n")
}

fn vc_is(t: string, w: string) (r: i64)
{
    mut r = 0
    if t != 0 { mut r = my_str_eq(t, w) }
}

fn vc_and(a: string, b: string) (r: string)
{
    mut r = 0
    if vc_is(a, "false") + vc_is(b, "false") > 0 { mut r = "false" }
    if r == 0 {
        if vc_is(a, "true") == 1 { mut r = b }
    }
    if r == 0 {
        if vc_is(b, "true") == 1 { mut r = a }
    }
    if r == 0 { mut r = vc_def(2, "and", a, b, 0) }
}

fn vc_or(a: string, b: string) (r: string)
{
    mut r = 0
    if vc_is(a, "true") + vc_is(b, "true") > 0 { mut r = "true" }
    if r == 0 {
        if vc_is(a, "false") == 1 { mut r = b }
    }
    if r == 0 {
        if vc_is(b, "false") == 1 { mut r = a }
    }
    if r == 0 { mut r = vc_def(2, "or", a, b, 0) }
}

fn vc_not(a: string) (r: string)
{
    mut r = 0
    if vc_is(a, "true") == 1 { mut r = "false" }
    if vc_is(a, "false") == 1 { mut r = "true" }
    if r == 0 { mut r = vc_def(2, "not", a, 0, 0) }
}

// c ? a : b of the sort s.
fn vc_ite(s: i64, c: string, a: string, b: string) (r: string)
{
    mut r = 0
    if my_str_eq(a, b) == 1 { mut r = a }
    if r == 0 {
        if vc_is(c, "true") == 1 { mut r = a }
    }
    if r == 0 {
        if vc_is(c, "false") == 1 { mut r = b }
    }
    if r == 0 { mut r = vc_def(s, "ite", c, a, b) }
}

// The path holds t from here on.
fn vc_assume(t: string) (r: i64)
{
    mut g_vc_pc = vc_and(g_vc_pc, t)
    mut r = 0
}

// The value v cut to the whole number type t: its low bits, extended by
// the sign or by zeros as a load of the type does.
fn vc_cut(v: string, t: i64) (r: string)
{
    let bits: i64 = 0
    let x: string = 0
    mut r = v
    mut bits = ty_bits(t)
    if ty_is_int(t) == 1 && bits < 64 {
        mut x = vc_cat3(vc_cat3("((_ extract ", vc_dec(bits - 1), " 0) "), v, ")")
        if ty_unsigned(t) == 1 {
            mut r = vc_def(1, vc_cat3("(_ zero_extend ", vc_dec(64 - bits), ")"), x, 0, 0)
        } else {
            mut r = vc_def(1, vc_cat3("(_ sign_extend ", vc_dec(64 - bits), ")"), x, 0, 0)
        }
    }
}

// The claim t (a Bool) of line: the solver is asked whether the path can
// get here with t false.  what and more say which claim it is; always is
// 1 for a claim that a function without contracts makes too.
fn vc_claim(t: string, line: i64, what: string, more: string, always: i64, nd: i64) (r: i64)
{
    let e: i64 = 0
    let f: string = 0
    let w: string = 0
    let v: i64 = 0
    mut r = 0
    mut v = g_vc_cv
    mut g_vc_cv = 0
    if g_vc_quiet == 0 && (g_vc_full == 1 || always == 1) {
        if vc_is(g_vc_pc, "false") == 0 && vc_is(t, "true") == 0 {
            // what it says; in a copy of a generic function, which copy;
            // a claim on values that the prover does not follow (a float,
            // a string) is not proved when the solver finds it false
            mut w = what
            if more != 0 { mut w = vc_cat(w, more) }
            if vc_is_copy(g_vc_fname) == 1 { mut w = vc_cat3(w, ", in ", g_vc_fname) }
            if v == 1 { mut w = vc_cat(w, " (on values it does not follow)") }
            if g_vc_obs < 65536 {
                __mem_store(g_vc_cn + g_vc_obs * 8, nd)
                __mem_store(g_vc_cl + g_vc_obs * 8, line)
                __mem_store(g_vc_cw + g_vc_obs * 8, w)
                __mem_store(g_vc_cvs + g_vc_obs * 8, v)
                __mem_store(g_vc_cf + g_vc_obs * 8, g_vc_fnode)
            } else {
                mut r = compile_error("more than 65536 claims for the prover", 0)
            }
            mut g_vc_obs = g_vc_obs + 1
            mut f = file_of(line)
            if f == 0 { mut f = "?" }
            mut e = vc_s("(push 1)\n(assert ")
            mut e = vc_s(g_vc_pc)
            mut e = vc_s(")\n(assert (not ")
            mut e = vc_s(t)
            mut e = vc_s("))\n(echo \"")
            mut e = vc_s_quoted(f)
            mut e = vc_ch(':')
            mut e = vc_s(vc_dec(line_of(line)))
            mut e = vc_s(": ")
            mut e = vc_s_quoted(w)
            mut e = vc_s("\")\n(check-sat)\n")
            if g_vc_args_n > 0 {
                mut e = vc_s("(get-value (")
                mut e = vc_s(g_vc_args)
                mut e = vc_s("))\n")
            }
            mut e = vc_s("(pop 1)\n")
        }
    }
}

// 1 when the function name is a copy of a generic function, NAME<T1,T2>
// (=== Generics ===).
fn vc_is_copy(name: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    while __byte_load(name, i) != 0 && r == 0 {
        if __byte_load(name, i) == '<' { mut r = 1 }
        mut i = i + 1
    }
}

// --- variables, memory, states ----------------------------------------------

// The sort of a value of type t: 1 a number, 2 a bool, 3 a slice.
fn vc_sort_of(t: i64) (r: i64)
{
    mut r = 1
    if t == TY_BOOL { mut r = 2 }
    if code_is_slice(t) == 1 { mut r = 3 }
}

// A value of type t that is not known (a slice: its length in g_vc_len).
fn vc_unknown(t: i64) (r: string)
{
    let s: i64 = 0
    mut s = vc_sort_of(t)
    if s == 2 {
        mut r = vc_decl(2)
    } else {
        mut r = vc_decl(1)
        if s == 3 { mut g_vc_len = vc_decl(1) }
        if s == 1 { mut r = vc_cut(r, t) }
    }
}

// The value 0 of type t.
fn vc_zero(t: i64) (r: string)
{
    mut r = "#x0000000000000000"
    if vc_sort_of(t) == 2 { mut r = "false" }
    mut g_vc_len = "#x0000000000000000"
}

// The number of the variable name, -1 for none.
fn vc_var(name: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0 - 1
    mut i = g_vc_n - 1
    while i >= 0 {
        if my_str_eq(__mem_load(g_vc_vn + i * 8), name) == 1 {
            mut r = i
            mut i = 0
        }
        mut i = i - 1
    }
}

// The variable name of type t has the value v (a slice: and the length n).
fn vc_set(name: string, t: i64, v: string, n: string) (r: i64)
{
    let i: i64 = 0
    mut i = vc_var(name)
    if i < 0 {
        if g_vc_n >= 8192 {
            mut r = compile_error("too many variables for --emit-vc in the function", g_vc_fname)
            mut i = 8191
        } else {
            mut i = g_vc_n
            mut g_vc_n = g_vc_n + 1
        }
        __mem_store(g_vc_vn + i * 8, name)
    }
    __mem_store(g_vc_vs + i * 8, vc_sort_of(t))
    __mem_store(g_vc_vt + i * 8, v)
    __mem_store(g_vc_vl + i * 8, n)
    __mem_store(g_vc_vy + i * 8, t)
    mut r = i
}

// The kind of array of the elements of the slice type c: 1 to 8 for the
// whole numbers (the type of the element), 0 for the others, whose
// elements are not followed.
fn vc_class(c: i64) (r: i64)
{
    mut r = 0
    if c >= 17 && c <= 24 { mut r = c - 16 }
}

// The array of the kind k as it is now.
fn vc_heap_entry(k: i64) (r: string)
{
    let e: i64 = 0
    mut r = __mem_load(g_vc_heap0 + k * 8)
    if r == 0 {
        mut r = vc_cat3(vc_cat("|", g_vc_fname), ":mem", vc_cat(vc_dec(k), "|"))
        mut e = vc_s("(declare-const ")
        mut e = vc_s(r)
        mut e = vc_ch(' ')
        mut e = vc_s(vc_sort(4))
        mut e = vc_s(")\n")
        __mem_store(g_vc_heap0 + k * 8, r)
    }
}

fn vc_heap_now(k: i64) (r: string)
{
    let h: i64 = 0
    mut h = __mem_load(g_vc_heap + k * 8)
    if h == 0 {
        mut r = vc_heap_entry(k)
    } else if h == 1 {
        mut r = vc_decl(4)
        __mem_store(g_vc_heap + k * 8, r)
    } else {
        mut r = h
    }
}

// A call or a store whose memory is not followed: no array is known.
fn vc_havoc() (r: i64)
{
    let k: i64 = 0
    while k < 32 {
        __mem_store(g_vc_heap + k * 8, 1)
        mut k = k + 1
    }
    mut r = 0
}

// The address of the element i of the slice at p of type c.
fn vc_addr(c: i64, p: string, i: string) (r: string)
{
    mut r = vc_def(1, "bvadd", p, vc_def(1, "bvmul", i, vc_lit(slice_elem_size(c)), 0), 0)
}

// The element i of the slice at p of type c.
fn vc_elem(c: i64, p: string, i: string, t: i64) (r: string)
{
    let k: i64 = 0
    mut k = vc_class(c)
    if k == 0 {
        mut r = vc_unknown(t)
    } else {
        mut r = vc_cut(vc_def(1, "select", vc_heap_now(k), vc_addr(c, p, i), 0), ty_of(c))
    }
}

// The state: the path, the arrays and the variables, copied.
fn vc_save() (r: i64)
{
    let i: i64 = 0
    let q: i64 = 0
    mut r = vc_alloc(8 * (34 + g_vc_n * 5))
    __mem_store(r, g_vc_n)
    __mem_store(r + 8, g_vc_pc)
    while i < 32 {
        __mem_store(r + 16 + i * 8, __mem_load(g_vc_heap + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_vc_n {
        mut q = r + 272 + i * 40
        __mem_store(q, __mem_load(g_vc_vn + i * 8))
        __mem_store(q + 8, __mem_load(g_vc_vs + i * 8))
        __mem_store(q + 16, __mem_load(g_vc_vt + i * 8))
        __mem_store(q + 24, __mem_load(g_vc_vl + i * 8))
        __mem_store(q + 32, __mem_load(g_vc_vy + i * 8))
        mut i = i + 1
    }
}

fn vc_load(s: i64) (r: i64)
{
    let i: i64 = 0
    let q: i64 = 0
    mut g_vc_n = __mem_load(s)
    mut g_vc_pc = __mem_load(s + 8)
    while i < 32 {
        __mem_store(g_vc_heap + i * 8, __mem_load(s + 16 + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_vc_n {
        mut q = s + 272 + i * 40
        __mem_store(g_vc_vn + i * 8, __mem_load(q))
        __mem_store(g_vc_vs + i * 8, __mem_load(q + 8))
        __mem_store(g_vc_vt + i * 8, __mem_load(q + 16))
        __mem_store(g_vc_vl + i * 8, __mem_load(q + 24))
        __mem_store(g_vc_vy + i * 8, __mem_load(q + 32))
        mut i = i + 1
    }
    mut r = 0
}

// The name of the array h of the kind k (0 the one at the start).
fn vc_heap_name(h: i64, k: i64) (r: string)
{
    mut r = h
    if h == 0 { mut r = vc_heap_entry(k) }
}

// The state after the paths of the states a and b, which do not meet: the
// path a or b, and of each variable that both have the value of the path
// that was taken.  A variable of one of them only is gone (it was declared
// in a block that has ended).
fn vc_join(a: i64, b: i64) (r: i64)
{
    let pa: string = 0
    let pb: string = 0
    let i: i64 = 0
    let j: i64 = 0
    let m: i64 = 0
    let nb: i64 = 0
    let q: i64 = 0
    let found: i64 = 0
    let s: i64 = 0
    let k: i64 = 0
    let ha: i64 = 0
    let hb: i64 = 0
    let h: i64 = 0
    mut pa = __mem_load(a + 8)
    mut pb = __mem_load(b + 8)
    mut r = 0
    if vc_is(pa, "false") == 1 {
        mut r = vc_load(b)
    } else if vc_is(pb, "false") == 1 {
        mut r = vc_load(a)
    } else {
        mut r = vc_load(a)
        mut nb = __mem_load(b)
        mut m = 0
        while i < g_vc_n {
            mut found = 0 - 1
            mut j = 0
            while j < nb {
                mut q = b + 272 + j * 40
                if my_str_eq(__mem_load(q), __mem_load(g_vc_vn + i * 8)) == 1 && __mem_load(q + 8) == __mem_load(g_vc_vs + i * 8) {
                    mut found = q
                }
                mut j = j + 1
            }
            if found >= 0 {
                mut s = __mem_load(g_vc_vs + i * 8)
                if s == 3 { mut s = 1 }
                __mem_store(g_vc_vn + m * 8, __mem_load(g_vc_vn + i * 8))
                __mem_store(g_vc_vs + m * 8, __mem_load(g_vc_vs + i * 8))
                __mem_store(g_vc_vy + m * 8, __mem_load(g_vc_vy + i * 8))
                __mem_store(g_vc_vt + m * 8, vc_ite(s, pa, __mem_load(g_vc_vt + i * 8), __mem_load(found + 16)))
                if __mem_load(g_vc_vs + i * 8) == 3 {
                    __mem_store(g_vc_vl + m * 8, vc_ite(1, pa, __mem_load(g_vc_vl + i * 8), __mem_load(found + 24)))
                } else {
                    __mem_store(g_vc_vl + m * 8, 0)
                }
                mut m = m + 1
            }
            mut i = i + 1
        }
        mut g_vc_n = m
        while k < 32 {
            mut ha = __mem_load(a + 16 + k * 8)
            mut hb = __mem_load(b + 16 + k * 8)
            mut h = ha
            if ha != hb {
                if ha == 1 || hb == 1 {
                    mut h = 1
                } else {
                    mut h = vc_ite(4, pa, vc_heap_name(ha, k), vc_heap_name(hb, k)) + 0
                }
            }
            __mem_store(g_vc_heap + k * 8, h)
            mut k = k + 1
        }
        mut g_vc_pc = vc_or(pa, pb)
    }
}

// The states of the list l (two words each: the state, the next) joined
// with the state now.
fn vc_join_list(l: i64) (r: i64)
{
    let s: i64 = 0
    mut r = 0
    while l > 0 {
        mut s = vc_save()
        mut r = vc_join(s, __mem_load(l))
        mut l = __mem_load(l + 8)
    }
}

// The state now in front of the list l.
fn vc_push_state(l: i64) (r: i64)
{
    mut r = vc_alloc(16)
    __mem_store(r, vc_save())
    __mem_store(r + 8, l)
}

// --- what a loop changes ----------------------------------------------------

// 1 for a builtin or a function that changes no memory that the prover
// follows.
fn vc_pure(name: string) (r: i64)
{
    mut r = 0
    if dfvm_is_print_name(name + 0) > 0 { mut r = 1 }
    if my_str_eq(name, "__byte_load") + my_str_eq(name, "__mem_load") + my_str_eq(name, "__malloc") > 0 { mut r = 1 }
    if my_str_eq(name, "__f64_bits") + my_str_eq(name, "__f64_from_bits") + my_str_eq(name, "__clock_ns") > 0 { mut r = 1 }
    if my_str_eq(name, "__hash") + my_str_eq(name, "__hash_str") + my_str_eq(name, "__region_arena") > 0 { mut r = 1 }
    if __byte_load(name, 0) == '_' && __byte_load(name, 1) == '_' && __byte_load(name, 2) == 's' {
        if __byte_load(name, 3) == 't' && __byte_load(name, 4) == 'r' && __byte_load(name, 5) == '_' {
            // __str_...
            mut r = 1
        }
    }
    if eg_mget(g_ck_vars, str_hash(name)) >= 0 { mut r = 1 }
}

fn vc_eff_name(name: string) (r: i64)
{
    if g_vc_effn < 4096 {
        __mem_store(g_vc_eff + g_vc_effn * 8, name)
        mut g_vc_effn = g_vc_effn + 1
    }
    mut r = 0
}

// What the syntax tree nd may change: the names of the variables that it
// sets (g_vc_eff), and g_vc_effh 1 when it may change memory.
fn vc_eff(nd: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    let id: i64 = 0
    mut r = 0
    while nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == ND_LIST {
            mut r = vc_eff(ast_field(nd, g_ast_a))
            mut nd = ast_field(nd, g_ast_b)
        } else {
            if k == ND_INT || k == ND_STR || k == ND_IDENT || k == ND_FLOAT || k == ND_MAKE || k == ND_BREAK || k == ND_CONTINUE || k == ND_CLOSURE || k == ND_FUNC || k == ND_CORO {
                mut k = 0
            } else if k == ND_CALL {
                if vc_pure(ast_field(nd, g_ast_val)) == 0 { mut g_vc_effh = 1 }
                mut r = vc_eff(ast_field(nd, g_ast_a))
            } else if k == ND_LET {
                if ast_field(nd, g_ast_c) == 1 { mut r = vc_eff_name(ast_field(nd, g_ast_val)) }
                mut r = vc_eff(ast_field(nd, g_ast_b))
            } else if k == ND_FOR {
                mut r = vc_eff_name(ast_field(nd, g_ast_val))
                mut r = vc_eff(ast_field(nd, g_ast_a))
                mut r = vc_eff(ast_field(nd, g_ast_b))
                mut r = vc_eff(ast_field(nd, g_ast_c))
            } else if k == ND_WHILE {
                mut r = vc_eff(ast_field(nd, g_ast_a))
                mut r = vc_eff(ast_field(nd, g_ast_b))
            } else if k == ND_MATCH {
                mut r = vc_eff(ast_field(nd, g_ast_a))
                mut w = ast_field(nd, g_ast_b)
                while w > 0 {
                    mut r = vc_eff(ast_field(ast_field(w, g_ast_a), g_ast_b))
                    mut w = ast_field(w, g_ast_b)
                }
            } else if k == ND_LET_MULTI {
                mut g_vc_effh = 1
                if ast_field(nd, g_ast_val) != 1 {
                    mut w = ast_field(nd, g_ast_a)
                    while w > 0 {
                        mut id = ast_field(w, g_ast_a)
                        mut r = vc_eff_name(ast_field(id, g_ast_val))
                        mut w = ast_field(w, g_ast_b)
                    }
                }
                mut r = vc_eff(ast_field(nd, g_ast_b))
            } else if k == ND_BINOP || k == ND_INDEX || k == ND_VIEW || k == ND_IF || k == ND_SUBSLICE {
                mut r = vc_eff(ast_field(nd, g_ast_a))
                mut r = vc_eff(ast_field(nd, g_ast_b))
                if k == ND_IF || k == ND_SUBSLICE { mut r = vc_eff(ast_field(nd, g_ast_c)) }
            } else if k == ND_UNOP || k == ND_FIELD || k == ND_RETURN || k == ND_MAKE_SLICE || k == ND_CONV || k == ND_ADDR || k == ND_REGION || k == ND_TRY || k == ND_CONTRACT {
                mut r = vc_eff(ast_field(nd, g_ast_a))
            } else {
                // a store, a yield, a channel, a struct value, ...
                mut g_vc_effh = 1
                if k == ND_ASSIGN || k == ND_DEREF {
                    mut r = vc_eff(ast_field(nd, g_ast_a))
                    mut r = vc_eff(ast_field(nd, g_ast_b))
                }
            }
            mut nd = 0
        }
    }
}

// The values that the loop of body (with its condition cond) may change
// are not known at its head.
fn vc_loop_havoc(cond: i64, body: i64) (r: i64)
{
    let i: i64 = 0
    let v: i64 = 0
    let t: i64 = 0
    let u: string = 0
    mut g_vc_effn = 0
    mut g_vc_effh = 0
    mut r = vc_eff(cond)
    mut r = vc_eff(body)
    while i < g_vc_effn {
        mut v = vc_var(__mem_load(g_vc_eff + i * 8))
        if v >= 0 {
            mut t = __mem_load(g_vc_vy + v * 8)
            mut u = vc_unknown(t)
            mut r = vc_set(__mem_load(g_vc_vn + v * 8), t, u, g_vc_len)
        }
        mut i = i + 1
    }
    if g_vc_effh == 1 { mut r = vc_havoc() }
}

// --- expressions ------------------------------------------------------------

// The value of the expression nd (of a slice its address, and its length
// in g_vc_len), with the claims of what it computes.
fn vc_expr(nd: i64) (r: string)
{
    let k: i64 = 0
    let t: i64 = 0
    let a: i64 = 0
    let i: i64 = 0
    mut r = 0
    if nd <= 0 {
        mut r = "#x0000000000000000"
    } else {
    mut k = ast_field(nd, g_ast_kind)
    mut t = ty_at(nd)
    mut a = ast_field(nd, g_ast_a)
    if k == ND_INT {
        if a == 1 || t == TY_BOOL {
            mut r = "false"
            if ast_field(nd, g_ast_val) != 0 { mut r = "true" }
        } else {
            mut r = vc_lit(ast_field(nd, g_ast_val))
        }
    }
    if k == ND_IDENT {
        mut i = vc_var(ast_field(nd, g_ast_val))
        if i >= 0 {
            mut r = __mem_load(g_vc_vt + i * 8)
            mut g_vc_len = __mem_load(g_vc_vl + i * 8)
        } else {
            mut r = vc_unknown(t)
        }
    }
    if k == ND_BINOP { mut r = vc_binop(nd) }
    if k == ND_UNOP { mut r = vc_unop(nd) }
    if k == ND_CALL { mut r = vc_call(nd) }
    if k == ND_FIELD { mut r = vc_field(nd) }
    if k == ND_INDEX { mut r = vc_index(nd) }
    if k == ND_SUBSLICE { mut r = vc_part(nd) }
    if k == ND_CONV { mut r = vc_conv(nd) }
    if k == ND_TRY { mut r = vc_try(nd) }
    if k == ND_MAKE_SLICE {
        mut r = vc_expr(a)
        mut g_vc_len = r
        mut r = vc_decl(1)
    }
    if k == ND_VIEW {
        mut r = vc_expr(a)
        mut g_vc_len = vc_expr(ast_field(nd, g_ast_b))
    }
    if k == ND_SLICE_LIT { mut r = vc_slice_lit(nd) }
    if r == 0 {
        // not followed: a float, a string, a struct, an address, ...
        if k != ND_FLOAT && k != ND_STR && k != ND_CLOSURE && k != ND_SIZE_OF { mut i = vc_havoc() }
        mut r = vc_unknown(t)
    }
    }
}

// [a, b, c]: new memory, at an address that is not known, with the
// values.
fn vc_slice_lit(nd: i64) (r: string)
{
    let w: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    let v: string = 0
    let h: string = 0
    mut c = ty_at(nd)
    mut k = vc_class(c)
    mut r = vc_decl(1)
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut v = vc_expr(ast_field(w, g_ast_a))
        if k > 0 {
            mut h = vc_def(4, "store", vc_heap_now(k), vc_addr(c, r, vc_lit(n)), vc_cut(v, ty_of(c)))
            __mem_store(g_vc_heap + k * 8, h)
        }
        mut n = n + 1
        mut w = ast_field(w, g_ast_b)
    }
    mut g_vc_len = vc_lit(n)
}

// a && b and a || b: b is computed on the path where it is (but in a
// kernel fn, which computes both).
fn vc_logic(nd: i64, op: i64) (r: string)
{
    let x: string = 0
    let y: string = 0
    let pc: string = 0
    mut x = vc_expr(ast_field(nd, g_ast_a))
    mut pc = g_vc_pc
    if g_vc_kern == 0 {
        if op == OP_AND_AND {
            mut r = vc_assume(x)
        } else {
            mut r = vc_assume(vc_not(x))
        }
    }
    mut y = vc_expr(ast_field(nd, g_ast_b))
    mut g_vc_pc = pc
    if op == OP_AND_AND {
        mut r = vc_and(x, y)
    } else {
        mut r = vc_or(x, y)
    }
}

fn vc_binop(nd: i64) (r: string)
{
    let op: i64 = 0
    let ta: i64 = 0
    let tb: i64 = 0
    let x: string = 0
    let y: string = 0
    let u: i64 = 0
    let e: i64 = 0
    let line: i64 = 0
    mut op = ast_field(nd, g_ast_val)
    mut line = ast_line(nd)
    if op == OP_AND_AND || op == OP_OR_OR {
        mut r = vc_logic(nd, op)
    } else {
        mut ta = ty_at(ast_field(nd, g_ast_a))
        mut tb = ty_at(ast_field(nd, g_ast_b))
        mut x = vc_expr(ast_field(nd, g_ast_a))
        mut y = vc_expr(ast_field(nd, g_ast_b))
        mut r = 0
        if ty_is_float(ta) + ty_is_float(tb) > 0 || (ta == TY_STR && tb == TY_STR) || code_is_wide(ta) + code_is_wide(tb) > 0 {
            mut r = vc_unknown(ty_at(nd))
            mut g_vc_vague = g_vc_vague + 1
        } else if ta == TY_BOOL || tb == TY_BOOL {
            if op == '&' { mut r = vc_def(2, "and", x, y, 0) }
            if op == '|' { mut r = vc_def(2, "or", x, y, 0) }
            if op == '^' { mut r = vc_def(2, "xor", x, y, 0) }
            if op == OP_EQ { mut r = vc_def(2, "=", x, y, 0) }
            if op == OP_NE { mut r = vc_def(2, "distinct", x, y, 0) }
        } else {
            if ta == TY_U64 || tb == TY_U64 { mut u = 1 }
            if op == '+' { mut r = vc_def(1, "bvadd", x, y, 0) }
            if op == '-' { mut r = vc_def(1, "bvsub", x, y, 0) }
            if op == '*' { mut r = vc_def(1, "bvmul", x, y, 0) }
            if op == '/' || op == '%' {
                if ast_field(ast_field(nd, g_ast_b), g_ast_kind) != ND_INT {
                    mut e = vc_claim(vc_def(2, "distinct", y, "#x0000000000000000", 0), line, "divisor not 0", 0, 0, nd)
                }
                if op == '/' && u == 1 { mut r = vc_def(1, "bvudiv", x, y, 0) }
                if op == '/' && u == 0 { mut r = vc_def(1, "bvsdiv", x, y, 0) }
                if op == '%' && u == 1 { mut r = vc_def(1, "bvurem", x, y, 0) }
                if op == '%' && u == 0 { mut r = vc_def(1, "bvsrem", x, y, 0) }
            }
            if op == '&' { mut r = vc_def(1, "bvand", x, y, 0) }
            if op == '|' { mut r = vc_def(1, "bvor", x, y, 0) }
            if op == '^' { mut r = vc_def(1, "bvxor", x, y, 0) }
            if op == OP_SHL || op == OP_SHR {
                mut y = vc_def(1, "bvand", y, "#x000000000000003f", 0)
                if op == OP_SHL { mut r = vc_def(1, "bvshl", x, y, 0) }
                if op == OP_SHR && ta == TY_U64 { mut r = vc_def(1, "bvlshr", x, y, 0) }
                if op == OP_SHR && ta != TY_U64 { mut r = vc_def(1, "bvashr", x, y, 0) }
            }
            if op == '<' && u == 1 { mut r = vc_def(2, "bvult", x, y, 0) }
            if op == '<' && u == 0 { mut r = vc_def(2, "bvslt", x, y, 0) }
            if op == '>' && u == 1 { mut r = vc_def(2, "bvugt", x, y, 0) }
            if op == '>' && u == 0 { mut r = vc_def(2, "bvsgt", x, y, 0) }
            if op == OP_LE && u == 1 { mut r = vc_def(2, "bvule", x, y, 0) }
            if op == OP_LE && u == 0 { mut r = vc_def(2, "bvsle", x, y, 0) }
            if op == OP_GE && u == 1 { mut r = vc_def(2, "bvuge", x, y, 0) }
            if op == OP_GE && u == 0 { mut r = vc_def(2, "bvsge", x, y, 0) }
            if op == OP_EQ { mut r = vc_def(2, "=", x, y, 0) }
            if op == OP_NE { mut r = vc_def(2, "distinct", x, y, 0) }
        }
        if r == 0 { mut r = vc_unknown(ty_at(nd)) }
    }
}

fn vc_unop(nd: i64) (r: string)
{
    let op: i64 = 0
    let x: string = 0
    mut op = ast_field(nd, g_ast_val)
    mut x = vc_expr(ast_field(nd, g_ast_a))
    mut r = 0
    if ty_is_float(ty_at(nd)) == 1 { mut g_vc_vague = g_vc_vague + 1 }
    if ty_is_float(ty_at(nd)) == 0 {
        if op == '-' { mut r = vc_def(1, "bvneg", x, 0, 0) }
        if op == '!' || op == '~' {
            if ty_at(nd) == TY_BOOL {
                mut r = vc_not(x)
            } else {
                mut r = vc_def(1, "bvnot", x, 0, 0)
            }
        }
    }
    if r == 0 { mut r = vc_unknown(ty_at(nd)) }
}

// s.len and s.ptr of a slice; another field is not known.
fn vc_field(nd: i64) (r: string)
{
    let p: string = 0
    let name: string = 0
    mut name = ast_field(nd, g_ast_val)
    mut p = vc_expr(ast_field(nd, g_ast_a))
    if code_is_slice(ty_at(ast_field(nd, g_ast_a))) == 1 && my_str_eq(name, "len") == 1 {
        mut r = g_vc_len
    } else if code_is_slice(ty_at(ast_field(nd, g_ast_a))) == 1 && my_str_eq(name, "ptr") == 1 {
        mut r = p
    } else {
        mut r = vc_unknown(ty_at(nd))
    }
}

// s[i]: the claim that i is inside s, and the element.
fn vc_index(nd: i64) (r: string)
{
    let c: i64 = 0
    let p: string = 0
    let n: string = 0
    let i: string = 0
    let e: i64 = 0
    mut c = ty_at(ast_field(nd, g_ast_a))
    mut p = vc_expr(ast_field(nd, g_ast_a))
    mut n = g_vc_len
    if n == 0 { mut n = vc_decl(1) }
    mut i = vc_expr(ast_field(nd, g_ast_b))
    if code_is_slice(c) == 1 {
        mut e = vc_claim(vc_def(2, "bvult", i, n, 0), ast_line(nd), "index inside the slice", 0, 0, nd)
        mut r = vc_elem(c, p, i, ty_at(nd))
    } else {
        mut r = vc_unknown(ty_at(nd))
    }
}

// s[a..b]: the claims a <= b <= s.len, and the part.
fn vc_part(nd: i64) (r: string)
{
    let c: i64 = 0
    let p: string = 0
    let n: string = 0
    let lo: string = 0
    let hi: string = 0
    let e: i64 = 0
    mut c = ty_at(ast_field(nd, g_ast_a))
    mut p = vc_expr(ast_field(nd, g_ast_a))
    mut n = g_vc_len
    if n == 0 { mut n = vc_decl(1) }
    mut lo = "#x0000000000000000"
    mut hi = n
    if ast_field(nd, g_ast_b) > 0 { mut lo = vc_expr(ast_field(nd, g_ast_b)) }
    if ast_field(nd, g_ast_c) > 0 { mut hi = vc_expr(ast_field(nd, g_ast_c)) }
    mut e = vc_claim(vc_def(2, "bvule", hi, n, 0), ast_line(nd), "end of the part inside the slice", 0, 0, nd)
    mut e = vc_claim(vc_def(2, "bvule", lo, hi, 0), ast_line(nd), "part that starts before its end", 0, 0, nd)
    if code_is_slice(c) == 1 {
        mut r = vc_addr(c, p, lo)
    } else {
        mut r = vc_decl(1)
    }
    mut g_vc_len = vc_def(1, "bvsub", hi, lo, 0)
}

// A value on its way into a place of another type (node ND_CONV).
fn vc_conv(nd: i64) (r: string)
{
    let x: string = 0
    let from: i64 = 0
    let to: i64 = 0
    mut from = ty_at(ast_field(nd, g_ast_a))
    mut to = ty_at(nd)
    mut x = vc_expr(ast_field(nd, g_ast_a))
    mut r = 0
    if ty_is_int(to) == 1 {
        if ty_is_int(from) == 1 { mut r = vc_cut(x, to) }
        if from == TY_BOOL { mut r = vc_ite(1, x, "#x0000000000000001", "#x0000000000000000") }
    }
    if r == 0 {
        mut r = vc_unknown(to)
        if ty_is_float(from) + ty_is_float(to) > 0 || from == TY_STR || to == TY_STR { mut g_vc_vague = g_vc_vague + 1 }
    }
}

// e?: when e is an Err, the function returns it; its ensures hold there.
// Whether it is and what Ok holds are not known.
fn vc_try(nd: i64) (r: string)
{
    let x: string = 0
    let err: string = 0
    let s: i64 = 0
    let e: i64 = 0
    mut x = vc_expr(ast_field(nd, g_ast_a))
    mut err = vc_decl(2)
    mut s = vc_save()
    mut e = vc_assume(err)
    if g_vc_rets > 0 {
        mut x = vc_unknown(extract_type(g_vc_rets))
        mut e = vc_set(extract_name(g_vc_rets), extract_type(g_vc_rets), x, g_vc_len)
    }
    mut e = vc_exit(ast_line(nd), " (at the ? of line ")
    mut e = vc_load(s)
    mut e = vc_assume(vc_not(err))
    mut r = vc_unknown(ty_at(nd))
}

// --- calls ------------------------------------------------------------------

fn vc_call(nd: i64) (r: string)
{
    let name: string = 0
    let f: i64 = 0
    let args: i64 = 0
    let e: string = 0
    mut name = ast_field(nd, g_ast_val)
    mut f = eg_mget(g_ck_fns, str_hash(name))
    mut r = 0
    if f > 0 {
        if ast_field(f, g_ast_kind) == ND_FUNC { mut r = vc_call_fn(nd, f) }
    }
    if r == 0 {
        mut args = ast_field(nd, g_ast_a)
        while args > 0 {
            mut e = vc_expr(ast_field(args, g_ast_a))
            mut args = ast_field(args, g_ast_b)
        }
        if vc_pure(name) == 0 { mut f = vc_havoc() }
        if ty_at(nd) == TY_NONE {
            mut r = "#x0000000000000000"
        } else {
            mut r = vc_unknown(ty_at(nd))
        }
    }
}

// A call of the function f of the program: its requires is a claim here,
// its ensures holds after it; the memory is not known after it.  Its
// contracts are computed with its parameters as the arguments, its results
// as new values, and a parameter that it changes as a value not known.
// The results go to g_vc_rs (two words each); the first one is given.
fn vc_call_fn(nd: i64, f: i64) (r: string)
{
    let vg: i64 = 0
    let args: i64 = 0
    let p: i64 = 0
    let vals: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let cs: i64 = 0
    let c: i64 = 0
    let caller: i64 = 0
    let t: string = 0
    let e: i64 = 0
    let line: i64 = 0
    let ty: i64 = 0
    mut line = ast_line(nd)
    mut vals = vc_alloc(16 * 64)
    mut args = ast_field(nd, g_ast_a)
    while args > 0 {
        if n < 64 {
            __mem_store(vals + n * 16, vc_expr(ast_field(args, g_ast_a)))
            __mem_store(vals + n * 16 + 8, g_vc_len)
            mut n = n + 1
        }
        mut args = ast_field(args, g_ast_b)
    }
    mut cs = 0
    if f < g_ast_cap { mut cs = __mem_load(g_fn_contract + f * 8) }
    mut caller = vc_save()
    mut g_vc_n = 0
    mut p = ast_field(f, g_ast_a)
    mut i = 0
    while p > 0 {
        mut ty = extract_type(p)
        if i < n {
            mut e = vc_set(extract_name(p), ty, vc_cut(__mem_load(vals + i * 16), ty), __mem_load(vals + i * 16 + 8))
        } else {
            mut t = vc_unknown(ty)
            mut e = vc_set(extract_name(p), ty, t, g_vc_len)
        }
        mut i = i + 1
        mut p = extract_next(p)
    }
    // the requires, and the old values
    mut g_vc_quiet = g_vc_quiet + 1
    mut c = cs
    while c > 0 {
        if ast_field(c, g_ast_val) == CONTRACT_REQUIRES {
            mut vg = g_vc_vague
            mut t = vc_expr(ast_field(c, g_ast_a))
            mut g_vc_quiet = g_vc_quiet - 1
            if g_vc_vague > vg { mut g_vc_cv = 1 }
            mut e = vc_claim(t, line, vc_cat("requires of ", ast_field(f, g_ast_val)), vc_cat3(" (line ", vc_dec(line_of(ast_line(c))), ")"), 1, c)
            mut g_vc_quiet = g_vc_quiet + 1
            mut e = vc_assume(t)
        }
        if ast_field(c, g_ast_val) == CONTRACT_OLD { mut e = vc_stmt(ast_field(c, g_ast_a)) }
        mut c = ast_field(c, g_ast_b)
    }
    // a call of itself: its decreases is at least 0 here, and smaller
    // with the arguments
    if f == g_vc_fnode && g_vc_dec != 0 {
        mut t = vc_and(vc_def(2, "bvsge", g_vc_dec, "#x0000000000000000", 0), vc_def(2, "bvslt", vc_expr(ast_field(g_vc_decn, g_ast_a)), g_vc_dec, 0))
        mut g_vc_quiet = g_vc_quiet - 1
        mut e = vc_claim(t, line, vc_cat("decreases of ", ast_field(f, g_ast_val)), vc_cat3(" (line ", vc_dec(line_of(ast_line(g_vc_decn))), ")"), 1, g_vc_decn)
        mut g_vc_quiet = g_vc_quiet + 1
    }
    // the call
    if vc_fn_pure(f) == 0 { mut e = vc_havoc() }
    mut g_vc_effn = 0
    mut g_vc_effh = 0
    mut e = vc_eff(ast_field(f, g_ast_c))
    mut i = 0
    while i < g_vc_effn {
        mut e = vc_var(__mem_load(g_vc_eff + i * 8))
        if e >= 0 {
            mut ty = __mem_load(g_vc_vy + e * 8)
            mut t = vc_unknown(ty)
            mut e = vc_set(__mem_load(g_vc_vn + e * 8), ty, t, g_vc_len)
        }
        mut i = i + 1
    }
    mut p = ast_field(f, g_ast_b)
    mut i = 0
    while p > 0 {
        mut ty = extract_type(p)
        mut t = vc_unknown(ty)
        if i < 8 {
            __mem_store(g_vc_rs + i * 16, t)
            __mem_store(g_vc_rs + i * 16 + 8, g_vc_len)
        }
        mut e = vc_set(extract_name(p), ty, t, g_vc_len)
        mut i = i + 1
        mut p = extract_next(p)
    }
    // the ensures
    mut c = cs
    while c > 0 {
        if ast_field(c, g_ast_val) == CONTRACT_ENSURES { mut e = vc_assume(vc_expr(ast_field(c, g_ast_a))) }
        mut c = ast_field(c, g_ast_b)
    }
    mut g_vc_quiet = g_vc_quiet - 1
    // back to the variables of the caller, on the path as it is now
    mut t = g_vc_pc
    mut i = vc_alloc(8 * 32)
    mut e = 0
    while e < 32 {
        __mem_store(i + e * 8, __mem_load(g_vc_heap + e * 8))
        mut e = e + 1
    }
    mut e = vc_load(caller)
    mut g_vc_pc = t
    mut e = 0
    while e < 32 {
        __mem_store(g_vc_heap + e * 8, __mem_load(i + e * 8))
        mut e = e + 1
    }
    mut r = "#x0000000000000000"
    if ast_field(f, g_ast_b) > 0 {
        mut r = __mem_load(g_vc_rs)
        mut g_vc_len = __mem_load(g_vc_rs + 8)
    }
}

// 1 when the function f changes no memory: it stores nothing and calls
// only builtins that do not.
fn vc_fn_pure(f: i64) (r: i64)
{
    let e: i64 = 0
    mut g_vc_effn = 0
    mut g_vc_effh = 0
    mut e = vc_eff(ast_field(f, g_ast_c))
    mut r = 1 - g_vc_effh
}

// --- statements -------------------------------------------------------------

fn vc_stmt(nd: i64) (r: i64)
{
    let vg: i64 = 0
    let k: i64 = 0
    let cur: i64 = 0
    let one: i64 = 0
    let t: string = 0
    mut r = 0
    if nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == ND_LIST {
            mut cur = nd
            while cur > 0 {
                if ast_field(cur, g_ast_kind) == ND_LIST {
                    mut one = ast_field(cur, g_ast_a)
                    mut cur = ast_field(cur, g_ast_b)
                } else {
                    mut one = cur
                    mut cur = 0
                }
                if one > 0 { mut r = vc_stmt(one) }
            }
        } else if k == ND_LET {
            mut r = vc_let(nd)
        } else if k == ND_ASSIGN {
            mut r = vc_store(nd)
        } else if k == ND_IF {
            mut r = vc_if(nd)
        } else if k == ND_WHILE {
            mut r = vc_while(nd)
        } else if k == ND_FOR {
            mut r = vc_for(nd)
        } else if k == ND_RETURN {
            if ast_field(nd, g_ast_a) > 0 && g_vc_rets > 0 {
                mut t = vc_expr(ast_field(nd, g_ast_a))
                mut r = vc_set(extract_name(g_vc_rets), extract_type(g_vc_rets), vc_cut(t, extract_type(g_vc_rets)), g_vc_len)
            }
            mut r = vc_exit(ast_line(nd), " (at the return of line ")
            mut g_vc_pc = "false"
        } else if k == ND_BREAK {
            mut g_vc_brk = vc_push_state(g_vc_brk)
            mut g_vc_pc = "false"
        } else if k == ND_CONTINUE {
            mut g_vc_cont = vc_push_state(g_vc_cont)
            mut g_vc_pc = "false"
        } else if k == ND_MATCH {
            mut r = vc_match(nd)
        } else if k == ND_REGION {
            mut r = vc_stmt(ast_field(nd, g_ast_a))
        } else if k == ND_CONTRACT {
            if ast_field(nd, g_ast_val) == CONTRACT_ASSERT {
                mut vg = g_vc_vague
                mut t = vc_expr(ast_field(nd, g_ast_a))
                if g_vc_vague > vg { mut g_vc_cv = 1 }
                mut r = vc_claim(t, ast_line(nd), "assert", 0, 0, nd)
                mut r = vc_assume(t)
            }
        } else if k == ND_LET_MULTI {
            mut r = vc_multi(nd)
        } else if k == ND_FUNC || k == ND_CORO || k == ND_CLOSURE {
            mut r = 0
        } else {
            mut t = vc_expr(nd)
        }
    }
}

// let NAME = VALUE, and mut NAME = VALUE (c 1).
fn vc_let(nd: i64) (r: i64)
{
    let name: string = 0
    let t: i64 = 0
    let v: string = 0
    let i: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut t = ast_field(nd, g_ast_a)
    if ast_field(nd, g_ast_c) == 1 {
        mut i = vc_var(name)
        mut t = TY_ANY
        if i >= 0 { mut t = __mem_load(g_vc_vy + i * 8) }
        if t == TY_ANY { mut t = ty_at(ast_field(nd, g_ast_b)) }
    }
    if ast_field(nd, g_ast_b) > 0 {
        mut v = vc_expr(ast_field(nd, g_ast_b))
    } else {
        mut v = vc_zero(t)
    }
    if ast_field(nd, g_ast_c) == 1 && vc_var(name) < 0 && glob_lookup(name) >= 0 {
        // a global
        mut r = 0
    } else {
        if vc_sort_of(t) == 1 { mut v = vc_cut(v, t) }
        mut r = vc_set(name, t, v, g_vc_len)
    }
}

// mut PLACE = VALUE for an element, a field or what lies at an address.
fn vc_store(nd: i64) (r: i64)
{
    let p: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let base: string = 0
    let n: string = 0
    let i: string = 0
    let v: string = 0
    let h: string = 0
    let e: i64 = 0
    mut p = ast_field(nd, g_ast_a)
    mut r = 0
    if ast_field(p, g_ast_kind) == ND_INDEX && code_is_slice(ty_at(ast_field(p, g_ast_a))) == 1 {
        mut c = ty_at(ast_field(p, g_ast_a))
        mut base = vc_expr(ast_field(p, g_ast_a))
        mut n = g_vc_len
        if n == 0 { mut n = vc_decl(1) }
        mut i = vc_expr(ast_field(p, g_ast_b))
        mut e = vc_claim(vc_def(2, "bvult", i, n, 0), ast_line(nd), "index inside the slice", 0, 0, p)
        mut v = vc_expr(ast_field(nd, g_ast_b))
        mut k = vc_class(c)
        if k > 0 {
            mut h = vc_def(4, "store", vc_heap_now(k), vc_addr(c, base, i), vc_cut(v, ty_of(c)))
            __mem_store(g_vc_heap + k * 8, h)
        }
    } else {
        mut v = vc_expr(ast_field(nd, g_ast_b))
        mut k = ast_field(p, g_ast_kind)
        if k != 7 || ty_kind(ty_at(ast_field(p, g_ast_a))) == TYK_PTR || ty_at(ast_field(p, g_ast_a)) == TY_I64 {
            // memory that the prover does not follow
            mut e = vc_havoc()
        }
    }
}

// let (a, b) = CALL and mut (a, b) = CALL.
fn vc_multi(nd: i64) (r: i64)
{
    let b: i64 = 0
    let f: i64 = 0
    let w: i64 = 0
    let id: i64 = 0
    let i: i64 = 0
    let t: string = 0
    let ty: i64 = 0
    let p: i64 = 0
    let known: i64 = 0
    mut b = ast_field(nd, g_ast_b)
    mut r = 0
    if ast_field(b, g_ast_kind) == ND_CALL {
        mut f = eg_mget(g_ck_fns, str_hash(ast_field(b, g_ast_val)))
        if f > 0 {
            if ast_field(f, g_ast_kind) == ND_FUNC { mut known = 1 }
        }
    }
    mut t = vc_expr(b)
    mut w = ast_field(nd, g_ast_a)
    if known == 1 { mut p = ast_field(f, g_ast_b) }
    while w > 0 {
        mut id = ast_field(w, g_ast_a)
        mut ty = TY_ANY
        if p > 0 { mut ty = extract_type(p) }
        if my_str_eq(ast_field(id, g_ast_val), "_") == 0 {
            if known == 1 && i < 8 {
                mut r = vc_set(ast_field(id, g_ast_val), ty, __mem_load(g_vc_rs + i * 16), __mem_load(g_vc_rs + i * 16 + 8))
            } else {
                mut t = vc_unknown(ty)
                mut r = vc_set(ast_field(id, g_ast_val), ty, t, g_vc_len)
            }
        }
        if p > 0 { mut p = extract_next(p) }
        mut i = i + 1
        mut w = ast_field(w, g_ast_b)
    }
}

fn vc_if(nd: i64) (r: i64)
{
    let c: string = 0
    let s0: i64 = 0
    let st: i64 = 0
    let pc: string = 0
    mut c = vc_expr(ast_field(nd, g_ast_a))
    mut pc = g_vc_pc
    mut s0 = vc_save()
    mut r = vc_assume(c)
    mut r = vc_stmt(ast_field(nd, g_ast_b))
    mut st = vc_save()
    mut r = vc_load(s0)
    mut r = vc_assume(vc_not(c))
    mut r = vc_stmt(ast_field(nd, g_ast_c))
    mut r = vc_join(st, vc_save())
}

// The names of the pattern p take values that are not known.
fn vc_pat_names(p: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    let s2: string = 0
    mut r = 0
    if p > 0 {
        mut k = ast_field(p, g_ast_val)
        if k == PT_BIND {
            mut s2 = vc_unknown(ty_at(p))
            mut r = vc_set(ast_field(p, g_ast_b), ty_at(p), s2, g_vc_len)
        }
        if k == PT_VARIANT || k == PT_OR {
            mut w = ast_field(p, g_ast_b)
            while w > 0 {
                mut r = vc_pat_names(ast_field(w, g_ast_a))
                mut w = ast_field(w, g_ast_b)
            }
        }
        if k == PT_STRUCT {
            mut w = ast_field(p, g_ast_b)
            while w > 0 {
                mut r = vc_pat_names(ast_field(ast_field(w, g_ast_a), g_ast_b))
                mut w = ast_field(w, g_ast_b)
            }
        }
    }
    mut r = 0
}

// match: the arms in their order; an arm of a number, a char or a bool
// is taken when the value is that one, an arm of a string or a variant
// when the prover does not know.
fn vc_match(nd: i64) (r: i64)
{
    let s: string = 0
    let w: i64 = 0
    let c: i64 = 0
    let what: i64 = 0
    let rest: string = 0
    let cond: string = 0
    let s0: i64 = 0
    let ends: i64 = 0
    let tv: i64 = 0
    let s2: string = 0
    mut s = vc_expr(ast_field(nd, g_ast_a))
    mut tv = ty_at(ast_field(nd, g_ast_a))
    mut s0 = vc_save()
    mut rest = g_vc_pc
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        mut what = ast_field(c, g_ast_c)
        mut r = vc_load(s0)
        mut g_vc_pc = rest
        mut cond = 0
        if what > 0 && pt_rich(c) == 0 && (ty_is_int(tv) == 1 || tv == TY_BOOL) && ty_at(what) != TY_STR {
            mut cond = vc_def(2, "=", s, vc_expr(what), 0)
        }
        if what == 0 && my_str_eq(ast_field(c, g_ast_val), "_") == 1 { mut cond = "true" }
        // a pattern of nodes (=== Patterns ===): a condition not known,
        // and its names values not known
        if pt_rich(c) == 1 {
            mut cond = vc_decl(2)
            if ast_field(ast_field(c, g_ast_c), g_ast_val) == PT_ANY && ast_field(c, g_ast_a) == 0 { mut cond = "true" }
        }
        if cond == 0 { mut cond = vc_decl(2) }
        mut r = vc_assume(cond)
        if pt_rich(c) == 1 {
            mut r = vc_pat_names(ast_field(c, g_ast_c))
        } else if ast_field(c, g_ast_a) != 0 {
            mut s2 = vc_unknown(ty_at(c))
            mut r = vc_set(ast_field(c, g_ast_a), ty_at(c), s2, g_vc_len)
        }
        mut r = vc_stmt(ast_field(c, g_ast_b))
        mut ends = vc_push_state(ends)
        mut rest = vc_and(rest, vc_not(cond))
        mut w = ast_field(w, g_ast_b)
    }
    // no arm
    mut r = vc_load(s0)
    mut g_vc_pc = rest
    mut r = vc_join_list(ends)
}

// The invariants of the list c: claims (what 1) or what the path holds
// (what 0).
fn vc_invariants(c: i64, what: i64, more: string) (r: i64)
{
    let vg: i64 = 0
    let t: string = 0
    let q: i64 = 0
    mut r = 0
    while c > 0 {
        if ast_field(c, g_ast_val) == CONTRACT_INVARIANT {
            mut q = g_vc_quiet
            if what == 1 { mut g_vc_quiet = 1 }
            mut vg = g_vc_vague
            mut t = vc_expr(ast_field(c, g_ast_a))
            mut g_vc_quiet = q
            if what == 1 {
                if g_vc_vague > vg { mut g_vc_cv = 1 }
                mut r = vc_claim(t, ast_line(c), "invariant", more, 0, c)
            } else {
                mut r = vc_assume(t)
            }
        }
        mut c = ast_field(c, g_ast_b)
    }
}

// while COND invariant I { BODY }: I before the first turn; at the head
// what the loop changes is not known, and I and COND hold in the body;
// I again after each turn and at each continue; behind the loop not COND
// (or a break).
fn vc_while(nd: i64) (r: i64)
{
    let inv: i64 = 0
    let d: i64 = 0
    let e0: string = 0
    let c: string = 0
    let out: i64 = 0
    let brk: i64 = 0
    let cont: i64 = 0
    let l: i64 = 0
    mut inv = ast_field(nd, g_ast_c)
    mut r = vc_invariants(inv, 1, " before the first turn")
    mut r = vc_loop_havoc(ast_field(nd, g_ast_a), ast_field(nd, g_ast_b))
    mut r = vc_invariants(inv, 0, 0)
    mut c = vc_expr(ast_field(nd, g_ast_a))
    mut out = vc_save()
    __mem_store(out + 8, vc_and(g_vc_pc, vc_not(c)))
    mut r = vc_assume(c)
    // decreases: at least 0 in a turn, and smaller after it
    mut d = dec_of(inv)
    if d > 0 {
        mut e0 = vc_expr(ast_field(d, g_ast_a))
        mut r = vc_claim(vc_def(2, "bvsge", e0, "#x0000000000000000", 0), ast_line(d), "decreases", " (at least 0 in a turn)", 1, d)
    }
    mut brk = g_vc_brk
    mut cont = g_vc_cont
    mut g_vc_brk = 0
    mut g_vc_cont = 0
    mut r = vc_stmt(ast_field(nd, g_ast_b))
    mut r = vc_invariants(inv, 1, " after a turn")
    if d > 0 { mut r = vc_claim(vc_def(2, "bvslt", vc_expr(ast_field(d, g_ast_a)), e0, 0), ast_line(d), "decreases", " (smaller after a turn)", 1, d) }
    mut l = g_vc_cont
    while l > 0 {
        mut r = vc_load(__mem_load(l))
        mut r = vc_invariants(inv, 1, " after a turn")
        if d > 0 { mut r = vc_claim(vc_def(2, "bvslt", vc_expr(ast_field(d, g_ast_a)), e0, 0), ast_line(d), "decreases", " (smaller after a turn)", 1, d) }
        mut l = __mem_load(l + 8)
    }
    mut l = g_vc_brk
    mut g_vc_brk = brk
    mut g_vc_cont = cont
    mut r = vc_load(out)
    mut r = vc_join_list(l)
}

// for i in a..b: i is at least a (when the body does not set it) and
// below b in the body; for x in s: x is an element of s.
fn vc_for(nd: i64) (r: i64)
{
    let name: string = 0
    let a: string = 0
    let n: string = 0
    let p: string = 0
    let c: string = 0
    let out: i64 = 0
    let brk: i64 = 0
    let cont: i64 = 0
    let l: i64 = 0
    let i: string = 0
    let st: i64 = 0
    let code: i64 = 0
    let sets: i64 = 0
    let j: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    if ast_field(nd, g_ast_b) == 0 {
        mut code = ty_at(ast_field(nd, g_ast_a))
        mut p = vc_expr(ast_field(nd, g_ast_a))
        mut n = g_vc_len
        mut r = vc_loop_havoc(0, ast_field(nd, g_ast_c))
        mut out = vc_save()
        mut i = vc_decl(1)
        mut r = vc_assume(vc_def(2, "bvult", i, n, 0))
        if code_is_slice(code) == 1 {
            mut r = vc_set(name, ty_of_value(ty_of(code)), vc_elem(code, p, i, ty_of_value(ty_of(code))), 0)
        }
    } else {
        mut a = vc_expr(ast_field(nd, g_ast_a))
        mut r = vc_set(name, TY_I64, a, 0)
        mut g_vc_effn = 0
        mut g_vc_effh = 0
        mut r = vc_eff(ast_field(nd, g_ast_c))
        while j < g_vc_effn {
            if my_str_eq(__mem_load(g_vc_eff + j * 8), name) == 1 { mut sets = 1 }
            mut j = j + 1
        }
        mut r = vc_loop_havoc(ast_field(nd, g_ast_b), ast_field(nd, g_ast_c))
        mut r = vc_set(name, TY_I64, vc_decl(1), 0)
        mut i = __mem_load(g_vc_vt + vc_var(name) * 8)
        if sets == 0 { mut r = vc_assume(vc_def(2, "bvsle", a, i, 0)) }
        mut c = vc_def(2, "bvslt", i, vc_expr(ast_field(nd, g_ast_b)), 0)
        mut out = vc_save()
        __mem_store(out + 8, vc_and(g_vc_pc, vc_not(c)))
        mut r = vc_assume(c)
    }
    mut brk = g_vc_brk
    mut cont = g_vc_cont
    mut g_vc_brk = 0
    mut g_vc_cont = 0
    mut r = vc_stmt(ast_field(nd, g_ast_c))
    mut l = g_vc_brk
    mut g_vc_brk = brk
    mut g_vc_cont = cont
    mut r = vc_load(out)
    mut r = vc_join_list(l)
}

// The ensures of the function at a way out (more: where it is, with the
// line from).
fn vc_exit(line: i64, more: string) (r: i64)
{
    let vg: i64 = 0
    let c: i64 = 0
    let t: string = 0
    let q: i64 = 0
    let w: string = 0
    mut r = 0
    mut c = g_vc_ens
    mut w = more
    if line > 0 { mut w = vc_cat3(more, vc_dec(line_of(line)), ")") }
    while c > 0 {
        if ast_field(c, g_ast_val) == CONTRACT_ENSURES {
            mut q = g_vc_quiet
            mut g_vc_quiet = 1
            mut vg = g_vc_vague
            mut t = vc_expr(ast_field(c, g_ast_a))
            mut g_vc_quiet = q
            if g_vc_vague > vg { mut g_vc_cv = 1 }
            mut r = vc_claim(t, ast_line(c), "ensures", w, 0, c)
        }
        mut c = ast_field(c, g_ast_b)
    }
}

// --- functions and the program ----------------------------------------------

// 1 when the statements of nd hold an invariant or an assert.
fn vc_has_claims(nd: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    mut r = 0
    while nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == ND_LIST {
            if vc_has_claims(ast_field(nd, g_ast_a)) == 1 { mut r = 1 }
            mut nd = ast_field(nd, g_ast_b)
        } else {
            if k == ND_CONTRACT { mut r = 1 }
            if k == ND_CALL && my_str_eq(ast_field(nd, g_ast_val), "assert") == 1 { mut r = 1 }
            if k == ND_WHILE {
                if ast_field(nd, g_ast_c) > 0 { mut r = 1 }
                if vc_has_claims(ast_field(nd, g_ast_b)) == 1 { mut r = 1 }
            }
            if k == ND_IF {
                if vc_has_claims(ast_field(nd, g_ast_b)) + vc_has_claims(ast_field(nd, g_ast_c)) > 0 { mut r = 1 }
            }
            if k == ND_FOR || k == ND_REGION {
                if k == ND_FOR { mut w = ast_field(nd, g_ast_c) } else { mut w = ast_field(nd, g_ast_a) }
                if vc_has_claims(w) == 1 { mut r = 1 }
            }
            if k == ND_MATCH {
                mut w = ast_field(nd, g_ast_b)
                while w > 0 {
                    if vc_has_claims(ast_field(ast_field(w, g_ast_a), g_ast_b)) == 1 { mut r = 1 }
                    mut w = ast_field(w, g_ast_b)
                }
            }
            mut nd = 0
        }
    }
}

// The name of the value of the parameter name of the function: |F:NAME|.
fn vc_pname(name: string) (r: string)
{
    mut r = vc_cat3(vc_cat("|", g_vc_fname), ":", vc_cat(name, "|"))
}

// One function: its claims, written after the values they need.  A
// function with no claim leaves nothing in the text.
fn vc_func(nd: i64) (r: i64)
{
    let start: i64 = 0
    let obs: i64 = 0
    let p: i64 = 0
    let ty: i64 = 0
    let name: string = 0
    let v: string = 0
    let n: string = 0
    let cs: i64 = 0
    let c: i64 = 0
    let e: i64 = 0
    let s: i64 = 0
    mut r = 0
    mut g_vc_fname = ast_field(nd, g_ast_val)
    mut g_vc_fnode = nd
    mut g_vc_rets = ast_field(nd, g_ast_b)
    mut g_vc_kern = is_kern_node(nd)
    mut cs = 0
    if nd < g_ast_cap { mut cs = __mem_load(g_fn_contract + nd * 8) }
    mut g_vc_ens = cs
    mut g_vc_full = 0
    if vc_has_claims(ast_field(nd, g_ast_c)) == 1 { mut g_vc_full = 1 }
    // (secret is no claim: === Secrets and time ===)
    mut c = cs
    while c > 0 {
        if ast_field(c, g_ast_val) != CONTRACT_SECRET { mut g_vc_full = 1 }
        mut c = ast_field(c, g_ast_b)
    }
    mut start = g_vc_pos
    mut obs = g_vc_obs
    mut g_vc_n = 0
    mut g_vc_pc = "true"
    mut g_vc_brk = 0
    mut g_vc_cont = 0
    mut g_vc_quiet = 0
    mut g_vc_args = ""
    mut g_vc_args_n = 0
    while e < 32 {
        __mem_store(g_vc_heap + e * 8, 0)
        __mem_store(g_vc_heap0 + e * 8, 0)
        mut e = e + 1
    }
    mut e = vc_s("; ")
    mut e = vc_s(g_vc_fname)
    mut e = vc_ch('\n')
    // the parameters: values of their own
    mut p = ast_field(nd, g_ast_a)
    while p > 0 {
        mut name = extract_name(p)
        mut ty = extract_type(p)
        if name != 0 {
            mut s = vc_sort_of(ty)
            mut v = vc_pname(name)
            mut e = vc_s("(declare-const ")
            mut e = vc_s(v)
            mut e = vc_ch(' ')
            mut e = vc_s(vc_sort(s))
            mut e = vc_s(")\n")
            mut n = 0
            if s == 3 {
                mut n = vc_pname(vc_cat(name, ".len"))
                mut e = vc_s("(declare-const ")
                mut e = vc_s(n)
                mut e = vc_s(" (_ BitVec 64))\n")
                mut g_vc_args = vc_cat3(g_vc_args, " (sdec ", vc_cat(n, ")"))
            }
            if s == 1 && ty_is_int(ty) == 1 {
                mut g_vc_args = vc_cat3(g_vc_args, " (sdec ", vc_cat(v, ")"))
                if ty_bits(ty) < 64 { mut e = vc_assume(vc_def(2, "=", v, vc_cut(v, ty), 0)) }
            }
            if s == 2 { mut g_vc_args = vc_cat3(g_vc_args, " ", v) }
            mut e = vc_set(name, ty, v, n)
        }
        mut p = extract_next(p)
    }
    if my_str_eq(g_vc_args, "") == 0 { mut g_vc_args_n = 1 }
    // the requires hold, and the old values are kept
    mut c = cs
    while c > 0 {
        if ast_field(c, g_ast_val) == CONTRACT_REQUIRES { mut e = vc_assume(vc_expr(ast_field(c, g_ast_a))) }
        mut c = ast_field(c, g_ast_b)
    }
    mut c = cs
    while c > 0 {
        if ast_field(c, g_ast_val) == CONTRACT_OLD { mut e = vc_stmt(ast_field(c, g_ast_a)) }
        mut c = ast_field(c, g_ast_b)
    }
    // the decreases at the start, for the calls of itself
    mut g_vc_dec = 0
    mut g_vc_decn = dec_of(cs)
    if g_vc_decn > 0 { mut g_vc_dec = vc_expr(ast_field(g_vc_decn, g_ast_a)) }
    // the results start at 0
    mut p = g_vc_rets
    while p > 0 {
        if extract_name(p) != 0 {
            mut ty = extract_type(p)
            mut v = vc_zero(ty)
            mut e = vc_set(extract_name(p), ty, v, g_vc_len)
        }
        mut p = extract_next(p)
    }
    mut e = vc_stmt(ast_field(nd, g_ast_c))
    mut e = vc_exit(0, " (at the end)")
    if g_vc_obs == obs { mut g_vc_pos = start }
}

// The claims of every function of the program, in the order of the source.
fn vc_program() (r: i64)
{
    let hash: string = 0
    let list: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let fns: i64 = 0
    let nd: i64 = 0
    let e: i64 = 0
    mut g_vc_cap = 1048576
    mut g_vc_buf = malloc(g_vc_cap)
    mut g_vc_pos = 0
    mut g_vc_vn = malloc(8192 * 8)
    mut g_vc_vs = malloc(8192 * 8)
    mut g_vc_vt = malloc(8192 * 8)
    mut g_vc_vl = malloc(8192 * 8)
    mut g_vc_vy = malloc(8192 * 8)
    mut g_vc_heap = malloc(256)
    mut g_vc_heap0 = malloc(256)
    mut g_vc_eff = malloc(4096 * 8)
    mut g_vc_rs = malloc(8 * 16)
    mut g_vc_cn = malloc(65536 * 8)
    mut g_vc_cl = malloc(65536 * 8)
    mut g_vc_cw = malloc(65536 * 8)
    mut g_vc_cs = malloc(65536 * 8)
    mut g_vc_cx = malloc(65536 * 8)
    mut g_vc_cvs = malloc(65536 * 8)
    mut g_vc_cf = malloc(65536 * 8)
    mut e = vc_s("; the claims of the program (parser --emit-vc): unsat after a claim is a proof\n")
    mut e = vc_s("(set-logic ALL)\n(set-option :produce-models true)\n")
    mut e = vc_s("(define-fun sdec ((x (_ BitVec 64))) Int (ite (bvslt x #x0000000000000000) (- (bv2nat x) 18446744073709551616) (bv2nat x)))\n")
    mut list = g_func_list
    while list > 0 {
        mut n = n + 1
        mut list = ast_field(list, g_ast_b)
    }
    mut fns = malloc(n * 8 + 8)
    mut i = n
    mut list = g_func_list
    while list > 0 {
        mut i = i - 1
        __mem_store(fns + i * 8, ast_field(list, g_ast_a))
        mut list = ast_field(list, g_ast_b)
    }
    while i < n {
        mut nd = __mem_load(fns + i * 8)
        if nd > 0 {
            if ast_field(nd, g_ast_kind) == ND_FUNC { mut e = vc_func(nd) }
        }
        mut i = i + 1
    }
    // the number of the claims and a hash of the text, by which
    // --proofs=FILE knows that the answers are those of these claims
    mut hash = vc_hash()
    mut e = vc_s("(echo \"claims ")
    mut e = vc_s(vc_dec(g_vc_obs))
    mut e = vc_ch(' ')
    mut e = vc_s(hash)
    mut e = vc_s("\")\n")
    mut r = 0
}

// FNV-1a of the text so far, as 16 hex digits.
fn vc_hash() (r: string)
{
    let h: i64 = 0
    let i: i64 = 0
    mut h = 0 - 3750763034362895579
    while i < g_vc_pos {
        mut h = h ^ __byte_load(g_vc_buf, i)
        mut h = h * 1099511628211
        mut i = i + 1
    }
    mut r = vc_lit(h) + 2
}

// --- the answers of the solver (--proofs=FILE) ------------------------------
//
// alang-verify gives the compiler what the solver answered to the claims
// that --emit-vc wrote, as the solver wrote it: for each claim its echo,
// sat, unsat or unknown, and the values of a counterexample; at the end
// "claims N HASH".  The compiler makes the claims again, and takes the
// answers only when N and HASH are those of its own: of the same program,
// compiled by the same compiler.  A claim that does not hold is an error,
// one not proved a warning (an error with --strict-proofs), and the
// checks of the claims that are proved are left out of the code
// (vc_drop).

// 1 when the line from a to e (not included) is the word w.
fn vc_line_is(a: i64, e: i64, w: string) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    while a + i < e && __byte_load(w, i) != 0 {
        if __byte_load(a, i) != __byte_load(w, i) { mut r = 0 }
        mut i = i + 1
    }
    if a + i != e || __byte_load(w, i) != 0 { mut r = 0 }
}

// 1 when the line from a to e begins with w.
fn vc_line_starts(a: i64, e: i64, w: string) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    while __byte_load(w, i) != 0 {
        if a + i >= e {
            mut r = 0
        } else if __byte_load(a, i) != __byte_load(w, i) { mut r = 0 }
        mut i = i + 1
    }
}

// The values of a counterexample, from a line of get-value such as
// (((sdec |f:x|) 5) ((sdec |f:n|) (- 2)) (|f:b| true)): "x = 5, n = -2,
// b = true".
fn vc_values(a: i64, e: i64) (r: string)
{
    let i: i64 = 0
    let j: i64 = 0
    let b: i64 = 0
    let n: i64 = 0
    let c: i64 = 0
    mut b = vc_alloc(e - a + 16)
    mut i = a
    while i < e {
        mut c = __byte_load(i, 0)
        if c == '|' {
            // |F:NAME|: the name behind the colon
            mut j = i + 1
            while j < e && __byte_load(j, 0) != '|' && __byte_load(j, 0) != ':' { mut j = j + 1 }
            if j < e && __byte_load(j, 0) == ':' { mut i = j }
            mut i = i + 1
            if n > 0 {
                __byte_store(b, n, ',')
                __byte_store(b, n + 1, ' ')
                mut n = n + 2
            }
            while i < e && __byte_load(i, 0) != '|' {
                __byte_store(b, n, __byte_load(i, 0))
                mut n = n + 1
                mut i = i + 1
            }
            __byte_store(b, n, ' ')
            __byte_store(b, n + 1, '=')
            __byte_store(b, n + 2, ' ')
            mut n = n + 3
            mut i = i + 1
            // the value: a number, (- N), true or false
            while i < e && (__byte_load(i, 0) == ')' || __byte_load(i, 0) == ' ') { mut i = i + 1 }
            if i + 1 < e && __byte_load(i, 0) == '(' && __byte_load(i, 1) == '-' {
                __byte_store(b, n, '-')
                mut n = n + 1
                mut i = i + 2
                while i < e && __byte_load(i, 0) == ' ' { mut i = i + 1 }
            }
            while i < e && __byte_load(i, 0) != ')' && __byte_load(i, 0) != ' ' {
                __byte_store(b, n, __byte_load(i, 0))
                mut n = n + 1
                mut i = i + 1
            }
        } else {
            mut i = i + 1
        }
    }
    mut r = b
}

// Reads the answers in path (see above), says what does not hold and what
// is not proved, and keeps which checks may be left out.
fn vc_answers(path: string) (r: i64)
{
    let fd: i64 = 0
    let text: i64 = 0
    let size: i64 = 0
    let a: i64 = 0
    let e: i64 = 0
    let k: i64 = 0
    let done: i64 = 0
    let bad: i64 = 0
    let st: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let msg: string = 0
    mut r = 0
    mut fd = fopen(path, "r")
    if fd < 0 {
        mut r = vc_error("cannot read the answers of the solver", path)
    } else {
        mut text = read_whole(fd)
        mut size = g_read_size
        mut e = fclose(fd)
        mut k = 0 - 1
        mut a = text
        while a < text + size {
            mut e = a
            while e < text + size && __byte_load(e, 0) != '\n' { mut e = e + 1 }
            // a line from a to e; an echo may stand in quotes, and a line may
            // end with a carriage return
            if e > a && __byte_load(e - 1, 0) == '\r' { mut e = e - 1 }
            if e > a && __byte_load(a, 0) == '"' {
                mut a = a + 1
                if e > a && __byte_load(e - 1, 0) == '"' { mut e = e - 1 }
            }
            mut st = 0
            if vc_line_is(a, e, "unsat") == 1 { mut st = 1 }
            if vc_line_is(a, e, "sat") == 1 { mut st = 2 }
            if vc_line_is(a, e, "unknown") + vc_line_is(a, e, "timeout") > 0 { mut st = 3 }
            if st > 0 {
                if k >= 0 && k < g_vc_obs {
                    if __mem_load(g_vc_cs + k * 8) == 0 { __mem_store(g_vc_cs + k * 8, st) }
                }
            } else if vc_line_starts(a, e, "(error") == 1 {
                if vc_find(a, e, "model is not available") == 0 { mut bad = 1 }
            } else if vc_line_starts(a, e, "((") == 1 || vc_line_starts(a, e, " ") == 1 {
                // values of a counterexample; the solver writes one line for
                // each when there are several
                if k >= 0 && k < g_vc_obs {
                    if __mem_load(g_vc_cs + k * 8) == 2 {
                        if __mem_load(g_vc_cx + k * 8) != 0 && vc_line_starts(a, e, " ") == 1 {
                            __mem_store(g_vc_cx + k * 8, vc_cat3(__mem_load(g_vc_cx + k * 8), ", ", vc_values(a, e)))
                        } else {
                            __mem_store(g_vc_cx + k * 8, vc_values(a, e))
                        }
                    }
                }
            } else if vc_line_starts(a, e, "claims ") == 1 {
                mut done = 1
                mut msg = vc_cat3(vc_cat("claims ", vc_dec(g_vc_obs)), " ", vc_hash_now())
                if vc_line_is(a, e, msg) == 0 { mut bad = 2 }
            } else if e > a { mut k = k + 1 }
            mut a = e
            while a < text + size && __byte_load(a, 0) != '\n' { mut a = a + 1 }
            mut a = a + 1
        }
        if done == 0 || bad == 2 || k + 1 != g_vc_obs {
            mut r = vc_error("the answers of the solver are not those of the claims of this program (run alang-verify again)", path)
        } else if bad == 1 {
            mut r = vc_error("the solver could not read the claims", path)
        } else {
            mut g_vc_res = malloc(g_ast_cap + 8)
            mut g_vc_cnt = malloc(g_ast_cap * 8 + 8)
            while i < g_vc_obs {
                mut nd = __mem_load(g_vc_cn + i * 8)
                mut st = __mem_load(g_vc_cs + i * 8)
                // false for values that the prover does not follow: not proved
                if st == 2 && __mem_load(g_vc_cvs + i * 8) == 1 {
                    // so for the count of --verify and the graph too
                    mut st = 3
                    __mem_store(g_vc_cs + i * 8, 3)
                }
                if st == 2 {
                    mut msg = __mem_load(g_vc_cw + i * 8)
                    if __mem_load(g_vc_cx + i * 8) != 0 {
                        if __byte_load(__mem_load(g_vc_cx + i * 8), 0) != 0 {
                            mut msg = vc_cat3(msg, ", for ", __mem_load(g_vc_cx + i * 8))
                        }
                    }
                    if g_emit_graph == 1 {
                        mut e = warn_at(__mem_load(g_vc_cl + i * 8), "the prover finds that this claim does not hold", msg + 0)
                    } else {
                        mut e = error_at(__mem_load(g_vc_cl + i * 8), "the prover finds that this claim does not hold", msg)
                    }
                }
                if st != 1 && st != 2 {
                    if g_vc_strict == 1 && g_emit_graph == 0 {
                        mut e = error_at(__mem_load(g_vc_cl + i * 8), "the prover does not prove this claim", __mem_load(g_vc_cw + i * 8))
                    } else {
                        mut e = warn_at(__mem_load(g_vc_cl + i * 8), "the prover does not prove this claim, so the program checks it when it runs", __mem_load(g_vc_cw + i * 8))
                    }
                }
                if nd > 0 && nd < g_ast_cap {
                    if st == 1 {
                        __byte_store(g_vc_res, nd, __byte_load(g_vc_res, nd) | 1)
                    } else {
                        __byte_store(g_vc_res, nd, __byte_load(g_vc_res, nd) | 2)
                    }
                    __mem_store(g_vc_cnt + nd * 8, __mem_load(g_vc_cnt + nd * 8) + 1)
                }
                mut i = i + 1
            }
            mut r = vc_requires_rule()
            mut g_vc_on = 1
        }
    }
}

// An error of the whole program, with no line.
fn vc_error(msg: string, name: string) (r: i64)
{
    mut g_dfvm_stmt_line = 0
    mut r = compile_error(msg, name)
}

// --- --verify: the solver run by the compiler ---------------------------------
//
// parser --verify prog.al prog.dfasm proves the claims and builds with the
// answers, as alang-verify prog.al prog.dfasm does: the claims go to
// OUT.claims.smt2, the solver (--verify=PATH, else ALANG_SMT, else z3 on
// the PATH) writes its answers to OUT.answers, which --proofs takes, and
// both files are gone afterwards.  The solver runs in a process of its
// own (__os_fork, __os_exec, __os_wait, __os_dup2: system calls by name,
// which the web does not have).

// The program name with the arguments argv (addresses of strings, 0 at the
// end), its standard output into the file out (0: the compiler's own): the
// status it ends with, 127 when it cannot be started, -1 when this system
// starts no processes.  A name without / is looked for in the folders of
// PATH.
fn vc_run(name: string, argv: i64, out: string) (r: i64)
{
    let pid: i64 = 0
    let fd: i64 = 0
    let e: i64 = 0
    let st: i64 = 0
    let path: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let full: string = 0
    let slash: i64 = 0
    let i: i64 = 0
    mut r = 127
    mut fd = 0 - 1
    if out != 0 { mut fd = __os_create(out, 420) }
    if fd >= 0 || out == 0 {
        mut pid = __os_fork()
        if pid == 0 {
            // the solver: its output into the file
            if fd >= 0 { mut e = __os_dup2(fd, 1) }
            while __byte_load(name, i) != 0 {
                if __byte_load(name, i) == '/' { mut slash = 1 }
                mut i = i + 1
            }
            if slash == 1 {
                mut e = __os_exec(name, argv, g_envp)
            } else {
                mut path = env_value("PATH")
                if path == 0 { mut path = "/usr/local/bin:/usr/bin:/bin" + 0 }
                mut a = path
                while __byte_load(a, 0) != 0 {
                    mut b = a
                    while __byte_load(b, 0) != 0 && __byte_load(b, 0) != ':' { mut b = b + 1 }
                    mut full = malloc(b - a + i + 2)
                    mut e = 0
                    while a + e < b {
                        __byte_store(full, e, __byte_load(a, e))
                        mut e = e + 1
                    }
                    __byte_store(full, e, '/')
                    mut slash = 0
                    while slash <= i {
                        __byte_store(full, e + 1 + slash, __byte_load(name, slash))
                        mut slash = slash + 1
                    }
                    mut e = __os_exec(full, argv, g_envp)
                    mut a = b
                    if __byte_load(a, 0) == ':' { mut a = a + 1 }
                }
            }
            mut e = __os_exit(127)
        }
        if fd >= 0 { mut e = __os_close(fd) }
        if pid < 0 { mut r = 0 - 1 }
        if pid > 0 {
            mut a = malloc(16)
            __mem_store(a, 0)
            mut e = __os_wait(pid, a)
            mut st = __mem_load(a) & 65535
            mut r = (st >> 8) & 255
            if (st & 127) != 0 { mut r = 256 + (st & 127) }
        }
    }
}

// --verify, after vc_program: the solver answers the claims, and the build
// takes the answers.
fn vc_verify() (r: i64)
{
    let claims: string = 0
    let answers: string = 0
    let solver: string = 0
    let argv: i64 = 0
    let st: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let e: i64 = 0
    mut r = 0
    if g_out_arg == 0 {
        mut r = compile_error("no output file", 0)
    } else {
    mut claims = str_join(g_out_arg, ".claims.smt2")
    mut answers = str_join(g_out_arg, ".answers")
    mut solver = g_vc_verify
    if g_vc_verify == 1 {
        mut solver = env_value("ALANG_SMT")
        if solver == 0 { mut solver = "z3" }
    }
    if vc_write(claims) == 0 {
        mut argv = malloc(32)
        __mem_store(argv, solver + 0)
        __mem_store(argv + 8, str_join("-t:", int_text(g_vc_timeout * 1000)) + 0)
        __mem_store(argv + 16, claims + 0)
        __mem_store(argv + 24, 0)
        mut st = vc_run(solver, argv, answers)
        if st < 0 {
            mut r = vc_error("--verify starts the solver as a process, and this system has none: run the solver on the claims of --emit-vc and build with --proofs", solver)
        }
        if st == 127 {
            mut r = vc_error("no solver for --verify: install Z3 (https://github.com/Z3Prover/z3), or give its path with --verify=PATH or ALANG_SMT", solver)
        }
        if st >= 0 && st != 127 {
            mut r = vc_answers(answers)
            // how many are proved, as alang-verify says it
            while i < g_vc_obs {
                if __mem_load(g_vc_cs + i * 8) == 1 { mut n = n + 1 }
                mut i = i + 1
            }
            if g_compile_errors == 0 {
                mut e = err_num(n)
                mut e = err_puts(" of ")
                mut e = err_num(g_vc_obs)
                if g_emit_graph == 1 {
                    mut e = err_puts(" claims proved; the graph has what the prover says of each")
                } else {
                    mut e = err_puts(" claims proved; their checks are left out of ")
                    mut e = err_puts(g_out_arg)
                }
                mut e = err_newline()
            }
        }
        mut e = __os_unlink(claims)
        mut e = __os_unlink(answers)
    }
    }
}

// 1 when the text from a to e holds w.
fn vc_find(a: i64, e: i64, w: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    while a + i < e {
        if vc_line_starts(a + i, e, w) == 1 { mut r = 1 }
        mut i = i + 1
    }
}

// The hash of the claims without their last line (vc_hash, as it was
// when vc_program wrote it).
fn vc_hash_now() (r: string)
{
    let pos: i64 = 0
    let i: i64 = 0
    mut pos = g_vc_pos
    // back over the line "(echo "claims ...")" at the end
    mut i = pos - 2
    while i > 0 && __byte_load(g_vc_buf, i) != '\n' { mut i = i - 1 }
    mut g_vc_pos = i + 1
    mut r = vc_hash()
    mut g_vc_pos = pos
}

// The requires of a function is checked where it starts, for every call;
// its check is left out only when every call of it is one that the prover
// saw and proved: the function is no value anywhere, no export fn, not
// main, and has as many proved claims as calls (g_ck_ncall).
fn vc_requires_rule() (r: i64)
{
    let list: i64 = 0
    let f: i64 = 0
    let c: i64 = 0
    let ok: i64 = 0
    mut list = g_func_list
    while list > 0 {
        mut f = ast_field(list, g_ast_a)
        if f > 0 && f < g_ast_cap {
            mut ok = 1
            if ast_field(f, g_ast_kind) != ND_FUNC { mut ok = 0 }
            if eg_mget(g_ck_taken, f) == 1 { mut ok = 0 }
            if __byte_load(g_exp_node, f) == 1 { mut ok = 0 }
            if my_str_eq(ast_field(f, g_ast_val), "main") == 1 { mut ok = 0 }
            mut c = __mem_load(g_fn_contract + f * 8)
            while c > 0 {
                if ast_field(c, g_ast_val) == CONTRACT_REQUIRES && c < g_ast_cap {
                    if ok == 0 || __mem_load(g_vc_cnt + c * 8) != __mem_load(g_ck_ncall + f * 8) {
                        __byte_store(g_vc_res, c, __byte_load(g_vc_res, c) | 2)
                    }
                }
                mut c = ast_field(c, g_ast_b)
            }
        }
        mut list = ast_field(list, g_ast_b)
    }
    mut r = 0
}

// 1 when the check of the node nd (an index, a part, a division, a
// contract) is left out: every claim of it is proved.  A requires with no
// call at all is left out too (vc_requires_rule saw to the rest).
fn vc_drop(nd: i64) (r: i64)
{
    mut r = 0
    if g_vc_on == 1 && nd > 0 && nd < g_ast_cap {
        if __byte_load(g_vc_res, nd) == 1 { mut r = 1 }
        if __byte_load(g_vc_res, nd) == 0 && ast_field(nd, g_ast_kind) == ND_CONTRACT && ast_field(nd, g_ast_val) == CONTRACT_REQUIRES { mut r = 1 }
    }
}

// 1 when a contract what of the list c is still checked.
fn vc_live(c: i64, what: i64) (r: i64)
{
    mut r = 0
    while c > 0 {
        if ast_field(c, g_ast_val) == what && vc_drop(c) == 0 { mut r = 1 }
        mut c = ast_field(c, g_ast_b)
    }
}

fn vc_write(path: string) (r: i64)
{
    let fp: i64 = 0
    let n: i64 = 0
    mut fp = fopen(path, "w")
    mut n = 0 - 1
    if fp >= 3 {
        mut n = sys_write(fp, g_vc_buf, g_vc_pos)
        mut r = fclose(fp)
    }
    if n == g_vc_pos {
        mut r = 0
    } else {
        mut r = compile_error("cannot write the output file", path)
        mut r = 1
    }
}

// --emit-vc: the claims of the program (vc_program), written when it
// compiles; its DFVM assembly is made but not written.
fn do_vc() (r: i64)
{
    mut r = ck_program()
    if g_compile_errors == 0 { mut r = vc_program() }
    if g_compile_errors == 0 {
        mut r = init_codegen()
        mut r = do_dfvm_codegen(g_func_list)
    }
    if g_out_arg == 0 {
        mut r = compile_error("no output file", 0)
    }
    if g_compile_errors == 0 { mut r = vc_write(g_out_arg) }
    mut r = 0
}
