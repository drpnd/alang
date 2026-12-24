// alang self-hosting compiler (selfhost/parser.al): generic functions, structs and enums.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Generics ===
//
// A function with type parameters, fn max<T>(a: T, b: T) (r: T), is a
// template: the compiler checks it once with T as a type that every value
// fits (ty_is_any), and writes no code for it.  A call max(x, y) finds
// the types of the parameters from those of the arguments (gn_unify), and
// from the type of the place the result goes to when an argument does not
// show one (g_ck_want), and calls the copy of max for that list of types,
// max<i64>.  The copy is made once for each list (gn_fn_copy): the parser
// reads the tokens of the template again with T standing for i64
// (g_gx_on, ty_named), so the copy is a function of its own whose types
// are known, and the pass "Names and types" checks it as any other one.
// The copies are named NAME<T1,T2>, with no blank in the name, so that the
// DFVM assembly can call them (a name there is any run of bytes without a
// blank, : or =).  After the pass, the templates leave the list of
// functions (gn_drop_templates).

// The generic declarations: what each is (1 a function), the token where
// it starts (fn or coro), its syntax node, its name, the number of its
// type parameters and their names (an address of that many words).
let g_gn_n: i64 = 0
let g_gn_cap: i64 = 0
let g_gn_kind: i64 = 0
let g_gn_tok: i64 = 0
let g_gn_decl: i64 = 0
let g_gn_name: i64 = 0
let g_gn_np: i64 = 0
let g_gn_tp: i64 = 0
let g_gn_bad: i64 = 0       // 1 when checking the template found an error
let g_gn_copies: i64 = 0    // how many copies it has
let g_gn_byfn: i64 = 0      // by syntax node of a function: its number + 1
// The copies: of which declaration, for which types (an address of np
// words), its syntax node, its name, the place of the call that made it,
// and 1 once a message of an error in it has said which copy it is.
let g_gi_n: i64 = 0
let g_gi_cap: i64 = 0
let g_gi_gen: i64 = 0
let g_gi_args: i64 = 0
let g_gi_decl: i64 = 0
let g_gi_name: i64 = 0
let g_gi_line: i64 = 0
let g_gi_noted: i64 = 0
// While a copy is read: its declaration, its types and its name.
let g_gx_on: i64 = 0
let g_gx_gen: i64 = 0
let g_gx_args: i64 = 0
let g_gx_name: string = 0
// The copies that the pass has still to check, in the order they were made.
let g_gq: i64 = 0
let g_gq_n: i64 = 0
let g_gq_cap: i64 = 0
let g_gq_done: i64 = 0
// The copy whose body the pass checks, -1 for none; 1 while it checks a
// template.
let g_gx_ck: i64 = -1
let g_ck_tmpl: i64 = 0
let g_ck_tmpl_g: i64 = 0    // which template
let g_gn_name_len: i64 = 0  // the bytes of the name that gn_copy_name made
let g_gn_conflict: i64 = 0  // set by gn_unify: a parameter with two types
let g_gn_have: i64 = 0      //   and the two types
let g_gn_other: i64 = 0

// A new generic declaration of the kind (1 a function) that starts at the
// token tok, whose node or number is decl, with the type parameters in
// g_tp.  Returns its number.
fn gn_add(kind: i64, tok: i64, decl: i64, name: string) (r: i64)
{
    let tp: i64 = 0
    let cons: i64 = 0
    let i: i64 = 0
    if g_gn_n >= g_gn_cap {
        if g_gn_cap == 0 {
            mut g_gn_cap = 64
            mut g_gn_kind = malloc(512)
            mut g_gn_tok = malloc(512)
            mut g_gn_decl = malloc(512)
            mut g_gn_name = malloc(512)
            mut g_gn_np = malloc(512)
            mut g_gn_tp = malloc(512)
            mut g_gn_bad = malloc(512)
            mut g_gn_copies = malloc(512)
            mut g_gn_cons = malloc(512)
            mut g_gn_byfn = eg_mnew()
        } else {
            mut g_gn_kind = grow_table(g_gn_kind, g_gn_cap * 8)
            mut g_gn_tok = grow_table(g_gn_tok, g_gn_cap * 8)
            mut g_gn_decl = grow_table(g_gn_decl, g_gn_cap * 8)
            mut g_gn_name = grow_table(g_gn_name, g_gn_cap * 8)
            mut g_gn_np = grow_table(g_gn_np, g_gn_cap * 8)
            mut g_gn_tp = grow_table(g_gn_tp, g_gn_cap * 8)
            mut g_gn_bad = grow_table(g_gn_bad, g_gn_cap * 8)
            mut g_gn_copies = grow_table(g_gn_copies, g_gn_cap * 8)
            mut g_gn_cons = grow_table(g_gn_cons, g_gn_cap * 8)
            mut g_gn_cap = g_gn_cap * 2
        }
    }
    mut r = g_gn_n
    mut tp = malloc(g_tp_n * 8 + 8)
    mut cons = malloc(g_tp_n * 8 + 8)
    while i < g_tp_n {
        __mem_store(tp + i * 8, __mem_load(g_tp + i * 8))
        __mem_store(cons + i * 8, __mem_load(g_tp_cons + i * 8))
        mut i = i + 1
    }
    __mem_store(g_gn_cons + r * 8, cons)
    __mem_store(g_gn_kind + r * 8, kind)
    __mem_store(g_gn_tok + r * 8, tok)
    __mem_store(g_gn_decl + r * 8, decl)
    __mem_store(g_gn_name + r * 8, name)
    __mem_store(g_gn_np + r * 8, g_tp_n)
    __mem_store(g_gn_tp + r * 8, tp)
    __mem_store(g_gn_bad + r * 8, 0)
    __mem_store(g_gn_copies + r * 8, 0)
    if kind == 1 { mut i = eg_mput(g_gn_byfn, decl, r + 1) }
    mut g_gn_n = g_gn_n + 1
}

// The number of the generic declaration of the function node f, -1 when
// f is no template.
fn gn_of_fn(f: i64) (r: i64)
{
    mut r = -1
    if g_gn_n > 0 && f > 0 {
        mut r = eg_mget(g_gn_byfn, f)
        if r > 0 { mut r = r - 1 } else { mut r = -1 }
    }
}

// The number of the type parameter whose name is h in the declaration g,
// -1 when it has none of that name.
fn gn_tp_index(g: i64, h: i64) (r: i64)
{
    let i: i64 = 0
    let tp: i64 = 0
    mut r = -1
    mut tp = __mem_load(g_gn_tp + g * 8)
    while i < __mem_load(g_gn_np + g * 8) {
        if __mem_load(tp + i * 8) == h { mut r = i }
        mut i = i + 1
    }
}

// While a copy is read: the type that the parameter named h stands for,
// 0 when h names none.
fn gn_subst(h: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if g_gx_on == 1 {
        mut i = gn_tp_index(g_gx_gen, h)
        if i >= 0 { mut r = __mem_load(g_gx_args + i * 8) }
    }
}

// <T, U> when a copy is read: the names are passed over (gn_subst gives
// their types).
fn gn_skip_params() (r: i64)
{
    let depth: i64 = 0
    mut r = advance()
    mut depth = 1
    while depth > 0 && cur_type() != TK_EOF {
        if is_op('<') == 1 { mut depth = depth + 1 }
        if is_op('>') == 1 { mut depth = depth - 1 }
        if is_op(OP_SHR) == 1 { mut depth = depth - 2 }
        mut r = advance()
    }
    mut r = 0
}

// 1 when the type t is made of a type parameter: a value of it is a value
// of a template, which no copy has.
fn gn_open(t: i64) (r: i64)
{
    let k: i64 = 0
    let f: i64 = 0
    let a: i64 = 0
    mut r = 0
    mut k = ty_kind(t)
    if k == TYK_PARAM || k == TYK_NAME || k == TYK_APP { mut r = 1 }
    if k == TYK_PTR || k == TYK_CHAN || k == TYK_STREAM || k == TYK_SLICE { mut r = gn_open(ty_of(t)) }
    if k == TYK_FN {
        mut f = ty_of(t)
        mut a = ast_field(f, g_ast_a)
        while a > 0 && r == 0 {
            mut r = gn_open(extract_type(a))
            mut a = extract_next(a)
        }
        if r == 0 && ast_field(f, g_ast_kind) != ND_CLOSURE { mut r = gn_open(ck_ret_type(ast_field(f, g_ast_b))) }
    }
}

// The parameter type p of a template takes the argument of type a: each
// type parameter in p gets the type that stands in its place in a, in
// binds (the declaration g has a word there for each, 0 while it has no
// type).  A whole number or a float written in the source (TY_INT,
// TY_FLOAT) gives i64 or f64, only in the second pass (lit 1), so that
// max(x, 1) with an f64 x is max<f64>.  A parameter that gets two types
// sets g_gn_conflict.
fn gn_unify(g: i64, p: i64, a: i64, binds: i64, lit: i64) (r: i64)
{
    let k: i64 = 0
    let i: i64 = 0
    let have: i64 = 0
    let fp: i64 = 0
    let fa: i64 = 0
    let x: i64 = 0
    let y: i64 = 0
    mut r = 0
    mut k = ty_kind(p)
    // in a template, a type parameter of its own is a type, for the
    // constraints (gn_cons_ok)
    if p > 0 && a > 0 && (ty_is_any(a) == 0 || g_ck_tmpl == 1 && ty_kind(a) == TYK_PARAM) && a != TY_NONE {
        if k == TYK_PARAM {
            mut i = gn_tp_index(g, ty_of(p))
            if i >= 0 {
                mut have = __mem_load(binds + i * 8)
                if a == TY_INT || a == TY_FLOAT {
                    if lit == 1 && have == 0 { __mem_store(binds + i * 8, ty_of_value(a)) }
                } else if lit == 0 {
                    if have == 0 {
                        __mem_store(binds + i * 8, a)
                    } else if have != a && g_gn_conflict == 0 {
                        mut g_gn_conflict = __mem_load(__mem_load(g_gn_tp + g * 8) + i * 8)
                        mut g_gn_have = have
                        mut g_gn_other = a
                    }
                }
            }
        }
        if k == TYK_PTR || k == TYK_CHAN || k == TYK_STREAM {
            if ty_kind(a) == k { mut r = gn_unify(g, ty_of(p), ty_of(a), binds, lit) }
        }
        if k == TYK_SLICE {
            if code_is_slice(a) == 1 { mut r = gn_unify(g, ty_of(p), ty_of(a), binds, lit) }
        }
        // Pair<T, i64> takes a Pair<f64, i64>: T is f64
        mut fp = gt_app_of(p)
        mut fa = gt_app_of(a)
        if fp >= 0 && fa >= 0 && p != a {
            if __mem_load(g_ap_name + fp * 8) == __mem_load(g_ap_name + fa * 8) && __mem_load(g_ap_np + fp * 8) == __mem_load(g_ap_np + fa * 8) {
                mut x = __mem_load(g_ap_args + fp * 8)
                mut y = __mem_load(g_ap_args + fa * 8)
                mut i = 0
                while i < __mem_load(g_ap_np + fp * 8) {
                    mut r = gn_unify(g, __mem_load(x + i * 8), __mem_load(y + i * 8), binds, lit)
                    mut i = i + 1
                }
            }
        }
        if k == TYK_FN && ty_kind(a) == TYK_FN {
            mut fp = ty_of(p)
            mut fa = ty_of(a)
            mut x = ast_field(fp, g_ast_a)
            mut y = ast_field(fa, g_ast_a)
            while x > 0 && y > 0 {
                mut r = gn_unify(g, extract_type(x), extract_type(y), binds, lit)
                mut x = extract_next(x)
                mut y = extract_next(y)
            }
            mut r = gn_unify(g, fn_sig_result(fp), fn_sig_result(fa), binds, lit)
        }
    }
    mut r = 0
}

// The name of the copy of the declaration g for the types of binds:
// NAME<T1,T2> without blanks.
fn gn_copy_name(g: i64, binds: i64) (r: string)
{
    let i: i64 = 0
    let s: string = 0
    let n: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    mut s = __mem_load(g_gn_name + g * 8)
    mut s = str_join(s, "<")
    while i < __mem_load(g_gn_np + g * 8) {
        if i > 0 { mut s = str_join(s, ",") }
        mut s = str_join(s, ty_name(__mem_load(binds + i * 8)))
        mut i = i + 1
    }
    mut s = str_join(s, ">")
    while __byte_load(s, n) != 0 { mut n = n + 1 }
    mut g_gn_name_len = n
    mut r = malloc(n + 1)
    while j < n {
        if __byte_load(s, j) != ' ' {
            __byte_store(r, k, __byte_load(s, j))
            mut k = k + 1
        }
        mut j = j + 1
    }
    mut r = str_hash(r)
}

// The copy of the generic function g for the types of binds: its node,
// made when there is none yet.  line is the place of the call that wants
// it.
fn gn_fn_copy(g: i64, binds: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let np: i64 = 0
    let same: i64 = 0
    let args: i64 = 0
    let name: string = 0
    let s_idx: i64 = 0
    let s_tp: i64 = 0
    let s_coro: i64 = 0
    let s_rets: i64 = 0
    let s_bools: i64 = 0
    let s_chans: i64 = 0
    let s_ens: i64 = 0
    let s_olds: i64 = 0
    let s_depth: i64 = 0
    let s_impl_on: i64 = 0
    let s_impl_cur: i64 = 0
    let s_impl_ty: i64 = 0
    mut r = 0
    mut np = __mem_load(g_gn_np + g * 8)
    while i < g_gi_n && r == 0 {
        if __mem_load(g_gi_gen + i * 8) == g {
            mut args = __mem_load(g_gi_args + i * 8)
            mut same = 1
            mut j = 0
            while j < np {
                if __mem_load(args + j * 8) != __mem_load(binds + j * 8) { mut same = 0 }
                mut j = j + 1
            }
            if same == 1 { mut r = __mem_load(g_gi_decl + i * 8) }
        }
        mut i = i + 1
    }
    if r == 0 && __mem_load(g_gn_copies + g * 8) >= 1000 {
        mut r = error_at(line, "a generic function with more than 1000 copies: does it call itself with a larger type each time?", __mem_load(g_gn_name + g * 8))
        mut r = __mem_load(g_gn_decl + g * 8)
    }
    if r == 0 {
        mut name = gn_copy_name(g, binds)
        if g_gn_name_len > 1000 {
            mut r = error_at(line, "a copy of a generic function for types whose names are longer than 1000 bytes: does it call itself with a larger type each time?", __mem_load(g_gn_name + g * 8))
            mut r = __mem_load(g_gn_decl + g * 8)
        }
    }
    if r == 0 {
        mut args = malloc(np * 8 + 8)
        mut j = 0
        while j < np {
            __mem_store(args + j * 8, __mem_load(binds + j * 8))
            mut j = j + 1
        }
        // the parser reads the template again
        mut s_idx = g_tok_idx
        mut s_tp = g_tp_n
        mut s_coro = g_is_coro
        mut s_rets = g_cur_rets
        mut s_bools = g_bool_var_count
        mut s_chans = g_chan_var_n
        mut s_ens = g_par_ens
        mut s_olds = g_par_olds
        mut s_depth = g_par_depth
        mut g_gx_on = 1
        mut g_gx_gen = g
        mut g_gx_args = args
        mut g_gx_name = name
        mut s_impl_on = g_impl_on
        mut s_impl_cur = g_impl_cur
        mut s_impl_ty = g_impl_ty
        // in an impl block: self and Self of the copy (=== Methods ===)
        mut r = im_copy_begin(__mem_load(g_gn_decl + g * 8), __mem_load(g_gn_tok + g * 8))
        mut r = parse_fn()
        mut g_impl_on = s_impl_on
        mut g_impl_cur = s_impl_cur
        mut g_impl_ty = s_impl_ty
        mut g_gx_on = 0
        mut g_tok_idx = s_idx
        mut g_tp_n = s_tp
        mut g_is_coro = s_coro
        mut g_cur_rets = s_rets
        mut g_bool_var_count = s_bools
        mut g_chan_var_n = s_chans
        mut g_par_ens = s_ens
        mut g_par_olds = s_olds
        mut g_par_depth = s_depth
        mut i = gn_copy_add(g, args, r, name, line)
        __mem_store(g_gn_copies + g * 8, __mem_load(g_gn_copies + g * 8) + 1)
        // the copies of the generic types that it names
        mut j = gt_flush()
        mut j = eg_mput(g_ck_fns, name + 0, r)
        // the calls of the copies are counted as those of every function
        if g_ast_count >= g_ck_ncall_cap {
            mut g_ck_ncall = grow_table(g_ck_ncall, g_ck_ncall_cap * 8 + 8)
            mut g_ck_ncall_cap = g_ck_ncall_cap * 2
        }
        // the pass checks it after the function it is in
        if g_gq_n >= g_gq_cap {
            if g_gq_cap == 0 {
                mut g_gq_cap = 64
                mut g_gq = malloc(512)
            } else {
                mut g_gq = grow_table(g_gq, g_gq_cap * 8)
                mut g_gq_cap = g_gq_cap * 2
            }
        }
        __mem_store(g_gq + g_gq_n * 8, i)
        mut g_gq_n = g_gq_n + 1
    }
}

// A new copy of the generic declaration g for the types at args: its
// node or number decl, its name, the place that wants it.  Returns its
// number.
fn gn_copy_add(g: i64, args: i64, decl: i64, name: string, line: i64) (r: i64)
{
    if g_gi_n >= g_gi_cap {
        if g_gi_cap == 0 {
            mut g_gi_cap = 64
            mut g_gi_gen = malloc(512)
            mut g_gi_args = malloc(512)
            mut g_gi_decl = malloc(512)
            mut g_gi_name = malloc(512)
            mut g_gi_line = malloc(512)
            mut g_gi_noted = malloc(512)
        } else {
            mut g_gi_gen = grow_table(g_gi_gen, g_gi_cap * 8)
            mut g_gi_args = grow_table(g_gi_args, g_gi_cap * 8)
            mut g_gi_decl = grow_table(g_gi_decl, g_gi_cap * 8)
            mut g_gi_name = grow_table(g_gi_name, g_gi_cap * 8)
            mut g_gi_line = grow_table(g_gi_line, g_gi_cap * 8)
            mut g_gi_noted = grow_table(g_gi_noted, g_gi_cap * 8)
            mut g_gi_cap = g_gi_cap * 2
        }
    }
    mut r = g_gi_n
    __mem_store(g_gi_gen + r * 8, g)
    __mem_store(g_gi_args + r * 8, args)
    __mem_store(g_gi_decl + r * 8, decl)
    __mem_store(g_gi_name + r * 8, name)
    __mem_store(g_gi_line + r * 8, line)
    __mem_store(g_gi_noted + r * 8, 0)
    mut g_gi_n = g_gi_n + 1
}

// After an error in the copy that the pass checks: which copy it is, once
// for each copy.
fn gn_note() (r: i64)
{
    let i: i64 = 0
    let s: string = 0
    mut r = 0
    mut i = g_gx_ck
    if i >= 0 {
        if __mem_load(g_gi_noted + i * 8) == 0 {
            __mem_store(g_gi_noted + i * 8, 1)
            mut s = str_join("in ", __mem_load(g_gi_name + i * 8))
            mut s = str_join(s, ", the copy of the generic function for these types, made for this call")
            mut r = err_puts("note: ")
            mut r = err_place(__mem_load(g_gi_line + i * 8))
            mut r = err_puts(s)
            mut r = err_newline()
        }
    }
}

// The call nd of the generic function f (a template) with the arguments
// args: the types of its parameters come from those of the arguments, or
// from want, the type of the place of the result; the call becomes one of
// the copy for these types.  Returns the type of the call.
fn ck_gen_call(nd: i64, f: i64, args: i64, name: i64, line: i64, want: i64) (r: i64)
{
    let g: i64 = 0
    let np: i64 = 0
    let binds: i64 = 0
    let w: i64 = 0
    let p: i64 = 0
    let lit: i64 = 0
    let i: i64 = 0
    let open: i64 = 0
    let unbound: i64 = 0
    let c: i64 = 0
    let s: string = 0
    mut g = gn_of_fn(f)
    mut np = __mem_load(g_gn_np + g * 8)
    mut binds = malloc(np * 8 + 8)
    while i < np {
        __mem_store(binds + i * 8, 0)
        mut i = i + 1
    }
    mut w = args
    while w > 0 {
        put_a(w, ck_value(ast_field(w, g_ast_a)))
        mut w = ast_field(w, g_ast_b)
    }
    mut g_gn_conflict = 0
    while lit < 2 {
        mut p = ast_field(f, g_ast_a)
        mut w = args
        while p > 0 && w > 0 {
            mut r = gn_unify(g, extract_type(p), ty_at(ast_field(w, g_ast_a)), binds, lit)
            mut p = extract_next(p)
            mut w = ast_field(w, g_ast_b)
        }
        if lit == 1 && want > 0 { mut r = gn_unify(g, ck_ret_type(ast_field(f, g_ast_b)), want, binds, 0) }
        mut lit = lit + 1
    }
    mut unbound = -1
    mut i = 0
    while i < np {
        mut c = __mem_load(binds + i * 8)
        if c == 0 {
            if unbound < 0 { mut unbound = i }
        } else if gn_open(c) == 1 { mut open = 1 }
        mut i = i + 1
    }
    // the constraints of the type parameters, also in a template, where a
    // type may be one of its own type parameters
    if unbound < 0 && g_gn_conflict == 0 && __mem_load(g_gn_bad + g * 8) == 0 {
        if gn_cons_ok(g, binds, line, name) == 0 { mut open = 1 }
    }
    if g_ck_tmpl == 1 || open == 1 || __mem_load(g_gn_bad + g * 8) == 1 {
        // in a template, or after an error: no copy
        mut r = ck_gen_loose(f, args, name, line)
        // in a template, the result with the types that the arguments
        // and the place give, such as [K] for map_keys(m) of a *Map<K, V>
        if g_ck_tmpl == 1 {
            mut r = TY_ANY
            if g_gn_conflict == 0 && __mem_load(g_gn_bad + g * 8) == 0 { mut r = gn_tmpl_type(g, ck_ret_type(ast_field(f, g_ast_b)), binds, line, 0) }
            mut g_gn_conflict = 0
        }
    } else if g_gn_conflict != 0 {
        mut s = str_join(str_join(str_join(str_join("the type parameter ", g_gn_conflict), " is "), ty_name(g_gn_have)), " by one argument and ")
        mut s = str_join(str_join(s, ty_name(g_gn_other)), " by another")
        mut r = error_at(line, s, name)
        mut g_gn_conflict = 0
        mut r = ck_gen_loose(f, args, name, line)
    } else if unbound >= 0 {
        mut s = str_join(str_join("the arguments do not show the type ", __mem_load(__mem_load(g_gn_tp + g * 8) + unbound * 8)), " of this generic function; give the result a place with a type (let x: T = ...)")
        mut r = error_at(line, s, name)
        mut r = ck_gen_loose(f, args, name, line)
    } else {
        mut f = gn_fn_copy(g, binds, line)
        put_name(nd, ast_field(f, g_ast_val))
        if f < g_ck_ncall_cap { __mem_store(g_ck_ncall + f * 8, __mem_load(g_ck_ncall + f * 8) + 1) }
        mut r = ck_call_node(f, args, name, line)
    }
}

// In a template: the type t of the generic declaration g, which a call
// of it gives, with its type parameters standing for the types at binds
// (which may be type parameters of the template), for the call at line;
// TY_ANY when one of them has no type, or when the type is one that this
// does not take apart (a function type).
fn gn_tmpl_type(g: i64, t: i64, binds: i64, line: i64, depth: i64) (r: i64)
{
    let k: i64 = 0
    let i: i64 = 0
    let s: i64 = 0
    let ap: i64 = 0
    let np: i64 = 0
    let a: i64 = 0
    let a2: i64 = 0
    let same: i64 = 1
    mut r = t
    mut k = ty_kind(t)
    if depth > 16 {
        mut r = TY_ANY
    } else if k == TYK_PARAM {
        mut i = gn_tp_index(g, ty_of(t))
        if i >= 0 {
            mut r = __mem_load(binds + i * 8)
            if r == 0 { mut r = TY_ANY }
        }
    } else if k == TYK_PTR || k == TYK_CHAN || k == TYK_STREAM || k == TYK_SLICE {
        mut s = gn_tmpl_type(g, ty_of(t), binds, line, depth + 1)
        if s == TY_ANY {
            mut r = TY_ANY
        } else if s != ty_of(t) {
            if k == TYK_PTR { mut r = ty_make(TYK_PTR, s, str_join("*", ty_name(s))) }
            if k == TYK_CHAN { mut r = ty_make(TYK_CHAN, s, ty_join("chan", s)) }
            if k == TYK_STREAM { mut r = ty_make(TYK_STREAM, s, ty_join("stream", s)) }
            if k == TYK_SLICE { mut r = ty_slice(s) }
        }
    } else if k == TYK_APP {
        mut ap = gt_app_of(t)
        mut np = __mem_load(g_ap_np + ap * 8)
        mut a = __mem_load(g_ap_args + ap * 8)
        mut a2 = malloc(np * 8 + 8)
        while i < np {
            mut s = gn_tmpl_type(g, __mem_load(a + i * 8), binds, line, depth + 1)
            if s == TY_ANY { mut same = -1 }
            if s != __mem_load(a + i * 8) && same == 1 { mut same = 0 }
            __mem_store(a2 + i * 8, s)
            mut i = i + 1
        }
        if same == -1 { mut r = TY_ANY }
        if same == 0 { mut r = gt_app(__mem_load(g_ap_name + ap * 8), a2, np, line) }
    } else if k == TYK_FN {
        if gn_open(t) == 1 { mut r = TY_ANY }
    }
}

// A call of the template f that makes no copy (in a template, or after an
// error): its arguments are checked as values, and it gives the type of
// the template's result.
fn ck_gen_loose(f: i64, args: i64, name: i64, line: i64) (r: i64)
{
    mut r = ck_args(args, -1, name, line)
    mut r = ck_ret_type(ast_field(f, g_ast_b))
}

// The generic function f named as a value (nd, a name): where a function
// type is wanted, the copy for its types.  Returns the type of the value.
fn ck_gen_value(nd: i64, f: i64, want: i64) (r: i64)
{
    let g: i64 = 0
    let np: i64 = 0
    let binds: i64 = 0
    let i: i64 = 0
    let ok: i64 = 0
    let fn_ty: i64 = 0
    mut g = gn_of_fn(f)
    mut np = __mem_load(g_gn_np + g * 8)
    mut r = TY_ANY
    if g_ck_tmpl == 0 && __mem_load(g_gn_bad + g * 8) == 0 {
        if ty_kind(want) == TYK_FN {
            mut binds = malloc(np * 8 + 8)
            mut ok = 1
            while i < np {
                __mem_store(binds + i * 8, 0)
                mut i = i + 1
            }
            mut g_gn_conflict = 0
            mut fn_ty = ty_make(TYK_FN, f, fn_sig_text(f))
            mut r = gn_unify(g, fn_ty, want, binds, 0)
            mut i = 0
            while i < np {
                if __mem_load(binds + i * 8) == 0 { mut ok = 0 }
                mut i = i + 1
            }
            if g_gn_conflict != 0 { mut ok = 0 }
            mut g_gn_conflict = 0
            if ok == 1 {
                if gn_cons_ok(g, binds, ast_line(nd), ast_field(nd, g_ast_val)) == 0 { mut ok = 2 }
            }
            if ok == 1 {
                mut f = gn_fn_copy(g, binds, ast_line(nd))
                put_name(nd, ast_field(f, g_ast_val))
                mut r = eg_mput(g_ck_taken, f, 1)
                mut r = ty_make(TYK_FN, f, fn_sig_text(f))
            }
        }
        if ok == 0 {
            mut r = error_at(ast_line(nd), "a generic function is called, or taken as a value where a function type gives its types (let f: fn(i64) (i64) = NAME)", ast_field(nd, g_ast_val))
        }
        if ok != 1 { mut r = TY_ANY }
    }
}

// The type that the name of a type parameter stands for in the function
// that the pass checks: the type parameter itself in a template, its type
// in a copy; 0 for any other name.
fn ck_tparam(name: i64) (r: i64)
{
    let g: i64 = 0
    let i: i64 = 0
    let h: i64 = 0
    mut r = 0
    mut g = -1
    if g_ck_tmpl == 1 { mut g = g_ck_tmpl_g }
    if g_gx_ck >= 0 { mut g = __mem_load(g_gi_gen + g_gx_ck * 8) }
    if g >= 0 {
        mut h = str_hash(name)
        mut i = gn_tp_index(g, h)
        if i >= 0 {
            if g_gx_ck >= 0 {
                mut r = __mem_load(__mem_load(g_gi_args + g_gx_ck * 8) + i * 8)
            } else {
                mut r = ty_make(TYK_PARAM, h, h)
            }
        }
    }
}

// coro_new(F, ARGS) and __call_fn(F, ARGS) with the name of a generic
// function or coroutine F: the name becomes that of its copy for the types
// of ARGS (the list args).
fn ck_gen_fn_arg(args: i64, line: i64) (r: i64)
{
    let first: i64 = 0
    let f: i64 = 0
    let g: i64 = 0
    let np: i64 = 0
    let binds: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    let p: i64 = 0
    let lit: i64 = 0
    let ok: i64 = 0
    mut r = 0
    if args > 0 { mut first = ast_field(args, g_ast_a) }
    if first > 0 && ast_field(first, g_ast_kind) == ND_IDENT && g_ck_tmpl == 0 {
        if ck_find(ast_field(first, g_ast_val)) < 0 { mut f = eg_mget(g_ck_fns, str_hash(ast_field(first, g_ast_val))) }
    }
    if f > 0 { mut g = gn_of_fn(f) } else { mut g = -1 }
    if g >= 0 {
        if __mem_load(g_gn_bad + g * 8) == 0 {
            mut np = __mem_load(g_gn_np + g * 8)
            mut binds = malloc(np * 8 + 8)
            while i < np {
                __mem_store(binds + i * 8, 0)
                mut i = i + 1
            }
            mut w = ast_field(args, g_ast_b)
            while w > 0 {
                put_a(w, ck_value(ast_field(w, g_ast_a)))
                mut w = ast_field(w, g_ast_b)
            }
            mut g_gn_conflict = 0
            while lit < 2 {
                mut p = ast_field(f, g_ast_a)
                mut w = ast_field(args, g_ast_b)
                while p > 0 && w > 0 {
                    mut r = gn_unify(g, extract_type(p), ty_at(ast_field(w, g_ast_a)), binds, lit)
                    mut p = extract_next(p)
                    mut w = ast_field(w, g_ast_b)
                }
                mut lit = lit + 1
            }
            mut ok = 1
            if g_gn_conflict != 0 { mut ok = 0 }
            mut g_gn_conflict = 0
            mut i = 0
            while i < np {
                if __mem_load(binds + i * 8) == 0 { mut ok = 0 } else { if gn_open(__mem_load(binds + i * 8)) == 1 { mut ok = 0 } }
                mut i = i + 1
            }
            if ok == 1 { mut ok = gn_cons_ok(g, binds, line, ast_field(first, g_ast_val)) }
            if ok == 1 {
                mut f = gn_fn_copy(g, binds, line)
                put_name(first, ast_field(f, g_ast_val))
            }
        }
    }
    mut r = 0
}

// The list of functions without the templates, which have no code.
fn gn_drop_templates(list: i64) (r: i64)
{
    let w: i64 = 0
    let last: i64 = 0
    let nx: i64 = 0
    mut r = list
    if g_gn_n > 0 {
        mut r = 0
        mut w = list
        while w > 0 {
            mut nx = ast_field(w, g_ast_b)
            if gn_of_fn(ast_field(w, g_ast_a)) < 0 {
                if r == 0 { mut r = w } else { put_b(last, w) }
                mut last = w
                put_b(w, 0)
            }
            mut w = nx
        }
    }
}

// The copies that the pass has not checked yet: each is checked as any
// function is, and a message of an error in it says which copy it is.
fn ck_gen_copies() (r: i64)
{
    let i: i64 = 0
    mut r = 0
    while g_gq_done < g_gq_n {
        mut i = __mem_load(g_gq + g_gq_done * 8)
        mut g_gq_done = g_gq_done + 1
        mut g_gx_ck = i
        mut r = ck_func(__mem_load(g_gi_decl + i * 8))
        mut g_gx_ck = -1
    }
}

// --- generic structs and enums ---
//
// A struct or an enum with type parameters, struct Pair<A, B> { a: A,
// b: B }, is a template too.  The type Pair<i64, f64> is its copy for
// those types: a struct of its own, Pair<i64,f64>, whose fields have the
// types of the copy, made once for each list of types by reading the
// declaration again with A and B standing for i64 and f64 (gt_inst).
// Where the source writes NAME<T1, T2>, the parser makes the type TYK_APP
// (gt_app), since the declaration may come later in the file; ty_resolve
// gives it its copy (gt_flush), and so does the pass for one that a copy
// of a generic function names.  A TYK_APP whose types are made of type
// parameters (Pair<A, i64> in a generic function) stays one: it is a
// type that every value fits, as a type parameter is, and its fields are
// those of the template.
//
// A value says which copy it is from the types of its parts, or from the
// place it goes to: Pair { a: 1, b: 2.5 } is a Pair<i64, f64>, Some(5) an
// Option<i64>, and None where an Option<string> is wanted an
// Option<string> (ck_gen_struct, ck_gen_variant).  The variants of a copy
// of an enum are its own (Option<i64>.Some); the names that the source
// writes become those (put_name), also the patterns of a match on a value
// of the copy.  The name without types, Pair or Result, is the template
// as it always was: its type parameters are one word of no known type.
// A value of a copy goes where one of the template is wanted, and back,
// when the two have as many words (gt_compat).

// The types NAME<T1, T2>: the name, the types (an address of np words),
// their type, the generic declaration once known (-1 for none), what has
// been done with it (0 nothing, 1 under way, 2 done), the line, and 1 for
// one that the parser made in a copy, whose errors the template had.
let g_ap_n: i64 = 0
let g_ap_cap: i64 = 0
let g_ap_name: i64 = 0
let g_ap_args: i64 = 0
let g_ap_np: i64 = 0
let g_ap_ty: i64 = 0
let g_ap_gen: i64 = 0
let g_ap_st: i64 = 0
let g_ap_line: i64 = 0
let g_ap_quiet: i64 = 0
let g_ty_ap: i64 = 0        // by type: the number of its NAME<...> + 1
// 1 when the > that closes NAME<...> was the first half of >>, which the
// > of the type around it takes.
let g_gt_half: i64 = 0

// The > after the types of NAME<T1, T2>.
fn gt_close() (r: i64)
{
    mut r = 0
    if g_gt_half == 1 {
        mut g_gt_half = 0
        mut r = advance()
    } else if is_op(OP_SHR) == 1 {
        // Option<Option<i64>>: the second > closes the outer one
        mut g_gt_half = 1
    } else {
        mut r = expect_op('>', "expected > after the type")
    }
    mut r = 0
}

// The number of the NAME<...> that the type t is, -1 for another type.
fn gt_app_of(t: i64) (r: i64)
{
    mut r = -1
    if g_ap_n > 0 && t >= 64 {
        mut r = eg_mget(g_ty_ap, t)
        if r > 0 { mut r = r - 1 } else { mut r = -1 }
    }
}

// The type NAME<T1, T2> of the name h and the np types at args: the one
// there is, or a new one.  Once the names of the program are known, a new
// one gets its copy at once, unless the parser is reading a copy: then
// after it (gt_flush).
fn gt_app(h: i64, args: i64, np: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let same: i64 = 0
    let a: i64 = 0
    let s: string = 0
    let r2: i64 = 0
    mut r = 0
    while i < g_ap_n && r == 0 {
        if __mem_load(g_ap_name + i * 8) == h && __mem_load(g_ap_np + i * 8) == np {
            mut a = __mem_load(g_ap_args + i * 8)
            mut same = 1
            mut j = 0
            while j < np {
                if __mem_load(a + j * 8) != __mem_load(args + j * 8) { mut same = 0 }
                mut j = j + 1
            }
            if same == 1 { mut r = __mem_load(g_ap_ty + i * 8) }
        }
        mut i = i + 1
    }
    if r == 0 {
        if g_ap_n >= g_ap_cap {
            if g_ap_cap == 0 {
                mut g_ap_cap = 64
                mut g_ap_name = malloc(512)
                mut g_ap_args = malloc(512)
                mut g_ap_np = malloc(512)
                mut g_ap_ty = malloc(512)
                mut g_ap_gen = malloc(512)
                mut g_ap_st = malloc(512)
                mut g_ap_line = malloc(512)
                mut g_ap_quiet = malloc(512)
                mut g_ty_ap = eg_mnew()
            } else {
                mut g_ap_name = grow_table(g_ap_name, g_ap_cap * 8)
                mut g_ap_args = grow_table(g_ap_args, g_ap_cap * 8)
                mut g_ap_np = grow_table(g_ap_np, g_ap_cap * 8)
                mut g_ap_ty = grow_table(g_ap_ty, g_ap_cap * 8)
                mut g_ap_gen = grow_table(g_ap_gen, g_ap_cap * 8)
                mut g_ap_st = grow_table(g_ap_st, g_ap_cap * 8)
                mut g_ap_line = grow_table(g_ap_line, g_ap_cap * 8)
                mut g_ap_quiet = grow_table(g_ap_quiet, g_ap_cap * 8)
                mut g_ap_cap = g_ap_cap * 2
            }
        }
        mut i = g_ap_n
        mut a = malloc(np * 8 + 8)
        mut s = str_join(h, "<")
        mut j = 0
        while j < np {
            __mem_store(a + j * 8, __mem_load(args + j * 8))
            if j > 0 { mut s = str_join(s, ",") }
            mut s = str_join(s, ty_name(__mem_load(args + j * 8)))
            mut j = j + 1
        }
        mut s = str_join(s, ">")
        mut r = ty_new(TYK_APP, i, s)
        __mem_store(g_ap_name + i * 8, h)
        __mem_store(g_ap_args + i * 8, a)
        __mem_store(g_ap_np + i * 8, np)
        __mem_store(g_ap_ty + i * 8, r)
        __mem_store(g_ap_gen + i * 8, -1)
        __mem_store(g_ap_st + i * 8, 0)
        __mem_store(g_ap_line + i * 8, line)
        __mem_store(g_ap_quiet + i * 8, g_gx_on)
        // the functions of the prelude after its enum clashed: they are
        // left out, and their types say nothing (prelude_skip_enum)
        if g_prelude_on == 2 { __mem_store(g_ap_quiet + i * 8, 1) }
        mut g_ap_n = g_ap_n + 1
        mut r2 = eg_mput(g_ty_ap, r, i + 1)
        if g_ty_done == 1 && g_gx_on == 0 { mut r2 = gt_resolve(i) }
    }
}

// The generic struct (kind 2) or enum (3) whose name has the hash h, -1
// when there is none.
fn gt_gen_named(h: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    while i < g_gn_n {
        if __mem_load(g_gn_kind + i * 8) >= 2 && str_hash(__mem_load(g_gn_name + i * 8)) == h { mut r = i }
        mut i = i + 1
    }
}

// The generic declaration of the kind (2 struct, 3 enum) whose template is
// the struct or the enum number n, -1 when it has no type parameters.
fn gt_gen_of(kind: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    while i < g_gn_n {
        if __mem_load(g_gn_kind + i * 8) == kind && __mem_load(g_gn_decl + i * 8) == n { mut r = i }
        mut i = i + 1
    }
}

// The type of the template of the generic struct or enum g: its name
// without types.
fn gt_tmpl_type(g: i64) (r: i64)
{
    if __mem_load(g_gn_kind + g * 8) == 2 {
        mut r = ty_make(TYK_STRUCT, __mem_load(g_gn_decl + g * 8), str_hash(__mem_load(g_gn_name + g * 8)))
    } else {
        mut r = ty_enum(__mem_load(g_gn_decl + g * 8))
    }
}

// The NAME<...> number i gets its meaning: the copy of its generic struct
// or enum for its types, or, when they are made of type parameters, the
// generic itself (the type stays a TYK_APP).
fn gt_resolve(i: i64) (r: i64)
{
    let h: i64 = 0
    let g: i64 = 0
    let np: i64 = 0
    let args: i64 = 0
    let j: i64 = 0
    let a: i64 = 0
    let open: i64 = 0
    let t: i64 = 0
    let n: i64 = 0
    let line: i64 = 0
    let quiet: i64 = 0
    let s: string = 0
    mut r = 0
    if __mem_load(g_ap_st + i * 8) == 0 {
        __mem_store(g_ap_st + i * 8, 1)
        mut h = __mem_load(g_ap_name + i * 8)
        mut np = __mem_load(g_ap_np + i * 8)
        mut args = __mem_load(g_ap_args + i * 8)
        mut t = __mem_load(g_ap_ty + i * 8)
        mut line = __mem_load(g_ap_line + i * 8)
        mut quiet = __mem_load(g_ap_quiet + i * 8)
        // the types inside first: Option<Pair<i64, f64>>
        while j < np {
            mut a = gt_app_of(__mem_load(args + j * 8))
            if a >= 0 { mut r = gt_resolve(a) }
            if gn_open(__mem_load(args + j * 8)) == 1 { mut open = 1 }
            mut j = j + 1
        }
        mut g = gt_gen_named(h)
        if g < 0 {
            if quiet == 0 {
                if ty_decl(h) != 0 {
                    mut r = error_at(line, "this struct or enum has no type parameters, so its name takes no <...>", h)
                } else {
                    mut r = error_at(line, "there is no type of this name", h)
                }
            }
        } else {
            mut n = __mem_load(g_gn_np + g * 8)
            if n != np {
                if quiet == 0 {
                    mut s = str_join(str_join(str_join(str_join("this generic ", gt_kind_word(g)), " takes "), int_text(n)), " types in <...>, and here it has ")
                    mut r = error_at(line, str_join(s, int_text(np)), h)
                }
            } else {
                __mem_store(g_ap_gen + i * 8, g)
                if open == 0 {
                    if gn_cons_ok(g, args, line, h) == 1 { mut r = gt_inst(g, args, t, line) }
                }
            }
        }
        __mem_store(g_ap_st + i * 8, 2)
    }
    mut r = 0
}

fn gt_kind_word(g: i64) (r: string)
{
    mut r = "struct"
    if __mem_load(g_gn_kind + g * 8) == 3 { mut r = "enum" }
}

// The NAME<...> that have not got their meaning yet.
fn gt_flush() (r: i64)
{
    let i: i64 = 0
    mut r = 0
    while i < g_ap_n {
        if __mem_load(g_ap_st + i * 8) == 0 { mut r = gt_resolve(i) }
        mut i = i + 1
    }
}

// The copy of the generic struct or enum g for the types at args, which
// the type t becomes: the parser reads the declaration again with the
// type parameters standing for them.  The copies are kept with those of
// the generic functions (g_gi_*).
fn gt_inst(g: i64, args: i64, t: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let np: i64 = 0
    let n: i64 = 0
    let name: string = 0
    let s_idx: i64 = 0
    let s_tp: i64 = 0
    let s_on: i64 = 0
    let s_gen: i64 = 0
    let s_args: i64 = 0
    let s_name: string = 0
    let s_reading: i64 = 0
    let kind: i64 = 0
    let k: i64 = 0
    mut r = 0
    mut np = __mem_load(g_gn_np + g * 8)
    mut kind = __mem_load(g_gn_kind + g * 8)
    if __mem_load(g_gn_copies + g * 8) < 1000 { mut name = gn_copy_name(g, args) }
    if __mem_load(g_gn_copies + g * 8) >= 1000 || g_gn_name_len > 1000 {
        mut r = error_at(line, str_join(str_join("a generic ", gt_kind_word(g)), " with more than 1000 copies, or with a name of more than 1000 bytes: does it hold itself with a larger type each time?"), __mem_load(g_gn_name + g * 8))
    } else {
        mut s_idx = g_tok_idx
        mut s_tp = g_tp_n
        mut s_on = g_gx_on
        mut s_gen = g_gx_gen
        mut s_args = g_gx_args
        mut s_name = g_gx_name
        mut s_reading = g_reading
        mut g_gx_on = 1
        mut g_gx_gen = g
        mut g_gx_args = args
        mut g_gx_name = name
        mut g_reading = 1
        mut g_tok_idx = __mem_load(g_gn_tok + g * 8)
        if kind == 2 {
            mut r = parse_struct_decl()
            mut n = g_st_count - 1
        } else {
            mut r = parse_enum_decl()
            mut n = g_enum_n
        }
        mut g_gx_on = s_on
        mut g_gx_gen = s_gen
        mut g_gx_args = s_args
        mut g_gx_name = s_name
        mut g_reading = s_reading
        mut g_tok_idx = s_idx
        mut g_tp_n = s_tp
        mut i = gn_copy_add(g, args, n, name, line)
        __mem_store(g_gn_copies + g * 8, __mem_load(g_gn_copies + g * 8) + 1)
        if kind == 2 {
            __mem_store(g_ty_kind + t * 8, TYK_STRUCT)
        } else {
            __mem_store(g_ty_kind + t * 8, TYK_ENUM)
            // the pass knows the variants by their names
            if g_ck_vars != 0 {
                while k < g_enum_count {
                    if __mem_load(g_enum_of + k * 8) == n { mut r = eg_mput(g_ck_vars, __mem_load(g_enum_name + k * 8), k) }
                    mut k = k + 1
                }
            }
        }
        __mem_store(g_ty_a + t * 8, n)
        // the types that the copy names
        mut r = gt_flush()
    }
    mut r = 0
}

// The variant of the enum en whose number is tag, -1 when it has none.
fn gt_variant(en: i64, tag: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    while i < g_enum_count {
        if __mem_load(g_enum_of + i * 8) == en && __mem_load(g_enum_tag + i * 8) == tag { mut r = i }
        mut i = i + 1
    }
}

// The generic struct or enum whose copy the type t is, -1 for any other
// type.
fn gt_copy_of(t: i64) (r: i64)
{
    let a: i64 = 0
    mut r = -1
    mut a = gt_app_of(t)
    if a >= 0 {
        if ty_kind(t) == TYK_STRUCT || ty_kind(t) == TYK_ENUM { mut r = __mem_load(g_ap_gen + a * 8) }
    }
}

// 1 when a value of the type f may go where one of the type t is wanted
// as it is: one is a copy of a generic struct or enum, the other its
// template, and they have as many words.
fn gt_compat(t: i64, f: i64) (r: i64)
{
    let g: i64 = 0
    mut r = 0
    mut g = gt_copy_of(f)
    if g >= 0 {
        if t == gt_tmpl_type(g) && type_words(t) == type_words(f) { mut r = 1 }
    }
    mut g = gt_copy_of(t)
    if g >= 0 {
        if f == gt_tmpl_type(g) && type_words(t) == type_words(f) { mut r = 1 }
    }
}

// The types of the generic g that want, the type of the place a value
// goes to, gives when it is a copy of g: 1 with them in binds, else 0.
fn gt_binds_of_want(g: i64, want: i64, binds: i64) (r: i64)
{
    let a: i64 = 0
    let j: i64 = 0
    let args: i64 = 0
    mut r = 0
    if gt_copy_of(want) == g {
        mut a = gt_app_of(want)
        mut args = __mem_load(g_ap_args + a * 8)
        while j < __mem_load(g_gn_np + g * 8) {
            __mem_store(binds + j * 8, __mem_load(args + j * 8))
            mut j = j + 1
        }
        mut r = 1
    }
}

// 1 when every type parameter of g has a type in binds that is made of no
// type parameter.
fn gt_all_bound(g: i64, binds: i64) (r: i64)
{
    let j: i64 = 0
    let c: i64 = 0
    mut r = 1
    while j < __mem_load(g_gn_np + g * 8) {
        mut c = __mem_load(binds + j * 8)
        if c == 0 { mut r = 0 } else { if gn_open(c) == 1 { mut r = 0 } }
        mut j = j + 1
    }
}

fn gt_new_binds(g: i64) (r: i64)
{
    let j: i64 = 0
    mut r = malloc(__mem_load(g_gn_np + g * 8) * 8 + 8)
    while j < __mem_load(g_gn_np + g * 8) {
        __mem_store(r + j * 8, 0)
        mut j = j + 1
    }
}

// The struct literal nd of the template st of the generic struct g: the
// number of the copy that it is, from the type of the place (want) or from
// the types of the values of its fields; -1 when it stays a value of the
// template.
fn ck_gen_struct(nd: i64, g: i64, st: i64, want: i64) (r: i64)
{
    let binds: i64 = 0
    let lit: i64 = 0
    let w: i64 = 0
    let s: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    let r2: i64 = 0
    mut r = -1
    mut binds = gt_new_binds(g)
    if gt_binds_of_want(g, want, binds) == 0 {
        mut w = ast_field(nd, g_ast_a)
        while w > 0 {
            mut s = ast_field(w, g_ast_a)
            if ck_sf(st, ast_field(ast_field(s, g_ast_a), g_ast_val)) >= 0 { put_b(s, ck_value(ast_field(s, g_ast_b))) }
            mut w = ast_field(w, g_ast_b)
        }
        while lit < 2 {
            mut w = ast_field(nd, g_ast_a)
            while w > 0 {
                mut s = ast_field(w, g_ast_a)
                mut i = ck_sf(st, ast_field(ast_field(s, g_ast_a), g_ast_val))
                if i >= 0 { mut r2 = gn_unify(g, __mem_load(g_sf_ty + i * 8), ty_at(ast_field(s, g_ast_b)), binds, lit) }
                mut w = ast_field(w, g_ast_b)
            }
            mut lit = lit + 1
        }
        mut g_gn_conflict = 0
    }
    if g_ck_tmpl == 1 { mut r2 = gt_tmpl_cons(g, binds, ast_line(nd)) }
    if g_ck_tmpl == 0 && gt_all_bound(g, binds) == 1 && want != gt_tmpl_type(g) {
        if gn_cons_ok(g, binds, ast_line(nd), __mem_load(g_gn_name + g * 8)) == 1 {
            mut t = gt_app(str_hash(__mem_load(g_gn_name + g * 8)), binds, __mem_load(g_gn_np + g * 8), ast_line(nd))
            if ty_kind(t) == TYK_STRUCT { mut r = ty_of(t) }
        }
    }
}

// The variant number v of the template of the generic enum g, named by nd
// (a name, or a call with the arguments args): the number of the variant
// of the copy that it is, from the type of the place (want) or from the
// type of its value; -1 when it stays one of the template.  nd gets the
// name of the variant of the copy.
fn ck_gen_variant(nd: i64, g: i64, v: i64, args: i64, want: i64) (r: i64)
{
    let binds: i64 = 0
    let lit: i64 = 0
    let a: i64 = 0
    let t: i64 = 0
    let r2: i64 = 0
    let w: i64 = 0
    let i: i64 = 0
    mut r = -1
    mut binds = gt_new_binds(g)
    if gt_binds_of_want(g, want, binds) == 0 && args > 0 {
        // each value against its type: several values are the fields of
        // the struct of the variant (=== Patterns ===)
        mut w = args
        while w > 0 {
            mut a = ck_value(ast_field(w, g_ast_a))
            put_a(w, a)
            if __mem_load(g_enum_has_arg + v * 8) == 1 && (i == 0 || i < pt_nv(v)) {
                mut lit = 0
                while lit < 2 {
                    mut r2 = gn_unify(g, pt_value_ty(v, i), ty_at(a), binds, lit)
                    mut lit = lit + 1
                }
            }
            mut i = i + 1
            mut w = ast_field(w, g_ast_b)
        }
        mut g_gn_conflict = 0
    }
    if g_ck_tmpl == 1 { mut r2 = gt_tmpl_cons(g, binds, ast_line(nd)) }
    if g_ck_tmpl == 0 && gt_all_bound(g, binds) == 1 && want != gt_tmpl_type(g) && gn_cons_ok(g, binds, ast_line(nd), __mem_load(g_gn_name + g * 8)) == 1 {
        mut t = gt_app(str_hash(__mem_load(g_gn_name + g * 8)), binds, __mem_load(g_gn_np + g * 8), ast_line(nd))
        if ty_kind(t) == TYK_ENUM {
            mut r = gt_variant(ty_of(t), __mem_load(g_enum_tag + v * 8))
            if r >= 0 { put_name(nd, __mem_load(g_enum_name + r * 8)) }
        }
    }
}

// The variant number v that a pattern of a match names, on a value of the
// type t: when t is a copy of the generic enum of v, the variant of the
// copy, and the pattern c gets its name.
fn ck_gen_pattern(c: i64, v: i64, t: i64) (r: i64)
{
    let g: i64 = 0
    mut r = v
    mut g = gt_copy_of(t)
    if g >= 0 && ty_kind(t) == TYK_ENUM {
        if gt_gen_of(3, __mem_load(g_enum_of + v * 8)) == g {
            mut r = gt_variant(ty_of(t), __mem_load(g_enum_tag + v * 8))
            if r >= 0 {
                put_name(c, __mem_load(g_enum_name + r * 8))
            } else {
                mut r = v
            }
        }
    }
}

// --- constraints ---
//
// fn max<T: Comparable>(a: T, b: T) (r: T): a type parameter may have
// constraints, the built-in ones of design doc 03 (D4); a program makes
// none of its own.  Each allows some kinds of types:
//   Numeric      the whole numbers and the floats
//   Comparable   the whole numbers and the floats (they have an order)
//   Hashable     the whole numbers, bool and string
//   Display      the whole numbers, the floats, bool and string
// T: A + B allows the kinds that both allow, so T: Numeric + Hashable is
// a whole number.  A call (and a type NAME<...>) whose types are of
// another kind is an error where it stands (gn_cons_ok).  In the template
// an operation on a value of T is one that every kind it allows has
// (ck_tp_op): + - * / and a unary - the numbers, < <= > >= the numbers,
// == and != the numbers, bool and string, % and the bitwise operators
// the whole numbers, print and println all four, T(x) the numbers.  T
// without a constraint may be any type, a struct too, so it has none of
// these.

// The kinds of types, as bits: 1 a whole number, 2 a float, 4 bool, 8
// string, 16 any other type.
const GK_INT = 1
const GK_NUM = 3
const GK_EQ = 15
const GK_HASH = 13          // whole numbers, bool and strings: Hashable
const GK_ANY = 31
const GK_ARITH = 32         // with the kinds an operation needs: arithmetic,
                            //   which Numeric alone gives (not Comparable)
let g_gn_cons: i64 = 0      // by declaration: the constraints of each
                            //   type parameter (an address of np words)
let g_tp_cons: i64 = 0      // those of g_tp while a declaration is read
let g_au_n: i64 = 0         // the NAME<...> read in generic declarations:
let g_au_cap: i64 = 0       //   the type, the generic it is read in and
let g_au_t: i64 = 0         //   its line, so that the constraints of the
let g_au_g: i64 = 0         //   ones made of type parameters are checked
let g_au_line: i64 = 0      //   with those of the generic (gt_uses_ok)

// The constraint named name, as a bit: 1 Numeric, 2 Comparable, 4
// Hashable, 8 Display; 0 for another name.
fn gn_cons_bit(name: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "Numeric") == 1 { mut r = 1 }
    if my_str_eq(name, "Comparable") == 1 { mut r = 2 }
    if my_str_eq(name, "Hashable") == 1 { mut r = 4 }
    if my_str_eq(name, "Display") == 1 { mut r = 8 }
}

// The name of the constraint bit b.
fn gn_cons_name(b: i64) (r: string)
{
    mut r = "Numeric"
    if b == 2 { mut r = "Comparable" }
    if b == 4 { mut r = "Hashable" }
    if b == 8 { mut r = "Display" }
}

// The kinds of types that the constraints c (bits) allow.
fn gn_cons_kinds(c: i64) (r: i64)
{
    mut r = GK_ANY
    if c & 1 != 0 { mut r = r & GK_NUM }
    if c & 2 != 0 { mut r = r & GK_NUM }
    if c & 4 != 0 { mut r = r & GK_HASH }
    if c & 8 != 0 { mut r = r & GK_EQ }
}

// The kind of the type t; for a type parameter of the template that the
// pass checks, the kinds its constraints allow; 0 when that is not known
// (a type parameter of another declaration).
fn gn_type_kinds(t: i64) (r: i64)
{
    let i: i64 = -1
    mut r = 16
    if ty_is_int(t) == 1 { mut r = 1 }
    if t == TY_F32 || t == TY_F64 || t == TY_FLOAT { mut r = 2 }
    if t == TY_BOOL { mut r = 4 }
    if t == TY_STR { mut r = 8 }
    if ty_kind(t) == TYK_PARAM {
        mut r = 0
        if g_ck_tmpl == 1 { mut i = gn_tp_index(g_ck_tmpl_g, ty_of(t)) }
        if i >= 0 { mut r = gn_cons_kinds(__mem_load(__mem_load(g_gn_cons + g_ck_tmpl_g * 8) + i * 8)) }
    }
    if t == TY_ANY { mut r = 0 }
}

// The constraints of the type parameter t of the template being checked,
// 0 for none or outside a template.
fn gn_param_cons(t: i64) (r: i64)
{
    let i: i64 = -1
    mut r = 0
    if g_ck_tmpl == 1 && ty_kind(t) == TYK_PARAM { mut i = gn_tp_index(g_ck_tmpl_g, ty_of(t)) }
    if i >= 0 { mut r = __mem_load(__mem_load(g_gn_cons + g_ck_tmpl_g * 8) + i * 8) }
}

// In a template: the operation what on a value of the type t, which the
// kinds of types need have (need), and Numeric when need has GK_ARITH.  A
// type parameter whose constraints allow a kind without it, or arithmetic
// without Numeric (T: Comparable), is an error.
fn ck_tp_op(line: i64, t: i64, need: i64, what: string, hint: string) (r: i64)
{
    let k: i64 = 0
    let s: string = 0
    let arith: i64 = 0
    mut r = 0
    if need >= GK_ARITH {
        mut need = need - GK_ARITH
        mut arith = 1
    }
    if g_ck_tmpl == 1 && (ty_kind(t) == TYK_PARAM || ty_kind(t) == TYK_APP) {
        mut k = gn_type_kinds(t)
        if ty_kind(t) == TYK_APP { mut k = 16 }
        if k != 0 && (k & (GK_ANY - need) != 0 || arith == 1 && ty_kind(t) == TYK_PARAM && gn_param_cons(t) & 1 == 0) {
            if ty_kind(t) == TYK_PARAM {
                mut s = str_join(str_join(str_join(str_join("the type parameter ", ty_name(t)), " may be a type without "), what), "; its constraints say what it has")
                mut s = str_join(str_join(str_join(str_join(str_join(s, ", as in <"), ty_name(t)), ": "), hint), ">")
            } else {
                mut s = str_join(str_join(str_join("a value of the type ", ty_name(t)), " has no "), what)
            }
            mut r = error_at(line, s, 0)
            mut r = 1
        }
    }
}

// The operator v of a template's ck_binop on values of the types ta and
// tb: what the kinds of types need have, and its text.
fn ck_tp_binop(line: i64, v: i64, ta: i64, tb: i64) (r: i64)
{
    let need: i64 = GK_ANY
    let what: string = 0
    let hint: string = "Numeric"
    mut r = 0
    if v == '+' { mut need = GK_NUM + GK_ARITH mut what = "+" }
    if v == '-' { mut need = GK_NUM + GK_ARITH mut what = "-" }
    if v == '*' { mut need = GK_NUM + GK_ARITH mut what = "*" }
    if v == '/' { mut need = GK_NUM + GK_ARITH mut what = "/" }
    if v == '%' { mut need = GK_INT + GK_ARITH mut what = "% (a float has none)" mut hint = "Numeric + Hashable" }
    if v == '&' || v == '|' || v == '^' || v == OP_SHL || v == OP_SHR { mut need = GK_INT + GK_ARITH mut what = "bitwise operators (a float has none)" mut hint = "Numeric + Hashable" }
    if v == '<' || v == '>' || v == OP_LE || v == OP_GE { mut need = GK_NUM mut what = "an order (< <= > >=)" mut hint = "Comparable" }
    if v == OP_EQ || v == OP_NE { mut need = GK_EQ mut what = "== and !=" mut hint = "Hashable" }
    if need != GK_ANY {
        mut r = ck_tp_op(line, ta, need, what, hint)
        if r == 0 { mut r = ck_tp_op(line, tb, need, what, hint) }
    }
    mut r = 0
}

// The types at binds for the generic declaration g, named name, at line:
// 1 when each is of a kind that the constraints of its type parameter
// allow, else an error and 0.
fn gn_cons_ok(g: i64, binds: i64, line: i64, name: i64) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let b: i64 = 1
    let s: string = 0
    mut r = 1
    while i < __mem_load(g_gn_np + g * 8) && r == 1 {
        mut c = __mem_load(__mem_load(g_gn_cons + g * 8) + i * 8)
        // the first constraint that the type does not meet
        mut b = 1
        while b < 16 && (c & b == 0 || gn_cons_meets(b, __mem_load(binds + i * 8)) == 1) { mut b = b * 2 }
        if b < 16 {
            mut r = 0
            mut s = str_join(str_join(str_join(str_join("the type parameter ", __mem_load(__mem_load(g_gn_tp + g * 8) + i * 8)), " is "), gn_cons_name(b)), ", and ")
            if ty_kind(__mem_load(binds + i * 8)) == TYK_PARAM {
                mut s = str_join(str_join(s, ty_name(__mem_load(binds + i * 8))), " here is a type parameter whose constraints do not say so")
            } else {
                mut s = str_join(str_join(s, ty_name(__mem_load(binds + i * 8))), " is not")
            }
            mut k = error_at(line, s, name)
        }
        mut i = i + 1
    }
}

// 1 when the type t meets the constraint b (one bit): its kinds are those
// of b; a type parameter of the template being checked meets Numeric only
// when it is Numeric itself (Comparable gives no arithmetic).
fn gn_cons_meets(b: i64, t: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 1
    mut k = gn_type_kinds(t)
    if k != 0 && k & (GK_ANY - gn_cons_kinds(b)) != 0 { mut r = 0 }
    if r == 1 && b == 1 && ty_kind(t) == TYK_PARAM && g_ck_tmpl == 1 && gn_param_cons(t) & 1 == 0 { mut r = 0 }
}

// The type t, NAME<...>, is read in the declaration of a generic, which
// gn_add adds next (g_gn_n).
fn gt_use(t: i64, line: i64)
{
    if g_au_n >= g_au_cap {
        if g_au_cap == 0 {
            mut g_au_cap = 64
            mut g_au_t = malloc(512)
            mut g_au_g = malloc(512)
            mut g_au_line = malloc(512)
        } else {
            mut g_au_t = grow_table(g_au_t, g_au_cap * 8)
            mut g_au_g = grow_table(g_au_g, g_au_cap * 8)
            mut g_au_line = grow_table(g_au_line, g_au_cap * 8)
            mut g_au_cap = g_au_cap * 2
        }
    }
    __mem_store(g_au_t + g_au_n * 8, t)
    __mem_store(g_au_g + g_au_n * 8, g_gn_n)
    __mem_store(g_au_line + g_au_n * 8, line)
    mut g_au_n = g_au_n + 1
}

// The NAME<...> of the declarations of generics that are made of their
// type parameters (Box<T> in fn f<T>) meet the constraints of NAME with
// what the constraints of those parameters say: struct Box<T: Display>
// needs fn f<T: Display>.  A generic function with such an error is bad.
fn gt_uses_ok() (r: i64)
{
    let u: i64 = 0
    let t: i64 = 0
    let a: i64 = 0
    let g: i64 = 0
    let gu: i64 = 0
    let e: i64 = 0
    mut r = 0
    while u < g_au_n {
        mut t = __mem_load(g_au_t + u * 8)
        mut gu = __mem_load(g_au_g + u * 8)
        mut a = gt_app_of(t)
        if a >= 0 && gu < g_gn_n && gn_open(t) == 1 {
            mut g = __mem_load(g_ap_gen + a * 8)
            if g >= 0 {
                mut e = g_compile_errors
                mut g_ck_tmpl = 1
                mut g_ck_tmpl_g = gu
                mut r = gn_cons_ok(g, __mem_load(g_ap_args + a * 8), __mem_load(g_au_line + u * 8), __mem_load(g_gn_name + g * 8))
                mut g_ck_tmpl = 0
                if g_compile_errors > e { __mem_store(g_gn_bad + gu * 8, 1) }
            }
        }
        mut u = u + 1
    }
}

// In a template: a struct or a variant of the generic g whose types its
// parts give (binds) meets the constraints of g; it stays a value of the
// template of g.
fn gt_tmpl_cons(g: i64, binds: i64, line: i64) (r: i64)
{
    let j: i64 = 0
    mut r = 1
    while j < __mem_load(g_gn_np + g * 8) {
        if __mem_load(binds + j * 8) == 0 { mut r = 0 }
        mut j = j + 1
    }
    if r == 1 { mut r = gn_cons_ok(g, binds, line, __mem_load(g_gn_name + g * 8)) }
}

// The template struct whose fields a value of the type t has when t is
// NAME<...> made of type parameters, -1 for any other type.
fn gt_open_struct(t: i64) (r: i64)
{
    let a: i64 = 0
    let g: i64 = 0
    mut r = -1
    if ty_kind(t) == TYK_APP {
        mut a = ty_of(t)
        mut g = __mem_load(g_ap_gen + a * 8)
        if g >= 0 {
            if __mem_load(g_gn_kind + g * 8) == 2 { mut r = __mem_load(g_gn_decl + g * 8) }
        }
    }
}
