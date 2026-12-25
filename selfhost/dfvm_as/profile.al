// DFVM assembler (selfhost/dfvm_as.al): programs that say where their time goes.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Profiles ===
//
// --profile (with --exec, for macOS and Linux) writes a program that
// notes, while it uses processor time, which instruction it is running,
// and prints at its end where the time went, by function and by line of
// the alang source:
//
//     profile: 5231 samples in 5.24 s of processor time
//       time by function
//         61.2%  pplus_lookup6_n
//         20.1%  pplus_lookup
//       time by line
//         12.3%  examples/trie/palmtrie.al:901 in pplus_lookup6_n
//
// It builds on what a program with a line table has for the report of a
// crash ("Lines and crashes" in lines.al): the table, and a setup at the
// entry point that installs handlers of signals.  The setup of a
// profiled program does three things more (prof_setup):
//
//   - it takes the buffer of the samples from the kernel (mmap): +0 how
//     many were taken, +8 how many the buffer holds (PF_SAMPLES), from
//     +16 the address of the instruction of each; the address of the
//     buffer goes into a word among the globals (g_pf_glob), where the
//     handler finds it;
//   - it installs the handler of SIGPROF (g_pf_handler), which adds the
//     address of the instruction that was running (out of the context
//     that the kernel gives the handler) to the buffer and returns: on
//     Linux to the code of the kernel that ends a handler, on macOS, where
//     the handler is called directly, by the system call sigreturn;
//   - it starts the timer of the processor time of the program
//     (setitimer, ITIMER_PROF) with a millisecond, which sends SIGPROF
//     to a thread that is running; the kernel counts that time by its
//     own clock, so the signals come every 1 to 10 milliseconds (macOS:
//     10).
//
// The report is rt.prof_report in dfvm_rt.al, which reads the buffer and
// the line table.  g_pf_stop, a routine that keeps the registers of a
// result, stops the timer and calls it; it is called where a program
// ends: behind main at the entry point, in front of the system call of
// the builtin os_exit, and from the handler of SIGINT and SIGTERM
// (g_pf_int), so that a program that is interrupted or told to end
// reports too.  A program that ends by a crash has the report of the
// crash only.
//
// The time is that of all threads together; a sample is in the function
// that was running, not in its callers.  Not for FreeBSD, the C library,
// --run and object files.

// The samples that the buffer holds (1048576 milliseconds are 17
// minutes of processor time; later ones are counted and not kept), and
// its bytes.
const PF_SAMPLES = 1048576
const PF_BYTES = 8388624

// The signal of the timer: SIGPROF, 27 on macOS and on Linux.
const PF_SIGNAL = 27

// The code offsets of the handler of the timer, of the handler of
// SIGINT and SIGTERM, and of the routine that stops and reports; places
// in them that branches go to.
let g_pf_handler: i64 = 0
let g_pf_int: i64 = 0
let g_pf_stop: i64 = 0
let g_pf_skip: i64 = 0
let g_pf_done: i64 = 0
let g_pf_out: i64 = 0

// The call of the routine that stops the timer and reports, where a
// profiled program ends.  It keeps x0 and x1 (rax, rdi and rsi).
fn prof_stop_call() (r: i64)
{
    if g_prof != 0 {
        if g_isa == ISA_AARCH64 {
            mut r = a64_branch(0x94000000, g_pf_stop)
        } else {
            mut r = code8(0xE8)
            mut r = x64_rel32(g_pf_stop)
        }
    }
    mut r = 0
}

// The handlers and the routine, behind the handler of crashes
// (code_end).
fn prof_code() (r: i64)
{
    if g_prof != 0 {
        mut r = lt_pseudo("rt.profile", 2)
        if g_isa == ISA_AARCH64 {
            mut r = a64_prof_code()
        } else {
            mut r = x64_prof_code()
        }
    }
    mut r = 0
}

// aarch64: x<reg> = the address of the word of the profile among the
// globals.  The address of the data goes through x19, as in every
// function (the files know that one instruction), and x8.
fn a64_prof_word(reg: i64) (r: i64)
{
    // adrp x19, data ; add x19, x19, #:lo12:data
    mut r = reloc(2, 0)
    mut r = a64(0x90000013)
    mut r = reloc(3, 0)
    mut r = a64(0x91000273)
    // mov x8, #offset ; add x<reg>, x19, x8
    mut r = a64_imm(8, g_pf_glob * 8)
    mut r = a64(0x8B080260 | reg)
}

// aarch64: sigaction(x0, the action at [sp, #32], 0)
fn a64_prof_action() (r: i64)
{
    mut r = a64(0x910083E1)         // add x1, sp, #32
    mut r = a64(0xD2800002)         // mov x2, #0
    if g_os == OS_LINUX {
        mut r = a64(0xD2800103)     // mov x3, #8: the size of the mask
    }
    mut r = a64_syscall(SYS_SIGACTION)
}

// aarch64: what the setup of a profiled program does more, in the frame
// of a64_crash_setup, whose 48 bytes at [sp, #32] are free here.  x19 is
// kept at [sp, #64].
fn a64_prof_setup() (r: i64)
{
    mut r = a64(0xF90023F3)         // str x19, [sp, #64]
    // mmap(0, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
    mut r = a64_imm(0, 0)
    mut r = a64_imm(1, PF_BYTES)
    mut r = a64_imm(2, 3)
    mut r = a64_imm(3, os_value(1))
    mut r = a64_imm(4, -1)
    mut r = a64_imm(5, 0)
    mut r = a64_syscall(SYS_MMAP)
    mut r = a64_sys_error()
    // tbnz x0, #63, skip
    mut r = a64(0xB7F80000 | ((((g_pf_skip - g_code_pos) >> 2) & 16383) << 5))
    mut r = a64_imm(9, PF_SAMPLES)
    mut r = a64(0xF9000409)         // str x9, [x0, #8]
    mut r = a64_prof_word(9)
    mut r = a64(0xF9000120)         // str x0, [x9]
    // the action of the timer's signal: the handler, which the kernel
    // calls on the stack of the handlers, and system calls that it
    // interrupts go on (SA_RESTART)
    mut r = a64_adr(9, g_pf_handler)
    mut r = a64(0xF90013E9)         // str x9, [sp, #32]
    if g_os == OS_MACOS {
        // the trampoline, the mask 0 (4 bytes), the flags SA_ONSTACK |
        // SA_RESTART | SA_SIGINFO (0x43)
        mut r = a64(0xF90017E9)     // str x9, [sp, #40]
        mut r = a64_imm(10, 67 << 32)
        mut r = a64(0xF9001BEA)     // str x10, [sp, #48]
    } else {
        // the flags SA_RESTART | SA_ONSTACK | SA_SIGINFO, no restorer,
        // the mask 0
        mut r = a64_imm(10, 0x18000004)
        mut r = a64(0xF90017EA)     // str x10, [sp, #40]
        mut r = a64(0xF9001BFF)     // str xzr, [sp, #48]
        mut r = a64(0xF9001FFF)     // str xzr, [sp, #56]
    }
    mut r = a64_imm(0, PF_SIGNAL)
    mut r = a64_prof_action()
    // SIGINT (2) and SIGTERM (15): the report, then the end
    mut r = a64_adr(9, g_pf_int)
    mut r = a64(0xF90013E9)         // str x9, [sp, #32]
    if g_os == OS_MACOS {
        mut r = a64(0xF90017E9)     // str x9, [sp, #40]
    }
    mut r = a64_imm(0, 2)
    mut r = a64_prof_action()
    mut r = a64_imm(0, 15)
    mut r = a64_prof_action()
    // the timer: its interval and its first time, 0 s and 1000
    // microseconds each
    mut r = a64(0xF90013FF)         // str xzr, [sp, #32]
    mut r = a64_imm(9, 1000)
    mut r = a64(0xF90017E9)         // str x9, [sp, #40]
    mut r = a64(0xF9001BFF)         // str xzr, [sp, #48]
    mut r = a64(0xF9001FE9)         // str x9, [sp, #56]
    mut r = a64_imm(0, 2)           // ITIMER_PROF
    mut r = a64(0x910083E1)         // add x1, sp, #32
    mut r = a64(0xD2800002)         // mov x2, #0
    mut r = a64_syscall(SYS_SETITIMER)
    mut g_pf_skip = g_code_pos
    mut r = a64(0xF94023F3)         // ldr x19, [sp, #64]
    mut r = 0
}

// aarch64: the handler of the timer, the handler of SIGINT and SIGTERM,
// and the routine that stops the timer and reports.
//
// The handler of the timer gets the context in x2 on Linux, where the
// saved registers start at the context + 168, and in x4 on macOS, where
// their address is at the context + 48; pc is at 272 of them (see
// a64_crash_handler).  On macOS x1 is the style of the information, and
// x5 a word that the kernel wants back with sigreturn.  The registers
// that the handler uses are those of the program again when it returns:
// the kernel puts them back from the context.
fn a64_prof_code() (r: i64)
{
    mut g_pf_handler = g_code_pos
    if g_os == OS_MACOS {
        mut r = a64(0xF9401889)     // ldr x9, [x4, #48]
    } else {
        mut r = a64(0x9102A049)     // add x9, x2, #168
    }
    mut r = a64(0xF940892A)         // ldr x10, [x9, #272]: pc
    mut r = a64_prof_word(12)
    mut r = a64(0xF940018C)         // ldr x12, [x12]: the buffer
    // cbz x12, done
    mut r = a64(0xB400000C | ((((g_pf_done - g_code_pos) >> 2) & 524287) << 5))
    // one more sample, whichever thread this is: x13 = the count before
    mut r = a64(0xC85F7D8D)         // ldxr x13, [x12]
    mut r = a64(0x910005AE)         // add x14, x13, #1
    mut r = a64(0xC80F7D8E)         // stxr w15, x14, [x12]
    mut r = a64(0x35FFFFAF)         // cbnz w15, the ldxr
    mut r = a64(0xF940058E)         // ldr x14, [x12, #8]
    mut r = a64(0xEB0E01BF)         // cmp x13, x14
    // b.hs done: the buffer is full
    mut r = a64(0x54000002 | ((((g_pf_done - g_code_pos) >> 2) & 524287) << 5))
    mut r = a64(0x8B0D0D8D)         // add x13, x12, x13, lsl #3
    mut r = a64(0xF90009AA)         // str x10, [x13, #16]
    mut g_pf_done = g_code_pos
    if g_os == OS_MACOS {
        // sigreturn(the context, the style 30 (UC_FLAVOR), the word)
        mut r = a64(0xAA0403E0)     // mov x0, x4
        mut r = a64(0xD28003C1)     // mov x1, #30
        mut r = a64(0xAA0503E2)     // mov x2, x5
        mut r = a64_syscall(SYS_SIGRETURN)
    }
    mut r = a64(0xD65F03C0)         // ret

    // SIGINT or SIGTERM: the report, and the program ends with 128 + the
    // signal, which is in x0 (macOS: in x2)
    mut g_pf_int = g_code_pos
    if g_os == OS_MACOS {
        mut r = a64(0xAA0203E0)     // mov x0, x2
    }
    mut r = a64(0x91020000)         // add x0, x0, #128
    mut r = a64_branch(0x94000000, g_pf_stop)
    mut r = a64_exit(1)

    // The routine: it keeps x0 and x1, and x19 and x20, which it uses.
    mut g_pf_stop = g_code_pos
    mut r = a64(0xA9BA7BFD)         // stp x29, x30, [sp, #-96]!
    mut r = a64(0x910003FD)         // mov x29, sp
    mut r = a64(0xA90107E0)         // stp x0, x1, [sp, #16]
    mut r = a64(0xA90453F3)         // stp x19, x20, [sp, #64]
    // setitimer(ITIMER_PROF, 32 zero bytes, 0): no more signals
    mut r = a64(0xA9027FFF)         // stp xzr, xzr, [sp, #32]
    mut r = a64(0xA9037FFF)         // stp xzr, xzr, [sp, #48]
    mut r = a64(0xD2800040)         // mov x0, #2
    mut r = a64(0x910083E1)         // add x1, sp, #32
    mut r = a64(0xD2800002)         // mov x2, #0
    mut r = a64_syscall(SYS_SETITIMER)
    // the buffer, once: the word among the globals is 0 from now on
    mut r = a64_prof_word(9)
    mut r = a64(0xF940012A)         // ldr x10, [x9]
    // cbz x10, out
    mut r = a64(0xB400000A | ((((g_pf_out - g_code_pos) >> 2) & 524287) << 5))
    mut r = a64(0xF900013F)         // str xzr, [x9]
    // rt.prof_report(the block at [sp, #32]: the buffer, the table, and
    // g_prof, which parts the report has)
    mut r = a64(0xF90013EA)         // str x10, [sp, #32]
    mut r = a64_adr(9, g_lt_off)
    mut r = a64(0xF90017E9)         // str x9, [sp, #40]
    mut r = a64_imm(9, g_prof)
    mut r = a64(0xF9001BE9)         // str x9, [sp, #48]
    mut r = a64(0x910083E0)         // add x0, sp, #32
    mut r = a64(0xD2800014)         // mov x20, #0: no coroutine runs
    mut r = a64_push()
    mut r = a64_branch(0x94000000, rtl_sym_off(251))
    mut r = a64(0x910043FF)         // add sp, sp, #16
    mut g_pf_out = g_code_pos
    mut r = a64(0xA94453F3)         // ldp x19, x20, [sp, #64]
    mut r = a64(0xA94107E0)         // ldp x0, x1, [sp, #16]
    mut r = a64(0xA8C67BFD)         // ldp x29, x30, [sp], #96
    mut r = a64(0xD65F03C0)         // ret
    mut r = 0
}

// x86-64 (Linux): sigaction(edi, the action at [rsp], 0, 8)
fn x64_prof_action() (r: i64)
{
    mut r = xb(3, 0x4889E6)         // mov rsi, rsp
    mut r = xb(2, 0x31D2)           // xor edx, edx
    mut r = xb(2, 0x41BA)           // mov r10d, 8: the size of the mask
    mut r = code32(8)
    mut r = x64_syscall(SYS_SIGACTION)
}

// x86-64: what the setup of a profiled program does more, in the frame
// of x64_crash_setup, whose 48 bytes at [rsp] are free here.
fn x64_prof_setup() (r: i64)
{
    // mmap(0, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)
    mut r = xb(2, 0x31FF)           // xor edi, edi
    mut r = code8(0xBE)             // mov esi, bytes
    mut r = code32(PF_BYTES)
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
    mut r = x64_rel32(g_pf_skip)
    mut r = xb(4, 0x48C74008)       // mov qword [rax + 8], samples
    mut r = code32(PF_SAMPLES)
    mut r = xb(3, 0x488D0D)         // lea rcx, [rip + data]
    mut r = reloc(2, 0)
    mut r = code32(0)
    mut r = xb(3, 0x488981)         // mov [rcx + the word], rax
    mut r = code32(g_pf_glob * 8)
    // the action of the timer's signal: the handler, the flags
    // SA_RESTART | SA_ONSTACK | SA_RESTORER | SA_SIGINFO, the restorer,
    // the mask 0
    mut r = xb(3, 0x488D05)         // lea rax, [rip + handler]
    mut r = x64_rel32(g_pf_handler)
    mut r = xb(4, 0x48890424)       // mov [rsp], rax
    mut r = xb(5, 0x48C7442408)     // mov qword [rsp + 8], flags
    mut r = code32(0x1C000004)
    mut r = xb(3, 0x488D05)         // lea rax, [rip + restorer]
    mut r = x64_rel32(g_cr_restorer)
    mut r = xb(5, 0x4889442410)     // mov [rsp + 16], rax
    mut r = xb(5, 0x48C7442418)     // mov qword [rsp + 24], 0
    mut r = code32(0)
    mut r = code8(0xBF)             // mov edi, SIGPROF
    mut r = code32(PF_SIGNAL)
    mut r = x64_prof_action()
    // SIGINT (2) and SIGTERM (15): the report, then the end
    mut r = xb(3, 0x488D05)         // lea rax, [rip + the handler of both]
    mut r = x64_rel32(g_pf_int)
    mut r = xb(4, 0x48890424)       // mov [rsp], rax
    mut r = code8(0xBF)             // mov edi, 2
    mut r = code32(2)
    mut r = x64_prof_action()
    mut r = code8(0xBF)             // mov edi, 15
    mut r = code32(15)
    mut r = x64_prof_action()
    // the timer: its interval and its first time, 0 s and 1000
    // microseconds each
    mut r = xb(4, 0x48C70424)       // mov qword [rsp], 0
    mut r = code32(0)
    mut r = xb(5, 0x48C7442408)     // mov qword [rsp + 8], 1000
    mut r = code32(1000)
    mut r = xb(5, 0x48C7442410)     // mov qword [rsp + 16], 0
    mut r = code32(0)
    mut r = xb(5, 0x48C7442418)     // mov qword [rsp + 24], 1000
    mut r = code32(1000)
    mut r = code8(0xBF)             // mov edi, 2: ITIMER_PROF
    mut r = code32(2)
    mut r = xb(3, 0x4889E6)         // mov rsi, rsp
    mut r = xb(2, 0x31D2)           // xor edx, edx
    mut r = x64_syscall(SYS_SETITIMER)
    mut g_pf_skip = g_code_pos
    mut r = 0
}

// x86-64 (Linux): the handlers and the routine (see a64_prof_code).  The
// handler of the timer gets the context in rdx, with rip at 168, and
// returns to the restorer of the action.
fn x64_prof_code() (r: i64)
{
    mut g_pf_handler = g_code_pos
    mut r = xb(3, 0x488B82)         // mov rax, [rdx + 168]: rip
    mut r = code32(168)
    mut r = xb(3, 0x4C8D0D)         // lea r9, [rip + data]
    mut r = reloc(2, 0)
    mut r = code32(0)
    mut r = xb(3, 0x4D8B89)         // mov r9, [r9 + the word]: the buffer
    mut r = code32(g_pf_glob * 8)
    mut r = xb(3, 0x4D85C9)         // test r9, r9
    mut r = xb(2, 0x7416)           // jz done
    // one more sample, whichever thread this is: r10 = the count before
    mut r = xb(2, 0x41BA)           // mov r10d, 1
    mut r = code32(1)
    mut r = xb(5, 0xF04D0FC111)     // lock xadd [r9], r10
    mut r = xb(4, 0x4D3B5108)       // cmp r10, [r9 + 8]
    mut r = xb(2, 0x7305)           // jae done: the buffer is full
    mut r = xb(5, 0x4B8944D110)     // mov [r9 + r10 * 8 + 16], rax
    mut r = code8(0xC3)             // done: ret

    // SIGINT or SIGTERM (in edi): the report, and the program ends with
    // 128 + the signal
    mut g_pf_int = g_code_pos
    mut r = xb(2, 0x89F8)           // mov eax, edi
    mut r = code8(0x05)             // add eax, 128
    mut r = code32(128)
    mut r = code8(0xE8)             // call the routine (it keeps rax)
    mut r = x64_rel32(g_pf_stop)
    mut r = xb(2, 0x89C7)           // mov edi, eax
    mut r = x64_syscall(SYS_EXIT)

    // The routine: it keeps rax, rdi and rsi, and r12 around the report.
    mut g_pf_stop = g_code_pos
    mut r = xb(4, 0x554889E5)       // push rbp ; mov rbp, rsp
    mut r = xb(3, 0x505756)         // push rax ; push rdi ; push rsi
    mut r = xb(2, 0x4154)           // push r12
    mut r = xb(4, 0x4883EC30)       // sub rsp, 48
    // setitimer(ITIMER_PROF, 32 zero bytes, 0): no more signals
    mut r = xb(4, 0x48C70424)       // mov qword [rsp], 0
    mut r = code32(0)
    mut r = xb(5, 0x48C7442408)     // mov qword [rsp + 8], 0
    mut r = code32(0)
    mut r = xb(5, 0x48C7442410)     // mov qword [rsp + 16], 0
    mut r = code32(0)
    mut r = xb(5, 0x48C7442418)     // mov qword [rsp + 24], 0
    mut r = code32(0)
    mut r = code8(0xBF)             // mov edi, 2
    mut r = code32(2)
    mut r = xb(3, 0x4889E6)         // mov rsi, rsp
    mut r = xb(2, 0x31D2)           // xor edx, edx
    mut r = x64_syscall(SYS_SETITIMER)
    // the buffer, once: the word among the globals is 0 from now on
    mut r = xb(3, 0x488D0D)         // lea rcx, [rip + data]
    mut r = reloc(2, 0)
    mut r = code32(0)
    mut r = xb(3, 0x488B81)         // mov rax, [rcx + the word]
    mut r = code32(g_pf_glob * 8)
    mut r = xb(3, 0x4885C0)         // test rax, rax
    mut r = xb(2, 0x0F84)           // jz out
    mut r = x64_rel32(g_pf_out)
    mut r = xb(3, 0x48C781)         // mov qword [rcx + the word], 0
    mut r = code32(g_pf_glob * 8)
    mut r = code32(0)
    // rt.prof_report(the block at [rsp]: the buffer, the table, and
    // g_prof, which parts the report has)
    mut r = xb(4, 0x48890424)       // mov [rsp], rax
    mut r = xb(3, 0x488D05)         // lea rax, [rip + table]
    mut r = x64_rel32(g_lt_off)
    mut r = xb(5, 0x4889442408)     // mov [rsp + 8], rax
    mut r = xb(5, 0x48C7442410)     // mov qword [rsp + 16], g_prof
    mut r = code32(g_prof)
    mut r = xb(3, 0x4889E0)         // mov rax, rsp
    mut r = xb(3, 0x4531E4)         // xor r12d, r12d: no coroutine runs
    mut r = code8(0x50)             // push rax
    mut r = code8(0xE8)             // call rt.prof_report
    mut r = x64_rel32(rtl_sym_off(251))
    mut r = code8(0x59)             // pop rcx
    mut g_pf_out = g_code_pos
    mut r = xb(4, 0x4883C430)       // add rsp, 48
    mut r = xb(2, 0x415C)           // pop r12
    mut r = xb(4, 0x5E5F585D)       // pop rsi ; pop rdi ; pop rax ; pop rbp
    mut r = code8(0xC3)             // ret
    mut r = 0
}
