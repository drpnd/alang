// alang self-hosting compiler (selfhost/parser.al): the loops of a
// kernel fn whose turns do not depend on each other.  One of the files
// that parser.al takes in with import; its header says how they go
// together.

// === Turns of a loop ===
//
// A while loop of a kernel fn often does one thing for each of many
// keys: `while i < keys.len { ... out[i] = ... ; i = i + 1 }`.  When no
// turn of such a loop needs what another turn did, the assembler may run
// several turns at once, each going on while the others wait for memory
// (dfvm/ASSEMBLY.md, "Turns that wait for memory").  It cannot see that
// by itself, so the compiler says it, with a line
//
//     .turns V STEP FLAG
//
// behind the .bound lines of the loop: every turn adds STEP to V, and
// while the local FLAG is not 0 the turns are independent.  This part
// decides that from the statements of the loop (tn_check), and writes
// the code that computes FLAG before the loop (tn_flag).
//
// The turns are independent when
//
//   - the last statement of the body is `mut V = V + STEP` with STEP 1,
//     2, 4 or 8, every comparison of the condition is on V, and nothing
//     else changes V;
//   - every other variable that the body changes is declared in the body
//     (a let, or the variable of a for), so a turn starts with none of
//     another turn's values;
//   - the body stores only into its own variables, into slices of
//     frame() that it declares, and into elements S[V] of slices S of
//     the function, the element of the turn;
//   - it loads only from slices by an index (also S.len and S.ptr) and
//     from its own variables: no address is followed, no global is read;
//   - it calls nothing but popcount, clz, ctz, prefetch, sqrt and the
//     conversions of numbers;
//   - it does not leave the loop: no return, and break and continue only
//     in a loop of its own;
//
// and when at run time no slice that it stores into shares memory with
// another slice that it uses.  That last part is FLAG: for every slice S
// that is stored into and every other slice X of the loop, S ends at or
// before the start of X, or X at or before the start of S.  A slice that
// is stored into may be read only at V, its own element.
//
// A loop with no load at an index that is not V has nothing to wait for
// and gets no line.

let g_tn_ok: i64 = 0        // 1 while the loop fits
let g_tn_v: i64 = 0         // the name of V
let g_tn_step: i64 = 0      // STEP, 0 until the last statement is read
let g_tn_decl: i64 = 0      // the variables of the body: the name and 1
let g_tn_decl_n: i64 = 0    //   for a slice of frame(), 16 bytes a row
let g_tn_sl: i64 = 0        // the slices of the function that the body
let g_tn_sl_n: i64 = 0      //   uses, 32 bytes a row: the name, 1 when it
                            //   is stored into, 1 when it is loaded from,
                            //   1 when it is loaded from at an index that
                            //   is not V
let g_tn_depth: i64 = 0     // the loops of the body around the statement
let g_tn_far: i64 = 0       // 1 when a load has an index that is not V
let g_tn_count: i64 = 0     // the loops with a .turns line so far

fn tn_no() (r: i64)
{
    mut g_tn_ok = 0
    mut r = 0
}

// The row of the variable name among those of the body, or -1.
fn tn_decl_find(name: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    mut i = 0
    while i < g_tn_decl_n {
        if my_str_eq(__mem_load(g_tn_decl + i * 16), name) == 1 {
            mut r = i
            mut i = g_tn_decl_n
        }
        mut i = i + 1
    }
}

// The body declares the variable name; fm is 1 for a slice of frame().
fn tn_decl_add(name: i64, fm: i64) (r: i64)
{
    if tn_decl_find(name) < 0 {
        if g_tn_decl_n >= 1024 {
            mut r = tn_no()
        } else {
            __mem_store(g_tn_decl + g_tn_decl_n * 16, name)
            __mem_store(g_tn_decl + g_tn_decl_n * 16 + 8, fm)
            mut g_tn_decl_n = g_tn_decl_n + 1
        }
    }
    mut r = 0
}

// The row of the slice name of the function among those the body uses;
// it is added when it is new.  what is 1 for a store, 2 for a load at
// V, 3 for a load at another index.
fn tn_slice(name: i64, what: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    mut i = 0
    while i < g_tn_sl_n {
        if my_str_eq(__mem_load(g_tn_sl + i * 32), name) == 1 {
            mut r = i
            mut i = g_tn_sl_n
        }
        mut i = i + 1
    }
    if r < 0 {
        if g_tn_sl_n >= 16 {
            mut r = tn_no()
            mut r = 0
        } else {
            mut r = g_tn_sl_n
            __mem_store(g_tn_sl + r * 32, name)
            __mem_store(g_tn_sl + r * 32 + 8, 0)
            __mem_store(g_tn_sl + r * 32 + 16, 0)
            __mem_store(g_tn_sl + r * 32 + 24, 0)
            mut g_tn_sl_n = g_tn_sl_n + 1
        }
    }
    if what == 1 { __mem_store(g_tn_sl + r * 32 + 8, 1) }
    if what >= 2 { __mem_store(g_tn_sl + r * 32 + 16, 1) }
    if what == 3 {
        __mem_store(g_tn_sl + r * 32 + 24, 1)
        mut g_tn_far = 1
    }
}

// 1 when the name is a slice of the function: a parameter or a local
// that is declared before the loop.
fn tn_outer_slice(name: i64) (r: i64)
{
    mut r = 0
    if tn_decl_find(name) < 0 {
        if var_lookup(name) >= 0 {
            if code_is_slice(dfvm_name_type(name)) == 1 { mut r = 1 }
        }
    }
}

// The expression nd without the conversions around it.
fn tn_bare(nd: i64) (r: i64)
{
    mut r = nd
    while r > 0 && ast_kind(r) == ND_CONV {
        mut r = ast_a(r)
    }
}

// 1 when the expression nd is V.
fn tn_is_v(nd: i64) (r: i64)
{
    let e: i64 = 0
    mut r = 0
    mut e = tn_bare(nd)
    if e > 0 {
        if ast_kind(e) == ND_IDENT {
            if my_str_eq(ast_val(e), g_tn_v) == 1 { mut r = 1 }
        }
    }
}

// The variables that the statements nd declare (tn_decl_add).  A slice
// that is no slice of frame() could be another name for memory of the
// function, and the variable of a for may be one from before the loop:
// with either the loop does not fit.
fn tn_decls(nd: i64) (r: i64)
{
    let s: i64 = 0
    let k: i64 = 0
    let b: i64 = 0
    let fm: i64 = 0
    mut s = nd
    while s > 0 {
        mut k = ast_kind(s)
        if k == ND_LIST {
            mut r = tn_decls(ast_a(s))
            mut s = ast_b(s)
        } else {
            if k == ND_LET {
                if ast_c(s) != 1 {
                    mut b = ast_b(s)
                    mut fm = 0
                    if b > 0 {
                        if ast_kind(b) == ND_MAKE_SLICE && ast_b(b) == 1 { mut fm = 1 }
                        // let v = if c { 1 } else { 2 }: the branches
                        // declare v again
                        if ast_kind(b) == ND_IF || ast_kind(b) == ND_MATCH { mut r = tn_decls(b) }
                    }
                    if fm == 0 && code_is_slice(type_code(ast_a(s))) == 1 { mut r = tn_no() }
                    mut r = tn_decl_add(ast_val(s), fm)
                }
            }
            if k == ND_IF {
                mut r = tn_decls(ast_b(s))
                mut r = tn_decls(ast_c(s))
            }
            if k == ND_WHILE {
                mut r = tn_decls(ast_b(s))
            }
            if k == ND_FOR {
                if var_lookup(ast_val(s)) >= 0 { mut r = tn_no() }
                mut r = tn_decl_add(ast_val(s), 0)
                mut r = tn_decls(ast_c(s))
            }
            mut s = 0
        }
    }
    mut r = 0
}

// 1 for the builtins a turn may call: they change nothing.
fn tn_builtin(name: i64) (r: i64)
{
    mut r = my_str_eq(name, "__popcount") + my_str_eq(name, "__clz") + my_str_eq(name, "__ctz")
    mut r = r + my_str_eq(name, "__prefetch") + my_str_eq(name, "__fsqrt") + my_str_eq(name, "sqrt")
}

// S[e], the node nd, as a value: a load from the slice S.
fn tn_index(nd: i64) (r: i64)
{
    let a: i64 = 0
    let name: i64 = 0
    let d: i64 = 0
    mut a = ast_a(nd)
    mut r = tn_expr(ast_b(nd))
    if ast_kind(a) != ND_IDENT {
        mut r = tn_no()
    } else {
        mut name = ast_val(a)
        mut d = tn_decl_find(name)
        if d >= 0 {
            // its own: only a slice of frame() is a slice here
            if __mem_load(g_tn_decl + d * 16 + 8) == 0 { mut r = tn_no() }
        } else if tn_outer_slice(name) == 1 {
            if tn_is_v(ast_b(nd)) == 1 {
                mut r = tn_slice(name, 2)
            } else {
                mut r = tn_slice(name, 3)
            }
        } else {
            mut r = tn_no()
        }
    }
    mut r = 0
}

// An expression of the body: it may read the variables of the body, V
// and the locals of the function, and load from slices.
fn tn_expr(nd: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let name: i64 = 0
    let w: i64 = 0
    let t: i64 = 0
    let done: i64 = 0
    mut r = 0
    if nd > 0 && g_tn_ok == 1 {
        mut k = ast_kind(nd)
        mut a = ast_a(nd)
        mut done = 0
        if k == ND_INT || k == ND_FLOAT { mut done = 1 }
        if k == ND_IDENT {
            mut done = 1
            mut name = ast_val(nd)
            if tn_decl_find(name) < 0 {
                // a local of the function (V too); a global may be
                // memory that a store of the loop reaches
                if var_lookup(name) < 0 { mut r = tn_no() }
            }
        }
        if k == ND_BINOP {
            mut done = 1
            mut r = tn_expr(a)
            mut r = tn_expr(ast_b(nd))
        }
        if k == ND_UNOP || k == ND_CONV {
            mut done = 1
            mut r = tn_expr(a)
        }
        if k == ND_INDEX {
            mut done = 1
            mut r = tn_index(nd)
        }
        if k == ND_FIELD {
            mut done = 1
            mut t = ty_at(a)
            if ast_kind(a) == ND_IDENT && t >= 0 && code_is_slice(type_code(t)) == 1 {
                // S.len and S.ptr: the words of the slice, no load
                mut name = ast_val(a)
                if tn_decl_find(name) < 0 && tn_outer_slice(name) == 0 { mut r = tn_no() }
            } else if t >= 0 && ty_kind(t) == TYK_STRUCT {
                // a field of a struct that is a value
                mut r = tn_expr(a)
            } else {
                mut r = tn_no()
            }
        }
        if k == ND_CALL {
            mut done = 1
            if tn_builtin(ast_val(nd)) == 0 { mut r = tn_no() }
            mut w = a
            while w > 0 {
                mut r = tn_expr(ast_a(w))
                mut w = ast_b(w)
            }
        }
        if k == ND_STRUCT_LIT {
            mut done = 1
            mut w = a
            while w > 0 {
                mut r = tn_expr(ast_b(ast_a(w)))
                mut w = ast_b(w)
            }
        }
        if k == ND_IF {
            // if as a value: its branches are statements
            mut done = 1
            mut r = tn_expr(a)
            mut r = tn_stmts(ast_b(nd), 0)
            mut r = tn_stmts(ast_c(nd), 0)
        }
        if done == 0 { mut r = tn_no() }
    }
    mut r = 0
}

// `mut NAME = VALUE` in the body (also NAME with an operator such as +=):
// of a variable of the body, or the step of V as the last statement.
fn tn_set(name: i64, value: i64, last: i64) (r: i64)
{
    let e: i64 = 0
    let d: i64 = 0
    let ok: i64 = 0
    mut d = tn_decl_find(name)
    if d >= 0 {
        if __mem_load(g_tn_decl + d * 16 + 8) == 1 { mut r = tn_no() }
        mut r = tn_expr(value)
    } else {
        mut ok = 0
        if last == 1 && my_str_eq(name, g_tn_v) == 1 {
            mut e = tn_bare(value)
            if e > 0 {
                if ast_kind(e) == ND_BINOP && ast_val(e) == '+' {
                    if tn_is_v(ast_a(e)) == 1 && ast_kind(tn_bare(ast_b(e))) == ND_INT {
                        mut g_tn_step = ast_val(tn_bare(ast_b(e)))
                        mut ok = 1
                    }
                }
            }
        }
        if ok == 0 { mut r = tn_no() }
    }
    mut r = 0
}

// The statements nd of the body; top is 1 for the body itself, whose
// last statement is the step of V.
fn tn_stmts(nd: i64, top: i64) (r: i64)
{
    let s: i64 = 0
    let one: i64 = 0
    let k: i64 = 0
    let p: i64 = 0
    let b: i64 = 0
    let name: i64 = 0
    let d: i64 = 0
    let last: i64 = 0
    let done: i64 = 0
    mut s = nd
    while s > 0 && g_tn_ok == 1 {
        if ast_kind(s) == ND_LIST {
            mut one = ast_a(s)
            mut s = ast_b(s)
        } else {
            mut one = s
            mut s = 0
        }
        mut last = 0
        if top == 1 && s == 0 { mut last = 1 }
        mut k = ast_kind(one)
        mut done = 0
        if k == ND_LIST {
            // a block
            mut done = 1
            mut r = tn_stmts(one, 0)
        }
        if k == ND_LET {
            mut done = 1
            mut b = ast_b(one)
            if ast_c(one) == 1 {
                mut r = tn_set(ast_val(one), b, last)
            } else if b > 0 {
                if ast_kind(b) != ND_MAKE_SLICE { mut r = tn_expr(b) } else if ast_b(b) != 1 { mut r = tn_no() }
            }
        }
        if k == ND_ASSIGN {
            mut done = 1
            mut p = ast_a(one)
            mut b = ast_b(one)
            if ast_kind(p) == ND_IDENT {
                mut r = tn_set(ast_val(p), b, last)
            } else if ast_kind(p) == ND_INDEX && ast_kind(ast_a(p)) == ND_IDENT {
                mut name = ast_val(ast_a(p))
                mut d = tn_decl_find(name)
                mut r = tn_expr(ast_b(p))
                mut r = tn_expr(b)
                if d >= 0 {
                    if __mem_load(g_tn_decl + d * 16 + 8) == 0 { mut r = tn_no() }
                } else if tn_outer_slice(name) == 1 && tn_is_v(ast_b(p)) == 1 {
                    mut r = tn_slice(name, 1)
                } else {
                    mut r = tn_no()
                }
            } else if ast_kind(p) == ND_FIELD && ast_kind(ast_a(p)) == ND_IDENT {
                // a field of a struct of the body
                mut d = tn_decl_find(ast_val(ast_a(p)))
                if d < 0 || ty_kind(ty_at(ast_a(p))) != TYK_STRUCT { mut r = tn_no() }
                mut r = tn_expr(b)
            } else {
                mut r = tn_no()
            }
        }
        if k == ND_IF {
            mut done = 1
            mut r = tn_expr(ast_a(one))
            mut r = tn_stmts(ast_b(one), 0)
            mut r = tn_stmts(ast_c(one), 0)
        }
        if k == ND_WHILE {
            mut done = 1
            if ast_c(one) != 0 { mut r = tn_no() }
            mut r = tn_expr(ast_a(one))
            mut g_tn_depth = g_tn_depth + 1
            mut r = tn_stmts(ast_b(one), 0)
            mut g_tn_depth = g_tn_depth - 1
        }
        if k == ND_FOR {
            mut done = 1
            // for NAME in A..B only: `for x in s` reads a slice
            if ast_b(one) == 0 { mut r = tn_no() }
            mut r = tn_expr(ast_a(one))
            mut r = tn_expr(ast_b(one))
            mut g_tn_depth = g_tn_depth + 1
            mut r = tn_stmts(ast_c(one), 0)
            mut g_tn_depth = g_tn_depth - 1
        }
        if k == ND_BREAK || k == ND_CONTINUE {
            mut done = 1
            if g_tn_depth == 0 { mut r = tn_no() }
        }
        if k == ND_CALL {
            mut done = 1
            mut r = tn_expr(one)
        }
        if done == 0 { mut r = tn_no() }
    }
    mut r = 0
}

// The name of V: the variable that the last statement of the body nd
// changes, 0 when there is none.
fn tn_last_name(nd: i64) (r: i64)
{
    let s: i64 = 0
    let one: i64 = 0
    mut r = 0
    mut s = nd
    mut one = 0
    while s > 0 {
        if ast_kind(s) == ND_LIST {
            mut one = ast_a(s)
            mut s = ast_b(s)
        } else {
            mut one = s
            mut s = 0
        }
    }
    if one > 0 {
        if ast_kind(one) == ND_LET {
            if ast_c(one) == 1 { mut r = ast_val(one) }
        }
        if ast_kind(one) == ND_ASSIGN {
            if ast_kind(ast_a(one)) == ND_IDENT { mut r = ast_val(ast_a(one)) }
        }
    }
}

// 1 when every comparison of the condition cond (joined by &&, as
// dfvm_hint_cond takes them) has V, or V plus a number, on its smaller
// side.
fn tn_cond(cond: i64) (r: i64)
{
    let op: i64 = 0
    let a: i64 = 0
    mut r = 0
    if cond > 0 {
        if ast_kind(cond) == ND_BINOP {
            mut op = ast_val(cond)
            if op == OP_AND_AND {
                mut r = tn_cond(ast_a(cond))
                if r == 1 { mut r = tn_cond(ast_b(cond)) }
            } else {
                mut a = ast_a(cond)
                if op == OP_GE || op == '>' { mut a = ast_b(cond) }
                mut a = tn_bare(a)
                if ast_kind(a) == ND_BINOP {
                    if ast_val(a) == '+' { mut a = tn_bare(ast_a(a)) }
                }
                mut r = tn_is_v(a)
            }
        }
    }
}

// 1 when the turns of the while loop with the condition cond and the
// body are independent but for the memory of its slices (see above);
// then g_tn_v, g_tn_step and the slices of g_tn_sl are those of the
// loop.
fn tn_check(cond: i64, body: i64) (r: i64)
{
    let i: i64 = 0
    if g_tn_decl == 0 {
        mut g_tn_decl = malloc(16384)
        mut g_tn_sl = malloc(512)
    }
    mut g_tn_ok = 1
    mut g_tn_step = 0
    mut g_tn_decl_n = 0
    mut g_tn_sl_n = 0
    mut g_tn_depth = 0
    mut g_tn_far = 0
    mut g_tn_v = tn_last_name(body)
    if g_tn_v == 0 {
        mut r = tn_no()
    } else {
        // V is a whole number of the function, declared before the loop
        if var_lookup(g_tn_v) < 0 { mut r = tn_no() }
        if g_tn_ok == 1 {
            if dfvm_name_type(g_tn_v) != 0 { mut r = tn_no() }
        }
    }
    if g_tn_ok == 1 {
        if tn_cond(cond) == 0 { mut r = tn_no() }
    }
    if g_tn_ok == 1 { mut r = tn_decls(body) }
    if g_tn_ok == 1 {
        if tn_decl_find(g_tn_v) >= 0 { mut r = tn_no() }
    }
    if g_tn_ok == 1 { mut r = tn_stmts(body, 1) }
    if g_tn_step != 1 && g_tn_step != 2 && g_tn_step != 4 && g_tn_step != 8 { mut r = tn_no() }
    // a slice that is stored into is read at its own element only
    mut i = 0
    while i < g_tn_sl_n {
        if __mem_load(g_tn_sl + i * 32 + 8) == 1 && __mem_load(g_tn_sl + i * 32 + 24) == 1 { mut r = tn_no() }
        mut i = i + 1
    }
    if g_tn_far == 0 { mut r = tn_no() }
    mut r = g_tn_ok
}

// The end of the slice name: its address plus its bytes.
fn tn_end(name: i64) (r: i64)
{
    let sz: i64 = 0
    mut sz = slice_elem_size(dfvm_name_type(name))
    mut r = dfvm_push_name(name)
    mut r = dfvm_push_name(sl_len_name(name))
    if sz > 1 {
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(INS_I64_MUL)
    }
    mut r = dfvm_ins(INS_I64_ADD)
}

// The code that computes FLAG of the loop that tn_check just took: 1
// when no slice that is stored into shares memory with another slice of
// the loop.  Returns the name of its local.
fn tn_flag() (r: string)
{
    let i: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let flag: string = 0
    mut g_tn_count = g_tn_count + 1
    mut flag = dfvm_sl_temp("__turns", g_tn_count)
    mut n = 0
    mut i = 0
    while i < g_tn_sl_n {
        if __mem_load(g_tn_sl + i * 32 + 8) == 1 {
            mut a = __mem_load(g_tn_sl + i * 32)
            mut j = 0
            while j < g_tn_sl_n {
                mut b = __mem_load(g_tn_sl + j * 32)
                // two slices that are both stored into are compared once
                if j != i && (__mem_load(g_tn_sl + j * 32 + 8) == 0 || j > i) {
                    // a ends at or before b, or b at or before a
                    mut r = tn_end(a)
                    mut r = dfvm_push_name(b)
                    mut r = dfvm_ins(INS_I64_LE_U)
                    mut r = tn_end(b)
                    mut r = dfvm_push_name(a)
                    mut r = dfvm_ins(INS_I64_LE_U)
                    mut r = dfvm_ins(INS_I64_OR)
                    if n > 0 { mut r = dfvm_ins(INS_I64_AND) }
                    mut n = n + 1
                }
                mut j = j + 1
            }
        }
        mut i = i + 1
    }
    if n == 0 { mut r = dfvm_ins_i64(1) }
    mut r = dfvm_assign(flag)
    mut r = flag
}

// ".turns V STEP FLAG", behind the .bound lines of the loop.
fn tn_line(flag: string) (r: i64)
{
    mut r = da_str("    .turns ")
    mut r = da_str(g_tn_v)
    mut r = da_ch(' ')
    mut r = da_int(g_tn_step)
    mut r = da_ch(' ')
    mut r = da_str(flag)
    mut r = da_ch('\n')
    mut r = 0
}
