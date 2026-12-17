// The LLM library (examples/llm): the safetensors file of a model.
//
//   st_open(path)                map the file and read its header
//   nm_start, nm_add, nm_num     build a tensor's name in g_nm
//   find_tensor()                its entry in g_tab, or -1
//   need(d0, d1), need_f32(n)    the address of a bf16 tensor of that
//                                shape (an f32 copy of a vector); the
//                                program stops when it is missing

// === The safetensors file ===
//
// The file is 8 bytes (the size of the header), the header (JSON: for
// every tensor its type, shape and the place of its bytes behind the
// header), then the bytes of the tensors.  g_hdr is the header.  The
// table g_tab has 8 words for every tensor: +0 where its name starts in
// g_hdr, +1 the length of the name, +2 the address of its first byte, +3
// its size in bytes, +4 the type (1 BF16, 2 F32, 3 F16, 0 another), +5
// the number of dimensions, +6 and +7 the first two dimensions (1 when it
// has fewer).

let g_hdr: [u8]
let g_tab: [i64]
let g_ntab: i64 = 0
let g_data: i64 = 0
let g_nm: [u8]          // a tensor name being built, a zero byte behind it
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

// One entry of the header: the name starts at np in g_hdr (nl bytes), its
// value object is vs .. ve.
fn add_tensor(np: i64, nl: i64, vs: i64, ve: i64) (r: i64) {
    let v: [u8] = g_hdr[..ve]
    let off: i64 = find_text(v, vs, "data_offsets")
    mut r = 0
    if off >= 0 {
        let t: i64 = g_ntab * 8
        let s: i64 = read_num(v, off + 12)
        let e: i64 = read_num(v, g_num_end)
        mut g_tab[t] = np
        mut g_tab[t + 1] = nl
        mut g_tab[t + 2] = g_data + s
        mut g_tab[t + 3] = e - s
        let ty: i64 = 0
        // "dtype":"BF16": the value starts at the third quote
        let dt: i64 = find_text(v, vs, "dtype")
        if dt >= 0 {
            let q: i64 = find_byte(v, dt + 6, 34) + 1
            if quoted_is(v, q, "BF16") == 1 {
                mut ty = 1
            }
            if quoted_is(v, q, "F32") == 1 {
                mut ty = 2
            }
            if quoted_is(v, q, "F16") == 1 {
                mut ty = 3
            }
        }
        mut g_tab[t + 4] = ty
        let nd: i64 = 0
        mut g_tab[t + 6] = 1
        mut g_tab[t + 7] = 1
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
                        if nd < 2 {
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

// Read the header h into the table.
fn parse_header(h: [u8]) (r: i64) {
    mut g_hdr = h
    mut g_tab = make([i64], (h.len / 32 + 64) * 8)
    mut g_ntab = 0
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
                mut r = add_tensor(p + 1, ke - p - 1, vs, ve)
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

// Where the entry of the tensor named in g_nm starts in g_tab, or -1.
fn find_tensor() (r: i64) {
    let i: i64 = 0
    let name: [u8] = g_nm[..g_nm_len]
    mut r = 0 - 1
    while i < g_ntab {
        let t: i64 = i * 8
        if same(g_hdr[g_tab[t]..g_tab[t] + g_tab[t + 1]], name) == 1 {
            mut r = t
            mut i = g_ntab
        }
        mut i = i + 1
    }
}

// The address of the bf16 tensor named in g_nm with d0 rows of d1 (d1 is
// 1 for a vector); the program stops when it is missing or different.
fn need(d0: i64, d1: i64) (r: i64) {
    let t: i64 = find_tensor()
    if t < 0 {
        mut r = fail_about(g_nm.ptr, " is not in the file")
    }
    if g_tab[t + 4] != 1 {
        mut r = fail_about(g_nm.ptr, " is not bf16")
    }
    if g_tab[t + 6] * g_tab[t + 7] != d0 * d1 {
        mut r = put_str(2, be_name())
        mut r = put_str(2, ": ")
        mut r = put_str(2, g_nm.ptr)
        mut r = put_str(2, ": ")
        mut r = put_num(2, g_tab[t + 6])
        mut r = put_str(2, " x ")
        mut r = put_num(2, g_tab[t + 7])
        mut r = fail_bare(" is not the expected shape")
    }
    if g_tab[t + 3] != d0 * d1 * 2 {
        mut r = fail_about(g_nm.ptr, " has the wrong number of bytes")
    }
    mut r = g_tab[t + 2]
}

// A bf16 vector of n made into a new f32 vector.
fn need_f32(n: i64) (r: i64) {
    let w: i64 = need(n, 1)
    mut r = __malloc(n * 4 + 16)
    let x: i64 = __vec_bf16_to_f32(r, w, n)
}

// Map the safetensors file path (a C string) and read its header into
// g_tab; g_data is where the bytes of the tensors start.  The program
// stops when the file cannot be read or is no safetensors file.
fn st_open(path: i64) (r: i64) {
    mut g_nm = make([u8], 512)
    let fd: i64 = __os_open(path, 0)
    if fd < 0 {
        mut r = fail_about(path, ": cannot open the file")
    }
    let size: i64 = __os_seek(fd, 0, 2)
    let m: i64 = __os_map_file(fd, size)
    if m < 0 {
        mut r = fail("cannot map the file")
    }
    if m == 0 {
        mut r = fail("cannot map the file")
    }
    mut r = __os_close(fd)
    let hlen: i64 = __mem_load(m)
    if hlen <= 0 {
        mut r = fail("not a safetensors file")
    }
    if hlen > size - 8 {
        mut r = fail("not a safetensors file")
    }
    mut g_data = m + 8 + hlen
    mut r = parse_header(view([u8], m + 8, hlen))
}
