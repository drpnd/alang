// DFVM assembler
//
// Reads DFVM assembly text (described in dfvm/ASSEMBLY.md, written by
// "parser.al --emit-dfvm-asm" or by hand) and writes DFVM bytecode, the
// .dfvm file that the DFVM interpreters run.
//
//   dfvm-as INPUT OUTPUT --bytecode
//
// The program works in two passes over the text.  Pass 1 gives every
// global, function and label its number or code offset.  Pass 2 writes
// the code, with the names replaced by those numbers.
//
// Like selfhost/parser.al it has no libc: it talks to the kernel with
// __syscall.  The globals below hold the macOS numbers.  For a Linux
// x86-64 build the compiler stores the Linux values into them at startup;
// it recognises a program by this set of global names
// (is_host_runtime_program in parser.al).

let g_target_os: i64 = 0
let SC_READ: i64 = 3
let SC_WRITE: i64 = 4
let SC_OPEN: i64 = 5
let SC_CLOSE: i64 = 6
let SC_MMAP: i64 = 197
let SC_EXIT: i64 = 1
let SC_UNLINK: i64 = 10
let T_MAP_FLAGS: i64 = 4098

// Input text and the reader's position in it.  All positions are offsets
// into g_src.
let g_in_path: i64 = 0
let g_src: i64 = 0
let g_src_len: i64 = 0
let g_pos: i64 = 0          // start of the next line
let g_line: i64 = 0         // number of the current line, from 1
let g_lp: i64 = 0           // read position in the current line
let g_le: i64 = 0           // end of the current line, comment removed
let g_ws: i64 = 0           // start of the word scan_word found last
let g_wl: i64 = 0           // its length
let g_errors: i64 = 0
let g_num_ok: i64 = 0       // 1 when scan_int found a number

// Symbols: globals (kind 1, value = slot number), functions (kind 2,
// value = code offset) and labels (kind 3, value = code offset).  A label
// belongs to the function it stands in (g_sym_scope); globals and
// functions have scope 0.  g_sym_hash maps a name to its index + 1.
let g_sym_kind: i64 = 0
let g_sym_scope: i64 = 0
let g_sym_ptr: i64 = 0
let g_sym_len: i64 = 0
let g_sym_val: i64 = 0
let g_sym_count: i64 = 0
let g_sym_hash: i64 = 0

// The functions in the order of the bytecode's function table: first the
// ones at the top level, then the ones nested in another function
// (closures), each group in the order of the text.
let g_ftop: i64 = 0
let g_ftop_n: i64 = 0
let g_fnest: i64 = 0
let g_fnest_n: i64 = 0

let g_glob_val: i64 = 0
let g_glob_n: i64 = 0

// Functions being read: g_scope is the number of the innermost one (0
// outside any function), g_scope_stack holds the outer ones, and
// g_scope_next counts the .func lines so that both passes number the
// functions alike.
let g_scope: i64 = 0
let g_scope_stack: i64 = 0
let g_depth: i64 = 0
let g_scope_next: i64 = 0

// Local slots of the function being read (pass 2).  A nested function
// uses the entries from g_loc_base on; g_loc_stack keeps the outer bases.
let g_loc_ptr: i64 = 0
let g_loc_len: i64 = 0
let g_loc_n: i64 = 0
let g_loc_base: i64 = 0
let g_loc_stack: i64 = 0

// Output: code, string table, and where the code of the functions starts
// (after the global initialisers and the branch to main).
let g_code: i64 = 0
let g_code_pos: i64 = 0
let g_code_base: i64 = 0
let g_code_size: i64 = 0
let g_strs: i64 = 0
let g_strs_pos: i64 = 0
let g_emit: i64 = 0         // 0 in pass 1, 1 in pass 2

// === Runtime ===

fn sys_write(fd: i64, buf: i64, len: i64) (r: i64)
{
    mut r = __syscall(SC_WRITE, fd, buf, len)
}

fn sys_read(fd: i64, buf: i64, len: i64) (r: i64)
{
    mut r = __syscall(SC_READ, fd, buf, len)
}

fn sys_open(path: i64, flags: i64, mode: i64) (r: i64)
{
    mut r = __syscall(SC_OPEN, path, flags, mode)
}

fn sys_close(fd: i64) (r: i64)
{
    mut r = __syscall(SC_CLOSE, fd)
}

fn sys_exit(code: i64) (r: i64)
{
    mut r = __syscall(SC_EXIT, code)
}

// Zero-filled memory from the kernel.
fn alloc(size: i64) (r: i64)
{
    mut r = __syscall(SC_MMAP, 0, size, 3, T_MAP_FLAGS, 0 - 1, 0)
}

fn str_len(s: i64) (r: i64)
{
    let n: i64 = 0
    mut n = 0
    while __byte_load(s, n) != 0 {
        mut n = n + 1
    }
    mut r = n
}

fn put(fd: i64, s: i64) (r: i64)
{
    mut r = sys_write(fd, s, str_len(s))
    mut r = 0
}

// Write a newline.  (String literals keep a backslash as it is, so "\n"
// in the source would not be one.)
fn put_nl(fd: i64) (r: i64)
{
    let buf: i64 = 0
    mut buf = alloc(8)
    __byte_store(buf, 0, 10)
    mut r = sys_write(fd, buf, 1)
    mut r = 0
}

// Write a decimal number that is not negative.
fn put_num(fd: i64, n: i64) (r: i64)
{
    let buf: i64 = 0
    let i: i64 = 0
    let v: i64 = 0
    mut buf = alloc(32)
    mut i = 31
    mut v = n
    if v == 0 {
        __byte_store(buf, i, 48)
        mut i = i - 1
    }
    while v > 0 {
        __byte_store(buf, i, 48 + (v % 10))
        mut i = i - 1
        mut v = v / 10
    }
    mut r = sys_write(fd, buf + i + 1, 31 - i)
    mut r = 0
}

// Report an error at the current line.  detail_len bytes at detail (an
// offset into the input) are shown after the message when detail_len > 0.
fn fail_at(msg: i64, detail: i64, detail_len: i64) (r: i64)
{
    mut g_errors = g_errors + 1
    mut r = put(2, g_in_path)
    mut r = put(2, ":")
    mut r = put_num(2, g_line)
    mut r = put(2, ": error: ")
    mut r = put(2, msg)
    if detail_len > 0 {
        mut r = put(2, ": ")
        mut r = sys_write(2, g_src + detail, detail_len)
    }
    mut r = put_nl(2)
    mut r = 0
}

fn fail(msg: i64) (r: i64)
{
    mut r = fail_at(msg, 0, 0)
}

// An error about the word scan_word found last.
fn fail_word(msg: i64) (r: i64)
{
    mut r = fail_at(msg, g_ws, g_wl)
}

// === Reading lines and words ===

// Move to the next line.  Returns 0 at the end of the input.  A comment
// starts with ';' outside a string and runs to the end of the line.
fn next_line() (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let inq: i64 = 0
    let end: i64 = 0
    let more: i64 = 0
    if g_pos >= g_src_len {
        mut r = 0
    } else {
        mut g_line = g_line + 1
        mut g_lp = g_pos
        mut i = g_pos
        mut end = 0 - 1
        mut inq = 0
        mut more = 1
        while more == 1 {
            if i >= g_src_len {
                mut more = 0
            } else {
                mut c = __byte_load(g_src, i)
                if c == 10 {
                    mut more = 0
                } else {
                    if end < 0 {
                        if inq == 1 {
                            if c == 92 {
                                mut i = i + 1
                            }
                            if c == 34 {
                                mut inq = 0
                            }
                        } else {
                            if c == 34 {
                                mut inq = 1
                            }
                            if c == 59 {
                                mut end = i
                            }
                        }
                    }
                    mut i = i + 1
                }
            }
        }
        if i > g_src_len {
            mut i = g_src_len
        }
        if end < 0 {
            mut end = i
        }
        mut g_le = end
        mut g_pos = i + 1
        mut r = 1
    }
}

// 1 for a blank: space, tab or carriage return.
fn is_blank(c: i64) (r: i64)
{
    mut r = 0
    if c == 32 { mut r = 1 }
    if c == 9 { mut r = 1 }
    if c == 13 { mut r = 1 }
}

fn skip_blanks() (r: i64)
{
    let more: i64 = 0
    mut more = 1
    while more == 1 {
        if g_lp >= g_le {
            mut more = 0
        } else {
            if is_blank(__byte_load(g_src, g_lp)) == 1 {
                mut g_lp = g_lp + 1
            } else {
                mut more = 0
            }
        }
    }
    mut r = 0
}

// 1 when nothing but blanks is left on the line.
fn at_end() (r: i64)
{
    mut r = skip_blanks()
    if g_lp >= g_le {
        mut r = 1
    } else {
        mut r = 0
    }
}

// Read the next word: a run of bytes up to a blank, ':' or '='.  Sets
// g_ws and g_wl and returns the length (0 when there is no word).
fn scan_word() (r: i64)
{
    let more: i64 = 0
    let c: i64 = 0
    mut r = skip_blanks()
    mut g_ws = g_lp
    mut more = 1
    while more == 1 {
        if g_lp >= g_le {
            mut more = 0
        } else {
            mut c = __byte_load(g_src, g_lp)
            if is_blank(c) == 1 { mut more = 0 }
            if c == 58 { mut more = 0 }
            if c == 61 { mut more = 0 }
            if more == 1 {
                mut g_lp = g_lp + 1
            }
        }
    }
    mut g_wl = g_lp - g_ws
    mut r = g_wl
}

// 1 when the last word equals the NUL-terminated string lit.
fn word_is(lit: i64) (r: i64)
{
    let i: i64 = 0
    let same: i64 = 0
    mut same = 1
    mut i = 0
    while i < g_wl {
        if same == 1 {
            if __byte_load(lit, i) != __byte_load(g_src, g_ws + i) {
                mut same = 0
            }
        }
        mut i = i + 1
    }
    if same == 1 {
        if __byte_load(lit, g_wl) != 0 {
            mut same = 0
        }
    }
    mut r = same
}

// Skip blanks and then the byte c.  Returns 0 if another byte is there.
fn skip_char(c: i64) (r: i64)
{
    mut r = skip_blanks()
    mut r = 0
    if g_lp < g_le {
        if __byte_load(g_src, g_lp) == c {
            mut g_lp = g_lp + 1
            mut r = 1
        }
    }
}

// Read a decimal number, with '-' in front for a negative one.  Sets
// g_num_ok.  The value is built on the negative side so that the most
// negative 64-bit number can be read.
fn scan_int() (r: i64)
{
    let i: i64 = 0
    let c: i64 = 0
    let v: i64 = 0
    let neg: i64 = 0
    let digits: i64 = 0
    mut g_num_ok = 0
    mut v = 0
    mut neg = 0
    mut digits = 0
    mut r = scan_word()
    mut i = 0
    if g_wl > 0 {
        if __byte_load(g_src, g_ws) == 45 {
            mut neg = 1
            mut i = 1
        }
    }
    mut g_num_ok = 1
    while i < g_wl {
        mut c = __byte_load(g_src, g_ws + i)
        if c < 48 { mut g_num_ok = 0 }
        if c > 57 { mut g_num_ok = 0 }
        mut v = v * 10 - (c - 48)
        mut digits = digits + 1
        mut i = i + 1
    }
    if digits == 0 {
        mut g_num_ok = 0
    }
    if g_num_ok == 0 {
        mut r = fail_word("expected a number")
        mut v = 0
    }
    if neg == 0 {
        mut v = 0 - v
    }
    mut r = v
}

// Read a word that starts with '@' and drop the '@'.  Returns the length
// of the name, 0 (after reporting it) when there is none.
fn scan_at_name() (r: i64)
{
    mut r = scan_word()
    if g_wl < 2 {
        mut r = fail_word("expected @name")
        mut g_wl = 0
    } else {
        if __byte_load(g_src, g_ws) != 64 {
            mut r = fail_word("expected @name")
            mut g_wl = 0
        } else {
            mut g_ws = g_ws + 1
            mut g_wl = g_wl - 1
        }
    }
    mut r = g_wl
}

// === Symbols ===

fn sym_hash(kind: i64, scope: i64, ptr: i64, len: i64) (r: i64)
{
    let h: i64 = 0
    let i: i64 = 0
    mut h = 5381 + kind * 7 + scope * 131
    mut i = 0
    while i < len {
        mut h = (h * 33 + __byte_load(g_src, ptr + i)) & 1152921504606846975
        mut i = i + 1
    }
    mut r = h & 524287
}

// 1 when symbol number idx is called by the len bytes at ptr.
fn sym_name_is(idx: i64, ptr: i64, len: i64) (r: i64)
{
    let i: i64 = 0
    let sp: i64 = 0
    mut r = 0
    if __mem_load(g_sym_len + idx * 8) == len {
        mut r = 1
        mut sp = __mem_load(g_sym_ptr + idx * 8)
        mut i = 0
        while i < len {
            if __byte_load(g_src, sp + i) != __byte_load(g_src, ptr + i) {
                mut r = 0
                mut i = len
            }
            mut i = i + 1
        }
    }
}

// Find a symbol.  Returns its index, or -1.
fn sym_find(kind: i64, scope: i64, ptr: i64, len: i64) (r: i64)
{
    let slot: i64 = 0
    let e: i64 = 0
    let found: i64 = 0
    mut found = 0 - 1
    mut slot = sym_hash(kind, scope, ptr, len)
    mut e = __mem_load(g_sym_hash + slot * 8)
    while e != 0 {
        mut e = e - 1
        if __mem_load(g_sym_kind + e * 8) == kind {
            if __mem_load(g_sym_scope + e * 8) == scope {
                if sym_name_is(e, ptr, len) == 1 {
                    mut found = e
                }
            }
        }
        if found >= 0 {
            mut e = 0
        } else {
            mut slot = (slot + 1) & 524287
            mut e = __mem_load(g_sym_hash + slot * 8)
        }
    }
    mut r = found
}

// Add a symbol.  Returns its index, or -1 (after reporting it) when the
// name is taken or the table is full.
fn sym_add(kind: i64, scope: i64, ptr: i64, len: i64) (r: i64)
{
    let slot: i64 = 0
    let idx: i64 = 0
    mut idx = 0 - 1
    if sym_find(kind, scope, ptr, len) >= 0 {
        mut r = fail_at("defined twice", ptr, len)
    } else {
        if g_sym_count >= 262144 {
            mut r = fail("too many names (limit 262144)")
        } else {
            mut idx = g_sym_count
            __mem_store(g_sym_kind + idx * 8, kind)
            __mem_store(g_sym_scope + idx * 8, scope)
            __mem_store(g_sym_ptr + idx * 8, ptr)
            __mem_store(g_sym_len + idx * 8, len)
            __mem_store(g_sym_val + idx * 8, 0)
            mut g_sym_count = g_sym_count + 1
            mut slot = sym_hash(kind, scope, ptr, len)
            while __mem_load(g_sym_hash + slot * 8) != 0 {
                mut slot = (slot + 1) & 524287
            }
            __mem_store(g_sym_hash + slot * 8, idx + 1)
        }
    }
    mut r = idx
}

// === Instructions ===

// The opcode of the instruction named by the last word, or -1.  push_fn
// has no opcode of its own (it becomes CONST_I64) and is returned as 300.
fn mnemonic_op() (r: i64)
{
    mut r = 0 - 1
    if word_is("push_local") == 1 { mut r = 64 }
    if word_is("pop_local") == 1 { mut r = 65 }
    if word_is("push_i64") == 1 { mut r = 1 }
    if word_is("push_global") == 1 { mut r = 66 }
    if word_is("pop_global") == 1 { mut r = 67 }
    if word_is("call") == 1 { mut r = 96 }
    if r < 0 {
        if word_is("push_str") == 1 { mut r = 3 }
        if word_is("push_null") == 1 { mut r = 4 }
        if word_is("push_fn") == 1 { mut r = 300 }
        if word_is("pop") == 1 { mut r = 68 }
        if word_is("br") == 1 { mut r = 80 }
        if word_is("br_if") == 1 { mut r = 81 }
        if word_is("br_ifz") == 1 { mut r = 82 }
        if word_is("ret") == 1 { mut r = 84 }
        if word_is("call_builtin") == 1 { mut r = 97 }
        if word_is("call_ptr") == 1 { mut r = 98 }
    }
    if r < 0 {
        if word_is("i64.add") == 1 { mut r = 16 }
        if word_is("i64.sub") == 1 { mut r = 17 }
        if word_is("i64.mul") == 1 { mut r = 18 }
        if word_is("i64.div") == 1 { mut r = 19 }
        if word_is("i64.rem") == 1 { mut r = 20 }
        if word_is("i64.neg") == 1 { mut r = 25 }
        if word_is("i64.eq") == 1 { mut r = 32 }
        if word_is("i64.ne") == 1 { mut r = 33 }
        if word_is("i64.lt") == 1 { mut r = 34 }
        if word_is("i64.le") == 1 { mut r = 35 }
        if word_is("i64.gt") == 1 { mut r = 36 }
        if word_is("i64.ge") == 1 { mut r = 37 }
        if word_is("i64.and") == 1 { mut r = 48 }
        if word_is("i64.or") == 1 { mut r = 49 }
        if word_is("i64.xor") == 1 { mut r = 50 }
        if word_is("i64.eqz") == 1 { mut r = 51 }
        if word_is("i64.shl") == 1 { mut r = 52 }
        if word_is("i64.shr") == 1 { mut r = 53 }
    }
    if r < 0 {
        if word_is("yield") == 1 { mut r = 144 }
        if word_is("coro_ret") == 1 { mut r = 145 }
        if word_is("halt") == 1 { mut r = 255 }
    }
}

// The number of bytes an instruction takes in the bytecode.
fn ins_size(op: i64) (r: i64)
{
    mut r = 1
    if op == 1 { mut r = 9 }
    if op == 300 { mut r = 9 }
    if op == 3 { mut r = 5 }
    if op >= 64 {
        if op <= 67 { mut r = 3 }
    }
    if op >= 80 {
        if op <= 82 { mut r = 5 }
    }
    if op == 96 { mut r = 6 }
    if op == 97 { mut r = 3 }
    if op == 98 { mut r = 2 }
}

// The number of the builtin named by the last word, or -1.
fn builtin_id() (r: i64)
{
    mut r = 0 - 1
    if word_is("println_i64") == 1 { mut r = 1 }
    if word_is("print_i64") == 1 { mut r = 2 }
    if word_is("unknown") == 1 { mut r = 3 }
    if word_is("println_str") == 1 { mut r = 4 }
    if word_is("print_str") == 1 { mut r = 5 }
    if word_is("fadd") == 1 { mut r = 6 }
    if word_is("fsub") == 1 { mut r = 7 }
    if word_is("fmul") == 1 { mut r = 8 }
    if word_is("fdiv") == 1 { mut r = 9 }
    if word_is("f2i") == 1 { mut r = 10 }
    if word_is("i2f") == 1 { mut r = 11 }
    if word_is("fprint") == 1 { mut r = 12 }
    if word_is("make_f64") == 1 { mut r = 13 }
    if word_is("coro_create") == 1 { mut r = 14 }
    if word_is("coro_resume") == 1 { mut r = 15 }
    if word_is("coro_done") == 1 { mut r = 16 }
    if word_is("chan_create") == 1 { mut r = 17 }
    if word_is("chan_send") == 1 { mut r = 18 }
    if word_is("chan_recv") == 1 { mut r = 19 }
    if word_is("sched_create") == 1 { mut r = 20 }
    if word_is("sched_spawn") == 1 { mut r = 21 }
    if word_is("sched_run") == 1 { mut r = 22 }
    if word_is("chan_send_b") == 1 { mut r = 23 }
    if word_is("chan_recv_b") == 1 { mut r = 24 }
    if word_is("str_fmt_int") == 1 { mut r = 25 }
    if word_is("str_cat") == 1 { mut r = 26 }
    if word_is("str_cmp") == 1 { mut r = 27 }
    if word_is("str_len") == 1 { mut r = 28 }
    if word_is("str_eq") == 1 { mut r = 29 }
    if word_is("str_at") == 1 { mut r = 30 }
}

// === Writing bytecode ===

fn code8(v: i64) (r: i64)
{
    __byte_store(g_code, g_code_pos, v & 255)
    mut g_code_pos = g_code_pos + 1
    mut r = 0
}

fn code16(v: i64) (r: i64)
{
    mut r = code8(v)
    mut r = code8(v >> 8)
}

fn code32(v: i64) (r: i64)
{
    mut r = code16(v)
    mut r = code16(v >> 16)
}

fn code64(v: i64) (r: i64)
{
    mut r = code32(v)
    mut r = code32(v >> 32)
}

// The value of one hexadecimal digit, or -1.
fn hex_value(c: i64) (r: i64)
{
    mut r = 0 - 1
    if c >= 48 {
        if c <= 57 { mut r = c - 48 }
    }
    if c >= 97 {
        if c <= 102 { mut r = c - 87 }
    }
    if c >= 65 {
        if c <= 70 { mut r = c - 55 }
    }
}

// Read a quoted string and append its bytes and a terminating zero to the
// string table.  Returns the offset of the string in the table.
fn scan_string() (r: i64)
{
    let start: i64 = 0
    let c: i64 = 0
    let open: i64 = 0
    let hi: i64 = 0
    let lo: i64 = 0
    mut start = g_strs_pos
    if skip_char(34) == 0 {
        mut r = fail("expected a string in double quotes")
    } else {
        mut open = 1
        while open == 1 {
            if g_lp >= g_le {
                mut r = fail("string without closing quote")
                mut open = 0
            } else {
                mut c = __byte_load(g_src, g_lp)
                mut g_lp = g_lp + 1
                if c == 34 {
                    mut open = 0
                } else {
                    if c == 92 {
                        mut c = __byte_load(g_src, g_lp)
                        mut g_lp = g_lp + 1
                        if c == 110 { mut c = 10 } else {
                        if c == 116 { mut c = 9 } else {
                        if c == 114 { mut c = 13 } else {
                        if c == 120 {
                            mut hi = hex_value(__byte_load(g_src, g_lp))
                            mut lo = hex_value(__byte_load(g_src, g_lp + 1))
                            mut g_lp = g_lp + 2
                            if hi < 0 { mut lo = 0 - 1 }
                            if lo < 0 {
                                mut r = fail("bad hexadecimal escape in string")
                                mut c = 63
                            } else {
                                mut c = hi * 16 + lo
                            }
                        }
                        }
                        }
                        }
                    }
                    __byte_store(g_strs, g_strs_pos, c)
                    mut g_strs_pos = g_strs_pos + 1
                }
            }
        }
        __byte_store(g_strs, g_strs_pos, 0)
        mut g_strs_pos = g_strs_pos + 1
    }
    mut r = start
}

// The slot of the local named by the last word, or -1.
fn local_find() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let same: i64 = 0
    let lp: i64 = 0
    mut r = 0 - 1
    mut i = g_loc_base
    while i < g_loc_n {
        if __mem_load(g_loc_len + i * 8) == g_wl {
            mut lp = __mem_load(g_loc_ptr + i * 8)
            mut same = 1
            mut j = 0
            while j < g_wl {
                if __byte_load(g_src, lp + j) != __byte_load(g_src, g_ws + j) {
                    mut same = 0
                    mut j = g_wl
                }
                mut j = j + 1
            }
            if same == 1 {
                mut r = i - g_loc_base
                mut i = g_loc_n
            }
        }
        mut i = i + 1
    }
}

// "param NAME: TYPE", "ret NAME: TYPE", "local NAME: TYPE": the name gets
// the next slot of the function.  The type is read and not used: every
// slot holds 64 bits.
fn do_slot_decl() (r: i64)
{
    if g_depth == 0 {
        mut r = fail("declaration outside a function")
    }
    if scan_word() == 0 {
        mut r = fail("expected a name")
    } else {
        if g_emit == 1 {
            if local_find() >= 0 {
                mut r = fail_word("declared twice in this function")
            } else {
                if g_loc_n >= 65536 {
                    mut r = fail("too many locals")
                } else {
                    __mem_store(g_loc_ptr + g_loc_n * 8, g_ws)
                    __mem_store(g_loc_len + g_loc_n * 8, g_wl)
                    mut g_loc_n = g_loc_n + 1
                }
            }
        }
        if skip_char(58) == 0 {
            mut r = fail("expected ':' and a type after the name")
        } else {
            if scan_word() == 0 {
                mut r = fail("expected a type")
            }
        }
    }
    mut r = 0
}

// The operand of a branch: a label of the current function.
fn label_operand() (r: i64)
{
    let idx: i64 = 0
    mut r = 0
    if scan_word() == 0 {
        mut r = fail("expected a label")
    } else {
        mut idx = sym_find(3, g_scope, g_ws, g_wl)
        if idx < 0 {
            mut r = fail_word("unknown label")
            mut r = 0
        } else {
            mut r = g_code_base + __mem_load(g_sym_val + idx * 8)
        }
    }
}

// The operand "@NAME" of call and push_fn: the code offset of a function.
fn function_operand() (r: i64)
{
    let idx: i64 = 0
    mut r = 0
    if scan_at_name() > 0 {
        mut idx = sym_find(2, 0, g_ws, g_wl)
        if idx < 0 {
            mut r = fail_word("unknown function")
            mut r = 0
        } else {
            mut r = g_code_base + __mem_load(g_sym_val + idx * 8)
        }
    }
}

// A small count: the number of arguments of a call.
fn count_operand() (r: i64)
{
    let n: i64 = 0
    mut n = scan_int()
    if n < 0 {
        mut r = fail("the argument count must be 0 to 255")
        mut n = 0
    }
    if n > 255 {
        mut r = fail("the argument count must be 0 to 255")
        mut n = 0
    }
    mut r = n
}

// Write one instruction (pass 2).  The name has been read; op is its
// opcode.
fn emit_ins(op: i64) (r: i64)
{
    let v: i64 = 0
    if op == 1 {
        mut v = scan_int()
        mut r = code8(1)
        mut r = code64(v)
    } else {
    if op == 3 {
        mut v = scan_string()
        mut r = code8(3)
        mut r = code32(v)
    } else {
    if op == 300 {
        mut v = function_operand()
        mut r = code8(1)
        mut r = code64(v)
    } else {
    if op == 96 {
        mut v = function_operand()
        mut r = code8(96)
        mut r = code32(v)
        mut r = code8(count_operand())
    } else {
    if op == 97 {
        mut r = scan_word()
        mut v = builtin_id()
        if v < 0 {
            // not a name: a number is accepted for builtins without one
            mut g_lp = g_ws
            mut v = scan_int()
        }
        mut r = code8(97)
        mut r = code8(v)
        mut r = code8(count_operand())
    } else {
    if op == 98 {
        mut r = code8(98)
        mut r = code8(count_operand())
    } else {
        mut r = emit_ins_rest(op)
    }
    }
    }
    }
    }
    }
    mut r = 0
}

// The instructions emit_ins does not handle itself: slots, branches and
// the ones without an operand.
fn emit_ins_rest(op: i64) (r: i64)
{
    let v: i64 = 0
    let idx: i64 = 0
    let done: i64 = 0
    mut done = 0
    if op >= 64 {
        if op <= 65 {
            mut done = 1
            mut v = 0
            if scan_word() == 0 {
                mut r = fail("expected the name of a local")
            } else {
                mut v = local_find()
                if v < 0 {
                    mut r = fail_word("unknown local")
                    mut v = 0
                }
            }
            mut r = code8(op)
            mut r = code16(v)
        }
    }
    if op >= 66 {
        if op <= 67 {
            mut done = 1
            mut v = 0
            if scan_at_name() > 0 {
                mut idx = sym_find(1, 0, g_ws, g_wl)
                if idx < 0 {
                    mut r = fail_word("unknown global")
                } else {
                    mut v = __mem_load(g_sym_val + idx * 8)
                }
            }
            mut r = code8(op)
            mut r = code16(v)
        }
    }
    if op >= 80 {
        if op <= 82 {
            mut done = 1
            mut v = label_operand()
            mut r = code8(op)
            mut r = code32(v)
        }
    }
    if done == 0 {
        mut r = code8(op)
    }
    mut r = 0
}

// === The two passes ===

// ".global @NAME: i64 = VALUE"
fn do_global() (r: i64)
{
    let idx: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    let v: i64 = 0
    if scan_at_name() > 0 {
        mut np = g_ws
        mut nl = g_wl
        if skip_char(58) == 0 {
            mut r = fail("expected ':' and a type after the name")
        } else {
            mut r = scan_word()
        }
        mut v = 0
        if skip_char(61) == 1 {
            mut v = scan_int()
        }
        if g_emit == 0 {
            mut idx = sym_add(1, 0, np, nl)
            if idx >= 0 {
                if g_glob_n >= 65536 {
                    mut r = fail("too many globals (limit 65536)")
                } else {
                    __mem_store(g_sym_val + idx * 8, g_glob_n)
                    __mem_store(g_glob_val + g_glob_n * 8, v)
                    mut g_glob_n = g_glob_n + 1
                }
            }
        }
    }
    mut r = 0
}

// ".func @NAME"
fn do_func(off: i64) (r: i64)
{
    let idx: i64 = 0
    if scan_at_name() > 0 {
        if g_emit == 0 {
            mut idx = sym_add(2, 0, g_ws, g_wl)
            if idx >= 0 {
                __mem_store(g_sym_val + idx * 8, off)
                if g_depth == 0 {
                    __mem_store(g_ftop + g_ftop_n * 8, idx)
                    mut g_ftop_n = g_ftop_n + 1
                } else {
                    __mem_store(g_fnest + g_fnest_n * 8, idx)
                    mut g_fnest_n = g_fnest_n + 1
                }
            }
        }
    }
    if g_depth >= 60 {
        mut r = fail("functions nested too deeply")
    } else {
        __mem_store(g_scope_stack + g_depth * 8, g_scope)
        __mem_store(g_loc_stack + g_depth * 8, g_loc_base)
        mut g_depth = g_depth + 1
        mut g_scope_next = g_scope_next + 1
        mut g_scope = g_scope_next
        mut g_loc_base = g_loc_n
    }
    mut r = 0
}

// ".endfunc"
fn do_endfunc() (r: i64)
{
    if g_depth == 0 {
        mut r = fail(".endfunc without .func")
    } else {
        mut g_depth = g_depth - 1
        mut g_loc_n = g_loc_base
        mut g_scope = __mem_load(g_scope_stack + g_depth * 8)
        mut g_loc_base = __mem_load(g_loc_stack + g_depth * 8)
    }
    mut r = 0
}

// Handle the current line, whose first word has been read.  off is the
// code offset the line stands at, counted from the first function.
// Returns the number of code bytes the line takes.
fn do_line(off: i64) (r: i64)
{
    let op: i64 = 0
    let size: i64 = 0
    let idx: i64 = 0
    let is_label: i64 = 0
    let decl: i64 = 0
    mut size = 0
    mut is_label = 0
    if g_lp < g_le {
        if __byte_load(g_src, g_lp) == 58 {
            mut is_label = 1
        }
    }
    if __byte_load(g_src, g_ws) == 46 {
        if word_is(".global") == 1 {
            mut r = do_global()
        } else {
        if word_is(".func") == 1 {
            mut r = do_func(off)
        } else {
        if word_is(".endfunc") == 1 {
            mut r = do_endfunc()
        } else {
            mut r = fail_word("unknown directive")
            mut g_lp = g_le
        }
        }
        }
    } else {
    if is_label == 1 {
        mut g_lp = g_lp + 1
        if g_emit == 0 {
            mut idx = sym_add(3, g_scope, g_ws, g_wl)
            if idx >= 0 {
                __mem_store(g_sym_val + idx * 8, off)
            }
        }
    } else {
        mut decl = 0
        if word_is("param") == 1 { mut decl = 1 }
        if word_is("ret") == 1 {
            // "ret" alone is the instruction, "ret NAME: TYPE" a declaration
            if at_end() == 0 { mut decl = 1 }
        }
        if word_is("local") == 1 { mut decl = 1 }
        if decl == 1 {
            mut r = do_slot_decl()
        } else {
            mut op = mnemonic_op()
            if op < 0 {
                mut r = fail_word("unknown instruction")
                mut g_lp = g_le
            } else {
                mut size = ins_size(op)
                if g_emit == 1 {
                    mut r = emit_ins(op)
                } else {
                    mut g_lp = g_le
                }
            }
        }
    }
    }
    if g_errors == 0 {
        if at_end() == 0 {
            mut r = fail_at("unexpected text", g_lp, g_le - g_lp)
        }
    }
    mut r = size
}

// Read the whole text once: pass 1 (g_emit 0) collects the names, pass 2
// (g_emit 1) writes the code.  Returns the size of the functions' code.
fn run_pass() (r: i64)
{
    let off: i64 = 0
    mut g_pos = 0
    mut g_line = 0
    mut g_depth = 0
    mut g_scope = 0
    mut g_scope_next = 0
    mut g_loc_n = 0
    mut g_loc_base = 0
    mut off = 0
    while next_line() == 1 {
        if scan_word() > 0 {
            mut off = off + do_line(off)
        } else {
            if at_end() == 0 {
                mut r = fail_at("unexpected text", g_lp, g_le - g_lp)
            }
        }
    }
    if g_depth != 0 {
        mut r = fail(".func without .endfunc")
    }
    mut r = off
}

// The code in front of the functions: one store for every global that
// starts with a value other than 0, then the branch to main.
fn emit_start() (r: i64)
{
    let i: i64 = 0
    let v: i64 = 0
    let idx: i64 = 0
    mut i = 0
    while i < g_glob_n {
        mut v = __mem_load(g_glob_val + i * 8)
        if v != 0 {
            mut r = code8(1)
            mut r = code64(v)
            mut r = code8(67)
            mut r = code16(i)
        }
        mut i = i + 1
    }
    mut r = code8(80)
    mut idx = main_symbol()
    mut r = code32(g_code_base + __mem_load(g_sym_val + idx * 8))
    mut r = 0
}

// The symbol of the function called main, or -1.  The name is looked for
// in the table by its bytes, since it does not come from the input here.
fn main_symbol() (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    mut r = 0 - 1
    mut i = 0
    while i < g_sym_count {
        if __mem_load(g_sym_kind + i * 8) == 2 {
            if __mem_load(g_sym_len + i * 8) == 4 {
                mut p = __mem_load(g_sym_ptr + i * 8)
                if __byte_load(g_src, p) == 109 {
                    if __byte_load(g_src, p + 1) == 97 {
                        if __byte_load(g_src, p + 2) == 105 {
                            if __byte_load(g_src, p + 3) == 110 {
                                mut r = i
                                mut i = g_sym_count
                            }
                        }
                    }
                }
            }
        }
        mut i = i + 1
    }
}

// === Files ===

// Read the whole input file into g_src.  Returns 0, or 1 on failure.
fn load_input(path: i64) (r: i64)
{
    let fd: i64 = 0
    let cap: i64 = 0
    let n: i64 = 0
    let nbuf: i64 = 0
    let i: i64 = 0
    let more: i64 = 0
    mut r = 0
    mut fd = sys_open(path, 0, 0)
    // A failed open returns a negative number on Linux and a small
    // positive error number on macOS, where 0 to 2 are the standard
    // streams.  A descriptor that cannot be read is caught below.
    if fd < 3 {
        mut r = 1
    } else {
        mut cap = 1048576
        mut g_src = alloc(cap)
        mut g_src_len = 0
        if sys_read(fd, g_src, 0) != 0 {
            mut r = 1
        } else {
            mut more = 1
            while more == 1 {
                if g_src_len + 65536 > cap {
                    mut cap = cap * 2
                    mut nbuf = alloc(cap)
                    mut i = 0
                    while i < g_src_len {
                        __byte_store(nbuf, i, __byte_load(g_src, i))
                        mut i = i + 1
                    }
                    mut g_src = nbuf
                }
                mut n = sys_read(fd, g_src + g_src_len, 65536)
                if n <= 0 {
                    mut more = 0
                } else {
                    mut g_src_len = g_src_len + n
                }
            }
        }
        mut n = sys_close(fd)
    }
}

fn out8(buf: i64, pos: i64, v: i64) (r: i64)
{
    __byte_store(buf, pos, v & 255)
    mut r = pos + 1
}

fn out32(buf: i64, pos: i64, v: i64) (r: i64)
{
    let p: i64 = 0
    mut p = out8(buf, pos, v)
    mut p = out8(buf, p, v >> 8)
    mut p = out8(buf, p, v >> 16)
    mut p = out8(buf, p, v >> 24)
    mut r = p
}

// Append the function table entry of symbol idx: the length of the name
// in one byte, the name, and the code offset in four bytes.
fn out_function(buf: i64, pos: i64, idx: i64) (r: i64)
{
    let p: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    let i: i64 = 0
    mut np = __mem_load(g_sym_ptr + idx * 8)
    mut nl = __mem_load(g_sym_len + idx * 8)
    mut p = out8(buf, pos, nl)
    mut i = 0
    while i < nl {
        mut p = out8(buf, p, __byte_load(g_src, np + i))
        mut i = i + 1
    }
    mut p = out32(buf, p, g_code_base + __mem_load(g_sym_val + idx * 8))
    mut r = p
}

// Write the .dfvm file: a 32-byte header (the magic "DFVM", then the
// offsets of the code, the string table and the function table, each in
// 8 bytes), the code, the strings and the function table.  Returns 0, or
// 1 on failure.
fn write_bytecode(path: i64) (r: i64)
{
    let buf: i64 = 0
    let p: i64 = 0
    let i: i64 = 0
    let fd: i64 = 0
    let n: i64 = 0
    let flags: i64 = 0
    mut buf = alloc(32 + g_code_size + g_strs_pos + (g_ftop_n + g_fnest_n) * 261 + 16)
    __mem_store(buf, 0x4d564644)
    __mem_store(buf + 8, 32)
    __mem_store(buf + 16, 32 + g_code_size)
    __mem_store(buf + 24, 32 + g_code_size + g_strs_pos)
    mut p = 32
    mut i = 0
    while i < g_code_size {
        __byte_store(buf, p, __byte_load(g_code, i))
        mut p = p + 1
        mut i = i + 1
    }
    mut i = 0
    while i < g_strs_pos {
        __byte_store(buf, p, __byte_load(g_strs, i))
        mut p = p + 1
        mut i = i + 1
    }
    mut i = 0
    while i < g_ftop_n {
        mut p = out_function(buf, p, __mem_load(g_ftop + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_fnest_n {
        mut p = out_function(buf, p, __mem_load(g_fnest + i * 8))
        mut i = i + 1
    }
    // O_WRONLY|O_CREAT|O_TRUNC is 0x601 on macOS and 0x241 on Linux
    mut flags = 1537
    if g_target_os == 1 {
        mut flags = 577
    }
    mut fd = sys_open(path, flags, 420)
    mut n = 0 - 1
    if fd >= 3 {
        mut n = sys_write(fd, buf, p)
        mut i = sys_close(fd)
    }
    if n == p {
        mut r = 0
    } else {
        mut r = put(2, "dfvm-as: cannot write ")
        mut r = put(2, path)
        mut r = put_nl(2)
        mut r = 1
    }
}

fn usage() (r: i64)
{
    mut r = put(2, "usage: dfvm-as INPUT OUTPUT --bytecode")
    mut r = put_nl(2)
    mut r = put(2, "  INPUT   DFVM assembly text")
    mut r = put_nl(2)
    mut r = put(2, "  OUTPUT  DFVM bytecode (.dfvm)")
    mut r = put_nl(2)
    mut r = 2
}

fn assemble(in_path: i64, out_path: i64) (r: i64)
{
    let size: i64 = 0
    let i: i64 = 0
    let nz: i64 = 0
    mut g_in_path = in_path
    if load_input(in_path) != 0 {
        mut r = put(2, "dfvm-as: cannot read ")
        mut r = put(2, in_path)
        mut r = put_nl(2)
        mut r = 1
    } else {
        mut g_sym_kind = alloc(2097152)
        mut g_sym_scope = alloc(2097152)
        mut g_sym_ptr = alloc(2097152)
        mut g_sym_len = alloc(2097152)
        mut g_sym_val = alloc(2097152)
        mut g_sym_hash = alloc(4194304)
        mut g_ftop = alloc(2097152)
        mut g_fnest = alloc(2097152)
        mut g_glob_val = alloc(524288)
        mut g_scope_stack = alloc(1024)
        mut g_loc_stack = alloc(1024)
        mut g_loc_ptr = alloc(524288)
        mut g_loc_len = alloc(524288)
        mut g_emit = 0
        mut size = run_pass()
        if g_errors == 0 {
            // Bytecode starts with a branch to main, so there must be one.
            if main_symbol() < 0 {
                mut r = put(2, in_path)
                mut r = put(2, ": error: no function named main")
                mut r = put_nl(2)
                mut g_errors = 1
            }
        }
        if g_errors == 0 {
            mut nz = 0
            mut i = 0
            while i < g_glob_n {
                if __mem_load(g_glob_val + i * 8) != 0 {
                    mut nz = nz + 1
                }
                mut i = i + 1
            }
            mut g_code_base = nz * 12 + 5
            mut g_code_size = g_code_base + size
            mut g_code = alloc(g_code_size + 16)
            mut g_code_pos = 0
            mut g_strs = alloc(g_src_len + 16)
            mut g_strs_pos = 0
            mut r = emit_start()
            mut g_emit = 1
            mut size = run_pass()
        }
        if g_errors == 0 {
            if g_code_pos != g_code_size {
                mut r = put(2, "dfvm-as: internal error: the two passes disagree on the code size")
                mut r = put_nl(2)
                mut g_errors = 1
            }
        }
        if g_errors == 0 {
            mut r = write_bytecode(out_path)
        } else {
            mut r = 1
        }
    }
}

fn main(argc: i32, argv: i64) (r: i32)
{
    let i: i64 = 0
    let arg: i64 = 0
    let in_path: i64 = 0
    let out_path: i64 = 0
    let fmt: i64 = 0
    let bad: i64 = 0
    mut in_path = 0
    mut out_path = 0
    mut fmt = 0
    mut bad = 0
    mut i = 1
    while i < 64 {
        mut arg = __mem_load(argv + i * 8)
        if arg == 0 {
            mut i = 64
        } else {
            if __byte_load(arg, 0) == 45 {
                if __byte_load(arg, 2) == 98 {
                    mut fmt = 1
                } else {
                    mut bad = 1
                }
            } else {
                if in_path == 0 {
                    mut in_path = arg
                } else {
                    if out_path == 0 {
                        mut out_path = arg
                    } else {
                        mut bad = 1
                    }
                }
            }
        }
        mut i = i + 1
    }
    if out_path == 0 { mut bad = 1 }
    if fmt == 0 { mut bad = 1 }
    if bad == 1 {
        mut r = usage()
    } else {
        mut r = assemble(in_path, out_path)
    }
}
