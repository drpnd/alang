// alang self-hosting compiler (selfhost/parser.al): the syntax tree and the types.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Syntax tree nodes ===

fn store_node_fields(base: i64, kind: i64, val: i64, a: i64, b: i64, c: i64) (r: i64)
{
    __mem_store(g_ast_kind + base, kind)
    __mem_store(g_ast_val + base, val)
    __mem_store(g_ast_a + base, a)
    __mem_store(g_ast_b + base, b)
    __mem_store(g_ast_c + base, c)
    mut r = 0
}

fn emit_node(kind: i64, val: i64, a: i64, b: i64, c: i64) (r: i64)
{
    let base: i64 = 0
    if g_ast_count >= g_ast_cap { mut r = ast_grow() }
    mut base = g_ast_count * 8
    mut r = store_node_fields(base, kind, val, a, b, c)
    // the line of the last token the node took (the current token may
    // already stand on the next line)
    if g_tok_idx > 0 {
        __mem_store(g_ast_line + base, __mem_load(g_tok_line + (g_tok_idx - 1) * 8))
    } else {
        __mem_store(g_ast_line + base, cur_line())
    }
    mut g_ast_count = g_ast_count + 1
    mut r = g_ast_count - 1
}

// The fields of the node nd: its kind (ND_...), and what val, a, b and c
// hold for a node of that kind (parser/names.al says it for each).
fn ast_kind(nd: i64) (r: i64)
{
    mut r = __mem_load(g_ast_kind + nd * 8)
}

fn ast_val(nd: i64) (r: i64)
{
    mut r = __mem_load(g_ast_val + nd * 8)
}

fn ast_a(nd: i64) (r: i64)
{
    mut r = __mem_load(g_ast_a + nd * 8)
}

fn ast_b(nd: i64) (r: i64)
{
    mut r = __mem_load(g_ast_b + nd * 8)
}

fn ast_c(nd: i64) (r: i64)
{
    mut r = __mem_load(g_ast_c + nd * 8)
}

// Stores v in a field of the node nd.  The value comes first: making it
// can add nodes, which moves the tables (ast_grow).
fn put_kind(nd: i64, v: i64) (r: i64)
{
    __mem_store(g_ast_kind + nd * 8, v)
    mut r = 0
}

fn put_val(nd: i64, v: i64) (r: i64)
{
    __mem_store(g_ast_val + nd * 8, v)
    mut r = 0
}

fn put_name(nd: i64, name: string) (r: i64)
{
    __mem_store(g_ast_val + nd * 8, name)
    mut r = 0
}

fn put_a(nd: i64, v: i64) (r: i64)
{
    __mem_store(g_ast_a + nd * 8, v)
    mut r = 0
}

fn put_b(nd: i64, v: i64) (r: i64)
{
    __mem_store(g_ast_b + nd * 8, v)
    mut r = 0
}

fn put_c(nd: i64, v: i64) (r: i64)
{
    __mem_store(g_ast_c + nd * 8, v)
    mut r = 0
}

// The place of the source the node nd comes from (0 when unknown).
fn ast_line(nd: i64) (r: i64)
{
    mut r = 0
    if nd > 0 {
        if nd < g_ast_cap { mut r = __mem_load(g_ast_line + nd * 8) }
    }
}

// Where the statement nd starts: the place of its first token, or of its
// last one when that is not known.
fn ast_start(nd: i64) (r: i64)
{
    mut r = 0
    if nd > 0 && nd < g_ast_cap { mut r = __mem_load(g_ast_start + nd * 8) }
    if r == 0 { mut r = ast_line(nd) }
}

// The same without the file.
fn ast_num(nd: i64) (r: i64)
{
    mut r = line_of(ast_line(nd))
}

fn emit_int(val: i64) (r: i64)
{
    mut r = emit_node(ND_INT, val, 0, 0, 0)
}

fn emit_str(val: string) (r: i64)
{
    mut r = emit_node(ND_STR, val + 0, 0, 0, 0)
}

fn emit_ident(val: string) (r: i64)
{
    mut r = emit_node(ND_IDENT, val + 0, 0, 0, 0)
}

// A float literal: the bits of the nearest f64 and of the nearest f32 (as
// an f64; -1 when the literal is too large for an f32).
fn emit_float(bits64: i64, bits32: i64) (r: i64)
{
    mut r = emit_node(ND_FLOAT, bits64, bits32, 0, 0)
}

fn emit_binop(op: i64, left: i64, right: i64) (r: i64)
{
    mut r = emit_node(ND_BINOP, op, left, right, 0)
}

fn emit_unop(op: i64, operand: i64) (r: i64)
{
    mut r = emit_node(ND_UNOP, op, operand, 0, 0)
}

fn emit_call(name: string, first_arg: i64) (r: i64)
{
    mut r = emit_node(ND_CALL, name + 0, first_arg, 0, 0)
}

fn emit_field(name: string, obj: i64) (r: i64)
{
    mut r = emit_node(ND_FIELD, name + 0, obj, 0, 0)
}

fn emit_index(arr: i64, idx: i64) (r: i64)
{
    mut r = emit_node(ND_INDEX, 0, arr, idx, 0)
}

fn emit_assign(target: i64, val: i64) (r: i64)
{
    mut r = emit_node(ND_ASSIGN, 0, target, val, 0)
}

fn emit_let(name: string, ty: i64, init: i64) (r: i64)
{
    mut r = emit_node(ND_LET, name + 0, ty, init, 0)
}

fn emit_if(cond: i64, then_blk: i64, else_blk: i64) (r: i64)
{
    mut r = emit_node(ND_IF, 0, cond, then_blk, else_blk)
}

fn emit_while(cond: i64, body: i64) (r: i64)
{
    mut r = emit_node(ND_WHILE, 0, cond, body, 0)
}

fn emit_for(var_name: string, start: i64, end_val: i64, body: i64) (r: i64)
{
    mut r = emit_node(ND_FOR, var_name + 0, start, end_val, body)
}

fn emit_return(val: i64) (r: i64)
{
    mut r = emit_node(ND_RETURN, 0, val, 0, 0)
}

fn emit_yield(val: i64) (r: i64)
{
    mut r = emit_node(ND_YIELD, 0, val, 0, 0)
}

fn emit_await(val: i64) (r: i64)
{
    mut r = emit_node(ND_AWAIT, 0, val, 0, 0)
}

fn emit_break() (r: i64)
{
    mut r = emit_node(ND_BREAK, 0, 0, 0, 0)
}

fn emit_continue() (r: i64)
{
    mut r = emit_node(ND_CONTINUE, 0, 0, 0, 0)
}

fn emit_match(scrutinee: i64, first_case: i64) (r: i64)
{
    mut r = emit_node(ND_MATCH, 0, scrutinee, first_case, 0)
}

fn emit_func(name: string, params: i64, rets: i64, body: i64) (r: i64)
{
    if g_is_coro == 1 {
        mut r = emit_node(ND_CORO, name + 0, params, rets, body)
    } else {
        mut r = emit_node(ND_FUNC, name + 0, params, rets, body)
    }
}

fn emit_stmtlist(stmt: i64, next: i64) (r: i64)
{
    mut r = emit_node(ND_LIST, 0, stmt, next, 0)
}

// === Types ===
//
// A type is a number.  The small ones are the same in every program:
const TY_ANY = 0            // not known, and not checked
const TY_I8 = 1
const TY_U8 = 2
const TY_I16 = 3
const TY_U16 = 4
const TY_I32 = 5
const TY_U32 = 6
const TY_I64 = 7
const TY_U64 = 8
const TY_F32 = 9
const TY_F64 = 10
const TY_BF16 = 11          // an element of a slice only
const TY_BOOL = 12
const TY_STR = 13
const TY_INT = 14           // a whole number written in the source
const TY_FLOAT = 15         // a float written in the source
const TY_NONE = 16          // a call of a function without a result
const TY_SLICE = 16         // TY_SLICE + T, so 17 to 27, is the slice [T] of
const TY_SLICE_I8 = 17      //   the number T
const TY_SLICE_U8 = 18
const TY_SLICE_I16 = 19
const TY_SLICE_U16 = 20
const TY_SLICE_I32 = 21
const TY_SLICE_U32 = 22
const TY_SLICE_I64 = 23
const TY_SLICE_U64 = 24
const TY_SLICE_F32 = 25
const TY_SLICE_F64 = 26
const TY_SLICE_BF16 = 27
const TY_MSG = 28           // a message of lib/msg.al
const TY_FN = 29            // a function value
const TY_F32X8 = 40         // the vectors of a kernel fn, 256 bits each
const TY_I32X8 = 41         //   (vec_code)
const TY_I16X16 = 42
const TY_I8X32 = 43
//
// From 64 on are the types that the program makes, each with a kind in
// g_ty_kind and what it is made of in g_ty_a:
const TYK_NAME = 1          // a name that ty_resolve has not looked up
const TYK_STRUCT = 2        // a struct: its number
const TYK_ENUM = 3          // an enum: its number
const TYK_PTR = 4           // *T: T
const TYK_CHAN = 5          // chan<T>: T
const TYK_STREAM = 6        // stream<T>: T
const TYK_FN = 7            // a function or a closure: its syntax node
const TYK_PARAM = 8         // a type parameter of a generic declaration
const TYK_SLICE = 9         // [T]: T, when T is none of the numbers above
const TYK_APP = 10          // NAME<T1, T2>: its number (=== Generics ===)

// The kind of the type t, 0 for one that is the same in every program.
fn ty_kind(t: i64) (r: i64)
{
    mut r = 0
    if t >= 64 { mut r = __mem_load(g_ty_kind + t * 8) }
}

// What the type t is made of (T of chan<T> and of [T], the number of a
// struct, ...).
fn ty_of(t: i64) (r: i64)
{
    mut r = 0
    if t >= 64 { mut r = __mem_load(g_ty_a + t * 8) }
    if t >= TY_SLICE_I8 && t <= TY_SLICE_BF16 { mut r = t - TY_SLICE }
}

// A new type.
fn ty_new(kind: i64, a: i64, name: string) (r: i64)
{
    if g_ty_n >= g_ty_cap {
        mut g_ty_kind = grow_table(g_ty_kind, g_ty_cap * 8)
        mut g_ty_a = grow_table(g_ty_a, g_ty_cap * 8)
        mut g_ty_name = grow_table(g_ty_name, g_ty_cap * 8)
        mut g_ty_cap = g_ty_cap * 2
    }
    mut r = g_ty_n
    __mem_store(g_ty_kind + r * 8, kind)
    __mem_store(g_ty_a + r * 8, a)
    __mem_store(g_ty_name + r * 8, name)
    mut g_ty_n = g_ty_n + 1
}

// The type of the kind made of a, a new one when there is none yet.
fn ty_make(kind: i64, a: i64, name: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = 64
    while i < g_ty_n {
        if __mem_load(g_ty_kind + i * 8) == kind {
            if __mem_load(g_ty_a + i * 8) == a { mut r = i }
        }
        mut i = i + 1
    }
    if r == 0 { mut r = ty_new(kind, a, name) }
}

// The type that every program knows by this name, 0 for any other name.
fn ty_basic(name: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "i64") == 1 { mut r = TY_I64 }
    if my_str_eq(name, "i32") == 1 { mut r = TY_I32 }
    if my_str_eq(name, "i16") == 1 { mut r = TY_I16 }
    if my_str_eq(name, "i8") == 1 { mut r = TY_I8 }
    if my_str_eq(name, "u64") == 1 { mut r = TY_U64 }
    if my_str_eq(name, "u32") == 1 { mut r = TY_U32 }
    if my_str_eq(name, "u16") == 1 { mut r = TY_U16 }
    if my_str_eq(name, "u8") == 1 { mut r = TY_U8 }
    if my_str_eq(name, "f64") == 1 { mut r = TY_F64 }
    if my_str_eq(name, "f32") == 1 { mut r = TY_F32 }
    if my_str_eq(name, "bool") == 1 { mut r = TY_BOOL }
    if my_str_eq(name, "string") == 1 { mut r = TY_STR }
    if my_str_eq(name, "str") == 1 { mut r = TY_STR }
    if my_str_eq(name, "msg") == 1 { mut r = TY_MSG }
    if r == 0 { mut r = vec_code(name) }
}

// The name of the type t, for messages and for the graph of the program.
fn ty_name(t: i64) (r: string)
{
    mut r = "i64"
    if t == TY_I8 { mut r = "i8" }
    if t == TY_U8 { mut r = "u8" }
    if t == TY_I16 { mut r = "i16" }
    if t == TY_U16 { mut r = "u16" }
    if t == TY_I32 { mut r = "i32" }
    if t == TY_U32 { mut r = "u32" }
    if t == TY_U64 { mut r = "u64" }
    if t == TY_F32 { mut r = "f32" }
    if t == TY_F64 { mut r = "f64" }
    if t == TY_BF16 { mut r = "bf16" }
    if t == TY_BOOL { mut r = "bool" }
    if t == TY_STR { mut r = "string" }
    if t == TY_INT { mut r = "a whole number" }
    if t == TY_FLOAT { mut r = "a float" }
    if t == TY_NONE { mut r = "nothing" }
    if t == TY_MSG { mut r = "msg" }
    if t == TY_FN { mut r = "a function value" }
    if t >= TY_SLICE_I8 && t <= TY_SLICE_BF16 { mut r = slice_code_name(t) }
    if t >= TY_F32X8 && t <= TY_I8X32 { mut r = vec_code_name(t) }
    if t >= 64 { mut r = __mem_load(g_ty_name + t * 8) }
}

// The type named name at the current place: one that every program knows,
// a type parameter, or the struct or enum of that name, which may come
// later in the file (ty_resolve).
fn ty_named(name: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let r2: i64 = 0
    mut r = ty_basic(name)
    // Self in an impl block: its type (=== Methods ===)
    if r == 0 && g_impl_on == 1 && my_str_eq(name, "Self") == 1 { mut r = g_impl_ty }
    if r == 0 && g_gx_on == 1 { mut r = gn_subst(str_hash(name)) }
    if r == 0 {
        mut h = str_hash(name)
        while i < g_tp_n {
            if __mem_load(g_tp + i * 8) == h { mut r = ty_make(TYK_PARAM, h, h) }
            mut i = i + 1
        }
    }
    if r == 0 {
        if my_str_eq(name, "f16") + my_str_eq(name, "fp8") + my_str_eq(name, "fp4") > 0 {
            mut r2 = error_at(line, "this type is not built yet", name)
            mut r = TY_F32
        }
        if my_str_eq(name, "bf16") == 1 {
            mut r2 = error_at(line, "bf16 is a type of slice elements only ([bf16]); a bf16 value is read as an f32", 0)
            mut r = TY_F32
        }
        if my_str_eq(name, "chan") + my_str_eq(name, "stream") > 0 {
            mut r2 = error_at(line, "this type names the type of its values, as in chan<i64>", name)
            mut r = TY_I64
        }
    }
    // a copy of a generic function is read after ty_resolve
    if r == 0 && g_ty_done == 1 { mut r = ty_decl(h) }
    if r == 0 {
        mut r = ty_make(TYK_NAME, h, h)
    }
    // (the template of a copy has said it when the name means nothing)
    if ty_kind(r) == TYK_NAME && g_gx_on == 0 {
        if g_ty_use_n >= g_ty_use_cap {
            mut g_ty_use = grow_table(g_ty_use, g_ty_use_cap * 16)
            mut g_ty_use_cap = g_ty_use_cap * 2
        }
        __mem_store(g_ty_use + g_ty_use_n * 16, r)
        __mem_store(g_ty_use + g_ty_use_n * 16 + 8, line)
        mut g_ty_use_n = g_ty_use_n + 1
    }
}

// The type of the struct or the enum whose name has the hash h, 0 when
// there is none.
fn ty_decl(h: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    while k < g_st_count {
        if __mem_load(g_st_name + k * 8) == h { mut r = ty_make(TYK_STRUCT, k, h) }
        mut k = k + 1
    }
    mut k = 1
    while k <= g_enum_n {
        if __mem_load(g_en_name + k * 8) == h { mut r = ty_enum(k) }
        mut k = k + 1
    }
}

// After the whole program is read: what each name of a type means.  A
// name that is no struct and no enum is an error where it stands.
fn ty_resolve() (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    let h: i64 = 0
    let k: i64 = 0
    mut i = 64
    while i < g_ty_n {
        if __mem_load(g_ty_kind + i * 8) == TYK_NAME {
            mut h = __mem_load(g_ty_a + i * 8)
            mut k = 0
            while k < g_st_count {
                if __mem_load(g_st_name + k * 8) == h {
                    __mem_store(g_ty_kind + i * 8, TYK_STRUCT)
                    __mem_store(g_ty_a + i * 8, k)
                }
                mut k = k + 1
            }
            mut k = 1
            while k <= g_enum_n {
                if __mem_load(g_en_name + k * 8) == h {
                    __mem_store(g_ty_kind + i * 8, TYK_ENUM)
                    __mem_store(g_ty_a + i * 8, k)
                }
                mut k = k + 1
            }
        }
        mut i = i + 1
    }
    mut g_ty_done = 1
    // the copies of the generic structs and enums that the program names
    mut r = gt_flush()
    mut i = 0
    while i < g_ty_use_n {
        mut t = __mem_load(g_ty_use + i * 16)
        if ty_kind(t) == TYK_NAME {
            mut r = error_at(__mem_load(g_ty_use + i * 16 + 8), "there is no type of this name", ty_name(t))
        }
        mut i = i + 1
    }
    mut r = 0
}

// The type of the enum number e.
fn ty_enum(e: i64) (r: i64)
{
    mut r = ty_make(TYK_ENUM, e, __mem_load(g_en_name + e * 8))
}

// X<T>
fn ty_join(x: string, t: i64) (r: string)
{
    mut r = str_join(x, "<")
    mut r = str_join(r, ty_name(t))
    mut r = str_join(r, ">")
}

// Parse a type.  Returns its number, 0 when no type stands here.
fn parse_type_ext() (r: i64)
{
    let name: i64 = 0
    let line: i64 = 0
    let el: i64 = 0
    let r2: i64 = 0
    let args: i64 = 0
    let n: i64 = 0
    mut r = 0
    if is_kw(KW_FN) == 1 {
        mut r = parse_fn_type()
    } else if is_op('*') == 1 {
        // *T: the address of a T
        mut r2 = advance()
        mut el = need_type()
        mut r = ty_make(TYK_PTR, el, str_join("*", ty_name(el)))
    } else if is_op('[') == 1 {
        mut r = parse_slice_type()
    } else if cur_type() == TK_IDENT {
        mut name = cur_val()
        mut line = cur_line()
        mut r2 = advance()
        if is_op('<') == 1 {
            mut r2 = advance()
            mut el = need_type()
            if my_str_eq(name, "chan") + my_str_eq(name, "stream") > 0 {
                mut r2 = gt_close()
                if my_str_eq(name, "chan") == 1 { mut r = ty_make(TYK_CHAN, el, ty_join("chan", el)) }
                if my_str_eq(name, "stream") == 1 { mut r = ty_make(TYK_STREAM, el, ty_join("stream", el)) }
            } else {
                // NAME<T1, T2>: a copy of a generic struct or enum
                mut args = malloc(64 * 8)
                __mem_store(args, el)
                mut n = 1
                while is_op(',') == 1 {
                    mut r2 = advance()
                    mut el = need_type()
                    if n < 64 { __mem_store(args + n * 8, el) }
                    mut n = n + 1
                }
                mut r2 = gt_close()
                if n > 64 { mut n = 64 }
                mut r = gt_app(str_hash(name), args, n, line)
                if g_tp_n > 0 && g_gx_on == 0 { gt_use(r, line) }
            }
        }
        if r == 0 { mut r = ty_named(name, line) }
    }
}

// fn(T, U) (R): the type of a function value that takes a T and a U and
// gives an R (fn(T) gives nothing).  A function node without a body (kind
// 19) stands for it, as the node of a closure or a function does for the
// type of a value that the compiler knows (TYK_FN): a call through a
// variable of the type is checked and converted as a call of that function.
fn parse_fn_type() (r: i64)
{
    let params: i64 = 0
    let rets: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let t: i64 = 0
    let n: i64 = 0
    let done: i64 = 0
    let line: i64 = 0
    let text: string = 0
    let nd: i64 = 0
    mut line = cur_line()
    mut r = advance()
    mut text = "fn("
    mut r = expect_op('(', "expected ( after fn in a function type, as in fn(i64) (f64)")
    while done == 0 {
        if is_op(')') == 1 || cur_type() == TK_EOF {
            mut done = 1
        } else {
            mut t = need_type()
            mut w = emit_stmtlist(emit_param("_", t), 0)
            if params == 0 { mut params = w } else { put_b(last, w) }
            mut last = w
            if n > 0 { mut text = str_join(text, ", ") }
            mut text = str_join(text, ty_name(t))
            mut n = n + 1
            if is_op(',') == 1 {
                mut r = advance()
            } else if is_op(')') == 0 {
                mut r = unexpected("expected , or ) after a type of a parameter of the function type")
                mut done = 1
            }
        }
    }
    mut r = expect_op(')', "expected ) after the types of the parameters")
    mut text = str_join(text, ")")
    if is_op('(') == 1 && cur_line() == line {
        // its result, one type in parentheses
        mut r = advance()
        mut t = need_type()
        mut rets = emit_stmtlist(emit_param("r", t), 0)
        mut text = str_join(str_join(str_join(text, " ("), ty_name(t)), ")")
        if is_op(',') == 1 {
            mut r = unexpected("a function value gives one result; a function of the program may give several")
        }
        mut r = expect_op(')', "expected ) after the type of the result")
    }
    mut nd = emit_node(ND_FUNC, "fn" + 0, params, rets, 0)
    mut r = ty_new(TYK_FN, nd, text)
}

// 1 when a function value of the node f (a function, a closure or a
// function type) may go where one of the node g is wanted: as many
// parameters, of the same types (a closure's parameter without a type
// fits any), and the same result.
fn fn_sig_fits(f: i64, g: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let ta: i64 = 0
    let tb: i64 = 0
    mut r = 1
    mut a = ast_a(f)
    mut b = ast_a(g)
    while a > 0 && b > 0 {
        mut ta = extract_type(a)
        mut tb = extract_type(b)
        if ta != tb && ta != 0 && tb != 0 && ty_is_any(ta) == 0 && ty_is_any(tb) == 0 {
            if ty_kind(ta) == TYK_FN && ty_kind(tb) == TYK_FN {
                if fn_sig_fits(ty_of(tb), ty_of(ta)) == 0 { mut r = 0 }
            } else {
                mut r = 0
            }
        }
        mut a = extract_next(a)
        mut b = extract_next(b)
    }
    if a > 0 || b > 0 { mut r = 0 }
    mut ta = fn_sig_result(f)
    mut tb = fn_sig_result(g)
    if ta != tb && ty_is_any(ta) == 0 && ty_is_any(tb) == 0 {
        // a whole number of the source that a closure gives is an i64
        if ta == TY_INT && ty_is_int(tb) == 1 { mut ta = tb }
        if tb == TY_INT && ty_is_int(ta) == 1 { mut tb = ta }
        if ty_kind(ta) == TYK_FN && ty_kind(tb) == TYK_FN {
            if fn_sig_fits(ty_of(ta), ty_of(tb)) == 1 { mut tb = ta }
        }
        if ta != tb { mut r = 0 }
    }
}

// The text of the type of the function, closure or function type f, as
// fn(i64, f64) (f64), for messages.
fn fn_sig_text(f: i64) (r: string)
{
    let a: i64 = 0
    let t: i64 = 0
    let n: i64 = 0
    mut r = "fn("
    mut a = ast_a(f)
    while a > 0 {
        if n > 0 { mut r = str_join(r, ", ") }
        mut t = extract_type(a)
        if t == 0 { mut r = str_join(r, "_") } else { mut r = str_join(r, ty_name(t)) }
        mut n = n + 1
        mut a = extract_next(a)
    }
    mut r = str_join(r, ")")
    mut t = fn_sig_result(f)
    if t != TY_NONE && ty_is_any(t) == 0 { mut r = str_join(str_join(str_join(r, " ("), ty_name(t)), ")") }
}

// The type of the result of the function, closure or function type f.
fn fn_sig_result(f: i64) (r: i64)
{
    if ast_kind(f) == ND_CLOSURE {
        mut r = ty_at(ast_c(f))
        if r < 0 { mut r = TY_ANY }
    } else {
        mut r = ck_ret_type(ast_b(f))
    }
}

// A slice type, [T]: an address and a length of elements of type T.
fn parse_slice_type() (r: i64)
{
    let line: i64 = 0
    let r2: i64 = 0
    let bf: i64 = 0
    mut line = cur_line()
    mut r = advance()
    if cur_type() == TK_IDENT { mut bf = my_str_eq(cur_val(), "bf16") }
    if bf == 1 {
        mut r = advance()
        mut r = TY_BF16
    } else {
        mut r = need_type()
    }
    if code_is_vec(r) == 1 {
        mut r2 = error_at(line, "a vector is a local of a kernel fn only, not an element of a slice", ty_name(r))
        mut r = TY_I64
    }
    mut r = ty_slice(r)
    if is_op(']') == 1 {
        mut r2 = advance()
    } else {
        mut r2 = error_at(line, "expected ] after the element type of a slice", 0)
    }
}

// The type [T] of the type t.
fn ty_slice(t: i64) (r: i64)
{
    let s: string = 0
    if t >= TY_I8 && t <= TY_BF16 {
        mut r = TY_SLICE + t
    } else {
        mut s = str_join("[", ty_name(t))
        mut r = ty_make(TYK_SLICE, t, str_join(s, "]"))
    }
}

// 1 for make and 2 for view, the two ways to get a slice, and 3 for
// frame, a slice in the frame of a kernel fn; 0 for any other name.
fn slice_form(name: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "make") == 1 { mut r = 1 }
    if my_str_eq(name, "view") == 1 { mut r = 2 }
    if my_str_eq(name, "frame") == 1 { mut r = 3 }
}

// make([T], n): a new slice of n elements of type T, all 0 (node ND_MAKE_SLICE,
// the type code and n).  view([T], address, n): the n elements of type T
// at the address (node ND_VIEW, the type code, the address and n).
// frame([T], N): a new slice of N elements, all 0, in the frame of a
// kernel fn (node ND_MAKE_SLICE with b 1).  The ( is read; the [ is next.
fn parse_slice_form(form: i64) (r: i64)
{
    let ty: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let line: i64 = 0
    let r2: i64 = 0
    mut line = cur_line()
    mut ty = parse_type_ext()
    mut r2 = expect_op(',', "expected , after the type of make or view")
    mut a = parse_expr()
    if form == 2 {
        if is_op(',') == 1 {
            mut r2 = advance()
            mut b = parse_expr()
        } else {
            mut r2 = error_at(line, "view takes a slice type, an address and a length", 0)
        }
    }
    if is_op(')') == 1 {
        mut r2 = advance()
    } else {
        mut r2 = error_at(line, "expected ) after the arguments of make, view or frame", 0)
    }
    if form == 3 {
        mut r = emit_node(ND_MAKE_SLICE, type_code(ty), a, 1, 0)
    } else {
        mut r = emit_node(28 + form, type_code(ty), a, b, 0)
    }
    __mem_store(g_ast_line + r * 8, line)
}

// A parameter: its name and its type.
fn emit_param(name: string, ty: i64) (r: i64)
{
    mut r = emit_node(ND_PARAM, name + 0, ty, 0, 0)
}
