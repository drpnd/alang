// alang self-hosting compiler: lexer, parser and DFVM emitter.
// Reads an alang source file and writes DFVM assembly (dfvm/ASSEMBLY.md),
// or DFVM bytecode with --dfvm.  Machine code, object files and
// executables are made from the assembly by the DFVM assembler
// (selfhost/dfvm_as.al).  --run-dfvm runs a bytecode file in the
// interpreter at the end of this file.  --emit-graph writes the graph of
// the program as JSON instead (tools/graphview/FORMAT.md), --emit-vc the
// claims of its contracts for an SMT solver (SMT-LIB 2).
//
// The program has no libc and holds no system call number: it reads,
// writes and allocates with the system calls that DFVM assembly has by
// name (__os_read, __os_write, ...; dfvm/ASSEMBLY.md), and it writes the
// same DFVM assembly whatever system the program is for.  The DFVM
// assembler knows the systems.
//
// The seed (selfhost/seed.sh), the compiler and the assembler of the
// commit that selfhost/SEED names, builds the first compiler of this
// source, so it uses only what the seed's compiler knows.  Until the tag
// c-bootstrap the C bootstrap built it, and the code still keeps to what
// that compiler knew: types and values on every let, results named in the
// signature, memory through __mem_load and __mem_store.
//
// The parts of this file, in order (each starts with a line "// === NAME"):
//   globals of the command line and of routes; the system: files,
//   memory, output; globals; lexer; float literals;
//   tokens; syntax tree nodes; types and slices; bools; closures;
//   expressions; statements and blocks; functions; constants and
//   globals; graphs; imports, modules, extern and export,
//   structs and enums; errors; routes, pipelines and the program;
//   tables of the program (variables, types, structs, globals, names,
//   enums); start-up and parsing;
//   DFVM output: strings, bytecode and the function table; DFVM assembly
//   text; builtins; instructions; functions, slots and globals; types of
//   expressions; names and types, the pass that checks the program;
//   closures; expressions; calls; branches and loops; values of several
//   words (slices and structs) and their way through the heap; places
//   (variables, fields, elements, addresses) and struct values; slices;
//   enums and match; statements; kernel functions; routes; the
//   program; the output file; the interpreter (--run-dfvm) and its
//   floats; the graph of the program (--emit-graph); the proof
//   obligations of the contracts (--emit-vc); the command line.

// === Globals of the command line and of routes ===

// The output path: the second argument that is not a flag (the first is
// the source file), wherever the flags stand.
let g_out_arg: string = 0

let g_route_name: string = 0
let g_route_count: i64 = 0
let g_route_state: i64 = 0
let g_route_tok: i64 = 0    // for every route 64 words: the first token of
                            //   the condition of each arm, 0 without one

// === The system: files, memory, output ===
//
// Wrappers with the names and arguments of the C library, so that the
// code reads as it did when the compiler was linked with it.

// sys_write(fd, buf, len) -> bytes written
fn sys_write(fd: i64, buf: string, len: i64) (r: i64)
{
    mut r = __os_write(fd, buf, len)
}

// sys_read(fd, buf, len) -> bytes read
fn sys_read(fd: i64, buf: i64, len: i64) (r: i64)
{
    mut r = __os_read(fd, buf, len)
}

// sys_close(fd) -> 0 on success
fn sys_close(fd: i64) (r: i64)
{
    mut r = __os_close(fd)
}

// sys_exit(code)
fn sys_exit(code: i64) (r: i64)
{
    mut r = __os_exit(code)
}

// malloc replacement: zero-filled memory from the kernel
fn malloc(size: i64) (ptr: i64)
{
    mut ptr = __os_alloc(size)
}

// A table of n bytes (a multiple of 8) at p moved to new memory of twice
// the size; the new half is 0.
fn grow_table(p: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut r = malloc(n * 2)
    mut i = 0
    while i < n {
        __mem_store(r + i, __mem_load(p + i))
        mut i = i + 8
    }
}

// The whole file open as fd, at the address returned, with a zero byte
// behind it; its size is in g_read_size.
let g_read_size: i64 = 0
fn read_whole(fd: i64) (r: i64)
{
    let cap: i64 = 0
    let n: i64 = 0
    let got: i64 = 0
    mut cap = 1048576
    mut r = malloc(cap)
    mut got = sys_read(fd, r, cap - 1)
    while got > 0 {
        mut n = n + got
        if n == cap - 1 {
            mut r = grow_table(r, cap)
            mut cap = cap * 2
        }
        mut got = sys_read(fd, r + n, cap - 1 - n)
    }
    mut g_read_size = n
}

// fopen replacement -> fd.  Mode "r" opens the file for reading; mode "w"
// makes a new file for writing (an old one is emptied) with the
// permissions 0644 (420).
fn fopen(path: string, mode: string) (fp: i64)
{
    // Check first byte of mode string: 'w' = 119
    if __byte_load(mode, 0) == 119 {
        mut fp = __os_create(path, 420)
    } else {
        mut fp = __os_open(path, 0)
    }
}

// fclose replacement: close(fd)
fn fclose(fd: i64) (r: i64)
{
    let res: i64 = 0
    mut res = sys_close(fd)
    mut r = 0
}

// fread replacement: read(fd, buf, count) -> bytes read
fn fread(buf: i64, size: i64, count: i64, fp: i64) (r: i64)
{
    mut r = sys_read(fp, buf, count)
}

// puts replacement: write(1, s, strlen(s)) to stdout
// Uses a simple strlen loop inline
fn puts(s: string) (r: i64)
{
    let len: i64 = 0
    mut len = 0
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
    let res: i64 = 0
    mut res = sys_write(1, s, len)
    mut r = 0
}

// === Globals ===


// The syntax errors (unexpected), and the environment of the compiler
// (behind the arguments), for the note of tools_note.
let g_syntax_errors: i64 = 0
let g_envp: i64 = 0
let g_src: i64 = 0
let g_size: i64 = 0
let g_pos: i64 = 0
let g_line: i64 = 1

// Token storage (i64 per entry, two arrays)
let g_tok_type: i64 = 0
let g_tok_val: i64 = 0
let g_tok_count: i64 = 0
let g_tok_idx: i64 = 0
// where each token starts: the number of its file * 2^24 + the line (a
// "place", see where_now and line_of)
let g_tok_line: i64 = 0
let g_tok_start_line: i64 = 1
// Where each token is in its file, in bytes: its first byte and the byte
// after it (for --emit-graph, whose editor changes the text there).
let g_tok_pos: i64 = 0
let g_tok_end: i64 = 0
let g_tok_start_pos: i64 = 0
let g_compile_errors: i64 = 0

// What the source declares as bool, for the ! operator (see is_bool_node).
// Functions whose result is declared bool, globals declared bool, and the
// names declared so far in the function being parsed, each with a 1 when
// it is a bool.  The first two are filled by bool_prescan before a file is
// parsed, so the order of the declarations does not matter.
let g_bool_fn: i64 = 0
let g_bool_fn_count: i64 = 0
let g_bool_glob: i64 = 0
let g_bool_glob_count: i64 = 0
let g_bool_var: i64 = 0
let g_bool_var_is: i64 = 0
let g_bool_var_count: i64 = 0

// String pool for identifiers/strings
let g_str_pool: i64 = 0
let g_str_pos: i64 = 0
let g_glob_name: i64 = 0
let g_glob_off: i64 = 0
let g_glob_val: i64 = 0
let g_glob_float: i64 = 0
let g_glob_count: i64 = 0
let g_glob_cap: i64 = 512      // room in the tables of globals (glob_add)
// const_eval: 0 while the expression is a constant, else why it is not
let g_const_bad: i64 = 0
// const_eval: globals with an index below this one may be used
let g_const_limit: i64 = 0
let g_closure_counter: i64 = 0
let PIPE_CODE: i64 = 31862
let g_is_coro: i64 = 0
// 1 for every syntax node of a function declared with `kernel fn`: a byte
// for each node.
let g_kern_node: i64 = 0
// The functions of the host that the program declares (extern fn), in a
// list like g_func_list: each node is a function without a body.  See
// dfvm_ext_node.  g_ext_used has a 1 for every node that the program
// calls, and g_exp_node one for every function marked export.
let g_ext_list: i64 = 0
let g_ext_used: i64 = 0
let g_exp_node: i64 = 0
let g_exp_count: i64 = 0

// The types that the program writes down, by their numbers (see "Types"):
// the kind of each, what it is made of, its name; and the places that
// name a struct or an enum, 16 bytes each, for ty_resolve.
let g_ty_kind: i64 = 0
let g_ty_a: i64 = 0
let g_ty_name: i64 = 0
let g_ty_n: i64 = 64
let g_ty_cap: i64 = 8192        // room in the tables (ty_new)
let g_ty_use: i64 = 0
let g_ty_use_n: i64 = 0
let g_ty_use_cap: i64 = 4096
let g_tp: i64 = 0               // the type parameters <T, U> of the
let g_tp_n: i64 = 0             //   declaration being read

// Syntax tree nodes (parallel arrays, indexed by the number of the node)
// Node kinds: 1=INT 2=STR 3=IDENT 4=CALL 5=BINOP 6=UNOP 7=FIELD
//   8=INDEX 9=ASSIGN 10=LET 11=IF 12=WHILE 13=FOR 14=RETURN
//   15=BREAK 16=CONTINUE 17=MATCH 18=CASE 19=FUNC 20=STMTLIST
//   21=PARAM 23=YIELD 24=FUNC of a coroutine 25=AWAIT 26=FLOAT
//   27=CLOSURE 28=what a closure has besides its body (parse_closure)
//   29=make([T], n) 30=view([T], a, n) 31=a part s[a..b]
//   32=let (a, b) = ... (22 is not used)
let g_ast_kind: i64 = 0
let g_ast_val: i64 = 0
let g_ast_a: i64 = 0
let g_ast_b: i64 = 0
let g_ast_c: i64 = 0
// the place each node comes from: file * 2^24 + line (ast_line)
let g_ast_line: i64 = 0
// the type of each expression + 1, once "Names and types" has found it
let g_ast_ty: i64 = 0
let g_ast_count: i64 = 0
let g_func_list: i64 = 0

// Where things are, for the graph of the program (--emit-graph): the
// paths of the files read (0 is the program, then the imports in the
// order they are read) and the file being read now; by syntax node of a
// function, and by global, file * 2^24 + the line of its first word; the
// type of each global as written (0 without one).  The graphs from
// source() to sink() keep their names and lines, the routes their lines.
let g_files: i64 = 0
let g_file_n: i64 = 0
let g_cur_file: i64 = 0
let g_fn_where: i64 = 0
// Contracts (see "Contracts" in === Functions ===): by syntax node of a
// function, its first contract (node 45), 0 without; while an ensures is
// read, 1 (old(X) is the value of X when the function started); the
// contracts 6 of the old values of the function being read, the last
// first; how many old values the program has.
let g_fn_contract: i64 = 0
let g_par_ens: i64 = 0
let g_par_olds: i64 = 0
let g_old_n: i64 = 0
let g_glob_where: i64 = 0
let g_glob_ty: i64 = 0
let g_route_where: i64 = 0
let g_gp_where: i64 = 0
let g_emit_graph: i64 = 0       // 1 with --emit-graph
let g_eg_caps: i64 = 0          // the capacities of __chan_create, 24
let g_eg_ncap: i64 = 0          //   bytes each: the expression, its place

// These are used above the parts they belong to, and are declared before
// their first use, as the C bootstrap wanted:
let g_err_place: i64 = 0        // the place of the last error (unexpected)
let g_par_depth: i64 = 0        // the open ( and [ of the block being read
let g_stmt_lead: i64 = 0        // - ( or [ that began a statement (check_used)
let g_dfvm_stmt_line: i64 = 0   // the line of the statement being written
let g_enum_n: i64 = 0           // the number of enums (parse_enum_decl)
let g_en_name: i64 = 0          // their names, from 1
let g_en_str: i64 = 0           //   as text, for messages
let g_en_line: i64 = 0          //   the lines of their declarations
let g_en_words: i64 = 0         //   the words of a value (en_words)
let g_kv_safe: i64 = 0          // see "Kernel functions"

// The fields of all structs, those of one struct one after the other: the
// name, the type and the offset in bytes (st_size finds it).
let g_sf_field: i64 = 0
let g_sf_ty: i64 = 0
let g_sf_off: i64 = 0
let g_sf_count: i64 = 0
let g_sf_cap: i64 = 8192       // room in the tables (sf_add)
// The structs: the name, the number of the first field, the number of
// fields, the line and the size in bytes (st_size; -1 not known yet).
let g_st_name: i64 = 0
let g_st_first: i64 = 0
let g_st_n: i64 = 0
let g_st_line: i64 = 0
let g_st_size: i64 = 0
let g_st_count: i64 = 0
let g_glob_init: i64 = 0       // the value of a global of a struct type

// Token types: 0=EOF 1=IDENT 2=INT 3=STR 4=OP 5=KW
// Keyword numbers: see check_keyword.

// === Lexer ===

fn is_alpha(c: i64) (r: i64)
{
    mut r = 0
    if c >= 65 {
        if c <= 90 { mut r = 1 }
    }
    if c >= 97 {
        if c <= 122 { mut r = 1 }
    }
    if c == 95 { mut r = 1 }
}

fn is_digit(c: i64) (r: i64)
{
    if c >= 48 { if c <= 57 { mut r = 1 } else { mut r = 0 } }
    else { mut r = 0 }
}

fn is_ident_char(c: i64) (r: i64)
{
    mut r = 0
    if is_alpha(c) == 1 { mut r = 1 }
    if is_digit(c) == 1 { mut r = 1 }
}

fn is_space(c: i64) (r: i64)
{
    if c == 32 { mut r = 1 } else {
        if c == 10 { mut r = 1 } else {
            if c == 9 { mut r = 1 } else { mut r = 0 }
        }
    }
}

fn peek(off: i64) (r: i64)
{
    mut r = 0
    let p: i64 = 0
    mut p = g_pos + off
    if p < g_size { mut r = __byte_load(g_src, p) }
}

fn next_ch() (r: i64)
{
    mut r = 0
    mut g_pos = g_pos + 1
    if g_pos < g_size {
        mut r = __byte_load(g_src, g_pos)
        if r == 10 { mut g_line = g_line + 1 }
    }
}

fn skip_ws(c: i64) (r: i64)
{
    mut r = c
    while is_space(r) == 1 { mut r = next_ch() }
}

// Room for the strings of the file that is read next: a name of one letter
// takes two bytes.  Strings do not move: a full pool is left, and a new
// one begins.
let g_str_cap: i64 = 1048576
fn str_room(n: i64) (r: i64)
{
    if g_str_pos + n > g_str_cap {
        if n > g_str_cap { mut g_str_cap = n }
        mut g_str_pool = malloc(g_str_cap)
        mut g_str_pos = 0
    }
    mut r = 0
}

fn copy_str(start: i64, len: i64) (r: i64)
{
    mut r = g_str_pool + g_str_pos
    let i: i64 = 0
    mut i = 0
    while i < len {
        __byte_store(g_str_pool, g_str_pos, __byte_load(g_src, start + i))
        mut g_str_pos = g_str_pos + 1
        mut i = i + 1
    }
    __byte_store(g_str_pool, g_str_pos, 0)
    mut g_str_pos = g_str_pos + 1
}

// Room in the tables for this many tokens and syntax nodes; they grow
// when they are full (tok_grow, ast_grow).
let g_tok_cap: i64 = 262144
let g_ast_cap: i64 = 131072

fn tok_grow() (r: i64)
{
    mut g_tok_type = grow_table(g_tok_type, g_tok_cap * 8)
    mut g_tok_val = grow_table(g_tok_val, g_tok_cap * 8)
    mut g_tok_line = grow_table(g_tok_line, g_tok_cap * 8)
    mut g_tok_pos = grow_table(g_tok_pos, g_tok_cap * 8)
    mut g_tok_end = grow_table(g_tok_end, g_tok_cap * 8)
    mut g_tok_cap = g_tok_cap * 2
    mut r = 0
}

// Every table with an entry for each syntax node.
fn ast_grow() (r: i64)
{
    mut g_ast_kind = grow_table(g_ast_kind, g_ast_cap * 8)
    mut g_ast_val = grow_table(g_ast_val, g_ast_cap * 8)
    mut g_ast_a = grow_table(g_ast_a, g_ast_cap * 8)
    mut g_ast_b = grow_table(g_ast_b, g_ast_cap * 8)
    mut g_ast_c = grow_table(g_ast_c, g_ast_cap * 8)
    mut g_ast_line = grow_table(g_ast_line, g_ast_cap * 8)
    mut g_ast_ty = grow_table(g_ast_ty, g_ast_cap * 8)
    mut g_fn_where = grow_table(g_fn_where, g_ast_cap * 8)
    mut g_fn_contract = grow_table(g_fn_contract, g_ast_cap * 8)
    mut g_kern_node = grow_table(g_kern_node, g_ast_cap)
    mut g_ext_used = grow_table(g_ext_used, g_ast_cap)
    mut g_exp_node = grow_table(g_exp_node, g_ast_cap)
    mut g_kv_safe = grow_table(g_kv_safe, g_ast_cap)
    mut g_ast_cap = g_ast_cap * 2
    mut r = 0
}

fn emit_tok(t: i64, v: i64) (r: i64)
{
    // the parser looks up to 8 tokens ahead
    if g_tok_count + 8 >= g_tok_cap { mut r = tok_grow() }
    __mem_store(g_tok_type + g_tok_count * 8, t)
    __mem_store(g_tok_val + g_tok_count * 8, v)
    __mem_store(g_tok_line + g_tok_count * 8, (g_cur_file << 24) + g_tok_start_line)
    __mem_store(g_tok_pos + g_tok_count * 8, g_tok_start_pos)
    __mem_store(g_tok_end + g_tok_count * 8, g_pos)
    mut g_tok_count = g_tok_count + 1
    mut r = 0
}

fn check_kw1(s: i64) (r: i64)
{
    mut r = 0
    if __str_eq(s, "fn") == 1 { mut r = 1 }
    if __str_eq(s, "let") == 1 { mut r = 2 }
    if __str_eq(s, "mut") == 1 { mut r = 3 }
    if __str_eq(s, "if") == 1 { mut r = 4 }
    if __str_eq(s, "else") == 1 { mut r = 5 }
}

fn check_kw2(s: i64) (r: i64)
{
    mut r = 0
    if __str_eq(s, "while") == 1 { mut r = 6 }
    if __str_eq(s, "for") == 1 { mut r = 7 }
    if __str_eq(s, "match") == 1 { mut r = 8 }
    if __str_eq(s, "return") == 1 { mut r = 9 }
    if __str_eq(s, "break") == 1 { mut r = 10 }
    if __str_eq(s, "continue") == 1 { mut r = 11 }
}

fn check_kw3(s: i64) (r: i64)
{
    mut r = 0
    if __str_eq(s, "struct") == 1 { mut r = 12 }
    if __str_eq(s, "enum") == 1 { mut r = 13 }
    if __str_eq(s, "extern") == 1 { mut r = 14 }
    if __str_eq(s, "graph") == 1 { mut r = 15 }
    if __str_eq(s, "coro") == 1 { mut r = 16 }
    if __str_eq(s, "yield") == 1 { mut r = 17 }
    if __str_eq(s, "await") == 1 { mut r = 18 }
    if __str_eq(s, "import") == 1 { mut r = 19 }
    if __str_eq(s, "pub") == 1 { mut r = 20 }
    if __str_eq(s, "use") == 1 { mut r = 21 }
    if __str_eq(s, "mod") == 1 { mut r = 22 }
    if __str_eq(s, "package") == 1 { mut r = 23 }
}

fn check_kw4(s: i64) (r: i64)
{
    mut r = 0
    if __str_eq(s, "route") == 1 { mut r = 24 }
    if __str_eq(s, "extend") == 1 { mut r = 25 }
    if __str_eq(s, "pipeline") == 1 { mut r = 26 }
    if __str_eq(s, "in") == 1 { mut r = 27 }
    if __str_eq(s, "loop") == 1 { mut r = 28 }
}

fn check_keyword(s: i64) (r: i64)
{
    mut r = check_kw1(s)
    if r == 0 { mut r = check_kw2(s) }
    if r == 0 { mut r = check_kw3(s) }
    if r == 0 { mut r = check_kw4(s) }
}

fn lex_ident(c: i64) (r: i64)
{
    let start: i64 = 0
    mut start = g_pos
    while is_alpha(c) == 1 { mut c = next_ch() }
    while is_ident_char(c) == 1 { mut c = next_ch() }
    let len: i64 = 0
    mut len = g_pos - start
    let s: i64 = 0
    mut s = copy_str(start, len)
    let kw: i64 = 0
    mut kw = check_keyword(s)
    if kw > 0 {
        mut r = emit_tok(5, kw)
    } else {
        mut r = emit_tok(1, s)
    }
    mut r = c
}

// A lexer error: "error: line N: MSG" on stderr, counted like the errors
// of the parser, so that no DFVM file is written.
fn lex_error(msg: string) (r: i64)
{
    mut r = error_at((g_cur_file << 24) + g_line, msg, 0)
}

// An error at a place of the source (file * 2^24 + line): "error: line N:
// MSG" or "error: line N: MSG: NAME" on stderr, counted, so that no DFVM
// file is written.  In a file that the program imports the message names
// the file: "error: FILE: line N: MSG".
fn error_at(line: i64, msg: string, name: string) (r: i64)
{
    mut g_compile_errors = g_compile_errors + 1
    mut g_err_place = line
    mut r = err_puts("error: ")
    mut r = err_place(line)
    mut r = err_puts(msg)
    if name != 0 {
        mut r = err_puts(": ")
        mut r = err_puts(name)
    }
    mut r = err_newline()
    mut r = 0
}


// "line N: " or "FILE: line N: " on stderr.
fn err_place(line: i64) (r: i64)
{
    if (line >> 24) > 0 {
        mut r = err_puts(file_of(line))
        mut r = err_puts(": ")
    }
    mut r = err_puts("line ")
    mut r = err_num(line_of(line))
    mut r = err_puts(": ")
    mut r = 0
}

// The line of a place, and the path of its file.
fn line_of(place: i64) (r: i64)
{
    mut r = place & 16777215
}

fn file_of(place: i64) (r: string)
{
    mut r = "?"
    if (place >> 24) < g_file_n { mut r = __mem_load(g_files + (place >> 24) * 8) }
}

// A warning at a place of the source, on stderr; the compiler goes on.
fn warn_at(line: i64, msg: string, name: i64) (r: i64)
{
    mut r = err_puts("warning: ")
    mut r = err_place(line)
    mut r = err_puts(msg)
    if name != 0 {
        mut r = err_puts(": ")
        mut r = err_puts(name)
    }
    mut r = err_newline()
    mut r = 0
}

// The decimal digits of n on stderr.
fn err_num(n: i64) (r: i64)
{
    let buf: i64 = 0
    let i: i64 = 0
    let m: i64 = 0
    mut buf = malloc(24)
    mut m = n
    if m < 0 {
        mut r = err_puts("-")
        mut m = 0 - m
    }
    mut i = 22
    __byte_store(buf, 23, 0)
    __byte_store(buf, i, 48 + m % 10)
    mut m = m / 10
    while m > 0 {
        mut i = i - 1
        __byte_store(buf, i, 48 + m % 10)
        mut m = m / 10
    }
    mut r = err_puts(buf + i)
}

// The value of the hexadecimal digit c, or -1.
fn hex_digit_val(c: i64) (r: i64)
{
    mut r = 0 - 1
    if c >= 48 { if c <= 57 { mut r = c - 48 } }
    if c >= 97 { if c <= 102 { mut r = c - 87 } }
    if c >= 65 { if c <= 70 { mut r = c - 55 } }
}

// 1 when the last escape read by lex_escape was \u or \U, whose value is
// a code point (UTF-8 in a string), 0 when it was a byte.
let g_esc_cp: i64 = 0

// An escape in a string or character literal, as in Go (design document
// 01): g_pos is at the backslash.  Reads the escape and returns its
// value; g_pos ends on its last character.  \a \b \f \n \r \t \v \\ \'
// \" are the usual bytes, \xHH a byte in two hexadecimal digits, \NNN a
// byte in up to three octal digits (as the bootstrap reads it), \uXXXX
// and \UXXXXXXXX a code point.
fn lex_escape() (r: i64)
{
    let c: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let d: i64 = 0
    let ok: i64 = 0
    mut g_esc_cp = 0
    mut c = next_ch()
    mut r = 0 - 1
    if c == 97 { mut r = 7 }
    if c == 98 { mut r = 8 }
    if c == 102 { mut r = 12 }
    if c == 110 { mut r = 10 }
    if c == 114 { mut r = 13 }
    if c == 116 { mut r = 9 }
    if c == 118 { mut r = 11 }
    if c == 92 { mut r = 92 }
    if c == 39 { mut r = 39 }
    if c == 34 { mut r = 34 }
    mut n = 0
    if c == 120 { mut n = 2 }
    if c == 117 { mut n = 4 }
    if c == 85 { mut n = 8 }
    if n > 0 {
        mut r = 0
        mut ok = 1
        mut i = 0
        while i < n {
            mut d = hex_digit_val(peek(1))
            if d < 0 {
                mut ok = 0
                mut i = n
            } else {
                mut c = next_ch()
                mut r = r * 16 + d
                mut i = i + 1
            }
        }
        if ok == 0 {
            mut r = lex_error("an escape x, u or U takes 2, 4 or 8 hexadecimal digits")
            mut r = 0
        }
        if n > 2 {
            mut g_esc_cp = 1
            if r > 1114111 {
                mut r = lex_error("an escape u or U above 10FFFF is not a code point")
                mut r = 0
            }
            if r >= 55296 {
                if r <= 57343 {
                    mut r = lex_error("an escape u or U of a surrogate (D800 to DFFF) is not a code point")
                    mut r = 0
                }
            }
        }
    }
    if c >= 48 {
        if c <= 55 {
            if n == 0 {
                mut r = c - 48
                mut i = 0
                while i < 2 {
                    mut d = peek(1)
                    if d >= 48 {
                        if d <= 55 {
                            mut c = next_ch()
                            mut r = r * 8 + (d - 48)
                        } else {
                            mut i = 2
                        }
                    } else {
                        mut i = 2
                    }
                    mut i = i + 1
                }
                if r > 255 {
                    mut r = lex_error("an octal escape above 377 is not a byte")
                    mut r = 0
                }
            }
        }
    }
    if r < 0 {
        mut r = lex_error("unknown escape in a string or character literal")
        mut r = c
    }
}

// Store the code point cp as UTF-8 at the end of the string pool.
fn pool_utf8(cp: i64) (r: i64)
{
    if cp < 128 {
        mut r = pool_byte(cp)
    } else {
        if cp < 2048 {
            mut r = pool_byte(192 | (cp >> 6))
            mut r = pool_byte(128 | (cp & 63))
        } else {
            if cp < 65536 {
                mut r = pool_byte(224 | (cp >> 12))
                mut r = pool_byte(128 | ((cp >> 6) & 63))
                mut r = pool_byte(128 | (cp & 63))
            } else {
                mut r = pool_byte(240 | (cp >> 18))
                mut r = pool_byte(128 | ((cp >> 12) & 63))
                mut r = pool_byte(128 | ((cp >> 6) & 63))
                mut r = pool_byte(128 | (cp & 63))
            }
        }
    }
    mut r = 0
}

fn pool_byte(b: i64) (r: i64)
{
    __byte_store(g_str_pool, g_str_pos, b)
    mut g_str_pos = g_str_pos + 1
    mut r = 0
}

// A string literal: g_pos is at the opening quote.  The bytes go to the
// string pool with the escapes replaced by what they stand for.
fn lex_string() (r: i64)
{
    let s: i64 = 0
    let c: i64 = 0
    let v: i64 = 0
    let done: i64 = 0
    mut s = g_str_pool + g_str_pos
    mut c = next_ch()
    mut done = 0
    while done == 0 {
        if g_pos >= g_size {
            mut r = lex_error("a string literal without its closing quote")
            mut done = 1
        } else {
            if c == 34 {
                mut done = 1
            } else {
                if c == 92 {
                    mut v = lex_escape()
                    if g_esc_cp == 1 {
                        mut r = pool_utf8(v)
                    } else {
                        mut r = pool_byte(v)
                    }
                    if v == 0 {
                        mut r = lex_error("a string cannot hold a zero byte")
                    }
                } else {
                    mut r = pool_byte(c)
                }
                mut c = next_ch()
            }
        }
    }
    mut r = pool_byte(0)
    mut r = emit_tok(3, s)
    mut r = next_ch()
}

// A character literal, 'a' or '\n': g_pos is at the opening quote.  Its
// value is the code point of the character (a whole number token); a
// character of several UTF-8 bytes gives its code point.
fn lex_char() (r: i64)
{
    let c: i64 = 0
    let v: i64 = 0
    let n: i64 = 0
    mut c = next_ch()
    if c == 92 {
        mut v = lex_escape()
    } else {
        if c == 39 {
            mut r = lex_error("an empty character literal")
        }
        mut v = c
        mut n = 0
        if c >= 192 { mut v = c & 31  mut n = 1 }
        if c >= 224 { mut v = c & 15  mut n = 2 }
        if c >= 240 { mut v = c & 7  mut n = 3 }
        while n > 0 {
            mut c = next_ch()
            mut v = (v << 6) | (c & 63)
            mut n = n - 1
        }
    }
    mut c = next_ch()
    if c != 39 {
        mut r = lex_error("a character literal holds one character and ends with '")
        while c != 39 {
            if g_pos >= g_size { mut c = 39 } else { mut c = next_ch() }
        }
    }
    mut r = emit_tok(2, v)
    mut r = next_ch()
}

// Digits of the float literal being read, one byte each (0 to 9).
let g_fl_digits: i64 = 0

// A number: g_pos is at its first character, c.  A whole number is a
// token 2 with its value.  A float literal (digits with a point, an
// exponent or both, as in design document 01: 1.5, 2., .5, 1e-6, 2.5E3)
// is a token 6 whose value is the address of two words: the bits of the
// nearest f64 and the bits of the nearest f32 as an f64 (see fl_bits).
fn lex_number(c: i64) (r: i64)
{
    let val: i64 = 0
    let ishex: i64 = 0      // bits of a digit behind 0x or 0b, or 0
    let over: i64 = 0
    let cont: i64 = 0
    let dv: i64 = 0
    let is_float: i64 = 0
    let nd: i64 = 0
    let exp10: i64 = 0
    let esign: i64 = 0
    let ev: i64 = 0
    let nc: i64 = 0
    let farr: i64 = 0
    mut val = 0
    mut ishex = 0
    mut is_float = 0
    mut nd = 0
    mut exp10 = 0
    if g_fl_digits == 0 {
        mut g_fl_digits = malloc(4096)
    }
    // 0x and hexadecimal digits, 0b and binary digits
    if c == 48 {
        if peek(1) == 120 { mut ishex = 4 }
        if peek(1) == 98 { mut ishex = 1 }
        if ishex > 0 {
            mut c = next_ch()
            mut c = next_ch()
            mut dv = hex_digit_val(c)
            if dv < 0 || dv >> ishex != 0 { mut r = lex_error("0x and 0b need digits behind them") }
        }
    }
    if ishex > 0 {
        mut cont = 1
        while cont == 1 {
            mut dv = hex_digit_val(c)
            if dv >= 0 && dv >> ishex == 0 {
                if (val >> (64 - ishex)) & 15 != 0 { mut over = 1 }
                mut val = (val << ishex) + dv
                mut c = next_ch()
            } else {
                mut cont = 0
            }
        }
    } else {
        while is_digit(c) == 1 {
            // up to 18446744073709551615, 2 to the power of 64 less 1
            if val < 0 || val > 1844674407370955161 { mut over = 1 }
            if val == 1844674407370955161 && c > 53 { mut over = 1 }
            mut val = val * 10 + (c - 48)
            mut r = fl_digit(nd, c - 48)
            mut nd = nd + 1
            mut c = next_ch()
        }
        if c == 46 {
            // c is the '.' at g_pos.  A second '.' right after it makes this
            // the range operator (0..10), not a fraction.
            mut nc = peek(1)
            if nc != 46 {
                mut is_float = 1
                mut c = next_ch()
                while is_digit(c) == 1 {
                    mut r = fl_digit(nd, c - 48)
                    mut nd = nd + 1
                    mut exp10 = exp10 - 1
                    mut c = next_ch()
                }
            }
        }
        mut esign = 0
        if c == 101 { mut esign = 2 }
        if c == 69 { mut esign = 2 }
        if esign == 2 {
            mut nc = peek(1)
            mut esign = 0
            if is_digit(nc) == 1 { mut esign = 1 }
            if nc == 43 { if is_digit(peek(2)) == 1 { mut esign = 1  mut c = next_ch() } }
            if nc == 45 { if is_digit(peek(2)) == 1 { mut esign = 0 - 1  mut c = next_ch() } }
            if esign != 0 {
                mut is_float = 1
                mut ev = 0
                mut c = next_ch()
                while is_digit(c) == 1 {
                    if ev < 100000 { mut ev = ev * 10 + (c - 48) }
                    mut c = next_ch()
                }
                mut exp10 = exp10 + esign * ev
            }
        }
    }
    if is_float == 1 {
        mut farr = malloc(16)
        __mem_store(farr, fl_bits(nd, exp10, 53))
        __mem_store(farr + 8, fl_bits(nd, exp10, 24))
        mut r = emit_tok(6, farr)
    } else {
        if over == 1 { mut r = lex_error("a whole number has at most 64 bits") }
        mut r = emit_tok(2, val)
    }
    if is_alpha(c) == 1 || is_digit(c) == 1 {
        mut r = lex_error("a number ends before a letter or a digit that does not belong to it")
        while is_alpha(c) == 1 || is_digit(c) == 1 { mut c = next_ch() }
    }
    mut r = c
}

fn fl_digit(i: i64, d: i64) (r: i64)
{
    if i < 4096 {
        __byte_store(g_fl_digits, i, d)
    } else {
        if i == 4096 {
            mut r = lex_error("a float literal has more than 4096 digits")
        }
    }
    mut r = 0
}

// === Float literals: the bits of the nearest float ===
//
// A float literal stands for D * 10^E, D the whole number of its digits.
// fl_bits finds the float of p bits nearest to it (p = 53: f64, p = 24:
// f32), with ties to even, as strtod does, using whole numbers of any
// size: limbs of 32 bits in a buffer of 64-bit words, g_fl_big[0] the
// number of limbs, the lowest limb first.

let g_fl_big: i64 = 0
let g_fl_sticky: i64 = 0

// The limb i (counted from 0).
fn fl_limb(i: i64) (r: i64)
{
    mut r = __mem_load(g_fl_big + 8 + i * 8)
}

fn fl_set_limb(i: i64, v: i64) (r: i64)
{
    __mem_store(g_fl_big + 8 + i * 8, v)
    mut r = 0
}

// big = big * m + a, m and a below 2^31.
fn fl_mul_add(m: i64, a: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    let carry: i64 = 0
    mut n = __mem_load(g_fl_big)
    mut carry = a
    mut i = 0
    while i < n {
        mut t = fl_limb(i) * m + carry
        mut r = fl_set_limb(i, t & 4294967295)
        mut carry = (t >> 32) & 4294967295
        mut i = i + 1
    }
    if carry != 0 {
        mut r = fl_set_limb(n, carry)
        __mem_store(g_fl_big, n + 1)
    }
    mut r = 0
}

// big = big * 2^k.
fn fl_shl(k: i64) (r: i64)
{
    let n: i64 = 0
    let w: i64 = 0
    let b: i64 = 0
    let i: i64 = 0
    let v: i64 = 0
    mut n = __mem_load(g_fl_big)
    mut w = k / 32
    mut b = k % 32
    if n > 0 {
        // whole limbs first, from the top
        if w > 0 {
            mut i = n - 1
            while i >= 0 {
                mut r = fl_set_limb(i + w, fl_limb(i))
                mut i = i - 1
            }
            mut i = 0
            while i < w {
                mut r = fl_set_limb(i, 0)
                mut i = i + 1
            }
            mut n = n + w
        }
        if b > 0 {
            mut r = fl_set_limb(n, 0)
            mut i = n
            while i > 0 {
                mut v = ((fl_limb(i) << b) | (fl_limb(i - 1) >> (32 - b))) & 4294967295
                mut r = fl_set_limb(i, v)
                mut i = i - 1
            }
            mut r = fl_set_limb(0, (fl_limb(0) << b) & 4294967295)
            mut n = n + 1
        }
        __mem_store(g_fl_big, n)
        mut r = fl_trim()
    }
    mut r = 0
}

// Drop the limbs of value 0 at the top of big.
fn fl_trim() (r: i64)
{
    let n: i64 = 0
    let go: i64 = 0
    mut n = __mem_load(g_fl_big)
    mut go = 1
    while go == 1 {
        if n == 0 {
            mut go = 0
        } else {
            if fl_limb(n - 1) == 0 { mut n = n - 1 } else { mut go = 0 }
        }
    }
    __mem_store(g_fl_big, n)
    mut r = 0
}

// big = big / d, d below 2^31; the remainder is the result.
fn fl_div_small(d: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    let rem: i64 = 0
    mut n = __mem_load(g_fl_big)
    mut rem = 0
    mut i = n - 1
    while i >= 0 {
        mut t = (rem << 32) | fl_limb(i)
        mut r = fl_set_limb(i, t / d)
        mut rem = t % d
        mut i = i - 1
    }
    mut r = fl_trim()
    mut r = rem
}

// The number of bits of a whole number v >= 0.
fn fl_bitlen64(v: i64) (r: i64)
{
    let x: i64 = 0
    mut x = v
    mut r = 0
    while x != 0 {
        mut r = r + 1
        mut x = (x >> 1) & 9223372036854775807
    }
}

fn fl_bitlen() (r: i64)
{
    let n: i64 = 0
    mut n = __mem_load(g_fl_big)
    mut r = 0
    if n > 0 {
        mut r = (n - 1) * 32 + fl_bitlen64(fl_limb(n - 1))
    }
}

// Bit i of big (0 above the top).
fn fl_bit(i: i64) (r: i64)
{
    mut r = 0
    if i >= 0 {
        if i / 32 < __mem_load(g_fl_big) {
            mut r = (fl_limb(i / 32) >> (i % 32)) & 1
        }
    }
}

// 1 when a bit of big below bit i is 1.
fn fl_any_below(i: i64) (r: i64)
{
    let j: i64 = 0
    let n: i64 = 0
    mut r = 0
    mut n = __mem_load(g_fl_big)
    mut j = 0
    while j < i {
        if j % 32 == 0 {
            if j + 32 <= i {
                if j / 32 < n {
                    if fl_limb(j / 32) != 0 { mut r = 1 }
                }
                mut j = j + 32
            } else {
                if fl_bit(j) == 1 { mut r = 1 }
                mut j = j + 1
            }
        } else {
            if fl_bit(j) == 1 { mut r = 1 }
            mut j = j + 1
        }
    }
}

// The bits of a double for m * 2^x, m below 2^54: the double is exact
// when m has at most 53 bits, and m = 2^53 is 2^(x + 53).  0 for m = 0;
// -1 when it is too large for a double.
fn fl_encode(m: i64, x: i64) (r: i64)
{
    let bl: i64 = 0
    let e2: i64 = 0
    let f: i64 = 0
    mut r = 0
    if m != 0 {
        mut bl = fl_bitlen64(m)
        mut e2 = bl - 1 + x
        if e2 > 1023 {
            mut r = 0 - 1
        } else {
            if e2 >= 0 - 1022 {
                if bl <= 53 {
                    mut f = m << (53 - bl)
                } else {
                    mut f = m >> (bl - 53)
                }
                mut r = ((e2 + 1023) << 52) | (f & 4503599627370495)
            } else {
                mut r = m << (x + 1074)
            }
        }
    }
}

// The float of p bits (53 or 24) nearest to D * 10^e10, D the nd digits
// in g_fl_digits, as the bits of a double.  -1 when it is too large.
fn fl_bits(nd: i64, e10: i64, p: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    let m10: i64 = 0
    let len: i64 = 0
    let e: i64 = 0
    let emin: i64 = 0
    let shift: i64 = 0
    let m: i64 = 0
    let guard: i64 = 0
    let lower: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    if g_fl_big == 0 {
        mut g_fl_big = malloc(8 * 4100)
    }
    mut n = nd
    if n > 4096 { mut n = 4096 }
    __mem_store(g_fl_big, 0)
    mut i = 0
    while i < n {
        mut r = fl_mul_add(10, __byte_load(g_fl_digits, i))
        mut i = i + 1
    }
    mut r = 0
    if __mem_load(g_fl_big) > 0 {
        if e10 + n > 400 {
            mut r = 0 - 1
        } else {
        if e10 + n >= 0 - 400 {
            mut g_fl_sticky = 0
            mut k = 0
            if e10 >= 0 {
                mut i = 0
                while i < e10 {
                    mut r = fl_mul_add(10, 0)
                    mut i = i + 1
                }
                mut len = fl_bitlen()
                if len < p + 2 {
                    mut k = p + 2 - len
                    mut r = fl_shl(k)
                }
            } else {
                mut m10 = 0 - e10
                mut k = p + 7 + (m10 * 3322) / 1000 - fl_bitlen()
                if k < 0 { mut k = 0 }
                mut r = fl_shl(k)
                mut i = m10
                while i >= 9 {
                    if fl_div_small(1000000000) != 0 { mut g_fl_sticky = 1 }
                    mut i = i - 9
                }
                while i > 0 {
                    if fl_div_small(10) != 0 { mut g_fl_sticky = 1 }
                    mut i = i - 1
                }
            }
            // the value is big * 2^-k, with sticky when bits were lost
            mut len = fl_bitlen()
            mut e = len - 1 - k
            mut emin = 0 - 1022
            if p == 24 { mut emin = 0 - 126 }
            mut shift = len - p
            if e < emin { mut shift = shift + (emin - e) }
            mut m = 0
            mut j = len - 1
            while j >= shift {
                mut m = (m << 1) | fl_bit(j)
                mut j = j - 1
            }
            mut guard = fl_bit(shift - 1)
            mut lower = g_fl_sticky
            if fl_any_below(shift - 1) == 1 { mut lower = 1 }
            if guard == 1 {
                if lower == 1 {
                    mut m = m + 1
                } else {
                    if (m & 1) == 1 { mut m = m + 1 }
                }
            }
            mut r = fl_encode(m, shift - k)
            if p == 24 {
                if r != 0 - 1 {
                    if fl_bitlen64(m) - 1 + shift - k > 127 { mut r = 0 - 1 }
                }
            }
        }
        }
    }
}

fn lex_op(c: i64) (r: i64)
{
    let n: i64 = 0
    mut n = peek(1)
    let code: i64 = 0
    mut code = c
    if n > 0 {
        if c == 61 {
            if n == 61 { mut code = 15677 } 
            if n == 62 { mut code = 15742 }
        }
        if c == 33 { if n == 61 { mut code = 8645 } }
        if c == 60 { if n == 61 { mut code = 15485 } }
        // <- (SYNTAX.md): yield PORT <- VALUE.  a <- b was a < -b.
        if c == 60 { if n == 45 { mut code = 15405 } }
        if c == 62 { if n == 61 { mut code = 15997 } }
        if c == 46 { if n == 46 { mut code = 11822 } }
        if c == 43 { if n == 61 { mut code = 11069 } }
        if c == 45 {
            if n == 62 { mut code = 11582 }
            if n == 61 { mut code = 11581 }
        }
        if c == 42 { if n == 61 { mut code = 10813 } }
        // */ ends no comment here; a*/*c*/b is a * b with a comment
        if c == 42 {
            if n == 47 {
                if peek(2) != 42 { mut r = lex_error("a */ without a /* before it") }
            }
        }
        if c == 47 { if n == 61 { mut code = 12093 } }
        if c == 37 { if n == 61 { mut code = 9533 } }
        if c == 124 { if n == 124 { mut code = 31870 } if n == 62 { mut code = 31862 } }
        if c == 38 {
            if n == 38 { mut code = 9798 }
            if n == 61 { mut code = 9789 }
        }
        if c == 94 { if n == 61 { mut code = 24125 } }
        if c == 124 { if n == 61 { mut code = 31805 } }
        if c == 62 { if n == 62 { mut code = 15854 } }
        if c == 60 { if n == 60 { mut code = 15420 } }
        // <<= and >>=: three characters
        if code == 15854 || code == 15420 {
            if peek(2) == 61 {
                mut code = code * 256 + 61
                mut g_pos = g_pos + 1
            }
        }
    }
    if code != c { mut g_pos = g_pos + 1 }
    mut r = emit_tok(4, code)
    mut r = next_ch()
}

// A block comment, /* ... */: g_pos is at its '/'.  Block comments nest,
// as in Rust: each /* inside needs a */ of its own, so a comment can be put
// around code that has comments.  Strings and // mean nothing inside one.
// A file that ends inside one is an error at the line where it begins.
// The character after the comment is the result.
fn lex_block_comment() (r: i64)
{
    let line: i64 = 0
    let depth: i64 = 1
    let c: i64 = 0
    let e: i64 = 0
    mut line = g_line
    mut g_pos = g_pos + 1
    mut c = next_ch()
    while depth > 0 {
        if g_pos >= g_size {
            mut e = error_at((g_cur_file << 24) + line, "a block comment without its closing */", 0)
            mut depth = 0
        } else {
            if c == 42 && peek(1) == 47 {
                mut g_pos = g_pos + 1
                mut depth = depth - 1
            } else {
                if c == 47 && peek(1) == 42 {
                    mut g_pos = g_pos + 1
                    mut depth = depth + 1
                }
            }
            mut c = next_ch()
        }
    }
    mut r = c
}

fn lex() (r: i64)
{
    let c: i64 = 0
    let ntok: i64 = 0
    mut r = str_room(g_size * 2 + 64)
    mut c = __byte_load(g_src, g_pos)
    mut c = skip_ws(c)
    while g_pos < g_size {
        mut g_tok_start_line = g_line
        mut g_tok_start_pos = g_pos
        mut ntok = g_tok_count
        if is_alpha(c) == 1 {
            mut c = lex_ident(c)
        } else {
            if is_digit(c) == 1 {
                mut c = lex_number(c)
            } else {
                if c == 34 {
                    mut c = lex_string()
                } else {
                if c == 39 {
                    mut c = lex_char()
                } else {
                if c == 46 {
                    if is_digit(peek(1)) == 1 {
                        mut c = lex_number(c)
                    } else {
                        mut c = lex_op(c)
                    }
                } else {
                    if c == 47 {
                        let n: i64 = 0
                        mut n = peek(1)
                        if n == 47 {
                            mut g_pos = g_pos + 1
                            mut c = next_ch()
                            while c != 10 {
                                if g_pos >= g_size { mut c = 10 }
                                else { mut c = next_ch() }
                            }
                            mut c = skip_ws(c)
                        } else {
                            if n == 42 {
                                mut c = lex_block_comment()
                                mut c = skip_ws(c)
                            } else {
                                mut c = lex_op(c)
                            }
                        }
                    } else {
                        mut c = lex_op(c)
                    }
                }
                }
                }
            }
        }
        // the token ends where the next character is
        if g_tok_count > ntok { __mem_store(g_tok_end + (g_tok_count - 1) * 8, g_pos) }
        mut c = skip_ws(c)
    }
    mut g_tok_start_line = g_line
    mut g_tok_start_pos = g_pos
    mut r = emit_tok(0, 0)
}

// === Tokens ===

fn cur_type() (r: i64)
{
    mut r = __mem_load(g_tok_type + g_tok_idx * 8)
}

fn cur_val() (r: i64)
{
    mut r = __mem_load(g_tok_val + g_tok_idx * 8)
}

fn cur_line() (r: i64)
{
    mut r = __mem_load(g_tok_line + g_tok_idx * 8)
}

// On to the next token; the end of the file (type 0) is not passed over.
fn advance() (r: i64)
{
    if cur_type() == 4 {
        if cur_val() == 40 || cur_val() == 91 { mut g_par_depth = g_par_depth + 1 }
        if cur_val() == 41 || cur_val() == 93 { mut g_par_depth = g_par_depth - 1 }
    }
    if __mem_load(g_tok_type + g_tok_idx * 8) != 0 { mut g_tok_idx = g_tok_idx + 1 }
    mut r = 0
}

fn is_op(code: i64) (r: i64)
{
    mut r = 0
    if cur_type() == 4 {
        if cur_val() == code { mut r = 1 }
    }
}

fn is_kw(kw: i64) (r: i64)
{
    mut r = 0
    if cur_type() == 5 {
        if cur_val() == kw { mut r = 1 }
    }
}

// The text of the current token as it stands in the source, for messages:
// at most 40 bytes of it.
fn tok_text() (r: string)
{
    let a: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    if cur_type() == 0 {
        mut r = "the end of the file"
    } else {
        mut a = __mem_load(g_tok_pos + g_tok_idx * 8)
        mut n = __mem_load(g_tok_end + g_tok_idx * 8) - a
        if n > 40 { mut n = 40 }
        mut r = malloc(48)
        while i < n && a + i < g_size {
            __byte_store(r, i, __byte_load(g_src, a + i))
            mut i = i + 1
        }
    }
}

// The current token cannot stand here: "error: line N: WHAT, not: TOKEN".
// One message for each line: what follows on it is often an error only
// because of the first one.  The errors are counted all the same.  The
// token is not passed over, except when many errors stand at it: then the
// parser makes no way, and goes on behind it.
let g_stuck_at: i64 = 0
let g_stuck_n: i64 = 0

fn unexpected(what: string) (r: i64)
{
    let buf: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut g_syntax_errors = g_syntax_errors + 1
    if g_tok_idx == g_stuck_at { mut g_stuck_n = g_stuck_n + 1 } else { mut g_stuck_n = 0 }
    mut g_stuck_at = g_tok_idx
    if cur_line() == g_err_place {
        mut g_compile_errors = g_compile_errors + 1
    } else {
        while __byte_load(what, n) != 0 { mut n = n + 1 }
        mut buf = malloc(n + 8)
        while i < n {
            __byte_store(buf, i, __byte_load(what, i))
            mut i = i + 1
        }
        __byte_store(buf, n, 44)
        __byte_store(buf, n + 1, 32)
        __byte_store(buf, n + 2, 110)
        __byte_store(buf, n + 3, 111)
        __byte_store(buf, n + 4, 116)
        mut r = error_at(cur_line(), buf, tok_text())
    }
    if g_stuck_n > 64 { mut r = advance() }
    mut r = 0
}

// The operator code must stand here, and is passed over; what says so in
// the message when it does not.
fn expect_op(code: i64, what: string) (r: i64)
{
    if is_op(code) == 1 {
        mut r = advance()
    } else {
        mut r = unexpected(what)
    }
}

// === Syntax tree nodes ===

fn store_node_fields(base: i64, kind: i64, val: i64, a: i64, b: i64, c: i64) (r: i64)
{
    __mem_store(g_ast_kind + base, kind)
    __mem_store(g_ast_val + base, val)
    __mem_store(g_ast_a + base, a)
    __mem_store(g_ast_b + base, b)
    __mem_store(g_ast_c + base, c)
    mut r = 0
}

fn emit_node(kind: i64, val: i64, a: i64, b: i64, c: i64) (r: i64)
{
    let base: i64 = 0
    if g_ast_count >= g_ast_cap { mut r = ast_grow() }
    mut base = g_ast_count * 8
    mut r = store_node_fields(base, kind, val, a, b, c)
    // the line of the last token the node took (the current token may
    // already stand on the next line)
    if g_tok_idx > 0 {
        __mem_store(g_ast_line + base, __mem_load(g_tok_line + (g_tok_idx - 1) * 8))
    } else {
        __mem_store(g_ast_line + base, cur_line())
    }
    mut g_ast_count = g_ast_count + 1
    mut r = g_ast_count - 1
}

// The place of the source the node nd comes from (0 when unknown).
fn ast_line(nd: i64) (r: i64)
{
    mut r = 0
    if nd > 0 {
        if nd < g_ast_cap { mut r = __mem_load(g_ast_line + nd * 8) }
    }
}

// The same without the file.
fn ast_num(nd: i64) (r: i64)
{
    mut r = line_of(ast_line(nd))
}

fn emit_int(val: i64) (r: i64)
{
    mut r = emit_node(1, val, 0, 0, 0)
}

fn emit_str(val: string) (r: i64)
{
    mut r = emit_node(2, val + 0, 0, 0, 0)
}

fn emit_ident(val: string) (r: i64)
{
    mut r = emit_node(3, val + 0, 0, 0, 0)
}

// A float literal: the bits of the nearest f64 and of the nearest f32 (as
// an f64; -1 when the literal is too large for an f32).
fn emit_float(bits64: i64, bits32: i64) (r: i64)
{
    mut r = emit_node(26, bits64, bits32, 0, 0)
}

fn emit_binop(op: i64, left: i64, right: i64) (r: i64)
{
    mut r = emit_node(5, op, left, right, 0)
}

fn emit_unop(op: i64, operand: i64) (r: i64)
{
    mut r = emit_node(6, op, operand, 0, 0)
}

fn emit_call(name: string, first_arg: i64) (r: i64)
{
    mut r = emit_node(4, name + 0, first_arg, 0, 0)
}

fn emit_field(name: string, obj: i64) (r: i64)
{
    mut r = emit_node(7, name + 0, obj, 0, 0)
}

fn emit_index(arr: i64, idx: i64) (r: i64)
{
    mut r = emit_node(8, 0, arr, idx, 0)
}

fn emit_assign(target: i64, val: i64) (r: i64)
{
    mut r = emit_node(9, 0, target, val, 0)
}

fn emit_let(name: string, ty: i64, init: i64) (r: i64)
{
    mut r = emit_node(10, name + 0, ty, init, 0)
}

fn emit_if(cond: i64, then_blk: i64, else_blk: i64) (r: i64)
{
    mut r = emit_node(11, 0, cond, then_blk, else_blk)
}

fn emit_while(cond: i64, body: i64) (r: i64)
{
    mut r = emit_node(12, 0, cond, body, 0)
}

fn emit_for(var_name: string, start: i64, end_val: i64, body: i64) (r: i64)
{
    mut r = emit_node(13, var_name + 0, start, end_val, body)
}

fn emit_return(val: i64) (r: i64)
{
    mut r = emit_node(14, 0, val, 0, 0)
}

fn emit_yield(val: i64) (r: i64)
{
    mut r = emit_node(23, 0, val, 0, 0)
}

fn emit_await(val: i64) (r: i64)
{
    mut r = emit_node(25, 0, val, 0, 0)
}

fn emit_break() (r: i64)
{
    mut r = emit_node(15, 0, 0, 0, 0)
}

fn emit_continue() (r: i64)
{
    mut r = emit_node(16, 0, 0, 0, 0)
}

fn emit_match(scrutinee: i64, first_case: i64) (r: i64)
{
    mut r = emit_node(17, 0, scrutinee, first_case, 0)
}

fn emit_case(pattern: i64, bind_var: i64, body: i64) (r: i64)
{
    mut r = emit_node(18, pattern + 0, bind_var, body, 0)
}

fn emit_closure(param_count: i64, params: i64, body: i64) (r: i64)
{
    mut r = emit_node(27, param_count, params, body, 0)
}

fn emit_func(name: string, params: i64, rets: i64, body: i64) (r: i64)
{
    if g_is_coro == 1 {
        mut r = emit_node(24, name + 0, params, rets, body)
    } else {
        mut r = emit_node(19, name + 0, params, rets, body)
    }
}

fn emit_stmtlist(stmt: i64, next: i64) (r: i64)
{
    mut r = emit_node(20, 0, stmt, next, 0)
}

// === Types ===
//
// A type is a number.  The small ones are the same in every program:
let TY_ANY: i64 = 0         // not known, and not checked
let TY_I8: i64 = 1
let TY_U8: i64 = 2
let TY_I16: i64 = 3
let TY_U16: i64 = 4
let TY_I32: i64 = 5
let TY_U32: i64 = 6
let TY_I64: i64 = 7
let TY_U64: i64 = 8
let TY_F32: i64 = 9
let TY_F64: i64 = 10
let TY_BF16: i64 = 11       // an element of a slice only
let TY_BOOL: i64 = 12
let TY_STR: i64 = 13
let TY_INT: i64 = 14        // a whole number written in the source
let TY_FLOAT: i64 = 15      // a float written in the source
let TY_NONE: i64 = 16       // a call of a function without a result
// 16 + T, so 17 to 27: the slice [T]
let TY_MSG: i64 = 28        // a message of lib/msg.al
let TY_FN: i64 = 29         // a function value
// 40 f32x8, 41 i32x8, 42 i16x16, 43 i8x32 (vec_code)
//
// From 64 on are the types that the program makes, each with a kind in
// g_ty_kind and what it is made of in g_ty_a:
let TYK_NAME: i64 = 1       // a name that ty_resolve has not looked up
let TYK_STRUCT: i64 = 2     // a struct: its number
let TYK_ENUM: i64 = 3       // an enum: its number
let TYK_PTR: i64 = 4        // *T: T
let TYK_CHAN: i64 = 5       // chan<T>: T
let TYK_STREAM: i64 = 6     // stream<T>: T
let TYK_FN: i64 = 7         // a function or a closure: its syntax node
let TYK_PARAM: i64 = 8      // a type parameter of a generic declaration
let TYK_SLICE: i64 = 9      // [T]: T, when T is none of the numbers above

// The kind of the type t, 0 for one that is the same in every program.
fn ty_kind(t: i64) (r: i64)
{
    mut r = 0
    if t >= 64 { mut r = __mem_load(g_ty_kind + t * 8) }
}

// What the type t is made of (T of chan<T> and of [T], the number of a
// struct, ...).
fn ty_of(t: i64) (r: i64)
{
    mut r = 0
    if t >= 64 { mut r = __mem_load(g_ty_a + t * 8) }
    if t >= 17 && t <= 27 { mut r = t - 16 }
}

// A new type.
fn ty_new(kind: i64, a: i64, name: string) (r: i64)
{
    if g_ty_n >= g_ty_cap {
        mut g_ty_kind = grow_table(g_ty_kind, g_ty_cap * 8)
        mut g_ty_a = grow_table(g_ty_a, g_ty_cap * 8)
        mut g_ty_name = grow_table(g_ty_name, g_ty_cap * 8)
        mut g_ty_cap = g_ty_cap * 2
    }
    mut r = g_ty_n
    __mem_store(g_ty_kind + r * 8, kind)
    __mem_store(g_ty_a + r * 8, a)
    __mem_store(g_ty_name + r * 8, name)
    mut g_ty_n = g_ty_n + 1
}

// The type of the kind made of a, a new one when there is none yet.
fn ty_make(kind: i64, a: i64, name: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = 64
    while i < g_ty_n {
        if __mem_load(g_ty_kind + i * 8) == kind {
            if __mem_load(g_ty_a + i * 8) == a { mut r = i }
        }
        mut i = i + 1
    }
    if r == 0 { mut r = ty_new(kind, a, name) }
}

// The type that every program knows by this name, 0 for any other name.
fn ty_basic(name: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "i64") == 1 { mut r = TY_I64 }
    if my_str_eq(name, "i32") == 1 { mut r = TY_I32 }
    if my_str_eq(name, "i16") == 1 { mut r = TY_I16 }
    if my_str_eq(name, "i8") == 1 { mut r = TY_I8 }
    if my_str_eq(name, "u64") == 1 { mut r = TY_U64 }
    if my_str_eq(name, "u32") == 1 { mut r = TY_U32 }
    if my_str_eq(name, "u16") == 1 { mut r = TY_U16 }
    if my_str_eq(name, "u8") == 1 { mut r = TY_U8 }
    if my_str_eq(name, "f64") == 1 { mut r = TY_F64 }
    if my_str_eq(name, "f32") == 1 { mut r = TY_F32 }
    if my_str_eq(name, "bool") == 1 { mut r = TY_BOOL }
    if my_str_eq(name, "string") == 1 { mut r = TY_STR }
    if my_str_eq(name, "str") == 1 { mut r = TY_STR }
    if my_str_eq(name, "msg") == 1 { mut r = TY_MSG }
    if r == 0 { mut r = vec_code(name) }
}

// The name of the type t, for messages and for the graph of the program.
fn ty_name(t: i64) (r: string)
{
    mut r = "i64"
    if t == TY_I8 { mut r = "i8" }
    if t == TY_U8 { mut r = "u8" }
    if t == TY_I16 { mut r = "i16" }
    if t == TY_U16 { mut r = "u16" }
    if t == TY_I32 { mut r = "i32" }
    if t == TY_U32 { mut r = "u32" }
    if t == TY_U64 { mut r = "u64" }
    if t == TY_F32 { mut r = "f32" }
    if t == TY_F64 { mut r = "f64" }
    if t == TY_BF16 { mut r = "bf16" }
    if t == TY_BOOL { mut r = "bool" }
    if t == TY_STR { mut r = "string" }
    if t == TY_INT { mut r = "a whole number" }
    if t == TY_FLOAT { mut r = "a float" }
    if t == TY_NONE { mut r = "nothing" }
    if t == TY_MSG { mut r = "msg" }
    if t == TY_FN { mut r = "a function value" }
    if t >= 17 && t <= 27 { mut r = slice_code_name(t) }
    if t >= 40 && t <= 43 { mut r = vec_code_name(t) }
    if t >= 64 { mut r = __mem_load(g_ty_name + t * 8) }
}

// The type named name at the current place: one that every program knows,
// a type parameter, or the struct or enum of that name, which may come
// later in the file (ty_resolve).
fn ty_named(name: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let r2: i64 = 0
    mut r = ty_basic(name)
    if r == 0 {
        mut h = str_hash(name)
        while i < g_tp_n {
            if __mem_load(g_tp + i * 8) == h { mut r = ty_make(TYK_PARAM, h, h) }
            mut i = i + 1
        }
    }
    if r == 0 {
        if my_str_eq(name, "f16") + my_str_eq(name, "fp8") + my_str_eq(name, "fp4") > 0 {
            mut r2 = error_at(line, "this type is not built yet", name)
            mut r = TY_F32
        }
        if my_str_eq(name, "bf16") == 1 {
            mut r2 = error_at(line, "bf16 is a type of slice elements only ([bf16]); a bf16 value is read as an f32", 0)
            mut r = TY_F32
        }
        if my_str_eq(name, "chan") + my_str_eq(name, "stream") > 0 {
            mut r2 = error_at(line, "this type names the type of its values, as in chan<i64>", name)
            mut r = TY_I64
        }
    }
    if r == 0 {
        mut r = ty_make(TYK_NAME, h, h)
        if g_ty_use_n >= g_ty_use_cap {
            mut g_ty_use = grow_table(g_ty_use, g_ty_use_cap * 16)
            mut g_ty_use_cap = g_ty_use_cap * 2
        }
        __mem_store(g_ty_use + g_ty_use_n * 16, r)
        __mem_store(g_ty_use + g_ty_use_n * 16 + 8, line)
        mut g_ty_use_n = g_ty_use_n + 1
    }
}

// After the whole program is read: what each name of a type means.  A
// name that is no struct and no enum is an error where it stands.
fn ty_resolve() (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    let h: i64 = 0
    let k: i64 = 0
    mut i = 64
    while i < g_ty_n {
        if __mem_load(g_ty_kind + i * 8) == TYK_NAME {
            mut h = __mem_load(g_ty_a + i * 8)
            mut k = 0
            while k < g_st_count {
                if __mem_load(g_st_name + k * 8) == h {
                    __mem_store(g_ty_kind + i * 8, TYK_STRUCT)
                    __mem_store(g_ty_a + i * 8, k)
                }
                mut k = k + 1
            }
            mut k = 1
            while k <= g_enum_n {
                if __mem_load(g_en_name + k * 8) == h {
                    __mem_store(g_ty_kind + i * 8, TYK_ENUM)
                    __mem_store(g_ty_a + i * 8, k)
                }
                mut k = k + 1
            }
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_ty_use_n {
        mut t = __mem_load(g_ty_use + i * 16)
        if ty_kind(t) == TYK_NAME {
            mut r = error_at(__mem_load(g_ty_use + i * 16 + 8), "there is no type of this name", ty_name(t))
        }
        mut i = i + 1
    }
    mut r = 0
}

// The type of the enum number e.
fn ty_enum(e: i64) (r: i64)
{
    mut r = ty_make(TYK_ENUM, e, __mem_load(g_en_name + e * 8))
}

// X<T>
fn ty_join(x: string, t: i64) (r: string)
{
    mut r = str_join(x, "<")
    mut r = str_join(r, ty_name(t))
    mut r = str_join(r, ">")
}

// Parse a type.  Returns its number, 0 when no type stands here.
fn parse_type_ext() (r: i64)
{
    let name: i64 = 0
    let line: i64 = 0
    let el: i64 = 0
    let r2: i64 = 0
    mut r = 0
    if is_op(42) == 1 {
        // *T: the address of a T
        mut r2 = advance()
        mut el = need_type()
        mut r = ty_make(TYK_PTR, el, str_join("*", ty_name(el)))
    } else {
    if is_op(91) == 1 {
        mut r = parse_slice_type()
    } else {
    if cur_type() == 1 {
        mut name = cur_val()
        mut line = cur_line()
        mut r2 = advance()
        if is_op(60) == 1 {
            mut r2 = advance()
            mut el = need_type()
            while is_op(44) == 1 {
                // X<T, U>: the types of a generic struct are not kept
                mut r2 = advance()
                mut r2 = need_type()
            }
            mut r2 = expect_op(62, "expected > after the type")
            if my_str_eq(name, "chan") == 1 { mut r = ty_make(TYK_CHAN, el, ty_join("chan", el)) }
            if my_str_eq(name, "stream") == 1 { mut r = ty_make(TYK_STREAM, el, ty_join("stream", el)) }
        }
        if r == 0 { mut r = ty_named(name, line) }
    }
    }
    }
}

// A slice type, [T]: an address and a length of elements of type T.
fn parse_slice_type() (r: i64)
{
    let line: i64 = 0
    let r2: i64 = 0
    let bf: i64 = 0
    mut line = cur_line()
    mut r = advance()
    if cur_type() == 1 { mut bf = my_str_eq(cur_val(), "bf16") }
    if bf == 1 {
        mut r = advance()
        mut r = TY_BF16
    } else {
        mut r = need_type()
    }
    if code_is_vec(r) == 1 {
        mut r2 = error_at(line, "a vector is a local of a kernel fn only, not an element of a slice", ty_name(r))
        mut r = TY_I64
    }
    mut r = ty_slice(r)
    if is_op(93) == 1 {
        mut r2 = advance()
    } else {
        mut r2 = error_at(line, "expected ] after the element type of a slice", 0)
    }
}

// The type [T] of the type t.
fn ty_slice(t: i64) (r: i64)
{
    let s: string = 0
    if t >= TY_I8 && t <= TY_BF16 {
        mut r = 16 + t
    } else {
        mut s = str_join("[", ty_name(t))
        mut r = ty_make(TYK_SLICE, t, str_join(s, "]"))
    }
}

// 1 for make and 2 for view, the two ways to get a slice, 0 for any
// other name.
fn slice_form(name: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "make") == 1 { mut r = 1 }
    if my_str_eq(name, "view") == 1 { mut r = 2 }
}

// make([T], n): a new slice of n elements of type T, all 0 (node kind 29,
// the type code and n).  view([T], address, n): the n elements of type T
// at the address (node kind 30, the type code, the address and n).  The
// ( is read; the [ is next.
fn parse_slice_form(form: i64) (r: i64)
{
    let ty: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let line: i64 = 0
    let r2: i64 = 0
    mut line = cur_line()
    mut ty = parse_type_ext()
    mut r2 = expect_op(44, "expected , after the type of make or view")
    mut a = parse_expr()
    if form == 2 {
        if is_op(44) == 1 {
            mut r2 = advance()
            mut b = parse_expr()
        } else {
            mut r2 = error_at(line, "view takes a slice type, an address and a length", 0)
        }
    }
    if is_op(41) == 1 {
        mut r2 = advance()
    } else {
        mut r2 = error_at(line, "expected ) after the arguments of make or view", 0)
    }
    mut r = emit_node(28 + form, type_code(ty), a, b, 0)
}

// A parameter: its name and its type.
fn emit_param(name: string, ty: i64) (r: i64)
{
    mut r = emit_node(21, name + 0, ty, 0, 0)
}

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
    if __byte_load(name, 0) == 116 {
        if __byte_load(name, 1) == 114 {
            if __byte_load(name, 2) == 117 {
                if __byte_load(name, 3) == 101 {
                    if __byte_load(name, 4) == 0 { mut r = 1 }
                }
            }
        }
    }
    if __byte_load(name, 0) == 102 {
        if __byte_load(name, 1) == 97 {
            if __byte_load(name, 2) == 108 {
                if __byte_load(name, 3) == 115 {
                    if __byte_load(name, 4) == 101 {
                        if __byte_load(name, 5) == 0 { mut r = 0 }
                    }
                }
            }
        }
    }
}

// A name in an expression.  true and false are the integers 1 and 0; the
// 1 in field a marks the node as a bool and nothing else reads it.
fn emit_name(name: string) (r: i64)
{
    let lit: i64 = 0
    mut lit = bool_literal(name)
    if lit >= 0 {
        mut r = emit_node(1, lit, 1, 0, 0)
    } else {
        mut r = emit_ident(name)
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
    if op == 60 { mut r = 1 }
    if op == 62 { mut r = 1 }
    if op == 15485 { mut r = 1 }
    if op == 15997 { mut r = 1 }
    if op == 15677 { mut r = 1 }
    if op == 8645 { mut r = 1 }
    if op == 9798 { mut r = 1 }
    if op == 31870 { mut r = 1 }
}

fn is_bool_node(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    mut r = 0
    mut k = __mem_load(g_ast_kind + nd * 8)
    mut v = __mem_load(g_ast_val + nd * 8)
    if k == 1 { mut r = __mem_load(g_ast_a + nd * 8) }
    if k == 3 { mut r = bool_name(v) }
    if k == 4 {
        if v != 0 { mut r = bool_list_has(g_bool_fn, g_bool_fn_count, str_hash(v)) }
    }
    if k == 5 { mut r = is_bool_op(v) }
    if k == 6 {
        if v == 33 { mut r = 1 }
    }
}

fn tok_is_op(i: i64, code: i64) (r: i64)
{
    mut r = 0
    if __mem_load(g_tok_type + i * 8) == 4 {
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
    if __mem_load(g_tok_type + i * 8) == 1 {
        mut name = __mem_load(g_tok_val + i * 8)
        mut i = i + 1
        mut ok = 1
    }
    if ok == 1 {
        if tok_is_op(i, 60) == 1 {
            while ok == 1 {
                if tok_is_op(i, 62) == 1 {
                    mut ok = 2
                } else {
                    if __mem_load(g_tok_type + i * 8) == 0 { mut ok = 0 }
                }
                mut i = i + 1
            }
            if ok == 2 { mut ok = 1 }
        }
    }
    if ok == 1 {
        if tok_is_op(i, 40) == 0 { mut ok = 0 }
    }
    if ok == 1 {
        mut depth = 1
        mut i = i + 1
        while depth > 0 {
            if tok_is_op(i, 40) == 1 { mut depth = depth + 1 }
            if tok_is_op(i, 41) == 1 { mut depth = depth - 1 }
            if __mem_load(g_tok_type + i * 8) == 0 {
                mut depth = 0
                mut ok = 0
            } else {
                mut i = i + 1
            }
        }
    }
    if ok == 1 {
        if tok_is_op(i, 40) == 0 { mut ok = 0 }
    }
    if ok == 1 {
        mut i = i + 1
        if __mem_load(g_tok_type + i * 8) == 1 {
            mut i = i + 1
            if tok_is_op(i, 58) == 1 { mut i = i + 1 }
            if __mem_load(g_tok_type + i * 8) == 1 {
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
    if __mem_load(g_tok_type + (start + 1) * 8) == 1 {
        if tok_is_op(start + 2, 58) == 1 {
            if __mem_load(g_tok_type + (start + 3) * 8) == 1 {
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
    while t != 0 {
        mut v = __mem_load(g_tok_val + i * 8)
        if t == 4 {
            if v == 123 { mut depth = depth + 1 }
            if v == 125 { mut depth = depth - 1 }
        }
        if t == 5 {
            if v == 1 { mut r = bool_prescan_fn(i) }
            if depth == 0 {
                if v == 2 { mut r = bool_prescan_glob(i) }
                if v == 3 { mut r = bool_prescan_glob(i) }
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
        if __mem_load(g_tok_type + i * 8) == 1 {
            mut nm = __mem_load(g_tok_val + i * 8)
            mut skip = 0
            if i > t0 {
                if __mem_load(g_tok_type + (i - 1) * 8) == 4 {
                    if __mem_load(g_tok_val + (i - 1) * 8) == 46 { mut skip = 1 }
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
// The node keeps the parameters, the body and, in a node of kind 28,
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
    if is_op(31870) == 1 {
        // "||": no parameters
        mut pdone = 1
    }
    mut r = advance()
    // Parameters are names separated by commas, up to the closing '|'.
    // Any other token ends the list with an error, so that a missing '|'
    // cannot keep the loop waiting.
    while pdone == 0 {
        if is_op(124) == 1 {
            mut pdone = 1
            mut r = advance()
        } else {
            if cur_type() == 1 {
                mut pname = cur_val()
                mut r = advance()
                mut pty = 0
                if is_op(58) == 1 {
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
                if is_op(44) == 1 {
                    mut r = advance()
                } else {
                    if is_op(124) == 0 {
                        mut r = unexpected("expected , or | after a parameter of the closure")
                        mut pdone = 1
                    }
                }
            } else {
                mut r = parse_error("closure: expected a parameter name or '|'")
                mut pdone = 1
            }
        }
    }
    // "(NAME: TYPE)" declares the result; a block follows it.
    mut rets = 0
    mut is_block = 0
    if is_op(40) == 1 {
        if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == 1 {
            if __mem_load(g_tok_type + (g_tok_idx + 2) * 8) == 4 {
                if __mem_load(g_tok_val + (g_tok_idx + 2) * 8) == 58 {
                    mut rets = parse_params()
                    if extract_next(rets) > 0 {
                        mut r = parse_error("a closure gives one result; a function of the program may give several")
                    }
                    mut is_block = 1
                    if is_op(123) == 0 {
                        mut r = parse_error("closure: expected '{' after the result declaration")
                    }
                }
            }
        }
    }
    if is_op(123) == 1 { mut is_block = 1 }
    if is_block == 1 {
        mut cbody = parse_block()
    } else {
        mut cbody = parse_expr()
    }
    mut g_bool_var_count = saved_bool
    mut extra = emit_node(28, is_block, rets, clo_free_names(t0, g_tok_idx, first_p, rets), 0)
    mut r = emit_node(27, pcount, first_p, cbody, extra)
}

// === Expressions (precedence climbing) ===

// The message for a token that cannot begin an expression.
fn not_an_expr() (r: i64)
{
    if is_op(61) + is_assign_op() > 0 {
        mut r = unexpected("an assignment begins with mut, as in mut x = 1, and a new variable with let; expected an expression")
    } else {
        if is_kw(4) + is_kw(8) > 0 {
            mut r = unexpected("if and match give a value only behind let NAME =, mut NAME = and return, and at the end of a function; expected an expression")
        } else {
            mut r = unexpected("expected an expression")
        }
    }
}

// The operator of a compound assignment at the current token (+ for +=), or
// 0. 
fn is_assign_op() (r: i64)
{
    mut r = 0
    if cur_type() == 4 {
        if cur_val() == 11069 { mut r = 43 }
        if cur_val() == 11581 { mut r = 45 }
        if cur_val() == 10813 { mut r = 42 }
        if cur_val() == 12093 { mut r = 47 }
        if cur_val() == 9533 { mut r = 37 }
        if cur_val() == 9789 { mut r = 38 }
        if cur_val() == 31805 { mut r = 124 }
        if cur_val() == 24125 { mut r = 94 }
        if cur_val() == 3947581 { mut r = 15420 }
        if cur_val() == 4058685 { mut r = 15854 }
    }
}

// NAME { FIELD: VALUE, ... }, a value of the struct name (node kind 37:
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
    while is_op(125) == 0 && cur_type() == 1 {
        mut fname = cur_val()
        mut r = advance()
        mut r = expect_op(58, "expected : after the name of a field")
        mut w = parse_expr()
        mut w = emit_stmtlist(emit_assign(emit_ident(fname), w), 0)
        if first == 0 {
            mut first = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        if is_op(44) == 1 {
            mut r = advance()
        } else {
            if is_op(125) == 0 && cur_type() == 1 {
                if __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() { mut r = unexpected("expected , or } after the value of a field") }
            }
        }
    }
    mut r = expect_op(125, "expected a field or } in a struct value")
    mut r = emit_node(37, str_hash(name), first, 0, 0)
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
            if __mem_load(g_tok_type + i * 8) == 5 && __mem_load(g_tok_type + i * 8 + 8) == 1 {
                if __mem_load(g_tok_val + i * 8) == 1 {
                    if my_str_eq(__mem_load(g_tok_val + i * 8 + 8), "make") == 1 { mut r = 0 }
                }
            }
            mut i = i + 1
        }
    }
}

// make(T): the address of a new T in memory, all 0 (node kind 36, the
// type), and __size_of(T): the bytes that a T takes there (node kind 38).
// The ( is read.
fn parse_type_form(name: i64) (r: i64)
{
    let t: i64 = 0
    let k: i64 = 0
    mut k = 36
    if my_str_eq(name, "__size_of") == 1 { mut k = 38 }
    mut t = need_type()
    if k == 36 && is_op(44) == 1 {
        mut r = unexpected("make(T) makes one T and gives its address, and make([T], n) a slice of n; expected )")
        mut r = skip_list()
    }
    mut r = expect_op(41, "expected ) after the type")
    mut r = emit_node(k, t, 0, 0, 0)
}

// [a, b, c] or [a, b, c,]: a new slice of these values (node kind 44: the elements in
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
    if is_op(93) == 1 {
        mut e = error_at(line, "a slice without elements is make([T], 0)", 0)
        mut e = advance()
    } else {
        mut e = parse_expr()
        mut first = emit_stmtlist(e, 0)
        mut last = first
        // a , may follow the last element
        while is_op(44) == 1 {
            mut e = advance()
            if is_op(93) == 0 {
                mut e = parse_expr()
                mut w = emit_stmtlist(e, 0)
                __mem_store(g_ast_b + last * 8, w)
                mut last = w
            }
        }
        mut e = expect_op(93, "expected , or ] behind an element of the slice")
    }
    mut r = emit_node(44, 0, first, 0, 0)
    __mem_store(g_ast_line + r * 8, line)
}

fn parse_primary() (r: i64)
{
    let t: i64 = 0
    let nd: i64 = 0
    let name: i64 = 0
    let first_arg: i64 = 0
    let next_arg: i64 = 0
    mut t = cur_type()
    if is_op(124) == 1 {
        mut nd = parse_closure()
    } else {
    if is_op(31870) == 1 {
        mut nd = parse_closure()
    } else {
    if t == 2 {
        mut nd = emit_int(cur_val())
        mut r = advance()
    } else {
        if t == 6 {
            let fptr: i64 = 0
            mut fptr = cur_val()
            if __mem_load(fptr) == 0 - 1 {
                mut r = error_at(cur_line(), "a float literal too large for an f64", 0)
            }
            mut nd = emit_float(__mem_load(fptr), __mem_load(fptr + 8))
            mut r = advance()
        } else {
        if t == 3 {
            mut nd = emit_str(cur_val())
            mut r = advance()
        } else {
            if t == 1 {
                mut name = cur_val()
                mut r = advance()
                if is_op(40) == 1 && at_line_start() == 0 {
                    mut r = advance()
                    if g_par_ens == 1 && my_str_eq(name, "old") == 1 {
                        mut nd = parse_old()
                        mut first_arg = 0 - 1
                    } else {
                    if is_op(91) == 1 && my_str_eq(name, "__size_of") == 0 {
                        if slice_form(name) > 0 {
                            mut nd = parse_slice_form(slice_form(name))
                            mut first_arg = 0 - 1
                        }
                    } else {
                        if is_type_form(name) == 1 {
                            mut nd = parse_type_form(name)
                            mut first_arg = 0 - 1
                        }
                    }
                    }
                    if first_arg == 0 - 1 {
                        mut first_arg = 0
                    } else {
                    if is_op(41) == 0 {
                        let a0: i64 = 0
                        mut a0 = g_tok_idx
                        mut first_arg = parse_expr()
                        if g_emit_graph == 1 { mut r = eg_cap_note(name, first_arg, a0) }
                        let arg_last: i64 = 0
                        mut arg_last = emit_stmtlist(first_arg, 0)
                        mut first_arg = arg_last
                        while is_op(44) == 1 {
                            mut r = advance()
                            mut next_arg = parse_expr()
                            let arg_wrapper: i64 = 0
                            mut arg_wrapper = emit_stmtlist(next_arg, 0)
                            __mem_store(g_ast_b + arg_last * 8, arg_wrapper)
                            mut arg_last = arg_wrapper
                        }
                    }
                    if is_op(41) == 1 {
                        mut r = advance()
                    } else {
                        mut r = error_at(cur_line(), "expected , or ) in the arguments of", name)
                    }
                    mut nd = emit_call(name, first_arg)
                    }
                } else {
                    let is_sl: i64 = 0
                    mut is_sl = 0
                    if is_op(123) == 1 {
                        if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == 1 {
                            if __mem_load(g_tok_type + (g_tok_idx + 2) * 8) == 4 {
                                if __mem_load(g_tok_val + (g_tok_idx + 2) * 8) == 58 {
                                    mut is_sl = 1
                                }
                            }
                        }
                    }
                    if is_sl == 1 {
                        mut nd = parse_struct_value(name)
                    } else {
                        mut nd = emit_name(name)
                    }
                }
            } else {
                if is_op(40) == 1 {
                    mut r = advance()
                    mut nd = parse_expr()
                    mut r = expect_op(41, "expected )")
                } else {
                if is_op(91) == 1 {
                    mut nd = parse_slice_lit()
                } else {
                    // anything else is no expression.  A } is left for the
                    // block that it ends.
                    mut r = not_an_expr()
                    mut nd = emit_int(0)
                    if is_op(125) == 0 && cur_type() != 0 { mut r = advance() }
                }
                }
            }
        }
        }
    }
    }
    }
    mut r = nd
}
fn parse_postfix() (r: i64)
{
    let nd: i64 = 0
    let fname: string = 0
    let idx: i64 = 0
    let hi: i64 = 0
    let done: i64 = 0
    mut nd = parse_primary()
    // a local: the expressions inside [ ] come back here (a global set
    // by them ended the loop, so a[i][j] lost [j])
    mut done = 0
    while done == 0 {
        if is_op(46) == 1 {
            mut r = advance()
            mut fname = "_"
            if cur_type() == 1 {
                mut fname = cur_val()
                mut r = advance()
            } else {
                mut r = unexpected("expected the name of a field after the .")
            }
            mut nd = emit_field(fname, nd)
        } else {
            if is_op(91) == 1 && at_line_start() == 0 {
                mut r = advance()
                // s[a..b], s[a..], s[..b], s[..]: a part of a slice
                mut idx = 0
                if is_op(11822) == 0 {
                    mut idx = parse_expr()
                }
                if is_op(11822) == 1 {
                    mut r = advance()
                    mut hi = 0
                    if is_op(93) == 0 {
                        mut hi = parse_expr()
                    }
                    mut nd = emit_node(31, 0, nd, idx, hi)
                } else {
                    mut nd = emit_index(nd, idx)
                }
                if is_op(93) == 1 {
                    mut r = advance()
                } else {
                    mut r = error_at(cur_line(), "expected ] after the index", 0)
                }
            } else {
                if is_op(63) == 1 {
                    // e? (node 43): the value that Ok holds, or the
                    // function returns e when it is Err (ck_try)
                    mut r = advance()
                    mut nd = emit_node(43, 0, nd, 0, 0)
                } else {
                    mut done = 1
                }
            }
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
    if is_op(45) == 1 {
        mut r = advance()
        mut operand = parse_unary()
        if __mem_load(g_ast_kind + operand * 8) == 26 {
            // the negative of a float literal is a float literal: the
            // sign bit of both of its floats is set
            mut nd = emit_float(__mem_load(g_ast_val + operand * 8) ^ (1 << 63), neg_bits32(__mem_load(g_ast_a + operand * 8)))
        } else {
            mut nd = emit_unop(45, operand)
        }
    } else {
        if is_op(33) == 1 {
            // !x: the logical not of a bool (node 33), the bitwise not of
            // an integer (node 126).  See is_bool_node.
            mut r = advance()
            mut operand = parse_unary()
            if is_bool_node(operand) == 1 {
                mut nd = emit_unop(33, operand)
            } else {
                mut nd = emit_unop(126, operand)
            }
        } else {
            if is_op(126) == 1 {
                mut r = parse_error("there is no ~ operator: write !x for the bitwise not of an integer")
                mut r = advance()
                mut nd = parse_unary()
            } else {
                if is_kw(18) == 1 {
                    mut r = advance()
                    mut operand = parse_unary()
                    mut nd = emit_await(operand)
                } else {
                    if is_op(42) + is_op(38) > 0 {
                        // *p: the value at the address p (node kind 34);
                        // &x: the address of the place x (node kind 35)
                        mut operand = 34
                        if is_op(38) == 1 { mut operand = 35 }
                        mut r = advance()
                        mut nd = parse_unary()
                        mut nd = emit_node(operand, 0, nd, 0, 0)
                    } else {
                        mut nd = parse_postfix()
                    }
                }
            }
        }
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
    if is_op(42) == 1 {
        if at_line_start() == 0 { mut r = 42 }
    }
    if is_op(47) == 1 { mut r = 47 }
    if is_op(37) == 1 { mut r = 37 }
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
    if is_op(43) == 1 { mut r = 43 }
    if is_op(45) == 1 {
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
    if is_op(15854) == 1 { mut r = 15854 }
    if is_op(15420) == 1 { mut r = 15420 }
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
    while is_op(38) == 1 && at_line_start() == 0 {
        mut r = advance()
        mut rhs = parse_shift()
        mut nd = emit_binop(38, nd, rhs)
    }
    mut r = nd
}

// ^
fn parse_bit_xor() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_bit_and()
    while is_op(94) == 1 {
        mut r = advance()
        mut rhs = parse_bit_and()
        mut nd = emit_binop(94, nd, rhs)
    }
    mut r = nd
}

// |
fn parse_bit_or() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_bit_xor()
    while is_op(124) == 1 {
        mut r = advance()
        mut rhs = parse_bit_xor()
        mut nd = emit_binop(124, nd, rhs)
    }
    mut r = nd
}

// < > <= >=
fn cmp_op() (r: i64)
{
    mut r = 0
    if is_op(60) == 1 { mut r = 60 }
    if is_op(15405) == 1 { mut r = 60 }
    if is_op(62) == 1 { mut r = 62 }
    if is_op(15485) == 1 { mut r = 15485 }
    if is_op(15997) == 1 { mut r = 15997 }
}

fn parse_cmp() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    let op: i64 = 0
    mut nd = parse_bit_or()
    mut op = cmp_op()
    while op != 0 {
        if is_op(15405) == 1 {
            // <- outside yield PORT <- VALUE: the program meant < -
            mut r = error_at(cur_line(), "<- stands only in yield PORT <- VALUE; for less than a negative number write < -", 0)
            mut r = advance()
            mut rhs = emit_binop(45, emit_int(0), parse_bit_or())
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
    if is_op(15677) == 1 { mut r = 15677 }
    if is_op(8645) == 1 { mut r = 8645 }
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
    if cur_type() == 1 && g_tok_idx > 0 {
        if __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
            if op == 9798 { mut w = my_str_eq(cur_val(), "and") }
            if op == 31870 { mut w = my_str_eq(cur_val(), "or") }
            if w == 1 {
                if op == 9798 {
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
    while is_op(9798) + logic_word(9798) > 0 {
        mut r = advance()
        mut rhs = parse_eq_ne()
        mut nd = emit_binop(9798, nd, rhs)
    }
    mut r = nd
}

fn parse_expr() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_logic_and()
    while is_op(31870) + logic_word(31870) > 0 {
        mut r = advance()
        mut rhs = parse_logic_and()
        mut nd = emit_binop(31870, nd, rhs)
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
    mut r = expect_op(40, "expected ( before the parameters")
    while params_done == 0 {
        if is_op(41) == 1 || cur_type() == 0 {
            mut params_done = 1
        } else {
            mut pname = 0
            mut pty = 0
            if is_kw(3) == 1 { mut r = advance() }
            if cur_type() == 5 && tok_is_op(g_tok_idx + 1, 58) == 1 {
                mut r = name_error("a parameter needs a name that is not a word of the language (such as in or loop)")
                mut pname = "_"
            } else {
                if cur_type() == 1 {
                    mut pname = cur_val()
                    mut r = advance()
                } else {
                    if is_op(91) + is_op(42) > 0 {
                        // a result without a name: ([f32])
                        mut pty = parse_type_ext()
                        mut pname = ty_name(pty)
                    }
                }
            }
            if pname == 0 {
                mut r = unexpected("expected a parameter, NAME: TYPE, or )")
                mut r = skip_list_item()
                // at a brace: the list has no )
                if is_op(44) == 0 { mut params_done = 1 }
            } else {
                if is_op(58) == 1 {
                    mut r = advance()
                    mut pty = need_type()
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
                if is_op(44) == 0 && is_op(41) == 0 {
                    mut r = unexpected("expected , or ) after a parameter")
                    mut r = skip_list_item()
                    if is_op(44) == 0 { mut params_done = 1 }
                }
            }
            if is_op(44) == 1 { mut r = advance() }
        }
    }
    mut r = expect_op(41, "expected ) after the parameters")
    mut r = first
}

// After an error in a list in parentheses: on to the next , or ) of the
// list, but not over a brace or the end of the file.
fn skip_list_item() (r: i64)
{
    let depth: i64 = 0
    let done: i64 = 0
    while done == 0 {
        if cur_type() == 0 { mut done = 1 }
        if is_op(123) + is_op(125) > 0 { mut done = 1 }
        if depth == 0 {
            if is_op(44) + is_op(41) > 0 { mut done = 1 }
        }
        if is_op(40) == 1 { mut depth = depth + 1 }
        if is_op(41) == 1 { mut depth = depth - 1 }
        if done == 0 { mut r = advance() }
    }
    mut r = 0
}

// A type has to stand here: its number, as parse_type_ext gives it.
fn need_type() (r: i64)
{
    let r2: i64 = 0
    if cur_type() == 1 || is_op(91) == 1 || is_op(42) == 1 {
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
    if k == 1 || k == 2 || k == 3 || k == 6 || k == 7 || k == 8 || k == 26 || k == 27 { mut r = 1 }
    if k >= 34 && k <= 38 { mut r = 1 }
    if k == 44 { mut r = 1 }
    // a && f() calls f only when a is true: a statement
    if k == 5 && v != 9798 && v != 31870 { mut r = 1 }
    if r == 1 {
        if line == g_err_place {
            // what follows an error on its line (see unexpected)
            mut g_compile_errors = g_compile_errors + 1
        } else {
            if g_stmt_lead == 45 {
                mut r = error_at(line, "a line that begins with - is a statement of its own, and nothing uses its value; to go on with the line above, end that line with the -", 0)
            } else {
            if g_stmt_lead == 40 {
                mut r = error_at(line, "a line that begins with ( is a statement of its own, and nothing uses its value; a call has its ( on the line of its name", 0)
            } else {
            if g_stmt_lead == 91 {
                mut r = error_at(line, "a line that begins with [ is a statement of its own, and nothing uses its value; an index has its [ on the line of the value", 0)
            } else {
                mut r = error_at(line, "nothing uses the value of this expression; mut NAME = VALUE sets a variable", 0)
            }
            }
            }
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
    if is_op(123) == 1 {
        mut r = advance()
    } else {
        mut r = unexpected("expected { to open a block")
    }
    while blk_done == 0 {
        if is_op(125) == 1 {
            mut blk_done = 1
        } else {
            if is_op(59) == 1 {
                // a ; after a statement says nothing
                mut r = advance()
            } else {
            if cur_type() == 0 {
                mut blk_done = 1
                mut r = error_at(line, "this block has no } at its end", 0)
            } else {
                mut line2 = cur_line()
                mut lead = 0
                if is_op(45) + is_op(40) + is_op(91) > 0 { mut lead = cur_val() }
                mut s = parse_stmt()
                mut k = __mem_load(g_ast_kind + s * 8)
                if ended == 1 {
                    mut r = warn_at(line2, "unreachable code after return, break or continue", 0)
                }
                mut ended = ended * 2
                if k == 14 || k == 15 || k == 16 { mut ended = 1 }
                if is_op(125) == 0 {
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
        }
    }
    if is_op(125) == 1 { mut r = advance() }
    mut g_par_depth = depth
    // for parse_body, which checks the last statement
    mut g_stmt_lead = last_lead
    mut r = first
}

// let (a, b) = f(...) and mut (a, b) = f(...) take the results of a
// function that gives several (node kind 32: val 1 for let, a the list
// of names, b the call).  The parser reads them here; dfvm_multi_let
// checks the call and writes the code.
fn parse_let() (r: i64)
{
    let t: i64 = 0
    mut t = g_tok_idx + 1
    if is_kw(2) == 1 {
        if __mem_load(g_tok_type + t * 8) == 5 {
            if __mem_load(g_tok_val + t * 8) == 3 { mut t = t + 1 }
        }
    }
    if tok_is_op(t, 40) == 1 {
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
    while __mem_load(g_tok_type + i * 8) != 0 && found == 0 {
        if __mem_load(g_tok_type + i * 8) == 5 && __mem_load(g_tok_val + i * 8) == 1 {
            if __mem_load(g_tok_type + (i + 1) * 8) == 1 {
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
        while __mem_load(g_tok_type + i * 8) != 0 && tok_is_op(i, 40) == 0 { mut i = i + 1 }
        mut depth = 0
        mut found = 0
        while __mem_load(g_tok_type + i * 8) != 0 && found == 0 {
            if tok_is_op(i, 40) == 1 { mut depth = depth + 1 }
            if tok_is_op(i, 41) == 1 {
                mut depth = depth - 1
                if depth == 0 { mut found = i + 1 }
            }
            mut i = i + 1
        }
    }
    if found > 0 {
        // the results: NAME : TYPE, ... at the place k
        if tok_is_op(found, 40) == 1 {
            mut i = found + 1
            mut n = 0
            while __mem_load(g_tok_type + i * 8) != 0 && tok_is_op(i, 41) == 0 {
                if tok_is_op(i, 44) == 1 {
                    mut n = n + 1
                } else {
                    if n == k && tok_is_op(i, 58) == 1 {
                        if __mem_load(g_tok_type + (i + 1) * 8) == 1 {
                            mut r = is_bool_name(__mem_load(g_tok_val + (i + 1) * 8))
                        }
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
    mut is_decl = is_kw(2)
    mut r = advance()
    if is_kw(3) == 1 { mut r = advance() }
    mut r = advance()
    while done == 0 {
        if cur_type() == 1 {
            mut w = emit_stmtlist(emit_ident(cur_val()), 0)
            if first == 0 { mut first = w } else { __mem_store(g_ast_b + last * 8, w) }
            mut last = w
            mut n = n + 1
            mut r = advance()
            if is_op(44) == 1 {
                mut r = advance()
            } else {
                mut done = 1
            }
        } else {
            if cur_type() == 5 {
                mut r = name_error("a variable needs a name that is not a word of the language (such as in or loop)")
            } else {
                mut r = error_at(cur_line(), "let (NAME, NAME, ...) = CALL: expected a name", 0)
                mut done = 1
            }
        }
    }
    if is_op(41) == 1 {
        mut r = advance()
    } else {
        mut r = error_at(cur_line(), "expected ) after the names", 0)
    }
    if is_op(61) == 1 {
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
        if __mem_load(g_ast_kind + init * 8) == 4 { mut fname = __mem_load(g_ast_val + init * 8) }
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
    mut r = emit_node(32, is_decl, first, init, 0)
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
    mut is_decl = is_kw(2)
    mut r = advance()
    if is_kw(3) == 1 {
        mut r = advance()
    }
    mut name = "_"
    mut more = 1
    if is_op(42) == 1 {
        // mut *p = v: the value at the address p
        mut is_index = 1
        mut more = 0
        mut r = advance()
        mut target = emit_node(34, 0, parse_unary(), 0, 0)
    } else {
        if cur_type() == 1 {
            mut name = cur_val()
            mut r = advance()
        } else {
            if cur_type() == 5 {
                mut r = name_error("a variable needs a name that is not a word of the language (such as in or loop)")
            } else {
                mut r = unexpected("expected the name of a variable")
            }
        }
        mut target = emit_ident(name)
    }
    // the place: NAME, then indexes and fields in any order
    // (`mut xs[i] = v`, `mut p.x = v`, `mut b.data[i] = v`)
    while more == 1 {
        if is_op(91) == 1 {
            mut is_index = 1
            mut r = advance()
            mut idx = parse_expr()
            mut r = expect_op(93, "expected ] after the index")
            mut target = emit_index(target, idx)
        } else {
            if is_op(46) == 1 {
                mut is_index = 1
                mut r = advance()
                mut fname = "_"
                if cur_type() == 1 {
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
    }
    if is_index == 1 && is_decl == 1 {
        mut r = error_at(line, "let makes a new variable; to change an element or a field write mut", name)
    }
    if is_op(58) == 1 {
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
    } else {
        if is_op(61) == 1 {
            mut r = advance()
            if is_kw(4) + is_kw(8) > 0 {
                // the value of an if or a match: every branch sets the place
                mut r = parse_value_branches(is_decl, name, ty, target, is_index)
            } else {
                mut init = parse_expr()
                mut r = set_place(is_decl, name, ty, target, is_index, init)
            }
        } else {
            if is_decl == 0 || is_index == 1 {
                mut r = unexpected("expected = or an operator such as += after the place that mut changes")
            } else {
                if ty == 0 { mut r = error_at(line, "a new variable needs a type or a value: let NAME: TYPE = VALUE", name) }
            }
            mut r = set_place(is_decl, name, ty, target, is_index, 0)
        }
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
        } else {
            if is_decl == 1 {
                if init > 0 {
                    mut r = bool_var_set(name, is_bool_node(init))
                } else {
                    mut r = bool_var_set(name, 0)
                }
            }
        }
    }
    if is_index == 1 {
        mut r = emit_assign(target, init)
    } else {
        if is_decl == 2 {
            mut r = emit_return(init)
        } else {
            mut r = emit_let(name, ty, init)
            // field c: 1 for mut, which needs a variable (dfvm_stmt_plain)
            if is_decl == 0 { __mem_store(g_ast_c + r * 8, 1) }
        }
    }
}

// let NAME = if C { A } else { B } and let NAME = match E { P => A, ... }
// (also mut PLACE = ...): the if or match as a statement, with the let or
// the assignment of the place where each branch has its value.  All
// branches must give one: an if needs its else, a match all variants or _.
fn parse_value_branches(is_decl: i64, name: string, ty: i64, target: i64, is_index: i64) (r: i64)
{
    if is_kw(4) == 1 {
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
    if k >= 1 && k <= 8 || k >= 25 && k <= 31 || k >= 33 && k <= 40 || k == 43 { mut r = 1 }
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
    if k == 20 {
        // a block: its last statement
        mut c = s
        while __mem_load(g_ast_b + c * 8) > 0 { mut c = __mem_load(g_ast_b + c * 8) }
        mut t = value_to_place(__mem_load(g_ast_a + c * 8), is_decl, name, ty, target, is_index)
        __mem_store(g_ast_a + c * 8, t)
    } else {
    if k == 11 {
        mut t = value_to_place(__mem_load(g_ast_b + s * 8), is_decl, name, ty, target, is_index)
        __mem_store(g_ast_b + s * 8, t)
        if __mem_load(g_ast_c + s * 8) == 0 {
            mut r2 = error_at(ast_line(__mem_load(g_ast_a + s * 8)), "an if that gives a value needs an else", 0)
        } else {
            mut t = value_to_place(__mem_load(g_ast_c + s * 8), is_decl, name, ty, target, is_index)
            __mem_store(g_ast_c + s * 8, t)
        }
    } else {
    if k == 17 {
        __mem_store(g_ast_c + s * 8, 1)
        mut c = __mem_load(g_ast_b + s * 8)
        while c > 0 {
            mut k = __mem_load(g_ast_a + c * 8)
            mut t = value_to_place(__mem_load(g_ast_b + k * 8), is_decl, name, ty, target, is_index)
            __mem_store(g_ast_b + k * 8, t)
            mut c = __mem_load(g_ast_b + c * 8)
        }
    } else {
    if k == 14 || k == 15 || k == 16 {
        // return, break and continue leave without a value
        mut r = s
    } else {
    if is_value_kind(k) == 1 {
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
    }
    }
    }
}

fn parse_if() (r: i64)
{
    let cond: i64 = 0
    let then_blk: i64 = 0
    let else_blk: i64 = 0
    mut r = advance()
    mut cond = parse_expr()
    mut then_blk = parse_block()
    if is_kw(5) == 1 {
        mut r = advance()
        if is_kw(4) == 1 {
            // else if: the if is the one statement of the else block.
            // (parse_block, given no {, took the statements up to the
            // end of the enclosing block into the else branch.)
            mut else_blk = emit_stmtlist(parse_if(), 0)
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
    mut r = emit_while(cond, body)
    __mem_store(g_ast_c + r * 8, inv)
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
    mut r = emit_while(emit_node(1, 1, 1, 0, 0), body)
}

// 1 at region { (region is no word of the language: only in front of a
// block does it start one).
fn is_region_start() (r: i64)
{
    mut r = 0
    if cur_type() == 1 {
        if my_str_eq(cur_val(), "region") == 1 {
            if tok_is_op(g_tok_idx + 1, 123) == 1 { mut r = 1 }
        }
    }
}

// region { ... }: the memory that make and the builtins of strings take
// in the block is an arena, which goes back as a whole at its end (see
// "Regions" in === Names and types ===).  Node 42: val the first node of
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
    mut r = emit_node(42, first, body, 0, 0)
    __mem_store(g_ast_line + r * 8, line)
}

fn parse_return() (r: i64)
{
    let val: i64 = 0
    mut r = advance()
    // return alone: before } or ;, or before the , of a match arm
    if is_kw(4) + is_kw(8) > 0 {
        // return if C { A } else { B }: each branch returns its value
        mut r = parse_value_branches(2, "return", 0, 0, 0)
    } else {
        if is_op(125) + is_op(59) + is_op(44) == 0 && cur_type() != 0 {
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

// The results of the function being parsed (a list of kind-21 nodes), for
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
    if cur_type() == 1 {
        if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == 4 {
            if __mem_load(g_tok_val + (g_tok_idx + 1) * 8) == 15405 {
                mut pname = cur_val()
                mut r = advance()
                mut r = advance()
                mut val = parse_expr()
                mut port = yield_port(pname)
                if g_is_coro == 0 {
                    mut r = error_at(line, "yield PORT <- VALUE stands in a coroutine (coro), whose results are its ports", pname)
                } else {
                    if port < 0 {
                        mut r = error_at(line, "yield PORT <- VALUE: the port is a result of the coroutine, as in coro f() (out: i64, err: i64)", pname)
                        mut port = 0
                    }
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
        if is_op(125) + is_op(59) == 0 && cur_type() != 0 { mut val = parse_expr() }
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

// The variable name is declared with the type ty.
fn chan_var_set(name: string, ty: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let is: i64 = 0
    if g_chan_var == 0 { mut g_chan_var = malloc(16384) }
    if ty_kind(ty) == TYK_CHAN { mut is = 1 }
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
    if __mem_load(g_ast_kind + nd * 8) == 3 {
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
    mut p = emit_binop(43, emit_call("__coro_self", 0), emit_int(40))
    if el == TY_F64 || el == TY_F32 {
        // the bits of an f64
        mut val = emit_index(emit_node(30, 16 + TY_F64, p, emit_int(1), 0), emit_int(0))
    } else {
        mut val = emit_call("__mem_load", emit_stmtlist(p, 0))
        if el == TY_BOOL {
            mut val = emit_binop(8645, val, emit_int(0))
        } else {
            mut val = emit_node(40, el, val, 0, 0)
        }
    }
    mut val = emit_stmtlist(emit_let(v, el, val), body)
    mut wait = emit_binop(8645, emit_call("__chan_wait_recv", emit_stmtlist(ch, 0)), emit_int(1))
    mut wait = emit_if(wait, emit_stmtlist(emit_break(), 0), 0)
    mut take = emit_binop(15677, emit_call("__chan_take", emit_stmtlist(ch, 0)), emit_int(1))
    mut take = emit_if(take, val, emit_stmtlist(wait, 0))
    mut r = emit_while(emit_binop(15677, emit_int(1), emit_int(1)), emit_stmtlist(take, 0))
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
    if cur_type() == 1 {
        mut var_name = cur_val()
        mut r = advance()
    } else {
        mut r = unexpected("expected the name of the loop variable, as in for i in 0..n")
        if cur_type() == 5 && is_kw(27) == 0 { mut r = advance() }
    }
    if is_kw(27) == 1 {
        mut r = advance()
    } else {
        mut r = unexpected("expected in after the loop variable, as in for i in 0..n")
    }
    mut start = parse_expr()
    if is_op(11822) == 1 {
        mut r = advance()
        if is_op(61) == 1 && __mem_load(g_tok_end + (g_tok_idx - 1) * 8) == __mem_load(g_tok_pos + g_tok_idx * 8) {
            // a..=b: up to b and with it
            mut r = advance()
            mut end_val = emit_binop(43, parse_expr(), emit_int(1))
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

// A pattern of a match (the cases are nodes of kind 18: val the name of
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
    if cur_type() == 1 {
        mut name = cur_val()
        mut r2 = advance()
        if my_str_eq(name, "_") == 1 {
            mut what = 0 - 1
        } else {
            if bool_literal(name) >= 0 {
                mut what = emit_name(name)
            } else {
                if is_op(40) == 1 {
                    mut r2 = advance()
                    if cur_type() == 1 {
                        mut bind = cur_val()
                        if my_str_eq(bind, "_") == 1 { mut bind = 0 }
                        mut r2 = advance()
                    } else {
                        mut r2 = unexpected("expected a name or _ for the value of the variant")
                    }
                    if is_op(44) == 1 {
                        mut r2 = unexpected("a variant holds one value, so its pattern has one name")
                        mut r2 = skip_list()
                    }
                    mut r2 = expect_op(41, "expected ) after the name in a pattern")
                }
            }
        }
    } else {
        if is_op(45) == 1 {
            mut neg = 1
            mut r2 = advance()
            mut name = str_join("-", tok_text())
        }
        if cur_type() == 2 {
            mut what = cur_val()
            if neg == 1 { mut what = 0 - what }
            mut what = emit_int(what)
            mut r2 = advance()
        } else {
            if cur_type() == 3 && neg == 0 {
                mut what = emit_str(cur_val())
                mut r2 = advance()
            } else {
                mut r2 = unexpected("expected a pattern: a variant of an enum, a number, a string or _")
                mut what = 0 - 1
                if is_op(15742) == 0 && is_op(125) == 0 && cur_type() != 0 { mut r2 = advance() }
            }
        }
    }
    mut r = emit_node(18, name + 0, bind, 0, what)
}

// After an error in parentheses: on to their ).
fn skip_list() (r: i64)
{
    while is_op(44) == 1 {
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
    mut r = expect_op(123, "expected { after the value of match")
    while is_op(125) == 0 && cur_type() != 0 {
        if all == 1 {
            mut r = error_at(cur_line(), "this arm never runs: the arm _ before it takes every value", 0)
            mut all = 2
        }
        mut c = parse_pattern()
        if __mem_load(g_ast_c + c * 8) == 0 - 1 && all == 0 { mut all = 1 }
        mut r = expect_op(15742, "expected => after the pattern")
        if is_op(123) == 1 {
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
        if is_op(44) == 1 {
            mut r = advance()
        } else {
            if is_op(125) == 0 && __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
                mut r = unexpected("expected , or } after an arm of match")
            }
        }
    }
    if is_op(125) == 1 {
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
    mut r = parse_expr()
    if is_op(61) + is_assign_op() > 0 {
        if __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
            mut r2 = unexpected("an assignment begins with mut, as in mut x = 1, and a new variable with let; expected the end of the statement")
            mut r2 = advance()
            mut r2 = parse_expr()
        }
    }
}

fn parse_stmt() (r: i64)
{
    if is_kw(2) == 1 {
        mut r = parse_let()
    } else {
        if is_kw(3) == 1 {
            mut r = parse_let()
        } else {
            if is_kw(4) == 1 {
                mut r = parse_if()
            } else {
                if is_kw(6) == 1 {
                    mut r = parse_while()
                } else {
                    if is_kw(28) == 1 {
                        mut r = parse_loop()
                    } else {
                    if is_kw(7) == 1 {
                        mut r = parse_for()
                    } else {
                        if is_kw(8) == 1 {
                            mut r = parse_match()
                        } else {
                            if is_kw(9) == 1 {
                                mut r = parse_return()
                            } else {
                                if is_kw(17) == 1 {
                                    mut r = parse_yield()
                                } else {
                                    if is_kw(10) == 1 {
                                    mut r = advance()
                                    mut r = emit_break()
                                } else {
                                        if is_kw(11) == 1 {
                                            mut r = advance()
                                            mut r = emit_continue()
                                        } else {
                                            if is_region_start() == 1 {
                                                mut r = parse_region()
                                            } else {
                                                mut r = parse_expr_stmt()
                                            }
                                        }
                                    }
                                }
                        }
                        }
                        }
                    }
                    }
                }
            }
        }
    }

// === Functions ===

// --- contracts --------------------------------------------------------------
//
// A contract says what holds at a place of the program.  Node 45: val what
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
    if cur_type() == 1 {
        if my_str_eq(cur_val(), "requires") == 1 { mut r = 1 }
        if my_str_eq(cur_val(), "ensures") == 1 { mut r = 2 }
        if my_str_eq(cur_val(), "invariant") == 1 { mut r = 3 }
    }
}

fn emit_contract(what: i64, e: i64, next: i64, line: i64) (r: i64)
{
    mut r = emit_node(45, what, e, next, 0)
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
        if place == 1 && (what == 1 || what == 2) { mut go = 1 }
        if place == 3 && what == 3 { mut go = 1 }
        if go == 0 && what > 0 {
            if place == 1 {
                mut r = error_at(cur_line(), "invariant stands after the condition of a while, before its {", 0)
            } else {
                mut r = error_at(cur_line(), "requires and ensures stand after the results of a function, before its {", 0)
            }
            mut r = advance()
        }
        if go == 1 {
            mut line = cur_line()
            mut r = advance()
            if is_op(123) == 1 || cur_type() == 0 {
                mut r = error_at(line, "a contract needs a bool after its word", 0)
                mut e = emit_int(1)
            } else {
                if what == 2 { mut g_par_ens = 1 }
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
    if is_op(41) == 1 {
        mut r = error_at(line, "old(X) needs the value X whose old value it is", 0)
        mut e = emit_int(0)
    } else {
        mut e = parse_expr()
    }
    mut g_par_ens = 1
    mut r = expect_op(41, "expected ) after the value of old(...)")
    mut g_old_n = g_old_n + 1
    mut name = str_join("old.c", int_text(g_old_n))
    mut g_par_olds = emit_contract(6, emit_let(name, 0, e), g_par_olds, line)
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
    if cur_type() == 1 {
        if my_str_eq(cur_val(), "kernel") == 1 {
            if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == 5 {
                if __mem_load(g_tok_val + (g_tok_idx + 1) * 8) == 1 {
                    mut nd = advance()
                    mut nd = parse_fn()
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

// <T, U> after the name of a function or a struct: the names are types in
// this declaration (ty_named), whose values are not checked and take 64
// bits each (type erasure).
fn type_params() (r: i64)
{
    mut g_tp_n = 0
    if is_op(60) == 1 {
        mut r = advance()
        while is_op(62) == 0 && cur_type() == 1 {
            if g_tp_n < 64 {
                __mem_store(g_tp + g_tp_n * 8, str_hash(cur_val()))
                mut g_tp_n = g_tp_n + 1
            }
            mut r = advance()
            if is_op(44) == 1 {
                mut r = advance()
            } else {
                if is_op(62) == 0 { mut r = unexpected("expected , or > after the name of a type") }
            }
        }
        mut r = expect_op(62, "expected the name of a type or >")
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
    if k == 20 { mut r = gives_value(find_last_stmt(s)) }
    if is_value_kind(k) == 1 { mut r = 1 }
    if k == 14 || k == 15 || k == 16 { mut r = 2 }
    if k == 11 {
        mut a = gives_value(__mem_load(g_ast_b + s * 8))
        mut b = gives_value(__mem_load(g_ast_c + s * 8))
        mut r = a & b
        if a * b == 2 { mut r = 1 }
    }
    if k == 17 {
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
        if name > 0 && extract_next(rets) == 0 && (k == 11 || k == 17) {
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
    mut where0 = where_now()
    mut was_coro = g_is_coro
    if is_kw(16) == 1 {
        mut g_is_coro = 1
    } else {
        mut g_is_coro = 0
    }
    mut r = advance()
    if cur_type() == 1 {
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
    mut params = parse_params()
    if is_op(40) == 1 {
        mut rets = parse_params()
        mut r = unnamed_result(rets, where0)
    }
    let saved_rets: i64 = 0
    mut saved_rets = g_cur_rets
    mut g_cur_rets = rets
    if is_op(11582) == 1 {
        // -> T is not syntax: the compiler took the function for one
        // without a result, and a call gave 0.
        mut r = error_at(cur_line(), "a result is declared as (T) or (NAME: T) after the parameters, not with ->", name)
        mut r = advance()
        if is_op(123) == 0 { mut r = parse_type_ext() }
    } else {
        if cur_type() == 1 && contract_word() == 0 {
            // fn f() T { ... }: the same, without the arrow
            mut r = error_at(cur_line(), "a result is declared as (T) or (NAME: T) after the parameters", name)
            mut r = parse_type_ext()
        }
    }
    let contracts: i64 = 0
    mut contracts = parse_contracts(1)
    mut body = parse_block()
    mut r = last_value(rets, body)
    mut g_cur_rets = saved_rets
    mut fnode = emit_func(name, params, rets, body)
    if fnode < g_ast_cap { __mem_store(g_fn_where + fnode * 8, where0) }
    if fnode < g_ast_cap { __mem_store(g_fn_contract + fnode * 8, contracts) }
    mut g_func_list = emit_stmtlist(fnode, g_func_list)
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
    if op == 43 { mut v = a + b  mut known = 1 }
    if op == 45 { mut v = a - b  mut known = 1 }
    if op == 42 { mut v = a * b  mut known = 1 }
    if op == 47 {
        mut known = 1
        if b == 0 { mut g_const_bad = 2 } else {
            // Not with the processor: the smallest number / -1 traps.
            if b == 0 - 1 { mut v = 0 - a } else { mut v = a / b }
        }
    }
    if op == 37 {
        mut known = 1
        if b == 0 { mut g_const_bad = 2 } else {
            if b == 0 - 1 { mut v = 0 } else { mut v = a % b }
        }
    }
    if op == 38 { mut v = a & b  mut known = 1 }
    if op == 124 { mut v = a | b  mut known = 1 }
    if op == 94 { mut v = a ^ b  mut known = 1 }
    if op == 15420 { mut v = a << (b & 63)  mut known = 1 }
    if op == 15854 { mut v = a >> (b & 63)  mut known = 1 }
    if op == 15677 { mut known = 1  if a == b { mut v = 1 } }
    if op == 8645 { mut known = 1  if a != b { mut v = 1 } }
    if op == 60 { mut known = 1  if a < b { mut v = 1 } }
    if op == 62 { mut known = 1  if a > b { mut v = 1 } }
    if op == 15485 { mut known = 1  if a <= b { mut v = 1 } }
    if op == 15997 { mut known = 1  if a >= b { mut v = 1 } }
    // as dfvm_short_circuit
    if op == 9798 { mut known = 1  if a != 0 { mut v = b } }
    if op == 31870 { mut known = 1  mut v = a  if a == 0 { mut v = b } }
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
    if k == 1 { mut res = v  mut known = 1 }
    if k == 26 {
        mut known = 1
        mut g_const_bad = 3
    }
    if k == 3 {
        mut g = glob_lookup(v)
        if g >= 0 {
            if g < g_const_limit {
                mut res = __mem_load(g_glob_val + g * 8)
                mut known = 1
            }
        }
    }
    if k == 6 {
        mut a = const_eval(__mem_load(g_ast_a + nd * 8))
        if v == 45 { mut res = 0 - a  mut known = 1 }
        if v == 126 { mut res = a ^ (0 - 1)  mut known = 1 }
        if v == 33 { mut known = 1  if a == 0 { mut res = 1 } }
    }
    if k == 5 {
        mut a = const_eval(__mem_load(g_ast_a + nd * 8))
        mut b = const_eval(__mem_load(g_ast_b + nd * 8))
        mut res = const_binop(v, a, b)
        mut known = 1
    }
    if known == 0 {
        if g_const_bad == 0 { mut g_const_bad = 1 }
    }
    mut r = res
}

// The initial value of the global gidx, named gname: the expression at the
// current token, which must be a constant (const_eval); anything else is
// an error.
fn glob_init_value(gidx: i64, gname: i64) (r: i64)
{
    let nd: i64 = 0
    let v: i64 = 0
    if cur_type() != 0 {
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
    if is_kw(3) == 1 { mut r = advance() }
    if cur_type() == 1 {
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
    } else {
        if is_op(40) == 1 {
            mut r = error_at(cur_line(), "let (a, b) = CALL stands in a function; a global starts with a constant", 0)
        } else {
            if cur_type() == 5 {
                mut r = name_error("a global needs a name that is not a word of the language (such as in or loop)")
            } else {
                mut r = unexpected("expected the name of a global")
            }
        }
    }
    if is_op(58) == 1 {
        mut r = advance()
        mut ty = need_type()
        if ty > 0 { mut code = type_code(ty) }
        __mem_store(g_glob_float + gidx * 8, code)
        __mem_store(g_glob_ty + gidx * 8, ty)
    }
    if is_op(61) == 1 {
        mut r = advance()
        if code_is_slice(code) == 1 {
            mut r = error_at(cur_line(), "a global slice starts empty (address 0, length 0); give it its value in a function", gname)
            mut r = parse_expr()
        } else {
        if cur_type() == 1 && tok_is_op(g_tok_idx + 1, 123) == 1 && code == 0 {
            // NAME { ... }: glob_words works its fields out
            if ty == 0 { __mem_store(g_glob_ty + gidx * 8, ty_named(cur_val(), cur_line())) }
            mut r = parse_primary()
            __mem_store(g_glob_init + gidx * 8, r)
        } else {
        if code == 1 {
            mut r = glob_float_init(gidx, gname, 53)
        } else {
            if code == 2 {
                mut r = glob_float_init(gidx, gname, 24)
            } else {
                mut r = glob_init_value(gidx, gname)
            }
        }
        }
        }
    } else {
        if gname != 0 && ty == 0 {
            mut r = unexpected("expected : TYPE or = VALUE after the name of a global")
        }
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
    if gname != 0 {
        if __mem_load(g_ast_kind + nd * 8) == 26 {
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
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut v = ast_field(ast_field(w, g_ast_a), g_ast_b)
        mut f = ck_sf(st, ast_field(ast_field(ast_field(w, g_ast_a), g_ast_a), g_ast_val))
        mut w = ast_field(w, g_ast_b)
        if f >= 0 {
            mut t = __mem_load(g_sf_ty + f * 8)
            mut x = __mem_load(g_sf_off + f * 8) + off
            if ast_field(v, g_ast_kind) == 37 {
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
    if ast_field(v, g_ast_kind) == 33 { mut v = ast_field(v, g_ast_a) }
    if ty_is_float(t) == 1 {
        mut p = 53
        if t == TY_F32 { mut p = 24 }
        if ast_field(v, g_ast_kind) == 26 {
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

// === Graphs ===
//
//   graph NAME {
//       jobs = chan<i64>(8)                          an edge
//       let n: i64 = graph_num(0, 100)               a value for the nodes
//       rows(n) |> jobs |> @left/compute[4] |> done  nodes between edges
//       (a, b) |> merge |> @page/draw
//   }
//
// Its nodes are coroutines, functions, routes, other graphs and the parts
// of lib/graph.al (source, sink, map, ...), its edges channels.  A
// coroutine gets the channels it reads, then those it writes, then the
// arguments in its parentheses.  @HOST/ names the host that runs it and
// [N] how many copies run there; @HOST[]/ names a group of hosts, which all
// run the node, and which may come and go.  Between two nodes |> is an edge
// without a name.
//
//   graph NAME(from: chan<i64>, to: chan<i64>, k: i64) { ... }
//
// A graph with parameters is a node of other graphs: the edges it reads,
// then those it writes, then its arguments.
//
// Every graph becomes a function, NAME.graph: calls of lib/graph.al that
// describe its edges and its nodes, with a closure for every node that
// makes the coroutine of a copy.  A node that is a graph is a call of the
// function of that graph.  The function main of the program calls the
// function of the graph without parameters that no graph uses as a node
// (gp_lower).

let g_gp_name: string = 0      // the name of the graph, 0 without one
let g_gp_line: i64 = 0
let g_gp_edge: i64 = 0      // edges of 48 bytes: the name (0: between two
let g_gp_edges: i64 = 0     //   nodes), +8 the type of the values (0: not
                            //   known yet), +16 the line, +24 the nodes
                            //   that write it, +32 those that read it,
                            //   +40 its size, an expression; 0 for a
                            //   parameter of the graph
let g_gp_node: i64 = 0      // nodes of 96 bytes: the name, +8 the host
let g_gp_nodes: i64 = 0     //   (0: none), +16 the line, +24 how many
                            //   copies (0: one), +32 the arguments, +40
                            //   and +48 the ports read and written, +56
                            //   1 when the host is a group, + 2 for
                            //   spawn NAME, +64 the names in the arguments
                            //   (clo_free_names), +72 the graph that
                            //   the node is, plus 1 (0: none), +80 the
                            //   part of the library that it is
                            //   (gp_part_kind), 11 for a route of the
                            //   program, 0 for a coroutine, a function
                            //   or a graph, +88 the number of that
                            //   route; for a coroutine that yields its
                            //   form, and for spawn the graph that it
                            //   starts, plus 1 (0: a coroutine)
let g_gp_port: i64 = 0      // ports of 16 bytes, the edge and the next
let g_gp_ports: i64 = 1     //   port of the node; 0 ends a list.  One
                            //   table for all graphs
let g_gp_code: i64 = 0      // the statements of its function so far, and
let g_gp_last: i64 = 0      //   the last
let g_gp_ecall: i64 = 0     // for every edge the call of graph_edge that
                            //   describes it (0 for a parameter)
let g_gp_params: i64 = 0    // the parameters of the graph (parse_params)
let g_gp_pck: i64 = 0       // the closures of parts, 48 bytes each: the
let g_gp_pcks: i64 = 0      //   call of graph_part, the closure, the kind
let g_gp_pck_cap: i64 = 0   //   of the part, the types of the edges it
                            //   reads and writes, the line (gp_ck_part)
let g_gp_rcoro: i64 = 0     // for every route two words: 1 when its
                            //   coroutine as a node is written, with one
                            //   edge and with one for each arm

// A program may have several graphs.  The variables above and the places
// below are those of one of them, the open one; the others wait in records
// of 256 bytes (gp_keep writes one, gp_open reads it):
//   +0 name, +8 line, +16 where, +24 edge, +32 edges, +40 node, +48 nodes,
//   +56 st, +64 nst, +72 nat, +80 eat, +88 use, +96 nuse, +104 kw,
//   +112 open, +120 close, +128 code, +136 last, +144 params, +152 ecall,
//   +160 pat, +168 npat, +200 how many nodes of graphs it is,
//   +208 for gp_walk: 1 while its nodes are looked at, 2 afterwards
let g_gp_graph: i64 = 0
let g_gp_graphs: i64 = 0
let g_gp_cur: i64 = 0       // the open one
let g_gp_main: i64 = 0      // the graph of the program, plus 1; 0: none

// Where the parts of the graph are in its file, for --emit-graph: a place
// is two words, its first byte and the byte after it, both 0 when the
// part is left out.
let g_gp_kw: i64 = 0        // the token of the word graph
let g_gp_open: i64 = 0      // the byte after { and the first byte of }
let g_gp_close: i64 = 0
let g_gp_st: i64 = 0        // statements, 24 bytes each: the kind (1 let,
let g_gp_nst: i64 = 0       //   2 edge, 3 chain) and its place
let g_gp_nat: i64 = 0       // nodes, 88 bytes each: the statement, the
                            //   node, @HOST/, the name, [COPIES] and
                            //   (ARGUMENTS)
let g_gp_eat: i64 = 0       // edges, 64 bytes each: the statement (-1:
                            //   none), the name, the type in < >, the size
                            //   in ( ), the byte after >
let g_gp_use: i64 = 0       // names of edges in chains, 24 bytes each:
let g_gp_nuse: i64 = 0      //   the edge and the place
let g_gp_pat: i64 = 0       // the names of the parameters, a place each
let g_gp_npat: i64 = 0      //   (the first 64)

// The place of the tokens t0 to t1 (both in it) at address a.
fn gp_span(a: i64, t0: i64, t1: i64) (r: i64)
{
    __mem_store(a, __mem_load(g_tok_pos + t0 * 8))
    __mem_store(a + 8, __mem_load(g_tok_end + t1 * 8))
    mut r = 0
}

// What the variables say about the open graph goes into its record.
fn gp_keep() (r: i64)
{
    let p: i64 = 0
    if g_gp_graphs > 0 {
        mut p = g_gp_graph + g_gp_cur * 256
        __mem_store(p, g_gp_name)
        __mem_store(p + 8, g_gp_line)
        __mem_store(p + 16, g_gp_where)
        __mem_store(p + 24, g_gp_edge)
        __mem_store(p + 32, g_gp_edges)
        __mem_store(p + 40, g_gp_node)
        __mem_store(p + 48, g_gp_nodes)
        __mem_store(p + 56, g_gp_st)
        __mem_store(p + 64, g_gp_nst)
        __mem_store(p + 72, g_gp_nat)
        __mem_store(p + 80, g_gp_eat)
        __mem_store(p + 88, g_gp_use)
        __mem_store(p + 96, g_gp_nuse)
        __mem_store(p + 104, g_gp_kw)
        __mem_store(p + 112, g_gp_open)
        __mem_store(p + 120, g_gp_close)
        __mem_store(p + 128, g_gp_code)
        __mem_store(p + 136, g_gp_last)
        __mem_store(p + 144, g_gp_params)
        __mem_store(p + 152, g_gp_ecall)
        __mem_store(p + 160, g_gp_pat)
        __mem_store(p + 168, g_gp_npat)
    }
    mut r = 0
}

// The graph g becomes the open one.
fn gp_open(g: i64) (r: i64)
{
    mut r = gp_keep()
    mut r = gp_load(g)
}

// The variables get what the record of the graph g says, and the open
// graph is not kept first (--emit-graph, which only reads them).
fn gp_load(g: i64) (r: i64)
{
    let p: i64 = 0
    mut p = g_gp_graph + g * 256
    mut g_gp_cur = g
    mut g_gp_name = __mem_load(p)
    mut g_gp_line = __mem_load(p + 8)
    mut g_gp_where = __mem_load(p + 16)
    mut g_gp_edge = __mem_load(p + 24)
    mut g_gp_edges = __mem_load(p + 32)
    mut g_gp_node = __mem_load(p + 40)
    mut g_gp_nodes = __mem_load(p + 48)
    mut g_gp_st = __mem_load(p + 56)
    mut g_gp_nst = __mem_load(p + 64)
    mut g_gp_nat = __mem_load(p + 72)
    mut g_gp_eat = __mem_load(p + 80)
    mut g_gp_use = __mem_load(p + 88)
    mut g_gp_nuse = __mem_load(p + 96)
    mut g_gp_kw = __mem_load(p + 104)
    mut g_gp_open = __mem_load(p + 112)
    mut g_gp_close = __mem_load(p + 120)
    mut g_gp_code = __mem_load(p + 128)
    mut g_gp_last = __mem_load(p + 136)
    mut g_gp_params = __mem_load(p + 144)
    mut g_gp_ecall = __mem_load(p + 152)
    mut g_gp_pat = __mem_load(p + 160)
    mut g_gp_npat = __mem_load(p + 168)
    mut r = 0
}

// A new graph, which is the open one now: its number.
fn gp_new(name: string, line: i64) (r: i64)
{
    mut r = gp_keep()
    if g_gp_graph == 0 {
        mut g_gp_graph = malloc(262144)
        mut g_gp_port = malloc(131072)
    }
    if g_gp_graphs >= 1024 {
        mut r = error_at(line, "too many graphs in one program (limit 1024)", name)
        mut g_gp_graphs = 1023
    }
    mut g_gp_cur = g_gp_graphs
    mut g_gp_graphs = g_gp_graphs + 1
    mut g_gp_name = name
    mut g_gp_line = line
    mut g_gp_where = line
    mut g_gp_edge = malloc(49152)
    mut g_gp_edges = 0
    mut g_gp_node = malloc(98304)
    mut g_gp_nodes = 0
    mut g_gp_st = malloc(24576)
    mut g_gp_nst = 0
    mut g_gp_nat = malloc(90112)
    mut g_gp_eat = malloc(65536)
    mut g_gp_use = malloc(196608)
    mut g_gp_nuse = 0
    mut g_gp_ecall = malloc(8192)
    mut g_gp_pat = malloc(1024)
    mut g_gp_npat = 0
    mut g_gp_kw = 0
    mut g_gp_open = 0
    mut g_gp_close = 0
    mut g_gp_code = 0
    mut g_gp_last = 0
    mut g_gp_params = 0
    mut r = gp_keep()
    mut r = g_gp_cur
}

// The graph with this name, or -1.
fn gp_find(name: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0 - 1
    while i < g_gp_graphs {
        if my_str_eq(__mem_load(g_gp_graph + i * 256), name) == 1 { mut r = i }
        mut i = i + 1
    }
}

// The function that describes the graph with this name.
fn gp_fn_name(name: string) (r: string)
{
    mut r = str_join(name, ".graph")
}

// The variables of that function with the number of the edge e of the
// open graph, and of its node i.
fn gp_edge_var(e: i64) (r: string)
{
    mut r = str_join("graph.e", int_text(e))
    if __mem_load(g_gp_edge + e * 48 + 40) == 0 { mut r = __mem_load(g_gp_edge + e * 48) }
}
fn gp_node_var(i: i64) (r: string)
{
    mut r = str_join("graph.n", int_text(i))
}

// The statement mut NAME = VALUE.
fn gp_set(name: string, value: i64) (r: i64)
{
    mut r = emit_let(name, 0, value)
    __mem_store(g_ast_c + r * 8, 1)
    mut r = r + 0
}

// One more statement of the function of the open graph.
fn gp_stmt(s: i64) (r: i64)
{
    let w: i64 = 0
    mut w = emit_stmtlist(s, 0)
    if g_gp_code == 0 {
        mut g_gp_code = w
    } else {
        __mem_store(g_ast_b + g_gp_last * 8, w)
    }
    mut g_gp_last = w
    mut r = 0
}

// An argument list of up to three expressions; a and the rest are 0 when
// there are fewer.
fn gp_args(a: i64, b: i64, c: i64) (r: i64)
{
    mut r = 0
    if c != 0 { mut r = emit_stmtlist(c, 0) }
    if b != 0 { mut r = emit_stmtlist(b, r) }
    if a != 0 { mut r = emit_stmtlist(a, r) }
}

// The edge with this name, or -1.
fn gp_edge_find(name: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0 - 1
    while i < g_gp_edges {
        if __mem_load(g_gp_edge + i * 48) != 0 {
            if my_str_eq(__mem_load(g_gp_edge + i * 48), name) == 1 { mut r = i }
        }
        mut i = i + 1
    }
}

// One more edge, and the statement that describes it; the size 0 is a
// parameter of the graph, which needs none.
fn gp_edge_add(name: string, el: i64, size: i64, line: i64) (r: i64)
{
    let e: i64 = 0
    let c: i64 = 0
    mut r = g_gp_edges
    if g_gp_edges >= 1024 {
        mut e = error_at(line, "too many edges in a graph (limit 1024)", 0)
        mut r = 0
    } else {
        mut e = g_gp_edge + g_gp_edges * 48
        __mem_store(e, name)
        __mem_store(e + 8, el)
        __mem_store(e + 16, line)
        __mem_store(e + 40, size)
        mut e = g_gp_eat + g_gp_edges * 64
        __mem_store(e, 0 - 1)
        __mem_store(e + 8, 0)
        __mem_store(e + 16, 0)
        __mem_store(e + 24, 0)
        __mem_store(e + 32, 0)
        __mem_store(e + 40, 0)
        __mem_store(e + 48, 0)
        __mem_store(e + 56, 0)
        __mem_store(g_gp_ecall + g_gp_edges * 8, 0)
        mut g_gp_edges = g_gp_edges + 1
        if size != 0 {
            // the type may become known later only: gp_edge_types fills
            // it in
            if name == 0 { mut name = "" }
            mut c = emit_stmtlist(emit_str(name), emit_stmtlist(emit_str(ty_name(el)), gp_args(size, emit_int(0), emit_int(r))))
            mut c = emit_call("graph_edge", c)
            __mem_store(g_gp_ecall + r * 8, c)
            mut e = gp_stmt(emit_let(gp_edge_var(r), TY_I64, c))
        }
    }
}

// The edge e behind the list of ports at address a (+40 or +48 of a node).
fn gp_port_add(a: i64, e: i64) (r: i64)
{
    let p: i64 = 0
    mut p = __mem_load(a)
    if g_gp_ports >= 8192 {
        mut r = error_at(cur_line(), "too many connections in the graphs of a program (limit 8191)", 0)
    } else {
        __mem_store(g_gp_port + g_gp_ports * 16, e)
        __mem_store(g_gp_port + g_gp_ports * 16 + 8, 0)
        if p == 0 {
            __mem_store(a, g_gp_ports)
        } else {
            while __mem_load(g_gp_port + p * 16 + 8) != 0 { mut p = __mem_load(g_gp_port + p * 16 + 8) }
            __mem_store(g_gp_port + p * 16 + 8, g_gp_ports)
        }
        mut g_gp_ports = g_gp_ports + 1
    }
    mut r = 0
}

// NAME = chan<T>(SIZE): the current token is NAME.
fn gp_parse_edge() (r: i64)
{
    let name: i64 = 0
    let line: i64 = 0
    let ty: i64 = 0
    let el: i64 = 0
    let size: i64 = 0
    let ok: i64 = 0
    let tn: i64 = 0
    let tt: i64 = 0
    let ts: i64 = 0
    let te: i64 = 0
    mut name = cur_val()
    mut line = cur_line()
    mut tn = g_tok_idx
    mut r = advance()
    mut r = advance()
    mut tt = g_tok_idx
    mut ty = parse_type_ext()
    if ty_kind(ty) == TYK_CHAN { mut ok = 1 }
    mut el = ty_of(ty)
    if ok == 0 {
        mut r = error_at(line, "an edge is declared as NAME = chan<TYPE>(SIZE)", name)
        mut el = TY_I64
    }
    if gp_type_ok(el) == 0 {
        mut r = error_at(line, "a vector cannot go through an edge: it is a local of a kernel fn", ty_name(el))
    }
    mut te = g_tok_idx - 1
    if is_op(40) == 1 && cur_line() == line {
        mut r = advance()
        mut ts = g_tok_idx
        mut size = parse_expr()
        if g_tok_idx > ts { mut ts = (ts << 20) + g_tok_idx - 1 } else { mut ts = 0 }
        mut r = expect_op(41, "expected ) after the size of the edge")
    }
    if size == 0 { mut size = emit_int(8) }
    if gp_edge_find(name) >= 0 { mut r = error_at(line, "this edge is declared twice", name) }
    mut ok = g_gp_edges
    mut r = gp_edge_add(name, el, size, line)
    if g_gp_edges > ok {
        // where it is: chan < TYPE > are the tokens tt to te
        mut ok = g_gp_eat + ok * 64
        __mem_store(ok, g_gp_nst)
        mut r = gp_span(ok + 8, tn, tn)
        if te >= tt + 3 { mut r = gp_span(ok + 24, tt + 2, te - 1) }
        if ts != 0 { mut r = gp_span(ok + 40, ts >> 20, ts & 1048575) }
        __mem_store(ok + 56, __mem_load(g_tok_end + te * 8))
    }
}

// 1 when values of the type t can go through an edge: every type that a
// channel carries, so all but the vectors.  What goes from one host to
// another is less (gp_flat).
fn gp_type_ok(t: i64) (r: i64)
{
    mut r = 1
    if code_is_vec(t) == 1 { mut r = 0 }
}

// 1 when a value of the type t means the same on every host as the bytes
// it is: a number, a bool, or a struct of those.  Otherwise 0, and
// g_gp_why_t is the type that is in the way and g_gp_why_f the field that
// has it (0: the value itself).
let g_gp_why_t: i64 = 0
let g_gp_why_f: i64 = 0
fn gp_flat_in(t: i64) (r: i64)
{
    let st: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut r = 0
    if t == TY_BOOL { mut r = 1 }
    if t >= TY_I8 && t <= TY_F64 { mut r = 1 }
    if code_is_struct(t) == 1 {
        mut r = 1
        mut st = ty_of(t)
        mut i = __mem_load(g_st_first + st * 8)
        mut n = i + __mem_load(g_st_n + st * 8)
        while i < n && r == 1 {
            if gp_flat_in(__mem_load(g_sf_ty + i * 8)) == 0 {
                mut r = 0
                // the way to the field: line.name
                if g_gp_why_f == 0 {
                    mut g_gp_why_f = __mem_load(g_sf_field + i * 8)
                } else {
                    mut g_gp_why_f = str_join(str_join(__mem_load(g_sf_field + i * 8), "."), g_gp_why_f) + 0
                }
            }
            mut i = i + 1
        }
    } else {
        if r == 0 {
            mut g_gp_why_t = t
            mut g_gp_why_f = 0
        }
    }
}

// 1 when a value of the type t can go from one host to another, into a
// file and through a connection: a number, a bool, a message, or a struct
// of numbers, bools and such structs.
fn gp_flat(t: i64) (r: i64)
{
    mut g_gp_why_t = 0
    mut g_gp_why_f = 0
    mut r = 1
    if t != TY_MSG { mut r = gp_flat_in(t) }
}

// "  it carries T, whose field F is a U" or "  it carries T", after
// gp_flat has said no to T.
fn gp_flat_why(t: i64) (r: i64)
{
    mut r = err_puts("  it carries ")
    mut r = err_puts(ty_name(t))
    if g_gp_why_f != 0 {
        mut r = err_puts(", whose field ")
        mut r = err_puts(g_gp_why_f)
        mut r = err_puts(" is of the type ")
        mut r = err_puts(ty_name(g_gp_why_t))
    }
    mut r = err_newline()
}

// 1 when one of the n nodes of the table at has the host, and as a group
// where group is 0 or the other way round.
fn gp_group_differs(at: i64, n: i64, host: i64, group: i64) (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    mut r = 0
    while i < n {
        mut p = at + i * 96
        if __mem_load(p + 8) != 0 && r == 0 {
            if my_str_eq(__mem_load(p + 8), host) == 1 {
                if (__mem_load(p + 56) & 1) != group { mut r = 1 }
            }
        }
        mut i = i + 1
    }
}

// The host is a group in all nodes of the graphs of a program or in none.
fn gp_check_group(nd: i64, host: i64, group: i64) (r: i64)
{
    let g: i64 = 0
    let rec: i64 = 0
    mut r = gp_group_differs(g_gp_node, g_gp_nodes, host, group)
    while g < g_gp_graphs {
        mut rec = g_gp_graph + g * 256
        if g != g_gp_cur && r == 0 {
            mut r = gp_group_differs(__mem_load(rec + 40), __mem_load(rec + 48), host, group)
        }
        mut g = g + 1
    }
    if r == 1 {
        mut r = error_at(__mem_load(nd + 16), "a host is a group (@HOST[]/) in all nodes or in none", host)
    }
    if group == 1 {
        if my_str_eq(host, "here") == 1 {
            mut r = error_at(__mem_load(nd + 16), "here is one host, not a group", 0)
        }
    }
}

// 1 when the current token is the word spawn in front of a node: spawn
// NAME, with the name on the same line.  spawn alone is a name.
fn gp_is_spawn() (r: i64)
{
    mut r = 0
    if cur_type() == 1 {
        if my_str_eq(cur_val(), "spawn") == 1 {
            if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == 1 {
                if __mem_load(g_tok_line + (g_tok_idx + 1) * 8) == cur_line() { mut r = 1 }
            }
        }
    }
}

// [@HOST/][spawn ]NAME[[COPIES]][(ARGUMENTS)]: its number, or -1 after an
// error.  With spawn, +56 of the node has 2 added, and [COPIES] is how many
// of what it starts may run at once (on each host of a group).
fn gp_parse_node() (r: i64)
{
    let host: i64 = 0
    let name: i64 = 0
    let line: i64 = 0
    let nd: i64 = 0
    let e: i64 = 0
    let ok: i64 = 0
    let group: i64 = 0
    let t0: i64 = 0
    let tn: i64 = 0
    let tc: i64 = 0
    let ta: i64 = 0
    let sp: i64 = 0
    let th: i64 = 0
    mut ok = 1
    mut group = 0
    mut t0 = g_tok_idx
    mut tc = 0 - 1
    mut ta = 0 - 1
    if is_op(64) == 1 {
        mut e = advance()
        mut ok = 0
        if cur_type() == 1 {
            mut host = cur_val()
            mut e = advance()
            if is_op(91) == 1 {
                mut e = advance()
                if is_op(93) == 1 {
                    mut e = advance()
                    mut group = 1
                }
            }
            if is_op(47) == 1 {
                mut e = advance()
                mut ok = 1
            }
        }
        if ok == 0 { mut e = error_at(cur_line(), "a node on a host is written @HOST/NODE, on a group of hosts @HOST[]/NODE", host) }
    }
    // spawn NAME: a new NAME for every value of the edge it reads
    mut th = g_tok_idx
    if ok == 1 && gp_is_spawn() == 1 {
        mut e = advance()
        mut sp = 1
    }
    if ok == 1 && cur_type() != 1 && is_kw(24) == 0 {
        mut e = error_at(cur_line(), "expected a node or an edge of the graph (a name that is not a word of the language)", 0)
        mut ok = 0
    }
    if g_gp_nodes >= 1024 {
        mut e = error_at(cur_line(), "too many nodes in a graph (limit 1024)", 0)
        mut ok = 0
    }
    mut r = 0 - 1
    if ok == 1 {
        mut name = cur_val()
        // route(F), the part of the library
        if is_kw(24) == 1 { mut name = "route" + 0 }
        mut line = cur_line()
        mut tn = g_tok_idx
        mut e = advance()
        if host != 0 {
            if gp_edge_find(name) >= 0 { mut e = error_at(line, "an edge belongs to no host, only a node does", name) }
        }
        mut nd = g_gp_node + g_gp_nodes * 96
        __mem_store(nd, name)
        __mem_store(nd + 8, host)
        __mem_store(nd + 16, line)
        __mem_store(nd + 56, group)
        if host != 0 { mut e = gp_check_group(nd, host, group) }
        if sp == 1 { __mem_store(nd + 56, group + 2) }
        // on the same line: the next one may begin with a parenthesis
        if is_op(91) == 1 && cur_line() == line {
            mut tc = g_tok_idx
            mut e = advance()
            __mem_store(nd + 24, parse_expr())
            if is_op(93) == 1 {
                mut e = advance()
            } else {
                mut e = error_at(line, "expected ] after the number of copies", name)
            }
        }
        if tc >= 0 { mut tc = (tc << 20) + g_tok_idx - 1 }
        if is_op(40) == 1 && cur_line() == line {
            mut ta = g_tok_idx
            __mem_store(nd + 32, gp_parse_args(name))
            __mem_store(nd + 64, clo_free_names(ta, g_tok_idx, 0, 0))
            mut ta = (ta << 20) + g_tok_idx - 1
        }
        // where it is
        mut nd = g_gp_nat + g_gp_nodes * 88
        mut e = 8
        while e < 88 {
            __mem_store(nd + e, 0)
            mut e = e + 8
        }
        __mem_store(nd, g_gp_nst)
        mut r = gp_span(nd + 8, t0, g_tok_idx - 1)
        // @HOST/ ends before spawn
        if th > t0 { mut r = gp_span(nd + 24, t0, th - 1) }
        mut r = gp_span(nd + 40, tn, tn)
        if tc >= 0 { mut r = gp_span(nd + 56, tc >> 20, tc & 1048575) }
        if ta >= 0 { mut r = gp_span(nd + 72, ta >> 20, ta & 1048575) }
        mut r = g_gp_nodes
        mut g_gp_nodes = g_gp_nodes + 1
    }
}

// The arguments in the parentheses, as a list of expressions.
fn gp_parse_args(name: i64) (r: i64)
{
    let e: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let more: i64 = 0
    mut e = advance()
    mut r = 0
    if is_op(41) == 0 { mut more = 1 }
    while more == 1 {
        mut w = emit_stmtlist(parse_expr(), 0)
        if r == 0 {
            mut r = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        if is_op(44) == 1 {
            mut e = advance()
        } else {
            mut more = 0
        }
    }
    if is_op(41) == 1 {
        mut e = advance()
    } else {
        mut e = error_at(cur_line(), "expected , or ) in the arguments of", name)
    }
}

// Edges and nodes with |> between them.
fn gp_parse_chain() (r: i64)
{
    let prev: i64 = 0       // the node before this item, or -1
    let nd: i64 = 0
    let more: i64 = 0
    let first: i64 = 0
    let e: i64 = 0
    let p: i64 = 0
    let line: i64 = 0
    let many: i64 = 0
    mut prev = 0 - 1
    mut more = 1
    mut first = 1
    // the edges of this item and of the item before it (their lists are
    // kept at the end of the table of ports)
    let here: i64 = 0
    let before: i64 = 0
    mut here = malloc(16)
    mut before = malloc(16)
    while more == 1 {
        mut line = cur_line()
        mut nd = 0 - 1
        __mem_store(here, 0)
        mut many = is_op(40)
        if many == 1 { mut r = advance() }
        mut e = 0 - 1
        if cur_type() == 1 && gp_is_spawn() == 0 { mut e = gp_edge_find(cur_val()) }
        if many == 1 || e >= 0 {
            mut p = 1
            while p == 1 {
                if e < 0 {
                    if cur_type() == 1 {
                        mut r = error_at(line, "there is no edge with this name (NAME = chan<TYPE>(SIZE) declares one)", cur_val())
                    } else {
                        mut r = error_at(line, "expected the name of an edge", 0)
                    }
                    mut more = 0
                } else {
                    mut r = gp_port_add(here, e)
                    if g_gp_nuse < 8192 {
                        __mem_store(g_gp_use + g_gp_nuse * 24, e)
                        mut r = gp_span(g_gp_use + g_gp_nuse * 24 + 8, g_tok_idx, g_tok_idx)
                        mut g_gp_nuse = g_gp_nuse + 1
                    }
                }
                mut r = advance()
                mut p = 0
                if many == 1 && is_op(44) == 1 && more == 1 {
                    mut r = advance()
                    mut p = 1
                    mut e = 0 - 1
                    if cur_type() == 1 { mut e = gp_edge_find(cur_val()) }
                }
            }
            if many == 1 && more == 1 {
                if is_op(41) == 1 {
                    mut r = advance()
                } else {
                    mut r = error_at(line, "expected , or ) between the edges", 0)
                    mut more = 0
                }
            }
        } else {
            mut nd = gp_parse_node()
            if nd < 0 { mut more = 0 }
        }
        if more == 1 && first == 0 {
            if nd >= 0 && prev >= 0 {
                // an edge without a name, with the line of its reader
                mut e = gp_edge_add(0, 0, emit_int(8), line)
                mut r = gp_port_add(g_gp_node + prev * 96 + 48, e)
                mut r = gp_port_add(g_gp_node + nd * 96 + 40, e)
            }
            if nd >= 0 && prev < 0 { __mem_store(g_gp_node + nd * 96 + 40, __mem_load(before)) }
            if nd < 0 && prev >= 0 { __mem_store(g_gp_node + prev * 96 + 48, __mem_load(here)) }
            if nd < 0 && prev < 0 {
                mut r = error_at(line, "two edges follow each other: a node must stand between them", 0)
            }
        }
        mut prev = nd
        __mem_store(before, __mem_load(here))
        if more == 1 {
            if is_op(PIPE_CODE) == 1 {
                mut r = advance()
            } else {
                mut more = 0
                if first == 1 && prev < 0 {
                    mut r = error_at(line, "an edge alone does nothing: connect it to a node with |>", 0)
                }
            }
        } else {
            // after an error: on to the next line
            while cur_type() != 0 && is_op(125) == 0 && cur_line() == line { mut r = advance() }
        }
        mut first = 0
    }
    mut r = 0
}

// Count for every edge of the open graph the nodes that write it and
// those that read it.
fn gp_directions() (r: i64)
{
    let i: i64 = 0
    let nd: i64 = 0
    let p: i64 = 0
    let e: i64 = 0
    while i < g_gp_nodes {
        mut nd = g_gp_node + i * 96
        mut p = __mem_load(nd + 40)
        while p > 0 {
            mut e = g_gp_edge + __mem_load(g_gp_port + p * 16) * 48
            __mem_store(e + 32, __mem_load(e + 32) + 1)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut p = __mem_load(nd + 48)
        while p > 0 {
            mut e = g_gp_edge + __mem_load(g_gp_port + p * 16) * 48
            __mem_store(e + 24, __mem_load(e + 24) + 1)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut i = i + 1
    }
    mut r = 0
}

// The parameters of the open graph: those that are edges come first, and
// are its first edges.
fn gp_parse_params(params: i64, line: i64) (r: i64)
{
    let p: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let rest: i64 = 0
    mut g_gp_params = params
    mut p = params
    while p > 0 {
        mut par = __mem_load(g_ast_a + p * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty == 0 {
            mut r = error_at(line, "a parameter of a graph needs a type: chan<TYPE> for an edge", __mem_load(g_ast_val + par * 8))
            mut ty = TY_I64
        }
        if ty_kind(ty) == TYK_CHAN {
            if rest == 1 {
                mut r = error_at(line, "the edges come first among the parameters of a graph: those it reads, those it writes, then its arguments", __mem_load(g_ast_val + par * 8))
            }
            if gp_type_ok(ty_of(ty)) == 0 {
                mut r = error_at(line, "a vector cannot go through an edge: it is a local of a kernel fn", ty_name(ty_of(ty)))
            }
            mut r = gp_edge_add(__mem_load(g_ast_val + par * 8), ty_of(ty), 0, line)
        } else {
            mut rest = 1
        }
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut r = 0
}

// The places of the names of the parameters of the open graph, for
// --emit-graph: after the word graph (the token kw) and the name comes
// ( NAME: TYPE, NAME: TYPE ), and a name is what follows ( or a comma
// that is in no other parentheses.
fn gp_param_places(kw: i64) (r: i64)
{
    let t: i64 = 0
    let depth: i64 = 0
    let first: i64 = 1
    let ty: i64 = 0
    let v: i64 = 0
    mut t = kw + 1
    if __mem_load(g_tok_type + t * 8) == 1 { mut t = t + 1 }
    if __mem_load(g_tok_type + t * 8) == 4 {
        if __mem_load(g_tok_val + t * 8) == 40 { mut depth = 1 }
    }
    mut t = t + 1
    while depth > 0 {
        mut ty = __mem_load(g_tok_type + t * 8)
        mut v = __mem_load(g_tok_val + t * 8)
        if ty == 0 { mut depth = 0 }
        if ty == 4 {
            if v == 40 || v == 91 { mut depth = depth + 1 }
            if v == 41 || v == 93 { mut depth = depth - 1 }
            if v == 44 && depth == 1 { mut first = 1 }
        }
        if ty == 1 && depth == 1 {
            if first == 1 && g_gp_npat < 64 {
                mut r = gp_span(g_gp_pat + g_gp_npat * 16, t, t)
                mut g_gp_npat = g_gp_npat + 1
            }
            mut first = 0
        }
        mut t = t + 1
    }
    mut r = 0
}

// The statements between the braces of the graph named name, whose word
// graph is the token kw.
fn gp_parse(name: string, line: i64, params: i64, kw: i64) (r: i64)
{
    let at: i64 = 0
    if gp_find(name) >= 0 {
        mut r = error_at(line, "there is a graph of this name already", name)
    }
    mut r = gp_new(name, line)
    mut g_gp_kw = kw
    mut r = gp_param_places(kw)
    mut r = gp_parse_params(params, line)
    mut g_gp_open = __mem_load(g_tok_end + (g_tok_idx - 1) * 8)
    let kind: i64 = 0
    while is_op(125) == 0 && cur_type() != 0 {
        mut at = g_tok_idx
        if is_kw(2) == 1 {
            mut kind = 1
            mut r = gp_stmt(parse_let())
        } else {
            if cur_type() == 1 && __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == 4 && __mem_load(g_tok_val + (g_tok_idx + 1) * 8) == 61 {
                mut kind = 2
                mut r = gp_parse_edge()
            } else {
                mut kind = 3
                mut r = gp_parse_chain()
            }
        }
        if g_tok_idx == at {
            mut r = advance()
        } else {
            if g_gp_nst < 1024 {
                __mem_store(g_gp_st + g_gp_nst * 24, kind)
                mut r = gp_span(g_gp_st + g_gp_nst * 24 + 8, at, g_tok_idx - 1)
                mut g_gp_nst = g_gp_nst + 1
            }
        }
    }
    mut g_gp_close = __mem_load(g_tok_pos + g_tok_idx * 8)
    if is_op(125) == 1 {
        mut r = advance()
    } else {
        mut r = error_at(line, "the graph has no closing brace", name)
    }
    mut r = gp_directions()
}

// The function named name, or 0.
fn gp_function(name: string) (r: i64)
{
    let l: i64 = 0
    let nd: i64 = 0
    mut l = g_func_list
    mut r = 0
    while l > 0 {
        mut nd = __mem_load(g_ast_a + l * 8)
        if my_str_eq(__mem_load(g_ast_val + nd * 8), name) == 1 { mut r = nd }
        mut l = __mem_load(g_ast_b + l * 8)
    }
}

// The length of a list of parameters or of arguments, or of ports.
fn gp_count(l: i64) (r: i64)
{
    mut r = 0
    while l > 0 {
        mut r = r + 1
        mut l = __mem_load(g_ast_b + l * 8)
    }
}
fn gp_port_count(p: i64) (r: i64)
{
    mut r = 0
    while p > 0 {
        mut r = r + 1
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
}

// Node nd uses the edge e with the type t (0: it does not say).
fn gp_edge_use(nd: i64, e: i64, t: i64) (r: i64)
{
    let p: i64 = 0
    let have: i64 = 0
    mut r = 0
    mut p = g_gp_edge + e * 48
    mut have = __mem_load(p + 8)
    if t != 0 {
        if have == 0 {
            __mem_store(p + 8, t)
            if gp_type_ok(t) == 0 {
                mut r = error_at(__mem_load(nd + 16), "a vector cannot go through an edge: it is a local of a kernel fn", ty_name(t))
            }
        } else {
            if have != t {
                mut r = error_at(__mem_load(nd + 16), "this node has another type for the values of an edge than the edge or its other end", __mem_load(nd))
                mut r = err_puts("  the values are ")
                mut r = err_puts(ty_name(have))
                mut r = err_puts(", the node has ")
                mut r = err_puts(ty_name(t))
                mut r = err_newline()
            }
        }
    }
}

// "NODE gets N of the edges it reads, N ... and has N parameters".
fn gp_count_error(nd: i64, nin: i64, nout: i64, args: i64, params: i64) (r: i64)
{
    mut r = error_at(__mem_load(nd + 16), "the parameters of this node do not fit: first the channels it reads, then those it writes, then its arguments", __mem_load(nd))
    mut r = err_puts("  it reads ")
    mut r = err_num(nin)
    mut r = err_puts(", writes ")
    mut r = err_num(nout)
    mut r = err_puts(" and has ")
    mut r = err_num(args)
    mut r = err_puts(" more, and the parameters are ")
    mut r = err_num(params)
    mut r = err_newline()
}

// --- coroutines that yield as nodes ---
//
// A coroutine whose results are streams, stream<T> each, is a node whose
// results are the edges it writes, in their order: what it yields goes on
// the edge of its result (yield PORT <- v); a plain yield goes on that
// of the port it used last (the first one before).  Form 1: its parameters are the channels it reads, then
// its arguments.  Form 2: no channel among its parameters, and it reads
// one edge: for each value of that edge it yields one value, which takes
// the place of the value that came.  lib/graph.al resumes it
// (graph_part(11, ...), graph_yields) and closes the edges when it ends.

// The form of the node nd, the coroutine f with n parameters, that reads
// nin edges and writes nout: 0 when its results are not the edges it
// writes.
fn gp_yield_form(nd: i64, f: i64, n: i64, nin: i64, nout: i64) (r: i64)
{
    let rets: i64 = 0
    let l: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let nargs: i64 = 0
    let ok: i64 = 0
    mut r = 0
    mut nargs = gp_count(__mem_load(nd + 32))
    mut rets = __mem_load(g_ast_b + f * 8)
    mut ok = 0
    if nout > 0 && gp_count(rets) == nout && n != nin + nout + nargs { mut ok = 1 }
    mut l = rets
    while l > 0 && ok == 1 {
        mut par = __mem_load(g_ast_a + l * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty_kind(ty) != TYK_STREAM { mut ok = 0 }
        mut l = __mem_load(g_ast_b + l * 8)
    }
    if ok == 1 {
        if n == nin + nargs { mut r = 1 }
        if n == nargs && nin == 1 { mut r = 2 }
    }
}

// The node nd is the coroutine f that yields, in form 1 or 2: its
// parameters and its results against the edges.
fn gp_check_yields(nd: i64, f: i64, form: i64) (r: i64)
{
    let params: i64 = 0
    let p: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let t: i64 = 0
    let l: i64 = 0
    mut r = 0
    mut params = __mem_load(g_ast_a + f * 8)
    if form == 1 {
        mut p = __mem_load(nd + 40)
        while p > 0 {
            mut par = __mem_load(g_ast_a + params * 8)
            mut ty = __mem_load(g_ast_a + par * 8)
            mut t = 0
            if ty_kind(ty) == TYK_CHAN {
                mut t = ty_of(ty)
            } else {
                if ty != TY_I64 {
                    mut r = error_at(__mem_load(nd + 16), "this parameter gets a channel of the graph, so its type is chan<TYPE>", __mem_load(g_ast_val + par * 8))
                }
            }
            mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), t)
            mut params = __mem_load(g_ast_b + params * 8)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
    }
    while params != 0 {
        mut par = __mem_load(g_ast_a + params * 8)
        if ty_kind(__mem_load(g_ast_a + par * 8)) == TYK_CHAN {
            mut r = error_at(__mem_load(nd + 16), "this parameter gets an argument of the node, not an edge: the edges come first", __mem_load(g_ast_val + par * 8))
        }
        mut params = __mem_load(g_ast_b + params * 8)
    }
    mut p = __mem_load(nd + 48)
    mut l = __mem_load(g_ast_b + f * 8)
    while p > 0 && l > 0 {
        mut par = __mem_load(g_ast_a + l * 8)
        mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(__mem_load(g_ast_a + par * 8)))
        mut l = __mem_load(g_ast_b + l * 8)
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    mut r = 0
}

// Compare the node nd with its function f, and note what that says about
// the types of its edges.
fn gp_check_node(nd: i64, f: i64) (r: i64)
{
    let params: i64 = 0
    let n: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let par: i64 = 0
    let t: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let form: i64 = 0
    mut params = __mem_load(g_ast_a + f * 8)
    mut nin = gp_port_count(__mem_load(nd + 40))
    mut nout = gp_port_count(__mem_load(nd + 48))
    if __mem_load(nd + 56) == 1 && nin != 1 {
        mut r = error_at(__mem_load(nd + 16), "a node on a group of hosts reads one edge, whose values are the work that the hosts share", __mem_load(nd))
    }
    mut r = 0
    if __mem_load(g_ast_kind + f * 8) == 24 {
        mut n = gp_count(params)
        // a coroutine that yields: its results are the edges it writes
        mut form = gp_yield_form(nd, f, n, nin, nout)
        __mem_store(nd + 88, form)
        if form > 0 {
            mut r = gp_check_yields(nd, f, form)
        }
        if form == 0 && n != nin + nout + gp_count(__mem_load(nd + 32)) {
            mut r = gp_count_error(nd, nin, nout, gp_count(__mem_load(nd + 32)), n)
            if gp_count(__mem_load(g_ast_b + f * 8)) > 0 {
                mut r = err_puts("  a coroutine that yields reads the channels among its parameters and writes one edge for each of its results stream<TYPE>, or, with no channel among its parameters, yields one value for each value of the one edge it reads; this one has ")
                mut r = err_num(gp_count(__mem_load(g_ast_b + f * 8)))
                mut r = err_puts(" results\n")
            }
        }
        if form == 0 && n == nin + nout + gp_count(__mem_load(nd + 32)) {
            mut way = 0
            while way < 2 {
                mut p = __mem_load(nd + 40 + way * 8)
                while p > 0 {
                    mut par = __mem_load(g_ast_a + params * 8)
                    let ty: i64 = 0
                    mut ty = __mem_load(g_ast_a + par * 8)
                    let ok: i64 = 0
                    mut ok = 0
                    mut t = 0
                    if ty == TY_I64 { mut ok = 1 }
                    if ty_kind(ty) == TYK_CHAN {
                        mut ok = 1
                        mut t = ty_of(ty)
                    }
                    if ok == 0 {
                        mut r = error_at(__mem_load(nd + 16), "this parameter gets a channel of the graph, so its type is chan<TYPE>", __mem_load(g_ast_val + par * 8))
                    }
                    mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), t)
                    mut params = __mem_load(g_ast_b + params * 8)
                    mut p = __mem_load(g_gp_port + p * 16 + 8)
                }
                mut way = way + 1
            }
            // the rest are its arguments
            while params != 0 {
                mut par = __mem_load(g_ast_a + params * 8)
                mut t = __mem_load(g_ast_a + par * 8)
                if ty_kind(t) == TYK_CHAN {
                    mut r = error_at(__mem_load(nd + 16), "this parameter gets an argument of the node, not an edge: the edges come first", __mem_load(g_ast_val + par * 8))
                }
                mut params = __mem_load(g_ast_b + params * 8)
            }
        }
    } else {
        // a function of one value; only the last node of a chain may be one
        // that gives none
        let rets: i64 = 0
        mut rets = __mem_load(g_ast_b + f * 8)
        if gp_count(params) != 1 || gp_count(rets) > 1 || gp_count(rets) < nout || nin != 1 || nout > 1 || __mem_load(nd + 32) != 0 {
            mut r = error_at(__mem_load(nd + 16), "a node is a coroutine (coro), or a function that takes one value from an edge and gives one", __mem_load(nd))
        } else {
            mut par = __mem_load(g_ast_a + params * 8)
            mut r = gp_edge_use(nd, __mem_load(g_gp_port + __mem_load(nd + 40) * 16), __mem_load(g_ast_a + par * 8))
            if nout == 1 {
                mut par = __mem_load(g_ast_a + rets * 8)
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + __mem_load(nd + 48) * 16), __mem_load(g_ast_a + par * 8))
            }
        }
    }
    mut r = 0
}

// Every edge that the open graph declares needs nodes at both ends, and
// its type in the call of graph_edge.
fn gp_edge_types() (r: i64)
{
    let i: i64 = 0
    let e: i64 = 0
    let c: i64 = 0
    let t: i64 = 0
    while i < g_gp_edges {
        mut e = g_gp_edge + i * 48
        if __mem_load(e + 8) == 0 { __mem_store(e + 8, TY_I64) }
        if __mem_load(e + 40) != 0 {
            if __mem_load(e + 24) == 0 {
                mut r = error_at(__mem_load(e + 16), "no node writes this edge", __mem_load(e))
            }
            if __mem_load(e + 32) == 0 {
                mut r = error_at(__mem_load(e + 16), "no node reads this edge", __mem_load(e))
            }
            // graph_edge(NAME, TYPE, SIZE, BYTES): a struct or a slice goes
            // through the channel as the address of a copy of so many
            // bytes
            mut c = __mem_load(g_gp_ecall + i * 8)
            mut c = __mem_load(g_ast_b + __mem_load(g_ast_a + c * 8) * 8)
            mut t = emit_str(ty_name(__mem_load(e + 8)))
            __mem_store(g_ast_a + c * 8, t)
            if code_is_wide(__mem_load(e + 8)) > 0 {
                mut c = __mem_load(g_ast_b + __mem_load(g_ast_b + c * 8) * 8)
                mut t = emit_int(type_words(__mem_load(e + 8)) * 8)
                __mem_store(g_ast_a + c * 8, t)
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// The node nd is the graph g: compare its edges and its arguments with
// the parameters of the graph, which are the edges it reads, then those it
// writes, then its arguments.
fn gp_check_use(nd: i64, g: i64) (r: i64)
{
    let rec: i64 = 0
    let params: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let k: i64 = 0
    let ge: i64 = 0
    let ok: i64 = 0
    mut rec = g_gp_graph + g * 256
    mut params = __mem_load(rec + 144)
    mut nin = gp_port_count(__mem_load(nd + 40))
    mut nout = gp_port_count(__mem_load(nd + 48))
    if __mem_load(nd + 56) == 1 {
        mut r = error_at(__mem_load(nd + 16), "a graph does not run on a group of hosts as a whole (@HOST[]/); its nodes can", __mem_load(nd))
    }
    if gp_count(params) != nin + nout + gp_count(__mem_load(nd + 32)) {
        mut r = gp_count_error(nd, nin, nout, gp_count(__mem_load(nd + 32)), gp_count(params))
    } else {
        while way < 2 {
            mut p = __mem_load(nd + 40 + way * 8)
            while p > 0 {
                mut par = __mem_load(g_ast_a + params * 8)
                mut ty = __mem_load(g_ast_a + par * 8)
                if ty_kind(ty) == TYK_CHAN {
                    // edge k of the graph: read there, or written
                    mut ge = __mem_load(rec + 24) + k * 48
                    mut ok = 0
                    if way == 0 {
                        if __mem_load(ge + 32) > 0 { mut ok = 1 }
                    } else {
                        if __mem_load(ge + 24) > 0 { mut ok = 1 }
                    }
                    if ok == 0 {
                        if way == 0 {
                            mut r = error_at(__mem_load(nd + 16), "the node reads an edge where the graph writes its parameter", __mem_load(g_ast_val + par * 8))
                        } else {
                            mut r = error_at(__mem_load(nd + 16), "the node writes an edge where the graph reads its parameter", __mem_load(g_ast_val + par * 8))
                        }
                    }
                    mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(ty))
                } else {
                    mut r = error_at(__mem_load(nd + 16), "this parameter of the graph gets an edge of the node, so its type is chan<TYPE>", __mem_load(g_ast_val + par * 8))
                }
                mut k = k + 1
                mut params = __mem_load(g_ast_b + params * 8)
                mut p = __mem_load(g_gp_port + p * 16 + 8)
            }
            mut way = way + 1
        }
        // the rest are its arguments
        while params != 0 {
            mut par = __mem_load(g_ast_a + params * 8)
            if ty_kind(__mem_load(g_ast_a + par * 8)) == TYK_CHAN {
                mut r = error_at(__mem_load(nd + 16), "this parameter gets an argument of the node, not an edge: the edges come first", __mem_load(g_ast_val + par * 8))
            }
            mut params = __mem_load(g_ast_b + params * 8)
        }
    }
    mut r = 0
}

// The node nd is spawn NAME: for every value of the one edge it reads it
// starts a new NAME, a coroutine of channels or a graph with parameters,
// which gets the edges that the node writes, then the arguments of the
// node, then the value.  +88 of the node gets the graph, plus 1.
fn gp_check_spawn(nd: i64) (r: i64)
{
    let f: i64 = 0
    let g: i64 = 0
    let rec: i64 = 0
    let params: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let nout: i64 = 0
    let nargs: i64 = 0
    let p: i64 = 0
    let k: i64 = 0
    let ge: i64 = 0
    let ok: i64 = 0
    let line: i64 = 0
    let name: string = 0
    mut name = __mem_load(nd)
    mut line = __mem_load(nd + 16)
    mut f = gp_function(name)
    mut g = gp_find(name)
    mut nout = gp_port_count(__mem_load(nd + 48))
    mut nargs = gp_count(__mem_load(nd + 32))
    mut r = 0
    if gp_port_count(__mem_load(nd + 40)) != 1 {
        mut r = error_at(line, "spawn reads one edge, and starts a new NAME for each of its values", name)
    }
    if f != 0 {
        if __mem_load(g_ast_kind + f * 8) == 24 && gp_count(__mem_load(g_ast_b + f * 8)) == 0 {
            mut ok = 1
            mut params = __mem_load(g_ast_a + f * 8)
        }
    } else {
        if g >= 0 {
            mut ok = 2
            mut rec = g_gp_graph + g * 256
            mut params = __mem_load(rec + 144)
            __mem_store(nd + 88, g + 1)
        }
    }
    if ok == 0 {
        mut r = error_at(line, "spawn starts a coroutine of channels or a graph with parameters for every value (a coroutine that yields can be a node of such a graph)", name)
    }
    if ok > 0 && gp_count(params) != nout + nargs + 1 {
        mut r = error_at(line, "the parameters of what spawn starts do not fit: first the channels it writes, then its arguments, then the value", name)
        mut r = err_puts("  the node writes ")
        mut r = err_num(nout)
        mut r = err_puts(" edges and has ")
        mut r = err_num(nargs)
        mut r = err_puts(" arguments, with the value ")
        mut r = err_num(nout + nargs + 1)
        mut r = err_puts(", and the parameters are ")
        mut r = err_num(gp_count(params))
        mut r = err_newline()
        mut ok = 0
    }
    if ok > 0 {
        // the edges that it writes
        mut p = __mem_load(nd + 48)
        while p > 0 {
            mut par = __mem_load(g_ast_a + params * 8)
            mut ty = __mem_load(g_ast_a + par * 8)
            if ty_kind(ty) == TYK_CHAN {
                if ok == 2 {
                    mut ge = __mem_load(rec + 24) + k * 48
                    if __mem_load(ge + 24) == 0 {
                        mut r = error_at(line, "the node writes an edge where the graph reads its parameter", __mem_load(g_ast_val + par * 8))
                    }
                }
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), ty_of(ty))
            } else {
                if ok == 2 || ty != TY_I64 {
                    mut r = error_at(line, "this parameter gets an edge of the node, so its type is chan<TYPE>", __mem_load(g_ast_val + par * 8))
                }
            }
            mut k = k + 1
            mut params = __mem_load(g_ast_b + params * 8)
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        // its arguments, and last the value of the edge it reads
        while params != 0 {
            mut par = __mem_load(g_ast_a + params * 8)
            mut ty = __mem_load(g_ast_a + par * 8)
            if ty_kind(ty) == TYK_CHAN {
                mut r = error_at(line, "this parameter gets an argument of the node, not an edge: the edges come first", __mem_load(g_ast_val + par * 8))
            }
            if __mem_load(g_ast_b + params * 8) == 0 {
                if ty == 0 { mut ty = TY_I64 }
                mut r = gp_edge_use(nd, __mem_load(g_gp_port + __mem_load(nd + 40) * 16), ty)
            }
            mut params = __mem_load(g_ast_b + params * 8)
        }
    }
    // the nodes of a graph that spawn starts run where spawn runs
    if ok == 2 {
        mut k = 0
        while k < __mem_load(rec + 48) {
            mut ge = __mem_load(rec + 40) + k * 96
            if __mem_load(ge + 8) != 0 {
                mut r = error_at(__mem_load(ge + 16), "a graph that spawn starts runs on the host of spawn, so its nodes name no host", __mem_load(ge))
            }
            mut k = k + 1
        }
    }
    mut r = 0
}

// Look at the nodes of the open graph: what each one is, and what that
// says about the types of its edges.  Then the parameters that are edges:
// each is read or written, and those that are read come first.  before is
// how many errors the program had when it was read.
fn gp_check(before: i64) (r: i64)
{
    let i: i64 = 0
    let nd: i64 = 0
    let f: i64 = 0
    let g: i64 = 0
    let e: i64 = 0
    let wrote: i64 = 0
    let bad: i64 = 0
    let k: i64 = 0
    mut bad = g_compile_errors
    if g_gp_nodes == 0 && before == 0 {
        mut r = error_at(g_gp_line, "this graph has no nodes", g_gp_name)
    }
    while i < g_gp_nodes {
        mut nd = g_gp_node + i * 96
        mut f = gp_function(__mem_load(nd))
        mut g = gp_find(__mem_load(nd))
        if (__mem_load(nd + 56) & 2) == 2 {
            mut r = gp_check_spawn(nd)
            mut f = 0 - 1
        }
        if f > 0 {
            mut r = gp_check_node(nd, f)
        }
        if f == 0 {
            if g >= 0 {
                __mem_store(nd + 72, g + 1)
                mut e = g_gp_graph + g * 256
                __mem_store(e + 200, __mem_load(e + 200) + 1)
                mut r = gp_check_use(nd, g)
            } else {
                mut k = eg_route_find(__mem_load(nd))
                if k >= 0 {
                    __mem_store(nd + 80, 11)
                    __mem_store(nd + 88, k)
                    mut r = gp_check_route(nd, k)
                } else {
                    mut k = gp_part_kind(__mem_load(nd))
                    if k > 0 {
                        __mem_store(nd + 80, k)
                        mut r = gp_check_part(nd, k)
                    } else {
                        mut r = error_at(__mem_load(nd + 16), "there is no edge, coroutine, function, route, graph or part of the library with this name", __mem_load(nd))
                    }
                }
            }
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_gp_edges {
        mut e = g_gp_edge + i * 48
        if __mem_load(e + 40) == 0 {
            if __mem_load(e + 24) > 0 {
                if __mem_load(e + 32) > 0 {
                    mut r = error_at(g_gp_line, "a graph reads an edge that is its parameter, or writes it, not both", __mem_load(e))
                }
                mut wrote = 1
            } else {
                if __mem_load(e + 32) == 0 {
                    mut r = error_at(g_gp_line, "no node of the graph uses this parameter", __mem_load(e))
                } else {
                    if wrote == 1 {
                        mut r = error_at(g_gp_line, "the edges that a graph reads come first among its parameters, then those it writes", __mem_load(e))
                    }
                }
            }
        }
        mut i = i + 1
    }
    mut r = gp_part_types()
    if g_compile_errors == bad { mut r = gp_edge_types() }
    if g_compile_errors == bad { mut r = gp_part_done() }
    mut r = 0
}

// No graph stands in itself: look at the graphs that are nodes of the
// graph g, and at theirs.
fn gp_walk(g: i64) (r: i64)
{
    let rec: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let h: i64 = 0
    mut rec = g_gp_graph + g * 256
    __mem_store(rec + 208, 1)
    while i < __mem_load(rec + 48) {
        mut nd = __mem_load(rec + 40) + i * 96
        mut h = __mem_load(nd + 72) - 1
        if h >= 0 {
            if __mem_load(g_gp_graph + h * 256 + 208) == 1 {
                mut r = error_at(__mem_load(nd + 16), "a graph cannot stand in itself, directly or through other graphs", __mem_load(nd))
            }
            if __mem_load(g_gp_graph + h * 256 + 208) == 0 { mut r = gp_walk(h) }
        }
        mut i = i + 1
    }
    __mem_store(rec + 208, 2)
    mut r = 0
}

// --- edges between hosts ---
//
// An edge whose nodes are all on one host, which is no group, carries
// every type.  One that goes from a host to another carries what means the
// same there: gp_flat.  The hosts are those that the program names; a node
// without one is on the host of the graph it stands in, and that of the
// graph of the program is a host of its own.

let g_gp_hn: i64 = 0        // how many different hosts the edge has so far
                            //   (0, 1, or 2 for more)
let g_gp_h1: i64 = 0        // the first one (0: that of the program) and a
let g_gp_n1: i64 = 0        //   node there
let g_gp_h2: i64 = 0        // another one
let g_gp_n2: i64 = 0
let g_gp_hg: i64 = 0        // a node of the edge on a group of hosts, or 0

// The node nd of an edge is on the host (0: that of the program).
fn gp_host_note(host: i64, nd: i64) (r: i64)
{
    let same: i64 = 0
    mut r = 0
    if (__mem_load(nd + 56) & 1) == 1 {
        if g_gp_hg == 0 { mut g_gp_hg = nd }
    } else {
        if g_gp_hn == 0 {
            mut g_gp_hn = 1
            mut g_gp_h1 = host
            mut g_gp_n1 = nd
        } else {
            if g_gp_hn == 1 {
                if host == 0 || g_gp_h1 == 0 {
                    if host == g_gp_h1 { mut same = 1 }
                } else {
                    mut same = my_str_eq(host, g_gp_h1)
                }
                if same == 0 {
                    mut g_gp_hn = 2
                    mut g_gp_h2 = host
                    mut g_gp_n2 = nd
                }
            }
        }
    }
}

// Note the hosts of all nodes at the edge number e of the graph g, whose
// nodes without a host are on the host inh.  A node that is a graph has
// the edge as a parameter: its number there is the place of the port
// among those of the node.
fn gp_edge_hosts(g: i64, e: i64, inh: i64) (r: i64)
{
    let rec: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let host: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let k: i64 = 0
    mut rec = g_gp_graph + g * 256
    while i < __mem_load(rec + 48) {
        mut nd = __mem_load(rec + 40) + i * 96
        mut host = __mem_load(nd + 8)
        if host == 0 { mut host = inh }
        mut k = 0
        mut way = 0
        while way < 2 {
            mut p = __mem_load(nd + 40 + way * 8)
            while p > 0 {
                if __mem_load(g_gp_port + p * 16) == e {
                    if __mem_load(nd + 72) > 0 {
                        mut r = gp_edge_hosts(__mem_load(nd + 72) - 1, k, host)
                    } else {
                        mut r = gp_host_note(host, nd)
                    }
                }
                mut k = k + 1
                mut p = __mem_load(g_gp_port + p * 16 + 8)
            }
            mut way = way + 1
        }
        mut i = i + 1
    }
    mut r = 0
}

// "NODE is on the host H" for a message.
fn gp_host_text(nd: i64, host: i64) (r: i64)
{
    mut r = err_puts(__mem_load(nd))
    if host == 0 {
        mut r = err_puts(" is on the host of the program")
    } else {
        mut r = err_puts(" is on the host ")
        mut r = err_puts(host)
    }
}

// The edges that the graph g declares, with inh as the host of its nodes
// that name none, and those of the graphs that are its nodes.
fn gp_far(g: i64, inh: i64) (r: i64)
{
    let rec: i64 = 0
    let i: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    let nd: i64 = 0
    let host: i64 = 0
    mut rec = g_gp_graph + g * 256
    while i < __mem_load(rec + 32) {
        mut e = __mem_load(rec + 24) + i * 48
        mut t = __mem_load(e + 8)
        if __mem_load(e + 40) != 0 {
            if gp_flat(t) == 0 {
                mut g_gp_hn = 0
                mut g_gp_hg = 0
                mut r = gp_edge_hosts(g, i, inh)
                if g_gp_hn == 2 || g_gp_hg != 0 {
                    mut r = error_at(__mem_load(e + 16), "this edge goes from one host to another, and what it carries cannot (numbers, bool, msg and structs of numbers can)", __mem_load(e))
                    mut r = gp_flat(t)
                    mut r = gp_flat_why(t)
                    mut r = err_puts("  ")
                    if g_gp_hg != 0 {
                        mut r = err_puts(__mem_load(g_gp_hg))
                        mut r = err_puts(" is on the group of hosts ")
                        mut r = err_puts(__mem_load(g_gp_hg + 8))
                    } else {
                        mut r = gp_host_text(g_gp_n1, g_gp_h1)
                        mut r = err_puts(", and ")
                        mut r = gp_host_text(g_gp_n2, g_gp_h2)
                    }
                    mut r = err_newline()
                }
            }
        }
        mut i = i + 1
    }
    mut i = 0
    while i < __mem_load(rec + 48) {
        mut nd = __mem_load(rec + 40) + i * 96
        if __mem_load(nd + 72) > 0 && g_compile_errors == 0 {
            mut host = __mem_load(nd + 8)
            if host == 0 { mut host = inh }
            mut r = gp_far(__mem_load(nd + 72) - 1, host)
        }
        mut i = i + 1
    }
    mut r = 0
}

// What the sources and sinks of the graph g give and take: the bytes of a
// file or a connection, and what prints.
fn gp_io_types(g: i64) (r: i64)
{
    let rec: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let kind: i64 = 0
    let p: i64 = 0
    let t: i64 = 0
    let bad: i64 = 0
    let a: i64 = 0
    mut rec = g_gp_graph + g * 256
    while i < __mem_load(rec + 48) {
        mut nd = __mem_load(rec + 40) + i * 96
        mut kind = __mem_load(nd + 80)
        mut p = 0
        if kind == 1 { mut p = __mem_load(nd + 48) }
        if kind == 2 { mut p = __mem_load(nd + 40) }
        if p > 0 {
            mut t = __mem_load(__mem_load(rec + 24) + __mem_load(g_gp_port + p * 16) * 48 + 8)
            mut bad = 0
            if gp_flat(t) == 0 { mut bad = 1 }
            if kind == 2 && t == TY_STR { mut bad = 0 }
            if bad == 1 {
                if kind == 1 {
                    mut r = error_at(__mem_load(nd + 16), "a source gives numbers, bool, msg and structs of numbers: they are the bytes of a file or a connection", 0)
                } else {
                    mut r = error_at(__mem_load(nd + 16), "a sink takes numbers, bool, string, msg and structs of numbers", 0)
                }
                mut r = gp_flat_why(t)
            }
            if kind == 2 && code_is_struct(t) == 1 && bad == 0 && __mem_load(nd + 32) != 0 {
                mut a = __mem_load(g_ast_a + __mem_load(nd + 32) * 8)
                if __mem_load(g_ast_kind + a * 8) == 2 {
                    if my_str_eq(__mem_load(g_ast_val + a * 8), "stdout") == 1 {
                        mut r = error_at(__mem_load(nd + 16), "a struct does not print: a function at the end of the chain can print its fields, and a file or a connection takes its bytes", ty_name(t))
                    }
                }
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// After the types of the program are found without an error (ck_program):
// what depends on the types of the edges.  An edge may have its type from
// a closure that says none, and then the message about that closure comes
// first.
fn gp_after_types() (r: i64)
{
    let g: i64 = 0
    while g < g_gp_graphs {
        mut r = gp_io_types(g)
        mut g = g + 1
    }
    if g_compile_errors == 0 && g_gp_main > 0 { mut r = gp_far(g_gp_main - 1, 0) }
    mut r = 0
}

// The calls NAME(node i, edge) for the ports of the list p.
fn gp_port_calls(name: string, i: i64, p: i64) (r: i64)
{
    let a: i64 = 0
    while p > 0 {
        mut a = gp_args(emit_ident(gp_node_var(i)), emit_ident(gp_edge_var(__mem_load(g_gp_port + p * 16))), 0)
        mut r = gp_stmt(emit_call(name, a))
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    mut r = 0
}

// The name in front of the list of identifiers l, unless it is there: the
// list.
fn gp_free_add(l: i64, name: string) (r: i64)
{
    let q: i64 = 0
    let have: i64 = 0
    mut q = l
    while q > 0 {
        if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8), name) == 1 { mut have = 1 }
        mut q = __mem_load(g_ast_b + q * 8)
    }
    mut r = l
    if have == 0 { mut r = emit_stmtlist(emit_ident(name), l) }
}

// The closure that makes the coroutine of a copy of the node nd, which is
// the coroutine named name: || __coro_create(name, its channels, its
// arguments).  With co 0 the node is a function of one value that gives
// nothing, which a coroutine of the library calls.  The closure takes
// over the variables of its arguments and those with the numbers of its
// edges (as parse_closure notes them).
fn gp_closure(nd: i64, name: string, co: i64) (r: i64)
{
    let head: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let fr: i64 = 0
    let ev: string = 0
    let get: string = 0
    if co == 0 { mut name = "graph_each" }
    mut fr = __mem_load(nd + 64)
    mut head = emit_stmtlist(emit_ident(name), 0)
    mut last = head
    mut get = "graph_reads"
    while way < 2 {
        mut p = __mem_load(nd + 40 + way * 8)
        while p > 0 {
            mut ev = gp_edge_var(__mem_load(g_gp_port + p * 16))
            mut fr = gp_free_add(fr, ev)
            mut w = emit_stmtlist(emit_call(get, gp_args(emit_ident(ev), 0, 0)), 0)
            __mem_store(g_ast_b + last * 8, w)
            mut last = w
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut get = "graph_writes"
        mut way = way + 1
    }
    if co == 0 {
        mut w = emit_stmtlist(emit_ident(__mem_load(nd)), 0)
    } else {
        mut w = __mem_load(nd + 32)
    }
    __mem_store(g_ast_b + last * 8, w)
    mut w = emit_call("__coro_create", head)
    mut r = gp_closure_of(nd, w, fr)
}

// The closure that makes the coroutine of a copy of node i, a coroutine
// that yields (gp_yield_form): || graph_part(11, graph.nI,
// __coro_create(NAME, the channels it reads, its arguments), FORM - 1),
// the channels in form 1 only.
fn gp_yield_closure(i: i64) (r: i64)
{
    let nd: i64 = 0
    let head: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let p: i64 = 0
    let fr: i64 = 0
    let c: i64 = 0
    let nv: string = 0
    let ev: string = 0
    mut nd = g_gp_node + i * 96
    mut nv = gp_node_var(i)
    mut fr = gp_free_add(__mem_load(nd + 64), nv)
    mut head = emit_stmtlist(emit_ident(__mem_load(nd)), 0)
    mut last = head
    if __mem_load(nd + 88) == 1 {
        mut p = __mem_load(nd + 40)
        while p > 0 {
            mut ev = gp_edge_var(__mem_load(g_gp_port + p * 16))
            mut fr = gp_free_add(fr, ev)
            mut w = emit_stmtlist(emit_call("graph_reads", gp_args(emit_ident(ev), 0, 0)), 0)
            __mem_store(g_ast_b + last * 8, w)
            mut last = w
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
    }
    __mem_store(g_ast_b + last * 8, __mem_load(nd + 32))
    mut c = emit_call("__coro_create", head)
    __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
    mut c = emit_call("graph_part", emit_stmtlist(emit_int(11), gp_args(emit_ident(nv), c, emit_int(__mem_load(nd + 88) - 1))))
    mut r = gp_closure_of(nd, c, fr)
}

// --- parts of the library and routes as nodes ---
//
// A node whose name is no function, coroutine or graph of the program is a
// route of the program, or a part of lib/graph.al:
//   source(URI) sink(URI) map(F) filter(F) reduce(F, FIRST) broadcast
//   merge concat split(F) route(F)
// F is the name of a function, a closure, or any other value that is a
// function.  A part gets the closure || graph_part(KIND, its node, F,
// FIRST), a source or a sink || graph_io(KIND, its node, URI): the library
// has the coroutines.  A route gets a coroutine that the compiler writes
// (gp_route_coro).

// The kind of the part with this name, or 0.
fn gp_part_kind(name: string) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "source") == 1 { mut r = 1 }
    if my_str_eq(name, "sink") == 1 { mut r = 2 }
    if my_str_eq(name, "map") == 1 { mut r = 3 }
    if my_str_eq(name, "filter") == 1 { mut r = 4 }
    if my_str_eq(name, "reduce") == 1 { mut r = 5 }
    if my_str_eq(name, "broadcast") == 1 { mut r = 6 }
    if my_str_eq(name, "merge") == 1 { mut r = 7 }
    if my_str_eq(name, "concat") == 1 { mut r = 8 }
    if my_str_eq(name, "split") == 1 { mut r = 9 }
    if my_str_eq(name, "route") == 1 { mut r = 10 }
}

// How a part is written, and what it reads and writes, for messages.
fn gp_part_form(kind: i64) (r: string)
{
    mut r = "source(URI)"
    if kind == 2 { mut r = "sink(URI)" }
    if kind == 3 { mut r = "map(F)" }
    if kind == 4 { mut r = "filter(F)" }
    if kind == 5 { mut r = "reduce(F, FIRST)" }
    if kind == 6 { mut r = "broadcast" }
    if kind == 7 { mut r = "merge" }
    if kind == 8 { mut r = "concat" }
    if kind == 9 { mut r = "split(F)" }
    if kind == 10 { mut r = "route(F)" }
}
fn gp_part_rule(kind: i64) (r: string)
{
    mut r = "a source reads no edge and writes one"
    if kind == 2 { mut r = "a sink reads one edge and writes none" }
    if kind == 3 { mut r = "map reads one edge and writes one" }
    if kind == 4 { mut r = "filter reads one edge and writes one" }
    if kind == 5 { mut r = "reduce reads one edge and writes one" }
    if kind == 6 { mut r = "broadcast reads one edge and writes one or more" }
    if kind == 7 { mut r = "merge reads one or more edges and writes one" }
    if kind == 8 { mut r = "concat reads one or more edges and writes one" }
    if kind == 9 { mut r = "split reads one edge and writes two: the first for the values that fit" }
    if kind == 10 { mut r = "route reads one edge and writes one or more" }
}

// What a URI that is written as a string names: 1 tcp-listen:PORT,
// 2 tcp:PORT, 3 file:PATH, 4 stdin, 5 stdout, 0 nothing.  -1 when the
// port is none, or the path is empty.
fn gp_uri_kind(uri: string) (r: i64)
{
    let at: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    let port: i64 = 0
    mut r = 0
    if uri_starts_with(uri, "tcp-listen:") == 1 {
        mut r = 1
        mut at = 11
    }
    if uri_starts_with(uri, "tcp:") == 1 {
        mut r = 2
        mut at = 4
    }
    if uri_starts_with(uri, "file:") == 1 {
        mut r = 3
        if __byte_load(uri, 5) == 0 { mut r = 0 - 1 }
    }
    if my_str_eq(uri, "stdin") == 1 { mut r = 4 }
    if my_str_eq(uri, "stdout") == 1 { mut r = 5 }
    if at > 0 {
        mut c = __byte_load(uri, at)
        if c == 0 { mut r = 0 - 1 }
        while c != 0 {
            if c < 48 || c > 57 || i > 5 {
                mut r = 0 - 1
            } else {
                mut port = port * 10 + c - 48
            }
            mut i = i + 1
            mut c = __byte_load(uri, at + i)
        }
        if port > 65535 { mut r = 0 - 1 }
    }
}

// 1 when name is a parameter of the open graph or a let of it.
fn gp_local(name: string) (r: i64)
{
    let p: i64 = 0
    let s: i64 = 0
    mut r = 0
    mut p = g_gp_params
    while p > 0 {
        if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + p * 8) * 8), name) == 1 { mut r = 1 }
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut p = g_gp_code
    while p > 0 {
        mut s = __mem_load(g_ast_a + p * 8)
        if __mem_load(g_ast_kind + s * 8) == 10 {
            if my_str_eq(__mem_load(g_ast_val + s * 8), name) == 1 { mut r = 1 }
        }
        mut p = __mem_load(g_ast_b + p * 8)
    }
}

// The function of the program that the expression e names, or 0: e is a
// closure, or any other value.
fn gp_named_fn(e: i64) (r: i64)
{
    mut r = 0
    if e > 0 {
        if __mem_load(g_ast_kind + e * 8) == 3 {
            mut r = gp_function(__mem_load(g_ast_val + e * 8))
            if r != 0 {
                if gp_local(__mem_load(g_ast_val + e * 8)) == 1 { mut r = 0 }
            }
        }
    }
}

// The type of the first parameter of the list l (or of its first result),
// 0 when it says none; and of the second.
fn gp_type_1(l: i64) (r: i64)
{
    mut r = 0
    if l > 0 { mut r = __mem_load(g_ast_a + __mem_load(g_ast_a + l * 8) * 8) }
}
fn gp_type_2(l: i64) (r: i64)
{
    mut r = 0
    if l > 0 { mut r = gp_type_1(__mem_load(g_ast_b + l * 8)) }
}

// The first edge of the node nd that it reads (way 0) or writes (1), -1
// when there is none.
fn gp_first_edge(nd: i64, way: i64) (r: i64)
{
    let p: i64 = 0
    mut r = 0 - 1
    mut p = __mem_load(nd + 40 + way * 8)
    if p > 0 { mut r = __mem_load(g_gp_port + p * 16) }
}

// 1 when t is a type of whole numbers, 2 when it is bool, 0 otherwise.
fn gp_whole(t: i64) (r: i64)
{
    mut r = 0
    if t >= TY_I8 && t <= TY_U64 { mut r = 1 }
    if t == TY_INT { mut r = 1 }
    if t == TY_BOOL { mut r = 2 }
}

// The function or closure e of the part nd, which reads the edge ein and
// writes eout: what it takes and gives says what the edges carry.
fn gp_check_f(nd: i64, kind: i64, e: i64, ein: i64, eout: i64) (r: i64)
{
    let f: i64 = 0
    let want: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let t: i64 = 0
    let line: i64 = 0
    let form: string = 0
    mut line = __mem_load(nd + 16)
    mut form = gp_part_form(kind)
    mut want = 1
    if kind == 5 { mut want = 2 }
    mut r = 0
    if __mem_load(g_ast_kind + e * 8) == 27 {
        if __mem_load(g_ast_val + e * 8) != want {
            if kind == 5 {
                mut r = error_at(line, "the closure of reduce takes two parameters, the value and what the calls before gave", 0)
            } else {
                mut r = error_at(line, "the closure of a part takes one parameter, the value", form)
            }
        } else {
            mut params = __mem_load(g_ast_a + e * 8)
            mut rets = __mem_load(g_ast_a + __mem_load(g_ast_c + e * 8) * 8)
            mut r = gp_edge_use(nd, ein, gp_type_1(params))
            if kind == 5 { mut r = gp_edge_use(nd, eout, gp_type_2(params)) }
            if kind == 3 || kind == 5 {
                if rets > 0 { mut r = gp_edge_use(nd, eout, gp_type_1(rets)) }
            }
        }
    } else {
        mut f = gp_named_fn(e)
        if f != 0 {
            mut params = __mem_load(g_ast_a + f * 8)
            mut rets = __mem_load(g_ast_b + f * 8)
            if __mem_load(g_ast_kind + f * 8) == 24 {
                mut r = error_at(line, "F is a function or a closure, and this is a coroutine", __mem_load(g_ast_val + f * 8))
                mut f = 0
            }
        }
        if f != 0 {
            if gp_count(params) != want || gp_count(rets) != 1 {
                if kind == 5 {
                    mut r = error_at(line, "the function of reduce takes two values, the value and what the calls before gave, and gives one", __mem_load(g_ast_val + f * 8))
                } else {
                    mut r = error_at(line, str_join("the function of a part takes one value and gives one; the part is ", form), __mem_load(g_ast_val + f * 8))
                }
            } else {
                mut t = gp_type_1(rets)
                mut r = gp_edge_use(nd, ein, gp_type_1(params))
                if kind == 3 { mut r = gp_edge_use(nd, eout, t) }
                if kind == 5 {
                    mut r = gp_edge_use(nd, eout, gp_type_2(params))
                    if t != gp_type_2(params) {
                        mut r = error_at(line, "the function of reduce gives what its second parameter takes: what the calls before gave", __mem_load(g_ast_val + f * 8))
                    }
                }
                if kind == 4 || kind == 9 {
                    if gp_whole(t) == 0 {
                        mut r = error_at(line, str_join(str_join("the function of ", form), " says yes or no: it gives a bool or a whole number, and this one gives"), ty_name(t))
                    }
                }
                if kind == 10 {
                    if gp_whole(t) != 1 {
                        mut r = error_at(line, "the function of route(F) gives the number of an edge, a whole number, and this one gives", ty_name(t))
                    }
                }
            }
        }
    }
    mut r = 0
}

// The node nd is a part of the library of this kind: its edges and its
// arguments.
fn gp_check_part(nd: i64, kind: i64) (r: i64)
{
    let nin: i64 = 0
    let nout: i64 = 0
    let args: i64 = 0
    let want: i64 = 0
    let ok: i64 = 0
    let line: i64 = 0
    let a: i64 = 0
    let k: i64 = 0
    mut line = __mem_load(nd + 16)
    mut nin = gp_port_count(__mem_load(nd + 40))
    mut nout = gp_port_count(__mem_load(nd + 48))
    mut args = __mem_load(nd + 32)
    if kind == 1 && nin == 0 && nout == 1 { mut ok = 1 }
    if kind == 2 && nin == 1 && nout == 0 { mut ok = 1 }
    if kind >= 3 && kind <= 5 && nin == 1 && nout == 1 { mut ok = 1 }
    if kind == 6 && nin == 1 && nout >= 1 { mut ok = 1 }
    if (kind == 7 || kind == 8) && nin >= 1 && nout == 1 { mut ok = 1 }
    if kind == 9 && nin == 1 && nout == 2 { mut ok = 1 }
    if kind == 10 && nin == 1 && nout >= 1 { mut ok = 1 }
    if ok == 0 {
        mut r = error_at(line, gp_part_rule(kind), 0)
        mut r = err_puts("  here it reads ")
        mut r = err_num(nin)
        mut r = err_puts(" and writes ")
        mut r = err_num(nout)
        mut r = err_newline()
    }
    if __mem_load(nd + 56) == 1 {
        if nin != 1 {
            mut r = error_at(line, "a node on a group of hosts reads one edge, whose values are the work that the hosts share", __mem_load(nd))
            mut ok = 0
        }
        if kind == 5 {
            mut r = error_at(line, "reduce keeps what it has from one value to the next, so it does not run on a group of hosts", 0)
            mut ok = 0
        }
    }
    mut want = 1
    if kind == 5 { mut want = 2 }
    if kind >= 6 && kind <= 8 { mut want = 0 }
    if gp_count(args) != want {
        mut r = error_at(line, "the arguments of this part do not fit: it is written", gp_part_form(kind))
        mut ok = 0
    }
    if ok == 1 && want > 0 {
        mut a = __mem_load(g_ast_a + args * 8)
        if kind <= 2 {
            if __mem_load(g_ast_kind + a * 8) == 2 {
                mut k = gp_uri_kind(__mem_load(g_ast_val + a * 8))
                if k < 0 {
                    mut r = error_at(line, "tcp-listen: and tcp: need a port (a number up to 65535), and file: a path", __mem_load(g_ast_val + a * 8))
                } else {
                    if kind == 1 && (k < 1 || k > 4) {
                        mut r = error_at(line, "a source is file:PATH, tcp-listen:PORT, tcp:PORT or stdin", __mem_load(g_ast_val + a * 8))
                    }
                    if kind == 2 && k != 2 && k != 3 && k != 5 {
                        mut r = error_at(line, "a sink is stdout, file:PATH or tcp:PORT", __mem_load(g_ast_val + a * 8))
                    }
                }
            }
            if __mem_load(g_ast_kind + a * 8) == 1 || __mem_load(g_ast_kind + a * 8) == 26 {
                mut r = error_at(line, "the place of a source or a sink is a string, as in", "source(\"file:PATH\")")
            }
        } else {
            mut r = gp_check_f(nd, kind, a, gp_first_edge(nd, 0), gp_first_edge(nd, 1))
        }
    }
    mut r = 0
}

// The node nd is the route number rt of the program: it reads one edge
// and writes one, or one for each arm.  The handlers say what the edges
// carry.
fn gp_check_route(nd: i64, rt: i64) (r: i64)
{
    let hands: i64 = 0
    let n: i64 = 0
    let nin: i64 = 0
    let nout: i64 = 0
    let line: i64 = 0
    let j: i64 = 0
    let h: i64 = 0
    let f: i64 = 0
    let p: i64 = 0
    mut line = __mem_load(nd + 16)
    mut hands = __mem_load(g_route_state + rt * 40 + 48)
    mut n = __mem_load(g_route_state + rt * 40 + 64)
    mut nin = gp_port_count(__mem_load(nd + 40))
    mut nout = gp_port_count(__mem_load(nd + 48))
    if __mem_load(nd + 32) != 0 {
        mut r = error_at(line, "a route as a node has no arguments", __mem_load(nd))
    }
    if nin != 1 || (nout != 1 && nout != n) {
        mut r = error_at(line, "a route as a node reads one edge, and writes one edge or one for each of its arms", __mem_load(nd))
        mut r = err_puts("  here it reads ")
        mut r = err_num(nin)
        mut r = err_puts(" and writes ")
        mut r = err_num(nout)
        mut r = err_puts(", and the route has ")
        mut r = err_num(n)
        mut r = err_puts(" arms")
        mut r = err_newline()
    } else {
        mut p = __mem_load(nd + 48)
        while j < n {
            mut h = __mem_load(hands + j * 8)
            mut f = 0
            if h != 0 { mut f = gp_function(h) }
            if f != 0 {
                if __mem_load(g_ast_kind + f * 8) == 24 { mut f = 0 }
            }
            if f == 0 {
                mut r = error_at(line, "the handler of a route is not a function of the program", h)
            } else {
                // every handler takes the same (ck_route_type)
                if gp_count(__mem_load(g_ast_a + f * 8)) == 1 && j == 0 {
                    mut r = gp_edge_use(nd, gp_first_edge(nd, 0), gp_type_1(__mem_load(g_ast_a + f * 8)))
                }
                if gp_count(__mem_load(g_ast_b + f * 8)) != 1 {
                    mut r = error_at(line, "as a node a route sends on what its handlers give, and this handler does not give one value", h)
                } else {
                    mut r = gp_edge_use(nd, __mem_load(g_gp_port + p * 16), gp_type_1(__mem_load(g_ast_b + f * 8)))
                }
            }
            if nout != 1 { mut p = __mem_load(g_gp_port + p * 16 + 8) }
            mut j = j + 1
        }
    }
    mut r = 0
}

// The first type that an edge of the node nd has, or 0.
fn gp_part_type(nd: i64) (r: i64)
{
    let way: i64 = 0
    let p: i64 = 0
    let t: i64 = 0
    mut r = 0
    while way < 2 {
        mut p = __mem_load(nd + 40 + way * 8)
        while p > 0 {
            mut t = __mem_load(g_gp_edge + __mem_load(g_gp_port + p * 16) * 48 + 8)
            if r == 0 { mut r = t }
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut way = way + 1
    }
}

// The edges of the node nd that have no type yet get t: 1 when one did.
fn gp_part_spread(nd: i64, t: i64) (r: i64)
{
    let way: i64 = 0
    let p: i64 = 0
    let e: i64 = 0
    mut r = 0
    while way < 2 {
        mut p = __mem_load(nd + 40 + way * 8)
        while p > 0 {
            mut e = g_gp_edge + __mem_load(g_gp_port + p * 16) * 48
            if __mem_load(e + 8) == 0 {
                __mem_store(e + 8, t)
                mut r = 1
            }
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut way = way + 1
    }
}

// 1 when all edges of a part of this kind carry one type.
fn gp_one_type(kind: i64) (r: i64)
{
    mut r = 0
    if kind == 4 { mut r = 1 }
    if kind >= 6 && kind <= 10 { mut r = 1 }
}

// The types of the edges that only parts use.  A part that passes values
// on has one type on all its edges.  map and reduce have the types that
// their function says; where it says none, what they read and what they
// write is of one type.
fn gp_part_types() (r: i64)
{
    let again: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let kind: i64 = 0
    let t: i64 = 0
    mut again = 1
    while again == 1 {
        mut again = 0
        mut i = 0
        while i < g_gp_nodes {
            mut nd = g_gp_node + i * 96
            if gp_one_type(__mem_load(nd + 80)) == 1 {
                mut t = gp_part_type(nd)
                if t != 0 {
                    if gp_part_spread(nd, t) == 1 { mut again = 1 }
                }
            }
            mut i = i + 1
        }
        mut i = 0
        while i < g_gp_nodes && again == 0 {
            mut nd = g_gp_node + i * 96
            mut kind = __mem_load(nd + 80)
            if kind == 3 || kind == 5 {
                mut t = gp_part_type(nd)
                if t != 0 {
                    if gp_part_spread(nd, t) == 1 { mut again = 1 }
                }
            }
            mut i = i + 1
        }
    }
    mut r = 0
}

// 1 when the first edge that the node nd reads carries a struct or a
// slice, or the first one it writes.
fn gp_part_wide(nd: i64) (r: i64)
{
    let e: i64 = 0
    mut r = 0
    mut e = gp_first_edge(nd, 0)
    if e >= 0 {
        if code_is_wide(__mem_load(g_gp_edge + e * 48 + 8)) > 0 { mut r = 1 }
    }
    mut e = gp_first_edge(nd, 1)
    if e >= 0 {
        if code_is_wide(__mem_load(g_gp_edge + e * 48 + 8)) > 0 { mut r = 1 }
    }
}

// The types of all edges are known.  A part that passes values on has one
// type on all its edges, and a parameter of the closure of a part that
// names no type has the type of the values.  A source and a sink have
// their types, and F is one that the compiler can put a closure around
// when the values are structs (gp_wide_closure).
fn gp_part_done() (r: i64)
{
    let i: i64 = 0
    let nd: i64 = 0
    let kind: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let t: i64 = 0
    let t0: i64 = 0
    let bad: i64 = 0
    let a: i64 = 0
    let par: i64 = 0
    while i < g_gp_nodes {
        mut nd = g_gp_node + i * 96
        mut kind = __mem_load(nd + 80)
        if gp_one_type(kind) == 1 {
            mut t0 = 0
            mut bad = 0
            mut way = 0
            while way < 2 {
                mut p = __mem_load(nd + 40 + way * 8)
                while p > 0 {
                    mut t = __mem_load(g_gp_edge + __mem_load(g_gp_port + p * 16) * 48 + 8)
                    if t0 == 0 { mut t0 = t }
                    if t != t0 { mut bad = t }
                    mut p = __mem_load(g_gp_port + p * 16 + 8)
                }
                mut way = way + 1
            }
            if bad != 0 {
                mut r = error_at(__mem_load(nd + 16), "this part passes values on, so all its edges carry one type", __mem_load(nd))
                mut r = err_puts("  one carries ")
                mut r = err_puts(ty_name(t0))
                mut r = err_puts(", another ")
                mut r = err_puts(ty_name(bad))
                mut r = err_newline()
            }
        }
        if kind >= 3 && kind <= 10 && __mem_load(nd + 32) != 0 {
            mut a = __mem_load(g_ast_a + __mem_load(nd + 32) * 8)
            if __mem_load(g_ast_kind + a * 8) != 27 && gp_named_fn(a) == 0 {
                if gp_part_wide(nd) == 1 {
                    mut r = error_at(__mem_load(nd + 16), "with a struct or a slice on its edges, F is the name of a function or a closure", gp_part_form(kind))
                }
            }
            if __mem_load(g_ast_kind + a * 8) == 27 {
                mut p = __mem_load(g_ast_a + a * 8)
                if p > 0 && gp_first_edge(nd, 0) >= 0 {
                    mut par = __mem_load(g_ast_a + p * 8)
                    if __mem_load(g_ast_a + par * 8) == 0 {
                        __mem_store(g_ast_a + par * 8, __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8))
                    }
                    mut p = __mem_load(g_ast_b + p * 8)
                }
                if kind == 5 && p > 0 && gp_first_edge(nd, 1) >= 0 {
                    mut par = __mem_load(g_ast_a + p * 8)
                    if __mem_load(g_ast_a + par * 8) == 0 {
                        __mem_store(g_ast_a + par * 8, __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8))
                    }
                }
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// The closure of the call c for the node nd, which takes over the
// variables in the list fr.
fn gp_closure_of(nd: i64, c: i64, fr: i64) (r: i64)
{
    let x: i64 = 0
    __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
    mut x = emit_node(28, 0, 0, fr, 0)
    mut r = emit_node(27, 0, 0, c, x)
    __mem_store(g_ast_line + r * 8, __mem_load(nd + 16))
    mut r = r + 0
}

// --- nodes whose values are structs or slices ---

// The name of a variable of a graph as the text for gp_text has it: a
// name of the compiler, graph.X, is written graph__X there.
fn gp_tname(name: string) (r: string)
{
    mut r = name
    if uri_starts_with(name, "graph.") == 1 { mut r = str_join("graph__", name + 6) }
}

// The expression that the text says, as a syntax tree.  The text is alang
// on one line.  A name in it that begins with graph__ becomes a name of
// the compiler, graph.NAME, which no program can write, and every node
// gets the place line.
fn gp_text(text: string, line: i64) (r: i64)
{
    let src: i64 = 0
    let size: i64 = 0
    let pos: i64 = 0
    let tok: i64 = 0
    let l1: i64 = 0
    let l2: i64 = 0
    let sp: i64 = 0
    let start: i64 = 0
    let i: i64 = 0
    let v: i64 = 0
    mut src = g_src
    mut size = g_size
    mut pos = g_pos
    mut tok = g_tok_idx
    mut l1 = g_line
    mut l2 = g_tok_start_line
    mut sp = g_tok_start_pos
    mut start = g_tok_count
    mut g_src = text + 0
    mut g_size = 0
    while __byte_load(text, g_size) != 0 { mut g_size = g_size + 1 }
    mut g_pos = 0
    mut r = lex()
    mut i = start
    while i < g_tok_count {
        __mem_store(g_tok_line + i * 8, line)
        if __mem_load(g_tok_type + i * 8) == 1 {
            mut v = __mem_load(g_tok_val + i * 8)
            if uri_starts_with(v, "graph__") == 1 {
                mut v = str_join("graph.", v + 7) + 0
                __mem_store(g_tok_val + i * 8, v)
            }
        }
        mut i = i + 1
    }
    mut g_tok_idx = start
    mut v = parse_expr()
    mut g_src = src
    mut g_size = size
    mut g_pos = pos
    mut g_tok_idx = tok
    mut g_line = l1
    mut g_tok_start_line = l2
    mut g_tok_start_pos = sp
    mut r = v
}

// Among the nodes from n0 on: the parameters, results and lets with this
// name get the type t; and the let with this name gets the value x.
fn gp_ty_put(n0: i64, name: string, t: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    mut i = n0
    while i < g_ast_count {
        mut k = __mem_load(g_ast_kind + i * 8)
        if k == 21 || k == 10 {
            if my_str_eq(__mem_load(g_ast_val + i * 8), name) == 1 { __mem_store(g_ast_a + i * 8, t) }
        }
        mut i = i + 1
    }
    mut r = 0
}
fn gp_let_put(n0: i64, name: string, x: i64) (r: i64)
{
    let i: i64 = 0
    mut i = n0
    while i < g_ast_count {
        if __mem_load(g_ast_kind + i * 8) == 10 {
            if my_str_eq(__mem_load(g_ast_val + i * 8), name) == 1 { __mem_store(g_ast_b + i * 8, x) }
        }
        mut i = i + 1
    }
    mut r = 0
}

// The type *t.
fn gp_ptr_type(t: i64) (r: i64)
{
    mut r = ty_make(TYK_PTR, t, str_join("*", ty_name(t)))
}

// The closure that makes the coroutine of a copy of node i, whose
// function takes or gives a struct or a slice.  Such a value goes through
// its edge as the address of a copy on the heap, and the parts of the
// library hand that word on.  So the compiler writes a closure around the
// function, which takes the words and gives one; here for map(F) with a
// struct on both edges:
//   || (graph.r: i64) {
//       let graph.f = F                             when F is a closure
//       mut graph.r = graph_part(3, graph.nI,
//           |graph.v: *A| (graph.o: *B) {
//               let graph.t = *graph.v   free(graph.v)
//               mut graph.o = __heap_alloc(BYTES)
//               mut *graph.o = graph.f(graph.t)
//           }, 0)
//   }
// filter, split and route(F) hand the value on, so their closure only
// looks at it: |graph.v: *A| F(*graph.v).  reduce keeps what it has in a
// copy of its own, which FIRST fills.  kind is that of the part, and 12
// for a function at the end of a chain (graph_each).  fname is the
// function of the program, or 0 when F is the closure fc; first is FIRST
// of reduce; tin and tout are the types of the edges.  The closure is
// written as text and read by the parser; then come the types, F and
// FIRST.
fn gp_wide_closure(i: i64, kind: i64, fname: string, fc: i64, first: i64, tin: i64, tout: i64) (r: i64)
{
    let nd: i64 = 0
    let line: i64 = 0
    let win: i64 = 0
    let wout: i64 = 0
    let call: string = 0
    let pre: string = 0
    let val: string = 0
    let bytes: string = 0
    let t: string = 0
    let head: string = 0
    let xarg: string = 0
    let n0: i64 = 0
    let tv: i64 = 0
    let to: i64 = 0
    let extra: i64 = 0
    let list: i64 = 0
    let q: i64 = 0
    let c: i64 = 0
    let p: i64 = 0
    mut nd = g_gp_node + i * 96
    mut line = __mem_load(nd + 16)
    mut win = code_is_wide(tin)
    mut wout = code_is_wide(tout)
    mut call = "graph__f"
    if fname != 0 { mut call = fname }
    mut pre = ""
    mut val = "graph__v"
    if win > 0 {
        mut pre = "let graph__t = *graph__v free(graph__v) "
        mut val = "graph__t"
    }
    mut bytes = int_text(type_words(tout) * 8)
    // the closure around the function
    if kind == 4 || kind == 9 || kind == 10 {
        mut t = str_join("|graph__v| ", call)
        mut t = str_join(t, "(*graph__v)")
    }
    if kind == 3 {
        mut t = str_join("|graph__v| (graph__o: i64) { ", pre)
        if wout > 0 {
            mut t = str_join(t, "mut graph__o = __heap_alloc(")
            mut t = str_join(t, bytes)
            mut t = str_join(t, ") mut *graph__o = ")
        } else {
            mut t = str_join(t, "mut graph__o = ")
        }
        mut t = str_join(t, call)
        mut t = str_join(t, "(")
        mut t = str_join(t, val)
        mut t = str_join(t, ") }")
    }
    if kind == 5 {
        mut t = str_join("|graph__v, graph__a| (graph__o: i64) { ", pre)
        if wout > 0 {
            mut t = str_join(t, "mut *graph__a = ")
        } else {
            mut t = str_join(t, "mut graph__o = ")
        }
        mut t = str_join(t, call)
        mut t = str_join(t, "(")
        mut t = str_join(t, val)
        if wout > 0 {
            mut t = str_join(t, ", *graph__a) mut graph__o = graph__a }")
        } else {
            mut t = str_join(t, ", graph__a) }")
        }
    }
    if kind == 12 {
        mut t = str_join("|graph__v| (graph__o: i64) { ", pre)
        mut t = str_join(t, call)
        mut t = str_join(t, "(")
        mut t = str_join(t, val)
        mut t = str_join(t, ") mut graph__o = 0 }")
    }
    // the closure of the node
    if kind == 12 {
        mut head = str_join("|| __coro_create(graph_each, graph_reads(", gp_tname(gp_edge_var(gp_first_edge(nd, 0))))
        mut head = str_join(head, "), ")
        mut t = str_join(head, t)
        mut t = str_join(t, ")")
    } else {
        mut head = "|| (graph__r: i64) { "
        if fname == 0 { mut head = str_join(head, "let graph__f = graph__F ") }
        mut xarg = "0"
        if kind == 5 {
            mut head = str_join(head, "let graph__x = graph__X ")
            mut xarg = "i64(graph__x)"
            if gp_whole(tout) == 1 { mut xarg = "graph__x" }
            if tout == TY_F64 || tout == TY_F32 { mut xarg = "__f64_bits(f64(graph__x))" }
            if wout > 0 {
                mut head = str_join(head, "let graph__b: i64 = __heap_alloc(")
                mut head = str_join(head, bytes)
                mut head = str_join(head, ") mut *graph__b = graph__x ")
                mut xarg = "i64(graph__b)"
            }
        }
        mut head = str_join(head, "mut graph__r = graph_part(")
        mut head = str_join(head, int_text(kind))
        mut head = str_join(head, ", ")
        mut head = str_join(head, gp_tname(gp_node_var(i)))
        mut head = str_join(head, ", ")
        mut t = str_join(head, t)
        mut t = str_join(t, ", ")
        mut t = str_join(t, xarg)
        mut t = str_join(t, ") }")
    }
    mut n0 = g_ast_count
    mut r = gp_text(t, line)
    // the types: a struct comes and goes as its address
    mut tv = tin
    if win > 0 { mut tv = gp_ptr_type(tin) }
    mut to = tout
    if wout > 0 { mut to = gp_ptr_type(tout) }
    mut c = gp_ty_put(n0, "graph.v", tv)
    if kind == 3 || kind == 5 { mut c = gp_ty_put(n0, "graph.o", to) }
    if kind == 5 {
        mut c = gp_ty_put(n0, "graph.a", to)
        if wout > 0 { mut c = gp_ty_put(n0, "graph.b", to) }
        mut c = gp_let_put(n0, "graph.x", first)
    }
    if fname == 0 { mut c = gp_let_put(n0, "graph.f", fc) }
    // the closure also takes over what F and FIRST use
    mut extra = __mem_load(g_ast_c + r * 8)
    mut list = __mem_load(g_ast_b + extra * 8)
    mut q = __mem_load(nd + 64)
    while q > 0 {
        mut list = gp_free_add(list, __mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8))
        mut q = __mem_load(g_ast_b + q * 8)
    }
    __mem_store(g_ast_b + extra * 8, list)
    // what the closure F gives is compared with the part (gp_ck_part)
    if fname == 0 && kind != 12 {
        mut c = n0
        mut q = 0
        while c < g_ast_count {
            if __mem_load(g_ast_kind + c * 8) == 4 {
                if my_str_eq(__mem_load(g_ast_val + c * 8), "graph_part") == 1 { mut q = c }
            }
            mut c = c + 1
        }
        mut c = gp_pck_add(q, fc, kind, tin, tout, line)
    }
    mut r = r + 0
}

// One more closure of a part for gp_ck_part: the call of graph_part, the
// closure, the kind of the part, the types of the edges, the line.
fn gp_pck_add(c: i64, clo: i64, kind: i64, tin: i64, tout: i64, line: i64) (r: i64)
{
    let p: i64 = 0
    if g_gp_pcks >= g_gp_pck_cap {
        if g_gp_pck_cap == 0 {
            mut g_gp_pck_cap = 256
            mut g_gp_pck = malloc(256 * 48)
        } else {
            mut g_gp_pck = grow_table(g_gp_pck, g_gp_pck_cap * 48)
            mut g_gp_pck_cap = g_gp_pck_cap * 2
        }
    }
    mut p = g_gp_pck + g_gp_pcks * 48
    __mem_store(p, c)
    __mem_store(p + 8, clo)
    __mem_store(p + 16, kind)
    __mem_store(p + 24, tin)
    __mem_store(p + 32, tout)
    __mem_store(p + 40, line)
    mut g_gp_pcks = g_gp_pcks + 1
    mut r = 0
}

// The closure that makes the coroutine of a copy of the node number i,
// a part of the library:
//   || graph_io(KIND, graph.nI, URI)         a source or a sink
//   || graph_part(KIND, graph.nI, F, FIRST)  the others, with 0 for what
//                                            they do not have
// FIRST goes as the word that an edge carries for it.  The closure of a
// part is noted for gp_ck_part.
fn gp_part_closure(i: i64) (r: i64)
{
    let nd: i64 = 0
    let kind: i64 = 0
    let nv: string = 0
    let fr: i64 = 0
    let args: i64 = 0
    let a0: i64 = 0
    let a1: i64 = 0
    let c: i64 = 0
    let tin: i64 = 0
    let tout: i64 = 0
    let p: i64 = 0
    mut nd = g_gp_node + i * 96
    mut kind = __mem_load(nd + 80)
    mut nv = gp_node_var(i)
    mut fr = gp_free_add(__mem_load(nd + 64), nv)
    mut args = __mem_load(nd + 32)
    if args > 0 {
        mut a0 = __mem_load(g_ast_a + args * 8)
        if __mem_load(g_ast_b + args * 8) > 0 { mut a1 = __mem_load(g_ast_a + __mem_load(g_ast_b + args * 8) * 8) }
    }
    if gp_first_edge(nd, 0) >= 0 { mut tin = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8) }
    if gp_first_edge(nd, 1) >= 0 { mut tout = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8) }
    if kind == 3 || kind == 4 || kind == 5 || kind == 9 || kind == 10 {
        if code_is_wide(tin) + code_is_wide(tout) > 0 { mut p = 1 }
    }
    if p == 1 {
        mut p = 0
        if __mem_load(g_ast_kind + a0 * 8) != 27 { mut p = __mem_load(g_ast_val + a0 * 8) }
        mut r = gp_wide_closure(i, kind, p, a0, a1, tin, tout)
    } else {
    if kind <= 2 {
        mut c = emit_call("graph_io", gp_args(emit_int(kind), emit_ident(nv), a0))
    } else {
        if a0 == 0 { mut a0 = emit_int(0) }
        if a1 == 0 {
            mut a1 = emit_int(0)
        } else {
            if tout == TY_F64 || tout == TY_F32 {
                mut a1 = emit_call("f64", gp_args(a1, 0, 0))
                __mem_store(g_ast_line + a1 * 8, __mem_load(nd + 16))
                mut a1 = emit_call("__f64_bits", gp_args(a1, 0, 0))
            }
            if tout == TY_MSG { mut a1 = emit_call("i64", gp_args(a1, 0, 0)) }
            __mem_store(g_ast_line + a1 * 8, __mem_load(nd + 16))
        }
        mut c = emit_stmtlist(emit_int(kind), gp_args(emit_ident(nv), a0, a1))
        mut c = emit_call("graph_part", c)
        if __mem_load(g_ast_kind + a0 * 8) == 27 {
            mut p = gp_pck_add(c, a0, kind, tin, tout, __mem_load(nd + 16))
        }
    }
    mut r = gp_closure_of(nd, c, fr)
    }
}

// The closure that makes the coroutine of a copy of node i, a function of
// one value that gives one: the part map with that function,
// || graph_part(3, graph.nI, NAME, 0).
fn gp_fn_closure(i: i64) (r: i64)
{
    let nd: i64 = 0
    let nv: string = 0
    let fr: i64 = 0
    let c: i64 = 0
    let tin: i64 = 0
    let tout: i64 = 0
    mut nd = g_gp_node + i * 96
    mut tin = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8)
    mut tout = __mem_load(g_gp_edge + gp_first_edge(nd, 1) * 48 + 8)
    if code_is_wide(tin) + code_is_wide(tout) > 0 {
        mut r = gp_wide_closure(i, 3, __mem_load(nd), 0, 0, tin, tout)
    } else {
        mut nv = gp_node_var(i)
        mut fr = gp_free_add(__mem_load(nd + 64), nv)
        mut c = emit_stmtlist(emit_int(3), gp_args(emit_ident(nv), emit_ident(__mem_load(nd)), emit_int(0)))
        mut c = emit_call("graph_part", c)
        __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
        mut r = gp_closure_of(nd, c, fr)
    }
}

// When the types are known (ck_call): c is a call of graph_part.  What
// the closure of a part gives must fit the part: map and reduce give a
// value for the edge they write, filter and split say yes or no, route
// gives the number of an edge.
fn gp_ck_part(c: i64) (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    let kind: i64 = 0
    let t: i64 = 0
    let want: i64 = 0
    let ok: i64 = 0
    mut r = 0
    while i < g_gp_pcks {
        mut p = g_gp_pck + i * 48
        if __mem_load(p) == c {
            mut kind = __mem_load(p + 16)
            mut want = __mem_load(p + 32)
            mut t = ty_at(__mem_load(g_ast_c + __mem_load(p + 8) * 8))
            mut ok = 0
            if t < 0 { mut t = TY_ANY }
            if t == TY_ANY { mut ok = 1 }
            if kind == 3 || kind == 5 {
                if t == want { mut ok = 1 }
                if gp_whole(t) == 1 && gp_whole(want) == 1 { mut ok = 1 }
                if t == TY_FLOAT && (want == TY_F64 || want == TY_F32) { mut ok = 1 }
                if ok == 0 {
                    mut r = error_at(__mem_load(p + 40), str_join(str_join("the closure of ", gp_part_form(kind)), " gives a value for the edge that the part writes"), 0)
                    mut r = err_puts("  the closure gives ")
                    mut r = err_puts(ty_name(t))
                    mut r = err_puts(", and the edge carries ")
                    mut r = err_puts(ty_name(want))
                    mut r = err_newline()
                }
            }
            if kind == 4 || kind == 9 {
                if gp_whole(t) > 0 { mut ok = 1 }
                if ok == 0 {
                    mut r = error_at(__mem_load(p + 40), str_join(str_join("the closure of ", gp_part_form(kind)), " says yes or no: it gives a bool or a whole number, and this one gives"), ty_name(t))
                }
            }
            if kind == 10 {
                if gp_whole(t) == 1 { mut ok = 1 }
                if ok == 0 {
                    mut r = error_at(__mem_load(p + 40), "the closure of route(F) gives the number of an edge, a whole number, and this one gives", ty_name(t))
                }
            }
            mut i = g_gp_pcks
        }
        mut i = i + 1
    }
    mut r = 0
}

// What a message about an argument of the call of name says in place of
// the name: the compiler wrote the calls of graph_io and graph_part.
fn gp_ck_name(name: i64) (r: i64)
{
    mut r = name
    if g_gp_graphs > 0 {
        if my_str_eq(name, "graph_io") == 1 { mut r = "the place of a source or a sink" + 0 }
        if my_str_eq(name, "graph_part") == 1 { mut r = "an argument of a part of a graph" + 0 }
    }
}

// The type chan<t>.
fn gp_chan_type(t: i64) (r: i64)
{
    mut r = ty_make(TYK_CHAN, t, ty_join("chan", t))
}

// One more item behind the list whose first and last items are at address
// l: the list is l[0].
fn gp_list_add(l: i64, x: i64) (r: i64)
{
    let w: i64 = 0
    mut w = emit_stmtlist(x, 0)
    if __mem_load(l) == 0 {
        __mem_store(l, w)
    } else {
        __mem_store(g_ast_b + __mem_load(l + 8) * 8, w)
    }
    __mem_store(l + 8, w)
    mut r = 0
}

// The coroutine of the route number rt as a node, which the compiler
// writes: its name.  With many 0 the node writes one edge, with many 1 one
// for each arm.
//   coro NAME.node(graph.from: chan<T>, graph.to0: chan<R>, ...) {
//       let graph.open: i64 = 1           how many of its edges are read
//       let graph.d0: i64 = 0             1 when nobody reads the edge
//       for p in graph.from {
//           if CONDITION {
//               if graph.d0 == 0 {
//                   if __chan_send_b(graph.to0, HANDLER(p)) != 1 {
//                       mut graph.d0 = 1   mut graph.open = graph.open - 1
//                   }
//               }
//           } else { the next arm }
//           if graph.open == 0 { break }
//       }
//   }
// The conditions are read once more from the tokens of the route, since
// a part of the syntax tree belongs to one function.
fn gp_route_coro(rt: i64, many: i64) (r: string)
{
    let base: i64 = 0
    let conds: i64 = 0
    let hands: i64 = 0
    let n: i64 = 0
    let j: i64 = 0
    let k: i64 = 0
    let h: i64 = 0
    let f: i64 = 0
    let e: i64 = 0
    let tin: i64 = 0
    let t: i64 = 0
    let bind: string = 0
    let av: i64 = 0
    let saved: i64 = 0
    let chain: i64 = 0
    let st: i64 = 0
    let c: i64 = 0
    let dead: i64 = 0
    let tok: i64 = 0
    let body: i64 = 0
    let l: i64 = 0
    let nout: i64 = 0
    let tov: string = 0
    let dv: string = 0
    let was: i64 = 0
    mut base = g_route_state + rt * 40
    mut conds = __mem_load(base + 40)
    mut hands = __mem_load(base + 48)
    mut n = __mem_load(base + 64)
    mut r = str_join(__mem_load(base + 32), ".node")
    if many == 1 { mut r = str_join(__mem_load(base + 32), ".arms") }
    if g_gp_rcoro == 0 { mut g_gp_rcoro = malloc(128 * 16) }
    if __mem_load(g_gp_rcoro + rt * 16 + many * 8) == 0 {
        __mem_store(g_gp_rcoro + rt * 16 + many * 8, 1)
        mut nout = 1
        if many == 1 { mut nout = n }
        // the value has the name of the first variable an arm names
        mut tin = TY_I64
        mut j = n - 1
        while j >= 0 {
            mut av = __mem_load(conds + 512 + j * 8)
            if dfvm_route_var(av) == 1 { mut bind = av }
            mut h = __mem_load(hands + j * 8)
            mut f = gp_function(h)
            if f != 0 {
                if gp_type_1(__mem_load(g_ast_a + f * 8)) != 0 { mut tin = gp_type_1(__mem_load(g_ast_a + f * 8)) }
            }
            mut j = j - 1
        }
        if bind == 0 { mut bind = "graph.v" }
        // the arms, from the last one
        mut saved = g_tok_idx
        mut j = n - 1
        while j >= 0 {
            mut h = __mem_load(hands + j * 8)
            mut e = 0
            if many == 1 { mut e = j }
            mut tov = str_join("graph.to", int_text(e))
            mut dv = str_join("graph.d", int_text(e))
            mut c = emit_call(h, gp_args(emit_ident(bind), 0, 0))
            mut c = emit_call("__chan_send_b", gp_args(emit_ident(tov), c, 0))
            mut dead = emit_stmtlist(gp_set("graph.open", emit_binop(45, emit_ident("graph.open"), emit_int(1))), 0)
            mut dead = emit_stmtlist(gp_set(dv, emit_int(1)), dead)
            mut st = emit_if(emit_binop(8645, c, emit_int(1)), dead, 0)
            mut st = emit_if(emit_binop(15677, emit_ident(dv), emit_int(0)), emit_stmtlist(st, 0), 0)
            mut tok = __mem_load(g_route_tok + rt * 512 + j * 8)
            if tok > 0 {
                mut g_tok_idx = tok
                mut c = parse_expr()
                mut chain = emit_stmtlist(emit_if(c, emit_stmtlist(st, 0), chain), 0)
            } else {
                mut chain = emit_stmtlist(st, 0)
            }
            mut j = j - 1
        }
        mut g_tok_idx = saved
        // the body of the loop: the other names of the value, the arms,
        // and the end when nobody reads any more
        mut l = malloc(16)
        mut j = 0
        while j < n {
            mut av = __mem_load(conds + 512 + j * 8)
            if dfvm_route_var(av) == 1 {
                mut c = 0
                if my_str_eq(av, bind) == 1 { mut c = 1 }
                mut k = 0
                while k < j {
                    if dfvm_route_var(__mem_load(conds + 512 + k * 8)) == 1 {
                        if my_str_eq(__mem_load(conds + 512 + k * 8), av) == 1 { mut c = 1 }
                    }
                    mut k = k + 1
                }
                if c == 0 { mut c = gp_list_add(l, emit_let(av, tin, emit_ident(bind))) }
            }
            mut j = j + 1
        }
        if chain > 0 { mut c = gp_list_add(l, __mem_load(g_ast_a + chain * 8)) }
        mut st = emit_if(emit_binop(15677, emit_ident("graph.open"), emit_int(0)), emit_stmtlist(emit_break(), 0), 0)
        mut c = gp_list_add(l, st)
        mut body = __mem_load(l)
        // the function: its variables, the loop
        __mem_store(l, 0)
        mut c = gp_list_add(l, emit_let("graph.open", TY_I64, emit_int(nout)))
        mut j = 0
        while j < nout {
            mut c = gp_list_add(l, emit_let(str_join("graph.d", int_text(j)), TY_I64, emit_int(0)))
            mut j = j + 1
        }
        mut c = gp_list_add(l, emit_for_chan(bind, emit_ident("graph.from"), tin, body))
        mut body = __mem_load(l)
        __mem_store(l, 0)
        mut c = gp_list_add(l, emit_param("graph.from", gp_chan_type(tin)))
        mut j = 0
        while j < nout {
            mut t = TY_I64
            mut f = gp_function(__mem_load(hands + j * 8))
            if f != 0 {
                if gp_type_1(__mem_load(g_ast_b + f * 8)) != 0 { mut t = gp_type_1(__mem_load(g_ast_b + f * 8)) }
            }
            mut c = gp_list_add(l, emit_param(str_join("graph.to", int_text(j)), gp_chan_type(t)))
            mut j = j + 1
        }
        mut was = g_is_coro
        mut g_is_coro = 1
        mut f = emit_func(r, __mem_load(l), 0, body)
        mut g_is_coro = was
        if f < g_ast_cap { __mem_store(g_fn_where + f * 8, __mem_load(g_route_where + rt * 8)) }
        mut g_func_list = emit_stmtlist(f, g_func_list)
    }
}

// The node i of the open graph is a graph: the call of its function for
// every copy, between graph_enter and graph_leave.
//   let graph.xI = 0
//   let graph.mI = graph_uses(COPIES)   let graph.cI = 0
//   while graph.cI < graph.mI {
//       graph_enter(NAME, HOST, graph.cI)
//       mut graph.xI = NAME.graph(the edges it reads, writes, the arguments)
//       graph_leave()
//       mut graph.cI = graph.cI + 1
//   }
// and without [COPIES] the three lines in the loop alone.
fn gp_write_use(i: i64) (r: i64)
{
    let nd: i64 = 0
    let host: string = 0
    let name: string = 0
    let head: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let c: i64 = 0
    let body: i64 = 0
    let cv: string = 0
    let mv: string = 0
    let xv: string = 0
    mut nd = g_gp_node + i * 96
    mut name = __mem_load(nd)
    mut host = __mem_load(nd + 8)
    if host == 0 { mut host = "" }
    while way < 2 {
        mut p = __mem_load(nd + 40 + way * 8)
        while p > 0 {
            mut w = emit_stmtlist(emit_ident(gp_edge_var(__mem_load(g_gp_port + p * 16))), 0)
            if head == 0 {
                mut head = w
            } else {
                __mem_store(g_ast_b + last * 8, w)
            }
            mut last = w
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut way = way + 1
    }
    mut w = __mem_load(nd + 32)
    if head == 0 {
        mut head = w
    } else {
        __mem_store(g_ast_b + last * 8, w)
    }
    mut c = emit_call(gp_fn_name(name), head)
    __mem_store(g_ast_line + c * 8, __mem_load(nd + 16))
    mut cv = str_join("graph.c", int_text(i))
    mut mv = str_join("graph.m", int_text(i))
    mut xv = str_join("graph.x", int_text(i))
    mut r = gp_stmt(emit_let(xv, TY_I64, emit_int(0)))
    if __mem_load(nd + 24) == 0 {
        mut r = gp_stmt(emit_call("graph_enter", emit_stmtlist(emit_str(name), gp_args(emit_str(host), emit_int(0), emit_int(i)))))
        mut r = gp_stmt(gp_set(xv, c))
        mut r = gp_stmt(emit_call("graph_leave", 0))
    } else {
        mut r = gp_stmt(emit_let(mv, TY_I64, emit_call("graph_uses", gp_args(__mem_load(nd + 24), 0, 0))))
        mut r = gp_stmt(emit_let(cv, TY_I64, emit_int(0)))
        mut body = emit_stmtlist(gp_set(cv, emit_binop(43, emit_ident(cv), emit_int(1))), 0)
        mut body = emit_stmtlist(emit_call("graph_leave", 0), body)
        mut body = emit_stmtlist(gp_set(xv, c), body)
        mut body = emit_stmtlist(emit_call("graph_enter", emit_stmtlist(emit_str(name), gp_args(emit_str(host), emit_ident(cv), emit_int(i)))), body)
        mut r = gp_stmt(emit_while(emit_binop(60, emit_ident(cv), emit_ident(mv)), body))
    }
    mut r = 0
}

// spawn NAME(ARGUMENTS), node i of the open graph, which reads the edge
// of the values and writes the edges out...:
//   let graph.nI: i64 = graph_node(NAME, HOST, 1, I)
//   graph_group(graph.nI)        on a group of hosts
//   graph_in(graph.nI, values)   graph_out(graph.nI, out)
//   graph_made(graph.nI, |graph.v: T| __coro_create(NAME,
//       graph_writes(out), ..., ARGUMENTS, graph.v))
//   graph_spawns(graph.nI, 0, LIMIT)
// lib/graph.al calls the closure for every value.  For a graph NAME the
// closure describes a new copy of it, |graph.v: T| NAME.graph(out, ...,
// ARGUMENTS, graph.v), and the kind is 1.  LIMIT is the number in
// [COPIES], 0 without one.  A struct or a slice comes as the address of
// its copy: graph.v: *T, and NAME gets *graph.v.
fn gp_write_spawn(i: i64) (r: i64)
{
    let nd: i64 = 0
    let host: string = 0
    let name: string = 0
    let head: i64 = 0
    let last: i64 = 0
    let w: i64 = 0
    let p: i64 = 0
    let fr: i64 = 0
    let ev: string = 0
    let kind: i64 = 0
    let tv: i64 = 0
    let v: i64 = 0
    let c: i64 = 0
    let line: i64 = 0
    mut nd = g_gp_node + i * 96
    mut name = __mem_load(nd)
    mut line = __mem_load(nd + 16)
    mut host = __mem_load(nd + 8)
    if host == 0 { mut host = "" }
    mut w = emit_call("graph_node", emit_stmtlist(emit_str(name), gp_args(emit_str(host), emit_int(1), emit_int(i))))
    mut r = gp_stmt(emit_let(gp_node_var(i), TY_I64, w))
    if (__mem_load(nd + 56) & 1) == 1 {
        mut r = gp_stmt(emit_call("graph_group", gp_args(emit_ident(gp_node_var(i)), 0, 0)))
    }
    mut r = gp_port_calls("graph_in", i, __mem_load(nd + 40))
    mut r = gp_port_calls("graph_out", i, __mem_load(nd + 48))
    if __mem_load(nd + 88) > 0 { mut kind = 1 }
    mut fr = __mem_load(nd + 64)
    if kind == 0 {
        mut head = emit_stmtlist(emit_ident(name), 0)
        mut last = head
    }
    mut p = __mem_load(nd + 48)
    while p > 0 {
        mut ev = gp_edge_var(__mem_load(g_gp_port + p * 16))
        mut fr = gp_free_add(fr, ev)
        if kind == 0 {
            mut w = emit_stmtlist(emit_call("graph_writes", gp_args(emit_ident(ev), 0, 0)), 0)
        } else {
            mut w = emit_stmtlist(emit_ident(ev), 0)
        }
        if head == 0 {
            mut head = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    // the arguments, as new cells of a list: the list of the node stays
    // as it is, for --emit-graph
    mut p = __mem_load(nd + 32)
    while p > 0 {
        mut w = emit_stmtlist(__mem_load(g_ast_a + p * 8), 0)
        if head == 0 {
            mut head = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut tv = __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8)
    if code_is_wide(tv) > 0 {
        mut v = gp_text("*graph__v", line)
        mut tv = gp_ptr_type(tv)
    } else {
        mut v = emit_ident("graph.v")
    }
    mut w = emit_stmtlist(v, 0)
    if head == 0 {
        mut head = w
    } else {
        __mem_store(g_ast_b + last * 8, w)
    }
    if kind == 0 {
        mut c = emit_call("__coro_create", head)
    } else {
        mut c = emit_call(gp_fn_name(name), head)
    }
    __mem_store(g_ast_line + c * 8, line)
    mut w = emit_node(27, 1, emit_stmtlist(emit_param("graph.v", tv), 0), c, emit_node(28, 0, 0, fr, 0))
    __mem_store(g_ast_line + w * 8, line)
    mut r = gp_stmt(emit_call("graph_made", gp_args(emit_ident(gp_node_var(i)), w, 0)))
    mut w = __mem_load(nd + 24)
    if w == 0 { mut w = emit_int(0) }
    mut r = gp_stmt(emit_call("graph_spawns", gp_args(emit_ident(gp_node_var(i)), emit_int(kind), w)))
    mut r = 0
}

// The function of the open graph: its lets and edges, which are there,
// then its nodes.
//   fn NAME.graph(PARAMETERS) (graph.r: i64) {
//       let size: i64 = 64
//       let graph.e2: i64 = graph_edge("mid", "i64", size, 0)
//       let graph.n0: i64 = graph_node("square", "", 1)
//       graph_in(graph.n0, from)   graph_out(graph.n0, graph.e2)
//       graph_made(graph.n0, || __coro_create(square, graph_reads(from), graph_writes(graph.e2)))
//       ...
//       mut graph.r = 0
//   }
// A parameter that is an edge has the number of the edge.
fn gp_write() (r: i64)
{
    let i: i64 = 0
    let nd: i64 = 0
    let f: i64 = 0
    let host: string = 0
    let copies: i64 = 0
    let params: i64 = 0
    let last: i64 = 0
    let p: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let w: i64 = 0
    while i < g_gp_nodes {
        mut nd = g_gp_node + i * 96
        if (__mem_load(nd + 56) & 2) == 2 {
            mut r = gp_write_spawn(i)
        }
        if __mem_load(nd + 72) != 0 {
            mut r = gp_write_use(i)
        }
        if __mem_load(nd + 72) == 0 && (__mem_load(nd + 56) & 2) == 0 {
            mut host = __mem_load(nd + 8)
            if host == 0 { mut host = "" }
            mut copies = __mem_load(nd + 24)
            if copies == 0 { mut copies = emit_int(1) }
            mut f = emit_call("graph_node", emit_stmtlist(emit_str(__mem_load(nd)), gp_args(emit_str(host), copies, emit_int(i))))
            mut r = gp_stmt(emit_let(gp_node_var(i), TY_I64, f))
            if __mem_load(nd + 56) == 1 {
                mut r = gp_stmt(emit_call("graph_group", gp_args(emit_ident(gp_node_var(i)), 0, 0)))
            }
            mut r = gp_port_calls("graph_in", i, __mem_load(nd + 40))
            mut r = gp_port_calls("graph_out", i, __mem_load(nd + 48))
            mut f = gp_function(__mem_load(nd))
            if __mem_load(nd + 80) == 0 {
                mut w = 0
                if __mem_load(g_ast_kind + f * 8) == 24 { mut w = 1 }
                if w == 0 && __mem_load(nd + 48) != 0 {
                    // a function that gives a value is map(F)
                    mut f = gp_fn_closure(i)
                } else {
                    mut ty = 0
                    if w == 0 {
                        // a function at the end of a chain: what it takes,
                        // and what it gives, which nobody wants
                        mut ty = code_is_wide(__mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8))
                        mut ty = ty + code_is_wide(gp_type_1(__mem_load(g_ast_b + f * 8)))
                    }
                    if ty > 0 {
                        mut f = gp_wide_closure(i, 12, __mem_load(nd), 0, 0, __mem_load(g_gp_edge + gp_first_edge(nd, 0) * 48 + 8), TY_I64)
                    } else {
                        if w == 1 && __mem_load(nd + 88) > 0 {
                            mut f = gp_yield_closure(i)
                        } else {
                            mut f = gp_closure(nd, __mem_load(nd), w)
                        }
                    }
                }
            } else {
                if __mem_load(nd + 80) == 11 {
                    mut w = 0
                    if gp_port_count(__mem_load(nd + 48)) != 1 { mut w = 1 }
                    mut f = gp_closure(nd, gp_route_coro(__mem_load(nd + 88), w), 1)
                } else {
                    mut f = gp_part_closure(i)
                }
            }
            mut r = gp_stmt(emit_call("graph_made", gp_args(emit_ident(gp_node_var(i)), f, 0)))
        }
        mut i = i + 1
    }
    mut r = gp_stmt(gp_set("graph.r", emit_int(0)))
    mut p = g_gp_params
    while p > 0 {
        mut par = __mem_load(g_ast_a + p * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty == 0 { mut ty = TY_I64 }
        if ty_kind(ty) == TYK_CHAN { mut ty = TY_I64 }
        mut w = emit_stmtlist(emit_param(__mem_load(g_ast_val + par * 8), ty), 0)
        if params == 0 {
            mut params = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut g_is_coro = 0
    mut f = emit_func(gp_fn_name(g_gp_name), params, gp_args(emit_param("graph.r", TY_I64), 0, 0), g_gp_code)
    if f < g_ast_cap { __mem_store(g_fn_where + f * 8, g_gp_where) }
    mut g_func_list = emit_stmtlist(f, g_func_list)
    mut r = 0
}

// A graph whose parameters are all values (none is an edge) is also a
// function of that name, which runs it and gives what graph_run gives
// when the graph has ended:
//   fn NAME(PARAMETERS) (graph.r: i64) {
//       graph_begin(NAME, 0, 0)
//       mut graph.r = NAME.graph(PARAMETERS)
//       mut graph.r = graph_run()
//   }
// So a program with a function main runs a graph from a function.
fn gp_write_call() (r: i64)
{
    let p: i64 = 0
    let par: i64 = 0
    let ty: i64 = 0
    let w: i64 = 0
    let params: i64 = 0
    let last: i64 = 0
    let args: i64 = 0
    let alast: i64 = 0
    let ok: i64 = 0
    let body: i64 = 0
    let f: i64 = 0
    mut r = 0
    mut p = g_gp_params
    if p > 0 { mut ok = 1 }
    while p > 0 {
        mut par = __mem_load(g_ast_a + p * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if ty == 0 { mut ty = TY_I64 }
        if ty_kind(ty) == TYK_CHAN { mut ok = 0 }
        mut w = emit_stmtlist(emit_param(__mem_load(g_ast_val + par * 8), ty), 0)
        if params == 0 {
            mut params = w
        } else {
            __mem_store(g_ast_b + last * 8, w)
        }
        mut last = w
        mut w = emit_stmtlist(emit_ident(__mem_load(g_ast_val + par * 8)), 0)
        if args == 0 {
            mut args = w
        } else {
            __mem_store(g_ast_b + alast * 8, w)
        }
        mut alast = w
        mut p = __mem_load(g_ast_b + p * 8)
    }
    if ok == 1 {
        mut body = emit_stmtlist(gp_set("graph.r", emit_call("graph_run", 0)), 0)
        mut body = emit_stmtlist(gp_set("graph.r", emit_call(gp_fn_name(g_gp_name), args)), body)
        mut body = emit_stmtlist(emit_call("graph_begin", gp_args(emit_str(g_gp_name), emit_int(0), emit_int(0))), body)
        mut g_is_coro = 0
        mut f = emit_func(g_gp_name, params, gp_args(emit_param("graph.r", TY_I64), 0, 0), body)
        if f < g_ast_cap { __mem_store(g_fn_where + f * 8, g_gp_where) }
        mut g_func_list = emit_stmtlist(f, g_func_list)
    }
}

// The number in the name graph.eN of a variable, or -1.
fn gp_edge_of_var(name: string) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let pre: string = 0
    mut pre = "graph.e"
    mut r = 0
    while i < 7 && r == 0 {
        if __byte_load(name, i) != __byte_load(pre, i) { mut r = 0 - 1 }
        mut i = i + 1
    }
    if r == 0 {
        mut c = __byte_load(name, i)
        if c < 48 || c > 57 { mut r = 0 - 1 }
        while c >= 48 && c <= 57 {
            mut r = r * 10 + c - 48
            mut i = i + 1
            mut c = __byte_load(name, i)
        }
        if c != 0 { mut r = 0 - 1 }
    }
}

// After the whole program is read: check the graphs, write the function
// of each, and the function main that runs the graph of the program:
//   fn main(graph.argc, graph.argv) (graph.r: i64) {
//       graph_begin(NAME, graph.argc, graph.argv)
//       mut graph.r = NAME.graph()
//       mut graph.r = graph_run()
//   }
// That is the graph without parameters that no graph uses as a node.
fn gp_lower() (r: i64)
{
    let g: i64 = 0
    let rec: i64 = 0
    let f: i64 = 0
    let params: i64 = 0
    let body: i64 = 0
    let bad: i64 = 0
    mut r = gp_keep()
    mut bad = g_compile_errors
    if gp_function("graph_run") == 0 {
        mut r = error_at(__mem_load(g_gp_graph + 8), "a graph needs lib/graph.al, which the compiler takes from the folder it runs in, and it is not there (a link lib to the folder lib of alang will do)", 0)
    }
    while g < g_gp_graphs {
        mut r = gp_open(g)
        if gp_function(g_gp_name) != 0 {
            mut r = error_at(g_gp_line, "a graph and a function or coroutine of the program have the same name", g_gp_name)
        }
        mut r = gp_check(bad)
        mut g = g + 1
    }
    mut r = gp_keep()
    mut g = 0
    while g < g_gp_graphs {
        if __mem_load(g_gp_graph + g * 256 + 208) == 0 { mut r = gp_walk(g) }
        mut g = g + 1
    }
    // the graph of the program
    mut g_gp_main = 0
    mut g = 0
    while g < g_gp_graphs {
        mut rec = g_gp_graph + g * 256
        if __mem_load(rec + 144) == 0 && __mem_load(rec + 200) == 0 {
            if g_gp_main == 0 {
                mut g_gp_main = g + 1
            } else {
                mut r = error_at(__mem_load(rec + 8), "a program has one graph that runs: the one without parameters that no graph uses as a node", __mem_load(rec))
            }
        }
        mut g = g + 1
    }
    if g_gp_main > 0 {
        if gp_function("main") != 0 {
            mut rec = g_gp_graph + (g_gp_main - 1) * 256
            mut r = error_at(__mem_load(rec + 8), "a program with a graph that runs (one without parameters) cannot have a function main", __mem_load(rec))
        }
    }
    if g_compile_errors == 0 {
        mut g = 0
        while g < g_gp_graphs {
            mut r = gp_open(g)
            mut r = gp_write()
            if g + 1 != g_gp_main { mut r = gp_write_call() }
            mut g = g + 1
        }
        if g_gp_main > 0 {
            mut r = gp_open(g_gp_main - 1)
            mut body = emit_stmtlist(gp_set("graph.r", emit_call("graph_run", 0)), 0)
            mut body = emit_stmtlist(gp_set("graph.r", emit_call(gp_fn_name(g_gp_name), 0)), body)
            mut f = gp_args(emit_str(g_gp_name), emit_ident("graph.argc"), emit_ident("graph.argv"))
            mut body = emit_stmtlist(emit_call("graph_begin", f), body)
            mut params = gp_args(emit_param("graph.argc", TY_I64), emit_param("graph.argv", TY_I64), 0)
            mut g_is_coro = 0
            mut f = emit_func("main", params, gp_args(emit_param("graph.r", TY_I64), 0, 0), body)
            if f < g_ast_cap { __mem_store(g_fn_where + f * 8, g_gp_where) }
            mut g_func_list = emit_stmtlist(f, g_func_list)
        }
    }
    // the graph of the program is the open one, when there is one
    if g_gp_main > 0 { mut r = gp_open(g_gp_main - 1) }
    mut r = gp_keep()
}

// graph [NAME] [(PARAMETERS)] { ... }
fn parse_graph() (r: i64)
{
    let line: i64 = 0
    let name: string = 0
    let t: i64 = 0
    let kw: i64 = 0
    let params: i64 = 0
    mut line = cur_line()
    mut t = g_tok_idx + 1
    if __mem_load(g_tok_type + t * 8) == 1 {
        mut name = __mem_load(g_tok_val + t * 8)
        mut t = t + 1
    }
    if name == 0 { mut name = "main" }
    mut kw = g_tok_idx
    mut g_tok_idx = t
    mut g_bool_var_count = 0
    mut g_chan_var_n = 0
    if is_op(40) == 1 { mut params = parse_params() }
    if is_op(123) == 1 {
        mut r = advance()
        mut r = gp_parse(name, line, params, kw)
    } else {
        mut r = error_at(line, "expected { after the name of the graph or its parameters", name)
    }
}

// === Imports, modules, extern and export, structs and enums ===

// The paths imported so far (addresses of their strings), so that a
// file imported a second time is skipped: libraries may import each
// other.  The paths are compared as written.
let g_imports: i64 = 0
let g_import_n: i64 = 0

// 1 when the path p was imported before; else notes it and gives 0.
fn import_seen(p: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if g_imports == 0 {
        mut g_imports = malloc(8192)
    }
    while i < g_import_n {
        if my_str_eq(__mem_load(g_imports + i * 8), p) == 1 {
            mut r = 1
        }
        mut i = i + 1
    }
    if r == 0 {
        if g_import_n < 1024 {
            __mem_store(g_imports + g_import_n * 8, p)
            mut g_import_n = g_import_n + 1
        }
    }
}

// Parse: import "filename"
// Reads the file, lexes it, and parses its declarations into the current AST.
// This is a textual inclusion mechanism (like C's #include); a file is
// read once, a later import of the same path is skipped.
fn parse_import() (r: i64)
{
    let imp_path: i64 = 0
    mut r = advance()
    if cur_type() == 3 {
        mut imp_path = cur_val()
        mut r = advance()
        if import_file(imp_path) == 2 {
            mut r = parse_error("import: file not found")
            mut r = 1
        }
    } else {
        mut r = parse_error("import: expected string")
        mut r = 1
    }
}

// The declarations of the file at imp_path (relative to the folder the
// compiler runs in) go into the program, unless it is in already: 0, or 2
// when there is no such file.  The tokens of the file go behind those
// there are; parse_import and do_parse (lib/graph.al for a graph) use it.
fn import_file(imp_path: i64) (r: i64)
{
    let saved_src: i64 = 0
    let saved_size: i64 = 0
    let saved_pos: i64 = 0
    let saved_tok_idx: i64 = 0
    let imp_fp: i64 = 0
    let imp_src: i64 = 0
    let imp_size: i64 = 0
    mut r = 0
    if import_seen(imp_path) == 0 {
        mut imp_fp = fopen(imp_path, "r")
        // See do_parse: a failed open is negative on Linux and a small
        // positive error number on macOS, never 0.
        if imp_fp < 3 {
            mut r = 2
        } else {
            mut imp_src = read_whole(imp_fp)
            mut imp_size = g_read_size
            fclose(imp_fp)
            mut saved_src = g_src
            mut saved_size = g_size
            mut saved_pos = g_pos
            mut saved_tok_idx = g_tok_idx
            let imp_tok_start: i64 = 0
            mut imp_tok_start = g_tok_count
            mut g_src = imp_src
            mut g_size = imp_size
            mut g_pos = 0
            let saved_line: i64 = 0
            mut saved_line = g_line
            let saved_start_line: i64 = 0
            mut saved_start_line = g_tok_start_line
            mut g_line = 1
            mut g_tok_start_line = 1
            let saved_file: i64 = 0
            mut saved_file = file_add(imp_path)
            mut r = lex()
            mut g_tok_idx = imp_tok_start
            mut r = parse_program()
            mut g_cur_file = saved_file
            mut g_src = saved_src
            mut g_size = saved_size
            mut g_pos = saved_pos
            mut g_tok_idx = saved_tok_idx
            mut g_line = saved_line
            mut g_tok_start_line = saved_start_line
            mut r = 0
        }
    }
}

// mod name;  -> loads name.al from current directory, parses inline
fn parse_mod() (r: i64)
{
    let mod_name: i64 = 0
    let mod_fp: i64 = 0
    let mod_src: i64 = 0
    let mod_size: i64 = 0
    let saved_src: i64 = 0
    let saved_size: i64 = 0
    let saved_pos: i64 = 0
    let saved_tok_idx: i64 = 0
    let saved_tok_count: i64 = 0
    let path_buf: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut r = advance()
    if cur_type() == 1 {
        mut mod_name = cur_val()
        mut r = advance()
        mut path_buf = malloc(256)
        mut i = 0
        mut c = __byte_load(mod_name, i)
        while c != 0 {
            mut r = __byte_store(path_buf, i, c)
            mut i = i + 1
            mut c = __byte_load(mod_name, i)
        }
        mut r = __byte_store(path_buf, i, 46)
        mut r = __byte_store(path_buf, i + 1, 97)
        mut r = __byte_store(path_buf, i + 2, 108)
        mut r = __byte_store(path_buf, i + 3, 0)
        mut mod_fp = fopen(path_buf, "r")
        if mod_fp < 3 {
            mut r = parse_error("mod: file not found")
            mut r = 1
        } else {
            mut mod_src = read_whole(mod_fp)
            mut mod_size = g_read_size
            fclose(mod_fp)
            mut saved_src = g_src
            mut saved_size = g_size
            mut saved_pos = g_pos
            mut saved_tok_idx = g_tok_idx
            mut saved_tok_count = g_tok_count
            let saved_mod_line: i64 = 0
            mut saved_mod_line = g_line
            let saved_mod_start_line: i64 = 0
            mut saved_mod_start_line = g_tok_start_line
            mut g_src = mod_src
            mut g_size = mod_size
            mut g_pos = 0
            mut g_line = 1
            mut g_tok_start_line = 1
            let saved_mod_file: i64 = 0
            mut saved_mod_file = file_add(path_buf)
            mut r = lex()
            mut g_tok_idx = saved_tok_count
            mut r = parse_program()
            mut g_cur_file = saved_mod_file
            mut g_src = saved_src
            mut g_size = saved_size
            mut g_pos = saved_pos
            mut g_tok_idx = saved_tok_idx
            mut g_line = saved_mod_line
            mut g_tok_start_line = saved_mod_start_line
            mut r = 0
        }
    } else {
        mut r = parse_error("mod: expected identifier")
        mut r = 1
    }
    if is_op(59) == 1 { mut r = advance() }
    mut r = 0
}

// package "name" - declares the package name
// version "x.y.z" - declares the package version, right after the package
// These are parsed and accepted but have no codegen effect.
// Future: deps { name = "version", ... } for external dependencies.
fn parse_package() (r: i64)
{
    mut r = advance()
    if cur_type() == 3 {
        mut r = advance()
    } else {
        mut r = parse_error("package: expected string")
    }
    if is_op(59) == 1 { mut r = advance() }
    if cur_type() == 1 {
        if my_str_eq(cur_val(), "version") == 1 {
            mut r = advance()
            if cur_type() == 3 {
                mut r = advance()
            } else {
                mut r = unexpected("expected the version as a string")
            }
            if is_op(59) == 1 { mut r = advance() }
        }
    }
    mut r = 0
}

// `extern fn NAME(a: T, ...) (r: T)`: a function that the program calls
// and that the host gives it: JavaScript on the web, another object file
// on the other systems.  It has no body.  The declaration says how many
// arguments a call has and their types, and it goes into the DFVM
// assembly (".extern") when the program calls the function.
fn parse_extern_decl() (r: i64)
{
    let name: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let nd: i64 = 0
    mut r = advance()
    if is_kw(1) == 1 {
        mut r = advance()
        if cur_type() == 1 {
            mut name = cur_val()
            mut r = advance()
        } else {
            mut r = unexpected("expected the name of the function after extern fn")
        }
        mut g_bool_var_count = 0
        mut params = parse_params()
        if is_op(40) == 1 {
            mut rets = parse_params()
        }
        if name > 0 {
            mut nd = emit_node(19, name + 0, params, rets, 0)
            if nd < g_ast_cap { __mem_store(g_fn_where + nd * 8, where_now()) }
            mut g_ext_list = emit_stmtlist(nd, g_ext_list)
        }
    } else {
        mut r = unexpected("expected fn after extern")
    }
    mut r = 0
}

// `export fn NAME ...`: a function that the host may call by its name.
// export is no keyword: only the name export in front of fn makes one.
// Returns 1 when it read one.
fn parse_export_fn() (r: i64)
{
    let nd: i64 = 0
    mut r = 0
    if cur_type() == 1 {
        if my_str_eq(cur_val(), "export") == 1 {
            if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == 5 {
                if __mem_load(g_tok_val + (g_tok_idx + 1) * 8) == 1 {
                    mut nd = advance()
                    mut nd = parse_fn()
                    if nd > 0 {
                        if nd < g_ast_cap {
                            __byte_store(g_exp_node, nd, 1)
                            mut g_exp_count = g_exp_count + 1
                        }
                    }
                    mut r = 1
                }
            }
        }
    }
}

fn parse_struct_decl() (r: i64)
{
    let sname: string = 0
    let fname: i64 = 0
    let ftype: i64 = 0
    let line: i64 = 0
    mut line = cur_line()
    mut r = advance()
    mut sname = "_"
    if cur_type() == 1 {
        mut sname = cur_val()
        mut r = advance()
    } else {
        mut r = unexpected("expected the name of the struct")
    }
    let i: i64 = 0
    let first: i64 = 0
    while i < g_st_count {
        if __mem_load(g_st_name + i * 8) == str_hash(sname) {
            mut r = error_at(line, "there is a struct of this name already", sname)
        }
        mut i = i + 1
    }
    mut first = g_sf_count
    mut r = type_params()
    mut r = expect_op(123, "expected { after the name of the struct")
    while is_op(125) == 0 && cur_type() != 0 {
        if is_kw(3) == 1 { mut r = advance() }
        if cur_type() == 1 {
            mut fname = cur_val()
            mut i = g_sf_count
            while i > first {
                mut i = i - 1
                if __mem_load(g_sf_field + i * 8) == str_hash(fname) {
                    mut r = error_at(cur_line(), "there is a field of this name already", fname)
                }
            }
            mut r = advance()
            mut r = expect_op(58, "expected : and a type after the name of a field")
            mut ftype = need_type()
            if code_is_vec(ftype) == 1 {
                mut r = error_at(cur_line(), "a vector is a local of a kernel fn only, not a field", fname)
                mut ftype = TY_I64
            }
            mut r = sf_add(fname, ftype)
            if is_op(44) == 1 {
                mut r = advance()
            } else {
                if is_op(125) == 0 && __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
                    mut r = unexpected("expected , or } after a field")
                }
            }
        } else {
            mut r = unexpected("a struct is { NAME: TYPE, ... }; expected the name of a field")
            mut r = advance()
        }
    }
    if is_op(125) == 1 {
        mut r = advance()
    } else {
        mut r = error_at(line, "this struct has no } at its end", sname)
    }
    mut r = st_add(sname, first, line)
    mut r = 0
}

fn parse_enum_decl() (r: i64)
{
    let en_tag: i64 = 0
    let en_name: i64 = 0
    let en_has_arg: i64 = 0
    let en_ty: i64 = 0
    let line: i64 = 0
    mut line = cur_line()
    if g_enum_n < 8191 { mut g_enum_n = g_enum_n + 1 }
    mut r = advance()
    if cur_type() == 1 {
        __mem_store(g_en_name + g_enum_n * 8, str_hash(cur_val()))
        __mem_store(g_en_str + g_enum_n * 8, cur_val())
        __mem_store(g_en_line + g_enum_n * 8, line)
        mut r = advance()
    } else {
        mut r = unexpected("expected the name of the enum")
    }
    mut r = type_params()
    mut r = expect_op(123, "expected { after the name of the enum")
    while is_op(125) == 0 && cur_type() != 0 {
        if cur_type() == 1 {
            mut en_name = cur_val()
            mut r = advance()
            mut en_has_arg = 0
            mut en_ty = 0
            if is_op(40) == 1 {
                mut r = advance()
                if is_op(41) == 0 {
                    mut en_has_arg = 1
                    mut en_ty = need_type()
                    if is_op(44) == 1 {
                        mut r = unexpected("a variant holds one value; expected )")
                        mut r = skip_list()
                    }
                }
                mut r = expect_op(41, "expected ) after the type of the variant's value")
            }
            if enum_lookup(en_name) >= 0 {
                mut r = error_at(cur_line(), "there is a variant of this name already (the names of all variants differ)", en_name)
            }
            mut r = enum_add(en_name, en_tag, en_has_arg, en_ty)
            mut en_tag = en_tag + 1
            if is_op(44) == 1 {
                mut r = advance()
            } else {
                if is_op(125) == 0 && __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
                    mut r = unexpected("expected , or } after a variant")
                }
            }
        } else {
            mut r = unexpected("an enum is { NAME, NAME(TYPE), ... }; expected the name of a variant")
            mut r = advance()
        }
    }
    if is_op(125) == 1 {
        mut r = advance()
    } else {
        mut r = error_at(line, "this enum has no } at its end", 0)
    }
    mut r = 0
}

// === Errors ===

// Error reporting.  compile_error() prints "error: <msg>: <name>" on
// stderr and counts the error, with the line of the statement that is
// being read or written when there is one (error_at).  When the count is
// not zero, do_codegen writes no output file and run_compiler returns 1.
let g_err_nl: i64 = 0

fn err_puts(s: string) (r: i64)
{
    let len: i64 = 0
    mut len = 0
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
    mut r = sys_write(2, s, len)
    mut r = 0
}

fn err_newline() (r: i64)
{
    if g_err_nl == 0 {
        mut g_err_nl = malloc(8)
        mut r = __byte_store(g_err_nl, 0, 10)
    }
    mut r = sys_write(2, g_err_nl, 1)
    mut r = 0
}

// 1 while the source is parsed: the current token has a line.
let g_reading: i64 = 0

// name may be 0 when the message needs no name.
fn compile_error(msg: string, name: string) (r: i64)
{
    let place: i64 = 0
    if g_reading == 1 { mut place = cur_line() }
    if g_dfvm_stmt_line > 0 { mut place = g_dfvm_stmt_line }
    if place > 0 {
        mut r = error_at(place, msg, name)
    } else {
    mut g_compile_errors = g_compile_errors + 1
    mut r = err_puts("error: ")
    mut r = err_puts(msg)
    if name != 0 {
        mut r = err_puts(": ")
        mut r = err_puts(name)
    }
    mut r = err_newline()
    }
    mut r = 0
}

// An error at the current token.
fn parse_error(msg: string) (r: i64)
{
    mut r = error_at(cur_line(), msg, 0)
}

// === Routes, pipelines and the program ===

// route NAME { v if CONDITION => HANDLER, ..., _ => HANDLER }
fn parse_route_decl() (r: i64)
{
    let route_name: string = 0
    let bind_var: i64 = 0
    let cond_node: i64 = 0
    let handler_name: i64 = 0
    let save_base: i64 = 0
    let line: i64 = 0
    let cond_tok: i64 = 0
    let arm: i64 = 0
    mut line = cur_line()
    mut r = advance()
    if cur_type() == 1 {
        mut route_name = cur_val()
        mut r = advance()
    } else {
        if is_kw(25) == 1 {
            mut r = unexpected("extending a route is not built yet: write all its arms in one route")
        } else {
            mut r = unexpected("expected the name of the route")
        }
        mut route_name = "_"
    }
    mut r = route_add(route_name)
    mut r = expect_op(123, "expected { after the name of the route")
    while is_op(125) == 0 && cur_type() != 0 {
        mut cond_node = 0
        mut bind_var = 0
        mut cond_tok = 0
        if cur_type() == 1 {
            mut bind_var = cur_val()
            mut r = advance()
            if my_str_eq(bind_var, "_") == 0 {
                mut r = route_set_bind_var(bind_var)
                if is_kw(4) == 1 {
                    mut r = advance()
                    mut cond_tok = g_tok_idx
                    mut cond_node = parse_expr()
                } else {
                    mut r = unexpected("expected if and a condition after the name of the value")
                }
            }
        } else {
            mut r = unexpected("an arm of a route is NAME if CONDITION => HANDLER, or _ => HANDLER")
            mut r = advance()
        }
        mut r = expect_op(15742, "expected => before the handler")
        mut handler_name = 0
        if cur_type() == 1 {
            mut handler_name = cur_val()
            mut r = advance()
        } else {
            mut r = unexpected("expected the name of a function, the handler")
            if is_op(125) == 0 && cur_type() != 0 { mut r = advance() }
        }
        if is_op(40) == 1 {
            // HANDLER(v): the argument is always the value of the route
            mut r = advance()
            if cur_type() == 1 { mut r = advance() }
            mut r = expect_op(41, "a handler takes the value of the route alone; expected )")
        }
        mut arm = __mem_load(g_route_state + 24)
        if arm < 64 && g_route_count > 0 {
            __mem_store(g_route_tok + (g_route_count - 1) * 512 + arm * 8, cond_tok)
        }
        mut r = route_arm_add(cond_node, handler_name)
        if is_op(44) == 1 {
            mut r = advance()
        } else {
            if is_op(125) == 0 && __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
                mut r = unexpected("expected , or } after an arm of the route")
                mut r = advance()
            }
        }
    }
    if is_op(125) == 1 {
        mut r = advance()
    } else {
        mut r = error_at(line, "this route has no } at its end", route_name)
    }
    mut save_base = (g_route_count - 1) * 40
    __mem_store(g_route_state + save_base + 32, g_route_name)
    __mem_store(g_route_state + save_base + 40, __mem_load(g_route_state + 0))
    __mem_store(g_route_state + save_base + 48, __mem_load(g_route_state + 8))
    __mem_store(g_route_state + save_base + 56, __mem_load(g_route_state + 16))
    __mem_store(g_route_state + save_base + 64, __mem_load(g_route_state + 24))
    mut r = 0
}

// A declaration that is not built: the message, and on to the } that ends
// it.
fn skip_decl(what: string) (r: i64)
{
    let depth: i64 = 0
    let done: i64 = 0
    mut r = error_at(cur_line(), what, 0)
    mut r = advance()
    while done == 0 && cur_type() != 0 {
        if is_op(123) == 1 { mut depth = depth + 1 }
        if is_op(125) == 1 {
            mut depth = depth - 1
            if depth <= 0 { mut done = 1 }
        }
        if cur_type() == 5 && depth == 0 { mut done = 2 }
        if done < 2 { mut r = advance() }
    }
    mut r = 0
}

fn parse_program() (r: i64)
{
    let handled: i64 = 0
    mut r = bool_prescan()
    while cur_type() != 0 {
        mut handled = 0
        mut g_tp_n = 0
        if is_kw(20) == 1 { mut r = advance() mut handled = 1 }
        if handled == 0 { if is_kw(21) == 1 { mut r = parse_import() mut handled = 1 } }
        if handled == 0 { if is_kw(14) == 1 { mut r = parse_extern_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(1) == 1 { mut r = parse_fn() mut handled = 1 } }
        if handled == 0 { if is_kw(16) == 1 { mut r = parse_fn() mut handled = 1 } }
        if handled == 0 { if is_kw(2) == 1 { mut r = parse_glob_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(3) == 1 { mut r = parse_glob_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(12) == 1 { mut r = parse_struct_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(13) == 1 { mut r = parse_enum_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(15) == 1 { mut r = parse_graph() mut handled = 1 } }
        if handled == 0 { if is_kw(19) == 1 { mut r = parse_import() mut handled = 1 } }
        if handled == 0 { if is_kw(22) == 1 { mut r = parse_mod() mut handled = 1 } }
        if handled == 0 { if is_kw(23) == 1 { mut r = parse_package() mut handled = 1 } }
        if handled == 0 { if is_kw(24) == 1 { mut r = parse_route_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(25) == 1 { mut r = skip_decl("extending a route is not built yet: write all its arms in one route") mut handled = 1 } }
        if handled == 0 { if is_kw(26) == 1 { mut r = skip_decl("pipeline is not built yet: write a graph") mut handled = 1 } }
        if handled == 0 { if parse_kernel_fn() == 1 { mut handled = 1 } }
        if handled == 0 { if parse_export_fn() == 1 { mut handled = 1 } }
        if handled == 0 && is_op(59) == 1 { mut r = advance() mut handled = 1 }
        if handled == 0 {
            mut r = unexpected("expected a declaration (fn, coro, let, struct, enum, graph, route, import, ...) at the top of a file")
            mut r = skip_statement()
        }
    }
}

// After an error outside every function: on to the next word that begins
// a declaration at the start of a line, over whole { }.
fn skip_statement() (r: i64)
{
    let depth: i64 = 0
    let done: i64 = 0
    while done == 0 && cur_type() != 0 {
        if is_op(123) == 1 { mut depth = depth + 1 }
        if is_op(125) == 1 { mut depth = depth - 1 }
        mut r = advance()
        if depth <= 0 && cur_type() == 5 {
            if __mem_load(g_tok_line + (g_tok_idx - 1) * 8) != cur_line() { mut done = 1 }
        }
        // kernel fn and export fn begin with a name
        if depth <= 0 && cur_type() == 1 && __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == 5 { mut done = 1 }
    }
    mut r = 0
}
// === Tables of the program: variables, structs, globals, enums ===
// The DFVM emitter fills and reads them while it writes a function.

// Variable table (name -> slot of the function)
let g_var_name: i64 = 0
let g_var_off: i64 = 0
let g_var_type: i64 = 0
// For a variable that a closure took over from the function around it:
// where its copy lies in the closure's record (8, 16, ...); 0 for every
// other variable.
let g_var_cap: i64 = 0
// 1 for a variable that holds a closure whose result is a float (the
// closure was written where the variable got its value), so that a call
// of the variable is known to be a float.
let g_var_fret: i64 = 0
let g_var_count: i64 = 0
let g_var_max: i64 = 2048      // room in the tables (var_store)
let g_dfvm: i64 = 0
// the functions of g_dfvm by name (interned): their numbers (eg_mget)
let g_dfvm_fn_map: i64 = 0
let g_dfvm_str_buf: i64 = 0
let g_dfvm_str_buf_pos: i64 = 0
let g_dfvm_chan_pool: i64 = 0
let g_dfvm_chan_next: i64 = 0
// 1 (the default) makes the DFVM emitter write assembly text into g_da_buf,
// 0 (--dfvm, --run-dfvm) bytecode (see "DFVM assembly text" below).
let g_dfvm_text: i64 = 1
let g_da_buf: i64 = 0
let g_da_pos: i64 = 0
let g_da_cap: i64 = 0
let g_da_labels: i64 = 0
// CALL instructions of the bytecode that wait for their callee's offset:
// pairs (position of the operand, function index).
let g_dfvm_fix: i64 = 0
let g_dfvm_fix_count: i64 = 0
// Size of the bytecode buffer, which grows when it is full.
let g_dfvm_code_cap: i64 = 0
// Loops of the function being emitted.  g_dfvm_loop is 0 outside a loop, 1
// in a while and 2 in a for; g_dfvm_loop_head is the handle of the top of
// the innermost while.  The branches made by break, and by continue in a
// for, wait in two stacks of handles until their loop ends.
// While a closure is written: the name hashes of the variables of the
// function around it and how many they are, so that a closure that uses
// one of them gets an error that says so.
let g_dfvm_outer: i64 = 0
let g_dfvm_outer_n: i64 = 0
// The closure being written: how many variables it took over from the
// function around it (they are read and written in its record, see
// dfvm_ins_slot), the slot of the record's address, and the variable that
// the let around the closure is declaring (it has no value yet).
let g_dfvm_ncap: i64 = 0
let g_dfvm_env_off: i64 = 0
let g_dfvm_outer_self: i64 = 0
// The type code of the result of the closure written last.
let g_dfvm_clo_fret: i64 = 0
// 1 while the arguments of a call of a function value are written
// (dfvm_eval_args takes it)
let g_dfvm_args_value: i64 = 0
// The words of the result of the call of a function value that is about to
// be written (dfvm_value_call takes it)
let g_dfvm_value_words: i64 = 1
// How deep the loops `for x in s` being written lie in each other
let g_dfvm_for_depth: i64 = 0
// The memory of the interpreter (--run-dfvm): alloc hands out pieces of
// one block, and loads and stores work inside the pieces handed out only
let g_dfvm_heap: i64 = 0
let g_dfvm_heap_used: i64 = 0
let g_dfvm_heap_cap: i64 = 67108864
// the second word of the last ret2, for push_ret2
let g_dfvm_ret2_val: i64 = 0
// the exponent that dfvm_sf_norm gives with a significand
let g_sf_exp: i64 = 0
// The let whose first value is being written declares this name.
let g_dfvm_let_new: i64 = 0
// The place (from 1) of the argument that the call being written takes as
// a float, 0 for none (see dfvm_eval_args).
let g_dfvm_float_place: i64 = 0
// The function of the program that the call being written calls (its
// syntax node), 0 for none: its arguments get the types of its parameters
// (see dfvm_eval_args).
let g_dfvm_arg_fn: i64 = 0
// The type code of the result of the function being written, for return
// (type_code).
let g_dfvm_ret_code: i64 = 0
let g_dfvm_rets: i64 = 0        // the results of the function or closure being written, for return alone
let g_dfvm_multi: i64 = 0       // the results of the function being written, when it gives several
let g_dfvm_multi_call: i64 = 0  // 1 for the call of let (a, b) = f(...)
// Slices: how deep the slice operations being written lie in each other
// (each depth has hidden locals of its own, dfvm_sl_temp); 1 when the
// indexes are not checked (--no-bounds-check); the name of the source
// file, for the message of a failed check.
let g_dfvm_sl_depth: i64 = 0
let g_sl_p: string = 0
let g_sl_n: string = 0
// Where the words of a place lie, as dfvm_place found them: in the slots of
// the variable g_pl_name, g_pl_off bytes behind its first one (g_pl_tmp 1:
// a hidden variable with a value that was just made), or in memory,
// g_pl_off bytes behind the address on the stack.
let g_pl_name: string = 0
let g_pl_off: i64 = 0
let g_pl_tmp: i64 = 0
// How many stores and struct values are open around the expression being
// written: each has hidden locals of its own.
let g_pl_depth: i64 = 0
let g_no_bounds: i64 = 0
// 1: the divisors of / and % are not checked (--no-div-check)
let g_no_div: i64 = 0
// 1: contracts are not checked (--no-contract-check); the contracts of the
// function being written, for its ensures at every way out (0 in a
// closure)
let g_no_contracts: i64 = 0
let g_dfvm_ens: i64 = 0
let g_src_name: string = 0
// How many calls of a function value are open around the one being
// written: each level keeps the value in a hidden local of its own.
let g_dfvm_cv_depth: i64 = 0
let g_dfvm_loop: i64 = 0
let g_dfvm_loop_head: i64 = 0
// Region blocks of the function being written: how many lie around the
// statement being written (block N keeps its arena in the hidden local
// __rgn, __rgn.N from 2 on), and how many lay around the innermost loop
// when it began (break and continue give back the arenas of the others).
let g_dfvm_rgn: i64 = 0
let g_dfvm_loop_rgn: i64 = 0
let g_dfvm_brk: i64 = 0
let g_dfvm_brk_n: i64 = 0
let g_dfvm_cont: i64 = 0
let g_dfvm_cont_n: i64 = 0
// A call statement sets g_dfvm_discard: the value of the call is not used.
// dfvm_call answers in g_dfvm_left whether it left a value on the stack.
let g_dfvm_discard: i64 = 0
let g_dfvm_left: i64 = 0
// How many match statements are open around the one being written: each
// level keeps its value in a slot of its own (dfvm_match).
let g_dfvm_match_depth: i64 = 0
// Where the next slot name of a struct field goes (dfvm_field_slot_name).
let g_dfvm_names: i64 = 0
let g_dfvm_names_left: i64 = 0
// The last statement of the function being emitted when its value becomes
// the function's result (see dfvm_func_body), and the result's slot and name.
let g_dfvm_last: i64 = 0
let g_dfvm_last_off: i64 = 0
let g_dfvm_last_name: i64 = 0
// 1 while the function being emitted is a coroutine (see dfvm_await).
let g_dfvm_in_coro: i64 = 0
// 1 while the function being emitted is a kernel fn (see "Kernel
// functions"), and the failed bounds checks it jumps to: g_kfail_n
// entries of g_kfail (the label, the line, the names of the index and of
// the length, 32 bytes each), written after its body.
let g_dfvm_kern: i64 = 0
let g_kfail: i64 = 0
let g_kfail_n: i64 = 0
// 1 while a vector expression of a kernel is written whose loads were
// checked before it (dfvm_vtop); g_kvl holds those loads, g_kvl_n of
// them: the syntax node, the names of the address and of the index.
let g_kv_pre: i64 = 0
let g_kv_lvl: i64 = 0
// A byte for every syntax node: 1 for a load, a store (its arguments) or
// an s[i] of a kernel that needs no check (dfvm_kbce).  g_kfn is the
// syntax node of the kernel being written.
let g_kfn: i64 = 0
// the g_knn_n locals that dfvm_knonneg is looking at, the outer ones first
let g_knn: i64 = 0
let g_knn_n: i64 = 0
let g_kvl: i64 = 0
let g_kvl_n: i64 = 0
// the offset in elements of the index of every entry of g_kvl (a safe
// index v + C: v in the entry, C here)
let g_kvlo: i64 = 0
// the constant C that dfvm_kidx_split found
let g_kv_off: i64 = 0
// The list of the program's functions in the order of the source
// (dfvm_all_funcs), for dfvm_is_coro.
let g_dfvm_funcs: i64 = 0
// The functions of g_dfvm_funcs by name (dfvm_fn_table): g_fnt_size
// places (a power of two, 0 before the table is made), each the name and
// the syntax node of the function, or node 0 for a name that two
// functions have.
let g_fnt_size: i64 = 0
let g_fnt_key: i64 = 0
let g_fnt_node: i64 = 0

// Enum variant table (name -> tag, has_arg)
let g_enum_name: i64 = 0
let g_enum_tag: i64 = 0
let g_enum_ty: i64 = 0      // the type of the value it holds
let g_enum_has_arg: i64 = 0
let g_enum_count: i64 = 0
let g_enum_of: i64 = 0        // the number of its enum, from 1
let g_enum_str: i64 = 0       // its name, for messages
let g_enum_cap: i64 = 512     // room in the tables (enum_add)

// === Variable table ===
fn var_lookup(name: string) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = -1
    mut i = g_var_count - 1
    while i >= 0 {
        if __mem_load(g_var_name + i * 8) == h {
            mut r = __mem_load(g_var_off + i * 8)
            mut i = 0 - 1
        }
        mut i = i - 1
    }
}

fn var_store(h: i64, offset: i64) (r: i64)
{
    if g_var_count >= g_var_max {
        mut g_var_name = grow_table(g_var_name, g_var_max * 8)
        mut g_var_off = grow_table(g_var_off, g_var_max * 8)
        mut g_var_type = grow_table(g_var_type, g_var_max * 8)
        mut g_var_cap = grow_table(g_var_cap, g_var_max * 8)
        mut g_var_fret = grow_table(g_var_fret, g_var_max * 8)
        mut g_var_max = g_var_max * 2
    }
    __mem_store(g_var_name + g_var_count * 8, h)
    __mem_store(g_var_off + g_var_count * 8, offset)
    // Not a float until var_type_add says so.  The entry is reused from
    // function to function, and a result variable, a loop variable or a
    // match binding never gets a var_type_add of its own.
    __mem_store(g_var_type + g_var_count * 8, 0)
    __mem_store(g_var_cap + g_var_count * 8, 0)
    __mem_store(g_var_fret + g_var_count * 8, 0)
    mut g_var_count = g_var_count + 1
    mut r = 0
}

fn var_add(name: string, offset: i64) (r: i64)
{
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = var_store(h, offset)
}

fn var_type_add(name: string, is_float: i64) (r: i64)
{
    let h: i64 = 0
    let i: i64 = 0
    mut h = str_hash(name)
    mut i = g_var_count - 1
    while i >= 0 {
        if __mem_load(g_var_name + i * 8) == h {
            __mem_store(g_var_type + i * 8, is_float)
            mut i = 0 - 1
        }
        mut i = i - 1
    }
    mut r = 0
}

fn var_type_lookup(name: string) (r: i64)
{
    let h: i64 = 0
    let i: i64 = 0
    mut h = str_hash(name)
    mut r = 0
    mut i = g_var_count - 1
    while i >= 0 {
        if __mem_load(g_var_name + i * 8) == h {
            mut r = __mem_load(g_var_type + i * 8)
            mut i = 0 - 1
        }
        mut i = i - 1
    }
}

// Where the copy of the variable name lies in the record of the closure
// being written, 0 when name is not a variable taken over from outside.
fn var_cap_lookup(name: string) (r: i64)
{
    let h: i64 = 0
    let i: i64 = 0
    mut h = str_hash(name)
    mut r = 0
    mut i = g_var_count - 1
    while i >= 0 {
        if __mem_load(g_var_name + i * 8) == h {
            mut r = __mem_load(g_var_cap + i * 8)
            mut i = 0 - 1
        }
        mut i = i - 1
    }
}

// Note whether the variable name holds a closure with a float result.
fn var_fret_add(name: i64, is_float: i64) (r: i64)
{
    let h: i64 = 0
    let i: i64 = 0
    mut h = str_hash(name)
    mut i = g_var_count - 1
    while i >= 0 {
        if __mem_load(g_var_name + i * 8) == h {
            __mem_store(g_var_fret + i * 8, is_float)
            mut i = 0 - 1
        }
        mut i = i - 1
    }
    mut r = 0
}

fn var_fret_lookup(name: string) (r: i64)
{
    let h: i64 = 0
    let i: i64 = 0
    mut h = str_hash(name)
    mut r = 0
    mut i = g_var_count - 1
    while i >= 0 {
        if __mem_load(g_var_name + i * 8) == h {
            mut r = __mem_load(g_var_fret + i * 8)
            mut i = 0 - 1
        }
        mut i = i - 1
    }
}

// The type code of the type ty.  The code generator keeps the type
// of a variable, a global, a function result and an expression as one of
// these numbers:
//   0  anything else: a whole number, a bool, an address, a string, ...
//   1  f64
//   2  f32: the slot holds the double of an f32 value, and every + - * /
//      of f32 values is rounded to f32 (f32_round)
//   3  (expressions only) a float that takes the type of what it meets:
//      a float literal, or + - * / of such floats and whole numbers.  It
//      is an f32 next to an f32 or where an f32 is wanted, else an f64.
//   16 + e  a slice [T], e the number of T: two words, the address of the
//      first element and the number of elements
//   from 64 on, the number of the type: a struct, or a slice of elements
//      that are no plain numbers
// A value of a slice or a struct type has several words; see "Values of
// several words".
fn type_code(ty: i64) (r: i64)
{
    mut r = 0
    if ty >= 64 {
        if ty_kind(ty) == TYK_STRUCT || ty_kind(ty) == TYK_SLICE { mut r = ty }
        if code_is_enum(ty) == 1 { mut r = ty }
    }
    if ty == TY_F64 { mut r = 1 }
    if ty == TY_F32 { mut r = 2 }
    if ty == TY_FLOAT { mut r = 3 }
    if ty >= 17 && ty <= 27 { mut r = ty }
    if ty >= 40 && ty <= 43 { mut r = ty }
}

// The type code of the vector type named ty, 0 for any other name: 40
// f32x8 (8 floats of 4 bytes), 41 i32x8, 42 i16x16, 43 i8x32.  A vector
// is 256 bits; it is a local of a kernel fn only.
fn vec_code(ty: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(ty, "f32x8") == 1 { mut r = 40 }
    if my_str_eq(ty, "i32x8") == 1 { mut r = 41 }
    if my_str_eq(ty, "i16x16") == 1 { mut r = 42 }
    if my_str_eq(ty, "i8x32") == 1 { mut r = 43 }
}

// The name of the vector type of type code c.
fn vec_code_name(c: i64) (r: string)
{
    mut r = "f32x8"
    if c == 41 { mut r = "i32x8" }
    if c == 42 { mut r = "i16x16" }
    if c == 43 { mut r = "i8x32" }
}

// The number of lanes of the vector type code t.
fn vec_lanes(t: i64) (r: i64)
{
    mut r = 8
    if t == 42 { mut r = 16 }
    if t == 43 { mut r = 32 }
}

// 1 when the type code t is a vector.
fn code_is_vec(t: i64) (r: i64)
{
    mut r = 0
    if t >= 40 {
        if t <= 43 { mut r = 1 }
    }
}

// The name of the slice type of type code c, for messages.
fn slice_code_name(c: i64) (r: string)
{
    mut r = "a slice"
    if c == 17 { mut r = "[i8]" }
    if c == 18 { mut r = "[u8]" }
    if c == 19 { mut r = "[i16]" }
    if c == 20 { mut r = "[u16]" }
    if c == 21 { mut r = "[i32]" }
    if c == 22 { mut r = "[u32]" }
    if c == 23 { mut r = "[i64]" }
    if c == 24 { mut r = "[u64]" }
    if c == 25 { mut r = "[f32]" }
    if c == 26 { mut r = "[f64]" }
    if c == 27 { mut r = "[bf16]" }
    if c >= 64 { mut r = ty_name(c) }
}

// 1 when the type code t (or the type t) is a slice.
fn code_is_slice(t: i64) (r: i64)
{
    mut r = 0
    if t >= 17 {
        if t <= 27 { mut r = 1 }
        if t >= 64 {
            if __mem_load(g_ty_kind + t * 8) == TYK_SLICE { mut r = 1 }
        }
    }
}

// 1 when the type code t (or the type t) is a struct.
fn code_is_struct(t: i64) (r: i64)
{
    mut r = 0
    if t >= 64 {
        if __mem_load(g_ty_kind + t * 8) == TYK_STRUCT { mut r = 1 }
    }
}

// 1 when a value of the type code t is written word by word: a slice or a
// struct.
fn code_is_wide(t: i64) (r: i64)
{
    mut r = code_is_slice(t) + code_is_struct(t) + code_is_enum(t)
}

// 1 when t is an enum of more than one word: one of its variants holds a
// value (en_words).
fn code_is_enum(t: i64) (r: i64)
{
    mut r = 0
    if t >= 64 {
        if __mem_load(g_ty_kind + t * 8) == TYK_ENUM {
            if en_words(__mem_load(g_ty_a + t * 8)) > 1 { mut r = 1 }
        }
    }
}

// The bytes of one element of the slice type c.
fn slice_elem_size(c: i64) (r: i64)
{
    mut r = 8
    if c >= 64 { mut r = type_words(ty_of(c)) * 8 }
    if c <= 18 { mut r = 1 }
    if c >= 19 {
        if c <= 20 { mut r = 2 }
    }
    if c >= 21 {
        if c <= 22 { mut r = 4 }
    }
    if c == 25 { mut r = 4 }
    if c == 27 { mut r = 2 }
}

// The type number of the load (store 0) or the store (store 1) of an
// element of the slice type c (see dfvm_mem_name).
fn slice_elem_mem(c: i64, store: i64) (r: i64)
{
    mut r = 0
    if store == 0 {
        if c == 17 { mut r = 6 }
        if c == 18 { mut r = 10 }
        if c == 19 { mut r = 5 }
        if c == 20 { mut r = 9 }
        if c == 21 { mut r = 4 }
        if c == 22 { mut r = 8 }
    } else {
        if c <= 18 { mut r = 10 }
        if c >= 19 {
            if c <= 20 { mut r = 5 }
        }
        if c >= 21 {
            if c <= 22 { mut r = 4 }
        }
    }
    if c == 25 { mut r = 11 }
    if c == 27 { mut r = 12 }
}

// The type code of an element of the slice type c as a value: f32 for
// [f32] and [bf16], f64 for [f64], 0 for the whole numbers.
fn slice_elem_code(c: i64) (r: i64)
{
    mut r = 0
    if c >= 64 { mut r = type_code(ty_of(c)) }
    if c == 25 { mut r = 2 }
    if c == 26 { mut r = 1 }
    if c == 27 { mut r = 2 }
}

// 1 when the type code t is a float (f64, f32 or a literal float).
fn code_is_float(t: i64) (r: i64)
{
    mut r = 0
    if t >= 1 {
        if t <= 3 { mut r = 1 }
    }
}

fn extract_type(p: i64) (r: i64)
{
    let pk: i64 = 0
    let inner: i64 = 0
    let result: i64 = 0
    mut pk = __mem_load(g_ast_kind + p * 8)
    if pk == 20 {
        mut inner = __mem_load(g_ast_a + p * 8)
        mut result = __mem_load(g_ast_a + inner * 8)
    } else {
        if pk == 21 {
            mut result = __mem_load(g_ast_a + p * 8)
        }
    }
    mut r = result
}

// A field of the struct that is being read (parse_struct_decl).
fn sf_add(field_name: string, ty: i64) (r: i64)
{
    if g_sf_count >= g_sf_cap {
        mut g_sf_field = grow_table(g_sf_field, g_sf_cap * 8)
        mut g_sf_off = grow_table(g_sf_off, g_sf_cap * 8)
        mut g_sf_ty = grow_table(g_sf_ty, g_sf_cap * 8)
        mut g_sf_cap = g_sf_cap * 2
    }
    __mem_store(g_sf_field + g_sf_count * 8, str_hash(field_name))
    __mem_store(g_sf_off + g_sf_count * 8, 0)
    __mem_store(g_sf_ty + g_sf_count * 8, ty)
    mut g_sf_count = g_sf_count + 1
    mut r = 0
}

// The struct struct_name, whose fields are those from number first on.
fn st_add(struct_name: string, first: i64, line: i64) (r: i64)
{
    if g_st_count < 8192 {
        __mem_store(g_st_name + g_st_count * 8, str_hash(struct_name))
        __mem_store(g_st_first + g_st_count * 8, first)
        __mem_store(g_st_n + g_st_count * 8, g_sf_count - first)
        __mem_store(g_st_line + g_st_count * 8, line)
        __mem_store(g_st_size + g_st_count * 8, -1)
        mut g_st_count = g_st_count + 1
    } else {
        mut r = error_at(line, "too many structs (limit 8192)", struct_name)
    }
    mut r = 0
}

// The size of the struct number st in bytes: 8 for every word of its
// fields (type_words), and 8 for a struct without fields.  The first
// question for it gives every field its offset; that is after the whole
// program is read, so the structs may come in any order.
fn st_size(st: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let off: i64 = 0
    mut r = __mem_load(g_st_size + st * 8)
    if r == -2 {
        mut r = error_at(__mem_load(g_st_line + st * 8), "a struct cannot hold itself (a field of type *NAME holds its address)", __mem_load(g_st_name + st * 8))
        mut r = 8
    }
    if r == -1 {
        __mem_store(g_st_size + st * 8, -2)
        mut i = __mem_load(g_st_first + st * 8)
        mut n = i + __mem_load(g_st_n + st * 8)
        while i < n {
            __mem_store(g_sf_off + i * 8, off)
            mut off = off + type_words(__mem_load(g_sf_ty + i * 8)) * 8
            mut i = i + 1
        }
        mut r = off
        if r == 0 { mut r = 8 }
        __mem_store(g_st_size + st * 8, r)
    }
}

// The number of 8-byte words of a value of the type t: two for a slice,
// the words of the fields for a struct, 1 for every other type.
fn type_words(t: i64) (r: i64)
{
    mut r = 1
    if code_is_slice(t) == 1 { mut r = 2 }
    if code_is_struct(t) == 1 { mut r = st_size(ty_of(t)) / 8 }
    if ty_kind(t) == TYK_ENUM { mut r = en_words(ty_of(t)) }
}

// The words of a value of the enum number en: the number of its variant,
// then the words of the value of the variant that holds the largest one
// (a value of an enum used to be the address of new memory, which was
// never given back).  1 for an enum whose variants hold no value.
fn en_words(en: i64) (r: i64)
{
    let i: i64 = 0
    let w: i64 = 0
    mut r = __mem_load(g_en_words + en * 8)
    if r == -1 {
        mut r = error_at(__mem_load(g_en_line + en * 8), "an enum cannot hold itself (a variant may hold its address, *NAME)", __mem_load(g_en_str + en * 8))
        mut r = 1
    }
    if r == 0 {
        __mem_store(g_en_words + en * 8, -1)
        mut r = 1
        while i < g_enum_count {
            if __mem_load(g_enum_of + i * 8) == en && __mem_load(g_enum_has_arg + i * 8) == 1 {
                mut w = 1 + type_words(__mem_load(g_enum_ty + i * 8))
                if w > r { mut r = w }
            }
            mut i = i + 1
        }
        __mem_store(g_en_words + en * 8, r)
    }
}

fn glob_add(name: string) (r: i64)
{
    let h: i64 = 0
    if g_glob_count >= g_glob_cap {
        mut g_glob_name = grow_table(g_glob_name, g_glob_cap * 8)
        mut g_glob_off = grow_table(g_glob_off, g_glob_cap * 8)
        mut g_glob_val = grow_table(g_glob_val, g_glob_cap * 8)
        mut g_glob_float = grow_table(g_glob_float, g_glob_cap * 8)
        mut g_glob_where = grow_table(g_glob_where, g_glob_cap * 8)
        mut g_glob_ty = grow_table(g_glob_ty, g_glob_cap * 8)
        mut g_glob_init = grow_table(g_glob_init, g_glob_cap * 8)
        mut g_glob_cap = g_glob_cap * 2
    }
    mut h = str_hash(name)
    __mem_store(g_glob_init + g_glob_count * 8, 0)
    __mem_store(g_glob_ty + g_glob_count * 8, 0)
    __mem_store(g_glob_name + g_glob_count * 8, h)
    __mem_store(g_glob_off + g_glob_count * 8, g_glob_count)
    __mem_store(g_glob_val + g_glob_count * 8, 0)
    __mem_store(g_glob_float + g_glob_count * 8, 0)
    mut g_glob_count = g_glob_count + 1
    mut r = g_glob_count - 1
}

fn glob_lookup(name: string) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut r = -1
    mut h = str_hash(name)
    mut i = 0
    while i < g_glob_count {
        if __mem_load(g_glob_name + i * 8) == h {
            mut r = __mem_load(g_glob_off + i * 8)
            mut i = g_glob_count
        }
        mut i = i + 1
    }
}

// The type code of the global name (type_code), 0 when there is none.
fn glob_type(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let f: i64 = 0
    mut h = str_hash(name)
    mut i = 0
    while i < g_glob_count {
        if __mem_load(g_glob_name + i * 8) == h {
            mut f = __mem_load(g_glob_float + i * 8)
            mut i = g_glob_count
        }
        mut i = i + 1
    }
    mut r = f
}

// 1 when the two strings are the same.
fn my_str_eq(s1: string, s2: string) (r: i64)
{
    let c1: i64 = 0
    let c2: i64 = 0
    let result: i64 = 0
    mut c1 = __byte_load(s1, 0)
    mut c2 = __byte_load(s2, 0)
    mut result = 1
    while c1 != 0 {
        if c1 != c2 {
            mut result = 0
        }
        mut s1 = s1 + 1
        mut s2 = s2 + 1
        mut c1 = __byte_load(s1, 0)
        mut c2 = __byte_load(s2, 0)
    }
    if c2 != 0 {
        mut result = 0
    }
    mut r = result
}
// === Name table ===
// The variable, function, global, struct-field, enum and type tables store
// and compare the value returned by str_hash(name).  str_hash interns the
// name: the hash only picks the starting bucket, the strings themselves
// are compared, and the result is the address of the table's own copy of
// the name, which is the same for equal names and different for different
// ones.  (A hash alone is not enough: x1 and vs, c1 and as, u8 and sz
// have the same djb2 hash.)
let g_intern_tab: i64 = 0
let g_intern_count: i64 = 0
let g_intern_pool: i64 = 0
let g_intern_pool_pos: i64 = 0
let g_intern_pool_size: i64 = 0

fn str_hash_raw(s: string) (r: i64)
{
    let h: i64 = 0
    let c: i64 = 0
    let i: i64 = 0
    mut h = 5381
    mut i = 0
    mut c = __byte_load(s, 0)
    while c != 0 {
        mut h = h * 33 + c
        mut i = i + 1
        mut c = __byte_load(s + i, 0)
    }
    mut r = h
}

// Copy a NUL-terminated string into storage owned by the name table, so
// that the interned copy stays valid if the caller's buffer is reused.
fn intern_copy(s: string) (r: i64)
{
    let len: i64 = 0
    let dst: i64 = 0
    let i: i64 = 0
    mut len = 0
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
    if g_intern_pool_pos + len + 1 > g_intern_pool_size {
        mut g_intern_pool_size = 1048576
        if len + 1 > g_intern_pool_size {
            mut g_intern_pool_size = len + 1
        }
        mut g_intern_pool = malloc(g_intern_pool_size)
        mut g_intern_pool_pos = 0
    }
    mut dst = g_intern_pool + g_intern_pool_pos
    mut i = 0
    while i < len {
        __byte_store(dst, i, __byte_load(s, i))
        mut i = i + 1
    }
    __byte_store(dst, len, 0)
    mut g_intern_pool_pos = g_intern_pool_pos + len + 1
    mut r = dst
}

// Returns the unique id of a name (see above).  65536 buckets, linear
// probing; the compiler stops with an error at 49152 distinct names
// instead of letting the table fill up.
fn str_hash(s: string) (r: i64)
{
    let idx: i64 = 0
    let p: i64 = 0
    let found: i64 = 0
    mut found = 0
    if s == 0 {
        mut p = err_puts("error: internal: identifier lookup with a null name\n")
        sys_exit(1)
    }
    if s != 0 {
        if g_intern_tab == 0 {
            mut g_intern_tab = malloc(524288)
        }
        mut idx = str_hash_raw(s) & 65535
        while found == 0 {
            mut p = __mem_load(g_intern_tab + idx * 8)
            if p == 0 {
                if g_intern_count >= 49152 {
                    mut p = err_puts("error: too many distinct identifiers (limit 49152)\n")
                    sys_exit(1)
                }
                mut p = intern_copy(s)
                __mem_store(g_intern_tab + idx * 8, p)
                mut g_intern_count = g_intern_count + 1
                mut found = p
            } else {
                if my_str_eq(p, s) == 1 {
                    mut found = p
                } else {
                    mut idx = (idx + 1) & 65535
                }
            }
        }
    }
    mut r = found
}

fn enum_add(name: i64, tag: i64, has_arg: i64, ty: i64) (r: i64)
{
    let h: i64 = 0
    if g_enum_count >= g_enum_cap {
        mut g_enum_name = grow_table(g_enum_name, g_enum_cap * 8)
        mut g_enum_tag = grow_table(g_enum_tag, g_enum_cap * 8)
        mut g_enum_has_arg = grow_table(g_enum_has_arg, g_enum_cap * 8)
        mut g_enum_ty = grow_table(g_enum_ty, g_enum_cap * 8)
        mut g_enum_of = grow_table(g_enum_of, g_enum_cap * 8)
        mut g_enum_str = grow_table(g_enum_str, g_enum_cap * 8)
        mut g_enum_cap = g_enum_cap * 2
    }
    mut h = str_hash(name)
    __mem_store(g_enum_of + g_enum_count * 8, g_enum_n)
    __mem_store(g_enum_name + g_enum_count * 8, h)
    __mem_store(g_enum_str + g_enum_count * 8, name)
    __mem_store(g_enum_tag + g_enum_count * 8, tag)
    __mem_store(g_enum_has_arg + g_enum_count * 8, has_arg)
    __mem_store(g_enum_ty + g_enum_count * 8, ty)
    mut g_enum_count = g_enum_count + 1
    mut r = 0
}

fn enum_lookup(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut i = 0
    mut r = -1
    while i < g_enum_count {
        if __mem_load(g_enum_name + i * 8) == h {
            mut r = __mem_load(g_enum_tag + i * 8)
            mut i = g_enum_count
        }
        mut i = i + 1
    }
}

// The type of the value that the variant name holds, 0 when it holds none.
fn enum_ty_lookup(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = 0
    while i < g_enum_count {
        if __mem_load(g_enum_name + i * 8) == h { mut r = __mem_load(g_enum_ty + i * 8) }
        mut i = i + 1
    }
}

fn enum_has_arg_lookup(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = 0
    mut i = 0
    while i < g_enum_count {
        if __mem_load(g_enum_name + i * 8) == h {
            mut r = __mem_load(g_enum_has_arg + i * 8)
            mut i = g_enum_count
        }
        mut i = i + 1
    }
}

// The name of the variable whose field or field of a field the place nd
// is (x of x.a.b), or that nd is itself; 0 when nd lies in memory.
fn field_base_var(nd: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    mut r = 0
    mut k = __mem_load(g_ast_kind + nd * 8)
    if k == 3 { mut r = __mem_load(g_ast_val + nd * 8) }
    if k == 7 {
        mut a = __mem_load(g_ast_a + nd * 8)
        if ty_kind(ty_at(a)) != TYK_PTR { mut r = field_base_var(a) }
    }
}

// === Parameter lists and other helpers on the syntax tree ===
fn extract_name(p: i64) (r: i64)
{
    let pk: i64 = 0
    let inner: i64 = 0
    let result: i64 = 0
    mut pk = __mem_load(g_ast_kind + p * 8)
    if pk == 20 {
        mut inner = __mem_load(g_ast_a + p * 8)
        mut result = __mem_load(g_ast_val + inner * 8)
    } else {
        if pk == 21 {
            mut result = __mem_load(g_ast_val + p * 8)
        }
    }
    mut r = result
}

fn extract_next(p: i64) (r: i64)
{
    let pk: i64 = 0
    let result: i64 = 0
    mut pk = __mem_load(g_ast_kind + p * 8)
    if pk == 20 {
        mut result = __mem_load(g_ast_b + p * 8)
    }
    mut r = result
}

fn ast_field(nd: i64, field: i64) (r: i64)
{
    mut r = __mem_load(field + nd * 8)
}

fn find_last_stmt(nd: i64) (r: i64)
{
    let s: i64 = 0
    let last: i64 = 0
    mut s = nd
    mut last = 0
    while s > 0 {
        let k: i64 = 0
        mut k = __mem_load(g_ast_kind + s * 8)
        if k == 20 {
            let stmt: i64 = 0
            mut stmt = __mem_load(g_ast_a + s * 8)
            if stmt > 0 {
                mut last = stmt
            }
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut last = s
            mut s = 0
        }
    }
    mut r = last
}

// 1 when the text uri starts with prefix.
fn uri_starts_with(uri: string, prefix: string) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    mut i = 0
    while __byte_load(prefix, i) != 0 {
        if __byte_load(uri, i) != __byte_load(prefix, i) {
            mut r = 0
        }
        mut i = i + 1
    }
}

// === Start-up and parsing ===

fn init_parser1() (r: i64)
{
    mut g_tok_type = malloc(2097152)
    mut g_tok_val = malloc(2097152)
    mut g_tok_line = malloc(2097152)
    mut g_tok_pos = malloc(2097152)
    mut g_tok_end = malloc(2097152)
    mut g_bool_fn = malloc(65536)
    mut g_bool_glob = malloc(65536)
    mut g_bool_var = malloc(65536)
    mut g_bool_var_is = malloc(65536)
    mut g_ast_kind = malloc(1048576)
    mut g_ast_line = malloc(1048576)
    mut g_ast_ty = malloc(1048576)
    mut g_ast_val = malloc(1048576)
    mut g_sf_field = malloc(65536)
    mut g_sf_off = malloc(65536)
    mut g_sf_ty = malloc(65536)
    mut g_en_name = malloc(65536)
    mut g_en_str = malloc(65536)
    mut g_en_line = malloc(65536)
    mut g_en_words = malloc(65536)
    mut g_ty_kind = malloc(65536)
    mut g_ty_a = malloc(65536)
    mut g_ty_name = malloc(65536)
    mut g_ty_use = malloc(65536)
    mut g_tp = malloc(512)
    mut g_st_name = malloc(65536)
    mut g_st_first = malloc(65536)
    mut g_st_n = malloc(65536)
    mut g_st_line = malloc(65536)
    mut g_st_size = malloc(65536)
    mut g_glob_name = malloc(4096)
    mut g_glob_off = malloc(4096)
    mut g_glob_val = malloc(4096)
    mut g_glob_float = malloc(4096)
    mut g_route_state = malloc(8192)
    mut g_route_tok = malloc(65536)
    mut g_files = malloc(8192)
    mut g_fn_where = malloc(1048576)
    mut g_fn_contract = malloc(1048576)
    mut g_glob_where = malloc(4096)
    mut g_glob_ty = malloc(4096)
    mut g_glob_init = malloc(4096)
    mut g_route_where = malloc(1024)
    mut r = 0
}

// file * 2^24 + the line of the current token: where a declaration is
fn where_now() (r: i64)
{
    mut r = cur_line()
}

// One more file read; it becomes the current one.  Returns the one before.
fn file_add(path: string) (r: i64)
{
    mut r = g_cur_file
    if g_file_n >= 1024 {
        mut r = compile_error("too many files in one program (limit 1024)", path)
        mut r = g_cur_file
    } else {
        __mem_store(g_files + g_file_n * 8, path)
        mut g_cur_file = g_file_n
        mut g_file_n = g_file_n + 1
    }
}

fn route_add(name: string) (r: i64)
{
    mut g_route_name = name
    if g_route_count < 128 {
        __mem_store(g_route_where + g_route_count * 8, where_now())
        mut g_route_count = g_route_count + 1
    } else {
        mut r = error_at(cur_line(), "too many routes (limit 128)", name)
    }
    // 64 conditions, and behind them the variable each arm names
    __mem_store(g_route_state + 0, malloc(1024))
    __mem_store(g_route_state + 8, malloc(512))
    __mem_store(g_route_state + 16, 0)
    __mem_store(g_route_state + 24, 0)
    mut r = 0
}

fn route_set_bind_var(name: i64) (r: i64)
{
    __mem_store(g_route_state + 16, name)
    mut r = 0
}

fn route_arm_add(cond_node: i64, handler_name: i64) (r: i64)
{
    let ac: i64 = 0
    let ah: i64 = 0
    let cnt: i64 = 0
    mut ac = __mem_load(g_route_state + 0)
    mut ah = __mem_load(g_route_state + 8)
    mut cnt = __mem_load(g_route_state + 24)
    if cnt < 64 {
        __mem_store(ac + cnt * 8, cond_node)
        __mem_store(ac + 512 + cnt * 8, __mem_load(g_route_state + 16))
        __mem_store(ah + cnt * 8, handler_name)
        mut cnt = cnt + 1
    } else {
        mut r = error_at(cur_line(), "too many arms in a route (limit 64)", g_route_name)
    }
    __mem_store(g_route_state + 24, cnt)
    mut r = 0
}

fn init_parser2() (r: i64)
{
    mut g_ast_a = malloc(1048576)
    mut g_ast_b = malloc(1048576)
    mut g_ast_c = malloc(1048576)
    mut g_str_pool = malloc(1048576)
    mut g_enum_name = malloc(4096)
    mut g_enum_tag = malloc(4096)
    mut g_enum_ty = malloc(4096)
    mut g_enum_has_arg = malloc(4096)
    mut g_enum_of = malloc(4096)
    mut g_enum_str = malloc(4096)
    mut g_kern_node = malloc(131072)
    mut g_ext_used = malloc(131072)
    mut g_exp_node = malloc(131072)
    mut g_kfail = malloc(65536)
    mut g_kvl = malloc(8192)
    mut g_kvlo = malloc(2752)
    mut g_kv_safe = malloc(131072)
    mut g_knn = malloc(64)
    mut r = 0
}

fn init_parser() (r: i64)
{
    mut r = init_parser1()
    mut r = init_parser2()
    mut r = bi_init()
    mut g_ast_count = 0
    mut r = emit_node(0, 0, 0, 0, 0)
    mut g_str_pos = 0
    mut g_tok_count = 0
    mut g_tok_idx = 0
    mut r = 0
}

// The tables of the function being compiled: its variables with their
// slots and types.
fn init_codegen() (r: i64)
{
    mut g_var_name = malloc(16384)
    mut g_var_off = malloc(16384)
    mut g_var_type = malloc(16384)
    mut g_var_cap = malloc(16384)
    mut g_var_fret = malloc(16384)
    mut g_var_count = 0
    mut r = 0
}
fn do_parse(arg1_ptr: string) (r: i64)
{
    let fp: i64 = 0
    let lib: string = "lib/graph.al"
    mut g_src_name = arg1_ptr
    mut fp = -1
    if arg1_ptr == 0 {
        mut r = compile_error("no input file", 0)
    } else {
        mut fp = fopen(arg1_ptr, "r")
        // A failed open is a negative number.  Descriptors 0 to 2 are
        // taken, so a real one is 3 or more; the test below also catches
        // a small positive error number, which is what a failed system
        // call returned in a compiler built by the C bootstrap on macOS.
        if fp < 3 {
            mut r = compile_error("cannot open input file", arg1_ptr)
            mut fp = -1
        }
    }
    if fp < 0 {
        mut r = 1
    } else {
        mut g_src = read_whole(fp)
        mut g_size = g_read_size
        fclose(fp)
        mut r = init_parser()
        mut r = file_add(arg1_ptr)
        mut r = lex()
        mut g_tok_idx = 0
        mut g_reading = 1
        mut r = parse_program()
        // a program with a graph has lib/graph.al without importing it
        if g_gp_graphs > 0 && gp_function("graph_run") == 0 {
            mut r = import_file(lib + 0)
        }
        mut r = ty_resolve()
        if g_gp_graphs > 0 { mut r = gp_lower() }
        mut g_reading = 0
        mut r = 0
        if g_compile_errors > 0 {
            mut r = 1
        }
    }
}

// === DFVM output: strings, bytecode and the function table ===

// Copies the string s to the end of the string area of the DFVM program
// and returns its offset there.  The code generator calls it for string
// constants, the interpreter for strings made while a program runs.
// Every string is added, also one that is there already, and the bound
// of the area is checked.
fn dfvm_str_add(s: string) (r: i64)
{
    let off: i64 = 0
    let len: i64 = 0
    let sbuf: i64 = 0
    let spos: i64 = 0
    let ch: i64 = 0
    mut sbuf = g_dfvm_str_buf
    mut spos = g_dfvm_str_buf_pos
    mut len = 0
    mut ch = __byte_load(s, len)
    while ch != 0 {
        mut len = len + 1
        mut ch = __byte_load(s, len)
    }
    if spos + len + 1 > 1048576 {
        mut r = err_puts("error: DFVM string area is full (1 MiB)")
        mut r = err_newline()
        mut r = sys_exit(1)
    }
    mut off = spos
    mut len = 0
    mut ch = __byte_load(s, len)
    while ch != 0 {
        __byte_store(sbuf, spos, ch)
        mut spos = spos + 1
        mut len = len + 1
        mut ch = __byte_load(s, len)
    }
    __byte_store(sbuf, spos, 0)
    mut spos = spos + 1
    mut g_dfvm_str_buf_pos = spos
    mut r = off
}

fn dfvm_byte(sg: i64, val: i64) (r: i64)
{
    let code: i64 = 0
    let pos: i64 = 0
    mut code = __mem_load(sg)
    mut pos = __mem_load(sg + 8)
    if pos >= g_dfvm_code_cap {
        mut code = dfvm_grow_code(sg, code, pos)
    }
    __byte_store(code, pos, val & 255)
    __mem_store(sg + 8, pos + 1)
    mut r = 0
}

// The bytecode buffer is full: move the code into one twice the size.
fn dfvm_grow_code(sg: i64, code: i64, pos: i64) (r: i64)
{
    let nbuf: i64 = 0
    let i: i64 = 0
    mut g_dfvm_code_cap = g_dfvm_code_cap * 2
    mut nbuf = malloc(g_dfvm_code_cap)
    mut i = 0
    while i < pos {
        __byte_store(nbuf, i, __byte_load(code, i))
        mut i = i + 1
    }
    __mem_store(sg, nbuf)
    mut r = nbuf
}

fn dfvm_u16(sg: i64, val: i64) (r: i64)
{
    mut r = dfvm_byte(sg, val & 255)
    mut r = dfvm_byte(sg, (val >> 8) & 255)
    mut r = 0
}

fn dfvm_u32(sg: i64, val: i64) (r: i64)
{
    mut r = dfvm_byte(sg, val & 255)
    mut r = dfvm_byte(sg, (val >> 8) & 255)
    mut r = dfvm_byte(sg, (val >> 16) & 255)
    mut r = dfvm_byte(sg, (val >> 24) & 255)
    mut r = 0
}

fn dfvm_i64(sg: i64, val: i64) (r: i64)
{
    mut r = dfvm_byte(sg, val & 255)
    mut r = dfvm_byte(sg, (val >> 8) & 255)
    mut r = dfvm_byte(sg, (val >> 16) & 255)
    mut r = dfvm_byte(sg, (val >> 24) & 255)
    mut r = dfvm_byte(sg, (val >> 32) & 255)
    mut r = dfvm_byte(sg, (val >> 40) & 255)
    mut r = dfvm_byte(sg, (val >> 48) & 255)
    mut r = dfvm_byte(sg, (val >> 56) & 255)
    mut r = 0
}

fn dfvm_patch_u32(sg: i64, pos: i64, val: i64) (r: i64)
{
    let code: i64 = 0
    mut code = __mem_load(sg)
    __byte_store(code, pos, val & 255)
    __byte_store(code, pos + 1, (val >> 8) & 255)
    __byte_store(code, pos + 2, (val >> 16) & 255)
    __byte_store(code, pos + 3, (val >> 24) & 255)
    mut r = 0
}

fn dfvm_pos(sg: i64) (r: i64)
{
    mut r = __mem_load(sg + 8)
}

fn dfvm_emit_br(sg: i64, opcode: i64) (r: i64)
{
    mut r = dfvm_byte(sg, opcode)
    mut r = dfvm_u32(sg, 0)
    mut r = dfvm_pos(sg) - 4
}

fn dfvm_patch_br(sg: i64, patch_pos: i64) (r: i64)
{
    mut r = dfvm_patch_u32(sg, patch_pos, dfvm_pos(sg))
    mut r = 0
}

fn dfvm_fn_lookup(sg: i64, name: string) (r: i64)
{
    let fns: i64 = 0
    let count: i64 = 0
    let i: i64 = 0
    mut r = 0 - 1
    if g_dfvm_fn_map != 0 && sg == g_dfvm && __mem_load(sg + 80) < 49152 {
        mut r = eg_mget(g_dfvm_fn_map, str_hash(name))
    } else {
        mut fns = __mem_load(sg + 72)
        mut count = __mem_load(sg + 80)
        mut i = 0
        while i < count {
            if my_str_eq(__mem_load(fns + i * 16), name) == 1 {
                mut r = i
                mut i = count
            }
            mut i = i + 1
        }
    }
}

fn dfvm_fn_add(sg: i64, name: string) (r: i64)
{
    let fns: i64 = 0
    let count: i64 = 0
    let sp: i64 = 0
    let nc: i64 = 0
    mut fns = __mem_load(sg + 72)
    mut count = __mem_load(sg + 80)
    if count >= 65536 {
        mut r = compile_error("too many functions for DFVM output (limit 65536)", 0)
        mut count = 65535
    }
    mut nc = count + 1
    __mem_store(fns + count * 16, name)
    // the first function of a name is the one dfvm_fn_lookup finds
    if g_dfvm_fn_map != 0 && sg == g_dfvm && count < 49152 {
        if eg_mget(g_dfvm_fn_map, str_hash(name)) < 0 { mut sp = eg_mput(g_dfvm_fn_map, str_hash(name), count) }
    }
    mut sp = dfvm_pos(sg)
    __mem_store(sg + 80, nc)
    __mem_store(fns + count * 16 + 8, sp)
    mut r = count
}

// === DFVM assembly text ===
// Unless it is asked for bytecode (--dfvm), the emitter below writes DFVM
// assembly text: one instruction per line, with names where the bytecode has
// slot numbers and code offsets.  dfvm/ASSEMBLY.md describes the text, and
// the DFVM assembler (selfhost/dfvm_as.al) turns it into machine code or
// into the same bytecode.
// Every instruction goes through one of the dfvm_ins* functions, so the two
// outputs cannot drift apart.

// Append one byte to the text.
fn da_ch(c: i64) (r: i64)
{
    let nbuf: i64 = 0
    let i: i64 = 0
    if g_da_pos >= g_da_cap {
        mut g_da_cap = g_da_cap * 2
        mut nbuf = malloc(g_da_cap)
        mut i = 0
        while i < g_da_pos {
            __byte_store(nbuf, i, __byte_load(g_da_buf, i))
            mut i = i + 1
        }
        mut g_da_buf = nbuf
    }
    __byte_store(g_da_buf, g_da_pos, c)
    mut g_da_pos = g_da_pos + 1
    mut r = 0
}

// Append a NUL-terminated string.
fn da_str(s: string) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    mut i = 0
    mut c = __byte_load(s, 0)
    while c != 0 {
        mut r = da_ch(c)
        mut i = i + 1
        mut c = __byte_load(s, i)
    }
    mut r = 0
}

// Append the decimal digits of n, which must not be positive.  Working on
// the negative side keeps the most negative 64-bit value printable.
fn da_neg_digits(n: i64) (r: i64)
{
    let q: i64 = 0
    let d: i64 = 0
    mut q = n / 10
    mut d = q * 10 - n
    if q != 0 {
        mut r = da_neg_digits(q)
    }
    mut r = da_ch(48 + d)
    mut r = 0
}

// Append a signed decimal number.
fn da_int(v: i64) (r: i64)
{
    if v < 0 {
        mut r = da_ch(45)
        mut r = da_neg_digits(v)
    } else {
        mut r = da_neg_digits(0 - v)
    }
    mut r = 0
}

fn da_hex_digit(d: i64) (r: i64)
{
    if d < 10 {
        mut r = da_ch(48 + d)
    } else {
        mut r = da_ch(87 + d)
    }
    mut r = 0
}

// Append s as a quoted string.  Escapes: \" \\ \n \t \r, and \xHH for any
// other byte outside the printable ASCII range.
fn da_quoted(s: string) (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let plain: i64 = 0
    let esc: i64 = 0
    mut r = da_ch(34)
    mut i = 0
    mut c = __byte_load(s, 0)
    while c != 0 {
        mut plain = 1
        if c == 34 { mut plain = 0 }
        if c == 92 { mut plain = 0 }
        if c < 32 { mut plain = 0 }
        if c > 126 { mut plain = 0 }
        if plain == 1 {
            mut r = da_ch(c)
        } else {
            mut r = da_ch(92)
            mut esc = 0
            if c == 34 { mut esc = 34 }
            if c == 92 { mut esc = 92 }
            if c == 10 { mut esc = 110 }
            if c == 9 { mut esc = 116 }
            if c == 13 { mut esc = 114 }
            if esc != 0 {
                mut r = da_ch(esc)
            } else {
                mut r = da_ch(120)
                mut r = da_hex_digit((c >> 4) & 15)
                mut r = da_hex_digit(c & 15)
            }
        }
        mut i = i + 1
        mut c = __byte_load(s, i)
    }
    mut r = da_ch(34)
    mut r = 0
}

// The assembly name of an instruction.
fn dfvm_mnemonic(op: i64) (r: string)
{
    mut r = "?"
    if op == 4 { mut r = "push_null" }
    if op == 16 { mut r = "i64.add" }
    if op == 17 { mut r = "i64.sub" }
    if op == 18 { mut r = "i64.mul" }
    if op == 19 { mut r = "i64.div" }
    if op == 20 { mut r = "i64.rem" }
    if op == 25 { mut r = "i64.neg" }
    if op == 26 { mut r = "i64.div_u" }
    if op == 27 { mut r = "i64.rem_u" }
    if op == 32 { mut r = "i64.eq" }
    if op == 33 { mut r = "i64.ne" }
    if op == 34 { mut r = "i64.lt" }
    if op == 35 { mut r = "i64.le" }
    if op == 36 { mut r = "i64.gt" }
    if op == 37 { mut r = "i64.ge" }
    if op == 38 { mut r = "i64.lt_u" }
    if op == 39 { mut r = "i64.le_u" }
    if op == 48 { mut r = "i64.and" }
    if op == 49 { mut r = "i64.or" }
    if op == 50 { mut r = "i64.xor" }
    if op == 51 { mut r = "i64.eqz" }
    if op == 52 { mut r = "i64.shl" }
    if op == 53 { mut r = "i64.shr" }
    if op == 54 { mut r = "i64.shr_u" }
    if op == 64 { mut r = "push_local" }
    if op == 65 { mut r = "pop_local" }
    if op == 66 { mut r = "push_global" }
    if op == 67 { mut r = "pop_global" }
    if op == 68 { mut r = "pop" }
    if op == 80 { mut r = "br" }
    if op == 81 { mut r = "br_if" }
    if op == 82 { mut r = "br_ifz" }
    if op == 84 { mut r = "ret" }
    if op == 85 { mut r = "ret2" }
    if op == 86 { mut r = "push_ret2" }
    if op == 87 { mut r = "retn" }
    if op == 88 { mut r = "push_retn" }
    if op == 144 { mut r = "yield" }
    if op == 145 { mut r = "coro_ret" }
    if op == 255 { mut r = "halt" }
}

// === Builtins ===
//
// The builtins that DFVM assembly has (call_builtin; dfvm/ASSEMBLY.md),
// in one table that bi_init fills, one line for each:
//
//   bi(N, NAME, ARGS, TYPE)   builtin N, called as NAME in alang; in DFVM
//                             assembly it is NAME without the "__" in
//                             front
//   bi_asm(N, NAME, ARGS, TYPE)
//                             builtin N, which is NAME in DFVM assembly;
//                             an alang program calls it by the names that
//                             bi_also gives it, or not at all (the
//                             compiler writes it itself)
//   bi_also(N, NAME)          NAME is one more alang name of builtin N
//
// ARGS is the number of arguments that a call must have, or -1 when it is
// not checked (the builtins below 37).  TYPE is the type of the result:
// 0 a whole number, 1 a float (f64), 2 an f32.  A builtin with no line
// here is written as its number.
//
// Only whole names are compared: a name that starts with "__" and is in
// no line of the table is an error (dfvm_call_other).

let g_bi_names: i64 = 0     // by entry: an alang name
let g_bi_ids: i64 = 0       // by entry: the number of its builtin
let g_bi_count: i64 = 0
let g_bi_asm: i64 = 0       // by number: the name in DFVM assembly, or 0
let g_bi_args: i64 = 0      // by number: ARGS
let g_bi_type: i64 = 0      // by number: TYPE
let g_bi_fplace: i64 = 0    // by number: see bi_float_place

// A builtin that DFVM assembly calls name (no alang name).
fn bi_asm(id: i64, name: string, args: i64, ty: i64) (r: i64)
{
    __mem_store(g_bi_asm + id * 8, name)
    __mem_store(g_bi_args + id * 8, args)
    __mem_store(g_bi_type + id * 8, ty)
    mut r = 0
}

// One more alang name of builtin id.
fn bi_also(id: i64, name: string) (r: i64)
{
    __mem_store(g_bi_names + g_bi_count * 8, name)
    __mem_store(g_bi_ids + g_bi_count * 8, id)
    mut g_bi_count = g_bi_count + 1
    mut r = 0
}

// A builtin called name in alang and name without "__" in DFVM assembly.
fn bi(id: i64, name: string, args: i64, ty: i64) (r: i64)
{
    mut r = bi_asm(id, name + 2, args, ty)
    mut r = bi_also(id, name)
}

fn bi_init() (r: i64)
{
    mut g_bi_names = malloc(2048)
    mut g_bi_ids = malloc(2048)
    mut g_bi_asm = malloc(2048)
    mut g_bi_args = malloc(2048)
    mut g_bi_type = malloc(2048)
    mut g_bi_fplace = malloc(2048)
    mut g_bi_count = 0
    // Printing (print and println pick 1, 2, 4 or 5 by the type of their
    // argument: dfvm_call_other), the floats, coroutines, channels, the
    // scheduler, strings and memory.  3 is what the assembler cannot
    // translate.
    mut r = bi_asm(1, "println_i64", 0 - 1, 0)
    mut r = bi_asm(2, "print_i64", 0 - 1, 0)
    mut r = bi_asm(3, "unknown", 0 - 1, 0)
    mut r = bi_asm(4, "println_str", 0 - 1, 0)
    mut r = bi_also(4, "__print_str_ln")
    mut r = bi(5, "__print_str", 0 - 1, 0)
    mut r = bi(6, "__fadd", 0 - 1, 1)
    mut r = bi(7, "__fsub", 0 - 1, 1)
    mut r = bi(8, "__fmul", 0 - 1, 1)
    mut r = bi(9, "__fdiv", 0 - 1, 1)
    mut r = bi(10, "__f2i", 0 - 1, 0)
    mut r = bi(11, "__i2f", 0 - 1, 1)
    mut r = bi(12, "__fprint", 0 - 1, 0)
    mut r = bi_asm(13, "make_f64", 0 - 1, 0)
    mut r = bi(14, "__coro_create", 0 - 1, 0)
    mut r = bi(15, "__coro_resume", 0 - 1, 0)
    mut r = bi(16, "__coro_done", 0 - 1, 0)
    mut r = bi(17, "__chan_create", 0 - 1, 0)
    mut r = bi(18, "__chan_send", 0 - 1, 0)
    mut r = bi(19, "__chan_recv", 0 - 1, 0)
    mut r = bi(20, "__sched_create", 0 - 1, 0)
    mut r = bi(21, "__sched_spawn", 0 - 1, 0)
    mut r = bi(22, "__sched_run", 0 - 1, 0)
    mut r = bi(23, "__chan_send_b", 0 - 1, 0)
    mut r = bi(24, "__chan_recv_b", 0 - 1, 0)
    mut r = bi(25, "__str_fmt_int", 0 - 1, 0)
    mut r = bi(26, "__str_cat", 0 - 1, 0)
    mut r = bi(27, "__str_cmp", 0 - 1, 0)
    mut r = bi(28, "__str_len", 0 - 1, 0)
    mut r = bi(29, "__str_eq", 0 - 1, 0)
    mut r = bi(30, "__str_at", 0 - 1, 0)
    // alloc is memory of any size, from the heap up to 32768 bytes
    // (dfvm_rt.al, "The heap"); os_alloc is whole pages of the kernel,
    // and os_release gives them back
    mut r = bi_asm(31, "alloc", 0 - 1, 0)
    mut r = bi_also(31, "__malloc")
    mut r = bi(162, "__os_alloc", 1, 0)
    mut r = bi(163, "__os_release", 2, 0)
    // the arenas of region blocks (dfvm_rt.al): a new one, a piece of
    // one, all of one given back, a new string moved into one
    mut r = bi(164, "__arena_new", 0, 0)
    mut r = bi(165, "__arena_take", 2, 0)
    mut r = bi(166, "__arena_free", 1, 0)
    mut r = bi(167, "__arena_str", 2, 0)
    // what the runtime of DFVM machine code (dfvm_rt.al) builds
    // coroutines from; __coro_port(c) is the port of the last __yield_to
    // of c
    mut r = bi(32, "__coro_self", 0 - 1, 0)
    mut r = bi(33, "__coro_switch", 0 - 1, 0)
    mut r = bi(34, "__yield_to", 0 - 1, 0)
    mut r = bi(35, "__coro_port", 0 - 1, 0)
    // memory in the frame of the function
    mut r = bi(36, "__alloca", 0 - 1, 0)
    // From 37 on: memory given back to the kernel, prefetch, the region
    // and slab allocators and the floats of 4 and 2 bytes in memory.
    mut r = bi(37, "__release", 2, 0)
    mut r = bi(38, "__prefetch", 1, 0)
    mut r = bi(39, "__region_create", 1, 0)
    mut r = bi(40, "__region_alloc", 2, 0)
    mut r = bi(41, "__region_reset", 1, 0)
    mut r = bi(42, "__region_destroy", 1, 0)
    mut r = bi(43, "__slab_create", 3, 0)
    mut r = bi(44, "__slab_alloc", 1, 0)
    mut r = bi(45, "__slab_free", 2, 0)
    mut r = bi(46, "__slab_destroy", 1, 0)
    mut r = bi(47, "__mem_load_f32", 1, 1)
    mut r = bi(48, "__mem_store_f32", 2, 0)
    mut r = bi(49, "__mem_load_bf16", 1, 1)
    // From 50 on: the system calls by name and the numbers of the target.
    // The DFVM assembler knows how each system makes them
    // (selfhost/dfvm_as.al, "The systems"); this compiler knows their
    // names only, so the DFVM assembly of a program is the same for every
    // system.
    mut r = bi(50, "__os_read", 3, 0)
    mut r = bi(51, "__os_write", 3, 0)
    mut r = bi(52, "__os_open", 2, 0)
    mut r = bi(53, "__os_create", 2, 0)
    mut r = bi(54, "__os_close", 1, 0)
    mut r = bi_also(54, "__socket_close")
    mut r = bi(55, "__os_unlink", 1, 0)
    mut r = bi(56, "__os_exit", 1, 0)
    mut r = bi(57, "__os_mprotect", 3, 0)
    mut r = bi(58, "__os_seek", 3, 0)
    mut r = bi(59, "__socket_create", 3, 0)
    mut r = bi(60, "__socket_bind", 3, 0)
    mut r = bi(61, "__socket_listen", 2, 0)
    mut r = bi(62, "__socket_accept", 1, 0)
    mut r = bi(63, "__socket_connect", 3, 0)
    mut r = bi(64, "__socket_send", 4, 0)
    mut r = bi(65, "__socket_recv", 4, 0)
    mut r = bi(66, "__socket_setsockopt", 5, 0)
    mut r = bi(67, "__socket_getsockopt", 5, 0)
    mut r = bi(68, "__socket_inet", 0, 0)
    mut r = bi_asm(69, "os_poll", 3, 0)
    mut r = bi_also(69, "__poll")
    mut r = bi_asm(70, "os_set_nonblock", 1, 0)
    mut r = bi_also(70, "__fcntl_set_nonblock")
    mut r = bi(71, "__target_os", 0, 0)
    mut r = bi(72, "__target_cpu", 0, 0)
    mut r = bi(73, "__chan_len", 1, 0)
    mut r = bi(74, "__os_map_file", 2, 0)
    mut r = bi(75, "__clock_ns", 0, 0)
    mut r = bi(76, "__socket_pair", 4, 0)
    mut r = bi(77, "__socket_peername", 3, 0)
    mut r = bi(78, "__mem_grow", 1, 0)
    // 169 to 173, system calls by name as well: the time of day, random
    // bytes of the kernel, a file to the disk, the size of a file, what
    // the program has used; 174 to 176 are made of them in dfvm_rt.al:
    // nanoseconds since 1970, random bytes of any number, the most
    // memory the program has held
    mut r = bi(169, "__os_time", 1, 0)
    mut r = bi(170, "__os_entropy", 2, 0)
    mut r = bi(171, "__os_sync", 1, 0)
    mut r = bi(172, "__os_truncate", 2, 0)
    mut r = bi(173, "__os_rusage", 1, 0)
    mut r = bi(174, "__time_ns", 0, 0)
    mut r = bi(175, "__random", 2, 0)
    mut r = bi(176, "__mem_peak", 0, 0)
    // From 80 on: atomic memory, threads and the parallel loop
    // (dfvm/ASSEMBLY.md, "Threads and atomics").  __thread_start and
    // __rt_data are for the runtime of DFVM machine code (dfvm_rt.al).
    mut r = bi(80, "__atomic_load", 1, 0)
    mut r = bi(81, "__atomic_store", 2, 0)
    mut r = bi(82, "__atomic_add", 2, 0)
    mut r = bi(83, "__atomic_cas", 3, 0)
    mut r = bi(84, "__atomic_swap", 2, 0)
    mut r = bi(85, "__fence", 0, 0)
    mut r = bi(86, "__thread_spawn", 2, 0)
    mut r = bi(87, "__thread_wait", 2, 0)
    mut r = bi(88, "__thread_wake", 2, 0)
    mut r = bi(89, "__thread_yield", 0, 0)
    mut r = bi(90, "__cpu_count", 0, 0)
    mut r = bi(91, "__par_for", 3, 0)
    mut r = bi(92, "__par_workers", 0, 0)
    mut r = bi(93, "__par_set_workers", 1, 0)
    mut r = bi(94, "__chan_close", 1, 0)
    // 168: the memory of a channel given back (dfvm_rt.al, rt_chan_free)
    mut r = bi(168, "__chan_free", 1, 0)
    mut r = bi(95, "__chan_can_recv", 1, 0)
    mut r = bi(96, "__chan_wait_recv", 1, 0)
    mut r = bi(97, "__alloc_record", 1, 0)
    mut r = bi(98, "__thread_start", 1, 0)
    mut r = bi(99, "__rt_data", 0, 0)
    // From 100 on: the square root of a float and the vector kernels,
    // which are loops over floats in memory that the DFVM assembler
    // writes with the vector instructions of the processor
    // (dfvm/ASSEMBLY.md, "Vector kernels").
    mut r = bi(100, "__fsqrt", 1, 1)
    mut r = bi(101, "__vec_dot_f32", 3, 1)
    mut r = bi(102, "__vec_dot_bf16_f32", 3, 1)
    mut r = bi(103, "__vec_sum_f32", 2, 1)
    mut r = bi(104, "__vec_sumsq_f32", 2, 1)
    mut r = bi(105, "__vec_max_f32", 2, 1)
    mut r = bi(106, "__vec_argmax_f32", 2, 0)
    mut r = bi(107, "__vec_add_f32", 4, 0)
    mut r = bi(108, "__vec_sub_f32", 4, 0)
    mut r = bi(109, "__vec_mul_f32", 4, 0)
    mut r = bi(110, "__vec_scale_f32", 4, 0)
    mut r = bi(111, "__vec_axpy_f32", 4, 0)
    mut r = bi(112, "__vec_sqrt_f32", 3, 0)
    mut r = bi(113, "__vec_bf16_to_f32", 3, 0)
    mut r = bi(114, "__vec_fill_f32", 3, 0)
    mut r = bi(115, "__vec_matvec_bf16_f32", 5, 0)
    mut r = bi(116, "__vec_exp_f32", 3, 0)
    mut r = bi(117, "__vec_tanh_f32", 3, 0)
    mut r = bi(118, "__vec_gelu_tanh_f32", 3, 0)
    mut r = bi(119, "__vec_f32_to_q8", 3, 0)
    mut r = bi(120, "__vec_bf16_to_q8", 3, 0)
    mut r = bi(121, "__vec_matvec_q8", 5, 0)
    // 140: the workers of a scheduler; 141 to 144: rounding to f32, the
    // message of a failed check of a slice index, waiting for a
    // descriptor, a value from a channel if there is one
    mut r = bi(140, "__sched_set_workers", 2, 0)
    mut r = bi(141, "__f32_round", 1, 2)
    mut r = bi(142, "__bounds_fail", 4, 0)
    mut r = bi(143, "__io_wait", 2, 0)
    mut r = bi(144, "__chan_take", 1, 0)
    mut r = bi(160, "__chan_send_n", 3, 0)
    mut r = bi(161, "__chan_recv_n", 3, 0)
    // memory for one small thing (dfvm_rt.al, "The heap")
    mut r = bi(158, "__heap_alloc", 1, 0)
    mut r = bi(159, "__heap_free", 2, 0)
    // 145 and 146: a u64 to a float and back; 147: print and println of
    // a float or a u64, with what it is (dfvm_print_kind); 148 to 150:
    // the text of one as a string
    mut r = bi_asm(145, "u2f", 1, 1)
    mut r = bi_asm(146, "f2u", 1, 0)
    mut r = bi_asm(147, "print_num", 2, 0)
    mut r = bi(148, "__str_fmt_u64", 1, 0)
    mut r = bi(149, "__str_fmt_f64", 1, 0)
    mut r = bi(150, "__str_fmt_f32", 1, 0)
    // the comparisons of floats: 1 or 0
    mut r = bi_asm(151, "flt", 2, 0)
    mut r = bi_asm(152, "fle", 2, 0)
    mut r = bi_asm(153, "fgt", 2, 0)
    mut r = bi_asm(154, "fge", 2, 0)
    mut r = bi_asm(155, "feq", 2, 0)
    // no code: the bits of an f64, and the f64 with these bits
    mut r = bi(156, "__f64_bits", 1, 0)
    mut r = bi(157, "__f64_from_bits", 1, 1)
    // The argument that is one float and not an address or a count (see
    // bi_float_place)
    __mem_store(g_bi_fplace + 100 * 8, 1)
    __mem_store(g_bi_fplace + 110 * 8, 3)
    __mem_store(g_bi_fplace + 111 * 8, 2)
    __mem_store(g_bi_fplace + 114 * 8, 2)
    __mem_store(g_bi_fplace + 141 * 8, 1)
    __mem_store(g_bi_fplace + 149 * 8, 1)
    __mem_store(g_bi_fplace + 150 * 8, 1)
    __mem_store(g_bi_fplace + 156 * 8, 1)
    mut r = 0
}

// The number of the builtin that the alang name sname calls, or 3
// ("unknown") when it calls none.
fn dfvm_builtin_bid(sname: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 3
    while i < g_bi_count {
        if my_str_eq(__mem_load(g_bi_names + i * 8), sname) == 1 {
            mut r = __mem_load(g_bi_ids + i * 8)
            mut i = g_bi_count
        }
        mut i = i + 1
    }
}

// The name of builtin bid in DFVM assembly (the operand of call_builtin),
// or 0 when it has none and is written as its number.
fn dfvm_builtin_name(bid: i64) (r: i64)
{
    mut r = 0
    if bid > 0 {
        if bid < 256 { mut r = __mem_load(g_bi_asm + bid * 8) }
    }
}

// The type of the result of the builtin that the alang name sname calls:
// 0 a whole number, 1 a float, 2 an f32.
fn bi_type(sname: i64) (r: i64)
{
    mut r = __mem_load(g_bi_type + dfvm_builtin_bid(sname) * 8)
}

// The place of the argument of the builtin that the alang name sname
// calls that is one float and not an address or a count (1 for the first
// argument), or 0: the number whose root __fsqrt takes or that
// __f32_round rounds, the factor of __vec_scale_f32 and __vec_axpy_f32,
// the value of __vec_fill_f32.  A whole number given there becomes a
// float, as for the value of __mem_store_f32.
fn bi_float_place(sname: i64) (r: i64)
{
    mut r = __mem_load(g_bi_fplace + dfvm_builtin_bid(sname) * 8)
}

// === Instructions ===

// Start an instruction line: four spaces and the name.
fn da_ins_start(name: string) (r: i64)
{
    mut r = da_str("    ")
    mut r = da_str(name)
    mut r = 0
}

// An instruction without an operand.
fn dfvm_ins(op: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start(dfvm_mnemonic(op))
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, op)
    }
    mut r = 0
}

// retn N and push_retn K (bytecode 87 and 88 with one byte).
fn dfvm_ins_n(op: i64, n: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        if op == 87 { mut r = da_ins_start("retn ") } else { mut r = da_ins_start("push_retn ") }
        mut r = da_int(n)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, op)
        mut r = dfvm_byte(g_dfvm, n)
    }
    mut r = 0
}

// push_i64 V (bytecode CONST_I64)
fn dfvm_ins_i64(v: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start("push_i64 ")
        mut r = da_int(v)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 1)
        mut r = dfvm_i64(g_dfvm, v)
    }
    mut r = 0
}

// push_str "..." (bytecode CONST_STR with the offset in the string table)
fn dfvm_ins_str(s: string) (r: i64)
{
    let soff: i64 = 0
    if g_dfvm_text == 1 {
        mut r = da_ins_start("push_str ")
        mut r = da_quoted(s)
        mut r = da_ch(10)
    } else {
        mut soff = dfvm_str_add(s)
        mut r = dfvm_byte(g_dfvm, 3)
        mut r = dfvm_u32(g_dfvm, soff)
    }
    mut r = 0
}

// push_local/pop_local NAME and push_global/pop_global @NAME.  The
// bytecode has the slot number, the text has the name.
fn dfvm_ins_slot_raw(op: i64, slot: i64, name: string) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start(dfvm_mnemonic(op))
        mut r = da_ch(32)
        if op >= 66 {
            mut r = da_ch(64)
        }
        mut r = da_str(name)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, op)
        mut r = dfvm_u16(g_dfvm, slot)
    }
    mut r = 0
}

// The value of a slot or a global, or a store into it.  In a closure, a
// variable taken over from the function around it lives in the closure's
// record: it is loaded from there, and a store writes it there.  (The
// slot of that name only holds the value on its way into the record.)
fn dfvm_ins_slot(op: i64, slot: i64, name: string) (r: i64)
{
    let cap: i64 = 0
    mut cap = 0
    if g_dfvm_ncap > 0 {
        if op < 66 {
            mut cap = var_cap_lookup(name)
        }
    }
    if cap == 0 {
        mut r = dfvm_ins_slot_raw(op, slot, name)
    } else {
        if op == 65 {
            mut r = dfvm_ins_slot_raw(65, slot, name)
        }
        mut r = dfvm_ins_slot_raw(64, g_dfvm_env_off, "__dfvm_env")
        mut r = dfvm_ins_i64(cap)
        mut r = dfvm_ins(16)
        if op == 65 {
            mut r = dfvm_ins_slot_raw(64, slot, name)
            mut r = dfvm_ins_mem(1, 0)
        } else {
            mut r = dfvm_ins_mem(0, 0)
        }
    }
    mut r = 0
}

// The next 4 bytes of the bytecode are the code offset of function fnidx,
// for dfvm_fix_calls.
fn dfvm_fix_add(fnidx: i64) (r: i64)
{
    let n: i64 = 0
    mut n = g_dfvm_fix_count
    if n >= 65536 {
        mut r = compile_error("too many calls for DFVM bytecode (limit 65536)", 0)
    } else {
        __mem_store(g_dfvm_fix + n * 16, dfvm_pos(g_dfvm))
        __mem_store(g_dfvm_fix + n * 16 + 8, fnidx)
        mut g_dfvm_fix_count = n + 1
    }
    mut r = 0
}

// call @NAME NARGS.  In the bytecode the operand is the callee's code
// offset, which is only known once the callee has been emitted (it may be
// defined further down the file), so the place is remembered and filled
// in by dfvm_fix_calls.
fn dfvm_ins_call(fnidx: i64, nargs: i64) (r: i64)
{
    let fns: i64 = 0
    if g_dfvm_text == 1 {
        mut fns = __mem_load(g_dfvm + 72)
        mut r = da_ins_start("call @")
        mut r = da_str(__mem_load(fns + fnidx * 16))
        mut r = da_ch(32)
        mut r = da_int(nargs)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 96)
        mut r = dfvm_fix_add(fnidx)
        mut r = dfvm_u32(g_dfvm, dfvm_fn_offset(g_dfvm, fnidx))
        mut r = dfvm_byte(g_dfvm, nargs)
    }
    mut r = 0
}

// call @NAME N for a function that the program does not define: an error,
// unless it is declared with extern fn.  The assembler leaves such a call
// to the linker when it writes an object file, so a program can be made of
// several files that are compiled one by one.  Bytecode has no place for
// such a call.
//
// A function declared with extern fn is called with as many arguments as
// the declaration says, and its declaration goes into the assembly
// (dfvm_host_decls).
fn dfvm_ins_call_other_file(name: i64, nargs: i64) (r: i64)
{
    let nd: i64 = 0
    let np: i64 = 0
    mut nd = dfvm_ext_node(name)
    if nd > 0 {
        mut np = dfvm_fn_param_count(name)
        if np >= 0 {
            if np != nargs {
                mut r = compile_error("wrong number of arguments", name)
            }
        }
        if nd < g_ast_cap { __byte_store(g_ext_used, nd, 1) }
    } else {
        mut r = compile_error("unknown function", name)
    }
    if g_dfvm_text == 1 {
        mut r = da_ins_start("call @")
        mut r = da_str(name)
        mut r = da_ch(32)
        mut r = da_int(nargs)
        mut r = da_ch(10)
    } else {
        mut r = compile_error("undefined function", name)
    }
    mut r = 0
}

// Write the final code offset of the callee into every CALL.
fn dfvm_fix_calls() (r: i64)
{
    let i: i64 = 0
    let pos: i64 = 0
    let fnidx: i64 = 0
    mut i = 0
    while i < g_dfvm_fix_count {
        mut pos = __mem_load(g_dfvm_fix + i * 16)
        mut fnidx = __mem_load(g_dfvm_fix + i * 16 + 8)
        mut r = dfvm_patch_u32(g_dfvm, pos, dfvm_fn_offset(g_dfvm, fnidx))
        mut i = i + 1
    }
    mut r = 0
}

// call_builtin NAME NARGS
fn dfvm_ins_builtin(bid: i64, nargs: i64) (r: i64)
{
    let name: i64 = 0
    if g_dfvm_text == 1 {
        mut r = da_ins_start("call_builtin ")
        mut name = dfvm_builtin_name(bid)
        if name != 0 {
            mut r = da_str(name)
        } else {
            mut r = da_int(bid)
        }
        mut r = da_ch(32)
        mut r = da_int(nargs)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 97)
        mut r = dfvm_byte(g_dfvm, bid)
        mut r = dfvm_byte(g_dfvm, nargs)
    }
    mut r = 0
}

// call_ptr NARGS: call the function value below the arguments
fn dfvm_ins_callptr(nargs: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start("call_ptr ")
        mut r = da_int(nargs)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 98)
        mut r = dfvm_byte(g_dfvm, nargs)
    }
    mut r = 0
}

// i64.load, i64.load8_u, i64.store, i64.store8: memory at the address on
// the stack (a store takes the value on top and the address below it).
// ty is a type number of doc 15: 0 is i64, 10 is u8.  In the bytecode these
// are LOAD_PTR (70) and STORE_PTR (71) with the type and an offset that is
// added to the address; this compiler always writes the offset 0.
fn dfvm_ins_mem(store: i64, ty: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start(dfvm_mem_name(store, ty))
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 70 + store)
        mut r = dfvm_byte(g_dfvm, ty)
        mut r = dfvm_u32(g_dfvm, 0)
    }
    mut r = 0
}

// The name of the load (store 0) or store (store 1) of the type ty in
// memory: the type numbers of LOAD_PTR and STORE_PTR (0 i64, 4 i32, 5 i16,
// 6 i8, 8 u32, 9 u16, 10 u8, 11 f32, 12 bf16).  A store of i32 and u32 is
// the same, and so are those of i16 and u16 and of i8 and u8.
fn dfvm_mem_name(store: i64, ty: i64) (r: string)
{
    if store == 0 {
        mut r = "i64.load"
        if ty == 4 { mut r = "i64.load32_s" }
        if ty == 5 { mut r = "i64.load16_s" }
        if ty == 6 { mut r = "i64.load8_s" }
        if ty == 8 { mut r = "i64.load32_u" }
        if ty == 9 { mut r = "i64.load16_u" }
        if ty == 10 { mut r = "i64.load8_u" }
        if ty == 11 { mut r = "f32.load" }
        if ty == 12 { mut r = "bf16.load" }
    } else {
        mut r = "i64.store"
        if ty == 4 { mut r = "i64.store32" }
        if ty == 5 { mut r = "i64.store16" }
        if ty == 10 { mut r = "i64.store8" }
        if ty == 11 { mut r = "f32.store" }
        if ty == 12 { mut r = "bf16.store" }
    }
}

// syscall NARGS: a system call of the host.  The call number is on the
// stack below the arguments (bytecode SYSCALL_RAW, 99).
fn dfvm_ins_syscall(nargs: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start("syscall ")
        mut r = da_int(nargs)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 99)
        mut r = dfvm_byte(g_dfvm, nargs)
    }
    mut r = 0
}

// push_fn_name @NAME: a function named as a value.  Like push_fn it is
// the code offset of the function in bytecode, which dfvm_fix_calls fills
// in, and its address in machine code.  A name that is not a variable is
// written this way; dfvm_expr reports one that is not a function either.
fn dfvm_ins_fn_name(name: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start("push_fn_name @")
        mut r = da_str(name)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 1)
        mut r = dfvm_fn_lookup(g_dfvm, name)
        if r >= 0 { mut r = dfvm_fix_add(r) }
        mut r = dfvm_i64(g_dfvm, 0)
    }
    mut r = 0
}

// push_fn @NAME: the value of a function, for call_ptr.  In the bytecode
// that value is the function's code offset.
fn dfvm_ins_fn(name: i64, code_off: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start("push_fn @")
        mut r = da_str(name)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 1)
        mut r = dfvm_i64(g_dfvm, code_off)
    }
    mut r = 0
}

// Write the label "L<id>:" on its own line.
fn da_label_line(id: i64) (r: i64)
{
    mut r = da_ch(76)
    mut r = da_int(id)
    mut r = da_ch(58)
    mut r = da_ch(10)
    mut r = 0
}

// A branch to a place further down.  Returns a handle for dfvm_br_here:
// the label number in text, the position of the operand in bytecode.
fn dfvm_br_fwd(op: i64) (r: i64)
{
    let h: i64 = 0
    if g_dfvm_text == 1 {
        mut g_da_labels = g_da_labels + 1
        mut h = g_da_labels
        mut r = da_ins_start(dfvm_mnemonic(op))
        mut r = da_str(" L")
        mut r = da_int(h)
        mut r = da_ch(10)
    } else {
        mut h = dfvm_emit_br(g_dfvm, op)
    }
    mut r = h
}

// The branch made by dfvm_br_fwd lands here.
fn dfvm_br_here(h: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_label_line(h)
    } else {
        mut r = dfvm_patch_br(g_dfvm, h)
    }
    mut r = 0
}

// Mark the top of a loop.  Returns a handle for dfvm_br_back.
fn dfvm_loop_head() (r: i64)
{
    let h: i64 = 0
    if g_dfvm_text == 1 {
        mut g_da_labels = g_da_labels + 1
        mut h = g_da_labels
        mut r = da_label_line(h)
    } else {
        mut h = dfvm_pos(g_dfvm)
    }
    mut r = h
}

// A branch back to a place marked by dfvm_loop_head.
fn dfvm_br_back(op: i64, h: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start(dfvm_mnemonic(op))
        mut r = da_str(" L")
        mut r = da_int(h)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, op)
        mut r = dfvm_u32(g_dfvm, h)
    }
    mut r = 0
}

// === Functions, slots and globals in the output ===

// ".func @NAME" starts a function in the text.  (The bytecode records the
// function in its function table instead, see dfvm_fn_add.)
fn dfvm_func_begin(name: string) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_str(".func @")
        mut r = da_str(name)
        mut r = da_ch(10)
    }
    mut r = 0
}

// ".coro @NAME" starts a coroutine: in machine code it keeps what lives
// across a yield in a frame on the heap.  The bytecode is that of a
// function.
fn dfvm_coro_begin(name: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_str(".coro @")
        mut r = da_str(name)
        mut r = da_ch(10)
    }
    mut r = 0
}

fn dfvm_func_end() (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_str(".endfunc")
        mut r = da_ch(10)
    }
    mut r = 0
}

// "param NAME: i64", "ret NAME: i64" or "local NAME: i64": the next local
// slot of the function gets this name.  Every slot holds 64 bits.
fn dfvm_slot_decl(kind: string, name: string) (r: i64)
{
    mut r = dfvm_slot_decl_t(kind, name, 0)
}

// The same for a slot of type code c: "local NAME: f32x8" for a vector
// (a local of a kernel fn), else ": i64".
fn dfvm_slot_decl_t(kind: string, name: string, c: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start(kind)
        mut r = da_ch(32)
        mut r = da_str(name)
        if code_is_vec(c) == 1 {
            mut r = da_str(": ")
            mut r = da_str(vec_code_name(c))
        } else {
            mut r = da_str(": i64")
        }
        mut r = da_ch(10)
    }
    mut r = 0
}

// ".global @NAME: i64 = VALUE"
fn dfvm_global_decl(name: i64, value: i64) (r: i64)
{
    mut r = da_str(".global @")
    mut r = da_str(name)
    mut r = da_str(": i64 = ")
    mut r = da_int(value)
    mut r = da_ch(10)
    mut r = 0
}

// A new local of the function being written.  It is not a float until
// dfvm_let_stmt or dfvm_func_body says so (the table of types keeps what
// an earlier function left at the same place).
fn dfvm_var_add(name: string, off: i64) (r: i64)
{
    mut r = var_add(name, off)
    mut r = var_type_add(name, 0)
    mut r = 0
}

// === Types of expressions ===

// The type code of the result of the function name: that of its first
// result variable (type_code).  0 also for a name that no function or
// more than one function has.
fn dfvm_fn_result_type(name: i64) (r: i64)
{
    let nd: i64 = 0
    let p: i64 = 0
    let f: i64 = 0
    mut f = 0
    mut nd = dfvm_fn_node(name)
    if nd > 0 {
        mut p = __mem_load(g_ast_b + nd * 8)
        while p > 0 {
            if extract_name(p) > 0 {
                mut f = type_code(extract_type(p))
                mut p = 0
            } else {
                mut p = extract_next(p)
            }
        }
    }
    mut r = f
}

// The table of the functions of g_dfvm_funcs by name, for dfvm_fn_node
// (looking through the list for every call made the compiler a third
// slower).
fn dfvm_fn_table() (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    let n: i64 = 0
    let h: i64 = 0
    let nm: i64 = 0
    let done: i64 = 0
    mut n = 0
    mut list = g_dfvm_funcs
    while list > 0 {
        mut n = n + 1
        mut list = __mem_load(g_ast_b + list * 8)
    }
    mut g_fnt_size = 64
    while g_fnt_size < n * 2 {
        mut g_fnt_size = g_fnt_size * 2
    }
    mut g_fnt_key = malloc(g_fnt_size * 8)
    mut g_fnt_node = malloc(g_fnt_size * 8)
    mut h = 0
    while h < g_fnt_size {
        __mem_store(g_fnt_key + h * 8, 0)
        __mem_store(g_fnt_node + h * 8, 0)
        mut h = h + 1
    }
    mut list = g_dfvm_funcs
    while list > 0 {
        mut nd = __mem_load(g_ast_a + list * 8)
        if nd > 0 {
            mut nm = __mem_load(g_ast_val + nd * 8)
            mut h = str_hash_raw(nm) & (g_fnt_size - 1)
            mut done = 0
            while done == 0 {
                if __mem_load(g_fnt_key + h * 8) == 0 {
                    __mem_store(g_fnt_key + h * 8, nm)
                    __mem_store(g_fnt_node + h * 8, nd)
                    mut done = 1
                } else {
                    if my_str_eq(__mem_load(g_fnt_key + h * 8), nm) == 1 {
                        mut r = error_at(__mem_load(g_ast_line + nd * 8), "defined twice", nm)
                        __mem_store(g_fnt_node + h * 8, 0)
                        mut done = 1
                    } else {
                        mut h = (h + 1) & (g_fnt_size - 1)
                    }
                }
            }
        }
        mut list = __mem_load(g_ast_b + list * 8)
    }
    mut r = 0
}

// The type code of the variable called name: a local, a parameter or a
// result variable, or, when the function has no variable of that name, a
// global.
fn dfvm_name_type(name: i64) (r: i64)
{
    let f: i64 = 0
    if var_lookup(name) >= 0 {
        mut f = var_type_lookup(name)
    } else {
        mut f = glob_type(name)
    }
    mut r = f
}

// The type code of the value of the expression nd (type_code): a float
// literal is 3; a variable has the type it was declared with or started
// with (dfvm_name_type); + - * / take the type of their sides
// (dfvm_join); the negative has the type of its operand; a call has the
// type of the function's result, that of a builtin is in its line of
// bi_init.
fn dfvm_type(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let f: i64 = 0
    mut f = 0
    if nd > 0 { mut k = ty_at(nd) }
    if k >= 0 && nd > 0 {
        // found before ("Names and types")
        mut f = type_code(k)
    } else {
    if nd > 0 {
        // a node that the code generator has made
        mut k = ast_field(nd, g_ast_kind)
        mut v = ast_field(nd, g_ast_val)
        if k == 26 {
            mut f = 3
        }
        if k == 3 {
            mut f = dfvm_name_type(v)
        }
        if k == 5 {
            if dfvm_float_op(v) > 0 {
                mut f = dfvm_join(dfvm_type(ast_field(nd, g_ast_a)), dfvm_type(ast_field(nd, g_ast_b)))
            }
            if v == 94 && g_dfvm_kern == 1 {
                // a ^ b of vectors
                mut f = dfvm_join(dfvm_type(ast_field(nd, g_ast_a)), dfvm_type(ast_field(nd, g_ast_b)))
                if code_is_vec(f) == 0 { mut f = 0 }
            }
        }
        if k == 4 {
            mut f = dfvm_ktype(v, ast_field(nd, g_ast_a))
        }
        if f < 0 {
            mut f = 0
            if __byte_load(v, 0) == 95 {
                if __byte_load(v, 1) == 95 {
                    mut f = bi_type(v)
                    if my_str_eq(v, "__call_fn") == 1 {
                        mut f = dfvm_value_fret(dfvm_arg_node(ast_field(nd, g_ast_a), 0))
                    }
                }
            } else {
                mut f = dfvm_fn_result_type(v)
                if f == 0 {
                    if dfvm_fn_lookup(g_dfvm, v) < 0 {
                        mut f = var_fret_lookup(v)
                    }
                }
            }
        }
        if k == 6 {
            if v == 45 {
                mut f = dfvm_type(ast_field(nd, g_ast_a))
            }
        }
        // s[i] of a slice: the type of its elements as a value
        if k == 8 {
            mut f = dfvm_type(ast_field(nd, g_ast_a))
            if code_is_slice(f) == 1 {
                mut f = slice_elem_code(f)
            } else {
                mut f = 0
            }
        }
        // make([T], n) and view([T], a, n) have the type they name, a
        // part s[a..b] that of s
        if k == 29 { mut f = v }
        if k == 30 { mut f = v }
        if k == 44 { mut f = v }
        if k == 31 { mut f = dfvm_type(ast_field(nd, g_ast_a)) }
        if k == 33 { mut f = type_code(v) }
    }
    }
    mut r = f
}

// The type of + - * / with sides of the types ta and tb: 0 when neither
// side is a float; an f64 when one side is; else an f32 when one side is;
// else 3 (float literals and whole numbers).
fn dfvm_join(ta: i64, tb: i64) (r: i64)
{
    mut r = 0
    if code_is_float(ta) + code_is_float(tb) > 0 {
        mut r = 3
        if ta == 2 { mut r = 2 }
        if tb == 2 { mut r = 2 }
        if ta == 1 { mut r = 1 }
        if tb == 1 { mut r = 1 }
    }
    // a vector and a number: the vector (every lane gets the number)
    if code_is_vec(ta) == 1 { mut r = ta }
    if code_is_vec(tb) == 1 { mut r = tb }
}

// 1 when the expression nd is a float of any type.
fn dfvm_is_float(nd: i64) (r: i64)
{
    mut r = code_is_float(dfvm_type(nd))
}

// 1 when the expression nd is a variable that holds a closure with a
// float result (for `__call_fn(f, ...)`).
fn dfvm_value_fret(nd: i64) (r: i64)
{
    mut r = 0
    if nd > 0 {
        if ast_field(nd, g_ast_kind) == 3 {
            mut r = var_fret_lookup(ast_field(nd, g_ast_val))
        }
    }
}

// The value of the expression value lies on the stack and goes into a
// variable of the type code dst (type_code).  When one of the two is a
// float and the other is not, the value is converted, as the bootstrap
// compiler does on an assignment and on a let with a type: a whole number
// becomes the float of that number (i2f), a float loses what is behind
// the point (f2i).  A value that goes into an f32 is rounded to f32.
fn dfvm_conv(dst: i64, value: i64) (r: i64)
{
    mut r = dfvm_conv_code(dst, dfvm_u2f(dst, value, dfvm_type(value)))
}

// The value of the expression nd, of type code t, lies on the stack and
// goes into a place of type code dst.  A u64 that becomes a float is
// converted here, as a number without a sign.  Returns the type code of
// the value then.
fn dfvm_u2f(dst: i64, nd: i64, t: i64) (r: i64)
{
    mut r = t
    if (dst == 1 || dst == 2) && t == 0 {
        if ty_at(nd) == TY_U64 {
            if g_dfvm_kern == 1 {
                mut r = error_at(ast_line(nd), "a kernel fn does not convert a u64 to a float (i64(x) is a number that it can convert)", 0)
            }
            mut r = dfvm_ins_builtin(145, 1)
            mut r = 1
        }
    }
}

// The conversion of a value of type code t on the stack to type code dst.
fn dfvm_conv_code(dst: i64, t: i64) (r: i64)
{
    if dst == 0 {
        if code_is_float(t) == 1 {
            mut r = dfvm_ins_builtin(10, 1)
        }
    }
    if dst == 1 {
        if t == 0 {
            mut r = dfvm_ins_builtin(11, 1)
        }
    }
    if dst == 2 {
        if t == 0 {
            mut r = dfvm_ins_builtin(11, 1)
        }
        if t != 2 {
            mut r = dfvm_ins_builtin(141, 1)
        }
    }
    mut r = 0
}

// The value of the expression nd, converted to the type code want as
// dfvm_conv does.  A float literal (or + - * / of literals and whole
// numbers) where an f32 is wanted is computed as an f32: the literal is
// the f32 nearest to it, found by the lexer (the second float of the
// node), not the f64 rounded again.  want -1: no conversion.
fn dfvm_expr_to(nd: i64, want: i64) (r: i64)
{
    let st: i64 = 0
    mut st = 0
    if g_dfvm_kern == 1 {
        mut st = dfvm_vpre_begin(nd)
    }
    mut r = dfvm_expr_to_s(nd, want)
    mut r = dfvm_vpre_end(st)
    mut r = 0
}

fn dfvm_expr_to_s(nd: i64, want: i64) (r: i64)
{
    let sw: i64 = 0
    let t: i64 = 0
    let k: i64 = 0
    let done: i64 = 0
    mut sw = want
    mut t = dfvm_type(nd)
    mut k = ast_field(nd, g_ast_kind)
    mut done = 0
    // a vector (in a kernel fn): a number goes into every lane
    if code_is_vec(sw) == 1 {
        mut r = dfvm_vtop(nd, sw)
        mut done = 1
        mut sw = 0 - 1
        mut t = 0
    }
    // a slice or a struct goes only where one is wanted, and that is
    // written by dfvm_wide_push
    if code_is_wide(t) + code_is_wide(sw) > 0 {
        if code_is_wide(t) == 1 {
            mut r = dfvm_wide_error(nd, t)
        } else {
            mut r = error_at(ast_line(nd), "expected a slice of type", slice_code_name(sw))
        }
        mut r = dfvm_ins_i64(0)
        mut done = 1
        mut t = 0
        mut sw = 0 - 1
    }
    if sw == 2 {
        if t == 3 {
            if k == 26 {
                if ast_field(nd, g_ast_a) == 0 - 1 {
                    mut r = error_at(ast_line(nd), "a float literal too large for an f32", 0)
                }
                mut r = dfvm_ins_i64(ast_field(nd, g_ast_a))
                mut done = 1
            }
            if k == 5 {
                mut done = dfvm_float_arith(ast_field(nd, g_ast_val), ast_field(nd, g_ast_a), ast_field(nd, g_ast_b), 2)
            }
            if k == 6 {
                mut r = dfvm_expr_to(ast_field(nd, g_ast_a), 2)
                mut r = dfvm_fneg()
                mut done = 1
            }
            if done == 1 {
                mut t = 2
            }
        }
    }
    if done == 0 {
        mut r = dfvm_expr(nd)
        // alone, a literal float is an f64
        if t == 3 { mut t = 1 }
        mut t = dfvm_u2f(sw, nd, t)
    }
    if sw >= 0 {
        mut r = dfvm_conv_code(sw, t)
    }
    mut r = 0
}

// The negative of the float on the stack: its other sign.
fn dfvm_fneg() (r: i64)
{
    mut r = dfvm_ins_i64(1 << 63)
    mut r = dfvm_ins(50)
}

// The float builtin for the operator op (+ - * /), 0 for any other
// operator.
fn dfvm_float_op(op: i64) (r: i64)
{
    mut r = 0
    if op == 43 { mut r = 6 }
    if op == 45 { mut r = 7 }
    if op == 42 { mut r = 8 }
    if op == 47 { mut r = 9 }
}

// The builtin for the float comparison op (a != b is the opposite of
// a == b), 0 for any other operator.
fn dfvm_float_cmp(op: i64) (r: i64)
{
    mut r = 0
    if op == 60 { mut r = 151 }
    if op == 15485 { mut r = 152 }
    if op == 62 { mut r = 153 }
    if op == 15997 { mut r = 154 }
    if op == 15677 || op == 8645 { mut r = 155 }
}

// An operator with a float on one side at least: the float builtin for
// + - * / and for the comparisons.  Both sides are brought to the type of
// the operation (the
// join of their types, dfvm_join): a whole number becomes a float (i2f),
// an f32 next to an f64 is used as it is (its double is exact), a literal
// next to an f32 is an f32.  + - * / of f32 values are rounded to f32.
// Returns 0 without writing anything for the other operators and for
// integers.
fn dfvm_float_binop(op: i64, a: i64, b: i64) (r: i64)
{
    mut r = dfvm_float_arith(op, a, b, 0)
}

// dfvm_float_binop where a value of the type code want is wanted: + - * /
// of literals and whole numbers is an f32 operation when want is 2.
fn dfvm_float_arith(op: i64, a: i64, b: i64, want: i64) (r: i64)
{
    let done: i64 = 0
    let ot: i64 = 0
    mut done = 0
    if dfvm_float_op(op) + dfvm_float_cmp(op) > 0 {
        mut ot = dfvm_join(dfvm_type(a), dfvm_type(b))
        if ot == 3 {
            mut ot = 1
            if want == 2 {
                if dfvm_float_op(op) > 0 { mut ot = 2 }
            }
        }
        if ot > 0 {
            mut r = dfvm_expr_to(a, ot)
            mut r = dfvm_expr_to(b, ot)
            if dfvm_float_op(op) > 0 {
                mut r = dfvm_ins_builtin(dfvm_float_op(op), 2)
                if ot == 2 {
                    mut r = dfvm_ins_builtin(141, 1)
                }
            } else {
                mut r = dfvm_ins_builtin(dfvm_float_cmp(op), 2)
                if op == 8645 { mut r = dfvm_ins(51) }
            }
            mut done = 1
        }
    }
    mut r = done
}

// === Names and types ===
//
// After the whole program is read and before anything is written, this
// pass finds what every name means and the type of every expression, and
// checks the types that the program declares.  It leaves in the tree:
//   - the type of every expression in g_ast_ty (ty_at);
//   - a name of its own for a variable that could be taken for something
//     else by its name in the function: a global, a function, or a
//     variable of another block with another type (ck_slot);
//   - a node of kind 33 around a value that has to change on its way into
//     the place it goes to, such as an i64 into an i32 (ck_conv).
//
// A variable lives in the block that declares it, from its let to the end
// of the block.  The variables that can be seen are on a stack:
let g_sy_name: i64 = 0      // the name in the source (interned)
let g_sy_type: i64 = 0      // its type
let g_sy_slot: i64 = 0      // its name in the DFVM program
let g_sy_rgn: i64 = 0       // how many region blocks lie around its let
let g_sy_own: i64 = 0       // the depth of the region whose memory it
                            // surely points into, 0 for none (ck_rown)
let g_sy_n: i64 = 0
let g_sy_cap: i64 = 512
// The variables of blocks that have ended, for the message of a name that
// is used after its block.
let g_sy_old: i64 = 0
let g_sy_old_n: i64 = 0
// The names in use in the DFVM function being made, 16 bytes each: the
// name and what it holds (ck_class).
let g_ck_slots: i64 = 0
let g_ck_nslot: i64 = 0
let g_ck_slot0: i64 = 0     // the first one of this function
let g_ck_frame: i64 = 0     // the first variable of this function
let g_ck_block: i64 = 0     // the first variable of this block
let g_ck_fresh: i64 = 0     // numbers the new names of ck_slot
let g_ck_fns: i64 = 0       // by name: the node of a function, coroutine
let g_ck_taken: i64 = 0     // the nodes of the functions used as values
let g_ck_globs: i64 = 0     //   or extern fn; the number of a global; of
let g_ck_vars: i64 = 0      //   a variant of an enum
let g_ck_ret: i64 = 0       // the type of its one result, TY_NONE without
let g_ck_par: i64 = 0       // 1 while the parameters are declared
let g_ck_coro: i64 = 0      // 1 in a coroutine
let g_ck_rets: i64 = 0      // the results of the coroutine, its ports
let g_ck_kern: i64 = 0      // 1 in a kernel fn
let g_ck_main: i64 = 0      // 1 in main (not in a closure in it)
let g_ck_args: i64 = 0      // 1 when the program calls os_args()
let g_ck_res: i64 = 0       // its result variable, or -1
let g_ck_put: i64 = 0       // 1 once the function has set that variable
let g_ck_last: i64 = 0      // the last statement, whose value is the
                            // result when g_ck_put is 0
let g_ck_new: i64 = 0       // the name that the let being read declares
let g_ck_hoist: i64 = 0     // the type of the variable that the branches of
                            // an if or match around here give its first
                            // value, or -1; its name in the DFVM program
let g_ck_hslot: string = 0
let g_ck_cv: i64 = 0        // the value that ck_const found
let g_ck_rgn: i64 = 0       // how many region blocks lie around here
let g_ck_floor: i64 = 0     // how many lay around the closure being
                            // checked: what it gives may come from them
let g_ck_rfirst: i64 = 0    // the first node of the innermost region
let g_ck_rend: i64 = 0      // and its own node, behind the others
let g_ck_contract: i64 = 0  // 1 in a requires, 2 in an ensures, 3 in old(X)
let g_ck_ncall: i64 = 0     // by syntax node of a function: its calls
let g_ck_ncall_cap: i64 = 0

// The type of the expression nd, -1 when this pass has not seen it.
fn ty_at(nd: i64) (r: i64)
{
    mut r = __mem_load(g_ast_ty + nd * 8) - 1
}

fn ck_set(nd: i64, t: i64) (r: i64)
{
    __mem_store(g_ast_ty + nd * 8, t + 1)
    mut r = nd
}

// Stores v in a field of the node nd.  The value comes first: making it
// can add nodes, which moves the tables (ast_grow).
fn put_val(nd: i64, v: i64) (r: i64)
{
    __mem_store(g_ast_val + nd * 8, v)
    mut r = 0
}

fn put_name(nd: i64, name: string) (r: i64)
{
    __mem_store(g_ast_val + nd * 8, name)
    mut r = 0
}

fn put_a(nd: i64, v: i64) (r: i64)
{
    __mem_store(g_ast_a + nd * 8, v)
    mut r = 0
}

fn put_b(nd: i64, v: i64) (r: i64)
{
    __mem_store(g_ast_b + nd * 8, v)
    mut r = 0
}

fn put_c(nd: i64, v: i64) (r: i64)
{
    __mem_store(g_ast_c + nd * 8, v)
    mut r = 0
}

// "expected A, and this is B"
fn ck_mismatch(line: i64, want: i64, have: i64, name: i64) (r: i64)
{
    let s: string = 0
    mut s = str_join("expected ", ty_name(want))
    mut s = str_join(s, ", and this is ")
    mut s = str_join(s, ty_name(have))
    mut r = error_at(line, s, name)
}

// 1 for the types of whole numbers, i8 to u64, and for a number written
// in the source.
fn ty_is_int(t: i64) (r: i64)
{
    mut r = 0
    if t >= TY_I8 && t <= TY_U64 { mut r = 1 }
    if t == TY_INT { mut r = 1 }
}

// 1 for f32, f64 and a float written in the source.
fn ty_is_float(t: i64) (r: i64)
{
    mut r = 0
    if t == TY_F32 || t == TY_F64 || t == TY_FLOAT { mut r = 1 }
}

// 1 for a type whose values are addresses: string, *T, chan<T>, msg, ...
fn ty_is_addr(t: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    mut k = ty_kind(t)
    if t == TY_STR || t == TY_MSG || t == TY_FN { mut r = 1 }
    if k >= TYK_ENUM && k <= TYK_FN { mut r = 1 }
    // the words of a variant and its value
    if code_is_enum(t) == 1 { mut r = 0 }
}

// 1 for a type that nothing is checked against: not known, or a type
// parameter.
fn ty_is_any(t: i64) (r: i64)
{
    mut r = 0
    if t == TY_ANY { mut r = 1 }
    if ty_kind(t) == TYK_PARAM { mut r = 1 }
}

// The bits of a narrow whole number, 64 for every other type.
fn ty_bits(t: i64) (r: i64)
{
    mut r = 64
    if t == TY_I8 || t == TY_U8 { mut r = 8 }
    if t == TY_I16 || t == TY_U16 { mut r = 16 }
    if t == TY_I32 || t == TY_U32 { mut r = 32 }
}

fn ty_unsigned(t: i64) (r: i64)
{
    mut r = 0
    if t == TY_U8 || t == TY_U16 || t == TY_U32 || t == TY_U64 { mut r = 1 }
}

// The type of a variable whose first value has the type t: a value is an
// i64, a u64 or an f64 when the source writes a number, and a narrow
// whole number is a kind of place, not of value.
fn ty_of_value(t: i64) (r: i64)
{
    mut r = t
    if t == TY_INT || ty_bits(t) < 64 { mut r = TY_I64 }
    if t == TY_FLOAT { mut r = TY_F64 }
    if t == TY_NONE { mut r = TY_ANY }
}

// The value of nd when it is made of whole numbers of the source only:
// 1 with the value in g_ck_cv, else 0.
fn ck_const(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut r = 0
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    if k == 1 {
        mut g_ck_cv = v
        mut r = 1
    }
    if k == 6 {
        mut r = ck_const(ast_field(nd, g_ast_a))
        if v == 45 { mut g_ck_cv = 0 - g_ck_cv }
        if v == 126 { mut g_ck_cv = 0 - 1 - g_ck_cv }
        if v == 33 { mut r = 0 }
    }
    if k == 5 {
        mut r = ck_const(ast_field(nd, g_ast_a))
        mut a = g_ck_cv
        if r == 1 { mut r = ck_const(ast_field(nd, g_ast_b)) }
        mut b = g_ck_cv
        if r == 1 {
            mut r = 0
            if v == 43 { mut g_ck_cv = a + b mut r = 1 }
            if v == 45 { mut g_ck_cv = a - b mut r = 1 }
            if v == 42 { mut g_ck_cv = a * b mut r = 1 }
            if v == 38 { mut g_ck_cv = a & b mut r = 1 }
            if v == 124 { mut g_ck_cv = a | b mut r = 1 }
            if v == 94 { mut g_ck_cv = a ^ b mut r = 1 }
            if v == 15420 && b >= 0 && b < 64 { mut g_ck_cv = a << b mut r = 1 }
            if v == 15854 && b >= 0 && b < 64 { mut g_ck_cv = a >> b mut r = 1 }
            if v == 47 && b > 0 { mut g_ck_cv = a / b mut r = 1 }
            if v == 37 && b > 0 { mut g_ck_cv = a % b mut r = 1 }
        }
    }
}

// 1 when the whole number v fits in the type t.
fn ck_in_range(v: i64, t: i64) (r: i64)
{
    let n: i64 = 0
    mut n = ty_bits(t)
    mut r = 1
    if n < 64 {
        if ty_unsigned(t) == 1 {
            if v < 0 || v >= (1 << n) { mut r = 0 }
        } else {
            if v < 0 - (1 << (n - 1)) || v >= (1 << (n - 1)) { mut r = 0 }
        }
    }
}

// 1 when every value of the expression nd fits in the narrow type t, so
// that nothing has to be cut off.
fn ck_fits(nd: i64, t: i64) (r: i64)
{
    let f: i64 = 0
    let v: i64 = 0
    mut r = 0
    mut f = ty_at(nd)
    if f == TY_BOOL { mut r = 1 }
    if ty_fits(f, t) == 1 && ck_wraps(nd) == 0 { mut r = 1 }
    if r == 0 {
        if ck_const(nd) == 1 {
            mut r = ck_in_range(g_ck_cv, t)
        } else {
            if ast_field(nd, g_ast_kind) == 5 {
                mut v = ast_field(nd, g_ast_val)
                if v == 38 {
                    // x & 255
                    if ck_const(ast_field(nd, g_ast_b)) == 1 {
                        if g_ck_cv >= 0 { mut r = ck_in_range(g_ck_cv, t) }
                    }
                }
            }
            if ast_field(nd, g_ast_kind) == 4 {
                if my_str_eq(ast_field(nd, g_ast_val), "__byte_load") == 1 {
                    if ck_in_range(255, t) == 1 { mut r = 1 }
                }
            }
        }
    }
}

// The value e on its way into a place of type t (name names the place in
// a message, or is 0): e, or a new node of kind 33 that changes it.
fn ck_conv(e: i64, t: i64, name: i64) (r: i64)
{
    let f: i64 = 0
    let line: i64 = 0
    let ok: i64 = 0
    let cut: i64 = 0
    mut f = ty_at(e)
    mut line = ast_line(e)
    mut ok = 1
    if ty_is_any(t) == 0 && ty_is_any(f) == 0 && f != t && f != TY_NONE {
        mut ok = 0
        if ty_is_int(t) == 1 {
            if f == TY_INT {
                mut ok = 1
                if ck_const(e) == 1 {
                    if ck_in_range(g_ck_cv, t) == 0 {
                        mut r = error_at(line, str_join("this number does not fit in the type ", ty_name(t)), name)
                    }
                    if t == TY_U64 && g_ck_cv < 0 && ast_field(e, g_ast_kind) != 1 {
                        mut r = error_at(line, "a u64 is never negative", name)
                    }
                }
            } else {
                if ty_is_int(f) == 1 {
                    mut ok = 1
                    mut cut = 1
                }
            }
            // false is 0 and true is 1
            if f == TY_BOOL { mut ok = 1 }
            // the address of a function
            if t == TY_I64 && (ty_kind(f) == TYK_FN || f == TY_FN) { mut ok = 1 }
        }
        if ty_is_float(t) == 1 {
            if ty_is_int(f) == 1 || ty_is_float(f) == 1 { mut ok = 1 }
        }
        if ty_is_addr(t) == 1 {
            // an i64 may be an address; of the numbers written in the
            // source only 0 is one, the address of nothing
            if f == TY_I64 || f == TY_U64 { mut ok = 1 }
            if f == TY_INT {
                if ck_const(e) == 1 {
                    if g_ck_cv == 0 { mut ok = 1 }
                }
            }
            if ty_kind(t) == TYK_FN || t == TY_FN {
                if ty_kind(f) == TYK_FN || f == TY_FN { mut ok = 1 }
            }
        }
        // the code generator checks vectors, and one word for a slice
        if code_is_slice(t) + code_is_slice(f) == 1 || code_is_vec(t) + code_is_vec(f) > 0 {
            if code_is_struct(t) + code_is_struct(f) == 0 { mut ok = 1 }
        }
    } else {
        if f == TY_ANY { mut cut = 1 }
    }
    if ok == 0 { mut r = ck_mismatch(line, t, f, name) }
    mut r = e
    if cut == 1 && ty_bits(t) < 64 && g_ck_kern == 0 {
        if ck_fits(e, t) == 0 {
            // a wider type, or one of the other sign: the program says
            // that it wants the low bits (it got them without a word)
            if ty_is_int(f) == 1 && f != TY_INT && ty_fits(f, t) == 0 {
                mut r = error_at(line, str_join(str_join(str_join(str_join("a value of the type ", ty_name(f)), " may not fit in "), ty_name(t)), ": write TYPE(x) to keep its low bits, or give the place a wider type"), name)
            }
            mut r = ck_change(e, t)
        }
    }
    // arithmetic of the narrow type t, computed in 64 bits, wraps at its
    // width when it is stored
    if f == t && cut == 0 && ty_is_int(t) == 1 && ty_bits(t) < 64 && g_ck_kern == 0 {
        if ck_wraps(e) == 1 { mut r = ck_change(e, t) }
    }
}

// ck_conv for a value that leaves the function as one word whose type the
// code generator does not know (into a channel, a yield): a number on its
// way to a float is changed here.
fn ck_word(e: i64, t: i64, name: i64) (r: i64)
{
    mut r = ck_conv(e, t, name)
    if ty_is_float(t) == 1 && ty_at(r) != t {
        if ty_is_int(ty_at(r)) + ty_is_float(ty_at(r)) > 0 { mut r = ck_change(r, t) }
    }
}

// The same for a value that goes into a channel or to the one who resumed
// the coroutine: a slice or a struct goes as the address of a copy on the
// heap (node kind 39).
fn ck_item(e: i64, t: i64, name: i64) (r: i64)
{
    mut r = ck_word(e, t, name)
    if code_is_wide(t) == 1 {
        mut r = emit_node(39, 0, r, 0, 0)
        __mem_store(g_ast_line + r * 8, ast_line(e))
        mut r = ck_set(r, TY_I64)
    }
}

// The node that changes the value e to one of type t.
// 1 when every value of the type f is one of the type t of whole numbers:
// the same sign and no more bits, or no sign and fewer bits.
fn ty_fits(f: i64, t: i64) (r: i64)
{
    mut r = 0
    if ty_bits(f) < 64 && ty_is_int(f) == 1 && f != TY_INT {
        if ty_unsigned(f) == ty_unsigned(t) && ty_bits(f) <= ty_bits(t) { mut r = 1 }
        if ty_unsigned(f) == 1 && ty_bits(f) < ty_bits(t) { mut r = 1 }
    }
}

// 1 when the value of nd, of a narrow type, is computed in 64 bits and may
// leave the range of its type: + - * / << of it, and its negative.  It is
// cut when it is stored, so it wraps at the width of its type.
fn ck_wraps(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    mut r = 0
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    if k == 5 && (v == 43 || v == 45 || v == 42 || v == 47 || v == 15420) { mut r = 1 }
    if k == 6 && v == 45 { mut r = 1 }
    if k == 6 && v == 126 && ty_unsigned(ty_at(nd)) == 1 { mut r = 1 }
}

fn ck_change(e: i64, t: i64) (r: i64)
{
    mut r = emit_node(33, t, e, 0, 0)
    __mem_store(g_ast_line + r * 8, ast_line(e))
    mut r = ck_set(r, t)
}

// --- names ------------------------------------------------------------------

// What a name of a DFVM function holds: one word, a float, the two words
// of a slice, a vector, or the words of a struct.  Two variables share a
// name only when they hold the same.
fn ck_class(t: i64) (r: i64)
{
    mut r = type_code(t)
    if r == 3 { mut r = 1 }
}

// The variable of this name that can be seen here, -1 when there is none.
fn ck_find(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = -1
    mut i = g_sy_n - 1
    while i >= 0 {
        if __mem_load(g_sy_name + i * 8) == h {
            mut r = i
            mut i = 0
        }
        mut i = i - 1
    }
}

// The name that the variable name of type t has in the DFVM function.
fn ck_slot(name: i64, t: i64) (r: string)
{
    let i: i64 = 0
    let h: i64 = 0
    let c: i64 = 0
    let ok: i64 = 0
    mut h = str_hash(name)
    mut c = ck_class(t)
    mut ok = 1
    if eg_mget(g_ck_globs, h) >= 0 { mut ok = 0 }
    if eg_mget(g_ck_vars, h) >= 0 { mut ok = 0 }
    mut i = 0
    while i < g_sy_n {
        if __mem_load(g_sy_slot + i * 8) == h { mut ok = 0 }
        mut i = i + 1
    }
    mut i = g_ck_slot0
    while i < g_ck_nslot {
        if __mem_load(g_ck_slots + i * 16) == h {
            if __mem_load(g_ck_slots + i * 16 + 8) != c { mut ok = 0 }
        }
        mut i = i + 1
    }
    mut r = h
    if my_str_eq(name, "_") == 1 { mut ok = 1 }
    if ok == 0 {
        mut g_ck_fresh = g_ck_fresh + 1
        mut r = str_join(name, ".v")
        mut r = str_hash(str_join(r, int_text(g_ck_fresh)))
    }
    if g_ck_nslot < 65536 {
        __mem_store(g_ck_slots + g_ck_nslot * 16, r)
        __mem_store(g_ck_slots + g_ck_nslot * 16 + 8, c)
        mut g_ck_nslot = g_ck_nslot + 1
    }
}

// The digits of the number n, which is not negative.
fn int_text(n: i64) (r: string)
{
    let i: i64 = 0
    mut r = malloc(24)
    mut i = 22
    __byte_store(r, i, 48 + n % 10)
    mut n = n / 10
    while n > 0 {
        mut i = i - 1
        __byte_store(r, i, 48 + n % 10)
        mut n = n / 10
    }
    mut r = r + i
}

// Declares a variable (a parameter, a result, a let, ...).
fn ck_declare(name: i64, t: i64, line: i64) (r: i64)
{
    let s: i64 = 0
    // true and false are values, not names
    if bool_literal(name) >= 0 {
        mut r = error_at(line, "a variable needs a name that is not a word of the language (such as in or loop)", name)
    }
    mut s = ck_find(name)
    if s >= 0 && my_str_eq(name, "_") == 0 {
        if s >= g_ck_block {
            mut r = error_at(line, "there is a variable of this name in this block already (mut NAME = VALUE changes it)", name)
        } else {
            // a parameter of a closure may have the name of a variable
            // outside the closure
            if s >= g_ck_frame || g_ck_par == 0 {
                mut r = error_at(line, "there is a variable of this name around this block already (mut NAME = VALUE changes it)", name)
            }
        }
    }
    if g_sy_n >= g_sy_cap {
        mut g_sy_name = grow_table(g_sy_name, g_sy_cap * 8)
        mut g_sy_type = grow_table(g_sy_type, g_sy_cap * 8)
        mut g_sy_slot = grow_table(g_sy_slot, g_sy_cap * 8)
        mut g_sy_rgn = grow_table(g_sy_rgn, g_sy_cap * 8)
        mut g_sy_own = grow_table(g_sy_own, g_sy_cap * 8)
        mut g_sy_cap = g_sy_cap * 2
    }
    mut s = g_sy_n
    __mem_store(g_sy_name + s * 8, str_hash(name))
    __mem_store(g_sy_type + s * 8, t)
    __mem_store(g_sy_slot + s * 8, ck_slot(name, t))
    __mem_store(g_sy_rgn + s * 8, g_ck_rgn)
    __mem_store(g_sy_own + s * 8, 0)
    mut g_sy_n = g_sy_n + 1
    mut r = s
}

// The end of a block: the variables from number n on are gone.
fn ck_close(n: i64) (r: i64)
{
    while g_sy_n > n {
        mut g_sy_n = g_sy_n - 1
        if g_sy_old_n < 65536 {
            __mem_store(g_sy_old + g_sy_old_n * 8, __mem_load(g_sy_name + g_sy_n * 8))
            mut g_sy_old_n = g_sy_old_n + 1
        }
    }
    mut r = 0
}

// 1 when name is a variable of a block of this function that has ended.
fn ck_ended(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = 0
    while i < g_sy_old_n {
        if __mem_load(g_sy_old + i * 8) == h { mut r = 1 }
        mut i = i + 1
    }
}

// The type of the global number g.
fn ck_glob_type(g: i64) (r: i64)
{
    mut r = __mem_load(g_glob_ty + g * 8)
    if r == 0 {
        if __mem_load(g_glob_float + g * 8) == 1 { mut r = TY_F64 }
    }
}

// --- expressions ------------------------------------------------------------

// The expression nd whose value is used: a call must give one.
fn ck_value(nd: i64) (r: i64)
{
    mut r = nd
    if nd > 0 {
        mut r = ck_expr(nd)
        if ty_at(r) == TY_NONE {
            if ast_field(r, g_ast_kind) == 4 {
                mut r = error_at(ast_line(nd), "this call gives no value (the function declares no result)", ast_field(nd, g_ast_val))
            } else {
                if ast_field(r, g_ast_kind) == 43 {
                    mut r = error_at(ast_line(nd), "this ? gives no value: the variant Ok of its Result holds none", 0)
                } else {
                    mut r = error_at(ast_line(nd), "expected a value", 0)
                }
            }
            mut r = ck_set(nd, TY_ANY)
        }
    }
}

// The expression nd as a value of type t.
// [a, b, c] (node kind 44): where a type of slice is wanted (a let or a
// parameter of that type, ck_to), the elements are converted to its
// elements' type; else they have the type of the first one, an i64 when it
// is a whole number written as such and an f64 for such a float, and the
// others are converted to it as for a let of that type.  The type of the
// slice goes into val.
let g_ck_lit_elem: i64 = 0
fn ck_slice_lit(nd: i64) (r: i64)
{
    let w: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    mut t = TY_I64
    mut w = ast_field(nd, g_ast_a)
    if g_ck_lit_elem > 0 {
        mut t = g_ck_lit_elem
        mut g_ck_lit_elem = 0
    } else {
    if w > 0 {
        mut e = ck_value(ast_field(w, g_ast_a))
        mut t = ty_at(e)
        if t == TY_INT { mut t = TY_I64 }
        if t == TY_FLOAT { mut t = TY_F64 }
        mut e = ck_conv(e, t, 0)
        put_a(w, e)
        mut w = ast_field(w, g_ast_b)
    }
    }
    while w > 0 {
        mut e = ck_to(ast_field(w, g_ast_a), t, 0)
        put_a(w, e)
        mut w = ast_field(w, g_ast_b)
    }
    mut r = ty_slice(t)
    put_val(nd, r)
}

fn ck_to(nd: i64, t: i64, name: i64) (r: i64)
{
    mut r = nd
    if nd > 0 {
        // [a, b] where a slice of type t is wanted has its elements
        if ast_field(nd, g_ast_kind) == 44 && code_is_slice(t) == 1 && ty_at(nd) < 0 {
            mut g_ck_lit_elem = ty_of(t)
        }
        mut r = ck_value(nd)
        mut r = ck_conv(r, t, name)
    }
}

// Finds the type of the expression nd.  Returns nd, or the node that
// takes its place.
fn ck_expr(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let t: i64 = 0
    mut r = nd
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    mut a = ast_field(nd, g_ast_a)
    mut t = ty_at(nd)
    if t < 0 {
        mut t = TY_ANY
        if k == 1 {
            mut t = TY_INT
            if a == 1 { mut t = TY_BOOL }
        }
        if k == 2 { mut t = TY_STR }
        if k == 3 { mut t = ck_ident(nd) }
        if k == 4 {
            mut t = ck_call(nd)
            // (a conversion such as i64(x) is a call no longer)
            if g_ck_rgn > 0 && ast_field(nd, g_ast_kind) == 4 { mut r = ck_rsend(nd) }
        }
        if k == 5 { mut t = ck_binop(nd) }
        if k == 6 { mut t = ck_unop(nd) }
        if k == 7 { mut t = ck_field(nd) }
        if k == 8 { mut t = ck_index(nd) }
        if k == 34 { mut t = ck_deref(nd) }
        if k == 35 { mut t = ck_addr(nd) }
        if k == 36 { mut t = ty_make(TYK_PTR, v, str_join("*", ty_name(v))) }
        if k == 37 { mut t = ck_struct(nd) }
        if k == 38 {
            // __size_of(T) is a number from here on
            __mem_store(g_ast_kind + nd * 8, 1)
            put_val(nd, ty_size(v))
            mut t = TY_INT
        }
        if k == 25 { put_a(nd, ck_value(a)) }
        if k == 26 { mut t = TY_FLOAT }
        if k == 27 { mut t = ck_closure(nd) }
        if k == 29 {
            put_a(nd, ck_to(a, TY_I64, 0))
            mut t = v
        }
        if k == 44 { mut t = ck_slice_lit(nd) }
        if k == 30 {
            put_a(nd, ck_value(a))
            put_b(nd, ck_to(ast_field(nd, g_ast_b), TY_I64, 0))
            mut t = v
        }
        if k == 39 { mut t = TY_I64 }
        if k == 43 { mut t = ck_try(nd) }
        if k == 40 {
            // a value of the type v that came as one word
            put_a(nd, ck_value(a))
            mut t = v
        }
        if k == 31 {
            put_a(nd, ck_value(a))
            put_b(nd, ck_to(ast_field(nd, g_ast_b), TY_I64, 0))
            put_c(nd, ck_to(ast_field(nd, g_ast_c), TY_I64, 0))
            mut t = ty_at(ast_field(nd, g_ast_a))
            if code_is_slice(t) == 0 && ty_is_any(t) == 0 {
                mut r = error_at(ast_line(nd), "expected a slice, and this is", ty_name(t))
                mut t = TY_ANY
            }
        }
        if k == 9 {
            mut r = ck_stmt(nd)
            mut t = TY_NONE
        }
        mut r = ck_set(nd, t)
        if k == 40 {
            // nothing to do for one word
            if code_is_wide(v) == 0 { mut r = ast_field(nd, g_ast_a) }
        }
        if ast_field(nd, g_ast_kind) == 4 && g_ck_kern == 0 { mut r = ck_chan_call(nd, t) }
    }
}

// A call nd, which gives a value of the type t, when it sends or receives a
// slice or a struct: those go through a channel as the address of a copy
// on the heap, which the receiver gives back.  __chan_recv becomes the node
// 40 (the value at the address, which is free from then on), a send the
// node 41 (the copy is given back when the channel does not take it).
fn ck_chan_call(nd: i64, t: i64) (r: i64)
{
    let name: i64 = 0
    let args: i64 = 0
    mut r = nd
    mut name = ast_field(nd, g_ast_val)
    mut args = ast_field(nd, g_ast_a)
    if code_is_wide(t) == 1 && my_str_eq(name, "__chan_recv") + my_str_eq(name, "__chan_recv_b") > 0 {
        mut r = ck_set(nd, TY_I64)
        mut r = emit_node(40, t, nd, 0, 0)
        __mem_store(g_ast_line + r * 8, ast_line(nd))
        mut r = ck_set(r, t)
    }
    if args > 0 && my_str_eq(name, "__chan_send") + my_str_eq(name, "__chan_send_b") > 0 {
        mut args = ast_field(args, g_ast_b)
        if args > 0 {
            if ast_field(ast_field(args, g_ast_a), g_ast_kind) == 39 {
                mut r = emit_node(41, 0, nd, 0, 0)
                __mem_store(g_ast_line + r * 8, ast_line(nd))
                mut r = ck_set(r, TY_I64)
            }
        }
    }
}

// The name at line means nothing here.
fn ck_unknown(name: i64, line: i64, msg: string) (r: i64)
{
    let own: i64 = 0
    if g_ck_new != 0 && g_ck_frame > 0 { mut own = my_str_eq(g_ck_new, name) }
    if g_ck_contract == 1 {
        mut r = error_at(line, "a requires sees the parameters of its function and the globals, not this name", name)
    } else {
    if g_ck_contract == 2 {
        mut r = error_at(line, "an ensures sees the parameters and the results of its function, old(X) and the globals, not this name", name)
    } else {
    if g_ck_contract == 3 {
        mut r = error_at(line, "old(X) is a value of the start of the function: X sees its parameters and the globals, not this name", name)
    } else {
    if own == 1 {
        mut r = error_at(line, "a closure cannot use the variable it is stored in (the variable has no value yet when the closure is made)", name)
    } else {
        if ck_ended(name) == 1 {
            mut r = error_at(line, "this variable was declared in a block that has ended (declare it before the block)", name)
        } else {
            mut r = error_at(line, msg, name)
        }
    }
    }
    }
    }
}

// A name.  Returns its type.
fn ck_ident(nd: i64) (r: i64)
{
    let name: i64 = 0
    let s: i64 = 0
    let h: i64 = 0
    let g: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut h = str_hash(name)
    mut s = ck_find(name)
    mut r = TY_ANY
    if s >= 0 {
        put_name(nd, __mem_load(g_sy_slot + s * 8))
        mut r = __mem_load(g_sy_type + s * 8)
    } else {
        mut g = eg_mget(g_ck_vars, h)
        if g >= 0 {
            mut r = ty_enum(__mem_load(g_enum_of + g * 8))
        } else {
        mut g = eg_mget(g_ck_globs, h)
        if g >= 0 {
            mut r = ck_glob_type(g)
        } else {
        mut g = eg_mget(g_ck_fns, h)
        if g >= 0 {
            mut r = TY_FN
            if g > 0 {
                mut r = eg_mput(g_ck_taken, g, 1)
                mut r = ty_make(TYK_FN, g, "a function value")
            }
        } else {
            mut r = ck_unknown(name, ast_line(nd), "undefined variable or function")
            mut r = TY_ANY
        }
        }
        }
    }
}

fn ck_binop(nd: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let ta: i64 = 0
    let tb: i64 = 0
    let line: i64 = 0
    let fl: i64 = 0
    let cmp: i64 = 0
    mut line = ast_line(nd)
    mut v = ast_field(nd, g_ast_val)
    mut a = ck_value(ast_field(nd, g_ast_a))
    mut b = ck_value(ast_field(nd, g_ast_b))
    put_a(nd, a)
    put_b(nd, b)
    mut ta = ty_at(a)
    mut tb = ty_at(b)
    if v == 60 || v == 62 || v == 15677 || v == 8645 || v == 15485 || v == 15997 { mut cmp = 1 }
    mut r = TY_I64
    if v == 9798 || v == 31870 {
        mut r = ck_cond_type(a)
        mut r = ck_cond_type(b)
        mut r = TY_BOOL
    } else {
    if code_is_vec(ta) + code_is_vec(tb) > 0 {
        mut r = ta
        if code_is_vec(tb) == 1 { mut r = tb }
    } else {
    if ty_is_float(ta) + ty_is_float(tb) > 0 { mut fl = 1 }
    if cmp == 1 {
        mut r = ck_compare(line, v, a, b)
        mut r = TY_BOOL
    } else {
        if ty_is_any(ta) == 1 || ty_is_any(tb) == 1 {
            mut r = TY_ANY
            if fl == 1 { mut r = type_join(ta, tb) }
        } else {
        if fl == 1 {
            mut r = type_join(ta, tb)
            if v == 37 || v == 38 || v == 124 || v == 94 || v == 15420 || v == 15854 {
                mut r = error_at(line, "floats have + - * / and comparisons only", 0)
                mut r = TY_I64
            }
            if ty_is_int(ta) + ty_is_int(tb) + ty_is_float(ta) + ty_is_float(tb) < 2 {
                mut r = ck_mismatch(line, ta, tb, 0)
                mut r = TY_F64
            }
        } else {
        if ty_is_addr(ta) + ty_is_addr(tb) > 0 {
            if v != 43 && v != 45 {
                if ty_is_addr(ta) == 1 { mut r = ck_mismatch(line, TY_I64, ta, 0) } else { mut r = ck_mismatch(line, TY_I64, tb, 0) }
            } else {
                if v == 43 && ty_is_addr(ta) + ty_is_addr(tb) == 2 { mut r = ck_mismatch(line, TY_I64, tb, 0) }
            }
            mut r = TY_I64
        } else {
        if ta == TY_BOOL || tb == TY_BOOL {
            if ta == tb && (v == 38 || v == 124 || v == 94) {
                mut r = TY_BOOL
            } else {
                mut r = ck_mismatch(line, TY_I64, TY_BOOL, 0)
                mut r = TY_I64
            }
        } else {
        if code_is_wide(ta) + code_is_wide(tb) > 0 {
            if ta == tb {
                mut r = error_at(line, "an operator takes numbers, and these are values of the type", ty_name(ta))
            } else {
                mut r = ck_mismatch(line, ta, tb, 0)
            }
            mut r = TY_ANY
        } else {
            // whole numbers: i64, or u64 when one of them is; a type
            // narrower than 64 bits when both sides have it (or one is a
            // number of the source), and for << and >> when the left side
            // has it: the value is cut when it is stored (ck_fits)
            mut r = TY_I64
            if ta == TY_INT && tb == TY_INT { mut r = TY_INT }
            if v == 15420 || v == 15854 {
                if ty_bits(ta) < 64 && ty_is_int(ta) == 1 && ta != TY_INT { mut r = ta }
            } else {
                if ty_bits(ta) < 64 && ty_is_int(ta) == 1 && ta != TY_INT && (tb == ta || tb == TY_INT) { mut r = ta }
                if ty_bits(tb) < 64 && ty_is_int(tb) == 1 && tb != TY_INT && ta == TY_INT { mut r = tb }
            }
            if v == 15420 || v == 15854 {
                if ta == TY_U64 { mut r = TY_U64 }
            } else {
                if ta == TY_U64 || tb == TY_U64 {
                    if v == 47 || v == 37 { mut r = ck_mixed(line, a, b) }
                    mut r = TY_U64
                }
            }
        }
        }
        }
        }
        }
    }
    }
    }
}

// A u64 and a whole number that may be negative: / % and the comparisons
// have no meaning that is right for both.
fn ck_mixed(line: i64, a: i64, b: i64) (r: i64)
{
    let o: i64 = 0
    mut o = a
    if ty_at(a) == TY_U64 { mut o = b }
    if ty_at(a) != TY_U64 || ty_at(b) != TY_U64 {
        if ty_unsigned(ty_at(o)) == 0 {
            if ck_const(o) == 0 {
                mut r = ck_mismatch(line, TY_U64, ty_at(o), 0)
            } else {
                if g_ck_cv < 0 && ast_field(o, g_ast_kind) != 1 { mut r = ck_mismatch(line, TY_U64, ty_at(o), 0) }
            }
        }
    }
    mut r = 0
}

// The comparison v of a and b.
fn ck_compare(line: i64, v: i64, a: i64, b: i64) (r: i64)
{
    let ta: i64 = 0
    let tb: i64 = 0
    let eq: i64 = 0
    let t: i64 = 0
    let o: i64 = 0
    mut ta = ty_at(a)
    mut tb = ty_at(b)
    if v == 15677 || v == 8645 { mut eq = 1 }
    if ty_is_any(ta) == 0 && ty_is_any(tb) == 0 {
        if ty_is_addr(ta) + ty_is_addr(tb) > 0 {
            if ta == TY_STR && tb == TY_STR {
                if eq == 0 {
                    mut r = error_at(line, "two strings have == and != only; __str_cmp(a, b) gives their order", 0)
                }
            } else {
                mut t = ta
                mut o = b
                if ty_is_addr(ta) == 0 {
                    mut t = tb
                    mut o = a
                }
                if ty_kind(t) == TYK_ENUM {
                    mut r = error_at(line, "the value of an enum is taken apart by match, not compared", 0)
                } else {
                    if ty_at(o) == TY_INT {
                        if ck_const(o) == 0 || g_ck_cv != 0 { mut r = ck_mismatch(line, t, ty_at(o), 0) }
                    } else {
                        // a string and an i64: contents or addresses?
                        if ta != tb && (t == TY_STR || ty_at(o) != TY_I64) { mut r = ck_mismatch(line, ta, tb, 0) }
                    }
                }
            }
        } else {
            if ta == TY_BOOL || tb == TY_BOOL {
                if ta != tb { mut r = ck_mismatch(line, ta, tb, 0) }
            } else {
                if ty_is_int(ta) + ty_is_float(ta) == 0 || ty_is_int(tb) + ty_is_float(tb) == 0 {
                    if ty_kind(ta) == TYK_ENUM || ty_kind(tb) == TYK_ENUM {
                        mut r = error_at(line, "the value of an enum is taken apart by match, not compared", 0)
                    } else {
                    if ta == tb {
                        mut r = error_at(line, "values of this type are not compared as a whole; compare their fields or elements", ty_name(ta))
                    } else {
                        mut r = ck_mismatch(line, ta, tb, 0)
                    }
                    }
                } else {
                    if eq == 0 && (ta == TY_U64 || tb == TY_U64) { mut r = ck_mixed(line, a, b) }
                }
            }
        }
    }
    mut r = 0
}

// The type of an operation on two numbers, one of them a float.
fn type_join(ta: i64, tb: i64) (r: i64)
{
    mut r = TY_FLOAT
    if ta == TY_F32 || tb == TY_F32 { mut r = TY_F32 }
    if ta == TY_F64 || tb == TY_F64 { mut r = TY_F64 }
}

// A condition: a bool.
fn ck_cond_type(nd: i64) (r: i64)
{
    let t: i64 = 0
    mut t = ty_at(nd)
    if t != TY_BOOL && ty_is_any(t) == 0 {
        mut r = 0
        if ast_field(nd, g_ast_kind) == 6 { mut r = ast_field(nd, g_ast_val) }
        if r == 126 {
            mut r = error_at(ast_line(nd), "! of an integer is the bitwise not and cannot be a condition: compare with == 0, or declare the value as bool", 0)
        } else {
            mut r = ck_mismatch(ast_line(nd), TY_BOOL, t, 0)
        }
    }
    mut r = 0
}

fn ck_cond(nd: i64) (r: i64)
{
    let r2: i64 = 0
    mut r = ck_value(nd)
    mut r2 = ck_cond_type(r)
}

fn ck_unop(nd: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let t: i64 = 0
    let line: i64 = 0
    mut line = ast_line(nd)
    mut v = ast_field(nd, g_ast_val)
    mut a = ck_value(ast_field(nd, g_ast_a))
    put_a(nd, a)
    mut t = ty_at(a)
    mut r = t
    if ty_bits(t) < 64 { mut r = TY_I64 }
    if ty_is_any(t) == 0 && code_is_vec(t) == 0 {
        if v == 45 {
            if ty_is_int(t) + ty_is_float(t) == 0 {
                mut r = ck_mismatch(line, TY_I64, t, 0)
                mut r = TY_I64
            }
            if t == TY_U64 { mut r = error_at(line, "a u64 is never negative", 0) mut r = TY_U64 }
        } else {
            if t == TY_BOOL {
                put_val(nd, 33)
                mut r = TY_BOOL
            } else {
                if ty_is_int(t) == 0 {
                    mut r = ck_mismatch(line, TY_BOOL, t, 0)
                    mut r = TY_I64
                } else {
                    put_val(nd, 126)
                    mut r = t
                    if ty_bits(t) < 64 { mut r = TY_I64 }
                }
            }
        }
    }
}

// e? (node 43).  e is a Result: a value of the enum whose variants are
// Ok and Err and no others.  The names of variants differ in a program,
// so it has one such enum; a value whose type is not known (a type
// parameter) is taken for one of it.  When e is Err, the function around
// returns e as it is: its one result is that enum, and it is no
// coroutine, kernel fn or main.  The value of e? is what Ok holds,
// nothing when Ok holds none.  The number of the variant Err goes into
// the node for dfvm_try.
// 1 when t is the Result: an enum whose variants are Ok and Err and no
// others.
fn ck_is_result(t: i64) (r: i64)
{
    let en: i64 = 0
    let i: i64 = 0
    let h: i64 = 0
    let n: i64 = 0
    mut r = 0
    if ty_kind(t) == TYK_ENUM {
        mut en = ty_of(t)
        while i < g_enum_count {
            if __mem_load(g_enum_of + i * 8) == en {
                mut h = __mem_load(g_enum_name + i * 8)
                if h == str_hash("Ok") || h == str_hash("Err") { mut n = n + 1 } else { mut n = n + 100 }
            }
            mut i = i + 1
        }
        if n == 2 { mut r = 1 }
    }
}

fn ck_try(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let en: i64 = 0
    let i: i64 = 0
    let h: i64 = 0
    let ok: i64 = 0
    let err: i64 = 0
    let other: i64 = 0
    let line: i64 = 0
    let msg: string = 0
    let r2: i64 = 0
    mut line = ast_line(nd)
    mut a = ck_value(ast_field(nd, g_ast_a))
    put_a(nd, a)
    mut t = ty_at(a)
    mut ok = 0 - 1
    mut err = 0 - 1
    if ty_kind(t) == TYK_ENUM { mut en = ty_of(t) }
    if ty_is_any(t) == 1 { mut en = enum_of_variant("Err" + 0) }
    if en > 0 {
        while i < g_enum_count {
            if __mem_load(g_enum_of + i * 8) == en {
                mut h = __mem_load(g_enum_name + i * 8)
                if h == str_hash("Ok") {
                    mut ok = i
                } else {
                    if h == str_hash("Err") { mut err = i } else { mut other = 1 }
                }
            }
            mut i = i + 1
        }
    }
    mut r = TY_ANY
    if ok < 0 || err < 0 || other == 1 {
        if ok >= 0 && err >= 0 {
            mut r2 = error_at(line, "? takes a Result, whose enum has the variants Ok and Err and no others; this one has more", ty_name(ty_enum(en)))
        } else {
            if ty_is_any(t) == 1 {
                mut r2 = error_at(line, "? takes a Result, and no enum of this program has the variants Ok and Err", 0)
            } else {
                mut r2 = error_at(line, "? takes a Result, a value of an enum whose variants are Ok and Err; this is", ty_name(t))
            }
        }
    } else {
        if ty_is_any(t) == 1 && en_words(en) > 1 {
            // one word of no known type cannot be the words of the Result
            mut r2 = error_at(line, "? takes a value whose type is the Result; give it the type first (let v: Result = ...)", 0)
        }
        mut t = ty_enum(en)
        if g_ck_coro == 1 {
            mut r2 = error_at(line, "? returns from a function, and a coroutine yields its values: take the Result apart with match", 0)
        } else {
        if g_ck_kern == 1 {
            mut r2 = error_at(line, "a kernel fn has no ?", 0)
        } else {
        if g_ck_main == 1 {
            mut r2 = error_at(line, "? cannot return from main, whose result is the exit status: take the Result apart with match", 0)
        } else {
        if ty_kind(g_ck_ret) != TYK_ENUM || ty_of(g_ck_ret) != en {
            if g_ck_ret == TY_NONE {
                mut msg = str_join(str_join("? returns the Err as the result of the function, which declares none; give it the result (r: ", ty_name(t)), ")")
            } else {
                if g_ck_ret == TY_ANY {
                    mut msg = "? returns the Err as the one result of the function, and this function gives several"
                } else {
                    mut msg = str_join(str_join(str_join("? returns the Err as the result of the function, so its result is ", ty_name(t)), ", not "), ty_name(g_ck_ret))
                }
            }
            mut r2 = error_at(line, msg, 0)
        } else {
            mut r2 = ck_rcheck(a, g_ck_floor, line, "this value may be memory of the region around it, which goes back at the end of the region, so ? cannot return it from the function")
        }
        }
        }
        }
        put_val(nd, __mem_load(g_enum_tag + err * 8))
        mut r = TY_NONE
        if __mem_load(g_enum_has_arg + ok * 8) == 1 { mut r = __mem_load(g_enum_ty + ok * 8) }
    }
}

// The number of the field name of the struct number st in the tables of
// fields, -1 when there is none.
fn ck_sf(st: i64, name: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut i = __mem_load(g_st_first + st * 8)
    mut n = i + __mem_load(g_st_n + st * 8)
    mut r = -1
    while i < n {
        if __mem_load(g_sf_field + i * 8) == h { mut r = i }
        mut i = i + 1
    }
}

// x.f: the type of the field f of the struct x, or of the struct at the
// address x; s.len and s.ptr of a slice.
fn ck_field(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let name: i64 = 0
    let i: i64 = 0
    let st: i64 = 0
    let s: string = 0
    mut name = ast_field(nd, g_ast_val)
    mut a = ck_value(ast_field(nd, g_ast_a))
    put_a(nd, a)
    mut t = ty_at(a)
    mut r = TY_ANY
    mut st = t
    if ty_kind(t) == TYK_PTR { mut st = ty_of(t) }
    if code_is_slice(t) == 1 {
        mut r = TY_I64
        if my_str_eq(name, "len") + my_str_eq(name, "ptr") == 0 {
            mut r = error_at(ast_line(nd), "a slice has the fields len and ptr only", name)
            mut r = TY_ANY
        }
    } else {
        if ty_kind(st) == TYK_STRUCT {
            mut i = ck_sf(ty_of(st), name)
            if i < 0 {
                mut r = error_at(ast_line(nd), str_join(str_join("the struct ", ty_name(st)), " has no such field"), name)
                mut r = TY_ANY
            } else {
                mut r = __mem_load(g_sf_ty + i * 8)
            }
        } else {
            if ty_is_any(t) == 1 {
                if g_compile_errors == 0 {
                    mut r = error_at(ast_line(nd), "the type of this value is not known here, so it has no fields; declare it, as in x: NAME", name)
                }
            } else {
                mut s = str_join(str_join("a value of type ", ty_name(t)), " has no fields")
                if t == TY_I64 { mut s = str_join(s, " (the address of a struct NAME has the type *NAME)") }
                mut r = error_at(ast_line(nd), s, name)
            }
            mut r = TY_ANY
        }
    }
}

// a[i]: an element of a slice, the value i places behind the address a of
// a value (*T), or the word i of the memory at the address a, an i64.
fn ck_index(nd: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let t: i64 = 0
    mut a = ck_value(ast_field(nd, g_ast_a))
    mut b = ck_to(ast_field(nd, g_ast_b), TY_I64, 0)
    put_a(nd, a)
    put_b(nd, b)
    mut t = ty_at(a)
    mut r = TY_I64
    if code_is_slice(t) == 1 || ty_kind(t) == TYK_PTR {
        mut r = ty_of(t)
        if r == TY_BF16 { mut r = TY_F32 }
    } else {
        if t == TY_STR {
            mut r = error_at(ast_line(nd), "a string has no elements; __byte_load(s, i) gives a byte of it", 0)
        } else {
            // a[i] of an address: the word at a + i * 8
            if t != TY_I64 && ty_is_any(t) == 0 { mut r = error_at(ast_line(nd), "[] takes an element of a slice, or a word at an address (an i64)", 0) }
        }
        mut r = TY_I64
    }
}

// *p: the value at the address p.
fn ck_deref(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    mut a = ck_value(ast_field(nd, g_ast_a))
    put_a(nd, a)
    mut t = ty_at(a)
    mut r = TY_ANY
    if ty_kind(t) == TYK_PTR {
        mut r = ty_of(t)
        if r == TY_BF16 { mut r = TY_F32 }
    } else {
        mut r = error_at(ast_line(nd), "* gives the value at an address of the type *T, and this is", ty_name(t))
        mut r = TY_ANY
    }
}

// 1 when the place nd lies in memory, and not in a variable.
fn ck_in_memory(nd: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    mut r = 0
    mut k = ast_field(nd, g_ast_kind)
    mut a = ast_field(nd, g_ast_a)
    if k == 8 || k == 34 { mut r = 1 }
    if k == 7 {
        if ty_kind(ty_at(a)) == TYK_PTR {
            mut r = 1
        } else {
            if code_is_slice(ty_at(a)) == 0 { mut r = ck_in_memory(a) }
        }
    }
}

// &x: the address of the place x in memory.
fn ck_addr(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let k: i64 = 0
    mut a = ck_value(ast_field(nd, g_ast_a))
    put_a(nd, a)
    mut t = ty_at(a)
    mut k = ast_field(a, g_ast_kind)
    if ck_in_memory(a) == 0 {
        mut r = error_at(ast_line(nd), "& takes a place in memory: p.x, *p, s[i] (a variable has no address; make(T) makes a T in memory)", 0)
        mut t = TY_ANY
    } else {
        if k == 8 {
            // the elements as they lie there
            mut a = ty_at(ast_field(a, g_ast_a))
            if code_is_slice(a) == 1 { mut t = ty_of(a) }
        }
        if k == 7 && (ty_bits(t) < 64 || t == TY_F32) {
            mut r = error_at(ast_line(nd), "a field of this type takes a word of 8 bytes in its struct, so it has no address of the type", str_join("*", ty_name(t)))
            mut t = TY_ANY
        }
    }
    mut r = ty_make(TYK_PTR, t, str_join("*", ty_name(t)))
}

// The bytes that a value of the type t takes in memory, as an element of
// a slice and behind an address.
fn ty_size(t: i64) (r: i64)
{
    mut r = type_words(t) * 8
    if t >= TY_I8 && t <= TY_BF16 { mut r = slice_elem_size(16 + t) }
}

// The value NAME { FIELD: VALUE, ... } of a struct.  A field that is not
// named is 0.
fn ck_struct(nd: i64) (r: i64)
{
    let w: i64 = 0
    let q: i64 = 0
    let s: i64 = 0
    let f: i64 = 0
    let st: i64 = 0
    let i: i64 = 0
    let name: i64 = 0
    let t: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut r = TY_ANY
    mut st = -1
    while i < g_st_count {
        if __mem_load(g_st_name + i * 8) == name { mut st = i }
        mut i = i + 1
    }
    if st < 0 {
        mut r = error_at(ast_line(nd), "there is no struct of this name", name)
        mut r = TY_ANY
    } else {
        mut r = ty_make(TYK_STRUCT, st, name)
    }
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut s = ast_field(w, g_ast_a)
        mut f = ast_field(ast_field(s, g_ast_a), g_ast_val)
        mut t = TY_ANY
        if st >= 0 {
            mut i = ck_sf(st, f)
            if i < 0 {
                mut t = error_at(ast_line(s), str_join(str_join("the struct ", name), " has no such field"), f)
                mut t = TY_ANY
            } else {
                mut t = __mem_load(g_sf_ty + i * 8)
            }
        }
        mut q = ast_field(nd, g_ast_a)
        while q != w {
            if my_str_eq(ast_field(ast_field(ast_field(q, g_ast_a), g_ast_a), g_ast_val), f) == 1 {
                mut i = error_at(ast_line(s), "this field has a value already", f)
            }
            mut q = ast_field(q, g_ast_b)
        }
        put_b(s, ck_to(ast_field(s, g_ast_b), t, f))
        mut w = ast_field(w, g_ast_b)
    }
}

// --- closures and calls -----------------------------------------------------

// Declares the parameters or results of the list p.
fn ck_params(p: i64, line: i64) (r: i64)
{
    let name: i64 = 0
    let t: i64 = 0
    let s: i64 = 0
    mut g_ck_par = 1
    while p > 0 {
        mut name = extract_name(p)
        if name != 0 {
            mut t = extract_type(p)
            // the result of a coroutine is declared stream<T>
            if ty_kind(t) == TYK_STREAM && g_ck_coro == 1 { mut t = ty_of(t) }
            mut s = ck_declare(name, t, line)
            mut r = put_name(ast_field(p, g_ast_a), __mem_load(g_sy_slot + s * 8))
        }
        mut p = extract_next(p)
    }
    mut g_ck_par = 0
    mut r = 0
}

// The type of the one result of the list rets.
fn ck_ret_type(rets: i64) (r: i64)
{
    mut r = TY_NONE
    if rets > 0 {
        mut r = extract_type(rets)
        if ty_kind(r) == TYK_STREAM { mut r = ty_of(r) }
        if extract_next(rets) > 0 { mut r = TY_ANY }
    }
}

// The last statement of body when its value is the result named name.
fn ck_last_value(body: i64, rets: i64) (r: i64)
{
    let last: i64 = 0
    mut r = 0
    if rets > 0 && body > 0 {
        mut last = find_last_stmt(body)
        if extract_name(rets) != 0 && last > 0 && extract_next(rets) == 0 {
            if dfvm_value_stmt(ast_field(last, g_ast_kind)) == 1 { mut r = last }
        }
    }
}

fn ck_closure(nd: i64) (r: i64)
{
    let s_frame: i64 = 0
    let s_block: i64 = 0
    let s_slot0: i64 = 0
    let s_nslot: i64 = 0
    let rets: i64 = 0
    let s_ret: i64 = 0
    let s_coro: i64 = 0
    let s_last: i64 = 0
    let s_hoist: i64 = 0
    let s_hslot: string = 0
    let s_res: i64 = 0
    let s_put: i64 = 0
    let s_floor: i64 = 0
    let s_main: i64 = 0
    let base: i64 = 0
    let extra: i64 = 0
    let body: i64 = 0
    let q: i64 = 0
    let id: i64 = 0
    let s: i64 = 0
    let line: i64 = 0
    mut line = ast_line(nd)
    mut extra = ast_field(nd, g_ast_c)
    mut body = ast_field(nd, g_ast_b)
    // the variables it takes over, by the names they have here
    mut q = ast_field(extra, g_ast_b)
    while q > 0 {
        mut id = ast_field(q, g_ast_a)
        mut s = ck_find(ast_field(id, g_ast_val))
        if s >= 0 {
            put_name(id, __mem_load(g_sy_slot + s * 8))
        } else {
            put_name(id, "")
        }
        mut q = ast_field(q, g_ast_b)
    }
    mut s_frame = g_ck_frame
    mut s_block = g_ck_block
    mut s_slot0 = g_ck_slot0
    mut s_nslot = g_ck_nslot
    mut s_ret = g_ck_ret
    mut s_coro = g_ck_coro
    mut s_last = g_ck_last
    mut s_hoist = g_ck_hoist
    mut s_hslot = g_ck_hslot
    mut s_res = g_ck_res
    mut s_put = g_ck_put
    mut s_floor = g_ck_floor
    mut s_main = g_ck_main
    mut g_ck_main = 0
    mut g_ck_floor = g_ck_rgn
    mut base = g_sy_n
    mut g_ck_frame = g_sy_n
    mut g_ck_block = g_sy_n
    mut g_ck_slot0 = g_ck_nslot
    mut g_ck_coro = 0
    mut g_ck_hoist = -1
    mut rets = ast_field(extra, g_ast_a)
    mut g_ck_ret = ck_ret_type(rets)
    mut g_ck_last = 0
    mut g_ck_put = 0
    mut g_ck_res = -1
    mut r = ck_params(ast_field(nd, g_ast_a), line)
    mut s = g_sy_n
    mut r = ck_params(rets, line)
    if g_sy_n == s + 1 { mut g_ck_res = s }
    if ast_field(extra, g_ast_val) == 1 {
        mut g_ck_last = ck_last_value(body, rets)
        if body > 0 { put_b(nd, ck_stmt(body)) }
        // for dfvm_closure_block: the statement whose value is the result
        put_c(extra, g_ck_last)
        mut r = ck_set(extra, g_ck_ret)
    } else {
        if body > 0 {
            mut body = ck_expr(body)
            put_b(nd, body)
            mut r = ck_set(extra, ty_of_value(ty_at(body)))
        }
    }
    mut r = ck_close(base)
    mut g_ck_frame = s_frame
    mut g_ck_block = s_block
    mut g_ck_slot0 = s_slot0
    mut g_ck_nslot = s_nslot
    mut g_ck_ret = s_ret
    mut g_ck_coro = s_coro
    mut g_ck_last = s_last
    mut g_ck_hoist = s_hoist
    mut g_ck_hslot = s_hslot
    mut g_ck_res = s_res
    mut g_ck_put = s_put
    mut g_ck_floor = s_floor
    mut g_ck_main = s_main
    mut r = ty_make(TYK_FN, nd, "a function value")
}

// 1 while the arguments of the call of a function value are next: each
// goes as a word of the type of its parameter (ck_word).
let g_ck_words: i64 = 0

// The arguments in the list args for the parameters params of fname; when
// params is -1, for anything.
fn ck_args(args: i64, params: i64, fname: i64, line: i64) (r: i64)
{
    let p: i64 = 0
    let n: i64 = 0
    let np: i64 = 0
    let t: i64 = 0
    let words: i64 = 0
    mut p = params
    mut words = g_ck_words
    mut g_ck_words = 0
    while args > 0 {
        mut t = TY_ANY
        if params >= 0 {
            if p > 0 {
                mut t = extract_type(p)
                mut np = np + 1
                mut p = extract_next(p)
            }
        }
        if words == 1 {
            put_a(args, ck_word(ck_value(ast_field(args, g_ast_a)), t, fname))
        } else {
            put_a(args, ck_to(ast_field(args, g_ast_a), t, fname))
        }
        mut n = n + 1
        mut args = ast_field(args, g_ast_b)
    }
    if params >= 0 {
        while p > 0 {
            mut np = np + 1
            mut p = extract_next(p)
        }
        if n != np { mut r = error_at(line, "wrong number of arguments", fname) }
    }
    mut r = n
}

fn ck_call(nd: i64) (r: i64)
{
    let name: i64 = 0
    let args: i64 = 0
    let line: i64 = 0
    let s: i64 = 0
    let f: i64 = 0
    let h: i64 = 0
    let g: i64 = 0
    let t: i64 = 0
    let done: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut args = ast_field(nd, g_ast_a)
    mut line = ast_line(nd)
    mut h = str_hash(name)
    mut r = TY_ANY
    if g_ck_kern == 1 {
        mut r = ck_kcall(nd, name, args)
        if r >= 0 { mut done = 1 } else { mut r = TY_ANY }
    }
    if done == 0 {
        mut s = ck_find(name)
        mut f = eg_mget(g_ck_fns, h)
        if s >= 0 && f < 0 {
            // a function value in a variable
            mut done = 1
            mut t = __mem_load(g_sy_type + s * 8)
            put_name(nd, __mem_load(g_sy_slot + s * 8))
            if ty_kind(t) == TYK_FN {
                mut g_ck_words = 1
                mut r = ck_call_node(ty_of(t), args, name, line)
            } else {
                mut r = ck_args(args, -1, name, line)
                mut r = TY_ANY
            }
        }
    }
    if done == 0 && f >= 0 {
        mut done = 1
        if f > 0 {
            if f < g_ck_ncall_cap { __mem_store(g_ck_ncall + f * 8, __mem_load(g_ck_ncall + f * 8) + 1) }
            mut r = ck_call_node(f, args, gp_ck_name(name), line)
        } else {
            mut r = ck_call_route(args, name, line)
        }
    }
    if done == 0 {
        mut t = ty_basic(name)
        if t > 0 && code_is_vec(t) == 0 {
            mut done = 1
            mut r = ck_call_type(nd, t, args, line)
        }
    }
    if done == 0 {
        mut g = eg_mget(g_ck_vars, h)
        if g >= 0 {
            mut done = 1
            if args > 0 {
                put_a(args, ck_to(ast_field(args, g_ast_a), __mem_load(g_enum_ty + g * 8), name))
                if ast_field(args, g_ast_b) > 0 { mut r = error_at(line, "a variant holds one value", name) }
                if __mem_load(g_enum_has_arg + g * 8) == 0 { mut r = error_at(line, "this variant holds no value", name) }
            } else {
                if __mem_load(g_enum_has_arg + g * 8) == 1 { mut r = error_at(line, "this variant holds a value: NAME(VALUE)", name) }
            }
            mut r = ty_enum(__mem_load(g_enum_of + g * 8))
        }
    }
    if done == 0 {
        mut r = ck_args(args, -1, name, line)
        mut r = TY_ANY
        if __byte_load(name, 0) == 95 && __byte_load(name, 1) == 95 {
            mut r = ck_builtin_args(name, args)
            mut r = ck_builtin(name, args)
        } else {
            if my_str_eq(name, "free") == 1 { mut r = ck_free(nd, args, line) }
            if my_str_eq(name, "os_args") == 1 { mut r = ck_os_args(nd, args, line) }
            if my_str_eq(name, "old") == 1 {
                mut s = error_at(line, "old(X) stands in an ensures only, where it is the value X had when the function started", 0)
            }
            if my_str_eq(name, "assert") == 1 {
                mut s = error_at(line, "assert(E) is a statement of its own, and gives no value", 0)
            }
            if dfvm_is_print_name(name) > 0 {
                mut r = TY_NONE
                if args > 0 { mut t = ty_at(ast_field(args, g_ast_a)) }
                if t == TY_MSG || ty_kind(t) >= TYK_STRUCT && ty_kind(t) <= TYK_FN {
                    mut s = error_at(line, str_join(name, str_join(" writes numbers and strings, and this is ", ty_name(t))), 0)
                }
            }
        }
    }
    if g_gp_pcks > 0 {
        if my_str_eq(name, "graph_part") == 1 { mut s = gp_ck_part(nd) }
    }
}

// free(p): gives the memory of make(T) back, whose address p of type *T is.
// The call becomes one of the builtin heap_free with the size of a T.
// free(s) gives back the slice s that make([T], n) gave, whole: the call
// becomes one of __free_slice, which dfvm_mem_call writes as the builtin
// release with the bytes that make took.
fn ck_free(nd: i64, args: i64, line: i64) (r: i64)
{
    let t: i64 = 0
    let n: i64 = 0
    mut r = TY_I64
    if args > 0 {
        mut t = ty_at(ast_field(args, g_ast_a))
        if ast_field(args, g_ast_b) > 0 { mut args = 0 }
    }
    if args > 0 && g_ck_rgn > 0 {
        mut n = ck_rcheck(ast_field(args, g_ast_a), 0, line, "free cannot give back what may be memory of a region: it goes back at the end of the region")
    }
    if args == 0 {
        mut r = error_at(line, "free takes one address, which make(T) gave, or one slice, which make([T], n) gave", 0)
        mut r = TY_I64
    } else {
        if ty_kind(t) == TYK_PTR {
            mut n = ck_expr(emit_int(type_words(ty_of(t)) * 8))
            put_b(args, emit_stmtlist(n, 0))
            put_name(nd, "__heap_free")
        } else {
            if code_is_slice(t) == 1 {
                put_name(nd, "__free_slice")
            } else {
                mut r = error_at(line, "free takes the address that make(T) gave (*T) or the slice that make([T], n) gave, and this is", ty_name(t))
                mut r = TY_I64
            }
        }
    }
}

// os_args(): the arguments of the program, the slice that main takes as
// args: [string].  The call becomes one of __os_args, whose two words
// main keeps in the globals os.argv and os.argc (dfvm_main_args).
fn ck_os_args(nd: i64, args: i64, line: i64) (r: i64)
{
    if args > 0 { mut r = error_at(line, "os_args() takes nothing and gives the arguments of the program, a [string]", 0) }
    put_name(nd, "__os_args")
    mut g_ck_args = 1
    mut r = ty_slice(TY_STR)
}

// A call of the route name: it takes the value that its handlers take, and
// gives what they give.
fn ck_call_route(args: i64, name: i64, line: i64) (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    while i < g_route_count {
        if my_str_eq(__mem_load(g_route_state + i * 40 + 32), name) == 1 { mut t = ck_route_type(i, 0) }
        mut i = i + 1
    }
    if ck_args(args, -1, name, line) != 1 {
        mut r = error_at(line, "a route takes one value", name)
    } else {
        put_a(args, ck_conv(ast_field(args, g_ast_a), t, name))
    }
    mut r = TY_I64
}

// T(x): the value x as one of type t.  The call nd becomes a node of
// kind 33.  Returns t.
fn ck_call_type(nd: i64, t: i64, args: i64, line: i64) (r: i64)
{
    let a: i64 = 0
    let f: i64 = 0
    let ok: i64 = 0
    if ck_args(args, -1, 0, line) != 1 {
        mut r = error_at(line, "TYPE(x) takes one value and gives it as a value of that type", ty_name(t))
        mut a = emit_int(0)
        mut f = ck_set(a, TY_INT)
    } else {
        mut a = ast_field(args, g_ast_a)
        mut f = ty_at(a)
        if t == f || ty_is_any(f) == 1 { mut ok = 1 }
        if ty_is_int(t) == 1 && ty_is_int(f) + ty_is_float(f) + ty_is_addr(f) > 0 { mut ok = 1 }
        if ty_is_int(t) == 1 && f == TY_BOOL { mut ok = 1 }
        if ty_is_float(t) == 1 && ty_is_int(f) + ty_is_float(f) > 0 { mut ok = 1 }
        if ty_is_addr(t) == 1 && (ty_is_int(f) == 1 || ty_is_addr(f) == 1) { mut ok = 1 }
        if t == TY_BOOL && ok == 0 && ty_is_int(f) == 1 {
            mut r = error_at(line, "a bool of a number is a comparison: write x != 0", 0)
            mut ok = 1
        }
        if ok == 0 { mut r = ck_mismatch(line, t, f, 0) }
    }
    __mem_store(g_ast_kind + nd * 8, 33)
    put_val(nd, t)
    put_a(nd, a)
    mut r = t
}

// A call of the function or closure of the node f.
fn ck_call_node(f: i64, args: i64, name: i64, line: i64) (r: i64)
{
    if ast_field(f, g_ast_kind) == 27 {
        mut r = ck_args(args, ast_field(f, g_ast_a), name, line)
        mut r = ty_at(ast_field(f, g_ast_c))
        if r < 0 { mut r = TY_ANY }
    } else {
        mut r = ck_args(args, ast_field(f, g_ast_a), name, line)
        mut r = ck_ret_type(ast_field(f, g_ast_b))
    }
}

// The arguments of a builtin whose types are known: strings, and the value
// that goes into a channel.
fn ck_builtin_args(name: i64, args: i64) (r: i64)
{
    let n: i64 = 0
    let t: i64 = 0
    let next: i64 = 0
    if args > 0 { mut next = ast_field(args, g_ast_b) }
    if my_str_eq(name, "__str_len") + my_str_eq(name, "__str_at") > 0 { mut n = 1 }
    if my_str_eq(name, "__str_cat") + my_str_eq(name, "__str_eq") + my_str_eq(name, "__str_cmp") > 0 { mut n = 2 }
    while n > 0 && args > 0 {
        put_a(args, ck_conv(ast_field(args, g_ast_a), TY_STR, name))
        mut args = ast_field(args, g_ast_b)
        mut n = n - 1
    }
    if next > 0 && my_str_eq(name, "__chan_send") + my_str_eq(name, "__chan_send_b") > 0 {
        mut t = ty_at(ast_field(args, g_ast_a))
        if ty_kind(t) == TYK_CHAN {
            put_a(next, ck_item(ast_field(next, g_ast_a), ty_of(t), name))
        }
    }
    // the arguments for the parameters of the function
    if args > 0 && my_str_eq(name, "__coro_create") + my_str_eq(name, "__call_fn") > 0 {
        mut t = ty_at(ast_field(args, g_ast_a))
        if ty_kind(t) == TYK_FN {
            mut t = ast_field(ty_of(t), g_ast_a)
            while next > 0 && t > 0 {
                put_a(next, ck_word(ast_field(next, g_ast_a), extract_type(t), name))
                mut t = extract_next(t)
                mut next = ast_field(next, g_ast_b)
            }
            if next > 0 || t > 0 { mut r = error_at(ast_line(args), "wrong number of arguments for the function", name) }
        }
        mut next = 0
    }
    // yield PORT <- VALUE: the port is the number of a result
    if next > 0 && g_ck_rets > 0 && my_str_eq(name, "__yield_to") == 1 {
        if ck_const(ast_field(args, g_ast_a)) == 1 {
            mut n = g_ck_cv
            mut t = g_ck_rets
            while n > 0 && t > 0 {
                mut t = extract_next(t)
                mut n = n - 1
            }
            if t > 0 {
                mut t = extract_type(t)
                if ty_kind(t) == TYK_STREAM { mut t = ty_of(t) }
                put_a(next, ck_item(ast_field(next, g_ast_a), t, 0))
            }
        }
    }
    mut r = 0
}

// The type that the builtin name gives.
fn ck_builtin(name: i64, args: i64) (r: i64)
{
    let f: i64 = 0
    let a0: i64 = 0
    mut f = bi_type(name)
    mut r = TY_I64
    if f == 1 { mut r = TY_F64 }
    if f == 2 { mut r = TY_F32 }
    if args > 0 { mut a0 = ast_field(args, g_ast_a) }
    if my_str_eq(name, "__str_cat") == 1 { mut r = TY_STR }
    if my_str_eq(name, "__str_fmt_int") == 1 { mut r = TY_STR }
    if my_str_eq(name, "__str_fmt_u64") == 1 { mut r = TY_STR }
    if my_str_eq(name, "__str_fmt_f64") + my_str_eq(name, "__str_fmt_f32") > 0 { mut r = TY_STR }
    if my_str_eq(name, "__chan_recv") + my_str_eq(name, "__chan_recv_b") > 0 {
        if ty_kind(ty_at(a0)) == TYK_CHAN { mut r = ty_of(ty_at(a0)) }
    }
    if my_str_eq(name, "__call_fn") == 1 {
        mut r = TY_ANY
        if ty_kind(ty_at(a0)) == TYK_FN {
            mut f = ty_of(ty_at(a0))
            if ast_field(f, g_ast_kind) == 27 {
                mut r = ty_at(ast_field(f, g_ast_c))
            } else {
                mut r = ck_ret_type(ast_field(f, g_ast_b))
            }
        }
    }
}

// An operation of a kernel fn: its type, -1 when name is none.
fn ck_kcall(nd: i64, name: i64, args: i64) (r: i64)
{
    let a0: i64 = 0
    let a1: i64 = 0
    let t: i64 = 0
    let first: i64 = 0
    mut r = -1
    if args > 0 { mut a0 = ast_field(args, g_ast_a) }
    if my_str_eq(name, "load") == 1 {
        mut r = 40
        if ast_field(a0, g_ast_kind) == 3 {
            mut t = vec_code(ast_field(a0, g_ast_val))
            if t > 0 {
                mut r = t
                mut first = 1
            }
        }
    }
    if my_str_eq(name, "store") == 1 { mut r = TY_NONE }
    if my_str_eq(name, "dot4") + my_str_eq(name, "hadd") + my_str_eq(name, "rotl") > 0 { mut r = 41 }
    if my_str_eq(name, "sum") + my_str_eq(name, "hmax") > 0 { mut r = TY_F32 }
    if my_str_eq(name, "min") + my_str_eq(name, "max") + my_str_eq(name, "sqrt") > 0 { mut r = 0 }
    if vec_code(name) > 0 { mut r = vec_code(name) }
    if r >= 0 {
        if first == 1 {
            mut t = ck_args(ast_field(args, g_ast_b), -1, name, 0)
        } else {
            mut t = ck_args(args, -1, name, 0)
        }
        if args > 0 {
            mut t = ty_at(ast_field(args, g_ast_a))
            if ast_field(args, g_ast_b) > 0 { mut a1 = ty_at(ast_field(ast_field(args, g_ast_b), g_ast_a)) }
        }
        if r == TY_F32 && t == 41 { mut r = TY_I64 }
        if r == 0 {
            if code_is_vec(a1) == 1 { mut r = a1 }
            if code_is_vec(t) == 1 { mut r = t }
        }
    }
}

// --- statements -------------------------------------------------------------

// The statements of a list, in the block they stand in.
fn ck_list(nd: i64) (r: i64)
{
    let s: i64 = 0
    mut r = nd
    while nd > 0 {
        if ast_field(nd, g_ast_kind) == 20 {
            mut s = ast_field(nd, g_ast_a)
            if s > 0 { put_a(nd, ck_stmt(s)) }
            mut s = ast_field(nd, g_ast_b)
            if s > 0 {
                if ast_field(s, g_ast_kind) != 20 {
                    put_b(nd, ck_stmt(s))
                    mut s = 0
                }
            }
            mut nd = s
        } else {
            mut r = ck_stmt(nd)
            mut nd = 0
        }
    }
}

// A block: its variables end with it.
fn ck_block(nd: i64) (r: i64)
{
    let n: i64 = 0
    let saved: i64 = 0
    let r2: i64 = 0
    mut r = nd
    if nd > 0 {
        mut n = g_sy_n
        mut saved = g_ck_block
        mut g_ck_block = g_sy_n
        mut r = ck_list(nd)
        mut r2 = ck_close(n)
        mut g_ck_block = saved
    }
}

// The if or match nd declares the variable of `let x = if ...` (its name
// is in field val): its branches give it the first value, and it can be
// seen after them.
fn ck_hoist_begin(nd: i64) (r: i64)
{
    mut r = malloc(16)
    __mem_store(r, g_ck_hoist)
    __mem_store(r + 8, g_ck_hslot)
    if ast_field(nd, g_ast_val) != 0 {
        mut g_ck_hoist = -1
        mut g_ck_hslot = 0
    }
}

fn ck_hoist_end(nd: i64, saved: i64) (r: i64)
{
    let s: i64 = 0
    let t: i64 = 0
    if ast_field(nd, g_ast_val) != 0 {
        mut t = TY_ANY
        if g_ck_hoist >= 0 { mut t = g_ck_hoist }
        mut s = ck_declare(ast_field(nd, g_ast_val), t, ast_line(nd))
        if g_ck_hslot != 0 { __mem_store(g_sy_slot + s * 8, g_ck_hslot) }
        mut g_ck_hoist = __mem_load(saved)
        mut g_ck_hslot = __mem_load(saved + 8)
    }
    mut r = 0
}

fn ck_stmt(nd: i64) (r: i64)
{
    let k: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let n: i64 = 0
    let t: i64 = 0
    let s: i64 = 0
    let saved: i64 = 0
    let line: i64 = 0
    let last: i64 = 0
    let r2: i64 = 0
    let dropped: i64 = 0
    mut r = nd
    mut k = ast_field(nd, g_ast_kind)
    mut a = ast_field(nd, g_ast_a)
    mut b = ast_field(nd, g_ast_b)
    mut c = ast_field(nd, g_ast_c)
    mut line = ast_line(nd)
    if nd == g_ck_last { mut last = 1 }
    if k == 10 || k == 11 || k == 14 { mut g_dfvm_stmt_line = line }
    if k == 20 {
        if last == 1 { mut g_ck_last = 0 }
        mut r = ck_block(nd)
    } else {
    if k == 10 {
        mut r = ck_let(nd)
    } else {
    if k == 9 {
        if ast_field(a, g_ast_kind) == 3 {
            if ck_find(ast_field(a, g_ast_val)) == g_ck_res { mut g_ck_put = 1 }
        }
        mut a = ck_expr(a)
        mut t = ty_at(a)
        if ast_field(a, g_ast_kind) == 7 {
            // mut r.x = v sets a part of the result r
            mut s = field_base_var(a)
            if s != 0 && g_ck_res >= 0 {
                if my_str_eq(s, __mem_load(g_sy_slot + g_ck_res * 8)) == 1 { mut g_ck_put = 1 }
            }
            if code_is_slice(ty_at(ast_field(a, g_ast_a))) == 1 {
                mut r2 = error_at(line, "the address and the length of a slice cannot be set; make a new slice with view", 0)
            }
        }
        // a store in memory cuts the value to the bits of the element
        if (ast_field(a, g_ast_kind) == 8 || ast_field(a, g_ast_kind) == 34) && ty_is_int(t) == 1 { mut t = TY_I64 }
        put_b(nd, ck_to(b, t, 0))
        if g_ck_rgn > 0 { mut r2 = ck_rstore(a, ast_field(nd, g_ast_b), line) }
    } else {
    if k == 11 {
        put_a(nd, ck_cond(a))
        mut saved = ck_hoist_begin(nd)
        put_b(nd, ck_block(b))
        put_c(nd, ck_block(c))
        mut r2 = ck_hoist_end(nd, saved)
    } else {
    if k == 12 {
        put_a(nd, ck_cond(a))
        mut r2 = ck_contracts(c, 3)
        put_b(nd, ck_block(b))
    } else {
    if k == 13 {
        mut r2 = ck_for(nd)
    } else {
    if k == 14 {
        if a > 0 {
            if g_ck_ret == TY_NONE {
                mut r2 = error_at(line, "this function declares no result", 0)
                mut a = ck_value(a)
            } else {
                mut a = ck_to(a, g_ck_ret, 0)
            }
            put_a(nd, a)
            mut r2 = ck_rcheck(a, g_ck_floor, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot leave the function")
        }
    } else {
    if k == 15 || k == 16 {
        mut r = nd
    } else {
    if k == 17 {
        mut r2 = ck_match(nd)
    } else {
    if k == 23 {
        if last == 1 { mut g_ck_last = 0 }
        if a > 0 {
            put_a(nd, ck_item(ck_expr(a), g_ck_ret, 0))
            mut r2 = ck_rcheck(ast_field(nd, g_ast_a), g_ck_floor, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot leave the coroutine")
        }
    } else {
    if k == 32 {
        mut r2 = ck_multi(nd)
    } else {
    if k == 42 {
        if last == 1 { mut g_ck_last = 0 }
        mut r2 = ck_region(nd)
    } else {
    if k == 4 && ck_is_assert(nd) == 1 {
        if last == 1 { mut g_ck_last = 0 }
        mut r2 = ck_assert(nd)
    } else {
        // an expression; its value is dropped, or it is the result
        mut r = ck_expr(nd)
        mut dropped = 1
        if last == 1 {
            mut g_ck_last = 0
            if g_ck_put == 0 && ty_at(r) != TY_NONE {
                mut r = ck_conv(r, g_ck_ret, 0)
                mut g_ck_last = r
                mut r2 = ck_rcheck(r, g_ck_floor, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot leave the function")
                mut dropped = 0
            }
        }
        // a Result that nothing looks at: its Err would be lost
        if dropped == 1 && ck_is_result(ty_at(r)) == 1 {
            mut r2 = error_at(line, "nothing looks at the Result of this call, so an Err would be lost: take it apart with ? or match, or drop it with let _ =", 0)
        }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
}

// --- contracts --------------------------------------------------------------
//
// (see "Contracts" in === Functions ===)  Each contract is a bool.  The
// requires and the old values are checked where only the parameters are
// seen, the ensures after the body, where the parameters, the results
// and the old values are, the invariants of a while before its body.

// The contracts of the list c that this place checks: 1 the requires and
// the old values of a function, 2 its ensures, 3 the invariants of a
// while.
fn ck_contracts(c: i64, what: i64) (r: i64)
{
    let w: i64 = 0
    let e: i64 = 0
    while c > 0 {
        mut w = ast_field(c, g_ast_val)
        mut e = ast_field(c, g_ast_a)
        if what == 1 {
            mut g_ck_contract = 1
            if w == 1 { put_a(c, ck_cond(e)) }
            if w == 6 {
                mut g_ck_contract = 3
                put_a(c, ck_let(e))
            }
        }
        if what == 2 && w == 2 {
            mut g_ck_contract = 2
            if g_ck_coro == 1 {
                mut r = error_at(ast_line(c), "a coroutine has no ensures: it gives its values with yield", 0)
            } else {
                put_a(c, ck_cond(e))
            }
        }
        if what == 3 && w == 3 { put_a(c, ck_cond(e)) }
        mut g_ck_contract = 0
        mut c = ast_field(c, g_ast_b)
    }
    mut r = 0
}

// 1 when the call nd is assert(E): the program has no function and no
// variable of that name.
fn ck_is_assert(nd: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(ast_field(nd, g_ast_val), "assert") == 1 {
        if eg_mget(g_ck_fns, str_hash(ast_field(nd, g_ast_val))) < 0 {
            if ck_find(ast_field(nd, g_ast_val)) < 0 { mut r = 1 }
        }
    }
}

// The statement assert(E) becomes the contract 4 (node 45).
fn ck_assert(nd: i64) (r: i64)
{
    let args: i64 = 0
    let e: i64 = 0
    mut args = ast_field(nd, g_ast_a)
    if args > 0 { mut e = ast_field(args, g_ast_a) }
    if e == 0 || ast_field(args, g_ast_b) > 0 {
        mut r = error_at(ast_line(nd), "assert takes one value, a bool: assert(E)", 0)
    }
    __mem_store(g_ast_kind + nd * 8, 45)
    put_val(nd, 4)
    put_b(nd, 0)
    put_a(nd, 0)
    if e > 0 { put_a(nd, ck_cond(e)) }
    mut r = nd
}

// --- regions ----------------------------------------------------------------
//
// region { ... } (node 42) takes the memory of make(T), make([T], n) and
// of the builtins that make strings (__str_cat, __str_fmt_int, ...)
// written in it from an arena, which goes back as a whole at the end of
// the block.  Nothing that may lie in that memory may outlive the block,
// and this pass sees to it.  It knows for every variable how many region
// blocks lie around its let (g_sy_rgn), and for an expression the depth
// of the innermost region whose memory its value may be (ck_rof): the
// largest depth of the variables it reads, of a make or a builtin of
// strings in a region, and of the arguments of a call that may give back
// what they hold (a type that holds the same kind of address, ck_rbits).
// A value that may come from a region cannot go where the region does not
// reach: into a variable declared outside it, into memory that is not
// surely the region's own (ck_rown), out of the function or closure
// (return, yield, its last value), to a channel, a coroutine or a thread,
// or to free.  A value that holds no address (numbers, bool, structs of
// them) goes anywhere.  An address that goes through a number (i64, .ptr)
// is not followed, and a function that is given an address of a region
// must not keep it after it returns.

// The larger of a and b.
fn ck_rmax(a: i64, b: i64) (r: i64)
{
    mut r = a
    if b > a { mut r = b }
}

// The kinds of address that a value of type t holds: 1 a string, 2 a
// slice, 8 a msg, 16 a channel; 127 for a *T, an enum, a function value
// and a type that is not known (they may lead to anything); 0 for
// numbers and bool.  A struct holds what its fields hold.
fn ck_rbits(t: i64, depth: i64) (r: i64)
{
    let k: i64 = 0
    let st: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut r = 0
    mut k = ty_kind(t)
    if t == TY_STR { mut r = 1 }
    if t == TY_MSG { mut r = 8 }
    if t == TY_ANY || t == TY_FN { mut r = 127 }
    if k == TYK_PTR || k == TYK_ENUM || k == TYK_FN || k == TYK_PARAM || k == TYK_NAME { mut r = 127 }
    if depth > 16 { mut r = 127 }
    if r == 0 {
        if code_is_slice(t) == 1 {
            mut r = 2
            if t >= 64 { mut r = 2 | ck_rbits(ty_of(t), depth + 1) }
        }
        if k == TYK_CHAN || k == TYK_STREAM { mut r = 16 | ck_rbits(ty_of(t), depth + 1) }
        if k == TYK_STRUCT {
            mut st = ty_of(t)
            mut i = __mem_load(g_st_first + st * 8)
            mut n = __mem_load(g_st_n + st * 8)
            while n > 0 {
                mut r = r | ck_rbits(__mem_load(g_sf_ty + i * 8), depth + 1)
                mut i = i + 1
                mut n = n - 1
            }
        }
    }
}

// The variable whose name in the DFVM program is v (ck_slot), -1 for none.
fn ck_find_slot(v: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    mut i = g_sy_n - 1
    while i >= 0 {
        if __mem_load(g_sy_slot + i * 8) == v {
            mut r = i
            mut i = 0
        }
        mut i = i - 1
    }
}

// 1 for the builtins that make a new string: in a region its memory is
// the region's.
fn ck_rstr(name: i64) (r: i64)
{
    mut r = my_str_eq(name, "__str_cat") + my_str_eq(name, "__str_fmt_int")
    mut r = r + my_str_eq(name, "__str_fmt_u64") + my_str_eq(name, "__str_fmt_f64")
    mut r = r + my_str_eq(name, "__str_fmt_f32")
}

// The depth of the innermost region block whose memory the value of the
// expression e may be, 0 for none.
fn ck_rof(e: i64) (r: i64)
{
    let k: i64 = 0
    let s: i64 = 0
    let w: i64 = 0
    let a: i64 = 0
    mut r = 0
    if e > 0 && g_ck_rgn > 0 {
        mut k = ast_field(e, g_ast_kind)
        mut a = ast_field(e, g_ast_a)
        // the copy of a slice or struct that goes to a channel or a
        // coroutine (ck_item) is a number, but holds what the value holds
        if k == 39 {
            mut r = ck_rof(a)
            mut k = 0
        }
        if k > 0 && ck_rbits(ty_at(e), 0) != 0 {
            if k == 3 {
                mut s = ck_find_slot(ast_field(e, g_ast_val))
                if s >= 0 { mut r = __mem_load(g_sy_rgn + s * 8) }
            }
            if k == 36 || k == 29 || k == 44 { mut r = g_ck_rgn }
            if k == 4 { mut r = ck_rof_call(e) }
            if k == 27 { mut r = ck_rof_closure(e) }
            if k == 5 || k == 8 { mut r = ck_rmax(ck_rof(a), ck_rof(ast_field(e, g_ast_b))) }
            if k == 6 || k == 7 || k == 25 || k == 30 || k == 31 || k == 33 || k == 43 { mut r = ck_rof(a) }
            if k == 34 || k == 35 || k == 40 || k == 41 { mut r = ck_rof(a) }
            if k == 37 {
                mut w = a
                while w > 0 {
                    mut r = ck_rmax(r, ck_rof(ast_field(ast_field(w, g_ast_a), g_ast_b)))
                    mut w = ast_field(w, g_ast_b)
                }
            }
        }
    }
}

// ck_rof of the call e: a builtin of strings in a region, the function
// value it calls, and each argument that may come back in the result.
fn ck_rof_call(e: i64) (r: i64)
{
    let name: i64 = 0
    let args: i64 = 0
    let x: i64 = 0
    let s: i64 = 0
    let bits: i64 = 0
    mut r = 0
    mut name = ast_field(e, g_ast_val)
    mut bits = ck_rbits(ty_at(e), 0)
    if ck_rstr(name) > 0 { mut r = g_ck_rgn }
    mut s = ck_find_slot(name)
    if s < 0 { mut s = ck_find(name) }
    if s >= 0 {
        if ck_rbits(__mem_load(g_sy_type + s * 8), 0) != 0 { mut r = ck_rmax(r, __mem_load(g_sy_rgn + s * 8)) }
    }
    mut args = ast_field(e, g_ast_a)
    while args > 0 {
        mut x = ast_field(args, g_ast_a)
        if (ck_rbits(ty_at(x), 0) & bits) != 0 { mut r = ck_rmax(r, ck_rof(x)) }
        mut args = ast_field(args, g_ast_b)
    }
}

// ck_rof of the closure e: the variables it takes over.
fn ck_rof_closure(e: i64) (r: i64)
{
    let q: i64 = 0
    let s: i64 = 0
    mut r = 0
    mut q = ast_field(ast_field(e, g_ast_c), g_ast_b)
    while q > 0 {
        mut s = ck_find_slot(ast_field(ast_field(q, g_ast_a), g_ast_val))
        if s >= 0 {
            if ck_rbits(__mem_load(g_sy_type + s * 8), 0) != 0 { mut r = ck_rmax(r, __mem_load(g_sy_rgn + s * 8)) }
        }
        mut q = ast_field(q, g_ast_b)
    }
}

// The value e goes to a place that lives as long as the regions up to
// depth `to`: the error what when it may be memory of a deeper one.
fn ck_rcheck(e: i64, to: i64, line: i64, what: string) (r: i64)
{
    mut r = 0
    if g_ck_rgn > 0 {
        if ck_rof(e) > to { mut r = error_at(line, what, 0) }
    }
}

// The depth of the region whose memory the address or slice e surely
// points into: that of a variable that a make of the region gave (or a
// copy of one) and that no mut changes; 0 for any other.
fn ck_rown(e: i64) (r: i64)
{
    let s: i64 = 0
    mut r = 0
    if ast_field(e, g_ast_kind) == 3 {
        mut s = ck_find_slot(ast_field(e, g_ast_val))
        if s >= 0 { mut r = __mem_load(g_sy_own + s * 8) }
    }
}

// g_sy_own of the variable name that let declares with the value b.
fn ck_rown_init(b: i64, name: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    mut k = ast_field(b, g_ast_kind)
    if k == 36 || k == 29 || k == 44 { mut r = g_ck_rgn }
    if k == 3 { mut r = ck_rown(b) }
    if r > 0 {
        if ck_rchanged(name) == 1 { mut r = 0 }
    }
}

// 1 when a mut in the innermost region block may change the variable
// name: mut name = ..., mut (name, ...) = ..., or name with an operator
// such as +=.
fn ck_rchanged(name: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    let t: i64 = 0
    mut r = 0
    mut i = g_ck_rfirst
    while i < g_ck_rend {
        mut k = __mem_load(g_ast_kind + i * 8)
        if k == 10 {
            if __mem_load(g_ast_c + i * 8) == 1 {
                if my_str_eq(__mem_load(g_ast_val + i * 8), name) == 1 { mut r = 1 }
            }
        }
        if k == 9 {
            mut t = __mem_load(g_ast_a + i * 8)
            if __mem_load(g_ast_kind + t * 8) == 3 {
                if my_str_eq(__mem_load(g_ast_val + t * 8), name) == 1 { mut r = 1 }
            }
        }
        if k == 32 {
            if __mem_load(g_ast_val + i * 8) != 1 {
                mut t = __mem_load(g_ast_a + i * 8)
                while t > 0 {
                    if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + t * 8) * 8), name) == 1 { mut r = 1 }
                    mut t = __mem_load(g_ast_b + t * 8)
                }
            }
        }
        mut i = i + 1
    }
}

// The depth of the region whose memory the place p (a field, an element
// or *q) surely lies in: the variable itself for a field of a struct in
// a variable, the memory of the address or slice in front of it
// otherwise (ck_rown).
fn ck_rplace(p: i64) (r: i64)
{
    let k: i64 = 0
    let o: i64 = 0
    let s: i64 = 0
    let go: i64 = 1
    mut r = 0
    while go == 1 {
        mut go = 0
        mut k = ast_field(p, g_ast_kind)
        if k == 3 {
            mut s = ck_find_slot(ast_field(p, g_ast_val))
            if s >= 0 { mut r = __mem_load(g_sy_rgn + s * 8) }
        }
        if k == 7 || k == 8 || k == 34 {
            mut o = ast_field(p, g_ast_a)
            if k == 7 && code_is_struct(ty_at(o)) == 1 {
                mut p = o
                mut go = 1
            } else {
                mut r = ck_rown(o)
            }
        }
    }
}

// mut a = b, where a is a variable or a place in memory.
fn ck_rstore(a: i64, b: i64, line: i64) (r: i64)
{
    let s: i64 = 0
    let to: i64 = 0
    if ast_field(a, g_ast_kind) == 3 {
        mut s = ck_find_slot(ast_field(a, g_ast_val))
        if s >= 0 { mut to = __mem_load(g_sy_rgn + s * 8) }
        mut r = ck_rcheck(b, to, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot go into a variable from outside the region")
    } else {
        mut r = ck_rcheck(b, ck_rplace(a), line, "this value may be memory of the region around it, which goes back at the end of the region, so it can go only into memory that a make of the region gave")
    }
}

// The call e in a region: nothing of the region goes to a channel, a
// coroutine or a thread, which may use it after the region has ended.
fn ck_rsend(e: i64) (r: i64)
{
    let name: i64 = 0
    let args: i64 = 0
    let all: i64 = 0
    mut r = 0
    mut name = ast_field(e, g_ast_val)
    mut args = ast_field(e, g_ast_a)
    if my_str_eq(name, "__chan_send") + my_str_eq(name, "__chan_send_b") > 0 {
        // the channel itself may be the region's
        if args > 0 { mut args = ast_field(args, g_ast_b) }
        mut all = 1
    }
    mut all = all + my_str_eq(name, "__coro_create") + my_str_eq(name, "__thread_spawn")
    mut all = all + my_str_eq(name, "__thread_start") + my_str_eq(name, "__sched_spawn")
    if all > 0 {
        while args > 0 {
            mut r = ck_rcheck(ast_field(args, g_ast_a), 0, ast_line(e), "this value may be memory of the region around it, which goes back at the end of the region, so it cannot go to another coroutine or thread")
            mut args = ast_field(args, g_ast_b)
        }
    }
}

// region { ... } (node 42)
fn ck_region(nd: i64) (r: i64)
{
    let first: i64 = 0
    let last: i64 = 0
    mut r = 0
    if g_ck_kern == 1 {
        mut r = error_at(ast_line(nd), "a kernel fn has no region", 0)
    }
    mut first = g_ck_rfirst
    mut last = g_ck_rend
    mut g_ck_rfirst = ast_field(nd, g_ast_val)
    mut g_ck_rend = nd
    mut g_ck_rgn = g_ck_rgn + 1
    put_a(nd, ck_block(ast_field(nd, g_ast_a)))
    mut g_ck_rgn = g_ck_rgn - 1
    mut g_ck_rfirst = first
    mut g_ck_rend = last
}

// let NAME: TYPE = VALUE and mut NAME = VALUE
fn ck_let(nd: i64) (r: i64)
{
    let name: i64 = 0
    let t: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let s: i64 = 0
    let g: i64 = 0
    let line: i64 = 0
    let saved: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut t = ast_field(nd, g_ast_a)
    mut b = ast_field(nd, g_ast_b)
    mut c = ast_field(nd, g_ast_c)
    mut line = ast_line(nd)
    if c == 1 {
        mut s = ck_find(name)
        if s >= 0 {
            if s == g_ck_res { mut g_ck_put = 1 }
            mut t = __mem_load(g_sy_type + s * 8)
            put_name(nd, __mem_load(g_sy_slot + s * 8))
        } else {
            mut t = TY_ANY
            mut g = eg_mget(g_ck_globs, str_hash(name))
            if g >= 0 {
                mut t = ck_glob_type(g)
            } else {
                mut r = ck_unknown(name, line, "mut changes a variable, and there is none of this name here (let makes a new one)")
            }
        }
        mut b = ck_to(b, t, name)
        if g_ck_rgn > 0 {
            mut g = 0
            if s >= 0 { mut g = __mem_load(g_sy_rgn + s * 8) }
            if s >= 0 && s == g_ck_res {
                mut r = ck_rcheck(b, g, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot be the result of the function")
            } else {
                mut r = ck_rcheck(b, g, line, "this value may be memory of the region around it, which goes back at the end of the region, so it cannot go into a variable from outside the region")
            }
        }
    } else {
        mut saved = g_ck_new
        mut g_ck_new = name
        if t == 0 {
            if c == 2 && g_ck_hoist >= 0 {
                mut t = g_ck_hoist
                mut b = ck_to(b, t, name)
            } else {
                mut b = ck_value(b)
                mut t = ty_of_value(ty_at(b))
            }
        } else {
            mut b = ck_to(b, t, name)
        }
        mut g_ck_new = saved
        if c == 2 {
            mut g_ck_hoist = t
            if g_ck_hslot == 0 { mut g_ck_hslot = ck_slot(name, t) }
            put_name(nd, g_ck_hslot)
        } else {
            mut s = ck_declare(name, t, line)
            put_name(nd, __mem_load(g_sy_slot + s * 8))
            if g_ck_rgn > 0 { __mem_store(g_sy_own + s * 8, ck_rown_init(b, name)) }
        }
        put_a(nd, t)
    }
    put_b(nd, b)
    mut r = nd
}

fn ck_for(nd: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let n: i64 = 0
    let t: i64 = 0
    let s: i64 = 0
    let saved: i64 = 0
    mut a = ck_value(ast_field(nd, g_ast_a))
    mut b = ast_field(nd, g_ast_b)
    mut t = TY_I64
    if b == 0 {
        if code_is_slice(ty_at(a)) == 1 {
            mut t = ty_of(ty_at(a))
            if t == TY_BF16 { mut t = TY_F32 }
            mut t = ty_of_value(t)
        }
    } else {
        mut a = ck_conv(a, TY_I64, 0)
        mut b = ck_to(b, TY_I64, 0)
        put_b(nd, b)
    }
    put_a(nd, a)
    mut n = g_sy_n
    mut saved = g_ck_block
    mut g_ck_block = n
    if ast_field(nd, g_ast_val) != 0 {
        mut s = ck_declare(ast_field(nd, g_ast_val), t, ast_line(nd))
        put_name(nd, __mem_load(g_sy_slot + s * 8))
    }
    put_c(nd, ck_block(ast_field(nd, g_ast_c)))
    mut r = ck_close(n)
    mut g_ck_block = saved
}

fn ck_match(nd: i64) (r: i64)
{
    let a: i64 = 0
    let t: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let what: i64 = 0
    let n: i64 = 0
    let g: i64 = 0
    let s: i64 = 0
    let bt: i64 = 0
    let saved: i64 = 0
    let hoist: i64 = 0
    mut a = ck_value(ast_field(nd, g_ast_a))
    put_a(nd, a)
    mut t = ty_at(a)
    mut hoist = ck_hoist_begin(nd)
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        mut what = ast_field(c, g_ast_c)
        mut n = g_sy_n
        mut saved = g_ck_block
        mut g_ck_block = n
        mut bt = TY_ANY
        if what == 0 {
            mut g = eg_mget(g_ck_vars, str_hash(ast_field(c, g_ast_val)))
            if g >= 0 {
                mut bt = __mem_load(g_enum_ty + g * 8)
                // a number is the variant of an enum whose variants hold
                // no value
                if ty_is_any(t) == 0 && (t != TY_I64 || en_words(__mem_load(g_enum_of + g * 8)) > 1) && t != ty_enum(__mem_load(g_enum_of + g * 8)) {
                    mut r = ck_mismatch(ast_line(c), t, ty_enum(__mem_load(g_enum_of + g * 8)), ast_field(c, g_ast_val))
                }
            }
        }
        if what > 0 {
            mut r = ck_expr(what)
            if ty_is_any(t) == 0 && ty_at(what) != t {
                if ty_at(what) != TY_INT || ty_is_int(t) == 0 {
                    if ty_at(what) != TY_STR || t != TY_I64 { mut r = ck_mismatch(ast_line(c), t, ty_at(what), ast_field(c, g_ast_val)) }
                }
            }
        }
        if ast_field(c, g_ast_a) != 0 {
            mut s = ck_declare(ast_field(c, g_ast_a), bt, ast_line(c))
            put_a(c, __mem_load(g_sy_slot + s * 8))
            mut r = ck_set(c, bt)
        }
        if ast_field(c, g_ast_b) > 0 { put_b(c, ck_block(ast_field(c, g_ast_b))) }
        mut r = ck_close(n)
        mut g_ck_block = saved
        mut w = ast_field(w, g_ast_b)
    }
    mut r = ck_hoist_end(nd, hoist)
}

// let (a, b) = CALL
fn ck_multi(nd: i64) (r: i64)
{
    let names: i64 = 0
    let b: i64 = 0
    let f: i64 = 0
    let p: i64 = 0
    let id: i64 = 0
    let t: i64 = 0
    let s: i64 = 0
    mut b = ast_field(nd, g_ast_b)
    if ast_field(b, g_ast_kind) == 4 {
        mut f = eg_mget(g_ck_fns, str_hash(ast_field(b, g_ast_val)))
        if f > 0 { mut p = ast_field(f, g_ast_b) }
    }
    put_b(nd, ck_expr(b))
    mut names = ast_field(nd, g_ast_a)
    while names > 0 {
        mut id = ast_field(names, g_ast_a)
        mut t = TY_ANY
        if p > 0 {
            mut t = extract_type(p)
            mut p = extract_next(p)
        }
        if my_str_eq(ast_field(id, g_ast_val), "_") == 0 {
            if ast_field(nd, g_ast_val) == 1 {
                mut s = ck_declare(ast_field(id, g_ast_val), t, ast_line(nd))
                put_name(id, __mem_load(g_sy_slot + s * 8))
            } else {
                if ck_find(ast_field(id, g_ast_val)) == g_ck_res { mut g_ck_put = 1 }
                mut r = ck_expr(id)
                if g_ck_rgn > 0 {
                    mut r = ck_rstore(id, ck_rmulti(ast_field(nd, g_ast_b), ck_rbits(ty_at(id), 0)), ast_line(nd))
                }
            }
        }
        mut names = ast_field(names, g_ast_b)
    }
    mut r = 0
}

// The call b of mut (x, y) = b, for ck_rstore: an argument that may be
// memory of a region may come back in a result that holds the same kind
// of address (bits); the deepest of them, 0 for none.
fn ck_rmulti(b: i64, bits: i64) (r: i64)
{
    let args: i64 = 0
    let x: i64 = 0
    let d: i64 = 0
    mut r = 0
    mut d = 0
    if ast_field(b, g_ast_kind) == 4 {
        mut args = ast_field(b, g_ast_a)
        while args > 0 {
            mut x = ast_field(args, g_ast_a)
            if (ck_rbits(ty_at(x), 0) & bits) != 0 && ck_rof(x) > d {
                mut d = ck_rof(x)
                mut r = x
            }
            mut args = ast_field(args, g_ast_b)
        }
    }
}

// The parameters and results of the function nd that the host knows, or
// of a kernel fn: no struct crosses there.
fn ck_host(nd: i64, what: string) (r: i64)
{
    let p: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    while i < 2 {
        mut p = ast_field(nd, g_ast_a)
        if i == 1 { mut p = ast_field(nd, g_ast_b) }
        while p > 0 {
            mut t = extract_type(p)
            if t >= 64 && code_is_wide(t) == 1 {
                mut r = error_at(ast_line(nd), str_join(what, " fn takes and gives words and slices of numbers; give the fields of a struct, or its address (*NAME)"), extract_name(p))
            }
            mut p = extract_next(p)
        }
        mut i = i + 1
    }
    mut r = 0
}

// The results of the function nd: of several each has a name and a type,
// and all of them take 8 words at most (2 in a kernel fn).
fn ck_results(nd: i64) (r: i64)
{
    let p: i64 = 0
    let q: i64 = 0
    let name: i64 = 0
    let untyped: i64 = 0
    let words: i64 = 0
    let line: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut p = ast_field(nd, g_ast_b)
    mut line = ast_line(nd)
    mut words = dfvm_res_words(p)
    if p > 0 { mut q = extract_next(p) }
    if q > 0 && ast_field(nd, g_ast_kind) != 24 {
        if words > 8 {
            mut r = error_at(line, "several results of a function take 8 words at most (a slice is 2, a struct the words of its fields)", name)
        }
        if my_str_eq(name, "main") == 1 {
            mut r = error_at(line, "main gives one result, the exit status", name)
        }
        if g_ck_kern == 1 && words > 2 {
            mut r = error_at(line, "the results of a kernel fn take 2 words at most", name)
        }
        if nd < g_ast_cap {
            if __byte_load(g_exp_node, nd) == 1 {
                mut r = error_at(line, "an export fn gives the host one result", name)
            }
        }
        while p > 0 {
            // (i64, i64): the results have no names (unnamed_result gave
            // each its name as its type), so nothing can set them
            mut q = 1
            if extract_type(p) != 0 {
                if extract_name(p) != 0 { mut q = my_str_eq(extract_name(p), ty_name(extract_type(p))) }
            }
            if q == 1 {
                if untyped == 0 {
                    mut r = error_at(line, "a function with several results names each one with its type, as in (q: i64, rem: i64)", name)
                }
                mut untyped = 1
            } else {
                mut q = extract_next(p)
                while q > 0 {
                    if my_str_eq(extract_name(q), extract_name(p)) == 1 {
                        mut r = error_at(line, "two results of the same name", extract_name(p))
                    }
                    mut q = extract_next(q)
                }
            }
            mut p = extract_next(p)
        }
    }
    mut r = 0
}

// main takes nothing, fn main(), or the arguments of the program as one
// slice of strings, fn main(args: [string]), whose first is the path of
// the program.  Its result is the exit status: none (0) or a whole
// number.  The main that the compiler writes for a graph takes the count
// and the vector of the arguments, as the entry point passes them.
fn ck_main(nd: i64) (r: i64)
{
    let p: i64 = 0
    let line: i64 = 0
    mut r = 0
    mut p = ast_field(nd, g_ast_a)
    // the line of the parameters (that of the function is its end)
    mut line = ast_line(nd)
    if p > 0 {
        if ast_line(p) > 0 { mut line = ast_line(p) }
    }
    if p > 0 && g_gp_main == 0 {
        if extract_next(p) > 0 || extract_type(p) != ty_slice(TY_STR) {
            if ck_main_old(p) == 1 {
                mut r = error_at(line, "main takes the arguments of the program as a slice of strings, not as their count and the address of their vector: fn main(args: [string]), with args.len and args[i]", 0)
            } else {
                mut r = error_at(line, "main takes the arguments of the program as one slice of strings, fn main(args: [string]), or nothing, fn main(); os_args() gives the same slice anywhere", 0)
            }
        }
    }
    mut p = ast_field(nd, g_ast_b)
    if p > 0 {
        if ast_line(p) > 0 { mut line = ast_line(p) }
        if extract_next(p) == 0 && ty_is_int(extract_type(p)) == 0 {
            mut r = error_at(line, "the result of main is the exit status, a whole number, and this is", ty_name(extract_type(p)))
        }
    }
    mut r = 0
}

// 1 for the parameters of main as they were before args: [string], the
// count and the address of the vector of the arguments as whole numbers
// (fn main(argc: i64, argv: i64)), which are an error now.
fn ck_main_old(p: i64) (r: i64)
{
    mut r = ty_is_int(extract_type(p))
    if extract_next(p) > 0 {
        if ty_is_int(extract_type(extract_next(p))) == 0 { mut r = 0 }
        if extract_next(extract_next(p)) > 0 { mut r = 0 }
    }
}

// A function, a coroutine or a kernel fn.
fn ck_func(nd: i64) (r: i64)
{
    let body: i64 = 0
    let line: i64 = 0
    let rets: i64 = 0
    let s: i64 = 0
    mut line = ast_line(nd)
    mut rets = ast_field(nd, g_ast_b)
    mut body = ast_field(nd, g_ast_c)
    mut g_dfvm_stmt_line = line
    mut g_sy_n = 0
    mut g_sy_old_n = 0
    mut g_ck_nslot = 0
    mut g_ck_slot0 = 0
    mut g_ck_frame = 0
    mut g_ck_block = 0
    mut g_ck_hoist = -1
    mut g_ck_rgn = 0
    mut g_ck_floor = 0
    mut g_ck_kern = is_kern_node(nd)
    if g_ck_kern == 1 { mut r = ck_host(nd, "a kernel") }
    mut g_ck_main = my_str_eq(ast_field(nd, g_ast_val), "main")
    if g_ck_main == 1 { mut r = ck_main(nd) }
    if nd < g_ast_cap {
        if __byte_load(g_exp_node, nd) == 1 { mut r = ck_host(nd, "an export") }
    }
    mut g_ck_coro = 0
    mut g_ck_rets = 0
    if ast_field(nd, g_ast_kind) == 24 {
        mut g_ck_coro = 1
        mut g_ck_rets = rets
    }
    mut g_ck_ret = ck_ret_type(rets)
    mut g_ck_put = 0
    mut g_ck_new = 0
    mut g_ck_res = -1
    mut s = g_compile_errors
    mut r = ck_results(nd)
    if g_compile_errors == s {
        let cs: i64 = 0
        if nd < g_ast_cap { mut cs = __mem_load(g_fn_contract + nd * 8) }
        mut r = ck_params(ast_field(nd, g_ast_a), line)
        mut r = ck_contracts(cs, 1)
        mut s = g_sy_n
        mut r = ck_params(rets, line)
        if g_sy_n == s + 1 { mut g_ck_res = s }
        mut g_ck_last = ck_last_value(body, rets)
        if body > 0 { put_c(nd, ck_stmt(body)) }
        mut r = ck_contracts(cs, 2)
        // for dfvm_func_body: the statement whose value is the result
        mut r = ck_set(nd, g_ck_last)
    }
}

// The type of the value of the route number i: that of the parameter of its
// handlers (check 1: they all take one, of one type, and give a word).
fn ck_route_type(i: i64, check: i64) (r: i64)
{
    let base: i64 = 0
    let hands: i64 = 0
    let n: i64 = 0
    let j: i64 = 0
    let h: i64 = 0
    let f: i64 = 0
    let t: i64 = 0
    let r2: i64 = 0
    mut base = g_route_state + i * 40
    mut hands = __mem_load(base + 48)
    mut n = __mem_load(base + 64)
    mut r = TY_ANY
    while j < n {
        mut h = __mem_load(hands + j * 8)
        mut f = 0
        if h != 0 { mut f = eg_mget(g_ck_fns, str_hash(h)) }
        if f > 0 {
            mut t = TY_ANY
            if ast_field(f, g_ast_a) > 0 { mut t = extract_type(ast_field(f, g_ast_a)) }
            if check == 1 {
                if ast_field(f, g_ast_a) == 0 || extract_next(ast_field(f, g_ast_a)) > 0 {
                    mut r2 = error_at(ast_line(f), "the handler of a route takes one parameter, the value of the route", h)
                }
                if code_is_wide(ck_ret_type(ast_field(f, g_ast_b))) == 1 {
                    mut r2 = error_at(ast_line(f), "the handler of a route gives one word, not a slice or a struct", h)
                }
                if r != TY_ANY && t != r { mut r2 = error_at(ast_line(f), str_join("the handlers of a route take values of one type; an arm before takes ", ty_name(r)), h) }
            }
            if r == TY_ANY { mut r = t }
        }
        mut j = j + 1
    }
}

// The names of the program, then every function, route and closure of a
// graph.
fn ck_program() (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    let i: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    let base: i64 = 0
    let conds: i64 = 0
    let s: i64 = 0
    mut r = bi_init()
    mut g_sy_name = malloc(4096)
    mut g_sy_type = malloc(4096)
    mut g_sy_slot = malloc(4096)
    mut g_sy_rgn = malloc(4096)
    mut g_sy_own = malloc(4096)
    mut g_sy_old = malloc(524288)
    mut g_ck_slots = malloc(1048576)
    mut g_ck_fns = eg_mnew()
    mut g_ck_ncall_cap = g_ast_cap
    mut g_ck_ncall = malloc(g_ast_cap * 8 + 8)
    mut g_ck_globs = eg_mnew()
    mut g_ck_taken = eg_mnew()
    mut g_ck_vars = eg_mnew()
    while i < g_glob_count {
        mut r = eg_mput(g_ck_globs, __mem_load(g_glob_name + i * 8), i)
        mut i = i + 1
    }
    mut i = 0
    while i < g_enum_count {
        mut r = eg_mput(g_ck_vars, __mem_load(g_enum_name + i * 8), i)
        mut i = i + 1
    }
    mut list = g_ext_list
    while list > 0 {
        mut nd = ast_field(list, g_ast_a)
        mut r = eg_mput(g_ck_fns, str_hash(ast_field(nd, g_ast_val)), nd)
        mut list = ast_field(list, g_ast_b)
    }
    mut i = 0
    while i < g_route_count {
        mut r = eg_mput(g_ck_fns, str_hash(__mem_load(g_route_state + i * 40 + 32)), 0)
        mut i = i + 1
    }
    mut list = g_func_list
    while list > 0 {
        mut nd = ast_field(list, g_ast_a)
        if nd > 0 { mut r = eg_mput(g_ck_fns, str_hash(ast_field(nd, g_ast_val)), nd) }
        mut list = ast_field(list, g_ast_b)
    }
    mut i = 0
    while i < g_st_count {
        mut r = st_size(i)
        mut i = i + 1
    }
    mut g_ck_hoist = -1
    mut g_ck_res = -1
    mut r = glob_words()
    mut list = g_ext_list
    while list > 0 {
        mut r = ck_host(ast_field(list, g_ast_a), "an extern")
        mut list = ast_field(list, g_ast_b)
    }
    // the list starts with the last function of the program
    mut n = 0
    mut list = g_func_list
    while list > 0 {
        mut n = n + 1
        mut list = ast_field(list, g_ast_b)
    }
    mut conds = malloc(n * 8 + 8)
    mut i = n
    mut list = g_func_list
    while list > 0 {
        mut i = i - 1
        __mem_store(conds + i * 8, ast_field(list, g_ast_a))
        mut list = ast_field(list, g_ast_b)
    }
    while i < n {
        if __mem_load(conds + i * 8) > 0 { mut r = ck_func(__mem_load(conds + i * 8)) }
        mut i = i + 1
    }
    mut g_ck_kern = 0
    mut g_ck_coro = 0
    mut g_ck_ret = TY_ANY
    mut g_ck_last = 0
    mut g_sy_old_n = 0
    mut i = 0
    while i < g_route_count {
        mut base = g_route_state + i * 40
        mut conds = __mem_load(base + 40)
        mut n = __mem_load(base + 64)
        mut list = ck_route_type(i, 1)
        mut j = 0
        while j < n {
            mut g_sy_n = 0
            mut g_ck_nslot = 0
            if __mem_load(conds + 512 + j * 8) != 0 {
                mut s = ck_declare(__mem_load(conds + 512 + j * 8), list, 0)
            }
            if __mem_load(conds + j * 8) > 0 { __mem_store(conds + j * 8, ck_cond(__mem_load(conds + j * 8))) }
            mut j = j + 1
        }
        mut i = i + 1
    }
    mut g_sy_n = 0
    if g_gp_graphs > 0 && g_compile_errors == 0 { mut r = gp_after_types() }
    // what os_args() gives: main keeps the vector and the count here
    if g_ck_args == 1 {
        mut r = glob_add("os.argc")
        mut r = glob_add("os.argv")
    }
    mut r = 0
}

// === Closures in the output ===

fn dfvm_closure_name(n: i64) (r: i64)
{
    let buf: i64 = 0
    let len: i64 = 0
    let div: i64 = 0
    let m: i64 = 0
    mut buf = malloc(32)
    __byte_store(buf, 0, 95)
    __byte_store(buf, 1, 95)
    __byte_store(buf, 2, 99)
    __byte_store(buf, 3, 108)
    __byte_store(buf, 4, 95)
    mut len = 5
    mut div = 1
    while n / div >= 10 {
        mut div = div * 10
    }
    mut m = n
    while div > 0 {
        __byte_store(buf, len, 48 + m / div)
        mut len = len + 1
        mut m = m - (m / div) * div
        mut div = div / 10
    }
    __byte_store(buf, len, 0)
    mut r = buf
}

// 1 when name is a variable of the function around the closure that is
// being written.
fn dfvm_outer_var(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut r = 0
    mut h = str_hash(name)
    mut i = 0
    while i < g_dfvm_outer_n {
        if __mem_load(g_dfvm_outer + i * 8) == h {
            mut r = 1
        }
        mut i = i + 1
    }
}

// The error for a name that a closure uses and cannot have: the variable
// that the let around the closure is declaring.
fn dfvm_outer_error(name: i64) (r: i64)
{
    mut r = compile_error("a closure cannot use the variable it is stored in (the variable has no value yet when the closure is made)", name)
    mut r = 0
}

// The value of a closure that took over ncap variables: a record of
// 8 + 8 * ncap bytes with the address of the closure's code and a copy of
// each variable as it is now.  The value is the address of the record
// with a minus sign, which is how a call tells a record from a plain
// function value (dfvm_value_call).  The memory comes from the builtin
// alloc_record, which threads may call at the same time; records are
// never given back.
fn dfvm_closure_record(cname: i64, body_off: i64, ncap: i64, cap_name: i64, cap_off: i64) (r: i64)
{
    let t: i64 = 0
    let size: i64 = 0
    let i: i64 = 0
    mut size = 8 + ncap * 8
    mut t = dfvm_temp("__dfvm_cl")
    mut r = dfvm_ins_i64(size)
    mut r = dfvm_ins_builtin(97, 1)
    mut r = dfvm_ins_slot(65, t, "__dfvm_cl")
    // the code
    mut r = dfvm_ins_slot(64, t, "__dfvm_cl")
    mut r = dfvm_ins_fn(cname, body_off)
    mut r = dfvm_ins_mem(1, 0)
    // the copies
    mut i = 0
    while i < ncap {
        mut r = dfvm_ins_slot(64, t, "__dfvm_cl")
        mut r = dfvm_ins_i64(8 + i * 8)
        mut r = dfvm_ins(16)
        mut r = dfvm_ins_slot(64, __mem_load(cap_off + i * 8), __mem_load(cap_name + i * 8))
        mut r = dfvm_ins_mem(1, 0)
        mut i = i + 1
    }
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins_slot(64, t, "__dfvm_cl")
    mut r = dfvm_ins(17)
    mut r = 0
}

// 1 when the statements nd assign the variable name: a `mut name = ...`
// or `let name ...`, or a compound assignment to it, anywhere in them,
// also inside if, while, for, loop and match.  Closures are not looked
// into: their variables are their own.
fn assigns_name(nd: i64, name: i64) (r: i64)
{
    let s: i64 = 0
    let k: i64 = 0
    let t: i64 = 0
    let found: i64 = 0
    mut found = 0
    mut s = nd
    while s > 0 {
        mut k = __mem_load(g_ast_kind + s * 8)
        if k == 20 {
            if assigns_name(__mem_load(g_ast_a + s * 8), name) == 1 { mut found = 1 }
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            if k == 10 {
                if my_str_eq(__mem_load(g_ast_val + s * 8), name) == 1 { mut found = 1 }
            }
            if k == 32 {
                mut t = __mem_load(g_ast_a + s * 8)
                while t > 0 {
                    if my_str_eq(__mem_load(g_ast_val + __mem_load(g_ast_a + t * 8) * 8), name) == 1 { mut found = 1 }
                    mut t = __mem_load(g_ast_b + t * 8)
                }
            }
            if k == 9 {
                mut t = __mem_load(g_ast_a + s * 8)
                if t > 0 {
                    if __mem_load(g_ast_kind + t * 8) == 3 {
                        if my_str_eq(__mem_load(g_ast_val + t * 8), name) == 1 { mut found = 1 }
                    }
                }
            }
            if k == 11 {
                if assigns_name(__mem_load(g_ast_b + s * 8), name) == 1 { mut found = 1 }
                if assigns_name(__mem_load(g_ast_c + s * 8), name) == 1 { mut found = 1 }
            }
            if k == 12 {
                if assigns_name(__mem_load(g_ast_b + s * 8), name) == 1 { mut found = 1 }
            }
            if k == 13 {
                if assigns_name(__mem_load(g_ast_c + s * 8), name) == 1 { mut found = 1 }
            }
            if k == 17 {
                if assigns_name(__mem_load(g_ast_b + s * 8), name) == 1 { mut found = 1 }
            }
            if k == 18 {
                if assigns_name(__mem_load(g_ast_b + s * 8), name) == 1 { mut found = 1 }
            }
            if k == 42 {
                if assigns_name(__mem_load(g_ast_a + s * 8), name) == 1 { mut found = 1 }
            }
            mut s = 0
        }
    }
    mut r = found
}

// The body of a closure that is a block, written like the body of a
// function (dfvm_func_body): the value of the last statement becomes the
// result when the closure declares one and never assigns it, and the
// result variable is what the closure returns.
fn dfvm_closure_block(extra: i64, rets: i64, body: i64) (r: i64)
{
    let res_name: i64 = 0
    let res_off: i64 = 0
    let last_nd: i64 = 0
    if rets > 0 {
        if body > 0 {
            mut res_name = extract_name(rets)
            if res_name > 0 {
                mut res_off = var_lookup(res_name)
                mut last_nd = find_last_stmt(body)
                if res_off >= 0 {
                    if last_nd > 0 {
                        if last_nd == ast_field(extra, g_ast_c) {
                            mut g_dfvm_last = last_nd
                            mut g_dfvm_last_off = res_off
                            mut g_dfvm_last_name = res_name
                        }
                    }
                }
            }
        }
    }
    if body > 0 {
        mut r = dfvm_stmt(body)
    }
    mut g_dfvm_last = 0
    mut r = dfvm_retval(rets, code_words(g_dfvm_ret_code))
    mut r = 0
}

// A closure.  Its code is a function of its own, "__cl_N", written where
// the closure stands with a branch around it.
//
// The closure sees its parameters, the globals and the variables of the
// function around it.  Of those variables it gets a copy, made when the
// closure is made: what the closure changes afterwards, it changes in its
// own copy, which it keeps from call to call, and the function never
// sees it.  A closure without such variables is a plain function value
// (push_fn).  One with such variables is a record that holds the copies
// (dfvm_closure_record); its function gets the address of the record as
// one more parameter after its own, `__dfvm_env`.
//
// Which variables: the names the parser found in the closure
// (clo_free_names) that are variables of the function around it now.
// Not the hidden locals of the compiler, and not the variable that the let
// around the closure is declaring.  Of a slice or a struct every word is
// taken over.
fn dfvm_closure(nd: i64) (r: i64)
{
    let params: i64 = 0
    let body: i64 = 0
    let extra: i64 = 0
    let is_block: i64 = 0
    let rets: i64 = 0
    let free: i64 = 0
    let saved_vc: i64 = 0
    let cname: i64 = 0
    let p: i64 = 0
    let pn: i64 = 0
    let lvc: i64 = 0
    let br_pos: i64 = 0
    let body_off: i64 = 0
    let ncap: i64 = 0
    let cap_name: i64 = 0
    let cap_off: i64 = 0
    let cap_type: i64 = 0
    let cap_fret: i64 = 0
    let res_float: i64 = 0
    let q: i64 = 0
    let fnm: string = 0
    let ok: i64 = 0
    let env_off: i64 = 0
    mut params = ast_field(nd, g_ast_a)
    mut body = ast_field(nd, g_ast_b)
    mut extra = ast_field(nd, g_ast_c)
    if extra > 0 {
        mut is_block = ast_field(extra, g_ast_val)
        mut rets = ast_field(extra, g_ast_a)
        mut free = ast_field(extra, g_ast_b)
    }
    mut saved_vc = g_var_count
    // The variables the closure takes over
    mut ncap = 0
    if saved_vc > 0 {
        mut q = free
        while q > 0 {
            mut ncap = ncap + 1
            mut q = __mem_load(g_ast_b + q * 8)
        }
    }
    let w: i64 = 0
    let wn: i64 = 0
    if ncap > 0 {
        // the words of all variables
        mut q = free
        mut ncap = 0
        while q > 0 {
            mut fnm = __mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8)
            if var_lookup(fnm) >= 0 { mut ncap = ncap + code_words(var_type_lookup(fnm)) }
            mut q = __mem_load(g_ast_b + q * 8)
        }
        mut cap_name = malloc(ncap * 8 + 8)
        mut cap_off = malloc(ncap * 8 + 8)
        mut cap_type = malloc(ncap * 8 + 8)
        mut cap_fret = malloc(ncap * 8 + 8)
        mut ncap = 0
        mut q = free
        while q > 0 {
            mut fnm = __mem_load(g_ast_val + __mem_load(g_ast_a + q * 8) * 8)
            mut ok = 1
            if __byte_load(fnm, 0) == 95 {
                if __byte_load(fnm, 1) == 95 { mut ok = 0 }
            }
            if ok == 1 {
                if var_lookup(fnm) < 0 { mut ok = 0 }
            }
            if ok == 1 {
                if g_dfvm_let_new != 0 {
                    if my_str_eq(g_dfvm_let_new, fnm) == 1 { mut ok = 0 }
                }
            }
            if ok == 1 {
                mut wn = code_words(var_type_lookup(fnm))
                mut w = 0
                while w < wn {
                    __mem_store(cap_name + ncap * 8, dfvm_field_slot_name(fnm, w * 8))
                    __mem_store(cap_off + ncap * 8, var_lookup(dfvm_field_slot_name(fnm, w * 8)))
                    __mem_store(cap_type + ncap * 8, 0)
                    __mem_store(cap_fret + ncap * 8, 0)
                    if w == 0 {
                        __mem_store(cap_type + ncap * 8, var_type_lookup(fnm))
                        __mem_store(cap_fret + ncap * 8, var_fret_lookup(fnm))
                    }
                    mut ncap = ncap + 1
                    mut w = w + 1
                }
            }
            mut q = __mem_load(g_ast_b + q * 8)
        }
    }
    if ncap > 250 {
        mut r = compile_error("a closure uses too many variables of the function around it (limit 250 words)", 0)
        mut ncap = 250
    }
    // Branch over the closure body
    mut br_pos = dfvm_br_fwd(80)
    // Every closure gets a name of its own, "__cl_N", in a buffer of its
    // own (dfvm_closure_name).
    let cn: i64 = 0
    mut cn = g_closure_counter
    mut cname = dfvm_closure_name(cn)
    mut g_closure_counter = g_closure_counter + 1
    // Register the closure function at current position
    mut r = dfvm_fn_add(g_dfvm, cname)
    mut body_off = dfvm_pos(g_dfvm)
    mut r = dfvm_func_begin(cname)
    // Save the variable table of the function around the closure: the
    // closure's own variables take its place.  (The float marks were not
    // saved before, and the first variables of the function lost them.)
    let vtbl_size: i64 = 0
    let vbuf_name: i64 = 0
    let vbuf_off: i64 = 0
    let vbuf_type: i64 = 0
    let vbuf_cap: i64 = 0
    let vbuf_fret: i64 = 0
    let si: i64 = 0
    mut vtbl_size = saved_vc
    if vtbl_size > 0 {
        mut vbuf_name = malloc(vtbl_size * 8)
        mut vbuf_off = malloc(vtbl_size * 8)
        mut vbuf_type = malloc(vtbl_size * 8)
        mut vbuf_cap = malloc(vtbl_size * 8)
        mut vbuf_fret = malloc(vtbl_size * 8)
        mut si = 0
        while si < vtbl_size {
            __mem_store(vbuf_name + si * 8, __mem_load(g_var_name + si * 8))
            __mem_store(vbuf_off + si * 8, __mem_load(g_var_off + si * 8))
            __mem_store(vbuf_type + si * 8, __mem_load(g_var_type + si * 8))
            __mem_store(vbuf_cap + si * 8, __mem_load(g_var_cap + si * 8))
            __mem_store(vbuf_fret + si * 8, __mem_load(g_var_fret + si * 8))
            mut si = si + 1
        }
    }
    // The slots of the closure's function: its parameters, the record,
    // its result variables, and one local for every variable taken over.
    mut g_var_count = 0
    mut lvc = 0
    // (a slice or a struct takes a slot for every word, as in a function:
    // dfvm_param_decl)
    mut p = params
    while p > 0 {
        mut pn = extract_name(p)
        if pn > 0 {
            mut lvc = dfvm_param_decl(pn, type_code(extract_type(p)), lvc, "param")
        }
        mut p = extract_next(p)
    }
    mut env_off = 0
    if ncap > 0 {
        mut env_off = lvc
        mut r = dfvm_var_add("__dfvm_env", lvc)
        mut r = dfvm_slot_decl("param", "__dfvm_env")
        mut lvc = lvc + 1
    }
    mut p = rets
    while p > 0 {
        mut pn = extract_name(p)
        if pn > 0 {
            mut lvc = dfvm_param_decl(pn, type_code(extract_type(p)), lvc, "ret")
        }
        mut p = extract_next(p)
    }
    mut si = 0
    while si < ncap {
        mut pn = __mem_load(cap_name + si * 8)
        mut r = dfvm_var_add(pn, lvc)
        mut r = var_type_add(pn, __mem_load(cap_type + si * 8))
        mut r = var_fret_add(pn, __mem_load(cap_fret + si * 8))
        __mem_store(g_var_cap + lvc * 8, 8 + si * 8)
        mut r = dfvm_slot_decl("local", pn)
        mut lvc = lvc + 1
        mut si = si + 1
    }
    mut g_var_count = lvc
    // What belongs to the function around the closure and not to it
    let saved_outer: i64 = 0
    let saved_outer_n: i64 = 0
    let saved_self: i64 = 0
    let saved_ncap: i64 = 0
    let saved_env: i64 = 0
    let saved_let: i64 = 0
    let saved_cv: i64 = 0
    let saved_last: i64 = 0
    let saved_last_off: i64 = 0
    let saved_last_name: i64 = 0
    let saved_loop: i64 = 0
    let saved_match: i64 = 0
    let saved_coro: i64 = 0
    let saved_rgn: i64 = 0
    let saved_lrgn: i64 = 0
    mut saved_outer = g_dfvm_outer
    mut saved_outer_n = g_dfvm_outer_n
    mut saved_self = g_dfvm_outer_self
    mut saved_ncap = g_dfvm_ncap
    mut saved_env = g_dfvm_env_off
    mut saved_let = g_dfvm_let_new
    mut saved_cv = g_dfvm_cv_depth
    mut saved_last = g_dfvm_last
    mut saved_last_off = g_dfvm_last_off
    mut saved_last_name = g_dfvm_last_name
    mut saved_loop = g_dfvm_loop
    mut saved_match = g_dfvm_match_depth
    mut saved_coro = g_dfvm_in_coro
    mut saved_rgn = g_dfvm_rgn
    mut saved_lrgn = g_dfvm_loop_rgn
    mut g_dfvm_rgn = 0
    mut g_dfvm_loop_rgn = 0
    // a closure has no contracts of its own, and not those around it
    let saved_ens: i64 = 0
    mut saved_ens = g_dfvm_ens
    mut g_dfvm_ens = 0
    mut g_dfvm_outer = vbuf_name
    mut g_dfvm_outer_n = vtbl_size
    mut g_dfvm_outer_self = saved_let
    mut g_dfvm_ncap = ncap
    mut g_dfvm_env_off = env_off
    mut g_dfvm_let_new = 0
    mut g_dfvm_cv_depth = 0
    mut g_dfvm_last = 0
    mut g_dfvm_loop = 0
    mut g_dfvm_match_depth = 0
    mut g_dfvm_in_coro = 0
    mut r = dfvm_params_cut(params)
    // The type code of the result: with a result declaration its type
    // says it, without one the expression does (a literal float alone is
    // an f64).  A slice result is given with ret2, both words.
    let saved_ret: i64 = 0
    let saved_multi: i64 = 0
    mut saved_ret = g_dfvm_ret_code
    // a return in the closure is the closure's, which gives one result
    let saved_rets: i64 = 0
    mut saved_multi = g_dfvm_multi
    mut saved_rets = g_dfvm_rets
    mut g_dfvm_multi = 0
    mut g_dfvm_rets = rets
    mut res_float = 0
    if is_block == 1 {
        if rets > 0 { mut res_float = type_code(extract_type(rets)) }
        mut g_dfvm_ret_code = res_float
        mut r = dfvm_closure_block(extra, rets, body)
    } else {
        if body > 0 {
            mut res_float = dfvm_type(body)
            if res_float == 3 { mut res_float = 1 }
            mut r = dfvm_value(body, res_float)
        }
    }
    mut g_dfvm_ret_code = saved_ret
    mut g_dfvm_multi = saved_multi
    mut g_dfvm_rets = saved_rets
    mut g_dfvm_outer = saved_outer
    mut g_dfvm_outer_n = saved_outer_n
    mut g_dfvm_outer_self = saved_self
    mut g_dfvm_ncap = saved_ncap
    mut g_dfvm_env_off = saved_env
    mut g_dfvm_let_new = saved_let
    mut g_dfvm_cv_depth = saved_cv
    mut g_dfvm_last = saved_last
    mut g_dfvm_last_off = saved_last_off
    mut g_dfvm_last_name = saved_last_name
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_match_depth = saved_match
    mut g_dfvm_in_coro = saved_coro
    mut g_dfvm_ens = saved_ens
    mut g_dfvm_rgn = saved_rgn
    mut g_dfvm_loop_rgn = saved_lrgn
    mut r = dfvm_ret(code_words(res_float))
    mut r = dfvm_func_end()
    // The skip branch lands here (after closure body)
    mut r = dfvm_br_here(br_pos)
    // Restore variable table
    if vtbl_size > 0 {
        mut si = 0
        while si < vtbl_size {
            __mem_store(g_var_name + si * 8, __mem_load(vbuf_name + si * 8))
            __mem_store(g_var_off + si * 8, __mem_load(vbuf_off + si * 8))
            __mem_store(g_var_type + si * 8, __mem_load(vbuf_type + si * 8))
            __mem_store(g_var_cap + si * 8, __mem_load(vbuf_cap + si * 8))
            __mem_store(g_var_fret + si * 8, __mem_load(vbuf_fret + si * 8))
            mut si = si + 1
        }
    }
    mut g_var_count = saved_vc
    // The closure's value: its function (in bytecode: its code offset),
    // or a record with the function and the copies
    if ncap == 0 {
        mut r = dfvm_ins_fn(cname, body_off)
    } else {
        mut r = dfvm_closure_record(cname, body_off, ncap, cap_name, cap_off)
    }
    mut g_dfvm_clo_fret = res_float
    mut r = 0
}

// === Expressions in the output ===

// 1 when s[i] and s.f on the expression nd are those of a slice: nd is
// a slice, or a part s[a..b] (which reports when s is none).
fn dfvm_slice_base(nd: i64) (r: i64)
{
    mut r = code_is_slice(dfvm_type(nd))
    if ast_field(nd, g_ast_kind) == 31 { mut r = 1 }
}

fn dfvm_expr(nd: i64) (r: i64)
{
    let st: i64 = 0
    mut r = 0
    mut st = 0
    if g_dfvm_kern == 1 {
        mut st = dfvm_vpre_begin(nd)
        mut r = dfvm_kexpr(nd)
    }
    if r == 0 {
        mut r = dfvm_expr_s(nd)
    }
    mut r = dfvm_vpre_end(st)
    mut r = 0
}

// The value a as one of type t.  A whole number is cut to the bits of a
// narrow type: its low bits, with the sign of the highest of them when t
// has a sign.
fn dfvm_change(a: i64, t: i64) (r: i64)
{
    if t == TY_U64 && dfvm_is_float(a) == 1 {
        mut r = dfvm_expr_to(a, 1)
        if g_dfvm_kern == 1 {
            mut r = error_at(ast_line(a), "a kernel fn does not convert a float to a u64 (i64(x) is a number that it can make)", 0)
        }
        mut r = dfvm_ins_builtin(146, 1)
    } else {
        mut r = dfvm_expr_to(a, type_code(t))
    }
    if ty_bits(t) < 64 && ck_fits(a, t) == 0 { mut r = dfvm_cut(t) }
    mut r = 0
}

// The parameters of a function value come as the caller has them, which
// may not know their types: every narrow one is cut to its type, at the
// start of the function.
fn dfvm_params_cut(params: i64) (r: i64)
{
    let p: i64 = 0
    let t: i64 = 0
    let name: i64 = 0
    mut p = params
    while p > 0 {
        mut t = extract_type(p)
        mut name = extract_name(p)
        if name > 0 && ty_bits(t) < 64 {
            mut r = dfvm_push_name(name)
            mut r = dfvm_cut(t)
            mut r = dfvm_assign(name)
        }
        mut p = extract_next(p)
    }
    mut r = 0
}

// The value on the stack cut to the narrow type t of whole numbers.
fn dfvm_cut(t: i64) (r: i64)
{
    let n: i64 = 0
    mut n = 64 - ty_bits(t)
    if ty_unsigned(t) == 1 {
        mut r = dfvm_ins_i64((1 << (64 - n)) - 1)
        mut r = dfvm_ins(48)
    } else {
        mut r = dfvm_ins_i64(n)
        mut r = dfvm_ins(52)
        mut r = dfvm_ins_i64(n)
        mut r = dfvm_ins(53)
    }
}

// dfvm_expr for an expression that is no vector.
fn dfvm_expr_s(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    mut a = ast_field(nd, g_ast_a)
    mut b = ast_field(nd, g_ast_b)
    // a slice or a struct where one word is wanted (dfvm_wide_push writes
    // all words where one is wanted)
    if ty_at(nd) >= 17 {
        if code_is_wide(dfvm_type(nd)) == 1 {
            mut r = dfvm_wide_error(nd, dfvm_type(nd))
            mut k = 1
            mut v = 0
        }
    }
    if k == 31 {
        mut r = error_at(ast_line(nd), "expected a slice", 0)
        mut k = 1
        mut v = 0
    }
    if k == 1 {
        mut r = dfvm_ins_i64(v)
    } else {
        if k == 2 {
            mut r = dfvm_ins_str(v)
        } else {
            if k == 3 {
                let off: i64 = 0
                if enum_lookup(v) >= 0 {
                    // a variant without a value: its number, where one
                    // word is wanted
                    mut r = dfvm_enum_push(v, 0, 1)
                } else {
                mut off = var_lookup(v)
                if off >= 0 {
                    mut r = dfvm_ins_slot(64, off, v)
                } else {
                    let goff: i64 = 0
                    mut goff = glob_lookup(v)
                    if goff >= 0 {
                        mut r = dfvm_ins_slot(66, goff, v)
                    } else {
                        if dfvm_fn_lookup(g_dfvm, v) < 0 {
                            if dfvm_outer_var(v) == 1 {
                                mut r = dfvm_outer_error(v)
                            } else {
                                mut r = compile_error("undefined variable or function", v)
                            }
                        }
                        mut r = dfvm_ins_fn_name(v)
                    }
                }
                }
            } else {
                if k == 5 {
                    let sa: i64 = 0
                    let sb: i64 = 0
                    let sv: i64 = 0
                    mut sa = a
                    mut sb = b
                    mut sv = v
                    if g_dfvm_kern == 0 && (sv == 9798 || sv == 31870) {
                        mut r = dfvm_short_circuit(sv, sa, sb)
                    } else {
                    if dfvm_float_binop(sv, sa, sb) == 0 {
                        if sv == 47 || sv == 37 {
                            mut r = dfvm_divide(nd, sa, sb)
                        } else {
                            mut r = dfvm_expr(sa)
                            mut r = dfvm_expr(sb)
                            if dfvm_string_eq(sv, sa, sb) == 0 {
                                if dfvm_unsigned_op(sv, nd, sa, sb) == 0 {
                                    mut r = dfvm_binop(sv)
                                }
                            }
                        }
                    }
                    }
                } else {
                    if k == 4 {
                        mut r = dfvm_call(v, a)
                    } else {
                        if k == 6 {
                            let fneg: i64 = 0
                            mut fneg = 0
                            if v == 45 {
                                mut fneg = dfvm_is_float(a)
                            }
                            if fneg == 1 {
                                mut r = dfvm_expr(a)
                                mut r = dfvm_fneg()
                            } else {
                                mut r = dfvm_expr(a)
                                mut r = dfvm_unop(v)
                            }
                        } else {
                            if k == 9 {
                                mut r = dfvm_set(a, b)
                            } else {
                                if k == 26 {
                                    // the bits of the nearest f64, found
                                    // by the lexer (fl_bits)
                                    mut r = dfvm_ins_i64(v)
                                } else {
                                    if k == 27 {
                                        mut r = dfvm_closure(nd)
                                    } else {
                                        if k == 8 {
                                            if dfvm_slice_base(a) == 1 {
                                                mut r = dfvm_slice_index(nd, 0, 0)
                                            } else {
                                                mut r = dfvm_load(nd)
                                            }
                                        } else {
                                            if k == 7 || k == 34 {
                                                mut r = dfvm_load(nd)
                                            } else {
                                                if k == 25 {
                                                    mut r = dfvm_await(a)
                                                } else {
                                                    if k == 33 {
                                                        mut r = dfvm_change(a, v)
                                                    } else {
                                                        if k == 35 {
                                                            mut r = dfvm_place_addr(a)
                                                        } else {
                                                            if k == 36 {
                                                                mut r = dfvm_make(v)
                                                            } else {
                                                                if k == 39 {
                                                                    mut r = dfvm_wide_push(a, ty_at(a))
                                                                    mut r = dfvm_box(code_words(ty_at(a)))
                                                                } else {
                                                                    if k == 41 {
                                                                        mut r = dfvm_send(a)
                                                                    } else {
                                                                        if k == 43 {
                                                                            mut r = dfvm_load(nd)
                                                                        } else {
                                                                            mut r = dfvm_ins(4)
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    mut r = 0
}

// await E.  Outside
// of a coroutine it resumes the coroutine E once and is the value that
// one yields.  In a coroutine it resumes E again and again, and yields
// every value E yields to its own resumer, until E has finished; its
// value is then the result of E.  Two hidden locals keep the coroutine
// and the last value.
fn dfvm_await(e: i64) (r: i64)
{
    let w: i64 = 0
    let v: i64 = 0
    let top: i64 = 0
    let out: i64 = 0
    let in_coro: i64 = 0
    mut in_coro = g_dfvm_in_coro
    mut r = dfvm_expr(e)
    if in_coro == 0 {
        mut r = dfvm_ins_builtin(15, 1)
    } else {
        mut w = dfvm_temp("__dfvm_w")
        mut v = dfvm_temp("__dfvm_v")
        mut r = dfvm_ins_slot(65, w, "__dfvm_w")
        mut top = dfvm_loop_head()
        mut r = dfvm_ins_slot(64, w, "__dfvm_w")
        mut r = dfvm_ins_builtin(15, 1)
        mut r = dfvm_ins_slot(65, v, "__dfvm_v")
        mut r = dfvm_ins_slot(64, w, "__dfvm_w")
        mut r = dfvm_ins_builtin(16, 1)
        mut out = dfvm_br_fwd(81)
        mut r = dfvm_ins_slot(64, v, "__dfvm_v")
        mut r = dfvm_ins(144)
        mut r = dfvm_br_back(80, top)
        mut r = dfvm_br_here(out)
        mut r = dfvm_ins_slot(64, v, "__dfvm_v")
    }
    mut r = 0
}

// a && b and a || b outside a kernel: b is evaluated only when a does not
// decide the value.  The value waits in a hidden local.
fn dfvm_short_circuit(op: i64, a: i64, b: i64) (r: i64)
{
    let t: i64 = 0
    let out: i64 = 0
    mut r = dfvm_expr(a)
    mut t = dfvm_temp("__dfvm_sc")
    mut r = dfvm_ins_slot(65, t, "__dfvm_sc")
    mut r = dfvm_ins_slot(64, t, "__dfvm_sc")
    if op == 9798 {
        mut out = dfvm_br_fwd(82)
    } else {
        mut out = dfvm_br_fwd(81)
    }
    mut r = dfvm_expr(b)
    mut r = dfvm_ins_slot(65, t, "__dfvm_sc")
    mut r = dfvm_br_here(out)
    mut r = dfvm_ins_slot(64, t, "__dfvm_sc")
    mut r = 0
}

// a / b and a % b of whole numbers.  A divisor that may be 0 is checked:
// the program ends with a message that has the file and the line, as it
// does when the index of a slice is wrong, and on every processor alike.
// The runtime (dfvm_rt.al) is compiled without the check, as it cannot
// have the name of a file: its divisors are never 0.
fn dfvm_divide(nd: i64, a: i64, b: i64) (r: i64)
{
    let op: i64 = 0
    let name: string = 0
    let br: i64 = 0
    let line: i64 = 0
    mut op = 19
    if ast_field(nd, g_ast_val) == 37 { mut op = 20 }
    if ty_at(nd) == TY_U64 { mut op = op + 7 }
    mut line = ast_line(nd) + (3 << 40)
    mut r = dfvm_expr(a)
    if g_no_div == 1 || (ck_const(b) == 1 && g_ck_cv != 0) || vc_drop(nd) == 1 {
        mut r = dfvm_expr(b)
    } else {
        // a local is loaded twice, any other divisor waits in a hidden one
        if ast_field(b, g_ast_kind) == 3 {
            if var_lookup(ast_field(b, g_ast_val)) >= 0 && var_cap_lookup(ast_field(b, g_ast_val)) == 0 {
                mut name = ast_field(b, g_ast_val)
            }
        }
        if name == 0 {
            mut r = dfvm_expr(b)
            mut name = "__dfvm_dv"
            mut r = dfvm_temp(name)
            mut r = dfvm_ins_slot(65, r, name)
        }
        mut r = dfvm_push_name(name)
        if g_dfvm_kern == 1 {
            mut br = dfvm_br_fwd(82)
            mut r = dfvm_kfail_add(br, line, name, name, 0)
        } else {
            mut br = dfvm_br_fwd(81)
            mut r = dfvm_bounds_fail(line, name, name)
            mut r = dfvm_br_here(br)
        }
        mut r = dfvm_push_name(name)
    }
    mut r = dfvm_ins(op)
}

// a == b and a != b of two strings compare their bytes.  Both lie on the
// stack.  Returns 0 without writing anything for everything else.
fn dfvm_string_eq(op: i64, a: i64, b: i64) (r: i64)
{
    let done: i64 = 0
    if ty_at(a) == TY_STR && ty_at(b) == TY_STR {
        if op == 15677 || op == 8645 {
            mut r = dfvm_ins_builtin(29, 2)
            if op == 8645 { mut r = dfvm_ins(51) }
            mut done = 1
        }
    }
    mut r = done
}

// >> and the comparisons of u64 values, which lie on the stack.  Returns
// 0 without writing anything for everything else.
fn dfvm_unsigned_op(op: i64, nd: i64, a: i64, b: i64) (r: i64)
{
    let done: i64 = 0
    if op == 15854 && ty_at(a) == TY_U64 {
        mut r = dfvm_ins(54)
        mut done = 1
    }
    if ty_at(a) == TY_U64 || ty_at(b) == TY_U64 {
        if op == 60 || op == 15485 || op == 62 || op == 15997 {
            mut done = 1
            // a < b, a <= b; a > b is the opposite of a <= b
            if op == 60 || op == 15997 { mut r = dfvm_ins(38) } else { mut r = dfvm_ins(39) }
            if op == 62 || op == 15997 { mut r = dfvm_ins(51) }
        }
    }
    mut r = done
}

fn dfvm_binop(op: i64) (r: i64)
{
    if op == 43 { mut r = dfvm_ins(16) } else {
    if op == 45 { mut r = dfvm_ins(17) } else {
    if op == 42 { mut r = dfvm_ins(18) } else {
    if op == 47 { mut r = dfvm_ins(19) } else {
    if op == 37 { mut r = dfvm_ins(20) } else {
    if op == 15677 { mut r = dfvm_ins(32) } else {
    if op == 8645 { mut r = dfvm_ins(33) } else {
    if op == 60 { mut r = dfvm_ins(34) } else {
    if op == 62 { mut r = dfvm_ins(36) } else {
    if op == 15485 { mut r = dfvm_ins(35) } else {
    if op == 15997 { mut r = dfvm_ins(37) } else {
    if op == 38 { mut r = dfvm_ins(48) } else {
    if op == 124 { mut r = dfvm_ins(49) } else {
    if op == 94 { mut r = dfvm_ins(50) } else {
    if op == 15854 { mut r = dfvm_ins(53) } else {
    if op == 15420 { mut r = dfvm_ins(52) } else {
    // && and || of a kernel fn work on the bits and evaluate both sides
    // (dfvm_short_circuit elsewhere)
    if op == 9798 { mut r = dfvm_ins(48) } else {
    if op == 31870 { mut r = dfvm_ins(49) }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    mut r = 0
}

fn dfvm_unop(op: i64) (r: i64)
{
    if op == 45 { mut r = dfvm_ins(25) } else {
    if op == 33 { mut r = dfvm_ins(51) }
    }
    // The bitwise not, ! of an integer: there is no opcode for it, so x ^ -1
    if op == 126 {
        mut r = dfvm_ins_i64(0 - 1)
        mut r = dfvm_ins(50)
    }
    mut r = 0
}

fn dfvm_eval_args(first_arg: i64) (r: i64)
{
    let count: i64 = 0
    let cur: i64 = 0
    let farg: i64 = 0
    let afn: i64 = 0
    let pt: i64 = 0
    let pi: i64 = 0
    // The place of the argument that must be a float, 0 when there is
    // none (dfvm_call_other sets it for the call it is about to write).
    // The arguments may hold calls of their own, so it is taken here and
    // cleared.
    mut farg = g_dfvm_float_place
    mut g_dfvm_float_place = 0
    mut afn = g_dfvm_arg_fn
    mut g_dfvm_arg_fn = 0
    // 1 for the arguments of a call of a function value: a slice or a
    // struct is passed as its words
    let avalue: i64 = 0
    mut avalue = g_dfvm_args_value
    mut g_dfvm_args_value = 0
    mut count = 0
    mut pi = 0
    mut cur = first_arg
    while cur > 0 {
        let k: i64 = 0
        let actual: i64 = 0
        let nxt: i64 = 0
        mut k = __mem_load(g_ast_kind + cur * 8)
        mut actual = cur
        mut nxt = 0
        if k == 20 {
            mut actual = __mem_load(g_ast_a + cur * 8)
            mut nxt = __mem_load(g_ast_b + cur * 8)
        }
        // An argument for a float parameter of a function of the program
        // is converted to its type; others are passed as they are.  A
        // slice or a struct takes an argument for each of its words.
        mut pt = 0 - 1
        if afn > 0 {
            mut pt = dfvm_param_type(afn, pi)
            if code_is_float(pt) + code_is_wide(pt) == 0 { mut pt = 0 - 1 }
        }
        if avalue == 1 {
            if code_is_wide(dfvm_type(actual)) == 1 { mut pt = dfvm_type(actual) }
        }
        mut r = dfvm_value(actual, pt)
        mut count = count + code_words(pt)
        mut pi = pi + 1
        if count == farg {
            mut r = dfvm_conv(1, actual)
        }
        mut cur = nxt
    }
    mut r = count
}

// === Calls ===

// The type code of parameter number index (from 0) of the function node
// fnd, 0 when it has fewer.
fn dfvm_param_type(fnd: i64, index: i64) (r: i64)
{
    let p: i64 = 0
    let i: i64 = 0
    mut r = 0
    mut i = 0
    mut p = __mem_load(g_ast_a + fnd * 8)
    while p > 0 {
        if extract_name(p) > 0 {
            if i == index {
                mut r = type_code(extract_type(p))
            }
            mut i = i + 1
        }
        mut p = extract_next(p)
    }
}

// The expression of argument number index (from 0) in the argument list
// that starts at first_arg, 0 when the list is shorter.
fn dfvm_arg_node(first_arg: i64, index: i64) (r: i64)
{
    let cur: i64 = 0
    let actual: i64 = 0
    let nxt: i64 = 0
    let i: i64 = 0
    let found: i64 = 0
    mut cur = first_arg
    mut i = index
    mut found = 0
    while cur > 0 {
        mut actual = cur
        mut nxt = 0
        if __mem_load(g_ast_kind + cur * 8) == 20 {
            mut actual = __mem_load(g_ast_a + cur * 8)
            mut nxt = __mem_load(g_ast_b + cur * 8)
        }
        if i == 0 {
            mut found = actual
            mut nxt = 0
        }
        mut i = i - 1
        mut cur = nxt
    }
    mut r = found
}

fn dfvm_fn_offset(sg: i64, idx: i64) (r: i64)
{
    let fns: i64 = 0
    mut fns = __mem_load(sg + 72)
    mut r = __mem_load(fns + idx * 16 + 8)
}

// The call of the builtin that the alang name sname calls, whose nargs
// arguments lie on the stack.
fn dfvm_emit_builtin(sname: i64, nargs: i64) (r: i64)
{
    let bid: i64 = 0
    let want: i64 = 0
    mut bid = dfvm_builtin_bid(sname)
    mut want = __mem_load(g_bi_args + bid * 8)
    if want >= 0 {
        if nargs != want {
            mut r = compile_error("wrong number of arguments", sname)
        }
    }
    if bid != 156 && bid != 157 { mut r = dfvm_ins_builtin(bid, nargs) }
    // a new string in a region is the region's
    if g_dfvm_rgn > 0 {
        if bid == 25 || bid == 26 || bid == 148 || bid == 149 || bid == 150 {
            mut r = dfvm_push_name(dfvm_rgn_name(g_dfvm_rgn))
            mut r = dfvm_ins_builtin(167, 2)
        }
    }
    mut r = 0
}

// The n-th argument of a call, counted from 0 (0 when there is none).
fn dfvm_arg(first_arg: i64, n: i64) (r: i64)
{
    let cur: i64 = 0
    let i: i64 = 0
    let actual: i64 = 0
    mut r = 0
    mut cur = first_arg
    mut i = 0
    while cur > 0 {
        mut actual = cur
        if __mem_load(g_ast_kind + cur * 8) == 20 {
            mut actual = __mem_load(g_ast_a + cur * 8)
            mut cur = __mem_load(g_ast_b + cur * 8)
        } else {
            mut cur = 0
        }
        if i == n {
            mut r = actual
            mut cur = 0
        }
        mut i = i + 1
    }
}

// The number of arguments of a call.
fn dfvm_arg_count(first_arg: i64) (r: i64)
{
    let cur: i64 = 0
    let n: i64 = 0
    mut cur = first_arg
    mut n = 0
    while cur > 0 {
        if __mem_load(g_ast_kind + cur * 8) == 20 {
            mut cur = __mem_load(g_ast_b + cur * 8)
        } else {
            mut cur = 0
        }
        mut n = n + 1
    }
    mut r = n
}

// The slot of the hidden local that keeps the value of a store.
fn dfvm_store_temp() (r: i64)
{
    let off: i64 = 0
    mut off = var_lookup("__dfvm_t")
    if off < 0 {
        mut off = g_var_count
        mut r = dfvm_var_add("__dfvm_t", off)
        mut r = dfvm_slot_decl("local", "__dfvm_t")
    }
    mut r = off
}

// The end of __mem_store and __byte_store: the address and the value are
// on the stack.  When the value of the call is used (want == 1) it is the
// value stored; a hidden local keeps it.
fn dfvm_store_tail(ty: i64, want: i64) (r: i64)
{
    let t: i64 = 0
    if want == 0 {
        mut r = dfvm_ins_mem(1, ty)
        mut g_dfvm_left = 0
    } else {
        mut t = dfvm_store_temp()
        mut r = dfvm_ins_slot(65, t, "__dfvm_t")
        mut r = dfvm_ins_slot(64, t, "__dfvm_t")
        mut r = dfvm_ins_mem(1, ty)
        mut r = dfvm_ins_slot(64, t, "__dfvm_t")
        mut g_dfvm_left = 1
    }
    mut r = 0
}

// __mem_load, __mem_store, __byte_load, __byte_store and __syscall are
// DFVM instructions, not builtin calls.  Returns 1 when name is one of
// them, after writing the instructions.
// make([T], n) (node nd of the slice type t): n * size bytes from alloc
// (in a region from its arena), all 0, and 1 byte for n = 0 (alloc gives
// no memory for 0 bytes); the two words of the slice on the stack.  A
// slice whose length is more than its memory would let s[i] write
// anywhere: so n must be 0 or more and n * size at most 2^48 bytes (n *
// size does not wrap around then), and alloc must give the memory, else
// the program ends with the message of bounds_fail (kind 4).  As the
// checks of indexes, --no-bounds-check leaves them out.
fn dfvm_make_slice(nd: i64, t: i64) (r: i64)
{
    let d: i64 = 0
    let tn: string = 0
    let tp: string = 0
    let sz: i64 = 0
    let br: i64 = 0
    let line: i64 = 0
    mut line = ast_line(nd)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    mut tn = dfvm_sl_temp("__sl_m", d)
    mut tp = dfvm_sl_temp("__sl_mp", d)
    mut r = dfvm_expr_to(ast_field(nd, g_ast_a), 0)
    mut r = dfvm_assign(tn)
    mut g_dfvm_sl_depth = d
    mut sz = slice_elem_size(t)
    // 0 <= n <= 2^48 / size: one comparison without the sign
    if g_no_bounds == 0 {
        mut r = dfvm_push_name(tn)
        mut r = dfvm_ins_i64(281474976710656 / sz)
        mut r = dfvm_ins(39)
        mut br = dfvm_br_fwd(81)
        mut r = dfvm_make_fail(line, tn, sz)
        mut r = dfvm_br_here(br)
    }
    if g_dfvm_rgn > 0 { mut r = dfvm_push_name(dfvm_rgn_name(g_dfvm_rgn)) }
    mut r = dfvm_push_name(tn)
    if sz > 1 {
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(18)
    }
    mut r = dfvm_push_name(tn)
    mut r = dfvm_ins(51)
    mut r = dfvm_ins(16)
    if g_dfvm_rgn > 0 {
        mut r = dfvm_ins_builtin(165, 2)
    } else {
        mut r = dfvm_ins_builtin(31, 1)
    }
    // alloc gives 0 or a negative number when there is no memory
    if g_no_bounds == 0 {
        mut r = dfvm_assign(tp)
        mut r = dfvm_push_name(tp)
        mut r = dfvm_ins_i64(4096)
        mut r = dfvm_ins(37)
        mut br = dfvm_br_fwd(81)
        mut r = dfvm_make_fail(line, tn, sz)
        mut r = dfvm_br_here(br)
        mut r = dfvm_push_name(tp)
    }
    mut r = dfvm_push_name(tn)
}

// [a, b, c] (node nd of the slice type t): memory for the elements as
// make([T], n) takes it, the elements stored one after the other, and the
// two words of the slice on the stack.
fn dfvm_slice_lit(nd: i64, t: i64) (r: i64)
{
    let d: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let sz: i64 = 0
    let words: i64 = 0
    let br: i64 = 0
    let line: i64 = 0
    let tp: string = 0
    let tn: string = 0
    mut line = ast_line(nd)
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut n = n + 1
        mut w = ast_field(w, g_ast_b)
    }
    mut c = slice_elem_code(t)
    mut words = code_words(c)
    mut sz = slice_elem_size(t)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    mut tp = dfvm_sl_temp("__sl_lp", d)
    mut tn = dfvm_sl_temp("__sl_ln", d)
    mut r = dfvm_ins_i64(n)
    mut r = dfvm_assign(tn)
    if g_dfvm_rgn > 0 { mut r = dfvm_push_name(dfvm_rgn_name(g_dfvm_rgn)) }
    // n * size bytes, as free(xs) gives them back
    mut r = dfvm_ins_i64(n * sz)
    if g_dfvm_rgn > 0 {
        mut r = dfvm_ins_builtin(165, 2)
    } else {
        mut r = dfvm_ins_builtin(31, 1)
    }
    mut r = dfvm_assign(tp)
    if g_no_bounds == 0 {
        mut r = dfvm_push_name(tp)
        mut r = dfvm_ins_i64(4096)
        mut r = dfvm_ins(37)
        mut br = dfvm_br_fwd(81)
        mut r = dfvm_make_fail(line, tn, sz)
        mut r = dfvm_br_here(br)
    }
    mut w = ast_field(nd, g_ast_a)
    mut i = 0
    while w > 0 {
        if words == 1 {
            mut r = dfvm_push_name(tp)
            mut r = dfvm_add_off(i * sz)
            mut r = dfvm_expr_to(ast_field(w, g_ast_a), c)
            mut r = dfvm_ins_mem(1, slice_elem_mem(t, 1))
        } else {
            mut r = dfvm_value(ast_field(w, g_ast_a), c)
            mut r = dfvm_mem_pop(tp, i * sz, words)
        }
        mut i = i + 1
        mut w = ast_field(w, g_ast_b)
    }
    mut r = dfvm_push_name(tp)
    mut r = dfvm_push_name(tn)
    mut g_dfvm_sl_depth = d
}

// The failed make([T], n) of the line (a place), with n in the local or
// global nname and elements of sz bytes: bounds_fail(FILE, LINE + 4 *
// 2^32, n, sz), which ends the program ("no memory for N elements of SZ
// bytes").
fn dfvm_make_fail(line: i64, nname: string, sz: i64) (r: i64)
{
    let f: string = 0
    mut f = file_of(line)
    if f == 0 { mut f = "?" }
    mut r = dfvm_ins_str(f)
    mut r = dfvm_ins_i64(line_of(line) + (4 << 32))
    mut r = dfvm_push_name(nname)
    mut r = dfvm_ins_i64(sz)
    mut r = dfvm_ins_builtin(142, 4)
    mut r = dfvm_ins(68)
    mut r = 0
}

// free(s) of a slice (ck_free): release(s.ptr, BYTES) with the bytes that
// make([T], n) took, n * size, or 1 for n = 0.
fn dfvm_free_slice(nd: i64) (r: i64)
{
    let d: i64 = 0
    let tn: string = 0
    let sz: i64 = 0
    let t: i64 = 0
    mut t = dfvm_type(nd)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    mut tn = dfvm_sl_temp("__sl_m", d)
    mut r = dfvm_value(nd, t)
    mut g_dfvm_sl_depth = d
    mut sz = slice_elem_size(t)
    if sz > 1 {
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(18)
    }
    mut r = dfvm_assign(tn)
    mut r = dfvm_push_name(tn)
    mut r = dfvm_push_name(tn)
    mut r = dfvm_ins(51)
    mut r = dfvm_ins(16)
    mut r = dfvm_ins_builtin(37, 2)
}

fn dfvm_mem_call(name: i64, first_arg: i64, want: i64) (r: i64)
{
    let kind: i64 = 0
    let n: i64 = 0
    let need: i64 = 0
    mut kind = 0
    if __byte_load(name, 0) == 95 {
        if __byte_load(name, 1) == 95 {
            if my_str_eq(name, "__mem_load") == 1 { mut kind = 1 }
            if my_str_eq(name, "__mem_store") == 1 { mut kind = 2 }
            if my_str_eq(name, "__byte_load") == 1 { mut kind = 3 }
            if my_str_eq(name, "__byte_store") == 1 { mut kind = 4 }
            if my_str_eq(name, "__syscall") == 1 { mut kind = 5 }
            if my_str_eq(name, "__free_slice") == 1 { mut kind = 6 }
            if my_str_eq(name, "__os_args") == 1 { mut kind = 7 }
        }
    }
    if kind > 0 {
        mut n = dfvm_arg_count(first_arg)
        mut need = n
        if kind == 1 { mut need = 1 }
        if kind == 2 { mut need = 2 }
        if kind == 3 { mut need = 2 }
        if kind == 4 { mut need = 3 }
        if kind == 6 { mut need = 1 }
        if kind == 7 { mut need = 0 }
        if kind == 5 {
            if n < 1 { mut need = 1 }
            if n > 7 { mut need = 7 }
        }
        if n != need {
            mut r = compile_error("wrong number of arguments", name)
            mut r = dfvm_ins(4)
            mut g_dfvm_left = 1
        } else {
            if kind == 1 {
                mut r = dfvm_expr(dfvm_arg(first_arg, 0))
                mut r = dfvm_ins_mem(0, 0)
                mut g_dfvm_left = 1
            }
            if kind == 2 {
                mut r = dfvm_expr(dfvm_arg(first_arg, 0))
                mut r = dfvm_expr(dfvm_arg(first_arg, 1))
                mut r = dfvm_store_tail(0, want)
            }
            if kind == 3 {
                mut r = dfvm_expr(dfvm_arg(first_arg, 0))
                mut r = dfvm_expr(dfvm_arg(first_arg, 1))
                mut r = dfvm_ins(16)
                mut r = dfvm_ins_mem(0, 10)
                mut g_dfvm_left = 1
            }
            if kind == 4 {
                mut r = dfvm_expr(dfvm_arg(first_arg, 0))
                mut r = dfvm_expr(dfvm_arg(first_arg, 1))
                mut r = dfvm_ins(16)
                mut r = dfvm_expr(dfvm_arg(first_arg, 2))
                mut r = dfvm_store_tail(10, want)
            }
            if kind == 5 {
                mut n = dfvm_eval_args(first_arg)
                mut r = dfvm_ins_syscall(n - 1)
                mut g_dfvm_left = 1
            }
            if kind == 6 {
                mut r = dfvm_free_slice(dfvm_arg(first_arg, 0))
                mut g_dfvm_left = 1
            }
            if kind == 7 {
                // os_args() as a call whose value is dropped: its first
                // word, as a call leaves it (dfvm_wide_push takes both)
                mut r = dfvm_push_name("os.argv")
                mut g_dfvm_left = 1
            }
        }
        mut r = 1
    } else {
        mut r = 0
    }
}

// The name "__dfvm_fN" of the hidden local that keeps the function value
// of a call at nesting level n.
fn dfvm_cv_name(n: i64) (r: i64)
{
    let buf: i64 = 0
    let len: i64 = 0
    let div: i64 = 0
    let m: i64 = 0
    mut buf = malloc(32)
    __byte_store(buf, 0, 95)
    __byte_store(buf, 1, 95)
    __byte_store(buf, 2, 100)
    __byte_store(buf, 3, 102)
    __byte_store(buf, 4, 118)
    __byte_store(buf, 5, 109)
    __byte_store(buf, 6, 95)
    __byte_store(buf, 7, 102)
    mut len = 8
    mut div = 1
    while n / div >= 10 {
        mut div = div * 10
    }
    mut m = n
    while div > 0 {
        __byte_store(buf, len, 48 + m / div)
        mut len = len + 1
        mut m = m - (m / div) * div
        mut div = div / 10
    }
    __byte_store(buf, len, 0)
    mut r = buf
}

// A call of a function value: `__call_fn(f, a, b)`, or `v(a, b)` where v
// is not a function of the file but a variable (a local first, then a
// global).  Returns 0 without writing anything when the call is neither.
//
// The value is a plain function value (the code of a function or of a
// closure that took nothing over) or, with a minus sign, the address of a
// closure's record (dfvm_closure_record).  It is kept in a hidden local:
//     negative:  code = the first word of the record; the arguments; the
//                record as one more argument; call_ptr
//     otherwise: code = the value; the arguments; call_ptr
fn dfvm_value_call(name: i64, first_arg: i64) (r: i64)
{
    let kind: i64 = 0
    let off: i64 = 0
    let goff: i64 = 0
    let args: i64 = 0
    let n: i64 = 0
    let depth: i64 = 0
    let t: i64 = 0
    let tname: i64 = 0
    let b1: i64 = 0
    let b2: i64 = 0
    let words: i64 = 0
    // a result of several words: push_ret2 or push_retn right after each
    // call_ptr
    mut words = g_dfvm_value_words
    mut g_dfvm_value_words = 1
    mut kind = 0
    mut args = first_arg
    if my_str_eq(name, "__call_fn") == 1 {
        if first_arg > 0 { mut kind = 1 }
    } else {
        if dfvm_fn_lookup(g_dfvm, name) < 0 {
            mut off = var_lookup(name)
            if off >= 0 {
                mut kind = 2
                if g_dfvm_let_new != 0 {
                    if my_str_eq(g_dfvm_let_new, name) == 1 { mut kind = 0 }
                }
            } else {
                mut goff = glob_lookup(name)
                if goff >= 0 { mut kind = 3 }
            }
            if kind == 0 {
                if dfvm_outer_var(name) == 1 {
                    mut r = dfvm_outer_error(name)
                }
            }
        }
    }
    if kind > 0 {
        if kind == 1 {
            if __mem_load(g_ast_kind + first_arg * 8) == 20 {
                mut r = dfvm_expr(__mem_load(g_ast_a + first_arg * 8))
                mut args = __mem_load(g_ast_b + first_arg * 8)
            } else {
                mut r = dfvm_expr(first_arg)
                mut args = 0
            }
        }
        if kind == 2 { mut r = dfvm_ins_slot(64, off, name) }
        if kind == 3 { mut r = dfvm_ins_slot(66, goff, name) }
        mut depth = g_dfvm_cv_depth
        mut tname = dfvm_cv_name(depth)
        mut t = dfvm_temp(tname)
        mut r = dfvm_ins_slot(65, t, tname)
        // the code
        mut r = dfvm_ins_slot(64, t, tname)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins(34)
        mut b1 = dfvm_br_fwd(82)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins_slot(64, t, tname)
        mut r = dfvm_ins(17)
        mut r = dfvm_ins_mem(0, 0)
        mut b2 = dfvm_br_fwd(80)
        mut r = dfvm_br_here(b1)
        mut r = dfvm_ins_slot(64, t, tname)
        mut r = dfvm_br_here(b2)
        // the arguments (every word of a slice or a struct is one)
        mut g_dfvm_cv_depth = depth + 1
        mut g_dfvm_args_value = 1
        mut n = dfvm_eval_args(args)
        mut g_dfvm_cv_depth = depth
        // the call, with the record behind the arguments when there is one
        mut r = dfvm_ins_slot(64, t, tname)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins(34)
        mut b1 = dfvm_br_fwd(82)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins_slot(64, t, tname)
        mut r = dfvm_ins(17)
        mut r = dfvm_ins_callptr(n + 2)
        mut r = dfvm_results(words)
        mut b2 = dfvm_br_fwd(80)
        mut r = dfvm_br_here(b1)
        mut r = dfvm_ins_callptr(n + 1)
        mut r = dfvm_results(words)
        mut r = dfvm_br_here(b2)
        mut kind = 1
    }
    mut r = kind
}

// A call.  The value of the call is left on the stack, except for a store
// in a call statement (see g_dfvm_discard and g_dfvm_left).
fn dfvm_call(name: i64, first_arg: i64) (r: i64)
{
    let want: i64 = 0
    let sname: i64 = 0
    mut sname = name
    let multi: i64 = 0
    mut want = 1
    if g_dfvm_discard == 1 {
        mut want = 0
    }
    mut g_dfvm_discard = 0
    // let (a, b) = f(...) takes every result of this call (not of the
    // calls in its arguments)
    mut multi = g_dfvm_multi_call
    mut g_dfvm_multi_call = 0
    if g_dfvm_kern == 1 {
        if dfvm_kcall(sname, first_arg, want) == 1 {
            mut sname = 0
        }
    }
    if sname == 0 {
        mut r = 0
    } else {
    if enum_lookup(sname) >= 0 {
        mut r = dfvm_enum_push(sname, first_arg, 1)
        mut g_dfvm_left = 1
    } else {
        if dfvm_value_call(sname, first_arg) == 1 {
            mut g_dfvm_left = 1
        } else {
        if dfvm_mem_call(sname, first_arg, want) == 0 {
            if want == 1 && multi == 0 {
                mut r = dfvm_multi_value_check(sname)
            }
            mut r = dfvm_call_other(sname, first_arg)
            mut g_dfvm_left = 1
        }
        }
    }
    }
    mut r = 0
}

// The syntax node of the extern fn called name (the first one of that
// name), 0 when the program declares none.
fn dfvm_ext_node(name: i64) (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    mut r = 0
    mut list = g_ext_list
    while list > 0 {
        mut nd = __mem_load(g_ast_a + list * 8)
        if my_str_eq(__mem_load(g_ast_val + nd * 8), name) == 1 {
            mut r = nd
        }
        mut list = __mem_load(g_ast_b + list * 8)
    }
}

// The syntax node of the function called name, 0 when the program has no
// function of that name at its top level or has two.  For the name of an
// extern fn that the program does not define itself it is the node of the
// declaration.
fn dfvm_fn_node(name: i64) (r: i64)
{
    let h: i64 = 0
    let k: i64 = 0
    let known: i64 = 0
    mut r = 0
    mut known = 0
    if g_fnt_size > 0 {
        mut h = str_hash_raw(name) & (g_fnt_size - 1)
        mut k = __mem_load(g_fnt_key + h * 8)
        while k != 0 {
            if my_str_eq(k, name) == 1 {
                mut r = __mem_load(g_fnt_node + h * 8)
                mut k = 0
                mut known = 1
            } else {
                mut h = (h + 1) & (g_fnt_size - 1)
                mut k = __mem_load(g_fnt_key + h * 8)
            }
        }
    }
    if known == 0 {
        if g_ext_list > 0 {
            mut r = dfvm_ext_node(name)
        }
    }
}

// The number of parameters of the function called name, or -1 when the
// program has no function of that name at its top level or has two.
fn dfvm_fn_param_count(name: i64) (r: i64)
{
    let nd: i64 = 0
    let p: i64 = 0
    let n: i64 = 0
    mut n = 0 - 1
    mut nd = dfvm_fn_node(name)
    if nd > 0 {
        mut n = 0
        mut p = __mem_load(g_ast_a + nd * 8)
        while p > 0 {
            if extract_name(p) > 0 {
                mut n = n + type_words(extract_type(p))
            }
            mut p = extract_next(p)
        }
    }
    mut r = n
}

// The builtins without underscores: 1 for print and for puts, which is
// the same, 2 for println, 0 for any other name.
fn dfvm_is_print_name(name: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(name, "print") == 1 { mut r = 1 }
    if my_str_eq(name, "puts") == 1 { mut r = 1 }
    if my_str_eq(name, "println") == 1 { mut r = 2 }
}

// A call of a function, a function value or a builtin.  A name that is
// neither is an error: the assembler would only say that it cannot
// translate the builtin "unknown".
fn dfvm_call_other(name: i64, first_arg: i64) (r: i64)
{
    let nargs: i64 = 0
    let fnidx: i64 = 0
    // A vector kernel that takes one float among its arguments: a whole
    // number given there becomes a float (see dfvm_eval_args).  A
    // function of the program with the name of a builtin comes first, as
    // below.
    if __byte_load(name, 0) == 95 {
        if dfvm_fn_lookup(g_dfvm, name) < 0 {
            mut g_dfvm_float_place = bi_float_place(name)
        }
    }
    mut g_dfvm_arg_fn = dfvm_fn_node(name)
    // a route has no node of its own: its argument is passed as it is
    if g_dfvm_arg_fn == 0 && dfvm_fn_lookup(g_dfvm, name) >= 0 { mut g_dfvm_args_value = 1 }
    // so are the arguments of these two, for the function they are given
    if my_str_eq(name, "__coro_create") + my_str_eq(name, "__call_fn") > 0 { mut g_dfvm_args_value = 1 }
    mut nargs = dfvm_eval_args(first_arg)
    // __mem_store_f32(p, v) stores a float: a whole number as v becomes
    // one first, as in the bootstrap compiler.  v is the last argument,
    // so it lies on top of the stack here.
    if nargs == 2 {
        if my_str_eq(name, "__mem_store_f32") == 1 {
            mut r = dfvm_conv(1, dfvm_arg_node(first_arg, 1))
        }
    }
    // __call_fn(f, ...) calls the function value f; it comes before the
    // functions of the program
    if my_str_eq(name, "__call_fn") == 1 {
        mut r = dfvm_ins_callptr(nargs)
    } else {
    mut fnidx = dfvm_fn_lookup(g_dfvm, name)
    if fnidx >= 0 {
        let np: i64 = 0
        mut np = dfvm_fn_param_count(name)
        if np >= 0 {
            if np != nargs {
                mut r = compile_error("wrong number of arguments", name)
            }
        }
        mut r = dfvm_ins_call(fnidx, nargs)
    } else {
        if __byte_load(name, 0) == 95 {
            if dfvm_builtin_bid(name) == 3 {
                mut r = compile_error("unknown builtin function", name)
            }
            mut r = dfvm_emit_builtin(name, nargs)
        } else {
        let pbid: i64 = 0
        let pkind: i64 = 0
        mut pbid = 3
        mut pkind = dfvm_is_print_name(name)
        if pkind == 0 {
            mut r = dfvm_ins_call_other_file(name, nargs)
        } else {
            // by the type of the value: a string, a number without a
            // sign (0), an f64 (1), an f32 (2), or any other number
            let arg_ty: i64 = 0
            mut arg_ty = dfvm_arg_node(first_arg, 0)
            if ast_field(arg_ty, g_ast_kind) == 1 && ast_field(arg_ty, g_ast_val) < 0 {
                // a number from 2^63 on
                mut arg_ty = TY_U64
            } else {
                mut arg_ty = ty_at(arg_ty)
            }
            if arg_ty == TY_STR {
                if pkind == 2 { mut pbid = 4 } else { mut pbid = 5 }
                mut r = dfvm_ins_builtin(pbid, nargs)
            } else {
                if arg_ty == TY_U64 || ty_is_float(arg_ty) == 1 {
                    mut pbid = 1
                    if arg_ty == TY_U64 { mut pbid = 0 }
                    if arg_ty == TY_F32 { mut pbid = 2 }
                    if pkind == 2 { mut pbid = pbid + 4 }
                    mut r = dfvm_ins_i64(pbid)
                    mut r = dfvm_ins_builtin(147, nargs + 1)
                } else {
                    if pkind == 2 { mut pbid = 1 } else { mut pbid = 2 }
                    mut r = dfvm_ins_builtin(pbid, nargs)
                }
            }
        }
    }
        }
    }
    mut r = 0
}

// === Branches and loops ===

// Every branch that waits in a stack of handles above base lands here.
// Returns base, the new height of the stack.
fn dfvm_land(stack: i64, n: i64, base: i64) (r: i64)
{
    let i: i64 = 0
    mut i = n
    while i > base {
        mut i = i - 1
        mut r = dfvm_br_here(__mem_load(stack + i * 8))
    }
    mut r = base
}

// break: a branch to the end of the innermost loop.
fn dfvm_break() (r: i64)
{
    let h: i64 = 0
    if g_dfvm_loop == 0 {
        mut r = compile_error("break outside of a loop", 0)
    } else {
        if g_dfvm_brk_n >= 1024 {
            mut r = compile_error("more than 1024 break statements pending in nested loops", 0)
        } else {
            mut r = dfvm_rgn_free(g_dfvm_loop_rgn)
            mut h = dfvm_br_fwd(80)
            __mem_store(g_dfvm_brk + g_dfvm_brk_n * 8, h)
            mut g_dfvm_brk_n = g_dfvm_brk_n + 1
        }
    }
    mut r = 0
}

// continue: back to the condition of a while; in a for, on to the step
// that adds 1 to the loop variable.
fn dfvm_continue() (r: i64)
{
    let h: i64 = 0
    if g_dfvm_loop == 0 {
        mut r = compile_error("continue outside of a loop", 0)
    } else {
        mut r = dfvm_rgn_free(g_dfvm_loop_rgn)
        if g_dfvm_loop == 1 {
            mut r = dfvm_br_back(80, g_dfvm_loop_head)
        } else {
            if g_dfvm_cont_n >= 1024 {
                mut r = compile_error("more than 1024 continue statements pending in nested loops", 0)
            } else {
                mut h = dfvm_br_fwd(80)
                __mem_store(g_dfvm_cont + g_dfvm_cont_n * 8, h)
                mut g_dfvm_cont_n = g_dfvm_cont_n + 1
            }
        }
    }
    mut r = 0
}

fn dfvm_while(nd: i64) (r: i64)
{
    let ls: i64 = 0
    let brp: i64 = 0
    let saved_loop: i64 = 0
    let saved_head: i64 = 0
    let brk_base: i64 = 0
    let saved_lrgn: i64 = 0
    mut saved_loop = g_dfvm_loop
    mut saved_head = g_dfvm_loop_head
    mut saved_lrgn = g_dfvm_loop_rgn
    mut g_dfvm_loop_rgn = g_dfvm_rgn
    mut brk_base = g_dfvm_brk_n
    // the invariants are checked at the head, before the condition: also
    // after each turn, and at a continue
    let inv: i64 = 0
    if g_no_contracts == 0 { mut inv = __mem_load(g_ast_c + nd * 8) }
    if vc_live(inv, 3) == 0 { mut inv = 0 }
    if g_dfvm_kern == 1 && inv == 0 {
        mut r = dfvm_loop_hint(__mem_load(g_ast_a + nd * 8), __mem_load(g_ast_b + nd * 8))
    }
    mut ls = dfvm_loop_head()
    mut g_dfvm_loop = 1
    mut g_dfvm_loop_head = ls
    if g_dfvm_kern == 1 {
        mut r = dfvm_kbce(__mem_load(g_ast_a + nd * 8), __mem_load(g_ast_b + nd * 8))
    }
    mut r = dfvm_contracts(inv, 3)
    mut r = dfvm_expr(__mem_load(g_ast_a + nd * 8))
    mut brp = dfvm_br_fwd(82)
    mut r = dfvm_stmt(__mem_load(g_ast_b + nd * 8))
    mut r = dfvm_br_back(80, ls)
    mut r = dfvm_br_here(brp)
    mut g_dfvm_brk_n = dfvm_land(g_dfvm_brk, g_dfvm_brk_n, brk_base)
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_loop_head = saved_head
    mut g_dfvm_loop_rgn = saved_lrgn
    mut r = 0
}

// for NAME in START..END: NAME counts from START while it is below END.
// The variable is a local of the function; when a local of that name
// exists already, the loop uses it.
// for x in s: x is each element of the slice s in turn, from the first.
// The address and the length of s are taken once, before the loop, into
// hidden locals (__for_p, __for_n, the place __for_i; ".d" behind them
// for a loop in a loop), so a change of the variable s in the body does
// not change the loop.  x has the type of the elements as a value (f32
// for [f32] and [bf16], f64 for [f64], else a whole number); break and
// continue work as in a for over a range.
fn dfvm_for_slice(nd: i64) (r: i64)
{
    let name: i64 = 0
    let src: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    let pn: string = 0
    let nn: string = 0
    let iname: string = 0
    let off: i64 = 0
    let sz: i64 = 0
    let ls: i64 = 0
    let brp: i64 = 0
    let saved_loop: i64 = 0
    let brk_base: i64 = 0
    let cont_base: i64 = 0
    let saved_lrgn: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut src = ast_field(nd, g_ast_a)
    mut c = dfvm_type(src)
    mut d = g_dfvm_for_depth
    mut g_dfvm_for_depth = d + 1
    mut pn = dfvm_field_slot_name("__for_p", d)
    mut nn = dfvm_field_slot_name("__for_n", d)
    mut iname = dfvm_field_slot_name("__for_i", d)
    mut r = dfvm_temp(pn)
    mut r = dfvm_temp(nn)
    mut r = dfvm_temp(iname)
    mut r = dfvm_wide_push(src, 0)
    mut r = dfvm_assign(nn)
    mut r = dfvm_assign(pn)
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_assign(iname)
    mut r = dfvm_words_decl(name, code_words(slice_elem_code(c)))
    mut r = var_type_add(name, slice_elem_code(c))
    mut saved_loop = g_dfvm_loop
    mut saved_lrgn = g_dfvm_loop_rgn
    mut g_dfvm_loop_rgn = g_dfvm_rgn
    mut brk_base = g_dfvm_brk_n
    mut cont_base = g_dfvm_cont_n
    mut g_dfvm_loop = 2
    mut ls = dfvm_loop_head()
    mut r = dfvm_push_name(iname)
    mut r = dfvm_push_name(nn)
    mut r = dfvm_ins(34)
    mut brp = dfvm_br_fwd(82)
    // x = the element at __for_p + __for_i * size
    mut sz = slice_elem_size(c)
    mut r = dfvm_push_name(pn)
    mut r = dfvm_push_name(iname)
    if sz > 1 {
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(18)
    }
    mut r = dfvm_ins(16)
    mut g_pl_off = 0
    mut r = dfvm_mem_push(code_words(slice_elem_code(c)), slice_elem_mem(c, 0))
    mut r = dfvm_words_pop(name, 0, code_words(slice_elem_code(c)))
    mut r = dfvm_stmt(ast_field(nd, g_ast_c))
    mut g_dfvm_cont_n = dfvm_land(g_dfvm_cont, g_dfvm_cont_n, cont_base)
    mut r = dfvm_push_name(iname)
    mut r = dfvm_ins_i64(1)
    mut r = dfvm_ins(16)
    mut r = dfvm_assign(iname)
    mut r = dfvm_br_back(80, ls)
    mut r = dfvm_br_here(brp)
    mut g_dfvm_brk_n = dfvm_land(g_dfvm_brk, g_dfvm_brk_n, brk_base)
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_loop_rgn = saved_lrgn
    mut g_dfvm_for_depth = d
    mut r = 0
}

fn dfvm_for(nd: i64) (r: i64)
{
    mut r = 0
    if __mem_load(g_ast_b + nd * 8) == 0 {
        if code_is_slice(dfvm_type(__mem_load(g_ast_a + nd * 8))) == 1 {
            mut r = dfvm_for_slice(nd)
            mut r = 1
        }
    }
    if r == 0 {
        if __mem_load(g_ast_b + nd * 8) == 0 {
            mut r = error_at(ast_line(nd), "for x in E: E is a range a..b or a slice", __mem_load(g_ast_val + nd * 8))
        }
        mut r = dfvm_for_range(nd)
    }
    mut r = 0
}

// for i in a..b
fn dfvm_for_range(nd: i64) (r: i64)
{
    let name: i64 = 0
    let endv: i64 = 0
    let off: i64 = 0
    let ls: i64 = 0
    let brp: i64 = 0
    let saved_loop: i64 = 0
    let brk_base: i64 = 0
    let cont_base: i64 = 0
    let saved_lrgn: i64 = 0
    mut name = __mem_load(g_ast_val + nd * 8)
    mut endv = __mem_load(g_ast_b + nd * 8)
    mut off = var_lookup(name)
    if off < 0 {
        mut off = g_var_count
        mut r = dfvm_var_add(name, off)
        mut r = dfvm_slot_decl("local", name)
    }
    mut r = dfvm_expr(__mem_load(g_ast_a + nd * 8))
    mut r = dfvm_ins_slot(65, off, name)
    mut saved_loop = g_dfvm_loop
    mut saved_lrgn = g_dfvm_loop_rgn
    mut g_dfvm_loop_rgn = g_dfvm_rgn
    mut brk_base = g_dfvm_brk_n
    mut cont_base = g_dfvm_cont_n
    mut g_dfvm_loop = 2
    mut ls = dfvm_loop_head()
    mut r = dfvm_ins_slot(64, off, name)
    if endv > 0 {
        mut r = dfvm_expr(endv)
    } else {
        mut r = dfvm_ins_i64(0)
    }
    mut r = dfvm_ins(34)
    mut brp = dfvm_br_fwd(82)
    mut r = dfvm_stmt(__mem_load(g_ast_c + nd * 8))
    mut g_dfvm_cont_n = dfvm_land(g_dfvm_cont, g_dfvm_cont_n, cont_base)
    mut r = dfvm_ins_slot(64, off, name)
    mut r = dfvm_ins_i64(1)
    mut r = dfvm_ins(16)
    mut r = dfvm_ins_slot(65, off, name)
    mut r = dfvm_br_back(80, ls)
    mut r = dfvm_br_here(brp)
    mut g_dfvm_brk_n = dfvm_land(g_dfvm_brk, g_dfvm_brk_n, brk_base)
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_loop_rgn = saved_lrgn
    mut r = 0
}

// === Values of several words ===
//
// A slice [T] is two words: the address of its first element and the
// number of elements.  A struct is the words of its fields, one after the
// other.  A variable NAME of such a type has a slot for every word, NAME,
// NAME.8, NAME.16, ... (a global, as many globals); an argument takes an
// argument for every word; a function returns them with ret2 or retn, and
// the caller takes all but the first with push_ret2 or push_retn.  On the
// operand stack the first word lies lowest.  In memory a struct is its
// words, 8 bytes each, whatever the types of its fields.

// The number of words of a value of the type code c.
fn code_words(c: i64) (r: i64)
{
    mut r = 1
    if c >= 17 { mut r = type_words(c) }
}

// The name of the slot that lies off bytes into the local base: the
// name itself for the first slot, "NAME.OFF" for the others.  The names
// are kept in blocks of 64 KiB.
fn dfvm_field_slot_name(base: string, off: i64) (r: string)
{
    let buf: string = 0
    let len: i64 = 0
    let div: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    mut buf = base
    if off != 0 {
        mut len = 0
        while __byte_load(base, len) != 0 {
            mut len = len + 1
        }
        if g_dfvm_names_left < len + 32 {
            mut g_dfvm_names = malloc(len + 65536)
            mut g_dfvm_names_left = len + 65536
        }
        mut buf = g_dfvm_names
        mut i = 0
        while i < len {
            __byte_store(buf, i, __byte_load(base, i))
            mut i = i + 1
        }
        __byte_store(buf, len, 46)
        mut len = len + 1
        mut div = 1
        while off / div >= 10 {
            mut div = div * 10
        }
        mut m = off
        while div > 0 {
            __byte_store(buf, len, 48 + m / div)
            mut len = len + 1
            mut m = m - (m / div) * div
            mut div = div / 10
        }
        __byte_store(buf, len, 0)
        mut g_dfvm_names = g_dfvm_names + len + 1
        mut g_dfvm_names_left = g_dfvm_names_left - len - 1
    }
    mut r = buf
}

// The slots NAME, NAME.8, ... for the n words of the local name, declared
// at their first use in the function.
fn dfvm_words_decl(name: string, n: i64) (r: i64)
{
    let i: i64 = 0
    while i < n {
        mut r = dfvm_temp(dfvm_field_slot_name(name, i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// Push n words of the variable name, from byte off of it on.
fn dfvm_words_push(name: string, off: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    while i < n {
        mut r = dfvm_push_name(dfvm_field_slot_name(name, off + i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// The n words on the stack into the variable name, from byte off of it on.
fn dfvm_words_pop(name: string, off: i64, n: i64) (r: i64)
{
    while n > 0 {
        mut n = n - 1
        mut r = dfvm_assign(dfvm_field_slot_name(name, off + n * 8))
    }
    mut r = 0
}

// 0 into n words of the variable name, from byte off of it on.
fn dfvm_words_zero(name: string, off: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    while i < n {
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_assign(dfvm_field_slot_name(name, off + i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// Push the n words that lie in memory g_pl_off bytes behind the address on
// the stack.  ty is the type number of the load when it is one word
// (dfvm_mem_name; 0 for 8 bytes).
fn dfvm_mem_push(n: i64, ty: i64) (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    if n == 1 {
        mut r = dfvm_add_off(g_pl_off)
        mut r = dfvm_ins_mem(0, ty)
    } else {
        mut t = dfvm_temp("__pl")
        mut r = dfvm_ins_slot(65, t, "__pl")
        while i < n {
            mut r = dfvm_ins_slot(64, t, "__pl")
            mut r = dfvm_add_off(g_pl_off + i * 8)
            mut r = dfvm_ins_mem(0, 0)
            mut i = i + 1
        }
    }
    mut r = 0
}

// The n words on the stack into memory, off bytes behind the address in the
// local at.
fn dfvm_mem_pop(at: string, off: i64, n: i64) (r: i64)
{
    let t: i64 = 0
    mut t = dfvm_temp("__pv")
    while n > 0 {
        mut n = n - 1
        mut r = dfvm_ins_slot(65, t, "__pv")
        mut r = dfvm_push_name(at)
        mut r = dfvm_add_off(off + n * 8)
        mut r = dfvm_ins_slot(64, t, "__pv")
        mut r = dfvm_ins_mem(1, 0)
    }
    mut r = 0
}

// The address on the stack, off bytes on.
fn dfvm_add_off(off: i64) (r: i64)
{
    if off != 0 {
        mut r = dfvm_ins_i64(off)
        mut r = dfvm_ins(16)
    }
    mut r = 0
}

// Right after a call whose result has n words: push all but the first.
fn dfvm_results(n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 2
    if n > 8 {
        mut r = dfvm_unbox(n)
        mut i = n + 1
    }
    while i <= n {
        if n == 2 {
            mut r = dfvm_ins(86)
        } else {
            mut r = dfvm_ins_n(88, i)
        }
        mut i = i + 1
    }
    mut r = 0
}

// The return of a function whose result, of n words, lies on the stack.
// More than 8 words go through the heap.
fn dfvm_ret(n: i64) (r: i64)
{
    if n == 1 { mut r = dfvm_ins(84) }
    if n == 2 { mut r = dfvm_ins(85) }
    if n > 2 && n <= 8 { mut r = dfvm_ins_n(87, n) }
    if n > 8 {
        mut r = dfvm_box(n)
        mut r = dfvm_ins(84)
    }
    mut r = 0
}

// The result of n words that a call just gave is not used: its first word
// is on the stack, or the address of them all when they are more than 8.
fn dfvm_drop(n: i64) (r: i64)
{
    if n > 8 {
        mut r = dfvm_box_free(n)
    } else {
        mut r = dfvm_ins(68)
    }
    mut r = 0
}

// The value nd, of the type code t, stands where one word is wanted.
fn dfvm_wide_error(nd: i64, t: i64) (r: i64)
{
    if code_is_slice(t) == 1 {
        mut r = error_at(ast_line(nd), "a slice is two words; use s.ptr or s.len here", 0)
    } else {
        mut r = error_at(ast_line(nd), "a value of this struct cannot stand here; use its fields, or an address of it (*NAME)", ty_name(t))
    }
    mut r = 0
}

// The value of the expression nd for a place of the type code want (-1: as
// it is): one word, converted as dfvm_expr_to does, or all words of a
// slice or a struct.
fn dfvm_value(nd: i64, want: i64) (r: i64)
{
    if code_is_wide(want) == 1 {
        mut r = dfvm_wide_push(nd, want)
    } else {
        mut r = dfvm_expr_to(nd, want)
    }
    mut r = 0
}

// name = value for a variable of any type.
fn dfvm_name_set(name: i64, value: i64) (r: i64)
{
    let c: i64 = 0
    mut c = dfvm_name_type(name)
    mut r = dfvm_value(value, c)
    mut r = dfvm_words_pop(name, 0, code_words(c))
}

// === Places ===
//
// A place is a variable or a part of one (p, p.a, p.a.b), or it lies in
// memory: s[i] of a slice, *p and p[i] of an address p, p.x where p is
// the address of a struct, and the parts of these.

// Finds the place nd.  Returns 1 when it lies in the slots of a variable
// (g_pl_name, g_pl_off) and 2 when it lies in memory: then the address is
// on the stack, and the place g_pl_off bytes behind it.  0, and nothing is
// written, when nd is a value and no place.
fn dfvm_place(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let t: i64 = 0
    let off: i64 = 0
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    mut a = ast_field(nd, g_ast_a)
    mut r = 0
    if k == 3 {
        if enum_lookup(v) < 0 {
            if var_lookup(v) >= 0 || glob_lookup(v) >= 0 {
                mut g_pl_name = v
                mut g_pl_off = 0
                mut g_pl_tmp = 0
                mut r = 1
            }
        }
    }
    if k == 7 {
        mut t = ty_at(a)
        if ty_kind(t) == TYK_PTR {
            mut r = dfvm_expr(a)
            mut g_pl_off = dfvm_field_off(ty_of(t), v)
            mut r = 2
        } else {
            mut off = dfvm_field_off(t, v)
            mut r = dfvm_place(a)
            if r == 0 { mut r = dfvm_place_value(a) }
            mut g_pl_off = g_pl_off + off
        }
    }
    if k == 8 {
        if dfvm_slice_base(a) == 1 {
            mut r = dfvm_slice_index(nd, 2, 0)
        } else {
            mut r = dfvm_index_addr(nd)
        }
        mut g_pl_off = 0
        mut r = 2
    }
    if k == 34 {
        mut r = dfvm_expr(a)
        mut g_pl_off = 0
        mut r = 2
    }
    if k == 43 {
        // e?: what Ok holds, in the words of the Result behind the first
        mut r = dfvm_try(nd)
        mut g_pl_name = "__dfvm_q"
        mut g_pl_off = 8
        mut g_pl_tmp = 1
        mut r = 1
    }
}

// The bytes before the field name in a value of the type t: a struct, or a
// slice (ptr, then len).
fn dfvm_field_off(t: i64, name: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if code_is_struct(t) == 1 {
        mut i = ck_sf(ty_of(t), name)
        if i >= 0 { mut r = __mem_load(g_sf_off + i * 8) }
    }
    if code_is_slice(t) == 1 {
        if my_str_eq(name, "len") == 1 { mut r = 8 }
    }
}

// A field of a value that is no place, such as f(x).a: the value goes into
// the slots of a hidden variable.  Returns 1, as dfvm_place does.
fn dfvm_place_value(nd: i64) (r: i64)
{
    let n: i64 = 0
    mut n = code_words(dfvm_type(nd))
    mut r = dfvm_words_decl("__st", n)
    mut r = dfvm_value(nd, dfvm_type(nd))
    mut r = dfvm_words_pop("__st", 0, n)
    mut g_pl_name = "__st"
    mut g_pl_off = 0
    mut g_pl_tmp = 1
    mut r = 1
}

// The type number of the load (store 0) or the store (store 1) of the place
// nd in memory, when it is one word (dfvm_mem_name): an element or a value
// behind an address takes the bytes of its type, a field takes 8.
fn dfvm_place_mem(nd: i64, store: i64) (r: i64)
{
    let k: i64 = 0
    let t: i64 = 0
    mut r = 0
    mut k = ast_field(nd, g_ast_kind)
    if k == 8 || k == 34 {
        mut t = ty_at(ast_field(nd, g_ast_a))
        if code_is_slice(t) == 1 || ty_kind(t) == TYK_PTR {
            mut t = ty_of(t)
            if t >= TY_I8 && t <= TY_BF16 { mut r = slice_elem_mem(16 + t, store) }
        }
    }
}

// The value of the place nd, which is one word.
fn dfvm_load(nd: i64) (r: i64)
{
    mut r = dfvm_place(nd)
    if r == 1 { mut r = dfvm_words_push(g_pl_name, g_pl_off, 1) }
    if r == 2 { mut r = dfvm_mem_push(1, dfvm_place_mem(nd, 0)) }
    mut r = 0
}

// The address of the place nd, which lies in memory.
fn dfvm_place_addr(nd: i64) (r: i64)
{
    mut r = dfvm_place(nd)
    if r == 2 {
        mut r = dfvm_add_off(g_pl_off)
    } else {
        // an error before (ck_addr)
        mut r = dfvm_ins_i64(0)
    }
}

// make(T): the address of new memory for a T, all 0.
fn dfvm_make(t: i64) (r: i64)
{
    if g_dfvm_rgn > 0 {
        mut r = dfvm_push_name(dfvm_rgn_name(g_dfvm_rgn))
        mut r = dfvm_ins_i64(type_words(t) * 8)
        mut r = dfvm_ins_builtin(165, 2)
    } else {
        mut r = dfvm_ins_i64(type_words(t) * 8)
        mut r = dfvm_ins_builtin(158, 1)
    }
}

// The hidden local that keeps the arena of region block d.
fn dfvm_rgn_name(d: i64) (r: string)
{
    mut r = dfvm_field_slot_name("__rgn", d - 1)
}

// region { ... }: the block takes the memory of make and of the builtins
// of strings from a new arena, which goes back at its end; a break, a
// continue or a return gives it back on its way out (dfvm_rgn_free).
fn dfvm_region(nd: i64) (r: i64)
{
    let name: string = 0
    let d: i64 = 0
    mut d = g_dfvm_rgn + 1
    mut name = dfvm_rgn_name(d)
    mut r = dfvm_temp(name)
    mut r = dfvm_ins_builtin(164, 0)
    mut r = dfvm_assign(name)
    mut g_dfvm_rgn = d
    mut r = dfvm_stmt(ast_field(nd, g_ast_a))
    mut r = dfvm_rgn_free(d - 1)
    mut g_dfvm_rgn = d - 1
}

// Gives back the arenas of the region blocks around the statement being
// written that are deeper than `to`.
fn dfvm_rgn_free(to: i64) (r: i64)
{
    let d: i64 = 0
    mut d = g_dfvm_rgn
    while d > to {
        mut r = dfvm_push_name(dfvm_rgn_name(d))
        mut r = dfvm_ins_builtin(166, 1)
        mut r = dfvm_ins(68)
        mut d = d - 1
    }
    mut r = 0
}

// The n words on the stack go to the heap; their address is left.
fn dfvm_box(n: i64) (r: i64)
{
    let t: i64 = 0
    mut t = dfvm_temp("__bx")
    mut r = dfvm_ins_i64(n * 8)
    mut r = dfvm_ins_builtin(158, 1)
    mut r = dfvm_ins_slot(65, t, "__bx")
    mut r = dfvm_mem_pop("__bx", 0, n)
    mut r = dfvm_ins_slot(64, t, "__bx")
}

// The other way: for the address of n words on the heap the words are left,
// and their memory is free.  The address 0 (nothing came out of a channel)
// gives n words of 0.
fn dfvm_unbox(n: i64) (r: i64)
{
    let t: i64 = 0
    let br: i64 = 0
    mut t = dfvm_temp("__bx")
    mut r = dfvm_ins_slot(65, t, "__bx")
    mut r = dfvm_ins_slot(64, t, "__bx")
    mut br = dfvm_br_fwd(81)
    mut r = dfvm_ins_i64(n * 8)
    mut r = dfvm_ins_builtin(158, 1)
    mut r = dfvm_ins_slot(65, t, "__bx")
    mut r = dfvm_br_here(br)
    mut r = dfvm_ins_slot(64, t, "__bx")
    mut g_pl_off = 0
    mut r = dfvm_mem_push(n, 0)
    mut r = dfvm_ins_slot(64, t, "__bx")
    mut r = dfvm_box_free(n)
}

// The n words on the heap whose address is on the stack are free.
fn dfvm_box_free(n: i64) (r: i64)
{
    mut r = dfvm_ins_i64(n * 8)
    mut r = dfvm_ins_builtin(159, 2)
    mut r = dfvm_ins(68)
    mut r = 0
}

// __chan_send(c, v) and __chan_send_b(c, v) for a slice or a struct v (node
// kind 41 around the call nd): when the channel did not take the copy (it
// is full, or closed), it goes back to the heap.
fn dfvm_send(nd: i64) (r: i64)
{
    let args: i64 = 0
    let v: i64 = 0
    let d: i64 = 0
    let box: string = 0
    let res: string = 0
    let br: i64 = 0
    mut args = ast_field(nd, g_ast_a)
    mut v = ast_field(ast_field(args, g_ast_b), g_ast_a)
    mut d = g_pl_depth
    mut g_pl_depth = d + 1
    mut box = dfvm_sl_temp("__bs", d)
    mut res = dfvm_sl_temp("__br", d)
    mut r = dfvm_expr(ast_field(args, g_ast_a))
    mut r = dfvm_expr(v)
    mut r = dfvm_assign(box)
    mut r = dfvm_push_name(box)
    if my_str_eq(ast_field(nd, g_ast_val), "__chan_send") == 1 {
        mut r = dfvm_ins_builtin(18, 2)
    } else {
        mut r = dfvm_ins_builtin(23, 2)
    }
    mut r = dfvm_assign(res)
    mut r = dfvm_push_name(res)
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins(36)
    mut br = dfvm_br_fwd(81)
    mut r = dfvm_push_name(box)
    mut r = dfvm_box_free(code_words(ty_at(ast_field(v, g_ast_a))))
    mut r = dfvm_br_here(br)
    mut r = dfvm_push_name(res)
    mut g_pl_depth = d
}

// The address a + i * SIZE of the place a[i] (node nd, kind 8) behind an
// address: SIZE is that of the type T of a *T, and 8 for an i64.
fn dfvm_index_addr(nd: i64) (r: i64)
{
    let t: i64 = 0
    let n: i64 = 0
    mut t = ty_at(ast_field(nd, g_ast_a))
    mut n = 8
    if ty_kind(t) == TYK_PTR { mut n = ty_size(ty_of(t)) }
    mut r = dfvm_expr(ast_field(nd, g_ast_a))
    mut r = dfvm_expr(ast_field(nd, g_ast_b))
    if n > 1 {
        mut r = dfvm_ins_i64(n)
        mut r = dfvm_ins(18)
    }
    mut r = dfvm_ins(16)
    mut r = 0
}

// target = value, for a variable and for any other place.
fn dfvm_set(target: i64, value: i64) (r: i64)
{
    if ast_field(target, g_ast_kind) == 3 {
        mut r = dfvm_name_set(ast_field(target, g_ast_val), value)
    } else {
        mut r = dfvm_place_set(target, value)
    }
}

fn dfvm_place_set(target: i64, value: i64) (r: i64)
{
    let c: i64 = 0
    let n: i64 = 0
    let p: i64 = 0
    let d: i64 = 0
    let off: i64 = 0
    let name: string = 0
    let one: i64 = 0
    mut c = dfvm_type(target)
    mut n = code_words(c)
    if ast_field(target, g_ast_kind) == 8 && code_is_wide(c) == 0 {
        mut one = dfvm_slice_base(ast_field(target, g_ast_a))
    }
    if one == 1 {
        mut r = dfvm_slice_index(target, 1, value)
    } else {
        mut p = dfvm_place(target)
        mut off = g_pl_off
        mut name = g_pl_name
        if p == 1 {
            if g_pl_tmp == 1 {
                mut r = error_at(ast_line(target), "this sets a field of a value that no variable holds", 0)
            }
            mut r = dfvm_value(value, c)
            mut r = dfvm_words_pop(name, off, n)
        }
        if p == 2 && n == 1 {
            mut r = dfvm_add_off(off)
            mut r = dfvm_value(value, c)
            mut r = dfvm_ins_mem(1, dfvm_place_mem(target, 1))
        }
        if p == 2 && n > 1 {
            // the address waits in a hidden local until all words are made
            mut d = g_pl_depth
            mut g_pl_depth = d + 1
            mut name = dfvm_sl_temp("__pa", d)
            mut r = dfvm_assign(name)
            mut r = dfvm_value(value, c)
            mut r = dfvm_mem_pop(name, off, n)
            mut g_pl_depth = d
        }
    }
    mut r = 0
}

// --- struct values ------------------------------------------------------------

// 1 when the struct value nd (kind 37) gives every field of the struct
// number st a value, in the order of the struct.
fn dfvm_lit_whole(nd: i64, st: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let w: i64 = 0
    mut i = __mem_load(g_st_first + st * 8)
    mut n = i + __mem_load(g_st_n + st * 8)
    mut w = ast_field(nd, g_ast_a)
    mut r = 1
    while w > 0 {
        if ck_sf(st, ast_field(ast_field(ast_field(w, g_ast_a), g_ast_a), g_ast_val)) != i { mut r = 0 }
        mut i = i + 1
        mut w = ast_field(w, g_ast_b)
    }
    if i != n { mut r = 0 }
}

// Push the words of the struct value nd of the type t.
fn dfvm_lit_push(nd: i64, t: i64) (r: i64)
{
    let w: i64 = 0
    let i: i64 = 0
    let d: i64 = 0
    let name: string = 0
    if dfvm_lit_whole(nd, ty_of(t)) == 1 {
        mut i = __mem_load(g_st_first + ty_of(t) * 8)
        mut w = ast_field(nd, g_ast_a)
        while w > 0 {
            mut r = dfvm_value(ast_field(ast_field(w, g_ast_a), g_ast_b), type_code(__mem_load(g_sf_ty + i * 8)))
            mut i = i + 1
            mut w = ast_field(w, g_ast_b)
        }
    } else {
        mut d = g_pl_depth
        mut g_pl_depth = d + 1
        mut name = str_join("__sv", int_text(d))
        mut r = dfvm_words_decl(name, type_words(t))
        mut r = dfvm_lit_fill(nd, t, name, 0)
        mut r = dfvm_words_push(name, 0, type_words(t))
        mut g_pl_depth = d
    }
    mut r = 0
}

// The struct value nd of the type t into the variable name, from byte off of
// it on: the fields in the order of the value, and before them 0 into the
// fields that it does not name.
fn dfvm_lit_fill(nd: i64, t: i64, name: string, off: i64) (r: i64)
{
    let w: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    let v: i64 = 0
    let st: i64 = 0
    let ft: i64 = 0
    mut st = ty_of(t)
    mut i = __mem_load(g_st_first + st * 8)
    mut n = i + __mem_load(g_st_n + st * 8)
    while i < n {
        mut v = 0
        mut w = ast_field(nd, g_ast_a)
        while w > 0 {
            if str_hash(ast_field(ast_field(ast_field(w, g_ast_a), g_ast_a), g_ast_val)) == __mem_load(g_sf_field + i * 8) { mut v = 1 }
            mut w = ast_field(w, g_ast_b)
        }
        if v == 0 { mut r = dfvm_words_zero(name, off + __mem_load(g_sf_off + i * 8), type_words(__mem_load(g_sf_ty + i * 8))) }
        mut i = i + 1
    }
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut v = ast_field(ast_field(w, g_ast_a), g_ast_b)
        mut i = ck_sf(st, ast_field(ast_field(ast_field(w, g_ast_a), g_ast_a), g_ast_val))
        mut w = ast_field(w, g_ast_b)
        if i >= 0 {
            mut ft = __mem_load(g_sf_ty + i * 8)
            if ast_field(v, g_ast_kind) == 37 {
                mut r = dfvm_lit_fill(v, ft, name, off + __mem_load(g_sf_off + i * 8))
            } else {
                mut r = dfvm_value(v, type_code(ft))
                mut r = dfvm_words_pop(name, off + __mem_load(g_sf_off + i * 8), type_words(ft))
            }
        }
    }
    mut r = 0
}

// === Slices ===
//
// A slice [T] is two words: the address of its first element and the
// number of elements (see "Values of several words").  The elements lie
// one after the other: 1, 2, 4 or 8 bytes for a number, 8 for any other
// type of one word, and all words of a struct or a slice.  s[i] checks
// 0 <= i < s.len with one
// comparison without the sign and calls bounds_fail when it fails, then
// loads or stores the element with the instruction of its type.

// The name of the slot (or global) that holds the length of the slice
// variable name.
fn sl_len_name(name: string) (r: string)
{
    mut r = dfvm_field_slot_name(name, 8)
}

// Push the value of the local or global called name.
fn dfvm_push_name(name: string) (r: i64)
{
    let off: i64 = 0
    mut off = var_lookup(name)
    if off >= 0 {
        mut r = dfvm_ins_slot(64, off, name)
    } else {
        mut off = glob_lookup(name)
        if off >= 0 {
            mut r = dfvm_ins_slot(66, off, name)
        } else {
            mut r = compile_error("undefined variable", name)
            mut r = dfvm_ins_i64(0)
        }
    }
    mut r = 0
}

// A hidden local of the function for a slice operation at depth d: the
// name kind, with ".d" behind it when d is not 0.
fn dfvm_sl_temp(kind: string, d: i64) (r: string)
{
    let name: string = 0
    mut name = dfvm_field_slot_name(kind, d)
    mut r = dfvm_temp(name)
    mut r = name
}

// The failed check of an index i (or the end of a part) against n, both
// names of locals or globals: bounds_fail(FILE, LINE, i, n), which ends
// the program.
fn dfvm_bounds_fail(line: i64, iname: string, nname: string) (r: i64)
{
    let f: string = 0
    mut f = file_of(line & ((1 << 40) - 1))
    if f == 0 { mut f = "?" }
    mut r = dfvm_ins_str(f)
    mut r = dfvm_ins_i64(line_of(line) + ((line >> 40) << 32))
    mut r = dfvm_push_name(iname)
    mut r = dfvm_push_name(nname)
    mut r = dfvm_ins_builtin(142, 4)
    mut r = dfvm_ins(68)
    mut r = 0
}

// The check a <= b (op 39, i64.le_u) or a < b (38, i64.lt_u) without the
// sign, a and b names: when it fails, bounds_fail(FILE, line, a, b).
// The line carries which message the program writes (see bounds_fail in
// dfvm_rt.al): 0 an index, 1 the end of a range, 2 a range that starts
// behind its end, times 2^32 (times 2^40 in the compiler, whose line is
// a place: the file is above the line).
fn dfvm_bounds_check(op: i64, line: i64, a: string, b: string) (r: i64)
{
    let br: i64 = 0
    if g_no_bounds == 0 {
        mut r = dfvm_push_name(a)
        mut r = dfvm_push_name(b)
        mut r = dfvm_ins(op)
        if g_dfvm_kern == 1 {
            // a kernel jumps to the call after its body
            // (dfvm_kfail_blocks): the check costs one branch that is not
            // taken
            mut br = dfvm_br_fwd(82)
            mut r = dfvm_kfail_add(br, line, a, b, 0)
        } else {
            mut br = dfvm_br_fwd(81)
            mut r = dfvm_bounds_fail(line, a, b)
            mut r = dfvm_br_here(br)
        }
    }
    mut r = 0
}

// The two words of the slice that the expression base gives, for an
// operation at depth d: for a variable or a field of one its two slots,
// else the value written into two hidden locals.  Leaves the names of the
// address and the length in g_sl_p and g_sl_n.
fn dfvm_sl_base(base: i64, d: i64) (r: i64)
{
    let p: i64 = 0
    let tp: string = 0
    let tn: string = 0
    mut p = 0
    if code_is_slice(dfvm_type(base)) == 1 {
        mut p = dfvm_place(base)
    }
    if p == 1 && g_pl_tmp == 0 {
        mut tp = dfvm_field_slot_name(g_pl_name, g_pl_off)
        mut tn = dfvm_field_slot_name(g_pl_name, g_pl_off + 8)
    } else {
        mut tp = dfvm_sl_temp("__sl_p", d)
        mut tn = dfvm_sl_temp("__sl_n", d)
        if p == 0 { mut r = dfvm_wide_push(base, 0) }
        if p == 1 { mut r = dfvm_words_push(g_pl_name, g_pl_off, 2) }
        if p == 2 { mut r = dfvm_mem_push(2, 0) }
        mut r = dfvm_assign(tn)
        mut r = dfvm_assign(tp)
    }
    mut g_sl_p = tp
    mut g_sl_n = tn
    mut r = 0
}

// Push the words of the slice or struct nd, the first one lowest.  want is
// the type code of the place it goes to (0 for any slice); another type, or
// a value of one word, is an error.
fn dfvm_wide_push(nd: i64, want: i64) (r: i64)
{
    let t: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    let d: i64 = 0
    let p: i64 = 0
    let n: i64 = 0
    let tn: string = 0
    let sz: i64 = 0
    mut t = dfvm_type(nd)
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    mut n = code_words(t)
    if code_is_wide(t) == 0 || want == 0 && code_is_slice(t) == 0 {
        if want > 0 {
            if code_is_slice(want) == 1 {
                mut r = error_at(ast_line(nd), "expected a slice of type", slice_code_name(want))
            } else {
                mut r = error_at(ast_line(nd), "expected a value of the struct", ty_name(want))
            }
        } else {
            mut r = error_at(ast_line(nd), "expected a slice", 0)
        }
        mut k = 0
        if want > 0 { mut n = code_words(want) } else { mut n = 2 }
    } else {
        if want > 0 && t != want {
            mut r = error_at(ast_line(nd), "the types differ; expected", slice_code_name(want))
        }
    }
    if (k == 3 || k == 4) && code_is_enum(t) == 1 && enum_lookup(v) >= 0 {
        // a variant, with its value or without
        mut r = 0
        if k == 4 { mut r = ast_field(nd, g_ast_a) }
        mut r = dfvm_enum_push(v, r, 0)
    } else {
    if k == 3 || k == 7 || k == 8 || k == 34 || k == 43 {
        mut p = dfvm_place(nd)
        if p == 0 { mut r = compile_error("undefined variable", v) }
        if p == 1 { mut r = dfvm_words_push(g_pl_name, g_pl_off, n) }
        if p == 2 { mut r = dfvm_mem_push(n, 0) }
    } else {
    if k == 37 || k == 40 {
        if k == 37 {
            mut r = dfvm_lit_push(nd, t)
        } else {
            mut r = dfvm_expr(ast_field(nd, g_ast_a))
            mut r = dfvm_unbox(n)
        }
    } else {
    if k == 4 && my_str_eq(v, "__os_args") == 1 {
        // os_args(): the vector and the count that main keeps
        mut r = dfvm_push_name("os.argv")
        mut r = dfvm_push_name("os.argc")
    } else {
    if k == 4 {
        // a call of a function of the program that gives a slice or a
        // struct
        if dfvm_fn_lookup(g_dfvm, v) >= 0 || my_str_eq(v, "__call_fn") == 1 {
            mut g_dfvm_discard = 0
            mut r = dfvm_call(v, ast_field(nd, g_ast_a))
            mut r = dfvm_results(n)
        } else {
            // a call of a closure that gives one (its type says so)
            mut g_dfvm_discard = 0
            mut g_dfvm_value_words = n
            if dfvm_value_call(v, ast_field(nd, g_ast_a)) == 0 {
                mut g_dfvm_value_words = 1
                if dfvm_ext_node(v) > 0 {
                    // an extern fn that gives a slice
                    mut r = dfvm_call(v, ast_field(nd, g_ast_a))
                    mut r = dfvm_results(n)
                } else {
                    mut r = error_at(ast_line(nd), "a slice can come from a call of a function of this program or of a closure only", v)
                    while n > 0 {
                        mut r = dfvm_ins_i64(0)
                        mut n = n - 1
                    }
                }
            }
        }
    } else {
    if k == 29 || k == 44 {
        if k == 29 { mut r = dfvm_make_slice(nd, t) } else { mut r = dfvm_slice_lit(nd, t) }
    } else {
    if k == 30 {
        // view([T], address, n)
        mut d = g_dfvm_sl_depth
        mut g_dfvm_sl_depth = d + 1
        mut r = dfvm_expr_to(ast_field(nd, g_ast_a), 0)
        mut r = dfvm_expr_to(ast_field(nd, g_ast_b), 0)
        mut g_dfvm_sl_depth = d
    } else {
    if k == 31 {
        mut r = dfvm_slice_range(nd)
    } else {
        if k > 0 && code_is_wide(t) == 1 {
            mut r = error_at(ast_line(nd), "a value of this type cannot come from here; give it a name first", ty_name(t))
        }
        while n > 0 {
            mut r = dfvm_ins_i64(0)
            mut n = n - 1
        }
    }
    }
    }
    }
    }
    }
    }
    }
    mut r = 0
}

// s[a..b] (node kind 31; a and b may be missing: 0 and s.len): the
// elements a to b - 1, without a copy.  Checks b <= s.len and a <= b.
fn dfvm_slice_range(nd: i64) (r: i64)
{
    let c: i64 = 0
    let d: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    let pn: string = 0
    let nn: string = 0
    let tl: string = 0
    let th: string = 0
    let sz: i64 = 0
    let line: i64 = 0
    mut line = ast_line(nd)
    mut c = dfvm_type(ast_field(nd, g_ast_a))
    mut lo = ast_field(nd, g_ast_b)
    mut hi = ast_field(nd, g_ast_c)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    mut r = dfvm_sl_base(ast_field(nd, g_ast_a), d)
    mut pn = g_sl_p
    mut nn = g_sl_n
    if lo > 0 {
        mut tl = dfvm_sl_temp("__sl_lo", d)
        mut r = dfvm_expr_to(lo, 0)
        mut r = dfvm_assign(tl)
    }
    mut th = dfvm_sl_temp("__sl_hi", d)
    if hi > 0 {
        mut r = dfvm_expr_to(hi, 0)
    } else {
        mut r = dfvm_push_name(nn)
    }
    mut r = dfvm_assign(th)
    mut g_dfvm_sl_depth = d
    if vc_drop(nd) == 0 {
        mut r = dfvm_bounds_check(39, line + (1 << 40), th, nn)
        if lo > 0 {
            mut r = dfvm_bounds_check(39, line + (2 << 40), tl, th)
        }
    }
    // the address of element a, and b - a
    mut sz = slice_elem_size(c)
    mut r = dfvm_push_name(pn)
    if lo > 0 {
        mut r = dfvm_push_name(tl)
        if sz > 1 {
            mut r = dfvm_ins_i64(sz)
            mut r = dfvm_ins(18)
        }
        mut r = dfvm_ins(16)
    }
    mut r = dfvm_push_name(th)
    if lo > 0 {
        mut r = dfvm_push_name(tl)
        mut r = dfvm_ins(17)
    }
    mut r = 0
}

// s[i] (node kind 8 on a slice): its value (store 0), its address (store
// 2), or, for store 1,
// the value of the expression value stored there, converted to the type
// of the elements (an f32 element is rounded to f32, a bf16 element to
// bf16, a whole number keeps its low bytes).
fn dfvm_slice_index(nd: i64, store: i64, value: i64) (r: i64)
{
    let c: i64 = 0
    let d: i64 = 0
    let idx: i64 = 0
    let iname: string = 0
    let pn: string = 0
    let nn: string = 0
    let sz: i64 = 0
    let line: i64 = 0
    let st: i64 = 0
    let e: i64 = 0
    mut line = ast_line(nd)
    mut c = dfvm_type(ast_field(nd, g_ast_a))
    mut idx = ast_field(nd, g_ast_b)
    mut d = g_dfvm_sl_depth
    mut g_dfvm_sl_depth = d + 1
    // in a kernel: the checks of the value stored before anything else,
    // and an index that they checked already (dfvm_vcheck_index)
    mut st = 0
    mut e = 0 - 1
    if g_dfvm_kern == 1 {
        if store == 1 {
            mut st = dfvm_vpre_begin(value)
        } else {
            if g_kv_pre == 1 { mut e = dfvm_kvl_find(nd) }
        }
    }
    if e >= 0 {
        mut pn = __mem_load(g_kvl + e * 24 + 8)
        mut iname = __mem_load(g_kvl + e * 24 + 16)
    } else {
    mut r = dfvm_sl_base(ast_field(nd, g_ast_a), d)
    mut pn = g_sl_p
    mut nn = g_sl_n
    // the index: a variable of a whole number as it is, else in a hidden
    // local (it is used twice)
    mut iname = 0
    if ast_field(idx, g_ast_kind) == 3 {
        if dfvm_name_type(ast_field(idx, g_ast_val)) == 0 {
            mut iname = ast_field(idx, g_ast_val)
            if var_lookup(iname) < 0 {
                if glob_lookup(iname) < 0 { mut iname = 0 }
            }
        }
    }
    if iname == 0 {
        mut iname = dfvm_sl_temp("__sl_i", d)
        mut r = dfvm_expr_to(idx, 0)
        mut r = dfvm_assign(iname)
    }
    if g_dfvm_kern + __byte_load(g_kv_safe, nd) < 2 && vc_drop(nd) == 0 {
        mut r = dfvm_bounds_check(38, line, iname, nn)
    }
    }
    mut sz = slice_elem_size(c)
    mut r = dfvm_push_name(pn)
    mut r = dfvm_push_name(iname)
    if sz > 1 {
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(18)
    }
    mut r = dfvm_ins(16)
    if store == 1 {
        mut r = dfvm_expr_to(value, slice_elem_code(c))
        mut r = dfvm_ins_mem(1, slice_elem_mem(c, 1))
    }
    if store == 0 { mut r = dfvm_ins_mem(0, slice_elem_mem(c, 0)) }
    mut r = dfvm_vpre_end(st)
    mut g_dfvm_sl_depth = d
    mut r = 0
}

// === Enums and match ===

// The slot of the hidden local name, which is declared at its first use
// in a function.
fn dfvm_temp(name: string) (r: i64)
{
    let off: i64 = 0
    mut off = var_lookup(name)
    if off < 0 {
        mut off = g_var_count
        mut r = dfvm_var_add(name, off)
        mut r = dfvm_slot_decl("local", name)
    }
    mut r = off
}

// Push the value nd that a variant of the type t holds.  Returns its words.
fn dfvm_variant_value(nd: i64, t: i64) (r: i64)
{
    mut r = -1
    if ty_is_any(t) == 0 { mut r = type_code(t) }
    mut r = dfvm_value(nd, r)
    mut r = type_words(t)
}

// A value of the enum variant name on the stack, as the words of its enum
// (en_words): the number of the variant first, then the words of the value
// that it holds (the first argument of first_arg, or none), then 0 for the
// rest.  An enum whose variants hold no value is one word, the number.
// With one 1 only the first word stays, as a call that gives several
// leaves it where one word is wanted.
fn dfvm_enum_push(name: i64, first_arg: i64, one: i64) (r: i64)
{
    let n: i64 = 0
    let w: i64 = 0
    mut w = en_words(enum_of_variant(name))
    mut r = dfvm_ins_i64(enum_lookup(name))
    if first_arg > 0 {
        mut n = dfvm_variant_value(dfvm_arg(first_arg, 0), enum_ty_lookup(name))
    }
    mut n = n + 1
    while n < w {
        mut r = dfvm_ins_i64(0)
        mut n = n + 1
    }
    if one == 1 {
        while w > 1 {
            mut r = dfvm_ins(68)
            mut w = w - 1
        }
    }
    mut r = 0
}

// e? (node 43; ck_try): the words of the Result e go into the hidden
// locals __dfvm_q, __dfvm_q.8, ..., and when it is Err (the number of the
// variant, in the first word, is the value of the node) the function
// returns them, as return e does.  Nothing is left on the stack; what Ok
// holds is in __dfvm_q.8 and on.  A ? inside e is done with __dfvm_q
// before this one sets it.
fn dfvm_try(nd: i64) (r: i64)
{
    let w: i64 = 0
    let c: i64 = 0
    let h: i64 = 0
    mut c = type_code(ty_at(ast_field(nd, g_ast_a)))
    mut w = code_words(c)
    mut r = dfvm_words_decl("__dfvm_q", w)
    if w > 1 {
        mut r = dfvm_wide_push(ast_field(nd, g_ast_a), c)
    } else {
        mut r = dfvm_expr(ast_field(nd, g_ast_a))
    }
    mut r = dfvm_words_pop("__dfvm_q", 0, w)
    mut r = dfvm_push_name("__dfvm_q")
    mut r = dfvm_ins_i64(ast_field(nd, g_ast_val))
    mut r = dfvm_ins(32)
    mut h = dfvm_br_fwd(82)
    if g_dfvm_ens > 0 {
        // the Err is the result that the ensures see
        if dfvm_res_slot() >= 0 {
            mut r = dfvm_words_push("__dfvm_q", 0, w)
            mut r = dfvm_words_pop(extract_name(g_dfvm_rets), 0, w)
        }
        mut r = dfvm_contracts(g_dfvm_ens, 2)
    }
    mut r = dfvm_words_push("__dfvm_q", 0, w)
    mut r = dfvm_rgn_free(0)
    mut r = dfvm_ret(w)
    mut r = dfvm_br_here(h)
    mut r = 0
}

// The number of the enum whose variant is called name (from 1), 0 when
// there is none.
fn enum_of_variant(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    while i < g_enum_count {
        if __mem_load(g_enum_name + i * 8) == h && r == 0 { mut r = __mem_load(g_enum_of + i * 8) }
        mut i = i + 1
    }
}

// 1 when the cases c1 and c2 (node kind 18) have the same pattern.
fn same_pattern(c1: i64, c2: i64) (r: i64)
{
    let p1: i64 = 0
    let p2: i64 = 0
    let k: i64 = 0
    mut p1 = __mem_load(g_ast_c + c1 * 8)
    mut p2 = __mem_load(g_ast_c + c2 * 8)
    mut r = 0
    if p1 == 0 && p2 == 0 {
        mut r = my_str_eq(__mem_load(g_ast_val + c1 * 8), __mem_load(g_ast_val + c2 * 8))
    }
    if p1 > 0 && p2 > 0 {
        mut k = __mem_load(g_ast_kind + p1 * 8)
        if k == __mem_load(g_ast_kind + p2 * 8) {
            if k == 1 && __mem_load(g_ast_val + p1 * 8) == __mem_load(g_ast_val + p2 * 8) { mut r = 1 }
            if k == 2 { mut r = my_str_eq(__mem_load(g_ast_val + p1 * 8), __mem_load(g_ast_val + p2 * 8)) }
        }
    }
}

// The patterns of a match: all variants of one enum, all numbers or all
// strings, and _ at the end.  Every match has an arm for every value: one
// for each variant of the enum, true and false, or _.  (need, 1 for a
// match that gives a value, says nothing more: a match as a statement ran
// no arm for a value that it had no pattern for, without a word.)
fn dfvm_match_check(nd: i64, need: i64) (r: i64)
{
    let bools: i64 = 0
    let missing: i64 = 0
    let w: i64 = 0
    let c: i64 = 0
    let kind: i64 = 0
    let first: i64 = 0
    let k: i64 = 0
    let e: i64 = 0
    let en: i64 = 0
    let seen: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let all: i64 = 0
    let r2: i64 = 0
    let w2: i64 = 0
    mut w = __mem_load(g_ast_b + nd * 8)
    while w > 0 {
        mut c = __mem_load(g_ast_a + w * 8)
        mut k = __mem_load(g_ast_c + c * 8)
        if k == 0 - 1 {
            mut all = 1
        } else {
            if k == 0 {
                mut kind = 1
                mut e = enum_of_variant(__mem_load(g_ast_val + c * 8))
                if e == 0 {
                    mut r2 = error_at(ast_line(c), "no enum has this variant (the pattern _ takes every value)", __mem_load(g_ast_val + c * 8))
                } else {
                    if en == 0 { mut en = e }
                    if en != e {
                        mut r2 = error_at(ast_line(c), "the patterns of a match are variants of one enum; this one is of another", __mem_load(g_ast_val + c * 8))
                    }
                    if __mem_load(g_ast_a + c * 8) != 0 && enum_has_arg_lookup(__mem_load(g_ast_val + c * 8)) == 0 {
                        mut r2 = error_at(ast_line(c), "this variant holds no value", __mem_load(g_ast_val + c * 8))
                    }
                    mut n = n + 1
                }
            } else {
                mut kind = __mem_load(g_ast_kind + k * 8) + 1
                // true (2) and false (1) of a match of a bool
                if __mem_load(g_ast_kind + k * 8) == 1 && __mem_load(g_ast_a + k * 8) == 1 {
                    mut bools = bools | (1 + __mem_load(g_ast_val + k * 8))
                } else {
                    mut bools = bools | 4
                }
            }
            if first == 0 { mut first = kind }
            if kind != first {
                mut r2 = error_at(ast_line(c), "the patterns of a match are all variants of one enum, all numbers or all strings", 0)
            } else {
                // an earlier arm with the same pattern
                mut w2 = __mem_load(g_ast_b + nd * 8)
                while w2 != w {
                    if same_pattern(__mem_load(g_ast_a + w2 * 8), c) == 1 {
                        mut r2 = error_at(ast_line(c), "this arm never runs: an arm before it has the same pattern", 0)
                    }
                    mut w2 = __mem_load(g_ast_b + w2 * 8)
                }
            }
        }
        mut w = __mem_load(g_ast_b + w * 8)
    }
    if all == 0 {
        if en > 0 {
            // the first variant without an arm
            while i < g_enum_count {
                if __mem_load(g_enum_of + i * 8) == en {
                    mut seen = 0
                    mut w = __mem_load(g_ast_b + nd * 8)
                    while w > 0 {
                        if str_hash(__mem_load(g_ast_val + __mem_load(g_ast_a + w * 8) * 8)) == __mem_load(g_enum_name + i * 8) { mut seen = 1 }
                        mut w = __mem_load(g_ast_b + w * 8)
                    }
                    if seen == 0 && missing == 0 { mut missing = __mem_load(g_enum_str + i * 8) }
                }
                mut i = i + 1
            }
            if missing != 0 {
                mut r2 = error_at(ast_line(nd), "a match needs an arm for every variant, or _ for the rest; this one has none for", missing)
            }
        } else {
            if bools != 3 {
                mut r2 = error_at(ast_line(nd), "this match has no arm for some values: add the arm _ for them (_ => {} when they need nothing)", 0)
            }
        }
    }
    mut r = 0
}

// match: the value is kept in a hidden local, and the arms are tried in
// their order.  An arm whose pattern is an enum variant compares the number
// of the variant; with a name in parentheses it stores the value that the
// variant holds in the local of that name.  A number is compared with ==, a
// string by its bytes (__str_eq), and _ takes everything.  When no arm
// fits, nothing runs.
fn dfvm_match(nd: i64) (r: i64)
{
    let cases: i64 = 0
    let c: i64 = 0
    let n: i64 = 0
    let ends: i64 = 0
    let ends_n: i64 = 0
    let nextp: i64 = 0
    let h: i64 = 0
    let pat: i64 = 0
    let bind: i64 = 0
    let body: i64 = 0
    let what: i64 = 0
    let mname: string = 0
    let mc: i64 = 0
    let mw: i64 = 0
    mut r = dfvm_match_check(nd, __mem_load(g_ast_c + nd * 8))
    mut cases = __mem_load(g_ast_b + nd * 8)
    while cases > 0 {
        mut n = n + 1
        mut cases = __mem_load(g_ast_b + cases * 8)
    }
    mut ends = malloc(n * 8 + 8)
    // the value in the hidden locals of this depth: __dfvm_m0, and
    // __dfvm_m0.8, ... for the words of an enum whose variants hold values
    mut mc = dfvm_type(__mem_load(g_ast_a + nd * 8))
    mut mw = 1
    if code_is_enum(mc) == 1 { mut mw = code_words(mc) }
    mut mname = str_join("__dfvm_m", int_text(g_dfvm_match_depth))
    mut r = dfvm_words_decl(mname, mw)
    if mw > 1 {
        mut r = dfvm_wide_push(__mem_load(g_ast_a + nd * 8), mc)
    } else {
        mut r = dfvm_expr(__mem_load(g_ast_a + nd * 8))
    }
    mut r = dfvm_words_pop(mname, 0, mw)
    mut g_dfvm_match_depth = g_dfvm_match_depth + 1
    mut cases = __mem_load(g_ast_b + nd * 8)
    while cases > 0 {
        mut c = __mem_load(g_ast_a + cases * 8)
        mut cases = __mem_load(g_ast_b + cases * 8)
        mut pat = __mem_load(g_ast_val + c * 8)
        mut bind = __mem_load(g_ast_a + c * 8)
        mut body = __mem_load(g_ast_b + c * 8)
        mut what = __mem_load(g_ast_c + c * 8)
        mut nextp = 0 - 1
        if what == 0 {
            // the number of the variant is the first word
            mut r = dfvm_push_name(mname)
            mut r = dfvm_ins_i64(enum_lookup(pat))
            mut r = dfvm_ins(32)
            mut nextp = dfvm_br_fwd(82)
            if bind > 0 {
                mut n = type_words(ty_at(c))
                mut r = dfvm_words_push(mname, 8, n)
                mut r = dfvm_words_decl(bind, n)
                mut r = var_type_add(bind, type_code(ty_at(c)))
                mut r = dfvm_words_pop(bind, 0, n)
            }
        }
        if what > 0 {
            if __mem_load(g_ast_kind + what * 8) == 2 {
                mut r = dfvm_expr(emit_call("__str_eq", gp_args(emit_ident(mname), what, 0)))
            } else {
                mut r = dfvm_push_name(mname)
                mut r = dfvm_expr(what)
                mut r = dfvm_ins(32)
            }
            mut nextp = dfvm_br_fwd(82)
        }
        if body > 0 { mut r = dfvm_stmt(body) }
        if nextp >= 0 {
            if cases > 0 {
                mut h = dfvm_br_fwd(80)
                __mem_store(ends + ends_n * 8, h)
                mut ends_n = ends_n + 1
            }
            mut r = dfvm_br_here(nextp)
        }
    }
    mut r = dfvm_land(ends, ends_n, 0)
    mut g_dfvm_match_depth = g_dfvm_match_depth - 1
    mut r = 0
}

fn dfvm_assign(name: string) (r: i64)
{
    let off: i64 = 0
    let goff: i64 = 0
    mut off = var_lookup(name)
    if off >= 0 {
        mut r = dfvm_ins_slot(65, off, name)
    } else {
        mut goff = glob_lookup(name)
        if goff >= 0 {
            mut r = dfvm_ins_slot(67, goff, name)
        } else {
            // nothing takes the value: drop it, or the stack would grow
            mut r = dfvm_ins(68)
            mut r = compile_error("there is no variable of this name here (let makes a new one)", name)
        }
    }
    mut r = 0
}

// === Statements in the output ===

// 1 when the value of a statement of kind k, as the last statement of a
// function, becomes the function's result.
fn dfvm_value_stmt(k: i64) (r: i64)
{
    mut r = 1
    if k == 32 { mut r = 0 }
    if k == 14 { mut r = 0 }
    if k == 10 { mut r = 0 }
    if k == 9 { mut r = 0 }
    if k == 12 { mut r = 0 }
    if k == 11 { mut r = 0 }
    if k == 13 { mut r = 0 }
    if k == 17 { mut r = 0 }
    if k == 15 { mut r = 0 }
    if k == 16 { mut r = 0 }
    if k == 42 { mut r = 0 }
    if k == 45 { mut r = 0 }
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
    if k == 20 { mut plain = 1 }
    if k == 23 { mut plain = 1 }
    if k == 19 { mut plain = 1 }
    if k == 42 { mut plain = 1 }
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
        mut r = dfvm_ins_slot(65, off, name)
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
            if what == 6 {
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
        mut br = dfvm_br_fwd(82)
        mut r = dfvm_kfail_add(br, line, what, 0, 0 - 1)
    } else {
        mut br = dfvm_br_fwd(81)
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
    mut r = dfvm_ins_builtin(142, 4)
    mut r = dfvm_ins(68)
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
        mut r = dfvm_contracts(g_dfvm_ens, 2)
        mut r = dfvm_retval(g_dfvm_rets, code_words(g_dfvm_ret_code))
    } else {
        mut r = dfvm_value(va, g_dfvm_ret_code)
        mut r = dfvm_contracts(g_dfvm_ens, 2)
    }
    mut r = 0
}

fn dfvm_stmt(nd: i64) (r: i64)
{
    let k: i64 = 0
    let is_last: i64 = 0
    mut k = __mem_load(g_ast_kind + nd * 8)
    // the line of the statement, for the messages about it
    if k != 20 { mut g_dfvm_stmt_line = ast_line(nd) }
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
    if k == 20 {
        // The statements of a block, one after the other.  (Going down the
        // list by recursion overflowed the stack at about 1,900 statements.)
        mut cur = nd
        while cur > 0 {
            if __mem_load(g_ast_kind + cur * 8) == 20 {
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
    } else {
        if k == 10 {
            mut g_dfvm_stmt_line = ast_line(nd)
            if __mem_load(g_ast_c + nd * 8) == 1 {
                if var_lookup(__mem_load(g_ast_val + nd * 8)) < 0 && glob_lookup(__mem_load(g_ast_val + nd * 8)) < 0 {
                    mut r = error_at(ast_line(nd), "mut changes a variable, and there is none of this name here (let makes a new one)", __mem_load(g_ast_val + nd * 8))
                }
            }
            mut r = dfvm_let_stmt(__mem_load(g_ast_val + nd * 8), __mem_load(g_ast_a + nd * 8), __mem_load(g_ast_b + nd * 8))
        } else {
            if k == 9 {
                mut r = dfvm_set(__mem_load(g_ast_a + nd * 8), __mem_load(g_ast_b + nd * 8))
            } else {
                if k == 4 {
                    // a call statement: the value of the call is dropped (a
                    // store whose value nobody uses leaves none)
                    mut g_dfvm_discard = 1
                    mut r = dfvm_call(__mem_load(g_ast_val + nd * 8), __mem_load(g_ast_a + nd * 8))
                    if g_dfvm_left == 1 { mut r = dfvm_drop(code_words(ty_at(nd))) }
                } else {
                    if k == 11 {
                        let brp: i64 = 0
                        let eb: i64 = 0
                        let elb: i64 = 0
                        let bendp: i64 = 0
                        mut r = dfvm_expr(__mem_load(g_ast_a + nd * 8))
                        mut brp = dfvm_br_fwd(82)
                        mut eb = __mem_load(g_ast_b + nd * 8)
                        if eb > 0 { mut r = dfvm_stmt(eb) }
                        mut elb = __mem_load(g_ast_c + nd * 8)
                        if elb > 0 {
                            mut bendp = dfvm_br_fwd(80)
                            mut r = dfvm_br_here(brp)
                            mut r = dfvm_stmt(elb)
                            mut r = dfvm_br_here(bendp)
                        } else {
                            mut r = dfvm_br_here(brp)
                        }
                    } else {
                        if k == 42 {
                            mut r = dfvm_region(nd)
                        } else {
                        if k == 45 {
                            // assert(E), unless the prover proved it
                            if g_no_contracts == 0 && vc_drop(nd) == 0 {
                                mut r = dfvm_contract_check(__mem_load(g_ast_a + nd * 8), ast_line(nd), 4)
                            }
                        } else {
                            mut r = dfvm_stmt_more(nd, k)
                        }
                        }
                    }
                }
            }
        }
    }
    mut r = 0
}

// The second half of dfvm_stmt_plain: loops, return, yield, nested functions.
fn dfvm_stmt_more(nd: i64, k: i64) (r: i64)
{
    let va: i64 = 0
    if k == 32 {
        mut g_dfvm_stmt_line = ast_line(nd)
        mut r = dfvm_multi_let(nd)
    } else {
    if k == 12 {
        mut r = dfvm_while(nd)
    } else {
        if k == 13 {
            mut r = dfvm_for(nd)
        } else {
            if k == 15 {
                mut r = dfvm_break()
            } else {
                if k == 16 {
                    mut r = dfvm_continue()
                } else {
                    if k == 14 {
                        mut va = __mem_load(g_ast_a + nd * 8)
                        if g_dfvm_multi > 0 {
                            if va > 0 {
                                mut r = error_at(ast_line(nd), "a function with several results returns them with return alone, after it has set them", 0)
                            }
                            mut r = dfvm_contracts(g_dfvm_ens, 2)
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
                            mut r = dfvm_contracts(g_dfvm_ens, 2)
                            mut r = dfvm_retval(g_dfvm_rets, code_words(g_dfvm_ret_code))
                        }
                        mut r = dfvm_rgn_free(0)
                        mut r = dfvm_ret(code_words(g_dfvm_ret_code))
                        }
                    } else {
                        if k == 23 {
                            mut va = __mem_load(g_ast_a + nd * 8)
                            if va > 0 { mut r = dfvm_expr(va) } else { mut r = dfvm_ins(4) }
                            mut r = dfvm_ins(144)
                        } else {
                            if k == 19 {
                                mut r = dfvm_func_body(nd)
                            } else {
                                if k == 17 {
                                    mut r = dfvm_match(nd)
                                } else {
                                    // any other expression, such as
                                    // a && f(): its value is dropped
                                    if k == 40 {
                                        // __chan_recv(c) of a struct
                                        mut r = dfvm_expr(ast_field(nd, g_ast_a))
                                        mut r = dfvm_box_free(code_words(ty_at(nd)))
                                    } else {
                                        if k == 43 {
                                            // e? whose value is dropped
                                            mut r = dfvm_try(nd)
                                        } else {
                                            mut r = dfvm_expr(nd)
                                            mut r = dfvm_ins(68)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    }
    mut r = 0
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
            if ast_field(nd, g_ast_kind) == 19 {
                mut n = dfvm_res_count(ast_field(nd, g_ast_b))
                if n > 1 {
                    mut r = error_at(g_dfvm_stmt_line, "the function gives several results, not one value: take them with let (a, b) = f(...)", name)
                }
            }
        }
    }
}

// let (a, b) = f(...) or mut (a, b) = f(...) (node kind 32).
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
        if ast_field(init, g_ast_kind) == 4 {
            mut fname = ast_field(init, g_ast_val)
            if var_lookup(fname) < 0 {
                mut fnd = dfvm_fn_node(fname)
            }
        }
    }
    if fnd == 0 {
        mut ok = 0
        mut r = error_at(line, "let (a, b) = CALL takes the results of a call of a function of the program by its name", 0)
    } else {
        if ast_field(fnd, g_ast_kind) != 19 || ast_field(fnd, g_ast_c) == 0 {
            mut ok = 0
            mut r = error_at(line, "let (a, b) = CALL takes the results of a function of the program (not of a coroutine or an extern fn)", fname)
        }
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
                    mut r = dfvm_ins(68)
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
                            mut r = dfvm_ins(68)
                            mut w = w - 1
                        }
                    } else {
                        mut r = dfvm_words_pop(nm, 0, code_words(c))
                    }
                } else {
                    if code_is_wide(vc) == 1 {
                        mut r = error_at(line, "the result is one word and the variable is not", nm)
                        mut r = dfvm_ins(68)
                    } else {
                        mut r = dfvm_conv_code(vc, c)
                        mut r = dfvm_assign(nm)
                    }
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
        if new == 1 && ast_field(b, g_ast_kind) == 37 && ty_at(b) == c {
            // a struct value goes straight into its slots
            mut r = dfvm_lit_fill(b, c, v, 0)
        } else {
            mut r = dfvm_name_set(v, b)
        }
        // A closure as the value: a call of the variable gives what the
        // closure gives, a float or not.
        if ast_field(b, g_ast_kind) == 27 { mut fret = g_dfvm_clo_fret }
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
        mut r = da_ch(10)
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
        } else {
        if lanes > 0 {
            mut r = dfvm_push_name(a)
            mut r = dfvm_push_name(b)
            mut r = dfvm_ins(38)
            mut h2 = dfvm_br_fwd(81)
            mut r = dfvm_bounds_fail(line, a, b)
            mut r = dfvm_br_here(h2)
            mut en = dfvm_sl_temp("__sl_e", 0)
            mut r = dfvm_push_name(a)
            mut r = dfvm_ins_i64(lanes)
            mut r = dfvm_ins(16)
            mut r = dfvm_assign(en)
            // "range end I + LANES out of range for length N"
            mut r = dfvm_bounds_fail(line + (1 << 40), en, b)
        } else {
            mut r = dfvm_bounds_fail(line, a, b)
        }
        }
        mut r = da_ins_start("br L")
        mut r = da_int(h)
        mut r = da_ch(10)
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
        mut r = dfvm_ins(38)
        mut h = dfvm_br_fwd(82)
        mut r = dfvm_kfail_add(h, line, iname, nn, lanes)
        mut r = dfvm_push_name(iname)
        mut r = dfvm_ins_i64(lanes)
        mut r = dfvm_ins(16)
        mut r = dfvm_push_name(nn)
        mut r = dfvm_ins(39)
        mut h = dfvm_br_fwd(82)
        mut r = dfvm_kfail_add(h, line, iname, nn, lanes)
    }
    mut r = 0
}

// The vector instruction "TYPE.OP" (with the offset off when it is not 0)
// for the vector type code t.
fn dfvm_vins(t: i64, op: string, off: i64) (r: i64)
{
    mut r = da_ins_start(vec_code_name(t))
    mut r = da_ch(46)
    mut r = da_str(op)
    if off != 0 {
        mut r = da_ch(32)
        mut r = da_int(off)
    }
    mut r = da_ch(10)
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
            if ast_field(a0, g_ast_kind) == 3 {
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
    } else {
        if k == 5 {
            if code_is_vec(dfvm_type(ast_field(nd, g_ast_a))) + code_is_vec(dfvm_type(ast_field(nd, g_ast_b))) > 0 {
                mut r = error_at(ast_line(nd), "vectors have + - * / and ^ only; compare them with min and max", 0)
                mut r = dfvm_ins_i64(0)
                mut r = 1
            }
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
                mut r = da_ch(10)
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
        if k == 20 {
            if dfvm_hint_body(ast_field(s, g_ast_a)) == 0 { mut r = 0 }
            mut s = ast_field(s, g_ast_b)
        } else {
            if k != 4 {
                if k < 9 { mut r = 0 }
                if k > 10 { mut r = 0 }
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
        if ast_field(cond, g_ast_kind) == 5 {
            mut op = ast_field(cond, g_ast_val)
            mut a = ast_field(cond, g_ast_a)
            mut b = ast_field(cond, g_ast_b)
            if op == 9798 {
                mut r = dfvm_hint_cond(a, put)
                if r == 1 { mut r = dfvm_hint_cond(b, put) }
            } else {
                // a < b, a <= b, b > a and b >= a
                mut lt = 0 - 1
                if op == 15485 { mut lt = 0 }
                if op == 60 { mut lt = 1 }
                if op == 15997 || op == 62 {
                    mut lt = 0
                    if op == 62 { mut lt = 1 }
                    mut k = a
                    mut a = b
                    mut b = k
                }
                if lt >= 0 {
                    mut c = 0
                    if ast_field(a, g_ast_kind) == 5 {
                        if ast_field(a, g_ast_val) == 43 {
                            mut k = ast_field(a, g_ast_b)
                            if ast_field(k, g_ast_kind) == 1 {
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
                            mut r = da_ch(32)
                            mut r = da_int(c)
                            if lt == 1 {
                                mut r = da_str(" lt ")
                            } else {
                                mut r = da_str(" le ")
                            }
                            mut r = da_str(lim)
                            mut r = da_ch(10)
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
        if ast_field(nd, g_ast_kind) == 3 {
            mut s = ast_field(nd, g_ast_val)
            if var_lookup(s) >= 0 {
                if dfvm_name_type(s) == 0 { mut r = s }
            }
        }
        if ast_field(nd, g_ast_kind) == 7 {
            if my_str_eq(ast_field(nd, g_ast_val), "len") == 1 {
                mut t = ast_field(nd, g_ast_a)
                if ast_field(t, g_ast_kind) == 3 {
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
        if k == 5 {
            if op == 9798 {
                mut r = dfvm_kbce(a, body)
                mut r = dfvm_kbce(b, body)
            }
            // a < b is a + 1 <= b; b >= a and b > a are the same
            mut c = 0 - 1
            if op == 15485 { mut c = 0 }
            if op == 60 { mut c = 1 }
            if op == 15997 {
                mut c = 0
                mut k = a
                mut a = b
                mut b = k
            }
            if op == 62 {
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
        if ast_field(lhs, g_ast_kind) == 5 {
            if ast_field(lhs, g_ast_val) == 43 {
                mut v = dfvm_kbce_var(ast_field(lhs, g_ast_a))
                mut one = ast_field(lhs, g_ast_b)
                if ast_field(one, g_ast_kind) != 1 { mut v = 0 }
                if ast_field(one, g_ast_val) < 0 { mut v = 0 }
                mut cc = cc + ast_field(one, g_ast_val)
            }
        }
    }
    // rhs: S.len
    mut sname = 0
    if ast_field(rhs, g_ast_kind) == 7 {
        if my_str_eq(ast_field(rhs, g_ast_val), "len") == 1 {
            mut one = ast_field(rhs, g_ast_a)
            if ast_field(one, g_ast_kind) == 3 {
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
                        if ast_field(cur, g_ast_kind) == 20 {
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
        if ast_field(nd, g_ast_kind) == 3 {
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
        if k == 20 {
            if dfvm_knonneg(ast_field(s, g_ast_a), v) == 0 { mut r = 0 }
            mut s = ast_field(s, g_ast_b)
        } else {
            if k == 10 {
                if my_str_eq(ast_field(s, g_ast_val), v) == 1 {
                    if dfvm_knonneg_val(ast_field(s, g_ast_b), v) == 0 { mut r = 0 }
                }
            }
            if k == 9 {
                mut t = ast_field(s, g_ast_a)
                if ast_field(t, g_ast_kind) == 3 {
                    if my_str_eq(ast_field(t, g_ast_val), v) == 1 {
                        if dfvm_knonneg_val(ast_field(s, g_ast_b), v) == 0 { mut r = 0 }
                    }
                }
            }
            if k == 11 {
                if dfvm_knonneg(ast_field(s, g_ast_b), v) == 0 { mut r = 0 }
                if dfvm_knonneg(ast_field(s, g_ast_c), v) == 0 { mut r = 0 }
            }
            if k == 12 {
                if dfvm_knonneg(ast_field(s, g_ast_b), v) == 0 { mut r = 0 }
            }
            if k == 13 {
                if my_str_eq(ast_field(s, g_ast_val), v) == 1 { mut r = 0 }
                if dfvm_knonneg(ast_field(s, g_ast_c), v) == 0 { mut r = 0 }
            }
            if k >= 17 {
                if k <= 18 {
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
        if k == 20 {
            if dfvm_klet(ast_field(s, g_ast_a), name) == 1 { mut r = 1 }
            mut s = ast_field(s, g_ast_b)
        } else {
            if k == 10 {
                if my_str_eq(ast_field(s, g_ast_val), name) == 1 {
                    if ast_field(s, g_ast_a) > 0 {
                        if type_code(ast_field(s, g_ast_a)) == 0 { mut r = 1 }
                    }
                }
            }
            if k == 11 {
                if dfvm_klet(ast_field(s, g_ast_b), name) == 1 { mut r = 1 }
                if dfvm_klet(ast_field(s, g_ast_c), name) == 1 { mut r = 1 }
            }
            if k == 12 {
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
        if ast_field(nd, g_ast_kind) == 1 {
            if ast_field(nd, g_ast_val) >= 0 { mut r = 1 }
        }
        if ast_field(nd, g_ast_kind) == 3 {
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
        if ast_field(nd, g_ast_kind) == 5 {
            if ast_field(nd, g_ast_val) == 43 {
                mut a = ast_field(nd, g_ast_a)
                mut b = ast_field(nd, g_ast_b)
                if ast_field(b, g_ast_kind) == 3 {
                    mut a = b
                    mut b = ast_field(nd, g_ast_a)
                }
                if ast_field(a, g_ast_kind) == 3 {
                    if my_str_eq(ast_field(a, g_ast_val), v) == 1 {
                        if ast_field(b, g_ast_kind) == 1 {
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
        if ast_field(nd, g_ast_kind) == 3 {
            if my_str_eq(ast_field(nd, g_ast_val), v) == 1 { mut r = 0 }
        }
        if ast_field(nd, g_ast_kind) == 5 {
            if ast_field(nd, g_ast_val) == 43 {
                mut a = ast_field(nd, g_ast_a)
                mut b = ast_field(nd, g_ast_b)
                if ast_field(b, g_ast_kind) == 3 {
                    mut a = b
                    mut b = ast_field(nd, g_ast_a)
                }
                if ast_field(a, g_ast_kind) == 3 {
                    if my_str_eq(ast_field(a, g_ast_val), v) == 1 {
                        if ast_field(b, g_ast_kind) == 1 {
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
    if ast_field(a0, g_ast_kind) == 3 {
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
        if ast_field(nd, g_ast_kind) == 3 {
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
            if k == 4 {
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
                    if ast_field(cur, g_ast_kind) == 20 {
                        mut one = ast_field(cur, g_ast_a)
                        mut cur = ast_field(cur, g_ast_b)
                    } else {
                        mut one = cur
                        mut cur = 0
                    }
                    mut r = dfvm_kbce_mark(one, v, s, c)
                }
            }
            if k == 8 {
                if dfvm_kbce_is(ast_field(nd, g_ast_a), s) == 1 {
                    mut off = dfvm_kbce_off(ast_field(nd, g_ast_b), v)
                    if off >= 0 {
                        if off + 1 <= c { __byte_store(g_kv_safe, nd, 1) }
                    }
                }
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
            }
            if k == 20 {
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
            }
            if k == 5 {
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
            }
            if k == 6 { mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c) }
            if k == 9 {
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
            }
            if k == 10 { mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c) }
            if k == 11 {
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_a), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_b), v, s, c)
                mut r = dfvm_kbce_mark(ast_field(nd, g_ast_c), v, s, c)
            }
            if k == 12 {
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
        if k == 4 {
            if my_str_eq(ast_field(nd, g_ast_val), "load") == 1 {
                mut r = dfvm_vcheck_load(nd)
            } else {
                mut cur = ast_field(nd, g_ast_a)
                while cur > 0 {
                    if ast_field(cur, g_ast_kind) == 20 {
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
        if k == 5 {
            mut r = dfvm_vchecks(ast_field(nd, g_ast_a))
            mut r = dfvm_vchecks(ast_field(nd, g_ast_b))
        }
        if k == 6 {
            mut r = dfvm_vchecks(ast_field(nd, g_ast_a))
        }
        if k == 8 {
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
        if ast_field(a0, g_ast_kind) == 3 {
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
        if ast_field(idx, g_ast_kind) == 3 {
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

// The same for s[i] (node nd, kind 8) on a slice in a kernel: the check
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
                if ast_field(idx, g_ast_kind) == 3 {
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
    if k == 3 {
        mut r = dfvm_push_name(v)
        mut done = 1
    }
    if k == 5 {
        mut op = 0
        if v == 43 { mut op = "add" }
        if v == 45 { mut op = "sub" }
        if v == 42 { mut op = "mul" }
        if v == 47 { mut op = "div" }
        if v == 94 { mut op = "xor" }
        if op != 0 {
            if t != 40 {
                if t != 41 {
                    mut r = error_at(ast_line(nd), "this vector type has no arithmetic", vec_code_name(t))
                }
                if v == 42 {
                    mut r = error_at(ast_line(nd), "an i32x8 has + - and ^ only", 0)
                }
                if v == 47 {
                    mut r = error_at(ast_line(nd), "an i32x8 has + - and ^ only", 0)
                }
            } else {
                if v == 94 {
                    mut r = error_at(ast_line(nd), "an f32x8 has + - * / only", 0)
                }
            }
            mut r = dfvm_vexpr_to(a, t)
            mut r = dfvm_vexpr_to(b, t)
            mut r = dfvm_vins(t, op, 0)
            mut done = 1
        }
    }
    if k == 6 {
        if v == 45 {
            if t > 41 {
                mut r = error_at(ast_line(nd), "this vector type has no arithmetic", vec_code_name(t))
            }
            mut r = dfvm_vsplat_zero(t)
            mut r = dfvm_vexpr_to(a, t)
            mut r = dfvm_vins(t, "sub", 0)
            mut done = 1
        }
    }
    if k == 4 {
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
            if ast_field(a0, g_ast_kind) == 3 {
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
                if ast_field(kn, g_ast_kind) == 1 {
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
        if __byte_load(name, 0) != 95 {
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
    if ast_field(idx, g_ast_kind) == 5 {
        if ast_field(idx, g_ast_val) == 43 {
            mut a = ast_field(idx, g_ast_a)
            mut b = ast_field(idx, g_ast_b)
            if ast_field(a, g_ast_kind) == 1 {
                mut a = b
                mut b = ast_field(idx, g_ast_a)
            }
            if ast_field(b, g_ast_kind) == 1 {
                if ast_field(a, g_ast_kind) == 3 {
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
    if ast_field(idx, g_ast_kind) == 3 {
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
    } else {
    if k >= 0 {
        // checked before the expression (dfvm_vcheck_load)
        mut r = dfvm_push_name(__mem_load(g_kvl + k * 24 + 8))
        mut r = dfvm_push_name(__mem_load(g_kvl + k * 24 + 16))
        mut r = dfvm_ins_i64(sz)
        mut r = dfvm_ins(18)
        mut r = dfvm_ins(16)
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
        mut r = dfvm_ins(18)
        mut r = dfvm_ins(16)
        mut r = dfvm_vins(t, op, g_kv_off * sz)
        mut g_dfvm_sl_depth = d
    }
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
        mut r = dfvm_ins(18)
        mut r = dfvm_ins(16)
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
                if __mem_load(g_ast_kind + nd * 8) == 24 {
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
    mut r = dfvm_ins_slot(64, t, name)
    mut r = 0
}

fn dfvm_hl_pop(name: string) (r: i64)
{
    let t: i64 = 0
    mut t = dfvm_temp(name)
    mut r = dfvm_ins_slot(65, t, name)
    mut r = 0
}

// 1 when name is the variable of a route arm: a name, and not "_".
fn dfvm_route_var(name: i64) (r: i64)
{
    mut r = 0
    if name != 0 {
        mut r = 1
        if __byte_load(name, 0) == 95 {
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
                mut next = dfvm_br_fwd(82)
            }
            mut r = dfvm_words_push(bind, 0, code_words(code))
            mut r = dfvm_ins_call(fnidx, code_words(code))
            mut r = dfvm_ins(84)
            if cond > 0 {
                mut r = dfvm_br_here(next)
            }
        }
        mut j = j + 1
    }
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins(84)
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
        mut r = da_ch(10)
    }
    while gi < g_glob_count {
        let gval: i64 = 0
        mut gval = __mem_load(g_glob_val + gi * 8)
        if g_dfvm_text == 1 {
            mut r = dfvm_global_decl(__mem_load(g_glob_name + gi * 8), gval)
        } else {
            if gval != 0 {
                mut r = dfvm_byte(g_dfvm, 1)
                mut r = dfvm_i64(g_dfvm, gval)
                mut r = dfvm_byte(g_dfvm, 67)
                mut r = dfvm_u16(g_dfvm, gi)
            }
        }
        mut gi = gi + 1
    }
    // Reserve 5 bytes for BR to main (patched after all functions emitted)
    let br_pos: i64 = 0
    mut br_pos = dfvm_pos(g_dfvm)
    if g_dfvm_text == 0 {
        mut r = dfvm_byte(g_dfvm, 80)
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
            mut r = da_ch(32)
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
    mut r = da_ch(10)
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
        mut r = dfvm_kern_begin(name)
    } else {
    if ast_field(nd, g_ast_kind) == 24 {
        mut r = dfvm_coro_begin(name)
    } else {
        mut r = dfvm_func_begin(name)
    }
    }
    mut p = params
    let is_main: i64 = 0
    if g_dfvm_kern == 0 && ast_field(nd, g_ast_kind) == 19 { mut is_main = my_str_eq(name, "main") }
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
        if ast_field(nd, g_ast_kind) == 24 {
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
    if ast_field(nd, g_ast_kind) == 19 {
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
    if ast_field(nd, g_ast_kind) == 24 {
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
    mut r = dfvm_contracts(g_dfvm_ens, 1)
    mut r = dfvm_contracts(g_dfvm_ens, 6)
    if body > 0 {
        mut r = dfvm_stmt(body)
    }
    if ast_field(nd, g_ast_kind) != 24 { mut r = dfvm_contracts(g_dfvm_ens, 2) }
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
    if fkind == 24 {
        mut r = dfvm_ins(145)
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
        mut r = dfvm_ins(4)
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

// === The interpreter (--run-dfvm) ===
//
// --run-dfvm FILE runs a DFVM bytecode file (written with --dfvm) here,
// without machine code: dfvm_run_file reads it and dfvm_run steps
// through it.  The floats come first, then the instructions.

// === Floats of the interpreter ===
//
// The float builtins of the interpreter (--run-dfvm) compute with whole
// numbers what the instructions of the processor compute: a float is the
// 64 bits of a double (IEEE 754 binary64), and fadd, fsub, fmul, fdiv,
// fsqrt and i2f round to nearest even, also below the smallest normal
// double and up to infinity, so the bits are those of machine code.  A
// NaN comes out as on aarch64: a NaN operand gives itself made quiet (a
// signaling one before a quiet one, the first before the second), and an
// invalid operation (inf - inf, 0 * inf, 0 / 0, inf / inf, the root of a
// negative number) gives the quiet NaN 0x7FF8000000000000 (x86-64 gives
// 0xFFF8000000000000).  f2i drops the fraction; out of range it gives
// the nearest whole number of 64 bits and 0 for a NaN, as on aarch64
// (x86-64 gives -2^63 for all of these).
//
// Inside, a number is a sign, an exponent e and a significand sig of up
// to 63 bits that stand for sig * 2^(e - 1085): with the top bit of sig
// at bit 62, e is the exponent field of the double and bits 10 and up are
// its 53 bits (dfvm_sf_pack rounds at bit 10).  A significand that went
// through a shift to the right keeps a 1 in its lowest bit when a 1 fell
// out (dfvm_sf_jam), so the rounding sees that the value lies above.

// The 52 bits of the fraction of a double
fn dfvm_sf_m52() (r: i64)
{
    mut r = (1 << 52) - 1
}

// 1 when the double a is a NaN
fn dfvm_sf_is_nan(a: i64) (r: i64)
{
    mut r = 0
    if ((a >> 52) & 2047) == 2047 {
        if (a & dfvm_sf_m52()) != 0 { mut r = 1 }
    }
}

// 1 when the double a is 0 or -0
fn dfvm_sf_is_zero(a: i64) (r: i64)
{
    mut r = 0
    if (a << 1) == 0 { mut r = 1 }
}

// The NaN of an invalid operation (as on aarch64)
fn dfvm_sf_default_nan() (r: i64)
{
    mut r = (2047 << 52) | (1 << 51)
}

// The NaN that an operation with the NaN operand a or b (or both) gives:
// a signaling NaN before a quiet one, a before b, made quiet
fn dfvm_sf_nan2(a: i64, b: i64) (r: i64)
{
    mut r = b
    if dfvm_sf_is_nan(a) == 1 { mut r = a }
    if dfvm_sf_is_nan(b) == 1 {
        if ((b >> 51) & 1) == 0 { mut r = b }
    }
    if dfvm_sf_is_nan(a) == 1 {
        if ((a >> 51) & 1) == 0 { mut r = a }
    }
    mut r = r | (1 << 51)
}

// x (0 or more) shifted right by n bits, with a 1 in the lowest bit when
// a bit that fell out was 1
fn dfvm_sf_jam(x: i64, n: i64) (r: i64)
{
    mut r = x
    if n > 0 {
        if n < 63 {
            mut r = x >> n
            if (x & ((1 << n) - 1)) != 0 { mut r = r | 1 }
        } else {
            mut r = 0
            if x != 0 { mut r = 1 }
        }
    }
}

// The place of the highest 1 bit of x (x above 0)
fn dfvm_sf_top(x: i64) (r: i64)
{
    let v: i64 = 0
    mut v = x
    mut r = 0
    if (v >> 32) != 0 {
        mut v = v >> 32
        mut r = r + 32
    }
    if (v >> 16) != 0 {
        mut v = v >> 16
        mut r = r + 16
    }
    if (v >> 8) != 0 {
        mut v = v >> 8
        mut r = r + 8
    }
    if (v >> 4) != 0 {
        mut v = v >> 4
        mut r = r + 4
    }
    if (v >> 2) != 0 {
        mut v = v >> 2
        mut r = r + 2
    }
    if (v >> 1) != 0 {
        mut r = r + 1
    }
}

// The double nearest to (-1)^sg * sig * 2^(e - 1085), sig from 0 to
// 2^63 - 1, to even when it lies halfway
fn dfvm_sf_pack(sg: i64, e: i64, sig: i64) (r: i64)
{
    let x: i64 = 0
    let ex: i64 = 0
    let t: i64 = 0
    let q: i64 = 0
    let rb: i64 = 0
    mut x = sig
    mut ex = e
    mut r = sg << 63
    if x != 0 {
        mut t = dfvm_sf_top(x)
        if t < 62 {
            mut x = x << (62 - t)
            mut ex = ex - (62 - t)
        }
        if ex >= 2047 {
            mut r = r | (2047 << 52)
        } else {
            if ex <= 0 {
                // below the smallest normal double
                mut x = dfvm_sf_jam(x, 1 - ex)
                mut ex = 1
            }
            mut q = x >> 10
            mut rb = x & 1023
            if rb > 512 { mut q = q + 1 }
            if rb == 512 { mut q = q + (q & 1) }
            // q holds the bit of 2^52 of a normal double: the exponent
            // field ex - 1 plus that bit is ex (and a carry of the
            // rounding goes on into the exponent, up to infinity)
            if (x >> 62) != 0 {
                mut r = r | (((ex - 1) << 52) + q)
            } else {
                mut r = r | q
            }
        }
    }
}

// The significand of the finite double a (not 0) with its top bit at bit
// 52, and in g_sf_exp its exponent: a = sig * 2^(g_sf_exp - 1075)
fn dfvm_sf_norm(a: i64) (r: i64)
{
    let e: i64 = 0
    let t: i64 = 0
    mut e = (a >> 52) & 2047
    mut r = a & dfvm_sf_m52()
    if e == 0 {
        mut t = dfvm_sf_top(r)
        mut r = r << (52 - t)
        mut g_sf_exp = 1 - (52 - t)
    } else {
        mut r = r | (1 << 52)
        mut g_sf_exp = e
    }
}

fn dfvm_fadd(a: i64, b: i64) (r: i64)
{
    let sa: i64 = 0
    let sb: i64 = 0
    let ea: i64 = 0
    let eb: i64 = 0
    let xa: i64 = 0
    let xb: i64 = 0
    let da: i64 = 0
    let db: i64 = 0
    let t: i64 = 0
    let sig: i64 = 0
    mut sa = (a >> 63) & 1
    mut sb = (b >> 63) & 1
    mut ea = (a >> 52) & 2047
    mut eb = (b >> 52) & 2047
    if dfvm_sf_is_nan(a) + dfvm_sf_is_nan(b) > 0 {
        mut r = dfvm_sf_nan2(a, b)
    } else {
        if ea == 2047 {
            mut r = a
            if eb == 2047 {
                if sa != sb { mut r = dfvm_sf_default_nan() }
            }
        } else {
            if eb == 2047 {
                mut r = b
            } else {
                if dfvm_sf_is_zero(b) == 1 {
                    mut r = a
                    // -0 + -0 is -0, every other sum of zeros +0
                    if dfvm_sf_is_zero(a) == 1 { mut r = (sa & sb) << 63 }
                } else {
                    if dfvm_sf_is_zero(a) == 1 {
                        mut r = b
                    } else {
                        // both finite and not 0: significands with the
                        // top at bit 61, so that a sum fits
                        mut xa = a & dfvm_sf_m52()
                        mut da = ea + 1
                        if ea == 0 {
                            mut da = 2
                        } else {
                            mut xa = xa | (1 << 52)
                        }
                        mut xb = b & dfvm_sf_m52()
                        mut db = eb + 1
                        if eb == 0 {
                            mut db = 2
                        } else {
                            mut xb = xb | (1 << 52)
                        }
                        mut xa = xa << 9
                        mut xb = xb << 9
                        // a the larger in size
                        mut t = 0
                        if da < db { mut t = 1 }
                        if da == db {
                            if xa < xb { mut t = 1 }
                        }
                        if t == 1 {
                            mut t = xa
                            mut xa = xb
                            mut xb = t
                            mut t = da
                            mut da = db
                            mut db = t
                            mut t = sa
                            mut sa = sb
                            mut sb = t
                        }
                        mut xb = dfvm_sf_jam(xb, da - db)
                        if sa == sb {
                            mut sig = xa + xb
                        } else {
                            mut sig = xa - xb
                        }
                        if sig == 0 {
                            mut r = 0
                        } else {
                            mut r = dfvm_sf_pack(sa, da, sig)
                        }
                    }
                }
            }
        }
    }
}

fn dfvm_fsub(a: i64, b: i64) (r: i64)
{
    if dfvm_sf_is_nan(a) + dfvm_sf_is_nan(b) > 0 {
        mut r = dfvm_sf_nan2(a, b)
    } else {
        mut r = dfvm_fadd(a, b ^ (1 << 63))
    }
}

fn dfvm_fmul(a: i64, b: i64) (r: i64)
{
    let sg: i64 = 0
    let ea: i64 = 0
    let eb: i64 = 0
    let xa: i64 = 0
    let xb: i64 = 0
    let da: i64 = 0
    let lo: i64 = 0
    let mid: i64 = 0
    let hi: i64 = 0
    let m26: i64 = 0
    let sig: i64 = 0
    mut sg = ((a ^ b) >> 63) & 1
    mut ea = (a >> 52) & 2047
    mut eb = (b >> 52) & 2047
    if dfvm_sf_is_nan(a) + dfvm_sf_is_nan(b) > 0 {
        mut r = dfvm_sf_nan2(a, b)
    } else {
        if ea == 2047 {
            mut r = (sg << 63) | (2047 << 52)
            if dfvm_sf_is_zero(b) == 1 { mut r = dfvm_sf_default_nan() }
        } else {
            if eb == 2047 {
                mut r = (sg << 63) | (2047 << 52)
                if dfvm_sf_is_zero(a) == 1 { mut r = dfvm_sf_default_nan() }
            } else {
                if dfvm_sf_is_zero(a) + dfvm_sf_is_zero(b) > 0 {
                    mut r = sg << 63
                } else {
                    mut xa = dfvm_sf_norm(a)
                    mut da = g_sf_exp
                    mut xb = dfvm_sf_norm(b)
                    mut da = da + g_sf_exp
                    // the 106 bits of xa * xb from halves of 26 and 27
                    // bits: hi * 2^52 + lo
                    mut m26 = (1 << 26) - 1
                    mut lo = (xa & m26) * (xb & m26)
                    mut mid = (xa >> 26) * (xb & m26) + (xa & m26) * (xb >> 26)
                    mut hi = (xa >> 26) * (xb >> 26)
                    mut lo = lo + ((mid & m26) << 26)
                    mut hi = hi + (mid >> 26) + (lo >> 52)
                    mut lo = lo & dfvm_sf_m52()
                    mut sig = (hi << 9) | (lo >> 43)
                    if (lo & ((1 << 43) - 1)) != 0 { mut sig = sig | 1 }
                    mut r = dfvm_sf_pack(sg, da - 1022, sig)
                }
            }
        }
    }
}

fn dfvm_fdiv(a: i64, b: i64) (r: i64)
{
    let sg: i64 = 0
    let ea: i64 = 0
    let eb: i64 = 0
    let xa: i64 = 0
    let xb: i64 = 0
    let da: i64 = 0
    let q: i64 = 0
    let i: i64 = 0
    mut sg = ((a ^ b) >> 63) & 1
    mut ea = (a >> 52) & 2047
    mut eb = (b >> 52) & 2047
    if dfvm_sf_is_nan(a) + dfvm_sf_is_nan(b) > 0 {
        mut r = dfvm_sf_nan2(a, b)
    } else {
        if ea == 2047 {
            mut r = (sg << 63) | (2047 << 52)
            if eb == 2047 { mut r = dfvm_sf_default_nan() }
        } else {
            if eb == 2047 {
                mut r = sg << 63
            } else {
                if dfvm_sf_is_zero(b) == 1 {
                    mut r = (sg << 63) | (2047 << 52)
                    if dfvm_sf_is_zero(a) == 1 { mut r = dfvm_sf_default_nan() }
                } else {
                    if dfvm_sf_is_zero(a) == 1 {
                        mut r = sg << 63
                    } else {
                        mut xa = dfvm_sf_norm(a)
                        mut da = g_sf_exp
                        mut xb = dfvm_sf_norm(b)
                        mut da = da - g_sf_exp
                        // 62 bits of xa / xb, from 2^0 down to 2^-61
                        mut q = 0
                        mut i = 0
                        while i < 62 {
                            mut q = q << 1
                            if xa >= xb {
                                mut xa = xa - xb
                                mut q = q | 1
                            }
                            mut xa = xa << 1
                            mut i = i + 1
                        }
                        if xa != 0 { mut q = q | 1 }
                        mut r = dfvm_sf_pack(sg, da + 1024, q)
                    }
                }
            }
        }
    }
}

fn dfvm_fsqrt(a: i64) (r: i64)
{
    let x: i64 = 0
    let k: i64 = 0
    let rem: i64 = 0
    let root: i64 = 0
    let i: i64 = 0
    let pair: i64 = 0
    let trial: i64 = 0
    mut r = a
    if dfvm_sf_is_nan(a) == 1 {
        mut r = a | (1 << 51)
    } else {
        if dfvm_sf_is_zero(a) == 0 {
            if ((a >> 63) & 1) == 1 {
                mut r = dfvm_sf_default_nan()
            } else {
                if ((a >> 52) & 2047) != 2047 {
                    // a = x * 2^k with k even, x below 2^54
                    mut x = dfvm_sf_norm(a)
                    mut k = g_sf_exp - 1075
                    if (k & 1) != 0 {
                        mut x = x << 1
                        mut k = k - 1
                    }
                    // the root of x * 2^62, two bits of the radicand a step
                    mut i = 57
                    while i >= 0 {
                        mut pair = 0
                        if i >= 31 { mut pair = (x >> ((i - 31) * 2)) & 3 }
                        mut rem = (rem << 2) | pair
                        mut trial = (root << 2) | 1
                        if rem >= trial {
                            mut rem = rem - trial
                            mut root = (root << 1) | 1
                        } else {
                            mut root = root << 1
                        }
                        mut i = i - 1
                    }
                    if rem != 0 { mut root = root | 1 }
                    mut r = dfvm_sf_pack(0, 1054 + k / 2, root)
                }
            }
        }
    }
}

// The whole number of the double a toward zero; out of range the nearest
// whole number of 64 bits, 0 for a NaN (as on aarch64)
fn dfvm_f2i(a: i64) (r: i64)
{
    let e: i64 = 0
    let x: i64 = 0
    mut e = ((a >> 52) & 2047) - 1023
    mut r = 0
    if dfvm_sf_is_nan(a) == 0 {
        if e >= 63 {
            mut r = (1 << 63) - 1
            if ((a >> 63) & 1) == 1 { mut r = 1 << 63 }
        } else {
            if e >= 0 {
                mut x = (a & dfvm_sf_m52()) | (1 << 52)
                if e >= 52 {
                    mut r = x << (e - 52)
                } else {
                    mut r = x >> (52 - e)
                }
                if ((a >> 63) & 1) == 1 { mut r = 0 - r }
            }
        }
    }
}

// The double nearest to the whole number a
fn dfvm_i2f(a: i64) (r: i64)
{
    mut r = 0
    if a != 0 {
        if a == (1 << 63) {
            mut r = (1 << 63) | (1086 << 52)
        } else {
            if a < 0 {
                mut r = dfvm_sf_pack(1, 1085, 0 - a)
            } else {
                mut r = dfvm_sf_pack(0, 1085, a)
            }
        }
    }
}

// make_f64: the float of a literal as rt.make_f64 of machine code makes
// it, ip + fv / 10^fd with the float builtins
fn dfvm_make_float(ip: i64, fv: i64, fd: i64) (r: i64)
{
    let div_i: i64 = 0
    let j: i64 = 0
    mut div_i = 1
    mut j = 0
    while j < fd {
        mut div_i = div_i * 10
        mut j = j + 1
    }
    mut r = dfvm_i2f(ip)
    if fv > 0 {
        mut r = dfvm_fadd(r, dfvm_fdiv(dfvm_i2f(fv), dfvm_i2f(div_i)))
    }
}

fn dfvm_read_file(path: i64) (r: i64)
{
    let fp: i64 = 0
    let buf: i64 = 0
    let size: i64 = 0
    mut fp = fopen(path, "r")
    if fp == 0 {
        puts("dfvm: cannot open file")
        mut r = 0
    } else {
        mut buf = malloc(1048576)
        mut size = fread(buf, 1, 1048575, fp)
        fclose(fp)
        mut r = buf
    }
}

// Helper: print integer to stdout
fn dfvm_print_int(val: i64, nl: i64) (r: i64)
{
    let buf: i64 = 0
    let pos: i64 = 0
    let neg: i64 = 0
    let tmp: i64 = 0
    let len: i64 = 0
    let v: i64 = 0
    mut v = val
    mut buf = malloc(32)
    mut pos = 30
    mut neg = 0
    if nl == 1 {
        __byte_store(buf, 31, 10)
    }
    if v == 0 {
        __byte_store(buf, pos, 48)
    } else {
        // the digits of a negative number from its negative remainders,
        // so that -2^63 prints too
        if v < 0 { mut neg = 1 }
        while v != 0 {
            mut tmp = v % 10
            if tmp < 0 { mut tmp = 0 - tmp }
            __byte_store(buf, pos, tmp + 48)
            mut v = v / 10
            mut pos = pos - 1
        }
        // from the last character written
        if neg == 1 {
            __byte_store(buf, pos, 45)
        } else {
            mut pos = pos + 1
        }
    }
    if nl == 1 {
        mut len = 32 - pos
    } else {
        mut len = 31 - pos
    }
    mut r = sys_write(1, buf + pos, len)
    mut r = 0
}

fn dfvm_print_str(sptr: i64) (r: i64)
{
    let len: i64 = 0
    mut len = 0
    while __byte_load(sptr, len) != 0 {
        mut len = len + 1
    }
    __byte_store(sptr, len, 10)
    mut r = sys_write(1, sptr, len + 1)
    __byte_store(sptr, len, 0)
    mut r = 0
}

fn dfvm_print_str_noln(sptr: i64) (r: i64)
{
    let len: i64 = 0
    mut len = 0
    while __byte_load(sptr, len) != 0 {
        mut len = len + 1
    }
    mut r = sys_write(1, sptr, len)
    mut r = 0
}

// VM state helpers (use g_dfvm as struct pointer)
// +0=bc +8=pc +16=sp +24=csp +32=run +40=stk +48=loc +56=glo +64=cs

fn dfvm_push(val: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, val)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_pop() (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(sg + 16, sp - 1)
    mut r = __mem_load(stk + (sp - 1) * 8)
}

fn dfvm_push_sg(sg: i64, val: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, val)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_ru32() (r: i64)
{
    let bc: i64 = 0
    let pc: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    __mem_store(sg + 8, pc + 4)
    mut r = __byte_load(bc, pc)
    mut r = r | (__byte_load(bc, pc + 1) << 8)
    mut r = r | (__byte_load(bc, pc + 2) << 16)
    mut r = r | (__byte_load(bc, pc + 3) << 24)
}

fn dfvm_ri64() (r: i64)
{
    let bc: i64 = 0
    let pc: i64 = 0
    let v: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    __mem_store(sg + 8, pc + 8)
    mut v = __byte_load(bc, pc)
    mut v = v | (__byte_load(bc, pc + 1) << 8)
    mut v = v | (__byte_load(bc, pc + 2) << 16)
    mut v = v | (__byte_load(bc, pc + 3) << 24)
    mut v = v | (__byte_load(bc, pc + 4) << 32)
    mut v = v | (__byte_load(bc, pc + 5) << 40)
    mut v = v | (__byte_load(bc, pc + 6) << 48)
    mut v = v | (__byte_load(bc, pc + 7) << 56)
    mut r = v
}

// a / b without a sign, for b > 0 or b from 2^63 on.
fn dfvm_div_u(a: i64, b: i64) (r: i64)
{
    let low: i64 = 0
    mut low = 1 << 63
    if b < 0 {
        mut r = 0
        if (a ^ low) >= (b ^ low) { mut r = 1 }
    } else {
        // twice half the number, and the rest
        mut r = (((a >> 1) & 9223372036854775807) / b) << 1
        if ((a - r * b) ^ low) >= (b ^ low) { mut r = r + 1 }
    }
}

// Handle arithmetic opcodes (16-27)
fn dfvm_op_arith(op: i64) (r: i64)
{
    let b: i64 = 0
    let a: i64 = 0
    if op == 25 {
        mut b = dfvm_pop()
        mut r = dfvm_push(0 - b)
    } else {
        mut b = dfvm_pop()
        mut a = dfvm_pop()
        if op == 16 { mut r = dfvm_push(a + b) }
        if op == 17 { mut r = dfvm_push(a - b) }
        if op == 18 { mut r = dfvm_push(a * b) }
        if op == 19 { mut r = dfvm_push(a / b) }
        if op == 20 { mut r = dfvm_push(a % b) }
        if op == 26 { mut r = dfvm_push(dfvm_div_u(a, b)) }
        if op == 27 { mut r = dfvm_push(a - dfvm_div_u(a, b) * b) }
    }
    mut r = 0
}

// Handle comparison opcodes (32-37)
fn dfvm_op_cmp(op: i64) (r: i64)
{
    let b: i64 = 0
    let a: i64 = 0
    mut b = dfvm_pop()
    mut a = dfvm_pop()
    if op == 32 { if a == b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == 33 { if a != b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == 34 { if a < b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == 35 { if a <= b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == 36 { if a > b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    if op == 37 { if a >= b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    // the unsigned comparisons: with the sign bits flipped, the order of
    // the signed numbers is that of the unsigned ones
    if op >= 38 {
        mut a = a ^ (1 << 63)
        mut b = b ^ (1 << 63)
        if op == 38 { if a < b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
        if op == 39 { if a <= b { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) } }
    }
    mut r = 0
}

// Handle logic opcodes (48-54)
fn dfvm_op_logic(op: i64) (r: i64)
{
    let b: i64 = 0
    let a: i64 = 0
    if op == 51 {
        mut a = dfvm_pop()
        if a == 0 { mut r = dfvm_push(1) } else { mut r = dfvm_push(0) }
    } else {
        mut b = dfvm_pop()
        mut a = dfvm_pop()
        if op == 48 { mut r = dfvm_push(a & b) }
        if op == 49 { mut r = dfvm_push(a | b) }
        if op == 50 { mut r = dfvm_push(a ^ b) }
        if op == 52 { mut r = dfvm_push(a << b) }
        if op == 53 { mut r = dfvm_push(a >> b) }
        if op == 54 {
            mut b = b & 63
            mut a = a >> b
            if b > 0 { mut a = a & ((1 << (64 - b)) - 1) }
            mut r = dfvm_push(a)
        }
    }
    mut r = 0
}

// Handle memory opcodes (64-68)
// Inlined: does not call dfvm_ru16/dfvm_pop/dfvm_push to avoid param corruption
fn dfvm_op_mem(op: i64) (r: i64)
{
    if op == 64 { mut r = dfvm_mem_load_local() }
    if op == 65 { mut r = dfvm_mem_store_local() }
    if op == 66 { mut r = dfvm_mem_load_global() }
    if op == 67 { mut r = dfvm_mem_store_global() }
    if op == 68 { mut r = dfvm_mem_drop() }
    mut r = 0
}

fn dfvm_mem_load_local() (r: i64)
{
    let sg: i64 = 0
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let loc: i64 = 0
    let vv: i64 = 0
    let rv: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    mut stk = __mem_load(sg + 40)
    mut loc = __mem_load(sg + 48)
    mut vv = __byte_load(bc, pc) | (__byte_load(bc, pc + 1) << 8)
    __mem_store(sg + 8, pc + 2)
    mut rv = __mem_load(loc + vv * 8)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, rv)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_mem_store_local() (r: i64)
{
    let sg: i64 = 0
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let loc: i64 = 0
    let vv: i64 = 0
    let rv: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    mut stk = __mem_load(sg + 40)
    mut loc = __mem_load(sg + 48)
    mut vv = __byte_load(bc, pc) | (__byte_load(bc, pc + 1) << 8)
    __mem_store(sg + 8, pc + 2)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut rv = __mem_load(stk + sp * 8)
    __mem_store(loc + vv * 8, rv)
    mut r = 0
}

fn dfvm_mem_load_global() (r: i64)
{
    let sg: i64 = 0
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let glo: i64 = 0
    let vv: i64 = 0
    let rv: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    mut stk = __mem_load(sg + 40)
    mut glo = __mem_load(sg + 56)
    mut vv = __byte_load(bc, pc) | (__byte_load(bc, pc + 1) << 8)
    __mem_store(sg + 8, pc + 2)
    mut rv = __mem_load(glo + vv * 8)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, rv)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_mem_store_global() (r: i64)
{
    let sg: i64 = 0
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let glo: i64 = 0
    let vv: i64 = 0
    let rv: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    mut stk = __mem_load(sg + 40)
    mut glo = __mem_load(sg + 56)
    mut vv = __byte_load(bc, pc) | (__byte_load(bc, pc + 1) << 8)
    __mem_store(sg + 8, pc + 2)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut rv = __mem_load(stk + sp * 8)
    __mem_store(glo + vv * 8, rv)
    mut r = 0
}

fn dfvm_mem_drop() (r: i64)
{
    let sg: i64 = 0
    let sp: i64 = 0
    mut sg = g_dfvm
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut r = 0
}

// Handle branch opcodes (80-82)
fn dfvm_op_branch(op: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    if op == 80 {
        mut v = dfvm_ru32()
        __mem_store(sg + 8, v)
    } else {
        mut v = dfvm_ru32()
        mut a = dfvm_pop()
        if op == 81 {
            if a != 0 { __mem_store(sg + 8, v) }
        }
        if op == 82 {
            if a == 0 { __mem_store(sg + 8, v) }
        }
    }
    mut r = 0
}

// Handle call opcodes (84, 96, 97)
fn dfvm_coro_resume_first_a(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 40, __mem_load(fd + 88))
    __mem_store(sg + 16, 0)
    __mem_store(sg + 48, __mem_load(fd + 16))
    mut r = 0
}

fn dfvm_coro_resume_first_b(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 8, __mem_load(fd + 80))
    __mem_store(fd + 96, 1)
    mut r = 0
}

fn dfvm_coro_resume_first(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_resume_first_a(sg, fd)
    mut r = dfvm_coro_resume_first_b(sg, fd)
    mut r = 0
}

fn dfvm_coro_resume_next_a(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 40, __mem_load(fd + 88))
    __mem_store(sg + 16, __mem_load(fd + 8))
    __mem_store(sg + 48, __mem_load(fd + 16))
    mut r = 0
}

fn dfvm_coro_resume_next_b(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 8, __mem_load(fd + 0))
    mut r = 0
}

fn dfvm_coro_resume_next(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_resume_next_a(sg, fd)
    mut r = dfvm_coro_resume_next_b(sg, fd)
    mut r = 0
}

fn dfvm_coro_save_caller_a(sg: i64, fd: i64) (r: i64)
{
    __mem_store(fd + 24, __mem_load(sg + 8))
    __mem_store(fd + 32, __mem_load(sg + 16))
    __mem_store(fd + 40, __mem_load(sg + 48))
    mut r = 0
}

fn dfvm_coro_save_caller_b(sg: i64, fd: i64) (r: i64)
{
    __mem_store(fd + 72, __mem_load(sg + 40))
    __mem_store(fd + 64, __mem_load(sg + 88))
    __mem_store(sg + 88, fd)
    mut r = 0
}

fn dfvm_coro_save_caller(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_save_caller_a(sg, fd)
    mut r = dfvm_coro_save_caller_b(sg, fd)
    mut r = 0
}

fn dfvm_coro_do_resume(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_save_caller(sg, fd)
    if __mem_load(fd + 96) == 0 {
        mut r = dfvm_coro_resume_first(sg, fd)
    } else {
        mut r = dfvm_coro_resume_next(sg, fd)
    }
    mut r = 0
}

fn dfvm_coro_pop_fd(sg: i64) (r: i64)
{
    let stk2: i64 = 0
    let sp3: i64 = 0
    mut stk2 = __mem_load(sg + 40)
    mut sp3 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp3)
    mut r = __mem_load(stk2 + sp3 * 8)
}

fn dfvm_coro_resume_fn(sg: i64) (r: i64)
{
    let fd: i64 = 0
    mut fd = dfvm_coro_pop_fd(sg)
    if __mem_load(fd + 56) == 1 {
        mut r = dfvm_push_sg(sg, 0)
    } else {
        mut r = dfvm_coro_do_resume(sg, fd)
    }
    mut r = 0
}

fn dfvm_coro_create_fn(sg: i64, na: i64) (r: i64)
{
    let fd: i64 = 0
    let v: i64 = 0
    let fnoff: i64 = 0
    let ai: i64 = 0
    let loc: i64 = 0
    let ip: i64 = 0
    let stk2: i64 = 0
    let sp2: i64 = 0
    mut na = na - 1
    mut fd = malloc(128)
    mut ip = malloc(65536)
    mut loc = malloc(4096)
    __mem_store(fd + 72, __mem_load(sg + 40))
    __mem_store(fd + 16, loc)
    __mem_store(fd + 48, 0)
    __mem_store(fd + 56, 0)
    __mem_store(fd + 64, 0)
    __mem_store(fd + 88, ip)
    __mem_store(fd + 96, 0)
    mut stk2 = __mem_load(sg + 40)
    mut ai = na - 1
    while ai >= 0 {
        mut sp2 = __mem_load(sg + 16) - 1
        __mem_store(sg + 16, sp2)
        mut v = __mem_load(stk2 + sp2 * 8)
        __mem_store(loc + ai * 8, v)
        mut ai = ai - 1
    }
    mut sp2 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp2)
    mut fnoff = __mem_load(stk2 + sp2 * 8)
    __mem_store(fd + 80, fnoff)
    mut sp2 = __mem_load(sg + 16)
    __mem_store(stk2 + sp2 * 8, fd)
    __mem_store(sg + 16, sp2 + 1)
    mut r = 0
}

fn dfvm_coro_done_fn(sg: i64) (r: i64)
{
    let stk2: i64 = 0
    let sp4: i64 = 0
    let fd: i64 = 0
    mut stk2 = __mem_load(sg + 40)
    mut sp4 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp4)
    mut fd = __mem_load(stk2 + sp4 * 8)
    mut sp4 = __mem_load(sg + 16)
    __mem_store(stk2 + sp4 * 8, __mem_load(fd + 56))
    __mem_store(sg + 16, sp4 + 1)
    mut r = 0
}

fn dfvm_op_coro_builtin(bid: i64, na: i64) (r: i64)
{
    let sg: i64 = 0
    mut sg = g_dfvm
    if bid == 14 {
        mut r = dfvm_coro_create_fn(sg, na)
    } else {
        if bid == 15 {
            mut r = dfvm_coro_resume_fn(sg)
        } else {
            if bid == 16 {
                mut r = dfvm_coro_done_fn(sg)
            } else {
                __mem_store(sg + 16, __mem_load(sg + 16) - na)
                mut r = dfvm_push(0)
            }
        }
    }
    mut r = 0
}

fn dfvm_op_ret(sg: i64) (r: i64)
{
    let v: i64 = 0
    let cs: i64 = 0
    let csp: i64 = 0
    mut cs = __mem_load(sg + 64)
    mut v = dfvm_pop()
    mut csp = __mem_load(sg + 24)
    if csp > 0 {
        mut csp = csp - 1
        __mem_store(sg + 8, __mem_load(cs + csp * 24))
        __mem_store(sg + 16, __mem_load(cs + csp * 24 + 8))
        __mem_store(sg + 48, __mem_load(cs + csp * 24 + 16))
        __mem_store(sg + 24, csp)
        mut r = dfvm_push(v)
    } else {
        __mem_store(sg + 32, 0)
    }
    mut r = 0
}

fn dfvm_op_call_fn(sg: i64) (r: i64)
{
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let sp: i64 = 0
    let cs: i64 = 0
    let csp: i64 = 0
    let loc: i64 = 0
    let fnoff: i64 = 0
    let na: i64 = 0
    let ai: i64 = 0
    mut bc = __mem_load(sg)
    mut stk = __mem_load(sg + 40)
    mut cs = __mem_load(sg + 64)
    mut loc = __mem_load(sg + 48)
    mut fnoff = dfvm_ru32()
    mut na = __byte_load(bc, __mem_load(sg + 8))
    __mem_store(sg + 8, __mem_load(sg + 8) + 1)
    mut pc = __mem_load(sg + 8)
    mut sp = __mem_load(sg + 16)
    mut csp = __mem_load(sg + 24)
    __mem_store(cs + csp * 24, pc)
    __mem_store(cs + csp * 24 + 8, sp - na)
    __mem_store(cs + csp * 24 + 16, loc)
    __mem_store(sg + 24, csp + 1)
    mut loc = malloc(4096)
    __mem_store(sg + 48, loc)
    mut ai = 0
    while ai < na {
        __mem_store(loc + ai * 8, __mem_load(stk + (sp - na + ai) * 8))
        mut ai = ai + 1
    }
    __mem_store(sg + 16, sp - na)
    __mem_store(sg + 8, fnoff)
    mut r = 0
}

fn dfvm_op_call_by_ptr(sg: i64) (r: i64)
{
    let bc: i64 = 0
    let pc: i64 = 0
    let stk: i64 = 0
    let sp: i64 = 0
    let cs: i64 = 0
    let csp: i64 = 0
    let loc: i64 = 0
    let fnoff: i64 = 0
    let na: i64 = 0
    let ai: i64 = 0
    let nargs: i64 = 0
    mut bc = __mem_load(sg)
    mut stk = __mem_load(sg + 40)
    mut cs = __mem_load(sg + 64)
    mut loc = __mem_load(sg + 48)
    mut na = __byte_load(bc, __mem_load(sg + 8))
    __mem_store(sg + 8, __mem_load(sg + 8) + 1)
    mut sp = __mem_load(sg + 16)
    // First arg on stack is function bytecode offset (at sp - na)
    mut fnoff = __mem_load(stk + (sp - na) * 8)
    // nargs = na - 1 (exclude function offset)
    mut nargs = na - 1
    mut pc = __mem_load(sg + 8)
    mut csp = __mem_load(sg + 24)
    // Save return state
    __mem_store(cs + csp * 24, pc)
    __mem_store(cs + csp * 24 + 8, sp - na)
    __mem_store(cs + csp * 24 + 16, loc)
    __mem_store(sg + 24, csp + 1)
    mut loc = malloc(4096)
    __mem_store(sg + 48, loc)
    // Copy args (skip fn index, use args 1..na-1 as params 0..nargs-1)
    mut ai = 0
    while ai < nargs {
        __mem_store(loc + ai * 8, __mem_load(stk + (sp - na + 1 + ai) * 8))
        mut ai = ai + 1
    }
    __mem_store(sg + 16, sp - na)
    __mem_store(sg + 8, fnoff)
    mut r = 0
}

fn dfvm_op_builtin_print(sg: i64, bid: i64) (r: i64)
{
    let v: i64 = 0
    let sptr: i64 = 0
    mut v = dfvm_pop()
    if bid == 1 {
        mut r = dfvm_print_int(v, 1)
    } else {
        if bid == 2 {
            mut r = dfvm_print_int(v, 0)
        } else {
            if bid == 4 {
                mut sptr = __mem_load(sg + 72)
                if sptr > 0 { mut r = dfvm_print_str(sptr + v) }
            } else {
                if bid == 5 {
                    mut sptr = __mem_load(sg + 72)
                    if sptr > 0 { mut r = dfvm_print_str_noln(sptr + v) }
                } else {
                    if bid == 12 {
                        mut v = dfvm_f2i(v)
                        mut r = dfvm_print_int(v, 1)
                    }
                }
            }
        }
    }
    mut r = dfvm_push(0)
    mut r = 0
}

fn dfvm_op_builtin_float(sg: i64, bid: i64) (r: i64)
{
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let fd: i64 = 0
    let fv: i64 = 0
    let ip: i64 = 0
    if bid == 6 {
        mut b = dfvm_pop()
        mut a = dfvm_pop()
        mut v = dfvm_fadd(a, b)
    } else {
        if bid == 7 {
            mut b = dfvm_pop()
            mut a = dfvm_pop()
            mut v = dfvm_fsub(a, b)
        } else {
            if bid == 8 {
                mut b = dfvm_pop()
                mut a = dfvm_pop()
                mut v = dfvm_fmul(a, b)
            } else {
                if bid == 9 {
                    mut b = dfvm_pop()
                    mut a = dfvm_pop()
                    mut v = dfvm_fdiv(a, b)
                } else {
                    if bid == 10 {
                        mut a = dfvm_pop()
                        mut v = dfvm_f2i(a)
                    } else {
                        if bid == 11 {
                            mut a = dfvm_pop()
                            mut v = dfvm_i2f(a)
                        } else {
                            if bid == 13 {
                                mut fd = dfvm_pop()
                                mut fv = dfvm_pop()
                                mut ip = dfvm_pop()
                                mut v = dfvm_make_float(ip, fv, fd)
                            }
                        }
                    }
                }
            }
        }
    }
    mut r = dfvm_push(v)
    mut r = 0
}

fn dfvm_chan_create_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let cap: i64 = 0
    let fd: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut cap = __mem_load(stk + sp * 8)
    mut fd = g_dfvm_chan_pool + g_dfvm_chan_next
    mut g_dfvm_chan_next = g_dfvm_chan_next + 256
    __mem_store(fd + 0, cap)
    __mem_store(fd + 8, 0)
    __mem_store(fd + 16, 0)
    __mem_store(fd + 24, 0)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, fd)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_chan_send_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let val: i64 = 0
    let fd: i64 = 0
    let cnt: i64 = 0
    let cap: i64 = 0
    let head: i64 = 0
    let rv: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut val = __mem_load(stk + sp * 8)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut fd = __mem_load(stk + sp * 8)
    mut cnt = __mem_load(fd + 24)
    mut cap = __mem_load(fd + 0)
    mut rv = 0
    if cnt < cap {
        mut head = __mem_load(fd + 8)
        __mem_store(fd + 32 + head * 8, val)
        mut head = head + 1
        if head >= cap { mut head = 0 }
        __mem_store(fd + 8, head)
        __mem_store(fd + 24, cnt + 1)
        mut rv = 1
    } else {
        mut rv = 0
    }
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, rv)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_chan_recv_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let fd: i64 = 0
    let cnt: i64 = 0
    let cap: i64 = 0
    let tail: i64 = 0
    let rv: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut fd = __mem_load(stk + sp * 8)
    mut cnt = __mem_load(fd + 24)
    mut rv = 0
    if cnt > 0 {
        mut cap = __mem_load(fd + 0)
        mut tail = __mem_load(fd + 16)
        mut rv = __mem_load(fd + 32 + tail * 8)
        mut tail = tail + 1
        if tail >= cap { mut tail = 0 }
        __mem_store(fd + 16, tail)
        __mem_store(fd + 24, cnt - 1)
    } else {
        mut rv = 0
    }
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, rv)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_op_chan_builtin(bid: i64) (r: i64)
{
    let sg: i64 = 0
    mut sg = g_dfvm
    if bid == 17 {
        mut r = dfvm_chan_create_fn(sg)
    } else {
        if bid == 18 {
            mut r = dfvm_chan_send_fn(sg)
        } else {
            mut r = dfvm_chan_recv_fn(sg)
        }
    }
    mut r = 0
}

fn dfvm_coro_save_coro(sg: i64, fd: i64) (r: i64)
{
    __mem_store(fd + 0, __mem_load(sg + 8))
    __mem_store(fd + 8, __mem_load(sg + 16))
    __mem_store(fd + 16, __mem_load(sg + 48))
    mut r = 0
}

fn dfvm_coro_restore_pc_sp(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 8, __mem_load(fd + 24))
    __mem_store(sg + 16, __mem_load(fd + 32))
    __mem_store(sg + 48, __mem_load(fd + 40))
    mut r = 0
}

fn dfvm_coro_restore_stk_cs(sg: i64, fd: i64) (r: i64)
{
    __mem_store(sg + 40, __mem_load(fd + 72))
    __mem_store(sg + 88, __mem_load(fd + 64))
    mut r = 0
}

fn dfvm_coro_restore_caller(sg: i64, fd: i64) (r: i64)
{
    mut r = dfvm_coro_restore_pc_sp(sg, fd)
    mut r = dfvm_coro_restore_stk_cs(sg, fd)
    mut r = 0
}

fn dfvm_coro_save(sg: i64, fd: i64, val: i64) (r: i64)
{
    mut r = dfvm_coro_save_coro(sg, fd)
    mut r = dfvm_coro_restore_caller(sg, fd)
    mut r = dfvm_push_sg(sg, val)
    mut r = 0
}

fn dfvm_coro_pop_val(sg: i64) (r: i64)
{
    let stk2: i64 = 0
    let sp2: i64 = 0
    mut stk2 = __mem_load(sg + 40)
    mut sp2 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp2)
    mut r = __mem_load(stk2 + sp2 * 8)
}

fn dfvm_sched_create_fn(sg: i64) (r: i64)
{
    let fd: i64 = 0
    let stk: i64 = 0
    let sp: i64 = 0
    mut fd = g_dfvm_chan_pool + g_dfvm_chan_next
    mut g_dfvm_chan_next = g_dfvm_chan_next + 512
    __mem_store(fd + 0, 0)
    __mem_store(fd + 8, 0)
    __mem_store(fd + 16, 0)
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, fd)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_sched_spawn_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let c_ptr: i64 = 0
    let q: i64 = 0
    let slot: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut c_ptr = __mem_load(stk + sp * 8)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut q = __mem_load(stk + sp * 8)
    mut slot = __mem_load(q + 8)
    __mem_store(q + 24 + slot * 8, c_ptr)
    __mem_store(q + 8, slot + 1)
    __mem_store(q + 0, __mem_load(q + 0) + 1)
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, 0)
    __mem_store(sg + 16, sp + 1)
    mut r = 0
}

fn dfvm_sched_run_fn(sg: i64) (r: i64)
{
    let q: i64 = 0
    let count: i64 = 0
    let scan: i64 = 0
    let c_ptr: i64 = 0
    let done_val: i64 = 0
    let stk2: i64 = 0
    let sp2: i64 = 0
    mut sp2 = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp2)
    mut stk2 = __mem_load(sg + 40)
    mut q = __mem_load(stk2 + sp2 * 8)
    mut count = __mem_load(q + 0)
    while count > 0 {
        mut scan = __mem_load(q + 16)
        mut c_ptr = __mem_load(q + 24 + scan * 8)
        if c_ptr != 0 {
            mut sg = g_dfvm
            mut r = dfvm_push_sg(sg, c_ptr)
            mut r = dfvm_coro_resume_fn(sg)
            mut sg = g_dfvm
            mut c_ptr = __mem_load(q + 24 + scan * 8)
            mut r = dfvm_push_sg(sg, c_ptr)
            mut r = dfvm_coro_done_fn(sg)
            mut sg = g_dfvm
            mut stk2 = __mem_load(sg + 40)
            mut sp2 = __mem_load(sg + 16) - 1
            __mem_store(sg + 16, sp2)
            mut done_val = __mem_load(stk2 + sp2 * 8)
            if done_val == 1 {
                __mem_store(q + 24 + scan * 8, 0)
                mut count = count - 1
                __mem_store(q + 0, count)
            }
        }
        mut scan = scan + 1
        if scan >= 64 { mut scan = 0 }
        __mem_store(q + 16, scan)
        mut count = __mem_load(q + 0)
    }
    mut sg = g_dfvm
    mut r = dfvm_push_sg(sg, 0)
    mut r = 0
}

fn dfvm_chan_send_b_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let val: i64 = 0
    let fd: i64 = 0
    let cnt: i64 = 0
    let cap: i64 = 0
    let head: i64 = 0
    let fd_coro: i64 = 0
    let sent: i64 = 0
    mut sent = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut val = __mem_load(stk + sp * 8)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut fd = __mem_load(stk + sp * 8)
    mut cnt = __mem_load(fd + 24)
    mut cap = __mem_load(fd + 0)
    if cnt < cap {
        mut head = __mem_load(fd + 8)
        __mem_store(fd + 32 + head * 8, val)
        mut head = head + 1
        if head >= cap { mut head = 0 }
        __mem_store(fd + 8, head)
        __mem_store(fd + 24, cnt + 1)
        mut sent = 1
    }
    if sent == 1 {
        mut sp = __mem_load(sg + 16)
        __mem_store(stk + sp * 8, 1)
        __mem_store(sg + 16, sp + 1)
    } else {
        mut fd_coro = __mem_load(sg + 88)
        if fd_coro != 0 {
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, fd)
            __mem_store(sg + 16, sp + 1)
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, val)
            __mem_store(sg + 16, sp + 1)
            mut r = dfvm_coro_save(sg, fd_coro, 0)
        } else {
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, 0)
            __mem_store(sg + 16, sp + 1)
        }
    }
    mut r = 0
}

fn dfvm_chan_recv_b_fn(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    let fd: i64 = 0
    let cnt: i64 = 0
    let cap: i64 = 0
    let tail: i64 = 0
    let rv: i64 = 0
    let fd_coro: i64 = 0
    let got: i64 = 0
    mut got = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16) - 1
    __mem_store(sg + 16, sp)
    mut fd = __mem_load(stk + sp * 8)
    mut cnt = __mem_load(fd + 24)
    if cnt > 0 {
        mut cap = __mem_load(fd + 0)
        mut tail = __mem_load(fd + 16)
        mut rv = __mem_load(fd + 32 + tail * 8)
        mut tail = tail + 1
        if tail >= cap { mut tail = 0 }
        __mem_store(fd + 16, tail)
        __mem_store(fd + 24, cnt - 1)
        mut got = 1
    } else {
        mut rv = 0
    }
    if got == 1 {
        mut sp = __mem_load(sg + 16)
        __mem_store(stk + sp * 8, rv)
        __mem_store(sg + 16, sp + 1)
    } else {
        mut fd_coro = __mem_load(sg + 88)
        if fd_coro != 0 {
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, fd)
            __mem_store(sg + 16, sp + 1)
            mut r = dfvm_coro_save(sg, fd_coro, 0)
        } else {
            mut sp = __mem_load(sg + 16)
            __mem_store(stk + sp * 8, 0)
            __mem_store(sg + 16, sp + 1)
        }
    }
    mut r = 0
}

fn dfvm_op_sched_builtin(bid: i64, na: i64) (r: i64)
{
    let sg: i64 = 0
    mut sg = g_dfvm
    if bid == 20 { mut r = dfvm_sched_create_fn(sg) }
    if bid == 21 { mut r = dfvm_sched_spawn_fn(sg) }
    if bid == 22 { mut r = dfvm_sched_run_fn(sg) }
    if bid == 23 { mut r = dfvm_chan_send_b_fn(sg) }
    if bid == 24 { mut r = dfvm_chan_recv_b_fn(sg) }
    mut r = 0
}

fn dfvm_op_str_builtin(sg: i64, bid: i64) (r: i64)
{
    let str_table: i64 = 0
    let s1: i64 = 0
    let s2: i64 = 0
    let p1: i64 = 0
    let p2: i64 = 0
    let buf: i64 = 0
    let pos: i64 = 0
    let neg: i64 = 0
    let tmp: i64 = 0
    let v: i64 = 0
    let ch: i64 = 0
    let c1: i64 = 0
    let c2: i64 = 0
    let i: i64 = 0
    let result: i64 = 0
    let done: i64 = 0
    let len: i64 = 0
    mut str_table = __mem_load(sg + 72)
    if bid == 25 {
        mut v = dfvm_pop()
        mut buf = malloc(32)
        mut pos = 30
        mut neg = 0
        __byte_store(buf, 31, 0)
        if v == 0 {
            __byte_store(buf, pos, 48)
            mut pos = pos - 1
        } else {
            if v < 0 {
                mut neg = 1
                mut v = 0 - v
            }
            while v > 0 {
                mut tmp = v % 10
                __byte_store(buf, pos, tmp + 48)
                mut pos = pos - 1
                mut v = v / 10
            }
            if neg == 1 {
                __byte_store(buf, pos, 45)
                mut pos = pos - 1
            }
        }
        mut r = dfvm_push(dfvm_str_add(buf + pos + 1))
    }
    if bid == 26 {
        mut s2 = dfvm_pop()
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut p2 = str_table + s2
        mut buf = malloc(8192)
        mut pos = 0
        mut ch = __byte_load(p1, 0)
        while ch != 0 {
            __byte_store(buf, pos, ch)
            mut pos = pos + 1
            mut ch = __byte_load(p1, pos)
        }
        mut i = 0
        mut ch = __byte_load(p2, 0)
        while ch != 0 {
            __byte_store(buf, pos, ch)
            mut pos = pos + 1
            mut i = i + 1
            mut ch = __byte_load(p2, i)
        }
        __byte_store(buf, pos, 0)
        mut r = dfvm_push(dfvm_str_add(buf))
    }
    if bid == 27 {
        mut s2 = dfvm_pop()
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut p2 = str_table + s2
        mut result = 0
        mut done = 0
        mut i = 0
        while done == 0 {
            mut c1 = __byte_load(p1, i)
            mut c2 = __byte_load(p2, i)
            if c1 < c2 { mut result = 0 - 1; mut done = 1 }
            if c1 > c2 { mut result = 1; mut done = 1 }
            if c1 == c2 {
                if c1 == 0 { mut done = 1 }
            }
            mut i = i + 1
        }
        mut r = dfvm_push(result)
    }
    if bid == 28 {
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut len = 0
        mut ch = __byte_load(p1, len)
        while ch != 0 {
            mut len = len + 1
            mut ch = __byte_load(p1, len)
        }
        mut r = dfvm_push(len)
    }
    if bid == 29 {
        mut s2 = dfvm_pop()
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut p2 = str_table + s2
        mut result = 1
        mut done = 0
        mut i = 0
        // 0 is no string and the same as 0 only
        if s1 == 0 || s2 == 0 {
            if s1 != s2 { mut result = 0 }
            mut done = 1
        }
        while done == 0 {
            mut c1 = __byte_load(p1, i)
            mut c2 = __byte_load(p2, i)
            if c1 != c2 { mut result = 0; mut done = 1 }
            if c1 == 0 { mut done = 1 }
            mut i = i + 1
        }
        mut r = dfvm_push(result)
    }
    if bid == 30 {
        mut i = dfvm_pop()
        mut s1 = dfvm_pop()
        mut p1 = str_table + s1
        mut r = dfvm_push(__byte_load(p1, i))
    }
    mut r = 0
}

// The place of the float with the bits v among all floats, smallest first
// (0.0 and -0.0 have the same one).
fn dfvm_f_place(v: i64) (r: i64)
{
    mut r = v
    if v < 0 { mut r = (1 << 63) - v }
}

// flt, fle, fgt, fge and feq (151 to 155).
fn dfvm_op_fcmp(bid: i64) (r: i64)
{
    let a: i64 = 0
    let b: i64 = 0
    let top: i64 = 0
    let c: i64 = 0
    mut b = dfvm_f_place(dfvm_pop())
    mut a = dfvm_f_place(dfvm_pop())
    if bid == 151 && a < b { mut c = 1 }
    if bid == 152 && a <= b { mut c = 1 }
    if bid == 153 && a > b { mut c = 1 }
    if bid == 154 && a >= b { mut c = 1 }
    if bid == 155 && a == b { mut c = 1 }
    // beyond the places of the infinities: NaN
    mut top = 9218868437227405312
    if a > top || b > top || a < 0 - top || b < 0 - top { mut c = 0 }
    mut r = dfvm_push(c)
}

// The builtins from 145 on: a u64 to a float and back, the text of a
// float or a u64 (rt_num_text, copied from the runtime of machine code),
// made in g_dfvm_num.
let g_dfvm_num: i64 = 0

fn dfvm_op_num(bid: i64) (r: i64)
{
    let v: i64 = 0
    let kind: i64 = 0
    let buf: i64 = 0
    let n: i64 = 0
    if bid > 150 {
        if bid > 155 { mut r = dfvm_op_native_only() } else { mut r = dfvm_op_fcmp(bid) }
    } else {
    if bid == 147 { mut kind = dfvm_pop() }
    mut v = dfvm_pop()
    if bid == 145 {
        if v < 0 {
            mut v = dfvm_i2f(((v >> 1) & 9223372036854775807) | (v & 1))
            mut v = dfvm_fadd(v, v)
        } else {
            mut v = dfvm_i2f(v)
        }
    }
    if bid == 146 {
        // 2^63 is 0x43E0000000000000, infinity 0x7FF0000000000000
        if v >= 4890909195324358656 {
            if v < 4895412794951729152 {
                mut v = dfvm_f2i(v - (1 << 52)) << 1
            } else {
                if v > 9218868437227405312 { mut v = 0 } else { mut v = 0 - 1 }
            }
        } else {
            if v < 0 { mut v = 0 } else { mut v = dfvm_f2i(v) }
        }
    }
    if bid >= 147 {
        if bid > 147 { mut kind = bid - 148 }
        if g_dfvm_num == 0 { mut g_dfvm_num = malloc(1456) }
        mut buf = g_dfvm_num
        mut n = rt_num_text(buf, v, kind & 3)
        if kind >= 4 {
            __byte_store(buf, n, 10)
            mut n = n + 1
        }
        __byte_store(buf, n, 0)
        mut v = 0
        if bid == 147 {
            mut r = sys_write(1, buf, n)
        } else {
            mut v = dfvm_str_add(buf)
        }
    }
    mut r = dfvm_push(v)
    }
}

// >>> the text of numbers
// p = v, a number without a sign.
fn rt_num_set(p: i64, v: i64) (r: i64)
{
    __mem_store(p, 2)
    __mem_store(p + 8, v & 4294967295)
    __mem_store(p + 16, (v >> 32) & 4294967295)
    mut r = 0
}

// p = p * k, k below 2^31.
fn rt_num_mul(p: i64, k: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut n = __mem_load(p)
    mut i = 1
    while i <= n {
        mut c = c + __mem_load(p + i * 8) * k
        __mem_store(p + i * 8, c & 4294967295)
        mut c = c >> 32
        mut i = i + 1
    }
    if c != 0 {
        __mem_store(p + i * 8, c)
        __mem_store(p, n + 1)
    }
    mut r = 0
}

// p = p * 10^k
fn rt_num_pow10(p: i64, k: i64) (r: i64)
{
    while k >= 9 {
        mut r = rt_num_mul(p, 1000000000)
        mut k = k - 9
    }
    while k > 0 {
        mut r = rt_num_mul(p, 10)
        mut k = k - 1
    }
    mut r = 0
}

// p = p * 2^k
fn rt_num_shl(p: i64, k: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    mut w = k >> 5
    if w > 0 {
        mut n = __mem_load(p)
        mut i = n
        while i > 0 {
            __mem_store(p + (i + w) * 8, __mem_load(p + i * 8))
            mut i = i - 1
        }
        while i < w {
            mut i = i + 1
            __mem_store(p + i * 8, 0)
        }
        __mem_store(p, n + w)
    }
    if (k & 31) > 0 {
        mut w = k & 31
        if w > 30 {
            mut r = rt_num_mul(p, 2)
            mut w = w - 1
        }
        mut r = rt_num_mul(p, 1 << w)
    }
    mut r = 0
}

// a + m compared with b (m may be 0, for a alone): -1, 0 or 1.
fn rt_num_cmp(a: i64, m: i64, b: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    mut n = __mem_load(b)
    if __mem_load(a) > n { mut n = __mem_load(a) }
    if m != 0 {
        if __mem_load(m) > n { mut n = __mem_load(m) }
    }
    mut r = 0
    mut i = 1
    // from the lowest part up: the last difference decides, and c is
    // what the sum carries into the next part
    while i <= n {
        mut d = c
        if i <= __mem_load(a) { mut d = d + __mem_load(a + i * 8) }
        if m != 0 {
            if i <= __mem_load(m) { mut d = d + __mem_load(m + i * 8) }
        }
        mut c = d >> 32
        mut d = d & 4294967295
        if i <= __mem_load(b) { mut d = d - __mem_load(b + i * 8) }
        if d < 0 { mut r = 0 - 1 }
        if d > 0 { mut r = 1 }
        mut i = i + 1
    }
    if c > 0 { mut r = 1 }
}

// a = a - b, where b is not larger.
fn rt_num_sub(a: i64, b: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut n = __mem_load(a)
    mut i = 1
    while i <= n {
        mut c = c + __mem_load(a + i * 8)
        if i <= __mem_load(b) { mut c = c - __mem_load(b + i * 8) }
        __mem_store(a + i * 8, c & 4294967295)
        mut c = c >> 32
        mut i = i + 1
    }
    while n > 1 && __mem_load(a + n * 8) == 0 {
        mut n = n - 1
    }
    __mem_store(a, n)
    mut r = 0
}

// The digits of the number v without a sign, in decimal, at p.  Returns
// how many they are.
fn rt_num_whole(p: i64, v: i64) (r: i64)
{
    let n: i64 = 0
    let q: i64 = 0
    let i: i64 = 0
    // v / 10 without a sign is (v / 2) / 5
    mut n = 1
    mut q = ((v >> 1) & 9223372036854775807) / 5
    while q != 0 {
        mut n = n + 1
        mut q = q / 10
    }
    mut i = n
    while i > 0 {
        mut i = i - 1
        mut q = ((v >> 1) & 9223372036854775807) / 5
        __byte_store(p, i, 48 + v - q * 10)
        mut v = q
    }
    mut r = n
}

// The shortest digits of the float m * 2^e (m > 0) at p, where the next
// float below is half as far away as the one above when near is 1.  w is
// memory for the numbers.  Returns how many digits there are, and their
// exponent k in the first word of w: the float is 0.DIGITS * 10^k.
fn rt_num_digits(p: i64, w: i64, m: i64, e: i64, near: i64) (r: i64)
{
    let a: i64 = 0
    let s: i64 = 0
    let up: i64 = 0
    let dn: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    let d: i64 = 0
    let even: i64 = 0
    let lo: i64 = 0
    let hi: i64 = 0
    let b: i64 = 0
    mut a = w + 8
    mut s = w + 352
    mut up = w + 696
    mut dn = w + 1040
    // the float is a / s, and everything between a - dn and a + up (with
    // its ends when m is even) is read as this float
    mut r = rt_num_set(a, m)
    mut r = rt_num_set(s, 1)
    mut r = rt_num_set(up, 1)
    mut r = rt_num_set(dn, 1)
    if e >= 0 {
        mut r = rt_num_shl(a, e + 1 + near)
        mut r = rt_num_shl(s, 1 + near)
        mut r = rt_num_shl(up, e + near)
        mut r = rt_num_shl(dn, e)
    } else {
        mut r = rt_num_shl(a, 1 + near)
        mut r = rt_num_shl(s, 1 + near - e)
        mut r = rt_num_shl(up, near)
    }
    mut even = 1 - (m & 1)
    // the logarithm of the float, or one less: b bits are in m, and
    // 1233 / 4096 is a little less than the logarithm of 2
    mut b = 0
    mut k = m
    while k > 0 {
        mut b = b + 1
        mut k = k >> 1
    }
    mut k = ((e + b - 1) * 1233) >> 12
    if k >= 0 {
        mut r = rt_num_pow10(s, k)
    } else {
        mut r = rt_num_pow10(a, 0 - k)
        mut r = rt_num_pow10(up, 0 - k)
        mut r = rt_num_pow10(dn, 0 - k)
    }
    // the first digit has to stand right behind the point
    while rt_num_cmp(a, up, s) + even > 0 {
        mut r = rt_num_mul(s, 10)
        mut k = k + 1
    }
    mut n = 0
    mut lo = 0
    mut hi = 0
    while lo + hi == 0 {
        mut r = rt_num_mul(a, 10)
        mut r = rt_num_mul(up, 10)
        mut r = rt_num_mul(dn, 10)
        mut d = 0
        while rt_num_cmp(a, 0, s) >= 0 {
            mut r = rt_num_sub(a, s)
            mut d = d + 1
        }
        if rt_num_cmp(a, 0, dn) < even { mut lo = 1 }
        if rt_num_cmp(a, up, s) + even > 0 { mut hi = 1 }
        if hi == 1 {
            if lo == 1 {
                // both d and d + 1 will do: the nearer one, and the
                // even one of two that are as near
                if rt_num_cmp(a, a, s) + (d & 1) > 0 { mut d = d + 1 }
            } else {
                mut d = d + 1
            }
        }
        __byte_store(p, n, 48 + d)
        mut n = n + 1
    }
    __mem_store(w, k)
    mut r = n
}

// The text of v at buf: of the number without a sign (kind 0), of the f64
// with these bits (1), or of the f32 whose value this f64 has (2).
// Returns its length.  buf has 1456 bytes, of which the text needs 32 at
// most.
fn rt_num_text(buf: i64, v: i64, kind: i64) (r: i64)
{
    let p: i64 = 0
    let m: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let i: i64 = 0
    let low: i64 = 0
    let near: i64 = 0
    if kind == 0 {
        mut r = rt_num_whole(buf, v)
    } else {
        mut p = buf
        if v < 0 {
            __byte_store(p, 0, 45)
            mut p = p + 1
        }
        mut m = v & 4503599627370495
        mut e = (v >> 52) & 2047
        if e == 2047 {
            if m == 0 {
                // inf
                __byte_store(p, 0, 105)
                __byte_store(p, 1, 110)
                __byte_store(p, 2, 102)
            } else {
                // NaN, which has no sign
                mut p = buf
                __byte_store(p, 0, 78)
                __byte_store(p, 1, 97)
                __byte_store(p, 2, 78)
            }
            mut p = p + 3
        } else {
            if e == 0 {
                mut e = 1
            } else {
                mut m = m | 4503599627370496
            }
            mut e = e - 1075
            // the lowest exponent, and the bits of m in an f32
            mut low = 0 - 1074
            mut n = 52
            if kind == 2 {
                mut low = 0 - 149
                mut n = 23
            }
            if m == 0 {
                mut e = low
            }
            while e < low || m >= (1 << (n + 1)) {
                mut m = m >> 1
                mut e = e + 1
            }
            if m == (1 << n) && e > low { mut near = 1 }
            // the digits at t, 0.DIGITS * 10^k
            mut t = buf + 32
            if e <= 0 && e >= 0 - 52 && (m & ((1 << (0 - e)) - 1)) == 0 {
                // a whole number that fits: all its digits
                mut n = rt_num_whole(t, m >> (0 - e))
                mut k = n
                while n > 1 && __byte_load(t, n - 1) == 48 {
                    mut n = n - 1
                }
            } else {
                if m == 0 {
                    __byte_store(t, 0, 48)
                    mut n = 1
                    mut k = 1
                } else {
                    mut n = rt_num_digits(t, buf + 64, m, e, near)
                    mut k = __mem_load(buf + 64)
                }
            }
            if k > 0 - 5 && k <= 16 {
                // 0.000DIGITS, DIG.ITS or DIGITS000.0
                mut i = k
                if i <= 0 {
                    __byte_store(p, 0, 48)
                    __byte_store(p, 1, 46)
                    mut p = p + 2
                    while i < 0 {
                        __byte_store(p, 0, 48)
                        mut p = p + 1
                        mut i = i + 1
                    }
                    mut k = 0 - 1
                }
                mut i = 0
                while i < n || i < k {
                    if i == k {
                        __byte_store(p, 0, 46)
                        mut p = p + 1
                    }
                    if i < n {
                        __byte_store(p, 0, __byte_load(t, i))
                    } else {
                        __byte_store(p, 0, 48)
                    }
                    mut p = p + 1
                    mut i = i + 1
                }
                if k >= n {
                    __byte_store(p, 0, 46)
                    __byte_store(p, 1, 48)
                    mut p = p + 2
                }
            } else {
                // D.IGITSeK
                mut i = 0
                while i < n {
                    if i == 1 {
                        __byte_store(p, 0, 46)
                        mut p = p + 1
                    }
                    __byte_store(p, 0, __byte_load(t, i))
                    mut p = p + 1
                    mut i = i + 1
                }
                __byte_store(p, 0, 101)
                mut p = p + 1
                mut k = k - 1
                if k < 0 {
                    __byte_store(p, 0, 45)
                    mut p = p + 1
                    mut k = 0 - k
                }
                mut p = p + rt_num_whole(p, k)
            }
        }
        mut r = p - buf
    }
}
// <<< the text of numbers

fn dfvm_op_call_builtin(sg: i64) (r: i64)
{
    let bc: i64 = 0
    let bid: i64 = 0
    let na: i64 = 0
    mut bc = __mem_load(sg)
    mut bid = __byte_load(bc, __mem_load(sg + 8))
    __mem_store(sg + 8, __mem_load(sg + 8) + 1)
    mut na = __byte_load(bc, __mem_load(sg + 8))
    __mem_store(sg + 8, __mem_load(sg + 8) + 1)
    if bid >= 31 {
        // alloc and os_alloc give memory of the interpreter's block, and
        // release keeps it; f32_round and
        // fsqrt round the bits of a double as the machine does,
        // mem_load_f32, mem_store_f32 and mem_load_bf16 work in the
        // memory of alloc, bounds_fail stops as in machine code;
        // coro_self, coro_switch, the vector kernels and the rest work on
        // the machine: only machine code has them
        if bid == 31 || bid == 97 || bid == 158 || bid == 162 {
            mut r = dfvm_op_alloc()
        } else {
            if bid == 159 || bid == 37 || bid == 163 {
                // heap_free, release, os_release: the interpreter keeps
                // the memory
                mut r = dfvm_pop()
                mut r = dfvm_pop()
                mut r = dfvm_push(0)
            } else {
            if bid == 168 {
                // chan_free: so does it for a channel
                mut r = dfvm_pop()
                mut r = dfvm_push(0)
            } else {
            if bid >= 164 && bid <= 167 {
                mut r = dfvm_op_arena(bid)
            } else {
            if bid == 141 {
                mut r = dfvm_push(dfvm_f32_to_f64(dfvm_f64_to_f32(dfvm_pop())))
            } else {
                if bid == 142 {
                    mut r = dfvm_op_bounds_fail()
                } else {
                    if bid == 100 {
                        mut r = dfvm_push(dfvm_fsqrt(dfvm_pop()))
                    } else {
                        if bid >= 47 {
                            if bid <= 49 { mut r = dfvm_op_mem_float(bid) }
                        }
                        if bid < 47 { mut r = dfvm_op_native_only() }
                        if bid > 49 {
                            if bid >= 145 { mut r = dfvm_op_num(bid) } else { mut r = dfvm_op_native_only() }
                        }
                    }
                }
            }
            }
            }
            }
        }
        mut bid = 999
    }
    if bid == 999 {
        mut r = 0
    } else {
    if bid <= 5 {
        mut r = dfvm_op_builtin_print(sg, bid)
    } else {
        if bid == 12 {
            mut r = dfvm_op_builtin_print(sg, bid)
        } else {
            if bid >= 6 {
                if bid <= 13 {
                    mut r = dfvm_op_builtin_float(sg, bid)
                } else {
                    if bid <= 16 { mut r = dfvm_op_coro_builtin(bid, na) }
                    if bid >= 17 {
                        if bid <= 19 { mut r = dfvm_op_chan_builtin(bid) }
                        if bid >= 20 { mut r = dfvm_op_sched_builtin(bid, na) }
                        if bid >= 25 { mut r = dfvm_op_str_builtin(sg, bid) }
                    }
                }
            } else {
                __mem_store(sg + 16, __mem_load(sg + 16) - na)
                mut r = dfvm_push(0)
            }
        }
    }
    }
    mut r = 0
}

fn dfvm_op_call(op: i64) (r: i64)
{
    let sg: i64 = 0
    mut sg = g_dfvm
    if op == 84 {
        mut r = dfvm_op_ret(sg)
    } else {
        if op == 96 {
            mut r = dfvm_op_call_fn(sg)
        } else {
            if op == 97 {
                mut r = dfvm_op_call_builtin(sg)
            } else {
                if op == 98 {
                    mut r = dfvm_op_call_by_ptr(sg)
                }
            }
        }
    }
    mut r = 0
}

fn dfvm_op_coro(op: i64) (r: i64)
{
    let fd: i64 = 0
    let v: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut fd = __mem_load(sg + 88)
    mut v = dfvm_coro_pop_val(sg)
    if op == 145 {
        __mem_store(fd + 56, 1)
    }
    mut r = dfvm_coro_save(sg, fd, v)
    mut r = 0
}

fn dfvm_run_init(bc: i64, stk: i64, loc: i64, glo: i64, cs: i64) (r: i64)
{
    mut g_dfvm_fn_map = 0
    mut g_dfvm = malloc(96)
    let str_off: i64 = 0
    mut str_off = __mem_load(bc + 16)
    __mem_store(g_dfvm, bc + 32)
    __mem_store(g_dfvm + 8, 0)
    __mem_store(g_dfvm + 16, 0)
    __mem_store(g_dfvm + 24, 0)
    __mem_store(g_dfvm + 32, 1)
    __mem_store(g_dfvm + 40, stk)
    __mem_store(g_dfvm + 48, loc)
    __mem_store(g_dfvm + 56, glo)
    __mem_store(g_dfvm + 64, cs)
    if str_off > 32 {
        let ft_off_2: i64 = 0
        let str_size: i64 = 0
        let new_buf: i64 = 0
        let si: i64 = 0
        mut ft_off_2 = __mem_load(bc + 24)
        mut str_size = ft_off_2 - str_off
        if str_size < 0 { mut str_size = 0 }
        mut new_buf = malloc(1048576)
        mut si = 0
        while si < str_size {
            __byte_store(new_buf, si, __byte_load(bc + str_off, si))
            mut si = si + 1
        }
        __mem_store(g_dfvm + 72, new_buf)
        mut g_dfvm_str_buf = new_buf
        mut g_dfvm_str_buf_pos = str_size
    } else {
        __mem_store(g_dfvm + 72, 0)
        mut g_dfvm_str_buf = malloc(1048576)
        mut g_dfvm_str_buf_pos = 0
    }
    let ft_off: i64 = 0
    mut ft_off = __mem_load(bc + 24)
    if ft_off > 32 {
        __mem_store(g_dfvm + 80, bc + ft_off)
    } else {
        __mem_store(g_dfvm + 80, 0)
    }
    __mem_store(g_dfvm + 88, 0)
    mut g_dfvm_chan_pool = malloc(65536)
    mut g_dfvm_chan_next = 0
    mut r = 0
}

// SYSCALL_RAW calls the kernel of the host, and the builtins from 31 on
// (but alloc, f32_round and bounds_fail) work on the machine, its stack
// and its threads: the interpreter does not run them, such a program is
// assembled into an object file and linked.
fn dfvm_op_native_only() (r: i64)
{
    mut r = compile_error("the interpreter does not run system calls and the builtins of the machine; assemble the program to an object file", 0)
    __mem_store(g_dfvm + 32, 0)
    mut r = 0
}

// LOAD_PTR and STORE_PTR in the interpreter.  They work in memory that
// alloc handed out (one block of g_dfvm_heap_cap bytes, taken when the
// program first asks); any other address, such as a string, which the
// interpreter keeps as an offset into its own buffer, stops the program.
// A float in a slot is the bits of a double, as in machine code (float
// literals are written so): f32.load and bf16.load widen the float in
// memory exactly, f32.store and bf16.store round to nearest even, bit for
// bit as the machine does.
fn dfvm_mem_size(ty: i64) (r: i64)
{
    mut r = 0
    if ty == 0 { mut r = 8 }
    if ty == 4 { mut r = 4 }
    if ty == 8 { mut r = 4 }
    if ty == 11 { mut r = 4 }
    if ty == 5 { mut r = 2 }
    if ty == 9 { mut r = 2 }
    if ty == 12 { mut r = 2 }
    if ty == 6 { mut r = 1 }
    if ty == 10 { mut r = 1 }
}

// the N bytes at a, the lowest first
fn dfvm_mem_bytes(a: i64, n: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    mut k = n - 1
    while k >= 0 {
        mut r = (r << 8) | __byte_load(a, k)
        mut k = k - 1
    }
}

fn dfvm_mem_put(a: i64, n: i64, v: i64) (r: i64)
{
    let k: i64 = 0
    mut k = 0
    while k < n {
        __byte_store(a, k, (v >> (k * 8)) & 255)
        mut k = k + 1
    }
    mut r = 0
}

// The bits of a float of 4 bytes as the bits of the same double (exact;
// a NaN stays a NaN with its sign, a quiet one)
fn dfvm_f32_to_f64(b: i64) (r: i64)
{
    let sg: i64 = 0
    let e: i64 = 0
    let m: i64 = 0
    let p: i64 = 0
    mut sg = ((b >> 31) & 1) << 63
    mut e = (b >> 23) & 255
    mut m = b & 8388607
    mut r = sg
    if e == 255 {
        mut r = sg | (2047 << 52) | (m << 29)
        if m != 0 { mut r = r | (1 << 51) }
    } else {
        if e == 0 {
            if m != 0 {
                // below the smallest normal float: m * 2^-149
                mut p = 22
                while ((m >> p) & 1) == 0 { mut p = p - 1 }
                mut r = sg | ((p - 149 + 1023) << 52) | ((m << (52 - p)) & ((1 << 52) - 1))
            }
        } else {
            mut r = sg | ((e - 127 + 1023) << 52) | (m << 29)
        }
    }
}

// The bits of a double as the bits of the nearest float of 4 bytes (to
// even when it lies halfway), as f32.store and f32_round in machine code
fn dfvm_f64_to_f32(v: i64) (r: i64)
{
    let sg: i64 = 0
    let e: i64 = 0
    let m: i64 = 0
    let rem: i64 = 0
    let half: i64 = 0
    let sh: i64 = 0
    mut sg = ((v >> 63) & 1) << 31
    mut e = (v >> 52) & 2047
    mut m = v & ((1 << 52) - 1)
    mut r = sg
    if e == 2047 {
        mut r = sg | 2139095040
        if m != 0 { mut r = r | 4194304 | (m >> 29) }
    } else {
        if e > 0 {
            mut e = e - 1023
            if e > 127 {
                mut r = sg | 2139095040
            } else {
                if e >= 0 - 126 {
                    mut r = ((e + 127) << 23) | (m >> 29)
                    mut rem = m & 536870911
                    if rem > 268435456 { mut r = r + 1 }
                    if rem == 268435456 { mut r = r + (r & 1) }
                    mut r = sg | r
                } else {
                    // a float below the smallest normal one: (2^52 + m)
                    // in units of 2^-149
                    mut sh = 0 - (e + 97)
                    if sh < 54 {
                        mut m = m | (1 << 52)
                        mut r = m >> sh
                        mut rem = m & ((1 << sh) - 1)
                        mut half = 1 << (sh - 1)
                        if rem > half { mut r = r + 1 }
                        if rem == half { mut r = r + (r & 1) }
                        mut r = sg | r
                    }
                }
            }
        }
    }
}

// The bits of a double as a bfloat16: the nearest float of 4 bytes, and
// its upper half to nearest even (a NaN stays a quiet NaN)
fn dfvm_f64_to_bf16(v: i64) (r: i64)
{
    let b: i64 = 0
    mut b = dfvm_f64_to_f32(v)
    mut r = b >> 16
    if (b & 2147483647) > 2139095040 {
        mut r = r | 64
    } else {
        if (b & 65535) > 32768 { mut r = r + 1 }
        if (b & 65535) == 32768 { mut r = r + (r & 1) }
    }
}

// 1 when the N bytes at a lie in memory that alloc handed out; else
// says so and stops the program
fn dfvm_mem_ok(a: i64, n: i64) (r: i64)
{
    mut r = 0
    if g_dfvm_heap != 0 {
        if a >= g_dfvm_heap {
            if a + n <= g_dfvm_heap + g_dfvm_heap_used { mut r = 1 }
        }
    }
    if r == 0 {
        mut r = compile_error("the interpreter loads and stores only in memory that alloc gave; assemble the program to an object file", 0)
        __mem_store(g_dfvm + 32, 0)
        mut r = 0
    }
}

fn dfvm_op_load_store(op: i64) (r: i64)
{
    let ty: i64 = 0
    let off: i64 = 0
    let a: i64 = 0
    let v: i64 = 0
    let n: i64 = 0
    mut ty = __byte_load(__mem_load(g_dfvm), __mem_load(g_dfvm + 8))
    __mem_store(g_dfvm + 8, __mem_load(g_dfvm + 8) + 1)
    mut off = (dfvm_ru32() << 32) >> 32
    if op == 71 { mut v = dfvm_pop() }
    mut a = dfvm_pop() + off
    mut n = dfvm_mem_size(ty)
    if n == 0 {
        mut r = compile_error("a load or store of an unknown type in the bytecode", 0)
        __mem_store(g_dfvm + 32, 0)
    } else {
        if dfvm_mem_ok(a, n) == 1 {
            if op == 70 {
                mut v = dfvm_mem_bytes(a, n)
                if ty == 4 { mut v = (v << 32) >> 32 }
                if ty == 5 { mut v = (v << 48) >> 48 }
                if ty == 6 { mut v = (v << 56) >> 56 }
                if ty == 11 { mut v = dfvm_f32_to_f64(v) }
                if ty == 12 { mut v = dfvm_f32_to_f64(v << 16) }
                mut r = dfvm_push(v)
            } else {
                if ty == 11 { mut v = dfvm_f64_to_f32(v) }
                if ty == 12 { mut v = dfvm_f64_to_bf16(v) }
                mut r = dfvm_mem_put(a, n, v)
            }
        }
    }
    mut r = 0
}

// mem_load_f32 A, mem_store_f32 A V and mem_load_bf16 A in the memory
// that alloc gave, as f32.load, f32.store and bf16.load
fn dfvm_op_mem_float(bid: i64) (r: i64)
{
    let a: i64 = 0
    let v: i64 = 0
    if bid == 48 { mut v = dfvm_pop() }
    mut a = dfvm_pop()
    if bid == 49 {
        if dfvm_mem_ok(a, 2) == 1 { mut v = dfvm_f32_to_f64(dfvm_mem_bytes(a, 2) << 16) }
    } else {
        if dfvm_mem_ok(a, 4) == 1 {
            if bid == 47 {
                mut v = dfvm_f32_to_f64(dfvm_mem_bytes(a, 4))
            } else {
                mut r = dfvm_mem_put(a, 4, dfvm_f64_to_f32(v))
                mut v = 0
            }
        }
    }
    mut r = dfvm_push(v)
}

// alloc N: N bytes, zero, from the block of the interpreter (8-byte steps)
fn dfvm_op_alloc() (r: i64)
{
    let n: i64 = 0
    mut n = dfvm_pop()
    if g_dfvm_heap == 0 {
        mut g_dfvm_heap = malloc(g_dfvm_heap_cap)
        mut g_dfvm_heap_used = 0
    }
    mut n = (n + 7) & (0 - 8)
    if n < 0 { mut n = g_dfvm_heap_cap + 1 }
    if g_dfvm_heap_used + n > g_dfvm_heap_cap {
        mut r = compile_error("the interpreter has 64 MiB for alloc; assemble the program to an object file", 0)
        __mem_store(g_dfvm + 32, 0)
        mut r = dfvm_push(0)
    } else {
        mut r = dfvm_push(g_dfvm_heap + g_dfvm_heap_used)
        mut g_dfvm_heap_used = g_dfvm_heap_used + n
    }
    mut r = 0
}

// The arenas of region blocks (builtins 164 to 167) in the interpreter:
// a piece of an arena is memory of alloc, which the interpreter keeps,
// and a string stays where it is.
fn dfvm_op_arena(bid: i64) (r: i64)
{
    let n: i64 = 0
    let e: i64 = 0
    if bid == 164 {
        mut r = dfvm_push(16)
        mut r = dfvm_op_alloc()
    }
    if bid == 165 {
        mut n = dfvm_pop()
        mut e = dfvm_pop()
        mut r = dfvm_push(n)
        mut r = dfvm_op_alloc()
    }
    if bid == 166 {
        mut e = dfvm_pop()
        mut r = dfvm_push(0)
    }
    if bid == 167 {
        mut e = dfvm_pop()
    }
    mut r = 0
}

// bounds_fail FILE LINE I N: the line of the machine code (dfvm_rt.al,
// rt.bounds_fail) on the standard error, then exit with status 101
fn dfvm_op_bounds_fail() (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let line: i64 = 0
    let file: i64 = 0
    let kind: i64 = 0
    mut n = dfvm_pop()
    mut i = dfvm_pop()
    mut line = dfvm_pop()
    mut file = dfvm_pop()
    mut kind = line >> 32
    if __mem_load(g_dfvm + 72) > 0 { mut r = err_puts(__mem_load(g_dfvm + 72) + file) }
    mut r = err_puts(":")
    mut r = err_num(line & 4294967295)
    mut r = err_puts(": ")
    if kind == 5 {
        if i == 1 { mut r = err_puts("requires") }
        if i == 2 { mut r = err_puts("ensures") }
        if i == 3 { mut r = err_puts("invariant") }
        if i == 4 { mut r = err_puts("assert") }
        mut r = err_puts(" does not hold")
    } else {
    if kind == 4 {
        mut r = err_puts("no memory for ")
        mut r = err_num(i)
        mut r = err_puts(" elements of ")
        mut r = err_num(n)
        mut r = err_puts(" bytes")
    } else {
    if kind == 3 {
        mut r = err_puts("division by zero")
    } else {
    if kind == 2 {
        mut r = err_puts("range starts at ")
        mut r = err_num(i)
        mut r = err_puts(" but ends at ")
        mut r = err_num(n)
    } else {
        if kind == 1 {
            mut r = err_puts("range end ")
        } else {
            mut r = err_puts("index ")
        }
        mut r = err_num(i)
        mut r = err_puts(" out of range for length ")
        mut r = err_num(n)
    }
    }
    }
    }
    mut r = err_newline()
    mut r = sys_exit(101)
}

// ret2: the second word waits for push_ret2, the first is returned as by ret
fn dfvm_op_ret2() (r: i64)
{
    mut g_dfvm_ret2_val = dfvm_pop()
    mut r = dfvm_op_ret(g_dfvm)
}

// retn N: the words 2 to N wait for push_retn K (word K in place K of
// g_dfvm_retn), the first is returned as by ret.
let g_dfvm_retn: i64 = 0

fn dfvm_op_retn() (r: i64)
{
    let n: i64 = 0
    let k: i64 = 0
    if g_dfvm_retn == 0 { mut g_dfvm_retn = malloc(80) }
    mut n = __byte_load(__mem_load(g_dfvm), __mem_load(g_dfvm + 8))
    __mem_store(g_dfvm + 8, __mem_load(g_dfvm + 8) + 1)
    mut k = n
    while k >= 2 {
        __mem_store(g_dfvm_retn + k * 8, dfvm_pop())
        mut k = k - 1
    }
    mut g_dfvm_ret2_val = __mem_load(g_dfvm_retn + 16)
    mut r = dfvm_op_ret(g_dfvm)
}

fn dfvm_op_push_retn() (r: i64)
{
    let k: i64 = 0
    if g_dfvm_retn == 0 { mut g_dfvm_retn = malloc(80) }
    mut k = __byte_load(__mem_load(g_dfvm), __mem_load(g_dfvm + 8))
    __mem_store(g_dfvm + 8, __mem_load(g_dfvm + 8) + 1)
    mut r = dfvm_push(__mem_load(g_dfvm_retn + (k & 15) * 8))
}

fn dfvm_run(bc: i64, stk: i64, loc: i64, glo: i64, cs: i64) (r: i64)
{
    mut r = dfvm_run_init(bc, stk, loc, glo, cs)
    let op: i64 = 0
    while __mem_load(g_dfvm + 32) == 1 {
        mut op = __byte_load(__mem_load(g_dfvm), __mem_load(g_dfvm + 8))
        __mem_store(g_dfvm + 8, __mem_load(g_dfvm + 8) + 1)
        if op == 1 {
            mut r = dfvm_push(dfvm_ri64())
        }
        if op == 3 {
            mut r = dfvm_push(dfvm_ru32())
        }
        if op == 4 {
            mut r = dfvm_push(0)
        }
        if op >= 16 {
            if op <= 27 { mut r = dfvm_op_arith(op) }
        }
        if op >= 32 {
            if op <= 39 { mut r = dfvm_op_cmp(op) }
        }
        if op >= 48 {
            if op <= 54 { mut r = dfvm_op_logic(op) }
        }
        if op >= 64 {
            if op <= 68 { mut r = dfvm_op_mem(op) }
        }
        if op >= 80 {
            if op <= 82 { mut r = dfvm_op_branch(op) }
        }
        if op == 84 { mut r = dfvm_op_call(op) }
        if op == 96 { mut r = dfvm_op_call(op) }
        if op == 97 { mut r = dfvm_op_call(op) }
        if op == 98 { mut r = dfvm_op_call(op) }
        if op == 70 { mut r = dfvm_op_load_store(op) }
        if op == 71 { mut r = dfvm_op_load_store(op) }
        if op == 99 { mut r = dfvm_op_native_only() }
        if op == 85 { mut r = dfvm_op_ret2() }
        if op == 86 { mut r = dfvm_push(g_dfvm_ret2_val) }
        if op == 87 { mut r = dfvm_op_retn() }
        if op == 88 { mut r = dfvm_op_push_retn() }
        if op == 144 { mut r = dfvm_op_coro(op) }
        if op == 145 { mut r = dfvm_op_coro(op) }
        if op == 255 { __mem_store(g_dfvm + 32, 0) }
    }
    mut r = 0
}

fn dfvm_run_file(path: i64) (r: i64)
{
    let bc: i64 = 0
    let stk: i64 = 0
    let loc: i64 = 0
    let glo: i64 = 0
    let cs: i64 = 0
    mut bc = dfvm_read_file(path)
    if bc == 0 {
        mut r = 1
    } else {
        mut stk = malloc(65536)
        mut loc = malloc(65536)
        mut glo = malloc(65536)
        mut cs = malloc(65536)
        mut r = dfvm_run(bc, stk, loc, glo, cs)
    }
    mut r = 0
}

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
    if c == 34 || c == 92 {
        mut r = eg_ch(92)
        mut r = eg_ch(c)
    } else {
        if c < 32 {
            mut r = eg_ch(92)
            mut r = eg_ch(117)
            mut r = eg_ch(48)
            mut r = eg_ch(48)
            mut r = eg_hex(c >> 4)
            mut r = eg_hex(c & 15)
        } else {
            mut r = eg_ch(c)
        }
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
        mut r = eg_ch(34)
        while __byte_load(s, i) != 0 {
            mut r = eg_jch(__byte_load(s, i))
            mut i = i + 1
        }
        mut r = eg_ch(34)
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
        mut r = eg_ch(45)
        mut r = eg_negd(v)
    } else {
        mut r = eg_negd(0 - v)
    }
    mut r = 0
}

// ,"name": inside an object
fn eg_field(name: string) (r: i64)
{
    mut r = eg_ch(44)
    mut r = eg_str(name)
    mut r = eg_ch(58)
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
    if g_eg_first == 0 { mut r = eg_ch(44) }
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
    } else {
        if g_eg_tlen == 60 {
            // an ellipsis
            mut r = eg_ch(226)
            mut r = eg_ch(128)
            mut r = eg_ch(166)
        }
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
        mut r = eg_tch(45)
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
        if op == 15677 { mut w = "==" }
        if op == 8645 { mut w = "!=" }
        if op == 15485 { mut w = "<=" }
        if op == 15997 { mut w = ">=" }
        if op == 11822 { mut w = ".." }
        if op == 31870 { mut w = "||" }
        if op == 9798 { mut w = "&&" }
        if op == 15854 { mut w = ">>" }
        if op == 15420 { mut w = "<<" }
        if op == 31862 { mut w = "|>" }
        mut r = eg_ts(w)
    }
    mut r = 0
}

// An operand of a binary operation, in parentheses when it is one itself.
fn eg_tsub(nd: i64) (r: i64)
{
    if __mem_load(g_ast_kind + nd * 8) == 5 {
        mut r = eg_tch(40)
        mut r = eg_tx(nd)
        mut r = eg_tch(41)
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
        if __mem_load(g_ast_kind + l * 8) == 20 {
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
        if k == 1 {
            if a == 1 {
                if v == 1 { mut r = eg_ts("true") } else { mut r = eg_ts("false") }
            } else {
                mut r = eg_tnum(v)
            }
        }
        if k == 2 {
            mut r = eg_tch(34)
            while __byte_load(v, i) != 0 && i < 24 {
                mut r = eg_tch(__byte_load(v, i))
                mut i = i + 1
            }
            if __byte_load(v, i) != 0 { mut r = eg_ts("...") }
            mut r = eg_tch(34)
        }
        if k == 3 { mut r = eg_ts(v) }
        if k == 4 {
            mut r = eg_ts(v)
            mut r = eg_tch(40)
            mut r = eg_targs(a)
            mut r = eg_tch(41)
        }
        if k == 5 {
            mut r = eg_tsub(a)
            mut r = eg_tch(32)
            mut r = eg_top(v)
            mut r = eg_tch(32)
            mut r = eg_tsub(b)
        }
        if k == 6 {
            mut r = eg_top(v)
            mut r = eg_tsub(a)
        }
        if k == 7 {
            mut r = eg_tx(a)
            mut r = eg_tch(46)
            mut r = eg_ts(v)
        }
        if k == 8 {
            mut r = eg_tx(a)
            mut r = eg_tch(91)
            mut r = eg_tx(b)
            mut r = eg_tch(93)
        }
        if k == 26 { mut r = eg_ts("(float)") }
        if k == 27 { mut r = eg_ts("|...| ...") }
        if k == 29 {
            mut r = eg_ts("make(")
            mut r = eg_tx(a)
            mut r = eg_tch(41)
        }
        if k == 44 { mut r = eg_ts("[...]") }
        if k == 30 { mut r = eg_ts("view(...)") }
        if k == 34 || k == 35 {
            if k == 34 { mut r = eg_tch(42) } else { mut r = eg_tch(38) }
            mut r = eg_tsub(a)
        }
        if k == 36 || k == 38 {
            if k == 36 { mut r = eg_ts("make(") } else { mut r = eg_ts("__size_of(") }
            mut r = eg_ts(ty_name(v))
            mut r = eg_tch(41)
        }
        if k == 37 {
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
        if k == 40 { mut r = eg_tx(a) }
        if k == 43 {
            mut r = eg_tx(a)
            mut r = eg_tch(63)
        }
        if k == 31 {
            mut r = eg_tx(a)
            mut r = eg_tch(91)
            mut r = eg_tx(b)
            mut r = eg_ts("..")
            mut r = eg_tx(__mem_load(g_ast_c + nd * 8))
            mut r = eg_tch(93)
        }
    }
    mut r = 0
}

// The expression nd as a JSON string.
fn eg_text(nd: i64) (r: i64)
{
    mut g_eg_tlen = 0
    mut r = eg_ch(34)
    mut r = eg_tx(nd)
    mut r = eg_ch(34)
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
        if __mem_load(g_ast_kind + l * 8) == 20 {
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
        if __mem_load(g_ast_kind + nd * 8) == 24 { mut kind = 1 }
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
    if __byte_load(name, 0) == 95 && __byte_load(name, 1) == 95 {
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
    if id == 17 { mut r = 1 }
    if id == 18 || id == 23 { mut r = 2 }
    if id == 19 || id == 24 || id == 96 { mut r = 3 }
    if id == 94 { mut r = 4 }
    if id == 14 { mut r = 5 }
    if id == 21 { mut r = 6 }
    if id == 22 { mut r = 7 }
    if id == 15 { mut r = 8 }
    if id == 34 { mut r = 9 }
    if id == 86 { mut r = 10 }
    if id == 91 { mut r = 11 }
    if id == 87 { mut r = 12 }
    if id == 88 { mut r = 13 }
    if id == 143 { mut r = 14 }
    if id >= 50 && id <= 53 { mut r = 14 }
    if id == 74 { mut r = 14 }
    if id >= 61 && id <= 65 { mut r = 14 }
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
        if k == 3 { mut r = eg_key_of(2, 0, 0) }
        if k == 5 {
            if __mem_load(g_ast_val + a * 8) == 43 {
                mut x = __mem_load(g_ast_a + a * 8)
                mut y = __mem_load(g_ast_b + a * 8)
                if __mem_load(g_ast_kind + y * 8) == 1 {
                    mut r = eg_key_of(2, __mem_load(g_ast_val + y * 8), 0)
                } else {
                    if __mem_load(g_ast_kind + x * 8) == 1 {
                        mut r = eg_key_of(2, __mem_load(g_ast_val + x * 8), 0)
                    }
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
        if __mem_load(g_ast_kind + s * 8) == 20 {
            mut one = __mem_load(g_ast_a + s * 8)
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut one = s
            mut s = 0
        }
        if one > 0 && g_eg_dtop < 65536 {
            mut k = __mem_load(g_ast_kind + one * 8)
            if k == 10 {
                if __mem_load(g_ast_b + one * 8) != 0 {
                    if my_str_eq(__mem_load(g_ast_val + one * 8), v) == 1 {
                        __mem_store(g_eg_dbuf + g_eg_dtop * 8, __mem_load(g_ast_b + one * 8))
                        mut g_eg_dtop = g_eg_dtop + 1
                        mut r = r + 1
                    }
                }
            }
            if k == 9 {
                mut t = __mem_load(g_ast_a + one * 8)
                if __mem_load(g_ast_kind + t * 8) == 3 {
                    if my_str_eq(__mem_load(g_ast_val + t * 8), v) == 1 {
                        __mem_store(g_eg_dbuf + g_eg_dtop * 8, __mem_load(g_ast_b + one * 8))
                        mut g_eg_dtop = g_eg_dtop + 1
                        mut r = r + 1
                    }
                }
            }
            if k == 14 && ret == 1 {
                if __mem_load(g_ast_a + one * 8) != 0 {
                    __mem_store(g_eg_dbuf + g_eg_dtop * 8, __mem_load(g_ast_a + one * 8))
                    mut g_eg_dtop = g_eg_dtop + 1
                    mut r = r + 1
                }
            }
            if k == 11 {
                mut r = r + eg_defs(__mem_load(g_ast_b + one * 8), v, ret)
                mut r = r + eg_defs(__mem_load(g_ast_c + one * 8), v, ret)
            }
            if k == 12 { mut r = r + eg_defs(__mem_load(g_ast_b + one * 8), v, ret) }
            if k == 13 { mut r = r + eg_defs(__mem_load(g_ast_c + one * 8), v, ret) }
            if k == 42 { mut r = r + eg_defs(__mem_load(g_ast_a + one * 8), v, ret) }
            if k == 17 {
                mut c = __mem_load(g_ast_b + one * 8)
                while c > 0 {
                    if __mem_load(g_ast_kind + c * 8) == 20 {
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
        if k == 3 {
            mut p = eg_param_index(fi, v)
            if p >= 0 {
                mut r = eg_key_of(6, fi, p)
            } else {
                if eg_fn_find(v) < 0 {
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
        }
        if k == 4 {
            if eg_op(v) == 1 {
                mut r = eg_mget(g_eg_nmap, e + 262145)
                if r < 0 { mut r = eg_key_of(4, e, 0) }
            } else {
                if my_str_eq(v, "__mem_load") == 1 {
                    mut r = eg_mem_key(eg_nth(__mem_load(g_ast_a + e * 8), 0))
                } else {
                    if my_str_eq(v, "graph_reads") == 1 || my_str_eq(v, "graph_writes") == 1 {
                        // the edge whose number the variable has, in the
                        // graph whose function this is: graph.eN, or a
                        // parameter of the graph by its name
                        mut p = eg_nth(__mem_load(g_ast_a + e * 8), 0)
                        mut gi = eg_graph_of_fn(fi)
                        if __mem_load(g_ast_kind + p * 8) == 3 && gi >= 0 {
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
            }
        }
        if k == 7 { mut r = eg_key_of(3, str_hash(v), 0) }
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
        if k == 3 || k == 4 || k == 7 {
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
// NAME = are the same node, kind 10.)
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

// The same for the place t of mut PLACE = (kind 9): a field.
fn eg_place_key(t: i64, fi: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    mut r = -1
    mut k = __mem_load(g_ast_kind + t * 8)
    mut v = __mem_load(g_ast_val + t * 8)
    if k == 3 { mut r = eg_name_key(v, fi) }
    if k == 7 { mut r = eg_key_of(3, str_hash(v), 0) }
}

fn eg_a_block(nd: i64, fi: i64) (r: i64)
{
    let s: i64 = 0
    let one: i64 = 0
    mut s = nd
    while s > 0 {
        if __mem_load(g_ast_kind + s * 8) == 20 {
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
    if k == 10 {
        mut home = eg_name_key(__mem_load(g_ast_val + s * 8), fi)
        if home >= 0 {
            if eg_key_kind(home) == 1 { mut r = eg_store_add(home, b, fi) }
        }
        mut r = eg_a_expr(b, fi, home)
        mut done = 1
    }
    if k == 9 {
        mut home = eg_place_key(a, fi)
        if home >= 0 {
            if eg_key_kind(home) == 1 || eg_key_kind(home) == 3 { mut r = eg_store_add(home, b, fi) }
        }
        mut r = eg_a_expr(a, fi, -1)
        mut r = eg_a_expr(b, fi, home)
        mut done = 1
    }
    if k == 11 {
        mut r = eg_a_expr(a, fi, -1)
        mut r = eg_a_block(b, fi)
        mut r = eg_a_block(c, fi)
        mut done = 1
    }
    if k == 12 {
        mut r = eg_a_expr(a, fi, -1)
        mut r = eg_a_block(b, fi)
        mut done = 1
    }
    if k == 13 {
        mut r = eg_a_expr(a, fi, -1)
        mut r = eg_a_expr(b, fi, -1)
        mut r = eg_a_block(c, fi)
        mut done = 1
    }
    if k == 14 {
        mut r = eg_a_expr(a, fi, eg_key_of(7, fi, 0))
        mut done = 1
    }
    if k == 17 {
        mut r = eg_a_expr(a, fi, -1)
        while b > 0 {
            if __mem_load(g_ast_kind + b * 8) == 20 {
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
    if k == 20 {
        mut r = eg_a_block(s, fi)
        mut done = 1
    }
    if k == 42 {
        mut r = eg_a_block(a, fi)
        mut done = 1
    }
    if k == 19 || k == 24 || k == 15 || k == 16 { mut done = 1 }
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
        if k == 4 {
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
                if __mem_load(g_ast_kind + x * 8) == 3 {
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
                    if __mem_load(g_ast_kind + l * 8) == 20 {
                        mut r = eg_a_expr(__mem_load(g_ast_a + l * 8), fi, -1)
                        mut l = __mem_load(g_ast_b + l * 8)
                    } else {
                        mut r = eg_a_expr(l, fi, -1)
                        mut l = 0
                    }
                }
            }
        }
        if k == 5 || k == 8 || k == 30 {
            mut r = eg_a_expr(a, fi, -1)
            mut r = eg_a_expr(b, fi, -1)
        }
        if k == 6 || k == 7 || k == 25 || k == 29 || k == 43 { mut r = eg_a_expr(a, fi, -1) }
        if k == 34 || k == 35 || k == 40 { mut r = eg_a_expr(a, fi, -1) }
        if k == 37 {
            mut l = a
            while l > 0 {
                mut r = eg_a_expr(ast_field(ast_field(l, g_ast_a), g_ast_b), fi, -1)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == 44 {
            mut l = a
            while l > 0 {
                mut r = eg_a_expr(ast_field(l, g_ast_a), fi, -1)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == 31 {
            mut r = eg_a_expr(a, fi, -1)
            mut r = eg_a_expr(b, fi, -1)
            mut r = eg_a_expr(__mem_load(g_ast_c + e * 8), fi, -1)
        }
        if k == 9 { mut r = eg_a_stmt(e, fi) }
        if k == 27 { mut r = eg_a_block(b, fi) }
        if k == 32 { mut r = eg_a_expr(b, fi, -1) }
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
        if k == 4 {
            if eg_op(__mem_load(g_ast_val + e * 8)) == 5 {
                mut x = eg_nth(__mem_load(g_ast_a + e * 8), 0)
                if __mem_load(g_ast_kind + x * 8) == 3 { mut r = eg_fn_find(__mem_load(g_ast_val + x * 8)) }
            }
        }
        if k == 3 {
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
    mut r = eg_ch(91)
    while i < n {
        if i > 0 { mut r = eg_ch(44) }
        mut r = eg_str(__mem_load(l + i * 8))
        mut i = i + 1
    }
    mut r = eg_ch(93)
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
        if k == 3 {
            mut r = __mem_load(g_ast_val + t * 8)
            mut t = 0
        } else {
            if k == 7 || k == 8 {
                mut t = __mem_load(g_ast_a + t * 8)
            } else {
                mut t = 0
            }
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
        if k == 3 {
            if eg_param_index(fi, v) >= 0 {
                mut g_eg_nuse = eg_once(g_eg_use, g_eg_nuse, str_hash(v), 16)
            } else {
                if eg_is_global(v) == 0 && eg_fn_find(v) < 0 {
                    mut g_eg_nuse = eg_once(g_eg_use, g_eg_nuse, str_hash(v), 16)
                }
            }
        }
        if k == 4 {
            if eg_fn_find(v) < 0 && eg_op(v) == 0 {
                mut l = __mem_load(g_ast_a + e * 8)
                while l > 0 {
                    if __mem_load(g_ast_kind + l * 8) == 20 {
                        mut r = eg_b_uses(__mem_load(g_ast_a + l * 8), fi)
                        mut l = __mem_load(g_ast_b + l * 8)
                    } else {
                        mut r = eg_b_uses(l, fi)
                        mut l = 0
                    }
                }
            }
        }
        if k == 5 || k == 8 || k == 30 {
            mut r = eg_b_uses(__mem_load(g_ast_a + e * 8), fi)
            mut r = eg_b_uses(__mem_load(g_ast_b + e * 8), fi)
        }
        if k == 6 || k == 7 || k == 29 || k == 43 { mut r = eg_b_uses(__mem_load(g_ast_a + e * 8), fi) }
        if k == 34 || k == 35 || k == 40 { mut r = eg_b_uses(__mem_load(g_ast_a + e * 8), fi) }
        if k == 37 {
            mut l = __mem_load(g_ast_a + e * 8)
            while l > 0 {
                mut r = eg_b_uses(ast_field(ast_field(l, g_ast_a), g_ast_b), fi)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == 44 {
            mut l = __mem_load(g_ast_a + e * 8)
            while l > 0 {
                mut r = eg_b_uses(ast_field(l, g_ast_a), fi)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == 31 {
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
    mut r = eg_ch(91)
    while p > 0 {
        if first == 0 { mut r = eg_ch(44) }
        mut first = 0
        mut r = eg_num(__mem_load(g_eg_cl + p * 16))
        mut p = __mem_load(g_eg_cl + p * 16 + 8)
    }
    mut r = eg_ch(93)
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
        mut r = eg_ch(58)
        mut r = eg_str(v)
        if eg_fn_find(v) < 0 { mut r = eg_field_num("route", 1) }
    } else {
        mut r = eg_raw("{")
        mut r = eg_str("op")
        mut r = eg_ch(58)
        mut r = eg_str(eg_op_word(op))
        mut r = eg_field_str("name", v)
    }
    mut r = eg_field_num("line", ast_num(e))
    if set != 0 { mut r = eg_field_str("set", set) }
    if op == 5 || op == 10 || op == 11 {
        mut skip = 1
        mut x = eg_nth(a, 0)
        if __mem_load(g_ast_kind + x * 8) == 3 {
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
            mut r = eg_ch(91)
            mut r = eg_num(__mem_load(g_eg_keys + key * 40 + 24))
            mut r = eg_ch(93)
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
        if __mem_load(g_ast_kind + l * 8) == 20 {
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
        if __mem_load(g_ast_kind + l * 8) == 20 {
            mut x = __mem_load(g_ast_a + l * 8)
            mut l = __mem_load(g_ast_b + l * 8)
        } else {
            mut x = l
            mut l = 0
        }
        if n >= skip && __mem_load(g_ast_kind + x * 8) == 3 {
            if eg_fn_find(__mem_load(g_ast_val + x * 8)) >= 0 {
                if first == 1 {
                    mut r = eg_field("refs")
                    mut r = eg_ch(91)
                } else {
                    mut r = eg_ch(44)
                }
                mut first = 0
                mut r = eg_str(__mem_load(g_ast_val + x * 8))
            }
        }
        mut n = n + 1
    }
    if first == 0 { mut r = eg_ch(93) }
    mut r = eg_ch(125)
}

// The steps of the arguments in the list l, from the place skip on.
fn eg_b_args(l: i64, fi: i64, skip: i64) (r: i64)
{
    let n: i64 = 0
    let x: i64 = 0
    while l > 0 {
        if __mem_load(g_ast_kind + l * 8) == 20 {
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
        if __mem_load(g_ast_kind + x * 8) == 4 {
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
        } else {
            if eg_fn_find(v) >= 0 {
                mut r = eg_b_step(e, fi, set, 0, 0)
            } else {
                if __byte_load(v, 0) != 95 {
                    if eg_route_find(v) >= 0 { mut r = eg_b_step(e, fi, set, 0, 0) }
                }
            }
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
        if k == 3 { mut r = eg_b_read(__mem_load(g_ast_val + e * 8), fi) }
        if k == 4 { mut r = eg_b_call(e, fi, set) }
        if k == 5 {
            mut r = eg_b_expr(a, fi, set)
            mut r = eg_b_expr(b, fi, set)
        }
        if k == 6 || k == 7 || k == 29 || k == 43 { mut r = eg_b_expr(a, fi, set) }
        if k == 34 || k == 35 || k == 40 { mut r = eg_b_expr(a, fi, set) }
        if k == 37 {
            mut l = a
            while l > 0 {
                mut r = eg_b_expr(ast_field(ast_field(l, g_ast_a), g_ast_b), fi, set)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == 44 {
            mut l = a
            while l > 0 {
                mut r = eg_b_expr(ast_field(l, g_ast_a), fi, set)
                mut l = ast_field(l, g_ast_b)
            }
        }
        if k == 8 || k == 30 {
            mut r = eg_b_expr(a, fi, set)
            mut r = eg_b_expr(b, fi, 0)
        }
        if k == 31 {
            mut r = eg_b_expr(a, fi, set)
            mut r = eg_b_expr(b, fi, 0)
            mut r = eg_b_expr(__mem_load(g_ast_c + e * 8), fi, 0)
        }
        if k == 9 { mut r = eg_b_stmt(e, fi) }
        if k == 32 { mut r = eg_b_expr(b, fi, set) }
        if k == 25 {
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
            mut r = eg_ch(125)
        }
        if k == 27 { mut r = eg_b_closure(e, fi) }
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
    mut r = eg_ch(58)
    if word != 0 {
        mut r = eg_str(word)
    } else {
        mut r = eg_text(tx)
    }
    mut r = eg_field_num("line", line)
    mut r = eg_field("body")
    mut r = eg_ch(91)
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
        if __mem_load(g_ast_kind + nd * 8) == 5 {
            mut c = __mem_load(g_ast_a + nd * 8)
            if __mem_load(g_ast_kind + c * 8) == 4 {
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
    if __mem_load(g_ast_kind + c * 8) == 5 && b > 0 {
        if __mem_load(g_ast_kind + __mem_load(g_ast_a + c * 8) * 8) == 1 {
            mut b = __mem_load(g_ast_a + b * 8)
            if __mem_load(g_ast_kind + b * 8) == 11 {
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
    mut r = eg_ch(58)
    if k == 12 { mut one = eg_for_chan(s) }
    if one > 0 {
        mut b = eg_call_in(__mem_load(g_ast_a + one * 8), "__chan_take")
        mut g_eg_tlen = 0
        mut r = eg_ch(34)
        mut r = eg_ts("in ")
        mut r = eg_tx(eg_nth(__mem_load(g_ast_a + b * 8), 0))
        mut r = eg_ch(34)
        // the wait: the condition of the if in the other arm
        mut c = __mem_load(g_ast_a + __mem_load(g_ast_c + one * 8) * 8)
        mut c = __mem_load(g_ast_a + c * 8)
        mut b = __mem_load(g_ast_b + one * 8)
        mut k = 13
    }
    if k == 12 {
        mut c = __mem_load(g_ast_a + s * 8)
        mut r = eg_text(c)
        mut b = __mem_load(g_ast_b + s * 8)
    }
    if k != 12 && one == 0 {
        mut g_eg_tlen = 0
        mut r = eg_ch(34)
        mut r = eg_ts(__mem_load(g_ast_val + s * 8))
        mut r = eg_ts(" in ")
        mut r = eg_tx(__mem_load(g_ast_a + s * 8))
        if __mem_load(g_ast_b + s * 8) != 0 {
            mut r = eg_ts("..")
            mut r = eg_tx(__mem_load(g_ast_b + s * 8))
        }
        mut r = eg_ch(34)
        mut c = 0
        mut b = __mem_load(g_ast_c + s * 8)
    }
    if k == 12 {
        mut r = eg_field_num("line", ast_num(c))
    } else {
        mut r = eg_field_num("line", ast_num(s))
    }
    mut r = eg_field("body")
    mut r = eg_ch(91)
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
    if first == 0 { mut r = eg_ch(44) }
    mut r = eg_ch(91)
    mut g_eg_first = 1
    mut r = eg_b_block(nd, fi)
    mut first = 1 - g_eg_first
    mut r = eg_ch(93)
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
    mut r = eg_ch(58)
    if k == 11 { mut r = eg_str("if") } else { mut r = eg_str("match") }
    mut r = eg_field("text")
    mut r = eg_text(__mem_load(g_ast_a + s * 8))
    mut r = eg_field_num("line", ast_num(__mem_load(g_ast_a + s * 8)))
    mut r = eg_field("arms")
    mut r = eg_ch(91)
    mut g_eg_first = 1
    if k == 11 {
        mut any = eg_b_arm(__mem_load(g_ast_b + s * 8), fi)
        mut any = any + eg_b_arm(__mem_load(g_ast_c + s * 8), fi)
        mut r = eg_ch(93)
    } else {
        mut c = __mem_load(g_ast_b + s * 8)
        while c > 0 {
            if __mem_load(g_ast_kind + c * 8) == 20 {
                mut t = __mem_load(g_ast_a + c * 8)
                mut c = __mem_load(g_ast_b + c * 8)
            } else {
                mut t = c
                mut c = 0
            }
            if t > 0 { mut any = any + eg_b_arm(__mem_load(g_ast_b + t * 8), fi) }
        }
        mut r = eg_ch(93)
        mut r = eg_field("labels")
        mut r = eg_ch(91)
        mut c = __mem_load(g_ast_b + s * 8)
        mut one = 1
        while c > 0 {
            if __mem_load(g_ast_kind + c * 8) == 20 {
                mut t = __mem_load(g_ast_a + c * 8)
                mut c = __mem_load(g_ast_b + c * 8)
            } else {
                mut t = c
                mut c = 0
            }
            if t > 0 {
                if one == 0 { mut r = eg_ch(44) }
                mut one = 0
                mut r = eg_str(__mem_load(g_ast_val + t * 8))
            }
        }
        mut r = eg_ch(93)
    }
    if any == 0 {
        mut g_eg_pos = pos
        mut g_eg_first = first
    } else {
        mut r = eg_ch(125)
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
        if __mem_load(g_ast_kind + s * 8) == 20 {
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
        if k == 8 {
            mut r = eg_b_expr(__mem_load(g_ast_b + t * 8), fi, 0)
            mut t = __mem_load(g_ast_a + t * 8)
        } else {
            if k == 7 {
                mut t = __mem_load(g_ast_a + t * 8)
            } else {
                mut t = 0
            }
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
    if k == 10 {
        mut r = eg_b_write(__mem_load(g_ast_val + s * 8), fi)
        mut r = eg_b_expr(b, fi, __mem_load(g_ast_val + s * 8))
        mut done = 1
    }
    if k == 9 {
        mut r = eg_b_target(a, fi)
        mut r = eg_b_expr(b, fi, eg_root(a))
        mut done = 1
    }
    if k == 32 {
        mut r = eg_b_expr(b, fi, extract_name(a))
        mut done = 1
    }
    if k == 11 {
        mut r = eg_b_expr(a, fi, 0)
        mut r = eg_b_branch(s, fi)
        mut done = 1
    }
    if k == 17 {
        mut r = eg_b_expr(a, fi, 0)
        mut r = eg_b_branch(s, fi)
        mut done = 1
    }
    if k == 12 {
        mut r = eg_b_loop(s, fi)
        mut done = 1
    }
    if k == 13 {
        mut r = eg_b_expr(a, fi, 0)
        mut r = eg_b_expr(b, fi, 0)
        mut r = eg_b_loop(s, fi)
        mut done = 1
    }
    if k == 14 {
        mut r = eg_b_expr(a, fi, eg_result_name(fi))
        mut done = 1
    }
    if k == 23 {
        mut r = eg_b_expr(a, fi, 0)
        mut r = eg_item()
        mut r = eg_raw("{")
        mut r = eg_str("op")
        mut r = eg_raw(":")
        mut r = eg_str("yield")
        mut r = eg_field_num("line", ast_num(s))
        mut r = eg_ch(125)
        mut done = 1
    }
    if k == 20 {
        mut r = eg_b_block(s, fi)
        mut done = 1
    }
    if k == 42 {
        mut r = eg_b_block(a, fi)
        mut done = 1
    }
    if k == 15 || k == 16 || k == 19 || k == 24 { mut done = 1 }
    if done == 0 { mut r = eg_b_expr(s, fi, 0) }
    mut r = 0
}

// "name":TYPE of the parameter or result p (a node of kind 21)
fn eg_b_param(p: i64) (r: i64)
{
    let t: i64 = 0
    mut r = eg_raw("{")
    mut r = eg_str("name")
    mut r = eg_ch(58)
    mut r = eg_str(__mem_load(g_ast_val + p * 8))
    mut t = __mem_load(g_ast_a + p * 8)
    if t != 0 { mut r = eg_field_str("type", ty_name(t)) }
    mut r = eg_ch(125)
}

fn eg_b_params(l: i64) (r: i64)
{
    let first: i64 = 1
    let p: i64 = 0
    mut r = eg_ch(91)
    while l > 0 {
        mut p = l
        if __mem_load(g_ast_kind + l * 8) == 20 {
            mut p = __mem_load(g_ast_a + l * 8)
            mut l = __mem_load(g_ast_b + l * 8)
        } else {
            mut l = 0
        }
        if p > 0 {
            if __mem_load(g_ast_kind + p * 8) == 21 {
                if first == 0 { mut r = eg_ch(44) }
                mut first = 0
                mut r = eg_b_param(p)
            }
        }
    }
    mut r = eg_ch(93)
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
    mut r = eg_ch(58)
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
        mut r = eg_ch(91)
        mut g_eg_first = 1
        mut r = eg_b_block(eg_fn_body(fi), fi)
        mut r = eg_ch(93)
    }
    if g_eg_nrd > 0 {
        mut r = eg_field("reads")
        mut r = eg_names(g_eg_rd, g_eg_nrd)
    }
    if g_eg_nwr > 0 {
        mut r = eg_field("writes")
        mut r = eg_names(g_eg_wr, g_eg_nwr)
    }
    mut r = eg_ch(125)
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
    mut r = eg_ch(34)
    if kind == 1 { mut r = eg_raw(a) }
    if kind == 2 {
        mut r = eg_ch(43)
        mut r = eg_num(a)
    }
    if kind == 3 {
        mut r = eg_ch(46)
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
    mut r = eg_ch(34)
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
        if __mem_load(g_ast_kind + s * 8) == 20 {
            mut one = __mem_load(g_ast_a + s * 8)
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut one = s
            mut s = 0
        }
        if one > 0 {
            mut k = __mem_load(g_ast_kind + one * 8)
            if k == 10 {
                if __mem_load(g_ast_b + one * 8) == made { mut r = __mem_load(g_ast_val + one * 8) }
            }
            if k == 9 {
                mut t = __mem_load(g_ast_a + one * 8)
                if __mem_load(g_ast_b + one * 8) == made && __mem_load(g_ast_kind + t * 8) == 3 {
                    mut r = __mem_load(g_ast_val + t * 8)
                }
            }
            if k == 11 {
                mut r = eg_name_of_made(__mem_load(g_ast_b + one * 8), made)
                if r == 0 { mut r = eg_name_of_made(__mem_load(g_ast_c + one * 8), made) }
            }
            if k == 12 { mut r = eg_name_of_made(__mem_load(g_ast_b + one * 8), made) }
            if k == 13 { mut r = eg_name_of_made(__mem_load(g_ast_c + one * 8), made) }
            if k == 42 { mut r = eg_name_of_made(__mem_load(g_ast_a + one * 8), made) }
        }
    }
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
    mut r = eg_ch(58)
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
        mut r = eg_b_edge_at(e)
    }
    mut r = eg_ch(125)
}

// ,"KEY":[FIRST,AFTER]: the place at address a (bytes of its file), unless
// it is left out.
fn eg_b_place(key: string, a: i64) (r: i64)
{
    mut r = 0
    if __mem_load(a + 8) != 0 {
        mut r = eg_field(key)
        mut r = eg_ch(91)
        mut r = eg_num(__mem_load(a))
        mut r = eg_ch(44)
        mut r = eg_num(__mem_load(a + 8))
        mut r = eg_ch(93)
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
            if first == 0 { mut r = eg_ch(44) }
            mut first = 0
            mut r = eg_ch(91)
            mut r = eg_num(__mem_load(g_gp_use + i * 24 + 8))
            mut r = eg_ch(44)
            mut r = eg_num(__mem_load(g_gp_use + i * 24 + 16))
            mut r = eg_ch(93)
        }
        mut i = i + 1
    }
    mut r = eg_ch(93)
    if __mem_load(a) >= 0 {
        mut r = eg_field_num("stmt", __mem_load(a))
        mut r = eg_b_place("name", a + 8)
        mut r = eg_b_place("type", a + 24)
        mut r = eg_b_place("size", a + 40)
        mut r = eg_field_num("after", __mem_load(a + 56))
    }
    mut r = eg_ch(125)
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
    mut r = eg_ch(44)
    mut r = eg_num(g_gp_close + 1)
    mut r = eg_ch(93)
    mut r = eg_field_num("open", g_gp_open)
    mut r = eg_field_num("close", g_gp_close)
    mut r = eg_field("stmts")
    mut r = eg_ch(91)
    while i < g_gp_nst {
        if i > 0 { mut r = eg_ch(44) }
        mut k = __mem_load(g_gp_st + i * 24)
        mut r = eg_ch(91)
        if k == 1 { mut r = eg_str("let") }
        if k == 2 { mut r = eg_str("edge") }
        if k == 3 { mut r = eg_str("chain") }
        mut r = eg_ch(44)
        mut r = eg_num(__mem_load(g_gp_st + i * 24 + 8))
        mut r = eg_ch(44)
        mut r = eg_num(__mem_load(g_gp_st + i * 24 + 16))
        mut r = eg_ch(93)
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
    mut r = eg_ch(58)
    mut r = eg_num(__mem_load(a))
    mut r = eg_b_place("span", a + 8)
    mut r = eg_b_place("host", a + 24)
    mut r = eg_b_place("name", a + 40)
    mut r = eg_b_place("copies", a + 56)
    mut r = eg_b_place("args", a + 72)
    mut r = eg_ch(125)
}

// The ports of a node of the open graph: [channels].
fn eg_b_ports(p: i64) (r: i64)
{
    let first: i64 = 1
    let key: i64 = 0
    mut r = eg_ch(91)
    while p > 0 {
        if first == 0 { mut r = eg_ch(44) }
        mut first = 0
        mut key = eg_key_of(5, __mem_load(g_gp_port + p * 16), g_gp_cur)
        mut r = eg_num(eg_chan_of_key(key))
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    mut r = eg_ch(93)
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
    mut r = eg_ch(91)
    mut p = g_gp_params
    while p > 0 {
        mut par = __mem_load(g_ast_a + p * 8)
        mut ty = __mem_load(g_ast_a + par * 8)
        if k > 0 { mut r = eg_ch(44) }
        mut r = eg_raw("{")
        mut r = eg_str("name")
        mut r = eg_ch(58)
        mut r = eg_str(__mem_load(g_ast_val + par * 8))
        if ty != 0 {
            mut r = eg_field_str("type", ty_name(ty))
            if ty_kind(ty) == TYK_CHAN {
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
        mut r = eg_ch(125)
        mut k = k + 1
        mut p = __mem_load(g_ast_b + p * 8)
    }
    mut r = eg_ch(93)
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
        mut r = eg_ch(58)
        mut r = eg_str(g_gp_name)
        if g + 1 == g_gp_main { mut r = eg_field_num("main", 1) }
        mut r = eg_where(g_gp_where)
        if g_gp_params != 0 { mut r = eg_b_gparams() }
        mut r = eg_b_graph_at()
        mut r = eg_field("edges")
        mut r = eg_ch(91)
        mut i = 0
        while i < g_gp_edges {
            if i > 0 { mut r = eg_ch(44) }
            mut r = eg_num(eg_chan_of_key(eg_key_of(5, i, g)))
            mut i = i + 1
        }
        mut r = eg_ch(93)
        mut r = eg_field("nodes")
        mut r = eg_ch(91)
        mut i = 0
        while i < g_gp_nodes {
            mut nd = g_gp_node + i * 96
            if i > 0 { mut r = eg_ch(44) }
            mut r = eg_raw("{")
            mut r = eg_str("fn")
            mut r = eg_ch(58)
            mut r = eg_str(__mem_load(nd))
            if __mem_load(nd + 80) == 11 {
                mut r = eg_field_str("kind", "route")
            } else {
                if __mem_load(nd + 80) != 0 {
                    mut r = eg_field_str("kind", "part")
                } else {
                    if __mem_load(nd + 72) != 0 || ((__mem_load(nd + 56) & 2) == 2 && __mem_load(nd + 88) > 0) {
                        mut r = eg_field_str("kind", "graph")
                    } else {
                        mut f = gp_function(__mem_load(nd))
                        if __mem_load(g_ast_kind + f * 8) == 24 {
                            mut r = eg_field_str("kind", "coro")
                        } else {
                            mut r = eg_field_str("kind", "fn")
                        }
                    }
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
            if __mem_load(nd + 32) != 0 {
                mut r = eg_field("args")
                mut g_eg_tlen = 0
                mut r = eg_ch(34)
                mut r = eg_targs(__mem_load(nd + 32))
                mut r = eg_ch(34)
            }
            mut r = eg_field("reads")
            mut r = eg_b_ports(__mem_load(nd + 40))
            mut r = eg_field("writes")
            mut r = eg_b_ports(__mem_load(nd + 48))
            mut r = eg_b_node_at(i)
            mut r = eg_ch(125)
            mut i = i + 1
        }
        mut r = eg_raw("]}")
        mut r = eg_ch(10)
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
        mut r = eg_ch(58)
        mut r = eg_str(__mem_load(base))
        mut r = eg_where(__mem_load(g_route_where + i * 8))
        mut r = eg_field("arms")
        mut r = eg_ch(91)
        mut j = 0
        while j < n && j < 64 {
            if j > 0 { mut r = eg_ch(44) }
            mut r = eg_raw("{")
            mut r = eg_str("to")
            mut r = eg_ch(58)
            mut r = eg_str(__mem_load(hands + j * 8))
            if __mem_load(conds + j * 8) != 0 {
                mut r = eg_field("when")
                mut r = eg_text(__mem_load(conds + j * 8))
            }
            mut r = eg_ch(125)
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
            if __byte_load(name, j) == 46 { mut dot = 1 }
            mut j = j + 1
        }
        if dot == 0 {
            mut r = eg_item()
            mut r = eg_raw("{")
            mut r = eg_str("name")
            mut r = eg_ch(58)
            mut r = eg_str(name)
            if __mem_load(g_glob_ty + i * 8) != 0 { mut r = eg_field_str("type", ty_name(__mem_load(g_glob_ty + i * 8))) }
            mut r = eg_where(__mem_load(g_glob_where + i * 8))
            mut r = eg_ch(125)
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
    mut r = eg_ch(91)
    mut i = 0
    while i < g_file_n {
        if i > 0 { mut r = eg_ch(44) }
        mut r = eg_str(__mem_load(g_files + i * 8))
        mut i = i + 1
    }
    mut r = eg_ch(93)
    mut r = eg_raw(",")
    mut r = eg_ch(10)
    mut r = eg_str("functions")
    mut r = eg_raw(":[")
    mut g_eg_first = 1
    mut i = 0
    while i < g_eg_nfn {
        mut r = eg_b_fn(i)
        mut r = eg_ch(10)
        mut i = i + 1
    }
    mut r = eg_raw("],")
    mut r = eg_ch(10)
    mut r = eg_str("globals")
    mut r = eg_raw(":[")
    mut r = eg_b_globals()
    mut r = eg_raw("],")
    mut r = eg_ch(10)
    mut r = eg_str("graphs")
    mut r = eg_raw(":[")
    mut r = eg_b_graphs()
    mut r = eg_raw("],")
    mut r = eg_ch(10)
    mut r = eg_str("routes")
    mut r = eg_raw(":[")
    mut r = eg_b_routes()
    mut r = eg_raw("],")
    mut r = eg_ch(10)
    // last: writing the graphs may have added channels
    mut r = eg_str("channels")
    mut r = eg_raw(":[")
    mut g_eg_first = 1
    mut i = 0
    while i < g_eg_nch {
        mut r = eg_b_chan(i)
        mut r = eg_ch(10)
        mut i = i + 1
    }
    mut r = eg_raw("]}")
    mut r = eg_ch(10)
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

// === Proof obligations (--emit-vc) ===
//
// parser --emit-vc prog.al prog.smt2 writes what the contracts of the
// program claim as questions to an SMT solver, in SMT-LIB 2: for every
// claim the solver is asked whether the program can get to its place with
// the claim false.  When it answers unsat, it cannot: the claim is proved.
// tools/verify/alang-verify runs a solver on the file and says which
// claims are proved (SYNTAX.md, "Contracts").
//
// The claims, each with its file and line:
//   - an ensures at every way out of its function, an assert, an
//     invariant before the first turn of its while and after each turn;
//   - the requires of a function at every call of it;
//   - an index inside its slice, the ends of a part of a slice, and a
//     divisor that is not 0.
// A function that has a contract (a requires, an ensures, an invariant or
// an assert) gets all of them; every other function only the requires of
// the functions it calls.
//
// The program is followed forward, path by path, as it runs (symbolic
// execution).  A whole number is a bit-vector of 64 bits that the solver
// computes as the machine does: + - * wrap around, / and % cut toward 0, a
// value is cut to the width of its place; a bool is a Bool.  Every value
// gets a name of its own, (define-fun |t!N| () SORT TERM), so that no term
// grows.  A slice is two numbers, its address and its length; its elements
// lie in an array from addresses to values, one array for each type of
// element (memory seen as two types at once is not followed).  What the
// prover does not follow is a value that it does not know and that may be
// anything: a float, a string, a struct, what lies behind an address, a
// global, the result of a function without an ensures.  A call may change
// memory, so the arrays are not known behind it, except that a builtin
// that only reads (__byte_load, println, ...) changes nothing.  A call of a
// function with contracts is its contracts: its requires is a claim, its
// ensures holds behind the call.  A loop is cut at its head: what its body
// may change is not known there, but for its invariants, which hold, and
// for a for over a range, whose variable is at least its start.  A claim
// that is proved holds in every run, within these limits; one that is not
// proved may still hold, and may need an invariant or an ensures more.

let g_vc_buf: i64 = 0       // the text, its length, its room
let g_vc_pos: i64 = 0
let g_vc_cap: i64 = 0
let g_vc_mem: i64 = 0       // the names and terms: a chunk and its free part
let g_vc_mem_at: i64 = 0
let g_vc_mem_end: i64 = 0
let g_vc_t: i64 = 0         // the number of the last name |t!N|
let g_vc_obs: i64 = 0       // how many claims
let g_vc_fname: string = 0  // the function being followed
let g_vc_fnode: i64 = 0
let g_vc_rets: i64 = 0      // its results
let g_vc_ens: i64 = 0       // its contracts, for the ensures at its ways out
let g_vc_kern: i64 = 0      // 1 in a kernel fn: && and || compute both sides
let g_vc_full: i64 = 0      // 1: all claims, 0: the requires of calls only
let g_vc_quiet: i64 = 0     // above 0: no claims (a contract of a callee)
let g_vc_args: string = 0   // what get-value shows of a counterexample
let g_vc_pc: string = 0     // the path: a name of a Bool, "true" or "false"
// The variables: name (its slot), sort (1 a number, 2 a bool, 3 a slice),
// value (the address of a slice), the length of a slice, type.
let g_vc_vn: i64 = 0
let g_vc_vs: i64 = 0
let g_vc_vt: i64 = 0
let g_vc_vl: i64 = 0
let g_vc_vy: i64 = 0
let g_vc_n: i64 = 0
// The arrays of the elements, 32 kinds (vc_class): the name of each now,
// 0 for the one at the start of the function, 1 for one that is not
// known; and the names of those at the start.
let g_vc_heap: i64 = 0
let g_vc_heap0: i64 = 0
let g_vc_len: string = 0    // the length of the slice that vc_expr gave
let g_vc_brk: i64 = 0       // the states at the breaks and continues of
let g_vc_cont: i64 = 0      //   the loop being followed (lists)
let g_vc_rs: i64 = 0        // the results of a call: two words each
let g_vc_eff: i64 = 0       // what a loop changes (vc_eff): names, how
let g_vc_effn: i64 = 0      //   many, and 1 when it may change memory
let g_vc_effh: i64 = 0
let g_vc_args_n: i64 = 0
let g_emit_vc: i64 = 0      // 1 with --emit-vc
// The claims, by number: the node of the check that each one is (an
// index, a part, a division, a contract), its line, and what it says;
// after --proofs=FILE (vc_answers) the answer of the solver: 1 proved, 2
// does not hold, 3 not answered; the values of a counterexample.
let g_vc_cn: i64 = 0
let g_vc_cl: i64 = 0
let g_vc_cw: i64 = 0
let g_vc_cs: i64 = 0
let g_vc_cx: i64 = 0
let g_vc_proofs: string = 0 // --proofs=FILE
let g_vc_strict: i64 = 0    // --strict-proofs: a claim not proved is an error
let g_vc_on: i64 = 0        // 1 when the checks of proved claims are left out
let g_vc_res: i64 = 0       // by node: 1 a claim of it is proved, 2 one is not
let g_vc_cnt: i64 = 0       // by node: how many claims (requires at calls)

// --- the text ---------------------------------------------------------------

fn vc_ch(c: i64) (r: i64)
{
    let nb: i64 = 0
    let i: i64 = 0
    if g_vc_pos + 8 >= g_vc_cap {
        mut nb = malloc(g_vc_cap * 2)
        while i < g_vc_pos {
            __mem_store(nb + i, __mem_load(g_vc_buf + i))
            mut i = i + 8
        }
        mut g_vc_buf = nb
        mut g_vc_cap = g_vc_cap * 2
    }
    __byte_store(g_vc_buf, g_vc_pos, c)
    mut g_vc_pos = g_vc_pos + 1
    mut r = 0
}

fn vc_s(s: string) (r: i64)
{
    let i: i64 = 0
    while __byte_load(s, i) != 0 {
        mut r = vc_ch(__byte_load(s, i))
        mut i = i + 1
    }
    mut r = 0
}

// A string of the echo of a claim: a " is written twice.
fn vc_s_quoted(s: string) (r: i64)
{
    let i: i64 = 0
    while __byte_load(s, i) != 0 {
        if __byte_load(s, i) == 34 { mut r = vc_ch(34) }
        mut r = vc_ch(__byte_load(s, i))
        mut i = i + 1
    }
    mut r = 0
}

// n bytes that stay to the end, all 0 (a string of up to n - 1 bytes)
fn vc_alloc(n: i64) (r: i64)
{
    if g_vc_mem_at + n + 16 > g_vc_mem_end {
        mut g_vc_mem = malloc(1048576)
        mut g_vc_mem_at = g_vc_mem
        mut g_vc_mem_end = g_vc_mem + 1048576
    }
    mut r = g_vc_mem_at
    mut g_vc_mem_at = g_vc_mem_at + ((n + 8) & (0 - 8))
}

fn vc_cat(a: string, b: string) (r: string)
{
    let n: i64 = 0
    let m: i64 = 0
    let i: i64 = 0
    while __byte_load(a, n) != 0 { mut n = n + 1 }
    while __byte_load(b, m) != 0 { mut m = m + 1 }
    mut r = vc_alloc(n + m + 1)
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

fn vc_cat3(a: string, b: string, c: string) (r: string)
{
    mut r = vc_cat(vc_cat(a, b), c)
}

// The digits of n (n >= 0).
fn vc_dec(n: i64) (r: string)
{
    let i: i64 = 0
    let k: i64 = 0
    mut r = vc_alloc(24)
    mut k = n
    mut i = 1
    while k >= 10 {
        mut k = k / 10
        mut i = i + 1
    }
    mut k = n
    while i > 0 {
        mut i = i - 1
        __byte_store(r, i, 48 + k % 10)
        mut k = k / 10
    }
}

// The 64 bits of v: #x and 16 hex digits.
fn vc_lit(v: i64) (r: string)
{
    let i: i64 = 0
    let d: i64 = 0
    mut r = vc_alloc(24)
    __byte_store(r, 0, 35)
    __byte_store(r, 1, 120)
    while i < 16 {
        mut d = (v >> ((15 - i) * 4)) & 15
        if d < 10 {
            __byte_store(r, 2 + i, 48 + d)
        } else {
            __byte_store(r, 2 + i, 87 + d)
        }
        mut i = i + 1
    }
}

fn vc_sort(s: i64) (r: string)
{
    mut r = "(_ BitVec 64)"
    if s == 2 { mut r = "Bool" }
    if s == 4 { mut r = "(Array (_ BitVec 64) (_ BitVec 64))" }
}

// A new name |t!N|.
fn vc_tname() (r: string)
{
    mut g_vc_t = g_vc_t + 1
    mut r = vc_cat3("|t!", vc_dec(g_vc_t), "|")
}

// (define-fun NAME () SORT (OP A B C)), with the operands that are not
// 0; gives NAME.  With no operand at all OP is the whole term.
fn vc_def(s: i64, op: string, a: string, b: string, c: string) (r: string)
{
    let e: i64 = 0
    mut r = vc_tname()
    mut e = vc_s("(define-fun ")
    mut e = vc_s(r)
    mut e = vc_s(" () ")
    mut e = vc_s(vc_sort(s))
    mut e = vc_ch(32)
    if a != 0 { mut e = vc_ch(40) }
    mut e = vc_s(op)
    if a != 0 {
        mut e = vc_ch(32)
        mut e = vc_s(a)
    }
    if b != 0 {
        mut e = vc_ch(32)
        mut e = vc_s(b)
    }
    if c != 0 {
        mut e = vc_ch(32)
        mut e = vc_s(c)
    }
    if a != 0 { mut e = vc_ch(41) }
    mut e = vc_s(")\n")
}

// A value of the sort s that is not known: a new constant.
fn vc_decl(s: i64) (r: string)
{
    let e: i64 = 0
    mut r = vc_tname()
    mut e = vc_s("(declare-const ")
    mut e = vc_s(r)
    mut e = vc_ch(32)
    mut e = vc_s(vc_sort(s))
    mut e = vc_s(")\n")
}

fn vc_is(t: string, w: string) (r: i64)
{
    mut r = 0
    if t != 0 { mut r = my_str_eq(t, w) }
}

fn vc_and(a: string, b: string) (r: string)
{
    mut r = 0
    if vc_is(a, "false") + vc_is(b, "false") > 0 { mut r = "false" }
    if r == 0 {
        if vc_is(a, "true") == 1 { mut r = b }
    }
    if r == 0 {
        if vc_is(b, "true") == 1 { mut r = a }
    }
    if r == 0 { mut r = vc_def(2, "and", a, b, 0) }
}

fn vc_or(a: string, b: string) (r: string)
{
    mut r = 0
    if vc_is(a, "true") + vc_is(b, "true") > 0 { mut r = "true" }
    if r == 0 {
        if vc_is(a, "false") == 1 { mut r = b }
    }
    if r == 0 {
        if vc_is(b, "false") == 1 { mut r = a }
    }
    if r == 0 { mut r = vc_def(2, "or", a, b, 0) }
}

fn vc_not(a: string) (r: string)
{
    mut r = 0
    if vc_is(a, "true") == 1 { mut r = "false" }
    if vc_is(a, "false") == 1 { mut r = "true" }
    if r == 0 { mut r = vc_def(2, "not", a, 0, 0) }
}

// c ? a : b of the sort s.
fn vc_ite(s: i64, c: string, a: string, b: string) (r: string)
{
    mut r = 0
    if my_str_eq(a, b) == 1 { mut r = a }
    if r == 0 {
        if vc_is(c, "true") == 1 { mut r = a }
    }
    if r == 0 {
        if vc_is(c, "false") == 1 { mut r = b }
    }
    if r == 0 { mut r = vc_def(s, "ite", c, a, b) }
}

// The path holds t from here on.
fn vc_assume(t: string) (r: i64)
{
    mut g_vc_pc = vc_and(g_vc_pc, t)
    mut r = 0
}

// The value v cut to the whole number type t: its low bits, extended by
// the sign or by zeros as a load of the type does.
fn vc_cut(v: string, t: i64) (r: string)
{
    let bits: i64 = 0
    let x: string = 0
    mut r = v
    mut bits = ty_bits(t)
    if ty_is_int(t) == 1 && bits < 64 {
        mut x = vc_cat3(vc_cat3("((_ extract ", vc_dec(bits - 1), " 0) "), v, ")")
        if ty_unsigned(t) == 1 {
            mut r = vc_def(1, vc_cat3("(_ zero_extend ", vc_dec(64 - bits), ")"), x, 0, 0)
        } else {
            mut r = vc_def(1, vc_cat3("(_ sign_extend ", vc_dec(64 - bits), ")"), x, 0, 0)
        }
    }
}

// The claim t (a Bool) of line: the solver is asked whether the path can
// get here with t false.  what and more say which claim it is; always is
// 1 for a claim that a function without contracts makes too.
fn vc_claim(t: string, line: i64, what: string, more: string, always: i64, nd: i64) (r: i64)
{
    let e: i64 = 0
    let f: string = 0
    mut r = 0
    if g_vc_quiet == 0 && (g_vc_full == 1 || always == 1) {
        if vc_is(g_vc_pc, "false") == 0 && vc_is(t, "true") == 0 {
            if g_vc_obs < 65536 {
                __mem_store(g_vc_cn + g_vc_obs * 8, nd)
                __mem_store(g_vc_cl + g_vc_obs * 8, line)
                if more != 0 {
                    __mem_store(g_vc_cw + g_vc_obs * 8, vc_cat(what, more))
                } else {
                    __mem_store(g_vc_cw + g_vc_obs * 8, what)
                }
            } else {
                mut r = compile_error("more than 65536 claims for the prover", 0)
            }
            mut g_vc_obs = g_vc_obs + 1
            mut f = file_of(line)
            if f == 0 { mut f = "?" }
            mut e = vc_s("(push 1)\n(assert ")
            mut e = vc_s(g_vc_pc)
            mut e = vc_s(")\n(assert (not ")
            mut e = vc_s(t)
            mut e = vc_s("))\n(echo \"")
            mut e = vc_s_quoted(f)
            mut e = vc_ch(58)
            mut e = vc_s(vc_dec(line_of(line)))
            mut e = vc_s(": ")
            mut e = vc_s_quoted(what)
            if more != 0 { mut e = vc_s_quoted(more) }
            mut e = vc_s("\")\n(check-sat)\n")
            if g_vc_args_n > 0 {
                mut e = vc_s("(get-value (")
                mut e = vc_s(g_vc_args)
                mut e = vc_s("))\n")
            }
            mut e = vc_s("(pop 1)\n")
        }
    }
}

// --- variables, memory, states ----------------------------------------------

// The sort of a value of type t: 1 a number, 2 a bool, 3 a slice.
fn vc_sort_of(t: i64) (r: i64)
{
    mut r = 1
    if t == TY_BOOL { mut r = 2 }
    if code_is_slice(t) == 1 { mut r = 3 }
}

// A value of type t that is not known (a slice: its length in g_vc_len).
fn vc_unknown(t: i64) (r: string)
{
    let s: i64 = 0
    mut s = vc_sort_of(t)
    if s == 2 {
        mut r = vc_decl(2)
    } else {
        mut r = vc_decl(1)
        if s == 3 { mut g_vc_len = vc_decl(1) }
        if s == 1 { mut r = vc_cut(r, t) }
    }
}

// The value 0 of type t.
fn vc_zero(t: i64) (r: string)
{
    mut r = "#x0000000000000000"
    if vc_sort_of(t) == 2 { mut r = "false" }
    mut g_vc_len = "#x0000000000000000"
}

// The number of the variable name, -1 for none.
fn vc_var(name: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0 - 1
    mut i = g_vc_n - 1
    while i >= 0 {
        if my_str_eq(__mem_load(g_vc_vn + i * 8), name) == 1 {
            mut r = i
            mut i = 0
        }
        mut i = i - 1
    }
}

// The variable name of type t has the value v (a slice: and the length n).
fn vc_set(name: string, t: i64, v: string, n: string) (r: i64)
{
    let i: i64 = 0
    mut i = vc_var(name)
    if i < 0 {
        if g_vc_n >= 8192 {
            mut r = compile_error("too many variables for --emit-vc in the function", g_vc_fname)
            mut i = 8191
        } else {
            mut i = g_vc_n
            mut g_vc_n = g_vc_n + 1
        }
        __mem_store(g_vc_vn + i * 8, name)
    }
    __mem_store(g_vc_vs + i * 8, vc_sort_of(t))
    __mem_store(g_vc_vt + i * 8, v)
    __mem_store(g_vc_vl + i * 8, n)
    __mem_store(g_vc_vy + i * 8, t)
    mut r = i
}

// The kind of array of the elements of the slice type c: 1 to 8 for the
// whole numbers (the type of the element), 0 for the others, whose
// elements are not followed.
fn vc_class(c: i64) (r: i64)
{
    mut r = 0
    if c >= 17 && c <= 24 { mut r = c - 16 }
}

// The array of the kind k as it is now.
fn vc_heap_entry(k: i64) (r: string)
{
    let e: i64 = 0
    mut r = __mem_load(g_vc_heap0 + k * 8)
    if r == 0 {
        mut r = vc_cat3(vc_cat("|", g_vc_fname), ":mem", vc_cat(vc_dec(k), "|"))
        mut e = vc_s("(declare-const ")
        mut e = vc_s(r)
        mut e = vc_ch(32)
        mut e = vc_s(vc_sort(4))
        mut e = vc_s(")\n")
        __mem_store(g_vc_heap0 + k * 8, r)
    }
}

fn vc_heap_now(k: i64) (r: string)
{
    let h: i64 = 0
    mut h = __mem_load(g_vc_heap + k * 8)
    if h == 0 {
        mut r = vc_heap_entry(k)
    } else {
        if h == 1 {
            mut r = vc_decl(4)
            __mem_store(g_vc_heap + k * 8, r)
        } else {
            mut r = h
        }
    }
}

// A call or a store whose memory is not followed: no array is known.
fn vc_havoc() (r: i64)
{
    let k: i64 = 0
    while k < 32 {
        __mem_store(g_vc_heap + k * 8, 1)
        mut k = k + 1
    }
    mut r = 0
}

// The address of the element i of the slice at p of type c.
fn vc_addr(c: i64, p: string, i: string) (r: string)
{
    mut r = vc_def(1, "bvadd", p, vc_def(1, "bvmul", i, vc_lit(slice_elem_size(c)), 0), 0)
}

// The element i of the slice at p of type c.
fn vc_elem(c: i64, p: string, i: string, t: i64) (r: string)
{
    let k: i64 = 0
    mut k = vc_class(c)
    if k == 0 {
        mut r = vc_unknown(t)
    } else {
        mut r = vc_cut(vc_def(1, "select", vc_heap_now(k), vc_addr(c, p, i), 0), ty_of(c))
    }
}

// The state: the path, the arrays and the variables, copied.
fn vc_save() (r: i64)
{
    let i: i64 = 0
    let q: i64 = 0
    mut r = vc_alloc(8 * (34 + g_vc_n * 5))
    __mem_store(r, g_vc_n)
    __mem_store(r + 8, g_vc_pc)
    while i < 32 {
        __mem_store(r + 16 + i * 8, __mem_load(g_vc_heap + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_vc_n {
        mut q = r + 272 + i * 40
        __mem_store(q, __mem_load(g_vc_vn + i * 8))
        __mem_store(q + 8, __mem_load(g_vc_vs + i * 8))
        __mem_store(q + 16, __mem_load(g_vc_vt + i * 8))
        __mem_store(q + 24, __mem_load(g_vc_vl + i * 8))
        __mem_store(q + 32, __mem_load(g_vc_vy + i * 8))
        mut i = i + 1
    }
}

fn vc_load(s: i64) (r: i64)
{
    let i: i64 = 0
    let q: i64 = 0
    mut g_vc_n = __mem_load(s)
    mut g_vc_pc = __mem_load(s + 8)
    while i < 32 {
        __mem_store(g_vc_heap + i * 8, __mem_load(s + 16 + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_vc_n {
        mut q = s + 272 + i * 40
        __mem_store(g_vc_vn + i * 8, __mem_load(q))
        __mem_store(g_vc_vs + i * 8, __mem_load(q + 8))
        __mem_store(g_vc_vt + i * 8, __mem_load(q + 16))
        __mem_store(g_vc_vl + i * 8, __mem_load(q + 24))
        __mem_store(g_vc_vy + i * 8, __mem_load(q + 32))
        mut i = i + 1
    }
    mut r = 0
}

// The name of the array h of the kind k (0 the one at the start).
fn vc_heap_name(h: i64, k: i64) (r: string)
{
    mut r = h
    if h == 0 { mut r = vc_heap_entry(k) }
}

// The state after the paths of the states a and b, which do not meet: the
// path a or b, and of each variable that both have the value of the path
// that was taken.  A variable of one of them only is gone (it was declared
// in a block that has ended).
fn vc_join(a: i64, b: i64) (r: i64)
{
    let pa: string = 0
    let pb: string = 0
    let i: i64 = 0
    let j: i64 = 0
    let m: i64 = 0
    let nb: i64 = 0
    let q: i64 = 0
    let found: i64 = 0
    let s: i64 = 0
    let k: i64 = 0
    let ha: i64 = 0
    let hb: i64 = 0
    let h: i64 = 0
    mut pa = __mem_load(a + 8)
    mut pb = __mem_load(b + 8)
    mut r = 0
    if vc_is(pa, "false") == 1 {
        mut r = vc_load(b)
    } else {
    if vc_is(pb, "false") == 1 {
        mut r = vc_load(a)
    } else {
        mut r = vc_load(a)
        mut nb = __mem_load(b)
        mut m = 0
        while i < g_vc_n {
            mut found = 0 - 1
            mut j = 0
            while j < nb {
                mut q = b + 272 + j * 40
                if my_str_eq(__mem_load(q), __mem_load(g_vc_vn + i * 8)) == 1 && __mem_load(q + 8) == __mem_load(g_vc_vs + i * 8) {
                    mut found = q
                }
                mut j = j + 1
            }
            if found >= 0 {
                mut s = __mem_load(g_vc_vs + i * 8)
                if s == 3 { mut s = 1 }
                __mem_store(g_vc_vn + m * 8, __mem_load(g_vc_vn + i * 8))
                __mem_store(g_vc_vs + m * 8, __mem_load(g_vc_vs + i * 8))
                __mem_store(g_vc_vy + m * 8, __mem_load(g_vc_vy + i * 8))
                __mem_store(g_vc_vt + m * 8, vc_ite(s, pa, __mem_load(g_vc_vt + i * 8), __mem_load(found + 16)))
                if __mem_load(g_vc_vs + i * 8) == 3 {
                    __mem_store(g_vc_vl + m * 8, vc_ite(1, pa, __mem_load(g_vc_vl + i * 8), __mem_load(found + 24)))
                } else {
                    __mem_store(g_vc_vl + m * 8, 0)
                }
                mut m = m + 1
            }
            mut i = i + 1
        }
        mut g_vc_n = m
        while k < 32 {
            mut ha = __mem_load(a + 16 + k * 8)
            mut hb = __mem_load(b + 16 + k * 8)
            mut h = ha
            if ha != hb {
                if ha == 1 || hb == 1 {
                    mut h = 1
                } else {
                    mut h = vc_ite(4, pa, vc_heap_name(ha, k), vc_heap_name(hb, k)) + 0
                }
            }
            __mem_store(g_vc_heap + k * 8, h)
            mut k = k + 1
        }
        mut g_vc_pc = vc_or(pa, pb)
    }
    }
}

// The states of the list l (two words each: the state, the next) joined
// with the state now.
fn vc_join_list(l: i64) (r: i64)
{
    let s: i64 = 0
    mut r = 0
    while l > 0 {
        mut s = vc_save()
        mut r = vc_join(s, __mem_load(l))
        mut l = __mem_load(l + 8)
    }
}

// The state now in front of the list l.
fn vc_push_state(l: i64) (r: i64)
{
    mut r = vc_alloc(16)
    __mem_store(r, vc_save())
    __mem_store(r + 8, l)
}

// --- what a loop changes ----------------------------------------------------

// 1 for a builtin or a function that changes no memory that the prover
// follows.
fn vc_pure(name: string) (r: i64)
{
    mut r = 0
    if dfvm_is_print_name(name + 0) > 0 { mut r = 1 }
    if my_str_eq(name, "__byte_load") + my_str_eq(name, "__mem_load") + my_str_eq(name, "__malloc") > 0 { mut r = 1 }
    if my_str_eq(name, "__f64_bits") + my_str_eq(name, "__f64_from_bits") + my_str_eq(name, "__clock_ns") > 0 { mut r = 1 }
    if __byte_load(name, 0) == 95 && __byte_load(name, 1) == 95 && __byte_load(name, 2) == 115 {
        if __byte_load(name, 3) == 116 && __byte_load(name, 4) == 114 && __byte_load(name, 5) == 95 {
            // __str_...
            mut r = 1
        }
    }
    if eg_mget(g_ck_vars, str_hash(name)) >= 0 { mut r = 1 }
}

fn vc_eff_name(name: string) (r: i64)
{
    if g_vc_effn < 4096 {
        __mem_store(g_vc_eff + g_vc_effn * 8, name)
        mut g_vc_effn = g_vc_effn + 1
    }
    mut r = 0
}

// What the syntax tree nd may change: the names of the variables that it
// sets (g_vc_eff), and g_vc_effh 1 when it may change memory.
fn vc_eff(nd: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    let id: i64 = 0
    mut r = 0
    while nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == 20 {
            mut r = vc_eff(ast_field(nd, g_ast_a))
            mut nd = ast_field(nd, g_ast_b)
        } else {
            if k == 1 || k == 2 || k == 3 || k == 26 || k == 36 || k == 15 || k == 16 || k == 27 || k == 19 || k == 24 {
                mut k = 0
            } else {
            if k == 4 {
                if vc_pure(ast_field(nd, g_ast_val)) == 0 { mut g_vc_effh = 1 }
                mut r = vc_eff(ast_field(nd, g_ast_a))
            } else {
            if k == 10 {
                if ast_field(nd, g_ast_c) == 1 { mut r = vc_eff_name(ast_field(nd, g_ast_val)) }
                mut r = vc_eff(ast_field(nd, g_ast_b))
            } else {
            if k == 13 {
                mut r = vc_eff_name(ast_field(nd, g_ast_val))
                mut r = vc_eff(ast_field(nd, g_ast_a))
                mut r = vc_eff(ast_field(nd, g_ast_b))
                mut r = vc_eff(ast_field(nd, g_ast_c))
            } else {
            if k == 12 {
                mut r = vc_eff(ast_field(nd, g_ast_a))
                mut r = vc_eff(ast_field(nd, g_ast_b))
            } else {
            if k == 17 {
                mut r = vc_eff(ast_field(nd, g_ast_a))
                mut w = ast_field(nd, g_ast_b)
                while w > 0 {
                    mut r = vc_eff(ast_field(ast_field(w, g_ast_a), g_ast_b))
                    mut w = ast_field(w, g_ast_b)
                }
            } else {
            if k == 32 {
                mut g_vc_effh = 1
                if ast_field(nd, g_ast_val) != 1 {
                    mut w = ast_field(nd, g_ast_a)
                    while w > 0 {
                        mut id = ast_field(w, g_ast_a)
                        mut r = vc_eff_name(ast_field(id, g_ast_val))
                        mut w = ast_field(w, g_ast_b)
                    }
                }
                mut r = vc_eff(ast_field(nd, g_ast_b))
            } else {
            if k == 5 || k == 8 || k == 30 || k == 11 || k == 31 {
                mut r = vc_eff(ast_field(nd, g_ast_a))
                mut r = vc_eff(ast_field(nd, g_ast_b))
                if k == 11 || k == 31 { mut r = vc_eff(ast_field(nd, g_ast_c)) }
            } else {
            if k == 6 || k == 7 || k == 14 || k == 29 || k == 33 || k == 35 || k == 42 || k == 43 || k == 45 {
                mut r = vc_eff(ast_field(nd, g_ast_a))
            } else {
                // a store, a yield, a channel, a struct value, ...
                mut g_vc_effh = 1
                if k == 9 || k == 34 {
                    mut r = vc_eff(ast_field(nd, g_ast_a))
                    mut r = vc_eff(ast_field(nd, g_ast_b))
                }
            }
            }
            }
            }
            }
            }
            }
            }
            }
            mut nd = 0
        }
    }
}

// The values that the loop of body (with its condition cond) may change
// are not known at its head.
fn vc_loop_havoc(cond: i64, body: i64) (r: i64)
{
    let i: i64 = 0
    let v: i64 = 0
    let t: i64 = 0
    let u: string = 0
    mut g_vc_effn = 0
    mut g_vc_effh = 0
    mut r = vc_eff(cond)
    mut r = vc_eff(body)
    while i < g_vc_effn {
        mut v = vc_var(__mem_load(g_vc_eff + i * 8))
        if v >= 0 {
            mut t = __mem_load(g_vc_vy + v * 8)
            mut u = vc_unknown(t)
            mut r = vc_set(__mem_load(g_vc_vn + v * 8), t, u, g_vc_len)
        }
        mut i = i + 1
    }
    if g_vc_effh == 1 { mut r = vc_havoc() }
}

// --- expressions ------------------------------------------------------------

// The value of the expression nd (of a slice its address, and its length
// in g_vc_len), with the claims of what it computes.
fn vc_expr(nd: i64) (r: string)
{
    let k: i64 = 0
    let t: i64 = 0
    let a: i64 = 0
    let i: i64 = 0
    mut r = 0
    if nd <= 0 {
        mut r = "#x0000000000000000"
    } else {
    mut k = ast_field(nd, g_ast_kind)
    mut t = ty_at(nd)
    mut a = ast_field(nd, g_ast_a)
    if k == 1 {
        if a == 1 || t == TY_BOOL {
            mut r = "false"
            if ast_field(nd, g_ast_val) != 0 { mut r = "true" }
        } else {
            mut r = vc_lit(ast_field(nd, g_ast_val))
        }
    }
    if k == 3 {
        mut i = vc_var(ast_field(nd, g_ast_val))
        if i >= 0 {
            mut r = __mem_load(g_vc_vt + i * 8)
            mut g_vc_len = __mem_load(g_vc_vl + i * 8)
        } else {
            mut r = vc_unknown(t)
        }
    }
    if k == 5 { mut r = vc_binop(nd) }
    if k == 6 { mut r = vc_unop(nd) }
    if k == 4 { mut r = vc_call(nd) }
    if k == 7 { mut r = vc_field(nd) }
    if k == 8 { mut r = vc_index(nd) }
    if k == 31 { mut r = vc_part(nd) }
    if k == 33 { mut r = vc_conv(nd) }
    if k == 43 { mut r = vc_try(nd) }
    if k == 29 {
        mut r = vc_expr(a)
        mut g_vc_len = r
        mut r = vc_decl(1)
    }
    if k == 30 {
        mut r = vc_expr(a)
        mut g_vc_len = vc_expr(ast_field(nd, g_ast_b))
    }
    if k == 44 { mut r = vc_slice_lit(nd) }
    if r == 0 {
        // not followed: a float, a string, a struct, an address, ...
        if k != 26 && k != 2 && k != 27 && k != 38 { mut i = vc_havoc() }
        mut r = vc_unknown(t)
    }
    }
}

// [a, b, c]: new memory, at an address that is not known, with the
// values.
fn vc_slice_lit(nd: i64) (r: string)
{
    let w: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let n: i64 = 0
    let v: string = 0
    let h: string = 0
    mut c = ty_at(nd)
    mut k = vc_class(c)
    mut r = vc_decl(1)
    mut w = ast_field(nd, g_ast_a)
    while w > 0 {
        mut v = vc_expr(ast_field(w, g_ast_a))
        if k > 0 {
            mut h = vc_def(4, "store", vc_heap_now(k), vc_addr(c, r, vc_lit(n)), vc_cut(v, ty_of(c)))
            __mem_store(g_vc_heap + k * 8, h)
        }
        mut n = n + 1
        mut w = ast_field(w, g_ast_b)
    }
    mut g_vc_len = vc_lit(n)
}

// a && b and a || b: b is computed on the path where it is (but in a
// kernel fn, which computes both).
fn vc_logic(nd: i64, op: i64) (r: string)
{
    let x: string = 0
    let y: string = 0
    let pc: string = 0
    mut x = vc_expr(ast_field(nd, g_ast_a))
    mut pc = g_vc_pc
    if g_vc_kern == 0 {
        if op == 9798 {
            mut r = vc_assume(x)
        } else {
            mut r = vc_assume(vc_not(x))
        }
    }
    mut y = vc_expr(ast_field(nd, g_ast_b))
    mut g_vc_pc = pc
    if op == 9798 {
        mut r = vc_and(x, y)
    } else {
        mut r = vc_or(x, y)
    }
}

fn vc_binop(nd: i64) (r: string)
{
    let op: i64 = 0
    let ta: i64 = 0
    let tb: i64 = 0
    let x: string = 0
    let y: string = 0
    let u: i64 = 0
    let e: i64 = 0
    let line: i64 = 0
    mut op = ast_field(nd, g_ast_val)
    mut line = ast_line(nd)
    if op == 9798 || op == 31870 {
        mut r = vc_logic(nd, op)
    } else {
    mut ta = ty_at(ast_field(nd, g_ast_a))
    mut tb = ty_at(ast_field(nd, g_ast_b))
    mut x = vc_expr(ast_field(nd, g_ast_a))
    mut y = vc_expr(ast_field(nd, g_ast_b))
    mut r = 0
    if ty_is_float(ta) + ty_is_float(tb) > 0 || (ta == TY_STR && tb == TY_STR) || code_is_wide(ta) + code_is_wide(tb) > 0 {
        mut r = vc_unknown(ty_at(nd))
    } else {
    if ta == TY_BOOL || tb == TY_BOOL {
        if op == 38 { mut r = vc_def(2, "and", x, y, 0) }
        if op == 124 { mut r = vc_def(2, "or", x, y, 0) }
        if op == 94 { mut r = vc_def(2, "xor", x, y, 0) }
        if op == 15677 { mut r = vc_def(2, "=", x, y, 0) }
        if op == 8645 { mut r = vc_def(2, "distinct", x, y, 0) }
    } else {
        if ta == TY_U64 || tb == TY_U64 { mut u = 1 }
        if op == 43 { mut r = vc_def(1, "bvadd", x, y, 0) }
        if op == 45 { mut r = vc_def(1, "bvsub", x, y, 0) }
        if op == 42 { mut r = vc_def(1, "bvmul", x, y, 0) }
        if op == 47 || op == 37 {
            if ast_field(ast_field(nd, g_ast_b), g_ast_kind) != 1 {
                mut e = vc_claim(vc_def(2, "distinct", y, "#x0000000000000000", 0), line, "divisor not 0", 0, 0, nd)
            }
            if op == 47 && u == 1 { mut r = vc_def(1, "bvudiv", x, y, 0) }
            if op == 47 && u == 0 { mut r = vc_def(1, "bvsdiv", x, y, 0) }
            if op == 37 && u == 1 { mut r = vc_def(1, "bvurem", x, y, 0) }
            if op == 37 && u == 0 { mut r = vc_def(1, "bvsrem", x, y, 0) }
        }
        if op == 38 { mut r = vc_def(1, "bvand", x, y, 0) }
        if op == 124 { mut r = vc_def(1, "bvor", x, y, 0) }
        if op == 94 { mut r = vc_def(1, "bvxor", x, y, 0) }
        if op == 15420 || op == 15854 {
            mut y = vc_def(1, "bvand", y, "#x000000000000003f", 0)
            if op == 15420 { mut r = vc_def(1, "bvshl", x, y, 0) }
            if op == 15854 && ta == TY_U64 { mut r = vc_def(1, "bvlshr", x, y, 0) }
            if op == 15854 && ta != TY_U64 { mut r = vc_def(1, "bvashr", x, y, 0) }
        }
        if op == 60 && u == 1 { mut r = vc_def(2, "bvult", x, y, 0) }
        if op == 60 && u == 0 { mut r = vc_def(2, "bvslt", x, y, 0) }
        if op == 62 && u == 1 { mut r = vc_def(2, "bvugt", x, y, 0) }
        if op == 62 && u == 0 { mut r = vc_def(2, "bvsgt", x, y, 0) }
        if op == 15485 && u == 1 { mut r = vc_def(2, "bvule", x, y, 0) }
        if op == 15485 && u == 0 { mut r = vc_def(2, "bvsle", x, y, 0) }
        if op == 15997 && u == 1 { mut r = vc_def(2, "bvuge", x, y, 0) }
        if op == 15997 && u == 0 { mut r = vc_def(2, "bvsge", x, y, 0) }
        if op == 15677 { mut r = vc_def(2, "=", x, y, 0) }
        if op == 8645 { mut r = vc_def(2, "distinct", x, y, 0) }
    }
    }
    if r == 0 { mut r = vc_unknown(ty_at(nd)) }
    }
}

fn vc_unop(nd: i64) (r: string)
{
    let op: i64 = 0
    let x: string = 0
    mut op = ast_field(nd, g_ast_val)
    mut x = vc_expr(ast_field(nd, g_ast_a))
    mut r = 0
    if ty_is_float(ty_at(nd)) == 0 {
        if op == 45 { mut r = vc_def(1, "bvneg", x, 0, 0) }
        if op == 33 || op == 126 {
            if ty_at(nd) == TY_BOOL {
                mut r = vc_not(x)
            } else {
                mut r = vc_def(1, "bvnot", x, 0, 0)
            }
        }
    }
    if r == 0 { mut r = vc_unknown(ty_at(nd)) }
}

// s.len and s.ptr of a slice; another field is not known.
fn vc_field(nd: i64) (r: string)
{
    let p: string = 0
    let name: string = 0
    mut name = ast_field(nd, g_ast_val)
    mut p = vc_expr(ast_field(nd, g_ast_a))
    if code_is_slice(ty_at(ast_field(nd, g_ast_a))) == 1 && my_str_eq(name, "len") == 1 {
        mut r = g_vc_len
    } else {
        if code_is_slice(ty_at(ast_field(nd, g_ast_a))) == 1 && my_str_eq(name, "ptr") == 1 {
            mut r = p
        } else {
            mut r = vc_unknown(ty_at(nd))
        }
    }
}

// s[i]: the claim that i is inside s, and the element.
fn vc_index(nd: i64) (r: string)
{
    let c: i64 = 0
    let p: string = 0
    let n: string = 0
    let i: string = 0
    let e: i64 = 0
    mut c = ty_at(ast_field(nd, g_ast_a))
    mut p = vc_expr(ast_field(nd, g_ast_a))
    mut n = g_vc_len
    if n == 0 { mut n = vc_decl(1) }
    mut i = vc_expr(ast_field(nd, g_ast_b))
    if code_is_slice(c) == 1 {
        mut e = vc_claim(vc_def(2, "bvult", i, n, 0), ast_line(nd), "index inside the slice", 0, 0, nd)
        mut r = vc_elem(c, p, i, ty_at(nd))
    } else {
        mut r = vc_unknown(ty_at(nd))
    }
}

// s[a..b]: the claims a <= b <= s.len, and the part.
fn vc_part(nd: i64) (r: string)
{
    let c: i64 = 0
    let p: string = 0
    let n: string = 0
    let lo: string = 0
    let hi: string = 0
    let e: i64 = 0
    mut c = ty_at(ast_field(nd, g_ast_a))
    mut p = vc_expr(ast_field(nd, g_ast_a))
    mut n = g_vc_len
    if n == 0 { mut n = vc_decl(1) }
    mut lo = "#x0000000000000000"
    mut hi = n
    if ast_field(nd, g_ast_b) > 0 { mut lo = vc_expr(ast_field(nd, g_ast_b)) }
    if ast_field(nd, g_ast_c) > 0 { mut hi = vc_expr(ast_field(nd, g_ast_c)) }
    mut e = vc_claim(vc_def(2, "bvule", hi, n, 0), ast_line(nd), "end of the part inside the slice", 0, 0, nd)
    mut e = vc_claim(vc_def(2, "bvule", lo, hi, 0), ast_line(nd), "part that starts before its end", 0, 0, nd)
    if code_is_slice(c) == 1 {
        mut r = vc_addr(c, p, lo)
    } else {
        mut r = vc_decl(1)
    }
    mut g_vc_len = vc_def(1, "bvsub", hi, lo, 0)
}

// A value on its way into a place of another type (node 33).
fn vc_conv(nd: i64) (r: string)
{
    let x: string = 0
    let from: i64 = 0
    let to: i64 = 0
    mut from = ty_at(ast_field(nd, g_ast_a))
    mut to = ty_at(nd)
    mut x = vc_expr(ast_field(nd, g_ast_a))
    mut r = 0
    if ty_is_int(to) == 1 {
        if ty_is_int(from) == 1 { mut r = vc_cut(x, to) }
        if from == TY_BOOL { mut r = vc_ite(1, x, "#x0000000000000001", "#x0000000000000000") }
    }
    if r == 0 { mut r = vc_unknown(to) }
}

// e?: when e is an Err, the function returns it; its ensures hold there.
// Whether it is and what Ok holds are not known.
fn vc_try(nd: i64) (r: string)
{
    let x: string = 0
    let err: string = 0
    let s: i64 = 0
    let e: i64 = 0
    mut x = vc_expr(ast_field(nd, g_ast_a))
    mut err = vc_decl(2)
    mut s = vc_save()
    mut e = vc_assume(err)
    if g_vc_rets > 0 {
        mut x = vc_unknown(extract_type(g_vc_rets))
        mut e = vc_set(extract_name(g_vc_rets), extract_type(g_vc_rets), x, g_vc_len)
    }
    mut e = vc_exit(ast_line(nd), " (at the ? of line ")
    mut e = vc_load(s)
    mut e = vc_assume(vc_not(err))
    mut r = vc_unknown(ty_at(nd))
}

// --- calls ------------------------------------------------------------------

fn vc_call(nd: i64) (r: string)
{
    let name: string = 0
    let f: i64 = 0
    let args: i64 = 0
    let e: string = 0
    mut name = ast_field(nd, g_ast_val)
    mut f = eg_mget(g_ck_fns, str_hash(name))
    mut r = 0
    if f > 0 {
        if ast_field(f, g_ast_kind) == 19 { mut r = vc_call_fn(nd, f) }
    }
    if r == 0 {
        mut args = ast_field(nd, g_ast_a)
        while args > 0 {
            mut e = vc_expr(ast_field(args, g_ast_a))
            mut args = ast_field(args, g_ast_b)
        }
        if vc_pure(name) == 0 { mut f = vc_havoc() }
        if ty_at(nd) == TY_NONE {
            mut r = "#x0000000000000000"
        } else {
            mut r = vc_unknown(ty_at(nd))
        }
    }
}

// A call of the function f of the program: its requires is a claim here,
// its ensures holds after it; the memory is not known after it.  Its
// contracts are computed with its parameters as the arguments, its results
// as new values, and a parameter that it changes as a value not known.
// The results go to g_vc_rs (two words each); the first one is given.
fn vc_call_fn(nd: i64, f: i64) (r: string)
{
    let args: i64 = 0
    let p: i64 = 0
    let vals: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let cs: i64 = 0
    let c: i64 = 0
    let caller: i64 = 0
    let t: string = 0
    let e: i64 = 0
    let line: i64 = 0
    let ty: i64 = 0
    mut line = ast_line(nd)
    mut vals = vc_alloc(16 * 64)
    mut args = ast_field(nd, g_ast_a)
    while args > 0 {
        if n < 64 {
            __mem_store(vals + n * 16, vc_expr(ast_field(args, g_ast_a)))
            __mem_store(vals + n * 16 + 8, g_vc_len)
            mut n = n + 1
        }
        mut args = ast_field(args, g_ast_b)
    }
    mut cs = 0
    if f < g_ast_cap { mut cs = __mem_load(g_fn_contract + f * 8) }
    mut caller = vc_save()
    mut g_vc_n = 0
    mut p = ast_field(f, g_ast_a)
    mut i = 0
    while p > 0 {
        mut ty = extract_type(p)
        if i < n {
            mut e = vc_set(extract_name(p), ty, vc_cut(__mem_load(vals + i * 16), ty), __mem_load(vals + i * 16 + 8))
        } else {
            mut t = vc_unknown(ty)
            mut e = vc_set(extract_name(p), ty, t, g_vc_len)
        }
        mut i = i + 1
        mut p = extract_next(p)
    }
    // the requires, and the old values
    mut g_vc_quiet = g_vc_quiet + 1
    mut c = cs
    while c > 0 {
        if ast_field(c, g_ast_val) == 1 {
            mut t = vc_expr(ast_field(c, g_ast_a))
            mut g_vc_quiet = g_vc_quiet - 1
            mut e = vc_claim(t, line, vc_cat("requires of ", ast_field(f, g_ast_val)), vc_cat3(" (line ", vc_dec(line_of(ast_line(c))), ")"), 1, c)
            mut g_vc_quiet = g_vc_quiet + 1
            mut e = vc_assume(t)
        }
        if ast_field(c, g_ast_val) == 6 { mut e = vc_stmt(ast_field(c, g_ast_a)) }
        mut c = ast_field(c, g_ast_b)
    }
    // the call
    if vc_fn_pure(f) == 0 { mut e = vc_havoc() }
    mut g_vc_effn = 0
    mut g_vc_effh = 0
    mut e = vc_eff(ast_field(f, g_ast_c))
    mut i = 0
    while i < g_vc_effn {
        mut e = vc_var(__mem_load(g_vc_eff + i * 8))
        if e >= 0 {
            mut ty = __mem_load(g_vc_vy + e * 8)
            mut t = vc_unknown(ty)
            mut e = vc_set(__mem_load(g_vc_vn + e * 8), ty, t, g_vc_len)
        }
        mut i = i + 1
    }
    mut p = ast_field(f, g_ast_b)
    mut i = 0
    while p > 0 {
        mut ty = extract_type(p)
        mut t = vc_unknown(ty)
        if i < 8 {
            __mem_store(g_vc_rs + i * 16, t)
            __mem_store(g_vc_rs + i * 16 + 8, g_vc_len)
        }
        mut e = vc_set(extract_name(p), ty, t, g_vc_len)
        mut i = i + 1
        mut p = extract_next(p)
    }
    // the ensures
    mut c = cs
    while c > 0 {
        if ast_field(c, g_ast_val) == 2 { mut e = vc_assume(vc_expr(ast_field(c, g_ast_a))) }
        mut c = ast_field(c, g_ast_b)
    }
    mut g_vc_quiet = g_vc_quiet - 1
    // back to the variables of the caller, on the path as it is now
    mut t = g_vc_pc
    mut i = vc_alloc(8 * 32)
    mut e = 0
    while e < 32 {
        __mem_store(i + e * 8, __mem_load(g_vc_heap + e * 8))
        mut e = e + 1
    }
    mut e = vc_load(caller)
    mut g_vc_pc = t
    mut e = 0
    while e < 32 {
        __mem_store(g_vc_heap + e * 8, __mem_load(i + e * 8))
        mut e = e + 1
    }
    mut r = "#x0000000000000000"
    if ast_field(f, g_ast_b) > 0 {
        mut r = __mem_load(g_vc_rs)
        mut g_vc_len = __mem_load(g_vc_rs + 8)
    }
}

// 1 when the function f changes no memory: it stores nothing and calls
// only builtins that do not.
fn vc_fn_pure(f: i64) (r: i64)
{
    let e: i64 = 0
    mut g_vc_effn = 0
    mut g_vc_effh = 0
    mut e = vc_eff(ast_field(f, g_ast_c))
    mut r = 1 - g_vc_effh
}

// --- statements -------------------------------------------------------------

fn vc_stmt(nd: i64) (r: i64)
{
    let k: i64 = 0
    let cur: i64 = 0
    let one: i64 = 0
    let t: string = 0
    mut r = 0
    if nd > 0 {
    mut k = ast_field(nd, g_ast_kind)
    if k == 20 {
        mut cur = nd
        while cur > 0 {
            if ast_field(cur, g_ast_kind) == 20 {
                mut one = ast_field(cur, g_ast_a)
                mut cur = ast_field(cur, g_ast_b)
            } else {
                mut one = cur
                mut cur = 0
            }
            if one > 0 { mut r = vc_stmt(one) }
        }
    } else {
    if k == 10 {
        mut r = vc_let(nd)
    } else {
    if k == 9 {
        mut r = vc_store(nd)
    } else {
    if k == 11 {
        mut r = vc_if(nd)
    } else {
    if k == 12 {
        mut r = vc_while(nd)
    } else {
    if k == 13 {
        mut r = vc_for(nd)
    } else {
    if k == 14 {
        if ast_field(nd, g_ast_a) > 0 && g_vc_rets > 0 {
            mut t = vc_expr(ast_field(nd, g_ast_a))
            mut r = vc_set(extract_name(g_vc_rets), extract_type(g_vc_rets), vc_cut(t, extract_type(g_vc_rets)), g_vc_len)
        }
        mut r = vc_exit(ast_line(nd), " (at the return of line ")
        mut g_vc_pc = "false"
    } else {
    if k == 15 {
        mut g_vc_brk = vc_push_state(g_vc_brk)
        mut g_vc_pc = "false"
    } else {
    if k == 16 {
        mut g_vc_cont = vc_push_state(g_vc_cont)
        mut g_vc_pc = "false"
    } else {
    if k == 17 {
        mut r = vc_match(nd)
    } else {
    if k == 42 {
        mut r = vc_stmt(ast_field(nd, g_ast_a))
    } else {
    if k == 45 {
        if ast_field(nd, g_ast_val) == 4 {
            mut t = vc_expr(ast_field(nd, g_ast_a))
            mut r = vc_claim(t, ast_line(nd), "assert", 0, 0, nd)
            mut r = vc_assume(t)
        }
    } else {
    if k == 32 {
        mut r = vc_multi(nd)
    } else {
    if k == 19 || k == 24 || k == 27 {
        mut r = 0
    } else {
        mut t = vc_expr(nd)
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
    }
}

// let NAME = VALUE, and mut NAME = VALUE (c 1).
fn vc_let(nd: i64) (r: i64)
{
    let name: string = 0
    let t: i64 = 0
    let v: string = 0
    let i: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    mut t = ast_field(nd, g_ast_a)
    if ast_field(nd, g_ast_c) == 1 {
        mut i = vc_var(name)
        mut t = TY_ANY
        if i >= 0 { mut t = __mem_load(g_vc_vy + i * 8) }
        if t == TY_ANY { mut t = ty_at(ast_field(nd, g_ast_b)) }
    }
    if ast_field(nd, g_ast_b) > 0 {
        mut v = vc_expr(ast_field(nd, g_ast_b))
    } else {
        mut v = vc_zero(t)
    }
    if ast_field(nd, g_ast_c) == 1 && vc_var(name) < 0 && glob_lookup(name) >= 0 {
        // a global
        mut r = 0
    } else {
        if vc_sort_of(t) == 1 { mut v = vc_cut(v, t) }
        mut r = vc_set(name, t, v, g_vc_len)
    }
}

// mut PLACE = VALUE for an element, a field or what lies at an address.
fn vc_store(nd: i64) (r: i64)
{
    let p: i64 = 0
    let c: i64 = 0
    let k: i64 = 0
    let base: string = 0
    let n: string = 0
    let i: string = 0
    let v: string = 0
    let h: string = 0
    let e: i64 = 0
    mut p = ast_field(nd, g_ast_a)
    mut r = 0
    if ast_field(p, g_ast_kind) == 8 && code_is_slice(ty_at(ast_field(p, g_ast_a))) == 1 {
        mut c = ty_at(ast_field(p, g_ast_a))
        mut base = vc_expr(ast_field(p, g_ast_a))
        mut n = g_vc_len
        if n == 0 { mut n = vc_decl(1) }
        mut i = vc_expr(ast_field(p, g_ast_b))
        mut e = vc_claim(vc_def(2, "bvult", i, n, 0), ast_line(nd), "index inside the slice", 0, 0, p)
        mut v = vc_expr(ast_field(nd, g_ast_b))
        mut k = vc_class(c)
        if k > 0 {
            mut h = vc_def(4, "store", vc_heap_now(k), vc_addr(c, base, i), vc_cut(v, ty_of(c)))
            __mem_store(g_vc_heap + k * 8, h)
        }
    } else {
        mut v = vc_expr(ast_field(nd, g_ast_b))
        mut k = ast_field(p, g_ast_kind)
        if k != 7 || ty_kind(ty_at(ast_field(p, g_ast_a))) == TYK_PTR || ty_at(ast_field(p, g_ast_a)) == TY_I64 {
            // memory that the prover does not follow
            mut e = vc_havoc()
        }
    }
}

// let (a, b) = CALL and mut (a, b) = CALL.
fn vc_multi(nd: i64) (r: i64)
{
    let b: i64 = 0
    let f: i64 = 0
    let w: i64 = 0
    let id: i64 = 0
    let i: i64 = 0
    let t: string = 0
    let ty: i64 = 0
    let p: i64 = 0
    let known: i64 = 0
    mut b = ast_field(nd, g_ast_b)
    mut r = 0
    if ast_field(b, g_ast_kind) == 4 {
        mut f = eg_mget(g_ck_fns, str_hash(ast_field(b, g_ast_val)))
        if f > 0 {
            if ast_field(f, g_ast_kind) == 19 { mut known = 1 }
        }
    }
    mut t = vc_expr(b)
    mut w = ast_field(nd, g_ast_a)
    if known == 1 { mut p = ast_field(f, g_ast_b) }
    while w > 0 {
        mut id = ast_field(w, g_ast_a)
        mut ty = TY_ANY
        if p > 0 { mut ty = extract_type(p) }
        if my_str_eq(ast_field(id, g_ast_val), "_") == 0 {
            if known == 1 && i < 8 {
                mut r = vc_set(ast_field(id, g_ast_val), ty, __mem_load(g_vc_rs + i * 16), __mem_load(g_vc_rs + i * 16 + 8))
            } else {
                mut t = vc_unknown(ty)
                mut r = vc_set(ast_field(id, g_ast_val), ty, t, g_vc_len)
            }
        }
        if p > 0 { mut p = extract_next(p) }
        mut i = i + 1
        mut w = ast_field(w, g_ast_b)
    }
}

fn vc_if(nd: i64) (r: i64)
{
    let c: string = 0
    let s0: i64 = 0
    let st: i64 = 0
    let pc: string = 0
    mut c = vc_expr(ast_field(nd, g_ast_a))
    mut pc = g_vc_pc
    mut s0 = vc_save()
    mut r = vc_assume(c)
    mut r = vc_stmt(ast_field(nd, g_ast_b))
    mut st = vc_save()
    mut r = vc_load(s0)
    mut r = vc_assume(vc_not(c))
    mut r = vc_stmt(ast_field(nd, g_ast_c))
    mut r = vc_join(st, vc_save())
}

// match: the arms in their order; an arm of a number, a char or a bool
// is taken when the value is that one, an arm of a string or a variant
// when the prover does not know.
fn vc_match(nd: i64) (r: i64)
{
    let s: string = 0
    let w: i64 = 0
    let c: i64 = 0
    let what: i64 = 0
    let rest: string = 0
    let cond: string = 0
    let s0: i64 = 0
    let ends: i64 = 0
    let tv: i64 = 0
    let s2: string = 0
    mut s = vc_expr(ast_field(nd, g_ast_a))
    mut tv = ty_at(ast_field(nd, g_ast_a))
    mut s0 = vc_save()
    mut rest = g_vc_pc
    mut w = ast_field(nd, g_ast_b)
    while w > 0 {
        mut c = ast_field(w, g_ast_a)
        mut what = ast_field(c, g_ast_c)
        mut r = vc_load(s0)
        mut g_vc_pc = rest
        mut cond = 0
        if what > 0 && (ty_is_int(tv) == 1 || tv == TY_BOOL) && ty_at(what) != TY_STR {
            mut cond = vc_def(2, "=", s, vc_expr(what), 0)
        }
        if what == 0 && my_str_eq(ast_field(c, g_ast_val), "_") == 1 { mut cond = "true" }
        if cond == 0 { mut cond = vc_decl(2) }
        mut r = vc_assume(cond)
        if ast_field(c, g_ast_a) != 0 {
            mut s2 = vc_unknown(ty_at(c))
            mut r = vc_set(ast_field(c, g_ast_a), ty_at(c), s2, g_vc_len)
        }
        mut r = vc_stmt(ast_field(c, g_ast_b))
        mut ends = vc_push_state(ends)
        mut rest = vc_and(rest, vc_not(cond))
        mut w = ast_field(w, g_ast_b)
    }
    // no arm
    mut r = vc_load(s0)
    mut g_vc_pc = rest
    mut r = vc_join_list(ends)
}

// The invariants of the list c: claims (what 1) or what the path holds
// (what 0).
fn vc_invariants(c: i64, what: i64, more: string) (r: i64)
{
    let t: string = 0
    let q: i64 = 0
    mut r = 0
    while c > 0 {
        if ast_field(c, g_ast_val) == 3 {
            mut q = g_vc_quiet
            if what == 1 { mut g_vc_quiet = 1 }
            mut t = vc_expr(ast_field(c, g_ast_a))
            mut g_vc_quiet = q
            if what == 1 {
                mut r = vc_claim(t, ast_line(c), "invariant", more, 0, c)
            } else {
                mut r = vc_assume(t)
            }
        }
        mut c = ast_field(c, g_ast_b)
    }
}

// while COND invariant I { BODY }: I before the first turn; at the head
// what the loop changes is not known, and I and COND hold in the body;
// I again after each turn and at each continue; behind the loop not COND
// (or a break).
fn vc_while(nd: i64) (r: i64)
{
    let inv: i64 = 0
    let c: string = 0
    let out: i64 = 0
    let brk: i64 = 0
    let cont: i64 = 0
    let l: i64 = 0
    mut inv = ast_field(nd, g_ast_c)
    mut r = vc_invariants(inv, 1, " before the first turn")
    mut r = vc_loop_havoc(ast_field(nd, g_ast_a), ast_field(nd, g_ast_b))
    mut r = vc_invariants(inv, 0, 0)
    mut c = vc_expr(ast_field(nd, g_ast_a))
    mut out = vc_save()
    __mem_store(out + 8, vc_and(g_vc_pc, vc_not(c)))
    mut r = vc_assume(c)
    mut brk = g_vc_brk
    mut cont = g_vc_cont
    mut g_vc_brk = 0
    mut g_vc_cont = 0
    mut r = vc_stmt(ast_field(nd, g_ast_b))
    mut r = vc_invariants(inv, 1, " after a turn")
    mut l = g_vc_cont
    while l > 0 {
        mut r = vc_load(__mem_load(l))
        mut r = vc_invariants(inv, 1, " after a turn")
        mut l = __mem_load(l + 8)
    }
    mut l = g_vc_brk
    mut g_vc_brk = brk
    mut g_vc_cont = cont
    mut r = vc_load(out)
    mut r = vc_join_list(l)
}

// for i in a..b: i is at least a (when the body does not set it) and
// below b in the body; for x in s: x is an element of s.
fn vc_for(nd: i64) (r: i64)
{
    let name: string = 0
    let a: string = 0
    let n: string = 0
    let p: string = 0
    let c: string = 0
    let out: i64 = 0
    let brk: i64 = 0
    let cont: i64 = 0
    let l: i64 = 0
    let i: string = 0
    let st: i64 = 0
    let code: i64 = 0
    let sets: i64 = 0
    let j: i64 = 0
    mut name = ast_field(nd, g_ast_val)
    if ast_field(nd, g_ast_b) == 0 {
        mut code = ty_at(ast_field(nd, g_ast_a))
        mut p = vc_expr(ast_field(nd, g_ast_a))
        mut n = g_vc_len
        mut r = vc_loop_havoc(0, ast_field(nd, g_ast_c))
        mut out = vc_save()
        mut i = vc_decl(1)
        mut r = vc_assume(vc_def(2, "bvult", i, n, 0))
        if code_is_slice(code) == 1 {
            mut r = vc_set(name, ty_of_value(ty_of(code)), vc_elem(code, p, i, ty_of_value(ty_of(code))), 0)
        }
    } else {
        mut a = vc_expr(ast_field(nd, g_ast_a))
        mut r = vc_set(name, TY_I64, a, 0)
        mut g_vc_effn = 0
        mut g_vc_effh = 0
        mut r = vc_eff(ast_field(nd, g_ast_c))
        while j < g_vc_effn {
            if my_str_eq(__mem_load(g_vc_eff + j * 8), name) == 1 { mut sets = 1 }
            mut j = j + 1
        }
        mut r = vc_loop_havoc(ast_field(nd, g_ast_b), ast_field(nd, g_ast_c))
        mut r = vc_set(name, TY_I64, vc_decl(1), 0)
        mut i = __mem_load(g_vc_vt + vc_var(name) * 8)
        if sets == 0 { mut r = vc_assume(vc_def(2, "bvsle", a, i, 0)) }
        mut c = vc_def(2, "bvslt", i, vc_expr(ast_field(nd, g_ast_b)), 0)
        mut out = vc_save()
        __mem_store(out + 8, vc_and(g_vc_pc, vc_not(c)))
        mut r = vc_assume(c)
    }
    mut brk = g_vc_brk
    mut cont = g_vc_cont
    mut g_vc_brk = 0
    mut g_vc_cont = 0
    mut r = vc_stmt(ast_field(nd, g_ast_c))
    mut l = g_vc_brk
    mut g_vc_brk = brk
    mut g_vc_cont = cont
    mut r = vc_load(out)
    mut r = vc_join_list(l)
}

// The ensures of the function at a way out (more: where it is, with the
// line from).
fn vc_exit(line: i64, more: string) (r: i64)
{
    let c: i64 = 0
    let t: string = 0
    let q: i64 = 0
    let w: string = 0
    mut r = 0
    mut c = g_vc_ens
    mut w = more
    if line > 0 { mut w = vc_cat3(more, vc_dec(line_of(line)), ")") }
    while c > 0 {
        if ast_field(c, g_ast_val) == 2 {
            mut q = g_vc_quiet
            mut g_vc_quiet = 1
            mut t = vc_expr(ast_field(c, g_ast_a))
            mut g_vc_quiet = q
            mut r = vc_claim(t, ast_line(c), "ensures", w, 0, c)
        }
        mut c = ast_field(c, g_ast_b)
    }
}

// --- functions and the program ----------------------------------------------

// 1 when the statements of nd hold an invariant or an assert.
fn vc_has_claims(nd: i64) (r: i64)
{
    let k: i64 = 0
    let w: i64 = 0
    mut r = 0
    while nd > 0 {
        mut k = ast_field(nd, g_ast_kind)
        if k == 20 {
            if vc_has_claims(ast_field(nd, g_ast_a)) == 1 { mut r = 1 }
            mut nd = ast_field(nd, g_ast_b)
        } else {
            if k == 45 { mut r = 1 }
            if k == 4 && my_str_eq(ast_field(nd, g_ast_val), "assert") == 1 { mut r = 1 }
            if k == 12 {
                if ast_field(nd, g_ast_c) > 0 { mut r = 1 }
                if vc_has_claims(ast_field(nd, g_ast_b)) == 1 { mut r = 1 }
            }
            if k == 11 {
                if vc_has_claims(ast_field(nd, g_ast_b)) + vc_has_claims(ast_field(nd, g_ast_c)) > 0 { mut r = 1 }
            }
            if k == 13 || k == 42 {
                if k == 13 { mut w = ast_field(nd, g_ast_c) } else { mut w = ast_field(nd, g_ast_a) }
                if vc_has_claims(w) == 1 { mut r = 1 }
            }
            if k == 17 {
                mut w = ast_field(nd, g_ast_b)
                while w > 0 {
                    if vc_has_claims(ast_field(ast_field(w, g_ast_a), g_ast_b)) == 1 { mut r = 1 }
                    mut w = ast_field(w, g_ast_b)
                }
            }
            mut nd = 0
        }
    }
}

// The name of the value of the parameter name of the function: |F:NAME|.
fn vc_pname(name: string) (r: string)
{
    mut r = vc_cat3(vc_cat("|", g_vc_fname), ":", vc_cat(name, "|"))
}

// One function: its claims, written after the values they need.  A
// function with no claim leaves nothing in the text.
fn vc_func(nd: i64) (r: i64)
{
    let start: i64 = 0
    let obs: i64 = 0
    let p: i64 = 0
    let ty: i64 = 0
    let name: string = 0
    let v: string = 0
    let n: string = 0
    let cs: i64 = 0
    let c: i64 = 0
    let e: i64 = 0
    let s: i64 = 0
    mut r = 0
    mut g_vc_fname = ast_field(nd, g_ast_val)
    mut g_vc_fnode = nd
    mut g_vc_rets = ast_field(nd, g_ast_b)
    mut g_vc_kern = is_kern_node(nd)
    mut cs = 0
    if nd < g_ast_cap { mut cs = __mem_load(g_fn_contract + nd * 8) }
    mut g_vc_ens = cs
    mut g_vc_full = 0
    if cs > 0 || vc_has_claims(ast_field(nd, g_ast_c)) == 1 { mut g_vc_full = 1 }
    mut start = g_vc_pos
    mut obs = g_vc_obs
    mut g_vc_n = 0
    mut g_vc_pc = "true"
    mut g_vc_brk = 0
    mut g_vc_cont = 0
    mut g_vc_quiet = 0
    mut g_vc_args = ""
    mut g_vc_args_n = 0
    while e < 32 {
        __mem_store(g_vc_heap + e * 8, 0)
        __mem_store(g_vc_heap0 + e * 8, 0)
        mut e = e + 1
    }
    mut e = vc_s("; ")
    mut e = vc_s(g_vc_fname)
    mut e = vc_ch(10)
    // the parameters: values of their own
    mut p = ast_field(nd, g_ast_a)
    while p > 0 {
        mut name = extract_name(p)
        mut ty = extract_type(p)
        if name != 0 {
            mut s = vc_sort_of(ty)
            mut v = vc_pname(name)
            mut e = vc_s("(declare-const ")
            mut e = vc_s(v)
            mut e = vc_ch(32)
            mut e = vc_s(vc_sort(s))
            mut e = vc_s(")\n")
            mut n = 0
            if s == 3 {
                mut n = vc_pname(vc_cat(name, ".len"))
                mut e = vc_s("(declare-const ")
                mut e = vc_s(n)
                mut e = vc_s(" (_ BitVec 64))\n")
                mut g_vc_args = vc_cat3(g_vc_args, " (sdec ", vc_cat(n, ")"))
            }
            if s == 1 && ty_is_int(ty) == 1 {
                mut g_vc_args = vc_cat3(g_vc_args, " (sdec ", vc_cat(v, ")"))
                if ty_bits(ty) < 64 { mut e = vc_assume(vc_def(2, "=", v, vc_cut(v, ty), 0)) }
            }
            if s == 2 { mut g_vc_args = vc_cat3(g_vc_args, " ", v) }
            mut e = vc_set(name, ty, v, n)
        }
        mut p = extract_next(p)
    }
    if my_str_eq(g_vc_args, "") == 0 { mut g_vc_args_n = 1 }
    // the requires hold, and the old values are kept
    mut c = cs
    while c > 0 {
        if ast_field(c, g_ast_val) == 1 { mut e = vc_assume(vc_expr(ast_field(c, g_ast_a))) }
        mut c = ast_field(c, g_ast_b)
    }
    mut c = cs
    while c > 0 {
        if ast_field(c, g_ast_val) == 6 { mut e = vc_stmt(ast_field(c, g_ast_a)) }
        mut c = ast_field(c, g_ast_b)
    }
    // the results start at 0
    mut p = g_vc_rets
    while p > 0 {
        if extract_name(p) != 0 {
            mut ty = extract_type(p)
            mut v = vc_zero(ty)
            mut e = vc_set(extract_name(p), ty, v, g_vc_len)
        }
        mut p = extract_next(p)
    }
    mut e = vc_stmt(ast_field(nd, g_ast_c))
    mut e = vc_exit(0, " (at the end)")
    if g_vc_obs == obs { mut g_vc_pos = start }
}

// The claims of every function of the program, in the order of the source.
fn vc_program() (r: i64)
{
    let hash: string = 0
    let list: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let fns: i64 = 0
    let nd: i64 = 0
    let e: i64 = 0
    mut g_vc_cap = 1048576
    mut g_vc_buf = malloc(g_vc_cap)
    mut g_vc_pos = 0
    mut g_vc_vn = malloc(8192 * 8)
    mut g_vc_vs = malloc(8192 * 8)
    mut g_vc_vt = malloc(8192 * 8)
    mut g_vc_vl = malloc(8192 * 8)
    mut g_vc_vy = malloc(8192 * 8)
    mut g_vc_heap = malloc(256)
    mut g_vc_heap0 = malloc(256)
    mut g_vc_eff = malloc(4096 * 8)
    mut g_vc_rs = malloc(8 * 16)
    mut g_vc_cn = malloc(65536 * 8)
    mut g_vc_cl = malloc(65536 * 8)
    mut g_vc_cw = malloc(65536 * 8)
    mut g_vc_cs = malloc(65536 * 8)
    mut g_vc_cx = malloc(65536 * 8)
    mut e = vc_s("; the claims of the program (parser --emit-vc): unsat after a claim is a proof\n")
    mut e = vc_s("(set-logic ALL)\n(set-option :produce-models true)\n")
    mut e = vc_s("(define-fun sdec ((x (_ BitVec 64))) Int (ite (bvslt x #x0000000000000000) (- (bv2nat x) 18446744073709551616) (bv2nat x)))\n")
    mut list = g_func_list
    while list > 0 {
        mut n = n + 1
        mut list = ast_field(list, g_ast_b)
    }
    mut fns = malloc(n * 8 + 8)
    mut i = n
    mut list = g_func_list
    while list > 0 {
        mut i = i - 1
        __mem_store(fns + i * 8, ast_field(list, g_ast_a))
        mut list = ast_field(list, g_ast_b)
    }
    while i < n {
        mut nd = __mem_load(fns + i * 8)
        if nd > 0 {
            if ast_field(nd, g_ast_kind) == 19 { mut e = vc_func(nd) }
        }
        mut i = i + 1
    }
    // the number of the claims and a hash of the text, by which
    // --proofs=FILE knows that the answers are those of these claims
    mut hash = vc_hash()
    mut e = vc_s("(echo \"claims ")
    mut e = vc_s(vc_dec(g_vc_obs))
    mut e = vc_ch(32)
    mut e = vc_s(hash)
    mut e = vc_s("\")\n")
    mut r = 0
}

// FNV-1a of the text so far, as 16 hex digits.
fn vc_hash() (r: string)
{
    let h: i64 = 0
    let i: i64 = 0
    mut h = 0 - 3750763034362895579
    while i < g_vc_pos {
        mut h = h ^ __byte_load(g_vc_buf, i)
        mut h = h * 1099511628211
        mut i = i + 1
    }
    mut r = vc_lit(h) + 2
}

// --- the answers of the solver (--proofs=FILE) ------------------------------
//
// alang-verify gives the compiler what the solver answered to the claims
// that --emit-vc wrote, as the solver wrote it: for each claim its echo,
// sat, unsat or unknown, and the values of a counterexample; at the end
// "claims N HASH".  The compiler makes the claims again, and takes the
// answers only when N and HASH are those of its own: of the same program,
// compiled by the same compiler.  A claim that does not hold is an error,
// one not proved a warning (an error with --strict-proofs), and the
// checks of the claims that are proved are left out of the code
// (vc_drop).

// 1 when the line from a to e (not included) is the word w.
fn vc_line_is(a: i64, e: i64, w: string) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    while a + i < e && __byte_load(w, i) != 0 {
        if __byte_load(a, i) != __byte_load(w, i) { mut r = 0 }
        mut i = i + 1
    }
    if a + i != e || __byte_load(w, i) != 0 { mut r = 0 }
}

// 1 when the line from a to e begins with w.
fn vc_line_starts(a: i64, e: i64, w: string) (r: i64)
{
    let i: i64 = 0
    mut r = 1
    while __byte_load(w, i) != 0 {
        if a + i >= e {
            mut r = 0
        } else {
            if __byte_load(a, i) != __byte_load(w, i) { mut r = 0 }
        }
        mut i = i + 1
    }
}

// The values of a counterexample, from a line of get-value such as
// (((sdec |f:x|) 5) ((sdec |f:n|) (- 2)) (|f:b| true)): "x = 5, n = -2,
// b = true".
fn vc_values(a: i64, e: i64) (r: string)
{
    let i: i64 = 0
    let j: i64 = 0
    let b: i64 = 0
    let n: i64 = 0
    let c: i64 = 0
    mut b = vc_alloc(e - a + 16)
    mut i = a
    while i < e {
        mut c = __byte_load(i, 0)
        if c == 124 {
            // |F:NAME|: the name behind the colon
            mut j = i + 1
            while j < e && __byte_load(j, 0) != 124 && __byte_load(j, 0) != 58 { mut j = j + 1 }
            if j < e && __byte_load(j, 0) == 58 { mut i = j }
            mut i = i + 1
            if n > 0 {
                __byte_store(b, n, 44)
                __byte_store(b, n + 1, 32)
                mut n = n + 2
            }
            while i < e && __byte_load(i, 0) != 124 {
                __byte_store(b, n, __byte_load(i, 0))
                mut n = n + 1
                mut i = i + 1
            }
            __byte_store(b, n, 32)
            __byte_store(b, n + 1, 61)
            __byte_store(b, n + 2, 32)
            mut n = n + 3
            mut i = i + 1
            // the value: a number, (- N), true or false
            while i < e && (__byte_load(i, 0) == 41 || __byte_load(i, 0) == 32) { mut i = i + 1 }
            if i + 1 < e && __byte_load(i, 0) == 40 && __byte_load(i, 1) == 45 {
                __byte_store(b, n, 45)
                mut n = n + 1
                mut i = i + 2
                while i < e && __byte_load(i, 0) == 32 { mut i = i + 1 }
            }
            while i < e && __byte_load(i, 0) != 41 && __byte_load(i, 0) != 32 {
                __byte_store(b, n, __byte_load(i, 0))
                mut n = n + 1
                mut i = i + 1
            }
        } else {
            mut i = i + 1
        }
    }
    mut r = b
}

// Reads the answers in path (see above), says what does not hold and what
// is not proved, and keeps which checks may be left out.
fn vc_answers(path: string) (r: i64)
{
    let fd: i64 = 0
    let text: i64 = 0
    let size: i64 = 0
    let a: i64 = 0
    let e: i64 = 0
    let k: i64 = 0
    let done: i64 = 0
    let bad: i64 = 0
    let st: i64 = 0
    let i: i64 = 0
    let nd: i64 = 0
    let msg: string = 0
    mut r = 0
    mut fd = fopen(path, "r")
    if fd < 0 {
        mut r = vc_error("cannot read the answers of the solver", path)
    } else {
    mut text = read_whole(fd)
    mut size = g_read_size
    mut e = fclose(fd)
    mut k = 0 - 1
    mut a = text
    while a < text + size {
        mut e = a
        while e < text + size && __byte_load(e, 0) != 10 { mut e = e + 1 }
        // a line from a to e; an echo may stand in quotes, and a line may
        // end with a carriage return
        if e > a && __byte_load(e - 1, 0) == 13 { mut e = e - 1 }
        if e > a && __byte_load(a, 0) == 34 {
            mut a = a + 1
            if e > a && __byte_load(e - 1, 0) == 34 { mut e = e - 1 }
        }
        mut st = 0
        if vc_line_is(a, e, "unsat") == 1 { mut st = 1 }
        if vc_line_is(a, e, "sat") == 1 { mut st = 2 }
        if vc_line_is(a, e, "unknown") + vc_line_is(a, e, "timeout") > 0 { mut st = 3 }
        if st > 0 {
            if k >= 0 && k < g_vc_obs {
                if __mem_load(g_vc_cs + k * 8) == 0 { __mem_store(g_vc_cs + k * 8, st) }
            }
        } else {
        if vc_line_starts(a, e, "(error") == 1 {
            if vc_find(a, e, "model is not available") == 0 { mut bad = 1 }
        } else {
        if vc_line_starts(a, e, "((") == 1 {
            if k >= 0 && k < g_vc_obs {
                if __mem_load(g_vc_cs + k * 8) == 2 { __mem_store(g_vc_cx + k * 8, vc_values(a, e)) }
            }
        } else {
        if vc_line_starts(a, e, "claims ") == 1 {
            mut done = 1
            mut msg = vc_cat3(vc_cat("claims ", vc_dec(g_vc_obs)), " ", vc_hash_now())
            if vc_line_is(a, e, msg) == 0 { mut bad = 2 }
        } else {
            if e > a { mut k = k + 1 }
        }
        }
        }
        }
        mut a = e
        while a < text + size && __byte_load(a, 0) != 10 { mut a = a + 1 }
        mut a = a + 1
    }
    if done == 0 || bad == 2 || k + 1 != g_vc_obs {
        mut r = vc_error("the answers of the solver are not those of the claims of this program (run alang-verify again)", path)
    } else {
    if bad == 1 {
        mut r = vc_error("the solver could not read the claims", path)
    } else {
        mut g_vc_res = malloc(g_ast_cap + 8)
        mut g_vc_cnt = malloc(g_ast_cap * 8 + 8)
        while i < g_vc_obs {
            mut nd = __mem_load(g_vc_cn + i * 8)
            mut st = __mem_load(g_vc_cs + i * 8)
            if st == 2 {
                mut msg = __mem_load(g_vc_cw + i * 8)
                if __mem_load(g_vc_cx + i * 8) != 0 {
                    if __byte_load(__mem_load(g_vc_cx + i * 8), 0) != 0 {
                        mut msg = vc_cat3(msg, ", for ", __mem_load(g_vc_cx + i * 8))
                    }
                }
                mut e = error_at(__mem_load(g_vc_cl + i * 8), "the prover finds that this claim does not hold", msg)
            }
            if st != 1 && st != 2 {
                if g_vc_strict == 1 {
                    mut e = error_at(__mem_load(g_vc_cl + i * 8), "the prover does not prove this claim", __mem_load(g_vc_cw + i * 8))
                } else {
                    mut e = warn_at(__mem_load(g_vc_cl + i * 8), "the prover does not prove this claim, so the program checks it when it runs", __mem_load(g_vc_cw + i * 8))
                }
            }
            if nd > 0 && nd < g_ast_cap {
                if st == 1 {
                    __byte_store(g_vc_res, nd, __byte_load(g_vc_res, nd) | 1)
                } else {
                    __byte_store(g_vc_res, nd, __byte_load(g_vc_res, nd) | 2)
                }
                __mem_store(g_vc_cnt + nd * 8, __mem_load(g_vc_cnt + nd * 8) + 1)
            }
            mut i = i + 1
        }
        mut r = vc_requires_rule()
        mut g_vc_on = 1
    }
    }
    }
}

// An error of the whole program, with no line.
fn vc_error(msg: string, name: string) (r: i64)
{
    mut g_dfvm_stmt_line = 0
    mut r = compile_error(msg, name)
}

// 1 when the text from a to e holds w.
fn vc_find(a: i64, e: i64, w: string) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    while a + i < e {
        if vc_line_starts(a + i, e, w) == 1 { mut r = 1 }
        mut i = i + 1
    }
}

// The hash of the claims without their last line (vc_hash, as it was
// when vc_program wrote it).
fn vc_hash_now() (r: string)
{
    let pos: i64 = 0
    let i: i64 = 0
    mut pos = g_vc_pos
    // back over the line "(echo "claims ...")" at the end
    mut i = pos - 2
    while i > 0 && __byte_load(g_vc_buf, i) != 10 { mut i = i - 1 }
    mut g_vc_pos = i + 1
    mut r = vc_hash()
    mut g_vc_pos = pos
}

// The requires of a function is checked where it starts, for every call;
// its check is left out only when every call of it is one that the prover
// saw and proved: the function is no value anywhere, no export fn, not
// main, and has as many proved claims as calls (g_ck_ncall).
fn vc_requires_rule() (r: i64)
{
    let list: i64 = 0
    let f: i64 = 0
    let c: i64 = 0
    let ok: i64 = 0
    mut list = g_func_list
    while list > 0 {
        mut f = ast_field(list, g_ast_a)
        if f > 0 && f < g_ast_cap {
            mut ok = 1
            if ast_field(f, g_ast_kind) != 19 { mut ok = 0 }
            if eg_mget(g_ck_taken, f) == 1 { mut ok = 0 }
            if __byte_load(g_exp_node, f) == 1 { mut ok = 0 }
            if my_str_eq(ast_field(f, g_ast_val), "main") == 1 { mut ok = 0 }
            mut c = __mem_load(g_fn_contract + f * 8)
            while c > 0 {
                if ast_field(c, g_ast_val) == 1 && c < g_ast_cap {
                    if ok == 0 || __mem_load(g_vc_cnt + c * 8) != __mem_load(g_ck_ncall + f * 8) {
                        __byte_store(g_vc_res, c, __byte_load(g_vc_res, c) | 2)
                    }
                }
                mut c = ast_field(c, g_ast_b)
            }
        }
        mut list = ast_field(list, g_ast_b)
    }
    mut r = 0
}

// 1 when the check of the node nd (an index, a part, a division, a
// contract) is left out: every claim of it is proved.  A requires with no
// call at all is left out too (vc_requires_rule saw to the rest).
fn vc_drop(nd: i64) (r: i64)
{
    mut r = 0
    if g_vc_on == 1 && nd > 0 && nd < g_ast_cap {
        if __byte_load(g_vc_res, nd) == 1 { mut r = 1 }
        if __byte_load(g_vc_res, nd) == 0 && ast_field(nd, g_ast_kind) == 45 && ast_field(nd, g_ast_val) == 1 { mut r = 1 }
    }
}

// 1 when a contract what of the list c is still checked.
fn vc_live(c: i64, what: i64) (r: i64)
{
    mut r = 0
    while c > 0 {
        if ast_field(c, g_ast_val) == what && vc_drop(c) == 0 { mut r = 1 }
        mut c = ast_field(c, g_ast_b)
    }
}

fn vc_write(path: string) (r: i64)
{
    let fp: i64 = 0
    let n: i64 = 0
    mut fp = fopen(path, "w")
    mut n = 0 - 1
    if fp >= 3 {
        mut n = sys_write(fp, g_vc_buf, g_vc_pos)
        mut r = fclose(fp)
    }
    if n == g_vc_pos {
        mut r = 0
    } else {
        mut r = compile_error("cannot write the output file", path)
        mut r = 1
    }
}

// --emit-vc: the claims of the program (vc_program), written when it
// compiles; its DFVM assembly is made but not written.
fn do_vc() (r: i64)
{
    mut r = ck_program()
    if g_compile_errors == 0 { mut r = vc_program() }
    if g_compile_errors == 0 {
        mut r = init_codegen()
        mut r = do_dfvm_codegen(g_func_list)
    }
    if g_out_arg == 0 {
        mut r = compile_error("no output file", 0)
    }
    if g_compile_errors == 0 { mut r = vc_write(g_out_arg) }
    mut r = 0
}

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
    mut r = ck_program()
    if g_vc_proofs != 0 && g_compile_errors == 0 {
        if g_no_contracts == 1 {
            mut r = vc_error("--proofs and --no-contract-check do not go together: a proof takes the contracts that it does not prove as checked", 0)
        } else {
            mut r = vc_program()
            mut r = vc_answers(g_vc_proofs)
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
    }
    mut r = 0
}

// --emit-graph: the graph of the program (eg_build), written when the
// program compiles; its DFVM assembly is made but not written.
fn do_graph(path: i64) (r: i64)
{
    mut r = eg_build(path)
    mut r = ck_program()
    if g_compile_errors == 0 {
        mut r = init_codegen()
        mut r = do_dfvm_codegen(g_func_list)
    }
    if g_out_arg == 0 {
        mut r = compile_error("no output file", 0)
    }
    if g_compile_errors == 0 {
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
    // the graph of the program instead of its DFVM assembly
    if my_str_eq(arg, "--emit-graph") == 1 {
        mut g_emit_graph = 1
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
    while i < 100 {
        mut arg_ptr = __mem_load(argv_ptr + i * 8)
        if arg_ptr == 0 {
            mut g_envp = argv_ptr + (i + 1) * 8
            mut i = 100
        }
        if arg_ptr != 0 {
            if __byte_load(arg_ptr, 0) == 45 {
                mut r = compiler_option(arg_ptr)
            } else {
                if arg1_ptr == 0 {
                    mut arg1_ptr = arg_ptr
                } else {
                    if g_out_arg == 0 {
                        mut g_out_arg = arg_ptr
                    } else {
                        mut r = compile_error("the compiler takes one program and the name of one output file", arg_ptr)
                    }
                }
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
                } else {
                    if g_emit_vc == 1 {
                        mut r = do_vc()
                    } else {
                        mut r = do_codegen()
                    }
                }
            }
        }
    }
    if g_syntax_errors > 0 { mut r = tools_note() }
    // The exit status: 1 after any reported error, otherwise 0.
    mut r = 0
    if g_compile_errors > 0 {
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
                if __byte_load(e, i) == 61 { mut r = e + i + 1 }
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
    mut r = 0 - 1
    mut fd = __os_open(path, 0)
    if fd >= 0 {
        mut r = __os_seek(fd, 0, 2)
        mut e = __os_close(fd)
    }
}

// After a syntax error, when the compiler is the one of an installation
// (docs/guide/install.sh: ALANG_COMPILER is PREFIX/bin/parser, and
// PREFIX/SOURCE has the size of selfhost/parser.al it was built from):
// when ALANG_HOME/selfhost/parser.al has another size now, the tools are
// older (or newer) than the sources and the guide, and a word that the
// guide shows may be one this compiler does not know.  Says so once.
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
            if __byte_load(comp, i) == 47 { mut cut = cut + 1 }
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
                while i < n && __byte_load(buf, i) >= 48 && __byte_load(buf, i) <= 57 {
                    mut built = built * 10 + __byte_load(buf, i) - 48
                    mut i = i + 1
                }
                mut now = file_size(str_join(home, "/selfhost/parser.al") + 0)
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
