// alang self-hosting compiler (selfhost/parser.al): the parser of expressions, statements and functions.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Bools: bool or integer, for the ! operator ===
//
// !x is the logical not of a bool and the bitwise not of an integer, as in
// Rust.  There is no type checker here, so the parser goes by what the
// source says.  An expression is a bool when it is
//   - true or false,
//   - a comparison (== != < <= > >=), an && or an ||,
//   - a ! applied to a bool,
//   - a name declared with the type bool: a local variable, a parameter, a
//     result variable or a global,
//   - a variable from a let without a type whose value is a bool, or
//   - a call of a function whose result is declared bool.
// Everything else counts as an integer, including a struct field, an
// array element and the result of __call_fn, whatever their declared
// types.  The C bootstrap followed the same list (_expr_is_bool in
// bootstrap/compiler.c at the tag c-bootstrap).

fn is_bool_type(ty: i64) (r: i64)
{
    mut r = 0
    if ty == TY_BOOL { mut r = 1 }
}

// 1 when the name ty of a type is bool.
fn is_bool_name(ty: i64) (r: i64)
{
    mut r = my_str_eq(ty, "bool")
}

// 1 for the name true, 0 for false, -1 for any other name.
fn bool_literal(name: string) (r: i64)
{
    mut r = 0 - 1
    if __byte_load(name, 0) == 't' {
        if __byte_load(name, 1) == 'r' {
            if __byte_load(name, 2) == 'u' {
                if __byte_load(name, 3) == 'e' {
                    if __byte_load(name, 4) == 0 { mut r = 1 }
                }
            }
        }
    }
    if __byte_load(name, 0) == 'f' {
        if __byte_load(name, 1) == 'a' {
            if __byte_load(name, 2) == 'l' {
                if __byte_load(name, 3) == 's' {
                    if __byte_load(name, 4) == 'e' {
                        if __byte_load(name, 5) == 0 { mut r = 0 }
                    }
                }
            }
        }
    }
}

// A name in an expression.  true and false are the integers 1 and 0; the
// 1 in field a marks the node as a bool and nothing else reads it.  The
// name of a constant is the value of the constant.
fn emit_name(name: string) (r: i64)
{
    let lit: i64 = 0
    mut lit = bool_literal(name)
    if lit >= 0 {
        mut r = emit_node(ND_INT, lit, 1, 0, 0)
    } else {
        // a constant declared above is its value (const_node)
        mut lit = const_find(name)
        if lit >= 0 {
            mut r = const_node(lit)
        } else {
            mut r = emit_ident(name)
        }
    }
}

fn bool_list_has(list: i64, count: i64, h: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = 0
    while i < count {
        if __mem_load(list + i * 8) == h {
            mut r = 1
            mut i = count
        }
        mut i = i + 1
    }
}

fn bool_fn_add(name: i64) (r: i64)
{
    if g_bool_fn_count < 8192 {
        __mem_store(g_bool_fn + g_bool_fn_count * 8, str_hash(name))
        mut g_bool_fn_count = g_bool_fn_count + 1
    } else {
        mut r = parse_error("too many functions with a bool result (limit 8192)")
    }
    mut r = 0
}

fn bool_glob_add(name: i64) (r: i64)
{
    if g_bool_glob_count < 8192 {
        __mem_store(g_bool_glob + g_bool_glob_count * 8, str_hash(name))
        mut g_bool_glob_count = g_bool_glob_count + 1
    } else {
        mut r = parse_error("too many bool globals (limit 8192)")
    }
    mut r = 0
}

// Record a declaration in the current function.  A later declaration of
// the same name wins.  The declarations of a loop body are dropped when
// the loop ends and those of an if block are kept, because that is how the
// C bootstrap scoped names.
fn bool_var_set(name: string, is_bool: i64) (r: i64)
{
    if g_bool_var_count < 8192 {
        __mem_store(g_bool_var + g_bool_var_count * 8, str_hash(name))
        __mem_store(g_bool_var_is + g_bool_var_count * 8, is_bool)
        mut g_bool_var_count = g_bool_var_count + 1
    } else {
        mut r = parse_error("too many declarations in one function (limit 8192)")
    }
    mut r = 0
}

fn bool_name(name: i64) (r: i64)
{
    let h: i64 = 0
    let i: i64 = 0
    let found: i64 = 0
    mut r = 0
    mut found = 0
    mut h = str_hash(name)
    mut i = g_bool_var_count - 1
    while i >= 0 {
        if __mem_load(g_bool_var + i * 8) == h {
            mut r = __mem_load(g_bool_var_is + i * 8)
            mut found = 1
            mut i = 0
        }
        mut i = i - 1
    }
    if found == 0 {
        mut r = bool_list_has(g_bool_glob, g_bool_glob_count, h)
    }
}

fn is_bool_op(op: i64) (r: i64)
{
    mut r = 0
    if op == '<' { mut r = 1 }
    if op == '>' { mut r = 1 }
    if op == OP_LE { mut r = 1 }
    if op == OP_GE { mut r = 1 }
    if op == OP_EQ { mut r = 1 }
    if op == OP_NE { mut r = 1 }
    if op == OP_AND_AND { mut r = 1 }
    if op == OP_OR_OR { mut r = 1 }
}

fn is_bool_node(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    mut r = 0
    mut k = __mem_load(g_ast_kind + nd * 8)
    mut v = __mem_load(g_ast_val + nd * 8)
    if k == ND_INT { mut r = __mem_load(g_ast_a + nd * 8) }
    if k == ND_IDENT { mut r = bool_name(v) }
    if k == ND_CALL {
        if v != 0 { mut r = bool_list_has(g_bool_fn, g_bool_fn_count, str_hash(v)) }
    }
    if k == ND_BINOP { mut r = is_bool_op(v) }
    if k == ND_UNOP {
        if v == '!' { mut r = 1 }
    }
}

fn tok_is_op(i: i64, code: i64) (r: i64)
{
    mut r = 0
    if __mem_load(g_tok_type + i * 8) == TK_OP {
        if __mem_load(g_tok_val + i * 8) == code { mut r = 1 }
    }
}

// fn NAME <T> ( parameters ) ( RESULT : bool ...
fn bool_prescan_fn(start: i64) (r: i64)
{
    let i: i64 = 0
    let name: i64 = 0
    let depth: i64 = 0
    let ok: i64 = 0
    mut i = start + 1
    mut ok = 0
    if __mem_load(g_tok_type + i * 8) == TK_IDENT {
        mut name = __mem_load(g_tok_val + i * 8)
        mut i = i + 1
        mut ok = 1
    }
    if ok == 1 {
        if tok_is_op(i, '<') == 1 {
            while ok == 1 {
                if tok_is_op(i, '>') == 1 {
                    mut ok = 2
                } else if __mem_load(g_tok_type + i * 8) == TK_EOF { mut ok = 0 }
                mut i = i + 1
            }
            if ok == 2 { mut ok = 1 }
        }
    }
    if ok == 1 {
        if tok_is_op(i, '(') == 0 { mut ok = 0 }
    }
    if ok == 1 {
        mut depth = 1
        mut i = i + 1
        while depth > 0 {
            if tok_is_op(i, '(') == 1 { mut depth = depth + 1 }
            if tok_is_op(i, ')') == 1 { mut depth = depth - 1 }
            if __mem_load(g_tok_type + i * 8) == TK_EOF {
                mut depth = 0
                mut ok = 0
            } else {
                mut i = i + 1
            }
        }
    }
    if ok == 1 {
        if tok_is_op(i, '(') == 0 { mut ok = 0 }
    }
    if ok == 1 {
        mut i = i + 1
        if __mem_load(g_tok_type + i * 8) == TK_IDENT {
            mut i = i + 1
            if tok_is_op(i, ':') == 1 { mut i = i + 1 }
            if __mem_load(g_tok_type + i * 8) == TK_IDENT {
                if is_bool_name(__mem_load(g_tok_val + i * 8)) == 1 {
                    mut r = bool_fn_add(name)
                }
            }
        }
    }
    mut r = 0
}

// let NAME : bool, outside every function
fn bool_prescan_glob(start: i64) (r: i64)
{
    if __mem_load(g_tok_type + (start + 1) * 8) == TK_IDENT {
        if tok_is_op(start + 2, ':') == 1 {
            if __mem_load(g_tok_type + (start + 3) * 8) == TK_IDENT {
                if is_bool_name(__mem_load(g_tok_val + (start + 3) * 8)) == 1 {
                    mut r = bool_glob_add(__mem_load(g_tok_val + (start + 1) * 8))
                }
            }
        }
    }
    mut r = 0
}

// Before a file is parsed: note every function with a bool result and
// every bool global in it.
fn bool_prescan() (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    let v: i64 = 0
    let depth: i64 = 0
    mut depth = 0
    mut i = g_tok_idx
    mut t = __mem_load(g_tok_type + i * 8)
    while t != TK_EOF {
        mut v = __mem_load(g_tok_val + i * 8)
        if t == TK_OP {
            if v == '{' { mut depth = depth + 1 }
            if v == '}' { mut depth = depth - 1 }
        }
        if t == TK_KW {
            if v == KW_FN { mut r = bool_prescan_fn(i) }
            if depth == 0 {
                if v == KW_LET { mut r = bool_prescan_glob(i) }
                if v == KW_MUT { mut r = bool_prescan_glob(i) }
            }
        }
        mut i = i + 1
        mut t = __mem_load(g_tok_type + i * 8)
    }
    mut r = 0
}

// === Closures ===

// 1 when the name nm is one of the parameters or result variables in the
// list (as parse_params and parse_closure build it).
fn clo_name_in(list: i64, nm: i64) (r: i64)
{
    let p: i64 = 0
    let pn: i64 = 0
    let found: i64 = 0
    mut found = 0
    mut p = list
    while p > 0 {
        mut pn = extract_name(p)
        if pn > 0 {
            if my_str_eq(pn, nm) == 1 { mut found = 1 }
        }
        mut p = extract_next(p)
    }
    mut r = found
}

// The names a closure uses that are not its own: every identifier between
// the tokens t0 and t1 that is not one of its parameters or result
// variables and does not follow a '.', each once.  Most of them are
// globals, functions and types; the ones that name a variable of the
// function around the closure are copied into the closure when it is made
// (dfvm_closure).  The result is a list of identifier nodes.
fn clo_free_names(t0: i64, t1: i64, params: i64, rets: i64) (r: i64)
{
    let i: i64 = 0
    let nm: i64 = 0
    let skip: i64 = 0
    let list: i64 = 0
    let q: i64 = 0
    mut list = 0
    mut i = t0
    while i < t1 {
        if __mem_load(g_tok_type + i * 8) == TK_IDENT {
            mut nm = __mem_load(g_tok_val + i * 8)
            mut skip = 0
            if i > t0 {
                if __mem_load(g_tok_type + (i - 1) * 8) == TK_OP {
                    if __mem_load(g_tok_val + (i - 1) * 8) == '.' { mut skip = 1 }
                }
            }
            if skip == 0 { mut skip = clo_name_in(params, nm) }
            if skip == 0 { mut skip = clo_name_in(rets, nm) }
            if skip == 0 {
                mut q = list
                while q > 0 {
                    if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8), nm) == 1 {
                        mut skip = 1
                    }
                    mut q = __mem_load(g_ast_b + q * 8)
                }
            }
            if skip == 0 {
                mut list = emit_stmtlist(emit_ident(nm), list)
            }
        }
        // the names in the braces of the text of a format (=== Formatting ===)
        if __mem_load(g_tok_type + i * 8) == TK_STR && g_fm_toks != 0 {
            if eg_mget(g_fm_toks, i) > 0 { mut list = fm_free_names(__mem_load(g_tok_val + i * 8), list, params, rets) }
        }
        mut i = i + 1
    }
    mut r = list
}

// A closure:
//   |a, b| EXPRESSION
//   |a: i64, b: i64| (r: i64) { STATEMENTS }
//   |a| { STATEMENTS }
//   || EXPRESSION
// A parameter may have a type.  With a block the closure is written like
// a function: it may declare its result, and its value is the result
// variable (or the value of the last statement, as in a function).
// The node keeps the parameters, the body and, in a node ND_CLOSURE_INFO,
// whether the body is a block, the result declaration and the names the
// closure uses (clo_free_names).
fn parse_closure() (r: i64)
{
    let pcount: i64 = 0
    let pname: i64 = 0
    let pty: i64 = 0
    let first_p: i64 = 0
    let last_p: i64 = 0
    let pwrap: i64 = 0
    let cbody: i64 = 0
    let pdone: i64 = 0
    let saved_bool: i64 = 0
    let t0: i64 = 0
    let rets: i64 = 0
    let is_block: i64 = 0
    let extra: i64 = 0
    mut saved_bool = g_bool_var_count
    mut t0 = g_tok_idx
    if is_op(OP_OR_OR) == 1 {
        // "||": no parameters
        mut pdone = 1
    }
    mut r = advance()
    // Parameters are names separated by commas, up to the closing '|'.
    // Any other token ends the list with an error, so that a missing '|'
    // cannot keep the loop waiting.
    while pdone == 0 {
        if is_op('|') == 1 {
            mut pdone = 1
            mut r = advance()
        } else if cur_type() == TK_IDENT {
            mut pname = cur_val()
            mut r = advance()
            mut pty = 0
            if is_op(':') == 1 {
                mut r = advance()
                mut pty = parse_type_ext()
            }
            mut r = bool_var_set(pname, is_bool_type(pty))
            mut pwrap = emit_stmtlist(emit_param(pname, pty), 0)
            if first_p == 0 {
                mut first_p = pwrap
            } else {
                __mem_store(g_ast_b + last_p * 8, pwrap)
            }
            mut last_p = pwrap
            mut pcount = pcount + 1
            if is_op(',') == 1 {
                mut r = advance()
            } else if is_op('|') == 0 {
                mut r = unexpected("expected , or | after a parameter of the closure")
                mut pdone = 1
            }
        } else {
            mut r = parse_error("closure: expected a parameter name or '|'")
            mut pdone = 1
        }
    }
    // "(NAME: TYPE)" declares the result; a block follows it.
    mut rets = 0
    mut is_block = 0
    if is_op('(') == 1 {
        if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_IDENT {
            if __mem_load(g_tok_type + (g_tok_idx + 2) * 8) == TK_OP {
                if __mem_load(g_tok_val + (g_tok_idx + 2) * 8) == ':' {
                    mut rets = parse_params()
                    if extract_next(rets) > 0 {
                        mut r = parse_error("a closure gives one result; a function of the program may give several")
                    }
                    mut is_block = 1
                    if is_op('{') == 0 {
                        mut r = parse_error("closure: expected '{' after the result declaration")
                    }
                }
            }
        }
    }
    if is_op('{') == 1 { mut is_block = 1 }
    if is_block == 1 {
        mut cbody = parse_block()
    } else {
        mut cbody = parse_expr()
    }
    mut g_bool_var_count = saved_bool
    mut extra = emit_node(ND_CLOSURE_INFO, is_block, rets, clo_free_names(t0, g_tok_idx, first_p, rets), 0)
    mut r = emit_node(ND_CLOSURE, pcount, first_p, cbody, extra)
}

// === Expressions (precedence climbing) ===

// The message for a token that cannot begin an expression.
fn not_an_expr() (r: i64)
{
    if is_op('=') + is_assign_op() > 0 {
        mut r = unexpected("an assignment begins with mut, as in mut x = 1, and a new variable with let; expected an expression")
    } else if is_kw(KW_IF) + is_kw(KW_MATCH) > 0 {
        mut r = unexpected("if and match give a value only behind let NAME =, mut NAME = and return, and at the end of a function; expected an expression")
    } else {
        mut r = unexpected("expected an expression")
    }
}

// The operator of a compound assignment at the current token (+ for +=), or
// 0. 
fn is_assign_op() (r: i64)
{
    mut r = 0
    if cur_type() == TK_OP {
        if cur_val() == OP_ADD_ASSIGN { mut r = '+' }
        if cur_val() == OP_SUB_ASSIGN { mut r = '-' }
        if cur_val() == OP_MUL_ASSIGN { mut r = '*' }
        if cur_val() == OP_DIV_ASSIGN { mut r = '/' }
        if cur_val() == OP_MOD_ASSIGN { mut r = '%' }
        if cur_val() == OP_AND_ASSIGN { mut r = '&' }
        if cur_val() == OP_OR_ASSIGN { mut r = '|' }
        if cur_val() == OP_XOR_ASSIGN { mut r = '^' }
        if cur_val() == OP_SHL_ASSIGN { mut r = OP_SHL }
        if cur_val() == OP_SHR_ASSIGN { mut r = OP_SHR }
    }
}

// NAME { FIELD: VALUE, ... }, a value of the struct name (node ND_STRUCT_LIT:
// the name and the list of fields, each an assignment).  The { is next.
fn parse_struct_value(name: i64) (r: i64)
{
    let first: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let fname: i64 = 0
    let line: i64 = 0
    mut line = cur_line()
    mut r = advance()
    while is_op('}') == 0 && cur_type() == TK_IDENT {
        mut fname = cur_val()
        mut r = advance()
        mut r = expect_op(':', "expected : after the name of a field")
        mut w = parse_expr()
        mut w = emit_stmtlist(emit_assign(emit_ident(fname), w), 0)
        if first == 0 {
            mut first = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        if is_op(',') == 1 {
            mut r = advance()
        } else if is_op('}') == 0 && cur_type() == TK_IDENT {
            if __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() { mut r = unexpected("expected , or } after the value of a field") }
        }
    }
    mut r = expect_op('}', "expected a field or } in a struct value")
    mut r = emit_node(ND_STRUCT_LIT, str_hash(name), first, 0, 0)
    __mem_store(g_ast_line + r * 8, line)
}

// 1 when name( begins make(T) or __size_of(T).  A program that has a
// function make of its own calls that one, as it does for every builtin.
fn is_type_form(name: i64) (r: i64)
{
    let i: i64 = 0
    mut r = my_str_eq(name, "__size_of")
    if my_str_eq(name, "make") == 1 {
        mut r = 1
        while i + 1 < g_tok_count {
            if __mem_load(g_tok_type + i * 8) == TK_KW && __mem_load(g_tok_type + i * 8 + 8) == TK_IDENT {
                if __mem_load(g_tok_val + i * 8) == KW_FN {
                    if my_str_eq(__mem_load(g_tok_val + i * 8 + 8), "make") == 1 { mut r = 0 }
                }
            }
            mut i = i + 1
        }
    }
}

// make(T): the address of a new T in memory, all 0 (node ND_MAKE, the
// type), and __size_of(T): the bytes that a T takes there (node ND_SIZE_OF).
// The ( is read.
fn parse_type_form(name: i64) (r: i64)
{
    let t: i64 = 0
    let k: i64 = 0
    mut k = ND_MAKE
    if my_str_eq(name, "__size_of") == 1 { mut k = ND_SIZE_OF }
    mut t = need_type()
    if k == ND_MAKE && is_op(',') == 1 {
        mut r = unexpected("make(T) makes one T and gives its address, and make([T], n) a slice of n; expected )")
        mut r = skip_list()
    }
    mut r = expect_op(')', "expected ) after the type")
    mut r = emit_node(k, t, 0, 0, 0)
}

// [a, b, c] or [a, b, c,]: a new slice of these values (node ND_SLICE_LIT: the elements in
// a chain of list nodes in a, as the arguments of a call; ck_slice_lit
// puts the type of the slice into val).  The [ is next.
fn parse_slice_lit() (r: i64)
{
    let first: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let e: i64 = 0
    let line: i64 = 0
    mut line = cur_line()
    mut e = advance()
    if is_op(']') == 1 {
        mut e = error_at(line, "a slice without elements is make([T], 0)", 0)
        mut e = advance()
    } else {
        mut e = parse_expr()
        mut first = emit_stmtlist(e, 0)
        mut last = first
        // a , may follow the last element
        while is_op(',') == 1 {
            mut e = advance()
            if is_op(']') == 0 {
                mut e = parse_expr()
                mut w = emit_stmtlist(e, 0)
                __mem_store(g_ast_b + last * 8, w)
                mut last = w
            }
        }
        mut e = expect_op(']', "expected , or ] behind an element of the slice")
    }
    mut r = emit_node(ND_SLICE_LIT, 0, first, 0, 0)
    __mem_store(g_ast_line + r * 8, line)
}

fn parse_primary() (r: i64)
{
    let t: i64 = 0
    let nd: i64 = 0
    let name: i64 = 0
    let first_arg: i64 = 0
    let next_arg: i64 = 0
    let fa0: i64 = 0
    let fa1: i64 = 0
    mut t = cur_type()
    if is_op('|') == 1 {
        mut nd = parse_closure()
    } else if is_op(OP_OR_OR) == 1 {
        mut nd = parse_closure()
    } else if t == TK_INT {
        mut nd = emit_int(cur_val())
        mut r = advance()
    } else if t == TK_FLOAT {
        let fptr: i64 = 0
        mut fptr = cur_val()
        if __mem_load(fptr) == 0 - 1 {
            mut r = error_at(cur_line(), "a float literal too large for an f64", 0)
        }
        mut nd = emit_float(__mem_load(fptr), __mem_load(fptr + 8))
        mut r = advance()
    } else if t == TK_STR {
        mut nd = emit_str(cur_val())
        mut r = advance()
    } else if t == TK_IDENT {
        mut name = cur_val()
        mut r = advance()
        // T::f: the function f of an impl block of T, whose name is T.f
        // (=== Methods ===)
        if is_op(OP_COLON_COLON) == 1 {
            mut r = advance()
            mut name = im_self_name(name)
            if cur_type() == TK_IDENT {
                mut name = str_join(str_join(name, "."), cur_val()) + 0
                mut r = advance()
            } else {
                mut r = unexpected("expected the name of a function after ::")
            }
        }
        if is_op('(') == 1 && at_line_start() == 0 {
            mut r = advance()
            if g_par_ens == 1 && my_str_eq(name, "old") == 1 {
                mut nd = parse_old()
                mut first_arg = 0 - 1
            } else if is_op('[') == 1 && my_str_eq(name, "__size_of") == 0 {
                if slice_form(name) > 0 {
                    mut nd = parse_slice_form(slice_form(name))
                    mut first_arg = 0 - 1
                }
            } else if is_type_form(name) == 1 {
                mut nd = parse_type_form(name)
                mut first_arg = 0 - 1
            }
            if first_arg == 0 - 1 {
                mut first_arg = 0
            } else {
                if is_op(')') == 0 {
                    let a0: i64 = 0
                    mut a0 = g_tok_idx
                    mut fa0 = a0
                    mut first_arg = parse_expr()
                    if g_emit_graph == 1 { mut r = eg_cap_note(name, first_arg, a0) }
                    let arg_last: i64 = 0
                    mut arg_last = emit_stmtlist(first_arg, 0)
                    mut first_arg = arg_last
                    while is_op(',') == 1 {
                        mut r = advance()
                        if fa1 == 0 { mut fa1 = g_tok_idx }
                        mut next_arg = parse_expr()
                        let arg_wrapper: i64 = 0
                        mut arg_wrapper = emit_stmtlist(next_arg, 0)
                        __mem_store(g_ast_b + arg_last * 8, arg_wrapper)
                        mut arg_last = arg_wrapper
                    }
                }
                if is_op(')') == 1 {
                    mut r = advance()
                } else {
                    mut r = error_at(cur_line(), "expected , or ) in the arguments of", name)
                }
                mut nd = emit_call(name, first_arg)
                if g_bi_warned == 0 && __byte_load(name, 0) == '_' && __byte_load(name, 1) == '_' {
                    mut r = builtin_warn(name, ast_line(nd))
                }
                // graph_eval(NODE, VALUES) (=== Graphs on given values ===)
                if my_str_eq(name, "graph_eval") == 1 { mut r = ge_note(nd) }
                // format and buf_format need the format text (=== Formatting ===)
                mut r = fm_note(name, fa0, fa1)
            }
        } else {
            let is_sl: i64 = 0
            mut is_sl = 0
            if is_op('{') == 1 {
                if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_IDENT {
                    if __mem_load(g_tok_type + (g_tok_idx + 2) * 8) == TK_OP {
                        if __mem_load(g_tok_val + (g_tok_idx + 2) * 8) == ':' {
                            mut is_sl = 1
                        }
                    }
                }
            }
            if is_sl == 1 {
                mut nd = parse_struct_value(im_self_name(name))
            } else {
                mut nd = emit_name(name)
            }
        }
    } else if is_op('(') == 1 {
        mut r = advance()
        mut nd = parse_expr()
        mut r = expect_op(')', "expected )")
    } else if is_op('[') == 1 {
        mut nd = parse_slice_lit()
    } else {
        // anything else is no expression.  A } is left for the
        // block that it ends.
        mut r = not_an_expr()
        mut nd = emit_int(0)
        if is_op('}') == 0 && cur_type() != TK_EOF { mut r = advance() }
    }
    mut r = nd
}

// The arguments of a call after its (, up to and with the ): their list
// (emit_stmtlist), 0 for none.  name is the function, for the message.
fn parse_call_args(name: string) (r: i64)
{
    let last: i64 = 0
    let w: i64 = 0
    let e: i64 = 0
    mut r = 0
    if is_op(')') == 0 {
        mut e = parse_expr()
        mut r = emit_stmtlist(e, 0)
        mut last = r
        while is_op(',') == 1 {
            mut e = advance()
            mut e = parse_expr()
            mut w = emit_stmtlist(e, 0)
            mut e = put_b(last, w)
            mut last = w
        }
    }
    if is_op(')') == 1 {
        mut e = advance()
    } else {
        mut e = error_at(cur_line(), "expected , or ) in the arguments of", name)
    }
}

fn parse_postfix() (r: i64)
{
    let nd: i64 = 0
    let args: i64 = 0
    let fname: string = 0
    let idx: i64 = 0
    let hi: i64 = 0
    let done: i64 = 0
    mut nd = parse_primary()
    // a local: the expressions inside [ ] come back here (a global set
    // by them ended the loop, so a[i][j] lost [j])
    mut done = 0
    while done == 0 {
        if is_op('.') == 1 {
            mut r = advance()
            mut fname = "_"
            if cur_type() == TK_IDENT {
                mut fname = cur_val()
                mut r = advance()
            } else {
                mut r = unexpected("expected the name of a field after the .")
            }
            if is_op('(') == 1 && at_line_start() == 0 {
                // x.f(ARGS): a method of the type of x (=== Methods ===)
                mut r = advance()
                mut args = parse_call_args(fname)
                mut nd = emit_node(ND_METHOD, fname + 0, nd, args, 0)
            } else {
                mut nd = emit_field(fname, nd)
            }
        } else if is_op('[') == 1 && at_line_start() == 0 {
            mut r = advance()
            // s[a..b], s[a..], s[..b], s[..]: a part of a slice
            mut idx = 0
            if is_op(OP_DOT_DOT) == 0 {
                mut idx = parse_expr()
            }
            if is_op(OP_DOT_DOT) == 1 {
                mut r = advance()
                mut hi = 0
                if is_op(']') == 0 {
                    mut hi = parse_expr()
                }
                mut nd = emit_node(ND_SUBSLICE, 0, nd, idx, hi)
            } else {
                mut nd = emit_index(nd, idx)
            }
            if is_op(']') == 1 {
                mut r = advance()
            } else {
                mut r = error_at(cur_line(), "expected ] after the index", 0)
            }
        } else if is_op('?') == 1 {
            // e? (node ND_TRY): the value that Ok holds, or the
            // function returns e when it is Err (ck_try)
            mut r = advance()
            mut nd = emit_node(ND_TRY, 0, nd, 0, 0)
        } else {
            mut done = 1
        }
    }
    mut r = nd
}

// The f32 bits of a float literal with the sign turned (-1, too large
// for an f32, stays -1).
fn neg_bits32(b: i64) (r: i64)
{
    mut r = b
    if b != 0 - 1 { mut r = b ^ (1 << 63) }
}

fn parse_unary() (r: i64)
{
    let nd: i64 = 0
    let operand: i64 = 0
    if is_op('-') == 1 {
        mut r = advance()
        mut operand = parse_unary()
        if __mem_load(g_ast_kind + operand * 8) == ND_FLOAT {
            // the negative of a float literal is a float literal: the
            // sign bit of both of its floats is set
            mut nd = emit_float(__mem_load(g_ast_val + operand * 8) ^ (1 << 63), neg_bits32(__mem_load(g_ast_a + operand * 8)))
        } else {
            mut nd = emit_unop('-', operand)
        }
    } else if is_op('!') == 1 {
        // !x: the logical not of a bool (the operator '!' in the
        // node), the bitwise not of an integer ('~').  See is_bool_node.
        mut r = advance()
        mut operand = parse_unary()
        if is_bool_node(operand) == 1 {
            mut nd = emit_unop('!', operand)
        } else {
            mut nd = emit_unop('~', operand)
        }
    } else if is_op('~') == 1 {
        mut r = parse_error("there is no ~ operator: write !x for the bitwise not of an integer")
        mut r = advance()
        mut nd = parse_unary()
    } else if is_kw(KW_AWAIT) == 1 {
        mut r = advance()
        mut operand = parse_unary()
        mut nd = emit_await(operand)
    } else if is_op('*') + is_op('&') > 0 {
        // *p: the value at the address p (node ND_DEREF);
        // &x: the address of the place x (node ND_ADDR)
        mut operand = 34
        if is_op('&') == 1 { mut operand = 35 }
        mut r = advance()
        mut nd = parse_unary()
        mut nd = emit_node(operand, 0, nd, 0, 0)
    } else {
        mut nd = parse_postfix()
    }
    mut r = nd
}
// Binary operators.  The operators of one level are read in a single loop,
// so that a chain which mixes them groups from the left: a - b + c is
// (a - b) + c.  Each of the *_op functions returns the operator at the
// current token when it belongs to the level, and 0 otherwise.

// 1 when the current token is the first one of its line, outside of ( )
// and [ ].  A * or a & there begins a new expression (*p, &x): it does
// not go on with the one of the line before.  Neither does a - (-x), a (
// after a name (no call) or a [ after a value (no index): `let a = 5`
// with a line `-1` below it made a 4, and `let b = f` with `(3)` below
// called f.  The line below is now a statement of its own, which
// check_used refuses when nothing uses its value.
fn at_line_start() (r: i64)
{
    mut r = 0
    if g_par_depth == 0 && g_tok_idx > 0 {
        if __mem_load(g_tok_line + (g_tok_idx - 1) * 8) != cur_line() { mut r = 1 }
    }
}

fn mul_op() (r: i64)
{
    mut r = 0
    if is_op('*') == 1 {
        if at_line_start() == 0 { mut r = 42 }
    }
    if is_op('/') == 1 { mut r = 47 }
    if is_op('%') == 1 { mut r = 37 }
}

fn parse_mul() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    let op: i64 = 0
    mut nd = parse_unary()
    mut op = mul_op()
    while op != 0 {
        mut r = advance()
        mut rhs = parse_unary()
        mut nd = emit_binop(op, nd, rhs)
        mut op = mul_op()
    }
    mut r = nd
}

fn add_op() (r: i64)
{
    mut r = 0
    if is_op('+') == 1 { mut r = 43 }
    if is_op('-') == 1 {
        if at_line_start() == 0 { mut r = 45 }
    }
}

fn parse_add() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    let op: i64 = 0
    mut nd = parse_mul()
    mut op = add_op()
    while op != 0 {
        mut r = advance()
        mut rhs = parse_mul()
        mut nd = emit_binop(op, nd, rhs)
        mut op = add_op()
    }
    mut r = nd
}

// The levels from here up to parse_logic_and follow SYNTAX.md and the C
// bootstrap.  Tightest first: << >>, then & ^ | on a level each, then
// < <= > >=, then == !=.  The bitwise operators bind tighter than the
// comparisons, as in Rust and unlike C, so a & 6 == 2 is (a & 6) == 2.

// << >>
fn shift_op() (r: i64)
{
    mut r = 0
    if is_op(OP_SHR) == 1 { mut r = 15854 }
    if is_op(OP_SHL) == 1 { mut r = 15420 }
}

fn parse_shift() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    let op: i64 = 0
    mut nd = parse_add()
    mut op = shift_op()
    while op != 0 {
        mut r = advance()
        mut rhs = parse_add()
        mut nd = emit_binop(op, nd, rhs)
        mut op = shift_op()
    }
    mut r = nd
}

// &
fn parse_bit_and() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_shift()
    while is_op('&') == 1 && at_line_start() == 0 {
        mut r = advance()
        mut rhs = parse_shift()
        mut nd = emit_binop('&', nd, rhs)
    }
    mut r = nd
}

// ^
fn parse_bit_xor() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_bit_and()
    while is_op('^') == 1 {
        mut r = advance()
        mut rhs = parse_bit_and()
        mut nd = emit_binop('^', nd, rhs)
    }
    mut r = nd
}

// |
fn parse_bit_or() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_bit_xor()
    while is_op('|') == 1 {
        mut r = advance()
        mut rhs = parse_bit_xor()
        mut nd = emit_binop('|', nd, rhs)
    }
    mut r = nd
}

// < > <= >=
fn cmp_op() (r: i64)
{
    mut r = 0
    if is_op('<') == 1 { mut r = 60 }
    if is_op(OP_LEFT_ARROW) == 1 { mut r = 60 }
    if is_op('>') == 1 { mut r = 62 }
    if is_op(OP_LE) == 1 { mut r = 15485 }
    if is_op(OP_GE) == 1 { mut r = 15997 }
}

fn parse_cmp() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    let op: i64 = 0
    mut nd = parse_bit_or()
    mut op = cmp_op()
    while op != 0 {
        if is_op(OP_LEFT_ARROW) == 1 {
            // <- outside yield PORT <- VALUE: the program meant < -
            mut r = error_at(cur_line(), "<- stands only in yield PORT <- VALUE; for less than a negative number write < -", 0)
            mut r = advance()
            mut rhs = emit_binop('-', emit_int(0), parse_bit_or())
        } else {
            mut r = advance()
            mut rhs = parse_bit_or()
        }
        mut nd = emit_binop(op, nd, rhs)
        mut op = cmp_op()
    }
    mut r = nd
}

// == !=
fn eq_op() (r: i64)
{
    mut r = 0
    if is_op(OP_EQ) == 1 { mut r = 15677 }
    if is_op(OP_NE) == 1 { mut r = 8645 }
}

fn parse_eq_ne() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    let op: i64 = 0
    mut nd = parse_cmp()
    mut op = eq_op()
    while op != 0 {
        mut r = advance()
        mut rhs = parse_cmp()
        mut nd = emit_binop(op, nd, rhs)
        mut op = eq_op()
    }
    mut r = nd
}

// `and` and `or` are not operators (as in Rust; write && and ||).  The
// word op (9798 for and, 31870 for or) right after an operand on the same
// line is an error: the parser took it for the end of the expression and
// dropped the rest, so `if a == 2 and a < 2` tested a == 2 alone.  Gives
// 1 there, after the message, so that the caller reads the rest as the
// operator's right operand and the error comes once.
fn logic_word(op: i64) (r: i64)
{
    let w: i64 = 0
    mut r = 0
    if cur_type() == TK_IDENT && g_tok_idx > 0 {
        if __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
            if op == OP_AND_AND { mut w = my_str_eq(cur_val(), "and") }
            if op == OP_OR_OR { mut w = my_str_eq(cur_val(), "or") }
            if w == 1 {
                if op == OP_AND_AND {
                    mut r = error_at(cur_line(), "and is not an operator: write &&", 0)
                } else {
                    mut r = error_at(cur_line(), "or is not an operator: write ||", 0)
                }
                mut r = 1
            }
        }
    }
}

fn parse_logic_and() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_eq_ne()
    while is_op(OP_AND_AND) + logic_word(9798) > 0 {
        mut r = advance()
        mut rhs = parse_eq_ne()
        mut nd = emit_binop(OP_AND_AND, nd, rhs)
    }
    mut r = nd
}

fn parse_expr() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_logic_and()
    while is_op(OP_OR_OR) + logic_word(31870) > 0 {
        mut r = advance()
        mut rhs = parse_logic_and()
        mut nd = emit_binop(OP_OR_OR, nd, rhs)
    }
    mut r = nd
}

// === Statements and blocks ===

// A word of the language stands where a name is needed: an error that
// names the thing that needs it (what), and the word is passed over.
fn name_error(what: string) (r: i64)
{
    mut r = error_at(cur_line(), what, 0)
    mut r = advance()
}

// ( NAME: TYPE, ... ): the parameters of a function, or its results, where
// a name may stand alone (it is the type then, see unnamed_result).
fn parse_params() (r: i64)
{
    let pname: string = 0
    let pty: i64 = 0
    let p: i64 = 0
    let wrapper: i64 = 0
    let first: i64 = 0
    let last: i64 = 0
    let params_done: i64 = 0
    mut r = expect_op('(', "expected ( before the parameters")
    while params_done == 0 {
        if is_op(')') == 1 || cur_type() == TK_EOF {
            mut params_done = 1
        } else {
            mut pname = 0
            mut pty = 0
            if is_kw(KW_MUT) == 1 { mut r = advance() }
            if cur_type() == TK_KW && tok_is_op(g_tok_idx + 1, ':') == 1 {
                mut r = name_error("a parameter needs a name that is not a word of the language (such as in or loop)")
                mut pname = "_"
            } else if cur_type() == TK_IDENT {
                mut pname = cur_val()
                mut r = advance()
            } else if is_op('[') + is_op('*') > 0 {
                // a result without a name: ([f32])
                mut pty = parse_type_ext()
                mut pname = ty_name(pty)
            }
            if pname == 0 {
                mut r = unexpected("expected a parameter, NAME: TYPE, or )")
                mut r = skip_list_item()
                // at a brace: the list has no )
                if is_op(',') == 0 { mut params_done = 1 }
            } else {
                if is_op(':') == 1 {
                    mut r = advance()
                    mut pty = need_type()
                } else if g_impl_on == 1 && g_pp_rets == 0 && first == 0 && my_str_eq(pname, "self") == 1 {
                    // self alone: a value of the type of the impl block
                    mut pty = g_impl_ty
                }
                if g_impl_on == 1 && g_gx_on == 0 && g_pp_rets == 0 && first == 0 && my_str_eq(pname, "self") == 1 {
                    mut r = im_self_type(pty)
                }
                mut r = bool_var_set(pname, is_bool_type(pty))
                mut r = chan_var_set(pname, pty)
                mut wrapper = first
                while wrapper > 0 {
                    if my_str_eq(extract_name(wrapper), pname) == 1 && pty != 0 {
                        mut r = error_at(cur_line(), "there is a parameter or a result of this name already", pname)
                    }
                    mut wrapper = __mem_load(g_ast_b + wrapper * 8)
                }
                mut p = emit_param(pname, pty)
                mut wrapper = emit_stmtlist(p, 0)
                if first == 0 {
                    mut first = wrapper
                } else {
                    __mem_store(g_ast_b + last * 8, wrapper)
                }
                mut last = wrapper
                if is_op(',') == 0 && is_op(')') == 0 {
                    mut r = unexpected("expected , or ) after a parameter")
                    mut r = skip_list_item()
                    if is_op(',') == 0 { mut params_done = 1 }
                }
            }
            if is_op(',') == 1 { mut r = advance() }
        }
    }
    mut r = expect_op(')', "expected ) after the parameters")
    mut r = first
}

// After an error in a list in parentheses: on to the next , or ) of the
// list, but not over a brace or the end of the file.
fn skip_list_item() (r: i64)
{
    let depth: i64 = 0
    let done: i64 = 0
    while done == 0 {
        if cur_type() == TK_EOF { mut done = 1 }
        if is_op('{') + is_op('}') > 0 { mut done = 1 }
        if depth == 0 {
            if is_op(',') + is_op(')') > 0 { mut done = 1 }
        }
        if is_op('(') == 1 { mut depth = depth + 1 }
        if is_op(')') == 1 { mut depth = depth - 1 }
        if done == 0 { mut r = advance() }
    }
    mut r = 0
}

// A type has to stand here: its number, as parse_type_ext gives it.
fn need_type() (r: i64)
{
    let r2: i64 = 0
    if cur_type() == TK_IDENT || is_op('[') == 1 || is_op('*') == 1 || is_kw(KW_FN) == 1 {
        mut r = parse_type_ext()
    } else {
        mut r2 = unexpected("expected a type")
        mut r = TY_I64
    }
}

// A statement whose value goes nowhere, for example x == 1 where mut x = 1
// was meant: an expression that calls nothing, before another statement or
// at the end of the body of a loop.
fn check_used(s: i64, line: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    mut k = __mem_load(g_ast_kind + s * 8)
    mut v = __mem_load(g_ast_val + s * 8)
    mut r = 0
    if k == ND_INT || k == ND_STR || k == ND_IDENT || k == ND_UNOP || k == ND_FIELD || k == ND_INDEX || k == ND_FLOAT || k == ND_CLOSURE { mut r = 1 }
    if k >= ND_DEREF && k <= ND_SIZE_OF { mut r = 1 }
    if k == ND_SLICE_LIT { mut r = 1 }
    // a && f() calls f only when a is true: a statement
    if k == ND_BINOP && v != OP_AND_AND && v != OP_OR_OR { mut r = 1 }
    if r == 1 {
        if line == g_err_place {
            // what follows an error on its line (see unexpected)
            mut g_compile_errors = g_compile_errors + 1
        } else if g_stmt_lead == '-' {
            mut r = error_at(line, "a line that begins with - is a statement of its own, and nothing uses its value; to go on with the line above, end that line with the -", 0)
        } else if g_stmt_lead == '(' {
            mut r = error_at(line, "a line that begins with ( is a statement of its own, and nothing uses its value; a call has its ( on the line of its name", 0)
        } else if g_stmt_lead == '[' {
            mut r = error_at(line, "a line that begins with [ is a statement of its own, and nothing uses its value; an index has its [ on the line of the value", 0)
        } else {
            mut r = error_at(line, "nothing uses the value of this expression; mut NAME = VALUE sets a variable", 0)
        }
    }
    mut g_stmt_lead = 0
    mut r = 0
}

// The body of a loop: a block whose last statement gives no value.
fn parse_body() (r: i64)
{
    let w: i64 = 0
    let s: i64 = 0
    let e: i64 = 0
    mut r = parse_block()
    mut w = r
    while w > 0 {
        mut s = __mem_load(g_ast_a + w * 8)
        mut w = __mem_load(g_ast_b + w * 8)
    }
    if s > 0 { mut e = check_used(s, __mem_load(g_ast_line + s * 8)) }
}

fn parse_block() (r: i64)
{
    let first: i64 = 0
    let last: i64 = 0
    let s: i64 = 0
    let wrapper: i64 = 0
    let blk_done: i64 = 0
    let line: i64 = 0
    let line2: i64 = 0
    let k: i64 = 0
    let ended: i64 = 0
    let depth: i64 = 0
    let lead: i64 = 0
    let last_lead: i64 = 0
    // Without the {, the statements up to the next } became the block
    // and the words before them were dropped without a message.
    mut line = cur_line()
    mut depth = g_par_depth
    mut g_par_depth = 0
    if is_op('{') == 1 {
        mut r = advance()
    } else {
        mut r = unexpected("expected { to open a block")
    }
    while blk_done == 0 {
        if is_op('}') == 1 {
            mut blk_done = 1
        } else if is_op(';') == 1 {
            // a ; after a statement says nothing
            mut r = advance()
        } else if cur_type() == TK_EOF {
            mut blk_done = 1
            mut r = error_at(line, "this block has no } at its end", 0)
        } else {
            mut line2 = cur_line()
            mut lead = 0
            if is_op('-') + is_op('(') + is_op('[') > 0 { mut lead = cur_val() }
            mut s = parse_stmt()
            mut k = __mem_load(g_ast_kind + s * 8)
            if ended == 1 {
                mut r = warn_at(line2, "unreachable code after return, break or continue", 0)
            }
            mut ended = ended * 2
            if k == ND_RETURN || k == ND_BREAK || k == ND_CONTINUE { mut ended = 1 }
            if is_op('}') == 0 {
                mut g_stmt_lead = lead
                mut r = check_used(s, line2)
            }
            mut last_lead = lead
            mut wrapper = emit_stmtlist(s, 0)
            if first == 0 {
                mut first = wrapper
            } else {
                __mem_store(g_ast_b + last * 8, wrapper)
            }
            mut last = wrapper
        }
    }
    if is_op('}') == 1 { mut r = advance() }
    mut g_par_depth = depth
    // for parse_body, which checks the last statement
    mut g_stmt_lead = last_lead
    mut r = first
}

// let (a, b) = f(...) and mut (a, b) = f(...) take the results of a
// function that gives several (node ND_LET_MULTI: val 1 for let, a the list
// of names, b the call).  The parser reads them here; dfvm_multi_let
// checks the call and writes the code.
fn parse_let() (r: i64)
{
    let t: i64 = 0
    mut t = g_tok_idx + 1
    if is_kw(KW_LET) == 1 {
        if __mem_load(g_tok_type + t * 8) == TK_KW {
            if __mem_load(g_tok_val + t * 8) == KW_MUT { mut t = t + 1 }
        }
    }
    if tok_is_op(t, '(') == 1 {
        mut r = parse_let_results()
    } else {
        mut r = parse_let_one()
    }
}

// A name of let (a, b) = f(...) is a bool when the result of f at its
// place is one (for the ! operator).  f may come later in the file, so
// the tokens are searched: fn f ... ( ... ) ( RESULTS ).
fn result_is_bool(fname: i64, k: i64) (r: i64)
{
    let i: i64 = 0
    let depth: i64 = 0
    let n: i64 = 0
    let found: i64 = 0
    mut r = 0
    mut i = 0
    while __mem_load(g_tok_type + i * 8) != TK_EOF && found == 0 {
        if __mem_load(g_tok_type + i * 8) == TK_KW && __mem_load(g_tok_val + i * 8) == KW_FN {
            if __mem_load(g_tok_type + (i + 1) * 8) == TK_IDENT {
                if my_str_eq(__mem_load(g_tok_val + (i + 1) * 8), fname) == 1 {
                    mut found = i + 2
                }
            }
        }
        mut i = i + 1
    }
    if found > 0 {
        // the parameters: from the first ( to its )
        mut i = found
        while __mem_load(g_tok_type + i * 8) != TK_EOF && tok_is_op(i, '(') == 0 { mut i = i + 1 }
        mut depth = 0
        mut found = 0
        while __mem_load(g_tok_type + i * 8) != TK_EOF && found == 0 {
            if tok_is_op(i, '(') == 1 { mut depth = depth + 1 }
            if tok_is_op(i, ')') == 1 {
                mut depth = depth - 1
                if depth == 0 { mut found = i + 1 }
            }
            mut i = i + 1
        }
    }
    if found > 0 {
        // the results: NAME : TYPE, ... at the place k
        if tok_is_op(found, '(') == 1 {
            mut i = found + 1
            mut n = 0
            while __mem_load(g_tok_type + i * 8) != TK_EOF && tok_is_op(i, ')') == 0 {
                if tok_is_op(i, ',') == 1 {
                    mut n = n + 1
                } else if n == k && tok_is_op(i, ':') == 1 {
                    if __mem_load(g_tok_type + (i + 1) * 8) == TK_IDENT {
                        mut r = is_bool_name(__mem_load(g_tok_val + (i + 1) * 8))
                    }
                }
                mut i = i + 1
            }
        }
    }
}

fn parse_let_results() (r: i64)
{
    let is_decl: i64 = 0
    let line: i64 = 0
    let first: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let init: i64 = 0
    let done: i64 = 0
    let n: i64 = 0
    let fname: i64 = 0
    let p: i64 = 0
    mut line = cur_line()
    mut is_decl = is_kw(KW_LET)
    mut r = advance()
    if is_kw(KW_MUT) == 1 { mut r = advance() }
    mut r = advance()
    while done == 0 {
        if cur_type() == TK_IDENT {
            mut w = emit_stmtlist(emit_ident(cur_val()), 0)
            if first == 0 { mut first = w } else { __mem_store(g_ast_b + last * 8, w) }
            mut last = w
            mut n = n + 1
            mut r = advance()
            if is_op(',') == 1 {
                mut r = advance()
            } else {
                mut done = 1
            }
        } else if cur_type() == TK_KW {
            mut r = name_error("a variable needs a name that is not a word of the language (such as in or loop)")
        } else {
            mut r = error_at(cur_line(), "let (NAME, NAME, ...) = CALL: expected a name", 0)
            mut done = 1
        }
    }
    if is_op(')') == 1 {
        mut r = advance()
    } else {
        mut r = error_at(cur_line(), "expected ) after the names", 0)
    }
    if is_op('=') == 1 {
        mut r = advance()
        mut init = parse_expr()
    } else {
        mut r = error_at(cur_line(), "let (NAME, NAME, ...) = CALL: expected =", 0)
    }
    if n < 2 {
        mut r = error_at(line, "let (NAME, NAME, ...) takes two results or more; for one write let NAME = ...", 0)
    }
    // the names are numbers, or bools where the function's results are
    if init > 0 {
        if __mem_load(g_ast_kind + init * 8) == ND_CALL { mut fname = __mem_load(g_ast_val + init * 8) }
    }
    mut p = first
    mut n = 0
    while p > 0 {
        mut w = __mem_load(g_ast_val + __mem_load(g_ast_a + p * 8) * 8)
        if fname != 0 {
            mut r = bool_var_set(w, result_is_bool(fname, n))
        } else {
            mut r = bool_var_set(w, 0)
        }
        mut n = n + 1
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut r = emit_node(ND_LET_MULTI, is_decl, first, init, 0)
    __mem_store(g_ast_line + r * 8, line)
}

fn parse_let_one() (r: i64)
{
    let name: string = 0
    let ty: i64 = 0
    let init: i64 = 0
    let target: i64 = 0
    let idx: i64 = 0
    let is_index: i64 = 0
    let is_decl: i64 = 0
    let op: i64 = 0
    let more: i64 = 0
    let fname: string = 0
    let line: i64 = 0
    // let declares, mut assigns
    mut line = cur_line()
    mut is_decl = is_kw(KW_LET)
    mut r = advance()
    if is_kw(KW_MUT) == 1 {
        mut r = advance()
    }
    mut name = "_"
    mut more = 1
    if is_op('*') == 1 {
        // mut *p = v: the value at the address p
        mut is_index = 1
        mut more = 0
        mut r = advance()
        mut target = emit_node(ND_DEREF, 0, parse_unary(), 0, 0)
    } else {
        if cur_type() == TK_IDENT {
            mut name = cur_val()
            mut r = advance()
        } else if cur_type() == TK_KW {
            mut r = name_error("a variable needs a name that is not a word of the language (such as in or loop)")
        } else {
            mut r = unexpected("expected the name of a variable")
        }
        mut target = emit_ident(name)
    }
    // the place: NAME, then indexes and fields in any order
    // (`mut xs[i] = v`, `mut p.x = v`, `mut b.data[i] = v`)
    while more == 1 {
        if is_op('[') == 1 {
            mut is_index = 1
            mut r = advance()
            mut idx = parse_expr()
            mut r = expect_op(']', "expected ] after the index")
            mut target = emit_index(target, idx)
        } else if is_op('.') == 1 {
            mut is_index = 1
            mut r = advance()
            mut fname = "_"
            if cur_type() == TK_IDENT {
                mut fname = cur_val()
                mut r = advance()
            } else {
                mut r = unexpected("expected the name of a field after the .")
            }
            mut target = emit_field(fname, target)
        } else {
            mut more = 0
        }
    }
    if is_index == 1 && is_decl == 1 {
        mut r = error_at(line, "let makes a new variable; to change an element or a field write mut", name)
    }
    if is_op(':') == 1 {
        mut r = advance()
        mut ty = need_type()
    }
    if is_decl == 1 && is_index == 0 { mut r = chan_var_set(name, ty) }
    mut op = is_assign_op()
    if op != 0 {
        // mut a += b is mut a = a + b
        if is_decl == 1 { mut r = error_at(cur_line(), "a new variable starts with =; it has no value to change yet", name) }
        mut r = advance()
        mut init = parse_expr()
        mut init = emit_binop(op, target, init)
        mut r = emit_assign(target, init)
    } else if is_op('=') == 1 {
        mut r = advance()
        if is_kw(KW_IF) + is_kw(KW_MATCH) > 0 {
            // the value of an if or a match: every branch sets the place
            mut r = parse_value_branches(is_decl, name, ty, target, is_index)
        } else {
            mut init = parse_expr()
            mut r = set_place(is_decl, name, ty, target, is_index, init)
        }
    } else {
        if is_decl == 0 || is_index == 1 {
            mut r = unexpected("expected = or an operator such as += after the place that mut changes")
        } else if ty == 0 { mut r = error_at(line, "a new variable needs a type or a value: let NAME: TYPE = VALUE", name) }
        mut r = set_place(is_decl, name, ty, target, is_index, 0)
    }
}

// The statement that gives the place its value init (0: none, let NAME: T):
// a let (is_decl 1), an assignment (0) or a return (2).
fn set_place(is_decl: i64, name: string, ty: i64, target: i64, is_index: i64, init: i64) (r: i64)
{
    // For the ! operator: a declared type decides whether the name is a
    // bool; without one a let takes it from its value, as in Rust.
    if is_index == 0 {
        if ty != 0 {
            mut r = bool_var_set(name, is_bool_type(ty))
        } else if is_decl == 1 {
            if init > 0 {
                mut r = bool_var_set(name, is_bool_node(init))
            } else {
                mut r = bool_var_set(name, 0)
            }
        }
    }
    if is_index == 1 {
        mut r = emit_assign(target, init)
    } else if is_decl == 2 {
        mut r = emit_return(init)
    } else {
        mut r = emit_let(name, ty, init)
        // field c: 1 for mut, which needs a variable (dfvm_stmt_plain)
        if is_decl == 0 { __mem_store(g_ast_c + r * 8, 1) }
    }
}

// let NAME = if C { A } else { B } and let NAME = match E { P => A, ... }
// (also mut PLACE = ...): the if or match as a statement, with the let or
// the assignment of the place where each branch has its value.  All
// branches must give one: an if needs its else, a match all variants or _.
fn parse_value_branches(is_decl: i64, name: string, ty: i64, target: i64, is_index: i64) (r: i64)
{
    if is_kw(KW_IF) == 1 {
        mut r = parse_if()
    } else {
        mut r = parse_match()
        // dfvm_match checks that some arm always runs
        __mem_store(g_ast_c + r * 8, 1)
    }
    let r2: i64 = 0
    mut r2 = value_to_place(r, is_decl, name, ty, target, is_index)
    if is_decl == 1 && is_index == 0 { __mem_store(g_ast_val + r * 8, name) }
}

// 1 for the kinds of node that are expressions with a value.
fn is_value_kind(k: i64) (r: i64)
{
    mut r = 0
    if k >= ND_INT && k <= ND_INDEX || k >= ND_AWAIT && k <= ND_SUBSLICE || k >= ND_CONV && k <= ND_HEAP_VALUE || k == ND_TRY { mut r = 1 }
}

// The statement s is the value of the place (0: there is none): returns the
// statement that sets the place instead.
fn value_to_place(s: i64, is_decl: i64, name: string, ty: i64, target: i64, is_index: i64) (r: i64)
{
    let k: i64 = 0
    let c: i64 = 0
    let t: i64 = 0
    let r2: i64 = 0
    mut r = s
    if s > 0 { mut k = __mem_load(g_ast_kind + s * 8) }
    if k == ND_LIST {
        // a block: its last statement
        mut c = s
        while __mem_load(g_ast_b + c * 8) > 0 { mut c = __mem_load(g_ast_b + c * 8) }
        mut t = value_to_place(__mem_load(g_ast_a + c * 8), is_decl, name, ty, target, is_index)
        __mem_store(g_ast_a + c * 8, t)
    } else if k == ND_IF {
        mut t = value_to_place(__mem_load(g_ast_b + s * 8), is_decl, name, ty, target, is_index)
        __mem_store(g_ast_b + s * 8, t)
        if __mem_load(g_ast_c + s * 8) == 0 {
            mut r2 = error_at(ast_line(__mem_load(g_ast_a + s * 8)), "an if that gives a value needs an else", 0)
        } else {
            mut t = value_to_place(__mem_load(g_ast_c + s * 8), is_decl, name, ty, target, is_index)
            __mem_store(g_ast_c + s * 8, t)
        }
    } else if k == ND_MATCH {
        __mem_store(g_ast_c + s * 8, 1)
        mut c = __mem_load(g_ast_b + s * 8)
        while c > 0 {
            mut k = __mem_load(g_ast_a + c * 8)
            mut t = value_to_place(__mem_load(g_ast_b + k * 8), is_decl, name, ty, target, is_index)
            __mem_store(g_ast_b + k * 8, t)
            mut c = __mem_load(g_ast_b + c * 8)
        }
    } else if k == ND_RETURN || k == ND_BREAK || k == ND_CONTINUE {
        // return, break and continue leave without a value
        mut r = s
    } else if is_value_kind(k) == 1 {
        mut r = set_place(is_decl, name, ty, target, is_index, s)
        __mem_store(g_ast_line + r * 8, ast_line(s))
        // field c: 2 for the let of a branch, whose variable is declared
        // in the block around the if or match (ck_hoist_begin)
        if is_decl == 1 && is_index == 0 { __mem_store(g_ast_c + r * 8, 2) }
    } else {
        if s > 0 { mut t = ast_line(s) } else { mut t = cur_line() }
        mut r2 = error_at(t, "every branch of an if or match that gives a value ends with an expression", 0)
    }
}

fn parse_if() (r: i64)
{
    let cond: i64 = 0
    let then_blk: i64 = 0
    let else_blk: i64 = 0
    let start: i64 = 0
    mut r = advance()
    mut cond = parse_expr()
    mut then_blk = parse_block()
    if is_kw(KW_ELSE) == 1 {
        mut r = advance()
        if is_kw(KW_IF) == 1 {
            // else if: the if is the one statement of the else block.
            // (parse_block, given no {, took the statements up to the
            // end of the enclosing block into the else branch.)
            mut start = cur_line()
            mut else_blk = parse_if()
            if else_blk > 0 && else_blk < g_ast_cap { __mem_store(g_ast_start + else_blk * 8, start) }
            mut else_blk = emit_stmtlist(else_blk, 0)
        } else {
            mut else_blk = parse_block()
        }
    }
    mut r = emit_if(cond, then_blk, else_blk)
}

// while COND invariant E ... { BODY }: the invariants are the contracts 3
// in field c of the while (see "Contracts" in === Functions ===).
fn parse_while() (r: i64)
{
    let cond: i64 = 0
    let body: i64 = 0
    let saved_bool: i64 = 0
    let inv: i64 = 0
    mut r = advance()
    mut cond = parse_expr()
    mut inv = parse_contracts(3)
    mut saved_bool = g_bool_var_count
    mut body = parse_body()
    mut g_bool_var_count = saved_bool
    mut body = dec_turn(inv, body)
    mut r = emit_while(cond, body)
    __mem_store(g_ast_c + r * 8, inv)
    mut r = dec_while(inv, r)
}

// The contract decreases of the list c (8), 0 without; a second one is an
// error.
fn dec_of(c: i64) (r: i64)
{
    let e: i64 = 0
    mut r = 0
    while c > 0 {
        if __mem_load(g_ast_val + c * 8) == CONTRACT_DECREASES {
            if r > 0 {
                mut e = error_at(__mem_load(g_ast_line + c * 8), "one decreases is enough: its number gets smaller", 0)
            } else {
                mut r = c
            }
        }
        mut c = __mem_load(g_ast_b + c * 8)
    }
}

// A name of the hidden variables of a while with decreases: dec.pN.
fn dec_name(what: string, n: i64) (r: string)
{
    mut r = str_join(str_join("dec.", what), int_text(n))
}

fn dec_node(kind: i64, val: i64, a: i64, b: i64, c: i64, line: i64) (r: i64)
{
    mut r = emit_node(kind, val, a, b, c)
    __mem_store(g_ast_line + r * 8, line)
}

// The body of a while with decreases E, with the checks in front: the
// value of this turn, at least 0, and below that of the turn before.
fn dec_turn(inv: i64, body: i64) (r: i64)
{
    let d: i64 = 0
    let line: i64 = 0
    let t: i64 = 0
    let x: i64 = 0
    mut r = body
    mut d = dec_of(inv)
    if d > 0 {
        mut g_dec_n = g_dec_n + 1
        mut line = __mem_load(g_ast_line + d * 8)
        // mut dec.pN = dec.tN and mut dec.fN = 0, after the checks
        mut x = dec_node(ND_LET, dec_name("f", g_dec_n) + 0, 0, emit_int(0), 1, line)
        mut r = emit_stmtlist(x, r)
        mut x = dec_node(ND_LET, dec_name("p", g_dec_n) + 0, 0, emit_ident(dec_name("t", g_dec_n)), 1, line)
        mut r = emit_stmtlist(x, r)
        // dec.fN == 1 || dec.tN < dec.pN
        mut t = emit_binop(OP_OR_OR, emit_binop(OP_EQ, emit_ident(dec_name("f", g_dec_n)), emit_int(1)), emit_binop('<', emit_ident(dec_name("t", g_dec_n)), emit_ident(dec_name("p", g_dec_n))))
        mut r = emit_stmtlist(dec_node(ND_CONTRACT, 9, t, 0, d, line), r)
        // dec.tN >= 0
        mut t = emit_binop(OP_GE, emit_ident(dec_name("t", g_dec_n)), emit_int(0))
        mut r = emit_stmtlist(dec_node(ND_CONTRACT, 9, t, 0, d, line), r)
        // let dec.tN: i64 = E
        mut x = dec_node(ND_LET, dec_name("t", g_dec_n) + 0, TY_I64, __mem_load(g_ast_a + d * 8), 0, line)
        mut r = emit_stmtlist(x, r)
    }
}

// The while w with decreases, behind the lets of its hidden variables.
fn dec_while(inv: i64, w: i64) (r: i64)
{
    let d: i64 = 0
    let line: i64 = 0
    mut r = w
    mut d = dec_of(inv)
    if d > 0 {
        mut line = __mem_load(g_ast_line + d * 8)
        mut r = emit_stmtlist(w, 0)
        mut r = emit_stmtlist(dec_node(ND_LET, dec_name("f", g_dec_n) + 0, TY_I64, emit_int(1), 0, line), r)
        mut r = emit_stmtlist(dec_node(ND_LET, dec_name("p", g_dec_n) + 0, TY_I64, emit_int(0), 0, line), r)
    }
}

// loop BLOCK runs the block until a break leaves it: a while whose
// condition is the constant 1.
fn parse_loop() (r: i64)
{
    let body: i64 = 0
    let saved_bool: i64 = 0
    mut r = advance()
    mut saved_bool = g_bool_var_count
    mut body = parse_body()
    mut g_bool_var_count = saved_bool
    mut r = emit_while(emit_node(ND_INT, 1, 1, 0, 0), body)
}

// 1 at region { (region is no word of the language: only in front of a
// block does it start one).
fn is_region_start() (r: i64)
{
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "region") == 1 {
            if tok_is_op(g_tok_idx + 1, '{') == 1 { mut r = 1 }
        }
    }
}

// region { ... }: the memory that make and the builtins of strings take
// in the block is an arena, which goes back as a whole at its end (see
// "Regions" in === Names and types ===).  Node ND_REGION: val the first node of
// the block (its nodes lie from there to the region node), a the block.
fn parse_region() (r: i64)
{
    let first: i64 = 0
    let body: i64 = 0
    let saved_bool: i64 = 0
    let line: i64 = 0
    mut line = cur_line()
    mut r = advance()
    mut first = g_ast_count
    mut saved_bool = g_bool_var_count
    mut body = parse_body()
    mut g_bool_var_count = saved_bool
    mut r = emit_node(ND_REGION, first, body, 0, 0)
    __mem_store(g_ast_line + r * 8, line)
}

fn parse_return() (r: i64)
{
    let val: i64 = 0
    mut r = advance()
    // return alone: before } or ;, or before the , of a match arm
    if is_kw(KW_IF) + is_kw(KW_MATCH) > 0 {
        // return if C { A } else { B }: each branch returns its value
        mut r = parse_value_branches(2, "return", 0, 0, 0)
    } else {
        if is_op('}') + is_op(';') + is_op(',') == 0 && cur_type() != TK_EOF {
            mut val = parse_expr()
        }
        mut r = emit_return(val)
    }
}

// A result without a name, (T): parse_params reads T as the name of a
// result without a type.  Its type is T.
fn unnamed_result(rets: i64, line: i64) (r: i64)
{
    let p: i64 = 0
    let nm: i64 = 0
    mut r = 0
    mut p = rets
    while p > 0 {
        if extract_type(p) == 0 {
            mut nm = extract_name(p)
            if nm != 0 {
                __mem_store(g_ast_a + __mem_load(g_ast_a + p * 8) * 8, ty_named(nm, line))
            }
        }
        mut p = extract_next(p)
    }
}

// The results of the function being parsed (a list of ND_PARAM nodes), for
// yield PORT <- VALUE: the ports of a coroutine are its results.
let g_cur_rets: i64 = 0

// The number of the port called name in the coroutine being parsed (its
// place among the results, from 0), or -1.
fn yield_port(name: i64) (r: i64)
{
    let p: i64 = 0
    let i: i64 = 0
    mut r = 0 - 1
    mut p = g_cur_rets
    while p > 0 {
        if my_str_eq(extract_name(p), name) == 1 {
            if r < 0 { mut r = i }
        }
        mut i = i + 1
        mut p = extract_next(p)
    }
}

fn parse_yield() (r: i64)
{
    let val: i64 = 0
    let port: i64 = 0
    let pname: i64 = 0
    let line: i64 = 0
    let done: i64 = 0
    mut line = cur_line()
    mut r = advance()
    // yield PORT <- VALUE (SYNTAX.md): VALUE goes out on the result PORT
    // of the coroutine, as __yield_to(number of PORT, VALUE) does.  <-
    // is one token, so this is not yield PORT < -VALUE.
    if cur_type() == TK_IDENT {
        if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_OP {
            if __mem_load(g_tok_val + (g_tok_idx + 1) * 8) == OP_LEFT_ARROW {
                mut pname = cur_val()
                mut r = advance()
                mut r = advance()
                mut val = parse_expr()
                mut port = yield_port(pname)
                if g_is_coro == 0 {
                    mut r = error_at(line, "yield PORT <- VALUE stands in a coroutine (coro), whose results are its ports", pname)
                } else if port < 0 {
                    mut r = error_at(line, "yield PORT <- VALUE: the port is a result of the coroutine, as in coro f() (out: i64, err: i64)", pname)
                    mut port = 0
                }
                mut done = emit_call("__yield_to", gp_args(emit_int(port), val, 0))
                __mem_store(g_ast_line + done * 8, line)
            }
        }
    }
    if done > 0 {
        mut r = done
    } else {
        if g_is_coro == 0 {
            mut r = error_at(line, "yield stands in a coroutine (coro)", 0)
        }
        if is_op('}') + is_op(';') == 0 && cur_type() != TK_EOF { mut val = parse_expr() }
        mut r = emit_yield(val)
    }
}

// --- loops over a channel --------------------------------------------------
//
// for v in c, where c is declared as chan<T>, takes values out of the
// channel until it is closed and empty.  It may stand in a coroutine only,
// since it waits, and several coroutines may loop over one channel: each
// value goes to one of them.

let g_chan_var: i64 = 0     // the channels of the function: hash, type T
let g_chan_var_n: i64 = 0
let g_pp_rets: i64 = 0      // 1 while parse_params reads results

// The variable name is declared with the type ty.  A parameter
// stream<T> is a channel that the coroutine reads (an edge it gets in a
// graph); a result stream<T> is a port that it yields to, no variable.
fn chan_var_set(name: string, ty: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let is: i64 = 0
    if g_chan_var == 0 { mut g_chan_var = malloc(16384) }
    if ty_kind(ty) == TYK_CHAN { mut is = 1 }
    if ty_kind(ty) == TYK_STREAM && g_pp_rets == 0 { mut is = 1 }
    if name != 0 {
        mut h = str_hash(name)
        // the same name again: the last declaration counts
        while i < g_chan_var_n {
            if __mem_load(g_chan_var + i * 16) == h { __mem_store(g_chan_var + i * 16, 0) }
            mut i = i + 1
        }
        if is == 1 {
            if g_chan_var_n < 1024 {
                __mem_store(g_chan_var + g_chan_var_n * 16, h)
                __mem_store(g_chan_var + g_chan_var_n * 16 + 8, ty_of(ty))
                mut g_chan_var_n = g_chan_var_n + 1
            } else {
                mut r = error_at(cur_line(), "too many channels in one function (limit 1024)", 0)
            }
        }
    }
    mut r = 0
}

// The type of the values of the channel that the expression nd names, 0
// when it is no such name.
fn chan_var_elem(nd: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut r = 0
    if __mem_load(g_ast_kind + nd * 8) == ND_IDENT {
        mut h = str_hash(__mem_load(g_ast_val + nd * 8))
        while i < g_chan_var_n {
            if __mem_load(g_chan_var + i * 16) == h { mut r = __mem_load(g_chan_var + i * 16 + 8) }
            mut i = i + 1
        }
    }
}

// The loop over the channel ch, with values of type el:
//   while 1 == 1 {
//       if __chan_take(ch) == 1 { let v: T = (the word +40 of the frame)  body }
//       else { if __chan_wait_recv(ch) != 1 { break } }
//   }
// A value that is there costs one call; the wait comes only when the
// channel is empty.
fn emit_for_chan(v: string, ch: i64, el: i64, body: i64) (r: i64)
{
    let p: i64 = 0
    let val: i64 = 0
    let take: i64 = 0
    let wait: i64 = 0
    mut p = emit_binop('+', emit_call("__coro_self", 0), emit_int(40))
    if el == TY_F64 || el == TY_F32 {
        // the bits of an f64
        mut val = emit_index(emit_node(ND_VIEW, 16 + TY_F64, p, emit_int(1), 0), emit_int(0))
    } else {
        mut val = emit_call("__mem_load", emit_stmtlist(p, 0))
        if el == TY_BOOL {
            mut val = emit_binop(OP_NE, val, emit_int(0))
        } else {
            mut val = emit_node(ND_HEAP_VALUE, el, val, 0, 0)
        }
    }
    mut val = emit_stmtlist(emit_let(v, el, val), body)
    mut wait = emit_binop(OP_NE, emit_call("__chan_wait_recv", emit_stmtlist(ch, 0)), emit_int(1))
    mut wait = emit_if(wait, emit_stmtlist(emit_break(), 0), 0)
    mut take = emit_binop(OP_EQ, emit_call("__chan_take", emit_stmtlist(ch, 0)), emit_int(1))
    mut take = emit_if(take, val, emit_stmtlist(wait, 0))
    mut r = emit_while(emit_binop(OP_EQ, emit_int(1), emit_int(1)), emit_stmtlist(take, 0))
}

fn parse_for() (r: i64)
{
    let var_name: string = 0
    let start: i64 = 0
    let end_val: i64 = 0
    let body: i64 = 0
    let saved_bool: i64 = 0
    let line: i64 = 0
    mut saved_bool = g_bool_var_count
    mut line = cur_line()
    mut r = advance()
    if cur_type() == TK_IDENT {
        mut var_name = cur_val()
        mut r = advance()
    } else {
        mut r = unexpected("expected the name of the loop variable, as in for i in 0..n")
        if cur_type() == TK_KW && is_kw(KW_IN) == 0 { mut r = advance() }
    }
    if is_kw(KW_IN) == 1 {
        mut r = advance()
    } else {
        mut r = unexpected("expected in after the loop variable, as in for i in 0..n")
    }
    mut start = parse_expr()
    if is_op(OP_DOT_DOT) == 1 {
        mut r = advance()
        if is_op('=') == 1 && __mem_load(g_tok_end + (g_tok_idx - 1) * 8) == __mem_load(g_tok_pos + g_tok_idx * 8) {
            // a..=b: up to b and with it
            mut r = advance()
            mut end_val = emit_binop('+', parse_expr(), emit_int(1))
        } else {
            mut end_val = parse_expr()
        }
    }
    let el: i64 = 0
    if end_val == 0 { mut el = chan_var_elem(start) }
    // The loop variable is an integer inside the body, whatever the name
    // meant outside.
    if var_name != 0 { mut r = bool_var_set(var_name, is_bool_type(el)) }
    mut body = parse_body()
    mut g_bool_var_count = saved_bool
    if el != 0 {
        if g_is_coro == 0 {
            mut r = error_at(line, "a for over a channel waits for its values, so it must stand in a coroutine (coro)", __mem_load(g_ast_val + start * 8))
        }
        if var_name == 0 { mut var_name = "_" }
        mut r = emit_for_chan(var_name, start, el, body)
    } else {
        mut r = emit_for(var_name, start, end_val, body)
    }
    // the line of the word for, for the messages about the loop
    __mem_store(g_ast_line + r * 8, line)
}

// A pattern of a match (the cases are nodes ND_CASE: val the name of
// the variant or the text of the pattern, a the name in parentheses or 0,
// b the body, c what is compared: 0 a variant, -1 nothing (_), else the
// node of a number or a string).
//   NAME  NAME(v)  NAME(_)     a variant of an enum
//   5  -5  'a'  true  "abc"    a number, a bool, a string
//   _                          everything
fn parse_pattern() (r: i64)
{
    let name: string = 0
    let bind: i64 = 0
    let what: i64 = 0
    let neg: i64 = 0
    let r2: i64 = 0
    mut name = tok_text()
    if cur_type() == TK_IDENT {
        mut name = cur_val()
        mut r2 = advance()
        if my_str_eq(name, "_") == 1 {
            mut what = 0 - 1
        } else if bool_literal(name) >= 0 {
            mut what = emit_name(name)
        } else if is_op('(') == 1 {
            mut r2 = advance()
            if cur_type() == TK_IDENT {
                mut bind = cur_val()
                if my_str_eq(bind, "_") == 1 { mut bind = 0 }
                mut r2 = advance()
            } else {
                mut r2 = unexpected("expected a name or _ for the value of the variant")
            }
            if is_op(',') == 1 {
                mut r2 = unexpected("a variant holds one value, so its pattern has one name")
                mut r2 = skip_list()
            }
            mut r2 = expect_op(')', "expected ) after the name in a pattern")
        }
    } else {
        if is_op('-') == 1 {
            mut neg = 1
            mut r2 = advance()
            mut name = str_join("-", tok_text())
        }
        if cur_type() == TK_INT {
            mut what = cur_val()
            if neg == 1 { mut what = 0 - what }
            mut what = emit_int(what)
            mut r2 = advance()
        } else if cur_type() == TK_STR && neg == 0 {
            mut what = emit_str(cur_val())
            mut r2 = advance()
        } else {
            mut r2 = unexpected("expected a pattern: a variant of an enum, a number, a string or _")
            mut what = 0 - 1
            if is_op(OP_FAT_ARROW) == 0 && is_op('}') == 0 && cur_type() != TK_EOF { mut r2 = advance() }
        }
    }
    mut r = emit_node(ND_CASE, name + 0, bind, 0, what)
}

// After an error in parentheses: on to their ).
fn skip_list() (r: i64)
{
    while is_op(',') == 1 {
        mut r = advance()
        mut r = skip_list_item()
    }
    mut r = 0
}

// The strings a and b as one new string.
fn str_join(a: string, b: string) (r: string)
{
    let n: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    while __byte_load(a, n) != 0 { mut n = n + 1 }
    while __byte_load(b, m) != 0 { mut m = m + 1 }
    mut r = malloc(n + m + 1)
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

// match E { PATTERN => BODY, ... }: the body is one statement or an
// expression, or a block.
fn parse_match() (r: i64)
{
    let scrutinee: i64 = 0
    let body: i64 = 0
    let first: i64 = 0
    let last: i64 = 0
    let c: i64 = 0
    let w: i64 = 0
    let line: i64 = 0
    let all: i64 = 0
    mut line = cur_line()
    mut r = advance()
    mut scrutinee = parse_expr()
    mut r = expect_op('{', "expected { after the value of match")
    while is_op('}') == 0 && cur_type() != TK_EOF {
        if all == 1 {
            mut r = error_at(cur_line(), "this arm never runs: the arm _ before it takes every value", 0)
            mut all = 2
        }
        mut c = parse_pattern()
        if __mem_load(g_ast_c + c * 8) == 0 - 1 && all == 0 { mut all = 1 }
        mut r = expect_op(OP_FAT_ARROW, "expected => after the pattern")
        if is_op('{') == 1 {
            mut body = parse_block()
        } else {
            mut body = parse_stmt()
        }
        __mem_store(g_ast_b + c * 8, body)
        mut w = emit_stmtlist(c, 0)
        if first == 0 {
            mut first = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        if is_op(',') == 1 {
            mut r = advance()
        } else if is_op('}') == 0 && __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
            mut r = unexpected("expected , or } after an arm of match")
        }
    }
    if is_op('}') == 1 {
        mut r = advance()
    } else {
        mut r = error_at(line, "this match has no } at its end", 0)
    }
    mut r = emit_match(scrutinee, first)
    __mem_store(g_ast_line + r * 8, line)
}

// An expression as a statement.  An = after it is the assignment of other
// languages: an error, and its value is read as well, so that the message
// comes once.
fn parse_expr_stmt() (r: i64)
{
    let r2: i64 = 0
    if const_starts() == 1 {
        // const in a function: the constant is declared all the same,
        // so that its name is known in what follows
        mut r2 = error_at(cur_line(), "a constant is declared at the top of a file, outside the functions", 0)
        mut r2 = advance()
        mut r2 = const_decl()
        mut r = emit_let("_", 0, emit_int(0))
    } else {
        mut r = parse_expr()
        if is_op('=') + is_assign_op() > 0 {
            if __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
                mut r2 = unexpected("an assignment begins with mut, as in mut x = 1, and a new variable with let; expected the end of the statement")
                mut r2 = advance()
                mut r2 = parse_expr()
            }
        }
    }
}

// One statement.  Its node keeps the place of its first token (a while,
// an if or a match ends lines later), where its code starts in the DFVM
// assembly (dfvm_line).
fn parse_stmt() (r: i64)
{
    let start: i64 = 0
    mut start = cur_line()
    mut r = parse_stmt_kind()
    if r > 0 && r < g_ast_cap { __mem_store(g_ast_start + r * 8, start) }
}

fn parse_stmt_kind() (r: i64)
{
    if is_kw(KW_LET) == 1 {
        mut r = parse_let()
    } else if is_kw(KW_MUT) == 1 {
        mut r = parse_let()
    } else if is_kw(KW_IF) == 1 {
        mut r = parse_if()
    } else if is_kw(KW_WHILE) == 1 {
        mut r = parse_while()
    } else if is_kw(KW_LOOP) == 1 {
        mut r = parse_loop()
    } else if is_kw(KW_FOR) == 1 {
        mut r = parse_for()
    } else if is_kw(KW_MATCH) == 1 {
        mut r = parse_match()
    } else if is_kw(KW_RETURN) == 1 {
        mut r = parse_return()
    } else if is_kw(KW_YIELD) == 1 {
        mut r = parse_yield()
    } else if is_kw(KW_BREAK) == 1 {
        mut r = advance()
        mut r = emit_break()
    } else if is_kw(KW_CONTINUE) == 1 {
        mut r = advance()
        mut r = emit_continue()
    } else if is_region_start() == 1 {
        mut r = parse_region()
    } else {
        mut r = parse_expr_stmt()
    }
}

// === Functions ===

// --- contracts --------------------------------------------------------------
//
// A contract says what holds at a place of the program.  Node ND_CONTRACT: val what
// it is, a its expression, b the next contract of the same function or
// loop:
//   1 requires E    between the results of a function and its {: E holds
//                   when the function starts
//   2 ensures E     there too: E holds when the function returns, by its
//                   end, a return or a ?; it may name the results, and
//                   old(X) is the value X had when the function started
//   3 invariant E   between the condition of a while and its {: E holds
//                   each time before the condition is computed
//   4 assert(E)     a statement: E holds there (the type pass makes it of
//                   the call of assert, when the program has no function
//                   of that name)
//   6               a the let of the hidden variable old.cN that keeps the
//                   X of an old(X) from the start of the function
//   8 decreases E   after the results of a function or the condition of
//                   a while: a whole number that is at least 0 and gets
//                   smaller at each call of the function from itself (the
//                   prover only), or at each turn of the while.  A while
//                   with one is the while behind three hidden lets
//                   (parse_while): dec.pN, the value at the turn before,
//                   dec.fN, 1 before the first turn, and dec.tN, the value
//                   of this turn, which the contracts 9 check
//   9               a check of a decreases of a while (c: its contract 8)
//   7 secret NAME   after the results of a function, with requires and
//                   ensures: the parameter NAME holds a secret, and the
//                   time of the program may not depend on it (=== Secrets
//                   and time ===); a is the name, one contract for each
//                   name of secret A, B
// The contracts of a function are in g_fn_contract, those of a while in
// its field c.  requires, ensures, invariant and old are names everywhere
// else.  The type pass checks that each E is a bool; the code checks them
// when the program runs unless --no-contract-check is given, and a failed
// one ends the program as a failed index does (bounds_fail, kind 5).

// 1 when the current token is a word that begins a contract here: requires
// or ensures (after the results of a function), invariant (after the
// condition of a while).
fn contract_word() (r: i64)
{
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "requires") == 1 { mut r = CONTRACT_REQUIRES }
        if my_str_eq(cur_val(), "ensures") == 1 { mut r = CONTRACT_ENSURES }
        if my_str_eq(cur_val(), "invariant") == 1 { mut r = CONTRACT_INVARIANT }
        if my_str_eq(cur_val(), "secret") == 1 { mut r = CONTRACT_SECRET }
        if my_str_eq(cur_val(), "decreases") == 1 { mut r = CONTRACT_DECREASES }
    }
}

fn emit_contract(what: i64, e: i64, next: i64, line: i64) (r: i64)
{
    mut r = emit_node(ND_CONTRACT, what, e, next, 0)
    __mem_store(g_ast_line + r * 8, line)
}

// The contracts in front of the { of a function (place 1: requires and
// ensures) or of a while (place 3: invariant), in their order; the old
// values of the ensures come first.  Returns the first, 0 for none.
fn parse_contracts(place: i64) (r: i64)
{
    let first: i64 = 0
    let last: i64 = 0
    let what: i64 = 0
    let line: i64 = 0
    let e: i64 = 0
    let c: i64 = 0
    let go: i64 = 0
    mut g_par_olds = 0
    mut go = 1
    while go == 1 {
        mut what = contract_word()
        mut go = 0
        if place == 1 && (what == CONTRACT_REQUIRES || what == CONTRACT_ENSURES || what == CONTRACT_SECRET || what == CONTRACT_DECREASES) { mut go = 1 }
        if place == 3 && (what == CONTRACT_INVARIANT || what == CONTRACT_DECREASES) { mut go = 1 }
        if go == 0 && what > 0 {
            if place == 1 {
                mut r = error_at(cur_line(), "invariant stands after the condition of a while, before its {", 0)
            } else {
                mut r = error_at(cur_line(), "requires, ensures and secret stand after the results of a function, before its {", 0)
            }
            mut r = advance()
        }
        if go == 1 && what == CONTRACT_SECRET {
            // secret A, B: the names of parameters
            mut line = cur_line()
            mut r = advance()
            mut g_ct_on = 1
            if cur_type() != TK_IDENT {
                mut r = unexpected("secret needs the name of a parameter")
            }
            mut go = 2
            while go == 2 {
                mut go = 1
                if cur_type() == TK_IDENT {
                    mut c = emit_contract(CONTRACT_SECRET, emit_ident(cur_val()), 0, line)
                    mut r = advance()
                    if first == 0 {
                        mut first = c
                    } else {
                        __mem_store(g_ast_b + last * 8, c)
                    }
                    mut last = c
                    if is_op(',') == 1 {
                        mut r = advance()
                        mut go = 2
                        if cur_type() != TK_IDENT { mut r = unexpected("expected the name of a parameter after the , of secret") }
                    }
                }
            }
        } else if go == 1 {
            mut line = cur_line()
            mut r = advance()
            if is_op('{') == 1 || cur_type() == TK_EOF {
                mut r = error_at(line, "a contract needs a bool after its word", 0)
                mut e = emit_int(1)
            } else {
                if what == CONTRACT_ENSURES { mut g_par_ens = 1 }
                mut e = parse_expr()
                mut g_par_ens = 0
            }
            mut c = emit_contract(what, e, 0, line)
            if first == 0 {
                mut first = c
            } else {
                __mem_store(g_ast_b + last * 8, c)
            }
            mut last = c
        }
    }
    // the old values, in front of the others
    if g_par_olds > 0 {
        mut c = g_par_olds
        while __mem_load(g_ast_b + c * 8) > 0 { mut c = __mem_load(g_ast_b + c * 8) }
        __mem_store(g_ast_b + c * 8, first)
        mut first = g_par_olds
        mut g_par_olds = 0
    }
    mut r = first
}

// old(X) in an ensures, after its (: the value X had when the function
// started.  A let of a hidden variable old.cN at the start keeps it (the
// contract 6), and the ensures reads that variable.
fn parse_old() (r: i64)
{
    let e: i64 = 0
    let name: string = 0
    let line: i64 = 0
    mut line = cur_line()
    mut g_par_ens = 0
    if is_op(')') == 1 {
        mut r = error_at(line, "old(X) needs the value X whose old value it is", 0)
        mut e = emit_int(0)
    } else {
        mut e = parse_expr()
    }
    mut g_par_ens = 1
    mut r = expect_op(')', "expected ) after the value of old(...)")
    mut g_old_n = g_old_n + 1
    mut name = str_join("old.c", int_text(g_old_n))
    mut g_par_olds = emit_contract(CONTRACT_OLD, emit_let(name, 0, e), g_par_olds, line)
    mut r = emit_ident(name)
}

// `kernel fn NAME ...`: a function whose code keeps its values in
// registers and may use vectors (see "Kernel functions").  kernel is no
// keyword: only the name kernel in front of fn makes one.  Returns 1 when
// it read one.
fn parse_kernel_fn() (r: i64)
{
    let nd: i64 = 0
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "kernel") == 1 {
            if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_KW {
                if __mem_load(g_tok_val + (g_tok_idx + 1) * 8) == KW_FN {
                    mut nd = advance()
                    mut nd = parse_fn()
                    if gn_of_fn(nd) >= 0 {
                        mut r = error_at(ast_line(nd), "a kernel fn has no type parameters", ast_field(nd, g_ast_val))
                    }
                    if nd > 0 {
                        if nd < g_ast_cap { __byte_store(g_kern_node, nd, 1) }
                    }
                    mut r = 1
                }
            }
        }
    }
}

// 1 when the syntax node nd of a function is a kernel fn.
fn is_kern_node(nd: i64) (r: i64)
{
    mut r = 0
    if nd > 0 {
        if nd < g_ast_cap { mut r = __byte_load(g_kern_node, nd) }
    }
}

// <T, U> after the name of a function, a struct or an enum: the names are
// types in this declaration (ty_named), and a function with them is
// generic (=== Generics ===).  While a copy is read, the names stand for
// the types of the copy, and are passed over here.
fn type_params() (r: i64)
{
    let i: i64 = 0
    mut g_tp_n = 0
    // a function of an impl<T> block has T before its own (=== Methods ===)
    if g_impl_on == 1 && g_gx_on == 0 { mut g_tp_n = im_type_params(g_impl_cur) }
    if is_op('<') == 1 && g_gx_on == 1 {
        mut r = gn_skip_params()
    } else if is_op('<') == 1 {
        mut r = advance()
        while is_op('>') == 0 && cur_type() == TK_IDENT {
            mut i = 0
            while i < g_tp_n {
                if __mem_load(g_tp + i * 8) == str_hash(cur_val()) {
                    mut r = error_at(cur_line(), "there is a type parameter of this name already (of the impl block or of this list)", cur_val())
                }
                mut i = i + 1
            }
            if g_tp_n < 64 {
                __mem_store(g_tp + g_tp_n * 8, str_hash(cur_val()))
                __mem_store(g_tp_cons + g_tp_n * 8, 0)
                mut g_tp_n = g_tp_n + 1
            }
            mut r = advance()
            // T: Numeric + Display
            if is_op(':') == 1 {
                mut r = advance()
                mut r = tp_constraint()
                while is_op('+') == 1 {
                    mut r = advance()
                    mut r = tp_constraint()
                }
            }
            if is_op(',') == 1 {
                mut r = advance()
            } else if is_op('>') == 0 { mut r = unexpected("expected , or > after the name of a type") }
        }
        mut r = expect_op('>', "expected the name of a type or >")
    }
    mut r = 0
}

// The name of a constraint after T: in <...>, for the last type parameter.
fn tp_constraint() (r: i64)
{
    let b: i64 = 0
    mut r = 0
    if cur_type() == TK_IDENT {
        mut b = gn_cons_bit(cur_val())
        if b == 0 {
            mut r = error_at(cur_line(), "a constraint is Numeric, Comparable, Hashable or Display", cur_val())
        }
        if g_tp_n > 0 && g_tp_n <= 64 {
            __mem_store(g_tp_cons + (g_tp_n - 1) * 8, __mem_load(g_tp_cons + (g_tp_n - 1) * 8) | b)
        }
        mut r = advance()
    } else {
        mut r = unexpected("expected the name of a constraint: Numeric, Comparable, Hashable or Display")
    }
    mut r = 0
}

// 1 when the statement s, or the block s, ends with a value on every way
// through it, 2 when no way gets to its end (return, break, continue),
// 0 otherwise.
fn gives_value(s: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    mut r = 0
    if s > 0 { mut k = __mem_load(g_ast_kind + s * 8) }
    if k == ND_LIST { mut r = gives_value(find_last_stmt(s)) }
    if is_value_kind(k) == 1 { mut r = 1 }
    if k == ND_RETURN || k == ND_BREAK || k == ND_CONTINUE { mut r = 2 }
    if k == ND_IF {
        mut a = gives_value(__mem_load(g_ast_b + s * 8))
        mut b = gives_value(__mem_load(g_ast_c + s * 8))
        mut r = a & b
        if a * b == 2 { mut r = 1 }
    }
    if k == ND_MATCH {
        mut r = 2
        mut c = __mem_load(g_ast_b + s * 8)
        while c > 0 {
            mut a = gives_value(__mem_load(g_ast_b + __mem_load(g_ast_a + c * 8) * 8))
            if a == 0 { mut r = 0 }
            if a == 1 && r == 2 { mut r = 1 }
            mut c = __mem_load(g_ast_b + c * 8)
        }
    }
}

// An if or a match at the end of a function that never assigns its result:
// its value is the result, as that of any other last expression
// (dfvm_func_body), so its branches set the result variable.
fn last_value(rets: i64, body: i64) (r: i64)
{
    let name: i64 = 0
    let last: i64 = 0
    let k: i64 = 0
    mut r = 0
    if rets > 0 && body > 0 {
        mut name = extract_name(rets)
        mut last = find_last_stmt(body)
        if last > 0 { mut k = __mem_load(g_ast_kind + last * 8) }
        if name > 0 && extract_next(rets) == 0 && (k == ND_IF || k == ND_MATCH) {
            if gives_value(last) == 1 && assigns_name(body, name) == 0 {
                mut r = value_to_place(last, 0, name, 0, emit_ident(name), 0)
            }
        }
    }
    mut r = 0
}

fn parse_fn() (r: i64)
{
    let name: string = 0
    let fnode: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let body: i64 = 0
    let was_coro: i64 = 0
    let where0: i64 = 0
    let tok0: i64 = 0
    let gen: i64 = 0
    let test: i64 = 0
    mut test = g_test_fn
    mut g_test_fn = 0
    mut tok0 = g_tok_idx
    mut where0 = where_now()
    mut was_coro = g_is_coro
    if is_kw(KW_CORO) == 1 {
        mut g_is_coro = 1
    } else {
        mut g_is_coro = 0
    }
    mut r = advance()
    if cur_type() == TK_IDENT {
        mut name = cur_val()
        if bool_literal(name) >= 0 {
            mut r = error_at(cur_line(), "a function needs a name that is not a word of the language (such as route or loop)", name)
        }
        mut r = advance()
    } else {
        // without a name the compiler would follow the address 0 later
        mut r = name_error("a function needs a name that is not a word of the language (such as route or loop)")
        mut name = "_"
    }
    mut g_bool_var_count = 0
    mut g_chan_var_n = 0
    mut r = type_params()
    if g_tp_n > 0 { mut gen = 1 }
    // a function of an impl block of T is T.f (=== Methods ===)
    if g_impl_on == 1 { mut name = str_join(str_join(__mem_load(g_im_h + g_impl_cur * 8), "."), name) }
    // a copy of a generic function has a name of its own, NAME<T>
    if g_gx_on == 1 { mut name = g_gx_name }
    mut params = parse_params()
    if is_op('(') == 1 {
        mut g_pp_rets = 1
        mut rets = parse_params()
        mut g_pp_rets = 0
        mut r = unnamed_result(rets, where0)
    }
    // test fn NAME: the function test.NAME, in the program with --test
    // only (=== Test functions ===)
    if test == 1 {
        if test_fn_keep(name, params, rets, where0) == 0 { mut gen = 2 } else { mut gen = 0 }
        mut name = str_join("test.", name)
    }
    let saved_rets: i64 = 0
    mut saved_rets = g_cur_rets
    mut g_cur_rets = rets
    if is_op(OP_ARROW) == 1 {
        // -> T is not syntax: the compiler took the function for one
        // without a result, and a call gave 0.
        mut r = error_at(cur_line(), "a result is declared as (T) or (NAME: T) after the parameters, not with ->", name)
        mut r = advance()
        if is_op('{') == 0 { mut r = parse_type_ext() }
    } else if cur_type() == TK_IDENT && contract_word() == 0 {
        // fn f() T { ... }: the same, without the arrow
        mut r = error_at(cur_line(), "a result is declared as (T) or (NAME: T) after the parameters", name)
        mut r = parse_type_ext()
    }
    let contracts: i64 = 0
    mut contracts = parse_contracts(1)
    mut r = dec_of(contracts)
    mut body = parse_block()
    mut r = last_value(rets, body)
    mut g_cur_rets = saved_rets
    mut fnode = emit_func(name, params, rets, body)
    mut r = im_note_fn(fnode)
    if fnode < g_ast_cap { __mem_store(g_fn_where + fnode * 8, where0) }
    if fnode < g_ast_cap { __mem_store(g_fn_contract + fnode * 8, contracts) }
    // a function of the prelude whose name the program has is left out
    if g_prelude_on >= 1 && g_gx_on == 0 {
        if prelude_has_fn(name) == 1 { mut gen = 2 }
    }
    if gen < 2 { mut g_func_list = emit_stmtlist(fnode, g_func_list) }
    if gen == 1 { mut r = gn_add(1, tok0, fnode, name) }
    mut g_is_coro = was_coro
    mut r = fnode
}

// === Constants and globals ===

// The initial value of a global is set before the program starts, so it
// must be a constant: a whole number, true or false, a global declared
// earlier (its initial value), - and !, and the two-operand operators.
// const_eval gives the value of such an expression.  It sets g_const_bad
// to 1 when the expression is anything else, to 2 when it divides by zero,
// and to 3 for a float other than 0 (the compiler does not work out the
// bits of a float; the program does, where the literal is used).
fn const_binop(op: i64, a: i64, b: i64) (r: i64)
{
    let v: i64 = 0
    let known: i64 = 0
    if op == '+' { mut v = a + b  mut known = 1 }
    if op == '-' { mut v = a - b  mut known = 1 }
    if op == '*' { mut v = a * b  mut known = 1 }
    if op == '/' {
        mut known = 1
        if b == 0 { mut g_const_bad = 2 } else {
            // Not with the processor: the smallest number / -1 traps.
            if b == 0 - 1 { mut v = 0 - a } else { mut v = a / b }
        }
    }
    if op == '%' {
        mut known = 1
        if b == 0 { mut g_const_bad = 2 } else {
            if b == 0 - 1 { mut v = 0 } else { mut v = a % b }
        }
    }
    if op == '&' { mut v = a & b  mut known = 1 }
    if op == '|' { mut v = a | b  mut known = 1 }
    if op == '^' { mut v = a ^ b  mut known = 1 }
    if op == OP_SHL { mut v = a << (b & 63)  mut known = 1 }
    if op == OP_SHR { mut v = a >> (b & 63)  mut known = 1 }
    if op == OP_EQ { mut known = 1  if a == b { mut v = 1 } }
    if op == OP_NE { mut known = 1  if a != b { mut v = 1 } }
    if op == '<' { mut known = 1  if a < b { mut v = 1 } }
    if op == '>' { mut known = 1  if a > b { mut v = 1 } }
    if op == OP_LE { mut known = 1  if a <= b { mut v = 1 } }
    if op == OP_GE { mut known = 1  if a >= b { mut v = 1 } }
    // as dfvm_short_circuit
    if op == OP_AND_AND { mut known = 1  if a != 0 { mut v = b } }
    if op == OP_OR_OR { mut known = 1  mut v = a  if a == 0 { mut v = b } }
    if known == 0 { mut g_const_bad = 1 }
    mut r = v
}

fn const_eval(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let g: i64 = 0
    let res: i64 = 0
    let known: i64 = 0
    mut k = __mem_load(g_ast_kind + nd * 8)
    mut v = __mem_load(g_ast_val + nd * 8)
    if nd <= 0 { mut k = 0 }
    if k == ND_INT { mut res = v  mut known = 1 }
    if k == ND_FLOAT {
        mut known = 1
        mut g_const_bad = 3
    }
    if k == ND_IDENT {
        mut g = glob_lookup(v)
        if g >= 0 {
            if g < g_const_limit {
                mut res = __mem_load(g_glob_val + g * 8)
                mut known = 1
            }
        }
    }
    if k == ND_UNOP {
        mut a = const_eval(__mem_load(g_ast_a + nd * 8))
        if v == '-' { mut res = 0 - a  mut known = 1 }
        if v == '~' { mut res = a ^ (0 - 1)  mut known = 1 }
        if v == '!' { mut known = 1  if a == 0 { mut res = 1 } }
    }
    if k == ND_BINOP {
        mut a = const_eval(__mem_load(g_ast_a + nd * 8))
        mut b = const_eval(__mem_load(g_ast_b + nd * 8))
        mut res = const_binop(v, a, b)
        mut known = 1
    }
    if k == ND_CONV {
        // a constant with a whole-number type (const_node): its value
        if ty_is_int(v) == 1 {
            mut res = const_eval(__mem_load(g_ast_a + nd * 8))
            mut known = 1
        }
    }
    if known == 0 {
        if g_const_bad == 0 { mut g_const_bad = 1 }
    }
    mut r = res
}

// --- const ---------------------------------------------------------------
//
// const NAME = VALUE, at the top of a file, gives a value a name.  The
// value is a whole number or a character, true or false, a float literal,
// a string literal, or an expression of whole numbers with the operators
// of const_eval, in which the constants declared above it may stand.
// const NAME: TYPE = VALUE gives it a type as well: a number type, bool or
// string.
//
// A constant is no variable: it takes no memory and cannot be changed.
// Where its name stands the program has the value itself, as if the
// literal were written there, and the literal as a value of TYPE for a
// constant with a number type (const_node).  A name that is known when
// the parser reads it becomes that node at once (emit_name), so a constant
// can stand wherever a literal can: in the initial value of a global and
// in the value of another constant.  One that is declared further down
// in the program is found when the names are checked (ck_expr_of), which
// is early enough for the body of a function.
//
// const is no word of the language, since programs may have the name: it
// begins a declaration only at the top of a file, before a name.
//
// The tables, one entry for each constant:
let g_cn_map: i64 = 0       // from the name (interned) to its number
let g_cn_name: i64 = 0      // the name
let g_cn_kind: i64 = 0      // the kind of the node of its literal: 1 a
                            //   whole number or a bool, 2 a string, 26 a
                            //   float
let g_cn_val: i64 = 0       // the fields val and a of that node
let g_cn_a: i64 = 0
let g_cn_neg: i64 = 0       // 1 for a whole number below 0 that the
                            //   program worked out: a use is -N
let g_cn_ty: i64 = 0        // the declared type, 0 without one
let g_cn_where: i64 = 0     // the place of the declaration
let g_cn_n: i64 = 0
let g_cn_cap: i64 = 0

// The number of the constant of this name, -1 when there is none.
fn const_find(name: string) (r: i64)
{
    mut r = 0 - 1
    if g_cn_n > 0 { mut r = eg_mget(g_cn_map, str_hash(name)) }
}

// A new constant.  Returns its number.
fn const_add(name: string, kind: i64, val: i64, a: i64, neg: i64, ty: i64, place: i64) (r: i64)
{
    let c: i64 = 0
    if g_cn_map == 0 {
        mut g_cn_map = eg_mnew()
        mut g_cn_cap = 512
        mut g_cn_name = malloc(g_cn_cap * 8)
        mut g_cn_kind = malloc(g_cn_cap * 8)
        mut g_cn_val = malloc(g_cn_cap * 8)
        mut g_cn_a = malloc(g_cn_cap * 8)
        mut g_cn_neg = malloc(g_cn_cap * 8)
        mut g_cn_ty = malloc(g_cn_cap * 8)
        mut g_cn_where = malloc(g_cn_cap * 8)
    }
    if g_cn_n >= g_cn_cap {
        mut g_cn_name = grow_table(g_cn_name, g_cn_cap * 8)
        mut g_cn_kind = grow_table(g_cn_kind, g_cn_cap * 8)
        mut g_cn_val = grow_table(g_cn_val, g_cn_cap * 8)
        mut g_cn_a = grow_table(g_cn_a, g_cn_cap * 8)
        mut g_cn_neg = grow_table(g_cn_neg, g_cn_cap * 8)
        mut g_cn_ty = grow_table(g_cn_ty, g_cn_cap * 8)
        mut g_cn_where = grow_table(g_cn_where, g_cn_cap * 8)
        mut g_cn_cap = g_cn_cap * 2
    }
    mut c = g_cn_n
    __mem_store(g_cn_name + c * 8, str_hash(name))
    __mem_store(g_cn_kind + c * 8, kind)
    __mem_store(g_cn_val + c * 8, val)
    __mem_store(g_cn_a + c * 8, a)
    __mem_store(g_cn_neg + c * 8, neg)
    __mem_store(g_cn_ty + c * 8, ty)
    __mem_store(g_cn_where + c * 8, place)
    mut r = eg_mput(g_cn_map, str_hash(name), c)
    mut g_cn_n = g_cn_n + 1
    mut r = c
}

// The literal of the constant c as a new node, with no type of its own.
fn const_literal(c: i64) (r: i64)
{
    if __mem_load(g_cn_neg + c * 8) == 1 {
        mut r = emit_int(0 - __mem_load(g_cn_val + c * 8))
        mut r = emit_unop('-', r)
    } else {
        mut r = emit_node(__mem_load(g_cn_kind + c * 8), __mem_load(g_cn_val + c * 8), __mem_load(g_cn_a + c * 8), 0, 0)
    }
}

// A new node for one use of the constant c: its literal, and for a
// constant with a number type the literal as a value of that type, the
// node ND_CONV that TYPE(literal) becomes when the types are checked.
fn const_node(c: i64) (r: i64)
{
    let t: i64 = 0
    mut t = __mem_load(g_cn_ty + c * 8)
    mut r = const_literal(c)
    if ty_is_int(t) + ty_is_float(t) > 0 { mut r = emit_node(ND_CONV, t, r, 0, 0) }
}

// The literal of the constant c as the pattern of a match at line: one
// node, as parse_pattern makes it for a number or a string.
fn const_pattern(c: i64, line: i64) (r: i64)
{
    mut r = emit_node(__mem_load(g_cn_kind + c * 8), __mem_load(g_cn_val + c * 8), __mem_load(g_cn_a + c * 8), 0, 0)
    __mem_store(g_ast_line + r * 8, line)
}

// The node nd of a name becomes a use of the constant c (const_node).
// The nodes under it are new and stand where the name stood.
fn const_into(nd: i64, c: i64) (r: i64)
{
    let n: i64 = 0
    let w: i64 = 0
    let line: i64 = 0
    mut line = __mem_load(g_ast_line + nd * 8)
    mut n = const_node(c)
    mut w = n
    while w > 0 {
        __mem_store(g_ast_line + w * 8, line)
        if __mem_load(g_ast_kind + w * 8) == ND_CONV || __mem_load(g_ast_kind + w * 8) == ND_UNOP {
            mut w = __mem_load(g_ast_a + w * 8)
        } else {
            mut w = 0
        }
    }
    __mem_store(g_ast_kind + nd * 8, __mem_load(g_ast_kind + n * 8))
    __mem_store(g_ast_val + nd * 8, __mem_load(g_ast_val + n * 8))
    __mem_store(g_ast_a + nd * 8, __mem_load(g_ast_a + n * 8))
    mut r = nd
}

// 1 when the declaration of a constant begins at the current token:
// const and then a name.
fn const_starts() (r: i64)
{
    let nxt: i64 = 0
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "const") == 1 {
            mut nxt = __mem_load(g_tok_type + (g_tok_idx + 1) * 8)
            if nxt == TK_IDENT || nxt == TK_KW { mut r = 1 }
        }
    }
}

// const NAME = VALUE or const NAME: TYPE = VALUE at the current token: 1
// when such a declaration stood there, and is read.
fn parse_const_decl() (r: i64)
{
    mut r = const_starts()
    if r == 1 {
        mut r = advance()
        mut r = const_decl()
        mut r = 1
    }
}

// The rest of the declaration of a constant, from its name on.
fn const_decl() (r: i64)
{
    let name: string = 0
    let line: i64 = 0
    let ty: i64 = 0
    let nd: i64 = 0
    let kind: i64 = 0
    let val: i64 = 0
    let a: i64 = 0
    let neg: i64 = 0
    let ok: i64 = 0
    mut line = cur_line()
    mut ok = 1
    mut name = "_"
    if cur_type() == TK_KW {
        mut r = name_error("a constant needs a name that is not a word of the language (such as in or loop)")
        mut ok = 0
    } else {
        mut name = cur_val()
        mut r = advance()
        if bool_literal(name) >= 0 {
            mut r = error_at(line, "a constant needs a name that is not a word of the language (such as in or loop)", name)
            mut ok = 0
        }
        if my_str_eq(name, "_") == 1 {
            mut r = error_at(line, "a constant needs a name: _ is the name of nothing", 0)
            mut ok = 0
        }
        if const_find(name) >= 0 {
            mut r = error_at(line, "there is a constant of this name already", name)
            mut ok = 0
        }
    }
    if is_op(':') == 1 {
        mut r = advance()
        mut ty = need_type()
        if ty_is_int(ty) + ty_is_float(ty) == 0 && ty != TY_BOOL && ty != TY_STR {
            mut r = error_at(line, "a constant is a number, a bool or a string, and this type is none of them", ty_name(ty))
            mut ty = 0
            mut ok = 0
        }
    }
    if is_op('=') == 1 {
        mut r = advance()
        mut nd = parse_expr()
        // a constant with a number type, alone: its literal and its type
        if __mem_load(g_ast_kind + nd * 8) == ND_CONV {
            if ty == 0 { mut ty = __mem_load(g_ast_val + nd * 8) }
            mut nd = __mem_load(g_ast_a + nd * 8)
        }
        mut kind = __mem_load(g_ast_kind + nd * 8)
        mut val = __mem_load(g_ast_val + nd * 8)
        mut a = __mem_load(g_ast_a + nd * 8)
        if kind == ND_STR { mut a = 0 }
        if kind != ND_FLOAT && kind != ND_STR && (kind != ND_INT || a != 1) {
            // not a float, a string or a bool: a whole number
            mut g_const_bad = 0
            mut g_const_limit = 0
            mut val = const_eval(nd)
            if kind != ND_INT && val < 0 { mut neg = 1 }
            mut kind = ND_INT
            mut a = 0
            if g_const_bad == 1 { mut r = error_at(line, "the value of a constant is a number, true or false, a string, or an expression of whole numbers and of constants declared above it", name) }
            if g_const_bad == 2 { mut r = error_at(line, "the value of a constant divides by zero", name) }
            if g_const_bad == 3 { mut r = error_at(line, "a constant that is a float is one float literal: the compiler does not compute with floats", name) }
            if g_const_bad != 0 { mut ok = 0 }
        }
        if ok == 1 && ty != 0 { mut ok = const_fits(kind, val, a, ty, line, name) }
    } else {
        mut r = unexpected("expected = VALUE after the name of a constant")
        mut ok = 0
    }
    if ok == 1 { mut r = const_add(name, kind, val, a, neg, ty, line) }
    mut r = 0
}

// 1 when the literal (kind, val, a) is a value of the type ty that the
// constant name declares; else an error at line, and 0.
fn const_fits(kind: i64, val: i64, a: i64, ty: i64, line: i64, name: string) (r: i64)
{
    let have: string = 0
    let r2: i64 = 0
    mut r = 0
    mut have = "a whole number"
    if kind == ND_FLOAT { mut have = "a float" }
    if kind == ND_STR { mut have = "string" }
    if kind == ND_INT && a == 1 { mut have = "bool" }
    if kind == ND_INT && a == 0 {
        if ty_is_float(ty) == 1 { mut r = 1 }
        if ty_is_int(ty) == 1 {
            if ck_in_range(val, ty) == 1 {
                mut r = 1
            } else {
                mut r2 = error_at(line, str_join("this number does not fit in the type ", ty_name(ty)), name)
                mut r = 2
            }
        }
    }
    if kind == ND_FLOAT && ty_is_float(ty) == 1 {
        mut r = 1
        if ty == TY_F32 && a == 0 - 1 {
            mut r2 = error_at(line, "the value is too large for an f32", name)
            mut r = 2
        }
    }
    if kind == ND_STR && ty == TY_STR { mut r = 1 }
    if kind == ND_INT && a == 1 && ty == TY_BOOL { mut r = 1 }
    if r == 0 {
        mut r2 = error_at(line, str_join(str_join(str_join("expected ", ty_name(ty)), ", and this is "), have), name)
    }
    if r == 2 { mut r = 0 }
}

// The initial value of the global gidx, named gname: the expression at the
// current token, which must be a constant (const_eval); anything else is
// an error.
fn glob_init_value(gidx: i64, gname: i64) (r: i64)
{
    let nd: i64 = 0
    let v: i64 = 0
    if cur_type() != TK_EOF {
        mut nd = parse_expr()
        if gname != 0 {
            mut g_const_bad = 0
            mut g_const_limit = gidx
            mut v = const_eval(nd)
            if g_const_bad == 0 { __mem_store(g_glob_val + gidx * 8, v) }
            if g_const_bad == 1 { mut r = compile_error("the initial value of a global must be a constant", gname) }
            if g_const_bad == 2 { mut r = compile_error("the initial value of a global divides by zero", gname) }
            if g_const_bad == 3 { mut r = compile_error("the initial value of a whole-number global cannot be a float", gname) }
        }
    }
    mut r = 0
}

// A global declared f64 or f32 is a float for the code that uses it (see
// dfvm_name_type); g_glob_float holds its type code (type_code).  Its
// initial value is a float literal or a constant whole number, whose
// float the compiler computes (fl_bits).
fn parse_glob_decl() (r: i64)
{
    let gidx: i64 = 0
    let gname: i64 = 0
    let ty: i64 = 0
    let code: i64 = 0
    mut r = advance()
    if is_kw(KW_MUT) == 1 { mut r = advance() }
    if cur_type() == TK_IDENT {
        mut gname = cur_val()
        if bool_literal(gname) >= 0 {
            mut r = error_at(cur_line(), "a global needs a name that is not a word of the language (such as in or loop)", gname)
        }
        if glob_lookup(gname) >= 0 {
            mut r = error_at(cur_line(), "there is a global of this name already", gname)
        }
        mut gidx = glob_add(gname)
        __mem_store(g_glob_where + gidx * 8, where_now())
        mut r = advance()
    } else if is_op('(') == 1 {
        mut r = error_at(cur_line(), "let (a, b) = CALL stands in a function; a global starts with a constant", 0)
    } else if cur_type() == TK_KW {
        mut r = name_error("a global needs a name that is not a word of the language (such as in or loop)")
    } else {
        mut r = unexpected("expected the name of a global")
    }
    if is_op(':') == 1 {
        mut r = advance()
        mut ty = need_type()
        if ty > 0 { mut code = type_code(ty) }
        __mem_store(g_glob_float + gidx * 8, code)
        __mem_store(g_glob_ty + gidx * 8, ty)
    }
    if is_op('=') == 1 {
        mut r = advance()
        if code_is_slice(code) == 1 {
            mut r = error_at(cur_line(), "a global slice starts empty (address 0, length 0); give it its value in a function", gname)
            mut r = parse_expr()
        } else if cur_type() == TK_STR && code == 0 {
            // a string literal: main sets it before anything else
            // (dfvm_main_args), since its address is known only then
            if ty == 0 { __mem_store(g_glob_ty + gidx * 8, TY_STR) }
            if g_glob_strs == 0 { mut g_glob_strs = malloc(65536) }
            if g_glob_nstr < 4096 {
                __mem_store(g_glob_strs + g_glob_nstr * 16, gidx)
                __mem_store(g_glob_strs + g_glob_nstr * 16 + 8, cur_val())
                mut g_glob_nstr = g_glob_nstr + 1
            }
            mut r = parse_primary()
            __mem_store(g_glob_init + gidx * 8, r)
        } else if cur_type() == TK_IDENT && tok_is_op(g_tok_idx + 1, '{') == 1 && code == 0 {
            // NAME { ... }: glob_words works its fields out
            if ty == 0 { __mem_store(g_glob_ty + gidx * 8, ty_named(cur_val(), cur_line())) }
            mut r = parse_primary()
            __mem_store(g_glob_init + gidx * 8, r)
        } else if code == 1 {
            mut r = glob_float_init(gidx, gname, 53)
        } else if code == 2 {
            mut r = glob_float_init(gidx, gname, 24)
        } else {
            mut r = glob_init_value(gidx, gname)
        }
    } else if gname != 0 && ty == 0 {
        mut r = unexpected("expected : TYPE or = VALUE after the name of a global")
    }
    mut r = 0
}

// The initial value of the float global gidx: a float literal, or a
// constant whole number, as the bits of a float of p bits (53: f64, 24:
// f32).
fn glob_float_init(gidx: i64, gname: i64, p: i64) (r: i64)
{
    let nd: i64 = 0
    let v: i64 = 0
    let bits: i64 = 0
    mut nd = parse_expr()
    // a constant with a float type: its literal
    if __mem_load(g_ast_kind + nd * 8) == ND_CONV {
        if ty_is_float(__mem_load(g_ast_val + nd * 8)) == 1 { mut nd = __mem_load(g_ast_a + nd * 8) }
    }
    if gname != 0 {
        if __mem_load(g_ast_kind + nd * 8) == ND_FLOAT {
            if p == 24 {
                mut bits = __mem_load(g_ast_a + nd * 8)
            } else {
                mut bits = __mem_load(g_ast_val + nd * 8)
            }
            if bits == 0 - 1 {
                mut r = compile_error("the initial value is too large for an f32", gname)
                mut bits = 0
            }
        } else {
            mut g_const_bad = 0
            mut g_const_limit = gidx
            mut v = const_eval(nd)
            if g_const_bad == 0 {
                mut bits = fl_int_bits(v, p)
            } else {
                mut r = compile_error("the initial value of a float global must be a number", gname)
            }
        }
        __mem_store(g_glob_val + gidx * 8, bits)
    }
    mut r = 0
}

// After the whole program is read: a global NAME of a slice or a struct
// type is a global for every word, NAME, NAME.8, ..., and a struct value
// NAME { ... } gives them their initial values.
fn glob_words() (r: i64)
{
    let n: i64 = 0
    let g: i64 = 0
    let t: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    let nd: i64 = 0
    mut n = g_glob_count
    while g < n {
        mut t = __mem_load(g_glob_ty + g * 8)
        mut nd = __mem_load(g_glob_init + g * 8)
        if code_is_wide(t) == 1 {
            __mem_store(g_glob_float + g * 8, type_code(t))
            mut w = type_words(t)
            mut i = 1
            while i < w {
                mut r = glob_add(dfvm_field_slot_name(__mem_load(g_glob_name + g * 8), i * 8))
                mut i = i + 1
            }
        }
        if nd > 0 {
            mut g_dfvm_stmt_line = ast_line(nd)
            mut g_const_limit = g
            mut nd = ck_to(nd, t, __mem_load(g_glob_name + g * 8))
            if code_is_struct(t) == 1 && ty_at(nd) == t { mut r = glob_struct_init(__mem_load(g_glob_name + g * 8), 0, nd) }
        }
        mut g = g + 1
    }
    mut r = 0
}

// The fields of the struct value nd as the initial values of the words of
// the global name from byte off on.
fn glob_struct_init(name: i64, off: i64, nd: i64) (r: i64)
{
    let w: i64 = 0
    let st: i64 = 0
    let f: i64 = 0
    let v: i64 = 0
    let t: i64 = 0
    let x: i64 = 0
    mut st = ty_of(ty_at(nd))
    mut f = st_size(st)
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut v = ast_field(ast_field(w, g_ast_a), g_ast_b)
        mut f = ck_sf(st, ast_field(ast_field(ast_field(w, g_ast_a), g_ast_a), g_ast_val))
        mut w = ast_field(w, g_ast_b)
        if f >= 0 {
            mut t = __mem_load(g_sf_ty + f * 8)
            mut x = __mem_load(g_sf_off + f * 8) + off
            if ast_field(v, g_ast_kind) == ND_STRUCT_LIT {
                mut r = glob_struct_init(name, x, v)
            } else {
                mut r = glob_lookup(dfvm_field_slot_name(name, x))
                if r >= 0 { __mem_store(g_glob_val + r * 8, glob_word(v, t, name)) }
            }
        }
    }
    mut r = 0
}

// The constant v as the word of a field of type t of the global name.
fn glob_word(v: i64, t: i64, name: i64) (r: i64)
{
    let r2: i64 = 0
    let p: i64 = 0
    if ast_field(v, g_ast_kind) == ND_CONV { mut v = ast_field(v, g_ast_a) }
    if ty_is_float(t) == 1 {
        mut p = 53
        if t == TY_F32 { mut p = 24 }
        if ast_field(v, g_ast_kind) == ND_FLOAT {
            mut r = ast_field(v, g_ast_val)
            if p == 24 { mut r = ast_field(v, g_ast_a) }
        } else {
            mut g_const_bad = 0
            mut r = fl_int_bits(const_eval(v), p)
            if g_const_bad > 0 { mut r2 = error_at(ast_line(v), "the initial value of a float field of a global must be a number", name) }
        }
    } else {
        mut g_const_bad = 0
        mut r = const_eval(v)
        if g_const_bad == 2 { mut r2 = error_at(ast_line(v), "the initial value of a global divides by zero", name) }
        if g_const_bad == 1 || g_const_bad == 3 { mut r2 = error_at(ast_line(v), "the initial value of a global must be a constant", name) }
        if g_const_bad == 0 && ck_in_range(r, t) == 0 { mut r2 = error_at(ast_line(v), str_join("this number does not fit in the type ", ty_name(t)), name) }
    }
}

// The bits of the float of p bits nearest to the whole number v.
fn fl_int_bits(v: i64, p: i64) (r: i64)
{
    let nd: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    let neg: i64 = 0
    if g_fl_digits == 0 {
        mut g_fl_digits = malloc(4096)
    }
    mut r = 0
    if v != 0 {
        mut m = v
        mut neg = 0
        if v < 0 { mut neg = 1 }
        // the digits from the lowest, made positive one by one (the
        // smallest i64 has no positive)
        mut nd = 0
        while m != 0 {
            mut t = m % 10
            if t < 0 { mut t = 0 - t }
            __byte_store(g_fl_digits, nd, t)
            mut nd = nd + 1
            mut m = m / 10
        }
        mut i = 0
        while i < nd / 2 {
            mut t = __byte_load(g_fl_digits, i)
            __byte_store(g_fl_digits, i, __byte_load(g_fl_digits, nd - 1 - i))
            __byte_store(g_fl_digits, nd - 1 - i, t)
            mut i = i + 1
        }
        mut r = fl_bits(nd, 0, p)
        if neg == 1 { mut r = r ^ (1 << 63) }
    }
}
