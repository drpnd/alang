// alang self-hosting compiler (selfhost/parser.al): the hosts that a node needs.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Hosts that a node needs ===
//
// A function or an extern fn says behind its results what the host of a
// node that calls it must have:
//
//   extern fn amx_matmul(a: i64, b: i64) (r: i64) needs(mlx)
//   fn mount(dir: string) (r: i64) needs(fuse) { ... }
//   fn tick() (r: i64) needs(linux | freebsd) { ... }
//
// and a node may say more in its brackets, a label that the compiler
// cannot see: save[needs("ssd")].  The words are those of lib/host.al:
// the systems macos, linux, freebsd and web (a page), the processors
// aarch64, x86_64 and wasm, fuse (file systems in user space can be
// mounted), mlx (the program has the functions of MLX: a Mac with Apple
// silicon) and cuda (an NVIDIA GPU for lib/cuda.al: Linux); a label in
// quotes is a word that a daemon has from --has.  A | B is one of them.  The needs are a text of these words, a
// comma between two that must both hold and a bar between alternatives,
// "linux|freebsd,fuse" (parse_needs), the a of a contract
// CONTRACT_NEEDS.
//
// A node needs what its brackets say and what the code of the node needs,
// with the functions that it calls (nd_walk, on the facts of rp_note): a
// call inside an if that asks the host first does not count, so code that
// chooses at run time runs anywhere:
//
//   if host_has("mlx") { ... }                   mlx (lib/host.al)
//   if __target_os() == TARGET_LINUX { ... }     the system, both ways
//   if __target_cpu() == TARGET_X86_64 { ... }   the processor
//
// The checker keeps the words that such ifs say around a call in
// g_nd_guard (nd_guard_then, nd_guard_else), and rp_note gives the call
// that guard.  The function of a graph tells lib/graph.al with
// graph_needs(graph.nI, NEEDS) after graph_node (gp_write_node); the
// text is put into the call after the types are found (nd_after_types),
// "" for a node that needs nothing.  Two needs that no host has at once
// are an error: in one node (macos and linux), and in the nodes of one
// host of a graph.  An extern fn with needs gets the line ".needs @NAME
// NEEDS" behind its ".extern", which tells the assembler what a program
// whose extern fns are linked has (target_has), and a program without a
// graph ".needs @main NEEDS", which the assembler compares with its
// target and a daemon with what it has.
//
// Files, sockets and processes stay on the machine that starts the graph
// (the host here): a node whose code opens a file, a socket or a process,
// mounts, or uses the store (nd_local_name), and a source or a sink of the
// library at another place than stdout, needs the word here, which only
// that machine has.  The call that makes it so goes with the needs to
// graph_needs, as the third argument ("__os_open in load_rows"), for what
// a daemon says when such a node is on another host; on a group of hosts
// it is an error at once.  Printing is no such call: a daemon passes it on.
//
// __syscall(N, ...) with N a number is a call of one system: a warning,
// unless the function says the system in its needs or the call is inside
// an if of __target_os() (nd_syscall).

const NEED_LABEL = 0        // the kinds of words (nd_word_kind)
const NEED_SYSTEM = 1
const NEED_PROCESSOR = 2
const NEED_FOUND = 3
const NEED_HERE = 4         // here: the machine that starts the graph
const NEED_NONE = -1

let g_nd_fix: i64 = 0       // the calls graph_needs that are written, 32
let g_nd_nfix: i64 = 0      //   bytes each: the graph, the node and the
let g_nd_fix_cap: i64 = 0   //   two strings of the call, the needs and why
                            //   it needs here, which nd_after_types sets
let g_nd_wlast: i64 = 0     // nd_write: the second string of its call
let g_nd_why: string = 0    // nd_walk: the first call that keeps the code
                            //   here, a text ("os_open in load_rows"),
                            //   or 0
let g_nd_user: i64 = 0      // nd_walk: the last function of the program
let g_nd_entry: i64 = 0     //   on the way (not of lib/), and the first
                            //   one of lib/ that the way goes into from
                            //   it, or 0
let g_nd_seen: i64 = 0      // nd_walk: by function, its stamp and how many
let g_nd_stamp: i64 = 0     //   words its guard had
let g_nd_out: string = 0    // nd_walk: the needs found, a text
let g_nd_depth: i64 = 0     // nd_walk: how deep in calls

// The kind of the word w (NEED_SYSTEM, ...); NEED_NONE for a word that is
// none of them.
fn nd_word_kind(w: string) (r: i64)
{
    mut r = NEED_NONE
    if my_str_eq(w, "macos") + my_str_eq(w, "linux") + my_str_eq(w, "freebsd") + my_str_eq(w, "web") > 0 { mut r = NEED_SYSTEM }
    if my_str_eq(w, "aarch64") + my_str_eq(w, "x86_64") + my_str_eq(w, "wasm") > 0 { mut r = NEED_PROCESSOR }
    if my_str_eq(w, "fuse") + my_str_eq(w, "mlx") + my_str_eq(w, "cuda") > 0 { mut r = NEED_FOUND }
    if my_str_eq(w, "here") == 1 { mut r = NEED_HERE }
}

// 1 when s is a label: 1 to 32 small letters, digits and . _ -, the first
// a letter or a digit, and no word of the language.
fn nd_label_ok(s: string) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    mut r = 1
    while __byte_load(s, i) != 0 {
        mut c = __byte_load(s, i)
        if (c < 'a' || c > 'z') && (c < '0' || c > '9') {
            if i == 0 || (c != '.' && c != '_' && c != '-') { mut r = 0 }
        }
        mut i = i + 1
    }
    if i == 0 || i > 32 { mut r = 0 }
    if r == 1 && nd_word_kind(s) != NEED_NONE { mut r = 2 }
}

// 1 when the current token is the word needs with ( behind it.
fn nd_is_needs() (r: i64)
{
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "needs") == 1 && tok_is_op(g_tok_idx + 1, '(') == 1 { mut r = 1 }
    }
}

// needs(W, A | B, "label"), the word needs read: the text of the needs,
// "W,A|B,label".
fn parse_needs() (r: string)
{
    let w: string = 0
    let line: i64 = 0
    let e: i64 = 0
    let go: i64 = 1
    let alt: i64 = 0
    let ok: i64 = 0
    mut r = ""
    mut line = cur_line()
    mut e = advance()
    mut e = expect_op('(', "needs is followed by ( and the words of what the host must have")
    while go == 1 {
        mut alt = 1
        while alt == 1 {
            mut ok = 0
            if cur_type() == TK_IDENT {
                mut w = cur_val()
                if nd_word_kind(w) == NEED_NONE {
                    mut e = error_at(line, "needs takes macos, linux, freebsd, web, aarch64, x86_64, wasm, fuse, mlx, cuda, here, or a label in quotes", w)
                }
                mut ok = 1
            } else if cur_type() == TK_STR {
                mut w = cur_val()
                if nd_label_ok(w) == 0 {
                    mut e = error_at(line, "a label of needs has 1 to 32 small letters, digits and . _ -", w)
                } else if nd_label_ok(w) == 2 {
                    mut e = error_at(line, "this is a word of needs, written without quotes", w)
                }
                mut ok = 1
            }
            if ok == 0 {
                mut e = unexpected("needs takes macos, linux, freebsd, web, aarch64, x86_64, wasm, fuse, mlx, cuda, here, or a label in quotes")
                mut alt = 0
                mut go = 0
            } else {
                mut r = str_join(r, w)
                mut e = advance()
                if is_op('|') == 1 {
                    mut e = advance()
                    mut r = str_join(r, "|")
                } else {
                    mut alt = 0
                }
            }
        }
        if go == 1 && is_op(',') == 1 {
            mut e = advance()
            mut r = str_join(r, ",")
        } else {
            mut go = 0
        }
    }
    mut e = expect_op(')', "expected , or ) after a word of needs")
}

// --- what the code needs ---

// The needs that the function f says itself (its contracts
// CONTRACT_NEEDS), a text; "" for none.
fn nd_own(f: i64) (r: string)
{
    let c: i64 = 0
    mut r = ""
    if f > 0 && f < g_ast_cap {
        mut c = __mem_load(g_fn_contract + f * 8)
        while c > 0 {
            if ast_kind(c) == ND_CONTRACT && ast_val(c) == CONTRACT_NEEDS {
                mut r = nd_join(r, ast_val(ast_a(c)))
            }
            mut c = ast_b(c)
        }
    }
}

// The texts a and b with a comma between them (none when one is "").
fn nd_join(a: string, b: string) (r: string)
{
    if __byte_load(a, 0) == 0 {
        mut r = b
    } else if __byte_load(b, 0) == 0 {
        mut r = a
    } else {
        mut r = str_join(str_join(a, ","), b)
    }
}

// The word or the need from byte i of the text s up to the next byte stop
// (or a comma, or the end), as a string of its own.
fn nd_piece(s: string, i: i64, stop: i64) (r: string)
{
    let n: i64 = 0
    let c: i64 = 0
    while __byte_load(s, i + n) != 0 && __byte_load(s, i + n) != ',' && __byte_load(s, i + n) != stop {
        mut n = n + 1
    }
    mut r = malloc(n + 1)
    mut c = 0
    while c < n {
        __byte_store(r, c, __byte_load(s, i + c))
        mut c = c + 1
    }
    __byte_store(r, n, 0)
}

// The length of a string.
fn nd_len(s: string) (r: i64)
{
    mut r = 0
    while __byte_load(s, r) != 0 { mut r = r + 1 }
}

// 1 when the word w is one of the comma-separated words of list.
fn nd_in(w: string, list: string) (r: i64)
{
    let i: i64 = 0
    let p: string = 0
    mut r = 0
    while __byte_load(list, i) != 0 && r == 0 {
        mut p = nd_piece(list, i, ',')
        if my_str_eq(p, w) == 1 { mut r = 1 }
        mut i = i + nd_len(p)
        if __byte_load(list, i) == ',' { mut i = i + 1 }
    }
}

// 1 when the guard (words with commas; %sys: the system was asked, %cpu:
// the processor was asked) makes the need one hold: one of its words is
// asked for, or the system or the processor of all its words was asked.
fn nd_guarded(one: string, guard: string) (r: i64)
{
    let i: i64 = 0
    let w: string = 0
    let k: i64 = 0
    let sys: i64 = 1
    let cpu: i64 = 1
    mut r = 0
    if guard != 0 {
        while __byte_load(one, i) != 0 {
            mut w = nd_piece(one, i, '|')
            mut k = nd_word_kind(w)
            if nd_in(w, guard) == 1 { mut r = 1 }
            // what mlx says: a Mac with Apple silicon; cuda: Linux
            if nd_in("mlx", guard) == 1 && (my_str_eq(w, "macos") == 1 || my_str_eq(w, "aarch64") == 1) { mut r = 1 }
            if nd_in("cuda", guard) == 1 && my_str_eq(w, "linux") == 1 { mut r = 1 }
            if k != NEED_SYSTEM { mut sys = 0 }
            if k != NEED_PROCESSOR { mut cpu = 0 }
            mut i = i + nd_len(w)
            if __byte_load(one, i) == '|' { mut i = i + 1 }
        }
        if sys == 1 && nd_in("%sys", guard) == 1 { mut r = 1 }
        if cpu == 1 && nd_in("%cpu", guard) == 1 { mut r = 1 }
    }
}

// The needs of the text that the guard does not make hold go into
// g_nd_out, each once.
fn nd_add(text: string, guard: string) (r: i64)
{
    let i: i64 = 0
    let one: string = 0
    mut r = 0
    while __byte_load(text, i) != 0 {
        mut one = nd_piece(text, i, ',')
        if nd_guarded(one, guard) == 0 && nd_in(one, g_nd_out) == 0 {
            mut g_nd_out = nd_join(g_nd_out, one)
        }
        mut i = i + nd_len(one)
        if __byte_load(text, i) == ',' { mut i = i + 1 }
    }
}

// How many words with commas the guard has (0: none).
fn nd_guard_n(guard: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if guard != 0 {
        if __byte_load(guard, 0) != 0 { mut r = 1 }
        while __byte_load(guard, i) != 0 {
            if __byte_load(guard, i) == ',' { mut r = r + 1 }
            mut i = i + 1
        }
    }
}

// The guard and the words of more, both texts or 0.
fn nd_guard_join(guard: string, more: string) (r: string)
{
    mut r = guard
    if more != 0 {
        if guard == 0 {
            mut r = more
        } else {
            mut r = nd_join(guard, more)
        }
    }
}

// What the function or closure f needs, with the functions that it calls,
// into g_nd_out, under the guard of the call (0: none).  A function is
// looked at again when a call with a guard of fewer words comes to it.
fn nd_walk(f: i64, guard: string) (r: i64)
{
    let p: i64 = 0
    let v: i64 = 0
    let seen: i64 = 0
    let n: i64 = 0
    let user: i64 = 0
    let entry: i64 = 0
    mut r = 0
    if f > 0 && g_nd_depth < 512 {
        mut n = nd_guard_n(guard)
        mut seen = eg_mget(g_nd_seen, f)
        if seen < 0 || (seen >> 16) != g_nd_stamp || n < (seen & 65535) - 1 {
            mut r = eg_mput(g_nd_seen, f, (g_nd_stamp << 16) + n + 1)
            mut g_nd_depth = g_nd_depth + 1
            mut user = g_nd_user
            mut entry = g_nd_entry
            if path_has(file_of(__mem_load(g_ast_line + f * 8)), "lib/") == 0 {
                mut g_nd_user = f
                mut g_nd_entry = 0
            } else if g_nd_entry == 0 {
                mut g_nd_entry = f
            }
            mut r = nd_add(nd_own(f), guard)
            if g_rp_head != 0 {
                mut p = eg_mget(g_rp_head, f)
                while p > 0 {
                    mut p = g_rp_fact + (p - 1) * RP_FACT
                    if __mem_load(p + 8) == RP_CALL {
                        mut v = __mem_load(p + 16)
                        mut r = nd_walk(v, nd_guard_join(guard, __mem_load(p + 32)))
                    } else if __mem_load(p + 8) == RP_IO && g_nd_why == 0 {
                        // files, sockets and processes stay here; what
                        // lib/host.al looks at to say what this machine
                        // has, any host may ask
                        mut v = __mem_load(p + 16)
                        if nd_local_name(v) == 1 && path_has(file_of(__mem_load(g_ast_line + f * 8)), "lib/host.al") == 0 {
                            // the call of the program that leads to it:
                            // "os_open in load_rows"
                            mut g_nd_why = v
                            if g_nd_entry != 0 { mut g_nd_why = ast_val(g_nd_entry) }
                            if g_nd_user != 0 && ast_kind(g_nd_user) != ND_CLOSURE { mut g_nd_why = str_join(str_join(g_nd_why, " in "), ast_val(g_nd_user)) }
                        }
                    }
                    mut p = __mem_load(p + 24)
                }
            }
            mut g_nd_user = user
            mut g_nd_entry = entry
            mut g_nd_depth = g_nd_depth - 1
        }
    }
    mut r = 0
}

// A new walk: nothing found, nothing seen.
fn nd_begin() (r: i64)
{
    if g_nd_seen == 0 { mut g_nd_seen = eg_mnew() }
    mut g_nd_stamp = g_nd_stamp + 1
    mut g_nd_out = ""
    mut g_nd_why = 0
    mut g_nd_user = 0
    mut g_nd_entry = 0
    mut r = 0
}

// 1 for a builtin of files, sockets and processes that keeps a node on the
// machine that starts the graph (rp_io_name says which builtins are I/O):
// it opens, reads or changes a file, a directory, a socket or a process,
// or mounts.  Those that say what this run is (its number, its user, its
// limits, its use of the processor), the bytes of chance, a pair of
// sockets in the process, signals, and waits for a descriptor (which came
// from one of the others) are not among them.
fn nd_local_name(name: string) (r: i64)
{
    mut r = rp_io_name(name)
    if my_str_eq(name, "__os_getpid") + my_str_eq(name, "__os_getuid") + my_str_eq(name, "__os_getgid") + my_str_eq(name, "__os_getrlimit") > 0 { mut r = 0 }
    if my_str_eq(name, "__os_rusage") + my_str_eq(name, "__os_proc_usage") + my_str_eq(name, "__os_entropy") + my_str_eq(name, "__mem_peak") > 0 { mut r = 0 }
    if my_str_eq(name, "__os_sigmask") + my_str_eq(name, "__os_setitimer") + my_str_eq(name, "__socket_pair") > 0 { mut r = 0 }
    // a signal names a process by its number: one that the node started
    // (which counts), or its own, which it may stop as it may end
    if my_str_eq(name, "__os_kill") == 1 { mut r = 0 }
    if my_str_eq(name, "__poll") + my_str_eq(name, "__io_wait") + my_str_eq(name, "__io_wait_until") + my_str_eq(name, "__fcntl_set_nonblock") > 0 { mut r = 0 }
}

// A source or a sink of the library (kind PART_SOURCE or PART_SINK) whose
// place is the expression a: at another place than stdout it stays here.
fn nd_place(kind: i64, a: i64) (r: i64)
{
    let what: string = "source("
    mut r = 0
    if kind == PART_SINK { mut what = "sink(" }
    if g_nd_why == 0 {
        if a > 0 && ast_kind(a) == ND_STR {
            if my_str_eq(ast_val(a), "stdout") == 0 {
                mut g_nd_why = str_join(str_join(str_join(str_join(what, "\""), ast_val(a)), "\""), ")")
            }
        } else {
            mut g_nd_why = str_join(what, "a place that is a value)")
        }
    }
}

// The code of the node nd of a graph (as rp_node_code finds it) into
// g_nd_out; depth counts the graphs that spawn starts.
fn nd_node_code(nd: i64, depth: i64) (r: i64)
{
    let kind: i64 = 0
    let a: i64 = 0
    let rt: i64 = 0
    let hands: i64 = 0
    let n: i64 = 0
    let j: i64 = 0
    let g: i64 = 0
    let rec: i64 = 0
    mut r = 0
    mut kind = __mem_load(nd + GN_PART)
    if kind == PART_PROGRAM_ROUTE {
        mut rt = __mem_load(nd + GN_EXTRA)
        mut hands = __mem_load(g_route_state + rt * 40 + 48)
        mut n = __mem_load(g_route_state + rt * 40 + 64)
        while j < n {
            if __mem_load(hands + j * 8) != 0 { mut r = nd_walk(gp_function(__mem_load(hands + j * 8)), 0) }
            mut j = j + 1
        }
    } else if kind == PART_SOURCE || kind == PART_SINK {
        mut a = 0
        if __mem_load(nd + GN_ARGS) != 0 { mut a = gp_arg(__mem_load(nd + GN_ARGS), 0) }
        mut r = nd_place(kind, a)
    } else if kind > 0 {
        if __mem_load(nd + GN_ARGS) != 0 && kind != PART_DELAY && kind > PART_SINK {
            mut j = 0
            while j < 4 {
                mut a = gp_arg(__mem_load(nd + GN_ARGS), j)
                if a > 0 {
                    if ast_kind(a) == ND_CLOSURE {
                        mut r = nd_walk(a, 0)
                    } else if ast_kind(a) == ND_IDENT {
                        mut r = nd_walk(gp_named_fn(a), 0)
                    }
                }
                mut j = j + 1
                // only join has more than one function
                if kind != PART_JOIN { mut j = 4 }
            }
        }
    } else if (__mem_load(nd + GN_FLAGS) & NODE_SPAWN) != 0 && __mem_load(nd + GN_EXTRA) > 0 {
        // spawn of a graph: what its nodes need, where they run
        mut g = __mem_load(nd + GN_EXTRA) - 1
        if depth < 16 && g < g_gp_graphs {
            mut rec = g_gp_graph + g * 256
            mut j = 0
            while j < __mem_load(rec + 48) {
                mut r = nd_node_code(__mem_load(rec + 40) + j * 96, depth + 1)
                mut r = nd_add(nd_bracket(rec, j), 0)
                mut j = j + 1
            }
        }
    } else {
        mut r = nd_walk(gp_function(__mem_load(nd)), 0)
    }
    mut r = 0
}

// The needs in the brackets of node j of the graph with the record rec, a
// text.
fn nd_bracket(rec: i64, j: i64) (r: string)
{
    let t: i64 = 0
    mut r = ""
    mut t = __mem_load(rec + 232)
    if t != 0 {
        if __mem_load(t + j * 8) != 0 { mut r = __mem_load(t + j * 8) }
    }
}

// --- one host for all needs ---

// The systems (macos 1, linux 2, freebsd 4, web 8) and the processors
// (aarch64 1, x86_64 2, wasm 4) that the needs of the text allow: the two
// as a number, systems + 16 * processors.  0 or less than 16 when no host
// has them all at once.
fn nd_masks(text: string) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    let one: string = 0
    let w: string = 0
    let sys: i64 = 15
    let cpu: i64 = 7
    let s1: i64 = 0
    let c1: i64 = 0
    let alls: i64 = 0
    let allc: i64 = 0
    while __byte_load(text, i) != 0 {
        mut one = nd_piece(text, i, ',')
        mut k = 0
        mut s1 = 0
        mut c1 = 0
        mut alls = 1
        mut allc = 1
        while __byte_load(one, k) != 0 {
            mut w = nd_piece(one, k, '|')
            if my_str_eq(w, "macos") == 1 { mut s1 = s1 | 1 }
            if my_str_eq(w, "linux") == 1 { mut s1 = s1 | 2 }
            if my_str_eq(w, "freebsd") == 1 { mut s1 = s1 | 4 }
            if my_str_eq(w, "web") == 1 { mut s1 = s1 | 8 }
            if my_str_eq(w, "aarch64") == 1 { mut c1 = c1 | 1 }
            if my_str_eq(w, "x86_64") == 1 { mut c1 = c1 | 2 }
            if my_str_eq(w, "wasm") == 1 { mut c1 = c1 | 4 }
            if nd_word_kind(w) != NEED_SYSTEM { mut alls = 0 }
            if nd_word_kind(w) != NEED_PROCESSOR { mut allc = 0 }
            mut k = k + nd_len(w)
            if __byte_load(one, k) == '|' { mut k = k + 1 }
        }
        if alls == 1 {
            mut sys = sys & s1
            // a page is WebAssembly
            if s1 == 8 { mut cpu = cpu & 4 }
        }
        if allc == 1 { mut cpu = cpu & c1 }
        if my_str_eq(one, "mlx") == 1 {
            mut sys = sys & 1
            mut cpu = cpu & 1
        }
        // cuda is Linux, on aarch64 or x86_64
        if my_str_eq(one, "cuda") == 1 {
            mut sys = sys & 2
            mut cpu = cpu & 3
        }
        // a page mounts nothing
        if my_str_eq(one, "fuse") == 1 { mut sys = sys & 7 }
        mut i = i + nd_len(one)
        if __byte_load(text, i) == ',' { mut i = i + 1 }
    }
    mut r = sys + 16 * cpu
    if sys == 0 || cpu == 0 { mut r = 0 }
}

// --- after the types ---

// The call graph_needs(graph.nI, NEEDS) for node i of the open graph
// (gp_write, after graph_node); its text comes later.  The string of the
// call.
fn nd_write(i: i64) (r: i64)
{
    let f: i64 = 0
    let w: i64 = 0
    mut r = emit_str("")
    mut w = emit_str("")
    mut g_nd_wlast = w
    mut f = nd_write_also(i, r, w)
    mut f = emit_call("graph_needs", gp_args(emit_ident(gp_node_var(i)), r, w))
    __mem_store(g_ast_line + f * 8, __mem_load(g_gp_node + i * 96 + GN_LINE))
    mut f = gp_stmt(f)
}

// The needs of node j of the open graph go into the string s of a call
// graph_needs too, and why it needs here into the string w: j is a node of
// a run that is one node (gp_write_chain).
fn nd_write_also(j: i64, s: i64, w: i64) (r: i64)
{
    if g_nd_nfix >= g_nd_fix_cap {
        if g_nd_fix_cap == 0 {
            mut g_nd_fix_cap = 256
            mut g_nd_fix = malloc(256 * 32)
        } else {
            mut g_nd_fix = grow_table(g_nd_fix, g_nd_fix_cap * 32)
            mut g_nd_fix_cap = g_nd_fix_cap * 2
        }
    }
    __mem_store(g_nd_fix + g_nd_nfix * 32, g_gp_cur)
    __mem_store(g_nd_fix + g_nd_nfix * 32 + 8, j)
    __mem_store(g_nd_fix + g_nd_nfix * 32 + 16, s)
    __mem_store(g_nd_fix + g_nd_nfix * 32 + 24, w)
    mut g_nd_nfix = g_nd_nfix + 1
    mut r = 0
}

// The needs of node i of the graph with the record rec: its brackets and
// its code, and here when its code keeps it on the machine that starts
// the graph (why in g_nd_why).
fn nd_of_node(rec: i64, i: i64) (r: string)
{
    mut r = nd_begin()
    mut r = nd_add(nd_bracket(rec, i), 0)
    mut r = nd_node_code(__mem_load(rec + 40) + i * 96, 0)
    if g_nd_why != 0 { mut r = nd_add("here", 0) }
    mut r = g_nd_out
}

// After the types are found (ck_program): the needs of every node of every
// graph into its call graph_needs, and the needs of the nodes of one host
// checked.
fn nd_after_types() (r: i64)
{
    let k: i64 = 0
    let g: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let rec: i64 = 0
    let nd: i64 = 0
    let t: string = 0
    let s: i64 = 0
    let w: i64 = 0
    let texts: i64 = 0
    let whys: i64 = 0
    mut r = 0
    while g < g_gp_graphs {
        mut rec = g_gp_graph + g * 256
        mut n = __mem_load(rec + 48)
        mut texts = malloc(n * 8 + 8)
        mut whys = malloc(n * 8 + 8)
        mut i = 0
        while i < n {
            mut nd = __mem_load(rec + 40) + i * 96
            mut t = nd_of_node(rec, i)
            __mem_store(texts + i * 8, t)
            __mem_store(whys + i * 8, g_nd_why)
            if __byte_load(t, 0) != 0 && nd_masks(t) == 0 {
                mut r = error_at(__mem_load(nd + GN_LINE), str_join(str_join("a node needs what no host has at once (", t), ")"), __mem_load(nd))
            }
            if g_nd_why != 0 && (__mem_load(nd + GN_FLAGS) & NODE_GROUP) != 0 {
                mut r = error_at(__mem_load(nd + GN_LINE), str_join(str_join("files, sockets, processes and the store stay on the machine that starts the graph, and a node on a group of hosts runs on others (", g_nd_why), ")"), __mem_load(nd))
            } else if nd_in("here", t) == 1 && (__mem_load(nd + GN_FLAGS) & NODE_GROUP) != 0 {
                mut r = error_at(__mem_load(nd + GN_LINE), "a node that needs here runs on the machine that starts the graph, not on a group of hosts", __mem_load(nd))
            }
            mut i = i + 1
        }
        if g_compile_errors == 0 { mut r = nd_hosts(rec, texts) }
        // into the calls graph_needs of this graph
        mut k = 0
        while k < g_nd_nfix {
            if __mem_load(g_nd_fix + k * 32) == g {
                mut i = __mem_load(g_nd_fix + k * 32 + 8)
                mut s = __mem_load(g_nd_fix + k * 32 + 16)
                mut w = __mem_load(g_nd_fix + k * 32 + 24)
                mut t = __mem_load(texts + i * 8)
                mut g_nd_out = ast_val(s)
                mut r = nd_add(t, 0)
                put_val(s, g_nd_out + 0)
                // the first node of a run that keeps it here says why
                if __byte_load(ast_val(w), 0) == 0 && __mem_load(whys + i * 8) != 0 { put_val(w, __mem_load(whys + i * 8)) }
            }
            mut k = k + 1
        }
        mut g = g + 1
    }
    mut r = 0
}

// The nodes of each host of the graph with the record rec need what one
// host can have, all at once; texts has the needs of each node.
fn nd_hosts(rec: i64, texts: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let h: string = 0
    let all: string = 0
    let who: string = 0
    let t: string = 0
    let nd: i64 = 0
    mut r = 0
    mut n = __mem_load(rec + 48)
    while i < n {
        mut nd = __mem_load(rec + 40) + i * 96
        mut h = __mem_load(nd + GN_HOST)
        mut all = ""
        mut who = ""
        mut j = 0
        while j < n {
            if nd_same_host(h, __mem_load(__mem_load(rec + 40) + j * 96 + GN_HOST)) == 1 {
                mut t = __mem_load(texts + j * 8)
                if __byte_load(t, 0) != 0 {
                    mut all = nd_join(all, t)
                    mut who = nd_who(who, __mem_load(__mem_load(rec + 40) + j * 96), t)
                }
            }
            mut j = j + 1
        }
        if __byte_load(all, 0) != 0 && nd_masks(all) == 0 {
            if h == 0 { mut h = "here" }
            mut r = error_at(__mem_load(nd + GN_LINE), str_join(str_join(str_join("the nodes of the host ", h), " need what no host has at once: "), who), 0)
            // one message for the graph
            mut i = n
        }
        mut i = i + 1
    }
}

// The list "A needs X; B needs Y" with node name and its needs t behind.
fn nd_who(who: string, name: string, t: string) (r: string)
{
    mut r = str_join(str_join(name, " needs "), t)
    if __byte_load(who, 0) != 0 { mut r = str_join(str_join(who, "; "), r) }
}

// 1 when the hosts a and b (0: here) are the same.
fn nd_same_host(a: string, b: string) (r: i64)
{
    mut r = 0
    if a == 0 && b == 0 {
        mut r = 1
    } else if a != 0 && b != 0 {
        mut r = my_str_eq(a, b)
    }
}

// What main needs, with the functions that it calls: for a program
// without a graph (dfvm_host_decls writes ".needs @main").  The text.
fn nd_main(f: i64) (r: string)
{
    mut r = nd_begin()
    mut r = nd_walk(f, 0)
    mut r = g_nd_out
}

// --- the checker ---

// The words that hold in the block of an if with the condition c (checked)
// when it is taken, behind those of the guard around it (0: none):
// host_has("W") gives W, a comparison of __target_os() %sys, of
// __target_cpu() %cpu; A && B both.
fn nd_guard_then(c: i64, guard: string) (r: string)
{
    mut r = nd_guard_join(guard, nd_cond_words(c, 1))
}

// The same for the else of the if: what !host_has("W") says, and the
// comparisons of the system and the processor.
fn nd_guard_else(c: i64, guard: string) (r: string)
{
    mut r = nd_guard_join(guard, nd_cond_words(c, 0))
}

// The words that hold when the condition c is true (way 1) or false
// (way 0), a text, or 0 for none.
fn nd_cond_words(c: i64, way: i64) (r: string)
{
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut r = 0
    if c > 0 {
        mut k = ast_kind(c)
        if k == ND_CONV { mut r = nd_cond_words(ast_a(c), way) }
        if k == ND_CALL && way == 1 && my_str_eq(ast_val(c), "host_has") == 1 {
            mut a = ast_a(c)
            if a > 0 && ast_kind(a) == ND_LIST { mut a = ast_a(a) }
            if a > 0 && ast_kind(a) == ND_STR { mut r = ast_val(a) }
        }
        if k == ND_UNOP && ast_val(c) == '!' { mut r = nd_cond_words(ast_a(c), 1 - way) }
        if k == ND_BINOP {
            mut a = ast_a(c)
            mut b = ast_b(c)
            if ast_val(c) == OP_AND_AND && way == 1 {
                mut r = nd_guard_join(nd_cond_words(a, 1), nd_cond_words(b, 1))
            }
            if ast_val(c) == OP_OR_OR && way == 0 {
                mut r = nd_guard_join(nd_cond_words(a, 0), nd_cond_words(b, 0))
            }
            if ast_val(c) == OP_EQ || ast_val(c) == OP_NE {
                if nd_is_call(a, "__target_os") + nd_is_call(b, "__target_os") > 0 { mut r = "%sys" }
                if nd_is_call(a, "__target_cpu") + nd_is_call(b, "__target_cpu") > 0 { mut r = "%cpu" }
            }
        }
    }
}

// 1 when e is a call of the function or builtin name.
fn nd_is_call(e: i64, name: string) (r: i64)
{
    mut r = 0
    if e > 0 {
        if ast_kind(e) == ND_CONV { mut e = ast_a(e) }
        if ast_kind(e) == ND_CALL {
            mut r = my_str_eq(ast_val(e), name)
        }
    }
}

// The call nd of __syscall with the arguments args: when the number is a
// whole number written there, it is the call of one system, and the
// function names that system in its needs, or the call is in an if of
// __target_os(); else a warning.
fn nd_syscall(args: i64, line: i64) (r: i64)
{
    let a: i64 = 0
    let own: string = 0
    let i: i64 = 0
    let w: string = 0
    let named: i64 = 0
    mut r = 0
    mut a = args
    if a > 0 && ast_kind(a) == ND_LIST { mut a = ast_a(a) }
    if a > 0 && ast_kind(a) == ND_CONV { mut a = ast_a(a) }
    if a > 0 && ast_kind(a) == ND_INT {
        if g_nd_guard != 0 {
            if nd_in("%sys", g_nd_guard) == 1 { mut named = 1 }
        }
        mut own = nd_own(g_nd_fn)
        while __byte_load(own, i) != 0 {
            mut w = nd_piece(own, i, '|')
            if nd_word_kind(w) == NEED_SYSTEM { mut named = 1 }
            mut i = i + nd_len(w)
            if __byte_load(own, i) == '|' || __byte_load(own, i) == ',' { mut i = i + 1 }
        }
        if named == 0 {
            mut r = warn_at(line, "__syscall with a number is a call of one system, and the number means another call on the others: use a call by name (__os_..., lib/os.al), choose the number in an if of __target_os(), or say the system in needs(...) of the function", int_text(ast_val(a)) + 0)
        }
    }
}
