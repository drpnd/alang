// alang self-hosting compiler (selfhost/parser.al): the lexer.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Lexer ===

fn is_alpha(c: i64) (r: i64)
{
    mut r = 0
    if c >= 'A' {
        if c <= 'Z' { mut r = 1 }
    }
    if c >= 'a' {
        if c <= 'z' { mut r = 1 }
    }
    if c == '_' { mut r = 1 }
}

fn is_digit(c: i64) (r: i64)
{
    if c >= '0' { if c <= '9' { mut r = 1 } else { mut r = 0 } }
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
    if c == ' ' { mut r = 1 } else {
        if c == '\n' { mut r = 1 } else {
            if c == '\t' { mut r = 1 } else { mut r = 0 }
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
        if r == '\n' { mut g_line = g_line + 1 }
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
    mut g_ast_start = grow_table(g_ast_start, g_ast_cap * 8)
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
    if __str_eq(s, "fn") == 1 { mut r = KW_FN }
    if __str_eq(s, "let") == 1 { mut r = KW_LET }
    if __str_eq(s, "mut") == 1 { mut r = KW_MUT }
    if __str_eq(s, "if") == 1 { mut r = KW_IF }
    if __str_eq(s, "else") == 1 { mut r = KW_ELSE }
}

fn check_kw2(s: i64) (r: i64)
{
    mut r = 0
    if __str_eq(s, "while") == 1 { mut r = KW_WHILE }
    if __str_eq(s, "for") == 1 { mut r = KW_FOR }
    if __str_eq(s, "match") == 1 { mut r = KW_MATCH }
    if __str_eq(s, "return") == 1 { mut r = KW_RETURN }
    if __str_eq(s, "break") == 1 { mut r = KW_BREAK }
    if __str_eq(s, "continue") == 1 { mut r = KW_CONTINUE }
}

fn check_kw3(s: i64) (r: i64)
{
    mut r = 0
    if __str_eq(s, "struct") == 1 { mut r = KW_STRUCT }
    if __str_eq(s, "enum") == 1 { mut r = KW_ENUM }
    if __str_eq(s, "extern") == 1 { mut r = KW_EXTERN }
    if __str_eq(s, "graph") == 1 { mut r = KW_GRAPH }
    if __str_eq(s, "coro") == 1 { mut r = KW_CORO }
    if __str_eq(s, "yield") == 1 { mut r = KW_YIELD }
    if __str_eq(s, "await") == 1 { mut r = KW_AWAIT }
    if __str_eq(s, "import") == 1 { mut r = KW_IMPORT }
    if __str_eq(s, "pub") == 1 { mut r = KW_PUB }
    if __str_eq(s, "use") == 1 { mut r = KW_USE }
    if __str_eq(s, "mod") == 1 { mut r = KW_MOD }
    if __str_eq(s, "package") == 1 { mut r = KW_PACKAGE }
}

fn check_kw4(s: i64) (r: i64)
{
    mut r = 0
    if __str_eq(s, "route") == 1 { mut r = KW_ROUTE }
    if __str_eq(s, "extend") == 1 { mut r = KW_EXTEND }
    if __str_eq(s, "pipeline") == 1 { mut r = KW_PIPELINE }
    if __str_eq(s, "in") == 1 { mut r = KW_IN }
    if __str_eq(s, "loop") == 1 { mut r = KW_LOOP }
}

fn check_keyword(s: i64) (r: i64)
{
    mut r = check_kw1(s)
    if r == 0 { mut r = check_kw2(s) }
    if r == 0 { mut r = check_kw3(s) }
    if r == 0 { mut r = check_kw4(s) }
}

// 1 while the lexer reads the main of parser --test, whose names of tests
// have a dot (test.NAME, === Test functions ===).
let g_lex_dots: i64 = 0

fn lex_ident(c: i64) (r: i64)
{
    let start: i64 = 0
    mut start = g_pos
    while is_alpha(c) == 1 { mut c = next_ch() }
    while is_ident_char(c) == 1 || c == '.' && g_lex_dots == 1 { mut c = next_ch() }
    let len: i64 = 0
    mut len = g_pos - start
    let s: i64 = 0
    mut s = copy_str(start, len)
    let kw: i64 = 0
    mut kw = check_keyword(s)
    if kw > 0 {
        mut r = emit_tok(TK_KW, kw)
    } else {
        mut r = emit_tok(TK_IDENT, s)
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
    if g_gx_ck >= 0 { mut r = gn_note() }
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
    if c == 'a' { mut r = 7 }
    if c == 'b' { mut r = 8 }
    if c == 'f' { mut r = 12 }
    if c == 'n' { mut r = 10 }
    if c == 'r' { mut r = 13 }
    if c == 't' { mut r = 9 }
    if c == 'v' { mut r = 11 }
    if c == '\\' { mut r = 92 }
    if c == '\'' { mut r = 39 }
    if c == '"' { mut r = 34 }
    mut n = 0
    if c == 'x' { mut n = 2 }
    if c == 'u' { mut n = 4 }
    if c == 'U' { mut n = 8 }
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
    if c >= '0' {
        if c <= '7' {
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
    } else if cp < 2048 {
        mut r = pool_byte(192 | (cp >> 6))
        mut r = pool_byte(128 | (cp & 63))
    } else if cp < 65536 {
        mut r = pool_byte(224 | (cp >> 12))
        mut r = pool_byte(128 | ((cp >> 6) & 63))
        mut r = pool_byte(128 | (cp & 63))
    } else {
        mut r = pool_byte(240 | (cp >> 18))
        mut r = pool_byte(128 | ((cp >> 12) & 63))
        mut r = pool_byte(128 | ((cp >> 6) & 63))
        mut r = pool_byte(128 | (cp & 63))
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
        } else if c == '"' {
            mut done = 1
        } else {
            if c == '\\' {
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
    mut r = pool_byte(0)
    mut r = emit_tok(TK_STR, s)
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
    if c == '\\' {
        mut v = lex_escape()
    } else {
        if c == '\'' {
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
    if c != '\'' {
        mut r = lex_error("a character literal holds one character and ends with '")
        while c != '\'' {
            if g_pos >= g_size { mut c = '\'' } else { mut c = next_ch() }
        }
    }
    mut r = emit_tok(TK_INT, v)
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
    if c == '0' {
        if peek(1) == 'x' { mut ishex = 4 }
        if peek(1) == 'b' { mut ishex = 1 }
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
            if val == 1844674407370955161 && c > '5' { mut over = 1 }
            mut val = val * 10 + (c - 48)
            mut r = fl_digit(nd, c - 48)
            mut nd = nd + 1
            mut c = next_ch()
        }
        if c == '.' {
            // c is the '.' at g_pos.  A second '.' right after it makes this
            // the range operator (0..10), not a fraction.
            mut nc = peek(1)
            if nc != '.' {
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
        if c == 'e' { mut esign = 2 }
        if c == 'E' { mut esign = 2 }
        if esign == 2 {
            mut nc = peek(1)
            mut esign = 0
            if is_digit(nc) == 1 { mut esign = 1 }
            if nc == '+' { if is_digit(peek(2)) == 1 { mut esign = 1  mut c = next_ch() } }
            if nc == '-' { if is_digit(peek(2)) == 1 { mut esign = 0 - 1  mut c = next_ch() } }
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
        mut r = emit_tok(TK_FLOAT, farr)
    } else {
        if over == 1 { mut r = lex_error("a whole number has at most 64 bits") }
        mut r = emit_tok(TK_INT, val)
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
    } else if i == 4096 {
        mut r = lex_error("a float literal has more than 4096 digits")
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
        } else if fl_limb(n - 1) == 0 { mut n = n - 1 } else { mut go = 0 }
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
        } else if e2 >= 0 - 1022 {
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
        } else if e10 + n >= 0 - 400 {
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
                } else if (m & 1) == 1 { mut m = m + 1 }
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

fn lex_op(c: i64) (r: i64)
{
    let n: i64 = 0
    mut n = peek(1)
    let code: i64 = 0
    mut code = c
    if n > 0 {
        if c == '=' {
            if n == '=' { mut code = OP_EQ } 
            if n == '>' { mut code = OP_FAT_ARROW }
        }
        if c == '!' { if n == '=' { mut code = OP_NE } }
        if c == '<' { if n == '=' { mut code = OP_LE } }
        // <- (SYNTAX.md): yield PORT <- VALUE.  a <- b was a < -b.
        if c == '<' { if n == '-' { mut code = OP_LEFT_ARROW } }
        if c == '>' { if n == '=' { mut code = OP_GE } }
        if c == '.' { if n == '.' { mut code = OP_DOT_DOT } }
        if c == ':' { if n == ':' { mut code = OP_COLON_COLON } }
        if c == '+' { if n == '=' { mut code = OP_ADD_ASSIGN } }
        if c == '-' {
            if n == '>' { mut code = OP_ARROW }
            if n == '=' { mut code = OP_SUB_ASSIGN }
        }
        if c == '*' { if n == '=' { mut code = OP_MUL_ASSIGN } }
        // */ ends no comment here; a*/*c*/b is a * b with a comment
        if c == '*' {
            if n == '/' {
                if peek(2) != '*' { mut r = lex_error("a */ without a /* before it") }
            }
        }
        if c == '/' { if n == '=' { mut code = OP_DIV_ASSIGN } }
        if c == '%' { if n == '=' { mut code = OP_MOD_ASSIGN } }
        if c == '|' { if n == '|' { mut code = OP_OR_OR } if n == '>' { mut code = OP_PIPE } }
        if c == '&' {
            if n == '&' { mut code = OP_AND_AND }
            if n == '=' { mut code = OP_AND_ASSIGN }
        }
        if c == '^' { if n == '=' { mut code = OP_XOR_ASSIGN } }
        if c == '|' { if n == '=' { mut code = OP_OR_ASSIGN } }
        if c == '>' { if n == '>' { mut code = OP_SHR } }
        if c == '<' { if n == '<' { mut code = OP_SHL } }
        // <<= and >>=: three characters
        if code == OP_SHR || code == OP_SHL {
            if peek(2) == '=' {
                mut code = code * 256 + 61
                mut g_pos = g_pos + 1
            }
        }
    }
    if code != c { mut g_pos = g_pos + 1 }
    mut r = emit_tok(TK_OP, code)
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
            if c == '*' && peek(1) == '/' {
                mut g_pos = g_pos + 1
                mut depth = depth - 1
            } else if c == '/' && peek(1) == '*' {
                mut g_pos = g_pos + 1
                mut depth = depth + 1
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
        } else if is_digit(c) == 1 {
            mut c = lex_number(c)
        } else if c == '"' {
            mut c = lex_string()
        } else if c == '\'' {
            mut c = lex_char()
        } else if c == '.' {
            if is_digit(peek(1)) == 1 {
                mut c = lex_number(c)
            } else {
                mut c = lex_op(c)
            }
        } else if c == '/' {
            let n: i64 = 0
            mut n = peek(1)
            if n == '/' {
                mut g_pos = g_pos + 1
                mut c = next_ch()
                while c != '\n' {
                    if g_pos >= g_size { mut c = '\n' }
                    else { mut c = next_ch() }
                }
                mut c = skip_ws(c)
            } else if n == '*' {
                mut c = lex_block_comment()
                mut c = skip_ws(c)
            } else {
                mut c = lex_op(c)
            }
        } else {
            mut c = lex_op(c)
        }
        // the token ends where the next character is
        if g_tok_count > ntok { __mem_store(g_tok_end + (g_tok_count - 1) * 8, g_pos) }
        mut c = skip_ws(c)
    }
    mut g_tok_start_line = g_line
    mut g_tok_start_pos = g_pos
    mut r = emit_tok(TK_EOF, 0)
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
    if cur_type() == TK_OP {
        if cur_val() == '(' || cur_val() == '[' { mut g_par_depth = g_par_depth + 1 }
        if cur_val() == ')' || cur_val() == ']' { mut g_par_depth = g_par_depth - 1 }
    }
    if __mem_load(g_tok_type + g_tok_idx * 8) != TK_EOF { mut g_tok_idx = g_tok_idx + 1 }
    mut r = 0
}

fn is_op(code: i64) (r: i64)
{
    mut r = 0
    if cur_type() == TK_OP {
        if cur_val() == code { mut r = 1 }
    }
}

fn is_kw(kw: i64) (r: i64)
{
    mut r = 0
    if cur_type() == TK_KW {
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
    if cur_type() == TK_EOF {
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
        __byte_store(buf, n, ',')
        __byte_store(buf, n + 1, ' ')
        __byte_store(buf, n + 2, 'n')
        __byte_store(buf, n + 3, 'o')
        __byte_store(buf, n + 4, 't')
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
