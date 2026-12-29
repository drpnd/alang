// DFVM assembler (selfhost/dfvm_as.al): machine code for aarch64.
// One of the files that dfvm_as.al takes in with import; its header says
// how they go together.

// === Machine code: aarch64 ===
//
// x0 and x1 hold operands, x9 to x14 are scratch, x19 points at the data,
// x29 is the frame pointer.  Every value on the DFVM stack takes 16 bytes
// of the machine stack, which keeps sp aligned as macOS requires.  x18 is
// never used: macOS reserves it.  x21 to x28 are never written here: a
// register function has its locals there (on x86-64 r13 to r15).

fn a64(w: i64) (r: i64)
{
    mut r = code32(w)
}

// Load the 64-bit constant v into register rd.
fn a64_imm(rd: i64, v: i64) (r: i64)
{
    let i: i64 = 0
    let chunk: i64 = 0
    let state: i64 = 0
    mut state = 0
    if v < 0 {
        if v >= -65536 {
            // movn rd, #(-v - 1)
            mut r = a64(0x92800000 | (((0 - v) - 1) << 5) | rd)
            mut state = 2
        }
    }
    if state == 0 {
        mut i = 0
        while i < 4 {
            mut chunk = (v >> (i * 16)) & 65535
            if chunk != 0 {
                if state == 0 {
                    // movz rd, #chunk, lsl #(16 * i)
                    mut r = a64(0xD2800000 | (i << 21) | (chunk << 5) | rd)
                    mut state = 1
                } else {
                    // movk rd, #chunk, lsl #(16 * i)
                    mut r = a64(0xF2800000 | (i << 21) | (chunk << 5) | rd)
                }
            }
            mut i = i + 1
        }
        if state == 0 {
            mut r = a64(0xD2800000 | rd)
        }
    }
    mut r = 0
}

// str x0, [sp, #-16]!
fn a64_push() (r: i64)
{
    mut r = a64(0xF81F0FE0)
}

// ldr x<rd>, [sp], #16
fn a64_pop(rd: i64) (r: i64)
{
    mut r = a64(0xF84107E0 | rd)
}

// Load x0 from a slot (store == 0) or store x0 into it (store == 1).
// Slot n is at x29 - 8 * (n + 1).
fn a64_slot(slot: i64, store: i64) (r: i64)
{
    let off: i64 = 0
    mut off = (slot + 1) * 8
    if off <= 256 {
        if store == 1 {
            // stur x0, [x29, #-off]
            mut r = a64(0xF8000000 | (((0 - off) & 511) << 12) | (29 << 5))
        } else {
            // ldur x0, [x29, #-off]
            mut r = a64(0xF8400000 | (((0 - off) & 511) << 12) | (29 << 5))
        }
    } else {
        // sub x9, x29, #off  (in two steps above 4095)
        mut r = a64(0xD1000000 | ((off & 4095) << 10) | (29 << 5) | 9)
        if off >= 4096 {
            mut r = a64(0xD1400000 | ((off >> 12) << 10) | (9 << 5) | 9)
        }
        if store == 1 {
            mut r = a64(0xF9000120)
        } else {
            mut r = a64(0xF9400120)
        }
    }
    mut r = 0
}

// Load x0 from a global (store == 0) or store x0 into it (store == 1).
fn a64_global(slot: i64, store: i64) (r: i64)
{
    if slot < 4096 {
        if store == 1 {
            // str x0, [x19, #8 * slot]
            mut r = a64(0xF9000260 | (slot << 10))
        } else {
            // ldr x0, [x19, #8 * slot]
            mut r = a64(0xF9400260 | (slot << 10))
        }
    } else {
        mut r = a64_imm(9, slot * 8)
        if store == 1 {
            // str x0, [x19, x9]
            mut r = a64(0xF8296A60)
        } else {
            // ldr x0, [x19, x9]
            mut r = a64(0xF8696A60)
        }
    }
    mut r = 0
}

// A branch of 26 bits (b: base 0x14000000, bl: base 0x94000000) to the
// code offset target.
fn a64_branch(base: i64, target: i64) (r: i64)
{
    let d: i64 = 0
    mut d = target - g_code_pos
    mut r = a64(base | ((d >> 2) & 67108863))
}

// cbz x0 (base 0xB4000000) or cbnz x0 (base 0xB5000000) to target, which
// must be within 1 MiB.
fn a64_cond_branch(base: i64, target: i64) (r: i64)
{
    let d: i64 = 0
    mut d = target - g_code_pos
    if g_emit == 1 {
        if d >= 1048576 {
            mut r = fail("the branch target is more than 1 MiB away")
        }
        if d < -1048576 {
            mut r = fail("the branch target is more than 1 MiB away")
        }
    }
    mut r = a64(base | (((d >> 2) & 524287) << 5))
}

// The address of the code at offset target, into x0.
fn a64_code_addr(target: i64) (r: i64)
{
    let d: i64 = 0
    // adr x0, . ; movz x9, #lo ; movk x9, #hi, lsl #16 ; add or sub
    mut d = target - g_code_pos
    mut r = a64(0x10000000)
    if d >= 0 {
        mut r = a64(0xD2800009 | ((d & 65535) << 5))
        mut r = a64(0xF2A00009 | (((d >> 16) & 65535) << 5))
        mut r = a64(0x8B090000)
    } else {
        mut d = 0 - d
        mut r = a64(0xD2800009 | ((d & 65535) << 5))
        mut r = a64(0xF2A00009 | (((d >> 16) & 65535) << 5))
        mut r = a64(0xCB090000)
    }
    mut r = 0
}

// === Coroutines ===
//
// A coroutine is a function written with .coro instead of .func.  It is
// stackless: what lives across a yield is kept in its frame, memory on
// the heap that coro_create (rt.coro_create in dfvm_rt.al) makes, and no
// machine stack survives a yield.  The frame:
//
//   +0   where to continue, 0 before the first resume
//   +8   the code address of the coroutine (its entry)
//   +16  1 when the coroutine has finished
//   +24  its result, or the value it yielded last
//   +32  why it waits: 0 it can run, 1 a full channel, 2 an empty one
//   +40  the channel it waits for
//   +48  two words for a scheduler (0 from coro_create, not written here)
//   +64  the port of its last yield_to
//   +72  its slots, the parameters first; then the number of values that
//        lay on its operand stack at the yield, and up to 16 of them
//
// The 8 bytes before the entry of a coroutine are its frame size (low
// half) and "CORO" (high half, 0x434F524F), which coro_create checks.
// To resume a coroutine is a plain call of its entry with x20 (r12) the
// frame: the entry copies the slots and the operand stack in from the
// frame and continues at +0.  A yield copies them out to the frame,
// stores where to continue and returns from that call.

// The number of slots of the function being read (0 while phase 1
// measures).
fn coro_slots() (r: i64)
{
    mut r = 0
    if g_emit == 1 {
        mut r = __mem_load(g_fn_slots + g_scope * 8)
        if r >= 65536 {
            mut r = fail("a coroutine has at most 65535 slots")
            mut r = 0
        }
    }
}

// 1 when the function being read is a coroutine.
fn is_coro() (r: i64)
{
    mut r = 0
    if g_scope > 0 {
        mut r = __mem_load(g_fn_coro + g_scope * 8)
    }
}

// The size of the frame of a coroutine with n slots.
fn coro_frame_size(n: i64) (r: i64)
{
    mut r = 72 + 8 * n + 8 + 8 * 16
}

// The end of a function: mov sp, x29 ; ldr x19, [sp, #16] ;
// ldp x29, x30, [sp], #32 ; ret
fn a64_epilogue() (r: i64)
{
    mut r = a64(0x910003BF)
    mut r = a64(0xF9400BF3)
    mut r = a64(0xA8C27BFD)
    mut r = a64(0xD65F03C0)
}

// The bytes a64_coro_save writes.
fn a64_coro_save_len() (r: i64)
{
    mut r = 28 * 4
}

// Suspend the coroutine (its value is at +24 already): copy the slots and
// the operand stack out to the frame, store where to continue and return
// to the side that resumed it.  The code goes on behind it when the
// coroutine is resumed.
fn a64_coro_save() (r: i64)
{
    let n: i64 = 0
    let frame: i64 = 0
    let at: i64 = 0
    mut at = g_code_pos
    mut n = coro_slots()
    mut frame = frame_size()
    // the slots: add x11, x20, #72 ; movz x10, #n ; sub x12, x29, #8 ;
    // loop: cbz x10, done ; ldr x9, [x12], #-8 ; str x9, [x11], #8 ;
    // sub x10, x10, #1 ; b loop ; done:
    mut r = a64(0x9101228B)
    mut r = a64(0xD280000A | (n << 5))
    mut r = a64(0xD10023AC)
    mut r = a64(0xB40000AA)
    mut r = a64(0xF85F8589)
    mut r = a64(0xF8008569)
    mut r = a64(0xD100054A)
    mut r = a64(0x17FFFFFC)
    // the operand stack, which starts at x29 - frame: sub x12, x29, #lo ;
    // sub x12, x12, #hi, lsl #12 ; mov x13, sp ; sub x10, x12, x13 ;
    // lsr x10, x10, #4 ; cmp x10, #16 ; b.ls ok ; brk #2 ;
    // ok: str x10, [x11], #8 ; loop: cbz x10, done ;
    // ldr x9, [x12, #-16]! ; str x9, [x11], #8 ; sub x10, x10, #1 ;
    // b loop ; done:
    mut r = a64(0xD10003AC | ((frame & 4095) << 10))
    mut r = a64(0xD140018C | (((frame >> 12) & 4095) << 10))
    mut r = a64(0x910003ED)
    mut r = a64(0xCB0D018A)
    mut r = a64(0xD344FD4A)
    mut r = a64(0xF100415F)
    mut r = a64(0x54000049)
    mut r = a64(0xD4200040)
    mut r = a64(0xF800856A)
    mut r = a64(0xB40000AA)
    mut r = a64(0xF85F0D89)
    mut r = a64(0xF8008569)
    mut r = a64(0xD100054A)
    mut r = a64(0x17FFFFFC)
    // adr x9, resumed ; str x9, [x20] ; return ; resumed:
    mut r = a64(0x100000C9)
    mut r = a64(0xF9000289)
    mut r = a64_epilogue()
    if g_code_pos - at != a64_coro_save_len() {
        mut r = fail("internal: the length of a64_coro_save")
    }
    mut r = 0
}

// The entry of a coroutine, behind the start of the function: the slots
// and the operand stack from the frame, then on at +0 (at the first
// resume, which finds 0 there, right here).
fn a64_coro_entry() (r: i64)
{
    let n: i64 = 0
    mut n = coro_slots()
    // add x11, x20, #72 ; movz x10, #n ; sub x12, x29, #8 ;
    // loop: cbz x10, done ; ldr x9, [x11], #8 ; str x9, [x12], #-8 ;
    // sub x10, x10, #1 ; b loop ; done:
    mut r = a64(0x9101228B)
    mut r = a64(0xD280000A | (n << 5))
    mut r = a64(0xD10023AC)
    mut r = a64(0xB40000AA)
    mut r = a64(0xF8408569)
    mut r = a64(0xF81F8589)
    mut r = a64(0xD100054A)
    mut r = a64(0x17FFFFFC)
    // ldr x10, [x11], #8 ; loop: cbz x10, done ; ldr x9, [x11], #8 ;
    // str x9, [sp, #-16]! ; sub x10, x10, #1 ; b loop ; done:
    mut r = a64(0xF840856A)
    mut r = a64(0xB40000AA)
    mut r = a64(0xF8408569)
    mut r = a64(0xF81F0FE9)
    mut r = a64(0xD100054A)
    mut r = a64(0x17FFFFFC)
    // ldr x9, [x20] ; cbz x9, start ; br x9 ; start:
    mut r = a64(0xF9400289)
    mut r = a64(0xB4000049)
    mut r = a64(0xD61F0120)
    mut r = 0
}

// coro_ret, and ret in a coroutine: the coroutine has finished with the
// value on top.  pop x0 ; str x0, [x20, #24] ; mov x9, #1 ;
// str x9, [x20, #16] ; return
fn a64_coro_end() (r: i64)
{
    mut r = a64_pop(0)
    mut r = a64(0xF9000E80)
    mut r = a64(0xD2800029)
    mut r = a64(0xF9000A89)
    mut r = a64_epilogue()
}

// The wait of a blocking channel builtin in a coroutine (kind 1 for a
// full channel, 2 for an empty one; the channel is at [sp + chan_off]):
// note why it waits, yield 0, and clear the note when it is resumed.
// The operand stack keeps the arguments across the yield.  8 + 28
// instructions.
fn a64_chan_wait(kind: i64, chan_off: i64) (r: i64)
{
    // mov x9, #kind ; str x9, [x20, #32] ; ldr x9, [sp, #chan_off] ;
    // str x9, [x20, #40] ; mov x0, #0 ; str x0, [x20, #24]
    mut r = a64(0xD2800009 | (kind << 5))
    mut r = a64(0xF9001289)
    mut r = a64(0xF94003E9 | ((chan_off / 8) << 10))
    mut r = a64(0xF9001689)
    mut r = a64(0xD2800000)
    mut r = a64(0xF9000E80)
    mut r = a64_coro_save()
    // str xzr, [x20, #32] ; str xzr, [x20, #40]
    mut r = a64(0xF900129F)
    mut r = a64(0xF900169F)
}

// The loop of chan_recv_b and chan_wait_recv in a coroutine, with the
// channel on top of the stack: yield (and wait) while rt.chan_can_recv
// gives -1.  It ends with the result of chan_can_recv in x0 and the
// channel still on the stack.
fn a64_chan_poll() (r: i64)
{
    let top: i64 = 0
    let out: i64 = 0
    mut top = g_code_pos
    mut r = a64(0xF94003E0)
    mut r = a64_push()
    mut r = a64_branch(0x94000000, rtl_function(95))
    mut r = a64(0x910043FF)
    mut r = a64(0xB100041F)
    mut out = g_code_pos + 4 + 8 * 4 + a64_coro_save_len() + 4
    mut r = a64_cond_branch(0x54000001, out)
    mut r = a64_chan_wait(2, 0)
    mut r = a64_branch(0x14000000, top)
    if g_code_pos != out {
        mut r = fail("internal: the length of a channel wait")
    }
}

// The loop of select in a coroutine, with the record of the select on
// top of the stack: wait while rt.select_try gives -1, with the kind 6
// and the record at +40 of the frame (dfvm_rt.al, "select").  It ends
// with the result of select_try in x0 and the record on the stack.
fn a64_select_poll() (r: i64)
{
    let top: i64 = 0
    let out: i64 = 0
    mut top = g_code_pos
    mut r = a64(0xF94003E0)
    mut r = a64_push()
    mut r = a64_branch(0x94000000, rtl_function(BI_SELECT_TRY))
    mut r = a64(0x910043FF)
    mut r = a64(0xB100041F)
    mut out = g_code_pos + 4 + 8 * 4 + a64_coro_save_len() + 4
    mut r = a64_cond_branch(0x54000001, out)
    mut r = a64_chan_wait(6, 0)
    mut r = a64_branch(0x14000000, top)
    if g_code_pos != out {
        mut r = fail("internal: the length of the wait of a select")
    }
}

// The builtins of coroutines that are machine code: coro_self,
// coro_switch, coro_create, yield_to and the blocking channel builtins;
// and alloca, which works on the stack too.  Returns 1 when g_a is one
// of them.  The other coroutine builtins are functions of the runtime
// written in alang (dfvm_rt.al).
fn a64_coro_builtin() (r: i64)
{
    let done: i64 = 0
    let top: i64 = 0
    let out: i64 = 0
    mut done = 0
    if g_a == BI_CORO_SELF {
        if g_b != 0 {
            mut r = fail("this builtin takes no arguments")
        }
        // str x20, [sp, #-16]!
        mut r = a64(0xF81F0FF4)
        mut done = 1
    }
    if g_a == BI_CORO_SWITCH {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // Run the coroutine c until its next yield or its end: a call of
        // its entry with x20 = c.  ldr x0, [sp] ; str x20, [sp, #-16]! ;
        // mov x20, x0 ; ldr x9, [x20, #8] ; blr x9 ; ldr x20, [sp], #16 ;
        // the result, 0: str xzr, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xF81F0FF4)
        mut r = a64(0xAA0003F4)
        mut r = a64(0xF9400689)
        mut r = a64(0xD63F0120)
        mut r = a64(0xF84107F4)
        mut r = a64(0xF90003FF)
        mut done = 1
    }
    if g_a == BI_CATCH_SET {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // catch_set(buf): x19 to x30, sp, the place behind this and d8 to
        // d15 into the 176 bytes at buf; 0, or the code that catch_jump
        // brings back here.  pop x0 ; stp x19, x20, [x0] ... stp x29,
        // x30, [x0, #80] ; mov x9, sp ; str x9, [x0, #96] ; adr x9, back ;
        // str x9, [x0, #104] ; stp d8, d9, [x0, #112] ... ; mov x0, #0 ;
        // back: push x0
        mut r = a64_pop(0)
        mut top = 0
        while top < 6 {
            mut r = a64(0xA9000000 | ((top * 2) << 15) | ((20 + top * 2) << 10) | (19 + top * 2))
            mut top = top + 1
        }
        mut r = a64(0x910003E9)
        mut r = a64(0xF9003009)
        mut r = a64(0x100000E9)
        mut r = a64(0xF9003409)
        mut top = 0
        while top < 4 {
            mut r = a64(0x6D000000 | ((14 + top * 2) << 15) | ((9 + top * 2) << 10) | (8 + top * 2))
            mut top = top + 1
        }
        mut r = a64(0xD2800000)
        mut r = a64_push()
        mut done = 1
    }
    if g_a == BI_CATCH_JUMP {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // catch_jump(buf, code): the registers of catch_set(buf) back, and
        // on behind it with code.  pop x1 ; pop x0 ; ldp x19, x20, [x0]
        // ... ; ldr x9, [x0, #96] ; mov sp, x9 ; ldp d8, d9, [x0, #112]
        // ... ; ldr x9, [x0, #104] ; mov x0, x1 ; br x9
        mut r = a64_pop(1)
        mut r = a64_pop(0)
        mut top = 0
        while top < 6 {
            mut r = a64(0xA9400000 | ((top * 2) << 15) | ((20 + top * 2) << 10) | (19 + top * 2))
            mut top = top + 1
        }
        mut r = a64(0xF9403009)
        mut r = a64(0x9100013F)
        mut top = 0
        while top < 4 {
            mut r = a64(0x6D400000 | ((14 + top * 2) << 15) | ((9 + top * 2) << 10) | (8 + top * 2))
            mut top = top + 1
        }
        mut r = a64(0xF9403409)
        mut r = a64(0xAA0103E0)
        mut r = a64(0xD61F0120)
        // never here: the result of the line
        mut r = a64_push()
        mut done = 1
    }
    if g_a == BI_YIELD_TO {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // yield_to(port, v): in a coroutine like yield v, with the port
        // at +64; its value is v.  pop x0 ; pop x1 ...
        mut r = a64_pop(0)
        mut r = a64_pop(1)
        if is_coro() == 1 {
            // str x1, [x20, #64] ; push v (the value of yield_to, kept
            // across the yield) ; str x0, [x20, #24] ; suspend
            mut r = a64(0xF9002281)
            mut r = a64_push()
            mut r = a64(0xF9000E80)
            mut r = a64_coro_save()
        } else {
            mut r = a64_push()
        }
        mut done = 1
    }
    if g_a == BI_CHAN_SEND_B {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        if is_coro() == 1 {
            // chan_send_b(c, v) in a coroutine: try chan_send until it
            // works, and wait while the channel is full.
            // loop: ldr x0, [sp, #16] ; push ; ldr x0, [sp, #16] ; push ;
            // bl rt.chan_send ; add sp, sp, #32 ; cbnz x0, done ;
            // wait ; b loop ; done: add sp, sp, #32 ; push
            mut top = g_code_pos
            mut r = a64(0xF9400BE0)
            mut r = a64_push()
            mut r = a64(0xF9400BE0)
            mut r = a64_push()
            mut r = a64_branch(0x94000000, rtl_function(18))
            mut r = a64(0x910083FF)
            mut out = g_code_pos + 4 + 8 * 4 + a64_coro_save_len() + 4
            mut r = a64_cond_branch(0xB5000000, out)
            mut r = a64_chan_wait(1, 16)
            mut r = a64_branch(0x14000000, top)
            if g_code_pos != out {
                mut r = fail("internal: the length of chan_send_b")
            }
            mut r = a64(0x910083FF)
            mut r = a64_push()
        } else {
            // a .func cannot wait (it has no frame to keep): chan_send
            mut r = a64_branch(0x94000000, rtl_function(18))
            mut r = a64(0x910083FF)
            mut r = a64_push()
        }
        mut done = 1
    }
    if g_a == BI_CHAN_RECV_B {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        if is_coro() == 1 {
            // chan_recv_b(c) in a coroutine: wait while the channel is
            // empty and not closed, then chan_recv.
            // loop: ldr x0, [sp] ; push ; bl rt.chan_can_recv ;
            // add sp, sp, #16 ; cmn x0, #1 ; b.ne ready ; wait ; b loop ;
            // ready: bl rt.chan_recv ; add sp, sp, #16 ; push
            mut r = a64_chan_poll()
        }
        // and in a .func, which cannot wait: chan_recv
        mut r = a64_branch(0x94000000, rtl_function(19))
        mut r = a64(0x910043FF)
        mut r = a64_push()
        mut done = 1
    }
    if g_a == BI_CHAN_WAIT_RECV {
        if is_coro() == 1 {
            // chan_wait_recv(c) in a coroutine: wait while the channel is
            // empty and not closed (the loop of chan_recv_b), then put
            // what chan_can_recv found in the place of c: str x0, [sp]
            if g_b != 1 {
                mut r = fail("this builtin takes 1 argument")
            }
            mut r = a64_chan_poll()
            mut r = a64(0xF90003E0)
            mut done = 1
        }
        // in a .func: rt.chan_wait_recv, which lets the thread sleep
    }
    if g_a == BI_SELECT {
        if is_coro() == 1 {
            // select(s) in a coroutine: wait while no arm can go, then put
            // the arm in the place of s: str x0, [sp]
            if g_b != 1 {
                mut r = fail("this builtin takes 1 argument")
            }
            mut r = a64_select_poll()
            mut r = a64(0xF90003E0)
            mut done = 1
        }
        // in a .func: rt.select, which lets the thread wait
    }
    if g_a == BI_IO_WAIT {
        if is_coro() == 1 {
            // io_wait(fd, events) in a coroutine: rt.io_ready polls the
            // descriptor without waiting; while it gives 0 it has noted
            // the wait at +32 and +40 of the frame, and the coroutine
            // yields 0 until the scheduler finds the descriptor ready.
            // loop: ldr x0, [sp, #16] ; push ; ldr x0, [sp, #16] ; push ;
            // bl rt.io_ready ; add sp, sp, #32 ; cbnz x0, done ;
            // mov x0, #0 ; str x0, [x20, #24] ; suspend ;
            // str xzr, [x20, #32] ; str xzr, [x20, #40] ; b loop ;
            // done: add sp, sp, #32 ; push
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            mut top = g_code_pos
            mut r = a64(0xF9400BE0)
            mut r = a64_push()
            mut r = a64(0xF9400BE0)
            mut r = a64_push()
            mut r = a64_branch(0x94000000, rtl_function(254))
            mut r = a64(0x910083FF)
            mut out = g_code_pos + 4 + 4 * 4 + a64_coro_save_len() + 4
            mut r = a64_cond_branch(0xB5000000, out)
            mut r = a64(0xD2800000)
            mut r = a64(0xF9000E80)
            mut r = a64_coro_save()
            mut r = a64(0xF900129F)
            mut r = a64(0xF900169F)
            mut r = a64_branch(0x14000000, top)
            if g_code_pos != out {
                mut r = fail("internal: the length of io_wait")
            }
            mut r = a64(0x910083FF)
            mut r = a64_push()
            mut done = 1
        }
        // in a .func: rt.io_wait, which lets the thread wait in poll
    }
    if g_a == BI_IO_WAIT_UNTIL {
        if is_coro() == 1 {
            // io_wait_until(fd, events, t) in a coroutine: as io_wait,
            // with rt.io_ready_until, whose 65536 (t has come) becomes 0.
            // loop: three times ldr x0, [sp, #32] ; push ;
            // bl rt.io_ready_until ; add sp, sp, #48 ; cbnz x0, done ;
            // mov x0, #0 ; str x0, [x20, #24] ; suspend ;
            // str xzr, [x20, #32] ; str xzr, [x20, #40] ; b loop ;
            // done: add sp, sp, #48 ; cmp x0, #65536 ;
            // csel x0, xzr, x0, eq ; push
            if g_b != 3 {
                mut r = fail("this builtin takes 3 arguments")
            }
            mut top = g_code_pos
            mut r = a64(0xF94013E0)
            mut r = a64_push()
            mut r = a64(0xF94013E0)
            mut r = a64_push()
            mut r = a64(0xF94013E0)
            mut r = a64_push()
            mut r = a64_branch(0x94000000, rtl_function(252))
            mut r = a64(0x9100C3FF)
            mut out = g_code_pos + 4 + 4 * 4 + a64_coro_save_len() + 4
            mut r = a64_cond_branch(0xB5000000, out)
            mut r = a64(0xD2800000)
            mut r = a64(0xF9000E80)
            mut r = a64_coro_save()
            mut r = a64(0xF900129F)
            mut r = a64(0xF900169F)
            mut r = a64_branch(0x14000000, top)
            if g_code_pos != out {
                mut r = fail("internal: the length of io_wait_until")
            }
            mut r = a64(0x9100C3FF)
            mut r = a64(0xF140401F)
            mut r = a64(0x9A8003E0)
            mut r = a64_push()
            mut done = 1
        }
        // in a .func: rt.io_wait_until, which lets the thread wait in poll
    }
    if g_a == BI_ALLOCA {
        // alloca: memory below the stack, which the function gives back
        // when it returns.  Values that lie on the stack at this point
        // would end up above that memory, so a program calls alloca with
        // nothing else on the stack.  A coroutine has no stack that
        // lives across a yield.
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        if is_coro() == 1 {
            mut r = fail("alloca cannot be used in a coroutine")
        }
        // pop x0 ; add x0, x0, #15 ; and x0, x0, #-16 ; sub sp, sp, x0 ;
        // mov x0, sp ; push
        mut r = a64_pop(0)
        mut r = a64(0x91003C00)
        mut r = a64(0x927CEC00)
        mut r = a64(0xCB2063FF)
        mut r = a64(0x910003E0)
        mut r = a64_push()
        mut done = 1
    }
    if g_a == BI_CORO_CREATE {
        if g_b == 0 {
            mut r = fail("coro_create takes the function of the coroutine and its arguments")
            mut g_b = 1
        }
        // rt.coro_create(the address of the last argument, the number of
        // arguments, 16 bytes a value)
        // mov x0, sp ; push
        mut r = a64(0x910003E0)
        mut r = a64_push()
        mut r = a64_imm(0, g_b - 1)
        mut r = a64_push()
        mut r = a64_imm(0, 16)
        mut r = a64_push()
        mut r = a64_branch(0x94000000, rtl_function(14))
        // add sp, sp, #48 ; add sp, sp, #(16 * count) ; push the coroutine
        mut r = a64(0x9100C3FF)
        mut r = a64(0x910003FF | ((g_b * 16) << 10))
        mut r = a64_push()
        mut done = 1
    }
    mut r = done
}

// The two-operand instructions: the operands are popped into x0 (first)
// and x1 (second), and x0 is pushed.  Written as: pop x1, load x0 from
// the top, operate, store x0 to the top.
fn a64_binary(op: i64) (r: i64)
{
    mut r = a64_pop(1)
    mut r = a64(0xF94003E0)
    if op == INS_I64_ADD { mut r = a64(0x8B010000) }
    if op == INS_I64_SUB { mut r = a64(0xCB010000) }
    if op == INS_I64_MUL { mut r = a64(0x9B017C00) }
    if op == INS_I64_DIV { mut r = a64(0x9AC10C00) }
    if op == INS_I64_REM {
        // sdiv x2, x0, x1 ; msub x0, x2, x1, x0
        mut r = a64(0x9AC10C02)
        mut r = a64(0x9B018040)
    }
    // udiv x0, x0, x1
    if op == INS_I64_DIV_U { mut r = a64(0x9AC10800) }
    if op == INS_I64_REM_U {
        // udiv x2, x0, x1 ; msub x0, x2, x1, x0
        mut r = a64(0x9AC10802)
        mut r = a64(0x9B018040)
    }
    if op >= INS_I64_EQ {
        if op <= INS_I64_LE_U {
            // cmp x0, x1 ; cset x0, <condition>
            mut r = a64(0xEB01001F)
            if op == INS_I64_EQ { mut r = a64(0x9A9F17E0) }
            if op == INS_I64_NE { mut r = a64(0x9A9F07E0) }
            if op == INS_I64_LT { mut r = a64(0x9A9FA7E0) }
            if op == INS_I64_LE { mut r = a64(0x9A9FC7E0) }
            if op == INS_I64_GT { mut r = a64(0x9A9FD7E0) }
            if op == INS_I64_GE { mut r = a64(0x9A9FB7E0) }
            // lo, ls: the unsigned comparisons
            if op == INS_I64_LT_U { mut r = a64(0x9A9F27E0) }
            if op == INS_I64_LE_U { mut r = a64(0x9A9F87E0) }
        }
    }
    if op == INS_I64_AND { mut r = a64(0x8A010000) }
    if op == INS_I64_OR { mut r = a64(0xAA010000) }
    if op == INS_I64_XOR { mut r = a64(0xCA010000) }
    if op == INS_I64_SHL { mut r = a64(0x9AC12000) }
    if op == INS_I64_SHR { mut r = a64(0x9AC12800) }
    if op == INS_I64_SHR_U { mut r = a64(0x9AC12400) }
    mut r = a64(0xF90003E0)
    mut r = 0
}

// call_builtin: a builtin is a routine that a64_runtime puts at the end
// of the code.  The print builtins take one argument, str_eq takes two.
// The float builtins that are machine code.  A float is the 64 bits of
// a double in a stack slot like any other value.  fadd, fsub, fmul and
// fdiv take two of them, f2i gives the whole number toward zero, i2f
// the float of a whole number.  flt, fle, fgt, fge and feq compare two of
// them and give 1 or 0; a NaN is not less, not greater and not equal.
// Returns 1 when the builtin in g_a is one of them, after writing its
// code.
fn a64_float_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a >= BI_FLT {
        if g_a <= BI_FEQ {
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            // ldr x1, [sp] ; ldr x0, [sp, #16] ; fmov d0, x0 ;
            // fmov d1, x1 ; fcmp d0, d1 ; cset x0, <condition> ;
            // add sp, sp, #16 ; str x0, [sp]
            mut r = a64(0xF94003E1)
            mut r = a64(0xF9400BE0)
            mut r = a64(0x9E670000)
            mut r = a64(0x9E670021)
            mut r = a64(0x1E612000)
            mut r = a64_k_cset(0, a64_fcond(g_a))
            mut r = a64(0x910043FF)
            mut r = a64(0xF90003E0)
            mut done = 1
        }
    }
    if g_a >= BI_FADD {
        if g_a <= BI_FDIV {
            if g_b != 2 {
                mut r = fail("this builtin takes 2 arguments")
            }
            // ldr x1, [sp] ; ldr x0, [sp, #16] ; fmov d0, x0 ; fmov d1, x1
            mut r = a64(0xF94003E1)
            mut r = a64(0xF9400BE0)
            mut r = a64(0x9E670000)
            mut r = a64(0x9E670021)
            // fadd, fsub, fmul or fdiv d0, d0, d1
            if g_a == BI_FADD { mut r = a64(0x1E612800) }
            if g_a == BI_FSUB { mut r = a64(0x1E613800) }
            if g_a == BI_FMUL { mut r = a64(0x1E610800) }
            if g_a == BI_FDIV { mut r = a64(0x1E611800) }
            // fmov x0, d0 ; add sp, sp, #16 ; str x0, [sp]
            mut r = a64(0x9E660000)
            mut r = a64(0x910043FF)
            mut r = a64(0xF90003E0)
            mut done = 1
        }
    }
    if g_a == BI_F2I {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; fmov d0, x0 ; fcvtzs x0, d0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0x9E670000)
        mut r = a64(0x9E780000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_I2F {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; scvtf d0, x0 ; fmov x0, d0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0x9E620000)
        mut r = a64(0x9E660000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_F32_ROUND {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // f32_round: the double rounded to the nearest float of 4 bytes.
        // ldr x0, [sp] ; fmov d0, x0 ; fcvt s0, d0 ; fcvt d0, s0 ;
        // fmov x0, d0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0x9E670000)
        mut r = a64(0x1E624000)
        mut r = a64(0x1E22C000)
        mut r = a64(0x9E660000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    mut r = done
}

// The memory builtins that are machine code.  os_release gives memory
// from os_alloc back to the kernel (munmap of the address and the size)
// and has the result of the system call, negative when it failed.  prefetch asks
// the processor to fetch the memory at an address before it is used; its
// result is 0.  mem_load_f32 and mem_load_bf16 read a float of 4 or 2
// bytes at an address and widen it to the 64 bits of a double (a bf16 is
// the upper half of a 4-byte float); mem_store_f32 narrows a double to 4
// bytes and stores them, with the result 0.  Returns 1 when the builtin
// in g_a is one of them, after writing its code.
fn a64_mem_builtin() (r: i64)
{
    let done: i64 = 0
    mut done = 0
    if g_a == BI_OS_RELEASE {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // ldr x1, [sp] ; ldr x0, [sp, #16] ; system call munmap
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE0)
        mut r = a64_syscall(SYS_MUNMAP)
        mut r = a64_sys_error()
        // add sp, sp, #16 ; str x0, [sp]
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_PREFETCH {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; prfm pldl1keep, [x0] ; str xzr, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xF9800000)
        mut r = a64(0xF90003FF)
        mut done = 1
    }
    if g_a >= BI_POPCOUNT && g_a <= BI_CTZ {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; the count ; str x0, [sp]
        mut r = a64(0xF94003E0)
        if g_a == BI_POPCOUNT {
            // fmov d0, x0 ; cnt v0.8b, v0.8b ; addv b0, v0.8b ; fmov w0, s0
            mut r = a64(0x9E670000)
            mut r = a64(0x0E205800)
            mut r = a64(0x0E31B800)
            mut r = a64(0x1E260000)
        } else {
            // rbit x0, x0 (ctz only) ; clz x0, x0
            if g_a == BI_CTZ { mut r = a64(0xDAC00000) }
            mut r = a64(0xDAC01000)
        }
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_MEM_LOAD_F32 {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; ldr s0, [x0] ; fcvt d0, s0 ; fmov x0, d0 ;
        // str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xBD400000)
        mut r = a64(0x1E22C000)
        mut r = a64(0x9E660000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_MEM_STORE_F32 {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // ldr x1, [sp] ; ldr x0, [sp, #16] ; fmov d0, x1 ; fcvt s0, d0 ;
        // str s0, [x0] ; add sp, sp, #16 ; str xzr, [sp]
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE0)
        mut r = a64(0x9E670020)
        mut r = a64(0x1E624000)
        mut r = a64(0xBD000000)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003FF)
        mut done = 1
    }
    if g_a == BI_MEM_LOAD_BF16 {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; ldrh w0, [x0] ; lsl w0, w0, #16 ; fmov s0, w0 ;
        // fcvt d0, s0 ; fmov x0, d0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0x79400000)
        mut r = a64(0x53103C00)
        mut r = a64(0x1E270000)
        mut r = a64(0x1E22C000)
        mut r = a64(0x9E660000)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    mut r = done
}

// The builtins 50 to 72: the system calls by name and the numbers of the
// target (see "The systems").  The arguments of the builtin are on the
// stack, the last one on top; the result replaces them.  It is negative
// when the call failed.  Returns 1 when g_a is one of them, after writing
// its code.
fn a64_os_builtin() (r: i64)
{
    let done: i64 = 0
    let i: i64 = 0
    let src: i64 = 0
    mut done = 0
    if g_a == BI_OS_POLL {
        if g_os == OS_LINUX {
            mut done = a64_ppoll()
        }
    }
    if done == 0 {
        if g_a == BI_OS_POLL {
            // os_poll(descriptors, count, milliseconds)
            mut r = oc_plain(SYS_POLL, 3)
            mut done = 2
        } else if os_call(g_a) == 1 {
            mut done = 2
        }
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
                // ldr x<i>, [sp, #16 * (arguments - 1 - src)]
                mut r = a64(0xF94003E0 | ((2 * (g_oc_args - 1 - src)) << 10) | i)
            } else {
                mut r = a64_imm(i, __mem_load(g_oc_val + i * 8))
            }
            mut i = i + 1
        }
        mut r = a64_syscall(g_oc_call)
        mut r = a64_sys_error()
        if g_oc_args > 1 {
            // add sp, sp, #16 * (arguments - 1)
            mut r = a64(0x910003FF | ((16 * (g_oc_args - 1)) << 10))
        }
        if g_oc_args == 0 {
            // push the result (thread_yield has no argument it replaces)
            mut r = a64_push()
        } else {
            // str x0, [sp]
            mut r = a64(0xF90003E0)
        }
        mut done = 1
    }
    if g_a == BI_OS_SET_NONBLOCK {
        // os_set_nonblock(fd): fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) |
        // O_NONBLOCK).  F_GETFL is 3 and F_SETFL is 4 on every system.
        if g_b != 1 {
            mut r = fail_count(1)
        }
        // ldr x0, [sp] ; mov x1, #3 ; mov x2, #0 ; fcntl
        mut r = a64(0xF94003E0)
        mut r = a64(0xD2800061)
        mut r = a64(0xD2800002)
        mut r = a64_syscall(SYS_FCNTL)
        mut r = a64_sys_error()
        // mov x9, #O_NONBLOCK ; orr x2, x0, x9 ; ldr x0, [sp] ;
        // mov x1, #4 ; fcntl ; str x0, [sp]
        mut r = a64(0xD2800009 | (os_value(3) << 5))
        mut r = a64(0xAA090002)
        mut r = a64(0xF94003E0)
        mut r = a64(0xD2800081)
        mut r = a64_syscall(SYS_FCNTL)
        mut r = a64_sys_error()
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_CLOCK_NS {
        // clock_ns(): the counter of the processor in nanoseconds, which
        // every aarch64 system lets a program read.  isb ;
        // mrs x0, cntvct_el0 ; mrs x1, cntfrq_el0 ; udiv x9, x0, x1 ;
        // msub x10, x9, x1, x0 ; mov x11, #1000000000 ; mul x9, x9, x11 ;
        // mul x10, x10, x11 ; udiv x10, x10, x1 ; add x0, x9, x10 ; push
        if g_b != 0 {
            mut r = fail_count(0)
        }
        mut r = a64(0xD5033FDF)
        mut r = a64(0xD53BE040)
        mut r = a64(0xD53BE001)
        mut r = a64(0x9AC10809)
        mut r = a64(0x9B01812A)
        mut r = a64(0xD299400B)
        mut r = a64(0xF2A7734B)
        mut r = a64(0x9B0B7D29)
        mut r = a64(0x9B0B7D4A)
        mut r = a64(0x9AC1094A)
        mut r = a64(0x8B0A0120)
        mut r = a64_push()
        mut done = 1
    }
    if os_number(g_a) == 1 {
        if g_b != 0 {
            mut r = fail_count(0)
        }
        mut r = a64_imm(0, __mem_load(g_oc_val))
        mut r = a64_push()
        mut done = 1
    }
    mut r = done
}

// os_poll for Linux on aarch64, which has ppoll only.  ppoll takes the
// time limit as the address of two numbers, seconds and nanoseconds (0
// for no limit), and a signal mask and its size behind it.  The two
// numbers are built on the stack from the milliseconds; a negative count
// of milliseconds is no limit, as for poll.
fn a64_ppoll() (r: i64)
{
    if g_b != 3 {
        mut r = fail_count(3)
    }
    mut r = a64(0xF94003E9)     // ldr x9, [sp]          milliseconds
    mut r = a64(0xF9400BE1)     // ldr x1, [sp, #16]     count
    mut r = a64(0xF94013E0)     // ldr x0, [sp, #32]     descriptors
    mut r = a64(0xD10043FF)     // sub sp, sp, #16
    mut r = a64(0xD2800002)     // mov x2, #0
    mut r = a64(0xB7F80129)     // tbnz x9, #63, call
    mut r = a64(0xD2807D0A)     // mov x10, #1000
    mut r = a64(0x9ACA092B)     // udiv x11, x9, x10     seconds
    mut r = a64(0x9B0AA56C)     // msub x12, x11, x10, x9
    mut r = a64(0xD288480D)     // mov x13, #0x4240
    mut r = a64(0xF2A001ED)     // movk x13, #0xF, lsl #16    1000000
    mut r = a64(0x9B0D7D8C)     // mul x12, x12, x13     nanoseconds
    mut r = a64(0xA90033EB)     // stp x11, x12, [sp]
    mut r = a64(0x910003E2)     // mov x2, sp
    mut r = a64(0xD2800003)     // call: mov x3, #0
    mut r = a64(0xD2800104)     // mov x4, #8
    mut r = a64_syscall(SYS_POLL)
    mut r = a64(0x9100C3FF)     // add sp, sp, #48
    mut r = a64(0xF90003E0)     // str x0, [sp]
    mut r = 1
}

// === Threads and atomics ===
//
// The builtins 80 to 99 let a program use several processors: atomic
// memory (80 to 85), threads (86 to 89), the number of processors (90),
// and two builtins for the runtime written in alang: thread_start (98)
// and rt_data (99).  What each one does is in dfvm/ASSEMBLY.md.
//
// A thread is started with the address b of a block of 64 bytes at the
// top of its stack (the runtime, dfvm_rt.al, makes both): +0 the
// function, +8 its argument, +16 a word the thread waits on, +24 the
// next idle thread, +40 the start of the stack memory.  The new thread
// begins at the place written at g_rt_thr_off with b in x0 (rdi) and its
// stack pointer at b; that place calls rt.thread_main(b), which runs the
// function and never returns.  A thread is never ended: when its function
// returns it waits for the next one (macOS does not let a thread that it
// did not start through its C library end itself).  How a thread starts:
//   macOS     a Mach message thread_create_running to the kernel, sent
//             with mach_msg2 as a call of the kernel (the plain mach_msg
//             call is refused for it), with the registers of the thread;
//             the thread port in the answer is given back at once
//   Linux     clone with the flags of a thread; the new thread goes on
//             behind the system call with x0 (rax) 0 and the stack b
//   FreeBSD   thr_new with a struct thr_param: the function, b, the stack
//
// Every thread loads x19 (rbx) in each function it calls, like the main
// program, and starts with x20 (r12), the running coroutine, at 0.

// The offset of the data of the runtime (rt_data) from the start of the
// data: behind the globals and the strings, on a multiple of 8 bytes.
fn rt_data_off() (r: i64)
{
    mut r = g_glob_n * 8 + ((g_strs_size + 7) / 8) * 8
}

// The size of the data of the runtime: the runtime keeps its lists of
// threads there (see dfvm_rt.al).
fn rt_data_size() (r: i64)
{
    mut r = 1024
}

// The builtins 80 to 99 that are machine code (the others are in
// os_call_thread and dfvm_rt.al).  Returns 1 when g_a is one of them,
// after writing its code.
fn a64_par_builtin() (r: i64)
{
    let done: i64 = 0
    let mib: i64 = 0
    mut done = 0
    if g_a == BI_ATOMIC_LOAD {
        // atomic_load(address): ldr x0, [sp] ; ldar x0, [x0] ; str x0, [sp]
        if g_b != 1 { mut r = fail_count(1) }
        mut r = a64(0xF94003E0)
        mut r = a64(0xC8DFFC00)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_ATOMIC_STORE {
        // atomic_store(address, value): ldr x1, [sp] ; ldr x0, [sp, #16] ;
        // stlr x1, [x0] ; add sp, sp, #16 ; str xzr, [sp]
        if g_b != 2 { mut r = fail_count(2) }
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE0)
        mut r = a64(0xC89FFC01)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003FF)
        mut done = 1
    }
    if g_a == BI_ATOMIC_ADD {
        // atomic_add(address, value), the old value:
        // ldr x1, [sp] ; ldr x2, [sp, #16] ; loop: ldaxr x0, [x2] ;
        // add x3, x0, x1 ; stlxr w4, x3, [x2] ; cbnz w4, loop ;
        // add sp, sp, #16 ; str x0, [sp]
        if g_b != 2 { mut r = fail_count(2) }
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE2)
        mut r = a64(0xC85FFC40)
        mut r = a64(0x8B010003)
        mut r = a64(0xC804FC43)
        mut r = a64(0x35FFFFA4)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_ATOMIC_CAS {
        // atomic_cas(address, expected, new), the old value:
        // ldr x2, [sp] ; ldr x1, [sp, #16] ; ldr x3, [sp, #32] ;
        // loop: ldaxr x0, [x3] ; cmp x0, x1 ; b.ne differ ;
        // stlxr w4, x2, [x3] ; cbnz w4, loop ; differ: clrex ;
        // add sp, sp, #32 ; str x0, [sp]
        if g_b != 3 { mut r = fail_count(3) }
        mut r = a64(0xF94003E2)
        mut r = a64(0xF9400BE1)
        mut r = a64(0xF94013E3)
        mut r = a64(0xC85FFC60)
        mut r = a64(0xEB01001F)
        mut r = a64(0x54000061)
        mut r = a64(0xC804FC62)
        mut r = a64(0x35FFFF84)
        mut r = a64(0xD5033F5F)
        mut r = a64(0x910083FF)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_ATOMIC_SWAP {
        // atomic_swap(address, value), the old value:
        // ldr x1, [sp] ; ldr x2, [sp, #16] ; loop: ldaxr x0, [x2] ;
        // stlxr w4, x1, [x2] ; cbnz w4, loop ; add sp, sp, #16 ;
        // str x0, [sp]
        if g_b != 2 { mut r = fail_count(2) }
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE2)
        mut r = a64(0xC85FFC40)
        mut r = a64(0xC804FC41)
        mut r = a64(0x35FFFFC4)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if g_a == BI_FENCE {
        // fence(): dmb ish ; push 0
        if g_b != 0 { mut r = fail_count(0) }
        mut r = a64(0xD5033BBF)
        mut r = a64(0xF81F0FFF)
        mut done = 1
    }
    if g_a == BI_THREAD_WAKE {
        if g_os == OS_MACOS {
            // thread_wake(address, count) on macOS: ulock_wake(
            // UL_COMPARE_AND_WAIT, plus ULF_WAKE_ALL when count > 1,
            // address, 0).  ldr x9, [sp] ; ldr x1, [sp, #16] ;
            // mov x0, #1 ; mov x10, #0x101 ; cmp x9, #1 ;
            // csel x0, x10, x0, gt ; mov x2, #0 ; ulock_wake ;
            // add sp, sp, #16 ; str x0, [sp]
            if g_b != 2 { mut r = fail_count(2) }
            mut r = a64(0xF94003E9)
            mut r = a64(0xF9400BE1)
            mut r = a64(0xD2800020)
            mut r = a64(0xD280202A)
            mut r = a64(0xF100053F)
            mut r = a64(0x9A80C140)
            mut r = a64(0xD2800002)
            mut r = a64_syscall(SYS_WAKE)
            mut r = a64_sys_error()
            mut r = a64(0x910043FF)
            mut r = a64(0xF90003E0)
            mut done = 1
        }
    }
    if g_a == BI_CPU_COUNT {
        if g_b != 0 { mut r = fail_count(0) }
        if g_os == OS_LINUX {
            // cpu_count() on Linux: the bits set in the mask of
            // sched_getaffinity(0, 128, buffer), at least 1.
            mut r = a64(0xD10203FF)     // sub sp, sp, #128
            mut r = a64(0x910003E9)     // mov x9, sp
            mut r = a64(0x910203EA)     // add x10, sp, #128
            mut r = a64(0xA8817D3F)     // zero: stp xzr, xzr, [x9], #16
            mut r = a64(0xEB0A013F)     // cmp x9, x10
            mut r = a64(0x54FFFFC3)     // b.lo zero
            mut r = a64(0xD2800000)     // mov x0, #0
            mut r = a64(0xD2801001)     // mov x1, #128
            mut r = a64(0x910003E2)     // mov x2, sp
            mut r = a64_syscall(SYS_CPU_COUNT)
            mut r = a64(0xD280000B)     // mov x11, #0
            mut r = a64(0x910003E9)     // mov x9, sp
            mut r = a64(0xF840852C)     // word: ldr x12, [x9], #8
            mut r = a64(0xB40000AC)     // bit: cbz x12, next
            mut r = a64(0xD100058D)     // sub x13, x12, #1
            mut r = a64(0x8A0D018C)     // and x12, x12, x13
            mut r = a64(0x9100056B)     // add x11, x11, #1
            mut r = a64(0x17FFFFFC)     // b bit
            mut r = a64(0xEB0A013F)     // next: cmp x9, x10
            mut r = a64(0x54FFFF23)     // b.lo word
            mut r = a64(0x910203FF)     // add sp, sp, #128
            mut r = a64(0xF100057F)     // cmp x11, #1
            mut r = a64(0x9A9FA560)     // csinc x0, x11, xzr, ge
            mut r = a64_push()
        } else {
            // cpu_count() on macOS and FreeBSD: sysctl of hw.availcpu
            // (CTL_HW 6, 25) or hw.ncpu (6, 3), at least 1.  The name is
            // two 4-byte numbers at sp, the answer 4 bytes at sp + 8 and
            // its size at sp + 16.
            mut mib = 25
            if g_os == OS_FREEBSD {
                mut mib = 3
            }
            mut r = a64(0xD10083FF)     // sub sp, sp, #32
            mut r = a64_imm(9, 6 | (mib << 32))
            mut r = a64(0xF90003E9)     // str x9, [sp]
            mut r = a64(0xF90007FF)     // str xzr, [sp, #8]
            mut r = a64(0xD2800089)     // mov x9, #4
            mut r = a64(0xF9000BE9)     // str x9, [sp, #16]
            mut r = a64(0x910003E0)     // mov x0, sp
            mut r = a64(0xD2800041)     // mov x1, #2
            mut r = a64(0x910023E2)     // add x2, sp, #8
            mut r = a64(0x910043E3)     // add x3, sp, #16
            mut r = a64(0xD2800004)     // mov x4, #0
            mut r = a64(0xD2800005)     // mov x5, #0
            mut r = a64_syscall(SYS_CPU_COUNT)
            mut r = a64(0xB9400BE9)     // ldr w9, [sp, #8]
            if g_libc == 1 {
                mut r = a64(0xB6F80040) // tbz x0, #63, good
            } else {
                mut r = a64(0x54000043) // b.cc good (no error)
            }
            mut r = a64(0xD2800009)     // mov x9, #0
            mut r = a64(0xF100053F)     // good: cmp x9, #1
            mut r = a64(0x9A9FA520)     // csinc x0, x9, xzr, ge
            mut r = a64(0x910083FF)     // add sp, sp, #32
            mut r = a64_push()
        }
        mut done = 1
    }
    if g_a == BI_THREAD_START {
        if g_b != 1 { mut r = fail_count(1) }
        mut g_rt_thr = 1
        if g_libc == 1 {
            mut r = a64_thread_libc()
        } else if g_os == OS_MACOS { mut r = a64_thread_mac() }
        if g_os == OS_LINUX { mut r = a64_thread_linux() }
        if g_os == OS_FREEBSD { mut r = a64_thread_freebsd() }
        mut done = 1
    }
    if g_a == BI_RT_DATA {
        // rt_data(): the address of the data of the runtime, in a fixed
        // number of instructions (the offset is known in phase 2 only).
        // movz x0, #low ; movk x0, #high, lsl #16 ; add x0, x19, x0 ; push
        if g_b != 0 { mut r = fail_count(0) }
        mut g_rt_dat = 1
        mut r = a64(0xD2800000 | ((rt_data_off() & 65535) << 5))
        mut r = a64(0xF2A00000 | (((rt_data_off() >> 16) & 65535) << 5))
        mut r = a64(0x8B000260)
        mut r = a64_push()
        mut done = 1
    }
    mut r = done
}

// thread_start(b) on Linux: clone(CLONE_VM | CLONE_FS | CLONE_FILES |
// CLONE_SIGHAND | CLONE_THREAD | CLONE_SYSVSEM, b, 0, 0, 0).  The new
// thread has the registers of this one, x0 0 and its stack at b.  The
// result is the number of the new thread, or negative.
fn a64_thread_linux() (r: i64)
{
    mut r = a64(0xF94003E9)     // ldr x9, [sp]
    mut r = a64_imm(0, 0x50F00)
    mut r = a64(0xAA0903E1)     // mov x1, x9
    mut r = a64(0xD2800002)     // mov x2, #0
    mut r = a64(0xD2800003)     // mov x3, #0
    mut r = a64(0xD2800004)     // mov x4, #0
    mut r = a64_syscall(SYS_THREAD_START)
    mut r = a64(0xB5000060)     // cbnz x0, parent
    mut r = a64(0xAA0903E0)     // mov x0, x9
    mut r = a64_branch(0x14000000, g_rt_thr_off)
    mut r = a64(0xF90003E0)     // parent: str x0, [sp]
}

// thread_start(b) on FreeBSD: thr_new(param, 104) with a struct
// thr_param on the stack: +0 the function (where threads start), +8 its
// argument b, +16 the stack memory and +24 its size up to b; the rest 0.
// The result is 0, or negative.
fn a64_thread_freebsd() (r: i64)
{
    let i: i64 = 0
    mut r = a64_code_addr(g_rt_thr_off)
    mut r = a64(0xF94003E9)     // ldr x9, [sp]
    mut r = a64(0xD101C3FF)     // sub sp, sp, #112
    mut i = 0
    while i < 7 {
        // stp xzr, xzr, [sp, #16 * i]
        mut r = a64(0xA9007FFF | ((i * 2) << 15))
        mut i = i + 1
    }
    mut r = a64(0xA90027E0)     // stp x0, x9, [sp]
    mut r = a64(0xF940152A)     // ldr x10, [x9, #40]
    mut r = a64(0xCB0A012B)     // sub x11, x9, x10
    mut r = a64(0xA9012FEA)     // stp x10, x11, [sp, #16]
    mut r = a64(0x910003E0)     // mov x0, sp
    mut r = a64(0xD2800D01)     // mov x1, #104
    mut r = a64_syscall(SYS_THREAD_START)
    mut r = a64_sys_error()
    mut r = a64(0x9101C3FF)     // add sp, sp, #112
    mut r = a64(0xF90003E0)     // str x0, [sp]
}

// thread_start(b) on macOS: the Mach message thread_create_running (id
// 3412) to the task port, with the registers of the new thread
// (ARM_THREAD_STATE64: x0 = b, sp = b, pc = where threads start, the
// rest 0), sent and its answer received with mach_msg2 as a call of the
// kernel.  The message and the answer use 448 bytes at sp; sp + 472 keeps
// the result, sp + 480 b, sp + 488 the task port and sp + 492 the port for
// the answer.  The thread port in the answer is given back
// (mach_port_deallocate), the port for the answer destroyed
// (mach_port_mod_refs).  The result is 0, or the negative error.
fn a64_thread_mac() (r: i64)
{
    mut r = a64(0xF94003E9)     // ldr x9, [sp]
    mut r = a64(0xD10803FF)     // sub sp, sp, #512
    mut r = a64(0x910003EA)     // mov x10, sp
    mut r = a64(0x910503EB)     // add x11, sp, #320
    mut r = a64(0xA8817D5F)     // zero: stp xzr, xzr, [x10], #16
    mut r = a64(0xEB0B015F)     // cmp x10, x11
    mut r = a64(0x54FFFFC3)     // b.lo zero
    mut r = a64(0xF900F3E9)     // str x9, [sp, #480]
    mut r = a64_syscall(SYS_TASK_SELF)     // task_self
    mut r = a64(0xB9000BE0)     // str w0, [sp, #8]      remote port
    mut r = a64(0xB901EBE0)     // str w0, [sp, #488]
    mut r = a64_syscall(SYS_MACH_REPLY_PORT)     // mach_reply_port
    mut r = a64(0xB9000FE0)     // str w0, [sp, #12]     local port
    mut r = a64(0xB901EFE0)     // str w0, [sp, #492]
    // the header: bits COPY_SEND and MAKE_SEND_ONCE, size 312; no
    // voucher, id 3412; the NDR record; flavor 6 and count 68
    mut r = a64_imm(10, 0x13800001513)
    mut r = a64(0xF90003EA)     // str x10, [sp]
    mut r = a64_imm(10, 3412 << 32)
    mut r = a64(0xF9000BEA)     // str x10, [sp, #16]
    mut r = a64_imm(10, 1 << 32)
    mut r = a64(0xF9000FEA)     // str x10, [sp, #24]
    mut r = a64_imm(10, 6 | (68 << 32))
    mut r = a64(0xF90013EA)     // str x10, [sp, #32]
    // the registers: x0 at +40, sp at +288, pc at +296
    mut r = a64(0xF940F3E9)     // ldr x9, [sp, #480]
    mut r = a64(0xF90017E9)     // str x9, [sp, #40]
    mut r = a64(0xF90093E9)     // str x9, [sp, #288]
    mut r = a64_code_addr(g_rt_thr_off)
    mut r = a64(0xF90097E0)     // str x0, [sp, #296]
    // mach_msg2(message, SEND | RCV | KOBJECT_CALL, bits | size << 32,
    // remote | local << 32, voucher | id << 32, local << 32, 448, 0)
    mut r = a64(0x910003E0)     // mov x0, sp
    mut r = a64_imm(1, 0x200000003)
    mut r = a64(0xF94003E2)     // ldr x2, [sp]
    mut r = a64(0xF94007E3)     // ldr x3, [sp, #8]
    mut r = a64(0xF9400BE4)     // ldr x4, [sp, #16]
    mut r = a64(0xB9400FE5)     // ldr w5, [sp, #12]
    mut r = a64(0xD3607CA5)     // lsl x5, x5, #32
    mut r = a64(0xD2803806)     // mov x6, #448
    mut r = a64(0xD2800007)     // mov x7, #0
    mut r = a64_syscall(SYS_THREAD_START)
    mut r = a64(0xF900EFE0)     // str x0, [sp, #472]
    mut r = a64(0xB5000140)     // cbnz x0, ports
    mut r = a64(0xB94003EA)     // ldr w10, [sp]
    mut r = a64(0x37F8008A)     // tbnz w10, #31, thread
    mut r = a64(0xB94023EA)     // ldr w10, [sp, #32]     the error
    mut r = a64(0xF900EFEA)     // str x10, [sp, #472]
    mut r = a64(0x14000005)     // b ports
    mut r = a64(0xB941EBE0)     // thread: ldr w0, [sp, #488]
    mut r = a64(0xB9401FE1)     // ldr w1, [sp, #28]      the thread port
    mut r = a64_syscall(SYS_MACH_PORT_DEALLOCATE)     // mach_port_deallocate
    // ports: mach_port_mod_refs(task, local, RECEIVE, -1)
    mut r = a64(0xB941EBE0)     // ldr w0, [sp, #488]
    mut r = a64(0xB941EFE1)     // ldr w1, [sp, #492]
    mut r = a64(0xD2800022)     // mov x2, #1
    mut r = a64(0x92800003)     // mov x3, #-1
    mut r = a64_syscall(SYS_MACH_PORT_MOD_REFS)
    mut r = a64(0xF940EFE0)     // ldr x0, [sp, #472]
    mut r = a64(0xCB0003E0)     // neg x0, x0
    mut r = a64(0x910803FF)     // add sp, sp, #512
    mut r = a64(0xF90003E0)     // str x0, [sp]
}

fn a64_builtin() (r: i64)
{
    let ok: i64 = 0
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
        // runtime.  bl ; add sp, sp, #(16 * arguments) ; push the result
        mut r = a64_branch(0x94000000, rtl_target())
        mut r = a64(0x910003FF | ((g_b * 16) << 10))
        mut r = a64_push()
    } else if ok == 4 {
        // os_alloc: mmap(0, size, read + write, private + anonymous, -1,
        // 0)
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x1, [sp] ; mov x0, #0 ; mov x2, #3 ; mov x3, #flags ;
        // mov x4, #-1 ; mov x5, #0 ; system call ; str x0, [sp]
        mut r = a64(0xF94003E1)
        mut r = a64(0xD2800000)
        mut r = a64(0xD2800062)
        mut r = a64(0xD2800003 | (os_value(1) << 5))
        mut r = a64(0x92800004)
        mut r = a64(0xD2800005)
        mut r = a64_syscall(SYS_MMAP)
        mut r = a64_sys_error()
        mut r = a64(0xF90003E0)
    } else if ok == 3 {
        if g_b != 2 {
            mut r = fail("this builtin takes 2 arguments")
        }
        // ldr x1, [sp] ; ldr x0, [sp, #16] ; bl str_eq ;
        // add sp, sp, #16 ; str x0, [sp]
        mut r = a64(0xF94003E1)
        mut r = a64(0xF9400BE0)
        mut g_rt_eq = 1
        mut r = a64_branch(0x94000000, g_rt_eq_off)
        mut r = a64(0x910043FF)
        mut r = a64(0xF90003E0)
    } else {
        if g_b != 1 {
            mut r = fail("this builtin takes 1 argument")
        }
        // ldr x0, [sp] ; mov x1, #newline
        mut r = a64(0xF94003E0)
        if g_a == BI_PRINTLN_I64 { mut r = a64(0xD2800021) }
        if g_a == BI_PRINT_I64 { mut r = a64(0xD2800001) }
        if g_a == BI_PRINTLN_STR { mut r = a64(0xD2800021) }
        if g_a == BI_PRINT_STR { mut r = a64(0xD2800001) }
        if ok == 1 {
            mut g_rt_int = 1
            mut r = a64_branch(0x94000000, g_rt_int_off)
        } else {
            mut g_rt_str = 1
            mut r = a64_branch(0x94000000, g_rt_str_off)
        }
        // the result, 0, replaces the argument: str xzr, [sp]
        mut r = a64(0xF90003FF)
    }
    mut r = 0
}

// The memory instructions.  A load replaces the address on the stack by
// what it holds: a whole number widened to 64 bits (with the sign for
// the types i32, i16 and i8), or for f32 and bf16 the double of the
// float.  A store takes a value and, below it, the address; it writes the
// low bytes of a whole number, or the double rounded to a float of 4 or
// 2 bytes.  The offset in g_a is added to the address.
fn a64_memory(op: i64) (r: i64)
{
    let ty: i64 = 0
    mut ty = mem_type(op)
    if (op & 1) == 1 {
        // ldr x0, [sp]
        mut r = a64(0xF94003E0)
        if g_a != 0 {
            // add x0, x0, x1
            mut r = a64_imm(1, g_a)
            mut r = a64(0x8B010000)
        }
        // ldr x0, [x0] ; ldrb w0 ; ldrsw x0 ; ldr w0 ; ldrsh x0 ; ldrh w0 ;
        // ldrsb x0
        if ty == MT_I64 { mut r = a64(0xF9400000) }
        if ty == MT_U8 { mut r = a64(0x39400000) }
        if ty == MT_I32 { mut r = a64(0xB9800000) }
        if ty == MT_U32 { mut r = a64(0xB9400000) }
        if ty == MT_I16 { mut r = a64(0x79800000) }
        if ty == MT_U16 { mut r = a64(0x79400000) }
        if ty == MT_I8 { mut r = a64(0x39800000) }
        if ty == MT_F32 {
            // ldr s0, [x0] ; fcvt d0, s0 ; fmov x0, d0
            mut r = a64(0xBD400000)
            mut r = a64(0x1E22C000)
            mut r = a64(0x9E660000)
        }
        if ty == MT_BF16 {
            // ldrh w0, [x0] ; lsl w0, w0, #16 ; fmov s0, w0 ; fcvt d0, s0 ;
            // fmov x0, d0
            mut r = a64(0x79400000)
            mut r = a64(0x53103C00)
            mut r = a64(0x1E270000)
            mut r = a64(0x1E22C000)
            mut r = a64(0x9E660000)
        }
        // str x0, [sp]
        mut r = a64(0xF90003E0)
    } else {
        mut r = a64_pop(1)
        mut r = a64_pop(0)
        if g_a != 0 {
            // add x0, x0, x2
            mut r = a64_imm(2, g_a)
            mut r = a64(0x8B020000)
        }
        // str x1, [x0] ; strb w1 ; str w1 ; strh w1
        if ty == MT_I64 { mut r = a64(0xF9000001) }
        if ty == MT_U8 { mut r = a64(0x39000001) }
        if ty == MT_I32 { mut r = a64(0xB9000001) }
        if ty == MT_I16 { mut r = a64(0x79000001) }
        if ty >= 11 {
            // fmov d0, x1 ; fcvt s0, d0
            mut r = a64(0x9E670020)
            mut r = a64(0x1E624000)
        }
        if ty == MT_F32 {
            // str s0, [x0]
            mut r = a64(0xBD000000)
        }
        if ty == MT_BF16 {
            // The upper half of the float, rounded to nearest even; a NaN
            // keeps its sign and becomes a quiet NaN.  fmov w1, s0 ;
            // lsr w9, w1, #16 ; and w9, w9, #1 ; add w9, w9, w1 ;
            // mov w10, #0x7fff ; add w9, w9, w10 ; lsr w9, w9, #16 ;
            // lsr w10, w1, #16 ; orr w10, w10, #0x40 ; fcmp s0, s0 ;
            // csel w1, w10, w9, vs ; strh w1, [x0]
            mut r = a64(0x1E260001)
            mut r = a64(0x53107C29)
            mut r = a64(0x12000129)
            mut r = a64(0x0B010129)
            mut r = a64(0x528FFFEA)
            mut r = a64(0x0B0A0129)
            mut r = a64(0x53107D29)
            mut r = a64(0x53107C2A)
            mut r = a64(0x321A014A)
            mut r = a64(0x1E202000)
            mut r = a64(0x1A896141)
            mut r = a64(0x79000001)
        }
    }
    mut r = 0
}

// syscall N: the stack holds the call number and, above it, N arguments,
// the last one on top.  The arguments go to x0 to x5, the number to x16
// (macOS) or x8 (Linux, FreeBSD), and the result replaces them all.
//
// The result is negative when the call failed, on every system.  Linux
// leaves the negative error number in x0.  macOS and FreeBSD leave the
// positive error number there and set the carry flag, so the code negates
// x0 when the carry flag is set (a64_sys_error).
fn a64_syscall_ins() (r: i64)
{
    let i: i64 = 0
    let nr: i64 = 0
    mut i = 0
    while i < g_b {
        // ldr x<i>, [sp, #16 * (N - 1 - i)]
        mut r = a64(0xF94003E0 | ((2 * (g_b - 1 - i)) << 10) | i)
        mut i = i + 1
    }
    mut nr = 16
    if g_os != OS_MACOS {
        mut nr = 8
    }
    // ldr x<nr>, [sp, #16 * N]
    mut r = a64(0xF94003E0 | ((2 * g_b) << 10) | nr)
    if g_os == OS_MACOS {
        // svc #0x80
        mut r = a64(0xD4001001)
    } else {
        // svc #0
        mut r = a64(0xD4000001)
    }
    // also with the C library: this is the kernel's own call
    if os_carry() == 1 {
        // cneg x0, x0, cs
        mut r = a64(0xDA803400)
    }
    if g_b > 0 {
        // add sp, sp, #16 * N
        mut r = a64(0x910003FF | ((16 * g_b) << 10))
    }
    // str x0, [sp]
    mut r = a64(0xF90003E0)
    mut r = 0
}

// Write one instruction as aarch64 code.
fn a64_ins(op: i64) (r: i64)
{
    let off: i64 = 0
    let done: i64 = 0
    let k: i64 = 0
    mut done = 0
    if op == INS_PUSH_I64 {
        mut r = a64_imm(0, g_a)
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_PUSH_STR {
        // the string is in the data, after the globals
        mut off = g_glob_n * 8 + g_a
        if off < 4096 {
            // add x0, x19, #off
            mut r = a64(0x91000260 | (off << 10))
        } else {
            mut r = a64_imm(9, off)
            // add x0, x19, x9
            mut r = a64(0x8B090260)
        }
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_PUSH_NULL {
        // str xzr, [sp, #-16]!
        mut r = a64(0xF81F0FFF)
        mut done = 1
    }
    if op == INS_PUSH_FN {
        if g_ext >= 0 {
            mut r = nat_unsupported("push_fn of a function from another file")
        }
        if g_cext >= 0 {
            mut r = nat_unsupported("push_fn of a function of C")
        }
        mut r = a64_code_addr(g_a)
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_PUSH_LOCAL {
        mut r = a64_slot(g_a, 0)
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_POP_LOCAL {
        mut r = a64_pop(0)
        mut r = a64_slot(g_a, 1)
        mut done = 1
    }
    if op == INS_PUSH_GLOBAL {
        mut r = a64_global(g_a, 0)
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_POP_GLOBAL {
        mut r = a64_pop(0)
        mut r = a64_global(g_a, 1)
        mut done = 1
    }
    if op == INS_POP {
        // add sp, sp, #16
        mut r = a64(0x910043FF)
        mut done = 1
    }
    if op == INS_I64_NEG {
        // ldr x0, [sp] ; neg x0, x0 ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xCB0003E0)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if op == INS_I64_EQZ {
        // ldr x0, [sp] ; cmp x0, #0 ; cset x0, eq ; str x0, [sp]
        mut r = a64(0xF94003E0)
        mut r = a64(0xF100001F)
        mut r = a64(0x9A9F17E0)
        mut r = a64(0xF90003E0)
        mut done = 1
    }
    if op == INS_BR {
        mut r = a64_branch(0x14000000, g_a)
        mut done = 1
    }
    if op == INS_BR_IF {
        mut r = a64_pop(0)
        mut r = a64_cond_branch(0xB5000000, g_a)
        mut done = 1
    }
    if op == INS_BR_IFZ {
        mut r = a64_pop(0)
        mut r = a64_cond_branch(0xB4000000, g_a)
        mut done = 1
    }
    if op == INS_RET {
        // the result ; mov sp, x29 ; ldr x19, [sp, #16] ;
        // ldp x29, x30, [sp], #32 ; ret.  In a coroutine like coro_ret.
        if is_coro() == 1 {
            mut r = a64_coro_end()
        } else {
            mut r = a64_pop(0)
            mut r = a64_epilogue()
        }
        mut done = 1
    }
    if op == INS_RET2 {
        // ret2: two results, the first in x0 and the second in x1 (the
        // registers of a structure of two words in the C calling
        // convention).  pop x1 ; pop x0 ; the end of the function
        mut r = a64_pop(1)
        mut r = a64_pop(0)
        mut r = a64_epilogue()
        mut done = 1
    }
    if op == INS_PUSH_RET2 {
        // push_ret2: the second result of the call just made.
        // str x1, [sp, #-16]!
        mut r = a64(0xF81F0FE1)
        mut done = 1
    }
    if op == INS_RETN {
        // retn N: the words 1 to N in x0 to x(N-1); the end of the function
        mut k = g_a - 1
        while k >= 0 {
            mut r = a64_pop(k)
            mut k = k - 1
        }
        mut r = a64_epilogue()
        mut done = 1
    }
    if op == INS_PUSH_RETN {
        // push_retn K: str x(K-1), [sp, #-16]!
        mut r = a64(0xF81F0FE0 | (g_a - 1))
        mut done = 1
    }
    if op == INS_CALL {
        if g_cext >= 0 {
            mut r = a64_ccall(g_cext)
        } else {
        if g_ext >= 0 {
            mut r = reloc(1, g_ext)
            mut r = a64(0x94000000)
        } else {
            mut r = a64_branch(0x94000000, g_a)
        }
        // add sp, sp, #(16 * arguments) ; push the result
        mut r = a64(0x910003FF | ((g_b * 16) << 10))
        mut r = a64_push()
        }
        mut done = 1
    }
    if op == INS_CALL_BUILTIN {
        if a64_coro_builtin() == 0 {
            if a64_float_builtin() == 0 {
                if a64_mem_builtin() == 0 {
                    if a64_os_builtin() == 0 {
                        if a64_par_builtin() == 0 {
                            if a64_vk_builtin() == 0 {
                                mut r = a64_builtin()
                            }
                        }
                    }
                }
            }
        }
        mut done = 1
    }
    if op == INS_CALL_PTR {
        if g_b == 0 {
            mut r = fail("call_ptr counts the function value, so its count is at least 1")
            mut g_b = 1
        }
        // ldr x9, [sp, #(16 * (count - 1))] ; blr x9
        mut r = a64(0xF94003E9 | (((g_b - 1) * 2) << 10))
        mut r = a64(0xD63F0120)
        mut r = a64(0x910003FF | ((g_b * 16) << 10))
        mut r = a64_push()
        mut done = 1
    }
    if op == INS_YIELD {
        // yield: the value goes to the side that resumed the coroutine,
        // and that side continues.  In a function that is not a
        // coroutine nobody resumed it: the value is dropped.
        // pop x0 ; str x0, [x20, #24] ; suspend
        mut r = a64_pop(0)
        if is_coro() == 1 {
            mut r = a64(0xF9000E80)
            mut r = a64_coro_save()
        }
        mut done = 1
    }
    if op == INS_CORO_RET {
        // coro_ret: the coroutine finishes with this value.  In a
        // function that is not a coroutine it returns like ret.
        if is_coro() == 1 {
            mut r = a64_coro_end()
        } else {
            mut r = a64_pop(0)
            mut r = a64_epilogue()
        }
        mut done = 1
    }
    if op == INS_HALT {
        mut r = a64_exit(0)
        mut done = 1
    }
    if mem_type(op) >= 0 {
        mut r = a64_memory(op)
        mut done = 1
    }
    if op == INS_SYSCALL {
        mut r = a64_syscall_ins()
        mut done = 1
    }
    if done == 0 {
        mut r = a64_binary(op)
    }
    mut r = 0
}

// The system call "call" (a number of os_nr) with its arguments already
// in x0 to x5.  macOS: the number in x16, svc #0x80.  Linux and FreeBSD:
// the number in x8, svc #0.
fn a64_syscall(call: i64) (r: i64)
{
    let nr: i64 = 0
    mut nr = os_nr(call)
    if g_libc == 1 {
        // through the C library (see os_stub): str x30, [sp, #-16]! ;
        // bl the routine ; ldr x30, [sp], #16
        __mem_store(g_os_use + call * 8, 1)
        mut r = a64(0xF81F0FFE)
        mut r = a64_branch(0x94000000, __mem_load(g_os_off + call * 8))
        mut r = a64(0xF84107FE)
    } else if g_os == OS_MACOS {
        // mov x16, #number (negative for the Mach calls) ; svc #0x80
        mut r = a64_imm(16, nr)
        mut r = a64(0xD4001001)
        if call == 45 {
            // fork: the new process has x1 1 and gets 0, as fork of C
            // gives it.  b.cs over ; cbz x1, over ; mov x0, #0 ; over:
            mut r = a64(0x54000062)
            mut r = a64(0xB4000041)
            mut r = a64(0xD2800000)
        }
    } else {
        // mov x8, #number ; svc #0
        mut r = a64_imm(8, nr)
        mut r = a64(0xD4000001)
    }
    mut r = 0
}

// Behind a system call whose result is used: where the kernel reports a
// failure with the carry flag (os_carry), the positive error number in x0
// becomes negative.  cneg x0, x0, cs
fn a64_sys_error() (r: i64)
{
    if os_carry() == 1 {
        if g_libc == 0 {
            mut r = a64(0xDA803400)
        }
    }
    mut r = 0
}

// End the program.  with_x0 == 1: the status is in x0; 0: the status is 0.
fn a64_exit(with_x0: i64) (r: i64)
{
    if with_x0 == 0 {
        mut r = a64(0xD2800000)
    }
    mut r = a64_syscall(SYS_EXIT)
}

// The start of a function.
fn a64_func_begin() (r: i64)
{
    let frame: i64 = 0
    mut frame = frame_size()
    // stp x29, x30, [sp, #-32]! ; str x19, [sp, #16] ; mov x29, sp
    mut r = a64(0xA9BE7BFD)
    mut r = a64(0xF9000BF3)
    mut r = a64(0x910003FD)
    // adrp x19, data ; add x19, x19, #:lo12:data
    mut r = reloc(2, 0)
    mut r = a64(0x90000013)
    mut r = reloc(3, 0)
    mut r = a64(0x91000273)
    // sub sp, sp, #frame  (low 12 bits, then the bits above)
    mut r = a64(0xD10003FF | ((frame & 4095) << 10))
    mut r = a64(0xD14003FF | ((frame >> 12) << 10))
    // zero the slots: mov x9, sp ; loop: cmp x9, x29 ; b.hs done ;
    // stp xzr, xzr, [x9], #16 ; b loop
    mut r = a64(0x910003E9)
    mut r = a64(0xEB1D013F)
    mut r = a64(0x54000062)
    mut r = a64(0xA8817D3F)
    mut r = a64(0x17FFFFFD)
    mut r = 0
}

// "param": copy argument number index from the caller's stack into its
// slot.  The arguments lie above the saved registers, the last one lowest.
fn a64_param(index: i64) (r: i64)
{
    let np: i64 = 0
    let off: i64 = 0
    mut np = param_count()
    if np <= index {
        mut np = index + 1
    }
    mut off = 32 + 16 * (np - 1 - index)
    // ldr x0, [x29, #off]
    mut r = a64(0xF94003A0 | ((off / 8) << 10))
    mut r = a64_slot(index, 1)
    mut r = 0
}

// What the processor can do (macOS): the word g_cpu_glob among the
// globals gets 1 when the processor counts the bits of a register in one
// instruction (FEAT_CSSC: cnt x, x; the Apple processors from the M4
// on), which popcount then uses in place of the four instructions
// through a vector register (a64_k_builtin).  The system says so by
// name: sysctlbyname("hw.optional.arm.FEAT_CSSC", the 8 bytes at [sp],
// their length at [sp, #8], 0, 0), system call 274; when it does not
// know the name the bytes stay 0.  x0, x1 and x19 are kept.
fn a64_cpu_setup() (r: i64)
{
    if g_cpu_glob >= 0 {
        mut r = a64(0xD10143FF)         // sub sp, sp, #80
        mut r = a64(0xA90307E0)         // stp x0, x1, [sp, #48]
        mut r = a64(0xF90023F3)         // str x19, [sp, #64]
        // the name, 25 bytes and a 0, at [sp, #16]
        mut r = a64_imm(9, 0x6f6974706f2e7768)
        mut r = a64(0xF9000BE9)         // str x9, [sp, #16]
        mut r = a64_imm(9, 0x2e6d72612e6c616e)
        mut r = a64(0xF9000FE9)         // str x9, [sp, #24]
        mut r = a64_imm(9, 0x5353435f54414546)
        mut r = a64(0xF90013E9)         // str x9, [sp, #32]
        mut r = a64_imm(9, 0x43)
        mut r = a64(0xF90017E9)         // str x9, [sp, #40]
        mut r = a64(0xF90003FF)         // str xzr, [sp]
        mut r = a64_imm(9, 8)
        mut r = a64(0xF90007E9)         // str x9, [sp, #8]
        mut r = a64(0x910043E0)         // add x0, sp, #16
        mut r = a64_imm(1, 25)
        mut r = a64(0x910003E2)         // mov x2, sp
        mut r = a64(0x910023E3)         // add x3, sp, #8
        mut r = a64_imm(4, 0)
        mut r = a64_imm(5, 0)
        mut r = a64_imm(16, 274)
        mut r = a64(0xD4001001)         // svc #0x80
        mut r = a64(0xB94003E9)         // ldr w9, [sp]
        // adrp x19, data ; add x19, x19, #:lo12:data ; mov x8, #offset ;
        // add x10, x19, x8 ; str x9, [x10]
        mut r = reloc(2, 0)
        mut r = a64(0x90000013)
        mut r = reloc(3, 0)
        mut r = a64(0x91000273)
        mut r = a64_imm(8, g_cpu_glob * 8)
        mut r = a64(0x8B08026A)
        mut r = a64(0xF9000149)
        mut r = a64(0xF94023F3)         // ldr x19, [sp, #64]
        mut r = a64(0xA94307E0)         // ldp x0, x1, [sp, #48]
        mut r = a64(0x910143FF)         // add sp, sp, #80
    }
    mut r = 0
}

// The entry point, which calls main: _main on macOS (called like a C
// function with argc in x0 and argv in x1) and _start on Linux (argc and
// argv on the stack) and on FreeBSD (x0 holds the address of argc, and
// argv follows it there).  main gets argc and argv as its two parameters;
// a main with one parameter gets argc.
//
// For --run the entry point is a function without parameters that this
// program calls: argc and argv are constants in its code, and it returns
// the result of main.
fn a64_entry(main_off: i64, main_params: i64) (r: i64)
{
    let first: i64 = 0
    let second: i64 = 0
    let returns: i64 = 0
    mut first = 0
    mut second = 1
    if main_params == 1 {
        mut first = 1
        mut second = 0
    }
    mut returns = 0
    if g_os == OS_MACOS {
        mut returns = 1
    }
    if g_fmt == FMT_RUN {
        mut returns = 1
    }
    if returns == 1 {
        // stp x29, x30, [sp, #-32]! ; str x20, [sp, #16] ; mov x29, sp
        mut r = a64(0xA9BE7BFD)
        mut r = a64(0xF9000BF4)
        mut r = a64(0x910003FD)
        mut r = crash_setup_call()
        mut r = a64_cpu_setup()
    } else {
        // the handler of crashes first: it keeps x0 and x1
        mut r = crash_setup_call()
        if g_os == OS_FREEBSD {
            // add x1, x0, #8 ; ldr x0, [x0] ; mov x29, #0
            mut r = a64(0x91002001)
            mut r = a64(0xF9400000)
            mut r = a64(0xD280001D)
        } else {
            // ldr x0, [sp] ; add x1, sp, #8 ; mov x29, #0
            mut r = a64(0xF94003E0)
            mut r = a64(0x910023E1)
            mut r = a64(0xD280001D)
        }
    }
    // no coroutine is running: mov x20, #0
    mut r = a64(0xD2800014)
    if g_fmt == FMT_RUN {
        mut r = a64_imm(0, g_run_argc)
        mut r = a64_imm(1, g_run_argv)
    }
    mut r = a64(0xF81F0FE0 | first)
    mut r = a64(0xF81F0FE0 | second)
    mut r = a64_branch(0x94000000, main_off)
    // a profiled program reports here (the status of main stays in x0)
    mut r = prof_stop_call()
    if returns == 1 {
        // add sp, sp, #32 ; ldr x20, [sp, #16] ; ldp x29, x30, [sp], #32 ;
        // ret
        mut r = a64(0x910083FF)
        mut r = a64(0xF9400BF4)
        mut r = a64(0xA8C27BFD)
        mut r = a64(0xD65F03C0)
    } else {
        mut r = a64_exit(1)
    }
    mut r = 0
}

// The print routines, written once at the end of the code when used.
// Both take the value in x0 and 1 in x1 when a newline follows.
fn a64_runtime() (r: i64)
{
    if g_rt_int == 1 {
        mut g_rt_int_off = g_code_pos
        mut r = lt_pseudo("rt.print_int", 0)
        // Print the signed number x0 in decimal.  The digits are built
        // backwards from the end of a 32-byte buffer in the frame.
        mut r = a64(0xA9BD7BFD)     // stp x29, x30, [sp, #-48]!
        mut r = a64(0x910003FD)     // mov x29, sp
        mut r = a64(0x9100C3E9)     // add x9, sp, #48
        mut r = a64(0xB4000061)     // cbz x1, digits
        mut r = a64(0x5280014A)     // mov w10, #10
        mut r = a64(0x381FFD2A)     // strb w10, [x9, #-1]!
        mut r = a64(0xF100001F)     // digits: cmp x0, #0
        mut r = a64(0xDA80A40B)     // cneg x11, x0, lt
        mut r = a64(0xD280014C)     // mov x12, #10
        mut r = a64(0x9ACC096D)     // loop: udiv x13, x11, x12
        mut r = a64(0x9B0CADAE)     // msub x14, x13, x12, x11
        mut r = a64(0x1100C1CE)     // add w14, w14, #48
        mut r = a64(0x381FFD2E)     // strb w14, [x9, #-1]!
        mut r = a64(0xAA0D03EB)     // mov x11, x13
        mut r = a64(0xB5FFFF6B)     // cbnz x11, loop
        mut r = a64(0xF100001F)     // cmp x0, #0
        mut r = a64(0x5400006A)     // b.ge write
        mut r = a64(0x528005AA)     // mov w10, #45
        mut r = a64(0x381FFD2A)     // strb w10, [x9, #-1]!
        mut r = a64(0x9100C3E2)     // write: add x2, sp, #48
        mut r = a64(0xCB090042)     // sub x2, x2, x9
        mut r = a64(0xAA0903E1)     // mov x1, x9
        mut r = a64(0xD2800020)     // mov x0, #1
        mut r = a64_syscall(SYS_WRITE)
        mut r = a64(0xA8C37BFD)     // ldp x29, x30, [sp], #48
        mut r = a64(0xD65F03C0)     // ret
    }
    if g_rt_str == 1 {
        mut g_rt_str_off = g_code_pos
        mut r = lt_pseudo("rt.print_str", 1)
        // Print the zero-terminated string at x0, and a newline when x1
        // is 1, with one writev: the string and the newline in one
        // piece of output, also when threads print at the same time.
        // The two parts (address, size) and the newline are on the stack.
        mut r = a64(0xAA0103ED)     // mov x13, x1
        mut r = a64(0xAA0003E9)     // mov x9, x0
        mut r = a64(0x3840152A)     // scan: ldrb w10, [x9], #1
        mut r = a64(0x35FFFFEA)     // cbnz w10, scan
        mut r = a64(0xD1000529)     // sub x9, x9, #1
        mut r = a64(0xCB000122)     // sub x2, x9, x0
        mut r = a64(0xD100C3FF)     // sub sp, sp, #48
        mut r = a64(0xA9000BE0)     // stp x0, x2, [sp]
        mut r = a64(0x5280014A)     // mov w10, #10
        mut r = a64(0x390083EA)     // strb w10, [sp, #32]
        mut r = a64(0x910083EB)     // add x11, sp, #32
        mut r = a64(0xD280002C)     // mov x12, #1
        mut r = a64(0xA90133EB)     // stp x11, x12, [sp, #16]
        mut r = a64(0xF10001BF)     // cmp x13, #0
        mut r = a64(0x9A8C0582)     // cinc x2, x12, ne      parts
        mut r = a64(0x910003E1)     // mov x1, sp
        mut r = a64(0xD2800020)     // mov x0, #1
        mut r = a64_syscall(SYS_WRITEV)     // writev
        mut r = a64(0x9100C3FF)     // add sp, sp, #48
        mut r = a64(0xD65F03C0)     // ret
    }
    if g_rt_eq == 1 {
        mut g_rt_eq_off = g_code_pos
        mut r = lt_pseudo("rt.str_eq", 1)
        // 1 if the zero-terminated strings at x0 and x1 are the same; 0,
        // the address of no string, is the same as 0 only.
        mut r = a64(0xEB01001F)     // cmp x0, x1
        mut r = a64(0x54000100)     // b.eq same
        mut r = a64(0xB4000120)     // cbz x0, differ
        mut r = a64(0xB4000101)     // cbz x1, differ
        mut r = a64(0x38401409)     // loop: ldrb w9, [x0], #1
        mut r = a64(0x3840142A)     // ldrb w10, [x1], #1
        mut r = a64(0x6B0A013F)     // cmp w9, w10
        mut r = a64(0x54000081)     // b.ne differ
        mut r = a64(0x35FFFF89)     // cbnz w9, loop
        mut r = a64(0xD2800020)     // same: mov x0, #1
        mut r = a64(0xD65F03C0)     // ret
        mut r = a64(0xD2800000)     // differ: mov x0, #0
        mut r = a64(0xD65F03C0)     // ret
    }
    if g_rt_thr == 1 {
        // Where a new thread starts, with its block in x0 and the stack
        // pointer at it (see "Threads and atomics"): no frame, no
        // coroutine, then rt.thread_main(b), which does not return.
        mut g_rt_thr_off = g_code_pos
        mut r = lt_pseudo("rt.thread_start", 2)
        if g_libc == 1 {
            // started by pthread_create on a stack of its own: move to b
            mut r = a64(0x9100001F) // mov sp, x0
        }
        mut r = a64(0xD280001D)     // mov x29, #0
        mut r = a64(0xD280001E)     // mov x30, #0
        mut r = a64(0xD2800014)     // mov x20, #0
        mut r = a64_push()
        mut r = a64_branch(0x94000000, rtl_sym_off(255))
        mut r = a64(0x14000000)     // b .
    }
    if g_libc == 1 {
        // the functions of the .export lines, then the routines of the
        // system calls, which the code before them uses
        mut r = a64_exports()
        mut r = os_stubs()
    }
    mut r = 0
}

// === Calls through the C library ===
//
// With --libc (macOS) and for iOS (g_libc 1) the code makes no system
// call itself.  Apple supports its C library, libSystem, as the only way
// to the kernel, and an app for iOS has to go that way.  Each system call
// of os_nr becomes a call of a function of C, made by a small routine at
// the end of the code (os_stub), which the places that make the call
// reach with
//
//   str x30, [sp, #-16]! ; bl the routine ; ldr x30, [sp], #16
//
// The routine keeps x1 to x17 (a system call changes only x0 and x1, and
// the code around one may keep values in the others), calls the function
// and turns a failure, -1 and errno, into the negative error number, as
// the kernel gives it on Linux.  open and fcntl take a variable number of
// arguments, and Apple's calling convention for arm64 has those on the
// stack, 8 bytes each.  A thread starts with pthread_create and moves to
// the stack that the runtime made for it (a64_runtime).
//
// The functions of the .extern lines are functions of C as well
// (a64_ccall), and every .export line gives a function of C, NAME, that
// calls the function of alang (a64_export).  The types of a line say how
// each value goes (see "Functions of C" in dfvm/ASSEMBLY.md): whole
// numbers and strings in x0 to x7, floats in d0 to d7 (s0 to s7 for an
// f32), a slice as two whole numbers, the address and the length, the
// rest on the stack at their own size, and a result in x0 or d0 (a slice
// in x0 and x1).

// The function of C that makes system call "call" of os_nr, or 0 for the
// calls that os_stub writes in its own way.
fn os_cname(call: i64) (r: string)
{
    mut r = 0
    if call == SYS_READ { mut r = "read" }
    if call == SYS_WRITE { mut r = "write" }
    if call == SYS_OPEN { mut r = "open" }
    if call == SYS_CLOSE { mut r = "close" }
    if call == SYS_EXIT { mut r = "_exit" }
    if call == SYS_UNLINK { mut r = "unlink" }
    if call == SYS_MMAP { mut r = "mmap" }
    if call == SYS_MUNMAP { mut r = "munmap" }
    if call == SYS_MPROTECT { mut r = "mprotect" }
    if call == SYS_LSEEK { mut r = "lseek" }
    if call == SYS_SOCKET { mut r = "socket" }
    if call == SYS_BIND { mut r = "bind" }
    if call == SYS_LISTEN { mut r = "listen" }
    if call == SYS_ACCEPT { mut r = "accept" }
    if call == SYS_CONNECT { mut r = "connect" }
    if call == SYS_SENDTO { mut r = "sendto" }
    if call == SYS_RECVFROM { mut r = "recvfrom" }
    if call == SYS_SETSOCKOPT { mut r = "setsockopt" }
    if call == SYS_GETSOCKOPT { mut r = "getsockopt" }
    if call == SYS_POLL { mut r = "poll" }
    if call == SYS_FCNTL { mut r = "fcntl" }
    if call == SYS_CPU_COUNT { mut r = "sysctl" }
    if call == SYS_YIELD { mut r = "sched_yield" }
    if call == SYS_WRITEV { mut r = "writev" }
    if call == SYS_SOCKETPAIR { mut r = "socketpair" }
    if call == SYS_GETPEERNAME { mut r = "getpeername" }
    if call == SYS_GETTIMEOFDAY { mut r = "gettimeofday" }
    if call == SYS_GETENTROPY { mut r = "getentropy" }
    if call == SYS_FSYNC { mut r = "fsync" }
    if call == SYS_FTRUNCATE { mut r = "ftruncate" }
    if call == SYS_GETRUSAGE { mut r = "getrusage" }
    if call == SYS_FORK { mut r = "fork" }
    if call == SYS_EXECVE { mut r = "execve" }
    if call == SYS_WAIT4 { mut r = "wait4" }
    if call == SYS_DUP2 { mut r = "dup2" }
    if call == SYS_GETPID { mut r = "getpid" }
    if call == SYS_MKDIR { mut r = "mkdir" }
    if call == SYS_RENAME { mut r = "rename" }
    if call == SYS_RMDIR { mut r = "rmdir" }
    if call == SYS_GETDENTS { mut r = "__getdirentries64" }
    if call == SYS_FLOCK { mut r = "flock" }
    if call == SYS_KILL { mut r = "kill" }
    if call == SYS_SIGPROCMASK { mut r = "sigprocmask" }
    if call == SYS_SETITIMER { mut r = "setitimer" }
    if call == SYS_GETUID { mut r = "getuid" }
    if call == SYS_GETGID { mut r = "getgid" }
    if call == SYS_SETSID { mut r = "setsid" }
    if call == SYS_CHDIR { mut r = "chdir" }
    if call == SYS_GETRLIMIT { mut r = "getrlimit" }
    if call == SYS_IOCTL { mut r = "ioctl" }
    if call == SYS_LINK { mut r = "link" }
    if call == SYS_FSTAT { mut r = "fstat" }
    if call == SYS_UNMOUNT { mut r = "unmount" }
    if call == SYS_SHUTDOWN { mut r = "shutdown" }
    if call == SYS_SENDMSG { mut r = "sendmsg" }
    if call == SYS_RECVMSG { mut r = "recvmsg" }
    if call == SYS_PROC_INFO {
        mut r = "getpid"
        if g_os == OS_MACOS { mut r = "__proc_info" }
    }
}

// 1 when the function of C for system call "call" gives an int, 32 bits,
// and 0 when it gives 64 bits (a size or an address).
fn os_cint(call: i64) (r: i64)
{
    mut r = 1
    if call == SYS_READ { mut r = 0 }
    if call == SYS_WRITE { mut r = 0 }
    if call == SYS_MMAP { mut r = 0 }
    if call == SYS_LSEEK { mut r = 0 }
    if call == SYS_SENDTO { mut r = 0 }
    if call == SYS_RECVFROM { mut r = 0 }
    if call == SYS_WRITEV { mut r = 0 }
    if call == SYS_GETDENTS { mut r = 0 }
    if call == SYS_SENDMSG { mut r = 0 }
    if call == SYS_RECVMSG { mut r = 0 }
}

// The number of the function of C named by len bytes at the address
// name; the name is added on first use.
fn cx_index(name: string, len: i64) (r: i64)
{
    let i: i64 = 0
    let j: i64 = 0
    let same: i64 = 0
    let p: i64 = 0
    mut r = -1
    mut i = 0
    while i < g_cx_n {
        if __mem_load(g_cx_len + i * 8) == len {
            mut p = __mem_load(g_cx_ptr + i * 8)
            mut same = 1
            mut j = 0
            while j < len {
                if __byte_load(p, j) != __byte_load(name, j) {
                    mut same = 0
                }
                mut j = j + 1
            }
            if same == 1 {
                if r < 0 {
                    mut r = i
                }
            }
        }
        mut i = i + 1
    }
    if r < 0 {
        if g_cx_n >= 4096 {
            mut r = fail("too many functions of C (limit 4096)")
            mut r = 0
        } else {
            __mem_store(g_cx_ptr + g_cx_n * 8, name)
            __mem_store(g_cx_len + g_cx_n * 8, len)
            mut r = g_cx_n
            mut g_cx_n = g_cx_n + 1
        }
    }
}

// bl to the function of C named by len bytes at the address name, or by
// the string lit (a64_bl_c).
fn a64_bl_cx(name: string, len: i64) (r: i64)
{
    let k: i64 = 0
    mut k = cx_index(name, len)
    mut r = reloc(4, k)
    mut r = a64(0x94000000)
}

fn a64_bl_c(lit: string) (r: i64)
{
    mut r = a64_bl_cx(lit, str_len(lit))
}

// stp (load 0) or ldp (load 1) of the registers a and b, x registers
// (fp 0) or d registers (fp 1), at sp + off.
fn a64_pair(load: i64, fp: i64, a: i64, b: i64, off: i64) (r: i64)
{
    let base: i64 = 0
    mut base = 0xA9000000
    if fp == 1 {
        mut base = 0x6D000000
    }
    if load == 1 {
        mut base = base | 0x400000
    }
    mut r = a64(base | (((off / 8) & 127) << 15) | (b << 10) | (31 << 5) | a)
}

// Keep (load 0) or restore (load 1) x1 to x17 in the frame of a routine
// of os_stub: at sp + 16 to sp + 152.
fn a64_stub_regs(load: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < 8 {
        mut r = a64_pair(load, 0, 1 + 2 * i, 2 + 2 * i, 16 + 16 * i)
        mut i = i + 1
    }
    if load == 1 {
        // ldr x17, [sp, #144]
        mut r = a64(0xF9404BF1)
    } else {
        // str x17, [sp, #144]
        mut r = a64(0xF9004BF1)
    }
}

// The routine that makes system call "call" through the C library, with
// the arguments in x0 to x5 as for the kernel and the result in x0.
fn os_stub(call: i64) (r: i64)
{
    let name: string = 0
    let errno: i64 = 0
    // stp x29, x30, [sp, #-160]! ; mov x29, sp ; keep x1 to x17
    mut r = a64(0xA9B67BFD)
    mut r = a64(0x910003FD)
    mut r = a64_stub_regs(0)
    mut errno = 1
    if call == SYS_WAIT {
        // thread_wait: os_sync_wait_on_address(address, value, 4, 0) in
        // place of ulock_wait(UL_COMPARE_AND_WAIT, address, value, 0).
        // mov x0, x1 ; mov x1, x2 ; mov x2, #4 ; mov x3, #0
        mut r = a64(0xAA0103E0)
        mut r = a64(0xAA0203E1)
        mut r = a64(0xD2800082)
        mut r = a64(0xD2800003)
        mut r = a64_bl_c("os_sync_wait_on_address")
        // sxtw x0, w0
        mut r = a64(0x93407C00)
    }
    if call == SYS_WAKE {
        // thread_wake: os_sync_wake_by_address_any(address, 4, 0), or
        // _all when ulock_wake was asked to wake all (ULF_WAKE_ALL, 0x100,
        // in x0).  mov x9, x0 ; mov x0, x1 ; mov x1, #4 ; mov x2, #0 ;
        // tbnz x9, #8, all ; bl any ; b done ; all: bl all ; done:
        // sxtw x0, w0
        mut r = a64(0xAA0003E9)
        mut r = a64(0xAA0103E0)
        mut r = a64(0xD2800081)
        mut r = a64(0xD2800002)
        mut r = a64(0x37400069)
        mut r = a64_bl_c("os_sync_wake_by_address_any")
        mut r = a64(0x14000002)
        mut r = a64_bl_c("os_sync_wake_by_address_all")
        mut r = a64(0x93407C00)
    }
    if call == SYS_THREAD_START {
        // thread_start: pthread_create(x0 = where the thread is kept,
        // 0, x2 = where it starts, x3 = its block), which gives 0 or the
        // error number, then pthread_detach of the thread.
        // str x0, [sp, #152] ; bl pthread_create ; sxtw x0, w0 ;
        // neg x0, x0 ; cbnz x0, done ; ldr x0, [sp, #152] ; ldr x0, [x0] ;
        // bl pthread_detach ; mov x0, #0 ; done:
        mut r = a64(0xF9004FE0)
        mut r = a64_bl_c("pthread_create")
        mut r = a64(0x93407C00)
        mut r = a64(0xCB0003E0)
        mut r = a64(0xB50000A0)
        mut r = a64(0xF9404FE0)
        mut r = a64(0xF9400000)
        mut r = a64_bl_c("pthread_detach")
        mut r = a64(0xD2800000)
        mut errno = 0
    }
    if call != SYS_WAIT {
        if call != SYS_WAKE {
            if call != SYS_THREAD_START {
                mut name = os_cname(call)
                if name == 0 {
                    mut r = fail("internal: this system call has no function of C")
                    mut name = "abort"
                }
                if (call == SYS_OPEN) | (call == SYS_FCNTL) | (call == SYS_IOCTL) {
                    // the third argument is one of the variable part:
                    // sub sp, sp, #16 ; str x2, [sp] ; bl ; add sp, sp, #16
                    mut r = a64(0xD10043FF)
                    mut r = a64(0xF90003E2)
                    mut r = a64_bl_c(name)
                    mut r = a64(0x910043FF)
                } else {
                    mut r = a64_bl_c(name)
                }
                if os_cint(call) == 1 {
                    // sxtw x0, w0
                    mut r = a64(0x93407C00)
                }
            }
        }
    }
    if errno == 1 {
        // cmn x0, #1 ; b.ne done ; bl __error ; ldrsw x0, [x0] ;
        // neg x0, x0 ; done:
        mut r = a64(0xB100041F)
        mut r = a64(0x54000081)
        mut r = a64_bl_c("__error")
        mut r = a64(0xB9800000)
        mut r = a64(0xCB0003E0)
    }
    // restore x1 to x17 ; ldp x29, x30, [sp], #160 ; ret
    mut r = a64_stub_regs(1)
    mut r = a64(0xA8CA7BFD)
    mut r = a64(0xD65F03C0)
}

// The routines of os_stub that the code uses, at the end of the code.
fn os_stubs() (r: i64)
{
    let i: i64 = 0
    mut i = 1
    while i < SYS_COUNT {
        if __mem_load(g_os_use + i * 8) == 1 {
            __mem_store(g_os_off + i * 8, g_code_pos)
            mut r = os_stub(i)
        }
        mut i = i + 1
    }
    mut r = 0
}

// thread_start(b) with the C library: pthread_create(&thread, 0, where
// threads start, b) and pthread_detach (os_stub 26).  The result is 0,
// or the negative error number.
fn a64_thread_libc() (r: i64)
{
    mut r = a64_code_addr(g_rt_thr_off)
    mut r = a64(0xAA0003E2)     // mov x2, x0
    mut r = a64(0xF94003E3)     // ldr x3, [sp]          b
    mut r = a64(0xD10043FF)     // sub sp, sp, #16
    mut r = a64(0x910003E0)     // mov x0, sp
    mut r = a64(0xD2800001)     // mov x1, #0
    mut r = a64_syscall(SYS_THREAD_START)
    mut r = a64(0x910043FF)     // add sp, sp, #16
    mut r = a64(0xF90003E0)     // str x0, [sp]
}

// --- functions of C ---

// How a type of an .extern or .export line goes in the C calling
// convention: 1 in an x register (whole numbers, bool, string, and each
// half of a slice as an i64), 2 in a d register (f64), 3 in an s register
// (f32).
fn ctype_class(t: i64) (r: i64)
{
    mut r = 1
    if t == 10 { mut r = 2 }
    if t == 9 { mut r = 3 }
}

// The size of a value of type t on the stack.
fn ctype_size(t: i64) (r: i64)
{
    mut r = 8
    if t == 1 { mut r = 1 }
    if t == 2 { mut r = 1 }
    if t == 12 { mut r = 1 }
    if t == 3 { mut r = 2 }
    if t == 4 { mut r = 2 }
    if t == 5 { mut r = 4 }
    if t == 6 { mut r = 4 }
    if t == 9 { mut r = 4 }
}

// The place of the next value of type t (a whole number for each half of
// a slice): g_cc_reg is its register, or -1 when it goes on the stack at
// g_cc_stk.  Apple's arm64 convention puts a value on the stack at its
// own size and alignment, not in 8 bytes.  cc_start begins a list.
fn cc_start() (r: i64)
{
    mut g_cc_ngrn = 0
    mut g_cc_nsrn = 0
    mut g_cc_nsaa = 0
    mut r = 0
}

fn cc_place(t: i64) (r: i64)
{
    let sz: i64 = 0
    mut g_cc_reg = -1
    if ctype_class(t) >= 2 {
        if g_cc_nsrn < 8 {
            mut g_cc_reg = g_cc_nsrn
            mut g_cc_nsrn = g_cc_nsrn + 1
        }
    } else if g_cc_ngrn < 8 {
        mut g_cc_reg = g_cc_ngrn
        mut g_cc_ngrn = g_cc_ngrn + 1
    }
    if g_cc_reg < 0 {
        mut sz = ctype_size(t)
        mut g_cc_nsaa = ((g_cc_nsaa + sz - 1) / sz) * sz
        mut g_cc_stk = g_cc_nsaa
        mut g_cc_nsaa = g_cc_nsaa + sz
    }
    mut r = 0
}

// The type of part "part" of a value of type t: a slice is two i64.
fn ctype_part(t: i64) (r: i64)
{
    mut r = t
    if t > 16 { mut r = 7 }
}

// A whole number in w<rg> for C, cut to its type: Apple's convention has
// the caller widen a value below 32 bits to 32, and a bool is 0 or 1.
fn a64_cnarrow(t: i64, rg: i64) (r: i64)
{
    if t == 1 { mut r = a64(0x13001C00 | (rg << 5) | rg) }
    if t == 2 { mut r = a64(0x53001C00 | (rg << 5) | rg) }
    if t == 3 { mut r = a64(0x13003C00 | (rg << 5) | rg) }
    if t == 4 { mut r = a64(0x53003C00 | (rg << 5) | rg) }
    if t == 12 {
        // cmp x<rg>, #0 ; cset w<rg>, ne
        mut r = a64(0xF100001F | (rg << 5))
        mut r = a64(0x1A9F07E0 | rg)
    }
    mut r = 0
}

// Store register rg (w or x, or s or d for a float), the argument of
// type t, at sp + off among the arguments on the stack.
fn a64_cstore(t: i64, rg: i64, off: i64) (r: i64)
{
    let sz: i64 = 0
    mut sz = ctype_size(t)
    if sz == 1 { mut r = a64(0x390003E0 | (off << 10) | rg) }
    if sz == 2 { mut r = a64(0x790003E0 | ((off / 2) << 10) | rg) }
    if sz == 4 {
        if t == 9 {
            mut r = a64(0xBD0003E0 | ((off / 4) << 10) | rg)
        } else {
            mut r = a64(0xB90003E0 | ((off / 4) << 10) | rg)
        }
    }
    if sz == 8 {
        if t == 10 {
            mut r = a64(0xFD0003E0 | ((off / 8) << 10) | rg)
        } else {
            mut r = a64(0xF90003E0 | ((off / 8) << 10) | rg)
        }
    }
    mut r = 0
}

// One argument of a call of C: the slot at sp + off, of type t, to the
// place that cc_place gave it.  A value for the stack goes through x9 or
// d16.
fn a64_carg(t: i64, off: i64) (r: i64)
{
    let c: i64 = 0
    let rg: i64 = 0
    mut c = ctype_class(t)
    mut rg = g_cc_reg
    if rg < 0 {
        mut rg = 9
        if c >= 2 { mut rg = 16 }
    }
    if c >= 2 {
        // ldr d<rg>, [sp, #off] ; for an f32: fcvt s<rg>, d<rg>
        mut r = a64(0xFD4003E0 | ((off / 8) << 10) | rg)
        if c == 3 {
            mut r = a64(0x1E624000 | (rg << 5) | rg)
        }
    } else {
        // ldr x<rg>, [sp, #off]
        mut r = a64(0xF94003E0 | ((off / 8) << 10) | rg)
        mut r = a64_cnarrow(t, rg)
    }
    if g_cc_reg < 0 {
        mut r = a64_cstore(t, rg, g_cc_stk)
    }
    mut r = 0
}

// The string at x0, when it is not 0, copied into new memory of the
// program (rt.str_cat with an empty string, a zero word on the stack).
// cbz x0, done ; sub sp, sp, #48 ; str xzr, [sp, #32] ;
// str x0, [sp, #16] ; add x9, sp, #32 ; str x9, [sp] ; bl rt.str_cat ;
// add sp, sp, #48 ; done:
fn a64_str_copy() (r: i64)
{
    mut r = a64(0xB4000100)
    mut r = a64(0xD100C3FF)
    mut r = a64(0xF90013FF)
    mut r = a64(0xF9000BE0)
    mut r = a64(0x910083E9)
    mut r = a64(0xF90003E9)
    mut r = a64_branch(0x94000000, rtl_function(26))
    mut r = a64(0x9100C3FF)
}

// The result of a function of C, of type res, into x0 as a value of the
// program: whole numbers widened from their size, a float as the bits of
// a double, a string copied; a slice stays in x0 and x1 for push_ret2.
fn a64_cres(res: i64) (r: i64)
{
    if res == 0 { mut r = a64(0xD2800000) }
    if res == 1 { mut r = a64(0x93401C00) }
    if res == 2 { mut r = a64(0x53001C00) }
    if res == 3 { mut r = a64(0x93403C00) }
    if res == 4 { mut r = a64(0x53003C00) }
    if res == 5 { mut r = a64(0x93407C00) }
    if res == 6 { mut r = a64(0x2A0003E0) }
    if res == 9 {
        // fcvt d0, s0 ; fmov x0, d0
        mut r = a64(0x1E22C000)
        mut r = a64(0x9E660000)
    }
    if res == 10 { mut r = a64(0x9E660000) }
    if res == 12 {
        // uxtb w0, w0 ; cmp x0, #0 ; cset x0, ne
        mut r = a64(0x53001C00)
        mut r = a64(0xF100001F)
        mut r = a64(0x9A9F07E0)
    }
    if res == 13 { mut r = a64_str_copy() }
    mut r = 0
}

// call @NAME N of the function of .extern line h: a call of the function
// NAME of C.  The arguments are on the stack, the last one on top; room
// for those that go on the stack for C is made below them.
fn a64_ccall(h: i64) (r: i64)
{
    let par: i64 = 0
    let np: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    let j: i64 = 0
    let part: i64 = 0
    let parts: i64 = 0
    let size: i64 = 0
    mut par = __mem_load(g_wh_par + h * 8)
    mut np = __mem_load(g_wh_np + h * 8)
    if host_slots(par, np) != g_b {
        mut r = fail("the call does not give the arguments of the .extern line")
    }
    mut r = cc_start()
    mut i = 0
    while i < np {
        mut t = __byte_load(g_wh_types, par + i)
        mut r = cc_place(ctype_part(t))
        if t > 16 {
            mut r = cc_place(7)
        }
        mut i = i + 1
    }
    mut size = ((g_cc_nsaa + 15) / 16) * 16
    if size > 0 {
        // sub sp, sp, #size
        mut r = a64(0xD10003FF | (size << 10))
    }
    mut r = cc_start()
    mut j = 0
    mut i = 0
    while i < np {
        mut t = __byte_load(g_wh_types, par + i)
        mut parts = 1
        if t > 16 {
            mut parts = 2
        }
        mut part = 0
        while part < parts {
            mut r = cc_place(ctype_part(t))
            mut r = a64_carg(ctype_part(t), size + 16 * (g_b - 1 - j))
            mut j = j + 1
            mut part = part + 1
        }
        mut i = i + 1
    }
    mut r = a64_bl_cx(__mem_load(g_wh_name + h * 8), __mem_load(g_wh_len + h * 8))
    if size > 0 {
        // add sp, sp, #size
        mut r = a64(0x910003FF | (size << 10))
    }
    mut r = a64_cres(__mem_load(g_wh_res + h * 8))
    // add sp, sp, #(16 * arguments) ; push the result
    mut r = a64(0x910003FF | ((g_b * 16) << 10))
    mut r = a64_push()
}

// The value of type t that the C caller of a64_export gave at the place
// of cc_place, into x9 as a value of the program.  The registers x0 to
// x7 are kept at x29 + 160, d0 to d7 at x29 + 224, and the arguments on
// the stack start at x29 + 288.
fn a64_xarg(t: i64) (r: i64)
{
    let c: i64 = 0
    let off: i64 = 0
    let sz: i64 = 0
    mut c = ctype_class(t)
    if g_cc_reg >= 0 {
        if c == 1 {
            mut off = 160 + 8 * g_cc_reg
        } else {
            mut off = 224 + 8 * g_cc_reg
        }
        if c == 3 {
            // ldr s16, [x29, #off]
            mut r = a64(0xBD4003B0 | ((off / 4) << 10))
        } else {
            // ldr x9, [x29, #off]
            mut r = a64(0xF94003A9 | ((off / 8) << 10))
        }
        // widen a whole number from its size
        if t == 1 { mut r = a64(0x93401D29) }
        if t == 2 { mut r = a64(0x53001D29) }
        if t == 3 { mut r = a64(0x93403D29) }
        if t == 4 { mut r = a64(0x53003D29) }
        if t == 5 { mut r = a64(0x93407D29) }
        if t == 6 { mut r = a64(0x2A0903E9) }
    } else {
        mut off = 288 + g_cc_stk
        mut sz = ctype_size(t)
        // ldrsb x9 (i8), ldrb w9 (u8, bool), ldrsh x9, ldrh w9, ldrsw x9,
        // ldr w9, ldr s16 (f32) or ldr x9, at [x29, #off]
        if t == 1 { mut r = a64(0x398003A9 | (off << 10)) }
        if t == 2 { mut r = a64(0x394003A9 | (off << 10)) }
        if t == 12 { mut r = a64(0x394003A9 | (off << 10)) }
        if t == 3 { mut r = a64(0x798003A9 | ((off / 2) << 10)) }
        if t == 4 { mut r = a64(0x794003A9 | ((off / 2) << 10)) }
        if t == 5 { mut r = a64(0xB98003A9 | ((off / 4) << 10)) }
        if t == 6 { mut r = a64(0xB94003A9 | ((off / 4) << 10)) }
        if t == 9 { mut r = a64(0xBD4003B0 | ((off / 4) << 10)) }
        if sz == 8 { mut r = a64(0xF94003A9 | ((off / 8) << 10)) }
    }
    if c == 3 {
        // fcvt d16, s16 ; fmov x9, d16
        mut r = a64(0x1E22C210)
        mut r = a64(0x9E660209)
    }
    if t == 12 {
        // tst w9, #0xff ; cset x9, ne
        mut r = a64(0x72001D3F)
        mut r = a64(0x9A9F07E9)
    }
    if t == 13 {
        // mov x0, x9 ; copy the string ; mov x9, x0
        mut r = a64(0xAA0903E0)
        mut r = a64_str_copy()
        mut r = a64(0xAA0003E9)
    }
    mut r = 0
}

// The result of the function of alang in x0, of type res, as C wants it.
fn a64_xres(res: i64) (r: i64)
{
    if res == 1 { mut r = a64(0x13001C00) }
    if res == 2 { mut r = a64(0x53001C00) }
    if res == 3 { mut r = a64(0x13003C00) }
    if res == 4 { mut r = a64(0x53003C00) }
    if res == 9 {
        // fmov d0, x0 ; fcvt s0, d0
        mut r = a64(0x9E670000)
        mut r = a64(0x1E624000)
    }
    if res == 10 { mut r = a64(0x9E670000) }
    if res == 12 {
        // cmp x0, #0 ; cset w0, ne
        mut r = a64(0xF100001F)
        mut r = a64(0x1A9F07E0)
    }
    mut r = 0
}

// Keep (load 0) or restore (load 1) what C wants kept in the frame of
// a64_export: x19 to x28 at sp + 16, d8 to d15 at sp + 96.  With keep 2,
// also x0 to x7 at sp + 160 and d0 to d7 at sp + 224, the arguments.
fn a64_export_regs(load: i64, args: i64) (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < 5 {
        mut r = a64_pair(load, 0, 19 + 2 * i, 20 + 2 * i, 16 + 16 * i)
        mut i = i + 1
    }
    mut i = 0
    while i < 4 {
        mut r = a64_pair(load, 1, 8 + 2 * i, 9 + 2 * i, 96 + 16 * i)
        mut i = i + 1
    }
    if args == 1 {
        mut i = 0
        while i < 4 {
            mut r = a64_pair(load, 0, 2 * i, 2 * i + 1, 160 + 16 * i)
            mut r = a64_pair(load, 1, 2 * i, 2 * i + 1, 224 + 16 * i)
            mut i = i + 1
        }
    }
    mut r = 0
}

// The function NAME of C for .export line x: it keeps what C wants kept,
// runs with no coroutine (x20 0), pushes the arguments as values of the
// program, calls the function and gives its result back as C wants it.
fn a64_export(x: i64) (r: i64)
{
    let par: i64 = 0
    let np: i64 = 0
    let i: i64 = 0
    let t: i64 = 0
    let part: i64 = 0
    let parts: i64 = 0
    let idx: i64 = 0
    let f: i64 = 0
    let target: i64 = 0
    mut par = __mem_load(g_wx_par + x * 8)
    mut np = __mem_load(g_wx_np + x * 8)
    mut idx = __mem_load(g_wx_sym + x * 8)
    mut f = sym_find(2, 0, __mem_load(g_sym_ptr + idx * 8), __mem_load(g_sym_len + idx * 8))
    mut target = 0
    if f >= 0 {
        mut target = __mem_load(g_sym_val + f * 8)
    }
    // stp x29, x30, [sp, #-288]! ; mov x29, sp ; keep the registers ;
    // mov x20, #0
    mut r = a64(0xA9AE7BFD)
    mut r = a64(0x910003FD)
    mut r = a64_export_regs(0, 1)
    mut r = a64(0xD2800014)
    mut r = cc_start()
    mut i = 0
    while i < np {
        mut t = __byte_load(g_wh_types, par + i)
        mut parts = 1
        if t > 16 {
            mut parts = 2
        }
        mut part = 0
        while part < parts {
            mut r = cc_place(ctype_part(t))
            mut r = a64_xarg(ctype_part(t))
            // str x9, [sp, #-16]!
            mut r = a64(0xF81F0FE9)
            mut part = part + 1
        }
        mut i = i + 1
    }
    // bl the function ; mov sp, x29 ; the result
    mut r = a64_branch(0x94000000, target)
    mut r = a64(0x910003BF)
    mut r = a64_xres(__mem_load(g_wx_res + x * 8))
    // restore the registers ; ldp x29, x30, [sp], #288 ; ret
    mut r = a64_export_regs(1, 0)
    mut r = a64(0xA8D27BFD)
    mut r = a64(0xD65F03C0)
}

// The functions of the .export lines, at the end of the code.
fn a64_exports() (r: i64)
{
    let i: i64 = 0
    mut i = 0
    while i < g_wx_n {
        __mem_store(g_wx_off + i * 8, g_code_pos)
        mut r = a64_export(i)
        mut i = i + 1
    }
    mut r = 0
}
