// alang self-hosting compiler (selfhost/parser.al): the graph of the program as JSON (--emit-graph).
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === The graph of the program (--emit-graph) ===
//
// parser --emit-graph PROG.al OUT.json writes the graph of the program
// instead of its DFVM assembly (tools/graphview/FORMAT.md describes it,
// tools/graphview draws it): the files read; every function with its
// parameters and results, the globals it reads and writes, and its body
// as the calls it makes in order, inside its loops and branches; the
// channels: where each is made and with what capacity, and which calls
// send to it and receive from it; the coroutines and threads that are
// started and by whom; the graph of the program (its block graph) and the
// routes.  The program is compiled all the same, and an error leaves no
// file: a graph is always that of a program that compiles.
//
// A channel is a value like any other, so the compiler follows it: from
// __chan_create to where it is kept (a global, a field, the word +K of a
// block of memory, a local, the result of a function), and from the
// argument of a call to the parameter of the function called (eg_key,
// eg_expand).  A send or a receive whose channel it cannot follow gets a
// channel of its own, without a capacity.
//
// Three passes: eg_a_* collects the calls, the stores and the channels
// made; eg_resolve finds the channels of every send, receive and close;
// eg_b_* writes the JSON.

let g_eg_buf: i64 = 0       // the JSON text
let g_eg_pos: i64 = 0
let g_eg_cap: i64 = 0
let g_eg_first: i64 = 1     // 1: the next item is the first of its array
let g_eg_tlen: i64 = 0      // characters of the text written by eg_text
let g_eg_fns: i64 = 0       // functions, 48 bytes each: +0 the node, +8 the
let g_eg_nfn: i64 = 0       //   name, +16 0 fn, 1 coro, 2 kernel fn, 3
                            //   extern fn, +24 1 for export
let g_eg_fmap: i64 = 0      // maps (eg_mget): the name of a function to
let g_eg_gmap: i64 = 0      //   its number, of a global to its number,
let g_eg_nmap: i64 = 0      //   of a builtin to its kind of step (eg_op);
let g_eg_opmap: i64 = 0     //   by node: its channels, its key
let g_eg_keys: i64 = 0      // places that may keep a channel, 40 bytes
let g_eg_nkey: i64 = 0      //   each: the kind (eg_key_of), two words that
                            //   name it, its channel or -1, its first
                            //   store + 1
let g_eg_ch: i64 = 0        // channels, 56 bytes each: +0 the key, +8 the
let g_eg_nch: i64 = 0       //   capacity (a node) or 0, +16 the function
                            //   that makes it or -1, +24 its line, +32
                            //   the node of __chan_create or 0, +40 the
                            //   edge of the graph or -1, +48 a name or 0
let g_eg_sites: i64 = 0     // calls of the functions of the program, 40
let g_eg_nsite: i64 = 0     //   bytes each: the caller, the function
                            //   called, its arguments, how many of them
                            //   come before the first parameter, the
                            //   next call of the same function + 1 (0
let g_eg_shead: i64 = 0     //   ends); by function its first call + 1
let g_eg_st: i64 = 0        // values stored into globals, fields and
let g_eg_nst: i64 = 0       //   memory, 32 bytes each: the key, the
                            //   value, the function, the next store at
                            //   the same key + 1 (0 ends; the first is
                            //   +32 of the key)
let g_eg_ops: i64 = 0       // sends, receives and closes: the node and
let g_eg_nop: i64 = 0       //   the function, 16 bytes each
let g_eg_cl: i64 = 0        // lists of channels, 16 bytes each: the
let g_eg_ncl: i64 = 1       //   channel and the next (0 ends a list)
let g_eg_stack: i64 = 0     // eg_expand: the keys still to look at, the
let g_eg_nstack: i64 = 0    //   stamp of each key when it was looked at,
let g_eg_seen: i64 = 0      //   and the keys found
let g_eg_stamp: i64 = 0
let g_eg_res: i64 = 0
let g_eg_nres: i64 = 0
let g_eg_depth: i64 = 0     // eg_key: how deep it is looking
let g_eg_dbuf: i64 = 0      // eg_defs: the values given to a variable
let g_eg_dtop: i64 = 0
let g_eg_rd: i64 = 0        // the globals that the function being written
let g_eg_nrd: i64 = 0       //   reads and writes
let g_eg_wr: i64 = 0
let g_eg_nwr: i64 = 0
let g_eg_use: i64 = 0       // the variables that one call uses
let g_eg_nuse: i64 = 0
let g_eg_gfn: i64 = 0       // by function: the graph whose function it
                            //   is, -1 for none, -2 when not looked up

// --- the text ---------------------------------------------------------------

fn eg_ch(c: i64) (r: i64)
{
    let nbuf: i64 = 0
    let i: i64 = 0
    if g_eg_pos >= g_eg_cap {
        mut g_eg_cap = g_eg_cap * 2
        mut nbuf = malloc(g_eg_cap)
        while i < g_eg_pos {
            __mem_store(nbuf + i, __mem_load(g_eg_buf + i))
            mut i = i + 8
        }
        mut g_eg_buf = nbuf
    }
    __byte_store(g_eg_buf, g_eg_pos, c)
    mut g_eg_pos = g_eg_pos + 1
    mut r = 0
}

fn eg_raw(s: string) (r: i64)
{
    let i: i64 = 0
    while __byte_load(s, i) != 0 {
        mut r = eg_ch(__byte_load(s, i))
        mut i = i + 1
    }
    mut r = 0
}

fn eg_hex(d: i64) (r: i64)
{
    if d < 10 {
        mut r = eg_ch(48 + d)
    } else {
        mut r = eg_ch(87 + d)
    }
}

// One byte inside a JSON string: " and \ and the control characters
// escaped.
fn eg_jch(c: i64) (r: i64)
{
    if c == '"' || c == '\\' {
        mut r = eg_ch('\\')
        mut r = eg_ch(c)
    } else if c < ' ' {
        mut r = eg_ch('\\')
        mut r = eg_ch('u')
        mut r = eg_ch('0')
        mut r = eg_ch('0')
        mut r = eg_hex(c >> 4)
        mut r = eg_hex(c & 15)
    } else {
        mut r = eg_ch(c)
    }
    mut r = 0
}

// The string s as a JSON string, null for 0.
fn eg_str(s: string) (r: i64)
{
    let i: i64 = 0
    if s == 0 {
        mut r = eg_raw("null")
    } else {
        mut r = eg_ch('"')
        while __byte_load(s, i) != 0 {
            mut r = eg_jch(__byte_load(s, i))
            mut i = i + 1
        }
        mut r = eg_ch('"')
    }
    mut r = 0
}

// The digits of n, which is not positive (see da_neg_digits).
fn eg_negd(n: i64) (r: i64)
{
    let q: i64 = 0
    mut q = n / 10
    if q != 0 { mut r = eg_negd(q) }
    mut r = eg_ch(48 + q * 10 - n)
}

fn eg_num(v: i64) (r: i64)
{
    if v < 0 {
        mut r = eg_ch('-')
        mut r = eg_negd(v)
    } else {
        mut r = eg_negd(0 - v)
    }
    mut r = 0
}

// ,"name": inside an object
fn eg_field(name: string) (r: i64)
{
    mut r = eg_ch(',')
    mut r = eg_str(name)
    mut r = eg_ch(':')
}

// ,"name":number
fn eg_field_num(name: string, v: i64) (r: i64)
{
    mut r = eg_field(name)
    mut r = eg_num(v)
}

// ,"name":"text"
fn eg_field_str(name: string, s: string) (r: i64)
{
    mut r = eg_field(name)
    mut r = eg_str(s)
}

// The comma before an item of an array, unless it is the first.
fn eg_item() (r: i64)
{
    if g_eg_first == 0 { mut r = eg_ch(',') }
    mut g_eg_first = 0
    mut r = 0
}

// --- the text of an expression ---------------------------------------------
//
// An expression as a reader would write it, cut after 60 characters:
// conditions of loops and branches, capacities, the numbers of copies.

fn eg_tch(c: i64) (r: i64)
{
    if g_eg_tlen < 60 {
        mut r = eg_jch(c)
    } else if g_eg_tlen == 60 {
        // an ellipsis
        mut r = eg_ch(226)
        mut r = eg_ch(128)
        mut r = eg_ch(166)
    }
    mut g_eg_tlen = g_eg_tlen + 1
    mut r = 0
}

fn eg_ts(s: string) (r: i64)
{
    let i: i64 = 0
    while __byte_load(s, i) != 0 {
        mut r = eg_tch(__byte_load(s, i))
        mut i = i + 1
    }
    mut r = 0
}

fn eg_tnegd(n: i64) (r: i64)
{
    let q: i64 = 0
    mut q = n / 10
    if q != 0 { mut r = eg_tnegd(q) }
    mut r = eg_tch(48 + q * 10 - n)
}

fn eg_tnum(v: i64) (r: i64)
{
    if v < 0 {
        mut r = eg_tch('-')
        mut r = eg_tnegd(v)
    } else {
        mut r = eg_tnegd(0 - v)
    }
    mut r = 0
}

// The operator with the code op (lex_op).
fn eg_top(op: i64) (r: i64)
{
    let w: string = 0
    if op < 256 {
        mut r = eg_tch(op)
    } else {
        mut w = "?"
        if op == OP_EQ { mut w = "==" }
        if op == OP_NE { mut w = "!=" }
        if op == OP_LE { mut w = "<=" }
        if op == OP_GE { mut w = ">=" }
        if op == OP_DOT_DOT { mut w = ".." }
        if op == OP_OR_OR { mut w = "||" }
        if op == OP_AND_AND { mut w = "&&" }
        if op == OP_SHR { mut w = ">>" }
        if op == OP_SHL { mut w = "<<" }
        if op == OP_PIPE { mut w = "|>" }
        mut r = eg_ts(w)
    }
    mut r = 0
}

// An operand of a binary operation, in parentheses when it is one itself.
fn eg_tsub(nd: i64) (r: i64)
{
    if __mem_load(g_ast_kind + nd * 8) == ND_BINOP {
        mut r = eg_tch('(')
        mut r = eg_tx(nd)
        mut r = eg_tch(')')
    } else {
        mut r = eg_tx(nd)
    }
    mut r = 0
}

// The arguments of a call, with commas between them.
fn eg_targs(l: i64) (r: i64)
{
    let first: i64 = 1
    while l > 0 {
        if first == 0 { mut r = eg_ts(", ") }
        mut first = 0
        if __mem_load(g_ast_kind + l * 8) == ND_LIST {
            mut r = eg_tx(__mem_load(g_ast_a + l * 8))
            mut l = __mem_load(g_ast_b + l * 8)
        } else {
            mut r = eg_tx(l)
            mut l = 0
        }
    }
    mut r = 0
}

fn eg_tx(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let i: i64 = 0
    mut r = 0
    if nd > 0 && g_eg_tlen <= 60 {
        mut k = __mem_load(g_ast_kind + nd * 8)
        mut v = __mem_load(g_ast_val + nd * 8)
        mut a = __mem_load(g_ast_a + nd * 8)
        mut b = __mem_load(g_ast_b + nd * 8)
        if k == ND_INT {
            if a == 1 {
                if v == 1 { mut r = eg_ts("true") } else { mut r = eg_ts("false") }
            } else {
                mut r = eg_tnum(v)
            }
        }
        if k == ND_STR {
            mut r = eg_tch('"')
            while __byte_load(v, i) != 0 && i < 24 {
                mut r = eg_tch(__byte_load(v, i))
                mut i = i + 1
            }
            if __byte_load(v, i) != 0 { mut r = eg_ts("...") }
            mut r = eg_tch('"')
        }
        if k == ND_IDENT { mut r = eg_ts(v) }
        if k == ND_CALL {
            mut r = eg_ts(v)
            mut r = eg_tch('(')
            mut r = eg_targs(a)
            mut r = eg_tch(')')
        }
        if k == ND_BINOP {
            mut r = eg_tsub(a)
            mut r = eg_tch(' ')
            mut r = eg_top(v)
            mut r = eg_tch(' ')
            mut r = eg_tsub(b)
        }
        if k == ND_UNOP {
            mut r = eg_top(v)
            mut r = eg_tsub(a)
        }
        if k == ND_FIELD {
            mut r = eg_tx(a)
            mut r = eg_tch('.')
            mut r = eg_ts(v)
        }
        if k == ND_INDEX {
            mut r = eg_tx(a)
            mut r = eg_tch('[')
            mut r = eg_tx(b)
            mut r = eg_tch(']')
        }
        if k == ND_FLOAT { mut r = eg_ts("(float)") }
        if k == ND_CLOSURE { mut r = eg_ts("|...| ...") }
        if k == ND_MAKE_SLICE {
            mut r = eg_ts("make(")
            mut r = eg_tx(a)
            mut r = eg_tch(')')
        }
        if k == ND_SLICE_LIT { mut r = eg_ts("[...]") }
        if k == ND_VIEW { mut r = eg_ts("view(...)") }
        if k == ND_DEREF || k == ND_ADDR {
            if k == ND_DEREF { mut r = eg_tch('*') } else { mut r = eg_tch('&') }
            mut r = eg_tsub(a)
        }
        if k == ND_MAKE || k == ND_SIZE_OF {
            if k == ND_MAKE { mut r = eg_ts("make(") } else { mut r = eg_ts("__size_of(") }
            mut r = eg_ts(ty_name(v))
            mut r = eg_tch(')')
        }
        if k == ND_STRUCT_LIT {
            mut r = eg_ts(v)
            mut r = eg_ts(" { ")
            while a > 0 {
                mut b = ast_field(a, g_ast_a)
                mut r = eg_tx(ast_field(b, g_ast_a))
                mut r = eg_ts(": ")
                mut r = eg_tx(ast_field(b, g_ast_b))
                mut a = ast_field(a, g_ast_b)
                if a > 0 { mut r = eg_ts(", ") }
            }
            mut r = eg_ts(" }")
        }
        if k == ND_HEAP_VALUE || k == ND_CONV || k == ND_HEAP_COPY { mut r = eg_tx(a) }
        if k == ND_TRY {
            mut r = eg_tx(a)
            mut r = eg_tch('?')
        }
        if k == ND_SUBSLICE {
            mut r = eg_tx(a)
            mut r = eg_tch('[')
            mut r = eg_tx(b)
            mut r = eg_ts("..")
            mut r = eg_tx(__mem_load(g_ast_c + nd * 8))
            mut r = eg_tch(']')
        }
    }
    mut r = 0
}

// The expression nd as a JSON string.
fn eg_text(nd: i64) (r: i64)
{
    mut g_eg_tlen = 0
    mut r = eg_ch('"')
    mut r = eg_tx(nd)
    mut r = eg_ch('"')
}

// --- maps -------------------------------------------------------------------
//
// A map of 65536 slots from keys that are not 0 (interned names, numbers
// of nodes) to values.  eg_mget gives -1 for a key that is not there.

fn eg_mnew() (r: i64)
{
    mut r = malloc(1048576)
}

fn eg_mslot(m: i64, k: i64) (r: i64)
{
    let h: i64 = 0
    let w: i64 = 0
    mut h = (k * 31 + (k >> 5) + (k >> 17)) & 65535
    mut w = __mem_load(m + h * 16)
    while w != 0 && w != k {
        mut h = (h + 1) & 65535
        mut w = __mem_load(m + h * 16)
    }
    mut r = h
}

fn eg_mput(m: i64, k: i64, v: i64) (r: i64)
{
    let h: i64 = 0
    mut h = eg_mslot(m, k)
    __mem_store(m + h * 16, k)
    __mem_store(m + h * 16 + 8, v)
    mut r = 0
}

fn eg_mget(m: i64, k: i64) (r: i64)
{
    let h: i64 = 0
    mut h = eg_mslot(m, k)
    mut r = -1
    if __mem_load(m + h * 16) == k { mut r = __mem_load(m + h * 16 + 8) }
}

// --- the functions ------------------------------------------------------------

// The node of the expression number i (from 0) of the list l, or 0.
fn eg_nth(l: i64, i: i64) (r: i64)
{
    mut r = 0
    while l > 0 && i >= 0 {
        if __mem_load(g_ast_kind + l * 8) == ND_LIST {
            if i == 0 { mut r = __mem_load(g_ast_a + l * 8) }
            mut l = __mem_load(g_ast_b + l * 8)
        } else {
            if i == 0 { mut r = l }
            mut l = 0
        }
        mut i = i - 1
    }
}

fn eg_fn_add(nd: i64, kind: i64) (r: i64)
{
    let p: i64 = 0
    mut p = g_eg_fns + g_eg_nfn * 48
    __mem_store(p, nd)
    __mem_store(p + 8, str_hash(__mem_load(g_ast_val + nd * 8)))
    __mem_store(p + 16, kind)
    if nd < g_ast_cap { __mem_store(p + 24, __byte_load(g_exp_node, nd)) }
    mut r = eg_mput(g_eg_fmap, __mem_load(p + 8), g_eg_nfn)
    mut g_eg_nfn = g_eg_nfn + 1
}

// The functions in the order of the source (the lists have the last one
// first), then the extern functions.
fn eg_fns_collect() (r: i64)
{
    let l: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let kind: i64 = 0
    let all: i64 = 0
    let ne: i64 = 0
    mut l = g_func_list
    while l > 0 {
        mut n = n + 1
        mut l = __mem_load(g_ast_b + l * 8)
    }
    mut l = g_ext_list
    while l > 0 {
        mut ne = ne + 1
        mut l = __mem_load(g_ast_b + l * 8)
    }
    mut g_eg_fns = malloc((n + ne + 1) * 48)
    mut g_eg_shead = malloc((n + ne + 1) * 8)
    mut all = malloc(n * 8 + 8)
    mut l = g_func_list
    mut i = n
    while l > 0 {
        mut i = i - 1
        __mem_store(all + i * 8, __mem_load(g_ast_a + l * 8))
        mut l = __mem_load(g_ast_b + l * 8)
    }
    mut i = 0
    while i < n {
        mut nd = __mem_load(all + i * 8)
        mut kind = 0
        if __mem_load(g_ast_kind + nd * 8) == ND_CORO { mut kind = 1 }
        if is_kern_node(nd) == 1 { mut kind = 2 }
        mut r = eg_fn_add(nd, kind)
        mut i = i + 1
    }
    mut l = g_ext_list
    while l > 0 {
        mut r = eg_fn_add(__mem_load(g_ast_a + l * 8), 3)
        mut l = __mem_load(g_ast_b + l * 8)
    }
    mut r = 0
}

// The number of the function named name, or -1.
fn eg_fn_find(name: i64) (r: i64)
{
    mut r = -1
    if name != 0 { mut r = eg_mget(g_eg_fmap, str_hash(name)) }
}

fn eg_fn_node(fi: i64) (r: i64)
{
    mut r = __mem_load(g_eg_fns + fi * 48)
}

fn eg_fn_name(fi: i64) (r: i64)
{
    mut r = __mem_load(g_eg_fns + fi * 48 + 8)
}

fn eg_fn_body(fi: i64) (r: i64)
{
    mut r = 0
    if __mem_load(g_eg_fns + fi * 48 + 16) != 3 { mut r = __mem_load(g_ast_c + eg_fn_node(fi) * 8) }
}

// The place (from 0) of the parameter name of the function fi, or -1.
fn eg_param_index(fi: i64, name: i64) (r: i64)
{
    let l: i64 = 0
    let i: i64 = 0
    mut r = -1
    mut l = __mem_load(g_ast_a + eg_fn_node(fi) * 8)
    while l > 0 {
        if r < 0 {
            if extract_name(l) != 0 {
                if my_str_eq(extract_name(l), name) == 1 { mut r = i }
            }
        }
        mut i = i + 1
        mut l = extract_next(l)
    }
}

// The name of the (first) result of the function fi, or 0.
fn eg_result_name(fi: i64) (r: i64)
{
    mut r = extract_name(__mem_load(g_ast_b + eg_fn_node(fi) * 8))
}

// 1 when the name is a global of the program.
fn eg_is_global(name: i64) (r: i64)
{
    mut r = 0
    if eg_mget(g_eg_gmap, str_hash(name)) >= 0 { mut r = 1 }
}

// The kind of step that a call of the builtin named name is ("send",
// "recv", ...), or 0 for a builtin that the graph does not show.
fn eg_op(name: i64) (r: i64)
{
    mut r = 0
    if __byte_load(name, 0) == '_' && __byte_load(name, 1) == '_' {
        mut r = eg_mget(g_eg_opmap, str_hash(name))
        if r < 0 { mut r = 0 }
    }
}

// Where the capacity nd of a __chan_create is, from the token t0 to the
// one before the current token (parse_primary, with --emit-graph).
fn eg_cap_note(name: i64, nd: i64, t0: i64) (r: i64)
{
    let a: i64 = 0
    mut r = 0
    if my_str_eq(name, "__chan_create") == 1 {
        if g_eg_caps == 0 { mut g_eg_caps = malloc(98304) }
        if g_eg_ncap < 4096 && g_tok_idx > t0 {
            mut a = g_eg_caps + g_eg_ncap * 24
            __mem_store(a, nd)
            mut r = gp_span(a + 8, t0, g_tok_idx - 1)
            mut g_eg_ncap = g_eg_ncap + 1
        }
    }
}

// The kinds of steps of builtins: 1 chan (made), 2 send, 3 recv, 4 close,
// 5 coro (made), 6 spawn (onto a scheduler), 7 run (the scheduler),
// 8 resume, 9 yield, 10 thread, 11 par, 12 wait, 13 wake, 14 io.
fn eg_op_of_id(id: i64) (r: i64)
{
    mut r = 0
    if id == BI_CHAN_CREATE { mut r = 1 }
    if id == BI_CHAN_SEND || id == BI_CHAN_SEND_B { mut r = 2 }
    if id == BI_CHAN_RECV || id == BI_CHAN_RECV_B || id == BI_CHAN_WAIT_RECV { mut r = 3 }
    if id == BI_CHAN_CLOSE { mut r = 4 }
    if id == BI_CORO_CREATE { mut r = 5 }
    if id == BI_SCHED_SPAWN { mut r = 6 }
    if id == BI_SCHED_RUN { mut r = 7 }
    if id == BI_CORO_RESUME { mut r = 8 }
    if id == BI_YIELD_TO { mut r = 9 }
    if id == BI_THREAD_SPAWN { mut r = 10 }
    if id == BI_PAR_FOR { mut r = 11 }
    if id == BI_THREAD_WAIT { mut r = 12 }
    if id == BI_THREAD_WAKE { mut r = 13 }
    if id == BI_IO_WAIT { mut r = 14 }
    if id == BI_IO_WAIT_UNTIL { mut r = 14 }
    if id >= BI_OS_READ && id <= BI_OS_CREATE { mut r = 14 }
    if id == BI_OS_MAP_FILE { mut r = 14 }
    if id >= BI_SOCKET_LISTEN && id <= BI_SOCKET_RECV { mut r = 14 }
}

// The name of the kind of step op in the JSON.
fn eg_op_word(op: i64) (r: string)
{
    mut r = "io"
    if op == 1 { mut r = "chan" }
    if op == 2 { mut r = "send" }
    if op == 3 { mut r = "recv" }
    if op == 4 { mut r = "close" }
    if op == 5 { mut r = "coro" }
    if op == 6 { mut r = "spawn" }
    if op == 7 { mut r = "run" }
    if op == 8 { mut r = "resume" }
    if op == 9 { mut r = "yield" }
    if op == 10 { mut r = "thread" }
    if op == 11 { mut r = "par" }
    if op == 12 { mut r = "wait" }
    if op == 13 { mut r = "wake" }
}

// The number of the route named name, or -1.
fn eg_route_find(name: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    while i < g_route_count && i < 128 {
        if __mem_load(g_route_state + i * 40 + 32) != 0 {
            if my_str_eq(__mem_load(g_route_state + i * 40 + 32), name) == 1 { mut r = i }
        }
        mut i = i + 1
    }
}

// --- where channels are kept --------------------------------------------------
//
// A key is a place that may hold a channel: 1 the global a, 2 the word +a
// of a block of memory, 3 the field named a, 4 the channel made by the
// call node a, 5 the edge a of the graph number b, 6 the parameter b
// of the function a, 7 the result of the function a, 8 the local b of the
// function a.  Names are interned (str_hash), so equal names are equal
// words.

fn eg_key_of(kind: i64, a: i64, b: i64) (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    mut r = -1
    while i < g_eg_nkey {
        mut p = g_eg_keys + i * 40
        if __mem_load(p) == kind && __mem_load(p + 8) == a && __mem_load(p + 16) == b {
            mut r = i
            mut i = g_eg_nkey
        }
        mut i = i + 1
    }
    if r < 0 && g_eg_nkey < 16384 {
        mut p = g_eg_keys + g_eg_nkey * 40
        __mem_store(p, kind)
        __mem_store(p + 8, a)
        __mem_store(p + 16, b)
        __mem_store(p + 24, -1)
        __mem_store(p + 32, 0)
        mut r = g_eg_nkey
        mut g_eg_nkey = g_eg_nkey + 1
    }
}

fn eg_key_kind(key: i64) (r: i64)
{
    mut r = __mem_load(g_eg_keys + key * 40)
}

fn eg_key_a(key: i64) (r: i64)
{
    mut r = __mem_load(g_eg_keys + key * 40 + 8)
}

fn eg_key_b(key: i64) (r: i64)
{
    mut r = __mem_load(g_eg_keys + key * 40 + 16)
}

// One more channel, kept at key.
fn eg_ch_add(key: i64, cap: i64, fi: i64, line: i64, made: i64, edge: i64) (r: i64)
{
    let p: i64 = 0
    mut r = -1
    if g_eg_nch < 8192 {
        mut p = g_eg_ch + g_eg_nch * 56
        __mem_store(p, key)
        __mem_store(p + 8, cap)
        __mem_store(p + 16, fi)
        __mem_store(p + 24, line)
        __mem_store(p + 32, made)
        __mem_store(p + 40, edge)
        __mem_store(p + 48, 0)
        __mem_store(g_eg_keys + key * 40 + 24, g_eg_nch)
        mut r = g_eg_nch
        mut g_eg_nch = g_eg_nch + 1
    }
}

// The channel kept at key: one without a capacity when nothing makes one
// there.
fn eg_chan_of_key(key: i64) (r: i64)
{
    mut r = __mem_load(g_eg_keys + key * 40 + 24)
    if r < 0 { mut r = eg_ch_add(key, 0, -1, 0, 0, -1) }
}

// 1 when the channel at key is made by the program (__chan_create or an
// edge of the graph).
fn eg_key_made(key: i64) (r: i64)
{
    let c: i64 = 0
    mut r = 0
    mut c = __mem_load(g_eg_keys + key * 40 + 24)
    if c >= 0 {
        if __mem_load(g_eg_ch + c * 56 + 32) != 0 { mut r = 1 }
        if __mem_load(g_eg_ch + c * 56 + 40) >= 0 { mut r = 1 }
    }
}

// The key of the word that the address a points to: a variable is +0,
// a + K is +K; -1 for any other address.
fn eg_mem_key(a: i64) (r: i64)
{
    let k: i64 = 0
    let x: i64 = 0
    let y: i64 = 0
    mut r = -1
    if a > 0 {
        mut k = __mem_load(g_ast_kind + a * 8)
        if k == ND_IDENT { mut r = eg_key_of(2, 0, 0) }
        if k == ND_BINOP {
            if __mem_load(g_ast_val + a * 8) == '+' {
                mut x = __mem_load(g_ast_a + a * 8)
                mut y = __mem_load(g_ast_b + a * 8)
                if __mem_load(g_ast_kind + y * 8) == ND_INT {
                    mut r = eg_key_of(2, __mem_load(g_ast_val + y * 8), 0)
                } else if __mem_load(g_ast_kind + x * 8) == ND_INT {
                    mut r = eg_key_of(2, __mem_load(g_ast_val + x * 8), 0)
                }
            }
        }
    }
}

// The values given to the variable v in the statements nd (let v = X and
// mut v = X; also return X when ret is 1), pushed onto g_eg_dbuf; the
// number pushed.
fn eg_defs(nd: i64, v: i64, ret: i64) (r: i64)
{
    let s: i64 = 0
    let one: i64 = 0
    let k: i64 = 0
    let t: i64 = 0
    let c: i64 = 0
    mut r = 0
    mut s = nd
    while s > 0 {
        if __mem_load(g_ast_kind + s * 8) == ND_LIST {
            mut one = __mem_load(g_ast_a + s * 8)
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut one = s
            mut s = 0
        }
        if one > 0 && g_eg_dtop < 65536 {
            mut k = __mem_load(g_ast_kind + one * 8)
            if k == ND_LET {
                if __mem_load(g_ast_b + one * 8) != 0 {
                    if my_str_eq(__mem_load(g_ast_val + one * 8), v) == 1 {
                        __mem_store(g_eg_dbuf + g_eg_dtop * 8, __mem_load(g_ast_b + one * 8))
                        mut g_eg_dtop = g_eg_dtop + 1
                        mut r = r + 1
                    }
                }
            }
            if k == ND_ASSIGN {
                mut t = __mem_load(g_ast_a + one * 8)
                if __mem_load(g_ast_kind + t * 8) == ND_IDENT {
                    if my_str_eq(__mem_load(g_ast_val + t * 8), v) == 1 {
                        __mem_store(g_eg_dbuf + g_eg_dtop * 8, __mem_load(g_ast_b + one * 8))
                        mut g_eg_dtop = g_eg_dtop + 1
                        mut r = r + 1
                    }
                }
            }
            if k == ND_RETURN && ret == 1 {
                if __mem_load(g_ast_a + one * 8) != 0 {
                    __mem_store(g_eg_dbuf + g_eg_dtop * 8, __mem_load(g_ast_a + one * 8))
                    mut g_eg_dtop = g_eg_dtop + 1
                    mut r = r + 1
                }
            }
            if k == ND_IF {
                mut r = r + eg_defs(__mem_load(g_ast_b + one * 8), v, ret)
                mut r = r + eg_defs(__mem_load(g_ast_c + one * 8), v, ret)
            }
            if k == ND_WHILE { mut r = r + eg_defs(__mem_load(g_ast_b + one * 8), v, ret) }
            if k == ND_FOR { mut r = r + eg_defs(__mem_load(g_ast_c + one * 8), v, ret) }
            if k == ND_REGION { mut r = r + eg_defs(__mem_load(g_ast_a + one * 8), v, ret) }
            if k == ND_MATCH {
                mut c = __mem_load(g_ast_b + one * 8)
                while c > 0 {
                    if __mem_load(g_ast_kind + c * 8) == ND_LIST {
                        mut t = __mem_load(g_ast_a + c * 8)
                        mut c = __mem_load(g_ast_b + c * 8)
                    } else {
                        mut t = c
                        mut c = 0
                    }
                    if t > 0 { mut r = r + eg_defs(__mem_load(g_ast_b + t * 8), v, ret) }
                }
            }
        }
    }
}

// The graph whose function (NAME.graph) is the function fi, or -1.
fn eg_graph_of_fn(fi: i64) (r: i64)
{
    let g: i64 = 0
    let name: i64 = 0
    mut r = __mem_load(g_eg_gfn + fi * 8)
    if r == 0 - 2 {
        mut r = 0 - 1
        mut name = eg_fn_name(fi)
        while g < g_gp_graphs {
            if my_str_eq(name, gp_fn_name(__mem_load(g_gp_graph + g * 256))) == 1 { mut r = g }
            mut g = g + 1
        }
        __mem_store(g_eg_gfn + fi * 8, r)
    }
    mut r = r + 0
}

// The key of the place the channel e comes from in the function fi, or -1.
fn eg_key(e: i64, fi: i64) (r: i64)
{
    let gi: i64 = 0
    let en: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    let p: i64 = 0
    let start: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let g: i64 = 0
    mut r = -1
    if e > 0 && g_eg_depth < 8 {
        mut k = __mem_load(g_ast_kind + e * 8)
        mut v = __mem_load(g_ast_val + e * 8)
        if k == ND_IDENT {
            mut p = eg_param_index(fi, v)
            if p >= 0 {
                mut r = eg_key_of(6, fi, p)
            } else if eg_fn_find(v) < 0 {
                // the first value given to the variable that is kept
                // somewhere
                mut g_eg_depth = g_eg_depth + 1
                mut start = g_eg_dtop
                mut n = eg_defs(eg_fn_body(fi), v, 0)
                while i < n && r < 0 {
                    mut r = eg_key(__mem_load(g_eg_dbuf + (start + i) * 8), fi)
                    mut i = i + 1
                }
                mut g_eg_dtop = start
                mut g_eg_depth = g_eg_depth - 1
                if r < 0 {
                    if eg_is_global(v) == 1 {
                        mut r = eg_key_of(1, str_hash(v), 0)
                    } else {
                        mut r = eg_key_of(8, fi, str_hash(v))
                    }
                }
            }
        }
        if k == ND_CALL {
            if eg_op(v) == 1 {
                mut r = eg_mget(g_eg_nmap, e + 262145)
                if r < 0 { mut r = eg_key_of(4, e, 0) }
            } else if my_str_eq(v, "__mem_load") == 1 {
                mut r = eg_mem_key(eg_nth(__mem_load(g_ast_a + e * 8), 0))
            } else if my_str_eq(v, "graph_reads") == 1 || my_str_eq(v, "graph_writes") == 1 {
                // the edge whose number the variable has, in the
                // graph whose function this is: graph.eN, or a
                // parameter of the graph by its name
                mut p = eg_nth(__mem_load(g_ast_a + e * 8), 0)
                mut gi = eg_graph_of_fn(fi)
                if __mem_load(g_ast_kind + p * 8) == ND_IDENT && gi >= 0 {
                    mut en = gp_load(gi)
                    mut en = gp_edge_of_var(__mem_load(g_ast_val + p * 8))
                    if en < 0 {
                        mut en = gp_edge_find(__mem_load(g_ast_val + p * 8))
                        if en >= 0 {
                            if __mem_load(g_gp_edge + en * 48 + 40) != 0 { mut en = 0 - 1 }
                        }
                    }
                    if en >= 0 && en < g_gp_edges { mut r = eg_key_of(5, en, gi) }
                }
            } else {
                mut g = eg_fn_find(v)
                if g >= 0 { mut r = eg_key_of(7, g, 0) }
            }
        }
        if k == ND_FIELD { mut r = eg_key_of(3, str_hash(v), 0) }
    }
}

// --- pass A: calls, stores, channels made -------------------------------------

fn eg_site_add(fi: i64, g: i64, args: i64, skip: i64) (r: i64)
{
    let p: i64 = 0
    if g_eg_nsite < 131072 {
        mut p = g_eg_sites + g_eg_nsite * 40
        __mem_store(p, fi)
        __mem_store(p + 8, g)
        __mem_store(p + 16, args)
        __mem_store(p + 24, skip)
        __mem_store(p + 32, __mem_load(g_eg_shead + g * 8))
        __mem_store(g_eg_shead + g * 8, g_eg_nsite + 1)
        mut g_eg_nsite = g_eg_nsite + 1
    }
    mut r = 0
}

// A value stored at key, when it may be a channel (a name, a call, a
// field).
fn eg_store_add(key: i64, val: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    let p: i64 = 0
    mut k = __mem_load(g_ast_kind + val * 8)
    if key >= 0 && g_eg_nst < 65536 {
        if k == ND_IDENT || k == ND_CALL || k == ND_FIELD {
            mut p = g_eg_st + g_eg_nst * 32
            __mem_store(p, key)
            __mem_store(p + 8, val)
            __mem_store(p + 16, fi)
            __mem_store(p + 24, __mem_load(g_eg_keys + key * 40 + 32))
            __mem_store(g_eg_keys + key * 40 + 32, g_eg_nst + 1)
            mut g_eg_nst = g_eg_nst + 1
        }
    }
    mut r = 0
}

// The key of the variable v that an assignment in the function fi writes,
// when it is not a local: a global or the result.  (let NAME = and mut
// NAME = are the same node, ND_LET.)
fn eg_name_key(v: i64, fi: i64) (r: i64)
{
    mut r = -1
    if eg_param_index(fi, v) < 0 {
        if eg_result_name(fi) != 0 {
            if my_str_eq(eg_result_name(fi), v) == 1 { mut r = eg_key_of(7, fi, 0) }
        }
        if r < 0 {
            if eg_is_global(v) == 1 { mut r = eg_key_of(1, str_hash(v), 0) }
        }
    }
}

// The same for the place t of mut PLACE = (ND_ASSIGN): a field.
fn eg_place_key(t: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    mut r = -1
    mut k = __mem_load(g_ast_kind + t * 8)
    mut v = __mem_load(g_ast_val + t * 8)
    if k == ND_IDENT { mut r = eg_name_key(v, fi) }
    if k == ND_FIELD { mut r = eg_key_of(3, str_hash(v), 0) }
}

fn eg_a_block(nd: i64, fi: i64) (r: i64)
{
    let s: i64 = 0
    let one: i64 = 0
    mut s = nd
    while s > 0 {
        if __mem_load(g_ast_kind + s * 8) == ND_LIST {
            mut one = __mem_load(g_ast_a + s * 8)
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut one = s
            mut s = 0
        }
        if one > 0 { mut r = eg_a_stmt(one, fi) }
    }
    mut r = 0
}

fn eg_a_stmt(s: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let t: i64 = 0
    let home: i64 = 0
    mut k = __mem_load(g_ast_kind + s * 8)
    mut a = __mem_load(g_ast_a + s * 8)
    mut b = __mem_load(g_ast_b + s * 8)
    mut c = __mem_load(g_ast_c + s * 8)
    let done: i64 = 0
    mut r = 0
    if k == ND_LET {
        mut home = eg_name_key(__mem_load(g_ast_val + s * 8), fi)
        if home >= 0 {
            if eg_key_kind(home) == 1 { mut r = eg_store_add(home, b, fi) }
        }
        mut r = eg_a_expr(b, fi, home)
        mut done = 1
    }
    if k == ND_ASSIGN {
        mut home = eg_place_key(a, fi)
        if home >= 0 {
            if eg_key_kind(home) == 1 || eg_key_kind(home) == 3 { mut r = eg_store_add(home, b, fi) }
        }
        mut r = eg_a_expr(a, fi, -1)
        mut r = eg_a_expr(b, fi, home)
        mut done = 1
    }
    if k == ND_IF {
        mut r = eg_a_expr(a, fi, -1)
        mut r = eg_a_block(b, fi)
        mut r = eg_a_block(c, fi)
        mut done = 1
    }
    if k == ND_WHILE {
        mut r = eg_a_expr(a, fi, -1)
        mut r = eg_a_block(b, fi)
        mut done = 1
    }
    if k == ND_FOR {
        mut r = eg_a_expr(a, fi, -1)
        mut r = eg_a_expr(b, fi, -1)
        mut r = eg_a_block(c, fi)
        mut done = 1
    }
    if k == ND_RETURN {
        mut r = eg_a_expr(a, fi, eg_key_of(7, fi, 0))
        mut done = 1
    }
    if k == ND_MATCH {
        mut r = eg_a_expr(a, fi, -1)
        while b > 0 {
            if __mem_load(g_ast_kind + b * 8) == ND_LIST {
                mut t = __mem_load(g_ast_a + b * 8)
                mut b = __mem_load(g_ast_b + b * 8)
            } else {
                mut t = b
                mut b = 0
            }
            if t > 0 { mut r = eg_a_block(__mem_load(g_ast_b + t * 8), fi) }
        }
        mut done = 1
    }
    if k == ND_LIST {
        mut r = eg_a_block(s, fi)
        mut done = 1
    }
    if k == ND_REGION {
        mut r = eg_a_block(a, fi)
        mut done = 1
    }
    if k == ND_FUNC || k == ND_CORO || k == ND_BREAK || k == ND_CONTINUE { mut done = 1 }
    if done == 0 { mut r = eg_a_expr(s, fi, -1) }
    mut r = 0
}

// The expression e of the function fi; home is the key of the place that
// its value goes to, or -1.
fn eg_a_expr(e: i64, fi: i64, home: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let op: i64 = 0
    let g: i64 = 0
    let key: i64 = 0
    let x: i64 = 0
    let l: i64 = 0
    mut r = 0
    if e > 0 {
        mut k = __mem_load(g_ast_kind + e * 8)
        mut v = __mem_load(g_ast_val + e * 8)
        mut a = __mem_load(g_ast_a + e * 8)
        mut b = __mem_load(g_ast_b + e * 8)
        if k == ND_CALL {
            mut op = eg_op(v)
            mut g = eg_fn_find(v)
            if op == 1 {
                mut key = home
                if key < 0 { mut key = eg_key_of(4, e, 0) }
            }
            if op == 1 && key >= 0 {
                if __mem_load(g_eg_keys + key * 40 + 24) < 0 {
                    mut x = eg_ch_add(key, eg_nth(a, 0), fi, ast_num(e), e, -1)
                } else {
                    mut x = __mem_load(g_eg_keys + key * 40 + 24)
                    if __mem_load(g_eg_ch + x * 56 + 32) == 0 {
                        __mem_store(g_eg_ch + x * 56 + 8, eg_nth(a, 0))
                        __mem_store(g_eg_ch + x * 56 + 16, fi)
                        __mem_store(g_eg_ch + x * 56 + 24, ast_num(e))
                        __mem_store(g_eg_ch + x * 56 + 32, e)
                    }
                }
                mut r = eg_mput(g_eg_nmap, e + 262145, key)
            }
            if op == 2 || op == 3 || op == 4 {
                if g_eg_nop < 65536 {
                    __mem_store(g_eg_ops + g_eg_nop * 16, e)
                    __mem_store(g_eg_ops + g_eg_nop * 16 + 8, fi)
                    mut g_eg_nop = g_eg_nop + 1
                }
            }
            if g >= 0 { mut r = eg_site_add(fi, g, a, 0) }
            if op == 5 || op == 10 {
                mut x = eg_nth(a, 0)
                if __mem_load(g_ast_kind + x * 8) == ND_IDENT {
                    mut g = eg_fn_find(__mem_load(g_ast_val + x * 8))
                    if g >= 0 { mut r = eg_site_add(fi, g, a, 1) }
                }
            }
            if my_str_eq(v, "__mem_store") == 1 {
                mut key = eg_mem_key(eg_nth(a, 0))
                mut x = eg_nth(a, 1)
                if key >= 0 && x > 0 { mut r = eg_store_add(key, x, fi) }
                mut r = eg_a_expr(eg_nth(a, 0), fi, -1)
                mut r = eg_a_expr(x, fi, key)
            } else {
                mut l = a
                while l > 0 {
                    if __mem_load(g_ast_kind + l * 8) == ND_LIST {
                        mut r = eg_a_expr(__mem_load(g_ast_a + l * 8), fi, -1)
                        mut l = __mem_load(g_ast_b + l * 8)
                    } else {
                        mut r = eg_a_expr(l, fi, -1)
                        mut l = 0
                    }
                }
            }
        }
        if k == ND_BINOP || k == ND_INDEX || k == ND_VIEW {
            mut r = eg_a_expr(a, fi, -1)
            mut r = eg_a_expr(b, fi, -1)
        }
        if k == ND_UNOP || k == ND_FIELD || k == ND_AWAIT || k == ND_MAKE_SLICE || k == ND_TRY { mut r = eg_a_expr(a, fi, -1) }
        if k == ND_DEREF || k == ND_ADDR || k == ND_HEAP_VALUE { mut r = eg_a_expr(a, fi, -1) }
        if k == ND_STRUCT_LIT {
            mut l = a
            while l > 0 {
                mut r = eg_a_expr(ast_field(ast_field(l, g_ast_a), g_ast_b), fi, -1)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == ND_SLICE_LIT {
            mut l = a
            while l > 0 {
                mut r = eg_a_expr(ast_field(l, g_ast_a), fi, -1)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == ND_SUBSLICE {
            mut r = eg_a_expr(a, fi, -1)
            mut r = eg_a_expr(b, fi, -1)
            mut r = eg_a_expr(__mem_load(g_ast_c + e * 8), fi, -1)
        }
        if k == ND_ASSIGN { mut r = eg_a_stmt(e, fi) }
        if k == ND_CLOSURE { mut r = eg_a_block(b, fi) }
        if k == ND_LET_MULTI { mut r = eg_a_expr(b, fi, -1) }
    }
    mut r = 0
}

// --- the channels of sends and receives -------------------------------------

fn eg_push(key: i64) (r: i64)
{
    mut r = 0
    if key >= 0 && g_eg_nstack < 8192 {
        __mem_store(g_eg_stack + g_eg_nstack * 8, key)
        mut g_eg_nstack = g_eg_nstack + 1
        mut r = 1
    }
}

// Push the keys of the values in g_eg_dbuf from start on (in the
// function fi); the number pushed.
fn eg_push_vals(start: i64, fi: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = start
    while i < g_eg_dtop {
        mut r = r + eg_push(eg_key(__mem_load(g_eg_dbuf + i * 8), fi))
        mut i = i + 1
    }
}

// The places the channel at key may come from, as far as they can be
// followed: the keys of channels that the program makes, and the places
// where the trail ends.  They go to g_eg_res.
fn eg_expand(key: i64) (r: i64)
{
    let k: i64 = 0
    let kind: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let p: i64 = 0
    let fi: i64 = 0
    let start: i64 = 0
    mut g_eg_nres = 0
    mut g_eg_nstack = 0
    mut g_eg_stamp = g_eg_stamp + 1
    mut r = eg_push(key)
    while g_eg_nstack > 0 {
        mut g_eg_nstack = g_eg_nstack - 1
        mut k = __mem_load(g_eg_stack + g_eg_nstack * 8)
        if __mem_load(g_eg_seen + k * 8) != g_eg_stamp {
            __mem_store(g_eg_seen + k * 8, g_eg_stamp)
            mut n = 0
            if eg_key_made(k) == 0 {
                mut kind = eg_key_kind(k)
                if kind == 6 {
                    // the arguments of every call of the function
                    mut i = __mem_load(g_eg_shead + eg_key_a(k) * 8)
                    while i > 0 {
                        mut p = g_eg_sites + (i - 1) * 40
                        mut n = n + eg_push(eg_key(eg_nth(__mem_load(p + 16), eg_key_b(k) + __mem_load(p + 24)), __mem_load(p)))
                        mut i = __mem_load(p + 32)
                    }
                }
                if kind == 7 {
                    // the values of its result
                    mut fi = eg_key_a(k)
                    mut start = g_eg_dtop
                    if eg_result_name(fi) != 0 {
                        mut i = eg_defs(eg_fn_body(fi), eg_result_name(fi), 1)
                    }
                    mut n = n + eg_push_vals(start, fi)
                    mut g_eg_dtop = start
                }
                if kind == 1 || kind == 2 || kind == 3 {
                    // what is stored there
                    mut i = __mem_load(g_eg_keys + k * 40 + 32)
                    while i > 0 {
                        mut p = g_eg_st + (i - 1) * 32
                        mut n = n + eg_push(eg_key(__mem_load(p + 8), __mem_load(p + 16)))
                        mut i = __mem_load(p + 24)
                    }
                }
            }
            if n == 0 && g_eg_nres < 256 {
                __mem_store(g_eg_res + g_eg_nres * 8, k)
                mut g_eg_nres = g_eg_nres + 1
            }
        }
    }
    mut r = 0
}

// The channel c at the head of the list of the node e.
fn eg_cl_add(e: i64, c: i64) (r: i64)
{
    let head: i64 = 0
    let p: i64 = 0
    mut r = 0
    mut head = eg_mget(g_eg_nmap, e + 1)
    if head < 0 { mut head = 0 }
    // once only
    mut p = head
    while p > 0 {
        if __mem_load(g_eg_cl + p * 16) == c { mut r = 1 }
        mut p = __mem_load(g_eg_cl + p * 16 + 8)
    }
    if r == 0 && g_eg_ncl < 65536 {
        __mem_store(g_eg_cl + g_eg_ncl * 16, c)
        __mem_store(g_eg_cl + g_eg_ncl * 16 + 8, head)
        mut r = eg_mput(g_eg_nmap, e + 1, g_eg_ncl)
        mut g_eg_ncl = g_eg_ncl + 1
    }
    mut r = 0
}

fn eg_resolve() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let e: i64 = 0
    let fi: i64 = 0
    mut r = 0
    while i < g_eg_nop {
        mut e = __mem_load(g_eg_ops + i * 16)
        mut fi = __mem_load(g_eg_ops + i * 16 + 8)
        mut r = eg_expand(eg_key(eg_nth(__mem_load(g_ast_a + e * 8), 0), fi))
        mut j = 0
        while j < g_eg_nres {
            mut r = eg_cl_add(e, eg_chan_of_key(__mem_load(g_eg_res + j * 8)))
            mut j = j + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// The function a coroutine handle comes from: e is __coro_create(F, ...)
// or a variable given one in the function fi.  -1 when unknown.
fn eg_coro_of(e: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    let x: i64 = 0
    let start: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    mut r = -1
    if e > 0 && g_eg_depth < 8 {
        mut k = __mem_load(g_ast_kind + e * 8)
        if k == ND_CALL {
            if eg_op(__mem_load(g_ast_val + e * 8)) == 5 {
                mut x = eg_nth(__mem_load(g_ast_a + e * 8), 0)
                if __mem_load(g_ast_kind + x * 8) == ND_IDENT { mut r = eg_fn_find(__mem_load(g_ast_val + x * 8)) }
            }
        }
        if k == ND_IDENT {
            mut g_eg_depth = g_eg_depth + 1
            mut start = g_eg_dtop
            mut n = eg_defs(eg_fn_body(fi), __mem_load(g_ast_val + e * 8), 0)
            while i < n && r < 0 {
                mut r = eg_coro_of(__mem_load(g_eg_dbuf + (start + i) * 8), fi)
                mut i = i + 1
            }
            mut g_eg_dtop = start
            mut g_eg_depth = g_eg_depth - 1
        }
    }
}

// --- pass B: the JSON of a function -------------------------------------------

// The interned name s once in the list at l with *n entries (at most max).
fn eg_once(l: i64, n: i64, s: i64, max: i64) (r: i64)
{
    let i: i64 = 0
    mut r = n
    while i < n {
        if __mem_load(l + i * 8) == s { mut r = -1 }
        mut i = i + 1
    }
    if r >= 0 && n < max {
        __mem_store(l + n * 8, s)
        mut r = n + 1
    } else {
        mut r = n
    }
}

fn eg_names(l: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut r = eg_ch('[')
    while i < n {
        if i > 0 { mut r = eg_ch(',') }
        mut r = eg_str(__mem_load(l + i * 8))
        mut i = i + 1
    }
    mut r = eg_ch(']')
}

// A read of the variable v in the function fi: of a global, or not.
fn eg_b_read(v: i64, fi: i64) (r: i64)
{
    mut r = 0
    if eg_param_index(fi, v) < 0 {
        if eg_is_global(v) == 1 { mut g_eg_nrd = eg_once(g_eg_rd, g_eg_nrd, str_hash(v), 512) }
    }
}

// A write of the variable v in the function fi: of a global, or not.
fn eg_b_write(v: i64, fi: i64) (r: i64)
{
    mut r = 0
    if v != 0 {
        if eg_param_index(fi, v) < 0 {
            if eg_is_global(v) == 1 { mut g_eg_nwr = eg_once(g_eg_wr, g_eg_nwr, str_hash(v), 512) }
        }
    }
}

// The variable at the root of the place t (x, x.f, x[i], x.f[i].g), or 0.
fn eg_root(t: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    while t > 0 {
        mut k = __mem_load(g_ast_kind + t * 8)
        if k == ND_IDENT {
            mut r = __mem_load(g_ast_val + t * 8)
            mut t = 0
        } else if k == ND_FIELD || k == ND_INDEX {
            mut t = __mem_load(g_ast_a + t * 8)
        } else {
            mut t = 0
        }
    }
}

// The variables that the expression e uses, into g_eg_use: those of the
// function fi, not globals or functions.  A call that is a step of its own
// is not looked into.
fn eg_b_uses(e: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let l: i64 = 0
    mut r = 0
    if e > 0 {
        mut k = __mem_load(g_ast_kind + e * 8)
        mut v = __mem_load(g_ast_val + e * 8)
        if k == ND_IDENT {
            if eg_param_index(fi, v) >= 0 {
                mut g_eg_nuse = eg_once(g_eg_use, g_eg_nuse, str_hash(v), 16)
            } else if eg_is_global(v) == 0 && eg_fn_find(v) < 0 {
                mut g_eg_nuse = eg_once(g_eg_use, g_eg_nuse, str_hash(v), 16)
            }
        }
        if k == ND_CALL {
            if eg_fn_find(v) < 0 && eg_op(v) == 0 {
                mut l = __mem_load(g_ast_a + e * 8)
                while l > 0 {
                    if __mem_load(g_ast_kind + l * 8) == ND_LIST {
                        mut r = eg_b_uses(__mem_load(g_ast_a + l * 8), fi)
                        mut l = __mem_load(g_ast_b + l * 8)
                    } else {
                        mut r = eg_b_uses(l, fi)
                        mut l = 0
                    }
                }
            }
        }
        if k == ND_BINOP || k == ND_INDEX || k == ND_VIEW {
            mut r = eg_b_uses(__mem_load(g_ast_a + e * 8), fi)
            mut r = eg_b_uses(__mem_load(g_ast_b + e * 8), fi)
        }
        if k == ND_UNOP || k == ND_FIELD || k == ND_MAKE_SLICE || k == ND_TRY { mut r = eg_b_uses(__mem_load(g_ast_a + e * 8), fi) }
        if k == ND_DEREF || k == ND_ADDR || k == ND_HEAP_VALUE { mut r = eg_b_uses(__mem_load(g_ast_a + e * 8), fi) }
        if k == ND_STRUCT_LIT {
            mut l = __mem_load(g_ast_a + e * 8)
            while l > 0 {
                mut r = eg_b_uses(ast_field(ast_field(l, g_ast_a), g_ast_b), fi)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == ND_SLICE_LIT {
            mut l = __mem_load(g_ast_a + e * 8)
            while l > 0 {
                mut r = eg_b_uses(ast_field(l, g_ast_a), fi)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == ND_SUBSLICE {
            mut r = eg_b_uses(__mem_load(g_ast_a + e * 8), fi)
            mut r = eg_b_uses(__mem_load(g_ast_b + e * 8), fi)
            mut r = eg_b_uses(__mem_load(g_ast_c + e * 8), fi)
        }
    }
    mut r = 0
}

// ,"chan":[...] for the channels of the node e
fn eg_b_chans(e: i64) (r: i64)
{
    let p: i64 = 0
    let first: i64 = 1
    mut p = eg_mget(g_eg_nmap, e + 1)
    mut r = eg_field("chan")
    mut r = eg_ch('[')
    while p > 0 {
        if first == 0 { mut r = eg_ch(',') }
        mut first = 0
        mut r = eg_num(__mem_load(g_eg_cl + p * 16))
        mut p = __mem_load(g_eg_cl + p * 16 + 8)
    }
    mut r = eg_ch(']')
}

// The step of the call e (of a function of the program, a route, or a
// builtin that the graph shows as op), after the steps of its arguments.
// set is the variable that its value goes to, or 0; sched is 1 for a
// coroutine that goes to a scheduler at once.
fn eg_b_step(e: i64, fi: i64, set: i64, op: i64, sched: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let l: i64 = 0
    let x: i64 = 0
    let skip: i64 = 0
    let n: i64 = 0
    let first: i64 = 1
    let key: i64 = 0
    mut v = __mem_load(g_ast_val + e * 8)
    mut a = __mem_load(g_ast_a + e * 8)
    mut r = eg_item()
    if op == 0 {
        mut r = eg_raw("{")
        mut r = eg_str("call")
        mut r = eg_ch(':')
        mut r = eg_str(v)
        if eg_fn_find(v) < 0 { mut r = eg_field_num("route", 1) }
    } else {
        mut r = eg_raw("{")
        mut r = eg_str("op")
        mut r = eg_ch(':')
        mut r = eg_str(eg_op_word(op))
        mut r = eg_field_str("name", v)
    }
    mut r = eg_field_num("line", ast_num(e))
    if set != 0 { mut r = eg_field_str("set", set) }
    if op == 5 || op == 10 || op == 11 {
        mut skip = 1
        mut x = eg_nth(a, 0)
        if __mem_load(g_ast_kind + x * 8) == ND_IDENT {
            if eg_fn_find(__mem_load(g_ast_val + x * 8)) >= 0 {
                mut r = eg_field_str("fn", __mem_load(g_ast_val + x * 8))
            }
        }
        if sched == 1 { mut r = eg_field_num("sched", 1) }
    }
    if op == 6 || op == 8 {
        mut n = 0
        if op == 6 { mut n = 1 }
        mut x = eg_coro_of(eg_nth(a, n), fi)
        if x >= 0 { mut r = eg_field_str("fn", eg_fn_name(x)) }
        mut n = 0
    }
    if op == 9 {
        if eg_nth(a, 0) > 0 {
            mut r = eg_field("port")
            mut r = eg_text(eg_nth(a, 0))
        }
    }
    if op == 2 || op == 3 || op == 4 { mut r = eg_b_chans(e) }
    if op == 1 {
        mut key = eg_mget(g_eg_nmap, e + 262145)
        if key >= 0 {
            mut r = eg_field("chan")
            mut r = eg_ch('[')
            mut r = eg_num(__mem_load(g_eg_keys + key * 40 + 24))
            mut r = eg_ch(']')
        }
        if eg_nth(a, 0) > 0 {
            mut r = eg_field("cap")
            mut r = eg_text(eg_nth(a, 0))
            mut n = 0
            while n < g_eg_ncap {
                if __mem_load(g_eg_caps + n * 24) == eg_nth(a, 0) {
                    mut r = eg_b_place("cap_at", g_eg_caps + n * 24 + 8)
                }
                mut n = n + 1
            }
            mut n = 0
        }
    }
    if op == 12 || op == 13 || op == 14 {
        if eg_nth(a, 0) > 0 {
            mut r = eg_field("on")
            mut r = eg_text(eg_nth(a, 0))
        }
    }
    // the variables used, and the functions given as values
    mut g_eg_nuse = 0
    mut l = a
    mut n = 0
    while l > 0 {
        if __mem_load(g_ast_kind + l * 8) == ND_LIST {
            mut x = __mem_load(g_ast_a + l * 8)
            mut l = __mem_load(g_ast_b + l * 8)
        } else {
            mut x = l
            mut l = 0
        }
        if n >= skip { mut r = eg_b_uses(x, fi) }
        mut n = n + 1
    }
    if g_eg_nuse > 0 {
        mut r = eg_field("use")
        mut r = eg_names(g_eg_use, g_eg_nuse)
    }
    mut l = a
    mut n = 0
    while l > 0 {
        if __mem_load(g_ast_kind + l * 8) == ND_LIST {
            mut x = __mem_load(g_ast_a + l * 8)
            mut l = __mem_load(g_ast_b + l * 8)
        } else {
            mut x = l
            mut l = 0
        }
        if n >= skip && __mem_load(g_ast_kind + x * 8) == ND_IDENT {
            if eg_fn_find(__mem_load(g_ast_val + x * 8)) >= 0 {
                if first == 1 {
                    mut r = eg_field("refs")
                    mut r = eg_ch('[')
                } else {
                    mut r = eg_ch(',')
                }
                mut first = 0
                mut r = eg_str(__mem_load(g_ast_val + x * 8))
            }
        }
        mut n = n + 1
    }
    if first == 0 { mut r = eg_ch(']') }
    mut r = eg_ch('}')
}

// The steps of the arguments in the list l, from the place skip on.
fn eg_b_args(l: i64, fi: i64, skip: i64) (r: i64)
{
    let n: i64 = 0
    let x: i64 = 0
    while l > 0 {
        if __mem_load(g_ast_kind + l * 8) == ND_LIST {
            mut x = __mem_load(g_ast_a + l * 8)
            mut l = __mem_load(g_ast_b + l * 8)
        } else {
            mut x = l
            mut l = 0
        }
        if n >= skip { mut r = eg_b_expr(x, fi, 0) }
        mut n = n + 1
    }
    mut r = 0
}

fn eg_b_call(e: i64, fi: i64, set: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let op: i64 = 0
    let x: i64 = 0
    let done: i64 = 0
    mut v = __mem_load(g_ast_val + e * 8)
    mut a = __mem_load(g_ast_a + e * 8)
    mut op = eg_op(v)
    mut r = 0
    if op == 6 {
        // __sched_spawn(q, __coro_create(f, ...)): one step
        mut x = eg_nth(a, 1)
        if __mem_load(g_ast_kind + x * 8) == ND_CALL {
            if eg_op(__mem_load(g_ast_val + x * 8)) == 5 {
                mut r = eg_b_expr(eg_nth(a, 0), fi, 0)
                mut r = eg_b_args(__mem_load(g_ast_a + x * 8), fi, 1)
                mut r = eg_b_step(x, fi, set, 5, 1)
                mut done = 1
            }
        }
    }
    if done == 0 {
        if op == 5 || op == 10 || op == 11 {
            mut r = eg_b_args(a, fi, 1)
        } else {
            mut r = eg_b_args(a, fi, 0)
        }
        if op != 0 {
            mut r = eg_b_step(e, fi, set, op, 0)
        } else if eg_fn_find(v) >= 0 {
            mut r = eg_b_step(e, fi, set, 0, 0)
        } else if __byte_load(v, 0) != '_' {
            if eg_route_find(v) >= 0 { mut r = eg_b_step(e, fi, set, 0, 0) }
        }
    }
    mut r = 0
}

// The steps of the expression e; set is the variable its value goes to.
fn eg_b_expr(e: i64, fi: i64, set: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let x: i64 = 0
    let l: i64 = 0
    mut r = 0
    if e > 0 {
        mut k = __mem_load(g_ast_kind + e * 8)
        mut a = __mem_load(g_ast_a + e * 8)
        mut b = __mem_load(g_ast_b + e * 8)
        if k == ND_IDENT { mut r = eg_b_read(__mem_load(g_ast_val + e * 8), fi) }
        if k == ND_CALL { mut r = eg_b_call(e, fi, set) }
        if k == ND_BINOP {
            mut r = eg_b_expr(a, fi, set)
            mut r = eg_b_expr(b, fi, set)
        }
        if k == ND_UNOP || k == ND_FIELD || k == ND_MAKE_SLICE || k == ND_TRY { mut r = eg_b_expr(a, fi, set) }
        if k == ND_DEREF || k == ND_ADDR || k == ND_HEAP_VALUE { mut r = eg_b_expr(a, fi, set) }
        if k == ND_STRUCT_LIT {
            mut l = a
            while l > 0 {
                mut r = eg_b_expr(ast_field(ast_field(l, g_ast_a), g_ast_b), fi, set)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == ND_SLICE_LIT {
            mut l = a
            while l > 0 {
                mut r = eg_b_expr(ast_field(l, g_ast_a), fi, set)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == ND_INDEX || k == ND_VIEW {
            mut r = eg_b_expr(a, fi, set)
            mut r = eg_b_expr(b, fi, 0)
        }
        if k == ND_SUBSLICE {
            mut r = eg_b_expr(a, fi, set)
            mut r = eg_b_expr(b, fi, 0)
            mut r = eg_b_expr(__mem_load(g_ast_c + e * 8), fi, 0)
        }
        if k == ND_ASSIGN { mut r = eg_b_stmt(e, fi) }
        if k == ND_LET_MULTI { mut r = eg_b_expr(b, fi, set) }
        if k == ND_AWAIT {
            mut r = eg_b_expr(a, fi, 0)
            mut r = eg_item()
            mut r = eg_raw("{")
            mut r = eg_str("op")
            mut r = eg_raw(":")
            mut r = eg_str("await")
            mut r = eg_field_num("line", ast_num(e))
            if set != 0 { mut r = eg_field_str("set", set) }
            mut x = eg_coro_of(a, fi)
            if x >= 0 { mut r = eg_field_str("fn", eg_fn_name(x)) }
            mut r = eg_ch('}')
        }
        if k == ND_CLOSURE { mut r = eg_b_closure(e, fi) }
    }
    mut r = 0
}

// {"KEY":"TEXT","line":L,"body":[...]} with the steps of the statements
// nd, or nothing at all when they have none.  The steps of pre come first
// in the body (the condition of a loop).
fn eg_b_group(key: string, tx: i64, word: string, line: i64, pre: i64, nd: i64, fi: i64) (r: i64)
{
    let pos: i64 = 0
    let first: i64 = 0
    mut pos = g_eg_pos
    mut first = g_eg_first
    mut r = eg_item()
    mut r = eg_raw("{")
    mut r = eg_str(key)
    mut r = eg_ch(':')
    if word != 0 {
        mut r = eg_str(word)
    } else {
        mut r = eg_text(tx)
    }
    mut r = eg_field_num("line", line)
    mut r = eg_field("body")
    mut r = eg_ch('[')
    mut g_eg_first = 1
    mut r = eg_b_expr(pre, fi, 0)
    mut r = eg_b_block(nd, fi)
    if g_eg_first == 1 {
        // nothing in it
        mut g_eg_pos = pos
        mut g_eg_first = first
    } else {
        mut r = eg_raw("]}")
        mut g_eg_first = 0
    }
    mut r = 0
}

fn eg_b_closure(e: i64, fi: i64) (r: i64)
{
    mut r = eg_b_group("closure", 0, "closure", ast_num(e), 0, __mem_load(g_ast_b + e * 8), fi)
}

// The call NAME(...) on the left of the comparison nd, or 0.
fn eg_call_in(nd: i64, name: string) (r: i64)
{
    let c: i64 = 0
    mut r = 0
    if nd > 0 {
        if __mem_load(g_ast_kind + nd * 8) == ND_BINOP {
            mut c = __mem_load(g_ast_a + nd * 8)
            if __mem_load(g_ast_kind + c * 8) == ND_CALL {
                if my_str_eq(__mem_load(g_ast_val + c * 8), name) == 1 { mut r = c }
            }
        }
    }
}

// For the while s that emit_for_chan made of a loop over a channel: its
// one statement, if __chan_take(CH) == 1 { ... } else { ... }; else 0.
fn eg_for_chan(s: i64) (r: i64)
{
    let c: i64 = 0
    let b: i64 = 0
    mut r = 0
    mut c = __mem_load(g_ast_a + s * 8)
    mut b = __mem_load(g_ast_b + s * 8)
    if __mem_load(g_ast_kind + c * 8) == ND_BINOP && b > 0 {
        if __mem_load(g_ast_kind + __mem_load(g_ast_a + c * 8) * 8) == ND_INT {
            mut b = __mem_load(g_ast_a + b * 8)
            if __mem_load(g_ast_kind + b * 8) == ND_IF {
                if eg_call_in(__mem_load(g_ast_a + b * 8), "__chan_take") != 0 { mut r = b }
            }
        }
    }
}

// A loop.  for v in a..b (a .. b), for v in s, while c; a loop over a
// channel (emit_for_chan) is a while that takes a value or waits for one:
// its steps are the wait and what its body does.
fn eg_b_loop(s: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    let pos: i64 = 0
    let first: i64 = 0
    let c: i64 = 0
    let b: i64 = 0
    let one: i64 = 0
    mut k = __mem_load(g_ast_kind + s * 8)
    mut pos = g_eg_pos
    mut first = g_eg_first
    mut r = eg_item()
    mut r = eg_raw("{")
    mut r = eg_str("loop")
    mut r = eg_ch(':')
    if k == ND_WHILE { mut one = eg_for_chan(s) }
    if one > 0 {
        mut b = eg_call_in(__mem_load(g_ast_a + one * 8), "__chan_take")
        mut g_eg_tlen = 0
        mut r = eg_ch('"')
        mut r = eg_ts("in ")
        mut r = eg_tx(eg_nth(__mem_load(g_ast_a + b * 8), 0))
        mut r = eg_ch('"')
        // the wait: the condition of the if in the other arm
        mut c = __mem_load(g_ast_a + __mem_load(g_ast_c + one * 8) * 8)
        mut c = __mem_load(g_ast_a + c * 8)
        mut b = __mem_load(g_ast_b + one * 8)
        mut k = ND_FOR
    }
    if k == ND_WHILE {
        mut c = __mem_load(g_ast_a + s * 8)
        mut r = eg_text(c)
        mut b = __mem_load(g_ast_b + s * 8)
    }
    if k != ND_WHILE && one == 0 {
        mut g_eg_tlen = 0
        mut r = eg_ch('"')
        mut r = eg_ts(__mem_load(g_ast_val + s * 8))
        mut r = eg_ts(" in ")
        mut r = eg_tx(__mem_load(g_ast_a + s * 8))
        if __mem_load(g_ast_b + s * 8) != 0 {
            mut r = eg_ts("..")
            mut r = eg_tx(__mem_load(g_ast_b + s * 8))
        }
        mut r = eg_ch('"')
        mut c = 0
        mut b = __mem_load(g_ast_c + s * 8)
    }
    if k == ND_WHILE {
        mut r = eg_field_num("line", ast_num(c))
    } else {
        mut r = eg_field_num("line", ast_num(s))
    }
    mut r = eg_field("body")
    mut r = eg_ch('[')
    mut g_eg_first = 1
    mut r = eg_b_expr(c, fi, 0)
    mut r = eg_b_block(b, fi)
    if g_eg_first == 1 {
        mut g_eg_pos = pos
        mut g_eg_first = first
    } else {
        mut r = eg_raw("]}")
        mut g_eg_first = 0
    }
    mut r = 0
}

// An arm of a branch: [steps].  1 when it has any.
fn eg_b_arm(nd: i64, fi: i64) (r: i64)
{
    let first: i64 = 0
    mut first = g_eg_first
    if first == 0 { mut r = eg_ch(',') }
    mut r = eg_ch('[')
    mut g_eg_first = 1
    mut r = eg_b_block(nd, fi)
    mut first = 1 - g_eg_first
    mut r = eg_ch(']')
    mut g_eg_first = 0
    mut r = first
}

// if and match: {"branch":"if"|"match","text":T,"line":L,"arms":[[...],...]
// (,"labels":[...] for match)}, or nothing when no arm has a step.
fn eg_b_branch(s: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    let pos: i64 = 0
    let first: i64 = 0
    let any: i64 = 0
    let c: i64 = 0
    let t: i64 = 0
    let one: i64 = 0
    mut k = __mem_load(g_ast_kind + s * 8)
    mut pos = g_eg_pos
    mut first = g_eg_first
    mut r = eg_item()
    mut r = eg_raw("{")
    mut r = eg_str("branch")
    mut r = eg_ch(':')
    if k == ND_IF { mut r = eg_str("if") } else { mut r = eg_str("match") }
    mut r = eg_field("text")
    mut r = eg_text(__mem_load(g_ast_a + s * 8))
    mut r = eg_field_num("line", ast_num(__mem_load(g_ast_a + s * 8)))
    mut r = eg_field("arms")
    mut r = eg_ch('[')
    mut g_eg_first = 1
    if k == ND_IF {
        mut any = eg_b_arm(__mem_load(g_ast_b + s * 8), fi)
        mut any = any + eg_b_arm(__mem_load(g_ast_c + s * 8), fi)
        mut r = eg_ch(']')
    } else {
        mut c = __mem_load(g_ast_b + s * 8)
        while c > 0 {
            if __mem_load(g_ast_kind + c * 8) == ND_LIST {
                mut t = __mem_load(g_ast_a + c * 8)
                mut c = __mem_load(g_ast_b + c * 8)
            } else {
                mut t = c
                mut c = 0
            }
            if t > 0 { mut any = any + eg_b_arm(__mem_load(g_ast_b + t * 8), fi) }
        }
        mut r = eg_ch(']')
        mut r = eg_field("labels")
        mut r = eg_ch('[')
        mut c = __mem_load(g_ast_b + s * 8)
        mut one = 1
        while c > 0 {
            if __mem_load(g_ast_kind + c * 8) == ND_LIST {
                mut t = __mem_load(g_ast_a + c * 8)
                mut c = __mem_load(g_ast_b + c * 8)
            } else {
                mut t = c
                mut c = 0
            }
            if t > 0 {
                if one == 0 { mut r = eg_ch(',') }
                mut one = 0
                mut r = eg_str(__mem_load(g_ast_val + t * 8))
            }
        }
        mut r = eg_ch(']')
    }
    if any == 0 {
        mut g_eg_pos = pos
        mut g_eg_first = first
    } else {
        mut r = eg_ch('}')
        mut g_eg_first = 0
    }
    mut r = 0
}

fn eg_b_block(nd: i64, fi: i64) (r: i64)
{
    let s: i64 = 0
    let one: i64 = 0
    mut s = nd
    while s > 0 {
        if __mem_load(g_ast_kind + s * 8) == ND_LIST {
            mut one = __mem_load(g_ast_a + s * 8)
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut one = s
            mut s = 0
        }
        if one > 0 { mut r = eg_b_stmt(one, fi) }
    }
    mut r = 0
}

// The assignment to the place t: a write of a global at its root, and the
// steps of its indexes.
fn eg_b_target(t: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    mut r = eg_b_write(eg_root(t), fi)
    while t > 0 {
        mut k = __mem_load(g_ast_kind + t * 8)
        if k == ND_INDEX {
            mut r = eg_b_expr(__mem_load(g_ast_b + t * 8), fi, 0)
            mut t = __mem_load(g_ast_a + t * 8)
        } else if k == ND_FIELD {
            mut t = __mem_load(g_ast_a + t * 8)
        } else {
            mut t = 0
        }
    }
    mut r = 0
}

fn eg_b_stmt(s: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let done: i64 = 0
    mut k = __mem_load(g_ast_kind + s * 8)
    mut a = __mem_load(g_ast_a + s * 8)
    mut b = __mem_load(g_ast_b + s * 8)
    mut r = 0
    if k == ND_LET {
        mut r = eg_b_write(__mem_load(g_ast_val + s * 8), fi)
        mut r = eg_b_expr(b, fi, __mem_load(g_ast_val + s * 8))
        mut done = 1
    }
    if k == ND_ASSIGN {
        mut r = eg_b_target(a, fi)
        mut r = eg_b_expr(b, fi, eg_root(a))
        mut done = 1
    }
    if k == ND_LET_MULTI {
        mut r = eg_b_expr(b, fi, extract_name(a))
        mut done = 1
    }
    if k == ND_IF {
        mut r = eg_b_expr(a, fi, 0)
        mut r = eg_b_branch(s, fi)
        mut done = 1
    }
    if k == ND_MATCH {
        mut r = eg_b_expr(a, fi, 0)
        mut r = eg_b_branch(s, fi)
        mut done = 1
    }
    if k == ND_WHILE {
        mut r = eg_b_loop(s, fi)
        mut done = 1
    }
    if k == ND_FOR {
        mut r = eg_b_expr(a, fi, 0)
        mut r = eg_b_expr(b, fi, 0)
        mut r = eg_b_loop(s, fi)
        mut done = 1
    }
    if k == ND_RETURN {
        mut r = eg_b_expr(a, fi, eg_result_name(fi))
        mut done = 1
    }
    if k == ND_YIELD {
        mut r = eg_b_expr(a, fi, 0)
        mut r = eg_item()
        mut r = eg_raw("{")
        mut r = eg_str("op")
        mut r = eg_raw(":")
        mut r = eg_str("yield")
        mut r = eg_field_num("line", ast_num(s))
        mut r = eg_ch('}')
        mut done = 1
    }
    if k == ND_LIST {
        mut r = eg_b_block(s, fi)
        mut done = 1
    }
    if k == ND_REGION {
        mut r = eg_b_block(a, fi)
        mut done = 1
    }
    if k == ND_BREAK || k == ND_CONTINUE || k == ND_FUNC || k == ND_CORO { mut done = 1 }
    if done == 0 { mut r = eg_b_expr(s, fi, 0) }
    mut r = 0
}

// "name":TYPE of the parameter or result p (a node ND_PARAM)
fn eg_b_param(p: i64) (r: i64)
{
    let t: i64 = 0
    mut r = eg_raw("{")
    mut r = eg_str("name")
    mut r = eg_ch(':')
    mut r = eg_str(__mem_load(g_ast_val + p * 8))
    mut t = __mem_load(g_ast_a + p * 8)
    if t != 0 { mut r = eg_field_str("type", ty_name(t)) }
    mut r = eg_ch('}')
}

fn eg_b_params(l: i64) (r: i64)
{
    let first: i64 = 1
    let p: i64 = 0
    mut r = eg_ch('[')
    while l > 0 {
        mut p = l
        if __mem_load(g_ast_kind + l * 8) == ND_LIST {
            mut p = __mem_load(g_ast_a + l * 8)
            mut l = __mem_load(g_ast_b + l * 8)
        } else {
            mut l = 0
        }
        if p > 0 {
            if __mem_load(g_ast_kind + p * 8) == ND_PARAM {
                if first == 0 { mut r = eg_ch(',') }
                mut first = 0
                mut r = eg_b_param(p)
            }
        }
    }
    mut r = eg_ch(']')
}

// ,"file":F,"line":L of where (file * 2^24 + line)
fn eg_where(w: i64) (r: i64)
{
    mut r = eg_field_num("file", w >> 24)
    mut r = eg_field_num("line", w & 16777215)
}

fn eg_b_fn(fi: i64) (r: i64)
{
    let nd: i64 = 0
    let kind: i64 = 0
    mut nd = eg_fn_node(fi)
    mut kind = __mem_load(g_eg_fns + fi * 48 + 16)
    mut r = eg_item()
    mut r = eg_raw("{")
    mut r = eg_str("name")
    mut r = eg_ch(':')
    mut r = eg_str(__mem_load(g_ast_val + nd * 8))
    if kind == 0 { mut r = eg_field_str("kind", "fn") }
    if kind == 1 { mut r = eg_field_str("kind", "coro") }
    if kind == 2 { mut r = eg_field_str("kind", "kernel") }
    if kind == 3 { mut r = eg_field_str("kind", "extern") }
    if __mem_load(g_eg_fns + fi * 48 + 24) == 1 { mut r = eg_field_num("export", 1) }
    if nd < g_ast_cap { mut r = eg_where(__mem_load(g_fn_where + nd * 8)) }
    if kind != 3 { mut r = eg_field_num("end", ast_num(nd)) }
    mut r = eg_field("params")
    mut r = eg_b_params(__mem_load(g_ast_a + nd * 8))
    mut r = eg_field("results")
    mut r = eg_b_params(__mem_load(g_ast_b + nd * 8))
    mut g_eg_nrd = 0
    mut g_eg_nwr = 0
    if kind != 3 {
        mut r = eg_field("body")
        mut r = eg_ch('[')
        mut g_eg_first = 1
        mut r = eg_b_block(eg_fn_body(fi), fi)
        mut r = eg_ch(']')
    }
    if g_eg_nrd > 0 {
        mut r = eg_field("reads")
        mut r = eg_names(g_eg_rd, g_eg_nrd)
    }
    if g_eg_nwr > 0 {
        mut r = eg_field("writes")
        mut r = eg_names(g_eg_wr, g_eg_nwr)
    }
    mut r = eg_ch('}')
    mut g_eg_first = 0
    mut r = 0
}

// --- the rest of the program --------------------------------------------------

// The name of the channel c, as a JSON string.
fn eg_b_chan_name(c: i64) (r: i64)
{
    let key: i64 = 0
    let kind: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let p: i64 = 0
    let i: i64 = 0
    let made: i64 = 0
    let up: i64 = 0
    mut key = __mem_load(g_eg_ch + c * 56)
    mut kind = eg_key_kind(key)
    mut a = eg_key_a(key)
    mut b = eg_key_b(key)
    mut r = eg_ch('"')
    if kind == 1 { mut r = eg_raw(a) }
    if kind == 2 {
        mut r = eg_ch('+')
        mut r = eg_num(a)
    }
    if kind == 3 {
        mut r = eg_ch('.')
        mut r = eg_raw(a)
    }
    if kind == 4 {
        // made into a local: let NAME = __chan_create(...)
        mut made = __mem_load(g_eg_ch + c * 56 + 32)
        mut up = 0
        mut i = __mem_load(g_eg_ch + c * 56 + 16)
        if i >= 0 { mut up = eg_name_of_made(eg_fn_body(i), made) }
        if up != 0 { mut r = eg_raw(up) } else { mut r = eg_raw("chan") }
    }
    if kind == 5 {
        mut p = gp_load(b)
        mut p = g_gp_edge + a * 48
        if __mem_load(p) != 0 { mut r = eg_raw(__mem_load(p)) }
    }
    if kind == 6 {
        mut p = __mem_load(g_ast_a + eg_fn_node(a) * 8)
        mut r = eg_raw(extract_name(eg_nth_param(p, b)))
    }
    if kind == 7 {
        mut r = eg_raw(eg_fn_name(a))
        mut r = eg_raw("()")
    }
    if kind == 8 { mut r = eg_raw(b) }
    mut r = eg_ch('"')
}

// The list entry of the parameter number i of the list l.
fn eg_nth_param(l: i64, i: i64) (r: i64)
{
    mut r = 0
    while l > 0 && i >= 0 {
        if i == 0 { mut r = l }
        mut l = extract_next(l)
        mut i = i - 1
    }
}

// The name of the variable that the statements nd give the value of the
// call node made (let NAME = made, mut NAME = made), or 0.
fn eg_name_of_made(nd: i64, made: i64) (r: i64)
{
    let s: i64 = 0
    let one: i64 = 0
    let k: i64 = 0
    let t: i64 = 0
    mut r = 0
    mut s = nd
    while s > 0 && r == 0 {
        if __mem_load(g_ast_kind + s * 8) == ND_LIST {
            mut one = __mem_load(g_ast_a + s * 8)
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut one = s
            mut s = 0
        }
        if one > 0 {
            mut k = __mem_load(g_ast_kind + one * 8)
            if k == ND_LET {
                if __mem_load(g_ast_b + one * 8) == made { mut r = __mem_load(g_ast_val + one * 8) }
            }
            if k == ND_ASSIGN {
                mut t = __mem_load(g_ast_a + one * 8)
                if __mem_load(g_ast_b + one * 8) == made && __mem_load(g_ast_kind + t * 8) == ND_IDENT {
                    mut r = __mem_load(g_ast_val + t * 8)
                }
            }
            if k == ND_IF {
                mut r = eg_name_of_made(__mem_load(g_ast_b + one * 8), made)
                if r == 0 { mut r = eg_name_of_made(__mem_load(g_ast_c + one * 8), made) }
            }
            if k == ND_WHILE { mut r = eg_name_of_made(__mem_load(g_ast_b + one * 8), made) }
            if k == ND_FOR { mut r = eg_name_of_made(__mem_load(g_ast_c + one * 8), made) }
            if k == ND_REGION { mut r = eg_name_of_made(__mem_load(g_ast_a + one * 8), made) }
        }
    }
}

// ,"first":["V",...] of the edge e of the open graph, when it holds values
// when the graph starts: first: [...] of its declaration, and the value of
// each delay(V) that writes it.
fn eg_b_first(e: i64) (r: i64)
{
    let l: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let n: i64 = 0
    let way: i64 = 0
    mut r = 0
    while way < 2 {
        if way == 0 {
            mut l = __mem_load(g_gp_efirst + e * 8)
            mut i = g_gp_nodes
        } else {
            mut l = 0
            mut i = 0
        }
        while l > 0 || i < g_gp_nodes {
            if l == 0 {
                mut nd = g_gp_node + i * 96
                if __mem_load(nd + 80) == PART_DELAY && gp_first_edge(nd, 1) == e { mut l = __mem_load(nd + 32) }
                mut i = i + 1
            }
            if l > 0 {
                if n == 0 {
                    mut r = eg_field("first")
                    mut r = eg_ch('[')
                } else {
                    mut r = eg_ch(',')
                }
                mut r = eg_text(__mem_load(g_ast_a + l * 8))
                mut n = n + 1
                mut l = __mem_load(g_ast_b + l * 8)
                if way == 1 { mut l = 0 }
            }
        }
        mut way = way + 1
    }
    if n > 0 { mut r = eg_ch(']') }
}

fn eg_b_chan(c: i64) (r: i64)
{
    let p: i64 = 0
    let kind: i64 = 0
    let fi: i64 = 0
    let e: i64 = 0
    let via: string = 0
    mut p = g_eg_ch + c * 56
    mut kind = eg_key_kind(__mem_load(p))
    mut r = eg_item()
    mut r = eg_raw("{")
    mut r = eg_str("id")
    mut r = eg_ch(':')
    mut r = eg_num(c)
    mut r = eg_field("name")
    mut r = eg_b_chan_name(c)
    mut via = "local"
    if kind == 1 { mut via = "global" }
    if kind == 2 { mut via = "memory" }
    if kind == 3 { mut via = "field" }
    if kind == 5 { mut via = "edge" }
    if kind == 6 { mut via = "param" }
    if kind == 7 { mut via = "result" }
    mut r = eg_field_str("via", via)
    if __mem_load(p + 8) != 0 {
        mut r = eg_field("cap")
        mut r = eg_text(__mem_load(p + 8))
    }
    mut fi = __mem_load(p + 16)
    if fi >= 0 {
        mut r = eg_field_str("fn", eg_fn_name(fi))
        mut r = eg_field_num("file", __mem_load(g_fn_where + eg_fn_node(fi) * 8) >> 24)
        mut r = eg_field_num("line", __mem_load(p + 24))
    }
    mut e = __mem_load(p + 40)
    if e >= 0 {
        mut r = gp_load(eg_key_b(__mem_load(p)))
        mut r = eg_field_str("graph", g_gp_name)
        if __mem_load(g_gp_edge + e * 48 + 40) == 0 { mut r = eg_field_num("param", gp_param_index(__mem_load(g_gp_edge + e * 48))) }
        mut r = eg_field_num("file", g_gp_where >> 24)
        mut r = eg_field_num("line", __mem_load(g_gp_edge + e * 48 + 16))
        if __mem_load(g_gp_edge + e * 48 + 8) != 0 { mut r = eg_field_str("type", ty_name(__mem_load(g_gp_edge + e * 48 + 8))) }
        mut r = eg_b_first(e)
        mut fi = __mem_load(g_gp_efull + e * 8)
        if fi == FULL_DROP_NEW { mut r = eg_field_str("full", "drop_new") }
        if fi == FULL_DROP_OLDEST { mut r = eg_field_str("full", "drop_oldest") }
        if fi == FULL_LATEST { mut r = eg_field_str("full", "latest") }
        mut r = eg_b_edge_at(e)
    }
    mut r = eg_ch('}')
}

// ,"KEY":[FIRST,AFTER]: the place at address a (bytes of its file), unless
// it is left out.
fn eg_b_place(key: string, a: i64) (r: i64)
{
    mut r = 0
    if __mem_load(a + 8) != 0 {
        mut r = eg_field(key)
        mut r = eg_ch('[')
        mut r = eg_num(__mem_load(a))
        mut r = eg_ch(',')
        mut r = eg_num(__mem_load(a + 8))
        mut r = eg_ch(']')
    }
}

// ,"at":{...}: where the edge e of the open graph is: the names of it in
// chains, and for an edge with a name its statement, its name, the type
// in < >, the size in ( ) and the byte after >.  (An edge that is a
// parameter has no statement: its name is at the parameter.)
fn eg_b_edge_at(e: i64) (r: i64)
{
    let a: i64 = 0
    let i: i64 = 0
    let first: i64 = 1
    mut a = g_gp_eat + e * 64
    mut r = eg_field("at")
    mut r = eg_raw("{")
    mut r = eg_str("uses")
    mut r = eg_raw(":[")
    while i < g_gp_nuse {
        if __mem_load(g_gp_use + i * 24) == e {
            if first == 0 { mut r = eg_ch(',') }
            mut first = 0
            mut r = eg_ch('[')
            mut r = eg_num(__mem_load(g_gp_use + i * 24 + 8))
            mut r = eg_ch(',')
            mut r = eg_num(__mem_load(g_gp_use + i * 24 + 16))
            mut r = eg_ch(']')
        }
        mut i = i + 1
    }
    mut r = eg_ch(']')
    if __mem_load(a) >= 0 {
        mut r = eg_field_num("stmt", __mem_load(a))
        mut r = eg_b_place("name", a + 8)
        mut r = eg_b_place("type", a + 24)
        mut r = eg_b_place("size", a + 40)
        mut r = eg_field_num("after", __mem_load(a + 56))
    }
    mut r = eg_ch('}')
}

// ,"at":{...}: where the open graph is: the whole of it, the byte
// after its { and the first byte of its }, and its statements as
// [KIND,FIRST,AFTER].
fn eg_b_graph_at() (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    mut r = eg_field("at")
    mut r = eg_raw("{")
    mut r = eg_str("span")
    mut r = eg_raw(":[")
    mut r = eg_num(__mem_load(g_tok_pos + g_gp_kw * 8))
    mut r = eg_ch(',')
    mut r = eg_num(g_gp_close + 1)
    mut r = eg_ch(']')
    mut r = eg_field_num("open", g_gp_open)
    mut r = eg_field_num("close", g_gp_close)
    mut r = eg_field("stmts")
    mut r = eg_ch('[')
    while i < g_gp_nst {
        if i > 0 { mut r = eg_ch(',') }
        mut k = __mem_load(g_gp_st + i * 24)
        mut r = eg_ch('[')
        if k == 1 { mut r = eg_str("let") }
        if k == 2 { mut r = eg_str("edge") }
        if k == 3 { mut r = eg_str("chain") }
        mut r = eg_ch(',')
        mut r = eg_num(__mem_load(g_gp_st + i * 24 + 8))
        mut r = eg_ch(',')
        mut r = eg_num(__mem_load(g_gp_st + i * 24 + 16))
        mut r = eg_ch(']')
        mut i = i + 1
    }
    mut r = eg_raw("]}")
}

// ,"at":{...}: where the node i of the open graph is: its
// statement, the whole node, and its parts @HOST/, NAME, [COPIES] and
// (ARGUMENTS).
fn eg_b_node_at(i: i64) (r: i64)
{
    let a: i64 = 0
    mut a = g_gp_nat + i * 88
    mut r = eg_field("at")
    mut r = eg_raw("{")
    mut r = eg_str("stmt")
    mut r = eg_ch(':')
    mut r = eg_num(__mem_load(a))
    mut r = eg_b_place("span", a + 8)
    mut r = eg_b_place("host", a + 24)
    mut r = eg_b_place("name", a + 40)
    mut r = eg_b_place("copies", a + 56)
    mut r = eg_b_place("args", a + 72)
    mut r = eg_ch('}')
}

// The ports of a node of the open graph: [channels].
fn eg_b_ports(p: i64) (r: i64)
{
    let first: i64 = 1
    let key: i64 = 0
    mut r = eg_ch('[')
    while p > 0 {
        if first == 0 { mut r = eg_ch(',') }
        mut first = 0
        mut key = eg_key_of(5, __mem_load(g_gp_port + p * 16), g_gp_cur)
        mut r = eg_num(eg_chan_of_key(key))
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    mut r = eg_ch(']')
}

// The place among the parameters of the open graph of the one named name,
// or -1.
fn gp_param_index(name: string) (r: i64)
{
    let p: i64 = 0
    let k: i64 = 0
    mut r = 0 - 1
    mut p = g_gp_params
    while p > 0 {
        if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + p * 8) * 8), name) == 1 {
            if r < 0 { mut r = k }
        }
        mut k = k + 1
        mut p = __mem_load(g_ast_b + p * 8)
    }
}

// ,"params":[...] of the open graph: the name and the type of each, where
// the name is, and for an edge its channel and whether the graph reads it
// ("in") or writes it ("out").
fn eg_b_gparams() (r: i64)
{
    let p: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let k: i64 = 0
    let e: i64 = 0
    mut r = eg_field("params")
    mut r = eg_ch('[')
    mut p = g_gp_params
    while p > 0 {
        mut par = __mem_load(g_ast_a + p * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if k > 0 { mut r = eg_ch(',') }
        mut r = eg_raw("{")
        mut r = eg_str("name")
        mut r = eg_ch(':')
        mut r = eg_str(__mem_load(g_ast_val + par * 8))
        if ty != 0 {
            mut r = eg_field_str("type", ty_name(ty))
            if gp_is_edge(ty) == 1 {
                mut e = gp_edge_find(__mem_load(g_ast_val + par * 8))
                if e >= 0 {
                    mut r = eg_field_num("edge", eg_chan_of_key(eg_key_of(5, e, g_gp_cur)))
                    if __mem_load(g_gp_edge + e * 48 + 32) > 0 {
                        mut r = eg_field_str("way", "in")
                    } else {
                        mut r = eg_field_str("way", "out")
                    }
                }
            }
        }
        if k < g_gp_npat { mut r = eg_b_place("at", g_gp_pat + k * 16) }
        mut r = eg_ch('}')
        mut k = k + 1
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut r = eg_ch(']')
}

// Every graph of the program: its parameters, its edges and its nodes,
// and of a node what it is: a coroutine, a function, a part of the
// library, a route or a graph.
fn eg_b_graphs() (r: i64)
{
    let g: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let f: i64 = 0
    mut g_eg_first = 1
    while g < g_gp_graphs {
        mut r = gp_load(g)
        mut r = eg_item()
        mut r = eg_raw("{")
        mut r = eg_str("name")
        mut r = eg_ch(':')
        mut r = eg_str(g_gp_name)
        if g + 1 == g_gp_main { mut r = eg_field_num("main", 1) }
        mut r = eg_where(g_gp_where)
        if g_gp_params != 0 { mut r = eg_b_gparams() }
        mut r = eg_b_graph_at()
        mut r = eg_field("edges")
        mut r = eg_ch('[')
        mut i = 0
        while i < g_gp_edges {
            if i > 0 { mut r = eg_ch(',') }
            mut r = eg_num(eg_chan_of_key(eg_key_of(5, i, g)))
            mut i = i + 1
        }
        mut r = eg_ch(']')
        mut r = eg_field("nodes")
        mut r = eg_ch('[')
        mut r = gp_fuse_plan()
        mut i = 0
        while i < g_gp_nodes {
            mut nd = g_gp_node + i * 96
            if i > 0 { mut r = eg_ch(',') }
            mut r = eg_raw("{")
            mut r = eg_str("fn")
            mut r = eg_ch(':')
            mut r = eg_str(__mem_load(nd))
            if __mem_load(nd + 80) == PART_PROGRAM_ROUTE {
                mut r = eg_field_str("kind", "route")
            } else if __mem_load(nd + 80) != 0 {
                mut r = eg_field_str("kind", "part")
            } else if __mem_load(nd + 72) != 0 || ((__mem_load(nd + 56) & 2) == 2 && __mem_load(nd + 88) > 0) {
                mut r = eg_field_str("kind", "graph")
            } else {
                mut f = gp_function(__mem_load(nd))
                if __mem_load(g_ast_kind + f * 8) == ND_CORO {
                    mut r = eg_field_str("kind", "coro")
                } else {
                    mut r = eg_field_str("kind", "fn")
                }
            }
            mut r = eg_field_num("line", __mem_load(nd + 16))
            if __mem_load(nd + 8) != 0 { mut r = eg_field_str("host", __mem_load(nd + 8)) }
            if (__mem_load(nd + 56) & 1) == 1 { mut r = eg_field_num("group", 1) }
            if (__mem_load(nd + 56) & 2) == 2 { mut r = eg_field_num("spawn", 1) }
            if __mem_load(nd + 24) != 0 {
                mut r = eg_field("copies")
                mut r = eg_text(__mem_load(nd + 24))
            }
            if __mem_load(g_gp_nopt + i * 64) == ORDER_KEEP { mut r = eg_field_num("ordered", 1) }
            if __mem_load(g_gp_nopt + i * 64) == ORDER_BY {
                mut r = eg_field("by")
                mut r = eg_text(__mem_load(g_ast_a + __mem_load(g_gp_nopt + i * 64 + 8) * 8))
            }
            // a run of functions that runs as one node: the number of its
            // first node
            mut f = i
            while gp_fuse_prev(f) >= 0 { mut f = gp_fuse_prev(f) }
            if f != i || gp_fuse_first(i) == 1 { mut r = eg_field_num("fused", f) }
            mut f = __mem_load(g_gp_nopt + i * 64 + 16)
            if f == FAIL_STOP { mut r = eg_field_str("fail", "stop") }
            if f == FAIL_SKIP { mut r = eg_field_str("fail", "skip") }
            if f == FAIL_RESTART { mut r = eg_field_str("fail", "restart") }
            if f == FAIL_EDGE { mut r = eg_field_str("fail", __mem_load(g_gp_edge + __mem_load(g_gp_nopt + i * 64 + 40) * 48)) }
            // the arguments as written: with state, graph_state() is not
            mut f = __mem_load(nd + 32)
            if __mem_load(g_gp_nopt + i * 64 + 48) == 1 {
                mut r = eg_field_num("state", 1)
                mut f = __mem_load(g_gp_nopt + i * 64 + 56)
            }
            if f != 0 {
                mut r = eg_field("args")
                mut g_eg_tlen = 0
                mut r = eg_ch('"')
                mut r = eg_targs(f)
                mut r = eg_ch('"')
            }
            mut r = eg_field("reads")
            mut r = eg_b_ports(__mem_load(nd + 40))
            mut r = eg_field("writes")
            mut r = eg_b_ports(__mem_load(nd + 48))
            mut r = eg_b_node_at(i)
            mut r = eg_ch('}')
            mut i = i + 1
        }
        mut r = eg_raw("]}")
        mut r = eg_ch('\n')
        mut g = g + 1
    }
    mut r = 0
}

fn eg_b_routes() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    let base: i64 = 0
    let conds: i64 = 0
    let hands: i64 = 0
    mut g_eg_first = 1
    while i < g_route_count && i < 128 {
        mut base = g_route_state + i * 40 + 32
        mut conds = __mem_load(base + 8)
        mut hands = __mem_load(base + 16)
        mut n = __mem_load(base + 32)
        mut r = eg_item()
        mut r = eg_raw("{")
        mut r = eg_str("name")
        mut r = eg_ch(':')
        mut r = eg_str(__mem_load(base))
        mut r = eg_where(__mem_load(g_route_where + i * 8))
        mut r = eg_field("arms")
        mut r = eg_ch('[')
        mut j = 0
        while j < n && j < 64 {
            if j > 0 { mut r = eg_ch(',') }
            mut r = eg_raw("{")
            mut r = eg_str("to")
            mut r = eg_ch(':')
            mut r = eg_str(__mem_load(hands + j * 8))
            if __mem_load(conds + j * 8) != 0 {
                mut r = eg_field("when")
                mut r = eg_text(__mem_load(conds + j * 8))
            }
            mut r = eg_ch('}')
            mut j = j + 1
        }
        mut r = eg_raw("]}")
        mut i = i + 1
    }
    mut r = 0
}

fn eg_b_globals() (r: i64)
{
    let i: i64 = 0
    let name: i64 = 0
    let j: i64 = 0
    let dot: i64 = 0
    mut g_eg_first = 1
    while i < g_glob_count {
        mut name = __mem_load(g_glob_name + i * 8)
        mut dot = 0
        mut j = 0
        while __byte_load(name, j) != 0 {
            if __byte_load(name, j) == '.' { mut dot = 1 }
            mut j = j + 1
        }
        if dot == 0 {
            mut r = eg_item()
            mut r = eg_raw("{")
            mut r = eg_str("name")
            mut r = eg_ch(':')
            mut r = eg_str(name)
            if __mem_load(g_glob_ty + i * 8) != 0 { mut r = eg_field_str("type", ty_name(__mem_load(g_glob_ty + i * 8))) }
            mut r = eg_where(__mem_load(g_glob_where + i * 8))
            mut r = eg_ch('}')
        }
        mut i = i + 1
    }
    mut r = 0
}

// --- all of it ----------------------------------------------------------------

fn eg_init() (r: i64)
{
    let i: i64 = 0
    let op: i64 = 0
    mut g_eg_cap = 1048576
    mut g_eg_buf = malloc(g_eg_cap)
    mut g_eg_pos = 0
    mut g_eg_fmap = eg_mnew()
    mut g_eg_gmap = eg_mnew()
    mut g_eg_nmap = eg_mnew()
    mut g_eg_opmap = eg_mnew()
    mut g_eg_keys = malloc(16384 * 40)
    mut g_eg_ch = malloc(8192 * 56)
    mut g_eg_sites = malloc(131072 * 40)
    mut g_eg_st = malloc(65536 * 32)
    mut g_eg_ops = malloc(65536 * 16)
    mut g_eg_cl = malloc(65536 * 16)
    mut g_eg_stack = malloc(8192 * 8)
    mut g_eg_seen = malloc(16384 * 8)
    mut g_eg_res = malloc(256 * 8)
    mut g_eg_dbuf = malloc(65536 * 8)
    mut g_eg_rd = malloc(512 * 8)
    mut g_eg_wr = malloc(512 * 8)
    mut g_eg_use = malloc(16 * 8)
    // the builtins that are steps, by all their names
    while i < g_bi_count {
        mut op = eg_op_of_id(__mem_load(g_bi_ids + i * 8))
        if op != 0 { mut r = eg_mput(g_eg_opmap, str_hash(__mem_load(g_bi_names + i * 8)), op) }
        mut i = i + 1
    }
    mut i = 0
    while i < g_glob_count {
        mut r = eg_mput(g_eg_gmap, __mem_load(g_glob_name + i * 8), i)
        mut i = i + 1
    }
    mut r = eg_fns_collect()
    mut g_eg_gfn = malloc(g_eg_nfn * 8 + 8)
    mut i = 0
    while i < g_eg_nfn {
        __mem_store(g_eg_gfn + i * 8, 0 - 2)
        mut i = i + 1
    }
    mut r = 0
}

// Build the JSON of the graph in g_eg_buf.
fn eg_build(path: i64) (r: i64)
{
    let i: i64 = 0
    let g: i64 = 0
    mut r = eg_init()
    // the edges of the graphs are the first channels
    while g < g_gp_graphs {
        mut r = gp_load(g)
        mut i = 0
        while i < g_gp_edges {
            mut r = eg_ch_add(eg_key_of(5, i, g), __mem_load(g_gp_edge + i * 48 + 40), -1, __mem_load(g_gp_edge + i * 48 + 16), 0, i)
            mut i = i + 1
        }
        mut g = g + 1
    }
    mut i = 0
    while i < g_eg_nfn {
        mut r = eg_a_block(eg_fn_body(i), i)
        mut i = i + 1
    }
    mut r = eg_resolve()
    mut r = eg_raw("{")
    mut r = eg_str("alang_graph")
    mut r = eg_raw(":2")
    mut r = eg_field_str("program", path)
    mut r = eg_field("files")
    mut r = eg_ch('[')
    mut i = 0
    while i < g_file_n {
        if i > 0 { mut r = eg_ch(',') }
        mut r = eg_str(__mem_load(g_files + i * 8))
        mut i = i + 1
    }
    mut r = eg_ch(']')
    // the files that are texts of the compiler, not files on disk: the
    // prelude, and the main of the tests with --test
    mut r = eg_field("texts")
    mut r = eg_ch('{')
    if g_prelude_file >= 0 {
        mut r = eg_str(__mem_load(g_files + g_prelude_file * 8))
        mut r = eg_ch(':')
        mut r = eg_str(prelude_text())
    }
    if g_test_file >= 0 {
        mut r = eg_ch(',')
        mut r = eg_str(__mem_load(g_files + g_test_file * 8))
        mut r = eg_ch(':')
        mut r = eg_str(test_runner_text())
    }
    if g_fm_file >= 0 {
        mut r = eg_ch(',')
        mut r = eg_str(__mem_load(g_files + g_fm_file * 8))
        mut r = eg_ch(':')
        mut r = eg_str(fm_text())
    }
    mut r = eg_ch('}')
    mut r = eg_raw(",")
    mut r = eg_ch('\n')
    mut r = eg_str("functions")
    mut r = eg_raw(":[")
    mut g_eg_first = 1
    mut i = 0
    while i < g_eg_nfn {
        mut r = eg_b_fn(i)
        mut r = eg_ch('\n')
        mut i = i + 1
    }
    mut r = eg_raw("],")
    mut r = eg_ch('\n')
    mut r = eg_str("globals")
    mut r = eg_raw(":[")
    mut r = eg_b_globals()
    mut r = eg_raw("],")
    mut r = eg_ch('\n')
    mut r = eg_str("graphs")
    mut r = eg_raw(":[")
    mut r = eg_b_graphs()
    mut r = eg_raw("],")
    mut r = eg_ch('\n')
    mut r = eg_str("routes")
    mut r = eg_raw(":[")
    mut r = eg_b_routes()
    mut r = eg_raw("],")
    mut r = eg_ch('\n')
    // last: writing the graphs may have added channels
    mut r = eg_str("channels")
    mut r = eg_raw(":[")
    mut g_eg_first = 1
    mut i = 0
    while i < g_eg_nch {
        mut r = eg_b_chan(i)
        mut r = eg_ch('\n')
        mut i = i + 1
    }
    mut r = eg_raw("]}")
    mut r = eg_ch('\n')
}

// --- what the checks of the compiler found ----------------------------------
//
// After the types are found (the graph itself is written before, from the
// program as it was read): "checks" with the contracts of every function,
// the claims with what the prover says (with --verify or --proofs), the
// functions that the checker of secrets follows with secrets, and the
// graphs that may wait for ever with who would wait for what.

// {"function":F,"kind":K,"file":N,"line":N,"text":T} for the contract c.
fn eg_contract(f: i64, c: i64, what: string) (r: i64)
{
    let v: i64 = 0
    mut v = __mem_load(g_ast_val + c * 8)
    mut r = eg_item()
    mut r = eg_raw("{")
    mut r = eg_str("function")
    mut r = eg_ch(':')
    mut r = eg_str(__mem_load(g_ast_val + f * 8))
    mut r = eg_field_str("kind", what)
    mut r = eg_where(ast_line(c))
    mut r = eg_field("text")
    if v == 7 {
        mut r = eg_str(__mem_load(g_ast_val + __mem_load(g_ast_a + c * 8) * 8))
    } else {
        mut r = eg_text(__mem_load(g_ast_a + c * 8))
    }
    mut r = eg_ch('}')
}

// The word of the contract c (node ND_CONTRACT), 0 for one that is not shown.
fn eg_contract_word(c: i64) (r: string)
{
    let v: i64 = 0
    mut v = __mem_load(g_ast_val + c * 8)
    mut r = 0
    if v == 1 { mut r = "requires" }
    if v == 2 { mut r = "ensures" }
    if v == 3 { mut r = "invariant" }
    if v == 4 { mut r = "assert" }
    if v == 7 { mut r = "secret" }
    if v == 8 { mut r = "decreases" }
}

// The contracts of a list (a function's, or a while's).
fn eg_contract_list(f: i64, c: i64) (r: i64)
{
    mut r = 0
    while c > 0 {
        if eg_contract_word(c) != 0 { mut r = eg_contract(f, c, eg_contract_word(c)) }
        mut c = __mem_load(g_ast_b + c * 8)
    }
}

// The invariants, decreases and asserts in the statements nd of f.
fn eg_contract_walk(f: i64, nd: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    mut r = 0
    if nd > 0 {
        mut k = __mem_load(g_ast_kind + nd * 8)
        if k == ND_LIST {
            mut w = nd
            while w > 0 {
                if __mem_load(g_ast_kind + w * 8) == ND_LIST {
                    mut r = eg_contract_walk(f, __mem_load(g_ast_a + w * 8))
                    mut w = __mem_load(g_ast_b + w * 8)
                } else {
                    mut r = eg_contract_walk(f, w)
                    mut w = 0
                }
            }
        }
        if k == ND_IF {
            mut r = eg_contract_walk(f, __mem_load(g_ast_b + nd * 8))
            mut r = eg_contract_walk(f, __mem_load(g_ast_c + nd * 8))
        }
        if k == ND_WHILE {
            mut r = eg_contract_list(f, __mem_load(g_ast_c + nd * 8))
            mut r = eg_contract_walk(f, __mem_load(g_ast_b + nd * 8))
        }
        if k == ND_FOR { mut r = eg_contract_walk(f, __mem_load(g_ast_c + nd * 8)) }
        if k == ND_REGION { mut r = eg_contract_walk(f, __mem_load(g_ast_a + nd * 8)) }
        if k == ND_MATCH {
            mut w = __mem_load(g_ast_b + nd * 8)
            while w > 0 {
                mut r = eg_contract_walk(f, __mem_load(g_ast_b + __mem_load(g_ast_a + w * 8) * 8))
                mut w = __mem_load(g_ast_b + w * 8)
            }
        }
        if k == ND_CONTRACT && __mem_load(g_ast_val + nd * 8) == 4 { mut r = eg_contract(f, nd, "assert") }
    }
}

// The names of the parameters of f whose bits are set in b (2j and 2j+1).
fn eg_param_names(f: i64, b: i64) (r: i64)
{
    let p: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    mut r = eg_ch('[')
    mut p = __mem_load(g_ast_a + f * 8)
    while p > 0 && j < 31 {
        if ((b >> (j * 2)) & 3) != 0 && extract_name(p) != 0 {
            if n > 0 { mut r = eg_ch(',') }
            mut r = eg_str(extract_name(p))
            mut n = n + 1
        }
        mut j = j + 1
        mut p = extract_next(p)
    }
    mut r = eg_ch(']')
}

fn eg_checks() (r: i64)
{
    let i: i64 = 0
    let f: i64 = 0
    let c: i64 = 0
    let st: i64 = 0
    let b: i64 = 0
    let res: i64 = 0
    let w: i64 = 0
    // the object goes on after "channels": its } and the line end again
    mut g_eg_pos = g_eg_pos - 2
    mut r = eg_raw(",")
    mut r = eg_ch('\n')
    mut r = eg_str("checks")
    mut r = eg_raw(":{")
    mut r = eg_str("contracts")
    mut r = eg_raw(":[")
    mut g_eg_first = 1
    while i < g_eg_nfn {
        mut f = eg_fn_node(i)
        if __mem_load(g_ast_kind + f * 8) == ND_FUNC || __mem_load(g_ast_kind + f * 8) == ND_CORO {
            if f < g_ast_cap { mut r = eg_contract_list(f, __mem_load(g_fn_contract + f * 8)) }
            mut r = eg_contract_walk(f, __mem_load(g_ast_c + f * 8))
        }
        mut i = i + 1
    }
    mut r = eg_raw("]")
    mut r = eg_ch('\n')
    // the claims, when the prover was asked
    mut r = eg_field("claims")
    mut r = eg_ch('[')
    mut g_eg_first = 1
    if g_vc_on == 1 {
        mut i = 0
        while i < g_vc_obs {
            mut r = eg_item()
            mut r = eg_raw("{")
            mut r = eg_str("function")
            mut r = eg_ch(':')
            mut f = __mem_load(g_vc_cf + i * 8)
            if f > 0 {
                mut r = eg_str(__mem_load(g_ast_val + f * 8))
            } else {
                mut r = eg_str("")
            }
            mut r = eg_where(__mem_load(g_vc_cl + i * 8))
            mut r = eg_field_str("what", __mem_load(g_vc_cw + i * 8))
            mut st = __mem_load(g_vc_cs + i * 8)
            if st == 1 { mut r = eg_field_str("answer", "proved") }
            if st == 2 { mut r = eg_field_str("answer", "does not hold") }
            if st != 1 && st != 2 { mut r = eg_field_str("answer", "not proved") }
            if st == 2 && __mem_load(g_vc_cx + i * 8) != 0 {
                if __byte_load(__mem_load(g_vc_cx + i * 8), 0) != 0 { mut r = eg_field_str("values", __mem_load(g_vc_cx + i * 8)) }
            }
            mut r = eg_ch('}')
            mut i = i + 1
        }
    }
    mut r = eg_ch(']')
    mut r = eg_ch('\n')
    // the functions that the checker of secrets follows with secrets
    mut r = eg_field("secrets")
    mut r = eg_ch('[')
    mut g_eg_first = 1
    if g_ct_on == 1 && g_ct_first != 0 {
        mut i = 0
        while i < g_eg_nfn {
            mut f = eg_fn_node(i)
            mut b = 0
            mut res = 0
            mut c = eg_mget(g_ct_first, f) - 1
            while c >= 0 {
                mut b = b | __mem_load(g_ct_ck + c * 8)
                mut res = res | __mem_load(g_ct_cr + c * 8)
                mut c = __mem_load(g_ct_cnext + c * 8)
            }
            if b != 0 || res != 0 {
                mut r = eg_item()
                mut r = eg_raw("{")
                mut r = eg_str("function")
                mut r = eg_ch(':')
                mut r = eg_str(__mem_load(g_ast_val + f * 8))
                mut r = eg_field("params")
                mut r = eg_param_names(f, b)
                if ct_declared(f) != 0 {
                    mut r = eg_field("declared")
                    mut r = eg_param_names(f, ct_declared(f))
                }
                if res != 0 { mut r = eg_field_num("result", 1) }
                mut r = eg_ch('}')
            }
            mut i = i + 1
        }
    }
    mut r = eg_ch(']')
    mut r = eg_ch('\n')
    // the graphs that may wait for ever
    mut r = eg_field("waits")
    mut r = eg_ch('[')
    mut g_eg_first = 1
    mut i = 0
    while i < g_gw_nwait {
        mut w = g_gw_wait + i * 56
        mut r = eg_item()
        mut r = eg_raw("{")
        mut r = eg_str("graph")
        mut r = eg_ch(':')
        mut r = eg_str(__mem_load(w))
        mut r = eg_where(__mem_load(w + 8))
        mut r = eg_field_str("node", __mem_load(w + 16))
        if __mem_load(w + 24) == 1 {
            mut r = eg_field_str("waits", "room")
        } else {
            mut r = eg_field_str("waits", "value")
        }
        if __mem_load(w + 32) != 0 { mut r = eg_field_str("edge", __mem_load(w + 32)) }
        if __mem_load(w + 32) == 0 && __mem_load(w + 40) != 0 { mut r = eg_field_str("from", __mem_load(w + 40)) }
        if __mem_load(w + 32) == 0 && __mem_load(w + 48) != 0 { mut r = eg_field_str("to", __mem_load(w + 48)) }
        mut r = eg_ch('}')
        mut i = i + 1
    }
    mut r = eg_ch(']')
    mut r = eg_ch('\n')
    // whether each graph gives the same output in every run (rp_repeat)
    mut r = eg_field("repeat")
    mut r = eg_ch('[')
    mut g_eg_first = 1
    mut i = 0
    while i < g_gp_graphs {
        mut r = eg_item()
        mut r = eg_raw("{")
        mut r = eg_str("graph")
        mut r = eg_ch(':')
        mut r = eg_str(__mem_load(g_gp_graph + i * 256))
        mut r = eg_field("repeatable")
        if g_rp_res == 0 || __mem_load(g_rp_res + i * 24) == 1 {
            mut r = eg_raw("true")
        } else {
            mut r = eg_raw("false")
            mut r = eg_field_str("why", __mem_load(g_rp_res + i * 24 + 8))
            if __mem_load(g_rp_res + i * 24 + 16) >= 0 { mut r = eg_field_num("node", __mem_load(g_rp_res + i * 24 + 16)) }
        }
        mut r = eg_ch('}')
        mut i = i + 1
    }
    mut r = eg_ch(']')
    mut r = eg_raw("}}")
    mut r = eg_ch('\n')
}

fn eg_write(path: string) (r: i64)
{
    let fp: i64 = 0
    let n: i64 = 0
    mut fp = fopen(path, "w")
    mut n = 0 - 1
    if fp >= 3 {
        mut n = sys_write(fp, g_eg_buf, g_eg_pos)
        mut r = fclose(fp)
    }
    if n == g_eg_pos {
        mut r = 0
    } else {
        mut r = compile_error("cannot write the output file", path)
        mut r = 1
    }
}
