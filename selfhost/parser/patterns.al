// alang self-hosting compiler (selfhost/parser.al): patterns.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Patterns ===
//
// A pattern of a match, of if let, while let and let ... else is a tree of
// nodes ND_PAT (names.al, PT_): _, a name, a literal, a range of numbers,
// a variant with the patterns of its values, a struct with patterns of
// its fields, and alternatives with | between them.  An arm may have a
// guard, if COND after its pattern.
//
//   match s {
//       Rect(w, h) if w == h => square(w),
//       Rect(w, _) | Line(w) => wide(w),
//       Circle(0) => dot(),
//       Circle(r) => round(r),
//       Text { size: 1..=9, .. } => small(),
//       _ => other(),
//   }
//
// The parser (parse_pattern) keeps the arms of the forms that match had
// before, _, a literal, NAME and NAME(v), in the old shape of the node
// ND_CASE, and a match made of them is checked and written as before.
// Any other arm keeps its pattern in field c of the ND_CASE and its guard
// in field a; the pass "Names and types" then makes every arm of that
// match such an arm (pt_ck_match), finds what each name means, the types
// and the bindings, and checks that every value has an arm and that every
// arm can run (the algorithm of Maranget, "Warnings for pattern
// matching": pt_useful).  dfvm_match writes such a match with pt_emit:
// the value lies in the hidden locals __dfvm_mN, and every pattern
// compares the words at its place in them.
//
// if let P = E { A } else { B } is the match { P => A, _ => B }, and
// while let P = E { A } the loop of { P => A, _ => break }; that arm _ is
// never one that cannot run (g_pt_quiet).  let P = E else { B } is the
// match whose field c is 2: the names of P are variables after it, and B
// leaves (return, break or continue); let P = E (c 3) takes a pattern
// that every value fits.
//
// A variant may hold several values, Rect(i64, i64): they are the fields
// 0, 1, ... of a struct of the compiler named ENUM.VARIANT (pt_tuple_type),
// so Rect(3, 4) is the variant of the struct value { 0: 3, 1: 4 }
// (pt_tuple_args) and an enum value keeps its layout.

let g_pt_nvs: i64 = 0       // the variants with several values: how many
let g_pt_quiet: i64 = 0     // the arms _ of if let, while let, let else
let g_pt_reuse: i64 = -1    // the first variable of the first alternative
                            //   of a |, whose names the others take again
let g_pt_seen: i64 = 0      // how many of them an alternative took
let g_pt_key: i64 = 0       // the key of the constructor of pt_ctor
let g_pt_count: i64 = 0     // the rows that pt_expand, pt_spec and
                            //   pt_default give
let g_pt_err: i64 = 0       // 1 after an error in the patterns of a match

// A node of a pattern of the kind PT_..., at the line of the token before.
fn pt_node(kind: i64, a: i64, b: i64, c: i64) (r: i64)
{
    mut r = emit_node(ND_PAT, kind, a, b, c)
}

// 1 when the arm c (ND_CASE) has a pattern of nodes ND_PAT.
fn pt_rich(c: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0
    mut p = ast_field(c, g_ast_c)
    if p > 0 {
        if ast_field(p, g_ast_kind) == ND_PAT { mut r = 1 }
    }
}

// The number of values of the variant v (from the tables of enums): 0
// with none, 1 with one, n with several.
fn pt_nv(v: i64) (r: i64)
{
    mut r = 0
    if v >= 0 {
        if __mem_load(g_enum_has_arg + v * 8) == 1 { mut r = 1 }
        if g_pt_nvs != 0 {
            if eg_mget(g_pt_nvs, v + 1) > 1 { mut r = eg_mget(g_pt_nvs, v + 1) }
        }
    }
}

// --- reading patterns -------------------------------------------------------

// A pattern: one or more alternatives with | between them.
fn parse_pat() (r: i64)
{
    let w: i64 = 0
    let last: i64 = 0
    let p: i64 = 0
    let e: i64 = 0
    mut r = parse_pat_one()
    if is_op('|') == 1 {
        mut w = emit_stmtlist(r, 0)
        mut last = w
        mut r = pt_node(PT_OR, 0, w, 0)
        while is_op('|') == 1 {
            mut e = advance()
            mut p = emit_stmtlist(parse_pat_one(), 0)
            __mem_store(g_ast_b + last * 8, p)
            mut last = p
        }
    }
}

// One alternative of a pattern.
fn parse_pat_one() (r: i64)
{
    let name: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    let incl: i64 = 0
    let e: i64 = 0
    let line: i64 = 0
    mut line = cur_line()
    mut r = 0
    if cur_type() == TK_IDENT {
        mut name = cur_val()
        mut e = advance()
        if my_str_eq(name, "_") == 1 {
            mut r = pt_node(PT_ANY, 0, 0, 0)
        } else if bool_literal(name) >= 0 {
            mut r = pt_node(PT_LIT, emit_name(name), 0, 0)
        } else if is_op('(') == 1 {
            mut e = advance()
            mut r = pt_node(PT_VARIANT, name, pt_list(), 0)
        } else if is_op('{') == 1 {
            mut r = pt_struct(name)
        } else {
            mut r = pt_node(PT_NAME, name, 0, 0)
        }
    } else if is_op('(') == 1 {
        mut e = advance()
        mut r = parse_pat()
        mut e = expect_op(')', "expected ) after the pattern")
    } else if cur_type() == TK_FLOAT {
        mut e = unexpected("a float is no pattern: compare it in a guard, as in x if x < 0.5 =>")
        mut e = advance()
        mut r = pt_node(PT_ANY, 0, 0, 0)
    } else {
        mut lo = pt_literal()
        if lo > 0 && is_op(OP_DOT_DOT) == 1 {
            mut e = advance()
            if is_op('=') == 1 && __mem_load(g_tok_end + (g_tok_idx - 1) * 8) == __mem_load(g_tok_pos + g_tok_idx * 8) {
                mut e = advance()
                mut incl = 1
            }
            mut hi = pt_literal()
            if hi == 0 {
                mut e = unexpected("expected the last number of the range, as in '0'..='9'")
                mut hi = lo
            }
            mut r = pt_node(PT_RANGE, lo, hi, incl)
        } else if lo > 0 {
            mut r = pt_node(PT_LIT, lo, 0, 0)
        } else {
            mut e = unexpected("expected a pattern: _, a name, a variant of an enum, a struct, a number, a character, a string or a range")
            mut r = pt_node(PT_ANY, 0, 0, 0)
            if is_op(OP_FAT_ARROW) == 0 && is_op('}') == 0 && is_op('=') == 0 && cur_type() != TK_EOF { mut e = advance() }
        }
    }
    __mem_store(g_ast_line + r * 8, line)
}

// A number, a character or a string of a pattern (a number may have a -
// in front): its node, 0 when there is none here.
fn pt_literal() (r: i64)
{
    let neg: i64 = 0
    let v: i64 = 0
    let e: i64 = 0
    mut r = 0
    if is_op('-') == 1 && __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_INT {
        mut e = advance()
        mut neg = 1
    }
    if cur_type() == TK_INT {
        mut v = cur_val()
        if neg == 1 { mut v = 0 - v }
        mut r = emit_int(v)
        mut e = advance()
    } else if cur_type() == TK_STR && neg == 0 {
        mut r = emit_str(cur_val())
        mut e = advance()
    }
}

// The patterns of a variant after its (, up to and with the ): their list.
fn pt_list() (r: i64)
{
    let last: i64 = 0
    let w: i64 = 0
    let e: i64 = 0
    let done: i64 = 0
    mut r = 0
    while done == 0 && is_op(')') == 0 && cur_type() != TK_EOF {
        mut w = emit_stmtlist(parse_pat(), 0)
        if r == 0 {
            mut r = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        if is_op(',') == 1 {
            mut e = advance()
        } else {
            mut done = 1
        }
    }
    mut e = expect_op(')', "expected , or ) after a pattern of the values of a variant")
}

// NAME { FIELD: PATTERN, FIELD, .. }: the { is next.  A field without a
// pattern takes its value under its own name.
fn pt_struct(name: i64) (r: i64)
{
    let last: i64 = 0
    let w: i64 = 0
    let e: i64 = 0
    let f: i64 = 0
    let p: i64 = 0
    let rest: i64 = 0
    let done: i64 = 0
    let first: i64 = 0
    mut e = advance()
    while done == 0 && is_op('}') == 0 && cur_type() != TK_EOF {
        if is_op(OP_DOT_DOT) == 1 {
            mut e = advance()
            mut rest = 1
            if is_op('}') == 0 { mut e = unexpected("the .. of a struct pattern stands at its end") }
            mut done = 1
        } else if cur_type() == TK_IDENT {
            mut f = cur_val()
            mut e = advance()
            if is_op(':') == 1 {
                mut e = advance()
                mut p = parse_pat()
            } else {
                mut p = pt_node(PT_BIND, f, 0, 0)
            }
            mut w = emit_stmtlist(pt_node(PT_FIELD, f, p, 0), 0)
            if first == 0 {
                mut first = w
            } else {
                __mem_store(g_ast_b + last * 8, w)
            }
            mut last = w
            if is_op(',') == 1 {
                mut e = advance()
            } else {
                mut done = 1
            }
        } else {
            mut e = unexpected("expected the name of a field, or .., in a struct pattern")
            mut done = 1
        }
    }
    mut e = expect_op('}', "expected , or } after a field of a struct pattern")
    mut r = pt_node(PT_STRUCT, name, first, rest)
}

// The arm of a match (ND_CASE) of the pattern p and the guard g (0 for
// none), without its body: in the old shape when the pattern is one of
// the forms that match had before (see parse_pattern).
fn pt_case(p: i64, g: i64) (r: i64)
{
    let k: i64 = 0
    let s: i64 = 0
    let lit: i64 = 0
    let text: string = 0
    mut r = 0
    mut k = ast_field(p, g_ast_val)
    if g == 0 {
        if k == PT_ANY {
            mut r = emit_node(ND_CASE, "_" + 0, 0, 0, 0 - 1)
        } else if k == PT_LIT {
            mut lit = ast_field(p, g_ast_a)
            if ast_field(lit, g_ast_kind) == ND_STR {
                mut text = ast_field(lit, g_ast_val)
            } else if ast_field(lit, g_ast_a) == 1 && ast_field(lit, g_ast_val) == 1 {
                mut text = "true"
            } else if ast_field(lit, g_ast_a) == 1 {
                mut text = "false"
            } else if ast_field(lit, g_ast_val) < 0 {
                mut text = str_join("-", int_text(0 - ast_field(lit, g_ast_val)))
            } else {
                mut text = int_text(ast_field(lit, g_ast_val))
            }
            mut r = emit_node(ND_CASE, text + 0, 0, 0, lit)
        } else if k == PT_NAME {
            mut r = emit_node(ND_CASE, ast_field(p, g_ast_a), 0, 0, 0)
        } else if k == PT_VARIANT && ast_field(p, g_ast_b) > 0 {
            if ast_field(ast_field(p, g_ast_b), g_ast_b) == 0 {
                mut s = ast_field(ast_field(p, g_ast_b), g_ast_a)
                if ast_field(s, g_ast_val) == PT_ANY {
                    mut r = emit_node(ND_CASE, ast_field(p, g_ast_a), 0, 0, 0)
                } else if ast_field(s, g_ast_val) == PT_NAME {
                    mut r = emit_node(ND_CASE, ast_field(p, g_ast_a), ast_field(s, g_ast_a), 0, 0)
                }
            }
        }
    }
    if r == 0 { mut r = emit_node(ND_CASE, "(pattern)" + 0, g, 0, p) }
    __mem_store(g_ast_line + r * 8, ast_line(p))
}

// The arm _ that if let, while let and let ... else add, with the body
// b: never one that cannot run.
fn pt_rest_case(b: i64, line: i64) (r: i64)
{
    let e: i64 = 0
    mut r = emit_node(ND_CASE, "_" + 0, 0, b, 0 - 1)
    __mem_store(g_ast_line + r * 8, line)
    if g_pt_quiet == 0 { mut g_pt_quiet = eg_mnew() }
    mut e = eg_mput(g_pt_quiet, r, 1)
}

// if let P = E { A } else ...: the word if is behind, let is next.
fn parse_if_let() (r: i64)
{
    let p: i64 = 0
    let e: i64 = 0
    let then_blk: i64 = 0
    let else_blk: i64 = 0
    let c: i64 = 0
    let line: i64 = 0
    let start: i64 = 0
    let x: i64 = 0
    mut line = cur_line()
    mut x = advance()
    mut p = parse_pat()
    mut x = expect_op('=', "expected = after the pattern of if let")
    mut e = parse_expr()
    mut then_blk = parse_block()
    if is_kw(KW_ELSE) == 1 {
        mut x = advance()
        if is_kw(KW_IF) == 1 {
            mut start = cur_line()
            mut else_blk = parse_if()
            if else_blk > 0 && else_blk < g_ast_cap { __mem_store(g_ast_start + else_blk * 8, start) }
            mut else_blk = emit_stmtlist(else_blk, 0)
        } else {
            mut else_blk = parse_block()
        }
    }
    mut c = pt_case(p, 0)
    __mem_store(g_ast_b + c * 8, then_blk)
    mut r = emit_match(e, emit_stmtlist(c, emit_stmtlist(pt_rest_case(else_blk, line), 0)))
    __mem_store(g_ast_line + r * 8, line)
}

// while let P = E { BODY }: a loop of the match { P => BODY, _ => break }.
// The word while is behind, let is next.
fn parse_while_let() (r: i64)
{
    let p: i64 = 0
    let e: i64 = 0
    let body: i64 = 0
    let c: i64 = 0
    let m: i64 = 0
    let line: i64 = 0
    let saved_bool: i64 = 0
    let x: i64 = 0
    mut line = cur_line()
    mut x = advance()
    mut p = parse_pat()
    mut x = expect_op('=', "expected = after the pattern of while let")
    mut e = parse_expr()
    mut saved_bool = g_bool_var_count
    mut body = parse_body()
    mut g_bool_var_count = saved_bool
    mut c = pt_case(p, 0)
    __mem_store(g_ast_b + c * 8, body)
    mut m = emit_match(e, emit_stmtlist(c, emit_stmtlist(pt_rest_case(emit_stmtlist(emit_break(), 0), line), 0)))
    __mem_store(g_ast_line + m * 8, line)
    mut r = emit_while(emit_node(ND_INT, 1, 1, 0, 0), emit_stmtlist(m, 0))
    __mem_store(g_ast_line + r * 8, line)
}

// 1 when the let at the current token takes a pattern: let NAME( or
// let NAME {.
fn pt_let_starts() (r: i64)
{
    let t: i64 = 0
    mut r = 0
    mut t = g_tok_idx + 1
    if __mem_load(g_tok_type + t * 8) == TK_IDENT {
        if tok_is_op(t + 1, '(') + tok_is_op(t + 1, '{') > 0 { mut r = 1 }
    }
}

// let P = E else { B } and let P = E: the word let is next.  The match
// has 2 (with else) or 3 in its field c.
fn parse_let_pattern() (r: i64)
{
    let p: i64 = 0
    let e: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let w: i64 = 0
    let line: i64 = 0
    let x: i64 = 0
    let form: i64 = 0
    mut line = cur_line()
    mut x = advance()
    mut p = parse_pat()
    mut x = expect_op('=', "expected = after the pattern of let")
    mut e = parse_expr()
    mut form = 3
    mut c = pt_case(p, 0)
    mut w = emit_stmtlist(c, 0)
    if is_kw(KW_ELSE) == 1 {
        mut x = advance()
        mut b = parse_block()
        mut form = 2
        mut w = emit_stmtlist(c, emit_stmtlist(pt_rest_case(b, line), 0))
    }
    mut r = emit_match(e, w)
    __mem_store(g_ast_c + r * 8, form)
    __mem_store(g_ast_line + r * 8, line)
}

// --- variants with several values ------------------------------------------

// The struct of the compiler that holds the n values (of the types at
// tys) of the variant vname of the enum ename: ENUM.VARIANT, with the
// fields 0, 1, ...  Its type.
fn pt_tuple_type(ename: string, vname: string, tys: i64, n: i64, line: i64) (r: i64)
{
    let first: i64 = 0
    let i: i64 = 0
    let s: string = 0
    let e: i64 = 0
    mut first = g_sf_count
    while i < n {
        mut e = sf_add(int_text(i), __mem_load(tys + i * 8))
        mut i = i + 1
    }
    mut s = str_hash(str_join(str_join(ename, "."), vname))
    mut e = st_add(s, first, line)
    mut r = ty_make(TYK_STRUCT, g_st_count - 1, s)
}

// The variant number v (the last one added) holds n values.
fn pt_tuple_note(v: i64, n: i64) (r: i64)
{
    mut r = 0
    if n > 1 {
        if g_pt_nvs == 0 { mut g_pt_nvs = eg_mnew() }
        mut r = eg_mput(g_pt_nvs, v + 1, n)
    }
}

// The call nd of the variant v, which holds several values, with the
// arguments args: they become one value of the struct of the variant
// (pt_tuple_type), the one argument of the call.  Returns the new list
// of arguments.
fn pt_tuple_args(nd: i64, v: i64, args: i64, line: i64) (r: i64)
{
    let n: i64 = 0
    let w: i64 = 0
    let last: i64 = 0
    let f: i64 = 0
    let first: i64 = 0
    let lit: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    mut r = args
    mut w = args
    while w > 0 {
        mut n = n + 1
        mut w = ast_field(w, g_ast_b)
    }
    mut t = __mem_load(g_enum_ty + v * 8)
    if n != pt_nv(v) {
        mut e = error_at(line, str_join(str_join("this variant holds ", int_text(pt_nv(v))), " values: NAME(A, B, ...)"), ast_field(nd, g_ast_val))
        mut w = args
        while w > 0 {
            mut e = ck_value(ast_field(w, g_ast_a))
            mut w = ast_field(w, g_ast_b)
        }
        // one value of the struct, all 0, so that no more is said
        mut lit = emit_node(ND_STRUCT_LIT, __mem_load(g_st_name + ty_of(t) * 8), 0, 0, 0)
        __mem_store(g_ast_line + lit * 8, line)
        mut r = emit_stmtlist(lit, 0)
        mut e = put_a(nd, r)
    } else {
        mut w = args
        mut n = 0
        while w > 0 {
            mut f = emit_stmtlist(emit_assign(emit_ident(int_text(n)), ast_field(w, g_ast_a)), 0)
            if first == 0 {
                mut first = f
            } else {
                __mem_store(g_ast_b + last * 8, f)
            }
            mut last = f
            mut n = n + 1
            mut w = ast_field(w, g_ast_b)
        }
        mut lit = emit_node(ND_STRUCT_LIT, __mem_load(g_st_name + ty_of(t) * 8), first, 0, 0)
        __mem_store(g_ast_line + lit * 8, line)
        mut r = emit_stmtlist(lit, 0)
        mut e = put_a(nd, r)
    }
}

// The type of the field number i of the struct of type t.
fn pt_field_ty(t: i64, i: i64) (r: i64)
{
    mut r = __mem_load(g_sf_ty + (__mem_load(g_st_first + ty_of(t) * 8) + i) * 8)
}

// Its place in the struct, in bytes.
fn pt_field_off(t: i64, i: i64) (r: i64)
{
    let e: i64 = 0
    mut e = st_size(ty_of(t))
    mut r = __mem_load(g_sf_off + (__mem_load(g_st_first + ty_of(t) * 8) + i) * 8)
}

// The number of fields of the struct of type t.
fn pt_nfields(t: i64) (r: i64)
{
    mut r = __mem_load(g_st_n + ty_of(t) * 8)
}

// The type of the value number i of the variant v (0 for the one value).
fn pt_value_ty(v: i64, i: i64) (r: i64)
{
    mut r = __mem_load(g_enum_ty + v * 8)
    if pt_nv(v) > 1 { mut r = pt_field_ty(r, i) }
}

// --- names and types ---------------------------------------------------------

// 1 when the match nd needs the patterns of this part: an arm with a
// pattern of its own, a name that binds the value (a name that is no
// variant and no constant, with a small letter), a variant whose name in
// parentheses is a variant or a constant, or one name for the values of
// a variant that holds several; and every let of a pattern.
fn pt_match_rich(nd: i64) (r: i64)
{
    let w: i64 = 0
    let c: i64 = 0
    let name: i64 = 0
    let b: i64 = 0
    mut r = 0
    if ast_field(nd, g_ast_c) >= 2 { mut r = 1 }
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        if pt_rich(c) == 1 {
            mut r = 1
        } else if ast_field(c, g_ast_c) == 0 {
            mut name = ast_field(c, g_ast_val)
            mut b = ast_field(c, g_ast_a)
            if b == 0 && eg_mget(g_ck_vars, str_hash(name)) < 0 && const_find(name) < 0 && pt_small(name) == 1 { mut r = 1 }
            if b != 0 {
                if eg_mget(g_ck_vars, str_hash(b)) >= 0 || const_find(b) >= 0 { mut r = 1 }
                if pt_nv(eg_mget(g_ck_vars, str_hash(name))) > 1 { mut r = 1 }
            }
        }
        mut w = ast_field(w, g_ast_b)
    }
}

// 1 when the name begins with a small letter or _ (a name that binds).
fn pt_small(name: string) (r: i64)
{
    let c: i64 = 0
    mut r = 0
    mut c = __byte_load(name, 0)
    if c >= 'a' && c <= 'z' || c == '_' { mut r = 1 }
}

// The pattern of the arm c in the old shape (see pt_case), as nodes.
fn pt_of_case(c: i64) (r: i64)
{
    let what: i64 = 0
    let b: i64 = 0
    let s: i64 = 0
    mut what = ast_field(c, g_ast_c)
    if what == 0 - 1 {
        mut r = pt_node(PT_ANY, 0, 0, 0)
    } else if what > 0 {
        mut r = pt_node(PT_LIT, what, 0, 0)
    } else {
        mut b = ast_field(c, g_ast_a)
        if b == 0 {
            mut r = pt_node(PT_NAME, ast_field(c, g_ast_val), 0, 0)
        } else {
            mut s = pt_node(PT_NAME, b, 0, 0)
            __mem_store(g_ast_line + s * 8, ast_line(c))
            mut r = pt_node(PT_VARIANT, ast_field(c, g_ast_val), emit_stmtlist(s, 0), 0)
        }
    }
    __mem_store(g_ast_line + r * 8, ast_line(c))
}

// The match nd of patterns (pt_match_rich) on a value of the type t: the
// names, the types and the bindings of every arm, its guard and its
// body, then whether every value has an arm and every arm can run.
fn pt_ck_match(nd: i64, t: i64) (r: i64)
{
    let w: i64 = 0
    let c: i64 = 0
    let n: i64 = 0
    let saved: i64 = 0
    let form: i64 = 0
    let errs: i64 = 0
    let last: i64 = 0
    let e: i64 = 0
    mut errs = g_compile_errors
    mut form = ast_field(nd, g_ast_c)
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        if pt_rich(c) == 0 {
            put_c(c, pt_of_case(c))
            put_a(c, 0)
            mut e = put_name(c, "(pattern)")
        }
        mut w = ast_field(w, g_ast_b)
    }
    // let P = E else { B }: B first, while the names of P are not there
    // yet; they stay after the match
    if form == 2 {
        mut c = ast_field(ast_field(ast_field(nd, g_ast_b), g_ast_b), g_ast_a)
        mut n = g_sy_n
        put_b(c, ck_block(ast_field(c, g_ast_b)))
        mut e = ck_close(n)
        mut last = pt_last_stmt(ast_field(c, g_ast_b))
        if last == 0 || ast_field(last, g_ast_kind) != ND_RETURN && ast_field(last, g_ast_kind) != ND_BREAK && ast_field(last, g_ast_kind) != ND_CONTINUE {
            mut e = error_at(ast_line(nd), "the else of let ... else runs when the value does not fit the pattern, so it leaves: it ends with return, break or continue", 0)
        }
    }
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        if form < 2 || w == ast_field(nd, g_ast_b) {
            mut n = g_sy_n
            mut saved = g_ck_block
            if form < 2 { mut g_ck_block = n }
            mut e = pt_ck(ast_field(c, g_ast_c), t)
            if ast_field(c, g_ast_a) > 0 { put_a(c, ck_cond(ast_field(c, g_ast_a))) }
            if ast_field(c, g_ast_b) > 0 { put_b(c, ck_block(ast_field(c, g_ast_b))) }
            if form < 2 { mut e = ck_close(n) }
            mut g_ck_block = saved
        }
        mut w = ast_field(w, g_ast_b)
    }
    if g_compile_errors == errs && ty_is_any(t) == 0 { mut e = pt_check_arms(nd, t) }
    mut r = 0
}

// The last statement of the block b (a list), 0 for none.
fn pt_last_stmt(b: i64) (r: i64)
{
    mut r = b
    if b > 0 && ast_field(b, g_ast_kind) == ND_LIST {
        mut r = 0
        while b > 0 {
            mut r = ast_field(b, g_ast_a)
            mut b = ast_field(b, g_ast_b)
        }
    }
}

// The pattern p on a value of the type t: what its names mean (a name
// becomes a variant, a constant or a binding), the types of its parts,
// and its bindings as variables of the block.
fn pt_ck(p: i64, t: i64) (r: i64)
{
    let k: i64 = 0
    let line: i64 = 0
    let name: i64 = 0
    let g: i64 = 0
    let lit: i64 = 0
    let s: i64 = 0
    let w: i64 = 0
    let n: i64 = 0
    let e: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    mut r = 0
    mut k = ast_field(p, g_ast_val)
    mut line = ast_line(p)
    if k == PT_NAME {
        mut name = ast_field(p, g_ast_a)
        mut g = const_find(name)
        if eg_mget(g_ck_vars, str_hash(name)) >= 0 {
            put_val(p, PT_VARIANT)
            put_b(p, 0)
        } else if g >= 0 {
            put_val(p, PT_LIT)
            put_a(p, const_pattern(g, line))
        } else if pt_small(name) == 1 {
            put_val(p, PT_BIND)
        } else {
            mut e = error_at(line, "no enum has this variant (a name that takes the value begins with a small letter, and the pattern _ takes every value)", name)
            put_val(p, PT_ANY)
        }
        mut k = ast_field(p, g_ast_val)
    }
    if k == PT_ANY {
        mut e = 0
    } else if k == PT_BIND {
        mut e = pt_bind(p, t, line)
    } else if k == PT_LIT {
        mut lit = ck_expr(ast_field(p, g_ast_a))
        put_a(p, lit)
        if ty_is_float(t) == 1 {
            mut e = error_at(line, "a float is no pattern: compare it in a guard, as in x if x < 0.5 =>", 0)
        } else if ty_is_any(t) == 0 && ty_at(lit) != t {
            if ty_at(lit) != TY_INT || ty_is_int(t) == 0 { mut e = ck_mismatch(line, t, ty_at(lit), 0) }
        }
    } else if k == PT_RANGE {
        mut lo = ck_expr(ast_field(p, g_ast_a))
        mut hi = ck_expr(ast_field(p, g_ast_b))
        put_a(p, lo)
        put_b(p, hi)
        if ty_at(lo) != TY_INT || ty_at(hi) != TY_INT {
            mut e = error_at(line, "a range of a pattern is of whole numbers or characters, as in '0'..='9'", 0)
        } else if ty_is_any(t) == 0 && ty_is_int(t) == 0 {
            mut e = ck_mismatch(line, t, TY_INT, 0)
        } else if pt_before(ast_field(hi, g_ast_val), ast_field(lo, g_ast_val), t) == 1 || ast_field(lo, g_ast_val) == ast_field(hi, g_ast_val) && ast_field(p, g_ast_c) == 0 {
            mut e = error_at(line, "this range has no number in it", 0)
        }
    } else if k == PT_VARIANT {
        mut e = pt_ck_variant(p, t, line)
    } else if k == PT_STRUCT {
        mut e = pt_ck_struct(p, t, line)
    } else if k == PT_OR {
        mut e = pt_ck_or(p, t)
    }
    mut e = ck_set(p, t)
}

// 1 when the number a comes before b, as numbers of the type t (a u64
// has no sign).
fn pt_before(a: i64, b: i64, t: i64) (r: i64)
{
    mut r = 0
    if t == TY_U64 {
        if (a ^ (1 << 63)) < (b ^ (1 << 63)) { mut r = 1 }
    } else if a < b {
        mut r = 1
    }
}

// A name that takes the value of the type t: a variable of the block, or
// in an alternative of a | after the first, the variable of the first.
fn pt_bind(p: i64, t: i64, line: i64) (r: i64)
{
    let name: i64 = 0
    let s: i64 = 0
    let i: i64 = 0
    mut name = ast_field(p, g_ast_a)
    mut s = -1
    if g_pt_reuse >= 0 {
        mut i = g_pt_reuse
        while i < g_sy_n {
            if __mem_load(g_sy_name + i * 8) == str_hash(name) { mut s = i }
            mut i = i + 1
        }
        if s < 0 {
            mut r = error_at(line, "the alternatives of a pattern (|) take the same names, and the first one takes no", name)
        } else {
            mut g_pt_seen = g_pt_seen + 1
            if ty_is_any(t) == 0 && ty_is_any(__mem_load(g_sy_type + s * 8)) == 0 && __mem_load(g_sy_type + s * 8) != t {
                mut r = error_at(line, str_join(str_join("the alternatives of a pattern (|) take values of one type in a name; this one is ", ty_name(t)), ", in the first"), str_join(ty_name(__mem_load(g_sy_type + s * 8)), str_join(": ", name)))
            }
        }
    }
    if s < 0 { mut s = ck_declare(name, t, line) }
    put_b(p, __mem_load(g_sy_slot + s * 8))
    mut r = 0
}

// P | Q | ...: each alternative on the same type; those after the first
// take the names of the first (pt_bind).
fn pt_ck_or(p: i64, t: i64) (r: i64)
{
    let w: i64 = 0
    let first: i64 = 0
    let n0: i64 = 0
    let n1: i64 = 0
    let saved: i64 = 0
    let seen: i64 = 0
    let e: i64 = 0
    mut saved = g_pt_reuse
    mut seen = g_pt_seen
    mut w = ast_field(p, g_ast_b)
    mut first = 1
    mut n0 = g_sy_n
    while w > 0 {
        if first == 1 {
            mut e = pt_ck(ast_field(w, g_ast_a), t)
            mut n1 = g_sy_n
            mut first = 0
        } else {
            mut g_pt_reuse = n0
            mut g_pt_seen = 0
            mut e = pt_ck(ast_field(w, g_ast_a), t)
            if g_pt_seen != n1 - n0 && g_pt_seen >= 0 {
                mut e = error_at(ast_line(ast_field(w, g_ast_a)), "the alternatives of a pattern (|) take the same names, and this one takes fewer than the first", 0)
            }
            mut g_pt_reuse = saved
        }
        mut w = ast_field(w, g_ast_b)
    }
    mut g_pt_reuse = saved
    mut g_pt_seen = seen
    mut r = 0
}

// NAME(P, ...) on a value of the type t: the variant, of the enum of t
// (of its copy for a generic enum), and the patterns of its values.  The
// field c gets the number of the variant plus 1.
fn pt_ck_variant(p: i64, t: i64, line: i64) (r: i64)
{
    let name: i64 = 0
    let g: i64 = 0
    let n: i64 = 0
    let nv: i64 = 0
    let w: i64 = 0
    let i: i64 = 0
    let e: i64 = 0
    let et: i64 = 0
    mut r = 0
    mut name = ast_field(p, g_ast_a)
    mut g = eg_mget(g_ck_vars, str_hash(name))
    if g < 0 {
        mut e = error_at(line, "no enum has this variant (the pattern _ takes every value)", name)
    } else {
        if g_gn_n > 0 { mut g = pt_gen_variant(g, t) }
        mut et = ty_enum(__mem_load(g_enum_of + g * 8))
        if ty_is_any(t) == 0 && t != et && (t != TY_I64 || en_words(__mem_load(g_enum_of + g * 8)) > 1) {
            mut e = ck_mismatch(line, t, et, name)
        }
        put_c(p, g + 1)
        mut w = ast_field(p, g_ast_b)
        while w > 0 {
            mut n = n + 1
            mut w = ast_field(w, g_ast_b)
        }
        mut nv = pt_nv(g)
        if nv == 0 && n > 0 {
            mut e = error_at(line, "this variant holds no value", name)
        } else if nv == 1 && n > 1 {
            mut e = error_at(line, "this variant holds one value, so its pattern has one", name)
        } else if nv > 1 && n > 0 && n != nv {
            mut e = error_at(line, str_join(str_join("this variant holds ", int_text(nv)), " values, and its pattern has one for each"), name)
        }
        if nv == 0 && n > 0 || nv == 1 && n > 1 || nv > 1 && n > 0 && n != nv {
            // the names of the patterns are there all the same
            mut w = ast_field(p, g_ast_b)
            while w > 0 {
                mut e = pt_ck(ast_field(w, g_ast_a), TY_ANY)
                mut w = ast_field(w, g_ast_b)
            }
        } else {
            mut w = ast_field(p, g_ast_b)
            while w > 0 {
                mut e = pt_ck(ast_field(w, g_ast_a), pt_value_ty(g, i))
                mut i = i + 1
                mut w = ast_field(w, g_ast_b)
            }
        }
    }
}

// The variant g of a pattern on a value of the type t: when t is a copy
// of the generic enum of g, the variant of the copy (ck_gen_pattern).
fn pt_gen_variant(g: i64, t: i64) (r: i64)
{
    let c: i64 = 0
    let v: i64 = 0
    mut r = g
    mut c = gt_copy_of(t)
    if c >= 0 && ty_kind(t) == TYK_ENUM {
        if gt_gen_of(3, __mem_load(g_enum_of + g * 8)) == c {
            mut v = gt_variant(ty_of(t), __mem_load(g_enum_tag + g * 8))
            if v >= 0 { mut r = v }
        }
    }
}

// NAME { F: P, ... } on a value of the type t, a struct of that name or
// a copy of the generic struct of that name.  The field c of each field
// pattern gets the number of its field plus 1.
fn pt_ck_struct(p: i64, t: i64, line: i64) (r: i64)
{
    let name: i64 = 0
    let st: i64 = 0
    let ok: i64 = 0
    let w: i64 = 0
    let q: i64 = 0
    let f: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let e: i64 = 0
    let missing: i64 = 0
    mut r = 0
    mut name = ast_field(p, g_ast_a)
    if ty_kind(t) == TYK_STRUCT {
        mut st = ty_of(t)
        if __mem_load(g_st_name + st * 8) == str_hash(name) { mut ok = 1 }
        if ok == 0 && g_gn_n > 0 {
            mut i = gt_copy_of(t)
            if i >= 0 {
                if my_str_eq(__mem_load(g_gn_name + i * 8), name) == 1 { mut ok = 1 }
            }
        }
    }
    if ok == 0 {
        if ty_is_any(t) == 0 { mut e = error_at(line, str_join(str_join("expected ", ty_name(t)), ", and this is a pattern of the struct"), name) }
    } else {
        mut w = ast_field(p, g_ast_b)
        while w > 0 {
            mut q = ast_field(w, g_ast_a)
            mut f = ast_field(q, g_ast_a)
            mut i = ck_sf(st, f)
            if i < 0 {
                mut e = error_at(ast_line(q), str_join(str_join("the struct ", name), " has no such field"), f)
            } else {
                mut i = i - __mem_load(g_st_first + st * 8)
                put_c(q, i + 1)
                mut e = pt_ck(ast_field(q, g_ast_b), pt_field_ty(t, i))
                mut f = ast_field(p, g_ast_b)
                while f != w {
                    if ast_field(ast_field(f, g_ast_a), g_ast_c) == i + 1 {
                        mut e = error_at(ast_line(q), "this field has a pattern already", ast_field(q, g_ast_a))
                    }
                    mut f = ast_field(f, g_ast_b)
                }
            }
            mut w = ast_field(w, g_ast_b)
        }
        if ast_field(p, g_ast_c) == 0 {
            // without .. every field has a pattern
            mut n = pt_nfields(t)
            mut i = 0
            while i < n && missing == 0 {
                if pt_struct_sub(p, i) == 0 {
                    mut missing = __mem_load(g_sf_field + (__mem_load(g_st_first + st * 8) + i) * 8)
                }
                mut i = i + 1
            }
            if missing != 0 {
                mut e = error_at(line, str_join(str_join("this pattern of the struct ", name), " has none for a field: name it, or end the pattern with .. for the rest"), missing)
            }
        }
    }
}

// The pattern of the field number i of the struct pattern p, 0 when it
// has none.
fn pt_struct_sub(p: i64, i: i64) (r: i64)
{
    let w: i64 = 0
    mut r = 0
    mut w = ast_field(p, g_ast_b)
    while w > 0 {
        if ast_field(ast_field(w, g_ast_a), g_ast_c) == i + 1 { mut r = ast_field(ast_field(w, g_ast_a), g_ast_b) }
        mut w = ast_field(w, g_ast_b)
    }
}

// --- every value has an arm, every arm can run --------------------------------
//
// Rows of patterns, one row for each arm that has no guard, and the
// question whether a row of patterns finds a value that no row before it
// takes (pt_useful).  A row is a table of nodes, 0 for _; a matrix is a
// table of rows.  The constructors of a type are the variants of an enum,
// true and false, and the one of a struct; numbers and strings have so
// many that only _ takes all of them.

// The kinds of constructors (pt_ctor).
const PC_ANY = 0            // _ or a name
const PC_OR = 1             // P | Q
const PC_VARIANT = 2        // a variant: its number
const PC_STRUCT = 3         // a struct
const PC_INT = 4            // a number, a character, true or false: it
const PC_STR = 5            // a string: its text
const PC_RANGE = 6          // a range: its node

// The kind of the constructor of the pattern p, with its key in
// g_pt_key.
fn pt_ctor(p: i64) (r: i64)
{
    let k: i64 = 0
    let lit: i64 = 0
    mut r = PC_ANY
    mut g_pt_key = 0
    if p > 0 {
        mut k = ast_field(p, g_ast_val)
        if k == PT_OR { mut r = PC_OR }
        if k == PT_VARIANT {
            mut r = PC_VARIANT
            mut g_pt_key = ast_field(p, g_ast_c) - 1
        }
        if k == PT_STRUCT { mut r = PC_STRUCT }
        if k == PT_RANGE {
            mut r = PC_RANGE
            mut g_pt_key = p
        }
        if k == PT_LIT {
            mut lit = ast_field(p, g_ast_a)
            if ast_field(lit, g_ast_kind) == ND_STR {
                mut r = PC_STR
                mut g_pt_key = str_hash(ast_field(lit, g_ast_val))
            } else {
                mut r = PC_INT
                mut g_pt_key = ast_field(lit, g_ast_val)
            }
        }
    }
}

// 1 when the constructors (kind, key) a and b are the same.
fn pt_same(ka: i64, a: i64, kb: i64, b: i64) (r: i64)
{
    mut r = 0
    if ka == kb {
        if ka == PC_RANGE {
            if ast_field(ast_field(a, g_ast_a), g_ast_val) == ast_field(ast_field(b, g_ast_a), g_ast_val) && ast_field(ast_field(a, g_ast_b), g_ast_val) == ast_field(ast_field(b, g_ast_b), g_ast_val) && ast_field(a, g_ast_c) == ast_field(b, g_ast_c) { mut r = 1 }
        } else if a == b {
            mut r = 1
        }
    }
}

// The number of values of the constructor (kind, key) of the type t.
fn pt_arity(kind: i64, key: i64, t: i64) (r: i64)
{
    mut r = 0
    if kind == PC_VARIANT { mut r = pt_nv(key) }
    if kind == PC_STRUCT { mut r = pt_nfields(t) }
}

// The type of its value number i.
fn pt_sub_ty(kind: i64, key: i64, t: i64, i: i64) (r: i64)
{
    mut r = TY_ANY
    if kind == PC_VARIANT { mut r = pt_value_ty(key, i) }
    if kind == PC_STRUCT { mut r = pt_field_ty(t, i) }
}

// The pattern of the value number i of p, whose constructor is of the
// kind kind: 0 (_) when the pattern names none (Square of a variant with
// a value, a field that a struct pattern leaves to ..).
fn pt_sub(p: i64, kind: i64, i: i64) (r: i64)
{
    let w: i64 = 0
    mut r = 0
    if kind == PC_VARIANT {
        mut w = ast_field(p, g_ast_b)
        while w > 0 && i > 0 {
            mut w = ast_field(w, g_ast_b)
            mut i = i - 1
        }
        if w > 0 { mut r = ast_field(w, g_ast_a) }
    }
    if kind == PC_STRUCT { mut r = pt_struct_sub(p, i) }
}

// A new row: the n patterns of the row a from its number from on, after
// m places that the caller fills.
fn pt_row(a: i64, from: i64, n: i64, m: i64) (r: i64)
{
    let i: i64 = 0
    mut r = malloc((m + n + 1) * 8)
    while i < m {
        __mem_store(r + i * 8, 0)
        mut i = i + 1
    }
    mut i = 0
    while i < n {
        __mem_store(r + (m + i) * 8, __mem_load(a + (from + i) * 8))
        mut i = i + 1
    }
}

// The rows of P (n of them, w wide) with each | in the first place made
// rows of its alternatives.  The count goes to g_pt_count.
fn pt_expand(rows: i64, n: i64, w: i64) (r: i64)
{
    let i: i64 = 0
    let cap: i64 = 0
    let out: i64 = 0
    let row: i64 = 0
    let q: i64 = 0
    let x: i64 = 0
    let more: i64 = 1
    let k: i64 = 0
    mut r = rows
    mut out = n
    while more == 1 {
        mut more = 0
        mut cap = out * 2 + 8
        mut q = malloc(cap * 8)
        mut k = 0
        mut i = 0
        while i < out {
            mut row = __mem_load(r + i * 8)
            if pt_ctor(__mem_load(row)) == PC_OR {
                mut x = ast_field(__mem_load(row), g_ast_b)
                while x > 0 {
                    if k >= cap {
                        mut q = pt_grow(q, cap)
                        mut cap = cap * 2
                    }
                    __mem_store(q + k * 8, pt_row(row, 0, w, 0))
                    __mem_store(__mem_load(q + k * 8), ast_field(x, g_ast_a))
                    if pt_ctor(ast_field(x, g_ast_a)) == PC_OR { mut more = 1 }
                    mut k = k + 1
                    mut x = ast_field(x, g_ast_b)
                }
            } else {
                if k >= cap {
                    mut q = pt_grow(q, cap)
                    mut cap = cap * 2
                }
                __mem_store(q + k * 8, row)
                mut k = k + 1
            }
            mut i = i + 1
        }
        mut r = q
        mut out = k
    }
    mut g_pt_count = out
}

// The table t of n words in twice the room.
fn pt_grow(t: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut r = malloc(n * 16)
    while i < n {
        __mem_store(r + i * 8, __mem_load(t + i * 8))
        mut i = i + 1
    }
}

// The rows of P that the constructor (kind, key) of the type of the
// first place takes, with the patterns of its a values in front of the
// rest: S(c, P).  The count goes to g_pt_count.
fn pt_spec(rows: i64, n: i64, w: i64, kind: i64, key: i64, a: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let row: i64 = 0
    let h: i64 = 0
    let hk: i64 = 0
    let hkey: i64 = 0
    let nr: i64 = 0
    mut r = malloc(n * 8 + 8)
    while i < n {
        mut row = __mem_load(rows + i * 8)
        mut h = __mem_load(row)
        mut hk = pt_ctor(h)
        mut hkey = g_pt_key
        if hk == PC_ANY {
            __mem_store(r + k * 8, pt_row(row, 1, w - 1, a))
            mut k = k + 1
        } else if pt_same(hk, hkey, kind, key) == 1 {
            mut nr = pt_row(row, 1, w - 1, a)
            mut j = 0
            while j < a {
                __mem_store(nr + j * 8, pt_sub(h, hk, j))
                mut j = j + 1
            }
            __mem_store(r + k * 8, nr)
            mut k = k + 1
        }
        mut i = i + 1
    }
    mut g_pt_count = k
}

// The rows of P whose first place is _, without it: D(P).  The count
// goes to g_pt_count.
fn pt_default(rows: i64, n: i64, w: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    let row: i64 = 0
    mut r = malloc(n * 8 + 8)
    while i < n {
        mut row = __mem_load(rows + i * 8)
        if pt_ctor(__mem_load(row)) == PC_ANY {
            __mem_store(r + k * 8, pt_row(row, 1, w - 1, 0))
            mut k = k + 1
        }
        mut i = i + 1
    }
    mut g_pt_count = k
}

// The types of a row after S(c, P): the a types of the values of c, then
// those of the places after the first.
fn pt_spec_types(types: i64, w: i64, kind: i64, key: i64, a: i64) (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    mut t = __mem_load(types)
    mut r = malloc((a + w) * 8 + 8)
    while i < a {
        __mem_store(r + i * 8, pt_sub_ty(kind, key, t, i))
        mut i = i + 1
    }
    mut i = 1
    while i < w {
        __mem_store(r + (a + i - 1) * 8, __mem_load(types + i * 8))
        mut i = i + 1
    }
}

// The constructors of the type t when there are few: the number of the
// enum (kind PC_VARIANT), 1 for a struct, 2 for bool; 0 for a type of
// many values (numbers, strings) or one that is not known.
fn pt_finite(t: i64) (r: i64)
{
    mut r = 0
    if ty_kind(t) == TYK_ENUM { mut r = ty_of(t) + 16 }
    if ty_kind(t) == TYK_STRUCT { mut r = 1 }
    if t == TY_BOOL { mut r = 2 }
}

// 1 when the first places of the rows hold every constructor of the type
// t (pt_finite).
fn pt_complete(rows: i64, n: i64, t: i64) (r: i64)
{
    let f: i64 = 0
    let i: i64 = 0
    let v: i64 = 0
    let seen: i64 = 0
    mut r = 0
    mut f = pt_finite(t)
    if f == 1 {
        mut r = pt_has(rows, n, PC_STRUCT, 0)
    } else if f == 2 {
        mut r = pt_has(rows, n, PC_INT, 0) * pt_has(rows, n, PC_INT, 1)
    } else if f > 16 {
        mut r = 1
        mut v = 0
        while v < g_enum_count {
            if __mem_load(g_enum_of + v * 8) == f - 16 {
                if pt_has(rows, n, PC_VARIANT, v) == 0 { mut r = 0 }
            }
            mut v = v + 1
        }
    }
}

// 1 when the first place of a row is the constructor (kind, key).
fn pt_has(rows: i64, n: i64, kind: i64, key: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    mut r = 0
    while i < n {
        mut k = pt_ctor(__mem_load(__mem_load(rows + i * 8)))
        if pt_same(k, g_pt_key, kind, key) == 1 { mut r = 1 }
        mut i = i + 1
    }
}

// 1 when the row q (w wide, of the types at types) takes a value that no
// row of P takes (n rows).  Rows with | in the first place are expanded
// first.
fn pt_useful(rows: i64, n: i64, q: i64, w: i64, types: i64) (r: i64)
{
    let h: i64 = 0
    let kind: i64 = 0
    let key: i64 = 0
    let a: i64 = 0
    let x: i64 = 0
    let qr: i64 = 0
    let sp: i64 = 0
    let sn: i64 = 0
    let st: i64 = 0
    let f: i64 = 0
    let v: i64 = 0
    let t: i64 = 0
    let p: i64 = 0
    let np: i64 = 0
    mut r = 0
    if w == 0 {
        if n == 0 { mut r = 1 }
    } else {
        mut p = pt_expand(rows, n, w)
        mut np = g_pt_count
        mut h = __mem_load(q)
        mut kind = pt_ctor(h)
        mut key = g_pt_key
        mut t = __mem_load(types)
        if kind == PC_OR {
            mut x = ast_field(h, g_ast_b)
            while x > 0 && r == 0 {
                mut qr = pt_row(q, 0, w, 0)
                __mem_store(qr, ast_field(x, g_ast_a))
                mut r = pt_useful(p, np, qr, w, types)
                mut x = ast_field(x, g_ast_b)
            }
        } else if kind != PC_ANY {
            mut a = pt_arity(kind, key, t)
            mut sp = pt_spec(p, np, w, kind, key, a)
            mut sn = g_pt_count
            mut qr = pt_spec_one(q, w, kind, key, a)
            mut st = pt_spec_types(types, w, kind, key, a)
            mut r = pt_useful(sp, sn, qr, a + w - 1, st)
        } else if pt_finite(t) > 0 && pt_complete(p, np, t) == 1 {
            mut f = pt_finite(t)
            if f == 1 {
                mut r = pt_useful_by(p, np, q, w, types, PC_STRUCT, 0)
            } else if f == 2 {
                mut r = pt_useful_by(p, np, q, w, types, PC_INT, 0)
                if r == 0 { mut r = pt_useful_by(p, np, q, w, types, PC_INT, 1) }
            } else {
                mut v = 0
                while v < g_enum_count && r == 0 {
                    if __mem_load(g_enum_of + v * 8) == f - 16 { mut r = pt_useful_by(p, np, q, w, types, PC_VARIANT, v) }
                    mut v = v + 1
                }
            }
        } else {
            mut sp = pt_default(p, np, w)
            mut sn = g_pt_count
            mut r = pt_useful(sp, sn, pt_row(q, 1, w - 1, 0), w - 1, types + 8)
        }
    }
}

// pt_useful of S(c, P) and S(c, q) for the constructor (kind, key).
fn pt_useful_by(p: i64, np: i64, q: i64, w: i64, types: i64, kind: i64, key: i64) (r: i64)
{
    let a: i64 = 0
    let sp: i64 = 0
    let sn: i64 = 0
    let qr: i64 = 0
    let st: i64 = 0
    mut a = pt_arity(kind, key, __mem_load(types))
    mut sp = pt_spec(p, np, w, kind, key, a)
    mut sn = g_pt_count
    mut qr = pt_spec_one(q, w, kind, key, a)
    mut st = pt_spec_types(types, w, kind, key, a)
    mut r = pt_useful(sp, sn, qr, a + w - 1, st)
}

// S(c, q) of one row q whose first place is c or _.
fn pt_spec_one(q: i64, w: i64, kind: i64, key: i64, a: i64) (r: i64)
{
    let h: i64 = 0
    let hk: i64 = 0
    let j: i64 = 0
    mut h = __mem_load(q)
    mut hk = pt_ctor(h)
    mut r = pt_row(q, 1, w - 1, a)
    if hk != PC_ANY {
        while j < a {
            __mem_store(r + j * 8, pt_sub(h, hk, j))
            mut j = j + 1
        }
    }
}

// The match nd on a value of the type t: every arm can run (it takes a
// value that no arm before it without a guard takes), and every value
// has an arm (one without a guard), except for let ... else and the arms
// _ of if let and while let.
fn pt_check_arms(nd: i64, t: i64) (r: i64)
{
    let w: i64 = 0
    let c: i64 = 0
    let n: i64 = 0
    let rows: i64 = 0
    let k: i64 = 0
    let q: i64 = 0
    let types: i64 = 0
    let e: i64 = 0
    let v: i64 = 0
    let f: i64 = 0
    let missing: i64 = 0
    let some: i64 = 0
    let form: i64 = 0
    let x: i64 = 0
    let nx: i64 = 0
    mut form = ast_field(nd, g_ast_c)
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut n = n + 1
        mut w = ast_field(w, g_ast_b)
    }
    mut rows = malloc(n * 8 + 8)
    mut types = malloc(16)
    __mem_store(types, t)
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        mut q = malloc(16)
        __mem_store(q, ast_field(c, g_ast_c))
        if g_pt_quiet == 0 || eg_mget(g_pt_quiet, c) < 0 {
            if pt_useful(rows, k, q, 1, types) == 0 {
                mut e = error_at(ast_line(c), "this arm never runs: the arms before it take every value it takes", 0)
            }
        }
        if ast_field(c, g_ast_a) == 0 {
            __mem_store(rows + k * 8, q)
            mut k = k + 1
        }
        mut w = ast_field(w, g_ast_b)
    }
    mut q = malloc(16)
    __mem_store(q, 0)
    if pt_useful(rows, k, q, 1, types) == 1 {
        mut f = pt_finite(t)
        mut x = pt_expand(rows, k, 1)
        mut nx = g_pt_count
        if form == 3 {
            mut e = error_at(ast_line(nd), "this pattern does not take every value: let PATTERN = VALUE else { ... } says what the others do", 0)
        } else if f > 16 {
            // the first variant without an arm, or one with an arm that
            // does not take all of its values
            mut v = 0
            while v < g_enum_count && missing == 0 {
                if __mem_load(g_enum_of + v * 8) == f - 16 {
                    if pt_useful_by(x, nx, q, 1, types, PC_VARIANT, v) == 1 {
                        mut missing = __mem_load(g_enum_str + v * 8)
                        mut some = pt_has(x, nx, PC_VARIANT, v)
                    }
                }
                mut v = v + 1
            }
            if some == 1 {
                mut e = error_at(ast_line(nd), "a match needs an arm for every value: the arms of this variant leave some of its values out (add an arm for them, or _ for the rest)", missing)
            } else {
                mut e = error_at(ast_line(nd), "a match needs an arm for every variant, or _ for the rest; this one has none for", missing)
            }
        } else {
            mut e = error_at(ast_line(nd), "this match has no arm for some values: add the arm _ for them (_ => {} when they need nothing)", 0)
        }
    }
    mut r = 0
}

// --- the code -----------------------------------------------------------------

// The code of the pattern p on the value of the type t that lies in the
// words of the hidden locals mname from byte off on: it compares, and
// stores the values of its names; a value that does not fit branches to
// one of the handles it adds to the list fails (pt_fail).
fn pt_emit(p: i64, mname: string, off: i64, t: i64, fails: i64) (r: i64)
{
    let k: i64 = 0
    let n: i64 = 0
    let lit: i64 = 0
    let g: i64 = 0
    let w: i64 = 0
    let i: i64 = 0
    let vt: i64 = 0
    let oks: i64 = 0
    let alt: i64 = 0
    let slot: string = 0
    let u: i64 = 0
    mut r = 0
    mut k = ast_field(p, g_ast_val)
    if k == PT_BIND {
        mut slot = ast_field(p, g_ast_b)
        mut n = type_words(t)
        mut r = dfvm_words_decl(slot, n)
        mut r = var_type_add(slot, type_code(t))
        mut r = dfvm_words_push(mname, off, n)
        mut r = dfvm_words_pop(slot, 0, n)
    } else if k == PT_LIT {
        mut lit = ast_field(p, g_ast_a)
        mut r = dfvm_words_push(mname, off, 1)
        if ast_field(lit, g_ast_kind) == ND_STR {
            mut r = dfvm_ins_str(ast_field(lit, g_ast_val))
            mut r = dfvm_ins_builtin(BI_STR_EQ, 2)
        } else {
            mut r = dfvm_ins_i64(ast_field(lit, g_ast_val))
            mut r = dfvm_ins(INS_I64_EQ)
        }
        mut r = pt_fail(fails)
    } else if k == PT_RANGE {
        mut u = 0
        if t == TY_U64 { mut u = 1 }
        // low <= v
        mut r = dfvm_ins_i64(ast_field(ast_field(p, g_ast_a), g_ast_val))
        mut r = dfvm_words_push(mname, off, 1)
        if u == 1 { mut r = dfvm_ins(INS_I64_LE_U) } else { mut r = dfvm_ins(INS_I64_LE) }
        mut r = pt_fail(fails)
        // v <= high, or v < high
        mut r = dfvm_words_push(mname, off, 1)
        mut r = dfvm_ins_i64(ast_field(ast_field(p, g_ast_b), g_ast_val))
        if ast_field(p, g_ast_c) == 1 {
            if u == 1 { mut r = dfvm_ins(INS_I64_LE_U) } else { mut r = dfvm_ins(INS_I64_LE) }
        } else {
            if u == 1 { mut r = dfvm_ins(INS_I64_LT_U) } else { mut r = dfvm_ins(INS_I64_LT) }
        }
        mut r = pt_fail(fails)
    } else if k == PT_VARIANT {
        mut g = ast_field(p, g_ast_c) - 1
        mut r = dfvm_words_push(mname, off, 1)
        mut r = dfvm_ins_i64(__mem_load(g_enum_tag + g * 8))
        mut r = dfvm_ins(INS_I64_EQ)
        mut r = pt_fail(fails)
        mut w = ast_field(p, g_ast_b)
        if pt_nv(g) > 1 {
            mut vt = __mem_load(g_enum_ty + g * 8)
            while w > 0 {
                mut r = pt_emit(ast_field(w, g_ast_a), mname, off + 8 + pt_field_off(vt, i), pt_field_ty(vt, i), fails)
                mut i = i + 1
                mut w = ast_field(w, g_ast_b)
            }
        } else if w > 0 {
            mut r = pt_emit(ast_field(w, g_ast_a), mname, off + 8, __mem_load(g_enum_ty + g * 8), fails)
        }
    } else if k == PT_STRUCT {
        mut w = ast_field(p, g_ast_b)
        while w > 0 {
            mut i = ast_field(ast_field(w, g_ast_a), g_ast_c) - 1
            mut r = pt_emit(ast_field(ast_field(w, g_ast_a), g_ast_b), mname, off + pt_field_off(t, i), pt_field_ty(t, i), fails)
            mut w = ast_field(w, g_ast_b)
        }
    } else if k == PT_OR {
        mut oks = pt_list_new()
        mut w = ast_field(p, g_ast_b)
        while w > 0 {
            if ast_field(w, g_ast_b) == 0 {
                mut r = pt_emit(ast_field(w, g_ast_a), mname, off, t, fails)
            } else {
                mut alt = pt_list_new()
                mut r = pt_emit(ast_field(w, g_ast_a), mname, off, t, alt)
                mut r = pt_list_add(oks, dfvm_br_fwd(INS_BR))
                mut r = pt_list_land(alt)
            }
            mut w = ast_field(w, g_ast_b)
        }
        mut r = pt_list_land(oks)
    }
}

// A list of handles of branches: their number, the room, the table.
fn pt_list_new() (r: i64)
{
    mut r = malloc(24)
    __mem_store(r, 0)
    __mem_store(r + 8, 8)
    __mem_store(r + 16, malloc(64))
}

fn pt_list_add(l: i64, h: i64) (r: i64)
{
    let n: i64 = 0
    mut n = __mem_load(l)
    if n >= __mem_load(l + 8) {
        __mem_store(l + 16, pt_grow(__mem_load(l + 16), n))
        __mem_store(l + 8, n * 2)
    }
    __mem_store(__mem_load(l + 16) + n * 8, h)
    __mem_store(l, n + 1)
    mut r = 0
}

// Every branch of the list lands here.
fn pt_list_land(l: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    mut n = __mem_load(l)
    while i < n {
        mut r = dfvm_br_here(__mem_load(__mem_load(l + 16) + i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// The comparison on the stack is 0: to the list fails.
fn pt_fail(fails: i64) (r: i64)
{
    mut r = pt_list_add(fails, dfvm_br_fwd(INS_BR_IFZ))
}

// match nd of patterns: the value goes into the hidden locals __dfvm_mN,
// then each arm compares its pattern (pt_emit), its guard, and runs its
// body.  let ... else (form 2) runs the else when the value does not fit;
// the names of its pattern stay.
fn pt_emit_match(nd: i64) (r: i64)
{
    let mc: i64 = 0
    let mw: i64 = 0
    let mname: string = 0
    let t: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let fails: i64 = 0
    let ends: i64 = 0
    mut t = ty_at(ast_field(nd, g_ast_a))
    mut mc = dfvm_type(ast_field(nd, g_ast_a))
    mut mw = 1
    if code_is_enum(mc) == 1 || code_is_wide(mc) == 1 { mut mw = code_words(mc) }
    mut mname = str_join("__dfvm_m", int_text(g_dfvm_match_depth))
    mut r = dfvm_words_decl(mname, mw)
    if mw > 1 {
        mut r = dfvm_wide_push(ast_field(nd, g_ast_a), mc)
    } else {
        mut r = dfvm_expr(ast_field(nd, g_ast_a))
    }
    mut r = dfvm_words_pop(mname, 0, mw)
    mut g_dfvm_match_depth = g_dfvm_match_depth + 1
    mut ends = pt_list_new()
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        mut w = ast_field(w, g_ast_b)
        mut fails = pt_list_new()
        mut r = pt_emit(ast_field(c, g_ast_c), mname, 0, t, fails)
        if ast_field(c, g_ast_a) > 0 {
            mut r = dfvm_expr(ast_field(c, g_ast_a))
            mut r = pt_fail(fails)
        }
        if ast_field(c, g_ast_b) > 0 { mut r = dfvm_stmt(ast_field(c, g_ast_b)) }
        if w > 0 { mut r = pt_list_add(ends, dfvm_br_fwd(INS_BR)) }
        mut r = pt_list_land(fails)
    }
    mut r = pt_list_land(ends)
    mut g_dfvm_match_depth = g_dfvm_match_depth - 1
    mut r = 0
}

// The bindings of the pattern p: f(slot) for each, as the passes that
// follow variables need them (secrets.al): a list of their slots.
fn pt_binds(p: i64, list: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    mut r = list
    if p > 0 {
        mut k = ast_field(p, g_ast_val)
        if k == PT_BIND && ast_field(p, g_ast_b) != 0 { mut r = emit_stmtlist(emit_ident(ast_field(p, g_ast_b)), r) }
        if k == PT_VARIANT || k == PT_OR {
            mut w = ast_field(p, g_ast_b)
            while w > 0 {
                mut r = pt_binds(ast_field(w, g_ast_a), r)
                mut w = ast_field(w, g_ast_b)
            }
        }
        if k == PT_STRUCT {
            mut w = ast_field(p, g_ast_b)
            while w > 0 {
                mut r = pt_binds(ast_field(ast_field(w, g_ast_a), g_ast_b), r)
                mut w = ast_field(w, g_ast_b)
            }
        }
    }
}
