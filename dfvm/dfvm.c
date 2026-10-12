/* dfvm.c — Data Flow Virtual Machine interpreter (C implementation)
 *
 * Portable C implementation of the DFVM bytecode interpreter.
 * Can be compiled to native code or WebAssembly (wasm32).
 *
 * Compile (native):  cc -o dfvm dfvm.c
 * Compile (WASM):    clang --target=wasm32 -O2 -nostdlib \
 *                       -Wl,--no-entry -Wl,--export=dfvm_run_file \
 *                       -o dfvm.wasm dfvm.c
 *
 * Usage:  ./dfvm program.dfvm
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

/* === DFVM Bytecode Opcodes === */
enum {
    OP_CONST_I64   = 1,
    OP_CONST_STR   = 3,
    OP_CONST_NULL  = 4,
    OP_ADD    = 16, OP_SUB = 17, OP_MUL = 18, OP_DIV = 19, OP_REM = 20,
    OP_NEG    = 25,
    OP_EQ     = 32, OP_NE  = 33, OP_LT  = 34, OP_LE  = 35, OP_GT  = 36, OP_GE = 37,
    OP_AND    = 48, OP_OR  = 49, OP_XOR = 50, OP_NOT = 51, OP_SHL = 52, OP_SHR = 53,
    OP_LOAD_LOCAL  = 64, OP_STORE_LOCAL  = 65,
    OP_LOAD_GLOBAL = 66, OP_STORE_GLOBAL = 67,
    OP_POP = 68,
    OP_BR       = 80, OP_BR_TRUE = 81, OP_BR_FALSE = 82,
    OP_RET      = 84,
    OP_CALL     = 96, OP_CALL_BUILTIN = 97,
    OP_HALT     = 255
};

/* === VM State === */
typedef struct {
    uint8_t *bc;        /* bytecode pointer (past header) */
    int64_t  pc;        /* program counter */
    int64_t  sp;        /* stack pointer */
    int64_t  csp;       /* call stack pointer */
    int64_t  running;   /* 1 = running, 0 = halted */
    int64_t *stack;     /* operand stack */
    int64_t *locals;    /* current function locals */
    int64_t *globals;   /* global variables */
    /* call stack: each frame = {return_pc, return_sp, return_locals} */
    int64_t *cs_pc;     /* call stack: return PC */
    int64_t *cs_sp;     /* call stack: return SP */
    int64_t **cs_loc;   /* call stack: return locals ptr */
    uint8_t *str_table;  /* string table (after code section) */
} dfvm_t;

/* === Helpers === */
static int64_t read_u16(dfvm_t *vm) {
    int64_t v = vm->bc[vm->pc] | (vm->bc[vm->pc + 1] << 8);
    vm->pc += 2;
    return v;
}

static int64_t read_u32(dfvm_t *vm) {
    int64_t v = (int64_t)(uint32_t)(
        vm->bc[vm->pc] |
        (vm->bc[vm->pc + 1] << 8) |
        (vm->bc[vm->pc + 2] << 16) |
        (vm->bc[vm->pc + 3] << 24));
    vm->pc += 4;
    return v;
}

static int64_t read_i64(dfvm_t *vm) {
    int64_t v;
    memcpy(&v, vm->bc + vm->pc, 8);
    vm->pc += 8;
    return v;
}

static void push(dfvm_t *vm, int64_t val) {
    vm->stack[vm->sp++] = val;
}

static int64_t pop(dfvm_t *vm) {
    return vm->stack[--vm->sp];
}

/* === Print integer to stdout === */
static void print_int(int64_t val, int newline) {
    char buf[32];
    int pos = 30;
    int neg = 0;
    int64_t v = val;

    if (newline) buf[31] = '\n';
    if (v == 0) {
        buf[pos] = '0';
    } else {
        if (v < 0) { neg = 1; v = -v; }
        while (v > 0) {
            buf[pos--] = '0' + (int)(v % 10);
            v /= 10;
        }
        if (neg) buf[pos--] = '-';
    }
    int start = pos + 1;
    if (val == 0) start = 30;
    int len = (newline ? 32 : 31) - start;
    fwrite(buf + start, 1, len, stdout);
}

/* === Main interpreter loop === */
static void dfvm_run(dfvm_t *vm) {
    while (vm->running) {
        uint8_t op = vm->bc[vm->pc++];
        int64_t a, b, v, off, idx, nargs, fnoff, bid;

        switch (op) {
        /* === Constants === */
        case OP_CONST_I64:
            push(vm, read_i64(vm));
            break;
        case OP_CONST_STR:
            push(vm, read_u32(vm)); /* string table offset */
            break;
        case OP_CONST_NULL:
            push(vm, 0);
            break;

        /* === Arithmetic === */
        case OP_ADD:
            b = pop(vm); a = pop(vm); push(vm, a + b); break;
        case OP_SUB:
            b = pop(vm); a = pop(vm); push(vm, a - b); break;
        case OP_MUL:
            b = pop(vm); a = pop(vm); push(vm, a * b); break;
        case OP_DIV:
            b = pop(vm); a = pop(vm); push(vm, a / b); break;
        case OP_REM:
            b = pop(vm); a = pop(vm); push(vm, a % b); break;
        case OP_NEG:
            b = pop(vm); push(vm, -b); break;

        /* === Comparison === */
        case OP_EQ:
            b = pop(vm); a = pop(vm); push(vm, a == b ? 1 : 0); break;
        case OP_NE:
            b = pop(vm); a = pop(vm); push(vm, a != b ? 1 : 0); break;
        case OP_LT:
            b = pop(vm); a = pop(vm); push(vm, a < b ? 1 : 0); break;
        case OP_LE:
            b = pop(vm); a = pop(vm); push(vm, a <= b ? 1 : 0); break;
        case OP_GT:
            b = pop(vm); a = pop(vm); push(vm, a > b ? 1 : 0); break;
        case OP_GE:
            b = pop(vm); a = pop(vm); push(vm, a >= b ? 1 : 0); break;

        /* === Logic / Bitwise === */
        case OP_AND:
            b = pop(vm); a = pop(vm); push(vm, a & b); break;
        case OP_OR:
            b = pop(vm); a = pop(vm); push(vm, a | b); break;
        case OP_XOR:
            b = pop(vm); a = pop(vm); push(vm, a ^ b); break;
        case OP_NOT:
            a = pop(vm); push(vm, a == 0 ? 1 : 0); break;
        case OP_SHL:
            b = pop(vm); a = pop(vm); push(vm, a << b); break;
        case OP_SHR:
            b = pop(vm); a = pop(vm); push(vm, a >> b); break;

        /* === Memory === */
        case OP_LOAD_LOCAL:
            idx = read_u16(vm);
            push(vm, vm->locals[idx]);
            break;
        case OP_STORE_LOCAL:
            idx = read_u16(vm);
            vm->locals[idx] = pop(vm);
            break;
        case OP_LOAD_GLOBAL:
            idx = read_u16(vm);
            push(vm, vm->globals[idx]);
            break;
        case OP_STORE_GLOBAL:
            idx = read_u16(vm);
            vm->globals[idx] = pop(vm);
            break;
        case OP_POP:
            vm->sp--;
            break;

        /* === Control Flow === */
        case OP_BR:
            off = read_u32(vm);
            vm->pc = off;
            break;
        case OP_BR_TRUE:
            off = read_u32(vm);
            a = pop(vm);
            if (a != 0) vm->pc = off;
            break;
        case OP_BR_FALSE:
            off = read_u32(vm);
            a = pop(vm);
            if (a == 0) vm->pc = off;
            break;

        /* === Calls === */
        case OP_RET: {
            v = pop(vm);
            if (vm->csp > 0) {
                vm->csp--;
                vm->pc = vm->cs_pc[vm->csp];
                vm->sp = vm->cs_sp[vm->csp];
                vm->locals = vm->cs_loc[vm->csp];
                push(vm, v);
            } else {
                vm->running = 0;
            }
            break;
        }
        case OP_CALL: {
            fnoff = read_u32(vm);
            nargs = vm->bc[vm->pc++];
            /* Save frame */
            vm->cs_pc[vm->csp] = vm->pc;
            vm->cs_sp[vm->csp] = vm->sp - nargs;
            vm->cs_loc[vm->csp] = vm->locals;
            vm->csp++;
            /* New locals */
            vm->locals = calloc(512, sizeof(int64_t));
            /* Copy args from stack to locals */
            for (int64_t i = 0; i < nargs; i++) {
                vm->locals[i] = vm->stack[vm->sp - nargs + i];
            }
            vm->sp -= nargs;
            vm->pc = fnoff;
            break;
        }
        case OP_CALL_BUILTIN: {
            bid = vm->bc[vm->pc++];
            nargs = vm->bc[vm->pc++];
            if (bid == 1) {
                /* println (integer) */
                v = pop(vm);
                print_int(v, 1);
                push(vm, 0);
            } else if (bid == 2) {
                /* print (integer) */
                v = pop(vm);
                print_int(v, 0);
                push(vm, 0);
            } else if (bid == 4) {
                /* println (string) */
                v = pop(vm);
                if (vm->str_table) {
                    char *s = (char *)(vm->str_table + v);
                    fputs(s, stdout);
                    fputc('\n', stdout);
                }
                push(vm, 0);
            } else if (bid == 5) {
                /* print (string) */
                v = pop(vm);
                if (vm->str_table) {
                    fputs((char *)(vm->str_table + v), stdout);
                }
                push(vm, 0);
            } else if (bid == 6) {
                /* FADD: pop 2 float-bits, add, push result */
                int64_t b = pop(vm);
                int64_t a = pop(vm);
                double da, db, dr;
                memcpy(&da, &a, 8);
                memcpy(&db, &b, 8);
                dr = da + db;
                int64_t bits;
                memcpy(&bits, &dr, 8);
                push(vm, bits);
            } else if (bid == 7) {
                /* FSUB */
                int64_t b = pop(vm);
                int64_t a = pop(vm);
                double da, db, dr;
                memcpy(&da, &a, 8);
                memcpy(&db, &b, 8);
                dr = da - db;
                int64_t bits;
                memcpy(&bits, &dr, 8);
                push(vm, bits);
            } else if (bid == 8) {
                /* FMUL */
                int64_t b = pop(vm);
                int64_t a = pop(vm);
                double da, db, dr;
                memcpy(&da, &a, 8);
                memcpy(&db, &b, 8);
                dr = da * db;
                int64_t bits;
                memcpy(&bits, &dr, 8);
                push(vm, bits);
            } else if (bid == 9) {
                /* FDIV */
                int64_t b = pop(vm);
                int64_t a = pop(vm);
                double da, db, dr;
                memcpy(&da, &a, 8);
                memcpy(&db, &b, 8);
                dr = (db == 0.0) ? 0.0 : da / db;
                int64_t bits;
                memcpy(&bits, &dr, 8);
                push(vm, bits);
            } else if (bid == 10) {
                /* F2I: convert float-bits to integer */
                int64_t a = pop(vm);
                double da;
                memcpy(&da, &a, 8);
                push(vm, (int64_t)da);
            } else if (bid == 11) {
                /* I2F: convert integer to float-bits */
                int64_t a = pop(vm);
                double da = (double)a;
                int64_t bits;
                memcpy(&bits, &da, 8);
                push(vm, bits);
            } else if (bid == 12) {
                /* FPRINT: print float as integer (truncated) */
                int64_t a = pop(vm);
                double da;
                memcpy(&da, &a, 8);
                print_int((int64_t)da, 1);
                push(vm, 0);
            } else if (bid == 13) {
                /* MAKE_FLOAT: construct float from int_part, frac_val, frac_digits */
                int64_t fd = pop(vm);
                int64_t fv = pop(vm);
                int64_t ip = pop(vm);
                double result = (double)ip;
                if (fv > 0 && fd > 0) {
                    double divisor = 1.0;
                    for (int64_t i = 0; i < fd; i++) divisor *= 10.0;
                    result += (double)fv / divisor;
                }
                int64_t bits;
                memcpy(&bits, &result, 8);
                push(vm, bits);
            } else {
                /* Unknown builtin: drop args, push 0 */
                vm->sp -= nargs;
                push(vm, 0);
            }
            break;
        }

        /* === Halt === */
        case OP_HALT:
            vm->running = 0;
            break;

        default:
            fprintf(stderr, "DFVM: unknown opcode %d at pc=%lld\n", op, (long long)(vm->pc - 1));
            vm->running = 0;
            break;
        }
    }
}

/* === File loader and entry point === */
int dfvm_run_file(const char *path) {
    FILE *fp = fopen(path, "rb");
    if (!fp) {
        fprintf(stderr, "DFVM: cannot open %s\n", path);
        return 1;
    }

    /* Read file */
    fseek(fp, 0, SEEK_END);
    long fsize = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    uint8_t *data = malloc(fsize);
    fread(data, 1, fsize, fp);
    fclose(fp);

    /* Validate magic */
    if (fsize < 24 || memcmp(data, "DFVM", 4) != 0) {
        fprintf(stderr, "DFVM: invalid file format\n");
        free(data);
        return 1;
    }

    /* Parse header */
    /* Bytes 0-7: magic "DFVM" + padding (stored as u64) */
    /* Bytes 8-15: header size (u64, typically 24) */
    /* Bytes 16-23: reserved */
    int64_t header_size;
    memcpy(&header_size, data + 8, 8);
    if (header_size < 24) header_size = 24;

    /* Parse string table offset from header (bytes 16-23) */
    int64_t str_off;
    memcpy(&str_off, data + 16, 8);

    /* Set up VM */
    dfvm_t vm;
    memset(&vm, 0, sizeof(vm));
    vm.bc = data + header_size;
    if (str_off > header_size && str_off < fsize) {
        vm.str_table = data + str_off;
    } else {
        vm.str_table = NULL;
    }
    vm.pc = 0;
    vm.sp = 0;
    vm.csp = 0;
    vm.running = 1;
    vm.stack = calloc(65536, sizeof(int64_t));
    vm.locals = calloc(512, sizeof(int64_t));
    vm.globals = calloc(65536, sizeof(int64_t));
    vm.cs_pc = calloc(4096, sizeof(int64_t));
    vm.cs_sp = calloc(4096, sizeof(int64_t));
    vm.cs_loc = calloc(4096, sizeof(int64_t *));

    /* Run */
    dfvm_run(&vm);

    /* Cleanup */
    free(data);
    free(vm.stack);
    free(vm.locals);
    free(vm.globals);
    free(vm.cs_pc);
    free(vm.cs_sp);
    free(vm.cs_loc);

    return 0;
}

#ifdef DFVM_STANDALONE
int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "Usage: %s program.dfvm\n", argv[0]);
        return 1;
    }
    return dfvm_run_file(argv[1]);
}
#endif
