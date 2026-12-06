/*_
 * Copyright (c) 2024-2026 Hirochika Asai <asai@jar.jp>
 * All rights reserved.
 * MIT License
 */

/*
 * dfv.c — Data Flow Visualizer for alang DFIR
 *
 * Generates Graphviz DOT output from DFIR (Data Flow IR) objects.
 * Two visualization modes:
 *   1. Data flow graph (SSA def-use chains within functions)
 *   2. Graph-level visualization (data flow graphs declared with graph syntax)
 *
 * Usage:
 *   minica_test_dfir input.al | dfv > output.dot
 *   dfv --dfir input.al > output.dot
 *   dot -Tpng output.dot > output.png
 *
 * Build:
 *   cc -g -Wall -DBASEDIR="\"$(pwd)\"" -o tools/dfv tools/dfv.c \
 *      compiler.o runtime.o optimize.o ir.o ir_debug.o y.tab.o lex.yy.o \
 *      syntax.o syntax_debug.o arch.o ld/mach-o/mach-o.o ld/elf/elf.o \
 *      arch/x86-64/x86-64.o arch/x86-64/instr.o arch/aarch64/aarch64.o
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "ir.h"
#include "minica.h"

// Forward declaration
extern ir_object_t *compile_to_dfir(st_t *st, int target_os, int target_isa);
#include "syntax.h"

/* Escape special characters for DOT output */
static void
dot_escape(const char *s, char *out, size_t outsz)
{
    size_t j = 0;
    for (size_t i = 0; s && s[i] && j < outsz - 2; i++) {
        if (s[i] == '"' || s[i] == '\\') {
            if (j < outsz - 3) { out[j++] = '\\'; out[j++] = s[i]; }
        } else if (s[i] == '\n') {
            if (j < outsz - 3) { out[j++] = '\\'; out[j++] = 'n'; }
        } else {
            out[j++] = s[i];
        }
    }
    out[j] = '\0';
}

/* Sanitize a string for use as a DOT identifier */
static void
sanitize_id(const char *src, char *dst, size_t dstsz)
{
    size_t i;
    for (i = 0; src && src[i] && i < dstsz - 1; i++) {
        char ch = src[i];
        if (ch == 36 || ch == 46 || ch == 45) ch = 95;
        dst[i] = ch;
    }
    if (i == 0 && dstsz > 1) { dst[0] = 95; i = 1; }
    dst[i] = 0;
}

/* Get opcode short name for DOT labels */
static const char *
opc_short(ir_opcode_t opc)
{
    switch (opc) {
    case IR_OPCODE_CONST:    return "const";
    case IR_OPCODE_ADD:      return "add";
    case IR_OPCODE_SUB:      return "sub";
    case IR_OPCODE_MUL:      return "mul";
    case IR_OPCODE_DIV:      return "div";
    case IR_OPCODE_MOD:      return "mod";
    case IR_OPCODE_CMP_EQ:   return "eq";
    case IR_OPCODE_CMP_NE:   return "ne";
    case IR_OPCODE_CMP_LT:   return "lt";
    case IR_OPCODE_CMP_LE:   return "le";
    case IR_OPCODE_CMP_GT:   return "gt";
    case IR_OPCODE_CMP_GE:   return "ge";
    case IR_OPCODE_AND:      return "and";
    case IR_OPCODE_OR:       return "or";
    case IR_OPCODE_XOR:      return "xor";
    case IR_OPCODE_SHL:      return "shl";
    case IR_OPCODE_SHR:      return "shr";
    case IR_OPCODE_MOV:      return "mov";
    case IR_OPCODE_LOAD:     return "load";
    case IR_OPCODE_STORE:    return "store";
    case IR_OPCODE_LOAD8:    return "load8";
    case IR_OPCODE_STORE8:   return "store8";
    case IR_OPCODE_LOAD32:   return "load32";
    case IR_OPCODE_STORE32:  return "store32";
    case IR_OPCODE_ALLOCA:   return "alloca";
    case IR_OPCODE_BR:       return "br";
    case IR_OPCODE_BR_COND:  return "br_cond";
    case IR_OPCODE_RET:      return "ret";
    case IR_OPCODE_CALL:     return "call";
    case IR_OPCODE_SYSCALL:  return "syscall";
    case IR_OPCODE_PHI:      return "phi";
    case IR_OPCODE_NEG:      return "neg";
    case IR_OPCODE_NOT:      return "not";
    case IR_OPCODE_SEND:     return "send";
    case IR_OPCODE_RECV:     return "recv";
    case IR_OPCODE_YIELD:    return "yield";
    case IR_OPCODE_STR_EQ:   return "str_eq";
    default:                 return "?";
    }
}

/* Determine node shape based on opcode */
static const char *
node_shape(ir_opcode_t opc)
{
    switch (opc) {
    case IR_OPCODE_CONST:    return "ellipse";
    case IR_OPCODE_BR:
    case IR_OPCODE_BR_COND:
    case IR_OPCODE_RET:      return "diamond";
    case IR_OPCODE_CALL:
    case IR_OPCODE_SYSCALL:  return "box3d";
    case IR_OPCODE_SEND:
    case IR_OPCODE_RECV:
    case IR_OPCODE_YIELD:    return "hexagon";
    case IR_OPCODE_LOAD:
    case IR_OPCODE_STORE:
    case IR_OPCODE_LOAD8:
    case IR_OPCODE_STORE8:
    case IR_OPCODE_LOAD32:
    case IR_OPCODE_STORE32:  return "cylinder";
    case IR_OPCODE_PHI:      return "doubleoctagon";
    default:                 return "box";
    }
}

/* Determine node color based on opcode */
static const char *
node_color(ir_opcode_t opc)
{
    switch (opc) {
    case IR_OPCODE_CONST:    return "lightyellow";
    case IR_OPCODE_ADD:
    case IR_OPCODE_SUB:
    case IR_OPCODE_MUL:
    case IR_OPCODE_DIV:      return "lightblue";
    case IR_OPCODE_CMP_EQ:
    case IR_OPCODE_CMP_NE:
    case IR_OPCODE_CMP_LT:
    case IR_OPCODE_CMP_LE:
    case IR_OPCODE_CMP_GT:
    case IR_OPCODE_CMP_GE:   return "lightpink";
    case IR_OPCODE_BR:
    case IR_OPCODE_BR_COND:
    case IR_OPCODE_RET:      return "salmon";
    case IR_OPCODE_CALL:
    case IR_OPCODE_SYSCALL:  return "lightcyan";
    case IR_OPCODE_LOAD:
    case IR_OPCODE_STORE:
    case IR_OPCODE_LOAD8:
    case IR_OPCODE_STORE8:   return "wheat";
    case IR_OPCODE_SEND:
    case IR_OPCODE_RECV:
    case IR_OPCODE_YIELD:    return "plum";
    case IR_OPCODE_PHI:      return "khaki";
    default:                 return "white";
    }
}

/*
 * Emit DOT for a single function's data flow graph.
 * Each SSA value becomes a node; def-use edges connect them.
 */
static void
emit_func_dot(ir_func_t *func)
{
    char esc[256];
    printf("  subgraph cluster_%s {\n", func->name ? func->name : "anon");
    printf("    label=\"fn %s\";\n", func->name ? func->name : "anon");
    printf("    style=dashed;\n    color=gray;\n");

    int ssa_counter = 0;
    /* First pass: emit nodes */
    for (size_t bi = 0; bi < func->nblocks; bi++) {
        ir_block_t *blk = &func->blocks[bi];
        const char *blk_label = blk->label ? blk->label->name : "?";
        char blk_id[128]; sanitize_id(blk_label, blk_id, sizeof(blk_id));
        printf("    subgraph cluster_%s_%s {\n",
               func->name ? func->name : "anon", blk_id);
        printf("      label=\"$%s\";\n      style=filled;\n      color=lightgray;\n",
               blk_label);

        ir_instr_ent_t *ent = blk->instrs;
        while (ent) {
            ir_instr_t *inst = &ent->inst;
            const char *opc = opc_short(inst->opcode);
            char label[512];
            char node_id[128];

            /* Generate unique node ID */
            snprintf(node_id, sizeof(node_id), "%s_%s_%d",
                     func->name ? func->name : "anon", blk_id, ssa_counter);

            /* Build label text */
            if (inst->result.n > 0 && inst->result.reg[0].id) {
                /* Instruction with result: show SSA name + opcode */
                char res_label[128] = "";
                for (int r = 0; r < inst->result.n; r++) {
                    if (r > 0) strncat(res_label, ", ", sizeof(res_label)-strlen(res_label)-1);
                    strncat(res_label, inst->result.reg[r].id ? inst->result.reg[r].id : "?",
                            sizeof(res_label)-strlen(res_label)-1);
                }
                snprintf(label, sizeof(label), "{%s|{%s}}", res_label, opc);
            } else {
                /* No result: just opcode */
                snprintf(label, sizeof(label), "%s", opc);
            }

            /* Add operand info to label */
            if (inst->noperands > 0 && inst->opcode != IR_OPCODE_BR &&
                inst->opcode != IR_OPCODE_BR_COND && inst->opcode != IR_OPCODE_RET) {
                char ops[256] = "";
                for (int i = 0; i < inst->noperands && i < 8; i++) {
                    if (i > 0) strncat(ops, ", ", sizeof(ops)-strlen(ops)-1);
                    ir_operand_t *op = &inst->operands[i];
                    if (op->type == IR_OPERAND_REG && op->u.reg.id) {
                        strncat(ops, op->u.reg.id, sizeof(ops)-strlen(ops)-1);
                    } else if (op->type == IR_OPERAND_IMM) {
                        if (op->u.imm.type == IR_IMM_STR && op->u.imm.u.str) {
                            dot_escape(op->u.imm.u.str, esc, sizeof(esc));
                            char tmp[300];
                            snprintf(tmp, sizeof(tmp), "\\\"%s\\\"", esc);
                            strncat(ops, tmp, sizeof(ops)-strlen(ops)-1);
                        } else if (op->u.imm.type == IR_IMM_I64 || op->u.imm.type == IR_IMM_S64) {
                            char tmp[32];
                            snprintf(tmp, sizeof(tmp), "%lld", (long long)op->u.imm.u.s64);
                            strncat(ops, tmp, sizeof(ops)-strlen(ops)-1);
                        } else if (op->u.imm.type == IR_IMM_I32 || op->u.imm.type == IR_IMM_S32) {
                            char tmp[32];
                            snprintf(tmp, sizeof(tmp), "%d", (int)op->u.imm.u.s32);
                            strncat(ops, tmp, sizeof(ops)-strlen(ops)-1);
                        } else {
                            strncat(ops, "imm", sizeof(ops)-strlen(ops)-1);
                        }
                    } else if (op->type == IR_OPERAND_LABEL && op->u.label) {
                        strncat(ops, op->u.label, sizeof(ops)-strlen(ops)-1);
                    } else {
                        strncat(ops, "?", sizeof(ops)-strlen(ops)-1);
                    }
                }
                char full_label[768];
                snprintf(full_label, sizeof(full_label), "%s|{%s}", label, ops);
                printf("      \"%s\" [label=\"{%s}\" shape=%s fillcolor=%s style=filled];\n",
                       node_id, full_label, node_shape(inst->opcode), node_color(inst->opcode));
            } else {
                printf("      \"%s\" [label=\"{%s}\" shape=%s fillcolor=%s style=filled];\n",
                       node_id, label, node_shape(inst->opcode), node_color(inst->opcode));
            }

            ssa_counter++;
            ent = ent->next;
        }
        printf("    }\n"); /* end block cluster */
    }

    /* Second pass: emit edges (def-use chains) */
    ssa_counter = 0;
    /* Build a map of SSA id -> node_id by scanning all instructions */
    for (size_t bi = 0; bi < func->nblocks; bi++) {
        ir_block_t *blk = &func->blocks[bi];
        const char *blk_label = blk->label ? blk->label->name : "?";
        char blk_id[128]; sanitize_id(blk_label, blk_id, sizeof(blk_id));
        ir_instr_ent_t *ent = blk->instrs;
        while (ent) {
            ir_instr_t *inst = &ent->inst;
            char src_node[128];
            snprintf(src_node, sizeof(src_node), "%s_%s_%d",
                     func->name ? func->name : "anon", blk_id, ssa_counter);

            /* For each operand that's a register, find its def */
            for (int i = 0; i < inst->noperands && i < 8; i++) {
                if (inst->operands[i].type == IR_OPERAND_REG) {
                    const char *ssa_id = inst->operands[i].u.reg.id;
                    if (!ssa_id) continue;

                    /* Search backwards for the def of this SSA value */
                    int found = 0;
                    int search_counter = 0;
                    for (size_t sbi = 0; sbi < func->nblocks && !found; sbi++) {
                        ir_block_t *sblk = &func->blocks[sbi];
                        const char *sblk_label = sblk->label ? sblk->label->name : "?";
                        char sblk_id[128]; sanitize_id(sblk_label, sblk_id, sizeof(sblk_id));
                        ir_instr_ent_t *sent = sblk->instrs;
                        while (sent && !found) {
                            ir_instr_t *sinst = &sent->inst;
                            if (sinst->result.n > 0 && sinst->result.reg[0].id &&
                                strcmp(sinst->result.reg[0].id, ssa_id) == 0) {
                                char def_node[128];
                                snprintf(def_node, sizeof(def_node), "%s_%s_%d",
                                         func->name ? func->name : "anon",
                                         sblk_id, search_counter);
                                printf("    \"%s\" -> \"%s\" [color=blue];\n",
                                       def_node, src_node);
                                found = 1;
                            }
                            search_counter++;
                            sent = sent->next;
                        }
                    }
                }
            }

            ssa_counter++;
            ent = ent->next;
        }
    }

    printf("  }\n"); /* end function cluster */
}

/*
 * Emit DOT for data flow graphs (graph declarations).
 */
static void
emit_graph_dot(ir_graph_t *g)
{
    printf("  subgraph cluster_graph_%s {\n", g->name ? g->name : "anon");
    printf("    label=\"graph %s\";\n    style=filled;\n    color=lightyellow;\n",
           g->name ? g->name : "anon");

    /* Emit nodes */
    for (size_t i = 0; i < g->nnodes; i++) {
        char esc[256];
        dot_escape(g->nodes[i].func_ref, esc, sizeof(esc));
        printf("    g_%s_%s [label=\"%s\\n(%s)\" shape=box fillcolor=lightgreen style=filled];\n",
               g->name ? g->name : "anon", g->nodes[i].name,
               g->nodes[i].name, esc);
    }

    /* Emit edges */
    for (size_t i = 0; i < g->nedges; i++) {
        printf("    g_%s_%s -> g_%s_%s [label=\"%s→%s\" color=darkgreen];\n",
               g->name ? g->name : "anon",
               g->edges[i].src_node,
               g->name ? g->name : "anon",
               g->edges[i].dst_node,
               g->edges[i].src_port ? g->edges[i].src_port : "",
               g->edges[i].dst_port ? g->edges[i].dst_port : "");
    }

    printf("  }\n");
}

/*
 * Main entry point: generate DOT from an IR object
 */
int
ir_emit_dot(ir_object_t *obj)
{
    if (!obj) return -1;

    printf("digraph DFIR {\n");
    printf("  rankdir=TB;\n");
    printf("  node [fontname=\"Courier\" fontsize=10];\n");
    printf("  edge [fontname=\"Courier\" fontsize=8];\n");
    printf("  compound=true;\n\n");

    /* Function data flow graphs */
    ir_func_t *func = obj->funcs;
    while (func) {
        emit_func_dot(func);
        func = func->next;
    }

    /* Graph-level data flow */
    for (size_t i = 0; i < obj->ngraphs; i++) {
        emit_graph_dot(&obj->graphs[i]);
    }

    printf("}\n");
    return 0;
}

/*
 * Main: parse alang source and emit DOT
 */
#ifndef ALDB_NO_MAIN
int
main(int argc, char *argv[])
{
    if (argc < 2) {
        fprintf(stderr, "Usage: %s input.al [-o output.dot]\n", argv[0]);
        fprintf(stderr, "  Generates Graphviz DOT from alang DFIR\n");
        fprintf(stderr, "  Pipe through 'dot -Tpng' to create images\n");
        return 1;
    }

    /* Parse the source file */
    FILE *fp = fopen(argv[1], "r");
    if (!fp) {
        fprintf(stderr, "Error: cannot open %s\n", argv[1]);
        return 1;
    }

    st_t *ast = minica_parse(fp);
    fclose(fp);
    if (!ast) {
        fprintf(stderr, "Error: parse failed\n");
        return 1;
    }

    /* Compile to DFIR */
    ir_object_t *ir = compile_to_dfir(ast, 0, 0);  /* macOS, aarch64 */
    if (!ir) {
        fprintf(stderr, "Error: compilation failed\n");
        return 1;
    }

    /* Emit DOT */
    ir_emit_dot(ir);

    return 0;
}
#endif // ALDB_NO_MAIN
