// alang self-hosting compiler (selfhost/parser.al): the system and the globals.
// One of the files that parser.al takes in with import; its header says
// how they go together.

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
    if __byte_load(mode, 0) == 'w' {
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
let g_ty_done: i64 = 0          // 1 once ty_resolve has looked them up
let g_tp: i64 = 0               // the type parameters <T, U> of the
let g_tp_n: i64 = 0             //   declaration being read

// Syntax tree nodes (parallel arrays, indexed by the number of the node).
// The kinds of nodes are the constants ND_ (=== Names of numbers ===),
// with what the fields val, a, b and c of each hold.
let g_ast_kind: i64 = 0
let g_ast_val: i64 = 0
let g_ast_a: i64 = 0
let g_ast_b: i64 = 0
let g_ast_c: i64 = 0
// the place each node comes from: file * 2^24 + line (ast_line), the
// line of its last token
let g_ast_line: i64 = 0
// of a statement, the place of its first token (parse_stmt), 0 for the
// other nodes: where its code starts (dfvm_line)
let g_ast_start: i64 = 0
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
let g_file_src: i64 = 0     // by file: its text and how many bytes it has
let g_file_len: i64 = 0     //   (the id of the program, === Memo ===)
let g_cur_file: i64 = 0
let g_fn_where: i64 = 0
// Contracts (see "Contracts" in === Functions ===): by syntax node of a
// function, its first contract (node ND_CONTRACT), 0 without; while an ensures is
// read, 1 (old(X) is the value of X when the function started); the
// contracts 6 of the old values of the function being read, the last
// first; how many old values the program has.
let g_fn_contract: i64 = 0
let g_par_ens: i64 = 0
let g_par_olds: i64 = 0
let g_old_n: i64 = 0
let g_dec_n: i64 = 0        // the whiles with decreases so far
// Secrets (=== Secrets and time ===): 1 when a function says secret; the
// map of the nodes that public(E) has made public
let g_ct_on: i64 = 0
// Graphs that wait for ever, for --emit-graph: who waits for what, 7
// words each: the graph, its line, the node, 1 room or 2 a value, the edge
// (or 0, and the nodes that write and read it); the graph being checked
let g_gw_wait: i64 = 0
let g_gw_nwait: i64 = 0
let g_gw_gname: i64 = 0
let g_gw_gline: i64 = 0
let g_ct_pub: i64 = 0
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
let g_bi_warned: i64 = 0        // 1 after the warning of a direct __ call
let g_rp_owner: i64 = 0         // the function or closure that ck_program
                                //   looks at, for rp_note (repeat.al)
let g_nd_guard: string = 0      // what the ifs around the code that
                                //   ck_program looks at ask of the host, a
                                //   text, or 0 (needs.al)
let g_nd_fn: i64 = 0            // the function that ck_program looks at
let g_glob_strs: i64 = 0        // globals with a string literal as their
let g_glob_nstr: i64 = 0        //   value: the global, the literal (16 bytes)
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
let g_fm_used: i64 = 0          // 1 when the program calls format or buf_format
let g_fm_on: i64 = 0            // 1 while the parser reads the format text
let g_fm_file: i64 = -1         // its number among the files
let g_fm_type: i64 = 0          // the type of the call that fm_call checked
let g_fm_toks: i64 = 0          // the tokens of the texts of format (fm_note)

// Token types: 0=EOF 1=IDENT 2=INT 3=STR 4=OP 5=KW
// Keyword numbers: see check_keyword.
