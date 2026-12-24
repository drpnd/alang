// alang self-hosting compiler (selfhost/parser.al): test functions and parser --test.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Test functions ===
//
// test fn NAME() { ... } at the top of a file is a test: it checks the
// program with assert (SYNTAX.md, "Tests").  A build leaves the tests out
// once they are read: they get no code, and their types are not checked.
//
// parser --test prog.al writes a program of the tests of prog.al instead:
// the test functions of that file (not of the files it imports), the
// rest of the program but its main, and a main of its own that runs each
// test in a process of its own and says how it went
// (test_runner_text).  With an output file the compiler writes its DFVM
// assembly there; without one it writes it to a file of its own and runs
// it with dfvm-as --run (test_run), and ends with the status of the run:
// 1 when a test failed.
//
// A test is the function test.NAME in the DFVM assembly, a name that no
// function of the program can have, so a test may have the name of the
// function it tests.  The main of the tests calls them as function values
// through the names with the dot, which the lexer takes while it reads
// that main (g_lex_dots).

let g_test_on: i64 = 0      // 1 with --test
let g_test_fn: i64 = 0      // 1 while parse_fn reads a test fn
let g_test_runner: i64 = 0  // 1 while the parser reads the main of the tests
let g_test_names: i64 = 0   // the names of the tests of the file, in order
let g_test_n: i64 = 0
let g_test_status: i64 = 0  // the status of the run of the tests
let g_test_self: string = 0 // the path of the compiler, args[0]
let g_test_file: i64 = -1   // the number of the file "tests" among the files

// test fn NAME() { ... }: 1 when the tokens are one, which parse_fn reads.
fn parse_test_fn() (r: i64)
{
    let nd: i64 = 0
    mut r = 0
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "test") == 1 {
            if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_KW {
                if __mem_load(g_tok_val + (g_tok_idx + 1) * 8) == KW_FN {
                    mut nd = advance()
                    mut g_test_fn = 1
                    mut nd = parse_fn()
                    mut g_test_fn = 0
                    mut r = 1
                }
            }
        }
    }
}

// The test fn whose name is name, after parse_fn read it: what it may not
// have is an error.  1 when it goes into the program: with --test, a test
// of the file that the compiler was given.
fn test_fn_keep(name: string, params: i64, rets: i64, line: i64) (r: i64)
{
    let e: i64 = 0
    mut r = 0
    if g_tp_n > 0 {
        mut e = error_at(line, "a test fn has no type parameters", name)
    } else if params > 0 || rets > 0 {
        mut e = error_at(line, "a test fn takes nothing and gives nothing: test fn NAME() { ... }, which checks with assert", name)
    }
    if g_test_on == 1 && g_cur_file == 0 {
        mut r = 1
        if g_test_names == 0 { mut g_test_names = malloc(8192) }
        if g_test_n < 1024 {
            __mem_store(g_test_names + g_test_n * 8, name + 0)
            mut g_test_n = g_test_n + 1
        } else {
            mut e = error_at(line, "a file has at most 1024 tests", name)
        }
    }
}

// With --test, after the files of the program and the prelude are read:
// the main of the program leaves, and the main of the tests comes in, read
// from the text of test_runner_text as from a file named "tests".
fn test_read_runner() (r: i64)
{
    let saved_src: i64 = 0
    let saved_size: i64 = 0
    let saved_pos: i64 = 0
    let saved_tok_idx: i64 = 0
    let saved_line: i64 = 0
    let saved_start_line: i64 = 0
    let saved_file: i64 = 0
    let text: string = 0
    let n: i64 = 0
    let list: i64 = 0
    let prev: i64 = 0
    let nd: i64 = 0
    mut r = 0
    // the main of the program is left out
    mut list = g_func_list
    while list > 0 {
        mut nd = ast_field(list, g_ast_a)
        if nd > 0 && my_str_eq(ast_field(nd, g_ast_val), "main") == 1 {
            if prev == 0 { mut g_func_list = ast_field(list, g_ast_b) } else { put_b(prev, ast_field(list, g_ast_b)) }
        } else {
            mut prev = list
        }
        mut list = ast_field(list, g_ast_b)
    }
    mut text = test_runner_text()
    while __byte_load(text, n) != 0 {
        mut n = n + 1
    }
    mut saved_src = g_src
    mut saved_size = g_size
    mut saved_pos = g_pos
    mut saved_tok_idx = g_tok_idx
    mut saved_line = g_line
    mut saved_start_line = g_tok_start_line
    mut g_src = text + 0
    mut g_size = n
    mut g_pos = 0
    mut g_line = 1
    mut g_tok_start_line = 1
    mut saved_file = file_add("tests")
    mut g_test_file = g_cur_file
    mut g_tok_idx = g_tok_count
    mut g_lex_dots = 1
    mut r = lex()
    mut g_lex_dots = 0
    mut g_test_runner = 1
    mut r = parse_program()
    mut g_test_runner = 0
    mut g_cur_file = saved_file
    mut g_src = saved_src
    mut g_size = saved_size
    mut g_pos = saved_pos
    mut g_tok_idx = saved_tok_idx
    mut g_line = saved_line
    mut g_tok_start_line = saved_start_line
    mut r = 0
}

// The text of the main of the tests: one call of tests.one for each test,
// in the order of the file, then tests.end.  tests.one runs a test in a
// child process, which ends with the status 0 when the test returns, and
// 101 when an assert does not hold (the message names the file and the
// line); on a system without processes the test runs in this one.
fn test_runner_text() (r: string)
{
    let i: i64 = 0
    let name: string = 0
    mut r = "// The main of parser --test: each test in a process of its own.
fn main() (r: i64) {
    let failed: i64 = 0
"
    while i < g_test_n {
        mut name = __mem_load(g_test_names + i * 8)
        mut r = str_join(str_join(str_join(str_join(str_join(r, "    mut failed = failed + tests.one(\""), name), "\", test."), name), ")\n")
        mut i = i + 1
    }
    mut r = str_join(str_join(str_join(r, "    tests.end("), int_text(g_test_n)), ", failed)
    mut r = 0
    if failed > 0 { mut r = 1 }
}

// The test f in a child process: 1 when it failed, else 0.
fn tests.one(name: string, f: fn()) (r: i64) {
    let pid: i64 = __os_fork()
    let st: i64 = 0
    let w: i64 = 0
    let e: i64 = 0
    if pid == 0 {
        f()
        mut e = __os_exit(0)
    }
    if pid < 0 {
        f()
    } else {
        mut w = __malloc(16)
        __mem_store(w, 0)
        mut e = __os_wait(pid, w)
        mut st = __mem_load(w) & 65535
    }
    print(\"test \")
    print(name)
    if st == 0 {
        println(\" ... ok\")
        mut r = 0
    } else {
        print(\" ... FAILED (\")
        if (st & 127) != 0 {
            print(\"signal \")
            print(st & 127)
        } else {
            print(\"status \")
            print((st >> 8) & 255)
        }
        println(\")\")
        mut r = 1
    }
}

fn tests.end(n: i64, failed: i64) {
    print(n)
    if n == 1 { print(\" test: \") } else { print(\" tests: \") }
    print(n - failed)
    print(\" passed, \")
    print(failed)
    println(\" failed\")
}
")
}

// parser --test without an output file: the DFVM assembly of the tests,
// written to the file path, runs with dfvm-as --run.  The assembler is
// DFVM_AS, else dfvm-as next to the compiler, else dfvm-as on the PATH.
// g_test_status is the status of the run.
fn test_run(path: string) (r: i64)
{
    let asm: string = 0
    let argv: i64 = 0
    let st: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let e: i64 = 0
    mut asm = env_value("DFVM_AS")
    if asm == 0 && g_test_self != 0 {
        // the folder of the compiler, when its path has one
        while __byte_load(g_test_self, i) != 0 {
            if __byte_load(g_test_self, i) == '/' { mut n = i + 1 }
            mut i = i + 1
        }
        if n > 0 {
            mut asm = str_join(str_cut(g_test_self, n), "dfvm-as")
            if file_exists(asm) == 0 { mut asm = 0 }
        }
    }
    if asm == 0 { mut asm = "dfvm-as" }
    mut argv = malloc(32)
    __mem_store(argv, asm + 0)
    __mem_store(argv + 8, path + 0)
    __mem_store(argv + 16, "--run" + 0)
    __mem_store(argv + 24, 0)
    mut st = vc_run(asm, argv, 0)
    if st < 0 {
        mut r = compile_error("parser --test runs the tests with dfvm-as as a process, and this system has none: write them with parser --test prog.al prog.dfasm, and build that", 0)
    } else if st == 127 {
        mut r = compile_error("parser --test runs the tests with dfvm-as, and there is none: put it next to the compiler or on the PATH, give its path in DFVM_AS, or write the tests with parser --test prog.al prog.dfasm", asm)
    } else {
        mut g_test_status = st
    }
    mut e = __os_unlink(path)
    mut r = 0
}

// The file for the DFVM assembly of parser --test without an output file:
// in TMPDIR, else /tmp, with the time in its name.
fn test_tmp_path() (r: string)
{
    let dir: string = 0
    mut dir = env_value("TMPDIR")
    if dir == 0 { mut dir = "/tmp" }
    if __byte_load(dir, 0) == 0 { mut dir = "/tmp" }
    mut r = str_join(str_join(str_join(dir, "/alang-test-"), int_text(__time_ns() & 1099511627775)), ".dfasm")
}

// === Graphs on given values ===
//
// graph_eval(NODE(ARGUMENTS), VALUES) runs NODE, a graph, a coroutine or a
// function that reads one edge and writes one, on the values of the slice
// VALUES, and gives what it wrote as a slice, which free gives back
// (SYNTAX.md, "Tests of a graph").  The parser notes each call (ge_note);
// after the files of the program are read, the compiler writes for the
// call number K, where NODE reads T and writes U:
//
//   coro graph.ev_feedK(xs: [T]) (r: stream<T>) { for v in xs { yield v } }
//   coro graph.ev_takeK(from: stream<U>, at: i64) { ... a [U] of what
//       comes, its address and length at at }
//   graph graph.ev_gK(xs: [T], at: i64, graph.aJ: PJ, ...) {
//       graph.ev_feedK(xs) |> NODE(graph.aJ, ...) |> graph.ev_takeK(at)
//   }
//   fn graph.evK(xs: [T], graph.aJ: PJ, ...) (r: [U]) { runs graph.ev_gK }
//
// as the text of a file "graph_eval", and the call becomes graph.evK(VALUES,
// ARGUMENTS).

let g_ge_calls: i64 = 0     // the calls of graph_eval, 8 bytes each
let g_ge_n: i64 = 0

// The call nd of graph_eval was read.  A test fn that the build leaves out
// has none.
fn ge_note(nd: i64) (r: i64)
{
    mut r = 0
    if g_test_fn == 0 || (g_test_on == 1 && g_cur_file == 0) {
        if g_ge_calls == 0 { mut g_ge_calls = malloc(8192) }
        if g_ge_n < 1024 {
            __mem_store(g_ge_calls + g_ge_n * 8, nd)
            mut g_ge_n = g_ge_n + 1
        }
    }
}

// The type T of stream<T> and chan<T>, and t itself otherwise.
fn ge_elem(t: i64) (r: i64)
{
    mut r = t
    if ty_kind(t) == TYK_CHAN || ty_kind(t) == TYK_STREAM { mut r = ty_of(t) }
}

let g_ge_t: i64 = 0         // what the node of a call reads and writes
let g_ge_u: i64 = 0
let g_ge_vals: i64 = 0      // its other parameters, the arguments (a list)

// The node name of a call of graph_eval: g_ge_t, g_ge_u and g_ge_vals.
// 0 when it is no graph, coroutine or function that reads one edge and
// writes one.
fn ge_node(name: string) (r: i64)
{
    let g: i64 = 0
    let f: i64 = 0
    let p: i64 = 0
    let par: i64 = 0
    let t: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let rets: i64 = 0
    let streams: i64 = 0
    mut r = 0
    mut g_ge_t = 0
    mut g_ge_u = 0
    mut g_ge_vals = 0
    mut g = gp_find(name)
    mut f = gp_function(name)
    if g >= 0 {
        // a graph: its streams and results, or its first two chan<T>
        mut p = __mem_load(g_gp_graph + g * 256 + 144)
        if __mem_load(g_gp_graph + g * 256 + 176) >= 0 {
            mut nin = __mem_load(g_gp_graph + g * 256 + 176)
            mut nout = __mem_load(g_gp_graph + g * 256 + 184)
            if nin == 1 && nout == 1 {
                mut g_ge_t = ge_elem(__mem_load(g_ast_a + __mem_load(g_ast_a + p * 8) * 8))
                mut p = __mem_load(g_ast_b + p * 8)
                mut g_ge_u = ge_elem(__mem_load(g_ast_a + __mem_load(g_ast_a + p * 8) * 8))
                mut g_ge_vals = __mem_load(g_ast_b + p * 8)
                mut r = 1
            }
        } else {
            while p > 0 && nin < 2 {
                mut par = __mem_load(g_ast_a + p * 8)
                mut t = __mem_load(g_ast_a + par * 8)
                if ty_kind(t) == TYK_CHAN {
                    if nin == 0 { mut g_ge_t = ty_of(t) } else { mut g_ge_u = ty_of(t) }
                    mut nin = nin + 1
                    mut p = __mem_load(g_ast_b + p * 8)
                } else {
                    mut nin = 3
                }
            }
            if nin == 2 {
                mut g_ge_vals = p
                mut r = 1
            }
        }
    } else if f != 0 {
        mut p = __mem_load(g_ast_a + f * 8)
        mut rets = __mem_load(g_ast_b + f * 8)
        if __mem_load(g_ast_kind + f * 8) == ND_CORO {
            // ports: one stream<T> among the parameters, one result
            // stream<U>; or channels: chan<T> to read, then chan<U> or a
            // result stream<U> to write
            mut streams = 0
            mut nin = 0
            mut nout = 0
            mut par = p
            while par > 0 {
                mut t = __mem_load(g_ast_a + __mem_load(g_ast_a + par * 8) * 8)
                if ty_kind(t) == TYK_STREAM {
                    mut streams = streams + 1
                    mut g_ge_t = ty_of(t)
                }
                mut par = __mem_load(g_ast_b + par * 8)
            }
            if gp_count(rets) == 1 && ty_kind(gp_type_1(rets)) == TYK_STREAM { mut g_ge_u = ty_of(gp_type_1(rets)) }
            if streams == 1 && g_ge_u != 0 {
                mut r = 2
            } else if streams == 0 {
                mut t = gp_type_1(p)
                if ty_kind(t) == TYK_CHAN {
                    mut g_ge_t = ty_of(t)
                    mut p = __mem_load(g_ast_b + p * 8)
                    if g_ge_u != 0 {
                        mut r = 1
                    } else if p > 0 && ty_kind(gp_type_1(p)) == TYK_CHAN {
                        mut g_ge_u = ty_of(gp_type_1(p))
                        mut p = __mem_load(g_ast_b + p * 8)
                        mut r = 1
                    }
                }
                mut g_ge_vals = p
            }
            if r == 2 {
                // the arguments are the parameters that are no stream
                mut g_ge_vals = 0
                mut par = p
                let last: i64 = 0
                while par > 0 {
                    mut t = __mem_load(g_ast_a + __mem_load(g_ast_a + par * 8) * 8)
                    if ty_kind(t) != TYK_STREAM {
                        mut nout = emit_stmtlist(__mem_load(g_ast_a + par * 8), 0)
                        if g_ge_vals == 0 { mut g_ge_vals = nout } else { __mem_store(g_ast_b + last * 8, nout) }
                        mut last = nout
                    }
                    mut par = __mem_load(g_ast_b + par * 8)
                }
                mut r = 1
            }
        } else if gp_count(p) == 1 && gp_count(rets) == 1 {
            // a function of one value
            mut g_ge_t = gp_type_1(p)
            mut g_ge_u = gp_type_1(rets)
            mut r = 1
        }
    }
}

// The text of one call, number k, of graph_eval for the node name, behind
// the text so far t.
fn ge_text(t: string, k: i64, name: string) (r: string)
{
    let tn: string = 0
    let un: string = 0
    let ks: string = 0
    let ps: string = 0
    let as: string = 0
    let p: i64 = 0
    let par: i64 = 0
    let j: i64 = 0
    mut tn = ty_name(g_ge_t)
    mut un = ty_name(g_ge_u)
    mut ks = int_text(k)
    // the arguments as parameters, and their names
    mut ps = ""
    mut as = ""
    mut p = g_ge_vals
    while p > 0 {
        mut par = __mem_load(g_ast_a + p * 8)
        mut ps = str_join(str_join(str_join(str_join(ps, ", graph__a"), int_text(j)), ": "), ty_name(__mem_load(g_ast_a + par * 8)))
        if j > 0 { mut as = str_join(as, ", ") }
        mut as = str_join(str_join(as, "graph__a"), int_text(j))
        mut j = j + 1
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut r = t
    mut r = str_join(str_join(str_join(str_join(str_join(r, "coro graph__ev_feed"), ks), "(xs: ["), tn), "]) (r: stream<")
    mut r = str_join(str_join(r, tn), "> ) { for v in xs { yield v } }\n")
    mut r = str_join(str_join(str_join(str_join(str_join(r, "coro graph__ev_take"), ks), "(from: stream<"), un), ">, at: i64) { let n: i64 = 0 let room: i64 = 16 let p: [")
    mut r = str_join(str_join(str_join(str_join(r, un), "] = make(["), un), "], 16) for v in from { if n == room { let q: [")
    mut r = str_join(str_join(str_join(str_join(r, un), "] = make(["), un), "], room * 2) for i in 0..n { mut q[i] = p[i] } free(p) mut p = q mut room = room * 2 } mut p[n] = v mut n = n + 1 } let out: [")
    mut r = str_join(str_join(str_join(str_join(r, un), "] = make(["), un), "], n) for i in 0..n { mut out[i] = p[i] } free(p) __mem_store(at, out.ptr) __mem_store(at + 8, n) }\n")
    mut r = str_join(str_join(str_join(str_join(str_join(r, "graph graph__ev_g"), ks), "(xs: ["), tn), "], at: i64")
    mut r = str_join(str_join(str_join(str_join(str_join(r, ps), ") { graph__ev_feed"), ks), "(xs) |> "), name)
    mut r = str_join(str_join(str_join(str_join(str_join(r, "("), as), ") |> graph__ev_take"), ks), "(at) }\n")
    mut r = str_join(str_join(str_join(str_join(str_join(r, "fn graph__ev"), ks), "(xs: ["), tn), "]")
    mut r = str_join(str_join(str_join(str_join(r, ps), ") (r: ["), un), "]) { let at: i64 = __malloc(16) let e: i64 = graph__ev_g")
    mut r = str_join(str_join(r, ks), "(xs, at")
    if j > 0 { mut r = str_join(str_join(r, ", "), as) }
    mut r = str_join(str_join(str_join(r, ") mut r = view(["), un), "], __mem_load(at), __mem_load(at + 8)) mut e = __release(at, 16) }\n")
}

// After the files of the program are read: the text for every call of
// graph_eval, read as a file of the program, and the calls go to it.
fn ge_read() (r: i64)
{
    let saved_src: i64 = 0
    let saved_size: i64 = 0
    let saved_pos: i64 = 0
    let saved_tok_idx: i64 = 0
    let saved_line: i64 = 0
    let saved_start_line: i64 = 0
    let saved_file: i64 = 0
    let warned: i64 = 0
    let text: string = ""
    let n: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let args: i64 = 0
    let a0: i64 = 0
    let a1: i64 = 0
    let gargs: i64 = 0
    let name: string = 0
    let ok: i64 = 0
    mut r = 0
    // the graph read last has its record
    if g_gp_graphs > 0 { mut r = gp_keep() }
    while i < g_ge_n {
        mut nd = __mem_load(g_ge_calls + i * 8)
        mut args = __mem_load(g_ast_a + nd * 8)
        mut ok = 0
        if gp_count(args) == 2 {
            mut a0 = __mem_load(g_ast_a + args * 8)
            mut a1 = __mem_load(g_ast_a + __mem_load(g_ast_b + args * 8) * 8)
            mut gargs = 0
            if __mem_load(g_ast_kind + a0 * 8) == ND_CALL {
                mut name = __mem_load(g_ast_val + a0 * 8)
                mut gargs = __mem_load(g_ast_a + a0 * 8)
                mut ok = 1
            }
            if __mem_load(g_ast_kind + a0 * 8) == ND_IDENT {
                mut name = __mem_load(g_ast_val + a0 * 8)
                mut ok = 1
            }
        }
        if ok == 0 {
            mut r = error_at(ast_line(nd), "graph_eval(NODE(ARGUMENTS), VALUES) runs a graph, a coroutine or a function on the values of a slice", 0)
        } else if ge_node(name) == 0 {
            mut r = error_at(ast_line(nd), "graph_eval runs a graph, a coroutine or a function that reads one edge and writes one, and this is none", name)
        } else if gp_count(gargs) != gp_count(g_ge_vals) {
            mut r = error_at(ast_line(nd), "the arguments of the node of graph_eval do not fit its parameters", name)
        } else {
            mut text = ge_text(text, i, name)
            put_name(nd, str_join("graph.ev", int_text(i)))
            put_a(nd, emit_stmtlist(a1, gargs))
        }
        mut i = i + 1
    }
    while __byte_load(text, n) != 0 {
        mut n = n + 1
    }
    if n > 0 {
        mut saved_src = g_src
        mut saved_size = g_size
        mut saved_pos = g_pos
        mut saved_tok_idx = g_tok_idx
        mut saved_line = g_line
        mut saved_start_line = g_tok_start_line
        mut g_src = text + 0
        mut g_size = n
        mut g_pos = 0
        mut g_line = 1
        mut g_tok_start_line = 1
        mut saved_file = file_add("graph_eval")
        mut g_tok_idx = g_tok_count
        mut i = g_tok_count
        mut r = lex()
        // graph__NAME is graph.NAME, a name of the compiler (gp_text)
        while i < g_tok_count {
            if __mem_load(g_tok_type + i * 8) == TK_IDENT {
                mut name = __mem_load(g_tok_val + i * 8)
                if uri_starts_with(name, "graph__") == 1 { __mem_store(g_tok_val + i * 8, str_join("graph.", name + 7) + 0) }
            }
            mut i = i + 1
        }
        // the text is the compiler's, which calls builtins
        mut warned = g_bi_warned
        mut g_bi_warned = 1
        mut r = parse_program()
        mut g_bi_warned = warned
        mut g_cur_file = saved_file
        mut g_src = saved_src
        mut g_size = saved_size
        mut g_pos = saved_pos
        mut g_tok_idx = saved_tok_idx
        mut g_line = saved_line
        mut g_tok_start_line = saved_start_line
    }
    mut r = 0
}
