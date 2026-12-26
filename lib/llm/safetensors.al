// The LLM library (lib/llm): the safetensors files of a model.
//
//   st_open(path)                map the model's file, or all its parts,
//                                and read the headers; the path of the
//                                (first) file
//   nm_start, nm_add, nm_num     build a tensor's name in g_nm
//   find_tensor()                its entry in g_tab, or -1
//   has_tensor()                 1 when the tensor named in g_nm is there
//   st_addr(t), st_bytes(t), st_type(t), st_dims(t), st_dim(t, k)
//                                what the entry t says
//   need(d0, d1)                 the address of a bf16 tensor of that
//                                shape; the program stops when it is
//                                missing or another
//   need_f32(n)                  a vector of n floats of any type as a
//                                new f32 vector
//
// path is a model.safetensors, one part of a model in parts
// (model-00001-of-00002.safetensors: every part is mapped), or the folder
// of either.  It may also name a model of the store (lib/store.al):
// "store:WHAT", or WHAT alone when no file or folder has that path, WHAT
// being a name of the store, a name and the way to an entry below its
// tree, or an id.  The object is the tree of a folder (dfvm-store put
// --link FOLDER --name models/NAME) or of one safetensors file; each
// tensor is an object of the store, mapped where its bytes are, and the
// files beside the model (config.json, tokenizer.json) are entries of
// the folder's tree (st_file).

import "lib/store.al"

// === The safetensors file ===
//
// A file is 8 bytes (the size of the header), the header (JSON: for
// every tensor its type, shape and the place of its bytes behind the
// header), then the bytes of the tensors.  The table g_tab has ST_WORDS
// words for every tensor of every part: +0 the address of its name (in
// the mapped header), +1 the length of the name, +2 the address of its
// first byte, +3 its size in bytes, +4 the type (ST_BF16 ..., 0 another),
// +5 the number of dimensions, +6 to +8 the first three dimensions (1
// where it has fewer).  g_st_hash finds an entry by its name: the number
// of the entry plus 1 at the slot of the name's hash, or the next free
// one.

const ST_WORDS = 10
const ST_BF16 = 1
const ST_F32 = 2
const ST_F16 = 3
const ST_F8 = 4         // F8_E4M3: sign, 4 bits of exponent, 3 of mantissa
const ST_F64 = 5

let g_tab: [i64]
let g_ntab: i64 = 0
let g_st_hash: [i64]
let g_st_mask: i64 = 0
let g_st_parts: i64 = 0     // the files mapped
let g_st_bytes: i64 = 0     // and their bytes
let g_nm: [u8]              // a tensor name being built, a zero byte behind it
let g_nm_len: i64 = 0

// The place of the "}" that closes the object whose "{" is at p, or
// s.len.
fn object_end(s: [u8], p: i64) (r: i64) {
    let depth: i64 = 0
    let instr: i64 = 0
    mut r = s.len
    while p < s.len {
        let c: i64 = s[p]
        if instr == 1 {
            if c == 92 {
                mut p = p + 1
            } else {
                if c == 34 {
                    mut instr = 0
                }
            }
        } else {
            if c == 34 {
                mut instr = 1
            }
            if c == 123 {
                mut depth = depth + 1
            }
            if c == 125 {
                mut depth = depth - 1
                if depth == 0 {
                    mut r = p
                    mut p = s.len
                }
            }
        }
        mut p = p + 1
    }
}

// One entry of the header h, whose tensors start at data: the name
// starts at np (nl bytes), its value object is vs .. ve.
fn add_tensor(h: [u8], data: i64, np: i64, nl: i64, vs: i64, ve: i64) (r: i64) {
    let v: [u8] = h[..ve]
    let off: i64 = find_text(v, vs, "data_offsets")
    mut r = 0
    if off >= 0 {
        if (g_ntab + 1) * ST_WORDS > g_tab.len {
            mut r = fail("too many tensors for the table")
        }
        let t: i64 = g_ntab * ST_WORDS
        let s: i64 = read_num(v, off + 12)
        let e: i64 = read_num(v, g_num_end)
        mut g_tab[t] = h.ptr + np
        mut g_tab[t + 1] = nl
        mut g_tab[t + 2] = data + s
        mut g_tab[t + 3] = e - s
        let ty: i64 = 0
        // "dtype":"BF16": the value starts at the third quote
        let dt: i64 = find_text(v, vs, "dtype")
        if dt >= 0 {
            let q: i64 = find_byte(v, dt + 6, 34) + 1
            if quoted_is(v, q, "BF16") == 1 {
                mut ty = ST_BF16
            }
            if quoted_is(v, q, "F32") == 1 {
                mut ty = ST_F32
            }
            if quoted_is(v, q, "F16") == 1 {
                mut ty = ST_F16
            }
            if quoted_is(v, q, "F8_E4M3") == 1 {
                mut ty = ST_F8
            }
            if quoted_is(v, q, "F64") == 1 {
                mut ty = ST_F64
            }
        }
        mut g_tab[t + 4] = ty
        let nd: i64 = 0
        mut g_tab[t + 6] = 1
        mut g_tab[t + 7] = 1
        mut g_tab[t + 8] = 1
        let sh: i64 = find_text(v, vs, "shape")
        if sh >= 0 {
            let p: i64 = find_text(v, sh, "[")
            let q2: i64 = find_text(v, sh, "]")
            if p >= 0 && q2 >= 0 {
                let dims: [u8] = v[..q2]
                mut p = p + 1
                while p < q2 {
                    if is_digit(dims[p]) == 1 {
                        let d: i64 = read_num(dims, p)
                        if nd < 3 {
                            mut g_tab[t + 6 + nd] = d
                        }
                        mut nd = nd + 1
                        mut p = g_num_end
                    } else {
                        mut p = p + 1
                    }
                }
            }
        }
        mut g_tab[t + 5] = nd
        mut g_ntab = g_ntab + 1
    }
}

// Read the header h, whose tensors start at data, into the table.
fn parse_header(h: [u8], data: i64) (r: i64) {
    let p: i64 = find_text(h, 0, "{") + 1
    while p < h.len {
        if h[p] == 34 {
            let ke: i64 = find_byte(h, p + 1, 34)
            let vs: i64 = 0 - 1
            if ke >= 0 {
                mut vs = find_text(h, ke, "{")
            }
            if vs < 0 {
                mut p = h.len
            } else {
                let ve: i64 = object_end(h, vs)
                mut r = add_tensor(h, data, p + 1, ke - p - 1, vs, ve)
                mut p = ve + 1
            }
        } else {
            mut p = p + 1
        }
    }
    mut r = g_ntab
}

fn nm_start(s: string) (r: i64) {
    mut g_nm_len = 0
    mut r = nm_add(s)
}

fn nm_add(s: string) (r: i64) {
    for c in cs(s) {
        mut g_nm[g_nm_len] = c
        mut g_nm_len = g_nm_len + 1
    }
    mut g_nm[g_nm_len] = 0
    mut r = 0
}

fn nm_num(n: i64) (r: i64) {
    let d: i64 = 1
    while d * 10 <= n {
        mut d = d * 10
    }
    while d > 0 {
        mut g_nm[g_nm_len] = 48 + (n / d) % 10
        mut g_nm_len = g_nm_len + 1
        mut d = d / 10
    }
    mut g_nm[g_nm_len] = 0
    mut r = 0
}

// n with at least w digits (00012).
fn nm_num_w(n: i64, w: i64) (r: i64) {
    let d: i64 = 1
    let k: i64 = 1
    while d * 10 <= n {
        mut d = d * 10
        mut k = k + 1
    }
    while k < w {
        mut g_nm[g_nm_len] = 48
        mut g_nm_len = g_nm_len + 1
        mut k = k + 1
    }
    mut r = nm_num(n)
}

// The name in g_nm without its last n bytes.
fn nm_cut(n: i64) (r: i64) {
    mut g_nm_len = g_nm_len - n
    if g_nm_len < 0 {
        mut g_nm_len = 0
    }
    mut g_nm[g_nm_len] = 0
    mut r = 0
}

// The hash of a name (FNV-1a).
fn st_name_hash(t: [u8]) (r: i64) {
    let h: i64 = 2166136261
    for c in t {
        mut h = ((h ^ c) * 16777619) & 4294967295
    }
    mut r = h
}

fn st_name(t: i64) (r: [u8]) {
    mut r = view([u8], g_tab[t], g_tab[t + 1])
}

// Every tensor of the table into g_st_hash.
fn st_index() (r: i64) {
    let n: i64 = 64
    while n < g_ntab * 2 {
        mut n = n * 2
    }
    mut g_st_hash = make([i64], n)
    mut g_st_mask = n - 1
    let i: i64 = 0
    while i < g_ntab {
        let s: i64 = st_name_hash(st_name(i * ST_WORDS)) & g_st_mask
        while g_st_hash[s] != 0 {
            mut s = (s + 1) & g_st_mask
        }
        mut g_st_hash[s] = i + 1
        mut i = i + 1
    }
    mut r = 0
}

// Where the entry of the tensor named in g_nm starts in g_tab, or -1.
fn find_tensor() (r: i64) {
    let name: [u8] = g_nm[..g_nm_len]
    let s: i64 = st_name_hash(name) & g_st_mask
    mut r = 0 - 1
    while g_st_hash[s] != 0 {
        let t: i64 = (g_st_hash[s] - 1) * ST_WORDS
        if same(st_name(t), name) == 1 {
            mut r = t
            return
        }
        mut s = (s + 1) & g_st_mask
    }
}

fn has_tensor() (r: i64) {
    mut r = 0
    if find_tensor() >= 0 {
        mut r = 1
    }
}

fn st_addr(t: i64) (r: i64) {
    mut r = g_tab[t + 2]
}

fn st_bytes(t: i64) (r: i64) {
    mut r = g_tab[t + 3]
}

fn st_type(t: i64) (r: i64) {
    mut r = g_tab[t + 4]
}

fn st_dims(t: i64) (r: i64) {
    mut r = g_tab[t + 5]
}

// Dimension k of the tensor (1 where it has none), k below 3.
fn st_dim(t: i64, k: i64) (r: i64) {
    mut r = g_tab[t + 6 + k]
}

// The bytes of one value of a type, 0 for a type the library does not
// read.
fn st_type_bytes(ty: i64) (r: i64) {
    mut r = 0
    if ty == ST_BF16 || ty == ST_F16 {
        mut r = 2
    }
    if ty == ST_F32 {
        mut r = 4
    }
    if ty == ST_F8 {
        mut r = 1
    }
    if ty == ST_F64 {
        mut r = 8
    }
}

// "NAME: A x B is not the expected shape" and the end of the program.
fn st_bad_shape(t: i64) (r: i64) {
    mut r = put_str(2, be_name())
    mut r = put_str(2, ": ")
    mut r = put_str(2, g_nm.ptr)
    mut r = put_str(2, ": ")
    mut r = put_num(2, g_tab[t + 6])
    mut r = put_str(2, " x ")
    mut r = put_num(2, g_tab[t + 7])
    if g_tab[t + 5] > 2 {
        mut r = put_str(2, " x ")
        mut r = put_num(2, g_tab[t + 8])
    }
    mut r = fail_bare(" is not the expected shape")
}

// The entry of the tensor named in g_nm, which must hold n values of a
// type the library reads; the program stops when it is missing or
// another.
fn need_any(n: i64) (r: i64) {
    let t: i64 = find_tensor()
    if t < 0 {
        mut r = fail_about(g_nm.ptr, " is not in the file")
    }
    let sz: i64 = st_type_bytes(g_tab[t + 4])
    if sz == 0 {
        mut r = fail_about(g_nm.ptr, " has a type that is not read (bf16, f32, f16 and fp8 are)")
    }
    if g_tab[t + 6] * g_tab[t + 7] * g_tab[t + 8] != n {
        mut r = st_bad_shape(t)
    }
    if g_tab[t + 3] != n * sz {
        mut r = fail_about(g_nm.ptr, " has the wrong number of bytes")
    }
    mut r = t
}

// The address of the bf16 tensor named in g_nm with d0 rows of d1 (d1 is
// 1 for a vector); the program stops when it is missing or different.
fn need(d0: i64, d1: i64) (r: i64) {
    let t: i64 = need_any(d0 * d1)
    if g_tab[t + 4] != ST_BF16 {
        mut r = fail_about(g_nm.ptr, " is not bf16")
    }
    mut r = g_tab[t + 2]
}

// The n values at src of type ty as floats at dst.
fn st_to_f32(dst: i64, src: i64, ty: i64, n: i64) (r: i64) {
    mut r = 0
    if ty == ST_BF16 {
        mut r = __vec_bf16_to_f32(dst, src, n)
    } else if ty == ST_F32 {
        mut r = __vec_scale_f32(dst, src, 1.0, n)
    } else if ty == ST_F16 {
        let d: [f32] = view([f32], dst, n)
        let s: [u16] = view([u16], src, n)
        let i: i64 = 0
        while i < n {
            mut d[i] = g_f16[s[i]]
            mut i = i + 1
        }
    } else if ty == ST_F8 {
        let d: [f32] = view([f32], dst, n)
        let s: [u8] = view([u8], src, n)
        let i: i64 = 0
        while i < n {
            mut d[i] = g_fp8[s[i]]
            mut i = i + 1
        }
    } else if ty == ST_F64 {
        let d: [f32] = view([f32], dst, n)
        let s: [f64] = view([f64], src, n)
        let i: i64 = 0
        while i < n {
            mut d[i] = s[i]
            mut i = i + 1
        }
    } else {
        mut r = fail("a tensor of a type that is not read")
    }
}

// A vector of n values (of any type the library reads) made into a new
// f32 vector.
fn need_f32(n: i64) (r: i64) {
    let t: i64 = need_any(n)
    mut r = __malloc(n * 4 + 64)
    let x: i64 = st_to_f32(r, g_tab[t + 2], g_tab[t + 4], n)
}

// 2 to the power e, for e from -200 to 200.
fn pow2(e: i64) (r: f64) {
    mut r = 1.0
    while e > 0 {
        mut r = r * 2.0
        mut e = e - 1
    }
    while e < 0 {
        mut r = r * 0.5
        mut e = e + 1
    }
}

// The value of the 16 bits h of an IEEE half float.
fn f16_value(h: i64) (r: f64) {
    let e: i64 = (h >> 10) & 31
    let m: f64 = h & 1023
    if e == 0 {
        mut r = m / 1024.0 * pow2(0 - 14)
    } else if e == 31 {
        // infinity (and NaN), which no weight is
        mut r = 3.0e38
    } else {
        mut r = (1.0 + m / 1024.0) * pow2(e - 15)
    }
    if (h & 32768) != 0 {
        mut r = 0.0 - r
    }
}

// The values of the 256 bytes of fp8 (E4M3: a sign, 4 bits of exponent
// with 7 added, 3 bits of mantissa; no infinity; 0x7f and 0xff are NaN,
// read as 0 here), and of the 65536 half floats.
let g_fp8: [f32]
let g_f16: [f32]

fn fp8_table() (r: i64) {
    mut g_f16 = make([f32], 65536)
    let h: i64 = 0
    while h < 65536 {
        mut g_f16[h] = f16_value(h)
        mut h = h + 1
    }
    mut g_fp8 = make([f32], 256)
    let b: i64 = 0
    while b < 256 {
        let e: i64 = (b >> 3) & 15
        let m: f64 = b & 7
        let x: f64 = 0.0
        if e == 0 {
            mut x = m / 8.0 * pow2(0 - 6)
        } else {
            mut x = (1.0 + m / 8.0) * pow2(e - 7)
        }
        if (b & 127) == 127 {
            mut x = 0.0
        }
        if b >= 128 {
            mut x = 0.0 - x
        }
        mut g_fp8[b] = x
        mut b = b + 1
    }
    mut r = 0
}

// Map the safetensors file path (a C string): the size of its header (0
// when the file cannot be opened: quiet == 1, else the program stops),
// with the mapping in g_st_map and the size of the file in g_st_size.
let g_st_map: i64 = 0
let g_st_size: i64 = 0

fn st_map(path: i64, quiet: i64) (r: i64) {
    let fd: i64 = __os_open(path, 0)
    if fd < 0 {
        if quiet == 1 {
            return 0
        }
        mut r = fail_about(path, ": cannot open the file")
    }
    let size: i64 = __os_seek(fd, 0, 2)
    if size < 16 {
        mut r = fail_about(path, ": not a safetensors file")
    }
    let m: i64 = __os_map_file(fd, size)
    if m <= 0 {
        mut r = fail_about(path, ": cannot map the file")
    }
    mut r = __os_close(fd)
    let hlen: i64 = __mem_load(m)
    if hlen <= 0 || hlen > size - 8 {
        mut r = fail_about(path, ": not a safetensors file")
    }
    mut g_st_map = m
    mut g_st_size = size
    mut r = hlen
}

// path with its last n bytes replaced by the text t, in new memory.
fn path_with(path: [u8], n: i64, t: [u8]) (r: [u8]) {
    let keep: i64 = path.len - n
    let p: [u8] = make([u8], keep + t.len + 1)
    let e: i64 = mem_copy(p, path[..keep])
    mut e = mem_copy(p[keep..], t)
    mut r = p[..keep + t.len]
}

// Where "-NNNNN-of-MMMMM.safetensors" starts in path when it ends so
// (digits of any number), else -1; g_st_of is then MMMMM and g_st_digits
// its number of digits.
let g_st_of: i64 = 0
let g_st_digits: i64 = 0

fn st_part_name(path: [u8]) (r: i64) {
    mut r = 0 - 1
    let suffix: [u8] = cs(".safetensors")
    if path.len < suffix.len + 8 {
        return
    }
    if same(path[path.len - suffix.len..], suffix) == 0 {
        return
    }
    let e: i64 = path.len - suffix.len
    let p: i64 = e
    while p > 0 && is_digit(path[p - 1]) == 1 {
        mut p = p - 1
    }
    let nd: i64 = e - p
    if nd == 0 || p < 4 + nd + 1 {
        return
    }
    if path[p - 1] != '-' || path[p - 2] != 'f' || path[p - 3] != 'o' || path[p - 4] != '-' {
        return
    }
    let q: i64 = p - 4
    let k: i64 = 0
    while k < nd {
        if q - 1 - k < 0 {
            return
        }
        if is_digit(path[q - 1 - k]) == 0 {
            return
        }
        mut k = k + 1
    }
    if q - nd - 1 < 0 {
        return
    }
    if path[q - nd - 1] != '-' {
        return
    }
    mut g_st_of = read_num(path, p)
    mut g_st_digits = nd
    mut r = q - nd - 1
}

// Map one part and read its header into the table.
fn st_add_file(path: i64) (r: i64) {
    let hlen: i64 = st_map(path, 0)
    mut g_st_parts = g_st_parts + 1
    mut g_st_bytes = g_st_bytes + g_st_size
    mut r = parse_header(view([u8], g_st_map + 8, hlen), g_st_map + 8 + hlen)
}

// The size of the header of the file path, 0 when it cannot be opened;
// the file is not kept mapped.
fn st_header_size(path: i64) (r: i64) {
    mut r = 0
    let fd: i64 = __os_open(path, 0)
    if fd >= 0 {
        let b: i64 = __malloc(16)
        if __os_read(fd, b, 8) == 8 {
            mut r = __mem_load(b)
        }
        __release(b, 16)
        let e: i64 = __os_close(fd)
    }
}

// The path of part k of n of the model whose parts start with stem:
// STEM-0000k-of-0000n.safetensors, the numbers with w digits.
fn st_part_path(stem: [u8], k: i64, n: i64, w: i64) (r: [u8]) {
    mut g_nm_len = 0
    let e: i64 = nm_add("-")
    mut e = nm_num_w(k, w)
    mut e = nm_add("-of-")
    mut e = nm_num_w(n, w)
    mut e = nm_add(".safetensors")
    mut r = path_with(stem, 0, g_nm[..g_nm_len])
}

// === A model of the store ===

// 1 when the path (a C string) begins with "store:".
fn st_is_store(path: i64) (r: i64) {
    let p: [u8] = cs(path)
    mut r = 0
    if p.len > 6 && same(p[..6], cs("store:")) == 1 {
        mut r = 1
    }
}

// What a call of the store gave, or the end of the program with its
// message.
fn st_need<T>(x: Result<T, string>) (r: T) {
    match x {
        Ok(v) => mut r = v,
        Err(e) => {
            let n: i64 = fail(e)
        }
    }
}

// The file to open for path (a C string): path itself, or for
// "store:WHAT" the file in which the store keeps that blob, a C string in
// new memory.  When the store has no such blob, or keeps it as a part of
// a larger file, the result is path, which no file has.
fn st_file(path: i64) (r: i64) {
    mut r = path
    if st_is_store(path) == 0 {
        return
    }
    let what: string = path + 6
    if let Ok(o) = store_find(what) {
        if o.kind == STORE_BLOB {
            if let Ok(at) = store_locate(o, false) {
                let fd: i64 = __os_open(at.path, 0)
                if fd >= 0 {
                    if at.off == 0 && __os_seek(fd, 0, 2) == o.len {
                        mut r = i64(at.path)
                    }
                    let e: i64 = __os_close(fd)
                }
            }
        }
    }
}

// The tensors of one safetensors file that the store keeps as a tree
// (dfvm-store put --link): entry 0 is the first bytes of the file, the
// length of its header and the header; the others are its tensors in the
// order of the file.  Each is mapped where the store has it, and the
// table gets its address.
fn st_add_tree(o: StoreObj, what: i64) (r: i64) {
    let t: *Tree = st_need(store_tree_read(o))
    let n: i64 = t.count()
    if n < 1 {
        mut r = fail_about(what, ": the tree of a safetensors file has no header")
    }
    let he: TreeEntry = st_need(t.at(0))
    let hp: i64 = st_need(store_view_bytes(he.obj, 0, he.obj.len))
    let hlen: i64 = __mem_load(hp)
    if he.obj.len < 8 || hlen <= 0 || hlen != he.obj.len - 8 {
        mut r = fail_about(what, ": the tree of a safetensors file starts with something else than its header")
    }
    let first: i64 = g_ntab
    // with the tensors at 0, the table has the place of each in the file
    mut r = parse_header(view([u8], hp + 8, hlen), 0)
    // the entries of the tree by their place in the file
    let starts: [i64] = make([i64], n)
    let at: i64 = 0
    for i in 1..n {
        let e: TreeEntry = st_need(t.at(i))
        mut starts[i] = at
        mut at = at + e.obj.len
    }
    for row in first..g_ntab {
        let k: i64 = row * ST_WORDS
        let off: i64 = g_tab[k + 2]
        // the first entry that starts there (the lowest i with starts[i]
        // >= off), then the one of the same place with the name
        let lo: i64 = 1
        let hi: i64 = n
        while lo < hi {
            let mid: i64 = (lo + hi) / 2
            if starts[mid] < off {
                mut lo = mid + 1
            } else {
                mut hi = mid
            }
        }
        let found: i64 = 0
        while lo < n && starts[lo] == off && found == 0 {
            let e: TreeEntry = st_need(t.at(lo))
            if same(cs(e.name), st_name(k)) == 1 && e.obj.len == g_tab[k + 3] {
                mut found = 1
                mut g_tab[k + 2] = st_need(store_view_bytes(e.obj, 0, e.obj.len))
            }
            mut lo = lo + 1
        }
        if found == 0 {
            mut r = fail_about(what, ": the tree and the header of a safetensors file name other tensors")
        }
    }
    mut g_st_parts = g_st_parts + 1
    mut g_st_bytes = g_st_bytes + at + 8 + hlen
    free(starts)
    t.free()
    mut r = g_ntab
}

// The model that "store:WHAT" names (path, a C string): the tree of a
// folder with model.safetensors or the parts of a model, or the tree of
// one safetensors file.  Returns the path of the (first) file as the
// library writes it: "store:WHAT/model.safetensors", next to which the
// other files of the model are found (st_file).
fn st_open_store(path: i64) (r: i64) {
    let what: string = path + 6
    let o: StoreObj = st_need(store_find(what))
    if o.kind != STORE_TREE {
        mut r = fail_about(path, ": a model of the store is a tree (dfvm-store put --link FOLDER --name NAME)")
    }
    let t: *Tree = st_need(store_tree_read(o))
    let suffix: [u8] = cs(".safetensors")
    // the files of the folder: model.safetensors, or model-K-of-N in the
    // order of their names; a tree with a header first is a file itself
    let files: i64 = 0
    let total: i64 = 0
    let first: string = 0
    for i in 0..t.count() {
        let e: TreeEntry = st_need(t.at(i))
        let name: [u8] = cs(e.name)
        if name.len > suffix.len && same(name[name.len - suffix.len..], suffix) == 1 {
            mut files = files + 1
            mut total = total + e.obj.len
            if first == 0 {
                mut first = e.name
            }
        }
    }
    if files == 0 {
        // one safetensors file
        mut g_tab = make([i64], (o.len + 64) * ST_WORDS)
        mut r = st_add_tree(o, path)
        mut r = st_index()
        t.free()
        return path
    }
    mut g_tab = make([i64], (total + 64) * ST_WORDS)
    for i in 0..t.count() {
        let e: TreeEntry = st_need(t.at(i))
        let name: [u8] = cs(e.name)
        if name.len > suffix.len && same(name[name.len - suffix.len..], suffix) == 1 {
            if e.obj.kind == STORE_TREE {
                mut r = st_add_tree(e.obj, path)
            } else {
                // a file that the store keeps whole
                let at: StoreAt = st_need(store_locate(e.obj, false))
                if at.off != 0 {
                    mut r = fail_about(path, ": a safetensors file inside another file")
                }
                // room for its tensors: a tensor takes more than 32 bytes
                // of a header
                let hs: i64 = st_header_size(i64(at.path))
                let more: [i64] = make([i64], g_tab.len + (hs / 32 + 64) * ST_WORDS)
                for k in 0..g_ntab * ST_WORDS {
                    mut more[k] = g_tab[k]
                }
                mut g_tab = more
                mut r = st_add_file(i64(at.path))
            }
        }
    }
    mut r = st_index()
    let full: [u8] = path_with(cs(path), 0, cs("/"))
    mut full = path_with(full, 0, cs(first))
    t.free()
    mut r = i64(full.ptr)
}

// Map the model at path (a C string) and read its tensors into g_tab:
// a model.safetensors, a part of a model in parts, or the folder of
// either.  Returns the path of the file (of the first part).  The
// program stops when nothing can be read.
fn st_open(path: i64) (r: i64) {
    mut g_nm = make([u8], 512)
    mut g_ntab = 0
    mut g_st_parts = 0
    mut g_st_bytes = 0
    if g_fp8.len == 0 {
        mut r = fp8_table()
    }
    if st_is_store(path) == 1 {
        mut r = st_open_store(path)
        mut g_nm_len = 0
        mut g_nm[0] = 0
        return
    }
    let pv: [u8] = cs(path)
    // no file and no folder at the path, and the store has that name: the
    // model of the store
    let there: i64 = __os_open(path, 0)
    if there >= 0 {
        mut r = __os_close(there)
    } else {
        let name: string = path
        if let Ok(o) = store_find(name) {
            mut r = st_open_store(i64(path_with(cs("store:"), 0, pv).ptr))
            mut g_nm_len = 0
            mut g_nm[0] = 0
            return
        }
    }
    let suffix: [u8] = cs(".safetensors")
    let file: [u8] = pv     // the file, or the first part
    let parts: i64 = 0      // 0: one file; else the number of parts
    let digits: i64 = 5
    let stem: [u8] = pv     // the path up to "-00001-of-..." of the parts
    let is_file: i64 = 0
    if pv.len > suffix.len {
        mut is_file = same(pv[pv.len - suffix.len..], suffix)
    }
    if is_file == 1 {
        let at: i64 = st_part_name(pv)
        if at >= 0 {
            mut parts = g_st_of
            mut digits = g_st_digits
            mut stem = pv[..at]
        }
    } else {
        // a folder: model.safetensors, or model-00001-of-N.safetensors
        // for the N that is there (or model.safetensors-00001-of-N.
        // safetensors, as Qwen 3.5 has its parts)
        let dir: [u8] = pv
        if dir.len > 1 && dir[dir.len - 1] == '/' {
            mut dir = dir[..dir.len - 1]
        }
        mut file = path_with(dir, 0, cs("/model.safetensors"))
        if st_header_size(file.ptr) == 0 {
            let form: i64 = 0
            while form < 2 && parts == 0 {
                if form == 0 {
                    mut stem = path_with(dir, 0, cs("/model"))
                } else {
                    mut stem = path_with(dir, 0, cs("/model.safetensors"))
                }
                let n: i64 = 2
                while n < 10000 && parts == 0 {
                    let cand: [u8] = st_part_path(stem, 1, n, 5)
                    if st_header_size(cand.ptr) > 0 {
                        mut parts = n
                    }
                    mut n = n + 1
                }
                mut form = form + 1
            }
            if parts == 0 {
                mut r = fail_about(path, ": no model.safetensors and no model-00001-of-N.safetensors there")
            }
        }
    }
    if parts > 0 {
        mut file = st_part_path(stem, 1, parts, digits)
    }

    // the table: a tensor takes more than 32 bytes of a header
    let total: i64 = st_header_size(file.ptr)
    if total == 0 {
        mut r = fail_about(file.ptr, ": cannot read the file")
    }
    let k: i64 = 2
    while k <= parts {
        let one: [u8] = st_part_path(stem, k, parts, digits)
        let hs: i64 = st_header_size(one.ptr)
        if hs == 0 {
            mut r = fail_about(one.ptr, ": cannot read the file")
        }
        mut total = total + hs
        mut k = k + 1
    }
    mut g_tab = make([i64], (total / 32 + 64) * ST_WORDS)
    mut r = st_add_file(file.ptr)
    mut k = 2
    while k <= parts {
        let one: [u8] = st_part_path(stem, k, parts, digits)
        mut r = st_add_file(one.ptr)
        mut k = k + 1
    }
    mut r = st_index()
    mut g_nm_len = 0
    mut g_nm[0] = 0
    mut r = file.ptr
}
