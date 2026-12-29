// alang self-hosting compiler: lexer, parser and DFVM emitter.
// Reads an alang source file and writes DFVM assembly (dfvm/ASSEMBLY.md),
// or DFVM bytecode with --dfvm.  Machine code, object files and
// executables are made from the assembly by the DFVM assembler
// (selfhost/dfvm_as.al).  --run-dfvm runs a bytecode file in the
// interpreter (parser/interp.al).  --emit-graph writes the graph of
// the program as JSON instead (tools/graphview/FORMAT.md), --emit-vc the
// claims of its contracts for an SMT solver (SMT-LIB 2), and --verify runs
// the solver and builds with its answers.  --test builds the tests of the
// program (test fn) and, without an output file, runs them.
//
// The program has no libc and holds no system call number: it reads,
// writes, allocates and starts the solver of --verify with the system
// calls that DFVM assembly has by name (__os_read, __os_write, __os_fork,
// ...; dfvm/ASSEMBLY.md), and it writes the same DFVM assembly whatever
// system the program is for.  The DFVM assembler knows the systems.
//
// The seed (selfhost/seed.sh), the compiler and the assembler of the
// commit that selfhost/SEED names, builds the first compiler of this
// source, so it uses only what the seed's compiler knows.  Until the tag
// c-bootstrap the C bootstrap built it, and the code still keeps to what
// that compiler knew: types and values on every let, results named in the
// signature, memory through __mem_load and __mem_store.
//
// The source is in this file and in the files of selfhost/parser/, which
// it takes in with import in this order.  An import is the text of the
// file in its place, so all of them are one program with one set of names.
// Each file has one or more parts, which start with a line "// === NAME":
//   parser/names.al          Names of numbers
//   parser/base.al           Globals of the command line and of routes; The
//                            system: files, memory, output; Globals
//   parser/lexer.al          Lexer; Float literals: the bits of the nearest
//                            float; Tokens
//   parser/tree.al           Syntax tree nodes; Types
//   parser/generics.al       Generics
//   parser/methods.al        Methods
//   parser/parse.al          Bools: bool or integer, for the ! operator;
//                            Closures; Expressions (precedence climbing);
//                            Statements and blocks; Functions; Constants
//                            and globals
//   parser/graphs.al         Graphs
//   parser/graph_check.al    Graphs: checks, ports and hosts
//   parser/graph_parts.al    Graphs: parts of the library and routes as
//                            nodes
//   parser/graph_write.al    Graphs: the function of a graph
//   parser/program.al        Imports, modules, extern and export, structs
//                            and enums; Errors; Routes, pipelines and the
//                            program; Tables of the program: variables,
//                            structs, globals, enums; Variable table; Name
//                            table; Parameter lists and other helpers on
//                            the syntax tree; Start-up and parsing
//   parser/prelude.al        The prelude
//   parser/format.al         Formatting
//   parser/patterns.al       Patterns
//   parser/select.al         Select
//   parser/testing.al        Test functions, Graphs on given values
//   parser/emit.al           DFVM output: strings, bytecode and the
//                            function table; DFVM assembly text; Builtins;
//                            Instructions; Functions, slots and globals in
//                            the output; Types of expressions
//   parser/check.al          Names and types
//   parser/emit_expr.al      Closures in the output; Expressions in the
//                            output; Calls; Branches and loops; Values of
//                            several words; Places; Slices; Enums and match
//   parser/emit_stmt.al      Statements in the output; Kernel functions;
//                            Routes in DFVM output; The program in the
//                            output; The output file
//   parser/turns.al          Turns of a loop
//   parser/interp.al         The interpreter (--run-dfvm); Floats of the
//                            interpreter
//   parser/graph_export.al   The graph of the program (--emit-graph)
//   parser/deadlock.al       Graphs that wait for ever
//   parser/repeat.al         Graphs that repeat
//   parser/memo.al           Memo
//   parser/needs.al          Hosts that a node needs
//   parser/secrets.al        Secrets and time
//   parser/prove.al          Proof obligations (--emit-vc)
// and in this file: The command line.

import "parser/names.al"
import "parser/base.al"
import "parser/lexer.al"
import "parser/tree.al"
import "parser/generics.al"
import "parser/methods.al"
import "parser/parse.al"
import "parser/graphs.al"
import "parser/graph_check.al"
import "parser/graph_parts.al"
import "parser/graph_write.al"
import "parser/program.al"
import "parser/prelude.al"
import "parser/format.al"
import "parser/patterns.al"
import "parser/select.al"
import "parser/testing.al"
import "parser/emit.al"
import "parser/check.al"
import "parser/emit_expr.al"
import "parser/emit_stmt.al"
import "parser/turns.al"
import "parser/interp.al"
import "parser/graph_export.al"
import "parser/deadlock.al"
import "parser/repeat.al"
import "parser/memo.al"
import "parser/needs.al"
import "parser/secrets.al"
import "parser/prove.al"

// === The command line ===

fn do_dfvm_codegen(func_list: i64) (r: i64)
{
    mut g_dfvm = malloc(96)
    mut g_dfvm_code_cap = 1048576
    __mem_store(g_dfvm, malloc(g_dfvm_code_cap))
    __mem_store(g_dfvm + 8, 0)
    // room for 65536 functions (dfvm_fn_add checks)
    __mem_store(g_dfvm + 72, malloc(1048576))
    __mem_store(g_dfvm + 80, 0)
    mut g_dfvm_fn_map = eg_mnew()
    mut g_dfvm_str_buf = malloc(1048576)
    // the first byte belongs to no string, so that 0 is the place of none
    mut g_dfvm_str_buf_pos = 1
    mut g_dfvm_fix = malloc(1048576)
    mut g_dfvm_fix_count = 0
    mut g_dfvm_brk = malloc(8192)
    mut g_dfvm_brk_n = 0
    mut g_dfvm_cont = malloc(8192)
    mut g_dfvm_cont_n = 0
    mut g_dfvm_loop = 0
    mut g_dfvm_last = 0
    mut g_da_cap = 1048576
    mut g_da_buf = malloc(g_da_cap)
    mut g_da_pos = 0
    mut g_da_labels = 0
    mut r = dfvm_all_funcs(func_list)
    mut g_dfvm_stmt_line = 0
    mut r = 0
}

// The compiler writes DFVM assembly, or DFVM bytecode with --dfvm.  Machine
// code, object files and executables are the DFVM assembler's work
// (selfhost/dfvm_as.al).
fn do_codegen() (r: i64)
{
    let run: i64 = 0
    // parser --test without an output file runs the tests (test_run)
    if g_test_on == 1 && g_out_arg == 0 && g_dfvm_text == 1 {
        mut g_out_arg = test_tmp_path()
        mut run = 1
    }
    if g_test_on == 1 && g_no_contracts == 1 {
        mut r = compile_error("--test runs the asserts of the tests, which --no-contract-check leaves out", 0)
    }
    mut r = ck_program()
    if (g_vc_proofs != 0 || g_vc_verify != 0) && g_compile_errors == 0 {
        if g_no_contracts == 1 {
            mut r = vc_error("--proofs and --verify do not go together with --no-contract-check: a proof takes the contracts that it does not prove as checked", 0)
        } else {
            mut r = vc_program()
            if g_vc_verify != 0 {
                mut r = vc_verify()
            } else {
                mut r = vc_answers(g_vc_proofs)
            }
        }
    }
    // The code of a program with an error is not made: it would give a
    // second message for most mistakes.
    if g_compile_errors == 0 {
        mut r = init_codegen()
        mut r = do_dfvm_codegen(g_func_list)
    }
    if g_out_arg == 0 {
        mut r = compile_error("no output file", 0)
    }
    // After an error no output is written, so a build script cannot pick
    // up a broken file.
    if g_compile_errors == 0 {
        if g_dfvm_text == 1 {
            mut r = write_dfvm_asm(g_out_arg)
        } else {
            mut r = write_dfvm(g_out_arg)
        }
        if run == 1 { mut r = test_run(g_out_arg) }
    }
    mut r = 0
}

// --emit-graph: the graph of the program (eg_build), written when the
// program compiles; its DFVM assembly is made but not written.
// For --emit-graph, which reads the program before its types are found:
// the calls of the names without __ of builtins (ck_public_name) become
// calls of the builtins first, unless the program has a function of the
// name.
fn public_names_all() (r: i64)
{
    let nd: i64 = 0
    let name: i64 = 0
    mut r = 0
    while nd < g_ast_count {
        if ast_kind(nd) == ND_CALL {
            mut name = ast_val(nd)
            if name != 0 {
                if gp_function(name) == 0 { mut r = ck_public_name(nd, name, ast_a(nd)) }
            }
        }
        mut nd = nd + 1
    }
    mut r = 0
}

fn do_graph(path: i64) (r: i64)
{
    mut r = public_names_all()
    mut r = eg_build(path)
    mut r = ck_program()
    // with --verify or --proofs, what the prover says of each claim
    if (g_vc_proofs != 0 || g_vc_verify != 0) && g_compile_errors == 0 && g_out_arg != 0 {
        mut r = vc_program()
        if g_vc_verify != 0 {
            mut r = vc_verify()
        } else {
            mut r = vc_answers(g_vc_proofs)
        }
    }
    if g_compile_errors == 0 {
        mut r = init_codegen()
        mut r = do_dfvm_codegen(g_func_list)
    }
    if g_out_arg == 0 {
        mut r = compile_error("no output file", 0)
    }
    if g_compile_errors == 0 {
        mut r = eg_checks()
        mut r = eg_write(g_out_arg)
    }
    mut r = 0
}

// One option of the command line.  The compiler has no option for the
// system or the processor a program is for: its DFVM assembly is the same
// for all of them, and the DFVM assembler takes --target and the
// processor.
fn compiler_option(arg: i64) (r: i64)
{
    let known: i64 = 0
    let n: i64 = 0
    mut known = 0
    // DFVM assembly is what the compiler writes; the option is still
    // accepted.
    if my_str_eq(arg, "--emit-dfvm-asm") == 1 {
        mut known = 1
    }
    if my_str_eq(arg, "--dfvm") == 1 {
        mut g_dfvm_text = 0
        mut known = 1
    }
    if my_str_eq(arg, "--run-dfvm") == 1 {
        mut g_dfvm = 2
        mut known = 1
    }
    // the claims of the contracts for an SMT solver instead of the DFVM
    // assembly (=== Proof obligations ===)
    if my_str_eq(arg, "--emit-vc") == 1 {
        mut g_emit_vc = 1
        mut known = 1
    }
    // the answers of the solver to those claims (alang-verify): what is
    // proved is not checked when the program runs
    if vc_line_starts(arg, arg + 9, "--proofs=") == 1 {
        mut g_vc_proofs = arg + 9
        mut known = 1
    }
    if my_str_eq(arg, "--strict-proofs") == 1 {
        mut g_vc_strict = 1
        mut known = 1
    }
    // the compiler runs the solver itself, and builds with its answers
    if my_str_eq(arg, "--verify") == 1 {
        mut g_vc_verify = 1
        mut known = 1
    }
    if vc_line_starts(arg, arg + 9, "--verify=") == 1 {
        mut g_vc_verify = arg + 9
        mut known = 1
    }
    if vc_line_starts(arg, arg + 10, "--timeout=") == 1 {
        mut g_vc_timeout = 0
        mut n = arg + 10
        while __byte_load(n, 0) >= '0' && __byte_load(n, 0) <= '9' {
            mut g_vc_timeout = g_vc_timeout * 10 + __byte_load(n, 0) - 48
            mut n = n + 1
        }
        if __byte_load(n, 0) != 0 || g_vc_timeout == 0 { mut r = compile_error("--timeout takes the seconds of the solver for a claim, a number above 0", arg) }
        mut known = 1
    }
    // the tests of the program instead of the program (=== Test
    // functions ===)
    if my_str_eq(arg, "--test") == 1 {
        mut g_test_on = 1
        mut known = 1
    }
    // the graph of the program instead of its DFVM assembly
    if my_str_eq(arg, "--emit-graph") == 1 {
        mut g_emit_graph = 1
        mut known = 1
    }
    // runs of functions in a graph as one node, unless --fuse=0
    if my_str_eq(arg, "--fuse=0") == 1 {
        mut g_gp_nofuse = 1
        mut known = 1
    }
    // Divisors and the indexes of slices are checked unless these are
    // given.
    if my_str_eq(arg, "--no-div-check") == 1 {
        mut g_no_div = 1
        mut known = 1
    }
    if my_str_eq(arg, "--no-bounds-check") == 1 {
        mut g_no_bounds = 1
        mut known = 1
    }
    // requires, ensures, invariant and assert are checked unless this is
    // given
    if my_str_eq(arg, "--no-contract-check") == 1 {
        mut g_no_contracts = 1
        mut known = 1
    }
    if known == 0 {
        mut known = 2
        if my_str_eq(arg, "--exec") == 1 { mut known = 3 }
        if my_str_eq(arg, "--elf") == 1 { mut known = 3 }
        if my_str_eq(arg, "--mach-o") == 1 { mut known = 3 }
        if my_str_eq(arg, "--target=macos") == 1 { mut known = 4 }
        if my_str_eq(arg, "--target=linux") == 1 { mut known = 4 }
        if my_str_eq(arg, "--target=freebsd") == 1 { mut known = 4 }
        if my_str_eq(arg, "--x86-64") == 1 { mut known = 4 }
        if my_str_eq(arg, "--aarch64") == 1 { mut known = 4 }
    }
    if known == 2 {
        mut r = compile_error("unknown option", arg)
    }
    if known == 3 {
        mut r = compile_error("the compiler writes DFVM assembly only; dfvm-as makes the object file (--object) or the executable (--exec) from it", arg)
    }
    if known == 4 {
        mut r = compile_error("the compiler writes the same DFVM assembly for every system and processor; give this option to dfvm-as", arg)
    }
    mut r = 0
}

fn run_compiler(argv_ptr: i64) (r: i64)
{
    let arg1_ptr: i64 = 0
    let status: i64 = 0
    let i: i64 = 0
    let arg_ptr: i64 = 0
    mut i = 1
    mut arg1_ptr = 0
    mut g_test_self = __mem_load(argv_ptr)
    while i < 100 {
        mut arg_ptr = __mem_load(argv_ptr + i * 8)
        if arg_ptr == 0 {
            mut g_envp = argv_ptr + (i + 1) * 8
            mut i = 100
        }
        if arg_ptr != 0 {
            if __byte_load(arg_ptr, 0) == '-' {
                mut r = compiler_option(arg_ptr)
            } else if arg1_ptr == 0 {
                mut arg1_ptr = arg_ptr
            } else if g_out_arg == 0 {
                mut g_out_arg = arg_ptr
            } else {
                mut r = compile_error("the compiler takes one program and the name of one output file", arg_ptr)
            }
        }
        mut i = i + 1
    }
    if g_compile_errors == 0 {
        if g_dfvm == 2 {
            mut r = dfvm_run_file(arg1_ptr)
        } else {
            mut status = do_parse(arg1_ptr)
            if status == 0 {
                if g_emit_graph == 1 {
                    mut r = do_graph(arg1_ptr)
                } else if g_emit_vc == 1 {
                    mut r = do_vc()
                } else {
                    mut r = do_codegen()
                }
            }
        }
    }
    if g_syntax_errors > 0 { mut r = tools_note() }
    // The exit status: 1 after any reported error, otherwise 0.
    mut r = 0
    if g_compile_errors > 0 || g_test_status != 0 {
        mut r = 1
    }
}

// The value of the variable name of the environment ("NAME=value"), or 0.
fn env_value(name: string) (r: i64)
{
    let p: i64 = 0
    let e: i64 = 0
    let i: i64 = 0
    let same: i64 = 0
    mut r = 0
    mut p = g_envp
    if p != 0 {
        mut e = __mem_load(p)
        while e != 0 {
            mut same = 1
            mut i = 0
            // reads no byte behind either text: a byte of name that is
            // not 0 is compared with the byte of e there, which ends the
            // loop when e ends first
            while same == 1 && __byte_load(name, i) != 0 {
                if __byte_load(e, i) != __byte_load(name, i) { mut same = 0 } else { mut i = i + 1 }
            }
            if same == 1 {
                if __byte_load(e, i) == '=' { mut r = e + i + 1 }
            }
            mut p = p + 8
            mut e = __mem_load(p)
            if r != 0 { mut e = 0 }
        }
    }
}

// The size of the file at path, or -1.
fn file_size(path: i64) (r: i64)
{
    let fd: i64 = 0
    let e: i64 = 0
    mut r = -1
    mut fd = __os_open(path, 0)
    if fd >= 0 {
        mut r = __os_seek(fd, 0, 2)
        mut e = __os_close(fd)
    }
}

// The bytes of the source of the compiler in the repository home: those
// of selfhost/parser.al and of the files that it imports (its lines
// import "parser/NAME.al").  -1 when one of them is not there.
fn source_size(home: string) (r: i64)
{
    let fd: i64 = 0
    let text: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let one: i64 = 0
    let name: string = 0
    let root: string = 0
    mut root = str_join(home, "/selfhost/parser.al")
    mut r = file_size(root + 0)
    if r >= 0 {
        mut fd = __os_open(root + 0, 0)
        mut text = read_whole(fd)
        mut n = g_read_size
        mut k = __os_close(fd)
        while i < n && r >= 0 {
            if uri_starts_with(text + i, "import \"") == 1 && (i == 0 || __byte_load(text, i - 1) == '\n') {
                mut i = i + 8
                mut j = i
                while j < n && __byte_load(text, j) != '"' && __byte_load(text, j) != '\n' { mut j = j + 1 }
                mut name = malloc(j - i + 8)
                mut k = 0
                while i + k < j {
                    __byte_store(name, k, __byte_load(text, i + k))
                    mut k = k + 1
                }
                mut one = file_size(str_join(str_join(home, "/selfhost/"), name) + 0)
                if one < 0 { mut r = -1 } else { mut r = r + one }
                mut i = j
            }
            mut i = i + 1
        }
    }
}

// After a syntax error, when the compiler is the one of an installation
// (docs/guide/install.sh: ALANG_COMPILER is PREFIX/bin/parser, and
// PREFIX/SOURCE has the size of the source it was built from,
// source_size): when the source in ALANG_HOME has another size now, the
// tools are older (or newer) than the sources and the guide, and a word
// that the guide shows may be one this compiler does not know.  Says so
// once.
fn tools_note() (r: i64)
{
    let home: i64 = 0
    let comp: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let cut: i64 = 0
    let buf: i64 = 0
    let fd: i64 = 0
    let built: i64 = 0
    let now: i64 = 0
    let src: string = 0
    mut r = 0
    mut home = env_value("ALANG_HOME")
    mut comp = env_value("ALANG_COMPILER")
    if home != 0 && comp != 0 {
        // PREFIX/bin/parser: PREFIX is in front of the last two /
        while __byte_load(comp, n) != 0 { mut n = n + 1 }
        mut i = n - 1
        mut cut = 0
        while i > 0 && cut < 2 {
            if __byte_load(comp, i) == '/' { mut cut = cut + 1 }
            if cut < 2 { mut i = i - 1 }
        }
        if cut == 2 {
            mut src = malloc(i + 8)
            mut n = 0
            while n < i {
                __byte_store(src, n, __byte_load(comp, n))
                mut n = n + 1
            }
            __byte_store(src, n, 0)
            mut src = str_join(src, "/SOURCE")
            mut buf = malloc(64)
            mut fd = __os_open(src + 0, 0)
            if fd >= 0 {
                mut n = __os_read(fd, buf, 63)
                mut i = __os_close(fd)
                mut built = 0
                mut i = 0
                while i < n && __byte_load(buf, i) >= '0' && __byte_load(buf, i) <= '9' {
                    mut built = built * 10 + __byte_load(buf, i) - 48
                    mut i = i + 1
                }
                mut now = source_size(home)
                if built > 0 && now >= 0 && now != built {
                    mut r = err_puts("note: the compiler in ")
                    mut r = err_puts(comp)
                    mut r = err_puts(" was built from other sources than ")
                    mut r = err_puts(home)
                    mut r = err_puts(" has now; if the guide shows what is refused here, run docs/guide/install.sh again")
                    mut r = err_newline()
                }
            }
        }
    }
    mut r = 0
}

fn main(args: [string]) (r: i64)
{
    // When running as Linux init (no arguments), use default paths
    if args.len <= 1 {
        let status: i64 = 0
        mut status = do_parse("/input.al")
        if status == 0 {
            mut g_out_arg = "/output.dfasm"
            mut r = do_codegen()
        }
        mut r = 0
    } else {
        mut r = run_compiler(args.ptr)
    }
}
