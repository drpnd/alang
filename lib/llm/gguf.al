// The LLM library (lib/llm): models in GGUF files, the format of
// llama.cpp, in which models are published with weights of 4 to 8 bits.
//
//   gguf_is(path)        1 when the file at path (a C string) begins as a
//                        GGUF file does
//   gguf_open(path)      map it, read its settings, and put its tensors
//                        into the table of safetensors.al (g_tab) under
//                        the names the checkpoints of Hugging Face give
//                        them, with the shapes of those checkpoints; the
//                        settings as config.json has them in g_gg_cfg
//   gg_find(key)         a setting: its entry, or -1
//   gg_int, gg_f64, gg_str, gg_arr_len, gg_arr_int, gg_arr_f64
//                        what a setting holds
//
// A GGUF file (version 2 or 3) is "GGUF", its version (4 bytes), the
// number of its tensors and of its settings (8 bytes each), the settings
// (each a name, a type and a value: a number, a text, or a list of
// either), the tensors (each a name, its number of dimensions, the
// dimensions from the one whose values lie next to each other, its type,
// and where its bytes start behind the start of the data), then the data
// from the next multiple of general.alignment (32 when the file does not
// say).  Every number is little-endian; a text is its length (8 bytes)
// and its bytes.
//
// The engine reads the families of models whose GGUF files it knows
// (general.architecture): muse-glimmer and gemma4.  A tensor gets the
// name of the checkpoint of Hugging Face it was made from
// (blk.3.attn_q.weight is model.language_model.layers.3.self_attn.
// q_proj.weight), so the family's file (glimmer.al, gemma4.al) reads it
// as it reads that checkpoint; a tensor whose name the library does not
// know keeps its own.  A matrix of the file has the rows the checkpoint
// has, as the file has them: llama.cpp writes some of them in another
// order (the rows of Muse Glimmer's q and k matrices go pair by pair,
// for its rotation of pairs), and changes some of the numbers (the norms
// of Muse Glimmer multiply by their weights, which were 1 + the weights
// of the checkpoint).  The settings the family needs are written as
// config.json has them, with "gguf_file": true, which tells the family
// that the file is such a one (gguf_config).
//
// The types of the values: f32, f16, bf16 as in safetensors files, and
// the blocks of llama.cpp (ST_Q4_0, ST_Q8_0, ST_Q4_K, ST_Q6_K in
// safetensors.al): the engine multiplies such matrices as they lie in
// the file (team.al), and makes rows of them f32 where it needs floats
// (the embeddings, a vector, and every matrix with --bf16).

import "lib/buf.al"
import "lib/json.al"

// the types of the values of a setting
const GGV_U8 = 0
const GGV_I8 = 1
const GGV_U16 = 2
const GGV_I16 = 3
const GGV_U32 = 4
const GGV_I32 = 5
const GGV_F32 = 6
const GGV_BOOL = 7
const GGV_STR = 8
const GGV_ARR = 9
const GGV_U64 = 10
const GGV_I64 = 11
const GGV_F64 = 12

// the types of the tensors (GGML_TYPE_*)
const GGT_F32 = 0
const GGT_F16 = 1
const GGT_Q4_0 = 2
const GGT_Q8_0 = 8
const GGT_Q4_K = 12
const GGT_Q6_K = 14
const GGT_BF16 = 30

// An entry of g_gg_kv: GG_KV words for every setting.
const GG_KV = 6
const GK_NAME = 0       // the address of its name
const GK_NLEN = 1       // the bytes of its name
const GK_TYPE = 2       // GGV_*
const GK_VAL = 3        // the address of its value (of the first item of a list)
const GK_LEN = 4        // a text: its bytes; a list: its items
const GK_ITEM = 5       // a list: the type of its items

const GG_MAX_DIMS = 4
// The most layers that a file may say it has (ARCH.block_count): far above
// any model, and few enough that a wrong number does not fill the memory
// with the settings of layers that are not there.
const GG_MAX_LAYERS = 4096

let g_gguf: i64 = 0         // 1 when the model is a GGUF file
let g_gg_kv: [i64]
let g_gg_nkv: i64 = 0
let g_gg_end: i64 = 0       // behind the last byte of the mapped file
let g_gg_arch: [u8]         // general.architecture
let g_gg_cfg: [u8]          // the settings as config.json would have them
let g_gg_names: [u8]        // the names of the tensors as the engine names them
let g_gg_nlen: i64 = 0

// === Reading the file ===

// The value of v bytes at p, little-endian, without a sign (v <= 8).
fn gg_u(p: i64, v: i64) (r: i64) {
    let b: [u8] = view([u8], p, v)
    mut r = 0
    let i: i64 = v - 1
    while i >= 0 {
        mut r = r * 256 + b[i]
        mut i = i - 1
    }
}

// The program stops unless n bytes from p lie in the file.
fn gg_room(p: i64, n: i64) (r: i64) {
    mut r = 0
    if n < 0 || p + n > g_gg_end || p + n < p {
        mut r = fail("the GGUF file ends inside its header")
    }
}

// The bytes of one value of a setting of type t (0 for a text or a list).
fn gg_size(t: i64) (r: i64) {
    mut r = 0
    if t == GGV_U8 || t == GGV_I8 || t == GGV_BOOL {
        mut r = 1
    } else if t == GGV_U16 || t == GGV_I16 {
        mut r = 2
    } else if t == GGV_U32 || t == GGV_I32 || t == GGV_F32 {
        mut r = 4
    } else if t == GGV_U64 || t == GGV_I64 || t == GGV_F64 {
        mut r = 8
    }
}

// A text of the header at p: behind it.
fn gg_skip_str(p: i64) (r: i64) {
    let e: i64 = gg_room(p, 8)
    let n: i64 = gg_u(p, 8)
    mut e = gg_room(p + 8, n)
    mut r = p + 8 + n
}

// Behind the value of type t at p (a list: behind its last item).
fn gg_skip(p: i64, t: i64) (r: i64) {
    if t == GGV_STR {
        mut r = gg_skip_str(p)
    } else if t == GGV_ARR {
        let e: i64 = gg_room(p, 12)
        let it: i64 = gg_u(p, 4)
        let n: i64 = gg_u(p + 4, 8)
        mut r = p + 12
        // a count above 2^63 is a negative number here, which would take
        // the place backward and out of the file
        if n < 0 {
            mut e = fail("the GGUF file ends inside its header")
        }
        if it == GGV_STR {
            let i: i64 = 0
            while i < n {
                mut r = gg_skip_str(r)
                mut i = i + 1
            }
        } else if gg_size(it) > 0 {
            if n > (g_gg_end - r) / gg_size(it) {
                mut e = fail("the GGUF file ends inside its header")
            }
            mut r = r + n * gg_size(it)
        } else {
            mut r = fail("a setting of the GGUF file is a list of lists")
        }
    } else {
        let s: i64 = gg_size(t)
        if s == 0 {
            mut r = fail("a setting of the GGUF file has a type that is not one")
        }
        let e: i64 = gg_room(p, s)
        mut r = p + s
    }
}

// The setting key: its entry, or -1.
fn gg_find(key: string) (r: i64) {
    let k: [u8] = cs(key)
    mut r = -1
    let i: i64 = 0
    while i < g_gg_nkv {
        let e: i64 = i * GG_KV
        if g_gg_kv[e + GK_NLEN] == k.len {
            if same(view([u8], g_gg_kv[e + GK_NAME], k.len), k) == 1 {
                mut r = i
                mut i = g_gg_nkv
            }
        }
        mut i = i + 1
    }
}

// The setting "ARCH.key" (ARCH general.architecture): its entry, or -1.
fn gg_find_arch(key: string) (r: i64) {
    let k: [u8] = cs(key)
    let n: [u8] = make([u8], g_gg_arch.len + 1 + k.len + 1)
    let e: i64 = mem_copy(n, g_gg_arch)
    mut n[g_gg_arch.len] = '.'
    mut e = mem_copy(n[g_gg_arch.len + 1..], k)
    mut r = gg_find(n.ptr)
    mut e = __release(n.ptr, n.len)
}

// The number of type t at p as an i64 (a float cut toward zero).
fn gg_load_int(p: i64, t: i64) (r: i64) {
    mut r = 0
    if t == GGV_U8 || t == GGV_BOOL {
        mut r = gg_u(p, 1)
    } else if t == GGV_I8 {
        mut r = gg_u(p, 1)
        if r >= 128 {
            mut r = r - 256
        }
    } else if t == GGV_U16 {
        mut r = gg_u(p, 2)
    } else if t == GGV_I16 {
        mut r = gg_u(p, 2)
        if r >= 32768 {
            mut r = r - 65536
        }
    } else if t == GGV_U32 {
        mut r = gg_u(p, 4)
    } else if t == GGV_I32 {
        mut r = gg_u(p, 4)
        if r >= 2147483648 {
            mut r = r - 4294967296
        }
    } else if t == GGV_U64 || t == GGV_I64 {
        mut r = gg_u(p, 8)
    } else if t == GGV_F32 || t == GGV_F64 {
        mut r = i64(gg_load_f64(p, t))
    }
}

// The number of type t at p as an f64.
fn gg_load_f64(p: i64, t: i64) (r: f64) {
    if t == GGV_F32 {
        mut r = view([f32], p, 1)[0]
    } else if t == GGV_F64 {
        mut r = view([f64], p, 1)[0]
    } else {
        let n: i64 = gg_load_int(p, t)
        mut r = n
    }
}

// The number of the setting key (of "ARCH.key" when arch is 1), or d
// when the file has none or it is a text or a list.
fn gg_num_entry(key: string, arch: i64) (r: i64) {
    if arch == 1 {
        mut r = gg_find_arch(key)
    } else {
        mut r = gg_find(key)
    }
    if r >= 0 {
        let t: i64 = g_gg_kv[r * GG_KV + GK_TYPE]
        if t == GGV_STR || t == GGV_ARR {
            mut r = -1
        }
    }
}

fn gg_int(key: string, arch: i64, d: i64) (r: i64) {
    let i: i64 = gg_num_entry(key, arch)
    mut r = d
    if i >= 0 {
        mut r = gg_load_int(g_gg_kv[i * GG_KV + GK_VAL], g_gg_kv[i * GG_KV + GK_TYPE])
    }
}

fn gg_f64(key: string, arch: i64, d: f64) (r: f64) {
    let i: i64 = gg_num_entry(key, arch)
    mut r = d
    if i >= 0 {
        mut r = gg_load_f64(g_gg_kv[i * GG_KV + GK_VAL], g_gg_kv[i * GG_KV + GK_TYPE])
    }
}

// The text of the setting key, empty when it has none.
fn gg_str(key: string) (r: [u8]) {
    let i: i64 = gg_find(key)
    mut r = make([u8], 0)
    if i >= 0 && g_gg_kv[i * GG_KV + GK_TYPE] == GGV_STR {
        mut r = view([u8], g_gg_kv[i * GG_KV + GK_VAL], g_gg_kv[i * GG_KV + GK_LEN])
    }
}

// The items of the list "ARCH.key", 0 when it is none.
fn gg_arr_len(key: string) (r: i64) {
    let i: i64 = gg_find_arch(key)
    mut r = 0
    if i >= 0 && g_gg_kv[i * GG_KV + GK_TYPE] == GGV_ARR {
        mut r = g_gg_kv[i * GG_KV + GK_LEN]
    }
}

// Item k of the list "ARCH.key" of numbers; or, when the setting is one
// number, that number; d when it is neither.
fn gg_arr_int(key: string, k: i64, d: i64) (r: i64) {
    let i: i64 = gg_find_arch(key)
    mut r = d
    if i >= 0 {
        let e: i64 = i * GG_KV
        let t: i64 = g_gg_kv[e + GK_TYPE]
        if t == GGV_ARR {
            let it: i64 = g_gg_kv[e + GK_ITEM]
            if k >= 0 && k < g_gg_kv[e + GK_LEN] && gg_size(it) > 0 {
                mut r = gg_load_int(g_gg_kv[e + GK_VAL] + k * gg_size(it), it)
            }
        } else if t != GGV_STR {
            mut r = gg_load_int(g_gg_kv[e + GK_VAL], t)
        }
    }
}

fn gg_arr_f64(key: string, k: i64, d: f64) (r: f64) {
    let i: i64 = gg_find_arch(key)
    mut r = d
    if i >= 0 {
        let e: i64 = i * GG_KV
        let t: i64 = g_gg_kv[e + GK_TYPE]
        if t == GGV_ARR {
            let it: i64 = g_gg_kv[e + GK_ITEM]
            if k >= 0 && k < g_gg_kv[e + GK_LEN] && gg_size(it) > 0 {
                mut r = gg_load_f64(g_gg_kv[e + GK_VAL] + k * gg_size(it), it)
            }
        } else if t != GGV_STR {
            mut r = gg_load_f64(g_gg_kv[e + GK_VAL], t)
        }
    }
}

// 1 when the file at path (a C string) begins with "GGUF".
fn gguf_is(path: i64) (r: i64) {
    mut r = 0
    let fd: i64 = __os_open(path, 0)
    if fd >= 0 {
        let b: i64 = __malloc(16)
        if __os_read(fd, b, 4) == 4 {
            if gg_u(b, 4) == 1179993927 {
                mut r = 1
            }
        }
        __release(b, 16)
        let e: i64 = __os_close(fd)
    }
}

// === Names ===

// The name of the checkpoint for the tensor of the GGUF file named g, in
// g_nm (its own name when the library does not know it).
fn gg_hf_name(g: [u8]) (r: i64) {
    let pre: string = "model.language_model."
    mut r = 0
    if g.len > 4 && same(g[..4], cs("blk.")) == 1 {
        // blk.N.REST
        let p: i64 = 4
        let n: i64 = 0
        while p < g.len && is_digit(g[p]) == 1 {
            mut n = n * 10 + g[p] - '0'
            mut p = p + 1
        }
        if p > 4 && p < g.len && g[p] == '.' {
            let s: string = gg_layer_name(g[p + 1..])
            if s != 0 {
                mut r = nm_start(pre)
                mut r = nm_add("layers.")
                mut r = nm_num(n)
                mut r = nm_add(".")
                mut r = nm_add(s)
                return 1
            }
        }
    } else {
        let s: string = 0
        let top: i64 = 0
        if text_is(g, "token_embd.weight") == 1 {
            mut s = "embed_tokens.weight"
        } else if text_is(g, "output_norm.weight") == 1 {
            mut s = "norm.weight"
        } else if text_is(g, "output.weight") == 1 {
            mut s = "lm_head.weight"
            mut top = 1
        } else if text_is(g, "per_layer_token_embd.weight") == 1 {
            mut s = "embed_tokens_per_layer.weight"
        } else if text_is(g, "per_layer_model_proj.weight") == 1 {
            mut s = "per_layer_model_projection.weight"
        } else if text_is(g, "per_layer_proj_norm.weight") == 1 {
            mut s = "per_layer_projection_norm.weight"
        }
        if s != 0 {
            if top == 1 {
                mut r = nm_start(s)
            } else {
                mut r = nm_start(pre)
                mut r = nm_add(s)
            }
            return 1
        }
    }
    // a name the library does not know: as it stands
    mut g_nm_len = 0
    if g.len >= g_nm.len {
        mut r = fail("a tensor of the GGUF file has too long a name")
    }
    let e: i64 = mem_copy(g_nm, g)
    mut g_nm_len = g.len
    mut g_nm[g_nm_len] = 0
}

// The name in a layer of the checkpoint for REST of blk.N.REST, or 0.
fn gg_layer_name(t: [u8]) (r: string) {
    mut r = 0
    if text_is(t, "attn_norm.weight") == 1 {
        mut r = "input_layernorm.weight"
    } else if text_is(t, "attn_q.weight") == 1 {
        mut r = "self_attn.q_proj.weight"
    } else if text_is(t, "attn_k.weight") == 1 {
        mut r = "self_attn.k_proj.weight"
    } else if text_is(t, "attn_v.weight") == 1 {
        mut r = "self_attn.v_proj.weight"
    } else if text_is(t, "attn_output.weight") == 1 {
        mut r = "self_attn.o_proj.weight"
    } else if text_is(t, "attn_gate.weight") == 1 {
        mut r = "self_attn.gate_proj.weight"
    } else if text_is(t, "attn_q_norm.weight") == 1 {
        mut r = "self_attn.q_norm.weight"
    } else if text_is(t, "attn_k_norm.weight") == 1 {
        mut r = "self_attn.k_norm.weight"
    } else if text_is(t, "post_attention_norm.weight") == 1 {
        mut r = "post_attention_layernorm.weight"
    } else if text_is(t, "ffn_norm.weight") == 1 {
        mut r = "pre_feedforward_layernorm.weight"
    } else if text_is(t, "post_ffw_norm.weight") == 1 {
        mut r = "post_feedforward_layernorm.weight"
    } else if text_is(t, "ffn_gate.weight") == 1 {
        mut r = "mlp.gate_proj.weight"
    } else if text_is(t, "ffn_up.weight") == 1 {
        mut r = "mlp.up_proj.weight"
    } else if text_is(t, "ffn_down.weight") == 1 {
        mut r = "mlp.down_proj.weight"
    } else if text_is(t, "inp_gate.weight") == 1 {
        mut r = "per_layer_input_gate.weight"
    } else if text_is(t, "proj.weight") == 1 {
        mut r = "per_layer_projection.weight"
    } else if text_is(t, "post_norm.weight") == 1 {
        mut r = "post_per_layer_input_norm.weight"
    } else if text_is(t, "layer_output_scale.weight") == 1 {
        mut r = "layer_scalar"
    }
}

// The name in g_nm kept in g_gg_names: its address.
fn gg_keep_name() (r: i64) {
    if g_gg_nlen + g_nm_len + 1 > g_gg_names.len {
        let more: [u8] = make([u8], g_gg_names.len * 2 + g_nm_len + 4096)
        let e: i64 = mem_copy(more, g_gg_names[..g_gg_nlen])
        // the table points into the old names: they move along
        let t: i64 = 0
        while t < g_ntab {
            let k: i64 = t * ST_WORDS
            mut g_tab[k] = g_tab[k] - g_gg_names.ptr + more.ptr
            mut t = t + 1
        }
        mut g_gg_names = more
    }
    mut r = g_gg_names.ptr + g_gg_nlen
    let e: i64 = mem_copy(g_gg_names[g_gg_nlen..], g_nm[..g_nm_len])
    mut g_gg_names[g_gg_nlen + g_nm_len] = 0
    mut g_gg_nlen = g_gg_nlen + g_nm_len + 1
}

// The ST_* type of a GGML type, or 0 for one the library does not read.
fn gg_st_type(t: i64) (r: i64) {
    mut r = 0
    if t == GGT_F32 {
        mut r = ST_F32
    } else if t == GGT_F16 {
        mut r = ST_F16
    } else if t == GGT_BF16 {
        mut r = ST_BF16
    } else if t == GGT_Q4_0 {
        mut r = ST_Q4_0
    } else if t == GGT_Q8_0 {
        mut r = ST_Q8_0
    } else if t == GGT_Q4_K {
        mut r = ST_Q4_K
    } else if t == GGT_Q6_K {
        mut r = ST_Q6_K
    }
}

// === Opening the file ===

// Map the GGUF file at path (a C string), read its settings into g_gg_kv
// and its tensors into g_tab, and write its settings as config.json has
// them (gguf_config).  Returns path.
fn gguf_open(path: i64) (r: i64) {
    mut r = gguf_read(path, 1)
}

// The same with tensors == 1; with 0 only the settings (for the
// tokenizer of the file: gguf_tokenizer).
fn gguf_read(path: i64, tensors: i64) (r: i64) {
    let fd: i64 = __os_open(path, 0)
    if fd < 0 {
        mut r = fail_about(path, ": cannot open the file")
    }
    let size: i64 = __os_seek(fd, 0, 2)
    let m: i64 = 0
    if size >= 24 {
        mut m = __os_map_file(fd, size)
    }
    let e: i64 = __os_close(fd)
    if m <= 0 {
        mut r = fail_about(path, ": cannot map the file")
    }
    mut g_gguf = 1
    mut g_gg_end = m + size
    mut g_st_parts = 1
    mut g_st_bytes = size
    let version: i64 = gg_u(m + 4, 4)
    if version != 2 && version != 3 {
        mut r = fail_about(path, ": a GGUF file of a version other than 2 and 3")
    }
    let ntens: i64 = gg_u(m + 8, 8)
    let nkv: i64 = gg_u(m + 16, 8)
    if ntens < 0 || nkv < 0 || ntens > size / 24 || nkv > size / 16 {
        mut r = fail_about(path, ": the GGUF file counts more tensors or settings than it can hold")
    }
    // the settings
    mut g_gg_kv = make([i64], (nkv + 1) * GG_KV)
    mut g_gg_nkv = nkv
    let p: i64 = m + 24
    let i: i64 = 0
    while i < nkv {
        let k: i64 = i * GG_KV
        mut e = gg_room(p, 8)
        mut g_gg_kv[k + GK_NAME] = p + 8
        mut g_gg_kv[k + GK_NLEN] = gg_u(p, 8)
        mut p = gg_skip_str(p)
        mut e = gg_room(p, 4)
        let t: i64 = gg_u(p, 4)
        mut p = p + 4
        mut g_gg_kv[k + GK_TYPE] = t
        if t == GGV_STR {
            mut e = gg_room(p, 8)
            mut g_gg_kv[k + GK_VAL] = p + 8
            mut g_gg_kv[k + GK_LEN] = gg_u(p, 8)
        } else if t == GGV_ARR {
            mut e = gg_room(p, 12)
            mut g_gg_kv[k + GK_ITEM] = gg_u(p, 4)
            mut g_gg_kv[k + GK_LEN] = gg_u(p + 4, 8)
            mut g_gg_kv[k + GK_VAL] = p + 12
        } else {
            mut g_gg_kv[k + GK_VAL] = p
        }
        mut p = gg_skip(p, t)
        mut i = i + 1
    }
    mut g_gg_arch = gg_str("general.architecture")
    if tensors == 0 {
        return path
    }
    let align: i64 = gg_int("general.alignment", 0, 32)
    if align < 1 || align > 65536 {
        mut r = fail_about(path, ": general.alignment of the GGUF file is not one")
    }
    // the tensors: first where they are, then the table
    mut g_tab = make([i64], (ntens + 64) * ST_WORDS)
    mut g_ntab = 0
    mut g_gg_names = make([u8], ntens * 48 + 4096)
    mut g_gg_nlen = 0
    let infos: [i64] = make([i64], ntens * 8 + 8)
    mut i = 0
    while i < ntens {
        mut e = gg_room(p, 8)
        let nl: i64 = gg_u(p, 8)
        mut infos[i * 8] = p + 8
        mut infos[i * 8 + 1] = nl
        mut p = gg_skip_str(p)
        mut e = gg_room(p, 4)
        let nd: i64 = gg_u(p, 4)
        if nd < 1 || nd > GG_MAX_DIMS {
            mut r = fail_about(path, ": a tensor of the GGUF file has more dimensions than four")
        }
        mut e = gg_room(p + 4, nd * 8 + 12)
        mut infos[i * 8 + 2] = nd
        let d: i64 = 0
        while d < GG_MAX_DIMS {
            let v: i64 = 1
            if d < nd {
                mut v = gg_u(p + 4 + d * 8, 8)
            }
            mut infos[i * 8 + 3 + d] = v
            mut d = d + 1
        }
        mut p = p + 4 + nd * 8
        mut infos[i * 8 + 7] = gg_u(p, 4)
        mut p = p + 4
        let off: i64 = gg_u(p, 8)
        mut p = p + 8
        mut r = gg_add_tensor(infos, i, off)
        mut i = i + 1
    }
    let data: i64 = (p - m + align - 1) / align * align + m
    // the addresses: behind the start of the data
    mut i = 0
    while i < g_ntab {
        let k: i64 = i * ST_WORDS
        mut g_tab[k + 2] = g_tab[k + 2] + data
        if g_tab[k + 2] < data || g_tab[k + 2] + g_tab[k + 3] > g_gg_end {
            mut r = st_fail_name(st_name(k), ": a tensor lies outside the GGUF file")
        }
        mut i = i + 1
    }
    mut r = st_index()
    mut g_gg_cfg = gguf_config()
    mut r = path
}

// Tensor i of infos (its name, dimensions, GGML type), whose bytes start
// off bytes behind the start of the data, into the table.
fn gg_add_tensor(infos: [i64], i: i64, off: i64) (r: i64) {
    let name: [u8] = view([u8], infos[i * 8], infos[i * 8 + 1])
    let nd: i64 = infos[i * 8 + 2]
    let gt: i64 = infos[i * 8 + 7]
    if nd == GG_MAX_DIMS && infos[i * 8 + 6] != 1 {
        mut r = st_fail_name(name, ": a tensor of four dimensions is not read")
    }
    mut r = gg_hf_name(name)
    let t: i64 = g_ntab * ST_WORDS
    let ty: i64 = gg_st_type(gt)
    // the values: the product of the dimensions
    let n: i64 = 1
    let d: i64 = 0
    while d < nd {
        let v: i64 = infos[i * 8 + 3 + d]
        if v < 1 || v > 4294967296 || n > 1099511627776 / v {
            mut r = st_fail_name(name, ": a tensor of the GGUF file is too large")
        }
        mut n = n * v
        mut d = d + 1
    }
    let bytes: i64 = 0
    if ty != 0 {
        mut bytes = st_span(ty, n)
        if bytes < 0 || n % st_block(ty) != 0 || infos[i * 8 + 3] % st_block(ty) != 0 {
            mut r = st_fail_name(name, ": its rows are no whole blocks of its type")
        }
    }
    mut g_tab[t] = gg_keep_name()
    mut g_tab[t + 1] = g_nm_len
    mut g_tab[t + 2] = off
    mut g_tab[t + 3] = bytes
    mut g_tab[t + 4] = ty
    // the dimensions as the checkpoint has them: the slowest first
    mut g_tab[t + 5] = nd
    mut g_tab[t + 6] = 1
    mut g_tab[t + 7] = 1
    mut g_tab[t + 8] = 1
    mut d = 0
    while d < nd && d < 3 {
        mut g_tab[t + 6 + d] = infos[i * 8 + 3 + nd - 1 - d]
        mut d = d + 1
    }
    if nd == 4 {
        // four dimensions, the slowest 1: three of the checkpoint
        mut g_tab[t + 5] = 3
        mut g_tab[t + 6] = infos[i * 8 + 5]
        mut g_tab[t + 7] = infos[i * 8 + 4]
        mut g_tab[t + 8] = infos[i * 8 + 3]
    }
    mut g_ntab = g_ntab + 1
    mut r = 0
}

// === The settings as config.json ===

// "name": the number n (an integer).
fn gg_put_int(b: *Buf, name: string, n: i64) (r: i64) {
    mut r = json_put_key(b, name)
    mut r = buf_num(b, n)
    mut r = buf_byte(b, ',')
}

// "name": x (a float, with the digits that give it back).
fn gg_put_f64(b: *Buf, name: string, x: f64) (r: i64) {
    mut r = json_put_key(b, name)
    mut r = buf_str(b, __str_fmt_f64(x))
    mut r = buf_byte(b, ',')
}

fn gg_put_text(b: *Buf, name: string, t: string) (r: i64) {
    mut r = json_put_key(b, name)
    mut r = json_put_cstr(b, t)
    mut r = buf_byte(b, ',')
}

// "layer_types": the kinds of the layers by ARCH.attention.
// sliding_window_pattern (true: a layer with a window), or all of them
// "full_attention" when the file has none.
fn gg_put_layer_types(b: *Buf, nl: i64) (r: i64) {
    mut r = json_put_key(b, "layer_types")
    mut r = buf_byte(b, '[')
    let has: i64 = gg_arr_len("attention.sliding_window_pattern")
    let i: i64 = 0
    while i < nl {
        if i > 0 {
            mut r = buf_byte(b, ',')
        }
        if has == nl && gg_arr_int("attention.sliding_window_pattern", i, 0) != 0 {
            mut r = buf_str(b, "\"sliding_attention\"")
        } else {
            mut r = buf_str(b, "\"full_attention\"")
        }
        mut i = i + 1
    }
    mut r = buf_str(b, "],")
}

// 1 when layer i has a window (ARCH.attention.sliding_window_pattern).
fn gg_layer_swa(i: i64) (r: i64) {
    mut r = 0
    if gg_arr_int("attention.sliding_window_pattern", i, 0) != 0 {
        mut r = 1
    }
}

// 1 when the tensor of the GGUF file named g is there.
fn gg_has(g: string) (r: i64) {
    let e: i64 = gg_hf_name(cs(g))
    mut r = has_tensor()
}

// The settings of the GGUF file as config.json has them, for the family
// the file names (general.architecture); the program stops for one the
// engine does not read.
fn gguf_config() (r: [u8]) {
    let b = make(Buf)
    let ok: i64 = buf_init(b, 4096)
    if ok == 0 {
        let e: i64 = fail("no memory")
    }
    let e: i64 = 0
    if text_is(g_gg_arch, "muse-glimmer") == 1 {
        mut e = gg_config_glimmer(b)
    } else if text_is(g_gg_arch, "gemma4") == 1 {
        mut e = gg_config_gemma4(b)
    } else {
        mut e = put_str(2, be_name())
        mut e = put_str(2, ": the GGUF file is of the family ")
        mut e = __os_write(2, g_gg_arch.ptr, g_gg_arch.len)
        mut e = fail_bare(", which the engine does not read (muse-glimmer, gemma4)")
    }
    mut r = buf_view(b)
}

// The sizes every family has: hidden, layers, heads, vocabulary.
fn gg_config_common(b: *Buf) (r: i64) {
    let nl: i64 = gg_int("block_count", 1, 0)
    if nl < 1 {
        mut r = fail("the GGUF file does not say its number of layers (ARCH.block_count)")
    }
    if nl > GG_MAX_LAYERS {
        mut r = fail("the GGUF file says a number of layers that no model has (ARCH.block_count)")
    }
    mut r = gg_put_int(b, "num_hidden_layers", nl)
    mut r = gg_put_int(b, "hidden_size", gg_int("embedding_length", 1, 0))
    mut r = gg_put_int(b, "num_attention_heads", gg_int("attention.head_count", 1, 0))
    mut r = gg_put_f64(b, "rms_norm_eps", gg_f64("attention.layer_norm_rms_epsilon", 1, 0.000001))
    mut r = gg_put_int(b, "max_position_embeddings", gg_int("context_length", 1, 4096))
    mut r = gg_put_int(b, "vocab_size", gg_arr_len_top("tokenizer.ggml.tokens"))
    mut r = gg_put_layer_types(b, nl)
    mut r = json_put_key(b, "gguf_file")
    mut r = buf_str(b, "true,")
}

// The items of the list key (a name of the file itself), 0 when none.
fn gg_arr_len_top(key: string) (r: i64) {
    let i: i64 = gg_find(key)
    mut r = 0
    if i >= 0 && g_gg_kv[i * GG_KV + GK_TYPE] == GGV_ARR {
        mut r = g_gg_kv[i * GG_KV + GK_LEN]
    }
}

// Muse Glimmer (muse-glimmer): its q and k matrices have their rows pair
// by pair (rope_interleave), its norms the weights they multiply by, and
// q_norm and k_norm of every layer the scale of the queries.
fn gg_config_glimmer(b: *Buf) (r: i64) {
    let nl: i64 = gg_int("block_count", 1, 0)
    mut r = buf_byte(b, '{')
    mut r = gg_put_text(b, "model_type", "muse_glimmer")
    mut r = json_put_key(b, "text_config")
    mut r = buf_byte(b, '{')
    mut r = gg_put_text(b, "model_type", "muse_glimmer_text")
    mut r = gg_config_common(b)
    mut r = gg_put_int(b, "intermediate_size", gg_arr_int("feed_forward_length", 0, 0))
    mut r = gg_put_int(b, "num_key_value_heads", gg_arr_int("attention.head_count_kv", 0, 0))
    mut r = gg_put_int(b, "head_dim", gg_int("attention.key_length", 1, 0))
    mut r = gg_put_int(b, "sliding_window", gg_int("attention.sliding_window", 1, 0))
    mut r = gg_put_f64(b, "final_logit_softcapping", gg_f64("final_logit_softcapping", 1, 0.0))
    mut r = gg_put_f64(b, "output_multiplier", gg_f64("logit_scale", 1, 1.0))
    // llama.cpp's own, which the file does not say
    mut r = gg_put_f64(b, "post_norm_eps", 0.00000001)
    // the global layers have no rotation; the others the base of the
    // file (freq_base_swa, else freq_base)
    let theta: f64 = gg_f64("rope.freq_base", 1, 10000.0)
    let swa: f64 = gg_f64("rope.freq_base_swa", 1, theta)
    mut r = json_put_key(b, "layer_rope_theta")
    mut r = buf_byte(b, '[')
    let i: i64 = 0
    while i < nl {
        if i > 0 {
            mut r = buf_byte(b, ',')
        }
        if gg_layer_swa(i) == 1 {
            mut r = buf_str(b, __str_fmt_f64(swa))
        } else {
            mut r = buf_byte(b, '0')
        }
        mut i = i + 1
    }
    mut r = buf_str(b, "],")
    mut r = json_put_key(b, "rope_parameters")
    mut r = buf_byte(b, '{')
    mut r = gg_put_f64(b, "rope_theta", swa)
    mut r = json_put_key(b, "rope_type")
    mut r = buf_str(b, "\"default\"},")
    mut r = json_put_key(b, "rope_interleave")
    mut r = buf_str(b, "true,")
    mut r = json_put_key(b, "tie_word_embeddings")
    if gg_has("output.weight") == 1 {
        mut r = buf_str(b, "false}}")
    } else {
        mut r = buf_str(b, "true}}")
    }
}

// Gemma 4 (gemma4): the sizes of the heads of the two kinds of layers,
// the key heads of each (a list: one for every layer), the layers that
// share keys and values, the per-layer inputs, and the part of a global
// layer's head that turns (rope_freqs.weight: 1 for a pair that turns, a
// huge number for one that does not).
fn gg_config_gemma4(b: *Buf) (r: i64) {
    let nl: i64 = gg_int("block_count", 1, 0)
    mut r = buf_byte(b, '{')
    mut r = gg_put_text(b, "model_type", "gemma4")
    mut r = json_put_key(b, "text_config")
    mut r = buf_byte(b, '{')
    mut r = gg_put_text(b, "model_type", "gemma4_text")
    mut r = gg_config_common(b)
    mut r = gg_put_text(b, "hidden_activation", "gelu_pytorch_tanh")
    mut r = gg_put_int(b, "intermediate_size", gg_arr_int("feed_forward_length", 0, 0))
    let hd_g: i64 = gg_int("attention.key_length", 1, 512)
    let hd_l: i64 = gg_int("attention.key_length_swa", 1, hd_g)
    mut r = gg_put_int(b, "head_dim", hd_l)
    mut r = gg_put_int(b, "global_head_dim", hd_g)
    // the key heads of a local and of a global layer
    let kv_l: i64 = -1
    let kv_g: i64 = -1
    let i: i64 = 0
    while i < nl {
        let n: i64 = gg_arr_int("attention.head_count_kv", i, 0)
        if gg_layer_swa(i) == 1 {
            if kv_l < 0 {
                mut kv_l = n
            }
        } else if kv_g < 0 {
            mut kv_g = n
        }
        mut i = i + 1
    }
    if kv_l < 0 {
        mut kv_l = kv_g
    }
    if kv_g < 0 {
        mut kv_g = kv_l
    }
    mut r = gg_put_int(b, "num_key_value_heads", kv_l)
    mut r = gg_put_int(b, "num_global_key_value_heads", kv_g)
    let shared: i64 = gg_int("attention.shared_kv_layers", 1, 0)
    mut r = gg_put_int(b, "num_kv_shared_layers", shared)
    // k = v: a global layer with keys of its own has no v matrix
    let keqv: i64 = 0
    mut i = 0
    while i < nl - shared {
        if gg_layer_swa(i) == 0 {
            let e: i64 = nm_start("blk.")
            mut e = nm_num(i)
            mut e = nm_add(".attn_v.weight")
            let name: [u8] = make([u8], g_nm_len + 1)
            mut e = mem_copy(name, g_nm[..g_nm_len])
            if gg_has(name.ptr) == 0 {
                mut keqv = 1
            }
        }
        mut i = i + 1
    }
    mut r = json_put_key(b, "attention_k_eq_v")
    if keqv == 1 {
        mut r = buf_str(b, "true,")
    } else {
        mut r = buf_str(b, "false,")
    }
    mut r = gg_put_int(b, "sliding_window", gg_int("attention.sliding_window", 1, 512))
    mut r = gg_put_f64(b, "final_logit_softcapping", gg_f64("final_logit_softcapping", 1, 0.0))
    mut r = gg_put_int(b, "hidden_size_per_layer_input", gg_int("embedding_length_per_layer_input", 1, 0))
    let ne: i64 = gg_int("expert_count", 1, 0)
    if ne > 0 {
        mut r = json_put_key(b, "enable_moe_block")
        mut r = buf_str(b, "true,")
        mut r = gg_put_int(b, "num_experts", ne)
        mut r = gg_put_int(b, "top_k_experts", gg_int("expert_used_count", 1, 0))
        mut r = gg_put_int(b, "moe_intermediate_size", gg_int("expert_feed_forward_length", 1, 0))
    }
    // the global layers turn the pairs whose factor in rope_freqs is 1
    let part: f64 = 1.0
    mut r = nm_start("rope_freqs.weight")
    let t: i64 = find_tensor()
    if t >= 0 && st_type(t) == ST_F32 {
        let n: i64 = st_dim(t, 0)
        let f: [f32] = view([f32], st_addr(t), n)
        let turn: i64 = 0
        mut i = 0
        while i < n {
            if f[i] == 1.0 {
                mut turn = turn + 1
            }
            mut i = i + 1
        }
        let tf: f64 = turn * 2
        let hf: f64 = hd_g
        mut part = tf / hf
    }
    mut r = json_put_key(b, "rope_parameters")
    mut r = buf_str(b, "{\"full_attention\":{")
    mut r = gg_put_f64(b, "partial_rotary_factor", part)
    mut r = gg_put_f64(b, "rope_theta", gg_f64("rope.freq_base", 1, 1000000.0))
    mut r = json_put_key(b, "rope_type")
    mut r = buf_str(b, "\"proportional\"},\"sliding_attention\":{")
    mut r = gg_put_f64(b, "rope_theta", gg_f64("rope.freq_base_swa", 1, 10000.0))
    mut r = json_put_key(b, "rope_type")
    mut r = buf_str(b, "\"default\"}},")
    mut r = json_put_key(b, "tie_word_embeddings")
    mut r = buf_str(b, "true}}")
}

// === The tokenizer of the file ===
//
// A GGUF file has its tokenizer in its settings: tokenizer.ggml.model
// (gpt2: byte-level BPE, the pieces of the text by the expression that
// tokenizer.ggml.pre names; gemma4: BPE of SentencePiece's kind, with
// bytes for what no token has), tokenizer.ggml.tokens, .token_type (3 a
// special token, 4 one of the user's, 6 a byte) and .merges.  The
// library writes them as a tokenizer.json (gguf_tokenizer) for
// tokenizer.al.  The expressions of tokenizer.ggml.pre: inkling2, gpt-4o
// and llama4 GPT-4o's (o200k), llama-bpe Llama 3's (cl100k), qwen2
// Qwen's.

// The expression of the pieces of a byte-level tokenizer whose
// tokenizer.ggml.pre is pre, and 1 in g_gg_ignore when it takes a piece
// that is a token as it is (ignore_merges); 0 for one the library does
// not know.
let g_gg_ignore: i64 = 0

fn gg_regex(pre: [u8]) (r: string) {
    mut r = 0
    mut g_gg_ignore = 1
    if text_is(pre, "inkling2") == 1 || text_is(pre, "gpt-4o") == 1 || text_is(pre, "llama4") == 1 {
        mut r = "[^\\r\\n\\p{L}\\p{N}]?[\\p{Lu}\\p{Lt}\\p{Lm}\\p{Lo}\\p{M}]*[\\p{Ll}\\p{Lm}\\p{Lo}\\p{M}]+(?i:'s|'t|'re|'ve|'m|'ll|'d)?|[^\\r\\n\\p{L}\\p{N}]?[\\p{Lu}\\p{Lt}\\p{Lm}\\p{Lo}\\p{M}]+[\\p{Ll}\\p{Lm}\\p{Lo}\\p{M}]*(?i:'s|'t|'re|'ve|'m|'ll|'d)?|\\p{N}{1,3}| ?[^\\s\\p{L}\\p{N}]+[\\r\\n/]*|\\s*[\\r\\n]+|\\s+(?!\\S)|\\s+"
    } else if text_is(pre, "llama-bpe") == 1 {
        mut r = "(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\\r\\n\\p{L}\\p{N}]?\\p{L}+|\\p{N}{1,3}| ?[^\\s\\p{L}\\p{N}]+[\\r\\n]*|\\s*[\\r\\n]+|\\s+(?!\\S)|\\s+"
    } else if text_is(pre, "qwen2") == 1 {
        mut r = "(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\\r\\n\\p{L}\\p{N}]?\\p{L}+|\\p{N}| ?[^\\s\\p{L}\\p{N}]+[\\r\\n]*|\\s*[\\r\\n]+|\\s+(?!\\S)|\\s+"
        mut g_gg_ignore = 0
    }
}

// The entry of the list key of texts, or the end of the program.
fn gg_texts(key: string) (r: i64) {
    mut r = gg_find(key)
    if r < 0 || g_gg_kv[r * GG_KV + GK_TYPE] != GGV_ARR || g_gg_kv[r * GG_KV + GK_ITEM] != GGV_STR {
        let e: i64 = fail_about(key, " is not in the GGUF file: give --tokenizer tokenizer.json")
    }
}

// The tokenizer of the GGUF file as the text of a tokenizer.json.
fn gguf_tokenizer() (r: [u8]) {
    let kind: [u8] = gg_str("tokenizer.ggml.model")
    let bytes: i64 = 0
    let rx: string = 0
    if text_is(kind, "gpt2") == 1 {
        mut bytes = 1
        mut rx = gg_regex(gg_str("tokenizer.ggml.pre"))
        if rx == 0 {
            let e: i64 = fail("the GGUF file's tokenizer splits the text in a way the library does not have (tokenizer.ggml.pre): give --tokenizer tokenizer.json")
        }
    } else if text_is(kind, "gemma4") == 0 && text_is(kind, "llama") == 0 {
        let e: i64 = fail("the GGUF file's tokenizer is of a kind the library does not read (tokenizer.ggml.model gpt2, gemma4 and llama are): give --tokenizer tokenizer.json")
    }
    let tk: i64 = gg_texts("tokenizer.ggml.tokens")
    let mg: i64 = gg_texts("tokenizer.ggml.merges")
    let ty: i64 = gg_find("tokenizer.ggml.token_type")
    let n: i64 = g_gg_kv[tk * GG_KV + GK_LEN]
    let types: i64 = 0
    if ty >= 0 && g_gg_kv[ty * GG_KV + GK_TYPE] == GGV_ARR && g_gg_kv[ty * GG_KV + GK_LEN] == n && gg_size(g_gg_kv[ty * GG_KV + GK_ITEM]) == 4 {
        mut types = g_gg_kv[ty * GG_KV + GK_VAL]
    }
    let b = make(Buf)
    let ok: i64 = buf_init(b, n * 24 + 1048576)
    if ok == 0 {
        let e: i64 = fail("no memory for the tokenizer")
    }
    let e: i64 = buf_str(b, "{\"model\":{\"type\":\"BPE\",")
    if bytes == 1 && g_gg_ignore == 1 {
        mut e = buf_str(b, "\"ignore_merges\":true,")
    }
    if bytes == 0 {
        mut e = buf_str(b, "\"byte_fallback\":true,\"unk_token\":\"<unk>\",")
    }
    // the vocabulary: every token (of a byte-level one, all but the
    // special and the user's tokens, which added_tokens has)
    mut e = buf_str(b, "\"vocab\":{")
    let p: i64 = g_gg_kv[tk * GG_KV + GK_VAL]
    let i: i64 = 0
    let first: i64 = 1
    while i < n {
        let len: i64 = gg_u(p, 8)
        let t: i64 = 1
        if types != 0 {
            mut t = gg_u(types + i * 4, 4)
        }
        if bytes == 0 || (t != 3 && t != 4) {
            if first == 0 {
                mut e = buf_byte(b, ',')
            }
            mut first = 0
            mut e = json_put_str(b, view([u8], p + 8, len))
            mut e = buf_byte(b, ':')
            mut e = buf_num(b, i)
        }
        mut p = p + 8 + len
        mut i = i + 1
    }
    mut e = buf_str(b, "},\"merges\":[")
    mut p = g_gg_kv[mg * GG_KV + GK_VAL]
    let nm: i64 = g_gg_kv[mg * GG_KV + GK_LEN]
    mut i = 0
    while i < nm {
        let len: i64 = gg_u(p, 8)
        if i > 0 {
            mut e = buf_byte(b, ',')
        }
        mut e = json_put_str(b, view([u8], p + 8, len))
        mut p = p + 8 + len
        mut i = i + 1
    }
    mut e = buf_str(b, "]},\"added_tokens\":[")
    // the special tokens and the user's
    mut p = g_gg_kv[tk * GG_KV + GK_VAL]
    mut i = 0
    mut first = 1
    while i < n {
        let len: i64 = gg_u(p, 8)
        let t: i64 = 1
        if types != 0 {
            mut t = gg_u(types + i * 4, 4)
        }
        if t == 3 || t == 4 {
            if first == 0 {
                mut e = buf_byte(b, ',')
            }
            mut first = 0
            mut e = buf_str(b, "{\"id\":")
            mut e = buf_num(b, i)
            mut e = buf_str(b, ",\"content\":")
            mut e = json_put_str(b, view([u8], p + 8, len))
            if t == 3 {
                mut e = buf_str(b, ",\"special\":true}")
            } else {
                mut e = buf_str(b, ",\"special\":false}")
            }
        }
        mut p = p + 8 + len
        mut i = i + 1
    }
    mut e = buf_byte(b, ']')
    if bytes == 1 {
        mut e = buf_str(b, ",\"pre_tokenizer\":{\"type\":\"Sequence\",\"pretokenizers\":[{\"type\":\"Split\",\"pattern\":{\"Regex\":")
        mut e = json_put_cstr(b, rx)
        mut e = buf_str(b, "},\"behavior\":\"Isolated\",\"invert\":false},{\"type\":\"ByteLevel\",\"add_prefix_space\":false,\"trim_offsets\":true,\"use_regex\":false}]}")
    }
    mut e = buf_byte(b, '}')
    mut r = buf_view(b)
}
