/*_
 * Copyright (c) 2020-2026 Hirochika Asai <asai@jar.jp>
 * All rights reserved.
 * MIT License
 */

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "reg.h"
#include "instr.h"
#include "../../arch.h"

/*     return (1<<6) | (w<<3) | (r<<2) | (x<<1) | b; */
#define REX             (1<<6)
#define REX_W           (1<<3)
#define REX_R           (1<<2)
#define REX_X           (1<<1)
#define REX_B           (1)

void *x86_64_initialize(void *);
int x86_64_load_instr(void *);

/*
 * Encode ModR/M
 */
static int
_modrm(int reg, int mod, int rm)
{
    if ( reg < 0 || reg > 7 || mod < 0 || mod > 3 || rm < 0 || rm > 7 ) {
        return -1;
    }
    return (mod << 6) | (reg << 3) | rm;
}

/*
 * Encode SIB
 */
static int
_sib(int base, int idx, int ss)
{
    if ( base < 0 || base > 7 || idx < 0 || idx > 7 || ss < 0 || ss > 3 ) {
        return -1;
    }
    return (ss << 6) | (idx << 3) | base;
}

/*
 * REX prefix
 */
static int
_rex(int rex, x86_64_reg_t r, x86_64_reg_t rmbase, x86_64_reg_t s)
{
    rex |= REG_REX(r) ? REX_R : 0;
    rex |= REG_REX(s) ? REX_X : 0;
    rex |= REG_REX(rmbase) ? REX_B : 0;

    if ( rex ) {
        if ( REG_NE(r) || REG_NE(s) || REG_NE(rmbase) ) {
            return -1;
        }
        rex |= REX;
    }
    return rex;
}

/*
 * Encode ModR/M without SIB
 */
static int
_encode_modrm(uint8_t *code, int *rex, int mod, x86_64_reg_t reg,
              x86_64_reg_t rm)
{
    int ret, modrm;
    ret = _rex(*rex, reg, rm, REG_NONE);
    if ( ret < 0 ) return -1;
    modrm = _modrm(REG_CODE(reg), mod, REG_CODE(rm));
    if ( modrm < 0 ) return -1;
    *code = modrm;
    *rex = ret;
    return 1;
}

/*
 * Encode ModR/M with SIB
 */
static int
_encode_modrm_sib(uint8_t *code, int *rex, int mod, x86_64_reg_t reg,
                  x86_64_reg_t base, x86_64_reg_t idx, int ss)
{
    int ret, modrm, sib;
    ret = _rex(*rex, reg, base, idx);
    if ( ret < 0 ) return -1;
    modrm = _modrm(REG_CODE(reg), mod, 4);
    if ( modrm < 0 ) return -1;
    sib = _sib(REG_CODE(base), REG_CODE(idx), ss);
    if ( sib < 0 ) return -1;
    code[0] = modrm;
    code[1] = sib;
    *rex = ret;
    return 2;
}

/*
 * _encode_rm_reg -- RR
 */
static int
_encode_rm_reg(uint8_t *code, int *rex, x86_64_operand_t op1,
               x86_64_operand_t op2)
{
    if ( op1.type != X86_64_OPERAND_REG || op2.type != X86_64_OPERAND_REG ) {
        return -1;
    }
    return _encode_modrm(code, rex, 3, op1.u.reg, op2.u.reg);
}

/*
 * _encode_rm_mem -- Encode memory operand
 */
static int
_encode_rm_mem(uint8_t *code, int *rex, x86_64_operand_t op1,
               x86_64_operand_t op2)
{
    int size, ss, mod, ret;

    if ( op1.type != X86_64_OPERAND_REG || op2.type != X86_64_OPERAND_MEM ) {
        return -1;
    }
    switch ( op2.u.mem.scale ) {
    case 1: ss = 0; break;
    case 2: ss = 1; break;
    case 4: ss = 2; break;
    case 8: ss = 3; break;
    default: return -1;
    }
    if ( op2.u.mem.disp == 0 ) {
        mod = 0;
    } else if ( op2.u.mem.disp <= 0x7f && op2.u.mem.disp >= -0x80 ) {
        mod = 1;
    } else {
        mod = 2;
    }
    if ( (op2.u.mem.sindex != REG_NONE && op2.u.mem.base != REG_NONE) || ss )  {
        ret = _encode_modrm_sib(code, rex, mod, op1.u.reg,
                                op2.u.mem.base, op2.u.mem.sindex, ss);
        if ( ret < 0 ) return -1;
        size = ret;
    } else if ( op2.u.mem.sindex == REG_NONE && op2.u.mem.base == REG_NONE ) {
        ret = _encode_modrm(code, rex, op1.u.reg, REG_NONE, 5);
        if ( ret < 0 ) return -1;
        size = ret;
        mod = 2;
    } else {
        ret = _encode_modrm(code, rex, mod, op1.u.reg, op2.u.mem.sindex);
        if ( ret < 0 ) return -1;
        size = ret;
    }
    switch ( mod ) {
    case 1:
        memcpy(code + size, &op2.u.mem.disp, 1);
        size += 1;
        break;
    case 2:
        memcpy(code + size, &op2.u.mem.disp, 4);
        size += 4;
        break;
    default:
        break;
    }
    return size;
}

/*
 * _encode_rm -- RM operand encoding
 */
static int
_encode_rm(uint8_t *code, int *rex, x86_64_operand_t op1,
           x86_64_operand_t op2)
{
    if ( op1.type != X86_64_OPERAND_REG ) return -1;
    if ( op2.type != X86_64_OPERAND_REG && op2.type != X86_64_OPERAND_MEM ) {
        return -1;
    }
    if ( op2.type == X86_64_OPERAND_REG ) {
        return _encode_rm_reg(code, rex, op1, op2);
    }
    return _encode_rm_mem(code, rex, op1, op2);
}

/*
 * Temporary test function
 */
int
x86_64_test(uint8_t *code)
{
    int rex, ret;
    x86_64_operand_t op1 = { .type = X86_64_OPERAND_REG, .u.reg = REG_RAX };
    x86_64_operand_t op2 = { .type = X86_64_OPERAND_REG, .u.reg = REG_RDI };

    rex = REX_W;
    ret = _encode_rm(code + 2, &rex, op1, op2);
    if ( ret < 0 ) return -1;
    code[0] = rex;
    code[1] = 0x89;
    return ret + 2;
}

/*======================================================================
 * DFIR to x86-64 code generation
 *======================================================================*/

/*
 * Text buffer (dynamically growing)
 */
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
tb_byte(textbuf_t *tb, uint8_t b)
{
    return tb_emit(tb, &b, 1);
}

static int
tb_u32(textbuf_t *tb, uint32_t val)
{
    return tb_emit(tb, (uint8_t*)&val, 4);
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
    size_t off;       /* offset of rel32 field in text */
    char *target;     /* target label name */
    int size;         /* instruction size (5 for jmp, 6 for jcc) */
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
    int temp_spill_off;  /* offset for temp return value save */
    struct {
        size_t *lea_off;
        int *str_idx;
        int count;
        int cap;
    } str_patches;
    struct {
        size_t *lea_off;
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
        if (strcmp(m->items[i].name, name) == 0) return m->items[i].offset;
    }
    return (size_t)-1;
}

static void
patch_list_add(patch_list_t *p, size_t off, const char *target, int size)
{
    if (p->count >= p->cap) {
        p->cap = p->cap ? p->cap * 2 : 16;
        p->items = realloc(p->items, p->cap * sizeof(branch_patch_t));
    }
    p->items[p->count].off = off;
    p->items[p->count].target = strdup(target);
    p->items[p->count].size = size;
    p->count++;
}

static void
resolve_patches(asm_ctx_t *ctx)
{
    for (int i = 0; i < ctx->patches.count; i++) {
        branch_patch_t *p = &ctx->patches.items[i];
        size_t target = label_map_lookup(&ctx->labels, p->target);
        if (target == (size_t)-1) continue;
        /* rel32 = target - (instruction_end) = target - (off + 4) */
        int32_t disp = (int32_t)(target - (p->off + 4));
        memcpy(ctx->tb.buf + p->off, &disp, 4);
    }
}

static void
asm_ctx_free(asm_ctx_t *ctx)
{
    for (int i = 0; i < ctx->labels.count; i++) free(ctx->labels.items[i].name);
    free(ctx->labels.items);
    for (int i = 0; i < ctx->patches.count; i++) free(ctx->patches.items[i].target);
    free(ctx->patches.items);
    free(ctx->str_patches.lea_off);
    free(ctx->str_patches.str_idx);
    free(ctx->global_patches.lea_off);
    free(ctx->global_patches.sym_idx);
}

/*
 * SSA register allocator
 * Maps SSA value IDs ("%0", "%1", ...) to x86-64 registers.
 * Uses 12 GP registers (R10, R11 reserved as scratch); overflow goes to stack.
 */
#define X86_MAX_REGS 12
static const x86_64_reg_t ssa_regs[X86_MAX_REGS] = {
    REG_RAX, REG_RCX, REG_RDX, REG_RSI, REG_RDI,
    REG_R8,  REG_R9,  REG_R12, REG_R13, REG_R14,
    REG_R15, REG_RBX
};

/*
 * Parse SSA id string "%N" to integer N.
 * Returns -1 if invalid.
 */
static int
ssa_id(const char *id)
{
    if (!id || id[0] != '%') return -1;
    return atoi(id + 1);
}

/*
 * Map SSA id to x86-64 register.
 * Returns REG_NONE if out of range (should use stack).
 */
static x86_64_reg_t
ssa_to_reg(int id)
{
    if (id < 0 || id >= X86_MAX_REGS) return REG_NONE;
    return ssa_regs[id];
}

static textbuf_t *g_cur_tb = NULL;  /* Current textbuf for spill_load in operand_reg */

/* Forward declarations for spill functions */
static x86_64_reg_t spill_load(textbuf_t *tb, int id, x86_64_reg_t reg);
static void spill_store(textbuf_t *tb, x86_64_reg_t reg, int id);
/* Spill area: [RBP - (id - X86_MAX_REGS + 1) * 8]
 * Each spilled SSA value gets 8 bytes on the stack. */
static int
spill_offset(int id)
{
    /* Stack layout (from RBP downward):
     *   RBP+0:  saved RBP
     *   RBP-8:  return address (on stack from CALL)
     *   RBP-16 to RBP-56: callee-saved registers (up to 5 * 8 = 40 bytes)
     *   RBP-64+: spill area for SSA values >= X86_MAX_REGS
     * The +56 accounts for: 8 (saved RBP) + 8 (return addr) + 40 (callee-saved)
     */
    return -((id - X86_MAX_REGS + 1) * 8 + 56);
}

/* Load spilled SSA value into register.
 * MOV reg, [RBP + offset] */
static x86_64_reg_t
spill_load(textbuf_t *tb, int id, x86_64_reg_t reg)
{
    int off = spill_offset(id);
    /* MOV r64, [RBP + disp32]: REX.W 0x8B /r with mod=10 (disp32) */
    int rex = REX_W;
    if (REG_REX(reg)) rex |= REX_R;
    tb_byte(tb, rex | REX);
    tb_byte(tb, 0x8B);
    tb_byte(tb, _modrm(REG_CODE(reg), 2, 5));  /* mod=2, rm=5 (RBP+disp32) */
    tb_u32(tb, (uint32_t)off);
    return reg;
}

/* Store register to spilled SSA value.
 * MOV [RBP + offset], reg */
static void
spill_store(textbuf_t *tb, x86_64_reg_t reg, int id)
{
    int off = spill_offset(id);
    int rex = REX_W;
    /* For MOV [RBP+disp], reg (0x89): reg=source, r/m=RBP
     * REX_R extends reg field (source register)
     * Do NOT use REX_B - it would change RBP to R13! */
    if (REG_REX(reg)) rex |= REX_R;
    tb_byte(tb, rex | REX);
    tb_byte(tb, 0x89);
    tb_byte(tb, _modrm(REG_CODE(reg), 2, 5));  /* mod=2, rm=5 (RBP+disp32) */
    tb_u32(tb, (uint32_t)off);
}



/*
 * Emit REX + opcode + ModR/M for reg-reg instruction.
 * E.g: add dst, src => REX.W + 0x01 + ModR/M(src, dst)
 */
static int
emit_rr(textbuf_t *tb, uint8_t opcode, x86_64_reg_t dst, x86_64_reg_t src,
        int rex_w)
{
    int rex = rex_w ? REX_W : 0;
    uint8_t buf[4];
    x86_64_operand_t op1 = { .type = X86_64_OPERAND_REG, .u.reg = src };
    x86_64_operand_t op2 = { .type = X86_64_OPERAND_REG, .u.reg = dst };
    int n = _encode_rm_reg(buf + 1, &rex, op1, op2);
    if (n < 0) return -1;
    buf[0] = rex;
    buf[1 + n] = opcode;
    /* Layout: REX, opcode, ModR/M -- but x86 order is REX, opcode, modrm */
    /* Actually: REX prefix, then opcode, then ModR/M */
    uint8_t out[4];
    int pos = 0;
    if (rex) out[pos++] = rex;
    out[pos++] = opcode;
    out[pos++] = buf[1]; /* ModR/M byte */
    return tb_emit(tb, out, pos);
}

/*
 * Emit REX + opcode + ModR/M for reg-imm instruction.
 * Uses 0x81 /0 for add, /1 for or, /4 for and, /5 for sub, /6 for xor
 */
static int
__attribute__((unused))
emit_ri(textbuf_t *tb, uint8_t subopcode, x86_64_reg_t reg, int32_t imm,
        int rex_w)
{
    int rex = rex_w ? REX_W : 0;
    uint8_t out[8];
    int pos = 0;
    int modrm;

    /* Encode register in ModR/M with mod=3 */
    rex |= REG_REX(reg) ? REX_B : 0;
    modrm = _modrm(subopcode, 3, REG_CODE(reg));
    if (modrm < 0) return -1;

    if (rex) out[pos++] = rex | (rex ? REX : 0);
    out[pos++] = 0x81;
    out[pos++] = modrm;
    memcpy(out + pos, &imm, 4);
    pos += 4;

    return tb_emit(tb, out, pos);
}

/*
 * Emit mov reg, imm64 (or imm32 zero-extended)
 */
static int
emit_mov_imm(textbuf_t *tb, x86_64_reg_t reg, int64_t val)
{
    uint8_t out[10];
    int pos = 0;
    int rex;

    if (val >= INT32_MIN && val <= INT32_MAX) {
        /* mov r/m64, imm32 (0xC7 /0) — sign-extends to 64-bit */
        rex = REX_W | (REG_REX(reg) ? REX_B : 0) | REX;
        out[pos++] = rex;
        out[pos++] = 0xC7;
        out[pos++] = _modrm(0, 3, REG_CODE(reg));
        int32_t v32 = (int32_t)val;
        memcpy(out + pos, &v32, 4);
        pos += 4;
    } else {
        /* mov r64, imm64 (REX.W + 0xB8+r) */
        rex = REX_W | (REG_REX(reg) ? REX_B : 0) | REX;
        out[pos++] = rex;
        out[pos++] = 0xB8 + REG_CODE(reg);
        memcpy(out + pos, &val, 8);
        pos += 8;
    }
    return tb_emit(tb, out, pos);
}

/*
 * Emit mov reg, reg (0x89 /r)
 */
static int
emit_mov_rr(textbuf_t *tb, x86_64_reg_t dst, x86_64_reg_t src)
{
    return emit_rr(tb, 0x89, dst, src, 1);
}

/*
 * Emit ret
 */
static int
__attribute__((unused))
emit_ret(textbuf_t *tb)
{
    return tb_byte(tb, 0xC3);
}

/*
 * Emit call (PC-relative)
 * E8 cd — call rel32
 * Returns offset of the rel32 for relocation.
 */
static int
emit_call(textbuf_t *tb, size_t *reloff)
{
    if (tb_byte(tb, 0xE8) < 0) return -1;
    *reloff = tb->size;
    return tb_u32(tb, 0);  /* placeholder, filled by relocation */
}

/*
 * Emit jmp (PC-relative)
 * E9 cd — jmp rel32
 */
static int
__attribute__((unused))
emit_jmp(textbuf_t *tb, size_t *reloff)
{
    if (tb_byte(tb, 0xE9) < 0) return -1;
    *reloff = tb->size;
    return tb_u32(tb, 0);
}

/*
 * Emit conditional jump
 * 0F 8x cd — jcc rel32
 */
static int
__attribute__((unused))
emit_jcc(textbuf_t *tb, uint8_t cc, size_t *reloff)
{
    if (tb_byte(tb, 0x0F) < 0) return -1;
    if (tb_byte(tb, 0x80 | cc) < 0) return -1;
    *reloff = tb->size;
    return tb_u32(tb, 0);
}

/* Condition codes */
#define JCC_EQ  0x04
#define JCC_NE  0x05
#define JCC_LT  0x0C
#define JCC_LE  0x0E
#define JCC_GT  0x0F
#define JCC_GE  0x0D

/*
 * Emit cmp reg, reg (0x39 /r)
 */
static int
emit_cmp_rr(textbuf_t *tb, x86_64_reg_t a, x86_64_reg_t b)
{
    return emit_rr(tb, 0x39, a, b, 1);
}

/*
 * Emit setcc + movzx to materialize a boolean.
 * 0F 9x /r — setcc r/m8
 * 0F B6 /r — movzx r32, r/m8
 */
static int
emit_setcc_movzx(textbuf_t *tb, uint8_t cc, x86_64_reg_t dst)
{
    int rex;
    uint8_t buf[8];
    int pos = 0;

    /* setcc dst_b8 */
    rex = REX | (REG_REX(dst) ? REX_B : 0);
    buf[pos++] = rex;
    buf[pos++] = 0x0F;
    buf[pos++] = 0x90 | cc;
    buf[pos++] = _modrm(0, 3, REG_CODE(dst));

    /* movzx dst_d, dst_b8 (zero-extend) */
    /* Use 0x0F B6 /r with REX to force 64-bit result */
    buf[pos++] = REX | REX_W | (REG_REX(dst) ? (REX_R | REX_B) : 0);
    buf[pos++] = 0x0F;
    buf[pos++] = 0xB6;
    buf[pos++] = _modrm(REG_CODE(dst), 3, REG_CODE(dst));

    (void)rex;
    return tb_emit(tb, buf, pos);
}

/*
 * Emit sub rsp, imm (stack allocation)
 */
static int
emit_sub_rsp(textbuf_t *tb, int32_t size)
{
    /* REX.W + 0x81 /5 (SUB r/m64, imm32) with RSP */
    uint8_t buf[8];
    int pos = 0;
    buf[pos++] = REX | REX_W;
    buf[pos++] = 0x81;
    buf[pos++] = _modrm(5, 3, REG_CODE(REG_RSP));
    memcpy(buf + pos, &size, 4);
    pos += 4;
    return tb_emit(tb, buf, pos);
}

static int
emit_add_rsp(textbuf_t *tb, int32_t size)
{
    /* REX.W + 0x81 /0 (ADD r/m64, imm32) with RSP */
    uint8_t buf[8];
    int pos = 0;
    buf[pos++] = REX | REX_W;
    buf[pos++] = 0x81;
    buf[pos++] = _modrm(0, 3, REG_CODE(REG_RSP));
    memcpy(buf + pos, &size, 4);
    pos += 4;
    return tb_emit(tb, buf, pos);
}

/*
 * Symbol table builder
 */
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
    return code->sym.n - 1;  /* return index */
}

/*
 * Relocation builder
 */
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

/*
 * x86-64 calling convention (System V AMD64):
 *   Arguments: RDI, RSI, RDX, RCX, R8, R9 (first 6 integer args)
 *   Return: RAX
 *   Caller-saved: RAX, RCX, RDX, RSI, RDI, R8-R11
 *   Callee-saved: RBX, RBP, R12-R15
 *
 * Our SSA register mapping already uses:
 *   %0=RAX, %1=RCX, %2=RDX, %3=RSI, %4=RDI,
 *   %5=R8, %6=R9, %7=R10, %8=R11, %9=R12,
 *   %10=R13, %11=R14, %12=R15, %13=RBX
 */

/* Argument registers in order */
__attribute__((unused))
static const x86_64_reg_t arg_regs[6] = {
    REG_RDI, REG_RSI, REG_RDX, REG_RCX, REG_R8, REG_R9
};

/*
 * Emit function prologue:
 *   push rbp
 *   mov rbp, rsp
 *   sub rsp, <stack_size>
 */

/* Save caller-saved registers (SSA %0-%8) to stack before a call.
 * %0=RAX, %1=RCX, %2=RDX, %3=RSI, %4=RDI, %5=R8, %6=R9 (R10,R11=scratch) */
static void
emit_caller_save(asm_ctx_t *ctx)
{
    /* Use push/pop instead of sub/mov to avoid RSP-relative addressing.
     * Push in reverse order so restore can pop in forward order. */
    int max_cs = ctx->max_ssa < 7 ? ctx->max_ssa : 7;  /* %0-%6 are caller-saved (RAX..R9), %7+ are callee-saved */
    /* Push in reverse order */
    for (int i = max_cs; i >= 0; i--) {
        x86_64_reg_t reg = ssa_to_reg(i);
        if (reg == REG_NONE) continue;
        if (reg >= REG_R8) {
            tb_byte(&ctx->tb, 0x41);
        }
        tb_byte(&ctx->tb, 0x50 | (reg & 7));
    }
    /* Align stack to 16 bytes if odd number of pushes */
    int n_cs = max_cs + 1;
    if (n_cs % 2 != 0) {
        emit_sub_rsp(&ctx->tb, 8);
    }
}

/* Restore caller-saved registers from stack after a call. */
static void
emit_caller_restore(asm_ctx_t *ctx)
{
    int max_cs = ctx->max_ssa < 7 ? ctx->max_ssa : 7;  /* %0-%6 are caller-saved (RAX..R9), %7+ are callee-saved */
    int n_cs = max_cs + 1;
    if (n_cs % 2 != 0) {
        emit_add_rsp(&ctx->tb, 8);
    }
    /* Pop in forward order */
    for (int i = 0; i <= max_cs; i++) {
        x86_64_reg_t reg = ssa_to_reg(i);
        if (reg == REG_NONE) continue;
        if (reg >= REG_R8) {
            tb_byte(&ctx->tb, 0x41);
        }
        tb_byte(&ctx->tb, 0x58 | (reg & 7));
    }
}

static int
emit_prologue(asm_ctx_t *ctx, int nargs, int max_ssa)
{
    /* push rbp */
    tb_byte(&ctx->tb, 0x55);
    /* mov rbp, rsp (REX.W + 0x8B + ModR/M) */
    uint8_t buf[4];
    int rex = REX_W;
    buf[0] = rex | REX;
    buf[1] = 0x8B;
    buf[2] = _modrm(REG_CODE(REG_RBP), 3, REG_CODE(REG_RSP));
    tb_emit(&ctx->tb, buf, 3);

    /* Allocate stack space for callee-saved regs AND spilled SSA values */
    int stack_size = 0;
    /* %7-%11 are callee-saved (R12,R13,R14,R15,RBX) */
    if (max_ssa >= 7) {
        int saved = max_ssa - 6;
        if (saved > 5) saved = 5;
        stack_size += saved * 8;
    }
    /* Spilled SSA values (id >= X86_MAX_REGS) need 8 bytes each */
    if (max_ssa > X86_MAX_REGS) {
        int n_spilled = max_ssa - X86_MAX_REGS + 1;
        stack_size += n_spilled * 8;
    }
    /* Reserve space for temp_spill + alignment + caller-save area,
     * plus 48 bytes (6*8) for CALL/SYSCALL argument temp slots,
     * plus 8 for syscall number temp slot.
     * Use 256 bytes to ensure temp area is well below SSA spill area
     * (prevents overlap when n_spilled > ~370). */
    stack_size += 512;
    /* Align to 16 bytes */
    stack_size = ((stack_size + 15) / 16) * 16;
    ctx->temp_spill_off = -stack_size;  /* temp spill at bottom of frame */
    if (stack_size > 0) {
        /* sub rsp, stack_size */
        buf[0] = REX | REX_W;
        buf[1] = 0x81;
        buf[2] = _modrm(5, 3, REG_CODE(REG_RSP));
        int32_t sz = stack_size;
        tb_emit(&ctx->tb, buf, 3);
        tb_emit(&ctx->tb, (uint8_t*)&sz, 4);
    }

    /* Save callee-saved registers to stack */
    /* %7=R12, %8=R13, %9=R14, %10=R15, %11=RBX */
    int slot = 0;
    for (int i = 7; i <= 11 && i <= max_ssa; i++) {
        x86_64_reg_t reg = ssa_to_reg(i);
        /* mov [rbp - offset], reg */
        int offset = -((slot + 1) * 8);
        int rex2 = REX_W | (REG_REX(reg) ? REX_R : 0) | REX;
        buf[0] = rex2;
        buf[1] = 0x89;
        buf[2] = _modrm(REG_CODE(reg), 1, REG_CODE(REG_RBP));  /* mod=1: disp8 */
        tb_emit(&ctx->tb, buf, 3);
        int8_t disp8 = (int8_t)offset;
        tb_emit(&ctx->tb, (uint8_t*)&disp8, 1);
        slot++;
    }

    /* Move arguments from ABI registers (RDI, RSI, RDX, RCX, R8, R9)
     * to their SSA register locations. SSA %0=RAX, %1=RCX, %2=RDX,
     * %3=RSI, %4=RDI, %5=R8, %6=R9. Move in reverse to avoid clobbering. */
    {
        static const x86_64_reg_t abi_args[6] = {
            REG_RDI, REG_RSI, REG_RDX, REG_RCX, REG_R8, REG_R9
        };
        int n = nargs < 6 ? nargs : 6;
        /* Move arguments from ABI registers to SSA registers.
         * Use a simple approach: save all sources to stack first,
         * then load all destinations from stack. This avoids all cycles. */
        for (int i = 0; i < n; i++) {
            x86_64_reg_t src = abi_args[i];
            x86_64_reg_t dst = ssa_to_reg(i);
            if (dst == REG_NONE || dst == src) continue;
            /* Save src to temp slot */
            int off = ctx->temp_spill_off + (i + 1) * 8;
            int rex = REX_W | (REG_REX(src) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x89);
            tb_byte(&ctx->tb, _modrm(REG_CODE(src), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)off);
        }
        for (int i = 0; i < n; i++) {
            x86_64_reg_t src = abi_args[i];
            x86_64_reg_t dst = ssa_to_reg(i);
            if (dst == REG_NONE || dst == src) continue;
            /* Load dst from temp slot */
            int off = ctx->temp_spill_off + (i + 1) * 8;
            int rex = REX_W | (REG_REX(dst) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x8B);
            tb_byte(&ctx->tb, _modrm(REG_CODE(dst), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)off);
        }
    }

    /* Load stack arguments (args 7+) from [RBP+16], [RBP+24], ...
     * Stack layout at function entry:
     *   [RBP+0]  = saved RBP
     *   [RBP+8]  = return address
     *   [RBP+16] = arg7 (first stack arg)
     *   [RBP+24] = arg8 (second stack arg)
     *   ... */
    for (int i = 6; i < nargs; i++) {
        x86_64_reg_t dst = ssa_to_reg(i);
        if (dst == REG_NONE) continue;
        int off = 16 + (i - 6) * 8;  /* RBP+16 for arg7, RBP+24 for arg8 */
        /* MOV dst, [RBP+off] */
        if (dst >= REG_R8) {
            /* REX needed for R8-R15 */
            int rex = REX_W | REX | (REG_REX(dst) ? REX_R : 0);
            tb_byte(&ctx->tb, rex);
        } else {
            tb_byte(&ctx->tb, REX_W | REX);
        }
        tb_byte(&ctx->tb, 0x8B);
        if (off >= -128 && off <= 127) {
            tb_byte(&ctx->tb, _modrm(REG_CODE(dst), 1, REG_CODE(REG_RBP)));
            tb_byte(&ctx->tb, (uint8_t)(int8_t)off);
        } else {
            tb_byte(&ctx->tb, _modrm(REG_CODE(dst), 2, REG_CODE(REG_RBP)));
            tb_u32(&ctx->tb, (uint32_t)off);
        }
    }

    return 0;
}

/*
 * Emit function epilogue:
 *   restore callee-saved registers
 *   mov rsp, rbp (or leave)
 *   pop rbp
 *   ret
 */
static int
emit_epilogue(asm_ctx_t *ctx, int max_ssa)
{
    /* Restore callee-saved registers */
    int slot = 0;
    for (int i = 7; i <= 11 && i <= max_ssa; i++) {
        x86_64_reg_t reg = ssa_to_reg(i);
        int offset = -((slot + 1) * 8);
        /* mov reg, [rbp - offset] */
        int rex2 = REX_W | (REG_REX(reg) ? REX_R : 0) | REX;
        uint8_t buf[4];
        buf[0] = rex2;
        buf[1] = 0x8B;
        buf[2] = _modrm(REG_CODE(reg), 1, REG_CODE(REG_RBP));
        tb_emit(&ctx->tb, buf, 3);
        int8_t disp8 = (int8_t)offset;
        tb_emit(&ctx->tb, (uint8_t*)&disp8, 1);
        slot++;
    }

    /* leave = mov rsp, rbp; pop rbp */
    tb_byte(&ctx->tb, 0xC9);
    /* ret */
    tb_byte(&ctx->tb, 0xC3);
    return 0;
}

/*
 * Add a string literal to the data section.
 */
static int
add_string(asm_ctx_t *ctx, const char *str)
{
    for (int i = 0; i < ctx->code->strings.n; i++) {
        if (strcmp(ctx->code->strings.items[i].str, str) == 0) return i;
    }
    int n = ctx->code->strings.n;
    ctx->code->strings.items = realloc(ctx->code->strings.items,
        (n + 1) * sizeof(*ctx->code->strings.items));
    ctx->code->strings.items[n].str = strdup(str);
    ctx->code->strings.items[n].offset = 0;
    ctx->code->strings.n++;
    return n;
}

static void
str_patch_add(asm_ctx_t *ctx, size_t lea_off, int str_idx)
{
    if (ctx->str_patches.count >= ctx->str_patches.cap) {
        ctx->str_patches.cap = ctx->str_patches.cap ? ctx->str_patches.cap * 2 : 16;
        ctx->str_patches.lea_off = realloc(ctx->str_patches.lea_off,
            ctx->str_patches.cap * sizeof(size_t));
        ctx->str_patches.str_idx = realloc(ctx->str_patches.str_idx,
            ctx->str_patches.cap * sizeof(int));
    }
    ctx->str_patches.lea_off[ctx->str_patches.count] = lea_off;
    ctx->str_patches.str_idx[ctx->str_patches.count] = str_idx;
    ctx->str_patches.count++;
}

static void
global_patch_add(asm_ctx_t *ctx, size_t lea_off, int sym_idx)
{
    if (ctx->global_patches.count >= ctx->global_patches.cap) {
        ctx->global_patches.cap = ctx->global_patches.cap ? ctx->global_patches.cap * 2 : 16;
        ctx->global_patches.lea_off = realloc(ctx->global_patches.lea_off,
            ctx->global_patches.cap * sizeof(size_t));
        ctx->global_patches.sym_idx = realloc(ctx->global_patches.sym_idx,
            ctx->global_patches.cap * sizeof(int));
    }
    ctx->global_patches.lea_off[ctx->global_patches.count] = lea_off;
    ctx->global_patches.sym_idx[ctx->global_patches.count] = sym_idx;
    ctx->global_patches.count++;
}


/*
 * Get the register from an operand (assuming it's a register operand).
 */
static x86_64_reg_t
operand_reg(ir_operand_t *op)
{
    if (op->type == IR_OPERAND_REG) {
        int id = ssa_id(op->u.reg.id);
        x86_64_reg_t r = ssa_to_reg(id);
        if (r == REG_NONE) {
            /* Spilled: load from stack into R11 (R10 reserved for spilled results) */
            return spill_load(g_cur_tb, id, REG_R11);
        }
        return r;
    }
    return REG_NONE;
}

/* Like operand_reg but uses specified scratch for spilled values */
static x86_64_reg_t
operand_reg_scratch(ir_operand_t *op, x86_64_reg_t scratch)
{
    if (op->type == IR_OPERAND_REG) {
        int id = ssa_id(op->u.reg.id);
        x86_64_reg_t r = ssa_to_reg(id);
        if (r == REG_NONE) {
            return spill_load(g_cur_tb, id, scratch);
        }
        return r;
    }
    return REG_NONE;
}

/*
 * Get a register for an operand, loading immediates into a temp register.
 */
static int64_t operand_imm(ir_operand_t *op, int *ok);
static int emit_mov_imm(textbuf_t *tb, x86_64_reg_t reg, int64_t val);

/*
 * Get immediate value from an operand.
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
    case IR_IMM_F32: {
        /* Widen f32 to f64 and reinterpret as i64.
         * All float values in registers are stored as f64 bit patterns,
         * so f32 constants must be widened to match. */
        float f = op->u.imm.u.f32;
        double d = (double)f;
        int64_t bits;
        memcpy(&bits, &d, 8);
        return bits;
    }
    case IR_IMM_F64: {
        /* Reinterpret f64 bits as i64 */
        double d = op->u.imm.u.f64;
        int64_t bits;
        memcpy(&bits, &d, 8);
        return bits;
    }
    default: *ok = 0; return 0;
    }
}

/*
 * Compile a single DFIR instruction to x86-64 machine code.
 */
static x86_64_reg_t operand_reg_or_imm_scratch(asm_ctx_t *ctx, ir_operand_t *op, x86_64_reg_t scratch);
static x86_64_reg_t operand_reg_or_imm(asm_ctx_t *ctx, ir_operand_t *op);
static void str_patch_add(asm_ctx_t *ctx, size_t lea_off, int str_idx);

static x86_64_reg_t
operand_reg_or_imm_scratch(asm_ctx_t *ctx, ir_operand_t *op, x86_64_reg_t scratch)
{
    if (op->type == IR_OPERAND_IMM) {
        int ok;
        int64_t val = operand_imm(op, &ok);
        if (ok) {
            emit_mov_imm(&ctx->tb, scratch, val);
            return scratch;
        }
    }
    return operand_reg_scratch(op, scratch);
}

static x86_64_reg_t
__attribute__((unused))
operand_reg_or_imm(asm_ctx_t *ctx, ir_operand_t *op)
{
    return operand_reg_or_imm_scratch(ctx, op, REG_R10);
}

/* Forward declarations */
static void emit_cvtsi2sd(textbuf_t *tb, x86_64_reg_t xmm, x86_64_reg_t src);
static void emit_movq_xmm2r(textbuf_t *tb, x86_64_reg_t dst, x86_64_reg_t xmm);

/*
 * Load an operand for a float operation. If the operand is an integer
 * immediate, convert it to f64 via CVTSI2SD before returning.
 * This is needed because the optimizer may replace float constants
 * with integer immediates (e.g., cast 1000 -> just 1000).
 */
static x86_64_reg_t
operand_float_scratch(asm_ctx_t *ctx, ir_operand_t *op, x86_64_reg_t scratch)
{
    if (op->type == IR_OPERAND_IMM) {
        /* Float immediate: load raw f64 bits directly into GPR.
         * The GPR stores f64 as bits, so no conversion is needed. */
        if (op->u.imm.type == IR_IMM_F64) {
            int64_t bits;
            memcpy(&bits, &op->u.imm.u.f64, sizeof(bits));
            emit_mov_imm(&ctx->tb, scratch, bits);
            return scratch;
        }
        if (op->u.imm.type == IR_IMM_F32) {
            /* Widen f32 to f64, then load bits */
            double dval = (double)op->u.imm.u.f32;
            int64_t bits;
            memcpy(&bits, &dval, sizeof(bits));
            emit_mov_imm(&ctx->tb, scratch, bits);
            return scratch;
        }
        /* Integer immediate in float context: convert to f64 via CVTSI2SD */
        int ok;
        int64_t val = operand_imm(op, &ok);
        if (ok) {
            emit_mov_imm(&ctx->tb, scratch, val);
            emit_cvtsi2sd(&ctx->tb, REG_XMM0, scratch);
            emit_movq_xmm2r(&ctx->tb, scratch, REG_XMM0);
            return scratch;
        }
    }
    return operand_reg_scratch(op, scratch);
}



/* Check if an operand is a float-typed register */
static int
is_float_reg(ir_operand_t *op)
{
    if (op->type == IR_OPERAND_REG) {
        if (op->u.reg.type == IR_REG_F32 || op->u.reg.type == IR_REG_F64) {
            return 1;
        }
    }
    return 0;
}

/* Check if instruction result is float-typed */
static int
inst_result_is_float(ir_instr_t *inst)
{
    if (inst->result.n > 0 && inst->result.reg[0].id) {
        ir_reg_type_t type = inst->result.reg[0].type;
        if (type == IR_REG_F32 || type == IR_REG_F64) {
            return 1;
        }
    }
    return 0;
}

/* Emit MOVQ r64 -> XMM: 0x66 REX.W 0x0F 0x6E /r */
static void
emit_movq_r2xmm(textbuf_t *tb, x86_64_reg_t xmm, x86_64_reg_t src)
{
    int rex = REX_W;
    if (REG_REX(xmm)) rex |= REX_R;
    if (REG_REX(src)) rex |= REX_B;
    tb_byte(tb, 0x66);
    tb_byte(tb, rex | REX);
    tb_byte(tb, 0x0F);
    tb_byte(tb, 0x6E);
    tb_byte(tb, _modrm(REG_CODE(xmm), 3, REG_CODE(src)));
}

/* Emit MOVQ XMM -> r64: 0x66 REX.W 0x0F 0x7E /r */
static void
emit_movq_xmm2r(textbuf_t *tb, x86_64_reg_t dst, x86_64_reg_t xmm)
{
    int rex = REX_W;
    /* MOVQ r64, XMM: XMM is in reg field (REX.R), r64 is in rm field (REX.B) */
    if (REG_REX(dst)) rex |= REX_B;
    if (REG_REX(xmm)) rex |= REX_R;
    tb_byte(tb, 0x66);
    tb_byte(tb, rex | REX);
    tb_byte(tb, 0x0F);
    tb_byte(tb, 0x7E);
    tb_byte(tb, _modrm(REG_CODE(xmm), 3, REG_CODE(dst)));
}

/* Emit SSE2 arithmetic: 0xF2 [REX] 0x0F <opcode> /r */
static void
emit_sse2_arith(textbuf_t *tb, uint8_t opcode, x86_64_reg_t dst, x86_64_reg_t src)
{
    int rex = 0;
    if (REG_REX(dst)) rex |= REX_R;
    if (REG_REX(src)) rex |= REX_B;
    tb_byte(tb, 0xF2);
    if (rex) tb_byte(tb, rex | REX);
    tb_byte(tb, 0x0F);
    tb_byte(tb, opcode);
    tb_byte(tb, _modrm(REG_CODE(dst), 3, REG_CODE(src)));
}

/* CVTSD2SS: 0xF2 [REX] 0x0F 0x5A /r */
static void
emit_cvtsd2ss(textbuf_t *tb, x86_64_reg_t dst, x86_64_reg_t src)
{
    int rex = 0;
    if (REG_REX(dst)) rex |= REX_R;
    if (REG_REX(src)) rex |= REX_B;
    tb_byte(tb, 0xF2);
    if (rex) tb_byte(tb, rex | REX);
    tb_byte(tb, 0x0F);
    tb_byte(tb, 0x5A);
    tb_byte(tb, _modrm(REG_CODE(dst), 3, REG_CODE(src)));
}

/* CVTSS2SD: 0xF3 [REX] 0x0F 0x5A /r */
static void
emit_cvtss2sd(textbuf_t *tb, x86_64_reg_t dst, x86_64_reg_t src)
{
    int rex = 0;
    if (REG_REX(dst)) rex |= REX_R;
    if (REG_REX(src)) rex |= REX_B;
    tb_byte(tb, 0xF3);
    if (rex) tb_byte(tb, rex | REX);
    tb_byte(tb, 0x0F);
    tb_byte(tb, 0x5A);
    tb_byte(tb, _modrm(REG_CODE(dst), 3, REG_CODE(src)));
}

/* Check if a callee is a libc function that returns a float in XMM0 */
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

/* Emit CVTTSD2SI r64, XMM: 0xF2 REX.W 0x0F 0x2C /r
 * Convert scalar double to signed 64-bit integer with truncation */
static void
emit_cvttsd2si(textbuf_t *tb, x86_64_reg_t dst, x86_64_reg_t xmm)
{
    int rex = REX_W | (REG_REX(dst) ? REX_R : 0) | REX;
    tb_byte(tb, 0xF2);
    tb_byte(tb, rex);
    tb_byte(tb, 0x0F);
    tb_byte(tb, 0x2C);
    tb_byte(tb, _modrm(REG_CODE(dst), 3, REG_CODE(xmm)));
}

/* Emit CVTSI2SD XMM, r64: 0xF2 REX.W 0x0F 0x2A /r
 * Convert signed 64-bit integer to scalar double */
static void
emit_cvtsi2sd(textbuf_t *tb, x86_64_reg_t xmm, x86_64_reg_t src)
{
    int rex = REX_W | (REG_REX(xmm) ? REX_R : 0) | (REG_REX(src) ? REX_B : 0) | REX;
    tb_byte(tb, 0xF2);
    tb_byte(tb, rex);
    tb_byte(tb, 0x0F);
    tb_byte(tb, 0x2A);
    tb_byte(tb, _modrm(REG_CODE(xmm), 3, REG_CODE(src)));
}


/* UCOMISD: 0x66 [REX] 0x0F 0x2E /r — unordered compare scalar double */
static void
emit_ucomisd(textbuf_t *tb, x86_64_reg_t xmm1, x86_64_reg_t xmm2)
{
    int rex = 0;
    if (REG_REX(xmm1)) rex |= REX_R;
    if (REG_REX(xmm2)) rex |= REX_B;
    tb_byte(tb, 0x66);
    if (rex) tb_byte(tb, rex | REX);
    tb_byte(tb, 0x0F);
    tb_byte(tb, 0x2E);
    tb_byte(tb, _modrm(REG_CODE(xmm1), 3, REG_CODE(xmm2)));
}

/* MOVSS store: 0xF3 [REX] 0x0F 0x11 /r [base] */
static void
emit_movss_store(textbuf_t *tb, x86_64_reg_t src, x86_64_reg_t base)
{
    int rex = 0;
    if (REG_REX(src)) rex |= REX_R;
    if (REG_REX(base)) rex |= REX_B;
    tb_byte(tb, 0xF3);
    if (rex) tb_byte(tb, rex | REX);
    tb_byte(tb, 0x0F);
    tb_byte(tb, 0x11);
    if (REG_CODE(base) == 4) {
        tb_byte(tb, _modrm(REG_CODE(src), 0, 4));
        tb_byte(tb, _sib(4, 4, 0));
    } else if (REG_CODE(base) == 5) {
        tb_byte(tb, _modrm(REG_CODE(src), 1, 5));
        tb_byte(tb, 0);
    } else {
        tb_byte(tb, _modrm(REG_CODE(src), 0, REG_CODE(base)));
    }
}

/* MOVSS load: 0xF3 [REX] 0x0F 0x10 /r [base] */
static void
emit_movss_load(textbuf_t *tb, x86_64_reg_t dst, x86_64_reg_t base)
{
    int rex = 0;
    if (REG_REX(dst)) rex |= REX_R;
    if (REG_REX(base)) rex |= REX_B;
    tb_byte(tb, 0xF3);
    if (rex) tb_byte(tb, rex | REX);
    tb_byte(tb, 0x0F);
    tb_byte(tb, 0x10);
    if (REG_CODE(base) == 4) {
        tb_byte(tb, _modrm(REG_CODE(dst), 0, 4));
        tb_byte(tb, _sib(4, 4, 0));
    } else if (REG_CODE(base) == 5) {
        tb_byte(tb, _modrm(REG_CODE(dst), 1, 5));
        tb_byte(tb, 0);
    } else {
        tb_byte(tb, _modrm(REG_CODE(dst), 0, REG_CODE(base)));
    }
}

/* Try to emit a binary op with immediate second operand.
 * Returns 1 if handled, 0 if not (caller should use register form).
 * subopcode: 0=add, 1=or, 4=and, 5=sub, 6=xor */
static int
try_emit_binop_imm(asm_ctx_t *ctx, x86_64_reg_t dst, x86_64_reg_t src0,
                   ir_operand_t *src1_op, uint8_t subopcode)
{
    if (src1_op->type != IR_OPERAND_IMM) return 0;
    int ok;
    int64_t val = operand_imm(src1_op, &ok);
    if (!ok) return 0;

    /* mov dst, src0 */
    if (dst != src0) {
        emit_mov_rr(&ctx->tb, dst, src0);
    }
    /* op dst, imm32 — REX.W 0x81 /subopcode imm32 */
    {
        uint8_t buf[8];
        int pos = 0;
        int rex = REX_W | (REG_REX(dst) ? REX_B : 0) | REX;
        buf[pos++] = rex;
        buf[pos++] = 0x81;
        buf[pos++] = _modrm(subopcode, 3, REG_CODE(dst));
        int32_t imm32 = (int32_t)val;
        memcpy(buf + pos, &imm32, 4); pos += 4;
        tb_emit(&ctx->tb, buf, pos);
    }
    return 1;
}

/*
 * Shift by a variable count: dst = operand0 << operand1 (subop 4, SHL) or
 * operand0 >> operand1 (subop 7, SAR).
 *
 * The count has to be in CL, and RCX is also the register of SSA value %1.
 * The value is shifted in R10, RCX is saved and restored around the shift,
 * and the result reaches dst only after RCX is restored.  The earlier code
 * shifted in dst itself, so a result that lives in RCX was overwritten by
 * the restore, and it never loaded an immediate left operand (5 << n).
 */
static int
emit_shift_cl(asm_ctx_t *ctx, ir_instr_t *inst, x86_64_reg_t dst, int rspill,
              int subop)
{
    x86_64_reg_t val, cnt;
    int rcx_off = ctx->temp_spill_off + 128;
    int ret;

    val = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
    cnt = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
    if (val != REG_R10) emit_mov_rr(&ctx->tb, REG_R10, val);
    /* mov [rbp + rcx_off], rcx */
    tb_byte(&ctx->tb, REX_W | REX);
    tb_byte(&ctx->tb, 0x89);
    tb_byte(&ctx->tb, _modrm(1, 2, 5));
    tb_u32(&ctx->tb, (uint32_t)rcx_off);
    if (cnt != REG_RCX) emit_mov_rr(&ctx->tb, REG_RCX, cnt);
    /* shl/sar r10, cl: REX.W+B 0xD3 /subop */
    {
        uint8_t buf[3];
        buf[0] = REX_W | REX_B | REX;
        buf[1] = 0xD3;
        buf[2] = _modrm(subop, 3, REG_CODE(REG_R10));
        ret = tb_emit(&ctx->tb, buf, 3);
    }
    /* mov rcx, [rbp + rcx_off] */
    tb_byte(&ctx->tb, REX_W | REX);
    tb_byte(&ctx->tb, 0x8B);
    tb_byte(&ctx->tb, _modrm(1, 2, 5));
    tb_u32(&ctx->tb, (uint32_t)rcx_off);
    if (dst != REG_R10) emit_mov_rr(&ctx->tb, dst, REG_R10);
    if (rspill) spill_store(&ctx->tb, dst, rspill);
    return ret;
}

static int
compile_instr(asm_ctx_t *ctx, ir_instr_t *inst)
{
    g_cur_tb = &ctx->tb;
    x86_64_reg_t dst, src0, src1;
    int ok;
    int64_t imm;
    /* size_t reloff; -- unused */

    int rspill = 0;
    int ret;
    dst = REG_NONE;
    if (inst->result.n > 0) {
        int id = ssa_id(inst->result.reg[0].id);
        dst = ssa_to_reg(id);
        if (dst == REG_NONE) { dst = REG_R10; rspill = id; }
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
                uint8_t buf[3];
                int rex = REX_W | (REG_REX(dst) ? REX_R : 0) | REX;
                buf[0] = rex;
                buf[1] = 0x8D;  /* LEA */
                buf[2] = _modrm(REG_CODE(dst), 0, 5);  /* RIP-relative */
                tb_emit(&ctx->tb, buf, 3);
                size_t off = ctx->tb.size;
                tb_u32(&ctx->tb, 0);
                global_patch_add(ctx, off, si);
                if (rspill) spill_store(&ctx->tb, dst, rspill);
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
                    /* LEA dst, [rip + 0] -- placeholder, resolved by relocation */
                    uint8_t buf[3];
                    int rex = REX_W | (REG_REX(dst) ? REX_R : 0) | REX;
                    buf[0] = rex;
                    buf[1] = 0x8D;  /* LEA */
                    buf[2] = _modrm(REG_CODE(dst), 0, 5);  /* RIP-relative */
                    tb_emit(&ctx->tb, buf, 3);
                    size_t off = ctx->tb.size;
                    tb_u32(&ctx->tb, 0);  /* placeholder disp32 */
                    global_patch_add(ctx, off, si);
                    if (rspill) spill_store(&ctx->tb, dst, rspill);
                    return 0;
                }
            }
            /* String constant: emit LEA with relocation */
            int sid = add_string(ctx, str);
            /* lea dst, [rip + 0] — placeholder, patched later */
            uint8_t buf[7];
            int rex = REX_W | (REG_REX(dst) ? REX_R : 0) | REX;
            buf[0] = rex;
            buf[1] = 0x8D;  /* LEA */
            buf[2] = _modrm(REG_CODE(dst), 0, 5);  /* mod=0, rm=5 = RIP-relative */
            tb_emit(&ctx->tb, buf, 3);
            size_t off = ctx->tb.size;
            tb_u32(&ctx->tb, 0);  /* placeholder disp32 */
            str_patch_add(ctx, off, sid);
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        imm = operand_imm(&inst->operands[0], &ok);
        if (!ok) return -1;
        emit_mov_imm(&ctx->tb, dst, imm);
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;

    case IR_OPCODE_MOV:
        /* operands[0] = source, operands[1] = destination */
        src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
        /* Check if destination is spilled */
        if (inst->operands[1].type == IR_OPERAND_REG) {
            int dst_id = ssa_id(inst->operands[1].u.reg.id);
            x86_64_reg_t dst_reg = ssa_to_reg(dst_id);
            if (dst_reg == REG_NONE) {
                /* Destination is spilled: store directly */
                spill_store(&ctx->tb, src0, dst_id);
                return 0;
            }
            return emit_mov_rr(&ctx->tb, dst_reg, src0);
        }
        return emit_mov_rr(&ctx->tb, dst, src0);

    case IR_OPCODE_ADD:
        /* Float ADD: use SSE2 ADDSD */
        if (inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 ||
              inst->operands[1].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 ||
              inst->operands[0].u.imm.type == IR_IMM_F64))) {
            src0 = operand_float_scratch(ctx, &inst->operands[0], REG_R10);
            src1 = operand_float_scratch(ctx, &inst->operands[1], REG_R11);
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_sse2_arith(&ctx->tb, 0x58, REG_XMM0, REG_XMM1);  /* ADDSD */
            emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        /* If src0 is immediate, load it directly into dst */
        if (inst->operands[0].type == IR_OPERAND_IMM) {
            int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
            if (ok) { emit_mov_imm(&ctx->tb, dst, v); src0 = dst; }
            else src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        } else src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
        if (try_emit_binop_imm(ctx, dst, src0, &inst->operands[1], 0)) {
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        emit_mov_rr(&ctx->tb, dst, src0);
        emit_rr(&ctx->tb, 0x01, dst, src1, 1);  /* dst += src1 */
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;

    case IR_OPCODE_SUB:
        /* Float SUB: use SSE2 SUBSD */
        if (inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 ||
              inst->operands[1].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 ||
              inst->operands[0].u.imm.type == IR_IMM_F64))) {
            src0 = operand_float_scratch(ctx, &inst->operands[0], REG_R10);
            src1 = operand_float_scratch(ctx, &inst->operands[1], REG_R11);
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_sse2_arith(&ctx->tb, 0x5C, REG_XMM0, REG_XMM1);  /* SUBSD */
            emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        if (inst->operands[0].type == IR_OPERAND_IMM) {
            int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
            if (ok) { emit_mov_imm(&ctx->tb, dst, v); src0 = dst; }
            else src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        } else src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
        if (try_emit_binop_imm(ctx, dst, src0, &inst->operands[1], 5)) {
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        emit_mov_rr(&ctx->tb, dst, src0);
        emit_rr(&ctx->tb, 0x29, dst, src1, 1);  /* dst -= src1 */
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;

    case IR_OPCODE_MUL:
        /* Float MUL: use SSE2 MULSD */
        if (inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 ||
              inst->operands[1].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 ||
              inst->operands[0].u.imm.type == IR_IMM_F64))) {
            src0 = operand_float_scratch(ctx, &inst->operands[0], REG_R10);
            src1 = operand_float_scratch(ctx, &inst->operands[1], REG_R11);
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_sse2_arith(&ctx->tb, 0x59, REG_XMM0, REG_XMM1);  /* MULSD */
            emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        /* Load src0 first, move to dst, then load src1 using R10 scratch.
         * This avoids using R11 (SSA %7) as scratch. */
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        emit_mov_rr(&ctx->tb, dst, src0);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        /* imul dst, src1 — REX.W 0x0F AF /r */
        {
            uint8_t buf[4];
            int pos = 0;
            int rex = REX_W;
            int modrm = _modrm(REG_CODE(dst), 3, REG_CODE(src1));
            rex |= REG_REX(dst) ? REX_R : 0;
            rex |= REG_REX(src1) ? REX_B : 0;
            if (rex) buf[pos++] = rex | REX;
            buf[pos++] = 0x0F;
            buf[pos++] = 0xAF;
            buf[pos++] = modrm;
            int ret = tb_emit(&ctx->tb, buf, pos);
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return ret;
        }

    case IR_OPCODE_NEG:
        if (inst_result_is_float(inst)) {
            /* Float negation: XORPD with sign bit mask (0x8000000000000000)
             * This flips the sign bit of the f64 value stored in a GPR. */
            src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
            /* Move value to XMM0 */
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            /* Load sign mask into XMM1 */
            emit_mov_imm(&ctx->tb, REG_R10, (int64_t)0x8000000000000000ULL);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, REG_R10);
            /* XORPD XMM0, XMM1: flip sign bit */
            tb_byte(&ctx->tb, 0x66);
            tb_byte(&ctx->tb, 0x0F);
            tb_byte(&ctx->tb, 0x57);
            tb_byte(&ctx->tb, _modrm(REG_CODE(REG_XMM0), 3, REG_CODE(REG_XMM1)));
            /* Move result back to GPR */
            emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        /* Handle immediate operand: load into dst first, then negate */
        if (inst->operands[0].type == IR_OPERAND_IMM) {
            int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
            if (ok) {
                emit_mov_imm(&ctx->tb, dst, v);
                src0 = dst;
            } else {
                src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
                emit_mov_rr(&ctx->tb, dst, src0);
            }
        } else {
            src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
            /* Copy to dst first to avoid clobbering src0 */
            emit_mov_rr(&ctx->tb, dst, src0);
        }
        /* neg r/m64 — F7 /3 */
        {
            uint8_t buf[4];
            int pos = 0;
            int rex = REX_W | (REG_REX(dst) ? REX_B : 0) | REX;
            int modrm = _modrm(3, 3, REG_CODE(dst));
            buf[pos++] = rex;
            buf[pos++] = 0xF7;
            buf[pos++] = modrm;
            ret = tb_emit(&ctx->tb, buf, pos);
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return ret;
        }

    case IR_OPCODE_NOT:
        src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
        /* not r/m64 — F7 /2 */
        {
            emit_mov_rr(&ctx->tb, dst, src0);
            uint8_t buf[4];
            int pos = 0;
            int rex = REX_W | (REG_REX(dst) ? REX_B : 0) | REX;
            int modrm = _modrm(2, 3, REG_CODE(dst));
            buf[pos++] = rex;
            buf[pos++] = 0xF7;
            buf[pos++] = modrm;
            ret = tb_emit(&ctx->tb, buf, pos);
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return ret;
        }

    case IR_OPCODE_AND:
        if (inst->operands[0].type == IR_OPERAND_IMM) {
            int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
            if (ok) { emit_mov_imm(&ctx->tb, dst, v); src0 = dst; }
            else src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        } else src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
        if (try_emit_binop_imm(ctx, dst, src0, &inst->operands[1], 4)) {
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        emit_mov_rr(&ctx->tb, dst, src0);
        emit_rr(&ctx->tb, 0x21, dst, src1, 1);  /* dst &= src1 */
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;

    case IR_OPCODE_OR:
        if (inst->operands[0].type == IR_OPERAND_IMM) {
            int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
            if (ok) { emit_mov_imm(&ctx->tb, dst, v); src0 = dst; }
            else src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        } else src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
        if (try_emit_binop_imm(ctx, dst, src0, &inst->operands[1], 1)) {
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        emit_mov_rr(&ctx->tb, dst, src0);
        emit_rr(&ctx->tb, 0x09, dst, src1, 1);  /* dst |= src1 */
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;

    case IR_OPCODE_XOR:
        if (inst->operands[0].type == IR_OPERAND_IMM) {
            int ok; int64_t v = operand_imm(&inst->operands[0], &ok);
            if (ok) { emit_mov_imm(&ctx->tb, dst, v); src0 = dst; }
            else src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        } else src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
        if (try_emit_binop_imm(ctx, dst, src0, &inst->operands[1], 6)) {
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        emit_mov_rr(&ctx->tb, dst, src0);
        emit_rr(&ctx->tb, 0x31, dst, src1, 1);  /* dst ^= src1 */
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;

    case IR_OPCODE_SHL:
        return emit_shift_cl(ctx, inst, dst, rspill, 4);  /* SHL r/m64, CL */

    case IR_OPCODE_SHR:
        return emit_shift_cl(ctx, inst, dst, rspill, 7);  /* SAR r/m64, CL */

    case IR_OPCODE_CMP_EQ: {
        int is_float_cmp = inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 || inst->operands[0].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 || inst->operands[1].u.imm.type == IR_IMM_F64));
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        if (is_float_cmp) {
            /* Float comparison, as for the other five: UCOMISD.  The
             * code here used to XOR the sign bit into both operands with
             * R11 as its scratch register.  R11 is also where the second
             * operand is loaded when it is a constant or lives on the
             * stack, so x == 2.0 compared x with 0 and was false. */
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_ucomisd(&ctx->tb, REG_XMM0, REG_XMM1);
            emit_setcc_movzx(&ctx->tb, 0x04, dst);  /* sete (ZF=1) */
        } else {
            emit_cmp_rr(&ctx->tb, src0, src1);
            emit_setcc_movzx(&ctx->tb, 0x04, dst);  /* sete */
        }
        if (rspill) spill_store(&ctx->tb, dst, rspill); return 0;
    }

    case IR_OPCODE_CMP_NE: {
        int is_float_cmp = inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 || inst->operands[0].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 || inst->operands[1].u.imm.type == IR_IMM_F64));
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        if (is_float_cmp) {
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_ucomisd(&ctx->tb, REG_XMM0, REG_XMM1);
            emit_setcc_movzx(&ctx->tb, 0x05, dst);  /* setne (ZF=0) */
        } else {
            emit_cmp_rr(&ctx->tb, src0, src1);
            emit_setcc_movzx(&ctx->tb, 0x05, dst);  /* setne */
        }
        if (rspill) spill_store(&ctx->tb, dst, rspill); return 0;
    }

    case IR_OPCODE_CMP_LT: {
        int is_float_cmp = inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 || inst->operands[0].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 || inst->operands[1].u.imm.type == IR_IMM_F64));
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        if (is_float_cmp) {
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_ucomisd(&ctx->tb, REG_XMM0, REG_XMM1);
            emit_setcc_movzx(&ctx->tb, 0x02, dst);  /* setb (CF=1, src0 < src1) */
        } else {
            emit_cmp_rr(&ctx->tb, src0, src1);
            emit_setcc_movzx(&ctx->tb, 0x0C, dst);  /* setl */
        }
        if (rspill) spill_store(&ctx->tb, dst, rspill); return 0;
    }

    case IR_OPCODE_CMP_LE: {
        int is_float_cmp = inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 || inst->operands[0].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 || inst->operands[1].u.imm.type == IR_IMM_F64));
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        if (is_float_cmp) {
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_ucomisd(&ctx->tb, REG_XMM0, REG_XMM1);
            emit_setcc_movzx(&ctx->tb, 0x06, dst);  /* setbe (CF=1 or ZF=1) */
        } else {
            emit_cmp_rr(&ctx->tb, src0, src1);
            emit_setcc_movzx(&ctx->tb, 0x0E, dst);  /* setle */
        }
        if (rspill) spill_store(&ctx->tb, dst, rspill); return 0;
    }

    case IR_OPCODE_CMP_GT: {
        int is_float_cmp = inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 || inst->operands[0].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 || inst->operands[1].u.imm.type == IR_IMM_F64));
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        if (is_float_cmp) {
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_ucomisd(&ctx->tb, REG_XMM0, REG_XMM1);
            emit_setcc_movzx(&ctx->tb, 0x07, dst);  /* seta (CF=0 and ZF=0, src0 > src1) */
        } else {
            emit_cmp_rr(&ctx->tb, src0, src1);
            emit_setcc_movzx(&ctx->tb, 0x0F, dst);  /* setg */
        }
        if (rspill) spill_store(&ctx->tb, dst, rspill); return 0;
    }

    case IR_OPCODE_CMP_GE: {
        int is_float_cmp = inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 || inst->operands[0].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 || inst->operands[1].u.imm.type == IR_IMM_F64));
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        if (is_float_cmp) {
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_ucomisd(&ctx->tb, REG_XMM0, REG_XMM1);
            emit_setcc_movzx(&ctx->tb, 0x03, dst);  /* setae (CF=0, src0 >= src1) */
        } else {
            emit_cmp_rr(&ctx->tb, src0, src1);
            emit_setcc_movzx(&ctx->tb, 0x0D, dst);  /* setge */
        }
        if (rspill) spill_store(&ctx->tb, dst, rspill); return 0;
    }

    case IR_OPCODE_BR: {
        /* jmp label — emit placeholder, save patch */
        tb_byte(&ctx->tb, 0xE9);  /* jmp rel32 */
        size_t patch_off = ctx->tb.size;
        tb_u32(&ctx->tb, 0);  /* placeholder */
        if (inst->noperands > 0 && inst->operands[0].type == IR_OPERAND_LABEL) {
            patch_list_add(&ctx->patches, patch_off, inst->operands[0].u.label, 5);
        }
        return 0;
    }

    case IR_OPCODE_BR_COND: {
        /* test reg, reg; jz $else; jmp $then */
        src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
        emit_rr(&ctx->tb, 0x85, src0, src0, 1);  /* test reg, reg */
        /* jz rel32: 0F 84 cd */
        tb_byte(&ctx->tb, 0x0F);
        tb_byte(&ctx->tb, 0x84);
        size_t patch_off = ctx->tb.size;
        tb_u32(&ctx->tb, 0);  /* placeholder for jz $else */
        if (inst->noperands > 2 && inst->operands[2].type == IR_OPERAND_LABEL) {
            patch_list_add(&ctx->patches, patch_off, inst->operands[2].u.label, 6);
        }
        /* jmp $then */
        tb_byte(&ctx->tb, 0xE9);  /* jmp rel32 */
        size_t patch_off2 = ctx->tb.size;
        tb_u32(&ctx->tb, 0);  /* placeholder for jmp $then */
        if (inst->noperands > 1 && inst->operands[1].type == IR_OPERAND_LABEL) {
            patch_list_add(&ctx->patches, patch_off2, inst->operands[1].u.label, 5);
        }
        return 0;
    }

    case IR_OPCODE_RET:
        /* Move return value to RAX if needed */
        if (inst->noperands > 0) {
            if (inst->operands[0].type == IR_OPERAND_IMM) {
                /* Load immediate into RAX */
                int ok;
                int64_t val = operand_imm(&inst->operands[0], &ok);
                if (ok) emit_mov_imm(&ctx->tb, REG_RAX, val);
            } else {
                src0 = operand_reg_scratch(&inst->operands[0], REG_R10);
                if (src0 != REG_RAX) {
                    emit_mov_rr(&ctx->tb, REG_RAX, src0);
                }
            }
        }
        /* Emit full epilogue */
        emit_epilogue(ctx, ctx->max_ssa);
        return 0;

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
                emit_caller_save(ctx);
                if (nargs > 0) {
                    ir_operand_t *arg = &inst->operands[0];
                    if (arg->type == IR_OPERAND_IMM &&
                        arg->u.imm.type == IR_IMM_STR) {
                        /* String argument */
                        const char *str = arg->u.imm.u.str ? arg->u.imm.u.str : "";
                        if (is_println) {
                            /* println(string): use puts */
                            int sid = add_string(ctx, str);
                            /* lea rdi, [rip+disp32] — RIP-relative addressing */
                            uint8_t buf[7];
                            int pos = 0;
                            buf[pos++] = REX_W | REX;
                            buf[pos++] = 0x8D;
                            buf[pos++] = _modrm(7, 0, 5);  /* mod=0, reg=RDI, rm=5(RIP) */
                            buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0;
                            size_t off = ctx->tb.size;
                            tb_emit(&ctx->tb, buf, pos);
                            str_patch_add(ctx, off + 3, sid);
                            /* call puts */
                            int si = add_sym(ctx->code, ARCH_SYM_GLOBAL, "puts", 0, 0);
                            size_t rp;
                            emit_call(&ctx->tb, &rp);
                            add_rel(ctx->code, ARCH_REL_BRANCH, rp, si);
                        } else {
                            /* print(string): use printf with string as format */
                            int sid = add_string(ctx, str);
                            uint8_t buf[7];
                            int pos = 0;
                            buf[pos++] = REX_W | REX;
                            buf[pos++] = 0x8D;
                            buf[pos++] = _modrm(7, 0, 5);  /* lea rdi, [rip+disp32] */
                            buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0;
                            size_t off = ctx->tb.size;
                            tb_emit(&ctx->tb, buf, pos);
                            str_patch_add(ctx, off + 3, sid);
                            /* Set AL=0 for variadic ABI (no vector args) */
                            tb_byte(&ctx->tb, 0x31); tb_byte(&ctx->tb, 0xC0);
                            int si = add_sym(ctx->code, ARCH_SYM_GLOBAL, "printf", 0, 0);
                            size_t rp;
                            emit_call(&ctx->tb, &rp);
                            add_rel(ctx->code, ARCH_REL_BRANCH, rp, si);
                        }
                    } else if (is_float_reg(arg) ||
                               (arg->type == IR_OPERAND_IMM &&
                                (arg->u.imm.type == IR_IMM_F32 ||
                                 arg->u.imm.type == IR_IMM_F64))) {
                        /* Float argument: printf("%f\n", val) with the
                         * value in XMM0 and AL = 1 (one vector register).
                         * A float used to be printed as an integer: its
                         * bits, or the low half of them. */
                        const char *fmt = is_println ? "%f\n" : "%f";
                        int fsrc = operand_reg_or_imm_scratch(ctx, arg, REG_R10);
                        emit_movq_r2xmm(&ctx->tb, REG_XMM0, fsrc);
                        int sid_fmt = add_string(ctx, fmt);
                        uint8_t buf[7];
                        int pos = 0;
                        buf[pos++] = REX_W | REX;
                        buf[pos++] = 0x8D;
                        buf[pos++] = _modrm(7, 0, 5);  /* lea rdi, [rip+disp32] */
                        buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0;
                        size_t off1 = ctx->tb.size;
                        tb_emit(&ctx->tb, buf, pos);
                        str_patch_add(ctx, off1 + 3, sid_fmt);
                        /* mov eax, 1 */
                        tb_byte(&ctx->tb, 0xB8);
                        tb_byte(&ctx->tb, 0x01); tb_byte(&ctx->tb, 0x00);
                        tb_byte(&ctx->tb, 0x00); tb_byte(&ctx->tb, 0x00);
                        int si = add_sym(ctx->code, ARCH_SYM_GLOBAL, "printf", 0, 0);
                        size_t rp;
                        emit_call(&ctx->tb, &rp);
                        add_rel(ctx->code, ARCH_REL_BRANCH, rp, si);
                    } else {
                        /* Integer argument */
                        int ok;
                        int64_t val = operand_imm(arg, &ok);
                        if (ok) {
                            /* Constant: the digits are a string of the
                             * program.  println hands it to puts, which
                             * adds the line break; print hands it to
                             * printf as the format.  Both used to go to
                             * puts, and println with a line break of its
                             * own. */
                            char buf32[32];
                            snprintf(buf32, sizeof(buf32), "%lld", (long long)val);
                            int sid = add_string(ctx, buf32);
                            uint8_t buf[7];
                            int pos = 0;
                            buf[pos++] = REX_W | REX;
                            buf[pos++] = 0x8D;
                            buf[pos++] = _modrm(7, 0, 5);  /* lea rdi, [rip+disp32] */
                            buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0;
                            size_t off = ctx->tb.size;
                            tb_emit(&ctx->tb, buf, pos);
                            str_patch_add(ctx, off + 3, sid);
                            if (!is_println) {
                                /* Set AL=0 for variadic ABI (no vector args) */
                                tb_byte(&ctx->tb, 0x31); tb_byte(&ctx->tb, 0xC0);
                            }
                            int si = add_sym(ctx->code, ARCH_SYM_GLOBAL,
                                             is_println ? "puts" : "printf", 0, 0);
                            size_t rp;
                            emit_call(&ctx->tb, &rp);
                            add_rel(ctx->code, ARCH_REL_BRANCH, rp, si);
                        } else {
                            /* Variable: printf("%lld\n", val) or
                             * printf("%lld", val): the value has 64 bits
                             * (%d printed the low 32) */
                            const char *fmt = is_println ? "%lld\n" : "%lld";
                            /* RSI = value (load FIRST to avoid clobbering RDI) */
                            int val_reg;
                            if (arg->type == IR_OPERAND_IMM) {
                                int ok2;
                                int64_t v = operand_imm(arg, &ok2);
                                if (ok2) {
                                    emit_mov_imm(&ctx->tb, REG_RSI, v);
                                    val_reg = REG_RSI;
                                } else {
                                    val_reg = REG_RAX;
                                }
                            } else {
                                val_reg = operand_reg_scratch(arg, REG_R10);
                                if (val_reg != REG_RSI) {
                                    emit_mov_rr(&ctx->tb, REG_RSI, val_reg);
                                }
                            }
                            /* RDI = format string (load AFTER value to avoid conflict) */
                            int sid_fmt = add_string(ctx, fmt);
                            uint8_t buf[7];
                            int pos = 0;
                            buf[pos++] = REX_W | REX;
                            buf[pos++] = 0x8D;
                            buf[pos++] = _modrm(7, 0, 5);  /* lea rdi, [rip+disp32] */
                            buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0;
                            size_t off1 = ctx->tb.size;
                            tb_emit(&ctx->tb, buf, pos);
                            str_patch_add(ctx, off1 + 3, sid_fmt);
                            /* Align stack to 16 bytes (printf is variadic) */
                            emit_sub_rsp(&ctx->tb, 8);
                            /* Set AL=0 for variadic ABI (no vector args) */
                            tb_byte(&ctx->tb, 0x31); tb_byte(&ctx->tb, 0xC0);
                            int si = add_sym(ctx->code, ARCH_SYM_GLOBAL, "printf", 0, 0);
                            size_t rp;
                            emit_call(&ctx->tb, &rp);
                            add_rel(ctx->code, ARCH_REL_BRANCH, rp, si);
                            emit_add_rsp(&ctx->tb, 8);
                        }
                    }
                }
                emit_caller_restore(ctx);
                return 0;
            }

            /* Regular function call */
            static const x86_64_reg_t x86_arg_regs[6] = {
                REG_RDI, REG_RSI, REG_RDX, REG_RCX, REG_R8, REG_R9
            };

            /* Find or create symbol for callee */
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
            /* Save ALL argument sources to temp slots first, then save
             * caller-saved regs, then load args from temp slots.
             * This avoids register clobbering between arguments.
             * CRITICAL: Must save args 6+ too, because loading register
             * args (0-5) overwrites registers that may hold args 6+. */
            int call_tmp_off[16];  /* support up to 16 args */
            for (int i = 0; i < nargs && i < 16; i++) {
                ir_operand_t *arg = &inst->operands[i];
                if (arg->type == IR_OPERAND_IMM && arg->u.imm.type == IR_IMM_STR) {
                    const char *str = arg->u.imm.u.str ? arg->u.imm.u.str : "";
                    int sid = add_string(ctx, str);
                    uint8_t buf[7];
                    int pos = 0;
                    buf[pos++] = REX_W | REX_R | REX;
                    buf[pos++] = 0x8D;
                    buf[pos++] = _modrm(2, 0, 5);
                    buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0; buf[pos++] = 0;
                    size_t off = ctx->tb.size;
                    tb_emit(&ctx->tb, buf, pos);
                    str_patch_add(ctx, off + 3, sid);
                } else if (arg->type == IR_OPERAND_IMM) {
                    int ok;
                    int64_t val = operand_imm(arg, &ok);
                    if (ok) {
                        emit_mov_imm(&ctx->tb, REG_R10, val);
                    }
                } else {
                    int src_reg = operand_reg_scratch(arg, REG_R10);
                    if (src_reg != REG_R10) {
                        emit_mov_rr(&ctx->tb, REG_R10, src_reg);
                    }
                }
                call_tmp_off[i] = ctx->temp_spill_off + (i + 1) * 8;
                int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
                tb_byte(&ctx->tb, rex);
                tb_byte(&ctx->tb, 0x89);
                tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 5));
                tb_u32(&ctx->tb, (uint32_t)call_tmp_off[i]);
            }
            /* Check if this is a float libc function (sqrtf, expf, etc.) */
            int is_f32_libc = callee && is_libc_float_function(callee);
            /* Save caller-saved registers */
            emit_caller_save(ctx);
            /* Load arguments from temp slots into ABI registers */
            for (int i = 0; i < nargs && i < 6; i++) {
                int target = x86_arg_regs[i];
                int rex = REX_W | (REG_REX(target) ? REX_R : 0) | REX;
                tb_byte(&ctx->tb, rex);
                tb_byte(&ctx->tb, 0x8B);
                tb_byte(&ctx->tb, _modrm(REG_CODE(target), 2, 5));
                tb_u32(&ctx->tb, (uint32_t)call_tmp_off[i]);
            }
            /* Pass stack arguments (args 7+) on stack.
             * In x86-64 System V ABI, args 7+ go at [RSP], [RSP+8], ...
             * We need to allocate space and store them before the call. */
            if (nargs > 6) {
                int n_stack = nargs - 6;
                /* Align stack to 16 bytes (including return address) */
                int stack_adj = n_stack * 8;
                if (stack_adj % 16 != 0) stack_adj += 8;
                emit_sub_rsp(&ctx->tb, stack_adj);
                /* Store each stack argument from temp slots */
                for (int i = 6; i < nargs; i++) {
                    /* Load from temp slot (saved before caller-save) */
                    {
                        int rex2 = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
                        tb_byte(&ctx->tb, rex2);
                    }
                    tb_byte(&ctx->tb, 0x8B);
                    tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 5));
                    tb_u32(&ctx->tb, (uint32_t)call_tmp_off[i]);
                    /* MOV [RSP + (i-6)*8], R10 */
                    int off = (i - 6) * 8;
                    int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
                    tb_byte(&ctx->tb, rex);
                    tb_byte(&ctx->tb, 0x89);
                    if (off >= -128 && off <= 127) {
                        tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 1, 4));
                        tb_byte(&ctx->tb, _sib(4, 4, 0));
                        tb_byte(&ctx->tb, (uint8_t)(int8_t)off);
                    } else {
                        tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 4));
                        tb_byte(&ctx->tb, _sib(4, 4, 0));
                        tb_u32(&ctx->tb, (uint32_t)off);
                    }
                }
            }
            /* For f32 libc functions: move arg from GPR to XMM0, convert f64->f32 */
            if (is_f32_libc && nargs > 0) {
                /* MOVQ XMM0, RDI: move f64 bits from GPR to XMM */
                emit_movq_r2xmm(&ctx->tb, REG_XMM0, REG_RDI);
                /* CVTSD2SS XMM0, XMM0: narrow f64 to f32 */
                emit_cvtsd2ss(&ctx->tb, REG_XMM0, REG_XMM0);
            }
            size_t relpos;
            emit_call(&ctx->tb, &relpos);
            if (symidx >= 0) {
                add_rel(ctx->code, ARCH_REL_BRANCH, relpos, symidx);
            }
            /* Clean up stack arguments (args 7+) */
            if (nargs > 6) {
                int n_stack = nargs - 6;
                int stack_adj = n_stack * 8;
                if (stack_adj % 16 != 0) stack_adj += 8;
                emit_add_rsp(&ctx->tb, stack_adj);
            }
            /* Save return value to RBX (callee-saved, not clobbered by restore)
             * before restoring caller-saved registers. */
            int dst_reg = REG_RAX;
            int dst_spill = -1;
            if (inst->result.n > 0 && inst->result.reg[0].id) {
                int id = ssa_id(inst->result.reg[0].id);
                dst_reg = ssa_to_reg(id);
                if (dst_reg == REG_NONE) {
                    dst_spill = id;
                    dst_reg = REG_R10;
                }
            }
            int need_save_ret = (inst->result.n > 0);
            if (need_save_ret) {
                /* Save return value using dedicated temp spill offset */
                int off = ctx->temp_spill_off;
                int rex = REX_W | (REG_REX(REG_RAX) ? REX_R : 0) | REX;
                tb_byte(&ctx->tb, rex);
                tb_byte(&ctx->tb, 0x89);
                tb_byte(&ctx->tb, _modrm(REG_CODE(REG_RAX), 2, 5));
                tb_u32(&ctx->tb, (uint32_t)off);
            }
            /* For f32 libc functions: convert return value from XMM0 to GPR */
            if (is_f32_libc && need_save_ret) {
                /* CVTSS2SD XMM0, XMM0: widen f32 to f64 */
                emit_cvtss2sd(&ctx->tb, REG_XMM0, REG_XMM0);
                /* MOVQ RAX, XMM0: move f64 bits from XMM to GPR */
                emit_movq_xmm2r(&ctx->tb, REG_RAX, REG_XMM0);
                /* Re-save the corrected return value */
                int off = ctx->temp_spill_off;
                int rex = REX_W | REX;
                tb_byte(&ctx->tb, rex);
                tb_byte(&ctx->tb, 0x89);
                tb_byte(&ctx->tb, _modrm(REG_CODE(REG_RAX), 2, 5));
                tb_u32(&ctx->tb, (uint32_t)off);
            }
            emit_caller_restore(ctx);
            if (need_save_ret) {
                if (dst_spill >= 0) {
                    int off = ctx->temp_spill_off;
                    int rex = REX_W | (REG_REX(dst_reg) ? REX_R : 0) | REX;
                    tb_byte(&ctx->tb, rex);
                    tb_byte(&ctx->tb, 0x8B);
                    tb_byte(&ctx->tb, _modrm(REG_CODE(dst_reg), 2, 5));
                    tb_u32(&ctx->tb, (uint32_t)off);
                    spill_store(&ctx->tb, dst_reg, dst_spill);
                } else {
                    int off = ctx->temp_spill_off;
                    int rex = REX_W | (REG_REX(dst_reg) ? REX_R : 0) | REX;
                    tb_byte(&ctx->tb, rex);
                    tb_byte(&ctx->tb, 0x8B);
                    tb_byte(&ctx->tb, _modrm(REG_CODE(dst_reg), 2, 5));
                    tb_u32(&ctx->tb, (uint32_t)off);
                }
            }
            return 0;
        }

    case IR_OPCODE_ALLOCA: {
        /* Allocate stack space. Default 16 bytes, or use operand size. */
        int size = 16;
        if (inst->noperands > 0 && inst->operands[0].type == IR_OPERAND_IMM) {
            int ok;
            int64_t val = operand_imm(&inst->operands[0], &ok);
            if (ok && val > 0) {
                size = ((val + 15) / 16) * 16;
            }
        }
        emit_sub_rsp(&ctx->tb, size);
        /* mov dst, rsp — result is the allocated pointer */
        emit_mov_rr(&ctx->tb, dst, REG_RSP);
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_LOAD: {
        /* mov reg, [reg] — 0x8B /r */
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
                uint8_t buf[3];
                int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
                buf[0] = rex;
                buf[1] = 0x8D;  /* LEA */
                buf[2] = _modrm(REG_CODE(REG_R10), 0, 5);
                tb_emit(&ctx->tb, buf, 3);
                size_t off = ctx->tb.size;
                tb_u32(&ctx->tb, 0);
                global_patch_add(ctx, off, si);
                base_reg = REG_R10;
            } else {
                base_reg = operand_reg_scratch(&inst->operands[0], REG_R10);
            }
        } else {
            base_reg = operand_reg_scratch(&inst->operands[0], REG_R10);
        }
        /* MOV dst, [base_reg] — 0x8B /r with mod=00 */
        {
            int rex = REX_W;
            if (REG_REX(dst)) rex |= REX_R;
            if (REG_REX(base_reg)) rex |= REX_B;
            tb_byte(&ctx->tb, rex | REX);
            tb_byte(&ctx->tb, 0x8B);
            if (REG_CODE(base_reg) == 4) {
                /* RSP/R12 needs SIB */
                tb_byte(&ctx->tb, _modrm(REG_CODE(dst), 0, 4));
                tb_byte(&ctx->tb, _sib(4, 4, 0));
            } else if (REG_CODE(base_reg) == 5) {
                /* RBP/R13 needs disp8=0 (mod=1) */
                tb_byte(&ctx->tb, _modrm(REG_CODE(dst), 1, 5));
                tb_byte(&ctx->tb, 0);
            } else {
                tb_byte(&ctx->tb, _modrm(REG_CODE(dst), 0, REG_CODE(base_reg)));
            }
        }
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_STORE: {
        /* mov [addr], val — 0x89 /r (reg=val, r/m=addr)
         * operands[0] = address, operands[1] = value
         * Save BOTH operands to temp slots to prevent clobbering. */
        int addr_off = ctx->temp_spill_off + 112;
        int val_off = ctx->temp_spill_off + 120;
        /* Save val using R10 as scratch */
        {
            int ok;
            int64_t val_imm = operand_imm(&inst->operands[1], &ok);
            if (ok) {
                emit_mov_imm(&ctx->tb, REG_R10, val_imm);
            } else {
                int vr = operand_reg_scratch(&inst->operands[1], REG_R10);
                if (vr != REG_R10) {
                    emit_mov_rr(&ctx->tb, REG_R10, vr);
                }
            }
            int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x89);
            tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)val_off);
        }
        /* Save addr using R10 as scratch */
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
                uint8_t buf[3];
                int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
                buf[0] = rex;
                buf[1] = 0x8D;  /* LEA */
                buf[2] = _modrm(REG_CODE(REG_R10), 0, 5);
                tb_emit(&ctx->tb, buf, 3);
                size_t off = ctx->tb.size;
                tb_u32(&ctx->tb, 0);
                global_patch_add(ctx, off, si);
            } else {
                int ar = operand_reg_scratch(&inst->operands[0], REG_R10);
                if (ar != REG_R10) {
                    emit_mov_rr(&ctx->tb, REG_R10, ar);
                }
            }
            int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x89);
            tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)addr_off);
        } else {
            int ar = operand_reg_scratch(&inst->operands[0], REG_R10);
            int rex = REX_W | (REG_REX(ar) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x89);
            tb_byte(&ctx->tb, _modrm(REG_CODE(ar), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)addr_off);
        }
        /* Load val from temp slot into R11 */
        {
            int rex = REX_W | (REG_REX(REG_R11) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x8B);
            tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R11), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)val_off);
        }
        /* Load addr from temp slot into R10 */
        {
            int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x8B);
            tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)addr_off);
        }
        /* MOV [R10], R11 — 0x89 /r with mod=00 */
        {
            int rex = REX_W | (REG_REX(REG_R11) ? REX_R : 0) | (REG_REX(REG_R10) ? REX_B : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x89);
            if (REG_CODE(REG_R10) == 4) {
                tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R11), 0, 4));
                tb_byte(&ctx->tb, _sib(4, 4, 0));
            } else if (REG_CODE(REG_R10) == 5) {
                tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R11), 1, 5));
                tb_byte(&ctx->tb, 0);
            } else {
                tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R11), 0, REG_CODE(REG_R10)));
            }
        }
        return 0;
    }

    case IR_OPCODE_LOAD8: {
        /* LOAD8: dst = *(uint8_t*)(base + idx)
         * MOVZB r32, [base + idx] — 0x0F B6 /r with SIB
         * Load index into R11 first, then base (may use R10 via spill_load) */
        int idx_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        int base_reg = operand_reg_scratch(&inst->operands[0], REG_R10);
        uint8_t buf[4];
        int pos = 0;
        int rex = (REG_REX(dst) ? REX_R : 0) | (REG_REX(base_reg) ? REX_B : 0) | (REG_REX(idx_reg) ? REX_X : 0);
        if (rex) buf[pos++] = rex | REX;
        buf[pos++] = 0x0F;
        buf[pos++] = 0xB6;  /* MOVZB r32, r/m8 */
        buf[pos++] = _modrm(REG_CODE(dst), 0, 4);
        buf[pos++] = _sib(REG_CODE(base_reg), REG_CODE(idx_reg), 0);
        tb_emit(&ctx->tb, buf, pos);
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_STORE8: {
        /* STORE8: *(uint8_t*)(base + idx) = val
         * Save RAX (SSA 0) to temp slot, use R10 for base, RAX for val.
         * R10/R11 are NOT SSA registers, safe to clobber.
         * RAX IS SSA 0, must save/restore. */
        int val_is_imm = (inst->operands[2].type == IR_OPERAND_IMM);
        int idx_is_imm = (inst->operands[1].type == IR_OPERAND_IMM);
        int64_t val_imm = 0, idx_imm = 0;

        if (val_is_imm) {
            int ok; val_imm = operand_imm(&inst->operands[2], &ok);
            if (!ok) val_is_imm = 0;
        }
        if (idx_is_imm) {
            int ok; idx_imm = operand_imm(&inst->operands[1], &ok);
            if (!ok) idx_is_imm = 0;
        }

        int rax_off = ctx->temp_spill_off + 80;

        /* Save RAX to temp slot */
        {
            int rex = REX_W | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x89);
            tb_byte(&ctx->tb, _modrm(0, 2, 5));
            tb_u32(&ctx->tb, (uint32_t)rax_off);
        }

        /* Load base into R10 */
        {
            int br = operand_reg_scratch(&inst->operands[0], REG_R10);
            if (br != REG_R10) {
                emit_mov_rr(&ctx->tb, REG_R10, br);
            }
        }

        /* Handle index */
        if (!idx_is_imm) {
            int ir = operand_reg_scratch(&inst->operands[1], REG_R11);
            if (ir != REG_R11) {
                emit_mov_rr(&ctx->tb, REG_R11, ir);
            }
            int rex = REX_W | (REG_REX(REG_R11) ? REX_R : 0) | (REG_REX(REG_R10) ? REX_B : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x01);
            tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R11), 3, REG_CODE(REG_R10)));
        }

        /* Load value into RAX */
        if (val_is_imm) {
            emit_mov_imm(&ctx->tb, REG_RAX, val_imm);
        } else {
            int vr = operand_reg_scratch(&inst->operands[2], REG_RAX);
            if (vr != REG_RAX) {
                emit_mov_rr(&ctx->tb, REG_RAX, vr);
            }
        }

        /* Store byte: MOV [R10 + disp], AL */
        {
            if (REG_REX(REG_R10)) {
                tb_byte(&ctx->tb, REX_B | REX);
            }
            tb_byte(&ctx->tb, 0x88);
            if (idx_is_imm) {
                if (idx_imm == 0) {
                    tb_byte(&ctx->tb, _modrm(0, 0, REG_CODE(REG_R10)));
                } else if (idx_imm >= -128 && idx_imm <= 127) {
                    tb_byte(&ctx->tb, _modrm(0, 1, REG_CODE(REG_R10)));
                    tb_byte(&ctx->tb, (uint8_t)(int8_t)idx_imm);
                } else {
                    tb_byte(&ctx->tb, _modrm(0, 2, REG_CODE(REG_R10)));
                    int32_t i32 = (int32_t)idx_imm;
                    tb_emit(&ctx->tb, (uint8_t*)&i32, 4);
                }
            } else {
                tb_byte(&ctx->tb, _modrm(0, 0, REG_CODE(REG_R10)));
            }
        }

        /* Restore RAX from temp slot */
        {
            int rex = REX_W | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x8B);
            tb_byte(&ctx->tb, _modrm(0, 2, 5));
            tb_u32(&ctx->tb, (uint32_t)rax_off);
        }

        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_GET_ELEM: {
        /* GET_ELEM: dst = arr[idx]
         * mov dst, [base + idx*8]
         * Encoding: REX.W 8B /r with SIB: base=RSP, index=idx, scale=3 (8) */
        int base_reg = operand_reg_scratch(&inst->operands[0], REG_R10);
        int idx_reg = operand_reg_scratch(&inst->operands[1], REG_R11);
        /* mov dst, [base + idx*8] = REX.W 8B ModRM(mod=0, reg=dst, rm=4(SIB))
         * SIB(scale=3, index=idx, base=base) */
        uint8_t buf[4];
        int pos = 0;
        int rex = REX_W | (REG_REX(dst) ? REX_R : 0);
        if (REG_REX(base_reg)) rex |= REX_B;
        if (REG_REX(idx_reg)) rex |= REX_X;
        buf[pos++] = rex | REX;
        buf[pos++] = 0x8B;  /* MOV r64, r/m64 */
        buf[pos++] = _modrm(REG_CODE(dst), 0, 4);  /* mod=0, rm=4 = SIB follows */
        buf[pos++] = _sib(REG_CODE(base_reg), REG_CODE(idx_reg), 3);
        tb_emit(&ctx->tb, buf, pos);
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_SET_ELEM: {
        /* SET_ELEM: arr[idx] = val
         * mov [base + idx*8], val
         * REX.W 89 /r with SIB */
        int base_reg = operand_reg_scratch(&inst->operands[0], REG_R10);
        int idx_reg = operand_reg_scratch(&inst->operands[1], REG_R11);
        int val_reg = operand_reg_scratch(&inst->operands[2], REG_R11);
        uint8_t buf[4];
        int pos = 0;
        int rex = REX_W | (REG_REX(val_reg) ? REX_R : 0);
        if (REG_REX(base_reg)) rex |= REX_B;
        if (REG_REX(idx_reg)) rex |= REX_X;
        buf[pos++] = rex | REX;
        buf[pos++] = 0x89;  /* MOV r/m64, r64 */
        buf[pos++] = _modrm(REG_CODE(val_reg), 0, 4);  /* mod=0, rm=4 = SIB */
        buf[pos++] = _sib(REG_CODE(base_reg), REG_CODE(idx_reg), 3);
        return tb_emit(&ctx->tb, buf, pos);
    }

    case IR_OPCODE_DIV:
        /* Float DIV: use SSE2 DIVSD */
        if (inst_result_is_float(inst) || is_float_reg(&inst->operands[0]) ||
            (inst->operands[1].type == IR_OPERAND_REG && is_float_reg(&inst->operands[1])) ||
            (inst->operands[1].type == IR_OPERAND_IMM &&
             (inst->operands[1].u.imm.type == IR_IMM_F32 ||
              inst->operands[1].u.imm.type == IR_IMM_F64)) ||
            (inst->operands[0].type == IR_OPERAND_IMM &&
             (inst->operands[0].u.imm.type == IR_IMM_F32 ||
              inst->operands[0].u.imm.type == IR_IMM_F64))) {
            src0 = operand_float_scratch(ctx, &inst->operands[0], REG_R10);
            src1 = operand_float_scratch(ctx, &inst->operands[1], REG_R11);
            emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
            emit_movq_r2xmm(&ctx->tb, REG_XMM1, src1);
            emit_sse2_arith(&ctx->tb, 0x5E, REG_XMM0, REG_XMM1);  /* DIVSD */
            emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        } {
        /* Signed division: idiv rm divides RDX:RAX by rm.
         * Result (quotient) in RAX, remainder in RDX.
         * idiv clobbers both RAX and RDX. cqto also clobbers RDX.
         * CRITICAL: divisor must NOT be in RDX (cqto overwrites RDX).
         * Save both RAX and RDX via push, restore RDX after. */
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        /* If the divisor is in RDX or RAX, move it to R11: cqto overwrites
         * RDX, and RAX receives the dividend just below.  With the divisor
         * in RAX (SSA value %0) this used to compute a / a. */
        if (src1 == REG_RDX || src1 == REG_RAX) {
            emit_mov_rr(&ctx->tb, REG_R11, src1);
            src1 = REG_R11;
        }
        /* Save RDX (clobbered by cqto) and RAX (clobbered by idiv) */
        tb_byte(&ctx->tb, 0x52);  /* push rdx */
        tb_byte(&ctx->tb, 0x50);  /* push rax */
        emit_mov_rr(&ctx->tb, REG_RAX, src0);
        /* cqo: REX.W 0x99 — sign-extend RAX into RDX:RAX */
        {
            uint8_t cqo[] = { REX_W | REX, 0x99 };
            tb_emit(&ctx->tb, cqo, 2);
        }
        /* idiv src1: REX.W 0xF7 /7 */
        {
            uint8_t buf[4];
            int pos = 0;
            int rex = REX_W | (REG_REX(src1) ? REX_B : 0) | REX;
            buf[pos++] = rex;
            buf[pos++] = 0xF7;
            buf[pos++] = _modrm(7, 3, REG_CODE(src1));
            tb_emit(&ctx->tb, buf, pos);
        }
        /* Save quotient to R10 (temp, callee-managed), then restore RAX/RDX,
         * then move result to dst. */
        emit_mov_rr(&ctx->tb, REG_R10, REG_RAX);
        tb_byte(&ctx->tb, 0x58);  /* pop rax */
        tb_byte(&ctx->tb, 0x5A);  /* pop rdx */
        emit_mov_rr(&ctx->tb, dst, REG_R10);
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_UDIV: {
        /* Unsigned division: div rm divides RDX:RAX by rm.
         * idiv clobbers both RAX and RDX. Use push/pop to save RDX.
         * CRITICAL: divisor must NOT be in RDX (xor rdx,rdx clobbers RDX). */
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        /* If divisor ended up in RDX, move it to R11 (xor rdx clobbers RDX) */
        if (src1 == REG_RDX) {
            emit_mov_rr(&ctx->tb, REG_R11, src1);
            src1 = REG_R11;
        }
        if (dst != REG_RDX) {
            tb_byte(&ctx->tb, 0x52);  /* push rdx */
        }
        emit_mov_rr(&ctx->tb, REG_RAX, src0);
        /* xor rdx, rdx */
        emit_rr(&ctx->tb, 0x31, REG_RDX, REG_RDX, 1);
        /* div src1: REX.W 0xF7 /6 */
        {
            uint8_t buf[4];
            int pos = 0;
            int rex = REX_W | (REG_REX(src1) ? REX_B : 0) | REX;
            buf[pos++] = rex;
            buf[pos++] = 0xF7;
            buf[pos++] = _modrm(6, 3, REG_CODE(src1));
            tb_emit(&ctx->tb, buf, pos);
        }
        if (dst != REG_RAX) emit_mov_rr(&ctx->tb, dst, REG_RAX);
        if (dst != REG_RDX) {
            tb_byte(&ctx->tb, 0x5A);  /* pop rdx */
        }
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_MOD: {
        /* Signed modulo: same as DIV but result is in RDX (remainder).
         * idiv clobbers both RAX (quotient) and RDX (remainder).
         * cqto also clobbers RDX before idiv runs.
         * CRITICAL: divisor must NOT be in RDX (cqto overwrites RDX).
         * Save both RAX and RDX via push, restore RAX after. */
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        /* If the divisor is in RDX or RAX, move it to R11: cqto overwrites
         * RDX, and RAX receives the dividend just below.  With the divisor
         * in RAX (SSA value %0) this used to compute a / a. */
        if (src1 == REG_RDX || src1 == REG_RAX) {
            emit_mov_rr(&ctx->tb, REG_R11, src1);
            src1 = REG_R11;
        }
        /* Save RDX (clobbered by cqto) and RAX (clobbered by idiv) */
        tb_byte(&ctx->tb, 0x52);  /* push rdx */
        tb_byte(&ctx->tb, 0x50);  /* push rax */
        emit_mov_rr(&ctx->tb, REG_RAX, src0);
        /* cqo */
        {
            uint8_t cqo[] = { REX_W | REX, 0x99 };
            tb_emit(&ctx->tb, cqo, 2);
        }
        /* idiv src1 */
        {
            uint8_t buf[4];
            int pos = 0;
            int rex = REX_W | (REG_REX(src1) ? REX_B : 0) | REX;
            buf[pos++] = rex;
            buf[pos++] = 0xF7;
            buf[pos++] = _modrm(7, 3, REG_CODE(src1));
            tb_emit(&ctx->tb, buf, pos);
        }
        /* Save remainder to R10 (temp), then restore RAX/RDX,
         * then move result to dst. */
        emit_mov_rr(&ctx->tb, REG_R10, REG_RDX);
        tb_byte(&ctx->tb, 0x58);  /* pop rax */
        tb_byte(&ctx->tb, 0x5A);  /* pop rdx */
        emit_mov_rr(&ctx->tb, dst, REG_R10);
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_GET_FIELD: {
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        int field_idx = 0;
        if (inst->noperands > 1 && inst->operands[1].type == IR_OPERAND_IMM) {
            int ok;
            field_idx = (int)operand_imm(&inst->operands[1], &ok);
            if (!ok) field_idx = 0;
        }
        int field_reg = src0 + field_idx;
        if (dst != field_reg) {
            emit_mov_rr(&ctx->tb, dst, field_reg);
        }
        return 0;
    }

    case IR_OPCODE_SET_FIELD: {
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        int field_idx = 0;
        if (inst->noperands > 1 && inst->operands[1].type == IR_OPERAND_IMM) {
            int ok;
            field_idx = (int)operand_imm(&inst->operands[1], &ok);
            if (!ok) field_idx = 0;
        }
        int field_reg = src0 + field_idx;
        int val_reg = REG_RAX;
        if (inst->noperands > 2) {
            val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[2], REG_R11);
        }
        if (field_reg != val_reg) {
            emit_mov_rr(&ctx->tb, field_reg, val_reg);
        }
        return 0;
    }

    case IR_OPCODE_MAKE_STRUCT: {
        if (inst->noperands > 0) {
            src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
            if (dst != src0) {
                emit_mov_rr(&ctx->tb, dst, src0);
            }
        }
        return 0;
    }

    case IR_OPCODE_MAKE_ENUM: {
        if (inst->noperands > 0) {
            if (inst->operands[0].type == IR_OPERAND_IMM) {
                int ok;
                int64_t val = operand_imm(&inst->operands[0], &ok);
                emit_mov_imm(&ctx->tb, dst, val);
            } else {
                src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
                if (dst != src0) {
                    emit_mov_rr(&ctx->tb, dst, src0);
                }
            }
            /* Store data values in consecutive registers */
            for (int i = 1; i < inst->noperands - 1; i++) {
                int data_dst = dst + i;
                if (inst->operands[i].type == IR_OPERAND_IMM) {
                    int ok;
                    int64_t val = operand_imm(&inst->operands[i], &ok);
                    emit_mov_imm(&ctx->tb, data_dst, val);
                } else {
                    int src = operand_reg_or_imm_scratch(ctx, &inst->operands[i], REG_R11);
                    if (data_dst != src) {
                        emit_mov_rr(&ctx->tb, data_dst, src);
                    }
                }
            }
        }
        return 0;
    }

    case IR_OPCODE_CHECK_VARIANT: {
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        src1 = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        emit_cmp_rr(&ctx->tb, src0, src1);
        return emit_setcc_movzx(&ctx->tb, 0x84, dst);  /* setz */
    }

    case IR_OPCODE_EXTRACT_VARIANT: {
        src0 = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        int field_idx = 0;
        if (inst->noperands > 1 && inst->operands[1].type == IR_OPERAND_IMM) {
            int ok;
            field_idx = (int)operand_imm(&inst->operands[1], &ok);
            if (!ok) field_idx = 0;
        }
        int data_reg = src0 + 1 + field_idx;
        if (dst != data_reg) {
            emit_mov_rr(&ctx->tb, dst, data_reg);
        }
        return 0;
    }

    /* Unhandled opcodes -- emit NOP for now */
    case IR_OPCODE_PREFETCH: {
        /* PREFETCHT0 [Rn]
         * Encoding: 0F 18 /0 (ModRM with reg=0, R/M=Rn)
         * PREFETCHT0 = prefetch into all cache levels
         */
        if (inst->noperands >= 1 && inst->operands[0].type == IR_OPERAND_REG) {
            int src = ssa_to_reg(ssa_id(inst->operands[0].u.reg.id));
            if (src >= 0 && src < 16) {
                /* 0F 18 /0 = PREFETCHT0 m8 */
                tb_byte(&ctx->tb, 0x0F);
                tb_byte(&ctx->tb, 0x18);
                /* ModRM: mod=00, reg=000 (prefetcht0), r/m=src */
                tb_byte(&ctx->tb, (src & 7) | 0x00);
                if (src >= 8) {
                    /* REX prefix needed */
                    /* This is simplified; may need REX.B */
                }
            }
        }
        break;
    }
    case IR_OPCODE_SYSCALL:
        {
            /* __syscall(n, a0, a1, a2, a3, a4, a5)
             * On x86-64 Linux: rax=n, rdi/rsi/rdx/r10/r8/r9=args, syscall
             * Save ALL args to temp slots FIRST to prevent aliasing. */
            int nargs = inst->noperands;
            int arg_regs[6] = {REG_RDI, REG_RSI, REG_RDX, REG_R10, REG_R8, REG_R9};
            int sys_tmp_off[16];

            /* Step 1: Save all argument sources to temp slots */
            for (int i = 0; i < nargs && i < 16; i++) {
                sys_tmp_off[i] = ctx->temp_spill_off + (i + 1) * 8;
                int ok;
                int64_t val = operand_imm(&inst->operands[i], &ok);
                if (ok) {
                    emit_mov_imm(&ctx->tb, REG_R10, val);
                } else {
                    int src = operand_reg_scratch(&inst->operands[i], REG_R10);
                    if (src != REG_R10) {
                        emit_mov_rr(&ctx->tb, REG_R10, src);
                    }
                }
                int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
                tb_byte(&ctx->tb, rex);
                tb_byte(&ctx->tb, 0x89);
                tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 5));
                tb_u32(&ctx->tb, (uint32_t)sys_tmp_off[i]);
            }

            /* Step 2: Save caller-saved registers */
            emit_caller_save(ctx);

            /* Step 3: Load syscall number into RAX from temp slot */
            if (nargs > 0) {
                int rex = REX_W | REX;
                tb_byte(&ctx->tb, rex);
                tb_byte(&ctx->tb, 0x8B);
                tb_byte(&ctx->tb, _modrm(0, 2, 5));
                tb_u32(&ctx->tb, (uint32_t)sys_tmp_off[0]);
            }

            /* Step 4: Load args from temp slots into ABI registers */
            for (int i = 1; i < nargs && i <= 6; i++) {
                int target = arg_regs[i - 1];
                int rex = REX_W | (REG_REX(target) ? REX_R : 0) | REX;
                tb_byte(&ctx->tb, rex);
                tb_byte(&ctx->tb, 0x8B);
                tb_byte(&ctx->tb, _modrm(REG_CODE(target), 2, 5));
                tb_u32(&ctx->tb, (uint32_t)sys_tmp_off[i]);
            }

            /* Step 5: Pass stack arguments (args 7+) */
            if (nargs > 7) {
                int n_stack = nargs - 7;
                int stack_adj = n_stack * 8;
                if (stack_adj % 16 != 0) stack_adj += 8;
                emit_sub_rsp(&ctx->tb, stack_adj);
                for (int i = 7; i < nargs; i++) {
                    int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
                    tb_byte(&ctx->tb, rex);
                    tb_byte(&ctx->tb, 0x8B);
                    tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 5));
                    tb_u32(&ctx->tb, (uint32_t)sys_tmp_off[i]);
                    int off = (i - 7) * 8;
                    rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
                    tb_byte(&ctx->tb, rex);
                    tb_byte(&ctx->tb, 0x89);
                    if (off >= -128 && off <= 127) {
                        tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 1, 4));
                        tb_byte(&ctx->tb, _sib(4, 4, 0));
                        tb_byte(&ctx->tb, (uint8_t)(int8_t)off);
                    } else {
                        tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 4));
                        tb_byte(&ctx->tb, _sib(4, 4, 0));
                        tb_u32(&ctx->tb, (uint32_t)off);
                    }
                }
            }

            /* Step 6: Execute syscall */
            tb_byte(&ctx->tb, 0x0F);
            tb_byte(&ctx->tb, 0x05);

            /* Step 7: Clean up stack args */
            if (nargs > 7) {
                int n_stack = nargs - 7;
                int stack_adj = n_stack * 8;
                if (stack_adj % 16 != 0) stack_adj += 8;
                emit_add_rsp(&ctx->tb, stack_adj);
            }

            /* Step 8: Save return value before restoring caller-saved regs */
            int sys_dst = REG_RAX;
            int sys_spill = -1;
            if (inst->result.n > 0 && inst->result.reg[0].id) {
                int id = ssa_id(inst->result.reg[0].id);
                sys_dst = ssa_to_reg(id);
                if (sys_dst == REG_NONE) {
                    sys_spill = id;
                    sys_dst = REG_R10;
                }
            }
            int sys_need_save = (inst->result.n > 0);
            if (sys_need_save) {
                int off = ctx->temp_spill_off;
                int rex = REX_W | REX;
                tb_byte(&ctx->tb, rex);
                tb_byte(&ctx->tb, 0x89);
                tb_byte(&ctx->tb, _modrm(0, 2, 5));
                tb_u32(&ctx->tb, (uint32_t)off);
            }

            /* Step 9: Restore caller-saved registers */
            emit_caller_restore(ctx);

            if (sys_need_save) {
                if (sys_spill >= 0) {
                    int off = ctx->temp_spill_off;
                    int rex = REX_W | (REG_REX(sys_dst) ? REX_R : 0) | REX;
                    tb_byte(&ctx->tb, rex);
                    tb_byte(&ctx->tb, 0x8B);
                    tb_byte(&ctx->tb, _modrm(REG_CODE(sys_dst), 2, 5));
                    tb_u32(&ctx->tb, (uint32_t)off);
                    spill_store(&ctx->tb, sys_dst, sys_spill);
                } else {
                    int off = ctx->temp_spill_off;
                    int rex = REX_W | (REG_REX(sys_dst) ? REX_R : 0) | REX;
                    tb_byte(&ctx->tb, rex);
                    tb_byte(&ctx->tb, 0x8B);
                    tb_byte(&ctx->tb, _modrm(REG_CODE(sys_dst), 2, 5));
                    tb_u32(&ctx->tb, (uint32_t)off);
                }
            }

            if (rspill) spill_store(&ctx->tb, dst, rspill);
            return 0;
        }

    case IR_OPCODE_LOAD32: {
        /* Load 4-byte f32 from memory, widen to f64 in integer register.
         * Use R11 for address to avoid clobbering R10 (spilled result dst).
         * MOVSS XMM0, [base]  — load 32-bit float
         * CVTSS2SD XMM0, XMM0 — widen to double
         * MOVQ dst, XMM0      — move to integer register */
        int base_reg = operand_reg_scratch(&inst->operands[0], REG_R11);
        emit_movss_load(&ctx->tb, REG_XMM0, base_reg);
        emit_cvtss2sd(&ctx->tb, REG_XMM0, REG_XMM0);
        emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_STORE32: {
        /* Store f64 (in int reg) as f32 to memory.
         * Save BOTH addr and val to temp slots, then load them safely.
         * This avoids ALL register clobbering between operand loads. */
        int addr_off = ctx->temp_spill_off + 112;
        int val_off = ctx->temp_spill_off + 120;
        /* Save addr using R10 as scratch */
        {
            int ar = operand_reg_scratch(&inst->operands[0], REG_R10);
            int rex = REX_W | (REG_REX(ar) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x89);
            tb_byte(&ctx->tb, _modrm(REG_CODE(ar), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)addr_off);
        }
        /* Save val using R10 as scratch */
        {
            int ok;
            int64_t val_imm = operand_imm(&inst->operands[1], &ok);
            if (ok) {
                emit_mov_imm(&ctx->tb, REG_R10, val_imm);
            } else {
                int vr = operand_reg_scratch(&inst->operands[1], REG_R10);
                if (vr != REG_R10) {
                    emit_mov_rr(&ctx->tb, REG_R10, vr);
                }
            }
            int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x89);
            tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)val_off);
        }
        /* Load val from temp slot into R10 (NOT RAX - RAX is SSA 0!) */
        {
            int rex = REX_W | (REG_REX(REG_R10) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x8B);
            tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R10), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)val_off);
        }
        /* MOVQ XMM0, R10 */
        emit_movq_r2xmm(&ctx->tb, REG_XMM0, REG_R10);
        /* CVTSD2SS XMM0, XMM0 */
        emit_cvtsd2ss(&ctx->tb, REG_XMM0, REG_XMM0);
        /* Load addr from temp slot into R11 */
        {
            int rex = REX_W | (REG_REX(REG_R11) ? REX_R : 0) | REX;
            tb_byte(&ctx->tb, rex);
            tb_byte(&ctx->tb, 0x8B);
            tb_byte(&ctx->tb, _modrm(REG_CODE(REG_R11), 2, 5));
            tb_u32(&ctx->tb, (uint32_t)addr_off);
        }
        /* MOVSS [R11], XMM0 */
        emit_movss_store(&ctx->tb, REG_XMM0, REG_R11);
        return 0;
    }

    case IR_OPCODE_TRUNC_F32: {
        /* f64 -> f32 -> f64 round-trip (simulate f32 precision).
         * MOVQ XMM0, val; CVTSD2SS XMM0, XMM0; CVTSS2SD XMM0, XMM0; MOVQ dst, XMM0 */
        int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        emit_movq_r2xmm(&ctx->tb, REG_XMM0, val_reg);
        emit_cvtsd2ss(&ctx->tb, REG_XMM0, REG_XMM0);
        emit_cvtss2sd(&ctx->tb, REG_XMM0, REG_XMM0);
        emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_TRUNC_BF16: {
        /* Truncate f64 to bf16: convert to f32, zero lower 16 bits.
         * MOVQ XMM0, val
         * CVTSD2SS XMM0, XMM0  (f64 -> f32)
         * MOVD EAX, XMM0       (move f32 bits to EAX, 32-bit)
         * SHR EAX, 16          (shift right 16)
         * SHL EAX, 16          (shift left 16, zeroing lower 16)
         * MOVQ XMM0, RAX       (back to XMM, but as f32 pattern)
         * CVTSS2SD XMM0, XMM0  (widen f32->f64)
         * MOVQ dst, XMM0 */
        int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[0], REG_R10);
        emit_movq_r2xmm(&ctx->tb, REG_XMM0, val_reg);
        emit_cvtsd2ss(&ctx->tb, REG_XMM0, REG_XMM0);
        /* MOVD R11D, XMM0: 0x66 REX.R 0x0F 0x7E /r (mod=3, reg=XMM0, rm=R11D) */
        tb_byte(&ctx->tb, 0x66);
        tb_byte(&ctx->tb, REX_B | REX);  /* R11 = rm field, needs REX.B */
        tb_byte(&ctx->tb, 0x0F);
        tb_byte(&ctx->tb, 0x7E);
        tb_byte(&ctx->tb, _modrm(0, 3, 3));  /* XMM0 = reg 0, R11D = rm 3 */
        /* SHR R11D, 16: REX.B 0xC1 0xEB 0x10 */
        tb_byte(&ctx->tb, REX_B | REX);
        tb_byte(&ctx->tb, 0xC1);
        tb_byte(&ctx->tb, 0xEB);  /* R11D = rm 3 */
        tb_byte(&ctx->tb, 0x10);
        /* SHL R11D, 16: REX.B 0xC1 0xE3 0x10 */
        tb_byte(&ctx->tb, REX_B | REX);
        tb_byte(&ctx->tb, 0xC1);
        tb_byte(&ctx->tb, 0xE3);  /* R11D = rm 3 */
        tb_byte(&ctx->tb, 0x10);
        /* MOVQ XMM0, R11 (zero-extended from R11D) */
        emit_movq_r2xmm(&ctx->tb, REG_XMM0, REG_R11);
        /* CVTSS2SD XMM0, XMM0 */
        emit_cvtss2sd(&ctx->tb, REG_XMM0, REG_XMM0);
        /* MOVQ dst, XMM0 */
        emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_LOAD16: {
        /* Load 2-byte bf16 from memory, convert to f64.
         * Use R11D as scratch to avoid clobbering RAX (which may hold live SSA).
         * MOVZX R11D, WORD [base]  — load 16 bits zero-extended
         * SHL R11D, 16             — shift to f32 position
         * MOVQ XMM0, R11           — move to XMM (zero-extended)
         * CVTSS2SD XMM0, XMM0      — widen f32->f64
         * MOVQ dst, XMM0 */
        int base_reg = operand_reg_scratch(&inst->operands[0], REG_R10);
        /* MOVZX R11D, WORD [base]: REX.BR 0x0F 0xB7 /r */
        int rex = REX_R;  /* R11 = reg field 3, needs REX.R */
        if (REG_REX(base_reg)) rex |= REX_B;
        tb_byte(&ctx->tb, rex | REX);
        tb_byte(&ctx->tb, 0x0F);
        tb_byte(&ctx->tb, 0xB7);
        if (REG_CODE(base_reg) == 4) {
            tb_byte(&ctx->tb, _modrm(3, 0, 4));  /* R11D = reg 3 */
            tb_byte(&ctx->tb, _sib(4, 4, 0));
        } else if (REG_CODE(base_reg) == 5) {
            tb_byte(&ctx->tb, _modrm(3, 1, 5));
            tb_byte(&ctx->tb, 0);
        } else {
            tb_byte(&ctx->tb, _modrm(3, 0, REG_CODE(base_reg)));
        }
        /* SHL R11D, 16: REX.B 0xC1 0xE3 0x10 */
        tb_byte(&ctx->tb, REX_B | REX);
        tb_byte(&ctx->tb, 0xC1);
        tb_byte(&ctx->tb, 0xE3);  /* R11D = rm 3 */
        tb_byte(&ctx->tb, 0x10);
        /* MOVQ XMM0, R11 */
        emit_movq_r2xmm(&ctx->tb, REG_XMM0, REG_R11);
        /* CVTSS2SD XMM0, XMM0 */
        emit_cvtss2sd(&ctx->tb, REG_XMM0, REG_XMM0);
        /* MOVQ dst, XMM0 */
        emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
        /* A result that lives on the stack has to be stored there: this
         * was the one instruction that left it in the scratch register,
         * so in a function with many values the bf16 was lost. */
        if (rspill) spill_store(&ctx->tb, dst, rspill);
        return 0;
    }

    case IR_OPCODE_STORE_BF16: {
        /* Truncate f64 to bf16 and store its 2 bytes at the address: a
         * bf16 is the upper 16 bits of the f32, and an array of them has
         * a step of 2 bytes (a weight file, __mem_load_bf16).  This used
         * to store a 4-byte word with the bf16 in its upper half.
         * Load addr first, then value.
         * MOVQ XMM0, val; CVTSD2SS XMM0, XMM0; MOVD R11D, XMM0;
         * SHR R11D, 16;
         * MOV [addr], R11W
         * The scratch register is R11.  It used to be EAX, which is the
         * register of the first value of a function (SSA %0): that value
         * was lost, and when it was the address itself the store went to
         * the address made of the bf16 bits. */
        int addr_reg = operand_reg_scratch(&inst->operands[0], REG_R10);
        int val_reg = operand_reg_or_imm_scratch(ctx, &inst->operands[1], REG_R11);
        emit_movq_r2xmm(&ctx->tb, REG_XMM0, val_reg);
        emit_cvtsd2ss(&ctx->tb, REG_XMM0, REG_XMM0);
        /* MOVD R11D, XMM0: 66 REX.B 0F 7E /r */
        tb_byte(&ctx->tb, 0x66);
        tb_byte(&ctx->tb, REX_B | REX);
        tb_byte(&ctx->tb, 0x0F);
        tb_byte(&ctx->tb, 0x7E);
        tb_byte(&ctx->tb, _modrm(0, 3, 3));
        /* SHR R11D, 16 */
        tb_byte(&ctx->tb, REX_B | REX);
        tb_byte(&ctx->tb, 0xC1);
        tb_byte(&ctx->tb, 0xEB);
        tb_byte(&ctx->tb, 0x10);
        /* MOV [addr], R11W: 66 REX.R 0x89 /r with mod=00 */
        {
            int rex2 = REX_R;
            if (REG_REX(addr_reg)) rex2 |= REX_B;
            tb_byte(&ctx->tb, 0x66);
            tb_byte(&ctx->tb, rex2 | REX);
            tb_byte(&ctx->tb, 0x89);
            if (REG_CODE(addr_reg) == 4) {
                tb_byte(&ctx->tb, _modrm(3, 0, 4));
                tb_byte(&ctx->tb, _sib(4, 4, 0));
            } else if (REG_CODE(addr_reg) == 5) {
                tb_byte(&ctx->tb, _modrm(3, 1, 5));
                tb_byte(&ctx->tb, 0);
            } else {
                tb_byte(&ctx->tb, _modrm(3, 0, REG_CODE(addr_reg)));
            }
        }
        return 0;
    }

    case IR_OPCODE_PHI:
    case IR_OPCODE_SWITCH:
    case IR_OPCODE_MEMCPY:
    case IR_OPCODE_UREM:
    case IR_OPCODE_CAST:
        /* Type cast between integer and float types.
         * f64 -> i64: CVTTSD2SI (convert with truncation)
         * i64 -> f64: CVTSI2SD (convert signed int to double)
         * Same-type cast: just MOV */
        if (inst->noperands > 0) {
            ir_operand_t *src_op = &inst->operands[0];
            int dst_is_float = inst_result_is_float(inst);
            int src_is_float = (src_op->type == IR_OPERAND_REG &&
                                (src_op->u.reg.type == IR_REG_F32 ||
                                 src_op->u.reg.type == IR_REG_F64));
            if (src_op->type == IR_OPERAND_IMM) {
                int ok;
                int64_t val = operand_imm(src_op, &ok);
                if (ok) {
                    if (dst_is_float) {
                        /* int immediate -> f64: convert via XMM */
                        emit_mov_imm(&ctx->tb, REG_R10, val);
                        emit_cvtsi2sd(&ctx->tb, REG_XMM0, REG_R10);
                        emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
                    } else {
                        emit_mov_imm(&ctx->tb, dst, val);
                    }
                    if (rspill) spill_store(&ctx->tb, dst, rspill);
                    return 0;
                }
            }
            if (dst_is_float && !src_is_float) {
                /* i64 -> f64: CVTSI2SD then MOVQ XMM->r64 */
                src0 = operand_reg_scratch(src_op, REG_R10);
                emit_cvtsi2sd(&ctx->tb, REG_XMM0, src0);
                emit_movq_xmm2r(&ctx->tb, dst, REG_XMM0);
                if (rspill) spill_store(&ctx->tb, dst, rspill);
                return 0;
            }
            if (!dst_is_float && src_is_float) {
                /* f64 -> i64: MOVQ r64->XMM then CVTTSD2SI */
                src0 = operand_reg_scratch(src_op, REG_R10);
                emit_movq_r2xmm(&ctx->tb, REG_XMM0, src0);
                emit_cvttsd2si(&ctx->tb, dst, REG_XMM0);
                if (rspill) spill_store(&ctx->tb, dst, rspill);
                return 0;
            }
            /* Same type: just MOV */
            src0 = operand_reg_scratch(src_op, REG_R10);
            if (dst != REG_NONE) {
                emit_mov_rr(&ctx->tb, dst, src0);
                if (rspill) spill_store(&ctx->tb, dst, rspill);
            }
            return 0;
        }
        return tb_byte(&ctx->tb, 0x90);  /* NOP fallback */
    case IR_OPCODE_RECV:
    case IR_OPCODE_SEND:
    case IR_OPCODE_YIELD:
    case IR_OPCODE_AWAIT:
    case IR_OPCODE_SUSPEND:
        return tb_byte(&ctx->tb, 0x90);  /* NOP */

    default:
        return tb_byte(&ctx->tb, 0x90);  /* NOP */
    }
}

/*
 * x86_64_assemble -- assemble from DFIR to x86-64 machine code
 */
int
x86_64_assemble(ir_object_t *obj, arch_code_t *code)
{
    asm_ctx_t ctx;
    ir_func_t *func;

    if (!obj || !code) return -1;

    memset(&ctx, 0, sizeof(ctx));
    ctx.code = code;
    ctx.ir_obj = obj;
    if (tb_init(&ctx.tb) < 0) return -1;

    /* Walk all functions */
    func = obj->funcs;
    while (func) {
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
        int symidx = add_sym(code, ARCH_SYM_FUNC, func->name, func_start, 0);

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

        /* Store max_ssa for RET epilogue */
        ctx.max_ssa = max_ssa;

        /* Emit prologue */
        emit_prologue(&ctx, func->nargs, max_ssa);

        for (size_t bi = 0; bi < func->nblocks; bi++) {
            ir_block_t *blk = &func->blocks[bi];

            /* Record block label -> text offset */
            if (blk->label && blk->label->name) {
                label_map_add(&ctx.labels, blk->label->name, ctx.tb.size);
            }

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

        /* Emit epilogue (in case function doesn't end with RET) */
        emit_epilogue(&ctx, max_ssa);

        code->sym.syms[symidx].size = ctx.tb.size - func_start;
        resolve_patches(&ctx);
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
        func = func->next;
    }

    /* Append string data to text section */
    for (int i = 0; i < ctx.code->strings.n; i++) {
        ctx.code->strings.items[i].offset = ctx.tb.size;
        size_t slen = strlen(ctx.code->strings.items[i].str) + 1;
        tb_emit(&ctx.tb, (uint8_t*)ctx.code->strings.items[i].str, slen);
    }

    /* Patch LEA instructions with string offsets (RIP-relative) */
    for (int i = 0; i < ctx.str_patches.count; i++) {
        size_t lea_off = ctx.str_patches.lea_off[i];
        int sid = ctx.str_patches.str_idx[i];
        size_t str_off = ctx.code->strings.items[sid].offset;
        /* RIP-relative: disp32 = target - (lea_off + 4) */
        int32_t disp = (int32_t)(str_off - (lea_off + 4));
        memcpy(ctx.tb.buf + lea_off, &disp, 4);
    }

    /* Emit global variable data into data section */
    for (size_t i = 0; i < obj->nglobals; i++) {
        size_t gpos = code->data.size;
        int64_t val = obj->globals[i].init_val;
        uint8_t *p = (uint8_t*)&val;
        for (int b = 0; b < 8; b++) {
            code->data.s = realloc(code->data.s, code->data.size + 1);
            code->data.s[code->data.size] = p[b];
            code->data.size++;
        }
        for (int s = 0; s < code->sym.n; s++) {
            if (code->sym.syms[s].label &&
                strcmp(code->sym.syms[s].label, obj->globals[i].name) == 0) {
                code->sym.syms[s].pos = gpos;
                code->sym.syms[s].size = 8;
                break;
            }
        }
    }

    /* Add relocations for global LEA instructions */
    for (int i = 0; i < ctx.global_patches.count; i++) {
        size_t lea_off = ctx.global_patches.lea_off[i];
        int si = ctx.global_patches.sym_idx[i];
        add_rel(code, ARCH_REL_PC32, lea_off, si);
    }

    /* Global LEA instructions are resolved by the linker via ARCH_REL_PC32
     * relocations. Do NOT patch them at assembly time - the text and data
     * sections are at different offsets and the linker knows the final layout. */

    code->text.s = ctx.tb.buf;
    code->text.size = ctx.tb.size;
    code->cpu = ARCH_CPU_X86_64;

    (void)x86_64_initialize;
    (void)x86_64_load_instr;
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
