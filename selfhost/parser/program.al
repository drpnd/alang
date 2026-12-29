// alang self-hosting compiler (selfhost/parser.al): the declarations and the tables of the program.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Imports, modules, extern and export, structs and enums ===

// The paths imported so far (addresses of their strings), so that a
// file imported a second time is skipped: libraries may import each
// other.  The paths are compared as import_path gives them, with no ./
// and no NAME/.. in them.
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
    let line: i64 = 0
    mut r = advance()
    if cur_type() == TK_STR {
        mut imp_path = cur_val()
        mut line = cur_line()
        mut r = advance()
        if import_file(imp_path) == 2 {
            mut r = error_at(line, "import: there is no such file next to this file, in the folder the compiler runs in, or in $ALANG_HOME", imp_path)
            mut r = 1
        }
    } else {
        mut r = parse_error("import: expected string")
        mut r = 1
    }
}

// The file that an import of p means: p itself when it begins with /;
// else p in the folder of the file that imports it, p in the folder the
// compiler runs in (the top of the project), or p in $ALANG_HOME (the
// alang repository, for lib/), the first of them that is there.  0 when
// none is.  Imports were relative to the folder the compiler runs in
// only, so a project needed a link lib to the libraries.
fn import_path(p: string) (r: string)
{
    let cur: string = 0
    let n: i64 = 0
    let i: i64 = 0
    let home: string = 0
    let c: string = 0
    mut r = 0
    if __byte_load(p, 0) == '/' {
        if file_exists(p) == 1 { mut r = path_norm(p) }
    } else {
        if g_cur_file >= 0 && g_cur_file < g_file_n {
            mut cur = __mem_load(g_files + g_cur_file * 8)
            while __byte_load(cur, i) != 0 {
                if __byte_load(cur, i) == '/' { mut n = i + 1 }
                mut i = i + 1
            }
            if n > 0 {
                mut c = path_norm(str_join(str_cut(cur, n), p))
                if file_exists(c) == 1 { mut r = c }
            }
        }
        if r == 0 {
            if file_exists(p) == 1 { mut r = path_norm(p) }
        }
        if r == 0 {
            mut home = env_value("ALANG_HOME")
            if home != 0 && __byte_load(home, 0) != 0 {
                mut c = path_norm(str_join(str_join(home, "/"), p))
                if file_exists(c) == 1 { mut r = c }
            }
        }
    }
}

// The first n bytes of s, as a new string.
fn str_cut(s: string, n: i64) (r: string)
{
    let i: i64 = 0
    mut r = malloc(n + 1)
    while i < n {
        __byte_store(r, i, __byte_load(s, i))
        mut i = i + 1
    }
    __byte_store(r, n, 0)
}

// 1 when the file at p can be opened for reading.
fn file_exists(p: string) (r: i64)
{
    let fd: i64 = 0
    mut r = 0
    mut fd = fopen(p, "r")
    if fd >= 3 {
        mut r = 1
        fclose(fd)
    }
}

// The path p without the parts . and NAME/.. (a .. at its start stays),
// so that one file has one name among the imports.
fn path_norm(p: string) (r: string)
{
    let out: i64 = 0
    let n: i64 = 0
    let i: i64 = 0
    let start: i64 = 0
    let len: i64 = 0
    let k: i64 = 0
    let prev: i64 = 0
    let c: i64 = 0
    mut out = malloc(4096)
    if __byte_load(p, 0) == '/' {
        __byte_store(out, 0, '/')
        mut n = 1
        mut i = 1
    }
    mut start = n
    while __byte_load(p, i) != 0 && n < 4000 {
        // one part, from i to the next / or the end
        mut len = 0
        while __byte_load(p, i + len) != 0 && __byte_load(p, i + len) != '/' {
            mut len = len + 1
        }
        mut c = 0
        if len == 1 && __byte_load(p, i) == '.' { mut c = 1 }
        if len == 2 && __byte_load(p, i) == '.' && __byte_load(p, i + 1) == '.' { mut c = 2 }
        if c == 2 {
            // drop the part before, unless there is none or it is ..
            mut prev = n - 1
            if prev >= start {
                mut k = prev - 1
                while k >= start && __byte_load(out, k) != '/' {
                    mut k = k - 1
                }
                if prev - k - 1 == 2 && __byte_load(out, k + 1) == '.' && __byte_load(out, k + 2) == '.' {
                    mut c = 3
                } else {
                    mut n = k + 1
                }
            } else {
                mut c = 3
            }
        }
        if c == 0 || c == 3 {
            mut k = 0
            while k < len {
                __byte_store(out, n, __byte_load(p, i + k))
                mut n = n + 1
                mut k = k + 1
            }
            __byte_store(out, n, '/')
            mut n = n + 1
        }
        mut i = i + len
        while __byte_load(p, i) == '/' {
            mut i = i + 1
        }
    }
    // no / at the end
    if n > start { mut n = n - 1 }
    __byte_store(out, n, 0)
    mut r = out
}

// The declarations of the file that the import of imp_path means
// (import_path) go into the program, unless it is in already: 0, or 2
// when there is no such file.  The tokens of the file go behind those
// there are; parse_import and do_parse (lib/graph.al for a graph) use it.
fn import_file(imp_path: i64) (r: i64)
{
    let imp_fp: i64 = 0
    let imp_src: i64 = 0
    let imp_size: i64 = 0
    mut r = 0
    mut imp_path = import_path(imp_path) + 0
    if imp_path == 0 {
        mut r = 2
    } else if import_seen(imp_path) == 0 {
        mut imp_fp = fopen(imp_path, "r")
        // See do_parse: a failed open is negative on Linux and a small
        // positive error number on macOS, never 0.
        if imp_fp < 3 {
            mut r = 2
        } else {
            mut imp_src = read_whole(imp_fp)
            mut imp_size = g_read_size
            fclose(imp_fp)
            mut r = text_enter(imp_path, imp_src, imp_size)
            mut r = lex()
            mut r = parse_program()
            mut r = text_leave()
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
    let path_buf: i64 = 0
    let i: i64 = 0
    let c: i64 = 0
    mut r = advance()
    if cur_type() == TK_IDENT {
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
        mut r = __byte_store(path_buf, i, '.')
        mut r = __byte_store(path_buf, i + 1, 'a')
        mut r = __byte_store(path_buf, i + 2, 'l')
        mut r = __byte_store(path_buf, i + 3, 0)
        mut mod_fp = fopen(path_buf, "r")
        if mod_fp < 3 {
            mut r = parse_error("mod: file not found")
            mut r = 1
        } else {
            mut mod_src = read_whole(mod_fp)
            mut mod_size = g_read_size
            fclose(mod_fp)
            mut r = text_enter(path_buf, mod_src, mod_size)
            mut r = lex()
            mut r = parse_program()
            mut r = text_leave()
        }
    } else {
        mut r = parse_error("mod: expected identifier")
        mut r = 1
    }
    if is_op(';') == 1 { mut r = advance() }
    mut r = 0
}

// package "name" - declares the package name
// version "x.y.z" - declares the package version, right after the package
// These are parsed and accepted but have no codegen effect.
// Future: deps { name = "version", ... } for external dependencies.
fn parse_package() (r: i64)
{
    mut r = advance()
    if cur_type() == TK_STR {
        mut r = advance()
    } else {
        mut r = parse_error("package: expected string")
    }
    if is_op(';') == 1 { mut r = advance() }
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "version") == 1 {
            mut r = advance()
            if cur_type() == TK_STR {
                mut r = advance()
            } else {
                mut r = unexpected("expected the version as a string")
            }
            if is_op(';') == 1 { mut r = advance() }
        }
    }
    mut r = 0
}

// `extern fn NAME(a: T, ...) (r: T)`: a function that the program calls
// and that the host gives it: JavaScript on the web, another object file
// on the other systems.  It has no body.  The declaration says how many
// arguments a call has and their types, and it goes into the DFVM
// assembly (".extern") when the program calls the function.  The word
// repeatable and needs(...) behind it are the contracts that it may have.
fn parse_extern_decl() (r: i64)
{
    let name: i64 = 0
    let params: i64 = 0
    let rets: i64 = 0
    let nd: i64 = 0
    let rep: i64 = 0
    let more: i64 = 0
    let line: i64 = 0
    mut r = advance()
    if is_kw(KW_FN) == 1 {
        mut r = advance()
        if cur_type() == TK_IDENT {
            mut name = cur_val()
            mut r = advance()
        } else {
            mut r = unexpected("expected the name of the function after extern fn")
        }
        mut g_bool_var_count = 0
        mut params = parse_params()
        if is_op('(') == 1 {
            mut rets = parse_params()
        }
        // repeatable: the same arguments give the same result (=== Memo
        // ===); needs(...): what the host must have (=== Hosts that a node
        // needs ===); in either order
        mut more = 2
        while more > 0 {
            mut more = more - 1
            if contract_word() == CONTRACT_REPEATABLE {
                mut rep = emit_contract(CONTRACT_REPEATABLE, 0, rep, cur_line())
                mut r = advance()
            } else if contract_word() == CONTRACT_NEEDS {
                mut line = cur_line()
                mut rep = emit_contract(CONTRACT_NEEDS, emit_str(parse_needs()), rep, line)
            } else {
                mut more = 0
            }
        }
        if name > 0 {
            mut nd = emit_node(ND_FUNC, name + 0, params, rets, 0)
            if nd < g_ast_cap { __mem_store(g_fn_where + nd * 8, where_now()) }
            if nd < g_ast_cap { __mem_store(g_fn_contract + nd * 8, rep) }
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
    if cur_type() == TK_IDENT {
        if my_str_eq(cur_val(), "export") == 1 {
            if __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_KW {
                if __mem_load(g_tok_val + (g_tok_idx + 1) * 8) == KW_FN {
                    mut nd = advance()
                    mut nd = parse_fn()
                    if gn_of_fn(nd) >= 0 {
                        mut r = error_at(ast_line(nd), "an export fn has no type parameters: the host calls it with the types it declares", ast_val(nd))
                    }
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
    let tok0: i64 = 0
    let gen: i64 = 0
    mut tok0 = g_tok_idx
    mut line = cur_line()
    mut r = advance()
    mut sname = "_"
    if cur_type() == TK_IDENT {
        mut sname = cur_val()
        mut r = advance()
    } else {
        mut r = unexpected("expected the name of the struct")
    }
    // a copy of a generic struct has the name NAME<T1,T2>
    if g_gx_on == 1 { mut sname = g_gx_name }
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
    if g_tp_n > 0 { mut gen = 1 }
    mut r = expect_op('{', "expected { after the name of the struct")
    while is_op('}') == 0 && cur_type() != TK_EOF {
        if is_kw(KW_MUT) == 1 { mut r = advance() }
        if cur_type() == TK_IDENT {
            mut fname = cur_val()
            mut i = g_sf_count
            while i > first {
                mut i = i - 1
                if __mem_load(g_sf_field + i * 8) == str_hash(fname) {
                    mut r = error_at(cur_line(), "there is a field of this name already", fname)
                }
            }
            mut r = advance()
            mut r = expect_op(':', "expected : and a type after the name of a field")
            mut ftype = need_type()
            if code_is_vec(ftype) == 1 {
                mut r = error_at(cur_line(), "a vector is a local of a kernel fn only, not a field", fname)
                mut ftype = TY_I64
            }
            mut r = sf_add(fname, ftype)
            if is_op(',') == 1 {
                mut r = advance()
            } else if is_op('}') == 0 && __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
                mut r = unexpected("expected , or } after a field")
            }
        } else {
            mut r = unexpected("a struct is { NAME: TYPE, ... }; expected the name of a field")
            mut r = advance()
        }
    }
    if is_op('}') == 1 {
        mut r = advance()
    } else {
        mut r = error_at(line, "this struct has no } at its end", sname)
    }
    mut r = st_add(sname, first, line)
    if gen == 1 { mut r = gn_add(2, tok0, g_st_count - 1, sname) }
    mut r = 0
}

fn parse_enum_decl() (r: i64)
{
    let en_tag: i64 = 0
    let en_name: i64 = 0
    let en_has_arg: i64 = 0
    let en_ty: i64 = 0
    let line: i64 = 0
    let tok0: i64 = 0
    let ename: string = 0
    let key: string = 0
    let tys: i64 = 0
    let nv: i64 = 0
    mut tok0 = g_tok_idx
    mut line = cur_line()
    if g_enum_n < 8191 { mut g_enum_n = g_enum_n + 1 }
    mut r = advance()
    if cur_type() == TK_IDENT {
        mut ename = cur_val()
        // a copy of a generic enum has the name NAME<T1,T2>
        if g_gx_on == 1 { mut ename = g_gx_name }
        __mem_store(g_en_name + g_enum_n * 8, str_hash(ename))
        __mem_store(g_en_str + g_enum_n * 8, ename)
        __mem_store(g_en_line + g_enum_n * 8, line)
        mut r = advance()
    } else {
        mut r = unexpected("expected the name of the enum")
        // the variants that follow still get names of their own
        mut ename = "?"
    }
    mut r = type_params()
    if g_tp_n > 0 { mut r = gn_add(3, tok0, g_enum_n, ename) }
    mut r = expect_op('{', "expected { after the name of the enum")
    while is_op('}') == 0 && cur_type() != TK_EOF {
        if cur_type() == TK_IDENT {
            mut en_name = cur_val()
            mut r = advance()
            mut en_has_arg = 0
            mut en_ty = 0
            mut nv = 0
            if is_op('(') == 1 {
                mut r = advance()
                if is_op(')') == 0 {
                    mut en_has_arg = 1
                    mut en_ty = need_type()
                    mut nv = 1
                    // several values: the fields of a struct of the
                    // compiler (=== Patterns ===)
                    if is_op(',') == 1 {
                        mut tys = malloc(8)
                        __mem_store(tys, en_ty)
                        while is_op(',') == 1 && nv < 64 {
                            mut r = advance()
                            if is_op(')') == 0 {
                                mut tys = grow_table(tys, nv * 8)
                                __mem_store(tys + nv * 8, need_type())
                                mut nv = nv + 1
                            }
                        }
                        if nv > 1 { mut en_ty = pt_tuple_type(ename, en_name, tys, nv, line) }
                    }
                }
                mut r = expect_op(')', "expected , or ) after the type of a value of the variant")
            }
            if g_gx_on == 1 {
                // the variants of a copy are its own: Option<i64>.Some
                mut key = str_join(str_join(ename, "."), en_name)
            } else {
                mut key = en_name
                if enum_lookup(en_name) >= 0 {
                    mut r = error_at(cur_line(), "there is a variant of this name already (the names of all variants differ)", en_name)
                }
            }
            mut r = enum_add(key + 0, en_tag, en_has_arg, en_ty)
            __mem_store(g_enum_str + (g_enum_count - 1) * 8, en_name)
            mut r = pt_tuple_note(g_enum_count - 1, nv)
            mut en_tag = en_tag + 1
            if is_op(',') == 1 {
                mut r = advance()
            } else if is_op('}') == 0 && __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
                mut r = unexpected("expected , or } after a variant")
            }
        } else {
            mut r = unexpected("an enum is { NAME, NAME(TYPE), ... }; expected the name of a variant")
            mut r = advance()
        }
    }
    if is_op('}') == 1 {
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
        mut r = __byte_store(g_err_nl, 0, '\n')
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
    if cur_type() == TK_IDENT {
        mut route_name = cur_val()
        mut r = advance()
    } else {
        if is_kw(KW_EXTEND) == 1 {
            mut r = unexpected("extending a route is not built yet: write all its arms in one route")
        } else {
            mut r = unexpected("expected the name of the route")
        }
        mut route_name = "_"
    }
    mut r = route_add(route_name)
    mut r = expect_op('{', "expected { after the name of the route")
    while is_op('}') == 0 && cur_type() != TK_EOF {
        mut cond_node = 0
        mut bind_var = 0
        mut cond_tok = 0
        if cur_type() == TK_IDENT {
            mut bind_var = cur_val()
            mut r = advance()
            if my_str_eq(bind_var, "_") == 0 {
                mut r = route_set_bind_var(bind_var)
                if is_kw(KW_IF) == 1 {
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
        mut r = expect_op(OP_FAT_ARROW, "expected => before the handler")
        mut handler_name = 0
        if cur_type() == TK_IDENT {
            mut handler_name = cur_val()
            mut r = advance()
        } else {
            mut r = unexpected("expected the name of a function, the handler")
            if is_op('}') == 0 && cur_type() != TK_EOF { mut r = advance() }
        }
        if is_op('(') == 1 {
            // HANDLER(v): the argument is always the value of the route
            mut r = advance()
            if cur_type() == TK_IDENT { mut r = advance() }
            mut r = expect_op(')', "a handler takes the value of the route alone; expected )")
        }
        mut arm = __mem_load(g_route_state + 24)
        if arm < 64 && g_route_count > 0 {
            __mem_store(g_route_tok + (g_route_count - 1) * 512 + arm * 8, cond_tok)
        }
        mut r = route_arm_add(cond_node, handler_name)
        if is_op(',') == 1 {
            mut r = advance()
        } else if is_op('}') == 0 && __mem_load(g_tok_line + (g_tok_idx - 1) * 8) == cur_line() {
            mut r = unexpected("expected , or } after an arm of the route")
            mut r = advance()
        }
    }
    if is_op('}') == 1 {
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
    while done == 0 && cur_type() != TK_EOF {
        if is_op('{') == 1 { mut depth = depth + 1 }
        if is_op('}') == 1 {
            mut depth = depth - 1
            if depth <= 0 { mut done = 1 }
        }
        if cur_type() == TK_KW && depth == 0 { mut done = 2 }
        if done < 2 { mut r = advance() }
    }
    mut r = 0
}

fn parse_program() (r: i64)
{
    let handled: i64 = 0
    mut r = bool_prescan()
    while cur_type() != TK_EOF {
        mut handled = 0
        mut g_tp_n = 0
        if is_kw(KW_PUB) == 1 { mut r = advance() mut handled = 1 }
        if handled == 0 { if is_kw(KW_USE) == 1 { mut r = parse_import() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_EXTERN) == 1 { mut r = parse_extern_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_FN) == 1 { mut r = parse_fn() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_CORO) == 1 { mut r = parse_fn() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_LET) == 1 { mut r = parse_glob_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_MUT) == 1 { mut r = parse_glob_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_STRUCT) == 1 { mut r = parse_struct_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_ENUM) == 1 { if prelude_skip_enum() == 0 { mut r = parse_enum_decl() } mut handled = 1 } }
        if handled == 0 { if is_kw(KW_GRAPH) == 1 { mut r = parse_graph() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_IMPORT) == 1 { mut r = parse_import() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_MOD) == 1 { mut r = parse_mod() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_PACKAGE) == 1 { mut r = parse_package() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_ROUTE) == 1 { mut r = parse_route_decl() mut handled = 1 } }
        if handled == 0 { if is_kw(KW_EXTEND) == 1 { mut r = skip_decl("extending a route is not built yet: write all its arms in one route") mut handled = 1 } }
        if handled == 0 { if is_kw(KW_PIPELINE) == 1 { mut r = skip_decl("pipeline is not built yet: write a graph") mut handled = 1 } }
        if handled == 0 { if parse_kernel_fn() == 1 { mut handled = 1 } }
        if handled == 0 { if parse_test_fn() == 1 { mut handled = 1 } }
        if handled == 0 { if parse_export_fn() == 1 { mut handled = 1 } }
        if handled == 0 { if parse_const_decl() == 1 { mut handled = 1 } }
        if handled == 0 { if parse_impl() == 1 { mut handled = 1 } }
        if handled == 0 && is_op(';') == 1 { mut r = advance() mut handled = 1 }
        if handled == 0 {
            mut r = unexpected("expected a declaration (fn, coro, let, const, struct, enum, graph, route, import, ...) at the top of a file")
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
    while done == 0 && cur_type() != TK_EOF {
        if is_op('{') == 1 { mut depth = depth + 1 }
        if is_op('}') == 1 { mut depth = depth - 1 }
        mut r = advance()
        if depth <= 0 && cur_type() == TK_KW {
            if __mem_load(g_tok_line + (g_tok_idx - 1) * 8) != cur_line() { mut done = 1 }
        }
        // kernel fn and export fn begin with a name
        if depth <= 0 && cur_type() == TK_IDENT && __mem_load(g_tok_type + (g_tok_idx + 1) * 8) == TK_KW { mut done = 1 }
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
// The ".file" and ".line" lines of the text (dfvm_line): the file (its
// number + 1) and the line that the last ones named, 0 for none, and the
// depth of the functions being written, which nest in the text.
let g_da_file: i64 = 0
let g_da_line: i64 = 0
let g_da_depth: i64 = 0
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
let g_dfvm_frames: i64 = 0   // the slices of frame() so far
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
// (dfvm_all_funcs).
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
            mut i = -1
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
            mut i = -1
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
            mut i = -1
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
            mut i = -1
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
            mut i = -1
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
            mut i = -1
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
    if ty >= TY_SLICE_I8 && ty <= TY_SLICE_BF16 { mut r = ty }
    if ty >= TY_F32X8 && ty <= TY_I8X32 { mut r = ty }
}

// The type code of the vector type named ty, 0 for any other name: 40
// f32x8 (8 floats of 4 bytes), 41 i32x8, 42 i16x16, 43 i8x32.  A vector
// is 256 bits; it is a local of a kernel fn only.
fn vec_code(ty: i64) (r: i64)
{
    mut r = 0
    if my_str_eq(ty, "f32x8") == 1 { mut r = TY_F32X8 }
    if my_str_eq(ty, "i32x8") == 1 { mut r = TY_I32X8 }
    if my_str_eq(ty, "i16x16") == 1 { mut r = TY_I16X16 }
    if my_str_eq(ty, "i8x32") == 1 { mut r = TY_I8X32 }
}

// The name of the vector type of type code c.
fn vec_code_name(c: i64) (r: string)
{
    mut r = "f32x8"
    if c == TY_I32X8 { mut r = "i32x8" }
    if c == TY_I16X16 { mut r = "i16x16" }
    if c == TY_I8X32 { mut r = "i8x32" }
}

// The number of lanes of the vector type code t.
fn vec_lanes(t: i64) (r: i64)
{
    mut r = 8
    if t == TY_I16X16 { mut r = 16 }
    if t == TY_I8X32 { mut r = 32 }
}

// 1 when the type code t is a vector.
fn code_is_vec(t: i64) (r: i64)
{
    mut r = 0
    if t >= TY_F32X8 {
        if t <= TY_I8X32 { mut r = 1 }
    }
}

// The name of the slice type of type code c, for messages.
fn slice_code_name(c: i64) (r: string)
{
    mut r = "a slice"
    if c == TY_SLICE_I8 { mut r = "[i8]" }
    if c == TY_SLICE_U8 { mut r = "[u8]" }
    if c == TY_SLICE_I16 { mut r = "[i16]" }
    if c == TY_SLICE_U16 { mut r = "[u16]" }
    if c == TY_SLICE_I32 { mut r = "[i32]" }
    if c == TY_SLICE_U32 { mut r = "[u32]" }
    if c == TY_SLICE_I64 { mut r = "[i64]" }
    if c == TY_SLICE_U64 { mut r = "[u64]" }
    if c == TY_SLICE_F32 { mut r = "[f32]" }
    if c == TY_SLICE_F64 { mut r = "[f64]" }
    if c == TY_SLICE_BF16 { mut r = "[bf16]" }
    if c >= 64 { mut r = ty_name(c) }
}

// 1 when the type code t (or the type t) is a slice.
fn code_is_slice(t: i64) (r: i64)
{
    mut r = 0
    if t >= TY_SLICE_I8 {
        if t <= TY_SLICE_BF16 { mut r = 1 }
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
    if c <= TY_SLICE_U8 { mut r = 1 }
    if c >= TY_SLICE_I16 {
        if c <= TY_SLICE_U16 { mut r = 2 }
    }
    if c >= TY_SLICE_I32 {
        if c <= TY_SLICE_U32 { mut r = 4 }
    }
    if c == TY_SLICE_F32 { mut r = 4 }
    if c == TY_SLICE_BF16 { mut r = 2 }
}

// The type of the load (store 0) or the store (store 1) of an element of
// the slice type c in memory (MT_...; see dfvm_mem_name).
fn slice_elem_mem(c: i64, store: i64) (r: i64)
{
    mut r = MT_I64
    if store == 0 {
        if c == TY_SLICE_I8 { mut r = MT_I8 }
        if c == TY_SLICE_U8 { mut r = MT_U8 }
        if c == TY_SLICE_I16 { mut r = MT_I16 }
        if c == TY_SLICE_U16 { mut r = MT_U16 }
        if c == TY_SLICE_I32 { mut r = MT_I32 }
        if c == TY_SLICE_U32 { mut r = MT_U32 }
    } else {
        if c <= TY_SLICE_U8 { mut r = MT_U8 }
        if c >= TY_SLICE_I16 {
            if c <= TY_SLICE_U16 { mut r = MT_I16 }
        }
        if c >= TY_SLICE_I32 {
            if c <= TY_SLICE_U32 { mut r = MT_I32 }
        }
    }
    if c == TY_SLICE_F32 { mut r = MT_F32 }
    if c == TY_SLICE_BF16 { mut r = MT_BF16 }
}

// The type code of an element of the slice type c as a value: f32 for
// [f32] and [bf16], f64 for [f64], 0 for the whole numbers.
fn slice_elem_code(c: i64) (r: i64)
{
    mut r = 0
    if c >= 64 { mut r = type_code(ty_of(c)) }
    if c == TY_SLICE_F32 { mut r = 2 }
    if c == TY_SLICE_F64 { mut r = 1 }
    if c == TY_SLICE_BF16 { mut r = 2 }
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
    mut pk = ast_kind(p)
    if pk == ND_LIST {
        mut inner = ast_a(p)
        mut result = ast_a(inner)
    } else if pk == ND_PARAM {
        mut result = ast_a(p)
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
            } else if my_str_eq(p, s) == 1 {
                mut found = p
            } else {
                mut idx = (idx + 1) & 65535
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
    mut k = ast_kind(nd)
    if k == ND_IDENT { mut r = ast_val(nd) }
    if k == ND_FIELD {
        mut a = ast_a(nd)
        if ty_kind(ty_at(a)) != TYK_PTR { mut r = field_base_var(a) }
    }
}

// === Parameter lists and other helpers on the syntax tree ===
fn extract_name(p: i64) (r: i64)
{
    let pk: i64 = 0
    let inner: i64 = 0
    let result: i64 = 0
    mut pk = ast_kind(p)
    if pk == ND_LIST {
        mut inner = ast_a(p)
        mut result = ast_val(inner)
    } else if pk == ND_PARAM {
        mut result = ast_val(p)
    }
    mut r = result
}

fn extract_next(p: i64) (r: i64)
{
    let pk: i64 = 0
    let result: i64 = 0
    mut pk = ast_kind(p)
    if pk == ND_LIST {
        mut result = ast_b(p)
    }
    mut r = result
}

fn find_last_stmt(nd: i64) (r: i64)
{
    let s: i64 = 0
    let last: i64 = 0
    mut s = nd
    mut last = 0
    while s > 0 {
        let k: i64 = 0
        mut k = ast_kind(s)
        if k == ND_LIST {
            let stmt: i64 = 0
            mut stmt = ast_a(s)
            if stmt > 0 {
                mut last = stmt
            }
            mut s = ast_b(s)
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
    mut g_ast_start = malloc(1048576)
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
    mut g_tp_cons = malloc(512)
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
    mut g_file_src = malloc(8192)
    mut g_file_len = malloc(8192)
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
        // its text is the one that is read now
        __mem_store(g_file_src + g_file_n * 8, g_src)
        __mem_store(g_file_len + g_file_n * 8, g_size)
        mut g_cur_file = g_file_n
        mut g_file_n = g_file_n + 1
    }
}

// The texts that the parser has left to read another one (text_enter),
// 7 words each: g_src, g_size, g_pos, g_tok_idx, g_line, g_tok_start_line
// and the file; a text read from a text lies above it.
let g_text_keep: i64 = 0
let g_text_depth: i64 = 0
let g_text_cap: i64 = 0

// The parser leaves the text it reads for the text src of size bytes,
// which is one more file, name: lex puts its tokens behind those there
// are, and the parser stands at the first of them.  text_leave brings the
// parser back to where it was.
fn text_enter(name: string, src: i64, size: i64) (r: i64)
{
    let p: i64 = 0
    if g_text_depth >= g_text_cap {
        if g_text_cap == 0 {
            mut g_text_cap = 64
            mut g_text_keep = malloc(g_text_cap * 56)
        } else {
            mut g_text_keep = grow_table(g_text_keep, g_text_cap * 56)
            mut g_text_cap = g_text_cap * 2
        }
    }
    mut p = g_text_keep + g_text_depth * 56
    mut g_text_depth = g_text_depth + 1
    __mem_store(p, g_src)
    __mem_store(p + 8, g_size)
    __mem_store(p + 16, g_pos)
    __mem_store(p + 24, g_tok_idx)
    __mem_store(p + 32, g_line)
    __mem_store(p + 40, g_tok_start_line)
    mut g_src = src
    mut g_size = size
    mut g_pos = 0
    mut g_line = 1
    mut g_tok_start_line = 1
    __mem_store(p + 48, file_add(name))
    mut g_tok_idx = g_tok_count
    mut r = 0
}

fn text_leave() (r: i64)
{
    let p: i64 = 0
    mut g_text_depth = g_text_depth - 1
    mut p = g_text_keep + g_text_depth * 56
    mut g_cur_file = __mem_load(p + 48)
    mut g_src = __mem_load(p)
    mut g_size = __mem_load(p + 8)
    mut g_pos = __mem_load(p + 16)
    mut g_tok_idx = __mem_load(p + 24)
    mut g_line = __mem_load(p + 32)
    mut g_tok_start_line = __mem_load(p + 40)
    mut r = 0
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
    let store: string = "lib/graph_store.al"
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
        // graph_eval: a graph around the node, and a function that runs it
        // (=== Graphs on given values ===)
        if g_ge_n > 0 { mut r = ge_read() }
        // a program with a graph has lib/graph.al without importing it
        if g_gp_graphs > 0 && gp_function("graph_run") == 0 {
            mut r = import_file(lib + 0)
        }
        // and one whose nodes say memo, or read and write names of the
        // store, has lib/graph_store.al (=== Memo ===)
        if g_gp_store == 1 && gp_function("graph_memo") == 0 {
            mut r = import_file(store + 0)
        }
        // Option, Result and their functions (=== The prelude ===)
        mut r = prelude_read()
        // what format and buf_format call (=== Formatting ===)
        mut r = fm_read()
        // parser --test: the main of the tests (=== Test functions ===)
        if g_test_on == 1 { mut r = test_read_runner() }
        mut r = ty_resolve()
        // the texts of the program are all read (mm_program_id)
        mut g_mm_files = g_file_n
        if g_gp_graphs > 0 { mut r = gp_lower() }
        mut g_reading = 0
        mut r = 0
        if g_compile_errors > 0 {
            mut r = 1
        }
    }
}
