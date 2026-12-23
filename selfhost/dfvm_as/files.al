// DFVM assembler (selfhost/dfvm_as.al): the files it writes: bytecode, object files, executables.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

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
    mut fd = __os_open(path, 0)
    // A failed open returns a negative number, or a small positive error
    // number in a program that the C bootstrap built; 0 to 2 are the
    // standard streams.  A descriptor that cannot be read is caught below.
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

// Write n bytes at buf to the file path.  Returns 0, or 1 (after saying
// so) on failure.
fn write_file(path: i64, buf: i64, n: i64) (r: i64)
{
    let fd: i64 = 0
    let wrote: i64 = 0
    let c: i64 = 0
    mut fd = __os_create(path, 420)
    mut wrote = 0 - 1
    if fd >= 3 {
        mut wrote = sys_write(fd, buf, n)
        mut c = sys_close(fd)
    }
    if wrote == n {
        mut r = 0
    } else {
        mut r = put(2, "dfvm-as: cannot write ")
        mut r = put(2, path)
        mut r = put_nl(2)
        mut r = 1
    }
}

// The output file is built in g_out.  Memory from alloc is zero, so
// padding only moves the position.
fn o8(v: i64) (r: i64)
{
    __byte_store(g_out, g_out_pos, v & 255)
    mut g_out_pos = g_out_pos + 1
    mut r = 0
}

fn o16(v: i64) (r: i64)
{
    mut r = o8(v)
    mut r = o8(v >> 8)
}

fn o32(v: i64) (r: i64)
{
    mut r = o16(v)
    mut r = o16(v >> 16)
}

fn o64(v: i64) (r: i64)
{
    mut r = o32(v)
    mut r = o32(v >> 32)
}

fn o_align(a: i64) (r: i64)
{
    while (g_out_pos % a) != 0 {
        mut g_out_pos = g_out_pos + 1
    }
    mut r = 0
}

fn o_copy(src: string, n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < n {
        __byte_store(g_out, g_out_pos + i, __byte_load(src, i))
        mut i = i + 1
    }
    mut g_out_pos = g_out_pos + n
    mut r = 0
}

// The string lit and the zero that ends it.
fn o_strz(lit: string) (r: i64)
{
    mut r = o_copy(lit, str_len(lit) + 1)
}

// The string lit in a field of 16 bytes (Mach-O segment and section names).
fn o_name16(lit: string) (r: i64)
{
    let n: i64 = 0
    mut n = str_len(lit)
    mut r = o_copy(lit, n)
    mut g_out_pos = g_out_pos + (16 - n)
    mut r = 0
}

// === Bytecode file ===

// Append the function table entry of symbol idx: the length of the name
// in one byte, the name, and the code offset in four bytes.
fn out_function(idx: i64) (r: i64)
{
    let nl: i64 = 0
    mut nl = __mem_load(g_sym_len + idx * 8)
    mut r = o8(nl)
    mut r = o_copy(g_src + __mem_load(g_sym_ptr + idx * 8), nl)
    mut r = o32(__mem_load(g_sym_val + idx * 8))
}

// Write the .dfvm file: a 32-byte header (the magic "DFVM", then the
// offsets of the code, the string table and the function table, each in
// 8 bytes), the code, the strings and the function table.  Returns 0, or
// 1 on failure.
fn write_bytecode(path: i64) (r: i64)
{
    let i: i64 = 0
    mut g_out = alloc(32 + g_code_size + g_strs_pos + (g_ftop_n + g_fnest_n) * 261 + 16)
    mut g_out_pos = 0
    mut r = o64(0x4d564644)
    mut r = o64(32)
    mut r = o64(32 + g_code_size)
    mut r = o64(32 + g_code_size + g_strs_pos)
    mut r = o_copy(g_code, g_code_size)
    mut r = o_copy(g_strs, g_strs_pos)
    mut i = 0
    while i < g_ftop_n {
        mut r = out_function(__mem_load(g_ftop + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_fnest_n {
        mut r = out_function(__mem_load(g_fnest + i * 8))
        mut i = i + 1
    }
    mut r = write_file(path, g_out, g_out_pos)
}

// === Object files ===
//
// An object file has the code in a text section and, in a data section,
// the globals (8 bytes each, holding their first values) followed by the
// strings.  Its symbols are the functions of the top level, under the
// name "dfvm.NAME" ("_dfvm.NAME" in Mach-O, where every name starts with
// an underscore), the entry point when there is a function main ("_main"
// in Mach-O, "_start" in ELF), and the functions that are called and not
// defined here, which the linker finds in other object files.

// Append a name to the symbol names: the string prefix, then len bytes
// of the input at ptr, then a zero.  Returns the offset of the name.
fn snm_add(prefix: string, ptr: i64, len: i64) (r: i64)
{
    let start: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut start = g_snm_pos
    mut n = str_len(prefix)
    mut i = 0
    while i < n {
        __byte_store(g_snm, g_snm_pos, __byte_load(prefix, i))
        mut g_snm_pos = g_snm_pos + 1
        mut i = i + 1
    }
    mut i = 0
    while i < len {
        __byte_store(g_snm, g_snm_pos, __byte_load(g_src, ptr + i))
        mut g_snm_pos = g_snm_pos + 1
        mut i = i + 1
    }
    __byte_store(g_snm, g_snm_pos, 0)
    mut g_snm_pos = g_snm_pos + 1
    mut r = start
}

// Append a symbol.  kind: 1 = the start of the data, 2 = a function
// defined here (val = code offset), 3 = a function from another file
// (val = external number).
fn osym_add(name: i64, kind: i64, val: i64) (r: i64)
{
    __mem_store(g_osym_name + g_osym_n * 8, name)
    __mem_store(g_osym_kind + g_osym_n * 8, kind)
    __mem_store(g_osym_val + g_osym_n * 8, val)
    mut g_osym_n = g_osym_n + 1
    mut r = 0
}

// 1 when the name of symbol a comes after the name of symbol b.
fn osym_after(a: i64, b: i64) (r: i64)
{
    let pa: i64 = 0
    let pb: i64 = 0
    let ca: i64 = 0
    let cb: i64 = 0
    let more: i64 = 0
    mut pa = g_snm + __mem_load(g_osym_name + a * 8)
    mut pb = g_snm + __mem_load(g_osym_name + b * 8)
    mut r = 0
    mut more = 1
    while more == 1 {
        mut ca = __byte_load(pa, 0)
        mut cb = __byte_load(pb, 0)
        if ca != cb {
            if ca > cb {
                mut r = 1
            }
            mut more = 0
        } else if ca == 0 {
            mut more = 0
        }
        mut pa = pa + 1
        mut pb = pb + 1
    }
}

fn osym_swap_in(table: i64, a: i64, b: i64) (r: i64)
{
    let t: i64 = 0
    mut t = __mem_load(table + a * 8)
    __mem_store(table + a * 8, __mem_load(table + b * 8))
    __mem_store(table + b * 8, t)
    mut r = 0
}

// Sort the symbols lo to hi - 1 by name.  Mach-O lists each group of
// its symbols in that order.  An insertion sort is enough for the few
// thousand functions of a large program.
fn osym_sort(lo: i64, hi: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let more: i64 = 0
    mut i = lo + 1
    while i < hi {
        mut j = i
        mut more = 1
        while more == 1 {
            if j <= lo {
                mut more = 0
            } else if osym_after(j - 1, j) == 1 {
                mut r = osym_swap_in(g_osym_name, j - 1, j)
                mut r = osym_swap_in(g_osym_kind, j - 1, j)
                mut r = osym_swap_in(g_osym_val, j - 1, j)
                mut j = j - 1
            } else {
                mut more = 0
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// Build the symbol table: the data symbol (Mach-O; ELF uses the symbol of
// the section), the functions defined here, the functions from other
// files.  g_ext_final then maps an external number to its symbol.
fn build_symbols() (r: i64)
{
    let i: i64 = 0
    let idx: i64 = 0
    let pre: string = 0
    let name: i64 = 0
    let n: i64 = 0
    mut n = g_ftop_n + g_ext_n + g_wx_n + g_cx_n + 8
    mut g_snm = alloc(g_src_len + n * 16 + g_cx_n * 64)
    mut g_osym_name = alloc(n * 8)
    mut g_osym_kind = alloc(n * 8)
    mut g_osym_val = alloc(n * 8)
    mut g_ext_final = alloc(n * 8)
    mut g_snm_pos = 1
    mut g_osym_n = 0
    mut pre = "dfvm."
    if g_os == OS_MACOS {
        mut pre = "_dfvm."
        mut name = snm_add("_dfvm$data", 0, 0)
        mut r = osym_add(name, 1, 0)
    }
    mut g_osym_def = g_osym_n
    mut i = 0
    while i < g_ftop_n {
        mut idx = __mem_load(g_ftop + i * 8)
        mut name = snm_add(pre, __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
        mut r = osym_add(name, 2, __mem_load(g_sym_val + idx * 8))
        mut i = i + 1
    }
    if g_entry_off >= 0 {
        if g_os == OS_MACOS {
            // for iOS _alang_main, so that an app, whose main is Swift's,
            // can hold the program and call it
            if g_plat == PLAT_MACOS {
                mut name = snm_add("_main", 0, 0)
            } else {
                mut name = snm_add("_alang_main", 0, 0)
            }
        } else {
            mut name = snm_add("_start", 0, 0)
        }
        mut r = osym_add(name, 2, g_entry_off)
    }
    if g_libc == 1 {
        // the functions of C of the .export lines
        mut i = 0
        while i < g_wx_n {
            mut idx = __mem_load(g_wx_sym + i * 8)
            mut name = snm_add("_", __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
            mut r = osym_add(name, 2, __mem_load(g_wx_off + i * 8))
            mut i = i + 1
        }
    }
    mut g_osym_undef = g_osym_n
    mut i = 0
    while i < g_ext_n {
        mut idx = __mem_load(g_ext_sym + i * 8)
        mut name = snm_add(pre, __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
        mut r = osym_add(name, 3, i)
        mut i = i + 1
    }
    // the functions of C that the code calls (kind 5); the name is not
    // in the input, so its offset from the input is given to snm_add
    mut i = 0
    while i < g_cx_n {
        mut name = snm_add("_", __mem_load(g_cx_ptr + i * 8) - g_src, __mem_load(g_cx_len + i * 8))
        mut r = osym_add(name, 5, i)
        mut i = i + 1
    }
    if g_os == OS_MACOS {
        mut r = osym_sort(g_osym_def, g_osym_undef)
        mut r = osym_sort(g_osym_undef, g_osym_n)
    }
    mut i = g_osym_undef
    while i < g_osym_n {
        if __mem_load(g_osym_kind + i * 8) == 5 {
            __mem_store(g_cx_final + __mem_load(g_osym_val + i * 8) * 8, i)
        } else {
            __mem_store(g_ext_final + __mem_load(g_osym_val + i * 8) * 8, i)
        }
        mut i = i + 1
    }
    mut r = 0
}

// The size of the data section.  It is never empty, so that the symbol
// every function refers to has something to stand at.  The data of the
// runtime (rt_data), when used, comes behind the strings, and the word of
// the vector kernels (vk_word_off), when there is one, is the last 8
// bytes.
fn data_size() (r: i64)
{
    mut r = g_glob_n * 8 + g_strs_pos
    if g_rt_dat == 1 {
        mut r = rt_data_off() + rt_data_size()
    }
    if g_vk_word == 1 {
        mut r = vk_word_off() + 8
    }
    if r == 0 {
        mut r = 8
    }
}

// The data section: the globals, then the strings, then zeros up to its
// size (the word of the vector kernels starts as 0).
fn o_data() (r: i64)
{
    let i: i64 = 0
    let start: i64 = 0
    mut start = g_out_pos
    mut i = 0
    while i < g_glob_n {
        mut r = o64(__mem_load(g_glob_val + i * 8))
        mut i = i + 1
    }
    mut r = o_copy(g_strs, g_strs_pos)
    mut g_out_pos = start + data_size()
    mut r = 0
}

// --- DWARF: the lines for debuggers ---
//
// An object file whose code has rows (see "Lines and crashes") and at
// least one .file line also gets the rows as DWARF 4, so that gdb and
// lldb show the file and the line of an address, set breakpoints on lines
// and name the functions: .debug_abbrev, .debug_info (one compile unit,
// a subprogram for every function), .debug_line (one sequence for the
// code: the rows, with line 0 for code without a line) and .debug_ranges
// (the pieces of a function whose code another function interrupts, such
// as one with a closure).  dw_build writes the four sections into g_dw,
// one after the other, and notes where an address of the code or an
// offset in another section must be relocated: in ELF by relocations
// against the symbols of the sections, in Mach-O by relocations of the
// addresses (the offsets need none there; the linker does not copy
// these sections, and lldb and dsymutil read them from the object file).
// The names of the files are as the compiler got them, relative to the
// directory "." of the compile unit, so that the output depends on the
// input alone.

// 1 when the object file has the sections; the buffer and where in it
// each section starts (g_dw_end: behind the last); the end of the code
// that the rows cover.
let g_dw_on: i64 = 0
let g_dw: i64 = 0
let g_dw_pos: i64 = 0
let g_dw_info: i64 = 0
let g_dw_line: i64 = 0
let g_dw_ranges: i64 = 0
let g_dw_end: i64 = 0
let g_dw_code_end: i64 = 0
// The relocations: where in g_dw, the kind (1 an address in the code,
// 8 bytes; 2, 3, 4 an offset in .debug_abbrev, .debug_line or
// .debug_ranges, 4 bytes) and the value (the code offset or the offset).
let g_dw_rn: i64 = 0
let g_dw_roff: i64 = 0
let g_dw_rkind: i64 = 0
let g_dw_rval: i64 = 0
// The pieces of the functions: start, end, function, and the file and
// line of the first row of each; then the same sorted by function
// (g_dw_fx: where the pieces of each function start, g_dw_fc: how many).
let g_dw_un: i64 = 0
let g_dw_ua: i64 = 0
let g_dw_ub: i64 = 0
let g_dw_uf: i64 = 0
let g_dw_ui: i64 = 0
let g_dw_ul: i64 = 0
let g_dw_fx: i64 = 0
let g_dw_fc: i64 = 0
let g_dw_sa: i64 = 0
let g_dw_sb: i64 = 0
let g_dw_si: i64 = 0
let g_dw_sl: i64 = 0

fn dw8(v: i64) (r: i64)
{
    __byte_store(g_dw, g_dw_pos, v & 255)
    mut g_dw_pos = g_dw_pos + 1
    mut r = 0
}

fn dw16(v: i64) (r: i64)
{
    mut r = dw8(v)
    mut r = dw8(v >> 8)
}

fn dw32(v: i64) (r: i64)
{
    mut r = dw16(v)
    mut r = dw16(v >> 16)
}

fn dw64(v: i64) (r: i64)
{
    mut r = dw32(v)
    mut r = dw32(v >> 32)
}

// The 32 bits of v at offset at of g_dw (a length known at the end).
fn dw_poke32(at: i64, v: i64) (r: i64)
{
    let k: i64 = 0
    mut k = 0
    while k < 4 {
        __byte_store(g_dw, at + k, (v >> (k * 8)) & 255)
        mut k = k + 1
    }
    mut r = 0
}

// v (0 or more) as an unsigned LEB128.
fn dw_uleb(v: i64) (r: i64)
{
    let x: i64 = 0
    mut x = v
    while x >= 128 {
        mut r = dw8((x & 127) | 128)
        mut x = x >> 7
    }
    mut r = dw8(x)
}

// v as a signed LEB128.  x - b is a multiple of 128, so the division is
// the arithmetic shift for negative numbers as well.
fn dw_sleb(v: i64) (r: i64)
{
    let x: i64 = 0
    let b: i64 = 0
    let more: i64 = 0
    mut x = v
    mut more = 1
    while more == 1 {
        mut b = x & 127
        mut x = (x - b) / 128
        mut more = 0
        if x == 0 {
            if (b & 64) != 0 { mut more = 1 }
        } else if x == 0 - 1 {
            if (b & 64) == 0 { mut more = 1 }
        } else {
            mut more = 1
        }
        if more == 1 {
            mut r = dw8(b | 128)
        } else {
            mut r = dw8(b)
        }
    }
    mut r = 0
}

// The n bytes at p and a zero byte.
fn dw_name(p: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < n {
        mut r = dw8(__byte_load(p, i))
        mut i = i + 1
    }
    mut r = dw8(0)
}

fn dw_strz(lit: string) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < str_len(lit) {
        mut r = dw8(__byte_load(lit, i))
        mut i = i + 1
    }
    mut r = dw8(0)
}

// A relocation of the kind for the field that is written next.
fn dw_rel(kind: i64, v: i64) (r: i64)
{
    __mem_store(g_dw_roff + g_dw_rn * 8, g_dw_pos)
    __mem_store(g_dw_rkind + g_dw_rn * 8, kind)
    __mem_store(g_dw_rval + g_dw_rn * 8, v)
    mut g_dw_rn = g_dw_rn + 1
    mut r = 0
}

// The pieces of the functions, from the rows: row i holds from its
// offset to the next row (the last one to the end of the code); the rows
// of one function that follow each other are one piece.
fn dw_pieces() (r: i64)
{
    let i: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let f: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    mut g_dw_ua = alloc(g_lt_rn * 8 + 8)
    mut g_dw_ub = alloc(g_lt_rn * 8 + 8)
    mut g_dw_uf = alloc(g_lt_rn * 8 + 8)
    mut g_dw_ui = alloc(g_lt_rn * 8 + 8)
    mut g_dw_ul = alloc(g_lt_rn * 8 + 8)
    mut g_dw_un = 0
    mut i = 0
    while i < g_lt_rn {
        mut a = __mem_load(g_lt_ra + i * 8)
        mut f = __mem_load(g_lt_rf + i * 8)
        mut b = g_dw_code_end
        if i + 1 < g_lt_rn {
            mut b = __mem_load(g_lt_ra + (i + 1) * 8)
        }
        if b > g_dw_code_end { mut b = g_dw_code_end }
        if f > 0 {
            if a < b {
                mut n = g_dw_un
                if n > 0 {
                    if __mem_load(g_dw_uf + (n - 1) * 8) == f {
                        if __mem_load(g_dw_ub + (n - 1) * 8) == a {
                            __mem_store(g_dw_ub + (n - 1) * 8, b)
                            mut n = 0 - 1
                        }
                    }
                }
                if n >= 0 {
                    __mem_store(g_dw_ua + n * 8, a)
                    __mem_store(g_dw_ub + n * 8, b)
                    __mem_store(g_dw_uf + n * 8, f)
                    __mem_store(g_dw_ui + n * 8, __mem_load(g_lt_ri + i * 8))
                    __mem_store(g_dw_ul + n * 8, __mem_load(g_lt_rl + i * 8))
                    mut g_dw_un = n + 1
                }
            }
        }
        mut i = i + 1
    }
    // sorted by function, each function's pieces in the order of the code
    mut g_dw_fc = alloc(g_lt_fnn * 8 + 16)
    mut g_dw_fx = alloc(g_lt_fnn * 8 + 16)
    mut g_dw_sa = alloc(g_dw_un * 8 + 8)
    mut g_dw_sb = alloc(g_dw_un * 8 + 8)
    mut g_dw_si = alloc(g_dw_un * 8 + 8)
    mut g_dw_sl = alloc(g_dw_un * 8 + 8)
    mut i = 0
    while i < g_dw_un {
        mut f = __mem_load(g_dw_uf + i * 8)
        __mem_store(g_dw_fc + f * 8, __mem_load(g_dw_fc + f * 8) + 1)
        mut i = i + 1
    }
    mut n = 0
    mut f = 0
    while f <= g_lt_fnn {
        __mem_store(g_dw_fx + f * 8, n)
        mut n = n + __mem_load(g_dw_fc + f * 8)
        __mem_store(g_dw_fc + f * 8, 0)
        mut f = f + 1
    }
    mut i = 0
    while i < g_dw_un {
        mut f = __mem_load(g_dw_uf + i * 8)
        mut k = __mem_load(g_dw_fx + f * 8) + __mem_load(g_dw_fc + f * 8)
        __mem_store(g_dw_sa + k * 8, __mem_load(g_dw_ua + i * 8))
        __mem_store(g_dw_sb + k * 8, __mem_load(g_dw_ub + i * 8))
        __mem_store(g_dw_si + k * 8, __mem_load(g_dw_ui + i * 8))
        __mem_store(g_dw_sl + k * 8, __mem_load(g_dw_ul + i * 8))
        __mem_store(g_dw_fc + f * 8, __mem_load(g_dw_fc + f * 8) + 1)
        mut i = i + 1
    }
    mut r = 0
}

// .debug_abbrev: 1 the compile unit (producer, name, directory, the
// offset of its lines, low and high pc), 2 a function in one piece
// (name, file, line, low and high pc), 3 a function in pieces (name,
// file, line, its ranges); 4 and 5 as 2 and 3 for a function without a
// file and a line (of the runtime or the assembler).
fn dw_abbrev() (r: i64)
{
    let k: i64 = 0
    mut r = dw8(1)
    mut r = dw8(0x11)
    mut r = dw8(1)
    mut r = dw16(0x0825)            // DW_AT_producer, DW_FORM_string
    mut r = dw16(0x0803)            // DW_AT_name
    mut r = dw16(0x081B)            // DW_AT_comp_dir
    mut r = dw16(0x1710)            // DW_AT_stmt_list, DW_FORM_sec_offset
    mut r = dw16(0x0111)            // DW_AT_low_pc, DW_FORM_addr
    mut r = dw16(0x0612)            // DW_AT_high_pc, DW_FORM_data4
    mut r = dw16(0)
    mut k = 2
    while k <= 5 {
        mut r = dw8(k)
        mut r = dw8(0x2E)           // DW_TAG_subprogram
        mut r = dw8(0)
        mut r = dw16(0x0803)        // DW_AT_name
        if k <= 3 {
            mut r = dw16(0x0F3A)    // DW_AT_decl_file, DW_FORM_udata
            mut r = dw16(0x0F3B)    // DW_AT_decl_line
        }
        if (k & 1) == 0 {
            mut r = dw16(0x0111)    // DW_AT_low_pc
            mut r = dw16(0x0612)    // DW_AT_high_pc
        } else {
            mut r = dw16(0x1755)    // DW_AT_ranges, DW_FORM_sec_offset
        }
        mut r = dw16(0)
        mut k = k + 1
    }
    mut r = dw8(0)
}

// .debug_info: the compile unit, named by the first file, and a
// subprogram for every function that has code.
fn dw_info() (r: i64)
{
    let start: i64 = 0
    let f: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let code: i64 = 0
    let roff: i64 = 0
    mut start = g_dw_pos
    mut r = dw32(0)
    mut r = dw16(4)
    mut r = dw_rel(2, 0)
    mut r = dw32(0)
    mut r = dw8(8)
    mut r = dw_uleb(1)
    mut r = dw_strz("alang dfvm-as")
    mut r = dw_name(__mem_load(g_lt_fip), __mem_load(g_lt_fil))
    mut r = dw_strz(".")
    mut r = dw_rel(3, 0)
    mut r = dw32(0)
    mut r = dw_rel(1, 0)
    mut r = dw64(0)
    mut r = dw32(g_dw_code_end)
    mut roff = 0
    mut f = 1
    while f <= g_lt_fnn {
        mut n = __mem_load(g_dw_fc + f * 8)
        mut k = __mem_load(g_dw_fx + f * 8)
        if n >= 1 {
            mut code = 2
            if n > 1 { mut code = 3 }
            if __mem_load(g_dw_si + k * 8) == 0 { mut code = code + 2 }
            mut r = dw_uleb(code)
            mut r = dw_name(__mem_load(g_lt_fp + (f - 1) * 8), __mem_load(g_lt_fl + (f - 1) * 8))
            if code <= 3 {
                mut r = dw_uleb(__mem_load(g_dw_si + k * 8))
                mut r = dw_uleb(__mem_load(g_dw_sl + k * 8))
            }
        }
        if n == 1 {
            mut r = dw_rel(1, __mem_load(g_dw_sa + k * 8))
            mut r = dw64(__mem_load(g_dw_sa + k * 8))
            mut r = dw32(__mem_load(g_dw_sb + k * 8) - __mem_load(g_dw_sa + k * 8))
        }
        if n > 1 {
            mut r = dw_rel(4, roff)
            mut r = dw32(roff)
            mut roff = roff + (n + 1) * 16
        }
        mut f = f + 1
    }
    mut r = dw8(0)
    mut r = dw_poke32(start, g_dw_pos - start - 4)
}

// .debug_line: the header (lines advance by 1 to 8 with a step of up to
// 17 bytes in one byte: line_base -5, line_range 14, opcode_base 13), the
// files, and the rows.  The code of a file is in sequences: one starts
// (DW_LNE_set_address) at a row with a file, and ends (DW_LNE_end_sequence)
// at a row of no file or no function (the runtime and the routines of the
// assembler), so that a debugger shows no line there, or at the end of
// the code.
fn dw_lines() (r: i64)
{
    let start: i64 = 0
    let hl: i64 = 0
    let i: i64 = 0
    let a: i64 = 0
    let fi: i64 = 0
    let l: i64 = 0
    let dl: i64 = 0
    let da: i64 = 0
    let op: i64 = 0
    let cur_a: i64 = 0
    let cur_file: i64 = 0
    let cur_line: i64 = 0
    let open: i64 = 0
    mut start = g_dw_pos
    mut r = dw32(0)
    mut r = dw16(4)
    mut hl = g_dw_pos
    mut r = dw32(0)
    mut r = dw8(1)                  // minimum_instruction_length
    mut r = dw8(1)                  // maximum_operations_per_instruction
    mut r = dw8(1)                  // default_is_stmt
    mut r = dw8(0xFB)               // line_base -5
    mut r = dw8(14)                 // line_range
    mut r = dw8(13)                 // opcode_base
    // the arguments of the standard opcodes 1 to 12
    mut r = dw32(0x01010100)
    mut r = dw32(0x00000001)
    mut r = dw32(0x01000001)
    mut r = dw8(0)                  // no include directories
    mut i = 0
    while i < g_lt_fin {
        mut r = dw_name(__mem_load(g_lt_fip + i * 8), __mem_load(g_lt_fil + i * 8))
        mut r = dw8(0)              // the directory of the compile unit
        mut r = dw8(0)              // no time
        mut r = dw8(0)              // no size
        mut i = i + 1
    }
    mut r = dw8(0)
    mut r = dw_poke32(hl, g_dw_pos - hl - 4)
    mut open = 0
    mut i = 0
    while i < g_lt_rn {
        mut a = __mem_load(g_lt_ra + i * 8)
        mut fi = __mem_load(g_lt_ri + i * 8)
        mut l = __mem_load(g_lt_rl + i * 8)
        if __mem_load(g_lt_rf + i * 8) == 0 { mut fi = 0 }
        if a >= g_dw_code_end { mut fi = 0 - 1 }
        if fi <= 0 {
            if open == 1 {
                mut r = dw_end_seq(a, cur_a)
                mut open = 0
            }
        } else {
            if open == 0 {
                // DW_LNE_set_address a; the registers start again
                mut r = dw8(0)
                mut r = dw8(9)
                mut r = dw8(2)
                mut r = dw_rel(1, a)
                mut r = dw64(a)
                mut cur_a = a
                mut cur_file = 1
                mut cur_line = 1
                mut open = 1
            }
            if fi != cur_file {
                mut r = dw8(4)      // DW_LNS_set_file
                mut r = dw_uleb(fi)
                mut cur_file = fi
            }
            mut dl = l - cur_line
            mut da = a - cur_a
            mut op = 256
            if dl >= 0 - 5 {
                if dl <= 8 {
                    if da <= 17 {
                        mut op = (dl + 5) + 14 * da + 13
                    }
                }
            }
            if op <= 255 {
                mut r = dw8(op)
            } else {
                if dl != 0 {
                    mut r = dw8(3)  // DW_LNS_advance_line
                    mut r = dw_sleb(dl)
                }
                if da != 0 {
                    mut r = dw8(2)  // DW_LNS_advance_pc
                    mut r = dw_uleb(da)
                }
                mut r = dw8(1)      // DW_LNS_copy
            }
            mut cur_a = a
            mut cur_line = l
        }
        mut i = i + 1
    }
    if open == 1 {
        mut r = dw_end_seq(g_dw_code_end, cur_a)
    }
    mut r = dw_poke32(start, g_dw_pos - start - 4)
}

// The end of a sequence at the offset a of the code (the address is at
// cur_a): DW_LNS_advance_pc, DW_LNE_end_sequence.
fn dw_end_seq(a: i64, cur_a: i64) (r: i64)
{
    if a > cur_a {
        mut r = dw8(2)
        mut r = dw_uleb(a - cur_a)
    }
    mut r = dw8(0)
    mut r = dw8(1)
    mut r = dw8(1)
}

// .debug_ranges: for every function in pieces its pieces, as offsets
// from the start of the code (the low pc of the compile unit), and 0, 0.
fn dw_ranges() (r: i64)
{
    let f: i64 = 0
    let n: i64 = 0
    let k: i64 = 0
    let j: i64 = 0
    mut f = 1
    while f <= g_lt_fnn {
        mut n = __mem_load(g_dw_fc + f * 8)
        if n > 1 {
            mut k = __mem_load(g_dw_fx + f * 8)
            mut j = 0
            while j < n {
                mut r = dw64(__mem_load(g_dw_sa + (k + j) * 8))
                mut r = dw64(__mem_load(g_dw_sb + (k + j) * 8))
                mut j = j + 1
            }
            mut r = dw64(0)
            mut r = dw64(0)
        }
        mut f = f + 1
    }
    mut r = 0
}

// The four sections into g_dw, when the code has rows and a file.
fn dw_build() (r: i64)
{
    let size: i64 = 0
    let i: i64 = 0
    mut g_dw_on = 0
    if g_lt_rec == 1 {
        if g_lt_fin > 0 {
            if g_lt_rn > 0 { mut g_dw_on = 1 }
        }
    }
    if g_dw_on == 1 {
        mut g_dw_code_end = g_code_size
        if g_lt_on == 1 { mut g_dw_code_end = g_lt_off }
        mut r = dw_pieces()
        mut size = 4096 + g_lt_fbn + g_lt_fin * 8 + g_lt_rn * 32 + g_dw_un * 16 + g_lt_fnn * 64
        mut i = 0
        while i < g_lt_fnn {
            mut size = size + __mem_load(g_lt_fl + i * 8)
            mut i = i + 1
        }
        mut g_dw = alloc(size)
        // the compile unit 3, a function 1, a sequence 1 (at most one
        // for each function and each place where one ends inside another)
        mut g_dw_roff = alloc(g_lt_fnn * 32 + 64)
        mut g_dw_rkind = alloc(g_lt_fnn * 32 + 64)
        mut g_dw_rval = alloc(g_lt_fnn * 32 + 64)
        mut g_dw_rn = 0
        mut g_dw_pos = 0
        mut r = dw_abbrev()
        mut g_dw_info = g_dw_pos
        mut r = dw_info()
        mut g_dw_line = g_dw_pos
        mut r = dw_lines()
        mut g_dw_ranges = g_dw_pos
        mut r = dw_ranges()
        mut g_dw_end = g_dw_pos
        if g_dw_end > size {
            mut r = fail("internal: the DWARF sections are larger than their memory")
        }
    }
    mut r = 0
}

// --- ELF (Linux) ---

// One section header.  The link, info and entry size fields come from
// g_sh_link, g_sh_info and g_sh_ent, which are set to 0 again.
fn elf_section(name: i64, stype: i64, flags: i64, off: i64, size: i64, align: i64) (r: i64)
{
    mut r = o32(name)
    mut r = o32(stype)
    mut r = o64(flags)
    mut r = o64(0)
    mut r = o64(off)
    mut r = o64(size)
    mut r = o32(g_sh_link)
    mut r = o32(g_sh_info)
    mut r = o64(align)
    mut r = o64(g_sh_ent)
    mut g_sh_link = 0
    mut g_sh_info = 0
    mut g_sh_ent = 0
    mut r = 0
}

// The relocations of the text section, 24 bytes each: offset, symbol and
// type, addend.  Symbol 1 is the data section; the functions from other
// files follow the local symbols (two, or six with DWARF).
fn elf_relocs() (r: i64)
{
    let i: i64 = 0
    let kind: i64 = 0
    let sym: i64 = 0
    let rtype: i64 = 0
    let add: i64 = 0
    mut i = 0
    while i < g_rel_n {
        mut kind = __mem_load(g_rel_kind + i * 8)
        mut sym = 1
        mut add = 0
        mut rtype = 0
        if kind == 1 {
            mut sym = 2 + 4 * g_dw_on + __mem_load(g_ext_final + __mem_load(g_rel_sym + i * 8) * 8)
        }
        if g_isa == ISA_AARCH64 {
            // R_AARCH64_CALL26, R_AARCH64_ADR_PREL_PG_HI21,
            // R_AARCH64_ADD_ABS_LO12_NC
            if kind == 1 { mut rtype = 283 }
            if kind == 2 { mut rtype = 275 }
            if kind == 3 { mut rtype = 277 }
        } else {
            // R_X86_64_PLT32, R_X86_64_PC32; both count from the end of
            // the four bytes they fill
            mut add = 0 - 4
            if kind == 1 { mut rtype = 4 }
            if kind == 2 { mut rtype = 2 }
        }
        mut r = o64(__mem_load(g_rel_off + i * 8))
        mut r = o64((sym << 32) | rtype)
        mut r = o64(add)
        mut i = i + 1
    }
    mut r = 0
}

// The relocations of a DWARF section (sec: g_dw_info or g_dw_line, up
// to end), 24 bytes each: an address of the code against the symbol of
// .text (R_AARCH64_ABS64, R_X86_64_64), an offset against the symbol of
// its section (R_AARCH64_ABS32, R_X86_64_32).
fn elf_dw_relocs(sec: i64, end: i64) (r: i64)
{
    let i: i64 = 0
    let at: i64 = 0
    let kind: i64 = 0
    let rtype: i64 = 0
    mut i = 0
    while i < g_dw_rn {
        mut at = __mem_load(g_dw_roff + i * 8)
        if at >= sec {
            if at < end {
                mut kind = __mem_load(g_dw_rkind + i * 8)
                if kind == 1 {
                    mut rtype = 1
                    if g_isa == ISA_AARCH64 { mut rtype = 257 }
                } else {
                    mut rtype = 10
                    if g_isa == ISA_AARCH64 { mut rtype = 258 }
                }
                mut r = o64(at - sec)
                mut r = o64(((kind + 1) << 32) | rtype)
                mut r = o64(__mem_load(g_dw_rval + i * 8))
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// A local symbol of section sec (STT_SECTION).
fn elf_sec_symbol(sec: i64) (r: i64)
{
    mut r = o32(0)
    mut r = o8(3)
    mut r = o8(0)
    mut r = o16(sec)
    mut r = o64(0)
    mut r = o64(0)
}

// The symbol table, 24 bytes each: the empty symbol, the data section,
// with DWARF the sections .text, .debug_abbrev, .debug_line and
// .debug_ranges (symbols 2 to 5, which the relocations of elf_dw_relocs
// name by their kind + 1), then the symbols of build_symbols.
fn elf_symbols(dw_sec: i64) (r: i64)
{
    let i: i64 = 0
    mut g_out_pos = g_out_pos + 24
    mut r = elf_sec_symbol(3)
    if g_dw_on == 1 {
        mut r = elf_sec_symbol(1)
        mut r = elf_sec_symbol(dw_sec)
        mut r = elf_sec_symbol(dw_sec + 3)
        mut r = elf_sec_symbol(dw_sec + 5)
    }
    mut i = 0
    while i < g_osym_n {
        mut r = o32(__mem_load(g_osym_name + i * 8))
        if __mem_load(g_osym_kind + i * 8) == 2 {
            // a global function in section 1
            mut r = o8(0x12)
            mut r = o8(0)
            mut r = o16(1)
            mut r = o64(__mem_load(g_osym_val + i * 8))
        } else {
            // a global symbol that another file defines
            mut r = o8(0x10)
            mut r = o8(0)
            mut r = o16(0)
            mut r = o64(0)
        }
        mut r = o64(0)
        mut i = i + 1
    }
    mut r = 0
}

// The first 16 bytes of an ELF file: "\x7FELF", 64 bits, little endian,
// version 1, and the system the file is for: 9 says FreeBSD, 0 says
// nothing, which is what Linux files have.
fn elf_ident() (r: i64)
{
    mut r = o32(0x464C457F)
    if g_os == OS_FREEBSD {
        mut r = o32(0x09010102)
    } else {
        mut r = o32(0x00010102)
    }
    mut r = o64(0)
}

// The note that marks a program as one for FreeBSD, 24 bytes: the sizes
// of the name (8) and of the value (4), the kind (1, the ABI tag), the
// name "FreeBSD" and the version of the system the program was made for.
// The kernel of FreeBSD looks for this note to know that a program is its
// own, on aarch64 by nothing else.  1400097 is FreeBSD 14.0; newer
// systems run such a program as well.
fn elf_freebsd_note() (r: i64)
{
    mut r = o32(8)
    mut r = o32(4)
    mut r = o32(1)
    mut r = o_strz("FreeBSD")
    mut r = o32(1400097)
}

// Write an ELF object file.  Sections: 1 .text, 2 .rela.text, 3 .data,
// 4 .symtab, 5 .strtab, 6 .shstrtab, 7 .note.GNU-stack (which tells the
// linker that the stack need not be executable) and, for FreeBSD,
// 8 .note.tag (elf_freebsd_note), which the linker copies into the
// program.  With DWARF (dw_build) six more follow from dw_sec, the next
// number: .debug_abbrev, .debug_info, .rela.debug_info, .debug_line,
// .rela.debug_line, .debug_ranges.
fn write_elf(path: i64) (r: i64)
{
    let text_off: i64 = 0
    let data_off: i64 = 0
    let rela_off: i64 = 0
    let sym_off: i64 = 0
    let str_off: i64 = 0
    let shstr_off: i64 = 0
    let sh_off: i64 = 0
    let note_off: i64 = 0
    let dw_sec: i64 = 0
    let dw_off: i64 = 0
    let ri_off: i64 = 0
    let rl_off: i64 = 0
    let rl_end: i64 = 0
    let nm: i64 = 0
    let nsec: i64 = 0
    mut r = build_symbols()
    mut r = dw_build()
    mut dw_sec = 8
    if g_os == OS_FREEBSD { mut dw_sec = 9 }
    mut nsec = dw_sec
    if g_dw_on == 1 { mut nsec = dw_sec + 6 }
    mut nm = alloc(64)
    mut g_out = alloc(2048 + g_code_size + data_size() + g_rel_n * 24 + g_osym_n * 24 + g_snm_pos + g_dw_end + g_dw_rn * 24)
    mut g_out_pos = 0
    mut r = elf_ident()
    mut r = o16(1)
    if g_isa == ISA_AARCH64 {
        mut r = o16(183)
    } else {
        mut r = o16(62)
    }
    mut r = o32(1)
    mut r = o64(0)
    mut r = o64(0)
    mut r = o64(0)          // offset of the section headers, set below
    mut r = o32(0)
    mut r = o16(64)
    mut r = o16(0)
    mut r = o16(0)
    mut r = o16(64)
    mut r = o16(nsec)
    mut r = o16(6)
    mut text_off = g_out_pos
    mut r = o_copy(g_code, g_code_size)
    mut r = o_align(8)
    mut data_off = g_out_pos
    mut r = o_data()
    mut r = o_align(8)
    mut rela_off = g_out_pos
    mut r = elf_relocs()
    mut sym_off = g_out_pos
    mut r = elf_symbols(dw_sec)
    mut str_off = g_out_pos
    mut r = o_copy(g_snm, g_snm_pos)
    mut shstr_off = g_out_pos
    mut r = o8(0)
    mut r = o_strz(".text")
    mut r = o_strz(".rela.text")
    mut r = o_strz(".data")
    mut r = o_strz(".symtab")
    mut r = o_strz(".strtab")
    mut r = o_strz(".shstrtab")
    mut r = o_strz(".note.GNU-stack")
    if g_os == OS_FREEBSD {
        mut r = o_strz(".note.tag")
    }
    if g_dw_on == 1 {
        // the offsets of the names in .shstrtab, in nm by section
        __mem_store(nm, g_out_pos - shstr_off)
        mut r = o_strz(".debug_abbrev")
        __mem_store(nm + 8, g_out_pos - shstr_off)
        mut r = o_strz(".debug_info")
        __mem_store(nm + 16, g_out_pos - shstr_off)
        mut r = o_strz(".rela.debug_info")
        __mem_store(nm + 24, g_out_pos - shstr_off)
        mut r = o_strz(".debug_line")
        __mem_store(nm + 32, g_out_pos - shstr_off)
        mut r = o_strz(".rela.debug_line")
        __mem_store(nm + 40, g_out_pos - shstr_off)
        mut r = o_strz(".debug_ranges")
    }
    __mem_store(nm + 48, g_out_pos - shstr_off)
    if g_os == OS_FREEBSD {
        mut r = o_align(4)
        mut note_off = g_out_pos
        mut r = elf_freebsd_note()
    }
    if g_dw_on == 1 {
        mut dw_off = g_out_pos
        mut r = o_copy(g_dw, g_dw_end)
        mut r = o_align(8)
        mut ri_off = g_out_pos
        mut r = elf_dw_relocs(g_dw_info, g_dw_line)
        mut rl_off = g_out_pos
        mut r = elf_dw_relocs(g_dw_line, g_dw_ranges)
        mut rl_end = g_out_pos
    }
    mut r = o_align(8)
    mut sh_off = g_out_pos
    __mem_store(g_out + 40, sh_off)
    mut g_out_pos = g_out_pos + 64
    mut r = elf_section(1, 1, 6, text_off, g_code_size, 16)
    mut g_sh_link = 4
    mut g_sh_info = 1
    mut g_sh_ent = 24
    mut r = elf_section(7, 4, 0x40, rela_off, sym_off - rela_off, 8)
    mut r = elf_section(18, 1, 3, data_off, data_size(), 8)
    mut g_sh_link = 5
    mut g_sh_info = 2 + 4 * g_dw_on
    mut g_sh_ent = 24
    mut r = elf_section(24, 2, 0, sym_off, str_off - sym_off, 8)
    mut r = elf_section(32, 3, 0, str_off, g_snm_pos, 1)
    mut r = elf_section(40, 3, 0, shstr_off, __mem_load(nm + 48), 1)
    mut r = elf_section(50, 1, 0, shstr_off, 0, 1)
    if g_os == OS_FREEBSD {
        // a note (7) that is part of the program in memory (flag 2)
        mut r = elf_section(66, 7, 2, note_off, 24, 4)
    }
    if g_dw_on == 1 {
        mut r = elf_section(__mem_load(nm), 1, 0, dw_off, g_dw_info, 1)
        mut r = elf_section(__mem_load(nm + 8), 1, 0, dw_off + g_dw_info, g_dw_line - g_dw_info, 1)
        mut g_sh_link = 4
        mut g_sh_info = dw_sec + 1
        mut g_sh_ent = 24
        mut r = elf_section(__mem_load(nm + 16), 4, 0x40, ri_off, rl_off - ri_off, 8)
        mut r = elf_section(__mem_load(nm + 24), 1, 0, dw_off + g_dw_line, g_dw_ranges - g_dw_line, 1)
        mut g_sh_link = 4
        mut g_sh_info = dw_sec + 3
        mut g_sh_ent = 24
        mut r = elf_section(__mem_load(nm + 32), 4, 0x40, rl_off, rl_end - rl_off, 8)
        mut r = elf_section(__mem_load(nm + 40), 1, 0, dw_off + g_dw_ranges, g_dw_end - g_dw_ranges, 1)
    }
    mut r = write_file(path, g_out, g_out_pos)
}

// --- Mach-O (macOS, arm64) ---

// Write a Mach-O object file: the header, four load commands (one
// segment with the sections __TEXT,__text and __DATA,__data, the build
// version, the symbol table and its groups), the code, the data, the
// relocations, the symbols and their names.  With DWARF (dw_build) the
// segment has four more sections, __DWARF,__debug_abbrev, __debug_info,
// __debug_line and __debug_ranges, behind the data, and the relocations
// of the addresses in __debug_info and __debug_line follow those of the
// code.
fn write_macho(path: i64) (r: i64)
{
    let data_addr: i64 = 0
    let data_off: i64 = 0
    let rel_off: i64 = 0
    let sym_off: i64 = 0
    let str_off: i64 = 0
    let dsize: i64 = 0
    let hdr: i64 = 0
    let seg_end: i64 = 0
    let dw_addr: i64 = 0
    let ni: i64 = 0
    let nl: i64 = 0
    mut r = build_symbols()
    mut r = dw_build()
    mut dsize = data_size()
    mut hdr = 392 + 320 * g_dw_on
    mut data_addr = ((g_code_size + 7) / 8) * 8
    mut data_off = hdr + data_addr
    mut seg_end = data_addr + dsize
    mut rel_off = data_off + ((dsize + 7) / 8) * 8
    if g_dw_on == 1 {
        mut dw_addr = ((data_addr + dsize + 7) / 8) * 8
        mut seg_end = dw_addr + g_dw_end
        mut rel_off = hdr + ((seg_end + 7) / 8) * 8
        mut ni = macho_dw_relocs(g_dw_info, g_dw_line, 0)
        mut nl = macho_dw_relocs(g_dw_line, g_dw_ranges, 0)
    }
    mut sym_off = rel_off + (g_rel_n + ni + nl) * 8
    mut str_off = sym_off + g_osym_n * 16
    mut g_out = alloc(str_off + g_snm_pos + 64)
    mut g_out_pos = 0
    // header: magic, arm64, object file, 4 load commands of 360 bytes
    // (680 with DWARF)
    mut r = o32(0xFEEDFACF)
    mut r = o32(0x0100000C)
    mut r = o32(0)
    mut r = o32(1)
    mut r = o32(4)
    mut r = o32(hdr - 32)
    mut r = o32(0)
    mut r = o32(0)
    // LC_SEGMENT_64: an object file has one segment without a name
    mut r = o32(0x19)
    mut r = o32(232 + 320 * g_dw_on)
    mut r = o_name16("")
    mut r = o64(0)
    mut r = o64(seg_end)
    mut r = o64(hdr)
    mut r = o64(seg_end)
    mut r = o32(7)
    mut r = o32(7)
    mut r = o32(2 + 4 * g_dw_on)
    mut r = o32(0)
    mut r = o_name16("__text")
    mut r = o_name16("__TEXT")
    mut r = o64(0)
    mut r = o64(g_code_size)
    mut r = o32(hdr)
    mut r = o32(2)
    if g_rel_n == 0 {
        mut r = o32(0)
    } else {
        mut r = o32(rel_off)
    }
    mut r = o32(g_rel_n)
    mut r = o32(0x80000400)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o_name16("__data")
    mut r = o_name16("__DATA")
    mut r = o64(data_addr)
    mut r = o64(dsize)
    mut r = o32(data_off)
    mut r = o32(3)
    mut r = o64(0)
    mut r = o64(0)
    mut r = o64(0)
    if g_dw_on == 1 {
        mut r = macho_dw_section("__debug_abbrev", dw_addr, 0, g_dw_info, hdr, 0, 0)
        mut r = macho_dw_section("__debug_info", dw_addr, g_dw_info, g_dw_line, hdr, rel_off + g_rel_n * 8, ni)
        mut r = macho_dw_section("__debug_line", dw_addr, g_dw_line, g_dw_ranges, hdr, rel_off + (g_rel_n + ni) * 8, nl)
        mut r = macho_dw_section("__debug_ranges", dw_addr, g_dw_ranges, g_dw_end, hdr, 0, 0)
    }
    // LC_BUILD_VERSION: macOS 11.0, or iOS 18.0 (g_plat: 2 a device,
    // 7 the simulator)
    mut r = o32(0x32)
    mut r = o32(24)
    mut r = o32(g_plat)
    if g_plat == PLAT_MACOS {
        mut r = o32(0x000B0000)
        mut r = o32(0x000B0000)
    } else {
        mut r = o32(0x00120000)
        mut r = o32(0x00120000)
    }
    mut r = o32(0)
    // LC_SYMTAB
    mut r = o32(2)
    mut r = o32(24)
    mut r = o32(sym_off)
    mut r = o32(g_osym_n)
    mut r = o32(str_off)
    mut r = o32(g_snm_pos)
    // LC_DYSYMTAB: the local symbols, the ones defined here, the ones
    // from other files
    mut r = o32(0xB)
    mut r = o32(80)
    mut r = o32(0)
    mut r = o32(g_osym_def)
    mut r = o32(g_osym_def)
    mut r = o32(g_osym_undef - g_osym_def)
    mut r = o32(g_osym_undef)
    mut r = o32(g_osym_n - g_osym_undef)
    mut g_out_pos = g_out_pos + 48
    mut r = o_copy(g_code, g_code_size)
    mut g_out_pos = data_off
    mut r = o_data()
    if g_dw_on == 1 {
        mut g_out_pos = hdr + dw_addr
        mut r = o_copy(g_dw, g_dw_end)
    }
    mut g_out_pos = rel_off
    mut r = macho_relocs()
    if g_dw_on == 1 {
        mut r = macho_dw_relocs(g_dw_info, g_dw_line, 1)
        mut r = macho_dw_relocs(g_dw_line, g_dw_ranges, 1)
    }
    mut r = macho_symbols(data_addr)
    mut r = o_copy(g_snm, g_snm_pos)
    mut r = write_file(path, g_out, g_out_pos)
}

// The relocations, 8 bytes each: the code offset, then the symbol number
// with the kind in the upper byte (ARM64_RELOC_BRANCH26, PAGE21 and
// PAGEOFF12, each naming its symbol).  Symbol 0 is the data.
fn macho_relocs() (r: i64)
{
    let i: i64 = 0
    let kind: i64 = 0
    mut i = 0
    while i < g_rel_n {
        mut kind = __mem_load(g_rel_kind + i * 8)
        mut r = o32(__mem_load(g_rel_off + i * 8))
        if kind == 1 {
            mut r = o32(__mem_load(g_ext_final + __mem_load(g_rel_sym + i * 8) * 8) | 0x2D000000)
        }
        if kind == 2 {
            mut r = o32(0x3D000000)
        }
        if kind == 3 {
            mut r = o32(0x4C000000)
        }
        if kind == 4 {
            // a call of a function of C
            mut r = o32(__mem_load(g_cx_final + __mem_load(g_rel_sym + i * 8) * 8) | 0x2D000000)
        }
        mut i = i + 1
    }
    mut r = 0
}

// A section of DWARF in the segment: the part from start to end of g_dw,
// which lies at dw_addr in the segment, at hdr + dw_addr in the file;
// relocations at rel, n of them; the attribute S_ATTR_DEBUG.
fn macho_dw_section(name: string, dw_addr: i64, start: i64, end: i64, hdr: i64, rel: i64, n: i64) (r: i64)
{
    mut r = o_name16(name)
    mut r = o_name16("__DWARF")
    mut r = o64(dw_addr + start)
    mut r = o64(end - start)
    mut r = o32(hdr + dw_addr + start)
    mut r = o32(0)
    mut r = o32(rel)
    mut r = o32(n)
    mut r = o32(0x02000000)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(0)
}

// The relocations of the addresses of the code in the part of g_dw from
// sec to end, written when emit is 1: the offset in the section, then
// section 1 (__text), 8 bytes, not by a symbol, ARM64_RELOC_UNSIGNED.
// The address there is the code offset, the address in __text.  The
// offsets in other sections need none.  Returns how many.
fn macho_dw_relocs(sec: i64, end: i64, emit: i64) (r: i64)
{
    let i: i64 = 0
    let at: i64 = 0
    let n: i64 = 0
    mut n = 0
    mut i = 0
    while i < g_dw_rn {
        mut at = __mem_load(g_dw_roff + i * 8)
        if at >= sec {
            if at < end {
                if __mem_load(g_dw_rkind + i * 8) == 1 {
                    if emit == 1 {
                        mut r = o32(at - sec)
                        mut r = o32(0x06000001)
                    }
                    mut n = n + 1
                }
            }
        }
        mut i = i + 1
    }
    mut r = n
}

// The symbols, 16 bytes each: name, type, section, description, value.
fn macho_symbols(data_addr: i64) (r: i64)
{
    let i: i64 = 0
    let kind: i64 = 0
    mut i = 0
    while i < g_osym_n {
        mut kind = __mem_load(g_osym_kind + i * 8)
        mut r = o32(__mem_load(g_osym_name + i * 8))
        if kind == 1 {
            // local, in section 2
            mut r = o32(0x020E)
            mut r = o64(data_addr)
        }
        if kind == 2 {
            // external, in section 1
            mut r = o32(0x010F)
            mut r = o64(__mem_load(g_osym_val + i * 8))
        }
        if kind >= 3 {
            // external, not defined here (3 of alang, 5 of C)
            mut r = o32(0x0001)
            mut r = o64(0)
        }
        mut i = i + 1
    }
    mut r = 0
}

// === Running the code from memory (--run) ===

// Store the 32 bits of v at addr.
fn poke32(addr: i64, v: i64) (r: i64)
{
    __byte_store(addr, 0, v & 255)
    __byte_store(addr, 1, (v >> 8) & 255)
    __byte_store(addr, 2, (v >> 16) & 255)
    __byte_store(addr, 3, (v >> 24) & 255)
    mut r = 0
}

// Phase 2 wrote the code to g_code and the strings to their place in the
// data, g_run_data bytes further on.  What is left: the first values of
// the globals and the places in the code that hold the address of the
// data.  The linker fills those in for an object file; here the distance
// from each place to the data is known.
fn run_prepare() (r: i64)
{
    let i: i64 = 0
    let off: i64 = 0
    let kind: i64 = 0
    let pages: i64 = 0
    let data: i64 = 0
    mut data = g_code + g_run_data
    mut i = 0
    while i < g_glob_n {
        __mem_store(data + i * 8, __mem_load(g_glob_val + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_rel_n {
        mut off = __mem_load(g_rel_off + i * 8)
        mut kind = __mem_load(g_rel_kind + i * 8)
        if g_isa == ISA_AARCH64 {
            if kind == 2 {
                // adrp x19, data: the distance in pages of 4 KiB.  The
                // memory starts on a page boundary, so the offsets tell.
                mut pages = (g_run_data >> 12) - (off >> 12)
                mut r = poke32(g_code + off, 0x90000013 | ((pages & 3) << 29) | (((pages >> 2) & 524287) << 5))
            }
            // kind 3, add x19, x19, #low 12 bits: the data starts on a
            // page boundary, so the instruction stays as written.
        } else if kind == 2 {
            // lea rbx, [rip + distance from the end of the instruction]
            mut r = poke32(g_code + off, g_run_data - (off + 4))
        }
        mut i = i + 1
    }
    mut r = 0
}

// Make the code executable and call its entry point.  The result is the
// exit status of the program.
//
// The memory is never writable and executable at once: it was writable
// while the code was written and loses that when it becomes executable.
// macOS on Apple silicon does not allow both together.  Nothing here
// flushes the instruction cache: all code is written before its pages
// become executable and is not changed afterwards.
fn run_code() (r: i64)
{
    let e: i64 = 0
    mut r = run_prepare()
    // mprotect(code, size, PROT_READ | PROT_EXEC)
    mut e = __os_mprotect(g_code, g_run_data, 5)
    if e != 0 {
        mut r = put(2, "dfvm-as: the system does not allow this program to run code from memory (mprotect failed)")
        mut r = put_nl(2)
        mut r = 1
    } else {
        mut r = __call_fn(g_code + g_entry_off)
        mut r = r & 255
    }
}

// === Executable files (--exec) ===
//
// A whole program in one file, with no linker: the code and the data of
// one DFVM assembly file, laid out for the kernel to load.  The code is
// the same as in an object file.  What the linker would do is done here:
// the data gets its address, and the places in the code that hold that
// address are filled in (exec_patch).  A program in several files still
// goes through object files and the linker.

// Write n bytes at buf to a new file path that can be run (mode 0755).
// An old file is removed first instead of overwritten: macOS remembers
// the signature of a file it has run, and a new file gets the mode even
// where an old one did not have it.
fn write_exec_file(path: i64, buf: i64, n: i64) (r: i64)
{
    let fd: i64 = 0
    let wrote: i64 = 0
    let c: i64 = 0
    mut c = __os_unlink(path)
    mut fd = __os_create(path, 493)
    mut wrote = 0 - 1
    if fd >= 3 {
        mut wrote = sys_write(fd, buf, n)
        mut c = sys_close(fd)
    }
    if wrote == n {
        mut r = 0
    } else {
        mut r = put(2, "dfvm-as: cannot write ")
        mut r = put(2, path)
        mut r = put_nl(2)
        mut r = 1
    }
}

// Fill in the address of the data.  The file is in g_out; code_at and
// data_at are the distances of the code and of the data from the start
// of the program in memory, which starts on a page boundary.  The data
// starts on a page boundary too, so on aarch64 only the first of the two
// instructions (adrp) changes.
fn exec_patch(code_at: i64, data_at: i64) (r: i64)
{
    let i: i64 = 0
    let at: i64 = 0
    let kind: i64 = 0
    let pages: i64 = 0
    mut i = 0
    while i < g_rel_n {
        mut at = code_at + __mem_load(g_rel_off + i * 8)
        mut kind = __mem_load(g_rel_kind + i * 8)
        if kind == 2 {
            if g_isa == ISA_AARCH64 {
                // adrp x19, data: the distance in pages of 4 KiB
                mut pages = (data_at >> 12) - (at >> 12)
                mut r = poke32(g_out + at, 0x90000013 | ((pages & 3) << 29) | (((pages >> 2) & 524287) << 5))
            } else {
                // lea rbx, [rip + distance from the end of the instruction]
                mut r = poke32(g_out + at, data_at - (at + 4))
            }
        }
        mut i = i + 1
    }
    mut r = 0
}

// --- ELF (Linux) ---
//
//   file offset 0     file header and 3 program headers (232 bytes)
//   file offset 232   the code
//   next 4 KiB bound  the data: the globals, then the strings
//
// The program is loaded at 4 MiB.  The headers and the code are one
// segment that can be read and executed.  The data is a second segment
// that can be read and written; in memory it lies 64 KiB further on than
// in the file, so the two segments never share a page, whatever the page
// size (4 KiB to 64 KiB).  Nothing can be written and executed.  A
// program for FreeBSD has one more program header and, between the
// headers and the code, the note it points at (elf_freebsd_note).

// One program header.
fn elf_segment(kind: i64, flags: i64, off: i64, addr: i64, size: i64, align: i64) (r: i64)
{
    mut r = o32(kind)
    mut r = o32(flags)
    mut r = o64(off)
    mut r = o64(addr)
    mut r = o64(addr)
    mut r = o64(size)
    mut r = o64(size)
    mut r = o64(align)
}

fn write_elf_exec(path: i64) (r: i64)
{
    let base: i64 = 0
    let code_at: i64 = 0
    let data_off: i64 = 0
    let data_at: i64 = 0
    let dsize: i64 = 0
    let headers: i64 = 0
    mut base = 4194304
    // the file header (64 bytes), 3 program headers of 56 bytes; for
    // FreeBSD a fourth one and the note of 24 bytes
    mut headers = 3
    mut code_at = 232
    if g_os == OS_FREEBSD {
        mut headers = 4
        mut code_at = 312
    }
    mut dsize = data_size()
    mut data_off = ((code_at + g_code_size + 4095) / 4096) * 4096
    mut data_at = data_off + 65536
    mut g_out = alloc(data_off + dsize + 16)
    mut g_out_pos = 0
    mut r = elf_ident()
    // an executable file for aarch64 (183) or x86-64 (62)
    mut r = o16(2)
    if g_isa == ISA_AARCH64 {
        mut r = o16(183)
    } else {
        mut r = o16(62)
    }
    mut r = o32(1)
    // the entry point, the program headers at 64, no section headers
    mut r = o64(base + code_at + g_entry_off)
    mut r = o64(64)
    mut r = o64(0)
    mut r = o32(0)
    mut r = o16(64)
    mut r = o16(56)
    mut r = o16(headers)
    mut r = o16(64)
    mut r = o16(0)
    mut r = o16(0)
    // PT_LOAD, read and execute: the headers and the code
    mut r = elf_segment(1, 5, 0, base, code_at + g_code_size, 65536)
    // PT_LOAD, read and write: the data
    mut r = elf_segment(1, 6, data_off, base + data_at, dsize, 65536)
    // PT_GNU_STACK, read and write: the stack is not executable
    mut r = elf_segment(0x6474E551, 6, 0, 0, 0, 16)
    if g_os == OS_FREEBSD {
        // PT_NOTE, read: the note behind the program headers
        mut r = elf_segment(4, 4, 288, base + 288, 24, 4)
        mut r = elf_freebsd_note()
    }
    mut r = o_copy(g_code, g_code_size)
    mut g_out_pos = data_off
    mut r = o_data()
    mut r = exec_patch(code_at, data_at)
    mut r = write_exec_file(path, g_out, data_off + dsize)
}

// === SHA-256 ===
// Used for the ad-hoc code signature and the LC_UUID of Mach-O executables
// (the same code as in selfhost/parser.al).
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
        mut g_sha_k = alloc(512)
        mut g_sha_w = alloc(512)
        mut g_sha_h = alloc(64)
        mut g_sha_tail = alloc(128)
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

// === Mach-O executables (macOS, arm64) ===
//
//   file offset 0      mach_header_64 and 13 load commands (808 bytes)
//   file offset 1024   the code
//   next 16 KiB bound  __DATA: the globals, then the strings
//   next 16 KiB bound  __LINKEDIT: symbol table (__mh_execute_header and
//                      _main), string table, ad-hoc code signature
//
// macOS only starts arm64 programs that are dynamic (LC_LOAD_DYLINKER),
// position independent, list libSystem as a dependency (dyld refuses a
// main executable without it), carry an LC_UUID and are code signed.  All
// of that is written here although the program imports no symbol: its
// input and output are system calls, as in the object file.
//
// The signature is the "ad-hoc, linker-signed" kind that ld and
// `codesign -s -` produce: a SuperBlob holding one CodeDirectory, which
// holds a SHA-256 hash for every 4096-byte page of the file up to the
// signature itself.  The numbers of the signature are big-endian.
//
// The file depends on the input alone: the signing identifier is the
// fixed string "a.out" (what ld uses for its default output name) and the
// UUID is made from a hash of the file.
let g_mx_text: i64 = 0      // size of __TEXT: headers and code, whole pages
let g_mx_data: i64 = 0      // size of __DATA, whole pages
let g_mx_sig_off: i64 = 0
let g_mx_sig_size: i64 = 0
let g_mx_nhash: i64 = 0
let g_mx_uuid_pos: i64 = 0

// The 32 bits of v, most significant byte first.
fn o32be(v: i64) (r: i64)
{
    mut r = o8(v >> 24)
    mut r = o8(v >> 16)
    mut r = o8(v >> 8)
    mut r = o8(v)
}

// The string lit in a field of n bytes.
fn o_name(lit: string, n: i64) (r: i64)
{
    let len: i64 = 0
    mut len = str_len(lit)
    mut r = o_copy(lit, len)
    mut g_out_pos = g_out_pos + (n - len)
    mut r = 0
}

fn mx_layout() (r: i64)
{
    mut g_mx_text = ((1024 + g_code_size + 16383) / 16384) * 16384
    mut g_mx_data = ((data_size() + 16383) / 16384) * 16384
    // __LINKEDIT starts with two symbols of 16 bytes and 32 bytes of
    // names; the signature follows and covers everything in front of it.
    mut g_mx_sig_off = g_mx_text + g_mx_data + 64
    mut g_mx_nhash = (g_mx_sig_off + 4095) / 4096
    // SuperBlob header (12) + one index entry (8) + CodeDirectory (88)
    // + the identifier "a.out" with its zero (6) + the page hashes
    mut g_mx_sig_size = 114 + g_mx_nhash * 32
    mut r = 0
}

// LC_SEGMENT_64 (72 bytes) with the header of nsects sections to follow.
fn mx_segment(name: string, addr: i64, size: i64, off: i64, prot: i64, nsects: i64) (r: i64)
{
    let fsize: i64 = 0
    mut fsize = size
    if prot == 0 {
        // __PAGEZERO has no bytes in the file
        mut fsize = 0
    }
    mut r = o32(0x19)
    mut r = o32(72 + nsects * 80)
    mut r = o_name16(name)
    mut r = o64(addr)
    mut r = o64(size)
    mut r = o64(off)
    mut r = o64(fsize)
    mut r = o32(prot)
    mut r = o32(prot)
    mut r = o32(nsects)
    mut r = o32(0)
}

// section_64 (80 bytes): no relocations.  The code is aligned to 4 bytes
// and marked as instructions, the data is aligned to 8 bytes.
fn mx_section(sect: string, seg: string, addr: i64, size: i64, off: i64, code: i64) (r: i64)
{
    mut r = o_name16(sect)
    mut r = o_name16(seg)
    mut r = o64(addr)
    mut r = o64(size)
    mut r = o32(off)
    if code == 1 {
        mut r = o32(2)
    } else {
        mut r = o32(3)
    }
    mut r = o32(0)
    mut r = o32(0)
    if code == 1 {
        // S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS
        mut r = o32(0x80000400)
    } else {
        mut r = o32(0)
    }
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(0)
}

// mach_header_64 and the four segments.  base is the address of __TEXT
// (4 GiB, right above __PAGEZERO).
fn mx_header_segments(base: i64) (r: i64)
{
    let le_size: i64 = 0
    // magic, CPU_TYPE_ARM64, CPU_SUBTYPE_ARM64_ALL, MH_EXECUTE
    mut r = o32(0xFEEDFACF)
    mut r = o32(0x0100000C)
    mut r = o32(0)
    mut r = o32(2)
    // 13 load commands, 776 bytes
    mut r = o32(13)
    mut r = o32(776)
    // MH_NOUNDEFS | MH_DYLDLINK | MH_TWOLEVEL | MH_PIE
    mut r = o32(0x00200085)
    mut r = o32(0)
    mut r = mx_segment("__PAGEZERO", 0, base, 0, 0, 0)
    mut r = mx_segment("__TEXT", base, g_mx_text, 0, 5, 1)
    mut r = mx_section("__text", "__TEXT", base + 1024, g_code_size, 1024, 1)
    mut r = mx_segment("__DATA", base + g_mx_text, g_mx_data, g_mx_text, 3, 1)
    mut r = mx_section("__data", "__DATA", base + g_mx_text, data_size(), g_mx_text, 0)
    // __LINKEDIT (read only): whole pages in memory, its bytes in the file
    mut le_size = 64 + g_mx_sig_size
    mut r = o32(0x19)
    mut r = o32(72)
    mut r = o_name16("__LINKEDIT")
    mut r = o64(base + g_mx_text + g_mx_data)
    mut r = o64(((le_size + 16383) / 16384) * 16384)
    mut r = o64(g_mx_text + g_mx_data)
    mut r = o64(le_size)
    mut r = o32(1)
    mut r = o32(1)
    mut r = o32(0)
    mut r = o32(0)
}

// The load commands that describe __LINKEDIT and tie the program to dyld.
fn mx_dyld_commands() (r: i64)
{
    let i: i64 = 0
    let le_off: i64 = 0
    mut le_off = g_mx_text + g_mx_data
    // LC_DYLD_INFO_ONLY: no rebases, binds or exports
    mut r = o32(0x80000022)
    mut r = o32(48)
    mut i = 0
    while i < 10 {
        mut r = o32(0)
        mut i = i + 1
    }
    // LC_SYMTAB: 2 symbols, 32 bytes of names
    mut r = o32(2)
    mut r = o32(24)
    mut r = o32(le_off)
    mut r = o32(2)
    mut r = o32(le_off + 32)
    mut r = o32(32)
    // LC_DYSYMTAB: no local symbols, 2 defined external, none undefined
    mut r = o32(0xB)
    mut r = o32(80)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(0)
    mut r = o32(2)
    mut r = o32(2)
    mut r = o32(0)
    mut i = 0
    while i < 12 {
        mut r = o32(0)
        mut i = i + 1
    }
    // LC_LOAD_DYLINKER
    mut r = o32(0xE)
    mut r = o32(32)
    mut r = o32(12)
    mut r = o_name("/usr/lib/dyld", 20)
}

// LC_UUID, LC_BUILD_VERSION, LC_MAIN, LC_LOAD_DYLIB, LC_CODE_SIGNATURE.
fn mx_main_commands() (r: i64)
{
    // LC_UUID: mx_uuid fills in the 16 bytes
    mut r = o32(0x1B)
    mut r = o32(24)
    mut g_mx_uuid_pos = g_out_pos
    mut g_out_pos = g_out_pos + 16
    // LC_BUILD_VERSION: platform macOS, minos 11.0, sdk 11.0, no tools
    mut r = o32(0x32)
    mut r = o32(24)
    mut r = o32(1)
    mut r = o32(0x000B0000)
    mut r = o32(0x000B0000)
    mut r = o32(0)
    // LC_MAIN: file offset of the entry point, default stack size
    mut r = o32(0x80000028)
    mut r = o32(24)
    mut r = o64(1024 + g_entry_off)
    mut r = o64(0)
    // LC_LOAD_DYLIB libSystem: name offset, timestamp, current and
    // compatibility version 1.0.0
    mut r = o32(0xC)
    mut r = o32(56)
    mut r = o32(24)
    mut r = o32(2)
    mut r = o32(0x00010000)
    mut r = o32(0x00010000)
    mut r = o_name("/usr/lib/libSystem.B.dylib", 32)
    // LC_CODE_SIGNATURE
    mut r = o32(0x1D)
    mut r = o32(16)
    mut r = o32(g_mx_sig_off)
    mut r = o32(g_mx_sig_size)
}

// One nlist_64 entry: a defined external symbol in section 1.
fn mx_symbol(strx: i64, desc: i64, value: i64) (r: i64)
{
    mut r = o32(strx)
    mut r = o8(0x0F)
    mut r = o8(1)
    mut r = o8(desc)
    mut r = o8(0)
    mut r = o64(value)
}

// The symbol table and the names at the start of __LINKEDIT.
fn mx_symtab(base: i64) (r: i64)
{
    mut g_out_pos = g_mx_text + g_mx_data
    // __mh_execute_header is REFERENCED_DYNAMICALLY (0x10), as ld marks it
    mut r = mx_symbol(2, 0x10, base)
    mut r = mx_symbol(22, 0, base + 1024 + g_entry_off)
    mut r = o8(32)
    mut r = o8(0)
    mut r = o_name("__mh_execute_header", 20)
    mut r = o_name("_main", 6)
    mut r = 0
}

// LC_UUID content: the first 16 bytes of the SHA-256 of everything in
// front of the signature (with the UUID still zero), marked as a version
// 3, variant 1 UUID.
fn mx_uuid() (r: i64)
{
    let digest: i64 = 0
    let i: i64 = 0
    mut digest = alloc(32)
    mut r = sha256(g_out, g_mx_sig_off, digest)
    __byte_store(digest, 6, (__byte_load(digest, 6) & 15) | 48)
    __byte_store(digest, 8, (__byte_load(digest, 8) & 63) | 128)
    mut i = 0
    while i < 16 {
        __byte_store(g_out, g_mx_uuid_pos + i, __byte_load(digest, i))
        mut i = i + 1
    }
    mut r = 0
}

// The ad-hoc code signature at g_mx_sig_off.
fn mx_signature() (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    mut g_out_pos = g_mx_sig_off
    // SuperBlob: CSMAGIC_EMBEDDED_SIGNATURE, length, 1 blob
    mut r = o32be(0xFADE0CC0)
    mut r = o32be(g_mx_sig_size)
    mut r = o32be(1)
    // index entry: CSSLOT_CODEDIRECTORY at offset 20
    mut r = o32be(0)
    mut r = o32be(20)
    // CodeDirectory: magic, length, version 2.4, CS_ADHOC | CS_LINKER_SIGNED
    mut r = o32be(0xFADE0C02)
    mut r = o32be(g_mx_sig_size - 20)
    mut r = o32be(0x00020400)
    mut r = o32be(0x00020002)
    // hashOffset, identOffset, nSpecialSlots, nCodeSlots, codeLimit
    mut r = o32be(94)
    mut r = o32be(88)
    mut r = o32be(0)
    mut r = o32be(g_mx_nhash)
    mut r = o32be(g_mx_sig_off)
    // hashSize 32, hashType SHA-256, platform 0, pageSize 2^12
    mut r = o8(32)
    mut r = o8(2)
    mut r = o8(0)
    mut r = o8(12)
    // spare2, scatterOffset, teamOffset, spare3, codeLimit64
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    // execSegBase 0, execSegLimit = size of __TEXT, execSegFlags =
    // CS_EXECSEG_MAIN_BINARY (fields of 64 bits)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(0)
    mut r = o32be(g_mx_text)
    mut r = o32be(0)
    mut r = o32be(1)
    mut r = o_name("a.out", 6)
    // one hash per page of 4096 bytes; the last page ends at the signature
    mut i = 0
    while i < g_mx_nhash {
        mut n = g_mx_sig_off - i * 4096
        if n > 4096 {
            mut n = 4096
        }
        mut r = sha256(g_out + i * 4096, n, g_out + g_out_pos)
        mut g_out_pos = g_out_pos + 32
        mut i = i + 1
    }
    mut r = 0
}

fn write_macho_exec(path: i64) (r: i64)
{
    let base: i64 = 0
    let total: i64 = 0
    mut base = 1 << 32
    mut r = mx_layout()
    mut total = g_mx_sig_off + g_mx_sig_size
    mut g_out = alloc(total + 16384)
    mut g_out_pos = 0
    mut r = mx_header_segments(base)
    mut r = mx_dyld_commands()
    mut r = mx_main_commands()
    mut g_out_pos = 1024
    mut r = o_copy(g_code, g_code_size)
    mut g_out_pos = g_mx_text
    mut r = o_data()
    mut r = exec_patch(1024, g_mx_text)
    mut r = mx_symtab(base)
    mut r = mx_uuid()
    mut r = mx_signature()
    mut r = write_exec_file(path, g_out, total)
}
