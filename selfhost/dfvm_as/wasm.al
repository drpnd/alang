// DFVM assembler (selfhost/dfvm_as.al): WebAssembly modules.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === WebAssembly ===
//
// --target=web writes a WebAssembly module: the program for a browser (or
// any other host that runs WebAssembly).  dfvm/ASSEMBLY.md, "The web",
// describes the module from the outside.  How the code is made:
//
//   - A DFVM function is a WebAssembly function whose parameters and one
//     result are i64.  Its slots are locals.  The operand stack of the
//     DFVM is the stack of WebAssembly between two labels; what lies on it
//     at a label or a branch waits in locals of its own (the stack
//     locals, one for each depth), because a WebAssembly block cannot
//     see the values below it.
//   - A global is a mutable global of the module.  An address is a number
//     of 32 bits: the upper half of the i64 is ignored.
//   - A function value is the number of the function in the table of the
//     module, from 1 on.
//   - WebAssembly has no branch to a label, only out of a block (forward)
//     and to the head of a loop (back).  wa_shape puts the blocks and
//     loops around the labels.  Where a branch enters a loop from the
//     side that is not possible; then, and in every coroutine, the code
//     is a loop around a table of its labels (br_table), and a branch
//     back sets the number of the label and goes round the loop.
//   - A coroutine is a function without parameters.  Global number 1 of
//     the module holds its frame, which is laid out as for machine code
//     (see "Coroutines"), except that +0 is the number of the label where
//     it goes on and +8 its function value.
//   - A function of the host has a small function in front of it (a
//     shim) that turns the 64-bit words of the DFVM into the types of the
//     declaration, and an exported function has one for the other way.
//
// A module holds only the functions that can be reached from main and the
// exported functions.  So phase 2 runs twice: the first run (g_w_dry 1)
// notes which function uses which, the second writes the code.

// 1 when the output is a WebAssembly module.
fn is_web() (r: i64)
{
    mut r = 0
    if g_isa == ISA_WASM {
        if g_fmt >= 2 { mut r = 1 }
    }
}

// --- buffers ---

// A buffer that grows: its address, its length and its size in bytes.
fn wb_new() (r: i64)
{
    let b: i64 = 0
    mut b = alloc(24)
    __mem_store(b, alloc(65536))
    __mem_store(b + 8, 0)
    __mem_store(b + 16, 65536)
    mut r = b
}

// Make room for n more bytes in the buffer b.
fn wb_room(b: i64, n: i64) (r: i64)
{
    let cap: i64 = 0
    let len: i64 = 0
    let old: i64 = 0
    let new: i64 = 0
    let i: i64 = 0
    mut cap = __mem_load(b + 16)
    mut len = __mem_load(b + 8)
    if len + n > cap {
        while len + n > cap {
            mut cap = cap * 2
        }
        mut old = __mem_load(b)
        mut new = alloc(cap)
        mut i = 0
        while i < len {
            __byte_store(new, i, __byte_load(old, i))
            mut i = i + 1
        }
        __mem_store(b, new)
        __mem_store(b + 16, cap)
    }
    mut r = 0
}

fn wb8(b: i64, v: i64) (r: i64)
{
    let len: i64 = 0
    mut len = __mem_load(b + 8)
    if len >= __mem_load(b + 16) {
        mut r = wb_room(b, 1)
    }
    __byte_store(__mem_load(b), len, v & 255)
    __mem_store(b + 8, len + 1)
    mut r = 0
}

// An unsigned number, 7 bits a byte (LEB128).
fn wbu(b: i64, v: i64) (r: i64)
{
    let w: i64 = 0
    mut w = v
    while w >= 128 {
        mut r = wb8(b, (w & 127) | 128)
        mut w = w >> 7
    }
    mut r = wb8(b, w)
}

// A signed number, 7 bits a byte.
fn wbs(b: i64, v: i64) (r: i64)
{
    let w: i64 = 0
    let c: i64 = 0
    let more: i64 = 0
    mut w = v
    mut more = 1
    while more == 1 {
        mut c = w & 127
        mut w = w >> 7
        if w == 0 {
            if (c & 64) == 0 { mut more = 0 }
        }
        if w == -1 {
            if (c & 64) != 0 { mut more = 0 }
        }
        if more == 1 { mut c = c | 128 }
        mut r = wb8(b, c)
    }
    mut r = 0
}

// The n bytes at src.
fn wb_copy(b: i64, src: string, n: i64) (r: i64)
{
    let i: i64 = 0
    let at: i64 = 0
    mut r = wb_room(b, n)
    mut at = __mem_load(b) + __mem_load(b + 8)
    mut i = 0
    while i < n {
        __byte_store(at, i, __byte_load(src, i))
        mut i = i + 1
    }
    __mem_store(b + 8, __mem_load(b + 8) + n)
    mut r = 0
}

// The bytes of buffer c, with their number in front.
fn wb_sized(b: i64, c: i64) (r: i64)
{
    mut r = wbu(b, __mem_load(c + 8))
    mut r = wb_copy(b, __mem_load(c), __mem_load(c + 8))
}

// A name: its length and its bytes.
fn wb_name(b: i64, p: string, n: i64) (r: i64)
{
    mut r = wbu(b, n)
    mut r = wb_copy(b, p, n)
}

// The body being written: one byte, an unsigned and a signed number.
fn w8(v: i64) (r: i64)
{
    mut r = wb8(g_w_body, v)
}

fn wu(v: i64) (r: i64)
{
    mut r = wbu(g_w_body, v)
}

fn ws(v: i64) (r: i64)
{
    mut r = wbs(g_w_body, v)
}

// --- types of the host ---

// The type named by the last word of a .extern or .export line: 1 i8,
// 2 u8, 3 i16, 4 u16, 5 i32, 6 u32, 7 i64, 8 u64, 9 f32, 10 f64, 12 bool,
// 13 string, and 16 + the number of T for a slice [T] (27 is [bf16]).  0
// for any other word.
fn host_type_word() (r: i64)
{
    mut r = 0
    if word_is("i8") == 1 { mut r = 1 }
    if word_is("u8") == 1 { mut r = 2 }
    if word_is("i16") == 1 { mut r = 3 }
    if word_is("u16") == 1 { mut r = 4 }
    if word_is("i32") == 1 { mut r = 5 }
    if word_is("u32") == 1 { mut r = 6 }
    if word_is("i64") == 1 { mut r = 7 }
    if word_is("u64") == 1 { mut r = 8 }
    if word_is("f32") == 1 { mut r = 9 }
    if word_is("f64") == 1 { mut r = 10 }
    if word_is("bool") == 1 { mut r = 12 }
    if word_is("string") == 1 { mut r = 13 }
    if word_is("[i8]") == 1 { mut r = 17 }
    if word_is("[u8]") == 1 { mut r = 18 }
    if word_is("[i16]") == 1 { mut r = 19 }
    if word_is("[u16]") == 1 { mut r = 20 }
    if word_is("[i32]") == 1 { mut r = 21 }
    if word_is("[u32]") == 1 { mut r = 22 }
    if word_is("[i64]") == 1 { mut r = 23 }
    if word_is("[u64]") == 1 { mut r = 24 }
    if word_is("[f32]") == 1 { mut r = 25 }
    if word_is("[f64]") == 1 { mut r = 26 }
    if word_is("[bf16]") == 1 { mut r = 27 }
}

// The types of a declaration: they go into g_wh_types from place
// g_wh_types_n on.  Returns how many there are and sets g_hd_res to the
// type of the result, 0 without one.
fn host_types() (r: i64)
{
    let n: i64 = 0
    let t: i64 = 0
    let more: i64 = 0
    mut n = 0
    mut g_hd_res = 0
    mut more = 1
    while more == 1 {
        if scan_word() == 0 {
            mut more = 0
        } else {
            mut t = host_type_word()
            if t == 0 {
                mut r = fail_word("unknown type of a function of the host")
                mut more = 0
            } else if n >= 64 {
                mut r = fail("a function of the host takes at most 64 parameters")
                mut more = 0
            } else {
                __byte_store(g_wh_types, g_wh_types_n + n, t)
                mut n = n + 1
            }
        }
    }
    if skip_char(':') == 1 {
        if scan_word() == 0 {
            mut r = fail("expected the type of the result after ':'")
        } else {
            mut g_hd_res = host_type_word()
            if g_hd_res == 0 {
                mut r = fail_word("unknown type of a function of the host")
            }
        }
    }
    mut r = n
}

// The number of slots that the n types at place par take: a slice takes
// two, its address and its length.
fn host_slots(par: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = 0
    while i < n {
        mut r = r + 1
        if __byte_load(g_wh_types, par + i) > 16 { mut r = r + 1 }
        mut i = i + 1
    }
}

// ".extern @NAME TYPE ... : TYPE": a function of the host.  A program for
// another system finds it when its object files are linked, and the types
// are not used there, except with the C library (g_libc), where they say
// how the function of C is called.  The table is made in phase 1, or in
// phase 0 with the C library.
fn do_extern() (r: i64)
{
    let idx: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    let n: i64 = 0
    let when: i64 = 0
    mut when = 1
    if g_libc == 1 {
        mut when = 0
    }
    if scan_at_name() > 0 {
        mut np = g_ws
        mut nl = g_wl
        mut n = host_types()
        if (g_libc == 1) & (g_hd_res == 13) {
            // the string that C gives is copied (rt.str_cat)
            if g_rtl_need < 1 { mut g_rtl_need = 1 }
        }
        if g_phase == when {
            mut idx = sym_add(5, 0, np, nl)
            if idx >= 0 {
                if g_wh_n >= 4096 {
                    mut r = fail("too many functions of the host (limit 4096)")
                } else {
                    __mem_store(g_sym_val + idx * 8, g_wh_n)
                    mut r = wa_host(g_src + np, nl, n, g_hd_res)
                    __mem_store(g_wh_txt + (g_wh_n - 1) * 8, g_le - np)
                }
            }
        }
    }
    mut r = 0
}

// One more function of the host; its n types are at the end of
// g_wh_types.
fn wa_host(name: string, len: i64, n: i64, res: i64) (r: i64)
{
    __mem_store(g_wh_name + g_wh_n * 8, name)
    __mem_store(g_wh_len + g_wh_n * 8, len)
    __mem_store(g_wh_par + g_wh_n * 8, g_wh_types_n)
    __mem_store(g_wh_np + g_wh_n * 8, n)
    __mem_store(g_wh_res + g_wh_n * 8, res)
    mut g_wh_types_n = g_wh_types_n + n
    mut g_wh_n = g_wh_n + 1
    mut r = 0
}

// ".export @NAME TYPE ... : TYPE": a function of the program that the
// host may call.
fn do_export() (r: i64)
{
    let idx: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    let n: i64 = 0
    let f: i64 = 0
    let i: i64 = 0
    if scan_at_name() > 0 {
        mut np = g_ws
        mut nl = g_wl
        mut n = host_types()
        if g_libc == 1 {
            // a string from C is copied (rt.str_cat)
            mut i = 0
            while i < n {
                if __byte_load(g_wh_types, g_wh_types_n + i) == 13 {
                    if g_rtl_need < 1 { mut g_rtl_need = 1 }
                }
                mut i = i + 1
            }
        }
        if g_phase == 1 {
            mut idx = sym_add(6, 0, np, nl)
            if idx >= 0 {
                if g_wx_n >= 4096 {
                    mut r = fail("too many exported functions (limit 4096)")
                } else {
                    __mem_store(g_wx_sym + g_wx_n * 8, idx)
                    __mem_store(g_wx_par + g_wx_n * 8, g_wh_types_n)
                    __mem_store(g_wx_np + g_wx_n * 8, n)
                    __mem_store(g_wx_res + g_wx_n * 8, g_hd_res)
                    __mem_store(g_wx_txt + g_wx_n * 8, g_le - np)
                    __mem_store(g_sym_val + idx * 8, g_wx_n)
                    mut g_wh_types_n = g_wh_types_n + n
                    mut g_wx_n = g_wx_n + 1
                }
            }
        } else {
            mut f = sym_find(2, 0, np, nl)
            if f < 0 {
                mut r = fail_at("unknown function", np, nl)
            } else {
                mut f = __mem_load(g_sym_aux + f * 8)
                mut idx = sym_find(6, 0, np, nl)
                mut idx = __mem_load(g_sym_val + idx * 8)
                __mem_store(g_wx_fn + idx * 8, f)
                if __mem_load(g_fn_coro + f * 8) == 1 {
                    mut r = fail_at("a coroutine cannot be exported", np, nl)
                }
                if host_slots(__mem_load(g_wx_par + idx * 8), n) != __mem_load(g_fn_params + f * 8) {
                    mut r = fail_at("the types are not those of the parameters of the function", np, nl)
                }
            }
        }
    }
    mut r = 0
}

// The number of the function of the host named by the last word, or -1
// after an error.
fn host_operand() (r: i64)
{
    let idx: i64 = 0
    mut idx = sym_find(5, 0, g_ws, g_wl)
    if idx < 0 {
        mut r = fail_word("unknown function (one of the host needs an .extern line)")
        mut r = -1
    } else {
        mut r = __mem_load(g_sym_val + idx * 8)
    }
}

// The tables of the .extern and .export lines, for every target.
fn host_init() (r: i64)
{
    mut g_wh_name = alloc(32768)
    mut g_wh_len = alloc(32768)
    mut g_wh_par = alloc(32768)
    mut g_wh_np = alloc(32768)
    mut g_wh_res = alloc(32768)
    mut g_wh_txt = alloc(32768)
    mut g_wh_imp = alloc(32768)
    mut g_wh_types = alloc(524288)
    mut g_wh_bid = alloc(2048)
    mut g_wx_sym = alloc(32768)
    mut g_wx_par = alloc(32768)
    mut g_wx_np = alloc(32768)
    mut g_wx_res = alloc(32768)
    mut g_wx_txt = alloc(32768)
    mut g_wx_fn = alloc(32768)
    mut g_wx_off = alloc(32768)
    mut r = 0
}

// Builtin bid is the function name of the host, with the n types a, b, c
// and the type res of the result.
fn wa_host_own(bid: i64, name: string, n: i64, a: i64, b: i64, c: i64, res: i64) (r: i64)
{
    __byte_store(g_wh_types, g_wh_types_n, a)
    __byte_store(g_wh_types, g_wh_types_n + 1, b)
    __byte_store(g_wh_types, g_wh_types_n + 2, c)
    mut r = wa_host(name, str_len(name), n, res)
    __mem_store(g_wh_bid + bid * 8, g_wh_n)
    mut r = 0
}

// The functions of the host that the runtime needs, named like the
// builtins.
fn wa_host_init() (r: i64)
{
    mut r = wa_host_own(50, "os_read", 3, 5, 6, 6, 5)
    mut r = wa_host_own(51, "os_write", 3, 5, 6, 6, 5)
    mut r = wa_host_own(52, "os_open", 2, 6, 5, 0, 5)
    mut r = wa_host_own(53, "os_create", 2, 6, 5, 0, 5)
    mut r = wa_host_own(54, "os_close", 1, 5, 0, 0, 5)
    mut r = wa_host_own(55, "os_unlink", 1, 6, 0, 0, 5)
    mut r = wa_host_own(56, "os_exit", 1, 5, 0, 0, 0)
    mut r = wa_host_own(58, "os_seek", 3, 5, 7, 5, 7)
    mut r = wa_host_own(75, "clock_ns", 0, 0, 0, 0, 7)
    mut r = wa_host_own(169, "os_time", 1, 6, 0, 0, 5)
    mut r = wa_host_own(170, "os_entropy", 2, 6, 6, 0, 5)
    mut r = wa_host_own(171, "os_sync", 1, 5, 0, 0, 5)
    mut r = wa_host_own(172, "os_truncate", 2, 5, 7, 0, 5)
    mut r = wa_host_own(173, "os_rusage", 1, 6, 0, 0, 5)
    // the files and directories that a worker of a page keeps
    // (web/worker.js), and those of MemoryFiles
    mut r = wa_host_own(BI_OS_MKDIR, "os_mkdir", 2, 6, 5, 0, 5)
    mut r = wa_host_own(BI_OS_RENAME, "os_rename", 2, 6, 6, 0, 5)
    mut r = wa_host_own(BI_OS_RMDIR, "os_rmdir", 1, 6, 0, 0, 5)
    mut r = wa_host_own(BI_OS_CREATE_NEW, "os_create_new", 2, 6, 5, 0, 5)
    mut r = wa_host_own(BI_OS_FLOCK, "os_flock", 2, 5, 5, 0, 5)
    __byte_store(g_wh_types, g_wh_types_n + 3, 6)
    mut r = wa_host_own(BI_OS_READDIR, "os_readdir", 4, 5, 6, 5, 5)
    mut g_wh_own = g_wh_n
}

// --- reading: from DFVM instructions to the list of a function ---

// Report something that a WebAssembly module cannot do.  In a function
// that the module does not hold it is no error.
fn wa_unsupported(what: string) (r: i64)
{
    if g_phase == 2 {
        if g_w_dry == 0 {
            if g_w_drop == 0 { mut r = fail(what) }
        }
    }
    mut r = 0
}

// A copy of the n numbers at p in new memory for cap numbers.
fn wa_grow(p: i64, n: i64, cap: i64) (r: i64)
{
    let q: i64 = 0
    let i: i64 = 0
    mut q = alloc(cap * 8)
    mut i = 0
    while i < n {
        __mem_store(q + i * 8, __mem_load(p + i * 8))
        mut i = i + 1
    }
    mut r = q
}

// Add an operation to the list of the function being read.
fn wa_add(op: i64, a: i64, b: i64) (r: i64)
{
    if g_emit == 1 {
        if g_wi_n >= g_wi_cap {
            mut g_wi_op = wa_grow(g_wi_op, g_wi_n, g_wi_cap * 2)
            mut g_wi_a = wa_grow(g_wi_a, g_wi_n, g_wi_cap * 2)
            mut g_wi_b = wa_grow(g_wi_b, g_wi_n, g_wi_cap * 2)
            mut g_wi_line = wa_grow(g_wi_line, g_wi_n, g_wi_cap * 2)
            mut g_wi_cap = g_wi_cap * 2
        }
        __mem_store(g_wi_op + g_wi_n * 8, op)
        __mem_store(g_wi_a + g_wi_n * 8, a)
        __mem_store(g_wi_b + g_wi_n * 8, b)
        __mem_store(g_wi_line + g_wi_n * 8, g_line)
    }
    mut g_wi_n = g_wi_n + 1
    mut r = 0
}

// Note that the function being read uses what (see g_we_to).
fn wa_use(what: i64) (r: i64)
{
    if g_w_dry == 1 {
        if g_we_n >= g_we_cap {
            mut g_we_to = wa_grow(g_we_to, g_we_n, g_we_cap * 2)
            mut g_we_next = wa_grow(g_we_next, g_we_n, g_we_cap * 2)
            mut g_we_cap = g_we_cap * 2
        }
        __mem_store(g_we_to + g_we_n * 8, what)
        __mem_store(g_we_next + g_we_n * 8, __mem_load(g_we_head + g_scope * 8))
        __mem_store(g_we_head + g_scope * 8, g_we_n + 1)
        mut g_we_n = g_we_n + 1
    }
    mut r = 0
}

// The function number of the runtime's function for builtin bid (0 while
// phase 1 counts).
fn wa_rtl(bid: i64) (r: i64)
{
    let idx: i64 = 0
    mut r = 0
    if g_emit == 1 {
        mut idx = __mem_load(g_rtl_sym + bid * 8)
        if idx == 0 {
            mut r = fail("internal: the runtime has no function for this builtin")
            mut r = 0
        } else {
            mut r = __mem_load(g_sym_aux + (idx - 1) * 8)
        }
    }
}

// A call of function number f with n arguments.
fn wa_call(f: i64, n: i64) (r: i64)
{
    mut r = wa_use(f)
    mut r = wa_add(INS_CALL, f, n)
}

// A call of the function h of the host.
fn wa_call_host(h: i64, n: i64) (r: i64)
{
    mut r = wa_use(-2 - h)
    mut r = wa_add(WOP_HOST_CALL, h, n)
}

// Yield in the middle of a builtin: note why the coroutine waits (kind,
// and the channel that lies b values below the top), suspend it, clear
// the note and go back to the place top.
fn wa_wait(kind: i64, b: i64, top: i64) (r: i64)
{
    mut r = wa_add(WOP_CORO_WAIT, kind, b)
    mut r = wa_add(WOP_SUSPEND, 0, 0)
    mut r = wa_add(WOP_WAIT_END, 0, 0)
    mut r = wa_add(INS_BR, top, 0)
}

// The place of the next operation in its function.
fn wa_here() (r: i64)
{
    mut r = g_wi_n - g_wi_base
}

// The loop of chan_recv_b and chan_wait_recv in a coroutine, with the
// channel on top: wait while rt.chan_can_recv gives -1.  It ends with the
// channel and that result on the stack.
fn wa_chan_poll() (r: i64)
{
    let top: i64 = 0
    mut top = wa_here()
    mut r = wa_add(WOP_COPY, 0, 0)
    mut r = wa_call(wa_rtl(95), 1)
    mut r = wa_add(WOP_COPY, 0, 0)
    mut r = wa_add(INS_PUSH_I64, -1, 0)
    mut r = wa_add(INS_I64_NE, 0, 0)
    mut r = wa_add(INS_BR_IF, top + 11, 0)
    mut r = wa_add(INS_POP, 0, 0)
    mut r = wa_wait(2, 0, top)
}

// The loop of select in a coroutine, with the record on top: wait while
// rt.select_try gives -1 (see a64_select_poll).  It ends with the record
// and that result on the stack.
fn wa_select_poll() (r: i64)
{
    let top: i64 = 0
    mut top = wa_here()
    mut r = wa_add(WOP_COPY, 0, 0)
    mut r = wa_call(wa_rtl(BI_SELECT_TRY), 1)
    mut r = wa_add(WOP_COPY, 0, 0)
    mut r = wa_add(INS_PUSH_I64, -1, 0)
    mut r = wa_add(INS_I64_NE, 0, 0)
    mut r = wa_add(INS_BR_IF, top + 11, 0)
    mut r = wa_add(INS_POP, 0, 0)
    mut r = wa_wait(6, 0, top)
}

// The builtins of coroutines (see a64_coro_builtin), and alloca.  Returns
// 1 when g_a is one of them.
fn wa_coro_builtin() (r: i64)
{
    let done: i64 = 0
    let top: i64 = 0
    mut done = 0
    if g_a == BI_CORO_SELF {
        if g_b != 0 { mut r = fail_count(0) }
        mut r = wa_add(WOP_PUSH_FRAME, 0, 0)
        mut done = 1
    }
    if g_a == BI_CORO_SWITCH {
        if g_b != 1 { mut r = fail_count(1) }
        mut r = wa_add(WOP_CORO_RUN, 0, 0)
        mut done = 1
    }
    // a module cannot come back to a catch_set: catch_set gives 0, and
    // catch_jump stops it
    if g_a == BI_CATCH_SET {
        if g_b != 1 { mut r = fail_count(1) }
        mut r = wa_add(WOP_DROP_PUSH, 1, 0)
        mut done = 1
    }
    if g_a == BI_CATCH_JUMP {
        if g_b != 2 { mut r = fail_count(2) }
        mut r = wa_add(WOP_UNREACHABLE, 0, 0)
        mut r = wa_add(WOP_DROP_PUSH, 2, 0)
        mut done = 1
    }
    if g_a == BI_YIELD_TO {
        if g_b != 2 { mut r = fail_count(2) }
        if is_coro() == 1 {
            mut r = wa_add(WOP_YIELD_TO, 0, 0)
            mut r = wa_add(WOP_SUSPEND, 0, 0)
        } else {
            mut r = wa_add(WOP_DROP_BELOW, 1, 0)
        }
        mut done = 1
    }
    if g_a == BI_CHAN_SEND_B {
        if g_b != 2 { mut r = fail_count(2) }
        if is_coro() == 1 {
            // chan_send_b(c, v): try chan_send until it works
            mut top = wa_here()
            mut r = wa_add(WOP_COPY, 1, 0)
            mut r = wa_add(WOP_COPY, 1, 0)
            mut r = wa_call(wa_rtl(18), 2)
            mut r = wa_add(WOP_COPY, 0, 0)
            mut r = wa_add(INS_BR_IF, top + 10, 0)
            mut r = wa_add(INS_POP, 0, 0)
            mut r = wa_wait(1, 1, top)
            mut r = wa_add(WOP_DROP_BELOW, 2, 0)
        } else {
            mut r = wa_call(wa_rtl(18), 2)
        }
        mut done = 1
    }
    if g_a == BI_CHAN_RECV_B {
        if g_b != 1 { mut r = fail_count(1) }
        if is_coro() == 1 {
            mut r = wa_chan_poll()
            mut r = wa_add(INS_POP, 0, 0)
        }
        mut r = wa_call(wa_rtl(19), 1)
        mut done = 1
    }
    if g_a == BI_CHAN_WAIT_RECV {
        if is_coro() == 1 {
            if g_b != 1 { mut r = fail_count(1) }
            mut r = wa_chan_poll()
            mut r = wa_add(WOP_DROP_BELOW, 1, 0)
            mut done = 1
        }
    }
    if g_a == BI_SELECT {
        if is_coro() == 1 {
            if g_b != 1 { mut r = fail_count(1) }
            mut r = wa_select_poll()
            mut r = wa_add(WOP_DROP_BELOW, 1, 0)
            mut done = 1
        }
    }
    if g_a == BI_IO_WAIT {
        if is_coro() == 1 {
            // io_wait(fd, events): rt.io_ready notes the wait itself
            if g_b != 2 { mut r = fail_count(2) }
            mut top = wa_here()
            mut r = wa_add(WOP_COPY, 1, 0)
            mut r = wa_add(WOP_COPY, 1, 0)
            mut r = wa_call(wa_rtl(254), 2)
            mut r = wa_add(WOP_COPY, 0, 0)
            mut r = wa_add(INS_BR_IF, top + 10, 0)
            mut r = wa_add(INS_POP, 0, 0)
            mut r = wa_add(WOP_YIELD_0, 0, 0)
            mut r = wa_add(WOP_SUSPEND, 0, 0)
            mut r = wa_add(WOP_WAIT_END, 0, 0)
            mut r = wa_add(INS_BR, top, 0)
            mut r = wa_add(WOP_DROP_BELOW, 2, 0)
            mut done = 1
        }
    }
    if g_a == BI_IO_WAIT_UNTIL {
        if is_coro() == 1 {
            // io_wait_until(fd, events, t): as io_wait, with
            // rt.io_ready_until, whose 65536 (t has come) becomes 0
            if g_b != 3 { mut r = fail_count(3) }
            mut top = wa_here()
            mut r = wa_add(WOP_COPY, 2, 0)
            mut r = wa_add(WOP_COPY, 2, 0)
            mut r = wa_add(WOP_COPY, 2, 0)
            mut r = wa_call(wa_rtl(252), 3)
            mut r = wa_add(WOP_COPY, 0, 0)
            mut r = wa_add(INS_BR_IF, top + 11, 0)
            mut r = wa_add(INS_POP, 0, 0)
            mut r = wa_add(WOP_YIELD_0, 0, 0)
            mut r = wa_add(WOP_SUSPEND, 0, 0)
            mut r = wa_add(WOP_WAIT_END, 0, 0)
            mut r = wa_add(INS_BR, top, 0)
            mut r = wa_add(WOP_DROP_BELOW, 3, 0)
            mut r = wa_add(WOP_COPY, 0, 0)
            mut r = wa_add(INS_PUSH_I64, 65536, 0)
            mut r = wa_add(INS_I64_NE, 0, 0)
            mut r = wa_add(INS_I64_MUL, 0, 0)
            mut done = 1
        }
    }
    if g_a == BI_ALLOCA {
        if g_b != 1 { mut r = fail_count(1) }
        if is_coro() == 1 {
            mut r = fail("alloca cannot be used in a coroutine")
        }
        mut r = wa_use(-1)
        mut r = wa_add(WOP_ALLOCA, 0, 0)
        mut done = 1
    }
    if g_a == BI_CORO_CREATE {
        if g_b == 0 {
            mut r = fail("coro_create takes the function of the coroutine and its arguments")
            mut g_b = 1
        }
        mut top = wa_rtl(14)
        mut r = wa_use(top)
        mut r = wa_add(WOP_CORO_CREATE, top, g_b)
        mut done = 1
    }
    mut r = done
}

// The builtins that are one or two operations of WebAssembly: floats,
// memory and atomic memory (a module has one thread).  Returns 1 when g_a
// is one of them.
fn wa_plain_builtin() (r: i64)
{
    let want: i64 = 0
    mut want = -1
    if g_a >= BI_FADD {
        if g_a <= BI_FDIV {
            mut want = 2
            mut r = wa_add(WOP_FLOAT, 0xA0 + g_a - 6, 0)
        }
    }
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            mut want = 2
            // f64.lt, le, gt, ge and eq
            if g_a == BI_FLT { mut r = wa_add(WOP_FLOAT, 0x63, 0) }
            if g_a == BI_FLE { mut r = wa_add(WOP_FLOAT, 0x65, 0) }
            if g_a == BI_FGT { mut r = wa_add(WOP_FLOAT, 0x64, 0) }
            if g_a == BI_FGE { mut r = wa_add(WOP_FLOAT, 0x66, 0) }
            if g_a == BI_FEQ { mut r = wa_add(WOP_FLOAT, 0x61, 0) }
        }
    }
    if g_a == BI_F2I { mut want = 1  mut r = wa_add(WOP_F2I, 0, 0) }
    if g_a == BI_I2F { mut want = 1  mut r = wa_add(WOP_I2F, 0, 0) }
    if g_a == BI_F32_ROUND { mut want = 1  mut r = wa_add(WOP_F32_ROUND, 0, 0) }
    if g_a == BI_FSQRT { mut want = 1  mut r = wa_add(WOP_FSQRT, 0, 0) }
    if g_a == BI_PREFETCH { mut want = 1  mut r = wa_add(WOP_DROP_PUSH, 1, 0) }
    if g_a == BI_POPCOUNT { mut want = 1  mut r = wa_add(WOP_BITS, 0x7B, 0) }
    if g_a == BI_CLZ { mut want = 1  mut r = wa_add(WOP_BITS, 0x79, 0) }
    if g_a == BI_CTZ { mut want = 1  mut r = wa_add(WOP_BITS, 0x7A, 0) }
    if g_a == BI_MEM_LOAD_F32 { mut want = 1  mut r = wa_add(INS_F32_LOAD, 0, 0) }
    if g_a == BI_MEM_STORE_F32 {
        mut want = 2
        mut r = wa_add(INS_F32_STORE, 0, 0)
        mut r = wa_add(INS_PUSH_I64, 0, 0)
    }
    if g_a == BI_MEM_LOAD_BF16 { mut want = 1  mut r = wa_add(INS_BF16_LOAD, 0, 0) }
    if g_a == BI_MEM_GROW { mut want = 1  mut r = wa_add(WOP_MEM_GROW, 0, 0) }
    if g_a == BI_ATOMIC_LOAD { mut want = 1  mut r = wa_add(INS_I64_LOAD, 0, 0) }
    if g_a == BI_ATOMIC_STORE {
        mut want = 2
        mut r = wa_add(INS_I64_STORE, 0, 0)
        mut r = wa_add(INS_PUSH_I64, 0, 0)
    }
    if g_a == BI_ATOMIC_ADD { mut want = 2  mut r = wa_add(WOP_ATOMIC_ADD, 0, 0) }
    if g_a == BI_ATOMIC_CAS { mut want = 3  mut r = wa_add(WOP_ATOMIC_CAS, 0, 0) }
    if g_a == BI_ATOMIC_SWAP { mut want = 2  mut r = wa_add(WOP_ATOMIC_SWAP, 0, 0) }
    if g_a == BI_FENCE { mut want = 0  mut r = wa_add(INS_PUSH_I64, 0, 0) }
    // a module has one processor and one thread: a wait for another
    // thread would never end, so it stops the program
    if g_a == BI_THREAD_WAIT { mut want = 2  mut r = wa_add(WOP_THREAD_WAIT, 0, 0) }
    if g_a == BI_THREAD_WAKE { mut want = 2  mut r = wa_add(WOP_DROP_PUSH, 2, 0) }
    if g_a == BI_THREAD_YIELD { mut want = 0  mut r = wa_add(INS_PUSH_I64, 0, 0) }
    if g_a == BI_CPU_COUNT { mut want = 0  mut r = wa_add(INS_PUSH_I64, 1, 0) }
    if g_a == BI_THREAD_START { mut want = 1  mut r = wa_add(WOP_DROP_PUSH, 1, -38) }
    if g_a == BI_RT_DATA { mut want = 0  mut r = wa_add(INS_PUSH_I64, 4096, 0) }
    // the numbers of the target
    if g_a == BI_SOCKET_INET { mut want = 0  mut r = wa_add(INS_PUSH_I64, 2, 0) }
    if g_a == BI_TARGET_OS { mut want = 0  mut r = wa_add(INS_PUSH_I64, 3, 0) }
    if g_a == BI_TARGET_CPU { mut want = 0  mut r = wa_add(INS_PUSH_I64, 2, 0) }
    mut r = 0
    if want >= 0 {
        if g_b != want { mut r = fail_count(want) }
        mut r = 1
    }
}

// The system calls by name.  Some are functions of the host; the others
// fail as a system call fails that a system does not have: their result
// is -38.  Returns 1 when g_a is one of them.
fn wa_os_builtin() (r: i64)
{
    let want: i64 = 0
    let h: i64 = 0
    mut want = -1
    mut h = __mem_load(g_wh_bid + g_a * 8)
    if h > 0 {
        mut want = __mem_load(g_wh_np + (h - 1) * 8)
        mut r = wa_call_host(h - 1, g_b)
    } else {
        if g_a == BI_OS_MPROTECT { mut want = 3 }
        if g_a == BI_SOCKET_CREATE { mut want = 3 }
        if g_a == BI_SOCKET_BIND { mut want = 3 }
        if g_a == BI_SOCKET_LISTEN { mut want = 2 }
        if g_a == BI_SOCKET_ACCEPT { mut want = 1 }
        if g_a == BI_SOCKET_CONNECT { mut want = 3 }
        if g_a == BI_SOCKET_SEND { mut want = 4 }
        if g_a == BI_SOCKET_RECV { mut want = 4 }
        if g_a == BI_SOCKET_SETSOCKOPT { mut want = 5 }
        if g_a == BI_SOCKET_GETSOCKOPT { mut want = 5 }
        if g_a == BI_OS_POLL { mut want = 3 }
        if g_a == BI_OS_SET_NONBLOCK { mut want = 1 }
        if g_a == BI_SOCKET_PAIR { mut want = 4 }
        if g_a == BI_SOCKET_PEERNAME { mut want = 3 }
        if g_a == BI_SOCKET_SENDTO { mut want = 6 }
        if g_a == BI_SOCKET_RECVFROM { mut want = 6 }
        if g_a == BI_OS_FORK { mut want = 0 }
        if g_a == BI_OS_EXEC { mut want = 3 }
        if g_a == BI_OS_WAIT { mut want = 2 }
        if g_a == BI_OS_DUP2 { mut want = 2 }
        if g_a == BI_OS_GETPID { mut want = 0 }
        if g_a == BI_OS_PROC_USAGE { mut want = 2 }
        if g_a == BI_OS_GETUID { mut want = 0 }
        if g_a == BI_OS_GETGID { mut want = 0 }
        if g_a == BI_OS_SETSID { mut want = 0 }
        if g_a == BI_OS_KILL { mut want = 2 }
        if g_a == BI_OS_CHDIR { mut want = 1 }
        if g_a == BI_OS_GETRLIMIT { mut want = 2 }
        if g_a == BI_OS_SETITIMER { mut want = 3 }
        if g_a == BI_OS_FCNTL { mut want = 3 }
        if g_a == BI_OS_IOCTL { mut want = 3 }
        if g_a == BI_OS_LINK { mut want = 2 }
        if g_a == BI_OS_FSTAT { mut want = 2 }
        if g_a == BI_OS_WAIT_TRY { mut want = 2 }
        if g_a == BI_OS_UNMOUNT { mut want = 2 }
        if g_a == BI_OS_SIGMASK { mut want = 3 }
        if g_a == BI_SOCKET_SHUTDOWN { mut want = 2 }
        if g_a == BI_SOCKET_SENDMSG { mut want = 3 }
        if g_a == BI_SOCKET_RECVMSG { mut want = 3 }
        if want >= 0 {
            mut r = wa_add(WOP_DROP_PUSH, g_b, -38)
        }
    }
    mut r = 0
    if want >= 0 {
        if g_b != want { mut r = fail_count(want) }
        mut r = 1
    }
}

// call_builtin
fn wa_builtin() (r: i64)
{
    let want: i64 = 0
    if wa_coro_builtin() == 0 {
        if wa_plain_builtin() == 0 {
            if wa_os_builtin() == 0 {
                // the rest is in the runtime written in alang
                mut want = rtl_arity(g_a)
                if g_a == BI_PRINTLN_I64 { mut want = 1 }
                if g_a == BI_PRINT_I64 { mut want = 1 }
                if g_a == BI_PRINTLN_STR { mut want = 1 }
                if g_a == BI_PRINT_STR { mut want = 1 }
                if g_a == BI_STR_EQ { mut want = 2 }
                if g_a == BI_OS_ALLOC { mut want = 1 }
                if g_a == BI_OS_RELEASE { mut want = 2 }
                if g_a == BI_OS_MAP_FILE { mut want = 2 }
                if want < 0 {
                    mut r = wa_unsupported("this builtin is not available on the web")
                    mut r = wa_add(WOP_STOP, g_b, 0)
                } else {
                    if g_b != want { mut r = fail_count(want) }
                    mut r = wa_call(wa_rtl(g_a), g_b)
                }
            }
        }
    }
    mut r = 0
}

// One DFVM instruction, with its operands read.
fn wa_ins(op: i64) (r: i64)
{
    let f: i64 = 0
    mut f = 0
    if g_fn_idx >= 0 {
        if g_emit == 1 {
            mut f = __mem_load(g_sym_aux + g_fn_idx * 8)
        }
    }
    if op == INS_CALL_BUILTIN {
        mut r = wa_builtin()
    } else if op == INS_CALL {
        if g_ext >= 0 {
            if host_slots(__mem_load(g_wh_par + g_ext * 8), __mem_load(g_wh_np + g_ext * 8)) != g_b {
                mut r = fail("the argument count is not that of the .extern line")
            }
            mut r = wa_call_host(g_ext, g_b)
        } else {
            mut r = wa_call(f, g_b)
        }
    } else if op == INS_PUSH_FN {
        if g_ext >= 0 {
            mut r = wa_unsupported("a function of the host has no function value")
        }
        mut r = wa_use(f + 4294967296)
        mut r = wa_add(INS_PUSH_FN, f, 0)
    } else if op == INS_PUSH_STR {
        mut r = wa_add(INS_PUSH_I64, g_w_astr + g_a, 0)
        // the strings of a function that is left out are left out too
        if g_w_drop == 1 { mut g_strs_pos = g_a }
    } else if op == INS_PUSH_NULL {
        mut r = wa_add(INS_PUSH_I64, 0, 0)
    } else if op == INS_CALL_PTR {
        if g_b == 0 {
            mut r = fail("call_ptr counts the function value, so its count is at least 1")
            mut g_b = 1
        }
        mut r = wa_add(INS_CALL_PTR, 0, g_b)
    } else if op == INS_YIELD {
        if is_coro() == 1 {
            mut r = wa_add(WOP_YIELD_TOP, 0, 0)
            mut r = wa_add(WOP_SUSPEND, 0, 0)
        } else {
            mut r = wa_add(INS_POP, 0, 0)
        }
    } else if op == INS_HALT {
        // the end of the program with status 0
        mut r = wa_add(INS_PUSH_I64, 0, 0)
        mut r = wa_call_host(__mem_load(g_wh_bid + 56 * 8) - 1, 1)
        mut r = wa_add(WOP_UNREACHABLE, 0, 0)
    } else if op == INS_SYSCALL {
        mut r = wa_unsupported("syscall is not available on the web")
    } else {
        mut f = op
        if op == INS_CORO_RET { mut f = 84 }
        if f == 84 {
            if is_coro() == 1 { mut f = 524 }
        }
        mut r = wa_add(f, g_a, 0)
    }
    mut r = 0
}

// --- the shape of a function ---

// --- kernel functions on the web ---
//
// A .kernel is an ordinary function of WebAssembly.  Its scalar locals
// and operand stack are those of a .func.  Its vectors of 256 bits are
// pairs of locals of type v128 (WebAssembly's vectors of 128 bits, the
// lower half first): one pair for every slot (only those of vector
// locals are used) and one for each of the 3 depths of the vector stack,
// with two more for a moment.  So a vector never lies on the stack of
// WebAssembly between two operations.  A vector instruction, and a
// push_local or pop_local of a vector local, is an operation from 600
// on: the instruction plus 200, 640 push_local and 641 pop_local, with
// the depth of the vector stack where it starts (wa_vec).  w_vec writes
// it with the instructions of SIMD128, which give the bits that
// dfvm/ASSEMBLY.md asks for.  The vector stack is empty at every label
// and branch.  .loop and .bound change nothing here.

// The start of a .kernel on the web.
fn wa_kern_begin() (r: i64)
{
    let i: i64 = 0
    if g_wv_kind == 0 { mut g_wv_kind = alloc(4096 * 8) }
    mut i = 0
    while i < 4096 {
        __mem_store(g_wv_kind + i * 8, 0)
        mut i = i + 1
    }
    mut g_wv_d = 0
    mut g_wv_on = 0
    mut r = 0
}

// The local just declared has the vector type vk (0 for none).
fn wa_kern_slot(vk: i64) (r: i64)
{
    let slot: i64 = 0
    mut slot = g_loc_n - 1 - g_loc_base
    if slot >= 4096 {
        mut r = fail("a .kernel for the web has at most 4096 locals")
    } else {
        __mem_store(g_wv_kind + slot * 8, vk)
    }
    mut r = 0
}

// A label in a .kernel on the web.
fn wa_kern_label() (r: i64)
{
    if g_wv_d != 0 {
        mut r = wa_unsupported("a vector on the stack at a label is not available on the web")
        mut g_wv_d = 0
    }
    mut r = 0
}

// The vector operation lop takes `takes` vectors from the vector stack
// and puts `gives` on it.
fn wa_vec(lop: i64, takes: i64, gives: i64) (r: i64)
{
    if g_wv_d < takes {
        mut r = wa_unsupported("the vector stack holds fewer vectors than this instruction takes")
        mut g_wv_d = takes
    }
    mut g_wv_d = g_wv_d - takes
    mut r = wa_add(lop, g_a, g_wv_d)
    mut g_wv_d = g_wv_d + gives
    if g_wv_d > 3 {
        mut r = wa_unsupported("a .kernel holds at most 3 vectors on its stack")
        mut g_wv_d = 3
    }
    mut g_wv_on = 1
    mut r = 0
}

// One instruction of a .kernel on the web (see above).
fn wa_k_ins(op: i64) (r: i64)
{
    let vk: i64 = 0
    mut vk = 0
    if (op == INS_PUSH_LOCAL) | (op == INS_POP_LOCAL) {
        if (g_a >= 0) & (g_a < 4096) { mut vk = __mem_load(g_wv_kind + g_a * 8) }
    }
    if vk > 0 {
        if op == INS_PUSH_LOCAL { mut r = wa_vec(WV_PUSH_LOCAL, 0, 1) } else { mut r = wa_vec(WV_POP_LOCAL, 1, 0) }
    } else if op >= INS_F32X8_SPLAT {
        if (op <= INS_F32X8_LOAD_BF16) | (op == INS_I8X32_LOAD) | (op == INS_I32X8_SPLAT) { mut r = wa_vec(op + 200, 0, 1) }
        if op == INS_F32X8_STORE { mut r = wa_vec(WV_F32X8_STORE, 1, 0) }
        if (op >= INS_F32X8_ADD) & (op <= INS_F32X8_MAX) { mut r = wa_vec(op + 200, 2, 1) }
        if (op >= INS_I8X32_DOT4) & (op <= INS_I32X8_SUB) { mut r = wa_vec(op + 200, 2, 1) }
        if op == INS_I32X8_XOR { mut r = wa_vec(WV_I32X8_XOR, 2, 1) }
        if (op == INS_F32X8_SQRT) | (op == INS_I32X8_TO_F32) | (op == INS_F32X8_TO_I32) | (op == INS_I32X8_ROTL) { mut r = wa_vec(op + 200, 1, 1) }
        if (op == INS_F32X8_SUM) | (op == INS_F32X8_HMAX) | (op == INS_I32X8_SUM) { mut r = wa_vec(op + 200, 1, 0) }
    } else {
        if (op >= INS_BR) & (op <= INS_BR_IFZ) {
            if g_wv_d != 0 {
                mut r = wa_unsupported("a vector on the stack at a branch is not available on the web")
            }
        }
        if op == INS_FRAME_NEW {
            mut r = wa_add(WOP_FRAME_NEW, g_a, kslot_bytes(g_a))
        } else {
            mut r = wa_ins(op)
        }
    }
    mut r = 0
}


// How many values operation op (with operands a and b) takes from the
// operand stack.  The operations from 500 on are not DFVM instructions:
//   500 a b  call function a of the host with b arguments
//   501 a    push a copy of the value a places below the top
//   502 a    take away the a values below the top
//   503 a b  the coroutine waits: for a (1 a full channel, 2 an empty
//            one), the channel b places below the top
//   504      suspend the coroutine; it goes on behind this
//   505      the coroutine waits no longer
//   506      push the frame of the running coroutine
//   507      run the coroutine on top until its next yield; 0
//   508      the value on top is what the coroutine yields
//   509      yield_to: the port and the value; the value stays
//   510      the coroutine yields 0
//   511 a    the float instruction a on two floats
//   512 513 514 515   f2i, i2f, f32_round, fsqrt
//   516 a b  drop a values and push the number b
//   517      alloca
//   518 a    stop the program (a arguments)
//   519 520 521       atomic_add, atomic_cas, atomic_swap
//   522      mem_grow
//   523 a b  coro_create, with b arguments, by function a of the runtime
//   524      the coroutine ends with the value on top
//   525      the program never gets here
//   526      thread_wait
//   600 to 641   the vector operations of a .kernel (w_vec), which
//            take an address (600 to 603, 613) or a number (618) and
//            give a number (611, 612, 619)
fn wa_pops(op: i64, a: i64, b: i64) (r: i64)
{
    mut r = 0
    if op >= INS_I64_ADD {
        if op <= INS_I64_SHR_U { mut r = 2 }
    }
    if op == INS_I64_NEG { mut r = 1 }
    if op == INS_I64_EQZ { mut r = 1 }
    if op == INS_POP_LOCAL { mut r = 1 }
    if op == INS_POP_GLOBAL { mut r = 1 }
    if op == INS_POP { mut r = 1 }
    if op == INS_BR_IF { mut r = 1 }
    if op == INS_BR_IFZ { mut r = 1 }
    if op == INS_RET { mut r = 1 }
    if op == INS_RET2 { mut r = 2 }
    if op == INS_RETN { mut r = a }
    if op == INS_CALL { mut r = b }
    if op == INS_CALL_PTR { mut r = b }
    if op >= INS_I64_LOAD {
        if op <= INS_BF16_STORE { mut r = 2 - (op & 1) }
    }
    if op >= WOP_HOST_CALL {
        if op == WOP_HOST_CALL { mut r = b }
        if op == WOP_DROP_BELOW { mut r = a + 1 }
        if op == WOP_CORO_RUN { mut r = 1 }
        if op == WOP_YIELD_TOP { mut r = 1 }
        if op == WOP_YIELD_TO { mut r = 2 }
        if op == WOP_FLOAT { mut r = 2 }
        if op >= WOP_F2I {
            if op <= WOP_FSQRT { mut r = 1 }
        }
        if op == WOP_DROP_PUSH { mut r = a }
        if op == WOP_ALLOCA { mut r = 1 }
        if op == WOP_STOP { mut r = a }
        if op == WOP_ATOMIC_ADD { mut r = 2 }
        if op == WOP_ATOMIC_CAS { mut r = 3 }
        if op == WOP_ATOMIC_SWAP { mut r = 2 }
        if op == WOP_MEM_GROW { mut r = 1 }
        if op == WOP_CORO_CREATE { mut r = b }
        if op == WOP_CORO_END { mut r = 1 }
        if op == WOP_THREAD_WAIT { mut r = 2 }
        if op == WOP_BITS { mut r = 1 }
        if op >= WV_F32X8_SPLAT {
            mut r = 0
            if (op <= WV_F32X8_STORE) | (op == WV_I8X32_LOAD) | (op == WV_I32X8_SPLAT) { mut r = 1 }
        }
    }
}

// How many values operation op puts on the operand stack: 0 or 1.
fn wa_pushes(op: i64) (r: i64)
{
    mut r = 1
    if op == INS_POP_LOCAL { mut r = 0 }
    if op == INS_POP_GLOBAL { mut r = 0 }
    if op == INS_POP { mut r = 0 }
    if op >= INS_BR {
        if op <= INS_RET2 { mut r = 0 }
    }
    if op == INS_RETN { mut r = 0 }
    if op >= INS_I64_LOAD {
        if op <= INS_BF16_STORE { mut r = op & 1 }
    }
    if op >= WOP_CORO_WAIT {
        if op <= WOP_WAIT_END { mut r = 0 }
    }
    if op == WOP_YIELD_TOP { mut r = 0 }
    if op == WOP_YIELD_0 { mut r = 0 }
    if op == WOP_CORO_END { mut r = 0 }
    if op == WOP_UNREACHABLE { mut r = 0 }
    if op >= WV_F32X8_SPLAT {
        mut r = 0
        if (op == WV_F32X8_SUM) | (op == WV_F32X8_HMAX) | (op == WV_I32X8_SUM) { mut r = 1 }
    }
}

// 1 when the program does not go on behind operation op.
fn wa_ends(op: i64) (r: i64)
{
    mut r = 0
    if op == INS_BR { mut r = 1 }
    if op == INS_RET { mut r = 1 }
    if op == INS_RET2 { mut r = 1 }
    if op == INS_RETN { mut r = 1 }
    if op == WOP_SUSPEND { mut r = 1 }
    if op == WOP_CORO_END { mut r = 1 }
    if op == WOP_UNREACHABLE { mut r = 1 }
}

// An error at operation i of the function being written.
fn wa_fail(i: i64, msg: string) (r: i64)
{
    let line: i64 = 0
    mut line = g_line
    mut g_line = __mem_load(g_wi_line + (g_wi_base + i) * 8)
    mut r = fail(msg)
    mut g_line = line
    mut r = 0
}

// A branch to label p arrives there with depth d.  Returns 1, or 0 when
// another branch arrives with another depth.
fn wa_arrive(p: i64, d: i64) (r: i64)
{
    let t: i64 = 0
    mut t = __mem_load(g_wp_tdep + p * 8)
    mut r = 1
    if t < 0 {
        __mem_store(g_wp_tdep + p * 8, d)
    } else if t != d { mut r = 0 }
}

// Follow the operand stack through the n operations of the function: the
// depth at each of them and at the labels.
fn wa_depths(n: i64) (r: i64)
{
    let i: i64 = 0
    let op: i64 = 0
    let a: i64 = 0
    let again: i64 = 0
    if n + 2 > g_wp_cap {
        while n + 2 > g_wp_cap {
            mut g_wp_cap = g_wp_cap * 2
        }
        mut g_wp_dep = alloc(g_wp_cap * 8)
        mut g_wp_tgt = alloc(g_wp_cap * 8)
        mut g_wp_tdep = alloc(g_wp_cap * 8)
        mut g_wp_blk = alloc(g_wp_cap * 8)
        mut g_wp_loop = alloc(g_wp_cap * 8)
        mut g_wp_in = alloc(g_wp_cap * 8)
        mut g_wp_head = alloc(g_wp_cap * 8)
        mut g_wp_next = alloc(g_wp_cap * 8)
        mut g_wp_seg = alloc(g_wp_cap * 8)
        mut g_ws_kind = alloc(g_wp_cap * 16)
        mut g_ws_lab = alloc(g_wp_cap * 16)
        mut g_ws_end = alloc(g_wp_cap * 16)
    }
    mut i = 0
    while i <= n {
        __mem_store(g_wp_tgt + i * 8, 0)
        __mem_store(g_wp_tdep + i * 8, -1)
        __mem_store(g_wp_blk + i * 8, -1)
        __mem_store(g_wp_loop + i * 8, 0)
        __mem_store(g_wp_head + i * 8, -1)
        mut i = i + 1
    }
    mut g_w_al = 0
    mut i = 0
    while i < n {
        mut op = __mem_load(g_wi_op + (g_wi_base + i) * 8)
        if op >= INS_BR {
            if op <= INS_BR_IFZ {
                mut a = __mem_load(g_wi_a + (g_wi_base + i) * 8)
                __mem_store(g_wp_tgt + a * 8, 1)
            }
            if op == WOP_SUSPEND { __mem_store(g_wp_tgt + (i + 1) * 8, 1) }
            if op == WOP_ALLOCA || op == WOP_FRAME_NEW { mut g_w_al = 1 }
        }
        mut i = i + 1
    }
    // Once from the top to the bottom, and again when a branch back has
    // reached a label that nothing in front of it reaches.
    mut again = 1
    while again == 1 {
        mut again = wa_follow(n)
        if g_errors > 0 { mut again = 0 }
    }
    mut r = 0
}

// One run of wa_depths.  It ends at an error.  Returns 1 when another run
// is needed.
fn wa_follow(n: i64) (r: i64)
{
    let i: i64 = 0
    let op: i64 = 0
    let a: i64 = 0
    let d: i64 = 0
    let dead: i64 = 0
    let k: i64 = 0
    let back: i64 = 0
    mut d = 0
    mut dead = 0
    mut back = 0
    mut g_w_max = 0
    mut g_w_ymax = 0
    mut i = 0
    while i <= n {
        if __mem_load(g_wp_tgt + i * 8) == 1 {
            if dead == 1 {
                // only branches arrive here
                mut k = __mem_load(g_wp_tdep + i * 8)
                if k >= 0 {
                    mut d = k
                    mut dead = 0
                }
            } else if wa_arrive(i, d) == 0 {
                mut r = wa_fail(i - 1, "the operand stack has another depth here than at a branch to the next label")
                mut i = n + 1
            }
        }
        if i <= n {
            if dead == 1 {
                __mem_store(g_wp_dep + i * 8, -1)
            } else {
                __mem_store(g_wp_dep + i * 8, d)
            }
        }
        if (i < n) & (dead == 0) {
            mut op = __mem_load(g_wi_op + (g_wi_base + i) * 8)
            mut a = __mem_load(g_wi_a + (g_wi_base + i) * 8)
            mut k = wa_pops(op, a, __mem_load(g_wi_b + (g_wi_base + i) * 8))
            if op == WOP_COPY {
                if a >= d { mut k = d + 1 }
            }
            if k > d {
                mut r = wa_fail(i, "the operand stack holds fewer values than this instruction takes")
                mut i = n + 1
            } else {
                mut d = d - k
                if (op >= INS_BR) & (op <= INS_BR_IFZ) {
                    if a <= i {
                        if __mem_load(g_wp_tdep + a * 8) < 0 { mut back = 1 }
                    }
                    if wa_arrive(a, d) == 0 {
                        mut r = wa_fail(i, "the operand stack has another depth here than at the label")
                        mut i = n + 1
                    }
                }
                if op == WOP_SUSPEND {
                    mut k = wa_arrive(i + 1, d)
                    if d > g_w_ymax { mut g_w_ymax = d }
                    if d > 16 {
                        mut r = wa_fail(i, "a coroutine keeps at most 16 values on its stack across a yield")
                        mut i = n + 1
                    }
                }
                mut d = d + wa_pushes(op)
                if d > g_w_max { mut g_w_max = d }
                mut dead = wa_ends(op)
            }
        }
        mut i = i + 1
    }
    mut r = back
}

// Put blocks and loops around the labels of the function of n operations.
// A label that is branched to from below is the head of a loop, which
// ends behind the last of these branches; a label that is branched to
// from above is the end of a block, which starts in front of the first
// one, at a place where the stack is empty.  Blocks and loops must lie
// inside each other, so some start earlier or end later than they need.
// Returns 1, or 0 when a branch goes into a loop from outside.
fn wa_shape(n: i64) (r: i64)
{
    let i: i64 = 0
    let op: i64 = 0
    let p: i64 = 0
    let q: i64 = 0
    let e: i64 = 0
    let s: i64 = 0
    let old: i64 = 0
    let ep: i64 = 0
    let ok: i64 = 0
    mut ok = 1
    // the branches: g_wp_blk the start, g_wp_loop the end they need
    mut ep = 0
    mut i = 0
    while i < n {
        if __mem_load(g_wp_dep + i * 8) >= 0 {
            if __mem_load(g_wp_dep + i * 8) == 0 { mut ep = i }
            if __mem_load(g_wp_tgt + i * 8) == 1 { mut ep = i }
            mut op = __mem_load(g_wi_op + (g_wi_base + i) * 8)
            if op >= INS_BR {
                if op <= INS_BR_IFZ {
                    mut p = __mem_load(g_wi_a + (g_wi_base + i) * 8)
                    if p > i {
                        if __mem_load(g_wp_blk + p * 8) < 0 {
                            __mem_store(g_wp_blk + p * 8, ep)
                        }
                    } else {
                        __mem_store(g_wp_loop + p * 8, i + 1)
                    }
                }
            }
        }
        mut i = i + 1
    }
    // a loop that starts inside another one ends inside it
    mut i = n
    while i > 0 {
        mut i = i - 1
        mut e = __mem_load(g_wp_loop + i * 8)
        if e > 0 {
            mut q = i + 1
            while q < e {
                if __mem_load(g_wp_loop + q * 8) > e {
                    mut e = __mem_load(g_wp_loop + q * 8)
                }
                mut q = q + 1
            }
            __mem_store(g_wp_loop + i * 8, e)
        }
    }
    // the innermost loop around each place, not counting one that starts
    // there
    mut q = -1
    mut i = 0
    while i <= n {
        mut e = 1
        while e == 1 {
            mut e = 0
            if q >= 0 {
                if __mem_load(g_wp_loop + q * 8) <= i {
                    mut q = __mem_load(g_wp_in + q * 8)
                    mut e = 1
                }
            }
        }
        __mem_store(g_wp_in + i * 8, q)
        if __mem_load(g_wp_loop + i * 8) > 0 { mut q = i }
        mut i = i + 1
    }
    // the starts of the blocks
    mut p = 1
    while p <= n {
        mut s = __mem_load(g_wp_blk + p * 8)
        if s >= 0 {
            mut old = -1
            while old != s {
                mut old = s
                // a block that ends inside this one starts inside it
                mut q = p - 1
                while q > s {
                    mut e = __mem_load(g_wp_blk + q * 8)
                    if e >= 0 {
                        if e < s { mut s = e }
                    }
                    mut q = q - 1
                }
                // and so does a loop
                mut q = __mem_load(g_wp_in + s * 8)
                mut e = 1
                while e == 1 {
                    mut e = 0
                    if q >= 0 {
                        if __mem_load(g_wp_loop + q * 8) <= p {
                            mut s = q
                            mut q = __mem_load(g_wp_in + q * 8)
                            mut e = 1
                        }
                    }
                }
            }
            if s < __mem_load(g_wp_in + p * 8) { mut ok = 0 }
            __mem_store(g_wp_blk + p * 8, s)
            __mem_store(g_wp_next + p * 8, __mem_load(g_wp_head + s * 8))
            __mem_store(g_wp_head + s * 8, p)
        }
        mut p = p + 1
    }
    mut r = ok
}

// --- writing a function ---

fn w_get(local: i64) (r: i64)
{
    mut r = w8(0x20)
    mut r = wu(local)
}

fn w_set(local: i64) (r: i64)
{
    mut r = w8(0x21)
    mut r = wu(local)
}

fn w_i64(v: i64) (r: i64)
{
    mut r = w8(0x42)
    mut r = ws(v)
}

fn w_i32(v: i64) (r: i64)
{
    mut r = w8(0x41)
    mut r = ws(v)
}

// i64.load and i64.store at an address (i32) plus off.
fn w_load(off: i64) (r: i64)
{
    mut r = w8(0x29)
    mut r = w8(3)
    mut r = wu(off)
}

fn w_store(off: i64) (r: i64)
{
    mut r = w8(0x37)
    mut r = w8(3)
    mut r = wu(off)
}

// The word at off in the frame of the coroutine becomes the number v, or
// the value of a local.
fn w_frame_num(off: i64, v: i64) (r: i64)
{
    mut r = w_get(g_w_fr)
    mut r = w_i64(v)
    mut r = w_store(off)
}

fn w_frame_local(off: i64, local: i64) (r: i64)
{
    mut r = w_get(g_w_fr)
    mut r = w_get(local)
    mut r = w_store(off)
}

// The values from depth lo to depth hi go from the stack into the stack
// locals, and back.
fn w_spill(lo: i64, hi: i64) (r: i64)
{
    let k: i64 = 0
    mut k = hi
    while k > lo {
        mut k = k - 1
        mut r = w_set(g_w_s0 + k)
    }
    mut r = 0
}

fn w_fill(lo: i64, hi: i64) (r: i64)
{
    let k: i64 = 0
    mut k = lo
    while k < hi {
        mut r = w_get(g_w_s0 + k)
        mut k = k + 1
    }
    mut r = 0
}

// A comparison: its i32 result becomes an i64.  When the next operation
// wants an i32 again (w_cond), the last byte is taken back.
fn w_cmp_done() (r: i64)
{
    mut r = w8(0xAD)
    mut g_w_cmp = __mem_load(g_w_body + 8)
    mut r = 0
}

// The i64 on top becomes the i32 1 when it is not zero, else 0; with neg
// 1 the other way round.
fn w_cond(neg: i64) (r: i64)
{
    if __mem_load(g_w_body + 8) == g_w_cmp {
        __mem_store(g_w_body + 8, g_w_cmp - 1)
        if neg == 1 { mut r = w8(0x45) }
    } else if neg == 1 {
        mut r = w8(0x50)
    } else {
        mut r = w_i64(0)
        mut r = w8(0x52)
    }
    mut g_w_cmp = 0
    mut r = 0
}

// The distance from here to label p, which is further down (back 0) or
// not (back 1), as br counts it.  With br_table it is the distance to the
// place where the loop starts over.
fn w_dist(p: i64, back: i64) (r: i64)
{
    let k: i64 = 0
    if g_w_disp == 1 {
        if back == 1 {
            mut r = g_w_segs - 1 - g_w_seg + g_w_co
        } else {
            mut r = __mem_load(g_wp_seg + p * 8) - g_w_seg - 1
        }
    } else {
        mut r = -1
        mut k = g_ws_n
        while k > 0 {
            mut k = k - 1
            if __mem_load(g_ws_lab + k * 8) == p {
                if __mem_load(g_ws_kind + k * 8) == back {
                    mut r = g_ws_n - 1 - k
                    mut k = 0
                }
            }
        }
        if r < 0 {
            mut r = fail("internal: no block around a branch")
            mut r = 0
        }
    }
}

// The branch op (80 br, 81 br_if, 82 br_ifz) at place i to label p.
fn w_branch(op: i64, i: i64, p: i64) (r: i64)
{
    let back: i64 = 0
    let below: i64 = 0
    mut back = 0
    if p <= i { mut back = 1 }
    if op == INS_BR {
        mut r = w_spill(0, g_w_d)
    } else {
        mut below = g_w_d - 1
        if below > 0 {
            mut r = w_set(g_w_t0)
            mut r = w_spill(0, below)
            mut r = w_get(g_w_t0)
            mut g_w_sp = 1
        }
        mut r = w_cond(op - 81)
    }
    if g_w_disp == 1 {
        if back == 1 {
            mut r = w_i32(__mem_load(g_wp_seg + p * 8))
            mut r = w_set(g_w_pc)
        }
    }
    if op == INS_BR {
        mut r = w8(0x0C)
    } else {
        mut r = w8(0x0D)
    }
    mut r = wu(w_dist(p, back))
}

// The memory instructions (see a64_memory), with the offset off.
fn w_memory(op: i64, off: i64) (r: i64)
{
    let ty: i64 = 0
    let o: i64 = 0
    mut ty = mem_type(op)
    mut o = off
    if (op & 1) == 0 {
        mut r = w_set(g_w_t0)
    }
    if off < 0 {
        mut r = w_i64(off)
        mut r = w8(0x7C)
        mut o = 0
    }
    mut r = w8(0xA7)
    if (op & 1) == 1 {
        if ty == MT_I64 { mut r = w8(0x29)  mut r = w8(3) }
        if ty == MT_U8 { mut r = w8(0x31)  mut r = w8(0) }
        if ty == MT_I32 { mut r = w8(0x34)  mut r = w8(2) }
        if ty == MT_U32 { mut r = w8(0x35)  mut r = w8(2) }
        if ty == MT_I16 { mut r = w8(0x32)  mut r = w8(1) }
        if ty == MT_U16 { mut r = w8(0x33)  mut r = w8(1) }
        if ty == MT_I8 { mut r = w8(0x30)  mut r = w8(0) }
        if ty == MT_F32 { mut r = w8(0x2A)  mut r = w8(2) }
        // i32.load16_u
        if ty == MT_BF16 { mut r = w8(0x2F)  mut r = w8(1) }
        mut r = wu(o)
        if ty == MT_BF16 {
            // the upper half of a float of 4 bytes: i32.shl by 16 ;
            // f32.reinterpret_i32
            mut r = w_i32(16)
            mut r = w8(0x74)
            mut r = w8(0xBE)
        }
        if ty >= 11 {
            // f64.promote_f32 ; i64.reinterpret_f64
            mut r = w8(0xBB)
            mut r = w8(0xBD)
        }
    } else {
        mut r = w_get(g_w_t0)
        if ty >= 11 {
            // f64.reinterpret_i64 ; f32.demote_f64
            mut r = w8(0xBF)
            mut r = w8(0xB6)
        }
        if ty == MT_BF16 {
            // The upper half, rounded to nearest even; a NaN keeps its
            // sign and becomes a quiet NaN.  With w the bits:
            // (w >> 16) | 64 when (w & 0x7FFFFFFF) > 0x7F800000, else
            // (((w >> 16) & 1) + w + 0x7FFF) >> 16
            mut r = w8(0xBC)
            mut r = w_set(g_w_pc)
            mut r = w_get(g_w_pc)
            mut r = w_i32(16)
            mut r = w8(0x76)
            mut r = w_i32(64)
            mut r = w8(0x72)
            mut r = w_get(g_w_pc)
            mut r = w_i32(16)
            mut r = w8(0x76)
            mut r = w_i32(1)
            mut r = w8(0x71)
            mut r = w_get(g_w_pc)
            mut r = w8(0x6A)
            mut r = w_i32(32767)
            mut r = w8(0x6A)
            mut r = w_i32(16)
            mut r = w8(0x76)
            mut r = w_get(g_w_pc)
            mut r = w_i32(2147483647)
            mut r = w8(0x71)
            mut r = w_i32(2139095040)
            mut r = w8(0x4B)
            mut r = w8(0x1B)
        }
        if ty == MT_I64 { mut r = w8(0x37)  mut r = w8(3) }
        if ty == MT_U8 { mut r = w8(0x3C)  mut r = w8(0) }
        if ty == MT_I32 { mut r = w8(0x3E)  mut r = w8(2) }
        if ty == MT_I16 { mut r = w8(0x3D)  mut r = w8(1) }
        if ty == MT_F32 { mut r = w8(0x38)  mut r = w8(2) }
        // i32.store16
        if ty == MT_BF16 { mut r = w8(0x3B)  mut r = w8(1) }
        mut r = wu(o)
    }
    mut r = 0
}

// 1 when the divisor of the division at place i is a constant that is not
// -1: the operation before it pushes it, and nothing jumps between them.
fn w_safe_divisor(i: i64) (r: i64)
{
    mut r = 0
    if i > 0 {
        if __mem_load(g_wi_op + (g_wi_base + i - 1) * 8) == 1 {
            if __mem_load(g_wi_a + (g_wi_base + i - 1) * 8) != -1 {
                if __mem_load(g_wp_tgt + i * 8) == 0 { mut r = 1 }
            }
        }
    }
}

// The whole-number instructions: the opcode of WebAssembly.
fn w_binary(op: i64, i: i64) (r: i64)
{
    let c: i64 = 0
    mut c = 0
    if op == INS_I64_DIV {
        if w_safe_divisor(i) == 0 {
            // -2^63 / -1 stops a module, and gives -2^63 on the
            // processors: a / b is 0 - a when b is -1
            // if b == -1 (result i64): 0 - a ; else: a / b ; end
            mut r = w_set(g_w_t1)
            mut r = w_set(g_w_t0)
            mut r = w_get(g_w_t1)
            mut r = w_i64(-1)
            mut r = w8(0x51)
            mut r = w8(0x04)
            mut r = w8(0x7E)
            mut r = w_i64(0)
            mut r = w_get(g_w_t0)
            mut r = w8(0x7D)
            mut r = w8(0x05)
            mut r = w_get(g_w_t0)
            mut r = w_get(g_w_t1)
            mut r = w8(0x7F)
            mut r = w8(0x0B)
            mut c = 1
        }
    }
    if op == INS_I64_ADD { mut c = 0x7C }
    if op == INS_I64_SUB { mut c = 0x7D }
    if op == INS_I64_MUL { mut c = 0x7E }
    if op == INS_I64_DIV {
        if c == 0 { mut c = 0x7F }
    }
    if op == INS_I64_REM { mut c = 0x81 }
    if op == INS_I64_AND { mut c = 0x83 }
    if op == INS_I64_OR { mut c = 0x84 }
    if op == INS_I64_XOR { mut c = 0x85 }
    if op == INS_I64_SHL { mut c = 0x86 }
    if op == INS_I64_SHR { mut c = 0x87 }
    if op == INS_I64_DIV_U { mut c = 0x80 }
    if op == INS_I64_REM_U { mut c = 0x82 }
    if op == INS_I64_SHR_U { mut c = 0x88 }
    if c > 0 {
        if c > 1 { mut r = w8(c) }
    } else {
        if op == INS_I64_EQ { mut c = 0x51 }
        if op == INS_I64_NE { mut c = 0x52 }
        if op == INS_I64_LT { mut c = 0x53 }
        if op == INS_I64_LE { mut c = 0x57 }
        if op == INS_I64_GT { mut c = 0x55 }
        if op == INS_I64_GE { mut c = 0x59 }
        if op == INS_I64_LT_U { mut c = 0x54 }
        if op == INS_I64_LE_U { mut c = 0x58 }
        if c > 0 {
            mut r = w8(c)
            mut r = w_cmp_done()
        } else {
            mut r = fail("internal: an instruction without WebAssembly code")
        }
    }
    mut r = 0
}

// --- the vector operations of a kernel (see "kernel functions on the
// web") ---

// Local h (0 the lower half, 1 the upper one) of the vector local in
// slot s, of depth k of the vector stack, and the two for a moment.
fn wv_local(s: i64, h: i64) (r: i64)
{
    mut r = g_w_v0 + 2 * s + h
}

fn wv_stack(k: i64, h: i64) (r: i64)
{
    mut r = g_w_v0 + 2 * g_wv_slots + 2 * k + h
}

fn wv_tmp(j: i64) (r: i64)
{
    mut r = g_w_v0 + 2 * g_wv_slots + 6 + j
}

// An instruction of SIMD128: 0xFD and its number.
fn w_simd(n: i64) (r: i64)
{
    mut r = w8(0xFD)
    mut r = wu(n)
}

// v128.load (0) or v128.store (11) at the address in the local g_w_ka
// plus off, which is taken as it is from 0 on (w_vaddr).
fn w_vmem(n: i64, off: i64) (r: i64)
{
    mut r = w_simd(n)
    mut r = wu(0)
    mut r = wu(off)
}

// The address on top (an i64) into g_w_ka, with off added when it is
// below 0.  Returns what remains of the offset.
fn w_vaddr(off: i64) (r: i64)
{
    let rest: i64 = 0
    let e: i64 = 0
    mut rest = off
    mut e = w8(0xA7)
    if off < 0 {
        mut e = w8(0x41)
        mut e = ws(off)
        mut e = w8(0x6A)
        mut rest = 0
    }
    mut e = w_set(g_w_ka)
    mut r = rest
}

// i8x16.shuffle of the two vectors on top: the 32-bit lanes e, e + 2,
// e + 4 and e + 6 of the 8 they hold (e 0 the even lanes, 1 the odd).
fn w_vshuffle_pairs(e: i64) (r: i64)
{
    let j: i64 = 0
    let b: i64 = 0
    mut r = w_simd(13)
    mut j = 0
    while j < 4 {
        mut b = 0
        while b < 4 {
            mut r = w8((2 * j + e) * 4 + b)
            mut b = b + 1
        }
        mut j = j + 1
    }
}

// i8x16.shuffle of the two copies of a vector on top: its 32-bit lanes
// from lane `from` on into lanes 0 and 1 (and again into 2 and 3).
fn w_vshuffle_down(from: i64) (r: i64)
{
    let j: i64 = 0
    let b: i64 = 0
    mut r = w_simd(13)
    mut j = 0
    while j < 4 {
        mut b = 0
        while b < 4 {
            mut r = w8((from + (j & 1)) * 4 + b)
            mut b = b + 1
        }
        mut j = j + 1
    }
}

// The 8 lanes of the vector at depth k folded into one, by the SIMD128
// instruction n: lane j with lane j + 4, then j + 2, then j + 1 (the
// order of f32x8.sum and f32x8.hmax).  Leaves the v128 whose lane 0 is
// the result.
fn w_vfold(k: i64, n: i64) (r: i64)
{
    mut r = w_get(wv_stack(k, 0))
    mut r = w_get(wv_stack(k, 1))
    mut r = w_simd(n)
    mut r = w8(0x22)
    mut r = wu(wv_tmp(0))
    mut r = w_get(wv_tmp(0))
    mut r = w_get(wv_tmp(0))
    mut r = w_vshuffle_down(2)
    mut r = w_simd(n)
    mut r = w8(0x22)
    mut r = wu(wv_tmp(0))
    mut r = w_get(wv_tmp(0))
    mut r = w_get(wv_tmp(0))
    mut r = w_vshuffle_down(1)
    mut r = w_simd(n)
}

// Two vectors at depths k and k + 1 into the one at k: the SIMD128
// instruction n on each half, the second operand first when swap is 1.
fn w_vbinary(k: i64, n: i64, swap: i64) (r: i64)
{
    let h: i64 = 0
    mut h = 0
    while h < 2 {
        if swap == 1 {
            mut r = w_get(wv_stack(k + 1, h))
            mut r = w_get(wv_stack(k, h))
        } else {
            mut r = w_get(wv_stack(k, h))
            mut r = w_get(wv_stack(k + 1, h))
        }
        mut r = w_simd(n)
        mut r = w_set(wv_stack(k, h))
        mut h = h + 1
    }
}

// The SIMD128 instruction n on each half of the vector at depth k.
fn w_vunary(k: i64, n: i64) (r: i64)
{
    let h: i64 = 0
    mut h = 0
    while h < 2 {
        mut r = w_get(wv_stack(k, h))
        mut r = w_simd(n)
        mut r = w_set(wv_stack(k, h))
        mut h = h + 1
    }
}

// The 32-bit lanes added in pairs, those of the two v128 in the locals
// x and y: lanes 0 + 1, 2 + 3 of x, then of y.
fn w_vpairs(x: i64, y: i64) (r: i64)
{
    mut r = w_get(x)
    mut r = w_get(y)
    mut r = w_vshuffle_pairs(0)
    mut r = w_get(x)
    mut r = w_get(y)
    mut r = w_vshuffle_pairs(1)
    mut r = w_simd(174)
}

// A vector operation (600 to 641, see "kernel functions on the web"): a is
// its operand (an offset, a count of bits, a slot), k the depth of the
// vector stack where it starts.  The numbers are those of SIMD128.
fn w_vec(op: i64, a: i64, k: i64) (r: i64)
{
    let h: i64 = 0
    let off: i64 = 0
    if op == WV_PUSH_LOCAL {
        mut h = 0
        while h < 2 {
            mut r = w_get(wv_local(a, h))
            mut r = w_set(wv_stack(k, h))
            mut h = h + 1
        }
    }
    if op == WV_POP_LOCAL {
        mut h = 0
        while h < 2 {
            mut r = w_get(wv_stack(k, h))
            mut r = w_set(wv_local(a, h))
            mut h = h + 1
        }
    }
    if op == WV_F32X8_SPLAT {
        // f32x8.splat: f64.reinterpret_i64, f32.demote_f64, f32x4.splat
        mut r = w8(0xBF)
        mut r = w8(0xB6)
        mut r = w_simd(19)
        mut r = w8(0x22)
        mut r = wu(wv_stack(k, 0))
        mut r = w_set(wv_stack(k, 1))
    }
    if op == WV_I32X8_SPLAT {
        // i32x8.splat: i32.wrap_i64, i32x4.splat
        mut r = w8(0xA7)
        mut r = w_simd(17)
        mut r = w8(0x22)
        mut r = wu(wv_stack(k, 0))
        mut r = w_set(wv_stack(k, 1))
    }
    if (op == WV_F32X8_LOAD) | (op == WV_I8X32_LOAD) {
        // 32 bytes at the address plus a
        mut off = w_vaddr(a)
        mut r = w_get(g_w_ka)
        mut r = w_vmem(0, off)
        mut r = w_set(wv_stack(k, 0))
        mut r = w_get(g_w_ka)
        mut r = w_vmem(0, off + 16)
        mut r = w_set(wv_stack(k, 1))
    }
    if op == WV_F32X8_LOAD_BF16 {
        // f32x8.load_bf16: 16 bytes, every 2 the upper half of an f32
        // (i32x4.extend_low_i16x8_u, extend_high, i32x4.shl by 16)
        mut off = w_vaddr(a)
        mut r = w_get(g_w_ka)
        mut r = w_vmem(0, off)
        mut r = w8(0x22)
        mut r = wu(wv_tmp(0))
        mut r = w_simd(169)
        mut r = w8(0x41)
        mut r = ws(16)
        mut r = w_simd(171)
        mut r = w_set(wv_stack(k, 0))
        mut r = w_get(wv_tmp(0))
        mut r = w_simd(170)
        mut r = w8(0x41)
        mut r = ws(16)
        mut r = w_simd(171)
        mut r = w_set(wv_stack(k, 1))
    }
    if op == WV_F32X8_STORE {
        mut off = w_vaddr(a)
        mut r = w_get(g_w_ka)
        mut r = w_get(wv_stack(k, 0))
        mut r = w_vmem(11, off)
        mut r = w_get(g_w_ka)
        mut r = w_get(wv_stack(k, 1))
        mut r = w_vmem(11, off + 16)
    }
    // f32x4.add, sub, mul, div; min and max are pmin and pmax with the
    // operands the other way round: a < b ? a : b and a > b ? a : b
    if op == WV_F32X8_ADD { mut r = w_vbinary(k, 228, 0) }
    if op == WV_F32X8_SUB { mut r = w_vbinary(k, 229, 0) }
    if op == WV_F32X8_MUL { mut r = w_vbinary(k, 230, 0) }
    if op == WV_F32X8_DIV { mut r = w_vbinary(k, 231, 0) }
    if op == WV_F32X8_MIN { mut r = w_vbinary(k, 234, 1) }
    if op == WV_F32X8_MAX { mut r = w_vbinary(k, 235, 1) }
    // i32x4.add, i32x4.sub, v128.xor
    if op == WV_I32X8_ADD { mut r = w_vbinary(k, 174, 0) }
    if op == WV_I32X8_SUB { mut r = w_vbinary(k, 177, 0) }
    if op == WV_I32X8_XOR { mut r = w_vbinary(k, 81, 0) }
    // f32x4.sqrt, f32x4.convert_i32x4_s, i32x4.trunc_sat_f32x4_s
    if op == WV_F32X8_SQRT { mut r = w_vunary(k, 227) }
    if op == WV_I32X8_TO_F32 { mut r = w_vunary(k, 250) }
    if op == WV_F32X8_TO_I32 { mut r = w_vunary(k, 248) }
    if op == WV_I32X8_ROTL {
        // i32x8.rotl a: shl a, shr_u 32 - a, or
        mut h = 0
        while h < 2 {
            mut r = w_get(wv_stack(k, h))
            mut r = w8(0x22)
            mut r = wu(wv_tmp(0))
            mut r = w8(0x41)
            mut r = ws(a)
            mut r = w_simd(171)
            mut r = w_get(wv_tmp(0))
            mut r = w8(0x41)
            mut r = ws(32 - a)
            mut r = w_simd(173)
            mut r = w_simd(80)
            mut r = w_set(wv_stack(k, h))
            mut h = h + 1
        }
    }
    if op == WV_F32X8_SUM {
        // f32x8.sum: f32x4.add, then lane 0 (f32x4.extract_lane) as an f64
        mut r = w_vfold(k, 228)
        mut r = w_simd(31)
        mut r = w8(0)
        mut r = w8(0xBB)
        mut r = w8(0xBD)
    }
    if op == WV_F32X8_HMAX {
        // f32x8.hmax: pmax(x, y) is y when x < y
        mut r = w_vfold(k, 235)
        mut r = w_simd(31)
        mut r = w8(0)
        mut r = w8(0xBB)
        mut r = w8(0xBD)
    }
    if op == WV_I32X8_SUM {
        // i32x8.sum: i32x4.add, lane 0 (i32x4.extract_lane), the sign
        // extended
        mut r = w_vfold(k, 174)
        mut r = w_simd(27)
        mut r = w8(0)
        mut r = w8(0xAC)
    }
    if op == WV_I32X8_HADD {
        // i32x8.hadd: the pairs of a, then those of b
        mut r = w_vpairs(wv_stack(k, 0), wv_stack(k, 1))
        mut r = w_set(wv_stack(k, 0))
        mut r = w_vpairs(wv_stack(k + 1, 0), wv_stack(k + 1, 1))
        mut r = w_set(wv_stack(k, 1))
    }
    if op == WV_I8X32_DOT4 {
        // i8x32.dot4: for each half, the bytes made i16
        // (i16x8.extend_low_i8x16_s, _high), multiplied and added in
        // pairs (i32x4.dot_i16x8_s), then those sums in pairs
        mut h = 0
        while h < 2 {
            mut r = w_get(wv_stack(k, h))
            mut r = w_simd(135)
            mut r = w_get(wv_stack(k + 1, h))
            mut r = w_simd(135)
            mut r = w_simd(186)
            mut r = w_set(wv_tmp(0))
            mut r = w_get(wv_stack(k, h))
            mut r = w_simd(136)
            mut r = w_get(wv_stack(k + 1, h))
            mut r = w_simd(136)
            mut r = w_simd(186)
            mut r = w_set(wv_tmp(1))
            mut r = w_vpairs(wv_tmp(0), wv_tmp(1))
            mut r = w_set(wv_stack(k, h))
            mut h = h + 1
        }
    }
    mut r = 0
}

// alloca: the size (an i64) on the stack of WebAssembly becomes the
// address of that many bytes of the stack of the module, rounded up to
// 16, which the function gives back when it returns.
fn w_alloca() (r: i64)
{
    // The size, rounded up to 16 bytes, must fit between the stack
    // pointer (global 0) and the start of the stack.
    mut r = w8(0xA7)
    mut r = w_i32(15)
    mut r = w8(0x6A)
    mut r = w_i32(-16)
    mut r = w8(0x71)
    mut r = w_set(g_w_pc)
    mut r = w8(0x23)
    mut r = w8(0)
    mut r = w_i32(g_w_astk)
    mut r = w8(0x6B)
    mut r = w_get(g_w_pc)
    mut r = w8(0x49)
    mut r = w8(0x04)
    mut r = w8(0x40)
    mut r = w8(0)
    mut r = w8(0x0B)
    mut r = w8(0x23)
    mut r = w8(0)
    mut r = w_get(g_w_pc)
    mut r = w8(0x6B)
    mut r = w8(0x24)
    mut r = w8(0)
    mut r = w8(0x23)
    mut r = w8(0)
    mut r = w8(0xAD)
    mut r = 0
}

// The operations from 500 on (see wa_pops).
fn w_own(op: i64, a: i64, b: i64, i: i64) (r: i64)
{
    let d: i64 = 0
    let k: i64 = 0
    mut d = g_w_d
    if op >= WV_F32X8_SPLAT {
        mut r = w_vec(op, a, b)
    }
    if op == WOP_HOST_CALL {
        mut r = w8(0x10)
        mut r = wu(g_wh_imps + __mem_load(g_wh_imp + a * 8) - 1)
    }
    if op == WOP_COPY {
        mut k = d - 1 - a
        mut r = w_spill(k, d)
        mut r = w_fill(k, d)
        mut r = w_get(g_w_s0 + k)
    }
    if op == WOP_DROP_BELOW {
        mut r = w_set(g_w_t0)
        mut k = 0
        while k < a {
            mut r = w8(0x1A)
            mut k = k + 1
        }
        mut r = w_get(g_w_t0)
    }
    if op == WOP_CORO_WAIT {
        mut k = d - 1 - b
        mut r = w_spill(k, d)
        mut r = w_fill(k, d)
        mut r = w_frame_num(32, a)
        mut r = w_frame_local(40, g_w_s0 + k)
        mut r = w_frame_num(24, 0)
    }
    if op == WOP_SUSPEND {
        mut r = w_spill(0, d)
        mut r = w_i32(__mem_load(g_wp_seg + (i + 1) * 8))
        mut r = w_set(g_w_pc)
        mut r = w8(0x0C)
        mut r = wu(g_w_segs - 1 - g_w_seg)
    }
    if op == WOP_WAIT_END {
        mut r = w_frame_num(32, 0)
        mut r = w_frame_num(40, 0)
    }
    if op == WOP_PUSH_FRAME {
        mut r = w8(0x23)
        mut r = w8(1)
    }
    if op == WOP_CORO_RUN {
        // global 1 (the running coroutine) is the frame during the call
        mut r = w_set(g_w_t0)
        mut r = w8(0x23)
        mut r = w8(1)
        mut r = w_set(g_w_t1)
        mut r = w_get(g_w_t0)
        mut r = w8(0x24)
        mut r = w8(1)
        mut r = w_get(g_w_t0)
        mut r = w8(0xA7)
        mut r = w_load(8)
        mut r = w8(0xA7)
        mut r = w8(0x11)
        mut r = wu(wt_arity(0))
        mut r = w8(0)
        mut r = w8(0x1A)
        mut r = w_get(g_w_t1)
        mut r = w8(0x24)
        mut r = w8(1)
        mut r = w_i64(0)
    }
    if op == WOP_YIELD_TOP {
        mut r = w_set(g_w_t0)
        mut r = w_frame_local(24, g_w_t0)
    }
    if op == WOP_YIELD_TO {
        mut r = w_set(g_w_t0)
        mut r = w_set(g_w_t1)
        mut r = w_frame_local(64, g_w_t1)
        mut r = w_frame_local(24, g_w_t0)
        mut r = w_get(g_w_t0)
    }
    if op == WOP_YIELD_0 { mut r = w_frame_num(24, 0) }
    if op == WOP_FLOAT {
        mut r = w_set(g_w_t0)
        mut r = w8(0xBF)
        mut r = w_get(g_w_t0)
        mut r = w8(0xBF)
        mut r = w8(a)
        // a comparison gives an i32 (i64.extend_i32_u)
        if a < 0x80 { mut r = w8(0xAD) } else { mut r = w8(0xBD) }
    }
    if op == WOP_F2I {
        // i64.trunc_sat_f64_s
        mut r = w8(0xBF)
        mut r = w8(0xFC)
        mut r = w8(6)
    }
    if op == WOP_I2F {
        mut r = w8(0xB9)
        mut r = w8(0xBD)
    }
    if op == WOP_F32_ROUND {
        mut r = w8(0xBF)
        mut r = w8(0xB6)
        mut r = w8(0xBB)
        mut r = w8(0xBD)
    }
    if op == WOP_FSQRT {
        mut r = w8(0xBF)
        mut r = w8(0x9F)
        mut r = w8(0xBD)
    }
    if op == WOP_BITS {
        mut r = w8(a)
    }
    if op == WOP_DROP_PUSH {
        mut k = 0
        while k < a {
            mut r = w8(0x1A)
            mut k = k + 1
        }
        mut r = w_i64(b)
    }
    if op == WOP_STOP {
        mut r = w8(0)
        mut r = w_i64(0)
    }
    if op == WOP_ALLOCA {
        mut r = w_alloca()
    }
    if op == WOP_FRAME_NEW {
        // frame_new of the local a, b bytes: the local holds their
        // address, taken with alloca the first time; memory.fill sets
        // them to 0.
        // local.get a ; i64.eqz ; if ; i64.const b ; alloca ;
        // local.set a ; end
        mut r = w_get(a)
        mut r = w8(0x50)
        mut r = w8(0x04)
        mut r = w8(0x40)
        mut r = w_i64(b)
        mut r = w_alloca()
        mut r = w_set(a)
        mut r = w8(0x0B)
        // local.get a ; i32.wrap_i64 ; i32.const 0 ; i32.const b ;
        // memory.fill ; local.get a
        mut r = w_get(a)
        mut r = w8(0xA7)
        mut r = w_i32(0)
        mut r = w_i32(b)
        mut r = w8(0xFC)
        mut r = wu(11)
        mut r = w8(0)
        mut r = w_get(a)
    }
    if op == WOP_ATOMIC_ADD {
        mut r = w_set(g_w_t0)
        mut r = w_set(g_w_t1)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_get(g_w_t0)
        mut r = w8(0x7C)
        mut r = w_store(0)
    }
    if op == WOP_ATOMIC_CAS {
        // the address and the old value in stack locals
        mut k = g_w_s0 + d - 3
        mut r = w_set(g_w_t0)
        mut r = w_set(g_w_t1)
        mut r = w_set(k)
        mut r = w_get(k)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_set(k + 1)
        mut r = w_get(k + 1)
        mut r = w_get(g_w_t1)
        mut r = w8(0x51)
        mut r = w8(0x04)
        mut r = w8(0x40)
        mut r = w_get(k)
        mut r = w8(0xA7)
        mut r = w_get(g_w_t0)
        mut r = w_store(0)
        mut r = w8(0x0B)
        mut r = w_get(k + 1)
    }
    if op == WOP_ATOMIC_SWAP {
        mut r = w_set(g_w_t0)
        mut r = w_set(g_w_t1)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_get(g_w_t1)
        mut r = w8(0xA7)
        mut r = w_get(g_w_t0)
        mut r = w_store(0)
    }
    if op == WOP_MEM_GROW {
        mut r = w8(0xA7)
        mut r = w8(0x40)
        mut r = w8(0)
        mut r = w8(0xAC)
    }
    if op == WOP_CORO_CREATE {
        // a makes the frame; the arguments go into its slots
        mut r = w_spill(d - b, d)
        mut r = w_get(g_w_s0 + d - b)
        mut r = w_i64(b - 1)
        mut r = w8(0x10)
        mut r = wu(wa_index(a))
        mut r = w_set(g_w_t0)
        if b > 1 {
            mut r = w_get(g_w_t0)
            mut r = w_i64(0)
            mut r = w8(0x52)
            mut r = w8(0x04)
            mut r = w8(0x40)
            mut k = 0
            while k < b - 1 {
                mut r = w_get(g_w_t0)
                mut r = w8(0xA7)
                mut r = w_get(g_w_s0 + d - b + 1 + k)
                mut r = w_store(72 + k * 8)
                mut k = k + 1
            }
            mut r = w8(0x0B)
        }
        mut r = w_get(g_w_t0)
    }
    if op == WOP_CORO_END {
        mut r = w_set(g_w_t0)
        mut r = w_frame_local(24, g_w_t0)
        mut r = w_frame_num(16, 1)
        mut r = w_i64(0)
        mut r = w8(0x0F)
    }
    if op == WOP_UNREACHABLE { mut r = w8(0) }
    if op == WOP_THREAD_WAIT {
        // 0 when the word has another value already
        mut r = w_set(g_w_t0)
        mut r = w8(0xA7)
        mut r = w_load(0)
        mut r = w_get(g_w_t0)
        mut r = w8(0x51)
        mut r = w8(0x04)
        mut r = w8(0x40)
        mut r = w8(0)
        mut r = w8(0x0B)
        mut r = w_i64(0)
    }
    mut r = 0
}

// The number of function f in the module.
fn wa_index(f: i64) (r: i64)
{
    mut r = g_wh_imps * 2 + __mem_load(g_wf_num + f * 8)
}

// Operation i of the function.
// The global of a WebAssembly module that holds word k (2 to 8) of the
// results of retn and ret2: global 2, then those behind the program's.
fn w_ret_global(k: i64) (r: i64)
{
    mut r = 2
    if k >= 3 { mut r = g_glob_n + k }
}

fn w_op(i: i64) (r: i64)
{
    let op: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    mut op = __mem_load(g_wi_op + (g_wi_base + i) * 8)
    mut a = __mem_load(g_wi_a + (g_wi_base + i) * 8)
    mut b = __mem_load(g_wi_b + (g_wi_base + i) * 8)
    if op >= WOP_HOST_CALL {
        mut r = w_own(op, a, b, i)
    } else if op >= INS_I64_LOAD {
        mut r = w_memory(op, a)
    } else if op == INS_PUSH_LOCAL {
        mut r = w_get(a)
    } else if op == INS_POP_LOCAL {
        mut r = w_set(a)
    } else if op == INS_PUSH_I64 {
        mut r = w_i64(a)
    } else if op == INS_PUSH_GLOBAL {
        mut r = w8(0x23)
        mut r = wu(3 + a)
    } else if op == INS_POP_GLOBAL {
        mut r = w8(0x24)
        mut r = wu(3 + a)
    } else if op == INS_POP {
        mut r = w8(0x1A)
    } else if op == INS_CALL {
        mut r = w8(0x10)
        mut r = wu(wa_index(a))
    } else if op == INS_CALL_PTR {
        // the function value lies below its b - 1 arguments
        if b > 1 {
            mut r = w_spill(g_w_d - b, g_w_d)
            mut r = w_fill(g_w_d - b + 1, g_w_d)
            mut r = w_get(g_w_s0 + g_w_d - b)
        }
        mut r = w8(0xA7)
        mut r = w8(0x11)
        mut r = wu(wt_arity(b - 1))
        mut r = w8(0)
    } else if op == INS_PUSH_FN {
        mut r = w_i64(__mem_load(g_wf_tab + a * 8))
    } else if op == INS_I64_NEG {
        // times -1
        mut r = w_i64(-1)
        mut r = w8(0x7E)
    } else if op == INS_I64_EQZ {
        mut r = w_cond(1)
        mut r = w_cmp_done()
    } else if op == INS_PUSH_RET2 {
        mut r = w8(0x23)
        mut r = w8(2)
    } else if op == INS_RET {
        if g_w_al == 1 {
            mut r = w_get(g_w_sv)
            mut r = w8(0x24)
            mut r = w8(0)
        }
        mut r = w8(0x0F)
    } else if op == INS_RET2 {
        // ret2: the second result is in global 2
        mut r = w8(0x24)
        mut r = w8(2)
        if g_w_al == 1 {
            mut r = w_get(g_w_sv)
            mut r = w8(0x24)
            mut r = w8(0)
        }
        mut r = w8(0x0F)
    } else if op == INS_RETN {
        // retn a: the words a down to 2 go to their globals (w_ret_global)
        mut b = a
        while b >= 2 {
            mut r = w8(0x24)
            mut r = wu(w_ret_global(b))
            mut b = b - 1
        }
        if g_w_al == 1 {
            mut r = w_get(g_w_sv)
            mut r = w8(0x24)
            mut r = w8(0)
        }
        mut r = w8(0x0F)
    } else if op == INS_PUSH_RETN {
        // push_retn a
        mut r = w8(0x23)
        mut r = wu(w_ret_global(a))
    } else if op >= INS_BR {
        mut r = w_branch(op, i, a)
    } else {
        mut r = w_binary(op, i)
    }
    mut r = 0
}

// Open the block or the loop (kind 1) of label p, which ends at end.
fn w_open(kind: i64, p: i64, end: i64) (r: i64)
{
    __mem_store(g_ws_kind + g_ws_n * 8, kind)
    __mem_store(g_ws_lab + g_ws_n * 8, p)
    __mem_store(g_ws_end + g_ws_n * 8, end)
    mut g_ws_n = g_ws_n + 1
    mut r = w8(2 + kind)
    mut r = w8(0x40)
}

// The blocks and loops that end or start at place i.
fn w_scopes(i: i64) (r: i64)
{
    let more: i64 = 0
    let p: i64 = 0
    let e: i64 = 0
    mut more = 1
    while more == 1 {
        mut more = 0
        if g_ws_n > 0 {
            if __mem_load(g_ws_end + (g_ws_n - 1) * 8) == i {
                mut r = w8(0x0B)
                mut g_ws_n = g_ws_n - 1
                mut more = 1
            }
        }
    }
    // what starts here, from the outermost: the list of blocks has the
    // one that ends last in front
    mut e = __mem_load(g_wp_loop + i * 8)
    mut p = __mem_load(g_wp_head + i * 8)
    while p >= 0 {
        if e >= p {
            mut r = w_open(1, i, e)
            mut e = 0
        }
        mut r = w_open(0, p, p)
        mut p = __mem_load(g_wp_next + p * 8)
        if p == 0 { mut p = -1 }
    }
    if e > 0 {
        mut r = w_open(1, i, e)
    }
    mut r = 0
}

// The number of every label for br_table; the start of the function is
// number 0.  Returns how many there are.
fn wa_segments(n: i64) (r: i64)
{
    let i: i64 = 0
    let k: i64 = 0
    mut k = 0
    __mem_store(g_wp_seg, 0)
    mut i = 1
    while i <= n {
        if __mem_load(g_wp_tgt + i * 8) == 1 {
            mut k = k + 1
            __mem_store(g_wp_seg + i * 8, k)
        }
        mut i = i + 1
    }
    mut r = k + 1
}

// The start of a function that uses br_table: a coroutine takes its slots
// and its operand stack from the frame, then the loop, the blocks and the
// table.
fn w_disp_begin(slots: i64) (r: i64)
{
    let k: i64 = 0
    if g_w_co == 1 {
        mut r = w8(0x23)
        mut r = w8(1)
        mut r = w8(0xA7)
        mut r = w_set(g_w_fr)
        mut k = 0
        while k < slots {
            mut r = w_get(g_w_fr)
            mut r = w_load(72 + k * 8)
            mut r = w_set(k)
            mut k = k + 1
        }
        mut k = 0
        while k < g_w_ymax {
            mut r = w_get(g_w_fr)
            mut r = w_load(80 + (slots + k) * 8)
            mut r = w_set(g_w_s0 + k)
            mut k = k + 1
        }
        mut r = w_get(g_w_fr)
        mut r = w_load(0)
        mut r = w8(0xA7)
        mut r = w_set(g_w_pc)
    }
    mut r = w8(3)
    mut r = w8(0x40)
    mut k = 0
    while k < g_w_segs + g_w_co {
        mut r = w8(2)
        mut r = w8(0x40)
        mut k = k + 1
    }
    mut r = w_get(g_w_pc)
    mut r = w8(0x0E)
    mut r = wu(g_w_segs - 1)
    mut k = 0
    while k < g_w_segs {
        mut r = wu(k)
        mut k = k + 1
    }
    mut r = w8(0x0B)
}

// The end of such a function: a coroutine is suspended here, with the
// label where it goes on in g_w_pc.
fn w_disp_end(slots: i64) (r: i64)
{
    let k: i64 = 0
    mut r = w8(0)
    if g_w_co == 1 {
        mut r = w8(0x0B)
        mut r = w_get(g_w_fr)
        mut r = w_get(g_w_pc)
        mut r = w8(0xAD)
        mut r = w_store(0)
        mut k = 0
        while k < slots {
            mut r = w_frame_local(72 + k * 8, k)
            mut k = k + 1
        }
        mut k = 0
        while k < g_w_ymax {
            mut r = w_frame_local(80 + (slots + k) * 8, g_w_s0 + k)
            mut k = k + 1
        }
        mut r = w_i64(0)
        mut r = w8(0x0F)
    }
    mut r = w8(0x0B)
}

// Write the function being read: its list of operations is complete.
fn wa_function() (r: i64)
{
    let n: i64 = 0
    let i: i64 = 0
    let slots: i64 = 0
    let params: i64 = 0
    let d: i64 = 0
    let live: i64 = 0
    mut n = wa_here()
    mut slots = g_loc_n - g_loc_base
    mut params = g_par_n
    mut g_w_co = is_coro()
    if g_w_co == 1 { mut params = 0 }
    mut r = wa_depths(n)
    if g_errors == 0 {
        mut g_w_disp = g_w_co
        if g_w_co == 0 {
            if wa_shape(n) == 0 { mut g_w_disp = 1 }
        }
        mut g_w_t0 = slots
        mut g_w_t1 = slots + 1
        mut g_w_s0 = slots + 2
        mut g_w_pc = slots + 2 + g_w_max
        mut g_w_fr = g_w_pc + 1
        mut g_w_sv = g_w_pc + 2
        mut g_w_ka = g_w_pc + 3
        mut g_w_v0 = g_w_pc + 4
        mut g_wv_slots = slots
        __mem_store(g_w_body + 8, 0)
        // the locals: i64 for the slots and the stack, three i32; a
        // kernel with vectors has a fourth i32 and its v128
        if (g_kern == 1) & (g_wv_on == 1) {
            mut r = w8(3)
        } else {
            mut r = w8(2)
        }
        mut r = wu(slots - params + 2 + g_w_max)
        mut r = w8(0x7E)
        if (g_kern == 1) & (g_wv_on == 1) {
            mut r = w8(4)
            mut r = w8(0x7F)
            mut r = wu(2 * slots + 8)
            mut r = w8(0x7B)
        } else {
            mut r = w8(3)
            mut r = w8(0x7F)
        }
        if g_w_al == 1 {
            mut r = w8(0x23)
            mut r = w8(0)
            mut r = w_set(g_w_sv)
        }
        mut g_w_sp = 0
        mut g_w_cmp = 0
        mut g_ws_n = 0
        mut g_w_seg = 0
        if g_w_disp == 1 {
            mut g_w_segs = wa_segments(n)
            mut r = w_disp_begin(slots)
        }
        mut live = 1
        mut i = 0
        while i <= n {
            mut d = __mem_load(g_wp_dep + i * 8)
            if __mem_load(g_wp_tgt + i * 8) == 1 {
                // the operand stack waits in the stack locals here
                if live == 1 {
                    if g_w_sp == 0 { mut r = w_spill(0, d) }
                }
                mut g_w_sp = 1
                if g_w_disp == 1 {
                    if i > 0 {
                        mut r = w8(0x0B)
                        mut g_w_seg = g_w_seg + 1
                    }
                }
            }
            if g_w_disp == 0 { mut r = w_scopes(i) }
            mut live = 0
            if d >= 0 {
                mut live = 1
                if i < n {
                    if g_w_sp == 1 { mut r = w_fill(0, d) }
                    mut g_w_sp = 0
                    mut g_w_d = d
                    mut r = w_op(i)
                    mut live = 1 - wa_ends(__mem_load(g_wi_op + (g_wi_base + i) * 8))
                }
            }
            mut i = i + 1
        }
        if g_w_disp == 1 {
            mut r = w_disp_end(slots)
        }
        // nothing runs past the end of a function
        mut r = w8(0)
        mut r = w8(0x0B)
        __mem_store(g_wf_off + g_scope * 8, __mem_load(g_w_code + 8))
        mut r = wb_sized(g_w_code, g_w_body)
        __mem_store(g_wf_len + g_scope * 8, __mem_load(g_w_code + 8) - __mem_load(g_wf_off + g_scope * 8))
    }
    mut r = 0
}

// The start and the end of a function in the text (called with g_depth
// counting it).
fn wa_func_begin() (r: i64)
{
    __mem_store(g_wi_stack + g_depth * 8, g_wi_base)
    mut g_wi_base = g_wi_n
    mut r = wa_drop()
}

fn wa_func_end() (r: i64)
{
    if g_phase == 2 {
        if g_w_dry == 0 {
            if g_w_drop == 0 { mut r = wa_function() }
        }
    }
    mut g_wi_n = g_wi_base
    mut g_wi_base = __mem_load(g_wi_stack + g_depth * 8)
    mut r = 0
}

// Set g_w_drop for the function g_scope.
fn wa_drop() (r: i64)
{
    mut g_w_drop = 0
    if g_phase == 2 {
        if g_w_dry == 0 {
            if g_scope > 0 {
                mut g_w_drop = 1 - __mem_load(g_wf_live + g_scope * 8)
            }
        }
    }
    mut r = 0
}

// --- the module ---

// The type whose bytes are in g_w_tmp: its number, the same for the same
// bytes.
fn wt_number() (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let found: i64 = 0
    mut found = -1
    mut n = __mem_load(g_w_tmp + 8)
    mut a = __mem_load(g_w_tmp)
    mut i = 0
    while i < g_wt_n {
        if found < 0 {
            if __mem_load(g_wt_len + i * 8) == n {
                mut b = __mem_load(g_w_types) + __mem_load(g_wt_off + i * 8)
                mut found = i
                mut j = 0
                while j < n {
                    if __byte_load(a, j) != __byte_load(b, j) {
                        mut found = -1
                        mut j = n
                    }
                    mut j = j + 1
                }
            }
        }
        mut i = i + 1
    }
    if found < 0 {
        mut found = g_wt_n
        __mem_store(g_wt_off + found * 8, __mem_load(g_w_types + 8))
        __mem_store(g_wt_len + found * 8, n)
        mut r = wb_copy(g_w_types, a, n)
        mut g_wt_n = g_wt_n + 1
    }
    mut r = found
}

// The type of a function of the program with n parameters.
fn wt_arity(n: i64) (r: i64)
{
    let i: i64 = 0
    mut r = __mem_load(g_wt_ar + n * 8) - 1
    if r < 0 {
        __mem_store(g_w_tmp + 8, 0)
        mut r = wb8(g_w_tmp, 0x60)
        mut r = wbu(g_w_tmp, n)
        mut i = 0
        while i < n {
            mut r = wb8(g_w_tmp, 0x7E)
            mut i = i + 1
        }
        mut r = wb8(g_w_tmp, 1)
        mut r = wb8(g_w_tmp, 0x7E)
        mut r = wt_number()
        __mem_store(g_wt_ar + n * 8, r + 1)
    }
}

// The type that type t of the host has in WebAssembly (an address and a
// length are both i32).
fn wt_value(t: i64) (r: i64)
{
    mut r = 0x7F
    if t == 7 { mut r = 0x7E }
    if t == 8 { mut r = 0x7E }
    if t == 9 { mut r = 0x7D }
    if t == 10 { mut r = 0x7C }
}

// The type of a function of the host (or an exported one) with the n
// types at place par and the result res.
fn wt_host(par: i64, n: i64, res: i64) (r: i64)
{
    let i: i64 = 0
    let t: i64 = 0
    __mem_store(g_w_tmp + 8, 0)
    mut r = wb8(g_w_tmp, 0x60)
    mut r = wbu(g_w_tmp, host_slots(par, n))
    mut i = 0
    while i < n {
        mut t = __byte_load(g_wh_types, par + i)
        mut r = wb8(g_w_tmp, wt_value(t))
        if t > 16 { mut r = wb8(g_w_tmp, 0x7F) }
        mut i = i + 1
    }
    if res == 0 {
        mut r = wb8(g_w_tmp, 0)
    } else if res > 16 {
        mut r = wb8(g_w_tmp, 2)
        mut r = wb8(g_w_tmp, 0x7F)
        mut r = wb8(g_w_tmp, 0x7F)
    } else {
        mut r = wb8(g_w_tmp, 1)
        mut r = wb8(g_w_tmp, wt_value(res))
    }
    mut r = wt_number()
}

// The word of the DFVM on top becomes a value of type t for the host.
fn w_to_host(t: i64) (r: i64)
{
    mut r = 0
    if t == 9 {
        mut r = w8(0xBF)
        mut r = w8(0xB6)
    } else if t == 10 {
        mut r = w8(0xBF)
    } else if wt_value(t) == 0x7F { mut r = w8(0xA7) }
    mut r = 0
}

// And a value of type t of the host becomes a word of the DFVM: numbers
// of fewer bits are cut to their type, and any bool but 0 is 1.
fn w_from_host(t: i64) (r: i64)
{
    if t == 1 { mut r = w8(0xC0) }
    if t == 3 { mut r = w8(0xC1) }
    if t == 2 {
        mut r = w_i32(255)
        mut r = w8(0x71)
    }
    if t == 4 {
        mut r = w_i32(65535)
        mut r = w8(0x71)
    }
    if t == 12 {
        mut r = w_i32(0)
        mut r = w8(0x47)
    }
    if t == 9 { mut r = w8(0xBB) }
    if t == 9 { mut r = w8(0xBD) }
    if t == 10 { mut r = w8(0xBD) }
    if wt_value(t) == 0x7F {
        mut r = 0xAD
        if t == 1 { mut r = 0xAC }
        if t == 3 { mut r = 0xAC }
        if t == 5 { mut r = 0xAC }
        mut r = w8(r)
    }
    mut r = 0
}

// The shim of function h of the host: parameters of 64 bits, the call of
// the import, one result of 64 bits.
fn wa_shim(h: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let par: i64 = 0
    let slot: i64 = 0
    let t: i64 = 0
    let res: i64 = 0
    __mem_store(g_w_body + 8, 0)
    mut r = w8(0)
    mut par = __mem_load(g_wh_par + h * 8)
    mut n = __mem_load(g_wh_np + h * 8)
    mut slot = 0
    mut i = 0
    while i < n {
        mut t = __byte_load(g_wh_types, par + i)
        mut r = w_get(slot)
        mut r = w_to_host(t)
        mut slot = slot + 1
        if t > 16 {
            mut r = w_get(slot)
            mut r = w8(0xA7)
            mut slot = slot + 1
        }
        mut i = i + 1
    }
    mut r = w8(0x10)
    mut r = wu(__mem_load(g_wh_imp + h * 8) - 1)
    mut res = __mem_load(g_wh_res + h * 8)
    if res == 0 {
        // os_exit does not return
        if h + 1 == __mem_load(g_wh_bid + 56 * 8) { mut r = w8(0) }
        mut r = w_i64(0)
    } else {
        if res > 16 {
            // the length is the second result, in global 2
            mut r = w8(0xAD)
            mut r = w8(0x24)
            mut r = w8(2)
        }
        mut r = w_from_host(res)
    }
    mut r = w8(0x0B)
    mut r = wb_sized(g_w_sec, g_w_body)
}

// The function that the host calls for .export line x.
fn wa_export(x: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let par: i64 = 0
    let slot: i64 = 0
    let t: i64 = 0
    let res: i64 = 0
    __mem_store(g_w_body + 8, 0)
    mut r = w8(0)
    mut par = __mem_load(g_wx_par + x * 8)
    mut n = __mem_load(g_wx_np + x * 8)
    mut slot = 0
    mut i = 0
    while i < n {
        mut t = __byte_load(g_wh_types, par + i)
        mut r = w_get(slot)
        mut r = w_from_host(t)
        mut slot = slot + 1
        if t > 16 {
            mut r = w_get(slot)
            mut r = w8(0xAD)
            mut slot = slot + 1
        }
        mut i = i + 1
    }
    mut r = w8(0x10)
    mut r = wu(wa_index(__mem_load(g_wx_fn + x * 8)))
    mut res = __mem_load(g_wx_res + x * 8)
    if res == 0 {
        mut r = w8(0x1A)
    } else {
        mut r = w_to_host(res)
        if res > 16 {
            mut r = w8(0x23)
            mut r = w8(2)
            mut r = w8(0xA7)
        }
    }
    mut r = w8(0x0B)
    mut r = wb_sized(g_w_sec, g_w_body)
}

// The function main(argc, argv) for the host: f is main of the program.
fn wa_main(f: i64) (r: i64)
{
    let i: i64 = 0
    __mem_store(g_w_body + 8, 0)
    mut r = w8(0)
    mut i = 0
    while i < __mem_load(g_fn_params + f * 8) {
        mut r = w_get(i)
        mut r = w8(0xAD)
        mut i = i + 1
    }
    mut r = w8(0x10)
    mut r = wu(wa_index(f))
    mut r = w8(0xA7)
    mut r = w8(0x0B)
    mut r = wb_sized(g_w_sec, g_w_body)
}

// Mark what function f uses, and the functions that these use.  work
// holds the functions marked and not looked at yet.
fn wa_reach(f: i64, work: i64) (r: i64)
{
    let n: i64 = 0
    let g: i64 = 0
    let e: i64 = 0
    let t: i64 = 0
    mut n = 0
    if __mem_load(g_wf_live + f * 8) == 0 {
        __mem_store(g_wf_live + f * 8, 1)
        __mem_store(work, f)
        mut n = 1
    }
    while n > 0 {
        mut n = n - 1
        mut g = __mem_load(work + n * 8)
        mut e = __mem_load(g_we_head + g * 8)
        while e > 0 {
            mut t = __mem_load(g_we_to + (e - 1) * 8)
            if t == -1 { mut g_w_alloca = 1 }
            if t <= -2 { __mem_store(g_wh_imp + (-2 - t) * 8, 1) }
            if t >= 4294967296 {
                mut t = t - 4294967296
                __mem_store(g_wf_tab + t * 8, 1)
            }
            if t > 0 {
                if __mem_load(g_wf_live + t * 8) == 0 {
                    __mem_store(g_wf_live + t * 8, 1)
                    __mem_store(work + n * 8, t)
                    mut n = n + 1
                }
            }
            mut e = __mem_load(g_we_next + (e - 1) * 8)
        }
    }
    mut r = 0
}

// 1 when one of the functions of the host in use or an exported one has a
// string or a slice in its declaration: the host needs memory for what it
// passes.
fn wa_host_memory() (r: i64)
{
    let i: i64 = 0
    mut r = 0
    mut i = g_wh_own
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            if wa_has_memory(__mem_load(g_wh_par + i * 8), __mem_load(g_wh_np + i * 8), __mem_load(g_wh_res + i * 8)) == 1 { mut r = 1 }
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_wx_n {
        if wa_has_memory(__mem_load(g_wx_par + i * 8), __mem_load(g_wx_np + i * 8), __mem_load(g_wx_res + i * 8)) == 1 { mut r = 1 }
        mut i = i + 1
    }
}

fn wa_has_memory(par: i64, n: i64, res: i64) (r: i64)
{
    let i: i64 = 0
    mut r = 0
    if res >= 13 { mut r = 1 }
    mut i = 0
    while i < n {
        if __byte_load(g_wh_types, par + i) >= 13 { mut r = 1 }
        mut i = i + 1
    }
}

// What the module holds: the functions that can be reached from main (its
// function number, or 0) and the exported functions, with their numbers,
// the function values and the imports; and where the data lies.
fn wa_plan(mainf: i64) (r: i64)
{
    let i: i64 = 0
    let work: i64 = 0
    let at: i64 = 0
    let coros: i64 = 0
    mut work = alloc((g_wf_n + 2) * 8)
    mut g_w_alloca = 0
    if mainf > 0 { mut r = wa_reach(mainf, work) }
    mut i = 0
    while i < g_wx_n {
        mut r = wa_reach(__mem_load(g_wx_fn + i * 8), work)
        mut i = i + 1
    }
    mut i = wa_host_memory()
    if mainf > 0 {
        if __mem_load(g_fn_params + mainf * 8) > 1 { mut i = 1 }
    }
    if i == 1 {
        mut r = wa_reach(wa_rtl(31), work)
        mut r = wa_reach(wa_rtl(37), work)
    }
    mut g_wf_lives = 0
    mut g_wf_tabs = 0
    mut coros = 0
    mut i = 1
    while i <= g_wf_n {
        if __mem_load(g_wf_live + i * 8) == 1 {
            __mem_store(g_wf_num + i * 8, g_wf_lives)
            mut g_wf_lives = g_wf_lives + 1
            if __mem_load(g_wf_tab + i * 8) == 1 {
                mut g_wf_tabs = g_wf_tabs + 1
                __mem_store(g_wf_tab + i * 8, g_wf_tabs)
                if __mem_load(g_fn_coro + i * 8) == 1 { mut coros = 1 }
            }
        }
        mut i = i + 1
    }
    mut g_wh_imps = 0
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) == 1 {
            mut g_wh_imps = g_wh_imps + 1
            __mem_store(g_wh_imp + i * 8, g_wh_imps)
        }
        mut i = i + 1
    }
    // The memory: 4096 bytes that nothing uses, 1024 bytes of the runtime,
    // the frame sizes of the coroutines, the stack, the strings.
    mut at = 4096 + 1024
    mut g_w_atab = 0
    if coros == 1 {
        mut g_w_atab = at
        mut at = at + ((g_wf_tabs + 2) / 2) * 16
    }
    mut g_w_astk = at
    if g_w_alloca == 1 { mut at = at + 1048576 }
    mut g_w_astr = at
    mut r = 0
}

// Put the part of the module in g_w_sec into it, as section id.
fn wa_section(id: i64) (r: i64)
{
    mut r = wb8(g_w_mod, id)
    mut r = wb_sized(g_w_mod, g_w_sec)
    __mem_store(g_w_sec + 8, 0)
    mut r = 0
}

// A name given as a string literal.
fn ws_lit(s: string) (r: i64)
{
    mut r = wb_name(g_w_sec, s, str_len(s))
}

// The symbol idx as a name.
fn ws_sym(idx: i64) (r: i64)
{
    mut r = wb_name(g_w_sec, g_src + __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
}

// One export: the name is written already; kind 0 a function, 2 the
// memory, and the number.
fn ws_export(kind: i64, n: i64) (r: i64)
{
    mut r = wb8(g_w_sec, kind)
    mut r = wbu(g_w_sec, n)
}

// The start of a piece of data for address a, n bytes.
fn ws_data(a: i64, n: i64) (r: i64)
{
    mut r = wb8(g_w_sec, 0)
    mut r = wb8(g_w_sec, 0x41)
    mut r = wbs(g_w_sec, a)
    mut r = wb8(g_w_sec, 0x0B)
    mut r = wbu(g_w_sec, n)
}

fn ws64(v: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < 8 {
        mut r = wb8(g_w_sec, v >> (i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// 1 when the export name idx (a symbol) is the string lit.
fn wa_sym_is(idx: i64, lit: string) (r: i64)
{
    mut g_ws = __mem_load(g_sym_ptr + idx * 8)
    mut g_wl = __mem_load(g_sym_len + idx * 8)
    mut r = word_is(lit)
}

// The section with the declarations of the functions between the program
// and the host, for the host: its name is "alang", and it holds a line of
// text for each one, "extern NAME TYPE ... : TYPE" and "export ...".
fn wa_decls() (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    mut n = 0
    mut r = ws_lit("alang")
    mut i = g_wh_own
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            mut r = wb_copy(g_w_sec, "extern ", 7)
            mut r = wb_copy(g_w_sec, __mem_load(g_wh_name + i * 8), __mem_load(g_wh_txt + i * 8))
            mut r = wb8(g_w_sec, 10)
            mut n = n + 1
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_wx_n {
        mut r = wb_copy(g_w_sec, "export ", 7)
        mut r = wb_copy(g_w_sec, g_src + __mem_load(g_sym_ptr + __mem_load(g_wx_sym + i * 8) * 8), __mem_load(g_wx_txt + i * 8))
        mut r = wb8(g_w_sec, 10)
        mut n = n + 1
        mut i = i + 1
    }
    if n > 0 {
        mut r = wa_section(0)
    }
    __mem_store(g_w_sec + 8, 0)
    mut r = 0
}

// The section with the names of the functions, which a browser shows in
// its messages.
fn wa_names() (r: i64)
{
    let i: i64 = 0
    let b: i64 = 0
    let idx: i64 = 0
    mut b = wb_new()
    mut r = wbu(b, g_wh_imps + g_wf_lives)
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            mut r = wbu(b, __mem_load(g_wh_imp + i * 8) - 1)
            mut r = wb_name(b, __mem_load(g_wh_name + i * 8), __mem_load(g_wh_len + i * 8))
        }
        mut i = i + 1
    }
    mut i = 1
    while i <= g_wf_n {
        if __mem_load(g_wf_live + i * 8) == 1 {
            mut idx = __mem_load(g_wf_sym + i * 8)
            mut r = wbu(b, wa_index(i))
            mut r = wb_name(b, g_src + __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
        }
        mut i = i + 1
    }
    mut r = ws_lit("name")
    mut r = wb8(g_w_sec, 1)
    mut r = wb_sized(g_w_sec, b)
    mut r = wa_section(0)
}

// Write the module: mainf is the function number of main, or 0.
fn wa_module(path: i64, mainf: i64) (r: i64)
{
    let i: i64 = 0
    let n: i64 = 0
    let idx: i64 = 0
    let own: i64 = 0
    let end: i64 = 0
    let allocs: i64 = 0
    let funcs: i64 = 0
    let imports: i64 = 0
    // own: the first function behind those of the program
    mut own = g_wh_imps * 2 + g_wf_lives
    mut n = g_wh_imps + g_wf_lives + g_wx_n
    if mainf > 0 { mut n = n + 1 }
    // functions: their types (which fills the list of types)
    mut r = wbu(g_w_sec, n)
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            mut r = wbu(g_w_sec, wt_arity(host_slots(__mem_load(g_wh_par + i * 8), __mem_load(g_wh_np + i * 8))))
        }
        mut i = i + 1
    }
    mut i = 1
    while i <= g_wf_n {
        if __mem_load(g_wf_live + i * 8) == 1 {
            mut n = __mem_load(g_fn_params + i * 8)
            if __mem_load(g_fn_coro + i * 8) == 1 { mut n = 0 }
            mut r = wbu(g_w_sec, wt_arity(n))
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_wx_n {
        mut r = wbu(g_w_sec, wt_host(__mem_load(g_wx_par + i * 8), __mem_load(g_wx_np + i * 8), __mem_load(g_wx_res + i * 8)))
        mut i = i + 1
    }
    // main is (i32, i32) -> i32: types 5 in three places of g_wh_types
    if mainf > 0 {
        __byte_store(g_wh_types, g_wh_types_n, 5)
        __byte_store(g_wh_types, g_wh_types_n + 1, 5)
        mut r = wbu(g_w_sec, wt_host(g_wh_types_n, 2, 5))
    }
    mut funcs = g_w_sec
    mut g_w_sec = wb_new()
    // imports
    mut r = wbu(g_w_sec, g_wh_imps)
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 {
            if i < g_wh_own {
                mut r = ws_lit("alang")
            } else {
                mut r = ws_lit("host")
            }
            mut r = wb_name(g_w_sec, __mem_load(g_wh_name + i * 8), __mem_load(g_wh_len + i * 8))
            mut r = wb8(g_w_sec, 0)
            mut r = wbu(g_w_sec, wt_host(__mem_load(g_wh_par + i * 8), __mem_load(g_wh_np + i * 8), __mem_load(g_wh_res + i * 8)))
        }
        mut i = i + 1
    }
    mut imports = g_w_sec
    mut g_w_sec = wb_new()
    // the header: \0asm, version 1
    mut r = wb_copy(g_w_mod, "xasm", 4)
    __byte_store(__mem_load(g_w_mod), 0, 0)
    mut r = wb8(g_w_mod, 1)
    mut r = wb8(g_w_mod, 0)
    mut r = wb8(g_w_mod, 0)
    mut r = wb8(g_w_mod, 0)
    // 1 types, 2 imports, 3 functions
    mut r = wbu(g_w_sec, g_wt_n)
    mut r = wb_copy(g_w_sec, __mem_load(g_w_types), __mem_load(g_w_types + 8))
    mut r = wa_section(1)
    if g_wh_imps > 0 {
        mut g_w_sec = imports
        mut r = wa_section(2)
    }
    mut g_w_sec = funcs
    mut r = wa_section(3)
    // 4 the table of the function values; entry 0 stays empty
    mut r = wb8(g_w_sec, 1)
    mut r = wb8(g_w_sec, 0x70)
    mut r = wb8(g_w_sec, 0)
    mut r = wbu(g_w_sec, g_wf_tabs + 1)
    mut r = wa_section(4)
    // 5 the memory: the data, then whole pages
    mut end = g_w_astr + g_strs_pos
    mut r = wb8(g_w_sec, 1)
    mut r = wb8(g_w_sec, 0)
    mut r = wbu(g_w_sec, (end + 65535) / 65536)
    mut r = wa_section(5)
    // 6 globals: the stack pointer, the running coroutine, the second
    // result, then those of the program, then the words 3 to 8 of the
    // results of retn (w_ret_global)
    mut r = wbu(g_w_sec, 9 + g_glob_n)
    mut r = wb8(g_w_sec, 0x7F)
    mut r = wb8(g_w_sec, 1)
    mut r = wb8(g_w_sec, 0x41)
    mut r = wbs(g_w_sec, g_w_astr)
    mut r = wb8(g_w_sec, 0x0B)
    mut i = 0
    while i < 8 + g_glob_n {
        mut n = 0
        if i >= 2 {
            if i < 2 + g_glob_n { mut n = __mem_load(g_glob_val + (i - 2) * 8) }
        }
        mut r = wb8(g_w_sec, 0x7E)
        mut r = wb8(g_w_sec, 1)
        mut r = wb8(g_w_sec, 0x42)
        mut r = wbs(g_w_sec, n)
        mut r = wb8(g_w_sec, 0x0B)
        mut i = i + 1
    }
    mut r = wa_section(6)
    // 7 exports
    mut allocs = 0
    if __mem_load(g_wf_live + wa_rtl(31) * 8) == 1 {
        if __mem_load(g_wf_live + wa_rtl(37) * 8) == 1 { mut allocs = 2 }
    }
    mut n = 1 + allocs + g_wx_n
    if mainf > 0 { mut n = n + 1 }
    mut r = wbu(g_w_sec, n)
    mut r = ws_lit("memory")
    mut r = ws_export(2, 0)
    if allocs == 2 {
        mut r = ws_lit("alang.alloc")
        mut r = ws_export(0, wa_index(wa_rtl(31)))
        mut r = ws_lit("alang.release")
        mut r = ws_export(0, wa_index(wa_rtl(37)))
    }
    mut i = 0
    while i < g_wx_n {
        mut idx = __mem_load(g_wx_sym + i * 8)
        mut n = wa_sym_is(idx, "memory")
        if mainf > 0 { mut n = n + wa_sym_is(idx, "main") }
        if n > 0 {
            mut r = fail_file("an exported function cannot be called memory or main")
        }
        mut r = ws_sym(idx)
        mut r = ws_export(0, own + i)
        mut i = i + 1
    }
    if mainf > 0 {
        mut r = ws_lit("main")
        mut r = ws_export(0, own + g_wx_n)
    }
    mut r = wa_section(7)
    // 9 the function values 1, 2, ...
    if g_wf_tabs > 0 {
        mut r = wb8(g_w_sec, 1)
        mut r = wb8(g_w_sec, 0)
        mut r = wb8(g_w_sec, 0x41)
        mut r = wb8(g_w_sec, 1)
        mut r = wb8(g_w_sec, 0x0B)
        mut r = wbu(g_w_sec, g_wf_tabs)
        mut i = 1
        while i <= g_wf_n {
            if __mem_load(g_wf_tab + i * 8) > 0 {
                mut r = wbu(g_w_sec, wa_index(i))
            }
            mut i = i + 1
        }
        mut r = wa_section(9)
    }
    // 10 the code, in the order of the types in section 3
    mut n = g_wh_imps + g_wf_lives + g_wx_n
    if mainf > 0 { mut n = n + 1 }
    mut r = wbu(g_w_sec, n)
    mut i = 0
    while i < g_wh_n {
        if __mem_load(g_wh_imp + i * 8) > 0 { mut r = wa_shim(i) }
        mut i = i + 1
    }
    mut i = 1
    while i <= g_wf_n {
        if __mem_load(g_wf_live + i * 8) == 1 {
            mut r = wb_copy(g_w_sec, __mem_load(g_w_code) + __mem_load(g_wf_off + i * 8), __mem_load(g_wf_len + i * 8))
        }
        mut i = i + 1
    }
    mut i = 0
    while i < g_wx_n {
        mut r = wa_export(i)
        mut i = i + 1
    }
    if mainf > 0 { mut r = wa_main(mainf) }
    mut r = wa_section(10)
    // 11 the data: for the coroutines the number of function values and
    // the frame sizes, then the strings
    mut n = 0
    if g_w_atab > 0 { mut n = n + 2 }
    if g_strs_pos > 0 { mut n = n + 1 }
    if n > 0 {
        mut r = wbu(g_w_sec, n)
        if g_w_atab > 0 {
            mut r = ws_data(4096 + 256, 8)
            mut r = ws64(g_wf_tabs)
            mut r = ws_data(g_w_atab, (g_wf_tabs + 1) * 8)
            mut r = ws64(0)
            mut i = 1
            while i <= g_wf_n {
                if __mem_load(g_wf_tab + i * 8) > 0 {
                    mut n = 0
                    if __mem_load(g_fn_coro + i * 8) == 1 {
                        mut n = coro_frame_size(__mem_load(g_fn_slots + i * 8))
                    }
                    mut r = ws64(n)
                }
                mut i = i + 1
            }
        }
        if g_strs_pos > 0 {
            mut r = ws_data(g_w_astr, g_strs_pos)
            mut r = wb_copy(g_w_sec, g_strs, g_strs_pos)
        }
        mut r = wa_section(11)
    }
    mut r = wa_decls()
    if g_w_strip == 0 { mut r = wa_names() }
    if g_errors == 0 {
        mut r = write_file(path, __mem_load(g_w_mod), __mem_load(g_w_mod + 8))
    } else {
        mut r = 1
    }
}

// The memory for all this, before phase 0.
fn wa_init() (r: i64)
{
    mut g_wi_cap = 4096
    mut g_wi_op = alloc(g_wi_cap * 8)
    mut g_wi_a = alloc(g_wi_cap * 8)
    mut g_wi_b = alloc(g_wi_cap * 8)
    mut g_wi_line = alloc(g_wi_cap * 8)
    mut g_wi_stack = alloc(1024)
    mut g_wp_cap = 1
    mut g_we_cap = 4096
    mut g_we_to = alloc(g_we_cap * 8)
    mut g_we_next = alloc(g_we_cap * 8)
    mut g_w_body = wb_new()
    mut g_w_code = wb_new()
    mut g_w_types = wb_new()
    mut g_w_mod = wb_new()
    mut g_w_sec = wb_new()
    mut g_w_tmp = wb_new()
    mut g_wt_off = alloc(131072)
    mut g_wt_len = alloc(131072)
    mut g_wt_ar = alloc(4096)
    mut g_w_dry = 0
    mut r = wa_host_init()
    // the runtime comes whole; what the program does not use is left out
    // of the module
    mut g_rtl_need = 2
    mut g_rtl_heap = 1
    mut g_rtl_mem = 1
    mut g_rtl_par = 1
    mut g_rtl_sch = 1
    mut g_rtl_bnd = 1
    mut g_rtl_num = 1
    mut g_rtl_web = 1
    mut r = 0
}

// Phase 2 for a module, twice, and the module.  Returns 0, or 1 after an
// error.
fn wa_assemble(path: i64) (r: i64)
{
    let idx: i64 = 0
    let mainf: i64 = 0
    let i: i64 = 0
    mut mainf = 0
    mut idx = main_symbol()
    if idx >= 0 {
        mut mainf = __mem_load(g_sym_aux + idx * 8)
        if __mem_load(g_fn_params + mainf * 8) > 2 {
            mut r = fail_file("main takes at most 2 parameters (argc and argv)")
        }
        if __mem_load(g_fn_coro + mainf * 8) == 1 {
            mut r = fail_file("main cannot be a coroutine")
        }
    } else if g_wx_n == 0 {
        mut r = fail_file("no function named main and no exported function")
    }
    mut g_wf_n = g_scope_next
    mut g_wf_sym = alloc((g_wf_n + 2) * 8)
    mut g_wf_off = alloc((g_wf_n + 2) * 8)
    mut g_wf_len = alloc((g_wf_n + 2) * 8)
    mut g_wf_live = alloc((g_wf_n + 2) * 8)
    mut g_wf_num = alloc((g_wf_n + 2) * 8)
    mut g_wf_tab = alloc((g_wf_n + 2) * 8)
    mut g_we_head = alloc((g_wf_n + 2) * 8)
    mut i = 0
    while i < g_sym_count {
        if __mem_load(g_sym_kind + i * 8) == 2 {
            __mem_store(g_wf_sym + __mem_load(g_sym_aux + i * 8) * 8, i)
        }
        mut i = i + 1
    }
    mut g_strs = alloc(g_strs_pos + 16)
    mut g_phase = 2
    mut g_emit = 1
    if g_errors == 0 {
        mut g_w_dry = 1
        mut g_strs_pos = 0
        mut r = run_pass()
        mut g_w_dry = 0
    }
    if g_errors == 0 {
        mut r = wa_plan(mainf)
        mut g_strs_pos = 0
        mut r = run_pass()
    }
    if g_errors == 0 {
        mut r = wa_module(path, mainf)
    } else {
        mut r = 1
    }
}
