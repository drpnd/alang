// alang self-hosting compiler (selfhost/parser.al): memo, and the store in a graph.
// One of the files that parser.al takes in with import; its header says
// how they go together.

// === Memo ===
//
// The store (lib/store.al) in a graph:
//
//   rows |> render[4, memo] |> brightness |> sink("store:runs/brightness")
//   source("store:runs/brightness") |> show
//
// NAME[memo]: a call of the node that was done before is not done again.
// The library (lib/graph_store.al, which do_parse takes in for such a
// program) keeps for each call, the code of the node and the value it
// read, what the node sent for it, and gives that back the next time.  So
// the compiler takes memo only where the same value must give the same
// result, and says which rule a node breaks (mm_check_node, mm_code):
//
// - the node is a function of one value, map(F) or filter(F): it reads one
//   edge, writes one (two for a function that gives a Result), and keeps
//   nothing from one value to the next.  A coroutine may keep something,
//   and so may the other parts; a node with state does;
// - its code, with the functions that it calls, uses no clock and no
//   chance, reads no file and no socket, changes no global and reads none
//   that the program changes, and calls an extern fn only when that one is
//   repeatable.  A function that says repeatable after its results is not
//   looked into: its library says that the same arguments give the same
//   result, whatever it reads (the objects of the store never change);
// - F is the name of a function or a closure that uses no value of the
//   graph, so the value of the edge is all that the call depends on;
// - the values it reads and writes are bytes that mean the same in every
//   run: numbers, bool, string, msg and structs of numbers.
//
// On a group of hosts (@HOST[]/NAME[memo]) the daemon that runs the graph
// keeps the calls, not the hosts: it looks a value up before it gives it
// to a host, and a call that was done is done on no host
// (dfvm/daemon/DAEMON.md, "The store in a graph").
//
// The node gets the call graph_memo(graph.nI, ID, CODE, FLOATS, ERR, REFS,
// REFS1): ID is the id of the program, the SHA-256 of the texts that the
// compiler read for it; CODE names the code of the node in the program (F
// for a function F, also as map(F); filter(F); GRAPH.nI for a closure);
// FLOATS is 1 when the code computes with floats or calls an extern fn,
// and then the processor is a part of the key; ERR is 1 for a function
// that gives a Result (a call that gave Err is not kept); REFS and REFS1
// say where the references to objects of the store are in a value of the
// first and of the second edge it writes ("8b,56o": the byte and b for a
// Ref<T> of a blob, t for a Ref<Tree>, o for a StoreObj).
//
// source("store:NAME") and sink("store:NAME"), the place written as a
// string, get || graph_store_io(KIND, graph.nI, URI, FORM, BYTES, NUM,
// TYPE): FORM 0 is a blob of the values of the edge, BYTES each as [T]
// holds them (NUM 1 a whole number with a sign, 2 without, 3 an f32, 0 the
// bytes as they are), 1 a tree whose entries are blobs (the edge carries
// Ref<T>), 2 one of trees (Ref<Tree>), 3 one of any objects (StoreObj).
// TYPE spells the type of the blob, or of the blobs of the entries, by its
// layout: "[f32]", "[struct{row:i64,sum:f64}]".

// --- SHA-256, for the id of a program ---

let g_sha_k: i64 = 0        // its 64 constants
let g_sha_h: i64 = 0        // the 8 words of the state
let g_sha_buf: i64 = 0      // the block that fills, 64 bytes
let g_sha_n: i64 = 0        // how many bytes of it are there
let g_sha_len: i64 = 0      // the bytes so far
let g_sha_w: i64 = 0        // the 64 words of a block

// Four constants from number i on.
fn sha_k4(i: i64, a: i64, b: i64, c: i64, d: i64) (r: i64)
{
    __mem_store(g_sha_k + i * 8, a)
    __mem_store(g_sha_k + i * 8 + 8, b)
    __mem_store(g_sha_k + i * 8 + 16, c)
    __mem_store(g_sha_k + i * 8 + 24, d)
    mut r = 0
}

// A new hash.
fn sha_init() (r: i64)
{
    if g_sha_k == 0 {
        mut g_sha_k = malloc(512)
        mut g_sha_h = malloc(64)
        mut g_sha_buf = malloc(64)
        mut g_sha_w = malloc(512)
        mut r = sha_k4(0, 0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5)
        mut r = sha_k4(4, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5)
        mut r = sha_k4(8, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3)
        mut r = sha_k4(12, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174)
        mut r = sha_k4(16, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc)
        mut r = sha_k4(20, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da)
        mut r = sha_k4(24, 0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7)
        mut r = sha_k4(28, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967)
        mut r = sha_k4(32, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13)
        mut r = sha_k4(36, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85)
        mut r = sha_k4(40, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3)
        mut r = sha_k4(44, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070)
        mut r = sha_k4(48, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5)
        mut r = sha_k4(52, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3)
        mut r = sha_k4(56, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208)
        mut r = sha_k4(60, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2)
    }
    __mem_store(g_sha_h, 0x6a09e667)
    __mem_store(g_sha_h + 8, 0xbb67ae85)
    __mem_store(g_sha_h + 16, 0x3c6ef372)
    __mem_store(g_sha_h + 24, 0xa54ff53a)
    __mem_store(g_sha_h + 32, 0x510e527f)
    __mem_store(g_sha_h + 40, 0x9b05688c)
    __mem_store(g_sha_h + 48, 0x1f83d9ab)
    __mem_store(g_sha_h + 56, 0x5be0cd19)
    mut g_sha_n = 0
    mut g_sha_len = 0
    mut r = 0
}

// x, a word of 32 bits, turned right by n bits.
fn sha_rotr(x: i64, n: i64) (r: i64)
{
    mut r = ((x >> n) | (x << (32 - n))) & 4294967295
}

// The block of 64 bytes in g_sha_buf goes into the state.
fn sha_block() (r: i64)
{
    let i: i64 = 0
    let a: i64 = 0
    let b: i64 = 0
    let c: i64 = 0
    let d: i64 = 0
    let e: i64 = 0
    let f: i64 = 0
    let g: i64 = 0
    let h: i64 = 0
    let s0: i64 = 0
    let s1: i64 = 0
    let t1: i64 = 0
    let t2: i64 = 0
    let x: i64 = 0
    let y: i64 = 0
    while i < 16 {
        mut x = (__byte_load(g_sha_buf, i * 4) << 24) | (__byte_load(g_sha_buf, i * 4 + 1) << 16)
        mut x = x | (__byte_load(g_sha_buf, i * 4 + 2) << 8) | __byte_load(g_sha_buf, i * 4 + 3)
        __mem_store(g_sha_w + i * 8, x)
        mut i = i + 1
    }
    while i < 64 {
        mut x = __mem_load(g_sha_w + (i - 15) * 8)
        mut y = __mem_load(g_sha_w + (i - 2) * 8)
        mut s0 = sha_rotr(x, 7) ^ sha_rotr(x, 18) ^ (x >> 3)
        mut s1 = sha_rotr(y, 17) ^ sha_rotr(y, 19) ^ (y >> 10)
        __mem_store(g_sha_w + i * 8, (__mem_load(g_sha_w + (i - 16) * 8) + s0 + __mem_load(g_sha_w + (i - 7) * 8) + s1) & 4294967295)
        mut i = i + 1
    }
    mut a = __mem_load(g_sha_h)
    mut b = __mem_load(g_sha_h + 8)
    mut c = __mem_load(g_sha_h + 16)
    mut d = __mem_load(g_sha_h + 24)
    mut e = __mem_load(g_sha_h + 32)
    mut f = __mem_load(g_sha_h + 40)
    mut g = __mem_load(g_sha_h + 48)
    mut h = __mem_load(g_sha_h + 56)
    mut i = 0
    while i < 64 {
        mut s1 = sha_rotr(e, 6) ^ sha_rotr(e, 11) ^ sha_rotr(e, 25)
        mut t1 = (h + s1 + ((e & f) ^ ((e ^ 4294967295) & g)) + __mem_load(g_sha_k + i * 8) + __mem_load(g_sha_w + i * 8)) & 4294967295
        mut s0 = sha_rotr(a, 2) ^ sha_rotr(a, 13) ^ sha_rotr(a, 22)
        mut t2 = (s0 + ((a & b) ^ (a & c) ^ (b & c))) & 4294967295
        mut h = g
        mut g = f
        mut f = e
        mut e = (d + t1) & 4294967295
        mut d = c
        mut c = b
        mut b = a
        mut a = (t1 + t2) & 4294967295
        mut i = i + 1
    }
    __mem_store(g_sha_h, (__mem_load(g_sha_h) + a) & 4294967295)
    __mem_store(g_sha_h + 8, (__mem_load(g_sha_h + 8) + b) & 4294967295)
    __mem_store(g_sha_h + 16, (__mem_load(g_sha_h + 16) + c) & 4294967295)
    __mem_store(g_sha_h + 24, (__mem_load(g_sha_h + 24) + d) & 4294967295)
    __mem_store(g_sha_h + 32, (__mem_load(g_sha_h + 32) + e) & 4294967295)
    __mem_store(g_sha_h + 40, (__mem_load(g_sha_h + 40) + f) & 4294967295)
    __mem_store(g_sha_h + 48, (__mem_load(g_sha_h + 48) + g) & 4294967295)
    __mem_store(g_sha_h + 56, (__mem_load(g_sha_h + 56) + h) & 4294967295)
    mut g_sha_n = 0
    mut r = 0
}

// One more byte.
fn sha_byte(v: i64) (r: i64)
{
    __byte_store(g_sha_buf, g_sha_n, v)
    mut g_sha_n = g_sha_n + 1
    mut g_sha_len = g_sha_len + 1
    mut r = 0
    if g_sha_n == 64 { mut r = sha_block() }
}

// n more bytes, at the address p.
fn sha_add(p: i64, n: i64) (r: i64)
{
    let i: i64 = 0
    while i < n {
        mut r = sha_byte(__byte_load(p, i))
        mut i = i + 1
    }
    mut r = 0
}

// The hash of what came, as 64 hex digits (a new string).
fn sha_end() (r: string)
{
    let bits: i64 = 0
    let i: i64 = 0
    let v: i64 = 0
    let out: i64 = 0
    let digits: string = "0123456789abcdef"
    mut bits = g_sha_len * 8
    mut i = sha_byte(128)
    while g_sha_n != 56 { mut i = sha_byte(0) }
    mut i = 7
    while i >= 0 {
        mut v = sha_byte((bits >> (i * 8)) & 255)
        mut i = i - 1
    }
    mut out = malloc(72)
    mut i = 0
    while i < 32 {
        mut v = (__mem_load(g_sha_h + (i / 4) * 8) >> (24 - (i % 4) * 8)) & 255
        __byte_store(out, i * 2, __byte_load(digits, v >> 4))
        __byte_store(out, i * 2 + 1, __byte_load(digits, v & 15))
        mut i = i + 1
    }
    __byte_store(out, 64, 0)
    mut r = out
}

// --- the id of the program ---

let g_mm_files: i64 = 0     // how many texts the program is: the files
                            //   that were read when its graphs were written
                            //   (the texts that the compiler makes for the
                            //   nodes of graphs are no files)
let g_mm_id: string = 0     // its id, once it is asked for

// The id of the program: the SHA-256 of its texts in the order in which
// the compiler read them, each behind the 8 bytes of its length.  The
// prelude and the text of format are among them.  The names of the files
// are not: the same texts are the same program wherever they lie.
fn mm_program_id() (r: string)
{
    let i: i64 = 0
    let j: i64 = 0
    let n: i64 = 0
    if g_mm_id == 0 {
        mut r = sha_init()
        while i < g_mm_files && i < g_file_n {
            mut n = __mem_load(g_file_len + i * 8)
            mut j = 0
            while j < 8 {
                mut r = sha_byte((n >> (j * 8)) & 255)
                mut j = j + 1
            }
            mut r = sha_add(__mem_load(g_file_src + i * 8), n)
            mut i = i + 1
        }
        mut g_mm_id = sha_end()
    }
    mut r = g_mm_id
}

// --- what a value holds ---

// What the type t is to the store: 1 a Ref<T> of a blob, 2 a Ref<Tree>,
// 3 a StoreObj, 0 anything else (the structs of lib/store.al, by name).
fn mm_ref_kind(t: i64) (r: i64)
{
    let name: string = 0
    mut r = 0
    if code_is_struct(t) == 1 {
        mut name = __mem_load(g_st_name + ty_of(t) * 8)
        if uri_starts_with(name, "Ref<") == 1 {
            mut r = 1
            if my_str_eq(name, "Ref<Tree>") == 1 { mut r = 2 }
        }
        if my_str_eq(name, "StoreObj") == 1 { mut r = 3 }
    }
}

// The type T of a Ref<T>, t; 0 when the compiler does not know it.
fn mm_ref_elem(t: i64) (r: i64)
{
    let k: i64 = 0
    mut r = 0
    mut k = gt_app_of(t)
    if k >= 0 {
        if __mem_load(g_ap_np + k * 8) == 1 { mut r = __mem_load(__mem_load(g_ap_args + k * 8)) }
    }
}

// The text that spells the type t by its layout: the name of a number or
// bool, struct{NAME:TYPE,...} for a struct.
fn mm_type_text(t: i64) (r: string)
{
    let st: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    if code_is_struct(t) == 1 {
        mut st = ty_of(t)
        mut i = __mem_load(g_st_first + st * 8)
        mut n = i + __mem_load(g_st_n + st * 8)
        mut r = "struct{"
        while i < n {
            if i > __mem_load(g_st_first + st * 8) { mut r = str_join(r, ",") }
            mut r = str_join(str_join(r, __mem_load(g_sf_field + i * 8)), ":")
            mut r = str_join(r, mm_type_text(__mem_load(g_sf_ty + i * 8)))
            mut i = i + 1
        }
        mut r = str_join(r, "}")
    } else {
        mut r = ty_name(t)
    }
}

// The text of the type of a blob of values of the type t: "[T]".
fn mm_blob_text(t: i64) (r: string)
{
    mut r = str_join(str_join("[", mm_type_text(t)), "]")
}

// Where the references to objects of the store are in a value of the type
// t that begins at the byte base of a value: s with "BYTE" and b, t or o
// (mm_ref_kind) and a comma for each.
fn mm_refs(t: i64, base: i64, s: string) (r: string)
{
    let k: i64 = 0
    let st: i64 = 0
    let i: i64 = 0
    let n: i64 = 0
    mut r = s
    mut k = mm_ref_kind(t)
    if k > 0 {
        mut r = str_join(r, int_text(base))
        if k == 1 { mut r = str_join(r, "b,") }
        if k == 2 { mut r = str_join(r, "t,") }
        if k == 3 { mut r = str_join(r, "o,") }
    } else if code_is_struct(t) == 1 {
        mut st = ty_of(t)
        mut i = st_size(st)
        mut i = __mem_load(g_st_first + st * 8)
        mut n = i + __mem_load(g_st_n + st * 8)
        while i < n {
            mut r = mm_refs(__mem_load(g_sf_ty + i * 8), base + __mem_load(g_sf_off + i * 8), r)
            mut i = i + 1
        }
    }
}

// --- a node that says memo ---

// The name of the node nd for a message.
fn mm_name(nd: i64) (r: string)
{
    mut r = __mem_load(nd)
}

// 1 when the part of this kind keeps what it has from one value to the
// next.
fn mm_keeps(kind: i64) (r: i64)
{
    mut r = 0
    if gp_fold(kind) == 1 || gp_pair(kind) == 1 || gp_windows(kind) == 1 { mut r = 1 }
    if kind == PART_DELAY || kind == PART_TIMEOUT || kind == PART_DEBOUNCE { mut r = 1 }
}

// Node i of the open graph says memo (gp_check, after the node itself is
// looked at): what it is, and what stands beside memo.  The first rule
// that it breaks is the message.
fn mm_check_node(i: i64) (r: i64)
{
    let nd: i64 = 0
    let o: i64 = 0
    let line: i64 = 0
    let flags: i64 = 0
    let kind: i64 = 0
    let f: i64 = 0
    let a: i64 = 0
    let q: i64 = 0
    let rule: string = "memo is for a function of one value, map(F) or filter(F)"
    mut r = 0
    mut nd = g_gp_node + i * 96
    mut o = g_gp_nopt + i * 64
    mut line = __mem_load(nd + GN_LINE)
    mut flags = __mem_load(nd + GN_FLAGS)
    mut kind = __mem_load(nd + GN_PART)
    mut f = gp_function(__mem_load(nd))
    if (flags & NODE_SPAWN) != 0 {
        mut r = error_at(line, str_join(rule, "; spawn starts a copy for every value, whose results the library does not gather yet"), __mem_load(nd))
    } else if __mem_load(nd + GN_GRAPH) != 0 {
        mut r = error_at(line, "memo is for a node: the nodes of the graph in the graph can say it", __mem_load(nd))
    } else if __mem_load(o + 48) == 1 {
        mut r = error_at(line, "a node with state keeps what it has from one value to the next, so the same value may give another result: state and memo do not go together", __mem_load(nd))
    } else if __mem_load(o + 16) > FAIL_STOP {
        mut r = error_at(line, "a node that says memo stops the graph when it fails: fail: and memo do not go together", __mem_load(nd))
    } else if kind == PART_PROGRAM_ROUTE || kind == PART_SOURCE || kind == PART_SINK {
        mut r = error_at(line, rule, __mem_load(nd))
    } else if gp_timed(kind) == 1 {
        mut r = error_at(line, str_join(str_join(rule, "; "), str_join(__mem_load(nd), " sends when the time comes")), 0)
    } else if mm_keeps(kind) == 1 {
        mut r = error_at(line, str_join(str_join(rule, "; "), str_join(__mem_load(nd), " keeps what it has from one value to the next")), 0)
    } else if kind != 0 && kind != PART_MAP && kind != PART_FILTER {
        mut r = error_at(line, rule, __mem_load(nd))
    } else if kind == 0 && f <= 0 {
        // no function of this name: gp_check has said so
        mut r = 0
    } else if kind == 0 && ast_kind(f) == ND_CORO {
        mut r = error_at(line, str_join(rule, "; a coroutine may keep what it has from one value to the next, so the compiler cannot say that the same value gives the same result"), __mem_load(nd))
    } else if gp_port_count(__mem_load(nd + GN_READS)) != 1 {
        mut r = error_at(line, "a node that says memo reads one edge: the value is the key of the call", __mem_load(nd))
    } else if gp_port_count(__mem_load(nd + GN_WRITES)) == 0 {
        mut r = error_at(line, "a node that says memo writes an edge: what it sends for a value is what is remembered", __mem_load(nd))
    } else if kind != 0 {
        // F of map(F) and filter(F)
        mut a = __mem_load(nd + GN_ARGS)
        if a > 0 { mut a = ast_a(a) }
        if a > 0 {
            if ast_kind(a) != ND_CLOSURE && gp_named_fn(a) == 0 {
                mut r = error_at(line, "F of a node that says memo is the name of a function or a closure: the compiler reads its code", gp_part_form(kind))
            } else if ast_kind(a) == ND_CLOSURE {
                // the values of the graph that the closure uses
                mut q = __mem_load(nd + GN_NAMES)
                while q > 0 {
                    if gp_local(ast_val(ast_a(q))) == 1 && r == 0 {
                        mut r = error_at(line, "the closure of a node that says memo uses a value of the graph, which may differ from run to run: the value of the edge is all that the key of a call holds", ast_val(ast_a(q)))
                        mut r = 1
                    }
                    mut q = ast_b(q)
                }
            }
        }
    }
    mut r = 0
}

// The memo nodes that are written, 32 bytes each: the graph, the node,
// and the number that says whether its code computes with floats, which
// mm_after_types sets (the types are found after the graphs are written).
let g_mm_fix: i64 = 0
let g_mm_nfix: i64 = 0
let g_mm_fix_cap: i64 = 0

// The name of the code of node i of the open graph in its program: F for
// a function F as a node and for map(F), filter(F) for filter(F), and
// GRAPH.nI for a closure.
fn mm_code_name(i: i64) (r: string)
{
    let nd: i64 = 0
    let kind: i64 = 0
    let a: i64 = 0
    mut nd = g_gp_node + i * 96
    mut kind = __mem_load(nd + GN_PART)
    mut r = __mem_load(nd)
    if kind != 0 {
        mut a = __mem_load(nd + GN_ARGS)
        if a > 0 { mut a = ast_a(a) }
        mut r = str_join(str_join(g_gp_name, ".n"), int_text(i))
        if a > 0 {
            if gp_named_fn(a) != 0 {
                mut r = ast_val(a)
                if kind == PART_FILTER { mut r = str_join(str_join("filter(", r), ")") }
            }
        }
    }
}

// Node i of the open graph says memo (gp_write, after graph_node):
//   graph_memo(graph.nI, ID, CODE, FLOATS, ERR, REFS, REFS1)
// ERR is 1 for a function that gives a Result, 2 for filter(F).
fn mm_write(i: i64) (r: i64)
{
    let nd: i64 = 0
    let p: i64 = 0
    let t: i64 = 0
    let fl: i64 = 0
    let err: i64 = 0
    let refs: string = ""
    let refs1: string = ""
    let c: i64 = 0
    let f: i64 = 0
    mut nd = g_gp_node + i * 96
    mut p = __mem_load(nd + GN_WRITES)
    if p > 0 {
        mut t = __mem_load(g_gp_edge + __mem_load(g_gp_port + p * 16) * 48 + GE_TYPE)
        mut refs = mm_refs(t, 0, "")
        mut p = __mem_load(g_gp_port + p * 16 + 8)
    }
    if p > 0 {
        mut t = __mem_load(g_gp_edge + __mem_load(g_gp_port + p * 16) * 48 + GE_TYPE)
        mut refs1 = mm_refs(t, 0, "")
        // a function that gives a Result: Ok to the first edge, Err to the
        // second
        if __mem_load(nd + GN_PART) == 0 { mut err = 1 }
    }
    // filter(F): the value goes on when F gives true (graph_memo, and on
    // another host graph_memo_far, tell it from map(F) by this)
    if __mem_load(nd + GN_PART) == PART_FILTER { mut err = 2 }
    mut fl = emit_int(0)
    if g_mm_nfix >= g_mm_fix_cap {
        if g_mm_fix_cap == 0 {
            mut g_mm_fix_cap = 64
            mut g_mm_fix = malloc(64 * 32)
        } else {
            mut g_mm_fix = grow_table(g_mm_fix, g_mm_fix_cap * 32)
            mut g_mm_fix_cap = g_mm_fix_cap * 2
        }
    }
    __mem_store(g_mm_fix + g_mm_nfix * 32, g_gp_cur)
    __mem_store(g_mm_fix + g_mm_nfix * 32 + 8, i)
    __mem_store(g_mm_fix + g_mm_nfix * 32 + 16, fl)
    mut g_mm_nfix = g_mm_nfix + 1
    mut c = gp_args(emit_int(err), emit_str(refs), emit_str(refs1))
    mut c = emit_stmtlist(emit_str(mm_code_name(i)), emit_stmtlist(fl, c))
    mut c = emit_stmtlist(emit_ident(gp_node_var(i)), emit_stmtlist(emit_str(mm_program_id()), c))
    mut f = emit_call("graph_memo", c)
    __mem_store(g_ast_line + f * 8, __mem_load(nd + GN_LINE))
    mut r = gp_stmt(f)
}

// --- source and sink of a name of the store ---

// 1 when the node nd is a source or a sink whose place, written as a
// string, is a name of the store.
fn mm_place(nd: i64) (r: i64)
{
    let a: i64 = 0
    mut r = 0
    if __mem_load(nd + GN_PART) == PART_SOURCE || __mem_load(nd + GN_PART) == PART_SINK {
        mut a = __mem_load(nd + GN_ARGS)
        if a > 0 { mut a = ast_a(a) }
        if a > 0 {
            if ast_kind(a) == ND_STR {
                if gp_uri_kind(ast_val(a)) == URI_STORE { mut r = 1 }
            }
        }
    }
}

// The node nd of the open graph is such a source or sink (gp_check_part):
// it makes one object of all its values, so there is one of it.
fn mm_check_place(nd: i64) (r: i64)
{
    let line: i64 = 0
    let c: i64 = 0
    let one: i64 = 1
    mut r = 0
    mut line = __mem_load(nd + GN_LINE)
    mut c = __mem_load(nd + GN_COPIES)
    if c != 0 {
        mut one = 0
        if ast_kind(c) == ND_INT && ast_val(c) == 1 { mut one = 1 }
    }
    if __mem_load(nd + GN_PART) == PART_SINK {
        if (__mem_load(nd + GN_FLAGS) & NODE_GROUP) != 0 {
            mut r = error_at(line, "sink(\"store:NAME\") makes one object of all the values and gives it the name when the graph ends: it runs on one host, not on a group", 0)
        } else if one == 0 {
            mut r = error_at(line, "sink(\"store:NAME\") makes one object of all the values and gives it the name when the graph ends: it has one copy", 0)
        }
    } else if one == 0 || (__mem_load(nd + GN_FLAGS) & NODE_GROUP) != 0 {
        mut r = error_at(line, "source(\"store:NAME\") gives what the name holds once: it has one copy, on one host", 0)
    }
}

// What an edge of a source or a sink of the store carries, t: numbers,
// bool and structs of numbers, which are the values of a blob, or
// references, the entries of a tree (gp_io_types).
fn mm_place_type(nd: i64, t: i64) (r: i64)
{
    mut r = 0
    if t == TY_MSG || t == TY_STR || gp_flat(t) == 0 {
        mut r = error_at(__mem_load(nd + GN_LINE), "a source or a sink of the store has the values of a blob, numbers, bool and structs of numbers, or the entries of a tree, references (Ref<T>, StoreObj), and its edge carries", ty_name(t))
    }
}

// The closure that makes the coroutine of node i of the open graph, a
// source or a sink of a name of the store:
//   || graph_store_io(KIND, graph.nI, URI, FORM, BYTES, NUM, TYPE)
fn mm_place_closure(i: i64) (r: i64)
{
    let nd: i64 = 0
    let kind: i64 = 0
    let t: i64 = 0
    let e: i64 = 0
    let k: i64 = 0
    let form: i64 = 0
    let bytes: i64 = 8
    let num: i64 = 0
    let text: string = ""
    let c: i64 = 0
    let fr: i64 = 0
    mut nd = g_gp_node + i * 96
    mut kind = __mem_load(nd + GN_PART)
    mut e = gp_first_edge(nd, 0)
    if kind == PART_SOURCE { mut e = gp_first_edge(nd, 1) }
    mut t = __mem_load(g_gp_edge + e * 48 + GE_TYPE)
    mut k = mm_ref_kind(t)
    if k == 0 {
        mut bytes = slice_elem_size(ty_slice(t))
        if t == TY_I8 || t == TY_I16 || t == TY_I32 { mut num = 1 }
        if t == TY_U8 || t == TY_U16 || t == TY_U32 { mut num = 2 }
        if t == TY_F32 { mut num = 3 }
        mut text = mm_blob_text(t)
    } else {
        mut form = k
        mut bytes = type_words(t) * 8
        if k == 1 {
            if mm_ref_elem(t) != 0 { mut text = mm_blob_text(mm_ref_elem(t)) }
        }
    }
    mut c = gp_args(emit_int(bytes), emit_int(num), emit_str(text))
    mut c = emit_stmtlist(ast_a(__mem_load(nd + GN_ARGS)), emit_stmtlist(emit_int(form), c))
    mut c = emit_stmtlist(emit_int(kind), emit_stmtlist(emit_ident(gp_node_var(i)), c))
    mut c = emit_call("graph_store_io", c)
    __mem_store(g_ast_line + c * 8, __mem_load(nd + GN_LINE))
    mut fr = gp_free_add(__mem_load(nd + GN_NAMES), gp_node_var(i))
    mut r = gp_closure_of(nd, c, fr)
}

// --- the code of a memo node ---

let g_mm_written: i64 = 0   // the globals that the program changes
                            //   anywhere, a bit each

// The first global of the set s that is also in the set t (0: in any
// set), or -1.
fn mm_first(s: i64, t: i64) (r: i64)
{
    let x: i64 = 0
    mut r = -1
    while x < g_glob_count && r < 0 {
        if rp_has(s, x) == 1 {
            if t == 0 {
                mut r = x
            } else if rp_has(t, x) == 1 {
                mut r = x
            }
        }
        mut x = x + 1
    }
}

// The node nd of the graph with the record rec says memo: what its code
// does, with the functions that it calls, and what its edges carry.  The
// first rule that it breaks is the message.  1 when the code computes with
// floats.
fn mm_code(rec: i64, nd: i64) (r: i64)
{
    let line: i64 = 0
    let way: i64 = 0
    let p: i64 = 0
    let t: i64 = 0
    let bad: i64 = 0
    let x: i64 = 0
    let e: i64 = 0
    let head: string = 0
    mut line = __mem_load(nd + GN_LINE)
    mut head = str_join(__mem_load(nd), " says memo, and ")
    // its edges
    while way < 2 && bad == 0 {
        mut p = __mem_load(nd + GN_READS + way * 8)
        while p > 0 && bad == 0 {
            mut t = __mem_load(__mem_load(rec + 24) + __mem_load(g_gp_port + p * 16) * 48 + GE_TYPE)
            if t != TY_STR && gp_flat(t) == 0 {
                mut bad = 1
                mut e = error_at(line, "a node that says memo is remembered by the bytes of the values it reads and writes, so its edges carry numbers, bool, string, msg and structs of numbers", __mem_load(nd))
                mut e = gp_flat_why(t)
            }
            mut p = __mem_load(g_gp_port + p * 16 + 8)
        }
        mut way = way + 1
    }
    // its code
    mut g_rp_stamp = g_rp_stamp + 1
    mut g_rp_rd = rp_set()
    mut g_rp_wr = rp_set()
    mut g_rp_chance = 0
    mut g_rp_io = 0
    mut g_rp_ext = 0
    mut g_rp_float = 0
    mut g_rp_in = 0
    mut e = rp_node_code(nd)
    if bad == 0 {
        if g_rp_chance != 0 {
            mut e = error_at(line, str_join(str_join(head, "it uses a value that depends on time or chance, so the same value of the edge may give another result"), mm_where()), g_rp_chance)
        } else if g_rp_io != 0 {
            mut e = error_at(line, str_join(str_join(head, "it reads or changes a file, a socket or a process, so the same value of the edge may give another result (the objects of the store never change: what reads and writes them is allowed)"), mm_where()), g_rp_io)
        } else if g_rp_ext != 0 {
            mut e = error_at(line, str_join(head, "it calls an extern fn that its library does not mark as repeatable (extern fn NAME(...) (...) repeatable)"), g_rp_ext)
        } else if mm_first(g_rp_wr, 0) >= 0 {
            mut x = mm_first(g_rp_wr, 0)
            mut e = error_at(line, str_join(head, "it changes a global: a node that says memo keeps nothing from one value to the next"), __mem_load(g_glob_name + x * 8))
        } else if mm_first(g_rp_rd, g_mm_written) >= 0 {
            mut x = mm_first(g_rp_rd, g_mm_written)
            mut e = error_at(line, str_join(head, "it reads a global that the program changes, so the same value of the edge may give another result"), __mem_load(g_glob_name + x * 8))
        }
    }
    mut r = g_rp_float
}

// " (in NAME)": the function in which rp_walk found what it found, when
// that is not the code of the node itself.
fn mm_where() (r: string)
{
    mut r = ""
    if g_rp_in != 0 { mut r = str_join(str_join(" (in ", g_rp_in), ")") }
}

// After the types are found (gp_after_types): the code of every node
// that says memo, and whether it computes with floats.
fn mm_after_types() (r: i64)
{
    let k: i64 = 0
    let g: i64 = 0
    let i: i64 = 0
    let rec: i64 = 0
    let nd: i64 = 0
    let p: i64 = 0
    let v: i64 = 0
    mut r = 0
    if g_mm_nfix > 0 {
        mut g_rp_words = (g_glob_count + 63) / 64
        if g_rp_seen == 0 { mut g_rp_seen = eg_mnew() }
        // the globals that the program changes anywhere
        mut g_mm_written = rp_set()
        while k < g_rp_nfact {
            mut p = g_rp_fact + k * RP_FACT
            if __mem_load(p + 8) == RP_WRITE {
                mut v = __mem_load(p + 16)
                if v >= 0 && v < g_glob_count {
                    __mem_store(g_mm_written + (v >> 6) * 8, __mem_load(g_mm_written + (v >> 6) * 8) | (1 << (v & 63)))
                }
            }
            mut k = k + 1
        }
        mut k = 0
        while k < g_mm_nfix {
            mut g = __mem_load(g_mm_fix + k * 32)
            mut i = __mem_load(g_mm_fix + k * 32 + 8)
            mut rec = g_gp_graph + g * 256
            mut nd = __mem_load(rec + 40) + i * 96
            put_val(__mem_load(g_mm_fix + k * 32 + 16), mm_code(rec, nd))
            mut k = k + 1
        }
    }
}
