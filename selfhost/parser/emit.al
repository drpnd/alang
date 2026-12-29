// alang self-hosting compiler (selfhost/parser.al): the DFVM output: instructions, builtins and names.
// One of the files that parser.al takes in with import; its header says
// how they go together.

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
    mut r = -1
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
    mut r = da_ch('0' + d)
    mut r = 0
}

// Append a signed decimal number.
fn da_int(v: i64) (r: i64)
{
    if v < 0 {
        mut r = da_ch('-')
        mut r = da_neg_digits(v)
    } else {
        mut r = da_neg_digits(0 - v)
    }
    mut r = 0
}

fn da_hex_digit(d: i64) (r: i64)
{
    if d < 10 {
        mut r = da_ch('0' + d)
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
    mut r = da_ch('"')
    mut i = 0
    mut c = __byte_load(s, 0)
    while c != 0 {
        mut plain = 1
        if c == '"' { mut plain = 0 }
        if c == '\\' { mut plain = 0 }
        if c < ' ' { mut plain = 0 }
        if c > '~' { mut plain = 0 }
        if plain == 1 {
            mut r = da_ch(c)
        } else {
            mut r = da_ch('\\')
            mut esc = 0
            if c == '"' { mut esc = '"' }
            if c == '\\' { mut esc = '\\' }
            if c == '\n' { mut esc = 'n' }
            if c == '\t' { mut esc = 't' }
            if c == '\r' { mut esc = 'r' }
            if esc != 0 {
                mut r = da_ch(esc)
            } else {
                mut r = da_ch('x')
                mut r = da_hex_digit((c >> 4) & 15)
                mut r = da_hex_digit(c & 15)
            }
        }
        mut i = i + 1
        mut c = __byte_load(s, i)
    }
    mut r = da_ch('"')
    mut r = 0
}

// The place of a statement in the text: ".file PATH" when the file is
// not the one named last, then ".line N" when the line is not.  The DFVM
// assembler keeps a table from code addresses to these places in every
// program, and a program that crashes prints the place and the calls that
// led there (dfvm/ASSEMBLY.md, "Lines").  place is a line with its file,
// as ast_line gives it.  The bytecode has no lines.
fn dfvm_line(place: i64) (r: i64)
{
    let ln: i64 = 0
    let fi: i64 = 0
    mut r = 0
    if g_dfvm_text == 1 {
        mut ln = line_of(place)
        mut fi = (place >> 24) + 1
        if ln > 0 {
            if fi != g_da_file {
                mut r = da_str(".file ")
                mut r = da_quoted(file_of(place))
                mut r = da_ch('\n')
                mut g_da_file = fi
                mut g_da_line = 0
            }
            if ln != g_da_line {
                mut r = da_str(".line ")
                mut r = da_int(ln)
                mut r = da_ch('\n')
                mut g_da_line = ln
            }
        }
    }
}

// The assembly name of an instruction.
fn dfvm_mnemonic(op: i64) (r: string)
{
    mut r = "?"
    if op == INS_PUSH_NULL { mut r = "push_null" }
    if op == INS_I64_ADD { mut r = "i64.add" }
    if op == INS_I64_SUB { mut r = "i64.sub" }
    if op == INS_I64_MUL { mut r = "i64.mul" }
    if op == INS_I64_DIV { mut r = "i64.div" }
    if op == INS_I64_REM { mut r = "i64.rem" }
    if op == INS_I64_NEG { mut r = "i64.neg" }
    if op == INS_I64_DIV_U { mut r = "i64.div_u" }
    if op == INS_I64_REM_U { mut r = "i64.rem_u" }
    if op == INS_I64_EQ { mut r = "i64.eq" }
    if op == INS_I64_NE { mut r = "i64.ne" }
    if op == INS_I64_LT { mut r = "i64.lt" }
    if op == INS_I64_LE { mut r = "i64.le" }
    if op == INS_I64_GT { mut r = "i64.gt" }
    if op == INS_I64_GE { mut r = "i64.ge" }
    if op == INS_I64_LT_U { mut r = "i64.lt_u" }
    if op == INS_I64_LE_U { mut r = "i64.le_u" }
    if op == INS_I64_AND { mut r = "i64.and" }
    if op == INS_I64_OR { mut r = "i64.or" }
    if op == INS_I64_XOR { mut r = "i64.xor" }
    if op == INS_I64_EQZ { mut r = "i64.eqz" }
    if op == INS_I64_SHL { mut r = "i64.shl" }
    if op == INS_I64_SHR { mut r = "i64.shr" }
    if op == INS_I64_SHR_U { mut r = "i64.shr_u" }
    if op == INS_PUSH_LOCAL { mut r = "push_local" }
    if op == INS_POP_LOCAL { mut r = "pop_local" }
    if op == INS_PUSH_GLOBAL { mut r = "push_global" }
    if op == INS_POP_GLOBAL { mut r = "pop_global" }
    if op == INS_POP { mut r = "pop" }
    if op == INS_BR { mut r = "br" }
    if op == INS_BR_IF { mut r = "br_if" }
    if op == INS_BR_IFZ { mut r = "br_ifz" }
    if op == INS_RET { mut r = "ret" }
    if op == INS_RET2 { mut r = "ret2" }
    if op == INS_PUSH_RET2 { mut r = "push_ret2" }
    if op == INS_RETN { mut r = "retn" }
    if op == INS_PUSH_RETN { mut r = "push_retn" }
    if op == INS_YIELD { mut r = "yield" }
    if op == INS_CORO_RET { mut r = "coro_ret" }
    if op == INS_HALT { mut r = "halt" }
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
    mut r = bi_asm(BI_PRINTLN_I64, "println_i64", -1, 0)
    mut r = bi_asm(BI_PRINT_I64, "print_i64", -1, 0)
    mut r = bi_asm(BI_UNKNOWN, "unknown", -1, 0)
    mut r = bi_asm(BI_PRINTLN_STR, "println_str", -1, 0)
    mut r = bi_also(BI_PRINTLN_STR, "__print_str_ln")
    mut r = bi(BI_PRINT_STR, "__print_str", -1, 0)
    mut r = bi(BI_FADD, "__fadd", -1, 1)
    mut r = bi(BI_FSUB, "__fsub", -1, 1)
    mut r = bi(BI_FMUL, "__fmul", -1, 1)
    mut r = bi(BI_FDIV, "__fdiv", -1, 1)
    mut r = bi(BI_F2I, "__f2i", -1, 0)
    mut r = bi(BI_I2F, "__i2f", -1, 1)
    mut r = bi(BI_FPRINT, "__fprint", -1, 0)
    mut r = bi_asm(BI_MAKE_F64, "make_f64", -1, 0)
    mut r = bi(BI_CORO_CREATE, "__coro_create", -1, 0)
    mut r = bi(BI_CORO_RESUME, "__coro_resume", -1, 0)
    mut r = bi(BI_CORO_DONE, "__coro_done", -1, 0)
    mut r = bi(BI_CHAN_CREATE, "__chan_create", -1, 0)
    mut r = bi(BI_CHAN_SEND, "__chan_send", -1, 0)
    mut r = bi(BI_CHAN_RECV, "__chan_recv", -1, 0)
    mut r = bi(BI_SCHED_CREATE, "__sched_create", -1, 0)
    mut r = bi(BI_SCHED_SPAWN, "__sched_spawn", -1, 0)
    mut r = bi(BI_SCHED_RUN, "__sched_run", -1, 0)
    mut r = bi(BI_CHAN_SEND_B, "__chan_send_b", -1, 0)
    mut r = bi(BI_CHAN_RECV_B, "__chan_recv_b", -1, 0)
    mut r = bi(BI_STR_FMT_INT, "__str_fmt_int", -1, 0)
    mut r = bi(BI_STR_CAT, "__str_cat", -1, 0)
    mut r = bi(BI_STR_CMP, "__str_cmp", -1, 0)
    mut r = bi(BI_STR_LEN, "__str_len", -1, 0)
    mut r = bi(BI_STR_EQ, "__str_eq", -1, 0)
    mut r = bi(BI_STR_AT, "__str_at", -1, 0)
    // alloc is memory of any size, from the heap up to 32768 bytes
    // (dfvm_rt.al, "The heap"); os_alloc is whole pages of the kernel,
    // and os_release gives them back
    mut r = bi_asm(BI_ALLOC, "alloc", -1, 0)
    mut r = bi_also(BI_ALLOC, "__malloc")
    mut r = bi(BI_OS_ALLOC, "__os_alloc", 1, 0)
    mut r = bi(BI_OS_RELEASE, "__os_release", 2, 0)
    // the arenas of region blocks (dfvm_rt.al): a new one, a piece of
    // one, all of one given back, a new string moved into one
    mut r = bi(BI_ARENA_NEW, "__arena_new", 0, 0)
    mut r = bi(BI_ARENA_TAKE, "__arena_take", 2, 0)
    mut r = bi(BI_ARENA_FREE, "__arena_free", 1, 0)
    mut r = bi(BI_ARENA_STR, "__arena_str", 2, 0)
    // what the runtime of DFVM machine code (dfvm_rt.al) builds
    // coroutines from; __coro_port(c) is the port of the last __yield_to
    // of c
    mut r = bi(BI_CORO_SELF, "__coro_self", -1, 0)
    mut r = bi(BI_CORO_SWITCH, "__coro_switch", -1, 0)
    mut r = bi(BI_YIELD_TO, "__yield_to", -1, 0)
    mut r = bi(BI_CORO_PORT, "__coro_port", -1, 0)
    // memory in the frame of the function
    mut r = bi(BI_ALLOCA, "__alloca", -1, 0)
    // From 37 on: memory given back to the kernel, prefetch, the region
    // and slab allocators and the floats of 4 and 2 bytes in memory.
    mut r = bi(BI_RELEASE, "__release", 2, 0)
    mut r = bi(BI_PREFETCH, "__prefetch", 1, 0)
    mut r = bi(BI_REGION_CREATE, "__region_create", 1, 0)
    mut r = bi(BI_REGION_ALLOC, "__region_alloc", 2, 0)
    mut r = bi(BI_REGION_RESET, "__region_reset", 1, 0)
    mut r = bi(BI_REGION_DESTROY, "__region_destroy", 1, 0)
    mut r = bi(BI_SLAB_CREATE, "__slab_create", 3, 0)
    mut r = bi(BI_SLAB_ALLOC, "__slab_alloc", 1, 0)
    mut r = bi(BI_SLAB_FREE, "__slab_free", 2, 0)
    mut r = bi(BI_SLAB_DESTROY, "__slab_destroy", 1, 0)
    mut r = bi(BI_MEM_LOAD_F32, "__mem_load_f32", 1, 1)
    mut r = bi(BI_MEM_STORE_F32, "__mem_store_f32", 2, 0)
    mut r = bi(BI_MEM_LOAD_BF16, "__mem_load_bf16", 1, 1)
    // From 50 on: the system calls by name and the numbers of the target.
    // The DFVM assembler knows how each system makes them
    // (selfhost/dfvm_as.al, "The systems"); this compiler knows their
    // names only, so the DFVM assembly of a program is the same for every
    // system.
    mut r = bi(BI_OS_READ, "__os_read", 3, 0)
    mut r = bi(BI_OS_WRITE, "__os_write", 3, 0)
    mut r = bi(BI_OS_OPEN, "__os_open", 2, 0)
    mut r = bi(BI_OS_CREATE, "__os_create", 2, 0)
    mut r = bi(BI_OS_CLOSE, "__os_close", 1, 0)
    mut r = bi_also(BI_OS_CLOSE, "__socket_close")
    mut r = bi(BI_OS_UNLINK, "__os_unlink", 1, 0)
    mut r = bi(BI_OS_EXIT, "__os_exit", 1, 0)
    mut r = bi(BI_OS_MPROTECT, "__os_mprotect", 3, 0)
    mut r = bi(BI_OS_SEEK, "__os_seek", 3, 0)
    mut r = bi(BI_SOCKET_CREATE, "__socket_create", 3, 0)
    mut r = bi(BI_SOCKET_BIND, "__socket_bind", 3, 0)
    mut r = bi(BI_SOCKET_LISTEN, "__socket_listen", 2, 0)
    mut r = bi(BI_SOCKET_ACCEPT, "__socket_accept", 1, 0)
    mut r = bi(BI_SOCKET_CONNECT, "__socket_connect", 3, 0)
    mut r = bi(BI_SOCKET_SEND, "__socket_send", 4, 0)
    mut r = bi(BI_SOCKET_RECV, "__socket_recv", 4, 0)
    mut r = bi(BI_SOCKET_SETSOCKOPT, "__socket_setsockopt", 5, 0)
    mut r = bi(BI_SOCKET_GETSOCKOPT, "__socket_getsockopt", 5, 0)
    mut r = bi(BI_SOCKET_INET, "__socket_inet", 0, 0)
    mut r = bi_asm(BI_OS_POLL, "os_poll", 3, 0)
    mut r = bi_also(BI_OS_POLL, "__poll")
    mut r = bi_asm(BI_OS_SET_NONBLOCK, "os_set_nonblock", 1, 0)
    mut r = bi_also(BI_OS_SET_NONBLOCK, "__fcntl_set_nonblock")
    mut r = bi(BI_TARGET_OS, "__target_os", 0, 0)
    mut r = bi(BI_TARGET_CPU, "__target_cpu", 0, 0)
    mut r = bi(BI_TARGET_HAS, "__target_has", 0, 0)
    mut r = bi(BI_CHAN_LEN, "__chan_len", 1, 0)
    mut r = bi(BI_OS_MAP_FILE, "__os_map_file", 2, 0)
    mut r = bi(BI_CLOCK_NS, "__clock_ns", 0, 0)
    mut r = bi(BI_SOCKET_PAIR, "__socket_pair", 4, 0)
    mut r = bi(BI_SOCKET_PEERNAME, "__socket_peername", 3, 0)
    // a datagram to an address, and one with the address it came from
    mut r = bi(BI_SOCKET_SENDTO, "__socket_sendto", 6, 0)
    mut r = bi(BI_SOCKET_RECVFROM, "__socket_recvfrom", 6, 0)
    mut r = bi(BI_MEM_GROW, "__mem_grow", 1, 0)
    // 169 to 173, system calls by name as well: the time of day, random
    // bytes of the kernel, a file to the disk, the size of a file, what
    // the program has used; 174 to 176 are made of them in dfvm_rt.al:
    // nanoseconds since 1970, random bytes of any number, the most
    // memory the program has held
    mut r = bi(BI_OS_TIME, "__os_time", 1, 0)
    mut r = bi(BI_OS_ENTROPY, "__os_entropy", 2, 0)
    mut r = bi(BI_OS_SYNC, "__os_sync", 1, 0)
    mut r = bi(BI_OS_TRUNCATE, "__os_truncate", 2, 0)
    mut r = bi(BI_OS_RUSAGE, "__os_rusage", 1, 0)
    mut r = bi(BI_TIME_NS, "__time_ns", 0, 0)
    mut r = bi(BI_RANDOM, "__random", 2, 0)
    mut r = bi(BI_MEM_PEAK, "__mem_peak", 0, 0)
    // 177 to 180: processes, system calls by name too: a new process,
    // another program in it, the wait for its end, a file in place of
    // another
    mut r = bi(BI_OS_FORK, "__os_fork", 0, 0)
    mut r = bi(BI_OS_EXEC, "__os_exec", 3, 0)
    mut r = bi(BI_OS_WAIT, "__os_wait", 2, 0)
    mut r = bi(BI_OS_DUP2, "__os_dup2", 2, 0)
    // 192 and 193: the number of the process, and what the kernel of
    // macOS counts for one (lib/perf.al reads the instructions and the
    // cycles of the processor there)
    mut r = bi(BI_OS_GETPID, "__os_getpid", 0, 0)
    mut r = bi(BI_OS_PROC_USAGE, "__os_proc_usage", 2, 0)
    // 194 to 199: directories and files, system calls by name too: a new
    // directory, a new name, an empty directory taken away, the entries
    // of one, a file that must be new, a lock on a file
    mut r = bi(BI_OS_MKDIR, "__os_mkdir", 2, 0)
    mut r = bi(BI_OS_RENAME, "__os_rename", 2, 0)
    mut r = bi(BI_OS_RMDIR, "__os_rmdir", 1, 0)
    mut r = bi(BI_OS_READDIR, "__os_readdir", 4, 0)
    mut r = bi(BI_OS_CREATE_NEW, "__os_create_new", 2, 0)
    mut r = bi(BI_OS_FLOCK, "__os_flock", 2, 0)
    mut r = bi(BI_OS_GETUID, "__os_getuid", 0, 0)
    mut r = bi(BI_OS_GETGID, "__os_getgid", 0, 0)
    mut r = bi(BI_OS_SETSID, "__os_setsid", 0, 0)
    mut r = bi(BI_OS_KILL, "__os_kill", 2, 0)
    mut r = bi(BI_OS_CHDIR, "__os_chdir", 1, 0)
    mut r = bi(BI_OS_GETRLIMIT, "__os_getrlimit", 2, 0)
    mut r = bi(BI_OS_SETITIMER, "__os_setitimer", 3, 0)
    mut r = bi(BI_OS_FCNTL, "__os_fcntl", 3, 0)
    mut r = bi(BI_OS_IOCTL, "__os_ioctl", 3, 0)
    mut r = bi(BI_OS_LINK, "__os_link", 2, 0)
    mut r = bi(BI_OS_FSTAT, "__os_fstat", 2, 0)
    mut r = bi(BI_OS_WAIT_TRY, "__os_wait_try", 2, 0)
    mut r = bi(BI_OS_UNMOUNT, "__os_unmount", 2, 0)
    mut r = bi(BI_OS_SIGMASK, "__os_sigmask", 3, 0)
    mut r = bi(BI_SOCKET_SHUTDOWN, "__socket_shutdown", 2, 0)
    mut r = bi(BI_SOCKET_SENDMSG, "__socket_sendmsg", 3, 0)
    mut r = bi(BI_SOCKET_RECVMSG, "__socket_recvmsg", 3, 0)
    // From 80 on: atomic memory, threads and the parallel loop
    // (dfvm/ASSEMBLY.md, "Threads and atomics").  __thread_start and
    // __rt_data are for the runtime of DFVM machine code (dfvm_rt.al).
    mut r = bi(BI_ATOMIC_LOAD, "__atomic_load", 1, 0)
    mut r = bi(BI_ATOMIC_STORE, "__atomic_store", 2, 0)
    mut r = bi(BI_ATOMIC_ADD, "__atomic_add", 2, 0)
    mut r = bi(BI_ATOMIC_CAS, "__atomic_cas", 3, 0)
    mut r = bi(BI_ATOMIC_SWAP, "__atomic_swap", 2, 0)
    mut r = bi(BI_FENCE, "__fence", 0, 0)
    mut r = bi(BI_THREAD_SPAWN, "__thread_spawn", 2, 0)
    mut r = bi(BI_THREAD_WAIT, "__thread_wait", 2, 0)
    mut r = bi(BI_THREAD_WAKE, "__thread_wake", 2, 0)
    mut r = bi(BI_THREAD_YIELD, "__thread_yield", 0, 0)
    mut r = bi(BI_CPU_COUNT, "__cpu_count", 0, 0)
    mut r = bi(BI_PAR_FOR, "__par_for", 3, 0)
    mut r = bi(BI_PAR_WORKERS, "__par_workers", 0, 0)
    mut r = bi(BI_PAR_SET_WORKERS, "__par_set_workers", 1, 0)
    mut r = bi(BI_CHAN_CLOSE, "__chan_close", 1, 0)
    // 168: the memory of a channel given back (dfvm_rt.al, rt_chan_free)
    mut r = bi(BI_CHAN_FREE, "__chan_free", 1, 0)
    mut r = bi(BI_CHAN_CAN_RECV, "__chan_can_recv", 1, 0)
    mut r = bi(BI_CHAN_WAIT_RECV, "__chan_wait_recv", 1, 0)
    mut r = bi(BI_ALLOC_RECORD, "__alloc_record", 1, 0)
    mut r = bi(BI_THREAD_START, "__thread_start", 1, 0)
    mut r = bi(BI_RT_DATA, "__rt_data", 0, 0)
    // From 100 on: the square root of a float and the vector kernels,
    // which are loops over floats in memory that the DFVM assembler
    // writes with the vector instructions of the processor
    // (dfvm/ASSEMBLY.md, "Vector kernels").
    mut r = bi(BI_FSQRT, "__fsqrt", 1, 1)
    mut r = bi(BI_VEC_DOT_F32, "__vec_dot_f32", 3, 1)
    mut r = bi(BI_VEC_DOT_BF16_F32, "__vec_dot_bf16_f32", 3, 1)
    mut r = bi(BI_VEC_SUM_F32, "__vec_sum_f32", 2, 1)
    mut r = bi(BI_VEC_SUMSQ_F32, "__vec_sumsq_f32", 2, 1)
    mut r = bi(BI_VEC_MAX_F32, "__vec_max_f32", 2, 1)
    mut r = bi(BI_VEC_ARGMAX_F32, "__vec_argmax_f32", 2, 0)
    mut r = bi(BI_VEC_ADD_F32, "__vec_add_f32", 4, 0)
    mut r = bi(BI_VEC_SUB_F32, "__vec_sub_f32", 4, 0)
    mut r = bi(BI_VEC_MUL_F32, "__vec_mul_f32", 4, 0)
    mut r = bi(BI_VEC_SCALE_F32, "__vec_scale_f32", 4, 0)
    mut r = bi(BI_VEC_AXPY_F32, "__vec_axpy_f32", 4, 0)
    mut r = bi(BI_VEC_SQRT_F32, "__vec_sqrt_f32", 3, 0)
    mut r = bi(BI_VEC_BF16_TO_F32, "__vec_bf16_to_f32", 3, 0)
    mut r = bi(BI_VEC_FILL_F32, "__vec_fill_f32", 3, 0)
    mut r = bi(BI_VEC_MATVEC_BF16_F32, "__vec_matvec_bf16_f32", 5, 0)
    mut r = bi(BI_VEC_EXP_F32, "__vec_exp_f32", 3, 0)
    mut r = bi(BI_VEC_TANH_F32, "__vec_tanh_f32", 3, 0)
    mut r = bi(BI_VEC_GELU_TANH_F32, "__vec_gelu_tanh_f32", 3, 0)
    mut r = bi(BI_VEC_F32_TO_Q8, "__vec_f32_to_q8", 3, 0)
    mut r = bi(BI_VEC_BF16_TO_Q8, "__vec_bf16_to_q8", 3, 0)
    mut r = bi(BI_VEC_MATVEC_Q8, "__vec_matvec_q8", 5, 0)
    mut r = bi(BI_VEC_F32_TO_Q8K, "__vec_f32_to_q8k", 3, 0)
    mut r = bi(BI_VEC_MATVEC_Q4K, "__vec_matvec_q4k", 5, 0)
    mut r = bi(BI_VEC_MATVEC_Q6K, "__vec_matvec_q6k", 5, 0)
    mut r = bi(BI_VEC_MATVEC_Q4_0, "__vec_matvec_q4_0", 5, 0)
    // 140: the workers of a scheduler; 141 to 144: rounding to f32, the
    // message of a failed check of a slice index, waiting for a
    // descriptor, a value from a channel if there is one
    mut r = bi(BI_SCHED_SET_WORKERS, "__sched_set_workers", 2, 0)
    mut r = bi(BI_F32_ROUND, "__f32_round", 1, 2)
    mut r = bi(BI_BOUNDS_FAIL, "__bounds_fail", 4, 0)
    mut r = bi(BI_IO_WAIT, "__io_wait", 2, 0)
    // 183: waiting for a descriptor until a time of clock_ns
    mut r = bi(BI_IO_WAIT_UNTIL, "__io_wait_until", 3, 0)
    // 184: the hash of the bytes of a string (__hash of a string)
    mut r = bi(BI_HASH_STR, "__hash_str", 1, 0)
    // 185, 186: a place to come back to from a failure, and the way back
    // (setjmp and longjmp; lib/graph.al and the scheduler)
    mut r = bi(BI_CATCH_SET, "__catch_set", 1, 0)
    mut r = bi(BI_CATCH_JUMP, "__catch_jump", 2, 0)
    // select (=== Select ===; dfvm_rt.al, "select")
    mut r = bi(BI_SELECT, "__select", 1, 0)
    mut r = bi(BI_SELECT_TRY, "__select_try", 1, 0)
    // 189 to 191: the bits of a whole number counted (popcount, clz, ctz)
    mut r = bi(BI_POPCOUNT, "__popcount", 1, 0)
    mut r = bi(BI_CLZ, "__clz", 1, 0)
    mut r = bi(BI_CTZ, "__ctz", 1, 0)
    mut r = bi(BI_CHAN_TAKE, "__chan_take", 1, 0)
    mut r = bi(BI_CHAN_SEND_N, "__chan_send_n", 3, 0)
    mut r = bi(BI_CHAN_RECV_N, "__chan_recv_n", 3, 0)
    // memory for one small thing (dfvm_rt.al, "The heap")
    mut r = bi(BI_HEAP_ALLOC, "__heap_alloc", 1, 0)
    mut r = bi(BI_HEAP_FREE, "__heap_free", 2, 0)
    // 145 and 146: a u64 to a float and back; 147: print and println of
    // a float or a u64, with what it is (dfvm_print_kind); 148 to 150:
    // the text of one as a string
    mut r = bi_asm(BI_U2F, "u2f", 1, 1)
    mut r = bi_asm(BI_F2U, "f2u", 1, 0)
    mut r = bi_asm(BI_PRINT_NUM, "print_num", 2, 0)
    mut r = bi(BI_STR_FMT_U64, "__str_fmt_u64", 1, 0)
    mut r = bi(BI_STR_FMT_F64, "__str_fmt_f64", 1, 0)
    mut r = bi(BI_STR_FMT_F32, "__str_fmt_f32", 1, 0)
    // the comparisons of floats: 1 or 0
    mut r = bi_asm(BI_FLT, "flt", 2, 0)
    mut r = bi_asm(BI_FLE, "fle", 2, 0)
    mut r = bi_asm(BI_FGT, "fgt", 2, 0)
    mut r = bi_asm(BI_FGE, "fge", 2, 0)
    mut r = bi_asm(BI_FEQ, "feq", 2, 0)
    // no code: the bits of an f64, and the f64 with these bits
    mut r = bi(BI_F64_BITS, "__f64_bits", 1, 0)
    mut r = bi(BI_F64_FROM_BITS, "__f64_from_bits", 1, 1)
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
        mut r = da_ch('\n')
    } else {
        mut r = dfvm_byte(g_dfvm, op)
    }
    mut r = 0
}

// retn N and push_retn K (INS_RETN and INS_PUSH_RETN, with one byte).
fn dfvm_ins_n(op: i64, n: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        if op == INS_RETN { mut r = da_ins_start("retn ") } else { mut r = da_ins_start("push_retn ") }
        mut r = da_int(n)
        mut r = da_ch('\n')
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
        mut r = da_ch('\n')
    } else {
        mut r = dfvm_byte(g_dfvm, INS_PUSH_I64)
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
        mut r = da_ch('\n')
    } else {
        mut soff = dfvm_str_add(s)
        mut r = dfvm_byte(g_dfvm, INS_PUSH_STR)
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
        mut r = da_ch(' ')
        if op >= INS_PUSH_GLOBAL {
            mut r = da_ch('@')
        }
        mut r = da_str(name)
        mut r = da_ch('\n')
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
        if op < INS_PUSH_GLOBAL {
            mut cap = var_cap_lookup(name)
        }
    }
    if cap == 0 {
        mut r = dfvm_ins_slot_raw(op, slot, name)
    } else {
        if op == INS_POP_LOCAL {
            mut r = dfvm_ins_slot_raw(INS_POP_LOCAL, slot, name)
        }
        mut r = dfvm_ins_slot_raw(INS_PUSH_LOCAL, g_dfvm_env_off, "__dfvm_env")
        mut r = dfvm_ins_i64(cap)
        mut r = dfvm_ins(INS_I64_ADD)
        if op == INS_POP_LOCAL {
            mut r = dfvm_ins_slot_raw(INS_PUSH_LOCAL, slot, name)
            mut r = dfvm_ins_mem(1, MT_I64)
        } else {
            mut r = dfvm_ins_mem(0, MT_I64)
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
        mut r = da_ch(' ')
        mut r = da_int(nargs)
        mut r = da_ch('\n')
    } else {
        mut r = dfvm_byte(g_dfvm, INS_CALL)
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
        mut r = da_ch(' ')
        mut r = da_int(nargs)
        mut r = da_ch('\n')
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
        mut r = da_ch(' ')
        mut r = da_int(nargs)
        mut r = da_ch('\n')
    } else if bid == BI_TARGET_HAS {
        // bytecode calls no extern fn: what they need is none of it, as
        // dfvm-as makes of the text (needs_pass)
        mut r = dfvm_ins_str("")
    } else {
        mut r = dfvm_byte(g_dfvm, INS_CALL_BUILTIN)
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
        mut r = da_ch('\n')
    } else {
        mut r = dfvm_byte(g_dfvm, INS_CALL_PTR)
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
        mut r = da_ch('\n')
    } else {
        mut r = dfvm_byte(g_dfvm, INS_LOAD + store)
        mut r = dfvm_byte(g_dfvm, ty)
        mut r = dfvm_u32(g_dfvm, 0)
    }
    mut r = 0
}

// The name of the load (store 0) or store (store 1) of the type ty in
// memory (MT_...).  A store of i32 and u32 is the same, and so are those
// of i16 and u16 and of i8 and u8.
fn dfvm_mem_name(store: i64, ty: i64) (r: string)
{
    if store == 0 {
        mut r = "i64.load"
        if ty == MT_I32 { mut r = "i64.load32_s" }
        if ty == MT_I16 { mut r = "i64.load16_s" }
        if ty == MT_I8 { mut r = "i64.load8_s" }
        if ty == MT_U32 { mut r = "i64.load32_u" }
        if ty == MT_U16 { mut r = "i64.load16_u" }
        if ty == MT_U8 { mut r = "i64.load8_u" }
        if ty == MT_F32 { mut r = "f32.load" }
        if ty == MT_BF16 { mut r = "bf16.load" }
    } else {
        mut r = "i64.store"
        if ty == MT_I32 { mut r = "i64.store32" }
        if ty == MT_I16 { mut r = "i64.store16" }
        if ty == MT_U8 { mut r = "i64.store8" }
        if ty == MT_F32 { mut r = "f32.store" }
        if ty == MT_BF16 { mut r = "bf16.store" }
    }
}

// syscall NARGS: a system call of the host.  The call number is on the
// stack below the arguments (bytecode SYSCALL_RAW, 99).
fn dfvm_ins_syscall(nargs: i64) (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_ins_start("syscall ")
        mut r = da_int(nargs)
        mut r = da_ch('\n')
    } else {
        mut r = dfvm_byte(g_dfvm, INS_SYSCALL)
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
        mut r = da_ch('\n')
    } else {
        mut r = dfvm_byte(g_dfvm, INS_PUSH_I64)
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
        mut r = da_ch('\n')
    } else {
        mut r = dfvm_byte(g_dfvm, INS_PUSH_I64)
        mut r = dfvm_i64(g_dfvm, code_off)
    }
    mut r = 0
}

// Write the label "L<id>:" on its own line.
fn da_label_line(id: i64) (r: i64)
{
    mut r = da_ch('L')
    mut r = da_int(id)
    mut r = da_ch(':')
    mut r = da_ch('\n')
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
        mut r = da_ch('\n')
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
        mut r = da_ch('\n')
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
        mut r = da_ch('\n')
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
        mut r = da_ch('\n')
    }
    mut r = 0
}

fn dfvm_func_end() (r: i64)
{
    if g_dfvm_text == 1 {
        mut r = da_str(".endfunc")
        mut r = da_ch('\n')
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
        mut r = da_ch(' ')
        mut r = da_str(name)
        if code_is_vec(c) == 1 {
            mut r = da_str(": ")
            mut r = da_str(vec_code_name(c))
        } else {
            mut r = da_str(": i64")
        }
        mut r = da_ch('\n')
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
    mut r = da_ch('\n')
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
        mut p = ast_b(nd)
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
        mut list = ast_b(list)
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
        mut nd = ast_a(list)
        if nd > 0 {
            mut nm = ast_val(nd)
            mut h = str_hash_raw(nm) & (g_fnt_size - 1)
            mut done = 0
            while done == 0 {
                if __mem_load(g_fnt_key + h * 8) == 0 {
                    __mem_store(g_fnt_key + h * 8, nm)
                    __mem_store(g_fnt_node + h * 8, nd)
                    mut done = 1
                } else if my_str_eq(__mem_load(g_fnt_key + h * 8), nm) == 1 {
                    mut r = error_at(__mem_load(g_ast_line + nd * 8), "defined twice", nm)
                    __mem_store(g_fnt_node + h * 8, 0)
                    mut done = 1
                } else {
                    mut h = (h + 1) & (g_fnt_size - 1)
                }
            }
        }
        mut list = ast_b(list)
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
    } else if nd > 0 {
        // a node that the code generator has made
        mut k = ast_kind(nd)
        mut v = ast_val(nd)
        if k == ND_FLOAT {
            mut f = 3
        }
        if k == ND_IDENT {
            mut f = dfvm_name_type(v)
        }
        if k == ND_BINOP {
            if dfvm_float_op(v) > 0 {
                mut f = dfvm_join(dfvm_type(ast_a(nd)), dfvm_type(ast_b(nd)))
            }
            if v == '^' && g_dfvm_kern == 1 {
                // a ^ b of vectors
                mut f = dfvm_join(dfvm_type(ast_a(nd)), dfvm_type(ast_b(nd)))
                if code_is_vec(f) == 0 { mut f = 0 }
            }
        }
        if k == ND_CALL {
            mut f = dfvm_ktype(v, ast_a(nd))
        }
        if f < 0 {
            mut f = 0
            if __byte_load(v, 0) == '_' {
                if __byte_load(v, 1) == '_' {
                    mut f = bi_type(v)
                    if my_str_eq(v, "__call_fn") == 1 {
                        mut f = dfvm_value_fret(dfvm_arg_node(ast_a(nd), 0))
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
        if k == ND_UNOP {
            if v == '-' {
                mut f = dfvm_type(ast_a(nd))
            }
        }
        // s[i] of a slice: the type of its elements as a value
        if k == ND_INDEX {
            mut f = dfvm_type(ast_a(nd))
            if code_is_slice(f) == 1 {
                mut f = slice_elem_code(f)
            } else {
                mut f = 0
            }
        }
        // make([T], n) and view([T], a, n) have the type they name, a
        // part s[a..b] that of s
        if k == ND_MAKE_SLICE { mut f = v }
        if k == ND_VIEW { mut f = v }
        if k == ND_SLICE_LIT { mut f = v }
        if k == ND_SUBSLICE { mut f = dfvm_type(ast_a(nd)) }
        if k == ND_CONV { mut f = type_code(v) }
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
        if ast_kind(nd) == ND_IDENT {
            mut r = var_fret_lookup(ast_val(nd))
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
            mut r = dfvm_ins_builtin(BI_U2F, 1)
            mut r = 1
        }
    }
}

// The conversion of a value of type code t on the stack to type code dst.
fn dfvm_conv_code(dst: i64, t: i64) (r: i64)
{
    if dst == 0 {
        if code_is_float(t) == 1 {
            mut r = dfvm_ins_builtin(BI_F2I, 1)
        }
    }
    if dst == 1 {
        if t == 0 {
            mut r = dfvm_ins_builtin(BI_I2F, 1)
        }
    }
    if dst == 2 {
        if t == 0 {
            mut r = dfvm_ins_builtin(BI_I2F, 1)
        }
        if t != 2 {
            mut r = dfvm_ins_builtin(BI_F32_ROUND, 1)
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
    mut k = ast_kind(nd)
    mut done = 0
    // a vector (in a kernel fn): a number goes into every lane
    if code_is_vec(sw) == 1 {
        mut r = dfvm_vtop(nd, sw)
        mut done = 1
        mut sw = -1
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
        mut sw = -1
    }
    if sw == 2 {
        if t == 3 {
            if k == ND_FLOAT {
                if ast_a(nd) == -1 {
                    mut r = error_at(ast_line(nd), "a float literal too large for an f32", 0)
                }
                mut r = dfvm_ins_i64(ast_a(nd))
                mut done = 1
            }
            if k == ND_BINOP {
                mut done = dfvm_float_arith(ast_val(nd), ast_a(nd), ast_b(nd), 2)
            }
            if k == ND_UNOP {
                mut r = dfvm_expr_to(ast_a(nd), 2)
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
    mut r = dfvm_ins(INS_I64_XOR)
}

// The float builtin for the operator op (+ - * /), 0 for any other
// operator.
fn dfvm_float_op(op: i64) (r: i64)
{
    mut r = 0
    if op == '+' { mut r = BI_FADD }
    if op == '-' { mut r = BI_FSUB }
    if op == '*' { mut r = BI_FMUL }
    if op == '/' { mut r = BI_FDIV }
}

// The builtin for the float comparison op (a != b is the opposite of
// a == b), 0 for any other operator.
fn dfvm_float_cmp(op: i64) (r: i64)
{
    mut r = 0
    if op == '<' { mut r = BI_FLT }
    if op == OP_LE { mut r = BI_FLE }
    if op == '>' { mut r = BI_FGT }
    if op == OP_GE { mut r = BI_FGE }
    if op == OP_EQ || op == OP_NE { mut r = BI_FEQ }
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
                    mut r = dfvm_ins_builtin(BI_F32_ROUND, 1)
                }
            } else {
                mut r = dfvm_ins_builtin(dfvm_float_cmp(op), 2)
                if op == OP_NE { mut r = dfvm_ins(INS_I64_EQZ) }
            }
            mut done = 1
        }
    }
    mut r = done
}
