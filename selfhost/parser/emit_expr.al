// alang self-hosting compiler (selfhost/parser.al): the DFVM output of expressions.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Closures in the output ===

fn dfvm_closure_name(n: i64) (r: i64)
{
    let buf: i64 = 0
    let len: i64 = 0
    let div: i64 = 0
    let m: i64 = 0
    mut buf = malloc(32)
    __byte_store(buf, 0, '_')
    __byte_store(buf, 1, '_')
    __byte_store(buf, 2, 'c')
    __byte_store(buf, 3, 'l')
    __byte_store(buf, 4, '_')
    mut len = 5
    mut div = 1
    while n / div >= 10 {
        mut div = div * 10
    }
    mut m = n
    while div > 0 {
        __byte_store(buf, len, 48 + m / div)
        mut len = len + 1
        mut m = m - (m / div) * div
        mut div = div / 10
    }
    __byte_store(buf, len, 0)
    mut r = buf
}

// 1 when name is a variable of the function around the closure that is
// being written.
fn dfvm_outer_var(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut r = 0
    mut h = str_hash(name)
    mut i = 0
    while i < g_dfvm_outer_n {
        if __mem_load(g_dfvm_outer + i * 8) == h {
            mut r = 1
        }
        mut i = i + 1
    }
}

// The error for a name that a closure uses and cannot have: the variable
// that the let around the closure is declaring.
fn dfvm_outer_error(name: i64) (r: i64)
{
    mut r = compile_error("a closure cannot use the variable it is stored in (the variable has no value yet when the closure is made)", name)
    mut r = 0
}

// The value of a closure that took over ncap variables: a record of
// 8 + 8 * ncap bytes with the address of the closure's code and a copy of
// each variable as it is now.  The value is the address of the record
// with a minus sign, which is how a call tells a record from a plain
// function value (dfvm_value_call).  The memory comes from the builtin
// alloc_record, which threads may call at the same time; records are
// never given back.
fn dfvm_closure_record(cname: i64, body_off: i64, ncap: i64, cap_name: i64, cap_off: i64) (r: i64)
{
    let t: i64 = 0
    let size: i64 = 0
    let i: i64 = 0
    mut size = 8 + ncap * 8
    mut t = dfvm_temp("__dfvm_cl")
    mut r = dfvm_ins_i64(size)
    mut r = dfvm_ins_builtin(BI_ALLOC_RECORD, 1)
    mut r = dfvm_ins_slot(INS_POP_LOCAL, t, "__dfvm_cl")
    // the code
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__dfvm_cl")
    mut r = dfvm_ins_fn(cname, body_off)
    mut r = dfvm_ins_mem(1, 0)
    // the copies
    mut i = 0
    while i < ncap {
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__dfvm_cl")
        mut r = dfvm_ins_i64(8 + i * 8)
        mut r = dfvm_ins(INS_I64_ADD)
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, __mem_load(cap_off + i * 8), __mem_load(cap_name + i * 8))
        mut r = dfvm_ins_mem(1, 0)
        mut i = i + 1
    }
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__dfvm_cl")
    mut r = dfvm_ins(INS_I64_SUB)
    mut r = 0
}

// 1 when the statements nd assign the variable name: a `mut name = ...`
// or `let name ...`, or a compound assignment to it, anywhere in them,
// also inside if, while, for, loop and match.  Closures are not looked
// into: their variables are their own.
fn assigns_name(nd: i64, name: i64) (r: i64)
{
    let s: i64 = 0
    let k: i64 = 0
    let t: i64 = 0
    let found: i64 = 0
    mut found = 0
    mut s = nd
    while s > 0 {
        mut k = __mem_load(g_ast_kind + s * 8)
        if k == ND_LIST {
            if assigns_name(__mem_load(g_ast_a + s * 8), name) == 1 { mut found = 1 }
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            if k == ND_LET {
                if my_str_eq(__mem_load(g_ast_val + s * 8), name) == 1 { mut found = 1 }
            }
            if k == ND_LET_MULTI {
                mut t = __mem_load(g_ast_a + s * 8)
                while t > 0 {
                    if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + t * 8) * 8), name) == 1 { mut found = 1 }
                    mut t = __mem_load(g_ast_b + t * 8)
                }
            }
            if k == ND_ASSIGN {
                mut t = __mem_load(g_ast_a + s * 8)
                if t > 0 {
                    if __mem_load(g_ast_kind + t * 8) == ND_IDENT {
                        if my_str_eq(__mem_load(g_ast_val + t * 8), name) == 1 { mut found = 1 }
                    }
                }
            }
            if k == ND_IF {
                if assigns_name(__mem_load(g_ast_b + s * 8), name) == 1 { mut found = 1 }
                if assigns_name(__mem_load(g_ast_c + s * 8), name) == 1 { mut found = 1 }
            }
            if k == ND_WHILE {
                if assigns_name(__mem_load(g_ast_b + s * 8), name) == 1 { mut found = 1 }
            }
            if k == ND_FOR {
                if assigns_name(__mem_load(g_ast_c + s * 8), name) == 1 { mut found = 1 }
            }
            if k == ND_MATCH {
                if assigns_name(__mem_load(g_ast_b + s * 8), name) == 1 { mut found = 1 }
            }
            if k == ND_CASE {
                if assigns_name(__mem_load(g_ast_b + s * 8), name) == 1 { mut found = 1 }
            }
            if k == ND_REGION {
                if assigns_name(__mem_load(g_ast_a + s * 8), name) == 1 { mut found = 1 }
            }
            mut s = 0
        }
    }
    mut r = found
}

// The body of a closure that is a block, written like the body of a
// function (dfvm_func_body): the value of the last statement becomes the
// result when the closure declares one and never assigns it, and the
// result variable is what the closure returns.
fn dfvm_closure_block(extra: i64, rets: i64, body: i64) (r: i64)
{
    let res_name: i64 = 0
    let res_off: i64 = 0
    let last_nd: i64 = 0
    if rets > 0 {
        if body > 0 {
            mut res_name = extract_name(rets)
            if res_name > 0 {
                mut res_off = var_lookup(res_name)
                mut last_nd = find_last_stmt(body)
                if res_off >= 0 {
                    if last_nd > 0 {
                        if last_nd == ast_field(extra, g_ast_c) {
                            mut g_dfvm_last = last_nd
                            mut g_dfvm_last_off = res_off
                            mut g_dfvm_last_name = res_name
                        }
                    }
                }
            }
        }
    }
    if body > 0 {
        mut r = dfvm_stmt(body)
    }
    mut g_dfvm_last = 0
    mut r = dfvm_retval(rets, code_words(g_dfvm_ret_code))
    mut r = 0
}

// A closure.  Its code is a function of its own, "__cl_N", written where
// the closure stands with a branch around it.
//
// The closure sees its parameters, the globals and the variables of the
// function around it.  Of those variables it gets a copy, made when the
// closure is made: what the closure changes afterwards, it changes in its
// own copy, which it keeps from call to call, and the function never
// sees it.  A closure without such variables is a plain function value
// (push_fn).  One with such variables is a record that holds the copies
// (dfvm_closure_record); its function gets the address of the record as
// one more parameter after its own, `__dfvm_env`.
//
// Which variables: the names the parser found in the closure
// (clo_free_names) that are variables of the function around it now.
// Not the hidden locals of the compiler, and not the variable that the let
// around the closure is declaring.  Of a slice or a struct every word is
// taken over.
fn dfvm_closure(nd: i64) (r: i64)
{
    let params: i64 = 0
    let body: i64 = 0
    let extra: i64 = 0
    let is_block: i64 = 0
    let rets: i64 = 0
    let free: i64 = 0
    let saved_vc: i64 = 0
    let cname: i64 = 0
    let p: i64 = 0
    let pn: i64 = 0
    let lvc: i64 = 0
    let br_pos: i64 = 0
    let body_off: i64 = 0
    let ncap: i64 = 0
    let cap_name: i64 = 0
    let cap_off: i64 = 0
    let cap_type: i64 = 0
    let cap_fret: i64 = 0
    let res_float: i64 = 0
    let q: i64 = 0
    let fnm: string = 0
    let ok: i64 = 0
    let env_off: i64 = 0
    let saved_dfile: i64 = 0
    let saved_dline: i64 = 0
    mut params = ast_field(nd, g_ast_a)
    mut body = ast_field(nd, g_ast_b)
    mut extra = ast_field(nd, g_ast_c)
    if extra > 0 {
        mut is_block = ast_field(extra, g_ast_val)
        mut rets = ast_field(extra, g_ast_a)
        mut free = ast_field(extra, g_ast_b)
    }
    mut saved_vc = g_var_count
    // The variables the closure takes over
    mut ncap = 0
    if saved_vc > 0 {
        mut q = free
        while q > 0 {
            mut ncap = ncap + 1
            mut q = __mem_load(g_ast_b + q * 8)
        }
    }
    let w: i64 = 0
    let wn: i64 = 0
    if ncap > 0 {
        // the words of all variables
        mut q = free
        mut ncap = 0
        while q > 0 {
            mut fnm = __mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8)
            if var_lookup(fnm) >= 0 { mut ncap = ncap + code_words(var_type_lookup(fnm)) }
            mut q = __mem_load(g_ast_b + q * 8)
        }
        mut cap_name = malloc(ncap * 8 + 8)
        mut cap_off = malloc(ncap * 8 + 8)
        mut cap_type = malloc(ncap * 8 + 8)
        mut cap_fret = malloc(ncap * 8 + 8)
        mut ncap = 0
        mut q = free
        while q > 0 {
            mut fnm = __mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8)
            mut ok = 1
            if __byte_load(fnm, 0) == '_' {
                if __byte_load(fnm, 1) == '_' { mut ok = 0 }
            }
            if ok == 1 {
                if var_lookup(fnm) < 0 { mut ok = 0 }
            }
            if ok == 1 {
                if g_dfvm_let_new != 0 {
                    if my_str_eq(g_dfvm_let_new, fnm) == 1 { mut ok = 0 }
                }
            }
            if ok == 1 {
                mut wn = code_words(var_type_lookup(fnm))
                mut w = 0
                while w < wn {
                    __mem_store(cap_name + ncap * 8, dfvm_field_slot_name(fnm, w * 8))
                    __mem_store(cap_off + ncap * 8, var_lookup(dfvm_field_slot_name(fnm, w * 8)))
                    __mem_store(cap_type + ncap * 8, 0)
                    __mem_store(cap_fret + ncap * 8, 0)
                    if w == 0 {
                        __mem_store(cap_type + ncap * 8, var_type_lookup(fnm))
                        __mem_store(cap_fret + ncap * 8, var_fret_lookup(fnm))
                    }
                    mut ncap = ncap + 1
                    mut w = w + 1
                }
            }
            mut q = __mem_load(g_ast_b + q * 8)
        }
    }
    if ncap > 250 {
        mut r = compile_error("a closure uses too many variables of the function around it (limit 250 words)", 0)
        mut ncap = 250
    }
    // Branch over the closure body
    mut br_pos = dfvm_br_fwd(INS_BR)
    // Every closure gets a name of its own, "__cl_N", in a buffer of its
    // own (dfvm_closure_name).
    let cn: i64 = 0
    mut cn = g_closure_counter
    mut cname = dfvm_closure_name(cn)
    mut g_closure_counter = g_closure_counter + 1
    // Register the closure function at current position
    mut r = dfvm_fn_add(g_dfvm, cname)
    mut body_off = dfvm_pos(g_dfvm)
    // the closure has the place of the statement around it until its own
    // statements; the DFVM assembler goes back to that place at its end
    mut saved_dfile = g_da_file
    mut saved_dline = g_da_line
    mut g_da_depth = g_da_depth + 1
    mut r = dfvm_func_begin(cname)
    // Save the variable table of the function around the closure: the
    // closure's own variables take its place.  (The float marks were not
    // saved before, and the first variables of the function lost them.)
    let vtbl_size: i64 = 0
    let vbuf_name: i64 = 0
    let vbuf_off: i64 = 0
    let vbuf_type: i64 = 0
    let vbuf_cap: i64 = 0
    let vbuf_fret: i64 = 0
    let si: i64 = 0
    mut vtbl_size = saved_vc
    if vtbl_size > 0 {
        mut vbuf_name = malloc(vtbl_size * 8)
        mut vbuf_off = malloc(vtbl_size * 8)
        mut vbuf_type = malloc(vtbl_size * 8)
        mut vbuf_cap = malloc(vtbl_size * 8)
        mut vbuf_fret = malloc(vtbl_size * 8)
        mut si = 0
        while si < vtbl_size {
            __mem_store(vbuf_name + si * 8, __mem_load(g_var_name + si * 8))
            __mem_store(vbuf_off + si * 8, __mem_load(g_var_off + si * 8))
            __mem_store(vbuf_type + si * 8, __mem_load(g_var_type + si * 8))
            __mem_store(vbuf_cap + si * 8, __mem_load(g_var_cap + si * 8))
            __mem_store(vbuf_fret + si * 8, __mem_load(g_var_fret + si * 8))
            mut si = si + 1
        }
    }
    // The slots of the closure's function: its parameters, the record,
    // its result variables, and one local for every variable taken over.
    mut g_var_count = 0
    mut lvc = 0
    // (a slice or a struct takes a slot for every word, as in a function:
    // dfvm_param_decl)
    mut p = params
    while p > 0 {
        mut pn = extract_name(p)
        if pn > 0 {
            mut lvc = dfvm_param_decl(pn, type_code(extract_type(p)), lvc, "param")
        }
        mut p = extract_next(p)
    }
    mut env_off = 0
    if ncap > 0 {
        mut env_off = lvc
        mut r = dfvm_var_add("__dfvm_env", lvc)
        mut r = dfvm_slot_decl("param", "__dfvm_env")
        mut lvc = lvc + 1
    }
    mut p = rets
    while p > 0 {
        mut pn = extract_name(p)
        if pn > 0 {
            mut lvc = dfvm_param_decl(pn, type_code(extract_type(p)), lvc, "ret")
        }
        mut p = extract_next(p)
    }
    mut si = 0
    while si < ncap {
        mut pn = __mem_load(cap_name + si * 8)
        mut r = dfvm_var_add(pn, lvc)
        mut r = var_type_add(pn, __mem_load(cap_type + si * 8))
        mut r = var_fret_add(pn, __mem_load(cap_fret + si * 8))
        __mem_store(g_var_cap + lvc * 8, 8 + si * 8)
        mut r = dfvm_slot_decl("local", pn)
        mut lvc = lvc + 1
        mut si = si + 1
    }
    mut g_var_count = lvc
    // What belongs to the function around the closure and not to it
    let saved_outer: i64 = 0
    let saved_outer_n: i64 = 0
    let saved_self: i64 = 0
    let saved_ncap: i64 = 0
    let saved_env: i64 = 0
    let saved_let: i64 = 0
    let saved_cv: i64 = 0
    let saved_last: i64 = 0
    let saved_last_off: i64 = 0
    let saved_last_name: i64 = 0
    let saved_loop: i64 = 0
    let saved_match: i64 = 0
    let saved_coro: i64 = 0
    let saved_rgn: i64 = 0
    let saved_lrgn: i64 = 0
    mut saved_outer = g_dfvm_outer
    mut saved_outer_n = g_dfvm_outer_n
    mut saved_self = g_dfvm_outer_self
    mut saved_ncap = g_dfvm_ncap
    mut saved_env = g_dfvm_env_off
    mut saved_let = g_dfvm_let_new
    mut saved_cv = g_dfvm_cv_depth
    mut saved_last = g_dfvm_last
    mut saved_last_off = g_dfvm_last_off
    mut saved_last_name = g_dfvm_last_name
    mut saved_loop = g_dfvm_loop
    mut saved_match = g_dfvm_match_depth
    mut saved_coro = g_dfvm_in_coro
    mut saved_rgn = g_dfvm_rgn
    mut saved_lrgn = g_dfvm_loop_rgn
    mut g_dfvm_rgn = 0
    mut g_dfvm_loop_rgn = 0
    // a closure has no contracts of its own, and not those around it
    let saved_ens: i64 = 0
    mut saved_ens = g_dfvm_ens
    mut g_dfvm_ens = 0
    mut g_dfvm_outer = vbuf_name
    mut g_dfvm_outer_n = vtbl_size
    mut g_dfvm_outer_self = saved_let
    mut g_dfvm_ncap = ncap
    mut g_dfvm_env_off = env_off
    mut g_dfvm_let_new = 0
    mut g_dfvm_cv_depth = 0
    mut g_dfvm_last = 0
    mut g_dfvm_loop = 0
    mut g_dfvm_match_depth = 0
    mut g_dfvm_in_coro = 0
    mut r = dfvm_params_cut(params)
    // The type code of the result: with a result declaration its type
    // says it, without one the expression does (a literal float alone is
    // an f64).  A slice result is given with ret2, both words.
    let saved_ret: i64 = 0
    let saved_multi: i64 = 0
    mut saved_ret = g_dfvm_ret_code
    // a return in the closure is the closure's, which gives one result
    let saved_rets: i64 = 0
    mut saved_multi = g_dfvm_multi
    mut saved_rets = g_dfvm_rets
    mut g_dfvm_multi = 0
    mut g_dfvm_rets = rets
    mut res_float = 0
    if is_block == 1 {
        if rets > 0 { mut res_float = type_code(extract_type(rets)) }
        mut g_dfvm_ret_code = res_float
        mut r = dfvm_closure_block(extra, rets, body)
    } else if body > 0 {
        mut res_float = dfvm_type(body)
        if res_float == 3 { mut res_float = 1 }
        mut r = dfvm_value(body, res_float)
    }
    mut g_dfvm_ret_code = saved_ret
    mut g_dfvm_multi = saved_multi
    mut g_dfvm_rets = saved_rets
    mut g_dfvm_outer = saved_outer
    mut g_dfvm_outer_n = saved_outer_n
    mut g_dfvm_outer_self = saved_self
    mut g_dfvm_ncap = saved_ncap
    mut g_dfvm_env_off = saved_env
    mut g_dfvm_let_new = saved_let
    mut g_dfvm_cv_depth = saved_cv
    mut g_dfvm_last = saved_last
    mut g_dfvm_last_off = saved_last_off
    mut g_dfvm_last_name = saved_last_name
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_match_depth = saved_match
    mut g_dfvm_in_coro = saved_coro
    mut g_dfvm_ens = saved_ens
    mut g_dfvm_rgn = saved_rgn
    mut g_dfvm_loop_rgn = saved_lrgn
    mut r = dfvm_ret(code_words(res_float))
    mut r = dfvm_func_end()
    mut g_da_depth = g_da_depth - 1
    mut g_da_file = saved_dfile
    mut g_da_line = saved_dline
    // The skip branch lands here (after closure body)
    mut r = dfvm_br_here(br_pos)
    // Restore variable table
    if vtbl_size > 0 {
        mut si = 0
        while si < vtbl_size {
            __mem_store(g_var_name + si * 8, __mem_load(vbuf_name + si * 8))
            __mem_store(g_var_off + si * 8, __mem_load(vbuf_off + si * 8))
            __mem_store(g_var_type + si * 8, __mem_load(vbuf_type + si * 8))
            __mem_store(g_var_cap + si * 8, __mem_load(vbuf_cap + si * 8))
            __mem_store(g_var_fret + si * 8, __mem_load(vbuf_fret + si * 8))
            mut si = si + 1
        }
    }
    mut g_var_count = saved_vc
    // The closure's value: its function (in bytecode: its code offset),
    // or a record with the function and the copies
    if ncap == 0 {
        mut r = dfvm_ins_fn(cname, body_off)
    } else {
        mut r = dfvm_closure_record(cname, body_off, ncap, cap_name, cap_off)
    }
    mut g_dfvm_clo_fret = res_float
    mut r = 0
}

// === Expressions in the output ===

// 1 when s[i] and s.f on the expression nd are those of a slice: nd is
// a slice, or a part s[a..b] (which reports when s is none).
fn dfvm_slice_base(nd: i64) (r: i64)
{
    mut r = code_is_slice(dfvm_type(nd))
    if ast_field(nd, g_ast_kind) == ND_SUBSLICE { mut r = 1 }
}

fn dfvm_expr(nd: i64) (r: i64)
{
    let st: i64 = 0
    mut r = 0
    mut st = 0
    if g_dfvm_kern == 1 {
        mut st = dfvm_vpre_begin(nd)
        mut r = dfvm_kexpr(nd)
    }
    if r == 0 {
        mut r = dfvm_expr_s(nd)
    }
    mut r = dfvm_vpre_end(st)
    mut r = 0
}

// The value a as one of type t.  A whole number is cut to the bits of a
// narrow type: its low bits, with the sign of the highest of them when t
// has a sign.
fn dfvm_change(a: i64, t: i64) (r: i64)
{
    if t == TY_U64 && dfvm_is_float(a) == 1 {
        mut r = dfvm_expr_to(a, 1)
        if g_dfvm_kern == 1 {
            mut r = error_at(ast_line(a), "a kernel fn does not convert a float to a u64 (i64(x) is a number that it can make)", 0)
        }
        mut r = dfvm_ins_builtin(BI_F2U, 1)
    } else {
        mut r = dfvm_expr_to(a, type_code(t))
    }
    if ty_bits(t) < 64 && ck_fits(a, t) == 0 { mut r = dfvm_cut(t) }
    mut r = 0
}

// The parameters of a function value come as the caller has them, which
// may not know their types: every narrow one is cut to its type, at the
// start of the function.
fn dfvm_params_cut(params: i64) (r: i64)
{
    let p: i64 = 0
    let t: i64 = 0
    let name: i64 = 0
    mut p = params
    while p > 0 {
        mut t = extract_type(p)
        mut name = extract_name(p)
        if name > 0 && ty_bits(t) < 64 {
            mut r = dfvm_push_name(name)
            mut r = dfvm_cut(t)
            mut r = dfvm_assign(name)
        }
        mut p = extract_next(p)
    }
    mut r = 0
}

// The value on the stack cut to the narrow type t of whole numbers.
fn dfvm_cut(t: i64) (r: i64)
{
    let n: i64 = 0
    mut n = 64 - ty_bits(t)
    if ty_unsigned(t) == 1 {
        mut r = dfvm_ins_i64((1 << (64 - n)) - 1)
        mut r = dfvm_ins(INS_I64_AND)
    } else {
        mut r = dfvm_ins_i64(n)
        mut r = dfvm_ins(INS_I64_SHL)
        mut r = dfvm_ins_i64(n)
        mut r = dfvm_ins(INS_I64_SHR)
    }
}

// dfvm_expr for an expression that is no vector.
fn dfvm_expr_s(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    mut a = ast_field(nd, g_ast_a)
    mut b = ast_field(nd, g_ast_b)
    // a slice or a struct where one word is wanted (dfvm_wide_push writes
    // all words where one is wanted)
    if ty_at(nd) >= 17 {
        if code_is_wide(dfvm_type(nd)) == 1 {
            mut r = dfvm_wide_error(nd, dfvm_type(nd))
            mut k = ND_INT
            mut v = 0
        }
    }
    if k == ND_SUBSLICE {
        mut r = error_at(ast_line(nd), "expected a slice", 0)
        mut k = ND_INT
        mut v = 0
    }
    if k == ND_INT {
        mut r = dfvm_ins_i64(v)
    } else if k == ND_STR {
        mut r = dfvm_ins_str(v)
    } else if k == ND_IDENT {
        let off: i64 = 0
        if enum_lookup(v) >= 0 {
            // a variant without a value: its number, where one
            // word is wanted
            mut r = dfvm_enum_push(v, 0, 1)
        } else {
            mut off = var_lookup(v)
            if off >= 0 {
                mut r = dfvm_ins_slot(INS_PUSH_LOCAL, off, v)
            } else {
                let goff: i64 = 0
                mut goff = glob_lookup(v)
                if goff >= 0 {
                    mut r = dfvm_ins_slot(INS_PUSH_GLOBAL, goff, v)
                } else {
                    if dfvm_fn_lookup(g_dfvm, v) < 0 {
                        if dfvm_outer_var(v) == 1 {
                            mut r = dfvm_outer_error(v)
                        } else {
                            mut r = compile_error("undefined variable or function", v)
                        }
                    }
                    mut r = dfvm_ins_fn_name(v)
                }
            }
        }
    } else if k == ND_BINOP {
        let sa: i64 = 0
        let sb: i64 = 0
        let sv: i64 = 0
        mut sa = a
        mut sb = b
        mut sv = v
        if g_dfvm_kern == 0 && (sv == OP_AND_AND || sv == OP_OR_OR) {
            mut r = dfvm_short_circuit(sv, sa, sb)
        } else if dfvm_float_binop(sv, sa, sb) == 0 {
            if sv == '/' || sv == '%' {
                mut r = dfvm_divide(nd, sa, sb)
            } else {
                mut r = dfvm_expr(sa)
                mut r = dfvm_expr(sb)
                if dfvm_string_eq(sv, sa, sb) == 0 {
                    if dfvm_unsigned_op(sv, nd, sa, sb) == 0 {
                        mut r = dfvm_binop(sv)
                    }
                }
            }
        }
    } else if k == ND_CALL {
        mut r = dfvm_call(v, a)
    } else if k == ND_UNOP {
        let fneg: i64 = 0
        mut fneg = 0
        if v == '-' {
            mut fneg = dfvm_is_float(a)
        }
        if fneg == 1 {
            mut r = dfvm_expr(a)
            mut r = dfvm_fneg()
        } else {
            mut r = dfvm_expr(a)
            mut r = dfvm_unop(v)
        }
    } else if k == ND_ASSIGN {
        mut r = dfvm_set(a, b)
    } else if k == ND_FLOAT {
        // the bits of the nearest f64, found
        // by the lexer (fl_bits)
        mut r = dfvm_ins_i64(v)
    } else if k == ND_CLOSURE {
        mut r = dfvm_closure(nd)
    } else if k == ND_INDEX {
        if dfvm_slice_base(a) == 1 {
            mut r = dfvm_slice_index(nd, 0, 0)
        } else {
            mut r = dfvm_load(nd)
        }
    } else if k == ND_FIELD || k == ND_DEREF {
        mut r = dfvm_load(nd)
    } else if k == ND_AWAIT {
        mut r = dfvm_await(a)
    } else if k == ND_CONV {
        mut r = dfvm_change(a, v)
    } else if k == ND_ADDR {
        mut r = dfvm_place_addr(a)
    } else if k == ND_MAKE {
        mut r = dfvm_make(v)
    } else if k == ND_HEAP_COPY {
        mut r = dfvm_wide_push(a, ty_at(a))
        mut r = dfvm_box(code_words(ty_at(a)))
    } else if k == ND_SEND_COPY {
        mut r = dfvm_send(a)
    } else if k == ND_TRY {
        mut r = dfvm_load(nd)
    } else if k == ND_AS {
        // a word as a value of another type: its bits as they are
        mut r = dfvm_expr(a)
    } else {
        mut r = dfvm_ins(INS_PUSH_NULL)
    }
    mut r = 0
}

// await E.  Outside
// of a coroutine it resumes the coroutine E once and is the value that
// one yields.  In a coroutine it resumes E again and again, and yields
// every value E yields to its own resumer, until E has finished; its
// value is then the result of E.  Two hidden locals keep the coroutine
// and the last value.
fn dfvm_await(e: i64) (r: i64)
{
    let w: i64 = 0
    let v: i64 = 0
    let top: i64 = 0
    let out: i64 = 0
    let in_coro: i64 = 0
    mut in_coro = g_dfvm_in_coro
    mut r = dfvm_expr(e)
    if in_coro == 0 {
        mut r = dfvm_ins_builtin(BI_CORO_RESUME, 1)
    } else {
        mut w = dfvm_temp("__dfvm_w")
        mut v = dfvm_temp("__dfvm_v")
        mut r = dfvm_ins_slot(INS_POP_LOCAL, w, "__dfvm_w")
        mut top = dfvm_loop_head()
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, w, "__dfvm_w")
        mut r = dfvm_ins_builtin(BI_CORO_RESUME, 1)
        mut r = dfvm_ins_slot(INS_POP_LOCAL, v, "__dfvm_v")
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, w, "__dfvm_w")
        mut r = dfvm_ins_builtin(BI_CORO_DONE, 1)
        mut out = dfvm_br_fwd(INS_BR_IF)
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, v, "__dfvm_v")
        mut r = dfvm_ins(INS_YIELD)
        mut r = dfvm_br_back(INS_BR, top)
        mut r = dfvm_br_here(out)
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, v, "__dfvm_v")
    }
    mut r = 0
}

// a && b and a || b outside a kernel: b is evaluated only when a does not
// decide the value.  The value waits in a hidden local.
fn dfvm_short_circuit(op: i64, a: i64, b: i64) (r: i64)
{
    let t: i64 = 0
    let out: i64 = 0
    mut r = dfvm_expr(a)
    mut t = dfvm_temp("__dfvm_sc")
    mut r = dfvm_ins_slot(INS_POP_LOCAL, t, "__dfvm_sc")
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__dfvm_sc")
    if op == OP_AND_AND {
        mut out = dfvm_br_fwd(INS_BR_IFZ)
    } else {
        mut out = dfvm_br_fwd(INS_BR_IF)
    }
    mut r = dfvm_expr(b)
    mut r = dfvm_ins_slot(INS_POP_LOCAL, t, "__dfvm_sc")
    mut r = dfvm_br_here(out)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__dfvm_sc")
    mut r = 0
}

// a / b and a % b of whole numbers.  A divisor that may be 0 is checked:
// the program ends with a message that has the file and the line, as it
// does when the index of a slice is wrong, and on every processor alike.
// The runtime (dfvm_rt.al) is compiled without the check, as it cannot
// have the name of a file: its divisors are never 0.
fn dfvm_divide(nd: i64, a: i64, b: i64) (r: i64)
{
    let op: i64 = 0
    let name: string = 0
    let br: i64 = 0
    let line: i64 = 0
    mut op = INS_I64_DIV
    if ast_field(nd, g_ast_val) == '%' { mut op = INS_I64_REM }
    if ty_at(nd) == TY_U64 { mut op = op + 7 }
    mut line = ast_line(nd) + (3 << 40)
    mut r = dfvm_expr(a)
    if g_no_div == 1 || (ck_const(b) == 1 && g_ck_cv != 0) || vc_drop(nd) == 1 {
        mut r = dfvm_expr(b)
    } else {
        // a local is loaded twice, any other divisor waits in a hidden one
        if ast_field(b, g_ast_kind) == ND_IDENT {
            if var_lookup(ast_field(b, g_ast_val)) >= 0 && var_cap_lookup(ast_field(b, g_ast_val)) == 0 {
                mut name = ast_field(b, g_ast_val)
            }
        }
        if name == 0 {
            mut r = dfvm_expr(b)
            mut name = "__dfvm_dv"
            mut r = dfvm_temp(name)
            mut r = dfvm_ins_slot(INS_POP_LOCAL, r, name)
        }
        mut r = dfvm_push_name(name)
        if g_dfvm_kern == 1 {
            mut br = dfvm_br_fwd(INS_BR_IFZ)
            mut r = dfvm_kfail_add(br, line, name, name, 0)
        } else {
            mut br = dfvm_br_fwd(INS_BR_IF)
            mut r = dfvm_bounds_fail(line, name, name)
            mut r = dfvm_br_here(br)
        }
        mut r = dfvm_push_name(name)
    }
    mut r = dfvm_ins(op)
}

// a == b and a != b of two strings compare their bytes.  Both lie on the
// stack.  Returns 0 without writing anything for everything else.
fn dfvm_string_eq(op: i64, a: i64, b: i64) (r: i64)
{
    let done: i64 = 0
    if ty_at(a) == TY_STR && ty_at(b) == TY_STR {
        if op == OP_EQ || op == OP_NE {
            mut r = dfvm_ins_builtin(BI_STR_EQ, 2)
            if op == OP_NE { mut r = dfvm_ins(INS_I64_EQZ) }
            mut done = 1
        }
    }
    mut r = done
}

// >> and the comparisons of u64 values, which lie on the stack.  Returns
// 0 without writing anything for everything else.
fn dfvm_unsigned_op(op: i64, nd: i64, a: i64, b: i64) (r: i64)
{
    let done: i64 = 0
    if op == OP_SHR && ty_at(a) == TY_U64 {
        mut r = dfvm_ins(INS_I64_SHR_U)
        mut done = 1
    }
    if ty_at(a) == TY_U64 || ty_at(b) == TY_U64 {
        if op == '<' || op == OP_LE || op == '>' || op == OP_GE {
            mut done = 1
            // a < b, a <= b; a > b is the opposite of a <= b
            if op == '<' || op == OP_GE { mut r = dfvm_ins(INS_I64_LT_U) } else { mut r = dfvm_ins(INS_I64_LE_U) }
            if op == '>' || op == OP_GE { mut r = dfvm_ins(INS_I64_EQZ) }
        }
    }
    mut r = done
}

fn dfvm_binop(op: i64) (r: i64)
{
    if op == '+' { mut r = dfvm_ins(INS_I64_ADD) } else {
    if op == '-' { mut r = dfvm_ins(INS_I64_SUB) } else {
    if op == '*' { mut r = dfvm_ins(INS_I64_MUL) } else {
    if op == '/' { mut r = dfvm_ins(INS_I64_DIV) } else {
    if op == '%' { mut r = dfvm_ins(INS_I64_REM) } else {
    if op == OP_EQ { mut r = dfvm_ins(INS_I64_EQ) } else {
    if op == OP_NE { mut r = dfvm_ins(INS_I64_NE) } else {
    if op == '<' { mut r = dfvm_ins(INS_I64_LT) } else {
    if op == '>' { mut r = dfvm_ins(INS_I64_GT) } else {
    if op == OP_LE { mut r = dfvm_ins(INS_I64_LE) } else {
    if op == OP_GE { mut r = dfvm_ins(INS_I64_GE) } else {
    if op == '&' { mut r = dfvm_ins(INS_I64_AND) } else {
    if op == '|' { mut r = dfvm_ins(INS_I64_OR) } else {
    if op == '^' { mut r = dfvm_ins(INS_I64_XOR) } else {
    if op == OP_SHR { mut r = dfvm_ins(INS_I64_SHR) } else {
    if op == OP_SHL { mut r = dfvm_ins(INS_I64_SHL) } else {
    // && and || of a kernel fn work on the bits and evaluate both sides
    // (dfvm_short_circuit elsewhere)
    if op == OP_AND_AND { mut r = dfvm_ins(INS_I64_AND) } else {
    if op == OP_OR_OR { mut r = dfvm_ins(INS_I64_OR) }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    mut r = 0
}

fn dfvm_unop(op: i64) (r: i64)
{
    if op == '-' { mut r = dfvm_ins(INS_I64_NEG) } else {
    if op == '!' { mut r = dfvm_ins(INS_I64_EQZ) }
    }
    // The bitwise not, ! of an integer: there is no opcode for it, so x ^ -1
    if op == '~' {
        mut r = dfvm_ins_i64(0 - 1)
        mut r = dfvm_ins(INS_I64_XOR)
    }
    mut r = 0
}

fn dfvm_eval_args(first_arg: i64) (r: i64)
{
    let count: i64 = 0
    let cur: i64 = 0
    let farg: i64 = 0
    let afn: i64 = 0
    let pt: i64 = 0
    let pi: i64 = 0
    // The place of the argument that must be a float, 0 when there is
    // none (dfvm_call_other sets it for the call it is about to write).
    // The arguments may hold calls of their own, so it is taken here and
    // cleared.
    mut farg = g_dfvm_float_place
    mut g_dfvm_float_place = 0
    mut afn = g_dfvm_arg_fn
    mut g_dfvm_arg_fn = 0
    // 1 for the arguments of a call of a function value: a slice or a
    // struct is passed as its words
    let avalue: i64 = 0
    mut avalue = g_dfvm_args_value
    mut g_dfvm_args_value = 0
    mut count = 0
    mut pi = 0
    mut cur = first_arg
    while cur > 0 {
        let k: i64 = 0
        let actual: i64 = 0
        let nxt: i64 = 0
        mut k = __mem_load(g_ast_kind + cur * 8)
        mut actual = cur
        mut nxt = 0
        if k == ND_LIST {
            mut actual = __mem_load(g_ast_a + cur * 8)
            mut nxt = __mem_load(g_ast_b + cur * 8)
        }
        // An argument for a float parameter of a function of the program
        // is converted to its type; others are passed as they are.  A
        // slice or a struct takes an argument for each of its words.
        mut pt = 0 - 1
        if afn > 0 {
            mut pt = dfvm_param_type(afn, pi)
            if code_is_float(pt) + code_is_wide(pt) == 0 { mut pt = 0 - 1 }
        }
        if avalue == 1 {
            if code_is_wide(dfvm_type(actual)) == 1 { mut pt = dfvm_type(actual) }
        }
        mut r = dfvm_value(actual, pt)
        mut count = count + code_words(pt)
        mut pi = pi + 1
        if count == farg {
            mut r = dfvm_conv(1, actual)
        }
        mut cur = nxt
    }
    mut r = count
}

// === Calls ===

// The type code of parameter number index (from 0) of the function node
// fnd, 0 when it has fewer.
fn dfvm_param_type(fnd: i64, index: i64) (r: i64)
{
    let p: i64 = 0
    let i: i64 = 0
    mut r = 0
    mut i = 0
    mut p = __mem_load(g_ast_a + fnd * 8)
    while p > 0 {
        if extract_name(p) > 0 {
            if i == index {
                mut r = type_code(extract_type(p))
            }
            mut i = i + 1
        }
        mut p = extract_next(p)
    }
}

// The expression of argument number index (from 0) in the argument list
// that starts at first_arg, 0 when the list is shorter.
fn dfvm_arg_node(first_arg: i64, index: i64) (r: i64)
{
    let cur: i64 = 0
    let actual: i64 = 0
    let nxt: i64 = 0
    let i: i64 = 0
    let found: i64 = 0
    mut cur = first_arg
    mut i = index
    mut found = 0
    while cur > 0 {
        mut actual = cur
        mut nxt = 0
        if __mem_load(g_ast_kind + cur * 8) == ND_LIST {
            mut actual = __mem_load(g_ast_a + cur * 8)
            mut nxt = __mem_load(g_ast_b + cur * 8)
        }
        if i == 0 {
            mut found = actual
            mut nxt = 0
        }
        mut i = i - 1
        mut cur = nxt
    }
    mut r = found
}

fn dfvm_fn_offset(sg: i64, idx: i64) (r: i64)
{
    let fns: i64 = 0
    mut fns = __mem_load(sg + 72)
    mut r = __mem_load(fns + idx * 16 + 8)
}

// The call of the builtin that the alang name sname calls, whose nargs
// arguments lie on the stack.
fn dfvm_emit_builtin(sname: i64, nargs: i64) (r: i64)
{
    let bid: i64 = 0
    let want: i64 = 0
    mut bid = dfvm_builtin_bid(sname)
    mut want = __mem_load(g_bi_args + bid * 8)
    if want >= 0 {
        if nargs != want {
            mut r = compile_error("wrong number of arguments", sname)
        }
    }
    if bid != BI_F64_BITS && bid != BI_F64_FROM_BITS { mut r = dfvm_ins_builtin(bid, nargs) }
    // a new string in a region is the region's
    if g_dfvm_rgn > 0 {
        if bid == BI_STR_FMT_INT || bid == BI_STR_CAT || bid == BI_STR_FMT_U64 || bid == BI_STR_FMT_F64 || bid == BI_STR_FMT_F32 {
            mut r = dfvm_push_name(dfvm_rgn_name(g_dfvm_rgn))
            mut r = dfvm_ins_builtin(BI_ARENA_STR, 2)
        }
    }
    mut r = 0
}

// The n-th argument of a call, counted from 0 (0 when there is none).
fn dfvm_arg(first_arg: i64, n: i64) (r: i64)
{
    let cur: i64 = 0
    let i: i64 = 0
    let actual: i64 = 0
    mut r = 0
    mut cur = first_arg
    mut i = 0
    while cur > 0 {
        mut actual = cur
        if __mem_load(g_ast_kind + cur * 8) == ND_LIST {
            mut actual = __mem_load(g_ast_a + cur * 8)
            mut cur = __mem_load(g_ast_b + cur * 8)
        } else {
            mut cur = 0
        }
        if i == n {
            mut r = actual
            mut cur = 0
        }
        mut i = i + 1
    }
}

// The number of arguments of a call.
fn dfvm_arg_count(first_arg: i64) (r: i64)
{
    let cur: i64 = 0
    let n: i64 = 0
    mut cur = first_arg
    mut n = 0
    while cur > 0 {
        if __mem_load(g_ast_kind + cur * 8) == ND_LIST {
            mut cur = __mem_load(g_ast_b + cur * 8)
        } else {
            mut cur = 0
        }
        mut n = n + 1
    }
    mut r = n
}

// The slot of the hidden local that keeps the value of a store.
fn dfvm_store_temp() (r: i64)
{
    let off: i64 = 0
    mut off = var_lookup("__dfvm_t")
    if off < 0 {
        mut off = g_var_count
        mut r = dfvm_var_add("__dfvm_t", off)
        mut r = dfvm_slot_decl("local", "__dfvm_t")
    }
    mut r = off
}

// The end of __mem_store and __byte_store: the address and the value are
// on the stack.  When the value of the call is used (want == 1) it is the
// value stored; a hidden local keeps it.
fn dfvm_store_tail(ty: i64, want: i64) (r: i64)
{
    let t: i64 = 0
    if want == 0 {
        mut r = dfvm_ins_mem(1, ty)
        mut g_dfvm_left = 0
    } else {
        mut t = dfvm_store_temp()
        mut r = dfvm_ins_slot(INS_POP_LOCAL, t, "__dfvm_t")
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__dfvm_t")
        mut r = dfvm_ins_mem(1, ty)
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__dfvm_t")
        mut g_dfvm_left = 1
    }
    mut r = 0
}

// __mem_load, __mem_store, __byte_load, __byte_store and __syscall are
// DFVM instructions, not builtin calls.  Returns 1 when name is one of
// them, after writing the instructions.
// make([T], n) (node nd of the slice type t): n * size bytes from alloc
// (in a region from its arena), all 0, and 1 byte for n = 0 (alloc gives
// no memory for 0 bytes); the two words of the slice on the stack.  A
// slice whose length is more than its memory would let s[i] write
// anywhere: so n must be 0 or more and n * size at most 2^48 bytes (n *
// size does not wrap around then), and alloc must give the memory, else
// the program ends with the message of bounds_fail (kind 4).  As the
// checks of indexes, --no-bounds-check leaves them out.
fn dfvm_make_slice(nd: i64, t: i64) (r: i64)
{
    let d: i64 = 0
    let tn: string = 0
    let tp: string = 0
    let sz: i64 = 0
    let br: i64 = 0
    let line: i64 = 0
    mut line = ast_line(nd)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    mut tn = dfvm_sl_temp("__sl_m", d)
    mut tp = dfvm_sl_temp("__sl_mp", d)
    mut r = dfvm_expr_to(ast_field(nd, g_ast_a), 0)
    mut r = dfvm_assign(tn)
    mut g_dfvm_sl_depth = d
    mut sz = slice_elem_size(t)
    // 0 <= n <= 2^48 / size: one comparison without the sign
    if g_no_bounds == 0 {
        mut r = dfvm_push_name(tn)
        mut r = dfvm_ins_i64(281474976710656 / sz)
        mut r = dfvm_ins(INS_I64_LE_U)
        mut br = dfvm_br_fwd(INS_BR_IF)
        mut r = dfvm_make_fail(line, tn, sz)
        mut r = dfvm_br_here(br)
    }
    if g_dfvm_rgn > 0 { mut r = dfvm_push_name(dfvm_rgn_name(g_dfvm_rgn)) }
    mut r = dfvm_push_name(tn)
    if sz > 1 {
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(INS_I64_MUL)
    }
    mut r = dfvm_push_name(tn)
    mut r = dfvm_ins(INS_I64_EQZ)
    mut r = dfvm_ins(INS_I64_ADD)
    if g_dfvm_rgn > 0 {
        mut r = dfvm_ins_builtin(BI_ARENA_TAKE, 2)
    } else {
        mut r = dfvm_ins_builtin(BI_ALLOC, 1)
    }
    // alloc gives 0 or a negative number when there is no memory
    if g_no_bounds == 0 {
        mut r = dfvm_assign(tp)
        mut r = dfvm_push_name(tp)
        mut r = dfvm_ins_i64(4096)
        mut r = dfvm_ins(INS_I64_GE)
        mut br = dfvm_br_fwd(INS_BR_IF)
        mut r = dfvm_make_fail(line, tn, sz)
        mut r = dfvm_br_here(br)
        mut r = dfvm_push_name(tp)
    }
    mut r = dfvm_push_name(tn)
}

// [a, b, c] (node nd of the slice type t): memory for the elements as
// make([T], n) takes it, the elements stored one after the other, and the
// two words of the slice on the stack.
fn dfvm_slice_lit(nd: i64, t: i64) (r: i64)
{
    let d: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let sz: i64 = 0
    let words: i64 = 0
    let br: i64 = 0
    let line: i64 = 0
    let tp: string = 0
    let tn: string = 0
    mut line = ast_line(nd)
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut n = n + 1
        mut w = ast_field(w, g_ast_b)
    }
    mut c = slice_elem_code(t)
    mut words = code_words(c)
    mut sz = slice_elem_size(t)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    mut tp = dfvm_sl_temp("__sl_lp", d)
    mut tn = dfvm_sl_temp("__sl_ln", d)
    mut r = dfvm_ins_i64(n)
    mut r = dfvm_assign(tn)
    if g_dfvm_rgn > 0 { mut r = dfvm_push_name(dfvm_rgn_name(g_dfvm_rgn)) }
    // n * size bytes, as free(xs) gives them back
    mut r = dfvm_ins_i64(n * sz)
    if g_dfvm_rgn > 0 {
        mut r = dfvm_ins_builtin(BI_ARENA_TAKE, 2)
    } else {
        mut r = dfvm_ins_builtin(BI_ALLOC, 1)
    }
    mut r = dfvm_assign(tp)
    if g_no_bounds == 0 {
        mut r = dfvm_push_name(tp)
        mut r = dfvm_ins_i64(4096)
        mut r = dfvm_ins(INS_I64_GE)
        mut br = dfvm_br_fwd(INS_BR_IF)
        mut r = dfvm_make_fail(line, tn, sz)
        mut r = dfvm_br_here(br)
    }
    mut w = ast_field(nd, g_ast_a)
    mut i = 0
    while w > 0 {
        if words == 1 {
            mut r = dfvm_push_name(tp)
            mut r = dfvm_add_off(i * sz)
            mut r = dfvm_expr_to(ast_field(w, g_ast_a), c)
            mut r = dfvm_ins_mem(1, slice_elem_mem(t, 1))
        } else {
            mut r = dfvm_value(ast_field(w, g_ast_a), c)
            mut r = dfvm_mem_pop(tp, i * sz, words)
        }
        mut i = i + 1
        mut w = ast_field(w, g_ast_b)
    }
    mut r = dfvm_push_name(tp)
    mut r = dfvm_push_name(tn)
    mut g_dfvm_sl_depth = d
}

// The failed make([T], n) of the line (a place), with n in the local or
// global nname and elements of sz bytes: bounds_fail(FILE, LINE + 4 *
// 2^32, n, sz), which ends the program ("no memory for N elements of SZ
// bytes").
fn dfvm_make_fail(line: i64, nname: string, sz: i64) (r: i64)
{
    let f: string = 0
    mut f = file_of(line)
    if f == 0 { mut f = "?" }
    mut r = dfvm_ins_str(f)
    mut r = dfvm_ins_i64(line_of(line) + (4 << 32))
    mut r = dfvm_push_name(nname)
    mut r = dfvm_ins_i64(sz)
    mut r = dfvm_ins_builtin(BI_BOUNDS_FAIL, 4)
    mut r = dfvm_ins(INS_POP)
    mut r = 0
}

// free(s) of a slice (ck_free): release(s.ptr, BYTES) with the bytes that
// make([T], n) took, n * size, or 1 for n = 0.
fn dfvm_free_slice(nd: i64) (r: i64)
{
    let d: i64 = 0
    let tn: string = 0
    let sz: i64 = 0
    let t: i64 = 0
    mut t = dfvm_type(nd)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    mut tn = dfvm_sl_temp("__sl_m", d)
    mut r = dfvm_value(nd, t)
    mut g_dfvm_sl_depth = d
    mut sz = slice_elem_size(t)
    if sz > 1 {
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(INS_I64_MUL)
    }
    mut r = dfvm_assign(tn)
    mut r = dfvm_push_name(tn)
    mut r = dfvm_push_name(tn)
    mut r = dfvm_ins(INS_I64_EQZ)
    mut r = dfvm_ins(INS_I64_ADD)
    mut r = dfvm_ins_builtin(BI_RELEASE, 2)
}

fn dfvm_mem_call(name: i64, first_arg: i64, want: i64) (r: i64)
{
    let kind: i64 = 0
    let n: i64 = 0
    let need: i64 = 0
    mut kind = 0
    if __byte_load(name, 0) == '_' {
        if __byte_load(name, 1) == '_' {
            if my_str_eq(name, "__mem_load") == 1 { mut kind = 1 }
            if my_str_eq(name, "__mem_store") == 1 { mut kind = 2 }
            if my_str_eq(name, "__byte_load") == 1 { mut kind = 3 }
            if my_str_eq(name, "__byte_store") == 1 { mut kind = 4 }
            if my_str_eq(name, "__syscall") == 1 { mut kind = 5 }
            if my_str_eq(name, "__free_slice") == 1 { mut kind = 6 }
            if my_str_eq(name, "__os_args") == 1 { mut kind = 7 }
            if my_str_eq(name, "__hash") == 1 { mut kind = 8 }
            if my_str_eq(name, "__region_arena") == 1 { mut kind = 9 }
        }
    }
    if kind > 0 {
        mut n = dfvm_arg_count(first_arg)
        mut need = n
        if kind == 1 { mut need = 1 }
        if kind == 2 { mut need = 2 }
        if kind == 3 { mut need = 2 }
        if kind == 4 { mut need = 3 }
        if kind == 6 { mut need = 1 }
        if kind == 7 { mut need = 0 }
        if kind == 8 { mut need = 1 }
        if kind == 9 { mut need = 0 }
        if kind == 5 {
            if n < 1 { mut need = 1 }
            if n > 7 { mut need = 7 }
        }
        if n != need {
            mut r = compile_error("wrong number of arguments", name)
            mut r = dfvm_ins(INS_PUSH_NULL)
            mut g_dfvm_left = 1
        } else {
            if kind == 1 {
                mut r = dfvm_expr(dfvm_arg(first_arg, 0))
                mut r = dfvm_ins_mem(0, 0)
                mut g_dfvm_left = 1
            }
            if kind == 2 {
                mut r = dfvm_expr(dfvm_arg(first_arg, 0))
                mut r = dfvm_expr(dfvm_arg(first_arg, 1))
                mut r = dfvm_store_tail(0, want)
            }
            if kind == 3 {
                mut r = dfvm_expr(dfvm_arg(first_arg, 0))
                mut r = dfvm_expr(dfvm_arg(first_arg, 1))
                mut r = dfvm_ins(INS_I64_ADD)
                mut r = dfvm_ins_mem(0, 10)
                mut g_dfvm_left = 1
            }
            if kind == 4 {
                mut r = dfvm_expr(dfvm_arg(first_arg, 0))
                mut r = dfvm_expr(dfvm_arg(first_arg, 1))
                mut r = dfvm_ins(INS_I64_ADD)
                mut r = dfvm_expr(dfvm_arg(first_arg, 2))
                mut r = dfvm_store_tail(10, want)
            }
            if kind == 5 {
                mut n = dfvm_eval_args(first_arg)
                mut r = dfvm_ins_syscall(n - 1)
                mut g_dfvm_left = 1
            }
            if kind == 6 {
                mut r = dfvm_free_slice(dfvm_arg(first_arg, 0))
                mut g_dfvm_left = 1
            }
            if kind == 7 {
                // os_args() as a call whose value is dropped: its first
                // word, as a call leaves it (dfvm_wide_push takes both)
                mut r = dfvm_push_name("os.argv")
                mut g_dfvm_left = 1
            }
            if kind == 8 {
                mut r = dfvm_hash(dfvm_arg(first_arg, 0))
                mut g_dfvm_left = 1
            }
            if kind == 9 {
                // region_arena(): the arena of the innermost region block
                mut r = dfvm_push_name(dfvm_rgn_name(g_dfvm_rgn))
                mut g_dfvm_left = 1
            }
        }
        mut r = 1
    } else {
        mut r = 0
    }
}

// __hash(x) of a whole number or a bool x (that of a string is the builtin
// hash_str, ck_hash): x times 2^64 / the golden ratio, whose high half is
// then folded into its low half, as rt_hash_str ends.  The product goes
// through the hidden local __hash.x, since the stack has no dup.
fn dfvm_hash(a: i64) (r: i64)
{
    mut r = dfvm_expr(a)
    mut r = dfvm_ins_i64(0x9e3779b97f4a7c15)
    mut r = dfvm_ins(INS_I64_MUL)
    mut r = dfvm_temp("__hash.x")
    mut r = dfvm_assign("__hash.x")
    mut r = dfvm_push_name("__hash.x")
    mut r = dfvm_push_name("__hash.x")
    mut r = dfvm_ins_i64(32)
    mut r = dfvm_ins(INS_I64_SHR_U)
    mut r = dfvm_ins(INS_I64_XOR)
}

// The name "__dfvm_fN" of the hidden local that keeps the function value
// of a call at nesting level n.
fn dfvm_cv_name(n: i64) (r: i64)
{
    let buf: i64 = 0
    let len: i64 = 0
    let div: i64 = 0
    let m: i64 = 0
    mut buf = malloc(32)
    __byte_store(buf, 0, '_')
    __byte_store(buf, 1, '_')
    __byte_store(buf, 2, 'd')
    __byte_store(buf, 3, 'f')
    __byte_store(buf, 4, 'v')
    __byte_store(buf, 5, 'm')
    __byte_store(buf, 6, '_')
    __byte_store(buf, 7, 'f')
    mut len = 8
    mut div = 1
    while n / div >= 10 {
        mut div = div * 10
    }
    mut m = n
    while div > 0 {
        __byte_store(buf, len, 48 + m / div)
        mut len = len + 1
        mut m = m - (m / div) * div
        mut div = div / 10
    }
    __byte_store(buf, len, 0)
    mut r = buf
}

// A call of a function value: `__call_fn(f, a, b)`, or `v(a, b)` where v
// is not a function of the file but a variable (a local first, then a
// global).  Returns 0 without writing anything when the call is neither.
//
// The value is a plain function value (the code of a function or of a
// closure that took nothing over) or, with a minus sign, the address of a
// closure's record (dfvm_closure_record).  It is kept in a hidden local:
//     negative:  code = the first word of the record; the arguments; the
//                record as one more argument; call_ptr
//     otherwise: code = the value; the arguments; call_ptr
fn dfvm_value_call(name: i64, first_arg: i64) (r: i64)
{
    let kind: i64 = 0
    let off: i64 = 0
    let goff: i64 = 0
    let args: i64 = 0
    let n: i64 = 0
    let depth: i64 = 0
    let t: i64 = 0
    let tname: i64 = 0
    let b1: i64 = 0
    let b2: i64 = 0
    let words: i64 = 0
    // a result of several words: push_ret2 or push_retn right after each
    // call_ptr
    mut words = g_dfvm_value_words
    mut g_dfvm_value_words = 1
    mut kind = 0
    mut args = first_arg
    if my_str_eq(name, "__call_fn") == 1 {
        if first_arg > 0 { mut kind = 1 }
    } else if dfvm_fn_lookup(g_dfvm, name) < 0 {
        mut off = var_lookup(name)
        if off >= 0 {
            mut kind = 2
            if g_dfvm_let_new != 0 {
                if my_str_eq(g_dfvm_let_new, name) == 1 { mut kind = 0 }
            }
        } else {
            mut goff = glob_lookup(name)
            if goff >= 0 { mut kind = 3 }
        }
        if kind == 0 {
            if dfvm_outer_var(name) == 1 {
                mut r = dfvm_outer_error(name)
            }
        }
    }
    if kind > 0 {
        if kind == 1 {
            if __mem_load(g_ast_kind + first_arg * 8) == ND_LIST {
                mut r = dfvm_expr(__mem_load(g_ast_a + first_arg * 8))
                mut args = __mem_load(g_ast_b + first_arg * 8)
            } else {
                mut r = dfvm_expr(first_arg)
                mut args = 0
            }
        }
        if kind == 2 { mut r = dfvm_ins_slot(INS_PUSH_LOCAL, off, name) }
        if kind == 3 { mut r = dfvm_ins_slot(INS_PUSH_GLOBAL, goff, name) }
        mut depth = g_dfvm_cv_depth
        mut tname = dfvm_cv_name(depth)
        mut t = dfvm_temp(tname)
        mut r = dfvm_ins_slot(INS_POP_LOCAL, t, tname)
        // the code
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, tname)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins(INS_I64_LT)
        mut b1 = dfvm_br_fwd(INS_BR_IFZ)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, tname)
        mut r = dfvm_ins(INS_I64_SUB)
        mut r = dfvm_ins_mem(0, 0)
        mut b2 = dfvm_br_fwd(INS_BR)
        mut r = dfvm_br_here(b1)
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, tname)
        mut r = dfvm_br_here(b2)
        // the arguments (every word of a slice or a struct is one)
        mut g_dfvm_cv_depth = depth + 1
        mut g_dfvm_args_value = 1
        mut n = dfvm_eval_args(args)
        mut g_dfvm_cv_depth = depth
        // the call, with the record behind the arguments when there is one
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, tname)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins(INS_I64_LT)
        mut b1 = dfvm_br_fwd(INS_BR_IFZ)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, tname)
        mut r = dfvm_ins(INS_I64_SUB)
        mut r = dfvm_ins_callptr(n + 2)
        mut r = dfvm_results(words)
        mut b2 = dfvm_br_fwd(INS_BR)
        mut r = dfvm_br_here(b1)
        mut r = dfvm_ins_callptr(n + 1)
        mut r = dfvm_results(words)
        mut r = dfvm_br_here(b2)
        mut kind = 1
    }
    mut r = kind
}

// A call.  The value of the call is left on the stack, except for a store
// in a call statement (see g_dfvm_discard and g_dfvm_left).
fn dfvm_call(name: i64, first_arg: i64) (r: i64)
{
    let want: i64 = 0
    let sname: i64 = 0
    mut sname = name
    let multi: i64 = 0
    mut want = 1
    if g_dfvm_discard == 1 {
        mut want = 0
    }
    mut g_dfvm_discard = 0
    // let (a, b) = f(...) takes every result of this call (not of the
    // calls in its arguments)
    mut multi = g_dfvm_multi_call
    mut g_dfvm_multi_call = 0
    if g_dfvm_kern == 1 {
        if dfvm_kcall(sname, first_arg, want) == 1 {
            mut sname = 0
        }
    }
    if sname == 0 {
        mut r = 0
    } else if g_dfvm_ynode > 0 && my_str_eq(sname, "__yield_to") == 1 {
        // yield PORT <- VALUE of a coroutine that may run as a node
        mut r = dfvm_node_yield(dfvm_arg(first_arg, 0), dfvm_arg(first_arg, 1), 1)
        mut g_dfvm_left = 1
    } else if enum_lookup(sname) >= 0 {
        mut r = dfvm_enum_push(sname, first_arg, 1)
        mut g_dfvm_left = 1
    } else if dfvm_value_call(sname, first_arg) == 1 {
        mut g_dfvm_left = 1
    } else if dfvm_mem_call(sname, first_arg, want) == 0 {
        if want == 1 && multi == 0 {
            mut r = dfvm_multi_value_check(sname)
        }
        mut r = dfvm_call_other(sname, first_arg)
        mut g_dfvm_left = 1
    }
    mut r = 0
}

// The syntax node of the extern fn called name (the first one of that
// name), 0 when the program declares none.
fn dfvm_ext_node(name: i64) (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    mut r = 0
    mut list = g_ext_list
    while list > 0 {
        mut nd = __mem_load(g_ast_a + list * 8)
        if my_str_eq(__mem_load(g_ast_val + nd * 8), name) == 1 {
            mut r = nd
        }
        mut list = __mem_load(g_ast_b + list * 8)
    }
}

// The syntax node of the function called name, 0 when the program has no
// function of that name at its top level or has two.  For the name of an
// extern fn that the program does not define itself it is the node of the
// declaration.
fn dfvm_fn_node(name: i64) (r: i64)
{
    let h: i64 = 0
    let k: i64 = 0
    let known: i64 = 0
    mut r = 0
    mut known = 0
    if g_fnt_size > 0 {
        mut h = str_hash_raw(name) & (g_fnt_size - 1)
        mut k = __mem_load(g_fnt_key + h * 8)
        while k != 0 {
            if my_str_eq(k, name) == 1 {
                mut r = __mem_load(g_fnt_node + h * 8)
                mut k = 0
                mut known = 1
            } else {
                mut h = (h + 1) & (g_fnt_size - 1)
                mut k = __mem_load(g_fnt_key + h * 8)
            }
        }
    }
    if known == 0 {
        if g_ext_list > 0 {
            mut r = dfvm_ext_node(name)
        }
    }
}

// The number of parameters of the function called name, or -1 when the
// program has no function of that name at its top level or has two.
fn dfvm_fn_param_count(name: i64) (r: i64)
{
    let nd: i64 = 0
    let p: i64 = 0
    let n: i64 = 0
    mut n = 0 - 1
    mut nd = dfvm_fn_node(name)
    if nd > 0 {
        mut n = 0
        mut p = __mem_load(g_ast_a + nd * 8)
        while p > 0 {
            if extract_name(p) > 0 {
                mut n = n + type_words(extract_type(p))
            }
            mut p = extract_next(p)
        }
    }
    mut r = n
}

// The builtins without underscores: 1 for print and for puts, which is
// the same, 2 for println, 0 for any other name.
fn dfvm_is_print_name(name: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "print") == 1 { mut r = 1 }
    if my_str_eq(name, "puts") == 1 { mut r = 1 }
    if my_str_eq(name, "println") == 1 { mut r = 2 }
}

// A call of a function, a function value or a builtin.  A name that is
// neither is an error: the assembler would only say that it cannot
// translate the builtin "unknown".
fn dfvm_call_other(name: i64, first_arg: i64) (r: i64)
{
    let nargs: i64 = 0
    let fnidx: i64 = 0
    // A vector kernel that takes one float among its arguments: a whole
    // number given there becomes a float (see dfvm_eval_args).  A
    // function of the program with the name of a builtin comes first, as
    // below.
    if __byte_load(name, 0) == '_' {
        if dfvm_fn_lookup(g_dfvm, name) < 0 {
            mut g_dfvm_float_place = bi_float_place(name)
        }
    }
    mut g_dfvm_arg_fn = dfvm_fn_node(name)
    // a route has no node of its own: its argument is passed as it is
    if g_dfvm_arg_fn == 0 && dfvm_fn_lookup(g_dfvm, name) >= 0 { mut g_dfvm_args_value = 1 }
    // so are the arguments of these two, for the function they are given
    if my_str_eq(name, "__coro_create") + my_str_eq(name, "__call_fn") > 0 { mut g_dfvm_args_value = 1 }
    mut nargs = dfvm_eval_args(first_arg)
    // __mem_store_f32(p, v) stores a float: a whole number as v becomes
    // one first, as in the bootstrap compiler.  v is the last argument,
    // so it lies on top of the stack here.
    if nargs == 2 {
        if my_str_eq(name, "__mem_store_f32") == 1 {
            mut r = dfvm_conv(1, dfvm_arg_node(first_arg, 1))
        }
    }
    // __call_fn(f, ...) calls the function value f; it comes before the
    // functions of the program
    if my_str_eq(name, "__call_fn") == 1 {
        mut r = dfvm_ins_callptr(nargs)
    } else {
        mut fnidx = dfvm_fn_lookup(g_dfvm, name)
        if fnidx >= 0 {
            let np: i64 = 0
            mut np = dfvm_fn_param_count(name)
            if np >= 0 {
                if np != nargs {
                    mut r = compile_error("wrong number of arguments", name)
                }
            }
            mut r = dfvm_ins_call(fnidx, nargs)
        } else if __byte_load(name, 0) == '_' {
            if dfvm_builtin_bid(name) == BI_UNKNOWN {
                mut r = compile_error("unknown builtin function", name)
            }
            mut r = dfvm_emit_builtin(name, nargs)
        } else {
            let pbid: i64 = 0
            let pkind: i64 = 0
            mut pbid = 3
            mut pkind = dfvm_is_print_name(name)
            if pkind == 0 {
                mut r = dfvm_ins_call_other_file(name, nargs)
            } else {
                // by the type of the value: a string, a number without a
                // sign (0), an f64 (1), an f32 (2), or any other number
                let arg_ty: i64 = 0
                mut arg_ty = dfvm_arg_node(first_arg, 0)
                if ast_field(arg_ty, g_ast_kind) == ND_INT && ast_field(arg_ty, g_ast_val) < 0 {
                    // a number from 2^63 on
                    mut arg_ty = TY_U64
                } else {
                    mut arg_ty = ty_at(arg_ty)
                }
                if arg_ty == TY_STR {
                    if pkind == 2 { mut pbid = 4 } else { mut pbid = 5 }
                    mut r = dfvm_ins_builtin(pbid, nargs)
                } else if arg_ty == TY_BOOL && nargs == 1 {
                    // a bool: the word true or false (it printed 1 or 0)
                    if pkind == 2 { mut pbid = 4 } else { mut pbid = 5 }
                    let hf: i64 = 0
                    let he: i64 = 0
                    mut hf = dfvm_br_fwd(INS_BR_IFZ)
                    mut r = dfvm_ins_str("true" + 0)
                    mut r = dfvm_ins_builtin(pbid, 1)
                    mut he = dfvm_br_fwd(INS_BR)
                    mut r = dfvm_br_here(hf)
                    mut r = dfvm_ins_str("false" + 0)
                    mut r = dfvm_ins_builtin(pbid, 1)
                    mut r = dfvm_br_here(he)
                } else if arg_ty == TY_U64 || ty_is_float(arg_ty) == 1 {
                    mut pbid = 1
                    if arg_ty == TY_U64 { mut pbid = 0 }
                    if arg_ty == TY_F32 { mut pbid = 2 }
                    if pkind == 2 { mut pbid = pbid + 4 }
                    mut r = dfvm_ins_i64(pbid)
                    mut r = dfvm_ins_builtin(BI_PRINT_NUM, nargs + 1)
                } else {
                    if pkind == 2 { mut pbid = 1 } else { mut pbid = 2 }
                    mut r = dfvm_ins_builtin(pbid, nargs)
                }
            }
        }
    }
    mut r = 0
}

// === Branches and loops ===

// Every branch that waits in a stack of handles above base lands here.
// Returns base, the new height of the stack.
fn dfvm_land(stack: i64, n: i64, base: i64) (r: i64)
{
    let i: i64 = 0
    mut i = n
    while i > base {
        mut i = i - 1
        mut r = dfvm_br_here(__mem_load(stack + i * 8))
    }
    mut r = base
}

// break: a branch to the end of the innermost loop.
fn dfvm_break() (r: i64)
{
    let h: i64 = 0
    if g_dfvm_loop == 0 {
        mut r = compile_error("break outside of a loop", 0)
    } else if g_dfvm_brk_n >= 1024 {
        mut r = compile_error("more than 1024 break statements pending in nested loops", 0)
    } else {
        mut r = dfvm_rgn_free(g_dfvm_loop_rgn)
        mut h = dfvm_br_fwd(INS_BR)
        __mem_store(g_dfvm_brk + g_dfvm_brk_n * 8, h)
        mut g_dfvm_brk_n = g_dfvm_brk_n + 1
    }
    mut r = 0
}

// continue: back to the condition of a while; in a for, on to the step
// that adds 1 to the loop variable.
fn dfvm_continue() (r: i64)
{
    let h: i64 = 0
    if g_dfvm_loop == 0 {
        mut r = compile_error("continue outside of a loop", 0)
    } else {
        mut r = dfvm_rgn_free(g_dfvm_loop_rgn)
        if g_dfvm_loop == 1 {
            mut r = dfvm_br_back(INS_BR, g_dfvm_loop_head)
        } else if g_dfvm_cont_n >= 1024 {
            mut r = compile_error("more than 1024 continue statements pending in nested loops", 0)
        } else {
            mut h = dfvm_br_fwd(INS_BR)
            __mem_store(g_dfvm_cont + g_dfvm_cont_n * 8, h)
            mut g_dfvm_cont_n = g_dfvm_cont_n + 1
        }
    }
    mut r = 0
}

fn dfvm_while(nd: i64) (r: i64)
{
    let ls: i64 = 0
    let brp: i64 = 0
    let saved_loop: i64 = 0
    let saved_head: i64 = 0
    let brk_base: i64 = 0
    let saved_lrgn: i64 = 0
    mut saved_loop = g_dfvm_loop
    mut saved_head = g_dfvm_loop_head
    mut saved_lrgn = g_dfvm_loop_rgn
    mut g_dfvm_loop_rgn = g_dfvm_rgn
    mut brk_base = g_dfvm_brk_n
    // the invariants are checked at the head, before the condition: also
    // after each turn, and at a continue
    let inv: i64 = 0
    if g_no_contracts == 0 { mut inv = __mem_load(g_ast_c + nd * 8) }
    if vc_live(inv, 3) == 0 { mut inv = 0 }
    if g_dfvm_kern == 1 && inv == 0 {
        mut r = dfvm_loop_hint(__mem_load(g_ast_a + nd * 8), __mem_load(g_ast_b + nd * 8))
    }
    mut ls = dfvm_loop_head()
    mut g_dfvm_loop = 1
    mut g_dfvm_loop_head = ls
    if g_dfvm_kern == 1 {
        mut r = dfvm_kbce(__mem_load(g_ast_a + nd * 8), __mem_load(g_ast_b + nd * 8))
    }
    mut r = dfvm_contracts(inv, CONTRACT_INVARIANT)
    mut r = dfvm_expr(__mem_load(g_ast_a + nd * 8))
    mut brp = dfvm_br_fwd(INS_BR_IFZ)
    mut r = dfvm_stmt(__mem_load(g_ast_b + nd * 8))
    mut r = dfvm_br_back(INS_BR, ls)
    mut r = dfvm_br_here(brp)
    mut g_dfvm_brk_n = dfvm_land(g_dfvm_brk, g_dfvm_brk_n, brk_base)
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_loop_head = saved_head
    mut g_dfvm_loop_rgn = saved_lrgn
    mut r = 0
}

// for NAME in START..END: NAME counts from START while it is below END.
// The variable is a local of the function; when a local of that name
// exists already, the loop uses it.
// for x in s: x is each element of the slice s in turn, from the first.
// The address and the length of s are taken once, before the loop, into
// hidden locals (__for_p, __for_n, the place __for_i; ".d" behind them
// for a loop in a loop), so a change of the variable s in the body does
// not change the loop.  x has the type of the elements as a value (f32
// for [f32] and [bf16], f64 for [f64], else a whole number); break and
// continue work as in a for over a range.
fn dfvm_for_slice(nd: i64) (r: i64)
{
    let name: i64 = 0
    let src: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    let pn: string = 0
    let nn: string = 0
    let iname: string = 0
    let off: i64 = 0
    let sz: i64 = 0
    let ls: i64 = 0
    let brp: i64 = 0
    let saved_loop: i64 = 0
    let brk_base: i64 = 0
    let cont_base: i64 = 0
    let saved_lrgn: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut src = ast_field(nd, g_ast_a)
    mut c = dfvm_type(src)
    mut d = g_dfvm_for_depth
    mut g_dfvm_for_depth = d + 1
    mut pn = dfvm_field_slot_name("__for_p", d)
    mut nn = dfvm_field_slot_name("__for_n", d)
    mut iname = dfvm_field_slot_name("__for_i", d)
    mut r = dfvm_temp(pn)
    mut r = dfvm_temp(nn)
    mut r = dfvm_temp(iname)
    mut r = dfvm_wide_push(src, 0)
    mut r = dfvm_assign(nn)
    mut r = dfvm_assign(pn)
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_assign(iname)
    mut r = dfvm_words_decl(name, code_words(slice_elem_code(c)))
    mut r = var_type_add(name, slice_elem_code(c))
    mut saved_loop = g_dfvm_loop
    mut saved_lrgn = g_dfvm_loop_rgn
    mut g_dfvm_loop_rgn = g_dfvm_rgn
    mut brk_base = g_dfvm_brk_n
    mut cont_base = g_dfvm_cont_n
    mut g_dfvm_loop = 2
    mut ls = dfvm_loop_head()
    mut r = dfvm_push_name(iname)
    mut r = dfvm_push_name(nn)
    mut r = dfvm_ins(INS_I64_LT)
    mut brp = dfvm_br_fwd(INS_BR_IFZ)
    // x = the element at __for_p + __for_i * size
    mut sz = slice_elem_size(c)
    mut r = dfvm_push_name(pn)
    mut r = dfvm_push_name(iname)
    if sz > 1 {
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(INS_I64_MUL)
    }
    mut r = dfvm_ins(INS_I64_ADD)
    mut g_pl_off = 0
    mut r = dfvm_mem_push(code_words(slice_elem_code(c)), slice_elem_mem(c, 0))
    mut r = dfvm_words_pop(name, 0, code_words(slice_elem_code(c)))
    mut r = dfvm_stmt(ast_field(nd, g_ast_c))
    mut g_dfvm_cont_n = dfvm_land(g_dfvm_cont, g_dfvm_cont_n, cont_base)
    mut r = dfvm_push_name(iname)
    mut r = dfvm_ins_i64(1)
    mut r = dfvm_ins(INS_I64_ADD)
    mut r = dfvm_assign(iname)
    mut r = dfvm_br_back(INS_BR, ls)
    mut r = dfvm_br_here(brp)
    mut g_dfvm_brk_n = dfvm_land(g_dfvm_brk, g_dfvm_brk_n, brk_base)
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_loop_rgn = saved_lrgn
    mut g_dfvm_for_depth = d
    mut r = 0
}

fn dfvm_for(nd: i64) (r: i64)
{
    mut r = 0
    if __mem_load(g_ast_b + nd * 8) == 0 {
        if code_is_slice(dfvm_type(__mem_load(g_ast_a + nd * 8))) == 1 {
            mut r = dfvm_for_slice(nd)
            mut r = 1
        }
    }
    if r == 0 {
        if __mem_load(g_ast_b + nd * 8) == 0 {
            mut r = error_at(ast_line(nd), "for x in E: E is a range a..b or a slice", __mem_load(g_ast_val + nd * 8))
        }
        mut r = dfvm_for_range(nd)
    }
    mut r = 0
}

// for i in a..b
fn dfvm_for_range(nd: i64) (r: i64)
{
    let name: i64 = 0
    let endv: i64 = 0
    let off: i64 = 0
    let ls: i64 = 0
    let brp: i64 = 0
    let saved_loop: i64 = 0
    let brk_base: i64 = 0
    let cont_base: i64 = 0
    let saved_lrgn: i64 = 0
    mut name = __mem_load(g_ast_val + nd * 8)
    mut endv = __mem_load(g_ast_b + nd * 8)
    mut off = var_lookup(name)
    if off < 0 {
        mut off = g_var_count
        mut r = dfvm_var_add(name, off)
        mut r = dfvm_slot_decl("local", name)
    }
    mut r = dfvm_expr(__mem_load(g_ast_a + nd * 8))
    mut r = dfvm_ins_slot(INS_POP_LOCAL, off, name)
    mut saved_loop = g_dfvm_loop
    mut saved_lrgn = g_dfvm_loop_rgn
    mut g_dfvm_loop_rgn = g_dfvm_rgn
    mut brk_base = g_dfvm_brk_n
    mut cont_base = g_dfvm_cont_n
    mut g_dfvm_loop = 2
    mut ls = dfvm_loop_head()
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, off, name)
    if endv > 0 {
        mut r = dfvm_expr(endv)
    } else {
        mut r = dfvm_ins_i64(0)
    }
    mut r = dfvm_ins(INS_I64_LT)
    mut brp = dfvm_br_fwd(INS_BR_IFZ)
    mut r = dfvm_stmt(__mem_load(g_ast_c + nd * 8))
    mut g_dfvm_cont_n = dfvm_land(g_dfvm_cont, g_dfvm_cont_n, cont_base)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, off, name)
    mut r = dfvm_ins_i64(1)
    mut r = dfvm_ins(INS_I64_ADD)
    mut r = dfvm_ins_slot(INS_POP_LOCAL, off, name)
    mut r = dfvm_br_back(INS_BR, ls)
    mut r = dfvm_br_here(brp)
    mut g_dfvm_brk_n = dfvm_land(g_dfvm_brk, g_dfvm_brk_n, brk_base)
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_loop_rgn = saved_lrgn
    mut r = 0
}

// === Values of several words ===
//
// A slice [T] is two words: the address of its first element and the
// number of elements.  A struct is the words of its fields, one after the
// other.  A variable NAME of such a type has a slot for every word, NAME,
// NAME.8, NAME.16, ... (a global, as many globals); an argument takes an
// argument for every word; a function returns them with ret2 or retn, and
// the caller takes all but the first with push_ret2 or push_retn.  On the
// operand stack the first word lies lowest.  In memory a struct is its
// words, 8 bytes each, whatever the types of its fields.

// The number of words of a value of the type code c.
fn code_words(c: i64) (r: i64)
{
    mut r = 1
    if c >= 17 { mut r = type_words(c) }
}

// The name of the slot that lies off bytes into the local base: the
// name itself for the first slot, "NAME.OFF" for the others.  The names
// are kept in blocks of 64 KiB.
fn dfvm_field_slot_name(base: string, off: i64) (r: string)
{
    let buf: string = 0
    let len: i64 = 0
    let div: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    mut buf = base
    if off != 0 {
        mut len = 0
        while __byte_load(base, len) != 0 {
            mut len = len + 1
        }
        if g_dfvm_names_left < len + 32 {
            mut g_dfvm_names = malloc(len + 65536)
            mut g_dfvm_names_left = len + 65536
        }
        mut buf = g_dfvm_names
        mut i = 0
        while i < len {
            __byte_store(buf, i, __byte_load(base, i))
            mut i = i + 1
        }
        __byte_store(buf, len, '.')
        mut len = len + 1
        mut div = 1
        while off / div >= 10 {
            mut div = div * 10
        }
        mut m = off
        while div > 0 {
            __byte_store(buf, len, 48 + m / div)
            mut len = len + 1
            mut m = m - (m / div) * div
            mut div = div / 10
        }
        __byte_store(buf, len, 0)
        mut g_dfvm_names = g_dfvm_names + len + 1
        mut g_dfvm_names_left = g_dfvm_names_left - len - 1
    }
    mut r = buf
}

// The slots NAME, NAME.8, ... for the n words of the local name, declared
// at their first use in the function.
fn dfvm_words_decl(name: string, n: i64) (r: i64)
{
    let i: i64 = 0
    while i < n {
        mut r = dfvm_temp(dfvm_field_slot_name(name, i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// Push n words of the variable name, from byte off of it on.
fn dfvm_words_push(name: string, off: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    while i < n {
        mut r = dfvm_push_name(dfvm_field_slot_name(name, off + i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// The n words on the stack into the variable name, from byte off of it on.
fn dfvm_words_pop(name: string, off: i64, n: i64) (r: i64)
{
    while n > 0 {
        mut n = n - 1
        mut r = dfvm_assign(dfvm_field_slot_name(name, off + n * 8))
    }
    mut r = 0
}

// 0 into n words of the variable name, from byte off of it on.
fn dfvm_words_zero(name: string, off: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    while i < n {
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_assign(dfvm_field_slot_name(name, off + i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// Push the n words that lie in memory g_pl_off bytes behind the address on
// the stack.  ty is the type number of the load when it is one word
// (dfvm_mem_name; 0 for 8 bytes).
fn dfvm_mem_push(n: i64, ty: i64) (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    if n == 1 {
        mut r = dfvm_add_off(g_pl_off)
        mut r = dfvm_ins_mem(0, ty)
    } else {
        mut t = dfvm_temp("__pl")
        mut r = dfvm_ins_slot(INS_POP_LOCAL, t, "__pl")
        while i < n {
            mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__pl")
            mut r = dfvm_add_off(g_pl_off + i * 8)
            mut r = dfvm_ins_mem(0, 0)
            mut i = i + 1
        }
    }
    mut r = 0
}

// The n words on the stack into memory, off bytes behind the address in the
// local at.
fn dfvm_mem_pop(at: string, off: i64, n: i64) (r: i64)
{
    let t: i64 = 0
    mut t = dfvm_temp("__pv")
    while n > 0 {
        mut n = n - 1
        mut r = dfvm_ins_slot(INS_POP_LOCAL, t, "__pv")
        mut r = dfvm_push_name(at)
        mut r = dfvm_add_off(off + n * 8)
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__pv")
        mut r = dfvm_ins_mem(1, 0)
    }
    mut r = 0
}

// The address on the stack, off bytes on.
fn dfvm_add_off(off: i64) (r: i64)
{
    if off != 0 {
        mut r = dfvm_ins_i64(off)
        mut r = dfvm_ins(INS_I64_ADD)
    }
    mut r = 0
}

// Right after a call whose result has n words: push all but the first.
fn dfvm_results(n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 2
    if n > 8 {
        mut r = dfvm_unbox(n)
        mut i = n + 1
    }
    while i <= n {
        if n == 2 {
            mut r = dfvm_ins(INS_PUSH_RET2)
        } else {
            mut r = dfvm_ins_n(INS_PUSH_RETN, i)
        }
        mut i = i + 1
    }
    mut r = 0
}

// The return of a function whose result, of n words, lies on the stack.
// More than 8 words go through the heap.
fn dfvm_ret(n: i64) (r: i64)
{
    if n == 1 { mut r = dfvm_ins(INS_RET) }
    if n == 2 { mut r = dfvm_ins(INS_RET2) }
    if n > 2 && n <= 8 { mut r = dfvm_ins_n(INS_RETN, n) }
    if n > 8 {
        mut r = dfvm_box(n)
        mut r = dfvm_ins(INS_RET)
    }
    mut r = 0
}

// The result of n words that a call just gave is not used: its first word
// is on the stack, or the address of them all when they are more than 8.
fn dfvm_drop(n: i64) (r: i64)
{
    if n > 8 {
        mut r = dfvm_box_free(n)
    } else {
        mut r = dfvm_ins(INS_POP)
    }
    mut r = 0
}

// The value nd, of the type code t, stands where one word is wanted.
fn dfvm_wide_error(nd: i64, t: i64) (r: i64)
{
    if code_is_slice(t) == 1 {
        mut r = error_at(ast_line(nd), "a slice is two words; use s.ptr or s.len here", 0)
    } else {
        mut r = error_at(ast_line(nd), "a value of this struct cannot stand here; use its fields, or an address of it (*NAME)", ty_name(t))
    }
    mut r = 0
}

// The value of the expression nd for a place of the type code want (-1: as
// it is): one word, converted as dfvm_expr_to does, or all words of a
// slice or a struct.
fn dfvm_value(nd: i64, want: i64) (r: i64)
{
    if code_is_wide(want) == 1 {
        mut r = dfvm_wide_push(nd, want)
    } else {
        mut r = dfvm_expr_to(nd, want)
    }
    mut r = 0
}

// name = value for a variable of any type.
fn dfvm_name_set(name: i64, value: i64) (r: i64)
{
    let c: i64 = 0
    mut c = dfvm_name_type(name)
    mut r = dfvm_value(value, c)
    mut r = dfvm_words_pop(name, 0, code_words(c))
}

// === Places ===
//
// A place is a variable or a part of one (p, p.a, p.a.b), or it lies in
// memory: s[i] of a slice, *p and p[i] of an address p, p.x where p is
// the address of a struct, and the parts of these.

// Finds the place nd.  Returns 1 when it lies in the slots of a variable
// (g_pl_name, g_pl_off) and 2 when it lies in memory: then the address is
// on the stack, and the place g_pl_off bytes behind it.  0, and nothing is
// written, when nd is a value and no place.
fn dfvm_place(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let t: i64 = 0
    let off: i64 = 0
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    mut a = ast_field(nd, g_ast_a)
    mut r = 0
    if k == ND_IDENT {
        if enum_lookup(v) < 0 {
            if var_lookup(v) >= 0 || glob_lookup(v) >= 0 {
                mut g_pl_name = v
                mut g_pl_off = 0
                mut g_pl_tmp = 0
                mut r = 1
            }
        }
    }
    if k == ND_FIELD {
        mut t = ty_at(a)
        if ty_kind(t) == TYK_PTR {
            mut r = dfvm_expr(a)
            mut g_pl_off = dfvm_field_off(ty_of(t), v)
            mut r = 2
        } else {
            mut off = dfvm_field_off(t, v)
            mut r = dfvm_place(a)
            if r == 0 { mut r = dfvm_place_value(a) }
            mut g_pl_off = g_pl_off + off
        }
    }
    if k == ND_INDEX {
        if dfvm_slice_base(a) == 1 {
            mut r = dfvm_slice_index(nd, 2, 0)
        } else {
            mut r = dfvm_index_addr(nd)
        }
        mut g_pl_off = 0
        mut r = 2
    }
    if k == ND_DEREF {
        mut r = dfvm_expr(a)
        mut g_pl_off = 0
        mut r = 2
    }
    if k == ND_TRY {
        // e?: what Ok holds, in the words of the Result behind the first
        mut r = dfvm_try(nd)
        mut g_pl_name = "__dfvm_q"
        mut g_pl_off = 8
        mut g_pl_tmp = 1
        mut r = 1
    }
}

// The bytes before the field name in a value of the type t: a struct, or a
// slice (ptr, then len).
fn dfvm_field_off(t: i64, name: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if code_is_struct(t) == 1 {
        // the offsets of the fields come with the size (a copy of a
        // generic struct made in the pass "Names and types" has had no
        // question for its size yet)
        mut i = st_size(ty_of(t))
        mut i = ck_sf(ty_of(t), name)
        if i >= 0 { mut r = __mem_load(g_sf_off + i * 8) }
    }
    if code_is_slice(t) == 1 {
        if my_str_eq(name, "len") == 1 { mut r = 8 }
    }
}

// A field of a value that is no place, such as f(x).a: the value goes into
// the slots of a hidden variable.  Returns 1, as dfvm_place does.
fn dfvm_place_value(nd: i64) (r: i64)
{
    let n: i64 = 0
    mut n = code_words(dfvm_type(nd))
    mut r = dfvm_words_decl("__st", n)
    mut r = dfvm_value(nd, dfvm_type(nd))
    mut r = dfvm_words_pop("__st", 0, n)
    mut g_pl_name = "__st"
    mut g_pl_off = 0
    mut g_pl_tmp = 1
    mut r = 1
}

// The type number of the load (store 0) or the store (store 1) of the place
// nd in memory, when it is one word (dfvm_mem_name): an element or a value
// behind an address takes the bytes of its type, a field takes 8.
fn dfvm_place_mem(nd: i64, store: i64) (r: i64)
{
    let k: i64 = 0
    let t: i64 = 0
    mut r = 0
    mut k = ast_field(nd, g_ast_kind)
    if k == ND_INDEX || k == ND_DEREF {
        mut t = ty_at(ast_field(nd, g_ast_a))
        if code_is_slice(t) == 1 || ty_kind(t) == TYK_PTR {
            mut t = ty_of(t)
            if t >= TY_I8 && t <= TY_BF16 { mut r = slice_elem_mem(16 + t, store) }
        }
    }
}

// The value of the place nd, which is one word.
fn dfvm_load(nd: i64) (r: i64)
{
    mut r = dfvm_place(nd)
    if r == 1 { mut r = dfvm_words_push(g_pl_name, g_pl_off, 1) }
    if r == 2 { mut r = dfvm_mem_push(1, dfvm_place_mem(nd, 0)) }
    mut r = 0
}

// The address of the place nd, which lies in memory.
fn dfvm_place_addr(nd: i64) (r: i64)
{
    mut r = dfvm_place(nd)
    if r == 2 {
        mut r = dfvm_add_off(g_pl_off)
    } else {
        // an error before (ck_addr)
        mut r = dfvm_ins_i64(0)
    }
}

// make(T): the address of new memory for a T, all 0.
fn dfvm_make(t: i64) (r: i64)
{
    if g_dfvm_rgn > 0 {
        mut r = dfvm_push_name(dfvm_rgn_name(g_dfvm_rgn))
        mut r = dfvm_ins_i64(type_words(t) * 8)
        mut r = dfvm_ins_builtin(BI_ARENA_TAKE, 2)
    } else {
        mut r = dfvm_ins_i64(type_words(t) * 8)
        mut r = dfvm_ins_builtin(BI_HEAP_ALLOC, 1)
    }
}

// The hidden local that keeps the arena of region block d.
fn dfvm_rgn_name(d: i64) (r: string)
{
    mut r = dfvm_field_slot_name("__rgn", d - 1)
}

// region { ... }: the block takes the memory of make and of the builtins
// of strings from a new arena, which goes back at its end; a break, a
// continue or a return gives it back on its way out (dfvm_rgn_free).
fn dfvm_region(nd: i64) (r: i64)
{
    let name: string = 0
    let d: i64 = 0
    mut d = g_dfvm_rgn + 1
    mut name = dfvm_rgn_name(d)
    mut r = dfvm_temp(name)
    mut r = dfvm_ins_builtin(BI_ARENA_NEW, 0)
    mut r = dfvm_assign(name)
    mut g_dfvm_rgn = d
    mut r = dfvm_stmt(ast_field(nd, g_ast_a))
    mut r = dfvm_rgn_free(d - 1)
    mut g_dfvm_rgn = d - 1
}

// Gives back the arenas of the region blocks around the statement being
// written that are deeper than `to`.
fn dfvm_rgn_free(to: i64) (r: i64)
{
    let d: i64 = 0
    mut d = g_dfvm_rgn
    while d > to {
        mut r = dfvm_push_name(dfvm_rgn_name(d))
        mut r = dfvm_ins_builtin(BI_ARENA_FREE, 1)
        mut r = dfvm_ins(INS_POP)
        mut d = d - 1
    }
    mut r = 0
}

// The n words on the stack go to the heap; their address is left.
fn dfvm_box(n: i64) (r: i64)
{
    let t: i64 = 0
    mut t = dfvm_temp("__bx")
    mut r = dfvm_ins_i64(n * 8)
    mut r = dfvm_ins_builtin(BI_HEAP_ALLOC, 1)
    mut r = dfvm_ins_slot(INS_POP_LOCAL, t, "__bx")
    mut r = dfvm_mem_pop("__bx", 0, n)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__bx")
}

// The other way: for the address of n words on the heap the words are left,
// and their memory is free.  The address 0 (nothing came out of a channel)
// gives n words of 0.
fn dfvm_unbox(n: i64) (r: i64)
{
    let t: i64 = 0
    let br: i64 = 0
    mut t = dfvm_temp("__bx")
    mut r = dfvm_ins_slot(INS_POP_LOCAL, t, "__bx")
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__bx")
    mut br = dfvm_br_fwd(INS_BR_IF)
    mut r = dfvm_ins_i64(n * 8)
    mut r = dfvm_ins_builtin(BI_HEAP_ALLOC, 1)
    mut r = dfvm_ins_slot(INS_POP_LOCAL, t, "__bx")
    mut r = dfvm_br_here(br)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__bx")
    mut g_pl_off = 0
    mut r = dfvm_mem_push(n, 0)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, "__bx")
    mut r = dfvm_box_free(n)
}

// The n words on the heap whose address is on the stack are free.
fn dfvm_box_free(n: i64) (r: i64)
{
    mut r = dfvm_ins_i64(n * 8)
    mut r = dfvm_ins_builtin(BI_HEAP_FREE, 2)
    mut r = dfvm_ins(INS_POP)
    mut r = 0
}

// __chan_send(c, v) and __chan_send_b(c, v) for a slice or a struct v (node
// ND_SEND_COPY around the call nd): when the channel did not take the copy (it
// is full, or closed), it goes back to the heap.
fn dfvm_send(nd: i64) (r: i64)
{
    let args: i64 = 0
    let v: i64 = 0
    let d: i64 = 0
    let box: string = 0
    let res: string = 0
    let br: i64 = 0
    mut args = ast_field(nd, g_ast_a)
    mut v = ast_field(ast_field(args, g_ast_b), g_ast_a)
    mut d = g_pl_depth
    mut g_pl_depth = d + 1
    mut box = dfvm_sl_temp("__bs", d)
    mut res = dfvm_sl_temp("__br", d)
    mut r = dfvm_expr(ast_field(args, g_ast_a))
    mut r = dfvm_expr(v)
    mut r = dfvm_assign(box)
    mut r = dfvm_push_name(box)
    if my_str_eq(ast_field(nd, g_ast_val), "__chan_send") == 1 {
        mut r = dfvm_ins_builtin(BI_CHAN_SEND, 2)
    } else {
        mut r = dfvm_ins_builtin(BI_CHAN_SEND_B, 2)
    }
    mut r = dfvm_assign(res)
    mut r = dfvm_push_name(res)
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins(INS_I64_GT)
    mut br = dfvm_br_fwd(INS_BR_IF)
    mut r = dfvm_push_name(box)
    mut r = dfvm_box_free(code_words(ty_at(ast_field(v, g_ast_a))))
    mut r = dfvm_br_here(br)
    mut r = dfvm_push_name(res)
    mut g_pl_depth = d
}

// The address a + i * SIZE of the place a[i] (node nd, ND_INDEX) behind an
// address: SIZE is that of the type T of a *T, and 8 for an i64.
fn dfvm_index_addr(nd: i64) (r: i64)
{
    let t: i64 = 0
    let n: i64 = 0
    mut t = ty_at(ast_field(nd, g_ast_a))
    mut n = 8
    if ty_kind(t) == TYK_PTR { mut n = ty_size(ty_of(t)) }
    mut r = dfvm_expr(ast_field(nd, g_ast_a))
    mut r = dfvm_expr(ast_field(nd, g_ast_b))
    if n > 1 {
        mut r = dfvm_ins_i64(n)
        mut r = dfvm_ins(INS_I64_MUL)
    }
    mut r = dfvm_ins(INS_I64_ADD)
    mut r = 0
}

// target = value, for a variable and for any other place.
fn dfvm_set(target: i64, value: i64) (r: i64)
{
    if ast_field(target, g_ast_kind) == ND_IDENT {
        mut r = dfvm_name_set(ast_field(target, g_ast_val), value)
    } else {
        mut r = dfvm_place_set(target, value)
    }
}

fn dfvm_place_set(target: i64, value: i64) (r: i64)
{
    let c: i64 = 0
    let n: i64 = 0
    let p: i64 = 0
    let d: i64 = 0
    let off: i64 = 0
    let name: string = 0
    let one: i64 = 0
    mut c = dfvm_type(target)
    mut n = code_words(c)
    if ast_field(target, g_ast_kind) == ND_INDEX && code_is_wide(c) == 0 {
        mut one = dfvm_slice_base(ast_field(target, g_ast_a))
    }
    if one == 1 {
        mut r = dfvm_slice_index(target, 1, value)
    } else {
        mut p = dfvm_place(target)
        mut off = g_pl_off
        mut name = g_pl_name
        if p == 1 {
            if g_pl_tmp == 1 {
                mut r = error_at(ast_line(target), "this sets a field of a value that no variable holds", 0)
            }
            mut r = dfvm_value(value, c)
            mut r = dfvm_words_pop(name, off, n)
        }
        if p == 2 && n == 1 {
            mut r = dfvm_add_off(off)
            mut r = dfvm_value(value, c)
            mut r = dfvm_ins_mem(1, dfvm_place_mem(target, 1))
        }
        if p == 2 && n > 1 {
            // the address waits in a hidden local until all words are made
            mut d = g_pl_depth
            mut g_pl_depth = d + 1
            mut name = dfvm_sl_temp("__pa", d)
            mut r = dfvm_assign(name)
            mut r = dfvm_value(value, c)
            mut r = dfvm_mem_pop(name, off, n)
            mut g_pl_depth = d
        }
    }
    mut r = 0
}

// --- struct values ------------------------------------------------------------

// 1 when the struct value nd (ND_STRUCT_LIT) gives every field of the struct
// number st a value, in the order of the struct.
fn dfvm_lit_whole(nd: i64, st: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let w: i64 = 0
    mut i = __mem_load(g_st_first + st * 8)
    mut n = i + __mem_load(g_st_n + st * 8)
    mut w = ast_field(nd, g_ast_a)
    mut r = 1
    while w > 0 {
        if ck_sf(st, ast_field(ast_field(ast_field(w, g_ast_a), g_ast_a), g_ast_val)) != i { mut r = 0 }
        mut i = i + 1
        mut w = ast_field(w, g_ast_b)
    }
    if i != n { mut r = 0 }
}

// Push the words of the struct value nd of the type t.
fn dfvm_lit_push(nd: i64, t: i64) (r: i64)
{
    let w: i64 = 0
    let i: i64 = 0
    let d: i64 = 0
    let name: string = 0
    if dfvm_lit_whole(nd, ty_of(t)) == 1 {
        mut i = __mem_load(g_st_first + ty_of(t) * 8)
        mut w = ast_field(nd, g_ast_a)
        while w > 0 {
            mut r = dfvm_value(ast_field(ast_field(w, g_ast_a), g_ast_b), type_code(__mem_load(g_sf_ty + i * 8)))
            mut i = i + 1
            mut w = ast_field(w, g_ast_b)
        }
    } else {
        mut d = g_pl_depth
        mut g_pl_depth = d + 1
        mut name = str_join("__sv", int_text(d))
        mut r = dfvm_words_decl(name, type_words(t))
        mut r = dfvm_lit_fill(nd, t, name, 0)
        mut r = dfvm_words_push(name, 0, type_words(t))
        mut g_pl_depth = d
    }
    mut r = 0
}

// The struct value nd of the type t into the variable name, from byte off of
// it on: the fields in the order of the value, and before them 0 into the
// fields that it does not name.
fn dfvm_lit_fill(nd: i64, t: i64, name: string, off: i64) (r: i64)
{
    let w: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let v: i64 = 0
    let st: i64 = 0
    let ft: i64 = 0
    mut st = ty_of(t)
    mut i = st_size(st)
    mut i = __mem_load(g_st_first + st * 8)
    mut n = i + __mem_load(g_st_n + st * 8)
    while i < n {
        mut v = 0
        mut w = ast_field(nd, g_ast_a)
        while w > 0 {
            if str_hash(ast_field(ast_field(ast_field(w, g_ast_a), g_ast_a), g_ast_val)) == __mem_load(g_sf_field + i * 8) { mut v = 1 }
            mut w = ast_field(w, g_ast_b)
        }
        if v == 0 { mut r = dfvm_words_zero(name, off + __mem_load(g_sf_off + i * 8), type_words(__mem_load(g_sf_ty + i * 8))) }
        mut i = i + 1
    }
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut v = ast_field(ast_field(w, g_ast_a), g_ast_b)
        mut i = ck_sf(st, ast_field(ast_field(ast_field(w, g_ast_a), g_ast_a), g_ast_val))
        mut w = ast_field(w, g_ast_b)
        if i >= 0 {
            mut ft = __mem_load(g_sf_ty + i * 8)
            if ast_field(v, g_ast_kind) == ND_STRUCT_LIT {
                mut r = dfvm_lit_fill(v, ft, name, off + __mem_load(g_sf_off + i * 8))
            } else {
                mut r = dfvm_value(v, type_code(ft))
                mut r = dfvm_words_pop(name, off + __mem_load(g_sf_off + i * 8), type_words(ft))
            }
        }
    }
    mut r = 0
}

// === Slices ===
//
// A slice [T] is two words: the address of its first element and the
// number of elements (see "Values of several words").  The elements lie
// one after the other: 1, 2, 4 or 8 bytes for a number, 8 for any other
// type of one word, and all words of a struct or a slice.  s[i] checks
// 0 <= i < s.len with one
// comparison without the sign and calls bounds_fail when it fails, then
// loads or stores the element with the instruction of its type.

// The name of the slot (or global) that holds the length of the slice
// variable name.
fn sl_len_name(name: string) (r: string)
{
    mut r = dfvm_field_slot_name(name, 8)
}

// Push the value of the local or global called name.
fn dfvm_push_name(name: string) (r: i64)
{
    let off: i64 = 0
    mut off = var_lookup(name)
    if off >= 0 {
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, off, name)
    } else {
        mut off = glob_lookup(name)
        if off >= 0 {
            mut r = dfvm_ins_slot(INS_PUSH_GLOBAL, off, name)
        } else {
            mut r = compile_error("undefined variable", name)
            mut r = dfvm_ins_i64(0)
        }
    }
    mut r = 0
}

// A hidden local of the function for a slice operation at depth d: the
// name kind, with ".d" behind it when d is not 0.
fn dfvm_sl_temp(kind: string, d: i64) (r: string)
{
    let name: string = 0
    mut name = dfvm_field_slot_name(kind, d)
    mut r = dfvm_temp(name)
    mut r = name
}

// The failed check of an index i (or the end of a part) against n, both
// names of locals or globals: bounds_fail(FILE, LINE, i, n), which ends
// the program.
fn dfvm_bounds_fail(line: i64, iname: string, nname: string) (r: i64)
{
    let f: string = 0
    mut f = file_of(line & ((1 << 40) - 1))
    if f == 0 { mut f = "?" }
    mut r = dfvm_ins_str(f)
    mut r = dfvm_ins_i64(line_of(line) + ((line >> 40) << 32))
    mut r = dfvm_push_name(iname)
    mut r = dfvm_push_name(nname)
    mut r = dfvm_ins_builtin(BI_BOUNDS_FAIL, 4)
    mut r = dfvm_ins(INS_POP)
    mut r = 0
}

// The check a <= b (op 39, i64.le_u) or a < b (38, i64.lt_u) without the
// sign, a and b names: when it fails, bounds_fail(FILE, line, a, b).
// The line carries which message the program writes (see bounds_fail in
// dfvm_rt.al): 0 an index, 1 the end of a range, 2 a range that starts
// behind its end, times 2^32 (times 2^40 in the compiler, whose line is
// a place: the file is above the line).
fn dfvm_bounds_check(op: i64, line: i64, a: string, b: string) (r: i64)
{
    let br: i64 = 0
    if g_no_bounds == 0 {
        mut r = dfvm_push_name(a)
        mut r = dfvm_push_name(b)
        mut r = dfvm_ins(op)
        if g_dfvm_kern == 1 {
            // a kernel jumps to the call after its body
            // (dfvm_kfail_blocks): the check costs one branch that is not
            // taken
            mut br = dfvm_br_fwd(INS_BR_IFZ)
            mut r = dfvm_kfail_add(br, line, a, b, 0)
        } else {
            mut br = dfvm_br_fwd(INS_BR_IF)
            mut r = dfvm_bounds_fail(line, a, b)
            mut r = dfvm_br_here(br)
        }
    }
    mut r = 0
}

// The two words of the slice that the expression base gives, for an
// operation at depth d: for a variable or a field of one its two slots,
// else the value written into two hidden locals.  Leaves the names of the
// address and the length in g_sl_p and g_sl_n.
fn dfvm_sl_base(base: i64, d: i64) (r: i64)
{
    let p: i64 = 0
    let tp: string = 0
    let tn: string = 0
    mut p = 0
    if code_is_slice(dfvm_type(base)) == 1 {
        mut p = dfvm_place(base)
    }
    if p == 1 && g_pl_tmp == 0 {
        mut tp = dfvm_field_slot_name(g_pl_name, g_pl_off)
        mut tn = dfvm_field_slot_name(g_pl_name, g_pl_off + 8)
    } else {
        mut tp = dfvm_sl_temp("__sl_p", d)
        mut tn = dfvm_sl_temp("__sl_n", d)
        if p == 0 { mut r = dfvm_wide_push(base, 0) }
        if p == 1 { mut r = dfvm_words_push(g_pl_name, g_pl_off, 2) }
        if p == 2 { mut r = dfvm_mem_push(2, 0) }
        mut r = dfvm_assign(tn)
        mut r = dfvm_assign(tp)
    }
    mut g_sl_p = tp
    mut g_sl_n = tn
    mut r = 0
}

// Push the words of the slice or struct nd, the first one lowest.  want is
// the type code of the place it goes to (0 for any slice); another type, or
// a value of one word, is an error.
fn dfvm_wide_push(nd: i64, want: i64) (r: i64)
{
    let t: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    let d: i64 = 0
    let p: i64 = 0
    let n: i64 = 0
    let tn: string = 0
    let sz: i64 = 0
    mut t = dfvm_type(nd)
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    mut n = code_words(t)
    if code_is_wide(t) == 0 || want == 0 && code_is_slice(t) == 0 {
        if want > 0 {
            if code_is_slice(want) == 1 {
                mut r = error_at(ast_line(nd), "expected a slice of type", slice_code_name(want))
            } else {
                mut r = error_at(ast_line(nd), "expected a value of the struct", ty_name(want))
            }
        } else {
            mut r = error_at(ast_line(nd), "expected a slice", 0)
        }
        mut k = 0
        if want > 0 { mut n = code_words(want) } else { mut n = 2 }
    } else if want > 0 && t != want && gt_compat(want, t) == 0 {
        mut r = error_at(ast_line(nd), "the types differ; expected", slice_code_name(want))
    }
    if (k == ND_IDENT || k == ND_CALL) && code_is_enum(t) == 1 && enum_lookup(v) >= 0 {
        // a variant, with its value or without
        mut r = 0
        if k == ND_CALL { mut r = ast_field(nd, g_ast_a) }
        mut r = dfvm_enum_push(v, r, 0)
    } else if k == ND_IDENT || k == ND_FIELD || k == ND_INDEX || k == ND_DEREF || k == ND_TRY {
        mut p = dfvm_place(nd)
        if p == 0 { mut r = compile_error("undefined variable", v) }
        if p == 1 { mut r = dfvm_words_push(g_pl_name, g_pl_off, n) }
        if p == 2 { mut r = dfvm_mem_push(n, 0) }
    } else if k == ND_STRUCT_LIT || k == ND_HEAP_VALUE {
        if k == ND_STRUCT_LIT {
            mut r = dfvm_lit_push(nd, t)
        } else {
            mut r = dfvm_expr(ast_field(nd, g_ast_a))
            mut r = dfvm_unbox(n)
        }
    } else if k == ND_CALL && my_str_eq(v, "__os_args") == 1 {
        // os_args(): the vector and the count that main keeps
        mut r = dfvm_push_name("os.argv")
        mut r = dfvm_push_name("os.argc")
    } else if k == ND_CALL {
        // a call of a function of the program that gives a slice or a
        // struct
        if dfvm_fn_lookup(g_dfvm, v) >= 0 || my_str_eq(v, "__call_fn") == 1 {
            mut g_dfvm_discard = 0
            mut r = dfvm_call(v, ast_field(nd, g_ast_a))
            mut r = dfvm_results(n)
        } else {
            // a call of a closure that gives one (its type says so)
            mut g_dfvm_discard = 0
            mut g_dfvm_value_words = n
            if dfvm_value_call(v, ast_field(nd, g_ast_a)) == 0 {
                mut g_dfvm_value_words = 1
                if dfvm_ext_node(v) > 0 {
                    // an extern fn that gives a slice
                    mut r = dfvm_call(v, ast_field(nd, g_ast_a))
                    mut r = dfvm_results(n)
                } else {
                    mut r = error_at(ast_line(nd), "a slice can come from a call of a function of this program or of a closure only", v)
                    while n > 0 {
                        mut r = dfvm_ins_i64(0)
                        mut n = n - 1
                    }
                }
            }
        }
    } else if k == ND_MAKE_SLICE || k == ND_SLICE_LIT {
        if k == ND_MAKE_SLICE { mut r = dfvm_make_slice(nd, t) } else { mut r = dfvm_slice_lit(nd, t) }
    } else if k == ND_VIEW {
        // view([T], address, n)
        mut d = g_dfvm_sl_depth
        mut g_dfvm_sl_depth = d + 1
        mut r = dfvm_expr_to(ast_field(nd, g_ast_a), 0)
        mut r = dfvm_expr_to(ast_field(nd, g_ast_b), 0)
        mut g_dfvm_sl_depth = d
    } else if k == ND_SUBSLICE {
        mut r = dfvm_slice_range(nd)
    } else {
        if k > 0 && code_is_wide(t) == 1 {
            mut r = error_at(ast_line(nd), "a value of this type cannot come from here; give it a name first", ty_name(t))
        }
        while n > 0 {
            mut r = dfvm_ins_i64(0)
            mut n = n - 1
        }
    }
    mut r = 0
}

// s[a..b] (node ND_SUBSLICE; a and b may be missing: 0 and s.len): the
// elements a to b - 1, without a copy.  Checks b <= s.len and a <= b.
fn dfvm_slice_range(nd: i64) (r: i64)
{
    let c: i64 = 0
    let d: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    let pn: string = 0
    let nn: string = 0
    let tl: string = 0
    let th: string = 0
    let sz: i64 = 0
    let line: i64 = 0
    mut line = ast_line(nd)
    mut c = dfvm_type(ast_field(nd, g_ast_a))
    mut lo = ast_field(nd, g_ast_b)
    mut hi = ast_field(nd, g_ast_c)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    mut r = dfvm_sl_base(ast_field(nd, g_ast_a), d)
    mut pn = g_sl_p
    mut nn = g_sl_n
    if lo > 0 {
        mut tl = dfvm_sl_temp("__sl_lo", d)
        mut r = dfvm_expr_to(lo, 0)
        mut r = dfvm_assign(tl)
    }
    mut th = dfvm_sl_temp("__sl_hi", d)
    if hi > 0 {
        mut r = dfvm_expr_to(hi, 0)
    } else {
        mut r = dfvm_push_name(nn)
    }
    mut r = dfvm_assign(th)
    mut g_dfvm_sl_depth = d
    if vc_drop(nd) == 0 {
        mut r = dfvm_bounds_check(39, line + (1 << 40), th, nn)
        if lo > 0 {
            mut r = dfvm_bounds_check(39, line + (2 << 40), tl, th)
        }
    }
    // the address of element a, and b - a
    mut sz = slice_elem_size(c)
    mut r = dfvm_push_name(pn)
    if lo > 0 {
        mut r = dfvm_push_name(tl)
        if sz > 1 {
            mut r = dfvm_ins_i64(sz)
            mut r = dfvm_ins(INS_I64_MUL)
        }
        mut r = dfvm_ins(INS_I64_ADD)
    }
    mut r = dfvm_push_name(th)
    if lo > 0 {
        mut r = dfvm_push_name(tl)
        mut r = dfvm_ins(INS_I64_SUB)
    }
    mut r = 0
}

// s[i] (node ND_INDEX on a slice): its value (store 0), its address (store
// 2), or, for store 1,
// the value of the expression value stored there, converted to the type
// of the elements (an f32 element is rounded to f32, a bf16 element to
// bf16, a whole number keeps its low bytes).
fn dfvm_slice_index(nd: i64, store: i64, value: i64) (r: i64)
{
    let c: i64 = 0
    let d: i64 = 0
    let idx: i64 = 0
    let iname: string = 0
    let pn: string = 0
    let nn: string = 0
    let sz: i64 = 0
    let line: i64 = 0
    let st: i64 = 0
    let e: i64 = 0
    mut line = ast_line(nd)
    mut c = dfvm_type(ast_field(nd, g_ast_a))
    mut idx = ast_field(nd, g_ast_b)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    // in a kernel: the checks of the value stored before anything else,
    // and an index that they checked already (dfvm_vcheck_index)
    mut st = 0
    mut e = 0 - 1
    if g_dfvm_kern == 1 {
        if store == 1 {
            mut st = dfvm_vpre_begin(value)
        } else if g_kv_pre == 1 { mut e = dfvm_kvl_find(nd) }
    }
    if e >= 0 {
        mut pn = __mem_load(g_kvl + e * 24 + 8)
        mut iname = __mem_load(g_kvl + e * 24 + 16)
    } else {
        mut r = dfvm_sl_base(ast_field(nd, g_ast_a), d)
        mut pn = g_sl_p
        mut nn = g_sl_n
        // the index: a variable of a whole number as it is, else in a hidden
        // local (it is used twice)
        mut iname = 0
        if ast_field(idx, g_ast_kind) == ND_IDENT {
            if dfvm_name_type(ast_field(idx, g_ast_val)) == 0 {
                mut iname = ast_field(idx, g_ast_val)
                if var_lookup(iname) < 0 {
                    if glob_lookup(iname) < 0 { mut iname = 0 }
                }
            }
        }
        if iname == 0 {
            mut iname = dfvm_sl_temp("__sl_i", d)
            mut r = dfvm_expr_to(idx, 0)
            mut r = dfvm_assign(iname)
        }
        if g_dfvm_kern + __byte_load(g_kv_safe, nd) < 2 && vc_drop(nd) == 0 {
            mut r = dfvm_bounds_check(38, line, iname, nn)
        }
    }
    mut sz = slice_elem_size(c)
    mut r = dfvm_push_name(pn)
    mut r = dfvm_push_name(iname)
    if sz > 1 {
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(INS_I64_MUL)
    }
    mut r = dfvm_ins(INS_I64_ADD)
    if store == 1 {
        mut r = dfvm_expr_to(value, slice_elem_code(c))
        mut r = dfvm_ins_mem(1, slice_elem_mem(c, 1))
    }
    if store == 0 { mut r = dfvm_ins_mem(0, slice_elem_mem(c, 0)) }
    mut r = dfvm_vpre_end(st)
    mut g_dfvm_sl_depth = d
    mut r = 0
}

// === Enums and match ===

// The slot of the hidden local name, which is declared at its first use
// in a function.
fn dfvm_temp(name: string) (r: i64)
{
    let off: i64 = 0
    mut off = var_lookup(name)
    if off < 0 {
        mut off = g_var_count
        mut r = dfvm_var_add(name, off)
        mut r = dfvm_slot_decl("local", name)
    }
    mut r = off
}

// Push the value nd that a variant of the type t holds.  Returns its words.
fn dfvm_variant_value(nd: i64, t: i64) (r: i64)
{
    mut r = -1
    if ty_is_any(t) == 0 { mut r = type_code(t) }
    mut r = dfvm_value(nd, r)
    mut r = type_words(t)
}

// A value of the enum variant name on the stack, as the words of its enum
// (en_words): the number of the variant first, then the words of the value
// that it holds (the first argument of first_arg, or none), then 0 for the
// rest.  An enum whose variants hold no value is one word, the number.
// With one 1 only the first word stays, as a call that gives several
// leaves it where one word is wanted.
fn dfvm_enum_push(name: i64, first_arg: i64, one: i64) (r: i64)
{
    let n: i64 = 0
    let w: i64 = 0
    mut w = en_words(enum_of_variant(name))
    mut r = dfvm_ins_i64(enum_lookup(name))
    if first_arg > 0 {
        mut n = dfvm_variant_value(dfvm_arg(first_arg, 0), enum_ty_lookup(name))
    }
    mut n = n + 1
    while n < w {
        mut r = dfvm_ins_i64(0)
        mut n = n + 1
    }
    if one == 1 {
        while w > 1 {
            mut r = dfvm_ins(INS_POP)
            mut w = w - 1
        }
    }
    mut r = 0
}

// e? (node ND_TRY; ck_try): the words of the Result e go into the hidden
// locals __dfvm_q, __dfvm_q.8, ..., and when it is Err (the number of the
// variant, in the first word, is the value of the node) the function
// returns them, as return e does.  Nothing is left on the stack; what Ok
// holds is in __dfvm_q.8 and on.  A ? inside e is done with __dfvm_q
// before this one sets it.
fn dfvm_try(nd: i64) (r: i64)
{
    let w: i64 = 0
    let c: i64 = 0
    let h: i64 = 0
    let wr: i64 = 0
    let ew: i64 = 0
    let v: i64 = 0
    let rt: i64 = 0
    mut c = type_code(ty_at(ast_field(nd, g_ast_a)))
    mut w = code_words(c)
    // the words of the result of the function: another Result whose Err
    // holds the same (ck_same_err)
    mut wr = w
    if g_dfvm_rets > 0 {
        mut rt = extract_type(g_dfvm_rets)
        if ty_kind(rt) == TYK_ENUM && ty_kind(ty_at(ast_field(nd, g_ast_a))) == TYK_ENUM {
            if ty_of(rt) != ty_of(ty_at(ast_field(nd, g_ast_a))) {
                mut wr = code_words(type_code(rt))
                mut v = gt_variant(ty_of(ty_at(ast_field(nd, g_ast_a))), ast_field(nd, g_ast_val))
                if v >= 0 && __mem_load(g_enum_has_arg + v * 8) == 1 { mut ew = type_words(__mem_load(g_enum_ty + v * 8)) }
            }
        }
    }
    mut r = dfvm_words_decl("__dfvm_q", w)
    if w > 1 {
        mut r = dfvm_wide_push(ast_field(nd, g_ast_a), c)
    } else {
        mut r = dfvm_expr(ast_field(nd, g_ast_a))
    }
    mut r = dfvm_words_pop("__dfvm_q", 0, w)
    mut r = dfvm_push_name("__dfvm_q")
    mut r = dfvm_ins_i64(ast_field(nd, g_ast_val))
    mut r = dfvm_ins(INS_I64_EQ)
    mut h = dfvm_br_fwd(INS_BR_IFZ)
    if g_dfvm_ens > 0 {
        // the Err is the result that the ensures see
        if dfvm_res_slot() >= 0 {
            mut r = dfvm_try_push(w, wr, ew)
            mut r = dfvm_words_pop(extract_name(g_dfvm_rets), 0, wr)
        }
        mut r = dfvm_contracts(g_dfvm_ens, CONTRACT_ENSURES)
    }
    mut r = dfvm_try_push(w, wr, ew)
    mut r = dfvm_rgn_free(0)
    mut r = dfvm_ret(wr)
    mut r = dfvm_br_here(h)
    mut r = 0
}

// The words of the Err that ? returns: those of the Result (w of them),
// or, when the function gives another Result of wr words, the number of
// the variant and the ew words of what Err holds, then 0 for the rest.
fn dfvm_try_push(w: i64, wr: i64, ew: i64) (r: i64)
{
    let n: i64 = 0
    if wr == w {
        mut r = dfvm_words_push("__dfvm_q", 0, w)
    } else {
        mut r = dfvm_words_push("__dfvm_q", 0, 1 + ew)
        mut n = 1 + ew
        while n < wr {
            mut r = dfvm_ins_i64(0)
            mut n = n + 1
        }
    }
    mut r = 0
}

// The number of the enum whose variant is called name (from 1), 0 when
// there is none.
fn enum_of_variant(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    while i < g_enum_count {
        if __mem_load(g_enum_name + i * 8) == h && r == 0 { mut r = __mem_load(g_enum_of + i * 8) }
        mut i = i + 1
    }
}

// 1 when the cases c1 and c2 (node ND_CASE) have the same pattern.
fn same_pattern(c1: i64, c2: i64) (r: i64)
{
    let p1: i64 = 0
    let p2: i64 = 0
    let k: i64 = 0
    mut p1 = __mem_load(g_ast_c + c1 * 8)
    mut p2 = __mem_load(g_ast_c + c2 * 8)
    mut r = 0
    if p1 == 0 && p2 == 0 {
        mut r = my_str_eq(__mem_load(g_ast_val + c1 * 8), __mem_load(g_ast_val + c2 * 8))
    }
    if p1 > 0 && p2 > 0 {
        mut k = __mem_load(g_ast_kind + p1 * 8)
        if k == __mem_load(g_ast_kind + p2 * 8) {
            if k == ND_INT && __mem_load(g_ast_val + p1 * 8) == __mem_load(g_ast_val + p2 * 8) { mut r = 1 }
            if k == ND_STR { mut r = my_str_eq(__mem_load(g_ast_val + p1 * 8), __mem_load(g_ast_val + p2 * 8)) }
        }
    }
}

// The patterns of a match: all variants of one enum, all numbers or all
// strings, and _ at the end.  Every match has an arm for every value: one
// for each variant of the enum, true and false, or _.  (need, 1 for a
// match that gives a value, says nothing more: a match as a statement ran
// no arm for a value that it had no pattern for, without a word.)
fn dfvm_match_check(nd: i64, need: i64) (r: i64)
{
    let bools: i64 = 0
    let missing: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let kind: i64 = 0
    let first: i64 = 0
    let k: i64 = 0
    let e: i64 = 0
    let en: i64 = 0
    let seen: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let all: i64 = 0
    let r2: i64 = 0
    let w2: i64 = 0
    mut w = __mem_load(g_ast_b + nd * 8)
    while w > 0 {
        mut c = __mem_load(g_ast_a + w * 8)
        mut k = __mem_load(g_ast_c + c * 8)
        if k == 0 - 1 {
            mut all = 1
        } else {
            if k == 0 {
                mut kind = 1
                mut e = enum_of_variant(__mem_load(g_ast_val + c * 8))
                if e == 0 {
                    mut r2 = error_at(ast_line(c), "no enum has this variant (the pattern _ takes every value)", __mem_load(g_ast_val + c * 8))
                } else {
                    if en == 0 { mut en = e }
                    if en != e {
                        mut r2 = error_at(ast_line(c), "the patterns of a match are variants of one enum; this one is of another", __mem_load(g_ast_val + c * 8))
                    }
                    if __mem_load(g_ast_a + c * 8) != 0 && enum_has_arg_lookup(__mem_load(g_ast_val + c * 8)) == 0 {
                        mut r2 = error_at(ast_line(c), "this variant holds no value", __mem_load(g_ast_val + c * 8))
                    }
                    mut n = n + 1
                }
            } else {
                mut kind = __mem_load(g_ast_kind + k * 8) + 1
                // true (2) and false (1) of a match of a bool
                if __mem_load(g_ast_kind + k * 8) == ND_INT && __mem_load(g_ast_a + k * 8) == 1 {
                    mut bools = bools | (1 + __mem_load(g_ast_val + k * 8))
                } else {
                    mut bools = bools | 4
                }
            }
            if first == 0 { mut first = kind }
            if kind != first {
                mut r2 = error_at(ast_line(c), "the patterns of a match are all variants of one enum, all numbers or all strings", 0)
            } else {
                // an earlier arm with the same pattern
                mut w2 = __mem_load(g_ast_b + nd * 8)
                while w2 != w {
                    if same_pattern(__mem_load(g_ast_a + w2 * 8), c) == 1 {
                        mut r2 = error_at(ast_line(c), "this arm never runs: an arm before it has the same pattern", 0)
                    }
                    mut w2 = __mem_load(g_ast_b + w2 * 8)
                }
            }
        }
        mut w = __mem_load(g_ast_b + w * 8)
    }
    if all == 0 {
        if en > 0 {
            // the first variant without an arm
            while i < g_enum_count {
                if __mem_load(g_enum_of + i * 8) == en {
                    mut seen = 0
                    mut w = __mem_load(g_ast_b + nd * 8)
                    while w > 0 {
                        if str_hash(__mem_load(g_ast_val + __mem_load(g_ast_a + w * 8) * 8)) == __mem_load(g_enum_name + i * 8) { mut seen = 1 }
                        mut w = __mem_load(g_ast_b + w * 8)
                    }
                    if seen == 0 && missing == 0 { mut missing = __mem_load(g_enum_str + i * 8) }
                }
                mut i = i + 1
            }
            if missing != 0 {
                mut r2 = error_at(ast_line(nd), "a match needs an arm for every variant, or _ for the rest; this one has none for", missing)
            }
        } else if bools != 3 {
            mut r2 = error_at(ast_line(nd), "this match has no arm for some values: add the arm _ for them (_ => {} when they need nothing)", 0)
        }
    }
    mut r = 0
}

// match: the value is kept in a hidden local, and the arms are tried in
// their order.  An arm whose pattern is an enum variant compares the number
// of the variant; with a name in parentheses it stores the value that the
// variant holds in the local of that name.  A number is compared with ==, a
// string by its bytes (__str_eq), and _ takes everything.  When no arm
// fits, nothing runs.  A match of patterns of more than these forms is
// pt_emit_match's (=== Patterns ===).
fn dfvm_match(nd: i64) (r: i64)
{
    let cases: i64 = 0
    mut r = 0
    mut cases = __mem_load(g_ast_b + nd * 8)
    if cases > 0 {
        if pt_rich(__mem_load(g_ast_a + cases * 8)) == 1 { mut r = 1 }
    }
    if r == 1 {
        mut r = pt_emit_match(nd)
    } else {
        mut r = dfvm_match_arms(nd)
    }
}

// match of the old forms.
fn dfvm_match_arms(nd: i64) (r: i64)
{
    let cases: i64 = 0
    let c: i64 = 0
    let n: i64 = 0
    let ends: i64 = 0
    let ends_n: i64 = 0
    let nextp: i64 = 0
    let h: i64 = 0
    let pat: i64 = 0
    let bind: i64 = 0
    let body: i64 = 0
    let what: i64 = 0
    let mname: string = 0
    let mc: i64 = 0
    let mw: i64 = 0
    mut r = dfvm_match_check(nd, __mem_load(g_ast_c + nd * 8))
    mut cases = __mem_load(g_ast_b + nd * 8)
    while cases > 0 {
        mut n = n + 1
        mut cases = __mem_load(g_ast_b + cases * 8)
    }
    mut ends = malloc(n * 8 + 8)
    // the value in the hidden locals of this depth: __dfvm_m0, and
    // __dfvm_m0.8, ... for the words of an enum whose variants hold values
    mut mc = dfvm_type(__mem_load(g_ast_a + nd * 8))
    mut mw = 1
    if code_is_enum(mc) == 1 { mut mw = code_words(mc) }
    mut mname = str_join("__dfvm_m", int_text(g_dfvm_match_depth))
    mut r = dfvm_words_decl(mname, mw)
    if mw > 1 {
        mut r = dfvm_wide_push(__mem_load(g_ast_a + nd * 8), mc)
    } else {
        mut r = dfvm_expr(__mem_load(g_ast_a + nd * 8))
    }
    mut r = dfvm_words_pop(mname, 0, mw)
    mut g_dfvm_match_depth = g_dfvm_match_depth + 1
    mut cases = __mem_load(g_ast_b + nd * 8)
    while cases > 0 {
        mut c = __mem_load(g_ast_a + cases * 8)
        mut cases = __mem_load(g_ast_b + cases * 8)
        mut pat = __mem_load(g_ast_val + c * 8)
        mut bind = __mem_load(g_ast_a + c * 8)
        mut body = __mem_load(g_ast_b + c * 8)
        mut what = __mem_load(g_ast_c + c * 8)
        mut nextp = 0 - 1
        if what == 0 {
            // the number of the variant is the first word
            mut r = dfvm_push_name(mname)
            mut r = dfvm_ins_i64(enum_lookup(pat))
            mut r = dfvm_ins(INS_I64_EQ)
            mut nextp = dfvm_br_fwd(INS_BR_IFZ)
            if bind > 0 {
                mut n = type_words(ty_at(c))
                mut r = dfvm_words_push(mname, 8, n)
                mut r = dfvm_words_decl(bind, n)
                mut r = var_type_add(bind, type_code(ty_at(c)))
                mut r = dfvm_words_pop(bind, 0, n)
            }
        }
        if what > 0 {
            if __mem_load(g_ast_kind + what * 8) == ND_STR {
                mut r = dfvm_expr(emit_call("__str_eq", gp_args(emit_ident(mname), what, 0)))
            } else {
                mut r = dfvm_push_name(mname)
                mut r = dfvm_expr(what)
                mut r = dfvm_ins(INS_I64_EQ)
            }
            mut nextp = dfvm_br_fwd(INS_BR_IFZ)
        }
        if body > 0 { mut r = dfvm_stmt(body) }
        if nextp >= 0 {
            if cases > 0 {
                mut h = dfvm_br_fwd(INS_BR)
                __mem_store(ends + ends_n * 8, h)
                mut ends_n = ends_n + 1
            }
            mut r = dfvm_br_here(nextp)
        }
    }
    mut r = dfvm_land(ends, ends_n, 0)
    mut g_dfvm_match_depth = g_dfvm_match_depth - 1
    mut r = 0
}

fn dfvm_assign(name: string) (r: i64)
{
    let off: i64 = 0
    let goff: i64 = 0
    mut off = var_lookup(name)
    if off >= 0 {
        mut r = dfvm_ins_slot(INS_POP_LOCAL, off, name)
    } else {
        mut goff = glob_lookup(name)
        if goff >= 0 {
            mut r = dfvm_ins_slot(INS_POP_GLOBAL, goff, name)
        } else {
            // nothing takes the value: drop it, or the stack would grow
            mut r = dfvm_ins(INS_POP)
            mut r = compile_error("there is no variable of this name here (let makes a new one)", name)
        }
    }
    mut r = 0
}
