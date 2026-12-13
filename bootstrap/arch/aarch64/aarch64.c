/*_
 * Copyright (c) 2022-2026 Hirochika Asai <asai@jar.jp>
 * All rights reserved.
 * MIT License
 */

#include "../../arch.h"
#include "../../ir.h"
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

/*======================================================================
 * AArch64 instruction encoding helpers
 *======================================================================*/

/* All AArch64 instructions are 32-bit, little-endian. */

/* Register file: X0-X28 usable for SSA values, X29=FP, X30=LR, X31=SP/XZR */
#define AARCH64_MAX_REGS 24

/*
 * Emit a 32-bit instruction (little-endian).
 */
/* Text buffer */
typedef struct {
    uint8_t *buf;
    size_t size;
    size_t cap;
} textbuf_t;

static int
tb_init(textbuf_t *tb)
{
    tb->cap = 256;
    tb->buf = malloc(tb->cap);
    if (!tb->buf) return -1;
    tb->size = 0;
    return 0;
}

static int
tb_ensure(textbuf_t *tb, size_t need)
{
    if (tb->size + need > tb->cap) {
        size_t nc = tb->cap;
        while (nc < tb->size + need) nc *= 2;
        uint8_t *nb = realloc(tb->buf, nc);
        if (!nb) return -1;
        tb->buf = nb;
        tb->cap = nc;
    }
    return 0;
}

static int
tb_emit(textbuf_t *tb, const uint8_t *data, size_t len)
{
    if (tb_ensure(tb, len) < 0) return -1;
    memcpy(tb->buf + tb->size, data, len);
    tb->size += len;
    return 0;
}

static int
emit32(textbuf_t *tb, uint32_t insn)
{
    return tb_emit(tb, (uint8_t*)&insn, 4);
}

/*======================================================================
 * Label resolution system
 *======================================================================*/

typedef struct {
    char *name;
    size_t offset;
} label_entry_t;

typedef struct {
    label_entry_t *items;
    int count;
    int cap;
} label_map_t;

typedef struct {
    size_t off;       /* offset of branch instruction in text */
    char *target;     /* target label name */
    int reg;          /* register for CBZ (-1 for B) */
} branch_patch_t;

typedef struct {
    branch_patch_t *items;
    int count;
    int cap;
} patch_list_t;

typedef struct {
    textbuf_t tb;
    arch_code_t *code;
    ir_object_t *ir_obj;
    label_map_t labels;
    patch_list_t patches;
    int max_ssa;
    int frame_size;  /* total stack allocation in prologue (excluding FP/LR) */
    struct {
        size_t *adr_off;
        int *str_idx;
        int count;
        int cap;
    } str_patches;
    struct {
        size_t *adr_off;
        int *sym_idx;
        int count;
        int cap;
    } global_patches;
} asm_ctx_t;

static void
label_map_add(label_map_t *m, const char *name, size_t off)
{
    if (m->count >= m->cap) {
        m->cap = m->cap ? m->cap * 2 : 16;
        m->items = realloc(m->items, m->cap * sizeof(label_entry_t));
    }
    m->items[m->count].name = strdup(name);
    m->items[m->count].offset = off;
    m->count++;
}

static size_t
label_map_lookup(label_map_t *m, const char *name)
{
    for (int i = 0; i < m->count; i++) {
        if (strcmp(m->items[i].name, name) == 0) {
            return m->items[i].offset;
        }
    }
    return (size_t)-1;
}

static void
patch_list_add(patch_list_t *p, size_t off, const char *target, int reg)
{
    if (p->count >= p->cap) {
        p->cap = p->cap ? p->cap * 2 : 16;
        p->items = realloc(p->items, p->cap * sizeof(branch_patch_t));
    }
    p->items[p->count].off = off;
    p->items[p->count].target = strdup(target);
    p->items[p->count].reg = reg;
    p->count++;
}

static void
resolve_patches(asm_ctx_t *ctx)
{
    for (int i = 0; i < ctx->patches.count; i++) {
        branch_patch_t *p = &ctx->patches.items[i];
        size_t target = label_map_lookup(&ctx->labels, p->target);
        if (target == (size_t)-1) {
            fprintf(stderr, "warning: unresolved label %s\n", p->target);
            continue;
        }
        int32_t disp = (int32_t)(target - p->off);
        if (p->reg < 0) {
            /* B instruction: imm26 = disp / 4 */
            int32_t imm26 = (disp / 4) & 0x3FFFFFF;
            uint32_t insn = (0x05U << 26) | imm26;
            memcpy(ctx->tb.buf + p->off, &insn, 4);
        } else {
            /* CBZ instruction: imm19 = disp / 4 */
            int32_t imm19 = (disp / 4) & 0x7FFFF;
            uint32_t insn = (1U << 31) | (0x34U << 24) | (imm19 << 5) | (p->reg & 31);
            memcpy(ctx->tb.buf + p->off, &insn, 4);
        }
    }
}

static void
asm_ctx_free(asm_ctx_t *ctx)
{
    for (int i = 0; i < ctx->labels.count; i++) free(ctx->labels.items[i].name);
    free(ctx->labels.items);
    for (int i = 0; i < ctx->patches.count; i++) free(ctx->patches.items[i].target);
    free(ctx->patches.items);
    free(ctx->str_patches.adr_off);
    free(ctx->str_patches.str_idx);
}

/*
 * Parse SSA id "%N" to integer N.
 */
static int
ssa_id(const char *id)
{
    if (!id || id[0] != '%') return -1;
    return atoi(id + 1);
}

/*
 * AArch64 calling convention:
 *   Arguments: X0-X7 (first 8 args)
 *   Return: X0
 *   Caller-saved (temporaries): X0-X15
 *   Callee-saved: X19-X28, X29 (FP), X30 (LR)
 *
 * SSA register allocation:
 *   %0-%7   → X0-X7 (argument registers, reused as temps)
 *   %8-%15  → X8-X15 (temporary registers)
 *   %19-%28 → X19-X28 (callee-saved, need save/restore)
 */

/*
 * Argument registers (AArch64 ABI)
 */
static const int arg_regs[8] = {0, 1, 2, 3, 4, 5, 6, 7};

/*
 * Map SSA id to AArch64 register (0-28).
 * For IDs >= 29, wrap around: use (id % 29) as a temporary.
 * This is NOT correct in general (register collisions), but works
 * for testing. Proper register spilling is a TODO.
 */
static textbuf_t *g_tb = NULL;
static int g_spill_off = 0;  /* base offset from FP for spill slots */
static int g_nparams = 0;  /* number of function parameters */
static int g_target_os = 0;  /* 0=macOS, 1=Linux */

void aarch64_set_target_os(int os) {
    g_target_os = os;
}
static int emit_load_imm64(textbuf_t *tb, int rd, int64_t val);
static int emit_sub_reg(textbuf_t *tb, int rd, int rn, int rm, int sf);
static int emit_add_reg(textbuf_t *tb, int rd, int rn, int rm, int sf);

/* Space reserved below callee-saved area for runtime stack allocations.
 * The STR_EQ inline saves 64 bytes, caller-save saves up to 16*8+32=160 bytes.
 * These are allocated via SUB SP from the current SP position.
 * Spill slots are placed BELOW this area to avoid overlap.
 * Layout from FP downward:
 *   [FP-8..FP-80]    = callee-saved X19-X28
 *   [FP-80..FP-80-RS] = runtime scratch (STR_EQ, caller-save, etc.)
 *   [FP-80-RS-8...]  = spill slots (g_spill_off, below runtime scratch)
 * RS must be large enough for the deepest runtime stack:
 *   caller-save(160) + STR_EQ(64) = 224, round up to 256. */
#define RUNTIME_SCRATCH 2048
/* Maximum runtime stack depth below SP (for overlap checking):
 * caller-save(160) + STR_EQ(64) = 224 */
#define MAX_RUNTIME_DEPTH 224

/* SSA to register mapping. Skip X16/X17 (IP0/IP1), X18 (platform reg),
 * and X19 (reserved as global base pointer for self-hosting compiler).
 * %0-%15  → X0-X15
 * %16-%23 → X20-X27 (skip X16, X17, X18, X19) */
#define AARCH64_MAX_REGS_NEW 24
static int
ssa_to_reg(int id)
{
    if (id < 0) return 31;
    /* Parameters (SSA 0..g_nparams-1) are spilled to parameter area */
    if (id < g_nparams) return -1;
    if (id < 16) return id;
    if (id < 24) return id + 4;  /* 16→X20, 17→X21, ... 23→X27 */
    return -1;  /* spilled */
}

static int
spill_load(int id, int reg)
{
    int off;
    if (id < g_nparams) {
        /* Parameter spill area */
        off = -2048 - id * 8;
    } else {
        off = g_spill_off - (id - AARCH64_MAX_REGS) * 8;
    }
    if (off >= -256 && off <= 255) {
        /* Small offset: single LDUR instruction */
        uint32_t insn = (0xF8U << 24) | (1U << 22) | ((off & 0x1FF) << 12) | (29 << 5) | (reg & 31);
        emit32(g_tb, insn);
    } else if (off >= -4095 && off <= 4095) {
        /* Medium offset: SUB/ADD with 12-bit immediate, then LDUR with 0 */
        if (off < 0) {
            emit32(g_tb, (1U<<31)|(0x51U<<24)|(((-off)&0xFFF)<<10)|(29<<5)|(reg&31));
        } else {
            emit32(g_tb, (1U<<31)|(0x11U<<24)|((off&0xFFF)<<10)|(29<<5)|(reg&31));
        }
        emit32(g_tb, (0xF8U<<24)|(1U<<22)|((0&0x1FF)<<12)|((reg&31)<<5)|(reg&31));
    } else {
        /* Large offset (> 4095): load full offset into reg via MOVZ+MOVK,
         * then SUB/ADD Xreg, X29, Xreg, then LDUR from reg.
         * Safe because LDUR overwrites the address with the loaded value. */
        emit_load_imm64(g_tb, reg, -off);  /* absolute value, as in spill_store */
        emit_sub_reg(g_tb, reg, 29, reg, 1);  /* reg = X29 - (-off) = X29 + off */
        emit32(g_tb, (0xF8U<<24)|(1U<<22)|(0<<12)|((reg&31)<<5)|(reg&31));
    }
    return reg;
}

static void
spill_store(int reg, int id)
{
    int off;
    if (id < g_nparams) {
        off = -2048 - id * 8;
    } else {
        off = g_spill_off - (id - AARCH64_MAX_REGS) * 8;
    }
    if (off >= -256 && off <= 255) {
        /* Small offset: single STUR instruction */
        uint32_t insn = (0xF8U << 24) | ((off & 0x1FF) << 12) | (29 << 5) | (reg & 31);
        emit32(g_tb, insn);
    } else if (off >= -4095 && off <= 4095) {
        /* Medium offset: SUB/ADD Xtmp, X29, #imm12; STUR Xreg, [Xtmp] */
        int tmp = (reg == 16) ? 17 : 16;
        if (off < 0) {
            emit32(g_tb, (1U<<31)|(0x51U<<24)|(((-off)&0xFFF)<<10)|(29<<5)|tmp);
        } else {
            emit32(g_tb, (1U<<31)|(0x11U<<24)|((off&0xFFF)<<10)|(29<<5)|tmp);
        }
        emit32(g_tb, (0xF8U<<24)|(0<<12)|((tmp&31)<<5)|(reg&31));
    } else {
        /* Large offset (> 4095): load full offset into tmp via MOVZ+MOVK,
         * then SUB/ADD Xtmp, X29, Xtmp, then STUR Xreg, [Xtmp].
         * Use X17 as temp to avoid clobbering the value in reg.
         * X16/X17 (IP0/IP1) are never used for SSA values. */
        int tmp = (reg == 16) ? 17 : 16;
        emit_load_imm64(g_tb, tmp, -off);  /* Load absolute value of offset */
        emit_sub_reg(g_tb, tmp, 29, tmp, 1);  /* tmp = X29 - (-off) = X29 + off */
        emit32(g_tb, (0xF8U<<24)|(0<<12)|((tmp&31)<<5)|(reg&31));
    }
}

/*
 * Check if a register is callee-saved (X19-X28)
 */
__attribute__((unused))
static int is_callee_saved(int reg)
{
    return reg >= 19 && reg <= 28;
}

/*
 * Emit function prologue:
 *   stp x29, x30, [sp, #-16]!   ; save FP and LR
 *   mov x29, sp                   ; set up frame pointer
 *   stp x19, x20, [sp, #-16]!    ; save callee-saved regs (as needed)
 *   ...
 */
/* Forward declarations */
static int emit_ret(textbuf_t *tb);
static int emit_nop(textbuf_t *tb);
static int emit_orr_reg(textbuf_t *tb, int rd, int rn, int rm, int sf);
static int operand_reg_or_imm_scratch(asm_ctx_t *ctx, ir_operand_t *op, int scratch);
static int operand_reg_or_imm(asm_ctx_t *ctx, ir_operand_t *op);
static void str_patch_add(asm_ctx_t *ctx, size_t adr_off, int str_idx);
static int emit_bl(textbuf_t *tb, int32_t offset);


/* Save caller-saved registers (X0-X15) to stack.
 * Reserves 16 extra bytes at [SP] for variadic arg area (for printf).
 * Saved registers start at [SP, #16]. */
static void
emit_caller_save(asm_ctx_t *ctx)
{
    int max_cs = ctx->max_ssa < 15 ? ctx->max_ssa : 15;
    int n_cs = max_cs + 1;
    if (n_cs % 2 != 0) n_cs++;
    /* Save caller-saved registers using FP-relative addressing.
     * The runtime scratch area (512 bytes) starts at [FP, #-96].
     * We use the top of runtime scratch for caller-save: [FP, #-96+16] downward.
     * This avoids overlapping with spill slots which are below runtime scratch. */
    /* Store variadic area marker at [FP, #-96] */
    for (int i = 0; i <= max_cs; i++) {
        /* Use FP-relative: [X29, #(-96 + 16 + i*8)] = [X29, #(-80 + i*8)] */
        int off = -1120 - i * 8;
        if (off >= -256 && off <= 255) {
            /* STUR Xi, [X29, #off] */
            uint32_t str = (0xF8U << 24) | ((off & 0x1FF) << 12) | (29 << 5) | i;
            emit32(&ctx->tb, str);
        } else {
            /* Fallback: use X16 as temp for large offsets */
            emit_load_imm64(&ctx->tb, 16, off);
            emit_add_reg(&ctx->tb, 16, 29, 16, 1);
            uint32_t str = (0xF9U << 24) | (0 << 10) | (16 << 5) | i;
            emit32(&ctx->tb, str);
        }
    }
}

/* Restore caller-saved registers from stack */
static void
emit_caller_restore(asm_ctx_t *ctx)
{
    int max_cs = ctx->max_ssa < 15 ? ctx->max_ssa : 15;
    int n_cs = max_cs + 1;
    if (n_cs % 2 != 0) n_cs++;
    for (int i = 0; i <= max_cs; i++) {
        int off = -1120 - i * 8;
        if (off >= -256 && off <= 255) {
            uint32_t ldr = (0xF8U << 24) | (1U << 22) | ((off & 0x1FF) << 12) | (29 << 5) | i;
            emit32(&ctx->tb, ldr);
        } else {
            emit_load_imm64(&ctx->tb, 16, off);
            emit_add_reg(&ctx->tb, 16, 29, 16, 1);
            uint32_t ldr = (0xF9U << 24) | (1U << 22) | (0 << 10) | (16 << 5) | i;
            emit32(&ctx->tb, ldr);
        }
    }
}

static int
emit_prologue(asm_ctx_t *ctx, int nargs, int max_ssa)
{
    /* Save FP (X29) and LR (X30) */
    /* stp x29, x30, [sp, #-16]! = 0xA9BF7BFD */
    emit32(&ctx->tb, 0xA9BF7BFD);
    /* mov x29, sp = add x29, sp, #0 = 0x910003FD */
    emit32(&ctx->tb, 0x910003FD);

    /* Always save all callee-saved registers X19-X28 (10 regs = 80 bytes).
     * Also allocate RUNTIME_SCRATCH bytes for runtime stack allocations
     * (STR_EQ save area, caller-save area, etc).
     * Also allocate spill slots for SSA values that don't fit in registers. */
    int saved_count = 10;
    int n_spill = (max_ssa >= AARCH64_MAX_REGS) ?
                  (max_ssa - AARCH64_MAX_REGS + 1) : 0;
    /* Frame must cover: parameter spill area (-2048 - max_param*8)
     * + spill slots (below parameter area) + callee-saved + FP/LR
     * Layout: FP/LR(16) | callee-saved(80) | runtime(2048-96) |
     *         caller-save(-1120) | gap | param-spill(-2048) | spill-slots */
    int max_param = (nargs < 8) ? nargs : 8;
    int spill_base_off = 2048 + max_param * 8 + 8;  /* below parameter area */
    /* The callee-saved registers X19-X28 (saved_count * 8 = 80 bytes) are
     * stored at the bottom of the frame, below the spill slots. */
    int alloc_size = spill_base_off + saved_count * 8 + n_spill * 8;
    if (alloc_size < spill_base_off + 64 + 256 * 8) {
        alloc_size = spill_base_off + 64 + 256 * 8;
    }
    /* Round up to 16-byte alignment */
    alloc_size = (alloc_size + 15) & ~15;
    ctx->frame_size = alloc_size;
    /* sub sp, sp, #alloc_size */
    /* Use MOVZ + SUB for large allocations (> 4095) */
    if (alloc_size <= 0xFFF) {
        uint32_t sub = (1U << 31) | (0x51U << 24) |
                      ((alloc_size & 0xFFF) << 10) | (31U << 5) | 31;
        emit32(&ctx->tb, sub);
    } else {
        /* Load alloc_size into X17 and subtract from SP.
         * Use SUB (extended register) which treats R31 as SP,
         * unlike SUB (shifted register) which treats R31 as XZR. */
        emit_load_imm64(&ctx->tb, 17, alloc_size);
        /* SUB SP, SP, X17, UXTX: 0xCB2163FF */
        emit32(&ctx->tb, 0xCB3163FFU);
    }
    for (int j = 0; j < saved_count; j++) {
        int reg = 19 + j;
        int offset = j * 8;
        uint32_t str = (0xF9U << 24) | (((offset / 8) & 0xFFF) << 10) |
                      (31U << 5) | reg;
        emit32(&ctx->tb, str);
    }

    /* Save function parameters (X0-X7) to parameter spill area
     * at [FP, -2048 - j*8] to prevent clobbering. */
    for (int j = 0; j < nargs && j < 8; j++) {
        int off = -2048 - j * 8;
        emit_load_imm64(&ctx->tb, 16, off);
        emit_add_reg(&ctx->tb, 16, 29, 16, 1);
        uint32_t str = (0xF9U << 24) | (0 << 10) | ((16 & 31) << 5) | j;
        emit32(&ctx->tb, str);
    }

    return 0;
}

/*
 * Emit function epilogue:
 *   restore callee-saved regs
 *   ldp x29, x30, [sp], #16
 *   ret
 */
static int
emit_epilogue(asm_ctx_t *ctx, int max_ssa)
{
    /* Restore SP to frame pointer, then point to callee-saved area.
     * Stack layout from X29 downward:
     *   [X29-16]  = saved X29/X30 (from STP pre-index)
     *   [X29-96..X29-16] = callee-saved X19-X28
     *   below that = runtime scratch + spill slots
     * Epilogue: MOV SP, X29; SUB SP, #96; restore X19-X28 from [SP,#16..#88];
     *           ADD SP, #80; LDP X29, X30, [SP], #16; RET */
    /* Restore SP to frame pointer, then to callee-saved area.
     * The prologue allocated frame_size bytes below X29 (after STP FP/LR).
     * Callee-saved X19-X28 are at [X29 - frame_size + 0..72].
     * We need: SP = X29 - frame_size, then load from [SP, #0..#72]. */
    /* mov sp, x29 */
    emit32(&ctx->tb, (1U << 31) | (0x11U << 24) | (29U << 5) | 31);
    /* sub sp, sp, #frame_size */
    int fs = ctx->frame_size;
    if (fs <= 0xFFF) {
        emit32(&ctx->tb, (1U << 31) | (0x51U << 24) | ((fs & 0xFFF) << 10) | (31U << 5) | 31);
    } else {
        /* Use SUB (extended register) to treat R31 as SP */
        emit_load_imm64(&ctx->tb, 17, fs);
        emit32(&ctx->tb, 0xCB3163FFU);  /* SUB SP, SP, X17, UXTX */
    }
    /* Restore callee-saved X19-X28 from [SP, #0..#72] */
    int saved_count = 10;
    for (int j = 0; j < saved_count; j++) {
            int reg = 19 + j;
            int offset = j * 8;
            uint32_t ldr = (0xF9U << 24) | (1U << 22) | (((offset / 8) & 0xFFF) << 10) |
                          (31U << 5) | reg;
            emit32(&ctx->tb, ldr);
        }
        /* No ADD SP needed - LDP post-index restores SP to X29, then
         * we need to get to [X29-16] for the FP/LR. Actually, after
         * restoring callee-saved, SP is at X29 - frame_size. We need
         * SP at X29 - 16 for the LDP. So ADD SP, #(frame_size - 16). */
        int add_val = fs;  /* SP goes to X29, LDP loads from [X29] = saved FP/LR */
        if (add_val <= 0xFFF) {
            uint32_t add = (1U << 31) | (0x11U << 24) |
                           ((add_val & 0xFFF) << 10) | (31U << 5) | 31;
            emit32(&ctx->tb, add);
        } else {
            /* Use ADD (extended register) to treat R31 as SP */
            emit_load_imm64(&ctx->tb, 17, add_val);
            emit32(&ctx->tb, 0x8B3163FFU);  /* ADD SP, SP, X17, UXTX */
        }

    /* ldp x29, x30, [sp], #16 = 0xA8C17BFD */
    emit32(&ctx->tb, 0xA8C17BFD);
    /* ret */
    emit_ret(&ctx->tb);
    return 0;
}

/*
 * Get register from operand.
 */
static int
operand_reg(ir_operand_t *op)
{
    if (op->type == IR_OPERAND_REG) {
        int id = ssa_id(op->u.reg.id);
        int r = ssa_to_reg(id);
        if (r < 0) return spill_load(id, 16);
        return r;
    }
    return 31;
}

/*
 * Get immediate value from operand.
 */
static int64_t
operand_imm(ir_operand_t *op, int *ok)
{
    *ok = 1;
    if (op->type != IR_OPERAND_IMM) { *ok = 0; return 0; }
    switch (op->u.imm.type) {
    case IR_IMM_I8:  case IR_IMM_S8:  return op->u.imm.u.s8;
    case IR_IMM_I16: case IR_IMM_S16: return op->u.imm.u.s16;
    case IR_IMM_I32: case IR_IMM_S32: return op->u.imm.u.s32;
    case IR_IMM_I64: case IR_IMM_S64: return op->u.imm.u.s64;
    case IR_IMM_BOOL: return op->u.imm.u.bval ? 1 : 0;
    default: *ok = 0; return 0;
    }
}

/*======================================================================
 * AArch64 instruction encoders
 *======================================================================*/

/*
 * MOVZ Xd, #imm16 (64-bit)
 * Format: sf 10 100101 hw imm16 Rd
 * 64-bit: sf=1, hw=00 (shift 0)
 */
static int
emit_movz(textbuf_t *tb, int rd, uint16_t imm16, int hw)
{
    uint32_t insn = (1U << 31) | (2U << 29) | (0x25U << 23) | ((hw & 3) << 21) |
                    ((uint32_t)imm16 << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * MOVK Xd, #imm16, lsl shift (keep other bits)
 * Format: sf 11 100101 hw imm16 Rd
 */
static int
emit_movk(textbuf_t *tb, int rd, uint16_t imm16, int hw)
{
    uint32_t insn = (1U << 31) | (3U << 29) | (0x25U << 23) | ((hw & 3) << 21) |
                    ((uint32_t)imm16 << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * Load a 64-bit immediate using MOVZ + MOVK (1-4 instructions).
 */
static int
emit_load_imm64(textbuf_t *tb, int rd, int64_t val)
{
    uint64_t v = (uint64_t)val;
    uint16_t parts[4];

    parts[0] = v & 0xFFFF;
    parts[1] = (v >> 16) & 0xFFFF;
    parts[2] = (v >> 32) & 0xFFFF;
    parts[3] = (v >> 48) & 0xFFFF;

    /* Always emit MOVZ for the low 16 bits */
    emit_movz(tb, rd, parts[0], 0);

    /* Emit MOVK for non-zero higher parts */
    if (parts[1]) emit_movk(tb, rd, parts[1], 1);
    if (parts[2]) emit_movk(tb, rd, parts[2], 2);
    if (parts[3]) emit_movk(tb, rd, parts[3], 3);

    return 0;
}

/*
 * ADD (register): sf 0 0 0 1 0 1 1 0 0 0 Rm 0 0 0 0 0 0 Rn Rd
 */
static int
emit_add_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x0BU << 24) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * SUB (register): sf 1 0 0 1 0 1 1 0 0 0 Rm 0 0 0 0 0 0 Rn Rd
 */
static int
emit_sub_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x4BU << 24) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * MUL: sf 1 0 0 1 1 0 1 1 0 1 0 Rm 0 1 1 1 1 1 Rn Rd
 */
static int
emit_mul_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x1BU << 24) |
                    ((rm & 31) << 16) | (0x1FU << 10) |
                    ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * SDIV: sf 0 0 0 1 1 0 1 0 1 1 0 0 0 1 1 Rm 0 0 0 0 1 1 Rn Rd
 */
static int
emit_sdiv_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x1AC00C00U) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * UDIV: sf 0 0 0 1 1 0 1 0 1 1 0 0 0 1 0 Rm 0 0 0 0 1 1 Rn Rd
 */
static int
emit_udiv_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x1AC00800U) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * MSUB: sf 1 0 0 1 1 0 1 1 0 0 0 1 Ra Rm 0 0 0 0 1 1 Rn Rd  (Rd = Ra - Rn * Rm)
 */
static int
emit_msub_reg(textbuf_t *tb, int rd, int rn, int rm, int ra, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x1B008000U) |
                    ((rm & 31) << 16) | ((ra & 31) << 10) |
                    ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * LSLV: sf 0 0 0 1 1 0 1 0 1 1 0 0 1 0 0 Rm 0 0 1 0 0 0 Rn Rd
 */
static int
emit_lsl_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x1AC02000U) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * ASRV: sf 0 0 1 1 0 1 0 1 1 0 Rm 0 0 1 0 1 0 Rn Rd
 * A shift to the right keeps the sign: i64 is a signed type, the x86-64
 * backend uses SAR and the self-hosting compiler i64.shr.  This used to
 * be LSRV (0x1AC02400), so (0 - 12) >> 1 was 9223372036854775802 in
 * aarch64 code of the bootstrap and -6 everywhere else.
 */
static int
emit_asr_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x1AC02800U) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * AND: sf 0 0 0 1 0 1 0 0 0 0 Rm 0 0 0 0 0 0 Rn Rd
 */
static int
emit_and_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x0AU << 24) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * ORR: sf 0 1 0 1 0 1 0 0 0 0 Rm 0 0 0 0 0 0 Rn Rd
 */
static int
emit_orr_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x2AU << 24) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * EOR: sf 1 1 0 0 1 0 1 0 0 0 Rm 0 0 0 0 0 0 Rn Rd
 */
static int
emit_eor_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x4AU << 24) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * ORN (OR NOT): sf 0 0 1 0 1 0 1 0 0 0 Rm 0 0 0 0 0 0 Rn Rd
 * Used for NOT: orn rd, xzr, rm
 */
static int
emit_orn_reg(textbuf_t *tb, int rd, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (0x2AU << 24) | (1U << 21) |
                    ((rm & 31) << 16) | ((rn & 31) << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * SUBS (CMP): sf 1 1 0 1 0 1 1 0 0 0 Rm 0 0 0 0 0 1 Rn 1 1 1 1 1
 * CMP Rn, Rm = SUBS XZR, Rn, Rm
 */
static int
emit_cmp_reg(textbuf_t *tb, int rn, int rm, int sf)
{
    uint32_t insn = ((uint32_t)sf << 31) | (1U << 30) | (1U << 29) |
                    (0x0BU << 24) | ((rm & 31) << 16) |
                    ((rn & 31) << 5) | 31;  /* Rd = XZR */
    return emit32(tb, insn);
}

/*
 * CSET: Rd = cond
 * Format: sf 0 0 1 1 0 1 0 1 0 0 0 0 0 0 1 0 0 cond 0 0 0 0 1 Rm 1 1 1 1 1
 * (CSINC Rd, XZR, XZR, invert(cond))
 */
static int
emit_cset(textbuf_t *tb, int rd, int cond, int sf)
{
    /* CSINC Rd, XZR, XZR, invert(cond) */
    /* sf 00 110101 10 0 Rm cond 01 Rn Rd */
    uint32_t insn = ((uint32_t)sf << 31) | (0x1AU << 24) | (1U << 23) |
                    (31U << 16) | ((cond ^ 1) << 12) | (1U << 10) |
                    (31U << 5) | (rd & 31);
    return emit32(tb, insn);
}

/*
 * B (unconditional): 0 0 0 1 0 1 imm26
 */
static int
emit_b(textbuf_t *tb, int32_t offset)
{
    /* offset in bytes, must be divisible by 4 */
    uint32_t imm26 = ((offset / 4) & 0x3FFFFFF);
    uint32_t insn = (0x05U << 26) | imm26;
    return emit32(tb, insn);
}

/*
 * BL (branch with link): 1 0 0 1 0 1 imm26
 */
static int
emit_bl(textbuf_t *tb, int32_t offset)
{
    uint32_t imm26 = ((offset / 4) & 0x3FFFFFF);
    uint32_t insn = (0x25U << 26) | imm26;
    return emit32(tb, insn);
}

/*
 * B.cond: 0 1 0 1 0 1 0 0 imm19 0 cond
 */
static int
__attribute__((unused))
emit_bcond(textbuf_t *tb, int cond, int32_t offset)
{
    uint32_t imm19 = ((offset / 4) & 0x7FFFF) << 5;
    uint32_t insn = (0x54U << 24) | imm19 | (cond & 0xF);
    return emit32(tb, insn);
}

/*
 * RET: 1 1 0 1 0 1 1 0 0 0 1 1 1 1 1 0 0 0 0 0 0 0 Rn 0 0
 * RET X30 = 0xD65F03C0
 */
static int
emit_ret(textbuf_t *tb)
{
    return emit32(tb, 0xD65F03C0);
}

/*
 * NOP
 */
static int
emit_nop(textbuf_t *tb)
{
    return emit32(tb, 0xD503201F);
}

/*
 * LDR Xt, [xn, #imm]  (unsigned offset)
 */
static int
__attribute__((unused))
emit_ldr_imm(textbuf_t *tb, int rt, int rn, int imm)
{
    uint32_t insn = (0xF9U << 24) | (((imm / 8) & 0xFFF) << 10) |
                   ((rn & 31) << 5) | (rt & 31);
    return emit32(tb, insn);
}

/*
 * STR xt, [xn, #imm]  (unsigned offset)
 */
static int
__attribute__((unused))
emit_str_imm(textbuf_t *tb, int rt, int rn, int imm)
{
    uint32_t insn = (0xF9U << 24) | (((imm / 8) & 0xFFF) << 10) |
                   ((rn & 31) << 5) | (rt & 31);
    return emit32(tb, insn);
}

/* Condition codes */
#define COND_EQ 0
#define COND_NE 1
#define COND_GE 10
#define COND_LT 11
#define COND_GT 12
#define COND_LE 13

/*
 * Add a string literal to the data section.
 * Returns the string index for later reference.
 */
static int
add_string(asm_ctx_t *ctx, const char *str)
{
    /* Check if already exists */
    for (int i = 0; i < ctx->code->strings.n; i++) {
        if (strcmp(ctx->code->strings.items[i].str, str) == 0) {
            return i;
        }
    }
    /* Add new */
    int n = ctx->code->strings.n;
    ctx->code->strings.items = realloc(ctx->code->strings.items,
        (n + 1) * sizeof(*ctx->code->strings.items));
    ctx->code->strings.items[n].str = strdup(str);
    ctx->code->strings.items[n].offset = 0;  /* will be set during export */
    ctx->code->strings.n++;
    return n;
}

static void
str_patch_add(asm_ctx_t *ctx, size_t adr_off, int str_idx)
{
    if (ctx->str_patches.count >= ctx->str_patches.cap) {
        ctx->str_patches.cap = ctx->str_patches.cap ? ctx->str_patches.cap * 2 : 16;
        ctx->str_patches.adr_off = realloc(ctx->str_patches.adr_off,
            ctx->str_patches.cap * sizeof(size_t));
        ctx->str_patches.str_idx = realloc(ctx->str_patches.str_idx,
            ctx->str_patches.cap * sizeof(int));
    }
    ctx->str_patches.adr_off[ctx->str_patches.count] = adr_off;
    ctx->str_patches.str_idx[ctx->str_patches.count] = str_idx;
    ctx->str_patches.count++;
}

/*
 * Append the string literals referenced since the last flush to the text
 * section, patch the pending ADR instructions to point at them, and pad
 * the text back to a 4-byte boundary so that code can follow.
 */
static void
flush_string_pool(asm_ctx_t *ctx)
{
    int n = ctx->str_patches.count;
    if (n == 0) return;

    size_t *emitted = calloc(ctx->code->strings.n, sizeof(size_t));
    char *done = calloc(ctx->code->strings.n, 1);
    if (!emitted || !done) {
        fprintf(stderr, "aarch64: out of memory in flush_string_pool\n");
        exit(1);
    }
    for (int i = 0; i < n; i++) {
        size_t adr_off = ctx->str_patches.adr_off[i];
        int sid = ctx->str_patches.str_idx[i];
        if (!done[sid]) {
            size_t slen = strlen(ctx->code->strings.items[sid].str) + 1;
            emitted[sid] = ctx->tb.size;
            ctx->code->strings.items[sid].offset = ctx->tb.size;
            tb_emit(&ctx->tb, (uint8_t *)ctx->code->strings.items[sid].str, slen);
            done[sid] = 1;
        }
        int64_t disp = (int64_t)emitted[sid] - (int64_t)adr_off;
        if (disp >= (1 << 20) || disp < -(1 << 20)) {
            fprintf(stderr, "aarch64: string literal out of ADR range "
                    "(function larger than 1 MiB)\n");
            exit(1);
        }
        /* ADR: immlo (bits 30-29) and immhi (bits 23-5) */
        uint32_t adr;
        memcpy(&adr, ctx->tb.buf + adr_off, 4);
        uint32_t immlo = ((uint32_t)disp & 3);
        uint32_t immhi = (((uint32_t)disp >> 2) & 0x7FFFF);
        adr = (1U << 28) | (immlo << 29) | (immhi << 5) | (adr & 0x1F);
        memcpy(ctx->tb.buf + adr_off, &adr, 4);
    }
    free(emitted);
    free(done);
    ctx->str_patches.count = 0;

    static const uint8_t zero[4] = {0, 0, 0, 0};
    if (ctx->tb.size % 4 != 0) {
        tb_emit(&ctx->tb, zero, 4 - (ctx->tb.size % 4));
    }
}

/*======================================================================
 * Symbol and relocation helpers
 *======================================================================*/

static int
add_sym(arch_code_t *code, arch_sym_type_t type, const char *label,
        off_t pos, size_t size)
{
    arch_sym_t *ns = realloc(code->sym.syms,
                             (code->sym.n + 1) * sizeof(arch_sym_t));
    if (!ns) return -1;
    code->sym.syms = ns;
    code->sym.syms[code->sym.n].type = type;
    code->sym.syms[code->sym.n].label = strdup(label);
    code->sym.syms[code->sym.n].pos = pos;
    code->sym.syms[code->sym.n].size = size;
    code->sym.syms[code->sym.n].ref = NULL;
    code->sym.n++;
    return code->sym.n - 1;
}

static int
add_rel(arch_code_t *code, arch_rel_type_t type, off_t pos, int sym)
{
    arch_rel_t *nr = realloc(code->rel.rels,
                             (code->rel.n + 1) * sizeof(arch_rel_t));
    if (!nr) return -1;
    code->rel.rels = nr;
    code->rel.rels[code->rel.n].type = type;
    code->rel.rels[code->rel.n].pos = pos;
    code->rel.rels[code->rel.n].sym = sym;
    code->rel.n++;
    return 0;
}

/*======================================================================
 * DFIR to AArch64 code generation
 *======================================================================*/

static int is_float_imm(ir_operand_t *op);
static double operand_float_imm(ir_operand_t *op, int *ok);
static int emit_load_imm_double(textbuf_t *tb, int dst, double val);

static int
operand_reg_or_imm_scratch(asm_ctx_t *ctx, ir_operand_t *op, int scratch)
{
    if (op->type == IR_OPERAND_IMM) {
        if (is_float_imm(op)) {
            int fok;
            double fval = operand_float_imm(op, &fok);
            if (fok) {
                emit_load_imm_double(&ctx->tb, scratch, fval);
                return scratch;
            }
        }
        int ok;
        int64_t val = operand_imm(op, &ok);
        if (ok) {
            emit_load_imm64(&ctx->tb, scratch, val);
            return scratch;
        }
    }
    if (op->type == IR_OPERAND_REG) {
        int id = ssa_id(op->u.reg.id);
        int r = ssa_to_reg(id);
        if (r < 0) return spill_load(id, scratch);
        return r;
    }
    return 31;
}

static int
operand_reg_or_imm(asm_ctx_t *ctx, ir_operand_t *op)
{
    return operand_reg_or_imm_scratch(ctx, op, 17);
}


/*
 * Float instruction emitters (using D registers via FMOV bridge)
 * We store doubles in integer registers and bridge to D registers
 * for actual FP operations.
 */

/* FMOV Dd, Xn — move from general register to FP register
 * 1 00 11110 01 1 00 110 000000 Rn Rd = 0x9E670000 | (Rn << 5) | Rd */
static int
emit_fmov_dx(textbuf_t *tb, int dd, int xn)
{
    uint32_t insn = 0x9E670000U | ((xn & 31) << 5) | (dd & 31);
    return emit32(tb, insn);
}

/* FMOV Xd, Dn — move from FP register to general register
 * 1 00 11110 01 1 00 111 000000 Rn Rd = 0x9E780000 | (Rn << 5) | Rd */
static int
emit_fmov_xd(textbuf_t *tb, int xd, int dn)
{
    /* FMOV Xd, Dn: move 64-bit float register to integer register */
    uint32_t insn = 0x9E660000U | ((dn & 31) << 5) | (xd & 31);
    return emit32(tb, insn);
}

/* FMOV Wd, Sn — move from FP register (single) to general register
 * 1 00 11110 00 1 00 111 000000 Rn Rd = 0x1E780000 | (Rn << 5) | Rd */
static int
emit_fmov_ws(textbuf_t *tb, int wd, int sn)
{
    uint32_t insn = 0x1E780000U | ((sn & 31) << 5) | (wd & 31);
    return emit32(tb, insn);
}

/* FMOV Sd, Wn — move from general register to FP register (single)
 * 1 00 11110 00 1 00 110 000000 Rn Rd = 0x1E270000 | (Rn << 5) | Rd */
static int
emit_fmov_sw(textbuf_t *tb, int sd, int wn)
{
    uint32_t insn = 0x1E270000U | ((wn & 31) << 5) | (sd & 31);
    return emit32(tb, insn);
}

/* FCVT Sd, Dn — convert double to single
 * 1 00 11110 01 1 00 010 000000 Rn Rd = 0x1E624000 | (Rn << 5) | Rd */
static int
emit_fcvt_sd(textbuf_t *tb, int sd, int dn)
{
    uint32_t insn = 0x1E624000U | ((dn & 31) << 5) | (sd & 31);
    return emit32(tb, insn);
}

/* FCVT Dd, Sn — convert single to double
 * 1 00 11110 00 1 00 010 000000 Rn Rd = 0x1E224000 | (Rn << 5) | Rd */
static int
emit_fcvt_ds(textbuf_t *tb, int dd, int sn)
{
    uint32_t insn = 0x1E224000U | ((sn & 31) << 5) | (dd & 31);
    return emit32(tb, insn);
}

/* Single-precision FP arithmetic */
/* FADD Sd, Sn, Sm — 0x1E202800 | (Rm << 16) | (Rn << 5) | Rd */
static int
emit_fadd_s(textbuf_t *tb, int sd, int sn, int sm)
{
    uint32_t insn = 0x1E202800U | ((sm & 31) << 16) | ((sn & 31) << 5) | (sd & 31);
    return emit32(tb, insn);
}

/* FSUB Sd, Sn, Sm — 0x1E203800 | (Rm << 16) | (Rn << 5) | Rd */
static int
emit_fsub_s(textbuf_t *tb, int sd, int sn, int sm)
{
    uint32_t insn = 0x1E203800U | ((sm & 31) << 16) | ((sn & 31) << 5) | (sd & 31);
    return emit32(tb, insn);
}

/* FMUL Sd, Sn, Sm — 0x1E200800 | (Rm << 16) | (Rn << 5) | Rd */
static int
emit_fmul_s(textbuf_t *tb, int sd, int sn, int sm)
{
    uint32_t insn = 0x1E200800U | ((sm & 31) << 16) | ((sn & 31) << 5) | (sd & 31);
    return emit32(tb, insn);
}

/* FDIV Sd, Sn, Sm — 0x1E201800 | (Rm << 16) | (Rn << 5) | Rd */
static int
emit_fdiv_s(textbuf_t *tb, int sd, int sn, int sm)
{
    uint32_t insn = 0x1E201800U | ((sm & 31) << 16) | ((sn & 31) << 5) | (sd & 31);
    return emit32(tb, insn);
}

/* FCMP Sn, Sm — 0x1E202000 | (Rm << 16) | (Rn << 5) */
static int
emit_fcmp_s(textbuf_t *tb, int sn, int sm)
{
    uint32_t insn = 0x1E202000U | ((sm & 31) << 16) | ((sn & 31) << 5);
    return emit32(tb, insn);
}

/* Load f32 immediate: FMOV Sd, #imm
 * 0 00 11110 00 1 imm8 100 00000 Rd = 0x1E201000 | (imm8 << 13) | Rd */
static int
emit_fmov_s_imm(textbuf_t *tb, int sd, float val)
{
    /* Encode float immediate as a8b7c6d5 e4f3g2h0 => 8-bit imm for FMOV */
    /* The imm8 encoding: aBbbbbbc defgh000 */
    /* where B = ~b, and the value is (-1)^s * 2^(exp) * (1.mantissa) */
    union { float f; uint32_t u; } u;
    u.f = val;
    uint32_t bits = u.u;
    /* Check if it's encodable: exp in 0x38-0x3F or 0xB8-0xBF, mantissa low bits 0 */
    uint32_t exp = (bits >> 23) & 0xFF;
    uint32_t mant = bits & 0x7FFFFF;
    if ((mant & ~0x700000) != 0) return -1; /* not encodable */
    uint32_t sign = (bits >> 31) & 1;
    int32_t val_exp = (int32_t)exp - 127;
    if (val_exp < -3 || val_exp > 4) return -1;
    uint32_t imm8 = (sign << 7) | ((val_exp & 0x7) << 4) | ((mant >> 19) & 0xF);
    uint32_t insn = 0x1E201000U | (imm8 << 13) | (sd & 31);
    return emit32(tb, insn);
}

/* FADD Dd, Dn, Dm — 0x1E652800 | (Rm << 16) | (Rn << 5) | Rd */
static int
emit_fadd(textbuf_t *tb, int dd, int dn, int dm)
{
    uint32_t insn = 0x1E602800U | ((dm & 31) << 16) | ((dn & 31) << 5) | (dd & 31);
    return emit32(tb, insn);
}

/* FSUB Dd, Dn, Dm — 0x1E653800 | (Rm << 16) | (Rn << 5) | Rd */
static int
emit_fsub(textbuf_t *tb, int dd, int dn, int dm)
{
    uint32_t insn = 0x1E603800U | ((dm & 31) << 16) | ((dn & 31) << 5) | (dd & 31);
    return emit32(tb, insn);
}

/* FMUL Dd, Dn, Dm — 0x1E600800 | (Rm << 16) | (Rn << 5) | Rd */
static int
emit_fmul(textbuf_t *tb, int dd, int dn, int dm)
{
    uint32_t insn = 0x1E600800U | ((dm & 31) << 16) | ((dn & 31) << 5) | (dd & 31);
    return emit32(tb, insn);
}

/* FDIV Dd, Dn, Dm — 0x1E601800 | (Rm << 16) | (Rn << 5) | Rd */
static int
emit_fdiv(textbuf_t *tb, int dd, int dn, int dm)
{
    uint32_t insn = 0x1E601800U | ((dm & 31) << 16) | ((dn & 31) << 5) | (dd & 31);
    return emit32(tb, insn);
}

/* FCMP Dn, Dm — 0x1E652000 | (Rm << 16) | (Rn << 5) */
static int
emit_fcmp(textbuf_t *tb, int dn, int dm)
{
    uint32_t insn = 0x1E602000U | ((dm & 31) << 16) | ((dn & 31) << 5);
    return emit32(tb, insn);
}

/* Load immediate double into register via literal pool approach.
 * Use FMOV Dd, #imm when possible, otherwise load via X register. */
static int
emit_load_imm_double(textbuf_t *tb, int dst, double val)
{
    /* Try FMOV Dd, #imm (only works for certain values)
     * For now, use the X register bridge: load bits into X, FMOV to D */
    /* Use dst as temp X register, then bridge to D0, operate, bridge back */
    /* Actually, load the 64-bit bit pattern into the dst X register */
    union { double d; int64_t i; } u;
    u.d = val;
    emit_load_imm64(tb, dst, u.i);
    return dst;
}

/* Check if an instruction's operands are float type */
static int
is_float_op(ir_instr_t *inst)
{
    if (inst->result.n > 0 && inst->result.reg[0].type == IR_REG_F64)
        return 1;
    if (inst->result.n > 0 && inst->result.reg[0].type == IR_REG_F32)
        return 1;
    return 0;
}

/* Check if a callee is a libc function that returns a float in D0/S0 */
static int
is_libc_float_function(const char *callee)
{
    if (!callee) return 0;
    static const char *float_fns[] = {
        "sqrtf", "expf", "tanhf", "sinf", "cosf", "powf", "logf", "fabsf",
        NULL
    };
    for (int i = 0; float_fns[i]; i++) {
        if (strcmp(callee, float_fns[i]) == 0) return 1;
    }
    return 0;
}

/* Check if an instruction is specifically f32 type */
static int
is_f32_op(ir_instr_t *inst)
{
    /* In alang, all floats (f32 and f64) are stored as 64-bit f64 bit
     * patterns in X registers. Using 32-bit FP instructions (FMUL S, etc.)
     * with FMOV Sw would only move 32 bits, corrupting the value.
     * Always use f64 operations instead. */
    return 0;
}

/* Check if an immediate operand is a float */
static int
is_float_imm(ir_operand_t *op)
{
    return op->type == IR_OPERAND_IMM &&
           (op->u.imm.type == IR_IMM_F64 || op->u.imm.type == IR_IMM_F32);
}

/* Get float immediate value */
static double
operand_float_imm(ir_operand_t *op, int *ok)
{
    if (op->type == IR_OPERAND_IMM) {
        if (op->u.imm.type == IR_IMM_F64) { *ok = 1; return op->u.imm.u.f64; }
        if (op->u.imm.type == IR_IMM_F32) { *ok = 1; return (double)op->u.imm.u.f32; }
    }
    *ok = 0;
    return 0.0;
}


/* Load an integer immediate as a double into a register.
 * Used when a float operation has an integer constant operand. */
static int
load_int_imm_as_double(asm_ctx_t *ctx, int64_t val, int scratch)
{
    double dval = (double)val;
    emit_load_imm_double(&ctx->tb, scratch, dval);
    return scratch;
}

static int
is_float_cmp(ir_instr_t *inst)
{
    for (int i = 0; i < inst->noperands && i < IR_MAX_OPERANDS; i++) {
        if (inst->operands[i].type == IR_OPERAND_REG &&
            inst->operands[i].u.reg.type == IR_REG_F64)
            return 1;
        if (inst->operands[i].type == IR_OPERAND_REG &&
            inst->operands[i].u.reg.type == IR_REG_F32)
            return 1;
        if (is_float_imm(&inst->operands[i]))
            return 1;
    }
    return 0;
}

static int
compile_instr(asm_ctx_t *ctx, ir_instr_t *inst)
{
    int dst, src0, src1;
    int ok;
    int64_t imm;

    int rspill = 0;
    dst = 31;
    if (inst->result.n > 0) {
        int id = ssa_id(inst->result.reg[0].id);
        dst = ssa_to_reg(id);
        if (dst < 0) { dst = 17; rspill = id; }
    }

    switch (inst->opcode) {
    case IR_OPCODE_CONST:
        if (inst->operands[0].type == IR_OPERAND_IMM &&
            inst->operands[0].u.imm.type == IR_IMM_STR) {
            const char *str = inst->operands[0].u.imm.u.str;
            if (!str) str = "";
            /* Only operands marked as symbols are looked up by name; a
             * string literal that happens to equal a global or function
             * name must stay a string. */
            int is_sym = inst->operands[0].u.imm.is_sym;
            /* Check if this is a global variable reference */
            ir_global_t *glob = is_sym ? ir_object_find_global(ctx->ir_obj, str) : NULL;
            if (glob) {
                int si = -1;
                for (int s = 0; s < ctx->code->sym.n; s++) {
                    if (ctx->code->sym.syms[s].label &&
                        strcmp(ctx->code->sym.syms[s].label, str) == 0) {
                        si = s; break;
                    }
                }
                if (si < 0) si = add_sym(ctx->code, ARCH_SYM_GLOBAL, str, 0, 8);
                /* ADRP Xdst, #0 — page address (patched by linker) */
                int adrp_dst = (dst < 0 || dst == 31) ? 28 : dst;
                size_t adrp_off = ctx->tb.size;
                uint32_t adrp = (1U << 31) | (1U << 28) | (adrp_dst & 31);
                emit32(&ctx->tb, adrp);
                add_rel(ctx->code, ARCH_REL_AARCH64_PAGE21, adrp_off, si);
                /* ADD Xdst, Xdst, #0 — page offset (patched by linker) */
                size_t add_off = ctx->tb.size;
                uint32_t add_insn = (1U << 31) | (0x11U << 24) |
                                    ((adrp_dst & 31) << 5) | (adrp_dst & 31);
                emit32(&ctx->tb, add_insn);
                add_rel(ctx->code, ARCH_REL_AARCH64_PAGEOFF12, add_off, si);
                if (rspill) spill_store(adrp_dst, rspill);
                return 0;
            }
            /* Check if this is a function reference (for forward references) */
            {
                ir_func_t *fref = is_sym ? ir_object_find_func(ctx->ir_obj, str) : NULL;
                if (fref) {
                    int si = -1;
                    for (int s = 0; s < ctx->code->sym.n; s++) {
                        if (ctx->code->sym.syms[s].label &&
                            strcmp(ctx->code->sym.syms[s].label, str) == 0) {
                            si = s; break;
                        }
                    }
                    if (si < 0) si = add_sym(ctx->code, ARCH_SYM_FUNC, str, 0, 0);
                    /* ADRP Xdst, #0 -- page address */
                    size_t adrp_off = ctx->tb.size;
                    uint32_t adrp = (1U << 31) | (1U << 28) | (dst & 31);
                    emit32(&ctx->tb, adrp);
                    add_rel(ctx->code, ARCH_REL_AARCH64_PAGE21, adrp_off, si);
                    /* ADD Xdst, Xdst, #0 -- page offset */
                    size_t add_off = ctx->tb.size;
                    uint32_t add_inst = (1U << 31) | (0x11U << 24) | (0U << 10) | ((uint32_t)(dst & 31) << 5) | (dst & 31);
                    emit32(&ctx->tb, add_inst);
                    add_rel(ctx->code, ARCH_REL_AARCH64_PAGEOFF12, add_off, si);
                    if (rspill) spill_store(dst, rspill);
                    return 0;
                }
            }
            /* String constant: store in data section, emit ADR to reference it */
            int sid = add_string(ctx, str);
            /* ADR Xd, #0 — placeholder, will be patched with string offset */
            /* ADR: 0 immlo 10000 immhi Rd */
            size_t off = ctx->tb.size;
            uint32_t adr = (1U << 28) | (dst & 31);  /* immlo=0, immhi=0 */
            emit32(&ctx->tb, adr);
            /* We need a special relocation type for string refs */
            /* For now, use ARCH_REL_PC32 with the string index as sym */
            /* But strings aren't in the symbol table... use a convention */
            /* Store: rel.pos = text offset, rel.sym = -(sid+1) (negative = string) */
            str_patch_add(ctx, off, sid);
            break;
        }
        /* Check for float immediate */
        if (is_float_imm(&inst->operands[0])) {
            int fok;
            double fval = operand_float_imm(&inst->operands[0], &fok);
            if (is_f32_op(inst)) {
                /* Try FMOV Sd, #imm first, fall back to memory load */
                float f32val = (float)fval;
                if (emit_fmov_s_imm(&ctx->tb, dst, f32val) == 0) {
                    if (rspill) spill_store(dst, rspill);
                    return 0;
                }
                /* Fall through to memory-based loading below */
            }
            if (fok) {
                if (dst < 0 || dst == 31) {
                    emit_load_imm_double(&ctx->tb, 28, fval);
                    spill_store(28, rspill);
                    return 0;
                }
                { int __rc = emit_load_imm_double(&ctx->tb, dst, fval); if (rspill) spill_store(dst, rspill); return __rc; }
            }
        }
        imm = operand_imm(&inst->operands[0], &ok);
        if (!ok) return -1;
        if (dst < 0 || dst == 31) {
            emit_load_imm64(&ctx->tb, 28, imm);
            spill_store(28, rspill);
            return 0;
        }
        { int __rc = emit_load_imm64(&ctx->tb, dst, imm); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_MOV: {
        /* operands[0] = source, operands[1] = destination.
         * Bug fix: when destination is spilled, operand_reg loads the OLD
         * value from the spill slot into X16, clobbering the source if it
         * was also loaded into X16. Fix: use X17 for source, X16 for dest. */
        if (inst->operands[1].type == IR_OPERAND_REG) {
            int mov_dst_id = ssa_id(inst->operands[1].u.reg.id);
            int mov_dst_reg = ssa_to_reg(mov_dst_id);
            if (mov_dst_reg < 0) {
                /* Destination is spilled: load source into X17, copy to X28,
                 * then store X28 to destination spill slot */
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 17);
                emit_orr_reg(&ctx->tb, 28, 31, src0, 1);  /* mov x28, src0 */
                spill_store(28, mov_dst_id);
                return 0;
            }
            /* Destination is in a register: normal path */
            src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            { int __rc = emit_orr_reg(&ctx->tb, mov_dst_reg, 31, src0, 1); if (rspill) spill_store(mov_dst_reg, rspill); return __rc; }
        }
        /* Fallback for non-register destination (shouldn't happen for MOV) */
        src0 = operand_reg(&inst->operands[0]);
        dst = operand_reg(&inst->operands[1]);
        { int __rc = emit_orr_reg(&ctx->tb, dst, 31, src0, 1); if (rspill) spill_store(dst, rspill); return __rc; }
    }

    case IR_OPCODE_ADD:
        if (is_float_op(inst)) {
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            if (is_f32_op(inst)) {
                emit_fmov_sw(&ctx->tb, 0, src0);
                emit_fmov_sw(&ctx->tb, 1, src1);
                emit_fadd_s(&ctx->tb, 0, 0, 1);
                { int __rc = emit_fmov_ws(&ctx->tb, dst, 0); if (rspill) spill_store(dst, rspill); return __rc; }
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fadd(&ctx->tb, 0, 0, 1);
            emit32(&ctx->tb, 0x1E624000U);  /* FCVT S0, D0 */
            emit32(&ctx->tb, 0x1E22C000U);  /* FCVT D0, S0 */
            { int __rc = emit_fmov_xd(&ctx->tb, dst, 0); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        { int __rc = emit_add_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_SUB:
        if (is_float_op(inst)) {
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            if (is_f32_op(inst)) {
                emit_fmov_sw(&ctx->tb, 0, src0);
                emit_fmov_sw(&ctx->tb, 1, src1);
                emit_fsub_s(&ctx->tb, 0, 0, 1);
                { int __rc = emit_fmov_ws(&ctx->tb, dst, 0); if (rspill) spill_store(dst, rspill); return __rc; }
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fsub(&ctx->tb, 0, 0, 1);
            emit32(&ctx->tb, 0x1E624000U);  /* FCVT S0, D0 */
            emit32(&ctx->tb, 0x1E22C000U);  /* FCVT D0, S0 */
            { int __rc = emit_fmov_xd(&ctx->tb, dst, 0); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        { int __rc = emit_sub_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_MUL:
        if (is_float_op(inst)) {
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            if (is_f32_op(inst)) {
                emit_fmov_sw(&ctx->tb, 0, src0);
                emit_fmov_sw(&ctx->tb, 1, src1);
                emit_fmul_s(&ctx->tb, 0, 0, 1);
                { int __rc = emit_fmov_ws(&ctx->tb, dst, 0); if (rspill) spill_store(dst, rspill); return __rc; }
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fmul(&ctx->tb, 0, 0, 1);
            emit32(&ctx->tb, 0x1E624000U);  /* FCVT S0, D0 */
            emit32(&ctx->tb, 0x1E22C000U);  /* FCVT D0, S0 */
            { int __rc = emit_fmov_xd(&ctx->tb, dst, 0); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        /* Zero-extend i32 register operands to clear garbage upper 32 bits.
         * Do NOT zero-extend i64/ptr operands — this truncates large values
         * like file offsets (> 4GB), causing incorrect weight loading. */
        if (inst->operands[0].type == IR_OPERAND_REG &&
            inst->operands[0].u.reg.type == IR_REG_I32) {
            emit32(&ctx->tb, 0x2A0003E0 | ((src0 & 31) << 16) | (src0 & 31));
        }
        if (inst->operands[1].type == IR_OPERAND_REG &&
            inst->operands[1].u.reg.type == IR_REG_I32) {
            emit32(&ctx->tb, 0x2A0003E0 | ((src1 & 31) << 16) | (src1 & 31));
        }
        { int __rc = emit_mul_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_DIV:
        if (is_float_op(inst)) {
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            if (is_f32_op(inst)) {
                emit_fmov_sw(&ctx->tb, 0, src0);
                emit_fmov_sw(&ctx->tb, 1, src1);
                emit_fdiv_s(&ctx->tb, 0, 0, 1);
                { int __rc = emit_fmov_ws(&ctx->tb, dst, 0); if (rspill) spill_store(dst, rspill); return __rc; }
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fdiv(&ctx->tb, 0, 0, 1);
            emit32(&ctx->tb, 0x1E624000U);  /* FCVT S0, D0 */
            emit32(&ctx->tb, 0x1E22C000U);  /* FCVT D0, S0 */
            { int __rc = emit_fmov_xd(&ctx->tb, dst, 0); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        { int __rc = emit_sdiv_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_UDIV:
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        { int __rc = emit_udiv_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_MOD: {
        /* mod a, b = a - (a / b) * b  =>  MSUB Rd=Ra-Rn*Rm */
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        /* MSUB still reads both operands after SDIV, so the quotient must
         * not go into a register that holds one of them.  A spilled result
         * uses X17, which is also the scratch register of a spilled or
         * immediate divisor; the quotient then goes to X28, the scratch
         * register that CONST and CALL already use. */
        int quot = (dst == src0 || dst == src1) ? 28 : dst;
        emit_sdiv_reg(&ctx->tb, quot, src0, src1, 1);
        { int __rc = emit_msub_reg(&ctx->tb, dst, quot, src1, src0, 1); if (rspill) spill_store(dst, rspill); return __rc; }
    }

    case IR_OPCODE_SHL:
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        { int __rc = emit_lsl_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_SHR:
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        { int __rc = emit_asr_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_NEG:
        if (is_float_op(inst)) {
            /* Float negation: FNEG Dd, Ds
             * Encoding: 0001 1110 0 1 0000 1 0000 10 Rn Rd = 0x1E614000 | (Rn<<5) | Rd */
            src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit32(&ctx->tb, 0x1E614000U | (0 << 5) | 0);
            emit_fmov_xd(&ctx->tb, dst, 0);
            if (rspill) spill_store(dst, rspill);
            return 0;
        }
        /* Integer negation: sub dst, xzr, src0 */
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        { int __rc = emit_sub_reg(&ctx->tb, dst, 31, src0, 1);  /* sub rd, xzr, src0 */; if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_NOT:
        src0 = operand_reg(&inst->operands[0]);
        { int __rc = emit_orn_reg(&ctx->tb, dst, 31, src0, 1);  /* orn rd, xzr, src0 */; if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_AND:
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        { int __rc = emit_and_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_OR:
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        { int __rc = emit_orr_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_XOR:
        src0 = operand_reg(&inst->operands[0]);
        src1 = operand_reg_or_imm(ctx, &inst->operands[1]);
        { int __rc = emit_eor_reg(&ctx->tb, dst, src0, src1, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_CMP_EQ:
        if (is_float_cmp(inst)) {
            if (is_f32_op(inst)) {
                /* For f32 comparisons, load operands as single-precision */
                if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                    int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                    src0 = load_int_imm_as_double(ctx, v, 16);
                } else {
                    src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
                }
                if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                    int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                    src1 = load_int_imm_as_double(ctx, v, 17);
                } else {
                    src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
                }
                emit_fmov_sw(&ctx->tb, 0, src0);
                emit_fmov_sw(&ctx->tb, 1, src1);
                emit_fcmp_s(&ctx->tb, 0, 1);
                { int __rc = emit_cset(&ctx->tb, dst, COND_EQ, 1); if (rspill) spill_store(dst, rspill); return __rc; }
            }
            /* For f64 comparisons, load operands as doubles */
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fcmp(&ctx->tb, 0, 1);
            { int __rc = emit_cset(&ctx->tb, dst, COND_EQ, 1); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        emit_cmp_reg(&ctx->tb, src0, src1, 1);
        { int __rc = emit_cset(&ctx->tb, dst, COND_EQ, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_CMP_NE:
        if (is_float_cmp(inst)) {
            /* For float comparisons, load operands as doubles */
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fcmp(&ctx->tb, 0, 1);
            { int __rc = emit_cset(&ctx->tb, dst, COND_NE, 1); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        emit_cmp_reg(&ctx->tb, src0, src1, 1);
        { int __rc = emit_cset(&ctx->tb, dst, COND_NE, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_CMP_LT:
        if (is_float_cmp(inst)) {
            /* For float comparisons, load operands as doubles */
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fcmp(&ctx->tb, 0, 1);
            { int __rc = emit_cset(&ctx->tb, dst, COND_LT, 1); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        emit_cmp_reg(&ctx->tb, src0, src1, 1);
        { int __rc = emit_cset(&ctx->tb, dst, COND_LT, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_CMP_LE:
        if (is_float_cmp(inst)) {
            /* For float comparisons, load operands as doubles */
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fcmp(&ctx->tb, 0, 1);
            { int __rc = emit_cset(&ctx->tb, dst, COND_LE, 1); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        emit_cmp_reg(&ctx->tb, src0, src1, 1);
        { int __rc = emit_cset(&ctx->tb, dst, COND_LE, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_CMP_GT:
        if (is_float_cmp(inst)) {
            /* For float comparisons, load operands as doubles */
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fcmp(&ctx->tb, 0, 1);
            { int __rc = emit_cset(&ctx->tb, dst, COND_GT, 1); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        emit_cmp_reg(&ctx->tb, src0, src1, 1);
        { int __rc = emit_cset(&ctx->tb, dst, COND_GT, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_CMP_GE:
        if (is_float_cmp(inst)) {
            /* For float comparisons, load operands as doubles */
            if (inst->operands[0].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[0])) {
                int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
                src0 = load_int_imm_as_double(ctx, v, 16);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
            if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
                int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
                src1 = load_int_imm_as_double(ctx, v, 17);
            } else {
                src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
            }
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit_fmov_dx(&ctx->tb, 1, src1);
            emit_fcmp(&ctx->tb, 0, 1);
            { int __rc = emit_cset(&ctx->tb, dst, COND_GE, 1); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        emit_cmp_reg(&ctx->tb, src0, src1, 1);
        { int __rc = emit_cset(&ctx->tb, dst, COND_GE, 1); if (rspill) spill_store(dst, rspill); return __rc; }

    case IR_OPCODE_BR: {
        /* b label — emit placeholder, save patch for resolution */
        size_t off = ctx->tb.size;
        emit_b(&ctx->tb, 0);
        if (inst->noperands > 0 && inst->operands[0].type == IR_OPERAND_LABEL) {
            patch_list_add(&ctx->patches, off, inst->operands[0].u.label, -1);
        }
        break;
    }

    case IR_OPCODE_BR_COND: {
        /* test cond; if false, jump to $else; if true, jump to $then */
        src0 = operand_reg(&inst->operands[0]);
        /* CBZ Xt, $else — if cond==0, branch to else */
        size_t off = ctx->tb.size;
        uint32_t cbz = (1U << 31) | (0x34U << 24) | (src0 & 31);
        emit32(&ctx->tb, cbz);
        if (inst->noperands > 2 && inst->operands[2].type == IR_OPERAND_LABEL) {
            patch_list_add(&ctx->patches, off, inst->operands[2].u.label, src0);
        }
        /* B $then — unconditional branch to then block */
        size_t off2 = ctx->tb.size;
        emit_b(&ctx->tb, 0);
        if (inst->noperands > 1 && inst->operands[1].type == IR_OPERAND_LABEL) {
            patch_list_add(&ctx->patches, off2, inst->operands[1].u.label, -1);
        }
        break;
    }

    case IR_OPCODE_RET:
        /* Move return value to X0 if needed */
        if (inst->noperands > 0 && inst->operands[0].type == IR_OPERAND_IMM) {
            if (is_float_imm(&inst->operands[0])) {
                /* Float constant: load raw IEEE 754 bits directly into X0 */
                int fok; double fval = operand_float_imm(&inst->operands[0], &fok);
                union { double d; uint64_t u; } pun;
                pun.d = fval;
                emit_load_imm64(&ctx->tb, 0, (int64_t)pun.u);
            } else {
                int ok;
                int64_t val = operand_imm(&inst->operands[0], &ok);
                if (ok) emit_load_imm64(&ctx->tb, 0, val);
            }
        } else if (inst->noperands > 0) {
            src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            if (src0 != 0) {
                emit_orr_reg(&ctx->tb, 0, 31, src0, 1);
            }
            /* If returning a float, also move X0 -> D0 for C ABI compatibility.
             * Check the operand type (register type or float immediate). */
            int ret_is_float = 0;
            if (inst->operands[0].type == IR_OPERAND_REG) {
                if (inst->operands[0].u.reg.type == IR_REG_F32 ||
                    inst->operands[0].u.reg.type == IR_REG_F64) {
                    ret_is_float = 1;
                }
            } else if (inst->operands[0].type == IR_OPERAND_IMM) {
                if (is_float_imm(&inst->operands[0])) {
                    ret_is_float = 1;
                }
            }
            if (ret_is_float) {
                emit_fmov_dx(&ctx->tb, 0, 0);  /* D0 = X0 */
            }
        }
        /* emit_epilogue does "mov sp, x29" which restores SP past all
         * stack allocations, so no manual spill dealloc needed. */
        emit_epilogue(ctx, ctx->max_ssa);
        break;

    case IR_OPCODE_CALL:
        {
            /* Last operand is callee name, preceding operands are args */
            int nargs = inst->noperands - 1;
            const char *callee = NULL;
            if (inst->noperands > 0 &&
                inst->operands[inst->noperands - 1].type == IR_OPERAND_IMM &&
                inst->operands[inst->noperands - 1].u.imm.type == IR_IMM_STR) {
                callee = inst->operands[inst->noperands - 1].u.imm.u.str;
            }

            /* Handle builtins: print, println */
            if (callee && (strcmp(callee, "print") == 0 ||
                           strcmp(callee, "println") == 0)) {
                int is_println = (strcmp(callee, "println") == 0);
                /* Save caller-saved registers around builtin calls */
                emit_caller_save(ctx);
                if (nargs > 0) {
                    ir_operand_t *arg = &inst->operands[0];
                    if (arg->type == IR_OPERAND_IMM &&
                        arg->u.imm.type == IR_IMM_STR) {
                        /* String argument */
                        const char *str = arg->u.imm.u.str ? arg->u.imm.u.str : "";
                        if (is_println) {
                            /* println(string): use puts (adds newline) */
                            int sid = add_string(ctx, str);
                            size_t off = ctx->tb.size;
                            emit32(&ctx->tb, (1U << 28) | 0);
                            str_patch_add(ctx, off, sid);
                            int si = add_sym(ctx->code, ARCH_SYM_GLOBAL, "puts", 0, 0);
                            off_t rp = ctx->tb.size;
                            emit_bl(&ctx->tb, 0);
                            add_rel(ctx->code, ARCH_REL_BRANCH, rp, si);
                        } else {
                            /* print(string): use printf with the string as
                             * the format string directly (no %s needed).
                             * This avoids variadic ABI issues with X1. */
                            int sid_str = add_string(ctx, str);
                            size_t off = ctx->tb.size;
                            emit32(&ctx->tb, (1U << 28) | 0);  /* ADR X0, #0 */
                            str_patch_add(ctx, off, sid_str);
                            /* BL printf */
                            int si = add_sym(ctx->code, ARCH_SYM_GLOBAL, "printf", 0, 0);
                            off_t rp = ctx->tb.size;
                            emit_bl(&ctx->tb, 0);
                            add_rel(ctx->code, ARCH_REL_BRANCH, rp, si);
                        }
                    } else {
                        /* Integer argument: convert to string at compile time
                         * if it's a constant, or use printf for variables.
                         * For constants: puts("42\n") — simple and correct.
                         * For variables: printf("%d\n", val) */
                        int ok;
                        int64_t val = operand_imm(arg, &ok);
                        if (ok) {
                            /* Constant: the digits are a string of the
                             * program.  println hands it to puts, which
                             * adds the line break; print hands it to
                             * printf as the format (digits and a minus
                             * sign only).  Both used to go to puts, and
                             * println with a line break of its own: an
                             * empty line after println(42), a line break
                             * after print(42). */
                            char buf[32];
                            snprintf(buf, sizeof(buf), "%lld", (long long)val);
                            int sid = add_string(ctx, buf);
                            size_t off = ctx->tb.size;
                            emit32(&ctx->tb, (1U << 28) | 0);
                            str_patch_add(ctx, off, sid);
                            int si = add_sym(ctx->code, ARCH_SYM_GLOBAL,
                                             is_println ? "puts" : "printf", 0, 0);
                            off_t rp = ctx->tb.size;
                            emit_bl(&ctx->tb, 0);
                            add_rel(ctx->code, ARCH_REL_BRANCH, rp, si);
                        } else {
                            /* Variable: macOS arm64 printf is variadic —
                             * arguments go on the stack, not in X1. */
                            int is_float = is_float_imm(arg) ||
                                (arg->type == IR_OPERAND_REG &&
                                 (arg->u.reg.type == IR_REG_F64 ||
                                  arg->u.reg.type == IR_REG_F32));
                            const char *fmt;
                            if (is_float) {
                                fmt = is_println ? "%f\n" : "%f";
                            } else {
                                /* %lld: the value has 64 bits (%d printed
                                 * the low 32). */
                                fmt = is_println ? "%lld\n" : "%lld";
                            }
                            /* Load value */
                            int val_reg;
                            if (is_float && arg->type == IR_OPERAND_IMM) {
                                int fok;
                                double fv = operand_float_imm(arg, &fok);
                                if (fok) {
                                    emit_load_imm_double(&ctx->tb, 8, fv);
                                    val_reg = 8;
                                } else {
                                    val_reg = 31;
                                }
                            } else if (arg->type == IR_OPERAND_IMM) {
                                int ok;
                                int64_t v = operand_imm(arg, &ok);
                                if (ok) {
                                    emit_load_imm64(&ctx->tb, 8, v);
                                    val_reg = 8;
                                } else {
                                    val_reg = 31;
                                }
                            } else {
                                val_reg = operand_reg(arg);
                            }
                            /* Store value to [sp] (variadic arg area at [SP, #0]) */
                            emit32(&ctx->tb, 0xF9000000 | (31 << 5) | (val_reg & 31));
                            /* Linux passes the value of a variadic call
                             * in a register: X1, or D0 for a float.  The
                             * registers do no harm on macOS, which reads
                             * the stack. */
                            if (is_float) {
                                emit_fmov_dx(&ctx->tb, 0, val_reg);
                            } else if ((val_reg & 31) != 1) {
                                emit_orr_reg(&ctx->tb, 1, 31, val_reg, 1);
                            }
                            /* X0 = format string */
                            int sid_fmt = add_string(ctx, fmt);
                            size_t off1 = ctx->tb.size;
                            emit32(&ctx->tb, (1U << 28) | 0);
                            str_patch_add(ctx, off1, sid_fmt);
                            /* BL printf */
                            int si = add_sym(ctx->code, ARCH_SYM_GLOBAL, "printf", 0, 0);
                            off_t rp = ctx->tb.size;
                            emit_bl(&ctx->tb, 0);
                            add_rel(ctx->code, ARCH_REL_BRANCH, rp, si);
                        }
                    }
                }
                /* Restore caller-saved registers after builtin call */
                emit_caller_restore(ctx);
                break;
            }
            /* Save caller-saved registers using FP-relative addressing.
             * This avoids overlapping with spill slots on the stack. */
            int max_cs = ctx->max_ssa < 15 ? ctx->max_ssa : 15;
            int n_cs = max_cs + 1;
            if (n_cs % 2 != 0) n_cs++;
            int save_size = 0;  /* No dynamic stack allocation needed */
            /* Save caller-saved regs at [FP, #(-96 - i*8)] (in runtime scratch) */
            for (int i = 0; i <= max_cs; i++) {
                int off = -1120 - i * 8;
                if (off >= -256 && off <= 255) {
                    uint32_t str = (0xF8U << 24) | ((off & 0x1FF) << 12) | (29 << 5) | i;
                    emit32(&ctx->tb, str);
                } else {
                    emit_load_imm64(&ctx->tb, 16, off);
                    emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                    uint32_t str = (0xF9U << 24) | (0 << 10) | (16 << 5) | i;
                    emit32(&ctx->tb, str);
                }
            }

            /* Move arguments to argument registers X0-X7.
             * Single-phase approach: load directly from saved slots or
             * spill slots into argument registers. This avoids using
             * X8-X15 as scratch registers, which may hold live SSA values.
             * Caller-saved registers (X0-X15) are already saved at
             * FP-1120-i*8, so we can safely read from those slots. */
            for (int i = 0; i < nargs && i < 8; i++) {
                ir_operand_t *arg = &inst->operands[i];
                if (arg->type == IR_OPERAND_IMM && arg->u.imm.type == IR_IMM_STR) {
                    const char *str = arg->u.imm.u.str ? arg->u.imm.u.str : "";
                    int sid = add_string(ctx, str);
                    size_t off = ctx->tb.size;
                    uint32_t adr = (1U << 28) | (arg_regs[i] & 31);
                    emit32(&ctx->tb, adr);
                    str_patch_add(ctx, off, sid);
                } else if (arg->type == IR_OPERAND_IMM) {
                    if (is_float_imm(arg)) {
                        int fok;
                        double fval = operand_float_imm(arg, &fok);
                        if (fok) {
                            emit_load_imm_double(&ctx->tb, arg_regs[i], fval);
                        }
                    } else {
                        int ok;
                        int64_t val = operand_imm(arg, &ok);
                        if (ok) emit_load_imm64(&ctx->tb, arg_regs[i], val);
                    }
                } else if (arg->type == IR_OPERAND_REG) {
                    int id = ssa_id(arg->u.reg.id);
                    int src_reg = ssa_to_reg(id);
                    if (src_reg < 0) {
                        /* Spilled: load from spill slot directly into arg reg */
                        spill_load(id, arg_regs[i]);
                    } else if (src_reg < 19) {
                        /* Caller-saved (X0-X15): load from saved slot at
                         * FP-1120-src_reg*8 directly into arg reg */
                        int off = -1120 - src_reg * 8;
                        if (off >= -256 && off <= 255) {
                            uint32_t ldr = (0xF8U << 24) | (1U << 22) | ((off & 0x1FF) << 12) | (29 << 5) | (arg_regs[i] & 31);
                            emit32(&ctx->tb, ldr);
                        } else {
                            emit_load_imm64(&ctx->tb, 16, off);
                            emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                            uint32_t ldr = (0xF9U << 24) | (1U << 22) | (0 << 10) | ((16 & 31) << 5) | (arg_regs[i] & 31);
                            emit32(&ctx->tb, ldr);
                        }
                    } else {
                        /* Callee-saved (X19-X28): move directly */
                        if (src_reg != arg_regs[i]) {
                            emit_orr_reg(&ctx->tb, arg_regs[i], 31, src_reg, 1);
                        }
                    }
                }
            }

            /* Move float arguments to D registers for C ABI compatibility.
             * For f32 libc functions (sqrtf, etc.): FMOV D,X then FCVT S,D
             * to convert f64 to f32 before calling.
             * For user-defined alang functions: just FMOV D,X (float bits as int). */
            int is_f32_libc = callee && is_libc_float_function(callee);
            for (int i = 0; i < nargs && i < 8; i++) {
                ir_operand_t *arg = &inst->operands[i];
                int arg_is_float = 0;
                if (arg->type == IR_OPERAND_REG) {
                    if (arg->u.reg.type == IR_REG_F32 || arg->u.reg.type == IR_REG_F64) {
                        arg_is_float = 1;
                    }
                } else if (arg->type == IR_OPERAND_IMM) {
                    if (is_float_imm(arg)) {
                        arg_is_float = 1;
                    }
                }
                if (arg_is_float) {
                    /* FMOV Di, Xi: move float bits from X register to D register */
                    emit32(&ctx->tb, 0x9E670000U | ((arg_regs[i] & 31) << 5) | (i & 31));
                    if (is_f32_libc) {
                        /* FCVT Si, Di: narrow f64 to f32 for sqrtf/expf/etc. */
                        emit32(&ctx->tb, 0x1E624000U | (i << 5) | i);
                    }
                }
            }

            /* Push stack arguments (args 8+) onto the stack.
             * AAPCS64: stack args go at [SP, #0], [SP, #8], ... */
            int n_stack_args = nargs > 8 ? nargs - 8 : 0;
            if (n_stack_args > 0) {
                int stack_arg_size = (n_stack_args * 8 + 15) & ~15;
                /* SUB SP, SP, #stack_arg_size */
                if (stack_arg_size <= 0xFFF) {
                    emit32(&ctx->tb, (1U<<31)|(0x51U<<24)|((stack_arg_size&0xFFF)<<10)|(31U<<5)|31);
                } else {
                    emit_load_imm64(&ctx->tb, 17, stack_arg_size);
                    emit32(&ctx->tb, (1U<<31)|(0xD1U<<24)|0x003FC000U|(31U<<5)|31);
                    /* SUB SP, SP, X17 */
                    emit32(&ctx->tb, (1U<<31)|(0xCBU<<24)|((17&31)<<16)|(31U<<5)|31);
                }
                /* Store args 8..nargs-1 at [SP, #(i-8)*8] */
                for (int i = 8; i < nargs; i++) {
                    ir_operand_t *arg = &inst->operands[i];
                    int val_reg = 31;
                    if (arg->type == IR_OPERAND_IMM && arg->u.imm.type == IR_IMM_STR) {
                        const char *str = arg->u.imm.u.str ? arg->u.imm.u.str : "";
                        int sid = add_string(ctx, str);
                        size_t off = ctx->tb.size;
                        emit32(&ctx->tb, (1U << 28) | 17);
                        str_patch_add(ctx, off, sid);
                        val_reg = 17;
                    } else if (arg->type == IR_OPERAND_IMM) {
                        int ok;
                        int64_t val = operand_imm(arg, &ok);
                        if (ok) {
                            emit_load_imm64(&ctx->tb, 17, val);
                            val_reg = 17;
                        }
                    } else if (arg->type == IR_OPERAND_REG) {
                        int id = ssa_id(arg->u.reg.id);
                        int src_reg = ssa_to_reg(id);
                        if (src_reg < 0) {
                            spill_load(id, 17);
                            val_reg = 17;
                        } else if (src_reg < 19) {
                            /* Caller-saved: reload from FP-relative saved slot */
                            int off = -1120 - src_reg * 8;
                            if (off >= -256 && off <= 255) {
                                uint32_t ldr = (0xF8U<<24)|(1U<<22)|((off&0x1FF)<<12)|(29<<5)|17;
                                emit32(&ctx->tb, ldr);
                            } else {
                                emit_load_imm64(&ctx->tb, 16, off);
                                emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                                uint32_t ldr = (0xF9U<<24)|(1U<<22)|(0<<10)|((16&31)<<5)|17;
                                emit32(&ctx->tb, ldr);
                            }
                            val_reg = 17;
                        } else {
                            val_reg = src_reg;
                        }
                    }
                    int off = (i - 8) * 8;
                    uint32_t str_insn = (0xF9U<<24)|(((off/8)&0xFFF)<<10)|(31U<<5)|(val_reg&31);
                    emit32(&ctx->tb, str_insn);
                }
            }

            /* Find or create symbol */
            int symidx = -1;
            if (callee) {
                for (int i = 0; i < ctx->code->sym.n; i++) {
                    if (ctx->code->sym.syms[i].label &&
                        strcmp(ctx->code->sym.syms[i].label, callee) == 0) {
                        symidx = i;
                        break;
                    }
                }
                if (symidx < 0) {
                    symidx = add_sym(ctx->code, ARCH_SYM_FUNC, callee, 0, 0);
                }
            }

            /* BL (branch with link) */
            off_t relpos = ctx->tb.size;
            emit_bl(&ctx->tb, 0);  /* placeholder, resolved by relocation */
            if (symidx >= 0) {
                add_rel(ctx->code, ARCH_REL_BRANCH, relpos, symidx);
            }

            /* Pop stack arguments (args 8+) FIRST, before saving return value,
             * so SP is at the correct position for all subsequent saves/loads. */
            if (n_stack_args > 0) {
                int stack_arg_size = (n_stack_args * 8 + 15) & ~15;
                if (stack_arg_size <= 0xFFF) {
                    emit32(&ctx->tb, (1U<<31)|(0x11U<<24)|((stack_arg_size&0xFFF)<<10)|(31U<<5)|31);
                } else {
                    emit_load_imm64(&ctx->tb, 17, stack_arg_size);
                    emit32(&ctx->tb, (1U<<31)|(0x8BU<<24)|((17&31)<<16)|(31U<<5)|31);
                }
            }

            /* Save return value to extra stack slot */
            {
                int str_eq_ret_off = -1120 - (max_cs + 1) * 8;
                if (str_eq_ret_off >= -256 && str_eq_ret_off <= 255) {
                    uint32_t str = (0xF8U << 24) | ((str_eq_ret_off & 0x1FF) << 12) | (29 << 5) | 0;
                    emit32(&ctx->tb, str);
                } else {
                    emit_load_imm64(&ctx->tb, 16, str_eq_ret_off);
                    emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                    uint32_t str = (0xF9U << 24) | (0 << 10) | ((16 & 31) << 5) | 0;
                    emit32(&ctx->tb, str);
                }
            }

            /* If this call returns a float, move D0 -> X0 first.
             * C library functions return floats in D0/S0 (AArch64 ABI),
             * but our backend stores float bits in X registers.
             * User-defined alang functions already put float bits in X0. */
            if (dst != 31 && callee && is_libc_float_function(callee)) {
                /* sqrtf returns f32 in S0. FCVT D0, S0 to widen to f64. */
                emit32(&ctx->tb, 0x1E22C000U);
                /* FMOV X0, D0 */
                emit32(&ctx->tb, 0x9E660000U);
            }

            /* Save return value FIRST: STR X0, [FP, #(-96 - (max_cs+1)*8)] */
            if (dst != 31) {
                int ret_off = -1120 - (max_cs + 1) * 8;
                if (ret_off >= -256 && ret_off <= 255) {
                    uint32_t str = (0xF8U << 24) | ((ret_off & 0x1FF) << 12) | (29 << 5) | 0;
                    emit32(&ctx->tb, str);
                } else {
                    emit_load_imm64(&ctx->tb, 16, ret_off);
                    emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                    uint32_t str = (0xF9U << 24) | (0 << 10) | (16 << 5) | 0;
                    emit32(&ctx->tb, str);
                }
            }
            /* Restore caller-saved registers from FP-relative slots */
            for (int i = 0; i <= max_cs; i++) {
                int off = -1120 - i * 8;
                if (off >= -256 && off <= 255) {
                    uint32_t ldr = (0xF8U << 24) | (1U << 22) | ((off & 0x1FF) << 12) | (29 << 5) | i;
                    emit32(&ctx->tb, ldr);
                } else {
                    emit_load_imm64(&ctx->tb, 16, off);
                    emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                    uint32_t ldr = (0xF9U << 24) | (1U << 22) | (0 << 10) | (16 << 5) | i;
                    emit32(&ctx->tb, ldr);
                }
            }
            /* Load return value into X28 first (callee-saved, safe from
             * caller-saved restore). If destination is spilled, store
             * directly to spill slot to avoid overwriting live registers.
             * If destination is in a register, move from X28. */
            if (dst != 31) {
                int ret_off = -1120 - (max_cs + 1) * 8;
                if (ret_off >= -256 && ret_off <= 255) {
                    /* LDR X28, [X29, #ret_off] */
                    uint32_t ldr = (0xF8U << 24) | (1U << 22) | ((ret_off & 0x1FF) << 12) | (29 << 5) | 28;
                    emit32(&ctx->tb, ldr);
                } else {
                    emit_load_imm64(&ctx->tb, 16, ret_off);
                    emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                    /* LDR X28, [X16] */
                    uint32_t ldr = (0xF9U << 24) | (1U << 22) | (0 << 10) | (16 << 5) | 28;
                    emit32(&ctx->tb, ldr);
                }
                if (rspill) {
                    /* Destination is spilled: store X28 to spill slot directly */
                    spill_store(28, rspill);
                    /* Clear rspill to prevent fall-through spill_store from
                     * overwriting with X17 (dst default for spilled values) */
                    rspill = 0;
                } else {
                    /* Destination is in a register: move X28 to dst */
                    if (dst != 28) {
                        emit_orr_reg(&ctx->tb, dst, 31, 28, 1);
                    }
                }
            }
            break;
        }

    case IR_OPCODE_PREFETCH: {
        /* PRFM PLDL1KEEP, [Xn]
         * Prefetch for load into L1 cache.
         * Encoding: 11111001 10100000 011000 00 Rn Rt(=31)
         * = 0xF9800800 | (Rn << 5)
         * Operand 0 = address register
         */
        if (inst->noperands >= 1 && inst->operands[0].type == IR_OPERAND_REG) {
            int src = ssa_to_reg(ssa_id(inst->operands[0].u.reg.id));
            if (src < 0) {
                /* Spilled: load into X8 first */
                spill_load(ssa_id(inst->operands[0].u.reg.id), 8);
                src = 8;
            }
            /* PRFM PLDL1KEEP, [Xsrc] */
            emit32(&ctx->tb, 0xF9800800u | ((src & 31) << 5));
        }
        break;
    }
    case IR_OPCODE_SYSCALL: {
        /* __syscall(n, a0, a1, a2, a3, a4, a5)
         * On macOS aarch64: x16 = syscall number, x0-x5 = args, svc #0x80
         * Save caller-saved regs, set up args, svc, restore.
         * Operand 0 = syscall number, operands 1-6 = args */
        int nargs = inst->noperands;
        int dst = 31;
        if (inst->result.n > 0 && inst->result.reg[0].id) {
            dst = ssa_to_reg(ssa_id(inst->result.reg[0].id));
        }

        /* Calculate save size (same as emit_caller_save) */
        int max_cs = ctx->max_ssa < 15 ? ctx->max_ssa : 15;
        int n_cs = max_cs + 1;
        if (n_cs % 2 != 0) n_cs++;
        int save_size = 0;

        /* SUB SP, SP, #save_size */
        {
            uint32_t sub = (1U << 31) | (0x51U << 24) |
                          ((save_size & 0xFFF) << 10) | (31U << 5) | 31;
            emit32(&ctx->tb, sub);
        }
        /* Save caller-saved registers: STR xi, [FP, #-1120-i*8] */
        for (int i = 0; i <= max_cs; i++) {
            int off = -1120 - i * 8;
            if (off >= -256 && off <= 255) {
                uint32_t str = (0xF8U << 24) | ((off & 0x1FF) << 12) | (29 << 5) | i;
                emit32(&ctx->tb, str);
            } else {
                int scratch = (i == 16) ? 17 : 16;
                emit_load_imm64(&ctx->tb, scratch, off);
                emit_add_reg(&ctx->tb, scratch, 29, scratch, 1);
                uint32_t str = (0xF9U << 24) | (0 << 10) | ((scratch & 31) << 5) | i;
                emit32(&ctx->tb, str);
            }
        }

        /* Load syscall number into X16 (macOS) or X8 (Linux) */
        int sys_reg = (g_target_os == 1) ? 8 : 16;
        if (nargs > 0) {
            ir_operand_t *num = &inst->operands[0];
            if (num->type == IR_OPERAND_IMM) {
                int ok;
                int64_t val = operand_imm(num, &ok);
                if (ok) emit_load_imm64(&ctx->tb, sys_reg, val);
            } else if (num->type == IR_OPERAND_REG) {
                int src = ssa_to_reg(ssa_id(num->u.reg.id));
                if (src >= 0 && src < 19) {
                    int off = -1120 - src * 8;
                    if (off >= -256 && off <= 255) {
                        uint32_t ldr = (0xF8U << 24) | (1U << 22) | ((off & 0x1FF) << 12) | (29 << 5) | sys_reg;
                        emit32(&ctx->tb, ldr);
                    } else {
                        emit_load_imm64(&ctx->tb, 17, off);
                        emit_add_reg(&ctx->tb, 17, 29, 17, 1);
                        uint32_t ldr = (0xF9U << 24) | (1U << 22) | (0 << 10) | ((17 & 31) << 5) | sys_reg;
                        emit32(&ctx->tb, ldr);
                    }
                } else if (src < 0) {
                    spill_load(ssa_id(num->u.reg.id), sys_reg);
                } else {
                    if (src != sys_reg) emit_orr_reg(&ctx->tb, sys_reg, 31, src, 1);
                }
            }
        }

        /* Load arguments into X0-X5 */
        int arg_regs[] = {0, 1, 2, 3, 4, 5};
        for (int i = 1; i < nargs && i < 7; i++) {
            ir_operand_t *arg = &inst->operands[i];
            if (arg->type == IR_OPERAND_IMM &&
                arg->u.imm.type == IR_IMM_STR) {
                /* String argument: emit ADR to load string address */
                const char *str = arg->u.imm.u.str ? arg->u.imm.u.str : "";
                int sid = add_string(ctx, str);
                size_t off = ctx->tb.size;
                uint32_t adr = (1U << 28) | (arg_regs[i-1] & 31);
                emit32(&ctx->tb, adr);
                str_patch_add(ctx, off, sid);
            } else if (arg->type == IR_OPERAND_IMM) {
                int ok;
                int64_t val = operand_imm(arg, &ok);
                if (ok) emit_load_imm64(&ctx->tb, arg_regs[i-1], val);
            } else if (arg->type == IR_OPERAND_REG) {
                int src = ssa_to_reg(ssa_id(arg->u.reg.id));
                if (src >= 0 && src < 19) {
                    int off = -1120 - src * 8;
                    if (off >= -256 && off <= 255) {
                        uint32_t ldr = (0xF8U << 24) | (1U << 22) | ((off & 0x1FF) << 12) | (29 << 5) | arg_regs[i-1];
                        emit32(&ctx->tb, ldr);
                    } else {
                        emit_load_imm64(&ctx->tb, 17, off);
                        emit_add_reg(&ctx->tb, 17, 29, 17, 1);
                        uint32_t ldr = (0xF9U << 24) | (1U << 22) | (0 << 10) | ((17 & 31) << 5) | arg_regs[i-1];
                        emit32(&ctx->tb, ldr);
                    }
                } else if (src < 0) {
                    spill_load(ssa_id(arg->u.reg.id), arg_regs[i-1]);
                } else {
                    if (src != arg_regs[i-1]) emit_orr_reg(&ctx->tb, arg_regs[i-1], 31, src, 1);
                }
            }
        }

        /* svc: macOS uses #0x80, Linux uses #0 */
        if (g_target_os == 1) {
            emit32(&ctx->tb, 0xD4000001);  /* svc #0 (Linux) */
        } else {
            emit32(&ctx->tb, 0xD4001001);  /* svc #0x80 (macOS) */
            /* On macOS, syscalls set carry flag on error and return positive
             * errno in X0. Convert to negative errno (POSIX/Linux style)
             * for consistent error handling across platforms.
             *   - CC (carry clear = success): X0 = X0 (unchanged)
             *   - CS (carry set = error):     X0 = -X0 (negated)
             * This comment was here without the instruction. */
            emit32(&ctx->tb, 0xDA803400);  /* cneg x0, x0, cs */
        }

        /* Save return value (X0) to FP-relative slot */
        {
            int svc_ret_off = -1120 - (max_cs + 1) * 8;
            if (svc_ret_off >= -256 && svc_ret_off <= 255) {
                uint32_t str = (0xF8U << 24) | ((svc_ret_off & 0x1FF) << 12) | (29 << 5) | 0;
                emit32(&ctx->tb, str);
            } else {
                emit_load_imm64(&ctx->tb, 16, svc_ret_off);
                emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                uint32_t str = (0xF9U << 24) | (0 << 10) | ((16 & 31) << 5) | 0;
                emit32(&ctx->tb, str);
            }
        }

        /* Restore caller-saved registers: LDR xi, [FP, #-1120-i*8] */
        for (int i = 0; i <= max_cs; i++) {
            int off = -1120 - i * 8;
            if (off >= -256 && off <= 255) {
                uint32_t ldr = (0xF8U << 24) | (1U << 22) | ((off & 0x1FF) << 12) | (29 << 5) | i;
                emit32(&ctx->tb, ldr);
            } else {
                emit_load_imm64(&ctx->tb, 16, off);
                emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                uint32_t ldr = (0xF9U << 24) | (1U << 22) | (0 << 10) | ((16 & 31) << 5) | i;
                emit32(&ctx->tb, ldr);
            }
        }

        /* Load return value from FP-relative slot */
        if (dst < 0) {
            /* Spilled: load into X17; spill_store(17, rspill) below writes
             * it to the spill slot.  This used to load into X16, so the
             * store below saved whatever X17 held and the result was lost. */
            int ret_off = -1120 - (max_cs + 1) * 8;
            if (ret_off >= -256 && ret_off <= 255) {
                uint32_t ldr = (0xF8U << 24) | (1U << 22) | ((ret_off & 0x1FF) << 12) | (29 << 5) | 17;
                emit32(&ctx->tb, ldr);
            } else {
                emit_load_imm64(&ctx->tb, 16, ret_off);
                emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                uint32_t ldr = (0xF9U << 24) | (1U << 22) | (0 << 10) | ((16 & 31) << 5) | 17;
                emit32(&ctx->tb, ldr);
            }
        } else if (dst != 31) {
            int ret_off = -1120 - (max_cs + 1) * 8;
            if (ret_off >= -256 && ret_off <= 255) {
                uint32_t ldr = (0xF8U << 24) | (1U << 22) | ((ret_off & 0x1FF) << 12) | (29 << 5) | dst;
                emit32(&ctx->tb, ldr);
            } else {
                emit_load_imm64(&ctx->tb, 16, ret_off);
                emit_add_reg(&ctx->tb, 16, 29, 16, 1);
                uint32_t ldr = (0xF9U << 24) | (1U << 22) | (0 << 10) | ((16 & 31) << 5) | dst;
                emit32(&ctx->tb, ldr);
            }
        }

        /* ADD SP, SP, #save_size (restore SP) */
        {
            uint32_t add = (1U << 31) | (0x11U << 24) |
                          ((save_size & 0xFFF) << 10) | (31U << 5) | 31;
            emit32(&ctx->tb, add);
        }
        if (rspill) {
            /* Return value was loaded into X17 (dst=17 for spilled results).
             * Store it to the spill slot. The old condition (dst < 0) was
             * never true because dst was changed to 17 by line 1266. */
            spill_store(17, rspill);
            rspill = 0;
        }
        break;
    }

    case IR_OPCODE_STR_EQ: {
        /* __str_eq(s1, s2) — inline byte-by-byte string comparison.
         * Returns 1 if equal, 0 if not.
         * IMPORTANT: Save X0-X5 FIRST, then load operands from saved
         * stack slots (same pattern as CALL). This prevents clobbering
         * live SSA values that happen to be in X0-X5. */
        int dst = 31;
        if (inst->result.n > 0 && inst->result.reg[0].id) {
            dst = ssa_to_reg(ssa_id(inst->result.reg[0].id));
        }

        /* Step 1: Save X0-X5 and X16 to a 64-byte stack frame FIRST */
        emit32(&ctx->tb, (1U << 31) | (0x51U << 24) | ((64 & 0xFFF) << 10) | (31U << 5) | 31);  /* SUB SP, SP, #64 */
        emit32(&ctx->tb, 0xA90007E0);  /* STP X0, X1, [SP, #0] */
        emit32(&ctx->tb, 0xA9010FE2);  /* STP X2, X3, [SP, #16] */
        emit32(&ctx->tb, 0xA90217E4);  /* STP X4, X5, [SP, #32] */
        emit32(&ctx->tb, 0xF9000000 | (6 << 10) | (31 << 5) | 16);  /* STR X16, [SP, #48] */

        /* Step 2: Load operands into X0, X1 from saved stack slots if needed.
         * Same two-phase approach as CALL: first load to scratch (X2/X3),
         * then move to X0/X1. */
        int arg_regs[] = {0, 1};
        for (int i = 0; i < inst->noperands && i < 2; i++) {
            ir_operand_t *arg = &inst->operands[i];
            int target = arg_regs[i];
            if (arg->type == IR_OPERAND_IMM && arg->u.imm.type == IR_IMM_STR) {
                /* String constant: emit ADR directly to target */
                const char *str = arg->u.imm.u.str ? arg->u.imm.u.str : "";
                int sid = add_string(ctx, str);
                size_t off = ctx->tb.size;
                uint32_t adr = (1U << 28) | (target & 31);
                emit32(&ctx->tb, adr);
                str_patch_add(ctx, off, sid);
            } else if (arg->type == IR_OPERAND_IMM) {
                int ok;
                int64_t val = operand_imm(arg, &ok);
                if (ok) emit_load_imm64(&ctx->tb, target, val);
            } else if (arg->type == IR_OPERAND_REG) {
                int id = ssa_id(arg->u.reg.id);
                int src = ssa_to_reg(id);
                if (src < 0) {
                    /* Spilled: load from spill area to target */
                    spill_load(id, target);
                } else if (src < 6) {
                    /* Was in X0-X5: reload from saved stack slot */
                    int off = src * 8;
                    emit32(&ctx->tb, 0xF9400000 | ((off / 8 & 0xFFF) << 10) | (31 << 5) | target);
                } else if (src >= 6 && src < 19) {
                    /* In X6-X18 (caller-saved but not clobbered by STR_EQ): move directly */
                    if (src != target) emit_orr_reg(&ctx->tb, target, 31, src, 1);
                } else {
                    /* Callee-saved (X19-X28): move directly */
                    if (src != target) emit_orr_reg(&ctx->tb, target, 31, src, 1);
                }
            }
        }

        /* Step 3: Comparison loop (X3=index, W2=s1 byte, W4=s2 byte) */
        emit32(&ctx->tb, 0xD2800003);  /* MOV X3, #0 */
        size_t loop_start = ctx->tb.size;
        emit32(&ctx->tb, 0x38606800 | (3 << 16) | (0 << 5) | 2);  /* LDRB W2, [X0, X3] */
        emit32(&ctx->tb, 0x38606800 | (3 << 16) | (1 << 5) | 4);  /* LDRB W4, [X1, X3] */
        emit32(&ctx->tb, 0x6B000000 | (4 << 16) | (2 << 5) | 31); /* CMP W2, W4 */
        emit32(&ctx->tb, 0x54000001 | (4 << 5));  /* B.NE not_equal (+4) */
        emit32(&ctx->tb, 0x34000000 | (5 << 5) | 2);  /* CBZ W2, equal (+5) */
        emit32(&ctx->tb, 0x91000463);  /* ADD X3, X3, #1 */
        int32_t back_offset = (int32_t)(loop_start - ctx->tb.size) / 4;
        emit32(&ctx->tb, 0x14000000 | (back_offset & 0x03FFFFFF));  /* B loop */
        emit32(&ctx->tb, 0x52800005);  /* not_equal: MOV W5, #0 */
        emit32(&ctx->tb, 0x14000002);  /* B end (+2) */
        emit32(&ctx->tb, 0x52800025);  /* equal: MOV W5, #1 */

        /* Step 4: Save result and restore original X0-X5 and X16.
         * The result is in W5. If dst is a register, save to [SP,#56],
         * restore X0-X5, then load result to dst.
         * If dst is spilled, store directly from W5 to spill area
         * BEFORE restoring X5 (since X5 holds the result). */
        if (dst >= 0 && dst != 31) {
            emit32(&ctx->tb, 0xB9000000 | (14 << 10) | (31 << 5) | 5);  /* STR W5, [SP, #56] */
            emit32(&ctx->tb, 0xA94007E0);  /* LDP X0, X1, [SP, #0] */
            emit32(&ctx->tb, 0xA9410FE2);  /* LDP X2, X3, [SP, #16] */
            emit32(&ctx->tb, 0xA94217E4);  /* LDP X4, X5, [SP, #32] */
            emit32(&ctx->tb, 0xB9400000 | (14 << 10) | (31 << 5) | (dst & 31));  /* LDR Wdst, [SP, #56] */
            emit32(&ctx->tb, 0xF9400000 | (6 << 10) | (31 << 5) | 16);  /* LDR X16, [SP, #48] */
        } else if (dst < 0 && inst->result.n > 0 && inst->result.reg[0].id) {
            int spill_id = ssa_id(inst->result.reg[0].id);
            spill_store(5, spill_id);
            emit32(&ctx->tb, 0xA94007E0);  /* LDP X0, X1, [SP, #0] */
            emit32(&ctx->tb, 0xA9410FE2);  /* LDP X2, X3, [SP, #16] */
            emit32(&ctx->tb, 0xA94217E4);  /* LDP X4, X5, [SP, #32] */
            emit32(&ctx->tb, 0xF9400000 | (6 << 10) | (31 << 5) | 16);  /* LDR X16, [SP, #48] */
        } else {
            emit32(&ctx->tb, 0xA94007E0);  /* LDP X0, X1, [SP, #0] */
            emit32(&ctx->tb, 0xA9410FE2);  /* LDP X2, X3, [SP, #16] */
            emit32(&ctx->tb, 0xA94217E4);  /* LDP X4, X5, [SP, #32] */
            emit32(&ctx->tb, 0xF9400000 | (6 << 10) | (31 << 5) | 16);  /* LDR X16, [SP, #48] */
        }
        emit32(&ctx->tb, (1U << 31) | (0x11U << 24) | ((64 & 0xFFF) << 10) | (31U << 5) | 31);  /* ADD SP, SP, #64 */
        /* STR_EQ handles its own result spill, so clear rspill to prevent
         * the duplicate spill_store at the end of compile_instr from
         * overwriting the result with a stale register value. */
        rspill = 0;
        break;
    }

    case IR_OPCODE_ALLOCA: {
        /* Allocate stack space. Default 16 bytes, or use operand size. */
        int size = 16;
        if (inst->noperands > 0 && inst->operands[0].type == IR_OPERAND_IMM) {
            int ok;
            int64_t val = operand_imm(&inst->operands[0], &ok);
            if (ok && val > 0) {
                /* Round up to 16-byte alignment */
                size = ((val + 15) / 16) * 16;
                if (size > 0xFFF) size = 0xFFF;
            }
        }
        /* sub sp, sp, #size */
        uint32_t insn = (1U << 31) | (0x51U << 24) | ((size & 0xFFF) << 10) |
                        (31U << 5) | 31;
        emit32(&ctx->tb, insn);
        /* mov dst, sp = add dst, sp, #0 */
        if (dst != 31) {
            uint32_t mov_sp = (1U << 31) | (0x11U << 24) | (31U << 5) | (dst & 31);
            emit32(&ctx->tb, mov_sp);
        }
        if (rspill) spill_store(dst, rspill);
        break;
    }

    case IR_OPCODE_LOAD: {
        /* LDR Xt, [Xn] — 11 111 0 01 01 imm12 Rn Rt (imm12=0)
         * Base = 0xF9400000 (bit 22 set for LDR) */
        int base_reg;
        if (inst->operands[0].type == IR_OPERAND_IMM &&
            inst->operands[0].u.imm.type == IR_IMM_STR) {
            const char *str = inst->operands[0].u.imm.u.str;
            if (!str) str = "";
            ir_global_t *glob = ir_object_find_global(ctx->ir_obj, str);
            if (glob) {
                int si = -1;
                for (int s = 0; s < ctx->code->sym.n; s++) {
                    if (ctx->code->sym.syms[s].label &&
                        strcmp(ctx->code->sym.syms[s].label, str) == 0) {
                        si = s; break;
                    }
                }
                if (si < 0) si = add_sym(ctx->code, ARCH_SYM_GLOBAL, str, 0, 8);
                /* ADRP X16, #0 + LDR Xd, [X16, #0] */
                int load_dst = (dst < 0 || dst == 31) ? 28 : dst;
                size_t adrp_off = ctx->tb.size;
                uint32_t adrp = (1U << 31) | (1U << 28) | (16 & 31);
                emit32(&ctx->tb, adrp);
                add_rel(ctx->code, ARCH_REL_AARCH64_PAGE21, adrp_off, si);
                size_t ldr_off = ctx->tb.size;
                uint32_t ldr = (0xF9U << 24) | (1U << 22) | ((16 & 31) << 5) | (load_dst & 31);
                emit32(&ctx->tb, ldr);
                add_rel(ctx->code, ARCH_REL_AARCH64_LDST64_OFF12, ldr_off, si);
                if (rspill) spill_store(load_dst, rspill);
                return 0;
            } else {
                int sid = add_string(ctx, str);
                size_t off = ctx->tb.size;
                uint32_t adr = (1U << 28) | (16 & 31);
                emit32(&ctx->tb, adr);
                str_patch_add(ctx, off, sid);
                base_reg = 16;
            }
        } else {
            base_reg = operand_reg(&inst->operands[0]);
        }
        uint32_t insn = (0xF9U << 24) | (1U << 22) | ((base_reg & 31) << 5) | (dst & 31);
        { int __rc = emit32(&ctx->tb, insn); if (rspill) spill_store(dst, rspill); return __rc; }
    }

    case IR_OPCODE_STORE: {
        /* STR Xt, [Xn] — 11 111 0 01 00 imm12 Rn Rt (imm12=0)
         * Base = 0xF9000000 (bit 22 clear for STR)
         * operands[0] = address (Rn), operands[1] = value (Rt) */
        int addr_reg;
        if (inst->operands[0].type == IR_OPERAND_IMM &&
            inst->operands[0].u.imm.type == IR_IMM_STR) {
            const char *str = inst->operands[0].u.imm.u.str;
            if (!str) str = "";
            ir_global_t *glob = ir_object_find_global(ctx->ir_obj, str);
            if (glob) {
                int si = -1;
                for (int s = 0; s < ctx->code->sym.n; s++) {
                    if (ctx->code->sym.syms[s].label &&
                        strcmp(ctx->code->sym.syms[s].label, str) == 0) {
                        si = s; break;
                    }
                }
                if (si < 0) si = add_sym(ctx->code, ARCH_SYM_GLOBAL, str, 0, 8);
                /* ADRP X16 + ADD X16, X16, #0 + STR Xt, [X16]
                 * Same ADRP+ADD pattern as CONST for loads. */
                int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
                /* ADRP X16, #0 */
                size_t adrp_off = ctx->tb.size;
                uint32_t adrp = (1U << 31) | (1U << 28) | (16 & 31);
                emit32(&ctx->tb, adrp);
                add_rel(ctx->code, ARCH_REL_AARCH64_PAGE21, adrp_off, si);
                /* ADD X16, X16, #0 */
                size_t add_off = ctx->tb.size;
                uint32_t add_insn = (1U << 31) | (0x11U << 24) | ((16 & 31) << 5) | (16 & 31);
                emit32(&ctx->tb, add_insn);
                add_rel(ctx->code, ARCH_REL_AARCH64_PAGEOFF12, add_off, si);
                /* STR Xt, [X16] */
                uint32_t str_insn = (0xF9U << 24) | ((16 & 31) << 5) | (val_reg & 31);
                emit32(&ctx->tb, str_insn);
                break;
            } else {
                addr_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            }
        } else {
            addr_reg = operand_reg(&inst->operands[0]);
        }
        int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        uint32_t insn = (0xF9U << 24) | ((addr_reg & 31) << 5) | (val_reg & 31);
        { int __rc = emit32(&ctx->tb, insn); if (rspill) spill_store(dst, rspill); return __rc; }
    }

    case IR_OPCODE_LOAD32: {
        /* Load 4 bytes as f32, convert to f64.
         * LDR Wt, [Xn]      — load 4 bytes as 32-bit integer
         * FMOV S8, Wt        — move int to FP reg (S register)
         * FCVT D8, S8        — convert f32 → f64
         * FMOV Xdst, D8      — move f64 to integer reg
         *
         * LDR Wt: 0xB9400000 | (Rn<<5) | Rt
         * FMOV Sd, Wn: 0x1E270000 | (Wn<<5) | Sd
         * FCVT Dd, Ss: 0x1E22C000 | (Ss<<5) | Dd
         * FMOV Xd, Dn: 0x9E780000 | (Dn<<5) | Xd
         */
        int base_reg;
        if (inst->operands[0].type == IR_OPERAND_IMM &&
            inst->operands[0].u.imm.type == IR_IMM_STR) {
            const char *str = inst->operands[0].u.imm.u.str ? inst->operands[0].u.imm.u.str : "";
            int sid = add_string(ctx, str);
            size_t off = ctx->tb.size;
            uint32_t adr = (1U << 28) | (16 & 31);
            emit32(&ctx->tb, adr);
            str_patch_add(ctx, off, sid);
            base_reg = 16;
        } else {
            base_reg = operand_reg(&inst->operands[0]);
        }
        /* LDR S8, [Xbase] — load 32-bit FP value directly into S register
         * Encoding: 00 111 0 01 01 imm12 Rn Rt = 0xBD400000 | (Rn<<5) | Rt */
        emit32(&ctx->tb, 0xBD400000U | ((base_reg & 31) << 5) | 8);
        /* FCVT D8, S8 — widen f32 to f64 */
        emit32(&ctx->tb, 0x1E22C000U | (8 << 5) | 8);
        /* FMOV X[dst], D8 — move f64 bit pattern to integer register */
        emit32(&ctx->tb, 0x9E660000U | (8 << 5) | (dst & 31));
        if (rspill) spill_store(dst, rspill);
        return 0;
    }

    case IR_OPCODE_STORE32: {
        /* Store f64 as f32 (4 bytes).
         * IMPORTANT: Load value into FP register FIRST, then load address,
         * to avoid X16 clobbering when both operands are spilled.
         * FMOV D8, X[val]  — move int reg to FP reg (f64)
         * FCVT S8, D8      — narrow f64 → f32
         * Then load addr (may use X16 for spill_load)
         * STR S8, [Xaddr]  — store 32-bit FP value
         */
        /* Load value first into D8 */
        int val_reg;
        if (inst->operands[1].type == IR_OPERAND_IMM && !is_float_imm(&inst->operands[1])) {
            int ok; int64_t v = operand_imm(&inst->operands[1], &ok);
            val_reg = load_int_imm_as_double(ctx, v, 17);
        } else {
            val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        }
        /* FMOV D8, X[val] — move value to FP register */
        emit32(&ctx->tb, 0x9E670000U | ((val_reg & 31) << 5) | 8);
        /* FCVT S8, D8 — narrow f64 to f32 */
        emit32(&ctx->tb, 0x1E624000U | (8 << 5) | 8);
        /* Now load address (may use X16 for spill_load, won't affect D8) */
        int addr_reg = operand_reg(&inst->operands[0]);
        /* STR S8, [Xaddr] */
        emit32(&ctx->tb, 0xBD000000U | ((addr_reg & 31) << 5) | 8);
        return 0;
    }

    case IR_OPCODE_TRUNC_F32: {
        /* Convert f64 to f32 and back to f64 (simulate f32 precision).
         * FMOV D8, X[val]; FCVT S8, D8; FCVT D8, S8; FMOV X[dst], D8 */
        int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        emit32(&ctx->tb, 0x9E670000U | ((val_reg & 31) << 5) | 8);  /* FMOV D8, X[val] */
        emit32(&ctx->tb, 0x1E624000U | (8 << 5) | 8);               /* FCVT S8, D8 (f64->f32) */
        emit32(&ctx->tb, 0x1E22C000U | (8 << 5) | 8);               /* FCVT D8, S8 (f32->f64) */
        emit32(&ctx->tb, 0x9E660000U | (8 << 5) | (dst & 31));      /* FMOV X[dst], D8 */
        if (rspill) spill_store(dst, rspill);
        return 0;
    }

    case IR_OPCODE_STORE_BF16: {
        /* Truncate f64 to bf16 and store its 2 bytes at the address: a
         * bf16 is the upper 16 bits of the f32, and an array of them has
         * a step of 2 bytes (a weight file, __mem_load_bf16).  This used
         * to store a 4-byte word with the bf16 in its upper half.
         * Load address FIRST, then do truncation using X16. */
        int addr_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 17);
        int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 16);
        emit32(&ctx->tb, 0x9E670000U | ((val_reg & 31) << 5) | 8);       /* FMOV D8, X[val] */
        emit32(&ctx->tb, 0x1E624000U | (8 << 5) | 8);                    /* FCVT S8, D8 */
        emit32(&ctx->tb, 0x1E260000U | (8 << 5) | 16);                   /* FMOV W16, S8 */
        emit32(&ctx->tb, 0x53000000U | (16 << 16) | (31 << 10) | (16 << 5) | 16); /* LSR W16, W16, #16 */
        emit32(&ctx->tb, 0x79000000U | ((addr_reg & 31) << 5) | 16);     /* STRH W16, [Xaddr] */
        return 0;
    }

    case IR_OPCODE_TRUNC_BF16: {
        /* Truncate f64 to bf16: zero lower 16 bits of f32 representation.
         * Uses D8/S8 and dst register. X16 for operand load.
         * IMPORTANT: Must use 32-bit shifts (W register) because FMOV Wd, Sn
         * only writes lower 32 bits. 64-bit LSL would shift value out of W range.
         *
         * FMOV D8, X[val]     — move f64 bits to FP
         * FCVT S8, D8         — narrow to f32
         * FMOV W[dst], S8     — move f32 bits to W[dst] (zeroes upper 32)
         * LSR W[dst], W[dst], #16 — 32-bit shift right (removes lower 16 bits)
         * LSL W[dst], W[dst], #16 — 32-bit shift left (zeros lower 16 bits)
         * FMOV S8, W[dst]     — move back to FP
         * FCVT D8, S8         — widen to f64
         * FMOV X[dst], D8     — move to destination
         */
        int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        emit32(&ctx->tb, 0x9E670000U | ((val_reg & 31) << 5) | 8);       /* FMOV D8, X[val] */
        emit32(&ctx->tb, 0x1E624000U | (8 << 5) | 8);                    /* FCVT S8, D8 */
        emit32(&ctx->tb, 0x1E260000U | (8 << 5) | (dst & 31));           /* FMOV W[dst], S8 */
        /* LSR W[dst], W[dst], #16 = UBFM Wd, Wn, #16, #31 (32-bit!) */
        emit32(&ctx->tb, 0x53000000U | (16 << 16) | (31 << 10) | ((dst & 31) << 5) | (dst & 31));
        /* LSL W[dst], W[dst], #16 = UBFM Wd, Wn, #16, #15 (32-bit!) */
        emit32(&ctx->tb, 0x53000000U | (16 << 16) | (15 << 10) | ((dst & 31) << 5) | (dst & 31));
        emit32(&ctx->tb, 0x1E270000U | ((dst & 31) << 5) | 8);           /* FMOV S8, W[dst] */
        emit32(&ctx->tb, 0x1E22C000U | (8 << 5) | 8);                    /* FCVT D8, S8 */
        emit32(&ctx->tb, 0x9E660000U | (8 << 5) | (dst & 31));           /* FMOV X[dst], D8 */
        if (rspill) spill_store(dst, rspill);
        return 0;
    }

    case IR_OPCODE_LOAD16: {
        /* Load 2 bytes as bf16, convert to f64.
         * LDRH W8, [Xbase]    — load 16 bits, zero-extended to 32
         * LSL W8, W8, #16     — shift left 16 to get f32 bit pattern
         * FMOV S8, W8         — move to FP register (now valid f32)
         * FCVT D8, S8         — widen f32 → f64
         * FMOV X[dst], D8     — move f64 bit pattern to integer register
         *
         * LDRH Wt, [Xn]: 0x79400000 | (Rn<<5) | Rt
         * LSL Wd, Wn, #16: 0x53105000 | (Rn<<16) | Wd  (actually: LSL Wd,Wn,#imm)
         *   = 0x53000000 | (imm<<16) | (Rn<<5) | Rd, for LSL: sf=0, opc=10
         *   LSL Wd, Wn, #16 = 0x53105000 | (Rn<<5) | Rd? Let me use UBFM instead.
         *   Actually: LSL Wd, Wn, #16 = 0x53000000 | (16<<16) | (Wn<<5) | Wd
         *   Wait, the encoding for LSL (immediate) is:
         *   0 1010010 10 immr imms Rn Rd for 32-bit LSL
         *   LSL Wd, Wn, #16: immr=16, imms=15 (for LSL, imms = bits-1-immr... no)
         *   Actually LSL is a special case of UBFM. For LSL Wd, Wn, #shift:
         *   UBFM Wd, Wn, #(-shift MOD 32), #(31-shift)
         *   For shift=16: UBFM Wd, Wn, #16, #15
         *   Encoding: 0 10 100110 0 immr imms Rn Rd
         *   = 0x53000000 | (immr<<16) | (imms<<10) | (Rn<<5) | Rd
         *   immr=16, imms=15: 0x53000000 | (16<<16) | (15<<10) | (Rn<<5) | Rd
         *   = 0x53107C00 | (Rn<<5) | Rd  -- but let me just use MOV + LSL
         *
         * Simpler approach: use FMOV to move 16-bit value to S register,
         * but that won't work because FMOV expects a valid f32 bit pattern.
         *
         * Best approach: LDRH + LSL + FMOV S + FCVT D + FMOV X
         */
        int base_reg;
        if (inst->operands[0].type == IR_OPERAND_IMM &&
            inst->operands[0].u.imm.type == IR_IMM_STR) {
            const char *str = inst->operands[0].u.imm.u.str ? inst->operands[0].u.imm.u.str : "";
            int sid = add_string(ctx, str);
            size_t off = ctx->tb.size;
            uint32_t adr = (1U << 28) | (16 & 31);
            emit32(&ctx->tb, adr);
            str_patch_add(ctx, off, sid);
            base_reg = 16;
        } else {
            base_reg = operand_reg(&inst->operands[0]);
        }
        /* The register of the result is the scratch register: it is
         * about to be written anyway.  This used to be X9, which holds a
         * variable of the program (SSA %9), so a function with enough
         * variables lost one of them at every __mem_load_bf16.
         * Load the 2 bytes at the address, as the x86-64 code and the
         * self-hosting compiler do (for a while this read a 4-byte word
         * and kept its upper half, the bytes at address + 2).
         * LDRH W[dst], [Xbase] */
        int sc = dst & 31;
        emit32(&ctx->tb, 0x79400000U | ((base_reg & 31) << 5) | sc);
        /* LSL W[dst], W[dst], #16 — shift left to form f32 bit pattern */
        emit32(&ctx->tb, 0x53000000U | (16 << 16) | (15 << 10) | (sc << 5) | sc);
        /* FMOV S8, W[dst] — move to FP register (now valid f32) */
        emit32(&ctx->tb, 0x1E270000U | (sc << 5) | 8);
        /* FCVT D8, S8 — widen f32 to f64 */
        emit32(&ctx->tb, 0x1E22C000U | (8 << 5) | 8);
        /* FMOV X[dst], D8 — move f64 bit pattern to integer register */
        emit32(&ctx->tb, 0x9E660000U | (8 << 5) | (dst & 31));
        if (rspill) spill_store(dst, rspill);
        return 0;
    }

    case IR_OPCODE_LOAD8: {
        /* LDRB Wt, [Xbase, Xidx] — load byte at base+idx
         * Encoding: 00111000 01 011010 1 Rm Rn Rt (register offset, size=00)
         * = 0x38606800 | (Rm << 16) | (Rn << 5) | Rt
         * If base is a string immediate, emit ADR to X16 first. */
        int idx_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        int base_reg;
        if (inst->operands[0].type == IR_OPERAND_IMM &&
            inst->operands[0].u.imm.type == IR_IMM_STR) {
            const char *str = inst->operands[0].u.imm.u.str ? inst->operands[0].u.imm.u.str : "";
            int sid = add_string(ctx, str);
            size_t off = ctx->tb.size;
            uint32_t adr = (1U << 28) | (16 & 31);  /* ADR X16, #0 */
            emit32(&ctx->tb, adr);
            str_patch_add(ctx, off, sid);
            base_reg = 16;
        } else {
            base_reg = operand_reg(&inst->operands[0]);
        }
        /* LDRB Wt, [Xbase, Xidx] */
        uint32_t insn = 0x38606800U | ((idx_reg & 31) << 16) | ((base_reg & 31) << 5) | (dst & 31);
        { int __rc = emit32(&ctx->tb, insn); if (rspill) spill_store(dst, rspill); return __rc; }
    }

    case IR_OPCODE_STORE8: {
        /* STRB Wt, [Xbase, Xidx] — store byte at base+idx
         * Encoding: 00111000 00 011010 1 Rm Rn Rt (register offset, size=00)
         * = 0x38206800 | (Rm << 16) | (Rn << 5) | Rt
         * IMPORTANT: Load idx and val FIRST, then base, to avoid
         * clobbering base_reg with scratch registers X17/X28.
         * The value must not go through X18: Apple platforms reserve it,
         * and macOS clears it whenever the thread comes back from the
         * kernel.  A byte store that takes a page fault (the first write
         * to a page of a new mapping) then stored 0 instead of the value.
         * X28 is a scratch register of this back end and is saved in
         * every prologue. */
        int idx_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[2], 28);
        int base_reg;
        if (inst->operands[0].type == IR_OPERAND_IMM &&
            inst->operands[0].u.imm.type == IR_IMM_STR) {
            const char *str = inst->operands[0].u.imm.u.str ? inst->operands[0].u.imm.u.str : "";
            int sid = add_string(ctx, str);
            size_t off = ctx->tb.size;
            uint32_t adr = (1U << 28) | (16 & 31);  /* ADR X16, #0 */
            emit32(&ctx->tb, adr);
            str_patch_add(ctx, off, sid);
            base_reg = 16;
        } else {
            base_reg = operand_reg(&inst->operands[0]);
        }
        /* STRB Wval, [Xbase, Xidx] */
        uint32_t insn = 0x38206800U | ((idx_reg & 31) << 16) | ((base_reg & 31) << 5) | (val_reg & 31);
        { int __rc = emit32(&ctx->tb, insn); if (rspill) spill_store(dst, rspill); return __rc; }
    }

    case IR_OPCODE_GET_FIELD: {
        /* Struct base may be an immediate after copy propagation */
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        int field_idx = 0;
        if (inst->noperands > 1 && inst->operands[1].type == IR_OPERAND_IMM) {
            field_idx = (int)inst->operands[1].u.imm.u.s32;
        }
        int field_reg = src0 + field_idx;
        if (dst != field_reg) {
            emit_orr_reg(&ctx->tb, dst, 31, field_reg, 1);
        }
        break;
    }

    case IR_OPCODE_SET_FIELD: {
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        int field_idx = 0;
        if (inst->noperands > 1 && inst->operands[1].type == IR_OPERAND_IMM) {
            field_idx = (int)inst->operands[1].u.imm.u.s32;
        }
        int field_reg = src0 + field_idx;
        int val_reg = 31;
        if (inst->noperands > 2) {
            val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[2], 17);
        }
        { int __rc = emit_orr_reg(&ctx->tb, field_reg, 31, val_reg, 1); if (rspill) spill_store(dst, rspill); return __rc; }
    }

    case IR_OPCODE_MAKE_STRUCT: {
        if (inst->noperands > 0) {
            src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
            if (dst != src0) {
                emit_orr_reg(&ctx->tb, dst, 31, src0, 1);
            }
        }
        break;
    }

    case IR_OPCODE_MAKE_ENUM: {
        /* MAKE_ENUM: result = variant_index [+ data values]
         * operands[0] = variant index (imm)
         * operands[1..N-1] = data values (for tuple variants)
         * operands[N-1] = enum name (str)
         * The variant index goes in the result register.
         * Data values go in scratch registers X16, X17 (not dst+1,
         * which may collide with other SSA values). */
        if (inst->noperands > 0) {
            /* Load variant index into result register */
            if (inst->operands[0].type == IR_OPERAND_IMM) {
                int64_t val = operand_imm(&inst->operands[0], &(int){1});
                emit_load_imm64(&ctx->tb, dst, val);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
                emit_orr_reg(&ctx->tb, dst, 31, src0, 1);
            }
            /* Store data values in scratch registers (X16, X17) */
            int scratch_regs[] = {16, 17};
            for (int i = 1; i < inst->noperands - 1 && i - 1 < 2; i++) {
                int data_dst = scratch_regs[i - 1];
                if (inst->operands[i].type == IR_OPERAND_IMM) {
                    int64_t val = operand_imm(&inst->operands[i], &(int){1});
                    emit_load_imm64(&ctx->tb, data_dst, val);
                } else {
                    int src = operand_reg_or_imm_scratch(ctx, &inst->operands[i], 16);
                    emit_orr_reg(&ctx->tb, data_dst, 31, src, 1);
                }
            }
        }
        break;
    }

    case IR_OPCODE_CHECK_VARIANT: {
        /* CHECK_VARIANT: result = (enum_value == expected_index)
         * operands[0] = enum value, operands[1] = expected index (imm) */
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 17);
        emit_cmp_reg(&ctx->tb, src0, src1, 1);
        { int __rc = emit_cset(&ctx->tb, dst, COND_EQ, 1); if (rspill) spill_store(dst, rspill); return __rc; }
    }

    case IR_OPCODE_EXTRACT_VARIANT: {
        /* EXTRACT_VARIANT: extract data field from a tuple variant
         * operands[0] = enum value (base register, holds variant index)
         * operands[1] = field index (which data value to extract)
         * Data was stored in X16/X17 by MAKE_ENUM. */
        int field_idx = 0;
        if (inst->noperands > 1 && inst->operands[1].type == IR_OPERAND_IMM) {
            field_idx = (int)inst->operands[1].u.imm.u.s32;
        }
        int scratch_regs[] = {16, 17};
        int data_reg = scratch_regs[field_idx % 2];
        if (dst != data_reg) {
            { int __rc = emit_orr_reg(&ctx->tb, dst, 31, data_reg, 1); if (rspill) spill_store(dst, rspill); return __rc; }
        }
        break;
    }

    /* Unhandled -- NOP */
    case IR_OPCODE_PHI:
    case IR_OPCODE_SWITCH:
    case IR_OPCODE_GET_ELEM: {
        /* GET_ELEM: dst = arr[idx]
         * LDR Xt, [Xbase, Xidx, LSL #3] — load 8 bytes from base + idx*8
         * Encoding: 1 11 1 1 0 0 1 0 1 1 Rm option S 10 Rn Rt
         * LDR (register): 0xF8606800 | (Rm << 16) | (Rn << 5) | Rt
         * option=011 (LSL), S=0, size=11 (64-bit) */
        src0 = operand_reg(&inst->operands[0]);
        int idx_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 16);
        uint32_t insn = 0xF8606800U | ((idx_reg & 31) << 16) | ((src0 & 31) << 5) | (dst & 31);
        if (rspill) spill_store(dst, rspill);
        return emit32(&ctx->tb, insn);
    }

    case IR_OPCODE_SET_ELEM: {
        /* SET_ELEM: arr[idx] = val
         * STR Xt, [Xbase, Xidx, LSL #3] */
        int base_reg = operand_reg(&inst->operands[0]);
        int idx_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], 16);
        int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[2], 17);
        uint32_t insn = 0xF8206800U | ((idx_reg & 31) << 16) | ((base_reg & 31) << 5) | (val_reg & 31);
        if (rspill) spill_store(dst, rspill);
        return emit32(&ctx->tb, insn);
    }

    case IR_OPCODE_MEMCPY:
    case IR_OPCODE_UREM:
    case IR_OPCODE_CAST: {
        /* Type conversion: float->int, int->float.
         * All floats are stored as 64-bit IEEE 754 bits in X registers. */
        int dst_is_float = is_float_op(inst);
        int src_is_float_imm = (inst->operands[0].type == IR_OPERAND_IMM &&
                                is_float_imm(&inst->operands[0]));
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], 16);
        if (!dst_is_float) {
            /* Float -> Int: FMOV D0, Xn; FCVTZS Xd, D0 (64-bit) */
            emit_fmov_dx(&ctx->tb, 0, src0);
            emit32(&ctx->tb, 0x9E780000U | dst);
        } else if (src_is_float_imm) {
            /* Source is already float bits (from immediate), just copy */
            emit_orr_reg(&ctx->tb, dst, 31, src0, 1);
        } else {
            /* Int -> Float: SCVTF D0, Xn; FMOV Xd, D0 (64-bit) */
            emit32(&ctx->tb, 0x9E620000U | (src0 << 5));
            emit_fmov_xd(&ctx->tb, dst, 0);
        }
        if (rspill) spill_store(dst, rspill);
        return 0;
    }
    case IR_OPCODE_RECV:
    case IR_OPCODE_SEND:
    case IR_OPCODE_YIELD:
    case IR_OPCODE_AWAIT:
    case IR_OPCODE_SUSPEND:
        emit_nop(&ctx->tb); break;
    default:
        emit_nop(&ctx->tb); break;
    }
    if (rspill) spill_store(dst, rspill);
    return 0;
}

/*
 * aarch64_assemble -- assemble from DFIR to AArch64 machine code
 */
int
aarch64_assemble(ir_object_t *obj, arch_code_t *code)
{
    asm_ctx_t ctx;
    ir_func_t *func;

    if (!obj || !code) return -1;

    memset(&ctx, 0, sizeof(ctx));
    ctx.code = code;
    ctx.ir_obj = obj;
    g_tb = &ctx.tb;
    if (tb_init(&ctx.tb) < 0) return -1;

    /* Walk all functions */
    func = obj->funcs;
    while (func) {
        /* Resolve branch patches from the PREVIOUS function before clearing */
        resolve_patches(&ctx);
        /* Clear label map and branch patches for each function
         * (labels are function-scoped, not global) */
        for (int i = 0; i < ctx.labels.count; i++) free(ctx.labels.items[i].name);
        free(ctx.labels.items);
        ctx.labels.items = NULL;
        ctx.labels.count = 0;
        ctx.labels.cap = 0;
        for (int i = 0; i < ctx.patches.count; i++) free(ctx.patches.items[i].target);
        free(ctx.patches.items);
        ctx.patches.items = NULL;
        ctx.patches.count = 0;
        ctx.patches.cap = 0;

        off_t func_start = ctx.tb.size;
        /* Check if symbol already exists (forward reference from a call) */
        int symidx = -1;
        for (int i = 0; i < code->sym.n; i++) {
            if (code->sym.syms[i].label &&
                strcmp(code->sym.syms[i].label, func->name) == 0) {
                symidx = i;
                /* Update existing forward-reference symbol with actual position */
                code->sym.syms[i].pos = func_start;
                code->sym.syms[i].size = 0;
                break;
            }
        }
        if (symidx < 0) {
            symidx = add_sym(code, ARCH_SYM_FUNC, func->name, func_start, 0);
        }

        /* Compute max SSA id used in this function */
        int max_ssa = 0;
        for (size_t bi = 0; bi < func->nblocks; bi++) {
            ir_instr_ent_t *e = func->blocks[bi].instrs;
            while (e) {
                if (e->inst.result.n > 0 && e->inst.result.reg[0].id) {
                    int id = ssa_id(e->inst.result.reg[0].id);
                    if (id > max_ssa) max_ssa = id;
                }
                for (int j = 0; j < e->inst.noperands; j++) {
                    if (e->inst.operands[j].type == IR_OPERAND_REG &&
                        e->inst.operands[j].u.reg.id) {
                        int id = ssa_id(e->inst.operands[j].u.reg.id);
                        if (id > max_ssa) max_ssa = id;
                    }
                }
                e = e->next;
            }
        }

        /* Ensure max_ssa covers all parameter registers (X0..X(nargs-1))
         * so they are properly saved/restored across calls. The optimizer
         * may eliminate SSA registers, reducing max_ssa below nargs.
         * Also ensure at least 7 (X0-X7) are saved for functions with
         * local variables used across calls. */
        /* Parameters (SSA 0-7) are always spilled, so max_ssa
         * must be at least 8 to allocate spill slots. */
        if (max_ssa < func->nargs - 1) {
            max_ssa = func->nargs - 1;
        }
        if (max_ssa < 15) {
            max_ssa = 15;
        }
        /* Ensure n_spill accounts for parameters */
        if (func->nargs > 0 && func->nargs < 8) {
            /* Parameters 0..nargs-1 are spilled */
        }

        /* Store max_ssa for RET epilogue */
        ctx.max_ssa = max_ssa;
        g_nparams = func->nargs;
        g_target_os = (code->loader == ARCH_LD_ELF) ? 1 : 0;

        /* Compute spill area */
        int n_spill = (max_ssa >= AARCH64_MAX_REGS) ?
                      (max_ssa - AARCH64_MAX_REGS + 1) : 0;
        int csz = 80;  /* always save X19-X28 = 10 * 8 */
        /* Spill slots at [X29, -(16+csz+8)], [X29, -(16+csz+16)], ... */
        /* Spill slots go right below callee-saved area, ABOVE runtime scratch.
         * This prevents runtime SUB SP (STR_EQ, caller-save) from overwriting
         * spill slots. Layout: FP/LR(16) | callee-saved(80) | spill(n*8) | runtime(256+) */
        /* Spill area must be BELOW the parameter spill area to avoid collision.
         * Parameter spill area: FP-2048 to FP-2048-(nargs-1)*8 (at most 8 params)
         * Spill area starts at: FP-(2048 + max_param*8 + 8)
         * This fixes the critical bug where spill slots at FP-1280 would
         * overlap with parameter spill at FP-2048 after 96 spilled SSA values. */
        {
            int max_param = (func->nargs < 8) ? func->nargs : 8;
            int param_area_end = 2048 + max_param * 8;
            g_spill_off = -(param_area_end + 8);  /* below parameter area */
        }

        /* Emit prologue */
        emit_prologue(&ctx, func->nargs, max_ssa);

        /* Load stack-passed arguments (args 8+) from [X29, #16 + (i-8)*8].
         * After STP X29,X30,[SP,#-16]!, stack args are at X29+16. */
        if (func->nargs > 8) {
            for (int i = 8; i < func->nargs; i++) {
                int off = 16 + (i - 8) * 8;
                int target = i;  /* SSA i maps to register i */
                /* LDR Xi, [X29, #off] */
                uint32_t ldr = (0xF9U<<24)|(1U<<22)|(((off/8)&0xFFF)<<10)|(29U<<5)|(target&31);
                emit32(&ctx.tb, ldr);
            }
        }

        /* Record debug line info: function start address */
        if (code->dbg_line.entries == NULL && code->dbg_line.n == 0) {
            code->dbg_line.cap = 16;
            code->dbg_line.entries = malloc(sizeof(*code->dbg_line.entries) * code->dbg_line.cap);
        }
        if (code->dbg_line.n < code->dbg_line.cap) {
            code->dbg_line.entries[code->dbg_line.n].addr = (off_t)func_start;
            code->dbg_line.entries[code->dbg_line.n].line = 1;  /* Line 1 as placeholder */
            code->dbg_line.n++;
        }

        /* For main function: set up X19 (global base pointer) via mmap.
         * Must save X0 (argc) and X1 (argv) before mmap clobbers them. */
        if (func->name && strcmp(func->name, "main") == 0) {
            /* Save argc (X0) and argv (X1) to stack */
            emit32(&ctx.tb, 0xF81F0FE0);  /* STR X0, [SP, #-16]! */
            emit32(&ctx.tb, 0xF90007E1);  /* STR X1, [SP, #8] */
            /* mmap(0, 4096, PROT_RW, MAP_PRIVATE|ANON, -1, 0) */
            emit_load_imm64(&ctx.tb, 0, 0);       /* X0 = 0 */
            emit_load_imm64(&ctx.tb, 1, 65536);   /* X1 = 65536 (enough for globals + string consts) */
            emit_load_imm64(&ctx.tb, 2, 3);       /* X2 = PROT_READ|PROT_WRITE */
            if (g_target_os == 1) {
                /* Linux: MAP_PRIVATE|MAP_ANONYMOUS is 0x22 and the syscall
                 * number goes in X8 (mmap = 222). */
                emit_load_imm64(&ctx.tb, 3, 0x22);
            } else {
                emit_load_imm64(&ctx.tb, 3, 0x1002);  /* X3 = MAP_PRIVATE|MAP_ANON */
            }
            emit32(&ctx.tb, 0x92800004);          /* MOV X4, #-1 (MOVN X4, #0) */
            emit_load_imm64(&ctx.tb, 5, 0);       /* X5 = 0 */
            if (g_target_os == 1) {
                emit_load_imm64(&ctx.tb, 8, 222);     /* X8 = SYS_mmap (Linux) */
                emit32(&ctx.tb, 0xD4000001);          /* SVC #0 (Linux) */
            } else {
                emit_load_imm64(&ctx.tb, 16, 197);    /* X16 = SYS_mmap */
                emit32(&ctx.tb, 0xD4001001);          /* SVC #0x80 (macOS) */
            }
            /* MOV X19, X0 (global base pointer) */
            emit_orr_reg(&ctx.tb, 19, 31, 0, 1);
            /* Restore argv (X1) from [SP, #8], then argc (X0) from [SP], #16 */
            emit32(&ctx.tb, 0xF94007E1);  /* LDR X1, [SP, #8] */
            emit32(&ctx.tb, 0xF84107E0);  /* LDR X0, [SP], #16 */
        }

        /* Spill slots and caller-save area are already allocated in the
         * prologue via RUNTIME_SCRATCH. The prologue allocates:
         *   80 bytes (callee-saved X19-X28) + RUNTIME_SCRATCH (256 bytes)
         * Spill slots are placed below RUNTIME_SCRATCH + MAX_RUNTIME_DEPTH
         * to avoid overlap with dynamic stack allocations (STR_EQ, caller-save). */

        for (size_t bi = 0; bi < func->nblocks; bi++) {
            ir_block_t *blk = &func->blocks[bi];

            /* Record block label -> text offset */
            if (blk->label && blk->label->name) {
                label_map_add(&ctx.labels, blk->label->name, ctx.tb.size);
            }

            /* Emit instructions */
            ir_instr_ent_t *ent = blk->instrs;
            while (ent) {
                if (compile_instr(&ctx, &ent->inst) < 0) {
                    free(ctx.tb.buf);
                    asm_ctx_free(&ctx);
                    return -1;
                }
                ent = ent->next;
            }
        }

        emit_epilogue(&ctx, max_ssa);

        code->sym.syms[symidx].size = ctx.tb.size - func_start;

        /* Emit this function's string literals right after its code.  ADR
         * reaches only +/-1 MiB, so a single pool at the end of the text
         * section is out of range once the text grows past 1 MiB. */
        flush_string_pool(&ctx);
        func = func->next;
    }

    /* Resolve branch patches for the last function */
    resolve_patches(&ctx);

    /* Emit the string literals of the last function and patch its ADRs */
    flush_string_pool(&ctx);

    /* Emit global variable data into data section */
    fprintf(stderr, "GLOBAL_EMIT: nglobals=%zu data_size_before=%zu\n",
            obj->nglobals, code->data.size);
    for (size_t i = 0; i < obj->nglobals; i++) {
        size_t gpos = code->data.size;
        fprintf(stderr, "  global[%zu] name=%s gpos=%zu\n",
                i, obj->globals[i].name, gpos);
        int64_t val = obj->globals[i].init_val;
        uint8_t *p = (uint8_t*)&val;
        for (int b = 0; b < 8; b++) {
            code->data.s = realloc(code->data.s, code->data.size + 1);
            code->data.s[code->data.size] = p[b];
            code->data.size++;
        }
        /* Update symbol position (relative to data section) */
        for (int s = 0; s < code->sym.n; s++) {
            if (code->sym.syms[s].label &&
                strcmp(code->sym.syms[s].label, obj->globals[i].name) == 0) {
                code->sym.syms[s].pos = gpos;
                code->sym.syms[s].size = 8;
                /* Keep as ARCH_SYM_GLOBAL -> goes to .data section */
                break;
            }
        }
    }

    /* Transfer to code */
    code->text.s = ctx.tb.buf;
    code->text.size = ctx.tb.size;
    code->cpu = ARCH_CPU_AARCH64;

    asm_ctx_free(&ctx);
    return 0;
}

/*
 * Local variables:
 * tab-width: 4
 * c-basic-offset: 4
 * End:
 * vim600: sw=4 ts=4 fdm=marker
 * vim<600: sw=4 ts=4
 */
