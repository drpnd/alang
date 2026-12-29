// DFVM assembler (selfhost/dfvm_as.al): globals, reading the text, symbols, instructions, operands and bytecode.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Globals ===

// What to write: g_fmt (FMT_BYTECODE, FMT_OBJECT, FMT_RUN or FMT_EXEC).
// Machine code is made for the processor g_isa (ISA_AARCH64, ISA_X86_64;
// ISA_WASM for a WebAssembly module) and the system g_os (OS_MACOS,
// OS_LINUX, OS_FREEBSD; OS_WEB for a module).  The system and the
// processor this program itself runs on are __target_os() and
// __target_cpu().
let g_fmt: i64 = 0
let g_isa: i64 = 0
let g_os: i64 = 0

// g_libc is 1 when the code calls the C library for what it asks of the
// system, and the functions of .extern and .export lines with the C
// calling convention (see "Calls through the C library"): --libc for
// macOS, and always for iOS.  g_plat is the platform that a Mach-O file
// names: PLAT_MACOS, PLAT_IOS or PLAT_IOS_SIMULATOR.  iOS is OS_MACOS, an
// Apple system like macOS.
let g_libc: i64 = 0
let g_plat: i64 = 1

// --host-stubs: 1 when the functions of the host (.extern) get bodies
// here that end the program (host_stubs in dfvm_as.al); target_has then
// says nothing of them (needs_pass).
let g_stubs: i64 = 0

// --run: the argument count and the argument vector that the program's
// main gets, and the offset of the data from the start of the code (both
// lie in one piece of memory).
let g_run_argc: i64 = 0
let g_run_argv: i64 = 0
let g_run_data: i64 = 0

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
// value = code offset, g_sym_aux = number of the function), labels (kind
// 3, value = code offset) and functions that an object file calls and
// does not define (kind 4, value = external number), functions of the
// host (kind 5, .extern) and exported names (kind 6, .export), both with
// the number of the line.  A label belongs to the function it stands in
// (g_sym_scope); the others have scope 0.
// g_sym_hash maps a name to its index + 1.
let g_sym_kind: i64 = 0
let g_sym_scope: i64 = 0
let g_sym_ptr: i64 = 0
let g_sym_len: i64 = 0
let g_sym_val: i64 = 0
let g_sym_aux: i64 = 0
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
// g_scope_next counts the .func lines so that every phase numbers the
// functions alike.  g_fn_params and g_fn_slots hold, by function number,
// how many parameters and how many slots a function has (from phase 1).
let g_scope: i64 = 0
let g_scope_stack: i64 = 0
let g_depth: i64 = 0
let g_scope_next: i64 = 0
let g_fn_params: i64 = 0
let g_fn_slots: i64 = 0

// Slots of the function being read.  A nested function uses the entries
// from g_loc_base on; g_loc_stack keeps the outer bases.  g_par_n counts
// the parameters read so far (g_par_stack keeps the outer counts), and
// g_par_open is 1 while the function may still declare parameters.
let g_loc_ptr: i64 = 0
let g_loc_len: i64 = 0
let g_loc_n: i64 = 0
let g_loc_base: i64 = 0
let g_loc_stack: i64 = 0
let g_par_n: i64 = 0
let g_par_stack: i64 = 0
let g_par_open: i64 = 0

// Output: the code and the strings.  g_phase is the phase (0, 1, 2) and
// g_emit is 1 in phase 2, when bytes are stored.
let g_code: i64 = 0
let g_code_pos: i64 = 0
let g_code_size: i64 = 0
let g_strs: i64 = 0
let g_strs_pos: i64 = 0
let g_phase: i64 = 0
let g_emit: i64 = 0

// The operands of the instruction being written (see read_operands).
let g_a: i64 = 0
let g_b: i64 = 0
let g_ext: i64 = 0          // external number of the called function, or -1
let g_fn_idx: i64 = 0       // symbol of the called function, or -1

// Object files: the external functions (g_ext_sym is the symbol of each),
// the relocations (see reloc), the print routines in use and their code
// offsets, and the code offset of the entry point (-1 without main).
let g_ext_n: i64 = 0
let g_ext_sym: i64 = 0
let g_ext_final: i64 = 0
let g_rel_off: i64 = 0
let g_rel_kind: i64 = 0
let g_rel_sym: i64 = 0
let g_rel_n: i64 = 0
let g_rt_int: i64 = 0
let g_rt_str: i64 = 0
let g_rt_eq: i64 = 0
let g_rt_int_off: i64 = 0
let g_rt_str_off: i64 = 0
let g_rt_eq_off: i64 = 0
let g_entry_off: i64 = 0

// Calls through the C library (g_libc): the functions of C that the code
// calls, by number (g_cx_ptr is the address of a name, g_cx_len its
// length, without the underscore of Mach-O; g_cx_final its symbol), the
// small routines that make each system call (g_os_use 1 by call number
// of os_nr when one is needed, g_os_off its code offset), the number of
// the .extern line of the function that call @NAME names (g_cext, -1 for
// any other), and the code offset of the function of every .export line
// (g_wx_off).
let g_cx_n: i64 = 0
let g_cx_ptr: i64 = 0
let g_cx_len: i64 = 0
let g_cx_final: i64 = 0
let g_os_use: i64 = 0
let g_os_off: i64 = 0
let g_cext: i64 = 0
let g_wx_off: i64 = 0
// The places of the values of a call of C (cc_place): the next x
// register, the next d register, the bytes on the stack so far, and the
// place of the value placed last (a register, or -1 and its offset on
// the stack).
let g_cc_ngrn: i64 = 0
let g_cc_nsrn: i64 = 0
let g_cc_nsaa: i64 = 0
let g_cc_reg: i64 = 0
let g_cc_stk: i64 = 0

// Coroutines in machine code are stackless (see "Coroutines" below): a
// function written with .coro keeps everything that lives across a yield
// in its frame on the heap, and one register (x20, r12) holds the frame of
// the coroutine that is running, 0 outside of every coroutine.
// g_fn_coro holds, by function number, 1 for a .coro and 0 for a .func.
let g_fn_coro: i64 = 0

// Threads in machine code (see "Threads and atomics").  The place where a
// new thread starts (g_rt_thr, at g_rt_thr_off) is written at the end of
// the code when a program starts threads.  g_rt_dat is 1 when the program
// uses the data of the runtime (builtin rt_data): rt_data_size bytes
// behind the strings, zero at the start.  g_strs_size is the size of the
// strings, known after phase 1.
let g_rt_thr: i64 = 0
let g_rt_thr_off: i64 = 0
let g_rt_dat: i64 = 0
let g_strs_size: i64 = 0

// The vector kernels (see "Vector kernels").  g_simd is what --simd asks
// for on x86-64: 0 both bodies of a kernel and the check of the processor
// when the program runs, 1 the SSE2 body, 2 the AVX2 body.  g_vk_use has
// a 1 for every kernel routine the program calls and g_vk_off its code
// offset.  g_vk_cpu_off is the code offset of the processor check, and
// g_vk_word is 1 when the data ends with the word that keeps its answer.
let g_simd: i64 = 0
let g_vk_use: i64 = 0
let g_vk_off: i64 = 0
let g_vk_cpu_off: i64 = 0
let g_vk_word: i64 = 0

// Kernel functions (see "Kernel functions").  g_kern is 1 while a
// .kernel is read, g_fn_kern has a 1 for every function number that is
// one.  g_kd and g_kvd are the depths of the operand stack of whole
// numbers and of the operand stack of vectors at the instruction being
// written; g_kns and g_knv count the scalar and the vector locals given a
// place so far (kern_slot; a local that kern_weigh did not see gets the
// next place).  By local (an index like that of g_loc_ptr): g_loc_kk is 0
// for a scalar and the vector type (vec_type_word) for a vector, g_loc_kr
// its register (-1: it lives in the frame).  g_kl_* are the labels of
// the kernel with the depth of the stack there, g_kprev is 1 when the
// last instruction does not go on to the next one (br, ret).
let g_kern: i64 = 0
let g_fn_kern: i64 = 0
let g_kd: i64 = 0
let g_kvd: i64 = 0
let g_kns: i64 = 0
let g_knv: i64 = 0
let g_loc_kk: i64 = 0
let g_loc_kr: i64 = 0
let g_kl_ptr: i64 = 0
let g_kl_len: i64 = 0
let g_kl_dep: i64 = 0
let g_kl_n: i64 = 0
let g_kprev: i64 = 0
// kern_weigh: by declaration of the kernel (param, ret NAME and local, in
// their order) g_kw_ptr and g_kw_len the name, g_kw_vec 1 for a vector,
// g_kw_w the weight, g_kw_use the number of uses and g_kw_rank the place
// among those of its kind; g_kw_np is the number of its parameters;
// g_kwl_* the labels with their lines, g_kwp_a and g_kwp_b the lines of
// the loops (a label and a later branch to it).
// kern_places (places.al): g_kw_bit the number of a whole-number local
// among them (-1 for another local), g_kw_nreg the registers that the
// function uses for them, g_kw_nfl how many of them live in the frame,
// g_kw_zero the registers that the start of the function clears (bit p
// for place p), g_kw_zfr 1 when it clears the frame of a kernel too (a
// local in memory is read before it is set, or the kernel has vectors).  The nodes: g_kn_kind and g_kn_arg (KN_...), g_kn_n of
// them; g_kn_lab the node of a label; g_kn_in, g_kn_w words of bits for
// a node: the locals that are needed in front of it; g_kn_mask the
// registers taken at a node, g_kn_pres 1 where the local being placed is
// present, g_kn_ord the locals by weight; g_kh_lab and g_kh_loc the
// locals of the .bound and .turns lines of the loop at a label, g_kh_cur
// the label of the last .loop line.  g_kn_bad: the places of the weights
// (the function is too large, or has a line that is not understood);
// g_kpack is 0 for --places=0, which asks for that everywhere, and
// g_kloc 1 for --locals, which prints the places.
let g_kw_bit: i64 = 0
let g_kw_nreg: i64 = 0
let g_kw_nfl: i64 = 0
let g_kw_zero: i64 = 0
let g_kw_zfr: i64 = 1
let g_kn_kind: i64 = 0
let g_kn_arg: i64 = 0
let g_kn_n: i64 = 0
let g_kn_lab: i64 = 0
let g_kn_in: i64 = 0
let g_kn_w: i64 = 0
let g_kn_mask: i64 = 0
let g_kn_pres: i64 = 0
let g_kn_ord: i64 = 0
let g_kn_bad: i64 = 0
let g_kh_lab: i64 = 0
let g_kh_loc: i64 = 0
let g_kh_n: i64 = 0
let g_kh_cur: i64 = 0
let g_kpack: i64 = 1
let g_kloc: i64 = 0
let g_kw_ptr: i64 = 0
let g_kw_len: i64 = 0
let g_kw_vec: i64 = 0
let g_kw_w: i64 = 0
let g_kw_rank: i64 = 0
let g_kw_use: i64 = 0
let g_kw_n: i64 = 0
let g_kw_np: i64 = 0
let g_kwl_ptr: i64 = 0
let g_kwl_len: i64 = 0
let g_kwl_line: i64 = 0
let g_kwl_n: i64 = 0
let g_kwp_a: i64 = 0
let g_kwp_b: i64 = 0
let g_kwp_n: i64 = 0
// Entries of the stacks that are not in their registers yet (see
// "Kernel functions"): by depth, g_ks_al the register of the scalar local
// the entry is (-1: none), g_ks_ck 1 when it is the constant g_ks_cv,
// g_kv_al the first register of the vector local it is.  g_kpf_d is the
// depth whose value is in the flags, with condition g_kpf_c (-1: none);
// g_kpc is 1 when the top is a comparison not written yet: of register
// g_kpc_a with register g_kpc_b (or, when g_kpc_i is 1, the constant
// g_kpc_b), condition g_kpc_c.
let g_ks_al: i64 = 0
let g_ks_ck: i64 = 0
let g_ks_cv: i64 = 0
let g_kv_al: i64 = 0
let g_kpf_d: i64 = 0
let g_kpf_c: i64 = 0
let g_kpc: i64 = 0
let g_kpc_a: i64 = 0
let g_kpc_b: i64 = 0
let g_kpc_i: i64 = 0
let g_kpc_c: i64 = 0
// g_kpo is 1 when the top of the operand stack is the result of a
// two-operand instruction not written yet, so that pop_local can write
// it into the local at once (and add can take a shift as it is):
// g_kpo_op (the instruction, or one of KPO_..., names.al: KPO_SHL for lsl
// by g_kpo_b, KPO_ADD_SHL for add of g_kpo_a and g_kpo_b shifted left by
// g_kpo_s, KPO_LOAD for a load, with the offset g_kpo_d and the type
// g_kpo_t, and so on), its operands g_kpo_a and
// g_kpo_b (a constant when g_kpo_i is 1).  g_kvpo is the same for the
// top of the vector stack: instruction g_kvpo_op on the vectors at
// g_kvpo_a and g_kvpo_b.
let g_kpo: i64 = 0
let g_kpo_op: i64 = 0
let g_kpo_a: i64 = 0
let g_kpo_b: i64 = 0
let g_kpo_i: i64 = 0
let g_kpo_s: i64 = 0
let g_kpo_d: i64 = 0
let g_kpo_t: i64 = 0
let g_kvpo: i64 = 0
let g_kvpo_op: i64 = 0
let g_kvpo_a: i64 = 0
let g_kvpo_b: i64 = 0
let g_kvpo_i: i64 = 0       // the number of i32x8.rotl
// The load just written into vector registers (a64_kv_loaded): the code
// position after it, its instructions and its first register.
let g_kvld_end: i64 = 0
let g_kvld_n: i64 = 0
let g_kvld_p: i64 = 0
// x86-64 (see "Kernel functions", x86-64): g_kavx is 1 while the AVX2
// body of a kernel is written, 0 for the SSE2 body.  g_kb_body is 1
// while the first of two bodies is written, 2 for the second, 0 when the
// kernel has one; g_kb_pos and g_kb_line are where its lines start,
// g_kb_scope1 the function number of its first body, g_kb_err the count
// of errors before it, and g_kb_mute is 1 while the second body repeats
// the errors of the first (they are counted, not written).  g_fn_kb2
// keeps, by function number, the code offset of the second body.
let g_kavx: i64 = 0
let g_kb_body: i64 = 0
let g_kb_pos: i64 = 0
let g_kb_line: i64 = 0
let g_kb_scope1: i64 = 0
let g_kb_err: i64 = 0
let g_kb_mute: i64 = 0
let g_fn_kb2: i64 = 0

// Register functions (see there).  g_kreg is 1 while a .func is written
// by the code writer of the kernels; g_kreg_on is --registers (1: every
// .func that can be one, 0: none).  Of the function being written:
// g_kr_n counts its locals (parameters, named result and locals),
// g_kr_np its parameters, g_kr_nreg the locals in registers, g_kr_nfl
// those in the frame and g_kr_hn the homes its frame has.  g_kr_cr counts the results of the call just made
// that are still in the result registers; the first of them belongs at
// depth g_kr_cd.  Bit d of g_kr_sv is set while the entry at depth d
// waits in its home in the frame.  g_kr_ok is 0 when kreg_check finds
// something the code writer does not take: g_kr_why says what and
// g_kr_line where.  g_kr_rep is 1 with --functions, which prints every
// such function; g_kr_cnt and g_kr_all count the register functions and
// all functions of the text that are no coroutines.
let g_kreg: i64 = 0
let g_kreg_on: i64 = 1
let g_kr_n: i64 = 0
let g_kr_np: i64 = 0
let g_kr_nreg: i64 = 0
let g_kr_nfl: i64 = 0
let g_kr_hn: i64 = 0
let g_kr_cr: i64 = 0
let g_kr_cd: i64 = 0
let g_kr_sv: i64 = 0
let g_kr_ok: i64 = 0
let g_kr_why: i64 = 0
let g_kr_line: i64 = 0
let g_kr_rep: i64 = 0
let g_kr_cnt: i64 = 0
let g_kr_all: i64 = 0

// Loops of a kernel (see there).  g_pl_lvl is --pipeline: 0 no counted
// loops, 1 one turn at a time, 2 modulo scheduled; g_pl_rep is 1 with
// --loops.  g_pl_ok is 0 when the loop being read gets no counted loop,
// for the reason g_pl_why;
// g_pl_lp and g_pl_ll are the name of its label, g_pl_ss and g_pl_vs the
// stacks while it is read with their depths, g_pl_ver the stores so far.
// The tables and the number of rows in each: g_plf forms, g_pln
// instructions, g_ple edges, g_plt streams, g_plb bounds, g_pls locals,
// g_plp the free vector registers.  The schedule: g_pl_n instructions in
// a turn, a new turn every g_pl_ii cycles, g_pl_s stages, g_pl_k turns in
// the kernel, g_pl_ord 1 when they are in the order of the text, g_plq
// the order in the kernel, g_plm the slots taken in each cycle, g_plo the
// moments at which a register is taken, g_plc the registers of each
// value, g_pl_at a place in g_plo.
let g_pl_lvl: i64 = 1
let g_pl_rep: i64 = 0
let g_pl_ok: i64 = 0
let g_pl_why: string = 0
let g_pl_lp: i64 = 0
let g_pl_ll: i64 = 0
let g_pl_ss: i64 = 0
let g_pl_vs: i64 = 0
let g_pl_sd: i64 = 0
let g_pl_vd: i64 = 0
let g_pl_ver: i64 = 0
let g_plf: i64 = 0
let g_plf_n: i64 = 0
let g_pln: i64 = 0
let g_pln_n: i64 = 0
let g_ple: i64 = 0
let g_ple_n: i64 = 0
let g_plt: i64 = 0
let g_plt_n: i64 = 0
let g_plb: i64 = 0
let g_plb_n: i64 = 0
let g_pls: i64 = 0
let g_plp: i64 = 0
let g_plp_n: i64 = 0
let g_pl_n: i64 = 0
let g_pl_ii: i64 = 0
let g_pl_s: i64 = 0
let g_pl_k: i64 = 0
let g_pl_ord: i64 = 0
let g_plq: i64 = 0
let g_plm: i64 = 0
let g_plo: i64 = 0
let g_plc: i64 = 0
let g_pl_at: i64 = 0

// Turns that wait for memory (see there).  g_il_w is --turns, the most
// turns at once.  While a loop is read: g_il_ok is 0 when it gets no
// copies, for the reason g_il_why; g_il_has is 1 when it has a .turns
// line, at g_il_gw, with the local g_il_v, the step g_il_step and the
// flag g_il_flag; g_il_part, g_il_dead (the walk is behind a br) and
// g_il_again (a local was found to depend on a load: once more) are the
// state of the walk; g_il_bpos and g_il_bline are where the body starts
// and g_il_epos is where it ends.  The tables and the number of rows in
// each: g_ilv values, g_ils locals (by slot), g_il_st the stack with its
// depth g_il_sd, g_il_rec the addresses asked for last, g_il_sw the loads
// that wait, g_il_lab the labels of the body, g_il_out the labels outside
// it that it branches to, g_il_gl the .turns lines with their words
// among the globals (from phase 0), g_ili the events of the body with
// the sets of locals in front of them in g_ilw, g_il_rl the locals that
// keep their registers in the interleaved copy, g_il_lv by wait the set
// of them that is needed behind it.  A context has g_il_ctx bytes, there
// are g_il_n of them, from g_il_cbase on, and with the words of the
// driver and the queues they take g_il_area bytes of the stack;
// g_il_pend is the branch of the queue written last to the one behind
// it.  While the copies are written: g_il_mode
// is 1 in the plain copy and 2 in the interleaved one, whose labels have
// the scope g_il_scope; g_il_ws is where the name of the instruction
// being written starts; g_il_back is 1 when its operand is the label of
// the loop, g_il_stop 1 when the copy has ended; g_il_start is where a
// copy takes its next turn, g_il_plain and g_il_inter are the entries of
// the copies; g_il_cslot is the local kept from the register of the
// contexts (-1: none), g_il_g the first word of the loop among the
// globals, g_il_spoff what the stack pointer is below its place in the
// function, g_il_done the place in the text up to which the locals are
// declared already, g_il_count the loops with copies so far.  g_kw_blk
// has, by declaration of the kernel, the bytes of a local of bytes.
let g_il_w: i64 = 16
let g_il_ok: i64 = 0
let g_il_why: string = 0
let g_il_has: i64 = 0
let g_il_gw: i64 = 0
let g_il_v: i64 = 0
let g_il_step: i64 = 0
let g_il_flag: i64 = 0
let g_il_part: i64 = 0
let g_il_dead: i64 = 0
let g_il_again: i64 = 0
let g_il_bpos: i64 = 0
let g_il_bline: i64 = 0
let g_il_epos: i64 = 0
let g_ilv: i64 = 0
let g_ilv_n: i64 = 0
let g_ils: i64 = 0
let g_il_st: i64 = 0
let g_il_sd: i64 = 0
let g_il_rec: i64 = 0
let g_il_rec_n: i64 = 0
let g_il_sw: i64 = 0
let g_il_sw_n: i64 = 0
let g_il_lab: i64 = 0
let g_il_lab_n: i64 = 0
let g_il_out: i64 = 0
let g_il_out_n: i64 = 0
let g_il_gl: i64 = 0
let g_il_gl_n: i64 = 0
let g_ili: i64 = 0
let g_ili_n: i64 = 0
let g_ilw: i64 = 0
let g_il_rl: i64 = 0
let g_il_rl_n: i64 = 0
let g_il_lv: i64 = 0
let g_il_ctx: i64 = 0
let g_il_cbase: i64 = 0
let g_il_pend: i64 = 0
let g_il_n: i64 = 0
let g_il_area: i64 = 0
let g_il_mode: i64 = 0
let g_il_scope: i64 = 0
let g_il_ws: i64 = 0
let g_il_back: i64 = 0
let g_il_stop: i64 = 0
let g_il_start: i64 = 0
let g_il_plain: i64 = 0
let g_il_inter: i64 = 0
let g_il_cslot: i64 = 0
let g_il_g: i64 = 0
let g_il_spoff: i64 = 0
let g_il_done: i64 = 0
let g_il_count: i64 = 0
let g_kw_blk: i64 = 0

// The runtime written in alang (selfhost/dfvm_rt.al): the builtins that
// are DFVM functions instead of machine code written here.  Its DFVM
// assembly is the text in rt_text below.  When a program calls one of
// these builtins in machine code, the text is added behind the input
// (g_rtl_start is where it starts there, 0 before that) and assembled
// with it.  g_rtl_sym maps a builtin number to the symbol of its
// function plus 1.  g_rtl_need says which part the program needs: 1 the
// strings, channels and float helpers, 2 the coroutines as well;
// g_rtl_heap is 1 when it needs the heap (alloc and release, and every
// other part, which takes memory from there);
// g_rtl_mem is 1 when it needs the region and slab allocators,
// g_rtl_par when it needs the threads, g_rtl_sch when it needs the
// scheduler (which needs the coroutines and the threads as well),
// g_rtl_bnd when it checks indexes of slices (bounds_fail), g_rtl_num when
// it prints a float or a u64 (the text of numbers), g_rtl_crash when it
// gets the crash report (rt.crash, see "Lines and crashes"), g_rtl_prof
// when it reports where its time went (rt.prof_report, see "Profiles").
// g_rtl_web is
// 1 for a WebAssembly module, which gets all of the runtime and the
// functions that are for the web only (rt.web_NAME).
let g_rtl_len: i64 = 0
let g_rtl_copy: i64 = 0
let g_rtl_end: i64 = 0
let g_rtl_start: i64 = 0
let g_rtl_need: i64 = 0
let g_rtl_mem: i64 = 0
let g_rtl_heap: i64 = 0
let g_rtl_par: i64 = 0
let g_rtl_sch: i64 = 0
let g_rtl_bnd: i64 = 0
let g_rtl_num: i64 = 0
let g_rtl_web: i64 = 0
let g_rtl_crash: i64 = 0
let g_rtl_prof: i64 = 0
let g_rtl_sym: i64 = 0

// What the processor of the program can do, found when the program
// starts: g_cpu_glob is the word among the globals that says so (-1:
// there is none), on macOS for aarch64 1 when the processor counts the
// bits of a register in one instruction (FEAT_CSSC; see a64_cpu_setup);
// g_cpu_on is 0 for --popcount=vector, which asks for no such word.
let g_cpu_glob: i64 = -1
let g_cpu_on: i64 = 1

// 1 for --profile: the program notes where it spends its time and
// reports at its end (see "Profiles"); g_pf_glob is the word among the
// globals that holds the buffer of its samples.
let g_prof: i64 = 0
let g_pf_glob: i64 = 0

// The instruction written last in the function, 0 after a label: push_ret2
// must come right after a call.  g_prev_a is its operand (push_retn K).
let g_prev_op: i64 = 0
let g_prev_a: i64 = 0

// The object file being built, the names of its symbols, and its symbol
// table (see build_symbols).
let g_out: i64 = 0
let g_out_pos: i64 = 0
let g_snm: i64 = 0
let g_snm_pos: i64 = 0
let g_osym_name: i64 = 0
let g_osym_kind: i64 = 0
let g_osym_val: i64 = 0
let g_osym_n: i64 = 0
let g_osym_def: i64 = 0     // the first symbol defined here
let g_osym_undef: i64 = 0   // the first symbol from another file
let g_sh_link: i64 = 0
let g_sh_info: i64 = 0
let g_sh_ent: i64 = 0

// WebAssembly (see "WebAssembly" below).
//
// The instructions of the functions being read, in phase 2: the
// operation (an opcode, or a number from 500 on, see wa_pops), its
// operands and its line.  Those of the innermost function start at
// g_wi_base; g_wi_stack keeps the outer starts.  Phase 1 only counts
// them, which gives every label its place.
let g_wi_op: i64 = 0
let g_wi_a: i64 = 0
let g_wi_b: i64 = 0
let g_wi_line: i64 = 0
let g_wi_cap: i64 = 0
let g_wi_n: i64 = 0
let g_wi_base: i64 = 0
let g_wi_stack: i64 = 0

// By place in the function being written (wa_depths, wa_shape): the
// depth of the operand stack (-1: never reached), 1 for a label that is
// branched to, the depth there, the block that ends there (its start, or
// -1), the loop that starts there (its end, or 0), the innermost loop
// around it, the blocks that start there (a list through g_wp_next), and
// the number of the label for br_table.
let g_wp_dep: i64 = 0
let g_wp_tgt: i64 = 0
let g_wp_tdep: i64 = 0
let g_wp_blk: i64 = 0
let g_wp_loop: i64 = 0
let g_wp_in: i64 = 0
let g_wp_head: i64 = 0
let g_wp_next: i64 = 0
let g_wp_seg: i64 = 0
let g_wp_cap: i64 = 0

// The open blocks and loops: 1 for a loop, the label, the end.
let g_ws_kind: i64 = 0
let g_ws_lab: i64 = 0
let g_ws_end: i64 = 0
let g_ws_n: i64 = 0

// The function being written: its greatest depth, the greatest depth at a
// yield, 1 when it uses br_table, the label it is behind and the number of
// labels, 1 when it is a coroutine, 1 when it uses alloca, 1 while the
// operand stack waits in the stack locals, the depth, and the locals:
// two for a moment, the stack locals, and three i32 (the label to go to,
// the frame of the coroutine, the stack pointer at the start).
let g_w_max: i64 = 0
let g_w_ymax: i64 = 0
let g_w_disp: i64 = 0
let g_w_seg: i64 = 0
let g_w_segs: i64 = 0
let g_w_co: i64 = 0
let g_w_al: i64 = 0
let g_w_sp: i64 = 0
let g_w_d: i64 = 0
let g_w_t0: i64 = 0
let g_w_t1: i64 = 0
let g_w_s0: i64 = 0
let g_w_pc: i64 = 0
let g_w_fr: i64 = 0
let g_w_sv: i64 = 0
// The length of the body when its last byte widened a comparison to i64.
let g_w_cmp: i64 = 0
// A .kernel on the web (see "Kernel functions on the web"): the vector
// type of every slot of the function being read, the depth of the vector
// stack there, 1 when it uses vectors; in the function being written its
// number of slots, its first local of type v128 and the i32 for an
// address.
let g_wv_kind: i64 = 0
let g_wv_d: i64 = 0
let g_wv_on: i64 = 0
let g_wv_slots: i64 = 0
let g_w_v0: i64 = 0
let g_w_ka: i64 = 0

// Buffers (see wb_new): the body being written, all bodies, the types,
// the module and a part of it.
let g_w_body: i64 = 0
let g_w_code: i64 = 0
let g_w_types: i64 = 0
let g_w_mod: i64 = 0
let g_w_sec: i64 = 0
let g_w_tmp: i64 = 0

// The types of functions: where each one lies in g_w_types; by number of
// parameters, the type plus 1 of the functions of the program.
let g_wt_off: i64 = 0
let g_wt_len: i64 = 0
let g_wt_n: i64 = 0
let g_wt_ar: i64 = 0

// By function number: the symbol, its body in g_w_code, 1 when it can be
// reached, its number in the module among the functions of the program,
// and its function value (0: none).
let g_wf_sym: i64 = 0
let g_wf_off: i64 = 0
let g_wf_len: i64 = 0
let g_wf_live: i64 = 0
let g_wf_num: i64 = 0
let g_wf_tab: i64 = 0
let g_wf_n: i64 = 0
let g_wf_tabs: i64 = 0
let g_wf_lives: i64 = 0

// What the functions use, for wa_reach: lists by function number.  A use
// is a function number, that plus 2^32 for a function value, -1 for
// alloca, or -2 - h for the function h of the host.
let g_we_head: i64 = 0
let g_we_next: i64 = 0
let g_we_to: i64 = 0
let g_we_n: i64 = 0
let g_we_cap: i64 = 0

// The functions of the host: first those that the runtime needs (one for
// each of the builtins in wa_host_init), then the .extern lines.  The
// name and its length, the types (their place and number in g_wh_types),
// the type of the result (0: none), the text of the declaration, and the
// number of the import plus 1 when the program uses it.
let g_wh_n: i64 = 0
let g_wh_own: i64 = 0
let g_wh_name: i64 = 0
let g_wh_len: i64 = 0
let g_wh_par: i64 = 0
let g_wh_np: i64 = 0
let g_wh_res: i64 = 0
let g_wh_txt: i64 = 0
let g_wh_imp: i64 = 0
let g_wh_types: i64 = 0
let g_wh_types_n: i64 = 0
let g_wh_imps: i64 = 0
// By builtin number: the function of the host that does it, plus 1.
let g_wh_bid: i64 = 0

// The .export lines: the symbol of the name, the types, the type of the
// result, the text, and the function number.
let g_wx_n: i64 = 0
let g_wx_sym: i64 = 0
let g_wx_par: i64 = 0
let g_wx_np: i64 = 0
let g_wx_res: i64 = 0
let g_wx_txt: i64 = 0
let g_wx_fn: i64 = 0

// 1 in the first run of phase 2; 1 while a function that is left out is
// read; 1 when the module needs alloca; the addresses of the frame sizes
// of the coroutines, of the stack for alloca and of the strings; and 1 to
// leave the names of the functions out (--strip).
let g_w_dry: i64 = 0
let g_w_drop: i64 = 0
let g_w_alloca: i64 = 0
let g_w_atab: i64 = 0
let g_w_astk: i64 = 0
let g_w_astr: i64 = 0
let g_w_strip: i64 = 0
// The type of the result that host_types has read.
let g_hd_res: i64 = 0

// === Runtime ===

fn sys_write(fd: i64, buf: string, len: i64) (r: i64)
{
    mut r = __os_write(fd, buf, len)
}

fn sys_read(fd: i64, buf: i64, len: i64) (r: i64)
{
    mut r = __os_read(fd, buf, len)
}

fn sys_close(fd: i64) (r: i64)
{
    mut r = __os_close(fd)
}

// Zero-filled memory from the kernel.
fn alloc(size: i64) (r: i64)
{
    mut r = __os_alloc(size)
}

fn str_len(s: string) (r: i64)
{
    let n: i64 = 0
    mut n = 0
    while __byte_load(s, n) != 0 {
        mut n = n + 1
    }
    mut r = n
}

fn put(fd: i64, s: string) (r: i64)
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
fn fail_at(msg: string, detail: i64, detail_len: i64) (r: i64)
{
    mut g_errors = g_errors + 1
    if g_kb_mute == 1 {
        mut r = 0
    } else {
        mut r = fail_print(msg, detail, detail_len)
    }
}

fn fail_print(msg: string, detail: i64, detail_len: i64) (r: i64)
{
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

fn fail(msg: string) (r: i64)
{
    mut r = fail_at(msg, 0, 0)
}

// An error about the word scan_word found last.
fn fail_word(msg: string) (r: i64)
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
        mut end = -1
        mut inq = 0
        mut more = 1
        while more == 1 {
            if i >= g_src_len {
                mut more = 0
            } else {
                mut c = __byte_load(g_src, i)
                if c == '\n' {
                    mut more = 0
                } else {
                    if end < 0 {
                        if inq == 1 {
                            if c == '\\' {
                                mut i = i + 1
                            }
                            if c == '"' {
                                mut inq = 0
                            }
                        } else {
                            if c == '"' {
                                mut inq = 1
                            }
                            if c == ';' {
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
    if c == ' ' { mut r = 1 }
    if c == '\t' { mut r = 1 }
    if c == '\r' { mut r = 1 }
}

fn skip_blanks() (r: i64)
{
    let more: i64 = 0
    mut more = 1
    while more == 1 {
        if g_lp >= g_le {
            mut more = 0
        } else if is_blank(__byte_load(g_src, g_lp)) == 1 {
            mut g_lp = g_lp + 1
        } else {
            mut more = 0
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
            if c == ':' { mut more = 0 }
            if c == '=' { mut more = 0 }
            if more == 1 {
                mut g_lp = g_lp + 1
            }
        }
    }
    mut g_wl = g_lp - g_ws
    mut r = g_wl
}

// 1 when the last word equals the NUL-terminated string lit.
fn word_is(lit: string) (r: i64)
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
        if __byte_load(g_src, g_ws) == '-' {
            mut neg = 1
            mut i = 1
        }
    }
    mut g_num_ok = 1
    while i < g_wl {
        mut c = __byte_load(g_src, g_ws + i)
        if c < '0' { mut g_num_ok = 0 }
        if c > '9' { mut g_num_ok = 0 }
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
    } else if __byte_load(g_src, g_ws) != '@' {
        mut r = fail_word("expected @name")
        mut g_wl = 0
    } else {
        mut g_ws = g_ws + 1
        mut g_wl = g_wl - 1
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
    mut found = -1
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
    mut idx = -1
    if sym_find(kind, scope, ptr, len) >= 0 {
        mut r = fail_at("defined twice", ptr, len)
    } else if g_sym_count >= 262144 {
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
    mut r = idx
}

// === Instructions ===

// The opcode of the instruction named by the last word, or -1.  push_fn
// has no opcode of its own (it becomes CONST_I64) and is returned as 300;
// push_fn_name, another name of it, as 305.
// The memory instructions share the opcodes LOAD_PTR (70) and STORE_PTR
// (71), which carry the type as an operand; they are returned as 301 to
// 320, loads odd and stores even (see mem_type).
fn mnemonic_op() (r: i64)
{
    mut r = -1
    if word_is("push_local") == 1 { mut r = INS_PUSH_LOCAL }
    if word_is("pop_local") == 1 { mut r = INS_POP_LOCAL }
    if word_is("push_i64") == 1 { mut r = INS_PUSH_I64 }
    if word_is("push_global") == 1 { mut r = INS_PUSH_GLOBAL }
    if word_is("pop_global") == 1 { mut r = INS_POP_GLOBAL }
    if word_is("call") == 1 { mut r = INS_CALL }
    if r < 0 {
        if word_is("push_str") == 1 { mut r = INS_PUSH_STR }
        if word_is("push_null") == 1 { mut r = INS_PUSH_NULL }
        if word_is("push_fn") == 1 { mut r = INS_PUSH_FN }
        if word_is("push_fn_name") == 1 { mut r = INS_PUSH_FN_NAME }
        if word_is("pop") == 1 { mut r = INS_POP }
        if word_is("br") == 1 { mut r = INS_BR }
        if word_is("br_if") == 1 { mut r = INS_BR_IF }
        if word_is("br_ifz") == 1 { mut r = INS_BR_IFZ }
        if word_is("ret") == 1 { mut r = INS_RET }
        if word_is("call_builtin") == 1 { mut r = INS_CALL_BUILTIN }
        if word_is("call_ptr") == 1 { mut r = INS_CALL_PTR }
        if word_is("syscall") == 1 { mut r = INS_SYSCALL }
    }
    if r < 0 {
        if word_is("i64.add") == 1 { mut r = INS_I64_ADD }
        if word_is("i64.sub") == 1 { mut r = INS_I64_SUB }
        if word_is("i64.mul") == 1 { mut r = INS_I64_MUL }
        if word_is("i64.div") == 1 { mut r = INS_I64_DIV }
        if word_is("i64.rem") == 1 { mut r = INS_I64_REM }
        if word_is("i64.neg") == 1 { mut r = INS_I64_NEG }
        if word_is("i64.eq") == 1 { mut r = INS_I64_EQ }
        if word_is("i64.ne") == 1 { mut r = INS_I64_NE }
        if word_is("i64.lt") == 1 { mut r = INS_I64_LT }
        if word_is("i64.le") == 1 { mut r = INS_I64_LE }
        if word_is("i64.gt") == 1 { mut r = INS_I64_GT }
        if word_is("i64.ge") == 1 { mut r = INS_I64_GE }
        if word_is("i64.and") == 1 { mut r = INS_I64_AND }
        if word_is("i64.or") == 1 { mut r = INS_I64_OR }
        if word_is("i64.xor") == 1 { mut r = INS_I64_XOR }
        if word_is("i64.eqz") == 1 { mut r = INS_I64_EQZ }
        if word_is("i64.shl") == 1 { mut r = INS_I64_SHL }
        if word_is("i64.shr") == 1 { mut r = INS_I64_SHR }
        if word_is("i64.load") == 1 { mut r = INS_I64_LOAD }
        if word_is("i64.store") == 1 { mut r = INS_I64_STORE }
        if word_is("i64.load8_u") == 1 { mut r = INS_I64_LOAD8_U }
        if word_is("i64.store8") == 1 { mut r = INS_I64_STORE8 }
    }
    if r < 0 {
        if word_is("i64.load32_s") == 1 { mut r = INS_I64_LOAD32_S }
        if word_is("i64.store32") == 1 { mut r = INS_I64_STORE32 }
        if word_is("i64.load32_u") == 1 { mut r = INS_I64_LOAD32_U }
        if word_is("i64.load16_s") == 1 { mut r = INS_I64_LOAD16_S }
        if word_is("i64.store16") == 1 { mut r = INS_I64_STORE16 }
        if word_is("i64.load16_u") == 1 { mut r = INS_I64_LOAD16_U }
        if word_is("i64.load8_s") == 1 { mut r = INS_I64_LOAD8_S }
        if word_is("f32.load") == 1 { mut r = INS_F32_LOAD }
        if word_is("f32.store") == 1 { mut r = INS_F32_STORE }
        if word_is("bf16.load") == 1 { mut r = INS_BF16_LOAD }
        if word_is("bf16.store") == 1 { mut r = INS_BF16_STORE }
        if word_is("i64.lt_u") == 1 { mut r = INS_I64_LT_U }
        if word_is("i64.le_u") == 1 { mut r = INS_I64_LE_U }
        if word_is("i64.div_u") == 1 { mut r = INS_I64_DIV_U }
        if word_is("i64.rem_u") == 1 { mut r = INS_I64_REM_U }
        if word_is("i64.shr_u") == 1 { mut r = INS_I64_SHR_U }
        if word_is("ret2") == 1 { mut r = INS_RET2 }
        if word_is("push_ret2") == 1 { mut r = INS_PUSH_RET2 }
        if word_is("retn") == 1 { mut r = INS_RETN }
        if word_is("push_retn") == 1 { mut r = INS_PUSH_RETN }
    }
    if r < 0 {
        if word_is("yield") == 1 { mut r = INS_YIELD }
        if word_is("coro_ret") == 1 { mut r = INS_CORO_RET }
        if word_is("halt") == 1 { mut r = INS_HALT }
        if word_is("frame_new") == 1 { mut r = INS_FRAME_NEW }
    }
}

// The type number of the value in memory of memory instruction op (those
// of design document 15: 0 i64, 4 i32, 5 i16, 6 i8, 8 u32, 9 u16, 10 u8,
// and 11 f32 and 12 bf16, which this assembler adds), or -1 when op is
// not a memory instruction.  It is the type byte of LOAD_PTR and
// STORE_PTR in bytecode.
fn mem_type(op: i64) (r: i64)
{
    mut r = -1
    if op >= INS_I64_LOAD {
        if op <= INS_BF16_STORE {
            if op <= INS_I64_STORE { mut r = MT_I64 }
            if op == INS_I64_LOAD8_U { mut r = MT_U8 }
            if op == INS_I64_STORE8 { mut r = MT_U8 }
            if op == INS_I64_LOAD32_S { mut r = MT_I32 }
            if op == INS_I64_STORE32 { mut r = MT_I32 }
            if op == INS_I64_LOAD32_U { mut r = MT_U32 }
            if op == INS_I64_LOAD16_S { mut r = MT_I16 }
            if op == INS_I64_STORE16 { mut r = MT_I16 }
            if op == INS_I64_LOAD16_U { mut r = MT_U16 }
            if op == INS_I64_LOAD8_S { mut r = MT_I8 }
            if op >= INS_F32_LOAD { mut r = MT_F32 }
            if op >= INS_BF16_LOAD { mut r = MT_BF16 }
        }
    }
}

// The number of the builtin named by the last word, or -1.
fn builtin_id() (r: i64)
{
    mut r = -1
    if word_is("println_i64") == 1 { mut r = BI_PRINTLN_I64 }
    if word_is("print_i64") == 1 { mut r = BI_PRINT_I64 }
    if word_is("unknown") == 1 { mut r = BI_UNKNOWN }
    if word_is("println_str") == 1 { mut r = BI_PRINTLN_STR }
    if word_is("print_str") == 1 { mut r = BI_PRINT_STR }
    if word_is("fadd") == 1 { mut r = BI_FADD }
    if word_is("fsub") == 1 { mut r = BI_FSUB }
    if word_is("fmul") == 1 { mut r = BI_FMUL }
    if word_is("fdiv") == 1 { mut r = BI_FDIV }
    if word_is("f2i") == 1 { mut r = BI_F2I }
    if word_is("i2f") == 1 { mut r = BI_I2F }
    if word_is("fprint") == 1 { mut r = BI_FPRINT }
    if word_is("make_f64") == 1 { mut r = BI_MAKE_F64 }
    if word_is("coro_create") == 1 { mut r = BI_CORO_CREATE }
    if word_is("coro_resume") == 1 { mut r = BI_CORO_RESUME }
    if word_is("coro_done") == 1 { mut r = BI_CORO_DONE }
    if word_is("chan_create") == 1 { mut r = BI_CHAN_CREATE }
    if word_is("chan_send") == 1 { mut r = BI_CHAN_SEND }
    if word_is("chan_recv") == 1 { mut r = BI_CHAN_RECV }
    if word_is("sched_create") == 1 { mut r = BI_SCHED_CREATE }
    if word_is("sched_spawn") == 1 { mut r = BI_SCHED_SPAWN }
    if word_is("sched_run") == 1 { mut r = BI_SCHED_RUN }
    if word_is("chan_send_b") == 1 { mut r = BI_CHAN_SEND_B }
    if word_is("chan_recv_b") == 1 { mut r = BI_CHAN_RECV_B }
    if word_is("str_fmt_int") == 1 { mut r = BI_STR_FMT_INT }
    if word_is("str_cat") == 1 { mut r = BI_STR_CAT }
    if word_is("str_cmp") == 1 { mut r = BI_STR_CMP }
    if word_is("str_len") == 1 { mut r = BI_STR_LEN }
    if word_is("str_eq") == 1 { mut r = BI_STR_EQ }
    if word_is("str_at") == 1 { mut r = BI_STR_AT }
    if word_is("alloc") == 1 { mut r = BI_ALLOC }
    if word_is("os_alloc") == 1 { mut r = BI_OS_ALLOC }
    if word_is("coro_self") == 1 { mut r = BI_CORO_SELF }
    if word_is("coro_switch") == 1 { mut r = BI_CORO_SWITCH }
    if word_is("yield_to") == 1 { mut r = BI_YIELD_TO }
    if word_is("coro_port") == 1 { mut r = BI_CORO_PORT }
    if word_is("alloca") == 1 { mut r = BI_ALLOCA }
    if r < 0 { mut r = builtin_id_mem() }
}

// The builtins from 37 on: memory given back to the kernel, prefetch, the
// region and slab allocators, the heap, the arenas of region blocks and the
// floats of 4 and 2 bytes in memory.
fn builtin_id_mem() (r: i64)
{
    mut r = -1
    if word_is("release") == 1 { mut r = BI_RELEASE }
    if word_is("os_release") == 1 { mut r = BI_OS_RELEASE }
    if word_is("prefetch") == 1 { mut r = BI_PREFETCH }
    if word_is("region_create") == 1 { mut r = BI_REGION_CREATE }
    if word_is("region_alloc") == 1 { mut r = BI_REGION_ALLOC }
    if word_is("region_reset") == 1 { mut r = BI_REGION_RESET }
    if word_is("region_destroy") == 1 { mut r = BI_REGION_DESTROY }
    if word_is("slab_create") == 1 { mut r = BI_SLAB_CREATE }
    if word_is("slab_alloc") == 1 { mut r = BI_SLAB_ALLOC }
    if word_is("slab_free") == 1 { mut r = BI_SLAB_FREE }
    if word_is("slab_destroy") == 1 { mut r = BI_SLAB_DESTROY }
    if word_is("mem_load_f32") == 1 { mut r = BI_MEM_LOAD_F32 }
    if word_is("mem_store_f32") == 1 { mut r = BI_MEM_STORE_F32 }
    if word_is("mem_load_bf16") == 1 { mut r = BI_MEM_LOAD_BF16 }
    if r < 0 { mut r = builtin_id_os() }
}

// The builtins from 50 on: the system calls by name and the numbers of
// the target (see "The systems").
fn builtin_id_os() (r: i64)
{
    mut r = -1
    if word_is("os_read") == 1 { mut r = BI_OS_READ }
    if word_is("os_write") == 1 { mut r = BI_OS_WRITE }
    if word_is("os_open") == 1 { mut r = BI_OS_OPEN }
    if word_is("os_create") == 1 { mut r = BI_OS_CREATE }
    if word_is("os_close") == 1 { mut r = BI_OS_CLOSE }
    if word_is("os_unlink") == 1 { mut r = BI_OS_UNLINK }
    if word_is("os_exit") == 1 { mut r = BI_OS_EXIT }
    if word_is("os_mprotect") == 1 { mut r = BI_OS_MPROTECT }
    if word_is("os_seek") == 1 { mut r = BI_OS_SEEK }
    if word_is("socket_create") == 1 { mut r = BI_SOCKET_CREATE }
    if word_is("socket_bind") == 1 { mut r = BI_SOCKET_BIND }
    if word_is("socket_listen") == 1 { mut r = BI_SOCKET_LISTEN }
    if word_is("socket_accept") == 1 { mut r = BI_SOCKET_ACCEPT }
    if word_is("socket_connect") == 1 { mut r = BI_SOCKET_CONNECT }
    if word_is("socket_send") == 1 { mut r = BI_SOCKET_SEND }
    if word_is("socket_recv") == 1 { mut r = BI_SOCKET_RECV }
    if word_is("socket_setsockopt") == 1 { mut r = BI_SOCKET_SETSOCKOPT }
    if word_is("socket_getsockopt") == 1 { mut r = BI_SOCKET_GETSOCKOPT }
    if word_is("socket_inet") == 1 { mut r = BI_SOCKET_INET }
    if word_is("os_poll") == 1 { mut r = BI_OS_POLL }
    if word_is("os_set_nonblock") == 1 { mut r = BI_OS_SET_NONBLOCK }
    if word_is("target_os") == 1 { mut r = BI_TARGET_OS }
    if word_is("target_cpu") == 1 { mut r = BI_TARGET_CPU }
    if word_is("target_has") == 1 { mut r = BI_TARGET_HAS }
    if word_is("chan_len") == 1 { mut r = BI_CHAN_LEN }
    if word_is("os_map_file") == 1 { mut r = BI_OS_MAP_FILE }
    if word_is("clock_ns") == 1 { mut r = BI_CLOCK_NS }
    if word_is("socket_pair") == 1 { mut r = BI_SOCKET_PAIR }
    if word_is("socket_peername") == 1 { mut r = BI_SOCKET_PEERNAME }
    if word_is("socket_sendto") == 1 { mut r = BI_SOCKET_SENDTO }
    if word_is("socket_recvfrom") == 1 { mut r = BI_SOCKET_RECVFROM }
    if word_is("mem_grow") == 1 { mut r = BI_MEM_GROW }
    if r < 0 { mut r = builtin_id_par() }
}

// The builtins from 80 to 99: atomic memory, threads, the parallel loop
// (see "Threads and atomics") and the close of channels; thread_start
// and rt_data are for the runtime written in alang.  140: the number of
// workers of a scheduler.
fn builtin_id_par() (r: i64)
{
    mut r = -1
    if word_is("atomic_load") == 1 { mut r = BI_ATOMIC_LOAD }
    if word_is("atomic_store") == 1 { mut r = BI_ATOMIC_STORE }
    if word_is("atomic_add") == 1 { mut r = BI_ATOMIC_ADD }
    if word_is("atomic_cas") == 1 { mut r = BI_ATOMIC_CAS }
    if word_is("atomic_swap") == 1 { mut r = BI_ATOMIC_SWAP }
    if word_is("fence") == 1 { mut r = BI_FENCE }
    if word_is("thread_spawn") == 1 { mut r = BI_THREAD_SPAWN }
    if word_is("thread_wait") == 1 { mut r = BI_THREAD_WAIT }
    if word_is("thread_wake") == 1 { mut r = BI_THREAD_WAKE }
    if word_is("thread_yield") == 1 { mut r = BI_THREAD_YIELD }
    if word_is("cpu_count") == 1 { mut r = BI_CPU_COUNT }
    if word_is("par_for") == 1 { mut r = BI_PAR_FOR }
    if word_is("par_workers") == 1 { mut r = BI_PAR_WORKERS }
    if word_is("par_set_workers") == 1 { mut r = BI_PAR_SET_WORKERS }
    if word_is("chan_close") == 1 { mut r = BI_CHAN_CLOSE }
    if word_is("chan_free") == 1 { mut r = BI_CHAN_FREE }
    if word_is("os_time") == 1 { mut r = BI_OS_TIME }
    if word_is("os_entropy") == 1 { mut r = BI_OS_ENTROPY }
    if word_is("os_sync") == 1 { mut r = BI_OS_SYNC }
    if word_is("os_truncate") == 1 { mut r = BI_OS_TRUNCATE }
    if word_is("os_rusage") == 1 { mut r = BI_OS_RUSAGE }
    if word_is("time_ns") == 1 { mut r = BI_TIME_NS }
    if word_is("random") == 1 { mut r = BI_RANDOM }
    if word_is("mem_peak") == 1 { mut r = BI_MEM_PEAK }
    if word_is("os_fork") == 1 { mut r = BI_OS_FORK }
    if word_is("os_exec") == 1 { mut r = BI_OS_EXEC }
    if word_is("os_wait") == 1 { mut r = BI_OS_WAIT }
    if word_is("os_dup2") == 1 { mut r = BI_OS_DUP2 }
    if word_is("os_getpid") == 1 { mut r = BI_OS_GETPID }
    if word_is("os_proc_usage") == 1 { mut r = BI_OS_PROC_USAGE }
    if word_is("os_mkdir") == 1 { mut r = BI_OS_MKDIR }
    if word_is("os_rename") == 1 { mut r = BI_OS_RENAME }
    if word_is("os_rmdir") == 1 { mut r = BI_OS_RMDIR }
    if word_is("os_readdir") == 1 { mut r = BI_OS_READDIR }
    if word_is("os_create_new") == 1 { mut r = BI_OS_CREATE_NEW }
    if word_is("os_flock") == 1 { mut r = BI_OS_FLOCK }
    if word_is("os_getuid") == 1 { mut r = BI_OS_GETUID }
    if word_is("os_getgid") == 1 { mut r = BI_OS_GETGID }
    if word_is("os_setsid") == 1 { mut r = BI_OS_SETSID }
    if word_is("os_kill") == 1 { mut r = BI_OS_KILL }
    if word_is("os_chdir") == 1 { mut r = BI_OS_CHDIR }
    if word_is("os_getrlimit") == 1 { mut r = BI_OS_GETRLIMIT }
    if word_is("os_setitimer") == 1 { mut r = BI_OS_SETITIMER }
    if word_is("os_fcntl") == 1 { mut r = BI_OS_FCNTL }
    if word_is("os_ioctl") == 1 { mut r = BI_OS_IOCTL }
    if word_is("os_link") == 1 { mut r = BI_OS_LINK }
    if word_is("os_fstat") == 1 { mut r = BI_OS_FSTAT }
    if word_is("os_wait_try") == 1 { mut r = BI_OS_WAIT_TRY }
    if word_is("os_unmount") == 1 { mut r = BI_OS_UNMOUNT }
    if word_is("os_sigmask") == 1 { mut r = BI_OS_SIGMASK }
    if word_is("socket_shutdown") == 1 { mut r = BI_SOCKET_SHUTDOWN }
    if word_is("socket_sendmsg") == 1 { mut r = BI_SOCKET_SENDMSG }
    if word_is("socket_recvmsg") == 1 { mut r = BI_SOCKET_RECVMSG }
    if word_is("chan_can_recv") == 1 { mut r = BI_CHAN_CAN_RECV }
    if word_is("chan_wait_recv") == 1 { mut r = BI_CHAN_WAIT_RECV }
    if word_is("alloc_record") == 1 { mut r = BI_ALLOC_RECORD }
    if word_is("thread_start") == 1 { mut r = BI_THREAD_START }
    if word_is("rt_data") == 1 { mut r = BI_RT_DATA }
    if word_is("sched_set_workers") == 1 { mut r = BI_SCHED_SET_WORKERS }
    if r < 0 { mut r = builtin_id_vec() }
}

// The builtins from 100 on: the square root and the vector kernels (see
// "Vector kernels").
fn builtin_id_vec() (r: i64)
{
    mut r = -1
    if word_is("fsqrt") == 1 { mut r = BI_FSQRT }
    if word_is("vec_dot_f32") == 1 { mut r = BI_VEC_DOT_F32 }
    if word_is("vec_dot_bf16_f32") == 1 { mut r = BI_VEC_DOT_BF16_F32 }
    if word_is("vec_sum_f32") == 1 { mut r = BI_VEC_SUM_F32 }
    if word_is("vec_sumsq_f32") == 1 { mut r = BI_VEC_SUMSQ_F32 }
    if word_is("vec_max_f32") == 1 { mut r = BI_VEC_MAX_F32 }
    if word_is("vec_argmax_f32") == 1 { mut r = BI_VEC_ARGMAX_F32 }
    if word_is("vec_add_f32") == 1 { mut r = BI_VEC_ADD_F32 }
    if word_is("vec_sub_f32") == 1 { mut r = BI_VEC_SUB_F32 }
    if word_is("vec_mul_f32") == 1 { mut r = BI_VEC_MUL_F32 }
    if word_is("vec_scale_f32") == 1 { mut r = BI_VEC_SCALE_F32 }
    if word_is("vec_axpy_f32") == 1 { mut r = BI_VEC_AXPY_F32 }
    if word_is("vec_sqrt_f32") == 1 { mut r = BI_VEC_SQRT_F32 }
    if word_is("vec_bf16_to_f32") == 1 { mut r = BI_VEC_BF16_TO_F32 }
    if word_is("vec_fill_f32") == 1 { mut r = BI_VEC_FILL_F32 }
    if word_is("vec_matvec_bf16_f32") == 1 { mut r = BI_VEC_MATVEC_BF16_F32 }
    if word_is("vec_exp_f32") == 1 { mut r = BI_VEC_EXP_F32 }
    if word_is("vec_tanh_f32") == 1 { mut r = BI_VEC_TANH_F32 }
    if word_is("vec_gelu_tanh_f32") == 1 { mut r = BI_VEC_GELU_TANH_F32 }
    if word_is("vec_f32_to_q8") == 1 { mut r = BI_VEC_F32_TO_Q8 }
    if word_is("vec_bf16_to_q8") == 1 { mut r = BI_VEC_BF16_TO_Q8 }
    if word_is("vec_matvec_q8") == 1 { mut r = BI_VEC_MATVEC_Q8 }
    if word_is("vec_f32_to_q8k") == 1 { mut r = BI_VEC_F32_TO_Q8K }
    if word_is("vec_matvec_q4k") == 1 { mut r = BI_VEC_MATVEC_Q4K }
    if word_is("vec_matvec_q6k") == 1 { mut r = BI_VEC_MATVEC_Q6K }
    if word_is("vec_matvec_q4_0") == 1 { mut r = BI_VEC_MATVEC_Q4_0 }
    if word_is("f32_round") == 1 { mut r = BI_F32_ROUND }
    if word_is("bounds_fail") == 1 { mut r = BI_BOUNDS_FAIL }
    if word_is("io_wait") == 1 { mut r = BI_IO_WAIT }
    if word_is("io_wait_until") == 1 { mut r = BI_IO_WAIT_UNTIL }
    if word_is("hash_str") == 1 { mut r = BI_HASH_STR }
    if word_is("catch_set") == 1 { mut r = BI_CATCH_SET }
    if word_is("catch_jump") == 1 { mut r = BI_CATCH_JUMP }
    if word_is("select") == 1 { mut r = BI_SELECT }
    if word_is("select_try") == 1 { mut r = BI_SELECT_TRY }
    if word_is("popcount") == 1 { mut r = BI_POPCOUNT }
    if word_is("clz") == 1 { mut r = BI_CLZ }
    if word_is("ctz") == 1 { mut r = BI_CTZ }
    if word_is("u2f") == 1 { mut r = BI_U2F }
    if word_is("f2u") == 1 { mut r = BI_F2U }
    if word_is("print_num") == 1 { mut r = BI_PRINT_NUM }
    if word_is("str_fmt_u64") == 1 { mut r = BI_STR_FMT_U64 }
    if word_is("str_fmt_f64") == 1 { mut r = BI_STR_FMT_F64 }
    if word_is("str_fmt_f32") == 1 { mut r = BI_STR_FMT_F32 }
    if word_is("flt") == 1 { mut r = BI_FLT }
    if word_is("fle") == 1 { mut r = BI_FLE }
    if word_is("fgt") == 1 { mut r = BI_FGT }
    if word_is("fge") == 1 { mut r = BI_FGE }
    if word_is("feq") == 1 { mut r = BI_FEQ }
    if word_is("chan_take") == 1 { mut r = BI_CHAN_TAKE }
    if word_is("heap_alloc") == 1 { mut r = BI_HEAP_ALLOC }
    if word_is("heap_free") == 1 { mut r = BI_HEAP_FREE }
    if word_is("chan_send_n") == 1 { mut r = BI_CHAN_SEND_N }
    if word_is("chan_recv_n") == 1 { mut r = BI_CHAN_RECV_N }
    if word_is("arena_new") == 1 { mut r = BI_ARENA_NEW }
    if word_is("arena_take") == 1 { mut r = BI_ARENA_TAKE }
    if word_is("arena_free") == 1 { mut r = BI_ARENA_FREE }
    if word_is("arena_str") == 1 { mut r = BI_ARENA_STR }
}

// === Operands ===

// Append one byte to the code.  Phase 1 only counts, so that the offsets
// of labels and functions are known before anything is written.
fn code8(v: i64) (r: i64)
{
    if g_emit == 1 {
        __byte_store(g_code, g_code_pos, v & 255)
    }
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
    mut r = -1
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

// Append one byte to the string table (counted in phase 1, stored in
// phase 2).
fn str8(c: i64) (r: i64)
{
    if g_emit == 1 {
        __byte_store(g_strs, g_strs_pos, c)
    }
    mut g_strs_pos = g_strs_pos + 1
    mut r = 0
}

// One byte of a string in double quotes, read at g_lp with its escape
// undone: the byte, -1 at the closing quote, -2 at the end of the line
// (reported).
fn string_byte() (r: i64)
{
    let c: i64 = 0
    let hi: i64 = 0
    let lo: i64 = 0
    if g_lp >= g_le {
        mut r = fail("string without closing quote")
        mut r = -2
    } else {
        mut c = __byte_load(g_src, g_lp)
        mut g_lp = g_lp + 1
        if c == '"' {
            mut c = -1
        } else if c == '\\' {
            mut c = __byte_load(g_src, g_lp)
            mut g_lp = g_lp + 1
            if c == 'n' { mut c = '\n' } else if c == 't' { mut c = '\t' } else if c == 'r' { mut c = '\r' } else if c == 'x' {
                mut hi = hex_value(__byte_load(g_src, g_lp))
                mut lo = hex_value(__byte_load(g_src, g_lp + 1))
                mut g_lp = g_lp + 2
                if hi < 0 { mut lo = -1 }
                if lo < 0 {
                    mut r = fail("bad hexadecimal escape in string")
                    mut c = '?'
                } else {
                    mut c = hi * 16 + lo
                }
            }
        }
        mut r = c
    }
}

// Read a quoted string and append its bytes and a terminating zero to the
// string table.  Returns the offset of the string in the table.
fn scan_string() (r: i64)
{
    let start: i64 = 0
    let c: i64 = 0
    mut start = g_strs_pos
    if skip_char('"') == 0 {
        mut r = fail("expected a string in double quotes")
    } else {
        mut c = string_byte()
        while c >= 0 {
            mut r = str8(c)
            mut c = string_byte()
        }
        mut r = str8(0)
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
    mut r = -1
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

// The operand of a branch: a label of the current function.  Returns its
// code offset.  A label further down is not known in phase 1, where the
// value is not used.
fn label_operand() (r: i64)
{
    let idx: i64 = 0
    mut r = 0
    if scan_word() == 0 {
        mut r = fail("expected a label")
        mut r = 0
    } else if g_il_mode != 0 {
        // in a copy of a loop (see "Turns that wait for memory")
        mut r = il_target()
    } else {
        mut idx = sym_find(3, g_scope, g_ws, g_wl)
        if idx < 0 {
            if g_emit == 1 {
                mut r = fail_word("unknown label")
            }
            mut r = 0
        } else {
            mut r = __mem_load(g_sym_val + idx * 8)
        }
    }
}

// The number of the external function named by len bytes at ptr; the
// name is added on first use.  External functions are the ones an object
// file calls and does not define.
fn ext_index(ptr: i64, len: i64) (r: i64)
{
    let idx: i64 = 0
    mut idx = sym_find(4, 0, ptr, len)
    if idx < 0 {
        mut idx = sym_add(4, 0, ptr, len)
        if idx >= 0 {
            __mem_store(g_sym_val + idx * 8, g_ext_n)
            __mem_store(g_ext_sym + g_ext_n * 8, idx)
            mut g_ext_n = g_ext_n + 1
        }
    }
    mut r = 0
    if idx >= 0 {
        mut r = __mem_load(g_sym_val + idx * 8)
    }
}

// The operand "@NAME" of call and push_fn.  Returns the code offset of
// the function.  For a function this file does not define, g_ext is set
// to its external number when an object file is written, and to the
// number of its .extern line for a WebAssembly module; for bytecode that
// is an error.
fn function_operand() (r: i64)
{
    let idx: i64 = 0
    mut r = 0
    mut g_ext = -1
    mut g_cext = -1
    mut g_fn_idx = -1
    if scan_at_name() > 0 {
        // With the C library a function of an .extern line is one of C.
        // The lines are read in phase 0 then, so that both phases agree
        // (a call of C has another size).
        if g_libc == 1 {
            mut idx = sym_find(5, 0, g_ws, g_wl)
            if idx >= 0 {
                mut g_cext = __mem_load(g_sym_val + idx * 8)
            }
        }
        if g_cext < 0 {
            mut idx = sym_find(2, 0, g_ws, g_wl)
            if idx >= 0 {
                mut g_fn_idx = idx
                mut r = __mem_load(g_sym_val + idx * 8)
            } else if g_emit == 1 {
                if g_fmt == FMT_OBJECT {
                    mut g_ext = ext_index(g_ws, g_wl)
                } else if is_web() == 1 {
                    mut g_ext = host_operand()
                } else {
                    mut r = fail_word("unknown function")
                }
                mut r = 0
            }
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

// Read the operands of instruction op into g_a (a number, a slot, a code
// offset or a builtin number), g_b (an argument count) and g_ext.
fn read_operands(op: i64) (r: i64)
{
    let idx: i64 = 0
    mut g_a = 0
    mut g_b = 0
    mut g_ext = -1
    mut g_fn_idx = -1
    if op == INS_PUSH_I64 { mut g_a = scan_int() }
    if op == INS_PUSH_STR { mut g_a = scan_string() }
    if op == INS_PUSH_FN { mut g_a = function_operand() }
    if op == INS_PUSH_FN_NAME { mut g_a = function_operand() }
    if op == INS_CALL {
        mut g_a = function_operand()
        mut g_b = count_operand()
    }
    if op == INS_CALL_BUILTIN {
        mut r = scan_word()
        mut g_a = builtin_id()
        if g_a < 0 {
            // not a name: a number is accepted for builtins without one
            mut g_lp = g_ws
            mut g_a = scan_int()
        }
        mut g_b = count_operand()
    }
    if op == INS_CALL_PTR { mut g_b = count_operand() }
    if op >= INS_RETN {
        if op <= INS_PUSH_RETN {
            // retn N: N words, 3 to 8; push_retn K: the word K, 2 to 8
            mut g_a = scan_int()
            if g_a < 2 + (88 - op) || g_a > 8 {
                if op == INS_RETN {
                    mut r = fail("retn returns 3 to 8 words (ret2 two)")
                } else {
                    mut r = fail("push_retn takes the word 2 to 8 of the results")
                }
                mut g_a = 8
            }
        }
    }
    if op == INS_SYSCALL {
        // the number of arguments; the call number is below them
        mut g_b = count_operand()
        if g_b > 6 {
            mut r = fail("a system call takes at most 6 arguments")
            mut g_b = 6
        }
    }
    if mem_type(op) >= 0 {
        // an offset may follow; it is added to the address
        if at_end() == 0 {
            mut g_a = scan_int()
            if g_a > 2147483647 {
                mut r = fail("the offset must fit in 32 bits")
                mut g_a = 0
            }
            if g_a < -2147483648 {
                mut r = fail("the offset must fit in 32 bits")
                mut g_a = 0
            }
        }
    }
    if (op >= INS_PUSH_LOCAL && op <= INS_POP_LOCAL) || op == INS_FRAME_NEW {
        if scan_word() == 0 {
            mut r = fail("expected the name of a local")
        } else {
            mut g_a = local_find()
            if g_a < 0 {
                mut r = fail_word("unknown local")
                mut g_a = 0
            }
        }
    }
    if op >= INS_PUSH_GLOBAL {
        if op <= INS_POP_GLOBAL {
            if scan_at_name() > 0 {
                mut idx = sym_find(1, 0, g_ws, g_wl)
                if idx < 0 {
                    mut r = fail_word("unknown global")
                } else {
                    mut g_a = __mem_load(g_sym_val + idx * 8)
                }
            }
        }
    }
    if op >= INS_BR {
        if op <= INS_BR_IFZ { mut g_a = label_operand() }
    }
    if op == INS_I32X8_ROTL {
        mut g_a = scan_int()
        if g_a < 1 || g_a > 31 {
            mut r = fail("i32x8.rotl takes a number from 1 to 31")
            mut g_a = 1
        }
    }
    if vec_mem_op(op) == 1 {
        // an offset may follow, as for the memory instructions
        if at_end() == 0 {
            mut g_a = scan_int()
            if g_a > 2147483647 {
                mut r = fail("the offset must fit in 32 bits")
                mut g_a = 0
            }
            if g_a < -2147483648 {
                mut r = fail("the offset must fit in 32 bits")
                mut g_a = 0
            }
        }
    }
    mut r = 0
}

// === Bytecode ===

// Write one instruction as bytecode.
fn bc_ins(op: i64) (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if op == INS_PUSH_I64 {
        mut r = code8(1)
        mut r = code64(g_a)
        mut done = 1
    }
    if op == INS_PUSH_FN {
        mut r = code8(1)
        mut r = code64(g_a)
        mut done = 1
    }
    if op == INS_PUSH_STR {
        mut r = code8(3)
        mut r = code32(g_a)
        mut done = 1
    }
    if op == INS_CALL {
        mut r = code8(96)
        mut r = code32(g_a)
        mut r = code8(g_b)
        mut done = 1
    }
    if op == INS_CALL_BUILTIN {
        mut r = code8(97)
        mut r = code8(g_a)
        mut r = code8(g_b)
        mut done = 1
    }
    if op == INS_CALL_PTR {
        mut r = code8(98)
        mut r = code8(g_b)
        mut done = 1
    }
    if op == INS_SYSCALL {
        mut r = code8(99)
        mut r = code8(g_b)
        mut done = 1
    }
    if op >= INS_RETN {
        if op <= INS_PUSH_RETN {
            mut r = code8(op)
            mut r = code8(g_a)
            mut done = 1
        }
    }
    if mem_type(op) >= 0 {
        // LOAD_PTR or STORE_PTR, the type (see mem_type), the offset
        if (op & 1) == 1 {
            mut r = code8(70)
        } else {
            mut r = code8(71)
        }
        mut r = code8(mem_type(op))
        mut r = code32(g_a)
        mut done = 1
    }
    if op >= INS_PUSH_LOCAL {
        if op <= INS_POP_GLOBAL {
            mut r = code8(op)
            mut r = code16(g_a)
            mut done = 1
        }
    }
    if op >= INS_BR {
        if op <= INS_BR_IFZ {
            mut r = code8(op)
            mut r = code32(g_a)
            mut done = 1
        }
    }
    if done == 0 {
        mut r = code8(op)
    }
    mut r = 0
}

// The bytecode in front of the functions: one store for every global
// that starts with a value other than 0, then the branch to main.
fn bc_start() (r: i64)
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
    if idx < 0 {
        mut r = code32(0)
    } else {
        mut r = code32(__mem_load(g_sym_val + idx * 8))
    }
    mut r = 0
}
