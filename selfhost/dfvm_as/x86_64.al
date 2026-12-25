// DFVM assembler (selfhost/dfvm_as.al): machine code for x86-64.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Machine code: x86-64 ===
//
// rax and rcx hold operands, rbx points at the data, rbp is the frame
// pointer.  Every value on the DFVM stack takes 8 bytes of the machine
// stack.  Slot n is at rbp - 16 - 8 * n (the caller's rbx is at rbp - 8).
// r13 to r15 are never written here: a register function has its locals
// there.

// Write n bytes given as one hexadecimal number, first byte first:
// xb(3, 0x4889E5) writes 48 89 E5.
fn xb(n: i64, v: i64) (r: i64)
{
    let i: i64 = 0
    mut i = n
    while i > 0 {
        mut i = i - 1
        mut r = code8((v >> (i * 8)) & 255)
    }
    mut r = 0
}

// The 32-bit distance from the end of the 4 bytes written here to the
// code offset target.
fn x64_rel32(target: i64) (r: i64)
{
    mut r = code32(target - (g_code_pos + 4))
}

// An instruction with a slot as its memory operand.  short_op is the
// two-byte form that takes an 8-bit displacement, long_op the one that
// takes 32 bits (for example FF 75 and FF B5 for push).
fn x64_slot(slot: i64, short_op: i64, long_op: i64) (r: i64)
{
    let disp: i64 = 0
    mut disp = 0 - (16 + slot * 8)
    if disp >= -128 {
        mut r = xb(2, short_op)
        mut r = code8(disp)
    } else {
        mut r = xb(2, long_op)
        mut r = code32(disp)
    }
    mut r = 0
}

// The comparisons: pop rcx ; pop rax ; cmp rax, rcx ; setCC al ;
// movzx eax, al ; push rax
fn x64_compare(setcc: i64) (r: i64)
{
    mut r = xb(2, 0x5958)
    mut r = xb(3, 0x4839C8)
    mut r = code8(0x0F)
    mut r = code8(setcc)
    mut r = code8(0xC0)
    mut r = xb(3, 0x0FB6C0)
    mut r = code8(0x50)
    mut r = 0
}

// The system call "call" (a number of os_nr) with its arguments already
// in rdi, rsi, rdx, r10, r8 and r9: mov eax, number ; syscall
fn x64_syscall(call: i64) (r: i64)
{
    mut r = code8(0xB8)
    mut r = code32(os_nr(call))
    mut r = xb(2, 0x0F05)
    mut r = 0
}

// Behind a system call whose result is used: where the kernel reports a
// failure with the carry flag (os_carry), the positive error number in
// rax becomes negative.  jnc over ; neg rax ; over:
fn x64_sys_error() (r: i64)
{
    if os_carry() == 1 {
        mut r = xb(5, 0x730348F7D8)
    }
    mut r = 0
}

fn x64_exit0() (r: i64)
{
    // xor edi, edi ; exit
    mut r = xb(2, 0x31FF)
    mut r = x64_syscall(SYS_EXIT)
    mut r = 0
}

// The float builtins that are machine code (see a64_float_builtin).
fn x64_float_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            // pop rcx ; pop rax ; movq xmm0, rax ; movq xmm1, rcx
            mut r = xb(2, 0x5958)
            mut r = xb(5, 0x66480F6EC0)
            mut r = xb(5, 0x66480F6EC9)
            if g_a == BI_FEQ {
                // cmpeqsd xmm0, xmm1 ; movq rax, xmm0 ; and eax, 1
                mut r = xb(5, 0xF20FC2C100)
                mut r = xb(5, 0x66480F7EC0)
                mut r = xb(3, 0x83E001)
            } else {
                // a < b as b > a: ucomisd sets the carry for a NaN, so
                // only above and above or equal are false then
                if g_a <= BI_FLE {
                    mut r = xb(4, 0x660F2EC8)       // ucomisd xmm1, xmm0
                } else {
                    mut r = xb(4, 0x660F2EC1)       // ucomisd xmm0, xmm1
                }
                // seta al or setae al ; movzx eax, al
                if g_a == BI_FLT { mut r = xb(3, 0x0F97C0) }
                if g_a == BI_FLE { mut r = xb(3, 0x0F93C0) }
                if g_a == BI_FGT { mut r = xb(3, 0x0F97C0) }
                if g_a == BI_FGE { mut r = xb(3, 0x0F93C0) }
                mut r = xb(3, 0x0FB6C0)
            }
            mut r = code8(0x50)
            mut done = 1
        }
    }
    if g_a >= BI_FADD {
        if g_a <= BI_FDIV {
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            // pop rcx ; pop rax ; movq xmm0, rax ; movq xmm1, rcx
            mut r = xb(2, 0x5958)
            mut r = xb(5, 0x66480F6EC0)
            mut r = xb(5, 0x66480F6EC9)
            // addsd, subsd, mulsd or divsd xmm0, xmm1
            if g_a == BI_FADD { mut r = xb(4, 0xF20F58C1) }
            if g_a == BI_FSUB { mut r = xb(4, 0xF20F5CC1) }
            if g_a == BI_FMUL { mut r = xb(4, 0xF20F59C1) }
            if g_a == BI_FDIV { mut r = xb(4, 0xF20F5EC1) }
            // movq rax, xmm0 ; push rax
            mut r = xb(5, 0x66480F7EC0)
            mut r = code8(0x50)
            mut done = 1
        }
    }
    if g_a == BI_F2I {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // pop rax ; movq xmm0, rax ; cvttsd2si rax, xmm0
        mut r = code8(0x58)
        mut r = xb(5, 0x66480F6EC0)
        mut r = xb(5, 0xF2480F2CC0)
        // -2^63 is also what cvttsd2si gives for a float out of range and
        // for NaN.  The other processors give the nearest number and 0,
        // so this does too:
        // cmp rax, 1 ; jno done ; xorps xmm1, xmm1 ; ucomisd xmm0, xmm1 ;
        // jp nan ; jbe done ; dec rax ; jmp done ; nan: xor eax, eax ;
        // done: push rax
        mut r = xb(6, 0x4883F8017112)
        mut r = xb(7, 0x0F57C9660F2EC1)
        mut r = xb(4, 0x7A077607)
        mut r = xb(5, 0x48FFC8EB02)
        mut r = xb(2, 0x31C0)
        mut r = code8(0x50)
        mut done = 1
    }
    if g_a == BI_I2F {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // pop rax ; cvtsi2sd xmm0, rax ; movq rax, xmm0 ; push rax
        mut r = code8(0x58)
        mut r = xb(5, 0xF2480F2AC0)
        mut r = xb(5, 0x66480F7EC0)
        mut r = code8(0x50)
        mut done = 1
    }
    if g_a == BI_F32_ROUND {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // f32_round: mov rax, [rsp] ; movq xmm0, rax ; cvtsd2ss xmm0, xmm0 ;
        // cvtss2sd xmm0, xmm0 ; movq rax, xmm0 ; mov [rsp], rax
        mut r = xb(4, 0x488B0424)
        mut r = xb(5, 0x66480F6EC0)
        mut r = xb(4, 0xF20F5AC0)
        mut r = xb(4, 0xF30F5AC0)
        mut r = xb(5, 0x66480F7EC0)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    mut r = done
}

// The memory builtins that are machine code (see a64_mem_builtin).
fn x64_mem_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a == BI_OS_RELEASE {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // mov rsi, [rsp] ; mov rdi, [rsp + 8] ; munmap ; add rsp, 8 ;
        // mov [rsp], rax
        mut r = xb(4, 0x488B3424)
        mut r = xb(5, 0x488B7C2408)
        mut r = x64_syscall(SYS_MUNMAP)
        mut r = x64_sys_error()
        mut r = xb(4, 0x4883C408)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_PREFETCH {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; prefetcht0 [rax] ; mov qword [rsp], 0
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x0F1808)
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
        mut done = 1
    }
    if g_a >= BI_POPCOUNT && g_a <= BI_CTZ {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; the count ; mov [rsp], rax
        mut r = xb(4, 0x488B0424)
        if g_a == BI_POPCOUNT {
            // popcnt rax, rax
            mut r = xb(5, 0xF3480FB8C0)
        } else if g_a == BI_CLZ {
            // bsr rcx, rax ; mov eax, 127 ; cmovnz rax, rcx ; xor rax, 63
            // (bsr of 0 leaves rcx as it was and sets the zero flag)
            mut r = xb(4, 0x480FBDC8)
            mut r = xb(5, 0xB87F000000)
            mut r = xb(4, 0x480F45C1)
            mut r = xb(4, 0x4883F03F)
        } else {
            // bsf rcx, rax ; mov eax, 64 ; cmovnz rax, rcx
            mut r = xb(4, 0x480FBCC8)
            mut r = xb(5, 0xB840000000)
            mut r = xb(4, 0x480F45C1)
        }
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_MEM_LOAD_F32 {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; cvtss2sd xmm0, dword [rax] ; movq rax, xmm0 ;
        // mov [rsp], rax
        mut r = xb(4, 0x488B0424)
        mut r = xb(4, 0xF30F5A00)
        mut r = xb(5, 0x66480F7EC0)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_MEM_STORE_F32 {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // mov rsi, [rsp] ; mov rdi, [rsp + 8] ; movq xmm0, rsi ;
        // cvtsd2ss xmm0, xmm0 ; movss [rdi], xmm0 ; add rsp, 8 ;
        // mov qword [rsp], 0
        mut r = xb(4, 0x488B3424)
        mut r = xb(5, 0x488B7C2408)
        mut r = xb(5, 0x66480F6EC6)
        mut r = xb(4, 0xF20F5AC0)
        mut r = xb(4, 0xF30F1107)
        mut r = xb(4, 0x4883C408)
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
        mut done = 1
    }
    if g_a == BI_MEM_LOAD_BF16 {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; movzx eax, word [rax] ; shl eax, 16 ;
        // movd xmm0, eax ; cvtss2sd xmm0, xmm0 ; movq rax, xmm0 ;
        // mov [rsp], rax
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x0FB700)
        mut r = xb(3, 0xC1E010)
        mut r = xb(4, 0x660F6EC0)
        mut r = xb(4, 0xF30F5AC0)
        mut r = xb(5, 0x66480F7EC0)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    mut r = done
}

// The builtins 50 to 72: the system calls by name and the numbers of the
// target (see a64_os_builtin).
fn x64_os_builtin() (r: i64)
{
    let done: i64 = 0
    let i: i64 = 0
    let src: i64 = 0
    mut done = 0
    if g_a == BI_OS_POLL {
        // os_poll(descriptors, count, milliseconds)
        mut r = oc_plain(SYS_POLL, 3)
        mut done = 2
    } else if os_call(g_a) == 1 {
        mut done = 2
    }
    if done == 2 {
        if g_b != g_oc_args {
            mut r = fail_count(g_oc_args)
        }
        // a profiled program reports before it ends
        if g_a == BI_OS_EXIT { mut r = prof_stop_call() }
        mut i = 0
        while i < g_oc_n {
            mut src = __mem_load(g_oc_src + i * 8)
            if src >= 0 {
                // mov <register i>, [rsp + 8 * (arguments - 1 - src)]
                if i == 0 { mut r = xb(4, 0x488BBC24) }
                if i == 1 { mut r = xb(4, 0x488BB424) }
                if i == 2 { mut r = xb(4, 0x488B9424) }
                if i == 3 { mut r = xb(4, 0x4C8B9424) }
                if i == 4 { mut r = xb(4, 0x4C8B8424) }
                if i == 5 { mut r = xb(4, 0x4C8B8C24) }
                mut r = code32(8 * (g_oc_args - 1 - src))
            } else {
                // mov <register i>, number (32 bits with the sign)
                if i == 0 { mut r = xb(3, 0x48C7C7) }
                if i == 1 { mut r = xb(3, 0x48C7C6) }
                if i == 2 { mut r = xb(3, 0x48C7C2) }
                if i == 3 { mut r = xb(3, 0x49C7C2) }
                if i == 4 { mut r = xb(3, 0x49C7C0) }
                if i == 5 { mut r = xb(3, 0x49C7C1) }
                mut r = code32(__mem_load(g_oc_val + i * 8))
            }
            mut i = i + 1
        }
        mut r = x64_syscall(g_oc_call)
        mut r = x64_sys_error()
        if g_oc_args > 1 {
            // add rsp, 8 * (arguments - 1)
            mut r = xb(3, 0x4881C4)
            mut r = code32(8 * (g_oc_args - 1))
        }
        if g_oc_args == 0 {
            // push rax (no argument to replace)
            mut r = code8(0x50)
        } else {
            // mov [rsp], rax
            mut r = xb(4, 0x48890424)
        }
        mut done = 1
    }
    if g_a == BI_OS_SET_NONBLOCK {
        // os_set_nonblock(fd): fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) |
        // O_NONBLOCK)
        if g_b != 1 {
            mut r = fail_count(1)
        }
        // mov rdi, [rsp] ; mov esi, 3 ; xor edx, edx ; fcntl
        mut r = xb(4, 0x488B3C24)
        mut r = xb(5, 0xBE03000000)
        mut r = xb(2, 0x31D2)
        mut r = x64_syscall(SYS_FCNTL)
        mut r = x64_sys_error()
        // mov rdx, rax ; or rdx, O_NONBLOCK ; mov rdi, [rsp] ; mov esi, 4 ;
        // fcntl ; mov [rsp], rax
        mut r = xb(3, 0x4889C2)
        mut r = xb(3, 0x4881CA)
        mut r = code32(os_value(3))
        mut r = xb(4, 0x488B3C24)
        mut r = xb(5, 0xBE04000000)
        mut r = x64_syscall(SYS_FCNTL)
        mut r = x64_sys_error()
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_CLOCK_NS {
        // clock_ns(): clock_gettime(CLOCK_MONOTONIC, two words on the
        // stack), seconds * 1000000000 + nanoseconds.  The clock is 1 on
        // Linux and 4 on FreeBSD.  sub rsp, 16 ; mov edi, clock ;
        // mov rsi, rsp ; clock_gettime ; imul rax, [rsp], 1000000000 ;
        // add rax, [rsp + 8] ; add rsp, 16 ; push rax
        if g_b != 0 {
            mut r = fail_count(0)
        }
        mut r = xb(4, 0x4883EC10)
        mut r = code8(0xBF)
        mut r = code32(os_pick(1, 1, 1, 4))
        mut r = xb(3, 0x4889E6)
        mut r = x64_syscall(SYS_CLOCK_GETTIME)
        mut r = xb(4, 0x48690424)
        mut r = code32(1000000000)
        mut r = xb(5, 0x4803442408)
        mut r = xb(4, 0x4883C410)
        mut r = code8(0x50)
        mut done = 1
    }
    if os_number(g_a) == 1 {
        if g_b != 0 {
            mut r = fail_count(0)
        }
        // push number
        mut r = code8(0x68)
        mut r = code32(__mem_load(g_oc_val))
        mut done = 1
    }
    mut r = done
}

// The builtins 80 to 99 that are machine code (see a64_par_builtin).
fn x64_par_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a == BI_ATOMIC_LOAD {
        // atomic_load(address): mov rax, [rsp] ; mov rax, [rax] ;
        // mov [rsp], rax
        if g_b != 1 { mut r = fail_count(1) }
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x488B00)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_ATOMIC_STORE {
        // atomic_store(address, value): pop rcx ; mov rax, [rsp] ;
        // xchg [rax], rcx ; mov qword [rsp], 0
        if g_b != 2 { mut r = fail_count(2) }
        mut r = code8(0x59)
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x488708)
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
        mut done = 1
    }
    if g_a == BI_ATOMIC_ADD {
        // atomic_add(address, value): pop rcx ; mov rax, [rsp] ;
        // lock xadd [rax], rcx ; mov [rsp], rcx
        if g_b != 2 { mut r = fail_count(2) }
        mut r = code8(0x59)
        mut r = xb(4, 0x488B0424)
        mut r = xb(5, 0xF0480FC108)
        mut r = xb(4, 0x48890C24)
        mut done = 1
    }
    if g_a == BI_ATOMIC_CAS {
        // atomic_cas(address, expected, new): pop rcx ; pop rax ;
        // mov rdx, [rsp] ; lock cmpxchg [rdx], rcx ; mov [rsp], rax
        if g_b != 3 { mut r = fail_count(3) }
        mut r = xb(2, 0x5958)
        mut r = xb(4, 0x488B1424)
        mut r = xb(5, 0xF0480FB10A)
        mut r = xb(4, 0x48890424)
        mut done = 1
    }
    if g_a == BI_ATOMIC_SWAP {
        // atomic_swap(address, value): pop rcx ; mov rax, [rsp] ;
        // xchg [rax], rcx ; mov [rsp], rcx
        if g_b != 2 { mut r = fail_count(2) }
        mut r = code8(0x59)
        mut r = xb(4, 0x488B0424)
        mut r = xb(3, 0x488708)
        mut r = xb(4, 0x48890C24)
        mut done = 1
    }
    if g_a == BI_FENCE {
        // fence(): mfence ; push 0
        if g_b != 0 { mut r = fail_count(0) }
        mut r = xb(3, 0x0FAEF0)
        mut r = xb(2, 0x6A00)
        mut done = 1
    }
    if g_a == BI_CPU_COUNT {
        if g_b != 0 { mut r = fail_count(0) }
        if g_os == OS_LINUX {
            // cpu_count() on Linux (see a64_par_builtin)
            mut r = xb(7, 0x4881EC80000000)     // sub rsp, 128
            mut r = xb(3, 0x4889E7)             // mov rdi, rsp
            mut r = xb(5, 0xB910000000)         // mov ecx, 16
            mut r = xb(2, 0x31C0)               // xor eax, eax
            mut r = xb(3, 0xF348AB)             // rep stosq
            mut r = xb(2, 0x31FF)               // xor edi, edi
            mut r = xb(5, 0xBE80000000)         // mov esi, 128
            mut r = xb(3, 0x4889E2)             // mov rdx, rsp
            mut r = x64_syscall(SYS_CPU_COUNT)
            mut r = xb(2, 0x31C9)               // xor ecx, ecx
            mut r = xb(3, 0x4889E6)             // mov rsi, rsp
            mut r = xb(5, 0xBA10000000)         // mov edx, 16
            mut r = xb(3, 0x488B06)             // word: mov rax, [rsi]
            mut r = xb(3, 0x4885C0)             // bit: test rax, rax
            mut r = xb(2, 0x740C)               // jz next
            mut r = xb(4, 0x488D78FF)           // lea rdi, [rax - 1]
            mut r = xb(3, 0x4821F8)             // and rax, rdi
            mut r = xb(3, 0x48FFC1)             // inc rcx
            mut r = xb(2, 0xEBEF)               // jmp bit
            mut r = xb(4, 0x4883C608)           // next: add rsi, 8
            mut r = xb(2, 0xFFCA)               // dec edx
            mut r = xb(2, 0x75E4)               // jnz word
            mut r = xb(7, 0x4881C480000000)     // add rsp, 128
            mut r = xb(3, 0x4885C9)             // test rcx, rcx
            mut r = xb(2, 0x7505)               // jnz over
            mut r = xb(5, 0xB901000000)         // mov ecx, 1
            mut r = code8(0x51)                 // over: push rcx
        } else {
            // cpu_count() on FreeBSD: sysctl of hw.ncpu (6, 3)
            mut r = xb(4, 0x4883EC20)           // sub rsp, 32
            mut r = xb(2, 0x48B8)               // mov rax, 0x300000006
            mut r = code64(0x300000006)
            mut r = xb(4, 0x48890424)           // mov [rsp], rax
            mut r = xb(5, 0x48C7442408)         // mov qword [rsp + 8], 0
            mut r = code32(0)
            mut r = xb(5, 0x48C7442410)         // mov qword [rsp + 16], 4
            mut r = code32(4)
            mut r = xb(3, 0x4889E7)             // mov rdi, rsp
            mut r = xb(5, 0xBE02000000)         // mov esi, 2
            mut r = xb(5, 0x488D542408)         // lea rdx, [rsp + 8]
            mut r = xb(5, 0x4C8D542410)         // lea r10, [rsp + 16]
            mut r = xb(3, 0x4531C0)             // xor r8d, r8d
            mut r = xb(3, 0x4531C9)             // xor r9d, r9d
            mut r = x64_syscall(SYS_CPU_COUNT)
            mut r = xb(2, 0x7309)               // jnc good
            mut r = xb(5, 0x48C7442408)         // mov qword [rsp + 8], 0
            mut r = code32(0)
            mut r = xb(4, 0x8B442408)           // good: mov eax, [rsp + 8]
            mut r = xb(4, 0x4883C420)           // add rsp, 32
            mut r = xb(4, 0x4883F801)           // cmp rax, 1
            mut r = xb(2, 0x7D05)               // jge over
            mut r = xb(5, 0xB801000000)         // mov eax, 1
            mut r = code8(0x50)                 // over: push rax
        }
        mut done = 1
    }
    if g_a == BI_THREAD_START {
        if g_b != 1 { mut r = fail_count(1) }
        mut g_rt_thr = 1
        if g_os == OS_LINUX {
            // thread_start(b) on Linux (see a64_thread_linux):
            // mov edi, flags ; mov rsi, [rsp] ; xor edx, edx ;
            // xor r10d, r10d ; xor r8d, r8d ; clone ; test rax, rax ;
            // jnz parent ; mov rdi, rsi ; jmp start ; parent:
            // mov [rsp], rax
            mut r = xb(5, 0xBF000F0500)
            mut r = xb(4, 0x488B3424)
            mut r = xb(2, 0x31D2)
            mut r = xb(3, 0x4531D2)
            mut r = xb(3, 0x4531C0)
            mut r = x64_syscall(SYS_THREAD_START)
            mut r = xb(3, 0x4885C0)
            mut r = xb(2, 0x7508)
            mut r = xb(3, 0x4889F7)
            mut r = code8(0xE9)
            mut r = x64_rel32(g_rt_thr_off)
            mut r = xb(4, 0x48890424)
        } else {
            // thread_start(b) on FreeBSD (see a64_thread_freebsd)
            mut r = xb(4, 0x488B0424)           // mov rax, [rsp]
            mut r = xb(4, 0x4883EC70)           // sub rsp, 112
            mut r = xb(3, 0x4889C2)             // mov rdx, rax
            mut r = xb(3, 0x4889E7)             // mov rdi, rsp
            mut r = xb(5, 0xB90E000000)         // mov ecx, 14
            mut r = xb(2, 0x31C0)               // xor eax, eax
            mut r = xb(3, 0xF348AB)             // rep stosq
            mut r = xb(3, 0x488D05)             // lea rax, [rip + start]
            mut r = x64_rel32(g_rt_thr_off)
            mut r = xb(4, 0x48890424)           // mov [rsp], rax
            mut r = xb(5, 0x4889542408)         // mov [rsp + 8], rdx
            mut r = xb(4, 0x488B4228)           // mov rax, [rdx + 40]
            mut r = xb(5, 0x4889442410)         // mov [rsp + 16], rax
            mut r = xb(3, 0x4889D1)             // mov rcx, rdx
            mut r = xb(3, 0x4829C1)             // sub rcx, rax
            mut r = xb(5, 0x48894C2418)         // mov [rsp + 24], rcx
            mut r = xb(3, 0x4889E7)             // mov rdi, rsp
            mut r = xb(5, 0xBE68000000)         // mov esi, 104
            mut r = x64_syscall(SYS_THREAD_START)
            mut r = x64_sys_error()
            mut r = xb(4, 0x4883C470)           // add rsp, 112
            mut r = xb(4, 0x48890424)           // mov [rsp], rax
        }
        mut done = 1
    }
    if g_a == BI_RT_DATA {
        // rt_data(): lea rax, [rbx + offset] ; push rax
        if g_b != 0 { mut r = fail_count(0) }
        mut g_rt_dat = 1
        mut r = xb(3, 0x488D83)
        mut r = code32(rt_data_off())
        mut r = code8(0x50)
        mut done = 1
    }
    mut r = done
}

fn x64_builtin() (r: i64)
{
    let ok: i64 = 0
    let target: i64 = 0
    mut ok = 0
    if g_a == BI_PRINTLN_I64 { mut ok = 1 }
    if g_a == BI_PRINT_I64 { mut ok = 1 }
    if g_a == BI_PRINTLN_STR { mut ok = 2 }
    if g_a == BI_PRINT_STR { mut ok = 2 }
    if g_a == BI_STR_EQ { mut ok = 3 }
    if g_a == BI_OS_ALLOC { mut ok = 4 }
    if rtl_arity(g_a) >= 0 { mut ok = 5 }
    if ok == 0 {
        mut r = nat_unsupported("this builtin")
    } else if ok == 5 {
        // a builtin written in alang: a call of its function in the
        // runtime.  call rel32 ; add rsp, 8 * arguments ; push rax
        mut target = rtl_target()
        mut r = code8(0xE8)
        mut r = x64_rel32(target)
        mut r = xb(3, 0x4881C4)
        mut r = code32(g_b * 8)
        mut r = code8(0x50)
    } else if ok == 4 {
        // os_alloc: mmap(0, size, read + write, private + anonymous, -1,
        // 0)
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rsi, [rsp] ; xor edi, edi ; mov edx, 3 ; mov r10d, flags ;
        // mov r8, -1 ; xor r9d, r9d ; mmap ; mov [rsp], rax
        mut r = xb(4, 0x488B3424)
        mut r = xb(2, 0x31FF)
        mut r = xb(5, 0xBA03000000)
        mut r = xb(2, 0x41BA)
        mut r = code32(os_value(1))
        mut r = xb(7, 0x49C7C0FFFFFFFF)
        mut r = xb(3, 0x4531C9)
        mut r = x64_syscall(SYS_MMAP)
        mut r = x64_sys_error()
        mut r = xb(4, 0x48890424)
    } else if ok == 3 {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // mov rsi, [rsp] ; mov rdi, [rsp + 8] ; call str_eq ;
        // add rsp, 8 ; mov [rsp], rax
        mut r = xb(4, 0x488B3424)
        mut r = xb(5, 0x488B7C2408)
        mut r = code8(0xE8)
        mut g_rt_eq = 1
        mut r = x64_rel32(g_rt_eq_off)
        mut r = xb(4, 0x4883C408)
        mut r = xb(4, 0x48890424)
    } else {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rdi, [rsp] ; mov esi, newline ; call routine
        mut r = xb(4, 0x488B3C24)
        mut r = code8(0xBE)
        if g_a == BI_PRINTLN_I64 { mut r = code32(1) }
        if g_a == BI_PRINT_I64 { mut r = code32(0) }
        if g_a == BI_PRINTLN_STR { mut r = code32(1) }
        if g_a == BI_PRINT_STR { mut r = code32(0) }
        mut r = code8(0xE8)
        if ok == 1 {
            mut g_rt_int = 1
            mut r = x64_rel32(g_rt_int_off)
        } else {
            mut g_rt_str = 1
            mut r = x64_rel32(g_rt_str_off)
        }
        // the result, 0, replaces the argument: mov qword [rsp], 0
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
    }
    mut r = 0
}

// The register of word k of the results of retn (1 to 8): rax, rdx, rcx,
// rsi, rdi, r8, r9, r10, by their numbers.  The end of a function and the
// code behind a call change none of them.
fn x64_retn_reg(k: i64) (r: i64)
{
    mut r = 0
    if k == 2 { mut r = 2 }
    if k == 3 { mut r = 1 }
    if k == 4 { mut r = 6 }
    if k == 5 { mut r = 7 }
    if k == 6 { mut r = 8 }
    if k == 7 { mut r = 9 }
    if k == 8 { mut r = 10 }
}

// The end of a function: mov rbx, [rbp - 8] ; mov rsp, rbp ; pop rbp ;
// ret
fn x64_epilogue() (r: i64)
{
    mut r = xb(4, 0x488B5DF8)
    mut r = xb(5, 0x4889EC5DC3)
}

// The bytes x64_coro_save writes.
fn x64_coro_save_len() (r: i64)
{
    mut r = 114
}

// Suspend the coroutine (see a64_coro_save).  Slot n is at rbp - 16 - 8n,
// the operand stack starts at rbp - 8 - frame, 8 bytes a value.
fn x64_coro_save() (r: i64)
{
    let at: i64 = 0
    mut at = g_code_pos
    // the slots: lea rdi, [r12 + 72] ; mov ecx, n ; lea rsi, [rbp - 16] ;
    // loop: test rcx, rcx ; jz done ; mov rax, [rsi] ; sub rsi, 8 ;
    // mov [rdi], rax ; add rdi, 8 ; dec rcx ; jmp loop ; done:
    mut r = xb(5, 0x498D7C2448)
    mut r = code8(0xB9)
    mut r = code32(coro_slots())
    mut r = xb(4, 0x488D75F0)
    mut r = xb(5, 0x4885C97413)
    mut r = xb(3, 0x488B06)
    mut r = xb(4, 0x4883EE08)
    mut r = xb(3, 0x488907)
    mut r = xb(4, 0x4883C708)
    mut r = xb(5, 0x48FFC9EBE8)
    // the operand stack: lea rsi, [rbp - 8 - frame] ; mov rcx, rsi ;
    // sub rcx, rsp ; shr rcx, 3 ; cmp rcx, 16 ; jbe ok ; ud2 ;
    // ok: mov [rdi], rcx ; add rdi, 8 ; loop: test rcx, rcx ; jz done ;
    // sub rsi, 8 ; mov rax, [rsi] ; mov [rdi], rax ; add rdi, 8 ;
    // dec rcx ; jmp loop ; done:
    mut r = xb(3, 0x488DB5)
    mut r = code32(0 - (8 + frame_size()))
    mut r = xb(3, 0x4889F1)
    mut r = xb(3, 0x4829E1)
    mut r = xb(4, 0x48C1E903)
    mut r = xb(4, 0x4883F910)
    mut r = xb(4, 0x76020F0B)
    mut r = xb(3, 0x48890F)
    mut r = xb(4, 0x4883C708)
    mut r = xb(5, 0x4885C97413)
    mut r = xb(4, 0x4883EE08)
    mut r = xb(3, 0x488B06)
    mut r = xb(3, 0x488907)
    mut r = xb(4, 0x4883C708)
    mut r = xb(5, 0x48FFC9EBE8)
    // lea rax, [rip + resumed] ; mov [r12], rax ; return ; resumed:
    mut r = xb(3, 0x488D05)
    mut r = code32(13)
    mut r = xb(4, 0x49890424)
    mut r = x64_epilogue()
    if g_code_pos - at != x64_coro_save_len() {
        mut r = fail("internal: the length of x64_coro_save")
    }
    mut r = 0
}

// The entry of a coroutine (see a64_coro_entry).
fn x64_coro_entry() (r: i64)
{
    // lea rsi, [r12 + 72] ; mov ecx, n ; lea rdi, [rbp - 16] ;
    // loop: test rcx, rcx ; jz done ; mov rax, [rsi] ; add rsi, 8 ;
    // mov [rdi], rax ; sub rdi, 8 ; dec rcx ; jmp loop ; done:
    mut r = xb(5, 0x498D742448)
    mut r = code8(0xB9)
    mut r = code32(coro_slots())
    mut r = xb(4, 0x488D7DF0)
    mut r = xb(5, 0x4885C97413)
    mut r = xb(3, 0x488B06)
    mut r = xb(4, 0x4883C608)
    mut r = xb(3, 0x488907)
    mut r = xb(4, 0x4883EF08)
    mut r = xb(5, 0x48FFC9EBE8)
    // mov rcx, [rsi] ; add rsi, 8 ; loop: test rcx, rcx ; jz done ;
    // push qword [rsi] ; add rsi, 8 ; dec rcx ; jmp loop ; done:
    mut r = xb(3, 0x488B0E)
    mut r = xb(4, 0x4883C608)
    mut r = xb(5, 0x4885C9740B)
    mut r = xb(2, 0xFF36)
    mut r = xb(4, 0x4883C608)
    mut r = xb(5, 0x48FFC9EBF0)
    // mov rax, [r12] ; test rax, rax ; jz start ; jmp rax ; start:
    mut r = xb(4, 0x498B0424)
    mut r = xb(5, 0x4885C07402)
    mut r = xb(2, 0xFFE0)
    mut r = 0
}

// coro_ret, and ret in a coroutine (see a64_coro_end): pop rax ;
// mov [r12 + 24], rax ; mov qword [r12 + 16], 1 ; return
fn x64_coro_end() (r: i64)
{
    mut r = code8(0x58)
    mut r = xb(5, 0x4989442418)
    mut r = xb(5, 0x49C7442410)
    mut r = code32(1)
    mut r = x64_epilogue()
}

// The wait of a blocking channel builtin in a coroutine (see
// a64_chan_wait): 28 bytes and x64_coro_save.
fn x64_chan_wait(kind: i64, chan_off: i64) (r: i64)
{
    // mov qword [r12 + 32], kind ; mov rax, [rsp + chan_off] ;
    // mov [r12 + 40], rax ; mov qword [r12 + 24], 0
    mut r = xb(5, 0x49C7442420)
    mut r = code32(kind)
    mut r = xb(4, 0x488B4424)
    mut r = code8(chan_off)
    mut r = xb(5, 0x4989442428)
    mut r = xb(5, 0x49C7442418)
    mut r = code32(0)
    mut r = x64_coro_save()
    // mov qword [r12 + 32], 0 ; mov qword [r12 + 40], 0
    mut r = xb(5, 0x49C7442420)
    mut r = code32(0)
    mut r = xb(5, 0x49C7442428)
    mut r = code32(0)
}

// A call of the function of the runtime for builtin bid, whose count
// arguments lie on the stack: call ; add rsp, 8 * count.  The result is
// in rax.
fn x64_rtl_call(bid: i64, count: i64) (r: i64)
{
    let target: i64 = 0
    mut target = rtl_function(bid)
    mut r = code8(0xE8)
    mut r = x64_rel32(target)
    mut r = xb(3, 0x4883C4)
    mut r = code8(count * 8)
}

// The loop of chan_recv_b and chan_wait_recv in a coroutine (see
// a64_chan_poll): loop: push qword [rsp] ; call rt.chan_can_recv ;
// add rsp, 8 ; cmp rax, -1 ; jne ready ; wait ; jmp loop ; ready:
fn x64_chan_poll() (r: i64)
{
    let top: i64 = 0
    let out: i64 = 0
    mut top = g_code_pos
    mut r = xb(3, 0xFF3424)
    mut r = x64_rtl_call(95, 1)
    mut r = xb(6, 0x4883F8FF0F85)
    mut out = g_code_pos + 4 + 28 + x64_coro_save_len() + 18 + 5
    mut r = x64_rel32(out)
    mut r = x64_chan_wait(2, 0)
    mut r = code8(0xE9)
    mut r = x64_rel32(top)
    if g_code_pos != out {
        mut r = fail("internal: the length of a channel wait")
    }
}

// The loop of select in a coroutine (see a64_select_poll): loop:
// push qword [rsp] ; call rt.select_try ; add rsp, 8 ; cmp rax, -1 ;
// jne ready ; wait with the kind 6 ; jmp loop ; ready:
fn x64_select_poll() (r: i64)
{
    let top: i64 = 0
    let out: i64 = 0
    mut top = g_code_pos
    mut r = xb(3, 0xFF3424)
    mut r = x64_rtl_call(BI_SELECT_TRY, 1)
    mut r = xb(6, 0x4883F8FF0F85)
    mut out = g_code_pos + 4 + 28 + x64_coro_save_len() + 18 + 5
    mut r = x64_rel32(out)
    mut r = x64_chan_wait(6, 0)
    mut r = code8(0xE9)
    mut r = x64_rel32(top)
    if g_code_pos != out {
        mut r = fail("internal: the length of the wait of a select")
    }
}

// The builtins of coroutines that are machine code (see a64_coro_builtin).
fn x64_coro_builtin() (r: i64)
{
    let done: i64 = 0
    let top: i64 = 0
    let out: i64 = 0
    mut done = 0
    if g_a == BI_CORO_SELF {
        if g_b != 0 {
            mut r = fail("this builtin takes no arguments")
        }
        // push r12
        mut r = xb(2, 0x4154)
        mut done = 1
    }
    if g_a == BI_CORO_SWITCH {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // mov rax, [rsp] ; push r12 ; mov r12, rax ; call [r12 + 8] ;
        // pop r12 ; mov qword [rsp], 0
        mut r = xb(4, 0x488B0424)
        mut r = xb(5, 0x41544989C4)
        mut r = xb(5, 0x41FF542408)
        mut r = xb(2, 0x415C)
        mut r = xb(4, 0x48C70424)
        mut r = code32(0)
        mut done = 1
    }
    if g_a == BI_CATCH_SET {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // catch_set(buf): rbx, rbp, r12 to r15, rsp and the place behind
        // this into the 64 bytes at buf; 0, or the code that catch_jump
        // brings back here.  pop rax ; mov [rax], rbx ; mov [rax + 8], rbp
        // ; mov [rax + 16], r12 ... [rax + 40], r15 ; mov [rax + 48], rsp ;
        // lea rcx, [rip + 6] ; mov [rax + 56], rcx ; xor eax, eax ; back:
        // push rax
        mut r = code8(0x58)
        mut r = xb(3, 0x488918)
        mut r = xb(4, 0x48896808)
        mut r = xb(4, 0x4C896010)
        mut r = xb(4, 0x4C896818)
        mut r = xb(4, 0x4C897020)
        mut r = xb(4, 0x4C897828)
        mut r = xb(4, 0x48896030)
        mut r = xb(3, 0x488D0D)
        mut r = code32(6)
        mut r = xb(4, 0x48894838)
        mut r = xb(2, 0x31C0)
        mut r = code8(0x50)
        mut done = 1
    }
    if g_a == BI_CATCH_JUMP {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // catch_jump(buf, code): the registers of catch_set(buf) back, and
        // on behind it with code.  pop rcx ; pop rax ; mov rbx, [rax] ...
        // mov rsp, [rax + 48] ; mov rdx, [rax + 56] ; mov rax, rcx ; jmp
        // rdx
        mut r = xb(2, 0x5958)
        mut r = xb(3, 0x488B18)
        mut r = xb(4, 0x488B6808)
        mut r = xb(4, 0x4C8B6010)
        mut r = xb(4, 0x4C8B6818)
        mut r = xb(4, 0x4C8B7020)
        mut r = xb(4, 0x4C8B7828)
        mut r = xb(4, 0x488B6030)
        mut r = xb(4, 0x488B5038)
        mut r = xb(3, 0x4889C8)
        mut r = xb(2, 0xFFE2)
        // never here: the result of the line
        mut r = code8(0x50)
        mut done = 1
    }
    if g_a == BI_YIELD_TO {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // pop rax ; pop rcx ; then in a coroutine: mov [r12 + 64], rcx ;
        // push rax ; mov [r12 + 24], rax ; suspend.  Else: push rax
        mut r = xb(2, 0x5859)
        if is_coro() == 1 {
            mut r = xb(5, 0x49894C2440)
            mut r = code8(0x50)
            mut r = xb(5, 0x4989442418)
            mut r = x64_coro_save()
        } else {
            mut r = code8(0x50)
        }
        mut done = 1
    }
    if g_a == BI_CHAN_SEND_B {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        if is_coro() == 1 {
            // loop: push qword [rsp + 8] ; push qword [rsp + 8] ;
            // call rt.chan_send ; add rsp, 16 ; test rax, rax ; jnz done ;
            // wait ; jmp loop ; done: add rsp, 16 ; push rax
            mut top = g_code_pos
            mut r = xb(4, 0xFF742408)
            mut r = xb(4, 0xFF742408)
            mut r = x64_rtl_call(18, 2)
            mut r = xb(5, 0x4885C00F85)
            mut out = g_code_pos + 4 + 28 + x64_coro_save_len() + 18 + 5
            mut r = x64_rel32(out)
            mut r = x64_chan_wait(1, 8)
            mut r = code8(0xE9)
            mut r = x64_rel32(top)
            if g_code_pos != out {
                mut r = fail("internal: the length of chan_send_b")
            }
            mut r = xb(5, 0x4883C41050)
        } else {
            mut r = x64_rtl_call(18, 2)
            mut r = code8(0x50)
        }
        mut done = 1
    }
    if g_a == BI_CHAN_RECV_B {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        if is_coro() == 1 {
            mut r = x64_chan_poll()
        }
        // call rt.chan_recv ; add rsp, 8 ; push rax
        mut r = x64_rtl_call(19, 1)
        mut r = code8(0x50)
        mut done = 1
    }
    if g_a == BI_CHAN_WAIT_RECV {
        if is_coro() == 1 {
            // chan_wait_recv(c) in a coroutine (see a64_coro_builtin):
            // the loop, then mov [rsp], rax
            if g_b != 1 {
                mut r = fail("this builtin takes 1 argument")
            }
            mut r = x64_chan_poll()
            mut r = xb(4, 0x48890424)
            mut done = 1
        }
    }
    if g_a == BI_SELECT {
        if is_coro() == 1 {
            // select(s) in a coroutine (see a64_coro_builtin): the loop,
            // then mov [rsp], rax
            if g_b != 1 {
                mut r = fail("this builtin takes 1 argument")
            }
            mut r = x64_select_poll()
            mut r = xb(4, 0x48890424)
            mut done = 1
        }
    }
    if g_a == BI_IO_WAIT {
        if is_coro() == 1 {
            // io_wait(fd, events) in a coroutine (see a64_coro_builtin):
            // loop: push qword [rsp + 8] ; push qword [rsp + 8] ;
            // call rt.io_ready ; add rsp, 16 ; test rax, rax ; jnz done ;
            // mov qword [r12 + 24], 0 ; suspend ;
            // mov qword [r12 + 32], 0 ; mov qword [r12 + 40], 0 ;
            // jmp loop ; done: add rsp, 16 ; push rax
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            mut top = g_code_pos
            mut r = xb(4, 0xFF742408)
            mut r = xb(4, 0xFF742408)
            mut r = x64_rtl_call(254, 2)
            mut r = xb(5, 0x4885C00F85)
            mut out = g_code_pos + 4 + 9 + x64_coro_save_len() + 18 + 5
            mut r = x64_rel32(out)
            mut r = xb(5, 0x49C7442418)
            mut r = code32(0)
            mut r = x64_coro_save()
            mut r = xb(5, 0x49C7442420)
            mut r = code32(0)
            mut r = xb(5, 0x49C7442428)
            mut r = code32(0)
            mut r = code8(0xE9)
            mut r = x64_rel32(top)
            if g_code_pos != out {
                mut r = fail("internal: the length of io_wait")
            }
            mut r = xb(5, 0x4883C41050)
            mut done = 1
        }
    }
    if g_a == BI_IO_WAIT_UNTIL {
        if is_coro() == 1 {
            // io_wait_until(fd, events, t) in a coroutine: as io_wait,
            // with rt.io_ready_until, whose 65536 (t has come) becomes 0.
            // loop: three times push qword [rsp + 16] ;
            // call rt.io_ready_until ; add rsp, 24 ; test rax, rax ;
            // jnz done ; mov qword [r12 + 24], 0 ; suspend ;
            // mov qword [r12 + 32], 0 ; mov qword [r12 + 40], 0 ;
            // jmp loop ; done: add rsp, 24 ; xor ecx, ecx ;
            // cmp rax, 65536 ; cmove rax, rcx ; push rax
            if g_b != 3 {
                mut r = fail("this builtin takes 3 arguments")
            }
            mut top = g_code_pos
            mut r = xb(4, 0xFF742410)
            mut r = xb(4, 0xFF742410)
            mut r = xb(4, 0xFF742410)
            mut r = x64_rtl_call(252, 3)
            mut r = xb(5, 0x4885C00F85)
            mut out = g_code_pos + 4 + 9 + x64_coro_save_len() + 18 + 5
            mut r = x64_rel32(out)
            mut r = xb(5, 0x49C7442418)
            mut r = code32(0)
            mut r = x64_coro_save()
            mut r = xb(5, 0x49C7442420)
            mut r = code32(0)
            mut r = xb(5, 0x49C7442428)
            mut r = code32(0)
            mut r = code8(0xE9)
            mut r = x64_rel32(top)
            if g_code_pos != out {
                mut r = fail("internal: the length of io_wait_until")
            }
            mut r = xb(4, 0x4883C418)
            mut r = xb(2, 0x31C9)
            mut r = xb(6, 0x483D00000100)
            mut r = xb(4, 0x480F44C1)
            mut r = code8(0x50)
            mut done = 1
        }
    }
    if g_a == BI_ALLOCA {
        // alloca (see a64_coro_builtin)
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        if is_coro() == 1 {
            mut r = fail("alloca cannot be used in a coroutine")
        }
        // pop rax ; add rax, 15 ; and rax, -16 ; sub rsp, rax ;
        // and rsp, -16 ; mov rax, rsp ; push rax
        mut r = code8(0x58)
        mut r = xb(4, 0x4883C00F)
        mut r = xb(4, 0x4883E0F0)
        mut r = xb(3, 0x4829C4)
        mut r = xb(4, 0x4883E4F0)
        mut r = xb(4, 0x4889E050)
        mut done = 1
    }
    if g_a == BI_CORO_CREATE {
        if g_b == 0 {
            mut r = fail("coro_create takes the function of the coroutine and its arguments")
            mut g_b = 1
        }
        // rt.coro_create(the address of the last argument, the number of
        // arguments, 8 bytes a value)
        // mov rax, rsp ; push rax ; push count - 1 ; push 8 ; call
        mut r = xb(4, 0x4889E050)
        mut r = code8(0x68)
        mut r = code32(g_b - 1)
        mut r = xb(2, 0x6A08)
        mut r = code8(0xE8)
        mut r = x64_rel32(rtl_function(14))
        // add rsp, 24 + 8 * count ; push rax
        mut r = xb(3, 0x4881C4)
        mut r = code32(24 + g_b * 8)
        mut r = code8(0x50)
        mut done = 1
    }
    mut r = done
}

// The memory instructions (see a64_memory).
fn x64_memory(op: i64) (r: i64)
{
    if op == INS_I64_LOAD {
        if g_a == 0 {
            // pop rax ; push qword [rax]
            mut r = xb(3, 0x58FF30)
        } else {
            // pop rax ; push qword [rax + disp32]
            mut r = xb(3, 0x58FFB0)
            mut r = code32(g_a)
        }
    }
    if op == INS_I64_LOAD8_U {
        if g_a == 0 {
            // pop rax ; movzx eax, byte [rax] ; push rax
            mut r = xb(5, 0x580FB60050)
        } else {
            // pop rax ; movzx eax, byte [rax + disp32] ; push rax
            mut r = xb(4, 0x580FB680)
            mut r = code32(g_a)
            mut r = code8(0x50)
        }
    }
    if op == INS_I64_STORE {
        if g_a == 0 {
            // pop rcx ; pop rax ; mov [rax], rcx
            mut r = xb(5, 0x5958488908)
        } else {
            // pop rcx ; pop rax ; mov [rax + disp32], rcx
            mut r = xb(5, 0x5958488988)
            mut r = code32(g_a)
        }
    }
    if op == INS_I64_STORE8 {
        if g_a == 0 {
            // pop rcx ; pop rax ; mov [rax], cl
            mut r = xb(4, 0x59588808)
        } else {
            // pop rcx ; pop rax ; mov [rax + disp32], cl
            mut r = xb(4, 0x59588888)
            mut r = code32(g_a)
        }
    }
    if op >= INS_I64_LOAD32_S {
        if (op & 1) == 1 {
            mut r = x64_load(mem_type(op))
        } else {
            mut r = x64_store(mem_type(op))
        }
    }
    mut r = 0
}

// The memory operand [rax] or [rax + disp32] with the register number
// reg in its ModRM byte, after the n bytes of the instruction in v.
fn x64_rax_mem(n: i64, v: i64, reg: i64) (r: i64)
{
    mut r = xb(n, v)
    if g_a == 0 {
        mut r = code8(reg << 3)
    } else {
        mut r = code8(0x80 | (reg << 3))
        mut r = code32(g_a)
    }
    mut r = 0
}

// The loads of the types other than i64 and u8 (see a64_memory):
// pop rax ; the load into rax ; push rax
fn x64_load(ty: i64) (r: i64)
{
    mut r = code8(0x58)
    // movsxd rax ; mov eax ; movsx rax, word ; movzx eax, word ;
    // movsx rax, byte
    if ty == MT_I32 { mut r = x64_rax_mem(2, 0x4863, 0) }
    if ty == MT_U32 { mut r = x64_rax_mem(1, 0x8B, 0) }
    if ty == MT_I16 { mut r = x64_rax_mem(3, 0x480FBF, 0) }
    if ty == MT_U16 { mut r = x64_rax_mem(2, 0x0FB7, 0) }
    if ty == MT_I8 { mut r = x64_rax_mem(3, 0x480FBE, 0) }
    if ty == MT_F32 {
        // cvtss2sd xmm0, dword [rax] ; movq rax, xmm0
        mut r = x64_rax_mem(3, 0xF30F5A, 0)
        mut r = xb(5, 0x66480F7EC0)
    }
    if ty == MT_BF16 {
        // movzx eax, word [rax] ; shl eax, 16 ; movd xmm0, eax ;
        // cvtss2sd xmm0, xmm0 ; movq rax, xmm0
        mut r = x64_rax_mem(2, 0x0FB7, 0)
        mut r = xb(3, 0xC1E010)
        mut r = xb(4, 0x660F6EC0)
        mut r = xb(4, 0xF30F5AC0)
        mut r = xb(5, 0x66480F7EC0)
    }
    mut r = code8(0x50)
}

// The stores of the types other than i64 and u8 (see a64_memory):
// pop rcx ; pop rax ; the store of rcx at rax
fn x64_store(ty: i64) (r: i64)
{
    mut r = xb(2, 0x5958)
    // mov [rax], ecx ; mov [rax], cx
    if ty == MT_I32 { mut r = x64_rax_mem(1, 0x89, 1) }
    if ty == MT_I16 { mut r = x64_rax_mem(2, 0x6689, 1) }
    if ty >= 11 {
        // movq xmm0, rcx ; cvtsd2ss xmm0, xmm0
        mut r = xb(5, 0x66480F6EC1)
        mut r = xb(4, 0xF20F5AC0)
    }
    if ty == MT_F32 {
        // movss [rax], xmm0
        mut r = x64_rax_mem(3, 0xF30F11, 0)
    }
    if ty == MT_BF16 {
        // The upper half rounded to nearest even, a NaN made quiet (see
        // a64_memory): movd ecx, xmm0 ; mov edx, ecx ; shr edx, 16 ;
        // and edx, 1 ; lea edx, [rcx + rdx + 0x7fff] ; shr edx, 16 ;
        // mov esi, ecx ; shr esi, 16 ; or esi, 0x40 ; ucomiss xmm0, xmm0 ;
        // cmovp edx, esi ; mov [rax], dx
        mut r = xb(4, 0x660F7EC1)
        mut r = xb(2, 0x89CA)
        mut r = xb(3, 0xC1EA10)
        mut r = xb(3, 0x83E201)
        mut r = xb(7, 0x8D9411FF7F0000)
        mut r = xb(3, 0xC1EA10)
        mut r = xb(2, 0x89CE)
        mut r = xb(3, 0xC1EE10)
        mut r = xb(3, 0x83CE40)
        mut r = xb(3, 0x0F2EC0)
        mut r = xb(3, 0x0F4AD6)
        mut r = x64_rax_mem(2, 0x6689, 2)
    }
    mut r = 0
}

// syscall N: the number goes to rax, the arguments to rdi, rsi, rdx,
// r10, r8 and r9, and the result replaces them all.  It is negative when
// the call failed (x64_sys_error).
fn x64_syscall_ins() (r: i64)
{
    let i: i64 = 0
    // mov rax, [rsp + 8 * N]
    mut r = xb(4, 0x488B8424)
    mut r = code32(8 * g_b)
    mut i = 0
    while i < g_b {
        // mov <register i>, [rsp + 8 * (N - 1 - i)]
        if i == 0 { mut r = xb(4, 0x488BBC24) }
        if i == 1 { mut r = xb(4, 0x488BB424) }
        if i == 2 { mut r = xb(4, 0x488B9424) }
        if i == 3 { mut r = xb(4, 0x4C8B9424) }
        if i == 4 { mut r = xb(4, 0x4C8B8424) }
        if i == 5 { mut r = xb(4, 0x4C8B8C24) }
        mut r = code32(8 * (g_b - 1 - i))
        mut i = i + 1
    }
    // syscall ; add rsp, 8 * N ; mov [rsp], rax
    mut r = xb(2, 0x0F05)
    mut r = x64_sys_error()
    mut r = xb(3, 0x4881C4)
    mut r = code32(8 * g_b)
    mut r = xb(4, 0x48890424)
    mut r = 0
}

// Write one instruction as x86-64 code.
fn x64_ins(op: i64) (r: i64)
{
    let done: i64 = 0
    let small: i64 = 0
    mut done = 1
    if op == INS_PUSH_I64 {
        mut small = 1
        if g_a > 2147483647 { mut small = 0 }
        if g_a < -2147483648 { mut small = 0 }
        if small == 1 {
            // push imm32 (sign-extended)
            mut r = code8(0x68)
            mut r = code32(g_a)
        } else {
            // mov rax, imm64 ; push rax
            mut r = xb(2, 0x48B8)
            mut r = code64(g_a)
            mut r = code8(0x50)
        }
    } else if op == INS_PUSH_STR {
        // lea rax, [rbx + disp32] ; push rax
        mut r = xb(3, 0x488D83)
        mut r = code32(g_glob_n * 8 + g_a)
        mut r = code8(0x50)
    } else if op == INS_PUSH_NULL {
        // push 0
        mut r = xb(2, 0x6A00)
    } else if op == INS_PUSH_FN {
        if g_ext >= 0 {
            mut r = nat_unsupported("push_fn of a function from another file")
        }
        // lea rax, [rip + rel32] ; push rax
        mut r = xb(3, 0x488D05)
        mut r = x64_rel32(g_a)
        mut r = code8(0x50)
    } else if op == INS_PUSH_LOCAL {
        // push qword [rbp + disp]
        mut r = x64_slot(g_a, 0xFF75, 0xFFB5)
    } else if op == INS_POP_LOCAL {
        // pop qword [rbp + disp]
        mut r = x64_slot(g_a, 0x8F45, 0x8F85)
    } else if op == INS_PUSH_GLOBAL {
        // push qword [rbx + disp32]
        mut r = xb(2, 0xFFB3)
        mut r = code32(g_a * 8)
    } else if op == INS_POP_GLOBAL {
        // pop qword [rbx + disp32]
        mut r = xb(2, 0x8F83)
        mut r = code32(g_a * 8)
    } else if op == INS_POP {
        // add rsp, 8
        mut r = xb(4, 0x4883C408)
    } else {
        mut done = 0
    }
    if done == 0 {
        mut r = x64_ins2(op)
    }
    mut r = 0
}

// rax divided by rcx (u is 1) or r11 (u is 11): the result in rax, the
// remainder in rdx.  idiv traps when the result does not fit, which is
// -2^63 / -1 only, so a division by -1 is neg rax with the remainder 0,
// as the other processors have it.
fn x64_idiv(u: i64) (r: i64)
{
    if u == 1 {
        // cmp rcx, -1 ; jne L ; neg rax ; xor edx, edx ; jmp end ;
        // L: cqo ; idiv rcx ; end:
        mut r = xb(6, 0x4883F9FF7507)
    } else {
        mut r = xb(6, 0x4983FBFF7507)
    }
    mut r = xb(7, 0x48F7D831D2EB05)
    mut r = xb(2, 0x4899)
    if u == 1 {
        mut r = xb(3, 0x48F7F9)
    } else {
        mut r = xb(3, 0x49F7FB)
    }
    mut r = 0
}

// The second half of x64_ins: arithmetic, branches and calls.
fn x64_ins2(op: i64) (r: i64)
{
    let k: i64 = 0
    // pop rcx, then the operation on the top of the stack
    if op == INS_I64_ADD { mut r = xb(5, 0x5948010C24) }
    if op == INS_I64_SUB { mut r = xb(5, 0x5948290C24) }
    if op == INS_I64_AND { mut r = xb(5, 0x5948210C24) }
    if op == INS_I64_OR { mut r = xb(5, 0x5948090C24) }
    if op == INS_I64_XOR { mut r = xb(5, 0x5948310C24) }
    // shl / sar / shr qword [rsp], cl
    if op == INS_I64_SHL { mut r = xb(5, 0x5948D32424) }
    if op == INS_I64_SHR { mut r = xb(5, 0x5948D33C24) }
    if op == INS_I64_SHR_U { mut r = xb(5, 0x5948D32C24) }
    if op == INS_I64_MUL {
        // pop rcx ; pop rax ; imul rax, rcx ; push rax
        mut r = xb(7, 0x5958480FAFC150)
    }
    if op == INS_I64_DIV {
        // pop rcx ; pop rax ; idiv (x64_idiv) ; push rax
        mut r = xb(2, 0x5958)
        mut r = x64_idiv(1)
        mut r = code8(0x50)
    }
    if op == INS_I64_REM {
        // the same, and push rdx
        mut r = xb(2, 0x5958)
        mut r = x64_idiv(1)
        mut r = code8(0x52)
    }
    if op == INS_I64_DIV_U {
        // pop rcx ; pop rax ; xor edx, edx ; div rcx ; push rax
        mut r = xb(7, 0x595831D248F7F1)
        mut r = code8(0x50)
    }
    if op == INS_I64_REM_U {
        // the same, and push rdx
        mut r = xb(7, 0x595831D248F7F1)
        mut r = code8(0x52)
    }
    if op == INS_I64_NEG {
        // neg qword [rsp]
        mut r = xb(4, 0x48F71C24)
    }
    if op == INS_I64_EQ { mut r = x64_compare(0x94) }
    if op == INS_I64_NE { mut r = x64_compare(0x95) }
    if op == INS_I64_LT { mut r = x64_compare(0x9C) }
    if op == INS_I64_LE { mut r = x64_compare(0x9E) }
    if op == INS_I64_GT { mut r = x64_compare(0x9F) }
    if op == INS_I64_GE { mut r = x64_compare(0x9D) }
    // setb, setbe: the unsigned comparisons
    if op == INS_I64_LT_U { mut r = x64_compare(0x92) }
    if op == INS_I64_LE_U { mut r = x64_compare(0x96) }
    if op == INS_I64_EQZ {
        // pop rax ; test rax, rax ; sete al ; movzx eax, al ; push rax
        mut r = xb(4, 0x584885C0)
        mut r = xb(3, 0x0F94C0)
        mut r = xb(4, 0x0FB6C050)
    }
    if op == INS_BR {
        // jmp rel32
        mut r = code8(0xE9)
        mut r = x64_rel32(g_a)
    }
    if op == INS_BR_IF {
        // pop rax ; test rax, rax ; jnz rel32
        mut r = xb(4, 0x584885C0)
        mut r = xb(2, 0x0F85)
        mut r = x64_rel32(g_a)
    }
    if op == INS_BR_IFZ {
        // pop rax ; test rax, rax ; jz rel32
        mut r = xb(4, 0x584885C0)
        mut r = xb(2, 0x0F84)
        mut r = x64_rel32(g_a)
    }
    if op == INS_RET {
        // pop rax ; mov rbx, [rbp - 8] ; mov rsp, rbp ; pop rbp ; ret.
        // In a coroutine like coro_ret.
        if is_coro() == 1 {
            mut r = x64_coro_end()
        } else {
            mut r = code8(0x58)
            mut r = x64_epilogue()
        }
    }
    if op == INS_RET2 {
        // ret2 (see a64_ins): pop rdx ; pop rax ; the end of the function
        mut r = xb(2, 0x5A58)
        mut r = x64_epilogue()
    }
    if op == INS_PUSH_RET2 {
        // push_ret2: push rdx
        mut r = code8(0x52)
    }
    if op == INS_RETN {
        // retn N: the words 1 to N in rax, rdx, rcx, rsi, rdi, r8, r9, r10
        // (x64_retn_reg); the end of the function
        mut k = g_a
        while k >= 1 {
            if x64_retn_reg(k) >= 8 { mut r = code8(0x41) }
            mut r = code8(0x58 + (x64_retn_reg(k) & 7))
            mut k = k - 1
        }
        mut r = x64_epilogue()
    }
    if op == INS_PUSH_RETN {
        // push_retn K: push the register of word K
        if x64_retn_reg(g_a) >= 8 { mut r = code8(0x41) }
        mut r = code8(0x50 + (x64_retn_reg(g_a) & 7))
    }
    if op == INS_CALL {
        // call rel32 ; add rsp, 8 * arguments ; push rax
        mut r = code8(0xE8)
        if g_ext >= 0 {
            mut r = reloc(1, g_ext)
            mut r = code32(0)
        } else {
            mut r = x64_rel32(g_a)
        }
        mut r = xb(3, 0x4881C4)
        mut r = code32(g_b * 8)
        mut r = code8(0x50)
    }
    if op == INS_CALL_BUILTIN {
        if x64_coro_builtin() == 0 {
            if x64_float_builtin() == 0 {
                if x64_mem_builtin() == 0 {
                    if x64_os_builtin() == 0 {
                        if x64_par_builtin() == 0 {
                            if x64_vk_builtin() == 0 {
                                mut r = x64_builtin()
                            }
                        }
                    }
                }
            }
        }
    }
    if op == INS_CALL_PTR {
        if g_b == 0 {
            mut r = fail("call_ptr counts the function value, so its count is at least 1")
            mut g_b = 1
        }
        // mov rax, [rsp + 8 * (count - 1)] ; call rax ; add rsp ; push rax
        mut r = xb(4, 0x488B8424)
        mut r = code32((g_b - 1) * 8)
        mut r = xb(2, 0xFFD0)
        mut r = xb(3, 0x4881C4)
        mut r = code32(g_b * 8)
        mut r = code8(0x50)
    }
    if op == INS_YIELD {
        // yield (see a64_ins): pop rax ; in a coroutine
        // mov [r12 + 24], rax ; suspend
        mut r = code8(0x58)
        if is_coro() == 1 {
            mut r = xb(5, 0x4989442418)
            mut r = x64_coro_save()
        }
    }
    if op == INS_CORO_RET {
        // coro_ret (see a64_ins)
        if is_coro() == 1 {
            mut r = x64_coro_end()
        } else {
            mut r = code8(0x58)
            mut r = x64_epilogue()
        }
    }
    if op == INS_HALT { mut r = x64_exit0() }
    if mem_type(op) >= 0 { mut r = x64_memory(op) }
    if op == INS_SYSCALL { mut r = x64_syscall_ins() }
    mut r = 0
}

// The start of a function.
fn x64_func_begin() (r: i64)
{
    let frame: i64 = 0
    mut frame = frame_size()
    // push rbp ; mov rbp, rsp ; push rbx
    mut r = xb(5, 0x554889E553)
    // lea rbx, [rip + data]
    mut r = xb(3, 0x488D1D)
    mut r = reloc(2, 0)
    mut r = code32(0)
    // sub rsp, frame
    mut r = xb(3, 0x4881EC)
    mut r = code32(frame)
    // zero the slots: mov rdi, rsp ; xor eax, eax ; mov ecx, words ;
    // rep stosq
    mut r = xb(5, 0x4889E731C0)
    mut r = code8(0xB9)
    mut r = code32(frame / 8)
    mut r = xb(3, 0xF348AB)
    mut r = 0
}

// "param": copy argument number index from the caller's stack into its
// slot.  The arguments lie above the return address, the last one lowest.
fn x64_param(index: i64) (r: i64)
{
    let np: i64 = 0
    mut np = param_count()
    if np <= index {
        mut np = index + 1
    }
    // mov rax, [rbp + disp32] ; mov [rbp + disp32], rax
    mut r = xb(3, 0x488B85)
    mut r = code32(16 + 8 * (np - 1 - index))
    mut r = xb(3, 0x488985)
    mut r = code32(0 - (16 + index * 8))
    mut r = 0
}

// The entry point _start: main gets argc and argv as its two parameters;
// a main with one parameter gets argc.  On Linux they are on the stack; on
// FreeBSD rdi holds the address of argc, and argv follows it there.  For
// --run the entry point is a function without parameters that returns the
// result of main (see a64_entry).
fn x64_entry(main_off: i64, main_params: i64) (r: i64)
{
    // the handler of crashes first: it keeps rdi and the stack as they are
    mut r = crash_setup_call()
    if g_fmt == FMT_RUN {
        // push rbp ; mov rbp, rsp ; push r12 ; mov rax, argc ;
        // mov rcx, argv
        mut r = xb(4, 0x554889E5)
        mut r = xb(2, 0x4154)
        mut r = xb(2, 0x48B8)
        mut r = code64(g_run_argc)
        mut r = xb(2, 0x48B9)
        mut r = code64(g_run_argv)
    } else if g_os == OS_FREEBSD {
        // mov rax, [rdi] ; lea rcx, [rdi + 8]
        mut r = xb(3, 0x488B07)
        mut r = xb(4, 0x488D4F08)
    } else {
        // mov rax, [rsp] ; lea rcx, [rsp + 8]
        mut r = xb(4, 0x488B0424)
        mut r = xb(5, 0x488D4C2408)
    }
    // no coroutine is running: xor r12d, r12d
    mut r = xb(3, 0x4531E4)
    if main_params == 1 {
        // push rcx ; push rax
        mut r = xb(2, 0x5150)
    } else {
        // push rax ; push rcx
        mut r = xb(2, 0x5051)
    }
    mut r = code8(0xE8)
    mut r = x64_rel32(main_off)
    // a profiled program reports here (the status of main stays in rax)
    mut r = prof_stop_call()
    if g_fmt == FMT_RUN {
        // add rsp, 16 ; pop r12 ; pop rbp ; ret
        mut r = xb(4, 0x4883C410)
        mut r = xb(2, 0x415C)
        mut r = xb(2, 0x5DC3)
    } else {
        // mov rdi, rax ; exit
        mut r = xb(3, 0x4889C7)
        mut r = x64_syscall(SYS_EXIT)
    }
    mut r = 0
}

// The print routines, written once at the end of the code when used.  Both take the value in rdi and 1 in rsi when a newline follows.
fn x64_runtime() (r: i64)
{
    if g_rt_int == 1 {
        mut g_rt_int_off = g_code_pos
        mut r = lt_pseudo("rt.print_int", 0)
        mut r = xb(4, 0x554889E5)       // push rbp ; mov rbp, rsp
        mut r = xb(4, 0x4883EC20)       // sub rsp, 32
        mut r = xb(3, 0x4989E8)         // mov r8, rbp
        mut r = xb(5, 0x4885F67407)     // test rsi, rsi ; jz digits
        mut r = xb(7, 0x49FFC841C6000A) // dec r8 ; mov byte [r8], 10
        mut r = xb(6, 0x4889F84885C0)   // digits: mov rax, rdi ; test rax, rax
        mut r = xb(5, 0x790348F7D8)     // jns +3 ; neg rax
        mut r = xb(5, 0xB90A000000)     // mov ecx, 10
        mut r = xb(5, 0x31D248F7F1)     // loop: xor edx, edx ; div rcx
        mut r = xb(6, 0x80C23049FFC8)   // add dl, 48 ; dec r8
        mut r = xb(6, 0x4188104885C0)   // mov [r8], dl ; test rax, rax
        mut r = xb(2, 0x75ED)           // jnz loop
        mut r = xb(5, 0x4885FF7907)     // test rdi, rdi ; jns write
        mut r = xb(7, 0x49FFC841C6002D) // dec r8 ; mov byte [r8], 45
        mut r = xb(6, 0x4889EA4C29C2)   // write: mov rdx, rbp ; sub rdx, r8
        mut r = xb(3, 0x4C89C6)         // mov rsi, r8
        mut r = xb(5, 0xBF01000000)     // mov edi, 1
        mut r = x64_syscall(SYS_WRITE)          // write
        mut r = xb(5, 0x4889EC5DC3)     // mov rsp, rbp ; pop rbp ; ret
    }
    if g_rt_str == 1 {
        mut g_rt_str_off = g_code_pos
        mut r = lt_pseudo("rt.print_str", 1)
        // the string at rdi and, when rsi is 1, a newline, with one
        // writev (see a64_runtime)
        mut r = xb(3, 0x4889F8)         // mov rax, rdi
        mut r = xb(5, 0x8038007405)     // scan: cmp byte [rax], 0 ; je end
        mut r = xb(5, 0x48FFC0EBF6)     // inc rax ; jmp scan
        mut r = xb(3, 0x4829F8)         // end: sub rax, rdi
        mut r = xb(4, 0x4883EC30)       // sub rsp, 48
        mut r = xb(4, 0x48893C24)       // mov [rsp], rdi
        mut r = xb(5, 0x4889442408)     // mov [rsp + 8], rax
        mut r = xb(5, 0xC64424200A)     // mov byte [rsp + 32], 10
        mut r = xb(5, 0x488D442420)     // lea rax, [rsp + 32]
        mut r = xb(5, 0x4889442410)     // mov [rsp + 16], rax
        mut r = xb(5, 0x48C7442418)     // mov qword [rsp + 24], 1
        mut r = code32(1)
        mut r = xb(5, 0xBA01000000)     // mov edx, 1
        mut r = xb(5, 0x4885F67405)     // test rsi, rsi ; jz one
        mut r = xb(5, 0xBA02000000)     // mov edx, 2
        mut r = xb(3, 0x4889E6)         // one: mov rsi, rsp
        mut r = xb(5, 0xBF01000000)     // mov edi, 1
        mut r = x64_syscall(SYS_WRITEV)         // writev
        mut r = xb(5, 0x4883C430C3)     // add rsp, 48 ; ret
    }
    if g_rt_eq == 1 {
        mut g_rt_eq_off = g_code_pos
        mut r = lt_pseudo("rt.str_eq", 1)
        // 1 if the zero-terminated strings at rdi and rsi are the same;
        // 0, the address of no string, is the same as 0 only.
        mut r = xb(5, 0x4839F7741A)     // cmp rdi, rsi ; je same
        mut r = xb(5, 0x4885FF741B)     // test rdi, rdi ; jz differ
        mut r = xb(5, 0x4885F67416)     // test rsi, rsi ; jz differ
        mut r = xb(4, 0x8A073A06)       // loop: mov al, [rdi] ; cmp al, [rsi]
        mut r = xb(2, 0x7510)           // jne differ
        mut r = xb(6, 0x48FFC748FFC6)   // inc rdi ; inc rsi
        mut r = xb(4, 0x84C075F0)       // test al, al ; jnz loop
        mut r = xb(6, 0xB801000000C3)   // same: mov eax, 1 ; ret
        mut r = xb(3, 0x31C0C3)         // differ: xor eax, eax ; ret
    }
    if g_rt_thr == 1 {
        // where a new thread starts, with its block in rdi (see
        // a64_runtime); FreeBSD leaves the stack 8 bytes below it
        mut g_rt_thr_off = g_code_pos
        mut r = lt_pseudo("rt.thread_start", 2)
        mut r = xb(4, 0x4883E4F0)       // and rsp, -16
        mut r = xb(2, 0x31ED)           // xor ebp, ebp
        mut r = xb(3, 0x4531E4)         // xor r12d, r12d
        mut r = code8(0x57)             // push rdi
        mut r = code8(0xE8)             // call rt.thread_main
        mut r = x64_rel32(rtl_sym_off(255))
        mut r = xb(2, 0xEBFE)           // jmp .
    }
    mut r = 0
}
