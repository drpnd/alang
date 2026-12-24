// alang self-hosting compiler (selfhost/parser.al): select.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Select ===
//
// select { v <- jobs => work(v), out <- x => sent(), after(100) => tick(),
// _ => idle() } waits until one of its arms can go and runs it: a receive
// (NAME <- CHANNEL, the value in the new variable NAME of the arm, or
// _ <- CHANNEL), a send (CHANNEL <- VALUE), after(MS) when no arm could go
// for MS milliseconds, and _ when none can go at once (SYNTAX.md,
// "select").  The arms are tried in their order.
//
// The parser makes a node ND_SELECT whose arms are nodes ND_CASE (val the
// kind SL_, a the name or the channel left of <-, c the channel, the value
// or the time, b the body).  The pass "Names and types" makes it the
// statements that do it (sl_lower), in an if true { ... } that takes its
// place, with the hidden variables sel.sN and sel.iN:
//
//   let sel.sN: i64 = __malloc(64 + k * 88)     // the record (dfvm_rt.al,
//   __mem_store(sel.sN, k)                      // "select"), k arms with a
//   __mem_store(sel.sN + 8, FLAGS)              // channel
//   __mem_store(sel.sN + 16, __clock_ns() + MS * 1000000)
//   __mem_store(sel.sN + 64 + 24 * i, i64(CHANNEL))
//   __mem_store(sel.sN + 72 + 24 * i, 1 or 2)
//   __mem_store(sel.sN + 80 + 24 * i, VALUE)    // a send
//   let sel.iN: i64 = __select(sel.sN)
//   if sel.iN == 0 { let v: T = (the word at sel.sN + 24); __release(...); BODY }
//   else if ...
//
// __select is a builtin: in a coroutine its machine code waits around
// __select_try, elsewhere the thread waits in it.  A struct or a slice
// goes through the channel as the address of a copy on the heap, as with
// chan_send and chan_recv; the copy of a send that did not go goes back.

const SL_RECV = 1           // NAME <- CHANNEL
const SL_SEND = 2           // CHANNEL <- VALUE
const SL_AFTER = 3          // after(MS)
const SL_ANY = 4            // _

let g_sel_n: i64 = 0         // the selects so far, for the names of their
                            //   hidden variables

// 1 at select {: a select (select is no word of the language: only in
// front of a { does it start one).
fn sl_starts() (r: i64)
{
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "select") == 1 && tok_is_op(g_tok_idx + 1, '{') == 1 { mut r = 1 }
    }
}

// select { ARM, ... }: the word select is next.
fn parse_select() (r: i64)
{
    let line: i64 = 0
    let first: i64 = 0
    let last: i64 = 0
    let a: i64 = 0
    let w: i64 = 0
    let e: i64 = 0
    mut line = cur_line()
    mut e = advance()
    mut e = expect_op('{', "expected { after select")
    while is_op('}') == 0 && cur_type() != TK_EOF {
        mut a = sl_arm()
        mut w = emit_stmtlist(a, 0)
        if first == 0 {
            mut first = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        if is_op(',') == 1 {
            mut e = advance()
        } else if is_op('}') == 0 && __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
            mut e = unexpected("expected , or } after an arm of select")
        }
    }
    if is_op('}') == 1 {
        mut e = advance()
    } else {
        mut e = error_at(line, "this select has no } at its end", 0)
    }
    mut r = emit_node(ND_SELECT, 0, first, 0, 0)
    __mem_store(g_ast_line + r * 8, line)
}

// One arm of a select: its node ND_CASE.
fn sl_arm() (r: i64)
{
    let line: i64 = 0
    let kind: i64 = 0
    let left: i64 = 0
    let right: i64 = 0
    let body: i64 = 0
    let e: i64 = 0
    mut line = cur_line()
    if cur_type() == TK_IDENT && my_str_eq(cur_val(), "_") == 1 && tok_is_op(g_tok_idx + 1, OP_FAT_ARROW) == 1 {
        mut e = advance()
        mut kind = SL_ANY
    } else if cur_type() == TK_IDENT && my_str_eq(cur_val(), "after") == 1 && tok_is_op(g_tok_idx + 1, '(') == 1 {
        mut e = advance()
        mut e = advance()
        mut right = parse_expr()
        mut e = expect_op(')', "expected ) after the milliseconds of after")
        mut kind = SL_AFTER
    } else {
        // the name or the channel left of <-: no operators of its own
        mut left = parse_postfix()
        if is_op(OP_LEFT_ARROW) == 1 {
            mut e = advance()
            mut right = parse_expr()
            mut kind = SL_RECV
        } else {
            mut e = unexpected("an arm of select is NAME <- CHANNEL, CHANNEL <- VALUE, after(MS) or _; expected <-")
            mut kind = SL_ANY
        }
    }
    mut e = expect_op(OP_FAT_ARROW, "expected => after the arm of select")
    if is_op('{') == 1 {
        mut body = parse_block()
    } else {
        mut body = parse_stmt()
    }
    mut r = emit_node(ND_CASE, kind, left, body, right)
    __mem_store(g_ast_line + r * 8, line)
}

// A node of the lowering of a select at the line line.
fn sl_at(nd: i64, line: i64) (r: i64)
{
    __mem_store(g_ast_line + nd * 8, line)
    mut r = nd
}

// The call name(a, b, c) at the line line (0 for no argument).
fn sl_call(name: string, a: i64, b: i64, c: i64, line: i64) (r: i64)
{
    mut r = fm_call_of(name, a, b, c, line)
}

// The address of the record plus off: NAME + off.
fn sl_addr(s: string, off: i64, line: i64) (r: i64)
{
    mut r = sl_at(emit_binop('+', sl_at(emit_ident(s), line), sl_at(emit_int(off), line)), line)
}

// The statement list l with the statement x at its end (l 0: a new list).
fn sl_add(l: i64, x: i64) (r: i64)
{
    let w: i64 = 0
    mut r = l
    if x > 0 {
        mut w = emit_stmtlist(x, 0)
        if l == 0 {
            mut r = w
        } else {
            mut r = l
            while ast_field(l, g_ast_b) > 0 {
                mut l = ast_field(l, g_ast_b)
            }
            __mem_store(g_ast_b + l * 8, w)
        }
    }
}

// The list l, then the body b of an arm (a list, or one statement).
fn sl_add_body(l: i64, b: i64) (r: i64)
{
    let w: i64 = 0
    mut r = l
    if b > 0 {
        if ast_field(b, g_ast_kind) == ND_LIST {
            if l == 0 {
                mut r = b
            } else {
                mut w = l
                while ast_field(w, g_ast_b) > 0 {
                    mut w = ast_field(w, g_ast_b)
                }
                __mem_store(g_ast_b + w * 8, b)
            }
        } else {
            mut r = sl_add(l, b)
        }
    }
}

// The type of the values of the channel of type t, 0 when t is no channel.
fn sl_elem(t: i64) (r: i64)
{
    mut r = 0
    if ty_kind(t) == TYK_CHAN || ty_kind(t) == TYK_STREAM { mut r = ty_of(t) }
}

// The statements that end the arm number i (-1 for after, _ and none):
// the copies of the sends that did not go back to the heap, and the
// record back.  info is the table of the arms: kind, element type, for
// each.
fn sl_end(l: i64, s: string, k: i64, info: i64, size: i64, i: i64, line: i64) (r: i64)
{
    let j: i64 = 0
    let t: i64 = 0
    mut r = l
    while j < k {
        mut t = __mem_load(info + j * 16 + 8)
        if j != i && __mem_load(info + j * 16) == SL_SEND && code_is_wide(t) == 1 {
            mut r = sl_add(r, sl_call("__heap_free", sl_call("__mem_load", sl_addr(s, 80 + 24 * j, line), 0, 0, line), sl_at(emit_int(type_words(t) * 8), line), 0, line))
        }
        mut j = j + 1
    }
    mut r = sl_add(r, sl_call("__release", sl_at(emit_ident(s), line), sl_at(emit_int(size), line), 0, line))
}

// The select nd: the statements that do it, in an if true { ... } that
// takes its place.  Returns nd.
fn sl_lower(nd: i64) (r: i64)
{
    let line: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let kind: i64 = 0
    let k: i64 = 0
    let any: i64 = 0
    let after: i64 = 0
    let e: i64 = 0
    let s: string = 0
    let ix: string = 0
    let size: i64 = 0
    let l: i64 = 0
    let i: i64 = 0
    let left: i64 = 0
    let ch: i64 = 0
    let t: i64 = 0
    let v: i64 = 0
    let info: i64 = 0
    let name: i64 = 0
    let chain: i64 = 0
    let arm: i64 = 0
    let val: i64 = 0
    let flags: i64 = 0
    let errs: i64 = 0
    let n: i64 = 0
    mut r = nd
    mut errs = g_compile_errors
    mut line = ast_line(nd)
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        mut kind = ast_field(c, g_ast_val)
        if kind == SL_ANY {
            if any > 0 { mut e = error_at(ast_line(c), "a select has one arm _", 0) }
            mut any = c
        } else if kind == SL_AFTER {
            if after > 0 { mut e = error_at(ast_line(c), "a select has one arm after", 0) }
            mut after = c
        } else {
            mut k = k + 1
        }
        mut w = ast_field(w, g_ast_b)
    }
    if any > 0 && after > 0 {
        mut e = error_at(ast_line(after), "after never runs in a select with the arm _, which runs when no other arm can go at once", 0)
    }
    if g_ck_kern == 1 { mut e = error_at(line, "a kernel fn calls no function", "select") }
    mut g_sel_n = g_sel_n + 1
    mut s = str_hash(str_join("sel.s", int_text(g_sel_n)))
    mut ix = str_hash(str_join("sel.i", int_text(g_sel_n)))
    mut size = 64 + k * 88
    mut info = malloc(k * 16 + 16)
    mut l = sl_add(0, sl_at(emit_let(s, TY_I64, sl_call("__malloc", sl_at(emit_int(size), line), 0, 0, line)), line))
    mut l = sl_add(l, sl_call("__mem_store", sl_at(emit_ident(s), line), sl_at(emit_int(k), line), 0, line))
    if any > 0 { mut flags = 1 }
    if after > 0 { mut flags = flags | 2 }
    mut l = sl_add(l, sl_call("__mem_store", sl_addr(s, 8, line), sl_at(emit_int(flags), line), 0, line))
    if after > 0 {
        mut v = ck_to(ast_field(after, g_ast_c), TY_I64, "after" + 0)
        mut v = sl_at(emit_binop('+', sl_call("__clock_ns", 0, 0, 0, line), sl_at(emit_binop('*', v, sl_at(emit_int(1000000), line)), line)), line)
        mut l = sl_add(l, sl_call("__mem_store", sl_addr(s, 16, line), v, 0, line))
    }
    // the arms with a channel: their channels and values, in their order
    mut w = ast_field(nd, g_ast_a)
    mut i = 0
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        if ast_field(c, g_ast_val) == SL_RECV {
            mut left = ast_field(c, g_ast_a)
            // NAME <- CHANNEL takes a value; CHANNEL <- VALUE sends one
            mut kind = SL_SEND
            if ast_field(left, g_ast_kind) == ND_IDENT {
                mut name = ast_field(left, g_ast_val)
                if my_str_eq(name, "_") == 1 || ck_find(name) < 0 && eg_mget(g_ck_globs, str_hash(name)) < 0 { mut kind = SL_RECV }
            }
            put_val(c, kind)
            if kind == SL_RECV {
                mut ch = ck_value(ast_field(c, g_ast_c))
            } else {
                mut ch = ck_value(left)
            }
            mut t = sl_elem(ty_at(ch))
            if t == 0 && ty_is_any(ty_at(ch)) == 0 {
                mut e = error_at(ast_line(c), str_join("select takes values from channels and sends them to channels, and this is ", ty_name(ty_at(ch))), 0)
            }
            if kind == SL_SEND && ty_kind(ty_at(ch)) == TYK_STREAM {
                mut e = error_at(ast_line(c), "a stream<T> parameter is an edge that the coroutine reads: it does not send to it", 0)
            }
            __mem_store(info + i * 16, kind)
            __mem_store(info + i * 16 + 8, t)
            mut l = sl_add(l, sl_call("__mem_store", sl_addr(s, 64 + 24 * i, line), sl_call("i64", ch, 0, 0, line), 0, line))
            mut l = sl_add(l, sl_call("__mem_store", sl_addr(s, 72 + 24 * i, line), sl_at(emit_int(kind), line), 0, line))
            if kind == SL_SEND {
                mut v = ck_item(ck_to(ast_field(c, g_ast_c), t, 0), t, 0)
                mut l = sl_add(l, sl_call("__mem_store", sl_addr(s, 80 + 24 * i, line), v, 0, line))
            }
            mut i = i + 1
        }
        mut w = ast_field(w, g_ast_b)
    }
    mut l = sl_add(l, sl_at(emit_let(ix, TY_I64, sl_call("__select", sl_at(emit_ident(s), line), 0, 0, line)), line))
    // what runs: no arm (-2), then _, after and the arms, the last first
    mut chain = sl_end(0, s, k, info, size, 0 - 1, line)
    if any > 0 {
        mut arm = sl_add_body(sl_end(0, s, k, info, size, 0 - 1, line), ast_field(any, g_ast_b))
        mut chain = sl_at(emit_if(sl_at(emit_binop(OP_EQ, sl_at(emit_ident(ix), line), sl_at(emit_int(k + 1), line)), line), arm, chain), line)
        mut chain = emit_stmtlist(chain, 0)
    }
    if after > 0 {
        mut arm = sl_add_body(sl_end(0, s, k, info, size, 0 - 1, line), ast_field(after, g_ast_b))
        mut chain = sl_at(emit_if(sl_at(emit_binop(OP_EQ, sl_at(emit_ident(ix), line), sl_at(emit_int(k), line)), line), arm, chain), line)
        mut chain = emit_stmtlist(chain, 0)
    }
    mut i = k - 1
    while i >= 0 {
        // the arm number i
        mut w = ast_field(nd, g_ast_a)
        mut n = 0 - 1
        while w > 0 && n < i {
            mut c = ast_field(w, g_ast_a)
            if ast_field(c, g_ast_val) == SL_RECV || ast_field(c, g_ast_val) == SL_SEND { mut n = n + 1 }
            mut w = ast_field(w, g_ast_b)
        }
        mut arm = 0
        mut t = __mem_load(info + i * 16 + 8)
        if ast_field(c, g_ast_val) == SL_RECV {
            mut name = ast_field(ast_field(c, g_ast_a), g_ast_val)
            if my_str_eq(name, "_") == 0 {
                mut val = sl_call("__mem_load", sl_addr(s, 24, line), 0, 0, line)
                if code_is_wide(t) == 1 {
                    mut val = sl_at(emit_node(ND_HEAP_VALUE, t, val, 0, 0), line)
                } else {
                    mut val = sl_at(emit_node(ND_AS, t, val, 0, 0), line)
                }
                mut arm = sl_add(0, sl_at(emit_let(name, t, val), line))
            } else if code_is_wide(t) == 1 {
                mut arm = sl_add(0, sl_call("__heap_free", sl_call("__mem_load", sl_addr(s, 24, line), 0, 0, line), sl_at(emit_int(type_words(t) * 8), line), 0, line))
            }
        }
        mut arm = sl_add_body(sl_end(arm, s, k, info, size, i, line), ast_field(c, g_ast_b))
        mut chain = sl_at(emit_if(sl_at(emit_binop(OP_EQ, sl_at(emit_ident(ix), line), sl_at(emit_int(i), line)), line), arm, chain), line)
        mut chain = emit_stmtlist(chain, 0)
        mut i = i - 1
    }
    mut l = sl_add_body(l, chain)
    // if true { ... } in place of the select
    __mem_store(g_ast_kind + nd * 8, ND_IF)
    put_val(nd, 0)
    put_a(nd, sl_at(emit_node(ND_INT, 1, 1, 0, 0), line))
    put_b(nd, l)
    put_c(nd, 0)
    if g_compile_errors > errs { put_b(nd, 0) }
}
