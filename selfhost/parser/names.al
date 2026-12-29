// alang self-hosting compiler (selfhost/parser.al): the names of numbers.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Names of numbers ===
//
// The numbers that stand for something in many places of the compiler, as
// constants: where the name stands, the compiler has the number.

// The types of tokens (g_tok_type, cur_type).  The value of a token
// (g_tok_val, cur_val) is the text of a name or a string, the number, the
// code of the operator (below), the number of the word (KW_), or the
// address of the two floats of a float literal.
const TK_EOF = 0          // the end of the file
const TK_IDENT = 1        // a name
const TK_INT = 2          // a whole number or a character
const TK_STR = 3          // a string
const TK_OP = 4           // an operator or a bracket
const TK_KW = 5           // a word of the language
const TK_FLOAT = 6        // a float

// The words of the language (check_keyword).
const KW_FN = 1
const KW_LET = 2
const KW_MUT = 3
const KW_IF = 4
const KW_ELSE = 5
const KW_WHILE = 6
const KW_FOR = 7
const KW_MATCH = 8
const KW_RETURN = 9
const KW_BREAK = 10
const KW_CONTINUE = 11
const KW_STRUCT = 12
const KW_ENUM = 13
const KW_EXTERN = 14
const KW_GRAPH = 15
const KW_CORO = 16
const KW_YIELD = 17
const KW_AWAIT = 18
const KW_IMPORT = 19
const KW_PUB = 20
const KW_USE = 21
const KW_MOD = 22
const KW_PACKAGE = 23
const KW_ROUTE = 24
const KW_EXTEND = 25
const KW_PIPELINE = 26
const KW_IN = 27
const KW_LOOP = 28

// The operators.  An operator of one character is the code of that
// character ('+', '{'), also in the nodes of the syntax tree; '~' there
// is the ! of a whole number.  These are the others (lex_op):
const OP_EQ = 15677                  // ==
const OP_FAT_ARROW = 15742           // =>
const OP_NE = 8645                   // !=
const OP_LE = 15485                  // <=
const OP_LEFT_ARROW = 15405          // <-
const OP_GE = 15997                  // >=
const OP_DOT_DOT = 11822             // ..
const OP_ADD_ASSIGN = 11069          // +=
const OP_ARROW = 11582               // ->
const OP_SUB_ASSIGN = 11581          // -=
const OP_MUL_ASSIGN = 10813          // *=
const OP_DIV_ASSIGN = 12093          // /=
const OP_MOD_ASSIGN = 9533           // %=
const OP_OR_OR = 31870               // ||
const OP_PIPE = 31862                // |>
const OP_AND_AND = 9798              // &&
const OP_AND_ASSIGN = 9789           // &=
const OP_XOR_ASSIGN = 24125          // ^=
const OP_OR_ASSIGN = 31805           // |=
const OP_SHR = 15854                 // >>
const OP_SHL = 15420                 // <<
const OP_SHL_ASSIGN = 3947581        // <<=
const OP_SHR_ASSIGN = 4058685        // >>=
const OP_COLON_COLON = 14906         // ::, in T::f (a function of an impl block)

// The kinds of the nodes of the syntax tree (ast_kind).  A node has the
// fields val, a, b and c (emit_node; read with ast_val, ast_a, ast_b and
// ast_c); what they hold is said here.
const ND_INT = 1            // a whole number val; a is 1 for true and false
const ND_STR = 2            // a string literal: val its text
const ND_IDENT = 3          // a name: val
const ND_CALL = 4           // NAME(ARGS): val the name, a the list of
                            //   arguments
const ND_BINOP = 5          // A OP B: val the operator, a and b
const ND_UNOP = 6           // OP A: val the operator (- ! ~), a
const ND_FIELD = 7          // A.NAME: val the name, a
const ND_INDEX = 8          // A[B]: a and b
const ND_ASSIGN = 9         // PLACE = VALUE: a the place, b the value
const ND_LET = 10           // let NAME: T = V, mut NAME = V: val the name, a
                            //   the type, b V, c 1 for mut
const ND_IF = 11            // if: a the condition, b the block, c the else
                            //   block
const ND_WHILE = 12         // while: a the condition, b the body, c its
                            //   contracts
const ND_FOR = 13           // for NAME in A..B: val the name, a and b, c the
                            //   body
const ND_RETURN = 14        // return: a the value
const ND_BREAK = 15         // break
const ND_CONTINUE = 16      // continue
const ND_MATCH = 17         // match: a the value, b the list of cases
const ND_CASE = 18          // an arm of a match: val its name, a the name it
                            //   binds, b the body, c the pattern
const ND_FUNC = 19          // fn: val the name, a the parameters, b the
                            //   results, c the body
const ND_LIST = 20          // an element of a list: a the element, b the rest
                            //   of the list
const ND_PARAM = 21         // a parameter or a result: val the name, a the
                            //   type
const ND_YIELD = 23         // yield: a the value
const ND_CORO = 24          // coro: the fields of a fn
const ND_AWAIT = 25         // await: a the value
const ND_FLOAT = 26         // a float literal: val the bits of the f64, a
                            //   those of the f32
const ND_CLOSURE = 27       // a closure: val the number of parameters, a the
                            //   parameters, b the body, c its node
                            //   CLOSURE_INFO
const ND_CLOSURE_INFO = 28  // of a closure: val 1 with a block, a the
                            //   results, b the names it uses
const ND_MAKE_SLICE = 29    // make([T], n): val the code of the type, a n; b
                            //   1 for frame([T], N), a slice in the frame of
                            //   a kernel fn
const ND_VIEW = 30          // view([T], address, n): val the code of the
                            //   type, a the address, b n
const ND_SUBSLICE = 31      // S[A..B]: a the slice, b and c the bounds
const ND_LET_MULTI = 32     // let (A, B) = CALL: val 1 for let, a the names,
                            //   b the call
const ND_CONV = 33          // a value on its way into another type: val the
                            //   type, a the value
const ND_DEREF = 34         // *P: a
const ND_ADDR = 35          // &PLACE: a
const ND_MAKE = 36          // make(T): val the type
const ND_STRUCT_LIT = 37    // NAME { FIELD: VALUE, ... }: val the name, a the
                            //   list of fields
const ND_SIZE_OF = 38       // __size_of(T): val the type
const ND_HEAP_COPY = 39     // a slice or a struct as the address of a copy on
                            //   the heap: a the value
const ND_HEAP_VALUE = 40    // the value at such an address, which is free
                            //   then: val the type, a the address
const ND_SEND_COPY = 41     // around a send of such an address: the copy goes
                            //   back when the channel does not take it
const ND_REGION = 42        // region { ... }: val the first node of the
                            //   block, a the body
const ND_TRY = 43           // E?: a
const ND_SLICE_LIT = 44     // [A, B, C]: a the list of elements
const ND_CONTRACT = 45      // a contract: val what it is, a the expression, b
                            //   the next one
const ND_METHOD = 46        // x.f(ARGS), a call of a method: val the name f,
                            //   a x, b the list of arguments; the pass
                            //   "Names and types" makes it a call of the
                            //   function T.f of an impl block (ck_method)
const ND_PAT = 47           // a pattern (=== Patterns ===): val its kind
                            //   (PT_), a, b and c as that says

// The kinds of patterns (the field val of a node ND_PAT).
const PT_ANY = 1            // _
const PT_NAME = 2           // a name, a: the pass "Names and types" makes
                            //   it a variant, a constant or a binding
const PT_BIND = 3           // a name that takes the value: a the name, b
                            //   its variable (ck_slot)
const PT_LIT = 4            // a literal: a its node (ND_INT, ND_STR)
const PT_RANGE = 5          // A..B, A..=B: a and b the nodes, c 1 with =
const PT_VARIANT = 6        // NAME(P, ...): a the name, b the list of the
                            //   patterns, c the number of the variant + 1
const PT_STRUCT = 7         // NAME { F: P, ... }: a the name, b the list of
                            //   fields (PT_FIELD), c 1 with ..
const PT_FIELD = 8          // F: P of a struct pattern: a the name, b P, c
                            //   the number of the field + 1
const PT_OR = 9             // P | Q | ...: b the list of the patterns

const ND_SELECT = 48        // select { ARMS } (=== Select ===): a the list of
                            //   arms (ND_CASE: val SL_..., a the left of <-,
                            //   c the channel, the value or the time, b the
                            //   body); the pass "Names and types" makes it
                            //   an if (sl_lower)
const ND_AS = 49            // the word a as a value of the type val, its bits
                            //   as they are (a value that a select took)

// The spec of a value of format, one word that the functions of the
// format text read (=== Formatting ===): the fill, a code point, in bits
// 0 to 20 (0 for a space), then these bits, and the kind, the bits of a
// narrow number, the width and the precision times their unit.
const FS_LEFT = 2097152              // <: to the left (bits 21 and 22)
const FS_RIGHT = 4194304             // >
const FS_CENTER = 6291456            // ^
const FS_PLUS = 8388608              // +: a sign also before 0 and more
const FS_ALT = 16777216              // #: 0x, 0o or 0b in front
const FS_ZERO = 33554432             // 0: zeros between sign and digits
const FS_PREC = 67108864             // there is a precision
const FS_KIND = 134217728            // times 1 x, 2 X, 3 o, 4 b, 5 ? (bits 27 to 29)
const FS_BITS = 1073741824           // times 1, 2, 3: a number of 8, 16, 32 bits with a sign (bits 30 and 31)
const FS_WIDTH = 4294967296          // times the width (bits 32 to 47)
const FS_PRECISION = 281474976710656 // times the precision (bits 48 to 62)

// The kinds of contracts (the field val of a node ND_CONTRACT; see
// contract_word and the list above it).
const CONTRACT_REQUIRES = 1 // requires E
const CONTRACT_ENSURES = 2  // ensures E
const CONTRACT_INVARIANT = 3 // invariant E
const CONTRACT_ASSERT = 4   // assert(E)
const CONTRACT_OLD = 6      // the let of the hidden variable of an old(X)
const CONTRACT_SECRET = 7   // secret NAME
const CONTRACT_DECREASES = 8 // decreases E
const CONTRACT_DEC_CHECK = 9 // the check of a decreases of a while
const CONTRACT_REPEATABLE = 10 // repeatable: the function gives the same
                            //   result for the same arguments, on the word of
                            //   its library (=== Memo ===); no expression
const CONTRACT_NEEDS = 11   // needs(W, ...): what the host of a node that
                            //   calls the function must have (=== Hosts that
                            //   a node needs ===); a is the text, a string

// The bytes of a fact of rp_note (repeat.al): the function, what, the
// global or function, the next fact + 1, and the guard of a call
// (needs.al).
const RP_FACT = 40

// The parts of the library that a graph names (gp_part_kind), and two
// more kinds of nodes that the compiler makes.
const PART_SOURCE = 1
const PART_SINK = 2
const PART_MAP = 3
const PART_FILTER = 4
const PART_REDUCE = 5
const PART_BROADCAST = 6
const PART_MERGE = 7
const PART_CONCAT = 8
const PART_SPLIT = 9
const PART_ROUTE = 10
const PART_PROGRAM_ROUTE = 11 // a route of the program
const PART_EACH = 12        // a function at the end of a chain
const PART_DELAY = 13       // delay(V): V first, then what it reads
const PART_SCAN = 14        // scan(F, FIRST): reduce that sends every step
const PART_ZIP = 15         // zip(F): F of one value of each of two edges
const PART_COMBINE = 16     // combine_latest(F): F of the newest of each
const PART_JOIN = 17        // join(KA, KB, N, F): F of values with one key
const PART_TICKS = 18       // ticks(MS): 0, 1, 2, ... every MS ms
const PART_WINDOW = 19      // window(N): the values in slices of N
const PART_WINDOW_MS = 20   // window_ms(MS): a slice of every MS ms
const PART_TIMEOUT = 21     // timeout(MS, V): V when MS ms pass without one
const PART_DEBOUNCE = 22    // debounce(MS): the last value of each burst
const PART_CHAIN = 24       // functions, map and filter run as one node
                            // (gp_fuse; the library's kind)
const PART_RESULTS = 23     // a function that gives Result<T, E>, with an
                            // edge for Ok and one for Err (the library's
                            // kind; the node's kind is 0)

// What a full edge does with a value sent to it (NAME = chan<T>(N, full:
// ...)), as the channel says it (dfvm_rt.al, "Channels"); latest is
// drop_oldest with one value.
const FULL_DROP_NEW = 1
const FULL_DROP_OLDEST = 2
const FULL_LATEST = 3

// The options of a node in its brackets, NAME[N, OPTION, ...]: how its
// copies take their values (gp_nopt +0), and what a failure in the node
// does (+16).
const ORDER_KEEP = 1        // ordered: the results in the order of the values
const ORDER_BY = 2          // by F: each value to the copy of its key
const FAIL_STOP = 1         // fail: stop, the whole graph stops (the default)
const FAIL_SKIP = 2         // fail: skip, the value is dropped
const FAIL_RESTART = 3      // fail: restart(K, MS), the copy starts again
const FAIL_EDGE = 4         // fail: EDGE, the text of the failure goes there

// The bits of GN_FLAGS, what a node of a graph is besides its name.
const NODE_GROUP = 1        // @HOST[]/NODE: its host is a group
const NODE_SPAWN = 2        // spawn NAME
const NODE_MEMO = 4         // NAME[memo]: a call that was done before is not
                            //   done again (=== Memo ===)

// What the place of a source or a sink names (gp_uri_kind).
const URI_TCP_LISTEN = 1    // tcp-listen:PORT
const URI_TCP = 2           // tcp:PORT
const URI_FILE = 3          // file:PATH
const URI_STDIN = 4
const URI_STDOUT = 5
const URI_UDP = 6           // udp:PORT
const URI_LISTEN = 7        // listen:PORT
const URI_STORE = 8         // store:NAME, a name of the store (lib/store.al)

// The instructions of DFVM by their numbers in the bytecode
// (dfvm/ASSEMBLY.md, "Instructions"; dfvm_mnemonic has their names in
// the assembly text).
const INS_PUSH_I64 = 1
const INS_PUSH_STR = 3
const INS_PUSH_NULL = 4
const INS_I64_ADD = 16
const INS_I64_SUB = 17
const INS_I64_MUL = 18
const INS_I64_DIV = 19
const INS_I64_REM = 20
const INS_I64_NEG = 25
const INS_I64_DIV_U = 26
const INS_I64_REM_U = 27
const INS_I64_EQ = 32
const INS_I64_NE = 33
const INS_I64_LT = 34
const INS_I64_LE = 35
const INS_I64_GT = 36
const INS_I64_GE = 37
const INS_I64_LT_U = 38
const INS_I64_LE_U = 39
const INS_I64_AND = 48
const INS_I64_OR = 49
const INS_I64_XOR = 50
const INS_I64_EQZ = 51
const INS_I64_SHL = 52
const INS_I64_SHR = 53
const INS_I64_SHR_U = 54
const INS_PUSH_LOCAL = 64
const INS_POP_LOCAL = 65
const INS_PUSH_GLOBAL = 66
const INS_POP_GLOBAL = 67
const INS_POP = 68
const INS_LOAD = 70
const INS_STORE = 71
const INS_BR = 80
const INS_BR_IF = 81
const INS_BR_IFZ = 82
const INS_RET = 84
const INS_RET2 = 85
const INS_PUSH_RET2 = 86
const INS_RETN = 87
const INS_PUSH_RETN = 88
const INS_CALL = 96
const INS_CALL_BUILTIN = 97
const INS_CALL_PTR = 98
const INS_SYSCALL = 99
const INS_YIELD = 144
const INS_CORO_RET = 145
const INS_HALT = 255

// The types of the loads and stores: the type byte of INS_LOAD and
// INS_STORE in the bytecode (dfvm_mem_name has their names in the
// assembly text).
const MT_I64 = 0
const MT_I32 = 4
const MT_I16 = 5
const MT_I8 = 6
const MT_U32 = 8
const MT_U16 = 9
const MT_U8 = 10
const MT_F32 = 11
const MT_BF16 = 12

// The builtins of DFVM by their numbers (call_builtin; bi_init has the
// name, the arguments and the type of each).  The next free number is
// 194.
const BI_PRINTLN_I64 = 1
const BI_PRINT_I64 = 2
const BI_UNKNOWN = 3
const BI_PRINTLN_STR = 4
const BI_PRINT_STR = 5
const BI_FADD = 6
const BI_FSUB = 7
const BI_FMUL = 8
const BI_FDIV = 9
const BI_F2I = 10
const BI_I2F = 11
const BI_FPRINT = 12
const BI_MAKE_F64 = 13
const BI_CORO_CREATE = 14
const BI_CORO_RESUME = 15
const BI_CORO_DONE = 16
const BI_CHAN_CREATE = 17
const BI_CHAN_SEND = 18
const BI_CHAN_RECV = 19
const BI_SCHED_CREATE = 20
const BI_SCHED_SPAWN = 21
const BI_SCHED_RUN = 22
const BI_CHAN_SEND_B = 23
const BI_CHAN_RECV_B = 24
const BI_STR_FMT_INT = 25
const BI_STR_CAT = 26
const BI_STR_CMP = 27
const BI_STR_LEN = 28
const BI_STR_EQ = 29
const BI_STR_AT = 30
const BI_ALLOC = 31
const BI_CORO_SELF = 32
const BI_CORO_SWITCH = 33
const BI_YIELD_TO = 34
const BI_CORO_PORT = 35
const BI_ALLOCA = 36
const BI_RELEASE = 37
const BI_PREFETCH = 38
const BI_REGION_CREATE = 39
const BI_REGION_ALLOC = 40
const BI_REGION_RESET = 41
const BI_REGION_DESTROY = 42
const BI_SLAB_CREATE = 43
const BI_SLAB_ALLOC = 44
const BI_SLAB_FREE = 45
const BI_SLAB_DESTROY = 46
const BI_MEM_LOAD_F32 = 47
const BI_MEM_STORE_F32 = 48
const BI_MEM_LOAD_BF16 = 49
const BI_OS_READ = 50
const BI_OS_WRITE = 51
const BI_OS_OPEN = 52
const BI_OS_CREATE = 53
const BI_OS_CLOSE = 54
const BI_OS_UNLINK = 55
const BI_OS_EXIT = 56
const BI_OS_MPROTECT = 57
const BI_OS_SEEK = 58
const BI_SOCKET_CREATE = 59
const BI_SOCKET_BIND = 60
const BI_SOCKET_LISTEN = 61
const BI_SOCKET_ACCEPT = 62
const BI_SOCKET_CONNECT = 63
const BI_SOCKET_SEND = 64
const BI_SOCKET_RECV = 65
const BI_SOCKET_SETSOCKOPT = 66
const BI_SOCKET_GETSOCKOPT = 67
const BI_SOCKET_INET = 68
const BI_OS_POLL = 69
const BI_OS_SET_NONBLOCK = 70
const BI_TARGET_OS = 71
const BI_TARGET_CPU = 72
const BI_CHAN_LEN = 73
const BI_OS_MAP_FILE = 74
const BI_CLOCK_NS = 75
const BI_SOCKET_PAIR = 76
const BI_SOCKET_PEERNAME = 77
const BI_MEM_GROW = 78
const BI_ATOMIC_LOAD = 80
const BI_ATOMIC_STORE = 81
const BI_ATOMIC_ADD = 82
const BI_ATOMIC_CAS = 83
const BI_ATOMIC_SWAP = 84
const BI_FENCE = 85
const BI_THREAD_SPAWN = 86
const BI_THREAD_WAIT = 87
const BI_THREAD_WAKE = 88
const BI_THREAD_YIELD = 89
const BI_CPU_COUNT = 90
const BI_PAR_FOR = 91
const BI_PAR_WORKERS = 92
const BI_PAR_SET_WORKERS = 93
const BI_CHAN_CLOSE = 94
const BI_CHAN_CAN_RECV = 95
const BI_CHAN_WAIT_RECV = 96
const BI_ALLOC_RECORD = 97
const BI_THREAD_START = 98
const BI_RT_DATA = 99
const BI_FSQRT = 100
const BI_VEC_DOT_F32 = 101
const BI_VEC_DOT_BF16_F32 = 102
const BI_VEC_SUM_F32 = 103
const BI_VEC_SUMSQ_F32 = 104
const BI_VEC_MAX_F32 = 105
const BI_VEC_ARGMAX_F32 = 106
const BI_VEC_ADD_F32 = 107
const BI_VEC_SUB_F32 = 108
const BI_VEC_MUL_F32 = 109
const BI_VEC_SCALE_F32 = 110
const BI_VEC_AXPY_F32 = 111
const BI_VEC_SQRT_F32 = 112
const BI_VEC_BF16_TO_F32 = 113
const BI_VEC_FILL_F32 = 114
const BI_VEC_MATVEC_BF16_F32 = 115
const BI_VEC_EXP_F32 = 116
const BI_VEC_TANH_F32 = 117
const BI_VEC_GELU_TANH_F32 = 118
const BI_VEC_F32_TO_Q8 = 119
const BI_VEC_BF16_TO_Q8 = 120
const BI_VEC_MATVEC_Q8 = 121
const BI_VEC_F32_TO_Q8K = 122   // vec_f32_to_q8k(dst, src, n): 8-bit vectors in blocks of 256
const BI_VEC_MATVEC_Q4K = 123   // vec_matvec_q4k(dst, w, x, rows, cols): Q4_K rows times a q8k vector
const BI_VEC_MATVEC_Q6K = 124   // vec_matvec_q6k(dst, w, x, rows, cols): Q6_K rows times a q8k vector
const BI_VEC_MATVEC_Q4_0 = 125  // vec_matvec_q4_0(dst, w, x, rows, cols): Q4_0 rows times a q8 vector
const BI_SCHED_SET_WORKERS = 140
const BI_F32_ROUND = 141
const BI_BOUNDS_FAIL = 142
const BI_IO_WAIT = 143
const BI_CHAN_TAKE = 144
const BI_U2F = 145
const BI_F2U = 146
const BI_PRINT_NUM = 147
const BI_STR_FMT_U64 = 148
const BI_STR_FMT_F64 = 149
const BI_STR_FMT_F32 = 150
const BI_FLT = 151
const BI_FLE = 152
const BI_FGT = 153
const BI_FGE = 154
const BI_FEQ = 155
const BI_F64_BITS = 156
const BI_F64_FROM_BITS = 157
const BI_HEAP_ALLOC = 158
const BI_HEAP_FREE = 159
const BI_CHAN_SEND_N = 160
const BI_CHAN_RECV_N = 161
const BI_OS_ALLOC = 162
const BI_OS_RELEASE = 163
const BI_ARENA_NEW = 164
const BI_ARENA_TAKE = 165
const BI_ARENA_FREE = 166
const BI_ARENA_STR = 167
const BI_CHAN_FREE = 168
const BI_OS_TIME = 169
const BI_OS_ENTROPY = 170
const BI_OS_SYNC = 171
const BI_OS_TRUNCATE = 172
const BI_OS_RUSAGE = 173
const BI_TIME_NS = 174
const BI_RANDOM = 175
const BI_MEM_PEAK = 176
const BI_OS_FORK = 177
const BI_OS_EXEC = 178
const BI_OS_WAIT = 179
const BI_OS_DUP2 = 180
const BI_SOCKET_SENDTO = 181
const BI_SOCKET_RECVFROM = 182
const BI_IO_WAIT_UNTIL = 183
const BI_HASH_STR = 184
const BI_CATCH_SET = 185     // catch_set(buf): 0, or the code of a catch_jump to buf
const BI_CATCH_JUMP = 186    // catch_jump(buf, code): back to the catch_set of buf
const BI_SELECT = 187        // select(s): the arm of the select of the record s that went (dfvm_rt.al, "select")
const BI_SELECT_TRY = 188    // select_try(s): the same without waiting: -1 when no arm can go
const BI_POPCOUNT = 189      // popcount(x): the number of bits of x that are 1
const BI_CLZ = 190           // clz(x): the number of 0 bits above the highest 1 bit of x; 64 for 0
const BI_CTZ = 191           // ctz(x): the number of 0 bits below the lowest 1 bit of x; 64 for 0
const BI_OS_GETPID = 192     // os_getpid(): the number of the process
const BI_OS_PROC_USAGE = 193 // os_proc_usage(pid, address): macOS: what the kernel counts for a process
const BI_OS_MKDIR = 194      // os_mkdir(path, mode): a new directory
const BI_OS_RENAME = 195     // os_rename(from, to): a file or directory gets another name, in one step
const BI_OS_RMDIR = 196      // os_rmdir(path): an empty directory is gone
const BI_OS_READDIR = 197    // os_readdir(fd, buffer, size, place): the next entries of a directory, as the system writes them
const BI_OS_CREATE_NEW = 198 // os_create_new(path, mode): a new file to write, and an error when there is one
const BI_OS_FLOCK = 199      // os_flock(fd, how): flock, a lock on the whole file
const BI_TARGET_HAS = 200    // target_has(): what the linked extern fns need, the words of needs ("mlx"), a string
const BI_OS_GETUID = 201   // os_getuid(): the user of the process (getuid)
const BI_OS_GETGID = 202   // os_getgid(): its group (getgid)
const BI_OS_SETSID = 203   // os_setsid(): a session of its own (setsid)
const BI_OS_KILL = 204     // os_kill(pid, signal): a signal for a process or, with -pid, a group (kill)
const BI_OS_CHDIR = 205    // os_chdir(path): another working folder (chdir)
const BI_OS_GETRLIMIT = 206 // os_getrlimit(resource, address): a limit of the process, 16 bytes (getrlimit)
const BI_OS_SETITIMER = 207 // os_setitimer(which, new, old): a timer of the process (setitimer)
const BI_OS_FCNTL = 208    // os_fcntl(fd, command, value): fcntl
const BI_OS_IOCTL = 209    // os_ioctl(fd, request, address): ioctl
const BI_OS_LINK = 210     // os_link(from, to): a second name for a file (link; linkat on aarch64 Linux)
const BI_OS_FSTAT = 211    // os_fstat(fd, address): what the system knows of an open file, in its layout (fstat)
const BI_OS_WAIT_TRY = 212 // os_wait_try(pid, address): os_wait that does not wait (wait4 with WNOHANG)
const BI_OS_UNMOUNT = 213  // os_unmount(path, flags): unmount (umount2 on Linux)
const BI_OS_SIGMASK = 214  // os_sigmask(how, set, old): the signals that wait (sigprocmask)
const BI_SOCKET_SHUTDOWN = 215 // socket_shutdown(fd, how): no more sending, receiving or both (shutdown)
const BI_SOCKET_SENDMSG = 216 // socket_sendmsg(fd, message, flags): sendmsg
const BI_SOCKET_RECVMSG = 217 // socket_recvmsg(fd, message, flags): recvmsg
