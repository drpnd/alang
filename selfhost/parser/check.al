// alang self-hosting compiler (selfhost/parser.al): the pass that finds the names and the types.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Names and types ===
//
// After the whole program is read and before anything is written, this
// pass finds what every name means and the type of every expression, and
// checks the types that the program declares.  It leaves in the tree:
//   - the type of every expression in g_ast_ty (ty_at);
//   - a name of its own for a variable that could be taken for something
//     else by its name in the function: a global, a function, or a
//     variable of another block with another type (ck_slot);
//   - a node ND_CONV around a value that has to change on its way into
//     the place it goes to, such as an i64 into an i32 (ck_conv).
//
// A variable lives in the block that declares it, from its let to the end
// of the block.  The variables that can be seen are on a stack:
let g_sy_name: i64 = 0      // the name in the source (interned)
let g_sy_type: i64 = 0      // its type
let g_sy_slot: i64 = 0      // its name in the DFVM program
let g_sy_rgn: i64 = 0       // how many region blocks lie around its let
let g_sy_fmem: i64 = 0      // 1 for a slice of frame(), which is used as
                            //   s[i] and s.len only
let g_ck_fm_let: i64 = 0    // the frame() node that is the value of the let
                            //   being read (0: none)
let g_ck_fm_base: i64 = 0   // 1 while the name in front of [ or .len is read
let g_sy_own: i64 = 0       // the depth of the region whose memory it
                            // surely points into, 0 for none (ck_rown)
let g_sy_n: i64 = 0
let g_sy_cap: i64 = 512
// The variables of blocks that have ended, for the message of a name that
// is used after its block.
let g_sy_old: i64 = 0
let g_sy_old_n: i64 = 0
// The names in use in the DFVM function being made, 16 bytes each: the
// name and what it holds (ck_class).
let g_ck_slots: i64 = 0
let g_ck_nslot: i64 = 0
let g_ck_slot0: i64 = 0     // the first one of this function
let g_ck_frame: i64 = 0     // the first variable of this function
let g_ck_block: i64 = 0     // the first variable of this block
let g_ck_fresh: i64 = 0     // numbers the new names of ck_slot
let g_ck_fns: i64 = 0       // by name: the node of a function, coroutine
let g_ck_taken: i64 = 0     // the nodes of the functions used as values
let g_ck_globs: i64 = 0     //   or extern fn; the number of a global; of
let g_ck_vars: i64 = 0      //   a variant of an enum
let g_ck_ret: i64 = 0       // the type of its one result, TY_NONE without
let g_ck_par: i64 = 0       // 1 while the parameters are declared
let g_ck_coro: i64 = 0      // 1 in a coroutine
let g_ck_prets: i64 = 0     // 1 while ck_params looks at results
let g_ck_rets: i64 = 0      // the results of the coroutine, its ports
let g_ck_kern: i64 = 0      // 1 in a kernel fn
let g_ck_main: i64 = 0      // 1 in main (not in a closure in it)
let g_ck_args: i64 = 0      // 1 when the program calls os_args()
let g_ck_res: i64 = 0       // its result variable, or -1
let g_ck_put: i64 = 0       // 1 once the function has set that variable
let g_ck_last: i64 = 0      // the last statement, whose value is the
                            // result when g_ck_put is 0
let g_ck_new: i64 = 0       // the name that the let being read declares
let g_ck_hoist: i64 = 0     // the type of the variable that the branches of
                            // an if or match around here give its first
                            // value, or -1; its name in the DFVM program
let g_ck_hslot: string = 0
let g_ck_cv: i64 = 0        // the value that ck_const found
let g_ck_rgn: i64 = 0       // how many region blocks lie around here
let g_ck_floor: i64 = 0     // how many lay around the closure being
                            // checked: what it gives may come from them
let g_ck_rfirst: i64 = 0    // the first node of the innermost region
let g_ck_rend: i64 = 0      // and its own node, behind the others
let g_ck_contract: i64 = 0  // 1 in a requires, 2 in an ensures, 3 in old(X)
let g_ck_ncall: i64 = 0     // by syntax node of a function: its calls
let g_ck_ncall_cap: i64 = 0
// The type of the place that the value of the expression being checked
// goes to (ck_to), 0 when there is none: a call of a generic function
// takes the types it does not find in its arguments from it (ck_gen_call).
// ck_expr takes it to g_ck_want_now, which ck_call and ck_ident read.
let g_ck_want: i64 = 0
let g_ck_want_now: i64 = 0

// The type of the expression nd, -1 when this pass has not seen it.
fn ty_at(nd: i64) (r: i64)
{
    mut r = __mem_load(g_ast_ty + nd * 8) - 1
}

fn ck_set(nd: i64, t: i64) (r: i64)
{
    __mem_store(g_ast_ty + nd * 8, t + 1)
    // the function computes with floats (=== Graphs that repeat ===)
    if t == TY_F32 || t == TY_F64 || t == TY_FLOAT || t == TY_BF16 || t == TY_F32X8 { mut r = rp_float() }
    mut r = nd
}

// "expected A, and this is B"
fn ck_mismatch(line: i64, want: i64, have: i64, name: i64) (r: i64)
{
    let s: string = 0
    mut s = str_join("expected ", ty_name(want))
    mut s = str_join(s, ", and this is ")
    mut s = str_join(s, ty_name(have))
    mut r = error_at(line, s, name)
}

// 1 for the types of whole numbers, i8 to u64, and for a number written
// in the source.
fn ty_is_int(t: i64) (r: i64)
{
    mut r = 0
    if t >= TY_I8 && t <= TY_U64 { mut r = 1 }
    if t == TY_INT { mut r = 1 }
}

// 1 for f32, f64 and a float written in the source.
fn ty_is_float(t: i64) (r: i64)
{
    mut r = 0
    if t == TY_F32 || t == TY_F64 || t == TY_FLOAT { mut r = 1 }
}

// 1 for a type whose values are addresses: string, *T, chan<T>, msg, ...
fn ty_is_addr(t: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    mut k = ty_kind(t)
    if t == TY_STR || t == TY_MSG || t == TY_FN { mut r = 1 }
    if k >= TYK_ENUM && k <= TYK_FN { mut r = 1 }
    // the words of a variant and its value
    if code_is_enum(t) == 1 { mut r = 0 }
}

// 1 for a type that nothing is checked against: not known, a type
// parameter, or a generic struct or enum of type parameters (TYK_APP).
fn ty_is_any(t: i64) (r: i64)
{
    mut r = 0
    if t == TY_ANY { mut r = 1 }
    if ty_kind(t) == TYK_PARAM || ty_kind(t) == TYK_APP { mut r = 1 }
}

// The bits of a narrow whole number, 64 for every other type.
fn ty_bits(t: i64) (r: i64)
{
    mut r = 64
    if t == TY_I8 || t == TY_U8 { mut r = 8 }
    if t == TY_I16 || t == TY_U16 { mut r = 16 }
    if t == TY_I32 || t == TY_U32 { mut r = 32 }
}

fn ty_unsigned(t: i64) (r: i64)
{
    mut r = 0
    if t == TY_U8 || t == TY_U16 || t == TY_U32 || t == TY_U64 { mut r = 1 }
}

// The type of a variable whose first value has the type t: a value is an
// i64, a u64 or an f64 when the source writes a number, and a narrow
// whole number is a kind of place, not of value.
fn ty_of_value(t: i64) (r: i64)
{
    mut r = t
    if t == TY_INT || ty_bits(t) < 64 { mut r = TY_I64 }
    if t == TY_FLOAT { mut r = TY_F64 }
    if t == TY_NONE { mut r = TY_ANY }
}

// The value of nd when it is made of whole numbers of the source only:
// 1 with the value in g_ck_cv, else 0.
fn ck_const(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut r = 0
    mut k = ast_kind(nd)
    mut v = ast_val(nd)
    if k == ND_INT {
        mut g_ck_cv = v
        mut r = 1
    }
    if k == ND_UNOP {
        mut r = ck_const(ast_a(nd))
        if v == '-' { mut g_ck_cv = 0 - g_ck_cv }
        if v == '~' { mut g_ck_cv = -1 - g_ck_cv }
        if v == '!' { mut r = 0 }
    }
    if k == ND_BINOP {
        mut r = ck_const(ast_a(nd))
        mut a = g_ck_cv
        if r == 1 { mut r = ck_const(ast_b(nd)) }
        mut b = g_ck_cv
        if r == 1 {
            mut r = 0
            if v == '+' { mut g_ck_cv = a + b mut r = 1 }
            if v == '-' { mut g_ck_cv = a - b mut r = 1 }
            if v == '*' { mut g_ck_cv = a * b mut r = 1 }
            if v == '&' { mut g_ck_cv = a & b mut r = 1 }
            if v == '|' { mut g_ck_cv = a | b mut r = 1 }
            if v == '^' { mut g_ck_cv = a ^ b mut r = 1 }
            if v == OP_SHL && b >= 0 && b < 64 { mut g_ck_cv = a << b mut r = 1 }
            if v == OP_SHR && b >= 0 && b < 64 { mut g_ck_cv = a >> b mut r = 1 }
            if v == '/' && b > 0 { mut g_ck_cv = a / b mut r = 1 }
            if v == '%' && b > 0 { mut g_ck_cv = a % b mut r = 1 }
        }
    }
}

// 1 when the whole number v fits in the type t.
fn ck_in_range(v: i64, t: i64) (r: i64)
{
    let n: i64 = 0
    mut n = ty_bits(t)
    mut r = 1
    if n < 64 {
        if ty_unsigned(t) == 1 {
            if v < 0 || v >= (1 << n) { mut r = 0 }
        } else if v < 0 - (1 << (n - 1)) || v >= (1 << (n - 1)) { mut r = 0 }
    }
}

// 1 when every value of the expression nd fits in the narrow type t, so
// that nothing has to be cut off.
fn ck_fits(nd: i64, t: i64) (r: i64)
{
    let f: i64 = 0
    let v: i64 = 0
    mut r = 0
    mut f = ty_at(nd)
    if f == TY_BOOL { mut r = 1 }
    if ty_fits(f, t) == 1 && ck_wraps(nd) == 0 { mut r = 1 }
    if r == 0 {
        if ck_const(nd) == 1 {
            mut r = ck_in_range(g_ck_cv, t)
        } else {
            if ast_kind(nd) == ND_BINOP {
                mut v = ast_val(nd)
                if v == '&' {
                    // x & 255
                    if ck_const(ast_b(nd)) == 1 {
                        if g_ck_cv >= 0 { mut r = ck_in_range(g_ck_cv, t) }
                    }
                }
            }
            if ast_kind(nd) == ND_CALL {
                if my_str_eq(ast_val(nd), "__byte_load") == 1 {
                    if ck_in_range(255, t) == 1 { mut r = 1 }
                }
            }
        }
    }
}

// The value e on its way into a place of type t (name names the place in
// a message, or is 0): e, or a new node ND_CONV that changes it.
fn ck_conv(e: i64, t: i64, name: i64) (r: i64)
{
    let f: i64 = 0
    let line: i64 = 0
    let ok: i64 = 0
    let cut: i64 = 0
    mut f = ty_at(e)
    mut line = ast_line(e)
    mut ok = 1
    if ty_is_any(t) == 0 && ty_is_any(f) == 0 && f != t && f != TY_NONE {
        mut ok = 0
        if ty_is_int(t) == 1 {
            if f == TY_INT {
                mut ok = 1
                if ck_const(e) == 1 {
                    if ck_in_range(g_ck_cv, t) == 0 {
                        mut r = error_at(line, str_join("this number does not fit in the type ", ty_name(t)), name)
                    }
                    if t == TY_U64 && g_ck_cv < 0 && ast_kind(e) != ND_INT {
                        mut r = error_at(line, "a u64 is never negative", name)
                    }
                }
            } else if ty_is_int(f) == 1 {
                mut ok = 1
                mut cut = 1
            }
            // false is 0 and true is 1
            if f == TY_BOOL { mut ok = 1 }
            // the address of a function
            if t == TY_I64 && (ty_kind(f) == TYK_FN || f == TY_FN) { mut ok = 1 }
        }
        if ty_is_float(t) == 1 {
            if ty_is_int(f) == 1 || ty_is_float(f) == 1 { mut ok = 1 }
        }
        if ty_is_addr(t) == 1 {
            // an i64 may be an address; of the numbers written in the
            // source only 0 is one, the address of nothing
            if f == TY_I64 || f == TY_U64 { mut ok = 1 }
            if f == TY_INT {
                if ck_const(e) == 1 {
                    if g_ck_cv == 0 { mut ok = 1 }
                }
            }
            if ty_kind(t) == TYK_FN || t == TY_FN {
                if ty_kind(f) == TYK_FN || f == TY_FN { mut ok = 1 }
                // of another function type
                if ty_kind(t) == TYK_FN && ty_kind(f) == TYK_FN {
                    if fn_sig_fits(ty_of(f), ty_of(t)) == 0 { mut ok = 0 }
                }
            }
        }
        // a channel is read where a stream<T> is wanted: a coroutine
        // gets the edge that it reads
        if ty_kind(t) == TYK_STREAM && ty_kind(f) == TYK_CHAN {
            if ty_of(t) == ty_of(f) || ty_is_any(ty_of(t)) + ty_is_any(ty_of(f)) > 0 { mut ok = 1 }
        }
        // the code generator checks vectors, and one word for a slice
        if code_is_slice(t) + code_is_slice(f) == 1 || code_is_vec(t) + code_is_vec(f) > 0 {
            if code_is_struct(t) + code_is_struct(f) == 0 { mut ok = 1 }
        }
        // a copy of a generic struct or enum and its template
        if ok == 0 && g_ap_n > 0 { mut ok = gt_compat(t, f) }
    } else if f == TY_ANY { mut cut = 1 }
    if ok == 0 { mut r = ck_mismatch(line, t, f, name) }
    mut r = e
    if cut == 1 && ty_bits(t) < 64 && g_ck_kern == 0 {
        if ck_fits(e, t) == 0 {
            // a wider type, or one of the other sign: the program says
            // that it wants the low bits (it got them without a word)
            if ty_is_int(f) == 1 && f != TY_INT && ty_fits(f, t) == 0 {
                mut r = error_at(line, str_join(str_join(str_join(str_join("a value of the type ", ty_name(f)), " may not fit in "), ty_name(t)), ": write TYPE(x) to keep its low bits, or give the place a wider type"), name)
            }
            mut r = ck_change(e, t)
        }
    }
    // arithmetic of the narrow type t, computed in 64 bits, wraps at its
    // width when it is stored
    if f == t && cut == 0 && ty_is_int(t) == 1 && ty_bits(t) < 64 && g_ck_kern == 0 {
        if ck_wraps(e) == 1 { mut r = ck_change(e, t) }
    }
}

// ck_conv for a value that leaves the function as one word whose type the
// code generator does not know (into a channel, a yield): a number on its
// way to a float is changed here.
fn ck_word(e: i64, t: i64, name: i64) (r: i64)
{
    mut r = ck_conv(e, t, name)
    if ty_is_float(t) == 1 && ty_at(r) != t {
        if ty_is_int(ty_at(r)) + ty_is_float(ty_at(r)) > 0 { mut r = ck_change(r, t) }
    }
}

// The same for a value that goes into a channel or to the one who resumed
// the coroutine: a slice or a struct goes as the address of a copy on the
// heap (node ND_HEAP_COPY).
fn ck_item(e: i64, t: i64, name: i64) (r: i64)
{
    mut r = ck_word(e, t, name)
    if code_is_wide(t) == 1 {
        mut r = emit_node(ND_HEAP_COPY, 0, r, 0, 0)
        __mem_store(g_ast_line + r * 8, ast_line(e))
        mut r = ck_set(r, TY_I64)
    }
}

// The node that changes the value e to one of type t.
// 1 when every value of the type f is one of the type t of whole numbers:
// the same sign and no more bits, or no sign and fewer bits.
fn ty_fits(f: i64, t: i64) (r: i64)
{
    mut r = 0
    if ty_bits(f) < 64 && ty_is_int(f) == 1 && f != TY_INT {
        if ty_unsigned(f) == ty_unsigned(t) && ty_bits(f) <= ty_bits(t) { mut r = 1 }
        if ty_unsigned(f) == 1 && ty_bits(f) < ty_bits(t) { mut r = 1 }
    }
}

// 1 when the value of nd, of a narrow type, is computed in 64 bits and may
// leave the range of its type: + - * / << of it, and its negative; and
// & | ^ % >> of it when a side of it may (ck_side_out).  It is cut when it
// is stored, so it wraps at the width of its type.
fn ck_wraps(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    mut r = 0
    mut k = ast_kind(nd)
    mut v = ast_val(nd)
    if k == ND_BINOP && (v == '+' || v == '-' || v == '*' || v == '/' || v == OP_SHL) { mut r = 1 }
    if k == ND_BINOP && (v == '&' || v == '|' || v == '^' || v == '%' || v == OP_SHR) { mut r = ck_side_out(nd) }
    if k == ND_UNOP && v == '-' { mut r = 1 }
    if k == ND_UNOP && v == '~' && ty_unsigned(ty_at(nd)) == 1 { mut r = 1 }
}

// 1 when the & | ^ % or >> nd, of a narrow type, may be no value of that
// type, since a side of it is none: one that wraps ((a + 1) | 1), or a
// number of the source out of the range of the type (a | 256 for a u8).
// x % y and x >> y are values of the type when x is one, and x & y when
// one side is one that is never negative: of a type with no sign, or a
// number of the source.
fn ck_side_out(nd: i64) (r: i64)
{
    let t: i64 = 0
    let v: i64 = 0
    let fa: i64 = 0
    let fb: i64 = 0
    mut r = 0
    mut t = ty_at(nd)
    mut v = ast_val(nd)
    if ty_bits(t) < 64 && ty_is_int(t) == 1 && t != TY_INT {
        mut fa = ck_fits(ast_a(nd), t)
        if v == '%' || v == OP_SHR {
            mut r = 1 - fa
        } else {
            mut fb = ck_fits(ast_b(nd), t)
            if fa + fb < 2 { mut r = 1 }
            if v == '&' {
                if fa == 1 && ck_no_sign(ast_a(nd), t) == 1 { mut r = 0 }
                if fb == 1 && ck_no_sign(ast_b(nd), t) == 1 { mut r = 0 }
            }
        }
    }
}

// 1 when the value nd of the narrow type t is never negative.
fn ck_no_sign(nd: i64, t: i64) (r: i64)
{
    mut r = ty_unsigned(t)
    if r == 0 {
        if ck_const(nd) == 1 {
            if g_ck_cv >= 0 { mut r = 1 }
        }
    }
}

fn ck_change(e: i64, t: i64) (r: i64)
{
    mut r = emit_node(ND_CONV, t, e, 0, 0)
    __mem_store(g_ast_line + r * 8, ast_line(e))
    mut r = ck_set(r, t)
}

// --- names ------------------------------------------------------------------

// What a name of a DFVM function holds: one word, a float, the two words
// of a slice, a vector, or the words of a struct.  Two variables share a
// name only when they hold the same.
fn ck_class(t: i64) (r: i64)
{
    mut r = type_code(t)
    if r == 3 { mut r = 1 }
}

// The variable of this name that can be seen here, -1 when there is none.
fn ck_find(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = -1
    mut i = g_sy_n - 1
    while i >= 0 {
        if __mem_load(g_sy_name + i * 8) == h {
            mut r = i
            mut i = 0
        }
        mut i = i - 1
    }
}

// The name that the variable name of type t has in the DFVM function.
fn ck_slot(name: i64, t: i64) (r: string)
{
    let i: i64 = 0
    let h: i64 = 0
    let c: i64 = 0
    let ok: i64 = 0
    mut h = str_hash(name)
    mut c = ck_class(t)
    mut ok = 1
    if eg_mget(g_ck_globs, h) >= 0 { mut ok = 0 }
    if eg_mget(g_ck_vars, h) >= 0 { mut ok = 0 }
    // a function value is called before a function of its name (ck_call)
    if ty_kind(t) == TYK_FN || t == TY_FN {
        if eg_mget(g_ck_fns, h) >= 0 { mut ok = 0 }
    }
    mut i = 0
    while i < g_sy_n {
        if __mem_load(g_sy_slot + i * 8) == h { mut ok = 0 }
        mut i = i + 1
    }
    mut i = g_ck_slot0
    while i < g_ck_nslot {
        if __mem_load(g_ck_slots + i * 16) == h {
            if __mem_load(g_ck_slots + i * 16 + 8) != c { mut ok = 0 }
        }
        mut i = i + 1
    }
    mut r = h
    if my_str_eq(name, "_") == 1 { mut ok = 1 }
    if ok == 0 {
        mut g_ck_fresh = g_ck_fresh + 1
        mut r = str_join(name, ".v")
        mut r = str_hash(str_join(r, int_text(g_ck_fresh)))
    }
    if g_ck_nslot < 65536 {
        __mem_store(g_ck_slots + g_ck_nslot * 16, r)
        __mem_store(g_ck_slots + g_ck_nslot * 16 + 8, c)
        mut g_ck_nslot = g_ck_nslot + 1
    }
}

// The digits of the number n, which is not negative.
fn int_text(n: i64) (r: string)
{
    let i: i64 = 0
    mut r = malloc(24)
    mut i = 22
    __byte_store(r, i, 48 + n % 10)
    mut n = n / 10
    while n > 0 {
        mut i = i - 1
        __byte_store(r, i, 48 + n % 10)
        mut n = n / 10
    }
    mut r = r + i
}

// Declares a variable (a parameter, a result, a let, ...).
fn ck_declare(name: i64, t: i64, line: i64) (r: i64)
{
    let s: i64 = 0
    // true and false are values, not names
    if bool_literal(name) >= 0 {
        mut r = error_at(line, "a variable needs a name that is not a word of the language (such as in or loop)", name)
    }
    // the name of a constant is its value wherever it stands
    if const_find(name) >= 0 {
        mut r = error_at(line, "there is a constant of this name, and a variable needs another one", name)
    }
    mut s = ck_find(name)
    if s >= 0 && my_str_eq(name, "_") == 0 {
        if s >= g_ck_block {
            mut r = error_at(line, "there is a variable of this name in this block already (mut NAME = VALUE changes it)", name)
        } else {
            // a parameter of a closure may have the name of a variable
            // outside the closure
            if s >= g_ck_frame || g_ck_par == 0 {
                mut r = error_at(line, "there is a variable of this name around this block already (mut NAME = VALUE changes it)", name)
            }
        }
    }
    if g_sy_n >= g_sy_cap {
        mut g_sy_name = grow_table(g_sy_name, g_sy_cap * 8)
        mut g_sy_type = grow_table(g_sy_type, g_sy_cap * 8)
        mut g_sy_slot = grow_table(g_sy_slot, g_sy_cap * 8)
        mut g_sy_rgn = grow_table(g_sy_rgn, g_sy_cap * 8)
        mut g_sy_own = grow_table(g_sy_own, g_sy_cap * 8)
        mut g_sy_fmem = grow_table(g_sy_fmem, g_sy_cap * 8)
        mut g_sy_cap = g_sy_cap * 2
    }
    mut s = g_sy_n
    __mem_store(g_sy_name + s * 8, str_hash(name))
    __mem_store(g_sy_type + s * 8, t)
    __mem_store(g_sy_slot + s * 8, ck_slot(name, t))
    __mem_store(g_sy_rgn + s * 8, g_ck_rgn)
    __mem_store(g_sy_own + s * 8, 0)
    __mem_store(g_sy_fmem + s * 8, 0)
    mut g_sy_n = g_sy_n + 1
    mut r = s
}

// The end of a block: the variables from number n on are gone.
fn ck_close(n: i64) (r: i64)
{
    while g_sy_n > n {
        mut g_sy_n = g_sy_n - 1
        if g_sy_old_n < 65536 {
            __mem_store(g_sy_old + g_sy_old_n * 8, __mem_load(g_sy_name + g_sy_n * 8))
            mut g_sy_old_n = g_sy_old_n + 1
        }
    }
    mut r = 0
}

// 1 when name is a variable of a block of this function that has ended.
fn ck_ended(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = 0
    while i < g_sy_old_n {
        if __mem_load(g_sy_old + i * 8) == h { mut r = 1 }
        mut i = i + 1
    }
}

// The type of the global number g.
fn ck_glob_type(g: i64) (r: i64)
{
    mut r = __mem_load(g_glob_ty + g * 8)
    if r == 0 {
        if __mem_load(g_glob_float + g * 8) == 1 { mut r = TY_F64 }
    }
}

// --- expressions ------------------------------------------------------------

// The expression nd whose value is used: a call must give one.
fn ck_value(nd: i64) (r: i64)
{
    mut r = nd
    if nd > 0 {
        mut r = ck_expr(nd)
        if ty_at(r) == TY_NONE {
            if ast_kind(r) == ND_CALL {
                mut r = error_at(ast_line(nd), "this call gives no value (the function declares no result)", ast_val(nd))
            } else if ast_kind(r) == ND_TRY {
                mut r = error_at(ast_line(nd), "this ? gives no value: the variant Ok of its Result holds none", 0)
            } else {
                mut r = error_at(ast_line(nd), "expected a value", 0)
            }
            mut r = ck_set(nd, TY_ANY)
        }
    }
}

// The expression nd as a value of type t.
// [a, b, c] (node ND_SLICE_LIT): where a type of slice is wanted (a let or a
// parameter of that type, ck_to), the elements are converted to its
// elements' type; else they have the type of the first one, an i64 when it
// is a whole number written as such and an f64 for such a float, and the
// others are converted to it as for a let of that type.  The type of the
// slice goes into val.
let g_ck_lit_elem: i64 = 0
fn ck_slice_lit(nd: i64) (r: i64)
{
    let w: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    mut t = TY_I64
    mut w = ast_a(nd)
    if g_ck_lit_elem > 0 {
        mut t = g_ck_lit_elem
        mut g_ck_lit_elem = 0
    } else if w > 0 {
        mut e = ck_value(ast_a(w))
        mut t = ty_at(e)
        if t == TY_INT { mut t = TY_I64 }
        if t == TY_FLOAT { mut t = TY_F64 }
        mut e = ck_conv(e, t, 0)
        put_a(w, e)
        mut w = ast_b(w)
    }
    while w > 0 {
        mut e = ck_to(ast_a(w), t, 0)
        put_a(w, e)
        mut w = ast_b(w)
    }
    mut r = ty_slice(t)
    put_val(nd, r)
}

fn ck_to(nd: i64, t: i64, name: i64) (r: i64)
{
    mut r = nd
    if nd > 0 {
        // [a, b] where a slice of type t is wanted has its elements
        if ast_kind(nd) == ND_SLICE_LIT && code_is_slice(t) == 1 && ty_at(nd) < 0 {
            mut g_ck_lit_elem = ty_of(t)
        }
        if ty_at(nd) < 0 && ty_is_any(t) == 0 && t != TY_NONE { mut g_ck_want = t }
        mut r = ck_value(nd)
        mut g_ck_want = 0
        mut r = ck_conv(r, t, name)
    }
}

// Finds the type of the expression nd.  Returns nd, or the node that
// takes its place.  public(E), when the program has no function of that
// name, is E, which === Secrets and time === takes for no secret.
fn ck_expr(nd: i64) (r: i64)
{
    let args: i64 = 0
    let want: i64 = 0
    mut want = g_ck_want
    mut g_ck_want = 0
    mut r = 0
    if ast_kind(nd) == ND_CALL && ty_at(nd) < 0 && my_str_eq(ast_val(nd), "public") == 1 && eg_mget(g_ck_fns, str_hash("public")) < 0 && ck_find(ast_val(nd)) < 0 {
        mut args = ast_a(nd)
        if args == 0 {
            mut r = error_at(ast_line(nd), "public takes one value: public(E)", 0)
            mut r = ck_set(nd, TY_ANY)
        } else {
            if ast_b(args) > 0 {
                mut r = error_at(ast_line(nd), "public takes one value: public(E)", 0)
            }
            mut r = ck_value(ast_a(args))
            if g_ct_pub == 0 { mut g_ct_pub = eg_mnew() }
            mut args = eg_mput(g_ct_pub, r, 1)
        }
    } else {
        mut g_ck_want_now = want
        mut r = ck_expr_of(nd)
    }
}

fn ck_expr_of(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let t: i64 = 0
    let want: i64 = 0
    mut want = g_ck_want_now
    mut g_ck_want_now = 0
    mut r = nd
    mut k = ast_kind(nd)
    mut v = ast_val(nd)
    mut a = ast_a(nd)
    mut t = ty_at(nd)
    if t < 0 {
        if k == ND_IDENT {
            // the name of a constant that is declared further down: the
            // parser did not know it (emit_name)
            if ck_find(v) < 0 && const_find(v) >= 0 {
                mut t = const_into(nd, const_find(v))
                mut k = ast_kind(nd)
                mut v = ast_val(nd)
                mut a = ast_a(nd)
            }
        }
        mut t = TY_ANY
        if k == ND_INT {
            mut t = TY_INT
            if a == 1 { mut t = TY_BOOL }
        }
        if k == ND_STR { mut t = TY_STR }
        if k == ND_CONV {
            // a constant with a number type (const_node): its literal as
            // a value of that type
            put_a(nd, ck_value(a))
            mut t = v
        }
        if k == ND_IDENT {
            mut g_ck_want_now = want
            mut t = ck_ident(nd)
        }
        // x.f(ARGS): the call of T.f, as a call (=== Methods ===)
        if k == ND_METHOD {
            if ck_method(nd) == 0 { mut k = ND_CALL }
        }
        if k == ND_CALL {
            mut g_ck_want_now = want
            mut t = ck_call(nd)
            // (a conversion such as i64(x) is a call no longer)
            if g_ck_rgn > 0 && ast_kind(nd) == ND_CALL { mut r = ck_rsend(nd) }
        }
        if k == ND_BINOP { mut t = ck_binop(nd) }
        if k == ND_UNOP { mut t = ck_unop(nd) }
        if k == ND_FIELD { mut t = ck_field(nd) }
        if k == ND_INDEX { mut t = ck_index(nd) }
        if k == ND_DEREF { mut t = ck_deref(nd) }
        if k == ND_ADDR { mut t = ck_addr(nd) }
        if k == ND_MAKE { mut t = ty_make(TYK_PTR, v, str_join("*", ty_name(v))) }
        if k == ND_STRUCT_LIT {
            mut g_ck_want_now = want
            mut t = ck_struct(nd)
        }
        if k == ND_SIZE_OF {
            // __size_of(T) is a number from here on
            put_kind(nd, ND_INT)
            put_val(nd, ty_size(v))
            mut t = TY_INT
        }
        if k == ND_AWAIT { put_a(nd, ck_value(a)) }
        if k == ND_FLOAT { mut t = TY_FLOAT }
        if k == ND_CLOSURE { mut t = ck_closure(nd) }
        if k == ND_MAKE_SLICE {
            put_a(nd, ck_to(a, TY_I64, 0))
            mut t = v
            if ast_b(nd) == 1 { mut r = ck_frame(nd) }
        }
        if k == ND_SLICE_LIT { mut t = ck_slice_lit(nd) }
        if k == ND_VIEW {
            put_a(nd, ck_value(a))
            put_b(nd, ck_to(ast_b(nd), TY_I64, 0))
            mut t = v
        }
        if k == ND_HEAP_COPY { mut t = TY_I64 }
        if k == ND_TRY { mut t = ck_try(nd) }
        if k == ND_HEAP_VALUE {
            // a value of the type v that came as one word
            put_a(nd, ck_value(a))
            mut t = v
        }
        // the word a as a value of the type v (=== Select ===)
        if k == ND_AS {
            put_a(nd, ck_value(a))
            mut t = v
        }
        if k == ND_SUBSLICE {
            put_a(nd, ck_value(a))
            put_b(nd, ck_to(ast_b(nd), TY_I64, 0))
            put_c(nd, ck_to(ast_c(nd), TY_I64, 0))
            mut t = ty_at(ast_a(nd))
            if code_is_slice(t) == 0 && ty_is_any(t) == 0 {
                mut r = error_at(ast_line(nd), "expected a slice, and this is", ty_name(t))
                mut t = TY_ANY
            }
        }
        if k == ND_ASSIGN {
            mut r = ck_stmt(nd)
            mut t = TY_NONE
        }
        mut r = ck_set(nd, t)
        if k == ND_HEAP_VALUE {
            // nothing to do for one word
            if code_is_wide(v) == 0 { mut r = ast_a(nd) }
        }
        if ast_kind(nd) == ND_CALL && g_ck_kern == 0 { mut r = ck_chan_call(nd, t) }
    }
}

// A call nd, which gives a value of the type t, when it sends or receives a
// slice or a struct: those go through a channel as the address of a copy
// on the heap, which the receiver gives back.  __chan_recv becomes the node
// 40 (the value at the address, which is free from then on), a send the
// node ND_SEND_COPY (the copy is given back when the channel does not take it).
fn ck_chan_call(nd: i64, t: i64) (r: i64)
{
    let name: i64 = 0
    let args: i64 = 0
    mut r = nd
    mut name = ast_val(nd)
    mut args = ast_a(nd)
    if code_is_wide(t) == 1 && my_str_eq(name, "__chan_recv") + my_str_eq(name, "__chan_recv_b") > 0 {
        mut r = ck_set(nd, TY_I64)
        mut r = emit_node(ND_HEAP_VALUE, t, nd, 0, 0)
        __mem_store(g_ast_line + r * 8, ast_line(nd))
        mut r = ck_set(r, t)
    }
    if args > 0 && my_str_eq(name, "__chan_send") + my_str_eq(name, "__chan_send_b") > 0 {
        mut args = ast_b(args)
        if args > 0 {
            if ast_kind(ast_a(args)) == ND_HEAP_COPY {
                mut r = emit_node(ND_SEND_COPY, 0, nd, 0, 0)
                __mem_store(g_ast_line + r * 8, ast_line(nd))
                mut r = ck_set(r, TY_I64)
            }
        }
    }
}

// The name at line means nothing here.
fn ck_unknown(name: i64, line: i64, msg: string) (r: i64)
{
    let own: i64 = 0
    if g_ck_new != 0 && g_ck_frame > 0 { mut own = my_str_eq(g_ck_new, name) }
    if g_ck_contract == 1 {
        mut r = error_at(line, "a requires sees the parameters of its function and the globals, not this name", name)
    } else if g_ck_contract == 2 {
        mut r = error_at(line, "an ensures sees the parameters and the results of its function, old(X) and the globals, not this name", name)
    } else if g_ck_contract == 3 {
        mut r = error_at(line, "old(X) is a value of the start of the function: X sees its parameters and the globals, not this name", name)
    } else if own == 1 {
        mut r = error_at(line, "a closure cannot use the variable it is stored in (the variable has no value yet when the closure is made)", name)
    } else if ck_ended(name) == 1 {
        mut r = error_at(line, "this variable was declared in a block that has ended (declare it before the block)", name)
    } else {
        mut r = error_at(line, msg, name)
    }
}

// A name.  Returns its type.
// frame([T], N), the node nd: the value of a let in a kernel fn, with a
// number N for which the slice has at most 4096 bytes.
fn ck_frame(nd: i64) (r: i64)
{
    let n: i64 = 0
    let line: i64 = 0
    mut line = ast_line(nd)
    mut n = ast_a(nd)
    if g_ck_kern == 0 {
        mut r = error_at(line, "frame([T], N) is memory in the frame of a kernel fn; make([T], n) takes memory anywhere", 0)
    } else if g_ck_fm_let != nd {
        mut r = error_at(line, "frame([T], N) is the value of a let: let s: [T] = frame([T], N)", 0)
    } else if ast_kind(n) != ND_INT {
        mut r = error_at(line, "frame([T], N) takes a number N that is written there (or a constant)", 0)
    } else if ast_val(n) < 1 || ast_val(n) * slice_elem_size(type_code(ast_val(nd))) > 4096 {
        mut r = error_at(line, "a slice of frame() has 1 element to 4096 bytes", 0)
    }
    mut g_ck_fm_let = 0
    mut r = 0
}

fn ck_ident(nd: i64) (r: i64)
{
    let name: i64 = 0
    let s: i64 = 0
    let h: i64 = 0
    let g: i64 = 0
    let want: i64 = 0
    mut want = g_ck_want_now
    mut g_ck_want_now = 0
    mut name = ast_val(nd)
    mut h = str_hash(name)
    mut s = ck_find(name)
    mut r = TY_ANY
    if s >= 0 {
        put_name(nd, __mem_load(g_sy_slot + s * 8))
        mut r = __mem_load(g_sy_type + s * 8)
        // a slice of frame() lives in the frame of its kernel fn: it is
        // read and written by its elements and must not go anywhere
        if __mem_load(g_sy_fmem + s * 8) == 1 && g_ck_fm_base == 0 {
            mut g = error_at(ast_line(nd), "a slice of frame() is used as NAME[i] and NAME.len only", name)
        }
    } else {
        mut g = eg_mget(g_ck_vars, h)
        if g >= 0 {
            if g_gn_n > 0 && g_ck_tmpl == 0 {
                mut s = gt_gen_of(3, __mem_load(g_enum_of + g * 8))
                if s >= 0 {
                    mut s = ck_gen_variant(nd, s, g, 0, want)
                    if s >= 0 { mut g = s }
                }
            }
            mut r = ty_enum(__mem_load(g_enum_of + g * 8))
        } else {
        mut g = eg_mget(g_ck_globs, h)
        if g >= 0 {
            mut r = ck_glob_type(g)
            mut s = rp_note(RP_READ, g)
        } else {
        mut g = eg_mget(g_ck_fns, h)
        if g >= 0 {
            mut s = rp_note(RP_CALL, g)
            mut r = TY_FN
            if g > 0 {
                if gn_of_fn(g) >= 0 {
                    mut r = ck_gen_value(nd, g, want)
                } else {
                    mut r = eg_mput(g_ck_taken, g, 1)
                    mut r = ty_make(TYK_FN, g, fn_sig_text(g))
                }
            }
        } else {
            mut r = ck_unknown(name, ast_line(nd), "undefined variable or function")
            mut r = TY_ANY
        }
        }
        }
    }
}

fn ck_binop(nd: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let ta: i64 = 0
    let tb: i64 = 0
    let line: i64 = 0
    let fl: i64 = 0
    let cmp: i64 = 0
    mut line = ast_line(nd)
    mut v = ast_val(nd)
    mut a = ck_value(ast_a(nd))
    mut b = ck_value(ast_b(nd))
    put_a(nd, a)
    put_b(nd, b)
    mut ta = ty_at(a)
    mut tb = ty_at(b)
    if v == '<' || v == '>' || v == OP_EQ || v == OP_NE || v == OP_LE || v == OP_GE { mut cmp = 1 }
    // a value of a type parameter in a template: what its constraints allow
    if g_ck_tmpl == 1 { mut r = ck_tp_binop(line, v, ta, tb) }
    mut r = TY_I64
    if v == OP_AND_AND || v == OP_OR_OR {
        mut r = ck_cond_type(a)
        mut r = ck_cond_type(b)
        mut r = TY_BOOL
    } else if code_is_vec(ta) + code_is_vec(tb) > 0 {
        mut r = ta
        if code_is_vec(tb) == 1 { mut r = tb }
    } else {
        if ty_is_float(ta) + ty_is_float(tb) > 0 { mut fl = 1 }
        if cmp == 1 {
            mut r = ck_compare(line, v, a, b)
            mut r = TY_BOOL
        } else if ty_is_any(ta) == 1 || ty_is_any(tb) == 1 {
            mut r = TY_ANY
            if fl == 1 { mut r = type_join(ta, tb) }
        } else if fl == 1 {
            mut r = type_join(ta, tb)
            if v == '%' || v == '&' || v == '|' || v == '^' || v == OP_SHL || v == OP_SHR {
                mut r = error_at(line, "floats have + - * / and comparisons only", 0)
                mut r = TY_I64
            }
            if ty_is_int(ta) + ty_is_int(tb) + ty_is_float(ta) + ty_is_float(tb) < 2 {
                mut r = ck_mismatch(line, ta, tb, 0)
                mut r = TY_F64
            }
        } else if ty_is_addr(ta) + ty_is_addr(tb) > 0 {
            if v != '+' && v != '-' {
                if ty_is_addr(ta) == 1 { mut r = ck_mismatch(line, TY_I64, ta, 0) } else { mut r = ck_mismatch(line, TY_I64, tb, 0) }
            } else if v == '+' && ty_is_addr(ta) + ty_is_addr(tb) == 2 { mut r = ck_mismatch(line, TY_I64, tb, 0) }
            mut r = TY_I64
        } else if ta == TY_BOOL || tb == TY_BOOL {
            if ta == tb && (v == '&' || v == '|' || v == '^') {
                mut r = TY_BOOL
            } else {
                mut r = ck_mismatch(line, TY_I64, TY_BOOL, 0)
                mut r = TY_I64
            }
        } else if code_is_wide(ta) + code_is_wide(tb) > 0 {
            if ta == tb {
                mut r = error_at(line, "an operator takes numbers, and these are values of the type", ty_name(ta))
            } else {
                mut r = ck_mismatch(line, ta, tb, 0)
            }
            mut r = TY_ANY
        } else {
            // whole numbers: i64, or u64 when one of them is; a type
            // narrower than 64 bits when both sides have it (or one is a
            // number of the source), and for << and >> when the left side
            // has it: the value is cut when it is stored (ck_fits)
            mut r = TY_I64
            if ta == TY_INT && tb == TY_INT { mut r = TY_INT }
            if v == OP_SHL || v == OP_SHR {
                if ty_bits(ta) < 64 && ty_is_int(ta) == 1 && ta != TY_INT { mut r = ta }
            } else {
                if ty_bits(ta) < 64 && ty_is_int(ta) == 1 && ta != TY_INT && (tb == ta || tb == TY_INT) { mut r = ta }
                if ty_bits(tb) < 64 && ty_is_int(tb) == 1 && tb != TY_INT && ta == TY_INT { mut r = tb }
            }
            if v == OP_SHL || v == OP_SHR {
                if ta == TY_U64 { mut r = TY_U64 }
            } else if ta == TY_U64 || tb == TY_U64 {
                if v == '/' || v == '%' { mut r = ck_mixed(line, a, b) }
                mut r = TY_U64
            }
        }
    }
}

// A u64 and a whole number that may be negative: / % and the comparisons
// have no meaning that is right for both.
fn ck_mixed(line: i64, a: i64, b: i64) (r: i64)
{
    let o: i64 = 0
    mut o = a
    if ty_at(a) == TY_U64 { mut o = b }
    if ty_at(a) != TY_U64 || ty_at(b) != TY_U64 {
        if ty_unsigned(ty_at(o)) == 0 {
            if ck_const(o) == 0 {
                mut r = ck_mismatch(line, TY_U64, ty_at(o), 0)
            } else if g_ck_cv < 0 && ast_kind(o) != ND_INT { mut r = ck_mismatch(line, TY_U64, ty_at(o), 0) }
        }
    }
    mut r = 0
}

// The comparison v of a and b.
fn ck_compare(line: i64, v: i64, a: i64, b: i64) (r: i64)
{
    let ta: i64 = 0
    let tb: i64 = 0
    let eq: i64 = 0
    let t: i64 = 0
    let o: i64 = 0
    mut ta = ty_at(a)
    mut tb = ty_at(b)
    if v == OP_EQ || v == OP_NE { mut eq = 1 }
    if ty_is_any(ta) == 0 && ty_is_any(tb) == 0 {
        if ty_is_addr(ta) + ty_is_addr(tb) > 0 {
            if ta == TY_STR && tb == TY_STR {
                if eq == 0 {
                    mut r = error_at(line, "two strings have == and != only; __str_cmp(a, b) gives their order", 0)
                }
            } else {
                mut t = ta
                mut o = b
                if ty_is_addr(ta) == 0 {
                    mut t = tb
                    mut o = a
                }
                if ty_kind(t) == TYK_ENUM {
                    mut r = error_at(line, "the value of an enum is taken apart by match, not compared", 0)
                } else if ty_at(o) == TY_INT {
                    if ck_const(o) == 0 || g_ck_cv != 0 { mut r = ck_mismatch(line, t, ty_at(o), 0) }
                } else {
                    // a string and an i64: contents or addresses?
                    if ta != tb && (t == TY_STR || ty_at(o) != TY_I64) { mut r = ck_mismatch(line, ta, tb, 0) }
                }
            }
        } else if ta == TY_BOOL || tb == TY_BOOL {
            if ta != tb { mut r = ck_mismatch(line, ta, tb, 0) }
        } else if ty_is_int(ta) + ty_is_float(ta) == 0 || ty_is_int(tb) + ty_is_float(tb) == 0 {
            if ty_kind(ta) == TYK_ENUM || ty_kind(tb) == TYK_ENUM {
                mut r = error_at(line, "the value of an enum is taken apart by match, not compared", 0)
            } else if ta == tb {
                mut r = error_at(line, "values of this type are not compared as a whole; compare their fields or elements", ty_name(ta))
            } else {
                mut r = ck_mismatch(line, ta, tb, 0)
            }
        } else if eq == 0 && (ta == TY_U64 || tb == TY_U64) { mut r = ck_mixed(line, a, b) }
    }
    mut r = 0
}

// The type of an operation on two numbers, one of them a float.
fn type_join(ta: i64, tb: i64) (r: i64)
{
    mut r = TY_FLOAT
    if ta == TY_F32 || tb == TY_F32 { mut r = TY_F32 }
    if ta == TY_F64 || tb == TY_F64 { mut r = TY_F64 }
}

// A condition: a bool.
fn ck_cond_type(nd: i64) (r: i64)
{
    let t: i64 = 0
    mut t = ty_at(nd)
    if t != TY_BOOL && ty_is_any(t) == 0 {
        mut r = 0
        if ast_kind(nd) == ND_UNOP { mut r = ast_val(nd) }
        if r == '~' {
            mut r = error_at(ast_line(nd), "! of an integer is the bitwise not and cannot be a condition: compare with == 0, or declare the value as bool", 0)
        } else {
            mut r = ck_mismatch(ast_line(nd), TY_BOOL, t, 0)
        }
    }
    mut r = 0
}

fn ck_cond(nd: i64) (r: i64)
{
    let r2: i64 = 0
    mut r = ck_value(nd)
    mut r2 = ck_cond_type(r)
}

fn ck_unop(nd: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let t: i64 = 0
    let line: i64 = 0
    mut line = ast_line(nd)
    mut v = ast_val(nd)
    mut a = ck_value(ast_a(nd))
    put_a(nd, a)
    mut t = ty_at(a)
    if g_ck_tmpl == 1 {
        if v == '-' { mut r = ck_tp_op(line, t, GK_NUM + GK_ARITH, "-", "Numeric") } else { mut r = ck_tp_op(line, t, 5 + GK_ARITH, "!", "Numeric + Hashable") }
    }
    mut r = t
    if ty_bits(t) < 64 { mut r = TY_I64 }
    if ty_is_any(t) == 0 && code_is_vec(t) == 0 {
        if v == '-' {
            if ty_is_int(t) + ty_is_float(t) == 0 {
                mut r = ck_mismatch(line, TY_I64, t, 0)
                mut r = TY_I64
            }
            if t == TY_U64 { mut r = error_at(line, "a u64 is never negative", 0) mut r = TY_U64 }
        } else if t == TY_BOOL {
            put_val(nd, 33)
            mut r = TY_BOOL
        } else if ty_is_int(t) == 0 {
            mut r = ck_mismatch(line, TY_BOOL, t, 0)
            mut r = TY_I64
        } else {
            put_val(nd, 126)
            mut r = t
            if ty_bits(t) < 64 { mut r = TY_I64 }
        }
    }
}

// e? (node ND_TRY).  e is a Result or an Option: a value of the enum
// Result<T, E> of the prelude, whose variants are Ok and Err, or of
// Option<T>, whose variants are Some and None (a copy of either, or the
// name without types).  When e is Err, or None, the function around
// returns it: its one result is a Result whose Err holds the same type,
// or an Option, and it is no coroutine, kernel fn or main.  The value of
// e? is what Ok, or Some, holds.  The number of the variant Err, or None,
// goes into the node for dfvm_try.
//
// In the template of a generic function, e may be a Result<T, string> of
// its type parameter T, which stays a NAME<...> (=== Generics ===): it
// is taken apart as the template of the enum, and e? is the type in the
// place of what Ok holds; each copy is checked with its own types.  A
// value of no known type, such as a T, is taken for a Result, as values
// were before the Result had types.

let g_try_ok: i64 = 0       // set by ck_try_shape: the variants Ok and
let g_try_fail: i64 = 0     //   Err (Some and None) of the enum
let g_try_args: i64 = 0     // set by ck_try_enum: the types in <...>

// What ? makes of the enum en: 1 a Result, whose variants are Ok and Err
// and no others; 2 an Option, whose variants are Some and None and no
// others; 0 for another enum, and for none (en 0).  The names of
// variants are those of the prelude's enums in every program, so 1 and 2
// are those enums, their copies and the names without types.
fn ck_try_shape(en: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let res: i64 = 0
    let opt: i64 = 0
    let other: i64 = 0
    mut g_try_ok = -1
    mut g_try_fail = -1
    mut r = 0
    while i < g_enum_count && en > 0 {
        if __mem_load(g_enum_of + i * 8) == en {
            mut h = str_hash(__mem_load(g_enum_str + i * 8))
            if h == str_hash("Ok") {
                mut res = res + 1
                mut g_try_ok = i
            } else if h == str_hash("Err") {
                mut res = res + 1
                mut g_try_fail = i
            } else if h == str_hash("Some") {
                mut opt = opt + 1
                mut g_try_ok = i
            } else if h == str_hash("None") {
                mut opt = opt + 1
                mut g_try_fail = i
            } else {
                mut other = 1
            }
        }
        mut i = i + 1
    }
    if other == 0 && res == 2 && opt == 0 { mut r = 1 }
    if other == 0 && opt == 2 && res == 0 { mut r = 2 }
}

// The enum of a value of the type t for ?: that of an enum; for a
// NAME<...> of a type parameter in a template, the template of its
// generic enum, with its types in g_try_args (else 0); 0 for any other
// type.
fn ck_try_enum(t: i64) (r: i64)
{
    let a: i64 = 0
    let g: i64 = 0
    mut r = 0
    mut g_try_args = 0
    if ty_kind(t) == TYK_ENUM {
        mut r = ty_of(t)
    } else {
        mut a = gt_app_of(t)
        if a >= 0 {
            mut g = __mem_load(g_ap_gen + a * 8)
            if g >= 0 {
                if __mem_load(g_gn_kind + g * 8) == 3 {
                    mut r = __mem_load(g_gn_decl + g * 8)
                    mut g_try_args = __mem_load(g_ap_args + a * 8)
                }
            }
        }
    }
}

// 1 when the type t is a Result (ck_try_shape).
fn ck_is_result(t: i64) (r: i64)
{
    mut r = 0
    if ty_kind(t) == TYK_ENUM {
        if ck_try_shape(ty_of(t)) == 1 { mut r = 1 }
    }
}

fn ck_try(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let en: i64 = 0
    let shape: i64 = 0
    let ok: i64 = 0
    let fail: i64 = 0
    let args: i64 = 0
    let ren: i64 = 0
    let rshape: i64 = 0
    let rargs: i64 = 0
    let bad: i64 = 0
    let line: i64 = 0
    let what: string = 0
    let msg: string = 0
    let r2: i64 = 0
    mut line = ast_line(nd)
    mut a = ck_value(ast_a(nd))
    put_a(nd, a)
    mut t = ty_at(a)
    mut en = ck_try_enum(t)
    mut args = g_try_args
    if en == 0 && ty_is_any(t) == 1 { mut en = enum_of_variant("Err" + 0) }
    mut shape = ck_try_shape(en)
    mut ok = g_try_ok
    mut fail = g_try_fail
    mut r = TY_ANY
    if shape == 0 {
        mut r2 = error_at(line, "? takes a Result or an Option (the enums Result<T, E> and Option<T> of the prelude); this is", ty_name(t))
    } else {
        if ty_is_any(t) == 1 && args == 0 && en_words(en) > 1 {
            // one word of no known type cannot be the words of the Result
            mut r2 = error_at(line, "? takes a value whose type is a Result or an Option; give it the type first (let v: Result<i64, string> = ...)", 0)
        }
        if args == 0 { mut t = ty_enum(en) }
        mut what = "the Err"
        if shape == 2 { mut what = "None" }
        // the result of the function: a Result whose Err holds the same,
        // or an Option
        mut ren = ck_try_enum(g_ck_ret)
        mut rargs = g_try_args
        mut rshape = ck_try_shape(ren)
        if rshape != shape {
            mut bad = 1
        } else if shape == 1 && ren != en && args == 0 && rargs == 0 {
            if ck_same_err(g_ck_ret, en, fail) == 0 { mut bad = 1 }
        }
        if g_ck_coro == 1 {
            mut r2 = error_at(line, "? returns from a function, and a coroutine yields its values: take the value apart with match", 0)
        } else if g_ck_kern == 1 {
            mut r2 = error_at(line, "a kernel fn has no ?", 0)
        } else if g_ck_main == 1 {
            mut r2 = error_at(line, "? cannot return from main, whose result is the exit status: take the value apart with match", 0)
        } else if bad == 1 {
            if g_ck_ret == TY_NONE {
                mut msg = str_join(str_join(str_join(str_join("? returns ", what), " as the result of the function, which declares none; give it the result (r: "), ty_name(t)), ")")
            } else if g_ck_ret == TY_ANY {
                mut msg = str_join(str_join("? returns ", what), " as the one result of the function, and this function gives several")
            } else if shape == 2 {
                mut msg = str_join("? returns None as the result of the function, so its result is an Option, not ", ty_name(g_ck_ret))
                if rshape == 1 { mut msg = str_join(msg, "; ok_or(o, e)? gives the Err e in place of None") }
            } else {
                mut msg = str_join(str_join(str_join("? returns the Err as the result of the function, so its result is ", ty_name(t)), ", not "), ty_name(g_ck_ret))
            }
            mut r2 = error_at(line, msg, 0)
        } else {
            mut r2 = ck_rcheck(a, g_ck_floor, line, "this value may be memory of the region around it, which goes back at the end of the region, so ? cannot return it from the function")
        }
        put_val(nd, __mem_load(g_enum_tag + fail * 8))
        mut r = TY_NONE
        if __mem_load(g_enum_has_arg + ok * 8) == 1 { mut r = ck_try_value(en, ok, args) }
    }
}

// The type of what the variant ok of the enum en holds: in a template,
// where en stands for a NAME<...> of type parameters with the types args,
// the type in the place of the enum's own type parameter.
fn ck_try_value(en: i64, ok: i64, args: i64) (r: i64)
{
    let g: i64 = 0
    let i: i64 = 0
    mut r = __mem_load(g_enum_ty + ok * 8)
    if args != 0 && ty_kind(r) == TYK_PARAM {
        mut g = gt_gen_of(3, en)
        if g >= 0 {
            mut i = gn_tp_index(g, ty_of(r))
            if i >= 0 { mut r = __mem_load(args + i * 8) }
        }
    }
}

// 1 when the Err of the Result t holds what the variant err of the enum en
// holds: ? on a Result<i64, string> in a function whose result is a
// Result<f64, string> returns the Err as one of its result (dfvm_try).
fn ck_same_err(t: i64, en: i64, err: i64) (r: i64)
{
    let i: i64 = 0
    let e2: i64 = -1
    let a: i64 = 0
    let b: i64 = 0
    mut r = 0
    if ck_is_result(t) == 1 {
        while i < g_enum_count {
            if __mem_load(g_enum_of + i * 8) == ty_of(t) && str_hash(__mem_load(g_enum_str + i * 8)) == str_hash("Err") { mut e2 = i }
            mut i = i + 1
        }
        if e2 >= 0 && __mem_load(g_enum_has_arg + e2 * 8) == __mem_load(g_enum_has_arg + err * 8) {
            mut a = __mem_load(g_enum_ty + e2 * 8)
            mut b = __mem_load(g_enum_ty + err * 8)
            if a == b || __mem_load(g_enum_has_arg + err * 8) == 0 { mut r = 1 }
            // the template's Err holds one word of no known type
            if ty_is_any(a) + ty_is_any(b) > 0 && type_words(a) == type_words(b) { mut r = 1 }
        }
    }
}

// The number of the field name of the struct number st in the tables of
// fields, -1 when there is none.
fn ck_sf(st: i64, name: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut i = __mem_load(g_st_first + st * 8)
    mut n = i + __mem_load(g_st_n + st * 8)
    mut r = -1
    while i < n {
        if __mem_load(g_sf_field + i * 8) == h { mut r = i }
        mut i = i + 1
    }
}

// x.f: the type of the field f of the struct x, or of the struct at the
// address x; s.len and s.ptr of a slice.
fn ck_field(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let name: i64 = 0
    let i: i64 = 0
    let st: i64 = 0
    let s: string = 0
    mut name = ast_val(nd)
    if ast_kind(ast_a(nd)) == ND_IDENT && my_str_eq(name, "len") == 1 { mut g_ck_fm_base = 1 }
    mut a = ck_value(ast_a(nd))
    mut g_ck_fm_base = 0
    put_a(nd, a)
    mut t = ty_at(a)
    mut r = TY_ANY
    mut st = t
    if ty_kind(t) == TYK_PTR { mut st = ty_of(t) }
    if code_is_slice(t) == 1 {
        mut r = TY_I64
        if my_str_eq(name, "len") + my_str_eq(name, "ptr") == 0 {
            mut r = error_at(ast_line(nd), "a slice has the fields len and ptr only", name)
            mut r = TY_ANY
        }
    } else {
        // p.a of a Pair<A, B> in a generic function: the field of the
        // template
        if gt_open_struct(st) >= 0 {
            mut i = ck_sf(gt_open_struct(st), name)
            if i < 0 {
                mut r = error_at(ast_line(nd), str_join(str_join("the struct ", ty_name(st)), " has no such field"), name)
                mut r = TY_ANY
            } else {
                mut r = __mem_load(g_sf_ty + i * 8)
            }
        } else if ty_kind(st) == TYK_STRUCT {
            mut i = ck_sf(ty_of(st), name)
            if i < 0 {
                mut r = error_at(ast_line(nd), str_join(str_join("the struct ", ty_name(st)), " has no such field"), name)
                mut r = TY_ANY
            } else {
                mut r = __mem_load(g_sf_ty + i * 8)
            }
        } else {
            if ty_is_any(t) == 1 {
                if g_compile_errors == 0 {
                    mut r = error_at(ast_line(nd), "the type of this value is not known here, so it has no fields; declare it, as in x: NAME", name)
                }
            } else {
                mut s = str_join(str_join("a value of type ", ty_name(t)), " has no fields")
                if t == TY_I64 { mut s = str_join(s, " (the address of a struct NAME has the type *NAME)") }
                mut r = error_at(ast_line(nd), s, name)
            }
            mut r = TY_ANY
        }
    }
}

// a[i]: an element of a slice, the value i places behind the address a of
// a value (*T), or the word i of the memory at the address a, an i64.
fn ck_index(nd: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let t: i64 = 0
    if ast_kind(ast_a(nd)) == ND_IDENT { mut g_ck_fm_base = 1 }
    mut a = ck_value(ast_a(nd))
    mut g_ck_fm_base = 0
    mut b = ck_to(ast_b(nd), TY_I64, 0)
    put_a(nd, a)
    put_b(nd, b)
    mut t = ty_at(a)
    mut r = TY_I64
    if code_is_slice(t) == 1 || ty_kind(t) == TYK_PTR {
        mut r = ty_of(t)
        if r == TY_BF16 { mut r = TY_F32 }
    } else {
        if t == TY_STR {
            mut r = error_at(ast_line(nd), "a string has no elements; __byte_load(s, i) gives a byte of it", 0)
        } else {
            // a[i] of an address: the word at a + i * 8
            if t != TY_I64 && ty_is_any(t) == 0 { mut r = error_at(ast_line(nd), "[] takes an element of a slice, or a word at an address (an i64)", 0) }
        }
        mut r = TY_I64
    }
}

// *p: the value at the address p.
fn ck_deref(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    mut a = ck_value(ast_a(nd))
    put_a(nd, a)
    mut t = ty_at(a)
    mut r = TY_ANY
    if ty_kind(t) == TYK_PTR {
        mut r = ty_of(t)
        if r == TY_BF16 { mut r = TY_F32 }
    } else {
        mut r = error_at(ast_line(nd), "* gives the value at an address of the type *T, and this is", ty_name(t))
        mut r = TY_ANY
    }
}

// 1 when the place nd lies in memory, and not in a variable.
fn ck_in_memory(nd: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    mut r = 0
    mut k = ast_kind(nd)
    mut a = ast_a(nd)
    if k == ND_INDEX || k == ND_DEREF { mut r = 1 }
    if k == ND_FIELD {
        if ty_kind(ty_at(a)) == TYK_PTR {
            mut r = 1
        } else if code_is_slice(ty_at(a)) == 0 { mut r = ck_in_memory(a) }
    }
}

// &x: the address of the place x in memory.
fn ck_addr(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let k: i64 = 0
    mut a = ck_value(ast_a(nd))
    put_a(nd, a)
    mut t = ty_at(a)
    mut k = ast_kind(a)
    if ck_in_memory(a) == 0 {
        mut r = error_at(ast_line(nd), "& takes a place in memory: p.x, *p, s[i] (a variable has no address; make(T) makes a T in memory)", 0)
        mut t = TY_ANY
    } else {
        if k == ND_INDEX {
            // the elements as they lie there
            mut a = ty_at(ast_a(a))
            if code_is_slice(a) == 1 { mut t = ty_of(a) }
        }
        if k == ND_FIELD && (ty_bits(t) < 64 || t == TY_F32) {
            mut r = error_at(ast_line(nd), "a field of this type takes a word of 8 bytes in its struct, so it has no address of the type", str_join("*", ty_name(t)))
            mut t = TY_ANY
        }
    }
    mut r = ty_make(TYK_PTR, t, str_join("*", ty_name(t)))
}

// The bytes that a value of the type t takes in memory, as an element of
// a slice and behind an address.
fn ty_size(t: i64) (r: i64)
{
    mut r = type_words(t) * 8
    if t >= TY_I8 && t <= TY_BF16 { mut r = slice_elem_size(TY_SLICE + t) }
}

// The value NAME { FIELD: VALUE, ... } of a struct.  A field that is not
// named is 0.
fn ck_struct(nd: i64) (r: i64)
{
    let w: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    let f: i64 = 0
    let st: i64 = 0
    let i: i64 = 0
    let name: i64 = 0
    let t: i64 = 0
    let g: i64 = 0
    let want: i64 = 0
    mut want = g_ck_want_now
    mut g_ck_want_now = 0
    mut name = ast_val(nd)
    mut r = TY_ANY
    mut st = -1
    while i < g_st_count {
        if __mem_load(g_st_name + i * 8) == name { mut st = i }
        mut i = i + 1
    }
    if st < 0 {
        mut r = error_at(ast_line(nd), "there is no struct of this name", name)
        mut r = TY_ANY
    } else {
        // a generic struct: the copy for the types of its fields
        mut g = -1
        if g_gn_n > 0 { mut g = gt_gen_of(2, st) }
        if g >= 0 {
            mut i = ck_gen_struct(nd, g, st, want)
            if i >= 0 {
                mut st = i
                mut name = __mem_load(g_st_name + st * 8)
                put_name(nd, name)
            }
        }
        mut r = ty_make(TYK_STRUCT, st, name)
    }
    mut w = ast_a(nd)
    while w > 0 {
        mut s = ast_a(w)
        mut f = ast_val(ast_a(s))
        mut t = TY_ANY
        if st >= 0 {
            mut i = ck_sf(st, f)
            if i < 0 {
                mut t = error_at(ast_line(s), str_join(str_join("the struct ", name), " has no such field"), f)
                mut t = TY_ANY
            } else {
                mut t = __mem_load(g_sf_ty + i * 8)
            }
        }
        mut q = ast_a(nd)
        while q != w {
            if my_str_eq(ast_val(ast_a(ast_a(q))), f) == 1 {
                mut i = error_at(ast_line(s), "this field has a value already", f)
            }
            mut q = ast_b(q)
        }
        put_b(s, ck_to(ast_b(s), t, f))
        mut w = ast_b(w)
    }
}

// --- closures and calls -----------------------------------------------------

// Declares the parameters or results of the list p.
fn ck_params(p: i64, line: i64) (r: i64)
{
    let name: i64 = 0
    let t: i64 = 0
    let s: i64 = 0
    mut g_ck_par = 1
    while p > 0 {
        mut name = extract_name(p)
        if name != 0 {
            mut t = extract_type(p)
            // the result of a coroutine is declared stream<T>; a parameter
            // stream<T> is a channel that a coroutine reads
            if ty_kind(t) == TYK_STREAM && g_ck_coro == 1 && g_ck_prets == 1 { mut t = ty_of(t) }
            if ty_kind(t) == TYK_STREAM && g_ck_coro == 0 && g_ck_prets == 0 {
                mut s = error_at(line, "a parameter stream<T> is an edge that a coroutine reads, so it stands in a coroutine (coro) or a graph; a function takes chan<T>", name)
            }
            mut s = ck_declare(name, t, line)
            mut r = put_name(ast_a(p), __mem_load(g_sy_slot + s * 8))
        }
        mut p = extract_next(p)
    }
    mut g_ck_par = 0
    mut r = 0
}

// The type of the one result of the list rets.
fn ck_ret_type(rets: i64) (r: i64)
{
    mut r = TY_NONE
    if rets > 0 {
        mut r = extract_type(rets)
        if ty_kind(r) == TYK_STREAM { mut r = ty_of(r) }
        if extract_next(rets) > 0 { mut r = TY_ANY }
    }
}

// The last statement of body when its value is the result named name.
fn ck_last_value(body: i64, rets: i64) (r: i64)
{
    let last: i64 = 0
    mut r = 0
    if rets > 0 && body > 0 {
        mut last = find_last_stmt(body)
        if extract_name(rets) != 0 && last > 0 && extract_next(rets) == 0 {
            if dfvm_value_stmt(ast_kind(last)) == 1 { mut r = last }
        }
    }
}

fn ck_closure(nd: i64) (r: i64)
{
    let s_frame: i64 = 0
    let s_block: i64 = 0
    let s_slot0: i64 = 0
    let s_nslot: i64 = 0
    let rets: i64 = 0
    let s_ret: i64 = 0
    let s_coro: i64 = 0
    let s_last: i64 = 0
    let s_hoist: i64 = 0
    let s_hslot: string = 0
    let s_res: i64 = 0
    let s_put: i64 = 0
    let s_floor: i64 = 0
    let s_main: i64 = 0
    let base: i64 = 0
    let extra: i64 = 0
    let body: i64 = 0
    let q: i64 = 0
    let id: i64 = 0
    let s: i64 = 0
    let line: i64 = 0
    mut line = ast_line(nd)
    mut extra = ast_c(nd)
    mut body = ast_b(nd)
    // the variables it takes over, by the names they have here
    mut q = ast_b(extra)
    while q > 0 {
        mut id = ast_a(q)
        mut s = ck_find(ast_val(id))
        if s >= 0 {
            put_name(id, __mem_load(g_sy_slot + s * 8))
        } else {
            put_name(id, "")
        }
        mut q = ast_b(q)
    }
    mut s_frame = g_ck_frame
    mut s_block = g_ck_block
    mut s_slot0 = g_ck_slot0
    mut s_nslot = g_ck_nslot
    mut s_ret = g_ck_ret
    mut s_coro = g_ck_coro
    mut s_last = g_ck_last
    mut s_hoist = g_ck_hoist
    mut s_hslot = g_ck_hslot
    mut s_res = g_ck_res
    mut s_put = g_ck_put
    mut s_floor = g_ck_floor
    mut s_main = g_ck_main
    mut g_ck_main = 0
    mut g_ck_floor = g_ck_rgn
    mut base = g_sy_n
    mut g_ck_frame = g_sy_n
    mut g_ck_block = g_sy_n
    mut g_ck_slot0 = g_ck_nslot
    mut g_ck_coro = 0
    mut g_ck_hoist = -1
    mut rets = ast_a(extra)
    mut g_ck_ret = ck_ret_type(rets)
    mut g_ck_last = 0
    mut g_ck_put = 0
    mut g_ck_res = -1
    let s_owner: i64 = 0
    let s_guard: string = 0
    mut s_owner = g_rp_owner
    mut g_rp_owner = nd
    // a closure may run anywhere: the ifs around it say nothing of it
    mut s_guard = g_nd_guard
    mut g_nd_guard = 0
    mut r = ck_params(ast_a(nd), line)
    mut s = g_sy_n
    mut g_ck_prets = 1
    mut r = ck_params(rets, line)
    mut g_ck_prets = 0
    if g_sy_n == s + 1 { mut g_ck_res = s }
    if ast_val(extra) == 1 {
        mut g_ck_last = ck_last_value(body, rets)
        if body > 0 { put_b(nd, ck_stmt(body)) }
        // for dfvm_closure_block: the statement whose value is the result
        put_c(extra, g_ck_last)
        mut r = ck_set(extra, g_ck_ret)
    } else if body > 0 {
        mut body = ck_expr(body)
        put_b(nd, body)
        mut r = ck_set(extra, ty_of_value(ty_at(body)))
    }
    mut r = ck_close(base)
    mut g_rp_owner = s_owner
    mut g_nd_guard = s_guard
    mut g_ck_frame = s_frame
    mut g_ck_block = s_block
    mut g_ck_slot0 = s_slot0
    mut g_ck_nslot = s_nslot
    mut g_ck_ret = s_ret
    mut g_ck_coro = s_coro
    mut g_ck_last = s_last
    mut g_ck_hoist = s_hoist
    mut g_ck_hslot = s_hslot
    mut g_ck_res = s_res
    mut g_ck_put = s_put
    mut g_ck_floor = s_floor
    mut g_ck_main = s_main
    mut r = ty_make(TYK_FN, nd, fn_sig_text(nd))
}

// 1 while the arguments of the call of a function value are next: each
// goes as a word of the type of its parameter (ck_word).
let g_ck_words: i64 = 0

// The arguments in the list args for the parameters params of fname; when
// params is -1, for anything.
fn ck_args(args: i64, params: i64, fname: i64, line: i64) (r: i64)
{
    let p: i64 = 0
    let n: i64 = 0
    let np: i64 = 0
    let t: i64 = 0
    let words: i64 = 0
    mut p = params
    mut words = g_ck_words
    mut g_ck_words = 0
    while args > 0 {
        mut t = TY_ANY
        if params >= 0 {
            if p > 0 {
                mut t = extract_type(p)
                mut np = np + 1
                mut p = extract_next(p)
            }
        }
        if words == 1 {
            put_a(args, ck_word(ck_value(ast_a(args)), t, fname))
        } else {
            put_a(args, ck_to(ast_a(args), t, fname))
        }
        mut n = n + 1
        mut args = ast_b(args)
    }
    if params >= 0 {
        while p > 0 {
            mut np = np + 1
            mut p = extract_next(p)
        }
        if n != np { mut r = error_at(line, "wrong number of arguments", fname) }
    }
    mut r = n
}

// The builtins of channels, coroutines, schedulers, waiting, parallel
// loops, atomic memory, the square root and strings have names without __
// for programs (the values of channels have many types, and the strings
// that str_cat makes in a region come from its arena, so a library cannot
// wrap them): the call nd of
// such a name becomes one of the builtin, whose name is the result (0 for
// any other name).  io_wait_read(fd) and io_wait_write(fd) are
// __io_wait(fd, 1) and __io_wait(fd, 4); io_wait_read_until(fd, t) is
// __io_wait_until(fd, 1, t), and io_wait_read_for(fd, ms) is
// __io_wait_until(fd, 1, __clock_ns() + ms * 1000000) (write: 4).  A
// function of the program of the same name comes first.
fn ck_public_name(nd: i64, name: i64, args: i64) (r: i64)
{
    let ev: i64 = 0
    let w: i64 = 0
    let until: i64 = 0
    let second: i64 = 0
    let t: i64 = 0
    mut r = 0
    if my_str_eq(name, "chan_new") == 1 { mut r = "__chan_create" + 0 }
    if my_str_eq(name, "chan_send") == 1 { mut r = "__chan_send_b" + 0 }
    if my_str_eq(name, "chan_recv") == 1 { mut r = "__chan_recv_b" + 0 }
    if my_str_eq(name, "chan_try_send") == 1 { mut r = "__chan_send" + 0 }
    if my_str_eq(name, "chan_try_recv") == 1 {
        mut r = "__chan_recv" + 0
        mut w = rp_note(RP_CHANCE, name)
    }
    if my_str_eq(name, "chan_close") == 1 { mut r = "__chan_close" + 0 }
    if my_str_eq(name, "chan_free") == 1 { mut r = "__chan_free" + 0 }
    if my_str_eq(name, "chan_len") == 1 { mut r = "__chan_len" + 0 }
    if my_str_eq(name, "coro_new") == 1 { mut r = "__coro_create" + 0 }
    if my_str_eq(name, "coro_resume") == 1 { mut r = "__coro_resume" + 0 }
    if my_str_eq(name, "coro_done") == 1 { mut r = "__coro_done" + 0 }
    if my_str_eq(name, "coro_self") == 1 { mut r = "__coro_self" + 0 }
    if my_str_eq(name, "coro_port") == 1 { mut r = "__coro_port" + 0 }
    if my_str_eq(name, "sched_new") == 1 { mut r = "__sched_create" + 0 }
    if my_str_eq(name, "sched_spawn") == 1 { mut r = "__sched_spawn" + 0 }
    if my_str_eq(name, "sched_workers") == 1 { mut r = "__sched_set_workers" + 0 }
    if my_str_eq(name, "sched_run") == 1 { mut r = "__sched_run" + 0 }
    if my_str_eq(name, "par_for") == 1 { mut r = "__par_for" + 0 }
    if my_str_eq(name, "par_workers") == 1 { mut r = "__par_workers" + 0 }
    if my_str_eq(name, "par_set_workers") == 1 { mut r = "__par_set_workers" + 0 }
    if my_str_eq(name, "atomic_load") == 1 { mut r = "__atomic_load" + 0 }
    if my_str_eq(name, "atomic_store") == 1 { mut r = "__atomic_store" + 0 }
    if my_str_eq(name, "atomic_add") == 1 { mut r = "__atomic_add" + 0 }
    if my_str_eq(name, "atomic_swap") == 1 { mut r = "__atomic_swap" + 0 }
    if my_str_eq(name, "atomic_cas") == 1 { mut r = "__atomic_cas" + 0 }
    if my_str_eq(name, "fence") == 1 { mut r = "__fence" + 0 }
    if my_str_eq(name, "sqrt") == 1 { mut r = "__fsqrt" + 0 }
    if my_str_eq(name, "str_len") == 1 { mut r = "__str_len" + 0 }
    if my_str_eq(name, "str_cmp") == 1 { mut r = "__str_cmp" + 0 }
    if my_str_eq(name, "str_at") == 1 { mut r = "__str_at" + 0 }
    if my_str_eq(name, "str_cat") == 1 { mut r = "__str_cat" + 0 }
    if my_str_eq(name, "str_of_int") == 1 { mut r = "__str_fmt_int" + 0 }
    if my_str_eq(name, "str_of_u64") == 1 { mut r = "__str_fmt_u64" + 0 }
    if my_str_eq(name, "str_of_f64") == 1 { mut r = "__str_fmt_f64" + 0 }
    if my_str_eq(name, "str_of_f32") == 1 { mut r = "__str_fmt_f32" + 0 }
    if my_str_eq(name, "hash") == 1 { mut r = "__hash" + 0 }
    if my_str_eq(name, "popcount") == 1 { mut r = "__popcount" + 0 }
    if my_str_eq(name, "clz") == 1 { mut r = "__clz" + 0 }
    if my_str_eq(name, "ctz") == 1 { mut r = "__ctz" + 0 }
    if my_str_eq(name, "prefetch") == 1 { mut r = "__prefetch" + 0 }
    if my_str_eq(name, "region_arena") == 1 { mut r = "__region_arena" + 0 }
    if my_str_eq(name, "io_wait_read") == 1 { mut ev = 1 }
    if my_str_eq(name, "io_wait_write") == 1 { mut ev = 4 }
    if my_str_eq(name, "io_wait_read_until") == 1 { mut until = 1 }
    if my_str_eq(name, "io_wait_write_until") == 1 { mut until = 4 }
    if my_str_eq(name, "io_wait_read_for") == 1 { mut until = -1 }
    if my_str_eq(name, "io_wait_write_for") == 1 { mut until = -4 }
    if until != 0 {
        mut r = "__io_wait_until" + 0
        // fd, then the events, then the time: as it is, or from now and
        // the milliseconds
        if args > 0 {
            mut second = ast_b(args)
            if second > 0 && ast_b(second) == 0 {
                mut t = ast_a(second)
                if until < 0 {
                    mut t = emit_binop('+', emit_call("__clock_ns", 0), emit_binop('*', t, emit_int(1000000)))
                    mut until = 0 - until
                }
                mut w = emit_stmtlist(emit_int(until), emit_stmtlist(t, 0))
                put_b(args, w)
            }
        }
    }
    if ev > 0 {
        mut r = "__io_wait" + 0
        if args > 0 {
            if ast_b(args) == 0 {
                mut w = emit_stmtlist(emit_int(ev), 0)
                put_b(args, w)
            }
        }
    }
    if r != 0 { put_name(nd, r) }
}

// A call of a builtin __NAME written in a program: a warning, once, since
// programs use the libraries and the names without __ (builtins.md, "For
// programs").  The libraries, the compiler and the daemon (a path with
// lib/, selfhost/ or dfvm/ in it) call builtins, and so does __size_of.
fn builtin_warn(name: i64, line: i64) (r: i64)
{
    let path: string = 0
    let low: i64 = 0
    mut r = 0
    mut path = __mem_load(g_files + g_cur_file * 8)
    if g_cur_file >= g_file_n { mut low = 1 }
    if low == 0 {
        if path_has(path, "lib/") + path_has(path, "selfhost/") + path_has(path, "dfvm/") > 0 { mut low = 1 }
    }
    if my_str_eq(name, "__size_of") == 1 { mut low = 1 }
    if g_prelude_on > 0 || g_test_runner == 1 || g_fm_on == 1 { mut low = 1 }
    // a copy of a generic function or type is read again where it is
    // made, but the text is that of its declaration, warned about once
    if g_gx_on == 1 { mut low = 1 }
    if low == 0 {
        mut g_bi_warned = 1
        mut r = warn_at(line, "a program does not call builtins itself, but the libraries and the names without __ (docs/guide/builtins.md, \"For programs\"); this one is", name)
    }
}

// 1 when the text t is part of s.
fn path_has(s: string, t: string) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    mut r = 0
    while __byte_load(s, i) != 0 && r == 0 {
        mut j = 0
        while __byte_load(t, j) != 0 && __byte_load(s, i + j) == __byte_load(t, j) {
            mut j = j + 1
        }
        if __byte_load(t, j) == 0 { mut r = 1 }
        mut i = i + 1
    }
}

fn ck_call(nd: i64) (r: i64)
{
    let name: i64 = 0
    let args: i64 = 0
    let line: i64 = 0
    let s: i64 = 0
    let f: i64 = 0
    let h: i64 = 0
    let g: i64 = 0
    let t: i64 = 0
    let done: i64 = 0
    let want: i64 = 0
    mut want = g_ck_want_now
    mut g_ck_want_now = 0
    mut name = ast_val(nd)
    mut args = ast_a(nd)
    mut line = ast_line(nd)
    mut h = str_hash(name)
    mut r = TY_ANY
    if g_ck_kern == 1 {
        mut r = ck_kcall(nd, name, args)
        if r >= 0 { mut done = 1 } else { mut r = TY_ANY }
    }
    if done == 0 {
        mut s = ck_find(name)
        mut f = eg_mget(g_ck_fns, h)
        // format, buf_format, and print of a format: calls of the
        // functions of the format text (=== Formatting ===)
        if s < 0 && f < 0 {
            mut g = fm_call(nd, name, args)
            if g == 2 {
                mut done = 1
                mut r = g_fm_type
            } else if g == 1 {
                mut name = ast_val(nd)
                mut args = ast_a(nd)
                mut h = str_hash(name)
                mut f = eg_mget(g_ck_fns, h)
            }
        }
        // a name of a builtin for programs: chan_send is __chan_send_b
        if s < 0 && f < 0 && done == 0 {
            mut g = ck_public_name(nd, name, args)
            if g != 0 {
                mut name = g
                mut h = str_hash(name)
            }
        }
        // a function value in a variable, also when a function has its
        // name (the variable is called, as a variable of the name hides
        // the function in the expressions of its scope)
        if s >= 0 {
            mut t = __mem_load(g_sy_type + s * 8)
            if f >= 0 && ty_kind(t) != TYK_FN && t != TY_FN { mut s = -1 }
        }
        if s >= 0 {
            mut done = 1
            mut t = __mem_load(g_sy_type + s * 8)
            put_name(nd, __mem_load(g_sy_slot + s * 8))
            if ty_kind(t) == TYK_FN {
                mut g_ck_words = 1
                mut r = ck_call_node(ty_of(t), args, name, line)
            } else {
                if ty_is_any(t) == 0 && t != TY_FN {
                    mut r = error_at(line, str_join(str_join("this is a variable of the type ", ty_name(t)), ", not a function; a function value has a function type, such as fn(i64) (i64)"), name)
                }
                mut r = ck_args(args, -1, name, line)
                mut r = TY_ANY
            }
        }
    }
    if done == 0 && f >= 0 {
        mut done = 1
        mut g = rp_note(RP_CALL, f)
        if f > 0 {
            if gn_of_fn(f) >= 0 {
                mut r = ck_gen_call(nd, f, args, name, line, want)
            } else {
                if f < g_ck_ncall_cap { __mem_store(g_ck_ncall + f * 8, __mem_load(g_ck_ncall + f * 8) + 1) }
                mut r = ck_call_node(f, args, gp_ck_name(name), line)
            }
        } else {
            mut r = ck_call_route(args, name, line)
        }
    }
    if done == 0 {
        mut t = ty_basic(name)
        // T(x) of a type parameter T, in a generic function
        if t == 0 {
            mut t = ck_tparam(name)
            if t > 0 { mut s = ck_tp_op(line, t, GK_NUM + GK_ARITH, "T(x), which converts a number", "Numeric") }
        }
        if t > 0 && code_is_vec(t) == 0 {
            mut done = 1
            mut r = ck_call_type(nd, t, args, line)
        }
    }
    if done == 0 {
        mut g = eg_mget(g_ck_vars, h)
        if g >= 0 {
            mut done = 1
            // a variant of a generic enum: the one of the copy for the
            // type of its value (in a template: its constraints)
            if g_gn_n > 0 {
                mut t = gt_gen_of(3, __mem_load(g_enum_of + g * 8))
                if t >= 0 {
                    mut t = ck_gen_variant(nd, t, g, args, want)
                    if t >= 0 { mut g = t }
                }
            }
            // several values: one of the struct of the variant
            // (=== Patterns ===)
            if args > 0 && pt_nv(g) > 1 { mut args = pt_tuple_args(nd, g, args, line) }
            if args > 0 {
                put_a(args, ck_to(ast_a(args), __mem_load(g_enum_ty + g * 8), name))
                if ast_b(args) > 0 { mut r = error_at(line, "this variant holds one value", name) }
                if __mem_load(g_enum_has_arg + g * 8) == 0 { mut r = error_at(line, "this variant holds no value", name) }
            } else if __mem_load(g_enum_has_arg + g * 8) == 1 { mut r = error_at(line, "this variant holds a value: NAME(VALUE)", name) }
            mut r = ty_enum(__mem_load(g_enum_of + g * 8))
        }
    }
    if done == 0 {
        // coro_new(F, ...) of a generic coroutine F: its copy for the
        // types of the arguments
        if my_str_eq(name, "__coro_create") + my_str_eq(name, "__call_fn") > 0 { mut r = ck_gen_fn_arg(args, line) }
        mut r = ck_args(args, -1, name, line)
        mut r = TY_ANY
        if my_str_eq(name, "__hash") == 1 {
            mut r = ck_hash(nd, args, line)
        } else if my_str_eq(name, "__region_arena") == 1 {
            mut r = ck_region_arena(args, line)
        } else if __byte_load(name, 0) == '_' && __byte_load(name, 1) == '_' {
            mut r = rp_builtin(name)
            mut r = ck_builtin_args(name, args)
            // a number of one system (=== Hosts that a node needs ===)
            if my_str_eq(name, "__syscall") == 1 { mut r = nd_syscall(args, line) }
            mut r = ck_builtin(name, args)
        } else {
            if my_str_eq(name, "free") == 1 { mut r = ck_free(nd, args, line) }
            if my_str_eq(name, "os_args") == 1 { mut r = ck_os_args(nd, args, line) }
            // T::f of a struct or an enum T without such a function
            mut s = im_unknown(name, line)
            if my_str_eq(name, "old") == 1 {
                mut s = error_at(line, "old(X) stands in an ensures only, where it is the value X had when the function started", 0)
            }
            if my_str_eq(name, "assert") == 1 {
                mut s = error_at(line, "assert(E) is a statement of its own, and gives no value", 0)
            }
            if dfvm_is_print_name(name) > 0 {
                mut r = TY_NONE
                if args > 0 { mut t = ty_at(ast_a(args)) }
                if g_ck_tmpl == 1 { mut s = ck_tp_op(line, t, GK_EQ, "print and println", "Display") }
                if t == TY_MSG || ty_kind(t) >= TYK_STRUCT && ty_kind(t) <= TYK_FN {
                    mut s = error_at(line, str_join(name, str_join(" writes numbers and strings, and this is ", ty_name(t))), 0)
                }
            }
        }
    }
    if g_gp_pcks > 0 {
        if my_str_eq(name, "graph_part") == 1 || my_str_eq(name, "graph_part3") == 1 || my_str_eq(name, "graph_order") == 1 || my_str_eq(name, "graph_chain_put") == 1 { mut s = gp_ck_part(nd) }
    }
}

// free(p): gives the memory of make(T) back, whose address p of type *T is.
// The call becomes one of the builtin heap_free with the size of a T.
// free(s) gives back the slice s that make([T], n) gave, whole: the call
// becomes one of __free_slice, which dfvm_mem_call writes as the builtin
// release with the bytes that make took.
fn ck_free(nd: i64, args: i64, line: i64) (r: i64)
{
    let t: i64 = 0
    let n: i64 = 0
    mut r = TY_I64
    if args > 0 {
        mut t = ty_at(ast_a(args))
        if ast_b(args) > 0 { mut args = 0 }
    }
    if args > 0 && g_ck_rgn > 0 {
        mut n = ck_rcheck(ast_a(args), 0, line, "free cannot give back what may be memory of a region: it goes back at the end of the region")
    }
    if args == 0 {
        mut r = error_at(line, "free takes one address, which make(T) gave, or one slice, which make([T], n) gave", 0)
        mut r = TY_I64
    } else if ty_kind(t) == TYK_PTR {
        mut n = ck_expr(emit_int(type_words(ty_of(t)) * 8))
        put_b(args, emit_stmtlist(n, 0))
        put_name(nd, "__heap_free")
    } else if code_is_slice(t) == 1 {
        put_name(nd, "__free_slice")
    } else {
        mut r = error_at(line, "free takes the address that make(T) gave (*T) or the slice that make([T], n) gave, and this is", ty_name(t))
        mut r = TY_I64
    }
}

// os_args(): the arguments of the program, the slice that main takes as
// args: [string].  The call becomes one of __os_args, whose two words
// main keeps in the globals os.argv and os.argc (dfvm_main_args).
fn ck_os_args(nd: i64, args: i64, line: i64) (r: i64)
{
    if args > 0 { mut r = error_at(line, "os_args() takes nothing and gives the arguments of the program, a [string]", 0) }
    put_name(nd, "__os_args")
    mut g_ck_args = 1
    mut r = ty_slice(TY_STR)
}

// __hash(x), hash(x) in a program: a u64 that equal values share, of a
// whole number, a bool or a string, the types of Hashable.  Of a string
// the call becomes one of the builtin __hash_str, which hashes its bytes;
// dfvm_hash writes the others.  In a template, x may be a value of a type
// parameter that is Hashable.
fn ck_hash(nd: i64, args: i64, line: i64) (r: i64)
{
    let t: i64 = 0
    let e: i64 = 0
    mut r = TY_U64
    if args == 0 {
        mut e = error_at(line, "hash(x) takes one value: a whole number, a bool or a string", 0)
    } else if ast_b(args) > 0 {
        mut e = error_at(line, "hash(x) takes one value: a whole number, a bool or a string", 0)
    } else {
        mut t = ty_at(ast_a(args))
        if ty_kind(t) == TYK_PARAM {
            if g_ck_tmpl == 1 { mut e = ck_tp_op(line, t, GK_HASH, "a hash (hash(x))", "Hashable") }
        } else if t == TY_STR {
            put_name(nd, "__hash_str")
        } else if ty_is_int(t) == 0 && t != TY_BOOL && ty_is_any(t) == 0 {
            mut e = error_at(line, "hash(x) is of a whole number, a bool or a string (Hashable), and this is", ty_name(t))
        }
    }
}

// region_arena(): the arena of the innermost region block around the call,
// for a library that takes its memory from there (__arena_take), as make
// does in the block.  The type *u8 holds an address, so the region check
// keeps what is made of it in the block (ck_rof_call).  A closure has no
// region of its own, as its make takes the heap.
fn ck_region_arena(args: i64, line: i64) (r: i64)
{
    let e: i64 = 0
    if args > 0 { mut e = error_at(line, "region_arena() takes nothing and gives the arena of the region block around it", 0) }
    if g_ck_rgn <= g_ck_floor {
        mut e = error_at(line, "region_arena() stands in a region { } block, whose arena it gives (a closure in the block has none)", 0)
    }
    mut r = ty_make(TYK_PTR, TY_U8, "*u8")
}

// A call of the route name: it takes the value that its handlers take, and
// gives what they give.
fn ck_call_route(args: i64, name: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    while i < g_route_count {
        if my_str_eq(__mem_load(g_route_state + i * 40 + 32), name) == 1 { mut t = ck_route_type(i, 0) }
        mut i = i + 1
    }
    if ck_args(args, -1, name, line) != 1 {
        mut r = error_at(line, "a route takes one value", name)
    } else {
        put_a(args, ck_conv(ast_a(args), t, name))
    }
    mut r = TY_I64
}

// T(x): the value x as one of type t.  The call nd becomes a node of
// ND_CONV.  Returns t.
fn ck_call_type(nd: i64, t: i64, args: i64, line: i64) (r: i64)
{
    let a: i64 = 0
    let f: i64 = 0
    let ok: i64 = 0
    if ck_args(args, -1, 0, line) != 1 {
        mut r = error_at(line, "TYPE(x) takes one value and gives it as a value of that type", ty_name(t))
        mut a = emit_int(0)
        mut f = ck_set(a, TY_INT)
    } else {
        mut a = ast_a(args)
        mut f = ty_at(a)
        if t == f || ty_is_any(f) == 1 || ty_is_any(t) == 1 { mut ok = 1 }
        if ty_is_int(t) == 1 && ty_is_int(f) + ty_is_float(f) + ty_is_addr(f) > 0 { mut ok = 1 }
        if ty_is_int(t) == 1 && f == TY_BOOL { mut ok = 1 }
        if ty_is_float(t) == 1 && ty_is_int(f) + ty_is_float(f) > 0 { mut ok = 1 }
        if ty_is_addr(t) == 1 && (ty_is_int(f) == 1 || ty_is_addr(f) == 1) { mut ok = 1 }
        if t == TY_BOOL && ok == 0 && ty_is_int(f) == 1 {
            mut r = error_at(line, "a bool of a number is a comparison: write x != 0", 0)
            mut ok = 1
        }
        if ok == 0 { mut r = ck_mismatch(line, t, f, 0) }
    }
    put_kind(nd, ND_CONV)
    put_val(nd, t)
    put_a(nd, a)
    mut r = t
}

// A call of the function or closure of the node f.
fn ck_call_node(f: i64, args: i64, name: i64, line: i64) (r: i64)
{
    if ast_kind(f) == ND_CLOSURE {
        mut r = ck_args(args, ast_a(f), name, line)
        mut r = ty_at(ast_c(f))
        if r < 0 { mut r = TY_ANY }
    } else {
        mut r = ck_args(args, ast_a(f), name, line)
        mut r = ck_ret_type(ast_b(f))
    }
}

// The arguments of a builtin whose types are known: strings, and the value
// that goes into a channel.
fn ck_builtin_args(name: i64, args: i64) (r: i64)
{
    let n: i64 = 0
    let t: i64 = 0
    let next: i64 = 0
    if args > 0 { mut next = ast_b(args) }
    if my_str_eq(name, "__str_len") + my_str_eq(name, "__str_at") > 0 { mut n = 1 }
    if my_str_eq(name, "__str_cat") + my_str_eq(name, "__str_eq") + my_str_eq(name, "__str_cmp") > 0 { mut n = 2 }
    while n > 0 && args > 0 {
        put_a(args, ck_conv(ast_a(args), TY_STR, name))
        mut args = ast_b(args)
        mut n = n - 1
    }
    if next > 0 && my_str_eq(name, "__chan_send") + my_str_eq(name, "__chan_send_b") > 0 {
        mut t = ty_at(ast_a(args))
        if ty_kind(t) == TYK_CHAN {
            // the first values of an edge of a graph (gp_write_first)
            mut n = ast_a(args)
            if ast_kind(n) == ND_IDENT {
                if uri_starts_with(ast_val(n), "graph.f") == 1 { mut name = "a first value of the edge" + 0 }
            }
            mut n = 0
            put_a(next, ck_item(ast_a(next), ty_of(t), name))
        }
    }
    // a parameter stream<T> is an edge that the coroutine reads
    if args > 0 {
        if ty_kind(ty_at(ast_a(args))) == TYK_STREAM {
            mut n = my_str_eq(name, "__chan_send") + my_str_eq(name, "__chan_send_b") + my_str_eq(name, "__chan_send_n")
            mut n = n + my_str_eq(name, "__chan_close") + my_str_eq(name, "__chan_free")
            if n > 0 {
                mut r = error_at(ast_line(args), "a stream<T> parameter is an edge that the coroutine reads: it does not send to it or close it (a chan<T> parameter may)", 0)
            }
            mut n = 0
        }
    }
    // the arguments for the parameters of the function
    if args > 0 && my_str_eq(name, "__coro_create") + my_str_eq(name, "__call_fn") > 0 {
        mut t = ty_at(ast_a(args))
        if ty_kind(t) == TYK_FN {
            mut t = ast_a(ty_of(t))
            while next > 0 && t > 0 {
                put_a(next, ck_word(ast_a(next), extract_type(t), name))
                mut t = extract_next(t)
                mut next = ast_b(next)
            }
            if next > 0 || t > 0 { mut r = error_at(ast_line(args), "wrong number of arguments for the function", name) }
        }
        mut next = 0
    }
    // yield PORT <- VALUE: the port is the number of a result
    if next > 0 && g_ck_rets > 0 && my_str_eq(name, "__yield_to") == 1 {
        if ck_const(ast_a(args)) == 1 {
            mut n = g_ck_cv
            mut t = g_ck_rets
            while n > 0 && t > 0 {
                mut t = extract_next(t)
                mut n = n - 1
            }
            if t > 0 {
                mut t = extract_type(t)
                if ty_kind(t) == TYK_STREAM { mut t = ty_of(t) }
                put_a(next, ck_item(ast_a(next), t, 0))
            }
        }
    }
    mut r = 0
}

// The type that the builtin name gives.
fn ck_builtin(name: i64, args: i64) (r: i64)
{
    let f: i64 = 0
    let a0: i64 = 0
    mut f = bi_type(name)
    mut r = TY_I64
    if f == 1 { mut r = TY_F64 }
    if f == 2 { mut r = TY_F32 }
    if args > 0 { mut a0 = ast_a(args) }
    if my_str_eq(name, "__str_cat") == 1 { mut r = TY_STR }
    if my_str_eq(name, "__str_fmt_int") == 1 { mut r = TY_STR }
    if my_str_eq(name, "__str_fmt_u64") == 1 { mut r = TY_STR }
    if my_str_eq(name, "__target_has") == 1 { mut r = TY_STR }
    if my_str_eq(name, "__str_fmt_f64") + my_str_eq(name, "__str_fmt_f32") > 0 { mut r = TY_STR }
    if my_str_eq(name, "__chan_recv") + my_str_eq(name, "__chan_recv_b") > 0 {
        if ty_kind(ty_at(a0)) == TYK_CHAN || ty_kind(ty_at(a0)) == TYK_STREAM { mut r = ty_of(ty_at(a0)) }
    }
    if my_str_eq(name, "__call_fn") == 1 {
        mut r = TY_ANY
        if ty_kind(ty_at(a0)) == TYK_FN {
            mut f = ty_of(ty_at(a0))
            if ast_kind(f) == ND_CLOSURE {
                mut r = ty_at(ast_c(f))
            } else {
                mut r = ck_ret_type(ast_b(f))
            }
        }
    }
}

// An operation of a kernel fn: its type, -1 when name is none.
fn ck_kcall(nd: i64, name: i64, args: i64) (r: i64)
{
    let a0: i64 = 0
    let a1: i64 = 0
    let t: i64 = 0
    let first: i64 = 0
    mut r = -1
    if args > 0 { mut a0 = ast_a(args) }
    if my_str_eq(name, "load") == 1 {
        mut r = TY_F32X8
        if ast_kind(a0) == ND_IDENT {
            mut t = vec_code(ast_val(a0))
            if t > 0 {
                mut r = t
                mut first = 1
            }
        }
    }
    if my_str_eq(name, "store") == 1 { mut r = TY_NONE }
    if my_str_eq(name, "dot4") + my_str_eq(name, "hadd") + my_str_eq(name, "rotl") > 0 { mut r = TY_I32X8 }
    if my_str_eq(name, "sum") + my_str_eq(name, "hmax") > 0 { mut r = TY_F32 }
    if my_str_eq(name, "min") + my_str_eq(name, "max") + my_str_eq(name, "sqrt") > 0 { mut r = 0 }
    if vec_code(name) > 0 { mut r = vec_code(name) }
    if r >= 0 {
        if first == 1 {
            mut t = ck_args(ast_b(args), -1, name, 0)
        } else {
            mut t = ck_args(args, -1, name, 0)
        }
        if args > 0 {
            mut t = ty_at(ast_a(args))
            if ast_b(args) > 0 { mut a1 = ty_at(ast_a(ast_b(args))) }
        }
        if r == TY_F32 && t == TY_I32X8 { mut r = TY_I64 }
        if r == 0 {
            if code_is_vec(a1) == 1 { mut r = a1 }
            if code_is_vec(t) == 1 { mut r = t }
        }
    }
}

// --- statements -------------------------------------------------------------

// The statements of a list, in the block they stand in.
fn ck_list(nd: i64) (r: i64)
{
    let s: i64 = 0
    mut r = nd
    while nd > 0 {
        if ast_kind(nd) == ND_LIST {
            mut s = ast_a(nd)
            if s > 0 { put_a(nd, ck_stmt(s)) }
            mut s = ast_b(nd)
            if s > 0 {
                if ast_kind(s) != ND_LIST {
                    put_b(nd, ck_stmt(s))
                    mut s = 0
                }
            }
            mut nd = s
        } else {
            mut r = ck_stmt(nd)
            mut nd = 0
        }
    }
}

// A block: its variables end with it.
fn ck_block(nd: i64) (r: i64)
{
    let n: i64 = 0
    let saved: i64 = 0
    let r2: i64 = 0
    mut r = nd
    if nd > 0 {
        mut n = g_sy_n
        mut saved = g_ck_block
        mut g_ck_block = g_sy_n
        mut r = ck_list(nd)
        mut r2 = ck_close(n)
        mut g_ck_block = saved
    }
}

// The if or match nd declares the variable of `let x = if ...` (its name
// is in field val): its branches give it the first value, and it can be
// seen after them.
fn ck_hoist_begin(nd: i64) (r: i64)
{
    mut r = malloc(16)
    __mem_store(r, g_ck_hoist)
    __mem_store(r + 8, g_ck_hslot)
    if ast_val(nd) != 0 {
        mut g_ck_hoist = -1
        mut g_ck_hslot = 0
    }
}

fn ck_hoist_end(nd: i64, saved: i64) (r: i64)
{
    let s: i64 = 0
    let t: i64 = 0
    if ast_val(nd) != 0 {
        mut t = TY_ANY
        if g_ck_hoist >= 0 { mut t = g_ck_hoist }
        mut s = ck_declare(ast_val(nd), t, ast_line(nd))
        if g_ck_hslot != 0 { __mem_store(g_sy_slot + s * 8, g_ck_hslot) }
        mut g_ck_hoist = __mem_load(saved)
        mut g_ck_hslot = __mem_load(saved + 8)
    }
    mut r = 0
}

fn ck_stmt(nd: i64) (r: i64)
{
    mut r = nd
    if nd > 0 {
        if ast_kind(nd) == ND_CONTRACT && ast_val(nd) == CONTRACT_DEC_CHECK {
            // a check of a decreases (dec_turn)
            put_a(nd, ck_cond(ast_a(nd)))
            if g_ck_last == nd { mut g_ck_last = 0 }
        } else {
            mut r = ck_stmt_of(nd)
        }
    }
}

fn ck_stmt_of(nd: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let t: i64 = 0
    let s: i64 = 0
    let saved: i64 = 0
    let guard: string = 0
    let line: i64 = 0
    let last: i64 = 0
    let r2: i64 = 0
    let dropped: i64 = 0
    mut r = nd
    mut k = ast_kind(nd)
    mut a = ast_a(nd)
    mut b = ast_b(nd)
    mut c = ast_c(nd)
    mut line = ast_line(nd)
    if nd == g_ck_last { mut last = 1 }
    // select: the if that does it (=== Select ===)
    if k == ND_SELECT {
        mut r2 = sl_lower(nd)
        mut k = ND_IF
        mut a = ast_a(nd)
        mut b = ast_b(nd)
        mut c = ast_c(nd)
    }
    if k == ND_LET || k == ND_IF || k == ND_RETURN { mut g_dfvm_stmt_line = line }
    if k == ND_LIST {
        if last == 1 { mut g_ck_last = 0 }
        mut r = ck_block(nd)
    } else if k == ND_LET {
        mut r = ck_let(nd)
    } else if k == ND_ASSIGN {
        if ast_kind(a) == ND_IDENT {
            if ck_find(ast_val(a)) == g_ck_res { mut g_ck_put = 1 }
        }
        mut a = ck_expr(a)
        mut t = ty_at(a)
        if ast_kind(a) == ND_FIELD {
            // mut r.x = v sets a part of the result r
            mut s = field_base_var(a)
            if s != 0 && g_ck_res >= 0 {
                if my_str_eq(s, __mem_load(g_sy_slot + g_ck_res * 8)) == 1 { mut g_ck_put = 1 }
            }
            if code_is_slice(ty_at(ast_a(a))) == 1 {
                mut r2 = error_at(line, "the address and the length of a slice cannot be set; make a new slice with view", 0)
            }
        }
        // a store in memory cuts the value to the bits of the element
        if (ast_kind(a) == ND_INDEX || ast_kind(a) == ND_DEREF) && ty_is_int(t) == 1 { mut t = TY_I64 }
        put_b(nd, ck_to(b, t, 0))
        if g_ck_rgn > 0 { mut r2 = ck_rstore(a, ast_b(nd), line) }
    } else if k == ND_IF {
        put_a(nd, ck_cond(a))
        mut saved = ck_hoist_begin(nd)
        // what the condition asks of the host holds in the block, or in
        // the else (=== Hosts that a node needs ===)
        mut guard = g_nd_guard
        mut g_nd_guard = nd_guard_then(ast_a(nd), guard)
        put_b(nd, ck_block(b))
        mut g_nd_guard = nd_guard_else(ast_a(nd), guard)
        put_c(nd, ck_block(c))
        mut g_nd_guard = guard
        mut r2 = ck_hoist_end(nd, saved)
    } else if k == ND_WHILE {
        put_a(nd, ck_cond(a))
        mut r2 = ck_contracts(c, 3)
        put_b(nd, ck_block(b))
    } else if k == ND_FOR {
        mut r2 = ck_for(nd)
    } else if k == ND_RETURN {
        if a > 0 {
            if g_ck_ret == TY_NONE {
                mut r2 = error_at(line, "this function declares no result", 0)
                mut a = ck_value(a)
            } else {
                mut a = ck_to(a, g_ck_ret, 0)
            }
            put_a(nd, a)
            mut r2 = ck_rcheck(a, g_ck_floor, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot leave the function")
        }
    } else if k == ND_BREAK || k == ND_CONTINUE {
        mut r = nd
    } else if k == ND_MATCH {
        mut r2 = ck_match(nd)
    } else if k == ND_YIELD {
        if last == 1 { mut g_ck_last = 0 }
        if a > 0 {
            put_a(nd, ck_item(ck_expr(a), g_ck_ret, 0))
            mut r2 = ck_rcheck(ast_a(nd), g_ck_floor, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot leave the coroutine")
        }
    } else if k == ND_LET_MULTI {
        mut r2 = ck_multi(nd)
    } else if k == ND_REGION {
        if last == 1 { mut g_ck_last = 0 }
        mut r2 = ck_region(nd)
    } else if k == ND_CALL && ck_is_assert(nd) == 1 {
        if last == 1 { mut g_ck_last = 0 }
        mut r2 = ck_assert(nd)
    } else {
        // an expression; its value is dropped, or it is the result
        if last == 1 && g_ck_put == 0 && ty_is_any(g_ck_ret) == 0 && g_ck_ret != TY_NONE { mut g_ck_want = g_ck_ret }
        mut r = ck_expr(nd)
        mut g_ck_want = 0
        mut dropped = 1
        if last == 1 {
            mut g_ck_last = 0
            if g_ck_put == 0 && ty_at(r) != TY_NONE {
                mut r = ck_conv(r, g_ck_ret, 0)
                mut g_ck_last = r
                mut r2 = ck_rcheck(r, g_ck_floor, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot leave the function")
                mut dropped = 0
            }
        }
        // a Result that nothing looks at: its Err would be lost
        if dropped == 1 && ck_is_result(ty_at(r)) == 1 {
            mut r2 = error_at(line, "nothing looks at the Result of this call, so an Err would be lost: take it apart with ? or match, or drop it with let _ =", 0)
        }
    }
}

// --- contracts --------------------------------------------------------------
//
// (see "Contracts" in === Functions ===)  Each contract is a bool.  The
// requires and the old values are checked where only the parameters are
// seen, the ensures after the body, where the parameters, the results
// and the old values are, the invariants of a while before its body.

// The contracts of the list c that this place checks: 1 the requires and
// the old values of a function, 2 its ensures, 3 the invariants of a
// while.
fn ck_contracts(c: i64, what: i64) (r: i64)
{
    let w: i64 = 0
    let e: i64 = 0
    while c > 0 {
        mut w = ast_val(c)
        mut e = ast_a(c)
        if what == 1 {
            mut g_ck_contract = 1
            if w == CONTRACT_REQUIRES { put_a(c, ck_cond(e)) }
            if w == CONTRACT_SECRET {
                if ck_find(ast_val(e)) < 0 {
                    mut r = error_at(ast_line(c), "secret names a parameter of the function, and this is none", ast_val(e))
                }
            }
            if w == CONTRACT_OLD {
                mut g_ck_contract = 3
                put_a(c, ck_let(e))
            }
        }
        if what == 2 && w == CONTRACT_ENSURES {
            mut g_ck_contract = 2
            if g_ck_coro == 1 {
                mut r = error_at(ast_line(c), "a coroutine has no ensures: it gives its values with yield", 0)
            } else {
                put_a(c, ck_cond(e))
            }
        }
        if what == 3 && w == CONTRACT_INVARIANT { put_a(c, ck_cond(e)) }
        if (what == 1 || what == 3) && w == CONTRACT_DECREASES { put_a(c, ck_measure(e)) }
        mut g_ck_contract = 0
        mut c = ast_b(c)
    }
    mut r = 0
}

// The number of a decreases: a whole number.
fn ck_measure(e: i64) (r: i64)
{
    let t: i64 = 0
    mut r = ck_value(e)
    mut t = ty_at(r)
    if ty_is_int(t) == 0 && t != TY_INT && ty_is_any(t) == 0 {
        mut t = error_at(ast_line(e), "decreases needs a whole number, and this is", ty_name(t))
    }
}

// 1 when the call nd is assert(E): the program has no function and no
// variable of that name.
fn ck_is_assert(nd: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(ast_val(nd), "assert") == 1 {
        if eg_mget(g_ck_fns, str_hash(ast_val(nd))) < 0 {
            if ck_find(ast_val(nd)) < 0 { mut r = 1 }
        }
    }
}

// The statement assert(E) becomes the contract 4 (node ND_CONTRACT).
fn ck_assert(nd: i64) (r: i64)
{
    let args: i64 = 0
    let e: i64 = 0
    mut args = ast_a(nd)
    if args > 0 { mut e = ast_a(args) }
    if e == 0 || ast_b(args) > 0 {
        mut r = error_at(ast_line(nd), "assert takes one value, a bool: assert(E)", 0)
    }
    put_kind(nd, ND_CONTRACT)
    put_val(nd, 4)
    put_b(nd, 0)
    put_a(nd, 0)
    if e > 0 { put_a(nd, ck_cond(e)) }
    mut r = nd
}

// --- regions ----------------------------------------------------------------
//
// region { ... } (node ND_REGION) takes the memory of make(T), make([T], n) and
// of the builtins that make strings (__str_cat, __str_fmt_int, ...)
// written in it from an arena, which goes back as a whole at the end of
// the block.  Nothing that may lie in that memory may outlive the block,
// and this pass sees to it.  It knows for every variable how many region
// blocks lie around its let (g_sy_rgn), and for an expression the depth
// of the innermost region whose memory its value may be (ck_rof): the
// largest depth of the variables it reads, of a make or a builtin of
// strings in a region, and of the arguments of a call that may give back
// what they hold (a type that holds the same kind of address, ck_rbits).
// A value that may come from a region cannot go where the region does not
// reach: into a variable declared outside it, into memory that is not
// surely the region's own (ck_rown), out of the function or closure
// (return, yield, its last value), to a channel, a coroutine or a thread,
// or to free.  A value that holds no address (numbers, bool, structs of
// them) goes anywhere.  An address that goes through a number (i64, .ptr)
// is not followed, and a function that is given an address of a region
// must not keep it after it returns.

// The larger of a and b.
fn ck_rmax(a: i64, b: i64) (r: i64)
{
    mut r = a
    if b > a { mut r = b }
}

// The kinds of address that a value of type t holds: 1 a string, 2 a
// slice, 8 a msg, 16 a channel; 127 for a *T, an enum, a function value
// and a type that is not known (they may lead to anything); 0 for
// numbers and bool.  A struct holds what its fields hold.
fn ck_rbits(t: i64, depth: i64) (r: i64)
{
    let k: i64 = 0
    let st: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut r = 0
    mut k = ty_kind(t)
    if t == TY_STR { mut r = 1 }
    if t == TY_MSG { mut r = 8 }
    if t == TY_ANY || t == TY_FN { mut r = 127 }
    if k == TYK_PTR || k == TYK_ENUM || k == TYK_FN || k == TYK_PARAM || k == TYK_NAME { mut r = 127 }
    if depth > 16 { mut r = 127 }
    if r == 0 {
        if code_is_slice(t) == 1 {
            mut r = 2
            if t >= 64 { mut r = 2 | ck_rbits(ty_of(t), depth + 1) }
        }
        if k == TYK_CHAN || k == TYK_STREAM { mut r = 16 | ck_rbits(ty_of(t), depth + 1) }
        if k == TYK_STRUCT {
            mut st = ty_of(t)
            mut i = __mem_load(g_st_first + st * 8)
            mut n = __mem_load(g_st_n + st * 8)
            while n > 0 {
                mut r = r | ck_rbits(__mem_load(g_sf_ty + i * 8), depth + 1)
                mut i = i + 1
                mut n = n - 1
            }
        }
    }
}

// The variable whose name in the DFVM program is v (ck_slot), -1 for none.
fn ck_find_slot(v: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    mut i = g_sy_n - 1
    while i >= 0 {
        if __mem_load(g_sy_slot + i * 8) == v {
            mut r = i
            mut i = 0
        }
        mut i = i - 1
    }
}

// 1 for the builtins that make a new string: in a region its memory is
// the region's.
fn ck_rstr(name: i64) (r: i64)
{
    mut r = my_str_eq(name, "__str_cat") + my_str_eq(name, "__str_fmt_int")
    mut r = r + my_str_eq(name, "__str_fmt_u64") + my_str_eq(name, "__str_fmt_f64")
    mut r = r + my_str_eq(name, "__str_fmt_f32")
}

// The depth of the innermost region block whose memory the value of the
// expression e may be, 0 for none.
fn ck_rof(e: i64) (r: i64)
{
    let k: i64 = 0
    let s: i64 = 0
    let w: i64 = 0
    let a: i64 = 0
    mut r = 0
    if e > 0 && g_ck_rgn > 0 {
        mut k = ast_kind(e)
        mut a = ast_a(e)
        // the copy of a slice or struct that goes to a channel or a
        // coroutine (ck_item) is a number, but holds what the value holds
        if k == ND_HEAP_COPY {
            mut r = ck_rof(a)
            mut k = 0
        }
        if k > 0 && ck_rbits(ty_at(e), 0) != 0 {
            if k == ND_IDENT {
                mut s = ck_find_slot(ast_val(e))
                if s >= 0 { mut r = __mem_load(g_sy_rgn + s * 8) }
            }
            if k == ND_MAKE || k == ND_MAKE_SLICE || k == ND_SLICE_LIT { mut r = g_ck_rgn }
            if k == ND_CALL { mut r = ck_rof_call(e) }
            if k == ND_CLOSURE { mut r = ck_rof_closure(e) }
            if k == ND_BINOP || k == ND_INDEX { mut r = ck_rmax(ck_rof(a), ck_rof(ast_b(e))) }
            if k == ND_UNOP || k == ND_FIELD || k == ND_AWAIT || k == ND_VIEW || k == ND_SUBSLICE || k == ND_CONV || k == ND_TRY { mut r = ck_rof(a) }
            if k == ND_DEREF || k == ND_ADDR || k == ND_HEAP_VALUE || k == ND_SEND_COPY { mut r = ck_rof(a) }
            if k == ND_STRUCT_LIT {
                mut w = a
                while w > 0 {
                    mut r = ck_rmax(r, ck_rof(ast_b(ast_a(w))))
                    mut w = ast_b(w)
                }
            }
        }
    }
}

// ck_rof of the call e: a builtin of strings in a region, the function
// value it calls, and each argument that may come back in the result.
fn ck_rof_call(e: i64) (r: i64)
{
    let name: i64 = 0
    let args: i64 = 0
    let x: i64 = 0
    let s: i64 = 0
    let bits: i64 = 0
    mut r = 0
    mut name = ast_val(e)
    mut bits = ck_rbits(ty_at(e), 0)
    if ck_rstr(name) > 0 { mut r = g_ck_rgn }
    if my_str_eq(name, "__region_arena") == 1 { mut r = g_ck_rgn }
    mut s = ck_find_slot(name)
    if s < 0 { mut s = ck_find(name) }
    if s >= 0 {
        if ck_rbits(__mem_load(g_sy_type + s * 8), 0) != 0 { mut r = ck_rmax(r, __mem_load(g_sy_rgn + s * 8)) }
    }
    mut args = ast_a(e)
    while args > 0 {
        mut x = ast_a(args)
        if (ck_rbits(ty_at(x), 0) & bits) != 0 { mut r = ck_rmax(r, ck_rof(x)) }
        mut args = ast_b(args)
    }
}

// ck_rof of the closure e: the variables it takes over.
fn ck_rof_closure(e: i64) (r: i64)
{
    let q: i64 = 0
    let s: i64 = 0
    mut r = 0
    mut q = ast_b(ast_c(e))
    while q > 0 {
        mut s = ck_find_slot(ast_val(ast_a(q)))
        if s >= 0 {
            if ck_rbits(__mem_load(g_sy_type + s * 8), 0) != 0 { mut r = ck_rmax(r, __mem_load(g_sy_rgn + s * 8)) }
        }
        mut q = ast_b(q)
    }
}

// The value e goes to a place that lives as long as the regions up to
// depth `to`: the error what when it may be memory of a deeper one.
fn ck_rcheck(e: i64, to: i64, line: i64, what: string) (r: i64)
{
    mut r = 0
    if g_ck_rgn > 0 {
        if ck_rof(e) > to { mut r = error_at(line, what, 0) }
    }
}

// The depth of the region whose memory the address or slice e surely
// points into: that of a variable that a make of the region gave (or a
// copy of one) and that no mut changes; 0 for any other.
fn ck_rown(e: i64) (r: i64)
{
    let s: i64 = 0
    mut r = 0
    if ast_kind(e) == ND_IDENT {
        mut s = ck_find_slot(ast_val(e))
        if s >= 0 { mut r = __mem_load(g_sy_own + s * 8) }
    }
}

// g_sy_own of the variable name that let declares with the value b.
fn ck_rown_init(b: i64, name: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    mut k = ast_kind(b)
    if k == ND_MAKE || k == ND_MAKE_SLICE || k == ND_SLICE_LIT { mut r = g_ck_rgn }
    if k == ND_IDENT { mut r = ck_rown(b) }
    if r > 0 {
        if ck_rchanged(name) == 1 { mut r = 0 }
    }
}

// 1 when a mut in the innermost region block may change the variable
// name: mut name = ..., mut (name, ...) = ..., or name with an operator
// such as +=.
fn ck_rchanged(name: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    let t: i64 = 0
    mut r = 0
    mut i = g_ck_rfirst
    while i < g_ck_rend {
        mut k = ast_kind(i)
        if k == ND_LET {
            if ast_c(i) == 1 {
                if my_str_eq(ast_val(i), name) == 1 { mut r = 1 }
            }
        }
        if k == ND_ASSIGN {
            mut t = ast_a(i)
            if ast_kind(t) == ND_IDENT {
                if my_str_eq(ast_val(t), name) == 1 { mut r = 1 }
            }
        }
        if k == ND_LET_MULTI {
            if ast_val(i) != 1 {
                mut t = ast_a(i)
                while t > 0 {
                    if my_str_eq(ast_val(ast_a(t)), name) == 1 { mut r = 1 }
                    mut t = ast_b(t)
                }
            }
        }
        mut i = i + 1
    }
}

// The depth of the region whose memory the place p (a field, an element
// or *q) surely lies in: the variable itself for a field of a struct in
// a variable, the memory of the address or slice in front of it
// otherwise (ck_rown).
fn ck_rplace(p: i64) (r: i64)
{
    let k: i64 = 0
    let o: i64 = 0
    let s: i64 = 0
    let go: i64 = 1
    mut r = 0
    while go == 1 {
        mut go = 0
        mut k = ast_kind(p)
        if k == ND_IDENT {
            mut s = ck_find_slot(ast_val(p))
            if s >= 0 { mut r = __mem_load(g_sy_rgn + s * 8) }
        }
        if k == ND_FIELD || k == ND_INDEX || k == ND_DEREF {
            mut o = ast_a(p)
            if k == ND_FIELD && code_is_struct(ty_at(o)) == 1 {
                mut p = o
                mut go = 1
            } else {
                mut r = ck_rown(o)
            }
        }
    }
}

// mut a = b, where a is a variable or a place in memory.
fn ck_rstore(a: i64, b: i64, line: i64) (r: i64)
{
    let s: i64 = 0
    let to: i64 = 0
    if ast_kind(a) == ND_IDENT {
        mut s = ck_find_slot(ast_val(a))
        if s >= 0 { mut to = __mem_load(g_sy_rgn + s * 8) }
        mut r = ck_rcheck(b, to, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot go into a variable from outside the region")
    } else {
        mut r = ck_rcheck(b, ck_rplace(a), line, "this value may be memory of the region around it, which goes back at the end of the region, so it can go only into memory that a make of the region gave")
    }
}

// The call e in a region: nothing of the region goes to a channel, a
// coroutine or a thread, which may use it after the region has ended.
fn ck_rsend(e: i64) (r: i64)
{
    let name: i64 = 0
    let args: i64 = 0
    let all: i64 = 0
    mut r = 0
    mut name = ast_val(e)
    mut args = ast_a(e)
    if my_str_eq(name, "__chan_send") + my_str_eq(name, "__chan_send_b") > 0 {
        // the channel itself may be the region's
        if args > 0 { mut args = ast_b(args) }
        mut all = 1
    }
    mut all = all + my_str_eq(name, "__coro_create") + my_str_eq(name, "__thread_spawn")
    mut all = all + my_str_eq(name, "__thread_start") + my_str_eq(name, "__sched_spawn")
    if all > 0 {
        while args > 0 {
            mut r = ck_rcheck(ast_a(args), 0, ast_line(e), "this value may be memory of the region around it, which goes back at the end of the region, so it cannot go to another coroutine or thread")
            mut args = ast_b(args)
        }
    }
}

// region { ... } (node ND_REGION)
fn ck_region(nd: i64) (r: i64)
{
    let first: i64 = 0
    let last: i64 = 0
    mut r = 0
    if g_ck_kern == 1 {
        mut r = error_at(ast_line(nd), "a kernel fn has no region", 0)
    }
    mut first = g_ck_rfirst
    mut last = g_ck_rend
    mut g_ck_rfirst = ast_val(nd)
    mut g_ck_rend = nd
    mut g_ck_rgn = g_ck_rgn + 1
    put_a(nd, ck_block(ast_a(nd)))
    mut g_ck_rgn = g_ck_rgn - 1
    mut g_ck_rfirst = first
    mut g_ck_rend = last
}

// let NAME: TYPE = VALUE and mut NAME = VALUE
fn ck_let(nd: i64) (r: i64)
{
    let name: i64 = 0
    let t: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let s: i64 = 0
    let g: i64 = 0
    let line: i64 = 0
    let saved: i64 = 0
    mut name = ast_val(nd)
    mut t = ast_a(nd)
    mut b = ast_b(nd)
    mut c = ast_c(nd)
    mut line = ast_line(nd)
    if c == 1 {
        mut s = ck_find(name)
        if s >= 0 {
            if s == g_ck_res { mut g_ck_put = 1 }
            mut t = __mem_load(g_sy_type + s * 8)
            put_name(nd, __mem_load(g_sy_slot + s * 8))
        } else {
            mut t = TY_ANY
            mut g = eg_mget(g_ck_globs, str_hash(name))
            if g >= 0 {
                mut t = ck_glob_type(g)
                mut r = rp_note(RP_WRITE, g)
            } else if const_find(name) >= 0 {
                mut r = error_at(line, "a constant cannot be changed (let declares a variable)", name)
            } else {
                mut r = ck_unknown(name, line, "mut changes a variable, and there is none of this name here (let makes a new one)")
            }
        }
        mut b = ck_to(b, t, name)
        if g_ck_rgn > 0 {
            mut g = 0
            if s >= 0 { mut g = __mem_load(g_sy_rgn + s * 8) }
            if s >= 0 && s == g_ck_res {
                mut r = ck_rcheck(b, g, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot be the result of the function")
            } else {
                mut r = ck_rcheck(b, g, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot go into a variable from outside the region")
            }
        }
    } else {
        mut saved = g_ck_new
        mut g_ck_new = name
        mut g_ck_fm_let = 0
        if c == 0 && ast_kind(b) == ND_MAKE_SLICE && ast_b(b) == 1 { mut g_ck_fm_let = b }
        if t == 0 {
            if c == 2 && g_ck_hoist >= 0 {
                mut t = g_ck_hoist
                mut b = ck_to(b, t, name)
            } else {
                mut b = ck_value(b)
                mut t = ty_of_value(ty_at(b))
            }
        } else {
            mut b = ck_to(b, t, gp_let_name(name))
        }
        mut g_ck_new = saved
        if c == 2 {
            mut g_ck_hoist = t
            if g_ck_hslot == 0 { mut g_ck_hslot = ck_slot(name, t) }
            put_name(nd, g_ck_hslot)
        } else {
            mut s = ck_declare(name, t, line)
            put_name(nd, __mem_load(g_sy_slot + s * 8))
            if g_ck_rgn > 0 { __mem_store(g_sy_own + s * 8, ck_rown_init(b, name)) }
            if ast_kind(b) == ND_MAKE_SLICE && ast_b(b) == 1 { __mem_store(g_sy_fmem + s * 8, 1) }
        }
        put_a(nd, t)
    }
    put_b(nd, b)
    mut r = nd
}

fn ck_for(nd: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let n: i64 = 0
    let t: i64 = 0
    let s: i64 = 0
    let saved: i64 = 0
    mut a = ck_value(ast_a(nd))
    mut b = ast_b(nd)
    mut t = TY_I64
    if b == 0 {
        if code_is_slice(ty_at(a)) == 1 {
            mut t = ty_of(ty_at(a))
            if t == TY_BF16 { mut t = TY_F32 }
            mut t = ty_of_value(t)
        }
    } else {
        mut a = ck_conv(a, TY_I64, 0)
        mut b = ck_to(b, TY_I64, 0)
        put_b(nd, b)
    }
    put_a(nd, a)
    mut n = g_sy_n
    mut saved = g_ck_block
    mut g_ck_block = n
    if ast_val(nd) != 0 {
        mut s = ck_declare(ast_val(nd), t, ast_line(nd))
        put_name(nd, __mem_load(g_sy_slot + s * 8))
    }
    put_c(nd, ck_block(ast_c(nd)))
    mut r = ck_close(n)
    mut g_ck_block = saved
}

fn ck_match(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let what: i64 = 0
    let n: i64 = 0
    let g: i64 = 0
    let s: i64 = 0
    let bt: i64 = 0
    let saved: i64 = 0
    let hoist: i64 = 0
    mut a = ck_value(ast_a(nd))
    put_a(nd, a)
    mut t = ty_at(a)
    mut hoist = ck_hoist_begin(nd)
    mut w = ast_b(nd)
    // patterns of more than the old forms (=== Patterns ===)
    if pt_match_rich(nd) == 1 {
        mut r = pt_ck_match(nd, t)
        mut w = 0
    }
    while w > 0 {
        mut c = ast_a(w)
        mut what = ast_c(c)
        mut n = g_sy_n
        mut saved = g_ck_block
        mut g_ck_block = n
        mut bt = TY_ANY
        if what == 0 && ast_a(c) == 0 {
            // the name of a constant: its literal is the pattern
            mut g = const_find(ast_val(c))
            if g >= 0 && eg_mget(g_ck_vars, str_hash(ast_val(c))) < 0 {
                put_c(c, const_pattern(g, ast_line(c)))
                mut what = ast_c(c)
            }
        }
        if what == 0 {
            mut g = eg_mget(g_ck_vars, str_hash(ast_val(c)))
            // Some(v) on an Option<i64>: the variant of the copy
            if g >= 0 && g_gn_n > 0 { mut g = ck_gen_pattern(c, g, t) }
            if g >= 0 {
                mut bt = __mem_load(g_enum_ty + g * 8)
                // a number is the variant of an enum whose variants hold
                // no value
                if ty_is_any(t) == 0 && (t != TY_I64 || en_words(__mem_load(g_enum_of + g * 8)) > 1) && t != ty_enum(__mem_load(g_enum_of + g * 8)) {
                    mut r = ck_mismatch(ast_line(c), t, ty_enum(__mem_load(g_enum_of + g * 8)), ast_val(c))
                }
            }
        }
        if what > 0 {
            mut r = ck_expr(what)
            if ty_is_any(t) == 0 && ty_at(what) != t {
                if ty_at(what) != TY_INT || ty_is_int(t) == 0 {
                    if ty_at(what) != TY_STR || t != TY_I64 { mut r = ck_mismatch(ast_line(c), t, ty_at(what), ast_val(c)) }
                }
            }
        }
        if ast_a(c) != 0 {
            mut s = ck_declare(ast_a(c), bt, ast_line(c))
            put_a(c, __mem_load(g_sy_slot + s * 8))
            mut r = ck_set(c, bt)
        }
        if ast_b(c) > 0 { put_b(c, ck_block(ast_b(c))) }
        mut r = ck_close(n)
        mut g_ck_block = saved
        mut w = ast_b(w)
    }
    mut r = ck_hoist_end(nd, hoist)
}

// let (a, b) = CALL
fn ck_multi(nd: i64) (r: i64)
{
    let names: i64 = 0
    let b: i64 = 0
    let f: i64 = 0
    let p: i64 = 0
    let id: i64 = 0
    let t: i64 = 0
    let s: i64 = 0
    mut b = ast_b(nd)
    put_b(nd, ck_expr(b))
    // (after the call is checked: a call of a generic function is one of
    // its copy now)
    if ast_kind(b) == ND_CALL {
        mut f = eg_mget(g_ck_fns, str_hash(ast_val(b)))
        if f > 0 { mut p = ast_b(f) }
    }
    mut names = ast_a(nd)
    while names > 0 {
        mut id = ast_a(names)
        mut t = TY_ANY
        if p > 0 {
            mut t = extract_type(p)
            mut p = extract_next(p)
        }
        if my_str_eq(ast_val(id), "_") == 0 {
            if ast_val(nd) == 1 {
                mut s = ck_declare(ast_val(id), t, ast_line(nd))
                put_name(id, __mem_load(g_sy_slot + s * 8))
            } else {
                if ck_find(ast_val(id)) == g_ck_res { mut g_ck_put = 1 }
                mut r = ck_expr(id)
                if g_ck_rgn > 0 {
                    mut r = ck_rstore(id, ck_rmulti(ast_b(nd), ck_rbits(ty_at(id), 0)), ast_line(nd))
                }
            }
        }
        mut names = ast_b(names)
    }
    mut r = 0
}

// The call b of mut (x, y) = b, for ck_rstore: an argument that may be
// memory of a region may come back in a result that holds the same kind
// of address (bits); the deepest of them, 0 for none.
fn ck_rmulti(b: i64, bits: i64) (r: i64)
{
    let args: i64 = 0
    let x: i64 = 0
    let d: i64 = 0
    mut r = 0
    mut d = 0
    if ast_kind(b) == ND_CALL {
        mut args = ast_a(b)
        while args > 0 {
            mut x = ast_a(args)
            if (ck_rbits(ty_at(x), 0) & bits) != 0 && ck_rof(x) > d {
                mut d = ck_rof(x)
                mut r = x
            }
            mut args = ast_b(args)
        }
    }
}

// The parameters and results of the function nd that the host knows, or
// of a kernel fn: no struct crosses there.
fn ck_host(nd: i64, what: string) (r: i64)
{
    let p: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    while i < 2 {
        mut p = ast_a(nd)
        if i == 1 { mut p = ast_b(nd) }
        while p > 0 {
            mut t = extract_type(p)
            if t >= 64 && code_is_wide(t) == 1 {
                mut r = error_at(ast_line(nd), str_join(what, " fn takes and gives words and slices of numbers; give the fields of a struct, or its address (*NAME)"), extract_name(p))
            }
            mut p = extract_next(p)
        }
        mut i = i + 1
    }
    mut r = 0
}

// The results of the function nd: of several each has a name and a type,
// and all of them take 8 words at most (2 in a kernel fn).
fn ck_results(nd: i64) (r: i64)
{
    let p: i64 = 0
    let q: i64 = 0
    let name: i64 = 0
    let untyped: i64 = 0
    let words: i64 = 0
    let line: i64 = 0
    mut name = ast_val(nd)
    mut p = ast_b(nd)
    mut line = ast_line(nd)
    mut words = dfvm_res_words(p)
    if p > 0 { mut q = extract_next(p) }
    if q > 0 && ast_kind(nd) != ND_CORO {
        if words > 8 {
            mut r = error_at(line, "several results of a function take 8 words at most (a slice is 2, a struct the words of its fields)", name)
        }
        if my_str_eq(name, "main") == 1 {
            mut r = error_at(line, "main gives one result, the exit status", name)
        }
        if g_ck_kern == 1 && words > 2 {
            mut r = error_at(line, "the results of a kernel fn take 2 words at most", name)
        }
        if nd < g_ast_cap {
            if __byte_load(g_exp_node, nd) == 1 {
                mut r = error_at(line, "an export fn gives the host one result", name)
            }
        }
        while p > 0 {
            // (i64, i64): the results have no names (unnamed_result gave
            // each its name as its type), so nothing can set them
            mut q = 1
            if extract_type(p) != 0 {
                if extract_name(p) != 0 { mut q = my_str_eq(extract_name(p), ty_name(extract_type(p))) }
            }
            if q == 1 {
                if untyped == 0 {
                    mut r = error_at(line, "a function with several results names each one with its type, as in (q: i64, rem: i64)", name)
                }
                mut untyped = 1
            } else {
                mut q = extract_next(p)
                while q > 0 {
                    if my_str_eq(extract_name(q), extract_name(p)) == 1 {
                        mut r = error_at(line, "two results of the same name", extract_name(p))
                    }
                    mut q = extract_next(q)
                }
            }
            mut p = extract_next(p)
        }
    }
    mut r = 0
}

// main takes nothing, fn main(), or the arguments of the program as one
// slice of strings, fn main(args: [string]), whose first is the path of
// the program.  Its result is the exit status: none (0) or a whole
// number.  The main that the compiler writes for a graph takes the count
// and the vector of the arguments, as the entry point passes them.
fn ck_main(nd: i64) (r: i64)
{
    let p: i64 = 0
    let line: i64 = 0
    mut r = 0
    mut p = ast_a(nd)
    // the line of the parameters (that of the function is its end)
    mut line = ast_line(nd)
    if p > 0 {
        if ast_line(p) > 0 { mut line = ast_line(p) }
    }
    if p > 0 && g_gp_main == 0 {
        if extract_next(p) > 0 || extract_type(p) != ty_slice(TY_STR) {
            if ck_main_old(p) == 1 {
                mut r = error_at(line, "main takes the arguments of the program as a slice of strings, not as their count and the address of their vector: fn main(args: [string]), with args.len and args[i]", 0)
            } else {
                mut r = error_at(line, "main takes the arguments of the program as one slice of strings, fn main(args: [string]), or nothing, fn main(); os_args() gives the same slice anywhere", 0)
            }
        }
    }
    mut p = ast_b(nd)
    if p > 0 {
        if ast_line(p) > 0 { mut line = ast_line(p) }
        if extract_next(p) == 0 && ty_is_int(extract_type(p)) == 0 {
            mut r = error_at(line, "the result of main is the exit status, a whole number, and this is", ty_name(extract_type(p)))
        }
    }
    mut r = 0
}

// 1 for the parameters of main as they were before args: [string], the
// count and the address of the vector of the arguments as whole numbers
// (fn main(argc: i64, argv: i64)), which are an error now.
fn ck_main_old(p: i64) (r: i64)
{
    mut r = ty_is_int(extract_type(p))
    if extract_next(p) > 0 {
        if ty_is_int(extract_type(extract_next(p))) == 0 { mut r = 0 }
        if extract_next(extract_next(p)) > 0 { mut r = 0 }
    }
}

// A function, a coroutine or a kernel fn.
fn ck_func(nd: i64) (r: i64)
{
    let body: i64 = 0
    let line: i64 = 0
    let rets: i64 = 0
    let s: i64 = 0
    mut line = ast_line(nd)
    mut rets = ast_b(nd)
    mut body = ast_c(nd)
    mut g_dfvm_stmt_line = line
    mut g_sy_n = 0
    mut g_sy_old_n = 0
    mut g_ck_nslot = 0
    mut g_ck_slot0 = 0
    mut g_ck_frame = 0
    mut g_ck_block = 0
    mut g_ck_hoist = -1
    mut g_ck_rgn = 0
    mut g_ck_floor = 0
    mut g_ck_kern = is_kern_node(nd)
    if g_ck_kern == 1 { mut r = ck_host(nd, "a kernel") }
    mut g_ck_main = my_str_eq(ast_val(nd), "main")
    if g_ck_main == 1 { mut r = ck_main(nd) }
    mut g_rp_owner = nd
    mut g_nd_fn = nd
    mut g_nd_guard = 0
    if nd < g_ast_cap {
        if __byte_load(g_exp_node, nd) == 1 { mut r = ck_host(nd, "an export") }
    }
    mut g_ck_coro = 0
    mut g_ck_rets = 0
    if ast_kind(nd) == ND_CORO {
        mut g_ck_coro = 1
        mut g_ck_rets = rets
    }
    mut g_ck_ret = ck_ret_type(rets)
    mut g_ck_put = 0
    mut g_ck_new = 0
    mut g_ck_res = -1
    mut s = g_compile_errors
    mut r = ck_results(nd)
    if g_compile_errors == s {
        let cs: i64 = 0
        if nd < g_ast_cap { mut cs = __mem_load(g_fn_contract + nd * 8) }
        mut r = ck_params(ast_a(nd), line)
        mut r = ck_contracts(cs, 1)
        mut s = g_sy_n
        mut g_ck_prets = 1
        mut r = ck_params(rets, line)
        mut g_ck_prets = 0
        if g_sy_n == s + 1 { mut g_ck_res = s }
        mut g_ck_last = ck_last_value(body, rets)
        if body > 0 { put_c(nd, ck_stmt(body)) }
        mut r = ck_contracts(cs, 2)
        // for dfvm_func_body: the statement whose value is the result
        mut r = ck_set(nd, g_ck_last)
    }
}

// The type of the value of the route number i: that of the parameter of its
// handlers (check 1: they all take one, of one type, and give a word).
fn ck_route_type(i: i64, check: i64) (r: i64)
{
    let base: i64 = 0
    let hands: i64 = 0
    let n: i64 = 0
    let j: i64 = 0
    let h: i64 = 0
    let f: i64 = 0
    let t: i64 = 0
    let r2: i64 = 0
    mut base = g_route_state + i * 40
    mut hands = __mem_load(base + 48)
    mut n = __mem_load(base + 64)
    mut r = TY_ANY
    while j < n {
        mut h = __mem_load(hands + j * 8)
        mut f = 0
        if h != 0 { mut f = eg_mget(g_ck_fns, str_hash(h)) }
        if f > 0 {
            mut t = TY_ANY
            if ast_a(f) > 0 { mut t = extract_type(ast_a(f)) }
            if check == 1 {
                if ast_a(f) == 0 || extract_next(ast_a(f)) > 0 {
                    mut r2 = error_at(ast_line(f), "the handler of a route takes one parameter, the value of the route", h)
                }
                if code_is_wide(ck_ret_type(ast_b(f))) == 1 {
                    mut r2 = error_at(ast_line(f), "the handler of a route gives one word, not a slice or a struct", h)
                }
                if r != TY_ANY && t != r { mut r2 = error_at(ast_line(f), str_join("the handlers of a route take values of one type; an arm before takes ", ty_name(r)), h) }
            }
            if r == TY_ANY { mut r = t }
        }
        mut j = j + 1
    }
}

// The names of the program, then every function, route and closure of a
// graph.
fn ck_program() (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    let base: i64 = 0
    let conds: i64 = 0
    let s: i64 = 0
    mut r = bi_init()
    mut g_sy_name = malloc(4096)
    mut g_sy_type = malloc(4096)
    mut g_sy_slot = malloc(4096)
    mut g_sy_rgn = malloc(4096)
    mut g_sy_own = malloc(4096)
    mut g_sy_fmem = malloc(4096)
    mut g_sy_old = malloc(524288)
    mut g_ck_slots = malloc(1048576)
    mut g_ck_fns = eg_mnew()
    mut g_ck_ncall_cap = g_ast_cap
    mut g_ck_ncall = malloc(g_ast_cap * 8 + 8)
    mut g_ck_globs = eg_mnew()
    mut g_ck_taken = eg_mnew()
    mut g_ck_vars = eg_mnew()
    while i < g_glob_count {
        mut r = eg_mput(g_ck_globs, __mem_load(g_glob_name + i * 8), i)
        mut i = i + 1
    }
    mut i = 0
    while i < g_enum_count {
        mut r = eg_mput(g_ck_vars, __mem_load(g_enum_name + i * 8), i)
        mut i = i + 1
    }
    mut list = g_ext_list
    while list > 0 {
        mut nd = ast_a(list)
        mut r = eg_mput(g_ck_fns, str_hash(ast_val(nd)), nd)
        mut list = ast_b(list)
    }
    mut i = 0
    while i < g_route_count {
        mut r = eg_mput(g_ck_fns, str_hash(__mem_load(g_route_state + i * 40 + 32)), 0)
        mut i = i + 1
    }
    mut list = g_func_list
    while list > 0 {
        mut nd = ast_a(list)
        if nd > 0 { mut r = eg_mput(g_ck_fns, str_hash(ast_val(nd)), nd) }
        mut list = ast_b(list)
    }
    mut i = 0
    while i < g_st_count {
        mut r = st_size(i)
        mut i = i + 1
    }
    mut r = im_check()
    // the name of a constant means the constant everywhere
    mut i = 0
    while i < g_cn_n {
        mut s = __mem_load(g_cn_name + i * 8)
        mut j = __mem_load(g_cn_where + i * 8)
        if eg_mget(g_ck_fns, s) >= 0 { mut r = error_at(j, "there is a function of this name, and a constant needs another one", s) }
        if eg_mget(g_ck_globs, s) >= 0 { mut r = error_at(j, "there is a global of this name, and a constant needs another one", s) }
        if eg_mget(g_ck_vars, s) >= 0 { mut r = error_at(j, "there is a value of an enum of this name, and a constant needs another one", s) }
        mut i = i + 1
    }
    mut g_ck_hoist = -1
    mut g_ck_res = -1
    mut r = glob_words()
    mut list = g_ext_list
    while list > 0 {
        mut r = ck_host(ast_a(list), "an extern")
        mut list = ast_b(list)
    }
    // the list starts with the last function of the program
    mut n = 0
    mut list = g_func_list
    while list > 0 {
        mut n = n + 1
        mut list = ast_b(list)
    }
    mut conds = malloc(n * 8 + 8)
    mut i = n
    mut list = g_func_list
    while list > 0 {
        mut i = i - 1
        __mem_store(conds + i * 8, ast_a(list))
        mut list = ast_b(list)
    }
    // the templates of generic functions first: a copy is made only of a
    // template without errors (=== Generics ===)
    mut r = gt_uses_ok()
    mut i = 0
    while i < g_gn_n {
        if __mem_load(g_gn_kind + i * 8) == 1 {
            mut j = g_compile_errors
            mut g_ck_tmpl = 1
            mut g_ck_tmpl_g = i
            mut r = ck_func(__mem_load(g_gn_decl + i * 8))
            mut g_ck_tmpl = 0
            if g_compile_errors > j { __mem_store(g_gn_bad + i * 8, 1) }
        }
        mut i = i + 1
    }
    mut i = 0
    while i < n {
        mut nd = __mem_load(conds + i * 8)
        if nd > 0 && gn_of_fn(nd) < 0 { mut r = ck_func(nd) }
        mut i = i + 1
    }
    // the copies of generic functions, which the calls above made, and
    // those that they make; the templates have no code
    mut r = ck_gen_copies()
    mut g_func_list = gn_drop_templates(g_func_list)
    mut g_ck_kern = 0
    mut g_ck_coro = 0
    mut g_ck_ret = TY_ANY
    mut g_ck_last = 0
    mut g_sy_old_n = 0
    mut i = 0
    while i < g_route_count {
        mut base = g_route_state + i * 40
        mut conds = __mem_load(base + 40)
        mut n = __mem_load(base + 64)
        mut list = ck_route_type(i, 1)
        mut j = 0
        while j < n {
            mut g_sy_n = 0
            mut g_ck_nslot = 0
            if __mem_load(conds + 512 + j * 8) != 0 {
                mut s = ck_declare(__mem_load(conds + 512 + j * 8), list, 0)
            }
            if __mem_load(conds + j * 8) > 0 { __mem_store(conds + j * 8, ck_cond(__mem_load(conds + j * 8))) }
            mut j = j + 1
        }
        mut i = i + 1
    }
    mut g_sy_n = 0
    if g_gp_graphs > 0 && g_compile_errors == 0 { mut r = gp_after_types() }
    // a time that depends on a secret (=== Secrets and time ===)
    if g_compile_errors == 0 && g_ct_on == 1 { mut r = ct_program() }
    // what os_args() gives: main keeps the vector and the count here
    if g_ck_args == 1 {
        mut r = glob_add("os.argc")
        mut r = glob_add("os.argv")
    }
    mut r = 0
}
