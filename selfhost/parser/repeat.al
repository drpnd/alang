// alang self-hosting compiler (selfhost/parser.al): globals that nodes share, and graphs that repeat.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Graphs that repeat ===
//
// While the types are found (ck_program), the checker notes for every
// function and closure what matters here (rp_note): the globals that it
// reads and those that it changes (mut NAME = ...), the functions that it
// calls or names, the builtins whose value depends on time or chance
// (__clock_ns, __time_ns, __os_time, __random, chan_len, chan_try_recv),
// those that read or change a file, a socket or a process, and whether it
// computes with floats.  What a node does is what the code of its
// coroutine, function, closure or route does, with the functions that it
// calls; a function that says repeatable is not looked into, on the word
// of its library.  Then:
//
// - Globals that nodes share.  The nodes of a graph run on several threads
//   at once, so in a graph that runs (one that no graph has as a node or
//   starts with spawn), a global that one node changes and another one
//   reads or changes, or that a node with copies changes, is an error,
//   unless the graph runs on one thread (let w: i64 = graph_threads(1)).
//   When one of those nodes names a host (@HOST/), it is a warning: a
//   daemon runs the nodes of each host in a process of its own, and a page
//   runs them on one thread, but a program started by its user runs all
//   of them.  A global of a library (a file in lib/) is the library's.
// - Graphs that repeat.  A graph gives the same output in every run, on
//   any number of threads, when each of its edges has one node that
//   writes it and one that reads it, it has no merge, no node with copies
//   or on a group of hosts, and no node uses time or chance (the result
//   of Kahn: the order in which the nodes run does not change what they
//   send).  rp_repeat says why one does not, for --emit-graph, and the
//   viewer marks the node.
// - A node that says memo (=== Memo ===): the same value gives the same
//   result.

let g_rp_fact: i64 = 0      // facts, RP_FACT bytes each: the function or
let g_rp_nfact: i64 = 0     //   closure, what (RP_READ ...), the global, the
let g_rp_fcap: i64 = 0      //   function or the name, the next fact + 1, and
                            //   for a call what the ifs around it ask of the
                            //   host (g_nd_guard, needs.al)
let g_rp_head: i64 = 0      // by function or closure: its last fact + 1
let g_rp_stamp: i64 = 0     // rp_walk: the functions seen, by stamp
let g_rp_seen: i64 = 0
let g_rp_rd: i64 = 0        // rp_walk: the globals read and changed, a bit
let g_rp_wr: i64 = 0        //   each, and the first builtin of time or
let g_rp_chance: i64 = 0    //   chance (0: none)
let g_rp_io: i64 = 0        //   and the first one of files, sockets and
let g_rp_ext: i64 = 0       //   processes; the first extern fn that is not
let g_rp_float: i64 = 0     //   repeatable; 1 when the code computes with
let g_rp_in: i64 = 0        //   floats or calls an extern fn; the name of
                            //   the function that has the builtin of
                            //   g_rp_chance or g_rp_io (0: the code of the
                            //   node itself, or none)
let g_rp_top: i64 = 0       // rp_walk: how deep it is in calls
let g_rp_fown: i64 = 0      // the function or closure that was last noted
                            //   to compute with floats
let g_rp_words: i64 = 0     // the words of a set of globals
let g_rp_nodes: i64 = 0     // the nodes of a graph that runs, 56 bytes
let g_rp_nn: i64 = 0        //   each: the name, the line, 1 with copies,
let g_rp_ncap: i64 = 0      //   its globals read, those it changes, the
                            //   builtin of time or chance, its host (0:
                            //   here)
let g_rp_why: string = 0    // rp_repeat: why the graph does not repeat
let g_rp_bad: i64 = 0       //   and the node that makes it so, or -1
let g_rp_res: i64 = 0       // for each graph what rp_repeat said, 24 bytes:
                            //   1 when it repeats, why, the node (or -1);
                            //   found right after the types (the names of
                            //   functions change when their code is made)

const RP_READ = 0           // reads the global
const RP_WRITE = 1          // changes it
const RP_CALL = 2           // calls the function, or names it as a value
const RP_CHANCE = 3         // calls a builtin of time or chance: its name
const RP_IO = 4             // calls a builtin of files, sockets or
                            //   processes: its name
const RP_FLOAT = 5          // computes with floats

// The function or closure that ck_program looks at does what: v is the
// global, the function or the name.
fn rp_note(what: i64, v: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0
    if g_rp_owner != 0 {
        if g_rp_head == 0 { mut g_rp_head = eg_mnew() }
        if g_rp_nfact >= g_rp_fcap {
            if g_rp_fcap == 0 {
                mut g_rp_fcap = 4096
                mut g_rp_fact = malloc(4096 * RP_FACT)
            } else {
                mut g_rp_fact = grow_table(g_rp_fact, g_rp_fcap * RP_FACT)
                mut g_rp_fcap = g_rp_fcap * 2
            }
        }
        mut p = g_rp_fact + g_rp_nfact * RP_FACT
        __mem_store(p, g_rp_owner)
        __mem_store(p + 8, what)
        __mem_store(p + 16, v)
        // a call inside an if that asks the host (needs.al)
        __mem_store(p + 32, 0)
        if what == RP_CALL { __mem_store(p + 32, g_nd_guard) }
        mut r = eg_mget(g_rp_head, g_rp_owner)
        if r < 0 { mut r = 0 }
        __mem_store(p + 24, r)
        mut g_rp_nfact = g_rp_nfact + 1
        mut r = eg_mput(g_rp_head, g_rp_owner, g_rp_nfact)
    }
}

// A call of the builtin name: a note when its value depends on time or
// chance, when it reads or changes a file, a socket or a process, and when
// it computes with floats.
fn rp_builtin(name: string) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "__clock_ns") + my_str_eq(name, "__time_ns") + my_str_eq(name, "__os_time") > 0 { mut r = 1 }
    if my_str_eq(name, "__random") + my_str_eq(name, "__chan_len") > 0 { mut r = 1 }
    if r == 1 { mut r = rp_note(RP_CHANCE, name + 0) }
    if rp_io_name(name) == 1 { mut r = rp_note(RP_IO, name + 0) }
    if uri_starts_with(name, "__vec_") == 1 || bi_type(name + 0) != 0 { mut r = rp_float() }
    mut r = 0
}

// 1 for a builtin that reads or changes a file, a socket or a process, or
// waits for one, and for those that say what this run of the program is
// (its number, its memory, bytes of chance).  Writing to a descriptor that
// is there, closing one and the end of the program are not among them:
// what a node prints is not what it gives.
fn rp_io_name(name: string) (r: i64)
{
    mut r = 0
    if uri_starts_with(name, "__socket_") == 1 { mut r = 1 }
    if my_str_eq(name, "__socket_close") == 1 || my_str_eq(name, "__socket_inet") == 1 { mut r = 0 }
    if uri_starts_with(name, "__os_") == 1 { mut r = 1 }
    if my_str_eq(name, "__os_write") + my_str_eq(name, "__os_close") + my_str_eq(name, "__os_exit") > 0 { mut r = 0 }
    if my_str_eq(name, "__os_alloc") + my_str_eq(name, "__os_release") + my_str_eq(name, "__os_mprotect") > 0 { mut r = 0 }
    // the time is a matter of chance, which rp_builtin has said
    if my_str_eq(name, "__os_time") == 1 { mut r = 0 }
    if my_str_eq(name, "__poll") + my_str_eq(name, "__io_wait") + my_str_eq(name, "__io_wait_until") > 0 { mut r = 1 }
    if my_str_eq(name, "__syscall") + my_str_eq(name, "__mem_peak") + my_str_eq(name, "__fcntl_set_nonblock") > 0 { mut r = 1 }
}

// The function or closure that ck_program looks at computes with floats:
// one note for each.
fn rp_float() (r: i64)
{
    mut r = 0
    if g_rp_owner != 0 && g_rp_owner != g_rp_fown {
        mut g_rp_fown = g_rp_owner
        mut r = rp_note(RP_FLOAT, 0)
    }
}

// 1 when the function f says repeatable (a contract of it).
fn rp_repeatable(f: i64) (r: i64)
{
    let c: i64 = 0
    mut r = 0
    if f > 0 && f < g_ast_cap {
        mut c = __mem_load(g_fn_contract + f * 8)
        while c > 0 {
            if ast_kind(c) == ND_CONTRACT && ast_val(c) == CONTRACT_REPEATABLE { mut r = 1 }
            mut c = ast_b(c)
        }
    }
}

// 1 when f is an extern fn.
fn rp_extern(f: i64) (r: i64)
{
    let l: i64 = 0
    mut r = 0
    mut l = g_ext_list
    while l > 0 {
        if ast_a(l) == f { mut r = 1 }
        mut l = ast_b(l)
    }
}

// 1 when the global g is one of a library (declared in a file in lib/).
fn rp_lib_global(g: i64) (r: i64)
{
    mut r = path_has(file_of(__mem_load(g_glob_where + g * 8)), "lib/")
}

// What the function or closure f does, with the functions it calls, into
// g_rp_rd, g_rp_wr, g_rp_chance, g_rp_io, g_rp_ext and g_rp_float; the
// functions seen have the stamp.  An extern fn has no code: one that is
// not repeatable is noted, and each may compute with floats.  A function
// that says repeatable is taken at its word.
fn rp_walk(f: i64) (r: i64)
{
    let p: i64 = 0
    let what: i64 = 0
    let v: i64 = 0
    mut r = 0
    if f > 0 && rp_extern(f) == 1 {
        mut g_rp_float = 1
        if rp_repeatable(f) == 0 && g_rp_ext == 0 { mut g_rp_ext = ast_val(f) }
    } else if f > 0 && rp_repeatable(f) == 1 {
        mut r = 0
    } else if f > 0 && g_rp_head != 0 {
        if eg_mget(g_rp_seen, f) != g_rp_stamp {
            mut r = eg_mput(g_rp_seen, f, g_rp_stamp)
            mut g_rp_top = g_rp_top + 1
            mut p = eg_mget(g_rp_head, f)
            while p > 0 {
                mut p = g_rp_fact + (p - 1) * RP_FACT
                mut what = __mem_load(p + 8)
                mut v = __mem_load(p + 16)
                if what == RP_READ || what == RP_WRITE {
                    if v >= 0 && v < g_glob_count {
                        if rp_lib_global(v) == 0 {
                            if what == RP_READ {
                                __mem_store(g_rp_rd + (v >> 6) * 8, __mem_load(g_rp_rd + (v >> 6) * 8) | (1 << (v & 63)))
                            } else {
                                __mem_store(g_rp_wr + (v >> 6) * 8, __mem_load(g_rp_wr + (v >> 6) * 8) | (1 << (v & 63)))
                            }
                        }
                    }
                } else if what == RP_CALL {
                    mut r = rp_walk(v)
                } else if what == RP_CHANCE {
                    if g_rp_chance == 0 {
                        mut g_rp_chance = v
                        mut g_rp_in = rp_walk_name(f)
                    }
                } else if what == RP_IO {
                    if g_rp_io == 0 {
                        mut g_rp_io = v
                        if g_rp_chance == 0 { mut g_rp_in = rp_walk_name(f) }
                    }
                } else if what == RP_FLOAT {
                    mut g_rp_float = 1
                }
                mut p = __mem_load(p + 24)
            }
            mut g_rp_top = g_rp_top - 1
        }
    }
    mut r = 0
}

// The name of the function f for a message about what rp_walk found in
// it, 0 for the code that the walk began with and for a closure.
fn rp_walk_name(f: i64) (r: i64)
{
    mut r = 0
    if g_rp_top > 1 && ast_kind(f) != ND_CLOSURE { mut r = ast_val(f) }
}

// A new set of globals, empty.
fn rp_set() (r: i64)
{
    let i: i64 = 0
    mut r = malloc(g_rp_words * 8 + 8)
    while i < g_rp_words {
        __mem_store(r + i * 8, 0)
        mut i = i + 1
    }
}

// The code of the node nd of a graph (its function, the closure or the
// function of a part, the handlers of a route) into the sets of rp_walk.
fn rp_node_code(nd: i64) (r: i64)
{
    let kind: i64 = 0
    let a: i64 = 0
    let rt: i64 = 0
    let hands: i64 = 0
    let n: i64 = 0
    let j: i64 = 0
    mut r = 0
    mut kind = __mem_load(nd + GN_PART)
    if kind == PART_PROGRAM_ROUTE {
        mut rt = __mem_load(nd + GN_EXTRA)
        mut hands = __mem_load(g_route_state + rt * 40 + 48)
        mut n = __mem_load(g_route_state + rt * 40 + 64)
        while j < n {
            if __mem_load(hands + j * 8) != 0 { mut r = rp_walk(gp_function(__mem_load(hands + j * 8))) }
            mut j = j + 1
        }
    } else if kind > 0 {
        if __mem_load(nd + GN_ARGS) != 0 && kind != PART_DELAY && kind > PART_SINK {
            mut a = ast_a(__mem_load(nd + GN_ARGS))
            if ast_kind(a) == ND_CLOSURE {
                mut r = rp_walk(a)
            } else {
                mut r = rp_walk(gp_named_fn(a))
            }
            // the keys and F of join
            if kind == PART_JOIN {
                mut j = 1
                while j < 4 {
                    mut a = gp_arg(__mem_load(nd + GN_ARGS), j)
                    if a > 0 {
                        if ast_kind(a) == ND_CLOSURE {
                            mut r = rp_walk(a)
                        } else {
                            mut r = rp_walk(gp_named_fn(a))
                        }
                    }
                    mut j = j + 1
                }
            }
        }
    } else {
        mut r = rp_walk(gp_function(__mem_load(nd)))
    }
    mut r = 0
}

// 1 when the expression of the copies of a node (its GN_COPIES) is more
// than one copy.
fn rp_many(c: i64) (r: i64)
{
    mut r = 0
    if c != 0 {
        mut r = 1
        if ast_kind(c) == ND_INT {
            if ast_val(c) == 1 { mut r = 0 }
        }
    }
}

// One more node of a graph that runs: what rp_walk found for it.
fn rp_node_add(name: string, line: i64, many: i64, host: i64) (r: i64)
{
    let p: i64 = 0
    if g_rp_nn >= g_rp_ncap {
        if g_rp_ncap == 0 {
            mut g_rp_ncap = 256
            mut g_rp_nodes = malloc(256 * 56)
        } else {
            mut g_rp_nodes = grow_table(g_rp_nodes, g_rp_ncap * 56)
            mut g_rp_ncap = g_rp_ncap * 2
        }
    }
    mut p = g_rp_nodes + g_rp_nn * 56
    __mem_store(p, name)
    __mem_store(p + 8, line)
    __mem_store(p + 16, many)
    __mem_store(p + 24, g_rp_rd)
    __mem_store(p + 32, g_rp_wr)
    __mem_store(p + 40, g_rp_chance)
    __mem_store(p + 48, host)
    mut g_rp_nn = g_rp_nn + 1
    mut r = 0
}

// The nodes of the graph g, with those of the graphs in it and of the
// graphs that spawn starts; many is 1 when g runs in copies, and inh is
// the host of its nodes that name none (0: here).
fn rp_nodes(g: i64, many: i64, inh: i64, depth: i64) (r: i64)
{
    let rec: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let m: i64 = 0
    let host: i64 = 0
    mut r = 0
    mut rec = g_gp_graph + g * 256
    while i < __mem_load(rec + 48) && depth < 64 {
        mut nd = __mem_load(rec + 40) + i * 96
        mut host = __mem_load(nd + GN_HOST)
        if host == 0 { mut host = inh }
        mut m = many
        if rp_many(__mem_load(nd + GN_COPIES)) == 1 { mut m = 1 }
        if (__mem_load(nd + GN_FLAGS) & 1) == 1 { mut m = 1 }
        if (__mem_load(nd + GN_FLAGS) & 2) == 2 {
            // spawn: a copy for every value, which run at once unless
            // spawn NAME[1]
            if __mem_load(nd + GN_COPIES) == 0 { mut m = 1 }
            if __mem_load(nd + GN_EXTRA) > 0 {
                mut r = rp_nodes(__mem_load(nd + GN_EXTRA) - 1, m, host, depth + 1)
            } else {
                mut r = rp_node_one(nd, m, host)
            }
        } else if __mem_load(nd + GN_GRAPH) > 0 {
            mut r = rp_nodes(__mem_load(nd + GN_GRAPH) - 1, m, host, depth + 1)
        } else {
            mut r = rp_node_one(nd, m, host)
        }
        mut i = i + 1
    }
}

fn rp_node_one(nd: i64, many: i64, host: i64) (r: i64)
{
    mut g_rp_stamp = g_rp_stamp + 1
    mut g_rp_rd = rp_set()
    mut g_rp_wr = rp_set()
    mut g_rp_chance = 0
    mut r = rp_node_code(nd)
    mut r = rp_node_add(__mem_load(nd), __mem_load(nd + GN_LINE), many, host)
}

// 1 when the graph g runs on one thread: let NAME: i64 = graph_threads(1).
fn rp_one_thread(g: i64) (r: i64)
{
    let l: i64 = 0
    let s: i64 = 0
    let c: i64 = 0
    let a: i64 = 0
    mut r = 0
    mut l = __mem_load(g_gp_graph + g * 256 + 128)
    while l > 0 {
        mut s = l
        if ast_kind(l) == ND_LIST {
            mut s = ast_a(l)
            mut l = ast_b(l)
        } else {
            mut l = 0
        }
        if s > 0 {
            if ast_kind(s) == ND_LET {
                mut c = ast_b(s)
                if c > 0 {
                    if ast_kind(c) == ND_CALL && my_str_eq(ast_val(c), "graph_threads") == 1 {
                        mut a = ast_a(c)
                        if a > 0 { mut a = ast_a(a) }
                        if a > 0 {
                            if ast_kind(a) == ND_INT && ast_val(a) == 1 { mut r = 1 }
                        }
                    }
                }
            }
        }
    }
}

// The bit of the global x in the set s.
fn rp_has(s: i64, x: i64) (r: i64)
{
    mut r = (__mem_load(s + (x >> 6) * 8) >> (x & 63)) & 1
}

// The globals that the nodes of the graph g share, which runs: an error
// for each that one node changes and another uses, or that a node with
// copies changes; one warning for those of nodes that name hosts.
fn rp_shared(g: i64) (r: i64)
{
    let x: i64 = 0
    let i: i64 = 0
    let p: i64 = 0
    let nw: i64 = 0
    let nu: i64 = 0
    let many: i64 = 0
    let first: i64 = 0
    let shown: i64 = 0
    let rec: i64 = 0
    let far: i64 = 0
    let nfar: i64 = 0
    let fline: i64 = 0
    let names: string = 0
    mut r = 0
    mut rec = g_gp_graph + g * 256
    mut g_rp_nn = 0
    mut r = rp_nodes(g, 0, 0, 0)
    mut names = ""
    while x < g_glob_count {
        mut nw = 0
        mut nu = 0
        mut many = 0
        mut first = -1
        mut far = 0
        mut i = 0
        while i < g_rp_nn {
            mut p = g_rp_nodes + i * 56
            if rp_has(__mem_load(p + 32), x) == 1 {
                mut nw = nw + 1
                if __mem_load(p + 16) == 1 { mut many = 1 }
                if first < 0 { mut first = i }
                if __mem_load(p + 48) != 0 { mut far = 1 }
            } else if rp_has(__mem_load(p + 24), x) == 1 {
                mut nu = nu + 1
                if __mem_load(p + 48) != 0 { mut far = 1 }
            }
            mut i = i + 1
        }
        if nw > 0 && (nw + nu > 1 || many == 1) && far == 1 {
            if nfar == 0 { mut fline = __mem_load(g_rp_nodes + first * 56 + 8) }
            if nfar < 8 {
                if nfar > 0 { mut names = str_join(names, ", ") }
                mut names = str_join(names, __mem_load(g_glob_name + x * 8))
            }
            mut nfar = nfar + 1
        } else if nw > 0 && (nw + nu > 1 || many == 1) {
            mut p = g_rp_nodes + first * 56
            mut r = error_at(__mem_load(p + 8), str_join(str_join("two nodes of the graph ", __mem_load(rec)), " use this global and one of them changes it, or the copies of a node change it, but the nodes run on several threads at once (let w: i64 = graph_threads(1) runs them on one thread)"), __mem_load(g_glob_name + x * 8))
            mut i = 0
            mut shown = 0
            while i < g_rp_nn && shown < 6 {
                mut p = g_rp_nodes + i * 56
                if rp_has(__mem_load(p + 32), x) == 1 {
                    mut r = err_puts("  ")
                    mut r = err_puts(__mem_load(p))
                    mut r = err_puts(" changes it")
                    if __mem_load(p + 16) == 1 { mut r = err_puts(", and its copies run at once") }
                    mut r = err_newline()
                    mut shown = shown + 1
                } else if rp_has(__mem_load(p + 24), x) == 1 {
                    mut r = err_puts("  ")
                    mut r = err_puts(__mem_load(p))
                    mut r = err_puts(" reads it")
                    mut r = err_newline()
                    mut shown = shown + 1
                }
                mut i = i + 1
            }
        }
        mut x = x + 1
    }
    if nfar > 0 {
        if nfar > 8 { mut names = str_join(str_join(str_join(names, " and "), int_text(nfar - 8)), " more") }
        mut r = warn_at(fline, str_join(str_join("nodes of the graph ", __mem_load(rec)), " on named hosts share globals that one of them changes: a daemon runs the nodes of a host in its process, and a page on one thread, but started as a program the graph runs them all on several threads at once"), 0)
        mut r = err_puts("  the globals: ")
        mut r = err_puts(names)
        mut r = err_newline()
    }
}

// After the types are found: the globals that the nodes of each graph
// that runs share.  A graph that runs is one that no graph has as a node
// or starts with spawn.
fn rp_program() (r: i64)
{
    let g: i64 = 0
    let i: i64 = 0
    let used: i64 = 0
    let rec: i64 = 0
    let nd: i64 = 0
    mut r = 0
    mut g_rp_words = (g_glob_count + 63) / 64
    mut g_rp_seen = eg_mnew()
    mut used = malloc(g_gp_graphs * 8 + 8)
    while g < g_gp_graphs {
        __mem_store(used + g * 8, 0)
        mut g = g + 1
    }
    mut g = 0
    while g < g_gp_graphs {
        mut rec = g_gp_graph + g * 256
        mut i = 0
        while i < __mem_load(rec + 48) {
            mut nd = __mem_load(rec + 40) + i * 96
            if __mem_load(nd + GN_GRAPH) > 0 { __mem_store(used + (__mem_load(nd + GN_GRAPH) - 1) * 8, 1) }
            if (__mem_load(nd + GN_FLAGS) & 2) == 2 && __mem_load(nd + GN_EXTRA) > 0 { __mem_store(used + (__mem_load(nd + GN_EXTRA) - 1) * 8, 1) }
            mut i = i + 1
        }
        mut g = g + 1
    }
    mut g = 0
    while g < g_gp_graphs {
        if __mem_load(used + g * 8) == 0 && rp_one_thread(g) == 0 { mut r = rp_shared(g) }
        mut g = g + 1
    }
    // whether each graph repeats, for --emit-graph
    mut g_rp_res = malloc(g_gp_graphs * 24 + 8)
    mut g = 0
    while g < g_gp_graphs {
        __mem_store(g_rp_res + g * 24, rp_repeat(g))
        __mem_store(g_rp_res + g * 24 + 8, g_rp_why)
        __mem_store(g_rp_res + g * 24 + 16, g_rp_bad)
        mut g = g + 1
    }
}

// --- graphs that repeat -----------------------------------------------------

// Whether the graph g repeats: 1, or 0 with g_rp_why and g_rp_bad (its
// node that makes it so, or -1).
fn rp_repeat(g: i64) (r: i64)
{
    let rec: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let e: i64 = 0
    let ne: i64 = 0
    let nw: i64 = 0
    let nr: i64 = 0
    let p: i64 = 0
    let way: i64 = 0
    let k: i64 = 0
    let ename: string = 0
    mut r = 1
    mut g_rp_why = 0
    mut g_rp_bad = -1
    mut rec = g_gp_graph + g * 256
    // its nodes
    while i < __mem_load(rec + 48) && r == 1 {
        mut nd = __mem_load(rec + 40) + i * 96
        if (__mem_load(nd + GN_FLAGS) & 1) == 1 {
            mut r = 0
            mut g_rp_why = str_join(__mem_load(nd), " runs on a group of hosts, which take its values in any order")
        } else if (__mem_load(nd + GN_FLAGS) & 2) == 2 && (__mem_load(nd + GN_COPIES) == 0 || rp_many(__mem_load(nd + GN_COPIES)) == 1) {
            mut r = 0
            mut g_rp_why = str_join(__mem_load(nd), " starts copies that run at once, and they send in any order")
        } else if rp_many(__mem_load(nd + GN_COPIES)) == 1 && __mem_load(__mem_load(rec + 224) + i * 64) != ORDER_KEEP {
            mut r = 0
            if __mem_load(__mem_load(rec + 224) + i * 64) == ORDER_BY {
                mut g_rp_why = str_join(__mem_load(nd), " has copies by a key, whose results mix in any order")
            } else {
                mut g_rp_why = str_join(__mem_load(nd), " has copies, which take the values in any order")
            }
        } else if __mem_load(nd + GN_PART) == PART_MERGE && gp_port_count(__mem_load(nd + GN_READS)) > 1 {
            mut r = 0
            mut g_rp_why = "merge takes the values of its edges as they come"
        } else if __mem_load(nd + GN_PART) == PART_COMBINE || __mem_load(nd + GN_PART) == PART_JOIN {
            mut r = 0
            mut g_rp_why = str_join(__mem_load(nd), " takes the values of its edges as they come")
        } else if gp_timed(__mem_load(nd + GN_PART)) == 1 {
            mut r = 0
            mut g_rp_why = str_join(__mem_load(nd), " sends when the time comes")
        } else if __mem_load(__mem_load(rec + 224) + i * 64 + 16) == FAIL_RESTART {
            mut r = 0
            mut g_rp_why = str_join(__mem_load(nd), " starts again after a failure only so many times in a time")
        } else if __mem_load(nd + GN_GRAPH) > 0 && (__mem_load(nd + GN_FLAGS) & 2) == 0 {
            if rp_repeat(__mem_load(nd + GN_GRAPH) - 1) == 0 {
                mut r = 0
                mut g_rp_why = str_join(str_join(str_join("the graph ", __mem_load(nd)), " in it does not: "), g_rp_why)
            }
        } else if __mem_load(nd + GN_GRAPH) == 0 && (__mem_load(nd + GN_FLAGS) & 2) == 0 {
            mut g_rp_stamp = g_rp_stamp + 1
            mut g_rp_words = (g_glob_count + 63) / 64
            if g_rp_seen == 0 { mut g_rp_seen = eg_mnew() }
            mut g_rp_rd = rp_set()
            mut g_rp_wr = rp_set()
            mut g_rp_chance = 0
            mut k = rp_node_code(nd)
            if g_rp_chance != 0 {
                mut r = 0
                mut g_rp_why = str_join(str_join(str_join(__mem_load(nd), " uses "), g_rp_chance), ", whose value depends on time or chance")
            }
        }
        if r == 0 { mut g_rp_bad = i }
        mut i = i + 1
    }
    // its edges: one writer and one reader each
    mut ne = __mem_load(rec + 32)
    mut e = 0
    while e < ne && r == 1 {
        mut nw = 0
        mut nr = 0
        mut i = 0
        while i < __mem_load(rec + 48) {
            mut nd = __mem_load(rec + 40) + i * 96
            mut way = 0
            while way < 2 {
                mut p = __mem_load(nd + GN_READS + way * 8)
                while p > 0 {
                    if __mem_load(g_gp_port + p * 16) == e {
                        if way == 0 { mut nr = nr + 1 } else { mut nw = nw + 1 }
                        if (way == 0 && nr == 2) || (way == 1 && nw == 2) {
                            if g_rp_bad < 0 { mut g_rp_bad = i }
                        }
                    }
                    mut p = __mem_load(g_gp_port + p * 16 + 8)
                }
                mut way = way + 1
            }
            mut i = i + 1
        }
        mut ename = __mem_load(__mem_load(rec + 24) + e * 48)
        if ename == 0 { mut ename = "between two nodes" }
        if nw > 1 {
            mut r = 0
            mut g_rp_why = str_join(str_join("the edge ", ename), " has several nodes that write it, whose values mix in any order")
        } else if nr > 1 {
            mut r = 0
            mut g_rp_why = str_join(str_join("the edge ", ename), " has several nodes that read it, which take its values in any order")
        } else if __mem_load(__mem_load(rec + 216) + e * 8) != 0 {
            mut r = 0
            mut g_rp_why = str_join(str_join("the edge ", ename), " drops values when it is full, which depends on time")
        } else {
            mut g_rp_bad = -1
        }
        mut e = e + 1
    }
}
