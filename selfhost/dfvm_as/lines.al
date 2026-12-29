// DFVM assembler (selfhost/dfvm_as.al): the declarations of the text, lines and crash reports.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Declarations and lines ===

// An error that belongs to the whole file, not to a line.
fn fail_file(msg: string) (r: i64)
{
    mut g_errors = g_errors + 1
    mut r = put(2, g_in_path)
    mut r = put(2, ": error: ")
    mut r = put(2, msg)
    mut r = put_nl(2)
    mut r = 0
}

// "param": the slot is filled from the arguments of the call.  The
// parameters must be the first lines of a function, because a call puts
// its arguments into the first slots.
fn do_param(slot: i64) (r: i64)
{
    if g_par_open == 0 {
        mut r = fail_word("param after other lines of the function")
    } else {
        // A coroutine finds its arguments in its frame (a64_coro_entry).
        if g_fmt >= 2 {
            if g_kern == 1 {
                if g_kreg == 1 {
                    if g_isa == ISA_AARCH64 { mut r = a64_r_param(slot) }
                    if g_isa == ISA_X86_64 { mut r = x64_r_param(slot) }
                } else {
                    if g_isa == ISA_AARCH64 { mut r = a64_k_param(slot) }
                    if g_isa == ISA_X86_64 { mut r = x64_k_param(slot) }
                }
            } else if is_coro() == 0 {
                if g_isa == ISA_AARCH64 { mut r = a64_param(slot) }
                if g_isa == ISA_X86_64 { mut r = x64_param(slot) }
            }
        }
        mut g_par_n = g_par_n + 1
    }
    mut r = 0
}

// "param NAME: TYPE", "ret NAME: TYPE", "local NAME: TYPE" (kind 1, 2,
// 3): the name gets the next slot of the function.  Every slot holds 64
// bits, and the type is read and not used, except in a .kernel: there a
// local may be a vector (f32x8, i32x8, i16x16, i8x32), which gets vector
// registers (see "Kernel functions").
fn do_slot_decl(kind: i64) (r: i64)
{
    let added: i64 = 0
    let vk: i64 = 0
    let nws: i64 = 0
    let nwl: i64 = 0
    let nb: i64 = 0
    mut added = 0
    mut vk = 0
    mut nb = 0
    if g_depth == 0 {
        mut r = fail("declaration outside a function")
        mut g_lp = g_le
    } else if scan_word() == 0 {
        mut r = fail("expected a name")
    } else {
        if local_find() >= 0 {
            mut r = fail_word("declared twice in this function")
        } else if g_loc_n >= 65536 {
            mut r = fail("too many locals")
        } else {
            __mem_store(g_loc_ptr + g_loc_n * 8, g_ws)
            __mem_store(g_loc_len + g_loc_n * 8, g_wl)
            mut g_loc_n = g_loc_n + 1
            mut added = 1
        }
        mut nws = g_ws
        mut nwl = g_wl
        if skip_char(':') == 0 {
            mut r = fail("expected ':' and a type after the name")
        } else if scan_word() == 0 {
            mut r = fail("expected a type")
        } else {
            mut vk = vec_type_word()
            if word_is("bytes") == 1 {
                // "local NAME: bytes N": memory in the frame of a .kernel,
                // for frame_new
                mut nb = scan_int()
                if g_kern == 0 || g_kreg == 1 || kind != 3 {
                    mut r = fail("bytes are a local of a .kernel only")
                    mut nb = 0
                } else if nb < 1 || nb > 4096 {
                    mut r = fail("a local has 1 to 4096 bytes")
                    mut nb = 0
                }
            }
        }
        if vk > 0 {
            if g_kern == 0 {
                mut r = fail("a vector is a local of a .kernel only")
                mut vk = 0
            }
            if kind != 3 {
                mut r = fail("a vector is a local, not a parameter or a result")
                mut vk = 0
            }
        }
        if added == 1 {
            if g_kern == 1 {
                if nb > 0 {
                    mut r = kern_slot_bytes(nb)
                } else if g_isa != ISA_WASM {
                    mut r = kern_slot(vk)
                } else {
                    // (its kind is noted here too: frame_new asks for it)
                    __mem_store(g_loc_kk + (g_loc_n - 1) * 8, vk)
                    mut r = wa_kern_slot(vk)
                }
            }
            if kind == 1 {
                // the messages of do_param name the parameter
                mut g_ws = nws
                mut g_wl = nwl
                mut r = do_param(g_loc_n - 1 - g_loc_base)
            }
        }
    }
    if kind != 1 {
        mut g_par_open = 0
    }
    mut r = 0
}

// "call" of the function g_fn_idx with g_b arguments: the called
// function reads as many arguments as it has parameters, and it is no
// coroutine.
fn call_check() (r: i64)
{
    let want: i64 = 0
    if g_emit == 1 {
        if g_fn_idx >= 0 {
            mut want = __mem_load(g_sym_aux + g_fn_idx * 8)
            if __mem_load(g_fn_coro + want * 8) == 1 {
                mut r = fail("a coroutine is not called: coro_create makes one and coro_resume runs it")
            }
            mut want = __mem_load(g_fn_params + want * 8)
            if want != g_b {
                mut r = fail("the argument count is not the number of parameters of the function")
            }
        }
    }
    mut r = 0
}

// Write one instruction.  The name has been read; op is its opcode.
fn emit_ins(op: i64) (r: i64)
{
    let eop: i64 = 0
    let after_call: i64 = 0
    mut r = read_operands(op)
    if op == INS_RET2 {
        if is_coro() == 1 {
            mut r = fail("a coroutine has one result: ret2 is for a .func")
        }
    }
    if op == INS_RETN {
        if is_coro() == 1 {
            mut r = fail("a coroutine has one result: retn is for a .func")
        }
    }
    if op == INS_PUSH_RET2 {
        if g_prev_op != INS_CALL {
            if g_prev_op != INS_CALL_PTR {
                mut r = fail("push_ret2 must come right after call or call_ptr")
            }
        }
    }
    if op == INS_PUSH_RETN {
        // push_retn 2, 3, ... right after a call, one after the other
        if g_prev_op == INS_PUSH_RETN {
            if g_a != g_prev_a + 1 { mut r = fail("push_retn takes the words in order: 2, 3, ...") }
        } else {
            if g_prev_op == INS_CALL { mut after_call = 1 }
            if g_prev_op == INS_CALL_PTR { mut after_call = 1 }
            if after_call == 0 {
                mut r = fail("push_retn must come right after call or call_ptr")
            } else if g_a != 2 { mut r = fail("push_retn 2 comes first after the call") }
        }
    }
    mut g_prev_a = g_a
    mut g_prev_op = op
    mut eop = op
    if op == INS_FRAME_NEW {
        if g_kern == 0 || g_kreg == 1 {
            mut r = fail("frame_new belongs in a .kernel")
            mut eop = INS_PUSH_NULL
        } else if kslot_kind(g_a) != 5 {
            mut r = fail("frame_new takes a local of bytes")
            mut eop = INS_PUSH_NULL
        }
    } else if op == INS_PUSH_LOCAL || op == INS_POP_LOCAL {
        if g_kern == 1 && g_kreg == 0 {
            if kslot_kind(g_a) == 5 {
                mut r = fail("a local of bytes is used with frame_new only")
                mut g_a = 0
            }
        }
    }
    // push_fn_name is another name of push_fn
    if op == INS_PUSH_FN_NAME { mut eop = INS_PUSH_FN }
    // A .kernel has a code writer of its own; vector instructions are
    // for it only.
    if eop >= INS_F32X8_SPLAT {
        if g_kern == 0 {
            mut r = fail_word("vector instructions belong in a .kernel")
        }
    }
    if g_il_back == 1 {
        // the end of a turn in a copy of a loop
        if op == INS_BR {
            mut r = il_back()
        } else {
            mut r = fail("a turn ends with a br alone")
            mut g_il_back = 0
            mut g_il_stop = 1
        }
    } else if g_kern == 1 {
        if g_fmt >= 2 {
            if g_isa == ISA_WASM {
                mut r = wa_k_ins(eop)
            } else if g_kreg == 1 {
                mut r = kreg_ins(eop)
            } else {
                if g_isa == ISA_AARCH64 { mut r = a64_k_ins(eop) }
                if g_isa == ISA_X86_64 { mut r = x64_k_ins(eop) }
            }
        }
    } else if eop >= INS_F32X8_SPLAT {
        mut r = 0
    } else if g_fmt == FMT_BYTECODE {
        mut r = bc_ins(eop)
    } else {
        if g_depth == 0 {
            mut r = fail("instruction outside a function")
        }
        if op == INS_CALL {
            mut r = call_check()
        }
        if g_isa == ISA_AARCH64 { mut r = a64_ins(eop) }
        if g_isa == ISA_X86_64 { mut r = x64_ins(eop) }
        if g_isa == ISA_WASM { mut r = wa_ins(eop) }
    }
    mut r = 0
}

// ".global @NAME: TYPE = VALUE" (phase 0)
fn do_global() (r: i64)
{
    let idx: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    let v: i64 = 0
    if scan_at_name() > 0 {
        mut np = g_ws
        mut nl = g_wl
        if skip_char(':') == 0 {
            mut r = fail("expected ':' and a type after the name")
        } else {
            mut r = scan_word()
        }
        mut v = 0
        if skip_char('=') == 1 {
            mut v = scan_int()
        }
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
    mut r = 0
}

// ".func @NAME", ".coro @NAME" for a coroutine (is_co 1) and ".kernel
// @NAME" for a kernel function (is_co 2, see "Kernel functions").
fn do_func(is_co: i64) (r: i64)
{
    let idx: i64 = 0
    let in_rtl: i64 = 0
    let n: i64 = 0
    let kr: i64 = 0
    let np: i64 = 0
    let nl: i64 = 0
    if is_co == 2 {
        if g_fmt == FMT_BYTECODE {
            mut r = fail("a .kernel is machine code only (--object, --exec, --run)")
        }
        if g_depth > 0 {
            mut r = fail("a .kernel cannot stand inside another function")
        }
    }
    if g_kern == 1 {
        mut r = fail("a .kernel holds no other function")
    }
    // a nested function ends the parameters of the function around it
    mut g_par_open = 0
    if is_co == 1 {
        if (g_fmt >= 2) & (g_isa != ISA_WASM) {
            // the frame size and "CORO" before the entry (see
            // "Coroutines"); the function gets number g_scope_next + 1
            mut n = 0
            if g_emit == 1 {
                mut n = __mem_load(g_fn_slots + (g_scope_next + 1) * 8)
            }
            mut r = code32(coro_frame_size(n))
            mut r = code32(0x434F524F)
        }
    }
    mut in_rtl = 0
    if scan_at_name() > 0 {
        mut np = g_ws
        mut nl = g_wl
        if g_rtl_start > 0 {
            if g_ws >= g_rtl_start {
                mut in_rtl = 1
            }
        }
        if in_rtl == 0 {
            if rtl_name() == 1 {
                if g_phase == 1 {
                    mut r = fail_word("names that start with rt. belong to the runtime of the assembler")
                }
            }
        }
        if g_phase == 1 {
            mut idx = sym_add(2, 0, g_ws, g_wl)
            if idx >= 0 {
                __mem_store(g_sym_val + idx * 8, g_code_pos)
                __mem_store(g_sym_aux + idx * 8, g_scope_next + 1)
                if in_rtl == 1 {
                    // a function of the runtime: known in this file only
                    mut r = rtl_note(idx)
                } else if g_depth == 0 {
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
        mut r = lt_func(np, nl, in_rtl)
        __mem_store(g_scope_stack + g_depth * 8, g_scope)
        __mem_store(g_loc_stack + g_depth * 8, g_loc_base)
        __mem_store(g_par_stack + g_depth * 8, g_par_n)
        mut g_depth = g_depth + 1
        mut g_scope_next = g_scope_next + 1
        mut g_scope = g_scope_next
        mut g_loc_base = g_loc_n
        mut g_par_n = 0
        mut g_par_open = 1
        if is_co == 2 {
            __mem_store(g_fn_coro + g_scope * 8, 0)
            __mem_store(g_fn_kern + g_scope * 8, 1)
            if is_web() == 1 {
                // an ordinary function of WebAssembly, whose vectors are
                // locals of type v128
                mut r = wa_func_begin()
                mut g_kern = 1
                mut g_kreg = 0
                mut r = wa_kern_begin()
            } else {
                mut r = kern_begin()
                if g_kloc == 1 && g_phase == 2 && in_rtl == 0 && g_fmt >= 2 {
                    mut r = kern_places_report(np, nl)
                }
            }
        } else {
            __mem_store(g_fn_coro + g_scope * 8, is_co)
            __mem_store(g_fn_kern + g_scope * 8, 0)
            if g_fmt >= 2 {
                // a function that can be one is a register function (see
                // "Register functions")
                mut kr = 0
                if is_co == 0 {
                    if g_isa < 2 {
                        if g_kreg_on == 1 {
                            mut kr = kreg_check()
                        } else {
                            mut g_kr_why = 9
                            mut g_kr_line = g_line
                        }
                        // the functions of the text (not those of the
                        // runtime) are counted, and with --functions the
                        // ones that are no register functions are printed
                        if g_phase == 2 {
                            if in_rtl == 0 {
                                mut g_kr_all = g_kr_all + 1
                                mut g_kr_cnt = g_kr_cnt + kr
                                if kr == 0 {
                                    if g_kr_rep == 1 { mut r = kreg_report(np, nl) }
                                }
                            }
                        }
                    }
                }
                if kr == 1 {
                    mut r = kreg_begin()
                    if g_kloc == 1 && g_phase == 2 && in_rtl == 0 {
                        mut r = kern_places_report(np, nl)
                    }
                } else {
                    if g_isa == ISA_AARCH64 {
                        mut r = a64_func_begin()
                        if is_co == 1 { mut r = a64_coro_entry() }
                    }
                    if g_isa == ISA_X86_64 {
                        mut r = x64_func_begin()
                        if is_co == 1 { mut r = x64_coro_entry() }
                    }
                    if g_isa == ISA_WASM { mut r = wa_func_begin() }
                }
            }
        }
    }
    mut r = 0
}

// ".endfunc"
fn do_endfunc() (r: i64)
{
    if g_depth == 0 {
        mut r = fail(".endfunc without .func")
    } else {
        if g_fmt >= 2 {
            // Machine code must not run past the end of a function into
            // the next one: brk #1 / ud2 stop a function without "ret".
            if g_isa == ISA_AARCH64 { mut r = a64(0xD4200020) }
            if g_isa == ISA_X86_64 { mut r = xb(2, 0x0F0B) }
            if g_isa == ISA_WASM { mut r = wa_func_end() }
        }
        if g_phase == 1 {
            __mem_store(g_fn_slots + g_scope * 8, g_loc_n - g_loc_base)
            __mem_store(g_fn_params + g_scope * 8, g_par_n)
        }
    }
    if g_kb_body == 1 {
        // the lines of the kernel once more, for its second body
        mut r = kern_body2()
    } else if g_depth > 0 {
        if g_kern == 1 {
            if g_isa == ISA_WASM {
                mut g_kern = 0
            } else {
                mut r = kern_end()
            }
        }
        mut g_depth = g_depth - 1
        mut r = lt_func_end()
        mut g_loc_n = g_loc_base
        mut g_scope = __mem_load(g_scope_stack + g_depth * 8)
        mut g_loc_base = __mem_load(g_loc_stack + g_depth * 8)
        mut g_par_n = __mem_load(g_par_stack + g_depth * 8)
        mut g_par_open = 0
        if g_isa == ISA_WASM { mut r = wa_drop() }
    }
    mut r = 0
}

// Handle the current line, whose first word has been read.  Phase 0
// reads the .global lines and nothing else; the other phases read
// everything but them.
fn do_line() (r: i64)
{
    let op: i64 = 0
    let idx: i64 = 0
    let is_label: i64 = 0
    let decl: i64 = 0
    let handled: i64 = 0
    mut handled = 1
    mut is_label = 0
    if g_lp < g_le {
        if __byte_load(g_src, g_lp) == ':' {
            mut is_label = 1
        }
    }
    if word_is(".global") == 1 {
        if g_phase == 0 {
            mut r = do_global()
        } else {
            mut handled = 0
        }
    } else if g_phase == 0 {
        mut handled = 0
        // a loop of independent turns gets words among the globals
        if word_is(".turns") == 1 { mut r = il_reserve() }
        // with the C library the .extern lines are read here (see
        // function_operand)
        if g_libc == 1 {
            if word_is(".extern") == 1 {
                mut r = do_extern()
                mut handled = 1
            }
        }
    } else if __byte_load(g_src, g_ws) == '.' {
        if word_is(".func") == 1 {
            mut r = do_func(0)
        } else if word_is(".coro") == 1 {
            mut r = do_func(1)
        } else if word_is(".kernel") == 1 {
            mut r = do_func(2)
        } else if word_is(".endfunc") == 1 {
            mut r = do_endfunc()
        } else if word_is(".extern") == 1 {
            mut r = do_extern()
        } else if word_is(".export") == 1 {
            mut r = do_export()
        } else if g_il_mode != 0 && (word_is(".loop") == 1 || word_is(".bound") == 1 || word_is(".turns") == 1) {
            // a loop inside a copy of a loop stays as it is written
            mut g_lp = g_le
        } else if word_is(".loop") == 1 {
            mut r = do_loop()
        } else if word_is(".bound") == 1 {
            mut r = do_bound()
        } else if word_is(".turns") == 1 {
            mut r = do_turns()
        } else if word_is(".line") == 1 {
            mut r = do_dir_line()
        } else if word_is(".file") == 1 {
            mut r = do_dir_file()
        } else if word_is(".needs") == 1 {
            // what a host must have: read before (needs_pass)
            mut g_lp = g_le
        } else {
            mut r = fail_word("unknown directive")
            mut g_lp = g_le
        }
    } else if is_label == 1 {
        mut g_lp = g_lp + 1
        mut g_par_open = 0
        mut g_prev_op = 0
        if (g_kern == 1) & (g_isa != ISA_WASM) {
            mut r = kern_label_sync()
        }
        if (g_kern == 1) & (g_isa == ISA_WASM) {
            mut r = wa_kern_label()
        }
        if g_phase == 1 {
            // a label in a copy of a loop is the copy's own
            if g_il_mode != 0 {
                mut idx = sym_add(3, g_il_scope, g_ws, g_wl)
            } else {
                mut idx = sym_add(3, g_scope, g_ws, g_wl)
            }
            if idx >= 0 {
                __mem_store(g_sym_val + idx * 8, g_code_pos)
                if is_web() == 1 {
                    __mem_store(g_sym_val + idx * 8, wa_here())
                }
            }
        }
        if (g_kern == 1) & (g_isa != ISA_WASM) {
            mut r = kern_label()
        }
    } else {
        mut decl = 0
        if word_is("param") == 1 { mut decl = 1 }
        if word_is("ret") == 1 {
            // "ret" alone is the instruction, "ret NAME: TYPE" a declaration
            if at_end() == 0 { mut decl = 2 }
        }
        if word_is("local") == 1 { mut decl = 3 }
        if decl == 3 && g_ws < g_il_done {
            // declared already, when the copies of its loop were written
            mut g_lp = g_le
        } else if decl > 0 {
            mut r = do_slot_decl(decl)
        } else {
            mut op = mnemonic_op()
            if op < 0 {
                mut op = vec_mnemonic()
            }
            if op < 0 {
                mut r = fail_word("unknown instruction")
                mut g_lp = g_le
            } else {
                mut g_par_open = 0
                mut g_il_ws = g_ws
                mut r = emit_ins(op)
            }
        }
    }
    if handled == 0 {
        mut g_lp = g_le
    } else if g_errors == 0 {
        if at_end() == 0 {
            mut r = fail_at("unexpected text", g_lp, g_le - g_lp)
        }
    }
    mut r = 0
}

// Read the whole text once, for the phase in g_phase.
fn run_pass() (r: i64)
{
    let more: i64 = 0
    let load: i64 = 0
    mut g_pos = 0
    mut g_line = 0
    mut g_depth = 0
    mut g_scope = 0
    mut g_scope_next = 0
    mut g_loc_n = 0
    mut g_loc_base = 0
    mut g_par_n = 0
    mut g_par_open = 0
    mut g_wi_n = 0
    mut g_wi_base = 0
    mut g_il_done = 0
    mut g_il_count = 0
    mut g_il_mode = 0
    mut g_il_spoff = 0
    mut r = lt_reset()
    mut more = 1
    while more == 1 {
        while next_line() == 1 {
            if scan_word() > 0 {
                mut r = do_line()
            } else if g_phase == 1 {
                if at_end() == 0 {
                    mut r = fail_at("unexpected text", g_lp, g_le - g_lp)
                }
            }
        }
        mut more = 0
        // The program calls a builtin that is written in alang: the
        // runtime follows the input, here and in phase 2.
        if g_phase == 1 {
            if g_rtl_start == 0 {
                if g_depth == 0 {
                    mut load = 0
                    if g_rtl_need + g_rtl_heap + g_rtl_mem + g_rtl_par + g_rtl_bnd + g_rtl_num >= 1 {
                        // every part takes memory from the heap
                        mut g_rtl_heap = 1
                        mut load = 1
                    }
                    // a program with main gets the crash report (see
                    // "Lines and crashes"), which needs no other part
                    if g_lt_rec == 1 {
                        if main_symbol() >= 0 {
                            mut g_lt_on = 1
                            mut g_rtl_crash = 1
                            // (the report of a profile reads the table
                            // with the functions of the report of a crash)
                            if g_prof != 0 { mut g_rtl_prof = 1 }
                            mut load = 1
                        }
                    }
                    if load == 1 {
                        mut r = rtl_load()
                        mut g_pos = g_rtl_start
                        mut more = 1
                    }
                }
            }
        }
    }
    if g_phase == 1 {
        if g_depth != 0 {
            mut r = fail(".func without .endfunc")
        }
    }
    mut r = 0
}

// The symbol of the function called main, or -1.  The name is looked for
// in the table by its bytes, since it does not come from the input here.
fn main_symbol() (r: i64)
{
    let i: i64 = 0
    let p: i64 = 0
    mut r = -1
    mut i = 0
    while i < g_sym_count {
        if __mem_load(g_sym_kind + i * 8) == 2 {
            if __mem_load(g_sym_len + i * 8) == 4 {
                mut p = __mem_load(g_sym_ptr + i * 8)
                if __byte_load(g_src, p) == 'm' {
                    if __byte_load(g_src, p + 1) == 'a' {
                        if __byte_load(g_src, p + 2) == 'i' {
                            if __byte_load(g_src, p + 3) == 'n' {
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

// What stands in front of the functions (bytecode only).
fn code_begin() (r: i64)
{
    if g_fmt == FMT_BYTECODE {
        mut r = bc_start()
        // the first byte of the strings belongs to none of them, so that
        // the offset 0 is the place of no string
        mut r = str8(0)
    }
    if g_fmt == FMT_RUN {
        // coro_create reads the 8 bytes before a function: in memory of
        // its own the code does not start with one
        mut r = code64(0)
    }
    mut r = 0
}

// What stands behind the functions in machine code: the entry point,
// when there is a function main, the print routines in use and the
// vector kernels in use.
fn code_end() (r: i64)
{
    let idx: i64 = 0
    let np: i64 = 0
    let off: i64 = 0
    if (g_fmt >= 2) & (g_isa != ISA_WASM) {
        mut g_entry_off = -1
        mut idx = main_symbol()
        if idx >= 0 {
            mut off = __mem_load(g_sym_val + idx * 8)
            mut np = __mem_load(g_fn_params + __mem_load(g_sym_aux + idx * 8) * 8)
            if np > 2 {
                if g_phase == 1 {
                    if g_fmt == FMT_RUN {
                        mut r = fail_file("main takes at most 2 parameters (argc and argv) when run from memory")
                    } else if g_fmt == FMT_EXEC {
                        mut r = fail_file("main takes at most 2 parameters (argc and argv) in an executable file")
                    } else {
                        mut r = fail_file("main takes at most 2 parameters (argc and argv) in an object file")
                    }
                }
            }
            mut g_entry_off = g_code_pos
            mut r = lt_pseudo("rt.entry", 2)
            if g_isa == ISA_AARCH64 {
                mut r = a64_entry(off, np)
            } else {
                mut r = x64_entry(off, np)
            }
        }
        if g_isa == ISA_AARCH64 {
            mut r = a64_runtime()
        } else {
            mut r = x64_runtime()
        }
        mut r = vk_routines()
        if g_lt_on == 1 {
            mut r = crash_code()
            mut r = prof_code()
            mut r = lt_write()
        } else if g_prof != 0 {
            if g_phase == 1 {
                mut r = fail_file("--profile is for a program with a function main")
            }
        }
    }
    mut r = 0
}

// === Lines and crashes ===
//
// The compiler writes ".file PATH" and ".line N" lines (see "Lines" in
// dfvm/ASSEMBLY.md): the place in the alang source that the code below
// them comes from.  Machine code without the C library and without
// --strip notes, while it is written, which function, file and line each
// piece of the code belongs to (the rows).  When the program has a
// function main, the code ends with these rows as a table, the line
// table, and with a handler of the signals of a crash: SIGSEGV, SIGBUS,
// SIGILL, SIGTRAP and SIGFPE.  The entry point installs it, on a stack of
// its own (64 KiB), so that it also runs when the stack has overflowed.
// The handler calls rt.crash in dfvm_rt.al, which looks the place up in
// the table, follows the frame records to the callers and prints
//
//     walk.al:17: segmentation fault in read_at, address 0x0
//       called from walk (walk.al:31), main (walk.al:44)
//
// on standard error.  Then the handler sets the action of the signal
// back to the default and sends the signal to the program again, so the
// program ends by the signal as it did without the handler: a shell says
// 139 for SIGSEGV (128 + its number), a process that waits for it sees
// the signal, and the system writes a core file where it keeps them.
// With the C library (--libc and iOS) the system's crash reports remain;
// bytecode and WebAssembly have neither.
//
// The table, at a multiple of 8, all numbers little endian:
//   +0  "ALT1"           +4  its offset in the code
//   +8  functions F      +12 files N         +16 rows R
//   +20, +24, +28, +32   where the functions, the files, the rows and the
//                        names start, from the start of the table
//   functions: F times the code offset where it starts (4 bytes) and the
//              offset of its name in the names * 4 + flags (4 bytes):
//              1 no frame record (the return address is in x30 or at the
//              stack pointer), 2 the calls end here (the entry point, the
//              start of a thread, the handler)
//   files:     N times the offset of the name (4 bytes)
//   rows:      R times: the distance in bytes from the row before (from
//              0 for the first), then w = the difference of the line from
//              the row before (zigzag: 0, -1, 1, -2 ... become 0, 1, 2,
//              3 ...) * 2 + s, and when s is 1 the function + 1 and the
//              file + 1 (0 for none), each an unsigned LEB128.  A row
//              holds from its offset to the next row.
//   names:     the names of the functions and then of the files, each
//              with a zero byte behind it.

// g_lt_rec is 1 when the code notes the rows, g_lt_on when it gets the
// table and the handler as well (such code with a function main).
let g_lt_rec: i64 = 0
let g_lt_on: i64 = 0
// The place that the code being written comes from: the function (its
// number + 1), the file (its number + 1) and the line, 0 for none.
let g_lt_fn: i64 = 0
let g_lt_file: i64 = 0
let g_lt_line: i64 = 0
// The place before each function that is open, three words a depth, and
// where the last top-level function started (for the second body of a
// kernel, kern_body2).
let g_lt_stk: i64 = 0
let g_lt_sfile: i64 = 0
let g_lt_sline: i64 = 0
// The rows, at most g_lt_cap: the code offset, function, file and line.
let g_lt_cap: i64 = 0
let g_lt_rn: i64 = 0
let g_lt_ra: i64 = 0
let g_lt_rf: i64 = 0
let g_lt_ri: i64 = 0
let g_lt_rl: i64 = 0
// The functions: the code offset, the address and length of the name,
// the flags.  The names of the routines of the assembler (lt_pseudo) are
// copied to g_lt_pb.
let g_lt_fnn: i64 = 0
let g_lt_fo: i64 = 0
let g_lt_fp: i64 = 0
let g_lt_fl: i64 = 0
let g_lt_ff: i64 = 0
let g_lt_pb: i64 = 0
let g_lt_pbn: i64 = 0
// The files: the address and length of the name, whose bytes are in
// g_lt_fb.  They are kept from phase 1 to phase 2.
let g_lt_fin: i64 = 0
let g_lt_fip: i64 = 0
let g_lt_fil: i64 = 0
let g_lt_fb: i64 = 0
let g_lt_fbn: i64 = 0
// Code offsets: the table, the setup of the handler (called by the entry
// point), the place in it behind the stack of the handler, the handler,
// the place in it that ends the program when the signal cannot be sent
// again, and the routine that ends a handler on Linux on x86-64 (the
// kernel wants one).  Each is the one of phase 1 while phase 2 runs.
let g_lt_off: i64 = 0
let g_cr_setup: i64 = 0
let g_cr_skip: i64 = 0
let g_cr_handler: i64 = 0
let g_cr_fail: i64 = 0
let g_cr_restorer: i64 = 0

// Before phase 0: whether the code notes rows, and the memory for them.
fn lt_init() (r: i64)
{
    mut g_lt_rec = 0
    if g_fmt >= 2 {
        if g_isa != ISA_WASM {
            if g_libc == 0 {
                if g_w_strip == 0 { mut g_lt_rec = 1 }
            }
        }
    }
    if g_lt_rec == 1 {
        // a row or a function needs a line of at least 8 bytes in the
        // text (.line N, .func @F, .endfunc), but those of the assembler
        mut g_lt_cap = (g_src_len + g_rtl_len) / 8 + 1024
        mut g_lt_ra = alloc(g_lt_cap * 8)
        mut g_lt_rf = alloc(g_lt_cap * 8)
        mut g_lt_ri = alloc(g_lt_cap * 8)
        mut g_lt_rl = alloc(g_lt_cap * 8)
        mut g_lt_fo = alloc(g_lt_cap * 8)
        mut g_lt_fp = alloc(g_lt_cap * 8)
        mut g_lt_fl = alloc(g_lt_cap * 8)
        mut g_lt_ff = alloc(g_lt_cap * 8)
        mut g_lt_stk = alloc(64 * 24)
        mut g_lt_pb = alloc(4096)
        mut g_lt_fip = alloc(65536)
        mut g_lt_fil = alloc(65536)
        mut g_lt_fb = alloc(g_src_len + g_rtl_len + 16)
    }
    mut r = 0
}

// At the start of every phase: no place, no rows, no functions.
fn lt_reset() (r: i64)
{
    mut g_lt_fn = 0
    mut g_lt_file = 0
    mut g_lt_line = 0
    mut g_lt_rn = 0
    mut g_lt_fnn = 0
    mut g_lt_pbn = 0
    mut r = 0
}

// A row for the code from here on, with the place in g_lt_fn, g_lt_file
// and g_lt_line.  It replaces a row at the same offset (no code lies
// between them), and none is added when the row before has the place.
fn lt_row() (r: i64)
{
    let n: i64 = 0
    let same: i64 = 0
    if g_lt_rec == 1 {
        mut n = g_lt_rn
        if n > 0 {
            if __mem_load(g_lt_ra + (n - 1) * 8) == g_code_pos {
                mut n = n - 1
            }
        }
        mut same = 0
        if n > 0 {
            if __mem_load(g_lt_rf + (n - 1) * 8) == g_lt_fn {
                if __mem_load(g_lt_ri + (n - 1) * 8) == g_lt_file {
                    if __mem_load(g_lt_rl + (n - 1) * 8) == g_lt_line {
                        mut same = 1
                    }
                }
            }
        }
        if same == 1 {
            mut g_lt_rn = n
        } else if n >= g_lt_cap {
            mut r = fail("internal: too many rows in the line table")
        } else {
            __mem_store(g_lt_ra + n * 8, g_code_pos)
            __mem_store(g_lt_rf + n * 8, g_lt_fn)
            __mem_store(g_lt_ri + n * 8, g_lt_file)
            __mem_store(g_lt_rl + n * 8, g_lt_line)
            mut g_lt_rn = n + 1
        }
    }
    mut r = 0
}

// A function that starts here, named by the n bytes at address p, is the
// function of the code from here on.
fn lt_add_func(p: i64, n: i64, flags: i64) (r: i64)
{
    if g_lt_fnn >= g_lt_cap {
        mut r = fail("internal: too many functions in the line table")
    } else {
        __mem_store(g_lt_fo + g_lt_fnn * 8, g_code_pos)
        __mem_store(g_lt_fp + g_lt_fnn * 8, p)
        __mem_store(g_lt_fl + g_lt_fnn * 8, n)
        __mem_store(g_lt_ff + g_lt_fnn * 8, flags)
        mut g_lt_fnn = g_lt_fnn + 1
        mut g_lt_fn = g_lt_fnn
    }
    mut r = 0
}

// .func, .coro or .kernel (do_func), before g_depth counts the function:
// it is named by the nl bytes at np in the text, and in_rtl is 1 for a
// function of the runtime, which has no lines.  The place around it is
// kept for its .endfunc.
fn lt_func(np: i64, nl: i64, in_rtl: i64) (r: i64)
{
    if g_lt_rec == 1 {
        __mem_store(g_lt_stk + g_depth * 24, g_lt_fn)
        __mem_store(g_lt_stk + g_depth * 24 + 8, g_lt_file)
        __mem_store(g_lt_stk + g_depth * 24 + 16, g_lt_line)
        if in_rtl == 1 {
            mut g_lt_file = 0
            mut g_lt_line = 0
        }
        if g_depth == 0 {
            mut g_lt_sfile = g_lt_file
            mut g_lt_sline = g_lt_line
        }
        mut r = lt_add_func(g_src + np, nl, 0)
        mut r = lt_row()
    }
    mut r = 0
}

// .endfunc (do_endfunc), after g_depth stopped counting the function:
// inside another function the code goes on at the place before it; at
// the top no function and no line follow, and the file stays, as in the
// compiler (dfvm_func_body in parser.al).
fn lt_func_end() (r: i64)
{
    if g_lt_rec == 1 {
        if g_depth > 0 {
            mut g_lt_fn = __mem_load(g_lt_stk + g_depth * 24)
            mut g_lt_file = __mem_load(g_lt_stk + g_depth * 24 + 8)
            mut g_lt_line = __mem_load(g_lt_stk + g_depth * 24 + 16)
            mut r = lt_row()
        } else {
            mut g_lt_fn = 0
            mut g_lt_line = 0
        }
    }
    mut r = 0
}

// The second body of a kernel (kern_body2) reads its lines again from
// where the first one started.
fn lt_kern_body2() (r: i64)
{
    if g_lt_rec == 1 {
        mut g_lt_file = g_lt_sfile
        mut g_lt_line = g_lt_sline
        mut r = lt_row()
    }
    mut r = 0
}

// A routine that the assembler writes itself (the entry point, the print
// routines, the vector kernels, the handler) starts here: a function
// without lines, named name.  flags as in the table.
fn lt_pseudo(name: string, flags: i64) (r: i64)
{
    let n: i64 = 0
    let p: i64 = 0
    let i: i64 = 0
    if g_lt_rec == 1 {
        mut n = str_len(name)
        mut p = g_lt_pb + g_lt_pbn
        mut i = 0
        while i < n {
            __byte_store(p, i, __byte_load(name, i))
            mut i = i + 1
        }
        mut g_lt_pbn = g_lt_pbn + n
        mut g_lt_file = 0
        mut g_lt_line = 0
        mut r = lt_add_func(p, n, flags)
        mut r = lt_row()
    }
    mut r = 0
}

// ".line N": the code that follows comes from line N of the file of the
// last .file line; 0 is no line.
fn do_dir_line() (r: i64)
{
    let n: i64 = 0
    mut n = scan_int()
    if g_num_ok == 1 {
        if n < 0 {
            mut r = fail("a line number is 0 or more")
        } else {
            mut g_lt_line = n
            if g_depth > 0 { mut r = lt_row() }
        }
    }
    mut r = 0
}

// ".file "PATH"": the code that follows comes from the file PATH, from no
// line until the next .line line.
fn do_dir_file() (r: i64)
{
    let i: i64 = 0
    mut i = lt_file_read()
    if i >= 0 {
        mut g_lt_file = i + 1
        mut g_lt_line = 0
        if g_depth > 0 { mut r = lt_row() }
    }
    mut r = 0
}

// The string of a .file line.  Returns the number of the file, the same
// for the same name, or -1 after an error.  Without rows the name is only
// read.
fn lt_file_read() (r: i64)
{
    let p: i64 = 0
    let n: i64 = 0
    let c: i64 = 0
    let i: i64 = 0
    let k: i64 = 0
    let same: i64 = 0
    let q: i64 = 0
    mut r = -1
    if skip_char('"') == 0 {
        mut r = fail("expected a string in double quotes")
    } else {
        mut p = g_lt_fb + g_lt_fbn
        mut n = 0
        mut c = string_byte()
        while c >= 0 {
            if c == 0 {
                mut r = fail("the name of a file holds no zero byte")
                mut c = -2
            } else {
                if g_lt_rec == 1 {
                    __byte_store(p, n, c)
                }
                mut n = n + 1
                mut c = string_byte()
            }
        }
        if c == -1 {
            mut r = 0
            if g_lt_rec == 1 {
                mut r = -1
                mut i = 0
                while i < g_lt_fin {
                    if __mem_load(g_lt_fil + i * 8) == n {
                        mut q = __mem_load(g_lt_fip + i * 8)
                        mut same = 1
                        mut k = 0
                        while k < n {
                            if __byte_load(q, k) != __byte_load(p, k) {
                                mut same = 0
                                mut k = n
                            }
                            mut k = k + 1
                        }
                        if same == 1 {
                            mut r = i
                            mut i = g_lt_fin
                        }
                    }
                    mut i = i + 1
                }
                if r < 0 {
                    if g_lt_fin >= 8192 {
                        mut r = fail("too many files (8192 at most)")
                        mut r = -1
                    } else {
                        __mem_store(g_lt_fip + g_lt_fin * 8, p)
                        __mem_store(g_lt_fil + g_lt_fin * 8, n)
                        mut r = g_lt_fin
                        mut g_lt_fin = g_lt_fin + 1
                        mut g_lt_fbn = g_lt_fbn + n
                    }
                }
            }
        }
    }
}

// The number of bytes of v (0 or more) as an unsigned LEB128.
fn lt_uleb_size(v: i64) (r: i64)
{
    let x: i64 = 0
    mut x = v
    mut r = 1
    while x >= 128 {
        mut x = x >> 7
        mut r = r + 1
    }
}

// v (0 or more) as an unsigned LEB128 in the code.
fn lt_uleb(v: i64) (r: i64)
{
    let x: i64 = 0
    mut x = v
    while x >= 128 {
        mut r = code8((x & 127) | 128)
        mut x = x >> 7
    }
    mut r = code8(x)
}

// 0, -1, 1, -2, 2 ... as 0, 1, 2, 3, 4 ...
fn lt_zigzag(v: i64) (r: i64)
{
    if v >= 0 {
        mut r = v * 2
    } else {
        mut r = (0 - v) * 2 - 1
    }
}

// The rows of the table: written into the code when emit is 1; returns
// their size in bytes.
fn lt_rows(emit: i64) (r: i64)
{
    let i: i64 = 0
    let a: i64 = 0
    let f: i64 = 0
    let fi: i64 = 0
    let l: i64 = 0
    let w: i64 = 0
    let sw: i64 = 0
    let prev_a: i64 = 0
    let prev_f: i64 = 0
    let prev_fi: i64 = 0
    let prev_l: i64 = 0
    let size: i64 = 0
    mut size = 0
    mut i = 0
    while i < g_lt_rn {
        mut a = __mem_load(g_lt_ra + i * 8)
        mut f = __mem_load(g_lt_rf + i * 8)
        mut fi = __mem_load(g_lt_ri + i * 8)
        mut l = __mem_load(g_lt_rl + i * 8)
        mut sw = 0
        if f != prev_f { mut sw = 1 }
        if fi != prev_fi { mut sw = 1 }
        mut w = lt_zigzag(l - prev_l) * 2 + sw
        if emit == 1 {
            mut r = lt_uleb(a - prev_a)
            mut r = lt_uleb(w)
            if sw == 1 {
                mut r = lt_uleb(f)
                mut r = lt_uleb(fi)
            }
        } else {
            mut size = size + lt_uleb_size(a - prev_a) + lt_uleb_size(w)
            if sw == 1 {
                mut size = size + lt_uleb_size(f) + lt_uleb_size(fi)
            }
        }
        mut prev_a = a
        mut prev_f = f
        mut prev_fi = fi
        mut prev_l = l
        mut i = i + 1
    }
    mut r = size
}

// The bytes of a name and a zero byte behind them.
fn lt_name(p: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < n {
        mut r = code8(__byte_load(p, i))
        mut i = i + 1
    }
    mut r = code8(0)
}

// The line table, at the end of the code.
fn lt_write() (r: i64)
{
    let o_files: i64 = 0
    let o_rows: i64 = 0
    let o_names: i64 = 0
    let off: i64 = 0
    let i: i64 = 0
    while (g_code_pos & 7) != 0 {
        mut r = code8(0)
    }
    mut g_lt_off = g_code_pos
    mut o_files = 40 + g_lt_fnn * 8
    mut o_rows = o_files + g_lt_fin * 4
    mut o_names = o_rows + lt_rows(0)
    mut r = code32(0x31544C41)      // "ALT1"
    mut r = code32(g_lt_off)
    mut r = code32(g_lt_fnn)
    mut r = code32(g_lt_fin)
    mut r = code32(g_lt_rn)
    mut r = code32(40)
    mut r = code32(o_files)
    mut r = code32(o_rows)
    mut r = code32(o_names)
    mut r = code32(0)
    mut off = 0
    mut i = 0
    while i < g_lt_fnn {
        mut r = code32(__mem_load(g_lt_fo + i * 8))
        mut r = code32(off * 4 + __mem_load(g_lt_ff + i * 8))
        mut off = off + __mem_load(g_lt_fl + i * 8) + 1
        mut i = i + 1
    }
    mut i = 0
    while i < g_lt_fin {
        mut r = code32(off)
        mut off = off + __mem_load(g_lt_fil + i * 8) + 1
        mut i = i + 1
    }
    mut r = lt_rows(1)
    mut i = 0
    while i < g_lt_fnn {
        mut r = lt_name(__mem_load(g_lt_fp + i * 8), __mem_load(g_lt_fl + i * 8))
        mut i = i + 1
    }
    mut i = 0
    while i < g_lt_fin {
        mut r = lt_name(__mem_load(g_lt_fip + i * 8), __mem_load(g_lt_fil + i * 8))
        mut i = i + 1
    }
    mut r = 0
}

// The signals of a crash, i from 0 to 4: SIGSEGV, SIGBUS, SIGILL, SIGTRAP
// and SIGFPE.
fn crash_signal(i: i64) (r: i64)
{
    mut r = 11
    if i == 1 { mut r = os_pick(10, 7, 7, 10) }
    if i == 2 { mut r = 4 }
    if i == 3 { mut r = 5 }
    if i == 4 { mut r = 8 }
}

// The call of the setup of the handler at the start of the entry point
// (a64_entry, x64_entry).
fn crash_setup_call() (r: i64)
{
    if g_lt_on == 1 {
        if g_isa == ISA_AARCH64 {
            mut r = a64_branch(0x94000000, g_cr_setup)
        } else {
            mut r = code8(0xE8)
            mut r = x64_rel32(g_cr_setup)
        }
    }
    mut r = 0
}

// The setup and the handler, behind the other routines (code_end).
fn crash_code() (r: i64)
{
    mut r = lt_pseudo("rt.crash_handler", 2)
    if g_isa == ISA_AARCH64 {
        mut r = a64_crash_setup()
        mut r = a64_crash_handler()
    } else {
        mut r = x64_crash_setup()
        mut r = x64_crash_handler()
    }
    mut r = 0
}

// adr x<rd>, the code at offset target (within 1 MiB)
fn a64_adr(rd: i64, target: i64) (r: i64)
{
    let d: i64 = 0
    mut d = target - g_code_pos
    if g_emit == 1 {
        if d >= 1048576 {
            mut r = fail("internal: adr more than 1 MiB away")
        }
        if d < -1048576 {
            mut r = fail("internal: adr more than 1 MiB away")
        }
    }
    mut r = a64(0x10000000 | ((d & 3) << 29) | (((d >> 2) & 524287) << 5) | rd)
}

// aarch64: the setup, a function that keeps x0 and x1.  A stack for the
// handler from mmap, given to sigaltstack (left out when mmap fails), and
// the action of the five signals, with sigaction: the handler, on that
// stack (SA_ONSTACK), with the info and the context (SA_SIGINFO).  The
// stack_t and the action are built at [sp, #32].
fn a64_crash_setup() (r: i64)
{
    let i: i64 = 0
    mut g_cr_setup = g_code_pos
    mut r = a64(0xA9BB7BFD)         // stp x29, x30, [sp, #-80]!
    mut r = a64(0x910003FD)         // mov x29, sp
    mut r = a64(0xA90107E0)         // stp x0, x1, [sp, #16]
    // mmap(0, 65536, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
    mut r = a64_imm(0, 0)
    mut r = a64_imm(1, 65536)
    mut r = a64_imm(2, 3)
    mut r = a64_imm(3, os_value(1))
    mut r = a64_imm(4, -1)
    mut r = a64_imm(5, 0)
    mut r = a64_syscall(SYS_MMAP)
    mut r = a64_sys_error()
    // tbnz x0, #63, skip
    mut r = a64(0xB7F80000 | ((((g_cr_skip - g_code_pos) >> 2) & 16383) << 5))
    // stack_t: the address, then the size and the flags 0 (Linux: the
    // flags, then the size)
    mut r = a64(0xF90013E0)         // str x0, [sp, #32]
    mut r = a64_imm(9, 65536)
    if g_os == OS_LINUX {
        mut r = a64(0xF90017FF)     // str xzr, [sp, #40]
        mut r = a64(0xF9001BE9)     // str x9, [sp, #48]
    } else {
        mut r = a64(0xF90017E9)     // str x9, [sp, #40]
        mut r = a64(0xF9001BFF)     // str xzr, [sp, #48]
    }
    mut r = a64(0x910083E0)         // add x0, sp, #32
    mut r = a64(0xD2800001)         // mov x1, #0
    mut r = a64_syscall(SYS_SIGALTSTACK)         // sigaltstack
    mut g_cr_skip = g_code_pos
    // the action: the handler first
    mut r = a64_adr(9, g_cr_handler)
    mut r = a64(0xF90013E9)         // str x9, [sp, #32]
    if g_os == OS_MACOS {
        // macOS: the handler is also the trampoline that the kernel
        // calls; the mask (4 bytes) 0, the flags (4 bytes)
        // SA_ONSTACK | SA_SIGINFO (0x41)
        mut r = a64(0xF90017E9)     // str x9, [sp, #40]
        mut r = a64_imm(10, 65 << 32)
        mut r = a64(0xF9001BEA)     // str x10, [sp, #48]
    } else {
        if g_os == OS_LINUX {
            // Linux: the flags SA_ONSTACK | SA_SIGINFO (8 bytes), no
            // restorer, the mask 0 (8 bytes)
            mut r = a64_imm(10, 0x08000004)
        } else {
            // FreeBSD: the flags SA_ONSTACK | SA_SIGINFO (4 bytes), the
            // mask 0 (16 bytes)
            mut r = a64_imm(10, 65)
        }
        mut r = a64(0xF90017EA)     // str x10, [sp, #40]
        mut r = a64(0xF9001BFF)     // str xzr, [sp, #48]
        mut r = a64(0xF9001FFF)     // str xzr, [sp, #56]
    }
    mut i = 0
    while i < 5 {
        mut r = a64_imm(0, crash_signal(i))
        mut r = a64(0x910083E1)     // add x1, sp, #32
        mut r = a64(0xD2800002)     // mov x2, #0
        if g_os == OS_LINUX {
            mut r = a64(0xD2800103) // mov x3, #8: the size of the mask
        }
        mut r = a64_syscall(SYS_SIGACTION)     // sigaction
        mut i = i + 1
    }
    if g_prof != 0 { mut r = a64_prof_setup() }
    mut r = a64(0xA94107E0)         // ldp x0, x1, [sp, #16]
    mut r = a64(0xA8C57BFD)         // ldp x29, x30, [sp], #80
    mut r = a64(0xD65F03C0)         // ret
    mut r = 0
}

// aarch64: the handler.  It gets the signal in x0, its info in x1 and the
// context in x2 (macOS: in x2, x3 and x4, x0 being the handler).  The
// registers of the place of the crash are in the context: pc, x29, sp and
// x30 at 272, 248, 264 and 256 from the start of the saved registers,
// which are at the context + 168 on Linux, at the context on FreeBSD,
// and at the address at the context + 48 on macOS.  The address of the
// fault is in the info, at 16 (Linux) or 24.  rt.crash gets a block of
// 8 words: the signal, pc, x29, sp, x30, the address, the table, 0.  x29
// = 0 ends the frame records there, and no coroutine runs.
//
// rt.crash returns the signal in x0.  The handler then sets its action
// back to the default (sigaction with 32 zero bytes, at [sp, #16]),
// sends it to the program (kill) and lets it through (sigprocmask
// SIG_UNBLOCK: 1 on Linux, 2 on the others, with the set
// 1 << (signal - 1) at [sp, #48]): the signal is held while its handler
// runs, and comes now.  When it went to another thread, which ends the
// program, this one waits in a loop.  When kill fails the program ends
// with 128 + the signal.
fn a64_crash_handler() (r: i64)
{
    mut g_cr_handler = g_code_pos
    if g_os == OS_MACOS {
        mut r = a64(0xAA0203E0)     // mov x0, x2
        mut r = a64(0xAA0303E1)     // mov x1, x3
        mut r = a64(0xF9401882)     // ldr x2, [x4, #48]
    }
    if g_os == OS_LINUX {
        mut r = a64(0x9102A042)     // add x2, x2, #168
    }
    mut r = a64(0xD10103FF)         // sub sp, sp, #64
    mut r = a64(0xF90003E0)         // str x0, [sp]
    mut r = a64(0xF9408849)         // ldr x9, [x2, #272]
    mut r = a64(0xF90007E9)         // str x9, [sp, #8]
    mut r = a64(0xF9407C49)         // ldr x9, [x2, #248]
    mut r = a64(0xF9000BE9)         // str x9, [sp, #16]
    mut r = a64(0xF9408449)         // ldr x9, [x2, #264]
    mut r = a64(0xF9000FE9)         // str x9, [sp, #24]
    mut r = a64(0xF9408049)         // ldr x9, [x2, #256]
    mut r = a64(0xF90013E9)         // str x9, [sp, #32]
    if g_os == OS_LINUX {
        mut r = a64(0xF9400829)     // ldr x9, [x1, #16]
    } else {
        mut r = a64(0xF9400C29)     // ldr x9, [x1, #24]
    }
    mut r = a64(0xF90017E9)         // str x9, [sp, #40]
    mut r = a64_adr(9, g_lt_off)
    mut r = a64(0xF9001BE9)         // str x9, [sp, #48]
    mut r = a64(0xF9001FFF)         // str xzr, [sp, #56]
    mut r = a64(0x910003E0)         // mov x0, sp
    mut r = a64(0xD280001D)         // mov x29, #0
    mut r = a64(0xD280001E)         // mov x30, #0
    mut r = a64(0xD2800014)         // mov x20, #0
    mut r = a64_push()
    mut r = a64_branch(0x94000000, rtl_sym_off(253))
    // the signal is in x0: add sp, sp, #16 (the argument) ; str x0, [sp]
    mut r = a64(0x910043FF)
    mut r = a64(0xF90003E0)
    mut r = a64(0xA9017FFF)         // stp xzr, xzr, [sp, #16]
    mut r = a64(0xA9027FFF)         // stp xzr, xzr, [sp, #32]
    mut r = a64(0x910043E1)         // add x1, sp, #16
    mut r = a64(0xD2800002)         // mov x2, #0
    if g_os == OS_LINUX {
        mut r = a64(0xD2800103)     // mov x3, #8: the size of the mask
    }
    mut r = a64_syscall(SYS_SIGACTION)         // sigaction
    mut r = a64(0xF94003E0)         // ldr x0, [sp]
    mut r = a64(0xD100040A)         // sub x10, x0, #1
    mut r = a64(0xD2800029)         // mov x9, #1
    mut r = a64(0x9ACA2129)         // lsl x9, x9, x10
    mut r = a64(0xA9037FE9)         // stp x9, xzr, [sp, #48]
    mut r = a64_syscall(SYS_GETPID)         // getpid
    mut r = a64(0xF94003E1)         // ldr x1, [sp]
    if g_os == OS_MACOS {
        mut r = a64(0xD2800022)     // mov x2, #1: POSIX
    }
    mut r = a64_syscall(SYS_KILL)         // kill
    mut r = a64_sys_error()
    // cbnz x0, fail
    mut r = a64(0xB5000000 | ((((g_cr_fail - g_code_pos) >> 2) & 524287) << 5))
    mut r = a64_imm(0, os_pick(2, 1, 1, 2))
    mut r = a64(0x9100C3E1)         // add x1, sp, #48
    mut r = a64(0xD2800002)         // mov x2, #0
    if g_os == OS_LINUX {
        mut r = a64(0xD2800103)     // mov x3, #8
    }
    mut r = a64_syscall(SYS_SIGPROCMASK)         // sigprocmask
    mut r = a64(0x14000000)         // b .
    mut g_cr_fail = g_code_pos
    mut r = a64(0xF94003E0)         // ldr x0, [sp]
    mut r = a64(0x91020000)         // add x0, x0, #128
    mut r = a64_exit(1)
    mut r = 0
}

// x86-64: the setup (see a64_crash_setup), a function that keeps rdi and
// rsi.  On Linux the action names a restorer, which the kernel requires.
fn x64_crash_setup() (r: i64)
{
    let i: i64 = 0
    mut g_cr_setup = g_code_pos
    mut r = xb(4, 0x554889E5)       // push rbp ; mov rbp, rsp
    mut r = xb(2, 0x5756)           // push rdi ; push rsi
    mut r = xb(4, 0x4883EC30)       // sub rsp, 48
    // mmap(0, 65536, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
    mut r = xb(2, 0x31FF)           // xor edi, edi
    mut r = code8(0xBE)             // mov esi, 65536
    mut r = code32(65536)
    mut r = code8(0xBA)             // mov edx, 3
    mut r = code32(3)
    mut r = xb(2, 0x41BA)           // mov r10d, flags
    mut r = code32(os_value(1))
    mut r = xb(3, 0x49C7C0)         // mov r8, -1
    mut r = code32(-1)
    mut r = xb(3, 0x4531C9)         // xor r9d, r9d
    mut r = x64_syscall(SYS_MMAP)
    mut r = x64_sys_error()
    mut r = xb(3, 0x4885C0)         // test rax, rax
    mut r = xb(2, 0x0F88)           // js skip
    mut r = x64_rel32(g_cr_skip)
    // stack_t at [rsp]: the address, the size and the flags 0 (Linux:
    // the flags, then the size)
    mut r = xb(4, 0x48890424)       // mov [rsp], rax
    mut r = xb(5, 0x48C7442408)     // mov qword [rsp + 8], ...
    if g_os == OS_LINUX { mut r = code32(0) } else { mut r = code32(65536) }
    mut r = xb(5, 0x48C7442410)     // mov qword [rsp + 16], ...
    if g_os == OS_LINUX { mut r = code32(65536) } else { mut r = code32(0) }
    mut r = xb(3, 0x4889E7)         // mov rdi, rsp
    mut r = xb(2, 0x31F6)           // xor esi, esi
    mut r = x64_syscall(SYS_SIGALTSTACK)         // sigaltstack
    mut g_cr_skip = g_code_pos
    // the action at [rsp]: the handler first
    mut r = xb(3, 0x488D05)         // lea rax, [rip + handler]
    mut r = x64_rel32(g_cr_handler)
    mut r = xb(4, 0x48890424)       // mov [rsp], rax
    mut r = xb(5, 0x48C7442408)     // mov qword [rsp + 8], flags
    if g_os == OS_LINUX {
        // SA_ONSTACK | SA_SIGINFO | SA_RESTORER, the restorer
        mut r = code32(0x0C000004)
        mut r = xb(3, 0x488D05)     // lea rax, [rip + restorer]
        mut r = x64_rel32(g_cr_restorer)
        mut r = xb(5, 0x4889442410) // mov [rsp + 16], rax
    } else {
        // FreeBSD: SA_ONSTACK | SA_SIGINFO (4 bytes), the mask 0
        mut r = code32(65)
        mut r = xb(5, 0x48C7442410) // mov qword [rsp + 16], 0
        mut r = code32(0)
    }
    mut r = xb(5, 0x48C7442418)     // mov qword [rsp + 24], 0
    mut r = code32(0)
    mut i = 0
    while i < 5 {
        mut r = code8(0xBF)         // mov edi, signal
        mut r = code32(crash_signal(i))
        mut r = xb(3, 0x4889E6)     // mov rsi, rsp
        mut r = xb(2, 0x31D2)       // xor edx, edx
        if g_os == OS_LINUX {
            mut r = xb(2, 0x41BA)   // mov r10d, 8: the size of the mask
            mut r = code32(8)
        }
        mut r = x64_syscall(SYS_SIGACTION)     // sigaction
        mut i = i + 1
    }
    if g_prof != 0 { mut r = x64_prof_setup() }
    mut r = xb(4, 0x4883C430)       // add rsp, 48
    mut r = xb(4, 0x5E5F5DC3)       // pop rsi ; pop rdi ; pop rbp ; ret
    mut r = 0
}

// x86-64: the handler (see a64_crash_handler), with the signal in rdi,
// the info in rsi and the context in rdx.  The context has rip, rbp and
// rsp at 168, 120 and 160 on Linux, at 176, 88 and 200 on FreeBSD; the
// address of the fault is in the info at 16 (Linux) or 24.  rt.crash
// gets 0 for x30.  Behind it, as on aarch64: the default action at
// [rsp + 8], the set at [rsp + 40], kill and sigprocmask.
fn x64_crash_handler() (r: i64)
{
    mut g_cr_handler = g_code_pos
    mut r = xb(4, 0x4883E4F0)       // and rsp, -16
    mut r = xb(4, 0x4883EC40)       // sub rsp, 64
    mut r = xb(4, 0x48893C24)       // mov [rsp], rdi
    mut r = xb(3, 0x488B82)         // mov rax, [rdx + rip]
    mut r = code32(os_pick(0, 0, 168, 176))
    mut r = xb(5, 0x4889442408)     // mov [rsp + 8], rax
    mut r = xb(3, 0x488B82)         // mov rax, [rdx + rbp]
    mut r = code32(os_pick(0, 0, 120, 88))
    mut r = xb(5, 0x4889442410)     // mov [rsp + 16], rax
    mut r = xb(3, 0x488B82)         // mov rax, [rdx + rsp]
    mut r = code32(os_pick(0, 0, 160, 200))
    mut r = xb(5, 0x4889442418)     // mov [rsp + 24], rax
    mut r = xb(5, 0x48C7442420)     // mov qword [rsp + 32], 0
    mut r = code32(0)
    mut r = xb(3, 0x488B46)         // mov rax, [rsi + address]
    mut r = code8(os_pick(0, 0, 16, 24))
    mut r = xb(5, 0x4889442428)     // mov [rsp + 40], rax
    mut r = xb(3, 0x488D05)         // lea rax, [rip + table]
    mut r = x64_rel32(g_lt_off)
    mut r = xb(5, 0x4889442430)     // mov [rsp + 48], rax
    mut r = xb(5, 0x48C7442438)     // mov qword [rsp + 56], 0
    mut r = code32(0)
    mut r = xb(3, 0x4889E0)         // mov rax, rsp
    mut r = xb(2, 0x31ED)           // xor ebp, ebp
    mut r = xb(3, 0x4531E4)         // xor r12d, r12d
    mut r = code8(0x50)             // push rax
    mut r = code8(0xE8)             // call rt.crash
    mut r = x64_rel32(rtl_sym_off(253))
    mut r = code8(0x59)             // pop rcx: the argument (rax: the signal)
    mut r = xb(4, 0x48890424)       // mov [rsp], rax
    mut r = xb(2, 0x31C9)           // xor ecx, ecx
    mut r = xb(5, 0x48894C2408)     // mov [rsp + 8], rcx
    mut r = xb(5, 0x48894C2410)     // mov [rsp + 16], rcx
    mut r = xb(5, 0x48894C2418)     // mov [rsp + 24], rcx
    mut r = xb(5, 0x48894C2420)     // mov [rsp + 32], rcx
    mut r = xb(2, 0x89C7)           // mov edi, eax
    mut r = xb(5, 0x488D742408)     // lea rsi, [rsp + 8]
    mut r = xb(2, 0x31D2)           // xor edx, edx
    if g_os == OS_LINUX {
        mut r = xb(2, 0x41BA)       // mov r10d, 8: the size of the mask
        mut r = code32(8)
    }
    mut r = x64_syscall(SYS_SIGACTION)         // sigaction
    mut r = xb(3, 0x8B0C24)         // mov ecx, [rsp]
    mut r = xb(2, 0xFFC9)           // dec ecx
    mut r = code8(0xB8)             // mov eax, 1
    mut r = code32(1)
    mut r = xb(3, 0x48D3E0)         // shl rax, cl
    mut r = xb(5, 0x4889442428)     // mov [rsp + 40], rax
    mut r = xb(5, 0x48C7442430)     // mov qword [rsp + 48], 0
    mut r = code32(0)
    mut r = x64_syscall(SYS_GETPID)         // getpid
    mut r = xb(2, 0x89C7)           // mov edi, eax
    mut r = xb(3, 0x8B3424)         // mov esi, [rsp]
    mut r = x64_syscall(SYS_KILL)         // kill
    mut r = x64_sys_error()
    mut r = xb(3, 0x4885C0)         // test rax, rax
    mut r = xb(2, 0x0F85)           // jnz fail
    mut r = x64_rel32(g_cr_fail)
    mut r = code8(0xBF)             // mov edi, SIG_UNBLOCK
    mut r = code32(os_pick(2, 1, 1, 2))
    mut r = xb(5, 0x488D742428)     // lea rsi, [rsp + 40]
    mut r = xb(2, 0x31D2)           // xor edx, edx
    if g_os == OS_LINUX {
        mut r = xb(2, 0x41BA)       // mov r10d, 8
        mut r = code32(8)
    }
    mut r = x64_syscall(SYS_SIGPROCMASK)         // sigprocmask
    mut r = xb(2, 0xEBFE)           // jmp .
    mut g_cr_fail = g_code_pos
    mut r = xb(3, 0x8B3C24)         // mov edi, [rsp]
    mut r = xb(2, 0x81C7)           // add edi, 128
    mut r = code32(128)
    mut r = x64_syscall(SYS_EXIT)
    if g_os == OS_LINUX {
        // the restorer: rt_sigreturn
        mut g_cr_restorer = g_code_pos
        mut r = code8(0xB8)         // mov eax, 15
        mut r = code32(15)
        mut r = xb(2, 0x0F05)       // syscall
    }
    mut r = 0
}
