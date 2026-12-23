// alang self-hosting compiler (selfhost/parser.al): the prelude, which every program has.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === The prelude ===
//
// Every program has Option and Result, and a few functions on them,
// without an import (SYNTAX.md, "The prelude").  Their text is below; the
// parser reads it after the files of the program (do_parse), as if the
// program imported it last, from a file named "prelude".
//
// The names of variants are the same in the whole program, so a program
// that declares an enum Option or Result, or a variant Some, None, Ok or
// Err, has an error at the line of its declaration (prelude_clash): the
// enums of the prelude are the ones that the program and every library
// share.  A function of the program with the name of one of the prelude
// comes first, as one does with the name of a builtin, and the prelude's
// is left out (prelude_has_fn).  The functions are generic, so a program
// gets the code of those it calls, for the types it calls them with; the
// impl blocks give the same as methods (o.unwrap_or(d)).

fn prelude_text() (r: string)
{
    mut r = "// The prelude: what every program has without an import.

// A value that may be missing: Some(v), or None.
enum Option<T> { Some(T), None }

// The result of a step that can fail: Ok(v), or Err(e) with what went wrong.
enum Result<T, E> { Ok(T), Err(E) }

// What o holds, or d when o is None.
fn unwrap_or<T>(o: Option<T>, d: T) (r: T) {
    match o {
        Some(v) => v,
        None => d,
    }
}

// o as a Result: Ok(v) for Some(v), Err(e) for None.
fn ok_or<T, E>(o: Option<T>, e: E) (r: Result<T, E>) {
    match o {
        Some(v) => Ok(v),
        None => Err(e),
    }
}

// x with f applied to what its Err holds; an Ok stays as it is.
fn map_err<T, E, F>(x: Result<T, E>, f: fn(E) (F)) (r: Result<T, F>) {
    match x {
        Ok(v) => Ok(v),
        Err(e) => Err(f(e)),
    }
}

fn is_some<T>(o: Option<T>) (r: bool) {
    match o {
        Some(_) => true,
        None => false,
    }
}

fn is_none<T>(o: Option<T>) (r: bool) {
    match o {
        Some(_) => false,
        None => true,
    }
}

fn is_ok<T, E>(x: Result<T, E>) (r: bool) {
    match x {
        Ok(_) => true,
        Err(_) => false,
    }
}

fn is_err<T, E>(x: Result<T, E>) (r: bool) {
    match x {
        Ok(_) => false,
        Err(_) => true,
    }
}

// The same as methods: o.unwrap_or(d), o.is_some(), x.map_err(f), ...
impl<T> Option<T> {
    fn unwrap_or(self, d: T) (r: T) {
        match self {
            Some(v) => v,
            None => d,
        }
    }

    fn ok_or<E>(self, e: E) (r: Result<T, E>) {
        match self {
            Some(v) => Ok(v),
            None => Err(e),
        }
    }

    fn is_some(self) (r: bool) {
        match self {
            Some(_) => true,
            None => false,
        }
    }

    fn is_none(self) (r: bool) {
        match self {
            Some(_) => false,
            None => true,
        }
    }
}

impl<T, E> Result<T, E> {
    fn map_err<F>(self, f: fn(E) (F)) (r: Result<T, F>) {
        match self {
            Ok(v) => Ok(v),
            Err(e) => Err(f(e)),
        }
    }

    fn is_ok(self) (r: bool) {
        match self {
            Ok(_) => true,
            Err(_) => false,
        }
    }

    fn is_err(self) (r: bool) {
        match self {
            Ok(_) => false,
            Err(_) => true,
        }
    }
}
"
}

let g_prelude_on: i64 = 0   // 1 while the parser reads the prelude, 2
                            //   after an enum of it clashed
let g_prelude_file: i64 = -1    // its number among the files

// The declarations of the prelude go into the program, behind those of
// its files, as import_file does with a file.
fn prelude_read() (r: i64)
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
    mut text = prelude_text()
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
    mut saved_file = file_add("prelude")
    mut g_prelude_file = g_cur_file
    mut g_tok_idx = g_tok_count
    mut r = lex()
    mut g_prelude_on = 1
    mut r = parse_program()
    mut g_prelude_on = 0
    mut g_cur_file = saved_file
    mut g_src = saved_src
    mut g_size = saved_size
    mut g_pos = saved_pos
    mut g_tok_idx = saved_tok_idx
    mut g_line = saved_line
    mut g_tok_start_line = saved_start_line
    mut r = 0
}

// While the prelude is read, at the token enum: 1 when the enum clashes
// with the program's names (prelude_clash), after it is passed over.
fn prelude_skip_enum() (r: i64)
{
    mut r = 0
    if g_prelude_on >= 1 {
        if prelude_clash() == 1 {
            // and the functions of the prelude, whose types are not there
            mut g_prelude_on = 2
            while is_op('}') == 0 && cur_type() != TK_EOF {
                mut r = advance()
            }
            mut r = advance()
            mut r = 1
        }
    }
}

// While the prelude is read, at the token enum: 1 when the program has an
// enum of the same name or a variant of a name of this enum, after an
// error at the line of the program's enum.  The prelude's enum is then
// passed over (parse_enum_decl), so that the error is not said twice.
fn prelude_clash() (r: i64)
{
    let i: i64 = 0
    let e: i64 = 0
    let h: i64 = 0
    let depth: i64 = 0
    let prev: i64 = 0
    let t: i64 = 0
    let v: i64 = 0
    let name: string = 0
    let decl: string = 0
    mut r = 0
    mut name = __mem_load(g_tok_val + (g_tok_idx + 1) * 8)
    mut decl = prelude_decl_text(__mem_load(g_tok_line + g_tok_idx * 8))
    mut h = str_hash(name)
    mut e = 1
    while e <= g_enum_n && r == 0 {
        if __mem_load(g_en_name + e * 8) == h {
            mut r = error_at(__mem_load(g_en_line + e * 8), str_join(str_join("every program has ", decl), " (the prelude), so it declares no enum of this name: leave this one out, and write the types where it is used, as in"), prelude_example(name))
            mut r = 1
        }
        mut e = e + 1
    }
    mut e = 0
    while e < g_st_count && r == 0 {
        if __mem_load(g_st_name + e * 8) == h {
            mut r = error_at(__mem_load(g_st_line + e * 8), str_join(str_join("every program has ", decl), " (the prelude), so a struct needs another name"), name)
            mut r = 1
        }
        mut e = e + 1
    }
    // the names of the variants: the names after { and after , between
    // the braces
    mut i = g_tok_idx + 2
    mut t = __mem_load(g_tok_type + i * 8)
    while t != TK_EOF && depth >= 0 && r == 0 {
        mut v = __mem_load(g_tok_val + i * 8)
        if t == TK_OP && (v == '{' || v == '(') { mut depth = depth + 1 }
        if t == TK_OP && (v == '}' || v == ')') {
            mut depth = depth - 1
            if depth == 0 { mut depth = -1 }
        }
        if t == TK_IDENT && depth == 1 && (prev == '{' || prev == ',') {
            mut e = prelude_variant_enum(v)
            if e > 0 {
                mut r = error_at(__mem_load(g_en_line + e * 8), str_join(str_join("every program has ", decl), " (the prelude), whose variants are names of their own: give this variant another name"), v)
                mut r = 1
            }
        }
        mut prev = 0
        if t == TK_OP { mut prev = v }
        mut i = i + 1
        mut t = __mem_load(g_tok_type + i * 8)
    }
}

// The enum of the program that has a variant called name, 0 for none.
fn prelude_variant_enum(name: i64) (r: i64)
{
    let i: i64 = 0
    let h: i64 = 0
    mut r = 0
    mut h = str_hash(name)
    while i < g_enum_count && r == 0 {
        if __mem_load(g_enum_name + i * 8) == h { mut r = __mem_load(g_enum_of + i * 8) }
        mut i = i + 1
    }
}

// The line of the prelude at the place p, without the blanks at its start:
// the declaration of an enum, for the messages of prelude_clash.
fn prelude_decl_text(p: i64) (r: string)
{
    let text: string = 0
    let line: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut text = prelude_text()
    mut line = 1
    while __byte_load(text, i) != 0 && line < line_of(p) {
        if __byte_load(text, i) == '\n' { mut line = line + 1 }
        mut i = i + 1
    }
    while __byte_load(text, i + n) != 0 && __byte_load(text, i + n) != '\n' {
        mut n = n + 1
    }
    mut r = str_cut(text + i, n)
}

// How a value of the enum name of the prelude is written with its types.
fn prelude_example(name: string) (r: string)
{
    mut r = str_join(name, "<i64>")
    if str_hash(name) == str_hash("Result") { mut r = "Result<i64, string>" }
}

// While the prelude is read: 1 when the program has a function called
// name, which comes first; the prelude's is left out (parse_fn).  After
// an enum of the prelude clashed, all of them are.
fn prelude_has_fn(name: string) (r: i64)
{
    let list: i64 = 0
    let nd: i64 = 0
    mut r = 0
    if g_prelude_on == 2 { mut r = 1 }
    mut list = g_func_list
    while list > 0 && r == 0 {
        mut nd = ast_field(list, g_ast_a)
        if nd > 0 {
            if my_str_eq(ast_field(nd, g_ast_val), name) == 1 { mut r = 1 }
        }
        mut list = ast_field(list, g_ast_b)
    }
}
