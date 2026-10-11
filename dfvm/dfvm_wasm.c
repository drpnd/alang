/* dfvm_wasm.c — DFVM interpreter for WebAssembly (no libc)
 *
 * Compile: clang --target=wasm32 -O2 -nostdlib \
 *            -Wl,--no-entry -Wl,--export=dfvm_init \
 *            -Wl,--export=dfvm_load -Wl,--export=dfvm_run \
 *            -o dfvm.wasm dfvm_wasm.c
 *
 * JS API:
 *   const wasm = await WebAssembly.instantiate(buf, imports);
 *   const { dfvm_init, dfvm_load, dfvm_run } = wasm.instance.exports;
 *   dfvm_init();
 *   dfvm_load(bytecodePtr, len);
 *   dfvm_run();
 */

typedef unsigned char  uint8_t;
typedef unsigned int   uint32_t;
typedef   signed long  int64_t;
typedef          int   int32_t;

/* Memory regions (offsets in linear memory) */
#define BC_BASE     0x00000   /* bytecode buffer */
#define BC_SIZE     0x10000   /* 64KB */
#define STK_BASE    0x10000   /* operand stack: 65536 entries * 8 bytes */
#define LOC_BASE    0x90000   /* locals: 512 entries * 8 bytes */
#define CS_BASE     0x91000   /* call stack: 4096 entries * 24 bytes */
#define GLO_BASE    0xA2000   /* globals: 8192 entries * 8 bytes */
#define FRAMES_BASE 0xB2000   /* local frames pool: 64 * 4096 bytes */
#define BC_END      (BC_BASE + BC_SIZE)

/* VM state (globals) */
static int64_t vm_pc;
static int64_t vm_sp;
static int64_t vm_csp;
static int64_t vm_running;
static int64_t vm_loc;       /* current locals offset */
static int64_t vm_frame_idx;

/* DFVM opcodes */
enum {
    OP_CONST_I64 = 1, OP_CONST_STR = 3, OP_CONST_NULL = 4,
    OP_ADD = 16, OP_SUB = 17, OP_MUL = 18, OP_DIV = 19, OP_REM = 20,
    OP_NEG = 25,
    OP_EQ = 32, OP_NE = 33, OP_LT = 34, OP_LE = 35, OP_GT = 36, OP_GE = 37,
    OP_AND = 48, OP_OR = 49, OP_XOR = 50, OP_NOT = 51, OP_SHL = 52, OP_SHR = 53,
    OP_LOAD_LOCAL = 64, OP_STORE_LOCAL = 65,
    OP_LOAD_GLOBAL = 66, OP_STORE_GLOBAL = 67,
    OP_POP = 68,
    OP_BR = 80, OP_BR_TRUE = 81, OP_BR_FALSE = 82,
    OP_RET = 84,
    OP_CALL = 96, OP_CALL_BUILTIN = 97,
    OP_HALT = 255
};

/* JS import for printing */
__attribute__((import_module("env"), import_name("print_int")))
extern void js_print_int(int64_t val, int32_t newline);

/* Memory access helpers */
static uint8_t *bc_ptr(void) { return (uint8_t *)BC_BASE; }

static int64_t read_u16(void) {
    uint8_t *p = bc_ptr() + vm_pc;
    int64_t v = p[0] | (p[1] << 8);
    vm_pc += 2;
    return v;
}

static int64_t read_u32(void) {
    uint8_t *p = bc_ptr() + vm_pc;
    int64_t v = (int64_t)(uint32_t)(p[0] | (p[1] << 8) | (p[2] << 16) | (p[3] << 24));
    vm_pc += 4;
    return v;
}

static int64_t read_i64(void) {
    uint8_t *p = bc_ptr() + vm_pc;
    int64_t v;
    uint8_t *d = (uint8_t *)&v;
    d[0]=p[0]; d[1]=p[1]; d[2]=p[2]; d[3]=p[3];
    d[4]=p[4]; d[5]=p[5]; d[6]=p[6]; d[7]=p[7];
    vm_pc += 8;
    return v;
}

static void push(int64_t val) {
    *(int64_t *)(STK_BASE + vm_sp * 8) = val;
    vm_sp = vm_sp + 1;
}

static int64_t pop(void) {
    vm_sp = vm_sp - 1;
    return *(int64_t *)(STK_BASE + vm_sp * 8);
}

/* Exported: initialize VM state */
void dfvm_init(void) {
    vm_pc = 0;
    vm_sp = 0;
    vm_csp = 0;
    vm_running = 1;
    vm_loc = LOC_BASE;
    vm_frame_idx = 0;
}

/* Exported: set bytecode start offset (bytecode already in memory) */
void dfvm_load(int32_t offset, int32_t len) {
    vm_pc = offset;
}

/* Exported: main interpreter loop */
void dfvm_run(void) {
    while (vm_running) {
        uint8_t op = bc_ptr()[vm_pc];
        vm_pc = vm_pc + 1;
        int64_t a, b, v, off, idx, nargs, fnoff, bid;

        switch (op) {
        case OP_CONST_I64: push(read_i64()); break;
        case OP_CONST_STR: push(read_u32()); break;
        case OP_CONST_NULL: push(0); break;

        case OP_ADD: b=pop(); a=pop(); push(a+b); break;
        case OP_SUB: b=pop(); a=pop(); push(a-b); break;
        case OP_MUL: b=pop(); a=pop(); push(a*b); break;
        case OP_DIV: b=pop(); a=pop(); push(a/b); break;
        case OP_REM: b=pop(); a=pop(); push(a%b); break;
        case OP_NEG: b=pop(); push(-b); break;

        case OP_EQ: b=pop(); a=pop(); push(a==b?1:0); break;
        case OP_NE: b=pop(); a=pop(); push(a!=b?1:0); break;
        case OP_LT: b=pop(); a=pop(); push(a<b?1:0); break;
        case OP_LE: b=pop(); a=pop(); push(a<=b?1:0); break;
        case OP_GT: b=pop(); a=pop(); push(a>b?1:0); break;
        case OP_GE: b=pop(); a=pop(); push(a>=b?1:0); break;

        case OP_AND: b=pop(); a=pop(); push(a&b); break;
        case OP_OR:  b=pop(); a=pop(); push(a|b); break;
        case OP_XOR: b=pop(); a=pop(); push(a^b); break;
        case OP_NOT: a=pop(); push(a==0?1:0); break;
        case OP_SHL: b=pop(); a=pop(); push(a<<b); break;
        case OP_SHR: b=pop(); a=pop(); push(a>>b); break;

        case OP_LOAD_LOCAL:
            idx = read_u16();
            push(*(int64_t*)(vm_loc + idx * 8));
            break;
        case OP_STORE_LOCAL:
            idx = read_u16();
            *(int64_t*)(vm_loc + idx * 8) = pop();
            break;
        case OP_LOAD_GLOBAL:
            idx = read_u16();
            push(*(int64_t*)(GLO_BASE + idx * 8));
            break;
        case OP_STORE_GLOBAL:
            idx = read_u16();
            *(int64_t*)(GLO_BASE + idx * 8) = pop();
            break;
        case OP_POP:
            vm_sp = vm_sp - 1;
            break;

        case OP_BR:
            off = read_u32();
            vm_pc = off;
            break;
        case OP_BR_TRUE:
            off = read_u32();
            a = pop();
            if (a != 0) vm_pc = off;
            break;
        case OP_BR_FALSE:
            off = read_u32();
            a = pop();
            if (a == 0) vm_pc = off;
            break;

        case OP_RET:
            v = pop();
            if (vm_csp > 0) {
                vm_csp = vm_csp - 1;
                vm_pc = *(int64_t*)(CS_BASE + vm_csp * 24);
                vm_sp = *(int64_t*)(CS_BASE + vm_csp * 24 + 8);
                vm_loc = *(int64_t*)(CS_BASE + vm_csp * 24 + 16);
                push(v);
            } else {
                vm_running = 0;
            }
            break;

        case OP_CALL:
            fnoff = read_u32();
            nargs = bc_ptr()[vm_pc];
            vm_pc = vm_pc + 1;
            /* Save frame */
            *(int64_t*)(CS_BASE + vm_csp * 24) = vm_pc;
            *(int64_t*)(CS_BASE + vm_csp * 24 + 8) = vm_sp - nargs;
            *(int64_t*)(CS_BASE + vm_csp * 24 + 16) = vm_loc;
            vm_csp = vm_csp + 1;
            /* New locals frame */
            vm_loc = FRAMES_BASE + vm_frame_idx * 4096;
            vm_frame_idx = vm_frame_idx + 1;
            /* Copy args from stack to locals */
            {
                int64_t i;
                for (i = 0; i < nargs; i = i + 1) {
                    *(int64_t*)(vm_loc + i * 8) =
                        *(int64_t*)(STK_BASE + (vm_sp - nargs + i) * 8);
                }
            }
            vm_sp = vm_sp - nargs;
            vm_pc = fnoff;
            break;

        case OP_CALL_BUILTIN:
            bid = bc_ptr()[vm_pc];
            vm_pc = vm_pc + 1;
            nargs = bc_ptr()[vm_pc];
            vm_pc = vm_pc + 1;
            if (bid == 1) {
                v = pop();
                js_print_int(v, 1);
                push(0);
            } else if (bid == 2) {
                v = pop();
                js_print_int(v, 0);
                push(0);
            } else {
                vm_sp = vm_sp - nargs;
                push(0);
            }
            break;

        case OP_HALT:
            vm_running = 0;
            break;

        default:
            vm_running = 0;
            break;
        }
    }
}
