// alang self-hosting compiler (selfhost/parser.al): the DFVM output of statements, kernel functions and the program.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Statements in the output ===

// 1 when the value of a statement of kind k, as the last statement of a
// function, becomes the function's result.
fn dfvm_value_stmt(k: i64) (r: i64)
{
    mut r = 1
    if k == ND_LET_MULTI { mut r = 0 }
    if k == ND_RETURN { mut r = 0 }
    if k == ND_LET { mut r = 0 }
    if k == ND_ASSIGN { mut r = 0 }
    if k == ND_WHILE { mut r = 0 }
    if k == ND_IF { mut r = 0 }
    if k == ND_FOR { mut r = 0 }
    if k == ND_MATCH { mut r = 0 }
    if k == ND_BREAK { mut r = 0 }
    if k == ND_CONTINUE { mut r = 0 }
    if k == ND_REGION { mut r = 0 }
    if k == ND_CONTRACT { mut r = 0 }
}

// The last statement of a function with a result (see dfvm_func_body):
// its value is stored in the result.  A block, a yield and a nested
// function leave the value 0.
fn dfvm_last_stmt(nd: i64, k: i64) (r: i64)
{
    let off: i64 = 0
    let name: i64 = 0
    let plain: i64 = 0
    mut off = g_dfvm_last_off
    mut name = g_dfvm_last_name
    mut plain = 0
    if k == ND_LIST { mut plain = 1 }
    if k == ND_YIELD { mut plain = 1 }
    if k == ND_FUNC { mut plain = 1 }
    if k == ND_REGION { mut plain = 1 }
    if code_is_wide(var_type_lookup(name)) == 1 {
        if plain == 1 {
            mut r = dfvm_stmt_plain(nd, k)
        } else {
            mut r = dfvm_name_set(name, nd)
        }
    } else {
        if plain == 1 {
            mut r = dfvm_stmt_plain(nd, k)
            mut r = dfvm_ins_i64(0)
        } else {
            mut r = dfvm_expr_to(nd, var_type_lookup(name))
        }
        mut r = dfvm_ins_slot(INS_POP_LOCAL, off, name)
    }
    mut r = 0
}

// --- contracts (see "Contracts" in === Functions ===) -----------------------

// The contracts what of the list c: the checks of the requires (1),
// ensures (2) or invariants (3), or the lets of the old values (6).
fn dfvm_contracts(c: i64, what: i64) (r: i64)
{
    while c > 0 {
        if ast_field(c, g_ast_val) == what && vc_drop(c) == 0 {
            if what == CONTRACT_OLD {
                mut r = dfvm_stmt(ast_field(c, g_ast_a))
            } else {
                mut r = dfvm_contract_check(ast_field(c, g_ast_a), ast_line(c), what)
            }
        }
        mut c = ast_field(c, g_ast_b)
    }
    mut r = 0
}

// The check that the bool e holds.  When it does not, the program ends
// as a failed index does: bounds_fail(FILE, LINE + 5 * 2^32, what, 0)
// writes "FILE:LINE: requires does not hold" (what: 1 requires, 2 ensures,
// 3 invariant, 4 assert).  A kernel jumps to the call after its body.
fn dfvm_contract_check(e: i64, line: i64, what: i64) (r: i64)
{
    let br: i64 = 0
    mut r = dfvm_expr(e)
    if g_dfvm_kern == 1 {
        mut br = dfvm_br_fwd(INS_BR_IFZ)
        mut r = dfvm_kfail_add(br, line, what, 0, 0 - 1)
    } else {
        mut br = dfvm_br_fwd(INS_BR_IF)
        mut r = dfvm_contract_fail(line, what)
        mut r = dfvm_br_here(br)
    }
    mut r = 0
}

fn dfvm_contract_fail(line: i64, what: i64) (r: i64)
{
    let f: string = 0
    mut f = file_of(line)
    if f == 0 { mut f = "?" }
    mut r = dfvm_ins_str(f)
    mut r = dfvm_ins_i64(line_of(line) + (5 << 32))
    mut r = dfvm_ins_i64(what)
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins_builtin(BI_BOUNDS_FAIL, 4)
    mut r = dfvm_ins(INS_POP)
    mut r = 0
}

// The slot of the one result variable of the function being written, -1
// when it has none.
fn dfvm_res_slot() (r: i64)
{
    let name: i64 = 0
    mut r = 0 - 1
    if g_dfvm_rets > 0 { mut name = extract_name(g_dfvm_rets) }
    if name > 0 { mut r = var_lookup(name) }
}

// return e in a function with ensures: e goes into the result variable,
// which the ensures may read, and is given from there.
fn dfvm_ens_return(va: i64) (r: i64)
{
    if dfvm_res_slot() >= 0 {
        mut r = dfvm_name_set(extract_name(g_dfvm_rets), va)
        mut r = dfvm_contracts(g_dfvm_ens, CONTRACT_ENSURES)
        mut r = dfvm_retval(g_dfvm_rets, code_words(g_dfvm_ret_code))
    } else {
        mut r = dfvm_value(va, g_dfvm_ret_code)
        mut r = dfvm_contracts(g_dfvm_ens, CONTRACT_ENSURES)
    }
    mut r = 0
}

fn dfvm_stmt(nd: i64) (r: i64)
{
    let k: i64 = 0
    let is_last: i64 = 0
    mut k = __mem_load(g_ast_kind + nd * 8)
    // the line of the statement, for the messages about it and for the
    // place of its code
    if k != ND_LIST {
        mut g_dfvm_stmt_line = ast_line(nd)
        mut r = dfvm_line(ast_start(nd))
    }
    mut is_last = 0
    if g_dfvm_last > 0 {
        if nd == g_dfvm_last {
            mut is_last = 1
        }
    }
    if is_last == 1 {
        mut r = dfvm_last_stmt(nd, k)
    } else {
        mut r = dfvm_stmt_plain(nd, k)
    }
    mut r = 0
}

fn dfvm_stmt_plain(nd: i64, k: i64) (r: i64)
{
    let cur: i64 = 0
    let one: i64 = 0
    if k == ND_LIST {
        // The statements of a block, one after the other.  (Going down the
        // list by recursion overflowed the stack at about 1,900 statements.)
        mut cur = nd
        while cur > 0 {
            if __mem_load(g_ast_kind + cur * 8) == ND_LIST {
                mut one = __mem_load(g_ast_a + cur * 8)
                mut cur = __mem_load(g_ast_b + cur * 8)
            } else {
                mut one = cur
                mut cur = 0
            }
            if one > 0 {
                mut r = dfvm_stmt(one)
            }
        }
    } else if k == ND_LET {
        mut g_dfvm_stmt_line = ast_line(nd)
        if __mem_load(g_ast_c + nd * 8) == 1 {
            if var_lookup(__mem_load(g_ast_val + nd * 8)) < 0 && glob_lookup(__mem_load(g_ast_val + nd * 8)) < 0 {
                mut r = error_at(ast_line(nd), "mut changes a variable, and there is none of this name here (let makes a new one)", __mem_load(g_ast_val + nd * 8))
            }
        }
        mut r = dfvm_let_stmt(__mem_load(g_ast_val + nd * 8), __mem_load(g_ast_a + nd * 8), __mem_load(g_ast_b + nd * 8))
    } else if k == ND_ASSIGN {
        mut r = dfvm_set(__mem_load(g_ast_a + nd * 8), __mem_load(g_ast_b + nd * 8))
    } else if k == ND_CALL {
        // a call statement: the value of the call is dropped (a
        // store whose value nobody uses leaves none)
        mut g_dfvm_discard = 1
        mut r = dfvm_call(__mem_load(g_ast_val + nd * 8), __mem_load(g_ast_a + nd * 8))
        if g_dfvm_left == 1 { mut r = dfvm_drop(code_words(ty_at(nd))) }
    } else if k == ND_IF {
        let brp: i64 = 0
        let eb: i64 = 0
        let elb: i64 = 0
        let bendp: i64 = 0
        mut r = dfvm_expr(__mem_load(g_ast_a + nd * 8))
        mut brp = dfvm_br_fwd(INS_BR_IFZ)
        mut eb = __mem_load(g_ast_b + nd * 8)
        if eb > 0 { mut r = dfvm_stmt(eb) }
        mut elb = __mem_load(g_ast_c + nd * 8)
        if elb > 0 {
            mut bendp = dfvm_br_fwd(INS_BR)
            mut r = dfvm_br_here(brp)
            mut r = dfvm_stmt(elb)
            mut r = dfvm_br_here(bendp)
        } else {
            mut r = dfvm_br_here(brp)
        }
    } else if k == ND_REGION {
        mut r = dfvm_region(nd)
    } else if k == ND_CONTRACT {
        // assert(E), or a check of a decreases (its
        // contract in c), unless the prover proved it
        if __mem_load(g_ast_val + nd * 8) == CONTRACT_DEC_CHECK {
            if g_no_contracts == 0 && vc_drop(__mem_load(g_ast_c + nd * 8)) == 0 {
                mut r = dfvm_contract_check(__mem_load(g_ast_a + nd * 8), ast_line(nd), 5)
            }
        } else if g_no_contracts == 0 && vc_drop(nd) == 0 {
            mut r = dfvm_contract_check(__mem_load(g_ast_a + nd * 8), ast_line(nd), 4)
        }
    } else {
        mut r = dfvm_stmt_more(nd, k)
    }
    mut r = 0
}

// The second half of dfvm_stmt_plain: loops, return, yield, nested functions.
fn dfvm_stmt_more(nd: i64, k: i64) (r: i64)
{
    let va: i64 = 0
    if k == ND_LET_MULTI {
        mut g_dfvm_stmt_line = ast_line(nd)
        mut r = dfvm_multi_let(nd)
    } else if k == ND_WHILE {
        mut r = dfvm_while(nd)
    } else if k == ND_FOR {
        mut r = dfvm_for(nd)
    } else if k == ND_BREAK {
        mut r = dfvm_break()
    } else if k == ND_CONTINUE {
        mut r = dfvm_continue()
    } else if k == ND_RETURN {
        mut va = __mem_load(g_ast_a + nd * 8)
        if g_dfvm_multi > 0 {
            if va > 0 {
                mut r = error_at(ast_line(nd), "a function with several results returns them with return alone, after it has set them", 0)
            }
            mut r = dfvm_contracts(g_dfvm_ens, CONTRACT_ENSURES)
            mut r = dfvm_rgn_free(0)
            mut r = dfvm_multi_ret()
        } else {
            // return alone gives the result variable, as the end
            // of the function does (it gave 0)
            if va > 0 {
                if g_dfvm_ens > 0 {
                    mut r = dfvm_ens_return(va)
                } else {
                    mut r = dfvm_value(va, g_dfvm_ret_code)
                }
            } else {
                mut r = dfvm_contracts(g_dfvm_ens, CONTRACT_ENSURES)
                mut r = dfvm_retval(g_dfvm_rets, code_words(g_dfvm_ret_code))
            }
            mut r = dfvm_rgn_free(0)
            mut r = dfvm_ret(code_words(g_dfvm_ret_code))
        }
    } else if k == ND_YIELD && g_dfvm_ynode > 0 {
        mut r = dfvm_node_yield(0, __mem_load(g_ast_a + nd * 8), 0)
        mut r = dfvm_ins(INS_POP)
    } else if k == ND_YIELD {
        mut va = __mem_load(g_ast_a + nd * 8)
        if va > 0 { mut r = dfvm_expr(va) } else { mut r = dfvm_ins(INS_PUSH_NULL) }
        mut r = dfvm_ins(INS_YIELD)
    } else if k == ND_FUNC {
        mut r = dfvm_func_body(nd)
    } else if k == ND_MATCH {
        mut r = dfvm_match(nd)
    } else {
        // any other expression, such as
        // a && f(): its value is dropped
        if k == ND_HEAP_VALUE {
            // __chan_recv(c) of a struct
            mut r = dfvm_expr(ast_field(nd, g_ast_a))
            mut r = dfvm_box_free(code_words(ty_at(nd)))
        } else if k == ND_TRY {
            // e? whose value is dropped
            mut r = dfvm_try(nd)
        } else {
            mut r = dfvm_expr(nd)
            mut r = dfvm_ins(INS_POP)
        }
    }
    mut r = 0
}

// --- the yields of a node -------------------------------------------------
//
// A coroutine whose results are the edges it writes in a graph
// (gp_yield_mark) sends what it yields to those edges when it runs as a
// node, as a coroutine of channels sends, without a resume for each
// value.  The closure of the node (gp_yield_closure) gives it a record
// of lib/graph.al, GraphYield, at +64 of its frame:
//   +0  how many edges it writes
//   +8  the port of its last yield: a plain yield goes there
//   +16 how many of them are read
//   +24 in form 2 the channel it reads, else 0
//   +32 what a value of that edge is: 0 a word, -1 a message, else the
//       bytes of a struct or a slice on the heap
//   +40 the node
//   +48 for each edge it writes 24 bytes: its channel, what its values
//       are (as +32), 1 when nobody reads it
// Outside of a graph +64 is the port of the last __yield_to, a small
// number, and a yield yields.  So yield v is:
//   if record < 4096: yield v (or __yield_to)
//   else: chan_send_b(channel of the port, v); when nobody reads it,
//     graph_yunsent drops v, and the coroutine ends when nobody reads any
//     of its edges; in form 2 it then takes the next value that it
//     replaces (graph_ydrop drops it), and ends when there is none.

let g_dfvm_ynode: i64 = 0   // in such a coroutine 1, 2 when it may yield
                            //   once for each value of an edge (form 2)
let g_dfvm_yports: i64 = 0  // how many results it has

// The record at +64 of the frame of the coroutine that runs.
fn dfvm_ny_record() (r: i64)
{
    mut r = dfvm_ins_builtin(BI_CORO_SELF, 0)
    mut r = dfvm_ins_i64(64)
    mut r = dfvm_ins(INS_I64_ADD)
    mut r = dfvm_ins_mem(0, 0)
}

// The word +off of the record in the slot ys.
fn dfvm_ny_word(ys: i64, off: i64) (r: i64)
{
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, ys, "__ny_r")
    mut r = dfvm_ins_i64(off)
    mut r = dfvm_ins(INS_I64_ADD)
    mut r = dfvm_ins_mem(0, 0)
}

// Form 2: take the next value of the edge that the record in the slot ys
// names, waiting for it; at the end of that edge the coroutine ends.
fn dfvm_ny_take(ys: i64) (r: i64)
{
    let top: i64 = 0
    let got: i64 = 0
    mut top = dfvm_loop_head()
    mut r = dfvm_ny_word(ys, 24)
    mut r = dfvm_ins_builtin(BI_CHAN_TAKE, 1)
    mut r = dfvm_ins_i64(1)
    mut r = dfvm_ins(INS_I64_EQ)
    mut got = dfvm_br_fwd(INS_BR_IF)
    mut r = dfvm_ny_word(ys, 24)
    mut r = dfvm_ins_builtin(BI_CHAN_WAIT_RECV, 1)
    mut r = dfvm_ins_i64(1)
    mut r = dfvm_ins(INS_I64_EQ)
    mut r = dfvm_br_back(INS_BR_IF, top)
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins(INS_CORO_RET)
    mut r = dfvm_br_here(got)
    // the value is at +40 of the frame
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, ys, "__ny_r")
    mut r = dfvm_ins_builtin(BI_CORO_SELF, 0)
    mut r = dfvm_ins_i64(40)
    mut r = dfvm_ins(INS_I64_ADD)
    mut r = dfvm_ins_mem(0, 0)
    mut r = dfvm_ins_call(dfvm_fn_lookup(g_dfvm, "graph_ydrop"), 2)
    mut r = dfvm_ins(INS_POP)
}

// At the start of a coroutine that may yield in form 2: as a node of
// that form it waits for the first value before it runs.
fn dfvm_node_pace() (r: i64)
{
    let ys: i64 = 0
    let skip: i64 = 0
    let skip2: i64 = 0
    mut ys = dfvm_temp("__ny_r")
    mut r = dfvm_ny_record()
    mut r = dfvm_ins_slot(INS_POP_LOCAL, ys, "__ny_r")
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, ys, "__ny_r")
    mut r = dfvm_ins_i64(4096)
    mut r = dfvm_ins(INS_I64_LT_U)
    mut skip = dfvm_br_fwd(INS_BR_IF)
    mut r = dfvm_ny_word(ys, 24)
    mut skip2 = dfvm_br_fwd(INS_BR_IFZ)
    mut r = dfvm_ny_take(ys)
    mut r = dfvm_br_here(skip)
    mut r = dfvm_br_here(skip2)
}

// A yield in a coroutine that may run as a node: the value val to the
// port port.  to 0: a plain yield v, to the last port; to 1: __yield_to
// (yield PORT <- v), whose value is v.  Leaves one value on the stack.
fn dfvm_node_yield(port: i64, val: i64, to: i64) (r: i64)
{
    let ys: i64 = 0
    let yv: i64 = 0
    let yj: i64 = 0
    let yp: i64 = 0
    let plain: i64 = 0
    let sent: i64 = 0
    let done: i64 = 0
    let paced: i64 = 0
    let fixed: i64 = 0 - 1
    mut ys = dfvm_temp("__ny_r")
    mut yv = dfvm_temp("__ny_v")
    mut yj = dfvm_temp("__ny_j")
    mut yp = dfvm_temp("__ny_p")
    if to == 1 {
        if ast_field(port, g_ast_kind) == ND_INT {
            mut fixed = ast_field(port, g_ast_val)
        } else {
            mut r = dfvm_expr(port)
            mut r = dfvm_ins_slot(INS_POP_LOCAL, yp, "__ny_p")
        }
    } else if g_dfvm_yports <= 1 {
        mut fixed = 0
    }
    if val > 0 { mut r = dfvm_expr(val) } else { mut r = dfvm_ins_i64(0) }
    mut r = dfvm_ins_slot(INS_POP_LOCAL, yv, "__ny_v")
    mut r = dfvm_ny_record()
    mut r = dfvm_ins_slot(INS_POP_LOCAL, ys, "__ny_r")
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, ys, "__ny_r")
    mut r = dfvm_ins_i64(4096)
    mut r = dfvm_ins(INS_I64_LT_U)
    mut plain = dfvm_br_fwd(INS_BR_IF)
    // the port: its number into __ny_j, and the last port
    if fixed >= 0 {
        mut r = dfvm_ins_i64(fixed)
    } else if to == 1 {
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, ys, "__ny_r")
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, yp, "__ny_p")
        mut r = dfvm_ins_call(dfvm_fn_lookup(g_dfvm, "graph_yto"), 2)
    } else {
        mut r = dfvm_ny_word(ys, 8)
    }
    mut r = dfvm_ins_slot(INS_POP_LOCAL, yj, "__ny_j")
    if fixed >= 0 && g_dfvm_yports > 1 {
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, ys, "__ny_r")
        mut r = dfvm_ins_i64(8)
        mut r = dfvm_ins(INS_I64_ADD)
        mut r = dfvm_ins_i64(fixed)
        mut r = dfvm_ins_mem(1, 0)
    }
    // chan_send_b(the channel of the port, v)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, ys, "__ny_r")
    mut r = dfvm_ins_i64(48)
    mut r = dfvm_ins(INS_I64_ADD)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, yj, "__ny_j")
    mut r = dfvm_ins_i64(24)
    mut r = dfvm_ins(INS_I64_MUL)
    mut r = dfvm_ins(INS_I64_ADD)
    mut r = dfvm_ins_mem(0, 0)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, yv, "__ny_v")
    mut r = dfvm_ins_builtin(BI_CHAN_SEND_B, 2)
    mut r = dfvm_ins_i64(1)
    mut r = dfvm_ins(INS_I64_EQ)
    mut sent = dfvm_br_fwd(INS_BR_IF)
    // nobody reads the edge: v is dropped, and when nobody reads any edge
    // of the node, it ends
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, ys, "__ny_r")
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, yj, "__ny_j")
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, yv, "__ny_v")
    mut r = dfvm_ins_call(dfvm_fn_lookup(g_dfvm, "graph_yunsent"), 3)
    mut paced = dfvm_br_fwd(INS_BR_IF)
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins(INS_CORO_RET)
    mut r = dfvm_br_here(sent)
    mut r = dfvm_br_here(paced)
    if g_dfvm_ynode > 1 {
        mut r = dfvm_ny_word(ys, 24)
        mut paced = dfvm_br_fwd(INS_BR_IFZ)
        mut r = dfvm_ny_take(ys)
        mut r = dfvm_br_here(paced)
    }
    mut done = dfvm_br_fwd(INS_BR)
    // outside of a graph
    mut r = dfvm_br_here(plain)
    if to == 1 {
        if fixed >= 0 {
            mut r = dfvm_ins_i64(fixed)
        } else {
            mut r = dfvm_ins_slot(INS_PUSH_LOCAL, yp, "__ny_p")
        }
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, yv, "__ny_v")
        mut r = dfvm_ins_builtin(BI_YIELD_TO, 2)
        mut r = dfvm_ins(INS_POP)
    } else {
        mut r = dfvm_ins_slot(INS_PUSH_LOCAL, yv, "__ny_v")
        mut r = dfvm_ins(INS_YIELD)
    }
    mut r = dfvm_br_here(done)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, yv, "__ny_v")
}

// --- several results ------------------------------------------------------
//
// fn div_mod(a: i64, b: i64) (q: i64, rem: i64) gives two results, and
// let (q, rem) = div_mod(7, 2) takes them (mut (q, rem) = ... assigns
// variables that exist; _ drops a result).  The function pushes the words
// of its result variables in order (a slice is two: its address and its
// length) and returns them with ret2 when they are two words, with
// retn N for 3 to 8 words.  The caller takes the first word as the value
// of the call and the others with push_ret2 or push_retn K right after
// it.  A call that wants one value of such a function is an error (it
// gave the first result alone, without a message).

// (g_dfvm_multi and g_dfvm_multi_call are declared with g_dfvm_ret_code.)

// The number of results in the list rets.
fn dfvm_res_count(rets: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0
    mut p = rets
    while p > 0 {
        mut r = r + 1
        mut p = extract_next(p)
    }
}

// The number of words the results in the list rets take.
fn dfvm_res_words(rets: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0
    mut p = rets
    while p > 0 {
        mut r = r + type_words(extract_type(p))
        mut p = extract_next(p)
    }
}

// The end of a function with several results, and its return: every word
// of the result variables, then ret2 or retn.
fn dfvm_multi_ret() (r: i64)
{
    let p: i64 = 0
    let w: i64 = 0
    let rn: i64 = 0
    mut p = g_dfvm_multi
    while p > 0 {
        mut rn = extract_name(p)
        mut r = dfvm_words_push(rn, 0, type_words(extract_type(p)))
        mut w = w + type_words(extract_type(p))
        mut p = extract_next(p)
    }
    mut r = dfvm_ret(w)
}

// The callee of a call that wants one value: an error when it gives
// several results.
fn dfvm_multi_value_check(name: i64) (r: i64)
{
    let nd: i64 = 0
    let n: i64 = 0
    mut r = 0
    if var_lookup(name) < 0 {
        mut nd = dfvm_fn_node(name)
        if nd > 0 {
            if ast_field(nd, g_ast_kind) == ND_FUNC {
                mut n = dfvm_res_count(ast_field(nd, g_ast_b))
                if n > 1 {
                    mut r = error_at(g_dfvm_stmt_line, "the function gives several results, not one value: take them with let (a, b) = f(...)", name)
                }
            }
        }
    }
}

// let (a, b) = f(...) or mut (a, b) = f(...) (node ND_LET_MULTI).
fn dfvm_multi_let(nd: i64) (r: i64)
{
    let is_decl: i64 = 0
    let names: i64 = 0
    let init: i64 = 0
    let line: i64 = 0
    let fname: i64 = 0
    let fnd: i64 = 0
    let ok: i64 = 0
    let rets: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let w: i64 = 0
    let i: i64 = 0
    let p: i64 = 0
    let q: i64 = 0
    let nm: i64 = 0
    let c: i64 = 0
    let vc: i64 = 0
    let nms: i64 = 0
    let rs: i64 = 0
    mut is_decl = ast_field(nd, g_ast_val)
    mut names = ast_field(nd, g_ast_a)
    mut init = ast_field(nd, g_ast_b)
    mut line = ast_line(nd)
    mut ok = 1
    if init > 0 {
        if ast_field(init, g_ast_kind) == ND_CALL {
            mut fname = ast_field(init, g_ast_val)
            if var_lookup(fname) < 0 {
                mut fnd = dfvm_fn_node(fname)
            }
        }
    }
    if fnd == 0 {
        mut ok = 0
        mut r = error_at(line, "let (a, b) = CALL takes the results of a call of a function of the program by its name", 0)
    } else if ast_field(fnd, g_ast_kind) != ND_FUNC || ast_field(fnd, g_ast_c) == 0 {
        mut ok = 0
        mut r = error_at(line, "let (a, b) = CALL takes the results of a function of the program (not of a coroutine or an extern fn)", fname)
    }
    if g_dfvm_kern == 1 {
        mut ok = 0
        mut r = error_at(line, "a kernel fn calls no function", fname)
    }
    mut p = names
    while p > 0 {
        mut n = n + 1
        mut p = ast_field(p, g_ast_b)
    }
    if ok == 1 {
        mut rets = ast_field(fnd, g_ast_b)
        mut k = dfvm_res_count(rets)
        if k != n {
            mut ok = 0
            if k < 2 {
                mut r = error_at(line, "the function gives one result: write let NAME = ...", fname)
            } else {
                mut r = error_at(line, "the number of names is not the number of results of the function", fname)
            }
        }
    }
    // the names and the results, by place
    mut nms = malloc(n * 8 + 8)
    mut rs = malloc(n * 8 + 8)
    mut p = names
    mut q = rets
    mut i = 0
    while p > 0 {
        __mem_store(nms + i * 8, ast_field(ast_field(p, g_ast_a), g_ast_val))
        __mem_store(rs + i * 8, q)
        if q > 0 { mut q = extract_next(q) }
        mut i = i + 1
        mut p = ast_field(p, g_ast_b)
    }
    // declare the new names: the type of each is that of its result
    mut i = 0
    while i < n {
        mut nm = __mem_load(nms + i * 8)
        if is_decl == 1 && my_str_eq(nm, "_") == 0 {
            if ok == 1 {
                mut r = dfvm_let_stmt(nm, extract_type(__mem_load(rs + i * 8)), 0)
            } else {
                mut r = dfvm_let_stmt(nm, 0, 0)
            }
        }
        mut i = i + 1
    }
    if ok == 1 {
        mut g_dfvm_discard = 0
        mut g_dfvm_multi_call = 1
        mut r = dfvm_call(fname, ast_field(init, g_ast_a))
        mut r = dfvm_results(dfvm_res_words(rets))
        // the words from the last one: the last name first
        mut i = n - 1
        while i >= 0 {
            mut nm = __mem_load(nms + i * 8)
            mut c = type_code(extract_type(__mem_load(rs + i * 8)))
            if my_str_eq(nm, "_") == 1 {
                mut w = code_words(c)
                while w > 0 {
                    mut r = dfvm_ins(INS_POP)
                    mut w = w - 1
                }
            } else {
                mut vc = dfvm_name_type(nm)
                if code_is_wide(c) == 1 {
                    if vc != c {
                        if code_is_slice(c) == 1 {
                            mut r = error_at(line, "the result is a slice of another type", nm)
                        } else {
                            mut r = error_at(line, "the result has another type than the variable", nm)
                        }
                        mut w = code_words(c)
                        while w > 0 {
                            mut r = dfvm_ins(INS_POP)
                            mut w = w - 1
                        }
                    } else {
                        mut r = dfvm_words_pop(nm, 0, code_words(c))
                    }
                } else if code_is_wide(vc) == 1 {
                    mut r = error_at(line, "the result is one word and the variable is not", nm)
                    mut r = dfvm_ins(INS_POP)
                } else {
                    mut r = dfvm_conv_code(vc, c)
                    mut r = dfvm_assign(nm)
                }
            }
            mut i = i - 1
        }
    }
    mut r = 0
}

// let v: ty = b (b 0: no value), and mut v = b (ty 0).
fn dfvm_let_stmt(v: i64, ty: i64, b: i64) (r: i64)
{
    let c: i64 = 0
    let new: i64 = 0
    let fret: i64 = 0
    if var_lookup(v) < 0 && glob_lookup(v) < 0 {
        // A local has the type it is declared with (type_code).  One
        // without a type has the type of its first value; a float literal
        // alone is an f64.
        if ty > 0 {
            mut c = type_code(ty)
        } else {
            mut c = dfvm_type(b)
            if c == 3 { mut c = 1 }
        }
        if code_is_vec(c) == 1 && g_dfvm_kern == 0 {
            mut r = error_at(g_dfvm_stmt_line, "a vector is a local of a kernel fn only", v)
            mut c = 0
        }
        mut r = g_var_count
        mut new = dfvm_var_add(v, r)
        mut r = dfvm_slot_decl_t("local", v, c)
        mut r = var_type_add(v, c)
        mut r = dfvm_words_decl(v, code_words(c))
        // Until its first value is stored, the new name is not a function
        // value to call and not for a closure to take over.
        mut g_dfvm_let_new = v
        mut new = 1
    } else {
        // The name is declared again in the same function: the slots are
        // the same ones, and a type given here is the type from here on.
        // A vector slot stays one, and so does a slot of 64 bits.
        if ty > 0 && var_lookup(v) >= 0 {
            if code_is_vec(type_code(ty)) != code_is_vec(var_type_lookup(v)) {
                mut r = error_at(g_dfvm_stmt_line, "a vector and a variable of 64 bits cannot share a name in a function", v)
            }
            mut r = var_type_add(v, type_code(ty))
            mut r = dfvm_words_decl(v, code_words(type_code(ty)))
        }
        mut c = dfvm_name_type(v)
    }
    if b == 0 {
        if code_is_vec(c) == 1 {
            mut r = dfvm_vsplat_zero(c)
            mut r = dfvm_assign(v)
        } else {
            mut r = dfvm_words_zero(v, 0, code_words(c))
        }
    } else {
        if new == 1 && ast_field(b, g_ast_kind) == ND_STRUCT_LIT && ty_at(b) == c {
            // a struct value goes straight into its slots
            mut r = dfvm_lit_fill(b, c, v, 0)
        } else {
            mut r = dfvm_name_set(v, b)
        }
        // A closure as the value: a call of the variable gives what the
        // closure gives, a float or not.
        if ast_field(b, g_ast_kind) == ND_CLOSURE { mut fret = g_dfvm_clo_fret }
    }
    if var_lookup(v) >= 0 { mut r = var_fret_add(v, fret) }
    mut g_dfvm_let_new = 0
    mut r = 0
}

// === Kernel functions ===
//
// `kernel fn` declares a kernel function: a leaf that calls no function
// (only the float arithmetic and the operations below), does not allocate,
// print or yield, and may have vectors as locals.  It is written as
// ".kernel @NAME" for the DFVM assembler, which keeps its values in
// registers (dfvm/ASSEMBLY.md, "Kernel functions").  It is called like any
// function.
//
// A vector is 256 bits: f32x8 is 8 floats of 4 bytes, i32x8 8 whole
// numbers of 4 bytes and i8x32 32 of one byte (vec_code).  Its
// expressions go to the vector stack of the assembler:
//   a + b, a - b, a * b, a / b   f32x8: lane by lane, each lane rounded to
//                                f32 once; a number on one side is in
//                                every lane (f32x8.splat)
//   a + b, a - b, a ^ b          i32x8: lane by lane, in 32 bits
//   rotl(a, K)                   i32x8: the bits of every lane turned
//                                left by K, a number from 1 to 31
//   -a                           0 - a
//   load(f32x8, s, i)            s[i] .. s[i + 7] of a [f32], or of a
//                                [bf16] widened to f32
//   load(i8x32, s, i)            s[i] .. s[i + 31] of an [i8]
//   load(i32x8, s, i)            s[i] .. s[i + 7] of an [i32] or [u32]
//   store(s, i, v)               v into s[i] .. s[i + 7] of a [f32], or
//                                of an [i32] or [u32] for an i32x8
//   min(a, b), max(a, b)         a < b ? a : b and a > b ? a : b by lane
//   sqrt(a)                      lane by lane
//   sum(a), hmax(a)              the lanes added (max) in halves: lane j
//                                and lane j + 4, then j + 2, then j + 1;
//                                sum of an i32x8 adds in 32 bits and
//                                gives an i64
//   dot4(a, b)                   of two i8x32, the i32x8 whose lane k is
//                                the sum of the products of the bytes
//                                4k to 4k + 3 (exact)
//   hadd(a, b)                   of two i32x8, the neighbouring lanes
//                                added: a0 + a1, a2 + a3, a4 + a5, a6 + a7,
//                                then the same of b
//   f32x8(v), i32x8(v)           an i32x8 to floats (to nearest, to even
//                                on a tie), an f32x8 to whole numbers
//                                (toward zero; from -2^31 to 2^31 only)
//   f32x8(x), i32x8(x)           the number x in every lane
// load and store check 0 <= i and i + lanes <= s.len.

// ".kernel @NAME" starts a kernel function in the text.
fn dfvm_kern_begin(name: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_str(".kernel @")
        mut r = da_str(name)
        mut r = da_ch('\n')
    }
    mut r = 0
}

// A failed bounds check of a kernel: the label h that its branch jumps
// to, the line (with what failed, see dfvm_bounds_check), the names of
// the index and of the length, and the number of lanes of a vector check
// (dfvm_kcheck; 0 for any other check).
fn dfvm_kfail_add(h: i64, line: i64, a: string, b: string, lanes: i64) (r: i64)
{
    if g_kfail_n >= 1024 {
        mut r = compile_error("too many bounds checks in a kernel fn", 0)
    } else {
        __mem_store(g_kfail + g_kfail_n * 40, h)
        __mem_store(g_kfail + g_kfail_n * 40 + 8, line)
        __mem_store(g_kfail + g_kfail_n * 40 + 16, a)
        __mem_store(g_kfail + g_kfail_n * 40 + 24, b)
        __mem_store(g_kfail + g_kfail_n * 40 + 32, lanes)
        mut g_kfail_n = g_kfail_n + 1
    }
    mut r = 0
}

// After the body of a kernel: the calls of bounds_fail of its failed
// checks.  A vector check finds out again which part failed: the index
// (0 <= i < n), else the end (i + lanes <= n).  bounds_fail does not
// return; the branch behind it tells the assembler that no code follows.
fn dfvm_kfail_blocks() (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let h2: i64 = 0
    let line: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let lanes: i64 = 0
    let en: string = 0
    mut i = 0
    while i < g_kfail_n {
        mut h = __mem_load(g_kfail + i * 40)
        mut line = __mem_load(g_kfail + i * 40 + 8)
        mut a = __mem_load(g_kfail + i * 40 + 16)
        mut b = __mem_load(g_kfail + i * 40 + 24)
        mut lanes = __mem_load(g_kfail + i * 40 + 32)
        mut r = dfvm_br_here(h)
        if lanes < 0 {
            // a contract (dfvm_contract_check): a says which
            mut r = dfvm_contract_fail(line, a)
        } else if lanes > 0 {
            mut r = dfvm_push_name(a)
            mut r = dfvm_push_name(b)
            mut r = dfvm_ins(INS_I64_LT_U)
            mut h2 = dfvm_br_fwd(INS_BR_IF)
            mut r = dfvm_bounds_fail(line, a, b)
            mut r = dfvm_br_here(h2)
            mut en = dfvm_sl_temp("__sl_e", 0)
            mut r = dfvm_push_name(a)
            mut r = dfvm_ins_i64(lanes)
            mut r = dfvm_ins(INS_I64_ADD)
            mut r = dfvm_assign(en)
            // "range end I + LANES out of range for length N"
            mut r = dfvm_bounds_fail(line + (1 << 40), en, b)
        } else {
            mut r = dfvm_bounds_fail(line, a, b)
        }
        mut r = da_ins_start("br L")
        mut r = da_int(h)
        mut r = da_ch('\n')
        mut i = i + 1
    }
    mut g_kfail_n = 0
    mut r = 0
}

// The check of a vector access to i .. i + lanes - 1 of a slice of
// length n (names of variables): 0 <= i < n and i + lanes <= n without
// the sign, each a branch to a call of bounds_fail after the body.
fn dfvm_kcheck(iname: string, nn: string, lanes: i64, line: i64) (r: i64)
{
    let h: i64 = 0
    if g_no_bounds == 0 {
        // i < n, then i + lanes <= n: a branch each (a compare and a
        // branch on every processor), to the same message
        mut r = dfvm_push_name(iname)
        mut r = dfvm_push_name(nn)
        mut r = dfvm_ins(INS_I64_LT_U)
        mut h = dfvm_br_fwd(INS_BR_IFZ)
        mut r = dfvm_kfail_add(h, line, iname, nn, lanes)
        mut r = dfvm_push_name(iname)
        mut r = dfvm_ins_i64(lanes)
        mut r = dfvm_ins(INS_I64_ADD)
        mut r = dfvm_push_name(nn)
        mut r = dfvm_ins(INS_I64_LE_U)
        mut h = dfvm_br_fwd(INS_BR_IFZ)
        mut r = dfvm_kfail_add(h, line, iname, nn, lanes)
    }
    mut r = 0
}

// The vector instruction "TYPE.OP" (with the offset off when it is not 0)
// for the vector type code t.
fn dfvm_vins(t: i64, op: string, off: i64) (r: i64)
{
    mut r = da_ins_start(vec_code_name(t))
    mut r = da_ch('.')
    mut r = da_str(op)
    if off != 0 {
        mut r = da_ch(' ')
        mut r = da_int(off)
    }
    mut r = da_ch('\n')
    mut r = 0
}

// A vector of type code t with 0 in every lane.
fn dfvm_vsplat_zero(t: i64) (r: i64)
{
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_vins(t, "splat", 0)
}

// The type code of the value of the call name(args) in a kernel when name
// is one of the operations of a kernel, -1 for any other call (and
// outside a kernel).
fn dfvm_ktype(name: i64, fa: i64) (r: i64)
{
    let a0: i64 = 0
    let ta: i64 = 0
    let tb: i64 = 0
    mut r = 0 - 1
    if g_dfvm_kern == 1 {
        mut a0 = dfvm_arg_node(fa, 0)
        if my_str_eq(name, "load") == 1 {
            mut r = 40
            if ast_field(a0, g_ast_kind) == ND_IDENT {
                mut ta = vec_code(ast_field(a0, g_ast_val))
                if ta > 0 { mut r = ta }
            }
        }
        if my_str_eq(name, "store") == 1 { mut r = 0 }
        if my_str_eq(name, "dot4") + my_str_eq(name, "hadd") + my_str_eq(name, "rotl") > 0 { mut r = 41 }
        if my_str_eq(name, "sum") + my_str_eq(name, "hmax") > 0 {
            mut r = 2
            mut ta = dfvm_type(a0)
            if ta == 41 { mut r = 0 }
        }
        if my_str_eq(name, "min") + my_str_eq(name, "max") > 0 {
            mut ta = dfvm_type(a0)
            mut tb = dfvm_type(dfvm_arg_node(fa, 1))
            if code_is_vec(tb) == 1 { mut r = tb }
            if code_is_vec(ta) == 1 { mut r = ta }
        }
        if my_str_eq(name, "sqrt") == 1 {
            mut ta = dfvm_type(a0)
            if code_is_vec(ta) == 1 { mut r = ta }
        }
        if r < 0 {
            if vec_code(name) > 0 { mut r = vec_code(name) }
        }
    }
}

// An expression in a kernel: a vector goes to the vector stack (dfvm_vexpr);
// an operator with a vector beside a number that gives no vector is an
// error.  Returns 1 when it wrote the expression, 0 when dfvm_expr_s
// writes it.
fn dfvm_kexpr(nd: i64) (r: i64)
{
    let t: i64 = 0
    let k: i64 = 0
    mut r = 0
    mut t = dfvm_type(nd)
    mut k = ast_field(nd, g_ast_kind)
    if code_is_vec(t) == 1 {
        mut r = dfvm_vtop(nd, t)
        mut r = 1
    } else if k == ND_BINOP {
        if code_is_vec(dfvm_type(ast_field(nd, g_ast_a))) + code_is_vec(dfvm_type(ast_field(nd, g_ast_b))) > 0 {
            mut r = error_at(ast_line(nd), "vectors have + - * / and ^ only; compare them with min and max", 0)
            mut r = dfvm_ins_i64(0)
            mut r = 1
        }
    }
}

// What the assembler needs to know to schedule a while loop of a kernel
// (dfvm/ASSEMBLY.md, "Loops of a kernel"), in front of the label of its
// head: ".loop LABEL", then a line ".bound V C le LIMIT" (or lt) for each
// comparison of the condition, V + C <= LIMIT (or <) with a local V of
// a whole number, a whole number C and a local LIMIT.  They are written
// when the condition is such comparisons joined by && and nothing else,
// and the body is a list of let, assignments and store.  Both are hints:
// the code of the loop follows as always.
fn dfvm_loop_hint(cond: i64, body: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        if dfvm_hint_cond(cond, 0) == 1 {
            if dfvm_hint_body(body) == 1 {
                mut r = da_str("    .loop L")
                mut r = da_int(g_da_labels + 1)
                mut r = da_ch('\n')
                mut r = dfvm_hint_cond(cond, 1)
            }
        }
    }
    mut r = 0
}

// 1 when every statement of nd is a let, an assignment or a call.
fn dfvm_hint_body(nd: i64) (r: i64)
{
    let s: i64 = 0
    let k: i64 = 0
    mut r = 1
    mut s = nd
    while s > 0 {
        mut k = ast_field(s, g_ast_kind)
        if k == ND_LIST {
            if dfvm_hint_body(ast_field(s, g_ast_a)) == 0 { mut r = 0 }
            mut s = ast_field(s, g_ast_b)
        } else {
            if k != ND_CALL {
                if k < ND_ASSIGN { mut r = 0 }
                if k > ND_LET { mut r = 0 }
            }
            mut s = 0
        }
    }
}

// 1 when the condition cond is comparisons that .bound can name, joined
// by &&; with put 1 their lines are written.
fn dfvm_hint_cond(cond: i64, put: i64) (r: i64)
{
    let k: i64 = 0
    let op: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let v: string = 0
    let c: i64 = 0
    let lim: string = 0
    let lt: i64 = 0
    mut r = 0
    if cond > 0 {
        if ast_field(cond, g_ast_kind) == ND_BINOP {
            mut op = ast_field(cond, g_ast_val)
            mut a = ast_field(cond, g_ast_a)
            mut b = ast_field(cond, g_ast_b)
            if op == OP_AND_AND {
                mut r = dfvm_hint_cond(a, put)
                if r == 1 { mut r = dfvm_hint_cond(b, put) }
            } else {
                // a < b, a <= b, b > a and b >= a
                mut lt = 0 - 1
                if op == OP_LE { mut lt = 0 }
                if op == '<' { mut lt = 1 }
                if op == OP_GE || op == '>' {
                    mut lt = 0
                    if op == '>' { mut lt = 1 }
                    mut k = a
                    mut a = b
                    mut b = k
                }
                if lt >= 0 {
                    mut c = 0
                    if ast_field(a, g_ast_kind) == ND_BINOP {
                        if ast_field(a, g_ast_val) == '+' {
                            mut k = ast_field(a, g_ast_b)
                            if ast_field(k, g_ast_kind) == ND_INT {
                                mut c = ast_field(k, g_ast_val)
                                mut a = ast_field(a, g_ast_a)
                            }
                        }
                    }
                    mut v = dfvm_hint_local(a)
                    mut lim = dfvm_hint_local(b)
                    if v != 0 {
                        if lim != 0 {
                            if c >= 0 {
                                if c < 1048576 { mut r = 1 }
                            }
                        }
                    }
                    if r == 1 {
                        if put == 1 {
                            mut r = da_str("    .bound ")
                            mut r = da_str(v)
                            mut r = da_ch(' ')
                            mut r = da_int(c)
                            if lt == 1 {
                                mut r = da_str(" lt ")
                            } else {
                                mut r = da_str(" le ")
                            }
                            mut r = da_str(lim)
                            mut r = da_ch('\n')
                            mut r = 1
                        }
                    }
                }
            }
        }
    }
}

// The name of the slot that holds the value of the expression nd: a
// local or a parameter of a whole number, or S.len of a slice S; 0 for
// any other expression.
fn dfvm_hint_local(nd: i64) (r: string)
{
    let s: i64 = 0
    let t: i64 = 0
    mut r = 0
    if nd > 0 {
        if ast_field(nd, g_ast_kind) == ND_IDENT {
            mut s = ast_field(nd, g_ast_val)
            if var_lookup(s) >= 0 {
                if dfvm_name_type(s) == 0 { mut r = s }
            }
        }
        if ast_field(nd, g_ast_kind) == ND_FIELD {
            if my_str_eq(ast_field(nd, g_ast_val), "len") == 1 {
                mut t = ast_field(nd, g_ast_a)
                if ast_field(t, g_ast_kind) == ND_IDENT {
                    mut s = ast_field(t, g_ast_val)
                    if var_lookup(s) >= 0 {
                        if code_is_slice(dfvm_name_type(s)) == 1 { mut r = sl_len_name(s) }
                    }
                }
            }
        }
    }
}

// Checks that a while loop of a kernel makes needless.  Its condition
// cond (with &&) may say V + C <= S.len (or <, >=, >), where V is a
// local of a whole number that is never below 0 (dfvm_knonneg), C a
// whole number and S a slice.  In its body, before the first statement
// that may change V or S, an access to S at V + K (K a whole number
// from 0) of L elements with K + L <= C is in bounds: load and store (8
// elements), s[i] (1).  Those are marked in g_kv_safe.
fn dfvm_kbce(cond: i64, body: i64) (r: i64)
{
    let k: i64 = 0
    let op: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    mut r = 0
    if cond > 0 {
        mut k = ast_field(cond, g_ast_kind)
        mut op = ast_field(cond, g_ast_val)
        mut a = ast_field(cond, g_ast_a)
        mut b = ast_field(cond, g_ast_b)
        if k == ND_BINOP {
            if op == OP_AND_AND {
                mut r = dfvm_kbce(a, body)
                mut r = dfvm_kbce(b, body)
            }
            // a < b is a + 1 <= b; b >= a and b > a are the same
            mut c = 0 - 1
            if op == OP_LE { mut c = 0 }
            if op == '<' { mut c = 1 }
            if op == OP_GE {
                mut c = 0
                mut k = a
                mut a = b
                mut b = k
            }
            if op == '>' {
                mut c = 1
                mut k = a
                mut a = b
                mut b = k
            }
            if c >= 0 {
                mut r = dfvm_kbce_fact(a, b, c, body)
            }
        }
    }
    mut r = 0
}

// The fact lhs + c <= rhs of a loop condition, for dfvm_kbce.
fn dfvm_kbce_fact(lhs: i64, rhs: i64, c: i64, body: i64) (r: i64)
{
    let v: i64 = 0
    let sname: i64 = 0
    let cc: i64 = 0
    let cur: i64 = 0
    let one: i64 = 0
    mut r = 0
    mut cc = c
    // lhs: V or V + K
    mut v = dfvm_kbce_var(lhs)
    if v == 0 {
        if ast_field(lhs, g_ast_kind) == ND_BINOP {
            if ast_field(lhs, g_ast_val) == '+' {
                mut v = dfvm_kbce_var(ast_field(lhs, g_ast_a))
                mut one = ast_field(lhs, g_ast_b)
                if ast_field(one, g_ast_kind) != ND_INT { mut v = 0 }
                if ast_field(one, g_ast_val) < 0 { mut v = 0 }
                mut cc = cc + ast_field(one, g_ast_val)
            }
        }
    }
    // rhs: S.len
    mut sname = 0
    if ast_field(rhs, g_ast_kind) == ND_FIELD {
        if my_str_eq(ast_field(rhs, g_ast_val), "len") == 1 {
            mut one = ast_field(rhs, g_ast_a)
            if ast_field(one, g_ast_kind) == ND_IDENT {
                mut sname = ast_field(one, g_ast_val)
                if code_is_slice(dfvm_name_type(sname)) == 0 { mut sname = 0 }
                if var_lookup(sname) < 0 { mut sname = 0 }
            }
        }
    }
    if v != 0 {
        if sname != 0 {
            if cc < 1048576 {
                if dfvm_knonneg(__mem_load(g_ast_c + g_kfn * 8), v) == 1 {
                    // the statements of the body up to the first that may
                    // change V or S
                    mut cur = body
                    while cur > 0 {
                        if ast_field(cur, g_ast_kind) == ND_LIST {
                            mut one = ast_field(cur, g_ast_a)
                            mut cur = ast_field(cur, g_ast_b)
                        } else {
                            mut one = cur
                            mut cur = 0
                        }
                        if assigns_name(one, v) + assigns_name(one, sname) > 0 {
                            mut cur = 0
                        } else {
                            mut r = dfvm_kbce_mark(one, v, sname, cc)
                        }
                    }
                }
            }
        }
    }
    mut r = 0
}

// The name of the expression nd when it is a local of a whole number
// that is not a parameter of the kernel, else 0.
fn dfvm_kbce_var(nd: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0
    if nd > 0 {
        if ast_field(nd, g_ast_kind) == ND_IDENT {
            mut r = ast_field(nd, g_ast_val)
            if var_lookup(r) < 0 { mut r = 0 }
        }
    }
    if r != 0 {
        if dfvm_name_type(r) != 0 { mut r = 0 }
    }
    if r != 0 {
        mut p = __mem_load(g_ast_a + g_kfn * 8)
        while p > 0 {
            if extract_name(p) > 0 {
                if my_str_eq(extract_name(p), r) == 1 { mut r = 0 }
            }
            mut p = extract_next(p)
        }
    }
}

// 1 when every value the statements nd give the variable v is a whole
// number from 0 or v plus one: v is never below 0.  (A for, a match or
// anything else that sets v gives 0.)
fn dfvm_knonneg(nd: i64, v: i64) (r: i64)
{
    let s: i64 = 0
    let k: i64 = 0
    let t: i64 = 0
    mut r = 1
    mut s = nd
    while s > 0 {
        mut k = ast_field(s, g_ast_kind)
        if k == ND_LIST {
            if dfvm_knonneg(ast_field(s, g_ast_a), v) == 0 { mut r = 0 }
            mut s = ast_field(s, g_ast_b)
        } else {
            if k == ND_LET {
                if my_str_eq(ast_field(s, g_ast_val), v) == 1 {
                    if dfvm_knonneg_val(ast_field(s, g_ast_b), v) == 0 { mut r = 0 }
                }
            }
            if k == ND_ASSIGN {
                mut t = ast_field(s, g_ast_a)
                if ast_field(t, g_ast_kind) == ND_IDENT {
                    if my_str_eq(ast_field(t, g_ast_val), v) == 1 {
                        if dfvm_knonneg_val(ast_field(s, g_ast_b), v) == 0 { mut r = 0 }
                    }
                }
            }
            if k == ND_IF {
                if dfvm_knonneg(ast_field(s, g_ast_b), v) == 0 { mut r = 0 }
                if dfvm_knonneg(ast_field(s, g_ast_c), v) == 0 { mut r = 0 }
            }
            if k == ND_WHILE {
                if dfvm_knonneg(ast_field(s, g_ast_b), v) == 0 { mut r = 0 }
            }
            if k == ND_FOR {
                if my_str_eq(ast_field(s, g_ast_val), v) == 1 { mut r = 0 }
                if dfvm_knonneg(ast_field(s, g_ast_c), v) == 0 { mut r = 0 }
            }
            if k >= ND_MATCH {
                if k <= ND_CASE {
                    if assigns_name(s, v) == 1 { mut r = 0 }
                }
            }
            mut s = 0
        }
    }
}

// name when it is a local of a whole number that a let further down in
// the kernel declares, else 0.
fn dfvm_knn_later(name: i64) (r: i64)
{
    mut r = 0
    if var_lookup(name) < 0 {
        if glob_lookup(name) < 0 {
            if dfvm_klet(__mem_load(g_ast_c + g_kfn * 8), name) == 1 { mut r = name }
        }
    }
}

// 1 when the statements nd have a let of name with the type of a whole
// number.
fn dfvm_klet(nd: i64, name: i64) (r: i64)
{
    let s: i64 = 0
    let k: i64 = 0
    mut r = 0
    mut s = nd
    while s > 0 {
        mut k = ast_field(s, g_ast_kind)
        if k == ND_LIST {
            if dfvm_klet(ast_field(s, g_ast_a), name) == 1 { mut r = 1 }
            mut s = ast_field(s, g_ast_b)
        } else {
            if k == ND_LET {
                if my_str_eq(ast_field(s, g_ast_val), name) == 1 {
                    if ast_field(s, g_ast_a) > 0 {
                        if type_code(ast_field(s, g_ast_a)) == 0 { mut r = 1 }
                    }
                }
            }
            if k == ND_IF {
                if dfvm_klet(ast_field(s, g_ast_b), name) == 1 { mut r = 1 }
                if dfvm_klet(ast_field(s, g_ast_c), name) == 1 { mut r = 1 }
            }
            if k == ND_WHILE {
                if dfvm_klet(ast_field(s, g_ast_b), name) == 1 { mut r = 1 }
            }
            mut s = 0
        }
    }
}

// 1 when the value nd given to v is a whole number from 0, v plus such a
// number, or another local that is never below 0.  Two locals may be
// given each other's value: a local that is being looked at (g_knn)
// counts as never below 0, since the first value below 0 would need
// another one before it.
fn dfvm_knonneg_val(nd: i64, v: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let i: i64 = 0
    mut r = 0
    if nd > 0 {
        if ast_field(nd, g_ast_kind) == ND_INT {
            if ast_field(nd, g_ast_val) >= 0 { mut r = 1 }
        }
        if ast_field(nd, g_ast_kind) == ND_IDENT {
            mut a = dfvm_kbce_var(nd)
            if a == 0 { mut a = dfvm_knn_later(ast_field(nd, g_ast_val)) }
            if a != 0 {
                if my_str_eq(a, v) == 1 { mut r = 1 }
                mut i = 0
                while i < g_knn_n {
                    if my_str_eq(a, __mem_load(g_knn + i * 8)) == 1 { mut r = 1 }
                    mut i = i + 1
                }
                if r == 0 {
                    if g_knn_n < 8 {
                        __mem_store(g_knn + g_knn_n * 8, v)
                        mut g_knn_n = g_knn_n + 1
                        mut r = dfvm_knonneg(__mem_load(g_ast_c + g_kfn * 8), a)
                        mut g_knn_n = g_knn_n - 1
                    }
                }
            }
        }
        if ast_field(nd, g_ast_kind) == ND_BINOP {
            if ast_field(nd, g_ast_val) == '+' {
                mut a = ast_field(nd, g_ast_a)
                mut b = ast_field(nd, g_ast_b)
                if ast_field(b, g_ast_kind) == ND_IDENT {
                    mut a = b
                    mut b = ast_field(nd, g_ast_a)
                }
                if ast_field(a, g_ast_kind) == ND_IDENT {
                    if my_str_eq(ast_field(a, g_ast_val), v) == 1 {
                        if ast_field(b, g_ast_kind) == ND_INT {
                            if ast_field(b, g_ast_val) >= 0 { mut r = 1 }
                        }
                    }
                }
            }
        }
    }
}

// The offset K when the index expression nd is v (0) or v + K (K a
// whole number from 0), else -1.
fn dfvm_kbce_off(nd: i64, v: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    mut r = 0 - 1
    if nd > 0 {
        if ast_field(nd, g_ast_kind) == ND_IDENT {
            if my_str_eq(ast_field(nd, g_ast_val), v) == 1 { mut r = 0 }
        }
        if ast_field(nd, g_ast_kind) == ND_BINOP {
            if ast_field(nd, g_ast_val) == '+' {
                mut a = ast_field(nd, g_ast_a)
                mut b = ast_field(nd, g_ast_b)
                if ast_field(b, g_ast_kind) == ND_IDENT {
                    mut a = b
                    mut b = ast_field(nd, g_ast_a)
                }
                if ast_field(a, g_ast_kind) == ND_IDENT {
                    if my_str_eq(ast_field(a, g_ast_val), v) == 1 {
                        if ast_field(b, g_ast_kind) == ND_INT {
                            if ast_field(b, g_ast_val) >= 0 {
                                if ast_field(b, g_ast_val) < 1048576 {
                                    mut r = ast_field(b, g_ast_val)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// The lanes of the vector type that load(T, s, i) with the arguments fa
// names (8 when it names none).
fn dfvm_load_lanes(fa: i64) (r: i64)
{
    let a0: i64 = 0
    mut r = 8
    mut a0 = dfvm_arg_node(fa, 0)
    if ast_field(a0, g_ast_kind) == ND_IDENT {
        if vec_code(ast_field(a0, g_ast_val)) > 0 {
            mut r = vec_lanes(vec_code(ast_field(a0, g_ast_val)))
        }
    }
}

// 1 when the expression nd is the slice variable s.
fn dfvm_kbce_is(nd: i64, s: i64) (r: i64)
{
    mut r = 0
    if nd > 0 {
        if ast_field(nd, g_ast_kind) == ND_IDENT {
            mut r = my_str_eq(ast_field(nd, g_ast_val), s)
        }
    }
}

// Mark the accesses to s at v + K with K + their length <= c in the
// statement or expression nd (dfvm_kbce).
fn dfvm_kbce_mark(nd: i64, v: i64, s: i64, c: i64) (r: i64)
{
    let k: i64 = 0
    let fa: i64 = 0
    let off: i64 = 0
    let cur: i64 = 0
    let one: i64 = 0
    mut r = 0
    if nd > 0 {
        if nd < g_ast_cap {
            mut k = ast_field(nd, g_ast_kind)
            if k == ND_CALL {
                mut fa = ast_field(nd, g_ast_a)
                if my_str_eq(ast_field(nd, g_ast_val), "load") == 1 {
                    if dfvm_kbce_is(dfvm_arg_node(fa, 1), s) == 1 {
                        mut off = dfvm_kbce_off(dfvm_arg_node(fa, 2), v)
                        if off >= 0 {
                            if off + dfvm_load_lanes(fa) <= c { __byte_store(g_kv_safe, nd, 1) }
                        }
                    }
                }
                if my_str_eq(ast_field(nd, g_ast_val), "store") == 1 {
                    if dfvm_kbce_is(dfvm_arg_node(fa, 0), s) == 1 {
                        mut off = dfvm_kbce_off(dfvm_arg_node(fa, 1), v)
                        if off >= 0 {
                            if off + 8 <= c {
                                if fa > 0 {
                                    if fa < g_ast_cap { __byte_store(g_kv_safe, fa, 1) }
                                }
                            }
                        }
                    }
                }
                mut cur = fa
                while cur > 0 {
                    if ast_field(cur, g_ast_kind) == ND_LIST {
                        mut one = ast_field(cur, g_ast_a)
                        mut cur = ast_field(cur, g_ast_b)
                    } else {
                        mut one = cur
                        mut cur = 0
                    }
                    mut r = dfvm_kbce_mark(one, v, s, c)
                }
            }
            if k == ND_INDEX {
                if dfvm_kbce_is(ast_field(nd, g_ast_a), s) == 1 {
                    mut off = dfvm_kbce_off(ast_field(nd, g_ast_b), v)
                    if off >= 0 {
                        if off + 1 <= c { __byte_store(g_kv_safe, nd, 1) }
                    }
                }
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
            }
            if k == ND_LIST {
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
            }
            if k == ND_BINOP {
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
            }
            if k == ND_UNOP { mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c) }
            if k == ND_ASSIGN {
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
            }
            if k == ND_LET { mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c) }
            if k == ND_IF {
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_c), v, s, c)
            }
            if k == ND_WHILE {
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
            }
        }
    }
    mut r = 0
}

// The value of the vector expression nd as type code vt, its loads
// checked first: the checks branch while nothing of the expression is on
// the stacks yet, and each is one branch (dfvm_kcheck).
fn dfvm_vtop(nd: i64, vt: i64) (r: i64)
{
    let st: i64 = 0
    mut st = dfvm_vpre_begin(nd)
    mut r = dfvm_vexpr_to(nd, vt)
    mut r = dfvm_vpre_end(st)
}

// Check the loads of the expression nd unless an expression around it
// did (dfvm_vtop).  Returns 1 when it did, for dfvm_vpre_end.
fn dfvm_vpre_begin(nd: i64) (r: i64)
{
    mut r = 0
    if g_kv_pre == 0 {
        mut g_kv_lvl = g_kv_lvl + 1
        mut r = dfvm_vchecks(nd)
        mut g_kv_pre = 1
        mut r = 1
    }
}

fn dfvm_vpre_end(started: i64) (r: i64)
{
    if started == 1 {
        mut g_kv_pre = 0
        mut g_kv_lvl = g_kv_lvl - 1
        if g_kv_lvl == 0 { mut g_kvl_n = 0 }
    }
    mut r = 0
}

// The checks of the loads in the expression nd, in the order the
// expression evaluates them.
fn dfvm_vchecks(nd: i64) (r: i64)
{
    let k: i64 = 0
    let cur: i64 = 0
    let one: i64 = 0
    if nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == ND_CALL {
            if my_str_eq(ast_field(nd, g_ast_val), "load") == 1 {
                mut r = dfvm_vcheck_load(nd)
            } else {
                mut cur = ast_field(nd, g_ast_a)
                while cur > 0 {
                    if ast_field(cur, g_ast_kind) == ND_LIST {
                        mut one = ast_field(cur, g_ast_a)
                        mut cur = ast_field(cur, g_ast_b)
                    } else {
                        mut one = cur
                        mut cur = 0
                    }
                    mut r = dfvm_vchecks(one)
                }
            }
        }
        if k == ND_BINOP {
            mut r = dfvm_vchecks(ast_field(nd, g_ast_a))
            mut r = dfvm_vchecks(ast_field(nd, g_ast_b))
        }
        if k == ND_UNOP {
            mut r = dfvm_vchecks(ast_field(nd, g_ast_a))
        }
        if k == ND_INDEX {
            mut r = dfvm_vcheck_index(nd)
        }
    }
    mut r = 0
}

// The check of the load nd, load(T, s, i), before its expression: the
// slice and the index in variables (hidden locals for anything else),
// and the check.  g_kvl keeps the names for dfvm_vload.  A load that is
// wrong is left to dfvm_vload, which says why.
fn dfvm_vcheck_load(nd: i64) (r: i64)
{
    let fa: i64 = 0
    let a0: i64 = 0
    let sn: i64 = 0
    let idx: i64 = 0
    let c: i64 = 0
    let t: i64 = 0
    let k: i64 = 0
    let ok: i64 = 0
    let pn: string = 0
    let nn: string = 0
    let iname: string = 0
    mut fa = ast_field(nd, g_ast_a)
    mut a0 = dfvm_arg_node(fa, 0)
    mut sn = dfvm_arg_node(fa, 1)
    mut idx = dfvm_arg_node(fa, 2)
    mut ok = 0
    if dfvm_arg_count(fa) == 3 {
        if ast_field(a0, g_ast_kind) == ND_IDENT {
            mut t = vec_code(ast_field(a0, g_ast_val))
        }
        mut c = dfvm_type(sn)
        if t == 40 {
            if c == 25 { mut ok = 1 }
            if c == 27 { mut ok = 1 }
        }
        if t == 41 {
            if c == 21 || c == 22 { mut ok = 1 }
        }
        if t == 43 {
            if c == 17 { mut ok = 1 }
        }
    }
    if g_kvl_n >= 340 {
        mut ok = 0
    }
    if ok == 1 {
        mut k = g_kvl_n
        __mem_store(g_kvl + k * 24, 0)
        mut g_kvl_n = k + 1
        mut r = dfvm_sl_base(sn, 16 + k)
        mut pn = g_sl_p
        mut nn = g_sl_n
        mut iname = 0
        mut g_kv_off = 0
        if __byte_load(g_kv_safe, nd) == 1 {
            mut iname = dfvm_kidx_split(idx)
        }
        __mem_store(g_kvlo + k * 8, g_kv_off)
        if iname == 0 {
        if ast_field(idx, g_ast_kind) == ND_IDENT {
            if dfvm_name_type(ast_field(idx, g_ast_val)) == 0 {
                mut iname = ast_field(idx, g_ast_val)
                if var_lookup(iname) < 0 {
                    if glob_lookup(iname) < 0 { mut iname = 0 }
                }
            }
        }
        }
        if iname == 0 {
            mut iname = dfvm_sl_temp("__kv_i", k)
            mut r = dfvm_expr_to(idx, 0)
            mut r = dfvm_assign(iname)
        }
        if __byte_load(g_kv_safe, nd) == 0 {
            mut r = dfvm_kcheck(iname, nn, vec_lanes(t), ast_line(nd))
        }
        __mem_store(g_kvl + k * 24, nd)
        __mem_store(g_kvl + k * 24 + 8, pn)
        __mem_store(g_kvl + k * 24 + 16, iname)
    }
    mut r = 0
}

// The same for s[i] (node nd, ND_INDEX) on a slice in a kernel: the check
// before the expression, so that it branches while the stacks are empty.
// An index that needs no check (dfvm_kbce) stays where it is.
fn dfvm_vcheck_index(nd: i64) (r: i64)
{
    let sn: i64 = 0
    let idx: i64 = 0
    let k: i64 = 0
    let pn: string = 0
    let nn: string = 0
    let iname: string = 0
    mut sn = ast_field(nd, g_ast_a)
    mut idx = ast_field(nd, g_ast_b)
    mut r = 0
    if __byte_load(g_kv_safe, nd) == 0 {
        if code_is_slice(dfvm_type(sn)) == 1 {
            if g_kvl_n < 340 {
                mut k = g_kvl_n
                __mem_store(g_kvl + k * 24, 0)
                mut g_kvl_n = k + 1
                mut r = dfvm_sl_base(sn, 16 + k)
                mut pn = g_sl_p
                mut nn = g_sl_n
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
                    mut iname = dfvm_sl_temp("__kv_i", k)
                    mut r = dfvm_expr_to(idx, 0)
                    mut r = dfvm_assign(iname)
                }
                if vc_drop(nd) == 0 { mut r = dfvm_bounds_check(38, ast_line(nd), iname, nn) }
                __mem_store(g_kvl + k * 24, nd)
                __mem_store(g_kvl + k * 24 + 8, pn)
                __mem_store(g_kvl + k * 24 + 16, iname)
            }
        }
    }
    mut r = 0
}

// The entry of g_kvl for the load nd, or -1.
fn dfvm_kvl_find(nd: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0 - 1
    mut i = 0
    while i < g_kvl_n {
        if __mem_load(g_kvl + i * 24) == nd {
            mut r = i
            mut i = g_kvl_n
        }
        mut i = i + 1
    }
}

// The value of the expression nd as a vector of type code vt: a vector
// of that type as it is, a number (a whole number or a float) in every
// lane.
fn dfvm_vexpr_to(nd: i64, vt: i64) (r: i64)
{
    let t: i64 = 0
    mut t = dfvm_type(nd)
    if code_is_vec(t) == 1 {
        if t != vt {
            mut r = error_at(ast_line(nd), "the vector types differ; expected", vec_code_name(vt))
        }
        mut r = dfvm_vexpr(nd)
    } else {
        if vt > 41 {
            mut r = error_at(ast_line(nd), "a number is not a vector of this type", vec_code_name(vt))
        }
        if vt == 40 {
            mut r = dfvm_expr_to(nd, 2)
        } else {
            mut r = dfvm_expr_to(nd, 0)
        }
        mut r = dfvm_vins(vt, "splat", 0)
    }
    mut r = 0
}

// T(x) for the vector type code vt: an i32x8 to an f32x8 (to nearest,
// to even on a tie) or an f32x8 to an i32x8 (toward zero), else x in
// every lane (dfvm_vexpr_to).
fn dfvm_vconvert(nd: i64, vt: i64) (r: i64)
{
    let t: i64 = 0
    mut t = dfvm_type(nd)
    mut r = 0
    if vt == 40 {
        if t == 41 {
            mut r = dfvm_vexpr(nd)
            mut r = dfvm_vins(41, "to_f32", 0)
            mut r = 1
        }
    }
    if vt == 41 {
        if t == 40 {
            mut r = dfvm_vexpr(nd)
            mut r = dfvm_vins(40, "to_i32", 0)
            mut r = 1
        }
    }
    if r == 0 {
        mut r = dfvm_vexpr_to(nd, vt)
    }
    mut r = 0
}

// The value of the vector expression nd on the vector stack.
fn dfvm_vexpr(nd: i64) (r: i64)
{
    let t: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let done: i64 = 0
    let op: string = 0
    mut t = dfvm_type(nd)
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    mut a = ast_field(nd, g_ast_a)
    mut b = ast_field(nd, g_ast_b)
    mut done = 0
    if k == ND_IDENT {
        mut r = dfvm_push_name(v)
        mut done = 1
    }
    if k == ND_BINOP {
        mut op = 0
        if v == '+' { mut op = "add" }
        if v == '-' { mut op = "sub" }
        if v == '*' { mut op = "mul" }
        if v == '/' { mut op = "div" }
        if v == '^' { mut op = "xor" }
        if op != 0 {
            if t != 40 {
                if t != 41 {
                    mut r = error_at(ast_line(nd), "this vector type has no arithmetic", vec_code_name(t))
                }
                if v == '*' {
                    mut r = error_at(ast_line(nd), "an i32x8 has + - and ^ only", 0)
                }
                if v == '/' {
                    mut r = error_at(ast_line(nd), "an i32x8 has + - and ^ only", 0)
                }
            } else if v == '^' {
                mut r = error_at(ast_line(nd), "an f32x8 has + - * / only", 0)
            }
            mut r = dfvm_vexpr_to(a, t)
            mut r = dfvm_vexpr_to(b, t)
            mut r = dfvm_vins(t, op, 0)
            mut done = 1
        }
    }
    if k == ND_UNOP {
        if v == '-' {
            if t > 41 {
                mut r = error_at(ast_line(nd), "this vector type has no arithmetic", vec_code_name(t))
            }
            mut r = dfvm_vsplat_zero(t)
            mut r = dfvm_vexpr_to(a, t)
            mut r = dfvm_vins(t, "sub", 0)
            mut done = 1
        }
    }
    if k == ND_CALL {
        mut done = dfvm_kvcall(nd, v, a, t)
    }
    if done == 0 {
        mut r = error_at(ast_line(nd), "a vector has + - * / and the operations of a kernel fn only", 0)
        mut r = dfvm_vsplat_zero(t)
    }
    mut r = 0
}

// 1 when the call nd has n arguments, else an error.
fn dfvm_kargs(nd: i64, fa: i64, n: i64, name: i64) (r: i64)
{
    mut r = 1
    if dfvm_arg_count(fa) != n {
        if n == 1 { mut r = error_at(ast_line(nd), "this operation of a kernel fn takes one argument", name) }
        if n == 2 { mut r = error_at(ast_line(nd), "this operation of a kernel fn takes two arguments", name) }
        if n == 3 { mut r = error_at(ast_line(nd), "this operation of a kernel fn takes three arguments", name) }
        mut r = 0
    }
}

// The call nd, name(args), that gives a vector of type code t.  Returns
// 1 when it wrote it.
fn dfvm_kvcall(nd: i64, name: i64, fa: i64, t: i64) (r: i64)
{
    let a0: i64 = 0
    let ok: i64 = 0
    mut r = 0
    mut a0 = dfvm_arg_node(fa, 0)
    if my_str_eq(name, "load") == 1 {
        if dfvm_kargs(nd, fa, 3, name) == 1 {
            mut ok = 0
            if ast_field(a0, g_ast_kind) == ND_IDENT {
                if vec_code(ast_field(a0, g_ast_val)) > 0 { mut ok = 1 }
            }
            if ok == 0 {
                mut r = error_at(ast_line(nd), "load takes a vector type first: load(f32x8, s, i)", 0)
                mut r = dfvm_vsplat_zero(t)
            } else {
                mut r = dfvm_vload(nd, fa, t)
            }
        } else {
            mut r = dfvm_vsplat_zero(t)
        }
        mut r = 1
    }
    if r == 0 {
        if vec_code(name) > 0 {
            if dfvm_kargs(nd, fa, 1, name) == 1 {
                mut r = dfvm_vconvert(a0, t)
            } else {
                mut r = dfvm_vsplat_zero(t)
            }
            mut r = 1
        }
    }
    if r == 0 {
        if my_str_eq(name, "dot4") == 1 {
            if dfvm_kargs(nd, fa, 2, name) == 1 {
                mut r = dfvm_vexpr_to(a0, 43)
                mut r = dfvm_vexpr_to(dfvm_arg_node(fa, 1), 43)
                mut r = dfvm_vins(43, "dot4", 0)
            } else {
                mut r = dfvm_vsplat_zero(t)
            }
            mut r = 1
        }
    }
    if r == 0 {
        if my_str_eq(name, "hadd") == 1 {
            if dfvm_kargs(nd, fa, 2, name) == 1 {
                mut r = dfvm_vexpr_to(a0, 41)
                mut r = dfvm_vexpr_to(dfvm_arg_node(fa, 1), 41)
                mut r = dfvm_vins(41, "hadd", 0)
            } else {
                mut r = dfvm_vsplat_zero(t)
            }
            mut r = 1
        }
    }
    if r == 0 {
        if my_str_eq(name, "rotl") == 1 {
            mut ok = 0
            if dfvm_kargs(nd, fa, 2, name) == 1 {
                let kn: i64 = 0
                mut kn = dfvm_arg_node(fa, 1)
                if ast_field(kn, g_ast_kind) == ND_INT {
                    let bits: i64 = 0
                    mut bits = ast_field(kn, g_ast_val)
                    if bits >= 1 {
                        if bits <= 31 {
                            mut ok = 1
                            mut r = dfvm_vexpr_to(a0, 41)
                            mut r = dfvm_vins(41, "rotl", bits)
                        }
                    }
                }
                if ok == 0 {
                    mut r = error_at(ast_line(nd), "rotl takes a vector and a number from 1 to 31", 0)
                }
            }
            if ok == 0 {
                mut r = dfvm_vsplat_zero(t)
            }
            mut r = 1
        }
    }
    if r == 0 {
        if t != 40 {
            if my_str_eq(name, "min") + my_str_eq(name, "max") + my_str_eq(name, "sqrt") > 0 {
                mut r = error_at(ast_line(nd), "this operation takes an f32x8", name)
            }
        }
    }
    if r == 0 {
        if my_str_eq(name, "min") + my_str_eq(name, "max") > 0 {
            if dfvm_kargs(nd, fa, 2, name) == 1 {
                mut r = dfvm_vexpr_to(a0, t)
                mut r = dfvm_vexpr_to(dfvm_arg_node(fa, 1), t)
                mut r = dfvm_vins(t, name, 0)
            } else {
                mut r = dfvm_vsplat_zero(t)
            }
            mut r = 1
        }
    }
    if r == 0 {
        if my_str_eq(name, "sqrt") == 1 {
            if dfvm_kargs(nd, fa, 1, name) == 1 {
                mut r = dfvm_vexpr_to(a0, t)
                mut r = dfvm_vins(t, "sqrt", 0)
            } else {
                mut r = dfvm_vsplat_zero(t)
            }
            mut r = 1
        }
    }
}

// A call in a kernel that gives no vector: sum, hmax and store; returns
// 1 when it wrote it (and sets g_dfvm_left).  A call of a function is an
// error, and so is a vector that nobody uses.  The builtins with __ go
// on as in any function (the assembler takes the float arithmetic only).
fn dfvm_kcall(name: i64, fa: i64, want: i64) (r: i64)
{
    let t: i64 = 0
    let a0: i64 = 0
    let at: i64 = 0
    let line: i64 = 0
    mut r = 0
    mut line = ast_line(fa)
    mut t = dfvm_ktype(name, fa)
    mut a0 = dfvm_arg_node(fa, 0)
    if code_is_vec(t) == 1 {
        mut r = error_at(line, "the vector of this call is not used", name)
        mut g_dfvm_left = 0
        if want == 1 {
            mut r = dfvm_ins_i64(0)
            mut g_dfvm_left = 1
        }
        mut r = 1
    }
    if r == 0 {
        if my_str_eq(name, "sum") + my_str_eq(name, "hmax") > 0 {
            mut at = dfvm_type(a0)
            if dfvm_arg_count(fa) != 1 {
                mut at = 0
            }
            if at > 41 {
                mut r = error_at(line, "sum takes an f32x8 or an i32x8, hmax an f32x8", name)
            }
            if at == 41 {
                if my_str_eq(name, "hmax") == 1 {
                    mut r = error_at(line, "sum takes an f32x8 or an i32x8, hmax an f32x8", name)
                }
            }
            if code_is_vec(at) == 1 {
                mut r = dfvm_vtop(a0, at)
                mut r = dfvm_vins(at, name, 0)
            } else {
                mut r = error_at(line, "this operation of a kernel fn takes one vector", name)
                mut r = dfvm_ins_i64(0)
            }
            mut g_dfvm_left = 1
            mut r = 1
        }
    }
    if r == 0 {
        if my_str_eq(name, "store") == 1 {
            if dfvm_arg_count(fa) == 3 {
                mut r = dfvm_vstore(fa)
            } else {
                mut r = error_at(line, "store takes three arguments: store(s, i, v)", 0)
            }
            mut g_dfvm_left = 0
            if want == 1 {
                mut r = dfvm_ins_i64(0)
                mut g_dfvm_left = 1
            }
            mut r = 1
        }
    }
    if r == 0 {
        if __byte_load(name, 0) != '_' {
            mut r = error_at(line, "a kernel fn calls no function", name)
            mut g_dfvm_left = 0
            if want == 1 {
                mut r = dfvm_ins_i64(0)
                mut g_dfvm_left = 1
            }
            mut r = 1
        }
    }
}

// The variable v of an index idx of the form v + C or C + v, v a whole
// number and C a constant from 0 to 65535, with C in g_kv_off; 0 (and
// g_kv_off 0) for any other index.  A load or a store whose index is
// safe takes C as the offset of its instruction.
fn dfvm_kidx_split(idx: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    mut r = 0
    mut g_kv_off = 0
    if ast_field(idx, g_ast_kind) == ND_BINOP {
        if ast_field(idx, g_ast_val) == '+' {
            mut a = ast_field(idx, g_ast_a)
            mut b = ast_field(idx, g_ast_b)
            if ast_field(a, g_ast_kind) == ND_INT {
                mut a = b
                mut b = ast_field(idx, g_ast_a)
            }
            if ast_field(b, g_ast_kind) == ND_INT {
                if ast_field(a, g_ast_kind) == ND_IDENT {
                    if dfvm_name_type(ast_field(a, g_ast_val)) == 0 {
                        if ast_field(b, g_ast_val) >= 0 {
                            if ast_field(b, g_ast_val) < 65536 {
                                mut r = ast_field(a, g_ast_val)
                                if var_lookup(r) < 0 {
                                    if glob_lookup(r) < 0 { mut r = 0 }
                                }
                                if r != 0 { mut g_kv_off = ast_field(b, g_ast_val) }
                            }
                        }
                    }
                }
            }
        }
    }
}

// The index expression idx of a vector load or store at depth d: the name
// of a variable of a whole number, else of a hidden local that holds it;
// an index v + C that is safe gives v, with C in g_kv_off.  Then, unless
// safe, the checks 0 <= i < s.len and i + lanes <= s.len (the name of the
// length is nn).
fn dfvm_kindex(idx: i64, d: i64, nn: string, lanes: i64, line: i64, safe: i64) (r: string)
{
    let iname: string = 0
    mut iname = 0
    mut g_kv_off = 0
    if safe == 1 {
        mut iname = dfvm_kidx_split(idx)
    }
    if iname == 0 {
    if ast_field(idx, g_ast_kind) == ND_IDENT {
        if dfvm_name_type(ast_field(idx, g_ast_val)) == 0 {
            mut iname = ast_field(idx, g_ast_val)
            if var_lookup(iname) < 0 {
                if glob_lookup(iname) < 0 { mut iname = 0 }
            }
        }
    }
    }
    if iname == 0 {
        mut iname = dfvm_sl_temp("__sl_i", d)
        mut r = dfvm_expr_to(idx, 0)
        mut r = dfvm_assign(iname)
    }
    if safe == 0 {
        mut r = dfvm_kcheck(iname, nn, lanes, line)
    }
    mut r = iname
}

// load(T, s, i), the call nd with the arguments fa, for the vector type
// code t: the address of s[i] and the load of its type.
fn dfvm_vload(nd: i64, fa: i64, t: i64) (r: i64)
{
    let sn: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    let op: string = 0
    let sz: i64 = 0
    let line: i64 = 0
    let iname: string = 0
    mut line = ast_line(nd)
    mut sn = dfvm_arg_node(fa, 1)
    mut c = dfvm_type(sn)
    mut op = 0
    if t == 40 {
        if c == 25 {
            mut op = "load"
            mut sz = 4
        }
        if c == 27 {
            mut op = "load_bf16"
            mut sz = 2
        }
    }
    if t == 41 {
        if c == 21 || c == 22 {
            mut op = "load"
            mut sz = 4
        }
    }
    if t == 43 {
        if c == 17 {
            mut op = "load"
            mut sz = 1
        }
    }
    let k: i64 = 0
    mut k = 0 - 1
    if g_kv_pre == 1 {
        mut k = dfvm_kvl_find(nd)
    }
    if op == 0 {
        mut r = error_at(line, "load(f32x8, s, i) takes a [f32] or a [bf16], load(i32x8, s, i) an [i32] or a [u32], load(i8x32, s, i) an [i8]", 0)
        mut r = dfvm_vsplat_zero(t)
    } else if k >= 0 {
        // checked before the expression (dfvm_vcheck_load)
        mut r = dfvm_push_name(__mem_load(g_kvl + k * 24 + 8))
        mut r = dfvm_push_name(__mem_load(g_kvl + k * 24 + 16))
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(INS_I64_MUL)
        mut r = dfvm_ins(INS_I64_ADD)
        mut r = dfvm_vins(t, op, __mem_load(g_kvlo + k * 8) * sz)
    } else {
        mut d = g_dfvm_sl_depth
        mut g_dfvm_sl_depth = d + 1
        mut r = dfvm_sl_base(sn, d)
        let pn: string = 0
        mut pn = g_sl_p
        mut iname = dfvm_kindex(dfvm_arg_node(fa, 2), d, g_sl_n, vec_lanes(t), line, __byte_load(g_kv_safe, nd))
        mut r = dfvm_push_name(pn)
        mut r = dfvm_push_name(iname)
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(INS_I64_MUL)
        mut r = dfvm_ins(INS_I64_ADD)
        mut r = dfvm_vins(t, op, g_kv_off * sz)
        mut g_dfvm_sl_depth = d
    }
    mut r = 0
}

// store(s, i, v) with the arguments fa: v into s[i] .. of a [f32], an
// [i32] or a [u32].
fn dfvm_vstore(fa: i64) (r: i64)
{
    let sn: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    let t: i64 = 0
    let sz: i64 = 0
    let line: i64 = 0
    let iname: string = 0
    let pn: string = 0
    mut line = ast_line(fa)
    mut sn = dfvm_arg_node(fa, 0)
    mut c = dfvm_type(sn)
    mut t = 0
    if c == 25 {
        mut t = 40
        mut sz = 4
    }
    if c == 21 || c == 22 {
        mut t = 41
        mut sz = 4
    }
    if t == 0 {
        mut r = error_at(line, "store(s, i, v) takes a [f32] and an f32x8, or an [i32] or a [u32] and an i32x8", 0)
    } else {
        mut d = g_dfvm_sl_depth
        mut g_dfvm_sl_depth = d + 1
        mut r = dfvm_sl_base(sn, d)
        mut pn = g_sl_p
        mut iname = dfvm_kindex(dfvm_arg_node(fa, 1), d, g_sl_n, 8, line, __byte_load(g_kv_safe, fa))
        let off: i64 = 0
        mut off = g_kv_off * sz
        let st: i64 = 0
        mut st = dfvm_vpre_begin(dfvm_arg_node(fa, 2))
        mut r = dfvm_push_name(pn)
        mut r = dfvm_push_name(iname)
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(INS_I64_MUL)
        mut r = dfvm_ins(INS_I64_ADD)
        mut r = dfvm_vexpr_to(dfvm_arg_node(fa, 2), t)
        mut r = dfvm_vpre_end(st)
        mut r = dfvm_vins(t, "store", off)
        mut g_dfvm_sl_depth = d
    }
    mut r = 0
}

// === Routes in DFVM output ===

// 1 when name is a coroutine of the program.
fn dfvm_is_coro(name: i64) (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    let found: i64 = 0
    mut found = 0
    mut list = g_dfvm_funcs
    while list > 0 {
        mut nd = __mem_load(g_ast_a + list * 8)
        if nd > 0 {
            if my_str_eq(__mem_load(g_ast_val + nd * 8), name) == 1 {
                if __mem_load(g_ast_kind + nd * 8) == ND_CORO {
                    mut found = 1
                }
            }
        }
        mut list = __mem_load(g_ast_b + list * 8)
    }
    mut r = found
}

// push_local and pop_local of a hidden local, which is declared where it
// is used first.
fn dfvm_hl_push(name: string) (r: i64)
{
    let t: i64 = 0
    mut t = dfvm_temp(name)
    mut r = dfvm_ins_slot(INS_PUSH_LOCAL, t, name)
    mut r = 0
}

fn dfvm_hl_pop(name: string) (r: i64)
{
    let t: i64 = 0
    mut t = dfvm_temp(name)
    mut r = dfvm_ins_slot(INS_POP_LOCAL, t, name)
    mut r = 0
}

// 1 when name is the variable of a route arm: a name, and not "_".
fn dfvm_route_var(name: i64) (r: i64)
{
    mut r = 0
    if name != 0 {
        mut r = 1
        if __byte_load(name, 0) == '_' {
            if __byte_load(name, 1) == 0 {
                mut r = 0
            }
        }
    }
}

// route NAME { x if CONDITION => handler, ..., _ => handler } is the
// function NAME(x): it calls the handler of the first arm whose
// condition holds, with x, and returns what the handler returns; 0 when
// no arm fits.  i is the number of the route.  The condition is an
// expression like any other.
fn dfvm_route_body(i: i64) (r: i64)
{
    let base: i64 = 0
    let name: i64 = 0
    let conds: i64 = 0
    let hands: i64 = 0
    let bind: string = 0
    let n: i64 = 0
    let j: i64 = 0
    let cond: i64 = 0
    let h: i64 = 0
    let fnidx: i64 = 0
    let next: i64 = 0
    let av: i64 = 0
    let code: i64 = 0
    mut base = i * 40
    mut name = __mem_load(g_route_state + base + 32)
    mut conds = __mem_load(g_route_state + base + 40)
    mut hands = __mem_load(g_route_state + base + 48)
    mut n = __mem_load(g_route_state + base + 64)
    // The parameter has the name of the first variable an arm names.
    mut bind = 0
    mut j = 0
    while j < n {
        mut av = __mem_load(conds + 512 + j * 8)
        if bind == 0 {
            if dfvm_route_var(av) == 1 {
                mut bind = av
            }
        }
        mut j = j + 1
    }
    if bind == 0 {
        mut bind = "__dfvm_x"
    }
    mut g_var_count = 0
    mut g_dfvm_last = 0
    mut g_dfvm_loop = 0
    mut g_dfvm_in_coro = 0
    mut g_dfvm_match_depth = 0
    mut r = dfvm_update_offset(name)
    mut r = dfvm_func_begin(name)
    mut code = type_code(ck_route_type(i, 0))
    mut g_var_count = dfvm_param_decl(bind + 0, code, 0, "param")
    mut j = 0
    while j < n {
        mut cond = __mem_load(conds + j * 8)
        mut h = __mem_load(hands + j * 8)
        mut fnidx = 0 - 1
        if h != 0 {
            mut fnidx = dfvm_fn_lookup(g_dfvm, h)
        }
        if fnidx < 0 {
            mut r = compile_error("the handler of a route is not a function of the program", h)
        } else {
            mut next = 0
            if cond > 0 {
                // an arm that calls the value by another name gets a
                // local of that name
                mut av = __mem_load(conds + 512 + j * 8)
                if dfvm_route_var(av) == 1 {
                    if my_str_eq(av, bind) == 0 {
                        mut r = dfvm_words_decl(av, code_words(code))
                        mut r = var_type_add(av, code)
                        mut r = dfvm_words_push(bind, 0, code_words(code))
                        mut r = dfvm_words_pop(av, 0, code_words(code))
                    }
                }
                mut r = dfvm_expr(cond)
                mut next = dfvm_br_fwd(INS_BR_IFZ)
            }
            mut r = dfvm_words_push(bind, 0, code_words(code))
            mut r = dfvm_ins_call(fnidx, code_words(code))
            mut r = dfvm_ins(INS_RET)
            if cond > 0 {
                mut r = dfvm_br_here(next)
            }
        }
        mut j = j + 1
    }
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins(INS_RET)
    mut r = dfvm_func_end()
    mut r = 0
}

// === The program in the output ===

fn dfvm_all_funcs(func_list: i64) (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    let prev: i64 = 0
    let curr: i64 = 0
    let next: i64 = 0
    mut prev = 0
    mut curr = func_list
    while curr > 0 {
        mut next = __mem_load(g_ast_b + curr * 8)
        __mem_store(g_ast_b + curr * 8, prev)
        mut prev = curr
        mut curr = next
    }
    mut list = prev
    mut g_dfvm_funcs = prev
    mut r = dfvm_fn_table()
    // Globals.  The assembly text declares each one with its initial value;
    // the bytecode starts with code that stores the non-zero ones (it runs
    // before the BR to main).
    let gi: i64 = 0
    mut gi = 0
    if g_dfvm_text == 1 {
        mut r = da_str(";; DFVM assembly written by the alang compiler (see dfvm/ASSEMBLY.md)")
        mut r = da_ch('\n')
    }
    while gi < g_glob_count {
        let gval: i64 = 0
        mut gval = __mem_load(g_glob_val + gi * 8)
        if g_dfvm_text == 1 {
            mut r = dfvm_global_decl(__mem_load(g_glob_name + gi * 8), gval)
        } else if gval != 0 {
            mut r = dfvm_byte(g_dfvm, INS_PUSH_I64)
            mut r = dfvm_i64(g_dfvm, gval)
            mut r = dfvm_byte(g_dfvm, INS_POP_GLOBAL)
            mut r = dfvm_u16(g_dfvm, gi)
        }
        mut gi = gi + 1
    }
    // Reserve 5 bytes for BR to main (patched after all functions emitted)
    let br_pos: i64 = 0
    mut br_pos = dfvm_pos(g_dfvm)
    if g_dfvm_text == 0 {
        mut r = dfvm_byte(g_dfvm, INS_BR)
        mut r = dfvm_u32(g_dfvm, 0)
    }
    // Pass 1: register all function names (with placeholder offset)
    while list > 0 {
        mut nd = __mem_load(g_ast_a + list * 8)
        if nd > 0 {
            let fname: i64 = 0
            mut fname = __mem_load(g_ast_val + nd * 8)
            mut r = dfvm_fn_add(g_dfvm, fname)
        }
        mut list = __mem_load(g_ast_b + list * 8)
    }
    // The routes are functions too
    let ri: i64 = 0
    mut ri = 0
    while ri < g_route_count {
        mut r = dfvm_fn_add(g_dfvm, __mem_load(g_route_state + ri * 40 + 32))
        mut ri = ri + 1
    }
    // Reset list for pass 2
    mut list = prev
    // Pass 2: emit function bodies
    while list > 0 {
        mut nd = __mem_load(g_ast_a + list * 8)
        if nd > 0 {
            mut r = dfvm_func_body(nd)
        }
        mut list = __mem_load(g_ast_b + list * 8)
    }
    mut ri = 0
    while ri < g_route_count {
        mut r = dfvm_route_body(ri)
        mut ri = ri + 1
    }
    if g_dfvm_text == 1 {
        mut r = dfvm_host_decls()
    }
    // Patch BR to jump to main
    let main_off: i64 = 0
    mut main_off = dfvm_fn_lookup(g_dfvm, "main")
    if main_off >= 0 {
        mut r = dfvm_fn_offset(g_dfvm, main_off)
        mut main_off = r
    }
    if g_dfvm_text == 0 {
        mut r = dfvm_patch_u32(g_dfvm, br_pos + 1, main_off)
        mut r = dfvm_fix_calls()
    }
    mut r = 0
}

// The declarations of the functions that cross the border between the
// program and its host, behind the functions of the program: one line
// ".extern @NAME TYPE ... : TYPE" for every extern fn that the program
// calls, and one line ".export @NAME TYPE ... : TYPE" for every export fn.
// A function without a result has no ": TYPE".
fn dfvm_host_decls() (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    let nm: i64 = 0
    mut list = g_ext_list
    while list > 0 {
        mut nd = __mem_load(g_ast_a + list * 8)
        if nd < g_ast_cap {
            if __byte_load(g_ext_used, nd) == 1 {
                mut nm = __mem_load(g_ast_val + nd * 8)
                // of two declarations of one name the first counts
                if dfvm_ext_node(nm) == nd {
                    mut r = dfvm_host_decl(".extern @", nd)
                }
            }
        }
        mut list = __mem_load(g_ast_b + list * 8)
    }
    if g_exp_count > 0 {
        mut list = g_dfvm_funcs
        while list > 0 {
            mut nd = __mem_load(g_ast_a + list * 8)
            if nd > 0 {
                if nd < g_ast_cap {
                    if __byte_load(g_exp_node, nd) == 1 {
                        mut r = dfvm_host_decl(".export @", nd)
                    }
                }
            }
            mut list = __mem_load(g_ast_b + list * 8)
        }
    }
    mut r = 0
}

// One line of dfvm_host_decls for the function node nd.
fn dfvm_host_decl(word: string, nd: i64) (r: i64)
{
    let p: i64 = 0
    mut r = da_str(word)
    mut r = da_str(__mem_load(g_ast_val + nd * 8))
    mut p = __mem_load(g_ast_a + nd * 8)
    while p > 0 {
        if extract_name(p) > 0 {
            mut r = da_ch(' ')
            mut r = da_str(host_type(extract_type(p)))
        }
        mut p = extract_next(p)
    }
    mut p = __mem_load(g_ast_b + nd * 8)
    if p > 0 {
        if extract_name(p) > 0 {
            mut r = da_str(" : ")
            mut r = da_str(host_type(extract_type(p)))
        }
    }
    mut r = da_ch('\n')
    mut r = 0
}

// The name that the host knows the type ty by: the whole numbers, bool,
// the floats, string and the slices have their own; any other type (a
// struct, an enum, a function value, a channel) is the 64-bit word that
// alang keeps for it.
fn host_type(ty: i64) (r: string)
{
    mut r = "i64"
    if ty >= TY_I8 && ty <= TY_STR { mut r = ty_name(ty) }
    if ty >= 17 && ty <= 27 { mut r = ty_name(ty) }
}

fn dfvm_update_offset(name: string) (r: i64)
{
    let fnidx: i64 = 0
    let fns: i64 = 0
    mut fnidx = dfvm_fn_lookup(g_dfvm, name)
    mut fns = __mem_load(g_dfvm + 72)
    __mem_store(fns + fnidx * 16 + 8, dfvm_pos(g_dfvm))
    mut r = 0
}

fn dfvm_func_body(nd: i64) (r: i64)
{
    let body: i64 = 0
    let name: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let lvc: i64 = 0
    let p: i64 = 0
    let pn: i64 = 0
    let p2: i64 = 0
    let rn: i64 = 0
    mut name = __mem_load(g_ast_val + nd * 8)
    mut params = __mem_load(g_ast_a + nd * 8)
    mut rets = __mem_load(g_ast_b + nd * 8)
    mut body = __mem_load(g_ast_c + nd * 8)
    mut lvc = 0
    mut g_var_count = 0
    mut r = dfvm_update_offset(name)
    let saved_kern: i64 = 0
    mut saved_kern = g_dfvm_kern
    mut g_dfvm_kern = is_kern_node(nd)
    mut g_kfail_n = 0
    let saved_kfn: i64 = 0
    mut saved_kfn = g_kfn
    if g_dfvm_kern == 1 { mut g_kfn = nd }
    if g_dfvm_kern == 1 {
        if g_dfvm_text == 0 {
            mut r = compile_error("a kernel fn is machine code only: write DFVM assembly (no --dfvm), then an object or an executable with the DFVM assembler", name)
        }
    }
    // the place of the function: a function at the top starts with no
    // line in the DFVM assembler, one in another gets back the place of
    // the one around it at its end (see dfvm_line)
    let saved_dfile: i64 = 0
    let saved_dline: i64 = 0
    if g_da_depth == 0 { mut g_da_line = 0 }
    let fstart: i64 = 0
    if nd < g_ast_cap { mut fstart = __mem_load(g_fn_where + nd * 8) }
    if fstart == 0 { mut fstart = ast_start(nd) }
    mut r = dfvm_line(fstart)
    mut saved_dfile = g_da_file
    mut saved_dline = g_da_line
    mut g_da_depth = g_da_depth + 1
    if g_dfvm_kern == 1 {
        mut r = dfvm_kern_begin(name)
    } else if ast_field(nd, g_ast_kind) == ND_CORO {
        mut r = dfvm_coro_begin(name)
    } else {
        mut r = dfvm_func_begin(name)
    }
    mut p = params
    let is_main: i64 = 0
    if g_dfvm_kern == 0 && ast_field(nd, g_ast_kind) == ND_FUNC { mut is_main = my_str_eq(name, "main") }
    if is_main == 1 {
        mut lvc = dfvm_main_params(params)
        mut p = 0
    }
    while p > 0 {
        mut pn = extract_name(p)
        if pn > 0 {
            mut lvc = dfvm_param_decl(pn, type_code(extract_type(p)), lvc, "param")
        }
        mut p = extract_next(p)
    }
    let saved_ret: i64 = 0
    let rc: i64 = 0
    mut saved_ret = g_dfvm_ret_code
    mut g_dfvm_ret_code = 0
    if rets > 0 {
        mut g_dfvm_ret_code = type_code(extract_type(rets))
    }
    mut rc = g_dfvm_ret_code
    if code_is_wide(rc) == 1 {
        if ast_field(nd, g_ast_kind) == ND_CORO {
            mut r = error_at(ast_line(nd), "a coroutine cannot give a slice or a struct as its result; it can yield one (stream<T>)", name)
            mut rc = 0
            mut g_dfvm_ret_code = 0
        }
    }
    mut p2 = rets
    while p2 > 0 {
        mut rn = extract_name(p2)
        if rn > 0 {
            mut lvc = dfvm_param_decl(rn, type_code(extract_type(p2)), lvc, "ret")
        }
        mut p2 = extract_next(p2)
    }
    mut g_var_count = lvc
    if is_main == 1 { mut r = dfvm_main_args(params) }
    if eg_mget(g_ck_taken, nd) == 1 && g_dfvm_kern == 0 { mut r = dfvm_params_cut(params) }
    // Several results (not the ports of a coroutine): they are returned
    // together, with ret2 or retn, and taken with let (a, b) = f(...).
    let saved_multi: i64 = 0
    let saved_rets: i64 = 0
    mut saved_multi = g_dfvm_multi
    mut saved_rets = g_dfvm_rets
    mut g_dfvm_multi = 0
    mut g_dfvm_rets = rets
    if ast_field(nd, g_ast_kind) == ND_FUNC {
        if extract_next(rets) > 0 {
            mut g_dfvm_multi = rets
        }
    }
    // When the function has a result and its last statement is an
    // expression, the value of that expression becomes the result, as in
    // design document 05 (D2) -- but only when the function does not
    // assign its result variable anywhere: a function that sets r keeps
    // it, and a call or store at its end is only a statement
    // (assigns_name).
    let saved_last: i64 = 0
    let saved_last_off: i64 = 0
    let saved_last_name: i64 = 0
    let saved_loop: i64 = 0
    let last_nd: i64 = 0
    let res_name: i64 = 0
    let res_off: i64 = 0
    mut saved_last = g_dfvm_last
    mut saved_last_off = g_dfvm_last_off
    mut saved_last_name = g_dfvm_last_name
    mut saved_loop = g_dfvm_loop
    let saved_match: i64 = 0
    let saved_coro: i64 = 0
    let saved_rgn: i64 = 0
    let saved_lrgn: i64 = 0
    mut saved_match = g_dfvm_match_depth
    mut saved_coro = g_dfvm_in_coro
    mut g_dfvm_match_depth = 0
    mut g_dfvm_last = 0
    mut g_dfvm_loop = 0
    mut g_dfvm_in_coro = 0
    mut saved_rgn = g_dfvm_rgn
    mut saved_lrgn = g_dfvm_loop_rgn
    mut g_dfvm_rgn = 0
    mut g_dfvm_loop_rgn = 0
    if ast_field(nd, g_ast_kind) == ND_CORO {
        mut g_dfvm_in_coro = 1
    }
    if rets > 0 && g_dfvm_multi == 0 {
        if body > 0 {
            mut res_name = extract_name(rets)
            if res_name > 0 {
                mut res_off = var_lookup(res_name)
                mut last_nd = find_last_stmt(body)
                if res_off >= 0 {
                    if last_nd > 0 {
                        if last_nd == ty_at(nd) {
                            mut g_dfvm_last = last_nd
                            mut g_dfvm_last_off = res_off
                            mut g_dfvm_last_name = res_name
                        }
                    }
                }
            }
        }
    }
    // the contracts: requires and the old values before the body, the
    // ensures before every way out
    let saved_ens: i64 = 0
    mut saved_ens = g_dfvm_ens
    mut g_dfvm_ens = 0
    if g_no_contracts == 0 && nd < g_ast_cap { mut g_dfvm_ens = __mem_load(g_fn_contract + nd * 8) }
    mut r = dfvm_contracts(g_dfvm_ens, CONTRACT_REQUIRES)
    mut r = dfvm_contracts(g_dfvm_ens, CONTRACT_OLD)
    // a coroutine whose yields go to the edges of its node
    let saved_yn: i64 = 0
    let saved_yp: i64 = 0
    mut saved_yn = g_dfvm_ynode
    mut saved_yp = g_dfvm_yports
    mut g_dfvm_ynode = 0
    if ast_field(nd, g_ast_kind) == ND_CORO && g_gp_yfn != 0 {
        mut g_dfvm_ynode = eg_mget(g_gp_yfn, nd)
        mut g_dfvm_yports = dfvm_res_count(rets)
    }
    if g_dfvm_ynode > 1 { mut r = dfvm_node_pace() }
    if body > 0 {
        mut r = dfvm_stmt(body)
    }
    mut g_dfvm_ynode = saved_yn
    mut g_dfvm_yports = saved_yp
    if ast_field(nd, g_ast_kind) != ND_CORO { mut r = dfvm_contracts(g_dfvm_ens, CONTRACT_ENSURES) }
    mut g_dfvm_ens = saved_ens
    mut g_dfvm_last = saved_last
    mut g_dfvm_last_off = saved_last_off
    mut g_dfvm_last_name = saved_last_name
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_match_depth = saved_match
    mut g_dfvm_in_coro = saved_coro
    mut g_dfvm_rgn = saved_rgn
    mut g_dfvm_loop_rgn = saved_lrgn
    mut g_dfvm_ret_code = saved_ret
    let fkind: i64 = 0
    mut fkind = ast_field(nd, g_ast_kind)
    if g_dfvm_multi > 0 {
        mut r = dfvm_multi_ret()
    } else {
        mut r = dfvm_retval(rets, code_words(rc))
        if fkind == ND_CORO {
            mut r = dfvm_ins(INS_CORO_RET)
        } else {
            mut r = dfvm_ret(code_words(rc))
        }
    }
    mut g_dfvm_multi = saved_multi
    mut g_dfvm_rets = saved_rets
    if g_dfvm_kern == 1 {
        mut r = dfvm_kfail_blocks()
    }
    mut g_dfvm_kern = saved_kern
    mut g_kfn = saved_kfn
    mut r = dfvm_func_end()
    mut g_da_depth = g_da_depth - 1
    if g_da_depth > 0 {
        mut g_da_file = saved_dfile
        mut g_da_line = saved_dline
    } else {
        mut g_da_line = 0
    }
    mut r = 0
}

// The parameters of main from slot 0 on; returns the next free slot.  The
// entry point passes the count and the vector of the arguments when main
// declares two parameters (dfvm/ASSEMBLY.md).  main declares them as
// main.argc and main.argv when it takes args: [string], a local then, or
// when the program calls os_args().  The main of a graph declares the two
// words under names of its own.
fn dfvm_main_params(params: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0
    if params > 0 && code_is_slice(type_code(extract_type(params))) == 0 {
        mut p = params
        while p > 0 {
            if extract_name(p) > 0 {
                mut r = dfvm_param_decl(extract_name(p), type_code(extract_type(p)), r, "param")
            }
            mut p = extract_next(p)
        }
    } else {
        if params > 0 || g_ck_args == 1 {
            mut r = dfvm_param_decl(str_hash("main.argc"), 0, r, "param")
            mut r = dfvm_param_decl(str_hash("main.argv"), 0, r, "param")
        }
        if params > 0 {
            mut r = dfvm_param_decl(extract_name(params), type_code(extract_type(params)), r, "local")
        }
    }
}

// At the start of main: the vector and the count into the words of args,
// and into the globals of os_args() when the program calls it.
fn dfvm_main_args(params: i64) (r: i64)
{
    let c: string = 0
    let v: string = 0
    let pn: string = 0
    let i: i64 = 0
    mut r = 0
    // the globals whose value is a string literal
    while i < g_glob_nstr {
        mut r = dfvm_ins_str(__mem_load(g_glob_strs + i * 16 + 8))
        mut r = dfvm_assign(__mem_load(g_glob_name + __mem_load(g_glob_strs + i * 16) * 8))
        mut i = i + 1
    }
    mut r = 0
    if params > 0 && code_is_slice(type_code(extract_type(params))) == 0 {
        mut c = extract_name(params)
        if extract_next(params) > 0 { mut v = extract_name(extract_next(params)) }
    } else {
        if params > 0 || g_ck_args == 1 {
            mut c = "main.argc"
            mut v = "main.argv"
        }
        if params > 0 {
            mut pn = extract_name(params)
            mut r = dfvm_push_name(v)
            mut r = dfvm_assign(pn)
            mut r = dfvm_push_name(c)
            mut r = dfvm_assign(sl_len_name(pn))
        }
    }
    if g_ck_args == 1 && v != 0 {
        mut r = dfvm_push_name(c)
        mut r = dfvm_assign("os.argc")
        mut r = dfvm_push_name(v)
        mut r = dfvm_assign("os.argv")
    }
    mut r = 0
}

// The slots of the parameter or result variable name of type code c, one
// for every word, from slot lvc on, declared as kind ("param" or "ret";
// all but the first word of a result are a "local").  Returns the next
// free slot.
fn dfvm_param_decl(name: i64, c: i64, lvc: i64, kind: string) (r: i64)
{
    let hn: string = 0
    let i: i64 = 0
    if code_is_vec(c) == 1 {
        mut r = compile_error("a vector is a local of a kernel fn, not a parameter or a result", name)
        mut c = 0
    }
    while i < code_words(c) {
        mut hn = dfvm_field_slot_name(name, i * 8)
        mut r = dfvm_var_add(hn, lvc + i)
        if i == 0 || my_str_eq(kind, "param") == 1 {
            mut r = dfvm_slot_decl(kind, hn)
        } else {
            mut r = dfvm_slot_decl("local", hn)
        }
        mut i = i + 1
    }
    mut r = var_type_add(name, c)
    mut r = lvc + i
}

// Push the n words of the value that a function returns: those of its
// result variable, or 0 when it declares no result.
fn dfvm_retval(rets: i64, n: i64) (r: i64)
{
    let name: i64 = 0
    if rets > 0 { mut name = extract_name(rets) }
    if name > 0 {
        if var_lookup(name) < 0 { mut name = 0 }
    }
    if name > 0 {
        mut r = dfvm_words_push(name, 0, n)
    } else {
        mut r = dfvm_ins(INS_PUSH_NULL)
        while n > 1 {
            mut r = dfvm_ins_i64(0)
            mut n = n - 1
        }
    }
    mut r = 0
}

// === The output file ===

// Write the assembly text to the output file.
fn write_dfvm_asm(path: string) (r: i64)
{
    let fp: i64 = 0
    let n: i64 = 0
    mut fp = fopen(path, "w")
    // A failed open gives a negative number on Linux and a small positive
    // error number on macOS, where 0 to 2 are the standard streams.
    mut n = 0 - 1
    if fp >= 3 {
        mut n = sys_write(fp, g_da_buf, g_da_pos)
        mut r = fclose(fp)
    }
    if n == g_da_pos {
        mut r = 0
    } else {
        mut r = compile_error("cannot write the output file", path)
        mut r = 1
    }
}

fn write_dfvm(path: string) (r: i64)
{
    let fp: i64 = 0
    let code: i64 = 0
    let pos: i64 = 0
    let i: i64 = 0
    let b: i64 = 0
    let buf: i64 = 0
    let ai: i64 = 0
    let nl: i64 = 0
    let ft_count: i64 = 0
    let ft_buf: i64 = 0
    let fn_name: i64 = 0
    let fn_off: i64 = 0
    let ft_off: i64 = 0
    let sg2: i64 = 0
    mut fp = fopen(path, "w")
    // A failed open gives a negative number on Linux and a small positive
    // error number on macOS, where 0 to 2 are the standard streams.
    if fp < 3 {
        mut r = compile_error("cannot write the output file", path)
        mut r = 1
    } else {
        mut code = __mem_load(g_dfvm)
        mut pos = __mem_load(g_dfvm + 8)
        mut buf = malloc(64)
        let str_off: i64 = 0
        mut str_off = 32 + pos
        let hbuf: i64 = 0
        mut hbuf = malloc(64)
        __mem_store(hbuf, 0x4d564644)
        __mem_store(hbuf + 8, 32)
        __mem_store(hbuf + 16, str_off)
        mut sg2 = g_dfvm
        mut ft_off = 32 + pos + g_dfvm_str_buf_pos
        __mem_store(hbuf + 24, ft_off)
        mut r = sys_write(fp, hbuf, 32)
        mut i = 0
        while i < pos {
            mut b = __byte_load(code, i)
            __byte_store(buf, 0, b)
            mut r = sys_write(fp, buf, 1)
            mut i = i + 1
        }
        if g_dfvm_str_buf_pos > 0 {
            mut i = 0
            while i < g_dfvm_str_buf_pos {
                mut b = __byte_load(g_dfvm_str_buf, i)
                __byte_store(buf, 0, b)
                mut r = sys_write(fp, buf, 1)
                mut i = i + 1
            }
        }
        mut ft_count = __mem_load(sg2 + 80)
        if ft_count > 0 {
            mut ft_buf = __mem_load(sg2 + 72)
            mut i = 0
            while i < ft_count {
                mut fn_name = __mem_load(ft_buf + i * 16)
                mut fn_off = __mem_load(ft_buf + i * 16 + 8)
                mut nl = 0
                while __byte_load(fn_name, nl) != 0 { mut nl = nl + 1 }
                __byte_store(buf, 0, nl)
                mut r = sys_write(fp, buf, 1)
                mut ai = 0
                while ai < nl {
                    mut b = __byte_load(fn_name, ai)
                    __byte_store(buf, 0, b)
                    mut r = sys_write(fp, buf, 1)
                    mut ai = ai + 1
                }
                __byte_store(buf, 0, fn_off & 255)
                __byte_store(buf, 1, (fn_off >> 8) & 255)
                __byte_store(buf, 2, (fn_off >> 16) & 255)
                __byte_store(buf, 3, (fn_off >> 24) & 255)
                mut r = sys_write(fp, buf, 4)
                mut i = i + 1
            }
        }
        mut r = sys_close(fp)
    }
    mut r = 0
}
