// alang self-hosting compiler (selfhost/parser.al): the check of secrets and time.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Secrets and time ===
//
// A function says which of its parameters hold a secret: secret k (for a
// slice, a pointer or a string what it holds is secret, its address and
// length are not; for a number its value).  The time that the program
// takes may then not depend on a secret: no if, while, for, match, &&, ||
// or ? on one, no index or address from one (the cache would tell it),
// no / or % of one (the divider takes longer for some numbers), no
// memory of a secret size, and no secret into code that this part does
// not follow (a channel, a call through a function value, print, the
// builtins of strings and of the system).  Arithmetic, shifts, the
// comparisons as values (cset) and the loads and stores at public
// addresses take the same time for every value.
//
// public(E) is E, and no secret: the place where the program says that a
// value may be known, as the tag that is sent, or whether a key was right.
// As an argument it says that what the call writes there is public.
//
// The secrets are followed through the whole program, at compile time and
// without a solver.  A value computed from a secret is one.  Memory is
// followed by the bytes that hold secrets: the variables whose addresses
// come from each other (a view, an address plus a number) are one class of
// a union-find, each at its offset from the root of the class when that
// is known, and the class has the ranges of bytes that hold secrets (or
// all of them).  An access at an address that is not known is anywhere in
// the memory of its variable (a view, an allocation of a known size).  A
// field of a struct in memory holds a secret in every struct of that type
// when one goes into it (and what it points to, another bit); a global
// too.  A function is run for each way that its arguments hold secrets (a
// context: which are secrets, which bytes of their memory hold secrets):
// its results and the memory of its arguments may hold secrets after it,
// which its callers see, and the argument for a secret parameter is a
// secret where it comes from.  Every function is run as the program calls
// it, and all of them again until nothing changes; then each leak is an
// error, with the calls that brought the secret there.  Within a function
// the order of its statements does not count: a variable that is ever a
// secret is one.

let g_ct_vid: i64 = 0       // by entry: the name (interned), the key of a
                            //   field or the name of a global
let g_ct_vk: i64 = 0        //   0 a variable; 1 the memory of a field of
                            //   a struct type, 3 what that field points
                            //   to; 2 a global
let g_ct_vv: i64 = 0        //   1 when its value is a secret
let g_ct_vp: i64 = 0        //   the entry whose memory it shares
let g_ct_vd: i64 = 0        //   its address minus that of vp (g_ct_unk:
                            //   not known)
let g_ct_vl: i64 = 0        //   the bytes of its memory, -1 not set yet,
                            //   -2 not known
let g_ct_vm: i64 = 0        //   (at the root) 1 when all of the memory of
                            //   the class may hold secrets, 2 when the
                            //   offsets in it are not known
let g_ct_vic: i64 = 0       //   (at the root) how many ranges hold secrets
let g_ct_viv: i64 = 0       //   (at the root) 8 ranges: start, end
let g_ct_vn: i64 = 0
let g_ct_vcap: i64 = 0
let g_ct_off: i64 = 0       // the offset that ct_root found
let g_ct_rs: i64 = 0        // the range that ct_region found (g_ct_rw 1:
let g_ct_re: i64 = 0        //   all of the class)
let g_ct_rw: i64 = 0
let g_ct_grew: i64 = 0      // 1 when an entry got a bit in this turn
let g_ct_cf: i64 = 0        // by context: the function node
let g_ct_ck: i64 = 0        //   bit 2j: parameter j is a secret, 2j+1:
                            //   its memory holds one (for the messages)
let g_ct_cd: i64 = 0        //   what the arguments hold (ct_desc), when
                            //   it starts
let g_ct_cr: i64 = 0        //   the results: 1 a secret, 2 their memory
let g_ct_co: i64 = 0        //   what the memory of the arguments holds
                            //   after it (ct_desc)
let g_ct_ca: i64 = 0        //   bit j: its result is in the memory of
                            //   argument j
let g_ct_cfrom: i64 = 0     //   the context that called it first, -1
let g_ct_cline: i64 = 0     //   where
let g_ct_cpar: i64 = 0      //   the first parameter with a secret
let g_ct_cnext: i64 = 0     //   the next context of the same function
let g_ct_nc: i64 = 0
let g_ct_ccap: i64 = 0
let g_ct_kb: i64 = 0        // the description that a call makes
let g_ct_first: i64 = 0     // map: function node -> its first context + 1
let g_ct_callc: i64 = 0     // map: call node -> its context + 1
let g_ct_fldr: i64 = 0      // map: key of a field -> the bytes of what it
                            //   points to that hold secrets (ct_desc_add)
let g_ct_fld: i64 = 0       // map: key of a field -> 1 it holds a secret,
                            //   2 what it points to does
let g_ct_glob: i64 = 0      // map: name of a global -> 1 value, 2 memory
let g_ct_changed: i64 = 0   // 1 when a context, a field or a global grew
let g_ct_say: i64 = 0       // 1 in the last turn: a leak is an error
let g_ct_said: i64 = 0      // map: node -> 1 once its error is out
let g_ct_cur: i64 = 0       // the context that runs, its function, 1 in a
let g_ct_fn: i64 = 0        //   kernel, its results
let g_ct_kern: i64 = 0
let g_ct_rets: i64 = 0
let g_ct_roots: i64 = 0     // the entries an address comes from, with the
let g_ct_nroots: i64 = 0    //   offset from each (ct_roots)
let g_ct_lw: i64 = 0        // the leaks of the last turn, 3 words each: the
                            //   node, what, the context; how many
let g_ct_nl: i64 = 0
let g_ct_unk: i64 = 4611686018427387904     // an offset that is not known

// --- the entries of the context that runs -----------------------------------

fn ct_add(id: i64, kind: i64) (r: i64)
{
    let b: i64 = 0
    let i: i64 = 0
    if g_ct_vn >= g_ct_vcap {
        mut g_ct_vid = grow_table(g_ct_vid, g_ct_vcap * 8)
        mut g_ct_vk = grow_table(g_ct_vk, g_ct_vcap * 8)
        mut g_ct_vv = grow_table(g_ct_vv, g_ct_vcap * 8)
        mut g_ct_vp = grow_table(g_ct_vp, g_ct_vcap * 8)
        mut g_ct_vd = grow_table(g_ct_vd, g_ct_vcap * 8)
        mut g_ct_vl = grow_table(g_ct_vl, g_ct_vcap * 8)
        mut g_ct_vm = grow_table(g_ct_vm, g_ct_vcap * 8)
        mut g_ct_vic = grow_table(g_ct_vic, g_ct_vcap * 8)
        mut g_ct_viv = grow_table(g_ct_viv, g_ct_vcap * 128)
        mut g_ct_vcap = g_ct_vcap * 2
    }
    mut r = g_ct_vn
    mut g_ct_vn = g_ct_vn + 1
    __mem_store(g_ct_vid + r * 8, id)
    __mem_store(g_ct_vk + r * 8, kind)
    __mem_store(g_ct_vv + r * 8, 0)
    __mem_store(g_ct_vp + r * 8, r)
    __mem_store(g_ct_vd + r * 8, 0)
    __mem_store(g_ct_vl + r * 8, 0 - 1)
    __mem_store(g_ct_vm + r * 8, 0)
    __mem_store(g_ct_vic + r * 8, 0)
    if kind == 1 {
        mut b = eg_mget(g_ct_fld, id)
        if b > 0 { __mem_store(g_ct_vm + r * 8, b & 1) }
    }
    if kind == 3 {
        // what the field points to: the bytes that hold secrets so far
        mut b = eg_mget(g_ct_fldr, id)
        if b > 0 {
            if (__mem_load(b) & 2) == 2 {
                __mem_store(g_ct_vm + r * 8, 1)
            } else {
                mut i = 0
                while i < __mem_load(b + 8) {
                    mut i = i + ct_iv_add(r, __mem_load(b + 16 + i * 16), __mem_load(b + 24 + i * 16)) + 1
                }
            }
        }
    }
    if kind == 2 {
        mut b = eg_mget(g_ct_glob, id)
        if b > 0 {
            __mem_store(g_ct_vv + r * 8, b & 1)
            __mem_store(g_ct_vm + r * 8, (b >> 1) & 1)
        }
    }
}

// The entry of id, -1 when there is none.
fn ct_find(id: i64, kind: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0 - 1
    while i < g_ct_vn && r < 0 {
        if __mem_load(g_ct_vid + i * 8) == id && __mem_load(g_ct_vk + i * 8) == kind { mut r = i }
        mut i = i + 1
    }
}

fn ct_ref(id: i64, kind: i64) (r: i64)
{
    mut r = ct_find(id, kind)
    if r < 0 { mut r = ct_add(id, kind) }
}

// A variable of the function (made by ct_decl), else a global; -1 for
// another name (a function, a variant).
fn ct_name(name: i64) (r: i64)
{
    let id: i64 = 0
    mut id = str_hash(name)
    mut r = ct_find(id, 0)
    if r < 0 {
        if glob_lookup(name) >= 0 { mut r = ct_ref(id, 2) }
    }
}

// The root of the class of i; g_ct_off is the address of i minus that of
// the root (g_ct_unk when it is not known).
fn ct_root(i: i64) (r: i64)
{
    let o: i64 = 0
    let d: i64 = 0
    mut r = i
    while __mem_load(g_ct_vp + r * 8) != r {
        mut d = __mem_load(g_ct_vd + r * 8)
        if o != g_ct_unk {
            if d == g_ct_unk {
                mut o = g_ct_unk
            } else {
                mut o = o + d
            }
        }
        mut r = __mem_load(g_ct_vp + r * 8)
    }
    if r != i {
        __mem_store(g_ct_vp + i * 8, r)
        __mem_store(g_ct_vd + i * 8, o)
    }
    if (__mem_load(g_ct_vm + r * 8) & 2) == 2 { mut o = g_ct_unk }
    mut g_ct_off = o
}

// The bytes s to e of the class whose root is a hold secrets.
fn ct_iv_add(a: i64, s: i64, e: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let p: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    let done: i64 = 0
    mut r = 0
    if (__mem_load(g_ct_vm + a * 8) & 1) == 0 && e > s {
        mut n = __mem_load(g_ct_vic + a * 8)
        mut p = g_ct_viv + a * 128
        mut lo = s
        mut hi = e
        // a range that this one touches is taken into it
        while i < n {
            if __mem_load(p + i * 16) <= hi && lo <= __mem_load(p + i * 16 + 8) {
                if __mem_load(p + i * 16) <= lo && hi <= __mem_load(p + i * 16 + 8) { mut done = 1 }
                if __mem_load(p + i * 16) < lo { mut lo = __mem_load(p + i * 16) }
                if __mem_load(p + i * 16 + 8) > hi { mut hi = __mem_load(p + i * 16 + 8) }
                mut n = n - 1
                __mem_store(p + i * 16, __mem_load(p + n * 16))
                __mem_store(p + i * 16 + 8, __mem_load(p + n * 16 + 8))
            } else {
                mut i = i + 1
            }
        }
        if done == 0 { mut g_ct_grew = 1 }
        if n >= 8 {
            __mem_store(g_ct_vm + a * 8, __mem_load(g_ct_vm + a * 8) | 1)
            mut n = 0
        } else {
            __mem_store(p + n * 16, lo)
            __mem_store(p + n * 16 + 8, hi)
            mut n = n + 1
        }
        __mem_store(g_ct_vic + a * 8, n)
    }
}

// 1 when some of the bytes s to e of the class of root a hold secrets.
fn ct_iv_hit(a: i64, s: i64, e: i64) (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    mut r = __mem_load(g_ct_vm + a * 8) & 1
    mut p = g_ct_viv + a * 128
    while i < __mem_load(g_ct_vic + a * 8) && r == 0 {
        if __mem_load(p + i * 16) < e && s < __mem_load(p + i * 16 + 8) { mut r = 1 }
        mut i = i + 1
    }
}

// All of the memory of the class of root a holds secrets.
fn ct_all(a: i64) (r: i64)
{
    mut r = 0
    if (__mem_load(g_ct_vm + a * 8) & 1) == 0 {
        __mem_store(g_ct_vm + a * 8, __mem_load(g_ct_vm + a * 8) | 1)
        __mem_store(g_ct_vic + a * 8, 0)
        mut g_ct_grew = 1
    }
}

// i and j share their memory from here on: the address of i is that of j
// plus d.
fn ct_union(i: i64, j: i64, d: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let oi: i64 = 0
    let oj: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    let p: i64 = 0
    mut r = 0
    mut a = ct_root(i)
    mut oi = g_ct_off
    mut b = ct_root(j)
    mut oj = g_ct_off
    if a == b {
        if oi == g_ct_unk || oj == g_ct_unk || d == g_ct_unk || oi != oj + d {
            // a variable that moves through the memory (p = p + 8): the
            // offsets of the class are not known
            if (__mem_load(g_ct_vm + a * 8) & 2) == 0 {
                __mem_store(g_ct_vm + a * 8, __mem_load(g_ct_vm + a * 8) | 2)
                if __mem_load(g_ct_vic + a * 8) > 0 { mut r = ct_all(a) }
                mut g_ct_grew = 1
            }
        }
    } else {
        __mem_store(g_ct_vp + b * 8, a)
        if oi == g_ct_unk || oj == g_ct_unk || d == g_ct_unk {
            __mem_store(g_ct_vd + b * 8, g_ct_unk)
            if (__mem_load(g_ct_vm + b * 8) & 1) == 1 || __mem_load(g_ct_vic + b * 8) > 0 { mut r = ct_all(a) }
        } else {
            mut k = oi - d - oj
            __mem_store(g_ct_vd + b * 8, k)
            if (__mem_load(g_ct_vm + b * 8) & 1) == 1 { mut r = ct_all(a) }
            mut n = __mem_load(g_ct_vic + b * 8)
            mut p = g_ct_viv + b * 128
            while n > 0 {
                mut n = n - 1
                mut r = ct_iv_add(a, __mem_load(p + n * 16) + k, __mem_load(p + n * 16 + 8) + k)
            }
        }
        if (__mem_load(g_ct_vm + b * 8) & 2) == 2 && (__mem_load(g_ct_vm + a * 8) & 2) == 0 {
            __mem_store(g_ct_vm + a * 8, __mem_load(g_ct_vm + a * 8) | 2)
            if __mem_load(g_ct_vic + a * 8) > 0 { mut r = ct_all(a) }
        }
        mut g_ct_grew = 1
    }
}

// The bytes of the memory of entry i from s, n of them (g_ct_unk: not
// known), in the class: g_ct_rs to g_ct_re, or g_ct_rw 1 for all of it.
// An access that is not known is in the memory of i when its size is
// known.  Returns the root.
fn ct_region(i: i64, s: i64, n: i64) (r: i64)
{
    let o: i64 = 0
    let ext: i64 = 0
    mut r = ct_root(i)
    mut o = g_ct_off
    mut ext = __mem_load(g_ct_vl + i * 8)
    mut g_ct_rw = 0
    if o != g_ct_unk && s != g_ct_unk && n != g_ct_unk && n >= 0 {
        mut g_ct_rs = o + s
        mut g_ct_re = o + s + n
    } else if o != g_ct_unk && ext >= 0 {
        mut g_ct_rs = o
        if s != g_ct_unk && s > 0 && s < ext { mut g_ct_rs = o + s }
        mut g_ct_re = o + ext
    } else {
        mut g_ct_rw = 1
    }
}

// The bits of entry i: 1 its value is a secret, 2 its memory holds one.
fn ct_bits(i: i64) (r: i64)
{
    let a: i64 = 0
    mut r = 0
    if i >= 0 {
        mut r = __mem_load(g_ct_vv + i * 8)
        mut a = ct_region(i, 0, g_ct_unk)
        if g_ct_rw == 1 {
            if (__mem_load(g_ct_vm + a * 8) & 1) == 1 || __mem_load(g_ct_vic + a * 8) > 0 { mut r = r | 2 }
        } else if ct_iv_hit(a, g_ct_rs, g_ct_re) == 1 { mut r = r | 2 }
    }
}

// The value of entry i is a secret (b & 1), its memory holds one (b & 2).
fn ct_put(i: i64, b: i64) (r: i64)
{
    let a: i64 = 0
    mut r = 0
    if i >= 0 {
        if (b & 1) == 1 && __mem_load(g_ct_vv + i * 8) == 0 {
            __mem_store(g_ct_vv + i * 8, 1)
            mut g_ct_grew = 1
        }
        if (b & 2) == 2 {
            mut a = ct_region(i, 0, g_ct_unk)
            if g_ct_rw == 1 {
                mut r = ct_all(a)
            } else {
                mut r = ct_iv_add(a, g_ct_rs, g_ct_re)
            }
        }
    }
}

// The key of the field name of the struct that type t is, or that t points
// to; 0 when t is no struct.
fn ct_fkey(t: i64, name: i64) (r: i64)
{
    let u: i64 = 0
    mut r = 0
    mut u = t
    if ty_kind(u) == TYK_PTR { mut u = ty_of(u) }
    if ty_kind(u) == TYK_STRUCT { mut r = str_hash(name) * 65536 + u }
}

// 1 when the node was made public with public(E).
fn ct_public(nd: i64) (r: i64)
{
    mut r = 0
    if g_ct_pub != 0 && nd > 0 {
        if eg_mget(g_ct_pub, nd) == 1 { mut r = 1 }
    }
}

// 1 for a type whose value is an address: a slice, a pointer, a string.
fn ct_is_addr(t: i64) (r: i64)
{
    mut r = 0
    if code_is_slice(t) == 1 || t == TY_STR || ty_kind(t) == TYK_PTR { mut r = 1 }
}

// The bytes of an element of the slice, string or pointer type t.
fn ct_esize(t: i64) (r: i64)
{
    mut r = 1
    if code_is_slice(t) == 1 || ty_kind(t) == TYK_PTR { mut r = ty_size(ty_of(t)) }
    if r < 1 { mut r = 1 }
}

// The value of nd when it is a number that the source says, g_ct_unk
// else.
fn ct_const(nd: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let op: i64 = 0
    mut r = g_ct_unk
    if nd > 0 {
        if ast_field(nd, g_ast_kind) == ND_INT && ast_field(nd, g_ast_a) != 1 { mut r = ast_field(nd, g_ast_val) }
        if ast_field(nd, g_ast_kind) == ND_CONV { mut r = ct_const(ast_field(nd, g_ast_a)) }
        if ast_field(nd, g_ast_kind) == ND_BINOP {
            mut op = ast_field(nd, g_ast_val)
            mut a = ct_const(ast_field(nd, g_ast_a))
            mut b = ct_const(ast_field(nd, g_ast_b))
            if a != g_ct_unk && b != g_ct_unk && a >= 0 && b >= 0 && a < 1073741824 && b < 1073741824 {
                if op == '+' { mut r = a + b }
                if op == '-' { mut r = a - b }
                if op == '*' { mut r = a * b }
                if op == OP_SHL && b < 32 { mut r = a << b }
            }
        }
    }
}

// The bytes of memory that the address nd stands for: a view, a part or
// an allocation of a size that the source says; -2 when that is not known.
fn ct_extent(nd: i64) (r: i64)
{
    let k: i64 = 0
    let n: i64 = 0
    let m: i64 = 0
    let name: i64 = 0
    let i: i64 = 0
    mut r = 0 - 2
    if nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == ND_VIEW {
            mut n = ct_const(ast_field(nd, g_ast_b))
            if n != g_ct_unk { mut r = n * ct_esize(ast_field(nd, g_ast_val)) }
        }
        if k == ND_MAKE_SLICE {
            mut n = ct_const(ast_field(nd, g_ast_a))
            if n != g_ct_unk { mut r = n * ct_esize(ast_field(nd, g_ast_val)) }
        }
        if k == ND_SUBSLICE {
            // s[a..b], s[..b], s[a..]
            mut n = ct_const(ast_field(nd, g_ast_b))
            if ast_field(nd, g_ast_b) == 0 { mut n = 0 }
            mut m = ct_const(ast_field(nd, g_ast_c))
            if ast_field(nd, g_ast_c) == 0 {
                mut m = g_ct_unk
                mut i = ct_extent(ast_field(nd, g_ast_a))
                if i >= 0 && n != g_ct_unk { mut m = i / ct_esize(ty_at(ast_field(nd, g_ast_a))) }
            }
            if n != g_ct_unk && m != g_ct_unk && m >= n { mut r = (m - n) * ct_esize(ty_at(ast_field(nd, g_ast_a))) }
        }
        if k == ND_CONV || k == ND_HEAP_COPY || k == ND_HEAP_VALUE { mut r = ct_extent(ast_field(nd, g_ast_a)) }
        if k == ND_IDENT {
            mut i = ct_name(ast_field(nd, g_ast_val))
            if i >= 0 {
                if __mem_load(g_ct_vl + i * 8) >= 0 { mut r = __mem_load(g_ct_vl + i * 8) }
            }
        }
        if k == ND_CALL {
            mut name = ast_field(nd, g_ast_val)
            if my_str_eq(name, "__alloca") + my_str_eq(name, "__malloc") + my_str_eq(name, "__os_alloc") + my_str_eq(name, "__heap_alloc") > 0 {
                if ast_field(nd, g_ast_a) > 0 {
                    mut n = ct_const(ast_field(ast_field(nd, g_ast_a), g_ast_a))
                    if n != g_ct_unk { mut r = n }
                }
            }
        }
    }
}

// --- where an address comes from --------------------------------------------

fn ct_root_add(i: i64, d: i64) (r: i64)
{
    mut r = 0
    if i >= 0 && g_ct_nroots < 64 {
        __mem_store(g_ct_roots + g_ct_nroots * 16, i)
        __mem_store(g_ct_roots + g_ct_nroots * 16 + 8, d)
        mut g_ct_nroots = g_ct_nroots + 1
    }
}

// d plus c, or not known.
fn ct_plus(d: i64, c: i64) (r: i64)
{
    mut r = g_ct_unk
    if d != g_ct_unk && c != g_ct_unk { mut r = d + c }
}

// The entries whose memory the value of nd plus d is in, each with the
// offset from it: the variables that an address is computed from by + and
// - (an address plus an offset, in this order), what a field of a struct in memory points to, the memory of a place
// whose address & takes, a global, the argument whose memory a call gives
// back; into g_ct_roots.
fn ct_roots(nd: i64, d: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let key: i64 = 0
    let c: i64 = 0
    let j: i64 = 0
    let al: i64 = 0
    mut r = 0
    if nd > 0 && ct_public(nd) == 0 {
        mut k = ast_field(nd, g_ast_kind)
        mut a = ast_field(nd, g_ast_a)
        mut b = ast_field(nd, g_ast_b)
        if k == ND_IDENT { mut r = ct_root_add(ct_name(ast_field(nd, g_ast_val)), d) }
        if k == ND_BINOP {
            // an address plus an offset: the address is the left side
            if ast_field(nd, g_ast_val) == '+' {
                if ct_const(b) != g_ct_unk {
                    mut r = ct_roots(a, ct_plus(d, ct_const(b)))
                } else if ct_const(a) != g_ct_unk {
                    mut r = ct_roots(b, ct_plus(d, ct_const(a)))
                } else {
                    mut r = ct_roots(a, g_ct_unk)
                }
            }
            if ast_field(nd, g_ast_val) == '-' {
                if ct_const(b) != g_ct_unk {
                    mut r = ct_roots(a, ct_plus(d, 0 - ct_const(b)))
                } else {
                    mut r = ct_roots(a, g_ct_unk)
                }
            }
        }
        if k == ND_CONV || k == ND_HEAP_COPY || k == ND_HEAP_VALUE || k == ND_VIEW { mut r = ct_roots(a, d) }
        if k == ND_SUBSLICE {
            mut c = ct_const(b)
            if b == 0 { mut c = 0 }
            if c != g_ct_unk { mut c = c * ct_esize(ty_at(a)) }
            mut r = ct_roots(a, ct_plus(d, c))
        }
        if k == ND_FIELD {
            if code_is_slice(ty_at(a)) == 1 || ty_at(a) == TY_STR {
                if my_str_eq(ast_field(nd, g_ast_val), "ptr") == 1 { mut r = ct_roots(a, d) }
            } else if ty_kind(ty_at(a)) == TYK_PTR {
                mut key = ct_fkey(ty_at(a), ast_field(nd, g_ast_val))
                if key != 0 { mut r = ct_root_add(ct_ref(key, 3), d) }
            } else {
                // a field of a struct value: what the value points to
                mut r = ct_roots_of(a, g_ct_unk)
            }
        }
        if k == ND_ADDR { mut r = ct_roots_of(a, d) }
        if k == ND_CALL && g_ct_callc != 0 {
            mut c = eg_mget(g_ct_callc, nd) - 1
            if c >= 0 {
                mut al = __mem_load(g_ct_ca + c * 8)
                while j < 31 && al != 0 {
                    if ((al >> j) & 1) == 1 { mut r = ct_roots(ct_arg(nd, j), g_ct_unk) }
                    mut j = j + 1
                }
            }
        }
    }
}

// The entries whose memory holds the place nd (plus d): a variable, a
// field of a struct in memory, an element, what an address points to.
fn ct_roots_of(nd: i64, d: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let key: i64 = 0
    let c: i64 = 0
    mut r = 0
    if nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        mut a = ast_field(nd, g_ast_a)
        if k == ND_IDENT { mut r = ct_roots(nd, d) }
        if k == ND_DEREF { mut r = ct_roots(a, d) }
        if k == ND_INDEX {
            mut c = ct_const(ast_field(nd, g_ast_b))
            if c != g_ct_unk { mut c = c * ct_esize(ty_at(a)) }
            mut r = ct_roots(a, ct_plus(d, c))
        }
        if k == ND_FIELD {
            if ty_kind(ty_at(a)) == TYK_PTR {
                mut key = ct_fkey(ty_at(a), ast_field(nd, g_ast_val))
                if key != 0 { mut r = ct_root_add(ct_ref(key, 1), g_ct_unk) }
            } else {
                mut r = ct_roots_of(a, g_ct_unk)
            }
        }
    }
}

// The bytes s, n of them, at the address nd hold a secret (g_ct_unk: not
// known; then all of the memory of the variable).
fn ct_mark(nd: i64, s: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    let e: i64 = 0
    let a: i64 = 0
    let ext: i64 = 0
    mut ext = ct_extent(nd)
    if s == g_ct_unk && n == g_ct_unk && ext >= 0 {
        mut r = ct_mark(nd, 0, ext)
    } else {
    mut g_ct_nroots = 0
    mut r = ct_roots(nd, 0)
    while i < g_ct_nroots {
        mut e = __mem_load(g_ct_roots + i * 16)
        mut a = ct_region(e, ct_plus(__mem_load(g_ct_roots + i * 16 + 8), s), n)
        if __mem_load(g_ct_vk + e * 8) == 1 || __mem_load(g_ct_vk + e * 8) == 2 { mut g_ct_rw = 1 }
        if g_ct_rw == 1 {
            mut r = ct_all(a)
        } else {
            mut r = ct_iv_add(a, g_ct_rs, g_ct_re)
        }
        mut i = i + 1
    }
    }
}

// The same for the place nd.
fn ct_mark_of(nd: i64) (r: i64)
{
    let i: i64 = 0
    let e: i64 = 0
    let a: i64 = 0
    mut g_ct_nroots = 0
    mut r = ct_roots_of(nd, 0)
    while i < g_ct_nroots {
        mut e = __mem_load(g_ct_roots + i * 16)
        mut a = ct_region(e, __mem_load(g_ct_roots + i * 16 + 8), g_ct_unk)
        if __mem_load(g_ct_vk + e * 8) == 1 || __mem_load(g_ct_vk + e * 8) == 2 || __mem_load(g_ct_roots + i * 16 + 8) == g_ct_unk { mut g_ct_rw = 1 }
        if g_ct_rw == 1 {
            mut r = ct_all(a)
        } else {
            mut r = ct_iv_add(a, g_ct_rs, g_ct_re)
        }
        mut i = i + 1
    }
}

// 3 when the bytes s, n of them, at the address nd may hold a secret: what
// a load from there gives.
fn ct_load(nd: i64, s: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    let e: i64 = 0
    let a: i64 = 0
    let ext: i64 = 0
    mut r = 0
    mut ext = ct_extent(nd)
    if s == g_ct_unk && n == g_ct_unk && ext >= 0 {
        mut r = ct_load(nd, 0, ext)
    } else {
        mut g_ct_nroots = 0
        mut i = ct_roots(nd, 0)
        mut i = 0
        while i < g_ct_nroots {
            mut e = __mem_load(g_ct_roots + i * 16)
            mut a = ct_region(e, ct_plus(__mem_load(g_ct_roots + i * 16 + 8), s), n)
            if g_ct_rw == 1 {
                if (__mem_load(g_ct_vm + a * 8) & 1) == 1 || __mem_load(g_ct_vic + a * 8) > 0 { mut r = 3 }
            } else if ct_iv_hit(a, g_ct_rs, g_ct_re) == 1 { mut r = 3 }
            mut i = i + 1
        }
    }
}

// The entry i is set to the value nd with the bits b: it shares the memory
// of the roots of nd, and has the size that nd says.
fn ct_set(i: i64, nd: i64, b: i64) (r: i64)
{
    let j: i64 = 0
    let ext: i64 = 0
    let old: i64 = 0
    mut r = 0
    if i >= 0 {
        mut ext = ct_extent(nd)
        mut old = __mem_load(g_ct_vl + i * 8)
        if old == 0 - 1 {
            __mem_store(g_ct_vl + i * 8, ext)
            if ext >= 0 { mut g_ct_grew = 1 }
        } else if old != ext && old != 0 - 2 {
            __mem_store(g_ct_vl + i * 8, 0 - 2)
            mut g_ct_grew = 1
        }
        mut g_ct_nroots = 0
        // a struct, a bool or a float is no address: no memory to share;
        // a global or a field of a struct type takes what the value holds,
        // but gives the variables of the value nothing back (they may
        // hold other things at other times)
        if ty_kind(ty_at(nd)) != TYK_STRUCT && ty_at(nd) != TY_BOOL && ty_is_float(ty_at(nd)) == 0 && __mem_load(g_ct_vk + i * 8) == 0 { mut r = ct_roots(nd, 0) }
        mut j = g_ct_nroots
        if j > 0 {
            // (ct_union may run ct_roots no more: the list is kept here)
            mut r = ct_set_roots(i, j)
            mut r = ct_put(i, b & 1)
        } else {
            mut r = ct_put(i, b)
        }
    }
}

fn ct_set_roots(i: i64, n: i64) (r: i64)
{
    let copy: i64 = 0
    let j: i64 = 0
    mut copy = __alloca(1024)
    while j < n {
        __mem_store(copy + j * 16, __mem_load(g_ct_roots + j * 16))
        __mem_store(copy + j * 16 + 8, __mem_load(g_ct_roots + j * 16 + 8))
        mut j = j + 1
    }
    mut j = 0
    mut r = 0
    while j < n {
        mut r = ct_union(i, __mem_load(copy + j * 16), __mem_load(copy + j * 16 + 8))
        mut j = j + 1
    }
}

// --- what the arguments of a call hold --------------------------------------
//
// A description: for each parameter (at most 31) 18 words: 1 its value is a
// secret, 2 all of its memory may hold secrets; how many ranges; 8 ranges
// of bytes from its address that hold secrets.  The first word is the
// number of parameters.

// What the memory at the address nd holds, as ranges from it, into the
// description at p (the words of one parameter).
fn ct_desc_mem(nd: i64, p: i64) (r: i64)
{
    let i: i64 = 0
    let e: i64 = 0
    let a: i64 = 0
    let o: i64 = 0
    let d: i64 = 0
    let ext: i64 = 0
    let q: i64 = 0
    let k: i64 = 0
    let s: i64 = 0
    let t: i64 = 0
    mut r = 0
    mut ext = ct_extent(nd)
    mut g_ct_nroots = 0
    mut r = ct_roots(nd, 0)
    while i < g_ct_nroots {
        mut e = __mem_load(g_ct_roots + i * 16)
        mut d = __mem_load(g_ct_roots + i * 16 + 8)
        mut a = ct_root(e)
        mut o = ct_plus(g_ct_off, d)
        if __mem_load(g_ct_vk + e * 8) == 1 || __mem_load(g_ct_vk + e * 8) == 2 { mut o = g_ct_unk }
        if (__mem_load(g_ct_vm + a * 8) & 1) == 1 || (o == g_ct_unk && __mem_load(g_ct_vic + a * 8) > 0) {
            __mem_store(p, __mem_load(p) | 2)
        } else {
            mut q = g_ct_viv + a * 128
            mut k = 0
            while k < __mem_load(g_ct_vic + a * 8) {
                mut s = __mem_load(q + k * 16) - o
                mut t = __mem_load(q + k * 16 + 8) - o
                if s < 0 { mut s = 0 }
                if ext >= 0 && t > ext { mut t = ext }
                if t > s { mut r = ct_desc_add(p, s, t) }
                mut k = k + 1
            }
        }
        mut i = i + 1
    }
}

// The bytes s to e from the address of a parameter (its words at p):
// at most 8 ranges, in order, else all of its memory.
fn ct_desc_add(p: i64, s: i64, e: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let t: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    mut r = 0
    if (__mem_load(p) & 2) == 0 {
        mut n = __mem_load(p + 8)
        mut lo = s
        mut hi = e
        while i < n {
            if __mem_load(p + 16 + i * 16) <= hi && lo <= __mem_load(p + 24 + i * 16) {
                if __mem_load(p + 16 + i * 16) < lo { mut lo = __mem_load(p + 16 + i * 16) }
                if __mem_load(p + 24 + i * 16) > hi { mut hi = __mem_load(p + 24 + i * 16) }
                mut n = n - 1
                __mem_store(p + 16 + i * 16, __mem_load(p + 16 + n * 16))
                __mem_store(p + 24 + i * 16, __mem_load(p + 24 + n * 16))
            } else {
                mut i = i + 1
            }
        }
        if n >= 8 {
            __mem_store(p, __mem_load(p) | 2)
            mut n = 0
        } else {
            __mem_store(p + 16 + n * 16, lo)
            __mem_store(p + 24 + n * 16, hi)
            mut n = n + 1
        }
        __mem_store(p + 8, n)
        // in order, so that two descriptions of the same compare equal
        mut i = 1
        while i < n {
            mut j = i
            while j > 0 && __mem_load(p + 16 + (j - 1) * 16) > __mem_load(p + 16 + j * 16) {
                mut t = __mem_load(p + 16 + j * 16)
                __mem_store(p + 16 + j * 16, __mem_load(p + 16 + (j - 1) * 16))
                __mem_store(p + 16 + (j - 1) * 16, t)
                mut t = __mem_load(p + 24 + j * 16)
                __mem_store(p + 24 + j * 16, __mem_load(p + 24 + (j - 1) * 16))
                __mem_store(p + 24 + (j - 1) * 16, t)
                mut j = j - 1
            }
            mut i = i + 1
        }
    }
}

// The description of nothing secret for n parameters, at p.
fn ct_desc_clear(p: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    __mem_store(p, n)
    while i < n * 18 {
        __mem_store(p + 8 + i * 8, 0)
        mut i = i + 1
    }
    mut r = 0
}

// 1 when the descriptions at p and q are the same.
fn ct_desc_same(p: i64, q: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    if __mem_load(p) != __mem_load(q) { mut r = 0 }
    while r == 1 && i < __mem_load(p) * 18 {
        if __mem_load(p + 8 + i * 8) != __mem_load(q + 8 + i * 8) { mut r = 0 }
        mut i = i + 1
    }
}

// What p says, added to q (both of n parameters): 1 when q grew.
fn ct_desc_join(q: i64, p: i64) (r: i64)
{
    let j: i64 = 0
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let n: i64 = 0
    mut r = 0
    mut n = __mem_load(q)
    while j < n {
        mut a = q + 8 + j * 144
        mut b = p + 8 + j * 144
        if (__mem_load(a) | __mem_load(b)) != __mem_load(a) {
            __mem_store(a, __mem_load(a) | __mem_load(b))
            if (__mem_load(a) & 2) == 2 { __mem_store(a + 8, 0) }
            mut r = 1
        }
        mut k = 0
        while k < __mem_load(b + 8) && (__mem_load(a) & 2) == 0 {
            if ct_desc_has(a, __mem_load(b + 16 + k * 16), __mem_load(b + 24 + k * 16)) == 0 {
                mut r = 1
                mut k = ct_desc_add(a, __mem_load(b + 16 + k * 16), __mem_load(b + 24 + k * 16)) + k
            }
            mut k = k + 1
        }
        mut j = j + 1
    }
}

// 1 when the bytes s to e are in a range of the parameter at a.
fn ct_desc_has(a: i64, s: i64, e: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    while k < __mem_load(a + 8) {
        if __mem_load(a + 16 + k * 16) <= s && e <= __mem_load(a + 24 + k * 16) { mut r = 1 }
        mut k = k + 1
    }
}

// The bits of the parameters (for ct_ck): 2j value, 2j+1 memory.
fn ct_desc_bits(p: i64) (r: i64)
{
    let j: i64 = 0
    mut r = 0
    while j < __mem_load(p) {
        if (__mem_load(p + 8 + j * 144) & 1) == 1 { mut r = r | (1 << (j * 2)) }
        if (__mem_load(p + 8 + j * 144) & 2) == 2 || __mem_load(p + 16 + j * 144) > 0 { mut r = r | (1 << (j * 2 + 1)) }
        mut j = j + 1
    }
}

fn ct_desc_copy(p: i64) (r: i64)
{
    let i: i64 = 0
    mut r = malloc(__mem_load(p) * 144 + 8)
    while i < __mem_load(p) * 18 + 1 {
        __mem_store(r + i * 8, __mem_load(p + i * 8))
        mut i = i + 1
    }
}

// --- leaks --------------------------------------------------------------------

// "FILE: line N" or "line N" on stderr.
fn ct_place(line: i64) (r: i64)
{
    if (line >> 24) > 0 {
        mut r = err_puts(file_of(line))
        mut r = err_puts(": ")
    }
    mut r = err_puts("line ")
    mut r = err_num(line_of(line))
}

// An arm c of a match of patterns (=== Patterns ===) on a value that
// holds x: its names hold what the value holds, and a guard that reads a
// secret decides on it.
fn ct_arm(c: i64, x: i64) (r: i64)
{
    let q: i64 = 0
    let y: i64 = 0
    mut r = 0
    mut q = pt_binds(ast_field(c, g_ast_c), 0)
    while q > 0 {
        mut r = ct_put(ct_name(ast_field(ast_field(q, g_ast_a), g_ast_val)), x)
        mut q = ast_field(q, g_ast_b)
    }
    if ast_field(c, g_ast_a) > 0 {
        mut y = ct_expr(ast_field(c, g_ast_a))
        if (y & 1) == 1 { mut r = ct_leak(ast_field(c, g_ast_a), "a guard of a match on a secret") }
    }
    mut r = 0
}

// The names of the pattern of the arm c, among the variables.
fn ct_arm_decl(c: i64) (r: i64)
{
    let q: i64 = 0
    mut r = 0
    mut q = pt_binds(ast_field(c, g_ast_c), 0)
    while q > 0 {
        mut r = ct_ref(str_hash(ast_field(ast_field(q, g_ast_a), g_ast_val)), 0)
        mut q = ast_field(q, g_ast_b)
    }
    mut r = 0
}

// The time depends on a secret at nd: in the last turn, a leak to say.
fn ct_leak(nd: i64, what: string) (r: i64)
{
    mut r = 0
    if g_ct_say == 1 && eg_mget(g_ct_said, nd) < 0 && g_ct_nl < 4096 {
        mut r = eg_mput(g_ct_said, nd, 1)
        __mem_store(g_ct_lw + g_ct_nl * 24, nd)
        __mem_store(g_ct_lw + g_ct_nl * 24 + 8, what)
        __mem_store(g_ct_lw + g_ct_nl * 24 + 16, g_ct_cur)
        mut g_ct_nl = g_ct_nl + 1
    }
}

// The leaks, in the order of the source: errors, each with the calls that
// brought the secret there.
fn ct_say() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let t: i64 = 0
    let w: i64 = 0
    let nd: i64 = 0
    let c: i64 = 0
    let n: i64 = 0
    let p: i64 = 0
    let f: i64 = 0
    mut r = 0
    mut i = 1
    while i < g_ct_nl {
        mut j = i
        while j > 0 && ast_line(__mem_load(g_ct_lw + (j - 1) * 24)) > ast_line(__mem_load(g_ct_lw + j * 24)) {
            mut w = 0
            while w < 3 {
                mut t = __mem_load(g_ct_lw + (j - 1) * 24 + w * 8)
                __mem_store(g_ct_lw + (j - 1) * 24 + w * 8, __mem_load(g_ct_lw + j * 24 + w * 8))
                __mem_store(g_ct_lw + j * 24 + w * 8, t)
                mut w = w + 1
            }
            mut j = j - 1
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_ct_nl {
        mut nd = __mem_load(g_ct_lw + i * 24)
        mut c = __mem_load(g_ct_lw + i * 24 + 16)
        mut r = error_at(ast_line(nd), vc_cat3(__mem_load(g_ct_lw + i * 24 + 8), ", in ", ast_field(__mem_load(g_ct_cf + c * 8), g_ast_val)), 0)
        if __mem_load(g_ct_cfrom + c * 8) < 0 && ct_declared(__mem_load(g_ct_cf + c * 8)) == 0 {
            mut r = err_puts("  the secret comes from a field of a struct, a global, or what a call gave back\n")
        }
        mut n = 0
        while c >= 0 && n < 6 {
            mut f = __mem_load(g_ct_cf + c * 8)
            mut p = __mem_load(g_ct_cfrom + c * 8)
            if p >= 0 {
                mut r = err_puts("  ")
                mut r = err_puts(ast_field(f, g_ast_val))
                mut r = err_puts(" has a secret in ")
                mut r = err_puts(__mem_load(g_ct_cpar + c * 8))
                mut r = err_puts(" from ")
                mut r = err_puts(ast_field(__mem_load(g_ct_cf + p * 8), g_ast_val))
                mut r = err_puts(" (")
                mut r = ct_place(__mem_load(g_ct_cline + c * 8))
                mut r = err_puts(")\n")
            } else if ct_declared(f) != 0 {
                mut r = err_puts("  ")
                mut r = err_puts(ast_field(f, g_ast_val))
                mut r = err_puts(" says secret ")
                mut r = ct_say_names(f)
                mut r = err_puts("\n")
            }
            mut c = p
            mut n = n + 1
        }
        mut i = i + 1
    }
}

// The names after secret of the function f, on stderr.
fn ct_say_names(f: i64) (r: i64)
{
    let c: i64 = 0
    let n: i64 = 0
    mut r = 0
    if f < g_ast_cap { mut c = __mem_load(g_fn_contract + f * 8) }
    while c > 0 {
        if ast_field(c, g_ast_val) == CONTRACT_SECRET {
            if n > 0 { mut r = err_puts(", ") }
            mut r = err_puts(ast_field(ast_field(c, g_ast_a), g_ast_val))
            mut n = n + 1
        }
        mut c = ast_field(c, g_ast_b)
    }
}

// --- contexts -------------------------------------------------------------------

// The bits of the parameters that the function f says are secret: 2j its
// value, 2j+1 its memory.
fn ct_declared(f: i64) (r: i64)
{
    let c: i64 = 0
    let p: i64 = 0
    let j: i64 = 0
    let name: i64 = 0
    mut r = 0
    if f < g_ast_cap { mut c = __mem_load(g_fn_contract + f * 8) }
    while c > 0 {
        if ast_field(c, g_ast_val) == CONTRACT_SECRET {
            mut name = ast_field(ast_field(c, g_ast_a), g_ast_val)
            mut p = ast_field(f, g_ast_a)
            mut j = 0
            while p > 0 {
                if extract_name(p) != 0 && j < 31 {
                    if my_str_eq(extract_name(p), name) == 1 {
                        if ct_is_addr(extract_type(p)) == 1 {
                            mut r = r | (1 << (j * 2 + 1))
                        } else {
                            mut r = r | (1 << (j * 2))
                        }
                    }
                }
                mut j = j + 1
                mut p = extract_next(p)
            }
        }
        mut c = ast_field(c, g_ast_b)
    }
}

// The number of parameters of f (at most 31).
fn ct_nparams(f: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0
    mut p = ast_field(f, g_ast_a)
    while p > 0 && r < 31 {
        mut r = r + 1
        mut p = extract_next(p)
    }
}

// The context of the function f whose arguments hold what the description
// d says, a new one when there is none (from: the context that calls, at
// line; par: the name of its first secret parameter).
fn ct_ctx(f: i64, d: i64, from: i64, line: i64, par: i64) (r: i64)
{
    let c: i64 = 0
    let last: i64 = 0
    let n: i64 = 0
    let j: i64 = 0
    let dec: i64 = 0
    // what f says is secret
    mut dec = ct_declared(f)
    while j < __mem_load(d) {
        if ((dec >> (j * 2)) & 1) == 1 { __mem_store(d + 8 + j * 144, __mem_load(d + 8 + j * 144) | 1) }
        if ((dec >> (j * 2 + 1)) & 1) == 1 {
            __mem_store(d + 8 + j * 144, __mem_load(d + 8 + j * 144) | 2)
            __mem_store(d + 16 + j * 144, 0)
        }
        mut j = j + 1
    }
    mut r = 0 - 1
    mut c = eg_mget(g_ct_first, f) - 1
    while c >= 0 && r < 0 {
        if ct_desc_same(__mem_load(g_ct_cd + c * 8), d) == 1 { mut r = c }
        mut last = c
        mut n = n + 1
        mut c = __mem_load(g_ct_cnext + c * 8)
    }
    if r < 0 && n >= 16 {
        // too many: what all of them say, with all of the memory of a
        // parameter whose memory holds a secret in one of them
        mut c = eg_mget(g_ct_first, f) - 1
        while c >= 0 {
            mut j = 0
            while j < __mem_load(d) {
                __mem_store(d + 8 + j * 144, __mem_load(d + 8 + j * 144) | __mem_load(__mem_load(g_ct_cd + c * 8) + 8 + j * 144))
                if __mem_load(__mem_load(g_ct_cd + c * 8) + 16 + j * 144) > 0 { __mem_store(d + 8 + j * 144, __mem_load(d + 8 + j * 144) | 2) }
                mut j = j + 1
            }
            mut c = __mem_load(g_ct_cnext + c * 8)
        }
        mut j = 0
        while j < __mem_load(d) {
            if __mem_load(d + 16 + j * 144) > 0 { __mem_store(d + 8 + j * 144, __mem_load(d + 8 + j * 144) | 2) }
            __mem_store(d + 16 + j * 144, 0)
            mut j = j + 1
        }
        mut c = eg_mget(g_ct_first, f) - 1
        while c >= 0 && r < 0 {
            if ct_desc_same(__mem_load(g_ct_cd + c * 8), d) == 1 { mut r = c }
            mut c = __mem_load(g_ct_cnext + c * 8)
        }
    }
    if r < 0 {
        if g_ct_nc >= g_ct_ccap {
            mut g_ct_cf = grow_table(g_ct_cf, g_ct_ccap * 8)
            mut g_ct_ck = grow_table(g_ct_ck, g_ct_ccap * 8)
            mut g_ct_cd = grow_table(g_ct_cd, g_ct_ccap * 8)
            mut g_ct_cr = grow_table(g_ct_cr, g_ct_ccap * 8)
            mut g_ct_co = grow_table(g_ct_co, g_ct_ccap * 8)
            mut g_ct_ca = grow_table(g_ct_ca, g_ct_ccap * 8)
            mut g_ct_cfrom = grow_table(g_ct_cfrom, g_ct_ccap * 8)
            mut g_ct_cline = grow_table(g_ct_cline, g_ct_ccap * 8)
            mut g_ct_cpar = grow_table(g_ct_cpar, g_ct_ccap * 8)
            mut g_ct_cnext = grow_table(g_ct_cnext, g_ct_ccap * 8)
            mut g_ct_ccap = g_ct_ccap * 2
        }
        mut r = g_ct_nc
        mut g_ct_nc = g_ct_nc + 1
        __mem_store(g_ct_cf + r * 8, f)
        __mem_store(g_ct_cd + r * 8, ct_desc_copy(d))
        __mem_store(g_ct_ck + r * 8, ct_desc_bits(d))
        __mem_store(g_ct_cr + r * 8, 0)
        mut j = malloc(__mem_load(d) * 144 + 8)
        mut j = j + ct_desc_clear(j, __mem_load(d))
        __mem_store(g_ct_co + r * 8, j)
        __mem_store(g_ct_ca + r * 8, 0)
        __mem_store(g_ct_cfrom + r * 8, from)
        __mem_store(g_ct_cline + r * 8, line)
        __mem_store(g_ct_cpar + r * 8, par)
        __mem_store(g_ct_cnext + r * 8, 0 - 1)
        if n == 0 {
            mut n = eg_mput(g_ct_first, f, r + 1)
        } else {
            __mem_store(g_ct_cnext + last * 8, r)
        }
        mut g_ct_changed = 1
    }
}

// --- expressions --------------------------------------------------------------

// The bits of the value of nd (1 a secret, 2 its memory holds one), and
// its leaks.
fn ct_expr(nd: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let x: i64 = 0
    let y: i64 = 0
    let op: i64 = 0
    let w: i64 = 0
    mut r = 0
    if nd > 0 {
    mut k = ast_field(nd, g_ast_kind)
    mut a = ast_field(nd, g_ast_a)
    mut b = ast_field(nd, g_ast_b)
    if k == ND_IDENT { mut r = ct_bits(ct_name(ast_field(nd, g_ast_val))) }
    if k == ND_BINOP {
        mut op = ast_field(nd, g_ast_val)
        mut x = ct_expr(a)
        if (op == OP_AND_AND || op == OP_OR_OR) && (x & 1) == 1 && g_ct_kern == 0 {
            if op == OP_AND_AND { mut r = ct_leak(nd, "&& on a secret (the right side runs for some values only)") }
            if op == OP_OR_OR { mut r = ct_leak(nd, "|| on a secret (the right side runs for some values only)") }
        }
        mut y = ct_expr(b)
        mut r = (x | y) & 1
        if (op == '/' || op == '%') && r == 1 {
            if op == '/' { mut r = ct_leak(nd, "/ on a secret (division takes longer for some numbers)") }
            if op == '%' { mut r = ct_leak(nd, "% on a secret (division takes longer for some numbers)") }
            mut r = 1
        }
        if ty_at(a) == TY_STR && ty_at(b) == TY_STR && (x | y) != 0 {
            mut r = ct_leak(nd, "strings with a secret compared (the compare stops at the first difference)")
            mut r = 1
        }
        if op == '+' || op == '-' || op == '*' || op == '&' || op == '|' || op == '^' || op == OP_SHL || op == OP_SHR {
            mut r = x | y
        }
    }
    if k == ND_UNOP { mut r = ct_expr(a) }
    if k == ND_CALL { mut r = ct_call(nd) }
    if k == ND_FIELD { mut r = ct_field(nd) }
    if k == ND_INDEX { mut r = ct_index(nd) }
    if k == ND_SUBSLICE {
        mut x = ct_expr(a)
        mut y = ct_expr(b) | ct_expr(ast_field(nd, g_ast_c))
        if (y & 1) == 1 { mut r = ct_leak(nd, "a part of a slice with a secret bound") }
        mut r = x
    }
    if k == ND_CONV || k == ND_HEAP_COPY || k == ND_HEAP_VALUE || k == ND_SEND_COPY || k == ND_AWAIT { mut r = ct_expr(a) }
    if k == ND_DEREF {
        mut x = ct_expr(a)
        if (x & 1) == 1 { mut r = ct_leak(nd, "an address from a secret") }
        mut r = ct_load(a, 0, g_ct_unk)
    }
    if k == ND_ADDR { mut r = ct_addr(nd) }
    if k == ND_STRUCT_LIT {
        mut w = a
        while w > 0 {
            mut r = r | ct_expr(ast_field(ast_field(w, g_ast_a), g_ast_b))
            mut w = ast_field(w, g_ast_b)
        }
    }
    if k == ND_MAKE_SLICE {
        if (ct_expr(a) & 1) == 1 { mut r = ct_leak(nd, "memory of a secret size") }
        mut r = 0
    }
    if k == ND_VIEW {
        mut x = ct_expr(a)
        if (ct_expr(b) & 1) == 1 { mut r = ct_leak(nd, "a view of a secret length") }
        mut r = x
    }
    if k == ND_SLICE_LIT {
        mut w = a
        while w > 0 {
            if ct_expr(ast_field(w, g_ast_a)) != 0 { mut r = 2 }
            mut w = ast_field(w, g_ast_b)
        }
    }
    if k == ND_TRY {
        mut r = ct_expr(a)
        if (r & 1) == 1 { mut r = ct_leak(nd, "? on a secret") }
        mut r = ct_expr(a)
    }
    if k == ND_YIELD {
        if ct_expr(a) != 0 { mut r = ct_leak(nd, "a secret goes out with yield, which the checker does not follow") }
        mut r = 0
    }
    if k == ND_CLOSURE { mut r = ct_stmt(b) }
    if k == ND_ASSIGN { mut r = ct_stmt(nd) }
    if ct_public(nd) == 1 { mut r = 0 }
    }
}

// s.f: a field of a struct in memory holds a secret when one went into
// that field of that type of struct, or into its memory; of a struct
// value, when the value is one; s.len and s.ptr of a slice.
fn ct_field(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let x: i64 = 0
    let key: i64 = 0
    let name: i64 = 0
    mut a = ast_field(nd, g_ast_a)
    mut name = ast_field(nd, g_ast_val)
    mut t = ty_at(a)
    mut x = ct_expr(a)
    mut r = x
    if code_is_slice(t) == 1 || t == TY_STR {
        if my_str_eq(name, "ptr") == 0 { mut r = x & 1 }
    } else if ty_kind(t) == TYK_PTR {
        if (x & 1) == 1 { mut r = ct_leak(nd, "an address from a secret") }
        mut r = ct_load(a, 0, g_ct_unk)
        mut key = ct_fkey(t, name)
        if key != 0 {
            if (ct_bits(ct_ref(key, 1)) & 2) == 2 { mut r = r | 1 }
            if (ct_bits(ct_ref(key, 3)) & 2) == 2 { mut r = r | 2 }
        }
    }
}

// s[i]: a load at an address that the index gives.
fn ct_index(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let x: i64 = 0
    let y: i64 = 0
    let c: i64 = 0
    let es: i64 = 0
    mut a = ast_field(nd, g_ast_a)
    mut t = ty_at(a)
    mut x = ct_expr(a)
    mut y = ct_expr(ast_field(nd, g_ast_b))
    if (y & 1) == 1 { mut r = ct_leak(nd, "an index that is a secret (the cache tells which element is read)") }
    if ct_is_addr(t) == 1 {
        if (x & 1) == 1 { mut r = ct_leak(nd, "an address from a secret") }
        mut es = ct_esize(t)
        mut c = ct_const(ast_field(nd, g_ast_b))
        if c != g_ct_unk {
            mut r = ct_load(a, c * es, es)
        } else {
            mut r = ct_load(a, g_ct_unk, g_ct_unk)
        }
    } else {
        mut r = x | (y & 1)
    }
}

// &X: memory that holds X.
fn ct_addr(nd: i64) (r: i64)
{
    let a: i64 = 0
    let x: i64 = 0
    mut a = ast_field(nd, g_ast_a)
    mut r = 0
    mut x = ct_expr(a)
    if x != 0 { mut r = 2 }
}

// --- calls ------------------------------------------------------------------

// The argument number j (from 0) of the call nd, 0 without.
fn ct_arg(nd: i64, j: i64) (r: i64)
{
    let args: i64 = 0
    let i: i64 = 0
    mut r = 0
    mut args = ast_field(nd, g_ast_a)
    while args > 0 && i < j {
        mut args = ast_field(args, g_ast_b)
        mut i = i + 1
    }
    if args > 0 { mut r = ast_field(args, g_ast_a) }
}

fn ct_call(nd: i64) (r: i64)
{
    let name: i64 = 0
    let f: i64 = 0
    let args: i64 = 0
    let x: i64 = 0
    let all: i64 = 0
    let v: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut r = 0
    mut f = eg_mget(g_ck_fns, str_hash(name))
    if f > 0 && ct_find(str_hash(name), 0) < 0 {
        if ast_field(f, g_ast_kind) == ND_FUNC { mut r = ct_call_fn(nd, f) }
        if ast_field(f, g_ast_kind) != ND_FUNC {
            mut args = ast_field(nd, g_ast_a)
            while args > 0 {
                if ct_expr(ast_field(args, g_ast_a)) != 0 { mut v = 1 }
                mut args = ast_field(args, g_ast_b)
            }
            if v == 1 { mut r = ct_leak(nd, "a secret goes to a coroutine, which the checker does not follow") }
            mut r = 0
        }
    } else {
        // the bits of every argument
        mut args = ast_field(nd, g_ast_a)
        while args > 0 {
            mut x = ct_expr(ast_field(args, g_ast_a))
            mut all = all | x
            mut args = ast_field(args, g_ast_b)
        }
        if ct_find(str_hash(name), 0) >= 0 || my_str_eq(name, "__call_fn") == 1 {
            if all != 0 { mut r = ct_leak(nd, "a secret goes to a call through a function value, which the checker does not follow") }
            mut r = 0
        } else {
            mut r = ct_builtin(nd, name, all)
        }
    }
}

// The index argument j of the call nd as an offset, g_ct_unk when it is
// not a number of the source.
fn ct_arg_const(nd: i64, j: i64) (r: i64)
{
    mut r = ct_const(ct_arg(nd, j))
}

// The builtins and the parts of kernels.
fn ct_builtin(nd: i64, name: i64, all: i64) (r: i64)
{
    let x: i64 = 0
    let y: i64 = 0
    let known: i64 = 0
    let n: i64 = 0
    mut r = 0
    if my_str_eq(name, "__mem_load") + my_str_eq(name, "__mem_load_f32") + my_str_eq(name, "__mem_load_bf16") + my_str_eq(name, "__atomic_load") + my_str_eq(name, "__prefetch") > 0 {
        mut known = 1
        mut x = ct_expr(ct_arg(nd, 0))
        if (x & 1) == 1 { mut r = ct_leak(nd, "an address from a secret (the cache tells which memory is read)") }
        mut n = 8
        if my_str_eq(name, "__mem_load_f32") == 1 { mut n = 4 }
        if my_str_eq(name, "__mem_load_bf16") == 1 { mut n = 2 }
        mut r = ct_load(ct_arg(nd, 0), 0, n)
    }
    if my_str_eq(name, "__byte_load") + my_str_eq(name, "__str_at") + my_str_eq(name, "load") > 0 {
        mut known = 1
        mut x = ct_expr(ct_arg(nd, 0))
        mut y = ct_expr(ct_arg(nd, 1))
        if ((x | y) & 1) == 1 { mut r = ct_leak(nd, "an address from a secret (the cache tells which memory is read)") }
        if my_str_eq(name, "load") == 1 {
            mut r = ct_load(ct_arg(nd, 0), g_ct_unk, g_ct_unk)
        } else {
            mut r = ct_load(ct_arg(nd, 0), ct_arg_const(nd, 1), 1)
        }
    }
    if my_str_eq(name, "__mem_store") + my_str_eq(name, "__mem_store_f32") + my_str_eq(name, "__atomic_store") + my_str_eq(name, "__atomic_add") + my_str_eq(name, "__atomic_swap") > 0 {
        mut known = 1
        mut x = ct_expr(ct_arg(nd, 0))
        mut y = ct_expr(ct_arg(nd, 1))
        if (x & 1) == 1 { mut r = ct_leak(nd, "an address from a secret (the cache tells which memory is written)") }
        mut n = 8
        if my_str_eq(name, "__mem_store_f32") == 1 { mut n = 4 }
        if y != 0 { mut r = ct_mark(ct_arg(nd, 0), 0, n) }
        mut r = 0
    }
    if my_str_eq(name, "__byte_store") + my_str_eq(name, "store") > 0 {
        mut known = 1
        mut x = ct_expr(ct_arg(nd, 0))
        mut y = ct_expr(ct_arg(nd, 1))
        if ((x | y) & 1) == 1 { mut r = ct_leak(nd, "an address from a secret (the cache tells which memory is written)") }
        if ct_expr(ct_arg(nd, 2)) != 0 {
            if my_str_eq(name, "store") == 1 {
                mut r = ct_mark(ct_arg(nd, 0), g_ct_unk, g_ct_unk)
            } else {
                mut r = ct_mark(ct_arg(nd, 0), ct_arg_const(nd, 1), 1)
            }
        }
        mut r = 0
    }
    if my_str_eq(name, "__malloc") + my_str_eq(name, "__alloca") + my_str_eq(name, "__os_alloc") + my_str_eq(name, "__heap_alloc") + my_str_eq(name, "__arena_take") + my_str_eq(name, "__region_alloc") + my_str_eq(name, "__slab_alloc") + my_str_eq(name, "make") > 0 {
        mut known = 1
        if (all & 1) == 1 { mut r = ct_leak(nd, "memory of a secret size") }
        mut r = 0
    }
    if my_str_eq(name, "__release") + my_str_eq(name, "__os_release") + my_str_eq(name, "__heap_free") + my_str_eq(name, "__free_slice") + my_str_eq(name, "free") + my_str_eq(name, "__arena_free") + my_str_eq(name, "__slab_free") + my_str_eq(name, "__fence") > 0 {
        mut known = 1
        if (all & 1) == 1 { mut r = ct_leak(nd, "memory of a secret size") }
        mut r = 0
    }
    if my_str_eq(name, "__os_read") + my_str_eq(name, "__os_write") + my_str_eq(name, "__socket_send") + my_str_eq(name, "__socket_recv") + my_str_eq(name, "__os_entropy") + my_str_eq(name, "__random") + my_str_eq(name, "__clock_ns") + my_str_eq(name, "__time_ns") + my_str_eq(name, "__os_time") > 0 {
        // what is written goes out as it is; the number of bytes may not
        // be a secret
        mut known = 1
        if (all & 1) == 1 { mut r = ct_leak(nd, vc_cat("a secret goes to ", name)) }
        mut r = 0
    }
    if vec_code(name) > 0 {
        // a vector of the number, or of the numbers
        mut known = 1
        mut r = all & 1
    }
    if my_str_eq(name, "rotl") + my_str_eq(name, "min") + my_str_eq(name, "max") + my_str_eq(name, "hadd") + my_str_eq(name, "hmax") + my_str_eq(name, "dot4") + my_str_eq(name, "sum") + my_str_eq(name, "len") + my_str_eq(name, "__size_of") + my_str_eq(name, "__f64_bits") + my_str_eq(name, "__f64_from_bits") + my_str_eq(name, "__f2i") + my_str_eq(name, "__i2f") + my_str_eq(name, "__fadd") + my_str_eq(name, "__fsub") + my_str_eq(name, "__fmul") + my_str_eq(name, "__hash") + my_str_eq(name, "__region_arena") > 0 {
        mut known = 1
        mut r = all & 1
        if my_str_eq(name, "len") == 1 { mut r = 0 }
    }
    if my_str_eq(name, "__chan_send") + my_str_eq(name, "__chan_send_b") + my_str_eq(name, "__chan_send_n") > 0 {
        mut known = 1
        if (all & 3) != 0 { mut r = ct_leak(nd, "a secret goes into a channel, which the checker does not follow") }
        mut r = 0
    }
    if my_str_eq(name, "__chan_recv") + my_str_eq(name, "__chan_recv_b") + my_str_eq(name, "__chan_recv_n") + my_str_eq(name, "__chan_create") + my_str_eq(name, "__chan_close") + my_str_eq(name, "__chan_wait_recv") + my_str_eq(name, "__chan_take") + my_str_eq(name, "__chan_len") + my_str_eq(name, "__io_wait") + my_str_eq(name, "__io_wait_until") + my_str_eq(name, "__bounds_fail") > 0 {
        mut known = 1
        if (all & 1) == 1 { mut r = ct_leak(nd, vc_cat("a secret goes to ", name)) }
        mut r = 0
    }
    if known == 0 {
        if (all & 1) == 1 { mut r = ct_leak(nd, vc_cat3("a secret goes to ", name, ", which the checker does not follow")) }
        if (all & 2) == 2 && (my_str_eq(name, "print") + my_str_eq(name, "println") + my_str_eq(name, "puts") + my_str_eq(name, "__print_str") + my_str_eq(name, "__print_str_ln") + my_str_eq(name, "__str_len") + my_str_eq(name, "__str_eq") + my_str_eq(name, "__str_cmp") + my_str_eq(name, "__str_cat") + my_str_eq(name, "__hash_str") > 0) {
            mut r = ct_leak(nd, vc_cat3("a secret goes to ", name, ", which the checker does not follow"))
        }
        mut r = all
    }
}

// A call of the function f of the program: its context for what the
// arguments hold.  After it, its results and the memory of its arguments
// hold what the context says; the argument of a parameter that f says is
// secret is one here.
fn ct_call_fn(nd: i64, f: i64) (r: i64)
{
    let args: i64 = 0
    let p: i64 = 0
    let j: i64 = 0
    let x: i64 = 0
    let dec: i64 = 0
    let par: i64 = 0
    let c: i64 = 0
    let e: i64 = 0
    let out: i64 = 0
    let d: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let q: i64 = 0
    mut dec = ct_declared(f)
    mut n = ct_nparams(f)
    mut d = __alloca(4480)
    mut r = ct_desc_clear(d, n)
    mut args = ast_field(nd, g_ast_a)
    mut p = ast_field(f, g_ast_a)
    while args > 0 {
        mut e = ast_field(args, g_ast_a)
        mut x = ct_expr(e)
        if j < n {
            // a parameter that f says is secret: the argument is one here
            if ((dec >> (j * 2)) & 1) == 1 && ast_field(e, g_ast_kind) == ND_IDENT && ct_public(e) == 0 {
                mut r = ct_put(ct_name(ast_field(e, g_ast_val)), 1)
            }
            if ((dec >> (j * 2 + 1)) & 1) == 1 && ct_public(e) == 0 {
                mut r = ct_mark(e, g_ct_unk, g_ct_unk)
            }
            __mem_store(d + 8 + j * 144, x & 1)
            if ct_public(e) == 0 { mut r = ct_desc_mem(e, d + 8 + j * 144) }
            if (__mem_load(d + 8 + j * 144) != 0 || __mem_load(d + 16 + j * 144) > 0) && par == 0 && p > 0 { mut par = extract_name(p) }
        }
        mut j = j + 1
        if p > 0 { mut p = extract_next(p) }
        mut args = ast_field(args, g_ast_b)
    }
    mut c = ct_ctx(f, d, g_ct_cur, ast_line(nd), par)
    if g_ct_callc != 0 { mut e = eg_mput(g_ct_callc, nd, c + 1) }
    mut r = __mem_load(g_ct_cr + c * 8)
    mut out = __mem_load(g_ct_co + c * 8)
    // the memory of the arguments after the call
    mut j = 0
    mut args = ast_field(nd, g_ast_a)
    while args > 0 && j < n {
        mut e = ast_field(args, g_ast_a)
        mut q = out + 8 + j * 144
        if (__mem_load(q) & 2) == 2 {
            mut x = ct_mark(e, g_ct_unk, g_ct_unk)
        } else {
            mut k = 0
            while k < __mem_load(q + 8) {
                mut x = ct_mark(e, __mem_load(q + 16 + k * 16), __mem_load(q + 24 + k * 16) - __mem_load(q + 16 + k * 16))
                mut k = k + 1
            }
        }
        mut j = j + 1
        mut args = ast_field(args, g_ast_b)
    }
}

// --- statements ---------------------------------------------------------------

fn ct_stmt(nd: i64) (r: i64)
{
    let k: i64 = 0
    let cur: i64 = 0
    let one: i64 = 0
    let x: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let id: i64 = 0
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
                if one > 0 { mut r = ct_stmt(one) }
            }
        } else if k == ND_LET {
            if ast_field(nd, g_ast_b) > 0 {
                mut x = ct_expr(ast_field(nd, g_ast_b))
                mut r = ct_set(ct_name(ast_field(nd, g_ast_val)), ast_field(nd, g_ast_b), x)
            }
        } else if k == ND_ASSIGN {
            mut r = ct_store(nd)
        } else if k == ND_IF {
            // (at the condition: its line is that of the if)
            if (ct_expr(ast_field(nd, g_ast_a)) & 1) == 1 { mut r = ct_leak(ast_field(nd, g_ast_a), "an if on a secret") }
            mut r = ct_stmt(ast_field(nd, g_ast_b))
            mut r = ct_stmt(ast_field(nd, g_ast_c))
        } else if k == ND_WHILE {
            if (ct_expr(ast_field(nd, g_ast_a)) & 1) == 1 { mut r = ct_leak(ast_field(nd, g_ast_a), "a while on a secret") }
            mut r = ct_stmt(ast_field(nd, g_ast_b))
        } else if k == ND_FOR {
            if ast_field(nd, g_ast_b) == 0 {
                mut x = ct_expr(ast_field(nd, g_ast_a))
                if (x & 1) == 1 { mut r = ct_leak(ast_field(nd, g_ast_a), "a for over a slice of a secret length") }
                mut r = ct_put(ct_name(ast_field(nd, g_ast_val)), ct_load(ast_field(nd, g_ast_a), g_ct_unk, g_ct_unk))
            } else {
                mut x = ct_expr(ast_field(nd, g_ast_a)) | ct_expr(ast_field(nd, g_ast_b))
                if (x & 1) == 1 { mut r = ct_leak(ast_field(nd, g_ast_b), "a for up to a secret") }
            }
            mut r = ct_stmt(ast_field(nd, g_ast_c))
        } else if k == ND_RETURN {
            if ast_field(nd, g_ast_a) > 0 && g_ct_rets > 0 && extract_name(g_ct_rets) != 0 {
                mut x = ct_expr(ast_field(nd, g_ast_a))
                mut r = ct_set(ct_name(extract_name(g_ct_rets)), ast_field(nd, g_ast_a), x)
            }
        } else if k == ND_MATCH {
            mut x = ct_expr(ast_field(nd, g_ast_a))
            if (x & 1) == 1 { mut r = ct_leak(ast_field(nd, g_ast_a), "a match on a secret") }
            mut w = ast_field(nd, g_ast_b)
            while w > 0 {
                mut c = ast_field(w, g_ast_a)
                if pt_rich(c) == 1 {
                    mut r = ct_arm(c, x)
                } else if ast_field(c, g_ast_a) != 0 {
                    mut r = ct_put(ct_name(ast_field(c, g_ast_a)), x)
                }
                mut r = ct_stmt(ast_field(c, g_ast_b))
                mut w = ast_field(w, g_ast_b)
            }
        } else if k == ND_REGION {
            mut r = ct_stmt(ast_field(nd, g_ast_a))
        } else if k == ND_CONTRACT {
            // a check that holds (or stops the program) tells nothing
            if ast_field(nd, g_ast_val) == CONTRACT_ASSERT { mut x = ct_expr(ast_field(nd, g_ast_a)) }
        } else if k == ND_LET_MULTI {
            mut x = ct_expr(ast_field(nd, g_ast_b))
            mut w = ast_field(nd, g_ast_a)
            while w > 0 {
                mut id = ast_field(w, g_ast_a)
                if my_str_eq(ast_field(id, g_ast_val), "_") == 0 { mut r = ct_put(ct_name(ast_field(id, g_ast_val)), x) }
                mut w = ast_field(w, g_ast_b)
            }
        } else if k == ND_BREAK || k == ND_CONTINUE || k == ND_FUNC || k == ND_CORO {
            mut r = 0
        } else {
            mut x = ct_expr(nd)
        }
    }
}

// mut PLACE = VALUE: an element, a field, what an address points to.
fn ct_store(nd: i64) (r: i64)
{
    let p: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    let x: i64 = 0
    let y: i64 = 0
    let base: i64 = 0
    let key: i64 = 0
    let c: i64 = 0
    let es: i64 = 0
    mut p = ast_field(nd, g_ast_a)
    mut k = ast_field(p, g_ast_kind)
    mut v = ct_expr(ast_field(nd, g_ast_b))
    mut r = 0
    if k == ND_IDENT {
        mut r = ct_set(ct_name(ast_field(p, g_ast_val)), ast_field(nd, g_ast_b), v)
    }
    if k == ND_INDEX {
        mut base = ast_field(p, g_ast_a)
        mut x = ct_expr(base)
        mut y = ct_expr(ast_field(p, g_ast_b))
        if (y & 1) == 1 { mut r = ct_leak(p, "an index that is a secret (the cache tells which element is written)") }
        if ct_is_addr(ty_at(base)) == 1 {
            if (x & 1) == 1 { mut r = ct_leak(p, "an address from a secret") }
            if v != 0 {
                mut es = ct_esize(ty_at(base))
                mut c = ct_const(ast_field(p, g_ast_b))
                if c != g_ct_unk {
                    mut r = ct_mark(base, c * es, es)
                } else {
                    mut r = ct_mark(base, g_ct_unk, g_ct_unk)
                }
            }
        } else {
            // a lane of a vector, a word of a struct value
            if ast_field(base, g_ast_kind) == ND_IDENT { mut r = ct_put(ct_name(ast_field(base, g_ast_val)), v | (y & 1)) }
        }
    }
    if k == ND_FIELD {
        mut base = ast_field(p, g_ast_a)
        mut x = ct_expr(base)
        mut key = ct_fkey(ty_at(base), ast_field(p, g_ast_val))
        if ty_kind(ty_at(base)) == TYK_PTR {
            if (x & 1) == 1 { mut r = ct_leak(p, "an address from a secret") }
            if key != 0 {
                // the field holds the value, and points where it points
                if (v & 1) == 1 { mut r = ct_put(ct_ref(key, 1), 2) }
                mut r = ct_set(ct_ref(key, 3), ast_field(nd, g_ast_b), v & 2)
            } else if v != 0 { mut r = ct_mark(base, g_ct_unk, g_ct_unk) }
        } else if ast_field(base, g_ast_kind) == ND_IDENT {
            mut r = ct_put(ct_name(ast_field(base, g_ast_val)), v)
        } else {
            // a field of a struct in an element, in a field, at an
            // address: the memory of that place
            if v != 0 { mut r = ct_mark_of(base) }
        }
    }
    if k == ND_DEREF {
        mut x = ct_expr(ast_field(p, g_ast_a))
        if (x & 1) == 1 { mut r = ct_leak(p, "an address from a secret") }
        if v != 0 { mut r = ct_mark(ast_field(p, g_ast_a), 0, ct_extent_of_value(ast_field(nd, g_ast_b))) }
    }
}

// The bytes that the value nd takes in memory: g_ct_unk when that is not
// known.
fn ct_extent_of_value(nd: i64) (r: i64)
{
    mut r = g_ct_unk
    if ty_at(nd) >= 0 && ty_at(nd) != TY_ANY {
        mut r = ty_size(ty_at(nd))
        if r <= 0 { mut r = g_ct_unk }
    }
}

// The variables of the function: parameters, results, lets, the variables
// of for, match and of the closures in it.
fn ct_decl(nd: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let p: i64 = 0
    mut r = 0
    if nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == ND_LIST {
            mut w = nd
            while w > 0 {
                if ast_field(w, g_ast_kind) == ND_LIST {
                    mut r = ct_decl(ast_field(w, g_ast_a))
                    mut w = ast_field(w, g_ast_b)
                } else {
                    mut r = ct_decl(w)
                    mut w = 0
                }
            }
        }
        if k == ND_LET {
            if ast_field(nd, g_ast_c) != 1 || glob_lookup(ast_field(nd, g_ast_val)) < 0 {
                mut r = ct_ref(str_hash(ast_field(nd, g_ast_val)), 0)
            }
            mut r = ct_decl(ast_field(nd, g_ast_b))
        }
        if k == ND_IF {
            mut r = ct_decl(ast_field(nd, g_ast_b))
            mut r = ct_decl(ast_field(nd, g_ast_c))
        }
        if k == ND_WHILE { mut r = ct_decl(ast_field(nd, g_ast_b)) }
        if k == ND_REGION { mut r = ct_decl(ast_field(nd, g_ast_a)) }
        if k == ND_FOR {
            mut r = ct_ref(str_hash(ast_field(nd, g_ast_val)), 0)
            mut r = ct_decl(ast_field(nd, g_ast_c))
        }
        if k == ND_MATCH {
            mut w = ast_field(nd, g_ast_b)
            while w > 0 {
                mut c = ast_field(w, g_ast_a)
                if pt_rich(c) == 1 {
                    mut r = ct_arm_decl(c)
                } else if ast_field(c, g_ast_a) != 0 {
                    mut r = ct_ref(str_hash(ast_field(c, g_ast_a)), 0)
                }
                mut r = ct_decl(ast_field(c, g_ast_b))
                mut w = ast_field(w, g_ast_b)
            }
        }
        if k == ND_LET_MULTI {
            mut w = ast_field(nd, g_ast_a)
            while w > 0 {
                mut c = ast_field(w, g_ast_a)
                if glob_lookup(ast_field(c, g_ast_val)) < 0 { mut r = ct_ref(str_hash(ast_field(c, g_ast_val)), 0) }
                mut w = ast_field(w, g_ast_b)
            }
        }
        if k == ND_CLOSURE {
            mut p = ast_field(nd, g_ast_a)
            while p > 0 {
                if extract_name(p) != 0 { mut r = ct_ref(str_hash(extract_name(p)), 0) }
                mut p = extract_next(p)
            }
            mut r = ct_decl(ast_field(nd, g_ast_b))
        }
        if k == ND_BINOP || k == ND_CALL || k == ND_ASSIGN || k == ND_RETURN {
            // closures in expressions
            mut r = ct_decl_in(nd)
        }
    }
}

// The closures in the expression nd.
fn ct_decl_in(nd: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    mut r = 0
    if nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == ND_CLOSURE { mut r = ct_decl(nd) }
        if k == ND_BINOP || k == ND_ASSIGN {
            mut r = ct_decl_in(ast_field(nd, g_ast_a))
            mut r = ct_decl_in(ast_field(nd, g_ast_b))
        }
        if k == ND_RETURN { mut r = ct_decl_in(ast_field(nd, g_ast_a)) }
        if k == ND_CALL {
            mut w = ast_field(nd, g_ast_a)
            while w > 0 {
                mut r = ct_decl_in(ast_field(w, g_ast_a))
                mut w = ast_field(w, g_ast_b)
            }
        }
    }
}

// --- the program ----------------------------------------------------------------

// The context c, until its variables do not change; its results and the
// memory of its parameters into the context, the fields and the globals.
fn ct_run(c: i64) (r: i64)
{
    let f: i64 = 0
    let d: i64 = 0
    let p: i64 = 0
    let j: i64 = 0
    let i: i64 = 0
    let turns: i64 = 0
    let res: i64 = 0
    let out: i64 = 0
    let b: i64 = 0
    let id: i64 = 0
    let k: i64 = 0
    let q: i64 = 0
    let a: i64 = 0
    let al: i64 = 0
    let rr: i64 = 0
    mut f = __mem_load(g_ct_cf + c * 8)
    mut d = __mem_load(g_ct_cd + c * 8)
    mut g_ct_cur = c
    mut g_ct_fn = f
    mut g_ct_kern = is_kern_node(f)
    mut g_ct_rets = ast_field(f, g_ast_b)
    mut g_ct_vn = 0
    // the parameters: each a class of its own, with what its argument
    // holds
    mut p = ast_field(f, g_ast_a)
    while p > 0 {
        if extract_name(p) != 0 {
            mut i = ct_ref(str_hash(extract_name(p)), 0)
            __mem_store(g_ct_vl + i * 8, 0 - 2)
            if j < __mem_load(d) {
                mut q = d + 8 + j * 144
                if (__mem_load(q) & 1) == 1 { mut r = ct_put(i, 1) }
                if (__mem_load(q) & 2) == 2 {
                    mut r = ct_all(i)
                } else {
                    mut k = 0
                    while k < __mem_load(q + 8) {
                        mut r = ct_iv_add(i, __mem_load(q + 16 + k * 16), __mem_load(q + 24 + k * 16))
                        mut k = k + 1
                    }
                }
            }
        }
        mut j = j + 1
        mut p = extract_next(p)
    }
    mut p = g_ct_rets
    while p > 0 {
        if extract_name(p) != 0 { mut i = ct_ref(str_hash(extract_name(p)), 0) }
        mut p = extract_next(p)
    }
    mut r = ct_decl(ast_field(f, g_ast_c))
    mut g_ct_grew = 1
    while g_ct_grew == 1 && turns < 100 {
        mut g_ct_grew = 0
        mut r = ct_stmt(ast_field(f, g_ast_c))
        mut turns = turns + 1
    }
    if g_ct_say == 1 {
        mut r = ct_stmt(ast_field(f, g_ast_c))
    }
    // what the callers see: the results, and the memory of the arguments
    mut p = g_ct_rets
    while p > 0 {
        if extract_name(p) != 0 { mut res = res | ct_bits(ct_find(str_hash(extract_name(p)), 0)) }
        mut p = extract_next(p)
    }
    mut out = __alloca(4480)
    mut r = ct_desc_clear(out, __mem_load(d))
    // a result that is an address (a slice, a pointer, a string) may be in
    // the memory of an argument
    mut rr = 0 - 1
    if g_ct_rets > 0 {
        if extract_name(g_ct_rets) != 0 && ct_is_addr(extract_type(g_ct_rets)) == 1 { mut rr = ct_root(ct_find(str_hash(extract_name(g_ct_rets)), 0)) }
    }
    mut j = 0
    mut p = ast_field(f, g_ast_a)
    while p > 0 && j < __mem_load(d) {
        if extract_name(p) != 0 {
            mut i = ct_find(str_hash(extract_name(p)), 0)
            mut q = out + 8 + j * 144
            mut a = ct_root(i)
            mut k = g_ct_off
            // what the call adds to what the argument held
            if (__mem_load(g_ct_vm + a * 8) & 1) == 1 || (k == g_ct_unk && __mem_load(g_ct_vic + a * 8) > 0) {
                if (__mem_load(d + 8 + j * 144) & 2) == 0 { __mem_store(q, 2) }
            } else {
                mut b = 0
                while b < __mem_load(g_ct_vic + a * 8) && (__mem_load(d + 8 + j * 144) & 2) == 0 {
                    mut id = __mem_load(g_ct_viv + a * 128 + b * 16) - k
                    if id < 0 { mut id = 0 }
                    if __mem_load(g_ct_viv + a * 128 + b * 16 + 8) - k > id {
                        if ct_desc_has(d + 8 + j * 144, id, __mem_load(g_ct_viv + a * 128 + b * 16 + 8) - k) == 0 {
                            mut r = ct_desc_add(q, id, __mem_load(g_ct_viv + a * 128 + b * 16 + 8) - k)
                        }
                    }
                    mut b = b + 1
                }
            }
            if a == rr && rr >= 0 { mut al = al | (1 << j) }
        }
        mut j = j + 1
        mut p = extract_next(p)
    }
    if (__mem_load(g_ct_cr + c * 8) | res) != __mem_load(g_ct_cr + c * 8) {
        __mem_store(g_ct_cr + c * 8, __mem_load(g_ct_cr + c * 8) | res)
        mut g_ct_changed = 1
    }
    if (__mem_load(g_ct_ca + c * 8) | al) != __mem_load(g_ct_ca + c * 8) {
        __mem_store(g_ct_ca + c * 8, __mem_load(g_ct_ca + c * 8) | al)
        mut g_ct_changed = 1
    }
    if ct_desc_join(__mem_load(g_ct_co + c * 8), out) == 1 { mut g_ct_changed = 1 }
    // the fields and the globals that hold secrets now
    mut i = 0
    while i < g_ct_vn {
        mut id = __mem_load(g_ct_vid + i * 8)
        mut b = ct_bits(i)
        if __mem_load(g_ct_vk + i * 8) == 1 || __mem_load(g_ct_vk + i * 8) == 3 {
            mut j = eg_mget(g_ct_fld, id)
            if j < 0 { mut j = 0 }
            if (b & 2) == 2 {
                mut b = 1
                if __mem_load(g_ct_vk + i * 8) == 3 { mut b = 2 }
                if (j | b) != j {
                    mut r = eg_mput(g_ct_fld, id, j | b)
                    mut g_ct_changed = 1
                }
            }
        }
        if __mem_load(g_ct_vk + i * 8) == 3 && ct_field_ranges(i, id) == 1 { mut g_ct_changed = 1 }
        if __mem_load(g_ct_vk + i * 8) == 2 && b != 0 {
            mut j = eg_mget(g_ct_glob, id)
            if j < 0 { mut j = 0 }
            if (j | b) != j {
                mut r = eg_mput(g_ct_glob, id, j | b)
                mut g_ct_changed = 1
            }
        }
        mut i = i + 1
    }
}

// The bytes of the memory of the field entry i (kind 3) that hold secrets,
// into what the program knows of the field id: 1 when that grew.
fn ct_field_ranges(i: i64, id: i64) (r: i64)
{
    let rec: i64 = 0
    let a: i64 = 0
    let k: i64 = 0
    let b: i64 = 0
    let s: i64 = 0
    let e: i64 = 0
    mut r = 0
    mut rec = eg_mget(g_ct_fldr, id)
    if rec < 0 {
        mut rec = malloc(18 * 8)
        mut a = eg_mput(g_ct_fldr, id, rec)
    }
    mut a = ct_root(i)
    mut k = g_ct_off
    if (__mem_load(g_ct_vm + a * 8) & 1) == 1 || (k == g_ct_unk && __mem_load(g_ct_vic + a * 8) > 0) {
        if (__mem_load(rec) & 2) == 0 {
            __mem_store(rec, __mem_load(rec) | 2)
            __mem_store(rec + 8, 0)
            mut r = 1
        }
    } else {
        while b < __mem_load(g_ct_vic + a * 8) && (__mem_load(rec) & 2) == 0 {
            mut s = __mem_load(g_ct_viv + a * 128 + b * 16) - k
            mut e = __mem_load(g_ct_viv + a * 128 + b * 16 + 8) - k
            if s < 0 { mut s = 0 }
            if e > s && ct_desc_has(rec, s, e) == 0 {
                mut s = ct_desc_add(rec, s, e)
                mut r = 1
            }
            mut b = b + 1
        }
    }
}

// Every function as the program calls it (a context without secrets), the
// functions that say secret with them, the contexts that their calls
// make, until nothing changes; then once more for the errors.
fn ct_program() (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    let c: i64 = 0
    let turns: i64 = 0
    mut g_ct_vcap = 1024
    mut g_ct_vid = malloc(g_ct_vcap * 8)
    mut g_ct_vk = malloc(g_ct_vcap * 8)
    mut g_ct_vv = malloc(g_ct_vcap * 8)
    mut g_ct_vp = malloc(g_ct_vcap * 8)
    mut g_ct_vd = malloc(g_ct_vcap * 8)
    mut g_ct_vl = malloc(g_ct_vcap * 8)
    mut g_ct_vm = malloc(g_ct_vcap * 8)
    mut g_ct_vic = malloc(g_ct_vcap * 8)
    mut g_ct_viv = malloc(g_ct_vcap * 128)
    mut g_ct_ccap = 1024
    mut g_ct_cf = malloc(g_ct_ccap * 8)
    mut g_ct_ck = malloc(g_ct_ccap * 8)
    mut g_ct_cd = malloc(g_ct_ccap * 8)
    mut g_ct_cr = malloc(g_ct_ccap * 8)
    mut g_ct_co = malloc(g_ct_ccap * 8)
    mut g_ct_ca = malloc(g_ct_ccap * 8)
    mut g_ct_cfrom = malloc(g_ct_ccap * 8)
    mut g_ct_cline = malloc(g_ct_ccap * 8)
    mut g_ct_cpar = malloc(g_ct_ccap * 8)
    mut g_ct_cnext = malloc(g_ct_ccap * 8)
    mut g_ct_kb = malloc(4480)
    mut g_ct_first = eg_mnew()
    mut g_ct_callc = eg_mnew()
    mut g_ct_fld = eg_mnew()
    mut g_ct_fldr = eg_mnew()
    mut g_ct_glob = eg_mnew()
    mut g_ct_said = eg_mnew()
    mut g_ct_roots = malloc(64 * 16)
    mut g_ct_lw = malloc(4096 * 24)
    mut g_ct_nl = 0
    mut g_ct_nc = 0
    mut list = g_func_list
    while list > 0 {
        mut nd = ast_field(list, g_ast_a)
        if nd > 0 {
            if ast_field(nd, g_ast_kind) == ND_FUNC || ast_field(nd, g_ast_kind) == ND_CORO {
                mut r = ct_desc_clear(g_ct_kb, ct_nparams(nd))
                mut c = ct_ctx(nd, g_ct_kb, 0 - 1, 0, 0)
            }
        }
        mut list = ast_field(list, g_ast_b)
    }
    mut g_ct_changed = 1
    while g_ct_changed == 1 && turns < 50 {
        mut g_ct_changed = 0
        mut c = 0
        while c < g_ct_nc {
            mut r = ct_run(c)
            mut c = c + 1
        }
        mut turns = turns + 1
    }
    mut g_ct_say = 1
    mut c = 0
    while c < g_ct_nc {
        mut r = ct_run(c)
        mut c = c + 1
    }
    mut g_ct_say = 0
    mut r = ct_say()
}
