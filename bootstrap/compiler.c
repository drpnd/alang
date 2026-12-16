/*_
 * Copyright (c) 2019-2026 Hirochika Asai <asai@jar.jp>
 * All rights reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 * SOFTWARE.
 */

/*
 * compiler.c — DFIR (Data Flow IR) compiler for the alang language
 *
 * This file is the core of the bootstrap compiler.  It converts an Abstract
 * Syntax Tree (AST, defined in syntax.h) into Data Flow IR (DFIR, defined in
 * ir.h).  The DFIR is then lowered to architecture-specific machine code by
 * the backend.  The overall pipeline is:
 *
 *     AST  →  DFIR  →  optimized DFIR  →  machine code
 *
 * This compiler serves as the bootstrap for the self-hosting compiler written
 * in alang itself (see selfhost/parser.al).  Once the self-hosting compiler
 * reaches feature parity, it will replace this C implementation.
 *
 * Key data structures:
 *   ir_object_t   — top-level container holding all functions, coroutines,
 *                   globals, and graphs produced from a single compilation unit.
 *   ir_func_t     — a function or coroutine in DFIR; contains a list of basic
 *                   blocks (ir_block_t).
 *   ir_block_t    — a basic block: a labelled sequence of SSA instructions
 *                   (ir_instr_t) with a single entry and single exit.
 *   ir_instr_t    — a single SSA-form instruction with an opcode, optional
 *                   result register, and operands.
 *
 * Internal builder types (private to this file):
 *   dfir_compiler_t — compiler state: IR object, current function builder,
 *                     scope chain, struct/enum type tables, loop context stack.
 *   fnb_t           — function builder: accumulates basic blocks and tracks
 *                     SSA counter, coroutine state machine, and dispatch labels.
 *   bb_t            — block builder: accumulates instructions for one block.
 *   scope_t / cvar_t — lexical scope chain with variable → SSA-id bindings.
 *
 * The compiler uses a register-based SSA model: each variable instance is
 * assigned a unique numeric SSA id.  Registers are named "%<ssa_id>".
 * Struct values occupy consecutive SSA registers (one per field).
 *
 * Entry point: compile_to_dfir().
 */

/*
 * Note on optimization: this file performs only AST→DFIR lowering.
 * DFIR optimization passes (copy propagation, dead-code elimination, etc.)
 * are implemented in a separate file and operate on the ir_object_t
 * returned by compile_to_dfir().
 */

#include "syntax.h"
#include "ir.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/*======================================================================
 * Compiler context
 *======================================================================*/

/*
 * Variable binding in a scope.
 */
typedef struct _cvar {
    char *name;             /* variable name */
    ir_reg_type_t type;     /* IR register type */
    int ssa_id;             /* SSA value id (unique per variable instance) */
    char *type_name;        /* source type name (e.g., "Point") for struct lookup */
    int is_bool;            /* 1 when the ! operator treats it as a bool */
    struct _cvar *next;     /* next variable in scope chain */
} cvar_t;

/*
 * Scope (environment).
 */
typedef struct _scope {
    cvar_t *vars;           /* variable list (stack) */
    struct _scope *parent;  /* parent scope */
} scope_t;

/*
 * Block builder — accumulates instructions for the current basic block.
 */
typedef struct _bb {
    char label[64];         /* block label (e.g., "$entry", "S0_start") */
    ir_instr_ent_t *head;   /* first instruction */
    ir_instr_ent_t *tail;   /* last instruction */
    size_t count;           /* number of instructions */
    struct _bb *next;       /* next block in function */
} bb_t;

/*
 * Function builder — accumulates blocks for a function or coroutine.
 */
typedef struct _fnb {
    char name[256];         /* function name */
    ir_func_type_t kind;    /* IR_FUNC_FUNC or IR_FUNC_COROUTINE */
    bb_t *blocks;           /* list of blocks */
    bb_t *cur;              /* current block being built */
    int ssa_counter;        /* SSA value counter */
    int state_counter;      /* coroutine state counter */
    int nargs;              /* number of arguments */
    int is_coro;            /* 1 if compiling a coroutine */
    int state_var_ssa;      /* SSA id of the state variable (for coroutines) */
    /* List of state labels for the dispatch switch */
    char dispatch_labels[64][64];  /* state label names */
    int nstates;            /* number of states */
    int ret_ssa_id;         /* SSA id of return variable (for bare return) */
    int has_ret;            /* 1 if return variable exists */
} fnb_t;

/*
 * Loop context for break/continue.
 */
#define MAX_LOOP_DEPTH 64
typedef struct {
    char continue_label[64];   /* label to jump to for continue */
    char break_label[64];      /* label to jump to for break */
} loop_ctx_t;

#define MAX_STRUCTS 64
#define MAX_FIELDS 32
#define MAX_ENUMS 64
#define MAX_VARIANTS 32

/* Struct field descriptor */
typedef struct {
    char name[64];          /* field name */
    int offset;             /* byte offset within struct */
    ir_reg_type_t type;     /* field IR type */
} field_desc_t;

/* Struct type descriptor */
typedef struct {
    char name[64];          /* struct name */
    field_desc_t fields[MAX_FIELDS];  /* field list */
    int nfields;            /* number of fields */
    int size;               /* total struct size in bytes */
} struct_desc_t;

/* Enum variant descriptor */
typedef struct {
    char name[64];          /* variant name */
    int index;              /* variant index (discriminant) */
    int ntypes;             /* number of associated data types (0 for unit) */
    ir_reg_type_t types[MAX_FIELDS];  /* associated data IR types */
} variant_desc_t;

/* Enum type descriptor */
typedef struct {
    char name[64];          /* enum name */
    variant_desc_t variants[MAX_VARIANTS];  /* variant list */
    int nvariants;          /* number of variants */
} enum_desc_t;

/*
 * Compiler state.
 */
typedef struct {
    ir_object_t *ir;        /* output IR object */
    fnb_t *fn;              /* current function builder (NULL at top level) */
    scope_t *scope;         /* current scope */
    int error;              /* error flag */
    loop_ctx_t loops[MAX_LOOP_DEPTH];  /* loop context stack */
    int loop_depth;         /* current loop nesting depth */
    struct_desc_t structs[MAX_STRUCTS];  /* registered struct types */
    int nstructs;           /* number of registered structs */
    enum_desc_t enums[MAX_ENUMS];    /* registered enum types */
    int nenums;             /* number of registered enums */
    /* Target platform for socket syscall number resolution */
    int target_os;          /* 0=macOS, 1=Linux, 2=FreeBSD */
    int target_isa;         /* 0=aarch64, 1=x86-64 */
    /* Function/coroutine names collected during pre-scan for forward references */
    char func_names[512][64];
    int func_ret_is_float[512];  /* 1 if function returns float, 0 otherwise */
    int func_ret_is_bool[512];   /* 1 if the result is declared bool */
    int nfunc_names;
} dfir_compiler_t;

/*======================================================================
 * Forward declarations
 *======================================================================*/

static ir_reg_t _ssa(dfir_compiler_t *c, ir_reg_type_t type);
static ir_reg_type_t _type2reg(type_t *type);
static void _emit(dfir_compiler_t *c, ir_opcode_t opc, ir_reg_t *result,
                  int nops, ir_operand_t *ops);

static scope_t *_scope_new(scope_t *parent);
static void _scope_free(scope_t *s);
static cvar_t *_scope_lookup(scope_t *s, const char *name);
static int _scope_bind(scope_t *s, const char *name, ir_reg_type_t type,
                       int ssa_id, const char *type_name);

static bb_t *_bb_new(const char *label);
static void _bb_free(bb_t *b);
static int _bb_emit(bb_t *b, ir_opcode_t opc, ir_reg_t *result,
                    int nops, ir_operand_t *ops);

static fnb_t *_fnb_new(const char *name, ir_func_type_t kind);
static void _fnb_free(fnb_t *f);
static bb_t *_fnb_add_block(fnb_t *f, const char *label);

static ir_operand_t _op_reg(ir_reg_t reg);
static ir_operand_t _op_imm_i32(int32_t val);
static ir_operand_t _op_imm_i64(int64_t val);
static ir_operand_t _op_imm_f64(double val);
static ir_operand_t _op_imm_f32(float val);
static ir_operand_t _op_imm_bool(bool val);
static ir_operand_t _op_imm_str(const char *str);
static ir_operand_t _op_label(const char *label);

/* Expression compilation returns an SSA register */
static ir_reg_t _expr(dfir_compiler_t *c, expr_t *e);
static int _expr_is_bool(dfir_compiler_t *c, expr_t *e);
static void _cond_check(dfir_compiler_t *c, expr_t *e);
static int _let_infers_bool(dfir_compiler_t *c, decl_t *d);
static void _mark_bool(dfir_compiler_t *c, const char *name);
static void _stmt(dfir_compiler_t *c, stmt_t *stmt);
static void _inner_block(dfir_compiler_t *c, inner_block_t *block);
static void _func(dfir_compiler_t *c, func_t *fn);
static void _coroutine(dfir_compiler_t *c, coroutine_t *cr);
static void _directive(dfir_compiler_t *c, directive_t *dr);
static void _global(dfir_compiler_t *c, decl_t *glb);
static void _graph(dfir_compiler_t *c, graph_decl_t *gd);

/*======================================================================
 * Scope management
 *======================================================================*/

static scope_t *
_scope_new(scope_t *parent)
{
    scope_t *s = malloc(sizeof(scope_t));
    if (s) {
        s->vars = NULL;
        s->parent = parent;
    }
    return s;
}

static void
_scope_free(scope_t *s)
{
    if (!s) return;
    cvar_t *v = s->vars;
    while (v) {
        cvar_t *next = v->next;
        free(v->name);
        free(v->type_name);
        free(v);
        v = next;
    }
    free(s);
}

static cvar_t *
_scope_lookup(scope_t *s, const char *name)
{
    while (s) {
        cvar_t *v = s->vars;
        while (v) {
            if (strcmp(v->name, name) == 0) return v;
            v = v->next;
        }
        s = s->parent;
    }
    return NULL;
}

static int
_scope_bind(scope_t *s, const char *name, ir_reg_type_t type, int ssa_id,
            const char *type_name)
{
    /* Check for duplicate in current scope only */
    cvar_t *v = s->vars;
    while (v) {
        if (strcmp(v->name, name) == 0) return -1;
        v = v->next;
    }

    cvar_t *nv = malloc(sizeof(cvar_t));
    if (!nv) return -1;
    nv->name = strdup(name);
    nv->type = type;
    nv->is_bool = (type == IR_REG_BOOL);
    nv->ssa_id = ssa_id;
    nv->type_name = type_name ? strdup(type_name) : NULL;
    nv->next = s->vars;
    s->vars = nv;
    return 0;
}

/*======================================================================
 * Basic block builder
 *======================================================================*/

static bb_t *
_bb_new(const char *label)
{
    bb_t *b = malloc(sizeof(bb_t));
    if (b) {
        memset(b, 0, sizeof(bb_t));
        if (label) {
            strncpy(b->label, label, sizeof(b->label) - 1);
        }
    }
    return b;
}

static void
_bb_free(bb_t *b)
{
    if (!b) return;
    ir_instr_ent_t *e = b->head;
    while (e) {
        ir_instr_ent_t *next = e->next;
        /* Free operand resources */
        for (int i = 0; i < e->inst.noperands && i < IR_MAX_OPERANDS; i++) {
            if (e->inst.operands[i].type == IR_OPERAND_LABEL) {
                free(e->inst.operands[i].u.label);
            }
        }
        /* Free result register */
        for (int i = 0; i < e->inst.result.n && i < 2; i++) {
        }
        ir_instr_ent_delete(e);
        e = next;
    }
    free(b);
}

static int
_bb_emit(bb_t *b, ir_opcode_t opc, ir_reg_t *result, int nops,
         ir_operand_t *ops)
{
    ir_instr_ent_t *ent = ir_instr_ent_new();
    if (!ent) return -1;

    ent->inst.opcode = opc;
    ent->inst.noperands = nops;
    ent->next = NULL;

    if (result) {
        ent->inst.result.n = 1;
        ent->inst.result.reg[0] = *result;
    } else {
        ent->inst.result.n = 0;
    }

    for (int i = 0; i < nops && i < IR_MAX_OPERANDS; i++) {
        ent->inst.operands[i] = ops[i];
    }

    if (b->tail) {
        b->tail->next = ent;
    } else {
        b->head = ent;
    }
    b->tail = ent;
    b->count++;

    return 0;
}

/*======================================================================
 * Function builder
 *======================================================================*/

static fnb_t *
_fnb_new(const char *name, ir_func_type_t kind)
{
    fnb_t *f = malloc(sizeof(fnb_t));
    if (f) {
        memset(f, 0, sizeof(fnb_t));
        strncpy(f->name, name ? name : "anonymous", sizeof(f->name) - 1);
        f->kind = kind;
        f->ssa_counter = 0;
        f->state_counter = 0;
    }
    return f;
}

static void
_fnb_free(fnb_t *f)
{
    if (!f) return;
    bb_t *b = f->blocks;
    while (b) {
        bb_t *next = b->next;
        _bb_free(b);
        b = next;
    }
    free(f);
}

static bb_t *
_fnb_add_block(fnb_t *f, const char *label)
{
    bb_t *b = _bb_new(label);
    if (!b) return NULL;

    if (f->blocks) {
        bb_t *tail = f->blocks;
        while (tail->next) tail = tail->next;
        tail->next = b;
    } else {
        f->blocks = b;
    }
    f->cur = b;
    return b;
}

/*======================================================================
 * SSA and type helpers
 *======================================================================*/

static ir_reg_t
_ssa(dfir_compiler_t *c, ir_reg_type_t type)
{
    ir_reg_t reg;
    char buf[32];
    snprintf(buf, sizeof(buf), "%%%d", c->fn->ssa_counter++);
    ir_reg_init(&reg, type, buf);
    return reg;
}

static ir_reg_type_t
_type2reg(type_t *type)
{
    if (!type) return IR_REG_PTR;
    switch (type->type) {
    case TYPE_PRIMITIVE_I8:
    case TYPE_PRIMITIVE_U8:   return IR_REG_I8;
    case TYPE_PRIMITIVE_I16:
    case TYPE_PRIMITIVE_U16:  return IR_REG_I16;
    case TYPE_PRIMITIVE_I32:
    case TYPE_PRIMITIVE_U32:  return IR_REG_I32;
    case TYPE_PRIMITIVE_I64:
    case TYPE_PRIMITIVE_U64:  return IR_REG_I64;
    case TYPE_PRIMITIVE_F16:  return IR_REG_F16;
    case TYPE_PRIMITIVE_F32:  return IR_REG_F32;
    case TYPE_PRIMITIVE_F64:  return IR_REG_F64;
    case TYPE_PRIMITIVE_FP8:  return IR_REG_FP8;
    case TYPE_PRIMITIVE_FP4:  return IR_REG_FP4;
    case TYPE_PRIMITIVE_BOOL: return IR_REG_BOOL;
    case TYPE_PRIMITIVE_STRING: return IR_REG_STR;
    case TYPE_ENUM:           return IR_REG_I64;
    case TYPE_STRUCT:
    case TYPE_ID:
    case TYPE_REFERENCE:
    case TYPE_STREAM:
    case TYPE_CHAN:           return IR_REG_PTR;
    default:                  return IR_REG_PTR;
    }
}

/*======================================================================
 * Operand constructors
 *======================================================================*/

/* Size of an IR register type in bytes */
static int
_ir_type_size(ir_reg_type_t t)
{
    switch (t) {
    case IR_REG_I8:   return 1;
    case IR_REG_I16:  return 2;
    case IR_REG_I32:  return 4;
    case IR_REG_I64:  return 4;  /* use 4 for now (32-bit regs) */
    case IR_REG_F32:  return 4;
    case IR_REG_F64:  return 8;
    case IR_REG_BOOL: return 4;
    case IR_REG_STR:  return 8;
    case IR_REG_PTR:  return 8;
    default:          return 8;
    }
}

/* Find a struct descriptor by name; returns NULL if not found */
static struct_desc_t *
_find_struct(dfir_compiler_t *c, const char *name)
{
    for (int i = 0; i < c->nstructs; i++) {
        if (strcmp(c->structs[i].name, name) == 0) {
            return &c->structs[i];
        }
    }
    return NULL;
}

/* Find field index in a struct; returns -1 if not found */
static int
_find_field(struct_desc_t *sd, const char *field_name)
{
    for (int i = 0; i < sd->nfields; i++) {
        if (strcmp(sd->fields[i].name, field_name) == 0) {
            return i;
        }
    }
    return -1;
}

/* Find an enum descriptor by name; returns NULL if not found */
static enum_desc_t *
__attribute__((unused))
_find_enum(dfir_compiler_t *c, const char *name)
{
    for (int i = 0; i < c->nenums; i++) {
        if (strcmp(c->enums[i].name, name) == 0) {
            return &c->enums[i];
        }
    }
    return NULL;
}

/* Find a variant index in an enum; returns -1 if not found.
 * Also searches across all enums if enum_name is NULL. */
static enum_desc_t *
_find_variant(dfir_compiler_t *c, const char *variant_name, int *out_idx)
{
    for (int i = 0; i < c->nenums; i++) {
        for (int j = 0; j < c->enums[i].nvariants; j++) {
            if (strcmp(c->enums[i].variants[j].name, variant_name) == 0) {
                if (out_idx) *out_idx = c->enums[i].variants[j].index;
                return &c->enums[i];
            }
        }
    }
    if (out_idx) *out_idx = -1;
    return NULL;
}

/* Find a variant descriptor by name */
static variant_desc_t *
_find_variant_desc(dfir_compiler_t *c, const char *variant_name)
{
    for (int i = 0; i < c->nenums; i++) {
        for (int j = 0; j < c->enums[i].nvariants; j++) {
            if (strcmp(c->enums[i].variants[j].name, variant_name) == 0) {
                return &c->enums[i].variants[j];
            }
        }
    }
    return NULL;
}


static ir_operand_t
_op_reg(ir_reg_t reg)
{
    ir_operand_t op;
    memset(&op, 0, sizeof(op));
    op.type = IR_OPERAND_REG;
    op.u.reg = reg;
    return op;
}

static ir_operand_t
_op_imm_i32(int32_t val)
{
    ir_operand_t op;
    memset(&op, 0, sizeof(op));
    op.type = IR_OPERAND_IMM;
    ir_imm_init(&op.u.imm, IR_IMM_I32);
    op.u.imm.u.s32 = val;
    return op;
}

static ir_operand_t
_op_imm_i64(int64_t val)
{
    ir_operand_t op;
    memset(&op, 0, sizeof(op));
    op.type = IR_OPERAND_IMM;
    ir_imm_init(&op.u.imm, IR_IMM_I64);
    op.u.imm.u.s64 = val;
    return op;
}

static ir_operand_t
_op_imm_f64(double val)
{
    ir_operand_t op;
    memset(&op, 0, sizeof(op));
    op.type = IR_OPERAND_IMM;
    ir_imm_init(&op.u.imm, IR_IMM_F64);
    op.u.imm.u.f64 = val;
    return op;
}

static ir_operand_t
_op_imm_f32(float val)
{
    ir_operand_t op;
    memset(&op, 0, sizeof(op));
    op.type = IR_OPERAND_IMM;
    ir_imm_init(&op.u.imm, IR_IMM_F32);
    op.u.imm.u.f32 = val;
    return op;
}

static ir_operand_t
_op_imm_bool(bool val)
{
    ir_operand_t op;
    memset(&op, 0, sizeof(op));
    op.type = IR_OPERAND_IMM;
    ir_imm_init(&op.u.imm, IR_IMM_BOOL);
    op.u.imm.u.bval = val;
    return op;
}

static ir_operand_t
_op_imm_str(const char *str)
{
    ir_operand_t op;
    memset(&op, 0, sizeof(op));
    op.type = IR_OPERAND_IMM;
    ir_imm_init(&op.u.imm, IR_IMM_STR);
    op.u.imm.u.str = strdup(str);
    return op;
}

/* String immediate that names a global variable or a function (an address),
 * as opposed to a string literal. */
static ir_operand_t
_op_imm_sym(const char *name)
{
    ir_operand_t op = _op_imm_str(name);
    op.u.imm.is_sym = true;
    return op;
}

static ir_operand_t
_op_label(const char *label)
{
    ir_operand_t op;
    memset(&op, 0, sizeof(op));
    op.type = IR_OPERAND_LABEL;
    op.u.label = strdup(label);
    return op;
}

/*======================================================================
 * Emit helper
 *======================================================================*/

static void
_emit(dfir_compiler_t *c, ir_opcode_t opc, ir_reg_t *result, int nops,
      ir_operand_t *ops)
{
    if (!c->fn || !c->fn->cur) return;
    _bb_emit(c->fn->cur, opc, result, nops, ops);
}

/*======================================================================
 * Literal compilation
 *======================================================================*/

/*
 * _compile_literal — compile a literal value to a DFIR CONST instruction.
 *
 * Parameters:
 *   c   — compiler state (must have an active function builder).
 *   lit — AST literal node (integer, float, string, bool, char).
 *
 * Returns:
 *   The SSA register holding the constant value.  Integers that fit in
 *   int32 are typed IR_REG_I32; larger integers use IR_REG_I64.  Floats
 *   use IR_REG_F64, strings use IR_REG_STR, bools use IR_REG_BOOL, and
 *   chars use IR_REG_I32.
 *
 * Emits one IR_OPCODE_CONST instruction per literal.
 */
static ir_reg_t
_compile_literal(dfir_compiler_t *c, literal_t *lit)
{
    ir_reg_t result;
    ir_operand_t op;

    switch (lit->type) {
    case LIT_DECINT:
    case LIT_HEXINT:
    case LIT_BININT: {
        /* Parse integer */
        int64_t val = 0;
        if (lit->u.n) {
            if (lit->type == LIT_HEXINT) {
                val = strtoll(lit->u.n, NULL, 16);
            } else if (lit->type == LIT_BININT) {
                val = strtoll(lit->u.n, NULL, 2);
            } else {
                val = strtoll(lit->u.n, NULL, 10);
            }
        }
        /* Always use IR_REG_I64 for integer literals to avoid type-widening
         * bugs where i32 values have garbage in upper 32 bits of 64-bit
         * registers. */
        result = _ssa(c, IR_REG_I64);
        op = _op_imm_i64(val);
        _emit(c, IR_OPCODE_CONST, &result, 1, &op);
        break;
    }
    case LIT_FLOAT: {
        double val = 0.0;
        if (lit->u.n) val = strtod(lit->u.n, NULL);
        result = _ssa(c, IR_REG_F64);
        op = _op_imm_f64(val);
        _emit(c, IR_OPCODE_CONST, &result, 1, &op);
        break;
    }
    case LIT_F32: {
        float val = 0.0f;
        if (lit->u.n) val = strtof(lit->u.n, NULL);
        result = _ssa(c, IR_REG_F32);
        op = _op_imm_f32(val);
        _emit(c, IR_OPCODE_CONST, &result, 1, &op);
        break;
    }
    case LIT_STRING: {
        result = _ssa(c, IR_REG_STR);
        op = _op_imm_str(lit->u.s ? lit->u.s : "");
        _emit(c, IR_OPCODE_CONST, &result, 1, &op);
        break;
    }
    case LIT_BOOL: {
        result = _ssa(c, IR_REG_BOOL);
        op = _op_imm_bool(lit->u.b == BOOL_TRUE);
        _emit(c, IR_OPCODE_CONST, &result, 1, &op);
        break;
    }
    case LIT_CHAR: {
        int cval = 0;
        if (lit->u.n) cval = atoi(lit->u.n);
        result = _ssa(c, IR_REG_I32);
        op = _op_imm_i32(cval);
        _emit(c, IR_OPCODE_CONST, &result, 1, &op);
        break;
    }
    default:
        result = _ssa(c, IR_REG_I32);
        op = _op_imm_i32(0);
        _emit(c, IR_OPCODE_CONST, &result, 1, &op);
        break;
    }

    return result;
}

/*======================================================================
 * Expression compilation
 *======================================================================*/

/*
 * _expr — compile an AST expression to DFIR, returning an SSA register.
 *
 * This is the central expression-rewriting function.  It handles every
 * expression form in the language:
 *
 *   • EXPR_LITERAL   — delegates to _compile_literal().
 *   • EXPR_ID        — variable lookup (scope chain → globals → enum unit
 *                      variant).  Enum variants emit MAKE_ENUM.
 *   • EXPR_DECL / EXPR_LET — let-binding: allocates an SSA register, binds
 *                      it in the current scope, and emits MOV if an
 *                      initializer is present.
 *   • EXPR_OP        — assignment, prefix (neg, not, deref, borrow), and
 *                      infix binary operations (arith, logic, comparison,
 *                      shifts).  Assignment targets can be variables, struct
 *                      fields (SET_FIELD), or array elements (SET_ELEM).
 *   • EXPR_CALL      — function calls.  Before emitting a regular CALL,
 *                      this section checks for builtin intrinsics and enum
 *                      tuple-variant construction:
 *
 *       Builtins handled inline:
 *         __alloca(size)         → ALLOCA
 *         __malloc(size)         → CALL malloc
 *         __free(ptr)            → CALL free
 *         __mem_load(ptr)        → LOAD (8 bytes)
 *         __mem_store(ptr, val)  → STORE (8 bytes)
 *         __byte_load(ptr, idx)  → LOAD8
 *         __byte_store(p,i,v)    → STORE8
 *         __str_get(s, i)        → LOAD8
 *         __str_eq(s1, s2)       → STR_EQ
 *         __str_len(s)           → CALL strlen
 *         __str_copy(dst, src)   → CALL strcpy
 *         __fopen / __fclose / __fread / __fwrite → CALL libc equivalents
 *         __syscall(n, a0..a5)   → SYSCALL (direct OS trap)
 *         println(val)           → CALL println (used by graph sink code)
 *
 *       Enum tuple variants (e.g. Some(x)) emit MAKE_ENUM with the variant
 *       index, associated data registers, and the enum type name.
 *
 *   • EXPR_IF        — if-as-expression: emits BR_COND + then/else/end
 *                      blocks.  Returns IR_REG_NONE (results flow through
 *                      side effects, not the return value).
 *   • EXPR_MATCH     — pattern-match expression: compiles each arm as a
 *                      compare-and-branch.  For enum variants, emits
 *                      CHECK_VARIANT; for tuple variants, EXTRACT_VARIANT
 *                      extracts associated data and binds it to a variable.
 *                      Default arms use unconditional BR.  All arms jump to
 *                      a shared end block.
 *   • EXPR_YIELD     — coroutine yield: in coroutines, emits YIELD +
 *                      RET(0) (Poll::Pending) and creates a resume block
 *                      for the next poll.  In regular functions, emits
 *                      YIELD as a simple port send.
 *   • EXPR_CAST      — type cast: emits CAST.
 *   • EXPR_BLOCK     — block expression: creates a child scope.
 *   • EXPR_MEMBER    — struct field access: emits GET_FIELD with the
 *                      resolved field index.
 *   • EXPR_REF       — array element access: emits GET_ELEM.
 *
 * Parameters:
 *   c — compiler state.
 *   e — AST expression node.
 *
 * Returns:
 *   The SSA register holding the expression's result value, or
 *   IR_REG_NONE for expressions with no meaningful value (if, match,
 *   block).
 *
 * Non-obvious behavior:
 *   - Assignment to an existing variable uses MOV with the variable's
 *     current SSA id (register-based model), NOT a new SSA id.  Copy
 *     propagation in the optimizer handles MOV redefinitions.
 *   - Struct arguments to function calls are expanded into individual
 *     field registers rather than passed as a single value.
 */
/*
 * _expr_is_bool -- is this expression a bool for the ! operator?
 *
 * !x is the logical not of a bool and the bitwise not of an integer, as in
 * Rust.  The compiler has no type checker, so it goes by what the source
 * declares.  An expression is a bool when it is
 *   - true or false,
 *   - a comparison (== != < <= > >=), an && or an ||,
 *   - a ! applied to a bool,
 *   - a name declared with the type bool: a local variable, a parameter, a
 *     result variable or a global,
 *   - a variable from a let without a type whose value is a bool, or
 *   - a call of a function whose result is declared bool.
 * Everything else counts as an integer, including a struct field, an array
 * element and the result of an indirect call, whatever their declared
 * types.  selfhost/parser.al follows the same list (is_bool_node).
 */
static int
_expr_is_bool(dfir_compiler_t *c, expr_t *e)
{
    if (!e) return 0;
    switch (e->type) {
    case EXPR_LIST:
        /* ( e ) */
        return e->u.list && _expr_is_bool(c, e->u.list->head);
    case EXPR_LITERAL:
        return e->u.lit && e->u.lit->type == LIT_BOOL;
    case EXPR_ID: {
        cvar_t *v;
        ir_global_t *g;
        if (!e->u.id) return 0;
        v = _scope_lookup(c->scope, e->u.id);
        if (v) return v->is_bool;
        g = ir_object_find_global(c->ir, e->u.id);
        return g && g->type == IR_REG_BOOL;
    }
    case EXPR_OP: {
        op_t *op = e->u.op;
        if (!op) return 0;
        if (op->fix == FIX_PREFIX) {
            return op->type == OP_NOT && _expr_is_bool(c, op->e0);
        }
        if (op->fix == FIX_INFIX) {
            switch (op->type) {
            case OP_LAND:
            case OP_LOR:
            case OP_CMP_EQ:
            case OP_CMP_NEQ:
            case OP_CMP_GT:
            case OP_CMP_LT:
            case OP_CMP_GEQ:
            case OP_CMP_LEQ:
                return 1;
            default:
                return 0;
            }
        }
        return 0;
    }
    case EXPR_CALL: {
        call_t *call = e->u.call;
        if (!call || !call->callee) return 0;
        for (int fi = 0; fi < c->nfunc_names; fi++) {
            if (strcmp(c->func_names[fi], call->callee) == 0) {
                return c->func_ret_is_bool[fi];
            }
        }
        return 0;
    }
    default:
        return 0;
    }
}

/*
 * _cond_check -- a condition, or an operand of && or ||.
 *
 * The ! of an integer is an integer: it is 0 only for -1, so as a
 * condition it is almost always a mistake, and Rust rejects it.  It is an
 * error here too, in place of a guess at what was meant.
 */
static void
_cond_check(dfir_compiler_t *c, expr_t *e)
{
    /* ( e ) */
    while (e && e->type == EXPR_LIST && e->u.list) e = e->u.list->head;
    if (e && e->type == EXPR_OP && e->u.op &&
        e->u.op->fix == FIX_PREFIX && e->u.op->type == OP_NOT &&
        !_expr_is_bool(c, e->u.op->e0)) {
        fprintf(stderr, "error: ! of an integer is the bitwise not and "
                "cannot be a condition: compare with == 0, or declare the "
                "value as bool\n");
        c->error = 1;
    }
}

/* A let without a type takes bool from its value, as in Rust.  Call this
 * before the new name is bound, and _mark_bool after. */
static int
_let_infers_bool(dfir_compiler_t *c, decl_t *d)
{
    return d && !d->type && d->init && _expr_is_bool(c, d->init);
}

static void
_mark_bool(dfir_compiler_t *c, const char *name)
{
    cvar_t *v = name ? _scope_lookup(c->scope, name) : NULL;
    if (v) v->is_bool = 1;
}

static ir_reg_t
_expr(dfir_compiler_t *c, expr_t *e)
{
    if (!e || c->error) {
        return _ssa(c, IR_REG_NONE);
    }

    switch (e->type) {
    case EXPR_LITERAL:
        return _compile_literal(c, e->u.lit);

    case EXPR_ID: {
        cvar_t *v = _scope_lookup(c->scope, e->u.id);
        if (!v) {
            /* Check if it's an enum variant */
            int variant_idx = -1;
            enum_desc_t *ed = _find_variant(c, e->u.id, &variant_idx);
            if (ed && variant_idx >= 0) {
                /* Emit MAKE_ENUM with the variant index */
                ir_reg_t result = _ssa(c, IR_REG_I64);
                ir_operand_t ops[3];
                ops[0] = _op_imm_i32(variant_idx);
                ops[1] = _op_imm_str(ed->name);
                _emit(c, IR_OPCODE_MAKE_ENUM, &result, 2, ops);
                return result;
            }
            /* Not a local variable — check globals */
            ir_global_t *g = ir_object_find_global(c->ir, e->u.id);
            if (g) {
                /* Emit: CONST with global name as string (address),
                 * then LOAD to read the value */
                ir_reg_t addr = _ssa(c, IR_REG_PTR);
                ir_operand_t addr_op = _op_imm_sym(g->name);
                _emit(c, IR_OPCODE_CONST, &addr, 1, &addr_op);
                ir_reg_t result = _ssa(c, g->type);
                ir_operand_t load_ops[1];
                load_ops[0] = _op_reg(addr);
                _emit(c, IR_OPCODE_LOAD, &result, 1, load_ops);
                return result;
            }
            /* Check if it's a function/coroutine name (forward reference) */
            for (int fi = 0; fi < c->nfunc_names; fi++) {
                if (strcmp(c->func_names[fi], e->u.id) == 0) {
                    ir_reg_t addr = _ssa(c, IR_REG_PTR);
                    ir_operand_t addr_op = _op_imm_sym(e->u.id);
                    _emit(c, IR_OPCODE_CONST, &addr, 1, &addr_op);
                    return addr;
                }
            }
            fprintf(stderr, "error: undefined variable '%s' at line %d\n", e->u.id, (int)e->pos.first_line);
            c->error = 1;
            return _ssa(c, IR_REG_NONE);
        }
        ir_reg_t reg;
        ir_reg_init(&reg, v->type, NULL);
        char buf[64];
        snprintf(buf, sizeof(buf), "%%%d", v->ssa_id);
        reg.id = strdup(buf);
        return reg;
    }

    case EXPR_DECL: {
        /* let binding as expression */
        decl_t *d = e->u.decl;
        ir_reg_type_t rtype = _type2reg(d->type);
        ir_reg_t result = _ssa(c, rtype);
        const char *tname = NULL;
        int infers_bool = _let_infers_bool(c, d);
        if (d->type && (d->type->type == TYPE_STRUCT || d->type->type == TYPE_ID)) {
            tname = d->type->id;
        }
        _scope_bind(c->scope, d->id, rtype, c->fn->ssa_counter - 1, tname);
        if (infers_bool) _mark_bool(c, d->id);

        if (d->init) {
            ir_reg_t init_val = _expr(c, d->init);
            ir_operand_t ops[3];
            ops[0] = _op_reg(init_val);
            ops[1] = _op_reg(result);
            _emit(c, IR_OPCODE_MOV, NULL, 2, ops);
        }
        return result;
    }

    case EXPR_OP: {
        op_t *op = e->u.op;

        /* Assignment */
        if (op->type == OP_ASSIGN) {
            ir_reg_t val = _expr(c, op->e1);
            if (op->e0->type == EXPR_ID) {
                cvar_t *v = _scope_lookup(c->scope, op->e0->u.id);
                if (!v) {
                    /* Not a local — check globals */
                    ir_global_t *g = ir_object_find_global(c->ir, op->e0->u.id);
                    if (g) {
                        /* As for a local below: a whole number assigned
                         * to a float global is converted, and a float
                         * assigned to an integer global.  Without it the
                         * global got the bits of the other kind. */
                        int gsrc_is_float = (val.type == IR_REG_F32 || val.type == IR_REG_F64);
                        int gdst_is_float = (g->type == IR_REG_F32 || g->type == IR_REG_F64);
                        if (gsrc_is_float != gdst_is_float) {
                            ir_reg_t cast_result = _ssa(c, g->type);
                            ir_operand_t cops[1];
                            cops[0] = _op_reg(val);
                            _emit(c, IR_OPCODE_CAST, &cast_result, 1, cops);
                            val = cast_result;
                        }
                        /* Emit: CONST with global name (address),
                         * then STORE value at that address */
                        ir_reg_t addr = _ssa(c, IR_REG_PTR);
                        ir_operand_t addr_op = _op_imm_sym(g->name);
                        _emit(c, IR_OPCODE_CONST, &addr, 1, &addr_op);
                        ir_operand_t store_ops[2];
                        store_ops[0] = _op_reg(addr);
                        store_ops[1] = _op_reg(val);
                        _emit(c, IR_OPCODE_STORE, NULL, 2, store_ops);
                        return val;
                    }
                    fprintf(stderr, "error: undefined variable '%s'\n",
                            op->e0->u.id);
                    c->error = 1;
                    return val;
                }
                /* MOV value to existing variable's SSA register.
                 * Note: we use the same SSA id (register-based model)
                 * rather than creating a new one. Copy propagation must
                 * handle MOV redefinitions correctly. */
                ir_operand_t ops[3];
                /* If converting between float and int (e.g. f32 -> i64), emit CAST.
                 * Skip CAST for float<->float (f64->f32) since the backend
                 * treats all floats as 64-bit in X registers. */
                if (val.type != v->type) {
                    int src_is_float = (val.type == IR_REG_F32 || val.type == IR_REG_F64);
                    int dst_is_float = (v->type == IR_REG_F32 || v->type == IR_REG_F64);
                    if (src_is_float != dst_is_float) {
                        /* float <-> int conversion */
                        ir_reg_t cast_result = _ssa(c, v->type);
                        ir_operand_t cops[1];
                        cops[0] = _op_reg(val);
                        _emit(c, IR_OPCODE_CAST, &cast_result, 1, cops);
                        val = cast_result;
                    }
                }
                ops[0] = _op_reg(val);
                ir_reg_t dst;
                char buf[64];
                snprintf(buf, sizeof(buf), "%%%d", v->ssa_id);
                ir_reg_init(&dst, v->type, buf);
                ops[1] = _op_reg(dst);
                _emit(c, IR_OPCODE_MOV, NULL, 2, ops);
                return val;
            } else if (op->e0->type == EXPR_MEMBER) {
                /* Struct field assignment: mut p.x = expr */
                member_t *mem = &op->e0->u.mem;
                ir_reg_t obj = _expr(c, mem->e);
                int field_idx = 0;
                if (mem->e->type == EXPR_ID) {
                    cvar_t *v = _scope_lookup(c->scope, mem->e->u.id);
                    if (v && v->type_name) {
                        struct_desc_t *sd = _find_struct(c, v->type_name);
                        if (sd) {
                            int idx = _find_field(sd, mem->id);
                            if (idx >= 0) field_idx = idx;
                        }
                    }
                }
                ir_operand_t ops[3];
                ops[0] = _op_reg(obj);
                ops[1] = _op_imm_i32(field_idx);
                ops[2] = _op_reg(val);
                _emit(c, IR_OPCODE_SET_FIELD, NULL, 3, ops);
                return val;
            } else if (op->e0->type == EXPR_REF) {
                /* Array element assignment: mut arr[idx] = expr */
                ref_t *ref = op->e0->u.ref;
                ir_reg_t arr = _expr(c, ref->var);
                ir_reg_t idx = _expr(c, ref->arg);
                ir_operand_t ops[3];
                ops[0] = _op_reg(arr);
                ops[1] = _op_reg(idx);
                ops[2] = _op_reg(val);
                _emit(c, IR_OPCODE_SET_ELEM, NULL, 3, ops);
                return val;
            } else {
                fprintf(stderr, "error: invalid assignment target\n");
                c->error = 1;
                return _ssa(c, IR_REG_NONE);
            }
        }

        /* Prefix operations */
        if (op->fix == FIX_PREFIX) {
            ir_reg_t val = _expr(c, op->e0);
            ir_reg_t result;
            ir_opcode_t opc = IR_OPCODE_NEG;
            ir_operand_t ops[3];

            switch (op->type) {
            case OP_NOT: {
                /* ! is the bitwise not of an integer and the logical not
                 * of a bool: see _expr_is_bool.  The logical not is 1 when
                 * the operand is 0, otherwise 0. */
                if (!_expr_is_bool(c, op->e0)) {
                    opc = IR_OPCODE_NOT;
                    break;
                }
                ir_reg_t zero = _ssa(c, IR_REG_I64);
                ir_operand_t zero_op = _op_imm_i64(0);
                ir_reg_t not_result = _ssa(c, IR_REG_BOOL);
                ir_operand_t cmp_ops[2];
                _emit(c, IR_OPCODE_CONST, &zero, 1, &zero_op);
                cmp_ops[0] = _op_reg(val);
                cmp_ops[1] = _op_reg(zero);
                _emit(c, IR_OPCODE_CMP_EQ, &not_result, 2, cmp_ops);
                return not_result;
            }
            case OP_SUB:   opc = IR_OPCODE_NEG; break;
            case OP_PTRIND: {
                /* Dereference: *ptr - load 8 bytes from the pointer */
                ir_reg_t deref_result = _ssa(c, IR_REG_I64);
                ir_operand_t load_ops[1];
                load_ops[0] = _op_reg(val);
                _emit(c, IR_OPCODE_LOAD, &deref_result, 1, load_ops);
                return deref_result;
            }
            case OP_PTRREF: {
                /* Borrow: &var - allocate stack space, store value, return ptr
                 * STORE operands: (address, value) */
                ir_reg_t ptr_result = _ssa(c, IR_REG_PTR);
                ir_operand_t alloca_ops[1];
                alloca_ops[0] = _op_imm_i32(8);
                _emit(c, IR_OPCODE_ALLOCA, &ptr_result, 1, alloca_ops);
                ir_operand_t store_ops[2];
                store_ops[0] = _op_reg(ptr_result);
                store_ops[1] = _op_reg(val);
                _emit(c, IR_OPCODE_STORE, NULL, 2, store_ops);
                return ptr_result;
            }
            default:
                fprintf(stderr, "error: unsupported prefix op\n");
                c->error = 1;
                return val;
            }

            result = _ssa(c, val.type);
            ops[0] = _op_reg(val);
            ops[1] = _op_reg(result);
            _emit(c, opc, &result, 1, ops);
            return result;
        }

        /* Infix binary operations */
        if (op->fix == FIX_INFIX) {
            if (op->type == OP_LAND || op->type == OP_LOR) {
                _cond_check(c, op->e0);
                _cond_check(c, op->e1);
            }
            ir_reg_t lhs = _expr(c, op->e0);
            ir_reg_t rhs = _expr(c, op->e1);
            ir_opcode_t opc;
            ir_reg_type_t rtype;

            /* Type promotion: if either operand is float, promote to f64.
             * The backend stores all floats as 64-bit in X registers,
             * so always use f64 to avoid f32/f64 format mismatches. */
            if ((lhs.type == IR_REG_F32 || lhs.type == IR_REG_F64 ||
                 rhs.type == IR_REG_F32 || rhs.type == IR_REG_F64) &&
                (op->type == OP_ADD || op->type == OP_SUB ||
                 op->type == OP_MUL || op->type == OP_DIV ||
                 /* The comparisons too: without the conversion a float
                  * was compared with the bits of the whole number. */
                 op->type == OP_CMP_EQ || op->type == OP_CMP_NEQ ||
                 op->type == OP_CMP_GT || op->type == OP_CMP_LT ||
                 op->type == OP_CMP_GEQ || op->type == OP_CMP_LEQ)) {
                /* Always promote to f64 */
                ir_reg_type_t promoted = IR_REG_F64;
                /* Cast lhs if needed (int -> float) */
                if (lhs.type != IR_REG_F32 && lhs.type != IR_REG_F64) {
                    ir_reg_t cast = _ssa(c, promoted);
                    ir_operand_t cops[1];
                    cops[0] = _op_reg(lhs);
                    _emit(c, IR_OPCODE_CAST, &cast, 1, cops);
                    lhs = cast;
                }
                /* Cast rhs if needed (int -> float) */
                if (rhs.type != IR_REG_F32 && rhs.type != IR_REG_F64) {
                    ir_reg_t cast = _ssa(c, promoted);
                    ir_operand_t cops[1];
                    cops[0] = _op_reg(rhs);
                    _emit(c, IR_OPCODE_CAST, &cast, 1, cops);
                    rhs = cast;
                }
                /* Force result type to f64 */
                lhs.type = IR_REG_F64;
                rhs.type = IR_REG_F64;
            }

            switch (op->type) {
            case OP_ADD:      opc = IR_OPCODE_ADD;     rtype = lhs.type; break;
            case OP_SUB:      opc = IR_OPCODE_SUB;     rtype = lhs.type; break;
            case OP_MUL:      opc = IR_OPCODE_MUL;     rtype = lhs.type; break;
            case OP_DIV:      opc = IR_OPCODE_DIV;     rtype = lhs.type; break;
            case OP_MOD:      opc = IR_OPCODE_MOD;     rtype = lhs.type; break;
            case OP_AND:      opc = IR_OPCODE_AND;     rtype = lhs.type; break;
            case OP_OR:       opc = IR_OPCODE_OR;      rtype = lhs.type; break;
            case OP_XOR:      opc = IR_OPCODE_XOR;     rtype = lhs.type; break;
            case OP_LSHIFT:   opc = IR_OPCODE_SHL;     rtype = lhs.type; break;
            case OP_RSHIFT:   opc = IR_OPCODE_SHR;     rtype = lhs.type; break;
            case OP_LAND:     opc = IR_OPCODE_AND;     rtype = IR_REG_BOOL; break;
            case OP_LOR:      opc = IR_OPCODE_OR;      rtype = IR_REG_BOOL; break;
            case OP_CMP_EQ:   opc = IR_OPCODE_CMP_EQ;  rtype = IR_REG_BOOL; break;
            case OP_CMP_NEQ:  opc = IR_OPCODE_CMP_NE;  rtype = IR_REG_BOOL; break;
            case OP_CMP_GT:   opc = IR_OPCODE_CMP_GT;  rtype = IR_REG_BOOL; break;
            case OP_CMP_LT:   opc = IR_OPCODE_CMP_LT;  rtype = IR_REG_BOOL; break;
            case OP_CMP_GEQ:  opc = IR_OPCODE_CMP_GE;  rtype = IR_REG_BOOL; break;
            case OP_CMP_LEQ:  opc = IR_OPCODE_CMP_LE;  rtype = IR_REG_BOOL; break;
            default:
                fprintf(stderr, "error: unsupported infix op\n");
                c->error = 1;
                return rhs;
            }

            ir_reg_t result = _ssa(c, rtype);
            ir_operand_t ops[3];
            ops[0] = _op_reg(lhs);
            ops[1] = _op_reg(rhs);
            _emit(c, opc, &result, 2, ops);
            return result;
        }

        fprintf(stderr, "error: unsupported operation fix\n");
        c->error = 1;
        return _ssa(c, IR_REG_NONE);
    }

    case EXPR_CALL: {
        call_t *call = e->u.call;

        /* Check if callee is an enum variant (tuple variant construction) */
        if (call->callee) {
            variant_desc_t *vd = _find_variant_desc(c, call->callee);
            if (vd) {
                /* Enum tuple variant: MAKE_ENUM with variant index + data */
                ir_reg_t result = _ssa(c, IR_REG_I64);
                ir_operand_t ops[IR_MAX_OPERANDS];
                int nargs = 0;
                /* Operand 0: variant index */
                ops[nargs] = _op_imm_i32(vd->index);
                nargs++;
                /* Operands 1..N: data values */
                if (call->exprs) {
                    expr_t *arg = call->exprs->head;
                    while (arg && nargs < IR_MAX_OPERANDS - 1) {
                        ir_reg_t argval = _expr(c, arg);
                        ops[nargs] = _op_reg(argval);
                        nargs++;
                        arg = arg->next;
                    }
                }
                /* Last operand: enum name - find which enum has this variant */
                for (int i = 0; i < c->nenums; i++) {
                    int found = 0;
                    for (int j = 0; j < c->enums[i].nvariants; j++) {
                        if (strcmp(c->enums[i].variants[j].name, call->callee) == 0) {
                            ops[nargs] = _op_imm_str(c->enums[i].name);
                            nargs++;
                            found = 1;
                            break;
                        }
                    }
                    if (found) break;
                }
                _emit(c, IR_OPCODE_MAKE_ENUM, &result, nargs, ops);
                return result;
            }
        }

        /* Builtin: __alloca(size) — allocate stack space */
        if (call->callee && strcmp(call->callee, "__alloca") == 0) {
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            ir_operand_t ops[1];
            if (call->exprs && call->exprs->head) {
                ir_reg_t sz = _expr(c, call->exprs->head);
                ops[0] = _op_reg(sz);
            } else {
                ops[0] = _op_imm_i32(16);
            }
            _emit(c, IR_OPCODE_ALLOCA, &result, 1, ops);
            return result;
        }

        /* Builtin: __malloc(size) — heap allocation via libc */
        if (call->callee && strcmp(call->callee, "__malloc") == 0) {
            ir_operand_t ops[3];
            if (call->exprs && call->exprs->head) {
                ir_reg_t sz = _expr(c, call->exprs->head);
                ops[0] = _op_reg(sz);
            } else {
                ops[0] = _op_imm_i32(0);
            }
            ops[1] = _op_imm_str("malloc");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 2, ops);
            return result;
        }

        /* Builtin: __free(ptr) — free heap memory */
        if (call->callee && strcmp(call->callee, "__free") == 0) {
            ir_operand_t ops[3];
            if (call->exprs && call->exprs->head) {
                ir_reg_t ptr = _expr(c, call->exprs->head);
                ops[0] = _op_reg(ptr);
            } else {
                ops[0] = _op_imm_i32(0);
            }
            ops[1] = _op_imm_str("free");
            _emit(c, IR_OPCODE_CALL, NULL, 2, ops);
            return _ssa(c, IR_REG_NONE);
        }

        /* Builtin: __strlen(s) — string length via libc */
        if (call->callee && strcmp(call->callee, "__strlen") == 0) {
            ir_operand_t ops[3];
            if (call->exprs && call->exprs->head) {
                ir_reg_t s = _expr(c, call->exprs->head);
                ops[0] = _op_reg(s);
            } else {
                ops[0] = _op_imm_i32(0);
            }
            ops[1] = _op_imm_str("strlen");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 2, ops);
            return result;
        }

        /* Builtin: __str_get(s, i) — get byte from string at index i */
        if (call->callee && strcmp(call->callee, "__str_get") == 0) {
            ir_reg_t s = _ssa(c, IR_REG_PTR);
            ir_reg_t idx = _ssa(c, IR_REG_I32);
            if (call->exprs && call->exprs->head) {
                expr_t *arg = call->exprs->head;
                s = _expr(c, arg);
                if (arg->next) {
                    idx = _expr(c, arg->next);
                }
            }
            /* LOAD8: result = load8 [s + idx] */
            ir_reg_t result = _ssa(c, IR_REG_I32);
            ir_operand_t ops[3];
            ops[0] = _op_reg(s);
            ops[1] = _op_reg(idx);
            _emit(c, IR_OPCODE_LOAD8, &result, 2, ops);
            return result;
        }

        /* Builtin: __byte_load(ptr, idx) — load 1 byte from ptr+idx.
         * If idx is omitted, default to 0. */
        if (call->callee && strcmp(call->callee, "__byte_load") == 0) {
            ir_reg_t ptr = _ssa(c, IR_REG_PTR);
            ir_reg_t idx;
            ir_operand_t idx_imm;
            int has_idx = 0;
            if (call->exprs && call->exprs->head) {
                expr_t *arg = call->exprs->head;
                ptr = _expr(c, arg);
                if (arg->next) {
                    idx = _expr(c, arg->next);
                    has_idx = 1;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I32);
            ir_operand_t ops[2];
            ops[0] = _op_reg(ptr);
            if (has_idx) {
                ops[1] = _op_reg(idx);
            } else {
                ops[1] = _op_imm_i32(0);
            }
            _emit(c, IR_OPCODE_LOAD8, &result, 2, ops);
            return result;
        }

        /* Builtin: __byte_store(ptr, idx, val) — store 1 byte to ptr+idx.
         * If idx is omitted, default to 0. If val is omitted, default to 0. */
        if (call->callee && strcmp(call->callee, "__byte_store") == 0) {
            ir_reg_t ptr = _ssa(c, IR_REG_PTR);
            ir_reg_t idx;
            ir_reg_t val;
            int has_idx = 0, has_val = 0;
            if (call->exprs && call->exprs->head) {
                expr_t *arg = call->exprs->head;
                ptr = _expr(c, arg);
                if (arg->next) {
                    idx = _expr(c, arg->next);
                    has_idx = 1;
                    if (arg->next->next) {
                        val = _expr(c, arg->next->next);
                        has_val = 1;
                    }
                }
            }
            ir_operand_t ops[3];
            ops[0] = _op_reg(ptr);
            if (has_idx) {
                ops[1] = _op_reg(idx);
            } else {
                ops[1] = _op_imm_i32(0);
            }
            if (has_val) {
                ops[2] = _op_reg(val);
            } else {
                ops[2] = _op_imm_i32(0);
            }
            _emit(c, IR_OPCODE_STORE8, NULL, 3, ops);
            return val;
        }

        /* Builtin: __mem_load(ptr) — load 8 bytes from ptr */
        if (call->callee && strcmp(call->callee, "__mem_load") == 0) {
            ir_reg_t result = _ssa(c, IR_REG_I64);
            ir_operand_t ops[1];
            if (call->exprs && call->exprs->head) {
                ir_reg_t ptr = _expr(c, call->exprs->head);
                ops[0] = _op_reg(ptr);
            } else {
                ops[0] = _op_imm_i32(0);
            }
            _emit(c, IR_OPCODE_LOAD, &result, 1, ops);
            return result;
        }

        /* Builtin: __mem_store(ptr, val) — store 8 bytes to ptr */
        if (call->callee && strcmp(call->callee, "__mem_store") == 0) {
            ir_operand_t ops[3];
            if (call->exprs && call->exprs->head) {
                ir_reg_t ptr = _expr(c, call->exprs->head);
                ops[0] = _op_reg(ptr);
                if (call->exprs->head->next) {
                    ir_reg_t val = _expr(c, call->exprs->head->next);
                    ops[1] = _op_reg(val);
                } else {
                    ops[1] = _op_imm_i32(0);
                }
            } else {
                ops[0] = _op_imm_i32(0);
                ops[1] = _op_imm_i32(0);
            }
            _emit(c, IR_OPCODE_STORE, NULL, 2, ops);
            return _ssa(c, IR_REG_NONE);
        }

        /* Builtin: __mem_load_f32(ptr) — load 4 bytes (f32) and widen to f64 */
        if (call->callee && strcmp(call->callee, "__mem_load_f32") == 0) {
            ir_reg_t result = _ssa(c, IR_REG_F64);
            ir_operand_t ops[1];
            if (call->exprs && call->exprs->head) {
                ir_reg_t ptr = _expr(c, call->exprs->head);
                ops[0] = _op_reg(ptr);
            } else {
                ops[0] = _op_imm_i32(0);
            }
            _emit(c, IR_OPCODE_LOAD32, &result, 1, ops);
            return result;
        }

        /* Builtin: __mem_store_f32(ptr, val) — store as f32 (4 bytes) */
        if (call->callee && strcmp(call->callee, "__mem_store_f32") == 0) {
            ir_operand_t ops[3];
            if (call->exprs && call->exprs->head) {
                ir_reg_t ptr = _expr(c, call->exprs->head);
                ops[0] = _op_reg(ptr);
                if (call->exprs->head->next) {
                    ir_reg_t val = _expr(c, call->exprs->head->next);
                    /* If val is integer, convert to f64 first */
                    if (val.type != IR_REG_F32 && val.type != IR_REG_F64) {
                        ir_reg_t cast = _ssa(c, IR_REG_F64);
                        ir_operand_t cops[1];
                        cops[0] = _op_reg(val);
                        _emit(c, IR_OPCODE_CAST, &cast, 1, cops);
                        val = cast;
                    }
                    ops[1] = _op_reg(val);
                } else {
                    ops[1] = _op_imm_f32(0.0f);
                }
            } else {
                ops[0] = _op_imm_i32(0);
                ops[1] = _op_imm_f32(0.0f);
            }
            _emit(c, IR_OPCODE_STORE32, NULL, 2, ops);
            return _ssa(c, IR_REG_NONE);
        }

        /* Builtin: __mem_load_bf16(ptr) — load 2 bytes as bf16, convert to f64.
         * BF16 has same exponent as f32 but only 7 mantissa bits.
         * Conversion: load 16 bits, shift left 16 to get f32 bit pattern,
         * then FCVT f32→f64. */
        if (call->callee && strcmp(call->callee, "__mem_load_bf16") == 0) {
            ir_reg_t result = _ssa(c, IR_REG_F64);
            ir_operand_t ops[1];
            if (call->exprs && call->exprs->head) {
                ir_reg_t ptr = _expr(c, call->exprs->head);
                ops[0] = _op_reg(ptr);
            } else {
                ops[0] = _op_imm_i32(0);
            }
            _emit(c, IR_OPCODE_LOAD16, &result, 1, ops);
            return result;
        }

        /* MLX bridge builtins: each calls an extern "C" function of the same name
         * without "__", in examples/gemma4_cpu/legacy/gemma_cpu.cpp (the old
         * MLX bridge implemented them too; examples/gemma4_mlx now declares
         * its bridge with extern fn instead). */

        /* __mlx_matmul(a_ptr, b_ptr, m, k, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__mlx_matmul") == 0) {
            ir_operand_t ops[6];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 5) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[5] = _op_imm_str("mlx_matmul");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 6, ops);
            return result;
        }

        /* __mlx_rmsnorm(x_ptr, w_ptr, n, eps) -> ptr */
        if (call->callee && strcmp(call->callee, "__mlx_rmsnorm") == 0) {
            ir_operand_t ops[5];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[4] = _op_imm_str("mlx_rmsnorm");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 5, ops);
            return result;
        }

        /* __mlx_gelu(x_ptr, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__mlx_gelu") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[2] = _op_imm_str("mlx_gelu");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 3, ops);
            return result;
        }

        /* __mlx_softmax(x_ptr, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__mlx_softmax") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[2] = _op_imm_str("mlx_softmax");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 3, ops);
            return result;
        }

        /* __mlx_add(a_ptr, b_ptr, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__mlx_add") == 0) {
            ir_operand_t ops[4];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[3] = _op_imm_str("mlx_add");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 4, ops);
            return result;
        }

        /* __mlx_mul(a_ptr, b_ptr, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__mlx_mul") == 0) {
            ir_operand_t ops[4];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[3] = _op_imm_str("mlx_mul");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 4, ops);
            return result;
        }

        /* __mlx_argmax(x_ptr, n) -> i64 */
        if (call->callee && strcmp(call->callee, "__mlx_argmax") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[2] = _op_imm_str("mlx_argmax");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 3, ops);
            return result;
        }

        /* __mlx_tanh(x_ptr, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__mlx_tanh") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[2] = _op_imm_str("mlx_tanh");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 3, ops);
            return result;
        }

        /* __mlx_load_bf16(fd, offset, n_elem) -> ptr */
        if (call->callee && strcmp(call->callee, "__mlx_load_bf16") == 0) {
            ir_operand_t ops[4];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[3] = _op_imm_str("mlx_load_bf16");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 4, ops);
            return result;
        }

        /* __mlx_load_model(path_ptr) -> i64 (model handle) */
        if (call->callee && strcmp(call->callee, "__mlx_load_model") == 0) {
            ir_operand_t ops[3];
            if (call->exprs && call->exprs->head) {
                ir_reg_t v = _expr(c, call->exprs->head);
                ops[0] = _op_reg(v);
            } else {
                ops[0] = _op_imm_i32(0);
            }
            ops[1] = _op_imm_str("mlx_load_model");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 2, ops);
            return result;
        }

        /* __mlx_forward(token_id, pos) -> i64 (next token id) */
        if (call->callee && strcmp(call->callee, "__mlx_forward") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[2] = _op_imm_str("mlx_forward");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 3, ops);
            return result;
        }

        /* __mlx_tokenize(text_ptr, n_out_ptr) -> tokens_ptr (malloc'd array of i64) */
        if (call->callee && strcmp(call->callee, "__mlx_tokenize") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[2] = _op_imm_str("mlx_tokenize");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 3, ops);
            return result;
        }

        /* __mlx_detokenize(token_id) -> i64 (writes text to stdout, returns length) */
        if (call->callee && strcmp(call->callee, "__mlx_detokenize") == 0) {
            ir_operand_t ops[3];
            if (call->exprs && call->exprs->head) {
                ir_reg_t v = _expr(c, call->exprs->head);
                ops[0] = _op_reg(v);
            } else {
                ops[0] = _op_imm_i32(0);
            }
            ops[1] = _op_imm_str("mlx_detokenize");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 2, ops);
            return result;
        }

        /* __mlx_reset_context() — clear KV cache for fresh context */
        if (call->callee && strcmp(call->callee, "__mlx_reset_context") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("mlx_reset_context");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }

        /* __mlx_get_model_type() -> i64 (0=E2B, 1=E4B) */
        if (call->callee && strcmp(call->callee, "__mlx_get_model_type") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("mlx_get_model_type");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }

        /* __mlx_read_line(buf, maxlen) -> i64 (length, or -1 on EOF) */
        if (call->callee && strcmp(call->callee, "__mlx_read_line") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("mlx_read_line");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }

        /* __mlx_get_time_ms() -> i64 (current time in milliseconds) */
        if (call->callee && strcmp(call->callee, "__mlx_get_time_ms") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("mlx_get_time_ms");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }

        /* __mlx_terminal_init() — restore terminal to sane state at startup */
        if (call->callee && strcmp(call->callee, "__mlx_terminal_init") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("mlx_terminal_init");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }

        /* __mlx_terminal_restore() — restore terminal on exit */
        if (call->callee && strcmp(call->callee, "__mlx_terminal_restore") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("mlx_terminal_restore");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }

        /* Math builtins: __sqrtf(x) -> f32, __expf(x) -> f32, etc.
         * These call libm functions (linked with -lm). */
        {
            const char *math_fns[] = {
                "__sqrtf", "sqrtf",
                "__expf", "expf",
                "__tanhf", "tanhf",
                "__sinf", "sinf",
                "__cosf", "cosf",
                "__powf", "powf",
                "__logf", "logf",
                "__fabsf", "fabsf",
                NULL, NULL
            };
            for (int mi = 0; math_fns[mi]; mi += 2) {
                if (call->callee && strcmp(call->callee, math_fns[mi]) == 0) {
                    ir_operand_t ops[3];
                    int nargs = 0;
                    if (call->exprs) {
                        expr_t *arg = call->exprs->head;
                        while (arg && nargs < 2) {
                            ir_reg_t v = _expr(c, arg);
                            ops[nargs] = _op_reg(v);
                            nargs++;
                            arg = arg->next;
                        }
                    }
                    ops[nargs] = _op_imm_str(math_fns[mi+1]);
                    ir_reg_t result = _ssa(c, IR_REG_F32);
                    _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
                    return result;
                }
            }
        }

        /* __mlx_disable_echo() — disable terminal echo during generation */
        if (call->callee && strcmp(call->callee, "__mlx_disable_echo") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("mlx_disable_echo");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }

        /* __mlx_restore_echo() — restore terminal echo after generation */
        if (call->callee && strcmp(call->callee, "__mlx_restore_echo") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("mlx_restore_echo");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }


        /* === CPU builtins for alang forward pass === */

        /* __cpu_get_hidden() -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_hidden") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_hidden");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_num_layers() -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_num_layers") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_num_layers");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_num_heads() -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_num_heads") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_num_heads");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_kv_heads() -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_kv_heads") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_kv_heads");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_vocab_size() -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_vocab_size") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_vocab_size");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_ple_dim() -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_ple_dim") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_ple_dim");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_rms_eps() -> f64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_rms_eps") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_rms_eps");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_logit_softcapping() -> f64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_logit_softcapping") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_logit_softcapping");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_embed_scale() -> f64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_embed_scale") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_embed_scale");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_ple_input_scale() -> f64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_ple_input_scale") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_ple_input_scale");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_ple_proj_scale() -> f64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_ple_proj_scale") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_ple_proj_scale");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_embed_ptr() -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_get_embed_ptr") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_embed_ptr");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_ple_embed_ptr() -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_get_ple_embed_ptr") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_ple_embed_ptr");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_ple_proj_ptr() -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_get_ple_proj_ptr") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_ple_proj_ptr");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_ple_norm_ptr() -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_get_ple_norm_ptr") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_ple_norm_ptr");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_norm_ptr() -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_get_norm_ptr") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_norm_ptr");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_lm_head_ptr() -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_get_lm_head_ptr") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("cpu_get_lm_head_ptr");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }
        /* __cpu_get_layer_w_ptr(layer_idx, w_type) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_get_layer_w_ptr") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_get_layer_w_ptr");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_get_layer_scalar(layer_idx) -> f64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_layer_scalar") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_get_layer_scalar");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_get_layer_head_dim(layer_idx) -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_layer_head_dim") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_get_layer_head_dim");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_get_layer_type(layer_idx) -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_layer_type") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_get_layer_type");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_get_layer_inter_size(layer_idx) -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_layer_inter_size") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_get_layer_inter_size");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_get_layer_kv_shared(layer_idx) -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_layer_kv_shared") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_get_layer_kv_shared");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_get_layer_store_full_kv(layer_idx) -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_get_layer_store_full_kv") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_get_layer_store_full_kv");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_mm_t(a_ptr, b_ptr, k, n) -> ptr (matmul with transposed B) */
        if (call->callee && strcmp(call->callee, "__cpu_mm_t") == 0) {
            ir_operand_t ops[5];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_mm_t");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_rmsnorm_f32(x_ptr, w_ptr, n, eps) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_rmsnorm_f32") == 0) {
            ir_operand_t ops[5];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_rmsnorm_f32");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_gelu_f32(x_ptr, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_gelu_f32") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_gelu_f32");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_softmax_f32(x_ptr, n) -> ptr (in-place, returns same ptr) */
        if (call->callee && strcmp(call->callee, "__cpu_softmax_f32") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_softmax_f32");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_argmax_f32(x_ptr, n) -> i64 */
        if (call->callee && strcmp(call->callee, "__cpu_argmax_f32") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_argmax_f32");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_rope_f32(q_ptr, nh, hd, pos, theta, partial) -> void */
        if (call->callee && strcmp(call->callee, "__cpu_rope_f32") == 0) {
            ir_operand_t ops[7];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 6) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_rope_f32");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __trunc_f32(val_f64) -> f64 — convert f64 to f32 and back (simulate f32) */
        if (call->callee && strcmp(call->callee, "__trunc_f32") == 0) {
            ir_reg_t val = _expr(c, call->exprs->head);
            ir_reg_t result = _ssa(c, IR_REG_F64);
            ir_operand_t ops[1];
            ops[0] = _op_reg(val);
            _emit(c, IR_OPCODE_TRUNC_F32, &result, 1, ops);
            return result;
        }
        /* __store_bf16(ptr, val_f64) — truncate f64 to bf16 and store its 2 bytes */
        if (call->callee && strcmp(call->callee, "__store_bf16") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            _emit(c, IR_OPCODE_STORE_BF16, NULL, nargs, ops);
            return _ssa(c, IR_REG_NONE);
        }
        /* __trunc_bf16(val_f64) -> f64 — truncate to bf16 in registers */
        if (call->callee && strcmp(call->callee, "__trunc_bf16") == 0) {
            ir_reg_t val = _expr(c, call->exprs->head);
            ir_reg_t result = _ssa(c, IR_REG_F64);
            ir_operand_t ops[1];
            ops[0] = _op_reg(val);
            _emit(c, IR_OPCODE_TRUNC_BF16, &result, 1, ops);
            return result;
        }
        /* __cpu_to_bf16(val_f64) -> f64 */
        if (call->callee && strcmp(call->callee, "__cpu_to_bf16") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_to_bf16");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_scale_arr(x_ptr, scale_f64, n) -> void */
        if (call->callee && strcmp(call->callee, "__cpu_scale_arr") == 0) {
            ir_operand_t ops[4];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_scale_arr");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_mul_f32(a_ptr, b_ptr, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_mul_f32") == 0) {
            ir_operand_t ops[4];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_mul_f32");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_add_f32(a_ptr, b_ptr, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_add_f32") == 0) {
            ir_operand_t ops[4];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_add_f32");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_tanh_f32(x_ptr, n) -> ptr (in-place) */
        if (call->callee && strcmp(call->callee, "__cpu_tanh_f32") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_tanh_f32");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_copy_f32(src_ptr, n) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_copy_f32") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_copy_f32");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_load_embedding(embed_ptr, token_id, h) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_load_embedding") == 0) {
            ir_operand_t ops[4];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_load_embedding");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }


        /* String helper builtins - return pointer to static C string */
        /* __cpu_str_title() -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_str_title") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_title");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_loading") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_loading");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_ok") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_ok");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_prompt_tokens") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_prompt_tokens");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_output") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_output");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_done") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_done");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_you") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_you");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_gemma") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_gemma");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_quit") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_quit");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_exit") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_exit");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_clear") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_clear");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_bye") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_bye");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_chat") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_chat");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_banner1") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_banner1");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_banner2") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_banner2");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_tok_s") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_tok_s");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_sp") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_sp");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_bracket_open") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_bracket_open");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_bracket_close") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_bracket_close");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_nl") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_nl");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_str_space") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_str_space");
            ir_reg_t r = _ssa(c, IR_REG_PTR); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }


        /* Float constant helpers (return bit-cast i64) */
        if (call->callee && strcmp(call->callee, "__cpu_float_rope_theta_full") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_float_rope_theta_full");
            ir_reg_t r = _ssa(c, IR_REG_I64); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_float_rope_theta_slide") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_float_rope_theta_slide");
            ir_reg_t r = _ssa(c, IR_REG_I64); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_float_p_rot_full") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_float_p_rot_full");
            ir_reg_t r = _ssa(c, IR_REG_I64); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_float_p_rot_slide") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_float_p_rot_slide");
            ir_reg_t r = _ssa(c, IR_REG_I64); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_inv_softcap") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_inv_softcap");
            ir_reg_t r = _ssa(c, IR_REG_I64); _emit(c, IR_OPCODE_CALL, &r, nargs + 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_float_one") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_float_one");
            ir_reg_t r = _ssa(c, IR_REG_I64); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }
        if (call->callee && strcmp(call->callee, "__cpu_float_zero") == 0) {
            ir_operand_t ops[1]; ops[0] = _op_imm_str("cpu_float_zero");
            ir_reg_t r = _ssa(c, IR_REG_I64); _emit(c, IR_OPCODE_CALL, &r, 1, ops); return r;
        }


        /* __cpu_attention(q_buf, kv_k, kv_v, nh, nkv, hd, kv_len, li, max_pos) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_attention") == 0) {
            ir_operand_t ops[10];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 9) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_attention");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }


        /* __cpu_full_attention(x, li, pos, h, nh, nkv, hd, ltype, eps, kv_k, kv_v, max_pos) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_full_attention") == 0) {
            ir_operand_t ops[13];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 6) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_full_attention");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_full_mlp(x, li, h, eps) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_full_mlp") == 0) {
            ir_operand_t ops[5];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_full_mlp");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_full_ple_layer(x, li, h, ple_input, ple_d, eps) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_full_ple_layer") == 0) {
            ir_operand_t ops[7];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_full_ple_layer");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }


        /* __cpu_full_layer(x, li, pos, ple_input, kv_k, kv_v, max_pos) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_full_layer") == 0) {
            ir_operand_t ops[8];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 7) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_full_layer");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_compute_ple(x, token_id) -> ptr */
        if (call->callee && strcmp(call->callee, "__cpu_compute_ple") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_compute_ple");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }
        /* __cpu_compute_logits(x) -> i64 (token id) */
        if (call->callee && strcmp(call->callee, "__cpu_compute_logits") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("cpu_compute_logits");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }


        /* __mlx_run_chat() - run chat loop in C */
        if (call->callee && strcmp(call->callee, "__mlx_run_chat") == 0) {
            ir_operand_t ops[1];
            ops[0] = _op_imm_str("mlx_run_chat");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, 1, ops);
            return result;
        }

        /* __mlx_run_single_prompt(prompt) - run single prompt in C */
        if (call->callee && strcmp(call->callee, "__mlx_run_single_prompt") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("mlx_run_single_prompt");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }

        /* Builtin: __fopen(path, mode) — open file via libc */
        if (call->callee && strcmp(call->callee, "__fopen") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("fopen");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __fclose(fp) — close file */
        if (call->callee && strcmp(call->callee, "__fclose") == 0) {
            ir_operand_t ops[3];
            if (call->exprs && call->exprs->head) {
                ir_reg_t fp = _expr(c, call->exprs->head);
                ops[0] = _op_reg(fp);
            } else {
                ops[0] = _op_imm_i32(0);
            }
            ops[1] = _op_imm_str("fclose");
            _emit(c, IR_OPCODE_CALL, NULL, 2, ops);
            return _ssa(c, IR_REG_NONE);
        }

        /* Builtin: __fseek(fp, offset, whence) — seek in file */
        if (call->callee && strcmp(call->callee, "__fseek") == 0) {
            ir_operand_t ops[4];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("fseek");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }

        /* Builtin: __ftell(fp) — get file position */
        if (call->callee && strcmp(call->callee, "__ftell") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("ftell");
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs + 1, ops);
            return result;
        }

        /* Builtin: __fread(buf, size, count, fp) — read from file */
        if (call->callee && strcmp(call->callee, "__fread") == 0) {
            ir_operand_t ops[5];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("fread");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __fwrite(buf, size, count, fp) — write to file */
        if (call->callee && strcmp(call->callee, "__fwrite") == 0) {
            ir_operand_t ops[5];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("fwrite");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __str_eq(s1, s2) — inline string comparison, return 1 if equal, 0 if not */
        if (call->callee && strcmp(call->callee, "__str_eq") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I32);
            _emit(c, IR_OPCODE_STR_EQ, &result, nargs, ops);
            return result;
        }


        /* Builtin: __syscall(n, a0, a1, a2, a3, a4, a5) — direct OS syscall.
         * On macOS aarch64: x16=n, x0-x5=args, svc #0x80
         * On Linux aarch64: x8=n, x0-x5=args, svc #0
         * Returns result in x0. */
        if (call->callee && strcmp(call->callee, "__syscall") == 0) {
            ir_operand_t ops[8];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 8) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* ===== Socket builtins =====
         * Each __socket_* builtin emits an IR_OPCODE_SYSCALL with the
         * platform-appropriate syscall number as operand 0.
         * target_os: 0=macOS, 1=Linux, 2=FreeBSD
         * target_isa: 0=aarch64, 1=x86-64
         *
         * Syscall number tables (see docs/design/13-network.md):
         *   socket:    macOS=97/0x2000061, Linux_aarch64=198, Linux_x86=41, FreeBSD=97
         *   bind:      macOS=104/0x2000068, Linux_aarch64=200, Linux_x86=49, FreeBSD=104
         *   listen:    macOS=106/0x200006A, Linux_aarch64=201, Linux_x86=50, FreeBSD=106
         *   accept:    macOS=30/0x200001E, Linux_aarch64=202, Linux_x86=43, FreeBSD=30
         *   connect:   macOS=98/0x2000062, Linux_aarch64=203, Linux_x86=42, FreeBSD=98
         *   send:      sendto everywhere: macOS=133/0x2000085, Linux_aarch64=206, Linux_x86=44, FreeBSD=133
         *   recv:      recvfrom everywhere: macOS=29/0x200001D, Linux_aarch64=207, Linux_x86=45, FreeBSD=29
         *   setsockopt: macOS=105/0x2000069, Linux_aarch64=208, Linux_x86=54, FreeBSD=105
         *   getsockopt: macOS=118/0x2000076, Linux_aarch64=209, Linux_x86=55, FreeBSD=118
         *   close:     same as SC_CLOSE (already handled by __syscall)
         */

        /* Helper: resolve socket syscall number for the target platform.
         * Returns the syscall number, or -1 if unknown. */
#define _SC_SOCKET    0
#define _SC_BIND      1
#define _SC_LISTEN    2
#define _SC_ACCEPT    3
#define _SC_CONNECT   4
#define _SC_SEND      5
#define _SC_RECV      6
#define _SC_SETSOCKOPT 7
#define _SC_GETSOCKOPT 8

        /* Builtin: __socket_create(domain, type, protocol) -> fd */
        if (call->callee && strcmp(call->callee, "__socket_create") == 0) {
            int64_t sc_num;
            if (c->target_os == 0) { /* macOS */
                sc_num = (c->target_isa == 1) ? 0x2000061 : 97;
            } else if (c->target_os == 1) { /* Linux */
                sc_num = (c->target_isa == 1) ? 41 : 198;
            } else { /* FreeBSD */
                sc_num = 97;
            }
            ir_operand_t ops[4];
            ops[0] = _op_imm_i64(sc_num);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __socket_bind(fd, addr_ptr, addr_len) -> 0 or -errno */
        if (call->callee && strcmp(call->callee, "__socket_bind") == 0) {
            int64_t sc_num;
            if (c->target_os == 0) {
                sc_num = (c->target_isa == 1) ? 0x2000068 : 104;
            } else if (c->target_os == 1) {
                sc_num = (c->target_isa == 1) ? 49 : 200;
            } else {
                sc_num = 104;
            }
            ir_operand_t ops[4];
            ops[0] = _op_imm_i64(sc_num);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __socket_listen(fd, backlog) -> 0 or -errno */
        if (call->callee && strcmp(call->callee, "__socket_listen") == 0) {
            int64_t sc_num;
            if (c->target_os == 0) {
                sc_num = (c->target_isa == 1) ? 0x200006A : 106;
            } else if (c->target_os == 1) {
                sc_num = (c->target_isa == 1) ? 50 : 201;
            } else {
                sc_num = 106;
            }
            ir_operand_t ops[3];
            ops[0] = _op_imm_i64(sc_num);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __socket_accept(fd) -> client_fd or -errno */
        if (call->callee && strcmp(call->callee, "__socket_accept") == 0) {
            int64_t sc_num;
            if (c->target_os == 0) {
                sc_num = (c->target_isa == 1) ? 0x200001E : 30;
            } else if (c->target_os == 1) {
                sc_num = (c->target_isa == 1) ? 43 : 202;
            } else {
                sc_num = 30;
            }
            /* accept(fd, NULL, NULL) — we pass addr/len as 0 */
            ir_operand_t ops[4];
            ops[0] = _op_imm_i64(sc_num);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            /* Pad with NULL addr and len if not provided */
            while (nargs < 3) {
                ops[nargs] = _op_imm_i64(0);
                nargs++;
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __socket_connect(fd, addr_ptr, addr_len) -> 0 or -errno */
        if (call->callee && strcmp(call->callee, "__socket_connect") == 0) {
            int64_t sc_num;
            if (c->target_os == 0) {
                sc_num = (c->target_isa == 1) ? 0x2000062 : 98;
            } else if (c->target_os == 1) {
                sc_num = (c->target_isa == 1) ? 42 : 203;
            } else {
                sc_num = 98;
            }
            ir_operand_t ops[4];
            ops[0] = _op_imm_i64(sc_num);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __socket_send(fd, buf_ptr, len, flags) -> bytes sent or -errno
         * On macOS: send(fd, buf, len, flags)
         * On Linux/FreeBSD: sendto(fd, buf, len, flags, NULL, 0) */
        if (call->callee && strcmp(call->callee, "__socket_send") == 0) {
            int64_t sc_num;
            /* There is no plain send syscall on any target: use
             * sendto(fd, buf, len, flags, NULL, 0).  macOS 9 is link(). */
            int needs_sendto = 1;
            if (c->target_os == 0) {
                sc_num = (c->target_isa == 1) ? 0x2000085 : 133; /* sendto */
            } else if (c->target_os == 1) {
                sc_num = (c->target_isa == 1) ? 44 : 206; /* sendto */
            } else {
                sc_num = 133; /* FreeBSD sendto (4 is write) */
            }
            ir_operand_t ops[7];
            ops[0] = _op_imm_i64(sc_num);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 5) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            if (needs_sendto) {
                /* Pad with NULL dest_addr (0) and dest_len (0) for sendto:
                 * operand 0 is the syscall number, so six arguments end at
                 * index 6. */
                while (nargs < 7) {
                    ops[nargs] = _op_imm_i64(0);
                    nargs++;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __socket_recv(fd, buf_ptr, len, flags) -> bytes recv or -errno
         * On macOS: recv(fd, buf, len, flags)
         * On Linux/FreeBSD: recvfrom(fd, buf, len, flags, NULL, NULL) */
        if (call->callee && strcmp(call->callee, "__socket_recv") == 0) {
            int64_t sc_num;
            /* There is no plain recv syscall on any target: use
             * recvfrom(fd, buf, len, flags, NULL, NULL).  macOS 25 is
             * geteuid(). */
            int needs_recvfrom = 1;
            if (c->target_os == 0) {
                sc_num = (c->target_isa == 1) ? 0x200001D : 29; /* recvfrom */
            } else if (c->target_os == 1) {
                sc_num = (c->target_isa == 1) ? 45 : 207; /* recvfrom */
            } else {
                sc_num = 29; /* FreeBSD recvfrom */
            }
            ir_operand_t ops[7];
            ops[0] = _op_imm_i64(sc_num);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 5) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            if (needs_recvfrom) {
                /* Pad with NULL src_addr (0) and src_len (0) for recvfrom:
                 * operand 0 is the syscall number, so six arguments end at
                 * index 6. */
                while (nargs < 7) {
                    ops[nargs] = _op_imm_i64(0);
                    nargs++;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __socket_setsockopt(fd, level, optname, val_ptr, val_len) -> 0 or -errno */
        if (call->callee && strcmp(call->callee, "__socket_setsockopt") == 0) {
            int64_t sc_num;
            if (c->target_os == 0) {
                sc_num = (c->target_isa == 1) ? 0x2000069 : 105;
            } else if (c->target_os == 1) {
                sc_num = (c->target_isa == 1) ? 54 : 208;
            } else {
                sc_num = 105;
            }
            ir_operand_t ops[6];
            ops[0] = _op_imm_i64(sc_num);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 6) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __socket_getsockopt(fd, level, optname, val_ptr, val_len_ptr) -> 0 or -errno */
        if (call->callee && strcmp(call->callee, "__socket_getsockopt") == 0) {
            int64_t sc_num;
            if (c->target_os == 0) {
                sc_num = (c->target_isa == 1) ? 0x2000076 : 118;
            } else if (c->target_os == 1) {
                sc_num = (c->target_isa == 1) ? 55 : 209;
            } else {
                sc_num = 118;
            }
            ir_operand_t ops[6];
            ops[0] = _op_imm_i64(sc_num);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 6) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }

        /* ===== Non-blocking I/O builtins (Phase 4) ===== */

        /* Builtin: __fcntl_set_nonblock(fd) -> 0 or -errno
         * Sets O_NONBLOCK on a file descriptor via two fcntl calls:
         * 1. fcntl(fd, F_GETFL=3, 0) -> get current flags
         * 2. fcntl(fd, F_SETFL=4, flags | O_NONBLOCK) -> set non-blocking
         *
         * fcntl syscall numbers:
         *   macOS aarch64: 92, macOS x86-64: 0x200005C
         *   Linux aarch64: 25, Linux x86-64: 72
         *   FreeBSD: 92
         *
         * O_NONBLOCK values:
         *   macOS: 0x4, Linux: 0x800, FreeBSD: 0x4
         *   (0x80 is O_SYNC on macOS and FreeBSD)
         */
        if (call->callee && strcmp(call->callee, "__fcntl_set_nonblock") == 0) {
            int64_t fcntl_sc;
            int64_t o_nonblock;
            if (c->target_os == 0) { /* macOS */
                fcntl_sc = (c->target_isa == 1) ? 0x200005C : 92;
                o_nonblock = 0x4;
            } else if (c->target_os == 1) { /* Linux */
                fcntl_sc = (c->target_isa == 1) ? 72 : 25;
                o_nonblock = 0x800;
            } else { /* FreeBSD */
                fcntl_sc = 92;
                o_nonblock = 0x4;
            }

            /* Get fd from argument */
            ir_reg_t fd_reg = _ssa(c, IR_REG_I64);
            if (call->exprs && call->exprs->head) {
                fd_reg = _expr(c, call->exprs->head);
            }

            /* Step 1: flags = fcntl(fd, F_GETFL, 0) */
            ir_operand_t ops1[3];
            ops1[0] = _op_imm_i64(fcntl_sc);
            ops1[1] = _op_reg(fd_reg);
            ops1[2] = _op_imm_i32(3);  /* F_GETFL */
            ir_reg_t flags = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &flags, 3, ops1);

            /* Step 2: fcntl(fd, F_SETFL, flags | O_NONBLOCK) */
            ir_operand_t ops2[4];
            ops2[0] = _op_imm_i64(fcntl_sc);
            ops2[1] = _op_reg(fd_reg);
            ops2[2] = _op_imm_i32(4);  /* F_SETFL */
            /* flags | O_NONBLOCK — we emit this as a separate OR instruction */
            ir_reg_t new_flags = _ssa(c, IR_REG_I64);
            ir_operand_t or_ops[2];
            or_ops[0] = _op_reg(flags);
            or_ops[1] = _op_imm_i64(o_nonblock);
            _emit(c, IR_OPCODE_OR, &new_flags, 2, or_ops);
            ops2[3] = _op_reg(new_flags);
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, 4, ops2);
            return result;
        }

        /* Builtin: __poll(fds_ptr, nfds, timeout) -> ready count or -errno
         * poll() syscall numbers:
         *   macOS aarch64: 230, macOS x86-64: 0x20000E6
         *   Linux aarch64: 73, Linux x86-64: 7
         *   FreeBSD: 209
         */
        if (call->callee && strcmp(call->callee, "__poll") == 0) {
            int64_t poll_sc;
            if (c->target_os == 0) { /* macOS */
                poll_sc = (c->target_isa == 1) ? 0x20000E6 : 230;
            } else if (c->target_os == 1) { /* Linux */
                poll_sc = (c->target_isa == 1) ? 7 : 73;
            } else { /* FreeBSD */
                poll_sc = 209;
            }
            ir_operand_t ops[4];
            ops[0] = _op_imm_i64(poll_sc);
            int nargs = 1;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 4) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_SYSCALL, &result, nargs, ops);
            return result;
        }


        /* Builtin: __prefetch(ptr) — prefetch cache line at address */
        if (call->callee && strcmp(call->callee, "__prefetch") == 0) {
            ir_operand_t ops[1];
            if (call->exprs && call->exprs->head) {
                ir_reg_t v = _expr(c, call->exprs->head);
                ops[0] = _op_reg(v);
            } else {
                ops[0] = _op_imm_i64(0);
            }
            _emit(c, IR_OPCODE_PREFETCH, NULL, 1, ops);
            return _ssa(c, IR_REG_NONE);
        }

        /* Builtin: __region_create(size) — create bump allocator region */
        if (call->callee && strcmp(call->callee, "__region_create") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs && call->exprs->head) {
                ir_reg_t v = _expr(c, call->exprs->head);
                ops[nargs] = _op_reg(v);
            } else {
                ops[nargs] = _op_imm_i64(0);
            }
            nargs++;
            ops[nargs] = _op_imm_str("__region_create");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __region_alloc(region, size) — bump-allocate from region */
        if (call->callee && strcmp(call->callee, "__region_alloc") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("__region_alloc");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __region_reset(region) — reset region (O(1) free all) */
        if (call->callee && strcmp(call->callee, "__region_reset") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs && call->exprs->head) {
                ir_reg_t v = _expr(c, call->exprs->head);
                ops[nargs] = _op_reg(v);
            } else {
                ops[nargs] = _op_imm_i64(0);
            }
            nargs++;
            ops[nargs] = _op_imm_str("__region_reset");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __region_destroy(region) — free region memory */
        if (call->callee && strcmp(call->callee, "__region_destroy") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs && call->exprs->head) {
                ir_reg_t v = _expr(c, call->exprs->head);
                ops[nargs] = _op_reg(v);
            } else {
                ops[nargs] = _op_imm_i64(0);
            }
            nargs++;
            ops[nargs] = _op_imm_str("__region_destroy");
            nargs++;
            _emit(c, IR_OPCODE_CALL, NULL, nargs, ops);
            return _ssa(c, IR_REG_NONE);
        }

        /* Builtin: __slab_create(size, count, align) — create fixed-size pool */
        if (call->callee && strcmp(call->callee, "__slab_create") == 0) {
            ir_operand_t ops[4];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 3) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("__slab_create");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __slab_alloc(pool) — allocate from pool (O(1)) */
        if (call->callee && strcmp(call->callee, "__slab_alloc") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs && call->exprs->head) {
                ir_reg_t v = _expr(c, call->exprs->head);
                ops[nargs] = _op_reg(v);
            } else {
                ops[nargs] = _op_imm_i64(0);
            }
            nargs++;
            ops[nargs] = _op_imm_str("__slab_alloc");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __slab_free(pool, ptr) — return to pool (O(1)) */
        if (call->callee && strcmp(call->callee, "__slab_free") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("__slab_free");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __slab_destroy(pool) — free pool memory */
        if (call->callee && strcmp(call->callee, "__slab_destroy") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs && call->exprs->head) {
                ir_reg_t v = _expr(c, call->exprs->head);
                ops[nargs] = _op_reg(v);
            } else {
                ops[nargs] = _op_imm_i64(0);
            }
            nargs++;
            ops[nargs] = _op_imm_str("__slab_destroy");
            nargs++;
            _emit(c, IR_OPCODE_CALL, NULL, nargs, ops);
            return _ssa(c, IR_REG_NONE);
        }

        /* Builtin: __str_len(s) — return length of null-terminated string */
        if (call->callee && strcmp(call->callee, "__str_len") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs && call->exprs->head) {
                ir_reg_t v = _expr(c, call->exprs->head);
                ops[nargs] = _op_reg(v);
                nargs++;
            }
            ops[nargs] = _op_imm_str("strlen");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __str_copy(dst, src) — copy string (including null terminator) */
        if (call->callee && strcmp(call->callee, "__str_copy") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                while (arg && nargs < 2) {
                    ir_reg_t v = _expr(c, arg);
                    ops[nargs] = _op_reg(v);
                    nargs++;
                    arg = arg->next;
                }
            }
            ops[nargs] = _op_imm_str("strcpy");
            nargs++;
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __print_str(s) — write string to stdout (no newline) */
        if (call->callee && strcmp(call->callee, "__print_str") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            ir_reg_t s_val = _ssa(c, IR_REG_PTR);
            if (call->exprs && call->exprs->head) {
                s_val = _expr(c, call->exprs->head);
            }
            /* Call __rt_print_str(s) — non-variadic wrapper */
            ops[0] = _op_reg(s_val);
            ops[1] = _op_imm_str("__rt_print_str");
            nargs = 2;
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __print_str_ln(s) — write string + newline to stdout */
        if (call->callee && strcmp(call->callee, "__print_str_ln") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            ir_reg_t s_val = _ssa(c, IR_REG_PTR);
            if (call->exprs && call->exprs->head) {
                s_val = _expr(c, call->exprs->head);
            }
            /* Call __rt_print_str_ln(s) — non-variadic wrapper */
            ops[0] = _op_reg(s_val);
            ops[1] = _op_imm_str("__rt_print_str_ln");
            nargs = 2;
            ir_reg_t result = _ssa(c, IR_REG_I64);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __str_fmt_int(n) — format integer as decimal string */
        if (call->callee && strcmp(call->callee, "__str_fmt_int") == 0) {
            ir_operand_t ops[3];
            int nargs = 0;
            ir_reg_t n_val = _ssa(c, IR_REG_I64);
            if (call->exprs && call->exprs->head) {
                n_val = _expr(c, call->exprs->head);
            }
            /* Call __rt_str_fmt_int(n) — non-variadic wrapper */
            ops[0] = _op_reg(n_val);
            ops[1] = _op_imm_str("__rt_str_fmt_int");
            nargs = 2;
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
            return result;
        }

        /* Builtin: __str_cat(s1, s2) — concatenate two strings */
        if (call->callee && strcmp(call->callee, "__str_cat") == 0) {
            ir_operand_t ops[3];
            ir_reg_t s1_val = _ssa(c, IR_REG_PTR);
            ir_reg_t s2_val = _ssa(c, IR_REG_PTR);
            if (call->exprs) {
                expr_t *arg = call->exprs->head;
                if (arg) { s1_val = _expr(c, arg); arg = arg->next; }
                if (arg) { s2_val = _expr(c, arg); }
            }
            /* Call __rt_str_cat(s1, s2) — non-variadic wrapper */
            ops[0] = _op_reg(s1_val);
            ops[1] = _op_reg(s2_val);
            ops[2] = _op_imm_str("__rt_str_cat");
            ir_reg_t result = _ssa(c, IR_REG_PTR);
            _emit(c, IR_OPCODE_CALL, &result, 3, ops);
            return result;
        }

        /* Regular function call */
        /* Evaluate arguments and collect as operands.
         * Struct arguments are expanded into multiple field registers. */
        ir_operand_t ops[IR_MAX_OPERANDS];
        int nargs = 0;
        if (call->exprs) {
            expr_t *arg = call->exprs->head;
            while (arg && nargs < IR_MAX_OPERANDS - 1) {
                /* print("text") and println("text"): the text itself is
                 * the operand, which is what the backends print as a
                 * string.  As a register it is a number to them, and they
                 * printed the address of the text: the optimizer used to
                 * fold the string constant into the call, and stopped
                 * when string constants also became the addresses of
                 * globals. */
                if (arg->type == EXPR_LITERAL && arg->u.lit &&
                    arg->u.lit->type == LIT_STRING && call->callee &&
                    (strcmp(call->callee, "print") == 0 ||
                     strcmp(call->callee, "println") == 0)) {
                    ops[nargs] = _op_imm_str(arg->u.lit->u.s ? arg->u.lit->u.s : "");
                    nargs++;
                    arg = arg->next;
                    continue;
                }
                ir_reg_t argval = _expr(c, arg);
                /* Check if this is a struct argument that needs expansion */
                if (arg->type == EXPR_ID) {
                    cvar_t *v = _scope_lookup(c->scope, arg->u.id);
                    if (v && v->type_name) {
                        struct_desc_t *sd = _find_struct(c, v->type_name);
                        if (sd && sd->nfields > 1) {
                            /* Expand struct into field registers */
                            for (int fi = 0; fi < sd->nfields &&
                                 nargs < IR_MAX_OPERANDS - 1; fi++) {
                                ir_reg_t field_reg;
                                ir_reg_init(&field_reg, sd->fields[fi].type, NULL);
                                char buf[64];
                                snprintf(buf, sizeof(buf), "%%%d",
                                         v->ssa_id + fi);
                                field_reg.id = strdup(buf);
                                ops[nargs] = _op_reg(field_reg);
                                nargs++;
                            }
                            arg = arg->next;
                            continue;
                        }
                    }
                }
                ops[nargs] = _op_reg(argval);
                nargs++;
                arg = arg->next;
            }
        }
        /* Add callee name as last operand */
        ops[nargs] = _op_imm_str(call->callee);
        nargs++;
        /* Emit call instruction: result = call @callee %arg0 %arg1 ...
         * Check if the function returns a float type */
        ir_reg_type_t ret_type = IR_REG_I64;
        for (int fi = 0; fi < c->nfunc_names; fi++) {
            if (strcmp(c->func_names[fi], call->callee) == 0) {
                if (c->func_ret_is_float[fi]) {
                    ret_type = IR_REG_F64;
                }
                break;
            }
        }
        ir_reg_t result = _ssa(c, ret_type);
        _emit(c, IR_OPCODE_CALL, &result, nargs, ops);
        return result;
    }

    case EXPR_IF: {
        if_t *ife = &e->u.ife;
        _cond_check(c, ife->cond);
        ir_reg_t cond = _expr(c, ife->cond);
        /* Emit conditional branch */
        char then_label[64], else_label[64], end_label[64];
        snprintf(then_label, sizeof(then_label), "$if_then_%d",
                 c->fn->ssa_counter);
        snprintf(else_label, sizeof(else_label), "$if_else_%d",
                 c->fn->ssa_counter);
        snprintf(end_label, sizeof(end_label), "$if_end_%d",
                 c->fn->ssa_counter);

        ir_operand_t br_ops[3];
        br_ops[0] = _op_reg(cond);
        br_ops[1] = _op_label(then_label);
        br_ops[2] = _op_label(ife->belse ? else_label : end_label);
        _emit(c, IR_OPCODE_BR_COND, NULL, 3, br_ops);

        /* Then block */
        _fnb_add_block(c->fn, then_label);
        if (ife->bif) _inner_block(c, ife->bif);
        ir_operand_t br_op = _op_label(end_label);
        _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

        /* Else block */
        if (ife->belse) {
            _fnb_add_block(c->fn, else_label);
            _inner_block(c, ife->belse);
            br_op = _op_label(end_label);
            _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);
        }

        /* End block */
        _fnb_add_block(c->fn, end_label);
        return _ssa(c, IR_REG_NONE);
    }

    case EXPR_MATCH: {
        match_t *m = &e->u.match;
        ir_reg_t cond = _expr(c, m->cond);
        int match_id = c->fn->ssa_counter;

        char end_label[64];
        snprintf(end_label, sizeof(end_label), "$match_end_%d", match_id);

        /* Compile each arm as a compare-and-branch */
        match_arm_t *arm = m->block->head;
        int arm_idx = 0;
        while (arm) {
            char arm_label[64], next_label[64];
            snprintf(arm_label, sizeof(arm_label), "$match_arm_%d_%d",
                     match_id, arm_idx);
            snprintf(next_label, sizeof(next_label), "$match_next_%d_%d",
                     match_id, arm_idx);

            /* Check if pattern is an enum variant (unit or tuple) */
            int variant_idx = -1;
            const char *bind_var = NULL;  /* variable to bind data to */

            if (arm->pattern && arm->pattern->type == EXPR_ID) {
                /* Unit variant: Some, None, etc. */
                _find_variant(c, arm->pattern->u.id, &variant_idx);
            } else if (arm->pattern && arm->pattern->type == EXPR_CALL) {
                /* Tuple variant: Some(x) — pattern is EXPR_CALL */
                call_t *pcall = arm->pattern->u.call;
                if (pcall->callee) {
                    _find_variant(c, pcall->callee, &variant_idx);
                    /* Get the binding variable name */
                    if (pcall->exprs && pcall->exprs->head &&
                        pcall->exprs->head->type == EXPR_ID) {
                        bind_var = pcall->exprs->head->u.id;
                    }
                }
            }

            if (variant_idx >= 0) {
                /* Enum variant match: check_variant %cond, variant_idx */
                ir_reg_t cmp_result = _ssa(c, IR_REG_BOOL);
                ir_operand_t cv_ops[2];
                cv_ops[0] = _op_reg(cond);
                cv_ops[1] = _op_imm_i32(variant_idx);
                _emit(c, IR_OPCODE_CHECK_VARIANT, &cmp_result, 2, cv_ops);

                /* br_cond %cmp, $arm, $next */
                ir_operand_t br_ops[3];
                br_ops[0] = _op_reg(cmp_result);
                br_ops[1] = _op_label(arm_label);
                br_ops[2] = _op_label(next_label);
                _emit(c, IR_OPCODE_BR_COND, NULL, 3, br_ops);

                /* Arm body block */
                _fnb_add_block(c->fn, arm_label);

                /* If tuple variant, extract data and bind variable */
                if (bind_var) {
                    /* Extract field 0 from the enum value */
                    ir_reg_t extracted = _ssa(c, IR_REG_I64);
                    ir_operand_t ex_ops[2];
                    ex_ops[0] = _op_reg(cond);
                    ex_ops[1] = _op_imm_i32(0);  /* field index 0 */
                    _emit(c, IR_OPCODE_EXTRACT_VARIANT, &extracted, 2, ex_ops);

                    /* Bind the extracted value to the variable name */
                    char buf[64];
                    snprintf(buf, sizeof(buf), "%%%d",
                             c->fn->ssa_counter - 1);
                    _scope_bind(c->scope, bind_var, IR_REG_I64,
                                c->fn->ssa_counter - 1, NULL);
                }

                if (arm->block) _inner_block(c, arm->block);
                ir_operand_t end_br = _op_label(end_label);
                _emit(c, IR_OPCODE_BR, NULL, 1, &end_br);
            } else {
                /* Default arm: unconditional branch to arm */
                ir_operand_t br_op = _op_label(arm_label);
                _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

                /* Arm body block */
                _fnb_add_block(c->fn, arm_label);
                if (arm->block) _inner_block(c, arm->block);
                ir_operand_t end_br = _op_label(end_label);
                _emit(c, IR_OPCODE_BR, NULL, 1, &end_br);
            }

            /* Next arm check block */
            _fnb_add_block(c->fn, next_label);

            arm = arm->next;
            arm_idx++;
        }

        /* End block */
        _fnb_add_block(c->fn, end_label);
        return _ssa(c, IR_REG_NONE);
    }

    case EXPR_YIELD: {
        yield_t *y = e->u.yield_expr;
        ir_reg_t val;
        if (y->expr) {
            val = _expr(c, y->expr);
        } else {
            val = _ssa(c, IR_REG_NONE);
        }

        if (c->fn->is_coro) {
            /* In a coroutine, yield is a suspension point:
             * 1. Emit YIELD (send value to output port)
             * 2. Set state to next resume point
             * 3. Return Poll::Pending (ret 0)
             * 4. Create a new block for the resume point
             */
            ir_operand_t ops[3];
            if (y->port) {
                ops[0] = _op_imm_str(y->port);
            } else {
                ops[0] = _op_imm_str("out");
            }
            ops[1] = _op_reg(val);
            _emit(c, IR_OPCODE_YIELD, NULL, 2, ops);

            /* Return Pending (0) */
            ir_operand_t ret_op = _op_imm_i32(0);
            _emit(c, IR_OPCODE_RET, NULL, 1, &ret_op);

            /* Create resume block */
            char resume_label[64];
            snprintf(resume_label, sizeof(resume_label), "S%d_resume_%d",
                     c->fn->state_counter, c->fn->nstates);
            c->fn->state_counter++;
            strncpy(c->fn->dispatch_labels[c->fn->nstates], resume_label, 63);
            c->fn->nstates++;
            _fnb_add_block(c->fn, resume_label);
        } else {
            /* In a regular function, yield is just a send */
            ir_operand_t ops[3];
            if (y->port) {
                ops[0] = _op_imm_str(y->port);
            } else {
                ops[0] = _op_imm_str("out");
            }
            ops[1] = _op_reg(val);
            _emit(c, IR_OPCODE_YIELD, NULL, 2, ops);
        }
        return val;
    }

    case EXPR_CAST: {
        cast_t *cast = e->u.cast;
        ir_reg_t val = _expr(c, cast->expr);
        ir_reg_type_t target = _type2reg(cast->type);
        ir_reg_t result = _ssa(c, target);
        ir_operand_t ops[1];
        ops[0] = _op_reg(val);
        _emit(c, IR_OPCODE_CAST, &result, 1, ops);
        return result;
    }

    case EXPR_BLOCK: {
        scope_t *child = _scope_new(c->scope);
        c->scope = child;
        ir_reg_t result;
        ir_reg_init(&result, IR_REG_NONE, NULL);
        if (e->u.block) {
            _inner_block(c, e->u.block);
        }
        c->scope = child->parent;
        _scope_free(child);
        return result;
    }

    case EXPR_LET: {
        /* let binding as expression — same as EXPR_DECL */
        decl_t *d = e->u.decl;
        ir_reg_type_t rtype = _type2reg(d->type);
        ir_reg_t result = _ssa(c, rtype);
        const char *tname = NULL;
        int infers_bool = _let_infers_bool(c, d);
        if (d->type && (d->type->type == TYPE_STRUCT || d->type->type == TYPE_ID)) {
            tname = d->type->id;
        }
        _scope_bind(c->scope, d->id, rtype, c->fn->ssa_counter - 1, tname);
        if (infers_bool) _mark_bool(c, d->id);

        if (d->init) {
            ir_reg_t init_val = _expr(c, d->init);
            ir_operand_t ops[3];
            ops[0] = _op_reg(init_val);
            ops[1] = _op_reg(result);
            _emit(c, IR_OPCODE_MOV, NULL, 2, ops);
        }
        return result;
    }

    case EXPR_MEMBER: {
        member_t *mem = &e->u.mem;
        ir_reg_t obj = _expr(c, mem->e);
        /* Resolve field index from struct type */
        int field_idx = 0;
        ir_reg_type_t field_type = IR_REG_I64;
        if (mem->e->type == EXPR_ID) {
            cvar_t *v = _scope_lookup(c->scope, mem->e->u.id);
            if (v && v->type_name) {
                struct_desc_t *sd = _find_struct(c, v->type_name);
                if (sd) {
                    field_idx = _find_field(sd, mem->id);
                    if (field_idx < 0) field_idx = 0;
                    field_type = sd->fields[field_idx].type;
                }
            }
        }
        ir_reg_t result = _ssa(c, field_type);
        ir_operand_t ops[3];
        ops[0] = _op_reg(obj);
        ops[1] = _op_imm_i32(field_idx);
        _emit(c, IR_OPCODE_GET_FIELD, &result, 2, ops);
        return result;
    }

    case EXPR_REF: {
        ref_t *ref = e->u.ref;
        ir_reg_t arr = _expr(c, ref->var);
        ir_reg_t idx = _expr(c, ref->arg);
        ir_reg_t result = _ssa(c, arr.type);
        ir_operand_t ops[3];
        ops[0] = _op_reg(arr);
        ops[1] = _op_reg(idx);
        _emit(c, IR_OPCODE_GET_ELEM, &result, 2, ops);
        return result;
    }

    case EXPR_RANGE:
        /* FIXME: ranges not yet supported */
        return _ssa(c, IR_REG_NONE);

    case EXPR_LIST:
        if (e->u.list && e->u.list->head) {
            return _expr(c, e->u.list->head);
        }
        return _ssa(c, IR_REG_NONE);

    default:
        return _ssa(c, IR_REG_NONE);
    }
}

/*======================================================================
 * Statement compilation
 *======================================================================*/

/*
 * _stmt — compile an AST statement to DFIR instructions.
 *
 * Handles all statement forms:
 *
 *   • STMT_LET       — variable declaration.  For struct types, allocates
 *                      one SSA register per field and initializes each to
 *                      CONST 0 (avoiding MOV, which copy propagation would
 *                      fold).  For non-struct types with an initializer,
 *                      binds the variable directly to the init value's SSA
 *                      id (again avoiding MOV — important for enum values
 *                      whose data occupies consecutive registers).
 *   • STMT_REASSIGN  — reassignment to a variable (MOV), struct field
 *                      (SET_FIELD), or other target.
 *   • STMT_EXPR      — expression statement (evaluate and discard).
 *   • STMT_RETURN    — emit RET with optional return value.
 *   • STMT_WHILE     — while loop: creates cond/body/end blocks with
 *                      BR_COND.  Pushes loop context for break/continue.
 *   • STMT_FOR       — range-based for loop (for x in start..end):
 *                      creates a counter, cond/body/inc/end blocks,
 *                      binds the loop variable to the counter SSA id,
 *                      and emits increment + counter update via MOV.
 *   • STMT_LOOP      — infinite loop with break/continue support.
 *   • STMT_BREAK     — unconditional branch to the current loop's break
 *                      label (from the loop context stack).
 *   • STMT_CONTINUE  — unconditional branch to the current loop's
 *                      continue label.
 *   • STMT_BLOCK     — scoped block: creates a child scope, compiles
 *                      inner statements, then restores parent scope.
 *
 * Parameters:
 *   c    — compiler state.
 *   stmt — AST statement node.
 *
 * Returns: void (results are emitted as instructions, not returned).
 */
static void
_stmt(dfir_compiler_t *c, stmt_t *stmt)
{
    if (!stmt || c->error) return;

    switch (stmt->type) {
    case STMT_LET: {
        decl_t *d = stmt->u.let_decl;
        ir_reg_type_t rtype = _type2reg(d->type);
        const char *tname = NULL;
        int infers_bool = _let_infers_bool(c, d);
        if (d->type && (d->type->type == TYPE_STRUCT || d->type->type == TYPE_ID)) {
            tname = d->type->id;
        }

        /* For struct types, allocate SSA registers for each field */
        struct_desc_t *sd = NULL;
        if (tname) {
            sd = _find_struct(c, tname);
        }
        if (sd && sd->nfields > 0) {
            /* Allocate one SSA register per field */
            (void)_ssa(c, sd->fields[0].type);
            int base_ssa = c->fn->ssa_counter - 1;
            /* Allocate remaining field registers */
            for (int i = 1; i < sd->nfields; i++) {
                ir_reg_t freg = _ssa(c, sd->fields[i].type);
                (void)freg;
            }
            _scope_bind(c->scope, d->id, rtype, base_ssa, tname);

            /* For struct types: emit CONST 0 directly to each field register.
             * This avoids MOV which copy propagation would fold. */
            for (int i = 0; i < sd->nfields; i++) {
                char buf[64];
                snprintf(buf, sizeof(buf), "%%%d", base_ssa + i);
                ir_reg_t freg;
                ir_reg_init(&freg, sd->fields[i].type, buf);
                ir_operand_t zero_op = _op_imm_i32(0);
                _emit(c, IR_OPCODE_CONST, &freg, 1, &zero_op);
            }
            /* If there's an initializer, evaluate it but discard result */
            if (d->init) {
                (void)_expr(c, d->init);
            }
        } else {
            if (d->init) {
                ir_reg_t init_val = _expr(c, d->init);
                /* If type conversion needed (int <-> float), emit CAST */
                int src_is_float = (init_val.type == IR_REG_F32 || init_val.type == IR_REG_F64);
                /* A let without a type whose value is a float is a float:
                 * it used to be an integer, so `let w = f()` and
                 * `let w = 2.5` dropped the fraction. */
                if (!d->type && src_is_float) rtype = IR_REG_F64;
                int dst_is_float = (rtype == IR_REG_F32 || rtype == IR_REG_F64);
                if (src_is_float != dst_is_float) {
                    ir_reg_t cast_result = _ssa(c, rtype);
                    ir_operand_t cops[1];
                    cops[0] = _op_reg(init_val);
                    _emit(c, IR_OPCODE_CAST, &cast_result, 1, cops);
                    init_val = cast_result;
                }
                /* Create a new SSA register and emit MOV to copy the value.
                 * This prevents the copy propagation bug where 'let X = Y'
                 * followed by 'mut X = ...' would also modify Y.
                 * The MOV creates a separate SSA register for X, so
                 * modifications to X don't affect Y. */
                ir_reg_t new_reg = _ssa(c, rtype);
                ir_operand_t mov_ops[2];
                mov_ops[0] = _op_reg(init_val);
                mov_ops[1] = _op_reg(new_reg);
                _emit(c, IR_OPCODE_MOV, NULL, 2, mov_ops);
                _scope_bind(c->scope, d->id, rtype,
                            atoi(new_reg.id + 1), tname);
                if (infers_bool) _mark_bool(c, d->id);
            } else {
                (void)_ssa(c, rtype);
                _scope_bind(c->scope, d->id, rtype,
                            c->fn->ssa_counter - 1, tname);
            }
        }
        break;
    }

    case STMT_REASSIGN: {
        op_t *op = stmt->u.reassign;
        if (op->e0->type == EXPR_ID) {
            ir_reg_t val = _expr(c, op->e1);
            cvar_t *v = _scope_lookup(c->scope, op->e0->u.id);
            if (v) {
                /* Use the EXISTING SSA register for the reassignment.
                 * This is critical for while loop correctness: the loop
                 * condition is compiled before the body, so it uses the
                 * same SSA register. Writing to the same register ensures
                 * the condition sees the updated value.
                 * For if-block reassignments (like mut r = 0 in st_str_eq_at),
                 * we rely on early return or sequential code ordering. */
                ir_operand_t ops[2];
                ops[0] = _op_reg(val);
                ir_reg_t dst;
                char buf[64];
                snprintf(buf, sizeof(buf), "%%%d", v->ssa_id);
                ir_reg_init(&dst, v->type, buf);
                ops[1] = _op_reg(dst);
                _emit(c, IR_OPCODE_MOV, NULL, 2, ops);
            } else {
                /* Not a local variable — check if it's a global */
                ir_global_t *g = ir_object_find_global(c->ir, op->e0->u.id);
                if (g) {
                    /* Emit: CONST with global name, then STORE the value */
                    ir_reg_t addr = _ssa(c, IR_REG_PTR);
                    ir_operand_t addr_op = _op_imm_sym(g->name);
                    _emit(c, IR_OPCODE_CONST, &addr, 1, &addr_op);
                    ir_operand_t store_ops[2];
                    store_ops[0] = _op_reg(addr);
                    store_ops[1] = _op_reg(val);
                    _emit(c, IR_OPCODE_STORE, NULL, 2, store_ops);
                }
            }
        } else if (op->e0->type == EXPR_MEMBER) {
            /* Struct field assignment: mut p.x = expr */
            member_t *mem = &op->e0->u.mem;
            ir_reg_t val = _expr(c, op->e1);
            ir_reg_t obj = _expr(c, mem->e);
            /* Resolve field index */
            int field_idx = 0;
            if (mem->e->type == EXPR_ID) {
                cvar_t *v = _scope_lookup(c->scope, mem->e->u.id);
                if (v && v->type_name) {
                    struct_desc_t *sd = _find_struct(c, v->type_name);
                    if (sd) {
                        int idx = _find_field(sd, mem->id);
                        if (idx >= 0) field_idx = idx;
                    }
                }
            }
            ir_operand_t ops[3];
            ops[0] = _op_reg(obj);
            ops[1] = _op_imm_i32(field_idx);
            ops[2] = _op_reg(val);
            _emit(c, IR_OPCODE_SET_FIELD, NULL, 3, ops);
        }
        break;
    }

    case STMT_EXPR: {
        (void)_expr(c, stmt->u.expr);
        break;
    }

    case STMT_EXPR_LIST: {
        if (stmt->u.exprs) {
            expr_t *e = stmt->u.exprs->head;
            while (e) {
                (void)_expr(c, e);
                e = e->next;
            }
        }
        break;
    }

    case STMT_RETURN: {
        if (stmt->u.expr) {
            ir_reg_t val = _expr(c, stmt->u.expr);
            ir_operand_t ops[1];
            ops[0] = _op_reg(val);
            _emit(c, IR_OPCODE_RET, NULL, 1, ops);
        } else {
            /* Bare return: load the return variable (if any) */
            if (c->fn && c->fn->has_ret) {
                ir_operand_t ops[1];
                char buf[64];
                snprintf(buf, sizeof(buf), "%%%d", c->fn->ret_ssa_id);
                ir_reg_t reg;
                ir_reg_init(&reg, IR_REG_I64, buf);
                ops[0] = _op_reg(reg);
                _emit(c, IR_OPCODE_RET, NULL, 1, ops);
            } else {
                _emit(c, IR_OPCODE_RET, NULL, 0, NULL);
            }
        }
        break;
    }

    case STMT_WHILE: {
        stmt_while_t *w = &stmt->u.whilestmt;
        char cond_label[64], body_label[64], end_label[64];
        int id = c->fn->ssa_counter;
        snprintf(cond_label, sizeof(cond_label), "$while_cond_%d", id);
        snprintf(body_label, sizeof(body_label), "$while_body_%d", id);
        snprintf(end_label, sizeof(end_label), "$while_end_%d", id);

        /* Push loop context (continue -> condition, break -> end) */
        if (c->loop_depth < MAX_LOOP_DEPTH) {
            snprintf(c->loops[c->loop_depth].continue_label, 64, "%s", cond_label);
            snprintf(c->loops[c->loop_depth].break_label, 64, "%s", end_label);
            c->loop_depth++;
        }

        /* Jump to condition */
        ir_operand_t br_op = _op_label(cond_label);
        _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

        /* Condition block */
        _fnb_add_block(c->fn, cond_label);
        _cond_check(c, w->cond);
        ir_reg_t cond = _expr(c, w->cond);
        ir_operand_t br_ops[3];
        br_ops[0] = _op_reg(cond);
        br_ops[1] = _op_label(body_label);
        br_ops[2] = _op_label(end_label);
        _emit(c, IR_OPCODE_BR_COND, NULL, 3, br_ops);

        /* Body block - create a new scope for the loop body so that
         * let-declarations inside the loop dont conflict with variables
         * from outer scopes or previous loop iterations. */
        _fnb_add_block(c->fn, body_label);
        scope_t *while_scope = _scope_new(c->scope);
        c->scope = while_scope;
        if (w->block) _inner_block(c, w->block);
        c->scope = while_scope->parent;
        _scope_free(while_scope);
        br_op = _op_label(cond_label);
        _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

        /* End block */
        _fnb_add_block(c->fn, end_label);

        /* Pop loop context */
        c->loop_depth--;
        break;
    }

    case STMT_FOR: {
        stmt_for_t *f = &stmt->u.forstmt;
        /* for var in start..end { body }
         * Compiles to:
         *   %start = eval(start_expr)
         *   %end   = eval(end_expr)
         *   %i     = mov %start          (loop counter)
         *   br $for_cond
         * $for_cond:
         *   %cmp   = cmp_lt %i, %end
         *   br_cond %cmp, $for_body, $for_end
         * $for_body:
         *   (child scope: var -> %i)
         *   <compile body>
         *   %one   = const 1
         *   %next  = add %i, %one
         *   mov %next, %i                 (update counter in place)
         *   br $for_cond
         * $for_end:
         */

        if (f->iter && f->iter->type == EXPR_RANGE) {
            range_t *r = f->iter->u.range;
            ir_reg_t start_val, end_val;

            /* Evaluate start and end of range */
            if (r->start) {
                start_val = _expr(c, r->start);
            } else {
                start_val = _ssa(c, IR_REG_I32);
                ir_operand_t op = _op_imm_i32(0);
                _emit(c, IR_OPCODE_CONST, &start_val, 1, &op);
            }
            if (r->end) {
                end_val = _expr(c, r->end);
            } else {
                /* Open-ended range -- not supported, default to 0 */
                end_val = _ssa(c, IR_REG_I32);
                ir_operand_t op = _op_imm_i32(0);
                _emit(c, IR_OPCODE_CONST, &end_val, 1, &op);
            }

            /* Create loop counter: %i = mov %start */
            ir_reg_t counter = _ssa(c, IR_REG_I32);
            int counter_ssa = c->fn->ssa_counter - 1;  /* save SSA id */
            ir_operand_t mov_ops[2];
            mov_ops[0] = _op_reg(start_val);
            mov_ops[1] = _op_reg(counter);
            _emit(c, IR_OPCODE_MOV, NULL, 2, mov_ops);

            /* Create labels */
            char cond_label[64], body_label[64], inc_label[64], end_label[64];
            int id = c->fn->ssa_counter;
            snprintf(cond_label, sizeof(cond_label), "$for_cond_%d", id);
            snprintf(body_label, sizeof(body_label), "$for_body_%d", id);
            snprintf(inc_label, sizeof(inc_label), "$for_inc_%d", id);
            snprintf(end_label, sizeof(end_label), "$for_end_%d", id);

            /* Push loop context (continue -> increment, break -> end) */
            if (c->loop_depth < MAX_LOOP_DEPTH) {
                snprintf(c->loops[c->loop_depth].continue_label, 64, "%s", inc_label);
                snprintf(c->loops[c->loop_depth].break_label, 64, "%s", end_label);
                c->loop_depth++;
            }

            /* Jump to condition */
            ir_operand_t br_op = _op_label(cond_label);
            _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

            /* Condition block */
            _fnb_add_block(c->fn, cond_label);
            ir_reg_t cmp_result = _ssa(c, IR_REG_BOOL);
            ir_operand_t cmp_ops[2];
            cmp_ops[0] = _op_reg(counter);
            cmp_ops[1] = _op_reg(end_val);
            _emit(c, IR_OPCODE_CMP_LT, &cmp_result, 2, cmp_ops);

            ir_operand_t br_ops[3];
            br_ops[0] = _op_reg(cmp_result);
            br_ops[1] = _op_label(body_label);
            br_ops[2] = _op_label(end_label);
            _emit(c, IR_OPCODE_BR_COND, NULL, 3, br_ops);

            /* Body block */
            _fnb_add_block(c->fn, body_label);

            /* Create child scope and bind loop variable to counter */
            scope_t *child = _scope_new(c->scope);
            c->scope = child;
            if (f->pattern && f->pattern->type == EXPR_ID) {
                _scope_bind(c->scope, f->pattern->u.id, IR_REG_I32,
                            counter_ssa, NULL);
            }

            /* Compile body */
            if (f->block) _inner_block(c, f->block);

            /* Branch to increment block */
            ir_operand_t body_br = _op_label(inc_label);
            _emit(c, IR_OPCODE_BR, NULL, 1, &body_br);

            /* Restore parent scope */
            c->scope = child->parent;
            _scope_free(child);

            /* Increment block (continue jumps here) */
            _fnb_add_block(c->fn, inc_label);

            /* Increment counter: %next = add %i, 1 */
            ir_reg_t one = _ssa(c, IR_REG_I32);
            ir_operand_t one_op = _op_imm_i32(1);
            _emit(c, IR_OPCODE_CONST, &one, 1, &one_op);

            ir_reg_t next_val = _ssa(c, IR_REG_I32);
            ir_operand_t add_ops[2];
            add_ops[0] = _op_reg(counter);
            add_ops[1] = _op_reg(one);
            _emit(c, IR_OPCODE_ADD, &next_val, 2, add_ops);

            /* Update counter in place: mov %next, %i */
            ir_operand_t inc_ops[2];
            inc_ops[0] = _op_reg(next_val);
            inc_ops[1] = _op_reg(counter);
            _emit(c, IR_OPCODE_MOV, NULL, 2, inc_ops);

            /* Loop back to condition */
            br_op = _op_label(cond_label);
            _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

            /* End block */
            _fnb_add_block(c->fn, end_label);

            /* Pop loop context */
            c->loop_depth--;
        } else {
            /* Non-range iterator: not supported, just compile body once */
            if (f->block) _inner_block(c, f->block);
        }
        break;
    }
    case STMT_LOOP: {
        char loop_label[64], end_label[64];
        int id = c->fn->ssa_counter;
        snprintf(loop_label, sizeof(loop_label), "$loop_%d", id);
        snprintf(end_label, sizeof(end_label), "$loop_end_%d", id);

        /* Push loop context (continue -> loop start, break -> end) */
        if (c->loop_depth < MAX_LOOP_DEPTH) {
            snprintf(c->loops[c->loop_depth].continue_label, 64, "%s", loop_label);
            snprintf(c->loops[c->loop_depth].break_label, 64, "%s", end_label);
            c->loop_depth++;
        }

        ir_operand_t br_op = _op_label(loop_label);
        _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

        _fnb_add_block(c->fn, loop_label);
        if (stmt->u.loopblock) _inner_block(c, stmt->u.loopblock);
        br_op = _op_label(loop_label);
        _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

        _fnb_add_block(c->fn, end_label);

        /* Pop loop context */
        c->loop_depth--;
        break;
    }

    case STMT_BREAK:
        if (c->loop_depth > 0) {
            ir_operand_t brk = _op_label(c->loops[c->loop_depth - 1].break_label);
            _emit(c, IR_OPCODE_BR, NULL, 1, &brk);
        }
        break;

    case STMT_CONTINUE:
        if (c->loop_depth > 0) {
            ir_operand_t cnt = _op_label(c->loops[c->loop_depth - 1].continue_label);
            _emit(c, IR_OPCODE_BR, NULL, 1, &cnt);
        }
        break;

    case STMT_BLOCK: {
        scope_t *child = _scope_new(c->scope);
        c->scope = child;
        if (stmt->u.block) _inner_block(c, stmt->u.block);
        c->scope = child->parent;
        _scope_free(child);
        break;
    }

    default:
        break;
    }
}

static void
_inner_block(dfir_compiler_t *c, inner_block_t *block)
{
    if (!block || !block->stmts) return;

    stmt_t *stmt = block->stmts->head;
    while (stmt) {
        _stmt(c, stmt);
        stmt = stmt->next;
    }
}

/*======================================================================
 * Function / Coroutine compilation
 *======================================================================*/

/*
 * _block_assigns -- 1 when the statements of block assign the variable
 * name: a let of it or a mut assignment to it (mut name = ...), also inside while, for,
 * loop, blocks, if and match.  Closures are not looked into.
 */
static int _block_assigns(inner_block_t *b, const char *name);

static int
_expr_assigns(expr_t *e, const char *name)
{
    if (!e) return 0;
    switch (e->type) {
    case EXPR_IF:
        return _block_assigns(e->u.ife.bif, name) ||
               _block_assigns(e->u.ife.belse, name);
    case EXPR_MATCH: {
        match_arm_t *a = e->u.match.block ? e->u.match.block->head : NULL;
        for (; a; a = a->next) {
            if (_block_assigns(a->block, name)) return 1;
        }
        return 0;
    }
    case EXPR_BLOCK:
        return _block_assigns(e->u.block, name);
    case EXPR_LET:
    case EXPR_DECL:
        return e->u.decl && e->u.decl->id && strcmp(e->u.decl->id, name) == 0;
    case EXPR_OP:
        /* mut name = ... */
        return e->u.op && e->u.op->type == OP_ASSIGN && e->u.op->e0 &&
               e->u.op->e0->type == EXPR_ID &&
               strcmp(e->u.op->e0->u.id, name) == 0;
    default:
        return 0;
    }
}

static int
_stmt_assigns(stmt_t *st, const char *name)
{
    switch (st->type) {
    case STMT_LET:
        return st->u.let_decl && st->u.let_decl->id &&
               strcmp(st->u.let_decl->id, name) == 0;
    case STMT_REASSIGN:
        return st->u.reassign && st->u.reassign->e0 &&
               st->u.reassign->e0->type == EXPR_ID &&
               strcmp(st->u.reassign->e0->u.id, name) == 0;
    case STMT_WHILE:
        return _block_assigns(st->u.whilestmt.block, name);
    case STMT_FOR:
        return _block_assigns(st->u.forstmt.block, name);
    case STMT_LOOP:
        return _block_assigns(st->u.loopblock, name);
    case STMT_BLOCK:
        return _block_assigns(st->u.block, name);
    case STMT_EXPR:
        return _expr_assigns(st->u.expr, name);
    case STMT_EXPR_LIST:
        if (st->u.exprs) {
            for (expr_t *e = st->u.exprs->head; e; e = e->next) {
                if (_expr_assigns(e, name)) return 1;
            }
        }
        return 0;
    default:
        return 0;
    }
}

static int
_block_assigns(inner_block_t *b, const char *name)
{
    for (; b; b = b->next) {
        if (!b->stmts) continue;
        for (stmt_t *st = b->stmts->head; st; st = st->next) {
            if (_stmt_assigns(st, name)) return 1;
        }
    }
    return 0;
}

/*
 * _result_stmt -- the last statement of the function body when its value
 * becomes the result (design document 05, D2): the function has a result
 * variable that it never assigns, and the last statement is an expression
 * with a value (a call, an operation, a name, a literal, a field).  NULL
 * otherwise.  The self-hosted compiler has the same rule.
 */
static stmt_t *
_result_stmt(func_t *fn)
{
    if (!fn->rets || !fn->rets->head || !fn->rets->head->decl ||
        !fn->rets->head->decl->id || !fn->block || !fn->block->stmts) {
        return NULL;
    }
    stmt_t *last = fn->block->stmts->head;
    if (!last) return NULL;
    while (last->next) last = last->next;
    expr_t *e = NULL;
    if (last->type == STMT_EXPR) {
        e = last->u.expr;
    } else if (last->type == STMT_EXPR_LIST && last->u.exprs &&
               last->u.exprs->head && !last->u.exprs->head->next) {
        /* a block's trailing expression */
        e = last->u.exprs->head;
    }
    if (!e) return NULL;
    if (e->type == EXPR_OP && e->u.op && e->u.op->type == OP_ASSIGN) {
        /* an assignment is no value */
        return NULL;
    }
    switch (e->type) {
    case EXPR_ID:
    case EXPR_LITERAL:
    case EXPR_OP:
    case EXPR_CALL:
    case EXPR_MEMBER:
    case EXPR_CAST:
        break;
    default:
        return NULL;
    }
    if (_block_assigns(fn->block, fn->rets->head->decl->id)) return NULL;
    return last;
}



/*
 * _func — compile a function definition (AST func_t) to a DFIR ir_func_t.
 *
 * Steps:
 *   1. If the function has no body (external declaration), return early.
 *      External functions are resolved at link time by the backend.
 *   2. Create a function builder (fnb_t) with an "$entry" block.
 *   3. Create a scope and bind each argument and named return value to a
 *      fresh SSA register.  Struct-typed arguments store their type name
 *      for later field-index resolution.
 *   4. Compile the function body via _inner_block().
 *   5. Ensure the last block ends with a terminator.  If the function has
 *      named return values, emit RET with the first return variable's
 *      register; otherwise emit a bare RET.
 *   6. Transfer all blocks and instructions from the builder to a new
 *      ir_func_t and add it to the IR object.
 *
 * Parameters:
 *   c  — compiler state.
 *   fn — AST function definition (name, args, return types, body).
 *
 * Returns: void (the compiled function is added to c->ir).
 *
 * Non-obvious behavior:
 *   - Block instruction entries are transferred by pointer (ownership
 *     moves from bb_t to ir_block_t).  The builder's head/tail are nulled
 *     so _fnb_free does not double-free them.
 */
static void
_func(dfir_compiler_t *c, func_t *fn)
{
    /* External function declaration: no body to compile.
     * The function name is registered implicitly when a CALL instruction
     * references it — the backend creates an ARCH_SYM_FUNC symbol with
     * pos=0, size=0 (undefined external). Nothing to do here. */
    if (!fn->block) {
        return;
    }

    fnb_t *fb = _fnb_new(fn->id, IR_FUNC_FUNC);
    fb->is_coro = 0;
    c->fn = fb;

    /* Create entry block */
    _fnb_add_block(fb, "$entry");

    /* Create scope and bind arguments */
    scope_t *s = _scope_new(c->scope);
    c->scope = s;

    if (fn->args) {
        arg_t *a = fn->args->head;
        while (a) {
            if (a->decl && a->decl->id) {
                ir_reg_type_t rtype = _type2reg(a->decl->type);
                (void)_ssa(c, rtype);
                const char *tname = NULL;
                if (a->decl->type && (a->decl->type->type == TYPE_STRUCT ||
                    a->decl->type->type == TYPE_ID)) {
                    tname = a->decl->type->id;
                }
                _scope_bind(s, a->decl->id, rtype, fb->ssa_counter - 1, tname);
            }
            a = a->next;
        }
    }

    /* Bind return values */
    fb->has_ret = 0;
    fb->ret_ssa_id = 0;
    if (fn->rets && fn->rets->head && fn->rets->head->next) {
        /* A call gave the first result alone; the self-hosted compiler
           takes them all with let (a, b) = f(...). */
        fprintf(stderr, "error: a function with several results is not "
                "built in the bootstrap: %s\n", fn->id);
        c->error = 1;
    }
    if (fn->rets) {
        arg_t *r = fn->rets->head;
        while (r) {
            if (r->decl && r->decl->id) {
                ir_reg_type_t rtype = _type2reg(r->decl->type);
                (void)_ssa(c, rtype);
                const char *tname = NULL;
                if (r->decl->type && (r->decl->type->type == TYPE_STRUCT ||
                    r->decl->type->type == TYPE_ID)) {
                    tname = r->decl->type->id;
                }
                _scope_bind(s, r->decl->id, rtype, fb->ssa_counter - 1, tname);
                /* Record first return variable for bare return statements */
                if (!fb->has_ret) {
                    cvar_t *rv = _scope_lookup(s, r->decl->id);
                    if (rv) {
                        fb->has_ret = 1;
                        fb->ret_ssa_id = rv->ssa_id;
                    }
                }
            }
            r = r->next;
        }
    }

    /* Compile body.  When the value of the last statement is the result
     * (_result_stmt), that statement is compiled as `mut r = ...`. */
    stmt_t *res_stmt = _result_stmt(fn);
    if (res_stmt) {
        stmt_t *st = fn->block->stmts->head;
        for (; st; st = st->next) {
            if (st != res_stmt) {
                _stmt(c, st);
            } else {
                expr_t target;
                op_t op;
                stmt_t assign;
                memset(&target, 0, sizeof(target));
                memset(&op, 0, sizeof(op));
                memset(&assign, 0, sizeof(assign));
                target.type = EXPR_ID;
                target.u.id = fn->rets->head->decl->id;
                op.e0 = &target;
                op.e1 = st->type == STMT_EXPR ? st->u.expr : st->u.exprs->head;
                assign.type = STMT_REASSIGN;
                assign.u.reassign = &op;
                _stmt(c, &assign);
            }
        }
    } else if (fn->block) {
        _inner_block(c, fn->block);
    }

    /* Ensure a ret at the end */
    if (fb->cur && (fb->cur->count == 0 ||
                    (fb->cur->tail &&
                     !ir_opcode_is_terminator(fb->cur->tail->inst.opcode)))) {
        /* If function has named return values, return the first one */
        if (fn->rets && fn->rets->head && fn->rets->head->decl &&
            fn->rets->head->decl->id) {
            cvar_t *rv = _scope_lookup(s, fn->rets->head->decl->id);
            if (rv) {
                ir_operand_t ops[1];
                ir_reg_t reg;
                char buf[64];
                snprintf(buf, sizeof(buf), "%%%d", rv->ssa_id);
                ir_reg_init(&reg, rv->type, buf);
                ops[0] = _op_reg(reg);
                _emit(c, IR_OPCODE_RET, NULL, 1, ops);
            } else {
                _emit(c, IR_OPCODE_RET, NULL, 0, NULL);
            }
        } else if (fn->id && strcmp(fn->id, "main") == 0) {
            /* main without a result: the exit status is 0, not whatever
             * the return register last held. */
            ir_operand_t ops[1];
            ops[0] = _op_imm_i64(0);
            _emit(c, IR_OPCODE_RET, NULL, 1, ops);
        } else {
            _emit(c, IR_OPCODE_RET, NULL, 0, NULL);
        }
    }

    /* Transfer blocks to ir_func_t */
    ir_func_t *irf = ir_func_new();
    irf->name = strdup(fn->id);
    irf->type = IR_FUNC_FUNC;
    /* Count function arguments for ABI */
    if (fn->args) {
        int nargs = 0;
        arg_t *a = fn->args->head;
        while (a) { nargs++; a = a->next; }
        irf->nargs = nargs;
    }

    bb_t *b = fb->blocks;
    while (b) {
        ir_block_t *block = ir_block_new(b->label);
        /* Transfer instructions */
        ir_instr_ent_t *e = b->head;
        while (e) {
            ir_instr_ent_t *next = e->next;
            /* Append to block (transfer ownership) */
            if (block->instrs == NULL) {
                block->instrs = e;
            } else {
                block->last->next = e;
            }
            block->last = e;
            e->next = NULL;
            block->ninstr++;
            e = next;
        }
        /* Clear bb head/tail so _bb_free won't free the instructions */
        b->head = NULL;
        b->tail = NULL;
        b->count = 0;

        ir_func_add_block(irf, block);
        /* ir_func_add_block copies the struct by value; free only the wrapper */
        free(block);

        b = b->next;
    }
    fb->blocks = NULL;
    fb->cur = NULL;

    ir_object_add_func(c->ir, irf);
    c->scope = s->parent;
    _scope_free(s);
    _fnb_free(fb);
    c->fn = NULL;
}

/*
 * _coroutine — compile a coroutine definition to a DFIR ir_func_t.
 *
 * Coroutines implement cooperative multitasking via a state machine.
 * Each `yield` expression in the coroutine body creates a suspension
 * point (state).  The compiled coroutine function uses a dispatch block
 * at the entry point that compares the state variable against each known
 * state index and branches to the corresponding resume block.
 *
 * Steps:
 *   1. Create a function builder marked is_coro=1.
 *   2. Allocate SSA register %0 for the state variable (__state), which
 *      is passed in by the runtime poll function.
 *   3. Bind regular arguments and return values starting from %1.
 *   4. Create the "S_dispatch" entry block and the "S0_start" initial
 *      state block.
 *   5. Compile the body.  Each EXPR_YIELD in a coroutine emits:
 *        - YIELD (send value to output port)
 *        - RET 0  (return Poll::Pending)
 *        - A new "S{n}_resume_{m}" block for the next poll's entry point
 *   6. Ensure the final block ends with RET 1 (Poll::Ready).
 *   7. Build the dispatch chain in S_dispatch: for each state i ≥ 1,
 *      emit CMP_EQ(state, i) + BR_COND to that state's resume label.
 *      The fallthrough default goes to S0_start.
 *   8. Transfer blocks to ir_func_t (same ownership-transfer pattern as
 *      _func).
 *
 * Parameters:
 *   c  — compiler state.
 *   cr — AST coroutine definition (name, args, return types, body).
 *
 * Returns: void (the compiled coroutine is added to c->ir as type
 * IR_FUNC_COROUTINE).
 */
static void
_coroutine(dfir_compiler_t *c, coroutine_t *cr)
{
    fnb_t *fb = _fnb_new(cr->id, IR_FUNC_COROUTINE);
    fb->is_coro = 1;
    fb->state_counter = 0;
    fb->nstates = 0;
    c->fn = fb;

    /* Create scope and bind arguments */
    scope_t *s = _scope_new(c->scope);
    c->scope = s;

    /* First SSA value (%0) is the state variable */
    ir_reg_t state_reg = _ssa(c, IR_REG_I32);
    fb->state_var_ssa = fb->ssa_counter - 1;
    _scope_bind(s, "__state", IR_REG_I32, fb->state_var_ssa, NULL);

    /* Bind regular arguments (starting from %1) */
    if (cr->args) {
        arg_t *a = cr->args->head;
        while (a) {
            if (a->decl && a->decl->id) {
                ir_reg_type_t rtype = _type2reg(a->decl->type);
                (void)_ssa(c, rtype);
                _scope_bind(s, a->decl->id, rtype, fb->ssa_counter - 1, NULL);
            }
            a = a->next;
        }
    }

    /* Bind return values */
    if (cr->rets) {
        arg_t *r = cr->rets->head;
        while (r) {
            if (r->decl && r->decl->id) {
                ir_reg_type_t rtype = _type2reg(r->decl->type);
                (void)_ssa(c, rtype);
                _scope_bind(s, r->decl->id, rtype, fb->ssa_counter - 1, NULL);
            }
            r = r->next;
        }
    }

    /* Create the dispatch block (entry point) */
    _fnb_add_block(fb, "S_dispatch");
    /* State 0 is the start state */
    strncpy(fb->dispatch_labels[0], "S0_start", 63);
    fb->nstates = 1;

    /* Create the start state block */
    _fnb_add_block(fb, "S0_start");

    /* Compile body */
    if (cr->block) {
        _inner_block(c, cr->block);
    }

    /* Ensure ret at the end — return Poll::Ready (1) */
    if (fb->cur && (!fb->cur->tail ||
                    !ir_opcode_is_terminator(fb->cur->tail->inst.opcode))) {
        /* Return Ready (1) */
        ir_operand_t ret_op = _op_imm_i32(1);
        _emit(c, IR_OPCODE_RET, NULL, 1, &ret_op);
    }

    /* Now build the dispatch chain in S_dispatch */
    /* Go back to the dispatch block and emit compare-and-branch chain */
    bb_t *dispatch = fb->blocks;  /* first block is S_dispatch */
    bb_t *saved_cur = fb->cur;
    fb->cur = dispatch;

    /* For each state (except 0), emit: if %state == i then br S{i}_label */
    for (int i = 1; i < fb->nstates; i++) {
        /* %cmp = cmp_eq %state, i */
        ir_reg_t cmp_result = _ssa(c, IR_REG_BOOL);
        ir_operand_t cmp_ops[2];
        cmp_ops[0] = _op_reg(state_reg);
        cmp_ops[1] = _op_imm_i32(i);
        _emit(c, IR_OPCODE_CMP_EQ, &cmp_result, 2, cmp_ops);

        /* br_cond %cmp, $state_label, $fallthrough */
        /* Fall through to next comparison or default */
        ir_operand_t br_ops[3];
        br_ops[0] = _op_reg(cmp_result);
        br_ops[1] = _op_label(fb->dispatch_labels[i]);
        if (i + 1 < fb->nstates) {
            /* Fall through to next comparison block */
            char next_label[64];
            snprintf(next_label, sizeof(next_label), "$dispatch_%d", i + 1);
            br_ops[2] = _op_label(next_label);
            _emit(c, IR_OPCODE_BR_COND, NULL, 3, br_ops);
            _fnb_add_block(fb, next_label);
        } else {
            /* Last comparison: fall through to default (S0_start) */
            br_ops[2] = _op_label(fb->dispatch_labels[0]);
            _emit(c, IR_OPCODE_BR_COND, NULL, 3, br_ops);
        }
    }

    /* If only 1 state (no yields), just branch to S0_start */
    if (fb->nstates <= 1) {
        ir_operand_t br_op = _op_label(fb->dispatch_labels[0]);
        _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);
    }

    fb->cur = saved_cur;

    /* Transfer to ir_func_t */
    ir_func_t *irf = ir_func_new();
    irf->name = strdup(cr->id);
    irf->type = IR_FUNC_COROUTINE;

    bb_t *b = fb->blocks;
    while (b) {
        ir_block_t *block = ir_block_new(b->label);
        ir_instr_ent_t *e = b->head;
        while (e) {
            ir_instr_ent_t *next = e->next;
            if (block->instrs == NULL) {
                block->instrs = e;
            } else {
                block->last->next = e;
            }
            block->last = e;
            e->next = NULL;
            block->ninstr++;
            e = next;
        }
        b->head = NULL;
        b->tail = NULL;
        b->count = 0;

        ir_func_add_block(irf, block);
        /* ir_func_add_block copies the struct by value; free only the wrapper */
        free(block);

        b = b->next;
    }
    fb->blocks = NULL;
    fb->cur = NULL;

    ir_object_add_func(c->ir, irf);

    c->scope = s->parent;
    _scope_free(s);
    _fnb_free(fb);
    c->fn = NULL;
}

/*
 * A constant: the value of the initial expression of a global.
 * kind 0 is a whole number, 1 a float (v holds the bits of the double),
 * 2 a bool.
 */
typedef struct {
    int64_t v;
    int kind;
} gconst_t;

static double
_gconst_double(gconst_t a)
{
    union { double d; int64_t i; } u;
    if (a.kind != 1) return (double)a.v;
    u.i = a.v;
    return u.d;
}

static gconst_t
_gconst_float(double d)
{
    union { double d; int64_t i; } u;
    gconst_t r;
    u.d = d;
    r.v = u.i;
    r.kind = 1;
    return r;
}

/*
 * _global_const -- evaluate the initial expression of a global.
 *
 * A global gets its initial value before the program starts, so the
 * expression must be a constant: a number, true, false, a character, a
 * global declared earlier (its initial value), the operators - and !, and
 * the two-operand operators, with a whole number converted to a float where
 * the program would convert it.  Returns 0 and sets *why when the
 * expression is anything else.
 */
static int
_global_const(dfir_compiler_t *c, expr_t *e, gconst_t *out, const char **why)
{
    gconst_t a, b;
    out->v = 0;
    out->kind = 0;
    if (!e) return 0;

    if (e->type == EXPR_LITERAL) {
        literal_t *lit = e->u.lit;
        if (!lit) return 0;
        switch (lit->type) {
        case LIT_DECINT:
        case LIT_HEXINT:
        case LIT_BININT:
            if (lit->u.n) {
                if (lit->type == LIT_HEXINT)
                    out->v = strtoll(lit->u.n, NULL, 16);
                else if (lit->type == LIT_BININT)
                    out->v = strtoll(lit->u.n, NULL, 2);
                else
                    out->v = strtoll(lit->u.n, NULL, 10);
            }
            return 1;
        case LIT_BOOL:
            out->v = (lit->u.b == BOOL_TRUE) ? 1 : 0;
            out->kind = 2;
            return 1;
        case LIT_CHAR:
            if (lit->u.n) out->v = atoi(lit->u.n);
            return 1;
        case LIT_FLOAT:
        case LIT_F32: {
            double fval = 0.0;
            if (lit->u.n) {
                if (lit->type == LIT_F32)
                    fval = (double)strtof(lit->u.n, NULL);
                else
                    fval = strtod(lit->u.n, NULL);
            }
            *out = _gconst_float(fval);
            return 1;
        }
        default:
            return 0;
        }
    }

    if (e->type == EXPR_ID) {
        ir_global_t *g = ir_object_find_global(c->ir, e->u.id);
        if (!g) return 0;
        out->v = g->init_val;
        if (g->type == IR_REG_F32 || g->type == IR_REG_F64) out->kind = 1;
        else if (g->type == IR_REG_BOOL) out->kind = 2;
        return 1;
    }

    if (e->type == EXPR_LIST) {
        /* ( e ) */
        if (!e->u.list || !e->u.list->head || e->u.list->head->next) return 0;
        return _global_const(c, e->u.list->head, out, why);
    }

    if (e->type != EXPR_OP || !e->u.op) return 0;
    op_t *op = e->u.op;

    if (op->fix == FIX_PREFIX) {
        if (!_global_const(c, op->e0, &a, why)) return 0;
        if (op->type == OP_SUB) {
            if (a.kind == 1) *out = _gconst_float(-_gconst_double(a));
            else out->v = (int64_t)(0 - (uint64_t)a.v);
            return 1;
        }
        if (op->type == OP_NOT && a.kind != 1) {
            /* The logical not of a bool, the bitwise not of an integer. */
            if (a.kind == 2) { out->v = a.v ? 0 : 1; out->kind = 2; }
            else out->v = ~a.v;
            return 1;
        }
        return 0;
    }
    if (op->fix != FIX_INFIX) return 0;
    if (!_global_const(c, op->e0, &a, why)) return 0;
    if (!_global_const(c, op->e1, &b, why)) return 0;

    if (a.kind == 1 || b.kind == 1) {
        /* Floats: the four operations and the comparisons. */
        double x = _gconst_double(a), y = _gconst_double(b);
        switch (op->type) {
        case OP_ADD: *out = _gconst_float(x + y); return 1;
        case OP_SUB: *out = _gconst_float(x - y); return 1;
        case OP_MUL: *out = _gconst_float(x * y); return 1;
        case OP_DIV: *out = _gconst_float(x / y); return 1;
        case OP_CMP_EQ:  out->v = (x == y); break;
        case OP_CMP_NEQ: out->v = (x != y); break;
        case OP_CMP_GT:  out->v = (x > y);  break;
        case OP_CMP_LT:  out->v = (x < y);  break;
        case OP_CMP_GEQ: out->v = (x >= y); break;
        case OP_CMP_LEQ: out->v = (x <= y); break;
        default: return 0;
        }
        out->kind = 2;
        return 1;
    }

    uint64_t ua = (uint64_t)a.v, ub = (uint64_t)b.v;
    switch (op->type) {
    case OP_ADD: out->v = (int64_t)(ua + ub); return 1;
    case OP_SUB: out->v = (int64_t)(ua - ub); return 1;
    case OP_MUL: out->v = (int64_t)(ua * ub); return 1;
    case OP_DIV:
    case OP_MOD:
        if (b.v == 0) {
            *why = "the initial value of a global divides by zero";
            return 0;
        }
        if (b.v == -1) {
            /* Not with the processor: the smallest number / -1 traps. */
            out->v = (op->type == OP_DIV) ? (int64_t)(0 - ua) : 0;
        } else {
            out->v = (op->type == OP_DIV) ? a.v / b.v : a.v % b.v;
        }
        return 1;
    case OP_AND: out->v = a.v & b.v; return 1;
    case OP_OR:  out->v = a.v | b.v; return 1;
    case OP_XOR: out->v = a.v ^ b.v; return 1;
    case OP_LSHIFT: out->v = (int64_t)(ua << (ub & 63)); return 1;
    case OP_RSHIFT:
        /* Keeps the sign, as the program's >> does. */
        if (a.v < 0) out->v = (int64_t)~((~ua) >> (ub & 63));
        else out->v = (int64_t)(ua >> (ub & 63));
        return 1;
    case OP_LAND: out->v = a.v & b.v; break;
    case OP_LOR:  out->v = a.v | b.v; break;
    case OP_CMP_EQ:  out->v = (a.v == b.v); break;
    case OP_CMP_NEQ: out->v = (a.v != b.v); break;
    case OP_CMP_GT:  out->v = (a.v > b.v);  break;
    case OP_CMP_LT:  out->v = (a.v < b.v);  break;
    case OP_CMP_GEQ: out->v = (a.v >= b.v); break;
    case OP_CMP_LEQ: out->v = (a.v <= b.v); break;
    default: return 0;
    }
    out->kind = 2;
    return 1;
}

/*
 * _global -- register a global variable
 */
static void
_global(dfir_compiler_t *c, decl_t *glb)
{
    if (!glb || !glb->id) return;

    ir_reg_type_t rtype = _type2reg(glb->type);
    int64_t init_val = 0;

    if (glb->init) {
        gconst_t k;
        const char *why = NULL;
        if (!_global_const(c, glb->init, &k, &why)) {
            /* The value used to be dropped without a word: the global
             * started as 0. */
            fprintf(stderr, "error: %s: %s\n", why ? why :
                    "the initial value of a global must be a constant",
                    glb->id);
            c->error = 1;
            k.v = 0;
            k.kind = 0;
        }
        int dst_is_float = (rtype == IR_REG_F32 || rtype == IR_REG_F64);
        if (!glb->type && k.kind == 1) {
            /* No type given: a float value makes a float global. */
            rtype = IR_REG_F64;
            dst_is_float = 1;
        }
        /* As a typed let converts: a whole number to a float and back. */
        if (dst_is_float && k.kind != 1) {
            k = _gconst_float((double)k.v);
        } else if (!dst_is_float && k.kind == 1) {
            double d = _gconst_double(k);
            k.v = (d != d) ? 0 : (d >= 9223372036854775807.0) ? INT64_MAX
                : (d <= -9223372036854775808.0) ? INT64_MIN : (int64_t)d;
        }
        init_val = k.v;
    }

    ir_object_add_global(c->ir, glb->id, rtype, init_val);
}

/*
 * _directive — compile a top-level directive (struct or enum definition).
 *
 * Directives register type metadata in the compiler's type tables so that
 * subsequent code can resolve struct fields and enum variants.
 *
 *   • DIRECTIVE_STRUCT — registers a struct_desc_t with field names, byte
 *     offsets, and IR types.  Field offsets are computed by accumulating
 *     _ir_type_size() for each field.  This metadata is used by
 *     _find_field() / _find_struct() when compiling member access
 *     (GET_FIELD / SET_FIELD).
 *
 *   • DIRECTIVE_ENUM — registers an enum_desc_t with variant names and
 *     indices (discriminants).  The AST variant list is in reverse order
 *     (prepended during parsing), so indices are assigned from
 *     (total-1) down to 0 to match source order.  Tuple variants store
 *     their associated data types.  This metadata is used by
 *     _find_variant() / _find_variant_desc() when compiling enum
 *     construction (MAKE_ENUM) and pattern matching (CHECK_VARIANT,
 *     EXTRACT_VARIANT).
 *
 *   • DIRECTIVE_TYPE_ALIAS — not yet implemented (placeholder).
 *
 * Parameters:
 *   c  — compiler state.
 *   dr — AST directive node.
 *
 * Returns: void (type metadata is stored in c->structs / c->enums).
 *
 * Non-obvious behavior:
 *   - Enum variant indices are reversed from the linked-list order
 *     because the parser prepends elements.  The first variant in source
 *     order gets index 0.
 */
static void
_directive(dfir_compiler_t *c, directive_t *dr)
{
    if (!dr) return;

    switch (dr->type) {
    case DIRECTIVE_STRUCT: {
        struct_t *st = &dr->u.st;
        if (c->nstructs >= MAX_STRUCTS) {
            fprintf(stderr, "error: too many struct definitions\n");
            c->error = 1;
            return;
        }
        struct_desc_t *sd = &c->structs[c->nstructs];
        snprintf(sd->name, sizeof(sd->name), "%s", st->id);
        sd->nfields = 0;
        sd->size = 0;

        /* Register fields */
        if (st->list) {
            decl_t *d = st->list->head;
            while (d && sd->nfields < MAX_FIELDS) {
                field_desc_t *fd = &sd->fields[sd->nfields];
                snprintf(fd->name, sizeof(fd->name), "%s", d->id);
                fd->type = _type2reg(d->type);
                fd->offset = sd->size;
                sd->size += _ir_type_size(fd->type);
                sd->nfields++;
                d = d->next;
            }
        }
        c->nstructs++;
        break;
    }
    case DIRECTIVE_ENUM: {
        enum_t *en = &dr->u.en;
        if (c->nenums >= MAX_ENUMS) {
            fprintf(stderr, "error: too many enum definitions\n");
            c->error = 1;
            return;
        }
        enum_desc_t *ed = &c->enums[c->nenums];
        snprintf(ed->name, sizeof(ed->name), "%s", en->id);
        ed->nvariants = 0;
        /* Count variants first (list is in reverse order due to prepend) */
        int total = 0;
        enum_elem_t *ve = en->list;
        while (ve) { total++; ve = ve->next; }
        /* Register variants with correct indices (reverse the list) */
        ve = en->list;
        int idx = total - 1;
        while (ve && ed->nvariants < MAX_VARIANTS) {
            snprintf(ed->variants[ed->nvariants].name, 64, "%s", ve->id);
            ed->variants[ed->nvariants].index = idx;
            ed->variants[ed->nvariants].ntypes = 0;
            /* Store tuple variant data types */
            if (ve->types && ve->ntypes > 0) {
                int nt = (int)ve->ntypes;
                if (nt > MAX_FIELDS) nt = MAX_FIELDS;
                for (int t = 0; t < nt; t++) {
                    ed->variants[ed->nvariants].types[t] = _type2reg(ve->types[t]);
                }
                ed->variants[ed->nvariants].ntypes = nt;
            }
            ed->nvariants++;
            idx--;
            ve = ve->next;
        }
        c->nenums++;
        break;
    }
    case DIRECTIVE_TYPE_ALIAS:
        /* TODO: register type aliases */
        break;
    }
}

/*
 * _graph -- compile a graph declaration to DFIR graph IR
 *
 * Converts a pipe chain (source |> map(f) |> sink) into an ir_graph_t
 * with nodes and edges.
 */
static void
_graph(dfir_compiler_t *c, graph_decl_t *gd)
{
    ir_graph_t *graph = ir_graph_new(gd->id);
    if (!graph) return;

    /* Walk the pipe chain and create nodes + edges */
    graph_node_ref_t *node = gd->nodes;
    int node_idx = 0;
    char prev_name[64] = "";

    while (node) {
        char node_name[64];
        char func_ref[256];
        const char *port_names[] = {"in", "out"};

        snprintf(node_name, sizeof(node_name), "%%n%d", node_idx);

        /* Build function reference: @name or @name(args) */
        if (node->args && node->args->head) {
            /* For source/sink with string arguments, include the arg */
            expr_t *arg = node->args->head;
            if (arg->type == EXPR_LITERAL && arg->u.lit &&
                arg->u.lit->type == LIT_STRING && arg->u.lit->u.s) {
                snprintf(func_ref, sizeof(func_ref), "@%s(\"%s\")",
                         node->name, arg->u.lit->u.s);
            } else {
                snprintf(func_ref, sizeof(func_ref), "@%s", node->name);
            }
        } else {
            snprintf(func_ref, sizeof(func_ref), "@%s", node->name);
        }

        /* Add node: source/sink have 1 port, others have 2 (in, out) */
        int is_source = (strcmp(node->name, "source") == 0);
        int is_sink = (strcmp(node->name, "sink") == 0);
        if (is_source) {
            const char *ports[] = {"out"};
            ir_graph_add_node(graph, node_name, func_ref, 1, ports);
        } else if (is_sink) {
            const char *ports[] = {"in"};
            ir_graph_add_node(graph, node_name, func_ref, 1, ports);
        } else {
            ir_graph_add_node(graph, node_name, func_ref, 2, port_names);
        }

        /* Add edge from previous node to this one */
        if (node_idx > 0 && prev_name[0]) {
            /* Determine ports based on node types */
            const char *src_port = "out";
            const char *dst_port = "in";
            /* If previous was source, it only has "out" */
            /* If this is sink, it only has "in" */
            ir_graph_add_edge(graph, prev_name, src_port,
                             node_name, dst_port,
                             IR_REG_I32, 128);
        }

        strncpy(prev_name, node_name, sizeof(prev_name) - 1);
        node = node->next;
        node_idx++;
    }

    /* Add graph to IR object */
    ir_object_add_graph(c->ir, graph);

    /* Generate executable runtime code for the graph.
     * For a linear pipeline source |> f1 |> f2 |> ... |> sink,
     * generate a function that:
     * 1. Iterates over input values (source)
     * 2. Applies each transformation function
     * 3. Prints results (sink)
     *
     * For now, source generates values 0..9, sink prints to stdout.
     */
    if (strcmp(gd->id, "main") == 0) {
        /* Create a function builder for the graph runtime */
        fnb_t *fb = _fnb_new(gd->id, IR_FUNC_FUNC);
        fb->is_coro = 0;
        c->fn = fb;
        c->loop_depth = 0;

        /* Create entry block */
        _fnb_add_block(c->fn, "$entry");
        scope_t *s = _scope_new(c->scope);
        c->scope = s;

        /* Collect the pipeline stages from the graph nodes */
        /* node 0 = source, node 1..N-2 = transforms, node N-1 = sink */
        graph_node_ref_t *n = gd->nodes;
        char transform_names[16][256];
        int ntransforms = 0;
        int has_source = 0;
        int has_sink = 0;

        while (n) {
            if (strcmp(n->name, "source") == 0) {
                has_source = 1;
            } else if (strcmp(n->name, "sink") == 0) {
                has_sink = 1;
            } else {
                /* Transform function */
                if (ntransforms < 16) {
                    snprintf(transform_names[ntransforms], 256, "%s", n->name);
                    ntransforms++;
                }
            }
            n = n->next;
        }

        /* Generate: for i in 0..10 { val = i; val = f1(val); ...; println(val) } */
        if (has_source && has_sink) {
            /* Initialize counter */
            ir_reg_t counter = _ssa(c, IR_REG_I32);
            int counter_ssa = c->fn->ssa_counter - 1;
            ir_operand_t zero_op = _op_imm_i32(0);
            _emit(c, IR_OPCODE_CONST, &counter, 1, &zero_op);

            /* Create loop labels */
            char cond_label[64], body_label[64], inc_label[64], end_label[64];
            int id = c->fn->ssa_counter;
            snprintf(cond_label, sizeof(cond_label), "$gr_cond_%d", id);
            snprintf(body_label, sizeof(body_label), "$gr_body_%d", id);
            snprintf(inc_label, sizeof(inc_label), "$gr_inc_%d", id);
            snprintf(end_label, sizeof(end_label), "$gr_end_%d", id);

            /* Push loop context */
            if (c->loop_depth < MAX_LOOP_DEPTH) {
                snprintf(c->loops[c->loop_depth].continue_label, 64, "%s", inc_label);
                snprintf(c->loops[c->loop_depth].break_label, 64, "%s", end_label);
                c->loop_depth++;
            }

            /* br $cond */
            ir_operand_t br_op = _op_label(cond_label);
            _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

            /* Condition block */
            _fnb_add_block(c->fn, cond_label);
            ir_reg_t ten = _ssa(c, IR_REG_I32);
            ir_operand_t ten_op = _op_imm_i32(10);
            _emit(c, IR_OPCODE_CONST, &ten, 1, &ten_op);
            ir_reg_t cmp = _ssa(c, IR_REG_BOOL);
            ir_operand_t cmp_ops[2];
            cmp_ops[0] = _op_reg(counter);
            cmp_ops[1] = _op_reg(ten);
            _emit(c, IR_OPCODE_CMP_LT, &cmp, 2, cmp_ops);
            ir_operand_t br_ops[3];
            br_ops[0] = _op_reg(cmp);
            br_ops[1] = _op_label(body_label);
            br_ops[2] = _op_label(end_label);
            _emit(c, IR_OPCODE_BR_COND, NULL, 3, br_ops);

            /* Body block */
            _fnb_add_block(c->fn, body_label);

            /* Start with the counter value as the input */
            char buf[64];
            snprintf(buf, sizeof(buf), "%%%d", counter_ssa);
            ir_reg_t counter_reg;
            ir_reg_init(&counter_reg, IR_REG_I32, buf);

            /* Apply each transform function, chaining results */
            ir_reg_t current_val = counter_reg;
            for (int t = 0; t < ntransforms; t++) {
                ir_operand_t call_ops[3];
                call_ops[0] = _op_reg(current_val);
                call_ops[1] = _op_imm_str(transform_names[t]);
                ir_reg_t result = _ssa(c, IR_REG_I64);
                _emit(c, IR_OPCODE_CALL, &result, 2, call_ops);
                current_val = result;
            }

            /* Sink: println(current_val) */
            ir_operand_t sink_ops[2];
            sink_ops[0] = _op_reg(current_val);
            sink_ops[1] = _op_imm_str("println");
            _emit(c, IR_OPCODE_CALL, NULL, 2, sink_ops);

            /* br $inc */
            br_op = _op_label(inc_label);
            _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

            /* Increment block */
            _fnb_add_block(c->fn, inc_label);
            ir_reg_t one = _ssa(c, IR_REG_I32);
            ir_operand_t one_op = _op_imm_i32(1);
            _emit(c, IR_OPCODE_CONST, &one, 1, &one_op);
            ir_reg_t next = _ssa(c, IR_REG_I32);
            ir_operand_t add_ops[2];
            add_ops[0] = _op_reg(counter_reg);
            add_ops[1] = _op_reg(one);
            _emit(c, IR_OPCODE_ADD, &next, 2, add_ops);
            ir_operand_t inc_ops[2];
            inc_ops[0] = _op_reg(next);
            inc_ops[1] = _op_reg(counter_reg);
            _emit(c, IR_OPCODE_MOV, NULL, 2, inc_ops);
            br_op = _op_label(cond_label);
            _emit(c, IR_OPCODE_BR, NULL, 1, &br_op);

            /* End block */
            _fnb_add_block(c->fn, end_label);
            c->loop_depth--;
        }

        /* Return 0 */
        ir_reg_t ret_val = _ssa(c, IR_REG_I32);
        ir_operand_t ret_op = _op_imm_i32(0);
        _emit(c, IR_OPCODE_CONST, &ret_val, 1, &ret_op);
        ir_operand_t ret_ops[1];
        ret_ops[0] = _op_reg(ret_val);
        _emit(c, IR_OPCODE_RET, NULL, 1, ret_ops);

        /* Restore scope */
        c->scope = s->parent;
        _scope_free(s);

        /* Transfer to ir_func_t */
        c->fn->ssa_counter = fb->ssa_counter;
        {
            ir_func_t *irf = ir_func_new();
            irf->name = strdup(gd->id);
            irf->type = IR_FUNC_FUNC;
            irf->nargs = 0;
            irf->nrets = 1;

            /* Transfer blocks (same pattern as _func) */
            bb_t *b = fb->blocks;
            while (b) {
                ir_block_t *block = ir_block_new(b->label);
                ir_instr_ent_t *e = b->head;
                while (e) {
                    ir_instr_ent_t *next = e->next;
                    if (block->instrs == NULL) {
                        block->instrs = e;
                    } else {
                        block->last->next = e;
                    }
                    block->last = e;
                    e->next = NULL;
                    block->ninstr++;
                    e = next;
                }
                b->head = NULL;
                b->tail = NULL;
                b->count = 0;
                ir_func_add_block(irf, block);
                free(block);
                b = b->next;
            }
            fb->blocks = NULL;
            fb->cur = NULL;

            ir_object_add_func(c->ir, irf);
        }

        c->fn = NULL;
    }
}

/*======================================================================
 * Top-level compilation
 *======================================================================*/

/*
 * Note: The minica_compile function is defined in compile.c.
 * This file provides the _func, _coroutine, _directive implementations.
 * To use this file instead of compile.c, replace minica_compile in compile.c
 * with a wrapper that calls the functions here.
 */

/*
 * compile_to_dfir — compile a syntax tree (AST) to Data Flow IR (DFIR).
 *
 * This is the main compilation entry point.  It initializes the compiler
 * state (dfir_compiler_t), creates a root scope, and walks the top-level
 * outer block of the AST.  Each top-level declaration is dispatched to
 * the appropriate handler:
 *
 *   OUTER_BLOCK_FUNC      → _func()       (function definition)
 *   OUTER_BLOCK_COROUTINE → _coroutine()  (coroutine definition)
 *   OUTER_BLOCK_DIRECTIVE → _directive()  (struct/enum registration)
 *   OUTER_BLOCK_GLOBAL    → _global()     (global variable)
 *   OUTER_BLOCK_GRAPH     → _graph()      (data-flow graph declaration)
 *
 * Parameters:
 *   st — the root syntax tree node (st_t) produced by the parser.
 *
 * Returns:
 *   A newly allocated ir_object_t containing all compiled functions,
 *   coroutines, globals, and graphs.  Returns NULL on allocation failure
 *   or if any compilation error was encountered (c.error flag set).
 *
 * The returned ir_object_t is subsequently passed to the DFIR optimizer
 * and then to the architecture-specific code generator (backend).
 */
ir_object_t *
compile_to_dfir(st_t *st, int target_os, int target_isa)
{
    dfir_compiler_t c;
    memset(&c, 0, sizeof(c));
    c.ir = ir_object_new();
    if (!c.ir) return NULL;
    c.target_os = target_os;
    c.target_isa = target_isa;

    c.scope = _scope_new(NULL);

    /* Pre-scan: collect all function/coroutine names for forward references */
    {
        outer_block_t *pob = st->block;
        if (pob) {
            outer_block_entry_t *pe = pob->head;
            while (pe) {
                if (pe->type == OUTER_BLOCK_FUNC && pe->u.fn && pe->u.fn->id) {
                    if (c.nfunc_names < 512) {
                        strncpy(c.func_names[c.nfunc_names], pe->u.fn->id, 63);
                        c.func_names[c.nfunc_names][63] = '\0';
                        /* Check if function returns a float type */
                        c.func_ret_is_float[c.nfunc_names] = 0;
                        c.func_ret_is_bool[c.nfunc_names] = 0;
                        if (pe->u.fn->rets && pe->u.fn->rets->head) {
                            arg_t *ret = pe->u.fn->rets->head;
                            if (ret->decl && ret->decl->type) {
                                if (ret->decl->type->type == TYPE_PRIMITIVE_F32 ||
                                    ret->decl->type->type == TYPE_PRIMITIVE_F64) {
                                    c.func_ret_is_float[c.nfunc_names] = 1;
                                }
                                if (ret->decl->type->type == TYPE_PRIMITIVE_BOOL) {
                                    c.func_ret_is_bool[c.nfunc_names] = 1;
                                }
                            }
                        }
                        c.nfunc_names++;
                    }
                } else if (pe->type == OUTER_BLOCK_COROUTINE && pe->u.cr && pe->u.cr->id) {
                    if (c.nfunc_names < 512) {
                        strncpy(c.func_names[c.nfunc_names], pe->u.cr->id, 63);
                        c.func_names[c.nfunc_names][63] = '\0';
                        c.func_ret_is_float[c.nfunc_names] = 0;
                        c.func_ret_is_bool[c.nfunc_names] = 0;
                        c.nfunc_names++;
                    }
                }
                pe = pe->next;
            }
        }
    }

    /* Walk outer block */
    outer_block_t *ob = st->block;
    if (ob) {
        outer_block_entry_t *e = ob->head;
        while (e) {
            switch (e->type) {
            case OUTER_BLOCK_FUNC:
                _func(&c, e->u.fn);
                break;
            case OUTER_BLOCK_COROUTINE:
                _coroutine(&c, e->u.cr);
                break;
            case OUTER_BLOCK_DIRECTIVE:
                _directive(&c, e->u.dr);
                break;
            case OUTER_BLOCK_GLOBAL:
                _global(&c, e->u.glb);
                break;
            case OUTER_BLOCK_GRAPH:
                _graph(&c, e->u.graph);
                break;
            }
            e = e->next;
        }
    }

    _scope_free(c.scope);

    if (c.error) {
        fprintf(stderr, "Compilation completed with errors\n");
        return NULL;
    }

    return c.ir;
}
