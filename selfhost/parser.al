// alang self-hosting compiler: Lexer + Parser
// Reads a source file, tokenizes, parses, prints AST
// Syscall-based runtime (no libc dependency)
// Platform: 0=macOS, 1=Linux, 2=FreeBSD
// macOS aarch64: x16=syscall#, x0-x5=args, svc #0x80
// Linux aarch64: x8=syscall#, x0-x5=args, svc #0
// FreeBSD aarch64: x8=syscall#, x0-x5=args, svc #0
// __syscall(num, a0, a1, a2, a3, a4, a5) returns x0

let g_target_os: i64 = 0
let g_target_isa: i64 = 0
let g_output_elf: i64 = 0
let g_exec_elf: i64 = 0
// The output path: the second argument that is not a flag (the first is
// the source file).  It used to be argv[2] whatever stood there, so a flag
// in front of the file names made the compiler write over its own input.
let g_out_arg: i64 = 0

// Syscall numbers (macOS/BSD)
let SC_READ: i64 = 3
let SC_WRITE: i64 = 4
let SC_OPEN: i64 = 5
let SC_CLOSE: i64 = 6
let SC_MMAP: i64 = 197
let SC_EXIT: i64 = 1
let SC_UNLINK: i64 = 10

// Target syscall numbers (for codegen only, not compiler runtime)
let TSC_WRITE: i64 = 4
let TSC_MMAP: i64 = 197
let T_MAP_FLAGS: i64 = 4098
let g_route_name: i64 = 0
let g_route_count: i64 = 0
let g_route_state: i64 = 0

// O_RDONLY = 0, O_WRONLY = 1, O_RDWR = 2, O_CREAT = 0x200

// sys_write(fd, buf, len) -> bytes written
fn sys_write(fd: i64, buf: i64, len: i64) (r: i64)
{
    mut r = __syscall(SC_WRITE, fd, buf, len)
}

// sys_read(fd, buf, len) -> bytes read
fn sys_read(fd: i64, buf: i64, len: i64) (r: i64)
{
    mut r = __syscall(SC_READ, fd, buf, len)
}

// sys_open(path, flags, mode) -> fd
fn sys_open(path: i64, flags: i64, mode: i64) (r: i64)
{
    mut r = __syscall(SC_OPEN, path, flags, mode)
}

// sys_close(fd) -> 0 on success
fn sys_close(fd: i64) (r: i64)
{
    mut r = __syscall(SC_CLOSE, fd)
}

// sys_mmap(addr, size, prot, flags, fd, offset) -> ptr
fn sys_mmap(addr: i64, size: i64, prot: i64, flags: i64, fd: i64, offset: i64) (r: i64)
{
    mut r = __syscall(SC_MMAP, addr, size, prot, flags, fd, offset)
}

// sys_exit(code)
fn sys_exit(code: i64) (r: i64)
{
    mut r = __syscall(SC_EXIT, code)
}

// malloc replacement: use mmap to allocate memory
// PROT_READ|PROT_WRITE = 3, MAP_PRIVATE|MAP_ANON = 4098
fn malloc(size: i64) (ptr: i64)
{
    let map_flags: i64 = 0
    mut map_flags = 4098
    if SC_MMAP != 197 {
        mut map_flags = 34
    }
    mut ptr = sys_mmap(0, size, 3, map_flags, -1, 0)
    if ptr < 0 {
        mut ptr = sys_mmap(0, size, 3, 4098, -1, 0)
    }
    if ptr < 0 {
        mut ptr = sys_mmap(0, size, 3, 34, -1, 0)
    }
}

// free is a no-op (short-lived process, OS reclaims on exit)
fn free(ptr: i64) (r: i64)
{
    mut r = 0
}

// fopen replacement: open(path, flags, mode) -> fd
// mode "r" = O_RDONLY (0), mode "w" = O_WRONLY|O_CREAT|O_TRUNC (0x601)
fn fopen(path: i64, mode: i64) (fp: i64)
{
    let flags: i64 = 0
    mut flags = 0
    // Check first byte of mode string: 'w' = 119
    if __byte_load(mode, 0) == 119 {
        mut flags = 1537
    }
    mut fp = sys_open(path, flags, 420)
    if fp < 0 {
        if __byte_load(mode, 0) == 119 {
            mut flags = 577
        }
        mut fp = sys_open(path, flags, 420)
    }  // 420 = 0644 file permissions
}

// sys_unlink(path): remove a file
fn sys_unlink(path: i64) (r: i64)
{
    mut r = __syscall(SC_UNLINK, path)
}

// Like fopen(path, "w"), but a newly created file is executable (mode
// 0755 = 493), so no chmod is needed after the compiler writes a program.
// O_WRONLY|O_CREAT|O_TRUNC is 0x601 on macOS and FreeBSD, 0x241 on Linux.
fn fopen_exec(path: i64) (fp: i64)
{
    let flags: i64 = 0
    mut flags = 1537
    mut fp = sys_open(path, flags, 493)
    if fp < 0 {
        mut flags = 577
        mut fp = sys_open(path, flags, 493)
    }
}

// Remove the previous output before an executable is written, so that the
// result is always a new file.  macOS caches the code signature of a file
// it has run and kills the program if that file is later overwritten in
// place; Linux refuses to open a running program for writing; and only a
// new file gets the executable mode.  Paths under /dev/ are left alone so
// that an output such as /dev/null is never deleted.
fn remove_output(path: i64) (r: i64)
{
    let is_dev: i64 = 0
    mut is_dev = 0
    if __byte_load(path, 0) == 47 {
        if __byte_load(path, 1) == 100 {
            if __byte_load(path, 2) == 101 {
                if __byte_load(path, 3) == 118 {
                    if __byte_load(path, 4) == 47 {
                        mut is_dev = 1
                    }
                }
            }
        }
    }
    if is_dev == 0 {
        mut r = sys_unlink(path)
    }
    mut r = 0
}

// fclose replacement: close(fd)
fn fclose(fd: i64) (r: i32)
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

// fwrite replacement: write(fd, buf, count) -> bytes written
fn fwrite(buf: i64, size: i64, count: i64, fp: i64) (r: i64)
{
    mut r = sys_write(fp, buf, count)
}

// puts replacement: write(1, s, strlen(s)) to stdout
// Uses a simple strlen loop inline
fn puts(s: i64) (r: i32)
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

// Print n in decimal followed by a newline.  Used instead of the println
// builtin inside this compiler: the C bootstrap turns println(int) into a
// call to libc printf, which would be the only symbol the compiler needs
// from outside itself.
fn print_int_ln(n: i64) (r: i64)
{
    let buf: i64 = 0
    let pos: i64 = 0
    let tmp: i64 = 0
    mut buf = malloc(32)
    __byte_store(buf, 31, 10)
    mut pos = 30
    mut tmp = n
    if tmp < 0 {
        mut tmp = 0 - tmp
    }
    if tmp == 0 {
        __byte_store(buf, pos, 48)
        mut pos = pos - 1
    }
    while tmp > 0 {
        __byte_store(buf, pos, 48 + tmp % 10)
        mut pos = pos - 1
        mut tmp = tmp / 10
    }
    if n < 0 {
        __byte_store(buf, pos, 45)
        mut pos = pos - 1
    }
    mut r = sys_write(1, buf + pos + 1, 31 - pos)
    mut r = 0
}

let g_src: i64 = 0
let g_size: i64 = 0
let g_pos: i64 = 0
let g_line: i64 = 1

// Token storage (i64 per entry, two arrays)
let g_tok_type: i64 = 0
let g_tok_val: i64 = 0
let g_tok_count: i64 = 0
let g_tok_idx: i64 = 0
let g_tok_line: i64 = 0
let g_tok_start_line: i64 = 1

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
let g_glob_count: i64 = 0
let g_graph_transforms: i64 = 0
let g_graph_count: i64 = 0
let g_graph_types: i64 = 0
let g_graph_reduces: i64 = 0
let g_graph_closures: i64 = 0
let g_call_fn_name: i64 = 0
let g_closure_counter: i64 = 0
let PIPE_CODE: i64 = 31862
let g_graph_fn_off: i64 = -1
let g_graph_block_count: i64 = 0
let g_graph_src_uris: i64 = 0
let g_graph_sink_uris: i64 = 0
let g_graph_block_starts: i64 = 0
let g_is_coro: i64 = 0

// Type table: maps type names to type IDs
let g_type_name: i64 = 0
let g_type_elem: i64 = 0
let g_type_count: i64 = 0


// Indent for printing
let g_done: i64 = 0

// AST nd storage (5 parallel arrays, indexed by nd id)
// Node kinds: 1=INT 2=STR 3=IDENT 4=CALL 5=BINOP 6=UNOP 7=FIELD
//   8=INDEX 9=ASSIGN 10=LET 11=IF 12=WHILE 13=FOR 14=RETURN
//   15=BREAK 16=CONTINUE 17=MATCH 18=CASE 19=FUNC 20=STMTLIST
//   21=PARAM 22=ELSEIF
let g_ast_kind: i64 = 0
let g_ast_val: i64 = 0
let g_ast_a: i64 = 0
let g_ast_b: i64 = 0
let g_ast_c: i64 = 0
let g_ast_count: i64 = 0
let g_func_list: i64 = 0

// Token types: 0=EOF 1=IDENT 2=INT 3=STR 4=OP 5=KW
// Keyword IDs: 1=fn 2=let 3=mut 4=if 5=else 6=while 7=for
//   8=match 9=return 10=break 11=continue 12=struct 13=enum 14=extern

fn is_alpha(c: i32) (r: i32)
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

fn is_digit(c: i32) (r: i32)
{
    if c >= 48 { if c <= 57 { mut r = 1 } else { mut r = 0 } }
    else { mut r = 0 }
}

fn is_ident_char(c: i32) (r: i32)
{
    mut r = 0
    if is_alpha(c) == 1 { mut r = 1 }
    if is_digit(c) == 1 { mut r = 1 }
}

fn is_space(c: i32) (r: i32)
{
    if c == 32 { mut r = 1 } else {
        if c == 10 { mut r = 1 } else {
            if c == 9 { mut r = 1 } else { mut r = 0 }
        }
    }
}

fn peek(off: i64) (r: i32)
{
    mut r = 0
    let p: i64 = 0
    mut p = g_pos + off
    if p < g_size { mut r = __byte_load(g_src, p) }
}

fn next_ch() (r: i32)
{
    mut r = 0
    mut g_pos = g_pos + 1
    if g_pos < g_size {
        mut r = __byte_load(g_src, g_pos)
        if r == 10 { mut g_line = g_line + 1 }
    }
}

fn skip_ws(c: i32) (r: i32)
{
    mut r = c
    while is_space(r) == 1 { mut r = next_ch() }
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

fn emit_tok(t: i64, v: i64) (r: i64)
{
    __mem_store(g_tok_type + g_tok_count * 8, t)
    __mem_store(g_tok_val + g_tok_count * 8, v)
    __mem_store(g_tok_line + g_tok_count * 8, g_tok_start_line)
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
}

fn check_keyword(s: i64) (r: i64)
{
    mut r = check_kw1(s)
    if r == 0 { mut r = check_kw2(s) }
    if r == 0 { mut r = check_kw3(s) }
    if r == 0 { mut r = check_kw4(s) }
}

fn lex_ident(c: i32) (r: i64)
{
    let start: i64 = 0
    mut start = g_pos
    while is_alpha(c) == 1 { mut c = next_ch() }
    while is_ident_char(c) == 1 { mut c = next_ch() }
    let len: i64 = 0
    mut len = g_pos - start
    let s: i64 = 0
    mut s = copy_str(start, len)
    let kw: i32 = 0
    mut kw = check_keyword(s)
    if kw > 0 {
        mut r = emit_tok(5, kw)
    } else {
        mut r = emit_tok(1, s)
    }
    mut r = c
}

fn lex_number(c: i32) (r: i64)
{
    let val: i64 = 0
    let ishex: i64 = 0
    let cont: i64 = 0
    let dv: i64 = 0
    let is_float: i64 = 0
    let frac_val: i64 = 0
    let frac_digits: i64 = 0
    let farr: i64 = 0
    mut val = 0
    mut ishex = 0
    mut is_float = 0
    mut frac_val = 0
    mut frac_digits = 0
    if c == 48 {
        mut c = next_ch()
        if c == 120 {
            mut ishex = 1
            mut c = next_ch()
        }
    }
    if ishex == 1 {
        mut cont = 1
        while cont == 1 {
            mut dv = 0
            if c >= 48 {
                if c <= 57 {
                    mut dv = c - 48
                }
            }
            if c >= 97 {
                if c <= 102 {
                    mut dv = c - 87
                }
            }
            if c >= 65 {
                if c <= 70 {
                    mut dv = c - 55
                }
            }
            if dv > 0 || c == 48 {
                mut val = val * 16 + dv
                mut c = next_ch()
            } else {
                mut cont = 0
            }
        }
    } else {
        while is_digit(c) == 1 {
            mut val = val * 10 + (c - 48)
            mut c = next_ch()
        }
        if c == 46 {
            // c is the '.' at g_pos.  A second '.' right after it makes this
            // the range operator (0..10), not a fraction.  This used to read
            // peek(0), which is the same '.' again, so no number was ever a
            // float literal.
            let nc: i64 = 0
            mut nc = peek(1)
            if nc == 46 {
                mut c = 46
            } else {
                mut is_float = 1
                mut c = next_ch()
                while is_digit(c) == 1 {
                    mut frac_val = frac_val * 10 + (c - 48)
                    mut frac_digits = frac_digits + 1
                    mut c = next_ch()
                }
            }
        }
    }
    if is_float == 1 {
        mut farr = malloc(24)
        __mem_store(farr, val)
        __mem_store(farr + 8, frac_val)
        __mem_store(farr + 16, frac_digits)
        mut r = emit_tok(6, farr)
    } else {
        mut r = emit_tok(2, val)
    }
    mut r = c
}

fn lex_string() (r: i64)
{
    let start: i64 = 0
    mut start = g_pos + 1
    let c: i32 = 0
    mut c = next_ch()
    while c != 34 {
        if g_pos >= g_size { mut c = 34 } else { mut c = next_ch() }
    }
    let end: i64 = 0
    mut end = g_pos
    let len: i64 = 0
    mut len = end - start
    let s: i64 = 0
    mut s = copy_str(start, len)
    mut r = emit_tok(3, s)
    mut r = next_ch()
}

fn lex_op(c: i32) (r: i64)
{
    let n: i32 = 0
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
        if c == 62 { if n == 61 { mut code = 15997 } }
        if c == 46 { if n == 46 { mut code = 11822 } }
        if c == 43 { if n == 61 { mut code = 11069 } }
        if c == 45 {
            if n == 62 { mut code = 11582 }
            if n == 61 { mut code = 11581 }
        }
        if c == 42 { if n == 61 { mut code = 10813 } }
        if c == 47 { if n == 61 { mut code = 12093 } }
        if c == 37 { if n == 61 { mut code = 9533 } }
        if c == 124 { if n == 124 { mut code = 31870 } if n == 62 { mut code = 31862 } }
        if c == 38 { if n == 38 { mut code = 9798 } }
        if c == 62 { if n == 62 { mut code = 15854 } }
        if c == 60 { if n == 60 { mut code = 15420 } }
    }
    if code != c { mut g_pos = g_pos + 1 }
    mut r = emit_tok(4, code)
    mut r = next_ch()
}

fn lex() (r: i64)
{
    let c: i32 = 0
    mut c = __byte_load(g_src, g_pos)
    mut c = skip_ws(c)
    while g_pos < g_size {
        mut g_tok_start_line = g_line
        if is_alpha(c) == 1 {
            mut c = lex_ident(c)
        } else {
            if is_digit(c) == 1 {
                mut c = lex_number(c)
            } else {
                if c == 34 {
                    mut c = lex_string()
                } else {
                    if c == 47 {
                        let n: i32 = 0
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
                                mut g_pos = g_pos + 1
                                mut c = next_ch()
                                while g_pos < g_size {
                                    if c == 42 {
                                        let n2: i32 = 0
                                        mut n2 = peek(1)
                                        if n2 == 47 {
                                            mut g_pos = g_pos + 1
                                            mut c = next_ch()
                                            break
                                        } else { mut c = next_ch() }
                                    } else { mut c = next_ch() }
                                }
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
        mut c = skip_ws(c)
    }
    mut g_tok_start_line = g_line
    mut r = emit_tok(0, 0)
}

// === Parser helpers ===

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

fn advance() (r: i64)
{
    mut g_tok_idx = g_tok_idx + 1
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

// === Expression parser (precedence climbing) ===
// Prints expressions as they're parsed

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
    mut base = g_ast_count * 8
    mut r = store_node_fields(base, kind, val, a, b, c)
    mut g_ast_count = g_ast_count + 1
    mut r = g_ast_count - 1
}

fn emit_int(val: i64) (r: i64)
{
    mut r = emit_node(1, val, 0, 0, 0)
}

fn emit_str(val: i64) (r: i64)
{
    mut r = emit_node(2, val, 0, 0, 0)
}

fn emit_ident(val: i64) (r: i64)
{
    mut r = emit_node(3, val, 0, 0, 0)
}

fn emit_float(int_part: i64, frac_val: i64, frac_digits: i64) (r: i64)
{
    mut r = emit_node(26, int_part, frac_val, frac_digits, 0)
}

fn emit_binop(op: i64, left: i64, right: i64) (r: i64)
{
    mut r = emit_node(5, op, left, right, 0)
}

fn emit_unop(op: i64, operand: i64) (r: i64)
{
    mut r = emit_node(6, op, operand, 0, 0)
}

fn emit_call(name: i64, first_arg: i64) (r: i64)
{
    mut r = emit_node(4, name, first_arg, 0, 0)
}

fn emit_field(name: i64, obj: i64) (r: i64)
{
    mut r = emit_node(7, name, obj, 0, 0)
}

fn emit_index(arr: i64, idx: i64) (r: i64)
{
    mut r = emit_node(8, 0, arr, idx, 0)
}

fn emit_assign(target: i64, val: i64) (r: i64)
{
    mut r = emit_node(9, 0, target, val, 0)
}

fn emit_let(name: i64, ty: i64, init: i64) (r: i64)
{
    mut r = emit_node(10, name, ty, init, 0)
}

fn emit_if(cond: i64, then_blk: i64, else_blk: i64) (r: i64)
{
    mut r = emit_node(11, 0, cond, then_blk, else_blk)
}

fn emit_while(cond: i64, body: i64) (r: i64)
{
    mut r = emit_node(12, 0, cond, body, 0)
}

fn emit_for(var_name: i64, start: i64, end_val: i64, body: i64) (r: i64)
{
    mut r = emit_node(13, var_name, start, end_val, body)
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
    mut r = emit_node(18, pattern, bind_var, body, 0)
}

fn emit_closure(param_count: i64, params: i64, body: i64) (r: i64)
{
    mut r = emit_node(27, param_count, params, body, 0)
}

fn emit_func(name: i64, params: i64, rets: i64, body: i64) (r: i64)
{
    if g_is_coro == 1 {
        mut r = emit_node(24, name, params, rets, body)
    } else {
        mut r = emit_node(19, name, params, rets, body)
    }
}

fn emit_stmtlist(stmt: i64, next: i64) (r: i64)
{
    mut r = emit_node(20, 0, stmt, next, 0)
}

// Type table management
fn type_init() (r: i64)
{
    let i: i64 = 0
    mut g_type_name = malloc(8192)
    mut g_type_elem = malloc(8192)
    mut g_type_count = 0
    mut r = 0
}

fn type_add(name: i64, elem_id: i64) (r: i64)
{
    let id: i64 = 0
    mut id = g_type_count + 1
    let th: i64 = 0
    mut th = str_hash(name)
    __mem_store(g_type_name + g_type_count * 8, th)
    __mem_store(g_type_elem + g_type_count * 8, elem_id)
    mut g_type_count = id
    mut r = id
}

fn type_lookup(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = 0
    mut i = 0
    while i < g_type_count {
        if __mem_load(g_type_name + i * 8) == h {
            mut r = i + 1
            mut i = g_type_count
        }
        mut i = i + 1
    }
    mut r = 0
}

// Parse a type, including stream<T>
// Returns: a type name string pointer (for simple types)
//          or a stream type name pointer (for stream<T>)
// The stream type is registered in the type table.
fn parse_type_ext() (r: i64)
{
    let t: i64 = 0
    // Check for *T (pointer type)
    if is_op(42) == 1 {
        mut r = advance()
        let inner: i64 = 0
        mut inner = parse_type_ext()
        mut r = inner
    } else {
    if cur_type() == 1 {
        mut t = cur_val()
        mut r = advance()
        // Check for stream<T>
        if is_op(60) == 1 {
            // stream< ... >
            mut r = advance()
            let elem: i64 = 0
            mut elem = parse_type_ext()
            if is_op(62) == 1 { mut r = advance() }
            // Register stream type: name=base type name, elem=element type
            // Just return the base type name for now — the stream info
            // is recorded but codegen treats it as the element type
            let id: i64 = 0
            mut id = type_add(t, 0)
        } else {
            mut r = t
        }
    }
    }
    mut r = t
}

fn emit_param(name: i64, ty: i64) (r: i64)
{
    mut r = emit_node(21, name, ty, 0, 0)
}

fn emit_elseif(cond: i64, then_blk: i64, next_else: i64) (r: i64)
{
    mut r = emit_node(22, 0, cond, then_blk, next_else)
}

// --- bool or integer, for the ! operator ---------------------------------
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
// types.  The bootstrap follows the same list (_expr_is_bool in
// bootstrap/compiler.c).

fn is_bool_type(ty: i64) (r: i64)
{
    mut r = 0
    if ty > 0 {
        if __byte_load(ty, 0) == 98 {
            if __byte_load(ty, 1) == 111 {
                if __byte_load(ty, 2) == 111 {
                    if __byte_load(ty, 3) == 108 {
                        if __byte_load(ty, 4) == 0 {
                            mut r = 1
                        }
                    }
                }
            }
        }
    }
}

// 1 for the name true, 0 for false, -1 for any other name.
fn bool_literal(name: i64) (r: i64)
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
fn emit_name(name: i64) (r: i64)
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
// bootstrap scopes names.
fn bool_var_set(name: i64, is_bool: i64) (r: i64)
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

// A condition, or an operand of && or ||.  The ! of an integer is an
// integer: it is 0 only for -1, so as a condition it is almost always a
// mistake, and Rust rejects it.  It is an error here too, in place of a
// guess at what was meant.
fn cond_check(nd: i64) (r: i64)
{
    if __mem_load(g_ast_kind + nd * 8) == 6 {
        if __mem_load(g_ast_val + nd * 8) == 126 {
            mut r = parse_error("! of an integer is the bitwise not and cannot be a condition: compare with == 0, or declare the value as bool")
        }
    }
    mut r = nd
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
                if is_bool_type(__mem_load(g_tok_val + i * 8)) == 1 {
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
                if is_bool_type(__mem_load(g_tok_val + (start + 3) * 8)) == 1 {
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

fn parse_closure() (r: i64)
{
    let pcount: i64 = 0
    let pname: i64 = 0
    let first_p: i64 = 0
    let last_p: i64 = 0
    let pwrap: i64 = 0
    let cbody: i64 = 0
    let pdone: i64 = 0
    let saved_bool: i64 = 0
    mut saved_bool = g_bool_var_count
    mut r = advance()
    // Parameters are names separated by commas, up to the closing '|'.
    // Any other token ends the list with an error.  The loop used to keep
    // waiting for '|' without consuming such a token, so a typed parameter
    // (|x: i64|) or a missing '|' made the compiler run forever.
    while pdone == 0 {
        if is_op(124) == 1 {
            mut pdone = 1
        } else {
            if cur_type() == 1 {
                mut pname = cur_val()
                mut r = advance()
                mut r = bool_var_set(pname, 0)
                mut pwrap = emit_stmtlist(emit_param(pname, 0), 0)
                if first_p == 0 {
                    mut first_p = pwrap
                } else {
                    __mem_store(g_ast_b + last_p * 8, pwrap)
                }
                mut last_p = pwrap
                mut pcount = pcount + 1
                if is_op(44) == 1 { mut r = advance() }
            } else {
                mut r = parse_error("closure: expected a parameter name or '|'")
                mut pdone = 1
            }
        }
    }
    if is_op(124) == 1 { mut r = advance() }
    mut cbody = parse_expr()
    mut g_bool_var_count = saved_bool
    mut r = emit_closure(pcount, first_p, cbody)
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
        mut r = advance()
        mut nd = emit_closure(0, 0, parse_expr())
    } else {
    if t == 2 {
        mut nd = emit_int(cur_val())
        mut r = advance()
    } else {
        if t == 6 {
            let fptr: i64 = 0
            let ip: i64 = 0
            let fv: i64 = 0
            let fd: i64 = 0
            mut fptr = cur_val()
            mut ip = __mem_load(fptr)
            mut fv = __mem_load(fptr + 8)
            mut fd = __mem_load(fptr + 16)
            mut nd = emit_float(ip, fv, fd)
            mut r = advance()
        } else {
        if t == 3 {
            mut nd = emit_str(cur_val())
            mut r = advance()
        } else {
            if t == 1 {
                mut name = cur_val()
                mut r = advance()
                if is_op(40) == 1 {
                    mut r = advance()
                    if is_op(41) == 0 {
                        mut first_arg = parse_expr()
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
                    if is_op(41) == 1 { mut r = advance() }
                    mut nd = emit_call(name, first_arg)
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
                                        mut r = advance()
                        let sl_first: i64 = 0
                        let sl_last: i64 = 0
                        while is_op(125) == 0 {
                            if cur_type() == 0 {
                                mut r = 1
                                mut sl_first = 0 - 1
                            } else {
                                if cur_type() == 1 {
                                    let fname: i64 = 0
                                    mut fname = cur_val()
                                    mut r = advance()
                                    if is_op(58) == 1 {
                                        mut r = advance()
                                    }
                                    let fval: i64 = 0
                                    mut fval = parse_expr()
                                    let field_assign: i64 = 0
                                    mut field_assign = emit_assign(emit_ident(fname), fval)
                                    let wrapper: i64 = 0
                                    mut wrapper = emit_stmtlist(field_assign, 0)
                                    if sl_first == 0 {
                                        mut sl_first = wrapper
                                    } else {
                                        __mem_store(g_ast_b + sl_last * 8, wrapper)
                                    }
                                    mut sl_last = wrapper
                                }
                            }
                            if is_op(44) == 1 {
                                mut r = advance()
                            } else {
                                if cur_type() != 0 {
                                    if cur_type() != 1 {
                                        if is_op(125) == 0 {
                                            mut r = advance()
                                        }
                                    }
                                }
                            }
                        }
                        if is_op(125) == 1 {
                            mut r = advance()
                        }
                        mut nd = sl_first
                    } else {
                                        mut nd = emit_name(name)
                    }
                }
            } else {
                if is_op(40) == 1 {
                    mut r = advance()
                    mut nd = parse_expr()
                    if is_op(41) == 1 { mut r = advance() }
                } else {
                    mut nd = emit_node(0, 0, 0, 0, 0)
                    mut r = advance()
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
    let fname: i64 = 0
    let idx: i64 = 0
    mut nd = parse_primary()
    mut g_done = 0
    while g_done == 0 {
        if is_op(46) == 1 {
            mut r = advance()
            mut fname = 0
            if cur_type() == 1 {
                mut fname = cur_val()
                mut r = advance()
            }
            mut nd = emit_field(fname, nd)
        } else {
            if is_op(91) == 1 {
                mut r = advance()
                mut idx = parse_expr()
                if is_op(93) == 1 { mut r = advance() }
                mut nd = emit_index(nd, idx)
            } else {
                mut g_done = 1
            }
        }
    }
    mut r = nd
}

fn parse_unary() (r: i64)
{
    let nd: i64 = 0
    let operand: i64 = 0
    if is_op(45) == 1 {
        mut r = advance()
        mut operand = parse_unary()
        mut nd = emit_unop(45, operand)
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
                    mut nd = parse_postfix()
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

fn mul_op() (r: i64)
{
    mut r = 0
    if is_op(42) == 1 { mut r = 42 }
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
    if is_op(45) == 1 { mut r = 45 }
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
    while is_op(38) == 1 {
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
        mut r = advance()
        mut rhs = parse_bit_or()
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

fn parse_logic_and() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_eq_ne()
    while is_op(9798) == 1 {
        mut r = advance()
        mut rhs = parse_eq_ne()
        mut nd = emit_binop(9798, cond_check(nd), cond_check(rhs))
    }
    mut r = nd
}

fn parse_expr() (r: i64)
{
    let nd: i64 = 0
    let rhs: i64 = 0
    mut nd = parse_logic_and()
    while is_op(31870) == 1 {
        mut r = advance()
        mut rhs = parse_logic_and()
        mut nd = emit_binop(31870, cond_check(nd), cond_check(rhs))
    }
    mut r = nd
}

fn parse_type() (r: i64)
{
    let t: i64 = 0
    if cur_type() == 1 {
        mut t = cur_val()
        mut r = advance()
    }
    mut r = t
}

fn parse_params() (r: i64)
{
    let pname: i64 = 0
    let pty: i64 = 0
    let first: i64 = 0
    let last: i64 = 0
    let params_done: i64 = 0
    if is_op(40) == 1 { mut r = advance() }
    while params_done == 0 {
        if is_op(41) == 1 {
            mut params_done = 1
        } else {
            if cur_type() == 0 {
                mut params_done = 1
            } else {
                if cur_type() == 1 {
                    mut pname = cur_val()
                    mut r = advance()
                    if is_op(58) == 1 { mut r = advance() }
                    mut pty = parse_type_ext()
                    mut r = bool_var_set(pname, is_bool_type(pty))
                    let p: i64 = 0
                    mut p = emit_param(pname, pty)
                    let wrapper: i64 = 0
                    mut wrapper = emit_stmtlist(p, 0)
                    if first == 0 {
                        mut first = wrapper
                    } else {
                        __mem_store(g_ast_b + last * 8, wrapper)
                    }
                    mut last = wrapper
                } else {
                    if is_op(44) == 1 {
                        mut r = advance()
                    } else {
                        if is_op(41) == 0 {
                            mut r = advance()
                        }
                    }
                }
            }
        }
    }
    if is_op(41) == 1 { mut r = advance() }
    mut r = first
}

fn parse_block() (r: i64)
{
    let first: i64 = 0
    let last: i64 = 0
    let s: i64 = 0
    let wrapper: i64 = 0
    let blk_done: i64 = 0
    if is_op(123) == 1 { mut r = advance() }
    while blk_done == 0 {
        if is_op(125) == 1 {
            mut blk_done = 1
        } else {
            if cur_type() == 0 {
                mut blk_done = 1
            } else {
                mut s = parse_stmt()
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
    if is_op(125) == 1 { mut r = advance() }
    mut r = first
}

fn parse_let() (r: i64)
{
    let name: i64 = 0
    let ty: i64 = 0
    let init: i64 = 0
    let target: i64 = 0
    let idx: i64 = 0
    let is_index: i64 = 0
    let is_decl: i64 = 0
    let plain_init: i64 = 0
    // let declares, mut assigns
    mut is_decl = is_kw(2)
    mut r = advance()
    if is_kw(3) == 1 {
        mut r = advance()
    }
    if cur_type() == 1 {
        mut name = cur_val()
        mut target = emit_ident(name)
        mut r = advance()
    }
    if is_op(91) == 1 {
        mut is_index = 1
        mut r = advance()
        mut idx = parse_expr()
        if is_op(93) == 1 { mut r = advance() }
        mut target = emit_index(target, idx)
    }
    while is_op(46) == 1 {
        mut is_index = 1
        mut r = advance()
        let fname2: i64 = 0
        mut fname2 = 0
        if cur_type() == 1 {
            mut fname2 = cur_val()
            mut r = advance()
        }
        mut target = emit_field(fname2, target)
    }
    if is_op(58) == 1 { mut r = advance() }
    if cur_type() == 1 { mut ty = parse_type_ext() }
    if is_op(61) == 1 {
        mut r = advance()
        mut init = parse_expr()
        mut plain_init = 1
    }
    // For the ! operator: a declared type decides whether the name is a
    // bool; without one a let takes it from its value, as in Rust.
    if name != 0 {
        if is_index == 0 {
            if ty != 0 {
                mut r = bool_var_set(name, is_bool_type(ty))
            } else {
                if is_decl == 1 {
                    if plain_init == 1 {
                        mut r = bool_var_set(name, is_bool_node(init))
                    } else {
                        mut r = bool_var_set(name, 0)
                    }
                }
            }
        }
    }
    if is_op(11069) == 1 {
        mut r = advance()
        mut init = parse_expr()
        mut init = emit_binop(43, target, init)
        mut is_index = 1
    }
    if is_op(11581) == 1 {
        mut r = advance()
        mut init = parse_expr()
        mut init = emit_binop(45, target, init)
        mut is_index = 1
    }
    if is_op(10813) == 1 {
        mut r = advance()
        mut init = parse_expr()
        mut init = emit_binop(42, target, init)
        mut is_index = 1
    }
    if is_op(12093) == 1 {
        mut r = advance()
        mut init = parse_expr()
        mut init = emit_binop(47, target, init)
        mut is_index = 1
    }
    if is_op(9533) == 1 {
        mut r = advance()
        mut init = parse_expr()
        mut init = emit_binop(37, target, init)
        mut is_index = 1
    }
    if is_index == 1 {
        mut r = emit_assign(target, init)
    } else {
        mut r = emit_let(name, ty, init)
    }
}

fn parse_assign() (r: i64)
{
    let name: i64 = 0
    let fname: i64 = 0
    let idx: i64 = 0
    let target: i64 = 0
    let val: i64 = 0
    mut r = advance()
    if cur_type() == 1 {
        mut name = cur_val()
        mut target = emit_ident(name)
        mut r = advance()
        mut g_done = 0
        while g_done == 0 {
            if is_op(46) == 1 {
                mut r = advance()
                mut fname = 0
                if cur_type() == 1 {
                    mut fname = cur_val()
                    mut r = advance()
                }
                mut target = emit_field(fname, target)
            } else {
                if is_op(91) == 1 {
                    mut r = advance()
                    mut idx = parse_expr()
                    if is_op(93) == 1 { mut r = advance() }
                    mut target = emit_index(target, idx)
                } else {
                    mut g_done = 1
                }
            }
        }
    }
    if is_op(61) == 1 { mut r = advance() }
    if is_op(11069) == 1 {
        mut r = advance()
        mut val = parse_expr()
        mut r = emit_assign(target, emit_binop(43, target, val))
    } else {
        if is_op(11581) == 1 {
            mut r = advance()
            mut val = parse_expr()
            mut r = emit_assign(target, emit_binop(45, target, val))
        } else {
            if is_op(10813) == 1 {
                mut r = advance()
                mut val = parse_expr()
                mut r = emit_assign(target, emit_binop(42, target, val))
            } else {
                if is_op(12093) == 1 {
                    mut r = advance()
                    mut val = parse_expr()
                    mut r = emit_assign(target, emit_binop(47, target, val))
                } else {
                    if is_op(9533) == 1 {
                        mut r = advance()
                        mut val = parse_expr()
                        mut r = emit_assign(target, emit_binop(37, target, val))
                    } else {
                        mut val = parse_expr()
                        mut r = emit_assign(target, val)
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
    mut cond = cond_check(parse_expr())
    mut then_blk = parse_block()
    if is_kw(5) == 1 {
        mut r = advance()
        mut else_blk = parse_block()
    }
    mut r = emit_if(cond, then_blk, else_blk)
}

fn parse_while() (r: i64)
{
    let cond: i64 = 0
    let body: i64 = 0
    let saved_bool: i64 = 0
    mut r = advance()
    mut cond = cond_check(parse_expr())
    mut saved_bool = g_bool_var_count
    mut body = parse_block()
    mut g_bool_var_count = saved_bool
    mut r = emit_while(cond, body)
}

fn parse_return() (r: i64)
{
    let val: i64 = 0
    mut r = advance()
    if is_op(125) == 0 {
        if cur_type() == 0 {
        } else {
            mut val = parse_expr()
        }
    }
    mut r = emit_return(val)
}

fn parse_yield() (r: i64)
{
    let val: i64 = 0
    mut r = advance()
    if is_op(125) == 0 {
        if cur_type() == 0 {
        } else {
            mut val = parse_expr()
        }
    }
    mut r = emit_yield(val)
}

fn parse_for() (r: i64)
{
    let var_name: i64 = 0
    let start: i64 = 0
    let end_val: i64 = 0
    let body: i64 = 0
    let saved_bool: i64 = 0
    mut saved_bool = g_bool_var_count
    mut r = advance()
    if cur_type() == 1 {
        mut var_name = cur_val()
        mut r = advance()
    }
    if is_kw(27) == 1 {
        mut r = advance()
    } else {
        if cur_type() == 1 { mut r = advance() }
    }
    mut start = parse_expr()
    if is_op(11822) == 1 {
        mut r = advance()
        mut end_val = parse_expr()
    }
    // The loop variable is an integer inside the body, whatever the name
    // meant outside.
    if var_name != 0 { mut r = bool_var_set(var_name, 0) }
    mut body = parse_block()
    mut g_bool_var_count = saved_bool
    mut r = emit_for(var_name, start, end_val, body)
}

fn parse_match() (r: i64)
{
    let scrutinee: i64 = 0
    let pattern: i64 = 0
    let bind_var: i64 = 0
    let body: i64 = 0
    let first_case: i64 = 0
    let c: i64 = 0
    mut r = advance()
    mut scrutinee = parse_expr()
    if is_op(123) == 1 { mut r = advance() }
    while is_op(125) == 0 {
        if cur_type() == 0 {
            mut r = 1
        } else {
            if cur_type() == 1 {
                mut pattern = cur_val()
                mut r = advance()
                mut bind_var = 0
                if is_op(40) == 1 {
                    mut r = advance()
                    if cur_type() == 1 {
                        mut bind_var = cur_val()
                        mut r = advance()
                    }
                    if is_op(41) == 1 { mut r = advance() }
                }
                if is_op(125) == 1 {
                    mut r = 1
                } else {
                    if is_op(15742) == 1 { mut r = advance() }
                    if is_op(123) == 1 {
                        // SYNTAX.md: match_arm = pattern "=>" expression.  A block
                        // is not an expression, and what came out of parsing one
                        // here was a match that did nothing.
                        mut r = parse_error("a match arm takes one expression, not a block: write PATTERN => mut x = value")
                        mut body = parse_block()
                    } else {
                        mut body = parse_stmt()
                    }
                    mut c = emit_case(pattern, bind_var, body)
                    if first_case == 0 {
                        mut first_case = c
                    } else {
                        mut first_case = emit_stmtlist(c, first_case)
                    }
                    if is_op(44) == 1 { mut r = advance() }
                }
            } else {
                mut r = advance()
            }
        }
    }
    if is_op(125) == 1 { mut r = advance() }
    mut r = emit_match(scrutinee, first_case)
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
                                            mut r = parse_expr()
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

fn parse_fn() (r: i64)
{
    let name: i64 = 0
    let fnode: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let body: i64 = 0
    let was_coro: i64 = 0
    mut was_coro = g_is_coro
    if is_kw(16) == 1 {
        mut g_is_coro = 1
    } else {
        mut g_is_coro = 0
    }
    mut r = advance()
    if cur_type() == 1 {
        mut name = cur_val()
        mut r = advance()
    }
    mut g_bool_var_count = 0
    // Skip generic type parameters <T> (type erasure: T becomes i64)
    if is_op(60) == 1 {
        mut r = advance()
        while is_op(62) == 0 {
            if cur_type() == 0 { mut r = 1 } else { mut r = advance() }
        }
        if is_op(62) == 1 { mut r = advance() }
    }
    mut params = parse_params()
    if is_op(40) == 1 {
        mut rets = parse_params()
    }
    mut body = parse_block()
    mut fnode = emit_func(name, params, rets, body)
    mut g_func_list = emit_stmtlist(fnode, g_func_list)
    mut g_is_coro = was_coro
    mut r = fnode
}
fn parse_glob_decl() (r: i64)
{
    let gidx: i64 = 0
    mut r = advance()
    if cur_type() == 1 {
        mut gidx = glob_add(cur_val())
        mut r = advance()
    }
    if is_op(58) == 1 {
        mut r = advance()
        if cur_type() == 1 { mut r = parse_type_ext() }
    }
    if is_op(61) == 1 {
        mut r = advance()
        if cur_type() == 2 {
            __mem_store(g_glob_val + gidx * 8, cur_val())
            mut r = advance()
        } else {
            if cur_type() != 0 { mut r = parse_expr() }
        }
    }
    mut r = 0
}

// Parse: graph IDENT { source("...") |> func |> sink("...") }
fn parse_graph() (r: i64)
{
    let gname: i64 = 0
    let src_uri: i64 = 0
    let sink_uri: i64 = 0
    __mem_store(g_graph_block_starts + g_graph_block_count * 8, g_graph_count)
    mut r = advance()
    if cur_type() == 1 { mut gname = cur_val() }
    if cur_type() == 1 { mut r = advance() }
    if is_op(123) == 1 { mut r = advance() }
    while is_op(125) == 0 {
        if cur_type() == 0 { mut r = 1 } else {
            if cur_type() == 1 {
                let nname: i64 = 0
                let b0: i64 = 0
                let b1: i64 = 0
                mut nname = cur_val()
                mut r = advance()
                mut b0 = __byte_load(nname, 0)
                mut b1 = __byte_load(nname, 1)
                if is_op(40) == 1 {
                    let arg_idx: i64 = 0
                    mut r = advance()
                    while is_op(41) == 0 {
                        let is_cl: i64 = 0
                        mut is_cl = 0
                        if is_op(124) == 1 {
                            let cl_nd: i64 = 0
                            mut cl_nd = parse_closure()
                            __mem_store(g_graph_closures + g_graph_count * 8, cl_nd)
                            mut is_cl = 1
                            mut arg_idx = arg_idx + 100
                        }
                        if is_op(31870) == 1 {
                            if is_cl == 0 {
                                mut r = advance()
                                let cl_nd2: i64 = 0
                                mut cl_nd2 = emit_closure(0, 0, parse_expr())
                                __mem_store(g_graph_closures + g_graph_count * 8, cl_nd2)
                                mut is_cl = 1
                                mut arg_idx = arg_idx + 100
                            }
                        }
                        if is_cl == 0 {
                            if cur_type() == 3 {
                                if b0 == 115 {
                                    if b1 == 111 { mut src_uri = cur_val() }
                                    if b1 == 105 { mut sink_uri = cur_val() }
                                }
                            }
                            if cur_type() == 1 {
                                if b0 == 109 { if b1 == 97 { mut nname = cur_val() } }
                                if b0 == 102 { if b1 == 105 { mut nname = cur_val() } }
                                if b0 == 114 { if b1 == 101 { mut nname = cur_val() } }
                            }
                            if cur_type() == 2 {
                                if b0 == 114 {
                                    if b1 == 101 {
                                        __mem_store(g_graph_reduces + g_graph_count * 8, cur_val())
                                    }
                                }
                            }
                        }
                        if arg_idx < 100 {
                            mut arg_idx = arg_idx + 1
                            if cur_type() == 0 { mut r = 1 } else { mut r = advance() }
                        } else {
                            mut arg_idx = arg_idx - 100
                        }
                    }
                    if is_op(41) == 1 { mut r = advance() }
                }
                if b0 != 115 {
                    let has_closure: i64 = 0
                    mut has_closure = __mem_load(g_graph_closures + g_graph_count * 8)
                    if has_closure > 0 {
                        __mem_store(g_graph_types + g_graph_count * 8, 4)
                        if b0 == 102 { if b1 == 105 {
                            __mem_store(g_graph_types + g_graph_count * 8, 5)
                        } }
                        if b0 == 114 { if b1 == 101 {
                            __mem_store(g_graph_types + g_graph_count * 8, 6)
                        } }
                    }
                    if has_closure == 0 {
                        __mem_store(g_graph_transforms + g_graph_count * 8, nname)
                        __mem_store(g_graph_types + g_graph_count * 8, 0)
                        if b0 == 109 {
                            if b1 == 97 {
                                __mem_store(g_graph_types + g_graph_count * 8, 1)
                            }
                        }
                        if b0 == 102 {
                            if b1 == 105 {
                                __mem_store(g_graph_types + g_graph_count * 8, 2)
                            }
                        }
                        if b0 == 114 {
                            if b1 == 101 {
                                __mem_store(g_graph_types + g_graph_count * 8, 3)
                            }
                        }
                    }
                    mut g_graph_count = g_graph_count + 1
                }
            }
            if is_op(PIPE_CODE) == 1 { mut r = advance() }
        }
    }
    if is_op(125) == 1 { mut r = advance() }
    __mem_store(g_graph_src_uris + g_graph_block_count * 8, src_uri)
    __mem_store(g_graph_sink_uris + g_graph_block_count * 8, sink_uri)
    mut g_graph_block_count = g_graph_block_count + 1
    mut r = 0
}

// Parse: import "filename"
// Reads the file, lexes it, and parses its declarations into the current AST.
// This is a textual inclusion mechanism (like C's #include).
fn parse_import() (r: i64)
{
    let saved_src: i64 = 0
    let saved_size: i64 = 0
    let saved_pos: i64 = 0
    let saved_tok_idx: i64 = 0
    let saved_tok_count: i64 = 0
    let imp_path: i64 = 0
    let imp_fp: i64 = 0
    let imp_src: i64 = 0
    let imp_size: i64 = 0
    mut r = advance()
    if cur_type() == 3 {
        mut imp_path = cur_val()
        mut r = advance()
        mut imp_fp = fopen(imp_path, "r")
        // See do_parse: a failed open is negative on Linux and a small
        // positive error number on macOS, never 0.
        if imp_fp < 3 {
            mut r = parse_error("import: file not found")
            mut r = 1
        } else {
            mut imp_src = malloc(1048576)
            mut imp_size = fread(imp_src, 1, 1048575, imp_fp)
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
            mut r = lex()
            mut g_tok_idx = imp_tok_start
            mut r = parse_program()
            mut g_src = saved_src
            mut g_size = saved_size
            mut g_pos = saved_pos
            mut g_tok_idx = saved_tok_idx
            mut g_line = saved_line
            mut g_tok_start_line = saved_start_line
            mut r = 0
        }
    } else {
        mut r = parse_error("import: expected string")
        mut r = 1
    }
}

// mod name;  -> loads name.al from current directory, parses inline
fn parse_mod() (r: i64)
{
    let mod_name: i64 = 0
    let mod_path: i64 = 0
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
            mut mod_src = malloc(1048576)
            mut mod_size = fread(mod_src, 1, 1048575, mod_fp)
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
            mut r = lex()
            mut g_tok_idx = saved_tok_count
            mut r = parse_program()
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
// version "x.y.z" - declares the package version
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
    mut r = 0
}

fn parse_extern_decl() (r: i64)
{
    mut r = advance()
    if is_kw(1) == 1 {
        mut r = advance()
        if cur_type() == 1 { mut r = advance() }
        if is_op(40) == 1 {
            mut r = advance()
            while is_op(41) == 0 {
                if cur_type() == 0 { mut r = 1 } else { mut r = advance() }
            }
            if is_op(41) == 1 { mut r = advance() }
        }
        if is_op(40) == 1 {
            mut r = advance()
            while is_op(41) == 0 {
                if cur_type() == 0 { mut r = 1 } else { mut r = advance() }
            }
            if is_op(41) == 1 { mut r = advance() }
        }
    }
    mut r = 0
}

fn parse_struct_decl() (r: i64)
{
    let sname: i64 = 0
    let fname: i64 = 0
    let foff: i64 = 0
    mut r = advance()
    if cur_type() == 1 {
        mut sname = cur_val()
        mut r = advance()
    }
    // Skip generic type parameters <T> (type erasure)
    if is_op(60) == 1 {
        mut r = advance()
        while is_op(62) == 0 {
            if cur_type() == 0 { mut r = 1 } else { mut r = advance() }
        }
        if is_op(62) == 1 { mut r = advance() }
    }
    mut foff = 0
    if is_op(123) == 1 { mut r = advance() }
    while is_op(125) == 0 {
        if cur_type() == 0 { mut r = 1 } else {
            if cur_type() == 1 {
                mut fname = cur_val()
                mut r = advance()
                if sname > 0 {
                    if fname > 0 {
                        mut r = sf_add(sname, fname, foff)
                    }
                }
                mut foff = foff + 8
            }
            if is_op(58) == 1 { mut r = advance() }
            if cur_type() == 1 {
                let ftype: i64 = 0
                mut ftype = cur_val()
                mut r = parse_type_ext()
                let fsize: i64 = 0
                mut fsize = struct_size_lookup(ftype)
                if fsize > 0 {
                    mut foff = foff + fsize - 8
                }
            }
            if is_op(44) == 1 { mut r = advance() }
        }
    }
    if is_op(125) == 1 { mut r = advance() }
    if sname > 0 {
        mut r = st_add(sname, foff)
    }
    mut r = 0
}

fn parse_enum_decl() (r: i64)
{
    let en_tag: i64 = 0
    let en_name: i64 = 0
    let en_has_arg: i64 = 0
    mut en_tag = 0
    mut r = advance()
    if cur_type() == 1 { mut r = advance() }
    if is_op(123) == 1 { mut r = advance() }
    while is_op(125) == 0 {
        if cur_type() == 0 { mut r = 1 } else {
            if cur_type() == 1 {
                mut en_name = cur_val()
                mut r = advance()
                mut en_has_arg = 0
                if is_op(40) == 1 {
                    mut en_has_arg = 1
                    mut r = advance()
                    while is_op(41) == 0 {
                        if cur_type() == 0 { mut r = 1 } else { mut r = advance() }
                    }
                    if is_op(41) == 1 { mut r = advance() }
                }
                mut r = enum_add(en_name, en_tag, en_has_arg)
                mut en_tag = en_tag + 1
            }
            if is_op(44) == 1 { mut r = advance() }
        }
    }
    if is_op(125) == 1 { mut r = advance() }
    mut r = 0
}

// Error reporting.  compile_error() prints "error: <msg>: <name>" on
// stderr and counts the error.  When the count is not zero, do_codegen
// writes no output file and run_compiler returns 1.
let g_compile_errors: i64 = 0
let g_err_nl: i64 = 0

fn err_puts(s: i64) (r: i64)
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

// name may be 0 when the message needs no name.
fn compile_error(msg: i64, name: i64) (r: i64)
{
    mut g_compile_errors = g_compile_errors + 1
    mut r = err_puts("error: ")
    mut r = err_puts(msg)
    if name != 0 {
        mut r = err_puts(": ")
        mut r = err_puts(name)
    }
    mut r = err_newline()
    mut r = 0
}

// Print error message with line number
fn parse_error(msg: i64) (r: i64)
{
    mut r = puts("Parse error at line:")
    mut r = print_line_num(cur_line())
    mut r = puts(msg)
    // Also on stderr, and counted, so that the compiler stops with status 1.
    mut r = compile_error(msg, 0)
    mut r = 0
}

// Print "line N\n" to stdout by converting N to decimal manually
fn print_line_num(n: i64) (r: i64)
{
    let buf: i64 = 0
    let pos: i64 = 0
    let tmp: i64 = 0
    mut buf = malloc(32)
    mut pos = 30
    if n == 0 {
        mut r = __byte_store(buf, 30, 48)
        mut pos = 29
    } else {
        mut tmp = n
        while tmp > 0 {
            let digit: i64 = 0
            mut digit = tmp % 10
            mut r = __byte_store(buf, pos, digit + 48)
            mut pos = pos - 1
            mut tmp = tmp / 10
        }
    }
    mut r = __byte_store(buf, pos, 10)
    let write_buf: i64 = 0
    mut write_buf = buf + pos
    let len: i64 = 0
    mut len = 31 - pos
    mut r = sys_write(1, write_buf, len)
    mut r = 0
}

fn parse_route_decl() (r: i64)
{
    let route_name: i64 = 0
    let bind_var: i64 = 0
    let cond_node: i64 = 0
    let handler_name: i64 = 0
    let is_default: i64 = 0
    let save_base: i64 = 0
    mut r = advance()
    if cur_type() == 1 {
        mut route_name = cur_val()
        mut r = advance()
    }
    mut r = route_add(route_name)
    if is_op(123) == 1 { mut r = advance() }
    while is_op(125) == 0 {
        if cur_type() == 0 { mut r = 1 } else {
            mut is_default = 0
            mut cond_node = 0
            mut bind_var = 0
            if is_op(95) == 1 { mut is_default = 1 mut r = advance() }
            if is_default == 0 {
                if cur_type() == 1 {
                    mut bind_var = cur_val()
                    mut r = route_set_bind_var(bind_var)
                    mut r = advance()
                    if is_kw(4) == 1 { mut r = advance() mut cond_node = parse_expr() }
                }
            }
            if is_op(15742) == 1 { mut r = advance() }
            mut handler_name = 0
            if cur_type() == 1 { mut handler_name = cur_val() mut r = advance() }
            if is_op(40) == 1 {
                mut r = advance()
                while is_op(41) == 0 { if cur_type() == 0 { mut r = 1 } else { mut r = advance() } }
                if is_op(41) == 1 { mut r = advance() }
            }
            if is_default == 1 { mut r = route_arm_add(0, handler_name) } else { mut r = route_arm_add(cond_node, handler_name) }
            if is_op(44) == 1 { mut r = advance() }
        }
    }
    if is_op(125) == 1 { mut r = advance() }
    mut save_base = (g_route_count - 1) * 40
    __mem_store(g_route_state + save_base + 32, g_route_name)
    __mem_store(g_route_state + save_base + 40, __mem_load(g_route_state + 0))
    __mem_store(g_route_state + save_base + 48, __mem_load(g_route_state + 8))
    __mem_store(g_route_state + save_base + 56, __mem_load(g_route_state + 16))
    __mem_store(g_route_state + save_base + 64, __mem_load(g_route_state + 24))
    mut r = 0
}

fn parse_route_extend() (r: i64)
{
    mut r = advance()
    if cur_type() == 1 { mut r = advance() }
    if is_op(123) == 1 {
        mut r = advance()
        while is_op(125) == 0 {
            if cur_type() == 0 { mut r = 1 } else {
                while is_op(15742) == 0 { if cur_type() == 0 { mut r = 1 } else { mut r = advance() } }
                if is_op(15742) == 1 { mut r = advance() if cur_type() == 1 { mut r = advance() } }
                if is_op(44) == 1 { mut r = advance() }
            }
        }
        if is_op(125) == 1 { mut r = advance() }
    }
    mut r = 0
}

fn parse_pipeline_decl() (r: i64)
{
    mut r = advance()
    if cur_type() == 1 { mut r = advance() }
    if is_op(123) == 1 {
        mut r = advance()
        while is_op(125) == 0 { if cur_type() == 0 { mut r = 1 } else { mut r = advance() } }
        if is_op(125) == 1 { mut r = advance() }
    }
    mut r = 0
}

fn parse_program() (r: i64)
{
    let handled: i64 = 0
    mut r = bool_prescan()
    while cur_type() != 0 {
        mut handled = 0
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
        if handled == 0 { if is_kw(25) == 1 { mut r = parse_route_extend() mut handled = 1 } }
        if handled == 0 { if is_kw(26) == 1 { mut r = parse_pipeline_decl() mut handled = 1 } }
        if handled == 0 { mut r = advance() }
    }
}
// === Code Generator: AST -> aarch64 machine code -> Mach-O ===
// Stack machine approach: expressions evaluated into X0, temps on stack

// Machine code buffer
let g_code: i64 = 0
let g_code_pos: i64 = 0

// Variable table (name string offset -> stack offset from FP)
let g_var_name: i64 = 0
let g_var_off: i64 = 0
let g_var_type: i64 = 0
let g_var_count: i64 = 0
let g_sf_struct: i64 = 0
let g_sf_field: i64 = 0
let g_sf_off: i64 = 0
let g_sf_count: i64 = 0
let g_sf_cur_struct: i64 = 0
// The size of every struct in bytes, nested structs included, as
// parse_struct_decl counted its field offsets (hash of the name, size).
let g_st_name: i64 = 0
let g_st_size: i64 = 0
let g_st_count: i64 = 0
let g_call_name: i64 = 0
let g_stack_depth: i64 = 0
let g_verify_errors: i64 = 0
let g_func_start_depth: i64 = 0
let g_dfvm: i64 = 0
let g_dfvm_str_buf: i64 = 0
let g_dfvm_str_buf_pos: i64 = 0
let g_dfvm_chan_pool: i64 = 0
let g_dfvm_chan_next: i64 = 0
// --emit-dfvm-asm: 1 makes the DFVM emitter write assembly text into
// g_da_buf instead of bytecode (see "DFVM assembly text" below).
let g_dfvm_text: i64 = 0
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
let g_dfvm_loop: i64 = 0
let g_dfvm_loop_head: i64 = 0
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
// The list of the program's functions in the order of the source
// (dfvm_all_funcs), for dfvm_is_coro.
let g_dfvm_funcs: i64 = 0
let g_str_const: i64 = 0
let g_str_const_count: i64 = 0
let g_adr_patch_pos: i64 = 0
let g_adr_patch_idx: i64 = 0
let g_fn_adr_patch_pos: i64 = 0
let g_fn_adr_patch_name: i64 = 0
let g_adr_patch_count: i64 = 0
let g_fn_adr_patch_count: i64 = 0
// break and continue.  A loop may hold any number of each, and loops nest,
// so the positions of their branches go on two stacks.  A loop remembers
// how deep the stacks were when it began; at its end it points everything
// recorded since then at the right place and drops it (loop_patch).
// g_loop_depth counts the loops open in the function being generated.
let g_break_list: i64 = 0
let g_break_count: i64 = 0
let g_cont_list: i64 = 0
let g_cont_count: i64 = 0
let g_loop_depth: i64 = 0

// Function table (name string offset -> code offset)
let g_fn_name: i64 = 0
let g_fn_off: i64 = 0
let g_fn_is_coro: i64 = 0
let g_fn_count: i64 = 0

// Enum variant table (name -> tag, has_arg)
let g_enum_name: i64 = 0
let g_enum_tag: i64 = 0
let g_enum_has_arg: i64 = 0
let g_enum_count: i64 = 0

// Patch table for BL instructions (position -> function name)
let g_patch_pos: i64 = 0
let g_patch_name: i64 = 0
let g_patch_count: i64 = 0
let g_ext_name: i64 = 0
let g_ext_pos: i64 = 0
let g_ext_count: i64 = 0

// String table for Mach-O symbols

// Emit a 32-bit instruction (little-endian)
fn emit32(val: i64) (r: i64)
{
    __byte_store(g_code, g_code_pos, val & 255)
    __byte_store(g_code, g_code_pos + 1, (val >> 8) & 255)
    __byte_store(g_code, g_code_pos + 2, (val >> 16) & 255)
    __byte_store(g_code, g_code_pos + 3, (val >> 24) & 255)
    mut g_code_pos = g_code_pos + 4
    mut r = 0
}


// x86-64 registers (indices for encoding)
let X86_RAX: i64 = 0
let X86_RCX: i64 = 1
let X86_RDX: i64 = 2
let X86_RBX: i64 = 3
let X86_RSP: i64 = 4
let X86_RBP: i64 = 5
let X86_RSI: i64 = 6
let X86_RDI: i64 = 7
let X86_R8: i64 = 8
let X86_R9: i64 = 9
let X86_R10: i64 = 10
let X86_R11: i64 = 11
let X86_R12: i64 = 12
let X86_R13: i64 = 13
let X86_R14: i64 = 14
let X86_R15: i64 = 15

// Socket syscall numbers (macOS aarch64 defaults; updated per platform)
// Indices 83-91, byte offsets 664-728 in the global area
let SC_SOCKET: i64 = 97
let SC_BIND: i64 = 104
let SC_LISTEN: i64 = 106
let SC_ACCEPT: i64 = 30
let SC_CONNECT: i64 = 98
let SC_SEND: i64 = 9
let SC_RECV: i64 = 25
let SC_SETSOCKOPT: i64 = 105
let SC_GETSOCKOPT: i64 = 118

// === x86-64 byte emitter and helpers ===

fn emit_byte(val: i64) (r: i64)
{
    __byte_store(g_code, g_code_pos, val & 255)
    mut g_code_pos = g_code_pos + 1
    mut r = 0
}

fn emit_rex(w: i64, r: i64, x: i64, b: i64) (ret: i64)
{
    let rex: i64 = 0x40
    mut rex = 0x40 | ((w & 1) << 3) | ((r & 1) << 2) | ((x & 1) << 1) | (b & 1)
    if rex != 0x40 {
        mut ret = emit_byte(rex)
    }
    mut ret = 0
}

fn emit_modrm(mod_val: i64, reg: i64, rm: i64) (r: i64)
{
    mut r = emit_byte(((mod_val & 3) << 6) | ((reg & 7) << 3) | (rm & 7))
}

// === x86-64 instruction encoders ===

// MOV reg64, imm64
fn x86_mov_imm(rd: i64, imm: i64) (r: i64)
{
    mut r = emit_rex(1, 0, 0, (rd >> 3) & 1)
    mut r = emit_byte(0xB8 + (rd & 7))
    mut r = emit_disp_byte(imm, 0)
    mut r = emit_disp_byte(imm, 8)
    mut r = emit_disp_byte(imm, 16)
    mut r = emit_disp_byte(imm, 24)
    mut r = emit_disp_byte(imm, 32)
    mut r = emit_disp_byte(imm, 40)
    mut r = emit_disp_byte(imm, 48)
    mut r = emit_disp_byte(imm, 56)
}

// MOV reg64, reg64
fn x86_mov_reg(dst: i64, src: i64) (r: i64)
{
    mut r = emit_rex(1, (src >> 3) & 1, 0, (dst >> 3) & 1)
    mut r = emit_byte(0x89)
    mut r = emit_modrm(3, src & 7, dst & 7)
}

// ADD reg64, reg64
fn x86_add_reg(dst: i64, src: i64) (r: i64)
{
    mut r = emit_rex(1, (src >> 3) & 1, 0, (dst >> 3) & 1)
    mut r = emit_byte(0x01)
    mut r = emit_modrm(3, src & 7, dst & 7)
}

// SUB reg64, reg64
fn x86_sub_reg(dst: i64, src: i64) (r: i64)
{
    mut r = emit_rex(1, (src >> 3) & 1, 0, (dst >> 3) & 1)
    mut r = emit_byte(0x29)
    mut r = emit_modrm(3, src & 7, dst & 7)
}

// IMUL reg64, reg64
fn x86_mul_reg(dst: i64, src: i64) (r: i64)
{
    mut r = emit_rex(1, (dst >> 3) & 1, 0, (src >> 3) & 1)
    mut r = emit_byte(0x0F)
    mut r = emit_byte(0xAF)
    mut r = emit_modrm(3, dst & 7, src & 7)
}

// AND reg64, reg64
fn x86_and_reg(dst: i64, src: i64) (r: i64)
{
    mut r = emit_rex(1, (src >> 3) & 1, 0, (dst >> 3) & 1)
    mut r = emit_byte(0x21)
    mut r = emit_modrm(3, src & 7, dst & 7)
}

// OR reg64, reg64
fn x86_or_reg(dst: i64, src: i64) (r: i64)
{
    mut r = emit_rex(1, (src >> 3) & 1, 0, (dst >> 3) & 1)
    mut r = emit_byte(0x09)
    mut r = emit_modrm(3, src & 7, dst & 7)
}

// XOR reg64, reg64
fn x86_xor_reg(dst: i64, src: i64) (r: i64)
{
    mut r = emit_rex(1, (src >> 3) & 1, 0, (dst >> 3) & 1)
    mut r = emit_byte(0x31)
    mut r = emit_modrm(3, src & 7, dst & 7)
}

// SHL reg64, imm8
fn x86_shl_imm(dst: i64, count: i64) (r: i64)
{
    mut r = emit_rex(1, 0, 0, (dst >> 3) & 1)
    mut r = emit_byte(0xC1)
    mut r = emit_modrm(3, 4, dst & 7)
    mut r = emit_byte(count & 255)
}

// SHR reg64, imm8
fn x86_shr_imm(dst: i64, count: i64) (r: i64)
{
    mut r = emit_rex(1, 0, 0, (dst >> 3) & 1)
    mut r = emit_byte(0xC1)
    mut r = emit_modrm(3, 5, dst & 7)
    mut r = emit_byte(count & 255)
}

// CMP reg64, reg64
fn x86_cmp_reg(a: i64, b: i64) (r: i64)
{
    mut r = emit_rex(1, (b >> 3) & 1, 0, (a >> 3) & 1)
    mut r = emit_byte(0x39)
    mut r = emit_modrm(3, b & 7, a & 7)
}

// SETcc reg8
fn x86_setcc(cond: i64, dst: i64) (r: i64)
{
    mut r = emit_rex(0, 0, 0, (dst >> 3) & 1)
    mut r = emit_byte(0x0F)
    mut r = emit_byte(0x90 + (cond & 15))
    mut r = emit_modrm(3, 0, dst & 7)
}

// MOVZX reg64, reg8
fn x86_movzx_64(dst: i64, src: i64) (r: i64)
{
    mut r = emit_rex(1, (dst >> 3) & 1, 0, (src >> 3) & 1)
    mut r = emit_byte(0x0F)
    mut r = emit_byte(0xB6)
    mut r = emit_modrm(3, dst & 7, src & 7)
}

// Jcc rel32
fn x86_jcc(cond: i64, offset: i64) (r: i64)
{
    mut r = emit_byte(0x0F)
    mut r = emit_byte(0x80 + (cond & 15))
    mut r = emit_disp_byte(offset, 0)
    mut r = emit_disp_byte(offset, 8)
    mut r = emit_disp_byte(offset, 16)
    mut r = emit_disp_byte(offset, 24)
}

// JMP rel32
fn x86_jmp(offset: i64) (r: i64)
{
    mut r = emit_byte(0xE9)
    mut r = emit_disp_byte(offset, 0)
    mut r = emit_disp_byte(offset, 8)
    mut r = emit_disp_byte(offset, 16)
    mut r = emit_disp_byte(offset, 24)
}

// CALL rel32
fn x86_call(offset: i64) (r: i64)
{
    mut r = emit_byte(0xE8)
    mut r = emit_disp_byte(offset, 0)
    mut r = emit_disp_byte(offset, 8)
    mut r = emit_disp_byte(offset, 16)
    mut r = emit_disp_byte(offset, 24)
}

// RET
fn x86_ret() (r: i64)
{
    mut r = emit_byte(0xC3)
}

// PUSH reg64
fn x86_push_reg(reg: i64) (r: i64)
{
    if reg >= 8 {
        mut r = emit_byte(0x41)
    }
    mut r = emit_byte(0x50 + (reg & 7))
}

// POP reg64
fn x86_pop_reg(reg: i64) (r: i64)
{
    if reg >= 8 {
        mut r = emit_byte(0x41)
    }
    mut r = emit_byte(0x58 + (reg & 7))
}

// MOV reg64, [base64 + disp32]
fn x86_load_reg(dst: i64, base: i64, disp: i64) (r: i64)
{
    mut r = emit_rex(1, (dst >> 3) & 1, 0, (base >> 3) & 1)
    mut r = emit_byte(0x8B)
    if (base & 7) == 4 {
        mut r = emit_modrm(2, dst & 7, 4)
        mut r = emit_byte(0x24)
    } else {
        mut r = emit_modrm(2, dst & 7, base & 7)
    }
    mut r = emit_disp_byte(disp, 0)
    mut r = emit_disp_byte(disp, 8)
    mut r = emit_disp_byte(disp, 16)
    mut r = emit_disp_byte(disp, 24)
}


// Helper: emit a single byte of a 32-bit displacement value
fn emit_disp_byte(disp: i64, shift: i64) (r: i64)
{
    mut r = emit_byte((disp >> shift) & 255)
    mut r = 0
}

// MOV [base64 + disp32], reg64
fn x86_store_reg(src: i64, base: i64, disp: i64) (r: i64)
{
    mut r = emit_rex(1, (src >> 3) & 1, 0, (base >> 3) & 1)
    mut r = emit_byte(0x89)
    if (base & 7) == 4 {
        mut r = emit_modrm(2, src & 7, 4)
        mut r = emit_byte(0x24)
    } else {
        mut r = emit_modrm(2, src & 7, base & 7)
    }
    mut r = emit_disp_byte(disp, 0)
    mut r = emit_disp_byte(disp, 8)
    mut r = emit_disp_byte(disp, 16)
    mut r = emit_disp_byte(disp, 24)
}

// MOVZX reg64, byte [base64 + disp32]
fn x86_load8_reg(dst: i64, base: i64, disp: i64) (r: i64)
{
    mut r = emit_rex(1, (dst >> 3) & 1, 0, (base >> 3) & 1)
    mut r = emit_byte(0x0F)
    mut r = emit_byte(0xB6)
    if (base & 7) == 4 {
        mut r = emit_modrm(2, dst & 7, 4)
        mut r = emit_byte(0x24)
    } else {
        mut r = emit_modrm(2, dst & 7, base & 7)
    }
    mut r = emit_disp_byte(disp, 0)
    mut r = emit_disp_byte(disp, 8)
    mut r = emit_disp_byte(disp, 16)
    mut r = emit_disp_byte(disp, 24)
}

// MOV byte [base64 + disp32], reg8
fn x86_store8_reg(src: i64, base: i64, disp: i64) (r: i64)
{
    mut r = emit_rex(0, (src >> 3) & 1, 0, (base >> 3) & 1)
    mut r = emit_byte(0x88)
    if (base & 7) == 4 {
        mut r = emit_modrm(2, src & 7, 4)
        mut r = emit_byte(0x24)
    } else {
        mut r = emit_modrm(2, src & 7, base & 7)
    }
    mut r = emit_disp_byte(disp, 0)
    mut r = emit_disp_byte(disp, 8)
    mut r = emit_disp_byte(disp, 16)
    mut r = emit_disp_byte(disp, 24)
}

// ADD reg64, imm32 (sign-extended)
fn x86_add_imm(dst: i64, imm: i64) (r: i64)
{
    mut r = emit_rex(1, 0, 0, (dst >> 3) & 1)
    mut r = emit_byte(0x81)
    mut r = emit_modrm(3, 0, dst & 7)
    mut r = emit_byte(imm & 255)
    mut r = emit_byte((imm >> 8) & 255)
    mut r = emit_byte((imm >> 16) & 255)
    mut r = emit_byte((imm >> 24) & 255)
}

// SUB reg64, imm32 (sign-extended)
fn x86_sub_imm(dst: i64, imm: i64) (r: i64)
{
    mut r = emit_rex(1, 0, 0, (dst >> 3) & 1)
    mut r = emit_byte(0x81)
    mut r = emit_modrm(3, 5, dst & 7)
    mut r = emit_byte(imm & 255)
    mut r = emit_byte((imm >> 8) & 255)
    mut r = emit_byte((imm >> 16) & 255)
    mut r = emit_byte((imm >> 24) & 255)
}

// NEG reg64
fn x86_neg_reg(dst: i64) (r: i64)
{
    mut r = emit_rex(1, 0, 0, (dst >> 3) & 1)
    mut r = emit_byte(0xF7)
    mut r = emit_modrm(3, 3, dst & 7)
}

// NOT reg64
fn x86_not_reg(dst: i64) (r: i64)
{
    mut r = emit_rex(1, 0, 0, (dst >> 3) & 1)
    mut r = emit_byte(0xF7)
    mut r = emit_modrm(3, 2, dst & 7)
}

// CDQ
// CQO: sign-extend RAX into RDX:RAX for the 64-bit IDIV.  Without the
// REX.W prefix this is CDQ, which extends EAX into EDX only; the 64-bit
// division then sees a wrong high half and traps for a negative dividend
// or one with bit 31 set.
fn x86_cdq() (r: i64)
{
    mut r = emit_byte(0x48)
    mut r = emit_byte(0x99)
}

// IDIV reg64
fn x86_idiv_reg(src: i64) (r: i64)
{
    mut r = emit_rex(1, 0, 0, (src >> 3) & 1)
    mut r = emit_byte(0xF7)
    mut r = emit_modrm(3, 7, src & 7)
}

// SYSCALL
fn x86_syscall() (r: i64)
{
    mut r = emit_byte(0x0F)
    mut r = emit_byte(0x05)
}

// DIV r64 (unsigned division: RDX:RAX / r64, quotient in RAX, remainder in RDX)
fn x86_div_reg(src: i64) (r: i64)
{
    mut r = emit_rex(1, 0, 0, (src >> 3) & 1)
    mut r = emit_byte(0xF7)
    mut r = emit_modrm(3, 6, src & 7)
}

// NOP
fn x86_nop() (r: i64)
{
    mut r = emit_byte(0x90)
}


// === aarch64 instruction encoders ===

// MOVZ Xd, #imm16 (64-bit)
// Map logical aarch64 register numbers to x86-64 physical registers
// 0->RAX(0), 1->RCX(1), 2->RDX(2), 3->RBX(3), 4->RSP(4), 5->RBP(5)
// 17->R10(10) scratch, 19->RBX(3) callee-saved, 29->RBP(5) FP, 31->RSP(4)
fn x86_reg(logical: i64) (r: i64)
{
    mut r = logical
    if logical == 0 { mut r = 0 }
    if logical == 1 { mut r = 1 }
    if logical == 2 { mut r = 2 }
    if logical == 3 { mut r = 12 }
    if logical == 4 { mut r = 6 }
    if logical == 5 { mut r = 7 }
    if logical == 6 { mut r = 8 }
    if logical == 7 { mut r = 9 }
    if logical == 17 { mut r = 10 }
    if logical == 19 { mut r = 3 }
    if logical == 20 { mut r = 12 }
    if logical == 21 { mut r = 14 }
    if logical == 22 { mut r = 15 }
    if logical == 23 { mut r = 11 }
    if logical == 29 { mut r = 5 }
    if logical == 30 { mut r = 0 }
    if logical == 31 { mut r = 4 }
}

fn gen_movk(rd: i64, imm16: i64, shift: i64) (r: i64)
{
    if g_target_isa == 1 {
        let shifted: i64 = 0
        mut shifted = (imm16 & 65535) << shift
        mut r = x86_mov_imm(10, shifted)
        mut r = x86_or_reg(x86_reg(rd), 10)
    } else {
        let hw: i64 = 0
        mut hw = shift / 16
        mut r = emit32(0xF2800000 | ((imm16 & 65535) << 5) | ((hw & 3) << 21) | (rd & 31))
    }
}

fn gen_movz(rd: i64, imm16: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_imm(x86_reg(rd), imm16)
    } else {
        mut r = emit32(0xD2800000 | ((imm16 & 65535) << 5) | (rd & 31))
    }
}

// ADD Xd, Xn, Xm (64-bit register)
fn gen_add(rd: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        if rn == 31 {
            mut r = x86_mov_reg(x86_reg(rd), x86_reg(rm))
        } else {
            if rm == 31 {
                mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
            } else {
                if rd == rn {
                    mut r = x86_add_reg(x86_reg(rd), x86_reg(rm))
                } else {
                    if rd == rm {
                        mut r = x86_add_reg(x86_reg(rd), x86_reg(rn))
                    } else {
                        mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
                        mut r = x86_add_reg(x86_reg(rd), x86_reg(rm))
                    }
                }
            }
        }
    } else {
        mut r = emit32(0x8B000000 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31))
    }
}

// SUB Xd, Xn, Xm
fn gen_sub(rd: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        if rn == 31 {
            if rd == rm {
                mut r = x86_neg_reg(x86_reg(rd))
            } else {
                mut r = x86_xor_reg(x86_reg(rd), x86_reg(rd))
                mut r = x86_sub_reg(x86_reg(rd), x86_reg(rm))
            }
        } else {
            if rd == rn {
                mut r = x86_sub_reg(x86_reg(rd), x86_reg(rm))
            } else {
                if rd == rm {
                    mut r = x86_mov_reg(11, x86_reg(rm))
                    mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
                    mut r = x86_sub_reg(x86_reg(rd), 11)
                } else {
                    mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
                    mut r = x86_sub_reg(x86_reg(rd), x86_reg(rm))
                }
            }
        }
    } else {
        mut r = emit32(0xCB000000 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31))
    }
}

// MUL Xd, Xn, Xm
fn gen_mul(rd: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        if rd == rn {
            mut r = x86_mul_reg(x86_reg(rd), x86_reg(rm))
        } else {
            if rd == rm {
                mut r = x86_mul_reg(x86_reg(rd), x86_reg(rn))
            } else {
                mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
                mut r = x86_mul_reg(x86_reg(rd), x86_reg(rm))
            }
        }
    } else {
        mut r = emit32(0x9B007C00 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31))
    }
}

// AND Xd, Xn, Xm (64-bit register)
fn gen_and(rd: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        if rd == rn {
            mut r = x86_and_reg(x86_reg(rd), x86_reg(rm))
        } else {
            if rd == rm {
                mut r = x86_and_reg(x86_reg(rd), x86_reg(rn))
            } else {
                mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
                mut r = x86_and_reg(x86_reg(rd), x86_reg(rm))
            }
        }
    } else {
        mut r = emit32(0x8A000000 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31))
    }
}

// ORR Xd, Xn, Xm (64-bit register)
fn gen_or(rd: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        if rd == rn {
            mut r = x86_or_reg(x86_reg(rd), x86_reg(rm))
        } else {
            if rd == rm {
                mut r = x86_or_reg(x86_reg(rd), x86_reg(rn))
            } else {
                mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
                mut r = x86_or_reg(x86_reg(rd), x86_reg(rm))
            }
        }
    } else {
        mut r = emit32(0xAA000000 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31))
    }
}

// EOR Xd, Xn, Xm (64-bit register)
fn gen_xor(rd: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        if rd == rn {
            mut r = x86_xor_reg(x86_reg(rd), x86_reg(rm))
        } else {
            if rd == rm {
                mut r = x86_xor_reg(x86_reg(rd), x86_reg(rn))
            } else {
                mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
                mut r = x86_xor_reg(x86_reg(rd), x86_reg(rm))
            }
        }
    } else {
        mut r = emit32(0xCA000000 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31))
    }
}

// LSR Xd, Xn, Xm (64-bit register shift right)
fn gen_lsr(rd: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        let rdp: i64 = 0
        mut rdp = x86_reg(rd)
        if rd != rn {
            if rm == rn {
                mut r = gen_push()
                mut r = x86_mov_reg(rdp, x86_reg(rn))
                mut r = x86_pop_reg(1)
            } else {
                if rm == rd {
                    mut r = gen_push()
                    mut r = x86_mov_reg(rdp, x86_reg(rn))
                    mut r = x86_pop_reg(1)
                } else {
                    mut r = x86_mov_reg(rdp, x86_reg(rn))
                    if rm != 1 {
                        mut r = x86_mov_reg(1, x86_reg(rm))
                    }
                }
            }
        } else {
            if rm != 1 {
                mut r = x86_mov_reg(1, x86_reg(rm))
            }
        }
        mut r = emit_rex(1, 0, 0, (rdp >> 3) & 1)
        mut r = emit_byte(0xD3)
        mut r = emit_modrm(3, 7, rdp & 7)
    } else {
        mut r = emit32(0x9AC02800 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31))
    }
}

// LSL Xd, Xn, Xm (64-bit register shift left)
// Same register clobber protection as gen_lsr: when rm==rn or rm==rd,
// the MOV to rdp would clobber the shift amount in rm before it can be
// moved to RCX. Use push/pop to save the shift amount first.
fn gen_lsl(rd: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        let rdp: i64 = 0
        mut rdp = x86_reg(rd)
        if rd != rn {
            if rm == rn {
                mut r = gen_push()
                mut r = x86_mov_reg(rdp, x86_reg(rn))
                mut r = x86_pop_reg(1)
            } else {
                if rm == rd {
                    mut r = gen_push()
                    mut r = x86_mov_reg(rdp, x86_reg(rn))
                    mut r = x86_pop_reg(1)
                } else {
                    mut r = x86_mov_reg(rdp, x86_reg(rn))
                    if rm != 1 {
                        mut r = x86_mov_reg(1, x86_reg(rm))
                    }
                }
            }
        } else {
            if rm != 1 {
                mut r = x86_mov_reg(1, x86_reg(rm))
            }
        }
        mut r = emit_rex(1, 0, 0, (rdp >> 3) & 1)
        mut r = emit_byte(0xD3)
        mut r = emit_modrm(3, 4, rdp & 7)
    } else {
        mut r = emit32(0x9AC02000 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31))
    }
}

// MOV Xd, Xm (ORR Xd, XZR, Xm)
fn gen_mov(rd: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_reg(x86_reg(rd), x86_reg(rm))
    } else {
        mut r = emit32(0xAA0003E0 | ((rm & 31) << 16) | (rd & 31))
    }
}

fn gen_mov_sp(rd: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_reg(x86_reg(rd), x86_reg(rm))
    } else {
        if rm == 31 {
            mut r = emit32(0x910003E0 | (rd & 31))
        } else {
            mut r = emit32(0x9100001F | ((rm & 31) << 5))
        }
    }
}

// RET
fn gen_ret() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_ret()
    } else {
        mut r = emit32(0xD65F03C0)
    }
}

// ADD Xd, Xn, #imm12
fn gen_add_imm(rd: i64, rn: i64, imm12: i64) (r: i64)
{
    if g_target_isa == 1 {
        if rd != rn {
            mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
        }
        mut r = x86_add_imm(x86_reg(rd), imm12)
    } else {
        if imm12 < 4096 {
            mut r = emit32(0x91000000 | ((imm12 & 4095) << 10) | ((rn & 31) << 5) | (rd & 31))
        } else {
            mut r = emit32(0x91400000 | (((imm12 >> 12) & 4095) << 10) | ((rn & 31) << 5) | (rd & 31))
        }
    }
}

// SUB Xd, Xn, #imm12
fn gen_sub_imm(rd: i64, rn: i64, imm12: i64) (r: i64)
{
    if g_target_isa == 1 {
        if rd != rn {
            mut r = x86_mov_reg(x86_reg(rd), x86_reg(rn))
        }
        mut r = x86_sub_imm(x86_reg(rd), imm12)
    } else {
        if imm12 < 4096 {
            mut r = emit32(0xD1000000 | ((imm12 & 4095) << 10) | ((rn & 31) << 5) | (rd & 31))
        } else {
            mut r = emit32(0xD1400000 | (((imm12 >> 12) & 4095) << 10) | ((rn & 31) << 5) | (rd & 31))
        }
    }
}

// STR Xt, [Xn, #imm12*8]
fn gen_str(rt: i64, rn: i64, imm12: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_store_reg(x86_reg(rt), x86_reg(rn), imm12 * 8)
    } else {
        mut r = emit32(0xF9000000 | ((imm12 & 4095) << 10) | ((rn & 31) << 5) | (rt & 31))
    }
}

// LDR Xt, [Xn, #imm12*8]
fn gen_ldr(rt: i64, rn: i64, imm12: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_load_reg(x86_reg(rt), x86_reg(rn), imm12 * 8)
    } else {
        mut r = emit32(0xF9400000 | ((imm12 & 4095) << 10) | ((rn & 31) << 5) | (rt & 31))
    }
}

// STUR Xt, [Xn, #imm9] (signed offset)
// Handles three cases for the signed 9-bit immediate:
//   1. imm9 in [-256, 255]: emit a single STUR instruction.
//   2. imm9 > 255 (large positive): load offset into X17 (scratch / IP1)
//      via MOVZ+MOVK, ADD to base register, then STR from computed addr.
//      X17 is safe to clobber (caller-saved, not preserved across calls).
//   3. imm9 < -256 (large negative): negate to absolute value, load into
//      X17 via MOVZ+MOVK, SUB from base register, then STR.
fn gen_stur(rt: i64, rn: i64, imm9: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_store_reg(x86_reg(rt), x86_reg(rn), imm9)
    } else {
    if imm9 >= -256 {
        if imm9 <= 255 {
            mut r = emit32(0xF8000000 | ((imm9 & 511) << 12) | ((rn & 31) << 5) | (rt & 31))
        } else {
            mut r = gen_movz(17, imm9 & 65535)
            if (imm9 >> 16) != 0 {
                mut r = gen_movk(17, (imm9 >> 16) & 65535, 16)
            }
            mut r = emit32(0x8B110000 | ((rn & 31) << 5) | (17 & 31))
            mut r = emit32(0xF9000000 | ((17 & 31) << 5) | (rt & 31))
        }
    } else {
        let absval: i64 = 0
        mut absval = 0 - imm9
        mut r = gen_movz(17, absval & 65535)
        if (absval >> 16) != 0 {
            mut r = gen_movk(17, (absval >> 16) & 65535, 16)
        }
        mut r = emit32(0xCB110000 | ((rn & 31) << 5) | (17 & 31))
        mut r = emit32(0xF9000000 | ((17 & 31) << 5) | (rt & 31))
    }
    }
}

// LDUR Xt, [Xn, #imm9] (signed offset)
// Same three-case strategy as gen_stur but for loads:
//   1. imm9 in [-256, 255]: emit a single LDUR instruction.
//   2. imm9 > 255: load offset into X17 (scratch / IP1) via MOVZ+MOVK,
//      ADD to base, then LDR from computed address.
//   3. imm9 < -256: load absolute value into X17 via MOVZ+MOVK,
//      SUB from base, then LDR.
fn gen_ldur(rt: i64, rn: i64, imm9: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_load_reg(x86_reg(rt), x86_reg(rn), imm9)
    } else {
    if imm9 >= -256 {
        if imm9 <= 255 {
            mut r = emit32(0xF8400000 | ((imm9 & 511) << 12) | ((rn & 31) << 5) | (rt & 31))
        } else {
            mut r = gen_movz(17, imm9 & 65535)
            if (imm9 >> 16) != 0 {
                mut r = gen_movk(17, (imm9 >> 16) & 65535, 16)
            }
            mut r = emit32(0x8B110000 | ((rn & 31) << 5) | (17 & 31))
            mut r = emit32(0xF9400000 | ((17 & 31) << 5) | (rt & 31))
        }
    } else {
        let absval: i64 = 0
        mut absval = 0 - imm9
        mut r = gen_movz(17, absval & 65535)
        if (absval >> 16) != 0 {
            mut r = gen_movk(17, (absval >> 16) & 65535, 16)
        }
        mut r = emit32(0xCB110000 | ((rn & 31) << 5) | (17 & 31))
        mut r = emit32(0xF9400000 | ((17 & 31) << 5) | (rt & 31))
    }
    }
}

fn gen_ldrb_reg(rt: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_reg(11, x86_reg(rn))
        mut r = x86_add_reg(11, x86_reg(rm))
        mut r = x86_load8_reg(x86_reg(rt), 11, 0)
    } else {
        mut r = emit32(0x38606800 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rt & 31))
    }
}

fn gen_strb_reg(rt: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_reg(11, x86_reg(rn))
        mut r = x86_add_reg(11, x86_reg(rm))
        mut r = x86_store8_reg(x86_reg(rt), 11, 0)
    } else {
        mut r = emit32(0x38206800 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rt & 31))
    }
}

fn gen_ldr_reg(rt: i64, rn: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_load_reg(x86_reg(rt), x86_reg(rn), 0)
    } else {
        mut r = emit32(0xF9400000 | ((rn & 31) << 5) | (rt & 31))
    }
}

fn gen_str_reg(rt: i64, rn: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_store_reg(x86_reg(rt), x86_reg(rn), 0)
    } else {
        mut r = emit32(0xF9000000 | ((rn & 31) << 5) | (rt & 31))
    }
}

// STP Xt1, Xt2, [Xn, #imm7*8]! (pre-index)
fn gen_stp_pre(rt1: i64, rt2: i64, rn: i64, imm7: i64) (r: i64)
{
    mut r = emit32(0xA9800000 | ((imm7 & 127) << 15) | ((rt2 & 31) << 10) | ((rn & 31) << 5) | (rt1 & 31))
}

// LDP Xt1, Xt2, [Xn], #imm7*8 (post-index)
fn gen_ldp_post(rt1: i64, rt2: i64, rn: i64, imm7: i64) (r: i64)
{
    mut r = emit32(0xA8C00000 | ((imm7 & 127) << 15) | ((rt2 & 31) << 10) | ((rn & 31) << 5) | (rt1 & 31))
}

// CMP Xn, Xm (SUBS XZR, Xn, Xm)
fn gen_cmp(rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        if rm == 31 {
            mut r = x86_or_reg(x86_reg(rn), x86_reg(rn))
        } else {
            if rn == 31 {
                mut r = x86_or_reg(x86_reg(rm), x86_reg(rm))
            } else {
                mut r = x86_cmp_reg(x86_reg(rn), x86_reg(rm))
            }
        }
    } else {
        mut r = emit32(0xEB00001F | ((rm & 31) << 16) | ((rn & 31) << 5))
    }
}

// B.cond offset (condition codes: 0=EQ, 1=NE, 10=GE, 11=LT, 12=GT, 13=LE)
fn gen_bcond(cond: i64, offset: i64) (r: i64)
{
    if g_target_isa == 1 {
        let x86_cond: i64 = 0
        if cond == 0 { mut x86_cond = 4 }
        if cond == 1 { mut x86_cond = 5 }
        if cond == 10 { mut x86_cond = 13 }
        if cond == 11 { mut x86_cond = 12 }
        if cond == 12 { mut x86_cond = 15 }
        if cond == 13 { mut x86_cond = 14 }
        mut r = x86_jcc(x86_cond, offset - 6)
    } else {
        let off19: i64 = 0
        mut off19 = (offset >> 2) & 524287
        mut r = emit32(0x54000000 | (off19 << 5) | (cond & 15))
    }
}

// B offset (unconditional)
fn gen_b(offset: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_jmp(offset - 5)
    } else {
        let off26: i64 = 0
        mut off26 = (offset >> 2) & 67108863
        mut r = emit32(0x14000000 | off26)
    }
}

// BL offset
fn gen_bl(offset: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_call(offset - 5)
    } else {
        let off26: i64 = 0
        mut off26 = (offset >> 2) & 67108863
        mut r = emit32(0x94000000 | off26)
    }
}

// SDIV Xd, Xn, Xm
fn gen_sdiv(rd: i64, rn: i64, rm: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_reg(11, x86_reg(rm))
        mut r = x86_mov_reg(0, x86_reg(rn))
        mut r = x86_cdq()
        mut r = x86_idiv_reg(11)
        mut r = x86_mov_reg(x86_reg(rd), 0)
    } else {
        mut r = emit32(0x9AC00C00 | ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31))
    }
}

// === Float (double) codegen ===
// Floats stored as IEEE 754 double bits in i64 registers/stack.
// Arithmetic: move bits to V regs, operate, move back.

// Move i64 bits from Xn to Dd (via stack)
fn gen_fmov_v_from_x(vd: i64, xn: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = emit_byte(0x66)
        mut r = emit_rex(1, (vd & 8) >> 3, 0, (xn & 8) >> 3)
        mut r = emit_byte(0x0F)
        mut r = emit_byte(0x6E)
        mut r = emit_modrm(3, vd & 7, xn & 7)
    } else {
        mut r = emit32(0x9E670000 | ((xn & 31) << 5) | (vd & 31))
    }
}

fn gen_fmov_x_from_v(xd: i64, vn: i64) (r: i64)
{
    if g_target_isa == 1 {
        // movq rax, xmm0  (REX.W + 66 0F 7E)
        mut r = emit_byte(0x66)
        mut r = emit_rex(1, (vn & 8) >> 3, 0, (xd & 8) >> 3)
        mut r = emit_byte(0x0F)
        mut r = emit_byte(0x7E)
        mut r = emit_modrm(3, vn & 7, xd & 7)
    } else {
        mut r = emit32(0x9E660000 | ((vn & 31) << 5) | (xd & 31))
    }
}

// SCVTF Dd, Xn -- convert i64 to double
fn gen_scvtf(dd: i64, xn: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = emit_byte(0xF2)
        mut r = emit_rex(1, (dd & 8) >> 3, 0, (xn & 8) >> 3)
        mut r = emit_byte(0x0F)
        mut r = emit_byte(0x2A)
        mut r = emit_modrm(3, dd & 7, xn & 7)
    } else {
        mut r = emit32(0x9E620000 | ((xn & 31) << 5) | (dd & 31))
    }
}

// FCVTZS Xd, Dn -- convert double to i64 (truncation)
fn gen_fcvtzs(xd: i64, dn: i64) (r: i64)
{
    if g_target_isa == 1 {
        // cvttsd2si rax, xmm0 (REX.W + F2 0F 2C)
        mut r = emit_byte(0xF2)
        mut r = emit_rex(1, (xd & 8) >> 3, 0, (dn & 8) >> 3)
        mut r = emit_byte(0x0F)
        mut r = emit_byte(0x2C)
        mut r = emit_modrm(3, xd & 7, dn & 7)
    } else {
        mut r = emit32(0x9E780000 | ((dn & 31) << 5) | (xd & 31))
    }
}

// FADD Dd, Dn, Dm
fn gen_fadd(dd: i64, dn: i64, dm: i64) (r: i64)
{
    if g_target_isa == 1 {
        // addsd xmm(dn), xmm(dm) (F2 0F 58): the destination is the reg field
        mut r = emit_byte(0xF2)
        mut r = emit_rex(1, (dn & 8) >> 3, 0, (dm & 8) >> 3)
        mut r = emit_byte(0x0F)
        mut r = emit_byte(0x58)
        mut r = emit_modrm(3, dn & 7, dm & 7)
    } else {
        mut r = emit32(0x1E602800 | ((dm & 31) << 16) | ((dn & 31) << 5) | (dd & 31))
    }
}

// FSUB Dd, Dn, Dm
fn gen_fsub(dd: i64, dn: i64, dm: i64) (r: i64)
{
    if g_target_isa == 1 {
        // subsd xmm0, xmm1 (F2 0F 5C)
        mut r = emit_byte(0xF2)
        mut r = emit_rex(1, (dn & 8) >> 3, 0, (dm & 8) >> 3)
        mut r = emit_byte(0x0F)
        mut r = emit_byte(0x5C)
        mut r = emit_modrm(3, dn & 7, dm & 7)
    } else {
        mut r = emit32(0x1E603800 | ((dm & 31) << 16) | ((dn & 31) << 5) | (dd & 31))
    }
}

// FMUL Dd, Dn, Dm
fn gen_fmul(dd: i64, dn: i64, dm: i64) (r: i64)
{
    if g_target_isa == 1 {
        // mulsd xmm0, xmm1 (F2 0F 59)
        mut r = emit_byte(0xF2)
        mut r = emit_rex(1, (dn & 8) >> 3, 0, (dm & 8) >> 3)
        mut r = emit_byte(0x0F)
        mut r = emit_byte(0x59)
        mut r = emit_modrm(3, dn & 7, dm & 7)
    } else {
        mut r = emit32(0x1E600800 | ((dm & 31) << 16) | ((dn & 31) << 5) | (dd & 31))
    }
}

// FDIV Dd, Dn, Dm
fn gen_fdiv(dd: i64, dn: i64, dm: i64) (r: i64)
{
    if g_target_isa == 1 {
        // divsd xmm0, xmm1 (F2 0F 5E)
        mut r = emit_byte(0xF2)
        mut r = emit_rex(1, (dn & 8) >> 3, 0, (dm & 8) >> 3)
        mut r = emit_byte(0x0F)
        mut r = emit_byte(0x5E)
        mut r = emit_modrm(3, dn & 7, dm & 7)
    } else {
        mut r = emit32(0x1E601800 | ((dm & 31) << 16) | ((dn & 31) << 5) | (dd & 31))
    }
}

// Generate float literal: build double from int_part + frac_val/10^frac_digits
// Result in X0 as IEEE 754 double bits
fn gen_float_lit(int_part: i64, frac_val: i64, frac_digits: i64) (r: i64)
{
    let divisor: i64 = 0
    let i: i64 = 0
    mut divisor = 1
    mut i = 0
    while i < frac_digits {
        mut divisor = divisor * 10
        mut i = i + 1
    }
    // D0 = (double)int_part
    mut r = gen_movz(0, int_part & 65535)
    if (int_part >> 16) != 0 {
        mut r = gen_movk(0, (int_part >> 16) & 65535, 16)
    }
    if (int_part >> 32) != 0 {
        mut r = gen_movk(0, (int_part >> 32) & 65535, 32)
    }
    if (int_part >> 48) != 0 {
        mut r = gen_movk(0, (int_part >> 48) & 65535, 48)
    }
    mut r = gen_scvtf(0, 0)
    if frac_val > 0 {
        // D1 = (double)frac_val
        mut r = gen_movz(1, frac_val & 65535)
        if (frac_val >> 16) != 0 {
            mut r = gen_movk(1, (frac_val >> 16) & 65535, 16)
        }
        if (frac_val >> 32) != 0 {
            mut r = gen_movk(1, (frac_val >> 32) & 65535, 32)
        }
        if (frac_val >> 48) != 0 {
            mut r = gen_movk(1, (frac_val >> 48) & 65535, 48)
        }
        mut r = gen_scvtf(1, 1)
        // D2 = (double)divisor
        mut r = gen_movz(2, divisor & 65535)
        if (divisor >> 16) != 0 {
            mut r = gen_movk(2, (divisor >> 16) & 65535, 16)
        }
        if (divisor >> 32) != 0 {
            mut r = gen_movk(2, (divisor >> 32) & 65535, 32)
        }
        if (divisor >> 48) != 0 {
            mut r = gen_movk(2, (divisor >> 48) & 65535, 48)
        }
        mut r = gen_scvtf(2, 2)
        // D1 = D1 / D2
        mut r = gen_fdiv(1, 1, 2)
        // D0 = D0 + D1
        mut r = gen_fadd(0, 0, 1)
    }
    // X0 = bits of D0
    mut r = gen_fmov_x_from_v(0, 0)
    mut r = 0
}

// MSUB Xd, Xn, Xm, X0 (for modulo: result = X0 - Xn * Xm)
fn gen_msub(rd: i64, rn: i64, rm: i64, ra: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_reg(11, x86_reg(rn))
        mut r = x86_mul_reg(11, x86_reg(rm))
        mut r = x86_mov_reg(x86_reg(rd), x86_reg(ra))
        mut r = x86_sub_reg(x86_reg(rd), 11)
    } else {
        mut r = emit32(0x9B008000 | ((rm & 31) << 16) | ((ra & 31) << 10) | ((rn & 31) << 5) | (rd & 31))
    }
}

// Push X0 to stack (STR X0, [SP, #-16]!)
fn gen_push() (r: i64)
{
    mut g_stack_depth = g_stack_depth + 1
    if g_target_isa == 1 {
        mut r = x86_push_reg(0)
    } else {
        mut r = emit32(0xF81F0FE0)
    }
}

// Pop to X1 (LDR X1, [SP], #16)
fn gen_pop_x1() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(1)
    } else {
        mut r = emit32(0xF84107E1)
    }
}

// === Variable table ===
fn var_lookup(name: i64) (r: i64)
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
    __mem_store(g_var_name + g_var_count * 8, h)
    __mem_store(g_var_off + g_var_count * 8, offset)
    // Not a float until var_type_add says so.  The entry is reused from
    // function to function, and a result variable, a loop variable or a
    // match binding never gets a var_type_add of its own.
    __mem_store(g_var_type + g_var_count * 8, 0)
    mut g_var_count = g_var_count + 1
    mut r = 0
}

fn var_add(name: i64, offset: i64) (r: i64)
{
    let h: i64 = 0
    mut h = str_hash(name)
    mut r = var_store(h, offset)
}

fn var_type_add(name: i64, is_float: i64) (r: i64)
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

fn var_type_lookup(name: i64) (r: i64)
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

fn is_f64_type(ty: i64) (r: i64)
{
    mut r = 0
    if ty > 0 {
        if __byte_load(ty, 0) == 102 {
            if __byte_load(ty, 1) == 54 {
                if __byte_load(ty, 2) == 52 {
                    if __byte_load(ty, 3) == 0 {
                        mut r = 1
                    }
                }
            }
        }
    }
}

fn type_is_int(ty: i64) (r: i64)
{
    let b0: i64 = 0
    let b1: i64 = 0
    mut r = 0
    if ty > 0 {
        mut b0 = __byte_load(ty, 0)
        mut b1 = __byte_load(ty, 1)
        if b0 == 105 { mut r = 1 }
        if b0 == 117 { mut r = 1 }
        if b0 == 98 {
            if b1 == 111 {
                if __byte_load(ty, 2) == 111 {
                    if __byte_load(ty, 3) == 108 {
                        mut r = 1
                    }
                }
            }
        }
    }
}

fn type_width(ty: i64) (r: i64)
{
    let b0: i64 = 0
    let b1: i64 = 0
    let b2: i64 = 0
    mut r = 8
    if ty > 0 {
        mut b0 = __byte_load(ty, 0)
        mut b1 = __byte_load(ty, 1)
        mut b2 = __byte_load(ty, 2)
        if b0 == 98 {
            if b1 == 111 {
                if b2 == 111 {
                    mut r = 1
                }
            }
        }
        if b0 == 117 {
            if b1 == 56 { mut r = 1 }
            if b1 == 49 {
                if b2 == 54 { mut r = 2 }
            }
            if b1 == 51 {
                if b2 == 50 { mut r = 4 }
            }
            if b1 == 54 {
                if b2 == 52 { mut r = 8 }
            }
        }
        if b0 == 105 {
            if b1 == 56 { mut r = 1 }
            if b1 == 49 {
                if b2 == 54 { mut r = 2 }
            }
            if b1 == 51 {
                if b2 == 50 { mut r = 4 }
            }
            if b1 == 54 {
                if b2 == 52 { mut r = 8 }
            }
        }
        if b0 == 102 {
            if b1 == 54 {
                if b2 == 52 { mut r = 8 }
            }
            if b1 == 51 {
                if b2 == 50 { mut r = 4 }
            }
        }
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

fn is_float_node(nd: i64) (r: i64)
{
    let k: i64 = 0
    let nm: i64 = 0
    mut r = 0
    mut k = __mem_load(g_ast_kind + nd * 8)
    if k == 26 {
        mut r = 1
    } else {
        if k == 3 {
            mut nm = __mem_load(g_ast_val + nd * 8)
            mut r = var_type_lookup(nm)
        }
    }
}

fn sf_add(struct_name: i64, field_name: i64, offset: i64) (r: i64)
{
    let sh: i64 = 0
    let fh: i64 = 0
    mut sh = str_hash(struct_name)
    mut fh = str_hash(field_name)
    __mem_store(g_sf_struct + g_sf_count * 8, sh)
    __mem_store(g_sf_field + g_sf_count * 8, fh)
    __mem_store(g_sf_off + g_sf_count * 8, offset)
    mut g_sf_count = g_sf_count + 1
    mut r = 0
}

fn st_add(struct_name: i64, size: i64) (r: i64)
{
    let sh: i64 = 0
    if g_st_count < 8192 {
        mut sh = str_hash(struct_name)
        __mem_store(g_st_name + g_st_count * 8, sh)
        __mem_store(g_st_size + g_st_count * 8, size)
        mut g_st_count = g_st_count + 1
    }
    mut r = 0
}

fn sf_lookup(struct_name: i64, field_name: i64) (r: i64)
{
    let i: i64 = 0
    let sh: i64 = 0
    let fh: i64 = 0
    mut sh = str_hash(struct_name)
    mut fh = str_hash(field_name)
    mut i = 0
    mut r = 0 - 1
    while i < g_sf_count {
        if __mem_load(g_sf_struct + i * 8) == sh {
            if __mem_load(g_sf_field + i * 8) == fh {
                mut r = __mem_load(g_sf_off + i * 8)
                mut i = g_sf_count
            }
        }
        mut i = i + 1
    }
}

fn sf_lookup_by_field(field_name: i64) (r: i64)
{
    let i: i64 = 0
    let fh: i64 = 0
    mut fh = str_hash(field_name)
    mut r = 0
    mut i = 0
    while i < g_sf_count {
        if __mem_load(g_sf_field + i * 8) == fh {
            mut r = __mem_load(g_sf_off + i * 8)
            mut i = g_sf_count
        }
        mut i = i + 1
    }
}

fn struct_size_lookup(struct_name: i64) (r: i64)
{
    let i: i64 = 0
    let sh: i64 = 0
    let count: i64 = 0
    mut sh = str_hash(struct_name)
    mut r = 0
    mut i = 0
    while i < g_sf_count {
        if __mem_load(g_sf_struct + i * 8) == sh {
            mut count = count + 1
        }
        mut i = i + 1
    }
    mut r = count * 8
}

fn glob_add(name: i64) (r: i64)
{
    let h: i64 = 0
    mut h = str_hash(name)
    __mem_store(g_glob_name + g_glob_count * 8, h)
    __mem_store(g_glob_off + g_glob_count * 8, g_glob_count)
    __mem_store(g_glob_val + g_glob_count * 8, 0)
    mut g_glob_count = g_glob_count + 1
    mut r = g_glob_count - 1
}

fn glob_lookup(name: i64) (r: i64)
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

// === Function table ===
fn my_str_eq(s1: i64, s2: i64) (r: i64)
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
// and compare the value returned by str_hash(name).  That value used to be
// the raw djb2 hash, so two different names with the same hash (x1/vs,
// c1/as, ts/v1, u8/sz, set/sg2, dst/f32, ...) were treated as one
// identifier.  str_hash now interns the name: the hash only picks the
// starting bucket, the strings themselves are compared, and the result is
// the address of the table's own copy of the name, which is the same for
// equal names and different for different ones.
let g_intern_tab: i64 = 0
let g_intern_count: i64 = 0
let g_intern_pool: i64 = 0
let g_intern_pool_pos: i64 = 0
let g_intern_pool_size: i64 = 0

fn str_hash_raw(s: i64) (r: i64)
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
fn intern_copy(s: i64) (r: i64)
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
fn str_hash(s: i64) (r: i64)
{
    let idx: i64 = 0
    let p: i64 = 0
    let found: i64 = 0
    mut found = 0
    if s == 0 {
        // The old hash loop dereferenced the null pointer and crashed here.
        puts("error: internal: identifier lookup with a null name")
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
                    puts("error: too many distinct identifiers (limit 49152)")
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

fn fn_store(h: i64, offset: i64) (r: i64)
{
    __mem_store(g_fn_name + g_fn_count * 8, h)
    __mem_store(g_fn_off + g_fn_count * 8, offset)
    __mem_store(g_fn_is_coro + g_fn_count * 8, 0)
    mut g_fn_count = g_fn_count + 1
    mut r = 0
}

fn fn_add(name: i64, offset: i64) (r: i64)
{
    let h: i64 = 0
    mut h = str_hash(name)
    __mem_store(g_fn_name + g_fn_count * 8, h)
    __mem_store(g_fn_off + g_fn_count * 8, offset)
    __mem_store(g_fn_is_coro + g_fn_count * 8, 0)
    mut g_fn_count = g_fn_count + 1
    mut r = 0
}

fn fn_add_coro(name: i64, offset: i64) (r: i64)
{
    let h: i64 = 0
    mut h = str_hash(name)
    __mem_store(g_fn_name + g_fn_count * 8, h)
    __mem_store(g_fn_off + g_fn_count * 8, offset)
    __mem_store(g_fn_is_coro + g_fn_count * 8, 1)
    mut g_fn_count = g_fn_count + 1
    mut r = 0
}

fn fn_lookup(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let result: i64 = 0
    mut result = 0 - 1
    mut h = str_hash(name)
    mut i = 0
    while i < g_fn_count {
        if __mem_load(g_fn_name + i * 8) == h {
            mut result = __mem_load(g_fn_off + i * 8)
            mut i = g_fn_count
        }
        mut i = i + 1
    }
    mut r = result
}

fn fn_is_coro(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let result: i64 = 0
    mut result = 0
    mut h = str_hash(name)
    mut i = 0
    while i < g_fn_count {
        if __mem_load(g_fn_name + i * 8) == h {
            mut result = __mem_load(g_fn_is_coro + i * 8)
            mut i = g_fn_count
        }
        mut i = i + 1
    }
    mut r = result
}


fn enum_add(name: i64, tag: i64, has_arg: i64) (r: i64)
{
    let h: i64 = 0
    mut h = str_hash(name)
    __mem_store(g_enum_name + g_enum_count * 8, h)
    __mem_store(g_enum_tag + g_enum_count * 8, tag)
    __mem_store(g_enum_has_arg + g_enum_count * 8, has_arg)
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

fn patch_one(ppos: i64, pname: i64) (r: i64)
{
    let foff: i64 = 0
    let rel: i64 = 0
    let off26: i64 = 0
    mut foff = fn_lookup(pname)
    if foff >= 0 {
        mut rel = foff - ppos
        if g_target_isa == 1 {
            mut rel = rel - 5
            mut r = __byte_store(g_code, ppos + 1, rel & 255)
            mut r = __byte_store(g_code, ppos + 2, (rel >> 8) & 255)
            mut r = __byte_store(g_code, ppos + 3, (rel >> 16) & 255)
            mut r = __byte_store(g_code, ppos + 4, (rel >> 24) & 255)
        } else {
            mut off26 = (rel >> 2) & 67108863
            mut r = emit32_at(ppos, 0x94000000 | off26)
        }
    } else {
        // An object file leaves the name to the linker.  A static
        // executable has no linker, so the call can never be resolved.
        if g_exec_elf == 1 {
            mut r = compile_error("undefined function", pname)
        }
        mut r = ext_add(pname, ppos)
    }
    mut r = 0
}

fn ext_find(name: i64) (r: i64)
{
    let i: i64 = 0
    mut r = -1
    mut i = 0
    while i < g_ext_count {
        if my_str_eq(__mem_load(g_ext_name + i * 8), name) == 1 {
            mut r = i
            mut i = g_ext_count
        }
        mut i = i + 1
    }
}

fn ext_add(name: i64, pos: i64) (r: i64)
{
    let idx: i64 = 0
    mut idx = ext_find(name)
    if idx < 0 {
        mut idx = g_ext_count
        __mem_store(g_ext_name + g_ext_count * 8, name)
        mut g_ext_count = g_ext_count + 1
    }
    __mem_store(g_ext_pos + idx * 8, pos)
    mut r = idx
}
// Note: ext_add only stores the last position per symbol.
// write_ext_relocs now iterates g_patch_pos/g_patch_name directly
// to handle multiple calls to the same external symbol.

fn patch_calls() (r: i64)
{
    let i: i64 = 0
    let ppos: i64 = 0
    let pname: i64 = 0
    mut i = 0
    while i < g_patch_count {
        mut ppos = __mem_load(g_patch_pos + i * 8)
        mut pname = __mem_load(g_patch_name + i * 8)
        mut r = patch_one(ppos, pname)
        mut i = i + 1
    }
    mut r = 0
}

fn patch_fn_adr_calls() (r: i64)
{
    let i: i64 = 0
    let ppos: i64 = 0
    let pname: i64 = 0
    let foff: i64 = 0
    let aoff: i64 = 0
    mut i = 0
    while i < g_fn_adr_patch_count {
        mut ppos = __mem_load(g_fn_adr_patch_pos + i * 8)
        mut pname = __mem_load(g_fn_adr_patch_name + i * 8)
        mut foff = fn_lookup(pname)
        if foff >= 0 {
            if g_target_isa == 1 {
                mut aoff = foff - (ppos + 7)
                mut r = __byte_store(g_code, ppos + 3, aoff & 255)
                mut r = __byte_store(g_code, ppos + 4, (aoff >> 8) & 255)
                mut r = __byte_store(g_code, ppos + 5, (aoff >> 16) & 255)
                mut r = __byte_store(g_code, ppos + 6, (aoff >> 24) & 255)
            } else {
                mut aoff = foff - ppos
                mut r = emit32_at(ppos, 0x10000000 | ((aoff & 3) << 29) | (((aoff >> 2) & 524287) << 5))
            }
        } else {
            // Not a local, a global, an enum or a function defined anywhere
            // in the program.  The placeholder used to stay in the output.
            mut r = compile_error("undefined variable or function", pname)
        }
        mut i = i + 1
    }
    mut r = 0
}

fn gen_cmp_lt() (r: i64) { if g_target_isa == 1 { mut r = x86_setcc(12, 0) mut r = x86_movzx_64(0, 0) } else { mut r = emit32(2594154464) } mut r = 0 }
fn gen_cmp_gt() (r: i64) { if g_target_isa == 1 { mut r = x86_setcc(15, 0) mut r = x86_movzx_64(0, 0) } else { mut r = emit32(2594166752) } mut r = 0 }
fn gen_cmp_le() (r: i64) { if g_target_isa == 1 { mut r = x86_setcc(14, 0) mut r = x86_movzx_64(0, 0) } else { mut r = emit32(2594162656) } mut r = 0 }
fn gen_cmp_ge() (r: i64) { if g_target_isa == 1 { mut r = x86_setcc(13, 0) mut r = x86_movzx_64(0, 0) } else { mut r = emit32(2594158560) } mut r = 0 }
fn gen_cmp_eq2() (r: i64) { if g_target_isa == 1 { mut r = x86_setcc(4, 0) mut r = x86_movzx_64(0, 0) } else { mut r = emit32(2594117600) } mut r = 0 }
fn gen_cmp_ne() (r: i64) { if g_target_isa == 1 { mut r = x86_setcc(5, 0) mut r = x86_movzx_64(0, 0) } else { mut r = emit32(2594113504) } mut r = 0 }

fn gen_mod() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_reg(11, x86_reg(0))
        mut r = x86_mov_reg(0, x86_reg(1))
        mut r = x86_cdq()
        mut r = x86_idiv_reg(11)
        mut r = x86_mov_reg(x86_reg(0), 2)
    } else {
        mut r = gen_sdiv(2, 1, 0)
        mut r = gen_msub(0, 2, 0, 1)
    }
}

fn gen_arith_op(op: i64) (r: i64)
{
    if op == 43 {
        mut r = gen_add(0, 1, 0)
    } else {
        if op == 45 {
            mut r = gen_sub(0, 1, 0)
        } else {
            if op == 42 {
                mut r = gen_mul(0, 1, 0)
            } else {
                if op == 47 {
                    mut r = gen_sdiv(0, 1, 0)
                } else {
                    if op == 37 {
                        mut r = gen_mod()
                    } else {
                        if op == 38 {
                            mut r = gen_and(0, 1, 0)
                        } else {
                            if op == 124 {
                                mut r = gen_or(0, 1, 0)
                            } else {
                                if op == 94 {
                                    mut r = gen_xor(0, 1, 0)
                                } else {
                                    if op == 15854 {
                                        mut r = gen_lsr(0, 1, 0)
                                    } else {
                                        if op == 15420 {
                                            mut r = gen_lsl(0, 1, 0)
                                        } else {
                                            if op == 9798 {
                                                mut r = gen_and(0, 1, 0)
                                            } else {
                                                if op == 31870 {
                                                    mut r = gen_or(0, 1, 0)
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

fn gen_binop(op: i64) (r: i64)
{
    if op == 15677 {
        mut r = gen_cmp(1, 0)
        mut r = gen_cmp_eq2()
    } else {
        if op == 8645 {
            mut r = gen_cmp(1, 0)
            mut r = gen_cmp_ne()
        } else {
            if op == 60 {
                mut r = gen_cmp(1, 0)
                mut r = gen_cmp_lt()
            } else {
                if op == 62 {
                    mut r = gen_cmp(1, 0)
                    mut r = gen_cmp_gt()
                } else {
                    if op == 15485 {
                        mut r = gen_cmp(1, 0)
                        mut r = gen_cmp_le()
                    } else {
                        if op == 15997 {
                            mut r = gen_cmp(1, 0)
                            mut r = gen_cmp_ge()
                        } else {
                            mut r = gen_arith_op(op)
                        }
                    }
                }
            }
        }
    }
    mut r = 0
}
fn gen_glob_load(off: i64) (r: i64)
{
    mut r = gen_ldr(0, 19, off)
    mut r = 0
}

fn gen_glob_store(off: i64) (r: i64)
{
    mut r = gen_str(0, 19, off)
    mut r = 0
}

fn gen_expr_glob(v: i64) (r: i64)
{
    let goff: i64 = 0
    mut goff = glob_lookup(v)
    if goff >= 0 {
        mut r = gen_glob_load(goff)
    } else {
        if g_target_isa == 1 {
            let fap_pos: i64 = 0
            mut fap_pos = g_code_pos
            mut r = emit_byte(0x48)
            mut r = emit_byte(0x8D)
            mut r = emit_byte(0x05)
            mut r = emit_byte(0)
            mut r = emit_byte(0)
            mut r = emit_byte(0)
            mut r = emit_byte(0)
            __mem_store(g_fn_adr_patch_pos + g_fn_adr_patch_count * 8, fap_pos)
            __mem_store(g_fn_adr_patch_name + g_fn_adr_patch_count * 8, v)
            mut g_fn_adr_patch_count = g_fn_adr_patch_count + 1
        } else {
            let fap_pos: i64 = 0
            mut fap_pos = g_code_pos
            mut r = emit32(0x10000000)
            __mem_store(g_fn_adr_patch_pos + g_fn_adr_patch_count * 8, fap_pos)
            __mem_store(g_fn_adr_patch_name + g_fn_adr_patch_count * 8, v)
            mut g_fn_adr_patch_count = g_fn_adr_patch_count + 1
        }
    }
}

fn gen_expr_ident(v: i64) (r: i64)
{
    let off: i64 = 0
    let etag: i64 = 0
    let foff: i64 = 0
    mut etag = enum_lookup(v)
    if etag >= 0 {
        mut r = gen_enum_alloc()
        mut r = gen_movz(1, etag)
        mut r = gen_stur(1, 0, 0)
    } else {
        mut off = var_lookup(v)
        if off >= 0 {
            mut r = gen_ldur(0, 29, 0 - (off + 1) * 8)
        } else {
            mut foff = fn_lookup(v)
            if foff >= 0 {
                if g_target_isa == 1 {
                    let adr_pos4: i64 = 0
                    mut adr_pos4 = g_code_pos
                    mut r = emit_byte(0x48)
                    mut r = emit_byte(0x8D)
                    mut r = emit_byte(0x05)
                    mut r = emit_byte(0)
                    mut r = emit_byte(0)
                    mut r = emit_byte(0)
                    mut r = emit_byte(0)
                    let aoff4: i64 = 0
                    mut aoff4 = foff - (adr_pos4 + 7)
                    mut r = __byte_store(g_code, adr_pos4 + 3, aoff4 & 255)
                    mut r = __byte_store(g_code, adr_pos4 + 4, (aoff4 >> 8) & 255)
                    mut r = __byte_store(g_code, adr_pos4 + 5, (aoff4 >> 16) & 255)
                    mut r = __byte_store(g_code, adr_pos4 + 6, (aoff4 >> 24) & 255)
                } else {
                    let adr_pos: i64 = 0
                    mut adr_pos = g_code_pos
                    mut r = emit32(0x10000000)
                    let aoff: i64 = 0
                    mut aoff = foff - adr_pos
                    mut r = emit32_at(adr_pos, 0x10000000 | ((aoff & 3) << 29) | (((aoff >> 2) & 524287) << 5))
                }
            } else {
                mut r = gen_expr_glob(v)
            }
        }
    }
    mut r = 0
}

fn gen_assign_glob(name: i64) (r: i64)
{
    let goff: i64 = 0
    mut goff = glob_lookup(name)
    if goff >= 0 {
        mut r = gen_glob_store(goff)
    } else {
        mut r = compile_error("assignment to undefined variable", name)
    }
    mut r = 0
}

// Array index load: arr[idx] -> load 8 bytes from [arr + idx*8]
fn gen_expr_index(a: i64, b: i64) (r: i64)
{
    mut r = gen_expr(a)
    mut r = gen_push()
    mut r = gen_expr(b)
    mut r = gen_add(0, 0, 0)
    mut r = gen_add(0, 0, 0)
    mut r = gen_add(0, 0, 0)
    mut r = gen_pop_x1()
    mut r = gen_add(0, 1, 0)
    mut r = gen_ldr_reg(0, 0)
}

// Array index store: arr[idx] = val
fn gen_expr_index_assign(a: i64, b: i64) (r: i64)
{
    let arr_nd: i64 = 0
    let idx_nd: i64 = 0
    mut arr_nd = __mem_load(g_ast_a + a * 8)
    mut idx_nd = __mem_load(g_ast_b + a * 8)
    mut r = gen_expr(arr_nd)
    mut r = gen_push()
    mut r = gen_expr(idx_nd)
    mut r = gen_push()
    mut r = gen_expr(b)
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E1)
    mut r = gen_add(1, 1, 1)
    mut r = gen_add(1, 1, 1)
    mut r = gen_add(1, 1, 1)
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E2)
    mut r = gen_add(1, 2, 1)
    mut r = gen_str_reg(0, 1)
}


fn gen_expr_assign(a: i64, b: i64) (r: i64)
{
    let off: i64 = 0
    let target_kind: i64 = 0
    mut target_kind = __mem_load(g_ast_kind + a * 8)
    if target_kind == 8 {
        mut r = gen_expr_index_assign(a, b)
    } else {
        if target_kind == 7 {
            let fvoff: i64 = 0
            let foff_a: i64 = 0
            let inner_kind: i64 = 0
            let inner_nd: i64 = 0
            let total_foff: i64 = 0
            let base_nd2: i64 = 0
            mut r = gen_expr(b)
            mut foff_a = sf_lookup_by_field(__mem_load(g_ast_val + a * 8))
            mut inner_nd = __mem_load(g_ast_a + a * 8)
            mut inner_kind = __mem_load(g_ast_kind + inner_nd * 8)
            if inner_kind == 7 {
                mut total_foff = field_total_off(inner_nd) + foff_a
                mut base_nd2 = field_base_var(inner_nd)
                mut fvoff = var_lookup(__mem_load(g_ast_val + base_nd2 * 8))
            } else {
                mut fvoff = var_lookup(__mem_load(g_ast_val + inner_nd * 8))
                mut total_foff = foff_a
            }
            if fvoff >= 0 {
                mut r = gen_stur(0, 29, 0 - (fvoff + 1) * 8 - total_foff)
            }
        } else {
            mut r = gen_expr(b)
            mut off = var_lookup(__mem_load(g_ast_val + a * 8))
            if off >= 0 {
                mut r = gen_stur(0, 29, 0 - (off + 1) * 8)
            } else {
                mut r = gen_assign_glob(__mem_load(g_ast_val + a * 8))
            }
        }
    }
    mut r = 0
}

fn try_const_fold(nd: i64) (r: i64)
{
    let k: i64 = 0
    let op: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let k1: i64 = 0
    let k2: i64 = 0
    let v1: i64 = 0
    let v2: i64 = 0
    let cval: i64 = 0
    let folded: i64 = 0
    mut r = nd
    mut k = __mem_load(g_ast_kind + nd * 8)
    if k == 5 {
        mut op = __mem_load(g_ast_val + nd * 8)
        mut a = __mem_load(g_ast_a + nd * 8)
        mut b = __mem_load(g_ast_b + nd * 8)
        mut k1 = __mem_load(g_ast_kind + a * 8)
        mut k2 = __mem_load(g_ast_kind + b * 8)
        if k1 == 1 {
            if k2 == 1 {
                mut v1 = __mem_load(g_ast_val + a * 8)
                mut v2 = __mem_load(g_ast_val + b * 8)
                if op == 43 {
                    mut cval = v1 + v2
                    mut folded = 1
                } else {
                    if op == 45 {
                        mut cval = v1 - v2
                        mut folded = 1
                    } else {
                        if op == 42 {
                            mut cval = v1 * v2
                            mut folded = 1
                        }
                    }
                }
                if folded == 1 {
                    __mem_store(g_ast_kind + nd * 8, 1)
                    __mem_store(g_ast_val + nd * 8, cval)
                    __mem_store(g_ast_a + nd * 8, 0)
                    __mem_store(g_ast_b + nd * 8, 0)
                }
            }
        }
        if folded == 0 {
            if k1 == 1 {
                mut v1 = __mem_load(g_ast_val + a * 8)
                if op == 43 {
                    if v1 == 0 {
                        __mem_store(g_ast_kind + nd * 8, k2)
                        __mem_store(g_ast_val + nd * 8, __mem_load(g_ast_val + b * 8))
                        __mem_store(g_ast_a + nd * 8, __mem_load(g_ast_a + b * 8))
                        __mem_store(g_ast_b + nd * 8, __mem_load(g_ast_b + b * 8))
                    }
                } else {
                    if op == 42 {
                        if v1 == 0 {
                            __mem_store(g_ast_kind + nd * 8, 1)
                            __mem_store(g_ast_val + nd * 8, 0)
                            __mem_store(g_ast_a + nd * 8, 0)
                            __mem_store(g_ast_b + nd * 8, 0)
                        } else {
                            if v1 == 1 {
                                __mem_store(g_ast_kind + nd * 8, k2)
                                __mem_store(g_ast_val + nd * 8, __mem_load(g_ast_val + b * 8))
                                __mem_store(g_ast_a + nd * 8, __mem_load(g_ast_a + b * 8))
                                __mem_store(g_ast_b + nd * 8, __mem_load(g_ast_b + b * 8))
                            }
                        }
                    }
                }
            }
            if k2 == 1 {
                mut v2 = __mem_load(g_ast_val + b * 8)
                if op == 43 {
                    if v2 == 0 {
                        __mem_store(g_ast_kind + nd * 8, k1)
                        __mem_store(g_ast_val + nd * 8, __mem_load(g_ast_val + a * 8))
                        __mem_store(g_ast_a + nd * 8, __mem_load(g_ast_a + a * 8))
                        __mem_store(g_ast_b + nd * 8, __mem_load(g_ast_b + a * 8))
                    }
                } else {
                    if op == 45 {
                        if v2 == 0 {
                            __mem_store(g_ast_kind + nd * 8, k1)
                            __mem_store(g_ast_val + nd * 8, __mem_load(g_ast_val + a * 8))
                            __mem_store(g_ast_a + nd * 8, __mem_load(g_ast_a + a * 8))
                            __mem_store(g_ast_b + nd * 8, __mem_load(g_ast_b + a * 8))
                        }
                    } else {
                        if op == 42 {
                            if v2 == 0 {
                                __mem_store(g_ast_kind + nd * 8, 1)
                                __mem_store(g_ast_val + nd * 8, 0)
                                __mem_store(g_ast_a + nd * 8, 0)
                                __mem_store(g_ast_b + nd * 8, 0)
                            } else {
                                if v2 == 1 {
                                    __mem_store(g_ast_kind + nd * 8, k1)
                                    __mem_store(g_ast_val + nd * 8, __mem_load(g_ast_val + a * 8))
                                    __mem_store(g_ast_a + nd * 8, __mem_load(g_ast_a + a * 8))
                                    __mem_store(g_ast_b + nd * 8, __mem_load(g_ast_b + a * 8))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

fn gen_expr_binop(t1: i64, t2: i64, op: i64) (r: i64)
{
    let fis_float: i64 = 0
    mut fis_float = is_float_node(t1)
    if fis_float == 0 {
        mut fis_float = is_float_node(t2)
    }
    if fis_float == 1 {
        if op == 43 {
            mut r = gen_expr(t1)
            mut r = gen_push()
            mut r = gen_expr(t2)
            mut r = gen_pop_x1()
            mut r = gen_fmov_v_from_x(0, 0)
            mut r = gen_fmov_v_from_x(1, 1)
            mut r = gen_fadd(0, 0, 1)
            mut r = gen_fmov_x_from_v(0, 0)
        } else {
            if op == 45 {
                mut r = gen_expr(t1)
                mut r = gen_push()
                mut r = gen_expr(t2)
                mut r = gen_pop_x1()
                // X1 holds the left operand and X0 the right one: D0 = left, D1 = right.
                mut r = gen_fmov_v_from_x(1, 0)
                mut r = gen_fmov_v_from_x(0, 1)
                mut r = gen_fsub(0, 0, 1)
                mut r = gen_fmov_x_from_v(0, 0)
            } else {
                if op == 42 {
                    mut r = gen_expr(t1)
                    mut r = gen_push()
                    mut r = gen_expr(t2)
                    mut r = gen_pop_x1()
                    mut r = gen_fmov_v_from_x(0, 0)
                    mut r = gen_fmov_v_from_x(1, 1)
                    mut r = gen_fmul(0, 0, 1)
                    mut r = gen_fmov_x_from_v(0, 0)
                } else {
                    if op == 47 {
                        mut r = gen_expr(t1)
                        mut r = gen_push()
                        mut r = gen_expr(t2)
                        mut r = gen_pop_x1()
                        mut r = gen_fmov_v_from_x(1, 0)
                        mut r = gen_fmov_v_from_x(0, 1)
                        mut r = gen_fdiv(0, 0, 1)
                        mut r = gen_fmov_x_from_v(0, 0)
                    } else {
                        mut r = gen_expr(t1)
                        mut r = gen_push()
                        mut r = gen_expr(t2)
                        mut r = gen_pop_x1()
                        mut r = gen_binop(op)
                    }
                }
            }
        }
    } else {
        mut r = gen_expr(t1)
        mut r = gen_push()
        mut r = gen_expr(t2)
        mut r = gen_pop_x1()
        mut r = gen_binop(op)
    }
    mut r = 0
}

fn str_const_add(s: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < g_str_const_count {
        if __mem_load(g_str_const + i * 8) == s {
            mut r = g_glob_count + i
        }
        mut i = i + 1
    }
    mut r = g_glob_count + g_str_const_count
    __mem_store(g_str_const + g_str_const_count * 8, s)
    mut g_str_const_count = g_str_const_count + 1
}

fn str_adr_patch_add(pos: i64, idx: i64) (r: i64)
{
    __mem_store(g_adr_patch_pos + g_adr_patch_count * 8, pos)
    __mem_store(g_adr_patch_idx + g_adr_patch_count * 8, idx)
    mut g_adr_patch_count = g_adr_patch_count + 1
    mut r = 0
}

fn gen_expr_str(v: i64) (r: i64)
{
    let idx: i64 = 0
    let adr_pos: i64 = 0
    mut idx = str_const_add(v)
    mut adr_pos = g_code_pos
    if g_target_isa == 1 {
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x05)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
    } else {
        mut r = emit32(0x10000000)
    }
    mut r = str_adr_patch_add(adr_pos, idx)
    mut r = 0
}

// Unary operators: -x and !x.
// The parser turns !x into node 33 when x is a bool (the logical not: 1
// when x is 0, otherwise 0) and into node 126 when x is an integer (the
// bitwise not).  See is_bool_node.
fn gen_expr_unop(op: i64, a: i64) (r: i64)
{
    mut r = gen_expr(a)
    if op == 45 {
        mut r = gen_sub(0, 31, 0)
    }
    if op == 33 {
        mut r = gen_cmp(0, 31)
        mut r = gen_cmp_eq2()
    }
    if op == 126 {
        if g_target_isa == 1 {
            mut r = x86_not_reg(x86_reg(0))
        } else {
            mut r = emit32(0xAA2003E0)
        }
    }
    mut r = 0
}

// Generate code for a closure expression (kind 27)
// v = param_count, a = params (stmtlist of param nodes), b = body expr
// Creates an anonymous function and returns its address via ADR
fn gen_closure(param_count: i64, params: i64, body: i64) (r: i64)
{
    let saved_var_count: i64 = 0
    let p: i64 = 0
    let pname: i64 = 0
    let reg: i64 = 0
    let foff: i64 = 0
    let adr_pos: i64 = 0
    let aoff: i64 = 0
    let skip_pos: i64 = 0
    let voff: i64 = 0
    let saved_loop_depth: i64 = 0
    mut saved_var_count = g_var_count
    // The body is a function of its own: a break in it must not leave a
    // loop of the function around it.
    mut saved_loop_depth = g_loop_depth
    mut g_loop_depth = 0
    // Skip over the function body
    mut skip_pos = g_code_pos
    mut r = gen_b(0)
    // Generate anonymous function
    mut foff = g_code_pos
    mut r = gen_prologue()
    // Params: X0=first arg, X1=second, etc.
    // Register number starts at 0; variable offset starts at saved_var_count
    mut p = params
    mut reg = 0
    mut voff = saved_var_count
    while p > 0 {
        mut pname = extract_name(p)
        if pname > 0 {
            mut r = var_add(pname, voff)
            mut r = gen_stur(reg, 29, 0 - (voff + 1) * 8)
            mut voff = voff + 1
        }
        mut p = extract_next(p)
        mut reg = reg + 1
    }
    mut r = gen_expr(body)
    mut r = gen_epilogue()
    mut g_loop_depth = saved_loop_depth
    // Patch skip jump to here
    mut r = patch_b(skip_pos, g_code_pos - skip_pos)
    // ADR to get function address
    mut adr_pos = g_code_pos
    if g_target_isa == 1 {
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x05)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut aoff = foff - (adr_pos + 7)
        mut r = __byte_store(g_code, adr_pos + 3, aoff & 255)
        mut r = __byte_store(g_code, adr_pos + 4, (aoff >> 8) & 255)
        mut r = __byte_store(g_code, adr_pos + 5, (aoff >> 16) & 255)
        mut r = __byte_store(g_code, adr_pos + 6, (aoff >> 24) & 255)
    } else {
        mut r = emit32(0x10000000)
        mut aoff = foff - adr_pos
        mut r = emit32_at(adr_pos, 0x10000000 | ((aoff & 3) << 29) | (((aoff >> 2) & 524287) << 5))
    }
    mut g_var_count = saved_var_count
    mut r = 0
}

fn field_total_off(nd: i64) (r: i64)
{
    let k: i64 = 0
    let inner: i64 = 0
    let foff: i64 = 0
    mut r = 0
    mut k = __mem_load(g_ast_kind + nd * 8)
    if k == 7 {
        mut foff = sf_lookup_by_field(__mem_load(g_ast_val + nd * 8))
        mut inner = __mem_load(g_ast_a + nd * 8)
        mut r = field_total_off(inner) + foff
    }
}

fn field_base_var(nd: i64) (r: i64)
{
    let k: i64 = 0
    mut r = nd
    mut k = __mem_load(g_ast_kind + nd * 8)
    if k == 7 {
        mut r = field_base_var(__mem_load(g_ast_a + nd * 8))
    }
}

fn gen_expr_field(field_name: i64, obj_nd: i64) (r: i64)
{
    let foff: i64 = 0
    let sn: i64 = 0
    let voff: i64 = 0
    let total_off: i64 = 0
    let base_nd: i64 = 0
    mut foff = sf_lookup_by_field(field_name)
    mut sn = __mem_load(g_ast_kind + obj_nd * 8)
    if sn == 3 {
        mut voff = var_lookup(__mem_load(g_ast_val + obj_nd * 8))
        if voff >= 0 {
            mut r = gen_ldur(0, 29, 0 - (voff + 1) * 8 - foff)
        } else {
            mut r = gen_expr(obj_nd)
        }
    } else {
        if sn == 7 {
            mut total_off = field_total_off(obj_nd) + foff
            mut base_nd = field_base_var(obj_nd)
            mut voff = var_lookup(__mem_load(g_ast_val + base_nd * 8))
            if voff >= 0 {
                mut r = gen_ldur(0, 29, 0 - (voff + 1) * 8 - total_off)
            } else {
                mut r = gen_expr(obj_nd)
            }
        } else {
            mut r = gen_expr(obj_nd)
        }
    }
    mut r = 0
}

fn gen_expr_dispatch(k: i64, v: i64, a: i64, b: i64) (r: i64)
{
    if k == 1 {
        mut r = gen_movz(0, v & 65535)
        if (v >> 16) != 0 {
            mut r = gen_movk(0, (v >> 16) & 65535, 16)
        }
        if (v >> 32) != 0 {
            mut r = gen_movk(0, (v >> 32) & 65535, 32)
        }
        if (v >> 48) != 0 {
            mut r = gen_movk(0, (v >> 48) & 65535, 48)
        }
    } else {
        if k == 2 {
            mut r = gen_expr_str(v)
        } else {
            if k == 3 {
                mut r = gen_expr_ident(v)
            } else {
                if k == 5 {
                    mut r = gen_expr_binop(a, b, v)
                } else {
                    if k == 4 {
                        mut r = gen_call(v, a)
                    } else {
                        if k == 6 {
                            mut r = gen_expr_unop(v, a)
                        } else {
                            if k == 9 {
                                mut r = gen_expr_assign(a, b)
                            } else {
                                if k == 25 {
                                    mut r = gen_expr_await(a)
                                } else {
                                    if k == 26 {
                                        mut r = gen_float_lit(v, a, b)
                                    } else {
                                        if k == 27 {
                                            mut r = gen_closure(v, a, b)
                                        } else {
                                            if k == 7 {
                                                mut r = gen_expr_field(v, a)
                                            } else {
                                                mut r = gen_movz(0, 0)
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

// Yield the value currently in X0 (no expression evaluation)
fn gen_yield_x0() (r: i64)
{
    if g_target_isa == 1 {
        let yx_pos: i64 = 0
        mut r = x86_store_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_store_reg(x86_reg(29), x86_reg(20), 48)
        mut r = x86_mov_reg(x86_reg(2), x86_reg(31))
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 0)
        mut yx_pos = g_code_pos
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x15)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 8)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 16)
        mut r = x86_mov_reg(x86_reg(31), x86_reg(2))
        mut r = x86_load_reg(x86_reg(29), x86_reg(20), 56)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 24)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xE2)
        let yxoff: i64 = 0
        mut yxoff = g_code_pos - (yx_pos + 7)
        mut r = __byte_store(g_code, yx_pos + 3, yxoff & 255)
        mut r = __byte_store(g_code, yx_pos + 4, (yxoff >> 8) & 255)
        mut r = __byte_store(g_code, yx_pos + 5, (yxoff >> 16) & 255)
        mut r = __byte_store(g_code, yx_pos + 6, (yxoff >> 24) & 255)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
    } else {
        let yx2_pos: i64 = 0
        mut r = gen_stur(0, 20, 40)
        mut r = gen_stur(29, 20, 48)
        mut r = gen_mov_sp(2, 31)
        mut r = gen_stur(2, 20, 0)
        mut yx2_pos = g_code_pos
        mut r = emit32(0x10000002)
        mut r = gen_stur(2, 20, 8)
        mut r = gen_ldur(2, 20, 16)
        mut r = gen_mov_sp(31, 2)
        mut r = gen_ldur(29, 20, 56)
        mut r = gen_ldur(0, 20, 40)
        mut r = gen_ldur(2, 20, 24)
        mut r = emit32(0xD65F0040)
        let yx2off: i64 = 0
        mut yx2off = g_code_pos - yx2_pos
        mut r = emit32_at(yx2_pos, 0x10000002 | ((yx2off & 3) << 29) | (((yx2off >> 2) & 524287) << 5))
        mut r = gen_ldur(0, 20, 40)
    }
    mut r = 0
}

// __yield_to(port, val): yield val to a specific output port.
// Pops val (X0, top) and port (X1, below), stores port at coro_state[112],
// stores val at coro_state[40], then yields.
fn gen_yield_to_builtin() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E0)
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E1)
    if g_target_isa == 1 {
        mut r = x86_store_reg(x86_reg(1), x86_reg(20), 112)
        let yt_pos: i64 = 0
        mut r = x86_store_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_store_reg(x86_reg(29), x86_reg(20), 48)
        mut r = x86_mov_reg(x86_reg(2), x86_reg(31))
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 0)
        mut yt_pos = g_code_pos
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x15)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 8)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 16)
        mut r = x86_mov_reg(x86_reg(31), x86_reg(2))
        mut r = x86_load_reg(x86_reg(29), x86_reg(20), 56)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 24)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xE2)
        let ytoff: i64 = 0
        mut ytoff = g_code_pos - (yt_pos + 7)
        mut r = __byte_store(g_code, yt_pos + 3, ytoff & 255)
        mut r = __byte_store(g_code, yt_pos + 4, (ytoff >> 8) & 255)
        mut r = __byte_store(g_code, yt_pos + 5, (ytoff >> 16) & 255)
        mut r = __byte_store(g_code, yt_pos + 6, (ytoff >> 24) & 255)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
    } else {
        mut r = gen_stur(1, 20, 112)
        let yt2_pos: i64 = 0
        mut r = gen_stur(0, 20, 40)
        mut r = gen_stur(29, 20, 48)
        mut r = gen_mov_sp(2, 31)
        mut r = gen_stur(2, 20, 0)
        mut yt2_pos = g_code_pos
        mut r = emit32(0x10000002)
        mut r = gen_stur(2, 20, 8)
        mut r = gen_ldur(2, 20, 16)
        mut r = gen_mov_sp(31, 2)
        mut r = gen_ldur(29, 20, 56)
        mut r = gen_ldur(0, 20, 40)
        mut r = gen_ldur(2, 20, 24)
        mut r = emit32(0xD65F0040)
        let yt2off: i64 = 0
        mut yt2off = g_code_pos - yt2_pos
        mut r = emit32_at(yt2_pos, 0x10000002 | ((yt2off & 3) << 29) | (((yt2off >> 2) & 524287) << 5))
        mut r = gen_ldur(0, 20, 40)
    }
    mut r = 0
}

// __coro_port(coro): get which port the last yield went to.
// Pops coro state ptr, loads port from [coro+112]
fn gen_coro_port_builtin() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(0)
        mut r = x86_load_reg(x86_reg(0), x86_reg(0), 112)
    } else {
        mut r = emit32(0xF84107E0)
        mut r = gen_ldur(0, 0, 112)
    }
    mut r = 0
}

// Await loop for use inside coroutines: resume inner coro, check done,
// if not done yield value to caller, repeat until done.
fn gen_await_loop_coro() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_store_reg(x86_reg(0), x86_reg(20), 64)
        let al_pos: i64 = 0
        mut al_pos = g_code_pos
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 64)
        mut r = gen_push()
        mut r = x86_store_reg(x86_reg(20), x86_reg(29), 0 - 240)
        mut r = gen_coro_resume_builtin(1)
        mut r = x86_load_reg(x86_reg(20), x86_reg(29), 0 - 240)
        mut r = x86_store_reg(x86_reg(0), x86_reg(20), 80)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 64)
        mut r = gen_push()
        mut r = gen_coro_done_builtin(1)
        mut r = x86_mov_imm(1, 0)
        mut r = x86_cmp_reg(0, 1)
        let al_done: i64 = 0
        mut al_done = g_code_pos
        mut r = x86_jcc(5, 0)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 80)
        mut r = gen_yield_x0()
        mut r = gen_b(al_pos - g_code_pos)
        mut r = patch_bcond(al_done, g_code_pos - al_done)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 80)
    } else {
        mut r = gen_stur(0, 20, 64)
        let al2_pos: i64 = 0
        mut al2_pos = g_code_pos
        mut r = gen_ldur(0, 20, 64)
        mut r = gen_push()
        mut r = gen_stur(20, 29, 0 - 240)
        mut r = gen_coro_resume_builtin(1)
        mut r = gen_ldur(20, 29, 0 - 240)
        mut r = gen_stur(0, 20, 80)
        mut r = gen_ldur(0, 20, 64)
        mut r = gen_push()
        mut r = gen_coro_done_builtin(1)
        mut r = gen_movz(1, 0)
        mut r = gen_cmp(0, 1)
        let al2_done: i64 = 0
        mut al2_done = g_code_pos
        mut r = gen_bcond(1, 0)
        mut r = gen_ldur(0, 20, 80)
        mut r = gen_yield_x0()
        mut r = gen_b(al2_pos - g_code_pos)
        mut r = patch_bcond(al2_done, g_code_pos - al2_done)
        mut r = gen_ldur(0, 20, 80)
    }
    mut r = 0
}

fn gen_expr_await(a: i64) (r: i64)
{
    mut r = gen_expr(a)
    if g_is_coro == 1 {
        mut r = gen_await_loop_coro()
    } else {
        mut r = gen_push()
        if g_target_isa == 1 {
            mut r = gen_push()
            mut r = x86_mov_reg(x86_reg(23), x86_reg(20))
            mut r = gen_coro_resume_builtin(1)
            mut r = x86_mov_reg(x86_reg(20), x86_reg(23))
        } else {
            mut r = gen_mov(23, 20)
            mut r = gen_coro_resume_builtin(1)
            mut r = gen_mov(20, 23)
        }
    }
    mut r = 0
}

fn gen_expr(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut r = try_const_fold(nd)
    mut k = ast_field(nd, g_ast_kind)
    mut v = ast_field(nd, g_ast_val)
    mut a = ast_field(nd, g_ast_a)
    mut b = ast_field(nd, g_ast_b)
    if k == 8 {
        mut r = gen_expr_index(a, b)
    } else {
        mut r = gen_expr_dispatch(k, v, a, b)
    }
    mut r = 0
}
// Generate function call
// Pop to X6 and X7: the seventh and eighth argument of a call.
fn gen_pop_x6() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(x86_reg(6))
    } else {
        mut r = emit32(0xF84107E6)
    }
}

fn gen_pop_x7() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(x86_reg(7))
    } else {
        mut r = emit32(0xF84107E7)
    }
}

// Arguments go in X0 to X7 (on x86-64 the registers x86_reg gives for
// them).  There is no stack passing: gen_call_normal2 and gen_params
// refuse a ninth argument.
fn gen_pop_args(arg_count: i64) (r: i64)
{
    let i: i64 = 0
    mut i = arg_count
    while i > 0 {
        mut i = i - 1
        if i == 0 {
            mut r = gen_pop_x0()
        } else {
            if i == 1 {
                mut r = gen_pop_x1()
            } else {
                if i == 2 {
                    mut r = gen_pop_x2()
                } else {
                    if i == 3 {
                        mut r = gen_pop_x3()
                    } else {
                        if i == 4 {
                            mut r = gen_pop_x4()
                        } else {
                            if i == 5 {
                                mut r = gen_pop_x5()
                            } else {
                                if i == 6 {
                                    mut r = gen_pop_x6()
                                } else {
                                    if i == 7 {
                                        mut r = gen_pop_x7()
                                    } else {
                                        mut r = gen_pop_discard()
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

fn check_bytes(name: i64, b0: i64, b1: i64, b2: i64, b3: i64) (r: i64)
{
    mut r = 0
    if __byte_load(name, 0) == b0 {
        if __byte_load(name, 1) == b1 {
            if __byte_load(name, 2) == b2 {
                if __byte_load(name, 3) == b3 {
                    mut r = 1
                }
            }
        }
    }
}

fn is_builtin_name(name: i64) (r: i64)
{
    let b0: i64 = 0
    let b1: i64 = 0
    let b2: i64 = 0
    let b3: i64 = 0
    mut r = 0
    mut b0 = __byte_load(name, 0)
    mut b1 = __byte_load(name, 1)
    mut b2 = __byte_load(name, 2)
    mut b3 = __byte_load(name, 3)
    if b0 == 95 {
        if b1 == 95 {
            if b2 == 115 {
                if b3 == 111 {
                    mut r = 1
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 98 {
                    mut r = check_bytes(name, 95, 95, 98, 121)
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 114 {
                    if b3 == 101 {
                        mut r = check_bytes(name, 95, 95, 114, 101)
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 109 {
                    if b3 == 101 {
                        mut r = check_bytes(name, 95, 95, 109, 101)
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 109 {
                    if b3 == 97 {
                        mut r = check_bytes(name, 95, 95, 109, 97)
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 97 {
                    if b3 == 108 {
                        mut r = check_bytes(name, 95, 95, 97, 108)
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 115 {
                    if b3 == 116 {
                        mut r = check_bytes(name, 95, 95, 115, 116)
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 115 {
                    if b3 == 121 {
                        mut r = check_bytes(name, 95, 95, 115, 121)
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 115 {
                    if b3 == 99 {
                        mut r = 1
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 115 {
                    if b3 == 111 {
                        mut r = 1
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 102 {
                    mut r = 1
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 105 {
                    mut r = 1
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 121 {
                    mut r = 1
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 112 {
                    if __byte_load(name, 4) != 101 {
                        mut r = 1
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 95 {
            if b1 == 95 {
                if b2 == 99 {
                    mut r = 1
                }
            }
        }
    }
    if r == 0 {
        if b0 == 112 {
            if b1 == 114 {
                if b2 == 105 {
                    if b3 == 110 {
                        if __byte_load(name, 4) == 116 {
                            if __byte_load(name, 5) == 0 {
                                mut r = 1
                            }
                        }
                    }
                }
            }
        }
    }
    if r == 0 {
        if b0 == 112 {
            if b1 == 114 {
                if b2 == 105 {
                    if b3 == 110 {
                        if __byte_load(name, 4) == 116 {
                            if __byte_load(name, 5) == 108 {
                                if __byte_load(name, 6) == 110 {
                                    mut r = 1
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

fn gen_eval_one(arg_nd: i64) (r: i64)
{
    let k: i64 = 0
    let actual: i64 = 0
    let next_arg: i64 = 0
    mut k = __mem_load(g_ast_kind + arg_nd * 8)
    mut actual = arg_nd
    mut next_arg = 0
    if k == 20 {
        mut actual = __mem_load(g_ast_a + arg_nd * 8)
        mut next_arg = __mem_load(g_ast_b + arg_nd * 8)
    }
    mut r = gen_expr(actual)
    mut r = gen_push()
    mut r = next_arg
}

fn gen_eval_args(first_arg: i64) (r: i64)
{
    let count: i64 = 0
    let cur: i64 = 0
    mut count = 0
    mut cur = first_arg
    while cur > 0 {
        mut cur = gen_eval_one(cur)
        mut count = count + 1
    }
    mut r = count
}

fn gen_str_eq_swap() (r: i64)
{
    mut r = gen_mov(2, 0)
    mut r = gen_mov(0, 1)
    mut r = gen_mov(1, 2)
    mut r = 0
}

fn gen_str_eq_cmp() (r: i64)
{
    mut r = gen_ldrb_reg(3, 0, 4)
    mut r = gen_ldrb_reg(5, 1, 4)
    mut r = gen_cmp(3, 5)
    mut r = 0
}

fn gen_str_eq_branch() (r: i64)
{
    let ne_pos: i64 = 0
    let eq_pos: i64 = 0
    mut ne_pos = g_code_pos
    mut r = gen_bcond(1, 0)
    mut r = gen_cmp(3, 31)
    mut eq_pos = g_code_pos
    mut r = gen_bcond(0, 0)
    mut r = patch_bcond(ne_pos, g_code_pos - ne_pos)
    mut r = 0
}

fn gen_str_eq_inc(loop_pos: i64) (r: i64)
{
    mut r = gen_add_imm(4, 4, 1)
    mut r = gen_b(loop_pos - g_code_pos)
    mut r = 0
}

fn gen_str_eq_ne() (r: i64)
{
    mut r = gen_movz(0, 0)
    mut r = 0
}

fn gen_str_eq_inline() (r: i64)
{
    let loop_pos: i64 = 0
    let ne_branch_pos: i64 = 0
    let eq_branch_pos: i64 = 0
    let skip_branch_pos: i64 = 0
    // Pop args: s2 -> X1, s1 -> X0
    mut r = gen_pop_x1()
    mut r = gen_pop_x0()
    // Save caller-saved regs
    mut r = gen_caller_save()
    // Reload args from saved area
    mut r = gen_ldr(0, 31, 2)
    mut r = gen_ldr(1, 31, 3)
    mut r = gen_movz(4, 0)
    mut r = gen_str_eq_swap()
    mut loop_pos = g_code_pos
    mut r = gen_str_eq_cmp()
    // B.NE not_equal (forward, will be patched)
    mut ne_branch_pos = g_code_pos
    mut r = gen_bcond(1, 0)
    // Check if byte is zero (end of string)
    mut r = gen_cmp(3, 31)
    // B.EQ equal (forward, will be patched)
    mut eq_branch_pos = g_code_pos
    mut r = gen_bcond(0, 0)
    // Increment counter and loop back
    mut r = gen_str_eq_inc(loop_pos)
    // equal: return 1
    mut r = patch_bcond(eq_branch_pos, g_code_pos - eq_branch_pos)
    mut r = gen_movz(0, 1)
    // B done (skip not_equal case)
    mut skip_branch_pos = g_code_pos
    mut r = gen_b(0)
    // not_equal: patch B.NE to here, return 0
    mut r = patch_bcond(ne_branch_pos, g_code_pos - ne_branch_pos)
    mut r = gen_str_eq_ne()
    // done: patch skip branch to here
    mut r = patch_b(skip_branch_pos, g_code_pos - skip_branch_pos)
    // Save return value and restore caller-saved regs
    mut r = gen_save_retval()
    mut r = gen_caller_restore()
    mut r = gen_load_retval()
    mut r = gen_add_sp()
    mut r = 0
}

fn gen_byte_load_builtin() (r: i64)
{
    mut r = gen_mov(2, 0)
    mut r = gen_mov(0, 1)
    mut r = gen_mov(1, 2)
    mut r = gen_ldrb_reg(0, 0, 1)
}

fn gen_byte_store_builtin() (r: i64)
{
    mut r = gen_mov(3, 0)
    mut r = gen_mov(0, 2)
    mut r = gen_mov(2, 3)
    mut r = gen_strb_reg(0, 2, 1)
}

fn gen_mem_load_builtin() (r: i64)
{
    mut r = gen_ldr_reg(0, 0)
}

fn gen_mem_store_builtin() (r: i64)
{
    mut r = gen_mov(2, 0)
    mut r = gen_mov(0, 1)
    mut r = gen_mov(1, 2)
    mut r = gen_str_reg(0, 1)
}

fn gen_byte_builtin() (r: i64)
{
    if __byte_load(g_call_name, 7) == 108 {
        mut r = gen_pop_x1()
        mut r = gen_pop_x0()
        mut r = gen_byte_load_builtin()
    } else {
        mut r = gen_pop_x2()
        mut r = gen_pop_x1()
        mut r = gen_pop_x0()
        mut r = gen_byte_store_builtin()
    }
}

// Only __mem_load and __mem_store exist in this compiler.  Every other
// name that starts with __me used to be compiled as one of the two:
// __mem_load_f32 and __mem_load_bf16 (bootstrap only) as a plain 64-bit
// load, __mem_store_f32 as a 64-bit store.  For those nothing is emitted
// now, and gen_call reports the name as an unknown builtin.
fn gen_mem_builtin() (r: i64)
{
    if my_str_eq(g_call_name, "__mem_load") == 1 {
        mut r = gen_pop_x0()
        mut r = gen_mem_load_builtin()
    } else {
        if my_str_eq(g_call_name, "__mem_store") == 1 {
            mut r = gen_pop_x1()
            mut r = gen_pop_x0()
            mut r = gen_mem_store_builtin()
        }
    }
}


// After svc #0x80 on macOS (aarch64): a failed call leaves the positive
// error number in X0 and sets the carry flag.  Negate X0 then, so that a
// failed call gives a negative number, as it does on Linux and as the
// builtins are documented ("0 or -errno"): cneg x0, x0, cs.  Without it
// open() of a missing file gave 2, which looks like a descriptor, and a
// read from an empty non-blocking socket gave 35, which looks like 35
// bytes.  Used for __syscall and for the calls gen_socket_syscall makes
// (sockets, fcntl, poll, the open and write of a graph).
fn gen_macos_syscall_result() (r: i64)
{
    mut r = emit32(0xDA803400)
}

fn gen_syscall_builtin(arg_count: i64) (r: i64)
{
    let n: i64 = 0
    mut n = arg_count
    if g_target_isa == 1 {
        if n > 6 { mut r = x86_pop_reg(x86_reg(5)); mut n = n - 1 }
        if n > 5 { mut r = x86_pop_reg(x86_reg(4)); mut n = n - 1 }
        if n > 4 { mut r = x86_pop_reg(x86_reg(3)); mut n = n - 1 }
        if n > 3 { mut r = x86_pop_reg(x86_reg(2)); mut n = n - 1 }
        if n > 2 { mut r = x86_pop_reg(x86_reg(1)); mut n = n - 1 }
        if n > 1 { mut r = x86_pop_reg(x86_reg(0)); mut n = n - 1 }
        mut r = x86_pop_reg(x86_reg(6))
        mut r = gen_caller_save()
        if arg_count > 1 { mut r = x86_load_reg(7, 4, 16) }
        if arg_count > 2 { mut r = x86_load_reg(6, 4, 24) }
        if arg_count > 3 { mut r = x86_load_reg(2, 4, 32) }
        if arg_count > 4 { mut r = x86_load_reg(10, 4, 40) }
        if arg_count > 5 { mut r = x86_load_reg(8, 4, 48) }
        if arg_count > 6 { mut r = x86_load_reg(9, 4, 56) }
        mut r = x86_load_reg(0, 4, 64)
        mut r = x86_syscall()
    } else {
        if n > 6 { mut r = emit32(0xF84107E5); mut n = n - 1 }
        if n > 5 { mut r = emit32(0xF84107E4); mut n = n - 1 }
        if n > 4 { mut r = emit32(0xF84107E3); mut n = n - 1 }
        if n > 3 { mut r = emit32(0xF84107E2); mut n = n - 1 }
        if n > 2 { mut r = emit32(0xF84107E1); mut n = n - 1 }
        if n > 1 { mut r = emit32(0xF84107E0); mut n = n - 1 }
        mut r = emit32(0xF84107E6)
        mut r = gen_caller_save()
        if arg_count > 1 { mut r = gen_ldr(0, 31, 2) }
        if arg_count > 2 { mut r = gen_ldr(1, 31, 3) }
        if arg_count > 3 { mut r = gen_ldr(2, 31, 4) }
        if arg_count > 4 { mut r = gen_ldr(3, 31, 5) }
        if arg_count > 5 { mut r = gen_ldr(4, 31, 6) }
        if arg_count > 6 { mut r = gen_ldr(5, 31, 7) }
        if g_target_os == 0 {
            mut r = gen_mov(16, 6)
            mut r = emit32(0xD4001001)
            mut r = gen_macos_syscall_result()
        } else {
            mut r = gen_mov(8, 6)
            mut r = emit32(0xD4000001)
        }
    }
    mut r = gen_call_finish()
    mut r = 0
}

fn gen_print_int_builtin(is_println: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_pop_reg(0)
        mut r = x86_sub_imm(4, 32)
        mut r = x86_mov_reg(6, 4)
        mut r = x86_add_imm(6, 31)
        mut r = x86_mov_imm(1, 0)
        mut r = x86_store8_reg(1, 6, 0)
        mut r = x86_or_reg(0, 0)
        let zero_pos: i64 = 0
        mut zero_pos = g_code_pos
        mut r = x86_jcc(4, 0)
        mut r = x86_mov_imm(1, 0)
        mut r = x86_or_reg(0, 0)
        let neg_pos: i64 = 0
        mut neg_pos = g_code_pos
        mut r = x86_jcc(13, 0)
        mut r = x86_neg_reg(0)
        mut r = x86_mov_imm(1, 1)
        let pos_label: i64 = 0
        mut pos_label = g_code_pos
        mut r = patch_bcond(neg_pos, pos_label - neg_pos)
        let loop_pos: i64 = 0
        mut loop_pos = g_code_pos
        mut r = x86_mov_imm(11, 10)
        mut r = x86_xor_reg(2, 2)
        mut r = x86_div_reg(11)
        mut r = x86_add_imm(2, 48)
        mut r = x86_sub_imm(6, 1)
        mut r = x86_store8_reg(2, 6, 0)
        mut r = x86_or_reg(0, 0)
        let cbnz_pos: i64 = 0
        mut cbnz_pos = g_code_pos
        mut r = x86_jcc(5, 0)
        mut r = patch_bcond(cbnz_pos, loop_pos - cbnz_pos)
        mut r = x86_or_reg(1, 1)
        let skip_minus: i64 = 0
        mut skip_minus = g_code_pos
        mut r = x86_jcc(4, 0)
        mut r = x86_sub_imm(6, 1)
        mut r = x86_mov_imm(2, 45)
        mut r = x86_store8_reg(2, 6, 0)
        let write_label: i64 = 0
        mut write_label = g_code_pos
        mut r = patch_bcond(skip_minus, write_label - skip_minus)
        let done_branch: i64 = 0
        mut done_branch = g_code_pos
        mut r = x86_jmp(0)
        let zero_label: i64 = 0
        mut zero_label = g_code_pos
        mut r = patch_bcond(zero_pos, zero_label - zero_pos)
        mut r = x86_mov_imm(2, 48)
        mut r = x86_sub_imm(6, 1)
        mut r = x86_store8_reg(2, 6, 0)
        let done_label: i64 = 0
        mut done_label = g_code_pos
        mut r = patch_b(done_branch, done_label - done_branch)
        // Length = end of the digits (rsp+31, where the NUL sits) minus the
        // first digit.  This was rsp+32, so the NUL was written out as well.
        mut r = x86_mov_reg(2, 4)
        mut r = x86_add_imm(2, 31)
        mut r = x86_sub_reg(2, 6)
        mut r = x86_mov_imm(0, TSC_WRITE)
        mut r = x86_mov_imm(7, 1)
        mut r = x86_syscall()
        if is_println == 1 {
            mut r = x86_sub_imm(4, 16)
            mut r = x86_mov_imm(0, 10)
            mut r = x86_store8_reg(0, 4, 0)
            mut r = x86_mov_imm(0, TSC_WRITE)
            mut r = x86_mov_imm(7, 1)
            mut r = x86_mov_reg(6, 4)
            mut r = x86_mov_imm(2, 1)
            mut r = x86_syscall()
            mut r = x86_add_imm(4, 16)
        }
        mut r = x86_add_imm(4, 32)
    } else {
        mut r = emit32(0xF84107E0)
        mut r = emit32(0xD10083FF)
        mut r = emit32(0x91007BE1)
        mut r = emit32(0x39007BFF)
        mut r = gen_cmp(0, 31)
        let zero_pos2: i64 = 0
        mut zero_pos2 = g_code_pos
        mut r = gen_bcond(0, 0)
        mut r = gen_movz(2, 0)
        mut r = gen_cmp(0, 31)
        let neg_pos2: i64 = 0
        mut neg_pos2 = g_code_pos
        mut r = gen_bcond(10, 0)
        mut r = emit32(0xCB0003E0)
        mut r = gen_movz(2, 1)
        let pos_label2: i64 = 0
        mut pos_label2 = g_code_pos
        mut r = patch_bcond(neg_pos2, pos_label2 - neg_pos2)
        let loop_pos2: i64 = 0
        mut loop_pos2 = g_code_pos
        mut r = gen_movz(3, 10)
        mut r = emit32(0x9AC30804)
        mut r = emit32(0x9B038085)
        mut r = gen_add_imm(5, 5, 48)
        mut r = gen_sub_imm(1, 1, 1)
        mut r = emit32(0x39000025)
        mut r = gen_mov(0, 4)
        mut r = gen_cmp(0, 31)
        let cbnz_pos2: i64 = 0
        mut cbnz_pos2 = g_code_pos
        mut r = gen_bcond(1, 0)
        mut r = patch_bcond(cbnz_pos2, loop_pos2 - cbnz_pos2)
        mut r = gen_cmp(2, 31)
        let skip_minus2: i64 = 0
        mut skip_minus2 = g_code_pos
        mut r = gen_bcond(0, 0)
        mut r = gen_sub_imm(1, 1, 1)
        mut r = gen_movz(5, 45)
        mut r = emit32(0x39000025)
        let write_label2: i64 = 0
        mut write_label2 = g_code_pos
        mut r = patch_bcond(skip_minus2, write_label2 - skip_minus2)
        let done_branch2: i64 = 0
        mut done_branch2 = g_code_pos
        mut r = gen_b(0)
        let zero_label2: i64 = 0
        mut zero_label2 = g_code_pos
        mut r = patch_bcond(zero_pos2, zero_label2 - zero_pos2)
        mut r = gen_movz(5, 48)
        mut r = emit32(0x390077E5)
        mut r = emit32(0x910077E1)
        let done_label2: i64 = 0
        mut done_label2 = g_code_pos
        mut r = patch_b(done_branch2, done_label2 - done_branch2)
        // add x3, sp, #30 ; sub x2, x3, x1: the digits end at sp+30, where
        // the NUL sits.  This was sp+32 (0x910083E3), so the NUL and one
        // more byte of the buffer were written out after the digits.
        mut r = emit32(0x91007BE3)
        mut r = emit32(0xCB010062)
        mut r = gen_mov(4, 1)
        mut r = gen_mov(5, 2)
        mut r = gen_movz(0, 1)
        mut r = gen_mov(1, 4)
        mut r = gen_mov(2, 5)
        mut r = gen_movz(16, TSC_WRITE)
        if g_target_os == 0 {
            mut r = emit32(0xD4001001)
        } else {
            mut r = gen_mov(8, 16)
            mut r = emit32(0xD4000001)
        }
        if is_println == 1 {
            mut r = emit32(0xD10043FF)
            mut r = gen_movz(0, 10)
            mut r = gen_strb_reg(0, 31, 31)
            mut r = gen_movz(0, 1)
            mut r = emit32(0x910003E1)
            mut r = gen_movz(2, 1)
            mut r = gen_movz(16, TSC_WRITE)
            if g_target_os == 0 {
                mut r = emit32(0xD4001001)
            } else {
                mut r = gen_mov(8, 16)
                mut r = emit32(0xD4000001)
            }
            mut r = emit32(0x910043FF)
        }
        mut r = emit32(0x910083FF)
    }
    mut r = 0
}

fn gen_print_builtin(arg_count: i64) (r: i64)
{
    let is_println: i64 = 0
    mut is_println = 0
    if __byte_load(g_call_name, 5) == 108 { mut is_println = 1 }
    if g_target_isa == 1 {
        mut r = x86_pop_reg(0)
        mut r = x86_mov_reg(6, 0)
        mut r = x86_mov_imm(2, 0)
        let loop_pos: i64 = 0
        mut loop_pos = g_code_pos
        mut r = x86_load8_reg(1, 6, 0)
        mut r = x86_or_reg(1, 1)
        let skip_pos: i64 = 0
        mut skip_pos = g_code_pos
        mut r = x86_jcc(4, 0)
        mut r = x86_add_imm(6, 1)
        mut r = x86_add_imm(2, 1)
        mut r = gen_b(loop_pos - g_code_pos)
        mut r = patch_bcond(skip_pos, g_code_pos - skip_pos)
        mut r = x86_sub_reg(6, 2)
        mut r = x86_mov_imm(0, TSC_WRITE)
        mut r = x86_mov_imm(7, 1)
        mut r = x86_syscall()
        if is_println == 1 {
            mut r = x86_sub_imm(4, 16)
            mut r = x86_mov_imm(0, 10)
            mut r = x86_store8_reg(0, 4, 0)
            mut r = x86_mov_imm(0, TSC_WRITE)
            mut r = x86_mov_imm(7, 1)
            mut r = x86_mov_reg(6, 4)
            mut r = x86_mov_imm(2, 1)
            mut r = x86_syscall()
            mut r = x86_add_imm(4, 16)
        }
    } else {
        mut r = emit32(0xF84107E0)
        mut r = gen_movz(1, 0)
        let loop_pos2: i64 = 0
        mut loop_pos2 = g_code_pos
        mut r = gen_ldrb_reg(2, 0, 1)
        mut r = gen_cmp(2, 31)
        let skip_pos2: i64 = 0
        mut skip_pos2 = g_code_pos
        mut r = gen_bcond(0, 0)
        mut r = gen_add_imm(1, 1, 1)
        mut r = gen_b(loop_pos2 - g_code_pos)
        mut r = patch_bcond(skip_pos2, g_code_pos - skip_pos2)
        mut r = gen_mov(3, 0)
        mut r = gen_mov(4, 1)
        mut r = gen_movz(0, 1)
        mut r = gen_mov(1, 3)
        mut r = gen_mov(2, 4)
        mut r = gen_movz(16, TSC_WRITE)
        if g_target_os == 0 {
            mut r = emit32(0xD4001001)
        } else {
            mut r = gen_mov(8, 16)
            mut r = emit32(0xD4000001)
        }
        if is_println == 1 {
            mut r = emit32(0xD10043FF)
            mut r = gen_movz(0, 10)
            mut r = gen_strb_reg(0, 31, 31)
            mut r = gen_movz(0, 1)
            mut r = emit32(0x910003E1)
            mut r = gen_movz(2, 1)
            mut r = gen_movz(16, TSC_WRITE)
            if g_target_os == 0 {
                mut r = emit32(0xD4001001)
            } else {
                mut r = gen_mov(8, 16)
                mut r = emit32(0xD4000001)
            }
            mut r = emit32(0x910043FF)
        }
    }
    mut r = 0
}

// __malloc(size): allocate memory via mmap syscall.
// Pops size to X0, then sets up mmap args:
//   X0=0 (addr), X1=size (copied from X0), X2=3 (PROT_RW),
//   X3=4098 (MAP_PRIVATE|MAP_ANON), X4=-1 (fd), X5=0 (offset).
// The gen_mov(1, 0) is critical: mmap expects size in X1, but we
// popped it into X0, so we must copy X0->X1 before zeroing X0.
// Syscall: X16=197 (macOS) or X8=222 (Linux).
fn gen_malloc_builtin(arg_count: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = gen_pop_x0()
        mut r = gen_caller_save()
        mut r = x86_load_reg(7, 4, 16)
        mut r = x86_mov_reg(6, 7)
        mut r = x86_mov_imm(7, 0)
        mut r = x86_mov_imm(2, 3)
        mut r = x86_mov_imm(10, T_MAP_FLAGS)
        mut r = x86_mov_imm(8, 0 - 1)
        mut r = x86_mov_imm(9, 0)
        mut r = x86_mov_imm(0, TSC_MMAP)
        mut r = x86_syscall()
        mut r = gen_call_finish()
    } else {
        mut r = gen_pop_x0()
        mut r = gen_mov(1, 0)
        mut r = gen_movz(0, 0)
        mut r = gen_movz(2, 3)
        mut r = gen_movz(3, T_MAP_FLAGS)
        mut r = emit32(0x92800004)
        mut r = gen_movz(5, 0)
        if g_target_os == 0 {
            mut r = gen_movz(16, TSC_MMAP)
            mut r = emit32(0xD4001001)
        } else {
            mut r = gen_movz(8, TSC_MMAP)
            mut r = emit32(0xD4000001)
        }
    }
}

fn gen_coro_create_builtin(arg_count: i64) (r: i64)
{
    if g_target_isa == 1 {
        let n_args: i64 = 0
        mut n_args = arg_count - 1
        if n_args > 4 {
            mut r = gen_pop_x5()
            mut r = x86_store_reg(x86_reg(5), x86_reg(29), 0 - 232)
        }
        if n_args > 3 {
            mut r = gen_pop_x4()
            mut r = x86_store_reg(x86_reg(4), x86_reg(29), 0 - 224)
        }
        if n_args > 2 {
            mut r = gen_pop_x3()
            mut r = x86_store_reg(x86_reg(3), x86_reg(29), 0 - 216)
        }
        if n_args > 1 {
            mut r = gen_pop_x2()
            mut r = x86_store_reg(x86_reg(2), x86_reg(29), 0 - 208)
        }
        if n_args > 0 {
            mut r = gen_pop_x1()
            mut r = x86_store_reg(x86_reg(1), x86_reg(29), 0 - 200)
        }
        mut r = gen_pop_x0()
        mut r = x86_mov_reg(x86_reg(19), x86_reg(0))
        mut r = x86_mov_imm(x86_reg(0), 0)
        mut r = x86_mov_imm(x86_reg(4), 131072)
        mut r = x86_mov_imm(x86_reg(2), 3)
        mut r = x86_mov_imm(x86_reg(8), 0 - 1)
        mut r = x86_mov_imm(x86_reg(9), 0)
        if g_target_os == 0 {
            mut r = x86_mov_imm(x86_reg(2), 3)
            mut r = x86_mov_imm(x86_reg(10), T_MAP_FLAGS)
            mut r = x86_mov_imm(x86_reg(0), 0x20000C5)
        } else {
            mut r = x86_mov_imm(x86_reg(2), 3)
            mut r = x86_mov_imm(x86_reg(10), 34)
            mut r = x86_mov_imm(x86_reg(0), 9)
        }
        mut r = x86_syscall()
        mut r = x86_mov_imm(x86_reg(1), 130816)
        mut r = x86_add_reg(x86_reg(1), x86_reg(0))
        mut r = x86_store_reg(x86_reg(1), x86_reg(0), 0)
        mut r = x86_store_reg(x86_reg(19), x86_reg(0), 8)
        mut r = x86_mov_imm(x86_reg(1), 0)
        mut r = x86_store_reg(x86_reg(1), x86_reg(0), 32)
        if n_args > 0 {
            mut r = x86_load_reg(x86_reg(1), x86_reg(29), 0 - 200)
            mut r = x86_store_reg(x86_reg(1), x86_reg(0), 64)
        }
        if n_args > 1 {
            mut r = x86_load_reg(x86_reg(1), x86_reg(29), 0 - 208)
            mut r = x86_store_reg(x86_reg(1), x86_reg(0), 72)
        }
        if n_args > 2 {
            mut r = x86_load_reg(x86_reg(1), x86_reg(29), 0 - 216)
            mut r = x86_store_reg(x86_reg(1), x86_reg(0), 80)
        }
        if n_args > 3 {
            mut r = x86_load_reg(x86_reg(1), x86_reg(29), 0 - 224)
            mut r = x86_store_reg(x86_reg(1), x86_reg(0), 88)
        }
        if n_args > 4 {
            mut r = x86_load_reg(x86_reg(1), x86_reg(29), 0 - 232)
            mut r = x86_store_reg(x86_reg(1), x86_reg(0), 96)
        }
    } else {
        let n_args: i64 = 0
        let ai: i64 = 0
        let pop_pos: i64 = 0
        mut n_args = arg_count - 1
        if n_args > 4 {
            mut r = gen_pop_x5()
            mut r = gen_stur(5, 29, 0 - 232)
        }
        if n_args > 3 {
            mut r = gen_pop_x4()
            mut r = gen_stur(4, 29, 0 - 224)
        }
        if n_args > 2 {
            mut r = gen_pop_x3()
            mut r = gen_stur(3, 29, 0 - 216)
        }
        if n_args > 1 {
            mut r = gen_pop_x2()
            mut r = gen_stur(2, 29, 0 - 208)
        }
        if n_args > 0 {
            mut r = gen_pop_x1()
            mut r = gen_stur(1, 29, 0 - 200)
        }
        mut r = gen_pop_x0()
        mut r = gen_mov(19, 0)
        mut r = gen_movz(0, 0)
        mut r = gen_movz(1, 131072 & 65535)
        if (131072 >> 16) != 0 {
            mut r = gen_movk(1, (131072 >> 16) & 65535, 16)
        }
        mut r = gen_movz(2, 3)
        mut r = gen_movz(3, T_MAP_FLAGS)
        mut r = emit32(0x92800004)
        mut r = gen_movz(5, 0)
        mut r = gen_movz(16, TSC_MMAP)
        mut r = emit32(0xD4001001)
        mut r = gen_movz(1, 130816 & 65535)
        if (130816 >> 16) != 0 {
            mut r = gen_movk(1, (130816 >> 16) & 65535, 16)
        }
        mut r = gen_add(1, 0, 1)
        mut r = gen_stur(1, 0, 0)
        mut r = gen_stur(19, 0, 8)
        mut r = gen_movz(1, 0)
        mut r = gen_stur(1, 0, 32)
        if n_args > 0 {
            mut r = gen_ldur(1, 29, 0 - 200)
            mut r = gen_stur(1, 0, 64)
        }
        if n_args > 1 {
            mut r = gen_ldur(1, 29, 0 - 208)
            mut r = gen_stur(1, 0, 72)
        }
        if n_args > 2 {
            mut r = gen_ldur(1, 29, 0 - 216)
            mut r = gen_stur(1, 0, 80)
        }
        if n_args > 3 {
            mut r = gen_ldur(1, 29, 0 - 224)
            mut r = gen_stur(1, 0, 88)
        }
        if n_args > 4 {
            mut r = gen_ldur(1, 29, 0 - 232)
            mut r = gen_stur(1, 0, 96)
        }
    }
    mut r = 0
}

fn gen_coro_resume_builtin(arg_count: i64) (r: i64)
{
    if g_target_isa == 1 {
        let ret_pos: i64 = 0
        mut r = gen_pop_x0()
        mut r = x86_mov_reg(x86_reg(20), x86_reg(0))
        mut r = x86_store_reg(x86_reg(29), x86_reg(20), 56)
        mut r = x86_mov_reg(x86_reg(2), x86_reg(31))
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 16)
        mut ret_pos = g_code_pos
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x15)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 24)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 0)
        mut r = x86_mov_reg(x86_reg(31), x86_reg(2))
        mut r = x86_load_reg(x86_reg(29), x86_reg(20), 48)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 8)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xE2)
        let off: i64 = 0
        mut off = g_code_pos - (ret_pos + 7)
        mut r = __byte_store(g_code, ret_pos + 3, off & 255)
        mut r = __byte_store(g_code, ret_pos + 4, (off >> 8) & 255)
        mut r = __byte_store(g_code, ret_pos + 5, (off >> 16) & 255)
        mut r = __byte_store(g_code, ret_pos + 6, (off >> 24) & 255)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
    } else {
        let ret_pos: i64 = 0
        mut r = gen_pop_x0()
        mut r = gen_mov(20, 0)
        mut r = gen_stur(29, 20, 56)
        mut r = gen_mov_sp(2, 31)
        mut r = gen_stur(2, 20, 16)
        mut ret_pos = g_code_pos
        mut r = emit32(0x10000002)
        mut r = gen_stur(2, 20, 24)
        mut r = gen_ldur(2, 20, 0)
        mut r = gen_mov_sp(31, 2)
        mut r = gen_ldur(29, 20, 48)
        mut r = gen_ldur(2, 20, 8)
        mut r = emit32(0xD61F0040)
        let off: i64 = 0
        mut off = g_code_pos - ret_pos
        mut r = emit32_at(ret_pos, 0x10000002 | ((off & 3) << 29) | (((off >> 2) & 524287) << 5))
        mut r = gen_ldur(0, 20, 40)
    }
    mut r = 0
}

fn gen_coro_done_builtin(arg_count: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = gen_pop_x0()
        mut r = x86_load_reg(x86_reg(0), x86_reg(0), 32)
    } else {
        mut r = gen_pop_x0()
        mut r = gen_ldur(0, 0, 32)
    }
    mut r = 0
}

fn gen_alloca_builtin(arg_count: i64) (r: i64)
{
    if g_target_isa == 1 {
        mut r = gen_pop_x0()
        mut r = x86_add_imm(x86_reg(0), 15)
        mut r = x86_mov_imm(11, 0 - 16)
        mut r = x86_and_reg(x86_reg(0), 11)
        mut r = x86_sub_reg(4, x86_reg(0))
        mut r = x86_mov_reg(x86_reg(0), 4)
    } else {
        // add x0, x0, #15; movn x1, #15 (x1 = -16); and x0, x0, x1;
        // sub sp, sp, x0; mov x0, sp.
        // Two words were wrong before and hid each other: the mask was
        // movn x1, #0 (-1, no rounding), and the subtraction was the
        // shifted-register form 0xCB0003FF, in which register 31 is XZR
        // and not SP, so it did nothing.  Every __alloca returned the
        // bottom of the frame and two of them shared their bytes.
        mut r = gen_pop_x0()
        mut r = gen_add_imm(0, 0, 15)
        mut r = emit32(0x928001E1)
        mut r = emit32(0x8A010000)
        mut r = emit32(0xCB2063FF)
        mut r = emit32(0x910003E0)
    }
}

// __str_len(s): compute string length by scanning for null byte.
// Pops string ptr to X0, then runs a tight loop:
//   X1 = 0 (counter)
//   loop: LDRB W2, [X0]  ; load current byte
//         CBZ W2, done   ; if 0, string ends
//         ADD X0, X0, #1 ; advance pointer
//         ADD X1, X1, #1 ; increment counter
//         B loop
//   done: MOV X0, X1     ; return length
fn gen_str_len_builtin() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_pop_reg(0)
        mut r = x86_mov_imm(1, 0)
        let loop_pos: i64 = 0
        mut loop_pos = g_code_pos
        mut r = x86_load8_reg(2, 0, 0)
        mut r = x86_cmp_reg(2, 2)
        let skip_pos: i64 = 0
        mut skip_pos = g_code_pos
        mut r = x86_jcc(4, 0)
        mut r = x86_add_imm(x86_reg(0), 1)
        mut r = x86_add_imm(1, 1)
mut r = gen_b(loop_pos - g_code_pos)
        mut r = patch_bcond(skip_pos, g_code_pos - skip_pos)
        mut r = x86_mov_reg(0, 1)
    } else {
        mut r = emit32(0xF84107E0)
        mut r = gen_movz(1, 0)
        let loop_pos2: i64 = 0
        mut loop_pos2 = g_code_pos
        mut r = emit32(0x38400002)
        mut r = emit32(0x34000082)
        mut r = gen_add_imm(0, 0, 1)
        mut r = gen_add_imm(1, 1, 1)
        mut r = gen_b(loop_pos2 - g_code_pos)
        mut r = gen_mov(0, 1)
    }
    mut r = 0
}

// __print_str(s): write string pointed to by s to stdout.
// Exactly replicates gen_print_builtin's aarch64 path (which works).
fn gen_print_str_builtin() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(0)
        mut r = x86_mov_reg(6, 0)
        mut r = x86_mov_imm(2, 0)
        let ps_pos: i64 = 0
        mut ps_pos = g_code_pos
        mut r = x86_load8_reg(1, 6, 0)
        mut r = x86_or_reg(1, 1)
        let ps_skip: i64 = 0
        mut ps_skip = g_code_pos
        mut r = x86_jcc(4, 0)
        mut r = x86_add_imm(6, 1)
        mut r = x86_add_imm(2, 1)
        mut r = gen_b(ps_pos - g_code_pos)
        mut r = patch_bcond(ps_skip, g_code_pos - ps_skip)
        mut r = x86_sub_reg(6, 2)
        mut r = x86_mov_imm(0, TSC_WRITE)
        mut r = x86_mov_imm(7, 1)
        mut r = x86_syscall()
    } else {
        mut r = emit32(0xF84107E0)
        mut r = gen_movz(1, 0)
        let ps2_pos: i64 = 0
        mut ps2_pos = g_code_pos
        mut r = gen_ldrb_reg(2, 0, 1)
        mut r = gen_cmp(2, 31)
        let ps2_skip: i64 = 0
        mut ps2_skip = g_code_pos
        mut r = gen_bcond(0, 0)
        mut r = gen_add_imm(1, 1, 1)
        mut r = gen_b(ps2_pos - g_code_pos)
        mut r = patch_bcond(ps2_skip, g_code_pos - ps2_skip)
        mut r = gen_mov(3, 0)
        mut r = gen_mov(4, 1)
        mut r = gen_movz(0, 1)
        mut r = gen_mov(1, 3)
        mut r = gen_mov(2, 4)
        mut r = gen_movz(16, TSC_WRITE)
        if g_target_os == 0 {
            mut r = emit32(0xD4001001)
        } else {
            mut r = gen_mov(8, 16)
            mut r = emit32(0xD4000001)
        }
    }
    mut r = 0
}

// __print_str_ln(s): write string + newline to stdout
fn gen_print_str_ln_builtin() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(0)
        mut r = x86_mov_reg(6, 0)
        mut r = x86_mov_imm(2, 0)
        let ps_ln_pos: i64 = 0
        mut ps_ln_pos = g_code_pos
        mut r = x86_load8_reg(1, 6, 0)
        mut r = x86_or_reg(1, 1)
        let ps_ln_skip: i64 = 0
        mut ps_ln_skip = g_code_pos
        mut r = x86_jcc(4, 0)
        mut r = x86_add_imm(6, 1)
        mut r = x86_add_imm(2, 1)
        mut r = gen_b(ps_ln_pos - g_code_pos)
        mut r = patch_bcond(ps_ln_skip, g_code_pos - ps_ln_skip)
        mut r = x86_sub_reg(6, 2)
        mut r = x86_mov_imm(0, TSC_WRITE)
        mut r = x86_mov_imm(7, 1)
        mut r = x86_syscall()
        mut r = x86_sub_imm(4, 16)
        mut r = x86_mov_imm(0, 10)
        mut r = x86_store8_reg(0, 4, 0)
        mut r = x86_mov_imm(0, TSC_WRITE)
        mut r = x86_mov_imm(7, 1)
        mut r = x86_mov_reg(6, 4)
        mut r = x86_mov_imm(2, 1)
        mut r = x86_syscall()
        mut r = x86_add_imm(4, 16)
    } else {
        mut r = emit32(0xF84107E0)
        mut r = gen_movz(1, 0)
        let ps_ln2_pos: i64 = 0
        mut ps_ln2_pos = g_code_pos
        mut r = gen_ldrb_reg(2, 0, 1)
        mut r = gen_cmp(2, 31)
        let ps_ln2_skip: i64 = 0
        mut ps_ln2_skip = g_code_pos
        mut r = gen_bcond(0, 0)
        mut r = gen_add_imm(1, 1, 1)
        mut r = gen_b(ps_ln2_pos - g_code_pos)
        mut r = patch_bcond(ps_ln2_skip, g_code_pos - ps_ln2_skip)
        mut r = gen_mov(3, 0)
        mut r = gen_mov(4, 1)
        mut r = gen_movz(0, 1)
        mut r = gen_mov(1, 3)
        mut r = gen_mov(2, 4)
        mut r = gen_movz(16, TSC_WRITE)
        if g_target_os == 0 {
            mut r = emit32(0xD4001001)
        } else {
            mut r = gen_mov(8, 16)
            mut r = emit32(0xD4000001)
        }
        mut r = emit32(0xD10043FF)
        mut r = gen_movz(0, 10)
        mut r = gen_strb_reg(0, 31, 31)
        mut r = gen_movz(0, 1)
        mut r = emit32(0x910003E1)
        mut r = gen_movz(2, 1)
        mut r = gen_movz(16, TSC_WRITE)
        if g_target_os == 0 {
            mut r = emit32(0xD4001001)
        } else {
            mut r = gen_mov(8, 16)
            mut r = emit32(0xD4000001)
        }
        mut r = emit32(0x910043FF)
    }
    mut r = 0
}

// __str_cat(s1, s2): concatenate two strings.
// Allocates a 4096-byte buffer via mmap, copies s1 then s2, null-terminates.
fn gen_str_cat_builtin() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E1)
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E0)
    mut r = gen_caller_save()
    mut r = gen_ldr(0, 31, 2)
    mut r = gen_ldr(1, 31, 3)
    // Save s1 to X19, s2 to X20
    mut r = gen_mov(19, 0)
    mut r = gen_mov(20, 1)
    // mmap 4096 bytes
    mut r = gen_movz(1, 4096)
    mut r = gen_movz(0, 0)
    mut r = gen_movz(2, 3)
    mut r = gen_movz(3, T_MAP_FLAGS)
    mut r = emit32(0x92800004)
    mut r = gen_movz(5, 0)
    if g_target_os == 0 {
        mut r = gen_movz(16, TSC_MMAP)
        mut r = emit32(0xD4001001)
    } else {
        mut r = gen_movz(8, TSC_MMAP)
        mut r = emit32(0xD4000001)
    }
    // X0 = new buffer. Save to X21.
    mut r = gen_mov(21, 0)
    // Copy s1: X0=dst base, X1=offset, load from [X19 + X1], store to [X0 + X1]
    mut r = gen_mov(0, 21)
    mut r = gen_movz(1, 0)
    let c1_pos: i64 = 0
    mut c1_pos = g_code_pos
    mut r = gen_ldrb_reg(2, 19, 1)
    mut r = gen_movz(3, 0)
    mut r = gen_cmp(2, 3)
    let c1_done: i64 = 0
    mut c1_done = g_code_pos
    mut r = gen_bcond(0, 0)
    mut r = gen_strb_reg(2, 0, 1)
    mut r = gen_add_imm(1, 1, 1)
    mut r = gen_b(c1_pos - g_code_pos)
    mut r = patch_bcond(c1_done, g_code_pos - c1_done)
    // Copy s2: X0=dst base (same), X1=offset (continuing), load from [X20 + X1-X1s1]
    // Actually, need separate offset for s2. Use X1 as s2 offset from 0.
    // But X1 currently = len(s1). Use X4 as s2 source offset.
    mut r = gen_movz(4, 0)
    let c2_pos: i64 = 0
    mut c2_pos = g_code_pos
    mut r = gen_ldrb_reg(2, 20, 4)
    mut r = gen_movz(3, 0)
    mut r = gen_cmp(2, 3)
    let c2_done: i64 = 0
    mut c2_done = g_code_pos
    mut r = gen_bcond(0, 0)
    mut r = gen_strb_reg(2, 0, 1)
    mut r = gen_add_imm(1, 1, 1)
    mut r = gen_add_imm(4, 4, 1)
    mut r = gen_b(c2_pos - g_code_pos)
    mut r = patch_bcond(c2_done, g_code_pos - c2_done)
    // Null-terminate: X1 = total length, store 0 at [X0 + X1]
    mut r = gen_movz(2, 0)
    mut r = gen_strb_reg(2, 0, 1)
    // Return new buffer
    mut r = gen_mov(0, 21)
    mut r = gen_save_retval()
    mut r = gen_caller_restore()
    mut r = gen_load_retval()
    mut r = gen_add_sp()
    mut r = 0
}

// __str_cmp(s1, s2): compare two strings. Returns 0=equal, 1=s1>s2, -1=s1<s2.
fn gen_str_cmp_builtin() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E1)
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E0)
    mut r = gen_caller_save()
    mut r = gen_ldr(0, 31, 2)
    mut r = gen_ldr(1, 31, 3)
    mut r = gen_movz(4, 0)
    let cmp_pos: i64 = 0
    mut cmp_pos = g_code_pos
    mut r = gen_ldrb_reg(3, 0, 4)
    mut r = gen_ldrb_reg(5, 1, 4)
    mut r = gen_cmp(3, 5)
    let ne_pos: i64 = 0
    mut ne_pos = g_code_pos
    mut r = gen_bcond(1, 0)
    mut r = gen_movz(6, 0)
    mut r = gen_cmp(3, 6)
    let eq_pos: i64 = 0
    mut eq_pos = g_code_pos
    mut r = gen_bcond(0, 0)
    mut r = gen_add_imm(4, 4, 1)
    mut r = gen_b(cmp_pos - g_code_pos)
    mut r = patch_bcond(eq_pos, g_code_pos - eq_pos)
    mut r = gen_movz(0, 0)
    let done1: i64 = 0
    mut done1 = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(ne_pos, g_code_pos - ne_pos)
    mut r = gen_movz(0, 1)
    let gt_pos: i64 = 0
    mut gt_pos = g_code_pos
    mut r = gen_bcond(10, 0)
    mut r = emit32(0x92800000)
    mut r = patch_bcond(gt_pos, g_code_pos - gt_pos)
    mut r = patch_b(done1, g_code_pos - done1)
    mut r = gen_save_retval()
    mut r = gen_caller_restore()
    mut r = gen_load_retval()
    mut r = gen_add_sp()
    mut r = 0
}

// __str_at(s, i): return byte value at index i in string s.
fn gen_str_at_builtin() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E1)
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E0)
    mut r = gen_ldrb_reg(0, 0, 1)
    mut r = 0
}

// __str_fmt_int(n): convert integer to decimal string.
// Pops n, mmap's a 32-byte buffer, converts n to decimal string,
// null-terminates, returns pointer to the first digit.
fn gen_str_fmt_int_builtin() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    mut r = emit32(0xF84107E0)
    // Save n to X19
    mut r = gen_mov(19, 0)
    // mmap a 32-byte buffer
    mut r = gen_movz(1, 32)
    mut r = gen_movz(0, 0)
    mut r = gen_movz(2, 3)
    mut r = gen_movz(3, T_MAP_FLAGS)
    mut r = emit32(0x92800004)
    mut r = gen_movz(5, 0)
    if g_target_os == 0 {
        mut r = gen_movz(16, TSC_MMAP)
        mut r = emit32(0xD4001001)
    } else {
        mut r = gen_movz(8, TSC_MMAP)
        mut r = emit32(0xD4000001)
    }
    // X0 = buffer ptr. Save to X20.
    mut r = gen_mov(20, 0)
    // X1 = write pos = buf + 30 (last digit position)
    mut r = gen_add_imm(1, 0, 30)
    // X2 = negative flag = 0
    mut r = gen_movz(2, 0)
    // Check if n == 0
    mut r = gen_mov(0, 19)
    mut r = gen_movz(3, 0)
    mut r = gen_cmp(0, 3)
    let fi_zero: i64 = 0
    mut fi_zero = g_code_pos
    mut r = gen_bcond(0, 0)
    // Check if n < 0
    mut r = gen_mov(0, 19)
    mut r = gen_movz(3, 0)
    mut r = gen_cmp(0, 3)
    let fi_neg: i64 = 0
    mut fi_neg = g_code_pos
    mut r = gen_bcond(10, 0)
    // Negate n: X0 = 0 - X0
    mut r = emit32(0xCB0003E0)
    mut r = gen_movz(2, 1)
    let fi_pos: i64 = 0
    mut fi_pos = g_code_pos
    mut r = patch_bcond(fi_neg, g_code_pos - fi_neg)
    // Digit loop: X0 = n, divide by 10
    let fi_loop: i64 = 0
    mut fi_loop = g_code_pos
    mut r = gen_movz(3, 10)
    mut r = emit32(0x9AC30804)
    mut r = emit32(0x9B038085)
    mut r = gen_add_imm(5, 5, 48)
    mut r = gen_sub_imm(1, 1, 1)
    mut r = gen_strb_reg(5, 1, 31)
    mut r = gen_mov(0, 4)
    mut r = gen_movz(3, 0)
    mut r = gen_cmp(0, 3)
    mut r = gen_bcond(1, fi_loop - g_code_pos)
    // Check negative flag
    mut r = gen_movz(3, 0)
    mut r = gen_cmp(2, 3)
    let fi_skip: i64 = 0
    mut fi_skip = g_code_pos
    mut r = gen_bcond(0, 0)
    // Add minus sign
    mut r = gen_sub_imm(1, 1, 1)
    mut r = gen_movz(5, 45)
    mut r = gen_strb_reg(5, 1, 31)
    let fi_w: i64 = 0
    mut fi_w = g_code_pos
    mut r = patch_bcond(fi_skip, g_code_pos - fi_skip)
    // Jump to done
    let fi_dbr: i64 = 0
    mut fi_dbr = g_code_pos
    mut r = gen_b(0)
    // Zero case: store '0' at buf+30
    mut r = patch_bcond(fi_zero, g_code_pos - fi_zero)
    mut r = gen_movz(5, 48)
    mut r = gen_add_imm(1, 20, 30)
    mut r = gen_strb_reg(5, 1, 31)
    // Done: null-terminate at buf+31, return X1 (first digit)
    let fi_done: i64 = 0
    mut fi_done = g_code_pos
    mut r = patch_b(fi_dbr, g_code_pos - fi_dbr)
    mut r = gen_add_imm(0, 20, 31)
    mut r = gen_movz(5, 0)
    mut r = gen_strb_reg(5, 0, 31)
    mut r = gen_mov(0, 1)
    mut r = 0
}

// Generate code for __socket_* builtins.
// Each socket builtin pushes the SC_* syscall number (and extra NULL args
// for sendto/recvfrom on Linux/FreeBSD), then calls gen_syscall_builtin.
// Global indices: SC_SOCKET=83, SC_BIND=84, SC_LISTEN=85, SC_ACCEPT=86,
// SC_CONNECT=87, SC_SEND=88, SC_RECV=89, SC_SETSOCKOPT=90, SC_GETSOCKOPT=91
// Helper: emit a socket syscall with the syscall number as an immediate.
// Pops user args from stack into X0-X5, loads syscall_num into X6,
// then calls gen_caller_save/gen_caller_restore (same as gen_syscall_builtin
// but without popping the syscall number from the stack).
fn gen_socket_syscall(sc_macos: i64, sc_linux_aarch64: i64, sc_linux_x86: i64, sc_freebsd: i64, arg_count: i64) (r: i64)
{
    let sc: i64 = 0
    let n: i64 = 0
    mut sc = sc_macos
    if g_target_os == 1 {
        if g_target_isa == 1 {
            mut sc = sc_linux_x86
        } else {
            mut sc = sc_linux_aarch64
        }
    } else {
        if g_target_os == 2 {
            mut sc = sc_freebsd
        }
    }
    // Pop user args to registers (same order as gen_syscall_builtin, but without the syscall number)
    mut n = arg_count
    if g_target_isa == 1 {
        if n > 5 { mut r = x86_pop_reg(x86_reg(5)); mut n = n - 1 }
        if n > 4 { mut r = x86_pop_reg(x86_reg(4)); mut n = n - 1 }
        if n > 3 { mut r = x86_pop_reg(x86_reg(3)); mut n = n - 1 }
        if n > 2 { mut r = x86_pop_reg(x86_reg(2)); mut n = n - 1 }
        if n > 1 { mut r = x86_pop_reg(x86_reg(1)); mut n = n - 1 }
        if n > 0 { mut r = x86_pop_reg(x86_reg(0)); mut n = n - 1 }
        mut r = gen_caller_save()
        if arg_count > 0 { mut r = x86_load_reg(7, 4, 16) }
        if arg_count > 1 { mut r = x86_load_reg(6, 4, 24) }
        if arg_count > 2 { mut r = x86_load_reg(2, 4, 32) }
        if arg_count > 3 { mut r = x86_load_reg(10, 4, 40) }
        if arg_count > 4 { mut r = x86_load_reg(8, 4, 48) }
        if arg_count > 5 { mut r = x86_load_reg(9, 4, 56) }
        // Load syscall number into RAX
        mut r = x86_mov_imm(0, sc)
        mut r = x86_syscall()
    } else {
        if n > 5 { mut r = emit32(0xF84107E5); mut n = n - 1 }
        if n > 4 { mut r = emit32(0xF84107E4); mut n = n - 1 }
        if n > 3 { mut r = emit32(0xF84107E3); mut n = n - 1 }
        if n > 2 { mut r = emit32(0xF84107E2); mut n = n - 1 }
        if n > 1 { mut r = emit32(0xF84107E1); mut n = n - 1 }
        if n > 0 { mut r = emit32(0xF84107E0); mut n = n - 1 }
        mut r = gen_caller_save()
        if arg_count > 0 { mut r = gen_ldr(0, 31, 2) }
        if arg_count > 1 { mut r = gen_ldr(1, 31, 3) }
        if arg_count > 2 { mut r = gen_ldr(2, 31, 4) }
        if arg_count > 3 { mut r = gen_ldr(3, 31, 5) }
        if arg_count > 4 { mut r = gen_ldr(4, 31, 6) }
        if arg_count > 5 { mut r = gen_ldr(5, 31, 7) }
        mut r = gen_movz(6, sc & 65535)
        if (sc >> 16) != 0 {
            mut r = gen_movk(6, (sc >> 16) & 65535, 16)
        }
        if g_target_os == 0 {
            mut r = gen_mov(16, 6)
            mut r = emit32(0xD4001001)
            mut r = gen_macos_syscall_result()
        } else {
            mut r = gen_mov(8, 6)
            mut r = emit32(0xD4000001)
        }
    }
    mut r = gen_call_finish()
    mut r = 0
}

fn gen_socket_builtin(name: i64, arg_count: i64) (r: i64)
{
    let b9: i64 = 0
    mut b9 = __byte_load(name, 9)

    if b9 == 98 {
        // __socket_bind(fd, addr, len): macOS=104, Linux_a64=200, Linux_x86=49, FreeBSD=104
        mut r = gen_socket_syscall(104, 200, 49, 104, arg_count)
    } else {
    if b9 == 108 {
        // __socket_listen(fd, backlog): macOS=106, Linux_a64=201, Linux_x86=50, FreeBSD=106
        mut r = gen_socket_syscall(106, 201, 50, 106, arg_count)
    } else {
    if b9 == 97 {
        // __socket_accept(fd): macOS=30, Linux_a64=202, Linux_x86=43, FreeBSD=30
        // Need to add NULL addr and len args
        mut r = gen_movz(0, 0)
        mut r = gen_push()
        mut r = gen_push()
        mut r = gen_socket_syscall(30, 202, 43, 30, arg_count + 2)
    } else {
    if b9 == 114 {
        // __socket_recv(fd, buf, len, flags) -> recvfrom(fd, buf, len, flags, NULL, NULL)
        // recvfrom: macOS=29, Linux_a64=207, Linux_x86=45, FreeBSD=29.
        // (macOS 25 is geteuid; there is no plain recv syscall.)
        mut r = gen_movz(0, 0)
        mut r = gen_push()
        mut r = gen_push()
        mut r = gen_socket_syscall(29, 207, 45, 29, arg_count + 2)
    } else {
    if b9 == 103 {
        // __socket_getsockopt(fd, level, optname, val, len)
        mut r = gen_socket_syscall(118, 209, 55, 118, arg_count)
    } else {
    if b9 == 99 {
        if __byte_load(name, 10) == 114 {
            // __socket_create(domain, type, protocol)
            mut r = gen_socket_syscall(97, 198, 41, 97, arg_count)
        } else {
            if __byte_load(name, 10) == 108 {
                // __socket_close(fd) -> close(fd): macOS=6, Linux_a64=57, Linux_x86=3, FreeBSD=6
                mut r = gen_socket_syscall(6, 57, 3, 6, arg_count)
            } else {
                // __socket_connect(fd, addr, len)
                mut r = gen_socket_syscall(98, 203, 42, 98, arg_count)
            }
        }
    } else {
    if b9 == 115 {
        if __byte_load(name, 11) == 110 {
            // __socket_send(fd, buf, len, flags) -> sendto(fd, buf, len, flags, NULL, 0)
            // sendto: macOS=133, Linux_a64=206, Linux_x86=44, FreeBSD=133.
            // (macOS 9 is link, Linux x86-64 48 is shutdown, FreeBSD 4 is write.)
            mut r = gen_movz(0, 0)
            mut r = gen_push()
            mut r = gen_push()
            mut r = gen_socket_syscall(133, 206, 44, 133, arg_count + 2)
        } else {
            // __socket_setsockopt(fd, level, optname, val, len)
            mut r = gen_socket_syscall(105, 208, 54, 105, arg_count)
        }
    } } } } } } }
    mut r = 0
}

// __sched_wake(q, coro): wake a sleeping coroutine by clearing its port field.
// This allows the scheduler to resume it on the next scan.
fn gen_sched_wake_builtin(arg_count: i64) (r: i64)
{
    mut r = gen_pop_x0()
    mut r = gen_stur(0, 0, 112)
    mut r = 0
}

// __fcntl_set_nonblock(fd): set O_NONBLOCK via two fcntl syscalls
// 1. Save fd to local var [FP-120]
// 2. flags = fcntl(fd, F_GETFL=3)
// 3. new_flags = flags | O_NONBLOCK
// 4. result = fcntl(fd, F_SETFL=4, new_flags)
fn gen_fcntl_nonblock_builtin(arg_count: i64) (r: i64)
{
    let fcntl_sc: i64 = 0
    let o_nonblock: i64 = 0
    mut fcntl_sc = 92
    // O_NONBLOCK is 4 on macOS and FreeBSD (128 is O_SYNC there), 2048 on Linux.
    mut o_nonblock = 4
    if g_target_os == 0 {
        if g_target_isa == 1 {
            mut fcntl_sc = 8389340
        }
    } else {
        if g_target_os == 1 {
            if g_target_isa == 1 {
                mut fcntl_sc = 72
                mut o_nonblock = 2048
            } else {
                mut fcntl_sc = 25
                mut o_nonblock = 2048
            }
        }
    }
    // Pop fd from stack and save to [FP-120]
    mut r = gen_pop_x0()
    mut r = gen_stur(0, 29, 0 - 120)
    // Step 1: fcntl(fd, F_GETFL=3) -> X0 = flags
    // Push args: fd, F_GETFL=3
    mut r = gen_ldur(0, 29, 0 - 120)
    mut r = gen_push()
    mut r = gen_movz(0, 3)
    mut r = gen_push()
    mut r = gen_socket_syscall(fcntl_sc, fcntl_sc, fcntl_sc, fcntl_sc, 2)
    // X0 = flags. Compute flags | O_NONBLOCK
    mut r = gen_movz(1, o_nonblock & 65535)
    if (o_nonblock >> 16) != 0 {
        mut r = gen_movk(1, (o_nonblock >> 16) & 65535, 16)
    }
    mut r = gen_or(0, 0, 1)
    // Save new_flags to [FP-128]
    mut r = gen_stur(0, 29, 0 - 128)
    // Step 2: fcntl(fd, F_SETFL=4, new_flags) -> X0 = result
    // Push args: fd, F_SETFL=4, new_flags
    mut r = gen_ldur(0, 29, 0 - 120)
    mut r = gen_push()
    mut r = gen_movz(0, 4)
    mut r = gen_push()
    mut r = gen_ldur(0, 29, 0 - 128)
    mut r = gen_push()
    mut r = gen_socket_syscall(fcntl_sc, fcntl_sc, fcntl_sc, fcntl_sc, 3)
    // X0 = result (0 on success, -errno on failure)
    mut r = 0
}

// __poll(fds_ptr, nfds, timeout): poll() syscall
// macOS aarch64: 230, macOS x86-64: 0x20000E6
// Linux aarch64: 73, Linux x86-64: 7, FreeBSD: 209
fn gen_poll_builtin(arg_count: i64) (r: i64)
{
    let poll_sc: i64 = 0
    mut poll_sc = 230
    if g_target_os == 0 {
        if g_target_isa == 1 {
            mut poll_sc = 8389606
        }
    } else {
        if g_target_os == 1 {
            if g_target_isa == 1 {
                mut poll_sc = 7
            } else {
                mut poll_sc = 73
            }
        } else {
            mut poll_sc = 209
        }
    }
    mut r = gen_socket_syscall(poll_sc, poll_sc, poll_sc, poll_sc, arg_count)
    mut r = 0
}

// __fadd(a, b): pop 2 double-bits, add, result in X0
fn gen_fadd_builtin() (r: i64)
{
    mut r = gen_pop_x1()
    mut r = gen_pop_x0()
    mut r = gen_fmov_v_from_x(0, 0)
    mut r = gen_fmov_v_from_x(1, 1)
    mut r = gen_fadd(0, 0, 1)
    mut r = gen_fmov_x_from_v(0, 0)
    mut r = 0
}

// __fsub(a, b): D0 = a - b, result in X0
fn gen_fsub_builtin() (r: i64)
{
    mut r = gen_pop_x1()
    mut r = gen_pop_x0()
    mut r = gen_fmov_v_from_x(0, 0)
    mut r = gen_fmov_v_from_x(1, 1)
    mut r = gen_fsub(0, 0, 1)
    mut r = gen_fmov_x_from_v(0, 0)
    mut r = 0
}

// __fmul(a, b): D0 = a * b, result in X0
fn gen_fmul_builtin() (r: i64)
{
    mut r = gen_pop_x1()
    mut r = gen_pop_x0()
    mut r = gen_fmov_v_from_x(0, 0)
    mut r = gen_fmov_v_from_x(1, 1)
    mut r = gen_fmul(0, 0, 1)
    mut r = gen_fmov_x_from_v(0, 0)
    mut r = 0
}

// __fdiv(a, b): D0 = a / b, result in X0
fn gen_fdiv_builtin() (r: i64)
{
    mut r = gen_pop_x1()
    mut r = gen_pop_x0()
    mut r = gen_fmov_v_from_x(0, 0)
    mut r = gen_fmov_v_from_x(1, 1)
    mut r = gen_fdiv(0, 0, 1)
    mut r = gen_fmov_x_from_v(0, 0)
    mut r = 0
}

// __f2i(x): convert double bits to i64
fn gen_f2i_builtin() (r: i64)
{
    mut r = gen_pop_x0()
    mut r = gen_fmov_v_from_x(0, 0)
    mut r = gen_fcvtzs(0, 0)
    mut r = 0
}

// __i2f(x): convert i64 to double bits
fn gen_i2f_builtin() (r: i64)
{
    mut r = gen_pop_x0()
    mut r = gen_scvtf(0, 0)
    mut r = gen_fmov_x_from_v(0, 0)
    mut r = 0
}

// __fprint(x): print double value to stdout (truncated to int for now)
fn gen_fprint_builtin(arg_count: i64) (r: i64)
{
    mut r = gen_pop_x0()
    mut r = gen_fmov_v_from_x(0, 0)
    mut r = gen_fcvtzs(0, 0)
    mut r = gen_push()
    mut r = gen_print_int_builtin(1)
    mut r = 0
}

// __chan_create(capacity): allocate a bounded channel (ring buffer)
// Returns pointer to channel struct in heap memory.
// Layout: +0=cap, +8=head, +16=tail, +24=count, +32=data[cap]
fn gen_chan_create_builtin(arg_count: i64) (r: i64)
{
    // Pop capacity into X0, save to X20 (callee-saved)
    mut r = gen_pop_x0()
    mut r = gen_mov(20, 0)
    // mmap(0, 32 + capacity * 8, PROT_RW, MAP_PRIVATE|MAP_ANON, -1, 0)
    // 32-byte header (capacity, head, tail, count) followed by one 8-byte
    // slot per element.  The kernel rounds the length up to whole pages.
    // (A fixed 4096-byte mapping overflowed above 508 slots.)
    if g_target_isa == 1 {
        mut r = x86_mov_reg(6, x86_reg(20))
        mut r = x86_shl_imm(6, 3)
        mut r = x86_add_imm(6, 32)
        mut r = x86_mov_imm(7, 0)
        mut r = x86_mov_imm(2, 3)
        mut r = x86_mov_imm(10, T_MAP_FLAGS)
        mut r = x86_mov_imm(8, 0 - 1)
        mut r = x86_mov_imm(9, 0)
        mut r = x86_mov_imm(0, TSC_MMAP)
        mut r = x86_syscall()
    } else {
        mut r = gen_add(1, 0, 0)
        mut r = gen_add(1, 1, 1)
        mut r = gen_add(1, 1, 1)
        mut r = gen_add_imm(1, 1, 32)
        mut r = gen_movz(0, 0)
        mut r = gen_movz(2, 3)
        mut r = gen_movz(3, T_MAP_FLAGS)
        mut r = emit32(0x92800004)
        mut r = gen_movz(5, 0)
        if g_target_os == 0 {
            mut r = gen_movz(16, TSC_MMAP)
            mut r = emit32(0xD4001001)
        } else {
            // Linux and FreeBSD take the syscall number in X8
            mut r = gen_movz(8, TSC_MMAP)
            mut r = emit32(0xD4000001)
        }
    }
    // X0 = mapped address (chan pointer)
    // Store capacity (X19) at chan+0
    mut r = gen_stur(20, 0, 0)
    // Init head=0, tail=0, count=0
    mut r = gen_movz(1, 0)
    mut r = gen_stur(1, 0, 8)
    mut r = gen_stur(1, 0, 16)
    mut r = gen_stur(1, 0, 24)
    // X0 still holds chan pointer (return value)
    mut r = 0
}

// __chan_send(chan, val): store val into channel ring buffer
// Non-blocking: returns 0 if full, 1 on success.
// Layout: +0=cap, +8=head, +16=tail, +24=count, +32=data[cap]
fn gen_chan_send_builtin() (r: i64)
{
    let full_pos: i64 = 0
    let wrap_pos: i64 = 0
    let skip_wrap_pos: i64 = 0
    let done_pos: i64 = 0
    // X0=chan, X1=val (popped in reverse order)
    mut r = gen_pop_x1()
    mut r = gen_pop_x0()
    // Check if full: count >= capacity
    mut r = gen_ldur(2, 0, 24)
    mut r = gen_ldur(3, 0, 0)
    mut r = gen_cmp(2, 3)
    mut full_pos = g_code_pos
    mut r = gen_bcond(10, 0)
    // Store val at data[head]: addr = chan + 32 + head*8
    mut r = gen_ldur(5, 0, 8)
    mut r = gen_add(6, 5, 5)
    mut r = gen_add(6, 6, 6)
    mut r = gen_add(6, 6, 6)
    mut r = gen_add(6, 0, 6)
    mut r = gen_add_imm(6, 6, 32)
    mut r = gen_str_reg(1, 6)
    // head = (head + 1) % capacity
    mut r = gen_add_imm(5, 5, 1)
    mut r = gen_cmp(5, 3)
    mut wrap_pos = g_code_pos
    mut r = gen_bcond(10, 0)
    mut skip_wrap_pos = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(wrap_pos, g_code_pos - wrap_pos)
    mut r = gen_movz(5, 0)
    mut r = patch_b(skip_wrap_pos, g_code_pos - skip_wrap_pos)
    mut r = gen_stur(5, 0, 8)
    // count = count + 1
    mut r = gen_ldur(4, 0, 24)
    mut r = gen_add_imm(4, 4, 1)
    mut r = gen_stur(4, 0, 24)
    // Return 1
    mut r = gen_movz(0, 1)
    mut done_pos = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(full_pos, g_code_pos - full_pos)
    mut r = gen_movz(0, 0)
    mut r = patch_b(done_pos, g_code_pos - done_pos)
    mut r = 0
}

// __chan_recv(chan): pop value from channel ring buffer
// Returns 0 if empty, value on success.
fn gen_chan_recv_builtin() (r: i64)
{
    let empty_pos: i64 = 0
    let wrap_pos: i64 = 0
    let skip_wrap_pos: i64 = 0
    let done_pos: i64 = 0
    mut r = gen_pop_x0()
    // Check if empty: count == 0
    mut r = gen_ldur(2, 0, 24)
    mut r = gen_cmp(2, 31)
    mut empty_pos = g_code_pos
    mut r = gen_bcond(0, 0)
    // Load val from data[tail]: addr = chan + 32 + tail*8
    mut r = gen_ldur(5, 0, 16)
    mut r = gen_add(6, 5, 5)
    mut r = gen_add(6, 6, 6)
    mut r = gen_add(6, 6, 6)
    mut r = gen_add(6, 0, 6)
    mut r = gen_add_imm(6, 6, 32)
    mut r = gen_ldr_reg(1, 6)
    // tail = (tail + 1) % capacity
    mut r = gen_ldur(3, 0, 0)
    mut r = gen_add_imm(5, 5, 1)
    mut r = gen_cmp(5, 3)
    mut wrap_pos = g_code_pos
    mut r = gen_bcond(10, 0)
    mut skip_wrap_pos = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(wrap_pos, g_code_pos - wrap_pos)
    mut r = gen_movz(5, 0)
    mut r = patch_b(skip_wrap_pos, g_code_pos - skip_wrap_pos)
    mut r = gen_stur(5, 0, 16)
    // count = count - 1
    mut r = gen_ldur(4, 0, 24)
    mut r = gen_sub_imm(4, 4, 1)
    mut r = gen_stur(4, 0, 24)
    // Return val in X0
    mut r = gen_mov(0, 1)
    mut done_pos = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(empty_pos, g_code_pos - empty_pos)
    mut r = gen_movz(0, 0)
    mut r = patch_b(done_pos, g_code_pos - done_pos)
    mut r = 0
}

// === Scheduler Builtins ===
// __sched_create(): mmap a page for scheduler queue
// Layout: +0=count, +8=next_slot, +16=scan_idx, +24=coro_array[64]
fn gen_sched_create_builtin() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_imm(7, 0)
        mut r = x86_mov_imm(6, 4096)
        mut r = x86_mov_imm(2, 3)
        mut r = x86_mov_imm(10, T_MAP_FLAGS)
        mut r = x86_mov_imm(8, 0 - 1)
        mut r = x86_mov_imm(9, 0)
        mut r = x86_mov_imm(0, TSC_MMAP)
        mut r = x86_syscall()
    } else {
        mut r = gen_movz(0, 0)
        mut r = gen_movz(1, 4096)
        mut r = gen_movz(2, 3)
        mut r = gen_movz(3, T_MAP_FLAGS)
        mut r = emit32(0x92800004)
        mut r = gen_movz(5, 0)
        if g_target_os == 0 {
            mut r = gen_movz(16, TSC_MMAP)
            mut r = emit32(0xD4001001)
        } else {
            // Linux and FreeBSD take the syscall number in X8
            mut r = gen_movz(8, TSC_MMAP)
            mut r = emit32(0xD4000001)
        }
    }
    mut r = gen_movz(1, 0)
    mut r = gen_stur(1, 0, 0)
    mut r = gen_stur(1, 0, 8)
    mut r = gen_stur(1, 0, 16)
    mut r = 0
}

// __sched_spawn(q, coro): add coro to scheduler queue
fn gen_sched_spawn_builtin(arg_count: i64) (r: i64)
{
    mut r = gen_pop_x0()
    mut r = gen_mov(21, 0)
    mut r = gen_pop_x0()
    mut r = gen_ldur(2, 0, 8)
    mut r = gen_add(3, 2, 2)
    mut r = gen_add(3, 3, 3)
    mut r = gen_add(3, 3, 3)
    mut r = gen_add(3, 0, 3)
    mut r = gen_add_imm(3, 3, 24)
    mut r = gen_str_reg(21, 3)
    mut r = gen_add_imm(2, 2, 1)
    mut r = gen_stur(2, 0, 8)
    mut r = gen_ldur(4, 0, 0)
    mut r = gen_add_imm(4, 4, 1)
    mut r = gen_stur(4, 0, 0)
    mut r = 0
}

// __sched_run(q): scan-based round-robin resume all coros until done
fn gen_sched_run_builtin(arg_count: i64) (r: i64)
{
    let loop_start: i64 = 0
    let all_done_pos: i64 = 0
    let skip_pos: i64 = 0
    let not_done_pos: i64 = 0
    let wrap_pos: i64 = 0
    let skip_wrap_pos: i64 = 0
    let was_done_pos: i64 = 0
    mut r = gen_pop_x0()
    mut r = gen_stur(0, 29, 0 - 240)
    mut loop_start = g_code_pos
    mut r = gen_ldur(0, 29, 0 - 240)
    mut r = gen_ldur(1, 0, 0)
    mut r = gen_movz(2, 0)
    mut r = gen_cmp(1, 2)
    mut all_done_pos = g_code_pos
    mut r = gen_bcond(0, 0)
    mut r = gen_ldur(1, 0, 16)
    mut r = gen_add(3, 1, 1)
    mut r = gen_add(3, 3, 3)
    mut r = gen_add(3, 3, 3)
    mut r = gen_add(3, 0, 3)
    mut r = gen_add_imm(3, 3, 24)
    mut r = gen_ldr_reg(4, 3)
    mut r = gen_movz(5, 0)
    mut r = gen_cmp(4, 5)
    mut skip_pos = g_code_pos
    mut r = gen_bcond(0, 0)
    mut r = gen_mov(0, 4)
    mut r = gen_push()
    mut r = gen_coro_resume_builtin(1)
    mut r = gen_ldur(0, 29, 0 - 240)
    mut r = gen_ldur(1, 0, 16)
    mut r = gen_add(3, 1, 1)
    mut r = gen_add(3, 3, 3)
    mut r = gen_add(3, 3, 3)
    mut r = gen_add(3, 0, 3)
    mut r = gen_add_imm(3, 3, 24)
    mut r = gen_ldr_reg(4, 3)
    mut r = gen_mov(0, 4)
    mut r = gen_push()
    mut r = gen_coro_done_builtin(1)
    mut r = gen_movz(1, 0)
    mut r = gen_cmp(0, 1)
    mut not_done_pos = g_code_pos
    mut r = gen_bcond(0, 0)
    mut r = gen_ldur(0, 29, 0 - 240)
    mut r = gen_ldur(1, 0, 16)
    mut r = gen_add(3, 1, 1)
    mut r = gen_add(3, 3, 3)
    mut r = gen_add(3, 3, 3)
    mut r = gen_add(3, 0, 3)
    mut r = gen_add_imm(3, 3, 24)
    mut r = gen_movz(5, 0)
    mut r = gen_str_reg(5, 3)
    mut r = gen_ldur(4, 0, 0)
    mut r = gen_sub_imm(4, 4, 1)
    mut r = gen_stur(4, 0, 0)
    mut was_done_pos = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(not_done_pos, g_code_pos - not_done_pos)
    mut r = patch_b(was_done_pos, g_code_pos - was_done_pos)
    mut r = gen_ldur(0, 29, 0 - 240)
    mut r = gen_ldur(1, 0, 16)
    mut r = gen_add_imm(1, 1, 1)
    mut r = gen_movz(2, 64)
    mut r = gen_cmp(1, 2)
    mut wrap_pos = g_code_pos
    mut r = gen_bcond(10, 0)
    mut skip_wrap_pos = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(wrap_pos, g_code_pos - wrap_pos)
    mut r = gen_movz(1, 0)
    mut r = patch_b(skip_wrap_pos, g_code_pos - skip_wrap_pos)
    mut r = gen_stur(1, 0, 16)
    mut r = gen_b(loop_start - g_code_pos)
    mut r = patch_bcond(skip_pos, g_code_pos - skip_pos)
    mut r = gen_ldur(0, 29, 0 - 240)
    mut r = gen_ldur(1, 0, 16)
    mut r = gen_add_imm(1, 1, 1)
    mut r = gen_movz(2, 64)
    mut r = gen_cmp(1, 2)
    let wrap2: i64 = 0
    mut wrap2 = g_code_pos
    mut r = gen_bcond(10, 0)
    let skip2: i64 = 0
    mut skip2 = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(wrap2, g_code_pos - wrap2)
    mut r = gen_movz(1, 0)
    mut r = patch_b(skip2, g_code_pos - skip2)
    mut r = gen_stur(1, 0, 16)
    mut r = gen_b(loop_start - g_code_pos)
    mut r = patch_bcond(all_done_pos, g_code_pos - all_done_pos)
    mut r = gen_movz(0, 0)
    mut r = 0
}

// === Blocking Channel Builtins ===
// __chan_send_b(chan, val): blocking send, yields if full
// Yield code is INLINED (not extracted to a function) to avoid
// compile-time function call clobbering.
fn gen_chan_send_b_builtin() (r: i64)
{
    let loop_start: i64 = 0
    let full_pos: i64 = 0
    let wrap_pos: i64 = 0
    let skip_wrap_pos: i64 = 0
    let done_pos: i64 = 0
    let yield_resume_pos: i64 = 0
    let yield_off: i64 = 0
    mut r = gen_pop_x1()
    mut r = gen_pop_x0()
    mut r = gen_stur(0, 29, 0 - 240)
    mut r = gen_stur(1, 29, 0 - 248)
    mut loop_start = g_code_pos
    mut r = gen_ldur(0, 29, 0 - 240)
    mut r = gen_ldur(1, 29, 0 - 248)
    mut r = gen_ldur(2, 0, 24)
    mut r = gen_ldur(3, 0, 0)
    mut r = gen_cmp(2, 3)
    mut full_pos = g_code_pos
    mut r = gen_bcond(10, 0)
    mut r = gen_ldur(5, 0, 8)
    mut r = gen_add(6, 5, 5)
    mut r = gen_add(6, 6, 6)
    mut r = gen_add(6, 6, 6)
    mut r = gen_add(6, 0, 6)
    mut r = gen_add_imm(6, 6, 32)
    mut r = gen_str_reg(1, 6)
    mut r = gen_add_imm(5, 5, 1)
    mut r = gen_cmp(5, 3)
    mut wrap_pos = g_code_pos
    mut r = gen_bcond(10, 0)
    mut skip_wrap_pos = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(wrap_pos, g_code_pos - wrap_pos)
    mut r = gen_movz(5, 0)
    mut r = patch_b(skip_wrap_pos, g_code_pos - skip_wrap_pos)
    mut r = gen_stur(5, 0, 8)
    mut r = gen_ldur(4, 0, 24)
    mut r = gen_add_imm(4, 4, 1)
    mut r = gen_stur(4, 0, 24)
    mut r = gen_movz(0, 1)
    mut done_pos = g_code_pos
    mut r = gen_b(0)
    // Full: yield 0, then retry
    mut r = patch_bcond(full_pos, g_code_pos - full_pos)
    mut r = gen_movz(0, 0)
    // === INLINED YIELD CODE (aarch64) ===
    if g_target_isa == 1 {
        mut r = x86_store_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_store_reg(x86_reg(29), x86_reg(20), 48)
        mut r = x86_mov_reg(x86_reg(2), x86_reg(31))
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 0)
        mut yield_resume_pos = g_code_pos
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x15)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 8)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 16)
        mut r = x86_mov_reg(x86_reg(31), x86_reg(2))
        mut r = x86_load_reg(x86_reg(29), x86_reg(20), 56)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 24)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xE2)
        mut yield_off = g_code_pos - (yield_resume_pos + 7)
        mut r = __byte_store(g_code, yield_resume_pos + 3, yield_off & 255)
        mut r = __byte_store(g_code, yield_resume_pos + 4, (yield_off >> 8) & 255)
        mut r = __byte_store(g_code, yield_resume_pos + 5, (yield_off >> 16) & 255)
        mut r = __byte_store(g_code, yield_resume_pos + 6, (yield_off >> 24) & 255)
    } else {
        mut r = gen_stur(0, 20, 40)
        mut r = gen_stur(29, 20, 48)
        mut r = gen_mov_sp(2, 31)
        mut r = gen_stur(2, 20, 0)
        mut yield_resume_pos = g_code_pos
        mut r = emit32(0x10000002)
        mut r = gen_stur(2, 20, 8)
        mut r = gen_ldur(2, 20, 16)
        mut r = gen_mov_sp(31, 2)
        mut r = gen_ldur(29, 20, 56)
        mut r = gen_ldur(0, 20, 40)
        mut r = gen_ldur(2, 20, 24)
        mut r = emit32(0xD65F0040)
        mut yield_off = g_code_pos - yield_resume_pos
        mut r = emit32_at(yield_resume_pos, 0x10000002 | ((yield_off & 3) << 29) | (((yield_off >> 2) & 524287) << 5))
    }
    // After resume: loop back and retry
    mut r = gen_b(loop_start - g_code_pos)
    mut r = patch_b(done_pos, g_code_pos - done_pos)
    mut r = 0
}

// __chan_recv_b(chan): blocking recv, yields if empty
fn gen_chan_recv_b_builtin() (r: i64)
{
    let loop_start: i64 = 0
    let empty_pos: i64 = 0
    let wrap_pos: i64 = 0
    let skip_wrap_pos: i64 = 0
    let done_pos: i64 = 0
    let yield_resume_pos: i64 = 0
    let yield_off: i64 = 0
    mut r = gen_pop_x0()
    mut r = gen_stur(0, 29, 0 - 240)
    mut loop_start = g_code_pos
    mut r = gen_ldur(0, 29, 0 - 240)
    mut r = gen_ldur(2, 0, 24)
    mut r = gen_cmp(2, 31)
    mut empty_pos = g_code_pos
    mut r = gen_bcond(0, 0)
    mut r = gen_ldur(5, 0, 16)
    mut r = gen_add(6, 5, 5)
    mut r = gen_add(6, 6, 6)
    mut r = gen_add(6, 6, 6)
    mut r = gen_add(6, 0, 6)
    mut r = gen_add_imm(6, 6, 32)
    mut r = gen_ldr_reg(1, 6)
    mut r = gen_ldur(3, 0, 0)
    mut r = gen_add_imm(5, 5, 1)
    mut r = gen_cmp(5, 3)
    mut wrap_pos = g_code_pos
    mut r = gen_bcond(10, 0)
    mut skip_wrap_pos = g_code_pos
    mut r = gen_b(0)
    mut r = patch_bcond(wrap_pos, g_code_pos - wrap_pos)
    mut r = gen_movz(5, 0)
    mut r = patch_b(skip_wrap_pos, g_code_pos - skip_wrap_pos)
    mut r = gen_stur(5, 0, 16)
    mut r = gen_ldur(4, 0, 24)
    mut r = gen_sub_imm(4, 4, 1)
    mut r = gen_stur(4, 0, 24)
    mut r = gen_mov(0, 1)
    mut done_pos = g_code_pos
    mut r = gen_b(0)
    // Empty: yield 0, then retry
    mut r = patch_bcond(empty_pos, g_code_pos - empty_pos)
    mut r = gen_movz(0, 0)
    // === INLINED YIELD CODE ===
    if g_target_isa == 1 {
        mut r = x86_store_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_store_reg(x86_reg(29), x86_reg(20), 48)
        mut r = x86_mov_reg(x86_reg(2), x86_reg(31))
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 0)
        mut yield_resume_pos = g_code_pos
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x15)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 8)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 16)
        mut r = x86_mov_reg(x86_reg(31), x86_reg(2))
        mut r = x86_load_reg(x86_reg(29), x86_reg(20), 56)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 24)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xE2)
        mut yield_off = g_code_pos - (yield_resume_pos + 7)
        mut r = __byte_store(g_code, yield_resume_pos + 3, yield_off & 255)
        mut r = __byte_store(g_code, yield_resume_pos + 4, (yield_off >> 8) & 255)
        mut r = __byte_store(g_code, yield_resume_pos + 5, (yield_off >> 16) & 255)
        mut r = __byte_store(g_code, yield_resume_pos + 6, (yield_off >> 24) & 255)
    } else {
        mut r = gen_stur(0, 20, 40)
        mut r = gen_stur(29, 20, 48)
        mut r = gen_mov_sp(2, 31)
        mut r = gen_stur(2, 20, 0)
        mut yield_resume_pos = g_code_pos
        mut r = emit32(0x10000002)
        mut r = gen_stur(2, 20, 8)
        mut r = gen_ldur(2, 20, 16)
        mut r = gen_mov_sp(31, 2)
        mut r = gen_ldur(29, 20, 56)
        mut r = gen_ldur(0, 20, 40)
        mut r = gen_ldur(2, 20, 24)
        mut r = emit32(0xD65F0040)
        mut yield_off = g_code_pos - yield_resume_pos
        mut r = emit32_at(yield_resume_pos, 0x10000002 | ((yield_off & 3) << 29) | (((yield_off >> 2) & 524287) << 5))
    }
    // After resume: loop back and retry
    mut r = gen_b(loop_start - g_code_pos)
    mut r = patch_b(done_pos, g_code_pos - done_pos)
    mut r = 0
}


// Call a function by pointer (for closures)
// __call_fn(fptr, arg1, arg2, ...) calls fptr(arg1, arg2, ...)
fn gen_call_fn_builtin(arg_count: i64) (r: i64)
{
    // Pop args: X0=fptr, X1=arg1, X2=arg2, ...
    // Only five arguments are moved down below.
    if arg_count > 6 {
        mut r = compile_error("more than 5 arguments after the function in __call_fn (not supported)", 0)
    }
    mut r = gen_pop_args(arg_count)
    // Move fptr to temp register (17 = X16/R10)
    mut r = gen_mov(17, 0)
    // Shift args down by 1 position
    if arg_count > 1 {
        mut r = gen_mov(0, 1)
    }
    if arg_count > 2 {
        mut r = gen_mov(1, 2)
    }
    if arg_count > 3 {
        mut r = gen_mov(2, 3)
    }
    if arg_count > 4 {
        mut r = gen_mov(3, 4)
    }
    if arg_count > 5 {
        mut r = gen_mov(4, 5)
    }
    // Call function pointer via BLR/CALL reg
    if g_target_isa == 1 {
        // x86-64: CALL R10 = 41 FF D2
        mut r = emit_byte(0x41)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xD2)
    } else {
        // aarch64: BLR X17 = 0xD63F0220
        mut r = emit32(0xD63F0220)
    }
    mut r = 0
}

// Dispatch __str_* builtins based on byte 6 of the function name.
fn gen_str_dispatch() (r: i64)
{
    if __byte_load(g_call_name, 6) == 108 {
        mut r = gen_str_len_builtin()
    } else {
        if __byte_load(g_call_name, 6) == 102 {
            mut r = gen_str_fmt_int_builtin()
        } else {
            if __byte_load(g_call_name, 6) == 99 {
                if __byte_load(g_call_name, 7) == 97 {
                    mut r = gen_str_cat_builtin()
                } else {
                    mut r = gen_str_cmp_builtin()
                }
            } else {
                if __byte_load(g_call_name, 6) == 97 {
                    mut r = gen_str_at_builtin()
                } else {
                    mut r = gen_str_eq_inline()
                }
            }
        }
    }
    mut r = 0
}

fn gen_call_builtin(name: i64, arg_count: i64) (r: i64)

{
    let b0: i64 = 0
    let b2: i64 = 0
    let boff: i64 = 0
    mut b0 = __byte_load(g_call_name, 0)
    mut boff = 0
    if b0 != 95 {
        mut boff = 0 - 2
    }
    mut b2 = __byte_load(g_call_name, boff + 2)
    if b0 == 95 {
        if b2 == 99 {
            if __byte_load(g_call_name, 3) == 104 {
                if __byte_load(g_call_name, 7) == 99 {
                    mut r = gen_chan_create_builtin(arg_count)
                    mut r = 0
                } else {
                    if __byte_load(g_call_name, 7) == 115 {
                        if __byte_load(g_call_name, 12) == 98 {
                            mut r = gen_chan_send_b_builtin()
                        } else {
                            mut r = gen_chan_send_builtin()
                        }
                        mut r = 0
                    } else {
                        if __byte_load(g_call_name, 7) == 114 {
                            if __byte_load(g_call_name, 12) == 98 {
                                mut r = gen_chan_recv_b_builtin()
                            } else {
                                mut r = gen_chan_recv_builtin()
                            }
                            mut r = 0
                        }
                    }
                }
            } else {
                if __byte_load(g_call_name, 3) == 97 {
                    mut r = gen_call_fn_builtin(arg_count)
                    mut r = 0
                } else {
                    if __byte_load(g_call_name, 7) == 99 {
                        mut r = gen_coro_create_builtin(arg_count)
                        mut r = 0
                    } else {
                    if __byte_load(g_call_name, 7) == 114 {
                        mut r = gen_coro_resume_builtin(arg_count)
                        mut r = 0
                    } else {
                        if __byte_load(g_call_name, 7) == 100 {
                            mut r = gen_coro_done_builtin(arg_count)
                            mut r = 0
                        } else {
                            if __byte_load(g_call_name, 7) == 112 {
                                mut r = gen_coro_port_builtin()
                                mut r = 0
                            }
                        }
                    }
                }
                }
            }
        } else {
            if b2 == 115 {
                if __byte_load(g_call_name, 3) == 99 {
                    if __byte_load(g_call_name, 8) == 99 {
                        mut r = gen_sched_create_builtin()
                    } else {
                        if __byte_load(g_call_name, 8) == 115 {
                            mut r = gen_sched_spawn_builtin(arg_count)
                        } else {
                            if __byte_load(g_call_name, 8) == 119 {
                                mut r = gen_sched_wake_builtin(arg_count)
                            } else {
                                mut r = gen_sched_run_builtin(arg_count)
                            }
                        }
                    }
                    mut r = 0
                } else {
                    if __byte_load(g_call_name, 3) == 111 {
                        mut r = gen_socket_builtin(g_call_name, arg_count)
                        mut r = 0
                    }
                }
            } else {
                if b2 == 102 {
                    if __byte_load(g_call_name, 3) == 99 {
                        mut r = gen_fcntl_nonblock_builtin(arg_count)
                        mut r = 0
                    } else {
                        if __byte_load(g_call_name, 3) == 97 {
                            if __byte_load(g_call_name, 4) == 100 {
                                mut r = gen_fadd_builtin()
                                mut r = 0
                            }
                        } else {
                            if __byte_load(g_call_name, 3) == 115 {
                                if __byte_load(g_call_name, 5) == 98 {
                                    mut r = gen_fsub_builtin()
                                    mut r = 0
                                }
                            } else {
                                if __byte_load(g_call_name, 3) == 109 {
                                    if __byte_load(g_call_name, 5) == 108 {
                                        mut r = gen_fmul_builtin()
                                        mut r = 0
                                    }
                                } else {
                                    if __byte_load(g_call_name, 3) == 100 {
                                        mut r = gen_fdiv_builtin()
                                        mut r = 0
                                    } else {
                                        if __byte_load(g_call_name, 3) == 50 {
                                            mut r = gen_f2i_builtin()
                                            mut r = 0
                                        } else {
                                            if __byte_load(g_call_name, 3) == 112 {
                                                mut r = gen_fprint_builtin(arg_count)
                                                mut r = 0
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    if b2 == 112 {
                        if __byte_load(g_call_name, 3) == 114 {
                            // "__print_str" ends at byte 11; in
                            // "__print_str_ln" byte 11 is the '_'.  The
                            // test used to look for an 'l' there, so the
                            // _ln form never printed its newline.  Byte
                            // 10 is read first because a shorter name
                            // ends before byte 11.
                            let is_ln: i64 = 0
                            mut is_ln = 0
                            if __byte_load(g_call_name, 10) == 114 {
                                if __byte_load(g_call_name, 11) == 95 { mut is_ln = 1 }
                            }
                            if is_ln == 1 {
                                mut r = gen_print_str_ln_builtin()
                            } else {
                                mut r = gen_print_str_builtin()
                            }
                        } else {
                            mut r = gen_poll_builtin(arg_count)
                        }
                        mut r = 0
                    } else {
                    if b2 == 105 {
                            if __byte_load(g_call_name, 3) == 50 {
                                if __byte_load(g_call_name, 4) == 102 {
                                    mut r = gen_i2f_builtin()
                                    mut r = 0
                                }
                            }
                        } else {
                            if b2 == 121 {
                                mut r = gen_yield_to_builtin()
                                mut r = 0
                            }
                        }
                    }
                }
            }
        }
    }
    if b0 == 112 {
        mut r = 0
    } else {
        mut b2 = __byte_load(g_call_name, 2)
        if b2 == 98 {
            if __byte_load(g_call_name, 3) == 121 {
                mut r = gen_byte_builtin()
            }
        } else {
            if b2 == 109 {
                if __byte_load(g_call_name, 3) == 101 {
                    mut r = gen_mem_builtin()
                } else {
                    if __byte_load(g_call_name, 3) == 97 {
                        mut r = gen_malloc_builtin(arg_count)
                    }
                }
            } else {
                if b2 == 97 {
                    if __byte_load(g_call_name, 3) == 108 {
                        mut r = gen_alloca_builtin(arg_count)
                    }
                } else {
                    if b2 == 115 {
                        if __byte_load(g_call_name, 3) == 116 {
                            mut r = gen_str_dispatch()
                        } else {
                            if __byte_load(g_call_name, 3) == 121 {
                                mut r = gen_syscall_builtin(arg_count)
                            }
                        }
                    }
                }
            }
        }
    }
    mut r = 0
}

fn gen_caller_save2() (r: i64)
{
    if g_target_isa == 1 {
        mut r = 0
    } else {
        mut r = emit32(2835687400)
        mut r = emit32(2835754986)
        mut r = emit32(2835822572)
        mut r = emit32(2835890158)
    }
    mut r = 0
}

// Save caller-saved registers before a syscall or function call.
// Allocates 160 bytes on stack (SUB SP, SP, #0xA0) then stores
// X0-X7 via STP pairs, plus X8-X15 via gen_caller_save2().
// This preserves argument and temporary registers that may hold
// live values across the call. X16-X17 (IP0/IP1) are not saved
// as they are scratch/PLT registers. X19+ are callee-saved.
fn gen_caller_save() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_sub_imm(4, 160)
        mut r = x86_store_reg(0, 4, 16)
        mut r = x86_store_reg(1, 4, 24)
        mut r = x86_store_reg(2, 4, 32)
        mut r = x86_store_reg(12, 4, 40)
        mut r = x86_store_reg(6, 4, 48)
        mut r = x86_store_reg(7, 4, 56)
        mut r = x86_store_reg(8, 4, 64)
        mut r = x86_store_reg(9, 4, 72)
        mut r = x86_store_reg(10, 4, 80)
        mut r = x86_store_reg(11, 4, 88)
    } else {
        mut r = emit32(0xD10283FF)
        mut r = emit32(2835417056)
        mut r = emit32(2835484642)
        mut r = emit32(2835552228)
        mut r = emit32(2835619814)
        mut r = gen_caller_save2()
    }
    mut r = 0
}

fn gen_save_retval() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_store_reg(0, 4, 8)
    } else {
        mut r = emit32(0xF90007E0)
    }
    mut r = 0
}

fn gen_caller_restore2() (r: i64)
{
    if g_target_isa == 1 {
        mut r = 0
    } else {
        mut r = emit32(2839881704)
        mut r = emit32(2839949290)
        mut r = emit32(2840016876)
        mut r = emit32(2840084462)
    }
    mut r = 0
}

// Restore caller-saved registers after a syscall or function call.
// Loads X0-X7 via LDP pairs from the 160-byte save area, then
// loads X8-X15 via gen_caller_restore2(). Mirror of gen_caller_save.
// Note: X0 is typically overwritten with the return value afterwards
// via gen_load_retval().
fn gen_caller_restore() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_load_reg(0, 4, 16)
        mut r = x86_load_reg(1, 4, 24)
        mut r = x86_load_reg(2, 4, 32)
        mut r = x86_load_reg(12, 4, 40)
        mut r = x86_load_reg(6, 4, 48)
        mut r = x86_load_reg(7, 4, 56)
        mut r = x86_load_reg(8, 4, 64)
        mut r = x86_load_reg(9, 4, 72)
        mut r = x86_load_reg(10, 4, 80)
        mut r = x86_load_reg(11, 4, 88)
    } else {
        mut r = emit32(2839611360)
        mut r = emit32(2839678946)
        mut r = emit32(2839746532)
        mut r = emit32(2839814118)
        mut r = gen_caller_restore2()
    }
    mut r = 0
}
fn gen_add_sp() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_add_imm(4, 160)
    } else {
        mut r = emit32(0x910283FF)
    }
    mut r = 0
}

fn gen_load_retval() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_load_reg(0, 4, 8)
    } else {
        mut r = emit32(0xF94007E0)
    }
    mut r = 0
}

fn gen_extern_call() (r: i64)
{
    __mem_store(g_patch_pos + g_patch_count * 8, g_code_pos)
    __mem_store(g_patch_name + g_patch_count * 8, g_call_name)
    mut g_patch_count = g_patch_count + 1
    if g_target_isa == 1 {
        mut r = emit_byte(0xE8)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
    } else {
        mut r = gen_bl(0)
    }
}

fn gen_direct_call(fn_off: i64) (r: i64)
{
    let rel: i64 = 0
    mut rel = fn_off - g_code_pos
    mut r = gen_bl(rel)
}

fn gen_call_finish() (r: i64)
{
    mut r = gen_save_retval()
    mut r = gen_caller_restore()
    mut r = gen_load_retval()
    mut r = gen_add_sp()
    mut r = 0
}

fn gen_call_normal2(name: i64, arg_count: i64) (r: i64)
{
    let fn_off: i64 = 0
    if arg_count > 8 {
        mut r = compile_error("more than 8 arguments in a call (not supported)", name)
    }
    mut r = gen_pop_args(arg_count)
    mut r = gen_caller_save()
    mut fn_off = fn_lookup(name)
    if fn_off >= 0 {
        mut r = gen_direct_call(fn_off)
    } else {
        mut g_call_name = name
        mut r = gen_extern_call()
    }
    mut r = gen_call_finish()
}

// Allocate a 16-byte enum value on the heap via mmap.
// 1. Save caller-saved regs (X0-X5 may hold live values).
// 2. mmap(0, 16, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANON, -1, 0).
// 3. Save return value, restore caller-saved regs, reload return value,
//    and deallocate the 160-byte save area (gen_add_sp).
// The save/restore preserves live registers since mmap clobbers X0-X5.
fn gen_enum_alloc() (r: i64)
{
    if g_target_isa == 1 {
        mut r = gen_caller_save()
        mut r = x86_mov_imm(7, 0)
        mut r = x86_mov_imm(6, 16)
        mut r = x86_mov_imm(2, 3)
        mut r = x86_mov_imm(10, T_MAP_FLAGS)
        mut r = x86_mov_imm(8, 0 - 1)
        mut r = x86_mov_imm(9, 0)
        mut r = x86_mov_imm(0, TSC_MMAP)
        mut r = x86_syscall()
        mut r = gen_save_retval()
        mut r = gen_caller_restore()
        mut r = gen_load_retval()
        mut r = gen_add_sp()
    } else {
        mut r = gen_caller_save()
        mut r = gen_movz(0, 16)
        mut r = gen_mov(1, 0)
        mut r = gen_movz(0, 0)
        mut r = gen_movz(2, 3)
        mut r = gen_movz(3, T_MAP_FLAGS)
        mut r = emit32(0x92800004)
        mut r = gen_movz(5, 0)
        if g_target_os == 0 {
            mut r = gen_movz(16, TSC_MMAP)
            mut r = emit32(0xD4001001)
        } else {
            mut r = gen_movz(8, TSC_MMAP)
            mut r = emit32(0xD4000001)
        }
        mut r = gen_save_retval()
        mut r = gen_caller_restore()
        mut r = gen_load_retval()
        mut r = gen_add_sp()
    }
}

// Generate code for an enum constructor call (e.g. Some(value)).
// Layout: [tag at +0] [arg at +8], 16 bytes total.
// 1. If variant has an arg: pop arg to X0, push it back (survive mmap).
// 2. gen_enum_alloc() -> X0 = pointer to 16-byte block.
// 3. If has_arg: pop saved arg to X1, STR X1 at [X0, #+8].
// 4. Load tag into X1, STR X1 at [X0, #+0].
fn gen_enum_constructor(name: i64, arg_count: i64) (r: i64)
{
    let tag: i64 = 0
    let has_arg: i64 = 0
    mut tag = enum_lookup(name)
    mut has_arg = enum_has_arg_lookup(name)
    if has_arg == 1 {
        mut r = gen_pop_x0()
        mut r = gen_push()
    }
    mut r = gen_enum_alloc()
    if has_arg == 1 {
        mut r = gen_pop_x1()
        mut r = gen_stur(1, 0, 8)
    } else {
        if arg_count > 0 {
            mut r = gen_pop_discard()
        }
    }
    mut r = gen_movz(1, tag)
    mut r = gen_stur(1, 0, 0)
    mut r = 0
}

fn gen_call(name: i64, first_arg: i64) (r: i64)
{
    let arg_count: i64 = 0
    let saved_name: i64 = 0
    let arg_kind: i64 = 0
    let arg_nd: i64 = 0
    mut saved_name = name
    mut g_call_name = name
    mut arg_count = gen_eval_args(first_arg)
    mut g_call_name = saved_name

    if enum_lookup(g_call_name) >= 0 {
        mut r = gen_enum_constructor(g_call_name, arg_count)
    } else {
    if is_builtin_name(g_call_name) == 1 {
        if __byte_load(g_call_name, 0) == 112 {
            // print/println: check if argument is string (k=2) or integer
            mut arg_kind = 0
            mut arg_nd = first_arg
            if arg_nd > 0 {
                mut arg_kind = __mem_load(g_ast_kind + arg_nd * 8)
                if arg_kind == 20 {
                    mut arg_nd = __mem_load(g_ast_a + arg_nd * 8)
                    mut arg_kind = __mem_load(g_ast_kind + arg_nd * 8)
                }
            }
            if arg_kind == 2 {
                mut r = gen_print_builtin(arg_count)
            } else {
                let is_pln: i64 = 0
                mut is_pln = 0
                if __byte_load(g_call_name, 5) == 108 { mut is_pln = 1 }
                mut r = gen_print_int_builtin(is_pln)
            }
        } else {
            // A name can start like a builtin without being one that this
            // compiler has, such as __region_alloc.  The dispatcher then
            // emits nothing: the arguments stay on the stack and the
            // "result" is whatever X0 held.
            let code_before: i64 = 0
            mut code_before = g_code_pos
            mut r = gen_call_builtin(g_call_name, arg_count)
            if g_code_pos == code_before {
                mut r = compile_error("unknown builtin function", saved_name)
            }
        }
    } else {
        mut r = gen_call_normal2(g_call_name, arg_count)
    }
    }
    mut r = 0
}
fn gen_pop_x0() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(0)
    } else {
        mut r = emit32(0xF84107E0)
    }
}

// Pop to X2
fn gen_pop_x2() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(x86_reg(2))
    } else {
        mut r = emit32(0xF84107E2)
    }
}

// Pop to X3
fn gen_pop_x3() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(x86_reg(3))
    } else {
        mut r = emit32(0xF84107E3)
    }
}

// Pop to X4
fn gen_pop_x4() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(x86_reg(4))
    } else {
        mut r = emit32(0xF84107E4)
    }
}

// Pop to X5
fn gen_pop_x5() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_pop_reg(x86_reg(5))
    } else {
        mut r = emit32(0xF84107E5)
    }
}

// Pop and discard (to XZR)
fn gen_pop_discard() (r: i64)
{
    mut g_stack_depth = g_stack_depth - 1
    if g_target_isa == 1 {
        mut r = x86_add_imm(4, 8)
    } else {
        mut r = emit32(0xF84107FF)
    }
}

// === Statement code generator ===

fn gen_struct_lit_fields(stmtlist: i64, var_off: i64) (r: i64)
{
    let s: i64 = 0
    let stmt: i64 = 0
    let fname: i64 = 0
    let foff: i64 = 0
    let fval: i64 = 0
    let sk: i64 = 0
    let ak: i64 = 0
    mut s = stmtlist
    while s > 0 {
        mut sk = __mem_load(g_ast_kind + s * 8)
        if sk == 20 {
            mut stmt = __mem_load(g_ast_a + s * 8)
        } else {
            mut stmt = s
        }
        if stmt > 0 {
            mut ak = __mem_load(g_ast_kind + stmt * 8)
            if ak == 9 {
                mut fname = __mem_load(g_ast_val + __mem_load(g_ast_a + stmt * 8) * 8)
                mut foff = sf_lookup_by_field(fname)
                mut fval = __mem_load(g_ast_b + stmt * 8)
                if fval > 0 {
                    mut r = gen_expr(fval)
                } else {
                    mut r = gen_movz(0, 0)
                }
                mut r = gen_stur(0, 29, 0 - (var_off + 1) * 8 - foff)
            }
        }
        if sk == 20 {
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut s = 0
        }
    }
    mut r = 0
}

// The size in bytes that the declaration of a struct recorded (st_add), and
// 0 for any other name.
fn st_size_lookup(struct_name: i64) (r: i64)
{
    let i: i64 = 0
    let sh: i64 = 0
    mut sh = str_hash(struct_name)
    mut r = 0
    mut i = 0
    while i < g_st_count {
        if __mem_load(g_st_name + i * 8) == sh {
            mut r = __mem_load(g_st_size + i * 8)
        }
        mut i = i + 1
    }
}

// The number of 8-byte slots a struct literal fills: up to the last field
// that it sets.
fn struct_lit_slots(stmtlist: i64) (r: i64)
{
    let s: i64 = 0
    let stmt: i64 = 0
    let foff: i64 = 0
    let sk: i64 = 0
    mut r = 1
    mut s = stmtlist
    while s > 0 {
        mut sk = __mem_load(g_ast_kind + s * 8)
        if sk == 20 {
            mut stmt = __mem_load(g_ast_a + s * 8)
        } else {
            mut stmt = s
        }
        if stmt > 0 {
            if __mem_load(g_ast_kind + stmt * 8) == 9 {
                mut foff = sf_lookup_by_field(__mem_load(g_ast_val + __mem_load(g_ast_a + stmt * 8) * 8))
                if foff / 8 + 1 > r {
                    mut r = foff / 8 + 1
                }
            }
        }
        if sk == 20 {
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut s = 0
        }
    }
}

fn gen_let_stmt(v: i64, ty: i64, b: i64, c: i64) (r: i64)
{
    let off: i64 = 0
    let goff: i64 = 0
    let fis_f64: i64 = 0
    let bk: i64 = 0
    let extra: i64 = 0
    mut fis_f64 = is_f64_type(ty)
    mut goff = glob_lookup(v)
    mut bk = __mem_load(g_ast_kind + b * 8)
    if goff >= 0 {
        if b > 0 {
            mut r = gen_expr(b)
        } else {
            mut r = gen_movz(0, 0)
        }
        mut r = gen_glob_store(goff)
    } else {
        mut off = var_lookup(v)
        if off < 0 {
            mut off = g_var_count
            mut r = var_add(v, off)
            mut r = var_type_add(v, fis_f64)
            if bk == 20 {
                // A struct literal: its fields lie in the slots after the
                // variable's own.  Those slots used to be handed to the next
                // locals, which then shared memory with the fields.  Keep
                // them, under no name.
                mut extra = struct_lit_slots(b) - 1
                if ty > 0 {
                    // `let p: P = P { ... }`: all of P, also the fields that
                    // the literal leaves out.
                    if st_size_lookup(ty) / 8 - 1 > extra {
                        mut extra = st_size_lookup(ty) / 8 - 1
                    }
                }
                while extra > 0 {
                    mut r = var_store(0, g_var_count)
                    mut extra = extra - 1
                }
            }
        }
        if bk == 20 {
            mut r = gen_movz(0, 0)
            mut r = gen_stur(0, 29, 0 - (off + 1) * 8)
            mut r = gen_struct_lit_fields(b, off)
        } else {
        if b > 0 {
            mut r = gen_expr(b)
        } else {
            mut r = gen_movz(0, 0)
        }
        mut r = gen_stur(0, 29, 0 - (off + 1) * 8)
        }
    }
    mut r = 0
}

fn gen_assign_stmt(a: i64, b: i64) (r: i64)
{
    let off: i64 = 0
    let target_kind: i64 = 0
    mut target_kind = __mem_load(g_ast_kind + a * 8)
    if target_kind == 8 {
        mut r = gen_expr_index_assign(a, b)
    } else {
        if target_kind == 7 {
            let fvoff: i64 = 0
            let foff_a: i64 = 0
            let inner_kind: i64 = 0
            let inner_nd: i64 = 0
            let total_foff: i64 = 0
            let base_nd2: i64 = 0
            mut r = gen_expr(b)
            mut foff_a = sf_lookup_by_field(__mem_load(g_ast_val + a * 8))
            mut inner_nd = __mem_load(g_ast_a + a * 8)
            mut inner_kind = __mem_load(g_ast_kind + inner_nd * 8)
            if inner_kind == 7 {
                mut total_foff = field_total_off(inner_nd) + foff_a
                mut base_nd2 = field_base_var(inner_nd)
                mut fvoff = var_lookup(__mem_load(g_ast_val + base_nd2 * 8))
            } else {
                mut fvoff = var_lookup(__mem_load(g_ast_val + inner_nd * 8))
                mut total_foff = foff_a
            }
            if fvoff >= 0 {
                mut r = gen_stur(0, 29, 0 - (fvoff + 1) * 8 - total_foff)
            }
        } else {
            mut r = gen_expr(b)
            mut off = var_lookup(__mem_load(g_ast_val + a * 8))
            if off >= 0 {
                mut r = gen_stur(0, 29, 0 - (off + 1) * 8)
            } else {
                let goff: i64 = 0
                mut goff = glob_lookup(__mem_load(g_ast_val + a * 8))
                if goff >= 0 {
                    mut r = gen_glob_store(goff)
                } else {
                    mut r = compile_error("assignment to undefined variable", __mem_load(g_ast_val + a * 8))
                }
            }
        }
    }
    mut r = 0
}

fn gen_return_stmt(a: i64) (r: i64)
{
    if g_is_coro == 1 {
        if g_target_isa == 1 {
            if a > 0 {
                mut r = gen_expr(a)
            } else {
                mut r = gen_movz(0, 0)
            }
            mut r = x86_store_reg(x86_reg(0), x86_reg(20), 40)
            mut r = x86_mov_imm(x86_reg(0), 1)
            mut r = x86_store_reg(x86_reg(0), x86_reg(20), 32)
            mut r = x86_mov_reg(x86_reg(2), x86_reg(31))
            mut r = x86_load_reg(x86_reg(3), x86_reg(20), 16)
            mut r = x86_mov_reg(x86_reg(31), x86_reg(3))
            mut r = x86_load_reg(x86_reg(29), x86_reg(20), 56)
            mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
            mut r = x86_load_reg(x86_reg(2), x86_reg(20), 24)
            mut r = emit_byte(0xFF)
            mut r = emit_byte(0xE2)
        } else {
            if a > 0 {
                mut r = gen_expr(a)
            } else {
                mut r = gen_movz(0, 0)
            }
            mut r = gen_stur(0, 20, 40)
            mut r = gen_movz(0, 1)
            mut r = gen_stur(0, 20, 32)
            mut r = gen_mov_sp(2, 31)
            mut r = gen_ldur(3, 20, 16)
            mut r = gen_mov_sp(31, 3)
            mut r = gen_ldur(29, 20, 56)
            mut r = gen_ldur(0, 20, 40)
            mut r = gen_ldur(2, 20, 24)
            mut r = emit32(0xD65F0040)
        }
    } else {
        if a > 0 {
            mut r = gen_expr(a)
        } else {
            mut r = gen_movz(0, 0)
        }
        mut r = gen_epilogue()
    }
    mut r = 0
}

fn gen_yield_stmt(a: i64) (r: i64)
{
    if g_target_isa == 1 {
        let resume_pos: i64 = 0
        if a > 0 {
            mut r = gen_expr(a)
        } else {
            mut r = gen_movz(0, 0)
        }
        mut r = x86_store_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_store_reg(x86_reg(29), x86_reg(20), 48)
        mut r = x86_mov_reg(x86_reg(2), x86_reg(31))
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 0)
        mut resume_pos = g_code_pos
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x15)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = x86_store_reg(x86_reg(2), x86_reg(20), 8)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 16)
        mut r = x86_mov_reg(x86_reg(31), x86_reg(2))
        mut r = x86_load_reg(x86_reg(29), x86_reg(20), 56)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 24)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xE2)
        let yoff: i64 = 0
        mut yoff = g_code_pos - (resume_pos + 7)
        mut r = __byte_store(g_code, resume_pos + 3, yoff & 255)
        mut r = __byte_store(g_code, resume_pos + 4, (yoff >> 8) & 255)
        mut r = __byte_store(g_code, resume_pos + 5, (yoff >> 16) & 255)
        mut r = __byte_store(g_code, resume_pos + 6, (yoff >> 24) & 255)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
    } else {
        if a > 0 {
            mut r = gen_expr(a)
        } else {
            mut r = gen_movz(0, 0)
        }
        let resume_pos: i64 = 0
        mut r = gen_stur(0, 20, 40)
        mut r = gen_stur(29, 20, 48)
        mut r = gen_mov_sp(2, 31)
        mut r = gen_stur(2, 20, 0)
        mut resume_pos = g_code_pos
        mut r = emit32(0x10000002)
        mut r = gen_stur(2, 20, 8)
        mut r = gen_ldur(2, 20, 16)
        mut r = gen_mov_sp(31, 2)
        mut r = gen_ldur(29, 20, 56)
        mut r = gen_ldur(0, 20, 40)
        mut r = gen_ldur(2, 20, 24)
        mut r = emit32(0xD65F0040)
        let off: i64 = 0
        mut off = g_code_pos - resume_pos
        mut r = emit32_at(resume_pos, 0x10000002 | ((off & 3) << 29) | (((off >> 2) & 524287) << 5))
        mut r = gen_ldur(0, 20, 40)
    }
    mut r = 0
}

// Generate code for a match expression.
// 1. Evaluate scrutinee -> X0, push to stack.
// 2. For each case:
//    a. Load scrutinee ptr from stack, deref tag at [ptr, #+0].
//    b. Compare tag with expected enum variant tag; B.NE to next case.
//    c. If variant has arg and bind var: load arg from [ptr, #+8],
//       store in local variable slot.
//    d. Generate case body code.
//    e. B to done label (patched after all cases).
// 3. Patch all done-branches to point past the match.
// 4. Pop and discard the scrutinee.
fn gen_match(nd: i64) (r: i64)
{
    let scrut: i64 = 0
    let cases: i64 = 0
    let c: i64 = 0
    let pat: i64 = 0
    let bind: i64 = 0
    let body: i64 = 0
    let tag: i64 = 0
    let has_arg: i64 = 0
    let done_patches: i64 = 0
    let patch_count: i64 = 0
    let i: i64 = 0
    mut done_patches = malloc(256)
    mut patch_count = 0
    mut scrut = ast_field(nd, g_ast_a)
    mut r = gen_expr(scrut)
    mut r = gen_push()
    mut cases = ast_field(nd, g_ast_b)
    while cases > 0 {
        let k: i64 = 0
        mut k = __mem_load(g_ast_kind + cases * 8)
        if k == 20 {
            mut c = __mem_load(g_ast_a + cases * 8)
            mut cases = __mem_load(g_ast_b + cases * 8)
        } else {
            mut c = cases
            mut cases = 0
        }
        if c > 0 {
            mut pat = ast_field(c, g_ast_val)
            mut bind = ast_field(c, g_ast_a)
            mut body = ast_field(c, g_ast_b)
            mut tag = enum_lookup(pat)
            mut has_arg = enum_has_arg_lookup(pat)
            mut r = gen_ldr(1, 31, 0)
            mut r = gen_ldr(1, 1, 0)
            if tag >= 0 {
                mut r = gen_movz(2, tag)
                mut r = gen_cmp(1, 2)
                let neq_pos: i64 = 0
                mut neq_pos = g_code_pos
                mut r = gen_bcond(1, 0)
                if has_arg == 1 {
                    if bind > 0 {
                        mut r = gen_ldr(2, 31, 0)
                        mut r = gen_ldr(0, 2, 1)
                        let off: i64 = 0
                        mut off = var_lookup(bind)
                        if off < 0 {
                            mut off = g_var_count
                            mut r = var_add(bind, off)
                        }
                        mut r = gen_stur(0, 29, 0 - (off + 1) * 8)
                    }
                }
                mut r = gen_stmt(body)
                __mem_store(done_patches + patch_count * 8, g_code_pos)
                mut patch_count = patch_count + 1
                mut r = gen_b(0)
                mut r = patch_bcond(neq_pos, g_code_pos - neq_pos)
            }
        }
    }
    mut i = 0
    while i < patch_count {
        let ppos: i64 = 0
        mut ppos = __mem_load(done_patches + i * 8)
        mut r = patch_b(ppos, g_code_pos - ppos)
        mut i = i + 1
    }
    mut r = gen_pop_discard()
    mut r = 0
}

// break: a branch to the end of the innermost loop.  The loop fills in the
// distance when its end is known.
fn gen_break() (r: i64)
{
    if g_loop_depth == 0 {
        mut r = compile_error("break outside of a loop", 0)
    } else {
        if g_break_count >= 1024 {
            mut r = compile_error("more than 1024 break statements pending in nested loops", 0)
        } else {
            mut r = __mem_store(g_break_list + g_break_count * 8, g_code_pos)
            mut g_break_count = g_break_count + 1
            mut r = gen_b(0)
        }
    }
    mut r = 0
}

// continue: a branch to the next round of the innermost loop.  That is the
// condition of a while loop, but the increment of a for loop, which lies
// after the body, so this branch is filled in by the loop as well.
fn gen_continue() (r: i64)
{
    if g_loop_depth == 0 {
        mut r = compile_error("continue outside of a loop", 0)
    } else {
        if g_cont_count >= 1024 {
            mut r = compile_error("more than 1024 continue statements pending in nested loops", 0)
        } else {
            mut r = __mem_store(g_cont_list + g_cont_count * 8, g_code_pos)
            mut g_cont_count = g_cont_count + 1
            mut r = gen_b(0)
        }
    }
    mut r = 0
}

// Point the branches list[first .. count-1] at the code position target.
fn loop_patch(list: i64, first: i64, count: i64, target: i64) (r: i64)
{
    let i: i64 = 0
    let pos: i64 = 0
    mut i = first
    while i < count {
        mut pos = __mem_load(list + i * 8)
        mut r = patch_b(pos, target - pos)
        mut i = i + 1
    }
    mut r = 0
}

fn gen_stmt2(nd: i64, k: i64) (r: i64)
{
    if k == 17 {
        mut r = gen_match(nd)
    } else {
    if k == 11 {
        mut r = gen_if(nd)
    } else {
        if k == 12 {
            mut r = gen_while(nd)
        } else {
            if k == 13 {
                mut r = gen_for(nd)
            } else {
                if k == 20 {
                mut r = gen_block(nd)
            } else {
                if k == 15 {
                    mut r = gen_break()
                } else {
                    if k == 16 {
                        mut r = gen_continue()
                    } else {
                        if k == 4 {
                            mut r = gen_call(ast_field(nd, g_ast_val), ast_field(nd, g_ast_a))
                        } else {
                            if k > 0 {
                                mut r = gen_expr(nd)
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

fn gen_stmt(nd: i64) (r: i64)
{
    let k: i64 = 0
    mut k = ast_field(nd, g_ast_kind)
    if k == 10 {
        mut r = gen_let_stmt(ast_field(nd, g_ast_val), ast_field(nd, g_ast_a), ast_field(nd, g_ast_b), ast_field(nd, g_ast_c))
    } else {
        if k == 9 {
            mut r = gen_assign_stmt(ast_field(nd, g_ast_a), ast_field(nd, g_ast_b))
        } else {
            if k == 14 {
                mut r = gen_return_stmt(ast_field(nd, g_ast_a))
            } else {
                if k == 23 {
                    mut r = gen_yield_stmt(ast_field(nd, g_ast_a))
                } else {
                    mut r = gen_stmt2(nd, k)
                }
            }
        }
    }
    mut r = 0
}
fn gen_block(nd: i64) (r: i64)
{
    let s: i64 = 0
    mut s = nd
    while s > 0 {
        let k: i64 = 0
        mut k = __mem_load(g_ast_kind + s * 8)
        if k == 20 {
            // STMTLIST: a = stmt, b = next
            let stmt: i64 = 0
            mut stmt = __mem_load(g_ast_a + s * 8)
            if stmt > 0 {
                mut r = gen_stmt(stmt)
            }
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut r = gen_stmt(s)
            mut s = 0
        }
    }
    mut r = 0
}

fn gen_else_patch(beq_pos: i64) (r: i64)
{
    mut r = patch_bcond(beq_pos, g_code_pos - beq_pos)
    mut r = 0
}

fn gen_end_patch(bend_pos: i64) (r: i64)
{
    mut r = patch_b(bend_pos, g_code_pos - bend_pos)
    mut r = 0
}

fn gen_if_with_else(beq_pos: i64, else_blk: i64) (r: i64)
{
    let bend_pos: i64 = 0
    mut bend_pos = g_code_pos
    mut r = gen_b(0)
    mut r = gen_else_patch(beq_pos)
    mut r = gen_block(else_blk)
    mut r = gen_end_patch(bend_pos)
    mut r = 0
}

fn gen_if_else(beq_pos: i64, else_blk: i64) (r: i64)
{
    if else_blk > 0 {
        mut r = gen_if_with_else(beq_pos, else_blk)
    } else {
        mut r = gen_else_patch(beq_pos)
    }
    mut r = 0
}

fn gen_if_cond(nd: i64) (r: i64)
{
    mut r = gen_expr(ast_field(nd, g_ast_a))
    mut r = gen_cmp(0, 31)
    mut r = 0
}

fn gen_if(nd: i64) (r: i64)
{
    let beq_pos: i64 = 0
    mut r = gen_if_cond(nd)
    mut beq_pos = g_code_pos
    mut r = gen_bcond(0, 8)
    mut r = gen_block(ast_field(nd, g_ast_b))
    mut r = gen_if_else(beq_pos, ast_field(nd, g_ast_c))
    mut r = 0
}

fn gen_while_back(loop_start: i64) (r: i64)
{
    mut r = gen_b(loop_start - g_code_pos)
    mut r = 0
}

fn gen_while_cond(nd: i64) (r: i64)
{
    mut r = gen_expr(ast_field(nd, g_ast_a))
    mut r = gen_cmp(0, 31)
    mut r = 0
}

fn gen_while_body(nd: i64, loop_start: i64) (r: i64)
{
    mut r = gen_block(ast_field(nd, g_ast_b))
    mut r = gen_while_back(loop_start)
    mut r = 0
}

fn gen_for(nd: i64) (r: i64)
{
    let loop_start: i64 = 0
    let beq_pos: i64 = 0
    let first_break: i64 = 0
    let first_cont: i64 = 0
    let var_name: i64 = 0
    let start_val: i64 = 0
    let end_val: i64 = 0
    let body: i64 = 0
    let saved_var_count: i64 = 0
    let var_off: i64 = 0
    mut var_name = ast_field(nd, g_ast_val)
    mut start_val = ast_field(nd, g_ast_a)
    mut end_val = ast_field(nd, g_ast_b)
    mut body = ast_field(nd, g_ast_c)
    mut saved_var_count = g_var_count
    mut var_off = g_var_count
    mut r = var_add(var_name, var_off)
    mut r = gen_expr(start_val)
    mut r = gen_stur(0, 29, 0 - (var_off + 1) * 8)
    mut loop_start = g_code_pos
    mut first_break = g_break_count
    mut first_cont = g_cont_count
    mut g_loop_depth = g_loop_depth + 1
    mut r = gen_ldur(0, 29, 0 - (var_off + 1) * 8)
    mut r = gen_push()
    if end_val > 0 {
        mut r = gen_expr(end_val)
    } else {
        mut r = gen_movz(0, 0)
    }
    mut r = gen_pop_x1()
    mut r = gen_cmp(1, 0)
    mut beq_pos = g_code_pos
    mut r = gen_bcond(10, 0)
    mut r = gen_block(body)
    // continue lands here: the loop variable still has to be incremented.
    mut r = loop_patch(g_cont_list, first_cont, g_cont_count, g_code_pos)
    mut r = gen_ldur(0, 29, 0 - (var_off + 1) * 8)
    mut r = gen_add_imm(0, 0, 1)
    mut r = gen_stur(0, 29, 0 - (var_off + 1) * 8)
    mut r = gen_b(loop_start - g_code_pos)
    mut r = loop_patch(g_break_list, first_break, g_break_count, g_code_pos)
    mut r = gen_else_patch(beq_pos)
    mut g_cont_count = first_cont
    mut g_break_count = first_break
    mut g_loop_depth = g_loop_depth - 1
    mut g_var_count = saved_var_count
    mut r = 0
}

fn gen_while(nd: i64) (r: i64)
{
    let loop_start: i64 = 0
    let beq_pos: i64 = 0
    let first_break: i64 = 0
    let first_cont: i64 = 0
    mut loop_start = g_code_pos
    mut first_break = g_break_count
    mut first_cont = g_cont_count
    mut g_loop_depth = g_loop_depth + 1
    mut r = gen_while_cond(nd)
    mut beq_pos = g_code_pos
    mut r = gen_bcond(0, 0)
    mut r = gen_while_body(nd, loop_start)
    mut r = loop_patch(g_cont_list, first_cont, g_cont_count, loop_start)
    mut r = loop_patch(g_break_list, first_break, g_break_count, g_code_pos)
    mut r = gen_else_patch(beq_pos)
    mut g_cont_count = first_cont
    mut g_break_count = first_break
    mut g_loop_depth = g_loop_depth - 1
    mut r = 0
}

// Patch a B.cond instruction at pos with new offset
fn patch_bcond(pos: i64, offset: i64) (r: i64)
{
    if g_target_isa == 1 {
        let rel: i64 = 0
        mut rel = offset - 6
        mut r = __byte_store(g_code, pos + 2, rel & 255)
        mut r = __byte_store(g_code, pos + 3, (rel >> 8) & 255)
        mut r = __byte_store(g_code, pos + 4, (rel >> 16) & 255)
        mut r = __byte_store(g_code, pos + 5, (rel >> 24) & 255)
    } else {
        let off19: i64 = 0
        let old_cond: i64 = 0
        mut off19 = (offset >> 2) & 524287
        mut old_cond = __byte_load(g_code, pos) & 15
        mut r = emit32_at(pos, 0x54000000 | (off19 << 5) | old_cond)
    }
    mut r = 0
}

// Patch a B instruction at pos with new offset
fn patch_b(pos: i64, offset: i64) (r: i64)
{
    if g_target_isa == 1 {
        let rel: i64 = 0
        mut rel = offset - 5
        mut r = __byte_store(g_code, pos + 1, rel & 255)
        mut r = __byte_store(g_code, pos + 2, (rel >> 8) & 255)
        mut r = __byte_store(g_code, pos + 3, (rel >> 16) & 255)
        mut r = __byte_store(g_code, pos + 4, (rel >> 24) & 255)
    } else {
        let off26: i64 = 0
        mut off26 = (offset >> 2) & 67108863
        mut r = emit32_at(pos, 0x14000000 | off26)
    }
    mut r = 0
}

// Emit a 32-bit value at a specific position (patching)
fn emit32_at(pos: i64, val: i64) (r: i64)
{
    __byte_store(g_code, pos, val & 255)
    __byte_store(g_code, pos + 1, (val >> 8) & 255)
    __byte_store(g_code, pos + 2, (val >> 16) & 255)
    __byte_store(g_code, pos + 3, (val >> 24) & 255)
    mut r = 0
}

// === Function code generator ===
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

fn gen_params(params: i64) (r: i64)
{
    let p: i64 = 0
    let reg: i64 = 0
    let pname: i64 = 0
    let pty: i64 = 0
    let pis_f64: i64 = 0
    mut reg = g_var_count
    mut p = params
    while p > 0 {
        mut pname = extract_name(p)
        if pname > 0 {
            if reg == 8 {
                mut r = compile_error("more than 8 parameters (not supported)", pname)
            }
            mut r = var_add(pname, reg)
            mut pty = extract_type(p)
            mut pis_f64 = is_f64_type(pty)
            mut r = var_type_add(pname, pis_f64)
            mut r = gen_stur(reg, 29, 0 - (reg + 1) * 8)
            mut reg = reg + 1
        }
        mut p = extract_next(p)
    }
    mut r = 0
}

fn gen_rets(rets: i64) (r: i64)
{
    let p: i64 = 0
    let pname: i64 = 0
    let off: i64 = 0
    mut p = rets
    while p > 0 {
        mut pname = extract_name(p)
        if pname > 0 {
            mut off = g_var_count
            mut r = var_add(pname, off)
        }
        mut p = extract_next(p)
    }
    mut r = 0
}

fn gen_retval(rets: i64) (r: i64)
{
    let p: i64 = 0
    let pname: i64 = 0
    let off: i64 = 0
    mut p = rets
    if p > 0 {
        mut pname = extract_name(p)
        if pname > 0 {
            mut off = var_lookup(pname)
            if off >= 0 {
                mut r = gen_ldur(0, 29, 0 - (off + 1) * 8)
            }
        }
    }
    mut r = 0
}
fn ast_field(nd: i64, field: i64) (r: i64)
{
    mut r = __mem_load(field + nd * 8)
}

// Function epilogue: restore frame and return.
// 1. ADD SP, SP, #4096  (deallocate the 4096-byte stack frame).
// 2. LDP X29, X30, [SP], #16  (restore FP and LR, post-index).
// 3. RET.
// Function epilogue.  The stack pointer is taken back from the frame
// pointer, not computed as SP + 4096: __alloca moves SP inside the
// function, and adding the frame size then left SP below the saved
// registers.
fn gen_epilogue() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_mov_reg(4, 5)
        mut r = x86_pop_reg(3)
        mut r = x86_pop_reg(5)
        mut r = x86_ret()
    } else {
        mut r = emit32(0x910003BF)
        mut r = gen_ldp_post(29, 30, 31, 2)
        mut r = gen_ret()
    }
    mut r = 0
}

// Function prologue: set up a 4096-byte stack frame.
// 1. STP X29, X30, [SP, #-16]!  (save FP and LR, pre-index).
// 2. MOV X29, SP  (set frame pointer).
// 3. SUB SP, SP, #4096  (allocate 4096 bytes for locals/spills).
// The 4096-byte frame accommodates up to 512 i64 locals.
fn gen_prologue() (r: i64)
{
    if g_target_isa == 1 {
        mut r = x86_push_reg(5)
        mut r = x86_push_reg(3)
        mut r = x86_mov_reg(5, 4)
        mut r = x86_sub_imm(4, 4096)
    } else {
        mut r = gen_stp_pre(29, 30, 31, 65534)
        mut r = gen_add_imm(29, 31, 0)
        mut r = gen_sub_imm(31, 31, 4096)
    }
    mut r = 0
}

fn gen_main_init() (r: i64)
{
    if g_target_isa == 1 {
        // x86-64: mmap syscall with args in RDI/RSI/RDX/R10/R8/R9
        mut r = x86_mov_imm(7, 0)          // RDI = 0 (addr)
        mut r = x86_mov_imm(6, 4096)       // RSI = 4096
        mut r = x86_mov_imm(11, 1)
        mut r = x86_shl_imm(11, 16)        // R11 = 0x10000
        mut r = x86_or_reg(6, 11)          // RSI = 69632
        mut r = x86_mov_imm(2, 3)          // RDX = 3 (PROT_RW)
        if g_target_os == 2 {
            // FreeBSD: mmap is 477 and MAP_ANON is 0x1000
            mut r = x86_mov_imm(10, T_MAP_FLAGS)
            mut r = x86_mov_imm(0, TSC_MMAP)
        } else {
            mut r = x86_mov_imm(10, 34)    // R10 = MAP_PRIVATE|MAP_ANONYMOUS (Linux)
            mut r = x86_mov_imm(0, 9)      // RAX = mmap syscall # (Linux x86-64)
        }
        mut r = x86_mov_imm(8, 0 - 1)      // R8 = -1 (fd)
        mut r = x86_mov_imm(9, 0)          // R9 = 0 (offset)
        mut r = x86_syscall()
        mut r = x86_mov_reg(3, 0)          // RBX = RAX (global base ptr)
    } else {
        mut r = gen_movz(0, 0)
        mut r = gen_movz(1, 4096)
        mut r = gen_movk(1, 1, 16)
        mut r = gen_movz(2, 3)
        mut r = gen_movz(3, T_MAP_FLAGS)
        mut r = emit32(0x92800004)
        mut r = gen_movz(5, 0)
        if g_target_os == 0 {
            mut r = gen_movz(16, TSC_MMAP)
            mut r = emit32(0xD4001001)
        } else {
            mut r = gen_movz(8, TSC_MMAP)
            mut r = emit32(0xD4000001)
        }
        mut r = gen_mov(19, 0)
    }
    mut r = 0
}


fn gen_glob_init() (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < g_glob_count {
        let val: i64 = 0
        mut val = __mem_load(g_glob_val + i * 8)
        if val != 0 {
            mut r = gen_movz(0, val & 65535)
            if (val >> 16) != 0 {
                mut r = gen_movk(0, (val >> 16) & 65535, 16)
            }
            if (val >> 32) != 0 {
                mut r = gen_movk(0, (val >> 32) & 65535, 32)
            }
            if (val >> 48) != 0 {
                mut r = gen_movk(0, (val >> 48) & 65535, 48)
            }
            mut r = gen_str(0, 19, i)
        }
        mut i = i + 1
    }
    mut r = 0
}

fn gen_str_const_init() (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < g_str_const_count {
        let soff: i64 = 0
        let saddr: i64 = 0
        mut soff = g_glob_count + i
        mut saddr = __mem_load(g_str_const + i * 8)
        mut r = gen_movz(0, saddr & 65535)
        mut r = gen_movk(0, (saddr >> 16) & 65535, 16)
        mut r = gen_movk(0, (saddr >> 32) & 65535, 32)
        mut r = gen_str(0, 19, soff)
        mut i = i + 1
    }
    mut r = 0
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

// A program compiled for Linux x86-64 gets its host syscall globals
// rewritten at startup only when it declares the full set of runtime
// globals this compiler itself uses.  The globals are found by name; the
// old test (more than 80 globals, fixed slot numbers) overwrote unrelated
// globals in any large program, including this compiler once its own
// globals moved.
fn is_host_runtime_program() (r: i64)
{
    mut r = 1
    if glob_lookup("SC_WRITE") < 0 { mut r = 0 }
    if glob_lookup("SC_READ") < 0 { mut r = 0 }
    if glob_lookup("SC_OPEN") < 0 { mut r = 0 }
    if glob_lookup("SC_CLOSE") < 0 { mut r = 0 }
    if glob_lookup("SC_MMAP") < 0 { mut r = 0 }
    if glob_lookup("SC_EXIT") < 0 { mut r = 0 }
    if glob_lookup("g_target_os") < 0 { mut r = 0 }
    if glob_lookup("T_MAP_FLAGS") < 0 { mut r = 0 }
}

// Emit x86-64 code that stores val into the global called name (RBX holds
// the global base).  Does nothing when the global does not exist.
fn gen_host_glob_patch(name: i64, val: i64) (r: i64)
{
    let goff: i64 = 0
    mut goff = glob_lookup(name)
    if goff >= 0 {
        mut r = x86_mov_imm(0, val)
        mut r = x86_store_reg(0, 3, goff * 8)
    }
    mut r = 0
}

fn gen_func_body(name: i64, params: i64, rets: i64, body: i64, is_main: i64) (r: i64)
{
    let is_main_fn: i64 = 0
    mut r = fn_add(name, g_code_pos)
    // If this is a graph program, store the first function's offset
    if g_graph_count > 0 {
        if g_graph_fn_off < 0 {
            mut g_graph_fn_off = g_code_pos
        }
    }
    mut g_var_count = 0
    mut g_stack_depth = 0
    mut r = gen_prologue()
    mut r = gen_params(params)
    mut r = gen_rets(rets)
    mut is_main_fn = my_str_eq(name, "main")
    if is_main_fn == 1 {
            mut r = gen_main_init()
            mut r = gen_glob_init()
            if g_target_os == 1 {
                if g_target_isa == 1 {
                    if is_host_runtime_program() == 1 {
                        mut r = gen_host_glob_patch("SC_WRITE", 1)
                        mut r = gen_host_glob_patch("SC_READ", 0)
                        mut r = gen_host_glob_patch("SC_OPEN", 2)
                        mut r = gen_host_glob_patch("SC_CLOSE", 3)
                        mut r = gen_host_glob_patch("SC_MMAP", 9)
                        mut r = gen_host_glob_patch("SC_EXIT", 60)
                        mut r = gen_host_glob_patch("SC_UNLINK", 87)
                        mut r = gen_host_glob_patch("g_target_os", 1)
                        mut r = gen_host_glob_patch("T_MAP_FLAGS", 34)
                    }
                }
            }
        }
    mut r = gen_block(body)
    if rets > 0 {
        let last_stmt: i64 = 0
        let last_kind: i64 = 0
        let ret_name: i64 = 0
        let ret_off: i64 = 0
        mut ret_name = extract_name(rets)
        mut ret_off = var_lookup(ret_name)
        if ret_off >= 0 {
            mut last_stmt = find_last_stmt(body)
            if last_stmt > 0 {
                mut last_kind = __mem_load(g_ast_kind + last_stmt * 8)
                if last_kind != 14 {
                    if last_kind != 10 {
                        if last_kind != 9 {
                            if last_kind != 12 {
                                if last_kind != 11 {
                                    if last_kind != 13 {
                                        if last_kind != 17 {
                                            if last_kind != 15 {
                                                if last_kind != 16 {
                                                    // gen_block has just run this
                                                    // expression as the last statement
                                                    // and its value is still in X0.
                                                    // Evaluating it again here ran its
                                                    // side effects twice: a function that
                                                    // ended in println(x) printed twice.
                                                    // A nested block (20) and yield (23)
                                                    // leave no value; they keep the 0
                                                    // that gen_expr produced for them.
                                                    if last_kind == 20 {
                                                        mut r = gen_movz(0, 0)
                                                    }
                                                    if last_kind == 23 {
                                                        mut r = gen_movz(0, 0)
                                                    }
                                                    mut r = gen_stur(0, 29, 0 - (ret_off + 1) * 8)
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
    mut r = gen_retval(rets)
    if is_main_fn == 1 {
        if rets == 0 {
            // main without a result: the exit status is 0, not whatever
            // X0 last held.
            mut r = gen_movz(0, 0)
        }
    }
    if is_main_fn == 1 {
        if g_exec_elf == 1 {
            if g_target_isa == 1 {
                mut r = x86_push_reg(0)
                mut r = x86_pop_reg(7)
                if g_target_os == 1 {
                    mut r = x86_mov_imm(0, 60)
                } else {
                    mut r = x86_mov_imm(0, 1)
                }
                mut r = x86_syscall()
            } else {
                if g_target_os == 1 {
                    mut r = gen_movz(8, 93)
                    mut r = emit32(0xD4000001)
                } else {
                    if g_target_os == 2 {
                        // FreeBSD: exit is 1, number in X8, svc #0
                        mut r = gen_movz(8, 1)
                        mut r = emit32(0xD4000001)
                    } else {
                        mut r = gen_movz(16, 1)
                        mut r = emit32(0xD4001001)
                    }
                }
            }
        }
    }
    mut r = gen_epilogue()
    mut r = 0
}

fn gen_func(nd: i64) (r: i64)
{
    let name: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let body: i64 = 0
    let kind: i64 = 0
    mut kind = ast_field(nd, g_ast_kind)
    mut name = ast_field(nd, g_ast_val)
    mut params = ast_field(nd, g_ast_a)
    mut rets = ast_field(nd, g_ast_b)
    mut body = ast_field(nd, g_ast_c)
    if kind == 24 {
        mut g_is_coro = 1
        mut r = gen_coro_body(name, params, rets, body)
        mut g_is_coro = 0
    } else {
        mut g_is_coro = 0
        mut r = gen_func_body(name, params, rets, body, 0)
    }
    mut r = 0
}

fn gen_coro_params(params: i64) (r: i64)
{
    let p: i64 = 0
    let reg: i64 = 0
    let pname: i64 = 0
    mut reg = g_var_count
    mut p = params
    while p > 0 {
        mut pname = extract_name(p)
        if pname > 0 {
            mut r = var_add(pname, reg)
            mut r = gen_ldur(0, 20, 64 + reg * 8)
            mut r = gen_stur(0, 29, 0 - (reg + 1) * 8)
            mut reg = reg + 1
        }
        mut p = extract_next(p)
    }
    mut r = 0
}

fn gen_coro_body(name: i64, params: i64, rets: i64, body: i64) (r: i64)
{
    mut r = fn_add_coro(name, g_code_pos)
    mut g_var_count = 0
    mut g_stack_depth = 0
    mut r = gen_prologue()
    mut r = gen_mov(20, 0)
    mut r = gen_coro_params(params)
    mut r = gen_rets(rets)
    mut r = gen_block(body)
    mut r = gen_movz(0, 0)
    mut r = gen_stur(0, 20, 40)
    mut r = gen_movz(0, 1)
    mut r = gen_stur(0, 20, 32)
    if g_target_isa == 1 {
        mut r = x86_mov_reg(x86_reg(2), x86_reg(31))
        mut r = x86_load_reg(x86_reg(3), x86_reg(20), 16)
        mut r = x86_mov_reg(x86_reg(31), x86_reg(3))
        mut r = x86_load_reg(x86_reg(29), x86_reg(20), 56)
        mut r = x86_load_reg(x86_reg(0), x86_reg(20), 40)
        mut r = x86_load_reg(x86_reg(2), x86_reg(20), 24)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xE2)
    } else {
        mut r = gen_mov_sp(2, 31)
        mut r = gen_ldur(3, 20, 16)
        mut r = gen_mov_sp(31, 3)
        mut r = gen_ldur(29, 20, 56)
        mut r = gen_ldur(0, 20, 40)
        mut r = gen_ldur(2, 20, 24)
        mut r = emit32(0xD65F0040)
    }
    mut r = 0
}
// Generate code for graph main { source |> f |> sink }
// Check if a URI starts with a given prefix.
fn uri_starts_with(uri: i64, prefix: i64) (r: i64)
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

// Parse port number from a URI string starting at the given offset.
fn uri_parse_port(uri: i64, start: i64) (r: i64)
{
    let port: i64 = 0
    mut port = 0
    let c: i64 = 0
    mut c = __byte_load(uri, start)
    while c >= 48 {
        if c <= 57 {
            mut port = port * 10 + (c - 48)
            mut start = start + 1
            mut c = __byte_load(uri, start)
        } else {
            mut c = 0
        }
    }
    mut r = port
}

// Build sockaddr_in (16 bytes) on the stack at [FP+offset].
// port and addr are compile-time constants.
fn gen_build_sockaddr(fp_offset: i64, port: i64, addr: i64) (r: i64)
{
    mut r = gen_movz(1, 0)
    mut r = gen_stur(1, 29, fp_offset)
    mut r = gen_stur(1, 29, fp_offset + 8)
    let val: i64 = 0
    mut val = (addr << 32) | ((port & 255) << 24) | (((port >> 8) & 255) << 16) | 2
    mut r = gen_movz(1, val & 65535)
    if (val >> 16) != 0 {
        mut r = gen_movk(1, (val >> 16) & 65535, 16)
    }
    if (val >> 32) != 0 {
        mut r = gen_movk(1, (val >> 32) & 65535, 32)
    }
    if (val >> 48) != 0 {
        mut r = gen_movk(1, (val >> 48) & 65535, 48)
    }
    mut r = gen_stur(1, 29, fp_offset)
    mut r = 0
}




fn gen_file_source() (r: i64)
{
    mut r = gen_ldur(0, 29, 0 - 96)
    mut r = gen_movz(1, 0)
    mut r = gen_cmp(0, 1)
    let skip_fo: i64 = 0
    mut skip_fo = g_code_pos
    mut r = gen_bcond(1, 0)
    let fidx: i64 = 0
    let fadr: i64 = 0
    mut fidx = str_const_add(g_pos)
    // Linux aarch64 has no open(); openat(AT_FDCWD, path, flags, mode)
    // takes the directory fd as a first argument.
    mut r = gen_open_dirfd()
    mut fadr = g_code_pos
    if g_target_isa == 1 {
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x05)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
    } else {
        mut r = emit32(0x10000000)
    }
    mut r = str_adr_patch_add(fadr, fidx)
    mut r = gen_movz(1, 5)
    mut r = gen_add(0, 0, 1)
    mut r = gen_push()
    mut r = gen_movz(0, 0)
    mut r = gen_push()
    mut r = gen_movz(0, 0)
    mut r = gen_push()
    mut r = gen_open_syscall()
    mut r = gen_stur(0, 29, 0 - 96)
    mut r = patch_bcond(skip_fo, g_code_pos - skip_fo)
    mut r = gen_ldur(0, 29, 0 - 96)
    mut r = gen_push()
    mut r = gen_mov(0, 29)
    mut r = gen_sub_imm(0, 0, 104)
    mut r = gen_push()
    mut r = gen_movz(0, 8)
    mut r = gen_push()
    mut r = gen_socket_syscall(3, 63, 0, 3, 3)
    let eof_pos: i64 = 0
    mut r = gen_movz(1, 0)
    mut r = gen_cmp(0, 1)
    mut eof_pos = g_code_pos
    mut r = gen_bcond(13, 0)
    mut r = gen_ldur(0, 29, 0 - 104)
    mut r = gen_stur(0, 29, 0 - 136)
    mut r = patch_bcond(eof_pos, g_code_pos - eof_pos)
    mut r = 0
}

// open() for graph file: sources and sinks.  gen_open_dirfd is emitted
// before the path, flags and mode are pushed; gen_open_syscall after.
fn gen_open_dirfd() (r: i64)
{
    if g_target_os == 1 {
        if g_target_isa == 0 {
            // MOVN X0, #99  ->  X0 = -100 (AT_FDCWD)
            mut r = emit32(0x92800C60)
            mut r = gen_push()
        }
    }
    mut r = 0
}

fn gen_open_syscall() (r: i64)
{
    let nargs: i64 = 0
    mut nargs = 3
    if g_target_os == 1 {
        if g_target_isa == 0 {
            mut nargs = 4
        }
    }
    // open: macOS=5, Linux_x86=2, FreeBSD=5; Linux_a64 openat=56
    mut r = gen_socket_syscall(5, 56, 2, 5, nargs)
    mut r = 0
}

fn gen_file_sink() (r: i64)
{
    mut r = gen_stur(0, 29, 0 - 120)
    mut r = gen_ldur(0, 29, 0 - 112)
    mut r = gen_movz(1, 0)
    mut r = gen_cmp(0, 1)
    let skip_fout: i64 = 0
    mut skip_fout = g_code_pos
    mut r = gen_bcond(1, 0)
    let sidx: i64 = 0
    let sadr: i64 = 0
    mut sidx = str_const_add(g_size)
    // Linux aarch64 has no open(); openat(AT_FDCWD, path, flags, mode)
    // takes the directory fd as a first argument.
    mut r = gen_open_dirfd()
    mut sadr = g_code_pos
    if g_target_isa == 1 {
        mut r = emit_byte(0x48)
        mut r = emit_byte(0x8D)
        mut r = emit_byte(0x05)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
        mut r = emit_byte(0)
    } else {
        mut r = emit32(0x10000000)
    }
    mut r = str_adr_patch_add(sadr, sidx)
    mut r = gen_movz(1, 5)
    mut r = gen_add(0, 0, 1)
    mut r = gen_push()
    // O_WRONLY|O_CREAT|O_TRUNC: 0x241 on Linux, 0x601 on macOS and FreeBSD
    // (0x241 there is O_WRONLY|O_CREAT|O_ASYNC: an old file kept its tail).
    if g_target_os == 1 {
        mut r = gen_movz(0, 577)
    } else {
        mut r = gen_movz(0, 1537)
    }
    mut r = gen_push()
    mut r = gen_movz(0, 420)
    mut r = gen_push()
    mut r = gen_open_syscall()
    mut r = gen_stur(0, 29, 0 - 112)
    mut r = patch_bcond(skip_fout, g_code_pos - skip_fout)
    mut r = gen_ldur(0, 29, 0 - 112)
    mut r = gen_push()
    mut r = gen_mov(0, 29)
    mut r = gen_sub_imm(0, 0, 120)
    mut r = gen_push()
    mut r = gen_movz(0, 8)
    mut r = gen_push()
    mut r = gen_socket_syscall(4, 64, 1, 4, 3)
    mut r = 0
}

// Generate code for the graph source.
// g_pos holds the source URI (reused global, set during parse_graph).
fn gen_graph_source() (r: i64)
{
    if g_pos == 0 {
        mut r = gen_ldur(0, 29, 0 - 8)
    } else {
        if uri_starts_with(g_pos, "tcp-listen:") == 1 {
            let port: i64 = 0
            mut port = uri_parse_port(g_pos, 11)
            mut r = gen_ldur(0, 29, 0 - 24)
            mut r = gen_movz(1, 0)
            mut r = gen_cmp(0, 1)
            let skip_listen: i64 = 0
            mut skip_listen = g_code_pos
            mut r = gen_bcond(0, 0)
            mut r = gen_movz(0, 2)
            mut r = gen_push()
            mut r = gen_movz(0, 1)
            mut r = gen_push()
            mut r = gen_movz(0, 0)
            mut r = gen_push()
            mut r = gen_socket_syscall(97, 198, 41, 97, 3)
            mut r = gen_stur(0, 29, 0 - 24)
            mut r = gen_build_sockaddr(0 - 48, port, 0)
            mut r = gen_ldur(0, 29, 0 - 24)
            mut r = gen_push()
            mut r = gen_mov(0, 29)
            mut r = gen_add_imm(0, 0, 0 - 48)
            mut r = gen_push()
            mut r = gen_movz(0, 16)
            mut r = gen_push()
            mut r = gen_socket_syscall(104, 200, 49, 104, 3)
            mut r = gen_ldur(0, 29, 0 - 24)
            mut r = gen_push()
            mut r = gen_movz(0, 128)
            mut r = gen_push()
            mut r = gen_socket_syscall(106, 201, 50, 106, 2)
            mut r = patch_bcond(skip_listen, g_code_pos - skip_listen)
            mut r = gen_movz(0, 1)
            mut r = gen_stur(0, 29, 0 - 24)
            mut r = gen_ldur(0, 29, 0 - 32)
            mut r = gen_movz(1, 0)
            mut r = gen_cmp(0, 1)
            let skip_accept: i64 = 0
            mut skip_accept = g_code_pos
            mut r = gen_bcond(0, 0)
            mut r = gen_ldur(0, 29, 0 - 24)
            mut r = gen_push()
            mut r = gen_movz(0, 0)
            mut r = gen_push()
            mut r = gen_push()
            mut r = gen_socket_syscall(30, 202, 43, 30, 3)
            mut r = gen_stur(0, 29, 0 - 32)
            mut r = patch_bcond(skip_accept, g_code_pos - skip_accept)
            mut r = gen_ldur(0, 29, 0 - 32)
            mut r = gen_push()
            mut r = gen_mov(0, 29)
            mut r = gen_add_imm(0, 0, 0 - 56)
            mut r = gen_push()
            mut r = gen_movz(0, 8)
            mut r = gen_push()
            mut r = gen_movz(0, 0)
            mut r = gen_push()
            // two more zero arguments (address, address length) for recvfrom/sendto;
            // X0 is still 0 from the flags argument pushed just above
            mut r = gen_push()
            mut r = gen_push()
            mut r = gen_socket_syscall(29, 207, 45, 29, 6)
            mut r = gen_ldur(0, 29, 0 - 56)
        } else {
            if uri_starts_with(g_pos, "tcp:") == 1 {
                let port: i64 = 0
                mut port = uri_parse_port(g_pos, 4)
                mut r = gen_ldur(0, 29, 0 - 24)
                mut r = gen_movz(1, 0)
                mut r = gen_cmp(0, 1)
                let skip_conn: i64 = 0
                mut skip_conn = g_code_pos
                mut r = gen_bcond(0, 0)
                mut r = gen_movz(0, 2)
                mut r = gen_push()
                mut r = gen_movz(0, 1)
                mut r = gen_push()
                mut r = gen_movz(0, 0)
                mut r = gen_push()
                mut r = gen_socket_syscall(97, 198, 41, 97, 3)
                mut r = gen_stur(0, 29, 0 - 24)
                mut r = gen_build_sockaddr(0 - 40, port, 2130706433)
                mut r = gen_ldur(0, 29, 0 - 24)
                mut r = gen_push()
                mut r = gen_mov(0, 29)
                mut r = gen_add_imm(0, 0, 0 - 40)
                mut r = gen_push()
                mut r = gen_movz(0, 16)
                mut r = gen_push()
                mut r = gen_socket_syscall(98, 203, 42, 98, 3)
                mut r = patch_bcond(skip_conn, g_code_pos - skip_conn)
                mut r = gen_movz(0, 1)
                mut r = gen_stur(0, 29, 0 - 24)
                mut r = gen_ldur(0, 29, 0 - 24)
                mut r = gen_push()
                mut r = gen_mov(0, 29)
                mut r = gen_add_imm(0, 0, 0 - 48)
                mut r = gen_push()
                mut r = gen_movz(0, 8)
                mut r = gen_push()
                mut r = gen_movz(0, 0)
                mut r = gen_push()
                // two more zero arguments (address, address length) for recvfrom/sendto;
                // X0 is still 0 from the flags argument pushed just above
                mut r = gen_push()
                mut r = gen_push()
                mut r = gen_socket_syscall(29, 207, 45, 29, 6)
                mut r = gen_ldur(0, 29, 0 - 48)
            } else {
                if uri_starts_with(g_pos, "file:") == 1 {
                    mut r = gen_file_source()
                } else {
                    mut r = gen_ldur(0, 29, 0 - 8)
                }
            }
        }
    }
    mut r = 0
}

// Generate code for the graph sink.
// g_tok_idx holds the sink URI (reused global, set during parse_graph).
fn gen_graph_sink() (r: i64)
{
    if g_size == 0 {
        mut r = gen_push()
        if g_target_isa != 1 {
            mut r = emit32(0x910003E3)
        }
        mut g_call_name = "println"
        mut r = gen_print_int_builtin(1)
    } else {
        if uri_starts_with(g_size, "tcp:") == 1 {
            let port: i64 = 0
            mut port = uri_parse_port(g_size, 4)
            mut r = gen_ldur(0, 29, 0 - 64)
            mut r = gen_movz(1, 0)
            mut r = gen_cmp(0, 1)
            let skip_conn: i64 = 0
            mut skip_conn = g_code_pos
            mut r = gen_bcond(0, 0)
            mut r = gen_movz(0, 2)
            mut r = gen_push()
            mut r = gen_movz(0, 1)
            mut r = gen_push()
            mut r = gen_movz(0, 0)
            mut r = gen_push()
            mut r = gen_socket_syscall(97, 198, 41, 97, 3)
            mut r = gen_stur(0, 29, 0 - 64)
            mut r = gen_build_sockaddr(0 - 80, port, 2130706433)
            mut r = gen_ldur(0, 29, 0 - 64)
            mut r = gen_push()
            mut r = gen_mov(0, 29)
            mut r = gen_add_imm(0, 0, 0 - 80)
            mut r = gen_push()
            mut r = gen_movz(0, 16)
            mut r = gen_push()
            mut r = gen_socket_syscall(98, 203, 42, 98, 3)
            mut r = patch_bcond(skip_conn, g_code_pos - skip_conn)
            mut r = gen_movz(0, 1)
            mut r = gen_stur(0, 29, 0 - 64)
            mut r = gen_stur(0, 29, 0 - 88)
            mut r = gen_ldur(0, 29, 0 - 64)
            mut r = gen_push()
            mut r = gen_mov(0, 29)
            mut r = gen_add_imm(0, 0, 0 - 88)
            mut r = gen_push()
            mut r = gen_movz(0, 8)
            mut r = gen_push()
            mut r = gen_movz(0, 0)
            mut r = gen_push()
            // two more zero arguments (address, address length) for recvfrom/sendto;
            // X0 is still 0 from the flags argument pushed just above
            mut r = gen_push()
            mut r = gen_push()
            mut r = gen_socket_syscall(133, 206, 44, 133, 6)
        } else {
            if uri_starts_with(g_size, "file:") == 1 {
                mut r = gen_file_sink()
            } else {
                mut r = gen_push()
                if g_target_isa != 1 {
                    mut r = emit32(0x910003E3)
                }
                mut g_call_name = "println"
                mut r = gen_print_int_builtin(1)
            }
        }
    }
    mut r = 0
}

fn gen_graph() (r: i64)
{
    let bi: i64 = 0
    let block_start: i64 = 0
    let block_end: i64 = 0
    // Register main function
    mut r = fn_add("main", g_code_pos)
    // Prologue (once for all blocks)
    mut r = gen_prologue()
    mut r = gen_main_init()
    mut r = gen_glob_init()
    mut g_stack_depth = 0
    // Process each graph block sequentially
    mut bi = 0
    while bi < g_graph_block_count {
        mut g_pos = __mem_load(g_graph_src_uris + bi * 8)
        mut g_size = __mem_load(g_graph_sink_uris + bi * 8)
        mut block_start = __mem_load(g_graph_block_starts + bi * 8)
        if bi + 1 < g_graph_block_count {
            mut block_end = __mem_load(g_graph_block_starts + (bi + 1) * 8)
        } else {
            mut block_end = g_graph_count
        }
        mut r = gen_graph_block(block_start, block_end)
        mut bi = bi + 1
    }
    // Exit for --exec mode (once, after all blocks)
    if g_exec_elf == 1 {
        if g_target_isa == 1 {
            mut r = x86_push_reg(0)
            mut r = x86_pop_reg(7)
            if g_target_os == 1 {
                mut r = x86_mov_imm(0, 60)
            } else {
                mut r = x86_mov_imm(0, 1)
            }
            mut r = x86_syscall()
        } else {
            if g_target_os == 1 {
                mut r = gen_movz(8, 93)
                mut r = emit32(0xD4000001)
            } else {
                if g_target_os == 2 {
                    // FreeBSD: exit is 1, number in X8, svc #0
                    mut r = gen_movz(8, 1)
                    mut r = emit32(0xD4000001)
                } else {
                    mut r = gen_movz(16, 1)
                    mut r = emit32(0xD4001001)
                }
            }
        }
    }
    // Transform CALLs are patched by patch_calls() via the patch table
    mut r = gen_epilogue()
    mut r = 0
}

// Generate code for a single graph block (inline in main)
// Each stage of a graph block owns one 8-byte slot in main's frame, so
// that two closure stages (or two coroutine stages) no longer share state:
//   closure address of stage k:  [FP - (1024 + 8*k)]
//   coroutine handle of stage k: [FP - (2048 + 8*k)]
// k is the stage's index within its block.  gen_graph_block rejects blocks
// with more than GRAPH_MAX_STAGES stages, which keeps both areas inside
// the 4096-byte frame and apart from the fixed slots at FP-8 .. FP-248.
fn graph_closure_slot(k: i64) (r: i64)
{
    mut r = 0 - (1024 + k * 8)
}

fn graph_coro_slot(k: i64) (r: i64)
{
    mut r = 0 - (2048 + k * 8)
}

fn gen_graph_closure_call(slot: i64) (r: i64)
{
    // X0 = data value (from loop). Save it to a temp stack slot.
    mut r = gen_stur(0, 29, 0 - 168)
    // Load this stage's closure address
    mut r = gen_ldur(0, 29, slot)
    // Push closure addr (will become X0 after pop_args)
    mut r = gen_push()
    // Load data value back
    mut r = gen_ldur(0, 29, 0 - 168)
    // Push data value (will become X1 after pop_args)
    mut r = gen_push()
    // Pop: X1=data (top), X0=closure_addr (bottom)
    mut r = gen_pop_args(2)
    // Now X0=closure_addr, X1=data_value
    mut r = gen_caller_save()
    mut r = gen_mov(17, 0)
    mut r = gen_mov(0, 1)
    // BLR X17
    if g_target_isa == 1 {
        mut r = emit_byte(0x41)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xD2)
    } else {
        mut r = emit32(0xD63F0220)
    }
    mut r = gen_call_finish()
    mut r = 0
}

fn graph_is_reduce(tt: i64) (r: i64)
{
    mut r = 0
    if tt == 3 { mut r = 1 }
    if tt == 6 { mut r = 1 }
}

fn gen_graph_reduce_closure_call(slot: i64) (r: i64)
{
    mut r = gen_stur(0, 29, 0 - 168)
    mut r = gen_ldur(0, 29, slot)
    mut r = gen_push()
    mut r = gen_ldur(0, 29, 0 - 168)
    mut r = gen_push()
    mut r = gen_ldur(0, 29, 0 - 152)
    mut r = gen_push()
    mut r = gen_pop_args(3)
    mut r = gen_caller_save()
    mut r = gen_mov(17, 0)
    mut r = gen_mov(0, 1)
    mut r = gen_mov(1, 2)
    if g_target_isa == 1 {
        mut r = emit_byte(0x41)
        mut r = emit_byte(0xFF)
        mut r = emit_byte(0xD2)
    } else {
        mut r = emit32(0xD63F0220)
    }
    mut r = gen_call_finish()
    mut r = 0
}

fn gen_graph_closure_dispatch(ttype: i64, loop_start: i64, slot: i64) (r: i64)
{
    if ttype == 4 {
        mut r = gen_graph_closure_call(slot)
    }
    if ttype == 5 {
        mut r = gen_graph_closure_call(slot)
        mut r = gen_movz(1, 0)
        mut r = gen_cmp(0, 1)
        mut r = gen_bcond(0, loop_start - g_code_pos)
        mut r = gen_ldur(0, 29, 0 - 168)
    }
    if ttype == 6 {
        mut r = gen_graph_reduce_closure_call(slot)
        mut r = gen_stur(0, 29, 0 - 152)
    }
    mut r = 0
}

fn gen_graph_block(block_start: i64, block_end: i64) (r: i64)
{
    let loop_start: i64 = 0
    let cond_pos: i64 = 0
    let i: i64 = 0
    let fname: i64 = 0
    let graph_call_pos: i64 = 0
    let rel: i64 = 0
    let off26: i64 = 0
    let gi: i64 = 0
    let gname: i64 = 0
    let has_reduce: i64 = 0
    let ttype: i64 = 0
    let tname2: i64 = 0
    // graph_closure_slot and graph_coro_slot give stage k the slots
    // fp-(1024+8k) and fp-(2048+8k) of main's 4096-byte frame, so one
    // block has room for 128 stages.
    if block_end - block_start > 128 {
        mut r = compile_error("more than 128 stages in one graph block", 0)
    }
    // Initialize file fd slots to 0 (lazy init sentinel)
    mut r = gen_movz(0, 0)
    mut r = gen_stur(0, 29, 0 - 96)
    mut r = gen_stur(0, 29, 0 - 112)
    mut r = gen_stur(0, 29, 0 - 24)
    mut r = gen_stur(0, 29, 0 - 32)
    mut r = gen_stur(0, 29, 0 - 64)
    // Initialize reduce accumulator if any reduce transform exists
    mut has_reduce = 0
    mut i = block_start
    while i < block_end {
        if graph_is_reduce(__mem_load(g_graph_types + i * 8)) == 1 {
            mut has_reduce = 1
        }
        mut i = i + 1
    }
    if has_reduce == 1 {
        let first_reduce: i64 = 0
        mut i = block_start
        while i < block_end {
            if graph_is_reduce(__mem_load(g_graph_types + i * 8)) == 1 {
                mut first_reduce = __mem_load(g_graph_reduces + i * 8)
            }
            mut i = i + 1
        }
        mut r = gen_movz(0, first_reduce)
        mut r = gen_stur(0, 29, 0 - 152)
    }
    // Initialize coro states for coro transforms
    mut i = block_start
    while i < block_end {
        let tname: i64 = 0
        mut tname = __mem_load(g_graph_transforms + i * 8)
        if __mem_load(g_graph_types + i * 8) < 4 {
            if fn_is_coro(tname) == 1 {
            if fn_lookup(tname) >= 0 {
                let adr_pos2: i64 = 0
                mut adr_pos2 = g_code_pos
                if g_target_isa == 1 {
                    // LEA RAX, [RIP + rel32]: the coroutine's address, not
                    // its offset in the code buffer
                    let xoff2: i64 = 0
                    mut xoff2 = fn_lookup(tname) - (adr_pos2 + 7)
                    mut r = emit_byte(0x48)
                    mut r = emit_byte(0x8D)
                    mut r = emit_byte(0x05)
                    mut r = emit_byte(xoff2 & 255)
                    mut r = emit_byte((xoff2 >> 8) & 255)
                    mut r = emit_byte((xoff2 >> 16) & 255)
                    mut r = emit_byte((xoff2 >> 24) & 255)
                } else {
                    mut r = emit32(0x10000000)
                    let aoff2: i64 = 0
                    mut aoff2 = fn_lookup(tname) - adr_pos2
                    mut r = emit32_at(adr_pos2, 0x10000000 | ((aoff2 & 3) << 29) | (((aoff2 >> 2) & 524287) << 5))
                }
                mut r = gen_push()
                mut r = gen_coro_create_builtin(1)
                mut r = gen_stur(0, 29, graph_coro_slot(i - block_start))
            }
        }
        }
        mut i = i + 1
    }
    // Emit closure functions once before the loop, store addresses in stack slots
    let cl_nd5: i64 = 0
    let cl_v3: i64 = 0
    let cl_a3: i64 = 0
    let cl_b3: i64 = 0
    mut i = block_start
    while i < block_end {
        if __mem_load(g_graph_types + i * 8) >= 4 {
            mut cl_nd5 = __mem_load(g_graph_closures + i * 8)
            mut cl_v3 = ast_field(cl_nd5, g_ast_val)
            mut cl_a3 = ast_field(cl_nd5, g_ast_a)
            mut cl_b3 = ast_field(cl_nd5, g_ast_b)
            mut r = gen_closure(cl_v3, cl_a3, cl_b3)
            mut r = gen_stur(0, 29, graph_closure_slot(i - block_start))
        }
        mut i = i + 1
    }
    // Loop: infinite stream processing (break on source exhaustion)
    // The stages run as calls, so no break or continue statement is
    // generated inside this loop and it keeps no list of them.
    mut loop_start = g_code_pos
    // No condition at top - unconditional loop with break
    mut cond_pos = 0
        // Body: val = source data
    mut r = gen_graph_source()
    // Check if source returned <= 0 (connection closed / EOF)
    // If so, break out of the loop
    mut r = gen_movz(1, 0)
    mut r = gen_cmp(0, 1)
    let src_break_pos: i64 = 0
    mut src_break_pos = g_code_pos
    mut r = gen_bcond(13, 0)
    // Load data value from stack slot (stored by gen_file_source)
    mut r = gen_ldur(0, 29, 0 - 136)
    // Apply transforms
    mut i = block_start
    while i < block_end {
        let ttype: i64 = 0
        let tname2: i64 = 0
        mut ttype = __mem_load(g_graph_types + i * 8)
        mut tname2 = __mem_load(g_graph_transforms + i * 8)
        if ttype >= 4 {
            mut r = gen_graph_closure_dispatch(ttype, loop_start, graph_closure_slot(i - block_start))
        } else {
        if fn_is_coro(tname2) == 1 {
            let coro_done_pos: i64 = 0
            // Resume this stage's own coroutine; keep its value in X22
            // across the done check.
            mut r = gen_ldur(0, 29, graph_coro_slot(i - block_start))
            mut r = gen_push()
            mut r = gen_coro_resume_builtin(1)
            mut r = gen_mov(22, 0)
            mut r = gen_ldur(0, 29, graph_coro_slot(i - block_start))
            mut r = gen_push()
            mut r = gen_coro_done_builtin(1)
            mut r = gen_movz(1, 0)
            mut r = gen_cmp(0, 1)
            mut coro_done_pos = g_code_pos
            mut r = gen_bcond(1, 0)
            mut r = patch_bcond(coro_done_pos, loop_start - coro_done_pos)
            // The coroutine's value is the pipeline value for the stages
            // (and the sink) that follow.
            mut r = gen_mov(0, 22)
        } else {
        if ttype == 2 {
            // filter(pred): call pred, if 0 skip to loop start
            mut r = gen_stur(0, 29, 0 - 144)
            mut r = gen_push()
            mut r = gen_pop_args(1)
            mut r = gen_caller_save()
            mut g_call_name = __mem_load(g_graph_transforms + i * 8)
            mut r = gen_extern_call()
            mut r = gen_call_finish()
            mut r = gen_movz(1, 0)
            mut r = gen_cmp(0, 1)
            mut r = gen_bcond(0, loop_start - g_code_pos)
            mut r = gen_ldur(0, 29, 0 - 144)
        } else {
        if ttype == 3 {
                // reduce(f, init): acc = f(val, acc)
                mut r = gen_push()
                mut r = gen_ldur(0, 29, 0 - 152)
                mut r = gen_push()
                mut r = gen_pop_args(2)
                mut r = gen_caller_save()
                mut g_call_name = __mem_load(g_graph_transforms + i * 8)
                mut r = gen_extern_call()
                mut r = gen_call_finish()
                mut r = gen_stur(0, 29, 0 - 152)
            } else {
                // map(f) or plain function: val = f(val)
                mut r = gen_push()
                mut r = gen_pop_args(1)
                mut r = gen_caller_save()
                mut g_call_name = __mem_load(g_graph_transforms + i * 8)
                mut r = gen_extern_call()
                mut r = gen_call_finish()
            }
        }
        }
        }
        mut i = i + 1
    }
    // Sink: output val (skip for reduce — output after loop)
    if has_reduce == 0 {
        mut r = gen_graph_sink()
    }
    // Loop back
    mut r = gen_b(loop_start - g_code_pos)
    // Break target: post-loop sink for reduce
    let break_target: i64 = 0
    mut break_target = g_code_pos
    if has_reduce == 1 {
        mut r = gen_ldur(0, 29, 0 - 152)
        mut r = gen_graph_sink()
    }
    if src_break_pos > 0 {
        mut r = patch_bcond(src_break_pos, break_target - src_break_pos)
    }
    if cond_pos > 0 {
        mut r = patch_bcond(cond_pos, g_code_pos - cond_pos)
    }
    mut r = 0
}

// x86-64 _start: reads argc from stack, sets up argv, calls main, exits
fn gen_x86_start() (r: i64)
{
    // POP RDI = argc (1 byte)
    mut r = emit_byte(0x58)
    // MOV RSI, RSP (3 bytes)
    mut r = emit_byte(0x48)
    mut r = emit_byte(0x89)
    mut r = emit_byte(0xE1)
    // AND RSP, -16 (4 bytes)
    mut r = emit_byte(0x48)
    mut r = emit_byte(0x83)
    mut r = emit_byte(0xE4)
    mut r = emit_byte(0xF0)
    // CALL main (5 bytes, placeholder - patched after gen_all_funcs)
    mut r = emit_byte(0xE8)
    mut r = emit_byte(0)
    mut r = emit_byte(0)
    mut r = emit_byte(0)
    mut r = emit_byte(0)
    // MOV RDI, RAX (3 bytes)
    mut r = emit_byte(0x48)
    mut r = emit_byte(0x89)
    mut r = emit_byte(0xC7)
    // MOV RAX, 60 (sys_exit)
    mut r = x86_mov_imm(0, 60)
    // SYSCALL
    mut r = x86_syscall()
    mut r = 0
}

fn gen_all_routes() (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < g_route_count {
        let base2: i64 = 0
        mut base2 = i * 40
        mut g_route_name = __mem_load(g_route_state + base2 + 32)
        __mem_store(g_route_state + 0, __mem_load(g_route_state + base2 + 40))
        __mem_store(g_route_state + 8, __mem_load(g_route_state + base2 + 48))
        __mem_store(g_route_state + 16, __mem_load(g_route_state + base2 + 56))
        __mem_store(g_route_state + 24, __mem_load(g_route_state + base2 + 64))
        mut r = gen_route_dispatch_native()
        mut i = i + 1
    }
    mut r = 0
}

fn gen_route_dispatch_native() (r: i64)
{
    let i: i64 = 0
    let cond_node: i64 = 0
    let done_patches: i64 = 0
    let patch_count: i64 = 0
    let ppos: i64 = 0
    let is_def: i64 = 0
    mut done_patches = malloc(512)
    mut patch_count = 0
    let rh: i64 = 0
    mut rh = str_hash(g_route_name)
    __mem_store(g_fn_name + g_fn_count * 8, rh)
    __mem_store(g_fn_off + g_fn_count * 8, g_code_pos)
    __mem_store(g_fn_is_coro + g_fn_count * 8, 0)
    mut g_fn_count = g_fn_count + 1
    mut g_var_count = 0
    mut g_stack_depth = 0
    mut r = gen_prologue()
    mut r = var_add(__mem_load(g_route_state + 16), 0)
    mut r = gen_stur(0, 29, 0 - 8)
    mut i = 0
    while i < __mem_load(g_route_state + 24) {
        mut cond_node = __mem_load(__mem_load(g_route_state + 0) + i * 8)
        mut is_def = 0
        if cond_node < 1 { mut is_def = 1 }
        if is_def == 1 {
            mut r = gen_ldur(0, 29, 0 - 8)
            mut r = gen_push()
            mut r = gen_pop_args(1)
            mut r = gen_caller_save()
            mut g_call_name = __mem_load(__mem_load(g_route_state + 8) + i * 8)
            mut r = gen_extern_call()
            mut r = gen_call_finish()
            __mem_store(done_patches + patch_count * 8, g_code_pos)
            mut patch_count = patch_count + 1
            mut r = gen_b(0)
        } else {
            // The condition is an ordinary expression over the variable that
            // this arm binds: call the handler when it is not zero.  The value
            // is in the first slot under whatever name the arm gave it.
            mut g_var_count = 0
            mut r = var_add(__mem_load(__mem_load(g_route_state + 0) + 512 + i * 8), 0)
            mut r = gen_expr(cond_node)
            mut r = gen_movz(2, 0)
            mut r = gen_cmp(0, 2)
            __mem_store(g_route_state + 524, g_code_pos)
            mut r = gen_bcond(0, 0)
            mut r = gen_ldur(0, 29, 0 - 8)
            mut r = gen_push()
            mut r = gen_pop_args(1)
            mut r = gen_caller_save()
            mut g_call_name = __mem_load(__mem_load(g_route_state + 8) + i * 8)
            mut r = gen_extern_call()
            mut r = gen_call_finish()
            __mem_store(done_patches + patch_count * 8, g_code_pos)
            mut patch_count = patch_count + 1
            mut r = gen_b(0)
            mut r = patch_bcond(__mem_load(g_route_state + 524), g_code_pos - __mem_load(g_route_state + 524))
        }
        mut i = i + 1
    }
    mut i = 0
    while i < patch_count {
        mut ppos = __mem_load(done_patches + i * 8)
        mut r = patch_b(ppos, g_code_pos - ppos)
        mut i = i + 1
    }
    mut r = gen_epilogue()
    mut r = 0
}

fn gen_all_funcs() (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    let prev: i64 = 0
    let curr: i64 = 0
    let next: i64 = 0
    mut prev = 0
    mut curr = g_func_list
    while curr > 0 {
        mut next = __mem_load(g_ast_b + curr * 8)
        __mem_store(g_ast_b + curr * 8, prev)
        mut prev = curr
        mut curr = next
    }
    mut list = prev
    while list > 0 {
        mut nd = __mem_load(g_ast_a + list * 8)
        if nd > 0 {
            mut r = gen_func(nd)
        }
        mut list = __mem_load(g_ast_b + list * 8)
    }
    mut r = 0
}
fn write_header(fp: i64, ncmds: i64, sizeofcmds: i64) (r: i64)
{
    mut r = write32(fp, 4277009103)
    mut r = write32(fp, 16777228)
    mut r = write32(fp, 0)
    mut r = write32(fp, 1)
    mut r = write32(fp, ncmds)
    mut r = write32(fp, sizeofcmds)
    mut r = write32(fp, 0)
    mut r = write32(fp, 0)
    mut r = 0
}

fn write_segment2(fp: i64, total: i64, text_off: i64) (r: i64)
{
    mut r = write64(fp, total)
    mut r = write64(fp, text_off)
    mut r = write64(fp, total)
    mut r = write32(fp, 7)
    mut r = write32(fp, 7)
    mut r = write32(fp, 1)
    mut r = write32(fp, 0)
    mut r = 0
}

fn write_segment(fp: i64, text_off: i64, code_size: i64) (r: i64)
{
    let total: i64 = 0
    mut total = code_size + 32
    mut r = write32(fp, 0x19)
    mut r = write32(fp, 152)
    mut r = write_str(fp, "__TEXT")
    mut r = write64(fp, 0)
    mut r = write_segment2(fp, total, text_off)
    mut r = 0
}

fn write_section3(fp: i64, reloc_off: i64, nreloc: i64) (r: i64)
{
    mut r = write32(fp, reloc_off)
    mut r = write32(fp, nreloc)
    mut r = write32(fp, 0x80000400)
    mut r = write32(fp, 0)
    mut r = write32(fp, 0)
    mut r = write32(fp, 0)
    mut r = 0
}

fn write_section2(fp: i64, text_off: i64, code_size: i64, reloc_off: i64, nreloc: i64) (r: i64)
{
    mut r = write_str(fp, "__text")
    mut r = write_str(fp, "__TEXT")
    mut r = write64(fp, 0)
    mut r = write64(fp, code_size)
    mut r = write32(fp, text_off)
    mut r = write32(fp, 4)
    mut r = write_section3(fp, reloc_off, nreloc)
    mut r = 0
}

fn write_version(fp: i64) (r: i64)
{
    mut r = write32(fp, 0x24)
    mut r = write32(fp, 16)
    mut r = write32(fp, 0xA0C00)
    mut r = write32(fp, 0)
    mut r = 0
}
fn write_ext_nlist(fp: i64) (r: i64)
{
    let i: i64 = 0
    let stroff: i64 = 0
    let pname: i64 = 0
    let len: i64 = 0
    mut stroff = 17
    mut i = 0
    while i < g_ext_count {
        mut r = write32(fp, stroff)
        mut r = write_byte(fp, 0x01)
        mut r = write_byte(fp, 0)
        mut r = write16(fp, 0)
        mut r = write64(fp, 0)
        mut pname = __mem_load(g_ext_name + i * 8)
        mut len = 0
        if pname > 0 {
            while __byte_load(pname + len, 0) != 0 {
                mut len = len + 1
            }
        }
        mut stroff = stroff + len + 2
        mut i = i + 1
    }
    mut r = 0
}

fn write_ext_names(fp: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let pname: i64 = 0
    mut i = 0
    while i < g_ext_count {
        mut pname = __mem_load(g_ext_name + i * 8)
        if pname > 0 {
            mut r = write_byte(fp, 95)
            mut j = 0
            while __byte_load(pname + j, 0) != 0 {
                mut r = write_byte(fp, __byte_load(pname + j, 0))
                mut j = j + 1
            }
            mut r = write_byte(fp, 0)
        }
        mut i = i + 1
    }
    mut r = 0
}

fn count_ext_str() (r: i64)
{
    let total: i64 = 0
    let i: i64 = 0
    let pname: i64 = 0
    let len: i64 = 0
    mut total = 17
    mut i = 0
    while i < g_ext_count {
        mut pname = __mem_load(g_ext_name + i * 8)
        if pname > 0 {
            mut len = 0
            while __byte_load(pname + len, 0) != 0 {
                mut len = len + 1
            }
            mut total = total + len + 2
        }
        mut i = i + 1
    }
    mut r = total
}

fn patch_str_adrs(code_size: i64) (r: i64)
{
    let i: i64 = 0
    let adr_pos: i64 = 0
    let str_idx: i64 = 0
    let str_off: i64 = 0
    let rel: i64 = 0
    let off_hi: i64 = 0
    let off_lo: i64 = 0
    mut i = 0
    while i < g_adr_patch_count {
        mut adr_pos = __mem_load(g_adr_patch_pos + i * 8)
        mut str_idx = __mem_load(g_adr_patch_idx + i * 8)
        mut str_off = code_size + str_str_off(str_idx)
        if g_target_isa == 1 {
            mut rel = str_off - adr_pos - 7
            mut r = __byte_store(g_code, adr_pos + 3, rel & 255)
            mut r = __byte_store(g_code, adr_pos + 4, (rel >> 8) & 255)
            mut r = __byte_store(g_code, adr_pos + 5, (rel >> 16) & 255)
            mut r = __byte_store(g_code, adr_pos + 6, (rel >> 24) & 255)
        } else {
            mut rel = str_off - adr_pos
            mut off_hi = (rel >> 2) & 262143
            mut off_lo = rel & 3
            mut r = emit32_at(adr_pos, 0x10000000 | (off_lo << 29) | (off_hi << 5))
        }
        mut i = i + 1
    }
    mut r = 0
}

fn str_str_off(idx: i64) (r: i64)
{
    let i: i64 = 0
    let off: i64 = 0
    let s: i64 = 0
    let c: i64 = 0
    let j: i64 = 0
    let real_idx: i64 = 0
    mut real_idx = idx - g_glob_count
    mut i = 0
    while i < real_idx {
        mut s = __mem_load(g_str_const + i * 8)
        mut j = 0
        mut c = __byte_load(s, 0)
        while c != 0 {
            mut off = off + 1
            mut j = j + 1
            mut c = __byte_load(s + j, 0)
        }
        mut off = off + 1
        mut i = i + 1
    }
    mut r = off
}

fn count_str_data() (r: i64)
{
    let i: i64 = 0
    let total: i64 = 0
    let s: i64 = 0
    let c: i64 = 0
    let j: i64 = 0
    mut i = 0
    while i < g_str_const_count {
        mut s = __mem_load(g_str_const + i * 8)
        mut j = 0
        mut c = __byte_load(s, 0)
        while c != 0 {
            mut total = total + 1
            mut j = j + 1
            mut c = __byte_load(s + j, 0)
        }
        mut total = total + 1
        mut i = i + 1
    }
    mut r = total
}

fn write_str_data(fp: i64) (r: i64)
{
    let i: i64 = 0
    let s: i64 = 0
    let j: i64 = 0
    let c: i64 = 0
    let buf: i64 = 0
    mut buf = malloc(1)
    mut i = 0
    while i < g_str_const_count {
        mut s = __mem_load(g_str_const + i * 8)
        mut j = 0
        mut c = __byte_load(s, 0)
        while c != 0 {
            __byte_store(buf, 0, c)
            mut r = fwrite(buf, 1, 1, fp)
            mut j = j + 1
            mut c = __byte_load(s + j, 0)
        }
        __byte_store(buf, 0, 0)
        mut r = fwrite(buf, 1, 1, fp)
        mut i = i + 1
    }
    free(buf)
    mut r = 0
}


fn count_ext_relocs() (r: i64)
{
    let i: i64 = 0
    let count: i64 = 0
    mut i = 0
    while i < g_patch_count {
        let pname: i64 = 0
        mut pname = __mem_load(g_patch_name + i * 8)
        if fn_lookup(pname) < 0 {
            mut count = count + 1
        }
        mut i = i + 1
    }
    mut r = count
}

fn write_ext_relocs(fp: i64) (r: i64)
{
    let i: i64 = 0
    let pos: i64 = 0
    let pname: i64 = 0
    let ext_idx: i64 = 0
    mut i = 0
    while i < g_patch_count {
        mut pname = __mem_load(g_patch_name + i * 8)
        mut pos = __mem_load(g_patch_pos + i * 8)
        if fn_lookup(pname) < 0 {
            mut ext_idx = ext_find(pname)
            if g_target_isa == 1 {
                mut r = __byte_store(g_code, pos, 0xE8)
                mut r = __byte_store(g_code, pos + 1, 0)
                mut r = __byte_store(g_code, pos + 2, 0)
                mut r = __byte_store(g_code, pos + 3, 0)
                mut r = __byte_store(g_code, pos + 4, 0)
            } else {
                mut r = emit32_at(pos, 0x94000000)
            }
            mut r = write32(fp, pos)
            mut r = write32(fp, ((ext_idx + 1) & 16777215) | (1 << 24) | (2 << 25) | (1 << 27) | (2 << 28))
        }
        mut i = i + 1
    }
    mut r = 0
}

fn write_str_raw(fp: i64, s: i64) (r: i64)
{
    let len: i64 = 0
    mut len = 0
    while __byte_load(s, len) != 0 {
        mut len = len + 1
    }
    let buf: i64 = 0
    mut buf = malloc(len)
    let i: i64 = 0
    mut i = 0
    while i < len {
        __byte_store(buf, i, __byte_load(s, i))
        mut i = i + 1
    }
    mut r = fwrite(buf, 1, len, fp)
    free(buf)
}

fn write_elf_exec(path: i64, code_size: i64) (r: i64)
{
    let str_data_size: i64 = 0
    let fp: i64 = 0
    let load_addr: i64 = 0
    let entry: i64 = 0
    let code_off: i64 = 0
    let total_size: i64 = 0
    mut r = remove_output(path)
    mut fp = fopen_exec(path)
    if fp == 0 {
        puts("Cannot open output file")
        mut r = 1
    } else {
        mut str_data_size = count_str_data()
        mut load_addr = 4194304
        if g_target_isa == 1 {
            mut code_off = 208
        } else {
            mut code_off = 120
        }
        mut entry = load_addr + code_off + find_main()
        if g_target_isa == 1 {
            mut entry = load_addr + code_off
        }
        mut total_size = code_size + str_data_size
        mut r = patch_str_adrs(code_size)
        mut r = write32(fp, 0x464C457F)
        mut r = write_byte(fp, 2)
        mut r = write_byte(fp, 1)
        mut r = write_byte(fp, 1)
        mut r = write_byte(fp, 0)
        mut r = write32(fp, 0)
        mut r = write32(fp, 0)
        mut r = write16(fp, 2)
        if g_target_isa == 1 {
            mut r = write16(fp, 62)
        } else {
            mut r = write16(fp, 183)
        }
        mut r = write32(fp, 1)
        mut r = write64(fp, entry)
        mut r = write64(fp, 64)
        mut r = write64(fp, 0)
        mut r = write32(fp, 0)
        mut r = write16(fp, 64)
        if g_target_isa == 1 {
            mut r = write16(fp, 56)
            mut r = write16(fp, 2)
        } else {
            mut r = write16(fp, 56)
            mut r = write16(fp, 1)
        }
        mut r = write16(fp, 0)
        mut r = write16(fp, 0)
        mut r = write16(fp, 0)
        if g_target_isa == 1 {
            // PT_NOTE program header (for multiboot2/PVH)
            mut r = write32(fp, 4)
            mut r = write32(fp, 0)
            mut r = write64(fp, 176)
            mut r = write64(fp, load_addr + 176)
            mut r = write64(fp, load_addr + 176)
            mut r = write64(fp, 32)
            mut r = write64(fp, 32)
            mut r = write64(fp, 8)
            // PT_LOAD program header
            mut r = write32(fp, 1)
            mut r = write32(fp, 5)
            mut r = write64(fp, code_off)
            mut r = write64(fp, load_addr + code_off)
            mut r = write64(fp, load_addr + code_off)
            mut r = write64(fp, total_size)
            mut r = write64(fp, total_size + 65536)
            mut r = write64(fp, 4096)
            // Multiboot2 header (at offset 120, 32 bytes)
            mut r = write32(fp, 0xE85250D6)
            mut r = write32(fp, 0)
            mut r = write32(fp, 24)
            mut r = write32(fp, 0 - 0xE85250D6 - 24)
            mut r = write32(fp, 0)
            mut r = write32(fp, 8)
            mut r = write32(fp, 0)
            mut r = write32(fp, 0)
        } else {
            // PT_LOAD program header (aarch64)
            mut r = write32(fp, 1)
            mut r = write32(fp, 5)
            mut r = write64(fp, code_off)
            mut r = write64(fp, load_addr + code_off)
            mut r = write64(fp, load_addr + code_off)
            mut r = write64(fp, total_size)
            mut r = write64(fp, total_size + 65536)
            mut r = write64(fp, 4096)
        }
        mut r = write_code_bytes(fp, code_size)
        mut r = write_str_data(fp)
        mut r = fclose(fp)
        puts("ELF exec written")
        mut r = 0
    }
}

fn write_elf(path: i64, code_size: i64) (r: i64)
{
    let str_data_size: i64 = 0
    let fp: i64 = 0
    let code_off: i64 = 0
    let reloc_off: i64 = 0
    let sym_off: i64 = 0
    let str_off: i64 = 0
    let shstr_off: i64 = 0
    let i: i64 = 0
    let nreloc: i64 = 0
    let nsyms: i64 = 0
    let str_size: i64 = 0
    let shstr_size: i64 = 0
    mut fp = fopen(path, "w")
    if fp == 0 {
        puts("Cannot open output file")
        mut r = 1
    } else {
        mut str_data_size = count_str_data()
        mut nreloc = g_ext_count
        mut nsyms = 2 + g_ext_count
        mut str_size = 6
        mut i = 0
        while i < g_ext_count {
            let name: i64 = 0
            let len: i64 = 0
            mut name = __mem_load(g_ext_name + i * 8)
            mut len = 0
            while __byte_load(name, len) != 0 {
                mut len = len + 1
            }
            mut str_size = str_size + len + 1
            mut i = i + 1
        }
        mut shstr_size = 33
        // Layout: ELF header(64) + .text + .data(strs) + relocs + symtab + strtab + shstrtab + section headers
        mut code_off = 64
        mut reloc_off = code_off + code_size + str_data_size
        mut sym_off = reloc_off + nreloc * 16
        mut str_off = sym_off + nsyms * 24
        mut shstr_off = str_off + str_size
        let shdr_off: i64 = 0
        mut shdr_off = shstr_off + shstr_size
        // ELF header (64 bytes)
        mut r = write32(fp, 0x464C457F)  // e_ident[0:3] magic
        mut r = write_byte(fp, 2)        // EI_CLASS = ELFCLASS64
        mut r = write_byte(fp, 1)        // EI_DATA = ELFDATA2LSB
        mut r = write_byte(fp, 1)        // EI_VERSION = EV_CURRENT
        mut r = write_byte(fp, 0)        // EI_OSABI = ELFOSABI_NONE
        mut r = write32(fp, 0)           // EI_ABIVERSION + padding
        mut r = write32(fp, 0)           // padding
        mut r = write16(fp, 1)           // e_type = ET_REL
        if g_target_isa == 1 {
            mut r = write16(fp, 62)
        } else {
            mut r = write16(fp, 183)
        }
        mut r = write32(fp, 1)           // e_version = EV_CURRENT
        mut r = write64(fp, 0)           // e_entry
        mut r = write64(fp, 0)           // e_phoff
        mut r = write64(fp, shdr_off)    // e_shoff
        mut r = write32(fp, 0)           // e_flags
        mut r = write16(fp, 64)          // e_ehsize
        mut r = write16(fp, 0)           // e_phentsize
        mut r = write16(fp, 0)           // e_phnum
        mut r = write16(fp, 64)          // e_shentsize
        mut r = write16(fp, 5)           // e_shnum (null, .text, .symtab, .strtab, .shstrtab)
        mut r = write16(fp, 4)           // e_shstrndx = 4
        // Patch string addresses
        mut r = patch_str_adrs(code_size)
        // Write code + string data
        mut r = write_code_bytes(fp, code_size)
        mut r = write_str_data(fp)
        // Relocations (ELF64 Rela entries, 24 bytes each)
        // Actually use ELF64 Rel (16 bytes: r_offset + r_info)
        mut i = 0
        while i < g_ext_count {
            let pos: i64 = 0
            let sym_idx: i64 = 0
            mut pos = __mem_load(g_ext_pos + i * 8)
            mut sym_idx = i + 1
            mut r = write64(fp, pos)
            if g_target_isa == 1 {
                mut r = write64(fp, (sym_idx << 32) | 4)
            } else {
                mut r = write64(fp, (sym_idx << 32) | 274)
            }
            mut i = i + 1
        }
        // Symbol table (ELF64 Sym, 24 bytes each)
        // Null symbol
        mut i = 0
        while i < 24 {
            mut r = write_byte(fp, 0)
            mut i = i + 1
        }
        // main symbol (STB_GLOBAL, STT_FUNC)
        mut r = write32(fp, 1)           // st_name (offset in strtab)
        mut r = write_byte(fp, 18)       // st_info = STB_GLOBAL(1) << 4 | STT_FUNC(2)
        mut r = write_byte(fp, 0)        // st_other
        mut r = write16(fp, 1)           // st_shndx = .text section (1)
        mut r = write64(fp, find_main()) // st_value
        mut r = write64(fp, 0)           // st_size
        // Extern symbols (STB_GLOBAL, STT_NOTYPE, SHN_UNDEF)
        mut i = 0
        while i < g_ext_count {
            let name_off: i64 = 0
            let j: i64 = 0
            let name: i64 = 0
            mut name_off = 6
            mut j = 0
            while j < i {
                mut name = __mem_load(g_ext_name + j * 8)
                let k: i64 = 0
                mut k = 0
                while __byte_load(name, k) != 0 {
                    mut name_off = name_off + 1
                    mut k = k + 1
                }
                mut name_off = name_off + 1
                mut j = j + 1
            }
            mut r = write32(fp, name_off)
            mut r = write_byte(fp, 16)   // st_info = STB_GLOBAL(1) << 4 | STT_NOTYPE(0)
            mut r = write_byte(fp, 0)
            mut r = write16(fp, 0)       // st_shndx = SHN_UNDEF
            mut r = write64(fp, 0)
            mut r = write64(fp, 0)
            mut i = i + 1
        }
        // String table
        mut r = write_byte(fp, 0)
        mut r = write_str_raw(fp, "main")
        mut r = write_byte(fp, 0)
        mut i = 0
        while i < g_ext_count {
            let name: i64 = 0
            mut name = __mem_load(g_ext_name + i * 8)
            mut r = write_str_raw(fp, name)
            mut r = write_byte(fp, 0)
            mut i = i + 1
        }
        // Section header string table
        mut r = write_byte(fp, 0)
        mut r = write_str_raw(fp, ".text")
        mut r = write_byte(fp, 0)
        mut r = write_str_raw(fp, ".symtab")
        mut r = write_byte(fp, 0)
        mut r = write_str_raw(fp, ".strtab")
        mut r = write_byte(fp, 0)
        mut r = write_str_raw(fp, ".shstrtab")
        mut r = write_byte(fp, 0)
        // Section headers (56 bytes each, 5 sections)
        // Section 0: null
        mut i = 0
        while i < 64 {
            mut r = write_byte(fp, 0)
            mut i = i + 1
        }
        // Section 1: .text
        mut r = write32(fp, 1)           // sh_name (offset 1 in shstrtab)
        mut r = write32(fp, 1)           // sh_type = SHT_PROGBITS
        mut r = write64(fp, 6)           // sh_flags = SHF_ALLOC | SHF_EXECINSTR
        mut r = write64(fp, 0)           // sh_addr
        mut r = write64(fp, code_off)    // sh_offset
        mut r = write64(fp, code_size + str_data_size)  // sh_size
        mut r = write32(fp, 0)           // sh_link
        mut r = write32(fp, 0)           // sh_info
        mut r = write64(fp, 16)          // sh_addralign
        mut r = write64(fp, 0)           // sh_entsize
        // Section 2: .symtab
        mut r = write32(fp, 7)           // sh_name (offset 7 in shstrtab)
        mut r = write32(fp, 2)           // sh_type = SHT_SYMTAB
        mut r = write64(fp, 0)           // sh_flags
        mut r = write64(fp, 0)           // sh_addr
        mut r = write64(fp, sym_off)     // sh_offset
        mut r = write64(fp, nsyms * 24)  // sh_size
        mut r = write32(fp, 3)           // sh_link = .strtab section index
        mut r = write32(fp, 1)           // sh_info = index of first non-local symbol
        mut r = write64(fp, 8)           // sh_addralign
        mut r = write64(fp, 24)          // sh_entsize
        // Section 3: .strtab
        mut r = write32(fp, 15)          // sh_name (offset 15 in shstrtab)
        mut r = write32(fp, 3)           // sh_type = SHT_STRTAB
        mut r = write64(fp, 0)           // sh_flags
        mut r = write64(fp, 0)           // sh_addr
        mut r = write64(fp, str_off)     // sh_offset
        mut r = write64(fp, str_size)    // sh_size
        mut r = write32(fp, 0)           // sh_link
        mut r = write32(fp, 0)           // sh_info
        mut r = write64(fp, 1)           // sh_addralign
        mut r = write64(fp, 0)           // sh_entsize
        // Section 4: .shstrtab
        mut r = write32(fp, 23)          // sh_name (offset 23 in shstrtab)
        mut r = write32(fp, 3)           // sh_type = SHT_STRTAB
        mut r = write64(fp, 0)           // sh_flags
        mut r = write64(fp, 0)           // sh_addr
        mut r = write64(fp, shstr_off)   // sh_offset
        mut r = write64(fp, shstr_size)  // sh_size
        mut r = write32(fp, 0)           // sh_link
        mut r = write32(fp, 0)           // sh_info
        mut r = write64(fp, 1)           // sh_addralign
        mut r = write64(fp, 0)           // sh_entsize
        mut r = fclose(fp)
        puts("ELF written")
        mut r = 0
    }
}

// === SHA-256 ===
// Used for the ad-hoc code signature and the LC_UUID of Mach-O executables.
// Every word is kept in the low 32 bits of an i64 and masked after each
// addition, so the result does not depend on how the host shifts or
// overflows 64-bit values.
let g_sha_k: i64 = 0
let g_sha_w: i64 = 0
let g_sha_h: i64 = 0
let g_sha_tail: i64 = 0

fn sha_k_set(i: i64, a: i64, b: i64, c: i64, d: i64) (r: i64)
{
    __mem_store(g_sha_k + i * 8, a)
    __mem_store(g_sha_k + i * 8 + 8, b)
    __mem_store(g_sha_k + i * 8 + 16, c)
    __mem_store(g_sha_k + i * 8 + 24, d)
    mut r = 0
}

// Allocate the work buffers and fill in the 64 round constants (once).
fn sha_setup() (r: i64)
{
    if g_sha_k == 0 {
        mut g_sha_k = malloc(512)
        mut g_sha_w = malloc(512)
        mut g_sha_h = malloc(64)
        mut g_sha_tail = malloc(128)
        mut r = sha_k_set(0, 0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5)
        mut r = sha_k_set(4, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5)
        mut r = sha_k_set(8, 0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3)
        mut r = sha_k_set(12, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174)
        mut r = sha_k_set(16, 0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC)
        mut r = sha_k_set(20, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA)
        mut r = sha_k_set(24, 0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7)
        mut r = sha_k_set(28, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967)
        mut r = sha_k_set(32, 0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13)
        mut r = sha_k_set(36, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85)
        mut r = sha_k_set(40, 0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3)
        mut r = sha_k_set(44, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070)
        mut r = sha_k_set(48, 0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5)
        mut r = sha_k_set(52, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3)
        mut r = sha_k_set(56, 0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208)
        mut r = sha_k_set(60, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2)
    }
    mut r = 0
}

// Rotate the 32-bit value x right by n bits (0 < n < 32).
fn sha_rotr(x: i64, n: i64) (r: i64)
{
    mut r = ((x >> n) | (x << (32 - n))) & 4294967295
}

// Message schedule: W[0..15] are the big-endian words of the 64-byte
// block at p, W[16..63] are derived from them.
fn sha_schedule(p: i64) (r: i64)
{
    let i: i64 = 0
    let w: i64 = 0
    let x: i64 = 0
    let s0: i64 = 0
    let s1: i64 = 0
    mut i = 0
    while i < 16 {
        mut w = __byte_load(p, i * 4) << 24
        mut w = w | (__byte_load(p, i * 4 + 1) << 16)
        mut w = w | (__byte_load(p, i * 4 + 2) << 8)
        mut w = w | __byte_load(p, i * 4 + 3)
        __mem_store(g_sha_w + i * 8, w)
        mut i = i + 1
    }
    while i < 64 {
        mut x = __mem_load(g_sha_w + (i - 15) * 8)
        mut s0 = sha_rotr(x, 7) ^ sha_rotr(x, 18) ^ (x >> 3)
        mut x = __mem_load(g_sha_w + (i - 2) * 8)
        mut s1 = sha_rotr(x, 17) ^ sha_rotr(x, 19) ^ (x >> 10)
        mut w = __mem_load(g_sha_w + (i - 16) * 8) + s0
        mut w = w + __mem_load(g_sha_w + (i - 7) * 8) + s1
        __mem_store(g_sha_w + i * 8, w & 4294967295)
        mut i = i + 1
    }
    mut r = 0
}

// Add v into state word i (mod 2^32).
fn sha_h_add(i: i64, v: i64) (r: i64)
{
    __mem_store(g_sha_h + i * 8, (__mem_load(g_sha_h + i * 8) + v) & 4294967295)
    mut r = 0
}

// Compress one 64-byte block at p into the state g_sha_h.
fn sha_block(p: i64) (r: i64)
{
    let i: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    let e: i64 = 0
    let f: i64 = 0
    let g: i64 = 0
    let h: i64 = 0
    let t1: i64 = 0
    let t2: i64 = 0
    mut r = sha_schedule(p)
    mut a = __mem_load(g_sha_h)
    mut b = __mem_load(g_sha_h + 8)
    mut c = __mem_load(g_sha_h + 16)
    mut d = __mem_load(g_sha_h + 24)
    mut e = __mem_load(g_sha_h + 32)
    mut f = __mem_load(g_sha_h + 40)
    mut g = __mem_load(g_sha_h + 48)
    mut h = __mem_load(g_sha_h + 56)
    mut i = 0
    while i < 64 {
        mut t1 = sha_rotr(e, 6) ^ sha_rotr(e, 11) ^ sha_rotr(e, 25)
        mut t1 = t1 + ((e & f) ^ ((e ^ 4294967295) & g))
        mut t1 = t1 + h + __mem_load(g_sha_k + i * 8) + __mem_load(g_sha_w + i * 8)
        mut t1 = t1 & 4294967295
        mut t2 = sha_rotr(a, 2) ^ sha_rotr(a, 13) ^ sha_rotr(a, 22)
        mut t2 = t2 + ((a & b) ^ (a & c) ^ (b & c))
        mut h = g
        mut g = f
        mut f = e
        mut e = (d + t1) & 4294967295
        mut d = c
        mut c = b
        mut b = a
        mut a = (t1 + t2) & 4294967295
        mut i = i + 1
    }
    mut r = sha_h_add(0, a)
    mut r = sha_h_add(1, b)
    mut r = sha_h_add(2, c)
    mut r = sha_h_add(3, d)
    mut r = sha_h_add(4, e)
    mut r = sha_h_add(5, f)
    mut r = sha_h_add(6, g)
    mut r = sha_h_add(7, h)
    mut r = 0
}

// Write the SHA-256 digest (32 bytes) of data[0..len) to out.
fn sha256(data: i64, len: i64, out: i64) (r: i64)
{
    let off: i64 = 0
    let rem: i64 = 0
    let tail_len: i64 = 0
    let bits: i64 = 0
    let i: i64 = 0
    let w: i64 = 0
    mut r = sha_setup()
    __mem_store(g_sha_h, 0x6A09E667)
    __mem_store(g_sha_h + 8, 0xBB67AE85)
    __mem_store(g_sha_h + 16, 0x3C6EF372)
    __mem_store(g_sha_h + 24, 0xA54FF53A)
    __mem_store(g_sha_h + 32, 0x510E527F)
    __mem_store(g_sha_h + 40, 0x9B05688C)
    __mem_store(g_sha_h + 48, 0x1F83D9AB)
    __mem_store(g_sha_h + 56, 0x5BE0CD19)
    mut off = 0
    while off + 64 <= len {
        mut r = sha_block(data + off)
        mut off = off + 64
    }
    // Padding: the rest of the data, one 0x80 byte, zeros, and the bit
    // length as a 64-bit big-endian number, in one or two blocks.
    mut rem = len - off
    mut i = 0
    while i < 128 {
        __byte_store(g_sha_tail, i, 0)
        mut i = i + 1
    }
    mut i = 0
    while i < rem {
        __byte_store(g_sha_tail, i, __byte_load(data, off + i))
        mut i = i + 1
    }
    __byte_store(g_sha_tail, rem, 128)
    mut tail_len = 64
    if rem >= 56 {
        mut tail_len = 128
    }
    mut bits = len * 8
    mut i = 0
    while i < 8 {
        __byte_store(g_sha_tail, tail_len - 1 - i, (bits >> (i * 8)) & 255)
        mut i = i + 1
    }
    mut r = sha_block(g_sha_tail)
    if tail_len == 128 {
        mut r = sha_block(g_sha_tail + 64)
    }
    mut i = 0
    while i < 8 {
        mut w = __mem_load(g_sha_h + i * 8)
        __byte_store(out, i * 4, (w >> 24) & 255)
        __byte_store(out, i * 4 + 1, (w >> 16) & 255)
        __byte_store(out, i * 4 + 2, (w >> 8) & 255)
        __byte_store(out, i * 4 + 3, w & 255)
        mut i = i + 1
    }
    mut r = 0
}

// === Mach-O executable writer (--exec on macOS) ===
//
// Writes a complete arm64 macOS executable, so no linker, SDK or C library
// is needed to get from alang source to a program that runs:
//
//   file offset 0       mach_header_64 and 12 load commands (656 bytes)
//   file offset 1024    machine code, followed by the string constants
//   next 16 KiB bound   __LINKEDIT: symbol table (__mh_execute_header and
//                       _main), string table, ad-hoc code signature
//
// macOS only starts arm64 programs that are dynamic (LC_LOAD_DYLINKER),
// position independent, list libSystem as a dependency (dyld refuses a
// main executable without it), carry an LC_UUID and are code signed.  All
// of that is emitted here even though the program imports no symbol: its
// I/O is raw syscalls, exactly as in the object file path.
//
// The signature is the "ad-hoc, linker-signed" kind that ld and
// `codesign -s -` produce: a SuperBlob holding one CodeDirectory, which
// holds a SHA-256 hash for every 4096-byte page of the file up to the
// signature itself.  Multi-byte fields of the signature are big-endian.
//
// The output is a pure function of the source: the signing identifier is
// the fixed string "a.out" (what ld uses for its default output name) and
// the UUID is derived from a hash of the file, so two compilers that
// generate the same code write byte-identical executables.
let g_img: i64 = 0
let g_img_pos: i64 = 0
let g_mx_body_size: i64 = 0
let g_mx_text_size: i64 = 0
let g_mx_sig_off: i64 = 0
let g_mx_sig_size: i64 = 0
let g_mx_nhash: i64 = 0
let g_mx_uuid_pos: i64 = 0

// Append one byte to the output image.
fn img8(v: i64) (r: i64)
{
    __byte_store(g_img, g_img_pos, v & 255)
    mut g_img_pos = g_img_pos + 1
    mut r = 0
}

// Append a 32-bit little-endian value.
fn img32(v: i64) (r: i64)
{
    mut r = img8(v)
    mut r = img8(v >> 8)
    mut r = img8(v >> 16)
    mut r = img8(v >> 24)
}

// Append a 64-bit little-endian value.
fn img64(v: i64) (r: i64)
{
    mut r = img32(v)
    mut r = img32(v >> 32)
}

// Append a 32-bit big-endian value (code signature fields).
fn img32be(v: i64) (r: i64)
{
    mut r = img8(v >> 24)
    mut r = img8(v >> 16)
    mut r = img8(v >> 8)
    mut r = img8(v)
}

// Append the string s into a field of n bytes.  The image starts out
// zero-filled, so the padding is just skipped.
fn img_name(s: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    let end: i64 = 0
    mut end = g_img_pos + n
    mut i = 0
    while __byte_load(s, i) != 0 {
        mut r = img8(__byte_load(s, i))
        mut i = i + 1
    }
    mut g_img_pos = end
    mut r = 0
}

// Append n bytes copied from src.
fn img_copy(src: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < n {
        __byte_store(g_img, g_img_pos + i, __byte_load(src, i))
        mut i = i + 1
    }
    mut g_img_pos = g_img_pos + n
    mut r = 0
}

// Append every string constant with its terminating zero byte, in the
// order str_str_off() assumes.
fn img_str_data() (r: i64)
{
    let i: i64 = 0
    let s: i64 = 0
    let j: i64 = 0
    mut i = 0
    while i < g_str_const_count {
        mut s = __mem_load(g_str_const + i * 8)
        mut j = 0
        while __byte_load(s, j) != 0 {
            mut r = img8(__byte_load(s, j))
            mut j = j + 1
        }
        mut r = img8(0)
        mut i = i + 1
    }
    mut r = 0
}

// Work out where everything goes.  code_size is the size of g_code.
fn mx_layout(code_size: i64) (r: i64)
{
    mut g_mx_body_size = code_size + count_str_data()
    // __TEXT covers the headers, the code and the strings, rounded up to
    // the 16 KiB page size of arm64 macOS.
    mut g_mx_text_size = ((1024 + g_mx_body_size + 16383) / 16384) * 16384
    // __LINKEDIT starts with two 16-byte symbols and a 32-byte string
    // table; the signature follows and covers everything before it.
    mut g_mx_sig_off = g_mx_text_size + 64
    mut g_mx_nhash = (g_mx_sig_off + 4095) / 4096
    // SuperBlob header (12) + one index entry (8) + CodeDirectory (88)
    // + identifier "a.out" with its zero (6) + the page hashes.
    mut g_mx_sig_size = 114 + g_mx_nhash * 32
    mut r = 0
}

// LC_SEGMENT_64 (72 bytes).  Only __TEXT (prot 5 = read + execute) has a
// section header following it.
fn mx_segment(name: i64, vmaddr: i64, vmsize: i64, fileoff: i64, filesize: i64, prot: i64) (r: i64)
{
    let nsects: i64 = 0
    mut nsects = 0
    if prot == 5 {
        mut nsects = 1
    }
    mut r = img32(0x19)
    mut r = img32(72 + nsects * 80)
    mut r = img_name(name, 16)
    mut r = img64(vmaddr)
    mut r = img64(vmsize)
    mut r = img64(fileoff)
    mut r = img64(filesize)
    mut r = img32(prot)
    mut r = img32(prot)
    mut r = img32(nsects)
    mut r = img32(0)
}

// mach_header_64 and the three segments.  base is the load address of
// __TEXT (4 GiB, right above __PAGEZERO).
fn mx_header_segments(base: i64) (r: i64)
{
    let le_size: i64 = 0
    // magic, CPU_TYPE_ARM64, CPU_SUBTYPE_ARM64_ALL, MH_EXECUTE
    mut r = img32(0xFEEDFACF)
    mut r = img32(0x0100000C)
    mut r = img32(0)
    mut r = img32(2)
    // 12 load commands, 624 bytes
    mut r = img32(12)
    mut r = img32(624)
    // MH_NOUNDEFS | MH_DYLDLINK | MH_TWOLEVEL | MH_PIE
    mut r = img32(0x00200085)
    mut r = img32(0)
    mut r = mx_segment("__PAGEZERO", 0, base, 0, 0, 0)
    mut r = mx_segment("__TEXT", base, g_mx_text_size, 0, g_mx_text_size, 5)
    // section_64 __TEXT,__text: addr, size, offset, align 2^2, no
    // relocations, S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS
    mut r = img_name("__text", 16)
    mut r = img_name("__TEXT", 16)
    mut r = img64(base + 1024)
    mut r = img64(g_mx_body_size)
    mut r = img32(1024)
    mut r = img32(2)
    mut r = img32(0)
    mut r = img32(0)
    mut r = img32(0x80000400)
    mut r = img32(0)
    mut r = img32(0)
    mut r = img32(0)
    mut le_size = g_mx_sig_off + g_mx_sig_size - g_mx_text_size
    mut r = mx_segment("__LINKEDIT", base + g_mx_text_size, ((le_size + 16383) / 16384) * 16384, g_mx_text_size, le_size, 1)
}

// The load commands that describe __LINKEDIT and tie the program to dyld.
fn mx_dyld_commands() (r: i64)
{
    let i: i64 = 0
    // LC_DYLD_INFO_ONLY: no rebases, binds or exports
    mut r = img32(0x80000022)
    mut r = img32(48)
    mut i = 0
    while i < 10 {
        mut r = img32(0)
        mut i = i + 1
    }
    // LC_SYMTAB: 2 symbols, 32 bytes of strings
    mut r = img32(2)
    mut r = img32(24)
    mut r = img32(g_mx_text_size)
    mut r = img32(2)
    mut r = img32(g_mx_text_size + 32)
    mut r = img32(32)
    // LC_DYSYMTAB: no local symbols, 2 defined external, none undefined
    mut r = img32(0xB)
    mut r = img32(80)
    mut r = img32(0)
    mut r = img32(0)
    mut r = img32(0)
    mut r = img32(2)
    mut r = img32(2)
    mut r = img32(0)
    mut i = 0
    while i < 12 {
        mut r = img32(0)
        mut i = i + 1
    }
    // LC_LOAD_DYLINKER
    mut r = img32(0xE)
    mut r = img32(32)
    mut r = img32(12)
    mut r = img_name("/usr/lib/dyld", 20)
}

// LC_UUID, LC_BUILD_VERSION, LC_MAIN, LC_LOAD_DYLIB, LC_CODE_SIGNATURE.
fn mx_main_commands(main_off: i64) (r: i64)
{
    // LC_UUID: the 16 bytes are filled in by mx_uuid()
    mut r = img32(0x1B)
    mut r = img32(24)
    mut g_mx_uuid_pos = g_img_pos
    mut g_img_pos = g_img_pos + 16
    // LC_BUILD_VERSION: platform macOS, minos 11.0, sdk 11.0, no tools
    mut r = img32(0x32)
    mut r = img32(24)
    mut r = img32(1)
    mut r = img32(0x000B0000)
    mut r = img32(0x000B0000)
    mut r = img32(0)
    // LC_MAIN: file offset of main, default stack size
    mut r = img32(0x80000028)
    mut r = img32(24)
    mut r = img64(1024 + main_off)
    mut r = img64(0)
    // LC_LOAD_DYLIB libSystem: name offset, timestamp, current and
    // compatibility version 1.0.0
    mut r = img32(0xC)
    mut r = img32(56)
    mut r = img32(24)
    mut r = img32(2)
    mut r = img32(0x00010000)
    mut r = img32(0x00010000)
    mut r = img_name("/usr/lib/libSystem.B.dylib", 32)
    // LC_CODE_SIGNATURE
    mut r = img32(0x1D)
    mut r = img32(16)
    mut r = img32(g_mx_sig_off)
    mut r = img32(g_mx_sig_size)
}

// One nlist_64 entry: defined external symbol in section 1.
fn mx_symbol(strx: i64, desc: i64, value: i64) (r: i64)
{
    mut r = img32(strx)
    mut r = img8(0x0F)
    mut r = img8(1)
    mut r = img8(desc)
    mut r = img8(0)
    mut r = img64(value)
}

// Symbol table and string table at the start of __LINKEDIT.
fn mx_symtab(base: i64, main_off: i64) (r: i64)
{
    mut g_img_pos = g_mx_text_size
    // __mh_execute_header is REFERENCED_DYNAMICALLY (0x10), as ld marks it
    mut r = mx_symbol(2, 0x10, base)
    mut r = mx_symbol(22, 0, base + 1024 + main_off)
    mut r = img8(32)
    mut r = img8(0)
    mut r = img_name("__mh_execute_header", 20)
    mut r = img_name("_main", 6)
    mut r = 0
}

// LC_UUID content: the first 16 bytes of the SHA-256 of everything before
// the signature (with the UUID field still zero), marked as a version 3,
// variant 1 UUID.
fn mx_uuid() (r: i64)
{
    let digest: i64 = 0
    let i: i64 = 0
    mut digest = malloc(32)
    mut r = sha256(g_img, g_mx_sig_off, digest)
    __byte_store(digest, 6, (__byte_load(digest, 6) & 15) | 48)
    __byte_store(digest, 8, (__byte_load(digest, 8) & 63) | 128)
    mut i = 0
    while i < 16 {
        __byte_store(g_img, g_mx_uuid_pos + i, __byte_load(digest, i))
        mut i = i + 1
    }
    mut r = 0
}

// Ad-hoc code signature at g_mx_sig_off.
fn mx_signature() (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    mut g_img_pos = g_mx_sig_off
    // SuperBlob: CSMAGIC_EMBEDDED_SIGNATURE, length, 1 blob
    mut r = img32be(0xFADE0CC0)
    mut r = img32be(g_mx_sig_size)
    mut r = img32be(1)
    // index entry: CSSLOT_CODEDIRECTORY at offset 20
    mut r = img32be(0)
    mut r = img32be(20)
    // CodeDirectory: magic, length, version 2.4, CS_ADHOC | CS_LINKER_SIGNED
    mut r = img32be(0xFADE0C02)
    mut r = img32be(g_mx_sig_size - 20)
    mut r = img32be(0x00020400)
    mut r = img32be(0x00020002)
    // hashOffset, identOffset, nSpecialSlots, nCodeSlots, codeLimit
    mut r = img32be(94)
    mut r = img32be(88)
    mut r = img32be(0)
    mut r = img32be(g_mx_nhash)
    mut r = img32be(g_mx_sig_off)
    // hashSize 32, hashType SHA-256, platform 0, pageSize 2^12
    mut r = img8(32)
    mut r = img8(2)
    mut r = img8(0)
    mut r = img8(12)
    // spare2, scatterOffset, teamOffset, spare3, codeLimit64
    mut r = img32be(0)
    mut r = img32be(0)
    mut r = img32be(0)
    mut r = img32be(0)
    mut r = img32be(0)
    mut r = img32be(0)
    // execSegBase 0, execSegLimit = size of __TEXT, execSegFlags =
    // CS_EXECSEG_MAIN_BINARY (64-bit fields)
    mut r = img32be(0)
    mut r = img32be(0)
    mut r = img32be(0)
    mut r = img32be(g_mx_text_size)
    mut r = img32be(0)
    mut r = img32be(1)
    mut r = img_name("a.out", 6)
    // one hash per 4096-byte page; the last page stops at the signature
    mut i = 0
    while i < g_mx_nhash {
        mut n = g_mx_sig_off - i * 4096
        if n > 4096 {
            mut n = 4096
        }
        mut r = sha256(g_img + i * 4096, n, g_img + g_img_pos)
        mut g_img_pos = g_img_pos + 32
        mut i = i + 1
    }
    mut r = 0
}

// Create the output file as a new executable (mode 0755) and write the
// image.  The old file is removed first rather than overwritten: macOS
// caches the signature of a file it has already run, and a new file also
// gets the executable mode even where an old one did not have it.
// A failed open is not tested on its own: macOS returns the error number
// as a small positive value, which looks like a file descriptor.  A write
// that does not return the full size catches both a failed open and a
// failed write on every host.
fn img_save(path: i64, size: i64) (r: i64)
{
    let fp: i64 = 0
    let n: i64 = 0
    mut r = remove_output(path)
    mut fp = fopen_exec(path)
    mut n = sys_write(fp, g_img, size)
    if n == size {
        mut r = fclose(fp)
        mut r = 0
    } else {
        mut r = compile_error("cannot write the output file", path)
        mut r = 1
    }
}

fn write_macho_exec(path: i64, code_size: i64) (r: i64)
{
    let base: i64 = 0
    let main_off: i64 = 0
    let total: i64 = 0
    mut main_off = fn_lookup("main")
    if g_target_isa == 1 {
        mut r = compile_error("Mach-O executables are only supported for aarch64", 0)
        mut main_off = 0 - 1
    }
    // A program without main is reported by do_codegen before any writer
    // runs; the test here only keeps this function safe on its own.
    if main_off < 0 {
        mut r = 1
    } else {
        mut base = 1 << 32
        mut r = mx_layout(code_size)
        mut total = g_mx_sig_off + g_mx_sig_size
        mut g_img = malloc(total + 16384)
        mut g_img_pos = 0
        mut r = mx_header_segments(base)
        mut r = mx_dyld_commands()
        mut r = mx_main_commands(main_off)
        mut r = patch_str_adrs(code_size)
        mut g_img_pos = 1024
        mut r = img_copy(g_code, code_size)
        mut r = img_str_data()
        mut r = mx_symtab(base, main_off)
        mut r = mx_uuid()
        mut r = mx_signature()
        mut r = img_save(path, total)
        if r == 0 {
            puts("Mach-O exec written")
        }
    }
}

fn write_macho(path: i64, code_size: i64) (r: i64)
{
    let fp: i64 = 0
    let text_off: i64 = 0
    let sym_off: i64 = 0
    let str_off: i64 = 0
    let str_size: i64 = 0
    let reloc_off: i64 = 0
    mut fp = fopen(path, "w")
    if fp == 0 {
        puts("Cannot open output file")
        mut r = 1
    } else {
        let str_data_size: i64 = 0
        mut text_off = 32 + 152 + 16 + 24
        mut str_data_size = count_str_data()
        let n_relocs: i64 = 0
        mut n_relocs = count_ext_relocs()
        mut reloc_off = text_off + code_size + str_data_size
        mut sym_off = reloc_off + n_relocs * 8
        mut str_off = sym_off + (1 + g_ext_count) * 16
        mut str_size = count_ext_str()
        mut r = write_header(fp, 3, 152 + 16 + 24)
        mut r = write_segment(fp, text_off, code_size + str_data_size)
        mut r = write_section2(fp, text_off, code_size + str_data_size, reloc_off, n_relocs)
        mut r = write_version(fp)
        mut r = write_symtab_header2(fp, sym_off, 1 + g_ext_count, str_off, str_size)
        mut r = patch_str_adrs(code_size)
        mut r = write_code_bytes(fp, code_size)
        mut r = write_str_data(fp)
        mut r = write_ext_relocs(fp)
        mut r = write_nlist(fp, 0)
        mut r = write_ext_nlist(fp)
        mut r = write_main_sym(fp)
        mut r = write_ext_names(fp)
        mut r = fclose(fp)
        puts("Mach-O written")
        mut r = 0
    }
}
fn find_main() (r: i64)
{
    mut r = fn_lookup("main")
}

fn write_symtab_header2(fp: i64, sym_off: i64, nsyms: i64, str_off: i64, str_size: i64) (r: i64)
{
    mut r = write32(fp, 2)
    mut r = write32(fp, 24)
    mut r = write32(fp, sym_off)
    mut r = write32(fp, nsyms)
    mut r = write32(fp, str_off)
    mut r = write32(fp, str_size)
    mut r = 0
}

fn write_code_bytes(fp: i64, code_size: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < code_size {
        mut r = write_byte(fp, __byte_load(g_code, i))
        mut i = i + 1
    }
    mut r = 0
}

fn write_nlist(fp: i64, code_off: i64) (r: i64)
{
    mut r = write32(fp, 1)
    mut r = write_byte(fp, 0x0F)
    mut r = write_byte(fp, 1)
    mut r = write16(fp, 0)
    mut r = write64(fp, code_off + find_main())
    mut r = 0
}

fn write_main_sym(fp: i64) (r: i64)
{
    mut r = write_byte(fp, 0)
    mut r = write_str(fp, "_main")
    mut r = 0
}
fn write32_bytes(buf: i64, val: i64) (r: i64)
{
    __byte_store(buf, 0, val & 255)
    __byte_store(buf, 1, (val >> 8) & 255)
    __byte_store(buf, 2, (val >> 16) & 255)
    __byte_store(buf, 3, (val >> 24) & 255)
    mut r = 0
}

fn write32(fp: i64, val: i64) (r: i64)
{
    let buf: i64 = 0
    mut buf = malloc(4)
    mut r = write32_bytes(buf, val)
    mut r = fwrite(buf, 1, 4, fp)
    free(buf)
}

fn write16(fp: i64, val: i64) (r: i64)
{
    let buf: i64 = 0
    mut buf = malloc(2)
    __byte_store(buf, 0, val & 255)
    __byte_store(buf, 1, (val >> 8) & 255)
    mut r = fwrite(buf, 1, 2, fp)
    free(buf)
}

fn write64(fp: i64, val: i64) (r: i64)
{
    let buf: i64 = 0
    mut buf = malloc(8)
    let i: i64 = 0
    mut i = 0
    while i < 8 {
        __byte_store(buf, i, (val >> (i * 8)) & 255)
        mut i = i + 1
    }
    mut r = fwrite(buf, 1, 8, fp)
    free(buf)
}

fn write_byte(fp: i64, val: i64) (r: i64)
{
    let buf: i64 = 0
    mut buf = malloc(1)
    __byte_store(buf, 0, val & 255)
    mut r = fwrite(buf, 1, 1, fp)
    free(buf)
}

fn write_str(fp: i64, s: i64) (r: i64)
{
    let len: i64 = 0
    mut len = 0
    let c: i32 = 0
    mut c = __byte_load(s, 0)
    while c != 0 {
        mut len = len + 1
        mut c = __byte_load(s + len, 0)
    }
    let buf: i64 = 0
    mut buf = malloc(16)
    let i: i64 = 0
    mut i = 0
    while i < len {
        __byte_store(buf, i, __byte_load(s, i))
        mut i = i + 1
    }
    mut i = len
    while i < 16 {
        __byte_store(buf, i, 0)
        mut i = i + 1
    }
    mut r = fwrite(buf, 1, 16, fp)
    free(buf)
}

fn init_parser1() (r: i64)
{
    mut g_tok_type = malloc(2097152)
    mut g_tok_val = malloc(2097152)
    mut g_tok_line = malloc(2097152)
    mut g_bool_fn = malloc(65536)
    mut g_bool_glob = malloc(65536)
    mut g_bool_var = malloc(65536)
    mut g_bool_var_is = malloc(65536)
    mut g_ast_kind = malloc(1048576)
    mut g_ast_val = malloc(1048576)
    mut g_sf_struct = malloc(65536)
    mut g_sf_field = malloc(65536)
    mut g_sf_off = malloc(65536)
    mut g_st_name = malloc(65536)
    mut g_st_size = malloc(65536)
    mut g_glob_name = malloc(4096)
    mut g_glob_off = malloc(4096)
    mut g_glob_val = malloc(4096)
    mut g_graph_transforms = malloc(4096)
    mut g_graph_types = malloc(4096)
    mut g_graph_reduces = malloc(4096)
    mut g_graph_closures = malloc(4096)
    mut g_call_fn_name = malloc(16)
    __byte_store(g_call_fn_name, 0, 95)
    __byte_store(g_call_fn_name, 1, 95)
    __byte_store(g_call_fn_name, 2, 99)
    __byte_store(g_call_fn_name, 3, 97)
    __byte_store(g_call_fn_name, 4, 108)
    __byte_store(g_call_fn_name, 5, 108)
    __byte_store(g_call_fn_name, 6, 95)
    __byte_store(g_call_fn_name, 7, 102)
    __byte_store(g_call_fn_name, 8, 110)
    __byte_store(g_call_fn_name, 9, 0)
    mut g_graph_src_uris = malloc(256)
    mut g_graph_sink_uris = malloc(256)
    mut g_graph_block_starts = malloc(256)
    mut g_route_state = malloc(1024)
    mut r = 0
}

fn route_add(name: i64) (r: i64)
{
    mut g_route_name = name
    mut g_route_count = g_route_count + 1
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
    __mem_store(ac + cnt * 8, cond_node)
    __mem_store(ac + 512 + cnt * 8, __mem_load(g_route_state + 16))
    __mem_store(ah + cnt * 8, handler_name)
    mut cnt = cnt + 1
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
    mut g_enum_has_arg = malloc(4096)
    mut r = 0
}

fn init_parser() (r: i64)
{
    mut r = init_parser1()
    mut r = init_parser2()
    mut g_ast_count = 0
    mut r = emit_node(0, 0, 0, 0, 0)
    mut g_str_pos = 0
    mut g_tok_count = 0
    mut g_tok_idx = 0
    mut r = 0
}

fn init_codegen1() (r: i64)
{
    mut g_code = malloc(8388608)
    mut g_var_name = malloc(16384)
    mut g_var_off = malloc(16384)
    mut g_var_type = malloc(16384)
    mut g_fn_name = malloc(16384)
    mut g_fn_off = malloc(16384)
    mut g_fn_is_coro = malloc(16384)
    mut g_break_list = malloc(8192)
    mut g_cont_list = malloc(8192)
    mut r = 0
}

fn init_codegen2() (r: i64)
{
    mut g_patch_pos = malloc(262144)
    mut g_patch_name = malloc(262144)
    mut g_ext_name = malloc(262144)
    mut g_ext_pos = malloc(262144)
    mut g_str_const = malloc(262144)
    mut g_adr_patch_pos = malloc(262144)
    mut g_adr_patch_idx = malloc(262144)
    mut g_fn_adr_patch_pos = malloc(4096)
    mut g_fn_adr_patch_name = malloc(4096)
    mut r = 0
}

fn init_codegen() (r: i64)
{
    mut r = init_codegen1()
    mut r = init_codegen2()
    mut g_code_pos = 0
    mut g_var_count = 0
    mut g_fn_count = 0
    mut r = type_init()
    mut g_patch_count = 0
    mut g_ext_count = 0
    mut g_str_const_count = 0
    mut g_fn_adr_patch_count = 0
    mut r = 0
}
fn do_parse(arg1_ptr: i64) (r: i64)
{
    let fp: i64 = 0
    mut fp = -1
    if arg1_ptr == 0 {
        mut r = compile_error("no input file", 0)
    } else {
        mut fp = fopen(arg1_ptr, "r")
        // A failed open is a negative number on Linux, and on macOS
        // (aarch64) since __syscall negates the error number there.  On
        // FreeBSD and on macOS for x86-64 the raw system call still returns
        // the positive error number, which looks like a file descriptor:
        // 2 (ENOENT) for a missing file.  Descriptors 0 to 2 are taken, so
        // a real one is 3 or more.  Other error numbers (13, EACCES) are
        // still not detected on those two.
        if fp < 3 {
            mut r = compile_error("cannot open input file", arg1_ptr)
            mut fp = -1
        }
    }
    if fp < 0 {
        mut r = 1
    } else {
        mut g_src = malloc(1048576)
        mut g_size = fread(g_src, 1, 1048575, fp)
        fclose(fp)
        mut r = init_parser()
        mut r = type_init()
        mut r = lex()
        mut g_tok_idx = 0
        mut r = parse_program()
        puts("PARSE DONE")
        mut r = type_check_pass(g_func_list)
        mut r = 0
        if g_compile_errors > 0 {
            mut r = 1
        }
    }
}

fn type_check_pass(func_list: i64) (r: i64)
{
    let nd: i64 = 0
    mut nd = func_list
    mut r = 0
    while nd > 0 {
        let fn_node: i64 = 0
        mut fn_node = __mem_load(g_ast_a + nd * 8)
        if fn_node > 0 {
            let fname: i64 = 0
            mut fname = __mem_load(g_ast_val + fn_node * 8)
            let params: i64 = 0
            mut params = __mem_load(g_ast_a + fn_node * 8)
            let rets: i64 = 0
            mut rets = __mem_load(g_ast_b + fn_node * 8)
            let body: i64 = 0
            mut body = __mem_load(g_ast_c + fn_node * 8)
            mut r = check_block_types(body, fname)
        }
        mut nd = __mem_load(g_ast_b + nd * 8)
    }
    mut r = 0
}

fn check_block_types(nd: i64, fname: i64) (r: i64)
{
    let s: i64 = 0
    let after_return: i64 = 0
    mut s = nd
    while s > 0 {
        let k: i64 = 0
        mut k = __mem_load(g_ast_kind + s * 8)
        if k == 20 {
            let stmt: i64 = 0
            mut stmt = __mem_load(g_ast_a + s * 8)
            if stmt > 0 {
                if after_return == 1 {
                    puts("TYPE WARN: unreachable code after return")
                    mut after_return = 0
                }
                mut r = check_stmt_types(stmt, fname)
                if r == 1 {
                    mut after_return = 1
                }
            }
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            if after_return == 1 {
                puts("TYPE WARN: unreachable code after return")
            }
            mut r = check_stmt_types(s, fname)
            mut s = 0
        }
    }
    mut r = 0
}

fn check_stmt_types(nd: i64, fname: i64) (r: i64)
{
    let k: i64 = 0
    mut k = __mem_load(g_ast_kind + nd * 8)
    if k == 10 {
        let ty: i64 = 0
        mut ty = __mem_load(g_ast_a + nd * 8)
        if ty > 0 {
            let b0: i64 = 0
            mut b0 = __byte_load(ty, 0)
            if b0 == 0 {
                puts("TYPE WARN: null type in let")
            }
        }
        let init: i64 = 0
        mut init = __mem_load(g_ast_b + nd * 8)
        if init == 0 {
            let name: i64 = 0
            mut name = __mem_load(g_ast_val + nd * 8)
            if name > 0 {
                puts("TYPE WARN: uninitialized variable")
            }
        }
    }
    if k == 12 {
        let cond: i64 = 0
        mut cond = __mem_load(g_ast_a + nd * 8)
        if cond == 0 {
            puts("TYPE WARN: while with empty condition")
        }
    }
    mut r = 0
    if k == 14 {
        mut r = 1
    }
}
// === DFVM Bytecode Emitter ===
fn dfvm_nop() (r: i64) { mut r = 0 }
// Float operation stubs for the alang DFVM interpreter.
// These use simple integer approximations since alang cannot do
// native floating-point operations. The C and Swift DFVM interpreters
// implement these with native float types.
// Floats are stored as IEEE 754 double bits in i64 values.
fn dfvm_fadd(a: i64, b: i64) (r: i64) {
    // Approximate: treat as fixed-point (shift right 20, add, shift left)
    mut r = ((a >> 20) + (b >> 20)) << 20
}
fn dfvm_fsub(a: i64, b: i64) (r: i64) {
    mut r = ((a >> 20) - (b >> 20)) << 20
}

fn dfvm_fmul(a: i64, b: i64) (r: i64) {
    mut r = ((a >> 20) * (b >> 20)) << 20
}

fn dfvm_fdiv(a: i64, b: i64) (r: i64) {
    if b == 0 { mut r = 0 } else {
        mut r = ((a >> 20) / (b >> 20)) << 20
    }
}

fn dfvm_f2i(a: i64) (r: i64) {
    mut r = a >> 20
}

fn dfvm_i2f(a: i64) (r: i64) {
    mut r = a << 20
}

fn dfvm_make_float(ip: i64, fv: i64, fd: i64) (r: i64) {
    let div_i: i64 = 0
    let j: i64 = 0
    mut div_i = 1
    mut j = 0
    while j < fd {
        mut div_i = div_i * 10
        mut j = j + 1
    }
    mut r = (ip << 20) + ((fv << 20) / div_i)
}

// Copies the string s to the end of the string area of the DFVM program
// and returns its offset there.  The code generator calls it for string
// constants, the interpreter for strings made while a program runs.
//
// It used to keep a table that was meant to hand out the same offset for
// the same string again.  The table was searched by address, not by
// text; its entries were two slots wide but written one slot apart, so
// a hit on any entry but the last returned the address of the next
// string as the offset; and it had no bound, so the 1024th string wrote
// past its end.  Every string is simply added now, and the bound of the
// area is checked.
fn dfvm_str_add(s: i64) (r: i64)
{
    let off: i64 = 0
    let len: i64 = 0
    let ss: i64 = 0
    let sbuf: i64 = 0
    let spos: i64 = 0
    let ch: i64 = 0
    mut ss = s
    mut sbuf = g_dfvm_str_buf
    mut spos = g_dfvm_str_buf_pos
    mut len = 0
    mut ch = __byte_load(ss, len)
    while ch != 0 {
        mut len = len + 1
        mut ch = __byte_load(ss, len)
    }
    if spos + len + 1 > 1048576 {
        mut r = err_puts("error: DFVM string area is full (1 MiB)")
        mut r = err_newline()
        mut r = sys_exit(1)
    }
    mut off = spos
    mut len = 0
    mut ch = __byte_load(ss, len)
    while ch != 0 {
        __byte_store(sbuf, spos, ch)
        mut spos = spos + 1
        mut len = len + 1
        mut ch = __byte_load(ss, len)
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
    let sv: i64 = 0
    mut sv = val
    mut code = __mem_load(sg)
    mut pos = __mem_load(sg + 8)
    if pos >= g_dfvm_code_cap {
        mut code = dfvm_grow_code(sg, code, pos)
    }
    __byte_store(code, pos, sv & 255)
    mut r = dfvm_nop()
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
    let ssg: i64 = 0
    mut ssg = sg
    mut r = dfvm_byte(ssg, val & 255)
    mut r = dfvm_byte(ssg, (val >> 8) & 255)
    mut r = 0
}

fn dfvm_u32(sg: i64, val: i64) (r: i64)
{
    let ssg: i64 = 0
    mut ssg = sg
    mut r = dfvm_byte(ssg, val & 255)
    mut r = dfvm_byte(ssg, (val >> 8) & 255)
    mut r = dfvm_byte(ssg, (val >> 16) & 255)
    mut r = dfvm_byte(ssg, (val >> 24) & 255)
    mut r = 0
}

fn dfvm_i64(sg: i64, val: i64) (r: i64)
{
    let ssg: i64 = 0
    mut ssg = sg
    mut r = dfvm_byte(ssg, val & 255)
    mut r = dfvm_byte(ssg, (val >> 8) & 255)
    mut r = dfvm_byte(ssg, (val >> 16) & 255)
    mut r = dfvm_byte(ssg, (val >> 24) & 255)
    mut r = dfvm_byte(ssg, (val >> 32) & 255)
    mut r = dfvm_byte(ssg, (val >> 40) & 255)
    mut r = dfvm_byte(ssg, (val >> 48) & 255)
    mut r = dfvm_byte(ssg, (val >> 56) & 255)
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

fn dfvm_fn_lookup(sg: i64, name: i64) (r: i64)
{
    let fns: i64 = 0
    let count: i64 = 0
    let i: i64 = 0
    mut fns = __mem_load(sg + 72)
    mut count = __mem_load(sg + 80)
    mut r = 0 - 1
    mut i = 0
    while i < count {
        if my_str_eq(__mem_load(fns + i * 16), name) == 1 {
            mut r = i
            mut i = count
        }
        mut i = i + 1
    }
}

fn dfvm_fn_add(sg: i64, name: i64) (r: i64)
{
    let fns: i64 = 0
    let count: i64 = 0
    let sn: i64 = 0
    let sp: i64 = 0
    let nc: i64 = 0
    mut sn = name
    mut fns = __mem_load(sg + 72)
    mut count = __mem_load(sg + 80)
    if count >= 65536 {
        mut r = compile_error("too many functions for DFVM output (limit 65536)", 0)
        mut count = 65535
    }
    mut nc = count + 1
    __mem_store(fns + count * 16, sn)
    mut sp = dfvm_pos(sg)
    __mem_store(sg + 80, nc)
    __mem_store(fns + count * 16 + 8, sp)
    mut r = count
}

// === DFVM assembly text (--emit-dfvm-asm) ===
// With --emit-dfvm-asm the emitter below writes DFVM assembly text instead
// of bytecode: one instruction per line, with names where the bytecode has
// slot numbers and code offsets.  dfvm/ASSEMBLY.md describes the text, and
// the DFVM assembler (selfhost/dfvm_as.al) turns it into bytecode again.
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
fn da_str(s: i64) (r: i64)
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
fn da_quoted(s: i64) (r: i64)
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
fn dfvm_mnemonic(op: i64) (r: i64)
{
    mut r = "?"
    if op == 4 { mut r = "push_null" }
    if op == 16 { mut r = "i64.add" }
    if op == 17 { mut r = "i64.sub" }
    if op == 18 { mut r = "i64.mul" }
    if op == 19 { mut r = "i64.div" }
    if op == 20 { mut r = "i64.rem" }
    if op == 25 { mut r = "i64.neg" }
    if op == 32 { mut r = "i64.eq" }
    if op == 33 { mut r = "i64.ne" }
    if op == 34 { mut r = "i64.lt" }
    if op == 35 { mut r = "i64.le" }
    if op == 36 { mut r = "i64.gt" }
    if op == 37 { mut r = "i64.ge" }
    if op == 48 { mut r = "i64.and" }
    if op == 49 { mut r = "i64.or" }
    if op == 50 { mut r = "i64.xor" }
    if op == 51 { mut r = "i64.eqz" }
    if op == 52 { mut r = "i64.shl" }
    if op == 53 { mut r = "i64.shr" }
    if op == 64 { mut r = "push_local" }
    if op == 65 { mut r = "pop_local" }
    if op == 66 { mut r = "push_global" }
    if op == 67 { mut r = "pop_global" }
    if op == 68 { mut r = "pop" }
    if op == 80 { mut r = "br" }
    if op == 81 { mut r = "br_if" }
    if op == 82 { mut r = "br_ifz" }
    if op == 84 { mut r = "ret" }
    if op == 144 { mut r = "yield" }
    if op == 145 { mut r = "coro_ret" }
    if op == 255 { mut r = "halt" }
}

// The assembly name of a builtin (operand of call_builtin).  Builtins
// without a name here are written as their number.
fn dfvm_builtin_name(bid: i64) (r: i64)
{
    mut r = 0
    if bid == 1 { mut r = "println_i64" }
    if bid == 2 { mut r = "print_i64" }
    if bid == 3 { mut r = "unknown" }
    if bid == 4 { mut r = "println_str" }
    if bid == 5 { mut r = "print_str" }
    if bid == 6 { mut r = "fadd" }
    if bid == 7 { mut r = "fsub" }
    if bid == 8 { mut r = "fmul" }
    if bid == 9 { mut r = "fdiv" }
    if bid == 10 { mut r = "f2i" }
    if bid == 11 { mut r = "i2f" }
    if bid == 12 { mut r = "fprint" }
    if bid == 13 { mut r = "make_f64" }
    if bid == 14 { mut r = "coro_create" }
    if bid == 15 { mut r = "coro_resume" }
    if bid == 16 { mut r = "coro_done" }
    if bid == 17 { mut r = "chan_create" }
    if bid == 18 { mut r = "chan_send" }
    if bid == 19 { mut r = "chan_recv" }
    if bid == 20 { mut r = "sched_create" }
    if bid == 21 { mut r = "sched_spawn" }
    if bid == 22 { mut r = "sched_run" }
    if bid == 23 { mut r = "chan_send_b" }
    if bid == 24 { mut r = "chan_recv_b" }
    if bid == 25 { mut r = "str_fmt_int" }
    if bid == 26 { mut r = "str_cat" }
    if bid == 27 { mut r = "str_cmp" }
    if bid == 28 { mut r = "str_len" }
    if bid == 29 { mut r = "str_eq" }
    if bid == 30 { mut r = "str_at" }
    if bid == 31 { mut r = "alloc" }
    if bid == 32 { mut r = "coro_self" }
    if bid == 33 { mut r = "coro_switch" }
    if bid == 34 { mut r = "yield_to" }
    if bid == 35 { mut r = "coro_port" }
    if bid == 36 { mut r = "alloca" }
}

// Start an instruction line: four spaces and the name.
fn da_ins_start(name: i64) (r: i64)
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
fn dfvm_ins_str(s: i64) (r: i64)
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
fn dfvm_ins_slot(op: i64, slot: i64, name: i64) (r: i64)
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

// call @NAME NARGS.  In the bytecode the operand is the callee's code
// offset, which is only known once the callee has been emitted, so the
// place is remembered and filled in by dfvm_fix_calls.  (It used to be
// written at once, and a call to a function defined further down the file
// went to the first function instead.)
fn dfvm_ins_call(fnidx: i64, nargs: i64) (r: i64)
{
    let fns: i64 = 0
    let n: i64 = 0
    if g_dfvm_text == 1 {
        mut fns = __mem_load(g_dfvm + 72)
        mut r = da_ins_start("call @")
        mut r = da_str(__mem_load(fns + fnidx * 16))
        mut r = da_ch(32)
        mut r = da_int(nargs)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 96)
        mut n = g_dfvm_fix_count
        if n >= 65536 {
            mut r = compile_error("too many calls for DFVM bytecode (limit 65536)", 0)
        } else {
            __mem_store(g_dfvm_fix + n * 16, dfvm_pos(g_dfvm))
            __mem_store(g_dfvm_fix + n * 16 + 8, fnidx)
            mut g_dfvm_fix_count = n + 1
        }
        mut r = dfvm_u32(g_dfvm, dfvm_fn_offset(g_dfvm, fnidx))
        mut r = dfvm_byte(g_dfvm, nargs)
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
        if store == 0 {
            if ty == 0 {
                mut r = da_ins_start("i64.load")
            } else {
                mut r = da_ins_start("i64.load8_u")
            }
        } else {
            if ty == 0 {
                mut r = da_ins_start("i64.store")
            } else {
                mut r = da_ins_start("i64.store8")
            }
        }
        mut r = da_ch(10)
    } else {
        mut r = dfvm_byte(g_dfvm, 70 + store)
        mut r = dfvm_byte(g_dfvm, ty)
        mut r = dfvm_u32(g_dfvm, 0)
    }
    mut r = 0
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

// push_fn_name @NAME: a function named as a value, which is how
// __coro_create gets the function of a coroutine.  The bytecode has the
// name as a string and looks the function up when the coroutine is made;
// machine code has the address of the function.  Every name that is not
// a variable is written this way.
fn dfvm_ins_fn_name(name: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start("push_fn_name @")
        mut r = da_str(name)
        mut r = da_ch(10)
    } else {
        mut r = dfvm_ins_str(name)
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

// ".func @NAME" starts a function in the text.  (The bytecode records the
// function in its function table instead, see dfvm_fn_add.)
fn dfvm_func_begin(name: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_str(".func @")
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
fn dfvm_slot_decl(kind: i64, name: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start(kind)
        mut r = da_ch(32)
        mut r = da_str(name)
        mut r = da_str(": i64")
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
fn dfvm_var_add(name: i64, off: i64) (r: i64)
{
    let sn: i64 = 0
    mut sn = name
    mut r = var_add(sn, off)
    mut r = var_type_add(sn, 0)
    mut r = 0
}

// 1 when the expression nd is a float: a float literal, a local that is
// one, the sum, difference, product or quotient of a float and
// anything, or a call of __fadd, __fsub, __fmul, __fdiv or __i2f.
fn dfvm_is_float(nd: i64) (r: i64)
{
    let snd: i64 = 0
    let k: i64 = 0
    let v: i64 = 0
    let f: i64 = 0
    mut snd = nd
    mut f = 0
    if snd > 0 {
        mut k = ast_field(snd, g_ast_kind)
        mut v = ast_field(snd, g_ast_val)
        if k == 26 {
            mut f = 1
        }
        if k == 3 {
            mut f = var_type_lookup(v)
        }
        if k == 5 {
            if dfvm_float_op(v) > 0 {
                mut f = dfvm_is_float(ast_field(snd, g_ast_a))
                if f == 0 {
                    mut f = dfvm_is_float(ast_field(snd, g_ast_b))
                }
            }
        }
        if k == 4 {
            if __byte_load(v, 0) == 95 {
                if __byte_load(v, 1) == 95 {
                    if __byte_load(v, 2) == 102 {
                        if __byte_load(v, 3) == 97 { mut f = 1 }
                        if __byte_load(v, 3) == 115 { mut f = 1 }
                        if __byte_load(v, 3) == 109 { mut f = 1 }
                        if __byte_load(v, 3) == 100 { mut f = 1 }
                    }
                    if __byte_load(v, 2) == 105 {
                        if __byte_load(v, 3) == 50 {
                            if __byte_load(v, 4) == 102 { mut f = 1 }
                        }
                    }
                }
            }
        }
    }
    mut r = f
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

// The integer comparison for the float comparison op (< > <= >=), 0 for
// any other operator: a < b is decided by comparing the bits of a - b
// with 0, which is right for negative numbers too.
fn dfvm_float_cmp(op: i64) (r: i64)
{
    mut r = 0
    if op == 60 { mut r = 34 }
    if op == 62 { mut r = 36 }
    if op == 15485 { mut r = 35 }
    if op == 15997 { mut r = 37 }
}

// An operator with a float on one side at least: the float builtin for
// + - * /, and a - b compared with 0 for < > <= >=.  Returns 0 without
// writing anything for the other operators and for integers.
fn dfvm_float_binop(op: i64, a: i64, b: i64) (r: i64)
{
    let sop: i64 = 0
    let sa: i64 = 0
    let sb: i64 = 0
    let done: i64 = 0
    let fl: i64 = 0
    mut sop = op
    mut sa = a
    mut sb = b
    mut done = 0
    if dfvm_float_op(sop) + dfvm_float_cmp(sop) > 0 {
        mut fl = dfvm_is_float(sa)
        if fl == 0 {
            mut fl = dfvm_is_float(sb)
        }
        if fl == 1 {
            mut r = dfvm_expr(sa)
            mut r = dfvm_expr(sb)
            if dfvm_float_op(sop) > 0 {
                mut r = dfvm_ins_builtin(dfvm_float_op(sop), 2)
            } else {
                mut r = dfvm_ins_builtin(7, 2)
                mut r = dfvm_ins_i64(0)
                mut r = dfvm_ins(dfvm_float_cmp(sop))
            }
            mut done = 1
        }
    }
    mut r = done
}

// The name "__cl_N" of closure number n, in storage of its own.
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

// Write the assembly text to the output file.
fn write_dfvm_asm(path: i64) (r: i64)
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
        puts("DFVM assembly written")
        mut r = 0
    } else {
        mut r = compile_error("cannot write the output file", path)
        mut r = 1
    }
}

// Emit a closure in DFVM bytecode
// Registers an anonymous function and pushes its index as a function pointer
// Uses a skip branch to keep closure body separate from main code flow
fn dfvm_closure(param_count: i64, params: i64, body: i64) (r: i64)
{
    let saved_vc: i64 = 0
    let cname: i64 = 0
    let p: i64 = 0
    let pn: i64 = 0
    let lvc: i64 = 0
    let fnidx: i64 = 0
    let br_pos: i64 = 0
    let body_off: i64 = 0
    mut saved_vc = g_var_count
    // Branch over the closure body
    mut br_pos = dfvm_br_fwd(80)
    // Every closure gets its own name "__cl_N".  The name used to live in
    // one shared buffer with a single digit, so the function table showed
    // the last closure's name for all of them.
    let cn: i64 = 0
    mut cn = g_closure_counter
    mut cname = dfvm_closure_name(cn)
    mut g_closure_counter = g_closure_counter + 1
    // Register the closure function at current position
    mut r = dfvm_fn_add(g_dfvm, cname)
    mut fnidx = r
    mut body_off = dfvm_pos(g_dfvm)
    mut r = dfvm_func_begin(cname)
    // Save variable table entries (will be overwritten by closure params)
    let vtbl_size: i64 = 0
    let vbuf_name: i64 = 0
    let vbuf_off: i64 = 0
    let si: i64 = 0
    mut vtbl_size = saved_vc
    if vtbl_size > 0 {
        mut vbuf_name = malloc(vtbl_size * 8)
        mut vbuf_off = malloc(vtbl_size * 8)
        mut si = 0
        while si < vtbl_size {
            __mem_store(vbuf_name + si * 8, __mem_load(g_var_name + si * 8))
            __mem_store(vbuf_off + si * 8, __mem_load(g_var_off + si * 8))
            mut si = si + 1
        }
    }
    // Set up params as locals (starting from offset 0)
    mut g_var_count = 0
    mut lvc = 0
    mut p = params
    while p > 0 {
        mut pn = extract_name(p)
        if pn > 0 {
            mut r = dfvm_var_add(pn, lvc)
            mut r = dfvm_slot_decl("param", pn)
            mut lvc = lvc + 1
        }
        mut p = extract_next(p)
    }
    mut g_var_count = lvc
    // Emit closure body
    if body > 0 {
        mut r = dfvm_expr(body)
    }
    // RET
    mut r = dfvm_ins(84)
    mut r = dfvm_func_end()
    // The skip branch lands here (after closure body)
    mut r = dfvm_br_here(br_pos)
    // Restore variable table
    if vtbl_size > 0 {
        mut si = 0
        while si < vtbl_size {
            __mem_store(g_var_name + si * 8, __mem_load(vbuf_name + si * 8))
            __mem_store(g_var_off + si * 8, __mem_load(vbuf_off + si * 8))
            mut si = si + 1
        }
    }
    mut g_var_count = saved_vc
    // Push the closure's function value (in bytecode: its code offset)
    mut r = dfvm_ins_fn(cname, body_off)
    mut r = 0
}

fn dfvm_expr(nd: i64) (r: i64)
{
    let k: i64 = 0
    let v: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let snd: i64 = 0
    mut snd = nd
    mut k = ast_field(snd, g_ast_kind)
    mut v = ast_field(snd, g_ast_val)
    mut a = ast_field(snd, g_ast_a)
    mut b = ast_field(snd, g_ast_b)
    if k == 1 {
        mut r = dfvm_ins_i64(v)
    } else {
        if k == 2 {
            mut r = dfvm_ins_str(v)
        } else {
            if k == 3 {
                let off: i64 = 0
                if enum_lookup(v) >= 0 {
                    // a variant without a value, as in gen_expr_ident
                    mut r = dfvm_enum_new(v, 0)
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
                    if dfvm_float_binop(sv, sa, sb) == 0 {
                        mut r = dfvm_expr(sa)
                        mut r = dfvm_expr(sb)
                        mut r = dfvm_binop(sv)
                    }
                } else {
                    if k == 4 {
                        mut r = dfvm_call(v, a)
                    } else {
                        if k == 6 {
                            mut r = dfvm_expr(a)
                            mut r = dfvm_unop(v)
                        } else {
                            if k == 9 {
                                if dfvm_assign_place(a, b) == 0 {
                                mut r = dfvm_expr(b)
                                let off2: i64 = 0
                                mut off2 = var_lookup(__mem_load(g_ast_val + a * 8))
                                if off2 >= 0 {
                                    mut r = dfvm_ins_slot(65, off2, __mem_load(g_ast_val + a * 8))
                                } else {
                                    let goff2: i64 = 0
                                    mut goff2 = glob_lookup(__mem_load(g_ast_val + a * 8))
                                    if goff2 >= 0 {
                                        mut r = dfvm_ins_slot(67, goff2, __mem_load(g_ast_val + a * 8))
                                    }
                                }
                                }
                            } else {
                                if k == 26 {
                                    mut r = dfvm_ins_i64(v)
                                    mut r = dfvm_ins_i64(a)
                                    mut r = dfvm_ins_i64(b)
                                    mut r = dfvm_ins_builtin(13, 3)
                                } else {
                                    if k == 27 {
                                        mut r = dfvm_closure(v, a, b)
                                    } else {
                                        if k == 8 {
                                            // a[i]: the 8 bytes at a + i * 8
                                            mut r = dfvm_index_addr(snd)
                                            mut r = dfvm_ins_mem(0, 0)
                                        } else {
                                            if k == 7 {
                                                mut r = dfvm_field_load(snd)
                                            } else {
                                                if k == 25 {
                                                    mut r = dfvm_await(a)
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
    mut r = 0
}

// await E, as in the direct code generator (gen_expr_await).  Outside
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
    // && and || work on the bits and evaluate both sides, as in the
    // direct code generator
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
    mut count = 0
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
        mut r = dfvm_expr(actual)
        mut count = count + 1
        mut cur = nxt
    }
    mut r = count
}

fn dfvm_fn_offset(sg: i64, idx: i64) (r: i64)
{
    let fns: i64 = 0
    mut fns = __mem_load(sg + 72)
    mut r = __mem_load(fns + idx * 16 + 8)
}

// Determine builtin ID from name.
fn dfvm_builtin_bid(sname: i64) (r: i64)
{
    let b2: i64 = 0
    mut r = 0 - 1
    if __byte_load(sname, 0) != 95 { mut r = 0 - 1 } else {
    if __byte_load(sname, 1) != 95 { mut r = 0 - 1 } else {
    mut b2 = __byte_load(sname, 2)
    if b2 == 102 {
        if __byte_load(sname, 3) == 97 { mut r = 6 }
        if __byte_load(sname, 3) == 115 { mut r = 7 }
        if __byte_load(sname, 3) == 109 { mut r = 8 }
        if __byte_load(sname, 3) == 100 { mut r = 9 }
        if __byte_load(sname, 3) == 50 { mut r = 10 }
        if __byte_load(sname, 3) == 105 { mut r = 11 }
        if __byte_load(sname, 3) == 112 { mut r = 12 }
    }
    if b2 == 105 {
        if __byte_load(sname, 3) == 50 { mut r = 11 }
    }
    if b2 == 99 {
        if __byte_load(sname, 3) == 104 {
            if __byte_load(sname, 7) == 99 { mut r = 17 }
            if __byte_load(sname, 7) == 115 {
                if __byte_load(sname, 12) == 98 { mut r = 23 } else { mut r = 18 }
            }
            if __byte_load(sname, 7) == 114 {
                if __byte_load(sname, 12) == 98 { mut r = 24 } else { mut r = 19 }
            }
        }
        if __byte_load(sname, 3) != 104 {
            if __byte_load(sname, 7) == 99 { mut r = 14 }
            if __byte_load(sname, 7) == 114 { mut r = 15 }
            if __byte_load(sname, 7) == 100 { mut r = 16 }
            // __coro_self() and __coro_switch(c): what the runtime of DFVM
            // machine code (dfvm_rt.al) builds coroutines from.
            // __coro_port(c): the port of the last __yield_to of c.
            if __byte_load(sname, 3) == 111 {
                if __byte_load(sname, 7) == 115 {
                    if __byte_load(sname, 8) == 101 { mut r = 32 }
                    if __byte_load(sname, 8) == 119 { mut r = 33 }
                }
                if __byte_load(sname, 7) == 112 { mut r = 35 }
            }
        }
    }
    if b2 == 115 {
        if __byte_load(sname, 3) == 99 {
            if __byte_load(sname, 8) == 99 { mut r = 20 }
            if __byte_load(sname, 8) == 115 { mut r = 21 }
            if __byte_load(sname, 8) == 114 { mut r = 22 }
        }
        if __byte_load(sname, 3) == 111 { mut r = 3 }
        if __byte_load(sname, 3) == 116 {
            if __byte_load(sname, 6) == 102 { mut r = 25 }
            if __byte_load(sname, 6) == 99 {
                if __byte_load(sname, 7) == 97 { mut r = 26 }
                if __byte_load(sname, 7) == 109 { mut r = 27 }
            }
            if __byte_load(sname, 6) == 108 { mut r = 28 }
            if __byte_load(sname, 6) == 101 { mut r = 29 }
            if __byte_load(sname, 6) == 97 { mut r = 30 }
        }
    }
    // __yield_to(port, v): yield v and note the port (machine code only)
    if b2 == 121 {
        if __byte_load(sname, 7) == 95 { mut r = 34 }
    }
    // __alloca(n): memory in the frame of the function (machine code only)
    if b2 == 97 {
        if __byte_load(sname, 3) == 108 {
            if __byte_load(sname, 6) == 99 { mut r = 36 }
        }
    }
    // __malloc(n): memory from the kernel (machine code only)
    if b2 == 109 {
        if __byte_load(sname, 3) == 97 {
            if __byte_load(sname, 4) == 108 { mut r = 31 }
        }
    }
    // __print_str(s) and __print_str_ln(s): the print builtins for strings
    if b2 == 112 {
        if __byte_load(sname, 3) == 114 {
            if __byte_load(sname, 8) == 115 {
                if __byte_load(sname, 11) == 95 { mut r = 4 } else { mut r = 5 }
            }
        }
    }
    } }
    if r == 0 - 1 { mut r = 3 }
}

fn dfvm_emit_builtin(sname: i64, nargs: i64) (r: i64)
{
    let bid: i64 = 0
    mut bid = dfvm_builtin_bid(sname)
    mut r = dfvm_ins_builtin(bid, nargs)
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
// value stored, as in the direct code generator; a hidden local keeps it.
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
        }
    }
    if kind > 0 {
        mut n = dfvm_arg_count(first_arg)
        mut need = n
        if kind == 1 { mut need = 1 }
        if kind == 2 { mut need = 2 }
        if kind == 3 { mut need = 2 }
        if kind == 4 { mut need = 3 }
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
        }
        mut r = 1
    } else {
        mut r = 0
    }
}

// The number of a system call on the target: macOS, Linux aarch64, Linux
// x86-64 or FreeBSD.
fn dfvm_sc(mac: i64, linux_a64: i64, linux_x86: i64, freebsd: i64) (r: i64)
{
    mut r = mac
    if g_target_os == 1 {
        if g_target_isa == 1 {
            mut r = linux_x86
        } else {
            mut r = linux_a64
        }
    }
    if g_target_os == 2 {
        mut r = freebsd
    }
}

// One of the builtins that are a system call: the number of the call,
// the arguments, "extra" more arguments that are 0, and the syscall
// instruction.
fn dfvm_sys(nr: i64, first_arg: i64, extra: i64) (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let sfa: i64 = 0
    let sx: i64 = 0
    mut sfa = first_arg
    mut sx = extra
    mut r = dfvm_ins_i64(nr)
    mut n = dfvm_eval_args(sfa)
    mut i = 0
    while i < sx {
        mut r = dfvm_ins_i64(0)
        mut i = i + 1
    }
    mut r = dfvm_ins_syscall(n + sx)
    mut r = 0
}

// The socket builtins, __poll and __fcntl_nonblock are system calls, with
// the numbers the direct code generator uses (gen_socket_builtin,
// gen_poll_builtin, gen_fcntl_nonblock_builtin).  __socket_close is the
// close call.  Returns 1 when name is one of them, after writing the
// instructions; like __syscall they need machine code.
fn dfvm_sys_call(name: i64, first_arg: i64) (r: i64)
{
    let b9: i64 = 0
    let b10: i64 = 0
    let done: i64 = 0
    let t: i64 = 0
    let sc: i64 = 0
    let nb: i64 = 0
    let sname: i64 = 0
    let sfa: i64 = 0
    mut sname = name
    mut sfa = first_arg
    mut done = 0
    if __byte_load(sname, 0) == 95 {
        if __byte_load(sname, 2) == 115 {
            if __byte_load(sname, 3) == 111 {
                if __byte_load(sname, 8) == 95 {
                    mut b9 = __byte_load(sname, 9)
                    mut b10 = __byte_load(sname, 10)
                    mut done = 1
                    if b9 == 98 { mut r = dfvm_sys(dfvm_sc(104, 200, 49, 104), sfa, 0) } else {
                    if b9 == 108 { mut r = dfvm_sys(dfvm_sc(106, 201, 50, 106), sfa, 0) } else {
                    if b9 == 97 { mut r = dfvm_sys(dfvm_sc(30, 202, 43, 30), sfa, 2) } else {
                    if b9 == 114 { mut r = dfvm_sys(dfvm_sc(29, 207, 45, 29), sfa, 2) } else {
                    if b9 == 103 { mut r = dfvm_sys(dfvm_sc(118, 209, 55, 118), sfa, 0) } else {
                    if b9 == 99 {
                        if b10 == 114 { mut r = dfvm_sys(dfvm_sc(97, 198, 41, 97), sfa, 0) } else {
                        if b10 == 108 { mut r = dfvm_sys(dfvm_sc(6, 57, 3, 6), sfa, 0) } else {
                            mut r = dfvm_sys(dfvm_sc(98, 203, 42, 98), sfa, 0)
                        } }
                    } else {
                    if b9 == 115 {
                        if __byte_load(sname, 11) == 110 {
                            mut r = dfvm_sys(dfvm_sc(133, 206, 44, 133), sfa, 2)
                        } else {
                            mut r = dfvm_sys(dfvm_sc(105, 208, 54, 105), sfa, 0)
                        }
                    } else {
                        mut done = 0
                    } } } } } } }
                }
            }
        }
        if __byte_load(sname, 2) == 112 {
            if __byte_load(sname, 3) == 111 {
                if __byte_load(sname, 4) == 108 {
                    // __poll(fds, count, timeout)
                    mut r = dfvm_sys(dfvm_sc(230, 73, 7, 209), sfa, 0)
                    mut done = 1
                }
            }
        }
        if __byte_load(sname, 2) == 102 {
            if __byte_load(sname, 3) == 99 {
                // __fcntl_nonblock(fd): fcntl(fd, F_SETFL,
                // fcntl(fd, F_GETFL) | O_NONBLOCK).  O_NONBLOCK is 4 on
                // macOS and FreeBSD and 2048 on Linux.
                mut sc = dfvm_sc(92, 25, 72, 92)
                mut nb = dfvm_sc(4, 2048, 2048, 4)
                mut t = dfvm_temp("__dfvm_fd")
                mut r = dfvm_eval_args(sfa)
                mut r = dfvm_ins_slot(65, t, "__dfvm_fd")
                mut r = dfvm_ins_i64(sc)
                mut r = dfvm_ins_slot(64, t, "__dfvm_fd")
                mut r = dfvm_ins_i64(4)
                mut r = dfvm_ins_i64(sc)
                mut r = dfvm_ins_slot(64, t, "__dfvm_fd")
                mut r = dfvm_ins_i64(3)
                mut r = dfvm_ins_syscall(2)
                mut r = dfvm_ins_i64(nb)
                mut r = dfvm_ins(49)
                mut r = dfvm_ins_syscall(3)
                mut done = 1
            }
        }
    }
    mut r = done
}

// A call.  The value of the call is left on the stack, except for a store
// in a call statement (see g_dfvm_discard and g_dfvm_left).
fn dfvm_call(name: i64, first_arg: i64) (r: i64)
{
    let want: i64 = 0
    let sname: i64 = 0
    let sfa: i64 = 0
    mut sname = name
    mut sfa = first_arg
    mut want = 1
    if g_dfvm_discard == 1 {
        mut want = 0
    }
    mut g_dfvm_discard = 0
    if enum_lookup(sname) >= 0 {
        mut r = dfvm_enum_new(sname, dfvm_eval_args(sfa))
        mut g_dfvm_left = 1
    } else {
        if dfvm_mem_call(sname, sfa, want) == 0 {
            if dfvm_sys_call(sname, sfa) == 0 {
                mut r = dfvm_call_other(sname, sfa)
            }
            mut g_dfvm_left = 1
        }
    }
    mut r = 0
}

// A call of a function, a function value or a builtin.
fn dfvm_call_other(name: i64, first_arg: i64) (r: i64)
{
    let nargs: i64 = 0
    let fnidx: i64 = 0
    let sname: i64 = 0
    let sfa: i64 = 0
    mut sname = name
    mut sfa = first_arg
    mut nargs = dfvm_eval_args(sfa)
    // Check for __call_fn before function lookup
    let is_callfn: i64 = 0
    mut is_callfn = 0
    if __byte_load(sname, 0) == 95 {
        if __byte_load(sname, 2) == 99 {
            if __byte_load(sname, 3) == 97 {
                mut is_callfn = 1
            }
        }
    }
    if is_callfn == 1 {
        mut r = dfvm_ins_callptr(nargs)
    } else {
    mut fnidx = dfvm_fn_lookup(g_dfvm, sname)
    if fnidx >= 0 {
        mut r = dfvm_ins_call(fnidx, nargs)
    } else {
        if __byte_load(sname, 0) == 95 {
            mut r = dfvm_emit_builtin(sname, nargs)
        } else {
        let pbid: i64 = 0
        mut pbid = 3
        if __byte_load(sname, 0) == 112 {
            let arg_kind: i64 = 0
            let arg_nd: i64 = 0
            mut arg_nd = sfa
            mut arg_kind = 0
            if arg_nd > 0 {
                mut arg_kind = __mem_load(g_ast_kind + arg_nd * 8)
                if arg_kind == 20 {
                    mut arg_nd = __mem_load(g_ast_a + arg_nd * 8)
                    mut arg_kind = __mem_load(g_ast_kind + arg_nd * 8)
                }
            }
            if arg_kind == 2 {
                if __byte_load(sname, 5) == 108 {
                    mut pbid = 4
                } else {
                    mut pbid = 5
                }
            } else {
                if __byte_load(sname, 5) == 108 {
                    mut pbid = 1
                } else {
                    mut pbid = 2
                }
            }
        }
        mut r = dfvm_ins_builtin(pbid, nargs)
    }
        }
    }
    mut r = 0
}

// Every branch that waits in a stack of handles above base lands here.
// Returns base, the new height of the stack.
fn dfvm_land(stack: i64, n: i64, base: i64) (r: i64)
{
    let i: i64 = 0
    let sb: i64 = 0
    mut sb = base
    mut i = n
    while i > sb {
        mut i = i - 1
        mut r = dfvm_br_here(__mem_load(stack + i * 8))
    }
    mut r = sb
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
    let snd: i64 = 0
    let ls: i64 = 0
    let brp: i64 = 0
    let saved_loop: i64 = 0
    let saved_head: i64 = 0
    let brk_base: i64 = 0
    mut snd = nd
    mut saved_loop = g_dfvm_loop
    mut saved_head = g_dfvm_loop_head
    mut brk_base = g_dfvm_brk_n
    mut ls = dfvm_loop_head()
    mut g_dfvm_loop = 1
    mut g_dfvm_loop_head = ls
    mut r = dfvm_expr(__mem_load(g_ast_a + snd * 8))
    mut brp = dfvm_br_fwd(82)
    mut r = dfvm_stmt(__mem_load(g_ast_b + snd * 8))
    mut r = dfvm_br_back(80, ls)
    mut r = dfvm_br_here(brp)
    mut g_dfvm_brk_n = dfvm_land(g_dfvm_brk, g_dfvm_brk_n, brk_base)
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_loop_head = saved_head
    mut r = 0
}

// for NAME in START..END: NAME counts from START while it is below END.
// The variable is a local of the function; when a local of that name
// exists already, the loop uses it.
fn dfvm_for(nd: i64) (r: i64)
{
    let snd: i64 = 0
    let name: i64 = 0
    let endv: i64 = 0
    let off: i64 = 0
    let ls: i64 = 0
    let brp: i64 = 0
    let saved_loop: i64 = 0
    let brk_base: i64 = 0
    let cont_base: i64 = 0
    mut snd = nd
    mut name = __mem_load(g_ast_val + snd * 8)
    mut endv = __mem_load(g_ast_b + snd * 8)
    mut off = var_lookup(name)
    if off < 0 {
        mut off = g_var_count
        mut r = dfvm_var_add(name, off)
        mut r = dfvm_slot_decl("local", name)
    }
    mut r = dfvm_expr(__mem_load(g_ast_a + snd * 8))
    mut r = dfvm_ins_slot(65, off, name)
    mut saved_loop = g_dfvm_loop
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
    mut r = dfvm_stmt(__mem_load(g_ast_c + snd * 8))
    mut g_dfvm_cont_n = dfvm_land(g_dfvm_cont, g_dfvm_cont_n, cont_base)
    mut r = dfvm_ins_slot(64, off, name)
    mut r = dfvm_ins_i64(1)
    mut r = dfvm_ins(16)
    mut r = dfvm_ins_slot(65, off, name)
    mut r = dfvm_br_back(80, ls)
    mut r = dfvm_br_here(brp)
    mut g_dfvm_brk_n = dfvm_land(g_dfvm_brk, g_dfvm_brk_n, brk_base)
    mut g_dfvm_loop = saved_loop
    mut r = 0
}

// Store the value on the stack into the variable called name.
// The number of slots a local of type ty takes: one for every 8 bytes of
// a struct, and 1 for every other type.
fn dfvm_type_slots(ty: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    let n: i64 = 0
    mut n = 1
    if ty > 0 {
        mut h = str_hash(ty)
        mut i = 0
        while i < g_st_count {
            if __mem_load(g_st_name + i * 8) == h {
                mut n = __mem_load(g_st_size + i * 8) / 8
                mut i = g_st_count
            }
            mut i = i + 1
        }
    }
    if n < 1 {
        mut n = 1
    }
    mut r = n
}

// The name of the slot that lies off bytes into the local base: the
// name itself for the first slot, "NAME.OFF" for the others.  The names
// are kept in blocks of 64 KiB.
fn dfvm_field_slot_name(base: i64, off: i64) (r: i64)
{
    let buf: i64 = 0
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

// The field access nd (kind 7) when it is the field of a local: writes
// instruction op (64 push_local, 65 pop_local) for the slot of the field
// and returns 1.  Returns 0, and writes nothing, when the field is not
// one of a local.  The slot of a field lies its offset / 8 slots after
// the first slot of the local, as in the direct code generator
// (gen_expr_field); other than there, a field that lies outside the slots
// of its local is an error.
fn dfvm_field_slot(op: i64, nd: i64) (r: i64)
{
    let base: i64 = 0
    let total: i64 = 0
    let voff: i64 = 0
    let soff: i64 = 0
    let bname: i64 = 0
    let sname: i64 = 0
    let done: i64 = 0
    mut done = 0
    mut base = field_base_var(nd)
    if __mem_load(g_ast_kind + base * 8) == 3 {
        mut bname = __mem_load(g_ast_val + base * 8)
        mut voff = var_lookup(bname)
        if voff >= 0 {
            mut total = field_total_off(nd)
            mut sname = dfvm_field_slot_name(bname, total)
            mut soff = var_lookup(sname)
            if soff != voff + total / 8 {
                mut r = compile_error("field outside its variable (declare the variable with its struct type)", __mem_load(g_ast_val + nd * 8))
                mut soff = voff
                mut sname = bname
            }
            mut r = dfvm_ins_slot(op, soff, sname)
            mut done = 1
        }
    }
    mut r = done
}

// The value of the field access nd.  The field of anything but a local
// is the value of what stands in front of the last name, as in the
// direct code generator.
fn dfvm_field_load(nd: i64) (r: i64)
{
    if dfvm_field_slot(64, nd) == 0 {
        mut r = dfvm_expr(__mem_load(g_ast_a + nd * 8))
    }
    mut r = 0
}

// The address of the array element nd (kind 8), a[i]: a + i * 8.
fn dfvm_index_addr(nd: i64) (r: i64)
{
    let snd: i64 = 0
    mut snd = nd
    mut r = dfvm_expr(__mem_load(g_ast_a + snd * 8))
    mut r = dfvm_expr(__mem_load(g_ast_b + snd * 8))
    mut r = dfvm_ins_i64(8)
    mut r = dfvm_ins(18)
    mut r = dfvm_ins(16)
    mut r = 0
}

// An assignment whose target is an array element or a field: writes it
// and returns 1.  Returns 0, and writes nothing, for a variable.
fn dfvm_assign_place(target: i64, value: i64) (r: i64)
{
    let tk: i64 = 0
    let st: i64 = 0
    let sv: i64 = 0
    let done: i64 = 0
    mut st = target
    mut sv = value
    mut done = 0
    mut tk = __mem_load(g_ast_kind + st * 8)
    if tk == 8 {
        mut r = dfvm_index_addr(st)
        mut r = dfvm_expr(sv)
        mut r = dfvm_ins_mem(1, 0)
        mut done = 1
    }
    if tk == 7 {
        mut r = dfvm_expr(sv)
        if dfvm_field_slot(65, st) == 0 {
            // not the field of a local: nothing is stored (gen_assign_stmt)
            mut r = dfvm_ins(68)
        }
        mut done = 1
    }
    mut r = done
}

// The fields of a struct literal, which initialises the local name at
// slot off: every "FIELD: VALUE" is stored into the slot of the field.
fn dfvm_struct_lit(list: i64, name: i64, off: i64) (r: i64)
{
    let s: i64 = 0
    let stmt: i64 = 0
    let sk: i64 = 0
    let fval: i64 = 0
    let foff: i64 = 0
    let soff: i64 = 0
    let sname: i64 = 0
    let lname: i64 = 0
    let loff: i64 = 0
    mut lname = name
    mut loff = off
    mut s = list
    while s > 0 {
        mut sk = __mem_load(g_ast_kind + s * 8)
        if sk == 20 {
            mut stmt = __mem_load(g_ast_a + s * 8)
            mut s = __mem_load(g_ast_b + s * 8)
        } else {
            mut stmt = s
            mut s = 0
        }
        if stmt > 0 {
            if __mem_load(g_ast_kind + stmt * 8) == 9 {
                mut foff = sf_lookup_by_field(__mem_load(g_ast_val + __mem_load(g_ast_a + stmt * 8) * 8))
                mut fval = __mem_load(g_ast_b + stmt * 8)
                if fval > 0 {
                    mut r = dfvm_expr(fval)
                } else {
                    mut r = dfvm_ins_i64(0)
                }
                mut sname = dfvm_field_slot_name(lname, foff)
                mut soff = var_lookup(sname)
                if soff != loff + foff / 8 {
                    mut r = compile_error("field outside its variable (declare the variable with its struct type)", __mem_load(g_ast_val + __mem_load(g_ast_a + stmt * 8) * 8))
                    mut soff = loff
                    mut sname = lname
                }
                mut r = dfvm_ins_slot(65, soff, sname)
            }
        }
    }
    mut r = 0
}

// The slot of the hidden local name, which is declared at its first use
// in a function.
fn dfvm_temp(name: i64) (r: i64)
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

// A new value of the enum variant name, with nargs arguments of the
// constructor on the stack.  As in the direct code generator
// (gen_enum_constructor) the value is the address of 16 new bytes: the
// number of the variant, and the argument when the variant has one (the
// last one, if there are more; the others are dropped).
fn dfvm_enum_new(name: i64, nargs: i64) (r: i64)
{
    let tag: i64 = 0
    let has_arg: i64 = 0
    let n: i64 = 0
    let e: i64 = 0
    let a: i64 = 0
    mut n = nargs
    mut tag = enum_lookup(name)
    mut has_arg = enum_has_arg_lookup(name)
    if n == 0 {
        mut has_arg = 0
    }
    if has_arg == 1 {
        mut a = dfvm_temp("__dfvm_a")
        mut r = dfvm_ins_slot(65, a, "__dfvm_a")
        mut n = n - 1
    }
    while n > 0 {
        mut r = dfvm_ins(68)
        mut n = n - 1
    }
    mut e = dfvm_temp("__dfvm_e")
    mut r = dfvm_ins_i64(16)
    mut r = dfvm_ins_builtin(31, 1)
    mut r = dfvm_ins_slot(65, e, "__dfvm_e")
    mut r = dfvm_ins_slot(64, e, "__dfvm_e")
    mut r = dfvm_ins_i64(tag)
    mut r = dfvm_ins_mem(1, 0)
    if has_arg == 1 {
        mut r = dfvm_ins_slot(64, e, "__dfvm_e")
        mut r = dfvm_ins_i64(8)
        mut r = dfvm_ins(16)
        mut r = dfvm_ins_slot(64, a, "__dfvm_a")
        mut r = dfvm_ins_mem(1, 0)
    }
    mut r = dfvm_ins_slot(64, e, "__dfvm_e")
    mut r = 0
}

// match: the value is kept in a hidden local.  Every case whose pattern
// is an enum variant compares the number of the variant; a case with a
// name in parentheses stores the argument of the value in the local of
// that name.  A case whose pattern is no variant is left out, as in the
// direct code generator (gen_match).
fn dfvm_match(nd: i64) (r: i64)
{
    let snd: i64 = 0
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
    let tag: i64 = 0
    let mname: i64 = 0
    let moff: i64 = 0
    let boff: i64 = 0
    mut snd = nd
    mut n = 0
    mut cases = __mem_load(g_ast_b + snd * 8)
    while cases > 0 {
        mut n = n + 1
        if __mem_load(g_ast_kind + cases * 8) == 20 {
            mut cases = __mem_load(g_ast_b + cases * 8)
        } else {
            mut cases = 0
        }
    }
    mut ends = malloc(n * 8 + 8)
    mut ends_n = 0
    mut r = dfvm_expr(__mem_load(g_ast_a + snd * 8))
    mut mname = dfvm_field_slot_name("__dfvm_m", g_dfvm_match_depth)
    mut moff = dfvm_temp(mname)
    mut r = dfvm_ins_slot(65, moff, mname)
    mut g_dfvm_match_depth = g_dfvm_match_depth + 1
    mut cases = __mem_load(g_ast_b + snd * 8)
    while cases > 0 {
        if __mem_load(g_ast_kind + cases * 8) == 20 {
            mut c = __mem_load(g_ast_a + cases * 8)
            mut cases = __mem_load(g_ast_b + cases * 8)
        } else {
            mut c = cases
            mut cases = 0
        }
        if c > 0 {
            mut pat = __mem_load(g_ast_val + c * 8)
            mut bind = __mem_load(g_ast_a + c * 8)
            mut body = __mem_load(g_ast_b + c * 8)
            mut tag = enum_lookup(pat)
            if tag >= 0 {
                mut r = dfvm_ins_slot(64, moff, mname)
                mut r = dfvm_ins_mem(0, 0)
                mut r = dfvm_ins_i64(tag)
                mut r = dfvm_ins(32)
                mut nextp = dfvm_br_fwd(82)
                if enum_has_arg_lookup(pat) == 1 {
                    if bind > 0 {
                        mut r = dfvm_ins_slot(64, moff, mname)
                        mut r = dfvm_ins_i64(8)
                        mut r = dfvm_ins(16)
                        mut r = dfvm_ins_mem(0, 0)
                        mut boff = dfvm_temp(bind)
                        mut r = dfvm_ins_slot(65, boff, bind)
                    }
                }
                if body > 0 {
                    mut r = dfvm_stmt(body)
                }
                mut h = dfvm_br_fwd(80)
                __mem_store(ends + ends_n * 8, h)
                mut ends_n = ends_n + 1
                mut r = dfvm_br_here(nextp)
            }
        }
    }
    mut r = dfvm_land(ends, ends_n, 0)
    mut g_dfvm_match_depth = g_dfvm_match_depth - 1
    mut r = 0
}

fn dfvm_assign(name: i64) (r: i64)
{
    let off: i64 = 0
    let goff: i64 = 0
    let sname: i64 = 0
    mut sname = name
    mut off = var_lookup(sname)
    if off >= 0 {
        mut r = dfvm_ins_slot(65, off, sname)
    } else {
        mut goff = glob_lookup(sname)
        if goff >= 0 {
            mut r = dfvm_ins_slot(67, goff, sname)
        } else {
            // nothing takes the value: drop it, or the stack would grow
            mut r = dfvm_ins(68)
            mut r = compile_error("assignment to a variable that DFVM output does not know", sname)
        }
    }
    mut r = 0
}

// 1 when the value of a statement of kind k, as the last statement of a
// function, becomes the function's result.  The direct code generator
// (gen_func_body) has the same list.
fn dfvm_value_stmt(k: i64) (r: i64)
{
    mut r = 1
    if k == 14 { mut r = 0 }
    if k == 10 { mut r = 0 }
    if k == 9 { mut r = 0 }
    if k == 12 { mut r = 0 }
    if k == 11 { mut r = 0 }
    if k == 13 { mut r = 0 }
    if k == 17 { mut r = 0 }
    if k == 15 { mut r = 0 }
    if k == 16 { mut r = 0 }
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
    if plain == 1 {
        mut r = dfvm_stmt_plain(nd, k)
        mut r = dfvm_ins_i64(0)
    } else {
        mut r = dfvm_expr(nd)
    }
    mut r = dfvm_ins_slot(65, off, name)
    mut r = 0
}

fn dfvm_stmt(nd: i64) (r: i64)
{
    let k: i64 = 0
    let snd: i64 = 0
    let is_last: i64 = 0
    mut snd = nd
    mut k = __mem_load(g_ast_kind + snd * 8)
    mut is_last = 0
    if g_dfvm_last > 0 {
        if snd == g_dfvm_last {
            mut is_last = 1
        }
    }
    if is_last == 1 {
        mut r = dfvm_last_stmt(snd, k)
    } else {
        mut r = dfvm_stmt_plain(snd, k)
    }
    mut r = 0
}

fn dfvm_stmt_plain(nd: i64, k: i64) (r: i64)
{
    let snd: i64 = 0
    let cur: i64 = 0
    let one: i64 = 0
    mut snd = nd
    if k == 20 {
        // The statements of a block, one after the other.  (Going down the
        // list by recursion overflowed the stack at about 1,900 statements.)
        mut cur = snd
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
            mut r = dfvm_let_stmt(__mem_load(g_ast_val + snd * 8), __mem_load(g_ast_a + snd * 8), __mem_load(g_ast_b + snd * 8))
        } else {
            if k == 9 {
                let a: i64 = 0
                mut a = __mem_load(g_ast_a + snd * 8)
                if dfvm_assign_place(a, __mem_load(g_ast_b + snd * 8)) == 0 {
                    mut r = dfvm_expr(__mem_load(g_ast_b + snd * 8))
                    mut r = dfvm_assign(__mem_load(g_ast_val + a * 8))
                }
            } else {
                if k == 4 {
                    // a call statement: the value of the call is dropped (a
                    // store whose value nobody uses leaves none)
                    mut g_dfvm_discard = 1
                    mut r = dfvm_call(__mem_load(g_ast_val + snd * 8), __mem_load(g_ast_a + snd * 8))
                    if g_dfvm_left == 1 {
                        mut r = dfvm_ins(68)
                    }
                } else {
                    if k == 11 {
                        let brp: i64 = 0
                        let eb: i64 = 0
                        let elb: i64 = 0
                        let bendp: i64 = 0
                        mut r = dfvm_expr(__mem_load(g_ast_a + snd * 8))
                        mut brp = dfvm_br_fwd(82)
                        mut eb = __mem_load(g_ast_b + snd * 8)
                        if eb > 0 { mut r = dfvm_stmt(eb) }
                        mut elb = __mem_load(g_ast_c + snd * 8)
                        if elb > 0 {
                            mut bendp = dfvm_br_fwd(80)
                            mut r = dfvm_br_here(brp)
                            mut r = dfvm_stmt(elb)
                            mut r = dfvm_br_here(bendp)
                        } else {
                            mut r = dfvm_br_here(brp)
                        }
                    } else {
                        mut r = dfvm_stmt_more(snd, k)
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
    let snd: i64 = 0
    let va: i64 = 0
    mut snd = nd
    if k == 12 {
        mut r = dfvm_while(snd)
    } else {
        if k == 13 {
            mut r = dfvm_for(snd)
        } else {
            if k == 15 {
                mut r = dfvm_break()
            } else {
                if k == 16 {
                    mut r = dfvm_continue()
                } else {
                    if k == 14 {
                        mut va = __mem_load(g_ast_a + snd * 8)
                        if va > 0 { mut r = dfvm_expr(va) } else { mut r = dfvm_ins(4) }
                        mut r = dfvm_ins(84)
                    } else {
                        if k == 23 {
                            mut va = __mem_load(g_ast_a + snd * 8)
                            if va > 0 { mut r = dfvm_expr(va) } else { mut r = dfvm_ins(4) }
                            mut r = dfvm_ins(144)
                        } else {
                            if k == 19 {
                                mut r = dfvm_func_body(snd)
                            } else {
                                if k == 17 {
                                    mut r = dfvm_match(snd)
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

fn dfvm_let_stmt(v: i64, ty: i64, b: i64) (r: i64)
{
    let goff: i64 = 0
    let off: i64 = 0
    let sv: i64 = 0
    let sb: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let hn: i64 = 0
    let isf: i64 = 0
    mut sv = v
    mut sb = b
    mut goff = glob_lookup(sv)
    if goff >= 0 {
        if sb > 0 { mut r = dfvm_expr(sb) } else { mut r = dfvm_ins(4) }
        mut r = dfvm_ins_slot(67, goff, sv)
    } else {
        mut off = var_lookup(sv)
        if off < 0 {
            mut off = g_var_count
            mut r = dfvm_var_add(sv, off)
            mut r = dfvm_slot_decl("local", sv)
            // A local is a float when it is declared as f64 or starts
            // with the value of a float expression.
            mut isf = is_f64_type(ty)
            if isf == 0 {
                mut isf = dfvm_is_float(sb)
            }
            mut r = var_type_add(sv, isf)
            // A local of a struct type takes one slot for every 8 bytes
            // of the struct.  The slots after the first are "NAME.OFFSET".
            // Without a struct type, a struct literal as the first value
            // takes the slots up to the last field it sets, as in the
            // direct code generator (gen_let_stmt).
            mut n = dfvm_type_slots(ty)
            if sb > 0 {
                if __mem_load(g_ast_kind + sb * 8) == 20 {
                    mut i = struct_lit_slots(sb)
                    if i > n {
                        mut n = i
                    }
                }
            }
            mut i = 1
            while i < n {
                mut hn = dfvm_field_slot_name(sv, i * 8)
                mut r = dfvm_var_add(hn, g_var_count)
                mut r = dfvm_slot_decl("local", hn)
                mut i = i + 1
            }
        }
        mut n = 0
        if sb > 0 {
            if __mem_load(g_ast_kind + sb * 8) == 20 {
                mut n = 1
            }
        }
        if n == 1 {
            // a struct literal: the first slot is set to 0, then every
            // field named in the literal is stored (gen_let_stmt)
            mut r = dfvm_ins_i64(0)
            mut r = dfvm_ins_slot(65, off, sv)
            mut r = dfvm_struct_lit(sb, sv, off)
        } else {
            if sb > 0 { mut r = dfvm_expr(sb) } else { mut r = dfvm_ins(4) }
            mut r = dfvm_ins_slot(65, off, sv)
        }
    }
    mut r = 0
}

// === Routes and graphs in DFVM output ===

// 1 when name is a coroutine of the program.
fn dfvm_is_coro(name: i64) (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    let sn: i64 = 0
    let found: i64 = 0
    mut sn = name
    mut found = 0
    mut list = g_dfvm_funcs
    while list > 0 {
        mut nd = __mem_load(g_ast_a + list * 8)
        if nd > 0 {
            if my_str_eq(__mem_load(g_ast_val + nd * 8), sn) == 1 {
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
fn dfvm_hl_push(name: i64) (r: i64)
{
    let sn: i64 = 0
    let t: i64 = 0
    mut sn = name
    mut t = dfvm_temp(sn)
    mut r = dfvm_ins_slot(64, t, sn)
    mut r = 0
}

fn dfvm_hl_pop(name: i64) (r: i64)
{
    let sn: i64 = 0
    let t: i64 = 0
    mut sn = name
    mut t = dfvm_temp(sn)
    mut r = dfvm_ins_slot(65, t, sn)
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
// expression like any other, as in the direct code generator
// (gen_route_dispatch_native).
fn dfvm_route_body(i: i64) (r: i64)
{
    let base: i64 = 0
    let name: i64 = 0
    let conds: i64 = 0
    let hands: i64 = 0
    let bind: i64 = 0
    let n: i64 = 0
    let j: i64 = 0
    let cond: i64 = 0
    let h: i64 = 0
    let fnidx: i64 = 0
    let next: i64 = 0
    let av: i64 = 0
    let t: i64 = 0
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
    mut r = dfvm_var_add(bind, 0)
    mut r = dfvm_slot_decl("param", bind)
    mut g_var_count = 1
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
                        mut t = dfvm_temp(av)
                        mut r = dfvm_ins_slot(64, 0, bind)
                        mut r = dfvm_ins_slot(65, t, av)
                    }
                }
                mut r = dfvm_expr(cond)
                mut next = dfvm_br_fwd(82)
            }
            mut r = dfvm_ins_slot(64, 0, bind)
            mut r = dfvm_ins_call(fnidx, 1)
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

// The name "__gs_N" of the hidden local of stage n of a graph block: the
// closure or the coroutine of the stage.
fn dfvm_stage_name(n: i64) (r: i64)
{
    let buf: i64 = 0
    mut buf = dfvm_closure_name(n)
    __byte_store(buf, 2, 103)
    __byte_store(buf, 3, 115)
    mut r = buf
}

// The first 8 bytes of a sockaddr_in for the port and the address (0, or
// 16777343 for 127.0.0.1): Linux starts it with the family in two bytes,
// macOS and FreeBSD with the length 16 and the family in one byte each.
fn dfvm_sockaddr(port: i64, addr: i64) (r: i64)
{
    let sp: i64 = 0
    let sa: i64 = 0
    let w: i64 = 0
    mut sp = port
    mut sa = addr
    mut w = dfvm_sc(528, 2, 2, 528)
    mut w = w | (((sp >> 8) & 255) << 16)
    mut w = w | ((sp & 255) << 24)
    mut w = w | (sa << 32)
    mut r = w
}

// A new TCP socket in the hidden local __g_t, and the address for it at
// __g_buf + 16.
fn dfvm_g_socket(port: i64, addr: i64) (r: i64)
{
    let sp: i64 = 0
    let sa: i64 = 0
    mut sp = port
    mut sa = addr
    mut r = dfvm_ins_i64(dfvm_sc(97, 198, 41, 97))
    mut r = dfvm_ins_i64(2)
    mut r = dfvm_ins_i64(1)
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins_syscall(3)
    mut r = dfvm_hl_pop("__g_t")
    mut r = dfvm_hl_push("__g_buf")
    mut r = dfvm_ins_i64(16)
    mut r = dfvm_ins(16)
    mut r = dfvm_ins_i64(dfvm_sockaddr(sp, sa))
    mut r = dfvm_ins_mem(1, 0)
    mut r = 0
}

// bind or connect (the system call nr) of the socket __g_t with the
// address at __g_buf + 16.  The result of the call is dropped.
fn dfvm_g_addr_call(nr: i64) (r: i64)
{
    mut r = dfvm_ins_i64(nr)
    mut r = dfvm_hl_push("__g_t")
    mut r = dfvm_hl_push("__g_buf")
    mut r = dfvm_ins_i64(16)
    mut r = dfvm_ins(16)
    mut r = dfvm_ins_i64(16)
    mut r = dfvm_ins_syscall(3)
    mut r = dfvm_ins(68)
    mut r = 0
}

// open(path) for reading (wr 0) or for writing a new file (wr 1).  The
// file descriptor is left on the stack.  aarch64 Linux has openat only,
// which takes the directory first.
fn dfvm_g_open(path: i64, wr: i64) (r: i64)
{
    let sp: i64 = 0
    let sw: i64 = 0
    let n: i64 = 0
    mut sp = path
    mut sw = wr
    mut n = 3
    mut r = dfvm_ins_i64(dfvm_sc(5, 56, 2, 5))
    if g_target_os == 1 {
        if g_target_isa == 0 {
            mut r = dfvm_ins_i64(0 - 100)
            mut n = 4
        }
    }
    mut r = dfvm_ins_str(sp)
    if sw == 1 {
        // O_WRONLY | O_CREAT | O_TRUNC and the mode 0644
        mut r = dfvm_ins_i64(dfvm_sc(1537, 577, 577, 1537))
        mut r = dfvm_ins_i64(420)
    } else {
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins_i64(0)
    }
    mut r = dfvm_ins_syscall(n)
    mut r = 0
}

// read or write (file 1), recvfrom or sendto (file 0) of the 8 bytes at
// __g_buf, with the descriptor in the hidden local fd.  The result of the
// call is left on the stack.
fn dfvm_g_transfer(nr: i64, fd: i64, file: i64) (r: i64)
{
    let sfd: i64 = 0
    let sfile: i64 = 0
    mut sfd = fd
    mut sfile = file
    mut r = dfvm_ins_i64(nr)
    mut r = dfvm_hl_push(sfd)
    mut r = dfvm_hl_push("__g_buf")
    mut r = dfvm_ins_i64(8)
    if sfile == 1 {
        mut r = dfvm_ins_syscall(3)
    } else {
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins_i64(0)
        mut r = dfvm_ins_syscall(6)
    }
    mut r = 0
}

// What a source or sink URI names: 1 "tcp-listen:PORT", 2 "tcp:PORT",
// 3 "file:PATH", 0 anything else.
fn dfvm_uri_kind(uri: i64) (r: i64)
{
    let su: i64 = 0
    let kind: i64 = 0
    mut su = uri
    mut kind = 0
    if su != 0 {
        if uri_starts_with(su, "tcp-listen:") == 1 {
            mut kind = 1
        } else {
            if uri_starts_with(su, "tcp:") == 1 {
                mut kind = 2
            } else {
                if uri_starts_with(su, "file:") == 1 {
                    mut kind = 3
                }
            }
        }
    }
    mut r = kind
}

// The source of a graph block: reads the next value, 8 bytes, to __g_buf
// and leaves the number of bytes on the stack (0 or less: the source is
// exhausted).  The file or the connection is opened when the first value
// is read and kept in __g_in.  "file:PATH" reads a file.
// "tcp-listen:PORT" waits for one connection on the port and reads from
// it; "tcp:PORT" connects to the port on this machine.  Any other
// source has no values.
fn dfvm_graph_source(uri: i64) (r: i64)
{
    let su: i64 = 0
    let kind: i64 = 0
    let ready: i64 = 0
    mut su = uri
    mut kind = dfvm_uri_kind(su)
    if kind == 0 {
        mut r = dfvm_ins_i64(0)
    } else {
        mut r = dfvm_hl_push("__g_in")
        mut ready = dfvm_br_fwd(81)
        if kind == 3 {
            mut r = dfvm_g_open(su + 5, 0)
            mut r = dfvm_hl_pop("__g_in")
        } else {
            if kind == 1 {
                mut r = dfvm_g_socket(uri_parse_port(su, 11), 0)
                mut r = dfvm_g_addr_call(dfvm_sc(104, 200, 49, 104))
                // listen(socket, 128)
                mut r = dfvm_ins_i64(dfvm_sc(106, 201, 50, 106))
                mut r = dfvm_hl_push("__g_t")
                mut r = dfvm_ins_i64(128)
                mut r = dfvm_ins_syscall(2)
                mut r = dfvm_ins(68)
                // accept(socket, 0, 0)
                mut r = dfvm_ins_i64(dfvm_sc(30, 202, 43, 30))
                mut r = dfvm_hl_push("__g_t")
                mut r = dfvm_ins_i64(0)
                mut r = dfvm_ins_i64(0)
                mut r = dfvm_ins_syscall(3)
                mut r = dfvm_hl_pop("__g_in")
            } else {
                mut r = dfvm_g_socket(uri_parse_port(su, 4), 16777343)
                mut r = dfvm_g_addr_call(dfvm_sc(98, 203, 42, 98))
                mut r = dfvm_hl_push("__g_t")
                mut r = dfvm_hl_pop("__g_in")
            }
        }
        mut r = dfvm_br_here(ready)
        if kind == 3 {
            mut r = dfvm_g_transfer(dfvm_sc(3, 63, 0, 3), "__g_in", 1)
        } else {
            mut r = dfvm_g_transfer(dfvm_sc(29, 207, 45, 29), "__g_in", 0)
        }
    }
    mut r = 0
}

// The sink of a graph block takes the value in __g_v.  "file:PATH"
// writes its 8 bytes to a new file and "tcp:PORT" sends them to the port
// on this machine; the file or the connection is opened for the first
// value and kept in __g_out.  Any other sink prints the value as a
// number on a line of its own.
fn dfvm_graph_sink(uri: i64) (r: i64)
{
    let su: i64 = 0
    let kind: i64 = 0
    let ready: i64 = 0
    mut su = uri
    mut kind = dfvm_uri_kind(su)
    if kind == 1 {
        mut kind = 0
    }
    if kind == 0 {
        mut r = dfvm_hl_push("__g_v")
        mut r = dfvm_ins_builtin(1, 1)
        mut r = dfvm_ins(68)
    } else {
        mut r = dfvm_hl_push("__g_out")
        mut ready = dfvm_br_fwd(81)
        if kind == 3 {
            mut r = dfvm_g_open(su + 5, 1)
            mut r = dfvm_hl_pop("__g_out")
        } else {
            mut r = dfvm_g_socket(uri_parse_port(su, 4), 16777343)
            mut r = dfvm_g_addr_call(dfvm_sc(98, 203, 42, 98))
            mut r = dfvm_hl_push("__g_t")
            mut r = dfvm_hl_pop("__g_out")
        }
        mut r = dfvm_br_here(ready)
        mut r = dfvm_hl_push("__g_buf")
        mut r = dfvm_hl_push("__g_v")
        mut r = dfvm_ins_mem(1, 0)
        if kind == 3 {
            mut r = dfvm_g_transfer(dfvm_sc(4, 64, 1, 4), "__g_out", 1)
        } else {
            mut r = dfvm_g_transfer(dfvm_sc(133, 206, 44, 133), "__g_out", 0)
        }
        mut r = dfvm_ins(68)
    }
    mut r = 0
}

// One stage of a graph block: stage number i of the program, k of its
// block.  The value is in __g_v; top is the head of the block's loop,
// where a stage goes when it has no value for the stages after it.
//   function or map(f)     the value becomes f(value)
//   filter(f)              f(value) == 0: the value is dropped
//   reduce(f, first)       __g_acc becomes f(value, __g_acc), which is
//                          also the value for the stages that follow
//   a coroutine            the value becomes what the coroutine yields
//                          next; dropped once the coroutine has finished
// A closure in place of f is called through the hidden local of the
// stage.
fn dfvm_graph_stage(i: i64, k: i64, top: i64) (r: i64)
{
    let si: i64 = 0
    let stop: i64 = 0
    let ttype: i64 = 0
    let tname: i64 = 0
    let slot: i64 = 0
    let fnidx: i64 = 0
    mut si = i
    mut stop = top
    mut slot = dfvm_stage_name(k)
    mut ttype = __mem_load(g_graph_types + si * 8)
    mut tname = __mem_load(g_graph_transforms + si * 8)
    if ttype >= 4 {
        mut r = dfvm_hl_push(slot)
        mut r = dfvm_hl_push("__g_v")
        if ttype == 6 {
            mut r = dfvm_hl_push("__g_acc")
            mut r = dfvm_ins_callptr(3)
            mut r = dfvm_hl_pop("__g_acc")
            mut r = dfvm_hl_push("__g_acc")
            mut r = dfvm_hl_pop("__g_v")
        } else {
            mut r = dfvm_ins_callptr(2)
            if ttype == 5 {
                mut r = dfvm_br_back(82, stop)
            } else {
                mut r = dfvm_hl_pop("__g_v")
            }
        }
    } else {
        if dfvm_is_coro(tname) == 1 {
            mut r = dfvm_hl_push(slot)
            mut r = dfvm_ins_builtin(15, 1)
            mut r = dfvm_hl_pop("__g_v")
            mut r = dfvm_hl_push(slot)
            mut r = dfvm_ins_builtin(16, 1)
            mut r = dfvm_br_back(81, stop)
        } else {
            mut fnidx = 0 - 1
            if tname != 0 {
                mut fnidx = dfvm_fn_lookup(g_dfvm, tname)
            }
            if fnidx < 0 {
                mut r = compile_error("the stage of a graph is not a function of the program", tname)
            } else {
                mut r = dfvm_hl_push("__g_v")
                if ttype == 3 {
                    mut r = dfvm_hl_push("__g_acc")
                    mut r = dfvm_ins_call(fnidx, 2)
                    mut r = dfvm_hl_pop("__g_acc")
                    mut r = dfvm_hl_push("__g_acc")
                    mut r = dfvm_hl_pop("__g_v")
                } else {
                    mut r = dfvm_ins_call(fnidx, 1)
                    if ttype == 2 {
                        mut r = dfvm_br_back(82, stop)
                    } else {
                        mut r = dfvm_hl_pop("__g_v")
                    }
                }
            }
        }
    }
    mut r = 0
}

// One graph block, number bi, with the stages block_start to block_end
// (not included) of the program: a loop that reads a value from the
// source, hands it from stage to stage and gives it to the sink.
fn dfvm_graph_block(bi: i64, block_start: i64, block_end: i64) (r: i64)
{
    let sbi: i64 = 0
    let bs: i64 = 0
    let be: i64 = 0
    let i: i64 = 0
    let has_reduce: i64 = 0
    let first: i64 = 0
    let top: i64 = 0
    let done: i64 = 0
    let cl: i64 = 0
    let cl_v: i64 = 0
    let cl_a: i64 = 0
    let cl_b: i64 = 0
    let tname: i64 = 0
    mut sbi = bi
    mut bs = block_start
    mut be = block_end
    // The descriptors of the source and the sink, and 32 bytes of memory:
    // the value on its way in or out, and behind it a socket address.
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_hl_pop("__g_in")
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_hl_pop("__g_out")
    mut r = dfvm_ins_i64(32)
    mut r = dfvm_ins_builtin(31, 1)
    mut r = dfvm_hl_pop("__g_buf")
    // The first value of the accumulator is that of the block's last
    // reduce, as in the direct code generator.
    mut has_reduce = 0
    mut first = 0
    mut i = bs
    while i < be {
        if graph_is_reduce(__mem_load(g_graph_types + i * 8)) == 1 {
            mut has_reduce = 1
            mut first = __mem_load(g_graph_reduces + i * 8)
        }
        mut i = i + 1
    }
    if has_reduce == 1 {
        mut r = dfvm_ins_i64(first)
        mut r = dfvm_hl_pop("__g_acc")
    }
    // The coroutines and the closures of the stages, once before the loop
    mut i = bs
    while i < be {
        if __mem_load(g_graph_types + i * 8) >= 4 {
            mut cl = __mem_load(g_graph_closures + i * 8)
            mut cl_v = ast_field(cl, g_ast_val)
            mut cl_a = ast_field(cl, g_ast_a)
            mut cl_b = ast_field(cl, g_ast_b)
            mut r = dfvm_closure(cl_v, cl_a, cl_b)
            mut r = dfvm_hl_pop(dfvm_stage_name(i - bs))
        } else {
            mut tname = __mem_load(g_graph_transforms + i * 8)
            if dfvm_is_coro(tname) == 1 {
                mut r = dfvm_ins_fn_name(tname)
                mut r = dfvm_ins_builtin(14, 1)
                mut r = dfvm_hl_pop(dfvm_stage_name(i - bs))
            }
        }
        mut i = i + 1
    }
    // One turn of the loop for every value of the source
    mut top = dfvm_loop_head()
    mut r = dfvm_graph_source(__mem_load(g_graph_src_uris + sbi * 8))
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins(35)
    mut done = dfvm_br_fwd(81)
    mut r = dfvm_hl_push("__g_buf")
    mut r = dfvm_ins_mem(0, 0)
    mut r = dfvm_hl_pop("__g_v")
    mut i = bs
    while i < be {
        mut r = dfvm_graph_stage(i, i - bs, top)
        mut i = i + 1
    }
    // A block with a reduce hands on one value, after the last turn
    if has_reduce == 0 {
        mut r = dfvm_graph_sink(__mem_load(g_graph_sink_uris + sbi * 8))
    }
    mut r = dfvm_br_back(80, top)
    mut r = dfvm_br_here(done)
    if has_reduce == 1 {
        mut r = dfvm_hl_push("__g_acc")
        mut r = dfvm_hl_pop("__g_v")
        mut r = dfvm_graph_sink(__mem_load(g_graph_sink_uris + sbi * 8))
    }
    mut r = 0
}

// The graphs of a program are its main function: the blocks run one
// after the other, each until its source is exhausted (gen_graph in the
// direct code generator).
fn dfvm_graph_main() (r: i64)
{
    let bi: i64 = 0
    let bs: i64 = 0
    let be: i64 = 0
    mut g_var_count = 0
    mut g_dfvm_last = 0
    mut g_dfvm_loop = 0
    mut g_dfvm_in_coro = 0
    mut g_dfvm_match_depth = 0
    mut r = dfvm_update_offset("main")
    mut r = dfvm_func_begin("main")
    mut bi = 0
    while bi < g_graph_block_count {
        mut bs = __mem_load(g_graph_block_starts + bi * 8)
        if bi + 1 < g_graph_block_count {
            mut be = __mem_load(g_graph_block_starts + (bi + 1) * 8)
        } else {
            mut be = g_graph_count
        }
        mut r = dfvm_graph_block(bi, bs, be)
        mut bi = bi + 1
    }
    mut r = dfvm_ins_i64(0)
    mut r = dfvm_ins(84)
    mut r = dfvm_func_end()
    mut r = 0
}

// The first value of a runtime global in a program compiled for Linux
// x86-64 (see is_host_runtime_program).  The direct code generator stores
// these values at the start of main; DFVM output starts the globals with
// them.
fn dfvm_host_glob(name: i64, value: i64) (r: i64)
{
    let v: i64 = 0
    mut v = value
    if my_str_eq(name, "SC_WRITE") == 1 { mut v = 1 }
    if my_str_eq(name, "SC_READ") == 1 { mut v = 0 }
    if my_str_eq(name, "SC_OPEN") == 1 { mut v = 2 }
    if my_str_eq(name, "SC_CLOSE") == 1 { mut v = 3 }
    if my_str_eq(name, "SC_MMAP") == 1 { mut v = 9 }
    if my_str_eq(name, "SC_EXIT") == 1 { mut v = 60 }
    if my_str_eq(name, "SC_UNLINK") == 1 { mut v = 87 }
    if my_str_eq(name, "g_target_os") == 1 { mut v = 1 }
    if my_str_eq(name, "T_MAP_FLAGS") == 1 { mut v = 34 }
    mut r = v
}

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
    // Globals.  The assembly text declares each one with its initial value;
    // the bytecode starts with code that stores the non-zero ones (it runs
    // before the BR to main).
    let gi: i64 = 0
    let host_rt: i64 = 0
    mut gi = 0
    if g_dfvm_text == 1 {
        mut r = da_str(";; DFVM assembly written by the alang compiler (see dfvm/ASSEMBLY.md)")
        mut r = da_ch(10)
    }
    mut host_rt = 0
    if g_target_os == 1 {
        if g_target_isa == 1 {
            mut host_rt = is_host_runtime_program()
        }
    }
    while gi < g_glob_count {
        let gval: i64 = 0
        mut gval = __mem_load(g_glob_val + gi * 8)
        if host_rt == 1 {
            mut gval = dfvm_host_glob(__mem_load(g_glob_name + gi * 8), gval)
        }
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
    // The routes are functions too, and the graphs are the main function
    let ri: i64 = 0
    let graph_main: i64 = 0
    mut ri = 0
    while ri < g_route_count {
        mut r = dfvm_fn_add(g_dfvm, __mem_load(g_route_state + ri * 40 + 32))
        mut ri = ri + 1
    }
    mut graph_main = 0
    if g_graph_block_count > 0 {
        if dfvm_fn_lookup(g_dfvm, "main") >= 0 {
            mut r = compile_error("a program with a graph cannot have a function main", 0)
        } else {
            mut r = dfvm_fn_add(g_dfvm, "main")
            mut graph_main = 1
        }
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
    if graph_main == 1 {
        mut r = dfvm_graph_main()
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

fn dfvm_update_offset(name: i64) (r: i64)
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
    let snd: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let lvc: i64 = 0
    let p: i64 = 0
    let pn: i64 = 0
    let p2: i64 = 0
    let rn: i64 = 0
    mut snd = nd
    mut name = __mem_load(g_ast_val + snd * 8)
    mut params = __mem_load(g_ast_a + snd * 8)
    mut rets = __mem_load(g_ast_b + snd * 8)
    mut body = __mem_load(g_ast_c + snd * 8)
    mut lvc = 0
    mut g_var_count = 0
    mut r = dfvm_update_offset(name)
    mut r = dfvm_func_begin(name)
    mut p = params
    while p > 0 {
        mut pn = extract_name(p)
        if pn > 0 {
            mut r = dfvm_var_add(pn, lvc)
            mut r = var_type_add(pn, is_f64_type(extract_type(p)))
            mut r = dfvm_slot_decl("param", pn)
            mut lvc = lvc + 1
        }
        mut p = extract_next(p)
    }
    mut p2 = rets
    while p2 > 0 {
        mut rn = extract_name(p2)
        if rn > 0 {
            mut r = dfvm_var_add(rn, lvc)
            mut r = dfvm_slot_decl("ret", rn)
            mut lvc = lvc + 1
        }
        mut p2 = extract_next(p2)
    }
    mut g_var_count = lvc
    // When the function has a result and its last statement is an
    // expression, the value of that expression becomes the result, as in
    // the direct code generator (gen_func_body).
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
    mut saved_match = g_dfvm_match_depth
    mut saved_coro = g_dfvm_in_coro
    mut g_dfvm_match_depth = 0
    mut g_dfvm_last = 0
    mut g_dfvm_loop = 0
    mut g_dfvm_in_coro = 0
    if ast_field(snd, g_ast_kind) == 24 {
        mut g_dfvm_in_coro = 1
    }
    if rets > 0 {
        if body > 0 {
            mut res_name = extract_name(rets)
            if res_name > 0 {
                mut res_off = var_lookup(res_name)
                mut last_nd = find_last_stmt(body)
                if res_off >= 0 {
                    if last_nd > 0 {
                        if dfvm_value_stmt(__mem_load(g_ast_kind + last_nd * 8)) == 1 {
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
    mut g_dfvm_last = saved_last
    mut g_dfvm_last_off = saved_last_off
    mut g_dfvm_last_name = saved_last_name
    mut g_dfvm_loop = saved_loop
    mut g_dfvm_match_depth = saved_match
    mut g_dfvm_in_coro = saved_coro
    mut r = dfvm_retval(rets)
    let fkind: i64 = 0
    mut fkind = ast_field(snd, g_ast_kind)
    if fkind == 24 {
        mut r = dfvm_ins(145)
    } else {
        mut r = dfvm_ins(84)
    }
    mut r = dfvm_func_end()
    mut r = 0
}

fn dfvm_retval(rets: i64) (r: i64)
{
    let p2: i64 = 0
    let rn: i64 = 0
    let roff: i64 = 0
    mut p2 = rets
    if p2 > 0 {
        mut rn = extract_name(p2)
        if rn > 0 {
            mut roff = var_lookup(rn)
            if roff >= 0 {
                mut r = dfvm_ins_slot(64, roff, rn)
            } else {
                mut r = dfvm_ins(4)
            }
        } else {
            mut r = dfvm_ins(4)
        }
    } else {
        mut roff = var_lookup("r")
        if roff >= 0 {
            mut r = dfvm_ins_slot(64, roff, "r")
        } else {
            mut r = dfvm_ins(4)
        }
    }
    mut r = 0
}

fn write_dfvm(path: i64) (r: i64)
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
        puts("DFVM written")
    }
    mut r = 0
}

// === DFVM Interpreter (Phase 2) ===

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
        if v < 0 {
            mut neg = 1
            mut v = 0 - v
        }
        while v > 0 {
            mut tmp = v % 10
            __byte_store(buf, pos, tmp + 48)
            mut v = v / 10
            mut pos = pos - 1
        }
        if neg == 1 {
            __byte_store(buf, pos, 45)
            mut pos = pos - 1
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
    let sv: i64 = 0
    mut sg = g_dfvm
    mut sv = val
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, sv)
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

fn dfvm_pop_sg(sg: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(sg + 16, sp - 1)
    mut r = __mem_load(stk + (sp - 1) * 8)
}

fn dfvm_ru16() (r: i64)
{
    let bc: i64 = 0
    let pc: i64 = 0
    let sg: i64 = 0
    mut sg = g_dfvm
    mut bc = __mem_load(sg)
    mut pc = __mem_load(sg + 8)
    __mem_store(sg + 8, pc + 2)
    mut r = __byte_load(bc, pc) | (__byte_load(bc, pc + 1) << 8)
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

// Handle arithmetic opcodes (16-25)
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
    mut r = 0
}

// Handle logic opcodes (48-53)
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

fn dfvm_coro_fn_lookup(sg: i64, fnoff: i64) (r: i64)
{
    let sptr: i64 = 0
    let fno: i64 = 0
    let ftp: i64 = 0
    let fdn: i64 = 0
    let fpp: i64 = 0
    let nl2: i64 = 0
    let mm: i64 = 0
    let ii: i64 = 0
    let fo: i64 = 0
    mut sptr = __mem_load(sg + 72)
    if sptr > 0 {
        mut fno = sptr + fnoff
        mut ftp = __mem_load(sg + 80)
        if ftp > 0 {
            mut fdn = 0
            mut fpp = ftp
            while fdn == 0 {
                mut nl2 = __byte_load(fpp, 0)
                if nl2 == 0 { mut fdn = 1 }
                if nl2 > 0 {
                    mut mm = 1
                    mut ii = 0
                    while ii < nl2 {
                        if __byte_load(fno, ii) != __byte_load(fpp, 1 + ii) { mut mm = 0 }
                        mut ii = ii + 1
                    }
                    if mm == 1 {
                        mut fo = __byte_load(fpp, 1 + nl2)
                        mut fo = fo | (__byte_load(fpp, 2 + nl2) << 8)
                        mut fo = fo | (__byte_load(fpp, 3 + nl2) << 16)
                        mut fo = fo | (__byte_load(fpp, 4 + nl2) << 24)
                        mut fnoff = fo
                        mut fdn = 1
                    }
                    mut fpp = fpp + 1 + nl2 + 4
                }
            }
        }
    }
    mut r = fnoff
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
    mut fnoff = dfvm_coro_fn_lookup(sg, fnoff)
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

fn dfvm_xfer(dst: i64, doff: i64, src: i64, soff: i64) (r: i64)
{
    __mem_store(dst + doff, __mem_load(src + soff))
    mut r = 0
}

fn dfvm_coro_save_state(sg: i64, fd: i64) (r: i64)
{
    __mem_store(fd + 0, __mem_load(sg + 8))
    __mem_store(fd + 8, __mem_load(sg + 16))
    __mem_store(fd + 16, __mem_load(sg + 48))
    __mem_store(sg + 8, __mem_load(fd + 24))
    __mem_store(sg + 16, __mem_load(fd + 32))
    __mem_store(sg + 48, __mem_load(fd + 40))
    __mem_store(sg + 40, __mem_load(fd + 72))
    __mem_store(sg + 88, __mem_load(fd + 64))
    mut r = 0
}

fn dfvm_coro_push_val(sg: i64, val: i64) (r: i64)
{
    let stk: i64 = 0
    let sp: i64 = 0
    mut stk = __mem_load(sg + 40)
    mut sp = __mem_load(sg + 16)
    __mem_store(stk + sp * 8, val)
    __mem_store(sg + 16, sp + 1)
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
    let fd: i64 = 0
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
        // alloc gives memory of the machine, and coro_self and coro_switch
        // work on the stack of the machine: only machine code has them
        mut r = dfvm_op_native_only()
        mut bid = 0
    }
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

// LOAD_PTR, STORE_PTR and SYSCALL_RAW work on real addresses and on the
// kernel of the host.  This interpreter keeps a string as an offset into
// its own buffer, so it does not run them: such a program is assembled
// into an object file and linked.
fn dfvm_op_native_only() (r: i64)
{
    mut r = compile_error("the interpreter does not run memory and system call instructions; assemble the program to an object file", 0)
    __mem_store(g_dfvm + 32, 0)
    mut r = 0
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
            if op <= 25 { mut r = dfvm_op_arith(op) }
        }
        if op >= 32 {
            if op <= 37 { mut r = dfvm_op_cmp(op) }
        }
        if op >= 48 {
            if op <= 53 { mut r = dfvm_op_logic(op) }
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
        if op == 70 { mut r = dfvm_op_native_only() }
        if op == 71 { mut r = dfvm_op_native_only() }
        if op == 99 { mut r = dfvm_op_native_only() }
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
        puts("DFVM RUN")
        mut r = dfvm_run(bc, stk, loc, glo, cs)
        puts("DFVM DONE")
    }
    mut r = 0
}

fn do_dfvm_codegen(func_list: i64) (r: i64)
{
    mut g_dfvm = malloc(96)
    mut g_dfvm_code_cap = 1048576
    __mem_store(g_dfvm, malloc(g_dfvm_code_cap))
    __mem_store(g_dfvm + 8, 0)
    // room for 65536 functions (dfvm_fn_add checks)
    __mem_store(g_dfvm + 72, malloc(1048576))
    __mem_store(g_dfvm + 80, 0)
    mut g_dfvm_str_buf = malloc(1048576)
    mut g_dfvm_str_buf_pos = 0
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
    puts("DFVM GEN DONE")
    mut r = 0
}

// Verify emitted code for common bugs
fn verify_code() (r: i64)
{
    let i: i64 = 0
    let word: i64 = 0
    let last_word: i64 = 0
    mut i = 0
    // The three patterns below are AArch64 instruction words.  x86-64 code
    // is not made of 4-byte words, so the scan is skipped for it.
    if g_target_isa == 1 {
        mut i = g_code_pos
    }
    while i < g_code_pos - 3 {
        mut word = __byte_load(g_code, i)
        mut word = word | (__byte_load(g_code, i + 1) << 8)
        mut word = word | (__byte_load(g_code, i + 2) << 16)
        mut word = word | (__byte_load(g_code, i + 3) << 24)
        if word == 0 {
            if last_word != 0 {
                mut g_verify_errors = g_verify_errors + 1
                puts("VERIFY: zero instruction at offset")
                mut r = print_int_ln(i)
            }
        }
        if word == 0x94000000 {
            mut g_verify_errors = g_verify_errors + 1
            puts("VERIFY: BL to NULL at offset")
            mut r = print_int_ln(i)
        }
        if word == 0xD61F0000 {
            mut g_verify_errors = g_verify_errors + 1
            puts("VERIFY: BR XZR at offset")
            mut r = print_int_ln(i)
        }
        mut last_word = word
        mut i = i + 4
    }
    if g_stack_depth != 0 {
        mut g_verify_errors = g_verify_errors + 1
        puts("VERIFY: stack depth imbalance=")
        mut r = print_int_ln(g_stack_depth)
    }
    if g_verify_errors > 0 {
        puts("VERIFY: FAIL")
    } else {
        puts("VERIFY: OK")
    }
    mut r = 0
}

fn do_codegen(argv_ptr: i64) (r: i64)
{
    let arg2_ptr: i64 = 0
    mut r = init_codegen()
    if g_dfvm == 1 {
        mut r = do_dfvm_codegen(g_func_list)
        let dfvm_path: i64 = 0
        mut dfvm_path = g_out_arg
        // no output file for a program with errors
        if g_compile_errors == 0 {
            if g_dfvm_text == 1 {
                mut r = write_dfvm_asm(dfvm_path)
            } else {
                mut r = write_dfvm(dfvm_path)
            }
        }
    } else {
    if g_exec_elf == 1 {
        if g_target_isa == 1 {
            mut r = gen_x86_start()
        }
    }
    mut r = gen_all_funcs()
    mut r = gen_all_routes()
    if g_graph_count > 0 {
                mut r = gen_graph()
            }
    // Patch _start CALL (at offset 8) to point to main
    if g_exec_elf == 1 {
        if g_target_isa == 1 {
            let main_off: i64 = 0
            mut main_off = fn_lookup("main")
            if main_off >= 0 {
                let rel: i64 = 0
                mut rel = main_off - 8 - 5
                mut r = __byte_store(g_code, 9, rel & 255)
                mut r = __byte_store(g_code, 10, (rel >> 8) & 255)
                mut r = __byte_store(g_code, 11, (rel >> 16) & 255)
                mut r = __byte_store(g_code, 12, (rel >> 24) & 255)
            }
        }
    }
    puts("GEN DONE")
    mut r = patch_calls()
    mut r = patch_fn_adr_calls()
    if g_exec_elf == 1 {
        if fn_lookup("main") < 0 {
            mut r = compile_error("no main function", 0)
        }
    }
    mut g_stack_depth = 0
    mut r = verify_code()

    mut arg2_ptr = g_out_arg
    if arg2_ptr == 0 {
        mut r = compile_error("no output file", 0)
    }
    // After an error no output is written, so a build script cannot pick
    // up a broken file.
    if g_compile_errors == 0 {
    if g_exec_elf == 1 {
        if g_target_os == 0 {
            mut r = write_macho_exec(arg2_ptr, g_code_pos)
        } else {
            mut r = write_elf_exec(arg2_ptr, g_code_pos)
        }
    } else {
    if g_output_elf == 1 {
        mut r = write_elf(arg2_ptr, g_code_pos)
    } else {
        mut r = write_macho(arg2_ptr, g_code_pos)
    }
    }
    }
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
        if arg_ptr == 0 { mut i = 100 }
        if arg_ptr != 0 {
            if __byte_load(arg_ptr, 0) == 45 {
                if __byte_load(arg_ptr, 2) == 116 {
                    if __byte_load(arg_ptr, 9) == 108 { mut g_target_os = 1 }
                    if __byte_load(arg_ptr, 9) == 102 { mut g_target_os = 2 }
                    if __byte_load(arg_ptr, 9) == 109 { mut g_target_os = 0 }
                }
                if __byte_load(arg_ptr, 2) == 120 { mut g_target_isa = 1 }
                if __byte_load(arg_ptr, 2) == 101 {
                    if __byte_load(arg_ptr, 3) == 109 {
                        // --emit-dfvm-asm
                        mut g_dfvm = 1
                        mut g_dfvm_text = 1
                    } else {
                        if __byte_load(arg_ptr, 5) == 99 { mut g_exec_elf = 1 }
                        mut g_output_elf = 1
                    }
                }
                if __byte_load(arg_ptr, 2) == 100 {
                    if __byte_load(arg_ptr, 3) == 102 { mut g_dfvm = 1 }
                }
                if __byte_load(arg_ptr, 2) == 114 {
                    if __byte_load(arg_ptr, 3) == 117 { mut g_dfvm = 2 }
                }
            } else {
                if arg1_ptr == 0 {
                    mut arg1_ptr = arg_ptr
                } else {
                    if g_out_arg == 0 { mut g_out_arg = arg_ptr }
                }
            }
        }
        mut i = i + 1
    }
    // --target=macos: a compiler hosted on Linux starts with Linux values
    // here, so the macOS ones are set explicitly for cross-compilation.
    if g_target_os == 0 {
        mut TSC_WRITE = 4
        mut TSC_MMAP = 197
        mut T_MAP_FLAGS = 4098
    }
    if g_target_os == 1 {
        mut TSC_WRITE = 64
        mut TSC_MMAP = 222
        mut T_MAP_FLAGS = 34
    }
    if g_target_os == 2 {
        mut TSC_WRITE = 4
        mut TSC_MMAP = 477
        // MAP_PRIVATE|MAP_ANON = 0x1002.  This was 4110 (0x100E); FreeBSD
        // rejects mmap flag bits it does not define, and 0x4/0x8 are not.
        mut T_MAP_FLAGS = 4098
    }
    if g_target_isa == 1 {
        if g_target_os == 1 {
            mut TSC_WRITE = 1
            mut TSC_MMAP = 9
        }
    }
    if g_dfvm == 2 {
        mut r = dfvm_run_file(arg1_ptr)
    } else {
    mut status = do_parse(arg1_ptr)
    if status == 0 {
        mut r = do_codegen(argv_ptr)
    } else {
        mut r = status
    }
    }
    // The exit status: 1 after any reported error, otherwise 0.
    mut r = 0
    if g_compile_errors > 0 {
        mut r = 1
    }
}

fn main(argc: i32, argv: i64) (r: i32)
{
    // When running as Linux init (argc=0), use default paths
    if argc <= 1 {
        mut g_target_isa = 1
        mut g_target_os = 1
        mut g_exec_elf = 1
        mut g_output_elf = 1
        mut TSC_WRITE = 1
        mut TSC_MMAP = 9
        mut T_MAP_FLAGS = 34
        let status: i64 = 0
        mut status = do_parse("/input.al")
        if status == 0 {
            // Create a fake argv: ["/init", "/input.al", "/output.elf"]
            let fake_argv: i64 = 0
            mut fake_argv = malloc(24)
            __mem_store(fake_argv, 0)
            __mem_store(fake_argv + 8, 0)
            __mem_store(fake_argv + 16, "/output.elf")
            mut g_out_arg = "/output.elf"
            mut r = do_codegen(fake_argv)
        }
        mut r = 0
    } else {
        mut r = run_compiler(argv)
    }
}
