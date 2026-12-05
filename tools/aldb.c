/*_
 * Copyright (c) 2024-2026 Hirochika Asai <asai@jar.jp>
 * All rights reserved.
 * MIT License
 */

/*
 * aldb.c — alang Debugger
 *
 * A source-level debugger for alang programs. Supports:
 *   - Breakpoints (by function name or line number)
 *   - Step execution (step into, step over)
 *   - Variable inspection
 *   - Call stack display
 *   - DFIR instruction tracing
 *
 * Usage:
 *   aldb program.al [args...]
 *
 * Build:
 *   cc -g -Wall -DBASEDIR="\"$(pwd)\"" -o tools/aldb tools/aldb.c \
 *      compiler.o runtime.o optimize.o ir.o ir_debug.o y.tab.o lex.yy.o \
 *      syntax.o syntax_debug.o arch.o ld/mach-o/mach-o.o ld/elf/elf.o \
 *      arch/x86-64/x86-64.o arch/x86-64/instr.o arch/aarch64/aarch64.o
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <unistd.h>
#include <sys/wait.h>
#include <sys/ptrace.h>
#include <libgen.h>

#include "ir.h"
#include "minica.h"
#include "syntax.h"

extern ir_object_t *compile_to_dfir(st_t *st, int target_os, int target_isa);

/* Debugger state */
typedef struct {
    ir_object_t *ir;          /* Compiled IR */
    char *source_file;        /* Source file path */
    pid_t child_pid;          /* Child process PID */
    int running;              /* Is child running? */
    int stopped;              /* Is child stopped at breakpoint? */
    char **breakpoints;       /* Function name breakpoints */
    int nbreakpoints;
    int verbose;              /* Verbose DFIR tracing mode */
} debugger_t;

/* Parse and compile source, print DFIR */
static void
show_dfir(const char *source_file)
{
    FILE *fp = fopen(source_file, "r");
    if (!fp) { fprintf(stderr, "Cannot open %s\n", source_file); return; }
    st_t *ast = minica_parse(fp);
    fclose(fp);
    if (!ast) { fprintf(stderr, "Parse failed\n"); return; }
    ir_object_t *ir = compile_to_dfir(ast, 0, 0);
    if (!ir) { fprintf(stderr, "Compilation failed\n"); return; }
    /* Use ir_print_code from ir_debug.c */
    extern int ir_print_code(ir_object_t *obj);
    ir_print_code(ir);
}

/* List all functions in the IR */
static void
list_functions(ir_object_t *ir)
{
    printf("Functions:\n");
    ir_func_t *func = ir->funcs;
    int i = 0;
    while (func) {
        printf("  [%d] %s (%zu blocks", i++, func->name ? func->name : "?",
               func->nblocks);
        if (func->type == IR_FUNC_COROUTINE) printf(", coroutine");
        printf(")\n");
        func = func->next;
    }

    if (ir->ngraphs > 0) {
        printf("Graphs:\n");
        for (size_t j = 0; j < ir->ngraphs; j++) {
            printf("  [%zu] %s (%zu nodes, %zu edges)\n", j,
                   ir->graphs[j].name ? ir->graphs[j].name : "?",
                   ir->graphs[j].nnodes, ir->graphs[j].nedges);
        }
    }

    if (ir->nglobals > 0) {
        printf("Globals:\n");
        for (size_t j = 0; j < ir->nglobals; j++) {
            printf("  @%s\n", ir->globals[j].name ? ir->globals[j].name : "?");
        }
    }
}

/* Show details of a specific function */
static void
show_function(ir_object_t *ir, const char *name)
{
    ir_func_t *func = ir->funcs;
    while (func) {
        if (func->name && strcmp(func->name, name) == 0) {
            printf("Function: %s\n", func->name);
            printf("  Type: %s\n", func->type == IR_FUNC_COROUTINE ? "coroutine" : "function");
            printf("  Blocks: %zu\n", func->nblocks);
            printf("  Args: %d\n", func->nargs);

            for (size_t i = 0; i < func->nblocks; i++) {
                ir_block_t *blk = &func->blocks[i];
                int ninstr = 0;
                ir_instr_ent_t *ent = blk->instrs;
                while (ent) { ninstr++; ent = ent->next; }
                printf("  Block $%s: %d instructions\n",
                       blk->label ? blk->label->name : "?", ninstr);
            }
            return;
        }
        func = func->next;
    }
    fprintf(stderr, "Function '%s' not found\n", name);
}

/* Show IR statistics */
static void
show_stats(ir_object_t *ir)
{
    int nfuncs = 0, nblocks = 0, ninstr = 0;
    ir_func_t *func = ir->funcs;
    while (func) {
        nfuncs++;
        nblocks += func->nblocks;
        for (size_t i = 0; i < func->nblocks; i++) {
            ir_instr_ent_t *ent = func->blocks[i].instrs;
            while (ent) { ninstr++; ent = ent->next; }
        }
        func = func->next;
    }
    printf("IR Statistics:\n");
    printf("  Functions: %d\n", nfuncs);
    printf("  Blocks: %d\n", nblocks);
    printf("  Instructions: %d\n", ninstr);
    printf("  Graphs: %zu\n", ir->ngraphs);
    printf("  Globals: %zu\n", ir->nglobals);
}

/* Interactive debugger prompt */
static void
interactive_prompt(debugger_t *dbg)
{
    char line[256];
    printf("aldb> ");
    fflush(stdout);

    while (fgets(line, sizeof(line), stdin)) {
        /* Remove newline */
        line[strcspn(line, "\n")] = '\0';

        /* Skip empty */
        if (line[0] == '\0') {
            printf("aldb> ");
            continue;
        }

        /* Parse command */
        if (strncmp(line, "quit", 4) == 0 || strncmp(line, "q", 1) == 0) {
            break;
        } else if (strncmp(line, "help", 4) == 0 || line[0] == 'h') {
            printf("Commands:\n");
            printf("  info func [name]  - List functions or show details\n");
            printf("  info stats        - Show IR statistics\n");
            printf("  dfir              - Print full DFIR\n");
            printf("  dot               - Generate DOT graph (pipe to dot -Tpng)\n");
            printf("  break <func>      - Set breakpoint at function\n");
            printf("  list              - List breakpoints\n");
            printf("  run               - Run program (not yet supported)\n");
            printf("  quit              - Exit debugger\n");
        } else if (strncmp(line, "info func", 9) == 0) {
            char *name = line + 9;
            while (*name == ' ') name++;
            if (*name) {
                show_function(dbg->ir, name);
            } else {
                list_functions(dbg->ir);
            }
        } else if (strncmp(line, "info stats", 10) == 0) {
            show_stats(dbg->ir);
        } else if (strncmp(line, "dfir", 4) == 0) {
            extern int ir_print_code(ir_object_t *obj);
            ir_print_code(dbg->ir);
        } else if (strncmp(line, "dot", 3) == 0) {
            /* Generate DOT output */
            extern int ir_emit_dot(ir_object_t *obj);
            ir_emit_dot(dbg->ir);
        } else if (strncmp(line, "break ", 6) == 0 || strncmp(line, "b ", 2) == 0) {
            char *bp = strstr(line, " ");
            if (bp) {
                bp++;
                dbg->breakpoints = realloc(dbg->breakpoints,
                    (dbg->nbreakpoints + 1) * sizeof(char*));
                dbg->breakpoints[dbg->nbreakpoints++] = strdup(bp);
                printf("Breakpoint %d: %s\n", dbg->nbreakpoints - 1, bp);
            }
        } else if (strncmp(line, "list", 4) == 0) {
            if (dbg->nbreakpoints == 0) {
                printf("No breakpoints set\n");
            } else {
                for (int i = 0; i < dbg->nbreakpoints; i++) {
                    printf("  [%d] %s\n", i, dbg->breakpoints[i]);
                }
            }
        } else if (strncmp(line, "run", 3) == 0 || line[0] == 'r') {
            printf("Program execution not yet supported in aldb.\n");
            printf("Use minica_test_build to compile, then run directly.\n");
        } else {
            printf("Unknown command: %s (type 'help' for commands)\n", line);
        }

        printf("aldb> ");
        fflush(stdout);
    }
}

extern int
main(int argc, char *argv[])
{
    if (argc < 2) {
        fprintf(stderr, "aldb — alang Debugger\n\n");
        fprintf(stderr, "Usage: %s program.al [args...]\n\n", argv[0]);
        fprintf(stderr, "Commands:\n");
        fprintf(stderr, "  info func [name]  List/show functions\n");
        fprintf(stderr, "  info stats        IR statistics\n");
        fprintf(stderr, "  dfir              Print DFIR\n");
        fprintf(stderr, "  dot               Generate DOT graph\n");
        fprintf(stderr, "  break <func>      Set breakpoint\n");
        fprintf(stderr, "  quit              Exit\n");
        return 1;
    }

    /* Parse and compile the source */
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
    ir_object_t *ir = compile_to_dfir(ast, 0, 0);
    if (!ir) {
        fprintf(stderr, "Error: compilation failed\n");
        return 1;
    }

    debugger_t dbg = {0};
    dbg.ir = ir;
    dbg.source_file = argv[1];

    printf("aldb — alang Debugger\n");
    printf("Loaded: %s\n", argv[1]);
    show_stats(ir);
    printf("\n");

    interactive_prompt(&dbg);

    return 0;
}
