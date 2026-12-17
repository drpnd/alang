// The LLM library (examples/llm): the tokenizer, and tokens written as
// text.
//
//   tk_load(path)        read a tokenizer.json
//   tk_encode(t, ids)    the ids of the text t; their number
//   tk_find_str(s)       the id of a token by its text (special tokens)
//   out_token(fd, id)    write a token's text (out_flush at the end)

// === Tokenizer ===
//
// A tokenizer.json of Hugging Face's tokenizers with a BPE model and byte
// fallback, as Gemma's.  The normalizer writes every space as U+2581
// ("▁"), and the pre-tokenizer splits at spaces, of which there are none
// after that, so a whole text is one word.  tk_encode does what tokenizers' BPE does with
// a word: it starts from the characters (a character that is no token
// becomes the <0xHH> tokens of its bytes), then merges, again and again,
// the neighbouring pair whose merge comes first in the list of merges, the
// leftmost one of equal pairs.  Decoding writes "▁" as a space, a <0xHH>
// token as its byte, and nothing for a special token.
//
// The file, the texts and the tables are slices: the JSON is read with
// places in the slice of the file (a part s[..e] where a value ends at e),
// and every index is checked.

let g_tk_n: i64 = 0        // ids 0 .. g_tk_n - 1
let g_tk_off: [i64]        // per id: where its text starts in g_tk_text
let g_tk_len: [i64]        // per id: the bytes of its text (-1: no token)
let g_tk_text: [u8]        // the texts of the tokens, unescaped
let g_tk_used: i64 = 0
let g_tk_flags: [u8]       // per id: 1 special, 2 a byte token
let g_tk_bval: [u8]        // per id: the byte of a byte token
let g_tk_byte: [i64]       // per byte value: the id of <0xHH>
let g_tk_hash: [i64]       // texts -> ids: id + 1 per slot, 0 empty
let g_tk_hmask: i64 = 0
let g_tk_pairs: [i64]      // merges: two words per slot, a * 2^20 + b + 1
let g_tk_pmask: i64 = 0    // and rank * 2^20 + the merged id
let g_tk_nmerges: i64 = 0
let g_tk_bad: i64 = 0      // merges whose tokens are missing
let g_tk_unk: i64 = 0
let g_tk_ignore_merges: i64 = 0
let g_tk_tmp: [u8]         // room for three token texts
let g_js_end: i64 = 0

// Room for tk_encode: the symbols and the heap of pairs.
let g_sy_cap: i64 = 0
let g_sy_id: [i64]
let g_sy_prev: [i64]
let g_sy_next: [i64]
let g_hp: [i64]
let g_hn: i64 = 0
let g_norm: [u8]

fn text_hash(t: [u8]) (r: i64) {
    let h: i64 = 5381
    for c in t {
        mut h = (h ^ c) * 1099511628211
    }
    mut r = h ^ (h >> 29)
}

// The text of token id.
fn tk_text(id: i64) (r: [u8]) {
    let o: i64 = g_tk_off[id]
    mut r = g_tk_text[o..o + g_tk_len[id]]
}

// The id of the token whose text is t, or -1.
fn tk_find(t: [u8]) (r: i64) {
    let i: i64 = text_hash(t) & g_tk_hmask
    mut r = 0 - 1
    let id: i64 = g_tk_hash[i]
    while id != 0 {
        mut id = id - 1
        if g_tk_len[id] == t.len {
            if same(tk_text(id), t) == 1 {
                mut r = id
                mut i = 0 - 1
            }
        }
        if i < 0 {
            mut id = 0
        } else {
            mut i = (i + 1) & g_tk_hmask
            mut id = g_tk_hash[i]
        }
    }
}

fn tk_find_str(s: string) (r: i64) {
    mut r = tk_find(cs(s))
}

fn tk_hash_put(id: i64) (r: i64) {
    let i: i64 = text_hash(tk_text(id)) & g_tk_hmask
    while g_tk_hash[i] != 0 {
        mut i = (i + 1) & g_tk_hmask
    }
    mut g_tk_hash[i] = id + 1
    mut r = i
}

fn pair_slot(key: i64) (r: i64) {
    let x: i64 = key * 2654435761
    mut r = (x ^ (x >> 31)) & g_tk_pmask
}

// rank * 2^20 + merged id of the merge of a and b, or -1.
fn tk_pair(a: i64, b: i64) (r: i64) {
    let key: i64 = a * 1048576 + b + 1
    let i: i64 = pair_slot(key)
    mut r = 0 - 1
    let k: i64 = g_tk_pairs[i * 2]
    while k != 0 {
        if k == key {
            mut r = g_tk_pairs[i * 2 + 1]
            mut k = 0
        } else {
            mut i = (i + 1) & g_tk_pmask
            mut k = g_tk_pairs[i * 2]
        }
    }
}

// A later merge of the same pair replaces an earlier one, as in
// tokenizers' map of merges.
fn tk_pair_put(a: i64, b: i64, v: i64) (r: i64) {
    let key: i64 = a * 1048576 + b + 1
    let i: i64 = pair_slot(key)
    let k: i64 = g_tk_pairs[i * 2]
    while k != 0 {
        if k == key {
            mut k = 0
        } else {
            mut i = (i + 1) & g_tk_pmask
            mut k = g_tk_pairs[i * 2]
        }
    }
    mut g_tk_pairs[i * 2] = key
    mut g_tk_pairs[i * 2 + 1] = v
    mut r = i
}

// --- JSON ---

// The first place at or after p in s that is not white space, or s.len
// (p when p is at or behind the end).
fn js_ws(s: [u8], p: i64) (r: i64) {
    mut r = p
    let go: i64 = 1
    while go == 1 {
        if r >= s.len {
            mut go = 0
        } else {
            if s[r] > 32 {
                mut go = 0
            } else {
                mut r = r + 1
            }
        }
    }
}

// The place behind the string whose quote is at p.
fn js_str_end(s: [u8], p: i64) (r: i64) {
    let q: i64 = p + 1
    let go: i64 = 1
    while go == 1 {
        if q >= s.len {
            mut go = 0
        } else {
            let c: i64 = s[q]
            if c == 92 {
                mut q = q + 2
            } else {
                if c == 34 {
                    mut go = 0
                } else {
                    mut q = q + 1
                }
            }
        }
    }
    mut r = q + 1
}

// The place behind the value that starts at p.
fn js_skip(s: [u8], p: i64) (r: i64) {
    let depth: i64 = 0
    let q: i64 = p
    let go: i64 = 1
    let close: i64 = 0
    while go == 1 {
        if q >= s.len {
            mut go = 0
        } else {
            let c: i64 = s[q]
            if c == 34 {
                mut q = js_str_end(s, q)
                if depth == 0 {
                    mut go = 0
                }
            } else {
                if c == 123 || c == 91 {
                    mut depth = depth + 1
                    mut q = q + 1
                } else {
                    mut close = 0
                    if c == 125 || c == 93 {
                        mut close = 1
                    }
                    if close == 1 {
                        if depth == 0 {
                            mut go = 0
                        } else {
                            mut depth = depth - 1
                            mut q = q + 1
                            if depth == 0 {
                                mut go = 0
                            }
                        }
                    } else {
                        if depth == 0 {
                            if c == 44 || c <= 32 {
                                mut go = 0
                            } else {
                                mut q = q + 1
                            }
                        } else {
                            mut q = q + 1
                        }
                    }
                }
            }
        }
    }
    mut r = q
}

fn hex_val(c: i64) (r: i64) {
    mut r = 0 - 1
    if c >= 48 && c <= 57 {
        mut r = c - 48
    }
    if c >= 65 && c <= 70 {
        mut r = c - 55
    }
    if c >= 97 && c <= 102 {
        mut r = c - 87
    }
}

// The four hexadecimal digits at p in s.
fn hex4(s: [u8], p: i64) (r: i64) {
    let h: [u8] = s[p..p + 4]
    mut r = hex_val(h[0]) * 4096 + hex_val(h[1]) * 256
    mut r = r + hex_val(h[2]) * 16 + hex_val(h[3])
}

// The UTF-8 bytes of the code point cp at the start of dst; their number.
fn put_utf8(dst: [u8], cp: i64) (r: i64) {
    if cp < 128 {
        mut dst[0] = cp
        mut r = 1
    } else {
        if cp < 2048 {
            mut dst[0] = 192 + (cp >> 6)
            mut dst[1] = 128 + (cp & 63)
            mut r = 2
        } else {
            if cp < 65536 {
                mut dst[0] = 224 + (cp >> 12)
                mut dst[1] = 128 + ((cp >> 6) & 63)
                mut dst[2] = 128 + (cp & 63)
                mut r = 3
            } else {
                mut dst[0] = 240 + (cp >> 18)
                mut dst[1] = 128 + ((cp >> 12) & 63)
                mut dst[2] = 128 + ((cp >> 6) & 63)
                mut dst[3] = 128 + (cp & 63)
                mut r = 4
            }
        }
    }
}

// The string whose quote is at p in s, unescaped, at the start of dst;
// the number of bytes.  g_js_end is the place behind it.
fn js_str(s: [u8], p: i64, dst: [u8]) (r: i64) {
    let q: i64 = p + 1
    let n: i64 = 0
    let go: i64 = 1
    while go == 1 {
        if q >= s.len {
            mut go = 0
        } else {
            let c: i64 = s[q]
            if c == 34 {
                mut go = 0
            } else {
                if c == 92 {
                    let d: i64 = s[q + 1]
                    mut q = q + 2
                    if d == 117 {
                        let cp: i64 = hex4(s, q)
                        mut q = q + 4
                        if cp >= 55296 && cp < 56320 && q + 6 <= s.len {
                            if s[q] == 92 && s[q + 1] == 117 {
                                let lo: i64 = hex4(s, q + 2)
                                mut q = q + 6
                                mut cp = 65536 + (cp - 55296) * 1024 + (lo - 56320)
                            }
                        }
                        mut n = n + put_utf8(dst[n..], cp)
                    } else {
                        let v: i64 = d
                        if d == 110 {
                            mut v = 10
                        }
                        if d == 116 {
                            mut v = 9
                        }
                        if d == 114 {
                            mut v = 13
                        }
                        if d == 98 {
                            mut v = 8
                        }
                        if d == 102 {
                            mut v = 12
                        }
                        mut dst[n] = v
                        mut n = n + 1
                    }
                } else {
                    mut dst[n] = c
                    mut n = n + 1
                    mut q = q + 1
                }
            }
        }
    }
    mut g_js_end = q + 1
    mut r = n
}

// --- Loading tokenizer.json ---

// The member of the object at p in s whose key is k: the place of its
// value, or -1.
fn js_member(s: [u8], p: i64, k: string) (r: i64) {
    mut r = 0 - 1
    let q: i64 = js_ws(s, p + 1)
    while q < s.len {
        if s[q] != 34 {
            mut q = s.len
        } else {
            let n: i64 = js_str(s, q, g_tk_tmp)
            let v: i64 = js_ws(s, js_ws(s, g_js_end) + 1)
            if text_is(g_tk_tmp[..n], k) == 1 {
                mut r = v
                mut q = s.len
            } else {
                mut q = js_ws(s, js_skip(s, v))
                if q < s.len {
                    if s[q] == 44 {
                        mut q = js_ws(s, q + 1)
                    } else {
                        mut q = s.len
                    }
                }
            }
        }
    }
}

// The vocabulary: an object of texts and ids.
fn tk_vocab(s: [u8], p: i64) (r: i64) {
    // first the largest id, for the size of the tables
    let q: i64 = js_ws(s, p + 1)
    let most: i64 = 0
    let count: i64 = 0
    while s[q] == 34 {
        mut q = js_str_end(s, q)
        let id: i64 = read_num(s, q)
        if id > most {
            mut most = id
        }
        mut count = count + 1
        mut q = js_ws(s, g_num_end)
        if s[q] == 44 {
            mut q = js_ws(s, q + 1)
        }
    }
    let vend: i64 = q
    mut g_tk_n = most + 1
    mut g_tk_off = make([i64], g_tk_n)
    mut g_tk_len = make([i64], g_tk_n)
    mut g_tk_flags = make([u8], g_tk_n)
    mut g_tk_bval = make([u8], g_tk_n)
    let i: i64 = 0
    while i < g_tk_n {
        mut g_tk_len[i] = 0 - 1
        mut i = i + 1
    }
    let hs: i64 = 1024
    while hs < count * 2 {
        mut hs = hs * 2
    }
    mut g_tk_hash = make([i64], hs)
    mut g_tk_hmask = hs - 1
    mut g_tk_text = make([u8], vend - p + 64)
    mut g_tk_used = 0
    mut q = js_ws(s, p + 1)
    while s[q] == 34 {
        let n: i64 = js_str(s, q, g_tk_text[g_tk_used..])
        let id: i64 = read_num(s, g_js_end)
        mut g_tk_off[id] = g_tk_used
        mut g_tk_len[id] = n
        mut g_tk_used = g_tk_used + n
        mut r = tk_hash_put(id)
        mut q = js_ws(s, g_num_end)
        if s[q] == 44 {
            mut q = js_ws(s, q + 1)
        }
    }
    mut r = count
}

// The merges: "a b" strings or ["a", "b"] arrays.
fn tk_merges(s: [u8], p: i64) (r: i64) {
    let q: i64 = js_ws(s, p + 1)
    let count: i64 = 0
    while q < s.len {
        if s[q] == 93 {
            mut q = s.len
        } else {
            mut q = js_ws(s, js_skip(s, q))
            mut count = count + 1
            if s[q] == 44 {
                mut q = js_ws(s, q + 1)
            }
        }
    }
    let ps: i64 = 1024
    while ps < count * 2 {
        mut ps = ps * 2
    }
    mut g_tk_pairs = make([i64], ps * 2)
    mut g_tk_pmask = ps - 1
    let a: [u8] = g_tk_tmp[..65536]
    let b: [u8] = g_tk_tmp[65536..131072]
    let ab: [u8] = g_tk_tmp[131072..]
    let rank: i64 = 0
    mut q = js_ws(s, p + 1)
    while rank < count {
        let na: i64 = 0
        let nb: i64 = 0
        if s[q] == 91 {
            mut na = js_str(s, js_ws(s, q + 1), a)
            mut q = js_ws(s, js_ws(s, g_js_end) + 1)
            mut nb = js_str(s, q, b)
            mut q = js_ws(s, g_js_end) + 1
        } else {
            let n: i64 = js_str(s, q, ab)
            mut q = g_js_end
            let sp: i64 = 0
            while sp < n {
                if ab[sp] == 32 {
                    mut na = sp
                    mut sp = n
                }
                mut sp = sp + 1
            }
            mut r = mem_copy(a, ab[..na])
            mut nb = n - na - 1
            mut r = mem_copy(b, ab[na + 1..n])
        }
        let ia: i64 = tk_find(a[..na])
        let ib: i64 = tk_find(b[..nb])
        mut r = mem_copy(ab, a[..na])
        mut r = mem_copy(ab[na..], b[..nb])
        let iab: i64 = tk_find(ab[..na + nb])
        if ia >= 0 && ib >= 0 && iab >= 0 {
            mut r = tk_pair_put(ia, ib, rank * 1048576 + iab)
        } else {
            mut g_tk_bad = g_tk_bad + 1
        }
        mut rank = rank + 1
        mut q = js_ws(s, q)
        if s[q] == 44 {
            mut q = js_ws(s, q + 1)
        }
    }
    mut g_tk_nmerges = count
    mut r = count
}

// The added tokens: mark the special ones.
fn tk_added(s: [u8], p: i64) (r: i64) {
    let q: i64 = js_ws(s, p + 1)
    mut r = 0
    while s[q] == 123 {
        let end: i64 = js_skip(s, q)
        let o: [u8] = s[..end]
        let v: i64 = js_member(o, q, "id")
        let sp: i64 = js_member(o, q, "special")
        if v >= 0 && sp >= 0 {
            let id: i64 = read_num(o, v)
            if id < g_tk_n {
                if o[sp] == 116 {
                    mut g_tk_flags[id] = g_tk_flags[id] | 1
                    mut r = r + 1
                }
            }
        }
        mut q = js_ws(s, end)
        if s[q] == 44 {
            mut q = js_ws(s, q + 1)
        }
    }
}

let g_tk_nspecial: i64 = 0

fn tk_load(path: i64) (r: i64) {
    let fd: i64 = __os_open(path, 0)
    if fd < 0 {
        mut r = fail_about(path, ": cannot open the tokenizer (give --tokenizer FILE)")
    }
    let size: i64 = __os_seek(fd, 0, 2)
    let m: i64 = __os_map_file(fd, size)
    if m <= 0 {
        mut r = fail("cannot map the tokenizer")
    }
    mut r = __os_close(fd)
    let s: [u8] = view([u8], m, size)
    mut g_tk_tmp = make([u8], 65536 * 3)
    let top: i64 = js_ws(s, 0)
    let model: i64 = js_member(s, top, "model")
    if model < 0 {
        mut r = fail("the tokenizer has no model")
    }
    let ty: i64 = js_member(s, model, "type")
    if ty < 0 {
        mut r = fail("the tokenizer model has no type")
    }
    if quoted_is(s, ty + 1, "BPE") == 0 {
        mut r = fail("the tokenizer model is not BPE")
    }
    let im: i64 = js_member(s, model, "ignore_merges")
    if im >= 0 {
        if s[im] == 116 {
            mut g_tk_ignore_merges = 1
        }
    }
    let vocab: i64 = js_member(s, model, "vocab")
    if vocab < 0 {
        mut r = fail("the tokenizer has no vocabulary")
    }
    mut r = tk_vocab(s, vocab)
    let merges: i64 = js_member(s, model, "merges")
    if merges < 0 {
        mut r = fail("the tokenizer has no merges")
    }
    mut r = tk_merges(s, merges)
    let added: i64 = js_member(s, top, "added_tokens")
    if added >= 0 {
        mut g_tk_nspecial = tk_added(s, added)
    }
    // the byte tokens <0x00> .. <0xFF>
    mut g_tk_byte = make([i64], 256)
    let hx: [u8] = cs("0123456789ABCDEF")
    let t: [u8] = g_tk_tmp[..6]
    let b: i64 = 0
    while b < 256 {
        mut t[0] = 60
        mut t[1] = 48
        mut t[2] = 120
        mut t[3] = hx[b >> 4]
        mut t[4] = hx[b & 15]
        mut t[5] = 62
        let id: i64 = tk_find(t)
        mut g_tk_byte[b] = id
        if id >= 0 {
            mut g_tk_flags[id] = g_tk_flags[id] | 2
            mut g_tk_bval[id] = b
        }
        mut b = b + 1
    }
    mut g_tk_unk = tk_find_str("<unk>")
    mut r = 0
}

// --- Encoding ---

fn hp_push(k: i64) (r: i64) {
    let i: i64 = g_hn
    mut g_hn = g_hn + 1
    let go: i64 = 1
    while go == 1 {
        if i == 0 {
            mut go = 0
        } else {
            let up: i64 = (i - 1) / 2
            let ku: i64 = g_hp[up]
            if ku > k {
                mut g_hp[i] = ku
                mut i = up
            } else {
                mut go = 0
            }
        }
    }
    mut g_hp[i] = k
    mut r = i
}

// (A function's last statement must not be a call or a store: its value
// would become the result.)
fn hp_pop() (r: i64) {
    let top: i64 = g_hp[0]
    mut g_hn = g_hn - 1
    let k: i64 = g_hp[g_hn]
    let i: i64 = 0
    let go: i64 = 1
    while go == 1 {
        let c: i64 = i * 2 + 1
        if c >= g_hn {
            mut go = 0
        } else {
            if c + 1 < g_hn {
                if g_hp[c + 1] < g_hp[c] {
                    mut c = c + 1
                }
            }
            let kc: i64 = g_hp[c]
            if kc < k {
                mut g_hp[i] = kc
                mut i = c
            } else {
                mut go = 0
            }
        }
    }
    mut g_hp[i] = k
    mut r = top
}

// The pair of the symbol at i and the one after it into the heap.
fn tk_push_pair(i: i64) (r: i64) {
    mut r = 0
    let j: i64 = g_sy_next[i]
    if j >= 0 {
        let v: i64 = tk_pair(g_sy_id[i], g_sy_id[j])
        if v >= 0 {
            mut r = hp_push((v >> 20) * 16777216 + i)
        }
    }
}

fn tk_room(n: i64) (r: i64) {
    if n > g_sy_cap {
        mut g_sy_cap = n * 2 + 1024
        mut g_sy_id = make([i64], g_sy_cap)
        mut g_sy_prev = make([i64], g_sy_cap)
        mut g_sy_next = make([i64], g_sy_cap)
        mut g_hp = make([i64], g_sy_cap * 3)
        mut g_norm = make([u8], g_sy_cap * 3)
    }
    mut r = g_sy_cap
}

// The bytes in a UTF-8 character that starts with the byte c.
fn utf8_size(c: i64) (r: i64) {
    mut r = 1
    if c >= 192 {
        mut r = 2
    }
    if c >= 224 {
        mut r = 3
    }
    if c >= 240 {
        mut r = 4
    }
}

// The ids of the text s, at the start of out; their number.
fn tk_encode(s: [u8], out: [i64]) (r: i64) {
    mut r = tk_room(s.len * 3)
    // spaces as U+2581
    let m: i64 = 0
    for c in s {
        if c == 32 {
            mut g_norm[m] = 226
            mut g_norm[m + 1] = 150
            mut g_norm[m + 2] = 129
            mut m = m + 3
        } else {
            mut g_norm[m] = c
            mut m = m + 1
        }
    }
    let norm: [u8] = g_norm[..m]
    mut r = 0
    let whole: i64 = 0 - 1
    if g_tk_ignore_merges == 1 {
        mut whole = tk_find(norm)
    }
    if whole >= 0 {
        mut out[0] = whole
        mut r = 1
    } else {
        if m > 0 {
            // the characters, or the bytes of those that are no token
            let ns: i64 = 0
            let i: i64 = 0
            while i < m {
                let csz: i64 = utf8_size(norm[i])
                if i + csz > m {
                    mut csz = m - i
                }
                let ch: [u8] = norm[i..i + csz]
                let id: i64 = tk_find(ch)
                if id >= 0 {
                    mut g_sy_id[ns] = id
                    mut ns = ns + 1
                } else {
                    for c in ch {
                        let bid: i64 = g_tk_byte[c]
                        if bid < 0 {
                            mut bid = g_tk_unk
                        }
                        mut g_sy_id[ns] = bid
                        mut ns = ns + 1
                    }
                }
                mut i = i + csz
            }
            mut i = 0
            while i < ns {
                mut g_sy_prev[i] = i - 1
                mut g_sy_next[i] = i + 1
                mut i = i + 1
            }
            mut g_sy_next[ns - 1] = 0 - 1
            // merge the pair that comes first, again and again
            mut g_hn = 0
            mut i = 0
            while i < ns - 1 {
                mut r = tk_push_pair(i)
                mut i = i + 1
            }
            while g_hn > 0 {
                let hk: i64 = hp_pop()
                let p: i64 = hk & 16777215
                let rank: i64 = hk >> 24
                let a: i64 = g_sy_id[p]
                let q: i64 = g_sy_next[p]
                if a >= 0 && q >= 0 {
                    let v: i64 = tk_pair(a, g_sy_id[q])
                    if v >= 0 && (v >> 20) == rank {
                        mut g_sy_id[p] = v & 1048575
                        mut g_sy_id[q] = 0 - 1
                        let q2: i64 = g_sy_next[q]
                        mut g_sy_next[p] = q2
                        if q2 >= 0 {
                            mut g_sy_prev[q2] = p
                        }
                        let pp: i64 = g_sy_prev[p]
                        if pp >= 0 {
                            mut r = tk_push_pair(pp)
                        }
                        mut r = tk_push_pair(p)
                    }
                }
            }
            mut r = 0
            mut i = 0
            while i >= 0 {
                mut out[r] = g_sy_id[i]
                mut r = r + 1
                mut i = g_sy_next[i]
            }
        }
    }
}

// --- Decoding ---

// The text of token id at the start of dst (nothing for a special
// token); its bytes.
fn tk_piece(id: i64, dst: [u8]) (r: i64) {
    mut r = 0
    if id >= 0 && id < g_tk_n {
        let f: i64 = g_tk_flags[id]
        if (f & 2) != 0 {
            mut dst[0] = g_tk_bval[id]
            mut r = 1
        } else {
            if (f & 1) == 0 {
                let t: [u8] = tk_text(id)
                let i: i64 = 0
                while i < t.len {
                    let c: i64 = t[i]
                    if c == 226 && i + 2 < t.len {
                        if t[i + 1] == 150 && t[i + 2] == 129 {
                            mut c = 32
                            mut i = i + 2
                        }
                    }
                    mut dst[r] = c
                    mut r = r + 1
                    mut i = i + 1
                }
            }
        }
    }
}

// --- Writing tokens as text ---
//
// As the decoder of tokenizers does (ByteFallback): a run of byte tokens
// is written as its bytes when they are UTF-8, else as one U+FFFD for each
// byte.  So the bytes of a token wait until the next token that is not a
// byte token, or the end of the answer.

let g_pend: [u8]           // the bytes of the byte tokens so far
let g_pend_n: i64 = 0
let g_piece: [u8]          // the text of one token

fn utf8_cont(t: [u8], i: i64, lo: i64, hi: i64) (r: i64) {
    let c: i64 = t[i]
    mut r = 0
    if c >= lo && c <= hi {
        mut r = 1
    }
}

// 1 when the bytes of t are UTF-8.
fn utf8_ok(t: [u8]) (r: i64) {
    let i: i64 = 0
    mut r = 1
    while i < t.len {
        let c: i64 = t[i]
        let k: i64 = 0
        let lo: i64 = 128
        let hi: i64 = 191
        if c < 128 {
            mut k = 1
        }
        if c >= 194 && c <= 223 {
            mut k = 2
        }
        if c >= 224 && c <= 239 {
            mut k = 3
            if c == 224 {
                mut lo = 160
            }
            if c == 237 {
                mut hi = 159
            }
        }
        if c >= 240 && c <= 244 {
            mut k = 4
            if c == 240 {
                mut lo = 144
            }
            if c == 244 {
                mut hi = 143
            }
        }
        if k == 0 {
            mut r = 0
        } else {
            if i + k > t.len {
                mut r = 0
            } else {
                if k >= 2 {
                    if utf8_cont(t, i + 1, lo, hi) == 0 {
                        mut r = 0
                    }
                }
                if k >= 3 {
                    if utf8_cont(t, i + 2, 128, 191) == 0 {
                        mut r = 0
                    }
                }
                if k == 4 {
                    if utf8_cont(t, i + 3, 128, 191) == 0 {
                        mut r = 0
                    }
                }
            }
        }
        if r == 0 {
            mut i = t.len
        } else {
            mut i = i + k
        }
    }
}

fn out_flush(fd: i64) (r: i64) {
    mut r = 0
    if g_pend_n > 0 {
        if utf8_ok(g_pend[..g_pend_n]) == 1 {
            mut r = __os_write(fd, g_pend.ptr, g_pend_n)
        } else {
            let i: i64 = 0
            while i < g_pend_n {
                __byte_store(g_out, 50, 239)
                __byte_store(g_out, 51, 191)
                __byte_store(g_out, 52, 189)
                mut r = __os_write(fd, g_out + 50, 3)
                mut i = i + 1
            }
        }
        mut g_pend_n = 0
    }
}

fn out_token(fd: i64, id: i64) (r: i64) {
    mut r = 0
    if g_pend.len == 0 {
        mut g_pend = make([u8], 4096)
    }
    if id >= 0 && id < g_tk_n {
        if (g_tk_flags[id] & 2) != 0 {
            if g_pend_n == g_pend.len {
                mut r = out_flush(fd)
            }
            mut g_pend[g_pend_n] = g_tk_bval[id]
            mut g_pend_n = g_pend_n + 1
        } else {
            let k: i64 = tk_piece(id, g_piece)
            if k > 0 {
                mut r = out_flush(fd)
                mut r = __os_write(fd, g_piece.ptr, k)
            }
        }
    }
}
