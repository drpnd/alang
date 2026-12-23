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
